package editor

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import mu "vendor:microui"
import ks "../kscript"
import SDL "vendor:sdl2"
import "../engine"

MENU_H    :: 38
// panel sizes (UI units): recomputed every frame from the window size
left_w:    i32 = 280
right_w:   i32 = 340
console_h: i32 = 190
TAB_H     :: 38
LABEL_W   :: 104 // inspector label column (translations are longer than English)

POPUPS :: [?]string{"menu_scenes", "menu_file", "menu_edit", "menu_node", "menu_run", "menu_project", "menu_view", "menu_ctx", "new_scene", "unsaved"}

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
		snap: Multi_Snap
		multi := len(sel_multi) > 1 && ed.selected != nil
		if multi { snap = multi_snapshot(ed.selected) }
		inspector_panel(ctx)
		if multi { multi_apply(ed.selected, snap) }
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
	if ed.tab == .Text { translations_panel(ctx, ed.viewport); text_check_windows(ctx, w, h) }
	viewport_tools(ctx)
	settings_window(ctx, w, h)
	color_picker_window(ctx, w, h)
	dialogs(ctx, w, h)
	search_window(ctx, w, h)
	picker_window(ctx, w, h)
}

// Fixed-position window (the editor layout is not draggable). `bold_title` draws the title in the bold face.
panel_window :: proc(ctx: ^mu.Context, title: string, r: mu.Rect, extra: mu.Options = {}, bold_title := false) -> bool {
	name := T(title)
	cnt := mu.get_container(ctx, name)
	cnt.rect = r
	if bold_title { ctx.style.font = mu.Font(&ed.ui.fonts[.Bold]) }
	ok := mu.begin_window(ctx, name, r, {.NO_RESIZE, .NO_CLOSE} + extra)
	ctx.style.font = mu.Font(&ed.ui.fonts[.Sans])
	return ok
}

// ---------------- menu widgets ----------------

menu_button :: proc(ctx: ^mu.Context, label, popup: string) {
	id := mu.get_id(ctx, label)
	r := mu.layout_next(ctx)
	mu.update_control(ctx, id, r, {})
	cnt := mu.get_container(ctx, popup)
	hovered := ctx.hover_id == id
	if hovered || cnt.open { mu_fill_round(ctx, r, 5, mu_col({52, 58, 74, 255})) }
	mu.draw_control_text(ctx, label, r, .TEXT, {})
	if ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == id {
		for name in POPUPS { mu.get_container(ctx, name).open = false }
		mu.open_popup(ctx, popup)
		cnt.rect = {r.x, r.y + r.h + 2, 1, 1}
	}
}

menu_item :: proc(ctx: ^mu.Context, icon: mu.Icon, label: string, shortcut := "", enabled := true, popup := "") -> bool {
	id := mu.get_id(ctx, label)
	r := mu.layout_next(ctx)
	mu.update_control(ctx, id, r, {})
	hovered := ctx.hover_id == id && enabled
	if hovered { mu_fill_round(ctx, r, 4, mu_col(C_ACCENT_BG)) }
	col := enabled ? C_TEXT : [4]u8{100, 106, 122, 255}
	if icon != .NONE { mu.draw_icon(ctx, icon, {r.x + 6, r.y + (r.h - 16) / 2, 16, 16}, mu_col(enabled ? [4]u8{150, 160, 185, 255} : col)) }
	th := ctx.text_height(ctx.style.font)
	mu.draw_text(ctx, ctx.style.font, label, {r.x + 30, r.y + (r.h - th) / 2}, mu_col(col))
	if shortcut != "" {
		tw := ctx.text_width(mu.Font(&ed.ui.fonts[.Small]), shortcut)
		mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Small]), shortcut, {r.x + r.w - tw - 8, r.y + (r.h - th) / 2 + 1}, mu_col(C_TEXT_DIM))
	}
	clicked := enabled && ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == id
	if clicked && popup != "" { ed.close_popups = true } // inside the popup the id stack differs: close from the toolbar
	return clicked
}

menu_header :: proc(ctx: ^mu.Context, text: string) {
	r := mu.layout_next(ctx)
	mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Small]), text, {r.x + 8, r.y + 6}, mu_col(C_TEXT_DIM))
}

menu_sep :: proc(ctx: ^mu.Context) {
	r := mu.layout_next(ctx)
	mu.draw_rect(ctx, {r.x + 4, r.y + r.h / 2, r.w - 8, 1}, mu_col(C_BORDER))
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
	case .TouchButton:      return IC_TOUCH, {120, 220, 160, 255}
	case .Joystick:         return IC_STICK, {120, 220, 160, 255}
	case .Node3D:           return IC_MOVE, {190, 160, 255, 255}
	case .Mesh3D:           return IC_CUBE, {190, 160, 255, 255}
	case .Walker3D:         return IC_WALKER, {120, 220, 160, 255}
	case .Zone3D:           return IC_ZONE, {120, 200, 255, 255}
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
	{"Visual", {.Sprite2D, .AnimatedSprite2D, .ColorRect, .Label, .TileMap, .Camera2D}},
	{"Physics", {.Shape2D, .Walker2D, .Zone2D, .Joint2D}},
	{"3D", {.Node3D, .Mesh3D, .Walker3D, .Zone3D, .Joint3D, .Camera3D, .Sun3D, .Lamp3D, .Sky3D}},
	{"Touch controls", {.TouchButton, .Joystick}},
}

// ---------------- top bar ----------------

