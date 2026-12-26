<#
 Nuvia Engine build script.
   .\build.ps1                    build the editor/runtime  -> build\nuvia.exe (+ SDL2.dll)
   .\build.ps1 -Release           optimised build
   .\build.ps1 -Test              run the tests
   .\build.ps1 -Bench             measure how long KScript takes for each thing (tests\bench)
   .\build.ps1 -Template linux    build an export template for a target (windows|linux|android)
 Odin is looked up in $env:NUVIA_ODIN, then PATH, then ..\_sdk\odin\dist.
#>
param([switch]$Release, [switch]$Test, [switch]$Bench, [string]$Template = "")
$ErrorActionPreference = "Stop"
$root = $PSScriptRoot
$odin = $null
if ($env:NUVIA_ODIN) { $odin = Join-Path $env:NUVIA_ODIN "odin.exe" }
elseif (Get-Command odin -ErrorAction SilentlyContinue) { $odin = (Get-Command odin).Source }
else { $odin = Join-Path $root "..\_sdk\odin\dist\odin.exe" }
if (-not (Test-Path $odin)) { throw "Odin not found. Set NUVIA_ODIN to the folder containing odin.exe" }
$odinDir = Split-Path $odin

# MSVC environment (Windows linker) if cl/link are not already on PATH
if (-not (Get-Command link.exe -ErrorAction SilentlyContinue)) {
    $vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
    $vs = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
    if ($vs) {
        $bat = Join-Path $vs "VC\Auxiliary\Build\vcvars64.bat"
        cmd /c "`"$bat`" >nul && set" | ForEach-Object { if ($_ -match '^([^=]+)=(.*)$') { Set-Item "env:$($Matches[1])" $Matches[2] } }
    }
}

$opt = if ($Release) { "-o:speed" } else { "-o:none -debug" }
# Physics3D (Jolt): only when the prebuilt libraries are present (tools/jolt/README.md)
if (Test-Path (Join-Path $root "third_party\jolt\windows\joltc.lib")) { $opt += " -define:NUVIA_JOLT=true" }
# Complex scripts (HarfBuzz): only when the library is present (tools/harfbuzz/README.md)
if (Test-Path (Join-Path $root "third_party\harfbuzz\windows\harfbuzz.lib")) { $opt += " -define:NUVIA_HARFBUZZ=true" }

if ($Test) {
    $jolt = if ($opt -match "NUVIA_JOLT") { "true" } else { "false" }   # 3D physics tests need the library
    & $odin test (Join-Path $root "tests") "-out:$root\build\tests.exe" "-define:NUVIA_JOLT=$jolt" -define:ODIN_TEST_THREADS=1 -define:ODIN_TEST_TRACK_MEMORY=false
    exit $LASTEXITCODE
}

if ($Bench) {
    New-Item -ItemType Directory -Force (Join-Path $root "build") | Out-Null
    & $odin build (Join-Path $root "tests\bench") $opt.Replace("-o:none -debug", "-o:speed").Split(" ") "-out:$root\build\bench.exe"
    if ($LASTEXITCODE -ne 0) { throw "build failed" }
    Copy-Item (Join-Path $odinDir "vendor\sdl2\SDL2.dll") (Join-Path $root "build") -Force
    & "$root\build\bench.exe"
    exit $LASTEXITCODE
}

# scripts that call themselves many times need more than the usual megabyte of stack
$stack = "-extra-linker-flags:/STACK:8388608"

if ($Template) {
    switch ($Template) {
        "windows" { $dir = "windows_x86_64"; $args_ = @("-target:windows_amd64", "-resource:$root\src\nuvia.rc", $stack); $out = "nuvia.exe" }
        "linux"   { $dir = "linux_x86_64";   $args_ = @("-target:linux_amd64");   $out = "nuvia" }
        "android" { & (Join-Path $root "tools\android\build_template.ps1"); exit $LASTEXITCODE }
        default   { throw "unknown template '$Template'" }
    }
    $dst = Join-Path $root "build\templates\$dir"
    New-Item -ItemType Directory -Force $dst | Out-Null
    & $odin build (Join-Path $root "src") @args_ -o:speed "-out:$dst\$out"
    if ($LASTEXITCODE -ne 0) { throw "template build failed for $Template (see docs/EXPORT.md for toolchain requirements)" }
    if ($Template -eq "windows") { Copy-Item (Join-Path $odinDir "vendor\sdl2\SDL2.dll") $dst -Force }
    Write-Host "Template ready: $dst"
    exit 0
}

New-Item -ItemType Directory -Force (Join-Path $root "build") | Out-Null
& $odin build (Join-Path $root "src") $opt.Split(" ") "-out:$root\build\nuvia.exe" "-resource:$root\src\nuvia.rc" $stack -vet -strict-style
if ($LASTEXITCODE -ne 0) { throw "build failed" }
Copy-Item (Join-Path $odinDir "vendor\sdl2\SDL2.dll") (Join-Path $root "build") -Force
# windows export template = this very binary
$wt = Join-Path $root "build\templates\windows_x86_64"
New-Item -ItemType Directory -Force $wt | Out-Null
Copy-Item "$root\build\nuvia.exe", "$root\build\SDL2.dll" $wt -Force
Write-Host "OK -> build\nuvia.exe"
