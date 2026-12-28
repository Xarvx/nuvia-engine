package editor

import "core:fmt"
import "core:os"
import "core:strings"
import SDL "vendor:sdl2"
import "../engine"

// What is dropped on the window from the folders of the system. It is copied into the project: to the folder of the list it is dropped on,
// and anywhere else to the one that has the most files of its kind. Then it is a file of the project that is dropped there
// (filedrag.odin): a picture on the view makes a sprite. A folder comes with all it has inside, and a model with the files it names.

BRING_FILES :: 2000    // for more than this there are better programs
BRING_BYTES :: 1 << 30

@(private = "file")
Coming :: struct {
	from, to: string, // the file, and its path in the project
	with:     string, // the one of the model that needs it; its own when it comes by itself
	there:    enum { No, Same, Other }, // is there one already?
}

@(private = "file")
br: struct {
	heard: [dynamic]string, // SDL gives them one at a time
	files: [dynamic]Coming, // the ones that wait for an answer
	one:   string,          // when it was only one thing, its path in the project
	at:    [2]i32,          // where it was dropped
}

// One of the events of something that is dropped. When all of it has come: the paths, and where. (In the temp allocator.)
dropped :: proc(e: ^SDL.Event) -> (paths: []string, at: [2]i32, all: bool) {
	#partial switch e.type {
	case .DROPFILE: append(&br.heard, strings.clone(engine.normalize_path(string(e.drop.file)))); SDL.free(rawptr(e.drop.file))
	case .DROPTEXT: SDL.free(rawptr(e.drop.file))
	case .DROPCOMPLETE:
		list := make([dynamic]string, context.temp_allocator)
		for path in br.heard { append(&list, strings.clone(path, context.temp_allocator)); delete(path) }
		clear(&br.heard)
		if hand_drives() { mouse_state(&at.x, &at.y) } else { // SDL does not say where, but the pointer is still there
			x, y, left, top: i32
			SDL.GetGlobalMouseState(&x, &y)
			SDL.GetWindowPosition(engine.g.window, &left, &top)
			at = {i32(f32(x - left) / ed.ui.scale), i32(f32(y - top) / ed.ui.scale)}
		}
		return list[:], at, len(list) > 0
	}
	return
}

// The folder of a project, when that is what the path is.
project_at :: proc(path: string) -> (dir: string, ok: bool) {
	if base_name(path) == "project.nuvia" { return parent_dir(path), true }
	return path, os.exists(fmt.tprintf("%s/project.nuvia", path))
}

// Its path in the project, when it is one of its files.
own_path :: proc(path: string) -> (rel: string, ok: bool) {
	home := whole_path(ed.project_dir)
	if len(path) <= len(home) + 1 || path[len(home)] != '/' { return }
	return path[len(home) + 1:], ODIN_OS == .Windows ? strings.equal_fold(path[:len(home)], home) : path[:len(home)] == home
}

