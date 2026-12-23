# Per-photo film recipe editors; all parameter changes go through Send-Edit.
function New-RecipeSelector($Panel, [string]$Caption, $Choices, [scriptblock]$Changed) {
    $row = New-FieldRow $Panel $Caption
    $box = New-Object Windows.Controls.ComboBox
    [Windows.Automation.AutomationProperties]::SetName($box,$Caption)
    Set-Choices $box (Make-Choices $Choices)
    $box.SelectedIndex = 0
    $box.Add_SelectionChanged($Changed)
    [void]$row.Children.Add($box)
    return $box
}

function Read-CurvePoints {
    $curves = Get-FieldValue $script:State 'options' 'curves' @{}
    $data = Read-Member $curves $script:RecipeUi.channel
    $points = New-Object Collections.ArrayList
    foreach ($point in $data) { [void]$points.Add([double[]]@($point[0],$point[1])) }
    if ($points.Count -lt 2) {
        $points.Clear()
        foreach ($p in (Get-CurveIdentity $script:RecipeUi.channel)) { [void]$points.Add([double[]]@($p[0],$p[1])) }
    }
    return ,$points
}

# What the two axes of a colour curve mean, so the point boxes show degrees and percent instead of the stored 0 to 1.
# yHalf is the value at the top and (negated) at the bottom of the curve; the middle of the curve is always 0.
function Get-CurveUnits([string]$Channel) {
    switch ($Channel) {
        'hue_hue' { return @{xMax=360.0;xName='Hue';xUnit='°';yHalf=60.0;yName='Hue shift';yUnit='°'
            xTip='The colour this point acts on, from 0 to 360 degrees: red is 0 (and 360), yellow 60, green 120, cyan 180, blue 240, magenta 300.'
            yTip='How far this colour is turned towards its neighbours, from -60 to +60 degrees. 0 = no change.'} }
        'hue_sat' { return @{xMax=360.0;xName='Hue';xUnit='°';yHalf=100.0;yName='Saturation';yUnit='%'
            xTip='The colour this point acts on, from 0 to 360 degrees: red is 0 (and 360), yellow 60, green 120, cyan 180, blue 240, magenta 300.'
            yTip='How colourful this colour becomes, from -100 % (grey) to +100 % (twice as colourful). 0 = no change.'} }
        'hue_lum' { return @{xMax=360.0;xName='Hue';xUnit='°';yHalf=100.0;yName='Brightness';yUnit='%'
            xTip='The colour this point acts on, from 0 to 360 degrees: red is 0 (and 360), yellow 60, green 120, cyan 180, blue 240, magenta 300.'
            yTip='How much lighter or darker this colour becomes, from -100 % to +100 % (a quarter of the full brightness range). 0 = no change.'} }
        'lum_sat' { return @{xMax=100.0;xName='Brightness';xUnit='%';yHalf=100.0;yName='Saturation';yUnit='%'
            xTip='The brightness this point acts on: 0 % is black, 100 % is white.'
            yTip='How colourful the picture becomes at this brightness, from -100 % (grey) to +100 % (twice as colourful). 0 = no change.'} }
        default { return $null }
    }
}

function Format-CurveValue([string]$Channel,[string]$Axis,[double]$Value) {
    $units=Get-CurveUnits $Channel
    if (!$units) { return $Value.ToString('0.####',[cultureinfo]::InvariantCulture) }
    $shown=if ($Axis -eq 'X') { $Value*$units.xMax } else { ($Value-0.5)*2*$units.yHalf }
    return $shown.ToString('0.##',[cultureinfo]::InvariantCulture)
}

function Convert-CurveInput([string]$Channel,[string]$Axis,[double]$Shown) {
    $units=Get-CurveUnits $Channel
    if (!$units) { return $Shown }
    if ($Axis -eq 'X') { return $Shown/$units.xMax }
    return 0.5+$Shown/(2*$units.yHalf)
}

function Get-PchipEdge([double]$H0,[double]$H1,[double]$D0,[double]$D1) {
    $value=((2*$H0+$H1)*$D0-$H0*$D1)/($H0+$H1)
    if ([Math]::Sign($value) -ne [Math]::Sign($D0)) { return 0.0 }
    if ([Math]::Sign($D0) -ne [Math]::Sign($D1) -and [Math]::Abs($value) -gt 3*[Math]::Abs($D0)) { return 3*$D0 }
    return $value
}

# The smooth line of a colour curve at Steps+1 evenly spaced x positions: a monotonic cubic (it never overshoots a point).
# The renderer (bridge/color_curves.py) uses the very same maths. A hue curve is periodic: red is both ends, so the two
# end points share one height and the line continues across the edge.
function Get-SmoothCurve($Points,[bool]$Periodic,[int]$Steps) {
    $count=$Points.Count
    $xs=New-Object 'Collections.Generic.List[double]'
    $ys=New-Object 'Collections.Generic.List[double]'
    $end=([double]$Points[0][1]+[double]$Points[$count-1][1])/2
    if ($Periodic) {
        for ($k=1;$k -lt $count-1;$k++) { $xs.Add([double]$Points[$k][0]-1); $ys.Add([double]$Points[$k][1]) }
    }
    for ($k=0;$k -lt $count;$k++) {
        $y=[double]$Points[$k][1]
        if ($Periodic -and ($k -eq 0 -or $k -eq $count-1)) { $y=$end }
        $xs.Add([double]$Points[$k][0]); $ys.Add($y)
    }
    if ($Periodic) {
        for ($k=1;$k -lt $count-1;$k++) { $xs.Add([double]$Points[$k][0]+1); $ys.Add([double]$Points[$k][1]) }
    }
    $m=$xs.Count
    $width=New-Object double[] ($m-1)
    $slope=New-Object double[] ($m-1)
    for ($k=0;$k -lt $m-1;$k++) {
        $width[$k]=$xs[$k+1]-$xs[$k]
        $slope[$k]=($ys[$k+1]-$ys[$k])/$width[$k]
    }
    $tangent=New-Object double[] $m
    if ($m -eq 2) {
        $tangent[0]=$slope[0]; $tangent[1]=$slope[0]
    } else {
        for ($k=1;$k -lt $m-1;$k++) {
            if ($slope[$k-1]*$slope[$k] -gt 0) {
                $w1=2*$width[$k]+$width[$k-1]
                $w2=$width[$k]+2*$width[$k-1]
                $tangent[$k]=($w1+$w2)/($w1/$slope[$k-1]+$w2/$slope[$k])
            }
        }
        $tangent[0]=Get-PchipEdge $width[0] $width[1] $slope[0] $slope[1]
        $tangent[$m-1]=Get-PchipEdge $width[$m-2] $width[$m-3] $slope[$m-2] $slope[$m-3]
    }
    $out=New-Object double[] ($Steps+1)
    $seg=0
    for ($n=0;$n -le $Steps;$n++) {
        $x=$n/$Steps
        while ($seg -lt $m-2 -and $xs[$seg+1] -le $x) { $seg++ }
        $span=$width[$seg]
        $t=($x-$xs[$seg])/$span
        $t2=$t*$t
        $t3=$t2*$t
        $value=(2*$t3-3*$t2+1)*$ys[$seg]+($t3-2*$t2+$t)*$span*$tangent[$seg]+(-2*$t3+3*$t2)*$ys[$seg+1]+($t3-$t2)*$span*$tangent[$seg+1]
        $out[$n]=[Math]::Max(0.0,[Math]::Min(1.0,$value))
    }
    return ,$out
}

function Save-RecipeCurve {
    $ui = $script:RecipeUi
    $all = Copy-Map (Get-FieldValue $script:State 'options' 'curves' @{})
    $all[$ui.channel] = $ui.points.ToArray()
    Send-Edit 'options' 'curves' $all
}

function Select-RecipePoint([int]$Index) {
    $ui = $script:RecipeUi
    $ui.index = [math]::Max(0,[math]::Min($ui.points.Count-1,$Index))
    Draw-RecipeCurve
}

# A tip on a curve control: set only when the text changes (setting it again while it is showing closes it) and kept for a
# minute instead of WPF's 5 seconds.
function Set-CurveTip($Element,$Text) {
    if (!$Element) { return }
    if ($Element.ToolTip -cne $Text) { $Element.ToolTip=$Text }
    try {
        [Windows.Controls.ToolTipService]::SetShowDuration($Element,60000)
        [Windows.Controls.ToolTipService]::SetInitialShowDelay($Element,500)
    } catch {}
}

