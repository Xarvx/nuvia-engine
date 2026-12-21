#!/bin/sh
# Builds HarfBuzz (MIT) as a static library for Linux (x86-64) or macOS (arm64): third_party/harfbuzz/<linux|macos>/libharfbuzz.a
# Single-file build (src/harfbuzz.cc), no ICU/GLib/FreeType. Downloads the release tarball when third_party/harfbuzz/src is missing
# (checked against a fixed SHA-256). Needs clang++ (or $CXX), ar, curl, tar. Used by the template CI.
# Usage: tools/harfbuzz/build_posix.sh [work-dir]
set -eu
HB_VERSION=15.2.0
HB_SHA256=e2ec49090744383cdbe7df808c1cedaafba06a97be8dc4211fe546ba585f12cb
here=$(cd "$(dirname "$0")/../.." && pwd)
work=${1:-"${TMPDIR:-/tmp}/nuvia-harfbuzz"}
case "$(uname -s)" in
	Linux)  plat=linux ;;
	Darwin) plat=macos ;;
	*) echo "unsupported OS" >&2; exit 1 ;;
esac
src="$here/third_party/harfbuzz/src"
if [ ! -f "$src/harfbuzz.cc" ]; then
	mkdir -p "$work"
	tarball="$work/harfbuzz-$HB_VERSION.tar.xz"
	curl -fsSL --retry 5 -o "$tarball" "https://github.com/harfbuzz/harfbuzz/releases/download/$HB_VERSION/harfbuzz-$HB_VERSION.tar.xz"
	if command -v sha256sum >/dev/null 2>&1; then got=$(sha256sum "$tarball" | cut -d' ' -f1); else got=$(shasum -a 256 "$tarball" | cut -d' ' -f1); fi
	[ "$got" = "$HB_SHA256" ] || { echo "harfbuzz tarball checksum mismatch: $got" >&2; exit 1; }
	tar -xJf "$tarball" -C "$work"
	mkdir -p "$here/third_party/harfbuzz"
	cp -R "$work/harfbuzz-$HB_VERSION/src" "$src"
	cp "$work/harfbuzz-$HB_VERSION/COPYING" "$here/third_party/harfbuzz/COPYING"
fi
out="$here/third_party/harfbuzz/$plat"
mkdir -p "$out"
cxx=${CXX:-clang++}
extra=""
[ "$plat" = macos ] && extra="-mmacosx-version-min=11.0"
"$cxx" -c -O2 -fPIC -fno-exceptions -fno-rtti -std=c++17 -DNDEBUG $extra -I"$src" "$src/harfbuzz.cc" -o "$out/harfbuzz.o"
rm -f "$out/libharfbuzz.a"
ar rcs "$out/libharfbuzz.a" "$out/harfbuzz.o"
rm -f "$out/harfbuzz.o"
ls -l "$out"
