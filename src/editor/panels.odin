package editor

import "core:fmt"
import "core:strings"
import mu "vendor:microui"
import "../engine"

MENU_H    :: 38
// panel sizes (UI units): recomputed every frame from the window size
left_w:    i32 = 280
right_w:   i32 = 340
console_h: i32 = 190
TAB_H     :: 38
LABEL_W   :: 104 // inspector label column (translations are longer than English)

build_ui :: proc(w, h: i32) {
	ctx := &ed.ui.ctx
	tree_h := layout_compute(w, h)
	vw := w - left_w - right_w

	if panel_window(ctx, "Tabs", {left_w, MENU_H, vw, TAB_H}, {.NO_TITLE, .NO_SCROLL}) {
		tabs_bar(ctx, vw)
		mu.end_window(ctx)
	}
	if panel_window(ctx, "Toolbar", {0, 0, w, MENU_H}, {.NO_TITLE, .NO_SCROLL}) {
		toolbar(ctx, w)
		mu.end_window(ctx)
	}
	if panel_window(ctx, "SCENE", {0, MENU_H, left_w, tree_h}, {}, true) {
		scene_panel(ctx)
		mu.end_window(ctx)
	}
	if panel_window(ctx, "FILES", {0, MENU_H + tree_h, left_w, h - MENU_H - tree_h}, {}, true) {
		files_panel(ctx)
		mu.end_window(ctx)
	}
	if panel_window(ctx, "INSPECTOR", {w - right_w, MENU_H, right_w, h - MENU_H}, {}, true) {
		inspector_panel(ctx)
		mu.end_window(ctx)
	}
	if panel_window(ctx, "CONSOLE", {left_w, h - console_h, vw, console_h}, {}, true) {
		console_panel(ctx)
		mu.end_window(ctx)
	}
	ed.viewport = {left_w, MENU_H + TAB_H, vw, h - MENU_H - TAB_H - console_h}
	if side_visible() { // the list on the left of the Script / Languages tabs takes its share of the viewport
		side_list_window(ctx, h)
		ed.viewport.x += SIDE_W
		ed.viewport.w -= SIDE_W
	}
	if crumbs_visible() { ed.viewport.y += BREAD_H; ed.viewport.h -= BREAD_H }
	if ed.tab == .Text { texts_panel(ctx, ed.viewport) }
	viewport_tools(ctx)
	find_window(ctx)
	check_window(ctx, w, h)
	share_window(ctx, w, h)
	settings_window(ctx, w, h)
	color_picker_window(ctx, w, h)
	dialogs(ctx, w, h)
	search_window(ctx, w, h)
	picker_window(ctx, w, h)
	if writing != 0 && writing_seen != ctx.frame { writing, writing_off = 0, false } // that field is no longer there
}

// Fixed-position window (the editor layout is not draggable). `bold_title` draws the title in the bold face.
panel_window :: proc(ctx: ^mu.Context, title: string, r: mu.Rect, extra: mu.Options = {}, bold_title := false) -> bool {
	name := .NO_TITLE in extra ? title : T(title)
	cnt := mu.get_container(ctx, name)
	cnt.rect = r
	cnt.zindex = -1 // a click on a panel does not put it over the windows
	if bold_title { ctx.style.font = mu.Font(&ed.ui.fonts[.Bold]) }
	drawing_panel = true
	ok := mu.begin_window(ctx, name, r, {.NO_RESIZE, .NO_CLOSE} + extra)
	drawing_panel = false
	ctx.style.font = mu.Font(&ed.ui.fonts[.Sans])
	return ok
}

