using System;
using System.Collections.Generic;
using System.Linq;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using Microsoft.Win32.SafeHandles;

namespace DellControl {
// Windows SDK emi.h. Only the read-only energy meter interface is opened.
sealed class EnergyMeter {
    [DllImport("cfgmgr32.dll",CharSet=CharSet.Unicode)]
    static extern int CM_Get_Device_Interface_List_SizeW(out uint size,ref Guid id,string device,uint flags);
    [DllImport("cfgmgr32.dll",CharSet=CharSet.Unicode)]
    static extern int CM_Get_Device_Interface_ListW(ref Guid id,string device,[Out]char[] buffer,uint size,uint flags);
    [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
    static extern SafeFileHandle CreateFile(string path,uint access,uint share,IntPtr security,uint disposition,uint flags,IntPtr template);
    [DllImport("kernel32.dll",SetLastError=true)]
    static extern bool DeviceIoControl(SafeFileHandle handle,uint code,IntPtr input,int length,[Out]byte[] output,int size,out int used,IntPtr asyncState);
    static byte[] Read(SafeFileHandle h,uint index,int size){
        if(size<=0||size>65536)throw new InvalidDataException();
        var b=new byte[size];int n;
        if(!DeviceIoControl(h,0x224000u+index*4,IntPtr.Zero,0,b,size,out n,IntPtr.Zero))throw new System.ComponentModel.Win32Exception();
        Array.Resize(ref b,n);return b;
    }
    internal static string[] Names(int version,byte[] b){
        if(version!=1&&version!=2)return new string[0];
        int count=version==1?1:BitConverter.ToUInt16(b,66),offset=version==1?0:68;
        if(count>128)return new string[0];
        var keys=new string[count];
        for(int i=0;i<count;i++){
            int sizeAt=version==1?70:offset+4;
            int bytes=BitConverter.ToUInt16(b,sizeAt);
            if(bytes<2||bytes%2!=0||sizeAt+2+bytes>b.Length)throw new InvalidDataException();
            if(BitConverter.ToUInt32(b,offset)==0)keys[i]=Power.Domain(Encoding.Unicode.GetString(b,sizeAt+2,bytes).TrimEnd('\0'));
            offset=sizeAt+2+bytes;
        }
        return keys;
    }
    sealed class ChannelSet {
        public string[] keys;
        public byte[] previous;
    }
    readonly Dictionary<string,ChannelSet> devices=new Dictionary<string,ChannelSet>();
    public string status=L.Get("NotChecked");
    int retry;
    void Discover(){
        var id=new Guid("45bd8344-7ed6-49cf-a440-c276c933b053");uint n;
        if(CM_Get_Device_Interface_List_SizeW(out n,ref id,null,0)!=0||n>65536||n<2){status=L.Get("NoDevice");return;}
        var paths=new char[n];
        if(CM_Get_Device_Interface_ListW(ref id,null,paths,n,0)!=0)return;
        status=L.Get("NoCpuChannel");
        foreach(var path in new string(paths).Split(new[]{'\0'},StringSplitOptions.RemoveEmptyEntries)){
            try{
                using(var h=Open(path)){
                    int version=BitConverter.ToUInt16(Read(h,0,2),0);
                    int size=BitConverter.ToInt32(Read(h,1,4),0);
                    var keys=Names(version,Read(h,2,size));
                    if(keys.Any(k=>k!=null))devices[path]=new ChannelSet{keys=keys};
                }
            }catch(Exception e){status=e.GetType().Name;}
        }
    }
    static SafeFileHandle Open(string path){return CreateFile(path,0x80000000,3,IntPtr.Zero,3,0,IntPtr.Zero);}
    internal static double Watts(ulong before,ulong after,ulong t0,ulong t1){
        if(t1<=t0||after<before||t1-t0<1000000||t1-t0>65000000)return double.NaN;
        // picowatt-hours / 100 ns ticks
        double w=(after-before)*0.036/(t1-t0);
        return w<2000?w:double.NaN;
    }
    public Dictionary<string,double> Sample(){
        var result=new Dictionary<string,double>();
        if(devices.Count==0&&retry++%15==0)Discover();
        foreach(var pair in devices.ToArray())try{
            var meter=pair.Value;byte[] data;
            using(var h=Open(pair.Key))data=Read(h,3,16*meter.keys.Length);
            if(data.Length!=16*meter.keys.Length)throw new InvalidDataException();
            var prev=meter.previous;meter.previous=data;
            status=String.Join(",",meter.keys.Where(k=>k!=null));
            if(prev==null)continue;
            for(int i=0;i<meter.keys.Length;i++){
                int p=i*16;string key=meter.keys[i];if(key==null)continue;
                double w=Watts(BitConverter.ToUInt64(prev,p),BitConverter.ToUInt64(data,p),BitConverter.ToUInt64(prev,p+8),BitConverter.ToUInt64(data,p+8));
                if(!double.IsNaN(w))result[key]=w+(result.ContainsKey(key)?result[key]:0);
            }
        }catch(Exception e){devices.Remove(pair.Key);status=e.GetType().Name;}
        return result;
    }
}
}