toolbar :: proc(ctx: ^mu.Context, w: i32) {
	// the popups must exist (and start closed) before the row is built
	@(static) popups_inited: bool
	if !popups_inited {
		for name in POPUPS { mu.get_container(ctx, name).open = false }
		popups_inited = true
	}
	if ed.close_popups {
		ed.close_popups = false
		for name in POPUPS { if strings.has_prefix(name, "menu_") { mu.get_container(ctx, name).open = false } }
	}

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
	if icon_button(ctx, IC_PLAY, T("Play the game from its main scene (F5)"), ed.playing && !ed.paused, C_OK, !ed.playing) { play(main = true) }
	if icon_button(ctx, IC_INSTANCE, T("Play only the open scene (F6)"), false, C_OK, !ed.playing) { play() }
	{
		r := mu.layout_next(ctx)
		id := mu.get_id(ctx, "play_pick")
		mu.update_control(ctx, id, r, {})
		hov := ctx.hover_id == id
		if hov { mu_fill_round(ctx, r, 5, mu_col({58, 65, 82, 255})) }
		mu.draw_icon(ctx, IC_CHEVRON_D, {r.x + 3, r.y + (r.h - 16) / 2, 16, 16}, mu_col(ed.playing ? C_TEXT_DIM : C_TEXT))
		ui_tip(&ed.ui, id, r, hov, T("Choose a scene to play"))
		if !ed.playing && ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == id {
			for name in POPUPS { mu.get_container(ctx, name).open = false }
			mu.open_popup(ctx, "menu_scenes")
			mu.get_container(ctx, "menu_scenes").rect = {r.x - 120, r.y + r.h + 2, 1, 1}
		}
	}
	if icon_button(ctx, IC_PAUSE, ed.paused ? T("Resume") : T("Pause"), ed.paused, C_WARN, ed.playing) { toggle_pause() }
	if icon_button(ctx, IC_STOP, T("Stop"), false, C_ERR, ed.playing) { stop_play() }
	mu.layout_next(ctx)

	r := mu.layout_next(ctx)
	status := ""
	col := C_TEXT_DIM
	switch {
	case ed.status != "" && engine_ticks() < ed.status_until: status = ed.status; col = C_TEXT
	case ed.playing && ed.paused: status = T("Paused"); col = C_WARN
	case ed.playing: status = T("Running"); col = C_OK
	case: status = fmt.tprintf("%s%s", ed.scene_path, ed.dirty ? " *" : "")
	}
	ctx.style.font = mu.Font(&ed.ui.fonts[.Small])
	mu.draw_control_text(ctx, status, r, .TEXT, {.ALIGN_RIGHT})
	_ = col
	ctx.style.font = mu.Font(&ed.ui.fonts[.Sans])

	// ---- popups (grab containers before begin_popup: inside it the id stack differs)
	file_cnt := mu.get_container(ctx, "menu_file")
	_ = file_cnt
	if mu.begin_popup(ctx, "menu_scenes") {
		mu.layout_row(ctx, {300}, 26)
		menu_header(ctx, T("PLAY A SCENE"))
		any := false
		for f in ed.files {
			if !strings.has_suffix(f, ".nscn") { continue }
			any = true
			label := f == engine.g.project.main_scene ? fmt.tprintf("%s  (%s)", f, T("main")) : f
			if menu_item(ctx, IC_SCENE, label, f == ed.scene_path ? T("open") : "", true, "menu_scenes") { play(f) }
		}
		if !any { mu.label(ctx, T("This project has no scenes yet.")) }
		mu.end_popup(ctx)
	}
	if mu.begin_popup(ctx, "menu_file") {
		mu.layout_row(ctx, {230}, 26)
		if menu_item(ctx, IC_SCENE, T("New scene..."), "", true, "menu_file") { mu.open_popup(ctx, "new_scene") }
		if menu_item(ctx, IC_SAVE, T("Save"), "Ctrl+S", true, "menu_file") { save_current() }
		if menu_item(ctx, IC_FOLDER, T("Back to the project list"), "", true, "menu_file") { close_to_welcome() }
		menu_sep(ctx)
		menu_header(ctx, T("EXPORT (needs templates: nuvia templates install)"))
		for plat in ([]string{"windows", "linux", "macos", "android"}) {
			label := fmt.tprintf(T("Export for %s"), plat)
			if menu_item(ctx, IC_EXPORT, label, "", true, "menu_file") { export_platform(plat) }
		}
		menu_sep(ctx)
		if menu_item(ctx, IC_CLOSE_X, T("Quit"), "", true, "menu_file") { request_quit() }
		mu.end_popup(ctx)
	}
	if mu.begin_popup(ctx, "menu_edit") {
		mu.layout_row(ctx, {230}, 26)
		if menu_item(ctx, IC_SEARCH, T("Search everywhere..."), "Ctrl+P", true, "menu_edit") { search_open() }
		if menu_item(ctx, IC_SEARCH, T("Command palette..."), "Ctrl+Shift+P", true, "menu_edit") { search_open(">") }
		if menu_item(ctx, IC_SEARCH, T("Search in files..."), "Ctrl+Shift+F", true, "menu_edit") { search_open("#") }
		if menu_item(ctx, IC_UNDO, T("Undo"), "Ctrl+Z", true, "menu_edit") { do_undo() }
		if menu_item(ctx, IC_REDO, T("Redo"), "Ctrl+Y", true, "menu_edit") { do_redo() }
		menu_sep(ctx)
		if menu_item(ctx, IC_COPY, T("Duplicate"), "Ctrl+D", true, "menu_edit") { duplicate_selected() }
		if menu_item(ctx, IC_TRASH, T("Delete node"), T("Del"), true, "menu_edit") { delete_selected() }
		menu_sep(ctx)
		if menu_item(ctx, IC_UP, T("Move up"), "", true, "menu_edit") { reorder_selected(-1) }
		if menu_item(ctx, IC_DOWN, T("Move down"), "", true, "menu_edit") { reorder_selected(1) }
		if menu_item(ctx, IC_INDENT, T("Make child of previous"), "", true, "menu_edit") { indent_selected() }
		if menu_item(ctx, IC_OUTDENT, T("Move out of parent"), "", true, "menu_edit") { outdent_selected() }
		mu.end_popup(ctx)
	}
	if ed.open_node_menu {
		ed.open_node_menu = false
		pick_open()
	}
	ctx_menu_popup(ctx)
	if mu.begin_popup(ctx, "menu_node") {
		mu.layout_row(ctx, {230}, 26)
		if menu_item(ctx, IC_PLUS, T("New node..."), "Ctrl+A", true, "menu_node") { pick_open() }
		quick := make([dynamic]engine.Node_Kind, context.temp_allocator)
		for k in mn.favorites { append(&quick, k) }
		for k in mn.recents { if !is_fav(k) { append(&quick, k) } }
		if len(quick) > 0 { menu_sep(ctx); menu_header(ctx, T("FAVORITES AND RECENT")) }
		for k in quick {
			ic, _ := kind_icon(k)
			if menu_item(ctx, ic, engine.NODE_KIND_NAMES[k], "", true, "menu_node") { add_node(k) }
		}
		mu.end_popup(ctx)
	}
	if mu.begin_popup(ctx, "menu_run") {
		mu.layout_row(ctx, {230}, 26)
		if menu_item(ctx, IC_PLAY, T("Play the game from its main scene"), "F5", !ed.playing, "menu_run") { play(main = true) }
		if menu_item(ctx, IC_INSTANCE, T("Play only the open scene"), "F6", !ed.playing, "menu_run") { play() }
		if menu_item(ctx, IC_PAUSE, ed.paused ? T("Resume") : T("Pause"), "", ed.playing, "menu_run") { toggle_pause() }
		if menu_item(ctx, IC_STOP, T("Stop"), "", ed.playing, "menu_run") { stop_play() }
		mu.end_popup(ctx)
	}
	if mu.begin_popup(ctx, "menu_project") {
		mu.layout_row(ctx, {230}, 26)
		if menu_item(ctx, IC_GEAR, T("Project settings..."), "", true, "menu_project") { settings_open() }
		if menu_item(ctx, IC_SCENE, T("Make this the game's first scene"), "", true, "menu_project") { set_main_scene() }
		if menu_item(ctx, IC_REFRESH, T("Rescan the project's files"), "", true, "menu_project") { scan_files() }
		mu.end_popup(ctx)
	}

	if mu.begin_popup(ctx, "menu_view") {
		mu.layout_row(ctx, {230}, 26)
		menu_header(ctx, T("UI SIZE"))
		for v in UI_SCALES {
			label := fmt.tprintf("%d%%%s", int(v * 100 + 0.5), abs(v - ed.ui.want) < 0.01 ? T("   (current)") : "")
			if menu_item(ctx, abs(v - ed.ui.want) < 0.01 ? IC_CHECK_OK : mu.Icon.NONE, label, "", true, "menu_view") { ui_set_want(v) }
		}
		menu_sep(ctx)
		if menu_item(ctx, IC_UP, T("Bigger"), "Ctrl +", true, "menu_view") { ui_zoom_step(1) }
		if menu_item(ctx, IC_DOWN, T("Smaller"), "Ctrl -", true, "menu_view") { ui_zoom_step(-1) }
		if menu_item(ctx, IC_REFRESH, T("Reset to 100%"), "Ctrl 0", true, "menu_view") { ui_set_want(1) }
		menu_sep(ctx)
		if menu_item(ctx, IC_LAYERS, T("Reset panel sizes"), "", true, "menu_view") { layout_reset() }
		menu_sep(ctx)
		menu_header(ctx, T("CODE FONT"))
		if menu_item(ctx, !code_medium ? IC_CHECK_OK : mu.Icon.NONE, T("JetBrains Mono Regular"), "", true, "menu_view") { code_medium = false; bake_fonts(&ed.ui); save_prefs() }
		if menu_item(ctx, code_medium ? IC_CHECK_OK : mu.Icon.NONE, T("JetBrains Mono Medium (heavier)"), "", true, "menu_view") { code_medium = true; bake_fonts(&ed.ui); save_prefs() }
		menu_sep(ctx)
		menu_header(ctx, T("EDITING"))
		if menu_item(ctx, !ed.select_off ? IC_CHECK_OK : mu.Icon.NONE, T("Select the whole value when editing"), "", true, "menu_view") { ed.select_off = !ed.select_off; save_prefs() }
		if menu_item(ctx, !ed.edit_double_click ? IC_CHECK_OK : mu.Icon.NONE, T("Click a number to type it"), "", true, "menu_view") { ed.edit_double_click = false; save_prefs() }
		if menu_item(ctx, ed.edit_double_click ? IC_CHECK_OK : mu.Icon.NONE, T("Double-click a number to type it"), "", true, "menu_view") { ed.edit_double_click = true; save_prefs() }
		menu_sep(ctx)
		menu_header(ctx, T("LANGUAGE"))
		cur := lang.want == "auto"
		if menu_item(ctx, cur ? IC_CHECK_OK : mu.Icon.NONE, T("Automatic (device language)"), "", true, "menu_view") { lang_set("auto") }
		for code in lang_available() {
			sel := lang.want == code
			if menu_item(ctx, sel ? IC_CHECK_OK : mu.Icon.NONE, lang_name(code), code, true, "menu_view") { lang_set(code) }
		}
		mu.end_popup(ctx)
	}

	// new scene popup
	if mu.begin_popup(ctx, "new_scene") {
		mu.layout_row(ctx, {220}, 0)
		mu.label(ctx, T("Scene file name:"))
		tbox(ctx, ed.newscene_buf[:], &ed.newscene_len)
		if .SUBMIT in mu.button(ctx, T("Create")) {
			create_scene(string(ed.newscene_buf[:ed.newscene_len]))
			ed.newscene_len = 0
			mu.get_container(ctx, "new_scene").open = false
		}
		mu.end_popup(ctx)
	}

	// unsaved changes dialog (shown when opening another scene / quitting)
	@(static) shown: bool
	if ed.pending_open != "" && !shown {
		mu.open_popup(ctx, "unsaved")
		mu.get_container(ctx, "unsaved").rect = {left_w + 60, 200, 1, 1} // the pointer may be outside the window (title-bar close button)
		shown = true
	}
	if shown {
		if mu.begin_popup(ctx, "unsaved") {
			mu.layout_row(ctx, {260}, 0)
			mu.label(ctx, T("Unsaved changes in this scene."))
			choice := 0
			mu.layout_row(ctx, {80, 80, 80}, 0)
			if .SUBMIT in mu.button(ctx, T("Save")) { choice = 1 }
			if .SUBMIT in mu.button(ctx, T("Discard")) { choice = 2 }
			if .SUBMIT in mu.button(ctx, T("Cancel")) { choice = 3 }
			if choice != 0 {
				if choice == 1 { save_current() }
				if choice != 3 {
					if ed.pending_open == "<quit>" { ed.quit = true } else { ed.dirty = false; open_scene(ed.pending_open) }
				}
				ed.pending_open = ""
				shown = false
				mu.get_container(ctx, "unsaved").open = false
			}
			mu.end_popup(ctx)
		} else {
			ed.pending_open = ""
			shown = false
		}
	}
}

IC_CLOSE_X :: mu.Icon.CLOSE

engine_ticks :: proc() -> u64 { return sdl_ticks() }

// ---------------- scene tree ----------------

scene_panel :: proc(ctx: ^mu.Context) {
	root := scene_root()
	if root == nil { mu.label(ctx, T("No scene open")); return }
	mu.layout_row(ctx, {28, 28, 28, 28, 28, 28, 28}, 26)
	if icon_button(ctx, IC_PLUS, T("Add node")) { ed.open_node_menu = true }
	if sn := ed.selected; sn != nil && sn.script_path != "" {
		if icon_button(ctx, IC_SCRIPT, T("Open this node's script"), false, {240, 200, 110, 255}) { open_script(sn.script_path) }
	} else if icon_button(ctx, IC_FILE_PLUS, T("Attach a new script to the selected node"), false, {240, 200, 110, 255}, ed.selected != nil) {
		open_name_dialog(.Attach_Script, dir = parent_dir(ed.scene_path), n = ed.selected)
	}
	if icon_button(ctx, IC_COPY, T("Duplicate (Ctrl+D)")) { duplicate_selected() }
	if icon_button(ctx, IC_TRASH, T("Delete (Del)"), false, C_ERR) { delete_selected() }
	if icon_button(ctx, IC_UP, T("Move up")) { reorder_selected(-1) }
	if icon_button(ctx, IC_DOWN, T("Move down")) { reorder_selected(1) }
	if icon_button(ctx, IC_SCENE, T("Make this the game's first scene")) { set_main_scene() }
	mu.layout_row(ctx, {-1}, 26)
	tbox(ctx, ed.tree_filter[:], &ed.tree_filter_len)
	if ed.tree_filter_len == 0 && ctx.focus_id == 0 {
		r := ctx.last_rect
		mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Small]), T("Filter nodes..."), {r.x + 8, r.y + 6}, mu_col(C_TEXT_DIM))
	}
	if ed.tree_sel_seen != ed.selected { // selected from the viewport: reveal it in the tree
		ed.tree_sel_seen = ed.selected
		for p := ed.selected != nil ? ed.selected.parent : nil; p != nil; p = p.parent { delete_key(&ed.tree_collapsed, p) }
	}
	sel_clean()
	ed.tree_query = strings.to_lower(string(ed.tree_filter[:ed.tree_filter_len]), context.temp_allocator)
	mu.layout_row(ctx, {-1}, 0)
	tree_row(ctx, root, 0)
	tree_dnd(ctx)
	blank_right_click(ctx, .Node)
}

tree_matches :: proc(n: ^Node) -> bool {
	if ed.tree_query == "" { return true }
	if strings.contains(strings.to_lower(n.name, context.temp_allocator), ed.tree_query) { return true }
	for c in n.children { if tree_matches(c) { return true } }
	return false
}

