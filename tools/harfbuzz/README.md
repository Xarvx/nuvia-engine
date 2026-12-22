# HarfBuzz para Nuvia (texto en escrituras complejas)

Nuvia usa [HarfBuzz](https://github.com/harfbuzz/harfbuzz) (MIT) para dar forma al texto en devanagari, bengalí, tamil, tailandés,
laosiano, jemer, birmano, tibetano... (`src/engine/hb.odin` + `shaping.odin`). El árabe y el hebreo siguen con las tablas propias
de `src/uni`. La librería **no se versiona** (decenas de MB); va en `third_party/harfbuzz/<plataforma>/` y `build.ps1` pasa
`-define:NUVIA_HARFBUZZ=true` solo si la encuentra. Sin ella el motor compila igual y esas escrituras se ven como glifos sueltos.

| Plataforma | Archivo en `third_party/harfbuzz/...` | Estado |
|---|---|---|
| `windows/` | `harfbuzz.lib` | compilado y verificado (devanagari, tailandés, bengalí con fuentes del sistema) |
| `android/` | `libharfbuzz.a` | compilada con el NDK (`build_android.ps1`) y **enlazada** en `libmain.so` ; verificado en un Galaxy S25 Ultra (2026-12-22): hindi, tailandés, bengalí y línea mezclada se ven igual que en Windows |
| `linux/`, `macos/` | `libharfbuzz.a` | `build_posix.sh` (clang++, `harfbuzz.cc`): compila y enlaza en el CI de plantillas (2026-12-22) y el runtime arranca; **sin comprobar cómo se dibuja el texto** |

## Windows
1. Descargar `harfbuzz-<versión>.tar.xz` de las releases (probado con 15.2.0) y extraer su carpeta `src` en `third_party/harfbuzz/src`.
2. `powershell tools\harfbuzz\build_windows.ps1` compila `src\harfbuzz.cc` (un solo archivo, MSVC `/MT`, sin ICU/GLib/FreeType)
   y deja `third_party\harfbuzz\windows\harfbuzz.lib`. Después `.\build.ps1` ya lo usa.

## Android
`powershell tools\harfbuzz\build_android.ps1` (necesita el NDK; usa `third_party/harfbuzz/src`) deja `third_party/harfbuzz/android/libharfbuzz.a`.
`tools/android/build_template.ps1` pasa `-define:NUVIA_HARFBUZZ=true` solo si la encuentra.

## Linux / macOS
`sh tools/harfbuzz/build_posix.sh` descarga la release (con SHA-256 fijo) si falta `src`, y deja `third_party/harfbuzz/<linux|macos>/libharfbuzz.a`.

## CI de plantillas
El workflow de `Xarvx/nuvia-export-templates` ejecuta estos scripts (`continue-on-error`): si HarfBuzz no compila, el runtime sale igual,
sin shaping complejo, y no se rompe la plantilla. Windows lo compila con `/MT` (el valor por defecto), como Jolt: mezclar `/MT` y `/MD` no enlaza.
