package editor

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import mu "vendor:microui"
import SDL "vendor:sdl2"
import "../engine"
import "../uni"

// The window to choose from a list: a file of the project, a node of the scene, a name, or a folder or a file of the computer. Who wants
// one calls pick_file(token, ...) and, in the next frames, asks for the answer with pick_take(token). What is written looks
// for it, the arrows move, and Enter takes it.

Pick_Mode :: enum { None, List, Folder }

@(private = "file")
Choice :: struct {
	value, label, more: string, // the answer; what is read; and what is read at the right, smaller
	seek:   string,             // in small letters: where what is written is looked for
	icon:   mu.Icon,
	tint:   [4]u8,
	indent: i32,
}

Picker :: struct {
	mode:   Pick_Mode,
	token, title, nothing: string,
	rows:   [dynamic]Choice,
	shown:  [dynamic]int, // those that have what is written
	sel:    int,    // of `shown`; -1 = none
	dir:    string, // .Folder: the one that is open; "" = the computer
	ends:   []string, // ... and not the folder is wanted, but one of its files that end like that
	filter: [64]u8, filter_len: int,
	result: string,
	ready:  bool,   // the answer waits for who asked
	focus:  bool,
	look:   bool,   // the chosen row has to be seen
	take:   bool,   // ... and it is what was wanted
}

pk: Picker

@(private = "file")
ROW_H :: 28

// ---------------- to ask ----------------

// `none`: having nothing is an answer too.
pick_file :: proc(token, title: string, ends: []string, current := "", none := true) {
	pick_begin(.List, token, title, T("No matching files in this project."), none)
	for f in ed.files {
		if len(ends) > 0 && !has_end(f, ends) { continue }
		icon, tint := file_icon(f)
		pick_add(f, base_name(f), parent_dir(f), icon, tint, seek = f)
	}
	pick_start(current)
}

// The answer is the path from `from`: "Body", "../Floor".
pick_node :: proc(token, title: string, from: ^Node, current := "") {
	pick_begin(.List, token, title, T("No scene open"), true)
	visit :: proc(n, from: ^Node, depth: i32) {
		icon, tint := kind_icon(n.kind)
		pick_add(node_rel_path(from, n), n == from ? strings.concatenate({n.name, "  (", T("this node"), ")"}, context.temp_allocator) : n.name, engine.NODE_KIND_NAMES[n.kind], icon, tint, depth * 16)
		for c in n.children { if !c.freed { visit(c, from, depth + 1) } }
	}
	if root := scene_root(); root != nil { visit(root, from, 0) }
	pick_start(current)
}

// One of a list of names, such as the bones of a model.
pick_name :: proc(token, title: string, names: []string, current := "") {
	pick_begin(.List, token, title, "", true)
	for s in names { pick_add(s, s, "", IC_NODE, C_ACCENT) }
	pick_start(current)
}

// The answer is one of `values`; what is read of each one is its name, with its value at the right.
pick_named :: proc(token, title: string, values, names: []string) {
	pick_begin(.List, token, title, "", false)
	for v, i in values { pick_add(v, names[i], v, v == "" ? IC_PLUS : IC_GLOBE, v == "" ? C_TEXT_DIM : C_ACCENT, seek = strings.concatenate({names[i], " ", v}, context.temp_allocator)) }
	pick_start("")
}

// One of the places where something is used. The answer is "file:line".
pick_uses :: proc(token, title: string, uses: []Use) {
	pick_begin(.List, token, title, "", false)
	for u in uses {
		icon, tint := file_icon(u.file)
		at := u.line > 0 ? fmt.tprintf("%s:%d", u.file, u.line) : u.file
		pick_add(at, u.text != "" ? u.text : base_name(u.file), at, icon, tint, seek = strings.concatenate({u.text, " ", at}, context.temp_allocator))
	}
	pick_start("")
}

