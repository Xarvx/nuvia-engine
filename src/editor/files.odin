package editor

import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:slice"
import "core:strings"
import "core:unicode/utf8"
import mu "vendor:microui"
import "../engine"
import "../uni"

// The files of the project: the list of what there is, the panel with their tree, and what can be done to one: make it, give it
// another name or folder (and tell everybody that names it), throw it away.

// A line of the panel. The files that are the version of another one for a language (docs/I18N.md) go under it.
File_Row :: struct {
	path, name: string,
	depth:  int,
	folder: bool,
	base:   string, // a version: of which file
	codes:  string, // the languages it has a version for
}

File_Sort :: enum { Other, Scene, Script, Picture, Model, Font, Sound, Texts }

file_sort :: proc(path: string) -> File_Sort {
	low := strings.to_lower(path, context.temp_allocator)
	has :: proc(s: string, ends: []string) -> bool { for e in ends { if strings.has_suffix(s, e) { return true } }; return false }
	switch {
	case strings.has_suffix(low, ".nscn"): return .Scene
	case has(low, SCRIPT_FILES):           return .Script
	case has(low, PICTURE_FILES):          return .Picture
	case has(low, MODEL_FILES):            return .Model
	case has(low, FONT_FILES):             return .Font
	case has(low, {".wav", ".ogg"}):       return .Sound
	case strings.has_suffix(low, ".nlf"):  return .Texts
	}
	return .Other
}

file_icon :: proc(path: string) -> (mu.Icon, [4]u8) {
	switch file_sort(path) {
	case .Scene:   return IC_SCENE, {120, 170, 255, 255}
	case .Script:  return IC_SCRIPT, {240, 200, 110, 255}
	case .Picture: return IC_IMAGE, {120, 220, 160, 255}
	case .Sound:   return IC_AUDIO, {255, 150, 110, 255}
	case .Model:   return IC_CUBE, {190, 160, 255, 255}
	case .Font:    return IC_FONT, {190, 160, 255, 255}
	case .Texts:   return IC_GLOBE, {120, 220, 170, 255}
	case .Other:
	}
	return IC_FILE, {150, 160, 185, 255}
}

// ---------------- the list ----------------

// The names of the last list stay until there is another after this one: somebody may be in the middle of using them.
@(private = "file") list_memory: [2]virtual.Arena
@(private = "file") list_now: int

scan_files :: proc() {
	list_now = 1 - list_now
	memory := &list_memory[list_now]
	virtual.arena_destroy(memory)
	if virtual.arena_init_growing(memory, 64 << 10) != nil { return }
	{
		context.allocator = virtual.arena_allocator(memory)
		files := make([dynamic]string)
		empty := make([dynamic]string, context.temp_allocator)
		walk("", 0, &files, &empty)
		slice.sort_by(files[:], path_less)
		ed.files = files[:]
		ed.files_rev += 1
		ed.file_rows = file_rows(files[:], empty[:])
	}
	files_show()
	return

	// The same files the exporter puts in the game.
	walk :: proc(rel: string, depth: int, files, empty: ^[dynamic]string) {
		if depth > 32 { return }
		infos, err := os.read_all_directory_by_path(project_path(rel), context.temp_allocator)
		if err != nil { return }
		any := false
		for info in infos {
			if engine.pack_skips(info.name, depth) { continue }
			any = true
			path := join_rel(rel, info.name)
			is_dir := info.type == .Directory
			if info.type == .Symlink { is_dir = os.is_dir(project_path(path)) }
			if is_dir { walk(path, depth + 1, files, empty) } else { append(files, strings.clone(path)) }
		}
		if !any && rel != "" { append(empty, strings.concatenate({rel, "/"})) }
	}
}

file_there :: proc(rel: string) -> bool {
	_, found := slice.binary_search_by(ed.files, rel, proc(a, b: string) -> slice.Ordering { return a == b ? .Equal : (path_less(a, b) ? .Less : .Greater) })
	return found
}