kind_icon :: proc(k: engine.Node_Kind) -> (mu.Icon, [4]u8) {
	switch k {
	case .Node:             return IC_NODE, {150, 160, 185, 255}
	case .Node2D:           return IC_MOVE, {120, 170, 255, 255}
	case .Sprite2D:         return IC_IMAGE, {120, 170, 255, 255}
	case .AnimatedSprite2D: return IC_ANIMATED_SPRITE, {170, 140, 255, 255}
	case .ColorRect:        return IC_RECT, {120, 170, 255, 255}
	case .Label:            return IC_TEXT, {120, 220, 160, 255}
	case .Camera2D:         return IC_CAMERA, {240, 200, 110, 255}
	case .Shape2D:          return IC_SHAPE, {255, 150, 110, 255}
	case .Walker2D:         return IC_WALKER, {255, 150, 110, 255}
	case .Zone2D:           return IC_ZONE, {255, 150, 110, 255}
	case .TileMap:          return IC_TILES, {120, 170, 255, 255}
	case .Particles2D:      return IC_PARTICLES, {120, 170, 255, 255}
	case .TouchButton:      return IC_TOUCH, {120, 220, 160, 255}
	case .Joystick:         return IC_STICK, {120, 220, 160, 255}
	case .Menu:             return IC_MENU, {120, 220, 160, 255}
	case .Node3D:           return IC_MOVE, {190, 160, 255, 255}
	case .Mesh3D:           return IC_CUBE, {190, 160, 255, 255}
	case .Walker3D:         return IC_WALKER, {120, 220, 160, 255}
	case .Zone3D:           return IC_ZONE, {120, 200, 255, 255}
	case .Particles3D:      return IC_PARTICLES, {190, 160, 255, 255}
	case .Joint2D, .Joint3D: return IC_JOINT, {255, 200, 90, 255}
	case .Camera3D:         return IC_CAMERA, {190, 160, 255, 255}
	case .Sun3D:            return IC_SUN, {255, 220, 120, 255}
	case .Lamp3D:           return IC_SUN, {255, 170, 90, 255}
	case .Sky3D:            return IC_SKY, {130, 190, 255, 255}
	}
	return IC_NODE, C_TEXT
}

NODE_MENU :: [?]struct{ title: string, kinds: []engine.Node_Kind }{
	{"Core", {.Node, .Node2D}},
	{"Visual", {.Sprite2D, .AnimatedSprite2D, .ColorRect, .Label, .TileMap, .Particles2D, .Camera2D}},
	{"Physics", {.Shape2D, .Walker2D, .Zone2D, .Joint2D}},
	{"3D", {.Node3D, .Mesh3D, .Walker3D, .Zone3D, .Joint3D, .Particles3D, .Camera3D, .Sun3D, .Lamp3D, .Sky3D}},
	{"Controls", {.TouchButton, .Joystick, .Menu}},
}

// ---------------- top bar ----------------

