using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using T=DellControl.Theme;

namespace DellControl {
partial class PanelWindow {
    Button language;
    TextBlock basicLabel,unlockLabel;
    readonly Popup languages=new Popup{AllowsTransparency=true,StaysOpen=false,Placement=PlacementMode.Bottom,VerticalOffset=6};
    Button LanguageButton(){
        var bars=new System.Windows.Shapes.Path{
            Data=Geometry.Parse("M1,2 H17 M1,8 H17 M1,14 H17"),Width=18,Height=16,
            Stroke=T.Muted,StrokeThickness=1.65,StrokeStartLineCap=PenLineCap.Round,StrokeEndLineCap=PenLineCap.Round
        };
        language=Btn(L.Get("Language"),OpenLanguages,false,bars);
        language.ToolTip=L.Get("Language");language.Width=42;language.Height=38;
        language.BorderThickness=new Thickness(1);language.BorderBrush=T.Line;language.Background=T.Card;
        language.Padding=new Thickness(0);
        language.Template=LanguageTemplate;
        System.Windows.Shell.WindowChrome.SetIsHitTestVisibleInChrome(language,true);
        languages.PlacementTarget=language;
        languages.Closed+=delegate{language.Focus();};
        Deactivated+=delegate{languages.IsOpen=false;};
        return language;
    }
    static readonly ControlTemplate LanguageTemplate=(ControlTemplate)System.Windows.Markup.XamlReader.Parse(@"
<ControlTemplate xmlns='http://schemas.microsoft.com/winfx/2006/xaml/presentation' xmlns:x='http://schemas.microsoft.com/winfx/2006/xaml' TargetType='Button'>
 <Border CornerRadius='19' BorderBrush='{TemplateBinding BorderBrush}' BorderThickness='1' Background='{TemplateBinding Background}'>
  <ContentPresenter HorizontalAlignment='Center' VerticalAlignment='Center'/>
 </Border>
 <ControlTemplate.Triggers><Trigger Property='IsMouseOver' Value='True'><Setter Property='BorderBrush' Value='#609FE4'/></Trigger></ControlTemplate.Triggers>
</ControlTemplate>");
    void OpenLanguages(){
        var list=Stack();
        KeyboardNavigation.SetTabNavigation(list,KeyboardNavigationMode.Cycle);
        KeyboardNavigation.SetDirectionalNavigation(list,KeyboardNavigationMode.Cycle);
        var head=Row(Glyph("\uE774",T.Accent,16),Gap(9),Txt(L.Get("Language"),14,T.Text,true));
        head.Margin=new Thickness(11,7,0,9);list.Children.Add(head);
        Button selected=null;
        for(int i=0;i<L.Codes.Length;i++){
            string code=L.Codes[i],label=i==0?L.Get("SystemLanguage"):L.Names[i];
            bool chosen=code==L.Choice;
            var item=Btn(label,()=>{languages.IsOpen=false;SwitchLanguage(code);},false,
                Row(Glyph("\uE73E",chosen?T.Accent:Brushes.Transparent,14),Gap(10),Txt(label,14,chosen?T.Accent:T.Text,chosen)));
            item.HorizontalContentAlignment=HorizontalAlignment.Left;
            item.Padding=new Thickness(10,6,10,6);
            item.Background=chosen?T.Soft:Brushes.Transparent;
            if(chosen){selected=item;AutomationProperties.SetHelpText(item,L.Get("Checked"));}
            list.Children.Add(item);
            if(i==0){var divider=Separator();divider.Margin=new Thickness(9,6,9,6);list.Children.Add(divider);}
        }
        var panel=Box(list,T.Card,16,7);panel.Width=230;panel.BorderBrush=T.Line;panel.BorderThickness=new Thickness(1);
        panel.PreviewKeyDown+=(s,e)=>{if(e.Key==Key.Escape){e.Handled=true;languages.IsOpen=false;}};
        languages.HorizontalOffset=language.ActualWidth-panel.Width;
        languages.Child=panel;languages.IsOpen=true;
        if(selected!=null)selected.Focus();
    }
    void SwitchLanguage(string code){
        bool saved=L.Select(code);
        LoadLabels();
        Title=L.Get("WindowTitle");
        frame.RefreshLanguage();
        basicLabel.Text=L.Get("BasicMonitoring");
        unlockLabel.Text=L.Get("FullMonitoring");
        unlock.ToolTip=L.Get("RestartAsAdmin");
        stop.Content=L.Get("RestoreAuto");
        language.ToolTip=L.Get("Language");
        AutomationProperties.SetName(language,(string)language.ToolTip);
        AutomationProperties.SetName(unlock,unlockLabel.Text);
        AutomationProperties.SetName(stop,(string)stop.Content);
        if(menu!=null)TranslateTray();
        ShowPage(page);
        if(!saved)Note(L.Get("LanguageSaveFailed"),true);
    }
}
}
