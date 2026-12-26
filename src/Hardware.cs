using System;
using System.Linq;
using System.Management;
using System.Diagnostics;
using System.Security.Principal;
using System.Threading;
using System.Collections.Generic;
using System.IO;
using System.Text;
using System.Globalization;
using System.Text.RegularExpressions;

namespace DellControl {
static class Wmi {
    public const string Bios=@"root\dcim\sysman\biosattributes";
    public static ManagementObject First(string cls,string space=@"root\cimv2") {
        using(var q=new ManagementObjectSearcher(space,"SELECT * FROM "+cls))
        using(var rows=q.Get()) foreach(ManagementObject row in rows) return row;
        throw new IOException(cls+L.Get("UnavailableSuffix"));
    }
    public static string Read(string cls,string field,string space=@"root\cimv2") {
        try { using(var obj=First(cls,space)) return Convert.ToString(obj[field]).Trim(); } catch {return "";}
    }
    [System.Runtime.InteropServices.DllImport("kernel32.dll",SetLastError=true)]
    static extern bool GetPhysicallyInstalledSystemMemory(out ulong kilobytes);
    public static string InstalledMemory(){
        ulong kb;
        try{
            if(GetPhysicallyInstalledSystemMemory(out kb)&&kb>0)return (kb*1024UL).ToString(CultureInfo.InvariantCulture);
        }catch{}
        try{
            ulong bytes=0;
            using(var query=new ManagementObjectSearcher("SELECT Capacity FROM Win32_PhysicalMemory"))
            using(var rows=query.Get())foreach(ManagementObject row in rows)using(row){
                ulong capacity=Convert.ToUInt64(row["Capacity"]);
                if(capacity==0){bytes=0;break;}
                bytes=checked(bytes+capacity);
            }
            if(bytes>0)return bytes.ToString(CultureInfo.InvariantCulture);
        }catch{}
        return CapacityFallback(Read("Win32_ComputerSystem","TotalPhysicalMemory"));
    }
    public static string CapacityFallback(string bytes){
        ulong size;
        if(!ulong.TryParse(bytes,out size))return "";
        double gb=size/1073741824.0,next=Math.Ceiling(gb/4)*4;
        return gb>=7&&next-gb<=1.5?((ulong)next*1073741824UL).ToString(CultureInfo.InvariantCulture):bytes;
    }
    public static string MemoryLabel(string bytes){
        ulong size;
        if(!ulong.TryParse(bytes,out size)||size==0)return "";
        double gb=size/1073741824.0;
        return Math.Round(gb,1).ToString("0.#")+L.Get("MemorySuffix");
    }
    public static bool Admin {get{return new WindowsPrincipal(WindowsIdentity.GetCurrent()).IsInRole(WindowsBuiltInRole.Administrator);}}
    public static string Model=Read("Win32_ComputerSystem","Model");
    public static string Version=Read("Win32_BIOS","SMBIOSBIOSVersion");
    public static string Tag=Read("Win32_BIOS","SerialNumber").ToUpperInvariant();
    public static string Maker=Read("Win32_ComputerSystem","Manufacturer");
    public static bool Target {get{return Maker.StartsWith("Dell",StringComparison.OrdinalIgnoreCase);}}
    public static bool IsXps {get{return Model.IndexOf("DA16260",StringComparison.OrdinalIgnoreCase)>=0;}}
    public static bool IsPro {get{return Regex.IsMatch(Model,@"(?i)\bMB16250\b|Pro Max (?:16 Plus|Plus 16)\b");}}
    public static string Name {get{return IsXps?"Dell XPS 16":IsPro?"Dell Pro Max 16 Plus":(Target&&!Model.StartsWith("Dell",StringComparison.OrdinalIgnoreCase)?"Dell ":"")+Model;}}
    public static string Code {get{return IsXps?"DA16260":IsPro?"MB16250":"";}}
    public static string[] Modes={"Optimized","Cool","Quiet","UltraPerformance"};
    const string Attr="EnumerationAttribute WHERE AttributeName='ThermalManagement'";
    public static string Profile(){return Read(Attr,"CurrentValue",Bios);}
    public static void Profile(string value) {
        if(!Admin || !Target || !Modes.Contains(value))throw new InvalidOperationException(L.Get("WriteUnsupported"));
        using(var attr=First(Attr,Bios)) {
            if(Convert.ToBoolean(attr["ReadOnly"]) || !((string[])attr["PossibleValue"]).Contains(value))
                throw new IOException(L.Get("ProfileDisallowed"));
            if((string)attr["CurrentValue"]==value)return;
        }
        using(var api=First("BIOSAttributeInterface",Bios))
        using(var a=api.GetMethodParameters("SetAttribute")) {
            a["AttributeName"]="ThermalManagement"; a["AttributeValue"]=value;
            a["SecType"]=0u; a["SecHndCount"]=0u; a["SecHandle"]=new byte[0];
            using(var r=api.InvokeMethod("SetAttribute",a,null)) {
                if(r==null||r["Status"]==null||Convert.ToInt32(r["Status"])!=0)
                    throw new IOException(L.Get("ProfileRejected"));
            }
        }
        Thread.Sleep(400);
        if(Profile()!=value)throw new IOException(L.Get("ProfileMismatch"));
    }
}

class Power {
    readonly Dictionary<string,PerformanceCounter> meters=new Dictionary<string, PerformanceCounter>();
    int step,batteryStep;
    bool relative;
    double wh=double.NaN, design=double.NaN, cycles=double.NaN;
    string battery;
    // Query only these columns. Some firmware fails when WMI requests all static fields.
    static double BatteryField(string cls,string field,string id){
        try{
            using(var q=new ManagementObjectSearcher(@"root\WMI","SELECT InstanceName,"+field+" FROM "+cls))
            using(var rows=q.Get())foreach(ManagementObject row in rows)using(row){
                if(!String.Equals(Convert.ToString(row["InstanceName"]),id,StringComparison.OrdinalIgnoreCase))continue;
                if(row[field]!=null)return field=="Capabilities"?Convert.ToDouble(row[field]):Valid(Convert.ToDouble(row[field]));
            }
        }catch{}
        return double.NaN;
    }
    public static double Health(double full,double rated){
        return Valid(full)>0&&Valid(rated)>0?Math.Min(100,100*full/rated):double.NaN;
    }
    static double Valid(double d) {return d>=0&&d<0x7fffffff?d:double.NaN;}
#if CHECK
    public bool SkipPerformanceCounters;
#endif
    readonly EnergyMeter emi=new EnergyMeter();
    public volatile string source="Sampling",details="";
    string provider="",counterInfo="";
    string fallbackInfo="";
    int retry;
    internal static string Domain(string id){
        string name=Regex.Replace(id.ToLowerInvariant(),@"[\s_\-\.]","");
        var m=Regex.Match(name,@"^(?:rapl)?(?:package|pkg)\d*(pp0|pp1|pkg|package|cores|dram)?$");
        if(!m.Success)return null;
        string k=m.Groups[1].Value;
        return k==""||k=="package"?"pkg":k=="cores"?"pp0":k;
    }
    void Fallback(Dictionary<string,double> v){
        if(provider==""&&retry++%15!=0)return;
        fallbackInfo="";
        foreach(var name in new[]{"Windows WMI","LibreHardwareMonitor","OpenHardwareMonitor"}){
            if(provider!=""&&name!=provider)continue;
            bool windows=name=="Windows WMI";
            try{
                string query=windows?"SELECT Name,Power FROM Win32_PerfFormattedData_PowerMeterCounter_EnergyMeter":"SELECT Name,Value,Identifier FROM Sensor WHERE SensorType='Power'";
                using(var search=new ManagementObjectSearcher(windows?@"root\cimv2":@"root\"+name,query))
                using(var rows=search.Get()){
                    var extra=new Dictionary<string,double>();
                    foreach(ManagementObject row in rows)using(row){
                        string label=Convert.ToString(row["Name"]);
                        if(!windows&&!Regex.IsMatch(Convert.ToString(row["Identifier"]),@"^/(intelcpu|amdcpu)/\d+/power/",RegexOptions.IgnoreCase))continue;
                        string k=windows?Domain(label):label=="CPU Package"?"pkg":label=="CPU Cores"?"pp0":null;
                        object raw=row[windows?"Power":"Value"];
                        if(k==null||raw==null||v.ContainsKey(k))continue;
                        double w=Convert.ToDouble(raw)/(windows?1000:1);
                        if(w>=0&&w<2000&&(k!="pkg"||w>0))extra[k]=w+(extra.ContainsKey(k)?extra[k]:0);
                    }
                    foreach(var item in extra)v[item.Key]=item.Value;
                }
            }catch(Exception ex){fallbackInfo+=name+"="+ex.GetType().Name+" ";}
            if(v.ContainsKey("pkg")){source=provider=name;return;}
            if(provider==name)provider="";
        }
    }
    void Cpu(Dictionary<string,double> v){
#if CHECK
        if(!SkipPerformanceCounters)
#endif
        {
        if((step-1)%30==0){
            try{
                var cat=new PerformanceCounterCategory("Energy Meter");
                var ids=cat.GetInstanceNames();
                counterInfo=String.Join(",",ids.Where(i=>Domain(i)!=null));
                if(counterInfo=="")counterInfo=L.Get("NoMatchingCpuChannel");
                foreach(var id in ids.Where(i=>Domain(i)!=null&&!meters.ContainsKey(i))){
                    var c=new PerformanceCounter("Energy Meter","Power",id,true);
                    try{c.NextValue();meters[id]=c;}catch{c.Dispose();}
                }
            }catch(Exception ex){counterInfo=ex.GetType().Name;}
        }
        foreach(var kv in meters.ToArray())try{
            var key=Domain(kv.Key);
            var value=Valid(kv.Value.NextValue())/1000;
            if(value<2000&&(key!="pkg"||value>0))v[key]=value+(v.ContainsKey(key)?v[key]:0);
        }catch{kv.Value.Dispose();meters.Remove(kv.Key);}
        }
        if(v.ContainsKey("pkg"))source="Windows Energy Meter";
        else{
            source=step<3?"Sampling":"Unavailable";
            try{foreach(var item in emi.Sample())if(!v.ContainsKey(item.Key)&&item.Value>0)v[item.Key]=item.Value;}catch{}
            if(v.ContainsKey("pkg"))source="Windows EMI";
            else Fallback(v);
        }
        details="CPU power: "+L.Get(source)+" | Energy Meter: "+counterInfo+" | EMI: "+emi.status+(source=="Unavailable"?" | "+fallbackInfo:"");
    }
    internal Dictionary<string,double> ReadCpu() {
        var v=new Dictionary<string,double>();step++;
        try{Cpu(v);}catch(Exception ex){source="Unavailable";details=ex.GetType().Name;}
        return v;
    }
    public Dictionary<string,double> Read() {
        var v=ReadCpu();
        ReadBattery(v);
        return v;
    }
    internal void ReadBattery(Dictionary<string,double> v) {
        batteryStep++;
        try {
            using(var b=Wmi.First("BatteryStatus",@"root\WMI")){
                string id=Convert.ToString(b["InstanceName"]);
                if(id!=battery||batteryStep%30==1){
                    battery=id;
                    wh=BatteryField("BatteryFullChargedCapacity","FullChargedCapacity",id)/1000;
                    design=BatteryField("BatteryStaticData","DesignedCapacity",id)/1000;
                    cycles=BatteryField("BatteryCycleCount","CycleCount",id);
                    var flags=BatteryField("BatteryStaticData","Capabilities",id);
                    relative=!Double.IsNaN(flags)&&((uint)flags&0x40000000u)!=0;
                }
                v["design"]=design;v["health"]=Health(wh,design);
                var charge=(bool)b["Charging"];var discharge=(bool)b["Discharging"];
                v["ac"]=(bool)b["PowerOnline"]?1:0; v["flow"]=discharge?-1:charge?1:0;
                v["watts"]=discharge?-Valid(Convert.ToDouble(b["DischargeRate"]))/1000:charge?Valid(Convert.ToDouble(b["ChargeRate"]))/1000:0;
                v["rem"]=Valid(Convert.ToDouble(b["RemainingCapacity"]))/1000;
                v["volts"]=Valid(Convert.ToDouble(b["Voltage"]))/1000;
                v["cap"]=wh;v["cycles"]=cycles;
                if(wh>0)v["pct"]=Math.Min(100,100*v["rem"]/wh);
                if(relative) {
                    v.Remove("cap");v.Remove("design");v.Remove("rem");v.Remove("watts");
                }
            }
        }catch{}
    }
}

// Same scan order as DellFanCtl.ps1. Data slots stay stable even for sparse firmware indexes.
class Layout {
    public Dictionary<int,int[]> tables=new Dictionary<int,int[]>();
    public int[] fans {get{return tables.Keys.OrderBy(i=>i).ToArray();}}
    public int[] probes=new int[0];
    // Keep all firmware states visible. A nominal RPM record is not a write capability.
    public int NominalTop(int id){return tables[id].Length-1;}
    public bool HasZero(int id){
        return tables.ContainsKey(id)&&NominalTop(id)>=1&&tables[id][0]>=0&&tables[id][0]<tables[id][1];
    }
    public bool Allowed(int id,int level){
        return tables.ContainsKey(id)&&level>=0&&level<=NominalTop(id)&&(level!=0||HasZero(id));
    }
    // Positive levels are contiguous because Detect stops at the first gap.
    public int Top(int id){return Math.Max(0,NominalTop(id));}
    public int Low(int id){return NominalTop(id)>=1?1:0;}
    public int MinTarget(int id){return tables[id][Low(id)];}
    // BH=83 takes its own RPM argument, independent of the firmware's stage 0.
    public const int MinimumRpm=0;
    public bool InRange(int id,int target){
        return RpmEligible(id)&&target>=MinimumRpm&&target<=MaxRpm(id);
    }
    // A nominal table bounds the editor. BH=83 is a write, never a discovery probe.
    public bool RpmEligible(int id){
        if(!Wmi.Target||!CanPlan||!tables.ContainsKey(id)||Top(id)<2)return false;
        var speeds=tables[id];
        for(int level=2;level<speeds.Length;level++)
            if(speeds[level]<=speeds[level-1])return false;
        return true;
    }
    // Only the measured configuration gets a continuous curve by default.
    public bool Measured(int id){
        return id==0&&Wmi.IsXps&&Wmi.Version.Trim()=="1.13.0"&&
            InRange(id,3428)&&MinTarget(id)==2800&&MaxRpm(id)==3900;
    }
    public int MaxRpm(int id){return tables[id].LastOrDefault();}
    public bool CanPlan {get{return tables.Count>0&&probes.Contains(0)&&
        fans.All(i=>NominalTop(i)>=1&&tables[i].Skip(1).All(x=>x>0&&x<=30000));}}
    public string Stamp {get{return String.Join("_",probes)+"-"+String.Join("-",fans.Select(i=>i+"_"+String.Join("_",tables[i])));}}
    public static Layout Detect(Func<uint,int,int> read){
        var l=new Layout();int empty=0;
        for(int i=0;i<16;i++){
            int state=read(0xa3,i),rpm=read(0x2a3,i);
            var stages=new List<int>();
            if(state>=0){
                for(int k=0;k<=6;k++){
                    var r=read(0x4a3,i|(k<<8));if(r<0)break;
                    if(k>0&&r<=stages.Last())break;
                    stages.Add(r);
                }
            }
            if(state<0||(i>=4&&rpm<=0&&!stages.Any(n=>n>0))){
                if(i>=4&&++empty>=3)break;continue;
            }
            empty=0;l.tables.Add(i,stages.ToArray());
        }
        l.probes=Enumerable.Range(0,10).Where(i=>Temp(read,i)>0).ToArray();
        return l;
    }
    static int Temp(Func<uint,int,int> read,int i){
        int t=read(0x10a3,i)&255;
        if(t==153){Thread.Sleep(100);t=read(0x10a3,i)&255;}
        return t>0&&t<=127?t:-1;
    }
    public int[] Read(Func<uint,int,int> read){
        var a=Enumerable.Repeat(-1,42).ToArray();
        foreach(int i in probes)a[i]=Temp(read,i);
        foreach(int i in fans){a[10+i]=read(0x2a3,i);a[26+i]=read(0xa3,i);}
        return a;
    }
    public bool Complete(int[] a){
        return a.Length==42&&CanPlan&&probes.All(i=>a[i]>0&&a[i]<=127)&&fans.All(i=>a[10+i]>=0&&a[10+i]<=30000&&a[26+i]>=0&&a[26+i]<=NominalTop(i));
    }
}
// Dell TechHub ICharger: 0x24A3, BL=0, BH=3 (dynamic) or 6 (static).
// These are design watts reported by the firmware, independent of battery flow.
struct AdapterPower {
#if QT_BRIDGE
    [System.Runtime.InteropServices.DllImport("kernel32.dll")]
    static extern bool GetSystemPowerStatus([System.Runtime.InteropServices.Out] byte[] data);
    public static int Source(){
#if CHECK
        return -1;
#else
        var data=new byte[12];
        return GetSystemPowerStatus(data)&&data[0]<=1?data[0]:-1;
#endif
    }
#endif
    public readonly int Current,Rated;
    public readonly bool? Present,Psid;
    public int Watts{get{return Current>0?Current:Rated;}}
    static int Decode(uint ax){
        int w=(int)(ax&0xffffu);
        return w>0&&w<=1000?w:0; // excludes echo, unavailable (FFFE) and error (FFFF)
    }
    public AdapterPower(uint current,uint rated,uint flags){
        bool valid=(rated&0xffffu)<=1000 && (flags&0xffffu)!=0xffff && (flags&0xffffu)!=0x600;
        Present=valid?(bool?)((flags&1)!=0):null;
        Psid=valid?(bool?)((flags&2)!=0):null;
        Current=Present==false?0:Decode(current);
        Rated=Present==false?0:Decode(rated);
    }
}
sealed class StageRefusal : IOException {
    readonly int id,stage;
    public StageRefusal(int fan,int level,uint ax)
        :base(String.Format(L.Get("StageRejected"),fan+1,level,ax)){
        id=fan;stage=level;
    }
    public string Notice(Layout layout,bool restored){
        // Only a continuous slider uses a different firmware request.
        if(!restored||!layout.RpmEligible(id))return Message;
        return String.Format(L.Get("StageRejectedHint"),id+1,stage);
    }
}
class Dell : IDisposable {
    ManagementObject port;
    public Layout layout;
    public bool verified{get{return Wmi.Target&&layout.CanPlan&&(!Wmi.IsXps||(layout.tables.ContainsKey(0)&&layout.tables.ContainsKey(1)&&Enumerable.Range(0,8).All(i=>layout.probes.Contains(i))));}}
    public Dell(){
        port=Wmi.First("LegacyDiags",@"root\dcim\sysman\diagnostics");
        if(!Signature(0xfea3)&&!Signature(0xffa3))throw new IOException(L.Get("MissingSignature"));
        layout=Layout.Detect(Get);
    }
    public void Dispose(){if(port!=null)port.Dispose();}
    static uint U32(object o){
        var bytes=o as byte[];if(bytes==null||bytes.Length<4)throw new IOException(L.Get("InvalidSmmResponse"));
        return BitConverter.ToUInt32(bytes,0);
    }
    bool Signature(uint cmd){uint dx;return Call(cmd,0,out dx)==0x44494147&&dx==0x44454c4c;}
    public static int Decode(uint cmd,uint ax){
        if(ax==cmd||(ax&0xffffu)==0xffffu)return -1;
        return (int)(ax&(cmd==0xa3||cmd==0x10a3?0xffu:0xffffu));
    }
    uint Call(uint command,int arg,out uint dx){
        uint bx;return Query(command,arg,out dx,out bx);
    }
    uint Query(uint command,int arg,out uint dx,out uint bx,uint cx=0){
        using(var a=port.GetMethodParameters("Execute")){
            foreach(string reg in new[]{"Eax","Ebx","Ecx","Edx"}){
                a[reg+"Len"]=4u;
                a[reg+"Val"]=BitConverter.GetBytes(reg=="Eax"?command:reg=="Ebx"?(uint)arg:reg=="Ecx"?cx:0u);
            }
            using(var res=port.InvokeMethod("Execute",a,null)){
                uint ax=U32(res["EaxVal"]);dx=U32(res["EdxVal"]);
                bx=uint.MaxValue;
                if(command==0x24a3&&arg==0x600){
                    var raw=res["EbxVal"] as byte[];
                    if(raw!=null&&raw.Length>=2)bx=BitConverter.ToUInt16(raw,0);
                }
                return ax;
            }
        }
    }
    public AdapterPower ReadAdapter(){
        // Keep optional adapter failures isolated from temperature validity and fan control.
        uint current=0xffff,rated=0xffff,flags=uint.MaxValue,dx;
        try{current=Call(0x24a3,0x300,out dx);}catch(Exception){}
        try{rated=Query(0x24a3,0x600,out dx,out flags);}catch(Exception){}
        return new AdapterPower(current,rated,flags);
    }
    int Get(uint cmd,int arg=0){uint dx;return Decode(cmd,Call(cmd,arg,out dx));}
    public string Trace="";
    uint lastAx;
    int Write(uint cmd,int arg=0){
        uint dx;uint ax=lastAx=Call(cmd,arg,out dx);
        string entry=String.Format("0x{0:X4} EBX=0x{1:X4} EAX=0x{2:X8} EDX=0x{3:X8}",cmd,arg,ax,dx);
        if(Trace.Length>3000)Trace=Trace.Substring(Trace.IndexOf('\n',800)+1);
        Trace+=entry+"\n";
        // Only a stage write has a matching readback. Never infer successful takeover/restore from an ambiguous response.
        if(cmd!=0x01a3 && ax>int.MaxValue)return -1;
        return Decode(cmd,ax);
    }
    public int[] Sample(){return layout.Read(Get);}
    public void Take(){
        if(!verified||(Write(0x30a3)<0&&Write(0x34a3)<0))throw new IOException(L.Get("TakeoverFailed"));
    }
    public void Set(int i,int level){
        if(!verified||!layout.Allowed(i,level))
            throw new IOException(L.Get("FanPrefix")+(i+1)+L.Get("LevelInSentence")+level+L.Get("InvalidStage"));
        if(Write(0x01a3,i|(level<<8))<0){
            // A failed request ends this session. It does not change the fan table.
            throw new StageRefusal(i,level,lastAx);
        }
        if(lastAx>int.MaxValue){
            // The original script masks unsigned replies. Confirm without repeating a write.
            int stage=Get(0x00a3,i);
            if(stage!=level){Thread.Sleep(100);stage=Get(0x00a3,i);}
            Trace+="Fan "+(i+1)+" readback="+stage+"\n";
            if(stage!=level)throw new IOException(String.Format(L.Get("StageUnconfirmed"),i+1,level,stage,lastAx));
        }
    }
    public void ChangeProfile(int mode){Wmi.Profile(Wmi.Modes[mode]);}
    public void SetTarget(int id,int rpm){
        if(!verified)throw new IOException(L.Get("InvalidTarget"));
        SendTarget(layout,id,rpm,(command,arg,cx)=>{
            uint dx,bx;
            return Query(command,arg,out dx,out bx,cx);
        },ref Trace);
    }
    public static void SendTarget(Layout layout,int id,int rpm,Func<uint,int,uint,uint> execute,ref string trace){
        if(!layout.InRange(id,rpm))throw new IOException(L.Get("InvalidTarget"));
        int arg=0x8300|id;
        uint ax=execute(0x01a3,arg,(uint)rpm);
        if(trace.Length>3000)trace=trace.Substring(trace.IndexOf('\n',800)+1);
        trace+=String.Format("0x01A3 EBX=0x{0:X4} ECX={1} EAX=0x{2:X8}\n",arg,rpm,ax);
        if(ax!=0)throw new IOException(String.Format(L.Get("TargetUnconfirmed"),id+1,rpm,ax));
    }
    public bool Restore(){
        if(!verified)return false;
        for(int n=0;n<3;n++){
            try{if(Write(0x31a3)>=0||Write(0x35a3)>=0)return true;}catch{}
            Thread.Sleep(250);
        }
        foreach(int i in layout.fans)try{if(layout.Top(i)>0)Set(i,layout.Top(i));}catch{}
        return false;
    }
}

// 00A3 is a coarse state, not a target-RPM acknowledgement. In the measured
// 3428 RPM run the state changed from 1 to 2 and settling took about 10 seconds.
sealed class RpmFeedback {
    readonly int target,nominalLow;
    public int Target{get{return target;}}
    public bool Limited{get;private set;}
    int misses,above;
    bool moving;
    public RpmFeedback(int desired,int initial,int low=0){target=desired;moving=initial>0;nominalLow=low;}
    public void Check(int id,int actual,double elapsed){
        if(actual<0||actual>30000||(target>0&&actual==0&&(moving||elapsed>=5)))
            throw new IOException(L.Get("FanPrefix")+(id+1)+L.Get("AbnormalRpm"));
        if(actual>0)moving=true;
        if(elapsed<13)return;
        // A low request may settle ABOVE the setpoint (e.g. 110 requested, 287 read).
        // Let the EC maintain its floor. Never use that observation as another fan's minimum.
        bool low=target<nominalLow;
        int tolerance=Math.Max(low?40:150,target/20);
        if(low&&actual>target+tolerance&&actual<=nominalLow+Math.Max(150,nominalLow/20)){
            misses=0;above=Math.Min(3,above+1);Limited=above==3;return;
        }
        above=0;Limited=false;
        if(Math.Abs(actual-target)<=tolerance){misses=0;return;}
        if(++misses>=3)
            throw new IOException(String.Format(L.Get("TargetMismatch"),id+1,target,actual));
    }
}

class Plan {
    public Layout layout;
    public int[] levels,targets;
    public FanCurve[] curves;
    int governed;
    public int Desired(int index){
        if(curves==null)return Target(index);
        return curves[index].continuous?curves[index].At(governed):0;
    }
    public int Target(int index){return targets==null?0:targets[index];}
    // The new wire format distinguishes an explicit 0 RPM from a stage ('s').
    public const int ByStage=-1;
    public bool IsRpm(int index){return curves!=null?curves[index].continuous:targets!=null&&targets[index]!=ByStage;}
    public bool UsesZero(int index){return !curve&&!IsRpm(index)&&levels[index]==0;}
    public bool RequestsStop{get{return Enumerable.Range(0,levels.Length).Any(i=>IsRpm(i)&&(curves==null?Target(i)==0:curves[i].rpm[0]==0));}}
    public bool HasZeroRequest{get{return Enumerable.Range(0,levels.Length).Any(UsesZero);}}
    public int threshold=70,delta=3,seconds=0;
    public bool curve;
    public Plan(Layout l){layout=l;levels=l.fans.Select(i=>l.Top(i)).ToArray();}
    public bool Valid(){
        var ids=layout.fans;
        if(!layout.CanPlan||levels.Length!=ids.Length||threshold<50||threshold>80||delta<1||delta>10||(seconds!=0&&seconds<10)||seconds>3600)return false;
        if(curves!=null&&(!curve||curves.Length!=ids.Length||seconds!=0&&seconds<30||
            !curves.Select((c,i)=>c!=null&&c.Valid(layout,ids[i])).All(v=>v)))return false;
        if(targets!=null&&(curve||targets.Length!=ids.Length||!targets.Any(v=>v>=0)||(seconds!=0&&seconds<30)))return false;
        for(int i=0;i<ids.Length;i++){
            if(!layout.Allowed(ids[i],levels[i])||(levels[i]==0&&!UsesZero(i)))return false;
            if(targets!=null&&IsRpm(i)&&!layout.InRange(ids[i],Target(i)))return false;
        }
        return true;
    }
    public static Plan Parse(Layout layout,string[] args){
        if((args.Length!=7&&args.Length!=8)||args[6]!=layout.Stamp)return null;
        try{
            var n=args.Skip(1).Take(4).Select(Int32.Parse).ToArray();
            if(n[3]<0||n[3]>1)return null;
            var p=new Plan(layout){threshold=n[0],delta=n[1],seconds=n[2],curve=n[3]==1,
                levels=args[5].Split(',').Select(Int32.Parse).ToArray()};
            if(args.Length==8){
                if(args[7].StartsWith("map=",StringComparison.Ordinal))p.curves=args[7].Substring(4).Split('/').Select(FanCurve.Decode).ToArray();
                else if(args[7].StartsWith("speed=",StringComparison.Ordinal))
                    p.targets=args[7].Substring(6).Split(',').Select(x=>x=="s"?ByStage:Int32.Parse(x,NumberStyles.None,CultureInfo.InvariantCulture)).ToArray();
                else if(args[7].StartsWith("rpm=",StringComparison.Ordinal))
                    p.targets=args[7].Substring(4).Split(',').Select(x=>Int32.Parse(x,NumberStyles.None,CultureInfo.InvariantCulture)).Select(v=>v==0?ByStage:v).ToArray();
                else return null;
            }
            return p.Valid()?p:null;
        }catch(FormatException){return null;}catch(OverflowException){return null;}
    }
    public void Update(Plan next){
        if(next.layout!=layout||!next.Valid())throw new InvalidDataException(L.Get("InvalidSettings"));
        threshold=next.threshold;delta=next.delta;curve=next.curve;
        levels=next.levels;targets=next.targets;seconds=next.seconds;curves=next.curves;governed=0;
    }
    public int[] Order(){
        return Enumerable.Range(0,levels.Length).OrderBy(i=>UsesZero(i)?2:IsRpm(i)?1:0).ToArray();
    }
    public int Level(int index,int peak,int last){
        if(!curve)return levels[index];
        int id=layout.fans[index];
        if(curves!=null)return FanCurve.Nearest(layout,id,curves[index].At(governed));
        return peak>=threshold?layout.Top(id):peak<=threshold-delta||last<=0||!layout.Allowed(id,last)?layout.Low(id):last;
    }
    public bool StageMatches(int id,int requested,int state,int rpm,double elapsed,double sinceWrite){
        if(requested==0){
            // XPS can acknowledge stage 0 and continue spinning at ~2420 RPM with state 1.
            // Only tolerate this for an explicit zero request.
            return rpm>=0&&rpm<=30000&&(sinceWrite<8||state==0||
                (state==1&&rpm<=layout.tables[id][1]));
        }
        return !(elapsed>=8&&rpm==0)&&!(sinceWrite>=8&&state!=requested);
    }
    public int Check(int[] sample){
        if(!layout.Complete(sample))throw new IOException(L.Get("IncompleteSensors"));
        int peak=layout.probes.Max(i=>sample[i]);
        if(peak>=governed||peak<=governed-delta)governed=peak;
        return peak;
    }
    public override string ToString(){return String.Join(" ",new[]{threshold,delta,seconds,curve?1:0})+" "+String.Join(",",levels)+" "+layout.Stamp+(curves!=null?" map="+String.Join("/",curves.Select(c=>c.ToString())):targets==null?"":" speed="+String.Join(",",targets.Select(x=>x==ByStage?"s":x.ToString(CultureInfo.InvariantCulture))));}
}

// Runs in a separate process. Loss of the UI heartbeat or the pipe ends the override.
static class Guard {
    static readonly ManualResetEvent stop=new ManualResetEvent(false);
    static long pulse;
    // The UI permits one outstanding request. The reader never touches WMI.
    static string pending;
    static void Listen(){
        try{
            string line;
            while((line=Console.ReadLine())!=null){
                if(line=="beat"){Interlocked.Exchange(ref pulse,Stopwatch.GetTimestamp());continue;}
                if(line.Length>3000||(!line.StartsWith("plan ",StringComparison.Ordinal)&&!line.StartsWith("mode ",StringComparison.Ordinal)))break;
                if(Interlocked.CompareExchange(ref pending,line,null)!=null)break;
            }
        }catch{}
        stop.Set();
    }
    static double Deadline(double now,int seconds){return seconds==0?Double.PositiveInfinity:now+seconds;}
    static bool Alive(){return !stop.WaitOne(0)&&(Stopwatch.GetTimestamp()-Interlocked.Read(ref pulse))<5*Stopwatch.Frequency;}
    public static int Run(string[] args){
#if CHECK
        if((args.Length!=7&&args.Length!=8)||!Console.IsInputRedirected||!Console.IsOutputRedirected)return 4;
#else
        if(!Wmi.Admin||!Wmi.Target||(args.Length!=7&&args.Length!=8)||!Console.IsInputRedirected||!Console.IsOutputRedirected)return 4;
#endif
        if(Console.ReadLine()!="beat")return 4;
        pulse=Stopwatch.GetTimestamp();
        new Thread(Listen){IsBackground=true}.Start();
#if CHECK
        using(var gate=new Mutex(false,@"Local\Dell_Control_SimulatedSession_v1")){
#else
        using(var gate=new Mutex(false,@"Global\Dell_Control_FanSession_v1")){
#endif
            try{if(!gate.WaitOne(0))return 4;}catch(AbandonedMutexException){}
#if CHECK
            using(var port=new TestPort()){
#else
            using(var port=new Dell()){
#endif
                var p=Plan.Parse(port.layout,args);
                if(!port.verified||p==null)return 4;
                var ids=port.layout.fans;
                bool taken=false,restored=false;
                string err="";
                StageRefusal rejected=null;
                try{
                    var timer=Stopwatch.StartNew();
                    int[] last=Enumerable.Repeat(-1,ids.Length).ToArray();double[] changed=new double[ids.Length];
                    var feedback=new RpmFeedback[ids.Length];
                    var thirdCheck=new int[ids.Length];
                    var order=p.Order();
                    double end=Deadline(0,p.seconds);
#if QT_BRIDGE
                    long nextAdapter=0;
                    int lastSource=-1;
                    int adapterWatts=0;
#endif
                    while(Alive()&&timer.Elapsed.TotalSeconds<end){
                        string command=Interlocked.Exchange(ref pending,null),reply=null;
                        bool reassert=false;
                        if(command!=null&&command.StartsWith("plan ",StringComparison.Ordinal)){
                            var next=Plan.Parse(port.layout,command.Split(' '));
                            if(next==null)reply="@invalid";
                            else{
                                if(next.seconds!=p.seconds)end=Deadline(timer.Elapsed.TotalSeconds,next.seconds);
                                p.Update(next);order=p.Order();reply="@applied";
                            }
                        }else if(command!=null){
                            int mode;
                            if(!Int32.TryParse(command.Substring(5),out mode)||mode<0||mode>=Wmi.Modes.Length)reply="@invalid";
                            else{
                                // Some firmware resets fan ownership on a thermal profile write.
                                // Serialize it here, then resample and reapply the current policy once.
                                try{
                                    port.ChangeProfile(mode);
                                    reply="@mode "+mode;
                                }catch(Exception ex){
                                    reply="@modeError "+Convert.ToBase64String(Encoding.UTF8.GetBytes(ex.Message));
                                }
                                reassert=true;
                            }
                        }
                        if(!Alive()||timer.Elapsed.TotalSeconds>=end)break;
                        var sample=port.Sample();
                        var peak=p.Check(sample);
#if QT_BRIDGE
                        // Only a fixed maximum target on every fan can bypass the
                        // reduced-speed cutoff. Curves always retain the cutoff.
                        if(peak>=90 && (p.curve || !Enumerable.Range(0,ids.Length).All(i=>
                            p.IsRpm(i)?p.Target(i)==port.layout.MaxRpm(ids[i]):p.levels[i]==port.layout.Top(ids[i]))))
                            throw new IOException(L.Get("ThermalCutoff"));
#endif
                        if(!Alive()||timer.Elapsed.TotalSeconds>=end)break;
                        if(!taken||reassert){taken=true;port.Take();}
                        int limited=0;
                        bool full=true;
                        foreach(int i in order){
                            if(!Alive()||timer.Elapsed.TotalSeconds>=end)break;
                            int id=ids[i],target=p.Desired(i);
                            int level=p.Level(i,peak,last[i]);
                            if(p.IsRpm(i)){
                                // Suppress tiny oscillations and pace automatic changes.
                                if(p.curves!=null&&!reassert&&feedback[i]!=null&&reply!="@applied"){
                                    int old=feedback[i].Target;
                                    if((old>0&&sample[10+id]==0)||sample[10+id]>30000)feedback[i].Check(id,sample[10+id],timer.Elapsed.TotalSeconds-changed[i]);
                                    // Never leave a zero request latched as the temperature climbs.
                                    if(old>0&&target>0&&(sample[10+id]==0||target!=port.layout.MaxRpm(id)&&(Math.Abs(target-old)<60||timer.Elapsed.TotalSeconds-changed[i]<3)))target=old;
                                }
                                full&=target==port.layout.MaxRpm(id);
                                if(reassert||feedback[i]==null||feedback[i].Target!=target){
                                    port.SetTarget(id,target);
                                    feedback[i]=new RpmFeedback(target,sample[10+id],port.layout.MinTarget(id));
                                    changed[i]=timer.Elapsed.TotalSeconds;
                                }else{
                                    feedback[i].Check(id,sample[10+id],timer.Elapsed.TotalSeconds-changed[i]);
                                    if(feedback[i].Limited)limited|=1<<id;
                                }
                                continue;
                            }
                            full&=level==port.layout.Top(id);
                            if(reassert||feedback[i]!=null||level!=last[i]){
                                if(level==3&&Wmi.IsPro)
                                    port.Trace+=String.Format("Fan {0} request=3 pre-stage={1} pre-rpm={2} peak={3}C t={4:F1}s\n",id+1,sample[26+id],sample[10+id],peak,timer.Elapsed.TotalSeconds);
                                port.Set(id,level);last[i]=level;changed[i]=timer.Elapsed.TotalSeconds;
                                feedback[i]=null;
                                thirdCheck[i]=level==3&&Wmi.IsPro?1:0;
                            }else{
                                double elapsed=timer.Elapsed.TotalSeconds,sinceWrite=elapsed-changed[i];
                                if(thirdCheck[i]==1||thirdCheck[i]==2&&sinceWrite>=8){
                                    port.Trace+=String.Format("Fan {0} request=3 readback={1} rpm={2} peak={3}C after={4:F1}s\n",id+1,sample[26+id],sample[10+id],peak,sinceWrite);
                                    thirdCheck[i]=sinceWrite>=8?0:2;
                                }
                                if(!p.StageMatches(id,level,sample[26+id],sample[10+id],elapsed,sinceWrite))
                                    throw new IOException(String.Format(L.Get("StageMismatch"),id+1,level,sample[26+id],sample[10+id]));
                            }
                        }
                        if(!Alive()||timer.Elapsed.TotalSeconds>=end)break;
#if QT_BRIDGE
                        // During control only this process may issue LegacyDiags calls.
                        int source=AdapterPower.Source();
                        if(source!=lastSource||timer.ElapsedMilliseconds>=nextAdapter){
                            lastSource=source;
                            adapterWatts=port.ReadAdapter().Watts;
                            nextAdapter=timer.ElapsedMilliseconds+(source==1&&adapterWatts==0?2000:10000);
                        }
#endif
                        if(reply!=null)Console.WriteLine(reply);
                        int left=p.seconds==0?-1:(int)Math.Ceiling(end-timer.Elapsed.TotalSeconds);
                        // A previous tray UI may still launch the helper after an in-place update.
#if QT_BRIDGE
                        string sampleLine=String.Join(",",sample)+","+left+","+adapterWatts+","+limited;
                        // Report the effective targets after hysteresis and RPM pacing.
                        var goals=Enumerable.Range(0,ids.Length).Select(i=>feedback[i]==null?"s"+last[i]:"r"+feedback[i].Target);
                        Console.WriteLine(sampleLine+","+(full?1:0)+"|"+String.Join(",",goals));
#else
                        string sampleLine=String.Join(",",sample)+","+left+",0,"+limited;
                        Console.WriteLine(args[0]=="--guard-v2"?sampleLine+","+(full?1:0):sampleLine);
#endif
                        stop.WaitOne(1000);
                    }
                    if(!stop.WaitOne(0)&&!Alive())err=L.Get("HeartbeatTimeout");
                }catch(StageRefusal ex){rejected=ex;}
                catch(Exception ex){err=ex.Message;}
                finally{restored=!taken||port.Restore();}
                if(rejected!=null)err=rejected.Notice(port.layout,restored);
                if(!restored||err!=""||p.targets!=null||p.HasZeroRequest||p.curves!=null||Wmi.IsPro)Console.WriteLine("#"+Convert.ToBase64String(Encoding.UTF8.GetBytes(port.Trace)));
                if(err!="")Console.WriteLine("!"+Convert.ToBase64String(Encoding.UTF8.GetBytes(err)));
                return !restored?2:!taken?4:0;
            }
        }
    }
}
}
