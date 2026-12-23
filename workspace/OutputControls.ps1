function Add-StockSection($Rail) {
    # $true: one field per list (name, arrow, star) that opens a searchable list. $false: the earlier layout with separate
    # "Search film" / "Search paper" boxes above the lists. Everything of the earlier layout is still here.
    $script:InlineStockPicker=$true
    $script:StockPickers=@{}
    $panel=New-WorkspaceSection $Rail 'Film and paper' $true
    $script:StockExpander=$panel.Parent
    $script:StockPanel=$panel
    $row=New-FieldRow $panel 'Film type'
    $script:CategoryBox=New-Object Windows.Controls.ComboBox
    [void]$row.Children.Add($script:CategoryBox)
    $script:CategoryBox.Add_SelectionChanged({param($source,$e)
        if ($script:Applying -or !$source.SelectedItem) { return }
        $script:Category = [string]$source.SelectedItem.Tag
        $script:Applying=$true
        try { Update-StockChoices $script:State } finally { $script:Applying=$false }
        $film=$script:FilmBox
        # Browsing the favorites must not change the photo's film: only a click on a film does.
        if ($script:Category -ne 'favorites' -and $film.SelectedIndex -lt 0 -and $film.Items.Count -gt 0) {
            $film.SelectedIndex=0
        }
    })
    if (!$script:InlineStockPicker) { $script:FilmSearchBox=New-StockSearch $panel 'Search film' 'film' }
    Add-ChoiceField $panel 'Film' 'recipe' 'film' @() ''
    $script:FilmBox=$script:Fields[$script:Fields.Count-1].control
    $script:FilmStar=New-FavoriteButton $script:FilmBox 'film'
    if ($script:InlineStockPicker) { New-StockPicker $script:FilmBox 'film'; New-StockStepper $script:FilmBox 'film' }
    if (!$script:InlineStockPicker) { $script:PaperSearchBox=New-StockSearch $panel 'Search paper' 'paper' }
    Add-ChoiceField $panel 'Paper' 'recipe' 'paper' @() ''
    $script:PaperBox=$script:Fields[$script:Fields.Count-1].control
    $script:PaperStar=New-FavoriteButton $script:PaperBox 'paper'
    if ($script:InlineStockPicker) { New-StockPicker $script:PaperBox 'paper'; New-StockStepper $script:PaperBox 'paper' }
    $onlyFavorites=New-Object Windows.Controls.CheckBox
    $onlyFavorites.Content=($script:Star+' Favorite papers only')
    $onlyFavorites.Margin='119,3,0,3'   # the check box adds 5 px of padding, so its square lines up with the lists (124 px column)
    $onlyFavorites.Add_Click({param($source,$e)
        $script:PaperFavoritesOnly=[bool]$source.IsChecked
        if ($script:Applying -or $null -eq $script:State) { return }
        $script:Applying=$true
        try { Update-StockChoices $script:State } finally { $script:Applying=$false }
    })
    # Below the paper list, so it does not sit between the search box and the list it searches.
    [void]$panel.Children.Insert($panel.Children.IndexOf($script:PaperBox.Parent)+1,$onlyFavorites)
    Add-CheckField $panel 'Scan film directly' 'options' 'scan' $false
    $script:Fields[$script:Fields.Count-1].control.Margin='-5,0,0,0'   # its square lines up with the labels above
    $script:DirectScan=$script:Fields[$script:Fields.Count-1].control
    $script:StockHint=Add-PanelText $panel ''
    $modes=Make-Choices @(,@('full','Full simulation'); ,@('fast-color','Fast color (no grain or halation)'))
    Add-ChoiceField $panel 'Simulation mode' 'recipe' 'mode' $modes 'full'
    Add-ProcessorField $panel
}
# The processor that renders (Automatic, GPU or CPU). It belongs to the app, not to a photo, so it is kept in a small file
# the worker reads before each render: <root>\.runtime\processor.json. The worker writes processor-status.json (what is available
# and what rendered the last frame), which greys out what this computer cannot do.
function Get-ProcessorFile([string]$Name) {
    return (Join-Path (Join-Path (Split-Path -Parent $script:WorkspaceRoot) '.runtime') $Name)
}
function Read-ProcessorStatus {
    try {
        $path=Get-ProcessorFile 'processor-status.json'
        if (Test-Path -LiteralPath $path) { return (Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json) }
    } catch { }
    return $null
}
function Read-ProcessorChoice {
    try {
        $path=Get-ProcessorFile 'processor.json'
        if (Test-Path -LiteralPath $path) {
            $choice=[string](Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json).choice
            if (@('auto','gpu','cpu') -contains $choice) { return $choice }
        }
    } catch { }
    return 'auto'
}
function Save-ProcessorChoice([string]$Choice) {
    try {
        $path=Get-ProcessorFile 'processor.json'
        [void][IO.Directory]::CreateDirectory((Split-Path -Parent $path))
        $temp=$path+'.tmp'
        [IO.File]::WriteAllText($temp,(ConvertTo-Json @{choice=$Choice} -Compress),(New-Object Text.UTF8Encoding($false)))
        Move-Item -LiteralPath $temp -Destination $path -Force
    } catch { }
}
function Update-ProcessorField {
    $box=$script:ProcessorBox
    if ($null -eq $box) { return }
    $status=Read-ProcessorStatus
    $options=if ($status) { $status.options } else { $null }
    $script:ProcessorApplying=$true
    try {
        foreach ($item in $box.Items) {
            $key=[string]$item.Tag
            $option=if ($options -and $key -ne 'auto' -and $key -ne 'cpu') { $options.$key } else { $null }
            # Without a status file nothing is known yet: GPU stays selectable.
            $item.IsEnabled=if ($key -eq 'gpu' -and $option) { [bool]$option.available } else { $true }
            $item.ToolTip=if ($option -and $option.detail) { [string]$option.detail } else { $null }
        }
        $choice=Read-ProcessorChoice
        foreach ($item in $box.Items) { if ([string]$item.Tag -eq $choice -and $box.SelectedItem -ne $item) { $box.SelectedItem=$item } }
    } finally { $script:ProcessorApplying=$false }
    $hint=$script:ProcessorHint
    if ($hint) {
        $using=if ($status -and $status.using) { [string]$status.using } else { '' }
        $card=if ($options -and $options.gpu -and $options.gpu.available) { [string]$options.gpu.detail } else { '' }
        $hint.Text=if ($using -eq 'GPU' -and $card) { 'Rendering on the GPU: '+$card } elseif ($using) { 'Rendering on the '+$using } elseif ($options -and $options.gpu -and !$options.gpu.available) { 'No graphics card found: the CPU renders.' } else { 'Shown after the first preview.' }
    }
}
function Add-ProcessorField($Panel) {
    $row=New-FieldRow $Panel 'Processor'
    $box=New-Object Windows.Controls.ComboBox
    [Windows.Automation.AutomationProperties]::SetName($box,'Processor')
    foreach ($item in @(@('auto','Automatic'),@('gpu','GPU'),@('cpu','CPU'))) {
        $entry=New-Object Windows.Controls.ComboBoxItem
        $entry.Content=$item[1]; $entry.Tag=$item[0]
        [void]$box.Items.Add($entry)
    }
    $box.ToolTip='Automatic uses the graphics card when there is one and the CPU otherwise. GPU and CPU force one of them; an option this computer cannot use is greyed out. The change applies from the next preview.'
    [Windows.Controls.ToolTipService]::SetShowDuration($box,60000)
    $script:ProcessorBox=$box
    $script:ProcessorApplying=$false
    $box.Add_SelectionChanged({param($source,$e)
        if ($script:ProcessorApplying -or !$source.SelectedItem) { return }
        Save-ProcessorChoice ([string]$source.SelectedItem.Tag)
    })
    [void]$row.Children.Add($box)
    $script:ProcessorHint=Add-PanelText $Panel ''
    try { Update-ProcessorField } catch { }
    # The status file changes after the first preview and when the GPU fails: look again every few seconds.
    $timer=New-Object Windows.Threading.DispatcherTimer
    $timer.Interval=[TimeSpan]::FromSeconds(3)
    $timer.Add_Tick({ try { Update-ProcessorField } catch { } })
    $timer.Start()
    $script:ProcessorTimer=$timer
}
$script:Star=[string][char]0x2605
$script:EmptyStar=[string][char]0x2606
$script:FavoritesCache=$null
function Get-FavoritesPath { return (Join-Path (Join-Path (Split-Path -Parent $script:WorkspaceRoot) 'Favorites') 'favorites.json') }
function Get-Favorites {
    # Favorite film and paper ids, kept in their own folder: Favorites\favorites.json.
    if ($script:FavoritesCache) { return $script:FavoritesCache }
    $favorites=@{film=@();paper=@()}
    try {
        $path=Get-FavoritesPath
        $old=Join-Path (Join-Path (Split-Path -Parent $script:WorkspaceRoot) 'Recipes') 'favorites.json'
        if (![IO.File]::Exists($path) -and [IO.File]::Exists($old)) {
            # An earlier test build kept the favorites next to the recipes: move them to their own folder.
            [void][IO.Directory]::CreateDirectory((Split-Path -Parent $path))
            [IO.File]::Move($old,$path)
        }
        if ([IO.File]::Exists($path)) {
            $data=[IO.File]::ReadAllText($path,[Text.Encoding]::UTF8).TrimStart([char]0xFEFF) | ConvertFrom-Json -ErrorAction Stop
            foreach ($kind in @('film','paper')) { if ($data.$kind) { $favorites[$kind]=@($data.$kind | ForEach-Object { [string]$_ }) } }
        }
    } catch { [Diagnostics.Debug]::WriteLine($_.Exception.Message) }
    $script:FavoritesCache=$favorites
    return $favorites
}
function Save-Favorites($Favorites) {
    $script:FavoritesCache=$Favorites
    try {
        $path=Get-FavoritesPath
        [void][IO.Directory]::CreateDirectory((Split-Path -Parent $path))
        $parts=foreach ($kind in @('film','paper')) { '"'+$kind+'":['+((@($Favorites[$kind]) | ForEach-Object { ([string]$_ | ConvertTo-Json -Compress) }) -join ',')+']' }
        [IO.File]::WriteAllText($path,('{'+($parts -join ',')+'}'),(New-Object Text.UTF8Encoding($false)))
    } catch { Show-Notice ('Could not save favorites: '+$_.Exception.Message) }
}
function Switch-Favorite([string]$Kind) {
    # Add the film (or paper) now selected to the favorites, or remove it.
    if ($null -eq $script:State) { return }
    $id=[string](Get-FieldValue $script:State recipe $Kind '')
    if (!$id) { return }
    $favorites=Get-Favorites
    $list=@($favorites[$Kind])
    if ($list -ccontains $id) { $list=@($list | Where-Object { $_ -cne $id }) } else { $list=@($list)+$id }
    $favorites[$Kind]=$list
    Save-Favorites $favorites
    $script:Applying=$true
    try { Update-StockChoices $script:State } finally { $script:Applying=$false }
}
function Set-StarLook($Button,[bool]$On) {
    # Outline star = not a favorite, solid grey star = favorite (same grey as the other controls).
    $grey=[Windows.Media.SolidColorBrush]::new([Windows.Media.ColorConverter]::ConvertFromString('#D0D0D0'))
    $star=$Button.Content
    $star.Stroke=$grey
    $star.Fill=$(if ($On) {$grey} else {[Windows.Media.Brushes]::Transparent})
}
function New-FavoriteButton($Combo,[string]$Kind) {
    $button=New-Object Windows.Controls.Button
    $star=New-Object Windows.Shapes.Path
    $star.Data=[Windows.Media.Geometry]::Parse('M 8,0.5 L 10.1,5.7 L 15.6,6.1 L 11.4,9.7 L 12.7,15.1 L 8,12.2 L 3.3,15.1 L 4.6,9.7 L 0.4,6.1 L 5.9,5.7 Z')
    $star.Width=14;$star.Height=14;$star.Stretch='Uniform'
    $star.StrokeThickness=1.3;$star.StrokeLineJoin='Round'
    $star.Stroke=[Windows.Media.SolidColorBrush]::new([Windows.Media.ColorConverter]::ConvertFromString('#D0D0D0'))
    $star.Fill=[Windows.Media.Brushes]::Transparent
    $button.Content=$star
    $button.Width=27;$button.Height=27
    $button.Padding='0'
    $button.Margin='0,0,4,0'
    $button.Tag=$Kind
    $button.ToolTip='Add to favorites'
    [Windows.Controls.DockPanel]::SetDock($button,'Right')
    $button.Add_Click({param($source,$e) Switch-Favorite ([string]$source.Tag)})
    $row=$Combo.Parent
    $row.Children.Insert($row.Children.IndexOf($Combo),$button)
    return $button
}
function Test-SearchWords([string]$Title,[string]$Query) {
    foreach ($word in $Query.Split(@(' '),[StringSplitOptions]::RemoveEmptyEntries)) {
        if ($Title.IndexOf($word,[StringComparison]::OrdinalIgnoreCase) -lt 0) { return $false }
    }
    return $true
}
function New-ThemedList {
    $list=New-Object Windows.Controls.ListBox
    $list.MaxHeight=170
    $list.Margin='100,2,0,4'
    try { $list.ItemContainerStyle=$script:Window.FindResource('GreyListItem') } catch { [Diagnostics.Debug]::WriteLine($_.Exception.Message) }
    $list.Background=$script:Window.FindResource('Field')
    $list.Foreground=$script:Window.FindResource('Text')
    $list.BorderBrush=$script:Window.FindResource('Line')
    $highlight=[Windows.Media.SolidColorBrush]::new([Windows.Media.ColorConverter]::ConvertFromString('#5A5A5A'))
    $light=[Windows.Media.SolidColorBrush]::new([Windows.Media.ColorConverter]::ConvertFromString('#E4E4E4'))
    $list.Resources.Add([Windows.SystemColors]::HighlightBrushKey,$highlight)
    $list.Resources.Add([Windows.SystemColors]::InactiveSelectionHighlightBrushKey,$highlight)
    $list.Resources.Add([Windows.SystemColors]::HighlightTextBrushKey,$light)
    $list.Resources.Add([Windows.SystemColors]::InactiveSelectionHighlightTextBrushKey,$light)
    return $list
}
function New-StockSearch($Panel,[string]$Label,[string]$Which) {
    # Type words to narrow the Film or Paper list (every word must appear in the name).
    # The matches are listed right below the box: click one to choose it. Esc clears.
    $row=New-FieldRow $Panel $Label
    $box=New-Object Windows.Controls.TextBox
    $box.Tag=$Which
    $box.ToolTip='Type to search. Click a match to choose it. Press Esc to clear.'
    [Windows.Automation.AutomationProperties]::SetName($box,$Label)
    $box.Add_TextChanged({param($source,$e)
        $script:StockSearch[[string]$source.Tag]=[string]$source.Text
        if ($script:Applying -or $null -eq $script:State) { return }
        $script:Applying=$true
        try { Update-StockChoices $script:State } finally { $script:Applying=$false }
    })
    $box.Add_PreviewKeyDown({param($source,$e)
        if ($e.Key -eq 'Escape') { $source.Text='';$e.Handled=$true }
    })
    [void]$row.Children.Add($box)
    $count=New-Object Windows.Controls.TextBlock
    $count.Foreground=$script:Window.FindResource('Muted')
    $count.FontSize=11
    $count.Margin='100,0,0,2'
    $count.Visibility='Collapsed'
    [void]$Panel.Children.Add($count)
    $script:StockCount[$Which]=$count
    $results=New-ThemedList
    $results.Visibility='Collapsed'
    $results.Tag=@{Which=$Which;Box=$box;Key=''}
    $results.Add_SelectionChanged({param($source,$e)
        try {
            $index=$source.SelectedIndex
            if ($index -lt 0) { return }
            $info=$source.Tag
            $combo=if ($info.Which -eq 'film') { $script:FilmBox } else { $script:PaperBox }
            if ($index -ge $combo.Items.Count) { return }
            $combo.SelectedIndex=$index
            $info.Box.Text=''
        } catch { Show-Notice ('Search list error: '+$_.Exception.Message) }
    })
    [void]$Panel.Children.Add($results)
    $script:StockResults[$Which]=$results
    return $box
}
# Film and Paper as one field each: the name of the current film (or paper) with its arrow and star, like a normal list. The
# list floats over the panel just under the field (it does not move anything). Typing narrows it (every word must appear in the
# name); the arrow shows every name; a click, or the arrows and Enter, chooses one. A click anywhere else closes it.
# The Film / Paper ComboBox stays in the row, hidden: it still holds the data, the undo and the edits.
function Step-Stock($Combo,[string]$Which,[int]$Direction) {
    # One name up or down the list as it is now (Film type and favorite filters included), without opening it.
    $count=$Combo.Items.Count
    if ($count -lt 1 -or !$Combo.IsEnabled) { return }
    $at=$Combo.SelectedIndex
    $to=$(if ($at -lt 0) { 0 } else { [Math]::Max(0,[Math]::Min($count-1,$at+$Direction)) })
    if ($to -ne $at) { $Combo.SelectedIndex=$to }
    Update-StockPicker $Which
}
function New-StockStepper($Combo,[string]$Which) {
    # Two narrow arrows in the free space left of the field, as tall as the field together: up = previous name, down = next.
    # The negative left margin cancels their width, so nothing else in the row moves.
    $row=$Combo.Parent
    $converter=[Windows.Media.BrushConverter]::new()
    $column=New-Object Windows.Controls.StackPanel
    $column.Width=20; $column.Height=27; $column.Margin='-20,0,0,0'; $column.VerticalAlignment='Center'
    $label=$(if ($Which -eq 'film') { 'film' } else { 'paper' })
    foreach ($item in @(@(-1,'M 0 4 L 4 0 L 8 4',"Previous $label"),@(1,'M 0 0 L 4 4 L 8 0',"Next $label"))) {
        $button=New-Object Windows.Controls.Button
        $button.Width=20; $button.Height=13; $button.MinWidth=0; $button.MinHeight=0; $button.Padding='0'; $button.Focusable=$false
        $button.Margin=$(if ($item[0] -lt 0) { '0,0,0,1' } else { '0' })
        $chevron=New-Object Windows.Shapes.Path
        $chevron.Data=[Windows.Media.Geometry]::Parse($item[1])
        $chevron.Stroke=$converter.ConvertFromString('#D0D0D0'); $chevron.StrokeThickness=1.3
        $chevron.Width=8; $chevron.Height=4; $chevron.Stretch='Fill'
        $chevron.HorizontalAlignment='Center'; $chevron.VerticalAlignment='Center'
        $button.Content=$chevron
        $button.Tag=@{Combo=$Combo;Which=$Which;Direction=[int]$item[0]}
        $button.Add_Click({param($source,$e) try { Step-Stock $source.Tag.Combo $source.Tag.Which $source.Tag.Direction } catch { Show-Notice ('Film/paper step error: '+$_.Exception.Message) } })
        [void]$column.Children.Add($button)
    }
    $binding=New-Object Windows.Data.Binding
    $binding.Path='IsEnabled'; $binding.Source=$Combo; $binding.Mode='OneWay'
    [void][Windows.Data.BindingOperations]::SetBinding($column,[Windows.UIElement]::IsEnabledProperty,$binding)
    $column.Add_IsEnabledChanged({param($source,$e) $source.Opacity=$(if ($source.IsEnabled) { 1.0 } else { 0.45 }) })
    [Windows.Controls.DockPanel]::SetDock($column,'Left')
    [void]$row.Children.Insert(1,$column)
}
function New-StockPicker($Combo,[string]$Which) {
    $row=$Combo.Parent
    $stack=New-Object Windows.Controls.StackPanel
    $converter=[Windows.Media.BrushConverter]::new()
    # One box, like the lists of the panel: the name on the left and the arrow inside the same frame, on the right.
    $outer=New-Object Windows.Controls.Border
    $outer.Height=27
    $outer.CornerRadius=[Windows.CornerRadius]::new(2)
    $outer.BorderThickness=[Windows.Thickness]::new(1)
    $outer.BorderBrush=$script:Window.FindResource('Line')
    $outer.Background=$converter.ConvertFromString('#272727')
    $head=New-Object Windows.Controls.DockPanel
    $outer.Child=$head
    $arrow=New-Object Windows.Controls.Border
    $arrow.Width=26
    $arrow.Background=[Windows.Media.Brushes]::Transparent
    $arrow.ToolTip='Show or hide the list'
    $chevron=New-Object Windows.Shapes.Path
    $chevron.Data=[Windows.Media.Geometry]::Parse('M 0 0 L 4 4 L 8 0')
    $chevron.Stroke=$converter.ConvertFromString('#D0D0D0')
    $chevron.StrokeThickness=1.3
    $chevron.HorizontalAlignment='Center'; $chevron.VerticalAlignment='Center'
    $arrow.Child=$chevron
    [Windows.Controls.DockPanel]::SetDock($arrow,'Right')
    $box=New-Object Windows.Controls.TextBox
    # No frame of its own (the outer border is the frame); the template only holds the text.
    $box.Template=[Windows.Markup.XamlReader]::Parse('<ControlTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" TargetType="TextBox"><Border Background="Transparent" Padding="{TemplateBinding Padding}"><ScrollViewer x:Name="PART_ContentHost" Focusable="False" VerticalAlignment="Center" HorizontalScrollBarVisibility="Hidden" VerticalScrollBarVisibility="Hidden"/></Border></ControlTemplate>')
    $box.Background=[Windows.Media.Brushes]::Transparent
    $box.Padding=[Windows.Thickness]::new(2,0,2,0)   # the text box counts this padding twice (measured: text sat 12 px too far in with 8)
    $box.VerticalContentAlignment='Center'
    $label=if ($Which -eq 'film') { 'film' } else { 'paper' }
    $box.ToolTip="Click to see every $label, or type to search (every word must appear in the name). Click a name, or use the arrows and Enter, to choose it. Esc cancels."
    [Windows.Automation.AutomationProperties]::SetName($box,$label)
    $list=New-ThemedList
    $list.Background=$converter.ConvertFromString('#2A2A2A')
    $list.BorderBrush=$converter.ConvertFromString('#686868')
    $list.Margin='0'
    $list.MaxHeight=230
    [Windows.Controls.ScrollViewer]::SetHorizontalScrollBarVisibility($list,'Disabled')
    try {
        $list.ItemTemplate=[Windows.Markup.XamlReader]::Parse('<DataTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"><TextBlock Text="{Binding}" ToolTip="{Binding}" ToolTipService.ShowDuration="60000" ToolTipService.InitialShowDelay="400" TextTrimming="CharacterEllipsis"/></DataTemplate>')
    } catch { [Diagnostics.Debug]::WriteLine($_.Exception.Message) }
    $popup=New-Object Windows.Controls.Primitives.Popup
    $popup.PlacementTarget=$outer
    $popup.Placement='Bottom'
    $popup.VerticalOffset=1
    $popup.StaysOpen=$true      # closed by Close-StockPicker: a click elsewhere, Esc, Tab, Enter or a pick
    $popup.Child=$list
    $p=@{Which=$Which;Combo=$Combo;Box=$box;Head=$outer;Outer=$outer;List=$list;Popup=$popup;Stack=$stack;Indexes=[int[]]@();Busy=$false;Open=$false;Typing=$false;Key=''}
    $script:StockPickers[$Which]=$p
    foreach ($element in @($box,$list,$arrow,$stack)) { $element.Tag=$p }
    try {
        [Windows.Controls.ToolTipService]::SetShowDuration($box,60000)
        [Windows.Controls.ToolTipService]::SetInitialShowDelay($box,500)
    } catch {}
    # The field is available exactly when the hidden list is (no photo: not available).
    $binding=New-Object Windows.Data.Binding
    $binding.Path='IsEnabled'; $binding.Source=$Combo; $binding.Mode='OneWay'
    [void][Windows.Data.BindingOperations]::SetBinding($stack,[Windows.UIElement]::IsEnabledProperty,$binding)

    $arrow.Add_MouseLeftButtonDown({param($source,$e)
        try {
            $e.Handled=$true
            $p=$source.Tag
            if ($p.Open) { Close-StockPicker $p }
            else {
                if (!$p.Box.IsKeyboardFocusWithin) { [void]$p.Box.Focus() }
                Set-StockPickerOpen $p $true
            }
        } catch { Show-Notice ('Film/paper list error: '+$_.Exception.Message) }
    })
    $outer.Tag=$p
    $outer.Add_MouseEnter({param($source,$e) $source.Background=[Windows.Media.BrushConverter]::new().ConvertFromString('#3D3D3D') })
    $outer.Add_MouseLeave({param($source,$e) $source.Background=[Windows.Media.BrushConverter]::new().ConvertFromString('#272727') })
    $box.Add_LostKeyboardFocus({param($source,$e) Set-StockPickerFrame $source.Tag; Show-StockNameStart $source.Tag })
    $stack.Add_IsEnabledChanged({param($source,$e) $source.Opacity=$(if ($source.IsEnabled) { 1.0 } else { 0.45 }) })
    $box.Add_PreviewMouseLeftButtonDown({param($source,$e)
        if (!$source.IsKeyboardFocusWithin) { $e.Handled=$true; [void]$source.Focus() }
        elseif (!$source.Tag.Open) { Set-StockPickerOpen $source.Tag $true }
    })
    $box.Add_GotKeyboardFocus({param($source,$e)
        try {
            $p=$source.Tag
            $source.SelectAll()
            $source.ScrollToHome()   # the name starts at the left even though all of it is selected
            Set-StockPickerFrame $p
            if (!$p.Open) { Set-StockPickerOpen $p $true }
        } catch { Show-Notice ('Film/paper list error: '+$_.Exception.Message) }
    })
    $box.Add_TextChanged({param($source,$e)
        try {
            $p=$source.Tag
            if ($p.Busy) { return }
            $p.Typing=$true
            $p.Open=$true
            Fill-StockPickerList $p
        } catch { Show-Notice ('Film/paper list error: '+$_.Exception.Message) }
    })
    $box.Add_PreviewKeyDown({param($source,$e)
        try {
            $p=$source.Tag
            switch ($e.Key) {
                'Escape' { $e.Handled=$true; Close-StockPicker $p }
                'Tab' { if ($p.Open) { Close-StockPicker $p } }
                'Return' {
                    $e.Handled=$true
                    if ($p.Open) {
                        $at=$p.List.SelectedIndex
                        if ($at -lt 0 -and $p.Typing -and $p.Indexes.Count -gt 0) { $at=0 }
                        if ($at -ge 0) { Select-StockPickerItem $p $at } else { Close-StockPicker $p }
                    }
                }
                { $_ -in 'Down','Up' } {
                    $e.Handled=$true
                    if (!$p.Open) { Set-StockPickerOpen $p $true }
                    if ($p.Indexes.Count -gt 0) {
                        $step=$(if ($e.Key -eq 'Down') { 1 } else { -1 })
                        $next=[Math]::Max(0,[Math]::Min($p.Indexes.Count-1,$p.List.SelectedIndex+$step))
                        # Only moves the highlight: the photo changes film when you press Enter or click.
                        $p.Busy=$true
                        try { $p.List.SelectedIndex=$next; $p.List.ScrollIntoView($p.List.SelectedItem) } finally { $p.Busy=$false }
                    }
                }
            }
        } catch { Show-Notice ('Film/paper list error: '+$_.Exception.Message) }
    })
    $list.Add_SelectionChanged({param($source,$e)
        try {
            $p=$source.Tag
            if ($p.Busy -or $source.SelectedIndex -lt 0) { return }
            if (!$p.Indexes.Count) {
                # "No match" is only a message.
                $p.Busy=$true
                try { $source.SelectedIndex=-1 } finally { $p.Busy=$false }
                return
            }
            Select-StockPickerItem $p $source.SelectedIndex
        } catch { Show-Notice ('Film/paper list error: '+$_.Exception.Message) }
    })
    # A click on the name that is already chosen changes nothing, so the list is closed here.
    $list.Add_PreviewMouseLeftButtonUp({param($source,$e)
        try {
            $p=$source.Tag
            $node=$e.OriginalSource
            while ($node -and $node -isnot [Windows.Controls.ListBoxItem]) {
                $parent=$null
                try { if ($node -is [Windows.Media.Visual]) { $parent=[Windows.Media.VisualTreeHelper]::GetParent($node) } } catch { $parent=$null }
                $node=$parent
            }
            if ($node -and $p.Open -and $p.Indexes.Count) { Close-StockPicker $p }
        } catch { Show-Notice ('Film/paper list error: '+$_.Exception.Message) }
    })
    [void]$head.Children.Add($arrow)
    [void]$head.Children.Add($box)
    [void]$stack.Children.Add($outer)
    [void]$stack.Children.Add($popup)
    $Combo.Visibility='Collapsed'
    $Combo.Add_SelectionChanged({ Update-StockPicker 'film'; Update-StockPicker 'paper' })
    [void]$row.Children.Add($stack)
    if (!$script:StockPickerHooked) {
        $script:StockPickerHooked=$true
        # A click anywhere outside an open list (and switching to another window) closes it.
        $script:Window.Add_PreviewMouseDown({param($sender,$e)
            try {
                foreach ($picker in @($script:StockPickers.Values)) {
                    if ($picker.Open -and !(Test-InsideStockPicker $picker $e.OriginalSource)) { Close-StockPicker $picker }
                }
            } catch { [Diagnostics.Debug]::WriteLine($_.Exception.Message) }
        })
        $script:Window.Add_Deactivated({
            try { foreach ($picker in @($script:StockPickers.Values)) { if ($picker.Open) { Close-StockPicker $picker } } } catch {}
        })
    }
}
# The frame of the field turns the lighter grey (the panel's focus colour) while you are in it or its list is open.
function Set-StockPickerFrame($p) {
    $name=$(if ($p.Box.IsKeyboardFocusWithin -or $p.Open) { 'Accent' } else { 'Line' })
    $p.Outer.BorderBrush=$script:Window.FindResource($name)
}
function Test-InsideStockPicker($p,$Source) {
    $node=$Source
    for ($n=0;$node -and $n -lt 80;$n++) {
        if ([object]::ReferenceEquals($node,$p.Head) -or [object]::ReferenceEquals($node,$p.List)) { return $true }
        $next=$null
        try {
            if ($node -is [Windows.Media.Visual]) { $next=[Windows.Media.VisualTreeHelper]::GetParent($node) }
            if (!$next -and $node -is [Windows.FrameworkContentElement]) { $next=$node.Parent }
            if (!$next -and $node -is [Windows.FrameworkElement]) { $next=$node.Parent }
        } catch { $next=$null }
        $node=$next
    }
    return $false
}
function Get-StockCurrentName($p) {
    $text=''
    if ($p.Combo.SelectedItem) { $text=[string]$p.Combo.SelectedItem.Content }
    elseif ($script:State) {
        # The photo's film may be outside the list now shown (another "Film type"): its name is still the field's name.
        $id=[string](Get-FieldValue $script:State recipe $p.Which '')
        $hit=@(Get-Items $script:State ($p.Which+'Items') | Where-Object { [string]$_.value -ceq $id } | Select-Object -First 1)
        if ($hit.Count) { $text=[string]$hit[0].title }
    }
    return ($text -replace ('^'+[regex]::Escape($script:Star)+' '),'')
}
function Get-StockPickerKey($p) {
    $query=$(if ($p.Typing) { ([string]$p.Box.Text).Trim() } else { '' })
    return ($query+"`n"+(@($p.Combo.Items | ForEach-Object { [string]$_.Content }) -join "`n"))
}
function Fill-StockPickerList($p) {
    $p.Key=Get-StockPickerKey $p
    $query=$(if ($p.Typing) { ([string]$p.Box.Text).Trim() } else { '' })
    $titles=New-Object 'Collections.Generic.List[string]'
    $found=New-Object 'Collections.Generic.List[int]'
    for ($i=0;$i -lt $p.Combo.Items.Count;$i++) {
        $title=[string]$p.Combo.Items[$i].Content
        if (Test-SearchWords $title $query) { $titles.Add($title); $found.Add($i) }
    }
    $p.Indexes=[int[]]$found.ToArray()
    $was=$p.Busy
    $p.Busy=$true
    $at=-1
    try {
        # A real list object, so a single name stays one row (a lone string would be shown letter by letter).
        $rows=New-Object 'Collections.Generic.List[string]'
        if ($titles.Count) { foreach ($t in $titles) { $rows.Add($t) } } else { $rows.Add('No match') }
        $p.List.ItemsSource=$rows
        # With nothing typed the list opens on the current name; while typing nothing is highlighted until you move to it.
        if (!$query) { $at=[Array]::IndexOf($p.Indexes,[int]$p.Combo.SelectedIndex) }
        $p.List.SelectedIndex=$at
        $p.List.Width=[Math]::Max(120.0,[double]$p.Head.ActualWidth)
    } finally { $p.Busy=$was }
    $p.Popup.IsOpen=[bool]$p.Open
    Set-StockPickerFrame $p
    if ($p.Open -and $at -ge 0) {
        # The list is measured once it is on screen: scroll to the current name after that.
        $action=[Action]({ try { if ($p.List.SelectedItem) { $p.List.ScrollIntoView($p.List.SelectedItem) } } catch {} }.GetNewClosure())
        [void]$p.List.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::Loaded,$action)
    }
}
function Set-StockPickerOpen($p,[bool]$Open) {
    $p.Open=$Open
    if ($Open) { Fill-StockPickerList $p } else { $p.Popup.IsOpen=$false; Set-StockPickerFrame $p }
}
# A name set in code leaves the caret (and the visible part of a long name) at the end; show the start instead.
function Show-StockNameStart($p) {
    try { $p.Box.CaretIndex=0; $p.Box.ScrollToHome() } catch {}
}
function Close-StockPicker($p) {
    $p.Typing=$false
    Set-StockPickerOpen $p $false
    $p.Busy=$true
    try { $p.Box.Text=Get-StockCurrentName $p } finally { $p.Busy=$false }
    Show-StockNameStart $p
}
function Select-StockPickerItem($p,[int]$ListIndex) {
    if ($ListIndex -lt 0 -or $ListIndex -ge $p.Indexes.Count) { return }
    $chosen=[int]$p.Indexes[$ListIndex]
    $p.Typing=$false
    Set-StockPickerOpen $p $false
    if ($p.Combo.SelectedIndex -ne $chosen) { $p.Combo.SelectedIndex=$chosen }
    $p.Busy=$true
    try { $p.Box.Text=Get-StockCurrentName $p } finally { $p.Busy=$false }
    Show-StockNameStart $p
}
function Update-StockPicker([string]$Which) {
    if (!$script:StockPickers) { return }
    $p=$script:StockPickers[$Which]
    if (!$p) { return }
    $p.Busy=$true
    try {
        if (!$p.Typing) {
            $name=Get-StockCurrentName $p
            if ($p.Box.Text -cne $name) { $p.Box.Text=$name; Show-StockNameStart $p }
        }
        # Rebuilt only when the names shown change, so a refresh of the window does not undo the highlight or the scroll.
        if ($p.Open -and $p.Key -cne (Get-StockPickerKey $p)) { Fill-StockPickerList $p }
    } finally { $p.Busy=$false }
}
function Show-StockMatches([string]$Which,$Combo,[int]$Matches,[int]$Total) {
    # Tell how many names match the words typed and list them under the box.
    $query=([string]$script:StockSearch[$Which]).Trim()
    $label=$script:StockCount[$Which]
    if ($label) {
        $label.Visibility=if ($query) {'Visible'} else {'Collapsed'}
        $label.Text=if ($Matches) { "$Matches of $Total match" } else { 'No match' }
    }
    $results=$script:StockResults[$Which]
    if (!$results) { return }
    if (!$query -or !$Matches) {
        $results.Visibility='Collapsed'
        $results.Tag.Key=''
        return
    }
    $titles=@($Combo.Items | ForEach-Object { [string]$_.Content })
    $key=($titles -join "`n")
    if ($results.Tag.Key -cne $key) {
        $results.Tag.Key=$key
        $resultRows=New-Object 'Collections.Generic.List[string]'
        foreach ($t in $titles) { $resultRows.Add([string]$t) }
        $results.ItemsSource=$resultRows
    }
    $results.Visibility='Visible'
}
# Same grouping as the plugin: black and white is one category, colour keeps negative and slide apart.
function Get-FilmCategory($Film) {
    if ([string]$Film.channel -eq 'bw') { return 'bw' }
    return 'color-'+$(if ($Film.type) { [string]$Film.type } else { 'negative' })
}
function Update-StockChoices($State) {
    $filmId=Get-FieldValue $State recipe film ''
    $all=Get-Items $State 'filmItems'
    $categories=Get-Items $State 'categories'
    if (!$categories.Count) { $categories=@([pscustomobject]@{value='all';title='All films'}) }
    $favorites=Get-Favorites
    $categories=@($categories)+[pscustomobject]@{value='favorites';title=($script:Star+' Favorites')}
    Set-ChoiceListIfChanged $script:CategoryBox $categories
    $current=$all | Where-Object { $_.value -ceq $filmId } | Select-Object -First 1
    $newPhoto = [string]$State.photoId -cne $script:DisplayedPhoto
    $outside=if ($script:Category -eq 'favorites') { $favorites.film -cnotcontains [string]$current.value }
             else { (Get-FilmCategory $current) -ne $script:Category }
    if ($newPhoto -and $current -and $script:Category -ne 'all' -and $outside) { $script:Category='all' }
    Select-Value $script:CategoryBox $script:Category
    $filtered=@($all | Where-Object {
        $script:Category -eq 'all' -or ($script:Category -eq 'favorites' -and $favorites.film -ccontains [string]$_.value) -or
        (Get-FilmCategory $_) -eq $script:Category })
    $filmTotal=$filtered.Count
    $filtered=@($filtered | Where-Object { Test-SearchWords ([string]$_.title) ([string]$script:StockSearch.film) })
    $filtered=@($filtered | ForEach-Object {
        $title=[string]$_.title
        if ($favorites.film -ccontains [string]$_.value) { $title=$script:Star+' '+$title }
        [pscustomobject]@{value=$_.value;title=$title;channel=$_.channel;type=$_.type}
    })
    Set-ChoiceListIfChanged $script:FilmBox $filtered
    Select-Value $script:FilmBox $filmId
    Show-StockMatches 'film' $script:FilmBox $filtered.Count $filmTotal
    if ($script:FilmStar) {
        $on=$favorites.film -ccontains $filmId
        Set-StarLook $script:FilmStar $on
        $script:FilmStar.ToolTip=$(if ($on) {'Remove this film from favorites'} else {'Add this film to favorites'})
        $script:FilmStar.IsEnabled=[bool]$filmId
    }
    $papers=Get-Items $State 'paperItems'
    if ($current.channel) { $papers=@($papers | Where-Object { !$_.channel -or $_.channel -eq $current.channel }) }
    $paperTotal=$papers.Count
    $paperId=[string](Get-FieldValue $State recipe paper '')
    $papers=@($papers | Where-Object {
        (Test-SearchWords ([string]$_.title) ([string]$script:StockSearch.paper)) -and
        (!$script:PaperFavoritesOnly -or $favorites.paper -ccontains [string]$_.value) })
    $papers=@($papers | ForEach-Object {
        $title=[string]$_.title
        if ($favorites.paper -ccontains [string]$_.value) { $title=$script:Star+' '+$title }
        [pscustomobject]@{value=$_.value;title=$title;channel=$_.channel}
    })
    if ($script:PaperStar) {
        $on=$favorites.paper -ccontains $paperId
        Set-StarLook $script:PaperStar $on
        $script:PaperStar.ToolTip=$(if ($on) {'Remove this paper from favorites'} else {'Add this paper to favorites'})
        $script:PaperStar.IsEnabled=[bool]$paperId
    }
    Set-ChoiceListIfChanged $script:PaperBox $papers
    Show-StockMatches 'paper' $script:PaperBox $papers.Count $paperTotal
    Select-Value $script:PaperBox (Get-FieldValue $State recipe paper '')
    $script:StockHint.Text=[string](Read-Member $State 'stockHint' '')
    Update-StockPicker 'film'
    Update-StockPicker 'paper'
    # Experimental thin bar: film and paper of this photo, always visible.
    try {
        $filmTitle=[string]$current.title
        $allPapers=Get-Items $State 'paperItems'
        $paperItem=@($allPapers | Where-Object { [string]$_.value -ceq $paperId } | Select-Object -First 1)
        $paperTitle=if ($paperItem.Count) { [string]$paperItem[0].title } else { '' }
        $filmTitle=[string]@($current)[0].title
        $scan=[bool](Get-FieldValue $State options scan $false)
        $forced=[bool](Read-Member $State 'forcedScan' $false)
        $direct=$forced -or $scan
        $conv=[Windows.Media.BrushConverter]::new()
        $tb=$script:Controls.StockBarText
        $tb.Inlines.Clear()
        if (!$filmId) {
            $run=New-Object Windows.Documents.Run 'No photo'; $run.Foreground=$conv.ConvertFromString('#B3B3B3'); [void]$tb.Inlines.Add($run)
            $text='No photo'
        } else {
            $run=New-Object Windows.Documents.Run $filmTitle; $run.FontWeight='SemiBold'; $run.Foreground=$conv.ConvertFromString('#FFFFFF'); [void]$tb.Inlines.Add($run)
            $text=$filmTitle
            if (!$direct -and $paperTitle) {
                $on=New-Object Windows.Documents.Run '  on  '; $on.Foreground=$conv.ConvertFromString('#8A8A8A'); [void]$tb.Inlines.Add($on)
                $pr=New-Object Windows.Documents.Run $paperTitle; $pr.Foreground=$conv.ConvertFromString('#B3B3B3'); [void]$tb.Inlines.Add($pr)
                $text="$filmTitle on $paperTitle"
            }
            if ($scan -and !$forced) {
                $sr=New-Object Windows.Documents.Run '  ·  Scan'; $sr.Foreground=$conv.ConvertFromString('#B3B3B3'); [void]$tb.Inlines.Add($sr)
                $text+='  ·  Scan'
            }
        }
        $tb.ToolTip=$text
    } catch { [Diagnostics.Debug]::WriteLine($_.Exception.Message) }
}
function Open-StockSection {
    # Opens Film and paper and scrolls to it; a second click goes back to where the panel was.
    try {
    $scroll=$script:Controls.RailScroll
    if (!$scroll -or !$script:StockExpander) { return }
    $script:StockExpander.IsExpanded=$true
    $script:StockExpander.UpdateLayout()
    $target=[double]$script:StockExpander.TransformToAncestor($script:Controls.Rail).Transform([Windows.Point]::new(0,0)).Y
    if ($null -ne $script:StockReturn -and [Math]::Abs($scroll.VerticalOffset-$target) -lt 3) {
        $scroll.ScrollToVerticalOffset([double]$script:StockReturn)
        $script:StockReturn=$null
    } else {
        $script:StockReturn=[double]$scroll.VerticalOffset
        $scroll.ScrollToVerticalOffset($target)
    }
    } catch { Show-Notice ('Could not open Film and paper: '+$_.Exception.Message) }
}
function Get-FontChoices {
    # Fast version: list the two font folders once and look the registry names up in that set, instead of two file checks per font.
    $present=New-Object 'Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($dir in @([IO.Path]::Combine($env:LOCALAPPDATA,'Microsoft\Windows\Fonts'),[IO.Path]::Combine($env:WINDIR,'Fonts'))) {
        try { if ([IO.Directory]::Exists($dir)) { foreach ($path in [IO.Directory]::GetFiles($dir)) { [void]$present.Add([IO.Path]::GetFileName($path)) } } } catch {}
    }
    $seen=New-Object 'Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $files=New-Object 'Collections.Generic.List[string]'
    $titles=New-Object 'Collections.Generic.List[string]'
    foreach ($hive in @([Microsoft.Win32.Registry]::CurrentUser,[Microsoft.Win32.Registry]::LocalMachine)) {
        $key=$null
        try { $key=$hive.OpenSubKey('SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts') } catch {}
        if (!$key) { continue }
        try {
            foreach ($label in $key.GetValueNames()) {
                $file=[IO.Path]::GetFileName([string]$key.GetValue($label))
                if ($file -notmatch '\.(ttf|ttc|otf)$' -or !$present.Contains($file) -or !$seen.Add($file)) { continue }
                $files.Add($file); $titles.Add(($label -replace ' \((TrueType|OpenType)\)$',''))
            }
        } finally { $key.Close() }
    }
    $order=[int[]]@()
    if ($files.Count) {
        $order=[int[]](0..($files.Count-1))
        [Array]::Sort([string[]]$titles.ToArray(),$order,[StringComparer]::CurrentCultureIgnoreCase)
    }
    [pscustomobject]@{value='auto';title='Default font'}
    foreach ($i in $order) { [pscustomobject]@{value=$files[$i];title=$titles[$i]} }
}
function Invoke-InstantLook([string]$Stock) {
    # The instant buttons replace the film, paper and border of the photo, so ask first.
    $what=if ($Stock -eq 'color') {'Kodak Portra 400 on Kodak Portra Endura paper with a warm white instant border'} else {'Kodak Double-X 5222 on Kodak Print Film 2302 with a white instant border'}
    $answer=[Windows.MessageBox]::Show("This changes the film, paper and border of this photo to: $what. Your other adjustments stay. Apply it?",'Instant look','YesNo','Question')
    if ($answer -ne 'Yes') { return }
    Flush-Ranges; $script:Category='all'; [void](Send-UiAction instant @{stock=$Stock})
}
function Add-PaperSection($Rail) {
    $p=New-FrameGroup $Rail 'Paper border'
    $combos=New-Object Windows.Controls.WrapPanel
    [void]$p.Children.Add($combos)
    [void](Add-PanelButton $combos 'Instant · warm color' { Invoke-InstantLook 'color' })
    [void](Add-PanelButton $combos 'Instant · black and white' { Invoke-InstantLook 'bw' })
    Add-ChoiceField $p 'Border style' printing paperLayout (Make-Choices @(,@('even','Even on all sides');,@('instant','Instant wide bottom'))) 'even'
    Add-ChoiceField $p 'Paper color' printing paperBorder (Make-Choices @(,@('auto','Auto at print');,@('none','Off');,@('white','White');,@('warm','Warm white');,@('black','Black');,@('custom','Custom'))) 'none'
    Add-RangeField $p 'Border / short edge %' printing paperMargin 0 30 .035 .1 $null 100
    Add-TextField $p 'Custom color' printing paperColor '#F7F3E9'
    Add-ChoiceField $p 'Instant frame' printing instantFrame (Make-Choices @(,@('original','Original ratio');,@('square','Square 1:1'))) 'original'
    Add-RangeField $p 'Framing position' printing instantPosition -1 1 0 .01
    Add-TextField $p 'Bottom caption' printing paperCaption ''
    Add-ChoiceField $p 'Caption font' printing captionFont $script:FontChoices 'auto'
    [void](Add-PanelText $p 'Use {date} in the caption to insert the capture date.')
}
function Add-WatermarkSection($Rail) {
    $p=New-FrameGroup $Rail 'Custom watermark'
    Add-ChoiceField $p 'Type' printing watermark (Make-Choices @(,@('off','Off');,@('text','Text');,@('png','PNG image'))) 'off'
    Add-TextField $p 'Watermark text' printing watermarkText ''
    Add-ChoiceField $p 'Text font' printing watermarkFont $script:FontChoices 'auto'
    Add-TextField $p 'Text color' printing watermarkColor '#FFFFFF'
    Add-TextField $p 'PNG full path' printing watermarkPng ''
    Add-ChoiceField $p 'Position' printing watermarkPosition (Make-Choices @(,@('tl','Top left');,@('tr','Top right');,@('center','Center');,@('bl','Bottom left');,@('br','Bottom right'))) 'br'
    Add-RangeField $p 'Size / short edge %' printing watermarkSize 1 50 .12 1 $null 100
    Add-RangeField $p 'Opacity %' printing watermarkOpacity 0 100 .7 1 $null 100
}
function Add-FilmPresetSection($Rail) {
    # A collapsed group inside Film and paper (not a section of its own).
    $panel=New-FrameGroup $script:StockPanel 'Film recipes'
    $script:FilmPresetBox=New-RecipePicker $panel 'film' 'Search'
    $row=New-Object Windows.Controls.WrapPanel;[void]$panel.Children.Add($row)
    foreach ($pair in @(,@('current','Apply to current');,@('selection','Apply to selection'))) {
        $button=Add-PanelButton $row $pair[1] {param($button,$e)
            $picked=Get-PickedRecipe 'film'
            if (!$picked) { Show-Notice 'Pick a film recipe first (click the arrow next to the search box).';return }
            Flush-Ranges
            $script:Category='all'
            [void](Send-UiAction filmPreset @{operation=$button.Tag;name=$picked})
        }
        $button.Tag=$pair[0]
    }
    $row=New-FieldRow $panel 'Recipe name'
    $script:FilmPresetName=New-Object Windows.Controls.TextBox
    [void]$row.Children.Add($script:FilmPresetName)
    [void](Add-PanelButton $panel 'Save current recipe (updates if same name)' {
        $name=$script:FilmPresetName.Text.Trim()
        if (!$name) { Show-Notice 'Enter a film recipe name.';return }
        Flush-Ranges
        if (!(Test-RecipeKey $name)) { Show-Notice 'That name cannot be used. Avoid \ : * ? " < > | and a trailing dot. Use / to put it in a folder, e.g. Travel/Beach.';return }
        [void](Send-UiAction filmPreset @{operation='save';name=$name})
    })
    [void](Add-PanelText $panel 'Type in the search box to filter. Right-click a recipe in the list to rename, delete or export it. Names like Travel/Beach are kept in a folder.')
}
function Get-RecipeRoot {
    return (Join-Path (Split-Path -Parent $script:WorkspaceRoot) 'Recipes')
}
function Get-RecipeFolder([string]$Kind) {
    return (Join-Path (Get-RecipeRoot) $(if ($Kind -eq 'film') {'Film'} else {'Output'}))
}
function Test-RecipeKey([string]$Key) {
    # Same rules as RecipeFiles.lua: "Folder/Name", every part must be a usable Windows file name.
    if (!$Key -or $Key.Length -gt 200) { return $false }
    foreach ($part in $Key.Split('/')) {
        if ($part.Length -lt 1 -or $part.Length -gt 100 -or $part -ne $part.Trim() -or $part.EndsWith('.') -or
            $part -match '[\\:*?"<>|\x00-\x1f]' -or $part -match '(?i)^(con|prn|aux|nul|com[1-9]|lpt[1-9])(\..*)?$') { return $false }
    }
    return $true
}
function ConvertTo-RecipeKey([string]$Text) {
    $parts=@()
    foreach ($part in ($Text -split '[\\/]')) {
        $clean=(($part -replace '[\\:*?"<>|\x00-\x1f]','-').Trim() -replace '\.+$','').Trim()
        if ($clean.Length -gt 100) { $clean=$clean.Substring(0,100).Trim() }
        if ($clean -match '(?i)^(con|prn|aux|nul|com[1-9]|lpt[1-9])(\..*)?$') { $clean='Recipe '+$clean }
        if ($clean) { $parts+=$clean }
    }
    if (!$parts.Count) { return 'Recipe' }
    return ($parts -join '/')
}
function Get-RecipePath([string]$Kind,[string]$Key) {
    return (Join-Path (Get-RecipeFolder $Kind) (($Key -replace '/','\')+'.json'))
}
function Get-PickedRecipe([string]$Kind) {
    $picker=$script:RecipePickers[$Kind]
    $text=([string]$picker.Box.Text).Trim()
    foreach ($name in $picker.All) { if ($name -ceq $text) { return $name } }
    foreach ($name in $picker.All) { if ($name -ieq $text) { return $name } }
    $selected=[string]$picker.List.SelectedItem
    if (!$text -and $selected -and ($picker.All -ccontains $selected)) { return $selected }
    return $null
}
function Set-RecipeList([string]$Kind,$Incoming) {
    $picker=$script:RecipePickers[$Kind]
    if (!$picker) { return }
    $names=@($Incoming | Where-Object { $null -ne $_ } | ForEach-Object { [string]$_ })
    $same=$picker.All.Count -eq $names.Count
    if ($same) {
        for ($i=0;$i -lt $names.Count;$i++) { if ($picker.All[$i] -cne $names[$i]) { $same=$false;break } }
    }
    if ($same) { return }
    $picker.All=[string[]]$names
    Update-RecipeFilter $picker
}
function Set-RecipeFrame($Picker) {
    $name=$(if ($Picker.Box.IsKeyboardFocusWithin -or $Picker.Open) { 'Accent' } else { 'Line' })
    $Picker.Outer.BorderBrush=$script:Window.FindResource($name)
}
function Set-RecipeListOpen($Picker,[bool]$Open) {
    $Picker.Open=$Open
    if ($Open) { $Picker.List.Width=[Math]::Max(120.0,[double]$Picker.Outer.ActualWidth) }
    $Picker.Popup.IsOpen=($Open -and $Picker.Shown -gt 0)
    Set-RecipeFrame $Picker
}
function Select-RecipeItem($Picker,[string]$Name) {
    # Choosing a recipe puts its name in the box and closes the list.
    if (!$Name) { return }
    $Picker.Picked=$Name
    $Picker.Busy=$true
    try { $Picker.Box.Text=$Name } finally { $Picker.Busy=$false }
    Update-RecipeFilter $Picker
    Set-RecipeListOpen $Picker $false
}
function Update-RecipeFilter($Picker) {
    # Show only the recipes that contain every word typed in the search box.
    $text=([string]$Picker.Box.Text).Trim()
    # Show the whole list only when the text is the name just picked from it, not when the user typed it.
    $exact=[bool]$Picker.Picked -and ([string]$Picker.Box.Text -ceq [string]$Picker.Picked)
    $shown=@($Picker.All)
    if ($text -and !$exact) {
        $words=@($text.Split(@(' '),[StringSplitOptions]::RemoveEmptyEntries))
        $shown=@($Picker.All | Where-Object {
            $name=$_
            foreach ($word in $words) { if ($name.IndexOf($word,[StringComparison]::OrdinalIgnoreCase) -lt 0) { return $false } }
            return $true
        })
    }
    $keep=[string]$Picker.List.SelectedItem
    $Picker.Shown=$shown.Count
    $Picker.Busy=$true
    try {
        $rowsShown=New-Object 'Collections.Generic.List[string]'
        foreach ($t in $shown) { $rowsShown.Add([string]$t) }
        $Picker.List.ItemsSource=$rowsShown
        if ($keep -and ($shown -ccontains $keep)) { $Picker.List.SelectedItem=$keep }
    } finally { $Picker.Busy=$false }
    Set-RecipeListOpen $Picker $Picker.Open
}
function New-RecipePicker($Panel,[string]$Kind,[string]$Label) {
    # Same field as Film and Paper: one box with the arrow inside, and a floating list of recipes below it.
    $row=New-FieldRow $Panel $Label
    try { $row.Children[0].VerticalAlignment='Center' } catch {}
    $stack=New-Object Windows.Controls.StackPanel
    $converter=[Windows.Media.BrushConverter]::new()
    $outer=New-Object Windows.Controls.Border
    $outer.Height=27
    $outer.CornerRadius=[Windows.CornerRadius]::new(2)
    $outer.BorderThickness=[Windows.Thickness]::new(1)
    $outer.BorderBrush=$script:Window.FindResource('Line')
    $outer.Background=$converter.ConvertFromString('#272727')
    $head=New-Object Windows.Controls.DockPanel
    $outer.Child=$head
    $arrow=New-Object Windows.Controls.Border
    $arrow.Width=26
    $arrow.Background=[Windows.Media.Brushes]::Transparent
    $arrow.ToolTip='Show or hide the list of recipes'
    $chevron=New-Object Windows.Shapes.Path
    $chevron.Data=[Windows.Media.Geometry]::Parse('M 0 0 L 4 4 L 8 0')
    $chevron.Stroke=$converter.ConvertFromString('#D0D0D0')
    $chevron.StrokeThickness=1.3
    $chevron.HorizontalAlignment='Center'; $chevron.VerticalAlignment='Center'
    $arrow.Child=$chevron
    [Windows.Controls.DockPanel]::SetDock($arrow,'Right')
    $box=New-Object Windows.Controls.TextBox
    $box.Template=[Windows.Markup.XamlReader]::Parse('<ControlTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" TargetType="TextBox"><Border Background="Transparent" Padding="{TemplateBinding Padding}"><ScrollViewer x:Name="PART_ContentHost" Focusable="False" VerticalAlignment="Center" HorizontalScrollBarVisibility="Hidden" VerticalScrollBarVisibility="Hidden"/></Border></ControlTemplate>')
    $box.Background=[Windows.Media.Brushes]::Transparent
    $box.Padding=[Windows.Thickness]::new(2,0,2,0)   # the text box counts this padding twice (measured: text sat 12 px too far in with 8)
    $box.VerticalContentAlignment='Center'
    $box.ToolTip='Type to search, or open the list. Right-click a recipe to rename, delete or export it. Esc clears.'
    [Windows.Automation.AutomationProperties]::SetName($box,($Label+' recipes'))
    $list=New-ThemedList
    $list.Background=$converter.ConvertFromString('#2A2A2A')
    $list.BorderBrush=$converter.ConvertFromString('#686868')
    $list.Margin='0'
    $list.MaxHeight=230
    [Windows.Controls.ScrollViewer]::SetHorizontalScrollBarVisibility($list,'Disabled')
    try {
        $list.ItemTemplate=[Windows.Markup.XamlReader]::Parse('<DataTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"><TextBlock Text="{Binding}" TextTrimming="CharacterEllipsis"/></DataTemplate>')
    } catch { [Diagnostics.Debug]::WriteLine($_.Exception.Message) }
    $list.ToolTip='Right-click a recipe to rename, delete or export it.'
    $popup=New-Object Windows.Controls.Primitives.Popup
    $popup.PlacementTarget=$outer
    $popup.Placement='Bottom'
    $popup.VerticalOffset=1
    $popup.StaysOpen=$true      # closed by Set-RecipeListOpen: a click elsewhere, Esc, Tab, Enter or a pick
    $popup.Child=$list
    $picker=@{Kind=$Kind;Box=$box;List=$list;Stack=$stack;Head=$outer;Outer=$outer;Popup=$popup;All=[string[]]@();Busy=$false;Open=$false;MenuOpen=$false;Shown=0;Label=$null;Picked=''}
    foreach ($element in @($box,$list,$arrow,$stack,$outer)) { $element.Tag=$picker }
    $script:RecipePickers[$Kind]=$picker
    try {
        [Windows.Controls.ToolTipService]::SetShowDuration($box,60000)
        [Windows.Controls.ToolTipService]::SetInitialShowDelay($box,500)
    } catch {}
    $outer.Add_MouseEnter({param($source,$e) $source.Background=[Windows.Media.BrushConverter]::new().ConvertFromString('#3D3D3D') })
    $outer.Add_MouseLeave({param($source,$e) $source.Background=[Windows.Media.BrushConverter]::new().ConvertFromString('#272727') })
    $arrow.Add_MouseLeftButtonDown({param($source,$e)
        try {
            $e.Handled=$true
            $p=$source.Tag
            if ($p.Open) { Set-RecipeListOpen $p $false }
            else {
                if (!$p.Box.IsKeyboardFocusWithin) { $p.Busy=$true; try { [void]$p.Box.Focus() } finally { $p.Busy=$false } }
                Update-RecipeFilter $p
                Set-RecipeListOpen $p $true
            }
        } catch { Show-Notice ('Recipe list error: '+$_.Exception.Message) }
    })
    $box.Add_PreviewMouseLeftButtonDown({param($source,$e)
        if (!$source.IsKeyboardFocusWithin) { $e.Handled=$true; [void]$source.Focus() }
        elseif (!$source.Tag.Open) { Update-RecipeFilter $source.Tag; Set-RecipeListOpen $source.Tag $true }
    })
    $box.Add_GotKeyboardFocus({param($source,$e)
        try {
            $p=$source.Tag
            Set-RecipeFrame $p
            if (!$p.Open) { Update-RecipeFilter $p; Set-RecipeListOpen $p $true }
        } catch { Show-Notice ('Recipe list error: '+$_.Exception.Message) }
    })
    $box.Add_LostKeyboardFocus({param($source,$e) Set-RecipeFrame $source.Tag })
    $box.Add_TextChanged({param($source,$e)
        try {
            $p=$source.Tag
            if ($p.Busy) { return }
            $p.Picked=''
            $p.Open=$true
            Update-RecipeFilter $p
        } catch { Show-Notice ('Recipe list error: '+$_.Exception.Message) }
    })
    $box.Add_PreviewKeyDown({param($source,$e)
        try {
            $p=$source.Tag
            switch ($e.Key) {
                'Escape' {
                    $e.Handled=$true
                    if ($source.Text) { $source.Text='' } else { Set-RecipeListOpen $p $false }
                }
                'Tab' { if ($p.Open) { Set-RecipeListOpen $p $false } }
                'Return' {
                    if ($p.Open -and $p.List.SelectedItem) {
                        $e.Handled=$true
                        Select-RecipeItem $p ([string]$p.List.SelectedItem)
                    }
                }
                { $_ -in 'Down','Up' } {
                    $e.Handled=$true
                    if (!$p.Open) { Update-RecipeFilter $p; Set-RecipeListOpen $p $true }
                    if ($p.List.Items.Count -gt 0) {
                        $step=$(if ($e.Key -eq 'Down') { 1 } else { -1 })
                        $next=[Math]::Max(0,[Math]::Min($p.List.Items.Count-1,$p.List.SelectedIndex+$step))
                        $p.Busy=$true
                        try { $p.List.SelectedIndex=$next; $p.List.ScrollIntoView($p.List.SelectedItem) } finally { $p.Busy=$false }
                    }
                }
            }
        } catch { Show-Notice ('Recipe list error: '+$_.Exception.Message) }
    })
    $list.Add_SelectionChanged({param($source,$e)
        try {
            $p=$source.Tag
            if ($p.Busy -or $null -eq $source.SelectedItem) { return }
            Select-RecipeItem $p ([string]$source.SelectedItem)
        } catch { Show-Notice ('Recipe list error: '+$_.Exception.Message) }
    })
    # A click on the recipe that is already highlighted changes nothing by itself, so the list is closed here.
    $list.Add_PreviewMouseLeftButtonUp({param($source,$e)
        try {
            $p=$source.Tag
            $node=$e.OriginalSource
            while ($node -and $node -isnot [Windows.Controls.ListBoxItem]) {
                $parent=$null
                try { if ($node -is [Windows.Media.Visual]) { $parent=[Windows.Media.VisualTreeHelper]::GetParent($node) } } catch { $parent=$null }
                $node=$parent
            }
            if ($node -and $p.Open) {
                $p.Picked=[string]$source.ItemContainerGenerator.ItemFromContainer($node)
                Select-RecipeItem $p $p.Picked
            }
        } catch { Show-Notice ('Recipe list error: '+$_.Exception.Message) }
    })
    $list.Add_PreviewMouseRightButtonDown({param($source,$e)
        $p=$source.Tag
        $node=$e.OriginalSource
        while ($node -and $node -isnot [Windows.Controls.ListBoxItem]) {
            $parent=$null
            try {
                if ($node -is [Windows.Media.Visual]) { $parent=[Windows.Media.VisualTreeHelper]::GetParent($node) }
                if (!$parent -and $node -is [Windows.FrameworkContentElement]) { $parent=$node.Parent }
            } catch { $parent=$null }
            $node=$parent
        }
        if ($node) {
            $e.Handled=$true
            $p.Busy=$true
            try { $node.IsSelected=$true } finally { $p.Busy=$false }
            Show-RecipeMenu $p.Kind ([string]$source.ItemContainerGenerator.ItemFromContainer($node)) $node
        }
    })
    [void]$head.Children.Add($arrow)
    [void]$head.Children.Add($box)
    [void]$stack.Children.Add($outer)
    [void]$stack.Children.Add($popup)
    [void]$row.Children.Add($stack)
    if (!$script:RecipePickerHooked) {
        $script:RecipePickerHooked=$true
        # A click anywhere outside an open list (and switching to another window) closes it.
        $script:Window.Add_PreviewMouseDown({param($sender,$e)
            try {
                foreach ($picker in @($script:RecipePickers.Values)) {
                    if ($picker.Open -and !$picker.MenuOpen -and !(Test-InsideStockPicker $picker $e.OriginalSource)) { Set-RecipeListOpen $picker $false }
                }
            } catch { [Diagnostics.Debug]::WriteLine($_.Exception.Message) }
        })
        $script:Window.Add_Deactivated({
            try { foreach ($picker in @($script:RecipePickers.Values)) { if ($picker.Open -and !$picker.MenuOpen) { Set-RecipeListOpen $picker $false } } } catch {}
        })
    }
    return $box
}
function Show-RecipeMenu([string]$Kind,[string]$Name,$Target) {
    if (!$Name) { return }
    $menu=New-Object Windows.Controls.ContextMenu
    $menu.PlacementTarget=$Target
    $menu.Tag=$Kind
    $script:RecipePickers[$Kind].MenuOpen=$true
    $menu.Add_Closed({param($source,$e) $script:RecipePickers[[string]$source.Tag].MenuOpen=$false})
    foreach ($entry in @(@('Rename...','rename'),@('Delete','delete'),@('Export this recipe...','export'),@('Show in folder','show'))) {
        $item=New-Object Windows.Controls.MenuItem
        $item.Header=$entry[0]
        $item.Tag=@{kind=$Kind;name=$Name;action=$entry[1]}
        $item.Add_Click({param($source,$e) Invoke-RecipeAction $source.Tag})
        [void]$menu.Items.Add($item)
    }
    $menu.IsOpen=$true
}
function Remove-EmptyRecipeFolders([string]$Kind,[string]$Folder) {
    $base=(Get-RecipeFolder $Kind).TrimEnd('\')
    while ($Folder -and $Folder.TrimEnd('\').Length -gt $base.Length -and $Folder.StartsWith($base,[StringComparison]::OrdinalIgnoreCase) -and
           [IO.Directory]::Exists($Folder) -and !@([IO.Directory]::GetFileSystemEntries($Folder)).Count) {
        [IO.Directory]::Delete($Folder)
        $Folder=Split-Path -Parent $Folder
    }
}
function Invoke-RecipeAction($Info) {
    $kind=[string]$Info.kind;$name=[string]$Info.name
    $path=Get-RecipePath $kind $name
    if (!(Test-RecipeKey $name) -or ![IO.File]::Exists($path)) {
        Show-Notice 'That recipe file was not found. Refreshing the list.'
        [void](Send-UiAction recipeRescan @{});return
    }
    try {
        switch ($Info.action) {
            'rename' {
                Add-Type -AssemblyName Microsoft.VisualBasic
                $new=([string][Microsoft.VisualBasic.Interaction]::InputBox("New name for '$name'.`nUse / to keep the recipe inside a folder, for example Travel/Beach.",'Rename recipe',$name)).Trim()
                if (!$new -or $new -ceq $name) { return }
                if (!(Test-RecipeKey $new)) { Show-Notice 'That name cannot be used. Avoid \ : * ? " < > | and end the name without a dot.';return }
                $target=Get-RecipePath $kind $new
                if ([IO.File]::Exists($target) -and $new -ine $name) { Show-Notice 'A recipe with that name already exists.';return }
                [void][IO.Directory]::CreateDirectory((Split-Path -Parent $target))
                [IO.File]::Move($path,$target)
                Remove-EmptyRecipeFolders $kind (Split-Path -Parent $path)
                Show-Notice "Renamed to '$new'."
            }
            'delete' {
                $answer=[Windows.MessageBox]::Show("Delete the recipe '$name'? The file goes to the Recycle Bin.",'Delete recipe','YesNo','Question')
                if ($answer -ne 'Yes') { return }
                Add-Type -AssemblyName Microsoft.VisualBasic
                [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($path,'OnlyErrorDialogs','SendToRecycleBin')
                Remove-EmptyRecipeFolders $kind (Split-Path -Parent $path)
                Show-Notice "Deleted '$name'."
            }
            'export' {
                $dialog=New-Object Microsoft.Win32.SaveFileDialog
                $dialog.Title='Export recipe'
                $dialog.Filter='Zilar recipe (*.json)|*.json'
                $dialog.FileName=[IO.Path]::GetFileName($path)
                if ($dialog.ShowDialog() -ne $true) { return }
                [IO.File]::Copy($path,$dialog.FileName,$true)
                Show-Notice ('Recipe exported to '+$dialog.FileName)
                return
            }
            'show' {
                Start-Process -FilePath 'explorer.exe' -ArgumentList ('/select,"'+$path+'"')
                return
            }
        }
    } catch { Show-Notice ('Could not finish: '+$_.Exception.Message) }
    [void](Send-UiAction recipeRescan @{})
}
function Test-FilmRecipeData($Data) {
    return ($null -ne $Data -and $Data.film -is [string] -and $Data.paper -is [string] -and $null -ne $Data.options -and
            $null -ne $Data.printing -and ($Data.mode -ceq 'full' -or $Data.mode -ceq 'fast-color'))
}
function Add-ImportCandidate($List,[string]$Text,[string]$Key,[string]$KindHint) {
    $text=$Text.TrimStart([char]0xFEFF)
    try { $data=$text | ConvertFrom-Json -ErrorAction Stop } catch { $List.Skipped++;return }
    if ($data -isnot [pscustomobject]) { $List.Skipped++;return }
    if ($data.format -ceq 'spektrafilm-recipes') {
        # Backup file made by the previous version: all recipes in one file.
        foreach ($pair in @(@('film','filmRecipes'),@('output','outputRecipes'))) {
            $records=$data.($pair[1])
            if ($records) {
                foreach ($property in $records.PSObject.Properties) {
                    if ($pair[0] -eq 'film' -and !(Test-FilmRecipeData $property.Value)) { $List.Skipped++;continue }
                    $List.Items.Add(@{kind=$pair[0];key=(ConvertTo-RecipeKey $property.Name);text=($property.Value | ConvertTo-Json -Depth 64)})
                }
            }
        }
        return
    }
    $kind=$KindHint
    if (!$kind) { $kind=if (Test-FilmRecipeData $data) {'film'} elseif ($null -ne $data.format -or $null -ne $data.edge) {'output'} else {''} }
    if (!$kind -or ($kind -eq 'film' -and !(Test-FilmRecipeData $data))) { $List.Skipped++;return }
    if (!(Test-RecipeKey $Key)) { $Key=ConvertTo-RecipeKey $Key }
    $List.Items.Add(@{kind=$kind;key=$Key;text=$text})
}
function Import-RecipeBackup {
    $dialog=New-Object Microsoft.Win32.OpenFileDialog
    $dialog.Title='Import recipes'
    $dialog.Filter='Recipe files (*.json;*.zip)|*.json;*.zip'
    $dialog.Multiselect=$true
    if ($dialog.ShowDialog() -ne $true) { return }
    $found=@{Items=(New-Object Collections.ArrayList);Skipped=0}
    try {
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        foreach ($file in $dialog.FileNames) {
            if ([IO.Path]::GetExtension($file) -ieq '.zip') {
                $zip=[IO.Compression.ZipFile]::OpenRead($file)
                try {
                    foreach ($entry in $zip.Entries) {
                        if ($entry.Name -inotlike '*.json') { continue }
                        if ($entry.Name -ieq 'favorites.json') { continue }
                        $parts=@($entry.FullName -split '[\\/]' | Where-Object { $_ })
                        $hint='';if ($parts.Count -gt 1 -and $parts[0] -ieq 'Film') { $hint='film';$parts=$parts[1..($parts.Count-1)] }
                        elseif ($parts.Count -gt 1 -and $parts[0] -ieq 'Output') { $hint='output';$parts=$parts[1..($parts.Count-1)] }
                        $reader=New-Object IO.StreamReader($entry.Open(),[Text.Encoding]::UTF8)
                        try { $text=$reader.ReadToEnd() } finally { $reader.Dispose() }
                        $key=[IO.Path]::GetFileNameWithoutExtension($entry.Name)
                        if ($parts.Count -gt 1) { $key=(($parts[0..($parts.Count-2)] -join '/')+'/'+$key) }
                        Add-ImportCandidate $found $text $key $hint
                    }
                } finally { $zip.Dispose() }
            } else {
                Add-ImportCandidate $found ([IO.File]::ReadAllText($file,[Text.Encoding]::UTF8)) ([IO.Path]::GetFileNameWithoutExtension($file)) ''
            }
        }
    } catch { Show-Notice ('Could not read the selected file: '+$_.Exception.Message);return }
    if (!$found.Items.Count) { Show-Notice 'No usable recipes were found in the selected file(s).';return }
    $replace=0
    foreach ($item in $found.Items) { if ([IO.File]::Exists((Get-RecipePath $item.kind $item.key))) { $replace++ } }
    $message="Import $($found.Items.Count) recipe(s)?"
    if ($replace) { $message+=" $replace with the same name will be replaced." }
    if ($found.Skipped) { $message+=" $($found.Skipped) unusable file(s) will be skipped." }
    if ([Windows.MessageBox]::Show($message,'Import recipes','YesNo','Question') -ne 'Yes') { return }
    $utf8=New-Object Text.UTF8Encoding($false)
    try {
        foreach ($item in $found.Items) {
            $path=Get-RecipePath $item.kind $item.key
            [void][IO.Directory]::CreateDirectory((Split-Path -Parent $path))
            [IO.File]::WriteAllText($path,[string]$item.text,$utf8)
        }
    } catch { Show-Notice ('Import stopped: '+$_.Exception.Message) }
    [void](Send-UiAction recipeRescan @{})
    Show-Notice "Imported $($found.Items.Count) recipe(s)."
}
function Export-RecipeBackup {
    $root=Get-RecipeRoot
    if (![IO.Directory]::Exists($root) -or !@(Get-ChildItem -LiteralPath $root -Recurse -Filter '*.json' -ErrorAction SilentlyContinue).Count) {
        Show-Notice 'There are no recipes to export yet.';return
    }
    $dialog=New-Object Microsoft.Win32.SaveFileDialog
    $dialog.Title='Export all recipes'
    $dialog.Filter='Zip file (*.zip)|*.zip'
    $folder=Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'Zilar backup'
    [void][IO.Directory]::CreateDirectory($folder)
    $dialog.InitialDirectory=$folder
    $dialog.FileName=('spektrafilm-recipes-{0}.zip' -f (Get-Date -Format 'yyyy-MM-dd-HHmm'))
    if ($dialog.ShowDialog() -ne $true) { return }
    try {
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        if ([IO.File]::Exists($dialog.FileName)) { [IO.File]::Delete($dialog.FileName) }
        [IO.Compression.ZipFile]::CreateFromDirectory($root,$dialog.FileName)
        Show-Notice ('Recipes exported to '+$dialog.FileName)
    } catch { Show-Notice ('Export failed: '+$_.Exception.Message) }
}
function Add-BackupSection($Rail) {
    # A collapsed group inside Film and paper, next to Film recipes.
    $panel=New-FrameGroup $script:StockPanel 'Recipe backup'
    [void](Add-PanelText $panel 'Every recipe is one .json file in the Recipes folder next to this plugin (Film and Output subfolders). Share a single file, or copy the whole folder as a backup.')
    [void](Add-PanelButton $panel 'Open recipes folder' {
        $folder=Get-RecipeRoot
        [void][IO.Directory]::CreateDirectory($folder)
        Start-Process -FilePath 'explorer.exe' -ArgumentList ('"'+$folder+'"')
    })
    [void](Add-PanelButton $panel 'Reload list from folder' { [void](Send-UiAction recipeRescan @{}) })
    [void](Add-PanelButton $panel 'Import recipes...' { Import-RecipeBackup })
    [void](Add-PanelButton $panel 'Export all recipes (zip)...' { Export-RecipeBackup })
}
function Add-OutputSections($Rail) {
    # Everything that dresses the finished picture (rebate, date, border, watermark, pairing) lives in one section.
    $frame=New-WorkspaceSection $Rail 'Frame and marks' $false
    Enable-SectionDot $frame 'frame'
    $reset=Add-PanelButton $frame 'Reset section' { param($source,$e) Reset-FrameSection $source.Tag }
    $reset.Tag=$frame
    $reset.ToolTip='Put every setting of Frame and marks back to its original value. Reset all adjustments does not touch this section.'
    $reset.HorizontalAlignment='Left'
    $p=New-FrameGroup $frame 'Film rebate'
    $gates=Make-Choices @(,@('none','No rebate');,@('135','135 · 36 × 24');,@('half','Half frame · 18 × 24');,@('xpan','XPan');,@('645','120 · 6×4.5');,@('66','120 · 6×6');,@('67','120 · 6×7');,@('69','120 · 6×9');,@('612','120 · 6×12');,@('617','120 · 6×17'))
    Add-ChoiceField $p 'Film gate' printing gate $gates 'none'
    Add-CheckField $p 'Keep 35 mm sprocket holes' printing holes $true
    Add-CheckField $p 'Print film name and frame number' printing markings $true
    Add-RangeField $p 'Frame number' printing frameNumber 0 9999 1 1
    Add-RangeField $p 'Rebate fog' printing fog 0 1 0 .01
    Add-RangeField $p 'Light leak' printing leak 0 1 0 .01
    $p=New-FrameGroup $frame 'Date back'
    Add-ChoiceField $p 'Text' printing dateFace (Make-Choices @(,@('none','Off');,@('date','Capture date');,@('data','Shutter, aperture and focal length'))) 'none'
    Add-ChoiceField $p 'Position' printing datePosition (Make-Choices @(,@('br','Bottom right');,@('bl','Bottom left');,@('tr','Top right');,@('tl','Top left'))) 'br'
    Add-RangeField $p 'Font size / short edge' printing dateSize .01 .25 .043 .001
    Add-RangeField $p 'Margin / short edge' printing dateMargin 0 .4 .04 .005
    Add-RangeField $p 'Brightness' printing dateBrightness 0 1 .85 .01
    Add-PaperSection $frame
    Add-WatermarkSection $frame
    $p=New-FrameGroup $frame 'Half-frame pair'
    Add-CheckField $p 'Pair each photo with the next one' export pair $false
    Add-ChoiceField $p 'Layout' printing pairDirection (Make-Choices @(,@('horizontal','Horizontal');,@('vertical','Vertical'))) 'horizontal'
    Add-RangeField $p 'Gap mm' printing pairGap .5 2 1 .05
    foreach ($side in @('first','second')) {
        $caption=if ($side -eq 'first') {'First'} else {'Second'}
        Add-RangeField $p "$caption exposure EV" printing ($side+'Ev') -3 3 0 .05
        Add-RangeField $p "$caption scale" printing ($side+'Scale') 1 4 1 .05
        Add-RangeField $p "$caption horizontal position" printing ($side+'X') -1 1 0 .02
        Add-RangeField $p "$caption vertical position" printing ($side+'Y') -1 1 0 .02
    }
    $p=New-WorkspaceSection $Rail 'Copy and sync' $false
    $script:PasteGroups=@()
    foreach ($name in @('Film, paper and scan','Film exposure and enlarger','Format and film effects','Post-print grading and scene placement','Result look and simulation mode')) {
        $box=New-Object Windows.Controls.CheckBox; $box.Content=$name;$box.IsChecked=$true
        [void]$p.Children.Add($box);$script:PasteGroups+=,$box
    }
    $row=New-Object Windows.Controls.WrapPanel;[void]$p.Children.Add($row)
    [void](Add-PanelButton $row 'Copy settings' { [void](Send-UiAction 'copy') })
    foreach ($pair in @(,@('paste','Paste to current');,@('sync','Sync to selection'))) {
        $b=Add-PanelButton $row $pair[1] {param($button,$e)
            $selected=@(for($i=0;$i -lt $script:PasteGroups.Count;$i++){if ($script:PasteGroups[$i].IsChecked){$i+1}})
            if (!$selected.Count) { Show-Notice 'Select the setting groups to copy.';return }
            [void](Send-UiAction ([string]$button.Tag) @{groups=$selected})
        }
        $b.Tag=$pair[0]
    }
    $p=New-WorkspaceSection $Rail 'Output settings' $false
    Add-ChoiceField $p 'File format' export format (Make-Choices @(,@('jpg','JPEG');,@('png','PNG');,@('tif','TIFF');,@('di','Cineon log TIFF'))) 'jpg'
    Add-ChoiceField $p 'Color space' export space (Make-Choices @(,@('srgb','sRGB');,@('p3','Display P3');,@('prophoto','ProPhoto RGB'))) 'srgb'
    Add-RangeField $p 'JPEG quality' export quality 1 100 90 1
    Add-ChoiceField $p 'TIFF bit depth' export bits (Make-Choices @(,@(8,'8-bit');,@(16,'16-bit'))) 16
    Add-ChoiceField $p 'PNG bit depth' export pngBits (Make-Choices @(,@(8,'8-bit');,@(16,'16-bit'))) 8
    Add-RangeField $p 'Long edge px · 0 = original' export edge 0 65535 0 1
    Add-CheckField $p 'Sharpen for screen (smaller sizes only)' export sharpen $false
    Add-ChoiceField $p 'Metadata' export metaMode (Make-Choices @(,@('none','None');,@('copyright','Copyright only');,@('no_location','All except location');,@('all','All'))) 'none'
    Add-TextField $p 'Author' export metaAuthor ''
    Add-TextField $p 'Copyright' export metaCopyright ''
    Add-TextField $p 'File naming' export nameTemplate '{name}-film'
    [void](Add-PanelText $p '{name} original name   {film} film   {paper} paper   {date} date')
    Add-ChoiceField $p 'Same-name files' export collision (Make-Choices @(,@('unique','Add suffix');,@('skip','Skip');,@('overwrite','Overwrite output file'))) 'unique'
    Add-TextField $p 'Output folder' export folder ''
    $script:FolderEditor=$script:Fields[$script:Fields.Count-1].control
    Add-FolderBrowser $p
    $p=New-FrameGroup $p 'Output recipes'
    $script:PresetBox=New-RecipePicker $p 'output' 'Search'
    $row=New-FieldRow $p 'Recipe name';$script:PresetName=New-Object Windows.Controls.TextBox
    [void]$row.Children.Add($script:PresetName)
    $row=New-Object Windows.Controls.WrapPanel;[void]$p.Children.Add($row)
    [void](Add-PanelButton $row 'Load recipe' {
        $picked=Get-PickedRecipe 'output'
        if ($picked) {[void](Send-UiAction preset @{operation='load';name=$picked})} else { Show-Notice 'Pick an output recipe from the list.' }
    })
    [void](Add-PanelButton $row 'Save recipe' {
        $name=$script:PresetName.Text.Trim()
        if (!$name) { Show-Notice 'Enter a recipe name.'; return }
        if (!(Test-RecipeKey $name)) { Show-Notice 'That name cannot be used. Avoid \ : * ? " < > | and a trailing dot.';return }
        [void](Send-UiAction preset @{operation='save';name=$name})
    })
    $script:ResultsBody=New-WorkspaceSection $Rail 'Export log' $false
    $script:ResultsText=Add-PanelText $script:ResultsBody 'No records yet.'
}
function Select-ExportFolder([string]$Start) {
    # The standard Windows folder picker (the Explorer-style window). Compiled the first time it is used, so it adds nothing to start-up.
    if (!('ZilarFolderPicker' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class ZilarFolderPicker {
    [ComImport, Guid("DC1C5A9C-E88A-4dde-A5A1-60F82A20AEF7")] class FileOpenDialogCom { }
    [ComImport, Guid("43826d1e-e718-42ee-bc55-a1e261c37bfe"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IShellItem {
        void BindToHandler(IntPtr pbc, ref Guid bhid, ref Guid riid, out IntPtr ppv);
        void GetParent(out IShellItem ppsi);
        void GetDisplayName(uint sigdnName, [MarshalAs(UnmanagedType.LPWStr)] out string name);
        void GetAttributes(uint mask, out uint attribs);
        void Compare(IShellItem psi, uint hint, out int order);
    }
    [ComImport, Guid("42f85136-db7e-439c-85f1-e4075d135fc8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IFileDialog {
        [PreserveSig] int Show(IntPtr parent);
        void SetFileTypes(uint count, IntPtr types);
        void SetFileTypeIndex(uint index);
        void GetFileTypeIndex(out uint index);
        void Advise(IntPtr events, out uint cookie);
        void Unadvise(uint cookie);
        void SetOptions(uint options);
        void GetOptions(out uint options);
        void SetDefaultFolder(IShellItem item);
        void SetFolder(IShellItem item);
        void GetFolder(out IShellItem item);
        void GetCurrentSelection(out IShellItem item);
        void SetFileName([MarshalAs(UnmanagedType.LPWStr)] string name);
        void GetFileName([MarshalAs(UnmanagedType.LPWStr)] out string name);
        void SetTitle([MarshalAs(UnmanagedType.LPWStr)] string title);
        void SetOkButtonLabel([MarshalAs(UnmanagedType.LPWStr)] string text);
        void SetFileNameLabel([MarshalAs(UnmanagedType.LPWStr)] string label);
        void GetResult(out IShellItem item);
    }
    [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
    static extern void SHCreateItemFromParsingName(string path, IntPtr bindContext, ref Guid iid, out IShellItem item);
    // Returns the chosen folder, or null when the window is cancelled.
    public static string Pick(IntPtr owner, string title, string start) {
        IFileDialog dialog = (IFileDialog)new FileOpenDialogCom();
        uint options;
        dialog.GetOptions(out options);
        dialog.SetOptions(options | 0x20 | 0x40 | 0x800);   // folders only, file-system folders, the folder must exist
        dialog.SetTitle(title);
        if (!string.IsNullOrEmpty(start) && System.IO.Directory.Exists(start)) {
            Guid iid = new Guid("43826d1e-e718-42ee-bc55-a1e261c37bfe");
            IShellItem item;
            SHCreateItemFromParsingName(start, IntPtr.Zero, ref iid, out item);
            dialog.SetFolder(item);
        }
        int result = dialog.Show(owner);
        if (result == unchecked((int)0x800704C7)) return null;
        if (result != 0) Marshal.ThrowExceptionForHR(result);
        IShellItem chosen;
        dialog.GetResult(out chosen);
        string path;
        chosen.GetDisplayName(0x80058000, out path);          // the file-system path
        return path;
    }
}
'@
    }
    $owner=(New-Object Windows.Interop.WindowInteropHelper $script:Window).Handle
    return [ZilarFolderPicker]::Pick($owner,'Choose the export folder',$Start)
}
function Add-FolderBrowser($Panel) {
    [void](Add-PanelButton $Panel 'Browse folders…' {
        $start=$script:FolderEditor.Text
        while ($start -and ![IO.Directory]::Exists($start)) { $start=Split-Path -Parent $start }
        try { $picked=Select-ExportFolder $start } catch { Show-Notice ('Could not open the folder window: '+$_.Exception.Message);return }
        if ($picked) { $script:FolderEditor.Text=$picked;Send-Edit export folder $picked }
    })
}