tree_row :: proc(ctx: ^mu.Context, n: ^Node, depth: int) {
	if !tree_matches(n) { return }
	mu.push_id(ctx, uintptr(n))
	mu.layout_row(ctx, {-1}, 24)
	r := mu.layout_next(ctx)
	id := mu.get_id(ctx, "row")
	mu.update_control(ctx, id, r, {})
	hovered := ctx.hover_id == id
	selected := n == ed.selected || in_multi(n)
	if selected { mu_fill_round(ctx, r, 5, mu_col(n == ed.selected ? C_ACCENT_BG : [4]u8{36, 52, 84, 255})) } else if hovered { mu_fill_round(ctx, r, 5, mu_col({36, 40, 51, 255})) }
	ind := i32(depth) * 14
	for k in 1 ..= depth { mu.draw_rect(ctx, {r.x + 13 + i32(k - 1) * 14, r.y, 1, r.h}, mu_col(C_BORDER)) }
	has_kids := len(n.children) > 0
	filtering := ed.tree_query != ""
	collapsed := !filtering && ed.tree_collapsed[n]
	if has_kids {
		cb := mu.Rect{r.x + 2 + ind, r.y + 2, 20, r.h - 4}
		cid := mu.get_id(ctx, "fold")
		mu.update_control(ctx, cid, cb, {})
		ch := ctx.hover_id == cid
		if ch { mu_fill_round(ctx, cb, 4, mu_col({50, 56, 72, 255})) }
		mu.draw_icon(ctx, collapsed ? IC_CHEVRON_R : IC_CHEVRON_D, {cb.x + 2, cb.y + 2, 16, 16}, mu_col(ch ? C_TEXT : C_TEXT_DIM))
		if ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == cid { ed.tree_collapsed[n] = !ed.tree_collapsed[n] }
	}
	ic, col := kind_icon(n.kind)
	dim := !n.visible
	if dim { col = {col[0] / 2, col[1] / 2, col[2] / 2, 255} }
	mu.draw_icon(ctx, ic, {r.x + 22 + ind, r.y + 4, 16, 16}, mu_col(col))
	th := ctx.text_height(ctx.style.font)
	tcol := selected ? [4]u8{235, 240, 255, 255} : (dim ? C_TEXT_DIM : C_TEXT)
	mu.draw_text(ctx, ctx.style.font, n.name, {r.x + 44 + ind, r.y + (r.h - th) / 2}, mu_col(tcol))
	if ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == id {
		mods := SDL.GetModState()
		sel_click(n, ed.click_ctrl || mods & {.LCTRL, .RCTRL} != {}, ed.click_shift || mods & {.LSHIFT, .RSHIFT} != {})
		now := SDL.GetTicks64()
		if ed.tree_click_node == n && now - ed.tree_click_ms < 400 && !ed.click_ctrl && !ed.click_shift && mods & {.LCTRL, .RCTRL, .LSHIFT, .RSHIFT} == {} { open_name_dialog(.Rename_Node, n = n, initial = n.name) }
		ed.tree_click_node, ed.tree_click_ms = n, now
	}
	if right_clicked(ctx, id) { open_ctx(.Node, n, "") }
	// right side: script button and visibility eye
	x := r.x + r.w - 24
	if engine.is_2d(n) || engine.is_3d(n) {
		eb := mu.Rect{x, r.y + 1, 22, r.h - 2}
		eid := mu.get_id(ctx, "eye")
		mu.update_control(ctx, eid, eb, {})
		eh := ctx.hover_id == eid
		if eh { mu_fill_round(ctx, eb, 4, mu_col(C_ACCENT_BG)); ed.cursor = .Hand }
		mu.draw_icon(ctx, n.visible ? IC_EYE : IC_EYE_OFF, {eb.x + 3, eb.y + 3, 16, 16}, mu_col(eh ? C_TEXT : C_TEXT_DIM))
		if eh { ui_tip(&ed.ui, eid, eb, true, n.visible ? T("Hide in the editor and the game") : T("Show")) }
		if ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == eid {
			n.visible = !n.visible
			log_event(.Change, "%s %s", n.visible ? "Showed" : "Hid", node_label(n))
			mark_changed(true)
		}
		x -= 24
		lb := mu.Rect{x, r.y + 1, 22, r.h - 2}
		lid := mu.get_id(ctx, "lock")
		mu.update_control(ctx, lid, lb, {})
		lh := ctx.hover_id == lid
		if n.locked || hovered || lh {
			if lh { mu_fill_round(ctx, lb, 4, mu_col(C_ACCENT_BG)); ed.cursor = .Hand }
			mu.draw_icon(ctx, n.locked ? IC_LOCK : IC_UNLOCK, {lb.x + 3, lb.y + 3, 16, 16}, mu_col(n.locked ? [4]u8{255, 190, 100, 255} : (lh ? C_TEXT : C_TEXT_DIM)))
		}
		if lh { ui_tip(&ed.ui, lid, lb, true, n.locked ? T("Unlock: it can be picked and moved again") : T("Lock: it cannot be picked or moved in the viewport")) }
		if ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == lid {
			n.locked = !n.locked
			log_event(.Change, "%s %s", n.locked ? "Locked" : "Unlocked", node_label(n))
			mark_changed(true)
		}
		x -= 24
	}
	if n.script_path == "" && hovered {
		ab := mu.Rect{x, r.y + 1, 22, r.h - 2}
		aid := mu.get_id(ctx, "attach")
		mu.update_control(ctx, aid, ab, {})
		ah := ctx.hover_id == aid
		if ah { mu_fill_round(ctx, ab, 4, mu_col(C_ACCENT_BG)); ed.cursor = .Hand }
		mu.draw_icon(ctx, IC_FILE_PLUS, {ab.x + 3, ab.y + 3, 16, 16}, mu_col(ah ? [4]u8{255, 220, 130, 255} : [4]u8{150, 140, 100, 255}))
		if ah { ui_tip(&ed.ui, aid, ab, true, T("Attach a new script")) }
		if ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == aid { ed.selected = n; open_name_dialog(.Attach_Script, dir = parent_dir(ed.scene_path), n = n) }
	}
	if n.script_path != "" {
		sb := mu.Rect{x, r.y + 1, 22, r.h - 2}
		sid := mu.get_id(ctx, "script")
		mu.update_control(ctx, sid, sb, {})
		sh := ctx.hover_id == sid
		if sh { mu_fill_round(ctx, sb, 4, mu_col(C_ACCENT_BG)); ed.cursor = .Hand }
		mu.draw_icon(ctx, IC_SCRIPT, {sb.x + 3, sb.y + 3, 16, 16}, mu_col(sh ? [4]u8{255, 220, 130, 255} : [4]u8{240, 200, 110, 255}))
		if sh { ui_tip(&ed.ui, sid, sb, true, fmt.tprintf(T("Open %s"), n.script_path)) }
		if ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == sid { ed.selected = n; open_script(n.script_path) }
	}
	if hovered { ui_tip(&ed.ui, id, r, true, engine.NODE_KIND_NAMES[n.kind]) }
	append(&ed.tree_rects, Tree_Rect{n, r})
	mu.pop_id(ctx)
	if !collapsed { for c in n.children { tree_row(ctx, c, depth + 1) } }
}

// ---------------- files ----------------

file_icon :: proc(f: string) -> (mu.Icon, [4]u8) {
	switch {
	case strings.has_suffix(f, ".nscn"): return IC_SCENE, {120, 170, 255, 255}
	case strings.has_suffix(f, ".ks"):   return IC_SCRIPT, {240, 200, 110, 255}
	case strings.has_suffix(f, ".png"), strings.has_suffix(f, ".jpg"), strings.has_suffix(f, ".jpeg"), strings.has_suffix(f, ".bmp"): return IC_IMAGE, {120, 220, 160, 255}
	case strings.has_suffix(f, ".wav"), strings.has_suffix(f, ".ogg"): return IC_AUDIO, {255, 150, 110, 255}
	case engine.is_model_file(f): return IC_CUBE, {190, 160, 255, 255}
	case strings.has_suffix(f, ".ttf"): return IC_FONT, {190, 160, 255, 255}
	}
	return IC_FILE, {150, 160, 185, 255}
}

// Orders paths so that folders come before the files next to them, depth first.
path_less :: proc(a, b: string) -> bool {
	pa := strings.split(a, "/", context.temp_allocator)
	pb := strings.split(b, "/", context.temp_allocator)
	for i in 0 ..< min(len(pa), len(pb)) {
		if pa[i] == pb[i] { continue }
		a_dir, b_dir := i < len(pa) - 1, i < len(pb) - 1
		if a_dir != b_dir { return a_dir }
		return strings.compare(strings.to_lower(pa[i], context.temp_allocator), strings.to_lower(pb[i], context.temp_allocator)) < 0
	}
	return len(pa) < len(pb)
}

// `dir/logo.es.png` is a language version of `dir/logo.png` when that file exists (see assets_i18n.odin): returns the base path.
variant_base :: proc(f: string) -> (base, code: string, ok: bool) {
	slash := strings.last_index_byte(f, '/')
	dot := strings.last_index_byte(f, '.')
	if dot <= slash + 1 { return }
	d2 := strings.last_index_byte(f[:dot], '.')
	if d2 <= slash + 1 { return }
	code = f[d2 + 1:dot]
	if len(code) < 2 || len(code) > 8 { return }
	for c, i in transmute([]u8)code {
		letter := (c >= 'a' && c <= 'z') || (i > 0 && c >= 'A' && c <= 'Z')
		if !(letter || (c == '-' && i >= 2) || (i >= 3 && c >= '0' && c <= '9')) { return }
	}
	base = strings.concatenate({f[:d2], f[dot:]}, context.temp_allocator)
	for g in ed.files { if g == base { return base, code, true } }
	return
}

var_open: map[string]bool // base files whose language versions are shown under them

files_panel :: proc(ctx: ^mu.Context) {
	mu.layout_row(ctx, {28, 28, -1}, 26)
	if icon_button(ctx, IC_REFRESH, T("Refresh file list")) { scan_files() }
	if icon_button(ctx, IC_UP, T("Collapse all folders")) {
		for f in ed.files {
			parts := strings.split(f, "/", context.temp_allocator)
			for i in 0 ..< len(parts) - 1 { ed.collapsed[strings.clone(strings.join(parts[:i + 1], "/", context.temp_allocator))] = true }
		}
	}
	mu.label(ctx, fmt.tprintf(T("%d files"), len(ed.files)))
	if ed.test_click != "" { file_clicked(ed.test_click); ed.test_click = "" }
	sorted := make([]string, len(ed.files) + len(ed.empty_dirs), context.temp_allocator)
	copy(sorted, ed.files[:])
	copy(sorted[len(ed.files):], ed.empty_dirs[:])
	slice.sort_by(sorted, path_less)
	seen := make(map[string]bool, context.temp_allocator)
	variants := make(map[string][dynamic]string, context.temp_allocator) // base -> its language versions
	is_variant := make(map[string]bool, context.temp_allocator)
	for f in sorted {
		if base, _, ok := variant_base(f); ok {
			is_variant[f] = true
			list := variants[base]
			append(&list, f)
			variants[base] = list
		}
	}
	for f in sorted {
		if is_variant[f] { continue }
		parts := strings.split(f, "/", context.temp_allocator)
		hidden := false
		for i in 0 ..< len(parts) - 1 {
			dir := strings.join(parts[:i + 1], "/", context.temp_allocator)
			if !seen[dir] {
				seen[dir] = true
				if !hidden { file_row(ctx, dir, parts[i], i, true) }
			}
			if ed.collapsed[dir] { hidden = true }
		}
		if !hidden && parts[len(parts) - 1] != "" {
			vs := variants[f]
			file_row(ctx, f, parts[len(parts) - 1], len(parts) - 1, false, vs[:])
			if var_open[f] { for v in vs { file_row(ctx, v, v[strings.last_index_byte(v, '/') + 1:], len(parts), false) } }
		}
	}
	blank_right_click(ctx, .Files_Blank)
}