toolbar :: proc(ctx: ^mu.Context, w: i32) {
	menus := [?]string{T("File"), T("Edit"), T("Node"), T("Run"), T("Project"), T("View")}
	mw: [6]i32
	left: i32 = 100 + 7 * 5 + 8
	for m, i in menus { mw[i] = max(text_width(&ed.ui, &ed.ui.fonts[.Sans], m) + 22, 42); left += mw[i] }
	spacer := max(w / 2 - 92 - left, 8)
	mu.layout_row(ctx, {100, mw[0], mw[1], mw[2], mw[3], mw[4], mw[5], spacer, 34, 34, 22, 34, 34, 14, -1}, 28)
	brand := mu.layout_next(ctx)
	ctx.style.font = mu.Font(&ed.ui.fonts[.Bold])
	mu.draw_icon(ctx, IC_NODE, {brand.x + 4, brand.y + 6, 16, 16}, mu_col(C_ACCENT))
	mu.draw_text(ctx, ctx.style.font, "Nuvia", {brand.x + 26, brand.y + 5}, mu_col(C_TEXT))
	ctx.style.font = mu.Font(&ed.ui.fonts[.Sans])
	menu_button(ctx, menus[0], "menu_file")
	menu_button(ctx, menus[1], "menu_edit")
	menu_button(ctx, menus[2], "menu_node")
	menu_button(ctx, menus[3], "menu_run")
	menu_button(ctx, menus[4], "menu_project")
	menu_button(ctx, menus[5], "menu_view")
	mu.layout_next(ctx)

	// transport: play / pause / stop
	if icon_button(ctx, IC_PLAY, T("Play the game from its main scene (F5)"), ed.playing && !ed.paused, C_OK) { later(.Play_Main) }
	if icon_button(ctx, IC_INSTANCE, T("Play only the open scene (F6)"), false, C_OK) { later(.Play) }
	{
		r := mu.layout_next(ctx)
		id := mu.get_id(ctx, "play_pick")
		mu.update_control(ctx, id, r, {})
		hov := ctx.hover_id == id
		if hov { mu_fill_round(ctx, r, 5, mu_col({58, 65, 82, 255})) }
		mu.draw_icon(ctx, IC_CHEVRON_D, {r.x + 3, r.y + (r.h - 16) / 2, 16, 16}, mu_col(ed.playing ? C_TEXT_DIM : C_TEXT))
		ui_tip(&ed.ui, id, r, hov, T("Choose a scene to play"))
		if !ed.playing && ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == id { menu_toggle(ctx, "menu_scenes", {r.x - 120, r.y, r.w, r.h + 2}) }
	}
	if icon_button(ctx, IC_PAUSE, ed.paused ? T("Resume") : T("Pause"), ed.paused, C_WARN, ed.playing) { toggle_pause() }
	if icon_button(ctx, IC_STOP, T("Stop"), false, C_ERR, ed.playing) { stop_play() }
	mu.layout_next(ctx)

	r := mu.layout_next(ctx)
	status, col := "", C_TEXT_DIM
	switch {
	case ed.status != "" && engine_ticks() < ed.status_until: status = ed.status; col = C_TEXT
	case ed.playing && (ed.paused || dbg.paused): status = T("Paused"); col = C_WARN
	case ed.playing: status = T("Running"); col = C_OK
	case: status = fmt.tprintf("%s%s", ed.scene_path, ed.dirty ? " *" : "")
	}
	small := mu.Font(&ed.ui.fonts[.Small])
	mu.push_clip_rect(ctx, r)
	mu.draw_text(ctx, small, status, {max(r.x + r.w - ctx.text_width(small, status) - ctx.style.padding, r.x), r.y + (r.h - ctx.text_height(small)) / 2}, mu_col(col))
	mu.pop_clip_rect(ctx)

	// ---- the menus
	if menu_begin(ctx, "menu_scenes", 300) {
		menu_header(ctx, T("PLAY A SCENE"))
		any := false
		for f in ed.files {
			if !strings.has_suffix(f, ".nscn") { continue }
			any = true
			label := f == engine.g.project.main_scene ? fmt.tprintf("%s  (%s)", f, T("main")) : f
			if menu_item(ctx, IC_SCENE, label, f == ed.scene_path ? T("open") : "") { play(f) }
		}
		if !any { mu.label(ctx, T("This project has no scenes yet.")) }
		menu_end(ctx)
	}
	if menu_begin(ctx, "menu_file", 230) {
		if menu_item(ctx, IC_SCENE, T("New scene...")) { open_name_dialog(.New_Scene) }
		if menu_item(ctx, IC_SAVE, T("Save"), "Ctrl+S") { later(.Save) }
		if menu_item(ctx, IC_FOLDER, T("Back to the project list")) { close_to_welcome() }
		menu_sep(ctx)
		menu_header(ctx, T("EXPORT (needs templates: nuvia templates install)"))
		for plat in ([]string{"windows", "linux", "macos", "android"}) {
			label := fmt.tprintf(T("Export for %s"), plat)
			if menu_item(ctx, IC_EXPORT, label) { export_platform(plat) }
		}
		if menu_item(ctx, IC_EXPORT, T("Export for Google Play...")) { shop_open() }
		if menu_item(ctx, IC_PLAY, T("Try it on the phone (Android)")) { export_platform("android", try = true) }
		menu_sep(ctx)
		if menu_item(ctx, IC_CLOSE_X, T("Quit")) { request_quit() }
		menu_end(ctx)
	}
	if menu_begin(ctx, "menu_edit", 230) {
		if menu_item(ctx, IC_SEARCH, T("Search everywhere..."), "Ctrl+P") { search_open() }
		if menu_item(ctx, IC_SEARCH, T("Command palette..."), "Ctrl+Shift+P") { search_open(">") }
		if menu_item(ctx, IC_SEARCH, T("Search in files..."), "Ctrl+Shift+F") { search_open("#") }
		d := ed.tab == .Script ? ed.doc : nil
		if menu_item(ctx, IC_UNDO, T("Undo"), "Ctrl+Z", d != nil ? d.done > 0 : can_undo()) { if d != nil { doc_undo(d) } else { later(.Undo) } }
		if menu_item(ctx, IC_REDO, T("Redo"), "Ctrl+Y", d != nil ? d.done < len(d.edits) : can_redo()) { if d != nil { doc_redo(d) } else { later(.Redo) } }
		menu_sep(ctx)
		if menu_item(ctx, IC_COPY, T("Duplicate"), "Ctrl+D") { duplicate_selected() }
		if menu_item(ctx, IC_TRASH, T("Delete node"), T("Del")) { delete_selected() }
		menu_sep(ctx)
		if menu_item(ctx, IC_UP, T("Move up")) { reorder_selected(-1) }
		if menu_item(ctx, IC_DOWN, T("Move down")) { reorder_selected(1) }
		if menu_item(ctx, IC_INDENT, T("Make child of previous")) { indent_selected() }
		if menu_item(ctx, IC_OUTDENT, T("Move out of parent")) { outdent_selected() }
		menu_end(ctx)
	}
	if ed.open_node_menu {
		ed.open_node_menu = false
		pick_open()
	}
	ctx_menu_popup(ctx)
	if menu_begin(ctx, "menu_node", 230) {
		if menu_item(ctx, IC_PLUS, T("New node..."), "Ctrl+A") { pick_open() }
		quick := make([dynamic]engine.Node_Kind, context.temp_allocator)
		for k in np.favorites { append(&quick, k) }
		for k in np.recents { if !is_fav(k) { append(&quick, k) } }
		if len(quick) > 0 { menu_sep(ctx); menu_header(ctx, T("FAVORITES AND RECENT")) }
		for k in quick {
			ic, _ := kind_icon(k)
			if menu_item(ctx, ic, engine.NODE_KIND_NAMES[k]) { add_node(k) }
		}
		menu_end(ctx)
	}
	if menu_begin(ctx, "menu_run", 230) {
		if menu_item(ctx, IC_PLAY, T("Play the game from its main scene"), "F5") { later(.Play_Main) }
		if menu_item(ctx, IC_INSTANCE, T("Play only the open scene"), "F6") { later(.Play) }
		if menu_item(ctx, IC_PAUSE, ed.paused ? T("Resume") : T("Pause"), "", ed.playing) { toggle_pause() }
		if menu_item(ctx, IC_STOP, T("Stop"), "F8", ed.playing) { stop_play() }
		menu_end(ctx)
	}
	if menu_begin(ctx, "menu_project", 230) {
		if menu_item(ctx, IC_GEAR, T("Project settings...")) { settings_open() }
		if menu_item(ctx, IC_SCENE, T("Make this the game's first scene")) { set_main_scene() }
		if menu_item(ctx, IC_REFRESH, T("Rescan the project's files")) { later(.Refresh) }
		menu_end(ctx)
	}

	if menu_begin(ctx, "menu_view", 230) {
		menu_header(ctx, T("UI SIZE"))
		for v in UI_SCALES {
			if menu_item(ctx, abs(v - ed.ui.want) < 0.01 ? IC_CHECK_OK : .NONE, fmt.tprintf("%d%%", int(v * 100 + 0.5))) { ui_set_want(v) }
		}
		menu_sep(ctx)
		if menu_item(ctx, IC_UP, T("Bigger"), "Ctrl +") { ui_zoom_step(1) }
		if menu_item(ctx, IC_DOWN, T("Smaller"), "Ctrl -") { ui_zoom_step(-1) }
		if menu_item(ctx, IC_REFRESH, T("Reset to 100%"), "Ctrl 0") { ui_set_want(1) }
		menu_sep(ctx)
		if menu_item(ctx, IC_LAYERS, T("Reset panel sizes")) { layout_reset() }
		menu_sep(ctx)
		menu_header(ctx, T("CODE FONT"))
		if menu_item(ctx, !code_medium ? IC_CHECK_OK : .NONE, T("JetBrains Mono Regular")) { code_medium = false; fonts_set(&ed.ui); save_prefs() }
		if menu_item(ctx, code_medium ? IC_CHECK_OK : .NONE, T("JetBrains Mono Medium (heavier)")) { code_medium = true; fonts_set(&ed.ui); save_prefs() }
		menu_sep(ctx)
		menu_header(ctx, T("EDITING"))
		if menu_item(ctx, !ed.select_off ? IC_CHECK_OK : .NONE, T("Select the whole value when editing")) { ed.select_off = !ed.select_off; save_prefs() }
		if menu_item(ctx, !ed.edit_double_click ? IC_CHECK_OK : .NONE, T("Click a number to type it")) { ed.edit_double_click = false; save_prefs() }
		if menu_item(ctx, ed.edit_double_click ? IC_CHECK_OK : .NONE, T("Double-click a number to type it")) { ed.edit_double_click = true; save_prefs() }
		menu_sep(ctx)
		menu_header(ctx, T("LANGUAGE"))
		if menu_item(ctx, lang.want == "auto" || lang.want == "" ? IC_CHECK_OK : .NONE, T("Automatic (device language)")) { lang_set("auto") }
		for code in lang_available() {
			sel := lang.want == code
			if menu_item(ctx, sel ? IC_CHECK_OK : .NONE, lang_name(code), code) { lang_set(code) }
		}
		menu_end(ctx)
	}

}

