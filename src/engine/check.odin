package engine

import "core:fmt"
import "core:strings"
import ks "../kscript"

// What can be known of a project without playing it: that its settings, its scripts, its scenes and the files they name are
// right. `nuvia check` does it, and `nuvia export` before packing: a mistake is better found here than by a player.
// What does not work is an error; what is only odd, a warning.

// Extensions of what a game reads.
@(private = "file")
GAME_FILES := []string{".ks", ".nscn", ".nlf", ".png", ".jpg", ".jpeg", ".bmp", ".ttf", ".otf", ".wav", ".ogg", ".glb", ".gltf", ".obj"}

@(private = "file")
Names :: struct {
	files: map[string]bool,   // each file, with its capitals: does it go in the game?
	lower: map[string]string, // without them -> with them
	loose: bool,              // who names them is not in the game: it does not matter if they are not either
}

// Goes over everything below `inside` ("" = the whole project), once engine.init(headless = true, editor = true) has been
// done. `exported`: only what goes in the game, which is not all when there is an `export_skip`. Gives how many files it has
// looked into.
check_project :: proc(inside := "", exported := false) -> (count: int) {
	files, ok := project_files(vfs.root, "", g.project.export_skip)
	if !ok { tell(true, "the project cannot be read"); return }
	names: Names
	names.files.allocator, names.lower.allocator = context.temp_allocator, context.temp_allocator
	vfs.out.allocator = context.temp_allocator
	defer vfs.out = nil
	for f in files {
		low := strings.to_lower(f.rel, context.temp_allocator)
		names.files[f.rel], names.lower[low] = !f.out, f.rel
		if f.out { vfs.out[low] = true }
	}

	if inside == "" || inside == "project.nuvia" { check_settings(&names) }
	below :: proc(path, inside: string) -> bool { return inside == "" || path == inside || (strings.has_prefix(path, inside) && path[len(inside)] == '/') }
	for out in ([]bool{false, true}) {
		if out { if exported { break }; names.loose, vfs.out = true, nil }
		for f in files {
			if f.out != out || !strings.has_suffix(f.rel, ".ks") || !below(f.rel, inside) { continue }
			count += 1
			script, problem := read_script(f.rel)
			if problem != "" { tell(true, "%s", problem); continue }
			check_script(script, &names)
		}
		for f in files {
			if f.out != out || !strings.has_suffix(f.rel, ".nscn") || !below(f.rel, inside) { continue }
			count += 1
			root, err := load_scene(f.rel)
			if err != "" { tell(true, "%s", err); continue }
			check_tiles(f.rel, root)
			node_destroy(root)
			for l in scene_file(f.rel).lines { check_scene_line(f.rel, l, &names) }
			if ks.gc_should_collect() { ks.gc_collect(&g.interp) }
		}
	}
	return
}

// The files of a game that Nuvia does not read, which are of no use to who plays it. (In the temp allocator.)
files_unread :: proc(files: []Project_File) -> []Project_File {
	list := make([dynamic]Project_File, context.temp_allocator)
	next: for f in files {
		if f.out || f.rel == "project.nuvia" { continue }
		for exts in ([][]string{GAME_FILES, {".bin", ".mtl", ".ttc", ".gif", ".tga"}}) { // a model comes with some of these
			for ext in exts { if len(f.rel) > len(ext) && strings.equal_fold(f.rel[len(f.rel) - len(ext):], ext) { continue next } }
		}
		append(&list, f)
	}
	return list[:]
}

@(private)
stays_out :: proc(path: string) -> string { return fmt.tprintf("export_skip leaves %s out of the exported game", path) }

@(private = "file")
check_settings :: proc(names: ^Names) {
	p := &g.project
	need :: proc(names: ^Names, error: bool, setting, path: string) {
		if path == "" { return }
		if problem := path_problem(names, path, true); problem != "" { tell(error, "project.nuvia: %s: %s", setting, problem) }
	}
	need(names, true, "main_scene", p.main_scene)
	for a in p.autoloads {
		if bad := autoload_name_problem(a.name); bad != "" { tell(true, "project.nuvia: autoload.%s: %s", a.name, bad) }
		need(names, true, fmt.tprintf("autoload.%s", a.name), a.path)
	}
	need(names, false, "icon", p.icon)
	if p.package_name != "" { if problem := package_problem(p.package_name); problem != "" { warn("project.nuvia: package: %s", problem) } }
	for f in p.font_fallback { need(names, false, "font_fallback", f) }
	for code, f in p.font_lang { need(names, false, fmt.tprintf("font.%s", code), f) }
	for code, list in p.fallback_lang { for f in list { need(names, false, fmt.tprintf("font_fallback.%s", code), f) } }
	for rule in p.export_skip {
		if strings.index_byte(rule, '*') >= 0 { continue } // "*.psd" may be there for when there is one
		used := false
		for f in names.files { if left_out({rule}, f) != "" { used = true; break } }
		if !used { warn("project.nuvia: export_skip: there is no file %s", rule) }
	}
	list := p.translations
	for part in strings.split_iterator(&list, ",") {
		path := strings.trim_space(part)
		if _, there := names.lower[strings.to_lower(normalize_path(path), context.temp_allocator)]; there { need(names, false, "translations", path) } // when it is not, init() has said it
	}
}