// One row of the file tree. `path` is the full relative path, `name` its last segment.
file_row :: proc(ctx: ^mu.Context, path, name: string, depth: int, is_dir: bool, vs: []string = nil) {
	mu.push_id(ctx, path)
	mu.layout_row(ctx, {-1}, 24)
	r := mu.layout_next(ctx)
	id := mu.get_id(ctx, "file")
	mu.update_control(ctx, id, r, {})
	hovered := ctx.hover_id == id
	if right_clicked(ctx, id) { open_ctx(is_dir ? .Folder : .File, nil, path) }
	current := !is_dir && (path == ed.scene_path || (ed.doc != nil && ed.doc.path == path && ed.tab == .Script))
	if current { mu_fill_round(ctx, r, 5, mu_col(C_ACCENT_BG)) } else if hovered { mu_fill_round(ctx, r, 5, mu_col({36, 40, 51, 255})) }
	ind := i32(depth) * 16
	for k in 1 ..= depth { mu.draw_rect(ctx, {r.x + 14 + i32(k - 1) * 16, r.y, 1, r.h}, mu_col(C_BORDER)) }
	th := ctx.text_height(ctx.style.font)
	x := r.x + 6 + ind
	if is_dir {
		mu.draw_icon(ctx, ed.collapsed[path] ? IC_CHEVRON_R : IC_CHEVRON_D, {x, r.y + 4, 16, 16}, mu_col(C_TEXT_DIM))
		mu.draw_icon(ctx, IC_FOLDER, {x + 18, r.y + 4, 16, 16}, mu_col({230, 190, 110, 255}))
		mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Bold]), name, {x + 40, r.y + (r.h - th) / 2}, mu_col(C_TEXT))
		if ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == id { ed.collapsed[path] = !ed.collapsed[path] }
	} else {
		ic, col := file_icon(path)
		mu.draw_icon(ctx, ic, {x + 18, r.y + 4, 16, 16}, mu_col(col))
		mu.draw_text(ctx, ctx.style.font, name, {x + 40, r.y + (r.h - th) / 2}, mu_col(C_TEXT))
		if len(vs) > 0 { // language versions: codes next to the name, the arrow shows or hides them
			codes := strings.builder_make(context.temp_allocator)
			for v in vs { _, code, _ := variant_base(v); if strings.builder_len(codes) > 0 { strings.write_string(&codes, " ") }; strings.write_string(&codes, code) }
			nw := ctx.text_width(ctx.style.font, name)
			mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Small]), strings.to_string(codes), {x + 40 + nw + 10, r.y + (r.h - th) / 2 + 1}, mu_col(C_TEXT_DIM))
			mu.draw_icon(ctx, var_open[path] ? IC_CHEVRON_D : IC_CHEVRON_R, {x, r.y + 4, 16, 16}, mu_col(C_TEXT_DIM))
		}
		if ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == id {
			if len(vs) > 0 && ctx.mouse_pos.x < x + 18 { var_open[path] = !var_open[path] } else { file_clicked(path) }
		}
	}
	mu.pop_id(ctx)
}

assign_model :: proc(n: ^Node, path: string) {
	old := strings.clone(n.model_path, context.temp_allocator)
	if engine.mesh_set_model(n, path) {
		if engine.clip_find(n.model, n.animation) < 0 { engine.mesh_play(n, "", 0) } // the new model does not have it
		ed.synced_for = nil
		mark_changed(true)
	} else {
		engine.mesh_set_model(n, old)
		set_status("cannot read the model %s (see Output)", path)
	}
}

file_clicked :: proc(f: string) {
	switch {
	case strings.has_suffix(f, ".nscn"): request_open(f); search_note_file(f)
	case strings.has_suffix(f, ".ks"):   open_script(f); search_note_file(f)
	case strings.has_suffix(f, ".nlf"):
		tr_scan()
		for t, i in tr.files { if t == f { tr_save(); tr_load(i) } }
		ed.tab = .Text
	case strings.has_suffix(f, ".png"), strings.has_suffix(f, ".jpg"), strings.has_suffix(f, ".jpeg"), strings.has_suffix(f, ".bmp"):
		n := ed.selected
		if n != nil && (engine.is_sprite(n) || n.kind == .TileMap || n.kind == .Mesh3D) {
			if tex := engine.load_texture(f); tex != nil {
				n.texture = tex
				ed.synced_for = nil
				mark_changed(true)
			}
		} else { set_status("Select a Sprite2D first to assign %s", f) }
	case engine.is_model_file(f):
		n := ed.selected
		if n != nil && n.kind == .Mesh3D { assign_model(n, f) } else { set_status("Select a Mesh3D first to assign %s", f) }
	case strings.has_suffix(f, ".ttf"):
		n := ed.selected
		if n != nil && n.kind == .Label { n.font_path = strings.clone(f); ed.synced_for = nil; mark_changed(true) }
		else { set_status("Select a Label first to assign %s", f) }
	}
}

// ---------------- console ----------------

console_panel :: proc(ctx: ^mu.Context) {
	nprob := 0
	if ed.doc != nil { nprob = len(ed.doc.diags) }
	mu.layout_row(ctx, {90, 130, 110, 90, 90, -176, 104, 28, 28}, 26)
	if console_tab(ctx, T("Output"), ed.console_tab == 0) { ed.console_tab = 0 }
	if console_tab(ctx, fmt.tprintf(T("Problems %d"), nprob), ed.console_tab == 1) { ed.console_tab = 1 }
	if console_tab(ctx, fmt.tprintf(T("Events %d"), len(ed.events)), ed.console_tab == 2) { ed.console_tab = 2 }
	if console_tab(ctx, T("Live"), ed.console_tab == 3) { ed.console_tab = 3 }
	if console_tab(ctx, dbg.paused ? fmt.tprintf("%s *", T("Debug")) : T("Debug"), ed.console_tab == DEBUG_TAB) { ed.console_tab = DEBUG_TAB }
	if ed.console_tab == 0 {
		tbox(ctx, ed.log_filter[:], &ed.log_filter_len)
		if ed.log_filter_len == 0 && ctx.focus_id == 0 {
			rr := ctx.last_rect
			mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Small]), T("Filter output..."), {rr.x + 8, rr.y + 6}, mu_col(C_TEXT_DIM))
		}
		levels := [3]string{T("All messages"), T("Warnings+"), T("Errors only")}
		if console_tab(ctx, levels[ed.log_level], ed.log_level > 0) { ed.log_level = (ed.log_level + 1) % 3 }
		if icon_button(ctx, IC_COPY, T("Copy the output")) { SDL.SetClipboardText(strings.clone_to_cstring(ed.log_text, context.temp_allocator)); set_status("Output copied") }
	} else { mu.layout_next(ctx); mu.layout_next(ctx); mu.layout_next(ctx) }
	if icon_button(ctx, IC_TRASH, T("Clear")) { if ed.console_tab == 2 { clear_events() } else { delete(ed.log_text); ed.log_text = "" } }

	if ed.console_tab == 2 { events_panel(ctx); return }
	if ed.console_tab == 3 { live_panel(ctx); return }
	if ed.console_tab == DEBUG_TAB { debug_panel(ctx); return }

	if ed.console_tab == 1 {
		mu.layout_row(ctx, {-1}, 22)
		if ed.doc == nil || len(ed.doc.diags) == 0 {
			mu.label(ctx, ed.doc == nil ? T("Open a script to see its problems.") : T("No problems found in the open script."))
			return
		}
		for dg, i in ed.doc.diags {
			mu.push_id(ctx, uintptr(i))
			r := mu.layout_next(ctx)
			id := mu.get_id(ctx, "diag")
			mu.update_control(ctx, id, r, {})
			hovered := ctx.hover_id == id
			if hovered { mu_fill_round(ctx, r, 4, mu_col({36, 40, 51, 255})) }
			ic := dg.sev == .Error ? IC_ERROR : (dg.sev == .Warning ? IC_WARNING : IC_INFO)
			col := dg.sev == .Error ? C_ERR : (dg.sev == .Warning ? C_WARN : C_ACCENT)
			mu.draw_icon(ctx, ic, {r.x + 6, r.y + 3, 16, 16}, mu_col(col))
			th := ctx.text_height(ctx.style.font)
			mu.draw_text(ctx, ctx.style.font, fmt.tprintf("%s:%d   %s", ed.doc.path, dg.line + 1, dg.msg), {r.x + 28, r.y + (r.h - th) / 2}, mu_col(C_TEXT))
			if hovered {
				badge, label := C_ERR, T("Error")
				if dg.sev == .Warning { badge, label = C_WARN, T("Warning") } else if dg.sev == .Info { badge, label = C_ACCENT, T("Note") }
				ed.card, ed.card_on = Card{icon = label, badge = badge, desc = dg.msg, hint = dg.hint}, true
				mx, my: i32
				mouse_state(&mx, &my)
				ed.card_pos = {mx + 12, my - 150}
			}
			if ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == id { goto_line(ed.doc, dg.line) }
			mu.pop_id(ctx)
		}
		return
	}

	mu.layout_row(ctx, {-1}, 0)
	if ed.log_text == "" && !ed.playing { mu.label(ctx, T("Play (F5) runs the game from its main scene (F6: only the open scene); its output appears here.")) }
	filt := strings.to_lower(string(ed.log_filter[:ed.log_filter_len]), context.temp_allocator)
	shown := 0
	for line, li in strings.split_lines(ed.log_text, context.temp_allocator) {
		if line == "" { continue }
		lv := log_line_level(line)
		if lv < ed.log_level { continue }
		if filt != "" && !strings.contains(strings.to_lower(line, context.temp_allocator), filt) { continue }
		shown += 1
		log_row(ctx, line, li, lv)
	}
	if shown == 0 && ed.log_text != "" { mu.layout_row(ctx, {-1}, 0); mu.label(ctx, T("No messages match the filter.")) }
	if ed.log_scroll {
		cnt := mu.get_current_container(ctx)
		cnt.scroll.y = cnt.content_size.y
		ed.log_scroll = false
	}
}

// 0 info, 1 warning, 2 error (decided from the words in the line).
log_line_level :: proc(line: string) -> int {
	l := strings.to_lower(line, context.temp_allocator)
	if strings.contains(l, "error") || strings.contains(l, "panic") || strings.contains(l, "failed") { return 2 }
	if strings.contains(l, "warn") { return 1 }
	return 0
}

