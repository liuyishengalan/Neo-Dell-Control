using System;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Markup;
using System.Windows.Media;
using System.Windows.Shell;
using Path=System.Windows.Shapes.Path;

namespace DellControl {
// The shell owns movement, edge resizing, title-bar gestures and the system menu.
// Our caption controls occupy the same row as the application's own header.
sealed class WindowFrame : Grid {
    const double Radius=18;
    readonly Window window;
    readonly Border outline;
    readonly Brush ink,hover,accent;
    readonly bool compact;
    public readonly Button Minimize,Zoom,CloseButton;
    public readonly Border Controls;
    // Use the WPF keyboard focus visual so a mouse click leaves no focus ring.
    static readonly ControlTemplate template=(ControlTemplate)XamlReader.Parse(@"
<ControlTemplate xmlns='http://schemas.microsoft.com/winfx/2006/xaml/presentation' xmlns:x='http://schemas.microsoft.com/winfx/2006/xaml' TargetType='Button'>
  <Border x:Name='Face' Background='{TemplateBinding Background}' BorderBrush='{TemplateBinding BorderBrush}' BorderThickness='1.5' CornerRadius='16'>
    <ContentPresenter HorizontalAlignment='Center' VerticalAlignment='Center'/>
  </Border>
  <ControlTemplate.Triggers>
    <Trigger Property='IsPressed' Value='True'><Setter TargetName='Face' Property='Opacity' Value='0.65'/></Trigger>
  </ControlTemplate.Triggers>
</ControlTemplate>");
    const string expand="M4,2.5 H12 Q13.5,2.5 13.5,4 V12 Q13.5,13.5 12,13.5 H4 Q2.5,13.5 2.5,12 V4 Q2.5,2.5 4,2.5 Z";
    const string restore="M5.5,4.5 V3 Q5.5,1.5 7,1.5 H13 Q14.5,1.5 14.5,3 V9 Q14.5,10.5 13,10.5 H11.5 M3,5 H9.5 Q11,5 11,6.5 V13 Q11,14.5 9.5,14.5 H3 Q1.5,14.5 1.5,13 V6.5 Q1.5,5 3,5 Z";
    public WindowFrame(Window owner,UIElement body,Brush surface,Brush line,Brush foreground,Brush rollover,Brush highlight,double center=41,double inset=27){
        window=owner;ink=foreground;hover=rollover;accent=highlight;
        compact=owner.ResizeMode==ResizeMode.NoResize;
        owner.WindowStyle=WindowStyle.None;
        owner.Content=this;
        Children.Add(body);
        outline=new Border{BorderBrush=line,BorderThickness=new Thickness(1),IsHitTestVisible=false};
        Children.Add(outline);
        var group=new StackPanel{Orientation=Orientation.Horizontal};
        if(!compact){
            Minimize=MakeButton(L.Get("Minimize"),"M2.5,8 H13.5",()=>owner.WindowState=WindowState.Minimized);
            Zoom=MakeButton(L.Get("Maximize"),expand,()=>owner.WindowState=owner.WindowState==WindowState.Maximized?WindowState.Normal:WindowState.Maximized);
            group.Children.Add(Minimize);group.Children.Add(Zoom);
        }
        CloseButton=MakeButton(L.Get("Close"),"M3,3 L13,13 M13,3 L3,13",owner.Close,true);
        group.Children.Add(CloseButton);
        Controls=new Border{Child=group,VerticalAlignment=VerticalAlignment.Top,HorizontalAlignment=HorizontalAlignment.Right,
            Background=surface,BorderBrush=line,BorderThickness=new Thickness(1),Padding=new Thickness(compact?2:4,2,compact?2:4,2),
            CornerRadius=new CornerRadius(20),Margin=new Thickness(0,center-19,inset,0)};
        Children.Add(Controls);
        WindowChrome.SetIsHitTestVisibleInChrome(Controls,true);
        WindowChrome.SetWindowChrome(owner,new WindowChrome{
            CaptionHeight=center+16,ResizeBorderThickness=new Thickness(compact?0:6),
            GlassFrameThickness=new Thickness(0),CornerRadius=new CornerRadius(Radius),UseAeroCaptionButtons=false
        });
        owner.SourceInitialized+=delegate{
            var src=HwndSource.FromHwnd(new WindowInteropHelper(owner).Handle);
            if(!compact&&src!=null)src.AddHook(WorkArea);
        };
        SizeChanged+=delegate{Shape();};
        owner.StateChanged+=delegate{UpdateState();};
        UpdateState();
    }
    Button MakeButton(string label,string geometry,Action action,bool close=false){
        var icon=new Path{Width=16,Height=16,Data=Geometry.Parse(geometry),Stroke=ink,StrokeThickness=1.4,
            StrokeStartLineCap=PenLineCap.Round,StrokeEndLineCap=PenLineCap.Round,StrokeLineJoin=PenLineJoin.Round};
        var b=new Button{Width=compact?32:39,Height=32,Background=Brushes.Transparent,BorderBrush=Brushes.Transparent,
            Template=template,Content=icon,ToolTip=label,Cursor=Cursors.Arrow};
        AutomationProperties.SetName(b,label);
        b.MouseEnter+=delegate{
            b.Background=SystemParameters.HighContrast?SystemColors.HighlightBrush:close?Brushes.Firebrick:hover;
            icon.Stroke=SystemParameters.HighContrast?SystemColors.HighlightTextBrush:close?Brushes.White:accent;
        };
        b.MouseLeave+=delegate{b.Background=Brushes.Transparent;icon.Stroke=ink;};
        b.Click+=delegate{action();};
        return b;
    }
    public void RefreshLanguage(){
        Minimize.ToolTip=L.Get("Minimize");CloseButton.ToolTip=L.Get("MinimizeToTray");
        AutomationProperties.SetName(Minimize,(string)Minimize.ToolTip);
        AutomationProperties.SetName(CloseButton,(string)CloseButton.ToolTip);
        UpdateState();
    }
    void UpdateState(){
        if(Zoom!=null){
            bool max=window.WindowState==WindowState.Maximized;
            ((Path)Zoom.Content).Data=Geometry.Parse(max?restore:expand);
            Zoom.ToolTip=max?L.Get("Restore"):L.Get("Maximize");
            AutomationProperties.SetName(Zoom,(string)Zoom.ToolTip);
        }
        Shape();
    }
    void Shape(){
        bool normal=window.WindowState==WindowState.Normal;
        outline.Visibility=normal?Visibility.Visible:Visibility.Collapsed;
        outline.CornerRadius=new CornerRadius(normal?Radius:0);
        Clip=normal?new RectangleGeometry(new Rect(RenderSize),Radius,Radius):null;
    }
    [StructLayout(LayoutKind.Sequential)]
    struct Bounds {public int Left,Top,Right,Bottom;}
    [StructLayout(LayoutKind.Sequential)]
    struct Display {public int Size;public Bounds Monitor,Work;public uint Flags;}
    [StructLayout(LayoutKind.Sequential)]
    struct Limits {public int ReservedX,ReservedY,Width,Height,X,Y,MinX,MinY,MaxX,MaxY;}
    [DllImport("user32.dll")] static extern IntPtr MonitorFromWindow(IntPtr hwnd,uint flags);
    [DllImport("user32.dll")] static extern bool GetMonitorInfo(IntPtr monitor,ref Display info);
    static IntPtr WorkArea(IntPtr hwnd,int message,IntPtr w,IntPtr l,ref bool handled){
        if(message!=0x0024||l==IntPtr.Zero)return IntPtr.Zero;
        var d=new Display{Size=Marshal.SizeOf(typeof(Display))};
        if(!GetMonitorInfo(MonitorFromWindow(hwnd,2),ref d))return IntPtr.Zero;
        var m=(Limits)Marshal.PtrToStructure(l,typeof(Limits));
        m.X=d.Work.Left-d.Monitor.Left;m.Y=d.Work.Top-d.Monitor.Top;
        m.Width=d.Work.Right-d.Work.Left;m.Height=d.Work.Bottom-d.Work.Top;
        Marshal.StructureToPtr(m,l,false);
        // Let WPF apply MinWidth and MinHeight to the tracking limits as well.
        return IntPtr.Zero;
    }
}
}
