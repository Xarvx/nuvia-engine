package editor

// Visual picker: choose a project file (by type), a node of the open scene, or a folder of the computer, instead of
// typing a full path. Immediate style: a field calls `pick_file(token, ...)`; later frames it asks `pick_take(token)`
// for the answer. Every path field keeps its text box, so typing a path by hand still works.

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import mu "vendor:microui"
import "../engine"

Pick_Mode :: enum { None, File, Node, Folder, Name }

Picker :: struct {
	mode:      Pick_Mode,
	token:     string,
	title:     string,
	exts:      [dynamic]string, // File: allowed extensions (".png"); empty = every file. Name: what there is to choose
	filter:    [64]u8, filter_len: int,
	dir:       string, // Folder: absolute folder being listed ("" = the drives / roots)
	from:      ^Node,  // Node: the answer is a path relative to this node
	cur:       string, // what the field holds now (highlighted)
	sel:       string,
	result:    string,
	ready:     bool,
	focus:     bool,
	click_id:  string,
	click_ms:  u64,
	none_ok:   bool,   // offer "(none)"
}

pk: Picker

pick_begin :: proc(mode: Pick_Mode, token, title, current: string) {
	pk.mode, pk.title, pk.cur, pk.sel = mode, strings.clone(title), strings.clone(current), ""
	pk.token = strings.clone(token)
	pk.ready, pk.focus = false, true
	pk.filter_len = 0
	pk.none_ok = true
	clear(&pk.exts)
	mn.pick_open = false
}

pick_file :: proc(token, title: string, exts: []string, current := "") {
	pick_begin(.File, token, title, current)
	for e in exts { append(&pk.exts, e) }
}

pick_node :: proc(token, title: string, from: ^Node, current := "") {
	pick_begin(.Node, token, title, current)
	pk.from = from
}

// One of a list of names, such as the bones of a model.
pick_name :: proc(token, title: string, names: []string, current := "") {
	pick_begin(.Name, token, title, current)
	for s in names { append(&pk.exts, strings.clone(s)) }
}

pick_folder :: proc(token, title: string, start := "") {
	pick_begin(.Folder, token, title, start)
	pk.none_ok = false
	d := start
	if d == "" || !os.exists(d) { d = home_dir() }
	pk.dir = strings.clone(d)
}

// The answer for `token` once the user chose something (only once).
pick_take :: proc(token: string) -> (string, bool) {
	if pk.ready && pk.token == token {
		pk.ready = false
		pk.token = ""
		return pk.result, true
	}
	return "", false
}

pick_finish :: proc(value: string) {
	pk.result = strings.clone(value, context.temp_allocator)
	pk.result = strings.clone(pk.result)
	pk.ready = true
	pk.mode = .None
}

// Path of `to` as seen from `from` ("Body", "../Floor", "Player/Hand").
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

// A row of the picker list; returns (clicked, double clicked).
pk_row :: proc(ctx: ^mu.Context, id_s: string, icon: mu.Icon, tint: [4]u8, label, right: string, selected: bool, indent: i32 = 0) -> (clicked, dbl: bool) {
	mu.layout_row(ctx, {-1}, 28)
	r := mu.layout_next(ctx)
	id := mu.get_id(ctx, id_s)
	mu.update_control(ctx, id, r, {})
	hov := ctx.hover_id == id
	if selected { mu_fill_round(ctx, r, 4, mu_col(C_ACCENT_BG)) } else if hov { mu_fill_round(ctx, r, 4, mu_col({40, 45, 58, 255})) }
	if hov { ed.cursor = .Hand }
	mu.draw_icon(ctx, icon, {r.x + 8 + indent, r.y + 6, 16, 16}, mu_col(tint))
	mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Sans]), label, {r.x + 32 + indent, r.y + 5}, mu_col(C_TEXT))
	if right != "" {
		w := text_width(&ed.ui, &ed.ui.fonts[.Small], right)
		mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Small]), right, {r.x + r.w - w - 10, r.y + 7}, mu_col(C_TEXT_DIM))
	}
	if ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == id {
		now := sdl_ticks()
		clicked = true
		if pk.click_id == id_s && now - pk.click_ms < 450 { dbl = true }
		pk.click_id, pk.click_ms = id_s, now
	}
	return
}

pick_roots :: proc() -> []string {
	out := make([dynamic]string, context.temp_allocator)
	when ODIN_OS == .Windows {
		for c in 'C' ..= 'Z' {
			p := fmt.tprintf("%c:/", c)
			if os.exists(p) { append(&out, p) }
		}
	} else { append(&out, "/") }
	return out[:]
}

