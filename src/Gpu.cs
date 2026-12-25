using System;
using System.Linq;
using System.Globalization;
using System.IO;
using System.Text;
using System.Management;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Threading.Tasks;
#if !QT_BRIDGE
using System.Windows;

#endif
namespace DellControl {
sealed class GpuReading {
    public double Watts=double.NaN, Temperature=double.NaN;
    public string Status="";
    public bool GtMax;
    public static double Degrees(double value){return value>0&&value<=150?value:double.NaN;}
    public static double Power(double value){return value>=0&&value<2000?value:double.NaN;}
}

// Optional Dell TechHub bridge to Intel IPF. Only read the integrated GT sensor.
sealed class DellGtTemperature : IDisposable {
    [DllImport("kernel32.dll",CharSet=CharSet.Unicode)]
    static extern IntPtr LoadLibraryEx(string path,IntPtr reserved,uint flags);
    [DllImport("kernel32.dll",ExactSpelling=true,CharSet=CharSet.Ansi)]
    static extern IntPtr GetProcAddress(IntPtr dll,string name);
    [DllImport("kernel32.dll")]static extern bool FreeLibrary(IntPtr dll);
    [return:MarshalAs(UnmanagedType.U1)]
    delegate bool Create(out IntPtr client,StringBuilder error,int size);
    [return:MarshalAs(UnmanagedType.U1)]
    delegate bool Get(string path,IntPtr client,StringBuilder json,int length,StringBuilder error,int size);
    [return:MarshalAs(UnmanagedType.U1)]
    delegate bool Destroy(IntPtr client,StringBuilder error,int size);
    IntPtr module,client;
    Get get;
    Destroy destroy;
    readonly StringBuilder error=new StringBuilder(4096),value=new StringBuilder(4096);
    DateTime retry;
    bool Open(){
        string root=Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles);
        if(!Path.IsPathRooted(root))return false;
        string path=Path.Combine(root,@"Dell\DTP\InstrumentationSubAgent\Dell.TechHub.NativeLibraryWrapper.dll");
        // Resolve dependencies only in the installed Dell directory and System32.
        module=LoadLibraryEx(path,IntPtr.Zero,0x100|0x800);
        if(module==IntPtr.Zero)return false;
        IntPtr start=GetProcAddress(module,"CreateClient"),read=GetProcAddress(module,"GetNode"),end=GetProcAddress(module,"DestroyClient");
        if(start==IntPtr.Zero||read==IntPtr.Zero||end==IntPtr.Zero)return false;
        var create=(Create)Marshal.GetDelegateForFunctionPointer(start,typeof(Create));
        get=(Get)Marshal.GetDelegateForFunctionPointer(read,typeof(Get));
        destroy=(Destroy)Marshal.GetDelegateForFunctionPointer(end,typeof(Destroy));
        IntPtr handle;
        if(!create(out handle,error,error.Capacity)||handle==IntPtr.Zero)return false;
        client=handle;return true;
    }
    public double Read(){
        if(DateTime.UtcNow<retry)return double.NaN;
        double result;
        if((client!=IntPtr.Zero||Open())&&
            get("Platform.SOC.Thermal.CurrentTemperature.GT.Max",client,value.Clear(),value.Capacity,error.Clear(),error.Capacity)&&
            double.TryParse(value.ToString(),NumberStyles.Float,CultureInfo.InvariantCulture,out result)&&!double.IsNaN(GpuReading.Degrees(result)))return result;
        Dispose();retry=DateTime.UtcNow.AddMinutes(1);return double.NaN;
    }
    public void Dispose(){
        if(client!=IntPtr.Zero)destroy(client,error.Clear(),error.Capacity);
        if(module!=IntPtr.Zero)FreeLibrary(module);
        client=module=IntPtr.Zero;
    }
}

