using System;
using System.IO;
using System.Linq;
using System.Text;
using System.Globalization;
using System.Security.Cryptography;
using System.Text.RegularExpressions;
using System.Net;

namespace DellControl {
static class SupportData {
    // Dell may serve a different language from the one selected in the app.
    internal static readonly System.Collections.Generic.Dictionary<string,string> Patterns=EmbeddedText.Load("DellSupport");
    public static string Key(string tag){using(var sha=SHA256.Create())return Convert.ToBase64String(sha.ComputeHash(Encoding.UTF8.GetBytes(tag))).TrimEnd('=').Replace('/','_').Replace('+','-');}
    public static string Folder(string tag){return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"DellControl","Devices",Key(tag));}
    public static string Date(string s){
        DateTime d;
        if(DateTime.TryParseExact(s.Trim(),new[]{"yyyy-M-d","yyyy/M/d","MMM d, yyyy","MMMM d, yyyy","d MMM yyyy","d MMMM yyyy",Patterns["DateFormat"]},CultureInfo.InvariantCulture,DateTimeStyles.AllowWhiteSpaces,out d))return d.ToString("yyyy-MM-dd",CultureInfo.InvariantCulture);
        return "";
    }
    public static string[] Parse(string tag,string[] page){
        if(page==null||page.Length<2||!Regex.IsMatch(tag,"^[A-Z0-9]{7}$"))return null;
        var match=Regex.Match(page[0],Patterns["Tag"]);
        if(!match.Success||!String.Equals(match.Groups[1].Value,tag,StringComparison.OrdinalIgnoreCase))return null;
        var name=page[0].Substring(0,match.Index).Trim().Split('\n').Last().Trim();
        if(name.Length<3||name.Length>80||!page[1].Contains(name)||!name.Any(char.IsDigit)||name.Contains(tag))return null;
        string pic="";
        foreach(var url in page.Skip(2)){
            Uri u;
            if(!Uri.TryCreate(url,UriKind.Absolute,out u)||u.Scheme!="https"||!u.IsDefaultPort||u.Host!="i.dell.com"||u.UserInfo!="")continue;
            if(!Regex.IsMatch(u.AbsolutePath,@"^/is/image/DellContent/[\w./-]+/product-images/[\w./-]+/spi/[\w./-]+\.psd$",RegexOptions.IgnoreCase))continue;
            pic=u.GetLeftPart(UriPartial.Path)+"?fmt=png-alpha&wid=1050&fit=constrain,1";break;
        }
        var dates=Warranty(page[0]);
        return new[]{Key(tag),name,pic,dates[0],dates[1],dates[2]};
    }
    public static string[] Warranty(string input){
        var result=new[]{"","",""};
        var text=Regex.Replace(input,@"\s+"," ");
        string date=Patterns["Date"];
        var m=Regex.Matches(text,Patterns["Expiry"]+date);
        if(m.Count!=1)return result;
        var at=m[0].Index;var start=Math.Max(0,at-180);
        var scope=text.Substring(start,Math.Min(text.Length-start,at-start+100));
        if(!Regex.IsMatch(scope,Patterns["Scope"]))return result;
        var plan=Regex.Match(scope,@"(?i)(?:Dell Care|ProSupport|Premium Support|Basic Support|Basic Onsite)(?: Plus| Premium| Flex for Data Center)?");
        var begins=Regex.Match(scope,Patterns["Start"]+date);
        var end=Date(m[0].Groups[1].Value);
        if(end=="")return result;
        result[0]=plan.Success?plan.Value:"DellSupport";
        result[1]=begins.Success?Date(begins.Groups[1].Value):"";
        result[2]=end;
        if(String.CompareOrdinal(result[1],result[2])>0)result[1]="";
        return result;
    }
    public static byte[] Picture(string url){
        if(!Regex.IsMatch(url,@"^https://i\.dell\.com/is/image/DellContent/[\w./-]+\.psd\?fmt=png-alpha&wid=1050&fit=constrain,1$",RegexOptions.IgnoreCase))return null;
        ServicePointManager.SecurityProtocol=SecurityProtocolType.Tls12;
        var req=(HttpWebRequest)WebRequest.Create(url);req.AllowAutoRedirect=false;req.Timeout=8000;req.ReadWriteTimeout=8000;
        using(var response=req.GetResponse())using(var stream=response.GetResponseStream())using(var mem=new MemoryStream()){
            var buf=new byte[16384];int read;
            while((read=stream.Read(buf,0,buf.Length))>0){mem.Write(buf,0,read);if(mem.Length>6000000)return null;}
            byte[] a=mem.ToArray();
            if(a.Length<32||a[0]!=137||a[1]!=80||a[2]!=78||a[3]!=71||a[16]!=0||a[17]!=0||a[18]>12||a[20]!=0||a[21]!=0||a[22]>12)return null;
            return a;
        }
    }
}
}