// Finds "path.ks:12" in a log line (what runtime errors print). Returns the script path and the 0-based line.
log_location :: proc(line: string) -> (path: string, ln: int, ok: bool) {
	i := strings.index(line, ".ks:")
	if i < 0 { return }
	s := i
	for s > 0 && line[s - 1] != ' ' && line[s - 1] != '(' && line[s - 1] != '[' && line[s - 1] != '"' { s -= 1 }
	e := i + 4
	n := 0
	for e < len(line) && line[e] >= '0' && line[e] <= '9' { n = n * 10 + int(line[e] - '0'); e += 1 }
	if e == i + 4 { return }
	return line[s:i + 3], max(n - 1, 0), true
}

// One output line: coloured by level, clickable when it names a script position.
log_row :: proc(ctx: ^mu.Context, line: string, idx: int, level: int) {
	mu.push_id(ctx, uintptr(idx))
	defer mu.pop_id(ctx)
	mu.layout_row(ctx, {-1}, 20)
	r := mu.layout_next(ctx)
	id := mu.get_id(ctx, "log")
	path, ln, has_loc := log_location(line)
	if has_loc { mu.update_control(ctx, id, r, {}) }
	hov := has_loc && ctx.hover_id == id
	if hov { mu_fill_round(ctx, r, 4, mu_col({36, 40, 51, 255})); ed.cursor = .Hand }
	col := level == 2 ? C_ERR : (level == 1 ? C_WARN : C_TEXT)
	th := ctx.text_height(ctx.style.font)
	if level > 0 { mu.draw_icon(ctx, level == 2 ? IC_ERROR : IC_WARNING, {r.x + 2, r.y + 2, 16, 16}, mu_col(col)) }
	mu.draw_text(ctx, ctx.style.font, line, {r.x + 22, r.y + (r.h - th) / 2}, mu_col(col))
	if hov { ui_tip(&ed.ui, id, r, true, fmt.tprintf(T("Open %s"), path)) }
	if has_loc && ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == id {
		open_script(path)
		if ed.doc != nil { goto_line(ed.doc, ln) }
	}
}

console_tab :: proc(ctx: ^mu.Context, label: string, active: bool) -> bool {
	id := mu.get_id(ctx, label)
	r := mu.layout_next(ctx)
	mu.update_control(ctx, id, r, {})
	hovered := ctx.hover_id == id
	if active { mu_fill_round(ctx, r, 5, mu_col(C_ACCENT_BG)) } else if hovered { mu_fill_round(ctx, r, 5, mu_col({36, 40, 51, 255})) }
	mu.draw_control_text(ctx, label, r, .TEXT, {})
	return ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == id
}

goto_line :: proc(d: ^Doc, line: int) {
	ed.tab = .Script
	ed.code_focus = true
	d.cy = clamp(line, 0, len(d.lines) - 1)
	d.cx, d.ax, d.ay = 0, 0, d.cy
	d.reveal = true
}

// ---------------- inspector ----------------

set_buf :: proc(buf: []u8, len_: ^int, s: string) {
	n := min(len(buf), len(s))
	copy(buf, s[:n])
	len_^ = n
}

is_ctl_kind :: proc(n: ^Node) -> bool { return n.kind == .TouchButton || n.kind == .Joystick }

is_joint :: proc(n: ^Node) -> bool { return n.kind == .Joint2D || n.kind == .Joint3D }

sync_buffers :: proc(n: ^Node) {
	set_buf(ed.name_buf[:], &ed.name_len, n.name)
	set_buf(ed.script_buf[:], &ed.script_len, n.script_path)
	text, _ := strings.replace_all(n.text, "\n", "\\n", context.temp_allocator)
	set_buf(ed.text_buf[:], &ed.text_len, n.kind == .AnimatedSprite2D ? n.animations : (n.kind == .TileMap ? n.solid_tiles : (is_joint(n) ? n.joint.a : text)))
	set_buf(ed.font_buf[:], &ed.font_len, is_ctl_kind(n) ? n.action : (is_joint(n) ? n.joint.b : n.font_path))
	set_buf(ed.tex_buf[:], &ed.tex_len, n.texture != nil ? n.texture.path : "")
	set_buf(ed.model_buf[:], &ed.model_len, n.model_path)
	set_buf(ed.bone_buf[:], &ed.bone_len, n.bone)
	for i in 0 ..< MAX_EXPORTS { ed.exp_len[i] = 0 }
	for m, i in script_exports(n) { if i < MAX_EXPORTS { set_buf(ed.exp_buf[i][:], &ed.exp_len[i], n.script_vars[m.name] or_else "") } }
	ed.synced_for = n
}

edit_text :: proc(ctx: ^mu.Context, label: string, buf: []u8, len_: ^int) -> mu.Result_Set {
	mu.layout_row(ctx, {LABEL_W, -1}, 0)
	prop_label(ctx, label)
	return tbox(ctx, buf, len_)
}

// Text field. When it just got the focus its whole text is selected (so typing replaces it); disable in View > Editing.
tbox :: proc(ctx: ^mu.Context, buf: []u8, len_: ^int) -> mu.Result_Set {
	@(static) last_focus: mu.Id
	id := mu.get_id(ctx, uintptr(raw_data(buf)))
	res := mu.textbox(ctx, buf, len_)
	if ctx.focus_id == id {
		if last_focus != id { last_focus = id; if !ed.select_off && len_^ > 0 { ctx.textbox_state.selection = {len_^, 0} } }
	} else if last_focus == id { last_focus = 0 }
	return res
}

// Number field: drag sideways to change, double-click to type a value.
num :: proc(ctx: ^mu.Context, v: ^f32, step: f32, fmt_s: string) -> mu.Result_Set {
	@(static) last_id: mu.Id
	@(static) last_ms: u64
	@(static) press_id: mu.Id
	@(static) press_pos: mu.Vec2
	@(static) num_editing: mu.Id
	id := mu.get_id(ctx, uintptr(v))
	forced := false
	fake_press := false
	if ed.edit_double_click { // a second quick click types the value
		if ctx.mouse_pressed_bits == {.LEFT} && ctx.hover_id == id {
			now := sdl_ticks()
			if last_id == id && now - last_ms < 450 { ctx.key_down_bits += {.SHIFT}; forced = true; last_id = 0 } else { last_id, last_ms = id, now }
		}
	} else { // a click that does not drag types the value; dragging still changes it
		if ctx.mouse_pressed_bits == {.LEFT} && ctx.hover_id == id && ctx.number_edit_id != id { press_id, press_pos = id, ctx.mouse_pos }
		if press_id == id && .LEFT not_in ctx.mouse_down_bits && ctx.mouse_pressed_bits == {} {
			d := ctx.mouse_pos - press_pos
			if abs(d.x) <= 3 && abs(d.y) <= 3 && ctx.hover_id == id { ctx.key_down_bits += {.SHIFT}; ctx.mouse_pressed_bits = {.LEFT}; forced, fake_press = true, true }
			press_id = 0
		}
	}
	res := mu.number(ctx, v, step, fmt_s)
	if ctx.number_edit_id == id {
		if num_editing != id { num_editing = id; if !ed.select_off { ctx.textbox_state.selection = {ctx.number_edit_len, 0} } }
	} else if num_editing == id { num_editing = 0 }
	if forced { ctx.key_down_bits -= {.SHIFT} }
	if fake_press { ctx.mouse_pressed_bits = {} }
	if ctx.hover_id == id && ctx.number_edit_id != id { ed.cursor = .SizeWE }
	if ctx.number_edit_id == id { ed.cursor = .IBeam }
	return res
}

// Widths for a label + n equal fields (microui needs explicit widths: a bare -1 would swallow the whole row).
field_widths :: proc(ctx: ^mu.Context, n: int, out: []i32) {
	body := mu.get_current_container(ctx).body.w
	avail := body - LABEL_W - i32(n + 1) * ctx.style.spacing - 2 * ctx.style.padding
	w := max(avail / i32(n), 24)
	out[0] = LABEL_W
	for i in 1 ..= n { out[i] = w }
}

edit_vec2 :: proc(ctx: ^mu.Context, label: string, v: ^Vec2, step: f32) -> bool {
	w: [3]i32
	field_widths(ctx, 2, w[:])
	mu.layout_row(ctx, w[:], 0)
	prop_label(ctx, label)
	a := .CHANGE in num(ctx, &v.x, step, "%.1f")
	b := .CHANGE in num(ctx, &v.y, step, "%.1f")
	return a || b
}

edit_vec3 :: proc(ctx: ^mu.Context, label: string, v: ^[3]f32, step: f32, fmt_s := "%.2f") -> bool {
	w: [4]i32
	field_widths(ctx, 3, w[:])
	mu.layout_row(ctx, w[:], 0)
	prop_label(ctx, label)
	a := .CHANGE in num(ctx, &v.x, step, fmt_s)
	b := .CHANGE in num(ctx, &v.y, step, fmt_s)
	c := .CHANGE in num(ctx, &v.z, step, fmt_s)
	return a || b || c
}

edit_float :: proc(ctx: ^mu.Context, label: string, v: ^f32, step: f32, fmt_s := "%.2f") -> bool {
	mu.layout_row(ctx, {LABEL_W, -1}, 0)
	prop_label(ctx, label)
	return .CHANGE in num(ctx, v, step, fmt_s)
}

// 32 layer checkboxes (two rows of 16; the first is layer 1).
edit_layers :: proc(ctx: ^mu.Context, label: string, bits: ^u32) -> bool {
	changed := false
	mu.push_id(ctx, label)
	mu.layout_row(ctx, {-1}, 0)
	mu.label(ctx, fmt.tprintf("%s  (%d ... %d)", label, 1, 32))
	for row in 0 ..< 2 {
		w: [16]i32
		for i in 0 ..< 16 { w[i] = 18 }
		mu.layout_row(ctx, w[:], 0)
		for i in 0 ..< 16 {
			idx := u32(row * 16 + i)
			on := (bits^ >> idx) & 1 != 0
			mu.push_id(ctx, uintptr(idx + 1))
			if .CHANGE in mu.checkbox(ctx, "", &on) {
				if on { bits^ |= u32(1) << idx } else { bits^ &= ~(u32(1) << idx) }
				changed = true
			}
			mu.pop_id(ctx)
		}
	}
	named := strings.builder_make(context.temp_allocator)
	for nm, i in engine.g.project.layer_names {
		if nm != "" && (bits^ >> u32(i)) & 1 != 0 { fmt.sbprintf(&named, "%s%d %s", strings.builder_len(named) > 0 ? ", " : "", i + 1, nm) }
	}
	if strings.builder_len(named) > 0 { mu.layout_row(ctx, {-1}, 0); mu.label(ctx, strings.to_string(named)) } // names from Project settings > Physics
	mu.pop_id(ctx)
	return changed
}

// "Shape" row of a 2D node: box -> circle -> polygon (polygons only where there are points to edit).
edit_outline_kind :: proc(ctx: ^mu.Context, n: ^Node) -> bool {
	mu.layout_row(ctx, {LABEL_W, -1}, 0)
	mu.label(ctx, T("Shape"))
	if .SUBMIT not_in mu.button(ctx, fmt.tprintf(T("%s  (click: next)"), engine.OUTLINE_NAMES[n.outline])) { return false }
	forms := n.kind == .Shape2D || n.kind == .Zone2D ? len(engine.Outline2D) : 2
	n.outline = engine.Outline2D((int(n.outline) + 1) % forms)
	if n.outline == .Polygon { outline_seed(n) }
	return true
}