IC_CLOSE_X :: mu.Icon.CLOSE

engine_ticks :: proc() -> u64 { return sdl_ticks() }

tab_item :: proc(ctx: ^mu.Context, icon: mu.Icon, label: string, active: bool, tint: [4]u8) -> bool {
	id := mu.get_id(ctx, label)
	r := mu.layout_next(ctx)
	mu.update_control(ctx, id, r, {})
	hovered := ctx.hover_id == id
	if active { mu.draw_rect(ctx, r, mu_col(C_BG_DEEP)); mu.draw_rect(ctx, {r.x, r.y + r.h - 2, r.w, 2}, mu_col(C_ACCENT)) } else if hovered { mu.draw_rect(ctx, r, mu_col({30, 33, 42, 255})) }
	mu.draw_icon(ctx, icon, {r.x + 10, r.y + (r.h - 16) / 2, 16, 16}, mu_col(tint))
	th := ctx.text_height(ctx.style.font)
	mu.draw_text(ctx, ctx.style.font, label, {r.x + 32, r.y + (r.h - th) / 2}, mu_col(active ? C_TEXT : C_TEXT_DIM))
	return ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == id
}

// Width of a tab: icon + label + padding.
tab_w :: proc(label: string) -> i32 { return text_width(&ed.ui, &ed.ui.fonts[.Sans], label) + 46 }

