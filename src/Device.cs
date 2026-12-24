using System;
using System.Diagnostics;
using System.IO;
using System.Threading.Tasks;
using System.Windows.Media.Imaging;
using System.Text;
using System.Text.RegularExpressions;

namespace DellControl {
partial class PanelWindow {
    string folder=SupportData.Folder(Wmi.Tag);
    string file {get{return Path.Combine(folder,"coverage.txt");}}
    string onlineName="",synced="";
    BitmapImage remoteImage;
    bool syncing;
    string DisplayName(){
        if(onlineName=="")return Wmi.Name;
        var name=onlineName;
        if(Wmi.Code!=""&&name.EndsWith(" "+Wmi.Code,StringComparison.OrdinalIgnoreCase))name=name.Substring(0,name.Length-Wmi.Code.Length).Trim();
        return name.StartsWith("Dell ",StringComparison.OrdinalIgnoreCase)?name:"Dell "+name;
    }
    BitmapImage Decode(byte[] bytes){
        using(var s=new MemoryStream(bytes)){
            var i=new BitmapImage();i.BeginInit();i.CacheOption=BitmapCacheOption.OnLoad;i.DecodePixelWidth=900;
            i.StreamSource=s;i.EndInit();i.Freeze();return i;
        }
    }
    bool Matches(string name){
        return !String.IsNullOrWhiteSpace(name)&&name.Length<=80&&(Wmi.Code==""||name.IndexOf(Wmi.Code,StringComparison.OrdinalIgnoreCase)>=0||
            (Wmi.IsPro&&Regex.IsMatch(name,"(?i)Pro Max (16 Plus|Plus 16)"))||(Wmi.IsXps&&name=="XPS 16"));
    }
    void LoadDevice(){
        if(!Wmi.Target||!Regex.IsMatch(Wmi.Tag,"^[A-Z0-9]{7}$"))return;
        try {
            var rows=File.ReadAllLines(Path.Combine(folder,"device.txt"));
            if(rows.Length!=2||!Matches(rows[0]))return;
            onlineName=rows[0];synced=rows[1];
            var photo=Path.Combine(folder,"photo.png");
            if(new FileInfo(photo).Length<=6000000)remoteImage=Decode(File.ReadAllBytes(photo));
        }catch{}
    }
    async void Sync(){
        if(active||writing||syncing)return;
        if(!Wmi.Target||!Regex.IsMatch(Wmi.Tag,"^[A-Z0-9]{7}$")){Note(L.Get("TagUnavailable"),true);return;}
        syncing=true;Refresh();
        try{
            string exe=Path.Combine(AppDomain.CurrentDomain.BaseDirectory,"Support","DellSupportView.exe");
            if(!File.Exists(exe))throw new IOException(L.Get("MissingSupportComponent"));
            var info=new ProcessStartInfo(exe){WorkingDirectory=Path.GetDirectoryName(exe),UseShellExecute=false,RedirectStandardOutput=true};
            string line;
            using(var proc=Process.Start(info)){
                line=await proc.StandardOutput.ReadLineAsync();
                await Task.Run(()=>proc.WaitForExit());
            }
            if(String.IsNullOrEmpty(line)){Note(L.Get("TagMismatch"),true);return;}
            var data=Encoding.UTF8.GetString(Convert.FromBase64String(line)).Split('\n');
            if(data.Length!=6||data[0]!=SupportData.Key(Wmi.Tag)||!Matches(data[1])){
                Note(L.Get("DeviceMismatch"),true);return;
            }
            onlineName=data[1];synced=DateTime.Today.ToString("yyyy-MM-dd");
            byte[] pic=null;
            try{
                pic=await Task.Run(()=>SupportData.Picture(data[2]));
                if(pic!=null)remoteImage=Decode(pic);
            }catch{pic=null;}
            bool warranty=SupportData.Date(data[5])!=""&&data[3]!="";
            if(warranty){
                since=data[4];until=data[5];service=data[3];source="Dell Support";checkedOn=synced;
            }
            string result=L.Get("DeviceSynced")+(pic!=null?L.Get("WithProductImage"):L.Get("LocalImageRetained"))+(warranty?L.Get("WarrantyUpdated"):L.Get("WarrantyRetained"));
            try{
                Directory.CreateDirectory(folder);
                File.WriteAllLines(Path.Combine(folder,"device.txt"),new[]{onlineName,synced});
                if(pic!=null)File.WriteAllBytes(Path.Combine(folder,"photo.png"),pic);
                if(warranty)File.WriteAllLines(file,new[]{CoverageKey(),service,since,until,source,checkedOn});
            }catch{result+=L.Get("LocalSaveFailed");}
            ShowPage(page);Note(result);
        }catch(Exception ex){Note(L.Get("SyncFailed")+ex.Message,true);}
        finally{syncing=false;Refresh();}
    }
}
}
