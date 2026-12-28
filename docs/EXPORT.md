# Exportación

Modelo (como Godot): **binario runtime del destino ("plantilla") + pack `.npk`** con los assets y scripts.

```powershell
nuvia templates install all        # descarga las plantillas (windows, linux, macos, android) a <carpeta de nuvia>/templates/
nuvia export windows MiJuego       # -> MiJuego.exe (autocontenido, + SDL2.dll)
nuvia export linux   MiJuego       # -> <Nombre>.linux.tar   (tar -xf; ./run.sh)
nuvia export macos   MiJuego       # -> <Nombre>.macos.tar   (<Nombre>.app dentro; arm64, sin firmar)
nuvia export android MiJuego       # -> <Nombre>.apk firmado con la clave de debug
nuvia export android MiJuego --install   # además lo instala por adb y lo lanza
```

`nuvia export` hace antes lo mismo que `nuvia check`: mira los ajustes, los scripts, las escenas y los archivos que nombran, y con un error no exporta. También avisa de lo que solo falla
fuera de Windows, como un archivo nombrado con otras mayúsculas. Linux y macOS salen como `.tar` para conservar el bit de ejecución aunque se exporte desde Windows.

Las plantillas se publican como assets de las *releases* de <https://github.com/Xarvx/nuvia-export-templates> (una por versión del motor, `v<ENGINE_VERSION>`).
`NUVIA_TEMPLATES_URL` cambia la URL base (espejo o servidor local). También se pueden compilar a mano (ver abajo).

## Claves de `project.nuvia` relevantes para exportar

| Clave | Uso |
|---|---|
| `name` | Nombre visible (etiqueta del APK, nombre del `.app`/carpeta) |
| `icon` | PNG del icono del juego (Android). Por defecto el icono de Nuvia |
| `package` | Identificador (Android `applicationId`, macOS `CFBundleIdentifier`). Por defecto `dev.nuvia.<nombre>` |
| `version`, `version_code` | Versión visible y entera (Android `versionName/versionCode`) |
| `orientation` | `landscape`, `portrait`, `auto`; si falta se deduce de `width/height` |
| `max_fps` | Tope de fotogramas. **Android: 60 por defecto** (pantallas de 120 Hz gastarían batería sin ganancia); `0` = las que dé la pantalla |

## Estado verificado

| Destino | Estado |
|---|---|
| Windows x64 | **Verificado**: exe autocontenido, icono de Nuvia incrustado |
| Android arm64 | **Verificado en un Galaxy S25 Ultra (Android 16)**: instala, arranca, render GLES2, táctil multitouch y mando virtual responden. Mínimo API 29, solo arm64 (Odin no genera armv7). **No probado en gama baja/media**: ver abajo |
| Linux x64 | **Verificado en Ubuntu 26.04 dentro de WSL2** (2026-12-26): los 25 ejemplos y una partida entera de `examples/sparks` exportado, por software, con OpenGL (Mesa) y con la GPU (Mesa D3D12). Sonido por PulseAudio: lo que sale es igual al archivo original (WAV y OGG). No ejecutado en un PC con Linux instalado. El sistema debe tener `libasound2`, `libpulse0`, `libxss1` y `libdecor-0-0` (los traen los escritorios habituales, no un Ubuntu mínimo) |
| macOS arm64 | Plantilla compilada por CI (incluye Jolt, Box2D es de Odin; el CI la arranca sin pantalla y corre `physics_smoke`); **no ejecutado** en un Mac real todavía. Sin firmar ni notarizar (clic derecho > Abrir) |

### Android en dispositivos modestos
Solo se probó en un móvil de gama muy alta. Lo que se hizo para no depender de él:
- Renderer SDL2 (GLES2), sin extensiones; `minSdk 29`; ventana a resolución nativa pero el juego renderiza en su resolución lógica (480x270 en los ejemplos), así que el coste de relleno es bajo.
- `max_fps = 60` por defecto en Android.
- En Android el motor escribe cada ~5 s en logcat (`adb logcat -s Nuvia`) `perf: cpu/frame avg X ms, worst Y ms | fps | objects N`. En un S25 el ejemplo del mando virtual gasta ~0.4 ms/frame (de 16.7 disponibles); un núcleo de gama media es ~4-8x más lento, así que hay margen, pero **mídelo en tu dispositivo objetivo**. Con `NUVIA_PERF=1` se activa el mismo log en escritorio.
- La memoria del ejemplo mando virtual: ~130 MB RSS total (la mayor parte es gráficos del sistema).

## Compilar las plantillas tú mismo

- **Windows:** `.\build.ps1 -Template windows` -> `build\templates\windows_x86_64\`.
- **Android:** `.\build.ps1 -Template android` (usa `tools/android/build_template.ps1`). Necesita Android SDK (build-tools, una plataforma estable), NDK, JDK 17+ y `gh` (descarga el código fuente de SDL2) en Windows. `NUVIA_ANDROID_WORK` fija una carpeta de trabajo (conviene en un disco grande). Produce `libmain.so`, `libSDL2.so`, `classes.dex`, manifest y icono en `build\templates\android_arm64\`. El APK final se arma sin Gradle (aapt2 + ZIP propio alineado a 16 KB + apksigner).
- **Linux / macOS:** compilar en ese sistema (Odin no enlaza cruzado desde Windows sin sysroot): `sh <odin>/vendor/stb/src/build_stb.sh && odin build src -o:speed -out:nuvia` y copiar a `build/templates/linux_x86_64/` o `macos_arm64/` junto a `libSDL2` si no es del sistema (en macOS el `sdl2` de Homebrew es ahora `sdl2-compat` y exige SDL3: el CI compila SDL2 2.32.8 real). Para Physics3D, `sh tools/jolt/build_posix.sh` y `-define:NUVIA_JOLT=true`; para Box2D en Linux, `bash <odin>/vendor/box2d/build_box2d.sh`. El repositorio de plantillas lo automatiza con un workflow.

Detalles del APK: el `.so` va sin comprimir y alineado a 16 KB (requisito de Android 15+); `extractNativeLibs=false`; la firma es v2/v3 (`apksigner --alignment-preserved`). La clave de debug se crea sola en `~/.nuvia/debug.keystore`; para publicar en Play Store firma el `.apk` tú con tu propia clave.

## Konsole en las exportaciones

`nuvia export <plataforma>` (release) empaqueta `konsole = off`; `--debug` empaqueta `konsole = debug` (consola completa, no publicar). Detalles y seguridad en `docs/KONSOLE.md`.
