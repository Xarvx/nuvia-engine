package editor

import "core:fmt"
import "core:hash"
import "core:os"
import "core:path/filepath"
import "core:strconv"
import "core:strings"
import SDL "vendor:sdl2"
import "../engine"

// So that nothing is lost, and nobody has to look for where they were. In the folder .nuvia of the project, that is only of this
// computer:
//   unsaved-<process>.txt   what is not saved in that editor, whole, a few seconds after it is written. It goes away when there is
//                           nothing to save, or when the editor closes: if it is still there later, it was closed by accident.
//   left.txt                what was open.

keep_look :: proc() { // every frame
	@(static) next, clean: u64
	now := sdl_ticks()
	if now < next { return }
	next = now + 3000
	list := unsaved()
	keep(list)
	left_write()
	if len(list) == 0 { clean = now }
	if prefs.autosave == 2 && now - clean > 60_000 && writing == 0 && ed.drag == .None && mouse_state(nil, nil) & u32(SDL.BUTTON_LMASK) == 0 {
		save_by_itself()
		clean = now
	}
}

// The editor closes: what there is to save has been asked about.
keep_end :: proc() {
	keep(nil)
	left_write()
}

// Nobody has asked for it: only what has something to save, and not in the middle of a question.
save_by_itself :: proc() {
	if dialog_is_open() { return }
	commit_if_idle_now()
	if len(unsaved()) > 0 { save_all() }
}

// ---------------- what is not saved ----------------

Unsaved :: struct { path, text: string }

unsaved :: proc() -> []Unsaved {
	out := make([dynamic]Unsaved, context.temp_allocator)
	if ed.dirty && ed.scene_path != "" { append(&out, Unsaved{ed.scene_path, ed.history.now}) }
	if texts_dirty() { append(&out, Unsaved{tr.path, tr.history.now}) }
	for d in ed.docs { if doc_dirty(d) { append(&out, Unsaved{d.path, doc_text(d)}) } }
	return out[:]
}

// Each one is a line with its path and its size, and its text.
unsaved_write :: proc(list: []Unsaved) -> string {
	sb := strings.builder_make(context.temp_allocator)
	for u in list { fmt.sbprintf(&sb, "%s %d\n%s\n", u.path, len(u.text), u.text) }
	return strings.to_string(sb)
}

unsaved_read :: proc(text: string) -> []Unsaved {
	out := make([dynamic]Unsaved, context.temp_allocator)
	rest := text
	for {
		end := strings.index_byte(rest, '\n')
		space := end < 0 ? -1 : strings.last_index_byte(rest[:end], ' ')
		if space <= 0 { break }
		size, ok := strconv.parse_int(rest[space + 1:end], 10)
		if !ok || size < 0 || size > len(rest) - end - 1 { break } // it is cut here
		from := end + 1
		if in_the_project(rest[:space]) { append(&out, Unsaved{rest[:space], rest[from:from + size]}) }
		rest = rest[min(from + size + 1, len(rest)):]
	}
	return out[:]
}

// That file may have come with the project, from anybody: nothing in it can write anywhere else.
@(private = "file")
in_the_project :: proc(path: string) -> bool {
	return path != "" && engine.normalize_path(path) == path && path[0] != '/' && !strings.has_prefix(path, "..") && !strings.contains_any(path, ":\r")
}

@(private = "file")
kept: u64 // the mark of what this editor has in its file; 0 = it has none

keep :: proc(list: []Unsaved) {
	text := unsaved_write(list)
	mark := text == "" ? 0 : hash.fnv64a(transmute([]byte)text)
	if mark == kept { return }
	name := fmt.tprintf("unsaved-%d.txt", os.get_pid())
	if text == "" { engine.remove_file(own_file(name)); kept = 0 } else if own_write(name, text) { kept = mark }
}

// Of those that other editors have left, the last one with something that the project does not have. The rest are thrown away.
unsaved_found :: proc() -> (name: string, list: []Unsaved) {
	files, err := os.read_all_directory_by_path(own_file(""), context.temp_allocator)
	if err != nil { return }
	best: i64
	for f in files {
		if !strings.has_prefix(f.name, "unsaved-") || !strings.has_suffix(f.name, ".txt") { continue }
		pid, ok := strconv.parse_int(f.name[len("unsaved-"):len(f.name) - len(".txt")], 10)
		if !ok || editor_running(pid) { continue }
		data, _ := engine.read_file(own_file(f.name), context.temp_allocator)
		found := make([dynamic]Unsaved, context.temp_allocator)
		for u in unsaved_read(string(data)) {
			now, there := engine.read_file(project_path(u.path), context.temp_allocator)
			if !there || !same_text(string(now), u.text) { append(&found, u) }
		}
		if len(found) == 0 { engine.remove_file(own_file(f.name)); continue }
		if t := engine.file_mtime(own_file(f.name)); t >= best { best, name, list = t, strings.clone(f.name, context.temp_allocator), found[:] }
	}
	return
}