function Draw-RecipeCurve {
    $ui = $script:RecipeUi
    $c = $ui.canvas
    $i = $ui.index
    $pt = $ui.points[$i]
    $colour = Test-ColourCurve $ui.channel
    $ui.pointLabel.Text = '{0} / {1}' -f ($i+1),$ui.points.Count
    if (!$ui.inputX.IsKeyboardFocused) { $ui.inputX.Text = (Format-CurveValue $ui.channel 'X' $pt[0]) }
    if (!$ui.inputY.IsKeyboardFocused) { $ui.inputY.Text = (Format-CurveValue $ui.channel 'Y' $pt[1]) }
    if ($ui.captionX) {
        # The point boxes are named after what they hold: Hue (°) and Saturation (%) on a colour curve, Point X / Point Y otherwise.
        $units = Get-CurveUnits $ui.channel
        $nameX = if ($units) { '{0} ({1})' -f $units.xName,$units.xUnit } else { 'Point X' }
        $nameY = if ($units) { '{0} ({1})' -f $units.yName,$units.yUnit } else { 'Point Y' }
        $ui.captionX.Text = $nameX
        $ui.captionY.Text = $nameY
        Set-CurveTip $ui.inputX $(if ($units) { $units.xTip } else { $null })
        Set-CurveTip $ui.inputY $(if ($units) { $units.yTip } else { $null })
        foreach ($pair in @(@($ui.stepX,$nameX),@($ui.stepY,$nameY))) {
            foreach ($b in $pair[0]) {
                $word = if ($b.Tag.dir -lt 0) { 'Smaller' } else { 'Larger' }
                $amount = if ($units) { '1 % of the graph' } else { '0.01' }
                Set-CurveTip $b ('{0} {1} by {2} (hold to repeat)' -f $word,$pair[1],$amount)
            }
        }
    }
    $interior = $i -gt 0 -and $i -lt $ui.points.Count-1
    $ui.inputX.IsEnabled = $interior
    $ui.remove.IsEnabled = $interior
    if ($ui.stepX) { foreach ($b in $ui.stepX) { $b.IsEnabled = $interior } }
    # The diagonal step only makes sense for a tone curve, whose "no change" line is the diagonal.
    if ($ui.stepD) { foreach ($b in $ui.stepD) { $b.IsEnabled = $interior -and !$colour } }
    $ui.previous.IsEnabled = $i -gt 0
    $ui.next.IsEnabled = $i -lt $ui.points.Count-1
    $w = $c.ActualWidth-14
    $h = $c.ActualHeight-14
    if ($w -lt 1 -or $h -lt 1) { return }
    $c.Children.Clear()
    for ($j=0; $j -le 4; $j++) {
        $sx = 7 + $w*$j/4
        $sy = 7 + $h*$j/4
        $v = New-Object Windows.Shapes.Line
        $v.X1=$sx; $v.X2=$sx; $v.Y1=7; $v.Y2=$h+7; $v.Stroke='#474747'
        $u = New-Object Windows.Shapes.Line
        $u.X1=7; $u.X2=$w+7; $u.Y1=$sy; $u.Y2=$sy
        # A colour curve has its "no change" line across the middle: a little brighter than the rest of the grid.
        $u.Stroke=$(if ($colour -and $j -eq 2) { '#707070' } else { '#474747' })
        [void]$c.Children.Add($v)
        [void]$c.Children.Add($u)
    }
    if ($colour) {
        # Thin strip along the bottom edge: the hues the horizontal axis runs through (or dark to light for Lum vs Sat).
        $bar = New-Object Windows.Shapes.Rectangle
        $bar.Width=$w; $bar.Height=4; $bar.Opacity=0.85
        $brush = New-Object Windows.Media.LinearGradientBrush
        $brush.StartPoint=[Windows.Point]::new(0,0); $brush.EndPoint=[Windows.Point]::new(1,0)
        $stops = if (Test-PeriodicCurve $ui.channel) { @('#CC4B4B','#C9C24E','#4EBF5E','#4EBFC9','#4E69CC','#C04EC0','#CC4B4B') } else { @('#141414','#E6E6E6') }
        for ($k=0; $k -lt $stops.Count; $k++) {
            $stop = New-Object Windows.Media.GradientStop
            $stop.Color = [Windows.Media.Color][Windows.Media.ColorConverter]::ConvertFromString($stops[$k])
            $stop.Offset = $k/($stops.Count-1)
            $brush.GradientStops.Add($stop)
        }
        $bar.Fill=$brush
        [Windows.Controls.Canvas]::SetLeft($bar,7)
        [Windows.Controls.Canvas]::SetTop($bar,$h+9)
        [void]$c.Children.Add($bar)
    }
    $colors = @{rgb='#E9E9E9';luma='#CACACA';red='#F28F8D';green='#8FCC97';blue='#99BAF5';
        hue_hue='#E9E9E9';hue_sat='#E9E9E9';hue_lum='#E9E9E9';lum_sat='#E9E9E9'}
    $line = New-Object Windows.Shapes.Polyline
    $line.Stroke=$colors[$ui.channel]; $line.StrokeThickness=2
    if ($colour) {
        $steps=96
        $heights=Get-SmoothCurve $ui.points (Test-PeriodicCurve $ui.channel) $steps
        for ($k=0; $k -le $steps; $k++) {
            $line.Points.Add([Windows.Point]::new((7+$w*$k/$steps),(7+(1-$heights[$k])*$h)))
        }
    } else {
        foreach ($p in $ui.points) {
            $line.Points.Add([Windows.Point]::new((7+$p[0]*$w),(7+(1-$p[1])*$h)))
        }
    }
    [void]$c.Children.Add($line)
    for ($n=0; $n -lt $ui.points.Count; $n++) {
        $p=$ui.points[$n]
        $dot=New-Object Windows.Shapes.Ellipse
        $dot.Width=9; $dot.Height=9; $dot.Stroke=$colors[$ui.channel]; $dot.StrokeThickness=1.5
        $dot.Fill=if ($n -eq $i) { $colors[$ui.channel] } else { '#262626' }
        [Windows.Controls.Canvas]::SetLeft($dot,7+$p[0]*$w-4.5)
        [Windows.Controls.Canvas]::SetTop($dot,7+(1-$p[1])*$h-4.5)
        [void]$c.Children.Add($dot)
    }
}

function Move-RecipePoint([double]$X,[double]$Y) {
    $ui=$script:RecipeUi
    $i=$ui.index
    if ($i -eq 0) { $X=0 }
    elseif ($i -eq $ui.points.Count-1) { $X=1 }
    else {
        $X=[math]::Max($ui.points[$i-1][0]+.0001,[math]::Min($ui.points[$i+1][0]-.0001,$X))
    }
    $coords=[double[]]@([math]::Round($X,5),[math]::Round([math]::Max(0.0,[math]::Min(1.0,$Y)),5))
    if ($ui.dragging -and ($ui.points[$i][0] -ne $coords[0] -or $ui.points[$i][1] -ne $coords[1])) { $ui.dragEdited=$true }
    $ui.points[$i]=$coords
    if ((Test-PeriodicCurve $ui.channel) -and ($i -eq 0 -or $i -eq $ui.points.Count-1)) {
        # Red is both ends of a hue curve, so they move together; otherwise the curve would jump at red.
        $twin=$(if ($i -eq 0) { $ui.points.Count-1 } else { 0 })
        $ui.points[$twin]=[double[]]@($ui.points[$twin][0],$coords[1])
    }
    Draw-RecipeCurve
}

function Get-CurveOrigins {
    # Where each point of the current photo/channel was created (null = unknown: falls back to the diagonal).
    $ui=$script:RecipeUi
    if (!$ui.origins) { $ui.origins=@{} }
    $key='{0}|{1}' -f $script:State.photoId,$ui.channel
    $list=$ui.origins[$key]
    if ($null -eq $list -or $list.Count -ne $ui.points.Count) {
        $list=New-Object Collections.ArrayList
        foreach ($p in $ui.points) { [void]$list.Add($null) }
        $ui.origins[$key]=$list
    }
    return ,$list
}

function Insert-RecipePoint([double]$X,[double]$Y) {
    $ui=$script:RecipeUi
    if ($ui.points.Count -ge 256 -or $X -le 0 -or $X -ge 1) { return $false }
    $i=1
    while ($i -lt $ui.points.Count -and $ui.points[$i][0] -lt $X) { $i++ }
    if ($X-$ui.points[$i-1][0] -lt .0002 -or $ui.points[$i][0]-$X -lt .0002) { return $false }
    $origins=Get-CurveOrigins
    $ui.points.Insert($i,[double[]]@($X,$Y))
    $origins.Insert($i,$null)
    $ui.index=$i
    Move-RecipePoint $X $Y
    $origins[$i]=[double[]]@($ui.points[$i][0],$ui.points[$i][1])
    return $true
}

function Step-RecipePoint([string]$Axis,[int]$Direction) {
    # Arrow buttons next to Point X / Point Y: one step of 0.01. The preview recalculates after a short pause.
    $ui=$script:RecipeUi
    if ($script:Applying -or !$ui.points -or $ui.dragging) { return }
    $pt=$ui.points[$ui.index]
    $interior = $ui.index -gt 0 -and $ui.index -lt $ui.points.Count-1
    if ($Axis -eq 'D') {
        # Along the falling diagonal: -1 = up and left, +1 = down and right. Both axes stop as soon as one hits its limit,
        # so the point stays on that line.
        if (!$interior -or (Test-ColourCurve $ui.channel)) { return }
        $prev=$ui.points[$ui.index-1]; $next=$ui.points[$ui.index+1]
        if ($Direction -gt 0) { $room=[math]::Min($next[0]-0.0001-$pt[0],$pt[1]) }
        else { $room=[math]::Min($pt[0]-($prev[0]+0.0001),1.0-$pt[1]) }
        $d=[math]::Min(0.01,$room)
        if ($d -le 0) { return }
        Move-RecipePoint ($pt[0]+$Direction*$d) ($pt[1]-$Direction*$d)
    } elseif ($Axis -eq 'X') {
        if (!$interior) { return }
        Move-RecipePoint ($pt[0]+$Direction*0.01) $pt[1]
    } else {
        Move-RecipePoint $pt[0] ($pt[1]+$Direction*0.01)
    }
    $ui.stepPending=$true
    $ui.stepPhoto=[string]$script:State.photoId
    $ui.stepChannel=$ui.channel
    if (!$ui.stepTimer) {
        $t=New-Object Windows.Threading.DispatcherTimer
        $t.Interval=[TimeSpan]::FromMilliseconds(300)
        $t.Add_Tick({
            $script:RecipeUi.stepTimer.Stop()
            $u=$script:RecipeUi
            if ($u.stepPending -and $u.stepPhoto -ceq [string]$script:State.photoId -and $u.stepChannel -ceq $u.channel) { Save-RecipeCurve }
            $u.stepPending=$false
        })
        $ui.stepTimer=$t
    }
    $ui.stepTimer.Stop(); $ui.stepTimer.Start()
}