edit_color :: proc(ctx: ^mu.Context, label: string, c: ^engine.Color) -> bool {
	return color_row(ctx, label, c)
}

inspector_panel :: proc(ctx: ^mu.Context) {
	in_inspector = true
	defer in_inspector = false
	n := ed.selected
	if n == nil { mu.label(ctx, T("Nothing selected")); return }
	if ed.synced_for != n { sync_buffers(n) }
	if len(sel_multi) > 1 { mu.layout_row(ctx, {-1}, 0); mu.label(ctx, fmt.tprintf(T("%d nodes selected: edits apply to all"), len(sel_multi))) }

	if .ACTIVE in mu.header(ctx, T("Node"), {.EXPANDED}) {
		if .CHANGE in edit_text(ctx, T("Name"), ed.name_buf[:], &ed.name_len) {
			new_name := string(ed.name_buf[:ed.name_len])
			if valid_name(n, new_name) {
				n.name = strings.clone(new_name)
				mark_changed()
			}
		}
		mu.layout_row(ctx, {LABEL_W, -1}, 0)
		mu.label(ctx, T("Type"))
		mu.label(ctx, engine.NODE_KIND_NAMES[n.kind])
		visible := n.visible
		mu.layout_row(ctx, {LABEL_W, -1}, 0)
		mu.label(ctx, T("Visible"))
		if .CHANGE in mu.checkbox(ctx, "", &visible) { n.visible = visible; mark_changed(true) }
		keeps := n.while_paused
		mu.layout_row(ctx, {LABEL_W, -1}, 0)
		mu.label(ctx, T("While paused"))
		if .CHANGE in mu.checkbox(ctx, "", &keeps) { n.while_paused = keeps; mark_changed(true) }
	}

	if engine.is_2d(n) && .ACTIVE in mu.header(ctx, T("Transform"), {.EXPANDED}) {
		changed := false
		changed |= edit_vec2(ctx, T("Position"), &n.position, 1)
		changed |= edit_float(ctx, T("Rotation"), &n.rotation, 0.5, T("%.1f deg"))
		changed |= edit_vec2(ctx, T("Scale"), &n.scale, 0.01)
		z := f32(n.z_index)
		if edit_float(ctx, T("Z index"), &z, 0.1, "%.0f") { n.z_index = int(z); changed = true }
		if changed { mark_changed() }
	}

	if engine.body2d_capable(n) && .ACTIVE in mu.header(ctx, T("Physics 2D"), {.EXPANDED}) {
		changed := false
		mu.layout_row(ctx, {LABEL_W, -1}, 0)
		mu.label(ctx, T("Body"))
		if .SUBMIT in mu.button(ctx, fmt.tprintf(T("%s  (click: next)"), engine.BODY_NAMES[n.body])) {
			n.body = engine.Body_Mode((int(n.body) + 1) % len(engine.Body_Mode))
			changed = true
		}
		if n.body != .None {
			if n.kind != .Shape2D { changed |= edit_outline_kind(ctx, n) } // Shape2D has its own section for that
			changed |= edit_float(ctx, T("Mass"), &n.mass, 0.05)
			changed |= edit_float(ctx, T("Friction"), &n.friction, 0.01)
			changed |= edit_float(ctx, T("Bounce"), &n.bounce, 0.01)
			n.mass = max(n.mass, 0.001); n.friction = max(n.friction, 0); n.bounce = clamp(n.bounce, 0, 1)
		}
		if changed { mark_changed() }
	}
	if engine.has_layers(n) {
		if .ACTIVE in mu.header(ctx, T("Collision layers"), {}) {
			changed := edit_layers(ctx, T("Layer (what I am)"), &n.layer)
			changed |= edit_layers(ctx, n.kind == .Zone2D ? T("Mask (what I detect)") : T("Mask (what I hit)"), &n.mask)
			if changed { mark_changed() }
		}
	}

	if engine.is_3d(n) && .ACTIVE in mu.header(ctx, T("Transform 3D"), {.EXPANDED}) {
		changed := false
		changed |= edit_vec3(ctx, T("Position"), &n.pos3, 0.05)
		changed |= edit_vec3(ctx, T("Rotation"), &n.rot3, 0.5, "%.1f")
		changed |= edit_vec3(ctx, T("Scale"), &n.scale3, 0.01)
		if names := n.parent != nil && n.parent.kind == .Mesh3D ? engine.bone_names(n.parent.model) : nil; len(names) > 0 || n.bone != "" {
			if .SUBMIT in picker_field(ctx, T("Bone"), ed.bone_buf[:], &ed.bone_len, .Name, T("Choose the bone it follows"), names) {
				name := string(ed.bone_buf[:ed.bone_len])
				if name == "" || engine.bone_find(n.parent != nil ? n.parent.model : nil, name) >= 0 {
					engine.node_set_bone(n, name)
					mark_changed(true)
				} else {
					set_status("the model has no bone '%s'", name)
					set_buf(ed.bone_buf[:], &ed.bone_len, n.bone)
				}
			}
		}
		if changed { mark_changed() }
	}

	#partial switch n.kind {
	case .Mesh3D:
		if .ACTIVE in mu.header(ctx, "Mesh3D", {.EXPANDED}) {
			changed := false
			mu.layout_row(ctx, {LABEL_W, -1}, 0)
			mu.label(ctx, T("Shape"))
			if .SUBMIT in mu.button(ctx, fmt.tprintf(T("%s  (click: next)"), engine.SHAPE_NAMES[n.shape])) {
				n.shape = engine.Mesh_Shape((int(n.shape) + 1) % len(engine.Mesh_Shape))
				changed = true
			}
			if .SUBMIT in picker_field(ctx, T("Model"), ed.model_buf[:], &ed.model_len, .File, T("Choose a 3D model"), []string{".glb", ".gltf", ".obj"}) {
				assign_model(n, string(ed.model_buf[:ed.model_len]))
			}
			if n.model != nil && n.model.rig != nil && len(n.model.rig.clips) > 0 {
				mu.layout_row(ctx, {LABEL_W, -1}, 0)
				mu.label(ctx, T("Animation"))
				clips := n.model.rig.clips[:]
				now := engine.clip_find(n.model, n.animation)
				if .SUBMIT in mu.button(ctx, fmt.tprintf(T("%s  (click: next)"), now < 0 ? T("(none)") : clips[now].name)) {
					engine.mesh_play(n, now + 1 < len(clips) ? clips[now + 1].name : "", 0)
					changed = true
				}
				if now >= 0 {
					loop := n.loop_anim
					mu.layout_row(ctx, {LABEL_W, -1}, 0)
					mu.label(ctx, T("Loop"))
					if .CHANGE in mu.checkbox(ctx, "", &loop) { n.loop_anim = loop; changed = true }
					changed |= edit_float(ctx, T("Speed"), &n.play_speed, 0.01)
				}
			}
			if n.model != nil && n.model.rig != nil && len(n.model.rig.morphs) > 0 {
				mu.layout_row(ctx, {-1}, 0)
				mu.label(ctx, T("Morphs"))
				for m in n.model.rig.morphs {
					v, _ := engine.node_get_morph(n, m.name)
					mu.layout_row(ctx, {LABEL_W, -1}, 0)
					prop_label(ctx, m.name)
					mu.push_id(ctx, m.name)
					if .CHANGE in mu.slider(ctx, &v, min(v, 0), max(v, 1), 0.01, "%.2f") { engine.node_set_morph(n, m.name, v); changed = true }
					mu.pop_id(ctx)
				}
			}
			changed |= edit_vec3(ctx, T("Size"), &n.size3, 0.05)
			changed |= edit_color(ctx, T("Color"), &n.color)
			if edit_float(ctx, T("Glow"), &n.glow, 0.02) { n.glow = max(n.glow, 0); changed = true }
			if .SUBMIT in picker_field(ctx, T("Texture"), ed.tex_buf[:], &ed.tex_len, .File, T("Choose an image"), []string{".png", ".jpg", ".jpeg", ".bmp"}) {
				path := string(ed.tex_buf[:ed.tex_len])
				if path == "" { n.texture = nil; mark_changed(true) } else if tex := engine.load_texture(path); tex != nil { n.texture = tex; mark_changed(true) } else { set_status("texture not found: %s", path) }
			}
			if n.texture != nil || n.model != nil { changed |= edit_vec2(ctx, T("Repeat"), &n.texture_repeat, 0.1) }
			mu.layout_row(ctx, {LABEL_W, -1}, 0)
			mu.label(ctx, T("Body"))
			if .SUBMIT in mu.button(ctx, fmt.tprintf(T("%s  (click: next)"), engine.BODY_NAMES[n.body])) {
				n.body = engine.Body_Mode((int(n.body) + 1) % len(engine.Body_Mode))
				changed = true
			}
			if n.body != .None {
				changed |= edit_float(ctx, T("Mass"), &n.mass, 0.05)
				changed |= edit_float(ctx, T("Friction"), &n.friction, 0.01)
				changed |= edit_float(ctx, T("Bounce"), &n.bounce, 0.01)
				n.mass = max(n.mass, 0.001); n.friction = max(n.friction, 0); n.bounce = clamp(n.bounce, 0, 1)
			}
			if changed { mark_changed() }
		}
	case .Zone3D:
		if .ACTIVE in mu.header(ctx, "Zone3D", {.EXPANDED}) {
			changed := false
			mu.layout_row(ctx, {LABEL_W, -1}, 0)
			mu.label(ctx, T("Shape"))
			if .SUBMIT in mu.button(ctx, fmt.tprintf(T("%s  (click: next)"), engine.SHAPE_NAMES[n.shape])) {
				n.shape = engine.Mesh_Shape((int(n.shape) + 1) % len(engine.Mesh_Shape))
				changed = true
			}
			changed |= edit_vec3(ctx, T("Size"), &n.size3, 0.05)
			if changed { mark_changed() }
		}
	case .Walker2D:
		if .ACTIVE in mu.header(ctx, "Walker2D", {.EXPANDED}) {
			c := edit_float(ctx, T("Radius"), &n.radius, 0.5)
			c |= edit_float(ctx, T("Height"), &n.height, 0.5)
			c |= edit_float(ctx, T("Gravity"), &n.gravity, 5, "%.0f")
			c |= edit_float(ctx, T("Max slope"), &n.max_slope, 0.5, T("%.0f deg"))
			n.radius = max(n.radius, 0.5); n.height = max(n.height, n.radius * 2); n.max_slope = clamp(n.max_slope, 1, 88)
			if c { mark_changed() }
		}
	case .Walker3D:
		if .ACTIVE in mu.header(ctx, "Walker3D", {.EXPANDED}) {
			c := edit_float(ctx, T("Radius"), &n.radius, 0.01)
			c |= edit_float(ctx, T("Height"), &n.height, 0.02)
			c |= edit_float(ctx, T("Gravity"), &n.gravity, 0.1)
			c |= edit_float(ctx, T("Max slope"), &n.max_slope, 0.5, T("%.0f deg"))
			n.radius = max(n.radius, 0.05); n.height = max(n.height, n.radius * 2 + 0.05)
			if c { mark_changed() }
		}
	case .Camera3D:
		if .ACTIVE in mu.header(ctx, "Camera3D", {.EXPANDED}) {
			c := edit_float(ctx, "FOV", &n.fov, 0.5, T("%.0f deg"))
			c |= edit_float(ctx, T("Near"), &n.near_clip, 0.01)
			c |= edit_float(ctx, T("Far"), &n.far_clip, 1, "%.0f")
			n.fov = clamp(n.fov, 5, 170); n.near_clip = max(n.near_clip, 0.001)
			if c { mark_changed() }
		}
	case .Sun3D:
		if .ACTIVE in mu.header(ctx, "Sun3D", {.EXPANDED}) {
			c := edit_float(ctx, T("Energy"), &n.energy, 0.02)
			b := f32(n.bands)
			if edit_float(ctx, T("Bands"), &b, 0.1, "%.0f") { n.bands = clamp(int(b), 0, 16); c = true }
			c |= edit_color(ctx, T("Color"), &n.color)
			mu.layout_row(ctx, {-1}, 0)
			mu.label(ctx, T("The sun shines along its -Z. Bands 0 = smooth, 3-5 = soft toon."))
			c |= edit_float(ctx, T("Shadow"), &n.shadow, 0.01)
			c |= edit_float(ctx, T("Shadow range"), &n.shadow_range, 0.5, "%.0f")
			n.shadow, n.shadow_range = clamp(n.shadow, 0, 1), max(n.shadow_range, 0)
			if c { mark_changed() }
		}
	case .Lamp3D:
		if .ACTIVE in mu.header(ctx, "Lamp3D", {.EXPANDED}) {
			c := edit_float(ctx, T("Energy"), &n.energy, 0.02)
			c |= edit_float(ctx, T("Range"), &n.radius, 0.05)
			c |= edit_color(ctx, T("Color"), &n.color)
			c |= edit_float(ctx, T("Shadow"), &n.shadow, 0.01)
			n.energy, n.radius, n.shadow = max(n.energy, 0), max(n.radius, 0), clamp(n.shadow, 0, 1)
			if c { mark_changed() }
		}
	case .Sky3D:
		if .ACTIVE in mu.header(ctx, "Sky3D", {.EXPANDED}) {
			c := edit_color(ctx, T("Top"), &n.color)
			c |= edit_color(ctx, T("Bottom"), &n.color2)
			c |= edit_float(ctx, T("Ambient"), &n.energy, 0.02)
			c |= edit_float(ctx, T("Fog"), &n.fog, 0.001, "%.3f")
			if c { mark_changed() }
		}
	case .ColorRect:
		if .ACTIVE in mu.header(ctx, "ColorRect", {.EXPANDED}) {
			c1 := edit_vec2(ctx, T("Size"), &n.size, 1)
			c2 := edit_color(ctx, T("Color"), &n.color)
			if c1 || c2 { mark_changed() }
		}
	case .Sprite2D:
		if .ACTIVE in mu.header(ctx, "Sprite2D", {.EXPANDED}) {
			if .SUBMIT in picker_field(ctx, T("Texture"), ed.tex_buf[:], &ed.tex_len, .File, T("Choose an image"), []string{".png", ".jpg", ".jpeg", ".bmp"}) {
				path := string(ed.tex_buf[:ed.tex_len])
				if tex := engine.load_texture(path); tex != nil { n.texture = tex; mark_changed(true) } else { set_status("texture not found: %s", path) }
			}
			mu.layout_row(ctx, {LABEL_W, -1}, 0)
			mu.label(ctx, T("(Pick with the button, type + Enter, or click an image in Files)"))
			c0 := edit_vec2(ctx, T("Size"), &n.size, 1)
			centered := n.centered
			mu.layout_row(ctx, {LABEL_W, -1}, 0)
			mu.label(ctx, T("Centered"))
			c1 := .CHANGE in mu.checkbox(ctx, "", &centered)
			n.centered = centered
			c2 := edit_color(ctx, T("Modulate"), &n.color)
			if c0 || c1 || c2 { mark_changed() }
		}
	case .TileMap:
		if .ACTIVE in mu.header(ctx, "TileMap", {.EXPANDED}) {
			if .SUBMIT in picker_field(ctx, T("Tileset"), ed.tex_buf[:], &ed.tex_len, .File, T("Choose a tileset image"), []string{".png", ".jpg", ".jpeg", ".bmp"}) {
				path := string(ed.tex_buf[:ed.tex_len])
				if tex := engine.load_texture(path); tex != nil { n.texture = tex; mark_changed(true) } else { set_status("texture not found: %s", path) }
			}
			if edit_vec2(ctx, T("Tile size"), &n.tile_size, 1) { n.tile_size = {max(n.tile_size.x, 1), max(n.tile_size.y, 1)}; mark_changed() }
			if .SUBMIT in edit_text(ctx, T("Solid ids"), ed.text_buf[:], &ed.text_len) {
				engine.tm_set_solid(n, string(ed.text_buf[:ed.text_len]))
				mark_changed(true)
			}
			pt := f32(ed.paint_tile)
			if edit_float(ctx, T("Paint tile"), &pt, 0.1, "%.0f") { ed.paint_tile = max(int(pt), 0) }
			mu.layout_row(ctx, {-1}, 0)
			mu.label(ctx, T("Paint tool (B): click = place, Shift+click = erase"))
			mu.label(ctx, fmt.tprintf(T("Tiles: %d   Tileset columns: %d"), len(n.tiles), engine.tm_columns(n)))
		}
	case .AnimatedSprite2D:
		if .ACTIVE in mu.header(ctx, "AnimatedSprite2D", {.EXPANDED}) {
			if .SUBMIT in picker_field(ctx, T("Texture"), ed.tex_buf[:], &ed.tex_len, .File, T("Choose an image"), []string{".png", ".jpg", ".jpeg", ".bmp"}) {
				path := string(ed.tex_buf[:ed.tex_len])
				if tex := engine.load_texture(path); tex != nil { n.texture = tex; mark_changed(true) } else { set_status("texture not found: %s", path) }
			}
			hf, vf, fr, fps := f32(n.hframes), f32(n.vframes), f32(n.frame), n.fps
			c := false
			if edit_float(ctx, T("H frames"), &hf, 0.1, "%.0f") { n.hframes = clamp(int(hf), 1, 1024); c = true }
			if edit_float(ctx, T("V frames"), &vf, 0.1, "%.0f") { n.vframes = clamp(int(vf), 1, 1024); c = true }
			if edit_float(ctx, T("Frame"), &fr, 0.1, "%.0f") { n.frame = clamp(int(fr), 0, engine.frame_count(n) - 1); n.animation = ""; c = true }
			if edit_float(ctx, "FPS", &fps, 0.1, "%.1f") { n.fps = max(fps, 0); c = true }
			if .SUBMIT in edit_text(ctx, T("Anims"), ed.text_buf[:], &ed.text_len) {
				n.animations = strings.clone(string(ed.text_buf[:ed.text_len]))
				mark_changed(true)
			}
			mu.layout_row(ctx, {LABEL_W, -1}, 0)
			mu.label(ctx, T("(name:from-to, ... then Enter)"))
			if c { mark_changed() }
		}
	case .Joint2D, .Joint3D:
		if .ACTIVE in mu.header(ctx, engine.NODE_KIND_NAMES[n.kind], {.EXPANDED}) {
			fine: f32 = n.kind == .Joint3D ? 0.02 : 1 // metres against pixels
			j := &n.joint
			c := false
			mu.layout_row(ctx, {LABEL_W, -1}, 0)
			mu.label(ctx, T("Type"))
			if .SUBMIT in mu.button(ctx, fmt.tprintf(T("%s  (click: next)"), engine.JOINT_NAMES[j.type])) {
				for { j.type = engine.Joint_Kind((int(j.type) + 1) % len(engine.Joint_Kind)); if engine.joint_kind_ok(n, j.type) { break } }
				c = true
			}
			if .SUBMIT in picker_field(ctx, T("Body a"), ed.text_buf[:], &ed.text_len, .Node, T("Choose the body that moves"), nil, n) {
				engine.joint_set_prop(n, "a", string(ed.text_buf[:ed.text_len]))
				mark_changed(true)
			}
			if .SUBMIT in picker_field(ctx, T("Body b"), ed.font_buf[:], &ed.font_len, .Node, T("Choose what it hangs from"), nil, n) {
				engine.joint_set_prop(n, "b", string(ed.font_buf[:ed.font_len]))
				mark_changed(true)
			}
			mu.layout_row(ctx, {-1}, 0)
			mu.label(ctx, T("a moves, b = what it hangs from (empty = world). Enter applies"))
			collide := j.collide
			mu.layout_row(ctx, {LABEL_W, -1}, 0)
			mu.label(ctx, T("Collide"))
			if .CHANGE in mu.checkbox(ctx, "", &collide) { j.collide = collide; c = true }
			c |= edit_vec2(ctx, T("Limit"), &j.limit, j.type == .Slider ? 0.5 * fine : 0.5)
			c |= edit_float(ctx, T("Motor"), &j.motor_speed, j.type == .Slider ? fine : 1)
			c |= edit_float(ctx, T("Motor max"), &j.motor_force, 10, "%.0f")
			c |= edit_float(ctx, T("Length"), &j.length, fine, n.kind == .Joint3D ? "%.2f" : "%.0f")
			c |= edit_float(ctx, T("Hertz"), &j.hertz, 0.05)
			c |= edit_float(ctx, T("Damping"), &j.damping, 0.01)
			c |= edit_float(ctx, T("Break force"), &j.break_force, 10, "%.0f")
			j.break_force = max(j.break_force, 0)
			j.motor_force, j.length, j.hertz, j.damping = max(j.motor_force, 0), max(j.length, 0), max(j.hertz, 0), max(j.damping, 0)
			if c { mark_changed() }
		}
	case .Shape2D, .Zone2D:
		if .ACTIVE in mu.header(ctx, engine.NODE_KIND_NAMES[n.kind], {.EXPANDED}) {
			if edit_outline_kind(ctx, n) { mark_changed(true) }
			if n.outline == .Polygon {
				mu.layout_row(ctx, {-1}, 74)
				mu.text(ctx, fmt.tprintf(T("%d points. Drag them in the view; Ctrl+click an edge to add one, or a point to remove it."), len(n.points)))
			} else if edit_vec2(ctx, T("Size"), &n.size, 1) { n.size = {max(n.size.x, 0), max(n.size.y, 0)}; mark_changed() }
			if n.kind == .Shape2D && edit_color(ctx, T("Color"), &n.color) { mark_changed() } // a zone is never drawn
		}
	case .TouchButton:
		if .ACTIVE in mu.header(ctx, "TouchButton", {.EXPANDED}) {
			c := edit_vec2(ctx, T("Size"), &n.size, 1)
			if .CHANGE in edit_text(ctx, T("Text"), ed.text_buf[:], &ed.text_len) {
				n.text = strings.clone(string(ed.text_buf[:ed.text_len]))
				c = true
			}
			if .SUBMIT in edit_text(ctx, T("Action"), ed.font_buf[:], &ed.font_len) {
				n.action = strings.clone(string(ed.font_buf[:ed.font_len]))
				mark_changed(true)
			}
			if edit_color(ctx, T("Color"), &n.color) { c = true }
			mu.layout_row(ctx, {-1}, 0)
			mu.label(ctx, T("Screen-space control. Action: Enter to apply"))
			if c { mark_changed() }
		}
	case .Joystick:
		if .ACTIVE in mu.header(ctx, "Joystick", {.EXPANDED}) {
			c := false
			if edit_float(ctx, T("Radius"), &n.radius, 0.5, "%.0f") { n.radius = max(n.radius, 8); c = true }
			if edit_float(ctx, T("Deadzone"), &n.deadzone, 0.01) { n.deadzone = clamp(n.deadzone, 0, 0.95); c = true }
			if .SUBMIT in edit_text(ctx, T("Actions"), ed.font_buf[:], &ed.font_len) {
				n.action = strings.clone(string(ed.font_buf[:ed.font_len]))
				mark_changed(true)
			}
			if edit_color(ctx, T("Color"), &n.color) { c = true }
			mu.layout_row(ctx, {-1}, 0)
			mu.label(ctx, T("Actions: left,right,up,down + Enter"))
			if c { mark_changed() }
		}
	case .Camera2D:
		if .ACTIVE in mu.header(ctx, "Camera2D", {.EXPANDED}) {
			if edit_float(ctx, T("Zoom"), &n.zoom, 0.01) { n.zoom = max(n.zoom, 0.05); mark_changed() }
		}
	case .Label:
		if .ACTIVE in mu.header(ctx, "Label", {.EXPANDED}) {
			if .CHANGE in edit_text(ctx, T("Text"), ed.text_buf[:], &ed.text_len) {
				s, _ := strings.replace_all(string(ed.text_buf[:ed.text_len]), "\\n", "\n", context.temp_allocator)
				n.text = strings.clone(s)
				mark_changed()
			}
			if .SUBMIT in picker_field(ctx, T("Font"), ed.font_buf[:], &ed.font_len, .File, T("Choose a font"), []string{".ttf"}) {
				n.font_path = strings.clone(string(ed.font_buf[:ed.font_len]))
				mark_changed(true)
			}
			fs := f32(n.font_size)
			c1 := false
			if edit_float(ctx, T("Font size"), &fs, 0.2, "%.0f") { n.font_size = clamp(int(fs), 4, 512); c1 = true }
			mu.layout_row(ctx, {80, 70, 70, 70}, 0)
			mu.label(ctx, T("Align"))
			if .SUBMIT in mu.button(ctx, T("Left")) { n.align = .Left; c1 = true }
			if .SUBMIT in mu.button(ctx, T("Center")) { n.align = .Center; c1 = true }
			if .SUBMIT in mu.button(ctx, T("Right")) { n.align = .Right; c1 = true }
			mu.layout_row(ctx, {LABEL_W, -1}, 0)
			mu.label(ctx, T("Translate"))
			tl := !n.no_translate
			if .CHANGE in mu.checkbox(ctx, "", &tl) { n.no_translate = !tl; c1 = true }
			c2 := edit_vec2(ctx, T("Box size"), &n.size, 1)
			c3 := edit_color(ctx, T("Color"), &n.color)
			if c1 || c2 || c3 { mark_changed() }
		}
	}

	if .ACTIVE in mu.header(ctx, T("Script"), {.EXPANDED}) {
		submit := .SUBMIT in picker_field(ctx, T("Path"), ed.script_buf[:], &ed.script_len, .File, T("Choose a script"), []string{".ks"})
		mu.layout_row(ctx, {52, 62, 52, 52, -1}, 0)
		set := .SUBMIT in mu.button(ctx, T("Set"))
		create := .SUBMIT in mu.button(ctx, T("Create"))
		open := .SUBMIT in mu.button(ctx, T("Edit"))
		ext := .SUBMIT in mu.button(ctx, T("Ext"))
		clear_ := .SUBMIT in mu.button(ctx, T("Detach"))
		path := string(ed.script_buf[:ed.script_len])
		if set || submit { attach(n, path) }
		if create { create_script(n, path) }
		if open && n.script_path != "" { open_script(n.script_path) }
		if ext && n.script_path != "" { open_external(n.script_path) }
		if clear_ { n.script_path = ""; set_buf(ed.script_buf[:], &ed.script_len, ""); mark_changed(true) }
	}
	script_exports_ui(ctx, n)
}