tabs_bar :: proc(ctx: ^mu.Context, vw: i32) {
	any_dirty := false
	for d in ed.docs { any_dirty ||= doc_dirty(d) }
	script_label := any_dirty ? fmt.tprintf("%s *", T("Script")) : T("Script")
	lang_label := texts_dirty() ? fmt.tprintf("%s *", T("Languages")) : T("Languages")
	w2d, w3d, ws, wl := tab_w("2D"), tab_w("3D"), tab_w(script_label), tab_w(lang_label)
	spacer := max(vw - w2d - w3d - ws - wl - 34 - 5 * 6 - 12, 4)
	mu.layout_row(ctx, {w2d, w3d, ws, wl, spacer, 30}, 28)

	if tab_item(ctx, IC_SCENE, "2D", ed.tab == .Scene && !ed.view3d, {120, 170, 255, 255}) { ed.tab = .Scene; ed.view3d = false }
	if tab_item(ctx, IC_NODE, "3D", ed.tab == .Scene && ed.view3d, {190, 160, 255, 255}) { ed.tab = .Scene; ed.view3d = true }
	if tab_item(ctx, IC_SCRIPT, script_label, ed.tab == .Script, {240, 200, 110, 255}) { ed.tab = .Script; ed.code_focus = ed.doc != nil }
	if tab_item(ctx, IC_GLOBE, lang_label, ed.tab == .Text, {120, 220, 170, 255}) { ed.tab = .Text }
	scene_chips(ctx, mu.layout_next(ctx))
	switch ed.tab {
	case .Text:   if icon_button(ctx, IC_SAVE, T("Save the translations (Ctrl+S)"), false, C_TEXT, texts_dirty() || writing != 0) { later(.Save) }
	case .Script: if icon_button(ctx, IC_SAVE, T("Save the script (Ctrl+S)"), false, C_TEXT, ed.doc != nil && doc_dirty(ed.doc)) { doc_save(ed.doc) }
	case .Scene:  if icon_button(ctx, IC_SAVE, T("Save the scene (Ctrl+S)"), false, C_TEXT, ed.dirty) { later(.Save) }
	}
}

