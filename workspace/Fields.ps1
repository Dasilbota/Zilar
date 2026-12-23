# Controls share the same dark WPF resources and send edits through the session transport.

# Side panel width at which a scope picture (histogram or waveform) just reaches its largest size: the picture's
# largest width plus whatever the panel adds around it. Never beyond what the panel or the window can give.
function Get-ScopeRailWidth([double]$MaxHeight,[double]$PixelWidth,[double]$PixelHeight,[double]$Around,[double]$Smallest,[double]$Largest) {
    if ($PixelWidth -le 0 -or $PixelHeight -le 0) { return $null }
    $want = [Math]::Ceiling($MaxHeight * $PixelWidth / $PixelHeight + $Around) + 1
    [Math]::Max($Smallest,[Math]::Min($want,$Largest))
}

# Does a new photo-area size change how big the photo is shown? A photo limited by the window height keeps the
# same size when only the width changes (e.g. the side panel getting wider), so it needs no new render.
function Test-ViewportNeedsRender([double]$NewWidth,[double]$NewHeight,[double]$OldWidth,[double]$OldHeight,[double]$PixelWidth,[double]$PixelHeight) {
    if ($PixelWidth -le 0 -or $PixelHeight -le 0 -or $OldWidth -le 0 -or $OldHeight -le 0) { return $true }
    $newFit = [Math]::Min($NewWidth / $PixelWidth, $NewHeight / $PixelHeight)
    $oldFit = [Math]::Min($OldWidth / $PixelWidth, $OldHeight / $PixelHeight)
    [Math]::Abs($newFit - $oldFit) * [Math]::Max($PixelWidth,$PixelHeight) -gt 1
}

