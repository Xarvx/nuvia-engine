package engine

import "core:encoding/endian"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"

// project.nuvia text with its `konsole` line replaced by `konsole = <value>` (what the exporter packs; see konsole.odin).
project_text_with_konsole :: proc(text, value: string) -> string {
	sb := strings.builder_make()
	src := text
	for line in strings.split_lines_iterator(&src) {
		eq := strings.index_byte(line, '=')
		if eq >= 0 && strings.trim_space(line[:eq]) == "konsole" { continue }
		strings.write_string(&sb, line)
		strings.write_byte(&sb, '\n')
	}
	fmt.sbprintf(&sb, "konsole = %s\n", value)
	return strings.to_string(sb)
}

Project_File :: struct {
	rel, full: string, // inside the project, on disk
	size:      int,
}

// Builds an .npk pack with every file of a project, in alphabetical order (the same project gives the same pack), except
// what starts with a dot and the `export` folder.
// Layout: "NPK1" u32 count | entries{u16 pathlen, path, u64 offset, u64 size}... | data
// `konsole`: when not empty, the packed project.nuvia gets `konsole = <konsole>` (off | on | debug): the ONLY thing the runtime reads.
pack_directory :: proc(project_dir: string, konsole := "") -> (pack: []byte, ok: bool) {
	files := project_files(project_dir) or_return
	if len(files) == 0 { return nil, false }
	settings: []byte // project.nuvia, as the pack is going to have it
	defer delete(settings)

	total := 8
	for &f in files {
		if konsole != "" && f.rel == "project.nuvia" {
			text, read := read_file(f.full, context.temp_allocator)
			if !read { fmt.eprintfln("cannot read %s", f.full); return nil, false }
			settings = transmute([]byte)project_text_with_konsole(string(text), konsole)
			f.size = len(settings)
		}
		if len(f.rel) > int(max(u16)) { fmt.eprintfln("the path is too long: %s", f.rel); return nil, false }
		total += 2 + len(f.rel) + 16 + f.size
	}

	pack = make([]byte, total)
	defer if !ok { delete(pack); pack = nil }
	copy(pack, NPK_MAGIC)
	endian.put_u32(pack[4:], .Little, u32(len(files)))
	pos := 8
	at := total
	for f in files { at -= f.size }
	for f in files {
		endian.put_u16(pack[pos:], .Little, u16(len(f.rel)))
		copy(pack[pos + 2:], f.rel)
		pos += 2 + len(f.rel)
		endian.put_u64(pack[pos:], .Little, u64(at))
		endian.put_u64(pack[pos + 8:], .Little, u64(f.size))
		pos += 16
		if settings != nil && f.rel == "project.nuvia" { copy(pack[at:], settings) } else if !read_into(f.full, pack[at:at + f.size]) {
			fmt.eprintfln("cannot read %s", f.full)
			return
		}
		at += f.size
	}
	return pack, true
}

// What there may be in the folder of a project and is not of the game: hidden files, and the folder of the exported ones.
pack_skips :: proc(name: string, depth: int) -> bool { return strings.has_prefix(name, ".") || (depth == 0 && name == "export") }

// Every file of a project, in alphabetical order. A folder that cannot be read is an error: a game without some of its files
// is worse than none. (It lives in the temp allocator.)
project_files :: proc(dir: string) -> (files: []Project_File, ok: bool) {
	list := make([dynamic]Project_File, context.temp_allocator)
	files_below(dir, "", &list, 0) or_return
	slice.sort_by(list[:], proc(a, b: Project_File) -> bool { return a.rel < b.rel })
	return list[:], true
}

@(private = "file")
files_below :: proc(dir, rel: string, files: ^[dynamic]Project_File, depth: int) -> bool {
	if depth > 32 { fmt.eprintfln("too many folders one inside another: %s", dir); return false }
	infos, err := os.read_all_directory_by_path(dir, context.temp_allocator)
	if err != nil { fmt.eprintfln("cannot read the folder %s (%v)", dir, err); return false }
	for info in infos {
		if pack_skips(info.name, depth) { continue }
		full, _ := filepath.join({dir, info.name}, context.temp_allocator)
		path := rel == "" ? strings.clone(info.name, context.temp_allocator) : strings.join({rel, info.name}, "/", context.temp_allocator)
		what := info
		if info.type == .Symlink {
			target, serr := os.stat(full, context.temp_allocator)
			if serr != nil { fmt.eprintfln("cannot read %s (%v)", full, serr); return false }
			what = target
		}
		if what.type == .Directory { files_below(full, path, files, depth + 1) or_return } else { append(files, Project_File{path, full, int(what.size)}) }
	}
	return true
}

@(private = "file")
read_into :: proc(path: string, buf: []byte) -> bool {
	f, err := os.open(path)
	if err != nil { return false }
	defer os.close(f)
	if size, serr := os.file_size(f); serr != nil || int(size) != len(buf) { return false } // it changed meanwhile
	if len(buf) == 0 { return true }
	n, rerr := os.read_full(f, buf)
	return n == len(buf) && rerr == nil
}

// Writes `exe` + pack + footer (u64 pack offset + "NPKF") so the exe is self-contained.
write_exe_with_pack :: proc(exe_bytes: []byte, pack: []byte, out_path: string) -> bool {
	footer: [NPK_FOOTER_SIZE]byte
	endian.put_u64(footer[:], .Little, u64(len(exe_bytes)))
	copy(footer[8:], NPK_FOOTER_MAGIC)
	o := file_out_open(out_path)
	file_out_write(&o, exe_bytes)
	file_out_write(&o, pack)
	file_out_write(&o, footer[:])
	return file_out_close(&o)
}
