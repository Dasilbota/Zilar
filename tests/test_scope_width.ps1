# Needs no WPF: reads only the pure width function out of Fields.ps1.
$ErrorActionPreference='Stop'
$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot '..\workspace\Fields.ps1'),[ref]$null,[ref]$null)
foreach ($name in 'Get-ScopeRailWidth','Test-ViewportNeedsRender') {
    $fn=$ast.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$true)[0]
    . ([scriptblock]::Create($fn.Extent.Text))
}
function Check($Name,$Actual,$Expected) { if ($Actual -ne $Expected) { throw "$Name`: got $Actual, expected $Expected" } }
Check 'waveform stops growing at its largest picture' (Get-ScopeRailWidth 260 768 480 38 265 550) 455
Check 'histogram is limited by the panel' (Get-ScopeRailWidth 260 768 320 38 265 550) 550
Check 'small window limits the width' (Get-ScopeRailWidth 260 768 480 38 265 400) 400
Check 'never below the smallest width' (Get-ScopeRailWidth 50 768 480 38 265 550) 265
if ($null -ne (Get-ScopeRailWidth 260 0 0 38 265 550)) { throw 'No picture must give no width.' }
Check 'wider panel, photo limited by height: no render' (Test-ViewportNeedsRender 700 600 800 600 600 800) $false
Check 'photo limited by height, area grows wider: no render' (Test-ViewportNeedsRender 900 600 700 600 600 800) $false
Check 'height changes: render' (Test-ViewportNeedsRender 800 500 800 600 1200 800) $true
Check 'photo limited by width, narrower: render' (Test-ViewportNeedsRender 500 800 700 800 1200 800) $true
Check 'no picture yet: render' (Test-ViewportNeedsRender 700 600 800 600 0 0) $true
'Scope width checks passed.'
