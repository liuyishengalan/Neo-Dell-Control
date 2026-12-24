using System;
using System.ComponentModel;
using System.Reflection;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using Forms=System.Windows.Forms;
using Drawing=System.Drawing;

namespace DellControl {
// Measure at a readable column width. Reflow before scaling so the page fills the available width.
class PageFit : Viewbox {
    public PageFit(){
        Stretch=Stretch.Uniform;StretchDirection=StretchDirection.DownOnly;
        VerticalAlignment=VerticalAlignment.Top;
    }
    protected override Size MeasureOverride(Size space){
        var page=(FrameworkElement)Child;
        if(page!=null&&space.Width>0&&space.Height>0&&!double.IsInfinity(space.Width)){
            double width=Math.Max(792,space.Width);
            page.Width=width;
            page.Measure(new Size(width,double.PositiveInfinity));
            double h=page.DesiredSize.Height;
            if(h>space.Height)page.Width=Math.Max(width,Math.Ceiling(space.Width*h/space.Height));
        }
        return base.MeasureOverride(space);
    }
}

// Only fresh readings from the guard count. A page repaint or a stale sample
// cannot advance this timer. Use the process monotonic clock even in the tray.
sealed class HeatNotice {
    public bool enabled;
    public int threshold=80,seconds=10;
    long since=-1,last=-1;
    bool sent;
    public void Reset(){since=last=-1;sent=false;}
    public bool Sample(long now,int peak,bool controlled,bool full){
        if(!enabled||!controlled||full||peak<=threshold||peak>127){Reset();return false;}
        if(last<0||now<last||now-last>2500){since=now;sent=false;}
        last=now;
        if(sent||now-since<seconds*1000L)return false;
        sent=true;return true;
    }
}

// Keep native menu keyboard navigation, activation and dismissal.
sealed class TrayStyle:Forms.ToolStripRenderer {
    static Drawing.Color Ink(SolidColorBrush b){return Drawing.Color.FromArgb(b.Color.R,b.Color.G,b.Color.B);}
    static void Round(Drawing.Graphics g,Drawing.Rectangle rect,int d,Drawing.Color color){
        using(var path=new Drawing.Drawing2D.GraphicsPath())using(var brush=new Drawing.SolidBrush(color)){
            path.AddArc(rect.X,rect.Y,d,d,180,90);
            path.AddArc(rect.Right-d,rect.Y,d,d,270,90);
            path.AddArc(rect.Right-d,rect.Bottom-d,d,d,0,90);
            path.AddArc(rect.X,rect.Bottom-d,d,d,90,90);path.CloseFigure();
            g.SmoothingMode=Drawing.Drawing2D.SmoothingMode.AntiAlias;g.FillPath(brush,path);
        }
    }
    protected override void OnRenderToolStripBackground(Forms.ToolStripRenderEventArgs e){e.Graphics.Clear(Ink(Theme.Card));}
    protected override void OnRenderToolStripBorder(Forms.ToolStripRenderEventArgs e){
        using(var p=new Drawing.Pen(Ink(Theme.Line)))e.Graphics.DrawRectangle(p,0,0,e.ToolStrip.Width-1,e.ToolStrip.Height-1);
    }
    protected override void OnRenderMenuItemBackground(Forms.ToolStripItemRenderEventArgs e){
        if(e.Item.Enabled&&e.Item.Selected)Round(e.Graphics,new Drawing.Rectangle(5,1,e.Item.Width-10,e.Item.Height-2),14,Ink(Theme.Soft));
    }
    protected override void OnRenderSeparator(Forms.ToolStripSeparatorRenderEventArgs e){
        using(var p=new Drawing.Pen(Ink(Theme.Line)))e.Graphics.DrawLine(p,14,e.Item.Height/2,e.Item.Width-14,e.Item.Height/2);
    }
    protected override void OnRenderItemText(Forms.ToolStripItemTextRenderEventArgs e){
        var item=e.Item;int h=item.Height;
        var ink=Ink(!item.Enabled?Theme.Muted:item.Selected?Theme.Accent:Theme.Text);
        var flags=Forms.TextFormatFlags.VerticalCenter|Forms.TextFormatFlags.SingleLine|Forms.TextFormatFlags.NoPrefix;
        using(var font=new Drawing.Font("Segoe MDL2 Assets",11))
            Forms.TextRenderer.DrawText(e.Graphics,(string)item.Tag,font,new Drawing.Rectangle(0,0,h+8,h),Ink(Theme.Accent),flags|Forms.TextFormatFlags.HorizontalCenter);
        Forms.TextRenderer.DrawText(e.Graphics,item.Text,item.Font,new Drawing.Rectangle(h+6,0,item.Width-h-9,h),ink,flags);
    }
}
partial class PanelWindow {
    readonly HeatNotice heat=new HeatNotice();
    void CheckHeat(bool full){
        double peak=V("peak");
        if(!heat.Sample(watch.ElapsedMilliseconds,Double.IsNaN(peak)?-1:(int)peak,
            active&&complete&&!stopping&&!closing&&!ending,full))return;
        string text=String.Format(L.Get("HeatAlertMessage"),heat.threshold,heat.seconds,peak);
        try{
            if(tray!=null){tray.ShowBalloonTip(6500,L.Get("HeatAlertTitle"),text,Forms.ToolTipIcon.Warning);return;}
        }catch{}
        Note(text,true);
    }
    Forms.NotifyIcon tray;
    Forms.ContextMenuStrip menu;
    Forms.ToolStripItem restoreItem;
    Drawing.Icon trayIcon;
    bool balloonShown,ending;
    void InitTray(){
        try{
            trayIcon=Drawing.Icon.ExtractAssociatedIcon(Assembly.GetExecutingAssembly().Location);
            if(trayIcon==null)trayIcon=(Drawing.Icon)Drawing.SystemIcons.Application.Clone();
            menu=new Forms.ContextMenuStrip();
            menu.Items.Add(L.Get("OpenApp"),null,(s,e)=>Reveal()).Tag="\uE8A7";
            restoreItem=menu.Items.Add(L.Get("BiosAuto"),null,(s,e)=>{if(active)StopSession();});
            menu.Items.Add(new Forms.ToolStripSeparator());
            restoreItem.Tag="\uE777";
            menu.Items.Add(L.Get("ExitApp"),null,(s,e)=>RequestExit()).Tag="\uE7E8";
            if(!Theme.hc){
                menu.Renderer=new TrayStyle();menu.ShowImageMargin=false;
                menu.Padding=new Forms.Padding(1,6,1,6);
                menu.Font=new Drawing.Font("Microsoft YaHei UI",10);
            }
            TranslateTray();
            tray=new Forms.NotifyIcon{Text="Dell Control",Icon=trayIcon,ContextMenuStrip=menu};
            tray.MouseClick+=(s,e)=>{if(e.Button==Forms.MouseButtons.Left)Reveal();};
            tray.BalloonTipClicked+=(s,e)=>Reveal();
            tray.Visible=true;
            UpdateTray();
        }catch{DisposeTray();Note(L.Get("TrayUnavailable"),true);}
    }
    void TranslateTray(){
        menu.Items[0].Text=L.Get("OpenApp");
        restoreItem.Text=L.Get("BiosAuto");
        menu.Items[3].Text=L.Get("ExitApp");
        if(Theme.hc)return;
        int h=Math.Max(38,menu.Font.Height*2),width=0;
        foreach(Forms.ToolStripItem item in menu.Items)
            width=Math.Max(width,h+Forms.TextRenderer.MeasureText(item.Text,menu.Font).Width+36);
        menu.MinimumSize=new Drawing.Size(width+2,0);
        foreach(Forms.ToolStripItem item in menu.Items){
            item.AutoSize=false;item.Width=width;
            item.Height=item is Forms.ToolStripSeparator?11:h;
        }
    }
    void UpdateTray(){
        if(tray==null)return;
        string text="Dell Control  ·  "+Num("s0","0"," °C")+"  ·  "+Num("pkg","0.0"," W");
        if(active)text+="  ·  "+live.Text;
        else if(HasAdapter)text+="  ·  "+(adapter.Current>0?L.Get("Adapter"):L.Get("Rated"))+" "+AdapterValue();
        if(text.Length>63)text=text.Substring(0,63);
        if(tray.Text!=text)tray.Text=text;
        restoreItem.Visible=active;restoreItem.Enabled=!stopping;
    }
    void NotifyHidden(string message){
        if(tray!=null&&!IsVisible&&!closing&&!String.IsNullOrEmpty(message))
            try{tray.ShowBalloonTip(3500,"Dell Control",message,Forms.ToolTipIcon.Info);}catch{}
    }
    void DisposeTray(){
        if(tray!=null){tray.Visible=false;tray.Dispose();tray=null;}
        if(menu!=null){menu.Dispose();menu=null;}
        if(trayIcon!=null){trayIcon.Dispose();trayIcon=null;}
    }
    void Reveal(){
        if(ending||Dispatcher.HasShutdownStarted)return;
        if(!IsVisible)Show();
        if(WindowState==WindowState.Minimized)WindowState=WindowState.Normal;
        Activate();
    }
    void OnSessionEnding(object sender,SessionEndingCancelEventArgs e){
        ending=true;
        if(active)StopSession();
        DisposeTray();
    }
    void RequestExit(){
        if(closing||ending)return;
        if(!IsEnabled){Reveal();return;}
        closing=true;
        Close();
    }
    void FinishExit(){
        if(warnRestore){closing=false;Reveal();return;}
        Close();
    }
    void OnClosing(object sender,CancelEventArgs e){
        if(ending)return;
        if(!closing&&tray!=null){
            e.Cancel=true;Hide();
            if(!balloonShown){
                NotifyHidden(L.Get("TrayBackground"));
                balloonShown=true;
            }
            return;
        }
        closing=true;
        if(active||writing){
            e.Cancel=true;
            if(active)StopSession();
        }else if(warnRestore&&!Ask(L.Get("ConfirmExit"))){
            e.Cancel=true;closing=false;Reveal();
        }
    }
}
}
