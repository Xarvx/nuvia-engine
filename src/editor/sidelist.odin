package editor

// Side lists of the Script and Languages tabs (project scripts + outline of the open one / translation files),
// and the quick scene chips next to the section tabs (switch scenes, "+" creates a new one).

import "core:fmt"
import "core:path/filepath"
import "core:strings"
import mu "vendor:microui"
import "../engine"

SIDE_W :: 236

// Does the current tab show a side list? Its width comes off the viewport.
side_visible :: proc() -> bool { return ed.tab == .Script || ed.tab == .Text }

list_row :: proc(ctx: ^mu.Context, id_s: string, icon: mu.Icon, tint: [4]u8, label: string, selected: bool, dim := false, mark := "") -> bool {
	mu.layout_row(ctx, {-1}, 26)
	r := mu.layout_next(ctx)
	id := mu.get_id(ctx, id_s)
	mu.update_control(ctx, id, r, {})
	hov := ctx.hover_id == id
	if selected { mu_fill_round(ctx, r, 4, mu_col(C_ACCENT_BG)) } else if hov { mu_fill_round(ctx, r, 4, mu_col({40, 45, 58, 255})) }
	if hov { ed.cursor = .Hand }
	mu.draw_icon(ctx, icon, {r.x + 6, r.y + 5, 16, 16}, mu_col(tint))
	mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Sans]), label, {r.x + 28, r.y + 4}, mu_col(dim ? C_TEXT_DIM : C_TEXT))
	if mark != "" { mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Sans]), mark, {r.x + r.w - 20, r.y + 4}, mu_col(C_WARN)) }
	return ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == id
}

side_header :: proc(ctx: ^mu.Context, title: string, plus_tip: string) -> bool {
	mu.layout_row(ctx, {-34, 30}, 30)
	r := mu.layout_next(ctx)
	mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Bold]), title, {r.x + 4, r.y + 6}, mu_col(C_TEXT_DIM))
	return plus_tip != "" && icon_button(ctx, IC_PLUS, plus_tip)
}

side_list_window :: proc(ctx: ^mu.Context, h: i32) {
	if !side_visible() { return }
	r := mu.Rect{left_w, MENU_H + TAB_H, SIDE_W, h - MENU_H - TAB_H - console_h}
	if !panel_window(ctx, "SideList", r, {.NO_TITLE, .NO_SCROLL}) { return }
	defer mu.end_window(ctx)
	body_h := r.h - 16
	if ed.tab == .Text {
		if side_header(ctx, T("LANGUAGE FILES"), T("New language file...")) { open_name_dialog(.New_Lang, dir = "lang") }
		if !tr.scanned { tr_scan(); tr_load(0) }
		mu.layout_row(ctx, {-1}, body_h - 40)
		mu.begin_panel(ctx, "side_lang")
		if len(tr.files) == 0 {
			mu.layout_row(ctx, {-1}, 60)
			mu.label(ctx, T("No translation file yet."))
		}
		for f, i in tr.files {
			if list_row(ctx, f, IC_GLOBE, {120, 220, 170, 255}, filepath.base(f), i == tr.cur, false, i == tr.cur && tr.dirty ? "*" : "") && i != tr.cur {
				tr_save(); tr_load(i)
			}
		}
		mu.end_panel(ctx)
		return
	}
	// ---- Script tab: every script of the project, then the outline of the open one
	if side_header(ctx, T("SCRIPTS"), T("New script...")) { open_name_dialog(.New_Script, dir = "") }
	mu.layout_row(ctx, {-1}, 28)
	mu.textbox(ctx, ed.side_filter[:], &ed.side_filter_len)
	if ed.side_filter_len == 0 && ctx.focus_id == 0 {
		fr := ctx.last_rect
		mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Sans]), T("Filter scripts..."), {fr.x + 8, fr.y + 5}, mu_col(C_TEXT_DIM))
	}
	q := strings.to_lower(string(ed.side_filter[:ed.side_filter_len]), context.temp_allocator)
	top_h := (body_h - 70) * 55 / 100
	mu.layout_row(ctx, {-1}, top_h)
	mu.begin_panel(ctx, "side_scripts")
	for f in ed.files {
		if !strings.has_suffix(f, ".ks") { continue }
		if q != "" && !strings.contains(strings.to_lower(f, context.temp_allocator), q) { continue }
		d := find_doc(f)
		cur := ed.doc != nil && ed.doc.path == f
		if list_row(ctx, f, IC_SCRIPT, {240, 200, 110, 255}, filepath.base(f), cur, false, d != nil && d.dirty ? "*" : "") { open_script(f) }
	}
	mu.end_panel(ctx)
	mu.layout_row(ctx, {-1}, 28)
	hr := mu.layout_next(ctx)
	mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Bold]), T("OUTLINE"), {hr.x + 4, hr.y + 6}, mu_col(C_TEXT_DIM))
	mu.layout_row(ctx, {-1}, -1)
	mu.begin_panel(ctx, "side_outline")
	if d := ed.doc; d != nil {
		for l, y in d.lines {
			t := strings.trim_space(string(l[:]))
			ic := mu.Icon.NONE
			tint := C_TEXT
			label := ""
			switch {
			case strings.has_prefix(t, "func "):   ic, tint, label = IC_CODE, {97, 175, 239, 255}, strings.trim_suffix(t[5:], ":")
			case strings.has_prefix(t, "signal "): ic, tint, label = IC_SIGNAL, {229, 192, 123, 255}, t[7:]
			case strings.has_prefix(t, "const "):  ic, tint, label = IC_LOCK, {209, 154, 102, 255}, t[6:]
			case strings.has_prefix(t, "var ") && len(l) > 3 && l[0] != ' ' && l[0] != '\t': ic, tint, label = IC_SLIDERS, {152, 195, 121, 255}, t[4:]
			case: continue
			}
			if i := strings.index_byte(label, '='); i >= 0 { label = strings.trim_space(label[:i]) }
			if list_row(ctx, fmt.tprintf("o%d", y), ic, tint, label, d.cy == y) { goto_line(d, y) }
		}
	} else {
		mu.layout_row(ctx, {-1}, 40)
		mu.label(ctx, T("Open a script to see its functions."))
	}
	mu.end_panel(ctx)
}

