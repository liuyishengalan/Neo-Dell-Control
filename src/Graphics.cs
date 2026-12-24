using System;
using System.Collections.Generic;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Reflection;
using System.Globalization;
using Microsoft.Win32;

namespace DellControl {
static class Theme {
#if CHECK
    public static bool dark=Array.IndexOf(Environment.GetCommandLineArgs(),"--dark")>=0;
#else
    public static bool dark=SystemDark();
#endif
    public static bool SystemDark(){
        try{return Convert.ToInt32(Registry.GetValue(@"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize","AppsUseLightTheme",1))==0;}
        catch{return dark;}
    }
    public static bool hc=SystemParameters.HighContrast;
    public static SolidColorBrush B(string s){var b=new SolidColorBrush((Color)ColorConverter.ConvertFromString("#"+s));b.Freeze();return b;}
    // Keep the same brush references so focused inputs, dialogs and captured sliders stay live.
    static readonly List<Action> palette=new List<Action>();
    static SolidColorBrush C(string l,string d,SolidColorBrush contrast){
        var brush=new SolidColorBrush();
        Color day=B(l).Color,night=B(d).Color;
        Action update=()=>brush.Color=hc?contrast.Color:dark?night:day;
        update();palette.Add(update);return brush;
    }
    public static bool Apply(bool night){
        if(night==dark&&hc==SystemParameters.HighContrast)return false;
        dark=night;hc=SystemParameters.HighContrast;
        foreach(var update in palette)update();
        return true;
    }
    public static readonly SolidColorBrush
        Bg=C("F4F6FA","11151D",SystemColors.WindowBrush),Side=C("EAF0F7","181E28",SystemColors.WindowBrush),
        Card=C("FFFFFF","1E2531",SystemColors.WindowBrush),Text=C("142338","F2F6FF",SystemColors.WindowTextBrush),
        Muted=C("52647B","ACBDD3",SystemColors.WindowTextBrush),Line=C("DEE5EE","343E4E",SystemColors.WindowTextBrush),
        Accent=C("0762C5","77BAFF",SystemColors.HotTrackBrush),Blue=C("0967CD","1367C1",SystemColors.HighlightBrush),
        Soft=C("DCEBFF","203C5F",SystemColors.WindowBrush),Teal=C("007A69","4EDAC3",SystemColors.HotTrackBrush),
        Purple=C("7051C5","BFABFF",SystemColors.HotTrackBrush),Orange=C("994609","FFBA80",SystemColors.WindowTextBrush),
        Gold=C("C57900","FFC849",SystemColors.HotTrackBrush),
        White=C("FFFFFF","FFFFFF",SystemColors.HighlightTextBrush);
    public static FontFamily Font=new FontFamily("Segoe UI, Microsoft YaHei UI");
    public static BitmapImage Image(string name){
        var i=new BitmapImage();i.BeginInit();i.CacheOption=BitmapCacheOption.OnLoad;
        using(var s=Assembly.GetExecutingAssembly().GetManifestResourceStream(name)){
            i.StreamSource=s;i.EndInit();
        }
        i.Freeze();return i;
    }
    public static LinearGradientBrush Gradient(Color a,Color b,double angle){return new LinearGradientBrush(a,b,angle);}
}
class Ribbon : FrameworkElement {
    protected override void OnRender(DrawingContext dc) {
        if(Theme.hc)return;
        double w=ActualWidth,h=ActualHeight;
        dc.PushClip(new RectangleGeometry(new Rect(0,0,w,h),20,20));
        var baseColor=Theme.dark?Theme.B("1E2A3E"):Theme.B("EDF5FF");
        var edge=Theme.dark?Theme.B("204B71"):Theme.B("ACCEE9");
        dc.DrawRectangle(Theme.Gradient(baseColor.Color,edge.Color,10),null,new Rect(0,0,w,h));
        var glow=new RadialGradientBrush(Theme.dark?Color.FromArgb(120,57,141,230):Color.FromArgb(210,255,255,255),Colors.Transparent);
        glow.Center=glow.GradientOrigin=new Point(.77,.37);glow.RadiusX=.39;glow.RadiusY=1;
        dc.DrawRectangle(glow,null,new Rect(0,0,w,h));
        for(int k=0;k<36;k++){
            double t=k/35.0;
            var path=new StreamGeometry();
            using(var c=path.Open()){
                c.BeginFigure(new Point(w*.32,h*(1.2+.4*t)),false,false);
                c.BezierTo(new Point(.55*w,h*(1.12-.92*t)),new Point(.64*w,h*(.01+1.4*t)),new Point(1.03*w,h*(-.13+t*.74)),true,false);
            }
            var brush=Theme.Gradient(Colors.Transparent,Color.FromArgb(Theme.dark?(byte)74:(byte)165,255,255,255),0);
            dc.DrawGeometry(null,new Pen(brush,.9),path);
        }
        dc.Pop();
    }
}
// A frame only changes presentation properties. Hardware values never go through this layer.
static class Motion {
    public static double Clamp(double x){return Math.Max(0,Math.Min(1,x));}
    public static double Ease(double x){x=Clamp(x);return x*x*(3-2*x);}
    public static double Mix(double a,double b,double t){return a+(b-a)*t;}
}
sealed class Samples {
    // One outgoing point is needed until it has scrolled past the left clip.
    public readonly List<double> values=new List<double>(61);
    public long revision;
    public void Add(double v){
        if(values.Count==61)values.RemoveAt(0);
        values.Add(v);revision++;
    }
}
class Turbine : FrameworkElement {
    public SolidColorBrush tint=Theme.Accent;
    public double rpm=double.NaN,maximum=3900;
    readonly RotateTransform rotor=new RotateTransform(0,50,50);
    readonly ArcSegment arc=new ArcSegment{Size=new Size(46,46),SweepDirection=SweepDirection.Clockwise};
    static readonly Geometry blade=Geometry.Parse("M 47,40 C 39,33 39,19 53,17 Q 60,16 66,21 C 55,23 58,35 53,40 Z");
    double from,target=double.NaN;
    long began,previous;
    public void Update(double reading,int limit,long now,bool animate){
        if(!target.Equals(reading)||maximum!=limit){
            bool snap=!animate||Double.IsNaN(rpm)||Double.IsNaN(reading)||reading<=0;
            maximum=limit;from=snap?reading:rpm;target=reading;began=now;
            rpm=from;
            if(snap)InvalidateVisual();
        }
        Advance(now,animate);
    }
    public bool Advance(long now,bool animate){
        double dt=Math.Max(0,Math.Min(.075,(now-previous)/1000.0));previous=now;
        if(Double.IsNaN(target))return false;
        if(!animate)from=target;
        double next=Motion.Mix(from,target,Motion.Ease((now-began)/380.0));
        if(next!=rpm){
            bool change=(rpm>0)!=(next>0);rpm=next;
            if(change)InvalidateVisual();
            if(rpm>0)SetArc();
        }
        if(!animate||target<=0)return false;
        // Slow visual rotation avoids aliasing the physical RPM into apparent reverse motion.
        double speed=Motion.Clamp(rpm/Math.Max(1,maximum));
        rotor.Angle=(rotor.Angle+dt*speed*150)%360;
        return true;
    }
    void SetArc(){
        double a=Motion.Clamp(rpm/Math.Max(1,maximum))*.9999*Math.PI*2;
        arc.IsLargeArc=a>Math.PI;
        arc.Point=new Point(50+46*Math.Sin(a),50-46*Math.Cos(a));
    }
    protected override void OnRender(DrawingContext d){
        double u=Math.Min(ActualHeight,ActualWidth)/100;
        d.PushTransform(new ScaleTransform(u,u));
        var center=new Point(50,50);
        var baseTone=Double.IsNaN(rpm)?Theme.Muted:tint;
        d.DrawEllipse(null,new Pen(Theme.Line,4.8),center,46,46);
        if(rpm>0&&maximum>0){
            SetArc();
            var g=new PathFigure{StartPoint=new Point(50,4),IsFilled=false};
            g.Segments.Add(arc);
            d.DrawGeometry(null,new Pen(baseTone,4.8){StartLineCap=PenLineCap.Round,EndLineCap=PenLineCap.Round},new PathGeometry(new[]{g}));
        }
        var c1=baseTone.Color;var c2=c1;c2.A=132;
        var fill=Theme.Gradient(c2,c1,74);
        d.PushTransform(rotor);
        for(int n=0;n<7;n++){
            d.PushTransform(new RotateTransform(n*360.0/7,50,50));
            d.DrawGeometry(fill,null,blade);d.Pop();
        }
        d.Pop();
        d.DrawEllipse(baseTone,null,center,7.7,7.7);
        d.Pop();
    }
}
sealed class Trend : FrameworkElement {
    readonly Samples source;
    readonly SolidColorBrush tint;
    readonly bool detail;
    readonly string unit;
    readonly MatrixTransform pan=new MatrixTransform();
    readonly PathFigure head=new PathFigure{IsFilled=true};
    readonly BezierSegment edge=new BezierSegment();
    readonly LineSegment foot=new LineSegment{IsStroked=false};
    readonly LineSegment heel=new LineSegment{IsStroked=false};
    readonly EllipseGeometry dot=new EllipseGeometry(new Point(),3.5,3.5);
    readonly EllipseGeometry halo=new EllipseGeometry();
    readonly SolidColorBrush glow;
    long seen=-1,started;
    double shift,duration,low,high,priorLow,priorHigh,oldValue,newValue,shownLow,shownHigh;
    double top,right,step,span,phase=1,progress=1;
    bool moving,joined,hasValue;
    public Trend(Samples samples,SolidColorBrush color,double height,bool large,string suffix){
        Height=height;source=samples;tint=color;detail=large;unit=suffix;ClipToBounds=true;
        head.Segments.Add(edge);head.Segments.Add(foot);head.Segments.Add(heel);
        glow=new SolidColorBrush(color.Color);
    }
    public void Sample(long now,bool animate,int cadence){
        if(seen==source.revision)return;
        var v=source.values;
        int n=v.Count;
        bool smooth=animate&&seen>=1&&seen+1==source.revision&&hasValue&&n>1;
        if(moving)Advance(now,animate);
        shift=1+Math.Min(.35,moving?(1-phase)*shift:0);
        seen=source.revision;started=now;
        double min=Double.PositiveInfinity,max=Double.NegativeInfinity;
        for(int i=Math.Max(0,n-60);i<n;i++){
            if(Double.IsNaN(v[i]))continue;
            min=Math.Min(min,v[i]);max=Math.Max(max,v[i]);
        }
        hasValue=min<=max;
        if(!hasValue){moving=false;InvalidateVisual();return;}
        double pad=Math.Max((max-min)*.18,unit=="RPM"?150:unit=="W"?.5:1);
        priorLow=shownLow;priorHigh=shownHigh;
        low=Math.Floor(min-pad);high=Math.Ceiling(max+pad);
        oldValue=n>1?v[n-2]:Double.NaN;newValue=v[n-1];
        joined=!Double.IsNaN(oldValue)&&!Double.IsNaN(newValue);
        // The line moves at a constant rate between reads. Only the tip and scale ease.
        duration=cadence;moving=smooth;
        if(!moving){priorLow=low;priorHigh=high;}
        Advance(now,animate,true);InvalidateVisual();
    }
    public bool Advance(long now,bool animate){return Advance(now,animate,false);}
    bool Advance(long now,bool animate,bool init){
        if(!hasValue||(!moving&&!init))return false;
        double elapsed=Math.Max(0,now-started);
        phase=moving&&animate?Motion.Clamp(elapsed/duration):1;
        progress=moving&&animate?Motion.Ease(elapsed/410):1;
        shownLow=Motion.Mix(priorLow,low,progress);
        shownHigh=Motion.Mix(priorHigh,high,progress);
        moving=phase<1;
        if(span>0)Position();
        return moving;
    }
    double Y(double value){return top+span*(shownHigh-value)/(shownHigh-shownLow);}
    // Harmonic slopes keep the stroke inside the two measured endpoint values.
    static double Tangent(List<double> points,int i){
        if(i<=0||i>=points.Count-1)return 0;
        double a=points[i]-points[i-1],b=points[i+1]-points[i];
        return a*b>0?2*a*b/(a+b):0;
    }
    void Position(){
        double offset=(1-phase)*shift*step;
        double scale=(high-low)/(shownHigh-shownLow);
        pan.Matrix=new Matrix(1,0,0,scale,offset,top*(1-scale)+span*(shownHigh-high)/(shownHigh-shownLow));
        if(Double.IsNaN(newValue))return;
        double y=Y(joined?Motion.Mix(oldValue,newValue,progress):newValue);
        if(joined){
            double x=Math.Min(right,right-step+offset),dy=Y(oldValue),bend=(right-x)/3;
            head.StartPoint=new Point(x,dy);
            edge.Point1=new Point(x+bend,dy-span*Tangent(source.values,source.values.Count-2)/(shownHigh-shownLow)*progress/3);edge.Point2=new Point(right-bend,y);edge.Point3=new Point(right,y);
            foot.Point=new Point(right,top+span+4);heel.Point=new Point(x,top+span+4);
        }
        dot.Center=halo.Center=new Point(right,y);
        halo.RadiusX=halo.RadiusY=4+5*progress;
        glow.Opacity=.18*(1-progress);
    }
    void Label(DrawingContext d,string s,double x,double y){
        var text=new FormattedText(s,CultureInfo.InvariantCulture,FlowDirection.LeftToRight,new Typeface(Theme.Font,FontStyles.Normal,FontWeights.Normal,FontStretches.Normal),12,Theme.Muted,VisualTreeHelper.GetDpi(this).PixelsPerDip);
        d.DrawText(text,new Point(x,y));
    }
#if CHECK
    public double ShiftPixels{get{return pan.Matrix.OffsetX;}}
    public double EndY{get{return dot.Center.Y;}}
    public bool Connected{get{return joined;}}
#endif
    protected override void OnRender(DrawingContext d){
        double start=detail?63:4;
        right=ActualWidth-(detail?12:6);top=detail?8:5;span=ActualHeight-(detail?37:11);
        if(!hasValue||right<=start||span<=0)return;
        step=(right-start)/59.0;
        if(detail){
            for(int k=0;k<3;k++){
                double y=top+span*k/2;
                Label(d,(high-(high-low)*k/2).ToString("0.#")+" "+unit,0,y-8);
                d.DrawLine(new Pen(Theme.Line,1),new Point(start,y),new Point(right,y));
            }
            Label(d,L.Get("LastSamples"),start,ActualHeight-19);Label(d,L.Get("Now"),right-(L.Chinese?24:38),ActualHeight-19);
        }
        Position();
        var a=tint.Color;var b=a;a.A=58;b.A=0;
        var fill=new LinearGradientBrush(a,b,new Point(0,top),new Point(0,top+span+4)){MappingMode=BrushMappingMode.Absolute};
        glow.Color=tint.Color;
        var pen=new Pen(tint.Clone(),detail?2.2:1.85){LineJoin=PenLineJoin.Round,StartLineCap=PenLineCap.Round,EndLineCap=PenLineCap.Round};
        fill.Freeze();pen.Freeze();
        // Retain the history between samples. Per-frame changes only touch the transform and final segment.
        var v=source.values;int n=v.Count;
        // Extend the fill under both axis ranges as old extremes leave the plot.
        double floor=top+span+4+span*Math.Max(0,low-priorLow)/(high-low);
        var path=new StreamGeometry{Transform=pan};
        using(var g=path.Open()){
            bool open=false;double first=0,x=0,y=0;
            for(int i=0;i<n;i++){
                if(i==n-1||Double.IsNaN(v[i])){
                    if(open){
                        g.LineTo(new Point(x,floor),false,false);
                        g.LineTo(new Point(first,floor),false,false);
                        open=false;
                    }
                    continue;
                }
                double xx=right-(n-1-i)*step,yy=top+span*(high-v[i])/(high-low);
                if(!open){first=xx;open=true;g.BeginFigure(new Point(xx,yy),true,false);}
                else{
                    double u=span/(high-low)/3;
                    g.BezierTo(new Point(x+step/3,y-u*Tangent(v,i-1)),new Point(xx-step/3,yy+u*Tangent(v,i)),new Point(xx,yy),true,true);
                }
                x=xx;y=yy;
            }
        }
        d.PushClip(new RectangleGeometry(new Rect(start-1,top-4,right-start+3,span+8)));
        d.DrawGeometry(fill,pen,path);
        if(joined)d.DrawGeometry(fill,pen,new PathGeometry(new[]{head}));
        d.Pop();
        if(!Double.IsNaN(newValue)){
            d.DrawGeometry(glow,null,halo);
            d.DrawGeometry(tint,new Pen(Theme.Card,1.25),dot);
        }
    }
}
}
