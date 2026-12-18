#!/bin/sh
# Builds JoltC + Jolt Physics 5.7 as static libraries for Linux (x86-64) or macOS (arm64) and copies them to
# third_party/jolt/<linux|macos>/. Needs git, cmake, ninja (or make) and clang. Used by the template CI.
# Usage: tools/jolt/build_posix.sh [work-dir]
set -eu
JOLTC_COMMIT=add2fad          # JoltC revision the bindings in src/engine/jolt.odin were written against
here=$(cd "$(dirname "$0")/../.." && pwd)
work=${1:-"${TMPDIR:-/tmp}/nuvia-jolt"}
case "$(uname -s)" in
	Linux)  plat=linux ;;
	Darwin) plat=macos ;;
	*) echo "unsupported OS" >&2; exit 1 ;;
esac
mkdir -p "$work"
if [ ! -d "$work/joltc" ]; then
	for i in 1 2 3 4 5; do
		git clone https://github.com/amerkoleci/joltc "$work/joltc" && break
		rm -rf "$work/joltc"; sleep 10
	done
fi
git -C "$work/joltc" checkout -q "$JOLTC_COMMIT"

gen=""
command -v ninja >/dev/null 2>&1 && gen="-G Ninja"
# static, PIC, no LTO (Odin's linker cannot see symbols of LTO objects), no AVX so it runs on any x86-64 with SSE4.2
cmake -S "$work/joltc" -B "$work/build" $gen -DCMAKE_BUILD_TYPE=Release \
	-DCMAKE_C_COMPILER=clang -DCMAKE_CXX_COMPILER=clang++ \
	-DCMAKE_POSITION_INDEPENDENT_CODE=ON -DCMAKE_COMPILE_WARNING_AS_ERROR=OFF \
	-DJPH_BUILD_SHARED=OFF -DINTERPROCEDURAL_OPTIMIZATION=OFF \
	-DUSE_AVX=OFF -DUSE_AVX2=OFF -DUSE_AVX512=OFF -DUSE_FMADD=OFF -DUSE_F16C=OFF -DUSE_LZCNT=OFF -DUSE_TZCNT=OFF \
	-DCMAKE_OSX_DEPLOYMENT_TARGET=11.0
cmake --build "$work/build" --target joltc -j 4

out="$here/third_party/jolt/$plat"
mkdir -p "$out"
cp "$(find "$work/build" -name libjoltc.a | head -n 1)" "$out/libjoltc.a"
cp "$(find "$work/build" -name libJolt.a | head -n 1)" "$out/libJolt.a"
ls -l "$out"
