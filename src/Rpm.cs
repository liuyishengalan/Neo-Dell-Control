using System;
using System.Linq;
using System.Globalization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Automation;
using System.Windows.Markup;
using T=DellControl.Theme;

namespace DellControl {
// Own the whole hit area. A press on the rail must keep tracking after the
// pointer leaves the knob, including when PageFit has scaled the page.
sealed class RpmSlider : Slider {
    double grabOffset;
    public Action OnAdjust;
    public bool neutral;
    double ThumbWidth {
        get{
            var track=GetTemplateChild("PART_Track") as System.Windows.Controls.Primitives.Track;
            return track!=null&&track.Thumb!=null?track.Thumb.ActualWidth:0;
        }
    }
    double PointerX(MouseEventArgs e){
#if CHECK
        if(testX.HasValue)return testX.Value;
#endif
        return e.GetPosition(this).X;
    }
#if CHECK
    internal double? testX;
#endif
    void MoveTo(double x){
        double thumb=ThumbWidth,span=ActualWidth-thumb;
        if(span<=0)return;
        double fraction=(x-grabOffset-thumb/2)/span;
        Value=Math.Round(Minimum+Math.Max(0,Math.Min(1,fraction))*(Maximum-Minimum));
    }
    protected override void OnPreviewMouseLeftButtonDown(MouseButtonEventArgs e){
        if(!IsEnabled||ActualWidth<=ThumbWidth||Maximum<=Minimum)return;
        e.Handled=true;
        Focus();
        double x=PointerX(e),thumb=ThumbWidth;
        double center=thumb/2+(ActualWidth-thumb)*(Value-Minimum)/(Maximum-Minimum);
        grabOffset=!neutral&&Math.Abs(x-center)<=thumb/2?x-center:0;
        CaptureMouse();
        MoveTo(x);
        if(OnAdjust!=null)OnAdjust();
    }
    protected override void OnPreviewMouseMove(MouseEventArgs e){
        if(!IsMouseCaptured){base.OnPreviewMouseMove(e);return;}
        e.Handled=true;
        MoveTo(PointerX(e));
    }
    protected override void OnPreviewMouseLeftButtonUp(MouseButtonEventArgs e){
        if(!IsMouseCaptured){base.OnPreviewMouseLeftButtonUp(e);return;}
        e.Handled=true;
        try{MoveTo(PointerX(e));}finally{ReleaseMouseCapture();}
    }
}
partial class PanelWindow {
    FanCurve[] maps=new FanCurve[0];
    int curveIndex;
    int[] targets=new int[0];
    bool[] useRpm=new bool[0];
    Plan running;
    void ResetTargets(){
        curveIndex=0;curve=false;
        targets=layout.fans.Select(id=>layout.CanPlan?layout.MaxRpm(id):0).ToArray();
        useRpm=new bool[targets.Length];
        maps=layout.fans.Select(id=>FanCurve.Preset(layout,id,layout.Measured(id))).ToArray();
    }
    bool TargetsValid(){
        return layout.fans.Select((id,i)=>!useRpm[i]||layout.InRange(id,targets[i])).All(v=>v);
    }
    Plan Selection(){
        var plan=new Plan(layout){curve=curve,threshold=threshold,delta=hysteresis,seconds=timed?duration:0,
            curves=curve?maps.Select(c=>c.Copy()).ToArray():null,
            targets=!curve?targets.Select((v,i)=>useRpm[i]?v:Plan.ByStage).ToArray():null};
        for(int i=0;i<levels.Length;i++)
            if(!curve&&!useRpm[i])plan.levels[i]=levels[i];
        if(plan.targets!=null&&plan.targets.All(v=>v==Plan.ByStage))plan.targets=null;
        return plan;
    }
    string TargetHint(){
        if(!useRpm.Any(v=>v)){
            if(Wmi.IsPro&&layout.CanPlan&&layout.fans.Any(id=>!layout.RpmEligible(id)))
                return L.Get("StageSliderHint");
            if(levels.Contains(0))return L.Get("LevelZeroHint");
            if(Wmi.IsPro&&levels.Contains(3))return L.Get("ProMaxLevelThreeWarning");
            return layout.fans.Any(layout.RpmEligible)?L.Get("ManualHint"):L.Get("LevelsOnlyHint");
        }
        if(!TargetsValid())return L.Get("InvalidRpm");
        if(targets.Where((v,i)=>useRpm[i]&&v==0).Any())return L.Get("ZeroRpmHint");
        if(active&&limitedMask!=0){
            var held=layout.fans.Where(id=>(limitedMask&(1<<id))!=0).Select(id=>(id+1).ToString());
            return L.Get("FanPrefix")+String.Join(L.Get("ListSeparator"),held)+L.Get("HoldingMinimum");
        }
        var ids=layout.fans;
        bool zero=false,low=false;
        for(int i=0;i<ids.Length;i++){
            if(!useRpm[i]){if(levels[i]==0)zero=true;continue;}
            if(targets[i]<layout.MinTarget(ids[i]))low=true;
        }
        if(zero)return L.Get("IndependentLevelZero");
        if(low)return L.Get("LowRpmWarning");
        return layout.fans.Any(id=>layout.Measured(id))?
            L.Get("MeasuredRpmHint"):
            L.Get("ExperimentalRpmHint");
    }
    string StageLabel(int id){
        if(!admin)return L.Get("NoAccess");
        if(double.IsNaN(V("s"+(26+id))))return L.Get("Waiting");
        if(active&&running!=null){
            int index=Array.IndexOf(running.layout.fans,id);
            if(index>=0&&running.curves!=null)return running.curves[index].continuous?((limitedMask&(1<<id))!=0?L.Get("AtMinimum"):L.Get("RpmCurve")):L.Chinese?Num("s"+(26+id))+L.Get("CurveSuffix"):L.Level(Num("s"+(26+id)))+L.Get("CurveSuffix");
            if(index>=0&&running.UsesZero(index))return L.Get("LevelZeroReadback")+Num("s"+(26+id))+(L.Chinese?L.Get("LevelSuffix"):"");
            if(index>=0&&running.IsRpm(index))return (limitedMask&(1<<id))!=0?L.Get("MinimumPrefix")+running.Target(index):L.Get("TargetPrefix")+running.Target(index)+" RPM";
        }
        return L.Level(Num("s"+(26+id)));
    }
    static readonly ControlTemplate RpmTrack=(ControlTemplate)XamlReader.Parse(@"
<ControlTemplate xmlns='http://schemas.microsoft.com/winfx/2006/xaml/presentation'
 xmlns:x='http://schemas.microsoft.com/winfx/2006/xaml' TargetType='Slider'>
 <Grid Background='Transparent'>
  <Border Height='6' CornerRadius='3' Background='{TemplateBinding Background}'/>
  <Track x:Name='PART_Track' IsHitTestVisible='False'>
   <Track.DecreaseRepeatButton>
    <RepeatButton Focusable='False' Command='Slider.DecreaseLarge' Background='{TemplateBinding Foreground}'>
     <RepeatButton.Template><ControlTemplate TargetType='RepeatButton'>
      <Border Height='6' CornerRadius='3' Background='{TemplateBinding Background}' Margin='0,0,-9,0'/>
     </ControlTemplate></RepeatButton.Template>
    </RepeatButton>
   </Track.DecreaseRepeatButton>
   <Track.Thumb>
    <Thumb Width='19' Height='19' Background='{TemplateBinding Foreground}'>
     <Thumb.Template><ControlTemplate TargetType='Thumb'>
      <Ellipse Fill='White' StrokeThickness='3' Stroke='{TemplateBinding Background}'/>
     </ControlTemplate></Thumb.Template>
    </Thumb>
   </Track.Thumb>
   <Track.IncreaseRepeatButton>
    <RepeatButton Focusable='False' Command='Slider.IncreaseLarge'>
     <RepeatButton.Template><ControlTemplate TargetType='RepeatButton'><Grid Background='Transparent'/></ControlTemplate></RepeatButton.Template>
    </RepeatButton>
   </Track.IncreaseRepeatButton>
  </Track>
 </Grid>
</ControlTemplate>");
    FrameworkElement RpmLine(int index,int id){
        var name=L.Get("FanPrefix")+(id+1);
        var label=Txt(name,14,T.Muted);label.Width=L.Chinese?61:101;
        var row=new DockPanel();DockPanel.SetDock(label,Dock.Left);row.Children.Add(label);
        if(!layout.RpmEligible(id)){
            if(Wmi.IsPro&&layout.CanPlan){
                var available=Enumerable.Range(0,layout.tables[id].Length).Where(k=>layout.Allowed(id,k)).ToArray();
                if(available.Length>=2){
                    row.Children.Add(StageRail(index,id,available));return row;
                }
            }
            row.Children.Add(StageChoices(index,id));return row;
        }
        int min=Layout.MinimumRpm,max=layout.MaxRpm(id);
        Func<bool> firmwareLow=()=>!useRpm[index]&&levels[index]==0;
        int initial=useRpm[index]||firmwareLow()?targets[index]:layout.tables[id][levels[index]];
        var slider=new RpmSlider{Minimum=min,Maximum=max,TickFrequency=1,IsSnapToTickEnabled=true,
            Value=initial,SmallChange=1,LargeChange=50,Cursor=Cursors.Hand,Height=32,
            Template=RpmTrack,Foreground=T.Blue,Background=T.Line,VerticalAlignment=VerticalAlignment.Center};
        var input=new TextBox{Text=initial<0||firmwareLow()?"":initial.ToString(),FontFamily=T.Font,FontSize=17,FontWeight=FontWeights.SemiBold,
            Foreground=T.Text,Background=T.Bg,BorderThickness=new Thickness(0),Width=59,MaxLength=5,TextAlignment=TextAlignment.Center,
            VerticalContentAlignment=VerticalAlignment.Center,VerticalAlignment=VerticalAlignment.Center};
        AutomationProperties.SetName(input,name+L.Get("TargetRpmSuffix"));
        AutomationProperties.SetName(slider,name+L.Get("SliderSuffix"));
        slider.ToolTip=L.Get("RpmSliderHint");
        var number=Row(input,Gap(4),Txt("RPM",13,T.Muted,true));
        var lowLabel=Txt(L.Get("LowSpeed"),14,T.Accent,true);lowLabel.HorizontalAlignment=HorizontalAlignment.Center;
        lowLabel.IsHitTestVisible=false;
        var overlay=new Grid();overlay.Children.Add(number);overlay.Children.Add(lowLabel);
        var field=Box(overlay,T.Bg,9,0);
        field.Padding=new Thickness(6,1,10,1);field.Height=36;field.BorderThickness=new Thickness(1);
        bool editing=false,loading=false;
        int first=layout.HasZero(id)?0:1;
        var stages=Enumerable.Range(first,layout.tables[id].Length-first).Select(stage=>{
            var b=Btn(!L.Chinese&&layout.tables[id].Length>4?stage.ToString():L.Level(stage),()=>{
                loading=true;useRpm[index]=false;levels[index]=stage;
                if(stage==0){
                    if(!layout.InRange(id,targets[index]))targets[index]=(int)slider.Value;
                    input.Text="";
                }else{
                    int v=targets[index]=layout.tables[id][stage];
                    slider.Value=v;input.Text=v.ToString();
                }
                loading=false;Refresh();
            });
            AutomationProperties.SetName(b,L.Level(stage));b.Padding=new Thickness(3);b.Width=layout.tables[id].Length>4?41:L.Chinese?52:65;b.FontSize=L.Chinese?14:12;
            b.Margin=new Thickness(0,0,5,0);b.MinHeight=32;
            b.ToolTip=stage==0?L.Get("LowSpeedHint"):layout.tables[id][stage]+" RPM"+(stage==3&&Wmi.IsPro?" · "+L.Get("LevelThreeHint"):"");
            ToolTipService.SetShowOnDisabled(b,true);
            Bind(()=>{
                bool chosen=!useRpm[index]&&levels[index]==stage;
                b.IsEnabled=CanEdit;b.Background=chosen?T.Blue:T.Bg;b.Foreground=chosen?T.White:T.Text;
            });
            return b;
        }).ToArray();
        var presets=Row(stages);presets.Margin=new Thickness(0,0,12,0);
        DockPanel.SetDock(presets,Dock.Left);row.Children.Add(presets);
        // Feed the text field immediately. Only refresh the entire page when the
        // validation or warning changes, not for every pixel of mouse movement.
        var rail=new Grid();
        var idle=Box(null,T.Line,3,0);idle.Height=6;idle.IsHitTestVisible=false;
        rail.Children.Add(idle);rail.Children.Add(slider);
        int nominal=layout.MinTarget(id);
        Func<int,int> band=v=>v<min||v>max?-1:v==0?0:v<nominal?1:2;
        Action reflectSlider=()=>{
            if(!editing)input.Text=((int)Math.Round(slider.Value)).ToString();
        };
        slider.ValueChanged+=delegate{if(!loading)reflectSlider();};
        slider.OnAdjust=()=>{
            // Pressing the current thumb position must also select a custom target.
            if(useRpm[index]&&band(targets[index])>=0)return;
            useRpm[index]=true;targets[index]=(int)slider.Value;reflectSlider();Refresh();
        };
        slider.AddHandler(Mouse.PreviewMouseUpEvent,new MouseButtonEventHandler((o,e)=>{
            if(e.ChangedButton==MouseButton.Left&&band(targets[index])<0)reflectSlider();
        }),true);
        input.TextChanged+=delegate{
            if(loading)return;
            int oldStage=useRpm[index]?-1:levels[index];
            int v,oldBand=band(targets[index]);
            targets[index]=Int32.TryParse(input.Text,NumberStyles.None,CultureInfo.InvariantCulture,out v)?v:-2;
            useRpm[index]=true;
            int newBand=band(targets[index]);
            if(newBand>=0&&slider.Value!=targets[index]){
                editing=true;
                try{slider.Value=targets[index];}finally{editing=false;}
            }
            if(oldBand!=newBand||oldStage!=(useRpm[index]?-1:levels[index]))Refresh();
        };
        input.GotKeyboardFocus+=delegate{input.SelectAll();};
        input.KeyDown+=(o,e)=>{if(e.Key==Key.Enter){if(input.Text!=""&&!useRpm[index])slider.OnAdjust();slider.Focus();e.Handled=true;}};
        Bind(()=>{
            input.IsReadOnly=!CanEdit;slider.IsEnabled=CanEdit;
            bool showLow=firmwareLow()&&!input.IsKeyboardFocused;
            lowLabel.Visibility=showLow?Visibility.Visible:Visibility.Collapsed;
            number.Opacity=showLow?0:1;
            slider.neutral=firmwareLow();slider.Opacity=slider.neutral?(Wmi.IsPro?.45:0):1;
            idle.Visibility=slider.neutral?Visibility.Visible:Visibility.Collapsed;
            field.BorderBrush=useRpm[index]&&!layout.InRange(id,targets[index])?T.Orange:input.IsKeyboardFocused||useRpm[index]?T.Accent:T.Line;
        });
        input.GotKeyboardFocus+=delegate{Refresh();};input.LostKeyboardFocus+=delegate{Refresh();};
        var right=Row(Gap(12),Txt(max.ToString(),13,T.Muted),Gap(18),field);
        var low=Row(Txt(min.ToString(),13,T.Muted),Gap(12));
        DockPanel.SetDock(low,Dock.Left);DockPanel.SetDock(right,Dock.Right);
        row.Children.Add(low);row.Children.Add(right);row.Children.Add(rail);
        return row;
    }
    // A single positive level cannot validate a continuous target. Keep a draggable
    // selector for the actual allowed levels without ever issuing BH=83.
    UIElement StageRail(int index,int id,int[] available){
        var rail=new RpmSlider{Minimum=0,Maximum=available.Length-1,TickFrequency=1,
            SmallChange=1,LargeChange=1,IsSnapToTickEnabled=true,Value=Array.IndexOf(available,levels[index]),
            Height=32,Cursor=Cursors.Hand,Template=RpmTrack,Foreground=T.Blue,Background=T.Line,
            ToolTip=L.Get("StageSliderHint")};
        AutomationProperties.SetName(rail,L.Get("FanPrefix")+(id+1)+" · "+rail.ToolTip);
        rail.ValueChanged+=delegate{
            int stage=available[(int)Math.Round(rail.Value)];
            if(levels[index]==stage)return;
            levels[index]=stage;useRpm[index]=false;Refresh();
        };
        var buttons=available.Select(k=>{
            var b=Btn(L.Level(k),()=>rail.Value=Array.IndexOf(available,k));
            b.Padding=new Thickness(3);b.MinHeight=32;b.Width=L.Chinese?52:65;b.FontSize=12;
            b.Margin=new Thickness(0,0,5,0);
            b.ToolTip=L.Level(k);ToolTipService.SetShowOnDisabled(b,true);
            Bind(()=>{b.IsEnabled=CanEdit;b.Background=k==levels[index]?T.Blue:T.Bg;b.Foreground=k==levels[index]?T.White:T.Text;});
            return b;
        }).ToArray();
        var value=Dynamic(()=>levels[index]==0?L.Get("LowSpeed"):layout.tables[id][levels[index]]+" RPM",14,T.Accent,true);
        value.Width=110;value.TextAlignment=TextAlignment.Center;
        Bind(()=>rail.IsEnabled=CanEdit);
        var row=new DockPanel();
        var presets=Row(buttons);DockPanel.SetDock(presets,Dock.Left);row.Children.Add(presets);
        DockPanel.SetDock(value,Dock.Right);row.Children.Add(value);row.Children.Add(rail);
        return row;
    }
    UIElement StageChoices(int index,int id){
        int[] table=layout.tables[id];
        int first=layout.HasZero(id)?0:1;
        bool compact=table.Length-first>4;
        var labels=table.Skip(first).Select((r,j)=>{
            int stage=j+first;
            string label=L.Level(stage);
            if(stage==0)return label;
            return label+(compact?"\n"+r:"  ·  "+r+" RPM");
        }).ToArray();
        if(labels.Length==0)return Hint(L.Get("NoNominalLevels"));
        return Choices(labels,()=>{
            return levels[index]-first;
        },j=>levels[index]=j+first,j=>layout.Allowed(id,j+first));
    }
}
}