// Its functions that nobody calls, and the files it names in its texts: "sounds/hit.wav". A path made of pieces ("level" + str(n) + ".nscn")
// cannot be known.
@(private = "file")
check_script :: proc(script: ^ks.Script, names: ^Names) {
	path := script.path
	src, ok := vfs_text(path)
	if !ok { return }
	tell_never_called(script, src)
	tokens, err, _ := ks.tokenize(src, context.temp_allocator)
	if err != "" { return }
	for t, i in tokens {
		if t.kind != .String { continue }
		if i + 1 < len(tokens) && (tokens[i + 1].kind == .Plus || tokens[i + 1].kind == .Percent) { continue }
		if i > 0 && tokens[i - 1].kind == .Plus { continue }
		if problem := path_problem(names, t.text, false); problem != "" { warn("%s:%d: %s", path, t.line, problem) }
	}
}

// What is missing has been told when the scene was loaded. Here, only what this system finds and another does not, or the exported game.
@(private = "file")
check_scene_line :: proc(path: string, l: Scene_Line, names: ^Names) {
	say :: proc(names: ^Names, path: string, l: Scene_Line, text: string) {
		p := normalize_path(text)
		if goes, there := names.files[p]; there { if !goes && !names.loose { warn("%s:%d: %s", path, l.num, stays_out(p)) }; return }
		if real, there := names.lower[strings.to_lower(p, context.temp_allocator)]; there { warn("%s:%d: %s", path, l.num, other_capitals(p, real)) }
	}
	if l.is_node { if l.scene != "" { say(names, path, l, l.scene) }; return }
	tokens, err, _ := ks.tokenize(l.text, context.temp_allocator)
	if err != "" { return }
	for t in tokens { if t.kind == .String && is_game_file(t.text) { say(names, path, l, t.text) } }
}

// When the picture of a map changes, or its `tile_size` is not the one of the picture, it names tiles that are not there.
@(private = "file")
check_tiles :: proc(path: string, n: ^Node) {
	if n.kind == .TileMap && n.texture != nil && !n.texture.missing {
		sheet := tile_sheet(n)
		w := Tile_Walk{blocks = tile_blocks(&n.tiles)}
		for _, id in tile_next(&w) { if id >= sheet.x * sheet.y { no_such_tile(n, id, sheet, fmt.tprintf("%s: ", path)); break } }
	}
	for c in n.children { if c.scene_path == "" { check_tiles(path, c) } } // the copy of a scene is looked at in its own file
}

is_game_file :: proc(text: string) -> bool {
	name := text[strings.last_index_byte(text, '/') + 1:]
	for ext in GAME_FILES { if len(name) > len(ext) && strings.has_suffix(name, ext) { return true } }
	return false
}

@(private = "file")
other_capitals :: proc(path, real: string) -> string {
	return fmt.tprintf("the file is called %s, not %s: Windows does not mind, Linux does", real, path)
}

// What is wrong with a path. "" = nothing, or it is not the path of a file. `sure`: it is meant to be one.
@(private = "file")
path_problem :: proc(names: ^Names, text: string, sure: bool) -> string {
	if !sure && !is_game_file(text) { return "" }
	path := normalize_path(text)
	if goes, there := names.files[path]; there { return goes || names.loose ? "" : stays_out(path) }
	if real, there := names.lower[strings.to_lower(path, context.temp_allocator)]; there { return other_capitals(path, real) }
	if !sure && strings.contains_any(text, " \t\n%{}*?<>|\"") { return "" } // a message, more likely
	// there may be only versions of it for some languages: logo.es.png
	dot := strings.last_index_byte(path, '.')
	if dot > 0 {
		for f in names.files {
			if strings.has_prefix(f, path[:dot + 1]) && strings.has_suffix(f, path[dot:]) && strings.index_byte(f[dot + 1:], '/') < 0 { return "" }
		}
	}
	return fmt.tprintf("there is no file %s", path)
}
