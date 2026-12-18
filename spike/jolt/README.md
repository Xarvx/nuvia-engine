# Spike: Jolt Physics from Odin (via JoltC)

Proves that [Jolt](https://github.com/jrouwe/JoltPhysics) (MIT) can be driven from Odin through the
[JoltC](https://github.com/amerkoleci/joltc) C wrapper (MIT) with hand-written bindings (`main.odin`, ~40 procs).

Result (2026-12-18):
- Windows x64 (MSVC, JoltC `add2fad`): `joltc.dll` 0.5 MB + `Jolt.dll` 3.2 MB. `main.odin` drops a sphere on a floor:
  falls, bounces (restitution 0.5), sleeps at y=0.5 -> PASS. JoltC's own 186 tests pass.
- Android arm64 (NDK 30, API 29, static libs, no object stream/debug renderer/profiler): compiles and links with
  `odin build -target:linux_arm64 -subtarget:android -build-mode:shared` (+ `c++_static c++abi unwind`).
  Stripped `.so` = 1.3 MB with Jolt inside. **Not run on a device yet.**
- Linux x64 / macOS: not built yet (same CMake; planned for the CI of nuvia-export-templates).

## Rebuild

```
git clone --recurse-submodules --depth 1 https://github.com/amerkoleci/joltc
# Windows (from a VS developer prompt, Ninja available)
cmake -S joltc -B build-win -G Ninja -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=ON
# Android
cmake -S joltc -B build-android -G Ninja -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_TOOLCHAIN_FILE=$NDK/build/cmake/android.toolchain.cmake -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-29 \
  -DJPH_BUILD_SHARED=OFF -DJPH_SAMPLES=OFF -DJPH_TESTS=OFF -DJPH_USE_DX12=OFF -DJPH_USE_VK=OFF -DJPH_USE_MTL=OFF \
  -DDEBUG_RENDERER_IN_DEBUG_AND_RELEASE=OFF -DDEBUG_RENDERER_IN_DISTRIBUTION=OFF -DPROFILER_IN_DEBUG_AND_RELEASE=OFF \
  -DENABLE_OBJECT_STREAM=OFF -DJPH_INSTALL=OFF
```

Copy `joltc.lib`/`joltc.dll`/`Jolt.dll` next to `main.odin` (`lib/joltc.lib`) and the Android `libjoltc.a libJolt.a`
into `lib/android/`, then `odin run . -out:jolt_spike.exe`. Binaries are git-ignored.