// ---------------- scene chips (in the tab bar) ----------------

scene_remember :: proc(path: string) {
	for s in ed.scene_tabs { if s == path { return } }
	append(&ed.scene_tabs, strings.clone(path))
	if len(ed.scene_tabs) > 8 { delete(ed.scene_tabs[0]); ordered_remove(&ed.scene_tabs, 0) }
}

scene_chips :: proc(ctx: ^mu.Context, area: mu.Rect) {
	x := area.x + 6
	// drop scenes that no longer exist
	for i := len(ed.scene_tabs) - 1; i >= 0; i -= 1 {
		found := false
		for f in ed.files { if f == ed.scene_tabs[i] { found = true; break } }
		if !found && ed.scene_tabs[i] != ed.scene_path { ordered_remove(&ed.scene_tabs, i) }
	}
	closing := -1
	for s, i in ed.scene_tabs {
		name := strings.trim_suffix(filepath.base(s), ".nscn")
		w := text_width(&ed.ui, &ed.ui.fonts[.Sans], name) + 52
		if x + w > area.x + area.w - 36 { break }
		r := mu.Rect{x, area.y + 3, w, area.h - 6}
		id := mu.get_id(ctx, fmt.tprintf("chip%s", s))
		xr := mu.Rect{r.x + r.w - 22, r.y + 5, 16, r.h - 10}
		xid := mu.get_id(ctx, fmt.tprintf("chipx%s", s))
		mu.update_control(ctx, id, r, {})
		mu.update_control(ctx, xid, xr, {})
		cur := s == ed.scene_path
		hov := ctx.hover_id == id || ctx.hover_id == xid
		mu_fill_round(ctx, r, 5, mu_col(cur ? C_ACCENT_BG : (hov ? [4]u8{40, 45, 58, 255} : [4]u8{28, 31, 40, 255})))
		mu.draw_icon(ctx, IC_SCENE, {r.x + 8, r.y + (r.h - 16) / 2, 16, 16}, mu_col(cur ? [4]u8{140, 190, 255, 255} : C_TEXT_DIM))
		mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Sans]), cur && ed.dirty ? fmt.tprintf("%s *", name) : name, {r.x + 30, r.y + (r.h - 18) / 2}, mu_col(cur ? C_TEXT : C_TEXT_DIM))
		if len(ed.scene_tabs) > 1 && (hov || cur) { mu.draw_icon(ctx, IC_CLOSE, {xr.x, xr.y, 16, 16}, mu_col(ctx.hover_id == xid ? C_TEXT : C_TEXT_DIM)) }
		if ctx.hover_id == xid { ed.cursor = .Hand } else if ctx.hover_id == id { ed.cursor = .Hand }
		if ctx.mouse_pressed_bits == {.LEFT} {
			if ctx.hover_id == xid && len(ed.scene_tabs) > 1 { closing = i } else if ctx.hover_id == id && !cur { ed.tab = .Scene; request_open(s) }
		}
		x += w + 4
	}
	if closing >= 0 { delete(ed.scene_tabs[closing]); ordered_remove(&ed.scene_tabs, closing) }
	// "+": a new scene without going through the file panel
	pr := mu.Rect{x, area.y + 3, 30, area.h - 6}
	pid := mu.get_id(ctx, "chip_plus")
	mu.update_control(ctx, pid, pr, {})
	hov := ctx.hover_id == pid
	if hov { mu_fill_round(ctx, pr, 5, mu_col({52, 58, 74, 255})); ed.cursor = .Hand }
	mu.draw_icon(ctx, IC_PLUS, {pr.x + 7, pr.y + (pr.h - 16) / 2, 16, 16}, mu_col(C_TEXT))
	ui_tip(&ed.ui, pid, pr, hov, T("New scene"))
	if ctx.mouse_pressed_bits == {.LEFT} && hov { open_name_dialog(.New_Scene, dir = parent_dir(ed.scene_path)) }
	_ = engine.g
}
