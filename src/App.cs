using System;
using System.Linq;
using System.IO;
using System.Diagnostics;
using System.Threading;
using System.Threading.Tasks;
using System.Collections.Generic;
using System.Reflection;
using System.Text;
using System.Windows;
using System.Windows.Input;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Markup;
using System.Windows.Threading;
using System.Windows.Automation;
using Microsoft.Win32;
using P=System.Windows.Shapes.Path;
using T=DellControl.Theme;

[assembly: AssemblyVersion("1.0.0.0")]
[assembly: AssemblyFileVersion("1.0.0.0")]
[assembly: AssemblyProduct("Dell Control")]
[assembly: AssemblyCopyright("© 2026 Yisheng Liu")]
namespace DellControl {
partial class PanelWindow:Window {
    [STAThread] public static int Main(string[] args){
        if(args.Length>0&&(args[0]=="--guard"||args[0]=="--guard-v2")){
            try{return Guard.Run(args);}catch{return 3;}
        }
        try {
            var app=new Application();
            using(var gate=new Mutex(false,@"Local\DellControlUI_"+
#if CHECK
                "Test"+
#endif
                (Wmi.Admin?"Admin":"Reader"))){
                bool ok;
                try{ok=gate.WaitOne(0);}catch(AbandonedMutexException){ok=true;}
                bool created;
                using(var wake=new EventWaitHandle(false,EventResetMode.AutoReset,@"Local\DellControl_Show_"+
#if CHECK
                    "Test"+
#endif
                    (Wmi.Admin?"Admin":"Reader"),out created)){
                    if(!ok){
                        if(created)MessageBox.Show(L.Get("OlderInstanceRunning"),"Dell Control");
                        else wake.Set();
                        return 0;
                    }
                    var view=new PanelWindow();
                    var listener=ThreadPool.RegisterWaitForSingleObject(wake,(o,t)=>view.Dispatcher.BeginInvoke(new Action(view.Reveal)),null,Timeout.Infinite,false);
                    try{app.Run(view);}finally{listener.Unregister(null);gate.ReleaseMutex();}
                }
            }
            return 0;
        }catch(Exception ex){
#if CHECK
            File.WriteAllText("error.txt",ex.ToString());
#else
            MessageBox.Show(ex.Message,"Dell Control");
#endif
            return 1;
        }
    }
    const string logo="dell.path";
    string[] tabs,profiles,descriptions;
    void LoadLabels(){
        tabs=new[]{L.Get("Overview"),L.Get("FanControl"),L.Get("Temperatures"),L.Get("PowerAndBattery"),L.Get("DeviceAndSupport")};
        profiles=new[]{L.Get("Optimized"),L.Get("Cool"),L.Get("Quiet"),L.Get("UltraPerformance")};
        descriptions=new[]{L.Get("OptimizedHint"),L.Get("CoolHint"),L.Get("QuietHint"),L.Get("UltraPerformanceHint")};
    }
    static readonly string[] symbols={"\uE80F","","\uE9CA","\uE945","\uE946"};
    string cpu=Wmi.Read("Win32_Processor","Name").Replace("(R)","").Replace("(TM)","");
    string mem=Wmi.InstalledMemory();
    bool admin=Wmi.Admin,verified,active,writing,closing,stopping,warnRestore;
    int page,remaining;
    string profile="",notice="",sensorError="",lastError="";
    bool bad;
    readonly Stopwatch watch=Stopwatch.StartNew();
    long lastPower=-100000,lastSmm=-100000,lastNotice=-100000,started;
    Process child;
    Dell port;
    Layout layout=new Layout();
    bool complete;
    void Configure(Layout l){
        if(layout.Stamp==l.Stamp)return;
        fanPage=0;
        layout=l;levels=l.fans.Select(i=>l.Top(i)).ToArray();
        ResetTargets();
        probe=l.probes.FirstOrDefault();
        foreach(string k in history.Keys.Where(k=>k.StartsWith("s")||k=="peak").ToArray()){history.Remove(k);now.Remove(k);}
        ShowPage(page);
    }
    Power power=new Power();
    bool busyPower,busyDell;
    AdapterPower adapter;
    long adapterDue;
    int powerRevision;
    void ResetAdapter(){
        adapter=new AdapterPower();adapterDue=0;powerRevision++;
    }
    public Dictionary<string,double> now=new Dictionary<string,double>();
    readonly Dictionary<string,Samples> history=new Dictionary<string,Samples>();
    readonly List<Func<long,bool,bool>> motion=new List<Func<long,bool,bool>>();
    bool rendering;
    TimeSpan frameTime=TimeSpan.MinValue;
    bool CanAnimate{get{return IsVisible&&WindowState!=WindowState.Minimized&&!ending&&!Dispatcher.HasShutdownStarted&&SystemParameters.ClientAreaAnimation;}}
    void RenderWhile(bool enabled){
        if(rendering==enabled)return;
        rendering=enabled;
        if(enabled)CompositionTarget.Rendering+=RenderFrame;
        else CompositionTarget.Rendering-=RenderFrame;
    }
    void RenderFrame(object sender,EventArgs args){
        var frameArgs=(RenderingEventArgs)args;
        if(frameTime==frameArgs.RenderingTime)return;
        frameTime=frameArgs.RenderingTime;
#if CHECK
        if(frameProbe!=null)frameProbe();
#endif
        UpdateMotion();
    }
    void UpdateMotion(){
        bool animate=CanAnimate,liveMotion=false;
        long t=watch.ElapsedMilliseconds;
        foreach(var step in motion)liveMotion|=step(t,animate);
        RenderWhile(animate&&liveMotion);
    }
    readonly List<Action> bindings=new List<Action>();
    readonly Button[] nav=new Button[5];
    readonly StackPanel content=new StackPanel();
    readonly PageFit fit=new PageFit();
    TextBlock title,msg,live;
    StackPanel basicMode;
    Border alert;
    WindowFrame frame;
    Button unlock,stop;
    static readonly ControlTemplate ButtonTemplate=(ControlTemplate)XamlReader.Parse(@"
<ControlTemplate xmlns='http://schemas.microsoft.com/winfx/2006/xaml/presentation' xmlns:x='http://schemas.microsoft.com/winfx/2006/xaml' TargetType='Button'>
<Border x:Name='Box' CornerRadius='10' Background='{TemplateBinding Background}' BorderThickness='{TemplateBinding BorderThickness}' BorderBrush='{TemplateBinding BorderBrush}' Padding='{TemplateBinding Padding}'>
<Grid><ContentPresenter HorizontalAlignment='{TemplateBinding HorizontalContentAlignment}' VerticalAlignment='Center' RecognizesAccessKey='True'/></Grid></Border>
<ControlTemplate.Triggers>
<Trigger Property='IsMouseOver' Value='True'><Setter TargetName='Box' Property='BorderBrush' Value='#6D94BF'/></Trigger>
<Trigger Property='IsPressed' Value='True'><Setter TargetName='Box' Property='Opacity' Value='0.65'/></Trigger>
<Trigger Property='IsKeyboardFocused' Value='True'><Setter TargetName='Box' Property='BorderBrush' Value='#0076E0'/></Trigger>
<Trigger Property='IsEnabled' Value='False'><Setter TargetName='Box' Property='Opacity' Value='0.57'/></Trigger>
</ControlTemplate.Triggers></ControlTemplate>");
    static TextBlock Txt(string s,double size=14,Brush c=null,bool bold=false){
        return new TextBlock{Text=s,FontSize=size,FontFamily=T.Font,Foreground=c??T.Text,FontWeight=bold?FontWeights.SemiBold:FontWeights.Normal,
            VerticalAlignment=VerticalAlignment.Center,TextTrimming=TextTrimming.CharacterEllipsis};
    }
    static TextBlock Glyph(string glyph,Brush c=null,double size=18){
        var a=Txt(glyph,size,c??T.Muted);a.FontFamily=new FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets");return a;
    }
    static StackPanel Stack(params UIElement[] items){
        var p=new StackPanel();foreach(var a in items)p.Children.Add(a);return p;
    }
    static StackPanel Row(params UIElement[] items){
        var p=Stack(items);p.Orientation=Orientation.Horizontal;p.VerticalAlignment=VerticalAlignment.Center;return p;
    }
    static FrameworkElement Gap(double w=0,double h=0){return new Border{Width=w,Height=h};}
    static Grid Pair(UIElement a,UIElement b,double ratio=0,double gap=12){
        var g=new Grid();g.ColumnDefinitions.Add(new ColumnDefinition{Width=new GridLength(ratio==0?1:ratio,GridUnitType.Star)});
        g.ColumnDefinitions.Add(new ColumnDefinition{Width=new GridLength(gap)});
        g.ColumnDefinitions.Add(new ColumnDefinition{Width=ratio==0?GridLength.Auto:new GridLength(1,GridUnitType.Star)});
        Grid.SetColumn(b,2);g.Children.Add(a);g.Children.Add(b);return g;
    }
    static Grid Equal(params UIElement[] items){
        var g=new Grid();foreach(var a in items){
            if(g.Children.Count>0)g.ColumnDefinitions.Add(new ColumnDefinition{Width=new GridLength(14)});
            Grid.SetColumn(a,g.ColumnDefinitions.Count);g.ColumnDefinitions.Add(new ColumnDefinition());g.Children.Add(a);
        }return g;
    }
    static Border Box(UIElement item,Brush bg,double r=18,double padding=20){
        return new Border{Background=bg,CornerRadius=new CornerRadius(r),Padding=new Thickness(padding),Child=item};
    }
    static Border Card(UIElement item,double padding=20){
        var a=Box(item,T.Card,18,padding);a.BorderBrush=T.Line;a.BorderThickness=new Thickness(1);return a;
    }
    Button Btn(string name,Action action,bool primary=false,UIElement custom=null){
        var b=new Button{Content=(object)custom??name,Template=ButtonTemplate,FontFamily=T.Font,FontSize=14,FontWeight=FontWeights.SemiBold,
            Padding=new Thickness(15,8,15,8),Background=primary?T.Blue:T.Bg,Foreground=primary?T.White:T.Text,
            BorderThickness=new Thickness(1.5),BorderBrush=Brushes.Transparent,Cursor=Cursors.Hand,MinHeight=35,MinWidth=32,
            HorizontalContentAlignment=HorizontalAlignment.Center,VerticalContentAlignment=VerticalAlignment.Center};
        AutomationProperties.SetName(b,name);
        b.Click+=delegate{try{action();}catch(Exception e){Note(e.Message,true);}};return b;
    }
    Button Link(string label,Action a,string icon="\uE76C"){
        var b=Btn(label,a,false,Row(Txt(label,13,T.Accent,true),Gap(6),Glyph(icon,T.Accent,12)));
        b.Background=Brushes.Transparent;b.Padding=new Thickness(3,3,3,3);b.MinHeight=30;return b;
    }
    static Border Separator(){return new Border{Background=T.Line,Height=1,Margin=new Thickness(0,12,0,12)};}
    static TextBlock Hint(string s){
        var b=Txt(s,13,T.Muted);b.TextWrapping=TextWrapping.Wrap;b.TextTrimming=TextTrimming.None;b.LineHeight=21;return b;
    }
    void Add(UIElement a,double before=16){content.Children.Add(Gap(0,before));content.Children.Add(a);}
    void Bind(Action a){bindings.Add(a);a();}
    static DoubleAnimation Transition(double from,double to,int ms){
        return new DoubleAnimation(from,to,TimeSpan.FromMilliseconds(ms)){
            EasingFunction=new CubicEase{EasingMode=EasingMode.EaseOut},FillBehavior=FillBehavior.Stop
        };
    }
    TextBlock Dynamic(Func<string> f,double size=14,Brush color=null,bool bold=false,bool reading=false){
        var t=Txt("",size,color,bold);
        if(reading)System.Windows.Documents.Typography.SetNumeralAlignment(t,FontNumeralAlignment.Tabular);
        Bind(()=>{
            string next=f();
            if(t.Text!=next)t.Text=next;
        });return t;
    }
    Samples Series(string k){if(!history.ContainsKey(k))history[k]=new Samples();return history[k];}
    Trend Chart(string k, SolidColorBrush brush,double height,bool big=false,string unit=""){
        var c=new Trend(Series(k),brush,height,big,unit);
        motion.Add(c.Advance);
        Bind(()=>c.Sample(watch.ElapsedMilliseconds,CanAnimate,k.StartsWith("gpu")?gpu.Interval:active&&k.StartsWith("s")?1000:2000));return c;
    }
    double V(string k){return now.ContainsKey(k)?now[k]:Double.NaN;}
    string Num(string key,string format="0",string unit=""){return Double.IsNaN(V(key))?"—":V(key).ToString(format)+unit;}
    string BatteryState(){return Double.IsNaN(V("flow"))?L.Get("BatteryUnknown"):V("flow")<0?L.Get("Discharging"):V("flow")>0?L.Get("Charging"):V("ac")==1?L.Get("PluggedIn"):L.Get("OnBattery");}
    string Mode(){int i=Array.IndexOf(Wmi.Modes,profile);return i<0?L.Get("Unread"):profiles[i];}
    bool Ready(){return admin&&verified&&watch.ElapsedMilliseconds-lastSmm<6500;}
    void Note(string text,bool error=false){notice=text;bad=error;lastNotice=watch.ElapsedMilliseconds;Refresh();}
    PanelWindow(){
        LoadLabels();
        Title=L.Get("WindowTitle");Width=1160;Height=766;MinWidth=Math.Min(970,SystemParameters.WorkArea.Width);MinHeight=Math.Min(645,SystemParameters.WorkArea.Height);
        Width=Math.Min(Width,SystemParameters.WorkArea.Width);Height=Math.Min(Height,SystemParameters.WorkArea.Height);
        WindowStartupLocation=WindowStartupLocation.CenterScreen;Background=T.Bg;FontFamily=T.Font;Foreground=T.Text;
        UseLayoutRounding=true;TextOptions.SetTextFormattingMode(this,TextFormattingMode.Display);
        var root=new DockPanel{Background=T.Bg};
        frame=new WindowFrame(this,root,T.Card,T.Line,T.Muted,T.Soft,T.Accent);
        frame.CloseButton.ToolTip=L.Get("MinimizeToTray");
        AutomationProperties.SetName(frame.CloseButton,L.Get("MinimizeToTray"));
        var side=new DockPanel{Width=202,Background=T.Side,LastChildFill=false};
        DockPanel.SetDock(side,Dock.Left);root.Children.Add(side);
        var brand=new StackPanel{Margin=new Thickness(15,23,15,0)};
        DockPanel.SetDock(brand,Dock.Top);side.Children.Add(brand);
        string shape;
        using(var r=new StreamReader(Assembly.GetExecutingAssembly().GetManifestResourceStream(logo)))shape=r.ReadToEnd();
        var mark=new P{Data=Geometry.Parse(shape),Fill=T.Accent,Stretch=Stretch.Uniform,Width=36,Height=36};
        brand.Children.Add(Row(Gap(6),mark,Gap(10),Txt("Dell Control",19,T.Text,true)));
        brand.Children.Add(Gap(0,42));
        var foot=new StackPanel{Margin=new Thickness(15,0,15,24)};
        DockPanel.SetDock(foot,Dock.Bottom);side.Children.Add(foot);
        for(int k=0;k<5;k++){
            int j=k;
            var b=nav[k]=Btn(tabs[k],()=>ShowPage(j));
            b.MinHeight=44;b.HorizontalContentAlignment=HorizontalAlignment.Left;b.Padding=new Thickness(13,7,5,7);
            var p=k==4?foot:brand;p.Children.Add(b);p.Children.Add(Gap(0,6));
        }
        basicMode=Stack(Separator(),Row(Gap(11),Glyph("\uE7F8",T.Muted,16),Gap(9),basicLabel=Txt(L.Get("BasicMonitoring"),13,T.Muted)));
        foot.Children.Add(basicMode);
        var main=new DockPanel{MaxWidth=1340,Margin=new Thickness(27,19,27,0)};root.Children.Add(main);
        title=Txt("",26,T.Text,true);
        unlock=Btn(L.Get("FullMonitoring"),Elevate,true,Row(Glyph("\uEA18",T.White,16),Gap(7),unlockLabel=Txt(L.Get("FullMonitoring"),14,T.White,true)));
        unlock.ToolTip=L.Get("RestartAsAdmin");
        stop=Btn(L.Get("RestoreAuto"),StopSession,true);live=Txt("",14,T.Accent,true);
        var header=Pair(title,Row(live,Gap(6),stop,unlock,Gap(10),LanguageButton()));
        header.MinHeight=45;
        System.Windows.Shell.WindowChrome.SetIsHitTestVisibleInChrome(stop,true);
        System.Windows.Shell.WindowChrome.SetIsHitTestVisibleInChrome(unlock,true);
        Action reserve=()=>{
            double gap=Math.Max(0,(root.ActualWidth-side.Width-54-main.MaxWidth)/2);
            header.Margin=new Thickness(0,0,Math.Max(0,145-gap),0);
        };
        root.SizeChanged+=delegate{reserve();};reserve();
        msg=Hint("");alert=Box(msg,T.Soft,10,10);alert.Margin=new Thickness(0,8,0,0);
        var top=Stack(header,alert);DockPanel.SetDock(top,Dock.Top);main.Children.Add(top);
        fit.Child=content;content.Margin=new Thickness(0,0,0,18);main.Children.Add(fit);
        PreviewKeyDown+=(s,e)=>{if(Keyboard.Modifiers==ModifierKeys.Control&&e.Key>=Key.D1&&e.Key<=Key.D5){ShowPage((int)e.Key-(int)Key.D1);e.Handled=true;}};
        Deactivated+=delegate{if(concealTag!=null)concealTag();};
        IsVisibleChanged+=delegate{if(!IsVisible&&concealTag!=null)concealTag();UpdateMotion();};
        StateChanged+=delegate{if(WindowState==WindowState.Minimized&&concealTag!=null)concealTag();UpdateMotion();};
        Closing+=OnClosing;
        Application.Current.SessionEnding+=OnSessionEnding;
        Closed+=delegate{ending=true;SystemEvents.UserPreferenceChanged-=ThemeChanged;if(!busyGpu)gpu.Dispose();RenderWhile(false);SystemEvents.PowerModeChanged-=OnPower;Application.Current.SessionEnding-=OnSessionEnding;DisposeTray();};
        SystemEvents.PowerModeChanged+=OnPower;
#if !CHECK
        SystemEvents.UserPreferenceChanged+=ThemeChanged;
#endif
        LoadDevice();LoadCoverage();ShowPage(0);
        var timer=new DispatcherTimer{Interval=TimeSpan.FromSeconds(1)};
        timer.Tick+=delegate{Tick();ApplyTheme(T.SystemDark());};Loaded+=delegate{
#if CHECK
            BeginCheck();
#else
            InitTray();Tick();timer.Start();
#endif
        };
    }
    void ThemeChanged(object sender,UserPreferenceChangedEventArgs e){
        if(!Dispatcher.HasShutdownStarted)Dispatcher.BeginInvoke(new Action(()=>{if(!ending){ApplyTheme(T.SystemDark());if(e.Category==UserPreferenceCategory.Locale&&L.Choice=="system")SwitchLanguage("system");}}));
    }
    static void RepaintTheme(DependencyObject parent){
        if(parent is Ribbon||parent is Trend||parent is Turbine||parent is CurvePlot)((UIElement)parent).InvalidateVisual();
        for(int i=0;i<VisualTreeHelper.GetChildrenCount(parent);i++)RepaintTheme(VisualTreeHelper.GetChild(parent,i));
    }
    void ApplyTheme(bool night){
        if(!T.Apply(night))return;
        RepaintTheme(this);
        if(menu!=null)menu.Invalidate(true);
    }
    void OnPower(object sender,PowerModeChangedEventArgs e){
        Dispatcher.BeginInvoke(new Action(()=>{
            if(e.Mode==PowerModes.StatusChange){adapterDue=0;return;}
            ResetAdapter();ClearGpu();nextGpu=0;
            if(active)StopSession();
        }));
    }
    void Elevate(){
        if(admin||active)return;
        try{Process.Start(new ProcessStartInfo(Assembly.GetExecutingAssembly().Location){Verb="runas",UseShellExecute=true});RequestExit();}
        catch{Note(L.Get("AdminDenied"));}
    }
    void ShowPage(int index){
        if(concealTag!=null){concealTag();concealTag=null;}
        RenderWhile(false);motion.Clear();page=index;bindings.Clear();content.Children.Clear();title.Text=tabs[index];
        for(int k=0;k<5;k++){
            var color=k==index?T.White:T.Muted;
            UIElement glyph=k==1?(UIElement)new Turbine{Width=21,Height=21,tint=color,rpm=3900}:Glyph(symbols[k],color,19);
            nav[k].Content=Row(glyph,Gap(13),Txt(tabs[k],L.Chinese?15:14,k==index?T.White:T.Text,k==index));
            nav[k].Background=k==index?T.Blue:Brushes.Transparent;
            AutomationProperties.SetName(nav[k],tabs[k]);nav[k].ToolTip=tabs[k]+"  Ctrl+"+(k+1);
        }
        if(index==0)Home();if(index==1)Fans();if(index==2)Temps();if(index==3)Energy();if(index==4)Support();
        Refresh();
    }
    void Refresh(){
        long t=watch.ElapsedMilliseconds;
        basicMode.Visibility=admin?Visibility.Collapsed:Visibility.Visible;
        unlock.Visibility=admin?Visibility.Collapsed:Visibility.Visible;
        stop.Visibility=active?Visibility.Visible:Visibility.Collapsed;stop.IsEnabled=!stopping;
        live.Text=active?(stopping?L.Get("Restoring"):remaining<0?L.Get("ActiveContinuous"):remaining>0?L.Get("TimeLeft")+String.Format("{0:00}:{1:00}",remaining/60,remaining%60):L.Get("Connecting")):"";
        var warning=warnRestore?L.Get("RestoreWarning"):sensorError;
        if(admin&&warning==""&&t-lastSmm>6500&&t>6500)warning=L.Get("SensorTimeout");
        string note=(t-lastNotice<(bad?17000:6500))?notice:"";
        if(warning!=""&&note!=warning)note=warning+"  "+note;
        alert.Visibility=String.IsNullOrEmpty(note)?Visibility.Collapsed:Visibility.Visible;
        msg.Text=note;msg.Foreground=warning!=""||bad?T.Orange:T.Accent;
        live.Foreground=T.Accent;UpdateTray();
        foreach(var b in bindings)b();
        UpdateMotion();
    }
    int count;
    static readonly string[] wattKeys={"pkg","pp0","pp1","dram","pct","ac","flow","watts","rem","volts","cap","cycles","design","health"};
    void Record(string k,double v){
        if(k=="ac"&&v!=1)ResetAdapter();
        now[k]=v;Series(k).Add(v);
    }
    void Expire(string key){
        if(!now.Remove(key))return;
        if(key=="ac")ResetAdapter();
        Series(key).Add(double.NaN);
    }
    // Passive snapshots only. A BIOS-reported state cannot prove that a
    // manual command succeeded. Keep these separate from controlled samples.
    readonly Dictionary<string,string> stageThree=new Dictionary<string,string>();
    void ObserveStageThree(int[] sample,int peak){
        if(!Wmi.IsPro||active||warnRestore||writing||peak<1||peak>127)return;
        var ids=layout.fans;
        for(int k=0;k<ids.Length;k++){
            int id=ids[k];
            if(sample[26+id]!=3||sample[10+id]<0||sample[10+id]>30000)continue;
            string key="Fan "+(id+1)+" uncontrolled "+profile+" AC="+Num("ac");
            if(stageThree.Count>=96&&!stageThree.ContainsKey(key))stageThree.Remove(stageThree.Keys.First());
            stageThree[key]=DateTime.Now.ToString("HH:mm:ss")+" peak="+peak+"C rpm="+sample[10+id]+" adapter(last)="+(adapter.Watts>0?adapter.Watts+"W":"?");
        }
    }
    void Accept(int[] sample){
        lastSmm=watch.ElapsedMilliseconds;sensorError="";
        complete=layout.Complete(sample);for(int i=0;i<42;i++)Record("s"+i,sample[i]<0?double.NaN:sample[i]);
        var peak=sample.Take(10).Max();Record("peak",peak<0?Double.NaN:peak);
        ObserveStageThree(sample,peak);
    }
    void Tick(){
        long t=watch.ElapsedMilliseconds;
        if(active&&child!=null&&!stopping)try{
            if(t-Math.Max(lastSmm,started)>7500)StopSession();else child.StandardInput.WriteLine("beat");
        }catch{}
        TickGpu(t);
        if(t-lastPower>6500)foreach(var key in wattKeys)Expire(key);
        if(t-lastSmm>6500){
            for(int k=0;k<42;k++)Expire("s"+k);
            Expire("peak");
            if(adapter.Watts>0)ResetAdapter();
        }
        if(count++%2==0){
            if(!busyPower)PollPower();
            if(admin&&!active&&!busyDell&&!writing)PollDell();
        }
        Refresh();
    }
    async void PollPower(){
        busyPower=true;
        try{
            var v=await Task.Run(()=>power.Read());
            if(v.Count>0)lastPower=watch.ElapsedMilliseconds;
            foreach(var k in wattKeys)Record(k,v.ContainsKey(k)?v[k]:Double.NaN);
        }catch{}finally{busyPower=false;Refresh();}
    }
    async void PollDell(){
        busyDell=true;
        try{
            if(!Wmi.Target)throw new IOException(L.Get("UnsupportedModel"));
            bool update=count%30==1||profile=="";
            string mode=profile;
            int revision=powerRevision;
            bool readAdapter=V("ac")!=0&&watch.ElapsedMilliseconds>=adapterDue;
            AdapterPower next=new AdapterPower();
            var data=await Task.Run(()=>{
                if(port==null)port=new Dell();
                if(update)mode=Wmi.Profile();
                var sample=port.Sample();
                if(readAdapter)next=port.ReadAdapter();
                return sample;
            });
            if(readAdapter&&revision==powerRevision){
                adapter=next;
                adapterDue=watch.ElapsedMilliseconds+(next.Watts>0?9500:3500);
            }
            Configure(port.layout);verified=port.verified;profile=mode;Accept(data);
            if(!verified)sensorError=L.Get("IncompleteFanData");
            else if(!complete)sensorError=L.Get("IncompleteSensorData");
            else if(profile=="")sensorError=L.Get("NoThermalProfile");
        }catch(Exception e){
            ResetAdapter();
            verified=false;sensorError=L.Get("SensorError")+e.Message;
            if(port!=null){port.Dispose();port=null;}
        }finally{busyDell=false;Refresh();}
    }
    async Task WaitIdle(){while(busyDell)await Task.Delay(70);}
    bool Ask(string text){return MessageBox.Show(this,text,"Dell Control",MessageBoxButton.OKCancel,MessageBoxImage.Information,MessageBoxResult.Cancel)==MessageBoxResult.OK;}
    Plan pendingPlan;
    bool profilePending;
    int limitedMask;
    bool Pending{get{return pendingPlan!=null||profilePending;}}
    bool CanEdit{get{return !writing&&!stopping&&!closing&&!Pending;}}
    bool CanSend{get{return active&&remaining!=0&&CanEdit&&Ready()&&complete;}}
    void LogChange(string text){
        if(lastReport.Length>14000)lastReport=lastReport.Substring(0,2400)+"\n…\n"+lastReport.Substring(lastReport.Length-8000);
        lastReport+=DateTime.Now.ToString("T")+" "+text+"\n";
    }
    string ControlNotice(Plan p,Plan previous=null){
        bool rpm=false,stage=false;
        var ids=p.layout.fans;
        Func<Plan,int,bool> third=(plan,k)=>!plan.IsRpm(k)&&(plan.curves==null?plan.levels[k]==3:
            plan.curves[k].rpm.Any(v=>FanCurve.Nearest(plan.layout,ids[k],v)==3));
        for(int k=0;k<ids.Length;k++){
            rpm|=p.IsRpm(k)&&!p.layout.Measured(ids[k])&&(previous==null||!previous.IsRpm(k));
            stage|=Wmi.IsPro&&third(p,k)&&(previous==null||!third(previous,k));
        }
        var lines=new List<string>();
        if(stage)lines.Add(L.Get("ProMaxLevelThreeWarning"));
        if(rpm)lines.Add(L.Get("UntestedRpmWarning"));
        return String.Join("\n",lines);
    }
    void QueueChange(Plan next,int mode){
        if(!CanSend||child==null)return;
        if(next!=null){
            if(!next.Valid()||next.layout!=layout)return;
            if(next.ToString()==running.ToString()){Note(L.Get("AlreadyApplied"));return;}
            string caution=ControlNotice(next,running);
            if(caution!=""||(next.RequestsStop&&!running.RequestsStop)){
                var current=running;
                if(next.RequestsStop&&!running.RequestsStop)caution+=(caution==""?"":"\n")+L.Get("ConfirmStop");
                if(!Ask(caution)||
                    !CanSend||child==null||running!=current)return;
            }
            pendingPlan=next;
        }else profilePending=true;
        try{child.StandardInput.WriteLine(next==null?"mode "+mode:"plan "+next);}
        catch{pendingPlan=null;profilePending=false;StopSession();Note(L.Get("ControllerDisconnected"),true);}
        Refresh();
    }
    bool ReadReply(string line){
        if(line=="@applied"&&pendingPlan!=null){
            running=pendingPlan;pendingPlan=null;limitedMask=0;
            LogChange("Plan "+running);
            Note(L.Get("SettingsApplied"));
        }else if(line.StartsWith("@mode ")){
            int k=Int32.Parse(line.Substring(6));
            profile=Wmi.Modes[k];profilePending=false;
            LogChange("Profile "+profile);
            Note(L.Get("ProfileConfirmed")+profiles[k]+L.Get("ProfileKeepsSettings"));
        }else if(line.StartsWith("@modeError ")){
            profilePending=false;
            string error=Encoding.UTF8.GetString(Convert.FromBase64String(line.Substring(11)));
            LogChange("Profile error "+error);
            Note(L.Get("ProfileUnconfirmed")+error,true);
        }else if(line=="@invalid"){
            pendingPlan=null;profilePending=false;Note(L.Get("VerificationFailed"),true);
        }else return false;
        return true;
    }
    async void ChangeMode(int k){
        if(!Ready()||!CanEdit||warnRestore||profile==Wmi.Modes[k]||(active&&!CanSend))return;
        var owner=child;
        if(!Ask(L.Get("SwitchProfilePrefix")+profiles[k]+L.Get("SwitchProfileSuffix")))return;
        if(owner!=child||!CanEdit||!Ready()||warnRestore)return;
        if(active){QueueChange(null,k);return;}
        writing=true;Refresh();
        try{
            await WaitIdle();await Task.Run(()=>Wmi.Profile(Wmi.Modes[k]));profile=Wmi.Modes[k];Note(L.Get("ProfileConfirmed")+profiles[k]);
        }catch(Exception e){profile="";Note(e.Message,true);}finally{writing=false;Refresh();if(closing)FinishExit();}
    }
    async void Restore(){
        if(active){StopSession();return;}
        if(!Ready()||writing)return;
        writing=true;
        try{
            await WaitIdle();warnRestore=!await Task.Run(()=>port.Restore());
            if(!warnRestore)Note(L.Get("BiosAutoAccepted"));
        }catch(Exception e){warnRestore=true;Note(e.Message,true);}finally{writing=false;Refresh();if(closing)FinishExit();}
    }
    void StopSession(){
        stopping=true;
        try{if(child!=null)child.StandardInput.Close();}catch{}
        Refresh();
    }
    string lastReport="";
    string Snapshot(){
        var text=new StringBuilder();
        text.AppendLine("Dell Control | "+Wmi.Model+" | BIOS "+Wmi.Version+" | "+profile);
        foreach(int i in layout.fans)
            text.AppendLine("Fan "+(i+1)+" [id="+i+"] stage="+Num("s"+(26+i))+" rpm="+Num("s"+(10+i))+" nominal="+String.Join(",",layout.tables[i])+" selectable="+String.Join(",",Enumerable.Range(0,layout.tables[i].Length).Where(v=>layout.Allowed(i,v))));
        foreach(int i in layout.fans)
            text.AppendLine("Fan "+(i+1)+" level3="+(layout.NominalTop(i)<3?"not enumerated":"selectable")+
                " slider="+(layout.RpmEligible(i)?"target RPM 0.."+layout.MaxRpm(i)+" (0x01A3 / BH=0x83, experimental)":"levels only"));
        if(Wmi.IsPro){
            text.AppendLine("Stage 3 outside Dell Control sessions (latest per profile/power): "+(stageThree.Count==0?"none":""));
            foreach(var item in stageThree)text.AppendLine(item.Key+" "+item.Value);
        }
        text.AppendLine(cpu+" | "+power.details);
        text.AppendLine("Temperatures (C): "+String.Join(", ",layout.probes.Select(i=>i+"="+Num("s"+i))));
        return text.ToString();
    }
    string ReportText(){return Snapshot()+(lastReport==""?"":"\nLast session\n"+lastReport);}
    bool copying;
    static Task<bool> TryCopy(string text,Action<string> write){
        var done=new TaskCompletionSource<bool>();
        var worker=new Thread(()=>{
            for(int i=0;i<6;i++){
                try{write(text);done.TrySetResult(true);return;}
                catch(System.Runtime.InteropServices.ExternalException){if(i<5)Thread.Sleep(55+45*i);}
                catch{break;}
            }
            done.TrySetResult(false);
        });
        worker.IsBackground=true;worker.SetApartmentState(ApartmentState.STA);worker.Start();
        return done.Task;
    }
    async void CopyText(string text,bool diagnostic){
        if(copying)return;
        copying=true;
        try{
            bool ok=await TryCopy(text,value=>System.Windows.Forms.Clipboard.SetDataObject(
                new System.Windows.Forms.DataObject(System.Windows.Forms.DataFormats.UnicodeText,value),true,0,0));
            if(!IsVisible||closing||ending)return;
            if(ok)Note(diagnostic?L.Get("DiagnosticsCopied"):L.Get("TagCopied"));
            else if(diagnostic)ViewDiagnostics(text,true);
            else Note(L.Get("ClipboardBusy"),true);
        }catch(Exception e){Note(L.Get("CopyFailed")+e.Message,true);}
        finally{copying=false;}
    }
    void CopyDiagnostics(){CopyText(ReportText(),true);}
    void ViewDiagnostics(string data,bool failed){
        var dialog=new Window{Title=L.Get("DiagnosticsTitle"),Owner=this,WindowStartupLocation=WindowStartupLocation.CenterOwner,
            Width=Math.Min(660,SystemParameters.WorkArea.Width),Height=Math.Min(482,SystemParameters.WorkArea.Height),
            ResizeMode=ResizeMode.NoResize,Background=T.Bg,FontFamily=T.Font};
        var output=new TextBox{IsReadOnly=true,TextWrapping=TextWrapping.Wrap,FontFamily=new FontFamily("Consolas, Microsoft YaHei UI"),
            FontSize=14,Padding=new Thickness(12),VerticalScrollBarVisibility=ScrollBarVisibility.Auto,Text=data.Replace("\r\n","\n").Replace("\n","\r\n"),
            Foreground=T.Text,Background=T.Card,BorderBrush=T.Line};
        var note=Hint(failed?L.Get("DiagnosticsFallback"):L.Get("DiagnosticsDescription"));
        var save=Btn(L.Get("SaveAsText"),()=>{
            try{
                var picker=new SaveFileDialog{Title=L.Get("SaveDiagnostics"),Filter=L.Get("TextFileFilter"),DefaultExt=".txt",
                    FileName="Dell-Control-Fans-"+DateTime.Now.ToString("yyyyMMdd-HHmmss")+".txt"};
                if(picker.ShowDialog(dialog)==true){File.WriteAllText(picker.FileName,data,Encoding.UTF8);note.Text=L.Get("DiagnosticsSaved");}
            }catch{note.Text=L.Get("DiagnosticsSaveFailed");}
        },true);
        var done=Btn(L.Get("Close"),dialog.Close);done.IsCancel=true;
        var head=Stack(Txt(L.Get("DiagnosticsTitle"),19,T.Text,true),Gap(0,15),note,Gap(0,12));
        var bottom=Row(done,Gap(10),save);bottom.HorizontalAlignment=HorizontalAlignment.Right;bottom.Margin=new Thickness(0,15,0,0);
        var panel=new DockPanel{Margin=new Thickness(24)};
        DockPanel.SetDock(head,Dock.Top);DockPanel.SetDock(bottom,Dock.Bottom);
        panel.Children.Add(head);panel.Children.Add(bottom);panel.Children.Add(output);
        new WindowFrame(dialog,panel,T.Card,T.Line,T.Muted,T.Soft,T.Accent,35,19);
        dialog.ShowDialog();
    }
    async void StartSession(Plan p,bool boost=false){
        if(!Ready()||!complete||active||writing||!p.Valid()||warnRestore)return;
        string explain=p.curves!=null?L.Get("CurveSummary")+p.delta+" °C"+ L.Get("Period") +"\n"+String.Join(L.Get("Comma"),p.curves.Select((c,i)=>L.Get("FanPrefix")+(layout.fans[i]+1)+(c.continuous?L.Get("ContinuousRpmSuffix"):L.Get("FixedLevelsSuffix")))) + L.Get("Period"):String.Join(L.Get("Comma"),p.levels.Select((v,i)=>L.Get("FanPrefix")+(layout.fans[i]+1)+" · "+L.Level(v)))+L.Get("Period");
        if(p.targets!=null){
            explain=L.Get("ExperimentalRpm")+String.Join(L.Get("Comma"),p.levels.Select((v,i)=>L.Get("FanPrefix")+(layout.fans[i]+1)+" · "+(p.IsRpm(i)?p.Target(i)+" RPM":L.Level(v))))+L.Get("Period");
            if(layout.fans.Where((id,i)=>p.Target(i)>0&&p.Target(i)<layout.MinTarget(id)).Any())
                explain+=L.Get("BelowLevelOne");
            explain+=L.Get("RpmTestWarning");
        }
        string caution=ControlNotice(p);
        if(caution!="")explain+="\n"+caution;
        if(p.HasZeroRequest)explain+=L.Get("LevelZeroWarning");
        if(p.RequestsStop)explain+=L.Get("ZeroRpmWarning");
        string length=p.seconds==0?L.Get("UntimedSession"):L.Get("RestoreAfter")+p.seconds+L.Get("SecondsSuffix");
        if(!Ask(explain+"\n\n"+length+L.Get("SessionWarning")))return;
        if(p.layout!=layout||!Ready()||!complete||active||writing||warnRestore)return;
        if(boost){
            timed=true;duration=30;curve=false;levels=p.levels.ToArray();Array.Clear(useRpm,0,useRpm.Length);ShowPage(1);
        }
        lastReport=DateTime.Now.ToString("s")+"\n"+Snapshot()+explain+"\nPlan "+p+"\n";
        running=p;active=true;remaining=0;stopping=false;lastError="";started=watch.ElapsedMilliseconds;Refresh();
        try{
            await WaitIdle();if(stopping)return;
            var info=new ProcessStartInfo(Assembly.GetExecutingAssembly().Location,"--guard-v2 "+p){
                UseShellExecute=false,CreateNoWindow=true,RedirectStandardInput=true,RedirectStandardOutput=true
            };
            child=Process.Start(info);child.StandardInput.AutoFlush=true;child.StandardInput.WriteLine("beat");
            while(true){
                var line=await child.StandardOutput.ReadLineAsync();if(line==null)break;
                if(line.StartsWith("@")&&ReadReply(line))continue;
                if(line.StartsWith("#")){lastReport+=Encoding.UTF8.GetString(Convert.FromBase64String(line.Substring(1)));continue;}
                if(line.StartsWith("!")){lastError=Encoding.UTF8.GetString(Convert.FromBase64String(line.Substring(1)));continue;}
                var a=line.Split(',').Select(Int32.Parse).ToArray();
                if(a.Length>=44&&a.Length<=46){
                    int mask=a.Length>=45?a[44]:0;
                    if(mask!=limitedMask){limitedMask=mask;LogChange("Low RPM limit mask "+mask);}
                    Accept(a.Take(42).ToArray());remaining=a[42];
                    CheckHeat(a.Length<46||a[45]!=0);
                    Refresh();
                }
            }
            await Task.Run(()=>child.WaitForExit());
            int code=child.ExitCode;
            if(code==4)Note(lastError!=""?lastError+L.Get("ControlNotStarted"):L.Get("ControlFailed"),true);
            else if(code!=0){warnRestore=true;Note((lastError==""?"":lastError+L.Get("Period"))+L.Get("RestoreUnconfirmed"),true);}
            else Note((lastError==""?"":lastError+L.Get("Period"))+L.Get("BiosAutoAccepted"),lastError!="");
            lastReport+="Result "+code+" · "+notice;
        }catch(Exception e){warnRestore=child!=null;Note(e.Message,true);lastReport+="Error "+e.Message;}
        finally{
            if(child!=null){try{child.StandardInput.Close();}catch{}child.Dispose();child=null;}
            heat.Reset();pendingPlan=running=null;limitedMask=0;profilePending=active=stopping=false;
            ResetAdapter();
            Refresh();
            if(closing)FinishExit();
            else if(warnRestore)Reveal();
            else NotifyHidden(notice);
        }
    }
}
}