// Folders go before the files that are next to them, and what has a number in its name by its value: level2 before level10.
path_less :: proc(a, b: string) -> bool {
	x, y := a, b
	for {
		i, j := strings.index_byte(x, '/'), strings.index_byte(y, '/')
		if (i < 0) != (j < 0) { return i >= 0 }
		if c := name_order(i < 0 ? x : x[:i], j < 0 ? y : y[:j]); c != 0 { return c < 0 }
		if i < 0 { return false }
		x, y = x[i + 1:], y[j + 1:]
	}
}

@(private = "file")
name_order :: proc(a, b: string) -> int {
	digits :: proc(s: string, at: int) -> (from, to: int) { // without the zeros it starts with
		from = at
		for from < len(s) && s[from] == '0' { from += 1 }
		to = from
		for to < len(s) && s[to] >= '0' && s[to] <= '9' { to += 1 }
		return
	}
	is_digit :: proc(c: u8) -> bool { return c >= '0' && c <= '9' }
	i, j := 0, 0
	for i < len(a) && j < len(b) {
		if is_digit(a[i]) && is_digit(b[j]) {
			a0, a1 := digits(a, i)
			b0, b1 := digits(b, j)
			if a1 - a0 != b1 - b0 { return (a1 - a0) - (b1 - b0) }
			if c := strings.compare(a[a0:a1], b[b0:b1]); c != 0 { return c }
			i, j = a1, b1
			continue
		}
		x, x_size := utf8.decode_rune_in_string(a[i:])
		y, y_size := utf8.decode_rune_in_string(b[j:])
		if c := int(uni.fold(x) - uni.fold(y)); c != 0 { return c }
		i += x_size; j += y_size
	}
	if c := (len(a) - i) - (len(b) - j); c != 0 { return c }
	return strings.compare(a, b)
}

// "dir/logo.es.png" is how "dir/logo.png" is in Spanish, if that one is there (engine/assets_i18n.odin).
@(private = "file")
version_of :: proc(path: string) -> (base, code: string, ok: bool) {
	slash, dot := strings.last_index_byte(path, '/'), strings.last_index_byte(path, '.')
	if dot <= slash + 1 { return }
	before := strings.last_index_byte(path[:dot], '.')
	if before <= slash + 1 { return }
	code = path[before + 1:dot]
	if len(code) < 2 || len(code) > 8 { return }
	for c, i in transmute([]u8)code {
		letter := (c >= 'a' && c <= 'z') || (i > 0 && c >= 'A' && c <= 'Z')
		if !(letter || (c == '-' && i >= 2) || (i >= 3 && c >= '0' && c <= '9')) { return }
	}
	return strings.concatenate({path[:before], path[dot:]}, context.temp_allocator), code, true
}

@(private = "file")
file_rows :: proc(files, empty: []string) -> []File_Row {
	all := make([dynamic]string, context.temp_allocator)
	append(&all, ..files)
	append(&all, ..empty)
	slice.sort_by(all[:], path_less)
	there := make(map[string]string, context.temp_allocator)
	for f in files { there[f] = f }
	versions := make(map[string][dynamic]string, context.temp_allocator)
	for f in files {
		if base, _, ok := version_of(f); ok && base in there {
			list := versions[base]
			if list == nil { list = make([dynamic]string, context.temp_allocator) }
			append(&list, f)
			versions[there[base]] = list
		}
	}
	rows := make([dynamic]File_Row)
	folder := "" // the one of the last row
	for f in all {
		if base, _, ok := version_of(f); ok && base in there { continue }
		at := 0 // how much of its folder has already been said
		depth := 0
		for i in 0 ..< len(f) {
			if f[i] != '/' { continue }
			if !(folder == f[:i] || under(folder, f[:i])) { append(&rows, File_Row{path = f[:i], name = f[at:i], depth = depth, folder = true}) }
			at = i + 1
			depth += 1
		}
		folder = at > 0 ? f[:at - 1] : ""
		if at == len(f) { continue } // a folder with nothing inside
		row := File_Row{path = f, name = f[at:], depth = depth}
		list := versions[f]
		if len(list) > 0 {
			codes := make([dynamic]string, context.temp_allocator)
			for v in list { _, code, _ := version_of(v); append(&codes, code) }
			row.codes = strings.join(codes[:], " ")
		}
		append(&rows, row)
		for v in list { append(&rows, File_Row{path = v, name = v[at:], depth = depth + 1, base = f}) }
	}
	return rows[:]
}

