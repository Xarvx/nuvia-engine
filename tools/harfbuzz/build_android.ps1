<#
 Builds HarfBuzz (MIT) for Android arm64 with the NDK: third_party\harfbuzz\android\libharfbuzz.a
 Needs third_party\harfbuzz\src\harfbuzz.cc (see README.md). Same single-file build as the other platforms.
 Usage: .\build_android.ps1 [-Ndk <ndk folder>] [-Api 29]
#>
param(
    [string] $Ndk = $env:ANDROID_NDK_HOME,
    [int] $Api = 29
)
$ErrorActionPreference = "Stop"
$root = Resolve-Path (Join-Path $PSScriptRoot "..\..")
$src = Join-Path $root "third_party\harfbuzz\src"
if (-not (Test-Path (Join-Path $src "harfbuzz.cc"))) { throw "third_party\harfbuzz\src\harfbuzz.cc not found (see tools/harfbuzz/README.md)" }
if (-not $Ndk) {
    $sdk = $env:ANDROID_HOME; if (-not $sdk) { $sdk = $env:ANDROID_SDK_ROOT }; if (-not $sdk) { $sdk = "$env:LOCALAPPDATA\Android\Sdk" }
    $Ndk = (Get-ChildItem "$sdk\ndk" -Directory | Sort-Object { [version]($_.Name -replace '[^\d\.].*$', '') } | Select-Object -Last 1).FullName
}
$bin = Join-Path $Ndk "toolchains\llvm\prebuilt\windows-x86_64\bin"
$cxx = Join-Path $bin "aarch64-linux-android$Api-clang++.cmd"
$ar = Join-Path $bin "llvm-ar.exe"
$out = Join-Path $root "third_party\harfbuzz\android"
New-Item -ItemType Directory -Force $out | Out-Null
$obj = Join-Path $out "harfbuzz.o"
& $cxx -c -O2 -fPIC -fno-exceptions -fno-rtti -std=c++17 -DNDEBUG "-I$src" (Join-Path $src "harfbuzz.cc") -o $obj
if ($LASTEXITCODE -ne 0) { throw "clang++ failed" }
$lib = Join-Path $out "libharfbuzz.a"
if (Test-Path $lib) { Remove-Item $lib }
& $ar rcs $lib $obj
if ($LASTEXITCODE -ne 0) { throw "llvm-ar failed" }
Remove-Item $obj
Write-Host "OK -> $lib"