// Match telemetry to the selected PCI adapter, including on hybrid laptops.
sealed class GpuMonitor : IDisposable {
    readonly string id;
    readonly bool intel,nvidia,uniqueVendor;
    public readonly string Name,Models;
    public int Interval {get{return nvidia?4000:2000;}}
#if CHECK
    public GpuMonitor(string primary,string secondary){
        id="";Name=primary;Models=primary+"   /   "+secondary;nvidia=true;
    }
#endif
    public GpuMonitor(){
        var cards=new List<KeyValuePair<string,string>>();
        try{
            using(var q=new ManagementObjectSearcher("SELECT Name,PNPDeviceID FROM Win32_PnPEntity WHERE PNPClass='Display' AND Present=TRUE"))
            using(var list=q.Get()){
                foreach(ManagementObject o in list)using(o){
                    string key=Convert.ToString(o["PNPDeviceID"]).ToUpperInvariant();
                    string label=Convert.ToString(o["Name"]).Replace("(R)","").Replace("(TM)","").Replace(" Laptop GPU","").Trim();
                    if(label.EndsWith(" GPU"))label=label.Substring(0,label.Length-4);
                    if(key.StartsWith(@"PCI\VEN_")&&label!="")cards.Add(new KeyValuePair<string,string>(key,label));
                }
            }
        }catch(ManagementException){}catch(UnauthorizedAccessException){}catch(COMException){}
        var sorted=cards.OrderBy(x=>x.Key.StartsWith(@"PCI\VEN_10DE")?0:x.Key.StartsWith(@"PCI\VEN_1002")?1:2).ToList();
        id=sorted.Count==0?"":sorted[0].Key;
        Name=sorted.Count==0?"UnknownGpu":sorted[0].Value;
        Models=sorted.Count==0?Name:string.Join("   /   ",sorted.Select(x=>x.Value));
        intel=id.StartsWith(@"PCI\VEN_8086");nvidia=id.StartsWith(@"PCI\VEN_10DE");
        uniqueVendor=id.Length>=12&&cards.Count(x=>x.Key.StartsWith(id.Substring(0,12)))==1;
    }
    [StructLayout(LayoutKind.Sequential)]
    struct Key {public Guid Format; public uint Id;}
    [DllImport("cfgmgr32.dll",CharSet=CharSet.Unicode)]
    static extern int CM_Locate_DevNodeW(out uint node,string deviceId,uint flags);
    [DllImport("cfgmgr32.dll")]
    static extern int CM_Get_DevNode_PropertyW(uint node,ref Key key,out uint type,byte[] data,ref uint size,uint flags);
    static byte[] Property(uint node,string guid,uint pid,uint minimum=8){
        var key=new Key{Format=new Guid(guid),Id=pid};
        var bytes=new byte[128];uint size=(uint)bytes.Length,type;
        return CM_Get_DevNode_PropertyW(node,ref key,out type,bytes,ref size,0)==0&&size>=minimum?bytes:null;
    }
    [DllImport("gdi32.dll")]static extern int D3DKMTOpenAdapterFromLuid(ref Open adapter);
    [DllImport("gdi32.dll")]static extern int D3DKMTQueryAdapterInfo(ref Query query);
    [DllImport("gdi32.dll")]static extern int D3DKMTCloseAdapter(ref uint adapter);
    [StructLayout(LayoutKind.Sequential)]
    struct Open {public ulong Luid; public uint Handle;}
    [StructLayout(LayoutKind.Sequential)]
    struct Query {public uint Handle,Type; public IntPtr Buffer; public uint Size;}
    static double WindowsTemperature(ulong luid){
        var adapter=new Open{Luid=luid};
        if(luid==0||D3DKMTOpenAdapterFromLuid(ref adapter)!=0)return double.NaN;
        try{
            var q=new Query{Handle=adapter.Handle,Type=62,Size=64,Buffer=Marshal.AllocHGlobal(64)};
            try{
                // D3DKMT_ADAPTER_PERFDATA reports tenths of a degree. Power is a percentage.
                Marshal.Copy(new byte[64],0,q.Buffer,64);
                if(D3DKMTQueryAdapterInfo(ref q)==0)return GpuReading.Degrees(Marshal.ReadInt32(q.Buffer,56)/10.0);
            }finally{Marshal.FreeHGlobal(q.Buffer);}
        }finally{D3DKMTCloseAdapter(ref adapter.Handle);}
        return double.NaN;
    }

