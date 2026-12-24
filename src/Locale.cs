using System;
using System.Collections.Generic;
using System.Globalization;
using System.Runtime.InteropServices;
using System.Xml;

namespace DellControl {
// UI strings and site-specific patterns are compiled into both executables.
static class EmbeddedText {
    public static Dictionary<string,string> Load(string name,out string language){
        var doc=new XmlDocument{PreserveWhitespace=true,XmlResolver=null};
        using(var stream=typeof(EmbeddedText).Assembly.GetManifestResourceStream(name+".xml")){
            if(stream==null)throw new InvalidOperationException("Missing resource: "+name);
            doc.Load(stream);
        }
        language=doc.DocumentElement.GetAttribute("language");
        var result=new Dictionary<string,string>(StringComparer.Ordinal);
        foreach(XmlElement item in doc.DocumentElement.SelectNodes("text"))
            result.Add(item.GetAttribute("id"),item.InnerText);
        return result;
    }
    public static Dictionary<string,string> Load(string name){
        string ignored;
        return Load(name,out ignored);
    }
}

static class L {
    public static readonly string[] Codes={"system","en","fr","es","zh-Hans","zh-Hant"};
    public static readonly string[] Names=new string[Codes.Length];
    static readonly Dictionary<string,Dictionary<string,string>> catalogs=
        new Dictionary<string,Dictionary<string,string>>(StringComparer.Ordinal);
    static L(){
        for(int i=1;i<Codes.Length;i++)
            catalogs.Add(Codes[i],EmbeddedText.Load(Codes[i],out Names[i]));
    }
    const string Preference=@"HKEY_CURRENT_USER\Software\DellControl";
    public static string Choice=ReadChoice();
    static volatile string current=Resolve(Choice);
    public static string Current { get { return current; } }
    public static bool Chinese { get { return current=="zh-Hans"||current=="zh-Hant"; } }
    static string ReadChoice(){
#if CHECK
        return "zh-Hans";
#else
        try{
            var value=Microsoft.Win32.Registry.GetValue(Preference,"Language",null) as string;
            if(Array.IndexOf(Codes,value)>=0)return value;
        }catch{}
        return "system";
#endif
    }
    [DllImport("kernel32.dll")] static extern ushort GetUserDefaultUILanguage();
    public static string Match(string name){
        var parts=(name??"").ToLowerInvariant().Split('-','_');
        switch(parts[0]){
            case "es":case "fr":return parts[0];
            case "zh":
                if(Array.IndexOf(parts,"hans")>=0)return "zh-Hans";
                foreach(string p in parts)if(p=="hant"||p=="tw"||p=="hk"||p=="mo"||p=="cht")return "zh-Hant";
                return "zh-Hans";
            default:return "en";
        }
    }
    static string Resolve(string code){
        if(code!="system")return Match(code);
        try{return Match(CultureInfo.GetCultureInfo(GetUserDefaultUILanguage()).Name);}
        catch{return Match(CultureInfo.CurrentUICulture.Name);}
    }
    public static bool Select(string code){
        if(Array.IndexOf(Codes,code)<0)return false;
        current=Resolve(code);Choice=code;
#if !CHECK
        try{Microsoft.Win32.Registry.SetValue(Preference,"Language",code);}
        catch{return false;}
#endif
        return true;
    }
    public static string Get(string key){
        if(String.IsNullOrEmpty(key))return key;
        string value;
        if(catalogs[current].TryGetValue(key,out value))return value;
        return catalogs["en"].TryGetValue(key,out value)?value:key;
    }
    // Old coverage files store the original labels alongside user-entered text.
    public static string CoverageLabel(string value){
        foreach(string key in new[]{"ManuallyVerified","DellSupport"})
            if(value==key||value==catalogs["zh-Hans"][key])return Get(key);
        return value;
    }
    public static string Level(object n){
        return Chinese?n+Get("LevelSuffix"):String.Format(Get("LevelFormat"),n);
    }
}
}