// ---------------- the panel ----------------

var_open: map[string]bool // files whose versions for other languages are shown

files_panel :: proc(ctx: ^mu.Context) {
	mu.layout_row(ctx, {28, 28, 28, -1}, 26)
	if icon_button(ctx, IC_PLUS, T("New scene...")) { open_name_dialog(.New_Scene) }
	if icon_button(ctx, IC_REFRESH, T("Refresh file list")) { later(.Refresh) }
	if icon_button(ctx, IC_UP, T("Collapse all folders")) { for row in ed.file_rows { if row.folder { fold_folder(row.path, true) } } }
	mu.label(ctx, fmt.tprintf(T("%d files"), len(ed.files)))
	files_show()
	mu.layout_row(ctx, {-1}, -1)
	l := long_begin(ctx, "files", len(ed.files_shown), 24)
	ed.files_list, ed.files_body = l, mu.get_current_container(ctx).body
	for i in l.first ..< l.last { file_row(ctx, ed.files_shown[i], long_row(l, i)) }
	long_end(ctx)
	blank_right_click(ctx, .Files_Blank, ed.files_body)
}

// The rows of the list: what is inside a closed folder has none, nor the versions of a file until somebody asks for them.
files_show :: proc() {
	clear(&ed.files_shown)
	shut := max(int) // the depth of the closed folder everything is inside of
	for &row in ed.file_rows {
		if row.depth > shut { continue }
		shut = row.folder && ed.collapsed[row.path] ? row.depth : max(int)
		if row.base == "" || var_open[row.base] { append(&ed.files_shown, &row) }
	}
}

fold_folder :: proc(path: string, shut: bool) {
	if path in ed.collapsed { ed.collapsed[path] = shut } else if shut { ed.collapsed[strings.clone(path)] = true }
}

