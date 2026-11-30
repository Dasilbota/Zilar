[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$Session,
    [string]$SnapshotPath,
    [string]$SnapshotState
)
$ErrorActionPreference='Stop'
if ([IO.Directory]::Exists($Session)) {
    $env:TEMP=[IO.Path]::GetFullPath($Session); $env:TMP=$env:TEMP
}
# Establish a per-monitor DPI context on THIS UI thread before creating WPF
# handles. Older Windows builds can still use the scale reported by WPF.
[AppContext]::SetSwitch('Switch.System.Windows.DoNotScaleForDpiChanges',$false)
try {
    # One Add-Type for both calls: every Add-Type compiles C# at start-up and costs a second or more.
    Add-Type -Namespace SpektrafilmUI -Name Display -MemberDefinition '[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern System.IntPtr SetThreadDpiAwarenessContext(System.IntPtr context); [System.Runtime.InteropServices.DllImport("shell32.dll", CharSet=System.Runtime.InteropServices.CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string appId);'
    $null=[SpektrafilmUI.Display]::SetThreadDpiAwarenessContext([IntPtr]::new(-4))
} catch { [Diagnostics.Debug]::WriteLine($_.Exception.Message) }
Add-Type -AssemblyName PresentationCore,PresentationFramework,WindowsBase
# The window gets its own taskbar identity, so the taskbar shows the Zilar icon and not PowerShell's.
try { $null=[SpektrafilmUI.Display]::SetCurrentProcessExplicitAppUserModelID('Zilar.Workspace') } catch { [Diagnostics.Debug]::WriteLine($_.Exception.Message) }
if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') { throw 'The workspace requires an STA process.' }
. (Join-Path $PSScriptRoot 'Fields.ps1')
. (Join-Path $PSScriptRoot 'Undo.ps1')
. (Join-Path $PSScriptRoot 'OutputControls.ps1')
. (Join-Path $PSScriptRoot 'RecipeControls.ps1')
. (Join-Path $PSScriptRoot 'Tips.ps1')
$script:QaMode = ![string]::IsNullOrEmpty($SnapshotPath)
$script:Fields = New-Object Collections.ArrayList
$script:Listeners = New-Object Collections.ArrayList
$script:WorkspaceRoot=$PSScriptRoot; $script:RecipePickers=@{}; $script:StockSearch=@{film='';paper=''}; $script:StockCount=@{}; $script:StockResults=@{}; $script:PaperFavoritesOnly=$false
$script:Controls=@{}; $script:Optimistic=@{}; $script:RangeQueue=@{}; $script:ImageCache=@{}
$script:State=$null; $script:Applying=$true; $script:Category='all'; $script:DisplayedPhoto=''
$script:Inspect=@{enabled=$false;mode='after';zoom='fit';divider=50;x=50;y=50;tone='off';hist='rgb';scope='histogram'}
$script:LastNativeZoom='roi'; $script:Pan=$null; $script:Eyedropper=$false; $script:PendingSample=0; $script:SampleChannel=''
$script:ShowChart=$false; $script:ImagePath=''; $script:ChartPath=''; $script:StripSignature=''
$script:LastViewport=''; $script:PendingInspect=0
$script:NoticeUntil=[datetime]::MinValue
$app = [Windows.Application]::Current
if (!$app) { $app=New-Object Windows.Application }
$app.ShutdownMode='OnExplicitShutdown'
function Load-Xaml([string]$Name) {
    $file=Join-Path $PSScriptRoot $Name
    return [Windows.Markup.XamlReader]::Parse([IO.File]::ReadAllText($file,[Text.Encoding]::UTF8))
}
$app.Resources.MergedDictionaries.Add((Load-Xaml 'Theme.xaml'))
$script:Window=Load-Xaml 'Main.xaml'
try {
    $iconFile=Join-Path $PSScriptRoot 'Zilar.ico'
    if ([IO.File]::Exists($iconFile)) { $script:Window.Icon=[Windows.Media.Imaging.BitmapFrame]::Create([Uri]::new($iconFile)) }
} catch { [Diagnostics.Debug]::WriteLine($_.Exception.Message) }
$names='TitleBar','Minimize','Maximize','Close','Rail','RailScroll','StockBar','StockBarText','FileName','Position','Stage','Empty','Preview',
       'Previous','Next','Fit','Zoom50','Loupe','Before','After','Split','Histogram','Refresh','Divider','DividerRow','RoiX','RoiY','RoiRow',
       'Chart','HistogramPanel','HistRgb','HistLuma','ScopeHist','ScopeWave','Filmstrip','FilmstripScroll','BackPage','NextPage','Export','Stop','Status','StatusInfo',
       'Pin','ReferenceLayer','ReferenceImage','ReferenceLine','CompareTools','ComparePosition'
foreach ($name in $names) { $script:Controls[$name]=$script:Window.FindName($name) }
$controls=$script:Controls
$controls.Stage.Focusable=$true
$area=[Windows.SystemParameters]::WorkArea
$script:Window.Width=[Math]::Min(1400,[Math]::Floor($area.Width*.92))
$script:Window.Height=[Math]::Min(920,[Math]::Floor($area.Height*.91))
$script:Window.MinWidth=[Math]::Min(770,$script:Window.Width)
$script:Window.MinHeight=[Math]::Min(505,$script:Window.Height)
if ($script:Window.Width -lt 980) { $script:Window.FindName('RailWidth').Width=[Windows.GridLength]::new(275) }

