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
	out:       bool,   // `export_skip` leaves it out of the game
}

// Builds an .npk pack with those files of a project (the same ones give the same pack).
// Layout: "NPK1" u32 count | entries{u16 pathlen, path, u64 offset, u64 size}... | data
// `konsole`: when not empty, the packed project.nuvia gets `konsole = <konsole>` (off | on | debug): the ONLY thing the runtime reads.
pack_files :: proc(all: []Project_File, konsole := "") -> (pack: []byte, ok: bool) {
	files := make([dynamic]Project_File, context.temp_allocator)
	for f in all { if !f.out { append(&files, f) } }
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

// Every file of a project, in alphabetical order, except what starts with a dot, the `export` folder and `skip`, another folder of
// it. `rules`: its `export_skip`. A folder that cannot be read is an error: a game without some of its files is worse than none.
// (It lives in the temp allocator.)
project_files :: proc(dir: string, skip := "", rules: []string = nil) -> (files: []Project_File, ok: bool) {
	list := make([dynamic]Project_File, context.temp_allocator)
	files_below(dir, "", skip, &list, 0) or_return
	for &f in list { f.out = left_out(rules, f.rel) != "" }
	slice.sort_by(list[:], proc(a, b: Project_File) -> bool { return a.rel < b.rel })
	return list[:], true
}

// Which of the rules of `export_skip` leaves that file or folder out of the game. "" = none.
// "*.psd" or "drafts" is all that is called like that, wherever it is; with a "/" in it, like "art/drafts" or "art/*.psd", it is looked
// for from the folder of the project. A folder goes with all it has inside. `*` is any piece of a name; capitals do not matter.
left_out :: proc(rules: []string, path: string) -> string {
	if path == "project.nuvia" { return "" } // without it there is no game
	low := strings.to_lower(path, context.temp_allocator)
	for rule in rules { if rule_takes(rule, low) { return rule } }
	for rule in KEYS { if rule_takes(rule, low) { return rule } }
	return ""
}

// The keys that sign the games never go in one, whatever is said: who has them can publish in the name of who made it.
@(private = "file")
KEYS :: [?]string{"*.keystore", "*.jks"}

@(private = "file")
rule_takes :: proc(rule, low: string) -> bool {
	want := strings.to_lower(normalize_path(rule), context.temp_allocator)
	if want == "" { return false }
	for end in 1 ..= len(low) { // each of the folders it is in, and itself
		if (end == len(low) || low[end] == '/') && path_like(want, low[:end]) { return true }
	}
	return false
}

@(private = "file")
path_like :: proc(rule, path: string) -> bool {
	if strings.index_byte(rule, '/') < 0 { return name_like(rule, path[strings.last_index_byte(path, '/') + 1:]) }
	r, p := strings.trim_left(rule, "/"), path
	for {
		i, j := strings.index_byte(r, '/'), strings.index_byte(p, '/')
		if (i < 0) != (j < 0) || !name_like(i < 0 ? r : r[:i], j < 0 ? p : p[:j]) { return false }
		if i < 0 { return true }
		r, p = r[i + 1:], p[j + 1:]
	}
}

@(private = "file")
name_like :: proc(rule, name: string) -> bool {
	r, n := 0, 0
	star, from := -1, 0 // the last `*`, and what comes after the piece it has taken
	for n < len(name) {
		switch {
		case r < len(rule) && rule[r] == '*':     star, from = r, n; r += 1
		case r < len(rule) && rule[r] == name[n]: r += 1; n += 1
		case star >= 0:                           from += 1; r, n = star + 1, from
		case: return false
		}
	}
	return strings.trim_left(rule[r:], "*") == ""
}

@(private = "file")
files_below :: proc(dir, rel, skip: string, files: ^[dynamic]Project_File, depth: int) -> bool {
	if depth > 32 { fmt.eprintfln("too many folders one inside another: %s", dir); return false }
	infos, err := os.read_all_directory_by_path(dir, context.temp_allocator)
	if err != nil { fmt.eprintfln("cannot read the folder %s (%v)", dir, err); return false }
	for info in infos {
		if pack_skips(info.name, depth) { continue }
		full, _ := filepath.join({dir, info.name}, context.temp_allocator)
		path := rel == "" ? strings.clone(info.name, context.temp_allocator) : strings.join({rel, info.name}, "/", context.temp_allocator)
		if skip != "" && strings.equal_fold(path, skip) { continue }
		what := info
		if info.type == .Symlink {
			target, serr := os.stat(full, context.temp_allocator)
			if serr != nil { fmt.eprintfln("cannot read %s (%v)", full, serr); return false }
			what = target
		}
		if what.type == .Directory { files_below(full, path, skip, files, depth + 1) or_return } else { append(files, Project_File{rel = path, full = full, size = int(what.size)}) }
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