@(private = "file")
file_row :: proc(ctx: ^mu.Context, row: ^File_Row, r: mu.Rect) {
	id := mu.get_id(ctx, row.path)
	mu.update_control(ctx, id, r, {})
	hovered := ctx.hover_id == id
	pressed := ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == id
	if right_clicked(ctx, id) { open_ctx(row.folder ? .Folder : .File, nil, row.path) }
	current := !row.folder && (row.path == ed.scene_path || (ed.doc != nil && ed.doc.path == row.path && ed.tab == .Script))
	if current { mu_fill_round(ctx, r, 5, mu_col(C_ACCENT_BG)) } else if hovered { mu_fill_round(ctx, r, 5, mu_col(C_OVER)) }
	if row.folder && fd.active && fd.plan.act == .Move && fd.plan.prop == row.path { mu.draw_box(ctx, r, {255, 200, 80, 255}) }
	ind := i32(row.depth) * 16
	for k in 1 ..= row.depth { mu.draw_rect(ctx, {r.x + 14 + i32(k - 1) * 16, r.y, 1, r.h}, mu_col(C_BORDER)) }
	text_y := r.y + (r.h - ctx.text_height(ctx.style.font)) / 2
	x := r.x + 6 + ind
	out := engine.left_out(engine.g.project.export_skip, row.path) != ""
	name_col := out ? C_TEXT_DIM : C_TEXT
	if out { ui_tip(&ed.ui, id, r, hovered, T("Out of the exported game")) }
	if row.folder {
		shut := ed.collapsed[row.path]
		mu.draw_icon(ctx, shut ? IC_CHEVRON_R : IC_CHEVRON_D, {x, r.y + 4, 16, 16}, mu_col(C_TEXT_DIM))
		mu.draw_icon(ctx, IC_FOLDER, {x + 18, r.y + 4, 16, 16}, mu_col({230, 190, 110, out ? 127 : 255}))
		mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Bold]), row.name, {x + 40, text_y}, mu_col(name_col))
		if pressed { fold_folder(row.path, !shut) }
		return
	}
	ic, col := file_icon(row.path)
	if out { col.a /= 2 }
	mu.draw_icon(ctx, ic, {x + 18, r.y + 4, 16, 16}, mu_col(col))
	mu.draw_text(ctx, ctx.style.font, row.name, {x + 40, text_y}, mu_col(name_col))
	if row.codes != "" { // the languages it has a version for; the arrow shows them
		w := ctx.text_width(ctx.style.font, row.name)
		mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Small]), row.codes, {x + 40 + w + 10, text_y + 1}, mu_col(C_TEXT_DIM))
		mu.draw_icon(ctx, var_open[row.path] ? IC_CHEVRON_D : IC_CHEVRON_R, {x, r.y + 4, 16, 16}, mu_col(C_TEXT_DIM))
	}
	if !pressed { return }
	if row.codes != "" && ctx.mouse_pos.x < x + 18 {
		if row.path in var_open { var_open[row.path] = !var_open[row.path] } else { var_open[strings.clone(row.path)] = true }
	} else { file_drag_begin(row.path, ctx.mouse_pos.x, ctx.mouse_pos.y) } // the click is when the button goes up (filedrag.odin)
}

// What a click on a file does: a scene or a script opens, a picture goes to the node that is chosen.
file_clicked :: proc(path: string) {
	sort := file_sort(path)
	switch sort {
	case .Scene:  request_open(path); search_note_file(path)
	case .Script: open_script(path); search_note_file(path)
	case .Texts:
		if texts_open(path) { ed.tab = .Text }
	case .Picture, .Model, .Font:
		if prop := file_prop(ed.selected, sort); prop != "" { give_file(ed.selected, prop, path); return }
		set_status("Drag %s to the scene, or choose first the node that is going to have it", path)
	case .Sound: set_status("Sounds are played from a script: %s", fmt.tprintf("Audio.play(\"%s\")", path))
	case .Other:
	}
}

open_script :: proc(path: string) {
	if path == "" { return }
	d := find_doc(path)
	if d == nil {
		d = doc_open(path)
		if d == nil { return }
		append(&ed.docs, d)
	}
	switch_doc(d)
}

// ---------------- paths ----------------

under :: proc(path, dir: string) -> bool { return len(path) > len(dir) && strings.has_prefix(path, dir) && path[len(dir)] == '/' }

project_path :: proc(rel: string) -> string { return rel == "" ? ed.project_dir : fmt.tprintf("%s/%s", ed.project_dir, rel) }

join_rel :: proc(dir, name: string) -> string { return dir == "" ? name : fmt.tprintf("%s/%s", dir, name) }

parent_dir :: proc(rel: string) -> string {
	i := strings.last_index_byte(rel, '/')
	return i < 0 ? "" : rel[:i]
}

base_name :: proc(rel: string) -> string { return rel[strings.last_index_byte(rel, '/') + 1:] }

