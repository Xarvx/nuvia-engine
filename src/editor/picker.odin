package editor

import "core:os"
import "core:slice"
import "core:strings"
import mu "vendor:microui"
import SDL "vendor:sdl2"
import "../engine"
import "../uni"

// The window to choose from a list: a file of the project, a node of the scene, a name, or a folder of the computer. Who wants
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
	sel:    int,    // of `rows`; -1 = none
	dir:    string, // .Folder: the one that is open; "" = the computer
	filter: [64]u8, filter_len: int,
	result: string,
	ready:  bool,   // the answer waits for who asked
	focus:  bool,
	look:   bool,   // the chosen row has to be seen
	take:   int,    // the row to take once all of them are drawn, plus one; 0 = none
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

// The answer for `token`, once, when there is one.
pick_take :: proc(token: string) -> (value: string, ok: bool) {
	if !pk.ready || pk.token != token { return }
	pk.ready = false
	return strings.clone(pk.result, context.temp_allocator), true
}

pick_close :: proc() { pk.mode = .None }

@(private = "file")
pick_begin :: proc(mode: Pick_Mode, token, title, nothing: string, none: bool) {
	pk.mode, pk.ready, pk.focus, pk.filter_len = mode, false, true, 0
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
	clear(&pk.rows)
	pk.sel = -1
}

@(private = "file")
pick_add :: proc(value, label, more: string, icon: mu.Icon, tint: [4]u8, indent: i32 = 0, seek := "") {
	append(&pk.rows, Choice{strings.clone(value), strings.clone(label), strings.clone(more), strings.clone(seek != "" ? seek : label), icon, tint, indent})
}

// The one there is now is the chosen one.
@(private = "file")
pick_start :: proc(current: string) {
	for r, i in pk.rows { if r.value == current { pk.sel = i; break } }
	pk.look = true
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
	pk.filter_len, pk.look = 0, true
	rows_clear()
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
}

// ---------------- the window ----------------

@(private = "file")
matches :: proc(r: Choice) -> bool {
	return uni.has(r.seek, string(pk.filter[:pk.filter_len]))
}

// The row is what was wanted; in a folder, to go in.
@(private = "file")
pick_accept :: proc(i: int) {
	if i < 0 || i >= len(pk.rows) { return }
	if pk.mode == .Folder { folder_open(strings.clone(pk.rows[i].value, context.temp_allocator)); return }
	pick_answer(pk.rows[i].value)
}

@(private = "file")
pick_answer :: proc(value: string) {
	engine.set_text(&pk.result, value)
	pk.ready, pk.mode = true, .None
}

@(private = "file")
pick_move :: proc(by: int) {
	step, left := by < 0 ? -1 : 1, abs(by)
	for i := pk.sel + step; i >= 0 && i < len(pk.rows) && left > 0; i += step {
		if matches(pk.rows[i]) { pk.sel = i; left -= 1 }
	}
	pk.look = true
}

// The keyboard is for this window while it is open. false = that key is for what is being written.
pick_key :: proc(sym: SDL.Keycode) -> bool {
	#partial switch sym {
	case .UP:       pick_move(-1)
	case .DOWN:     pick_move(1)
	case .PAGEUP:   pick_move(-12)
	case .PAGEDOWN: pick_move(12)
	case .ESCAPE:   pick_close()
	case .RETURN, .KP_ENTER: if pk.mode == .Folder && pk.sel < 0 { pick_answer(pk.dir) } else { pick_accept(pk.sel) }
	case: return false
	}
	return true
}

@(private = "file")
choice_draw :: proc(ctx: ^mu.Context, i: int, r: Choice) {
	mu.push_id(ctx, uintptr(i))
	defer mu.pop_id(ctx)
	mu.layout_row(ctx, {-1}, ROW_H)
	c := mu.layout_next(ctx)
	id := mu.get_id(ctx, "row")
	mu.update_control(ctx, id, c, {})
	hov := ctx.hover_id == id
	if i == pk.sel { mu_fill_round(ctx, c, 4, mu_col(C_ACCENT_BG)) } else if hov { mu_fill_round(ctx, c, 4, mu_col({40, 45, 58, 255})) }
	if hov { ed.cursor = .Hand }
	indent := pk.filter_len == 0 ? r.indent : 0
	small := &ed.ui.fonts[.Small]
	w := r.more == "" ? 0 : text_width(&ed.ui, small, r.more)
	mu.draw_icon(ctx, r.icon, {c.x + 8 + indent, c.y + 6, 16, 16}, mu_col(r.tint))
	mu.push_clip_rect(ctx, {c.x, c.y, c.w - w - 20, c.h})
	mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Sans]), r.label, {c.x + 32 + indent, c.y + 5}, mu_col(C_TEXT))
	mu.pop_clip_rect(ctx)
	mu.draw_text(ctx, mu.Font(small), r.more, {c.x + c.w - w - 10, c.y + 7}, mu_col(C_TEXT_DIM))
	if ctx.mouse_pressed_bits != {.LEFT} || ctx.focus_id != id { return }
	pk.sel = i
	if clicked_twice(uintptr(id)) || pk.mode == .Folder { pk.take = i + 1 }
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
	if .CHANGE in tbox(ctx, pk.filter[:], &pk.filter_len) && (pk.sel < 0 || !matches(pk.rows[pk.sel])) { pk.sel = -1; pick_move(1) }
	if pk.mode == .Folder {
		mu.layout_row(ctx, {-1}, 24)
		mu.label(ctx, pk.dir == "" ? T("This computer") : pk.dir)
	}

	mu.layout_row(ctx, {-1}, -44)
	mu.begin_panel(ctx, "picker_list")
	list := mu.get_current_container(ctx)
	y, seen: i32
	for r, i in pk.rows {
		if !matches(r) { continue }
		if i == pk.sel && pk.look { // where it can be seen, when it was not
			pk.look = false
			if y < list.scroll.y { list.scroll.y = y } else if y + ROW_H > list.scroll.y + list.body.h - 10 { list.scroll.y = y + ROW_H - list.body.h + 10 }
		}
		choice_draw(ctx, i, r)
		y += ROW_H + ctx.style.spacing
		seen += 1
	}
	if (seen == 0 || (seen == 1 && len(pk.rows) == 1 && pk.rows[0].value == "")) && pk.nothing != "" { mu.layout_row(ctx, {-1}, 60); mu.label(ctx, pk.nothing) }
	mu.end_panel(ctx)

	mu.layout_row(ctx, {-190, 90, 90}, 32)
	c = mu.layout_next(ctx)
	hint := pk.mode == .Folder ? T("Open a folder, then press Choose to use it.") : pk.sel >= 0 && pk.rows[pk.sel].value != "" ? pk.rows[pk.sel].value : T("Double-click one, or select it and press Choose.")
	mu.push_clip_rect(ctx, c)
	mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Small]), hint, {c.x + 4, c.y + 9}, mu_col(C_TEXT_DIM))
	mu.pop_clip_rect(ctx)
	if .SUBMIT in mu.button(ctx, T("Choose")) { if pk.mode == .Folder { if pk.dir != "" { pick_answer(pk.dir) } } else { pick_accept(pk.sel) } }
	if .SUBMIT in mu.button(ctx, T("Cancel")) { pick_close() }
	if pk.take > 0 { pick_accept(pk.take - 1) }
	pk.take = 0
}
