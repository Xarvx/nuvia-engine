# Jolt Physics para Nuvia (Physics3D)

Nuvia usa [Jolt Physics](https://github.com/jrouwe/JoltPhysics) (MIT) a través del envoltorio C [JoltC](https://github.com/amerkoleci/joltc) (MIT).
Las librerías precompiladas **no se versionan** (decenas de MB); van en `third_party/jolt/<plataforma>/` y los scripts de
compilación (`build.ps1`, `tools/android/build_template.ps1`) pasan `-define:NUVIA_JOLT=true` solo si las encuentran.
Sin ellas el motor compila igual y `Physics3D.available` es `false`.

| Plataforma | Archivos en `third_party/jolt/...` | Estado |
|---|---|---|
| `windows/` | `joltc.lib`, `Jolt.lib` | compilado y verificado |
| `android/` | `libjoltc.a`, `libJolt.a` (arm64, NDK 30, API 29) | compila y enlaza; **sin ejecutar en dispositivo** |
| `linux/` (x86-64), `macos/` (arm64) | `libjoltc.a`, `libJolt.a` | `build_posix.sh`; los compila el CI de plantillas (pendiente de ver el resultado de la primera ejecución) |

## Windows
`build_windows.bat` (editar las rutas del principio) clona/usa JoltC, configura con CMake+Ninja y MSVC **estático, sin LTO**
(con LTO los símbolos quedan ocultos al linker de Odin) y **sin AVX** (el binario corre en cualquier x86-64 con SSE4.2).
Copia `lib/joltc.lib` y `lib/Jolt.lib` a `third_party/jolt/windows/`.
Parche necesario en JoltC: en su `CMakeLists.txt`, `if (MSVC)` junto a `TARGET_PDB_FILE` -> `if (MSVC AND JPH_BUILD_SHARED)`.

## Linux y macOS
`sh tools/jolt/build_posix.sh [carpeta-de-trabajo]` (necesita git, cmake, clang): clona JoltC en la revisión fijada, compila estático, PIC,
sin LTO ni AVX y copia las librerías a `third_party/jolt/linux|macos/`. El workflow de `nuvia-export-templates` lo ejecuta antes de
compilar el runtime con `-define:NUVIA_JOLT=true`. En Windows el CI usa `build_windows_ci.ps1` (la misma receta con MSVC).

## Android
CMake con la toolchain del NDK (`android.toolchain.cmake`, `-DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-29`,
`-DJPH_BUILD_SHARED=OFF`); el enlace añade `c++_static`, `c++abi` y `unwind` (ver `src/engine/jolt.odin`).