function Add-StepButtons($Row,[string]$Axis) {
    # Holding the button repeats the step: first after 350 ms, then about 20 times a second.
    $ui=$script:RecipeUi
    $made=@()
    $marks=switch ($Axis) { 'Y' { @('down','up') } 'D' { @('diagul','diagdr') } default { @('left','right') } }
    $what=if ($Axis -eq 'D') { 'Point X and Y together' } else { 'Point '+$Axis }
    foreach ($d in @(@($marks[0],-1,'Smaller'),@($marks[1],1,'Larger'))) {
        $b=New-Object Windows.Controls.Button
        $b.Content=(New-ArrowIcon $d[0]); $b.Width=22; $b.Margin='0,0,3,0'; $b.Padding='0'
        $b.Tag=@{axis=$Axis;dir=[int]$d[1]}
        $b.ToolTip=if ($Axis -eq 'D') { 'Move the point {0} along the diagonal by 0.01 (hold to repeat)' -f $(if ($d[1] -lt 0) { 'up and left' } else { 'down and right' }) } else { '{0} {1} by 0.01 (hold to repeat)' -f $d[2],$what }
        [Windows.Automation.AutomationProperties]::SetName($b,('{0} {1}' -f $d[2],$what))
        $b.Focusable=$false
        $timer=New-Object Windows.Threading.DispatcherTimer
        $timer.Interval=[TimeSpan]::FromMilliseconds(350)
        $b.Tag.timer=$timer
        $timer.Tag=$b
        $timer.Add_Tick({param($sender,$e)
            $sender.Interval=[TimeSpan]::FromMilliseconds(50)
            Step-RecipePoint $sender.Tag.Tag.axis $sender.Tag.Tag.dir
        })
        $b.Add_PreviewMouseLeftButtonDown({param($source,$e)
            $source.Tag.timer.Interval=[TimeSpan]::FromMilliseconds(350)
            Step-RecipePoint $source.Tag.axis $source.Tag.dir
            $source.Tag.timer.Start()
        })
        $b.Add_PreviewMouseLeftButtonUp({param($source,$e) $source.Tag.timer.Stop() })
        $b.Add_MouseLeave({param($source,$e) $source.Tag.timer.Stop() })
        $b.Add_LostMouseCapture({param($source,$e) $source.Tag.timer.Stop() })
        $b.Add_Click({param($source,$e) $e.Handled=$true })
        [void]$Row.Children.Add($b)
        $made+=$b
    }
    $ui['step'+$Axis]=$made
}

function Submit-RecipeCoordinate {
    $ui=$script:RecipeUi
    if ($script:Applying -or !$ui.points) { return }
    $x=0.0; $y=0.0
    $okX=[double]::TryParse($ui.inputX.Text,[Globalization.NumberStyles]::Float,[cultureinfo]::InvariantCulture,[ref]$x)
    $okY=[double]::TryParse($ui.inputY.Text,[Globalization.NumberStyles]::Float,[cultureinfo]::InvariantCulture,[ref]$y)
    if ($okX -and $okY) {
        $old = $ui.points[$ui.index]
        # A box left as it was shown keeps the exact stored value, so merely clicking in and out never moves a point.
        $keepX = (Test-ColourCurve $ui.channel) -and ($ui.inputX.Text -ceq (Format-CurveValue $ui.channel 'X' $old[0]))
        $keepY = (Test-ColourCurve $ui.channel) -and ($ui.inputY.Text -ceq (Format-CurveValue $ui.channel 'Y' $old[1]))
        $x = if ($keepX) { [double]$old[0] } else { Convert-CurveInput $ui.channel 'X' $x }
        $y = if ($keepY) { [double]$old[1] } else { Convert-CurveInput $ui.channel 'Y' $y }
        if ($x -ge 0 -and $x -le 1 -and $y -ge 0 -and $y -le 1) {
            if ($old[0] -ne $x -or $old[1] -ne $y) { Move-RecipePoint $x $y; Save-RecipeCurve }
        }
    }
    Draw-RecipeCurve
}

# Eyedropper: click the photo (Fit view) and the selected curve gets a point where that spot sits on it. The colour is read
# from the original photo (the one the Original button shows), so the point does not depend on the curves already edited.
# The original is before the film: the point is a close reference, and you finish it by dragging.
# The eyedropper drawing, shared by the button and the mouse pointer: a slim dropper: dark rubber bulb and collar, a solid white tube, tip at the lower left. Both are pictures stored here: the cursor as 32 x 32 raw pixels
# (premultiplied BGRA), the button icon as a 64 x 64 PNG that is shown at 18 x 18.
$script:EyedropperCursorPixels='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AAAAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACAgICAwAAAAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=='
$script:EyedropperIconPng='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'

function New-EyedropperIcon {
    try {
        $stream=New-Object IO.MemoryStream (,[Convert]::FromBase64String($script:EyedropperIconPng))
        $bitmap=New-Object Windows.Media.Imaging.BitmapImage
        $bitmap.BeginInit(); $bitmap.CacheOption='OnLoad'; $bitmap.StreamSource=$stream; $bitmap.EndInit(); $bitmap.Freeze()
        $image=New-Object Windows.Controls.Image
        $image.Source=$bitmap; $image.Width=18; $image.Height=18
        [Windows.Media.RenderOptions]::SetBitmapScalingMode($image,'HighQuality')
        return $image
    } catch { return $null }
}

# The mouse pointer over the photo while the eyedropper is on, built in memory as a 32 x 32 cursor. The hot spot (the pixel
# that is read) is the tip, at the lower left. If anything goes wrong while building it, the plain cross is used instead.
function New-EyedropperCursor {
    try {
        $pixels=[Convert]::FromBase64String($script:EyedropperCursorPixels)
        $stream=New-Object IO.MemoryStream
        $writer=New-Object IO.BinaryWriter($stream)
        $imageSize=40+4096+128
        $writer.Write([uint16]0); $writer.Write([uint16]2); $writer.Write([uint16]1)
        $writer.Write([byte]32); $writer.Write([byte]32); $writer.Write([byte]0); $writer.Write([byte]0)
        $writer.Write([uint16]5); $writer.Write([uint16]27)
        $writer.Write([uint32]$imageSize); $writer.Write([uint32]22)
        $writer.Write([uint32]40); $writer.Write([int32]32); $writer.Write([int32]64)
        $writer.Write([uint16]1); $writer.Write([uint16]32); $writer.Write([uint32]0); $writer.Write([uint32]($imageSize-40))
        $writer.Write([int32]0); $writer.Write([int32]0); $writer.Write([uint32]0); $writer.Write([uint32]0)
        for ($row=31;$row -ge 0;$row--) { $writer.Write($pixels,$row*128,128) }
        $writer.Write((New-Object byte[] 128),0,128)
        $writer.Flush()
        $stream.Position=0
        return (New-Object Windows.Input.Cursor($stream))
    } catch { return [Windows.Input.Cursors]::Cross }
}

function Set-Eyedropper([bool]$On) {
    $ui=$script:RecipeUi
    $script:Eyedropper=$On
    if ($ui.eyedropper) {
        if ($On) { $ui.eyedropper.Background='#4D4D4D' } else { $ui.eyedropper.ClearValue([Windows.Controls.Control]::BackgroundProperty) }
    }
    if ($On -and !$script:EyedropperCursor) { $script:EyedropperCursor=New-EyedropperCursor }
    $script:Controls.Preview.Cursor=$(if ($On) { $script:EyedropperCursor } else { $null })
    # Start preparing the original now, so the first click does not wait for it.
    if ($On -and $script:State.photoId) { [void](Send-UiAction pickReady @{}) }
}

function Get-CurveValueAt([double]$X) {
    $ui=$script:RecipeUi
    $pts=$ui.points
    if (Test-ColourCurve $ui.channel) {
        $grid=Get-SmoothCurve $pts (Test-PeriodicCurve $ui.channel) 1024
        $p=[Math]::Max(0.0,[Math]::Min(1.0,$X))*1024
        $i=[Math]::Min([int][Math]::Floor($p),1023)
        return [double]($grid[$i]+($grid[$i+1]-$grid[$i])*($p-$i))
    }
    for ($k=1;$k -lt $pts.Count;$k++) {
        if ($X -le $pts[$k][0] -or $k -eq $pts.Count-1) {
            $span=$pts[$k][0]-$pts[$k-1][0]
            if ($span -le 0) { return [double]$pts[$k][1] }
            return [double]($pts[$k-1][1]+($pts[$k][1]-$pts[$k-1][1])*[Math]::Max(0.0,[Math]::Min(1.0,($X-$pts[$k-1][0])/$span)))
        }
    }
    return $X
}

