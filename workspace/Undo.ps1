# Undo / redo of the edits made to the photo on screen (Ctrl+Z, Ctrl+Shift+Z).
# The history lives only while the photo is open: opening another photo starts it again from zero.
# It stores only the control, the old value and the new value of each edit (no images), so it costs almost nothing.
$script:UndoReady=$true
$script:UndoStack=New-Object Collections.ArrayList
$script:RedoStack=New-Object Collections.ArrayList
$script:UndoOpen=@{}        # control -> value before a slider drag began (a drag is one step)
$script:UndoGroup=$null     # while a reset runs, its edits are collected here and become one step
$script:UndoReplaying=$false
$script:UndoPhoto=''
$script:UndoLimit=100
$script:UndoMergeMs=800
$script:UndoGroups=@('recipe','options','printing')

function Clear-UndoHistory {
    $script:UndoStack.Clear(); $script:RedoStack.Clear(); $script:UndoOpen=@{}; $script:UndoGroup=$null
}
function Get-UndoDefault([string]$Group,[string]$Key) {
    if ($Group -eq 'options' -and $Key -eq 'curves') {
        $all=@{}; foreach ($name in $script:CurveNames) { $all[$name]=(Get-CurveIdentity $name) }
        return $all
    }
    if ($Group -eq 'options' -and $Key -eq 'zones') {
        $all=@{}; foreach ($name in 'master','shadows','midtones','highlights') { $all[$name]=@{hue=0.0;saturation=0.0;luminance=0.0} }
        return $all
    }
    if ($Group -eq 'options' -and $Key -eq 'mixer') {
        $all=@{}; foreach ($name in $script:MixerColors) { $all[$name]=@{hue=0.0;saturation=0.0;luminance=0.0} }
        return $all
    }
    $field=@($script:Fields | Where-Object { $_.group -eq $Group -and $_.key -eq $Key } | Select-Object -First 1)
    if ($field.Count -and $field[0]) { return $field[0].default }
    return $null
}
function Get-UndoLabel([string]$Group,[string]$Key) {
    if ($Group -eq 'options' -and $Key -eq 'curves') { return 'Curves' }
    if ($Group -eq 'options' -and $Key -eq 'zones') { return 'Zone grading' }
    if ($Group -eq 'options' -and $Key -eq 'mixer') { return 'Color mixer' }
    if ($Group -eq 'recipe' -and $Key -eq 'film') { return 'Film' }
    if ($Group -eq 'recipe' -and $Key -eq 'paper') { return 'Paper' }
    $field=@($script:Fields | Where-Object { $_.group -eq $Group -and $_.key -eq $Key } | Select-Object -First 1)
    if ($field.Count -and $field[0] -and $field[0].label) { return [string]$field[0].label }
    return $Key
}
function Test-SameUndoValue($A,$B) {
    try { return ((ConvertTo-Json -InputObject $A -Compress -Depth 8) -ceq (ConvertTo-Json -InputObject $B -Compress -Depth 8)) } catch { return $false }
}
function Add-UndoStep($Changes,[string]$Label) {
    $now=[datetime]::UtcNow
    $top=$null
    if ($script:UndoStack.Count) { $top=$script:UndoStack[$script:UndoStack.Count-1] }
    $single=(@($Changes).Count -eq 1)
    if ($top -and $single -and @($top.changes).Count -eq 1 -and $top.changes[0].group -ceq $Changes[0].group -and $top.changes[0].key -ceq $Changes[0].key -and
        ($now-$top.time).TotalMilliseconds -lt $script:UndoMergeMs) {
        # Quick repeated edits of the same control (arrow keys, step buttons) count as one step.
        $top.changes[0].new=$Changes[0].new
        $top.time=$now
    } else {
        [void]$script:UndoStack.Add(@{changes=@($Changes);time=$now;label=$Label})
        while ($script:UndoStack.Count -gt $script:UndoLimit) { $script:UndoStack.RemoveAt(0) }
    }
    $script:RedoStack.Clear()
}
function Note-UndoEdit([string]$Group,[string]$Key,$Value,[bool]$Draft) {
    # Called by Send-Edit just before an edit is sent.
    if ($script:UndoReplaying -or $Group -notin $script:UndoGroups) { return }
    $name="$Group/$Key"
    if ($script:UndoOpen.ContainsKey($name)) { $old=$script:UndoOpen[$name] }
    else { $old=Get-FieldValue $script:State $Group $Key (Get-UndoDefault $Group $Key) }
    if ($Draft) { if (!$script:UndoOpen.ContainsKey($name)) { $script:UndoOpen[$name]=$old }; return }
    $script:UndoOpen.Remove($name)
    if (Test-SameUndoValue $old $Value) { return }
    $change=@{group=$Group;key=$Key;old=$old;new=$Value}
    # Changing the film also moves the paper (the film's recommended one). Keep the paper that was selected so Undo can put it back.
    if ($Group -ceq 'recipe' -and $Key -ceq 'film') { $change.paperBefore=Get-FieldValue $script:State 'recipe' 'paper' '' }
    if ($null -ne $script:UndoGroup) {
        $same=@($script:UndoGroup | Where-Object { $_.group -ceq $Group -and $_.key -ceq $Key })
        if ($same.Count) { $same[0].new=$Value } else { [void]$script:UndoGroup.Add($change) }
        return
    }
    Add-UndoStep @($change) (Get-UndoLabel $Group $Key)
}
function Begin-UndoGroup {
    # A reset sends many edits; they become one step. Returns $true only for the call that opened the group.
    if ($null -ne $script:UndoGroup) { return $false }
    $script:UndoGroup=New-Object Collections.ArrayList
    return $true
}
function End-UndoGroup([bool]$Opened,[string]$Label) {
    if (!$Opened) { return }
    $collected=@($script:UndoGroup)
    $script:UndoGroup=$null
    $real=@($collected | Where-Object { !(Test-SameUndoValue $_.old $_.new) })
    if ($real.Count) { Add-UndoStep $real $Label }
}
function Invoke-Undo([bool]$Redo=$false) {
    if ($null -eq $script:State -or !$script:State.photoId) { return }
    Flush-Ranges
    # (plain assignments: an if-expression would turn the list into a copy)
    if ($Redo) { $from=$script:RedoStack; $to=$script:UndoStack } else { $from=$script:UndoStack; $to=$script:RedoStack }
    if (!$from.Count) { Show-Notice $(if ($Redo) { 'Nothing to redo' } else { 'Nothing to undo' }); return }
    $step=$from[$from.Count-1]
    $from.RemoveAt($from.Count-1)
    $script:UndoOpen=@{}
    $changes=@($step.changes)
    if (!$Redo) { [array]::Reverse($changes) }
    $script:UndoReplaying=$true
    try {
        foreach ($change in $changes) {
            Send-Edit $change.group $change.key $(if ($Redo) { $change.new } else { $change.old })
            if (!$Redo -and $change.paperBefore) { Send-Edit 'recipe' 'paper' $change.paperBefore }
        }
    } finally { $script:UndoReplaying=$false }
    [void]$to.Add($step)
    if ($Redo) { Show-Notice ('Redo: '+$step.label) } else { Show-Notice ('Undo: '+$step.label) }
}
function Test-UndoOwnsKey($Focus) {
    # Text boxes keep their own Ctrl+Z (typing) except the number boxes of the sliders and curve points.
    if ($Focus -isnot [Windows.Controls.TextBox]) { return $true }
    if ($Focus.Tag -is [hashtable] -and $Focus.Tag.type -eq 'range') { return $true }
    $ui=$script:RecipeUi
    if ($ui -and ($Focus -eq $ui.inputX -or $Focus -eq $ui.inputY)) { return $true }
    return $false
}
