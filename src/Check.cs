#if CHECK
using System;
using System.Linq;
using System.IO;
using System.Threading.Tasks;
using System.Windows.Interop;
using System.Runtime.InteropServices;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Automation;
using System.Windows.Shell;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Collections.Generic;
namespace DellControl {
class TestPort:IDisposable{
    public bool verified=true;
    public Layout layout=Fake();
    public TestPort(){
        string scenario=Environment.GetEnvironmentVariable("DC_TEST_RPM");
        if(scenario!=null)SimulateXps();
        if(scenario=="reject"||scenario=="overheat"){
            Wmi.Model="Precision 5760";Wmi.Version="1.40.0";
        }
        string pro=Environment.GetEnvironmentVariable("DC_TEST_PROMAX");
        if(pro!=null){
            Wmi.Maker="Dell Inc.";Wmi.Model="Dell Pro Max 16 Plus MB16250";Wmi.Version="3.7.0";
            layout=ProLayout();
        }
    }
    public static void SimulateXps(){
        Wmi.Maker="Dell Inc.";Wmi.Model="XPS 16 DA16260";Wmi.Version="1.13.0";
    }
    public void ChangeProfile(int mode){
        Console.WriteLine("profile="+mode);
        if(mode==3)throw new IOException("profile refused");
        data[10]=2800;data[26]=1;
    }
    public void SetTarget(int id,int rpm){
        string scenario=Environment.GetEnvironmentVariable("DC_TEST_RPM");
        Dell.SendTarget(layout,id,rpm,(command,arg,cx)=>{
            if(command!=0x01a3||arg!=(0x8300|id)||cx!=rpm)throw new Exception("Unexpected RPM request");
            Console.WriteLine("rpm"+id+"="+rpm);
            return scenario=="reject"?0xffffu:0u;
        },ref Trace);
        data[id+26]=2;
        data[id+10]=scenario=="stall"?0:scenario=="drift"?2800:scenario=="floor"&&rpm==110?287:rpm;
    }
    public static Layout ProLayout(){
        var l=Fake();
        for(int i=0;i<3;i++)l.tables[i]=new[]{0,2100,3100,4300};
        return l;
    }
    int[] data=SampleData();
    int tick;
    public string Trace="";
    public static Layout Fake(){
        return Layout.Detect((cmd,arg)=>{
            int i=arg&255,stage=arg>>8;
            if(cmd==0x10a3)return i<8?54:-1;
            if(i>1)return -1;
            return cmd==0x4a3?new[]{0,2800,3900,3900,3900,3900,3900}[stage]:cmd==0x2a3?2808:1;
        });
    }
    public static int[] SampleData(){
        var a=Enumerable.Repeat(-1,42).ToArray();new[]{54,40,37,38,41,40,35,30}.CopyTo(a,0);a[10]=2808;a[11]=2814;a[26]=a[27]=1;return a;
    }
    public void Dispose(){}
    public void Take(){Console.WriteLine("take");}
    public void Set(int i,int level){
        if(i==1&&Environment.GetEnvironmentVariable("DC_TEST_REFUSAL")=="yes"&&(layout.fans.Length==2||level==3)){
            Trace+=String.Format("0x01A3 EBX=0x{0:X4} EAX=0x0000FFFF",i|(level<<8));
            throw new StageRefusal(i,level,0xffff);
        }
        data[i+26]=level;
        if(Environment.GetEnvironmentVariable("DC_TEST_ZERO")=="yes"){
            data[10+i]=layout.tables[i][level];
            if(level==0&&i==0){data[26+i]=1;data[10+i]=2420;}
        }
        Console.WriteLine("set"+i+"="+level);}
    public int[] Sample(){
        if(layout.tables.Count==3){data[12]=2400;if(data[28]<0)data[28]=1;}
        if(Environment.GetEnvironmentVariable("DC_TEST_HOT")=="yes")data[4]=new[]{54,85,83,79}[Math.Min(tick++,3)];return (int[])data.Clone();}
    public bool Restore(){Console.WriteLine("restored");return true;}
}
partial class PanelWindow {
    readonly Power fallbackPower=new Power{SkipPerformanceCounters=true};
    [StructLayout(LayoutKind.Sequential)]
    struct Extent {public int x,y,r,b;}
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr hwnd,out Extent bounds);
    [DllImport("user32.dll")] static extern int GetWindowRgn(IntPtr hwnd,IntPtr rgn);
    [DllImport("gdi32.dll")] static extern IntPtr CreateRectRgn(int l,int t,int r,int b);
    [DllImport("gdi32.dll")] static extern bool PtInRegion(IntPtr rgn,int x,int y);
    [DllImport("gdi32.dll")] static extern bool DeleteObject(IntPtr handle);
    static IEnumerable<DependencyObject> DescendantsOf(DependencyObject root){
        for(int i=0;i<VisualTreeHelper.GetChildrenCount(root);i++){
            var child=VisualTreeHelper.GetChild(root,i);
            yield return child;
            foreach(var item in DescendantsOf(child))yield return item;
        }
    }
    static void Press(Button b){b.RaiseEvent(new RoutedEventArgs(Button.ClickEvent,b));}
    // Route WPF press, movement and release through the actual rendered control.
    // The synthetic position remains local to the test slider, never moving the desktop mouse.
    void CheckSliderDrag(RpmSlider track,TextBox input,List<string> report){
        if(track.Minimum!=0||track.Maximum!=3900||track.ActualWidth<120)throw new Exception("RPM slider bounds");
        double w=track.ActualWidth;
        var mouse=Mouse.PrimaryDevice;
        IsHitTestVisible=true;
        try{
            Action<double> down=x=>{
                track.testX=x;
                var hit=track.InputHitTest(new Point(x,track.ActualHeight/2));
                if(hit==null)throw new Exception("RPM track is not hit testable");
                hit.RaiseEvent(new MouseButtonEventArgs(mouse,Environment.TickCount,MouseButton.Left){RoutedEvent=Mouse.PreviewMouseDownEvent});
                if(!track.IsMouseCaptured)throw new Exception("RPM mouse capture failed");
            };
            Action<double> move=x=>{
                track.testX=x;
                track.RaiseEvent(new MouseEventArgs(mouse,Environment.TickCount){RoutedEvent=Mouse.PreviewMouseMoveEvent});
                if(!track.IsMouseCaptured||input.Text!=track.Value.ToString())throw new Exception("RPM drag feedback");
            };
            Action<double> up=x=>{
                track.testX=x;
                track.RaiseEvent(new MouseButtonEventArgs(mouse,Environment.TickCount,MouseButton.Left){RoutedEvent=Mouse.PreviewMouseUpEvent});
                if(track.IsMouseCaptured)throw new Exception("RPM release failed");
            };
            down(w*.20);
            if(track.Value<=0||track.Value>=1000)throw new Exception("RPM rail press");
            double previous=track.Value;
            for(int n=21;n<=75;n++){
                move(w*n/100);
                if(track.Value<=previous)throw new Exception("RPM drag stalled");
                previous=track.Value;
            }
            move(w+20);up(w+30);
            if(track.Value!=3900)throw new Exception("RPM right clamp");
            UpdateLayout();
            down(w-6);if(track.Value!=3900)throw new Exception("Thumb jumped");
            move(w*.5);
            if(Math.Abs(track.Value-1950)>80)throw new Exception("Thumb drag");
            move(-45);up(-12);
            if(track.Value!=0||!TargetsValid()||!Selection().Valid()||!Selection().RequestsStop||
                Selection().UsesZero(0)||Selection().IsRpm(1)||!Selection().ToString().EndsWith(" speed=0,s"))throw new Exception("Slider zero conversion");
            report.Add("WPF press, capture, 55 drag steps, thumb, both endpoints, release and zero mapping passed");
        }finally{
            if(track.IsMouseCaptured)track.ReleaseMouseCapture();
            track.testX=null;IsHitTestVisible=false;
        }
    }
    async Task CheckFrame(List<string> report){
        var hwnd=new WindowInteropHelper(this).Handle;
        var rgn=CreateRectRgn(0,0,0,0);
        try{
            int kind=GetWindowRgn(hwnd,rgn);
            if(kind<2||PtInRegion(rgn,0,0)||!PtInRegion(rgn,45,45))throw new Exception("Native corner check failed "+kind);
        }finally{DeleteObject(rgn);}
        if(!WindowChrome.GetIsHitTestVisibleInChrome(frame.Controls)||WindowChrome.GetWindowChrome(this).CaptionHeight<48)
            throw new Exception("Caption hit testing");
        IsHitTestVisible=true;
        try{
            foreach(Button action in new[]{frame.Minimize,frame.Zoom,frame.CloseButton,unlock}){
                var p=action.TranslatePoint(new Point(action.ActualWidth/2,action.ActualHeight/2),this);
                var target=InputHitTest(p);
                if(target==null||!WindowChrome.GetIsHitTestVisibleInChrome(target))throw new Exception("Blocked button "+AutomationProperties.GetName(action));
            }
        }finally{IsHitTestVisible=false;}
        foreach(Button action in new[]{frame.Minimize,frame.Zoom,frame.CloseButton}){
            if(!action.Focusable||action.Template.Triggers.OfType<Trigger>().Any(t=>t.Property==UIElement.IsKeyboardFocusedProperty))
                throw new Exception("Caption buttons must retain keyboard access without a persistent outline");
        }
        if(!basicMode.IsVisible)throw new Exception("Missing limited-mode indicator");
        Press(frame.Zoom);await Task.Delay(260);UpdateLayout();
        if(WindowState!=WindowState.Maximized||frame.Clip!=null||AutomationProperties.GetName(frame.Zoom)!=L.Get("Restore"))throw new Exception("Maximize");
        Extent rect;GetWindowRect(hwnd,out rect);
        var work=System.Windows.Forms.Screen.FromHandle(hwnd).WorkingArea;
        report.Add("Maximized "+rect.x+","+rect.y+" to "+rect.r+","+rect.b+" / work area "+work);
        if(rect.x!=work.Left||rect.y!=work.Top||rect.r!=work.Right||rect.b!=work.Bottom)throw new Exception(report.Last());
        Press(frame.Zoom);await Task.Delay(170);
        if(WindowState!=WindowState.Normal||frame.Clip==null)throw new Exception("Restore");
        Press(frame.Minimize);await Task.Delay(180);
        if(WindowState!=WindowState.Minimized)throw new Exception("Minimize");
        WindowState=WindowState.Normal;await Task.Delay(200);
        report.Add("Native round window, maximize, restore and minimize passed");
    }
    void MakeIcon(){
        using(var f=new BinaryWriter(File.Create("control.ico"))){
            int[] sizes={16,24,32,48,64,128,256};
            f.Write((ushort)0);f.Write((ushort)1);f.Write((ushort)sizes.Length);
            var images=new List<byte[]>();
            int offset=6+16*sizes.Length;
            foreach(int n in sizes){
                var turbine=new Turbine{Width=n*.81,Height=n*.81,rpm=3900,tint=Brushes.White,VerticalAlignment=VerticalAlignment.Center,HorizontalAlignment=HorizontalAlignment.Center};
                var icon=Box(turbine,new LinearGradientBrush(Color.FromRgb(26,156,233),Color.FromRgb(7,63,174),65),n*.24,0);
                icon.Measure(new Size(n,n));icon.Arrange(new Rect(0,0,n,n));icon.UpdateLayout();
                var rt=new RenderTargetBitmap(n,n,96,96,PixelFormats.Pbgra32);rt.Render(icon);
                var enc=new PngBitmapEncoder();enc.Frames.Add(BitmapFrame.Create(rt));var mem=new MemoryStream();enc.Save(mem);
                var data=mem.ToArray();images.Add(data);
                f.Write((byte)n);f.Write((byte)n);f.Write((ushort)0);f.Write((ushort)1);f.Write((ushort)32);
                f.Write(data.Length);f.Write(offset);offset+=data.Length;
            }
            foreach(var data in images)f.Write(data);
        }
    }
    void Save(string fileName){
        UpdateLayout();
        var elem=(FrameworkElement)Content;
        var rect=content.TransformToAncestor(elem).TransformBounds(new Rect(content.RenderSize));
        if(rect.Bottom>elem.ActualHeight+1||rect.Right>elem.ActualWidth+1||rect.X<0||rect.Y<0)
            throw new Exception(fileName+" overflow: "+rect+" / "+elem.RenderSize);
        var region=frame.Controls.TransformToAncestor(elem).TransformBounds(new Rect(frame.Controls.RenderSize));
        foreach(var label in new FrameworkElement[]{title,unlock,stop,live})if(label.Visibility==Visibility.Visible&&label.ActualWidth>0){
            var bounds=label.TransformToAncestor(elem).TransformBounds(new Rect(label.RenderSize));
            if(region.IntersectsWith(bounds))throw new Exception(fileName+" overlaps caption controls");
        }
        var rt=new RenderTargetBitmap((int)elem.ActualWidth,(int)elem.ActualHeight,96,96,PixelFormats.Pbgra32);
        rt.Render(elem);var enc=new PngBitmapEncoder();enc.Frames.Add(BitmapFrame.Create(rt));
        using(var f=File.Create((Theme.dark?"dark-":"")+fileName+".png"))enc.Save(f);
    }
    void CheckAdapter(List<string> report){
        var saved=V("ac");
        Record("ac",1);
        foreach(uint w in new uint[]{65,90,100,130,165,240}){
            adapter=new AdapterPower(0x12340000u|w,w,3);
            if(!HasAdapter||AdapterValue()!=w+" W"||adapter.Psid!=true||adapter.Present!=true)
                throw new Exception("Adapter readback");
        }
        foreach(uint code in new uint[]{0,0xfffe,0xffff,0xffffffff,0x24a3,1001}){
            adapter=new AdapterPower(code,code,3);
            if(HasAdapter||AdapterValue()!=L.Get("Unknown"))throw new Exception("Adapter sentinel");
        }
        adapter=new AdapterPower(0xffff,100,1);
        if(AdapterLabel()!=L.Get("Rated")||AdapterValue()!="100 W"||adapter.Psid!=false)throw new Exception("Static fallback");
        adapter=new AdapterPower(65,0xfffe,0);
        if(AdapterValue()!="65 W"||adapter.Present.HasValue)throw new Exception("Dynamic only");
        adapter=new AdapterPower(90,100,0);
        if(HasAdapter)throw new Exception("Inconsistent presence");
        adapter=new AdapterPower(90,100,3);
        active=true;
        if(AdapterLabel()!=L.Get("LastReading")||AdapterValue()!="90 W")throw new Exception("Adapter during control");
        Record("ac",0);
        if(HasAdapter||adapter.Watts!=0||AdapterValue()!=L.Get("Disconnected"))throw new Exception("Unplug");
        Record("ac",1);
        if(HasAdapter||AdapterValue()!=L.Get("RefreshAfterSession"))throw new Exception("Stale adapter after replug");
        active=false;
        adapter=new AdapterPower(65,65,3);Expire("ac");
        if(HasAdapter||adapter.Watts!=0)throw new Exception("Expired adapter");
        Record("ac",saved);
        report.Add("Adapter readback, fallback, presence, invalid data, session, unplug and expiry passed");
    }
    Action frameProbe;
    async Task CheckMotion(List<string> report){
        var points=new Samples();
        for(int i=0;i<60;i++)points.Add(50+i%10);
        var chart=new Trend(points,Theme.Accent,158,true,"°C");
        chart.Sample(0,false,2000);
        chart.Measure(new Size(840,158));chart.Arrange(new Rect(0,0,840,158));chart.UpdateLayout();
        double y0=chart.EndY;
        points.Add(53);chart.Sample(1000,true,2000);chart.UpdateLayout();
        double first=chart.ShiftPixels;
        if(first<10||Math.Abs(chart.EndY-y0)>.001)throw new Exception("Endpoint jump");
        chart.Advance(1200,true);double y1=chart.EndY;
        chart.Advance(2000,true);double half=chart.ShiftPixels;
        if(!(y0<y1&&y1<chart.EndY)||Math.Abs(first-2*half)>.001)throw new Exception("Smooth tip and pan");
        if(chart.Advance(3000,true)||chart.ShiftPixels!=0||points.values.Count!=61)throw new Exception("Motion duration");
        points.Add(double.NaN);chart.Sample(3100,true,1000);points.Add(64);chart.Sample(4100,true,1000);
        if(chart.Connected||chart.Advance(4200,false)||chart.ShiftPixels!=0)throw new Exception("Gap or reduced motion");
        report.Add("Chart endpoints, half-step pan, rolling history, gaps and no-animation mode passed");
        var fan=new Turbine();
        fan.Update(2800,3900,0,false);fan.Update(3900,3900,1,true);
        if(!fan.Advance(191,true)||Math.Abs(fan.rpm-3350)>.01)throw new Exception("Fan gauge transition");
        if(fan.Advance(200,false)||fan.rpm!=3900)throw new Exception("Fan gauge pause");
        fan.Update(0,3900,400,true);
        if(fan.Advance(401,true)||fan.rpm!=0)throw new Exception("Stopped fan animated");
        report.Add("Fan interpolation, pause and stop passed");
        ShowPage(2);await Task.Delay(120);
        if(basicMode.Visibility!=Visibility.Collapsed)throw new Exception("Admin footer visible");
        var label=Dynamic(()=>Num("s0"),16,null,false,true);
        content.Children.Add(label);UpdateLayout();
        if(!label.IsVisible)throw new Exception("Reading test not mounted");
        int frames=0;var clock=new System.Diagnostics.Stopwatch();
        var liveChart=motion.Select(m=>m.Target).OfType<Trend>().First();
        var positions=new HashSet<double>();
        frameProbe=()=>{frames++;positions.Add(liveChart.ShiftPixels);};
        double old=V("s0");Record("s0",old+4);Record("peak",Math.Max(old+4,V("peak")));
        clock.Start();Refresh();
        if(label.Text!=Num("s0")||label.HasAnimatedProperties||label.RenderTransform.HasAnimatedProperties||label.Opacity!=1)
            throw new Exception("Reading faded or moved on refresh");
        content.Children.Remove(label);
        report.Add("Stationary readings, collapsed admin footer and caption focus checks passed");
        await Task.Delay(1500);clock.Stop();frameProbe=null;
        if(V("s0")!=old+4||Series("s0").values.Last()!=old+4)throw new Exception("Animated data leaked into measurements");
        if(frames>10&&positions.Count<5)throw new Exception("Chart stayed still between readings");
        report.Add("Distinct chart positions: "+positions.Count);
        report.Add("WPF callbacks: "+frames+" in "+clock.ElapsedMilliseconds+" ms, "+(frames/clock.Elapsed.TotalSeconds).ToString("0.0")+" per second. Effects enabled="+CanAnimate);
        ShowPage(4);if(rendering)throw new Exception("Render loop retained on static page");
        ShowPage(0);await Task.Delay(80);
        var toggleTag=DescendantsOf(content).OfType<Button>().Single(b=>AutomationProperties.GetName(b).StartsWith("ABC****"));
        Press(toggleTag);Hide();
        if(((TextBlock)toggleTag.Content).Text!="ABC****")throw new Exception("Tag not concealed on hide");
        if(rendering)throw new Exception("Render loop retained in tray");
        Show();await Task.Delay(100);
        if(CanAnimate&&!rendering)throw new Exception("Motion not resumed");
    }
    async void BeginCheck(){
        try{
            var report=new List<string>();
            var reference=EmbeddedText.Load("en");
            foreach(var lang in L.Codes.Skip(1)){
                var translation=EmbeddedText.Load(lang);
                if(translation.Count!=reference.Count||reference.Keys.Any(k=>!translation.ContainsKey(k)))
                    throw new Exception("Incomplete language resource: "+lang);
            }
            report.Add("Embedded UI catalogs match across all five languages");
            WindowState=WindowState.Normal;
            IsHitTestVisible=false;ShowInTaskbar=false;Opacity=0;MakeIcon();
            int attempts=0;
            if(!await TryCopy("test",v=>{if(++attempts<3)throw new COMException("clipboard busy");})||attempts!=3)
                throw new Exception("Clipboard retry");
            if(await TryCopy("test",v=>{throw new COMException("clipboard busy");}))throw new Exception("Clipboard busy");
            report.Add("Clipboard contention and persistent failure fallback passed");
            var pro=TestPort.ProLayout();
            if(!pro.Allowed(1,3)||!new Plan(pro).levels.SequenceEqual(new[]{3,3,3}))throw new Exception("Unexpected model restriction");
            var manual=new Plan(pro);var autoPlan=new Plan(pro){curve=true};
            if(!pro.CanPlan||!manual.Valid()||manual.Level(1,75,0)!=3||autoPlan.Level(1,70,1)!=3||autoPlan.Level(1,66,2)!=1)
                throw new Exception("Pro Max eligibility");
            manual.levels[1]=4;if(manual.Valid())throw new Exception("Nonexistent stage accepted");
            var bios=TestPort.SampleData();bios[12]=2500;bios[28]=1;bios[27]=3;bios[0]=85;
            if(!pro.Complete(bios)||autoPlan.Check(bios)!=85)throw new Exception("Firmware state incorrectly excluded");
            report.Add("Pro Max nominal stages available in manual and curve modes, invalid levels blocked");
            var fake=TestPort.Fake();var test=new Plan(fake){curve=true};
            if(test.Level(0,70,1)!=2||test.Level(1,68,2)!=2||test.Level(0,67,2)!=1||test.Level(0,68,0)!=1||new Plan(fake){levels=new int[]{-1,2}}.Valid())throw new Exception("Level logic");
            var zero=new Plan(fake){levels=new[]{0,0}};
            if(!zero.Valid()||!zero.HasZeroRequest||zero.Level(0,57,-1)!=0||zero.Level(1,85,0)!=0||
                !zero.StageMatches(0,0,1,2420,10,10)||!zero.StageMatches(1,0,0,0,10,10)||
                zero.StageMatches(0,0,2,3900,10,10)||zero.StageMatches(0,2,2,0,10,10)||
                new Plan(fake){curve=true,levels=new[]{0,2}}.Valid())throw new Exception("Zero stage monitoring");
            var noZero=TestPort.Fake();noZero.tables[0][0]=-1;
            if(noZero.Allowed(0,0)||!noZero.Allowed(0,1)||noZero.Low(0)!=1)throw new Exception("Invalid zero stage");
            report.Add("Stage 0 acceptance, limits, readback and curve isolation passed");
            int[] a=TestPort.SampleData();
            if(test.Check(a)!=54)throw new Exception("Peak");
            foreach(int fail in new[]{-1,0,128}){
                var b=(int[])a.Clone();b[4]=fail;
                try{test.Check(b);throw new Exception("Protection failed");}catch(IOException){}
            }
            var fixedPlan=new Plan(fake){levels=new[]{1,2}};
            foreach(var temp in new[]{85,97,80,79,85}){
                var b=(int[])a.Clone();b[4]=temp;
                int peak=fixedPlan.Check(b);test.Check(b);
                if(fixedPlan.Level(0,peak,1)!=1||fixedPlan.Level(1,peak,2)!=2||test.Level(0,peak,1)!=2)throw new Exception("Unexpected temperature override");
            }
            if(Power.Health(60,75)!=80||Power.Health(80,75)!=100||!double.IsNaN(Power.Health(0,0))||!double.IsNaN(Power.Health(65,double.NaN)))throw new Exception("Battery health");
            if(Wmi.MemoryLabel(Wmi.CapacityFallback((63L<<30).ToString()))!=("64"+L.Get("MemorySuffix"))||
                Wmi.MemoryLabel((64L<<30).ToString())!=("64"+L.Get("MemorySuffix"))||Wmi.MemoryLabel((48L<<30).ToString())!=("48"+L.Get("MemorySuffix")))throw new Exception("Memory");
            if(Dell.Decode(0x01a3,0x80000002)!=2||Dell.Decode(0x00a3,0x12340102)!=2||Dell.Decode(0x01a3,0x01a3)!=-1||
                Dell.Decode(0x01a3,0xffff)!=-1||Dell.Decode(0x01a3,0xffffffff)!=-1||Dell.Decode(0x2a3,0x80000aaa)!=2730)throw new Exception("SMM decode");
            report.Add("RAM "+Wmi.MemoryLabel(mem)+", 63/64 GB fallback and unsigned EAX checks passed");
            report.Add("Guard limits, hysteresis, missing channel and high temperature checks passed");
            report.Add("Host "+Wmi.Model+" / "+Wmi.Version+" / "+service+" "+until);
            if(GpuMonitor.PowerState(null)!="PowerStateUnknown"||GpuMonitor.PowerState(new byte[]{56,0,0,0,4,0,0,0})!="Sleeping"||
                GpuMonitor.PowerState(new byte[]{56,0,0,0,1,0,0,0})!="")throw new Exception("GPU D0/D3 gating");
            if(GpuMonitor.Average(30,300,32,303)!=1.5||!double.IsNaN(GpuMonitor.Average(2,4,2,5))||
                !double.IsNaN(GpuMonitor.Average(1,50,2,10))||!double.IsNaN(GpuMonitor.Average(0,3,60,7))||
                !double.IsNaN(GpuReading.Degrees(0)))throw new Exception("GPU delta validation");
            admin=false;
            for(int i=0;i<5;i++){
                if(i%2==0){
                    AcceptGpu(await Task.Run(()=>gpu.Read()));
                    report.Add("Graphics: "+gpu.Models+" / "+Num("gpuW","0.000"," W")+" / "+Num("gpuT","0"," C")+" "+gpuStatus);
                }
                if(Power.Domain("RAPL_Package0_PKG")!="pkg"||Power.Domain("Package 0")!="pkg"||Power.Domain("_Total")!=null||
                    Power.Domain("RAPL_Package1_PP0")!="pp0"||Math.Abs(EnergyMeter.Watts(0,10000000000,0,20000000)-18)>.001||
                    !double.IsNaN(EnergyMeter.Watts(100,50,0,20000000)))throw new Exception("Energy domains or units");
                var direct=await Task.Run(()=>fallbackPower.Read());
                if(i==4)report.Add("Counter bypass: "+fallbackPower.details+" "+String.Join(" ",direct.Where(p=>p.Key=="pkg"||p.Key=="pp0").Select(p=>p.Key+"="+p.Value.ToString("F2"))));
                var v=await Task.Run(()=>power.Read());
                foreach(var item in v)Record(item.Key,item.Value);
                lastPower=watch.ElapsedMilliseconds;Refresh();
                if(i==4)report.Add("Live: "+string.Join(" ",v.Select(k=>k.Key+"="+k.Value.ToString("0.00"))));
                await Task.Delay(650);
            }
            Save("reader");await CheckFrame(report);
            TestPort.SimulateXps();
            Configure(fake);admin=true;verified=true;profile="UltraPerformance";
            CheckAdapter(report);
            AcceptGpu(new GpuReading{Status="Sleeping"});
            if(!double.IsNaN(V("gpuW"))||!double.IsNaN(V("gpuT")))throw new Exception("Stale GPU data");
            ClearGpu();
            Record("ac",1);adapter=new AdapterPower(65,65,3);
            var rand=new Random(42);
            double x=0,y=0,z=0;
            for(int i=0;i<60;i++){
                x=x*.82+rand.NextDouble()-.47;y=y*.75+rand.NextDouble()-.51;z=z*.86+rand.NextDouble()-.49;
                a[0]=54+(int)Math.Round(4*x);a[10]=2808+(int)(90*y);a[11]=2814+(int)(90*z);
                Accept(a);Record("pkg",12.45+4*x+rand.NextDouble()*2);Record("pp0",7.98+3*x);
                AcceptGpu(new GpuReading{Watts=5.6+1.5*y,Temperature=47+Math.Round(4*z)});
            }
            for(int i=0;i<5;i++){ShowPage(i);await Task.Delay(140);Save("sample"+i);}
            if(MaskTag("ABC1234")!="ABC****"||MaskTag("123")!="***"||MaskTag("")!=L.Get("Unread"))throw new Exception("Tag masking");
            foreach(int tagPage in new[]{0,4}){
                ShowPage(tagPage);UpdateLayout();
                var buttons=DescendantsOf(content).OfType<Button>().ToArray();
                var reveal=buttons.Single(b=>AutomationProperties.GetName(b).StartsWith("ABC****"));
                var copy=buttons.Single(b=>AutomationProperties.GetName(b)==L.Get("CopyTag"));
                var number=(TextBlock)reveal.Content;
                if(number.Text!="ABC****"||copy==reveal||reveal.ToolTip.ToString().Contains("1234"))throw new Exception("Initial tag exposure");
                Press(reveal);Refresh();
                if(number.Text!="ABC1234")throw new Exception("Tag not revealed");
                Press(reveal);
                if(number.Text!="ABC****"||AutomationProperties.GetName(reveal).Contains("1234"))throw new Exception("Tag not concealed");
                Press(reveal);ShowPage(4);
                if(number.Text!="ABC****")throw new Exception("Tag retained across navigation");
            }
            report.Add("Service tag masking, reveal, copy control separation and navigation passed");
            bool initialTheme=Theme.dark;
            var oldCard=Theme.Card.Color;
            var view=content.Children[1];
            ApplyTheme(!initialTheme);await Task.Delay(120);Save("about-live");
            if(oldCard==Theme.Card.Color||content.Children[1]!=view||page!=4)throw new Exception("Live palette switch");
            ApplyTheme(initialTheme);await Task.Delay(80);
            if(oldCard!=Theme.Card.Color)throw new Exception("Palette restoration");
            powerGraph=GpuGraph;ShowPage(3);await Task.Delay(140);Save("gpu-chart");powerGraph=0;
            ShowPage(1);await Task.Delay(100);
            var zeroButtons=DescendantsOf(content).OfType<Button>().Where(b=>AutomationProperties.GetName(b)==L.Level(0)).ToArray();
            if(zeroButtons.Length!=2||levels.Any(v=>v==0))throw new Exception("Stage zero UI defaults");
            Press(zeroButtons[0]);Refresh();await Task.Delay(120);Save("zero");
            if(!Selection().Valid()||!Selection().levels.SequenceEqual(new[]{0,2}))throw new Exception("Stage 0 UI selection");
            curve=true;if(Selection().HasZeroRequest||!Selection().Valid())throw new Exception("Stage 0 leaked to curve");
            ShowPage(1);await Task.Delay(150);Save("fan-curve");
            var plot=DescendantsOf(content).OfType<CurvePlot>().Single();
            var cplan=Selection();
            var parsed=Plan.Parse(layout,("plan "+cplan).Split(' '));
            if(parsed==null||parsed.ToString()!=cplan.ToString()||parsed.curves[0].At(55)!=2105||
                !parsed.curves[0].continuous||parsed.curves[1].continuous)throw new Exception("Fan map format");
            var simulated=TestPort.SampleData();
            simulated[0]=55;parsed.Check(simulated);int firstTarget=parsed.Desired(0);
            simulated[0]=53;parsed.Check(simulated);
            if(parsed.Desired(0)!=firstTarget||parsed.Level(1,53,0)!=1)throw new Exception("Curve hysteresis");
            simulated[0]=52;parsed.Check(simulated);
            if(parsed.Desired(0)>=firstTarget)throw new Exception("Curve drop");
            simulated[0]=87;parsed.Check(simulated);
            if(parsed.Desired(0)!=3900||parsed.Level(0,87,1)!=2||parsed.Level(1,87,1)!=2)throw new Exception("Curve boost");
            simulated[0]=82;parsed.Check(simulated);if(parsed.Desired(0)!=parsed.curves[0].At(82))throw new Exception("Unexpected latch");
            simulated[0]=79;parsed.Check(simulated);if(parsed.Desired(0)<=0)throw new Exception("Curve recovery");
            var node=plot.Node(3);
            IsHitTestVisible=true;
            try{
                plot.testPoint=node;
                plot.RaiseEvent(new MouseButtonEventArgs(Mouse.PrimaryDevice,Environment.TickCount,MouseButton.Left){RoutedEvent=Mouse.MouseDownEvent});
                if(!plot.IsMouseCaptured)throw new Exception("Curve capture");
                plot.testPoint=new Point(node.X+20,node.Y-12);
                plot.RaiseEvent(new MouseEventArgs(Mouse.PrimaryDevice,Environment.TickCount){RoutedEvent=Mouse.MouseMoveEvent});
                plot.RaiseEvent(new MouseButtonEventArgs(Mouse.PrimaryDevice,Environment.TickCount,MouseButton.Left){RoutedEvent=Mouse.MouseUpEvent});
            }finally{plot.testPoint=null;if(plot.IsMouseCaptured)plot.ReleaseMouseCapture();IsHitTestVisible=false;}
            if(maps[0].temp[3]<=60||maps[0].rpm[3]<=cplan.curves[0].rpm[3]||!Selection().Valid()||maps[1].temp[3]!=60)throw new Exception("Curve editing or snapshot isolation");
            if(maps[0].Switch(layout,0).Switch(layout,0)!=maps[0])throw new Exception("Curve toggle lost edits");
            parsed.curves[0].temp[1]=10;if(parsed.Valid())throw new Exception("Curve order");
            parsed.curves[0].temp[1]=40;parsed.curves[0].rpm[0]=0;
            if(!parsed.Valid()||!parsed.RequestsStop)throw new Exception("Continuous RPM zero");
            parsed.curves[1].rpm[0]=0;if(parsed.Valid())throw new Exception("Stage curve zero");
            maps[0].Move(layout,0,6,55,0);
            if(maps[0].rpm[6]!=3900||maps[0].temp[6]<maps[0].temp[5]+3)throw new Exception("Curve endpoint");
            curveIndex=1;ShowPage(1);await Task.Delay(100);Save("fan-steps");
            report.Add("Per-fan graph drag, immutable plans, serialization, interpolation, stages, hysteresis and no temperature override passed");
            curveIndex=0;maps[0]=FanCurve.Preset(layout,0,true);
            curve=false;targets[0]=3428;useRpm[0]=true;
            levels[0]=2;levels[1]=0;
            if(!Selection().HasZeroRequest||!Selection().Valid())throw new Exception("Mixed stage 0 with RPM");
            levels[1]=2;ShowPage(1);await Task.Delay(150);Save("rpm");
            var widgets=DescendantsOf(content).OfType<Control>().ToArray();
            var rpmInput=widgets.OfType<TextBox>().Single(b=>AutomationProperties.GetName(b)==L.Get("FanPrefix")+"1"+L.Get("TargetRpmSuffix"));
            var track=widgets.OfType<Slider>().Single(b=>AutomationProperties.GetName(b)==L.Get("FanPrefix")+"1"+L.Get("SliderSuffix"));
            var go=widgets.OfType<Button>().Single(b=>AutomationProperties.GetName(b)==L.Get("Start"));
            ApplyTheme(!initialTheme);await Task.Delay(80);
            if(track.Value!=3428||rpmInput.Text!="3428"||!track.IsLoaded)throw new Exception("Theme switch reset manual edit");
            ApplyTheme(initialTheme);
            report.Add("Live palette and unchanged RPM inputs passed");
            CheckSliderDrag((RpmSlider)track,rpmInput,report);
            await Task.Delay(100);Save("rpm-zero");
            rpmInput.Text="";if(TargetsValid()||Selection().Valid()||go.IsEnabled)throw new Exception("Empty RPM treated as zero");
            rpmInput.Text="1800";if(!Selection().Valid()||Selection().Target(0)!=1800||track.Value!=1800)throw new Exception("Low RPM");
            await Task.Delay(100);Save("rpm-low");
            useRpm[1]=true;targets[1]=0;
            if(!Selection().Valid()||!Selection().RequestsStop||Selection().HasZeroRequest||Selection().Target(0)!=1800)throw new Exception("Mixed low and zero targets");
            useRpm[1]=false;targets[1]=3350;
            var limited=TestPort.Fake();limited.tables[0][0]=2800;
            if(Layout.MinimumRpm!=0||!limited.InRange(0,0)||!limited.InRange(0,2799)||!layout.InRange(0,0)||
                !layout.InRange(0,1)||!layout.InRange(0,2799))throw new Exception("RPM floor validation");
            rpmInput.Text="9999";if(go.IsEnabled||TargetsValid())throw new Exception("Invalid RPM entry");
            track.Value=3150;if(rpmInput.Text!="3150"||!TargetsValid())throw new Exception("Slider to text");
            rpmInput.Text="3428";if(track.Value!=3428)throw new Exception("Text to slider");
            var manualButtons=widgets.OfType<Button>().Where(b=>AutomationProperties.GetName(b)==L.Level(1)).ToArray();
            Press(manualButtons[0]);
            if(track.Value!=2800||rpmInput.Text!="2800"||Selection().IsRpm(0)||Selection().levels[0]!=1)throw new Exception("Preset sync");
            rpmInput.Text="0";
            if(!Selection().RequestsStop||Selection().HasZeroRequest)throw new Exception("Numeric RPM zero");
            rpmInput.Text="2800";
            if(!Selection().IsRpm(0)||Selection().Target(0)!=2800)throw new Exception("Typed nominal RPM converted to stage");
            Press(widgets.OfType<Button>().First(b=>AutomationProperties.GetName(b)==L.Level(0)));
            if(Selection().RequestsStop||!Selection().UsesZero(0)||rpmInput.Text!="")throw new Exception("Stage zero label and intent");
            var heatToggle=widgets.OfType<Button>().Single(b=>AutomationProperties.GetName(b)==L.Get("HeatAlert"));
            if(heat.enabled)throw new Exception("Notification default");
            Press(heatToggle);
            if(!heat.enabled||!widgets.OfType<TextBox>().Single(b=>AutomationProperties.GetName(b)==L.Get("TemperatureThreshold")).IsEnabled)
                throw new Exception("Notification toggle");
            await Task.Delay(100);Save("rpm-alert");
            Press(heatToggle);
            CheckSliderDrag((RpmSlider)track,rpmInput,report);
            rpmInput.Text="3428";
            var selection=Selection();
            if(!selection.Valid()||!selection.ToString().EndsWith(" speed=3428,s")||!TargetsValid())throw new Exception("RPM defaults");
            if(selection.seconds!=0||timed)throw new Exception("Timer must default off");
            var timerButton=widgets.OfType<Button>().Single(b=>AutomationProperties.GetName(b)==L.Get("Timer"));
            Press(timerButton);if(Selection().seconds!=60)throw new Exception("Timer enable");
            running=Selection();active=true;remaining=49;Refresh();await Task.Delay(110);Save("rpm-active");
            if(rpmInput.IsReadOnly||!track.IsEnabled||!timerButton.IsEnabled||(string)go.Content!=L.Get("Apply"))throw new Exception("Live RPM editing");
            Press(timerButton);rpmInput.Text="110";
            pendingPlan=Selection();
            if(!pendingPlan.Valid()||pendingPlan.seconds!=0||running.Target(0)!=3428)throw new Exception("Live plan isolation");
            ReadReply("@applied");
            if(running.Target(0)!=110||running.seconds!=0||Pending)throw new Exception("Plan ack");
            remaining=-1;limitedMask=1;lastNotice=-100000;
            var lowSample=(int[])a.Clone();lowSample[10]=287;Accept(lowSample);Refresh();
            if(!go.IsEnabled||!widgets.OfType<Button>().Single(b=>AutomationProperties.GetName(b)==L.Get("Cool")).IsEnabled)throw new Exception("Controls locked in continuous mode");
            if(live.Text!=L.Get("ActiveContinuous")||!StageLabel(0).Contains(L.Get("AtMinimum")))throw new Exception("Floor UI");
            await Task.Delay(110);Save("continuous");
            profilePending=true;ReadReply("@mode 1");if(profile!="Cool"||running.Target(0)!=110||Pending)throw new Exception("Live profile switch");
            profile="UltraPerformance";lastNotice=-100000;limitedMask=0;active=false;running=null;remaining=0;rpmInput.Text="3428";Accept(a);
            foreach(var badTargets in new[]{new[]{-1,-1},new[]{3428},new[]{-2,0},new[]{3901,0},new[]{3428,-2}}){
                if(new Plan(fake){targets=badTargets}.Valid())throw new Exception("RPM range");
            }
            selection.curve=true;if(selection.Valid())throw new Exception("Curve mixed with RPM");
            selection.curve=false;Wmi.Version="0.0";
            if(!selection.Valid()||layout.Measured(0)||ControlNotice(selection)=="")throw new Exception("Other XPS firmware");
            Wmi.Maker="Other";
            if(selection.Valid()||layout.RpmEligible(0))throw new Exception("Non-Dell RPM request");
            TestPort.SimulateXps();
            var stopRequest=new RpmFeedback(0,2800,2800);
            for(int n=0;n<30;n++)stopRequest.Check(0,0,n);
            var hold=new RpmFeedback(0,2800,2800);
            for(int n=0;n<30;n++)hold.Check(0,287,n);
            if(!hold.Limited)throw new Exception("Zero request clamped by firmware");
            var warning=new HeatNotice{enabled=true,threshold=75,seconds=2};
            for(int k=0;k<5;k++)if(warning.Sample(1000*k,82,false,false)||warning.Sample(1000*k,82,true,true))throw new Exception("BIOS or full alert");
            if(warning.Sample(5000,76,true,false)||warning.Sample(6000,77,true,false)||warning.Sample(7000,75,true,false)||
                warning.Sample(8000,78,true,false)||warning.Sample(12000,78,true,false)||warning.Sample(13000,78,true,false)||
                !warning.Sample(14000,78,true,false)||warning.Sample(15000,81,true,false)||warning.Sample(16000,75,true,false)||
                warning.Sample(17000,78,true,false)||!warning.Sample(19000,80,true,false))throw new Exception("Thermal notice timing");
            report.Add("Distinct stage 0 and 0 RPM, clamped floor, threshold delay, gaps, suppression and rearm passed");
            var floor=new RpmFeedback(110,2800,2800);
            for(int n=0;n<3605;n++)floor.Check(0,287+n%4,n);
            if(!floor.Limited)throw new Exception("110/287 floor fallback");
            try{floor.Check(0,0,3606);throw new Exception("Stall during floor hold");}catch(IOException){}
            var changedPlan=new Plan(fake){seconds=60};
            var hotSample=TestPort.SampleData();hotSample[0]=85;changedPlan.Check(hotSample);
            changedPlan.Update(new Plan(fake){targets=new[]{110,0}});
            hotSample[0]=82;changedPlan.Check(hotSample);
            if(changedPlan.Desired(0)!=110)throw new Exception("Live target override");
            hotSample[0]=79;changedPlan.Check(hotSample);
            if(changedPlan.Target(0)!=110)throw new Exception("Thermal recovery after update");
            report.Add("110 RPM vs 287 readback, 3605 simulated ticks, stall, timer toggle, live edits and profile ack passed");
            var feedback=new RpmFeedback(3428,2800);
            feedback.Check(0,2800,12);feedback.Check(0,2800,13);feedback.Check(0,2800,14);
            feedback.Check(0,3430,15);feedback.Check(0,2800,16);feedback.Check(0,2800,17);
            try{feedback.Check(0,2800,18);throw new Exception("Missed RPM drift");}catch(IOException){}
            report.Add("RPM eligibility, defaults, serialization, range, sample settling and drift detection passed");
            await CheckMotion(report);
            ShowPage(4);TickGpu(watch.ElapsedMilliseconds);
            if(busyGpu||!double.IsNaN(V("gpuW"))||!double.IsNaN(V("gpuT")))throw new Exception("GPU sampling on inactive page");
            AcceptGpu(new GpuReading{Watts=5.4,Temperature=45});
            report.Add("GPU invalid counters, idle and background sample clearing passed");
            adapter=new AdapterPower(100,165,3);
            Width=970;Height=645;curve=true;
            if(L.Match("zh-Hant-HK")!="zh-Hant"||L.Match("zh-TW")!="zh-Hant"||L.Match("zh-SG")!="zh-Hans"||
                L.Match("fr-CA")!="fr"||L.Match("es-MX")!="es"||L.Match("ja-JP")!="en"||L.Match("de-DE")!="en")
                throw new Exception("Language fallback");
            lastNotice=-100000;
            Press(language);
            if(!languages.IsOpen)throw new Exception("Language popup unavailable");
            var choices=((StackPanel)((Border)languages.Child).Child).Children.OfType<Button>().ToArray();
            if(choices.Length!=6)throw new Exception("Language menu count");
            Press(choices[2]);
            if(L.Current!="fr"||languages.IsOpen)throw new Exception("Language popup selection");
            foreach(string code in L.Codes.Skip(1)){
                SwitchLanguage(code);
                if(L.Current!=code||title.Text!=tabs[page])throw new Exception("Language switch");
                for(int i=0;i<5;i++){ShowPage(i);await Task.Delay(50);Save("locale-"+code+i);
                    if(!L.Chinese&&DescendantsOf(content).OfType<TextBlock>().Any(b=>System.Text.RegularExpressions.Regex.IsMatch(b.Text,@"\p{IsCJKUnifiedIdeographs}")))throw new Exception("Untranslated "+code+i);}
                curve=false;ShowPage(1);Save("locale-"+code+"-manual");curve=true;
            }
            SwitchLanguage("zh-Hans");
            report.Add("Language fallback and five pages in five languages passed");
            Note(L.Get("RestoreOnTimeout"));
            for(int i=0;i<5;i++){ShowPage(i);await Task.Delay(140);Save("narrow"+i);}
            lastNotice=-100000;
            active=true;remaining=3600;ShowPage(3);await Task.Delay(100);Save("active-narrow");
            if(!live.Text.EndsWith("60:00"))throw new Exception("One hour countdown");
            active=false;remaining=0;
            Record("ac",0);Record("flow",-1);Record("watts",-16.8);Refresh();await Task.Delay(60);Save("unplugged");
            ResetAdapter();
            var extra=Layout.Detect((cmd,arg)=>{
                int id=arg&255,stage=arg>>8;
                if(cmd==0x10a3)return id==0||id==3||id==9?56:-1;
                if(id==2||id>3)return -1;
                if(cmd==0x4a3)return stage>id+1?-1:stage*1200;
                return cmd==0x2a3?1245:1;
            });
            if(extra.Stamp!="0_3_9-0_0_1200-1_0_1200_2400-3_0_1200_2400_3600_4800"||!extra.CanPlan||new Plan(extra){curve=true}.Level(2,72,1)!=4)throw new Exception("Dynamic layout incorrect "+extra.Stamp);
            Wmi.Model="Precision 5760";Wmi.Version="1.40.0";
            Configure(extra);ShowPage(1);UpdateLayout();
            var rails=DescendantsOf(content).OfType<RpmSlider>().ToArray();
            var initial=Selection();
            if(rails.Length!=2||rails[0].Maximum!=2400||rails[1].Maximum!=4800||
                maps.Any(m=>m.continuous)||initial.targets!=null||ControlNotice(initial)!=""||
                extra.RpmEligible(0)||extra.RpmEligible(2))throw new Exception("Generic Dell RPM defaults");
            rails[1].Value=3456;
            if(!Selection().Valid()||Selection().Target(2)!=3456||ControlNotice(Selection(),initial)==""||
                !Snapshot().Contains("BH=0x83"))throw new Exception("Generic Dell manual RPM");
            maps[2]=maps[2].Switch(extra,3);curve=true;
            if(!Selection().Valid()||!Selection().IsRpm(2)||ControlNotice(Selection(),initial)=="")
                throw new Exception("Generic Dell continuous curve");
            string rpmTrace="";
            foreach(uint reply in new uint[]{0,1,0x01a3,0xffff,0xffffffff}){
                int sent=0;
                try{
                    Dell.SendTarget(extra,3,3456,(cmd,arg,cx)=>{
                        if(cmd!=0x01a3||arg!=0x8303||cx!=3456)throw new Exception("Invalid BH=83 packet");
                        sent++;return reply;
                    },ref rpmTrace);
                    if(reply!=0)throw new Exception("Invalid acknowledgement accepted");
                }catch(IOException){if(reply==0)throw;}
                if(sent!=1)throw new Exception("Unexpected target write count");
            }
            report.Add("Generic Dell manual and curve selection, sparse IDs, opt-in, BH=83 and strict EAX checks passed");
            if(SupportData.Parse("TEST123",new[]{"XPS 16 DA16260\nService Tag: CODE567","XPS 16 DA16260"})!=null)throw new Exception("Wrong tag accepted");
            if(SupportData.Warranty("Service Plan · Expiry Date: 24 Mar 2027")[2]!="2027-03-24"||
                SupportData.Warranty("Dell Care Plus · End Date: 2027-03-24 · End Date: 2028-03-24")[2]!="")throw new Exception("Warranty ambiguity");
            if(SupportData.Warranty("Last scan: Mar 24, 2027")[2]!=""||SupportData.Warranty("Dell Care Plus · Expires on Mar 24, 2027")[2]!="2027-03-24"||SupportData.Warranty(EmbeddedText.Load("Fixtures")["WarrantySample"])[2]!="2028-03-24")throw new Exception("Warranty parser");
            report.Add("Dynamic fan IDs, unequal stage counts, sparse sensors, warranty parsing and tag mismatch passed");
            gpu.Dispose();gpu=new GpuMonitor("NVIDIA RTX PRO 3000 Blackwell Generation","Intel Graphics");
            ClearGpu();gpuStatus="Sleeping";
            Wmi.Model="Dell Pro Max 16 Plus MB16250";Wmi.Version="3.7.0";cpu="Intel Core Ultra  ·  Preview";mem=(64L<<30).ToString();until=service=onlineName=synced="";remoteImage=null;
            now.Clear();history.Clear();Width=1160;Height=766;admin=false;verified=false;profile="";Configure(new Layout());ShowPage(0);await Task.Delay(200);Save("promax");
            Configure(extra);admin=true;verified=true;curve=false;ShowPage(1);await Task.Delay(150);Save("multi");
            if(!VisibleFans().SequenceEqual(new[]{0,1,3}))throw new Exception("Sparse fan IDs");
            var triple=TestPort.Fake();triple.tables.Add(2,new int[]{0,2400,4200});Configure(triple);
            a[12]=2412;a[28]=1;Accept(a);profile="Optimized";
            AcceptGpu(new GpuReading{Watts=120.8,Temperature=78});Record("pkg",103.2);
            ShowPage(0);await Task.Delay(150);Save("triple");
            ShowPage(1);await Task.Delay(150);Save("triple-fans");
            Wmi.Model="Dell Pro Max 16 Plus";Wmi.Version="4.0.0";
            var unblocked=TestPort.ProLayout();
            Configure(unblocked);Accept(a);ShowPage(1);await Task.Delay(140);Save("pro-unblocked");
            var proSliders=DescendantsOf(content).OfType<RpmSlider>().ToArray();
            if(proSliders.Length!=3||proSliders.Any(b=>b.Maximum!=4300)||!Selection().levels.SequenceEqual(new[]{3,3,3})||ControlNotice(Selection())=="")
                throw new Exception("Pro Max sliders or stage 3 missing");
            proSliders[1].Value=3251;
            if(!Selection().Valid()||Selection().Target(1)!=3251||!Selection().IsRpm(1))throw new Exception("Pro Max custom RPM");
            int old=a[27];a[27]=3;Accept(a);a[27]=old;
            if(!Snapshot().Contains("Fan 2 uncontrolled")||!Snapshot().Contains("level3=selectable"))throw new Exception("Stage 3 observation");
            var sparse=TestPort.ProLayout();sparse.tables[1]=new[]{0,2100};
            Configure(sparse);ShowPage(1);UpdateLayout();
            var stepRail=DescendantsOf(content).OfType<RpmSlider>().ElementAt(1);
            stepRail.Value=1;
            if(Selection().IsRpm(1)||Selection().levels[1]!=1)throw new Exception("Stage rail mismatch");
            stepRail.Value=0;
            if(Selection().IsRpm(1)||Selection().levels[1]!=0||!Selection().Valid())throw new Exception("Stage rail zero");
            Wmi.Model="Dell Pro Max 16 Plus MB16250";Wmi.Version="3.7.0";
            var afterRefusal=TestPort.ProLayout();
            Configure(afterRefusal);Accept(a);ShowPage(1);await Task.Delay(140);Save("compat");
            report.Add("Pro Max sliders on other BIOS, single positive stage rail and level 3 telemetry passed");
            if(useRpm.Any(v=>v)||layout.InRange(1,4301)||!layout.InRange(1,4300))throw new Exception("Pro Max RPM limit");
            useRpm[0]=useRpm[1]=true;targets[0]=3200;targets[1]=2600;Width=970;Height=645;
            ShowPage(1);await Task.Delay(150);Save("rpm-pro");
            curve=true;timed=true;ShowPage(1);await Task.Delay(120);Save("curve-pro");curve=timed=false;Width=1160;Height=766;ShowPage(1);
            if(!Snapshot().Contains("nominal=0,2100,3100,4300 selectable=0,1,2,3")||Wmi.Tag!=""&&Snapshot().Contains(Wmi.Tag))throw new Exception("Diagnostic output");
            var rejected=new StageRefusal(1,3,0xffff);
            if(rejected.Notice(sparse,true)!=rejected.Message||rejected.Notice(layout,false)!=rejected.Message||
                rejected.Notice(layout,true)!=String.Format(L.Get("StageRejectedHint"),2,3))throw new Exception("Incorrect refusal guidance");
            Note(rejected.Notice(layout,true)+L.Get("Period")+L.Get("BiosAutoAccepted"),true);
            await Task.Delay(150);Save("refusal");lastNotice=-100000;
            if(!layout.Allowed(1,3)||!layout.InRange(1,4300)||new Plan(layout).levels[1]!=3)throw new Exception("Refusal altered availability");
            var many=new Layout{probes=Enumerable.Range(0,10).ToArray()};
            for(int n=0;n<16;n++)many.tables[n]=new[]{0,1100,1900,2450,3500,4400,4900};
            Configure(many);Width=970;Height=645;
            for(int j=0;j<6;j++){
                fanPage=j;
                if(!VisibleFans().SequenceEqual(Enumerable.Range(0,16).Skip(3*j).Take(3)))throw new Exception("Fan page "+j);
            }
            ShowPage(1);await Task.Delay(120);Save("last-page");
            fanPage=4;
            report.Add("3 fans per page, 16 fans across 6 pages and firmware refusal UI passed");
            for(int i=0;i<3;i++){ShowPage(i);await Task.Delay(150);Save("max"+i);}
            report.Add("5 pages rendered; sample series for layout only.");
            balloonShown=true;InitTray();
            if(tray==null||!tray.Visible)throw new Exception("Tray unavailable");
            active=true;UpdateTray();
            SwitchLanguage("fr");
            if(!active||menu.Items[0].Text!="Ouvrir Dell Control")throw new Exception("Tray localization");
            SwitchLanguage("zh-Hans");
            menu.Opacity=0;menu.Show(new System.Drawing.Point(-10000,-10000));
            menu.Items[0].Select();
            using(var bitmap=new System.Drawing.Bitmap(menu.Width,menu.Height)){
                menu.DrawToBitmap(bitmap,new System.Drawing.Rectangle(0,0,menu.Width,menu.Height));
                bitmap.Save((Theme.dark?"dark-":"")+"tray.png",System.Drawing.Imaging.ImageFormat.Png);
            }
            ApplyTheme(!initialTheme);
            if(menu.Renderer is TrayStyle){
                using(var bitmap=new System.Drawing.Bitmap(menu.Width,menu.Height)){
                    menu.DrawToBitmap(bitmap,new System.Drawing.Rectangle(0,0,menu.Width,menu.Height));
                    bitmap.Save((Theme.dark?"dark-":"")+"tray-live.png",System.Drawing.Imaging.ImageFormat.Png);
                }
            }
            ApplyTheme(initialTheme);
            menu.Close();active=false;UpdateTray();
            Press(frame.CloseButton);if(IsVisible||rendering)throw new Exception("Close did not hide");
            Reveal();if(!IsVisible)throw new Exception("Tray restore failed");
            Close();if(IsVisible)throw new Exception("Second close did not hide");
            report.Add("Tray setup, close to tray, restore passed");
            File.WriteAllLines("report.txt",report);
        }catch(Exception e){File.WriteAllText("error.txt",e.ToString());}
        if(tray!=null&&menu!=null){menu.Items[menu.Items.Count-1].PerformClick();if(tray!=null)File.WriteAllText("error.txt","Tray exit did not dispose");}
        else RequestExit();
    }
}
}
#endif
