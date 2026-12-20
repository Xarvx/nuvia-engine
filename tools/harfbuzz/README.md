# HarfBuzz para Nuvia (texto en escrituras complejas)

Nuvia usa [HarfBuzz](https://github.com/harfbuzz/harfbuzz) (MIT) para dar forma al texto en devanagari, bengalí, tamil, tailandés,
laosiano, jemer, birmano, tibetano... (`src/engine/hb.odin` + `shaping.odin`). El árabe y el hebreo siguen con las tablas propias
de `src/uni`. La librería **no se versiona** (decenas de MB); va en `third_party/harfbuzz/<plataforma>/` y `build.ps1` pasa
`-define:NUVIA_HARFBUZZ=true` solo si la encuentra. Sin ella el motor compila igual y esas escrituras se ven como glifos sueltos.

| Plataforma | Archivo en `third_party/harfbuzz/...` | Estado |
|---|---|---|
| `windows/` | `harfbuzz.lib` | compilado y verificado (devanagari, tailandés, bengalí con fuentes del sistema) |
| `linux/`, `macos/`, `android/` | `libharfbuzz.a` | **sin hacer**: el enlace está declarado en `hb.odin`, falta compilarlo (mismo `harfbuzz.cc`, clang `-O2 -fno-exceptions -fno-rtti`) y añadirlo al CI de plantillas |

## Windows
1. Descargar `harfbuzz-<versión>.tar.xz` de las releases (probado con 15.2.0) y extraer su carpeta `src` en `third_party/harfbuzz/src`.
2. `powershell tools\harfbuzz\build_windows.ps1` compila `src\harfbuzz.cc` (un solo archivo, MSVC `/MT`, sin ICU/GLib/FreeType)
   y deja `third_party\harfbuzz\windows\harfbuzz.lib`. Después `.\build.ps1` ya lo usa.
