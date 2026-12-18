# Jolt Physics para Nuvia (Physics3D)

Nuvia usa [Jolt Physics](https://github.com/jrouwe/JoltPhysics) (MIT) a través del envoltorio C [JoltC](https://github.com/amerkoleci/joltc) (MIT).
Las librerías precompiladas **no se versionan** (decenas de MB); van en `third_party/jolt/<plataforma>/` y los scripts de
compilación (`build.ps1`, `tools/android/build_template.ps1`) pasan `-define:NUVIA_JOLT=true` solo si las encuentran.
Sin ellas el motor compila igual y `Physics3D.available` es `false`.

| Plataforma | Archivos en `third_party/jolt/...` | Estado |
|---|---|---|
| `windows/` | `joltc.lib`, `Jolt.lib` | compilado y verificado |
| `android/` | `libjoltc.a`, `libJolt.a` (arm64, NDK 30, API 29) | compila y enlaza; **sin ejecutar en dispositivo** |
| `linux/`, `macos/` | `libjoltc.a`, `libJolt.a` | sin compilar todavía (CI) |

## Windows
`build_windows.bat` (editar las rutas del principio) clona/usa JoltC, configura con CMake+Ninja y MSVC **estático, sin LTO**
(con LTO los símbolos quedan ocultos al linker de Odin) y **sin AVX** (el binario corre en cualquier x86-64 con SSE4.2).
Copia `lib/joltc.lib` y `lib/Jolt.lib` a `third_party/jolt/windows/`.
Parche necesario en JoltC: en su `CMakeLists.txt`, `if (MSVC)` junto a `TARGET_PDB_FILE` -> `if (MSVC AND JPH_BUILD_SHARED)`.

## Android
CMake con la toolchain del NDK (`android.toolchain.cmake`, `-DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-29`,
`-DJPH_BUILD_SHARED=OFF`); el enlace añade `c++_static`, `c++abi` y `unwind` (ver `src/engine/jolt.odin`).