MAX_EXPORTS :: 12

script_exports :: proc(n: ^Node) -> []^ks.Var_Decl {
	out := make([dynamic]^ks.Var_Decl, context.temp_allocator)
	if n.script_path == "" { return out[:] }
	if script, ok := engine.g.interp.scripts[engine.normalize_path(n.script_path)]; ok {
		for m in script.members { if m.exported { append(&out, m) } }
	}
	return out[:]
}

// "Script variables": every `@export var` of the attached script, editable per node (saved in the scene).
script_exports_ui :: proc(ctx: ^mu.Context, n: ^Node) {
	list := script_exports(n)
	if len(list) == 0 { return }
	if .ACTIVE not_in mu.header(ctx, T("Script variables"), {.EXPANDED}) { return }
	for m, i in list {
		if i >= MAX_EXPORTS { break }
		label := m.type_name != "" ? fmt.tprintf("%s: %s", m.name, m.type_name) : m.name
		mu.push_id(ctx, m.name)
		mu.layout_row(ctx, {LABEL_W, -1, 28}, 26)
		mu.label(ctx, label)
		cur, has := n.script_vars[m.name]
		apply := false
		if m.type_name == "bool" {
			b := has ? cur == "true" : false
			if has == false { // the default lives in the script: show it as a checkbox only once overridden
				mu.label(ctx, T("(default) - tick to override"))
				if .CHANGE in mu.checkbox(ctx, "", &b) { set_buf(ed.exp_buf[i][:], &ed.exp_len[i], b ? "true" : "false"); apply = true }
			} else {
				if .CHANGE in mu.checkbox(ctx, "", &b) { set_buf(ed.exp_buf[i][:], &ed.exp_len[i], b ? "true" : "false"); apply = true }
				mu.layout_next(ctx)
			}
		} else {
			res := tbox(ctx, ed.exp_buf[i][:], &ed.exp_len[i])
			if ed.exp_len[i] == 0 && ctx.focus_id == 0 {
				rc := ctx.last_rect
				mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Small]), T("(default)"), {rc.x + 8, rc.y + 7}, mu_col(C_TEXT_DIM))
			}
			if .SUBMIT in res { apply = true }
			if icon_button(ctx, IC_REFRESH, T("Back to the script's default"), false, C_TEXT, has) { ed.exp_len[i] = 0; apply = true }
		}
		if apply {
			text := strings.trim_space(string(ed.exp_buf[i][:ed.exp_len[i]]))
			if text == "" {
				if old, had := n.script_vars[m.name]; had { delete_key(&n.script_vars, m.name); delete(old) }
				mark_changed(true)
			} else if err := engine.set_scene_property(n, m.name, text); err != "" { set_status("ERROR: %s", err) } else { mark_changed(true) }
		}
		mu.pop_id(ctx)
	}
}