bring :: proc(paths: []string, at: [2]i32) {
	if dialog_is_open() || pk.mode != .None { return }
	dir, on_list := files_folder_at(at.x, at.y)
	list := make([dynamic]Coming, context.temp_allocator)
	one := ""
	room := i64(BRING_BYTES)
	for path in paths {
		name := base_name(path)
		rel, own := own_path(path)
		project, is_project := project_at(path)
		instead := kind_instead(name)
		switch {
		case own && on_list: move_path(rel, join_rel(dir, name))
		case own:            if len(paths) == 1 { plan_do(drop_plan(rel, at.x, at.y)) }
		case is_project:     if spawn_editor(ed.exe_path, project) { set_status("%s opens in another window", project) }
		case !name_works(name): set_status("'%s' cannot be the name of a file in every system", name)
		case os.is_dir(path):
			if !coming_folder(&list, path, join_rel(dir, name), &room, 0) { set_status("%s has too much inside to bring it from here: copy it with the system", name); return }
		case instead != "": set_status("Nuvia cannot use %s: save it as %s", name, instead)
		case:
			to := join_rel(on_list ? dir : kind_folder(file_sort(name)), name)
			if len(paths) == 1 { one = to }
			coming_add(&list, path, to, to)
		}
	}

	names := strings.builder_make(context.temp_allocator)
	count := 0
	bring_forget()
	engine.set_text(&br.one, one)
	br.at = at
	for f in list {
		is := project_path(f.to)
		append(&br.files, Coming{strings.clone(f.from), strings.clone(f.to), strings.clone(f.with), !os.exists(is) ? .No : same_files(f.from, is) ? .Same : .Other})
		if br.files[len(br.files) - 1].there != .Other { continue }
		if count < 3 { if count > 0 { strings.write_string(&names, ", ") }; strings.write_string(&names, f.to) } else if count == 3 { strings.write_string(&names, "...") }
		count += 1
	}
	if len(list) == 0 { return }
	switch count {
	case 0: bring_now(false)
	case 1: ask(.Replace, fmt.tprintf(T("%s is already in the project. Replace it with this one? The old one goes to the recycle bin."), strings.to_string(names)))
	case:   ask(.Replace, fmt.tprintf(T("%d of these files are already in the project: %s. Replace them? The old ones go to the recycle bin."), count, strings.to_string(names)))
	}
}

// Copies what was waiting. both = what was already there stays, and what comes has another name.
bring_now :: proc(both: bool) {
	if both { coming_rename() }
	came, folders, last := 0, 0, ""
	for &f, i in br.files {
		twice := false // two that are called the same, from different folders
		for before in br.files[:i] { twice ||= before.to == f.to }
		if there := project_path(f.to); f.there != .Same && os.exists(there) {
			if both || twice || os.is_dir(there) { engine.set_text(&f.to, free_path(f.to)) } else if !bin(there) { set_status("ERROR: cannot delete %s", f.to); continue }
		}
		dir := parent_dir(f.to)
		os.make_directory_all(project_path(dir))
		if f.there != .Same && !engine.copy_file_whole(f.from, project_path(f.to)) { set_status("ERROR: cannot create %s", f.to); continue }
		if came == 0 || dir != last { folders += 1 }
		last = dir
		came += 1
	}
	disk_back()
	one, at := strings.clone(br.one, context.temp_allocator), br.at
	if came > 0 { file_find(one != "" ? one : br.files[0].to) }
	switch {
	case came == 0:
	case one != "":                    set_status("%s is now in the project", one)
	case folders == 1 && last != "":   set_status("%d files are now in %s", came, last)
	case:                              set_status("%d files are now in the project", came)
	}
	bring_forget()
	if _, on_list := files_folder_at(at.x, at.y); one != "" && !on_list && file_there(one) { plan_do(drop_plan(one, at.x, at.y)) }
}

// Other names for what is already there. A model knows by their names the files it needs: when it has them, all goes to a folder of its own.
@(private = "file")
coming_rename :: proc() {
	for i in 0 ..< len(br.files) {
		with := br.files[i].with
		if br.files[i].to != with { continue }
		size, there := 0, false
		for f in br.files { if f.with == with { size += 1; there ||= f.there == .Other } }
		if !there { continue }
		alone := size == 1
		free, dir := free_path(alone ? with : strip_end(with)), parent_dir(with)
		if br.one == with { engine.set_text(&br.one, alone ? free : join_rel(free, base_name(with))) }
		for &f in br.files { if f.with == with { f.there = .No; engine.set_text(&f.to, alone ? free : join_rel(free, dir == "" ? f.to : f.to[len(dir) + 1:])) } }
	}
}

@(private = "file")
bring_forget :: proc() {
	for f in br.files { delete(f.from); delete(f.to); delete(f.with) }
	clear(&br.files)
	engine.set_text(&br.one, "")
}

// A file, and the ones it names when it is a model.
@(private = "file")
coming_add :: proc(list: ^[dynamic]Coming, from, to, with: string) {
	for f in list { if f.from == from { return } }
	append(list, Coming{from = from, to = to, with = with})
	for n in model_needs(from) { coming_add(list, n.file, join_rel(parent_dir(to), n.rel), with) }
}

