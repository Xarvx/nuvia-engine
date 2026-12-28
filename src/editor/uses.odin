package editor

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"
import "../engine"

// Who names the files of the project. The scenes, the scripts and the settings say their paths, and a model says the files it needs. It is
// for when a file goes to another place (files.odin), and for whoever wants to see it.

Use :: struct {
	file: string,
	line: int,    // from 1; 0 = the whole file: a model
	text: string, // what the line says
}

// Those that name a file, or what a folder has inside. A line that does it twice is only one. (In the temp allocator.)
path_used :: proc(rel: string, folder := false) -> []Use {
	out := make([dynamic]Use, context.temp_allocator)
	for f in ed.files {
		if f == rel || (folder && under(f, rel)) { continue }
		if names_files(f) {
			for n in model_needs(whole_path(project_path(f))) {
				if own, ok := own_path(n.file); ok && (own == rel || (folder && under(own, rel))) { append(&out, Use{file = f}); break }
			}
			continue
		}
		sort := file_sort(f)
		if sort != .Scene && sort != .Script && !strings.has_suffix(f, ".nuvia") { continue }
		text, ok := file_says(f)
		if !ok { continue }
		line, from := 1, 0
		for at in path_places(text, rel, folder, sort) {
			line += strings.count(text[from:at], "\n")
			from = at
			if len(out) > 0 && out[len(out) - 1].file == f && out[len(out) - 1].line == line { continue }
			start, end := strings.last_index_byte(text[:at], '\n') + 1, strings.index_byte(text[at:], '\n')
			append(&out, Use{f, line, strings.trim_space(end < 0 ? text[start:] : text[start:at + end])})
		}
	}
	return out[:]
}

// Shows them, to go to any of them.
uses_open :: proc(rel: string, folder := false) {
	uses := path_used(rel, folder)
	if base, _, ok := version_of(rel); ok && !folder { uses = slice.concatenate([][]Use{uses, path_used(base)}, context.temp_allocator) } // logo.es.png goes wherever it says logo.png
	if len(uses) == 0 { set_status("Nothing names %s. A script may still put its name together from pieces", rel); return }
	pick_uses("file_uses", fmt.tprintf(T("Who uses %s"), base_name(rel)), uses)
}

uses_go :: proc() {
	at, ok := pick_take("file_uses")
	if !ok { return }
	colon := strings.last_index_byte(at, ':')
	if colon < 0 { file_find(at); return }
	line, _ := strconv.parse_int(at[colon + 1:])
	open_line(at[:colon], line - 1)
}

// Where a text of the project names a file, or something of a folder: where its path begins. It is between quotes, in the line of a node
// that is another scene, or in the settings.
path_places :: proc(text, path: string, folder: bool, sort: File_Sort) -> []int {
	out := make([dynamic]int, context.temp_allocator)
	if path == "" || !strings.contains(text, path) { return nil }
	if sort != .Scene && sort != .Script { settings_places(&out, text, path, folder); return out[:] }
	for at := 0; at < len(text); {
		i := strings.index(text[at:], path)
		if i < 0 { break }
		i += at
		end := i + len(path)
		at = end
		before := i > 0 ? text[i - 1] : '\n'
		after := end < len(text) ? text[end] : '\n'
		opens, closes: bool
		switch {
		case before == '"' || before == '\'': opens, closes = true, after == before
		case sort == .Scene:                  opens, closes = before == '[', after == ']'
		}
		if opens && (folder ? after == '/' : closes) { append(&out, i) }
	}
	return out[:]
}

// The settings: `a = b, c`, sometimes with quotes around it all. A folder is only named by export_skip.
@(private = "file")
settings_places :: proc(out: ^[dynamic]int, text, path: string, folder: bool) {
	rest := text
	for line in strings.split_lines_after_iterator(&rest) {
		eq := strings.index_byte(line, '=')
		key := eq < 0 ? "" : strings.trim_space(line[:eq])
		if key == "" || key[0] == '#' || key[0] == ';' || key == "name" { continue }
		list := line[eq + 1:]
		for part in strings.split_iterator(&list, ",") {
			it := strings.trim(part, " \t\r\n\"/")
			if (it == path && (!folder || key == "export_skip")) || (folder && under(it, path)) { append(out, int(uintptr(raw_data(it)) - uintptr(raw_data(text)))) }
		}
	}
}

// A text of the project where a path has changed, and how many times it was there.
path_renamed :: proc(text, old, new: string, folder: bool, sort: File_Sort) -> (out: string, count: int) {
	places := path_places(text, old, folder, sort)
	return replaced(text, places, len(old), new), len(places)
}

// `new` instead of the `size` bytes that there are in each of those places, which go in order.
replaced :: proc(text: string, places: []int, size: int, new: string) -> string {
	if len(places) == 0 { return text }
	sb := strings.builder_make(context.temp_allocator)
	from := 0
	for at in places {
		strings.write_string(&sb, text[from:at])
		strings.write_string(&sb, new)
		from = at + size
	}
	strings.write_string(&sb, text[from:])
	return strings.to_string(sb)
}

// ---------------- what a model needs ----------------

Need :: struct { file, rel: string } // where it is, and where the model finds it from its own folder

names_files :: proc(path: string) -> bool {
	low := strings.to_lower(path, context.temp_allocator)
	return strings.has_suffix(low, ".gltf") || strings.has_suffix(low, ".obj") || strings.has_suffix(low, ".mtl")
}

// The other files that a model names, those that there are. `path` is a full one of the computer. (In the temp allocator.)
model_needs :: proc(path: string) -> []Need {
	out := make([dynamic]Need, context.temp_allocator)
	if !names_files(path) { return nil }
	data, ok := engine.read_file(path, context.temp_allocator)
	if !ok { return nil }
	dir := parent_dir(path)
	next: for name in engine.model_names(path, data) {
		file := engine.model_beside(dir, name, os.is_file)
		if file == "" { file = engine.normalize_path(name) } // where it was made they were in another folder: C:/art/wood.png
		if !os.is_file(file) || !os.is_absolute_path(file) { continue }
		need := Need{file, under(file, dir) ? file[len(dir) + 1:] : base_name(file)}
		for n in out { if n.rel == need.rel { continue next } }
		append(&out, need)
	}
	return out[:]
}