function Add-SampledPoint($Sample,[string]$Channel) {
    $ui=$script:RecipeUi
    if ($null -eq $Sample -or $null -eq $Sample.luma -or $Channel -cne $ui.channel) { return }
    switch ($Channel) {
        'red' { $x=[double]$Sample.r }
        'green' { $x=[double]$Sample.g }
        'blue' { $x=[double]$Sample.b }
        { $_ -in 'hue_hue','hue_sat','hue_lum' } {
            if ([double]$Sample.chroma -lt .1) { Show-Notice 'That spot is almost grey: it has no hue for this curve to act on.'; return }
            $x=[double]$Sample.hue
        }
        default { $x=[double]$Sample.luma }
    }
    $x=[Math]::Round([Math]::Max(0.0,[Math]::Min(1.0,$x)),5)
    # A point already close to that spot is selected instead of adding another next to it.
    $nearest=-1; $best=.01
    for ($k=0;$k -lt $ui.points.Count;$k++) {
        $d=[Math]::Abs($ui.points[$k][0]-$x)
        if ($d -lt $best) { $best=$d; $nearest=$k }
    }
    if ($nearest -ge 0) { Select-RecipePoint $nearest; Show-Notice 'There is already a point here: selected it.'; return }
    $y=[Math]::Round((Get-CurveValueAt $x),5)
    if (Insert-RecipePoint $x $y) {
        Save-RecipeCurve
        Show-Notice ('Point added at {0}{1}.' -f (Format-CurveValue $Channel 'X' $x),$(if (Get-CurveUnits $Channel) { (Get-CurveUnits $Channel).xUnit } else { '' }))
    }
}

function Initialize-RecipeCurve($Parent) {
    $ui=$script:RecipeUi
    $ui.channelBox=New-RecipeSelector $Parent 'Curve' @(@('rgb','RGB'),@('luma','Luma'),@('red','Red'),@('green','Green'),@('blue','Blue'),
        @('hue_hue','Hue vs Hue'),@('hue_sat','Hue vs Sat'),@('hue_lum','Hue vs Lum'),@('lum_sat','Lum vs Sat')) {
        param($source,$e)
        if ($null -eq $source.SelectedItem) { return }
        $script:RecipeUi.channel=$source.SelectedItem.Tag
        Set-CurveTip $source (Get-CurveTip $script:RecipeUi.channel)
        $script:RecipeUi.points=Read-CurvePoints
        Select-RecipePoint 0
    }
    Set-CurveTip $ui.channelBox (Get-CurveTip 'rgb')
    # The eyedropper sits at the right end of the curve selector row.
    $row=$ui.channelBox.Parent
    [void]$row.Children.Remove($ui.channelBox)
    $drop=New-Object Windows.Controls.Button
    $drop.Width=30; $drop.Margin='6,0,0,0'; $drop.Padding='0'
    # No keyboard-focus outline: it stayed on the button after the eyedropper was turned off.
    $drop.Focusable=$false; $drop.FocusVisualStyle=$null
    $icon=New-EyedropperIcon
    if (!$icon) { $icon='Pick' }
    $drop.Content=$icon
    $dropTip='Eyedropper: click the photo (Fit view) to add a point at that spot on the selected curve. It reads the original photo, before the film, so the point is a close reference: drag it to finish. Click again or press Esc to turn it off.'
    Set-CurveTip $drop $dropTip
    [Windows.Automation.AutomationProperties]::SetName($drop,'Eyedropper')
    $drop.Add_Click({ Set-Eyedropper (!$script:Eyedropper) })
    [System.Windows.Controls.DockPanel]::SetDock($drop,'Right')
    [void]$row.Children.Add($drop)
    [void]$row.Children.Add($ui.channelBox)
    $ui.eyedropper=$drop
    $c=New-Object Windows.Controls.Canvas
    $c.Height=142; $c.Margin='0,5,0,5'; $c.Background='#1B1B1B'; $c.ClipToBounds=$true  # same dark as the scopes' plot
    $c.Focusable=$true
    [Windows.Automation.AutomationProperties]::SetName($c,'Curve control point')
    $ui.canvas=$c
    [void]$Parent.Children.Add($c)
    $tools=New-Object Windows.Controls.WrapPanel
    [void]$Parent.Children.Add($tools)
    $ui.previous=Add-PanelButton $tools '' { Select-RecipePoint ($script:RecipeUi.index-1) }
    $ui.previous.Content=(New-ArrowIcon 'left')
    $ui.previous.ToolTip='Previous control point'
    $ui.pointLabel=Add-PanelText $tools ''
    # The row must stay exactly as long as it always was (the right arrow ends where "Reset curve" below it ends), which
    # means 4 px of space in total around the counter. Every button has 4 px on its right only, so the left arrow gives
    # up 2 of them: 2 px on each side of the counter, centred, and the same total length.
    $ui.previous.Margin='0,3,2,2'
    $ui.pointLabel.Margin='0,3,2,4'
    $ui.pointLabel.TextWrapping='NoWrap'
    $ui.next=Add-PanelButton $tools '' { Select-RecipePoint ($script:RecipeUi.index+1) }
    $ui.next.Content=(New-ArrowIcon 'right')
    $ui.next.ToolTip='Next control point'
    [void](Add-PanelButton $tools 'Add point' {
        $u=$script:RecipeUi
        $i=[math]::Min($u.index,$u.points.Count-2)
        $x=($u.points[$i][0]+$u.points[$i+1][0])/2
        $y=($u.points[$i][1]+$u.points[$i+1][1])/2
        if (Insert-RecipePoint $x $y) { Save-RecipeCurve }
    })
    $ui.remove=Add-PanelButton $tools 'Remove point' {
        $u=$script:RecipeUi
        if ($u.index -gt 0 -and $u.index -lt $u.points.Count-1) {
            $o=Get-CurveOrigins
            $o.RemoveAt($u.index)
            $u.points.RemoveAt($u.index)
            Select-RecipePoint ($u.index-1)
            Save-RecipeCurve
        }
    }
    [void](Add-PanelButton $tools 'Reset curve' {
        $u=$script:RecipeUi
        $u.points.Clear()
        foreach ($p in (Get-CurveIdentity $u.channel)) { [void]$u.points.Add([double[]]@($p[0],$p[1])) }
        Select-RecipePoint 0
        Save-RecipeCurve
    })
    foreach ($k in 'X','Y') {
        $row=New-FieldRow $Parent ('Point '+$k)
        $ui['caption'+$k]=$row.Children[0]
        Add-StepButtons $row $k
        $box=New-Object Windows.Controls.TextBox
        $ui['input'+$k]=$box
        $box.TextAlignment='Right'
        [Windows.Automation.AutomationProperties]::SetName($box,('Point '+$k))
        $box.Add_LostKeyboardFocus({ Submit-RecipeCoordinate })
        $box.Add_PreviewKeyDown({param($source,$e) if ($e.Key -eq 'Return') {
            $e.Handled=$true
            [void]$script:RecipeUi.canvas.Focus()
        }})
        [void]$row.Children.Add($box)
    }
    $diag=New-FieldRow $Parent 'Diagonal'
    Add-StepButtons $diag 'D'
    [void]$diag.Children.Add((New-Object Windows.Controls.TextBlock))
    $c.Add_SizeChanged({ Draw-RecipeCurve })
    $c.Add_MouseLeftButtonDown({param($source,$e)
        $pos=$e.GetPosition($source)
        $u=$script:RecipeUi
        $w=$source.ActualWidth-14; $h=$source.ActualHeight-14
        if ($w -lt 1 -or $h -lt 1) { return }
        $dist=100.; $nearest=-1
        for ($i=0; $i -lt $u.points.Count; $i++) {
            $dx=$pos.X-(7+$u.points[$i][0]*$w); $dy=$pos.Y-(7+(1-$u.points[$i][1])*$h)
            $test=$dx*$dx+$dy*$dy
            if ($test -lt $dist) { $dist=$test; $nearest=$i }
        }
        if ($nearest -ge 0 -and $e.ClickCount -eq 2 -and !$u.justInserted) {
            # Double-click on a point: back to where it was created (diagonal if unknown); the point is kept.
            Select-RecipePoint $nearest
            $pt=$u.points[$nearest]
            $o=(Get-CurveOrigins)[$nearest]
            if ($null -eq $o) { $o=[double[]]@($pt[0],$(if (Test-ColourCurve $u.channel) { 0.5 } else { $pt[0] })) }
            if ([Math]::Abs($pt[0]-$o[0]) -gt 1e-9 -or [Math]::Abs($pt[1]-$o[1]) -gt 1e-9) {
                Move-RecipePoint $o[0] $o[1]
                Save-RecipeCurve
            }
            $e.Handled=$true
            return
        }
        if ($nearest -ge 0) { Select-RecipePoint $nearest }
        elseif (!(Insert-RecipePoint (($pos.X-7)/$w) (1-($pos.Y-7)/$h))) { return }
        $u.dragEdited=($nearest -lt 0)
        $u.justInserted=($nearest -lt 0)
        $u.anchored=$false
        $u.dragging=$true
        $u.dragPhoto=[string]$script:State.photoId
        [void]$source.Focus(); [void]$source.CaptureMouse()
        $e.Handled=$true
    })
    $c.Add_MouseMove({param($source,$e)
        if (!$script:RecipeUi.dragging -or $e.LeftButton -ne 'Pressed') { return }
        $pos=$e.GetPosition($source)
        $u=$script:RecipeUi
        $w=$source.ActualWidth-14; $h=$source.ActualHeight-14
        $fine=[Windows.Input.Keyboard]::IsKeyDown('LeftCtrl') -or [Windows.Input.Keyboard]::IsKeyDown('RightCtrl')
        if ($fine -or $u.anchored) {
            # Ctrl = fine control: the point moves 10 times slower than the mouse. The reference is re-set whenever
            # Ctrl is pressed or released, so the point never jumps.
            if (!$u.anchored -or $fine -ne $u.lastFine) {
                $cur=$u.points[$u.index]
                $u.anchored=$true; $u.lastFine=$fine; $u.anchorMouse=$pos; $u.anchorPoint=[double[]]@($cur[0],$cur[1])
            }
            $scale=if ($fine) { 0.1 } else { 1.0 }
            Move-RecipePoint ($u.anchorPoint[0]+(($pos.X-$u.anchorMouse.X)/$w)*$scale) ($u.anchorPoint[1]-(($pos.Y-$u.anchorMouse.Y)/$h)*$scale)
        } else {
            Move-RecipePoint (($pos.X-7)/$w) (1-($pos.Y-7)/$h)
        }
    })
    $c.Add_MouseLeftButtonUp({param($source,$e)
        if ($script:RecipeUi.dragging) {
            $script:RecipeUi.dragging=$false
            if ($script:RecipeUi.dragEdited -and $script:RecipeUi.dragPhoto -ceq [string]$script:State.photoId) { Save-RecipeCurve }
            $source.ReleaseMouseCapture()
            $e.Handled=$true
        }
    })
    $c.Add_LostMouseCapture({ if ($script:RecipeUi.dragging) {
        $script:RecipeUi.dragging=$false; $script:RecipeUi.points=Read-CurvePoints; Select-RecipePoint 0
    }})
    # Every tip of this section stays for a minute, not WPF's 5 seconds.
    foreach ($element in @($tools.Children)+@($ui.stepD)+@($ui.stepX)+@($ui.stepY)) {
        if ($element -and $element.ToolTip) { Set-CurveTip $element $element.ToolTip }
    }
}