    // IGCL 1.1, ctl_power_telemetry_t v0. Only consume supported, typed fields.
    [StructLayout(LayoutKind.Sequential)]
    struct Init {public uint Size,Version,AppVersion,Flags,Supported;public Guid AppId;}
    [StructLayout(LayoutKind.Explicit,Size=24)]
    struct Item {
        [FieldOffset(0)] public byte Supported;
        [FieldOffset(4)] public uint Units;
        [FieldOffset(8)] public uint Type;
        [FieldOffset(16)] public double Value;
        [FieldOffset(16)] public float Single;
        public double Read(uint units){
            if(Supported!=1||Units!=units)return double.NaN;
            return Type==9?Value:Type==8?Single:double.NaN;
        }
    }
    [StructLayout(LayoutKind.Explicit,Size=1024)]
    struct Telemetry {
        [FieldOffset(0)] public uint Size;
        [FieldOffset(8)] public Item Time;
        [FieldOffset(32)] public Item Energy;
        [FieldOffset(104)] public Item Temp;
    }
    const string Igcl="ControlLib.dll",Nv="nvml.dll";
    const DllImportSearchPath SystemOnly=DllImportSearchPath.System32;
    [DefaultDllImportSearchPaths(SystemOnly),DllImport(Igcl)]static extern int ctlInit(ref Init init,out IntPtr api);
    [DefaultDllImportSearchPaths(SystemOnly),DllImport(Igcl)]static extern int ctlClose(IntPtr api);
    [DefaultDllImportSearchPaths(SystemOnly),DllImport(Igcl)]static extern int ctlEnumerateDevices(IntPtr api,ref uint count,[Out]IntPtr[] devices);
    [DefaultDllImportSearchPaths(SystemOnly),DllImport(Igcl)]static extern int ctlPowerTelemetryGet(IntPtr device,ref Telemetry data);
    IntPtr api,device;
    double previousTime=double.NaN,previousEnergy;
    public static double Average(double t0,double e0,double t1,double e1){
        double dt=t1-t0;
        return dt>=.1&&dt<=6.5?GpuReading.Power((e1-e0)/dt):double.NaN;
    }
    readonly DellGtTemperature gt=new DellGtTemperature();
    const string PnpKey="a45c254e-df1c-4efd-8020-67d146a850e0";
    static bool Integrated(uint node){
        var bus=Property(node,PnpKey,23,4);
        var address=Property(node,PnpKey,30,4);
        return bus!=null&&address!=null&&BitConverter.ToUInt32(bus,0)==0&&BitConverter.ToUInt32(address,0)==0x20000;
    }
    void ReadIntel(GpuReading r){
        if(api==IntPtr.Zero){
            var init=new Init{Size=36,AppVersion=0x10001,Flags=1};
            IntPtr handle;
            if(ctlInit(ref init,out handle)!=0)return;
            api=handle;
            uint count=0;
            if(ctlEnumerateDevices(api,ref count,null)!=0||count!=1){CloseIntel();return;}
            var devices=new IntPtr[1];
            if(ctlEnumerateDevices(api,ref count,devices)==0&&count==1)device=devices[0];
        }
        var data=new Telemetry{Size=1024};
        if(device==IntPtr.Zero||ctlPowerTelemetryGet(device,ref data)!=0){CloseIntel();return;}
        double time=data.Time.Read(7),energy=data.Energy.Read(6);
        r.Watts=Average(previousTime,previousEnergy,time,energy);
        previousTime=time;previousEnergy=energy;
        r.Temperature=GpuReading.Degrees(data.Temp.Read(5));
        if(double.IsNaN(r.Watts)&&!double.IsNaN(time+energy))r.Status="Sampling";
    }
    public void Dispose(){gt.Dispose();CloseIntel();}
    void CloseIntel(){
        if(api!=IntPtr.Zero)ctlClose(api);
        api=device=IntPtr.Zero;previousTime=double.NaN;
    }

