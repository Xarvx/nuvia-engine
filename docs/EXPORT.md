# Exportación

Un juego = **el programa de Nuvia para ese sistema (la "plantilla") + un pack** con los scripts, las escenas y los archivos del proyecto.

```powershell
nuvia templates                    # qué plantillas hay en este equipo
nuvia templates install all        # las descarga (windows, linux, macos, android) a <carpeta de nuvia>/templates/
nuvia export windows MiJuego       # -> MiJuego.exe, que lleva el juego dentro, y SDL2.dll
nuvia export linux   MiJuego       # -> MiJuego.linux.tar   (tar -xf; ./run.sh)
nuvia export macos   MiJuego       # -> MiJuego.macos.tar   (MiJuego.app dentro; arm64, sin firmar)
nuvia export android MiJuego       # -> MiJuego.apk
nuvia export android MiJuego --install   # además lo pone en el móvil conectado por adb, y lo abre
nuvia export android MiJuego --aab --key mi.keystore   # -> MiJuego.aab, lo que pide Google Play
```

- El juego queda en `export/<plataforma>/` dentro del proyecto, o donde diga `-o <carpeta>`. Esa carpeta nunca entra en el pack.
- Antes se hace lo mismo que con `nuvia check`: se miran los ajustes, los scripts, las escenas y los archivos que nombran, y con un error no se exporta. También
  avisa de lo que solo falla fuera de Windows, como un archivo nombrado con otras mayúsculas.
- Para Windows no hace falta plantilla: sin ella se usa el propio `nuvia.exe`. Si está compilado sin `-Release` lo dice, porque el juego iría varias veces más lento.
- Una plantilla de una versión anterior de Nuvia sirve para seguir adelante, y se avisa: lo que el juego use de esta versión no estará.
- El nombre puede llevar cualquier letra. Lo que un sistema no deja poner en un archivo (`: / ? *`...) se quita solo del nombre del archivo.
- Linux y macOS salen como `.tar` para que el programa siga siendo ejecutable aunque se exporte desde Windows.

`--debug` hace un juego para probar, no para publicar: lleva la Konsole completa y, en Windows, abre una terminal con lo que imprime.

Las plantillas se publican en las *releases* de <https://github.com/Xarvx/nuvia-export-templates> (una por versión del motor, `v<ENGINE_VERSION>`).
`NUVIA_TEMPLATES_URL` cambia de dónde se bajan (otro servidor, o una carpeta con `file:///`). También se pueden compilar a mano (ver abajo).

## Lo que dice `project.nuvia`