// Can a file have that name in every system a game goes to?
name_works :: proc(name: string) -> bool {
	if name == "" || name[0] == '.' || name[len(name) - 1] == '.' || name[len(name) - 1] == ' ' { return false } // what starts with a dot is hidden
	for c in transmute([]u8)name { if c < 32 || strings.index_byte(`<>:"|?*\/`, c) >= 0 { return false } }
	dot := strings.index_byte(name, '.')
	stem := strings.to_lower(dot < 0 ? name : name[:dot], context.temp_allocator)
	if stem == "con" || stem == "prn" || stem == "aux" || stem == "nul" { return false }
	if len(stem) == 4 && (stem[:3] == "com" || stem[:3] == "lpt") && stem[3] >= '1' && stem[3] <= '9' { return false }
	return true
}

// The path of a new file with the name that somebody wrote, which may have folders ("enemies/slime"). ext = how it has to end.
// When it cannot be it says why.
new_path :: proc(dir, written, ext: string) -> (rel: string, ok: bool) {
	s, _ := strings.replace_all(strings.trim_space(written), "\\", "/", context.temp_allocator)
	if s == "" { set_status("Write a name for it"); return }
	if ext != "" && !strings.has_suffix(strings.to_lower(s, context.temp_allocator), ext) { s = strings.concatenate({s, ext}, context.temp_allocator) }
	rest := s
	for part in strings.split_iterator(&rest, "/") { if !name_works(part) || part == ext { set_status("'%s' cannot be the name of a file in every system", part); return } }
	rel = join_rel(dir, s)
	if os.exists(project_path(rel)) { set_status("%s already exists", rel); return }
	return rel, true
}

// ---------------- what can be done to a file ----------------

// Writes a new file, and the folders it needs.
write_new :: proc(rel, text: string) -> bool {
	os.make_directory_all(project_path(parent_dir(rel)))
	if engine.write_file_whole(project_path(rel), transmute([]byte)text) { return true }
	set_status("ERROR: cannot create %s", rel)
	return false
}

make_folder :: proc(dir, name: string) -> bool {
	rel := new_path(dir, name, "") or_return
	if os.make_directory_all(project_path(rel)) != nil { set_status("ERROR: cannot create %s", rel); return false }
	log_event(.Info, "Created folder %s", rel)
	scan_files()
	return true
}

make_script :: proc(dir, name: string, extends := "Node") -> (rel: string, ok: bool) {
	rel = new_path(dir, name, ".ks") or_return
	write_new(rel, fmt.tprintf("extends %s\n\nfunc _ready():\n    pass\n\nfunc _process(delta):\n    pass\n", extends)) or_return
	log_event(.Info, "Created script %s", rel)
	scan_files()
	return rel, true
}

rename_path :: proc(rel, name: string) -> bool {
	s := strings.trim_space(name)
	old := base_name(rel)
	if dot := strings.last_index_byte(old, '.'); dot > 0 && strings.index_byte(s, '.') < 0 && !os.is_dir(project_path(rel)) { s = strings.concatenate({s, old[dot:]}, context.temp_allocator) } // it goes on being what it was
	if s == old { return true }
	if !name_works(s) { set_status("'%s' cannot be the name of a file in every system", s); return false }
	return move_path(rel, join_rel(parent_dir(rel), s))
}