function Sync-RecipeZone {
    $ui=$script:RecipeUi
    $all=Get-FieldValue $script:State 'options' 'zones' @{}
    $zone=Read-Member $all $ui.zone @{}
    $was=$script:Applying
    $script:Applying=$true
    try {
        foreach ($f in $ui.zoneFields) {
            $value=[double](Read-Member $zone $f.key $f.default)
            if ($f.control.IsMouseCaptureWithin -or $f.number.IsKeyboardFocusWithin -or
                $script:RangeQueue.ContainsKey("local/$($f.key)")) { continue }
            $f.control.Value=$value
            if (!$f.number.IsKeyboardFocused) { $f.number.Text=$value.ToString('0.###',[cultureinfo]::InvariantCulture) }
        }
    } finally { $script:Applying=$was }
}

function Set-RecipeZone([string]$Key,[double]$Value) {
    $all=Copy-Map (Get-FieldValue $script:State 'options' 'zones' @{})
    $zone=Copy-Map (Read-Member $all $script:RecipeUi.zone @{})
    $zone[$Key]=$Value
    $all[$script:RecipeUi.zone]=$zone
    Send-Edit 'options' 'zones' $all
}

# Colour mixer: eight colours, each with Hue, Saturation and Luminance sliders from -100 to 100.
$script:MixerColors=@('red','orange','yellow','green','aqua','blue','purple','magenta')
$script:MixerKeys=@{mixHue='hue';mixSaturation='saturation';mixLuminance='luminance'}
$script:MixerTitles=@{red='Red';orange='Orange';yellow='Yellow';green='Green';aqua='Aqua';blue='Blue';purple='Purple';magenta='Magenta'}
function Sync-RecipeMixer {
    $ui=$script:RecipeUi
    if (!$ui.mixerFields) { return }
    $all=Get-FieldValue $script:State 'options' 'mixer' @{}
    $color=Read-Member $all $ui.color @{}
    # A dot after the name of every color that has a slider moved, so nothing stays changed out of sight.
    if ($ui.mixerBox) {
        foreach ($item in @($ui.mixerBox.Items)) {
            $name=[string]$item.Tag
            $text=$script:MixerTitles[$name]+$(if (Test-MixerColorEdited (Read-Member $all $name)) { ' •' } else { '' })
            if ([string]$item.Content -cne $text) { $item.Content=$text }
        }
    }
    $was=$script:Applying
    $script:Applying=$true
    try {
        foreach ($f in $ui.mixerFields) {
            $value=[double](Read-Member $color $script:MixerKeys[$f.key] $f.default)
            if ($f.control.IsMouseCaptureWithin -or $f.number.IsKeyboardFocusWithin -or
                $script:RangeQueue.ContainsKey("local/$($f.key)")) { continue }
            $f.control.Value=$value
            if (!$f.number.IsKeyboardFocused) { $f.number.Text=$value.ToString('0.###',[cultureinfo]::InvariantCulture) }
        }
    } finally { $script:Applying=$was }
}

function Set-RecipeMixer([string]$Key,[double]$Value) {
    $all=Copy-Map (Get-FieldValue $script:State 'options' 'mixer' @{})
    $color=Copy-Map (Read-Member $all $script:RecipeUi.color @{})
    $color[$script:MixerKeys[$Key]]=$Value
    $all[$script:RecipeUi.color]=$color
    Send-Edit 'options' 'mixer' $all
}

function Test-MixerColorEdited($Color) {
    if (!$Color) { return $false }
    foreach ($key in 'hue','saturation','luminance') {
        if ([Math]::Abs([double](Read-Member $Color $key 0)) -gt 1e-9) { return $true }
    }
    return $false
}

function Reset-RecipeMixer([string]$Only='') {
    # Every colour, or only the one named.
    $mixer=Get-FieldValue $script:State 'options' 'mixer' @{}
    $names=if ($Only) { @($Only) } else { $script:MixerColors }
    $edited=$false
    foreach ($name in $names) { if (Test-MixerColorEdited (Read-Member $mixer $name)) { $edited=$true } }
    if (!$edited) { return }
    $all=Copy-Map $mixer
    foreach ($name in $names) { $all[$name]=@{hue=0.0;saturation=0.0;luminance=0.0} }
    Send-Edit 'options' 'mixer' $all
}

function Reset-RecipeCurves {
    $curves=Get-FieldValue $script:State 'options' 'curves' @{}
    $edited=$false
    foreach ($name in $script:CurveNames) {
        if (Test-CurveEdited (Read-Member $curves $name) $name) { $edited=$true }
    }
    if (!$edited) { return }
    $all=@{}
    foreach ($name in $script:CurveNames) { $all[$name]=(Get-CurveIdentity $name) }
    Send-Edit 'options' 'curves' $all
}

function Reset-RecipeZones {
    $zones=Get-FieldValue $script:State 'options' 'zones' @{}
    $edited=$false
    foreach ($name in 'master','shadows','midtones','highlights') {
        $zone=Read-Member $zones $name
        if ($zone) {
            foreach ($key in 'hue','saturation','luminance') {
                if ([Math]::Abs([double](Read-Member $zone $key 0)) -gt 1e-9) { $edited=$true }
            }
        }
    }
    if (!$edited) { return }
    $all=@{}
    foreach ($name in 'master','shadows','midtones','highlights') { $all[$name]=@{hue=0.0;saturation=0.0;luminance=0.0} }
    Send-Edit 'options' 'zones' $all
}

function New-RecipeGroup($Parent,[string]$Title) {
    # A collapsed group inside a section. Its fields belong to the section, so "Reset section" puts them back too.
    $body=New-WorkspaceSection $Parent $Title $false
    $expander=$body.Parent
    if ($expander) { $expander.Margin='14,5,0,5';$expander.Header=$Title;try { $expander.Style=$script:Window.FindResource('GroupExpander') } catch {} }
    $script:RecipeUi.groups += ,@{parent=$Parent;body=$body}
    return $body
}

function Add-DiffusionFields($Panel,[string]$Prefix,[string]$Name) {
    Add-CheckField $Panel "$Name diffusion filter" options "${Prefix}_on" $false
    Add-ChoiceField $Panel 'Filter' options "${Prefix}_family" (Make-Choices @(@('glimmerglass','Glimmerglass'),
        @('black_pro_mist','Black Pro-Mist'),@('pro_mist','Pro-Mist'),@('cinebloom','Cinebloom'))) 'black_pro_mist'
    Add-RangeField $Panel 'Strength' options "${Prefix}_strength" 0 2 .5 .125
    Add-RangeField $Panel 'Spatial scale' options "${Prefix}_scale" 0 10 1 .1
    Add-RangeField $Panel 'Halo warmth' options "${Prefix}_warmth" -1.5 1.5 0 .05
    $more=New-RecipeGroup $Panel "Advanced $($Name.ToLower()) diffusion"
    foreach ($row in @(@('Core weight','core_i',0),@('Core size','core_s',.1),@('Halo weight','halo_i',0),
        @('Halo size','halo_s',.1),@('Bloom weight','bloom_i',0),@('Bloom size','bloom_s',.1))) {
        Add-RangeField $more $row[0] options "${Prefix}_$($row[1])" $row[2] 4 1 .05
    }
}

function Reset-RecipeGroupFields($Panel) {
    Reset-PanelFields $Panel
    foreach ($group in @($script:RecipeUi.groups | Where-Object { $_.parent -eq $Panel })) { Reset-RecipeGroupFields $group.body }
}

function Reset-RecipeSection($Panel) {
    # One undo step for the whole reset.
    $undo=Begin-UndoGroup
    try {
        if ($Panel -eq $script:RecipeUi.curvePanel) { Reset-RecipeCurves; return }
        if ($Panel -eq $script:RecipeUi.zonePanel) { Reset-RecipeZones; return }
        if ($Panel -eq $script:RecipeUi.mixerPanel) { Reset-RecipeMixer; return }
        Reset-RecipeGroupFields $Panel
    } finally { End-UndoGroup $undo 'Reset section' }
}

