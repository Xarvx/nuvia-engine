<#
 Builds HarfBuzz (MIT) as a static library for the Windows runtime: third_party\harfbuzz\windows\harfbuzz.lib
 Source: https://github.com/harfbuzz/harfbuzz/releases (harfbuzz-<ver>.tar.xz), unpacked so that third_party\harfbuzz\src\harfbuzz.cc exists.
 Uses the single-file build (src\harfbuzz.cc), static CRT (/MT, like the Jolt libraries), no ICU/GLib/FreeType.
#>
$ErrorActionPreference = "Stop"
$root = Resolve-Path (Join-Path $PSScriptRoot "..\..")
$src = Join-Path $root "third_party\harfbuzz\src"
if (-not (Test-Path (Join-Path $src "harfbuzz.cc"))) { throw "third_party\harfbuzz\src\harfbuzz.cc not found (see tools/harfbuzz/README.md)" }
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
    cl.exe /nologo /c /O2 /MT /GR- /EHsc /std:c++17 /DNDEBUG /DHB_NO_MT=0 "/I$src" (Join-Path $src "harfbuzz.cc") /Fo:harfbuzz.obj
    if ($LASTEXITCODE -ne 0) { throw "cl failed" }
    lib.exe /nologo /out:harfbuzz.lib harfbuzz.obj
    if ($LASTEXITCODE -ne 0) { throw "lib failed" }
    Remove-Item harfbuzz.obj
} finally { Pop-Location }
Write-Host "OK -> $out\harfbuzz.lib"