// Takes a file or a folder to another path. The scenes, the scripts and the settings that say the old one say the new one.
move_path :: proc(rel, dst: string) -> bool {
	if rel == dst { return true }
	folder := os.is_dir(project_path(rel))
	if folder && under(dst, rel) { set_status("A folder cannot go inside itself"); return false }
	if os.exists(project_path(dst)) && !strings.equal_fold(rel, dst) { set_status("%s already exists", dst); return false }
	if !save_all_docs() || !texts_save() { return false }
	commit_if_idle_now()

	Move :: struct { old, new: string }
	moves := make([dynamic]Move, context.temp_allocator)
	append(&moves, Move{strings.clone(rel, context.temp_allocator), strings.clone(dst, context.temp_allocator)})
	for row in ed.file_rows { // how it is in other languages
		if row.base != rel { continue }
		_, code, _ := version_of(row.path)
		dot := strings.last_index_byte(dst, '.')
		if dot > 0 { append(&moves, Move{strings.clone(row.path, context.temp_allocator), fmt.tprintf("%s.%s%s", dst[:dot], code, dst[dot:])}) }
	}
	os.make_directory_all(project_path(parent_dir(dst)))
	for m, i in moves { if os.rename(project_path(m.old), project_path(m.new)) != nil { set_status("ERROR: cannot rename %s", m.old); if i == 0 { return false } } }

	// what the editor has open
	now :: proc(path, rel, dst: string) -> string { return path == rel ? dst : (under(path, rel) ? fmt.tprintf("%s%s", dst, path[len(rel):]) : path) }
	engine.set_text(&ed.scene_path, now(ed.scene_path, rel, dst))
	for &s in ed.scene_tabs { engine.set_text(&s, now(s, rel, dst)) }
	for d in ed.docs { engine.set_text(&d.path, now(d.path, rel, dst)) }
	dbg_files_moved(rel, dst)
	if tr.table != nil { texts_moved(now(tr.path, rel, dst)) }
	scan_files()

	places := 0
	for f in ed.files {
		sort := file_sort(f)
		if sort != .Scene && sort != .Script && !strings.has_suffix(f, ".nuvia") { continue }
		data, ok := engine.read_file(project_path(f), context.temp_allocator)
		if !ok { continue }
		text, count := path_renamed(string(data), rel, dst, folder, sort)
		if count == 0 { continue }
		if !engine.write_file_whole(project_path(f), transmute([]byte)text) { set_status("ERROR: could not save %s", f); continue }
		places += count
		if d := find_doc(f); d != nil { doc_set_again(d, text) }
	}
	project_reread()
	if text, count := path_renamed(ed.history.now, rel, dst, folder, .Scene); count > 0 {
		saved := !ed.dirty
		history_step(&ed.history, text)
		engine.scenes_refresh()
		restore_scene(ed.history.now)
		if saved { scene_is_saved() }
	}
	if places > 0 { set_status("%s is now %s, also in the %d places that name it", rel, dst, places) } else { set_status("%s is now %s", rel, dst) }
	return true
}

// Leaves a file or a folder out of the exported game, or puts it back in: `export_skip`, in the settings of the project.
file_skip :: proc(rel: string) {
	project_look() // what another program has written there is not undone
	p := engine.g.project
	rules := make([dynamic]string, context.temp_allocator)
	for r in p.export_skip { if !skips_only(r, rel) { append(&rules, r) } }
	back := len(rules) < len(p.export_skip)
	if !back { append(&rules, strings.index_byte(rel, '/') < 0 ? fmt.tprintf("/%s", rel) : rel) } // with a "/" it is that one, and no other with its name
	p.export_skip = rules[:]
	if !project_save(p) { return }
	if back { set_status("%s goes in the game again", rel) } else { set_status("%s stays out of the exported game", rel) }
}

// Does that rule of `export_skip` speak only about that file?
skips_only :: proc(rule, rel: string) -> bool {
	r := engine.normalize_path(rule)
	return strings.index_byte(r, '/') >= 0 && strings.equal_fold(strings.trim_left(r, "/"), rel)
}

// A text of the project where a path has changed, and how many times it was there. A path is written between quotes, in the
// line of a node that is another scene, or in the settings.
path_renamed :: proc(text, old, new: string, folder: bool, sort: File_Sort) -> (out: string, count: int) {
	if old == "" || !strings.contains(text, old) { return text, 0 }
	if sort != .Scene && sort != .Script { return settings_renamed(text, old, new, folder) }
	sb := strings.builder_make(context.temp_allocator)
	from := 0
	for at := 0; at < len(text); {
		i := strings.index(text[at:], old)
		if i < 0 { break }
		i += at
		end := i + len(old)
		at = end
		before := i > 0 ? text[i - 1] : '\n'
		after := end < len(text) ? text[end] : '\n'
		opens, closes: bool
		switch {
		case before == '"' || before == '\'': opens, closes = true, after == before
		case sort == .Scene:                  opens, closes = before == '[', after == ']'
		}
		if !opens || !(folder ? after == '/' : closes) { continue }
		strings.write_string(&sb, text[from:i])
		strings.write_string(&sb, new)
		from = end
		count += 1
	}
	if count == 0 { return text, 0 }
	strings.write_string(&sb, text[from:])
	return strings.to_string(sb), count
}

