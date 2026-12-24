using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.Wpf;
using System;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Management;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Diagnostics;

namespace DellControl {
class SupportView:Window {
    WebView2 browser=new WebView2();
    TextBlock tip=new TextBlock{Text=L.Get("ConnectingSupport"),Margin=new Thickness(22,0,168,0),Height=64,VerticalAlignment=VerticalAlignment.Center,TextTrimming=TextTrimming.CharacterEllipsis,FontSize=15};
    string tag;
    string root=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"DellControl");
    bool closed;
    int http;
    static bool Allowed(string link){
        Uri url;return Uri.TryCreate(link,UriKind.Absolute,out url)&&url.Scheme=="https"&&
        (url.Host=="www.dell.com"||url.Host=="www.dell.com.cn"||url.Host=="dell.com");
    }
    [STAThread] static int Main(){
        try{return new Application().Run(new SupportView());}catch{return 3;}
    }
    SupportView(){
        Title="Dell Control   ·   Dell Support";Width=1060;Height=780;WindowStartupLocation=WindowStartupLocation.CenterScreen;
        MinWidth=580;MinHeight=385;
        var p=new DockPanel{Background=Brushes.White};
        DockPanel.SetDock(tip,Dock.Top);p.Children.Add(tip);browser.Margin=new Thickness(1,0,1,18);p.Children.Add(browser);
        new WindowFrame(this,p,Brushes.White,Brushes.Gainsboro,Brushes.SlateGray,Brushes.AliceBlue,Brushes.RoyalBlue,32,18);
        Closed+=delegate{closed=true;browser.Dispose();};
        Loaded+=async delegate{
            try{
                using(var q=new ManagementObjectSearcher("SELECT SerialNumber FROM Win32_BIOS"))
                using(var rows=q.Get())foreach(ManagementObject row in rows){tag=Convert.ToString(row["SerialNumber"]).Trim().ToUpperInvariant();break;}
                if(!Regex.IsMatch(tag??"","^[A-Z0-9]{7}$"))throw new IOException(L.Get("MissingTag"));
                try{Directory.CreateDirectory(Path.Combine(root,"WebView"));File.WriteAllText(Path.Combine(root,"WebView","profile.txt"),"Dell Control");}
                catch(UnauthorizedAccessException){root=Path.Combine(AppDomain.CurrentDomain.BaseDirectory,"LocalData");Directory.CreateDirectory(Path.Combine(root,"WebView"));}
                var env=await CoreWebView2Environment.CreateAsync(null,Path.Combine(root,"WebView"));
                await browser.EnsureCoreWebView2Async(env);
                var web=browser.CoreWebView2;
                web.Settings.AreHostObjectsAllowed=false;web.Settings.IsWebMessageEnabled=false;
                web.Settings.IsPasswordAutosaveEnabled=false;web.Settings.IsGeneralAutofillEnabled=false;
                web.NavigationStarting+=(s,e)=>{if(!Allowed(e.Uri))e.Cancel=true;};
                web.NavigationCompleted+=(s,e)=>http=e.HttpStatusCode;
                web.NewWindowRequested+=(s,e)=>e.Handled=true;
                web.PermissionRequested+=(s,e)=>e.State=CoreWebView2PermissionState.Deny;
                web.DownloadStarting+=(s,e)=>e.Cancel=true;
                web.Navigate("https://www.dell.com/support/home/en-us/product-support/servicetag/"+tag+"/overview");
                var serializer=new JavaScriptSerializer();
                bool opened=false;int deadline=10;
                for(int i=0;i<26&&!closed;i++){
                    await Task.Delay(1000);
                    if(closed||!Allowed(web.Source))continue;
                    string data=await web.ExecuteScriptAsync(@"(() => {
                    if(!['www.dell.com','www.dell.com.cn','dell.com'].includes(location.hostname))return null;
                    const body=(document.body?.innerText||'').slice(0,80000);
                    const title=[...document.querySelectorAll('h1,h2,[class*=product-name]')].map(h=>h.innerText).filter(Boolean).slice(0,12).join('\n');
                    const imgs=[...document.images].filter(g=>g.naturalWidth>=90&&g.closest('main, [class*=product], [id*=product]')).map(g=>g.currentSrc).slice(0,30);
                    return [body,title,...imgs];})()");
                    if(data=="null")continue;
                    var v=serializer.Deserialize<string[]>(data);if(v==null||v.Length<2)continue;
                    var result=SupportData.Parse(tag,v);
                    if(result!=null){
                        // Only expand a visible, explicitly named warranty control on a tag-matched page.
                        if(!opened&&result[5]==""){
                            string clicked=await web.ExecuteScriptAsync(@"(() => {
                                const link=[...document.querySelectorAll('button,a,[role=button]')].find(el=>
                                  el.getClientRects().length && new RegExp("+serializer.Serialize(SupportData.Patterns["DetailsButton"])+@",'i').test((el.innerText||'').trim()));
                                if(!link)return false;
                                const href=link.getAttribute('href');
                                if(href && !href.startsWith('#'))return false;
                                link.click();return true;
                            })()");
                            if(clicked=="true"){opened=true;deadline=i+7;continue;}
                        }
                        tip.Text=result[1]+L.Get("CheckingWarranty");
                        if(result[5]!=""||i>=deadline){
                            Console.WriteLine(Convert.ToBase64String(Encoding.UTF8.GetBytes(String.Join("\n",result))));
                            Close();return;
                        }
                    }else if(http>=400)break;
                }
                if(!closed)Close();
            }catch(Exception e){
                Debug.WriteLine(e.GetType().Name);
                if(!closed)Close();
            }
        };
    }
}
}