function Add-SectionReset($Panel) {
    $button=Add-PanelButton $Panel 'Reset section' { param($source,$e) Reset-RecipeSection $source.Tag }
    $button.Tag=$Panel
    $button.ToolTip='Put every slider in this section back to its original value'
    $button.HorizontalAlignment='Left'
    $Panel.Children.Remove($button)
    $Panel.Children.Insert(0,$button)
}

function Reset-AllAdjustments {
    # Every adjustment of the current photo. The film, paper and mode choices stay as they are.
    $answer=[Windows.MessageBox]::Show('Reset every slider, checkbox, curve, color mixer and colour zone of this photo to its original value? The film and paper choice stays.','Reset all adjustments','YesNo','Question')
    if ($answer -ne 'Yes') { return }
    Flush-Ranges
    $undo=Begin-UndoGroup
    try { foreach ($panel in $script:RecipeUi.panels) { Reset-RecipeSection $panel } } finally { End-UndoGroup $undo 'Reset all adjustments' }
}

function Sync-RecipeControls($State) {
    $ui=$script:RecipeUi
    $editable=[bool](Read-Member $State 'canEdit' $true) -and [bool](Read-Member $State 'photoId' '')
    foreach ($panel in $ui.panels) { $panel.IsEnabled=$editable }
    if ($ui.resetAll) { $ui.resetAll.IsEnabled=$editable }
    $scan=[bool](Read-Member $State 'directScan' $false)
    $full = (Get-FieldValue $State recipe mode 'full') -ne 'fast-color'
    foreach ($f in $ui.options) {
        $key=$f.key
        $enabled=$editable
        # Print-stage controls do nothing when the film itself is scanned.
        if ($key -in @('print_ev','print_comp','yellow','magenta','preflash','preflash_y','preflash_m','glare_on','glare','glare_rough','glare_blur') -or
            $key -like 'pc_*' -or $key -like 'pd_*') { $enabled=$enabled -and !$scan }
        # Spatial effects are not part of the quick colour table.
        if ($key -in @('format_mm','lens_blur','grain_on','grain','grain_per_film','grain_mono','halation_on','antihalation','halation','scatter','boost','glare_on','glare','glare_rough','glare_blur','grain_sublayers') -or
            $key -like 'g_*' -or $key -like 'h_*' -or $key -like 'dc_*' -or $key -like 'cd_*' -or $key -like 'pd_*' -or $key -like 'sc_*') {
            $enabled=$enabled -and $full
        }
        # One grain for all colours: the per-colour grain sizes do not apply to monochrome grain.
        if ($key -in @('g_size_r','g_size_g','g_size_b') -and [bool](Get-FieldValue $State options grain_mono $false)) { $enabled=$false }
        # The threshold's softness and its brightness switch only act once the threshold itself is above 0.
        if ($key -in @('h_tsoft','h_tluma') -and [double](Get-FieldValue $State options h_thresh 0) -le 0) { $enabled=$false }
        # Measured grain uses the newer engine's grain model: the sizes become granularity (RMS), the sub-layer switch has
        # no meaning and the grain sharpening exists. Without it these are the original grain controls.
        $perFilm=[bool](Get-FieldValue $State options grain_per_film $false)
        if ($key -in @('grain_sublayers','g_usm_sigma','g_usm_amount')) {
            $show=if ($key -eq 'grain_sublayers') { !$perFilm } else { $perFilm }
            $element=if ($f.caption) { $f.caption.Parent } else { $f.control }
            $element.Visibility=if ($show) { 'Visible' } else { 'Collapsed' }
        }
        if ($f.caption -and $key -in @('g_size_r','g_size_g','g_size_b')) {
            $word=if ($perFilm) { 'Granularity' } else { 'Size' }
            $f.caption.Text=$word+' '+@{g_size_r='red';g_size_g='green';g_size_b='blue'}[$key]
        }
        # A black-and-white film has a single grain, so the colour-removal switch has nothing to do.
        if ($key -eq 'grain_mono' -and [bool](Read-Member $State 'filmBw' $false)) { $enabled=$false }
        if ($key -eq 'dev_time') {
            $element=if ($f.caption) { $f.caption.Parent } else { $f.control }
            $hasTimes=[bool](Read-Member $State 'devTimes' $null)
            $element.Visibility=if ($hasTimes) { 'Visible' } else { 'Collapsed' }
            if (!$hasTimes) { $enabled=$false }
        }
        $switch=$ui.toggle[$key]
        if ($switch) { $enabled=$enabled -and [bool](Get-FieldValue $State options $switch ($switch -notin $ui.offByDefault)) }
        # A film that already has no anti-halation layer: nothing to keep, so the box is greyed out and shown unticked (the saved choice stays).
        if ($key -eq 'antihalation' -and [bool](Read-Member $State 'noAntihalation' $false)) { $enabled=$false; $f.control.IsChecked=$false }
        $f.control.IsEnabled=$enabled
        if ($f.number) { $f.number.IsEnabled=$enabled }
    }
    if ($ui.dragging -and $ui.dragPhoto -cne [string]$State.photoId) {
        $ui.dragging=$false; $ui.canvas.ReleaseMouseCapture()
    }
    if (!$ui.dragging -and !$ui.stepPending) { $ui.points=Read-CurvePoints; Select-RecipePoint $ui.index }
    Sync-RecipeZone
    Sync-RecipeMixer
    $d=Read-Member $State 'diagnostics'
    if ($null -eq $d) {
        $ui.measure.Text='Waiting for the preview measurement of the current photo.'
        $ui.suggest.IsEnabled=$false
    } else {
        $ui.measure.Text=(
            'Film direct scan   {0:F1} to {1:F1} EV' -f $d.film_low,$d.film_high
        ),('Print range   {0:F1} to {1:F1} EV' -f $d.medium_low,$d.medium_high),
        ('Scene range   {0:F1} to {1:F1} EV' -f $d.scene_low,$d.scene_high),
        ('After adjustment   {0:F1} to {1:F1} EV' -f $d.placed_low,$d.placed_high),
        ('Out of range   shadows {0:F1}% · highlights {1:F1}%' -f $d.shadow_pct,$d.highlight_pct) -join [Environment]::NewLine
        $ui.suggest.IsEnabled=$editable
    }
}

