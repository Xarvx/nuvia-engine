# Builds JoltC + Jolt Physics 5.7 for Windows x64 (MSVC, static, /MD, no LTO, no AVX) into third_party/jolt/windows/.
# Needs git, cmake and Visual Studio Build Tools; run from a "x64 Native Tools" prompt or let CMake find VS. Used by the template CI.
# (build_windows.bat is the same recipe with the paths of the author's machine.)
param([string] $Work = (Join-Path $env:TEMP "nuvia-jolt"))
$ErrorActionPreference = "Stop"
$JoltcCommit = "add2fad"
$here = Resolve-Path (Join-Path $PSScriptRoot "..\..")
New-Item -ItemType Directory -Force $Work | Out-Null
$src = Join-Path $Work "joltc"
for ($i = 0; $i -lt 5 -and -not (Test-Path $src); $i++) { git clone https://github.com/amerkoleci/joltc $src; if ($LASTEXITCODE) { Remove-Item $src -Recurse -Force -ErrorAction SilentlyContinue; Start-Sleep 10 } }
if (-not (Test-Path $src)) { throw "clone failed" }
git -C $src checkout -q $JoltcCommit
# static builds have no PDB to install
$cm = Join-Path $src "CMakeLists.txt"
(Get-Content $cm -Raw) -replace 'if \(MSVC\)(\s+install\(FILES \$<TARGET_PDB_FILE)', 'if (MSVC AND JPH_BUILD_SHARED)$1' | Set-Content $cm -NoNewline
$build = Join-Path $Work "build"
cmake -S $src -B $build -A x64 -DJPH_BUILD_SHARED=OFF -DINTERPROCEDURAL_OPTIMIZATION=OFF -DUSE_STATIC_MSVC_RUNTIME_LIBRARY=OFF `
    -DUSE_AVX=OFF -DUSE_AVX2=OFF -DUSE_AVX512=OFF -DUSE_FMADD=OFF -DUSE_F16C=OFF -DUSE_LZCNT=OFF -DUSE_TZCNT=OFF
if ($LASTEXITCODE) { throw "configure failed" }
cmake --build $build --config Release --target joltc --parallel 4
if ($LASTEXITCODE) { throw "build failed" }
$out = Join-Path $here "third_party\jolt\windows"
New-Item -ItemType Directory -Force $out | Out-Null
foreach ($n in "joltc.lib", "Jolt.lib") {
    $f = Get-ChildItem $build -Recurse -Filter $n | Select-Object -First 1
    if (-not $f) { throw "$n not found" }
    Copy-Item $f.FullName (Join-Path $out $n) -Force
}
Get-ChildItem $out
