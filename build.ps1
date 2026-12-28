<#
 Nuvia Engine build script.
   .\build.ps1                    build the editor/runtime  -> build\nuvia.exe (+ SDL2.dll)
   .\build.ps1 -Release           optimised build
   .\build.ps1 -Test              run the tests
   .\build.ps1 -TestEditor        drive the editor as a person would (tests\editor), with its window hidden
   .\build.ps1 -Bench             measure how long KScript takes for each thing (tests\bench)
   .\build.ps1 -Template linux    build an export template for a target (windows|linux|android)
 Odin is looked up in $env:NUVIA_ODIN, then PATH, then ..\_sdk\odin\dist.
#>
param([switch]$Release, [switch]$Test, [switch]$TestEditor, [switch]$Bench, [string]$Template = "")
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

# What does not come with the repository goes in only when it is there: the 3D physics (Jolt, tools/jolt/README.md) and the letters of
# Hindi, Thai... (HarfBuzz, tools/harfbuzz/README.md).
function Get-Extras([string]$system, [string]$jolt, [string]$harfbuzz) {
    if (Test-Path (Join-Path $root "third_party\jolt\$system\$jolt")) { "-define:NUVIA_JOLT=true" } else { Write-Host "note: without 3D physics (tools\jolt\README.md)" }
    if (Test-Path (Join-Path $root "third_party\harfbuzz\$system\$harfbuzz")) { "-define:NUVIA_HARFBUZZ=true" }
}
$extras = @(Get-Extras "windows" "joltc.lib" "harfbuzz.lib")
$opt = @(if ($Release) { "-o:speed" } else { "-o:none"; "-debug" }) + $extras

if ($Test) {
    & $odin test (Join-Path $root "tests") "-out:$root\build\tests.exe" @extras -define:ODIN_TEST_THREADS=1 -define:ODIN_TEST_TRACK_MEMORY=false
    exit $LASTEXITCODE
}

if ($Bench) {
    New-Item -ItemType Directory -Force (Join-Path $root "build") | Out-Null
    & $odin build (Join-Path $root "tests\bench") -o:speed @extras "-out:$root\build\bench.exe"
    if ($LASTEXITCODE -ne 0) { throw "build failed" }
    Copy-Item (Join-Path $odinDir "vendor\sdl2\SDL2.dll") (Join-Path $root "build") -Force
    & "$root\build\bench.exe"
    exit $LASTEXITCODE
}

# scripts that call themselves many times need more than the usual megabyte of stack
$stack = "-extra-linker-flags:/STACK:8388608"

if ($TestEditor) {
    # Its own nuvia.exe, so an open editor is not in the way. Each file says in its first line which example it works on: a copy of it.
    $dir = Join-Path $root "build\test_editor"
    New-Item -ItemType Directory -Force $dir | Out-Null
    & $odin build (Join-Path $root "src") @opt "-out:$dir\nuvia.exe" $stack
    if ($LASTEXITCODE -ne 0) { throw "build failed" }
    Copy-Item (Join-Path $odinDir "vendor\sdl2\SDL2.dll") $dir -Force
    $env:NUVIA_HIDDEN = "1"; $env:NUVIA_EDITOR_LANG = "en"; $env:NUVIA_SAVE_DIR = "$dir\saves"
    $waiting = [System.Collections.Queue]@(Get-ChildItem (Join-Path $root "tests\editor\*.hand"))
    $running = @(); $bad = 0; $told = 0
    while ($waiting.Count -or $running.Count) {
        while ($waiting.Count -and $running.Count -lt 3) {
            $file = $waiting.Dequeue()
            if ((Get-Content $file.FullName -TotalCount 1) -notmatch '^# (examples/(\w+)|no project):') { throw "$($file.Name): its first line is '# examples/<name>: what it tests', or '# no project: ...' for the first screen" }
            $example = $Matches[2]
            $copy = Join-Path $dir $file.BaseName
            if (Test-Path $copy) { Remove-Item $copy -Recurse -Force }
            if ($example) { Copy-Item (Join-Path $root "examples\$example") $copy -Recurse } else { New-Item -ItemType Directory $copy | Out-Null }
            if (Test-Path "$copy\.nuvia") { Remove-Item "$copy\.nuvia" -Recurse -Force } # how somebody left it
            $env:NUVIA_EDITOR_HAND = $file.FullName
            $env:NUVIA_EDITOR_USER = "$copy.user"
            if (Test-Path $env:NUVIA_EDITOR_USER) { Remove-Item $env:NUVIA_EDITOR_USER -Recurse -Force }
            $p = Start-Process "$dir\nuvia.exe" $(if ($example) { "edit", "." } else { "edit" }) -WorkingDirectory $copy -NoNewWindow -PassThru -RedirectStandardOutput "$copy.txt" -RedirectStandardError "$copy.err.txt"
            $null = $p.Handle   # without it there is no exit code
            $running += [pscustomobject]@{ Name = $file.BaseName; Process = $p; Log = "$copy.txt"; Until = (Get-Date).AddMinutes(2) }
        }
        Start-Sleep -Milliseconds 100
        foreach ($t in $running) { if (-not $t.Process.HasExited -and (Get-Date) -gt $t.Until) { $t.Process.Kill(); $t.Process.WaitForExit() } }
        $done = @($running | Where-Object { $_.Process.HasExited })   # asked once: one that ends meanwhile is told in the next turn
        foreach ($t in $done) {
            $ok = $t.Process.ExitCode -eq 0
            Write-Host "$(if ($ok) { 'ok  ' } else { 'BAD ' }) $($t.Name)"
            if (-not $ok) { $bad++; Get-Content $t.Log | Where-Object { $_ -match '^HAND' } | ForEach-Object { Write-Host "     $_" } }
        }
        $running = @($running | Where-Object { $_ -notin $done })
        $told += $done.Count
    }
    if ($bad) { Write-Host "$bad of $told did not go as expected: see $dir"; exit 1 }
    Write-Host "all $told as expected"
    exit 0
}

if ($Template) {
    switch ($Template) {
        "windows" { $dir = "windows_x86_64"; $args_ = @("-target:windows_amd64", "-resource:$root\src\nuvia.rc", $stack) + $extras; $out = "nuvia.exe" }
        "linux"   { $dir = "linux_x86_64";   $args_ = @("-target:linux_amd64") + @(Get-Extras "linux" "libjoltc.a" "libharfbuzz.a"); $out = "nuvia" }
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
& $odin build (Join-Path $root "src") @opt "-out:$root\build\nuvia.exe" "-resource:$root\src\nuvia.rc" $stack -vet -strict-style
if ($LASTEXITCODE -ne 0) { throw "build failed" }
Copy-Item (Join-Path $odinDir "vendor\sdl2\SDL2.dll") (Join-Path $root "build") -Force
# windows export template = this very binary
$wt = Join-Path $root "build\templates\windows_x86_64"
New-Item -ItemType Directory -Force $wt | Out-Null
Copy-Item "$root\build\nuvia.exe", "$root\build\SDL2.dll" $wt -Force
Write-Host "OK -> build\nuvia.exe"