// One of these files, that may not be of the game.
pick_paths :: proc(token, title: string, paths: []string) {
	pick_begin(.List, token, title, T("No matching files in this project."), false)
	for f in paths { icon, tint := file_icon(f); pick_add(f, base_name(f), parent_dir(f), icon, tint, seek = f) }
	pick_start("")
}

pick_folder :: proc(token, title: string, start := "") {
	pick_begin(.Folder, token, title, "", false)
	folder_open(start != "" && os.is_dir(start) ? start : engine.home_dir())
}

// One of the files of the computer that end like that. (`ends` has to last as long as the window.)
pick_disk :: proc(token, title: string, ends: []string, start := "") {
	pick_begin(.Folder, token, title, "", false)
	pk.ends = ends
	folder_open(start != "" && os.is_dir(start) ? start : engine.home_dir())
}

// The answer for `token`, once, when there is one.
pick_take :: proc(token: string) -> (value: string, ok: bool) {
	if !pk.ready || pk.token != token { return }
	pk.ready = false
	return strings.clone(pk.result, context.temp_allocator), true
}

pick_close :: proc() { pk.mode = .None }

@(private = "file")
pick_begin :: proc(mode: Pick_Mode, token, title, nothing: string, none: bool) {
	pk.mode, pk.ready, pk.focus, pk.filter_len, pk.ends = mode, false, true, 0, nil
	engine.set_text(&pk.token, token)
	engine.set_text(&pk.title, title)
	engine.set_text(&pk.nothing, nothing)
	np.open = false
	rows_clear()
	if none { pick_add("", T("(none)"), "", IC_CLOSE, C_TEXT_DIM) }
}

@(private = "file")
rows_clear :: proc() {
	for r in pk.rows { delete(r.value); delete(r.label); delete(r.more); delete(r.seek) }
	clear(&pk.rows); clear(&pk.shown)
	pk.sel = -1
}

// The rows that have what is written. The chosen one still is if it is there, and if not, the first one.
@(private = "file")
rows_sift :: proc() {
	query, before := string(pk.filter[:pk.filter_len]), pk.sel >= 0 ? pk.shown[pk.sel] : -1
	clear(&pk.shown)
	pk.sel, pk.look = -1, true
	for r, i in pk.rows {
		if !uni.has(r.seek, query) { continue }
		if i == before { pk.sel = len(pk.shown) }
		append(&pk.shown, i)
	}
	if pk.sel < 0 && query != "" && len(pk.shown) > 0 { pk.sel = 0 }
}

@(private = "file")
pick_add :: proc(value, label, more: string, icon: mu.Icon, tint: [4]u8, indent: i32 = 0, seek := "") {
	append(&pk.rows, Choice{strings.clone(value), strings.clone(label), strings.clone(more), strings.clone(seek != "" ? seek : label), icon, tint, indent})
}

// The one there is now is the chosen one.
@(private = "file")
pick_start :: proc(current: string) {
	rows_sift()
	for r, i in pk.rows { if r.value == current { pk.sel = i; break } }
}

@(private = "file")
has_end :: proc(name: string, ends: []string) -> bool {
	low := strings.to_lower(name, context.temp_allocator)
	for e in ends { if strings.has_suffix(low, e) { return true } }
	return false
}

// Path of `to` as seen from `from`: "Body", "../Floor", "Player/Hand".
node_rel_path :: proc(from, to: ^Node) -> string {
	if from == nil || to == nil { return "" }
	if from == to { return "." }
	chain :: proc(n: ^Node) -> [dynamic]^Node {
		out := make([dynamic]^Node, context.temp_allocator)
		for c := n; c != nil; c = c.parent { append(&out, c) }
		slice.reverse(out[:])
		return out
	}
	a, b := chain(from), chain(to)
	k := 0
	for k < len(a) && k < len(b) && a[k] == b[k] { k += 1 }
	sb := strings.builder_make(context.temp_allocator)
	for _ in k ..< len(a) { strings.write_string(&sb, "../") }
	for i in k ..< len(b) { strings.write_string(&sb, b[i].name); if i < len(b) - 1 { strings.write_byte(&sb, '/') } }
	return strings.trim_suffix(strings.to_string(sb), "/")
}

