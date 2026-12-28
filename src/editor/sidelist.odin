package editor

// The list at the left of the Script tab: the scripts of the project and the outline of the open one (the one of the Languages
// tab is in texts_panel.odin). And the quick scene chips next to the section tabs (switch scenes, "+" creates a new one).

import "core:fmt"
import "core:path/filepath"
import "core:strings"
import mu "vendor:microui"
import "../engine"
import "../uni"

SIDE_W :: 236

// Does the current tab show a side list? Its width comes off the viewport.
side_visible :: proc() -> bool { return ed.tab == .Script || ed.tab == .Text }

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
	if ed.tab == .Text { texts_side(ctx, body_h); return }
	// ---- Script tab: every script of the project, then the outline of the open one
	if side_header(ctx, T("SCRIPTS"), T("New script...")) { open_name_dialog(.New_Script, dir = "") }
	mu.layout_row(ctx, {-1}, 28)
	tbox(ctx, ed.side_filter[:], &ed.side_filter_len, T("Filter scripts..."))
	q := string(ed.side_filter[:ed.side_filter_len])
	top_h := (body_h - 70) * 55 / 100
	scripts := make([dynamic]string, context.temp_allocator)
	for f in ed.files { if strings.has_suffix(f, ".ks") && uni.has(f, q) { append(&scripts, f) } }
	@(static) seen: ^Doc // the one that was open in the frame before
	mu.layout_row(ctx, {-1}, top_h)
	l := long_begin(ctx, "side_scripts", len(scripts), 26)
	for i in l.first ..< l.last {
		d := find_doc(scripts[i])
		row_draw(ctx, long_row(l, i), IC_SCRIPT, {240, 200, 110, 255}, base_name(scripts[i]), "", d != nil && d == ed.doc, i == l.over)
		if d != nil && doc_dirty(d) { row_unsaved(ctx, long_row(l, i)) }
	}
	if ed.doc != seen && ed.doc != nil { for f, i in scripts { if f == ed.doc.path { long_show(ctx, l, i) } } }
	seen = ed.doc
	if l.over >= 0 {
		if long_pressed(ctx, l) { open_script(scripts[l.over]) }
		if right_clicked(ctx, l.id) { open_ctx(.File, nil, scripts[l.over]) }
	}
	long_end(ctx)

	mu.layout_row(ctx, {-1}, 28)
	hr := mu.layout_next(ctx)
	mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Bold]), T("OUTLINE"), {hr.x + 4, hr.y + 6}, mu_col(C_TEXT_DIM))
	mu.layout_row(ctx, {-1}, -1)
	decls := make([dynamic]Decl, context.temp_allocator)
	if ed.doc != nil { for x in doc_decls(ed.doc) { if !x.inside { append(&decls, x) } } }
	l = long_begin(ctx, "side_outline", len(decls), 26)
	if d := ed.doc; d != nil {
		f, inside := func_at(d, d.cy) // where the cursor is
		@(static) at: int
		for i in l.first ..< l.last {
			icon, tint := decl_icon(decls[i].kind)
			row_draw(ctx, long_row(l, i), icon, tint, decl_label(decls[i]), "", inside && decls[i].line == f.line, i == l.over)
		}
		if inside && at != f.line { at = f.line; for x, i in decls { if x.line == at { long_show(ctx, l, i) } } }
		if long_pressed(ctx, l) { goto_line(d, decls[l.over].line) }
	} else {
		mu.layout_row(ctx, {-1}, 40)
		mu.label(ctx, T("Open a script to see its functions."))
	}
	long_end(ctx)
}

// What is in that row has changes that are not saved.
row_unsaved :: proc(ctx: ^mu.Context, r: mu.Rect) { mu.draw_text(ctx, ctx.style.font, "*", {r.x + r.w - 16, r.y + 5}, mu_col(C_WARN)) }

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
		if !file_there(ed.scene_tabs[i]) && ed.scene_tabs[i] != ed.scene_path { delete(ed.scene_tabs[i]); ordered_remove(&ed.scene_tabs, i) }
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
		mu_fill_round(ctx, r, 5, mu_col(cur ? C_ACCENT_BG : (hov ? C_OVER : [4]u8{28, 31, 40, 255})))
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
