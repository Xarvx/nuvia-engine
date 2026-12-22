<#
 Builds HarfBuzz (MIT) as a static library for the Windows runtime: third_party\harfbuzz\windows\harfbuzz.lib
 Source: https://github.com/harfbuzz/harfbuzz/releases (harfbuzz-<ver>.tar.xz), unpacked so that third_party\harfbuzz\src\harfbuzz.cc exists.
 Uses the single-file build (src\harfbuzz.cc), static CRT (/MT, like the Jolt libraries), no ICU/GLib/FreeType.
#>
param(
    [ValidateSet("MT", "MD")] [string] $Crt = "MT", # must match the Jolt libraries, which are /MT both locally and in the template CI
    [string] $Work = (Join-Path $env:TEMP "nuvia-harfbuzz")
)
$ErrorActionPreference = "Stop"
$HbVersion = "15.2.0"
$HbSha256 = "e2ec49090744383cdbe7df808c1cedaafba06a97be8dc4211fe546ba585f12cb"
$root = Resolve-Path (Join-Path $PSScriptRoot "..\..")
$src = Join-Path $root "third_party\harfbuzz\src"
if (-not (Test-Path (Join-Path $src "harfbuzz.cc"))) {
    # not there yet (the template CI): download the release and check it against the fixed checksum
    New-Item -ItemType Directory -Force $Work | Out-Null
    $tar = Join-Path $Work "harfbuzz-$HbVersion.tar.xz"
    Write-Host "Downloading HarfBuzz $HbVersion"
    curl.exe -fsSL --retry 5 --connect-timeout 30 --max-time 300 -o $tar "https://github.com/harfbuzz/harfbuzz/releases/download/$HbVersion/harfbuzz-$HbVersion.tar.xz"
    if ((Get-FileHash $tar -Algorithm SHA256).Hash.ToLower() -ne $HbSha256) { throw "harfbuzz tarball checksum mismatch" }
    Write-Host "Unpacking"
    # tar on windows-2022 may hang on .xz (it has to call an external xz), so 7-Zip goes first when present
    if (Get-Command 7z.exe -ErrorAction SilentlyContinue) {
        7z.exe x -y "-o$Work" $tar | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "7z failed on the .xz" }
        7z.exe x -y "-o$Work" (Join-Path $Work "harfbuzz-$HbVersion.tar") "harfbuzz-$HbVersion/src" "harfbuzz-$HbVersion/COPYING" | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "7z failed on the .tar" }
    } else {
        tar -xf $tar -C $Work
        if ($LASTEXITCODE -ne 0) { throw "tar failed" }
    }
    New-Item -ItemType Directory -Force (Join-Path $root "third_party\harfbuzz") | Out-Null
    Copy-Item (Join-Path $Work "harfbuzz-$HbVersion\src") $src -Recurse
    Copy-Item (Join-Path $Work "harfbuzz-$HbVersion\COPYING") (Join-Path $root "third_party\harfbuzz\COPYING")
}
if (-not (Get-Command cl.exe -ErrorAction SilentlyContinue)) {
    $vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
    $vs = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
    $bat = Join-Path $vs "VC\Auxiliary\Build\vcvars64.bat"
    cmd /c "`"$bat`" >nul && set" | ForEach-Object { if ($_ -match '^([^=]+)=(.*)$') { Set-Item "env:$($Matches[1])" $Matches[2] } }
}
$out = Join-Path $root "third_party\harfbuzz\windows"
New-Item -ItemType Directory -Force $out | Out-Null
Push-Location $out
try {
    Write-Host "Compiling"
    cl.exe /nologo /c /O2 "/$Crt" /GR- /EHsc /std:c++17 /DNDEBUG /DHB_NO_MT=0 "/I$src" (Join-Path $src "harfbuzz.cc") /Fo:harfbuzz.obj
    if ($LASTEXITCODE -ne 0) { throw "cl failed" }
    lib.exe /nologo /out:harfbuzz.lib harfbuzz.obj
    if ($LASTEXITCODE -ne 0) { throw "lib failed" }
    Remove-Item harfbuzz.obj
} finally { Pop-Location }
Write-Host "OK -> $out\harfbuzz.lib"