// The settings: `a = b, c`, sometimes with quotes around it all. A folder is only named by export_skip.
@(private = "file")
settings_renamed :: proc(text, old, new: string, folder: bool) -> (out: string, count: int) {
	sb := strings.builder_make(context.temp_allocator)
	rest := text
	for line in strings.split_lines_after_iterator(&rest) {
		eq := strings.index_byte(line, '=')
		key := eq < 0 ? "" : strings.trim_space(line[:eq])
		if key == "" || key[0] == '#' || key[0] == ';' || key == "name" { strings.write_string(&sb, line); continue }
		strings.write_string(&sb, line[:eq + 1])
		list := line[eq + 1:]
		for {
			comma := strings.index_byte(list, ',')
			part := comma < 0 ? list : list[:comma]
			path := strings.trim(part, " \t\r\n\"/")
			if (path == old && (!folder || key == "export_skip")) || (folder && under(path, old)) {
				at := strings.index(part, path)
				strings.write_string(&sb, part[:at])
				strings.write_string(&sb, new)
				strings.write_string(&sb, part[at + len(old):])
				count += 1
			} else { strings.write_string(&sb, part) }
			if comma < 0 { break }
			strings.write_byte(&sb, ',')
			list = list[comma + 1:]
		}
	}
	return count == 0 ? text : strings.to_string(sb), count
}

// In how many places of the project is a file named?
path_uses :: proc(rel: string, folder: bool) -> (places: int) {
	for f in ed.files {
		sort := file_sort(f)
		if sort != .Scene && sort != .Script && !strings.has_suffix(f, ".nuvia") { continue }
		if f == rel || (folder && under(f, rel)) { continue }
		if data, ok := engine.read_file(project_path(f), context.temp_allocator); ok {
			_, count := path_renamed(string(data), rel, rel, folder, sort)
			places += count
		}
	}
	return
}

ask_delete :: proc(rel: string, folder: bool) {
	if ed.scene_path == rel || under(ed.scene_path, rel) { set_status("The open scene cannot be deleted"); return }
	inside := 0
	for f in ed.files { if under(f, rel) { inside += 1 } }
	sb := strings.builder_make(context.temp_allocator)
	if folder { fmt.sbprintf(&sb, T("Delete folder %s and its %d files?"), rel, inside) } else { fmt.sbprintf(&sb, T("Delete %s?"), rel) }
	strings.write_byte(&sb, ' ')
	strings.write_string(&sb, HAS_BIN ? T("It goes to the recycle bin.") : T("This cannot be undone."))
	if uses := path_uses(rel, folder); uses > 0 { strings.write_byte(&sb, ' '); fmt.sbprintf(&sb, T("The project names it in %d places."), uses) }
	ask(.Delete, strings.to_string(sb), rel)
}

// To the bin, a file or a folder with all it has.
bin :: proc(path: string) -> bool { return selftest_wanted() ? selftest_bin(path) : throw_away(path) }

delete_path :: proc(rel: string) {
	#reverse for d in ed.docs { if d.path == rel || under(d.path, rel) { drop_doc(d) } }
	if tr.table != nil && (tr.path == rel || under(tr.path, rel)) { texts_close() }
	if !bin(project_path(rel)) { set_status("ERROR: cannot delete %s", rel); scan_files(); return }
	dbg_files_gone(rel)
	log_event(.Info, "Deleted %s", rel)
	scan_files()
}