function Add-StateListener([scriptblock]$Listener) { [void]$script:Listeners.Add($Listener) }
function New-UiTimer([int]$Milliseconds,[scriptblock]$Action) {
    $timer=New-Object Windows.Threading.DispatcherTimer
    $timer.Interval=[TimeSpan]::FromMilliseconds($Milliseconds)
    $timer.Add_Tick($Action)
    return $timer
}
function Show-Notice([string]$Message) {
    $script:Controls.Status.Text=$Message
    $script:NoticeUntil=[datetime]::UtcNow.AddSeconds(6)
}
function Set-ChoiceListIfChanged($Box,$Items) {
    $Items=@($Items | Where-Object { $null -ne $_ })
    $same=$Box.Items.Count -eq $Items.Count
    if ($same) {
        for ($i=0;$i -lt $Items.Count;$i++) {
            if ([string]$Box.Items[$i].Tag -cne [string]$Items[$i].value -or
                [string]$Box.Items[$i].Content -cne [string]$Items[$i].title) { $same=$false;break }
        }
    }
    if (!$same) { Set-Choices $Box $Items }
}
function Get-DpiScale {
    try { $dpi=[Windows.Media.VisualTreeHelper]::GetDpi($script:Controls.Stage); return [double]$dpi.DpiScaleX }
    catch { return 1.0 }
}
function Get-Viewport {
    $stage=$script:Controls.Stage
    $dpi=Get-DpiScale
    return @{
        width=[int][Math]::Max(1,[Math]::Round(($stage.ActualWidth-$stage.Padding.Left-$stage.Padding.Right)*$dpi));
        height=[int][Math]::Max(1,[Math]::Round(($stage.ActualHeight-$stage.Padding.Top-$stage.Padding.Bottom)*$dpi))
    }
}
function Size-Preview {
    $view=$script:Controls.Preview
    if (!$view.Source) { return }
    $viewport=Get-Viewport
    $w=$view.Source.PixelWidth; $h=$view.Source.PixelHeight
    $scale=if ($script:Inspect.enabled -and $script:Inspect.zoom -in @('roi','z50')) { 1.0 } else {
        $fit=[math]::Min($viewport.width/$w,$viewport.height/$h)
        if ($script:State.draft) { $fit } else { [math]::Min(1.0,$fit) }
    }
    $dpi=Get-DpiScale
    $view.Width=$w*$scale/$dpi;$view.Height=$h*$scale/$dpi
}
function Read-PreviewImage([string]$Path) {
    if (!$Path) { return $null }
    if ($script:ImageCache.ContainsKey($Path)) { return $script:ImageCache[$Path] }
    try {
        $stream=[IO.File]::Open($Path,'Open','Read',[IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete)
        try {
            $bitmap=New-Object Windows.Media.Imaging.BitmapImage
            $bitmap.BeginInit(); $bitmap.CacheOption='OnLoad'; $bitmap.StreamSource=$stream; $bitmap.EndInit(); $bitmap.Freeze()
        } finally { $stream.Dispose() }
        # The stage itself retains the current full-resolution bitmap. Cache
        # only small strip/chart bitmaps, not a sequence of previous previews.
        if ([long]$bitmap.PixelWidth * $bitmap.PixelHeight -le 65536) {
            if ($script:ImageCache.Count -ge 48) { $script:ImageCache.Clear() }
            $script:ImageCache[$Path]=$bitmap
        }
        return $bitmap
    } catch { return $null }
}
function Clear-Reference {
    $script:ReferencePhoto=$null
    $controls.ReferenceImage.Source=$null
    $controls.Pin.Content='A/B compare'
    $controls.Pin.IsEnabled=([bool]$script:State.canPin -and !$script:Inspect.enabled -and [bool]$controls.Preview.Source)
    foreach ($element in @($controls.ReferenceLayer,$controls.ReferenceLine,$controls.CompareTools)) {
        $element.Visibility='Collapsed'
    }
}
function Size-Reference {
    $image=$controls.ReferenceImage
    if (!$image.Source) { return }
    $stage=$controls.Stage
    $w=[math]::Max(0,$stage.ActualWidth-$stage.Padding.Left-$stage.Padding.Right)
    $h=[math]::Max(0,$stage.ActualHeight-$stage.Padding.Top-$stage.Padding.Bottom)
    $dpi=Get-DpiScale
    $scale=[math]::Min(1/$dpi,[math]::Min($w/$image.Source.PixelWidth,$h/$image.Source.PixelHeight))
    $image.Width=$image.Source.PixelWidth*$scale
    $image.Height=$image.Source.PixelHeight*$scale
    $x=$w*$controls.ComparePosition.Value/100
    $controls.ReferenceLayer.Clip=[Windows.Media.RectangleGeometry]::new([Windows.Rect]::new(0,0,$x,$h))
    $controls.ReferenceLine.Margin=[Windows.Thickness]::new($x,0,0,0)
}
function Set-StageImage($State) {
    if ($script:ReferencePhoto -and ($script:ReferencePhoto -ne $State.photoId -or
        $script:ReferencePartner -ne $State.partnerId -or $State.inspection.enabled)) { Clear-Reference }
    $path=[string](Read-Member $State 'preview' '')
    if ($path -cne $script:ImagePath -or (!$script:Controls.Preview.Source -and $path)) {
        $bitmap=Read-PreviewImage $path
        $script:ImagePath=$path
        $script:Controls.Preview.Source=$bitmap
        $script:Controls.Preview.RenderTransform=[Windows.Media.Transform]::Identity
    }
    if ($script:Controls.Preview.Source) { $script:Controls.Empty.Visibility='Collapsed';Size-Preview }
    else {
        $script:Controls.Empty.Text=$(if ($State.photoId) {'Generating preview…'}else{'Select photos in Lightroom Classic'})
        $script:Controls.Empty.Visibility='Visible'
    }
    $controls.Pin.IsEnabled=([bool]$script:ReferencePhoto -or ($State.canPin -and $controls.Preview.Source -and !$script:Inspect.enabled))
    Size-Reference
    $chart=[string](Read-Member $State histogram '')
    if ($chart -cne $script:ChartPath -or (!$script:Controls.Chart.Source -and $chart)) {
        $script:ChartPath=$chart;$script:Controls.Chart.Source=Read-PreviewImage $chart
    }
}
function Update-Filmstrip($State) {
    $list=Get-Items $State 'thumbs'
    $signature=($list | ForEach-Object { "$($_.index)|$($_.label)|$($_.path)|$($_.selected)" }) -join "`n"
    if ($signature -ceq $script:StripSignature) {return}
    $script:StripSignature=$signature
    $strip=$script:Controls.Filmstrip
    $strip.Children.Clear()
    $script:Controls.FilmstripScroll.ScrollToHorizontalOffset(0)
    foreach ($item in $list) {
        $b=New-Object Windows.Controls.Button;$b.Width=85;$b.Padding='2';$b.Margin='2,0';$b.Focusable=$false;$b.Tag=[int]$item.index
        $b.Background=$(if ($item.selected) {'#444444'} else {'#363636'})
        if ($item.selected) { $b.BorderBrush='#BDBDBD';$b.BorderThickness='2' } else { $b.BorderBrush='#4A4A4A' }
        $stack=New-Object Windows.Controls.StackPanel
        $img=New-Object Windows.Controls.Image;$img.Height=43;$img.Stretch='Uniform'
        $img.Source=Read-PreviewImage ([string]$item.path)
        [void]$stack.Children.Add($img)
        $caption=New-Object Windows.Controls.TextBlock;$caption.FontSize=10;$caption.TextAlignment='Center'
        $caption.TextTrimming='CharacterEllipsis'
        $caption.Text=if ($item.label) {[string]$item.label} else {[string]$item.index}
        [Windows.Automation.AutomationProperties]::SetName($b,$caption.Text)
        [void]$stack.Children.Add($caption);$b.Content=$stack
        $b.Add_Click({param($button,$e)Flush-Ranges;[void](Send-UiAction navigate @{index=[int]$button.Tag})})
        [void]$strip.Children.Add($b)
    }
}
function Update-StatusInfo {
    try {
        $zoom=switch ($script:Inspect.zoom) { 'z50' {'50%'} 'roi' {'100%'} default {'Fit'} }
        $script:Controls.StatusInfo.Text=$(if ($script:State.photoId) { '·  '+$zoom } else { '' })
    } catch { [Diagnostics.Debug]::WriteLine($_.Exception.Message) }
}
function Paint-Inspection {
    $i=$script:Inspect
    $controls=$script:Controls
    $controls.DividerRow.Visibility=$(if($i.enabled -and $i.mode -eq 'split'){'Visible'}else{'Collapsed'})
    $controls.RoiRow.Visibility=$(if($i.enabled -and $i.zoom -in @('roi','z50')){'Visible'}else{'Collapsed'})
    $controls.HistogramPanel.Visibility=$(if($script:ShowChart){'Visible'}else{'Collapsed'})
    foreach($pair in @(,@('Fit',($i.zoom -eq 'fit'));,@('Zoom50',($i.zoom -eq 'z50'));,@('Loupe',($i.zoom -eq 'roi'));
                          ,@('After',($i.mode -eq 'after'));,@('Before',($i.mode -eq 'before'));
                          ,@('Split',($i.mode -eq 'split')))) {
        $b=$controls[$pair[0]]
        $b.Background=$(if($pair[1]){'#4D4D4D'}else{'Transparent'})
        $b.Foreground=$(if($pair[1]){'#FFFFFF'}else{'#B3B3B3'})
    }
    $controls.Histogram.Background=$(if($script:ShowChart){'#4D4D4D'}else{'Transparent'})
    $controls.Histogram.Foreground=$(if($script:ShowChart){'#FFFFFF'}else{'#B3B3B3'})
    Update-StatusInfo
    $controls.ScopeHist.BorderBrush=$(if($i.scope -ne 'waveform'){'#8C8C8C'}else{'#555555'})
    $controls.ScopeWave.BorderBrush=$(if($i.scope -eq 'waveform'){'#8C8C8C'}else{'#555555'})
    if (!$script:ChartTipHist) { $script:ChartTipHist=[string]$controls.Chart.ToolTip }
    $controls.Chart.ToolTip=$(if($i.scope -eq 'waveform'){'Vertical: brightness from 0 (pure black) to 100 (pure white). Horizontal: position in the photo, left to right. Film with paper rarely reaches 0 or 100, and that is normal. Double-click: widen the panel to this picture''s largest size (again: back).'}else{$script:ChartTipHist})
    $controls.HistRgb.BorderBrush=$(if($i.hist -ne 'luma'){'#8C8C8C'}else{'#555555'})
    $controls.HistLuma.BorderBrush=$(if($i.hist -eq 'luma'){'#8C8C8C'}else{'#555555'})
    foreach ($b in @($script:MaskBoxes)) { $b.IsChecked=($i.tone -eq [string]$b.Tag) }
    Size-Preview
}
function Send-Inspection {
    $script:InspectTimer.Stop()
    $i=$script:Inspect
    $i.enabled=($i.mode -ne 'after' -or $i.zoom -ne 'fit' -or $script:ShowChart -or $i.tone -ne 'off')
    if ($i.enabled -and $script:ReferencePhoto) { Clear-Reference }
    $i.divider=[int]$script:Controls.Divider.Value
    $i.x=[int]$script:Controls.RoiX.Value; $i.y=[int]$script:Controls.RoiY.Value
    Paint-Inspection
    if (!$script:State.photoId) { return }
    $script:PendingInspect = [long](Send-UiAction inspect ($i.Clone()))
}
# The side panel width at which the picture of the chosen scope (histogram or waveform) reaches its largest size.
# The picture sizes are the ones bridge/inspection.py and bridge/scopes.py draw.
function Get-ScopeTarget {
    $shape=if ($script:Inspect.scope -eq 'waveform') { @(768,480) } else { @(768,320) }
    $column=$script:Window.FindName('RailWidth')
    $scroll=$script:Controls.RailScroll
    $padding=$script:Controls.HistogramPanel.Padding
    $around=$padding.Left+$padding.Right+($scroll.ActualWidth-$scroll.ViewportWidth)+($column.ActualWidth-$scroll.ActualWidth)
    $largest=[Math]::Min($column.MaxWidth,[Math]::Max($column.MinWidth,$script:Window.ActualWidth-304))
    Get-ScopeRailWidth $script:Controls.Chart.MaxHeight $shape[0] $shape[1] $around $column.MinWidth $largest
}
# Double-click on the scope picture: widen the side panel to that width; again goes back to the width before.
function Toggle-ScopeWidth {
    try {
        $column=$script:Window.FindName('RailWidth')
        $target=Get-ScopeTarget
        if ($null -eq $target) { return }
        if ([Math]::Abs($column.ActualWidth-$target) -le 2) {
            if ($script:RailBefore) { $column.Width=[Windows.GridLength]::new($script:RailBefore); $script:RailBefore=$null }
            $script:ScopeTarget=$null
        } else {
            $script:RailBefore=$column.ActualWidth
            $column.Width=[Windows.GridLength]::new($target)
            $script:ScopeTarget=$target
        }
    } catch { Show-Notice ('Could not resize the panel: '+$_.Exception.Message) }
}
# Switching between Histogram and Waveform while the panel sits at the largest size follows to the new picture's largest size.
function Follow-ScopeWidth {
    try {
        $column=$script:Window.FindName('RailWidth')
        if ($null -eq $script:ScopeTarget -or [Math]::Abs($column.ActualWidth-$script:ScopeTarget) -gt 2) { return }
        $target=Get-ScopeTarget
        if ($null -eq $target) { return }
        $column.Width=[Windows.GridLength]::new($target)
        $script:ScopeTarget=$target
    } catch { Show-Notice ('Could not resize the panel: '+$_.Exception.Message) }
}
function Set-InspectChoice([string]$Key,[string]$Value) {
    if ($Key -eq 'zoom' -and $Value -ne 'fit') { $script:LastNativeZoom=$Value }
    $script:Inspect[$Key]=$Value
    Send-Inspection
}
function Paint-Fields($State) {
    $busy=([string]$State.busy -eq 'export');$hasPhoto=[bool]$State.photoId
    foreach ($f in $script:Fields) {
        if ($f.group -eq 'local') { continue }
        $value=Get-FieldValue $State $f.group $f.key $f.default
        $enabled=!$busy -and ($hasPhoto -or $f.group -eq 'export')
        $direct=[bool](Read-Member $State 'directScan' $false)
        if ($f.key -in @('instantFrame','instantPosition','paperCaption','captionFont')) {
            $enabled=$enabled -and (Get-FieldValue $State printing paperLayout 'even') -eq 'instant'
            if ($f.key -eq 'instantPosition') { $enabled=$enabled -and (Get-FieldValue $State printing instantFrame 'original') -eq 'square' }
            if ($f.key -in @('paperCaption','captionFont')) {
                $border=Get-FieldValue $State printing paperBorder 'none'
                $enabled=$enabled -and $border -ne 'none' -and !($direct -and $border -eq 'auto') -and (Get-FieldValue $State printing paperMargin .035) -gt 0
            }
        }
        if ($f.key -like 'watermark*') {
            $wm=Get-FieldValue $State printing watermark 'off'
            $enabled=$enabled -and (Get-FieldValue $State export format 'jpg') -ne 'di'
            if ($f.key -in @('watermarkText','watermarkFont','watermarkColor')) { $enabled=$enabled -and $wm -eq 'text' }
            elseif ($f.key -eq 'watermarkPng') { $enabled=$enabled -and $wm -eq 'png' }
            elseif ($f.key -ne 'watermark') { $enabled=$enabled -and $wm -ne 'off' }
        }
        if ($f.key -in @('paperMargin','paperColor')) {
            $border=Get-FieldValue $State printing paperBorder 'none'
            if ($f.key -eq 'paperColor' -and $border -ne 'custom') {$enabled=$false}
            if ($f.key -eq 'paperMargin' -and ($border -eq 'none' -or ($border -eq 'auto' -and $direct))) {$enabled=$false}
        }
        if ($f.key -in @('print_ev','print_comp','yellow','magenta','preflash','preflash_y','preflash_m','glare','glare_on','paper') -and $direct) {$enabled=$false}
        if ($f.key -in @('grain','grain_on','grain_per_film','grain_mono','halation','halation_on','scatter','boost','glare','glare_on','antihalation') -and $State.recipe.mode -eq 'fast-color') {$enabled=$false}
        if ($f.key -eq 'paper') {$enabled = $enabled -and [bool](Read-Member $State 'canPaper' $true)}
        if ($f.key -eq 'scan') {
            $enabled = $enabled -and [bool](Read-Member $State 'canScan' $true)
            if ([bool](Read-Member $State 'forcedScan' $false)) { $value=$true }
        }
        $f.control.IsEnabled=$enabled
        switch($f.type) {
            choice { Select-Value $f.control $value }
            check { $f.control.IsChecked=[bool]$value }
            text { if (!$f.control.IsKeyboardFocusWithin) { $f.control.Text=[string]$value } }
            range {
                $f.number.IsEnabled=$enabled
                if (!$f.control.IsMouseCaptureWithin -and !$script:RangeQueue.ContainsKey("$($f.group)/$($f.key)") -and !$f.number.IsKeyboardFocusWithin) {
                    $number=[Math]::Max([double]$f.min,[Math]::Min([double]$f.max,([double]$value*$f.scale)))
                    $f.control.Value=$number
                    $f.number.Text=([Math]::Round($number,4)).ToString([CultureInfo]::InvariantCulture)
                }
            }
        }
    }
}
function Apply-WorkspaceState($State) {
    if ($null -eq $State) {return}
    $script:State=$State
    $script:Applying=$true
    try {
        foreach ($key in @($script:Optimistic.Keys)) {
            if ($script:Optimistic[$key].acknowledged -or
                !$key.StartsWith(([string]$State.photoId+'/'),[StringComparison]::Ordinal)) { $script:Optimistic.Remove($key) }
        }
        Update-StockChoices $State
        Paint-Fields $State
        $c=$script:Controls
        $c.FileName.Text=[string](Read-Member $State 'fileName' 'Photo preview')
        $c.Position.Text=(@($State.position,$State.selection) | Where-Object {$_}) -join '   ·   '
        $busy=([string]$State.busy -eq 'export')
        $c.Previous.IsEnabled=[bool](Read-Member $State canPrevious (([int]$State.index -gt 1) -and !$busy))
        $c.Next.IsEnabled=[bool](Read-Member $State canNext (([int]$State.index -lt [int]$State.total) -and !$busy))
        $c.BackPage.IsEnabled=[bool](Read-Member $State canBackPage (!$busy -and [int]$State.total -gt 1))
        $c.NextPage.IsEnabled=[bool](Read-Member $State canNextPage (!$busy -and [int]$State.total -gt 1))
        foreach ($name in @('Refresh','Fit','Loupe','After','Before','Split','Histogram')) { $c[$name].IsEnabled=[bool]$State.photoId -and !$busy }
        foreach ($b in @($script:MaskBoxes)) { $b.IsEnabled=[bool]$State.photoId -and !$busy }
        $c.Export.Content=[string](Read-Member $State exportTitle 'Develop and export')
        $c.Export.IsEnabled=[bool](Read-Member $State canExport ([bool]$State.photoId -and !$busy))
        $c.Stop.IsEnabled=[bool](Read-Member $State canStop $busy)
        $c.Stop.Visibility=$(if ($busy) {'Visible'} else {'Collapsed'})
        if ([datetime]::UtcNow -gt $script:NoticeUntil) { $c.Status.Text=[string]$State.status }
        if ($State.inspection -and !$script:PendingInspect) {
            foreach($key in @('enabled','mode','zoom','divider','x','y','tone','hist','scope')) { $script:Inspect[$key]=Read-Member $State.inspection $key $script:Inspect[$key] }
            $c.Divider.Value=[double]$script:Inspect.divider;$c.RoiX.Value=[double]$script:Inspect.x;$c.RoiY.Value=[double]$script:Inspect.y
        }
        Paint-Inspection
        Set-StageImage $State
        Update-Filmstrip $State
        $script:ResultsText.Text=if ($State.results) { @($State.results) -join "`n" } else {'No records yet.'}
        Set-RecipeList 'output' (Get-Items $State 'presets')
        Set-RecipeList 'film' (Get-Items $State 'filmPresets')
        $script:DisplayedPhoto=[string]$State.photoId
        foreach ($listener in $script:Listeners) { & $listener $State }
    } finally { $script:Applying=$false }
}
function On-WorkspaceReply($Reply) {
    if ([long]$Reply.id -eq $script:PendingInspect) { $script:PendingInspect=0 }
    if ($script:PendingSample -and [long]$Reply.id -eq $script:PendingSample) {
        $script:PendingSample=0
        if ($Reply.ok) {
            try {
                if ($null -eq $Reply.result -or $null -eq $Reply.result.luma) { Show-Notice 'Eyedropper: Lightroom sent no colour reading (reply: nothing).' }
                else { Add-SampledPoint $Reply.result $script:SampleChannel }
            } catch { Show-Notice ('Eyedropper: '+$_.Exception.Message) }
        }
    }
    foreach ($key in @($script:Optimistic.Keys)) {
        if ($script:Optimistic[$key].sequence -eq $Reply.id) {
            if ($Reply.ok) { $script:Optimistic[$key].acknowledged=$true } else {$script:Optimistic.Remove($key)}
        }
    }
    if (!$Reply.ok) { Show-Notice ([string]$Reply.error) }
}

$script:RangeTimer=New-UiTimer 150 {
    if (([datetime]::UtcNow-$script:LastRangeChange).TotalMilliseconds -ge 150) { Flush-Ranges }
    elseif ($script:State.busy -ne 'preview' -and !$script:Inspect.enabled) { Flush-Ranges $true }
}
$script:InspectTimer=New-UiTimer 140 {Send-Inspection}
$script:ViewportTimer=New-UiTimer 160 {
    $script:ViewportTimer.Stop()
    $size=Get-Viewport
    $signature="$($size.width)x$($size.height)"
    if ($signature -ne $script:LastViewport -and $size.width -gt 10 -and $size.height -gt 10) {
        # Only ask for a new render when the photo would be shown at a different size. A panel that gets
        # wider next to a photo limited by the window height changes nothing, so it must cost nothing.
        $needs=$true
        $source=$script:Controls.Preview.Source
        $crop=$script:Inspect.enabled -and $script:Inspect.zoom -in @('roi','z50')
        if ($source -and !$crop -and $script:LastViewport -match '^(\d+)x(\d+)$') {
            $needs=Test-ViewportNeedsRender $size.width $size.height ([double]$Matches[1]) ([double]$Matches[2]) $source.PixelWidth $source.PixelHeight
        }
        if ($needs) {
            $script:LastViewport=$signature
            [void](Send-UiAction viewport $size)
        }
    }
}
Add-StockSection $controls.Rail
Add-FilmPresetSection $controls.Rail
Add-BackupSection $controls.Rail
$script:FontChoices=@(Get-FontChoices)
Initialize-RecipeControls $controls.Rail
Add-OutputSections $controls.Rail
# Tooltips are not needed in the first second, and walking the whole panel for them costs about 0.8 s at start-up:
# apply them once the window is on screen and the program is idle. (The snapshot mode has no running window: apply at once.)
# WPF closes any tip after 5 seconds. ShowDuration is not inherited, so every element that has a tip needs it set; this walks the window
# once the tips are in place, and a class handler covers tips that appear later (the Filmstrip, the Export button, texts set while running).
function Keep-AllTips($Node) {
    try {
        if ($Node -is [Windows.FrameworkElement] -and $null -ne $Node.ToolTip) {
            [Windows.Controls.ToolTipService]::SetShowDuration($Node,60000)
        }
        foreach ($child in [Windows.LogicalTreeHelper]::GetChildren($Node)) {
            if ($child -is [Windows.DependencyObject]) { Keep-AllTips $child }
        }
    } catch {}
}
try {
    [Windows.EventManager]::RegisterClassHandler([Windows.FrameworkElement],[Windows.Controls.ToolTipService]::ToolTipOpeningEvent,
        [Windows.Controls.ToolTipEventHandler]{ param($source,$e) try { [Windows.Controls.ToolTipService]::SetShowDuration($source,60000) } catch {} })
} catch {}
$script:ApplyTips={
    try { Set-FieldTips (Get-FieldTips); Set-ControlTips $script:Controls.Rail; Keep-AllTips $script:Window } catch { [Diagnostics.Debug]::WriteLine($_.Exception.Message) }
}
if ($script:QaMode) { & $script:ApplyTips }
else {
    $script:Window.Add_ContentRendered({
        [void]$script:Window.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::ApplicationIdle,[Action]{ & $script:ApplyTips })
    })
}
try { [Windows.Controls.ToolTipService]::SetShowDuration($script:Window,60000) } catch {}
$script:Applying=$false
$controls.TitleBar.Add_MouseLeftButtonDown({param($source,$e)
    if ($e.OriginalSource -is [Windows.Controls.Button]) {return}
    if ($e.ClickCount -eq 2) {
        $script:Window.WindowState=if ($script:Window.WindowState -eq 'Maximized'){'Normal'}else{'Maximized'}
    } elseif ($e.LeftButton -eq 'Pressed') { $script:Window.DragMove() }
})
$controls.Minimize.Add_Click({$script:Window.WindowState='Minimized'})
$controls.Maximize.Add_Click({$script:Window.WindowState=if ($script:Window.WindowState -eq 'Maximized'){'Normal'}else{'Maximized'}})
$controls.Close.Add_Click({$script:Window.Close()})
# A borderless window can grow past the screen when maximised (the bottom bar ends up behind the taskbar).
# Measure how far the window sticks out of the monitor's work area and pull the content back in by that much.
function Fit-MaximizedWindow {
    try {
        $window=$script:Window; $root=$window.Content
        $root.Margin=[Windows.Thickness]::new(0)
        if ($window.WindowState -ne 'Maximized') { return }
        $window.UpdateLayout()
        $source=[Windows.PresentationSource]::FromVisual($window)
        if (!$source) { return }
        Add-Type -AssemblyName System.Windows.Forms
        $scale=$source.CompositionTarget.TransformToDevice
        $origin=$root.PointToScreen([Windows.Point]::new(0,0))
        $handle=(New-Object Windows.Interop.WindowInteropHelper $window).Handle
        $work=[Windows.Forms.Screen]::FromHandle($handle).WorkingArea
        $left=[Math]::Max(0,$work.Left-$origin.X)/$scale.M11
        $top=[Math]::Max(0,$work.Top-$origin.Y)/$scale.M22
        $right=[Math]::Max(0,($origin.X+$root.ActualWidth*$scale.M11)-$work.Right)/$scale.M11
        $bottom=[Math]::Max(0,($origin.Y+$root.ActualHeight*$scale.M22)-$work.Bottom)/$scale.M22
        $root.Margin=[Windows.Thickness]::new($left,$top,$right,$bottom)
    } catch {}
}
# Make Windows itself maximise the window to the work area (not the whole monitor). Otherwise Windows treats it as
# full screen and pushes the taskbar behind other windows.
$workAreaSource=@'
using System;
using System.Runtime.InteropServices;
using System.Windows.Interop;
public static class ZilarWorkArea {
    [StructLayout(LayoutKind.Sequential)] struct POINT { public int x, y; }
    [StructLayout(LayoutKind.Sequential)] struct RECT { public int left, top, right, bottom; }
    [StructLayout(LayoutKind.Sequential)] struct MINMAXINFO { public POINT reserved, maxSize, maxPosition, minTrack, maxTrack; }
    [StructLayout(LayoutKind.Sequential)] struct MONITORINFO { public int size; public RECT monitor, work; public int flags; }
    [DllImport("user32.dll")] static extern IntPtr MonitorFromWindow(IntPtr window, int flags);
    [DllImport("user32.dll")] static extern bool GetMonitorInfo(IntPtr monitor, ref MONITORINFO info);
    public static int MinWidth, MinHeight;
    public static readonly HwndSourceHook Hook = new HwndSourceHook(Proc);
    static IntPtr Proc(IntPtr window, int message, IntPtr w, IntPtr l, ref bool handled) {
        if (message != 0x0024) return IntPtr.Zero;
        try {
            MINMAXINFO info = (MINMAXINFO)Marshal.PtrToStructure(l, typeof(MINMAXINFO));
            IntPtr monitor = MonitorFromWindow(window, 2);
            MONITORINFO area = new MONITORINFO();
            area.size = Marshal.SizeOf(typeof(MONITORINFO));
            if (monitor == IntPtr.Zero || !GetMonitorInfo(monitor, ref area)) return IntPtr.Zero;
            info.maxPosition.x = area.work.left - area.monitor.left;
            info.maxPosition.y = area.work.top - area.monitor.top;
            info.maxSize.x = area.work.right - area.work.left;
            info.maxSize.y = area.work.bottom - area.work.top;
            if (MinWidth > 0) info.minTrack.x = MinWidth;
            if (MinHeight > 0) info.minTrack.y = MinHeight;
            Marshal.StructureToPtr(info, l, true);
            handled = true;
        } catch { }
        return IntPtr.Zero;
    }
}
'@
# Compiling C# with Add-Type costs between 0.1 and 1.2 s at every start. The compiled library is kept in
# <Zilar>\.cache\workarea (named after a hash of its source) and only loaded from the second start on; if anything fails, compile as before.
function Import-CachedType([string]$TypeName,[string]$Source,[string[]]$References) {
    if ($TypeName -as [type]) { return }
    try {
        $sha=[Security.Cryptography.SHA256]::Create()
        $hash=([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($Source))) -replace '-','').Substring(0,12)
        $dir=[IO.Path]::GetFullPath([IO.Path]::Combine($PSScriptRoot,'..','.cache','workarea'))
        $dll=[IO.Path]::Combine($dir,"$TypeName-$hash.dll")
        if (![IO.File]::Exists($dll)) {
            [void][IO.Directory]::CreateDirectory($dir)
            $temp="$dll.$PID.tmp"
            Add-Type -TypeDefinition $Source -ReferencedAssemblies $References -OutputAssembly $temp -OutputType Library
            try { [IO.File]::Move($temp,$dll) } catch { try { [IO.File]::Delete($temp) } catch {} }
        }
        Add-Type -Path $dll
    } catch { [Diagnostics.Debug]::WriteLine($_.Exception.Message) }
    if (!($TypeName -as [type])) { Add-Type -TypeDefinition $Source -ReferencedAssemblies $References }
}
try {
    Import-CachedType 'ZilarWorkArea' $workAreaSource 'PresentationCore','WindowsBase'
    $script:Window.Add_SourceInitialized({
        try {
            $handle=(New-Object Windows.Interop.WindowInteropHelper $script:Window).Handle
            $source=[Windows.Interop.HwndSource]::FromHwnd($handle)
            $scale=$source.CompositionTarget.TransformToDevice
            [ZilarWorkArea]::MinWidth=[int][Math]::Round($script:Window.MinWidth*$scale.M11)
            [ZilarWorkArea]::MinHeight=[int][Math]::Round($script:Window.MinHeight*$scale.M22)
            $source.AddHook([ZilarWorkArea]::Hook)
        } catch {}
    })
} catch {}
# The middle title button: one square to maximise, two overlapping squares to restore (vector shapes that follow the button colour).
function New-MaximizeIcon([bool]$Restore) {
    $canvas=New-Object Windows.Controls.Canvas
    $canvas.Width=10; $canvas.Height=10
    $shapes=if ($Restore) { @('M 2.5,0.5 L 9.5,0.5 L 9.5,7.5 L 7.5,7.5','M 0.5,2.5 L 7.5,2.5 L 7.5,9.5 L 0.5,9.5 Z') } else { @(,'M 0.5,0.5 L 9.5,0.5 L 9.5,9.5 L 0.5,9.5 Z') }
    foreach ($data in $shapes) {
        $path=New-Object Windows.Shapes.Path
        $path.Data=[Windows.Media.Geometry]::Parse($data)
        $path.StrokeThickness=1; $path.SnapsToDevicePixels=$true
        $binding=New-Object Windows.Data.Binding 'Foreground'
        $binding.RelativeSource=[Windows.Data.RelativeSource]::new([Windows.Data.RelativeSourceMode]::FindAncestor,[Windows.Controls.Button],1)
        [void]$path.SetBinding([Windows.Shapes.Shape]::StrokeProperty,$binding)
        [void]$canvas.Children.Add($path)
    }
    return $canvas
}
function Update-MaximizeIcon {
    try {
        $restore=($script:Window.WindowState -eq 'Maximized')
        $script:Controls.Maximize.Content=(New-MaximizeIcon $restore)
        $script:Controls.Maximize.ToolTip=$(if ($restore) {'Restore'} else {'Maximize'})
    } catch { [Diagnostics.Debug]::WriteLine($_.Exception.Message) }
}
Update-MaximizeIcon
$script:Window.Add_StateChanged({
    Update-MaximizeIcon
    $script:Window.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::ContextIdle,[Action]{ Fit-MaximizedWindow }) | Out-Null
})
$controls.Previous.Add_Click({ Flush-Ranges; [void](Send-UiAction navigate @{delta=-1}) })
$controls.Next.Add_Click({ Flush-Ranges; [void](Send-UiAction navigate @{delta=1}) })
$controls.BackPage.Add_Click({ [void](Send-UiAction thumbPage @{delta=-1}) })
$controls.NextPage.Add_Click({ [void](Send-UiAction thumbPage @{delta=1}) })
$controls.Refresh.Add_Click({ Flush-Ranges; [void](Send-UiAction refresh) })
$controls.Export.Add_Click({ Flush-Ranges; [void](Send-UiAction export) })
$controls.Stop.Add_Click({ [void](Send-UiAction stop) })
$controls.After.Add_Click({
    if ($script:ReferencePhoto) { Clear-Reference }
    # Back to the result at Fit size. The histogram stays open until its own button closes it.
    $script:Inspect.mode='after'; $script:Inspect.zoom='fit'
    Send-Inspection
})
$controls.Before.Add_Click({Set-InspectChoice mode before})
$controls.Split.Add_Click({Set-InspectChoice mode split})
$controls.Fit.Add_Click({Set-InspectChoice zoom fit})
$controls.Zoom50.Add_Click({Set-InspectChoice zoom z50})
$controls.Loupe.Add_Click({Set-InspectChoice zoom roi})
$controls.StockBar.Add_MouseLeftButtonDown({ Open-StockSection })
$controls.StockBar.Add_MouseEnter({ $script:Controls.StockBar.Background='#3A3A3A' })
$controls.StockBar.Add_MouseLeave({ $script:Controls.StockBar.Background='#2A2A2A' })
$controls.Chart.Add_MouseLeftButtonDown({ param($sender,$e) if ($e.ClickCount -eq 2) { $e.Handled=$true; Toggle-ScopeWidth } })
$controls.ScopeHist.Add_Click({Set-InspectChoice scope histogram; Follow-ScopeWidth})
$controls.ScopeWave.Add_Click({Set-InspectChoice scope waveform; Follow-ScopeWidth})
$controls.HistRgb.Add_Click({Set-InspectChoice hist rgb})
$controls.HistLuma.Add_Click({Set-InspectChoice hist luma})
$controls.Histogram.Add_Click({$script:ShowChart=!$script:ShowChart;Send-Inspection})
foreach ($name in @('Divider','RoiX','RoiY')) {
    $controls[$name].Add_ValueChanged({if (!$script:Applying) {$script:InspectTimer.Stop();$script:InspectTimer.Start()}})
}
# Double-click the photo (Fit view) to open the loupe at that spot; double-click again to go back to Fit.
# Drag it (50% / 100%) to move the crop.
$controls.Preview.Add_MouseLeftButtonDown({param($source,$e)
    if ($script:Eyedropper) {
        # Eyedropper: the click picks a colour of the original; it never pans or opens the loupe.
        $e.Handled=$true
        if (!$script:State.photoId -or !$source.Source -or $source.ActualWidth -le 0 -or $source.ActualHeight -le 0) { return }
        if ($script:ReferencePhoto) { Show-Notice 'End A/B compare to use the eyedropper.'; return }
        if ($script:Inspect.zoom -ne 'fit') { Show-Notice 'The eyedropper works in the Fit view.'; return }
        $point=$e.GetPosition($source)
        $script:SampleChannel=[string]$script:RecipeUi.channel
        Show-Notice 'Eyedropper: reading the original…'
        $script:PendingSample=[long](Send-UiAction pick @{x=[Math]::Max(0.0,[Math]::Min(1.0,$point.X/$source.ActualWidth));y=[Math]::Max(0.0,[Math]::Min(1.0,$point.Y/$source.ActualHeight))})
        return
    }
    $c=$script:Controls
    if (!$script:State.photoId -or $script:ReferencePhoto -or !$source.Source -or $source.ActualWidth -le 0 -or $source.ActualHeight -le 0) { return }
    if ($e.ClickCount -eq 2) {
        if ($script:Pan) { $script:Pan=$null;$source.ReleaseMouseCapture();$source.Cursor=$null }
        $source.RenderTransform=[Windows.Media.Transform]::Identity
        if ($script:Inspect.zoom -ne 'fit') { Set-InspectChoice zoom fit;$e.Handled=$true;return }
    } elseif ($script:Inspect.zoom -eq 'fit') {
        return
    }
    if ($script:Inspect.zoom -eq 'fit') {
        $point=$e.GetPosition($source)
        $script:Applying=$true
        try {
            $c.RoiX.Value=[Math]::Max(0,[Math]::Min(100,[Math]::Round(100*$point.X/$source.ActualWidth)))
            $c.RoiY.Value=[Math]::Max(0,[Math]::Min(100,[Math]::Round(100*$point.Y/$source.ActualHeight)))
        } finally { $script:Applying=$false }
        Set-InspectChoice zoom $script:LastNativeZoom
        $e.Handled=$true
        return
    }
    $native=Read-Member $script:State.inspection 'native'
    if (!$native -or @($native).Count -lt 2) { return }
    $script:Pan=@{start=$e.GetPosition($c.Stage);x=[double]$c.RoiX.Value;y=[double]$c.RoiY.Value;w=[double]@($native)[0];h=[double]@($native)[1];nx=[double]$c.RoiX.Value;ny=[double]$c.RoiY.Value;moved=$false}
    [void]$source.CaptureMouse()
    $source.Cursor=[Windows.Input.Cursors]::Hand
    $e.Handled=$true
})
$controls.Preview.Add_MouseMove({param($source,$e)
    $pan=$script:Pan
    if (!$pan -or $e.LeftButton -ne 'Pressed') { return }
    $now=$e.GetPosition($script:Controls.Stage)
    $dx=$now.X-$pan.start.X; $dy=$now.Y-$pan.start.Y
    # Pixels on screen to pixels of the photo: 1:1 at 100%, 2:1 at 50%.
    $factor=(Get-DpiScale)*$(if ($script:Inspect.zoom -eq 'z50') {2.0} else {1.0})
    $pan.nx=[Math]::Max(0,[Math]::Min(100,$pan.x-100*$dx*$factor/$pan.w))
    $pan.ny=[Math]::Max(0,[Math]::Min(100,$pan.y-100*$dy*$factor/$pan.h))
    $pan.moved=$true
    $source.RenderTransform=New-Object Windows.Media.TranslateTransform($dx,$dy)
})
$controls.Preview.Add_MouseLeftButtonUp({param($source,$e)
    $pan=$script:Pan
    if (!$pan) { return }
    $script:Pan=$null
    $source.ReleaseMouseCapture()
    $source.Cursor=$null
    if (!$pan.moved) { return }
    $script:Applying=$true
    try { $script:Controls.RoiX.Value=[Math]::Round($pan.nx);$script:Controls.RoiY.Value=[Math]::Round($pan.ny) } finally { $script:Applying=$false }
    Send-Inspection
})
$controls.Stage.Add_SizeChanged({Size-Preview;$script:ViewportTimer.Stop();$script:ViewportTimer.Start()})
# The strip shows as many thumbnails as fit (each takes 89 px: 85 wide plus 2 px either side) and, when at least 25 px of the next one
# would show, that one too, cut at the edge. The plugin loads 'slots' photos and turns the page by 'step' (the whole ones), so the
# cut one is the first of the next page.
$script:StripTimer=New-UiTimer 250 {
    $script:StripTimer.Stop()
    $view=$script:Controls.FilmstripScroll
    if ($view.ActualWidth -lt 100) { return }
    $whole=[int][Math]::Floor($view.ActualWidth/89)
    $step=[Math]::Max(5,[Math]::Min(29,$whole))
    $part=$(if ($step -eq $whole -and ($view.ActualWidth-$whole*89) -ge 27) {1} else {0})
    $key="$($step+$part)/$step"
    if ($key -eq $script:StripSlotsSent) { return }
    $script:StripSlotsSent=$key
    [void](Send-UiAction stripSlots @{slots=($step+$part);step=$step})
}
$controls.FilmstripScroll.Add_SizeChanged({$script:StripTimer.Stop();$script:StripTimer.Start()})
$controls.ReferenceLayer.Add_SizeChanged({Size-Reference})
$controls.ComparePosition.Add_ValueChanged({Size-Reference})
$controls.Pin.Add_Click({
    if ($script:ReferencePhoto) { Clear-Reference;return }
    if (!$script:State.canPin -or $script:Inspect.enabled -or !$controls.Preview.Source) { return }
    $script:ReferencePhoto=$script:State.photoId
    $script:ReferencePartner=$script:State.partnerId
    $controls.ReferenceImage.Source=$controls.Preview.Source
    $controls.Pin.Content='End A/B'
    $controls.ComparePosition.Value=50
    foreach ($element in @($controls.ReferenceLayer,$controls.ReferenceLine,$controls.CompareTools)) {
        $element.Visibility='Visible'
    }
    Size-Reference
})
$script:Window.Add_LocationChanged({$script:ViewportTimer.Stop();$script:ViewportTimer.Start()})
if ($script:Window.PSObject.Methods['add_DpiChanged']) {
    $script:Window.Add_DpiChanged({Size-Preview;Size-Reference;$script:ViewportTimer.Stop();$script:ViewportTimer.Start()})
}
$script:Window.Add_Closing({ Flush-Ranges })
# A slider or number box keeps the keyboard focus (and its frame) until something else takes it. A click on a bare area now lets go of it:
# the focus goes to the photo area, which also makes the arrow keys change photos again.
$script:Window.Add_PreviewMouseDown({param($source,$e)
    try {
        $held=[Windows.Input.Keyboard]::FocusedElement
        if (!($held -is [Windows.Controls.Slider] -or $held -is [Windows.Controls.TextBox])) { return }
        $el=$e.OriginalSource -as [Windows.DependencyObject]
        while ($el) {
            if ([object]::ReferenceEquals($el,$held)) { return }
            $el=$(if ($el -is [Windows.Media.Visual] -or $el -is [Windows.Media.Media3D.Visual3D]) {[Windows.Media.VisualTreeHelper]::GetParent($el)} else {[Windows.LogicalTreeHelper]::GetParent($el)})
        }
        $script:FocusHeld=$held
        $later={
            try {
                if ($script:FocusHeld -and [object]::ReferenceEquals([Windows.Input.Keyboard]::FocusedElement,$script:FocusHeld)) { [void]$script:Controls.Stage.Focus() }
            } catch { [Diagnostics.Debug]::WriteLine($_.Exception.Message) }
            $script:FocusHeld=$null
        }
        [void]$script:Window.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::Input,[Action]$later)
    } catch { [Diagnostics.Debug]::WriteLine($_.Exception.Message) }
})
$script:Window.Add_PreviewKeyDown({param($source,$e)
    if ($e.Key -eq 'Escape' -and $script:Eyedropper) { Set-Eyedropper $false; $e.Handled=$true; return }
    if ($e.Key -eq 'Z') {
        # Ctrl+Z undoes the last edit of this photo; Ctrl+Shift+Z redoes it.
        $modifiers=[int][Windows.Input.Keyboard]::Modifiers
        if (($modifiers -band 2) -and !($modifiers -band 1)) {
            $where=[Windows.Input.Keyboard]::FocusedElement
            if (Test-UndoOwnsKey $where) {
                $e.Handled=$true
                if ($where -is [Windows.Controls.TextBox] -or $where -is [Windows.Controls.ComboBox] -or $where -is [Windows.Controls.Primitives.RangeBase]) { [void]$script:Controls.Stage.Focus() }
                Invoke-Undo ([bool]($modifiers -band 4))
                return
            }
        }
    }
    $focus=[Windows.Input.Keyboard]::FocusedElement
    if ($focus -is [Windows.Controls.TextBox] -or $focus -is [Windows.Controls.ComboBox] -or $focus -is [Windows.Controls.Primitives.RangeBase]) { return }
    if ($e.Key -eq 'Left' -and $script:Controls.Previous.IsEnabled) {[void](Send-UiAction navigate @{delta=-1});$e.Handled=$true}
    if ($e.Key -eq 'Right' -and $script:Controls.Next.IsEnabled) {[void](Send-UiAction navigate @{delta=1});$e.Handled=$true}
    if ($e.Key -eq 'F5' -and $script:Controls.Refresh.IsEnabled) {[void](Send-UiAction refresh);$e.Handled=$true}
})
if ($script:QaMode) {
    if (!$SnapshotState) { throw 'SnapshotState is required for offscreen rendering.' }
    $state=ConvertFrom-Json ([IO.File]::ReadAllText($SnapshotState,[Text.Encoding]::UTF8))
    $root=$script:Window.Content
    $script:Window.Content=$null
    $size=[Windows.Size]::new(1220,780)
    $root.Measure($size);$root.Arrange([Windows.Rect]::new($size));$root.UpdateLayout()
    Apply-WorkspaceState $state
    $root.Measure($size);$root.Arrange([Windows.Rect]::new($size));$root.UpdateLayout()
    Size-Preview
    $root.UpdateLayout()
    $bitmap=[Windows.Media.Imaging.RenderTargetBitmap]::new(1220,780,96,96,[Windows.Media.PixelFormats]::Pbgra32)
    $bitmap.Render($root)
    $encoder=New-Object Windows.Media.Imaging.PngBitmapEncoder
    $encoder.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bitmap))
    $stream=[IO.File]::Create($SnapshotPath)
    try {$encoder.Save($stream)} finally {$stream.Dispose()}
} else {
    . (Join-Path $PSScriptRoot 'Transport.ps1')
    Initialize-WorkspaceTransport $Session $script:Window {param($state) Apply-WorkspaceState $state} {param($reply) On-WorkspaceReply $reply}
    $app.MainWindow=$script:Window
    $app.ShutdownMode='OnMainWindowClose'
    [void]$app.Run($script:Window)
}