function Initialize-RecipeControls($Rail) {
    $script:RecipeUi=@{channel='rgb';zone='master';index=0;dragging=$false;panels=@();options=@();zoneFields=@();mixerFields=@();color='red';groups=@()}
    $ui=$script:RecipeUi
    $ui.points=Read-CurvePoints
    $start=$script:Fields.Count
    $ui.resetAll=Add-PanelButton $Rail 'Reset all adjustments' { Reset-AllAdjustments }
    $ui.resetAll.ToolTip='Put every slider, curve and colour zone of this photo back to its original value. Film and paper stay.'
    # Fixed under the film header, outside the scrolling list. The thin line under it is a permanent line in the main.xaml
    # (over the top edge of the list), so it sits exactly on the border of the first section header and stays when the list scrolls.
    $Rail.Children.Remove($ui.resetAll)
    # Same size and side margins as the Export button at the foot of the panel (it no longer touches the edges).
    $ui.resetAll.Margin='8,6,8,5'; $ui.resetAll.MinHeight=28; $ui.resetAll.Padding='14,4'
    $resetHost=$script:Window.FindName('ResetHost')
    [void]$resetHost.Children.Add($ui.resetAll)
    $prep = New-WorkspaceSection $Rail 'Prep' $false
    Enable-SectionDot $prep
    $script:MaskBoxes=@()
    $ui.panels += $prep
    Add-RangeField $prep 'Exposure EV' options prep_exposure -3 3 0 .05
    foreach ($row in @(@('Highlights','prep_highlights',-180,100),@('Shadows','prep_shadows',-100,100),@('Contrast','prep_contrast',-100,100),
        @('Lift','prep_lift',-100,100),@('Gain','prep_gain',-100,100),@('Black point','prep_black',0,50),@('White point','prep_white',0,50),@('Color boost','prep_color_boost',-100,100),
        @('Saturation','prep_saturation',-100,100),@('Midtone detail','prep_midtone_detail',-100,100),
        @('Shadow detail','prep_shadow_detail',-100,100),@('Highlight detail','prep_highlight_detail',-100,100))) {
        Add-RangeField $prep $row[0] options $row[1] $row[2] $row[3] 0 1
        if ($row[1] -like 'prep_*_detail') {
            # Mask mode (view only, not a recipe setting): the photo turns black except for the area this slider changes.
            $field=$script:Fields[$script:Fields.Count-1]
            $line=$field.caption.Parent
            $field.caption.Width=100
            $mask=New-Object Windows.Controls.CheckBox
            $mask.Width=24; $mask.Padding='0'; $mask.Margin='0'; $mask.HorizontalAlignment='Left'
            $mask.Tag=($row[1] -replace '^prep_','')
            [Windows.Automation.AutomationProperties]::SetName($mask,"Mask mode $($row[0])")
            $mask.ToolTip="Mask mode`nShows the photo as black except for the area $($row[0]) changes, in grey. Raise the slider to watch the area appear. Only a view: nothing is saved or exported."
            $mask.Add_Click({param($box,$e)
                foreach ($other in @($script:MaskBoxes)) { if ($other -ne $box) { $other.IsChecked=$false } }
                Set-InspectChoice tone $(if ($box.IsChecked) { [string]$box.Tag } else { 'off' })
            })
            $line.Children.Insert(1,$mask)
            $script:MaskBoxes += $mask
        }
    }
    # Film side first (camera, film, development inside the emulsion), then print side, then the scanner.
    $film=New-WorkspaceSection $Rail 'Film' $false
    Enable-SectionDot $film
    $ui.panels += $film
    Add-RangeField $film 'Film format mm' options format_mm 4 200 35 .1
    Add-RangeField $film 'Lens blur (µm)' options lens_blur 0 100 0 .1
    Add-RangeField $film 'Spectral gaussian blur' options spectral_blur 0 10 0 .1
    Add-DiffusionFields $film 'cd' 'Camera'
    Add-RangeField $film 'Film exposure EV' options film_ev -4 4 0 .05
    Add-CheckField $film 'Print compensates exposure' options print_comp $false
    # Only for stocks measured at several development times (Double-X); hidden for every other film.
    Add-RangeField $film 'Development (min)' options dev_time 4 12 6.5 .5
    # Light spreads inside the emulsion first (always, in any film), then bounces back from behind (halation).
    Add-RangeField $film 'Emulsion scatter' options scatter 0 4 1 .01
    $scatterMore=New-RecipeGroup $film 'Advanced scatter'
    foreach ($row in @(@('Scatter size','h_scatter_size'),@('Scatter core','h_core'),@('Scatter tail','h_tail'),@('Tail weight','h_tailw'))) {
        Add-RangeField $scatterMore $row[0] options $row[1] 0 4 1 .05
    }
    Add-CheckField $film 'Film halation' options halation_on $true
    # Mask mode (view only, not a recipe setting): the photo turns black and only the light halation adds is shown, in its colour.
    $halationMask=New-Object Windows.Controls.CheckBox
    $halationMask.Content='Mask mode'; $halationMask.Tag='halation'
    # Same look and indent as the other options of this feature (Keep antihalation layer): height, padding, muted text, 14 px in.
    $halationMask.Margin='14,0,0,0'; $halationMask.Height=25; $halationMask.VerticalContentAlignment='Center'; $halationMask.Padding='0,4,5,3'
    try { $halationMask.Foreground=$script:Window.FindResource('Muted') } catch {}
    [Windows.Automation.AutomationProperties]::SetName($halationMask,'Mask mode Film halation')
    $halationMask.ToolTip="Mask mode`nShows the photo as black except for the light Film halation adds, in its own colour (it follows Halo red, green and blue under Advanced halation). It works as soon as Film halation is on, with no slider to move. Only a view: nothing is saved or exported."
    $halationMask.Add_Click({param($box,$e)
        foreach ($other in @($script:MaskBoxes)) { if ($other -ne $box) { $other.IsChecked=$false } }
        Set-InspectChoice tone $(if ($box.IsChecked) { [string]$box.Tag } else { 'off' })
    })
    [void]$film.Children.Add($halationMask)
    $script:MaskBoxes += $halationMask
    Add-CheckField $film 'Keep antihalation layer' options antihalation $true
    Add-RangeField $film 'Halation strength' options halation 0 4 1 .01
    Add-RangeField $film 'Highlight boost EV' options boost 0 8 0 .1
    $halationMore=New-RecipeGroup $film 'Advanced halation'
    foreach ($row in @(@('Halo size','h_halo_size',4),@('Halo red','h_str_r',4),@('Halo green','h_str_g',4),
        @('Halo blue','h_str_b',4),@('Halo spread','h_sigma',4),@('Bounce decay','h_decay',2),
        @('Protect range','h_protect',4),@('Boost ramp','h_range',4))) {
        Add-RangeField $halationMore $row[0] options $row[1] 0 $row[2] 1 .05
    }
    Add-RangeField $halationMore 'Halation threshold' options h_thresh 0 6 0 .05
    Add-RangeField $halationMore 'Threshold softness' options h_tsoft 0 4 1 .05
    Add-CheckField $halationMore 'Threshold by overall brightness' options h_tluma $true
    Add-RangeField $film 'Film gamma' options film_gamma .2 3 1 .05
    Add-CheckField $film 'Dye layer coupling (DIR couplers)' options couplers_on $true
    Add-RangeField $film 'Coupler strength' options couplers 0 4 1 .01
    $couplerMore=New-RecipeGroup $film 'Advanced couplers'
    Add-RangeField $couplerMore 'Same-layer inhibition' options dc_same 0 4 1 .05
    Add-RangeField $couplerMore 'Interlayer inhibition' options dc_inter 0 4 1 .05
    Add-RangeField $couplerMore 'Diffusion (µm)' options dc_size 0 100 20 1
    Add-RangeField $couplerMore 'Tail (µm)' options dc_tail 0 1000 200 5
    Add-RangeField $couplerMore 'Tail weight' options dc_tailw 0 1 .06 .005
    Add-CheckField $film 'Film grain' options grain_on $true
    Add-RangeField $film 'Grain strength' options grain 0 2 1 .01
    Add-CheckField $film 'Measured grain' options grain_per_film $false
    Add-CheckField $film 'Monochrome grain' options grain_mono $false
    $grainMore=New-RecipeGroup $film 'Advanced grain'
    Add-CheckField $grainMore 'Sublayer grain structure' options grain_sublayers $true
    foreach ($row in @(@('Size red','g_size_r'),@('Size green','g_size_g'),@('Size blue','g_size_b'),
        @('Sublayer 1 size','g_layer_1'),@('Sublayer 2 size','g_layer_2'),@('Sublayer 3 size','g_layer_3'),
        @('Min density','g_dmin'),@('Non-uniformity','g_nonuni'),@('Grain blur','g_blur'),@('Dye cloud blur','g_cloud'),
        @('Micro sigma','g_micro_sigma'),@('Micro clumps','g_micro_clump'),
        @('Sharpening size','g_usm_sigma'),@('Sharpening amount','g_usm_amount'))) {
        Add-RangeField $grainMore $row[0] options $row[1] $(if ($row[1] -in 'g_dmin','g_nonuni','g_usm_amount') {0} else {.1}) 4 1 .05
    }

    $print=New-WorkspaceSection $Rail 'Print' $false
    Enable-SectionDot $print
    $ui.panels += $print
    # Order of a darkroom print: enlarger exposure and colour head, diffusion filter, preflash, paper development, surface glare.
    foreach ($row in @(@('Print brightness EV','print_ev',-3,3,0,.05),
        @('Yellow filter','yellow',-1,1,0,.01),@('Magenta filter','magenta',-1,1,0,.01))) {
        Add-RangeField $print $row[0] options $row[1] $row[2] $row[3] $row[4] $row[5]
    }
    Add-DiffusionFields $print 'pd' 'Print'
    Add-RangeField $print 'Paper preflash' options preflash 0 .03 0 .001
    $preflashMore=New-RecipeGroup $print 'Advanced preflash'
    Add-RangeField $preflashMore 'Preflash yellow' options preflash_y -1 1 0 .01
    Add-RangeField $preflashMore 'Preflash magenta' options preflash_m -1 1 0 .01
    Add-CheckField $print 'Print curves' options pc_on $false
    Add-RangeField $print 'Gamma factor' options pc_gamma .5 2 1 .05
    Add-RangeField $print 'Exhaustion' options pc_exhaust 0 1 0 .02
    $curvesMore=New-RecipeGroup $print 'Advanced print curves'
    foreach ($row in @(@('Gamma fast','pc_fast',.05),@('Gamma slow','pc_slow',.05),@('Gamma red','pc_red',.02),
        @('Gamma green','pc_green',.02),@('Gamma blue','pc_blue',.02))) {
        Add-RangeField $curvesMore $row[0] options $row[1] .5 2 1 $row[2]
    }
    Add-CheckField $print 'Paper glare' options glare_on $true
    Add-RangeField $print 'Glare strength' options glare 0 30 1 .1
    Add-RangeField $print 'Glare roughness' options glare_rough 0 2 .7 .05
    Add-RangeField $print 'Glare blur' options glare_blur 0 10 .5 .1

    $scanner=New-WorkspaceSection $Rail 'Scanner' $false
    Enable-SectionDot $scanner
    $ui.panels += $scanner
    Add-RangeField $scanner 'Scanner blur' options sc_blur 0 10 0 .05
    Add-CheckField $scanner 'White point correction' options sc_white_on $false
    Add-RangeField $scanner 'White level' options sc_white 0 1 .98 .005
    Add-CheckField $scanner 'Black point correction' options sc_black_on $false
    Add-RangeField $scanner 'Black level' options sc_black 0 1 .01 .005
    Add-RangeField $scanner 'Unsharp sigma' options sc_unsharp_sigma 0 10 .7 .05
    Add-RangeField $scanner 'Unsharp amount' options sc_unsharp_amount 0 10 .7 .05
    $post=New-WorkspaceSection $Rail 'Result grading'
    Enable-SectionDot $post
    $ui.panels += $post
    foreach ($row in @(@('Post exposure EV','exposure',-3,3,.05),@('Contrast','contrast',-100,100,1),@('Brightness','brightness',-100,100,1),
        @('Saturation','saturation',-100,100,1),@('Highlights','highlights',-100,100,1),@('Shadows','shadows',-100,100,1),
        @('Black point','black',0,50,1),@('White point','white',0,50,1))) { Add-RangeField $post $row[0] options $row[1] $row[2] $row[3] 0 $row[4] }
    $latitude=New-WorkspaceSection $Rail 'Latitude and exposure placement'
    Enable-SectionDot $latitude
    # In the process this acts on the scene exposure before the film (Prep, then placement, then film), so it sits between Prep and Film.
    $latitudeBox=$latitude.Parent
    $filmBox=$film.Parent
    if ($latitudeBox -and $filmBox -and $Rail.Children.Contains($filmBox)) {
        $Rail.Children.Remove($latitudeBox)
        $Rail.Children.Insert($Rail.Children.IndexOf($filmBox),$latitudeBox)
    }
    $ui.panels += $latitude
    $ui.measure=Add-PanelText $latitude 'Waiting for the preview measurement of the current photo.'
    Add-RangeField $latitude 'Shadow pull EV' options shadow_pull 0 8 0 .05
    Add-RangeField $latitude 'Highlight pull EV' options highlight_pull 0 8 0 .05
    $ui.suggest=Add-PanelButton $latitude 'Apply measured suggestion' {
        $d=Read-Member $script:State 'diagnostics'
        if ($d) {
            Send-Edit 'options' 'shadow_pull' ([double]$d.suggest_shadow)
            Send-Edit 'options' 'highlight_pull' ([double]$d.suggest_highlight)
        }
    }
    $ui.suggest.IsEnabled=$false
    # Which checkbox switches each slider on. A slider is greyed out while its checkbox is off.
    $ui.offByDefault=@('pc_on','cd_on','pd_on','sc_white_on','sc_black_on')
    $ui.toggle=@{grain='grain_on';grain_per_film='grain_on';grain_mono='grain_on';grain_sublayers='grain_on';
        antihalation='halation_on';halation='halation_on';boost='halation_on';couplers='couplers_on';
        glare='glare_on';glare_rough='glare_on';glare_blur='glare_on';sc_white='sc_white_on';sc_black='sc_black_on'}
    foreach ($f in $script:Fields) {
        if ($f.key -like 'g_*') { $ui.toggle[$f.key]='grain_on' }
        elseif ($f.key -like 'dc_*') { $ui.toggle[$f.key]='couplers_on' }
        elseif ($f.key -like 'h_*' -and $f.key -notin 'h_scatter_size','h_core','h_tail','h_tailw') { $ui.toggle[$f.key]='halation_on' }
        elseif ($f.key -match '^(cd|pd|pc)_(?!on$)') { $ui.toggle[$f.key]=$Matches[1]+'_on' }
    }
    # Every row is as tall as what it shows plus the same 7 px of air, content centred, so the empty space between
    # neighbouring rows is the same everywhere. Measured visible heights (layout report): slider 23, list 27, switch 16,
    # checkbox 15, "Advanced" box 24. Checkbox squares start where the row names start.
    for ($i=$start;$i -lt $script:Fields.Count;$i++) {
        $f=$script:Fields[$i]
        try {
            if ($f.caption -and $f.caption.Parent) {
                $row=$f.caption.Parent
                $row.Margin='0,0,0,0'
                $row.Height=$(if ($f.type -eq 'choice') { 36 } else { 32 })
                foreach ($child in $row.Children) { $child.VerticalAlignment='Center' }
            } elseif ($f.type -eq 'check') {
                $f.control.Height=25; $f.control.VerticalContentAlignment='Center'; $f.control.Padding='0,4,5,3'
                if ($f.key -notin @('grain_on','halation_on','couplers_on','cd_on','pd_on','pc_on','glare_on','sc_white_on','sc_black_on')) { try { $f.control.Foreground=$script:Window.FindResource('Muted') } catch {} }
            }
        } catch {}
    }
    # Main feature toggles are rectangular on/off switches on the right; options that belong to a feature stay small checkboxes.
    foreach ($f in $script:Fields) {
        if ($f.key -in @('grain_on','halation_on','couplers_on','cd_on','pd_on','pc_on','glare_on','sc_white_on','sc_black_on')) {
            try { $f.control.Style=$script:Window.FindResource('SwitchBox'); $f.control.Height=25; $f.control.Margin='0,3,0,0' } catch {}
        }
    }
    # A control that a checkbox switches on is set in a little from the left, so it reads as that checkbox's own.
    foreach ($f in $script:Fields) {
        if (!$ui.toggle[$f.key] -and $f.key -ne 'print_comp') { continue }
        try {
            $element=if ($f.caption) { $f.caption.Parent } else { $f.control }
            if ($element -and $ui.panels -contains $element.Parent) {
                $m=$element.Margin
                $element.Margin=[Windows.Thickness]::new($m.Left+14,$m.Top,$m.Right,$m.Bottom)
            }
        } catch {}
    }
    # A thin line separates the parts of a section: before each feature with its own switch (Camera diffusion filter,
    # Film halation, ...) and before a lone control that comes after such a block (Film exposure EV, Film gamma, ...).
    # Plain lone controls that follow one another share no line. Same spacing everywhere; nothing is added to the recipe.
    $dependent=@{}
    foreach ($f in $script:Fields) {
        if ($ui.toggle[$f.key]) { $element=if ($f.caption) { $f.caption.Parent } else { $f.control }; if ($element) { $dependent[$element]=$true } }
    }
    foreach ($box in @($script:MaskBoxes)) { if ([string]$box.Tag -eq 'halation') { $dependent[$box]=$true } }
    foreach ($panel in @($ui.panels)) {
        $inBlock=$false; $seen=$false
        $siblings=@($panel.Children)
        for ($n=0;$n -lt $siblings.Count;$n++) {
            $child=$siblings[$n]
            $next=if ($n+1 -lt $siblings.Count) { $siblings[$n+1] } else { $null }
            # A lone control with something attached to it (an "Advanced ..." group or a small checkbox) is a part of its own.
            $hasAttachment=($next -is [Windows.Controls.Expander]) -or ($next -is [Windows.Controls.CheckBox] -and !$dependent.ContainsKey($next) -and $next.Style -ne $script:Window.FindResource('SwitchBox'))
            $isSwitch=($child -is [Windows.Controls.CheckBox] -and $child.Style -eq $script:Window.FindResource('SwitchBox'))
            $isDependent=$dependent.ContainsKey($child) -or ($child -is [Windows.Controls.Expander] -and $inBlock)
            if ($isSwitch) { $line=$true; $inBlock=$true }
            elseif ($isDependent) { $line=$false }
            else { $line=($inBlock -or $hasAttachment); $inBlock=$false }
            if ($line -and $seen) {
                $rule=New-Object Windows.Controls.Border
                $rule.Height=1; $rule.Background=[Windows.Media.BrushConverter]::new().ConvertFromString('#484848'); $rule.Margin='0,8,0,4'
                $rule.SnapsToDevicePixels=$true; $rule.IsHitTestVisible=$false
                $panel.Children.Insert($panel.Children.IndexOf($child),$rule)
            }
            $seen=$true
        }
    }
    for ($i=$start;$i -lt $script:Fields.Count;$i++) { $ui.options += $script:Fields[$i] }
    $curve=New-WorkspaceSection $Rail 'Curves'
    Enable-SectionDot $curve 'curves'
    $ui.panels += $curve
    $ui.curvePanel=$curve
    Initialize-RecipeCurve $curve
    $mixer=New-WorkspaceSection $Rail 'Color mixer'
    Enable-SectionDot $mixer 'mixer'
    $ui.panels += $mixer
    $ui.mixerPanel=$mixer
    $ui.mixerBox=New-RecipeSelector $mixer 'Color' @(@('red','Red'),@('orange','Orange'),@('yellow','Yellow'),@('green','Green'),@('aqua','Aqua'),@('blue','Blue'),@('purple','Purple'),@('magenta','Magenta')) {
        param($source,$e)
        if ($source.SelectedItem) {
            if (!$script:Applying) { Flush-Ranges }
            $script:RecipeUi.color=$source.SelectedItem.Tag
            Sync-RecipeMixer
        }
    }
    foreach ($row in @(@('Hue','mixHue'),@('Saturation','mixSaturation'),@('Luminance','mixLuminance'))) {
        Add-RangeField $mixer $row[0] local $row[1] ([double]-100) ([double]100) 0 1 { param($key,$value) Set-RecipeMixer $key $value }
        $ui.mixerFields += $script:Fields[$script:Fields.Count-1]
    }
    $oneColor=Add-PanelButton $mixer 'Reset this color' { param($source,$e) Reset-RecipeMixer $script:RecipeUi.color }
    $oneColor.ToolTip='Put the three sliders of the chosen color back to 0. "Reset section" does it for every color.'
    $oneColor.HorizontalAlignment='Left'
    $zones=New-WorkspaceSection $Rail 'Zone grading'
    Enable-SectionDot $zones 'zones'
    $ui.panels += $zones
    $ui.zonePanel=$zones
    $ui.zoneBox=New-RecipeSelector $zones 'Range' @(@('master','Master'),@('shadows','Shadows'),@('midtones','Midtones'),@('highlights','Highlights')) {
        param($source,$e)
        if ($source.SelectedItem) {
            if (!$script:Applying) { Flush-Ranges }
            $script:RecipeUi.zone=$source.SelectedItem.Tag
            Sync-RecipeZone
        }
    }
    foreach ($row in @(@('Hue °','hue',0,360,1),@('Saturation','saturation',0,1,.01),@('Luminance','luminance',-1,1,.01))) {
        Add-RangeField $zones $row[0] local $row[1] $row[2] $row[3] 0 $row[4] { param($key,$value) Set-RecipeZone $key $value }
        $ui.zoneFields += $script:Fields[$script:Fields.Count-1]
    }
    foreach ($panel in $ui.panels) { Add-SectionReset $panel }
    Add-StateListener { param($state) Sync-RecipeControls $state }
    Add-StateListener { param($state) Update-SectionDots $state }
    Add-StateListener { param($state) $id=[string](Read-Member $state 'photoId' ''); if ($id -cne $script:UndoPhoto) { Clear-UndoHistory; $script:UndoPhoto=$id } }
}