// Is that one still open? The number of one that is gone may be now that of any other program, or of this one.
@(private = "file")
editor_running :: proc(pid: int) -> bool {
	if pid == os.get_pid() { return false }
	info, _ := os.process_info_by_pid(pid, {.Executable_Path}, context.temp_allocator) // of one that is not there it gives nothing, and no error
	return .Executable_Path in info.fields && strings.equal_fold(filepath.base(info.executable_path), filepath.base(ed.exe_path))
}

// The project has just been opened, or one has been answered.
unsaved_ask :: proc() {
	name, list := unsaved_found()
	if name == "" { return }
	paths := make([]string, len(list), context.temp_allocator)
	for u, i in list { paths[i] = u.path }
	ask(.Not_Saved, fmt.tprintf(T("The editor was closed without saving %s. What was written there is still kept."), strings.join(paths, ", ", context.temp_allocator)), name)
}

// It is here again, still without saving, and it can be undone.
unsaved_bring :: proc(name: string) {
	data, _ := engine.read_file(own_file(name), context.temp_allocator)
	all := true
	for u in unsaved_read(string(data)) {
		sort := file_sort(u.path)
		if !file_there(u.path) { all &= engine.write_file_whole(project_path(u.path), transmute([]byte)u.text) } // it was removed
		#partial switch sort {
		case .Scene:
			if u.path != ed.scene_path && !open_scene(u.path) { all = false; continue }
			history_step(&ed.history, u.text)
			all &= restore_scene(ed.history.now)
		case .Texts:
			if !texts_open(u.path) { all = false; continue }
			texts_put(u.text)
			if history_step(&tr.history, u.text) { texts_show() }
		case:
			d := find_doc(u.path)
			if d == nil { if d = doc_open(u.path); d == nil { all = false; continue }; append(&ed.docs, d) }
			saved := d.saved
			doc_set_again(d, u.text)
			d.saved = saved
			ed.doc = d
		}
	}
	keep(unsaved())
	if all { engine.remove_file(own_file(name)) } // if not, it is asked again another day
	if all { set_status("It is here again. It is not saved yet") }
}

// ---------------- how the project was left ----------------

left_text :: proc() -> string {
	sb := strings.builder_make(context.temp_allocator)
	for s in ed.scene_tabs { fmt.sbprintf(&sb, "scenes = %s\n", s) }
	fmt.sbprintf(&sb, "scene = %s\n", ed.scene_path)
	for d in ed.docs { fmt.sbprintf(&sb, "script = %s:%d\n", d.path, d.cy + 1) }
	if ed.doc != nil { fmt.sbprintf(&sb, "front = %s\n", ed.doc.path) }
	if tr.table != nil { fmt.sbprintf(&sb, "texts = %s\n", tr.path) }
	fmt.sbprintf(&sb, "view = %s\n", ed.tab == .Script ? "script" : ed.tab == .Text ? "texts" : ed.view3d ? "3d" : "2d")
	return strings.to_string(sb)
}

@(private = "file")
left_write :: proc() {
	@(static) last: u64
	text := left_text()
	if mark := hash.fnv64a(transmute([]byte)text); mark != last && own_write("left.txt", text) { last = mark }
}

// Opens what was open. What is not there any more is left out. false = there is no scene to open.
left_open :: proc() -> bool {
	data, ok := engine.read_file(own_file("left.txt"), context.temp_allocator)
	if !ok { return false }
	scene, front, view: string
	text := string(data)
	for line in strings.split_lines_iterator(&text) {
		eq := strings.index(line, " = ")
		if eq < 0 { continue }
		value := line[eq + 3:]
		switch line[:eq] {
		case "scenes": if file_there(value) { scene_remember(value) }
		case "scene":  if file_there(value) { scene = value }
		case "front":  front = value
		case "view":   view = value
		case "texts":  if file_there(value) { texts_open(value) }
		case "script":
			colon := strings.last_index_byte(value, ':')
			if colon < 0 || !file_there(value[:colon]) || find_doc(value[:colon]) != nil { continue }
			d := doc_open(value[:colon])
			if d == nil { continue }
			append(&ed.docs, d)
			cursor_to(d, {max(strconv.parse_int(value[colon + 1:], 10) or_else 1, 1) - 1, 0})
			if ed.doc == nil { ed.doc = d }
		}
	}
	if d := find_doc(front); d != nil { ed.doc = d }
	opened := scene != "" && open_scene(scene)
	switch view {
	case "2d", "3d": if opened { ed.view3d = view == "3d" }
	case "script":   if ed.doc != nil { ed.tab, ed.code_focus = .Script, true }
	case "texts":    ed.tab = .Text
	}
	return opened
}