picker_window :: proc(ctx: ^mu.Context, w, h: i32) {
	if pk.mode == .None { return }
	title := pk.title
	cnt := mu.get_container(ctx, "Picker")
	if cnt.rect.w == 0 || !cnt.open { cnt.rect = {(w - 640) / 2, max((h - 560) / 2, 20), 640, min(h - 40, 560)}; cnt.open = true }
	if mu.begin_window(ctx, "Picker", cnt.rect, {.NO_RESIZE, .NO_TITLE}) {
		mu.layout_row(ctx, {-1}, 32)
		hr := mu.layout_next(ctx)
		mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Bold]), title, {hr.x + 6, hr.y + 6}, mu_col(C_TEXT))
		mu.layout_row(ctx, {26, -1}, 28)
		sr := mu.layout_next(ctx)
		mu.draw_icon(ctx, IC_SEARCH, {sr.x + 4, sr.y + 6, 16, 16}, mu_col(C_TEXT_DIM))
		if pk.focus { mu.set_focus(ctx, ctx.last_id); pk.focus = false }
		tbox(ctx, pk.filter[:], &pk.filter_len)
		q := strings.to_lower(string(pk.filter[:pk.filter_len]), context.temp_allocator)

		bottom: i32 = 44
		mu.layout_row(ctx, {-1}, -bottom)
		mu.begin_panel(ctx, "picker_list")
		confirm := ""
		do_confirm := false
		switch pk.mode {
		case .File:
			if pk.none_ok {
				if c, d := pk_row(ctx, "(none)", IC_CLOSE, C_TEXT_DIM, T("(none)"), "", pk.cur == ""); c { pk.sel = ""; if d { confirm, do_confirm = "", true } }
			}
			shown := 0
			for f in ed.files {
				ok := len(pk.exts) == 0
				for e in pk.exts { if strings.has_suffix(strings.to_lower(f, context.temp_allocator), e) { ok = true; break } }
				if !ok || (q != "" && !strings.contains(strings.to_lower(f, context.temp_allocator), q)) { continue }
				shown += 1
				ic, col := file_icon(f)
				if c, d := pk_row(ctx, f, ic, col, filepath.base(f), parent_dir(f), pk.sel == f || (pk.sel == "" && pk.cur == f)); c { pk.sel = strings.clone(f); if d { confirm, do_confirm = f, true } }
			}
			if shown == 0 {
				mu.layout_row(ctx, {-1}, 60)
				mu.label(ctx, T("No matching files in this project."))
			}
		case .Node:
			root := scene_root()
			if root == nil { mu.layout_row(ctx, {-1}, 40); mu.label(ctx, T("No scene open")) } else {
				if pk.none_ok {
					if c, d := pk_row(ctx, "(none)", IC_CLOSE, C_TEXT_DIM, T("(none)"), "", pk.cur == ""); c { pk.sel = ""; if d { confirm, do_confirm = "", true } }
				}
				walk :: proc(ctx: ^mu.Context, n: ^Node, depth: i32, q: string, confirm: ^string, do_confirm: ^bool) {
					rel := node_rel_path(pk.from, n)
					if q == "" || strings.contains(strings.to_lower(n.name, context.temp_allocator), q) {
						ic, col := kind_icon(n.kind)
						label := n.name
						if n == pk.from { label = fmt.tprintf("%s  (%s)", n.name, T("this node")) }
						sel := pk.sel == rel || (pk.sel == "" && pk.cur == rel)
						if c, d := pk_row(ctx, rel, ic, col, label, engine.NODE_KIND_NAMES[n.kind], sel, q == "" ? depth * 16 : 0); c {
							pk.sel = strings.clone(rel)
							if d { confirm^, do_confirm^ = rel, true }
						}
					}
					for c in n.children { if !c.freed { walk(ctx, c, depth + 1, q, confirm, do_confirm) } }
				}
				walk(ctx, root, 0, q, &confirm, &do_confirm)
			}
		case .Name:
			if pk.none_ok {
				if c, d := pk_row(ctx, "(none)", IC_CLOSE, C_TEXT_DIM, T("(none)"), "", pk.cur == ""); c { pk.sel = ""; if d { confirm, do_confirm = "", true } }
			}
			for s in pk.exts {
				if q != "" && !strings.contains(strings.to_lower(s, context.temp_allocator), q) { continue }
				if c, d := pk_row(ctx, s, IC_NODE, C_ACCENT, s, "", pk.sel == s || (pk.sel == "" && pk.cur == s)); c { pk.sel = s; if d { confirm, do_confirm = s, true } }
			}
		case .Folder:
			mu.layout_row(ctx, {-1}, 24)
			mu.label(ctx, pk.dir == "" ? T("This computer") : pk.dir)
			if pk.dir == "" {
				for r in pick_roots() {
					if c, _ := pk_row(ctx, r, IC_FOLDER, C_ACCENT, r, "", false); c { pk.dir = strings.clone(r) }
				}
			} else {
				if c, _ := pk_row(ctx, "..", IC_UP, C_TEXT_DIM, T("(up one level)"), "", false); c {
					parent := filepath.dir(pk.dir)
					parent = engine.normalize_path(parent)
					pk.dir = (parent == pk.dir || parent == "." || len(pk.dir) <= 3) ? "" : strings.clone(parent)
				}
				infos, err := os.read_all_directory_by_path(pk.dir, context.temp_allocator)
				if err == nil {
					names := make([dynamic]string, context.temp_allocator)
					for i in infos { if i.type == .Directory && !strings.has_prefix(i.name, ".") { append(&names, i.name) } }
					slice.sort_by(names[:], proc(a, b: string) -> bool { return strings.to_lower(a, context.temp_allocator) < strings.to_lower(b, context.temp_allocator) })
					for nm in names {
						if q != "" && !strings.contains(strings.to_lower(nm, context.temp_allocator), q) { continue }
						full := strings.concatenate({strings.trim_suffix(pk.dir, "/"), "/", nm}, context.temp_allocator)
						has_proj := os.exists(strings.concatenate({full, "/project.nuvia"}, context.temp_allocator))
						if c, _ := pk_row(ctx, nm, has_proj ? IC_NODE : IC_FOLDER, has_proj ? C_OK : C_ACCENT, nm, has_proj ? T("Nuvia project") : "", false); c { pk.dir = strings.clone(full) }
					}
				}
			}
		case .None:
		}
		mu.end_panel(ctx)

		mu.layout_row(ctx, {-190, 90, 90}, 32)
		hint := ""
		switch pk.mode {
		case .File:   hint = pk.sel != "" ? pk.sel : T("Double-click a file, or select it and press Choose.")
		case .Node:   hint = pk.sel != "" ? pk.sel : T("Double-click a node, or select it and press Choose.")
		case .Name:   hint = pk.sel != "" ? pk.sel : T("Double-click a name, or select it and press Choose.")
		case .Folder: hint = T("Open a folder, then press Choose to use it.")
		case .None:
		}
		hr2 := mu.layout_next(ctx)
		mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Small]), hint, {hr2.x + 4, hr2.y + 9}, mu_col(C_TEXT_DIM))
		can := pk.mode == .Folder ? pk.dir != "" : (pk.sel != "" || (pk.none_ok && false))
		if .SUBMIT in mu.button(ctx, T("Choose")) && can {
			if pk.mode == .Folder { confirm, do_confirm = pk.dir, true } else { confirm, do_confirm = pk.sel, true }
		}
		if .SUBMIT in mu.button(ctx, T("Cancel")) { pk.mode = .None }
		if do_confirm { pick_finish(confirm) }
		mu.end_window(ctx)
	}
	if !cnt.open { pk.mode = .None }
}

