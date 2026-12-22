<#
 Builds the Android export template (arm64-v8a) into build\templates\android_arm64\ :
   libmain.so      the Nuvia runtime (Odin, -subtarget:android), entry point SDL_main
   libSDL2.so      SDL2 built from source with the NDK
   classes.dex     SDL's Java glue (SDLActivity...) compiled with javac + d8
   AndroidManifest.xml.tmpl, ic_launcher.png
 Needs: Android SDK (build-tools, one platform), NDK, JDK 17+, Odin, `gh` or `curl` (to fetch the SDL source once).
 Heavy intermediates (SDL source/objects) go to -WorkDir (default: $env:NUVIA_ANDROID_WORK, else build\android_work);
 put it on a roomy drive:  .\tools\android\build_template.ps1 -WorkDir X:\nuvia-android
 Also writes arm64 STB static libs into <odin>\vendor\stb\lib (Odin only ships host ones; harmless on Windows).
#>
param(
    [string]$WorkDir = $env:NUVIA_ANDROID_WORK,
    [string]$SdlVersion = "2.32.10",
    [int]$MinApi = 29
)
$ErrorActionPreference = "Stop"
$repo = Resolve-Path (Join-Path $PSScriptRoot "..\..")
if (-not $WorkDir) { $WorkDir = Join-Path $repo "build\android_work" }
New-Item -ItemType Directory -Force $WorkDir | Out-Null

function Latest($dir) { Get-ChildItem $dir -Directory | Sort-Object { [version]($_.Name -replace '[^\d\.].*$', '') } | Select-Object -Last 1 }

# ---- locate toolchains ----
$sdk = $env:ANDROID_HOME; if (-not $sdk) { $sdk = $env:ANDROID_SDK_ROOT }; if (-not $sdk) { $sdk = "$env:LOCALAPPDATA\Android\Sdk" }
if (-not (Test-Path $sdk)) { throw "Android SDK not found (set ANDROID_HOME)" }
$ndk = $env:ANDROID_NDK_HOME; if (-not $ndk) { $ndk = (Latest "$sdk\ndk").FullName }
$bt = (Latest "$sdk\build-tools").FullName
# newest *stable* platform (android-36), not previews like android-37.0
$platform = Get-ChildItem "$sdk\platforms" -Directory | Where-Object { $_.Name -match '^android-\d+$' -and (Test-Path "$($_.FullName)\android.jar") } | Sort-Object { [int]($_.Name -replace '\D', '') } | Select-Object -Last 1
$androidJar = "$($platform.FullName)\android.jar"
$llvm = "$ndk\toolchains\llvm\prebuilt\windows-x86_64\bin"
if (-not (Test-Path "$llvm\llvm-ar.exe")) { throw "NDK llvm toolchain not found in $ndk" }
$odinDir = if ($env:NUVIA_ODIN) { $env:NUVIA_ODIN } elseif (Get-Command odin -ErrorAction SilentlyContinue) { Split-Path (Get-Command odin).Source } else { Join-Path $repo "..\_sdk\odin\dist" }
$odinDir = (Resolve-Path $odinDir).Path
Write-Host "SDK=$sdk`nNDK=$ndk`nbuild-tools=$bt`nandroid.jar=$androidJar`nwork=$WorkDir"

# ---- SDL2 (source -> libSDL2.so) ----
$sdlSrc = Join-Path $WorkDir "SDL2-$SdlVersion"
if (-not (Test-Path $sdlSrc)) {
    $tgz = Join-Path $WorkDir "SDL2-$SdlVersion.tar.gz"
    if (-not (Test-Path $tgz)) {
        if (Get-Command gh -ErrorAction SilentlyContinue) { gh release download "release-$SdlVersion" -R libsdl-org/SDL -p "SDL2-$SdlVersion.tar.gz" -D $WorkDir }
        else { curl.exe -L -o $tgz "https://github.com/libsdl-org/SDL/releases/download/release-$SdlVersion/SDL2-$SdlVersion.tar.gz" }
    }
    tar -xzf $tgz -C $WorkDir 2>$null   # symlink errors in android-project-ant are harmless
}
$sdlSo = Join-Path $WorkDir "ndkobj\local\arm64-v8a\libSDL2.so"
if (-not (Test-Path $sdlSo)) {
    Push-Location $sdlSrc
    $env:Path = "$ndk;$env:Path"
    $w = $WorkDir -replace '\\', '/'
    cmd /c "ndk-build.cmd NDK_PROJECT_PATH=$w/ndkout APP_BUILD_SCRIPT=Android.mk APP_PLATFORM=android-$MinApi APP_ABI=arm64-v8a NDK_OUT=$w/ndkobj NDK_LIBS_OUT=$w/ndklibs -j8 SDL2"
    Pop-Location
    if (-not (Test-Path $sdlSo)) { throw "ndk-build did not produce libSDL2.so" }
}