// Floating tool strip over the 2D / 3D viewport (kept out of the tab bar).
viewport_tools :: proc(ctx: ^mu.Context) {
	if ed.tab != .Scene { return }
	n: i32 = ed.view3d ? 5 : 6
	r := mu.Rect{ed.viewport.x + 10, ed.viewport.y + 10, n * 34 + 14, 40}
	if panel_window(ctx, "ViewTools", r, {.NO_TITLE, .NO_SCROLL}) {
		if ed.view3d {
			mu.layout_row(ctx, {30, 30, 30, 30, 30}, 28)
			tool_button(ctx, IC_HAND, T("Hand: left-drag orbits, Shift+drag pans; never edits (Q)"), .Hand)
			tool_button(ctx, IC_MOVE, T("Move along an axis (W)"), .Move)
			tool_button(ctx, IC_ROTATE, T("Rotate around an axis (E)"), .Rotate)
			tool_button(ctx, IC_SCALE, T("Scale along an axis (R)"), .Scale)
			if icon_button(ctx, IC_FIT, T("Look at the selection or at the whole scene (F)")) { fit_selection() }
		} else {
			mu.layout_row(ctx, {30, 30, 30, 30, 30, 30}, 28)
			tool_button(ctx, IC_HAND, T("Hand: only moves the view, never edits (Q)"), .Hand)
			tool_button(ctx, IC_MOVE, T("Move (W)"), .Move)
			tool_button(ctx, IC_ROTATE, T("Rotate (E)"), .Rotate)
			tool_button(ctx, IC_SCALE, T("Scale (R)"), .Scale)
			tool_button(ctx, IC_PAINT, T("Paint tiles (B)"), .Paint)
			if icon_button(ctx, IC_FIT, T("Frame the selection or the game window (F)")) { fit_selection() }
		}
		mu.end_window(ctx)
	}
}

tool_button :: proc(ctx: ^mu.Context, icon: mu.Icon, tip: string, t: Tool) {
	if icon_button(ctx, icon, tip, ed.tool == t) { ed.tool = t }
}