// "label  [ path text box ] [...]": the usual path field plus the button that opens the visual picker.
// Returns {.SUBMIT} when a path was entered with Enter or chosen in the picker (the text box then holds it).
picker_field :: proc(ctx: ^mu.Context, label: string, buf: []u8, len_: ^int, mode: Pick_Mode, title: string, exts: []string, from: ^Node = nil, label_w: i32 = LABEL_W) -> mu.Result_Set {
	mu.layout_row(ctx, {label_w, -40, 30}, 26)
	mu.label(ctx, label)
	res := tbox(ctx, buf, len_)
	token := fmt.tprintf("%v", ctx.last_id)
	if icon_button(ctx, mode == .Node || mode == .Name ? IC_NODE : (mode == .Folder ? IC_FOLDER_OPEN : IC_FOLDER_OPEN), T("Choose from a list..."), false, C_TEXT) {
		cur := string(buf[:len_^])
		switch mode {
		case .File:   pick_file(token, title, exts, cur)
		case .Node:   pick_node(token, title, from, cur)
		case .Folder: pick_folder(token, title, cur)
		case .Name:   pick_name(token, title, exts, cur)
		case .None:
		}
	}
	if v, ok := pick_take(token); ok { set_buf(buf, len_, v); res += {.SUBMIT} }
	return res
}