// false = it is too much.
@(private = "file")
coming_folder :: proc(list: ^[dynamic]Coming, from, to: string, room: ^i64, depth: int) -> bool {
	infos, _ := os.read_all_directory_by_path(from, context.temp_allocator)
	for info in infos {
		if engine.pack_skips(info.name, 1) { continue }
		if !name_works(info.name) { set_status("'%s' cannot be the name of a file in every system", info.name); continue }
		path, rel := fmt.tprintf("%s/%s", from, info.name), join_rel(to, info.name)
		#partial switch info.type {
		case .Directory: if depth > 32 || !coming_folder(list, path, rel, room, depth + 1) { return false }
		case .Regular:
			room^ -= info.size
			append(list, Coming{from = path, to = rel, with = rel})
			if len(list) > BRING_FILES || room^ < 0 { return false }
		}
	}
	return true
}

// Do they say the same?
@(private = "file")
same_files :: proc(a, b: string) -> bool {
	f, f_err := os.open(a)
	if f_err != nil { return false }
	defer os.close(f)
	g, g_err := os.open(b)
	if g_err != nil { return false }
	defer os.close(g)
	x, y := make([]u8, 64 << 10, context.temp_allocator), make([]u8, 64 << 10, context.temp_allocator)
	for {
		n, _ := os.read_full(f, x)
		m, _ := os.read_full(g, y)
		if string(x[:n]) != string(y[:m]) { return false }
		if n < len(x) { return true }
	}
}

// The folder of the project with the most files of that kind; without any, the one of the project.
@(private = "file")
kind_folder :: proc(sort: File_Sort) -> (dir: string) {
	count := make(map[string]int, context.temp_allocator)
	most := 0
	for f in ed.files {
		if file_sort(f) != sort { continue }
		folder := parent_dir(f)
		n := count[folder] + 1
		count[folder] = n
		if n > most { dir, most = folder, n }
	}
	return
}

// What other programs make and the engine cannot read, and as what it has to be saved. "" = it is not one of those.
@(private = "file")
kind_instead :: proc(name: string) -> string {
	OTHERS := [?][2]string{
		{".gif .webp .svg .psd .psb .tga .tif .tiff .ico .avif .heic .ase .aseprite .kra .xcf .ai .eps", ".png"},
		{".mp3 .flac .m4a .aac .opus .wma .aif .aiff .mid .midi", ".ogg (Vorbis) / .wav"},
		{".fbx .blend .dae .3ds .stl .ply .max .ma .mb .c4d .usd .usdz .x3d", ".glb"},
		{".woff .woff2 .eot .ttc .fon", ".ttf / .otf"},
	}
	low := strings.to_lower(name, context.temp_allocator)
	for o in OTHERS {
		ends := o[0]
		for end in strings.split_iterator(&ends, " ") { if strings.has_suffix(low, end) { return o[1] } }
	}
	return ""
}

@(private = "file")
strip_end :: proc(rel: string) -> string {
	dot := strings.last_index_byte(rel, '.')
	return dot > strings.last_index_byte(rel, '/') + 1 ? rel[:dot] : rel
}

// The same path, or with a number when there is already something there: tree.png, tree2.png, tree3.png.
free_path :: proc(rel: string) -> string {
	if !os.exists(project_path(rel)) { return rel }
	stem := strip_end(rel)
	end := rel[len(stem):]
	digits := len(stem)
	for digits > 0 && stem[digits - 1] >= '0' && stem[digits - 1] <= '9' && len(stem) - digits < 6 { digits -= 1 }
	n := 1
	if digits < len(stem) { n = 0; for c in stem[digits:] { n = n * 10 + int(c - '0') } }
	for {
		n += 1
		if path := fmt.tprintf("%s%d%s", stem[:digits], n, end); !os.exists(project_path(path)) { return path }
	}
}