# ---- STB static libs for arm64 (Odin's vendor:stb only ships host builds) ----
$stbSrc = "$odinDir\vendor\stb\src"; $stbLib = "$odinDir\vendor\stb\lib"
foreach ($n in 'stb_image', 'stb_image_write', 'stb_image_resize2', 'stb_rect_pack', 'stb_sprintf', 'stb_truetype', 'stb_vorbis') {
    if (Test-Path "$stbLib\$n.a") { continue }
    $o = Join-Path $WorkDir "$n.o"
    & "$llvm\aarch64-linux-android$MinApi-clang.cmd" -c -O2 -fPIC -DNDEBUG -fmacro-prefix-map="$stbSrc=stb" -ffile-prefix-map="$stbSrc=stb" "$stbSrc\$n.c" -o $o
    & "$llvm\llvm-ar.exe" rcs "$stbLib\$n.a" $o
}

# ---- Java glue -> classes.dex ----
$dst = Join-Path $repo "build\templates\android_arm64"
New-Item -ItemType Directory -Force $dst | Out-Null
$cls = Join-Path $WorkDir "classes"
Remove-Item $cls -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force $cls | Out-Null
$java = Get-ChildItem "$sdlSrc\android-project\app\src\main\java" -Recurse -Filter *.java | ForEach-Object FullName
$ErrorActionPreference = "Continue" # Windows PowerShell 5.1 turns javac's harmless notes (stderr) into a fatal error
& javac -encoding UTF-8 --release 8 -nowarn -cp $androidJar -d $cls @java 2>&1 | Where-Object { $_ -notmatch 'warning|Note:' }
$javacExit = $LASTEXITCODE
$ErrorActionPreference = "Stop"
if ($javacExit -ne 0) { throw "javac failed" }
$classFiles = Get-ChildItem $cls -Recurse -Filter *.class | ForEach-Object FullName
& "$bt\d8.bat" --release --min-api $MinApi --lib $androidJar --output $dst @classFiles
if (-not (Test-Path "$dst\classes.dex")) { throw "d8 failed" }

# ---- runtime (Odin) ----
$env:ODIN_ANDROID_SDK = $sdk; $env:ODIN_ANDROID_NDK = $ndk
$joltDef = if (Test-Path (Join-Path $repo "third_party\jolt\android\libjoltc.a")) { "-define:NUVIA_JOLT=true" } else { "-define:NUVIA_JOLT=false" }
$hbDef = if (Test-Path (Join-Path $repo "third_party\harfbuzz\android\libharfbuzz.a")) { "-define:NUVIA_HARFBUZZ=true" } else { "-define:NUVIA_HARFBUZZ=false" }
$wl = (Join-Path $WorkDir "ndkobj\local\arm64-v8a") -replace '\\', '/'
& "$odinDir\odin.exe" build (Join-Path $repo "src\android") -target:linux_arm64 -subtarget:android -build-mode:shared -o:speed -obfuscate-source-code-locations $joltDef $hbDef "-out:$dst\libmain.so" "-extra-linker-flags:-L$wl"
if ($LASTEXITCODE -ne 0) { throw "odin android build failed" }
Copy-Item $sdlSo "$dst\libSDL2.so" -Force
foreach ($so in 'libmain.so', 'libSDL2.so') { & "$llvm\llvm-strip.exe" --strip-unneeded "$dst\$so" }

# ---- manifest template + default icon ----
Copy-Item (Join-Path $PSScriptRoot "AndroidManifest.xml.tmpl") $dst -Force
$icon = Join-Path $repo "Icon.png"
if (Test-Path $icon) {
    Add-Type -AssemblyName System.Drawing
    $src = [System.Drawing.Image]::FromFile($icon)
    $bmp = New-Object System.Drawing.Bitmap 192, 192
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.InterpolationMode = 'HighQualityBicubic'; $g.Clear([System.Drawing.Color]::Transparent)
    $s = [math]::Min(192 / $src.Width, 192 / $src.Height); $w2 = [int]($src.Width * $s); $h2 = [int]($src.Height * $s)
    $g.DrawImage($src, [int]((192 - $w2) / 2), [int]((192 - $h2) / 2), $w2, $h2)
    $bmp.Save("$dst\ic_launcher.png", [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose(); $src.Dispose()
}
Get-ChildItem $dst | Select-Object Name, Length | Format-Table -AutoSize
Write-Host "Android template ready: $dst"