// ---------------- folders ----------------

// Shows what is in a folder of the computer; "" = its disks.
@(private = "file")
folder_open :: proc(dir: string) {
	engine.set_text(&pk.dir, engine.normalize_path(dir))
	pk.filter_len = 0
	rows_clear()
	defer rows_sift()
	if pk.dir == "" {
		when ODIN_OS == .Windows {
			for c in u8('A') ..= 'Z' { p := string([]u8{c, ':', '/'}); if os.is_dir(p) { pick_add(p, p, "", IC_FOLDER, C_ACCENT) } }
		} else { pick_add("/", "/", "", IC_FOLDER, C_ACCENT) }
		return
	}
	cut := strings.last_index_byte(strings.trim_right(pk.dir, "/"), '/')
	up := cut < 0 ? "" : cut <= 2 ? pk.dir[:cut + 1] : pk.dir[:cut] // "C:/" and "/" keep their bar
	pick_add(up == pk.dir ? "" : up, T("(up one level)"), "", IC_UP, C_TEXT_DIM, seek = "..")
	infos, _ := os.read_all_directory_by_path(pk.dir, context.temp_allocator)
	slice.sort_by(infos, proc(a, b: os.File_Info) -> bool { return path_less(a.name, b.name) })
	for i in infos {
		if strings.has_prefix(i.name, ".") || strings.has_prefix(i.name, "$") { continue }
		full := strings.concatenate({strings.trim_right(pk.dir, "/"), "/", i.name}, context.temp_allocator)
		if i.type != .Directory && !(i.type == .Symlink && os.is_dir(full)) { continue }
		a_project := os.exists(strings.concatenate({full, "/project.nuvia"}, context.temp_allocator))
		pick_add(full, i.name, a_project ? T("Nuvia project") : "", a_project ? IC_NODE : IC_FOLDER, a_project ? C_OK : C_ACCENT)
	}
	for i in infos {
		if i.type != .Regular || !has_end(i.name, pk.ends) { continue }
		pick_add(strings.concatenate({strings.trim_right(pk.dir, "/"), "/", i.name}, context.temp_allocator), i.name, "", IC_FILE, C_TEXT)
	}
}

// ---------------- the window ----------------

// The chosen row is what was wanted; of the computer, it is a folder to go into.
@(private = "file")
pick_accept :: proc() {
	if pk.sel < 0 { return }
	value := pk.rows[pk.shown[pk.sel]].value
	if pk.mode == .Folder && !(has_end(value, pk.ends) && os.is_file(value)) { folder_open(strings.clone(value, context.temp_allocator)) } else { pick_answer(value) }
}

@(private = "file")
pick_answer :: proc(value: string) {
	engine.set_text(&pk.result, value)
	pk.ready, pk.mode = true, .None
}

// The keyboard is for this window while it is open. false = that key is for what is being written.
pick_key :: proc(sym: SDL.Keycode) -> bool {
	move :: proc(by: int) { if len(pk.shown) > 0 { pk.sel, pk.look = clamp(pk.sel + by, 0, len(pk.shown) - 1), true } }
	#partial switch sym {
	case .UP:       move(-1)
	case .DOWN:     move(1)
	case .PAGEUP:   move(-12)
	case .PAGEDOWN: move(12)
	case .ESCAPE:   pick_close()
	case .RETURN, .KP_ENTER: if pk.mode == .Folder && pk.sel < 0 && pk.dir != "" && pk.ends == nil { pick_answer(pk.dir) } else { pk.take = true }
	case: return false
	}
	return true
}

