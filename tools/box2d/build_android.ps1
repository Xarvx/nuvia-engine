# Builds Box2D 3.2.0 for Android arm64 with the NDK and installs it where Odin's vendor:box2d looks for it
# (<odin>/vendor/box2d/lib/box2d_other.a). Usage: .\build_android.ps1 -Src <box2d-3.2.0 folder> [-Ndk <ndk>] [-Odin <odin dir>]
param(
    [Parameter(Mandatory)] [string] $Src,
    [string] $Ndk = (Get-ChildItem (Join-Path $env:LOCALAPPDATA "Android\Sdk\ndk") | Sort-Object Name | Select-Object -Last 1).FullName,
    [string] $Odin = $env:NUVIA_ODIN
)
$ErrorActionPreference = "Stop"
if (-not $Odin) { $Odin = (Split-Path (Get-Command odin).Source) }
$bin = Join-Path $Ndk "toolchains\llvm\prebuilt\windows-x86_64\bin"
$cc = Join-Path $bin "aarch64-linux-android29-clang.cmd"
$ar = Join-Path $bin "llvm-ar.exe"
$work = Join-Path $env:TEMP "nuvia-box2d-android"
New-Item -ItemType Directory -Force $work | Out-Null
Get-ChildItem $work -Filter *.o | Remove-Item
$flags = @("-c", "-O2", "-DNDEBUG", "-ffp-contract=off", "-std=gnu17", "-fPIC", "-I$Src\include", "-I$Src\src")
foreach ($f in Get-ChildItem (Join-Path $Src "src") -Filter *.c) {
    & $cc @flags $f.FullName -o (Join-Path $work ($f.BaseName + ".o"))
    if ($LASTEXITCODE -ne 0) { throw "compile failed: $($f.Name)" }
}
$out = Join-Path $Odin "vendor\box2d\lib\box2d_other.a"
if (Test-Path $out) { Remove-Item $out }
& $ar rcs $out (Get-ChildItem $work -Filter *.o).FullName
Write-Host "Installed $out"
