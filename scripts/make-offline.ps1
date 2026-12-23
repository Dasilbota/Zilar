# Collect everything Install.bat would download into the 'offline' folder, once, with internet.
# Run it after an installation that worked (Install.bat finished). Later installs use the folder and need no internet.
[CmdletBinding()]
param([string]$Proxy)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$tools = Join-Path $root '.tools'
$version = '3.13.9'
$commit = '3bb2c2d2801ff68b92019cf1dbcbb133d60832bc'
$python = Join-Path $root '.venv\Scripts\python.exe'
$offline = Join-Path $root 'offline'
$wheels = Join-Path $offline 'wheels'
$package = Join-Path $tools "python-$version.nupkg"
$engineArchive = Join-Path $tools "spektrafilm-$commit.zip"
$source = Join-Path $root 'rust-src'
$built = Join-Path $root 'rust'

# The engine archive is kept in .tools only when the installer had to download it; fetch it again if it is missing.
if ((Test-Path -LiteralPath $python) -and -not (Test-Path -LiteralPath $engineArchive)) {
    Write-Host 'Downloading the spektrafilm engine...'
    $request = @{ Uri = "https://codeload.github.com/andreavolpato/spektrafilm/zip/$commit"; OutFile = "$engineArchive.part"; UseBasicParsing = $true }
    if ($Proxy) { $request.Proxy = $Proxy }
    Invoke-WebRequest @request
    if ((Get-FileHash -LiteralPath "$engineArchive.part").Hash -ne 'BDF61F4A9E657ACF0DE78275BBBB350968FC85D5679CB57286ABE0C633ED24C1') {
        Remove-Item -LiteralPath "$engineArchive.part" -Force
        throw 'The engine download failed its integrity check.'
    }
    Move-Item -LiteralPath "$engineArchive.part" -Destination $engineArchive -Force
}
foreach ($needed in @($python, $package, $engineArchive)) {
    if (-not (Test-Path -LiteralPath $needed)) {
        throw "Not found: $needed. Run Install.bat first and let it finish, then run this again."
    }
}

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

New-Item -ItemType Directory -Force -Path $offline, $wheels | Out-Null
Write-Host 'Copying Python...'
Copy-Item -LiteralPath $package -Destination (Join-Path $offline "python-$version.nupkg") -Force

$pipArgs = @()
if ($Proxy) { $pipArgs += @('--proxy', $Proxy) }
$env:PIP_DISABLE_PIP_VERSION_CHECK = '1'
Write-Host 'Downloading the libraries (this can take a few minutes)...'
& $python -Im pip download --only-binary=:all: -r (Join-Path $root 'requirements.txt') -d $wheels @pipArgs
if ($LASTEXITCODE -ne 0) { throw 'Downloading the libraries failed. See the messages above.' }
Write-Host 'Preparing the spektrafilm engine...'
& $python -Im pip wheel --no-deps -w $wheels $engineArchive @pipArgs
if ($LASTEXITCODE -ne 0) { throw 'Preparing the engine failed. See the messages above.' }

$stamp = Join-Path $built 'zilar_rs.stamp'
if ((Test-Path -LiteralPath (Join-Path $built 'zilar_rs.pyd')) -and (Test-Path -LiteralPath $stamp) -and
    ((Get-Content -LiteralPath $stamp -Raw).Trim() -eq (Get-SourceStamp))) {
    $target = Join-Path $offline 'rust'
    if (Test-Path -LiteralPath $target) { Remove-Item -LiteralPath $target -Recurse -Force }
    New-Item -ItemType Directory -Force -Path $target | Out-Null
    Copy-Item -LiteralPath (Join-Path $built 'zilar_rs.pyd') -Destination $target
    Copy-Item -LiteralPath $stamp -Destination $target
    if (Test-Path -LiteralPath (Join-Path $built 'data')) { Copy-Item -LiteralPath (Join-Path $built 'data') -Destination (Join-Path $target 'data') -Recurse }
    Write-Host 'Rust engine copied (it matches the current sources).'
} else {
    $pyd = Join-Path $built 'zilar_rs.pyd'
    if (-not (Test-Path -LiteralPath $pyd)) { Write-Warning 'There is no built Rust engine in this folder (rust\zilar_rs.pyd is missing), so none was copied. A later install will build it.' }
    elseif (-not (Test-Path -LiteralPath $stamp)) { Write-Warning 'The built Rust engine has no stamp file (rust\zilar_rs.stamp is missing), so it was not copied. A later install will build it.' }
    else {
        Write-Warning 'The Rust engine in this folder does not match the current sources, so it was not copied. A later install will build it.'
        Write-Host "  stamp of the built engine : $((Get-Content -LiteralPath $stamp -Raw).Trim())"
        Write-Host "  stamp of the sources here : $(Get-SourceStamp)"
        $builtAt = (Get-Item -LiteralPath $pyd).LastWriteTime
        $changed = @(Get-ChildItem -LiteralPath $source -Recurse -File | Where-Object { $_.FullName -notmatch '\\target\\' -and $_.LastWriteTime -gt $builtAt } | Select-Object -First 10)
        Write-Host "  engine built at $builtAt. Source files newer than that: $($changed.Count)"
        foreach ($f in $changed) { Write-Host "    $($f.FullName.Substring($source.Length + 1))  ($($f.LastWriteTime))" }
    }
}

$size = [math]::Round(((Get-ChildItem -LiteralPath $offline -Recurse -File | Measure-Object Length -Sum).Sum) / 1MB)
Write-Host "Done. The offline folder is $size MB: $offline"
Write-Host 'Keep it next to the Zilar folder (or inside it). Install.bat uses it by itself.'
