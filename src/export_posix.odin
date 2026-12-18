package main

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "engine"

// Linux and macOS exports are written as .tar archives so the executable permission bits survive even when the
// export is made from Windows (a plain file copy there would lose them):
//   linux : <Name>/<name> (+ bundled libSDL2) + game.npk
//   macos : <Name>.app/Contents/{Info.plist, MacOS/<name>, Frameworks/libSDL2*.dylib, Resources/game.npk}
// Extract with `tar -xf <file>`.

Tar :: struct { buf: [dynamic]byte }

tar_octal :: proc(dst: []byte, v: u64) {
	// zero padded octal, NUL terminated
	s := fmt.tprintf("%0*o", len(dst) - 1, v)
	copy(dst, s)
	dst[len(dst) - 1] = 0
}

tar_add :: proc(t: ^Tar, path: string, data: []byte, mode: u64) -> bool {
	if len(path) > 99 { fmt.eprintfln("tar: path too long: %s", path); return false }
	h: [512]byte
	copy(h[0:100], path)
	tar_octal(h[100:108], mode)
	tar_octal(h[108:116], 0)
	tar_octal(h[116:124], 0)
	tar_octal(h[124:136], u64(len(data)))
	tar_octal(h[136:148], 1767225600) // fixed mtime keeps exports reproducible
	for i in 148 ..< 156 { h[i] = ' ' }
	h[156] = '0'
	copy(h[257:263], "ustar\x00")
	copy(h[263:265], "00")
	sum: u64
	for b in h { sum += u64(b) }
	copy(h[148:155], fmt.tprintf("%06o", sum))
	h[154] = 0
	h[155] = ' '
	append(&t.buf, ..h[:])
	append(&t.buf, ..data)
	if pad := (512 - len(data) % 512) % 512; pad > 0 { for _ in 0 ..< pad { append(&t.buf, 0) } }
	return true
}

tar_finish :: proc(t: ^Tar) -> []byte {
	for _ in 0 ..< 1024 { append(&t.buf, 0) }
	return t.buf[:]
}

// Every file of the template folder except the runtime binary itself (bundled shared libraries).
template_extras :: proc(template_dir, binary: string) -> [][2]string {
	out := make([dynamic][2]string, context.temp_allocator)
	infos, err := os.read_all_directory_by_path(template_dir, context.temp_allocator)
	if err != nil { return out[:] }
	for info in infos {
		if info.type == .Directory || info.name == binary || strings.has_prefix(info.name, ".") { continue }
		full, _ := filepath.join({template_dir, info.name}, context.temp_allocator)
		append(&out, [2]string{info.name, full})
	}
	return out[:]
}

export_linux :: proc(project: engine.Project, runtime_bytes, pack: []byte, template_dir, binary, out_dir: string) -> bool {
	name := strings.trim_space(project.name)
	exe := sanitize_package(name)
	t: Tar
	root := name
	tar_add(&t, fmt.tprintf("%s/%s", root, exe), runtime_bytes, 0o755) or_return
	for extra in template_extras(template_dir, binary) {
		if data, ok := engine.read_file(extra[1]); ok { tar_add(&t, fmt.tprintf("%s/%s", root, extra[0]), data, 0o755) or_return }
	}
	tar_add(&t, fmt.tprintf("%s/game.npk", root), pack, 0o644) or_return
	run_sh := fmt.tprintf("#!/bin/sh\ncd \"$(dirname \"$0\")\"\nLD_LIBRARY_PATH=\"$PWD:$LD_LIBRARY_PATH\" exec ./%s \"$@\"\n", exe)
	tar_add(&t, fmt.tprintf("%s/run.sh", root), transmute([]byte)run_sh, 0o755) or_return
	out := fmt.tprintf("%s/%s.linux.tar", out_dir, name)
	if !engine.write_file(out, tar_finish(&t)) { fmt.eprintln("cannot write", out); return false }
	fmt.printfln("Exported '%s' for linux -> %s   (extract with `tar -xf`, run ./run.sh; needs OpenGL/ALSA-capable desktop)", name, out)
	return true
}

export_macos :: proc(project: engine.Project, runtime_bytes, pack: []byte, template_dir, binary, out_dir: string) -> bool {
	name := strings.trim_space(project.name)
	exe := sanitize_package(name)
	pkg := project.package_name != "" ? project.package_name : fmt.tprintf("dev.nuvia.%s", exe)
	app := fmt.tprintf("%s.app", name)
	plist := fmt.tprintf(`<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>%s</string>
<key>CFBundleDisplayName</key><string>%s</string>
<key>CFBundleIdentifier</key><string>%s</string>
<key>CFBundleExecutable</key><string>%s</string>
<key>CFBundleVersion</key><string>%d</string>
<key>CFBundleShortVersionString</key><string>%s</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>11.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
`, xml_escape(name), xml_escape(name), pkg, exe, project.version_code, xml_escape(project.version))
	t: Tar
	tar_add(&t, fmt.tprintf("%s/Contents/Info.plist", app), transmute([]byte)plist, 0o644) or_return
	tar_add(&t, fmt.tprintf("%s/Contents/MacOS/%s", app, exe), runtime_bytes, 0o755) or_return
	for extra in template_extras(template_dir, binary) {
		if data, ok := engine.read_file(extra[1]); ok { tar_add(&t, fmt.tprintf("%s/Contents/Frameworks/%s", app, extra[0]), data, 0o755) or_return }
	}
	tar_add(&t, fmt.tprintf("%s/Contents/Resources/game.npk", app), pack, 0o644) or_return
	out := fmt.tprintf("%s/%s.macos.tar", out_dir, name)
	if !engine.write_file(out, tar_finish(&t)) { fmt.eprintln("cannot write", out); return false }
	fmt.printfln("Exported '%s' for macOS (arm64) -> %s   (extract with `tar -xf`; unsigned: right-click > Open the first time)", name, out)
	return true
}