picker_window :: proc(ctx: ^mu.Context, w, h: i32) {
	if pk.mode == .None { return }
	cnt := mu.get_container(ctx, "Picker")
	if cnt.rect.w == 0 || pk.focus { cnt.rect = {(w - 640) / 2, max((h - 560) / 2, 20), 640, min(h - 40, 560)}; cnt.open = true; mu.bring_to_front(ctx, cnt) }
	if !mu.begin_window(ctx, "Picker", cnt.rect, {.NO_RESIZE, .NO_TITLE, .NO_SCROLL}) { pk.mode = .None; return }
	defer mu.end_window(ctx)
	mu.layout_row(ctx, {-1}, 32)
	c := mu.layout_next(ctx)
	mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Bold]), pk.title, {c.x + 6, c.y + 6}, mu_col(C_TEXT))
	mu.layout_row(ctx, {26, -1}, 28)
	c = mu.layout_next(ctx)
	mu.draw_icon(ctx, IC_SEARCH, {c.x + 4, c.y + 6, 16, 16}, mu_col(C_TEXT_DIM))
	if pk.focus && ctx.mouse_pressed_bits == {} { mu.set_focus(ctx, mu.get_id(ctx, uintptr(raw_data(pk.filter[:])))); pk.focus = false } // not in the frame of the click: it would lose it at once
	if .CHANGE in tbox(ctx, pk.filter[:], &pk.filter_len) { rows_sift() }
	if pk.take { pk.take = false; pick_accept() } // now that what was written is in the box
	if pk.mode == .None { return }
	if pk.mode == .Folder {
		mu.layout_row(ctx, {-1}, 24)
		mu.label(ctx, pk.dir == "" ? T("This computer") : pk.dir)
	}

	mu.layout_row(ctx, {-1}, -44)
	l := long_begin(ctx, "picker_list", len(pk.shown), 28)
	for i in l.first ..< l.last {
		r := pk.rows[pk.shown[i]]
		row_draw(ctx, long_row(l, i), r.icon, r.tint, r.label, r.more, i == pk.sel, i == l.over, pk.filter_len == 0 ? r.indent : 0, file = pk.mode == .List ? r.value : "")
		if pk.mode == .List && is_picture(r.value) { ui_tip(&ed.ui, mu.get_id(ctx, r.value), long_row(l, i), i == l.over, "", r.value) }
	}
	if pk.look && pk.sel >= 0 { long_show(ctx, l, pk.sel) }
	pk.look = false
	empty := len(pk.rows) == 0 || (len(pk.rows) == 1 && pk.rows[0].value == "") // there is nothing to choose
	if say := empty && pk.nothing != "" ? pk.nothing : len(pk.shown) == 0 ? T("No results.") : ""; say != "" { mu.layout_row(ctx, {-1}, 40); mu.label(ctx, say) }
	if long_pressed(ctx, l) {
		pk.sel = l.over
		pk.take = clicked_twice(uintptr(l.id) + uintptr(l.over)) || pk.mode == .Folder // in the next frame: those rows are still being drawn
	}
	long_end(ctx)

	mu.layout_row(ctx, {-190, 90, 90}, 32)
	c = mu.layout_next(ctx)
	chosen := pk.sel >= 0 ? pk.rows[pk.shown[pk.sel]].value : ""
	hint := pk.mode == .Folder && pk.ends == nil ? T("Open a folder, then press Choose to use it.") : chosen != "" ? chosen : T("Double-click one, or select it and press Choose.")
	small := mu.Font(&ed.ui.fonts[.Small])
	mu.draw_text(ctx, small, fit_text(small, hint, c.w - 8), {c.x + 4, c.y + 9}, mu_col(C_TEXT_DIM))
	if .SUBMIT in mu.button(ctx, T("Choose")) { if pk.mode != .Folder || pk.ends != nil { pick_accept() } else if pk.dir != "" { pick_answer(pk.dir) } }
	if .SUBMIT in mu.button(ctx, T("Cancel")) { pick_close() }
}