    [DefaultDllImportSearchPaths(SystemOnly),DllImport(Nv)]static extern int nvmlInit_v2();
    [DefaultDllImportSearchPaths(SystemOnly),DllImport(Nv)]static extern int nvmlShutdown();
    [DefaultDllImportSearchPaths(SystemOnly),DllImport(Nv)]static extern int nvmlDeviceGetHandleByIndex_v2(uint index,out IntPtr handle);
    [DefaultDllImportSearchPaths(SystemOnly),DllImport(Nv)]static extern int nvmlDeviceGetPowerUsage(IntPtr handle,out uint mw);
    [DefaultDllImportSearchPaths(SystemOnly),DllImport(Nv)]static extern int nvmlDeviceGetTemperature(IntPtr handle,uint sensor,out uint temperature);
    static void ReadNvidia(GpuReading r){
        if(nvmlInit_v2()!=0)return;
        try{
            IntPtr handle;uint value;
            if(nvmlDeviceGetHandleByIndex_v2(0,out handle)!=0)return;
            if(nvmlDeviceGetPowerUsage(handle,out value)==0)r.Watts=GpuReading.Power(value/1000.0);
            if(nvmlDeviceGetTemperature(handle,0,out value)==0)r.Temperature=GpuReading.Degrees(value);
        }finally{nvmlShutdown();}
    }
    public static string PowerState(byte[] data){
        int state=data==null||data.Length<8?0:BitConverter.ToInt32(data,4);
        return state==1?"":state>=2&&state<=4?"Sleeping":"PowerStateUnknown";
    }
    public GpuReading Read(){
        var r=new GpuReading();
        uint node;
        if(id==""||CM_Locate_DevNodeW(out node,id,0)!=0){r.Status="Unknown";return r;}
        bool integrated=intel&&Integrated(node);
        if(!integrated){
            // CM_POWER_DATA.PD_MostRecentPowerState. Never open a sleeping or unknown dGPU.
            r.Status=PowerState(Property(node,PnpKey,32));
            if(r.Status!="")return r;
        }
        try{
            if(uniqueVendor){
                if(intel)ReadIntel(r);
                if(nvidia)ReadNvidia(r);
            }
        }catch(DllNotFoundException){}catch(EntryPointNotFoundException){}catch(BadImageFormatException){}
        if(integrated&&double.IsNaN(r.Temperature)){
            r.Temperature=gt.Read();
            r.GtMax=!double.IsNaN(r.Temperature);
        }
        if(double.IsNaN(r.Temperature)){
            var data=Property(node,"60b193cb-5276-4d0f-96fc-f173abad3ec6",2);
            if(data!=null)r.Temperature=WindowsTemperature(BitConverter.ToUInt64(data,0));
        }
        if(r.Status==""&&double.IsNaN(r.Watts)&&double.IsNaN(r.Temperature))r.Status="NoData";
        return r;
    }
}

#if !QT_BRIDGE
partial class PanelWindow {
    GpuMonitor gpu=new GpuMonitor();
    string gpuStatus="Sampling";
    bool busyGpu,gtMax;
    long nextGpu,lastGpu=-100000;
    const int GpuGraph=5;
    bool ShowGpu {get{return !ending&&!closing&&IsVisible&&WindowState!=WindowState.Minimized&&(page==0||page==3&&powerGraph==GpuGraph);}}
    void ClearGpu(){
        gtMax=false;Expire("gpuW");Expire("gpuT");gpuStatus="Sampling";
    }
    void TickGpu(long t){
        if(!ShowGpu||t-lastGpu>gpu.Interval+2500)ClearGpu();
        if(ShowGpu&&!busyGpu&&t>=nextGpu){
            nextGpu=t+gpu.Interval-200;PollGpu();
        }
    }
    void AcceptGpu(GpuReading result){
        lastGpu=watch.ElapsedMilliseconds;gpuStatus=result.Status;gtMax=result.GtMax;
        Record("gpuW",result.Watts);Record("gpuT",result.Temperature);
    }
    async void PollGpu(){
        busyGpu=true;
        try{
            var result=await Task.Run(()=>gpu.Read());
            if(ShowGpu)AcceptGpu(result);
        }catch(Exception){ClearGpu();gpuStatus="ReadFailed";}
        finally{busyGpu=false;if(ending)gpu.Dispose();else Refresh();}
    }
}
#endif
}
