@echo off
call "C:\Program Files (x86)\Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvars64.bat" >nul
set PATH=%PATH%;X:\Rust\mingw64\bin
cd /d X:\nuvia-jolt\joltc
rmdir /s /q X:\nuvia-jolt\build-win-static 2>nul
cmake -S . -B X:\nuvia-jolt\build-win-static -G Ninja -DCMAKE_BUILD_TYPE=Release -DJPH_BUILD_SHARED=OFF -DINTERPROCEDURAL_OPTIMIZATION=OFF -DUSE_STATIC_MSVC_RUNTIME_LIBRARY=OFF -DUSE_AVX=OFF -DUSE_AVX2=OFF -DUSE_AVX512=OFF -DUSE_FMADD=OFF -DUSE_F16C=OFF -DUSE_LZCNT=OFF -DUSE_TZCNT=OFF -DCMAKE_C_COMPILER=cl -DCMAKE_CXX_COMPILER=cl || exit /b 1
cmake --build X:\nuvia-jolt\build-win-static --target joltc -j 8 || exit /b 1