| Clave | Uso |
|---|---|
| `name` | El nombre que se ve: en las propiedades del `.exe`, bajo el icono del móvil, en el `.app` |
| `icon` | Un PNG, mejor cuadrado y de 512 px o más. Es el icono del `.exe`, de la ventana, del `.apk` y del `.app`. Sin él, el de Nuvia |
| `icon_background` | El color de detrás del icono en Android, si el dibujo tiene huecos: `#2a3050`. Sin él, blanco ([cómo se ve](#el-icono-en-el-móvil)) |
| `package` | Identificador (`com.miestudio.mijuego`): Android `applicationId`, macOS `CFBundleIdentifier`. Por defecto `dev.nuvia.<nombre>` |
| `version`, `version_code` | La versión que se ve, y el número entero que Android compara al actualizar |
| `orientation` | `landscape`, `portrait`, `auto`; si falta se deduce de `width/height` |
| `export_skip` | Lo que se queda fuera del juego: `*.psd, borradores` ([cómo se escribe](#dejar-archivos-fuera-del-juego)) |
| `width`, `height` | Lo que mide el juego. La ventana de uno pequeño se abre un número entero de veces más grande ([píxeles grandes](2D.md#píxeles-grandes)) |
| `fullscreen` | `on` = empieza a pantalla completa. Un script lo cambia con `Game.fullscreen` |
| `background` | El color de donde no se dibuja nada: `#141a2a`. Un script lo cambia con `Game.background` |
| `max_fps` | Tope de fotogramas. **Android: 60 por defecto**, que gasta menos batería; `0` = las que dé la pantalla: a 120 Hz todo se mueve más suave |
| `smooth_motion` | `false` = lo que mueve la física no se ve de camino entre dos de sus pasos ([por qué se hace](PHYSICS.md#en-pantallas-de-más-de-60-hz)) |

## Dejar archivos fuera del juego

El pack lleva todo lo que hay en la carpeta del proyecto, menos lo que empieza por un punto y la carpeta `export`. Lo que solo sirve para hacerlo (un dibujo con sus
capas, un nivel a medias) se deja fuera con `export_skip`, una lista separada por comas:

```
export_skip = *.psd, borradores, arte/hero/*.png, /notas.txt
```

| Se escribe | Se queda fuera |
|---|---|
| `*.psd` | Todo archivo que acabe así, esté donde esté. `*` es cualquier trozo de un nombre: `*_viejo*` |
| `borradores` | Todo archivo o carpeta que se llame así, esté donde esté |
| `arte/hero/*.png`, `/notas.txt` | Con una `/`, lo que está justo ahí, contando desde la carpeta del proyecto |

- Una carpeta se queda fuera con todo lo que tiene dentro. Las mayúsculas dan igual.
- En el editor: clic derecho sobre un archivo o una carpeta, *Dejar fuera del juego*. Se ve apagado en la lista de archivos.
- Al jugar desde el editor, o con `nuvia run`, esos archivos siguen ahí: solo faltan en el juego exportado. Por eso `nuvia check` y `nuvia export` avisan cuando una escena, un
  script o un modelo nombra uno, y la escena principal o un global que se quede fuera es un error.
- `nuvia export` no mira si está bien lo que se queda fuera; `nuvia check`, sí.
- Al exportar se dice cuánto se ha dejado fuera. Si el juego lleva 1 MB o más de archivos que Nuvia no sabe leer, también se dice, y qué línea los quitaría.

## El juego de Windows

- Un `.exe` con el nombre, la versión y el icono del juego, que no abre ninguna terminal. Lo que imprime se puede guardar: `MiJuego.exe > registro.txt 2>&1`.
- Si le falta un trozo (una descarga cortada), lo dice en una ventana en vez de cerrarse sin más. Lo mismo si no puede abrir su primera escena.
- Se puede firmar después de exportarlo (`signtool sign ...`): el programa sabe dónde empieza y cuánto mide su pack, y lo que se añada detrás no estorba.

## Publicar en Android

| | Sale | Para qué |
|---|---|---|
| `nuvia export android MiJuego` | `MiJuego.apk` | Se instala tal cual: para probarlo, para tu web, para tiendas como itch.io |
| `nuvia export android MiJuego --aab` | `MiJuego.aab` | Google Play, que hace con él el `.apk` de cada móvil. No se puede instalar directamente |

### Tu clave

Un móvil solo cambia un juego por su versión nueva si las dos llevan la misma firma. Sin decir nada más, Nuvia firma con una clave de pruebas que se crea sola
(`~/.nuvia/debug.keystore`): vale para probar, pero Google Play no la acepta. La tuya se hace una vez:

```powershell
nuvia key C:\claves\mi.keystore
```

Y desde entonces se firma con ella, tanto un `.aab` como un `.apk`:

```powershell
nuvia export android MiJuego --aab --key C:\claves\mi.keystore
```

- **Guárdala fuera del proyecto y con una copia.** Quien la tenga puede publicar en tu nombre, y si la pierdes no podrás actualizar los juegos que repartas por tu cuenta.
- La contraseña se pide al hacerla y al exportar, y no se ve al escribirla. Nunca va en la orden ni en `project.nuvia`. Para exportar sin nadie delante, se deja en
  `NUVIA_KEY_PASS`.
- Vale también una clave que ya tuvieras, de Android Studio o de `keytool`. Si su archivo tiene más de una, `--key-name mijuego` dice cuál. La clave y su archivo tienen que
  tener la misma contraseña, que es lo habitual.
- Lo único que se puede leer de ella en el juego es su nombre, que es el del archivo.
- Una clave (`*.keystore`, `*.jks`) nunca va dentro del juego exportado, aunque esté en la carpeta del proyecto.

En el editor, *Archivo > Exportar para Google Play...* pide las dos cosas, y si todavía no hay ninguna clave la crea. Recuerda dónde está el archivo, pero no la contraseña.

### El icono en el móvil

Cada móvil recorta los iconos a su gusto: un círculo, un cuadrado de esquinas redondas... Nuvia mira el tuyo y lo prepara:

- Si **llena su cuadrado**, llena también esa forma. Lo que esté pegado a las esquinas se pierde.
- Si es **un dibujo con huecos alrededor**, se ve entero, lo más grande que cabe sin que lo recorten, sobre el color de `icon_background`.

### Probarlo en el móvil

`nuvia export android MiJuego --debug --install`, o en el editor *Archivo > Probar en el móvil (Android)*: con el móvil conectado por USB y la depuración USB activada
(Ajustes > Opciones de desarrollador), lo instala y lo abre. Lleva la Konsole completa.

### Antes de subirlo a Google Play

- `package = com.miestudio.mijuego` en `project.nuvia`: ese nombre no se puede cambiar una vez publicado.
- `version_code` más alto que el de la vez anterior.
- Un juego de hasta 500 MB (`export_skip` deja fuera lo que sobre).
- El juego dice que está hecho para Android 16 (API 36), que es lo que Google Play exige desde agosto de 2026. Lo pone `nuvia` al exportar, no la plantilla: cuando pidan
  otra versión bastará con un Nuvia nuevo.

## Estado verificado

| Destino | Estado |
|---|---|
| Windows x64 | **Verificado**: el juego se abre desde el escritorio con su icono y sin terminal, también con datos añadidos detrás (como los de una firma) y cortado |
| Android arm64 | **Verificado en un Galaxy S25 Ultra (Android 16)**: instala, arranca, render GLES2, táctil multitouch y mando virtual responden. Mínimo API 29, solo arm64 (Odin no genera armv7). **No probado en gama baja/media**: ver abajo |
| `.aab` de Google Play | **Comprobado con `bundletool` 1.18.3**, la herramienta de Google: lo da por válido y hace con él `.apk` bien firmados y alineados a 16 KB. Todavía no se ha subido ninguno a Google Play, ni se ha probado en un móvil un juego hecho para Android 16 |
| Icono de Android | **Comprobado con `aapt2` y `bundletool`**, y dibujado con la forma que le dan tres clases de móviles. No visto todavía en uno |
| Linux x64 | **Verificado en Ubuntu 26.04 dentro de WSL2** (2026-12-26): los 25 ejemplos y una partida entera de `examples/sparks` exportado, por software, con OpenGL (Mesa) y con la GPU (Mesa D3D12). Sonido por PulseAudio: lo que sale es igual al archivo original (WAV y OGG). No ejecutado en un PC con Linux instalado. El `.tar` exportado se abre y arranca en WSL (2026-12-27). El sistema debe tener `libasound2`, `libpulse0`, `libxss1` y `libdecor-0-0` (los traen los escritorios habituales, no un Ubuntu mínimo) |
| macOS arm64 | Plantilla compilada por CI (incluye Jolt, Box2D es de Odin; el CI la arranca sin pantalla y corre `physics_smoke`); **no ejecutado** en un Mac real todavía. Sin firmar ni notarizar (clic derecho > Abrir). El `Info.plist` y el icono (`.icns`) se han leído de vuelta, no vistos en un Mac |

### Android en dispositivos modestos
Solo se probó en un móvil de gama muy alta. Lo que se hizo para no depender de él:
- Renderer SDL2 (GLES2), sin extensiones; `minSdk 29`; ventana a resolución nativa pero el juego renderiza en su resolución lógica (480x270 en los ejemplos), así que el coste de relleno es bajo.
- `max_fps = 60` por defecto en Android.
- En Android el motor escribe cada ~5 s en logcat (`adb logcat -s Nuvia`) `perf: cpu/frame avg X ms, worst Y ms | fps | objects N`. En un S25 el ejemplo del mando virtual gasta ~0.4 ms/frame (de 16.7 disponibles); un núcleo de gama media es ~4-8x más lento, así que hay margen, pero **mídelo en tu dispositivo objetivo**. Con `NUVIA_PERF=1` se activa el mismo log en escritorio.
- La memoria del ejemplo mando virtual: ~130 MB RSS total (la mayor parte es gráficos del sistema).

## Compilar las plantillas tú mismo

- **Windows:** `.\build.ps1 -Template windows` -> `build\templates\windows_x86_64\`.
- **Android:** `.\build.ps1 -Template android` (usa `tools/android/build_template.ps1`). Necesita Android SDK (build-tools, una plataforma estable), NDK, JDK 17+ y `gh` (descarga el código fuente de SDL2) en Windows. `NUVIA_ANDROID_WORK` fija una carpeta de trabajo (conviene en un disco grande). Produce `libmain.so`, `libSDL2.so`, `classes.dex` y el icono en `build\templates\android_arm64\`. El APK final se arma sin Gradle (aapt2 + ZIP propio alineado a 16 KB + apksigner).
- **Linux / macOS:** compilar en ese sistema (Odin no enlaza cruzado desde Windows sin sysroot): `sh <odin>/vendor/stb/src/build_stb.sh && odin build src -o:speed -out:nuvia` y copiar a `build/templates/linux_x86_64/` o `macos_arm64/` junto a `libSDL2` si no es del sistema (en macOS el `sdl2` de Homebrew es ahora `sdl2-compat` y exige SDL3: el CI compila SDL2 2.32.8 real). Para Physics3D, `sh tools/jolt/build_posix.sh` y `-define:NUVIA_JOLT=true`; para Box2D en Linux, `bash <odin>/vendor/box2d/build_box2d.sh`. El repositorio de plantillas lo automatiza con un workflow.

Detalles del APK: el `.so` va sin comprimir y alineado a 16 KB (requisito de Android 15+); `extractNativeLibs=false`; la firma es v2/v3 (`apksigner --alignment-preserved`).
El `.aab` lleva las mismas piezas ordenadas de otra manera (`src/command/aab.odin`) y lo firma `jarsigner`, porque `apksigner` no sabe. El manifiesto de los dos es
`tools/android/AndroidManifest.xml.tmpl`, que va dentro de `nuvia`; la versión de Android para la que se hacen es `TARGET_ANDROID` (`src/command/apk.odin`).

## Konsole en las exportaciones

`nuvia export <plataforma>` (release) empaqueta `konsole = off`; `--debug` empaqueta `konsole = debug` (consola completa, no publicar). Detalles y seguridad en `docs/KONSOLE.md`.

## Cómo está hecho

`src/command/` (una orden de `nuvia` por fila en `COMMANDS`, una plataforma por fila en `TARGETS` de `export.odin`):

- `exe.odin` añade al `.exe` una sección con sus propios recursos (icono, versión) y el pack detrás. `tar.odin` escribe el `.tar` y el `.app`. `apk.odin` arma el `.apk`.
- El programa lleva dentro una marca (`Runtime_Mark` en `engine/program.odin`) donde el exportador escribe dónde está el pack y cuánto mide. En Linux, macOS y
  Android el pack va aparte (`game.npk`). Una plantilla sin marca es de antes de esto.
- `RUNTIME_LEVEL` sube cuando lo que hace esta versión de Nuvia puede no funcionar en las plantillas de la anterior.
- Pruebas: `tests/command_test.odin` exporta de verdad con plantillas inventadas y lee lo que sale.
