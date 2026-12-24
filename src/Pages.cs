using System;
using System.Linq;
using System.IO;
using System.Diagnostics;
using System.Text;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Automation;
using System.Windows.Media.Effects;
using System.Security.Cryptography;
using System.Globalization;
using T=DellControl.Theme;

namespace DellControl {
partial class PanelWindow {
    string service="",source="",since="",until="",checkedOn="";
    string CoverageKey(){using(var sha=SHA256.Create())return Convert.ToBase64String(sha.ComputeHash(Encoding.UTF8.GetBytes(Wmi.Tag)));}
    void LoadCoverage(){
        try{
            var old=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"XPSControl","coverage.txt");
            var lines=File.ReadAllLines(File.Exists(file)?file:old);
            if(Wmi.Tag!=""&&lines.Length==6&&lines[0]==CoverageKey()){
                DateTime end=DateTime.ParseExact(lines[3],"yyyy-MM-dd",CultureInfo.InvariantCulture);
                service=lines[1];since=lines[2];until=end.ToString("yyyy-MM-dd");source=lines[4];checkedOn=lines[5];
            }
        }catch{}
    }
    string Coverage(){
        if(service=="")return L.Get("ViewWarranty");
        string status=DateTime.ParseExact(until,"yyyy-MM-dd",CultureInfo.InvariantCulture)<DateTime.Today?L.Get("Expired"):L.Get("Expires");
        return L.CoverageLabel(service)+"    ·    "+(L.Chinese?until.Replace("-",".")+status:status+" "+until);
    }
    Action concealTag;
    static string MaskTag(string tag){
        if(String.IsNullOrWhiteSpace(tag))return L.Get("Unread");
        int visible=Math.Max(0,tag.Length-4);
        return tag.Substring(0,visible)+new string('*',tag.Length-visible);
    }
    UIElement TagRow(){
#if CHECK
        string tag="ABC1234";
#else
        string tag=Wmi.Tag;
#endif
        var label=Txt(L.Get("ServiceTag"),13,T.Muted);
        string masked=MaskTag(tag);
        if(String.IsNullOrWhiteSpace(tag))return Row(label,Gap(9),Txt(masked,14,T.Muted));
        var value=Txt(masked,15,T.Text,true);
        value.FontFamily=new FontFamily("Consolas");
        bool shown=false;
        Action<bool> display=null;
        var toggle=Btn(L.Get("ShowTag"),()=>display(!shown),false,value);
        toggle.Background=Brushes.Transparent;toggle.MinHeight=30;toggle.Padding=new Thickness(5,2,5,2);
        display=reveal=>{
            shown=reveal;
            value.Text=shown?tag:masked;
            string action=L.Get(shown?"HideTag":"ShowTag");
            toggle.ToolTip=action;
            AutomationProperties.SetName(toggle,value.Text+" · "+action);
        };
        display(false);
        concealTag=()=>{if(shown)display(false);};
        var copy=Btn(L.Get("CopyTag"),()=>CopyText(tag,false),false,Glyph("\uE8C8",T.Accent,14));
        copy.Background=Brushes.Transparent;copy.Padding=new Thickness(4);copy.MinWidth=28;copy.MinHeight=30;
        copy.ToolTip=L.Get("CopyTag");
        return Row(label,Gap(4),toggle,copy);
    }
    string Specs(){
        var label=Wmi.MemoryLabel(mem);return cpu+(label==""?"":"    /    "+label);
    }
    Grid Hero(){
        var g=new Grid{Height=211};
        g.Children.Add(new Ribbon());
        bool art=Wmi.IsXps||Wmi.IsPro||remoteImage!=null;
        if(art){
            var img=new Image{Source=remoteImage??T.Image(Wmi.IsPro?"promax.png":"xps.png"),Stretch=Stretch.Uniform,Height=196,MaxWidth=remoteImage!=null?338:275,HorizontalAlignment=HorizontalAlignment.Right,Margin=new Thickness(0,0,remoteImage!=null?22:53,0)};
            RenderOptions.SetBitmapScalingMode(img,BitmapScalingMode.HighQuality);
            img.Effect=new DropShadowEffect{Color=Color.FromRgb(12,34,64),Opacity=.29,ShadowDepth=10,Direction=273,BlurRadius=21};
            img.RenderTransformOrigin=new Point(.5,.5);img.RenderTransform=new RotateTransform(remoteImage==null&&!Wmi.IsPro?7:0);g.Children.Add(img);
            AutomationProperties.SetName(img,Wmi.Name);
        }
        var chip=Box(Txt(Wmi.Code,12,T.Muted,true),T.Card,6,5);chip.VerticalAlignment=VerticalAlignment.Center;
        chip.Visibility=Wmi.Code!=""?Visibility.Visible:Visibility.Collapsed;
        var name=new Viewbox{Stretch=Stretch.Uniform,StretchDirection=StretchDirection.DownOnly,HorizontalAlignment=HorizontalAlignment.Left,Child=Row(Txt(DisplayName(),Wmi.IsPro?28:34,T.Text,true),Gap(14),chip)};
        var support=Btn(L.Get("ViewWarrantyDetails"),()=>ShowPage(4),false,Row(Glyph("\uEA18",T.Teal,17),Gap(8),Txt(Coverage(),14,T.Text,true),Gap(9),Glyph("\uE76C",T.Muted,12)));
        support.Background=Brushes.Transparent;support.Padding=new Thickness(2,3,4,3);support.MinHeight=31;support.HorizontalAlignment=HorizontalAlignment.Left;
        var graphics=new Viewbox{Stretch=Stretch.Uniform,StretchDirection=StretchDirection.DownOnly,HorizontalAlignment=HorizontalAlignment.Left,
            Child=Row(Txt("GPU",13,T.Muted,true),Gap(9),Txt(L.Get(gpu.Models),15,T.Muted)),ToolTip=L.Get(gpu.Models)};
        var info=Stack(name,Gap(0,4),Txt(Specs(),15,T.Muted),Gap(0,3),graphics,Gap(0,8),
            Row(TagRow(),Gap(9),Txt("│",13,T.Muted),Gap(13),Txt("BIOS  "+Wmi.Version,14,T.Muted)),support);
        info.Margin=new Thickness(28,0,art?(remoteImage!=null?345:290):24,0);info.VerticalAlignment=VerticalAlignment.Center;g.Children.Add(info);return g;
    }
    bool HasAdapter{get{return admin&&V("ac")==1&&adapter.Watts>0;}}
    string AdapterLabel(){
        if(!HasAdapter)return L.Get("Adapter");
        if(active)return adapter.Current>0?L.Get("LastReading"):L.Get("LastRating");
        return adapter.Current>0?L.Get("Adapter"):L.Get("Rated");
    }
    string AdapterValue(){
        if(V("ac")==0)return L.Get("Disconnected");
        if(!admin)return L.Get("AdminRequired");
        if(V("ac")!=1)return "—";
        if(!HasAdapter)return active?L.Get("RefreshAfterSession"):L.Get("Unknown");
        return adapter.Watts+" W";
    }
    string AdapterHint(){
        if(!HasAdapter)return L.Get("AdapterHint");
        return (active?L.Get("LastReadingHint"):"")+
            L.Get("DetectedPower")+(adapter.Current>0?adapter.Current+" W":"—")+
            L.Get("RatedPower")+(adapter.Rated>0?adapter.Rated+" W":"—")+
            (adapter.Psid.HasValue?L.Get("AdapterId")+(adapter.Psid.Value?L.Get("Valid"):L.Get("Unconfirmed")):"");
    }
    Border AdapterBadge(){
        var label=Dynamic(()=>AdapterLabel()+"  "+AdapterValue(),12,T.Teal,true,true);
        var badge=Box(label,T.Bg,7,0);
        badge.Padding=new Thickness(8,3,8,3);badge.Margin=new Thickness(10,0,0,0);
        badge.VerticalAlignment=VerticalAlignment.Center;
        Bind(()=>{
            badge.Visibility=HasAdapter?Visibility.Visible:Visibility.Collapsed;
            badge.ToolTip=AdapterHint();
        });
        return badge;
    }
    Grid AdapterRow(){
        var name=Dynamic(()=>!HasAdapter?L.Get("AcAdapter"):active?(L.Chinese?L.Get("Adapter"):"")+AdapterLabel():
            adapter.Current>0?L.Get("DetectedAdapter"):L.Get("RatedAdapter"),14,T.Muted);
        var value=Dynamic(AdapterValue,16,T.Teal,true,true);
        var rated=Dynamic(()=>HasAdapter&&adapter.Current>0&&adapter.Rated>0&&adapter.Current!=adapter.Rated?
            L.Get("RatedSuffix")+adapter.Rated+" W":"",13,T.Muted,false,true);
        var row=Pair(name,Row(value,rated));row.MinHeight=36;
        Bind(()=>{row.ToolTip=AdapterHint();value.Foreground=HasAdapter?T.Teal:T.Muted;});
        return row;
    }
    Button DetailArrow(string label,Action go){
        var b=Btn(L.Get("ViewPrefix")+label,go,false,Glyph("\uE76C",T.Muted,13));
        b.Padding=new Thickness(3);b.MinHeight=28;b.Background=Brushes.Transparent;b.ToolTip=L.Get("ViewPrefix")+label;return b;
    }
    FrameworkElement ChipRow(bool graphics,bool powerRow,SolidColorBrush tint){
        var key=graphics?(powerRow?"gpuW":"gpuT"):(powerRow?"pkg":"s0");
        string unit=powerRow?"W":"°C";
        var label=powerRow?(graphics?L.Get("Power"):L.Get("Package")):L.Get("TemperatureShort");
        var number=Dynamic(()=>Num(key,powerRow?"0.0":"0"),23,T.Text,true,true);
        var caption=Txt(label,13,T.Muted);caption.Width=graphics&&!L.Chinese?48:graphics?36:61;
        var value=new Viewbox{Stretch=Stretch.Uniform,StretchDirection=StretchDirection.DownOnly,HorizontalAlignment=HorizontalAlignment.Left,
            Child=Row(caption,number,Gap(4),Txt(unit,14,T.Muted))};
        var chart=Chart(key,tint,32,false,unit);
        var missing=Dynamic(()=>graphics?(gpuStatus==""?L.Get("DriverNoData"):""):(powerRow?L.Get(power.source):!admin?L.Get("AdminRequired"):L.Get("Waiting")),12,T.Muted);
        missing.HorizontalAlignment=HorizontalAlignment.Right;
        var plot=new Grid();plot.Children.Add(chart);plot.Children.Add(missing);
        Bind(()=>{
            bool valid=!double.IsNaN(V(key));
            chart.Visibility=valid?Visibility.Visible:Visibility.Hidden;
            missing.Visibility=valid?Visibility.Hidden:Visibility.Visible;
        });
        var row=Pair(value,plot,1,8);
        row.ColumnDefinitions[0].Width=new GridLength(graphics?(L.Chinese?116:128):141);
        row.Height=35;
        if(!graphics){
            var btn=Btn("CPU "+label,()=>{
                if(powerRow){powerGraph=0;ShowPage(3);}
                else{probe=layout.probes.FirstOrDefault();ShowPage(2);}
            },false,row);
            btn.Background=Brushes.Transparent;btn.HorizontalContentAlignment=HorizontalAlignment.Stretch;
            btn.Padding=new Thickness(0);btn.Margin=new Thickness(-1.5);btn.ToolTip=powerRow?L.Get("ViewCpuPower"):L.Get("ViewCpuTemperature");
            return btn;
        }
        return row;
    }
    Border ChipCard(bool graphics){
        var tint=graphics?T.Purple:T.Accent;
        var icon=new System.Windows.Shapes.Path{
            Stroke=tint,StrokeThickness=1.35,StrokeLineJoin=PenLineJoin.Round,Width=19,Height=19,
            Data=Geometry.Parse(graphics?
                "M1,4 H17 V14 H1 Z M4,14 V16 H11 V14 M11,9 A3,3 0 1 1 5,9 A3,3 0 1 1 11,9 M13,7 H15 M13,10 H15 M1,2 V16":
                "M3,3 H15 V15 H3 Z M6,6 H12 V12 H6 Z M6,0 V3 M9,0 V3 M12,0 V3 M6,15 V18 M9,15 V18 M12,15 V18 M0,6 H3 M0,9 H3 M0,12 H3 M15,6 H18 M15,9 H18 M15,12 H18")};
        var head=Row(icon,Gap(8),Txt(graphics?"GPU":"CPU",15,T.Text,true));
        if(graphics){
            head.Children.Add(Gap(10));head.Children.Add(Dynamic(()=>gpuStatus!=""?L.Get(gpuStatus):L.Get(gpu.Models)==L.Get(gpu.Name)?"":L.Get(gpu.Name).Split(' ')[0],12,T.Muted));
        }
        var arrow=DetailArrow(graphics?L.Get("GpuPowerTrend"):L.Get("CpuTemperature"),()=>{
            if(graphics){powerGraph=GpuGraph;ShowPage(3);}
            else{probe=layout.probes.FirstOrDefault();ShowPage(2);}
        });
        var card=Card(Stack(Pair(head,arrow),Gap(0,6),ChipRow(graphics,true,tint),Gap(0,3),ChipRow(graphics,false,tint)),17);
        if(graphics)Bind(()=>{
            string tip=L.Get(gpu.Name)+L.Get("UpdateIntervalPrefix")+gpu.Interval/1000+L.Get("UpdateSeconds")+
                (gtMax?L.Get("IntelTemperatureSource"):L.Get("MissingDataHint"));
            if(card.ToolTip as string!=tip)card.ToolTip=tip;
        });
        return card;
    }
    Border BatteryMetric(){
        var head=Row(Glyph("\uE83F",T.Teal,17),Gap(8),Txt(L.Get("BatteryLevel"),14,T.Muted,true),AdapterBadge());
        var line=Pair(FitLabel(head),DetailArrow(L.Get("BatteryDetails"),()=>{powerGraph=4;ShowPage(3);}));
        var value=Row(Dynamic(()=>Num("pct"),32,T.Text,true,true),Gap(6),Txt("%",16,T.Muted));
        var below=Dynamic(()=>BatteryState()+"   "+Num("watts","0.0"," W")+(double.IsNaN(V("health"))?"":L.Get("HealthSuffix")+Num("health","0","%")),13,T.Muted,false,true);
        var rail=Box(new Grid(),T.Line,6,0);rail.Height=9;
        var fill=Box(new Grid(),T.Teal,6,0);fill.Height=9;
        var scale=new ScaleTransform(0,1);fill.RenderTransform=scale;
        var level=new Grid();level.Children.Add(rail);level.Children.Add(fill);
        double last=-1;
        Bind(()=>{
            double target=Double.IsNaN(V("pct"))?0:Motion.Clamp(V("pct")/100);
            if(last==target)return;
            double from=scale.ScaleX;
            scale.ScaleX=target;
            scale.BeginAnimation(ScaleTransform.ScaleXProperty,last>=0&&CanAnimate&&level.IsVisible&&!double.IsNaN(V("pct"))?Transition(from,target,420):null);
            last=target;
        });
        var lower=Pair(value,level,1.45,6);
        return Card(Stack(line,Gap(0,9),lower,Gap(0,9),FitLabel(below)),17);
    }
    static Viewbox FitLabel(UIElement label){
        return new Viewbox{Child=label,StretchDirection=StretchDirection.DownOnly,HorizontalAlignment=HorizontalAlignment.Left};
    }
    Grid Metrics(){
        return Equal(ChipCard(false),ChipCard(true),BatteryMetric());
    }
    Border FanCard(bool link){
        var list=new StackPanel();
        UIElement controls=link?(UIElement)Link(L.Get("AdjustFans"),()=>ShowPage(1)):Dynamic(()=>active?(remaining<0?L.Get("ActiveContinuous"):L.Get("Timed")):L.Get("NotControlled"),14,T.Muted);
        int pages=(layout.fans.Length+FansPerPage-1)/FansPerPage;
        if(pages>1){
            var prev=Btn(L.Get("PreviousFans"),()=>{fanPage=(fanPage+pages-1)%pages;ShowPage(page);},false,Glyph("\uE76B",T.Accent,13));
            var next=Btn(L.Get("NextFans"),()=>{fanPage=(fanPage+1)%pages;ShowPage(page);},false,Glyph("\uE76C",T.Accent,13));
            prev.Padding=next.Padding=new Thickness(3);prev.MinHeight=next.MinHeight=28;
            controls=Row(prev,Gap(7),Txt((fanPage+1)+" / "+pages,13,T.Muted),Gap(7),next,Gap(8),controls);
        }
        list.Children.Add(Pair(Txt(L.Get("FanSpeed"),18,T.Text,true),controls));
        list.Children.Add(Gap(0,13));
        if(layout.fans.Length==0){
            var f=new Turbine{Width=78,Height=78};
            list.Children.Add(Gap(0,22));
            list.Children.Add(Pair(f,Hint(admin?L.Get("ReadingFans"):L.Get("EnableFanMonitoring")),0.6));
        }
        var visible=VisibleFans();
        bool dense=visible.Length==FansPerPage;
        foreach(int id in visible){
            int i=id;
            var color=i%3==0?T.Accent:i%3==1?T.Teal:T.Purple;
            var fan=new Turbine{Width=dense?45:66,Height=dense?45:66,tint=color};
            motion.Add(fan.Advance);
            Bind(()=>fan.Update(V("s"+(10+i)),layout.MaxRpm(i),watch.ElapsedMilliseconds,CanAnimate));
            var stage=Dynamic(()=>StageLabel(i),13,T.Muted);
            var value=Dynamic(()=>Num("s"+(10+i)),dense?21:24,T.Text,true,true);
            var info=Stack(Row(Txt(L.Get("FanPrefix")+(i+1),L.Chinese?14:13,T.Text,true),Gap(11),stage),Gap(0,dense?0:3),Row(value,Gap(6),Txt("RPM",13,T.Muted)));
            var row=Pair(Row(fan,Gap(16),info),Chart("s"+(10+i),color,dense?36:48,false,"RPM"),1.85,7);
            list.Children.Add(row);
            if(i!=visible.Last())list.Children.Add(dense?new Border{Background=T.Line,Height=1,Margin=new Thickness(0,4,0,4)}:Separator());
        }return Card(list);
    }
    Border Modes(){
        var list=new StackPanel();
        list.Children.Add(Pair(Txt(L.Get("ThermalMode"),18,T.Text,true),Dynamic(()=>writing||profilePending?L.Get("Saving"):admin?Mode():L.Get("AdminRequired"),13,T.Muted)));
        list.Children.Add(Gap(0,15));
        var buttons=new Button[4];
        for(int k=0;k<4;k++){
            int j=k;
            var ic=Glyph(new[]{"\uE9D9","\uE9CA","\uE74F","\uEC4A"}[k],T.Muted,18);
            var label=Txt(profiles[k],14,T.Text,true);
            var b=buttons[k]=Btn(profiles[k],()=>ChangeMode(j),false,Row(ic,Gap(9),label));
            b.Padding=new Thickness(4,10,4,10);b.Height=55;b.ToolTip=descriptions[k]+L.Get("ConfirmBiosSave");
            Bind(()=>{
                bool check=Wmi.Modes[j]==profile;
                b.IsEnabled=Ready()&&CanEdit&&(!active||CanSend)&&profile!=""&&!warnRestore;
                b.Background=check?T.Soft:T.Bg;b.BorderBrush=check?T.Accent:Brushes.Transparent;
                ic.Foreground=check?T.Accent:T.Muted;label.Foreground=check?T.Accent:T.Text;
            });
        }
        list.Children.Add(Equal(buttons[0],buttons[1]));list.Children.Add(Gap(0,10));list.Children.Add(Equal(buttons[2],buttons[3]));
        list.Children.Add(Gap(0,14));
        list.Children.Add(Dynamic(()=>!admin?L.Get("EnableProfiles"):active?L.Get("ProfileSwitchHint"):profile==""?L.Get("ReadingProfile"):L.Get("SavedInBios"),13,T.Muted));
        return Card(list);
    }
    void Home(){
        Add(Hero(),13);Add(Metrics());Add(Pair(FanCard(true),Modes(),1.14,16));
    }
    const int FansPerPage=3;
    int fanPage;
    int[] VisibleFans(){return layout.fans.Skip(fanPage*FansPerPage).Take(FansPerPage).ToArray();}
    int[] levels=new int[0];int threshold=70,hysteresis=3,duration=60;bool curve,timed;
    FrameworkElement Choices(string[] labels,Func<int> get,Action<int> select,Func<int,bool> allowed=null){
        var a=new Button[labels.Length];
        for(int i=0;i<a.Length;i++){
            int j=i;var b=a[j]=Btn(labels[j],()=>{select(j);Refresh();});
            b.Padding=new Thickness(5,8,5,8);
            if(labels[j]==L.Get("LevelZero"))b.ToolTip=L.Get("FirmwareLowHint");
            if(labels[j]==L.Get("Rpm")&&allowed!=null&&!allowed(j)){
                ToolTipService.SetShowOnDisabled(b,true);
                b.ToolTip=L.Get("PresetsOnly");
            }
            Bind(()=>{b.Background=get()==j?T.Blue:T.Bg;b.Foreground=get()==j?T.White:T.Text;b.IsEnabled=(allowed==null||allowed(j))&&(page!=1||CanEdit);});
        }return Equal(a);
    }
    Button OptionCheck(string text,Func<bool> selected,Action toggle){
        var mark=Glyph("\uE73E",T.White,11);
        var box=Box(mark,T.Blue,5,2);box.Width=box.Height=18;box.BorderThickness=new Thickness(1);
        var label=Txt(text,14,T.Text,true);
        var button=Btn(text,()=>{toggle();Refresh();},false,Row(box,Gap(8),label));
        button.Padding=new Thickness(8,4,9,4);
        Bind(()=>{
            bool on=selected();
            mark.Visibility=on?Visibility.Visible:Visibility.Hidden;
            box.Background=on?T.Blue:T.Card;box.BorderBrush=on?T.Blue:T.Muted;
            button.Background=on?T.Soft:T.Bg;
            label.Foreground=on?T.Accent:T.Text;
            AutomationProperties.SetHelpText(button,on?L.Get("Checked"):L.Get("Unchecked"));
        });
        return button;
    }
    FrameworkElement AlertNumber(string name,Func<int> read,Action<int> set,int max){
        var input=new TextBox{Text=read().ToString(),FontFamily=T.Font,FontSize=15,FontWeight=FontWeights.SemiBold,
            Background=T.Bg,Foreground=T.Text,BorderThickness=new Thickness(0),Width=max<100?36:48,
            TextAlignment=TextAlignment.Center,MaxLength=max.ToString().Length,VerticalContentAlignment=VerticalAlignment.Center};
        AutomationProperties.SetName(input,name);
        var frame=Box(input,T.Bg,8,2);frame.Height=32;frame.BorderThickness=new Thickness(1);
        frame.ToolTip=name+L.Get("IntegerRange")+max+L.Get("SaveOnBlur");
        int value=0;
        Func<bool> valid=()=>Int32.TryParse(input.Text,NumberStyles.None,CultureInfo.InvariantCulture,out value)&&value>=1&&value<=max;
        Action style=()=>frame.BorderBrush=!valid()?T.Orange:input.IsKeyboardFocused?T.Accent:T.Line;
        Action commit=()=>{
            if(valid()&&read()!=value){set(value);heat.Reset();}
            input.Text=read().ToString();style();
        };
        input.TextChanged+=delegate{style();};
        input.GotKeyboardFocus+=delegate{input.SelectAll();style();};
        input.LostKeyboardFocus+=delegate{commit();};
        input.KeyDown+=(o,e)=>{
            if(e.Key==System.Windows.Input.Key.Enter){commit();input.SelectAll();e.Handled=true;}
            if(e.Key==System.Windows.Input.Key.Escape){input.Text=read().ToString();input.SelectAll();e.Handled=true;}
        };
        Bind(()=>{input.IsEnabled=heat.enabled;frame.Opacity=heat.enabled?1:.65;});style();return frame;
    }
    FrameworkElement HeatOptions(){
        var toggle=OptionCheck(L.Get("HeatAlert"),()=>heat.enabled,()=>{heat.enabled=!heat.enabled;heat.Reset();});
        toggle.ToolTip=L.Get("HeatAlertHint");
        var temp=AlertNumber(L.Get("TemperatureThreshold"),()=>heat.threshold,v=>heat.threshold=v,126);
        var delay=AlertNumber(L.Get("AlertDuration"),()=>heat.seconds,v=>heat.seconds=v,3600);
        return Row(toggle,Gap(12),Txt(L.Get("PeakAbove"),13,T.Muted),Gap(7),temp,Gap(6),Txt("°C",13,T.Muted),
            Gap(14),Txt(L.Get("DurationPrefix"),13,T.Muted),Gap(7),delay,Gap(6),Txt(L.Get("SecondsShort"),13,T.Muted));
    }
    void Fans(){
        if(!curve)Add(Pair(FanCard(false),Modes(),1.14,16),13);
        var diagnostic=Link(L.Get("CopyReport"),CopyDiagnostics,"\uE8C8");
        diagnostic.ToolTip=L.Get("CopyReportHint");
        var view=Link(L.Get("Diagnostics"),()=>ViewDiagnostics(ReportText(),false));
        var top=Pair(Row(Txt(L.Get("FanSettings"),18,T.Text,true),Gap(12),view,Gap(4),diagnostic),Choices(new[]{L.Get("Manual"),L.Get("FanCurve")},
            ()=>curve?1:0,i=>{curve=i==1;ShowPage(1);}),1.4);
        var stages=new StackPanel();
        int first=fanPage*FansPerPage,end=Math.Min(layout.fans.Length,first+FansPerPage);
        if(curve)stages.Children.Add(CurveEditor());
        else if(layout.fans.Length==0)stages.Children.Add(Hint(admin?L.Get("DetectingLevels"):L.Get("FanLevelsRequireAdmin")));
        else for(int i=first;i<end;i++){
            stages.Children.Add(RpmLine(i,layout.fans[i]));
            if(i<end-1)stages.Children.Add(Gap(0,end-first==3?7:12));
        }
        var desc=Dynamic(()=>{
            if(pendingPlan!=null)return L.Get("ApplyingChanges");
            if(curve)return L.Get("CurveHint");
            return TargetHint();
        },13,T.Muted);
        desc.TextWrapping=TextWrapping.Wrap;
        var settings=curve?Stack(Separator(),CurveProfiles()):new StackPanel();
        int[] secs={30,60,300,600,1800,3600};
        var times=Choices(new[]{L.Get("ThirtySeconds"),L.Get("OneMinute"),L.Get("FiveMinutes"),L.Get("TenMinutes"),L.Get("ThirtyMinutes"),L.Get("OneHour")},()=>Array.IndexOf(secs,duration),i=>duration=secs[i]);
        var clock=OptionCheck(L.Get("Timer"),()=>timed,()=>timed=!timed);
        var timerTip=Dynamic(()=>timed?L.Get("RestoreOnTimeout"):L.Get("Continuous"),13,T.Muted);
        times.Margin=new Thickness(0,7,0,0);
        Bind(()=>{
            clock.IsEnabled=CanEdit;
            times.Visibility=timed?Visibility.Visible:Visibility.Collapsed;
        });
        var start=Btn(L.Get("Start"),()=>{
            if(!curve&&!TargetsValid())return;
            var next=Selection();
            if(active)QueueChange(next,-1);else StartSession(next);
        },true);
        var auto=Btn(L.Get("BiosAuto"),Restore);
        var boost=Btn(Wmi.IsPro?L.Get("MaxLevelThirtySeconds"):L.Get("FullSpeedThirtySeconds"),()=>StartSession(new Plan(layout){seconds=30},true));
        Bind(()=>{
            boost.IsEnabled=Ready()&&complete&&layout.CanPlan&&!active&&CanEdit&&!warnRestore;
            boost.Visibility=active?Visibility.Collapsed:Visibility.Visible;
            start.IsEnabled=(active?CanSend:boost.IsEnabled)&&(curve||TargetsValid());
            string label=active?(pendingPlan==null?L.Get("Apply"):L.Get("Applying")):L.Get("Start");
            if((string)start.Content!=label){start.Content=label;AutomationProperties.SetName(start,label);}
            auto.IsEnabled=(active||Ready())&&!writing&&!stopping;
        });
        Add(Card(Stack(top,Separator(),stages,Gap(0,9),desc,settings,Gap(0,curve||end-first==3?9:14),
            Pair(FitLabel(Row(clock,Gap(12),timerTip)),HeatOptions()),times,Separator(),
            Pair(Hint(L.Get("TrayHint")),Row(auto,Gap(9),boost,Gap(9),start)))),curve?13:16);
    }
    Grid Data(string name,Func<string> value,Brush color=null){
        var row=Pair(Txt(name,14,T.Muted),Dynamic(value,15,color??T.Text,true,page==3));row.MinHeight=36;return row;
    }
    int probe;
    void Temps(){
        var chart=Chart("s"+probe,T.Accent,158,true,"°C");
        Add(Card(Stack(Pair(Txt(probe==0?L.Get("CpuTemperature"):L.Get("SensorPrefix")+probe,18,T.Text,true),Dynamic(()=>L.Get("CurrentValue")+Num("s"+probe,"0"," °C")+L.Get("PeakSensor")+Num("peak","0"," °C"),15,T.Accent,true,true)),Gap(0,15),chart)),13);
        if(layout.probes.Length==0){Add(Hint(admin?L.Get("ReadingTemperatures"):L.Get("EnableTemperatureMonitoring")));return;}
        var sensors=new StackPanel();
        sensors.Children.Add(Pair(Txt(L.Get("TemperatureSensors"),18,T.Text,true),Txt(L.Get("SelectSensor"),13,T.Muted)));sensors.Children.Add(Gap(0,15));
        for(int i=0;i<layout.probes.Length;i+=2){
            Button[] pair=new Button[Math.Min(2,layout.probes.Length-i)];
            for(int j=0;j<pair.Length;j++){
                int k=layout.probes[i+j];string key="s"+k;string label=k==0?"CPU":L.Get("SensorPrefix")+k;
                var b=pair[j]=Btn(label,()=>{probe=k;ShowPage(2);},false,
                    Pair(Row(Txt(label,14,T.Text,true),Gap(13),Dynamic(()=>Num(key,"0"," °C"),16,T.Accent,true,true)),Chart(key,T.Accent,33),1.6));
                b.HorizontalContentAlignment=HorizontalAlignment.Stretch;b.Background=k==probe?T.Soft:T.Bg;b.BorderBrush=k==probe?T.Accent:Brushes.Transparent;
            }
            sensors.Children.Add(Equal(pair));sensors.Children.Add(Gap(0,9));
        }
        sensors.Children.Add(Hint(L.Get("SensorHint")));
        Add(Card(sensors));
    }
    int powerGraph;
    void Energy(){
        var keys=new[]{"pkg","pp0","pp1","dram","watts","gpuW"};var labels=new[]{L.Get("CpuPackage"),L.Get("Cores"),L.Get("Uncore"),L.Get("Memory"),L.Get("Battery"),"GPU"};
        var k=keys[powerGraph];
        Add(Card(Stack(Pair(Txt(L.Get("PowerTrend"),18,T.Text,true),Dynamic(()=>labels[powerGraph]+"    "+(powerGraph==GpuGraph&&gpuStatus!=""?L.Get(gpuStatus):Num(k,"0.00"," W")),18,T.Purple,true,true)),
            Gap(0,15),Chart(k,T.Purple,139,true,"W"),Gap(0,14),Choices(labels,()=>powerGraph,j=>{powerGraph=j;ShowPage(3);}))),13);
        var health=Pair(Txt(L.Get("BatteryHealth"),15,T.Text,true),Dynamic(()=>Num("health","0.0"," %"),22,T.Teal,true));
        health.ToolTip=L.Get("BatteryHealthHint");
        Add(Equal(Card(Stack(Txt(L.Get("PowerDetails"),18,T.Text,true),Gap(0,10),
            Data(L.Get("CpuPackage"),()=>Num("pkg","0.00"," W"),T.Purple),Data(L.Get("CoresPp0"),()=>Num("pp0","0.00"," W")),
            Data(L.Get("UncorePp1"),()=>Num("pp1","0.00"," W")),Data(L.Get("Dram"),()=>Num("dram","0.00"," W")),Separator(),
            AdapterRow(),Data(L.Get("BatteryFlow"),()=>Num("watts","+0.00;-0.00;0.00"," W"),T.Teal),Gap(0,6),
            Dynamic(()=>L.Get("CpuPowerSource")+L.Get(power.source),13,T.Muted),Gap(0,4),Hint(L.Get("PowerHint")))),
            Card(Stack(Pair(Txt(L.Get("Battery"),18,T.Text,true),Dynamic(BatteryState,14,T.Teal)),Gap(0,12),
            Data(L.Get("Remaining"),()=>Num("rem","0.00"," Wh")+"   ·   "+Num("pct","0.0"," %")),
            Data(L.Get("Voltage"),()=>Num("volts","0.00"," V")),Data(L.Get("Cycles"),()=>Num("cycles","0",L.Get("CyclesSuffix"))),Separator(),
            health,Gap(0,5),Data(L.Get("FullCharge"),()=>Num("cap","0.00"," Wh")),Data(L.Get("DesignCapacity"),()=>Num("design","0.00"," Wh"))))));
    }
    void Support(){
        Add(Hero(),13);
        var dell=Btn(L.Get("OpenDellSupport"),()=>{
            string link="https://www.dell.com/support/home/zh-cn";
            if(System.Text.RegularExpressions.Regex.IsMatch(Wmi.Tag,"^[A-Z0-9]{7}$"))link+="/product-support/servicetag/"+Wmi.Tag+"/overview";
            Process.Start(new ProcessStartInfo(link){UseShellExecute=true});
        },true);
        dell.ToolTip=L.Get("DellSupportHint");
        var update=Btn(L.Get("Edit"),EditCoverage);
        dell.Background=T.Bg;dell.Foreground=T.Text;
        var sync=Btn(L.Get("SyncWithDell"),Sync,true);sync.ToolTip=L.Get("SyncHint");
        Bind(()=>{sync.IsEnabled=!syncing&&!active&&!writing;sync.Content=syncing?L.Get("Syncing"):L.Get("SyncWithDell");update.IsEnabled=!syncing;});
        Add(Card(Stack(Pair(Txt(L.Get("WarrantyAndService"),18,T.Text,true),Row(update,Gap(10),dell,Gap(10),sync)),Gap(0,10),
            Data(L.Get("Device"),()=>onlineName==""?L.Get("LocalBios"):onlineName+"    ·    Dell Support    "+synced),Data(L.Get("ServicePlan"),()=>service==""?L.Get("NoRecord"):L.CoverageLabel(service)),Data(L.Get("Coverage"),()=>service==""?"—":since==""?L.Get("Until")+until:since+L.Get("DateRangeSeparator")+until),
            Data(L.Get("Source"),()=>service==""?"—":L.CoverageLabel(source)+"   ·   "+checkedOn),Separator(),
            Hint(L.Get("SyncPrivacy")))));
        string shape;
        using(var r=new StreamReader(System.Reflection.Assembly.GetExecutingAssembly().GetManifestResourceStream(logo)))shape=r.ReadToEnd();
        var seal=new System.Windows.Shapes.Path{Data=Geometry.Parse(shape),Fill=T.Accent,Stretch=Stretch.Uniform,Width=42,Height=42};
        var identity=Row(seal,Gap(14),Stack(Txt(L.Get("About"),18,T.Text,true),Gap(0,2),Txt(L.Get("AppSummary"),13,T.Muted)));
        const string github="https://github.com/liuyishengalan";
        var author=Link("github.com/liuyishengalan",()=>Process.Start(new ProcessStartInfo(github){UseShellExecute=true}),"\uE8A7");
        author.ToolTip=github;
        AutomationProperties.SetName(author,L.Get("DeveloperLink"));
        string version=System.Reflection.Assembly.GetExecutingAssembly().GetName().Version.ToString(3);
        var credits=Stack(Txt(L.Get("Version")+version,15,T.Text,true),Gap(0,2),Txt("© 2026 Yisheng Liu",13,T.Muted));
        var project=Row(Txt(L.Get("Project"),14,T.Muted),Gap(10),Txt(L.Get("ComingSoon"),14,T.Muted,true));
        Add(Card(Stack(Pair(identity,credits),Separator(),
            Pair(Row(Txt(L.Get("Developer"),14,T.Muted),Gap(9),author),project),Gap(0,5),
            Hint(L.Get("Disclaimer")))));
    }
    void EditCoverage(){
        var dialog=new Window{Title=L.Get("EditWarranty"),Owner=this,WindowStartupLocation=WindowStartupLocation.CenterOwner,
            Width=425,SizeToContent=SizeToContent.Height,ResizeMode=ResizeMode.NoResize,Background=T.Bg,FontFamily=T.Font};
        Func<string,string,TextBox> entry=(label,v)=>{
            var box=new TextBox{Text=v,MaxLength=48,FontSize=15,Padding=new Thickness(9),Background=T.Card,Foreground=T.Text,BorderBrush=T.Line};
            AutomationProperties.SetName(box,label);return box;};
        var plan=entry(L.Get("ServicePlan"),service);var start=entry(L.Get("StartDate"),since);var end=entry(L.Get("EndDate"),until);var err=Hint("");err.Foreground=T.Orange;
        var save=Btn(L.Get("Save"),()=>{
            DateTime a,b;
            if(Wmi.Tag==""||plan.Text.Trim()==""||!DateTime.TryParseExact(start.Text.Trim(),"yyyy-MM-dd",CultureInfo.InvariantCulture,DateTimeStyles.None,out a)
            ||!DateTime.TryParseExact(end.Text.Trim(),"yyyy-MM-dd",CultureInfo.InvariantCulture,DateTimeStyles.None,out b)||b<a){
                err.Text=L.Get("InvalidWarranty");return;}
            Directory.CreateDirectory(Path.GetDirectoryName(file));
            File.WriteAllLines(file,new[]{CoverageKey(),plan.Text.Trim(),start.Text.Trim(),end.Text.Trim(),"ManuallyVerified",DateTime.Today.ToString("yyyy-MM-dd")});
            LoadCoverage();dialog.Close();ShowPage(4);
        },true);
        var cancel=Btn(L.Get("Cancel"),()=>dialog.Close());cancel.IsCancel=true;
        var p=Stack(Txt(L.Get("EditWarranty"),18,T.Text,true),Gap(0,24),Txt(L.Get("ServicePlan")),Gap(0,5),plan,Gap(0,14),Txt(L.Get("StartDateFormat")),Gap(0,5),start,Gap(0,14),Txt(L.Get("EndDateFormat")),Gap(0,5),end,Gap(0,8),err,Gap(0,12),Equal(cancel,save));
        p.Margin=new Thickness(24);new WindowFrame(dialog,p,T.Card,T.Line,T.Muted,T.Soft,T.Accent,35,19);dialog.ShowDialog();
    }
}
}
