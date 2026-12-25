using System;
using System.Linq;
using System.Globalization;
#if !QT_BRIDGE
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Input;
using System.Windows.Automation;
using T=DellControl.Theme;

#endif
namespace DellControl {
// RPM nodes are linear. A stage node holds the indicated nominal speed until
// the next temperature, and is never converted to an experimental RPM write.
sealed class FanCurve {
    public const int Count=7;
    public bool continuous;
    public int[] temp={25,40,50,60,70,78,85};
    public int[] rpm=new int[Count];
    public FanCurve Copy(){
        return new FanCurve{continuous=continuous,temp=(int[])temp.Clone(),rpm=(int[])rpm.Clone()};
    }
    public static int Nearest(Layout l,int id,int v){
        int best=l.Low(id);
        for(int s=best+1;s<=l.Top(id);s++)
            if(l.Allowed(id,s)&&Math.Abs(v-l.tables[id][s])<=Math.Abs(v-l.tables[id][best]))best=s;
        return best;
    }
    public static FanCurve Preset(Layout l,int id,bool smooth){
        var c=new FanCurve{continuous=smooth&&l.RpmEligible(id)};
        if(!l.CanPlan)return c;
        int max=l.MaxRpm(id),min=l.MinTarget(id);
        int[] percent={30,36,46,62,83,95,100},stagePercent={0,0,20,45,100,100,100};
        for(int i=0;i<Count;i++){
            if(c.continuous)c.rpm[i]=Math.Min(max,Math.Max(Layout.MinimumRpm,(int)Math.Round(max*percent[i]/1000.0)*10));
            else c.rpm[i]=l.tables[id][Nearest(l,id,min+(max-min)*stagePercent[i]/100)];
        }
        c.rpm[Count-1]=max;
        return c;
    }
    // Keep independent edit buffers for both kinds, outside the immutable snapshots.
    FanCurve alternate;
    public FanCurve Switch(Layout layout,int id){
        if(!continuous&&!layout.RpmEligible(id))return this;
        var next=alternate??Preset(layout,id,!continuous);
        next.alternate=this;
        return next;
    }
    public FanCurve Reset(Layout layout,int id){
        var next=Preset(layout,id,continuous);
        next.alternate=alternate;
        if(alternate!=null)alternate.alternate=next;
        return next;
    }
    public bool Valid(Layout l,int id){
        if(temp.Length!=Count||rpm.Length!=Count||!l.CanPlan||continuous&&!l.RpmEligible(id))return false;
        if(rpm[Count-1]!=l.MaxRpm(id))return false;
        for(int i=0;i<Count;i++){
            if(temp[i]<20||temp[i]>90||(i>0&&(temp[i]-temp[i-1]<3||rpm[i]<rpm[i-1])))return false;
            if(continuous?!l.InRange(id,rpm[i]):rpm[i]<1||rpm[i]>30000||l.tables[id][Nearest(l,id,rpm[i])]!=rpm[i])return false;
        }
        return true;
    }
    public int At(int t){
        if(t<=temp[0])return rpm[0];
        for(int i=1;i<Count;i++){
            if(t>=temp[i])continue;
            if(!continuous)return rpm[i-1];
            return rpm[i-1]+(int)Math.Round((double)(rpm[i]-rpm[i-1])*(t-temp[i-1])/(temp[i]-temp[i-1]));
        }
        return rpm[Count-1];
    }
    public void Move(Layout l,int id,int i,int t,int v){
        temp[i]=Math.Max(i==0?20:temp[i-1]+3,Math.Min(i==Count-1?90:temp[i+1]-3,t));
        if(i==Count-1)return;
        int lo=i>0?rpm[i-1]:continuous?Layout.MinimumRpm:l.MinTarget(id);
        v=Math.Max(lo,Math.Min(rpm[i+1],v));
        rpm[i]=continuous?v:l.tables[id][Nearest(l,id,v)];
    }
    public override string ToString(){
        return (continuous?"r":"s")+String.Join(",",temp.Select((t,i)=>t+":"+rpm[i]));
    }
    public static FanCurve Decode(string text){
        if(text.Length<2||text[0]!='r'&&text[0]!='s')throw new FormatException();
        var values=text.Substring(1).Split(',');
        if(values.Length!=Count)throw new FormatException();
        var c=new FanCurve{continuous=text[0]=='r'};
        for(int i=0;i<Count;i++){
            var pair=values[i].Split(':');if(pair.Length!=2)throw new FormatException();
            c.temp[i]=Int32.Parse(pair[0],NumberStyles.None,CultureInfo.InvariantCulture);
            c.rpm[i]=Int32.Parse(pair[1],NumberStyles.None,CultureInfo.InvariantCulture);
        }
        return c;
    }
}

#if !QT_BRIDGE
// A live tachometer marker is independent of the editable request line.
sealed class CurvePlot:FrameworkElement {
    readonly Layout layout;
    readonly int id;
    readonly FanCurve map;
    readonly int maximum;
    int selected=3;
    readonly Action selection;
    double peak=Double.NaN,actual=Double.NaN;
    double oldT,oldV,targetT=Double.NaN,targetV=Double.NaN;
    long moved;
    public CurvePlot(Layout layout,int id,FanCurve map,Action selection){
        this.layout=layout;this.id=id;this.map=map;this.selection=selection;
        maximum=layout.MaxRpm(id);
        Height=224;Focusable=true;Cursor=Cursors.Hand;
        AutomationProperties.SetName(this,L.Get("FanPrefix")+(id+1)+L.Get("CurveNameSuffix"));
        AutomationProperties.SetHelpText(this,L.Get("CurveEditorHint"));
    }
    public int Selected{get{return selected;}}
    public void Select(int i){selected=Math.Max(0,Math.Min(i,FanCurve.Count-1));InvalidateVisual();selection();}
    public void Read(double t,double rpm,long now){
        if(t.Equals(targetT)&&rpm.Equals(targetV))return;
        oldT=Double.IsNaN(peak)?t:peak;oldV=Double.IsNaN(actual)?rpm:actual;
        targetT=t;targetV=rpm;moved=now;
        if(Double.IsNaN(t)||Double.IsNaN(rpm)||Double.IsNaN(peak)||Double.IsNaN(actual))Advance(now,false);
    }
    public bool Advance(long now,bool animate){
        double u=animate?Math.Min(1,Math.Max(0,(now-moved)/380.0)):1;
        double f=1-Math.Pow(1-u,3);
        double t=u>=1?targetT:oldT+(targetT-oldT)*f,v=u>=1?targetV:oldV+(targetV-oldV)*f;
        if(!peak.Equals(t)||!actual.Equals(v)){peak=t;actual=v;InvalidateVisual();}
        return u<1&&!Double.IsNaN(t);
    }
    const double left=47,top=15;
    double W{get{return Math.Max(1,ActualWidth-left-18);}}
    double H{get{return Math.Max(1,ActualHeight-top-30);}}
    static double Clamp01(double d){return Math.Max(0,Math.Min(1,d));}
    double X(double t){return left+Clamp01((t-20)/70)*W;}
    double Y(double v){return top+(1-Clamp01(v/maximum))*H;}
    public Point Node(int i){return new Point(X(map.temp[i]),Y(map.rpm[i]));}
    void Label(DrawingContext dc,string text,double x,double y,Brush color,bool right=false){
        var ft=new FormattedText(text,CultureInfo.InvariantCulture,FlowDirection.LeftToRight,
            new Typeface(T.Font,FontStyles.Normal,FontWeights.Normal,FontStretches.Normal),12,color,VisualTreeHelper.GetDpi(this).PixelsPerDip);
        dc.DrawText(ft,new Point(x-ft.Width*(right?1:.5),y-ft.Height/2));
    }
    protected override void OnRender(DrawingContext dc){
        dc.DrawRectangle(Brushes.Transparent,null,new Rect(RenderSize));
        if(ActualWidth<95)return;
        var grid=new Pen(T.Line,1);
        var gold=T.hc?T.Accent:T.B(T.dark?"FFC849":"E38A08");
        for(int k=0;k<=4;k++){
            double r=maximum*k/4.0,y=Y(r);
            dc.DrawLine(grid,new Point(left,y),new Point(left+W,y));
            Label(dc,Math.Round(r).ToString(),left-10,y,T.Muted,true);
        }
        for(int t=20;t<=90;t+=10){
            double x=X(t);
            dc.DrawLine(grid,new Point(x,top),new Point(x,top+H));
            Label(dc,t+(t==90?"°C":""),x,top+H+16,T.Muted);
        }
        var line=new StreamGeometry();
        using(var ctx=line.Open()){
            ctx.BeginFigure(new Point(left,Y(map.rpm[0])),true,false);
            for(int i=0;i<FanCurve.Count;i++){
                if(i>0&&!map.continuous)ctx.LineTo(new Point(X(map.temp[i]),Y(map.rpm[i-1])),true,false);
                ctx.LineTo(Node(i),true,false);
            }
            ctx.LineTo(new Point(X(90),top),true,false);
            ctx.LineTo(new Point(X(90),Y(0)),false,false);
            ctx.LineTo(new Point(left,Y(0)),false,false);
        }
        line.Freeze();
        var ink=T.Accent.Color;
        var fill=new LinearGradientBrush(Color.FromArgb(43,ink.R,ink.G,ink.B),Color.FromArgb(4,ink.R,ink.G,ink.B),90);
        dc.DrawGeometry(fill,new Pen(T.Accent,2.6){LineJoin=PenLineJoin.Round},line);
        var dash=new Pen(gold,1.3){DashStyle=DashStyles.Dash};
        bool live=!Double.IsNaN(peak)&&!Double.IsNaN(actual);
        if(live){
            dc.DrawLine(dash,new Point(X(peak),top),new Point(X(peak),top+H));
            dc.DrawLine(dash,new Point(left,Y(actual)),new Point(X(peak),Y(actual)));
        }
        for(int i=0;i<FanCurve.Count;i++){
            var pt=Node(i);
            if(i==selected){
                dc.PushOpacity(.20);dc.DrawEllipse(T.Accent,null,pt,13,13);dc.Pop();
                dc.DrawEllipse(T.Accent,new Pen(T.Card,2),pt,8,8);
            }else dc.DrawEllipse(T.Card,new Pen(T.Accent,2.6),pt,5.8,5.8);
        }
        if(live)dc.DrawEllipse(gold,new Pen(T.Card,2),new Point(X(peak),Y(actual)),6.4,6.4);
    }
    int Hit(Point p){
        int n=0;double distance=Double.MaxValue;
        for(int i=0;i<FanCurve.Count;i++){
            double d=(p-Node(i)).Length;
            if(d<distance){distance=d;n=i;}
        }
        return distance<21?n:-1;
    }
    void Move(Point p){
        int t=(int)Math.Round(20+(p.X-left)/W*70);
        int v=(int)Math.Round(Clamp01(1-(p.Y-top)/H)*maximum/10)*10;
        map.Move(layout,id,selected,t,v);Select(selected);
    }
#if CHECK
    internal Point? testPoint;
#endif
    Point Position(MouseEventArgs e){
#if CHECK
        if(testPoint.HasValue)return testPoint.Value;
#endif
        return e.GetPosition(this);
    }
    protected override void OnMouseLeftButtonDown(MouseButtonEventArgs e){
        int i=Hit(Position(e));if(i<0)return;
        Focus();Select(i);CaptureMouse();e.Handled=true;
    }
    protected override void OnMouseMove(MouseEventArgs e){
        if(IsMouseCaptured){Move(Position(e));e.Handled=true;}
        else Cursor=Hit(Position(e))>=0?Cursors.Hand:Cursors.Arrow;
    }
    protected override void OnMouseLeftButtonUp(MouseButtonEventArgs e){
        if(IsMouseCaptured){ReleaseMouseCapture();e.Handled=true;}
    }
    protected override void OnKeyDown(KeyEventArgs e){
        int i=selected,t=map.temp[i],v=map.rpm[i];
        if(e.Key==Key.Left)t--;
        else if(e.Key==Key.Right)t++;
        else if(e.Key==Key.Up||e.Key==Key.Down){
            int sign=e.Key==Key.Up?1:-1;
            if(map.continuous)v+=sign*10;
            else{
                int s=FanCurve.Nearest(layout,id,v)+sign;
                if(s>=1&&layout.Allowed(id,s))v=layout.tables[id][s];
            }
        }else return;
        map.Move(layout,id,i,t,v);Select(i);e.Handled=true;
    }
}

partial class PanelWindow {
    FrameworkElement CurveProfiles(){
        var buttons=new Button[profiles.Length];
        for(int i=0;i<buttons.Length;i++){
            int k=i;var b=buttons[i]=Btn(profiles[i],()=>ChangeMode(k));
            b.Padding=new Thickness(5);b.ToolTip=descriptions[i]+L.Get("ConfirmBiosSave");
            Bind(()=>{
                bool on=profile==Wmi.Modes[k];
                b.Background=on?T.Soft:T.Bg;b.Foreground=on?T.Accent:T.Text;
                b.BorderBrush=on?T.Accent:Brushes.Transparent;
                b.IsEnabled=Ready()&&CanEdit&&(!active||CanSend)&&profile!=""&&!warnRestore;
            });
        }
        var label=Txt(L.Get("ThermalMode"),14,T.Muted,true);label.Width=106;
        var panel=new DockPanel();DockPanel.SetDock(label,Dock.Left);panel.Children.Add(label);panel.Children.Add(Equal(buttons));
        return panel;
    }
    FrameworkElement CurveEditor(){
        if(!layout.CanPlan||maps.Length==0)return Hint(L.Get("CurveUnavailable"));
        int[] ids=layout.fans;
        int start=fanPage*FansPerPage,end=Math.Min(ids.Length,start+FansPerPage);
        if(curveIndex<start||curveIndex>=end)curveIndex=start;
        int index=curveIndex,id=ids[index];
        var map=maps[index];
        var fans=new StackPanel{Width=180,Margin=new Thickness(0,0,24,0)};
        var name=Txt(L.Get("SelectFan"),14,T.Muted,true);
        if(ids.Length>FansPerPage){
            int count=(ids.Length+FansPerPage-1)/FansPerPage;
            var prev=Btn(L.Get("PreviousFans"),()=>{fanPage=(fanPage+count-1)%count;ShowPage(1);},false,Glyph("\uE76B",T.Accent,12));
            var next=Btn(L.Get("NextFans"),()=>{fanPage=(fanPage+1)%count;ShowPage(1);},false,Glyph("\uE76C",T.Accent,12));
            prev.MinHeight=next.MinHeight=25;prev.Padding=next.Padding=new Thickness(2);
            fans.Children.Add(Pair(name,Row(prev,Gap(4),next)));
        }else fans.Children.Add(name);
        for(int i=start;i<end;i++){
            int k=i,f=ids[k];bool current=k==index;
            var fan=new Turbine{Width=36,Height=36,tint=current?T.Accent:T.Muted};
            motion.Add(fan.Advance);Bind(()=>fan.Update(V("s"+(10+f)),layout.MaxRpm(f),watch.ElapsedMilliseconds,CanAnimate));
            var info=Stack(Txt(L.Get("FanPrefix")+(f+1),14,current?T.Accent:T.Text,true),Gap(0,2),Dynamic(()=>Num("s"+(10+f),"0"," RPM"),13,T.Muted));
            var item=Btn(L.Get("EditFanPrefix")+(f+1)+L.Get("EditCurveSuffix"),()=>{curveIndex=k;ShowPage(1);},false,Row(fan,Gap(13),info));
            item.Height=56;item.HorizontalContentAlignment=HorizontalAlignment.Left;
            item.Padding=new Thickness(13,2,2,2);item.Background=current?T.Soft:T.Bg;
            item.BorderBrush=current?T.Accent:Brushes.Transparent;
            fans.Children.Add(Gap(0,9));fans.Children.Add(item);
        }
        var reset=Link(L.Get("ResetFan"),()=>{maps[index]=map.Reset(layout,id);ShowPage(1); },"\uE777");
        Bind(()=>reset.IsEnabled=CanEdit);fans.Children.Add(Gap(0,9));fans.Children.Add(reset);
        var readout=Txt("",13,T.Accent,true);
        CurvePlot plot=null;
        Action update=()=>{
            int n=plot.Selected;
            readout.Text=L.Get("PointPrefix")+(n+1)+"     "+map.temp[n]+" °C   /   "+map.rpm[n]+" RPM";
        };
        plot=new CurvePlot(layout,id,map,update);update();
        motion.Add(plot.Advance);
        Bind(()=>{plot.Read(V("peak"),V("s"+(10+id)),watch.ElapsedMilliseconds);plot.IsEnabled=CanEdit;});
        var before=Btn(L.Get("PreviousPoint"),()=>{plot.Select(plot.Selected-1);plot.Focus();},false,Glyph("\uE76B",T.Accent,12));
        var after=Btn(L.Get("NextPoint"),()=>{plot.Select(plot.Selected+1);plot.Focus();},false,Glyph("\uE76C",T.Accent,12));
        before.MinHeight=after.MinHeight=28;before.Padding=after.Padding=new Thickness(2);
        var gold=T.Gold;
        var head=Pair(Row(Txt("RPM",14,T.Muted,true),Gap(15),Txt("●",14,gold),Gap(5),
            Dynamic(()=>L.Get("ActualPrefix")+Num("s"+(10+id),"0"," RPM"),14,T.Text,true)),
            Row(Dynamic(()=>L.Get("PeakPrefix")+Num("peak","0"," °C"),13,T.Muted),Gap(16),
                Dynamic(()=>Double.IsNaN(V("peak"))?L.Get("NoCurve"):L.Get("CurvePrefix")+map.At((int)V("peak"))+" RPM",14,T.Accent,true)));
        var kind=Choices(new[]{L.Get("Levels"),L.Get("Rpm")},()=>map.continuous?1:0,k=>{
            if((k==1)==map.continuous)return;
            maps[index]=map.Switch(layout,id);ShowPage(1);
        },k=>k==0||layout.RpmEligible(id));
        kind.Width=194;
        var bottom=Pair(Row(before,Gap(4),after,Gap(10),readout),kind);
        var right=Stack(head,Gap(0,4),plot,Gap(0,4),bottom);
        var editor=new DockPanel();DockPanel.SetDock(fans,Dock.Left);editor.Children.Add(fans);editor.Children.Add(right);
        return editor;
    }
}
#endif
}