function New-WorkspaceSection($Parent, [string]$Title, [bool]$Expanded=$false) {
    $section = New-Object Windows.Controls.Expander
    # Larger title: a main section stands out from the plain-titled groups inside it (see New-RecipeGroup).
    $heading = New-Object Windows.Controls.TextBlock
    $heading.Text = $Title
    $heading.FontSize = 14
    $heading.FontWeight = 'SemiBold'
    $section.Header = $heading
    $section.IsExpanded = $Expanded
    $body = New-Object Windows.Controls.StackPanel
    $section.Content = $body
    [void]$Parent.Children.Add($section)
    return $body
}
# A small dot next to a section name: lit when anything inside the section differs from what the program opens with.
$script:SectionDots=New-Object Collections.ArrayList
function Enable-SectionDot($Body,[string]$Kind='fields') {
    $expander=$Body.Parent
    if (!$expander -or $expander -isnot [Windows.Controls.Expander]) { return }
    $heading=$expander.Header
    $expander.Header=$null
    # The header is a grid: the name takes the free width and the dot sits at the right edge, so all the dots line up in one column.
    $grid=New-Object Windows.Controls.Grid
    $nameColumn=New-Object Windows.Controls.ColumnDefinition; $nameColumn.Width=[Windows.GridLength]::new(1,'Star')
    $dotColumn=New-Object Windows.Controls.ColumnDefinition; $dotColumn.Width=[Windows.GridLength]::Auto
    [void]$grid.ColumnDefinitions.Add($nameColumn); [void]$grid.ColumnDefinitions.Add($dotColumn)
    $dot=New-Object Windows.Shapes.Ellipse
    $dot.Width=5; $dot.Height=5; $dot.Margin='8,0,0,0'; $dot.VerticalAlignment='Center'; $dot.HorizontalAlignment='Right'
    $dot.SnapsToDevicePixels=$true; $dot.UseLayoutRounding=$true
    $dot.Fill=[Windows.Media.BrushConverter]::new().ConvertFromString('#454545')
    $dot.ToolTip='Lit when something in this section is not at its default'
    if ($heading -is [string]) { $text=New-Object Windows.Controls.TextBlock; $text.Text=$heading; $heading=$text }
    if ($heading -is [Windows.Controls.TextBlock]) { $heading.TextTrimming='CharacterEllipsis' }
    [Windows.Controls.Grid]::SetColumn($heading,0); [Windows.Controls.Grid]::SetColumn($dot,1)
    [void]$grid.Children.Add($heading)
    [void]$grid.Children.Add($dot)
    $expander.Header=$grid
    [void]$script:SectionDots.Add(@{body=$Body;dot=$dot;kind=$Kind;fields=$null;on=$false})
}
function Get-SectionBody($Panel) {
    # The top-level section a control belongs to (controls can sit in nested "Advanced" groups).
    $p=$Panel
    $rail=$script:Controls.Rail
    while ($p -and $p.Parent -and $p.Parent.Parent -ne $rail) { $p=$p.Parent }
    return $p
}
function Test-FieldEdited($Field,$State) {
    $v=Get-FieldValue $State $Field.group $Field.key $Field.default
    switch ($Field.type) {
        'range' { return ([Math]::Abs([double]$v-[double]$Field.default) -gt 1e-6) }
        'check' { return ([bool]$v -ne [bool]$Field.default) }
        default { return ([string]$v -cne [string]$Field.default) }
    }
}
function Reset-FrameSection($Panel) {
    # Frame and marks is not part of "Reset all adjustments"; this puts every one of its settings back to the default.
    Flush-Ranges
    $undo=$false; if ($script:UndoReady) { $undo=Begin-UndoGroup }
    try {
    foreach ($f in @($script:Fields | Where-Object { $_.group -in @('printing','export') -and (Get-SectionBody $_.parent) -eq $Panel })) {
        switch ($f.type) {
            'range'  {
                $target=[Math]::Max([double]$f.min,[Math]::Min([double]$f.max,([double]$f.default*[double]$f.scale)))
                if ([Math]::Abs([double]$f.control.Value-$target) -gt 1e-9) { Reset-RangeField $f }
            }
            'check'  { Reset-CheckField $f }
            'choice' { Reset-ChoiceField $f }
            default  {
                if ($f.control.Text -cne [string]$f.default) {
                    $script:Applying=$true
                    try { $f.control.Text=[string]$f.default } finally { $script:Applying=$false }
                    Send-Edit $f.group $f.key ([string]$f.default)
                }
            }
        }
    }
    } finally { if ($script:UndoReady) { End-UndoGroup $undo 'Reset section' } }
}
# Curves: the five tone curves plus four colour curves (Hue vs Hue / Sat / Lum, Lum vs Sat). A colour curve is "no change"
# when it runs flat at 0.5; a tone curve when it lies on the diagonal.
$script:CurveNames=@('rgb','luma','red','green','blue','hue_hue','hue_sat','hue_lum','lum_sat')
function Test-ColourCurve([string]$Name) { return ($Name -like 'hue_*') -or ($Name -eq 'lum_sat') }
function Test-PeriodicCurve([string]$Name) { return ($Name -like 'hue_*') }
function Get-CurveIdentity([string]$Name) {
    $mid=if (Test-ColourCurve $Name) { 0.5 } else { $null }
    if ($null -ne $mid) { return @(([double[]]@(0,0.5)),([double[]]@(1,0.5))) }
    return @(([double[]]@(0,0)),([double[]]@(1,1)))
}
function Test-CurveEdited($Points,[string]$Name) {
    if ($null -eq $Points) { return $false }
    $list=@($Points)
    if ($list.Count -eq 0) { return $false }
    if ($list.Count -ne 2) { return $true }
    $colour=Test-ColourCurve $Name
    foreach ($point in $list) {
        $neutral=if ($colour) { 0.5 } else { [double]$point[0] }
        if ([Math]::Abs([double]$point[1]-$neutral) -gt 1e-9) { return $true }
    }
    return $false
}
function Update-SectionDots($State) {
    foreach ($entry in $script:SectionDots) {
        $edited=$false
        try {
            switch ($entry.kind) {
                'curves' {
                    $curves=Get-FieldValue $State 'options' 'curves' @{}
                    foreach ($name in $script:CurveNames) {
                        if (Test-CurveEdited (Read-Member $curves $name) $name) { $edited=$true }
                    }
                }
                'frame' {
                    # A group counts only while its master switch is on: with the switch off nothing it holds changes the image.
                    $masters=@{
                        rebate=@{on={ (Get-FieldValue $State 'printing' 'gate' 'none') -cne 'none' };keys='gate','holes','markings','frameNumber','fog','leak'}
                        date=@{on={ (Get-FieldValue $State 'printing' 'dateFace' 'none') -cne 'none' };keys='dateFace','datePosition','dateSize','dateMargin','dateBrightness'}
                        paper=@{on={ (Get-FieldValue $State 'printing' 'paperBorder' 'none') -cne 'none' };keys='paperLayout','paperBorder','paperMargin','paperColor','instantFrame','instantPosition','paperCaption','captionFont'}
                        mark=@{on={ (Get-FieldValue $State 'printing' 'watermark' 'off') -cne 'off' };keys='watermark','watermarkText','watermarkFont','watermarkColor','watermarkPng','watermarkPosition','watermarkSize','watermarkOpacity'}
                        pair=@{on={ [bool](Get-FieldValue $State 'export' 'pair' $false) };keys='pair','pairDirection','pairGap','firstEv','firstScale','firstX','firstY','secondEv','secondScale','secondX','secondY'}
                    }
                    if ($null -eq $entry.fields) { $entry.fields=@($script:Fields | Where-Object { $_.group -ne 'local' -and (Get-SectionBody $_.parent) -eq $entry.body }) }
                    foreach ($master in $masters.Values) {
                        if (!(& $master.on)) { continue }
                        foreach ($field in $entry.fields) { if ($field.key -in $master.keys -and (Test-FieldEdited $field $State)) { $edited=$true; break } }
                        if ($edited) { break }
                    }
                }
                'zones' {
                    $zones=Get-FieldValue $State 'options' 'zones' @{}
                    foreach ($name in 'master','shadows','midtones','highlights') {
                        $zone=Read-Member $zones $name
                        if ($zone) { foreach ($key in 'hue','saturation','luminance') { if ([Math]::Abs([double](Read-Member $zone $key 0)) -gt 1e-9) { $edited=$true } } }
                    }
                }
                'mixer' {
                    $mixer=Get-FieldValue $State 'options' 'mixer' @{}
                    foreach ($name in 'red','orange','yellow','green','aqua','blue','purple','magenta') {
                        $color=Read-Member $mixer $name
                        if ($color) { foreach ($key in 'hue','saturation','luminance') { if ([Math]::Abs([double](Read-Member $color $key 0)) -gt 1e-9) { $edited=$true } } }
                    }
                }
                default {
                    if ($null -eq $entry.fields) {
                        $entry.fields=@($script:Fields | Where-Object { $_.group -ne 'local' -and (Get-SectionBody $_.parent) -eq $entry.body })
                    }
                    foreach ($field in $entry.fields) { if (Test-FieldEdited $field $State) { $edited=$true; break } }
                }
            }
        } catch { [Diagnostics.Debug]::WriteLine($_.Exception.Message) }
        if ($edited -ne $entry.on) {
            $entry.on=$edited
            $entry.dot.Fill=[Windows.Media.BrushConverter]::new().ConvertFromString($(if ($edited) { '#E4E4E4' } else { '#454545' }))
        }
    }
}
function New-FrameGroup($Parent,[string]$Title) {
    # A collapsed group inside the "Frame and marks" section: same look as the "Advanced" groups, but not indented (it belongs to no control above it).
    $body=New-WorkspaceSection $Parent $Title $false
    $expander=$body.Parent
    if ($expander) { $expander.Margin='0,5,0,5';$expander.Header=$Title;try { $expander.Style=$script:Window.FindResource('GroupExpander') } catch {} }
    return $body
}
function Add-PanelText($Parent, [string]$Text) {
    $label = New-Object Windows.Controls.TextBlock
    $label.Text = $Text
    $label.Foreground = $script:Window.FindResource('Muted')
    $label.TextWrapping = 'Wrap'
    $label.Margin = '0,3,0,4'
    [void]$Parent.Children.Add($label)
    return $label
}
function New-ArrowIcon([string]$Direction) {
    # Small filled triangle drawn as a shape, so it looks the same on every Windows font set.
    $geo=@{
        left=@('M6,0 L0,4 L6,8 Z',6,8); right=@('M0,0 L6,4 L0,8 Z',6,8)
        up=@('M0,6 L4,0 L8,6 Z',8,6);   down=@('M0,0 L8,0 L4,6 Z',8,6)
        diagul=@('M0,0 L8,0 L0,8 Z',8,8); diagdr=@('M8,0 L8,8 L0,8 Z',8,8)
    }[$Direction]
    $path=New-Object Windows.Shapes.Path
    $path.Data=[Windows.Media.Geometry]::Parse($geo[0])
    $path.Width=$geo[1]; $path.Height=$geo[2]; $path.Stretch='Uniform'
    $path.SnapsToDevicePixels=$true; $path.UseLayoutRounding=$true
    $path.Fill=$script:Window.FindResource('Text')
    return $path
}
function Add-PanelButton($Parent, [string]$Text, [scriptblock]$Click) {
    $button = New-Object Windows.Controls.Button
    $button.Content = $Text
    $button.Margin = '0,3,4,2'
    $button.Add_Click($Click)
    [void]$Parent.Children.Add($button)
    return $button
}
function New-FieldRow($Panel,[string]$Label) {
    $row = New-Object Windows.Controls.DockPanel
    $row.Margin = '0,3,0,3'
    $caption = New-Object Windows.Controls.TextBlock
    $caption.Text = $Label
    $caption.Width = 124
    $caption.Foreground = $script:Window.FindResource('Muted')
    [void]$row.Children.Add($caption)
    [void]$Panel.Children.Add($row)
    return $row
}
function Read-Member($Object, [string]$Key, $Default=$null) {
    if ($null -eq $Object) { return $Default }
    if ($Object -is [Collections.IDictionary]) {
        if ($Object.Contains($Key) -and $null -ne $Object[$Key]) { return ,$Object[$Key] }
    } else {
        $property = $Object.PSObject.Properties[$Key]
        if ($property -and $null -ne $property.Value) { return ,$property.Value }
    }
    return ,$Default
}
function Get-FieldValue($State,[string]$Group,[string]$Key,$Default=$null) {
    $photoId = [string](Read-Member $State 'photoId' '')
    $pending = $script:Optimistic["$photoId/$Group/$Key"]
    if ($pending) { return ,$pending.value }
    $data = switch ($Group) {
        recipe { Read-Member $State recipe }
        options { Read-Member (Read-Member $State recipe) options }
        printing { Read-Member (Read-Member $State recipe) printing }
        export { Read-Member $State export }
    }
    return ,(Read-Member $data $Key $Default)
}
function Copy-Map($Value) {
    $map = @{}
    if ($Value -is [Collections.IDictionary]) {
        foreach ($k in $Value.Keys) { $map[$k]=$Value[$k] }
    } elseif ($null -ne $Value -and $Value -isnot [Array]) {
        foreach ($property in $Value.PSObject.Properties) {
            if ($property.MemberType -eq 'NoteProperty') { $map[$property.Name]=$property.Value }
        }
    }
    return $map
}
function Get-Items($State,[string]$Key) {
    $items=Read-Member $State $Key
    if ($items -is [Array] -or $items -is [Collections.IList]) { return ,$items }
    return ,@()
}
function Send-UiAction([string]$Kind,[hashtable]$Payload=@{}) {
    if ($script:Applying -or $script:QaMode) { return }
    # Actions that rewrite many settings at once are not undoable: the history starts again after them.
    if ($script:UndoReady -and $Kind -in @('instant','paste','sync','filmPreset','preset')) { Clear-UndoHistory }
    $Payload.photoId = [string](Read-Member $script:State 'photoId' '')
    Send-WorkspaceAction $Kind $Payload
}
function Send-Edit([string]$Group,[string]$Key,$Value) {
    if ($script:Applying -or $null -eq $script:State -or $script:QaMode) { return }
    $id = [string](Read-Member $script:State 'photoId' '')
    if (!$id -and $Group -ne 'export') { return }
    if ($script:UndoReady) { Note-UndoEdit $Group $Key $Value ([bool]$script:SendingDraft) }
    $sequence = Send-UiAction edit @{group=$Group; key=$Key; value=$Value; draft=[bool]$script:SendingDraft}
    $script:Optimistic["$id/$Group/$Key"] = @{value=$Value; sequence=$sequence; acknowledged=$false}
}
function New-Field($Parent,[string]$Group,[string]$Key,$Default,[string]$Label,[string]$Type) {
    $field = @{key=$Key; group=$Group; default=$Default; label=$Label; type=$Type; parent=$Parent}
    [void]$script:Fields.Add($field)
    return $field
}
function Make-Choices($Pairs) {
    $output = foreach ($pair in $Pairs) { [pscustomobject]@{value=$pair[0];title=$pair[1]} }
    return ,@($output)
}
function Set-Choices($Box, $Items) {
    $Box.Items.Clear()
    foreach ($it in $Items) {
        $option = New-Object Windows.Controls.ComboBoxItem
        $option.Content = [string]$it.title
        $option.Tag = $it.value
        [void]$Box.Items.Add($option)
    }
}
function Select-Value($Box, $Value) {
    for ($i=0; $i -lt $Box.Items.Count; $i++) {
        if ([string]$Box.Items[$i].Tag -ceq [string]$Value) {
            if ($Box.SelectedIndex -ne $i) { $Box.SelectedIndex=$i }
            return
        }
    }
    $Box.SelectedIndex=-1
}
function Add-ChoiceField($Panel,[string]$Label,[string]$Group,[string]$Key,$Items,$Default) {
    $row = New-FieldRow $Panel $Label
    $f = New-Field $Panel $Group $Key $Default $Label choice
    $box = New-Object Windows.Controls.ComboBox
    [Windows.Automation.AutomationProperties]::SetName($box,$Label)
    $box.Tag = $f; $f.control = $box; $f.caption = $row.Children[0]
    Set-Choices $box $Items
    $box.Add_SelectionChanged({param($source,$e)
        if (!$script:Applying -and $null -ne $source.SelectedItem) {
            Send-Edit $source.Tag.group $source.Tag.key $source.SelectedItem.Tag
        }
    })
    [void]$row.Children.Add($box)
}
function Add-CheckField($Panel,[string]$Label,[string]$Group,[string]$Key,[bool]$Default) {
    $f = New-Field $Panel $Group $Key $Default $Label check
    $box = New-Object Windows.Controls.CheckBox
    $box.Content=$Label; $box.Tag=$f; $f.control=$box
    $box.Add_Click({param($source,$e) Send-Edit $source.Tag.group $source.Tag.key ([bool]$source.IsChecked)})
    [void]$Panel.Children.Add($box)
}
# Put the explanation on a control's name (sliders and lists) or on the checkbox itself.
function Set-FieldTips($Tips) {
    # WPF hides a tip after 5 seconds even while the mouse is still on it; keep it for a minute and show it after half a second.
    function Keep-Tip($Element) {
        try {
            if ($Element) {
                [Windows.Controls.ToolTipService]::SetShowDuration($Element, 60000)
                [Windows.Controls.ToolTipService]::SetInitialShowDelay($Element, 500)
            }
        } catch {}
    }
    foreach ($f in $script:Fields) {
        Keep-Tip $f.control
        if ($f.ContainsKey('caption')) { Keep-Tip $f.caption }
        # A tip may be written for one group only ("local.saturation"), when two controls share a key.
        $tipKey = if ($Tips.ContainsKey("$($f.group).$($f.key)")) { "$($f.group).$($f.key)" } else { $f.key }
        if (!$Tips.ContainsKey($tipKey)) { continue }
        if ($f.type -eq 'check') { $f.control.ToolTip = $Tips[$tipKey] }
        elseif ($f.ContainsKey('caption') -and $f.caption) { $f.caption.ToolTip = $Tips[$tipKey] }
    }
}
function Send-NumericField($Field,[double]$Number) {
    if ($Number -lt $Field.min -or $Number -gt $Field.max) { return }
    $value = [math]::Round($Number, 5)
    if ($Field.step -ge 1) { $value = [int][math]::Round($Number) }
    $Field.number.Text = $value.ToString([Globalization.CultureInfo]::InvariantCulture)
    if ($Field.ContainsKey('handler')) { & $Field.handler $Field.key $value }
    else { Send-Edit $Field.group $Field.key ($value/$Field.scale) }
}
function Reset-RangeField($Field) {
    # Back to the value the program opens with (not necessarily zero).
    $target=[Math]::Max([double]$Field.min,[Math]::Min([double]$Field.max,([double]$Field.default*[double]$Field.scale)))
    $script:Applying=$true
    try { $Field.control.Value=$target } finally { $script:Applying=$false }
    Send-NumericField $Field $target
}
function Reset-CheckField($Field) {
    # Back to the state the program opens with.
    if ([bool]$Field.control.IsChecked -eq [bool]$Field.default) { return }
    $script:Applying=$true
    try { $Field.control.IsChecked=[bool]$Field.default } finally { $script:Applying=$false }
    Send-Edit $Field.group $Field.key ([bool]$Field.default)
}
function Reset-ChoiceField($Field) {
    # Back to the choice the program opens with (only for recipe options such as the diffusion filter type).
    $current=if ($Field.control.SelectedItem) { [string]$Field.control.SelectedItem.Tag } else { '' }
    if ($current -ceq [string]$Field.default) { return }
    $script:Applying=$true
    try { Select-Value $Field.control $Field.default } finally { $script:Applying=$false }
    Send-Edit $Field.group $Field.key $Field.default
}
function Reset-PanelFields($Panel) {
    # Sliders and checkboxes of one section. Film, paper and mode choices are never touched.
    foreach ($f in @($script:Fields | Where-Object { $_.parent -eq $Panel -and $_.group -eq 'options' })) {
        if ($f.type -eq 'range') {
            $target=[Math]::Max([double]$f.min,[Math]::Min([double]$f.max,([double]$f.default*[double]$f.scale)))
            if ([Math]::Abs([double]$f.control.Value-$target) -gt 1e-9) { Reset-RangeField $f }
        } elseif ($f.type -eq 'check') { Reset-CheckField $f }
        elseif ($f.type -eq 'choice') { Reset-ChoiceField $f }
    }
}
function Add-RangeField($Panel,[string]$Label,[string]$Group,[string]$Key,[double]$Min,[double]$Max,[double]$Default,[double]$Step,$Handler=$null,[double]$DisplayScale=1) {
    $row = New-FieldRow $Panel $Label
    $f = New-Field $Panel $Group $Key $Default $Label range
    $f.min=$Min; $f.max=$Max; $f.step=$Step; $f.scale=$DisplayScale
    if ($Handler) { $f.handler=$Handler }
    $num=New-Object Windows.Controls.TextBox
    $num.Width=64; $num.Padding='4,2'; $num.TextAlignment='Right'
    # Digits of equal width, so values line up as they change.
    try { [Windows.Documents.Typography]::SetNumeralAlignment($num,[Windows.FontNumeralAlignment]::Tabular) } catch {}
    $num.Margin='6,0,0,0'; $num.Tag=$f; $f.number=$num
    [Windows.Automation.AutomationProperties]::SetName($num,$Label)
    [Windows.Controls.DockPanel]::SetDock($num,'Right'); [void]$row.Children.Add($num)
    $slider=New-Object Windows.Controls.Slider
    $slider.Minimum=$Min; $slider.Maximum=$Max; $slider.SmallChange=$Step; $slider.LargeChange=$Step*5
    $slider.TickFrequency=$Step; $slider.IsSnapToTickEnabled=$true; $slider.IsMoveToPointEnabled=$true
    $slider.Tag=$f; $f.control=$slider
    [Windows.Automation.AutomationProperties]::SetName($slider,$Label)
    # While the pointer is over the row (also while dragging), the row gets a pale band and the marker turns white.
    $row.Background='Transparent'; $row.Tag=$slider
    $row.Add_MouseEnter({param($source,$e) $source.Background='#3A3A3A'; $source.Tag.Foreground='#FFFFFF'})
    $row.Add_MouseLeave({param($source,$e) $source.Background='Transparent'; $source.Tag.ClearValue([Windows.Controls.Control]::ForegroundProperty)})
    $slider.Add_ValueChanged({param($source,$e)
        if (!$script:Applying) {
            $field=$source.Tag
            $field.number.Text = ([math]::Round($source.Value,4)).ToString([Globalization.CultureInfo]::InvariantCulture)
            Queue-RangeEdit $field $source.Value
        }
    })
    $num.Add_LostKeyboardFocus({param($source,$e)
        if ($script:Applying) { return }
        $f=$source.Tag; $value=0.0
        if ([double]::TryParse($source.Text,[Globalization.NumberStyles]::Float,[CultureInfo]::InvariantCulture,[ref]$value) -and
            $value -ge $f.min -and $value -le $f.max) {
            $script:Applying=$true; try { $f.control.Value=$value } finally { $script:Applying=$false }
            Send-NumericField $f $value
        } else { $source.Text=[string]([math]::Round($f.control.Value,4)) }
    })
    $num.Add_PreviewKeyDown({param($source,$e)
        if ($e.Key -eq 'Return') { $e.Handled=$true; [void]$source.Tag.control.Focus() }
    })
    # Double-click the slider or its name to restore the default value.
    $slider.Add_PreviewMouseLeftButtonDown({param($source,$e)
        if ($e.ClickCount -eq 2) { $e.Handled=$true; Reset-RangeField $source.Tag }
    })
    $caption=$row.Children[0]; $caption.Tag=$f; $caption.Cursor=[Windows.Input.Cursors]::Hand
    $f.caption=$caption
    # The name explains the control (see Tips.ps1). Double-click still resets; it is not announced on screen.
    $caption.Add_MouseLeftButtonDown({param($source,$e)
        if ($e.ClickCount -eq 2) { $e.Handled=$true; Reset-RangeField $source.Tag }
    })
    [void]$row.Children.Add($slider)
}
function Add-TextField($Panel,[string]$Label,[string]$Group,[string]$Key,[string]$Default) {
    $row=New-FieldRow $Panel $Label
    $f=New-Field $Panel $Group $Key $Default $Label text
    $box=New-Object Windows.Controls.TextBox; $box.Tag=$f; $f.control=$box
    [Windows.Automation.AutomationProperties]::SetName($box,$Label)
    $box.Add_LostKeyboardFocus({param($source,$e)
        if (!$script:Applying -and $source.Text -cne [string](Get-FieldValue $script:State $source.Tag.group $source.Tag.key $source.Tag.default)) {
            Send-Edit $source.Tag.group $source.Tag.key $source.Text
        }
    })
    $box.Add_PreviewKeyDown({param($source,$e)
        if ($e.Key -eq 'Return') { $e.Handled=$true; [void]$script:Controls.Stage.Focus() }
    })
    [void]$row.Children.Add($box)
}
function Queue-RangeEdit($Field,[double]$Value) {
    $script:RangeQueue["$($Field.group)/$($Field.key)"] = @{field=$Field; value=$Value;photoId=[string]$script:State.photoId}
    $script:LastRangeChange=[datetime]::UtcNow
    if (!$script:RangeTimer.IsEnabled) { $script:RangeTimer.Start() }
}
function Flush-Ranges([bool]$Draft=$false) {
    $entries=@($script:RangeQueue.Values)
    if (!$Draft) { $script:RangeTimer.Stop(); $script:RangeQueue.Clear() }
    $script:SendingDraft=$Draft
    try {
        foreach($record in $entries) {
            if ($record.photoId -ceq [string]$script:State.photoId -and (!$Draft -or !$record.sent)) {
                Send-NumericField $record.field $record.value
                $record.sent=$true
            }
        }
    } finally {
        $script:SendingDraft=$false
    }
}
