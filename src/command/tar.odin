package command

import "core:fmt"
import "core:os"
import "core:strings"
import "../engine"

// The games of Linux and macOS go in a .tar: it keeps which files can be run, also when it is made on Windows.

@(private)
Tar :: struct { file: engine.File_Out, problem: string }

@(private)
tar_open :: proc(path: string) -> Tar { return {file = engine.file_out_open(path)} }

@(private)
tar_add :: proc(t: ^Tar, path: string, data: []byte, can_run := false) {
	head: [512]byte
	octal :: proc(to: []byte, n: int) { copy(to, fmt.tprintf("%0*o", len(to) - 1, n)) } // it ends in a zero
	name, before := path, ""
	if len(name) > 100 { // the beginning of a long path goes apart
		cut := strings.last_index_byte(path[:min(len(path), 156)], '/')
		if cut < 0 || len(path) - cut - 1 > 100 { t.problem = fmt.tprintf("the path is too long: %s", path); return }
		name, before = path[cut + 1:], path[:cut]
	}
	if len(data) >= 1 << 33 { t.problem = fmt.tprintf("%s takes more than 8 GB", path); return }
	copy(head[0:100], name)
	octal(head[100:108], can_run ? 0o755 : 0o644)
	octal(head[108:116], 0) // of nobody
	octal(head[116:124], 0)
	octal(head[124:136], len(data))
	octal(head[136:148], 1767225600) // 1 January 2026: the same game gives the same file
	copy(head[148:156], "        ")
	head[156] = '0'
	copy(head[257:], "ustar\x0000")
	copy(head[345:500], before)
	sum := 0
	for b in head { sum += int(b) }
	octal(head[148:155], sum)
	engine.file_out_write(&t.file, head[:])
	engine.file_out_write(&t.file, data)
	empty: [512]byte
	engine.file_out_write(&t.file, empty[:(512 - len(data) % 512) % 512])
}

@(private)
tar_close :: proc(t: ^Tar) -> bool {
	end: [1024]byte
	engine.file_out_write(&t.file, end[:])
	if t.problem != "" { t.file.failed = true }
	return engine.file_out_close(&t.file)
}

// The libraries that come with the runtime.
@(private = "file")
tar_libraries :: proc(t: ^Tar, x: ^Export, folder: string) {
	infos, err := os.read_all_directory_by_path(x.template, context.temp_allocator)
	if err != nil { t.problem = fmt.tprintf("the folder %s cannot be read", x.template); return }
	for f in infos {
		if f.type == .Directory || f.name == x.target.program || strings.has_prefix(f.name, ".") { continue }
		data, ok := engine.read_file(fmt.tprintf("%s/%s", x.template, f.name))
		if !ok { t.problem = fmt.tprintf("%s/%s cannot be read", x.template, f.name); return }
		tar_add(t, fmt.tprintf("%s/%s", folder, f.name), data, true)
		delete(data)
	}
}

@(private = "file")
tar_done :: proc(t: ^Tar, x: ^Export, path, more: string) -> bool {
	problem := t.problem
	if tar_close(t) { return done(x, path, more) }
	fmt.eprintfln("%s cannot be written%s", path, problem != "" ? fmt.tprintf(": %s", problem) : "")
	return false
}

// <Name>/{<id>, libSDL2..., game.npk, run.sh}
@(private)
make_linux :: proc(x: ^Export) -> bool {
	path := fmt.tprintf("%s/%s.linux.tar", x.out, x.name)
	t := tar_open(path)
	tar_add(&t, fmt.tprintf("%s/%s", x.name, x.id), x.runtime, true)
	tar_libraries(&t, x, x.name)
	tar_add(&t, fmt.tprintf("%s/game.npk", x.name), x.pack)
	start := fmt.tprintf("#!/bin/sh\ncd \"$(dirname \"$0\")\"\nLD_LIBRARY_PATH=\"$PWD:$LD_LIBRARY_PATH\" exec ./%s \"$@\"\n", x.id)
	tar_add(&t, fmt.tprintf("%s/run.sh", x.name), transmute([]byte)start, true)
	return tar_done(&t, x, path, "\n  tar -xf takes it out, and run.sh plays it")
}

// <Name>.app/Contents/{Info.plist, MacOS/<id>, Frameworks/libSDL2..., Resources/{game.npk, icon.icns}}
@(private)
make_app :: proc(x: ^Export) -> bool {
	name, version := engine.xml_escape(x.project.name), engine.xml_escape(x.project.version)
	info := strings.builder_make(context.temp_allocator)
	strings.write_string(&info, `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
`)
	for row in ([][2]string{
		{"CFBundleName", name}, {"CFBundleDisplayName", name}, {"CFBundleIdentifier", engine.xml_escape(package_of(x))}, {"CFBundleExecutable", x.id},
		{"CFBundleVersion", fmt.tprint(x.project.version_code)}, {"CFBundleShortVersionString", version}, {"CFBundlePackageType", "APPL"},
		{"CFBundleIconFile", x.icon.pixels != nil ? "icon" : ""}, {"LSMinimumSystemVersion", "11.0"},
	}) { if row[1] != "" { fmt.sbprintfln(&info, "<key>%s</key><string>%s</string>", row[0], row[1]) } }
	strings.write_string(&info, "<key>NSHighResolutionCapable</key><true/>\n</dict></plist>\n")

	path := fmt.tprintf("%s/%s.macos.tar", x.out, x.name)
	inside := fmt.tprintf("%s.app/Contents", x.name)
	t := tar_open(path)
	tar_add(&t, fmt.tprintf("%s/Info.plist", inside), info.buf[:])
	tar_add(&t, fmt.tprintf("%s/MacOS/%s", inside, x.id), x.runtime, true)
	tar_libraries(&t, x, fmt.tprintf("%s/Frameworks", inside))
	if x.icon.pixels != nil { tar_add(&t, fmt.tprintf("%s/Resources/icon.icns", inside), icns_of(x.icon)) }
	tar_add(&t, fmt.tprintf("%s/Resources/game.npk", inside), x.pack)
	return tar_done(&t, x, path, "\n  tar -xf takes it out. It is not signed: the first time, right click > Open")
}

// The icon as macOS wants it: a PNG for each size.
@(private)
icns_of :: proc(p: engine.Picture) -> []byte {
	big :: proc(out: ^[dynamic]byte, n: int) { append(out, byte(n >> 24), byte(n >> 16), byte(n >> 8), byte(n)) }
	list := make([dynamic]byte, context.temp_allocator)
	for kind, i in ([]string{"ic07", "ic08", "ic09"}) {
		size := 128 << uint(i)
		png := engine.png_of(engine.picture_square(p, size), size, size)
		append(&list, kind)
		big(&list, len(png) + 8)
		append(&list, ..png)
	}
	out := make([dynamic]byte, context.temp_allocator)
	append(&out, "icns")
	big(&out, len(list) + 8)
	append(&out, ..list[:])
	return out[:]
}
