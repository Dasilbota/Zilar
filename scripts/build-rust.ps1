# Build the Rust engine module (zilar_rs) for this folder. Needs the Rust toolchain and the
# Visual Studio C++ build tools; run once, and again after rust-src changes.
[CmdletBinding()]
param([switch]$Force)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$source = Join-Path $root 'rust-src'
$target = Join-Path $root 'rust'

function Find-Cargo {
    if (Get-Command cargo -ErrorAction SilentlyContinue) { return $true }
    $local = Join-Path $env:USERPROFILE '.cargo\bin\cargo.exe'
    if (Test-Path -LiteralPath $local) { $env:PATH = "$(Split-Path $local);$env:PATH"; return $true }
    return $false
}

# A prebuilt module ships with a stamp of the sources it was built from. When the stamp matches the
# sources in this folder there is nothing to compile (no Rust, no C++ tools). Any doubt: build it here.
function Get-SourceStamp {
    $base = (Resolve-Path -LiteralPath $source).Path.TrimEnd('\')
    $lines = New-Object System.Collections.Generic.List[string]
    foreach ($f in Get-ChildItem -LiteralPath $source -Recurse -File) {
        $rel = $f.FullName.Substring($base.Length + 1).Replace('\', '/')
        if ($rel -like 'target/*') { continue }
        $hash = (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash.ToLower()
        $lines.Add("$rel|$hash")
    }
    $sorted = $lines.ToArray()
    [Array]::Sort($sorted, [StringComparer]::Ordinal)
    $bytes = [Text.Encoding]::UTF8.GetBytes(($sorted -join "`n"))
    $sha = [Security.Cryptography.SHA256]::Create()
    return ([BitConverter]::ToString($sha.ComputeHash($bytes)) -replace '-', '').ToLower()
}
$stampFile = Join-Path $target 'zilar_rs.stamp'
if (-not $Force -and (Test-Path -LiteralPath (Join-Path $target 'zilar_rs.pyd')) -and (Test-Path -LiteralPath $stampFile)) {
    try {
        if ((Get-Content -LiteralPath $stampFile -Raw).Trim() -eq (Get-SourceStamp)) {
            Write-Host 'The Rust engine is already built (prebuilt module matches the sources).'
            return
        }
    } catch { }
}

# The 'offline' folder can hold a module built earlier (Make-offline-package.bat). Same rule: it is used only when its
# stamp matches the sources in this folder.
$offlineRust = Join-Path $root 'offline\rust'
if (-not $Force -and (Test-Path -LiteralPath (Join-Path $offlineRust 'zilar_rs.pyd')) -and (Test-Path -LiteralPath (Join-Path $offlineRust 'zilar_rs.stamp'))) {
    try {
        if ((Get-Content -LiteralPath (Join-Path $offlineRust 'zilar_rs.stamp') -Raw).Trim() -eq (Get-SourceStamp)) {
            New-Item -ItemType Directory -Force -Path $target | Out-Null
            Copy-Item -LiteralPath (Join-Path $offlineRust 'zilar_rs.pyd') -Destination (Join-Path $target 'zilar_rs.pyd') -Force
            Copy-Item -LiteralPath (Join-Path $offlineRust 'zilar_rs.stamp') -Destination $stampFile -Force
            $offlineData = Join-Path $offlineRust 'data'
            if (Test-Path -LiteralPath $offlineData) {
                $data = Join-Path $target 'data'
                if (Test-Path -LiteralPath $data) { Remove-Item -LiteralPath $data -Recurse -Force }
                Copy-Item -LiteralPath $offlineData -Destination $data -Recurse
            }
            Write-Host 'The Rust engine was taken from the offline folder (it matches the sources). Nothing to compile.'
            return
        }
        Write-Host 'The offline folder has an older Rust engine than these sources; building it here.'
    } catch { }
}

# Already built and no source file is newer than the build: nothing to do (reinstalls take seconds).
$built = Join-Path $target 'zilar_rs.pyd'
if (-not $Force -and (Test-Path -LiteralPath $built)) {
    $newest = Get-ChildItem -LiteralPath $source -Recurse -File -Exclude '*.lock' |
        Where-Object { $_.FullName -notmatch '\\target\\' } |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($newest -and $newest.LastWriteTime -le (Get-Item -LiteralPath $built).LastWriteTime) {
        Write-Host 'The Rust engine is already built and up to date.'
        return
    }
}

function Find-CppTools {
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    if (-not (Test-Path -LiteralPath $vswhere)) { return $false }
    $found = & $vswhere -products '*' -latest -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
    return [bool]$found
}

# Rust and the C++ tools are checked separately: a previous run removes the C++ tools again
# but leaves Rust, so Rust being present says nothing about the C++ tools.
$installedTools = $false
$installedRust = $false
if (-not (Find-Cargo)) {
    $installedRust = $true
    Write-Host 'Installing Rust...'
    winget install --id Rustlang.Rustup -e --accept-source-agreements --accept-package-agreements
    if (-not (Find-Cargo)) {
        # winget can remember a Rust it no longer finds on disk (left over from an earlier cleanup) and then
        # skips the install ("No newer package versions"). Force it.
        Write-Host 'Trying again, forcing the Rust install...'
        winget install --id Rustlang.Rustup -e --force --accept-source-agreements --accept-package-agreements
    }
    if (-not (Find-Cargo)) {
        # Last resort: the official installer, downloaded directly.
        Write-Host 'Trying again with the official Rust installer...'
        $init = Join-Path ([IO.Path]::GetTempPath()) 'rustup-init.exe'
        Invoke-WebRequest -Uri 'https://static.rust-lang.org/rustup/dist/x86_64-pc-windows-msvc/rustup-init.exe' -OutFile $init -UseBasicParsing
        & $init -y --profile minimal --default-toolchain stable
        Remove-Item -LiteralPath $init -Force -ErrorAction SilentlyContinue
    }
    if (-not (Find-Cargo)) { throw 'Rust could not be installed automatically.' }
}
if (-not (Find-CppTools)) {
    $installedTools = $true
    Write-Host 'Installing the Microsoft C++ build tools (about 4 GB, 10-20 minutes)...'
    winget install --id Microsoft.VisualStudio.2022.BuildTools -e --accept-source-agreements --accept-package-agreements `
        --override "--wait --passive --add Microsoft.VisualStudio.Component.VC.Tools.x86.x64 --add Microsoft.VisualStudio.Component.Windows11SDK.22621"
    if (-not (Find-CppTools)) { throw 'The C++ build tools could not be installed automatically.' }
}

Push-Location $source
try {
    cargo build --release -p zilar-py --features precision-f64
    if ($LASTEXITCODE -ne 0) { throw "The Rust build failed ($LASTEXITCODE). See the messages above." }
} finally { Pop-Location }

New-Item -ItemType Directory -Force -Path $target | Out-Null
Copy-Item -LiteralPath (Join-Path $source 'target\release\zilar_rs.dll') -Destination (Join-Path $target 'zilar_rs.pyd') -Force
$data = Join-Path $target 'data'
if (Test-Path -LiteralPath $data) { Remove-Item -LiteralPath $data -Recurse -Force }
Copy-Item -LiteralPath (Join-Path $source 'data') -Destination $data -Recurse
# The build folder is several GB and only useful for rebuilding: remove it, and the download cache.
Remove-Item -LiteralPath (Join-Path $source 'target') -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath (Join-Path $env:USERPROFILE '.cargo\registry') -Recurse -Force -ErrorAction SilentlyContinue
# Remove the C++ tools again if this script installed them: they are only needed to compile.
# The installer's setup.exe can return before it has finished, so wait for every installer process,
# then check that the tools are really gone and say so plainly if they are not.
function Wait-Installer {
    $deadline = (Get-Date).AddMinutes(30)
    do {
        Start-Sleep -Seconds 5
        $busy = Get-Process -Name 'setup', 'vs_installer', 'vs_installershell', 'vs_BuildTools', 'vs_installerservice' -ErrorAction SilentlyContinue |
            Where-Object { $_.Path -and $_.Path -like "*Microsoft Visual Studio*" }
    } while ($busy -and (Get-Date) -lt $deadline)
}
if ($installedTools) {
    Write-Host 'Removing the temporary C++ build tools to free disk space (a few minutes)...'
    $setup = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\setup.exe'
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    try {
        $paths = @()
        if (Test-Path -LiteralPath $vswhere) { $paths = @(& $vswhere -products '*' -all -property installationPath) }
        if (-not $paths) { $paths = @(Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\2022\BuildTools') }
        foreach ($install in $paths) {
            if ((Test-Path -LiteralPath $setup) -and (Test-Path -LiteralPath $install)) {
                Start-Process -FilePath $setup -ArgumentList 'uninstall', '--installPath', "`"$install`"", '--quiet', '--norestart' -Wait | Out-Null
            }
        }
        Wait-Installer
        if (Find-CppTools) {
            Write-Host 'The first attempt did not remove them; trying again with winget...'
            winget uninstall --id Microsoft.VisualStudio.2022.BuildTools -e --silent | Out-Null
            Wait-Installer
        }
    } catch { Write-Host "Removing the C++ tools raised an error: $($_.Exception.Message)" }
    if (Find-CppTools) {
        Write-Warning 'The Visual Studio C++ build tools (about 4 GB or more) are STILL INSTALLED.'
        Write-Host 'To free the space: open "Visual Studio Installer" from the Start menu, click More > Uninstall on'
        Write-Host '"Visual Studio Build Tools 2022", and confirm. Zilar keeps working without them.'
    } else {
        Write-Host 'The C++ build tools were removed.'
    }
}
try { Set-Content -LiteralPath $stampFile -Value (Get-SourceStamp) -Encoding ascii } catch { }
# Same for Rust itself (about 1-2 GB), when this script installed it: it is only needed to compile.
if ($installedRust) {
    try {
        Write-Host 'Removing the temporary Rust toolchain to free disk space...'
        winget uninstall --id Rustlang.Rustup -e --silent | Out-Null
        Remove-Item -LiteralPath (Join-Path $env:USERPROFILE '.rustup') -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath (Join-Path $env:USERPROFILE '.cargo') -Recurse -Force -ErrorAction SilentlyContinue
    } catch { }
    if ((Test-Path -LiteralPath (Join-Path $env:USERPROFILE '.rustup')) -or (Test-Path -LiteralPath (Join-Path $env:USERPROFILE '.cargo'))) {
        Write-Warning 'Rust is still installed (1-2 GB). Delete the .rustup and .cargo folders in your user folder to free the space.'
    }
}
Write-Host "Done. The Rust engine is in $target"