valid_name :: proc(n: ^Node, name: string) -> bool {
	if name == "" || strings.contains_any(name, "/\n[]") { return false }
	if n.parent != nil && n.parent != engine.g.root {
		for c in n.parent.children { if c != n && c.name == name { return false } }
	}
	return true
}

attach :: proc(n: ^Node, path: string) {
	if path == "" { return }
	if !os.exists(fmt.tprintf("%s/%s", ed.project_dir, path)) { set_status("script not found: %s (use Create)", path); return }
	if err := engine.attach_script(n, path); err != "" {
		set_status("%s", err)
		return
	}
	mark_changed(true)
	set_status("script attached: %s", path)
}

create_script :: proc(n: ^Node, path_in: string) {
	path := path_in
	if path == "" { path = fmt.tprintf("%s.ks", strings.to_lower(n.name, context.temp_allocator)) }
	if !strings.has_suffix(path, ".ks") { path = fmt.tprintf("%s.ks", path) }
	full := fmt.tprintf("%s/%s", ed.project_dir, path)
	if !os.exists(full) {
		body := fmt.tprintf("extends %s\n\nfunc _ready():\n    pass\n\nfunc _process(delta):\n    pass\n", engine.NODE_KIND_NAMES[n.kind])
		if !engine.write_file(full, transmute([]byte)body) { set_status("cannot create %s", path); return }
		scan_files()
	}
	set_buf(ed.script_buf[:], &ed.script_len, path)
	attach(n, path)
}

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
	for d in ed.docs { if d.dirty { any_dirty = true } }
	script_label := any_dirty ? fmt.tprintf("%s *", T("Script")) : T("Script")
	lang_label := T("Languages")
	w2d, w3d, ws, wl := tab_w("2D"), tab_w("3D"), tab_w(script_label), tab_w(lang_label)
	spacer := max(vw - w2d - w3d - ws - wl - 34 - 5 * 6 - 12, 4)
	mu.layout_row(ctx, {w2d, w3d, ws, wl, spacer, 30}, 28)

	if tab_item(ctx, IC_SCENE, "2D", ed.tab == .Scene && !ed.view3d, {120, 170, 255, 255}) { ed.tab = .Scene; ed.view3d = false }
	if tab_item(ctx, IC_NODE, "3D", ed.tab == .Scene && ed.view3d, {190, 160, 255, 255}) { ed.tab = .Scene; ed.view3d = true }
	if tab_item(ctx, IC_SCRIPT, script_label, ed.tab == .Script, {240, 200, 110, 255}) { ed.tab = .Script; ed.code_focus = ed.doc != nil }
	if tab_item(ctx, IC_GLOBE, lang_label, ed.tab == .Text, {120, 220, 170, 255}) { ed.tab = .Text }
	scene_chips(ctx, mu.layout_next(ctx))
	switch ed.tab {
	case .Text:   if icon_button(ctx, IC_SAVE, T("Save the translations (Ctrl+S)"), false, C_TEXT, tr.dirty) { tr_save() }
	case .Script: if icon_button(ctx, IC_SAVE, T("Save the script (Ctrl+S)"), false, C_TEXT, ed.doc != nil && ed.doc.dirty) { doc_save(ed.doc) }
	case .Scene:  if icon_button(ctx, IC_SAVE, T("Save the scene (Ctrl+S)"), false, C_TEXT, ed.dirty) { save_current() }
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
			if icon_button(ctx, IC_FIT, T("Reset camera (F)")) { cam3_reset() }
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
