package editor

import "core:fmt"
import "core:math"
import "core:os"
import "core:strings"
import mu "vendor:microui"
import "../engine"

TOOLBAR_H :: 34
LEFT_W    :: 270
RIGHT_W   :: 340
CONSOLE_H :: 170
TAB_H     :: 28

build_ui :: proc(w, h: i32) {
	ctx := &ed.ui.ctx
	tree_h := (h - TOOLBAR_H) * 55 / 100

	if panel_window(ctx, "Tabs", {LEFT_W, TOOLBAR_H, w - LEFT_W - RIGHT_W, TAB_H}, {.NO_TITLE}) {
		tabs_bar(ctx)
		mu.end_window(ctx)
	}
	if panel_window(ctx, "Toolbar", {0, 0, w, TOOLBAR_H}, {.NO_TITLE}) {
		toolbar(ctx)
		mu.end_window(ctx)
	}
	if panel_window(ctx, "Scene", {0, TOOLBAR_H, LEFT_W, tree_h}) {
		scene_panel(ctx)
		mu.end_window(ctx)
	}
	if panel_window(ctx, "Files", {0, TOOLBAR_H + tree_h, LEFT_W, h - TOOLBAR_H - tree_h}) {
		files_panel(ctx)
		mu.end_window(ctx)
	}
	if panel_window(ctx, "Inspector", {w - RIGHT_W, TOOLBAR_H, RIGHT_W, h - TOOLBAR_H}) {
		inspector_panel(ctx)
		mu.end_window(ctx)
	}
	if panel_window(ctx, "Console", {LEFT_W, h - CONSOLE_H, w - LEFT_W - RIGHT_W, CONSOLE_H}) {
		console_panel(ctx)
		mu.end_window(ctx)
	}
	ed.viewport = {LEFT_W, TOOLBAR_H + TAB_H, w - LEFT_W - RIGHT_W, h - TOOLBAR_H - TAB_H - CONSOLE_H}
}

// Fixed-position window (the editor layout is not draggable).
panel_window :: proc(ctx: ^mu.Context, title: string, r: mu.Rect, extra: mu.Options = {}) -> bool {
	cnt := mu.get_container(ctx, title)
	cnt.rect = r
	return mu.begin_window(ctx, title, r, {.NO_RESIZE, .NO_CLOSE} + extra)
}

// ---------------- toolbar ----------------

toolbar :: proc(ctx: ^mu.Context) {
	mu.layout_row(ctx, {52, 46, 52, 52, 64, 64, 46, 40, 46, 36, 36, 46, 46, 46, 50, -1}, 24)
	if .SUBMIT in mu.button(ctx, "Save") { save_current() }
	if .SUBMIT in mu.button(ctx, "New") { mu.open_popup(ctx, "new_scene") }
	if .SUBMIT in mu.button(ctx, "Undo") { do_undo() }
	if .SUBMIT in mu.button(ctx, "Redo") { do_redo() }
	if ed.playing {
		if .SUBMIT in mu.button(ctx, "Stop") { stop_play() }
	} else {
		if .SUBMIT in mu.button(ctx, "Play") { play() }
	}
	if .SUBMIT in mu.button(ctx, "+ Node") { mu.open_popup(ctx, "add_node") }
	if .SUBMIT in mu.button(ctx, "Del") { delete_selected() }
	if .SUBMIT in mu.button(ctx, "Up") { reorder_selected(-1) }
	if .SUBMIT in mu.button(ctx, "Down") { reorder_selected(1) }
	if .SUBMIT in mu.button(ctx, "In") { indent_selected() }
	if .SUBMIT in mu.button(ctx, "Out") { outdent_selected() }
	tool_button(ctx, "Move", .Move)
	tool_button(ctx, "Rot", .Rotate)
	tool_button(ctx, "Scale", .Scale)
	tool_button(ctx, "Paint", .Paint)
	if ed.status != "" && engine_ticks() < ed.status_until {
		mu.label(ctx, ed.status)
	} else {
		mu.label(ctx, fmt.tprintf("%s%s", ed.scene_path, ed.dirty ? " *" : ""))
	}

	// popups: grab the containers *before* begin_popup (inside it the id stack is different)
	add_cnt := mu.get_container(ctx, "add_node")
	new_cnt := mu.get_container(ctx, "new_scene")
	unsaved_cnt := mu.get_container(ctx, "unsaved")
	// microui creates containers "open": close them once so no popup shows at startup
	@(static) popups_inited: bool
	if !popups_inited {
		add_cnt.open, new_cnt.open, unsaved_cnt.open = false, false, false
		popups_inited = true
	}

	// add node popup
	if mu.begin_popup(ctx, "add_node") {
		for kind in engine.Node_Kind {
			if .SUBMIT in mu.button(ctx, engine.NODE_KIND_NAMES[kind], .NONE, {}) {
				add_node(kind)
				add_cnt.open = false
			}
		}
		mu.end_popup(ctx)
	}

	// new scene popup
	if mu.begin_popup(ctx, "new_scene") {
		mu.label(ctx, "Scene file name:")
		mu.textbox(ctx, ed.newscene_buf[:], &ed.newscene_len)
		if .SUBMIT in mu.button(ctx, "Create") {
			create_scene(string(ed.newscene_buf[:ed.newscene_len]))
			ed.newscene_len = 0
			new_cnt.open = false
		}
		mu.end_popup(ctx)
	}

	// unsaved changes dialog (shown when opening another scene / quitting)
	@(static) shown: bool
	if ed.pending_open != "" && !shown {
		mu.open_popup(ctx, "unsaved")
		shown = true
	}
	if shown {
		if mu.begin_popup(ctx, "unsaved") {
			mu.label(ctx, "Unsaved changes in this scene.")
			choice := 0
			mu.layout_row(ctx, {80, 80, 80}, 0)
			if .SUBMIT in mu.button(ctx, "Save") { choice = 1 }
			if .SUBMIT in mu.button(ctx, "Discard") { choice = 2 }
			if .SUBMIT in mu.button(ctx, "Cancel") { choice = 3 }
			if choice != 0 {
				if choice == 1 { save_current() }
				if choice != 3 {
					if ed.pending_open == "<quit>" { ed.quit = true } else { ed.dirty = false; open_scene(ed.pending_open) }
				}
				ed.pending_open = ""
				shown = false
				unsaved_cnt.open = false
			}
			mu.end_popup(ctx)
		} else {
			ed.pending_open = ""
			shown = false
		}
	}
}

engine_ticks :: proc() -> u64 { return sdl_ticks() }

// ---------------- scene tree ----------------

scene_panel :: proc(ctx: ^mu.Context) {
	root := scene_root()
	if root == nil { mu.label(ctx, "No scene open"); return }
	mu.layout_row(ctx, {-1}, 0)
	tree_row(ctx, root, 0)
	mu.layout_row(ctx, {80, 80, -1}, 0)
	tree_dnd(ctx)
	if .SUBMIT in mu.button(ctx, "Duplicate") { duplicate_selected() }
	if .SUBMIT in mu.button(ctx, "Set Main") { set_main_scene() }
}

tree_row :: proc(ctx: ^mu.Context, n: ^Node, depth: int) {
	mu.push_id(ctx, uintptr(n))
	mu.layout_row(ctx, {i32(depth * 14 + 1), -1}, 0)
	mu.label(ctx, "")
	selected := n == ed.selected
	saved := ctx.style.colors
	if selected {
		ctx.style.colors[.BUTTON] = {70, 110, 190, 255}
		ctx.style.colors[.BUTTON_HOVER] = {85, 125, 205, 255}
		ctx.style.colors[.BUTTON_FOCUS] = {85, 125, 205, 255}
	}
	text := fmt.tprintf("%s  [%s]%s", n.name, engine.NODE_KIND_NAMES[n.kind], n.script_path != "" ? " *" : "")
	if .SUBMIT in mu.button(ctx, text, .NONE, {}) { ed.selected = n }
	append(&ed.tree_rects, Tree_Rect{n, ctx.last_rect})
	ctx.style.colors = saved
	mu.pop_id(ctx)
	for c in n.children { tree_row(ctx, c, depth + 1) }
}

// ---------------- files ----------------

files_panel :: proc(ctx: ^mu.Context) {
	mu.layout_row(ctx, {-1}, 0)
	if .SUBMIT in mu.button(ctx, "Refresh") { scan_files() }
	for f in ed.files {
		mu.push_id(ctx, f)
		if .SUBMIT in mu.button(ctx, f, .NONE, {}) { file_clicked(f) }
		mu.pop_id(ctx)
	}
}

file_clicked :: proc(f: string) {
	switch {
	case strings.has_suffix(f, ".nscn"): request_open(f)
	case strings.has_suffix(f, ".ks"):   open_script(f)
	case strings.has_suffix(f, ".png"), strings.has_suffix(f, ".jpg"), strings.has_suffix(f, ".jpeg"), strings.has_suffix(f, ".bmp"):
		n := ed.selected
		if n != nil && (engine.is_sprite(n) || n.kind == .TileMap) {
			if tex := engine.load_texture(f); tex != nil {
				n.texture = tex
				ed.synced_for = nil
				mark_changed(true)
			}
		} else { set_status("Select a Sprite2D first to assign %s", f) }
	case strings.has_suffix(f, ".ttf"):
		n := ed.selected
		if n != nil && n.kind == .Label { n.font_path = strings.clone(f); ed.synced_for = nil; mark_changed(true) }
		else { set_status("Select a Label first to assign %s", f) }
	}
}

// ---------------- console ----------------

console_panel :: proc(ctx: ^mu.Context) {
	mu.layout_row(ctx, {70, -1}, 0)
	if .SUBMIT in mu.button(ctx, "Clear") { delete(ed.log_text); ed.log_text = "" }
	mu.label(ctx, ed.playing ? "game running..." : "Play (F5) runs the current scene; output appears here")
	mu.layout_row(ctx, {-1}, 0)
	for line in strings.split_lines(ed.log_text, context.temp_allocator) {
		if line != "" { mu.label(ctx, line) }
	}
	if ed.log_scroll {
		cnt := mu.get_current_container(ctx)
		cnt.scroll.y = cnt.content_size.y
		ed.log_scroll = false
	}
}

// ---------------- inspector ----------------

set_buf :: proc(buf: []u8, len_: ^int, s: string) {
	n := min(len(buf), len(s))
	copy(buf, s[:n])
	len_^ = n
}

is_ctl_kind :: proc(n: ^Node) -> bool { return n.kind == .TouchButton || n.kind == .Joystick }

sync_buffers :: proc(n: ^Node) {
	set_buf(ed.name_buf[:], &ed.name_len, n.name)
	set_buf(ed.script_buf[:], &ed.script_len, n.script_path)
	text, _ := strings.replace_all(n.text, "\n", "\\n", context.temp_allocator)
	set_buf(ed.text_buf[:], &ed.text_len, n.kind == .AnimatedSprite2D ? n.animations : (n.kind == .TileMap ? n.solid_tiles : text))
	set_buf(ed.font_buf[:], &ed.font_len, is_ctl_kind(n) ? n.action : n.font_path)
	set_buf(ed.tex_buf[:], &ed.tex_len, n.texture != nil ? n.texture.path : "")
	ed.synced_for = n
}

edit_text :: proc(ctx: ^mu.Context, label: string, buf: []u8, len_: ^int) -> mu.Result_Set {
	mu.layout_row(ctx, {80, -1}, 0)
	mu.label(ctx, label)
	return mu.textbox(ctx, buf, len_)
}

edit_vec2 :: proc(ctx: ^mu.Context, label: string, v: ^Vec2, step: f32) -> bool {
	mu.layout_row(ctx, {80, -1, -1}, 0)
	mu.label(ctx, label)
	a := .CHANGE in mu.number(ctx, &v.x, step, "%.1f")
	b := .CHANGE in mu.number(ctx, &v.y, step, "%.1f")
	return a || b
}

edit_float :: proc(ctx: ^mu.Context, label: string, v: ^f32, step: f32, fmt_s := "%.2f") -> bool {
	mu.layout_row(ctx, {80, -1}, 0)
	mu.label(ctx, label)
	return .CHANGE in mu.number(ctx, v, step, fmt_s)
}

edit_color :: proc(ctx: ^mu.Context, label: string, c: ^engine.Color) -> bool {
	changed := false
	names := [4]string{"R", "G", "B", "A"}
	mu.push_id(ctx, label)
	for i in 0 ..< 4 {
		v := c[i] * 255
		mu.layout_row(ctx, {80, -1}, 0)
		mu.label(ctx, i == 0 ? label : "")
		mu.push_id(ctx, names[i])
		if .CHANGE in mu.slider(ctx, &v, 0, 255, 1, "%.0f") { c[i] = v / 255; changed = true }
		mu.pop_id(ctx)
	}
	mu.layout_row(ctx, {80, -1}, 12)
	mu.label(ctx, "")
	r := mu.layout_next(ctx)
	mu.draw_rect(ctx, r, mu.Color{u8(c.r * 255), u8(c.g * 255), u8(c.b * 255), 255})
	mu.pop_id(ctx)
	return changed
}

inspector_panel :: proc(ctx: ^mu.Context) {
	n := ed.selected
	if n == nil { mu.label(ctx, "Nothing selected"); return }
	if ed.synced_for != n { sync_buffers(n) }

	if .ACTIVE in mu.header(ctx, "Node", {.EXPANDED}) {
		if .CHANGE in edit_text(ctx, "Name", ed.name_buf[:], &ed.name_len) {
			new_name := string(ed.name_buf[:ed.name_len])
			if valid_name(n, new_name) {
				n.name = strings.clone(new_name)
				mark_changed()
			}
		}
		mu.layout_row(ctx, {80, -1}, 0)
		mu.label(ctx, "Type")
		mu.label(ctx, engine.NODE_KIND_NAMES[n.kind])
		visible := n.visible
		mu.layout_row(ctx, {80, -1}, 0)
		mu.label(ctx, "Visible")
		if .CHANGE in mu.checkbox(ctx, "", &visible) { n.visible = visible; mark_changed(true) }
	}

	if engine.is_2d(n) && .ACTIVE in mu.header(ctx, "Transform", {.EXPANDED}) {
		changed := false
		changed |= edit_vec2(ctx, "Position", &n.position, 1)
		deg := n.rotation * 180 / math.PI
		if edit_float(ctx, "Rotation", &deg, 0.5, "%.1f deg") { n.rotation = deg * math.PI / 180; changed = true }
		changed |= edit_vec2(ctx, "Scale", &n.scale, 0.01)
		z := f32(n.z_index)
		if edit_float(ctx, "Z index", &z, 0.1, "%.0f") { n.z_index = int(z); changed = true }
		if changed { mark_changed() }
	}

	#partial switch n.kind {
	case .ColorRect:
		if .ACTIVE in mu.header(ctx, "ColorRect", {.EXPANDED}) {
			c1 := edit_vec2(ctx, "Size", &n.size, 1)
			c2 := edit_color(ctx, "Color", &n.color)
			if c1 || c2 { mark_changed() }
		}
	case .Sprite2D:
		if .ACTIVE in mu.header(ctx, "Sprite2D", {.EXPANDED}) {
			if .SUBMIT in edit_text(ctx, "Texture", ed.tex_buf[:], &ed.tex_len) {
				path := string(ed.tex_buf[:ed.tex_len])
				if tex := engine.load_texture(path); tex != nil { n.texture = tex; mark_changed(true) } else { set_status("texture not found: %s", path) }
			}
			mu.layout_row(ctx, {80, -1}, 0)
			mu.label(ctx, "(Enter to apply, or click an image in Files)")
			c0 := edit_vec2(ctx, "Size", &n.size, 1)
			centered := n.centered
			mu.layout_row(ctx, {80, -1}, 0)
			mu.label(ctx, "Centered")
			c1 := .CHANGE in mu.checkbox(ctx, "", &centered)
			n.centered = centered
			c2 := edit_color(ctx, "Modulate", &n.color)
			if c0 || c1 || c2 { mark_changed() }
		}
	case .TileMap:
		if .ACTIVE in mu.header(ctx, "TileMap", {.EXPANDED}) {
			if .SUBMIT in edit_text(ctx, "Tileset", ed.tex_buf[:], &ed.tex_len) {
				path := string(ed.tex_buf[:ed.tex_len])
				if tex := engine.load_texture(path); tex != nil { n.texture = tex; mark_changed(true) } else { set_status("texture not found: %s", path) }
			}
			if edit_vec2(ctx, "Tile size", &n.tile_size, 1) { n.tile_size = {max(n.tile_size.x, 1), max(n.tile_size.y, 1)}; mark_changed() }
			if .SUBMIT in edit_text(ctx, "Solid ids", ed.text_buf[:], &ed.text_len) {
				engine.tm_set_solid(n, string(ed.text_buf[:ed.text_len]))
				mark_changed(true)
			}
			pt := f32(ed.paint_tile)
			if edit_float(ctx, "Paint tile", &pt, 0.1, "%.0f") { ed.paint_tile = max(int(pt), 0) }
			mu.layout_row(ctx, {-1}, 0)
			mu.label(ctx, "Paint tool (B): click = place, Shift+click = erase")
			mu.label(ctx, fmt.tprintf("Tiles: %d   Tileset columns: %d", len(n.tiles), engine.tm_columns(n)))
		}
	case .AnimatedSprite2D:
		if .ACTIVE in mu.header(ctx, "AnimatedSprite2D", {.EXPANDED}) {
			if .SUBMIT in edit_text(ctx, "Texture", ed.tex_buf[:], &ed.tex_len) {
				path := string(ed.tex_buf[:ed.tex_len])
				if tex := engine.load_texture(path); tex != nil { n.texture = tex; mark_changed(true) } else { set_status("texture not found: %s", path) }
			}
			hf, vf, fr, fps := f32(n.hframes), f32(n.vframes), f32(n.frame), n.fps
			c := false
			if edit_float(ctx, "H frames", &hf, 0.1, "%.0f") { n.hframes = clamp(int(hf), 1, 1024); c = true }
			if edit_float(ctx, "V frames", &vf, 0.1, "%.0f") { n.vframes = clamp(int(vf), 1, 1024); c = true }
			if edit_float(ctx, "Frame", &fr, 0.1, "%.0f") { n.frame = clamp(int(fr), 0, engine.frame_count(n) - 1); n.animation = ""; c = true }
			if edit_float(ctx, "FPS", &fps, 0.1, "%.1f") { n.fps = max(fps, 0); c = true }
			if .SUBMIT in edit_text(ctx, "Anims", ed.text_buf[:], &ed.text_len) {
				n.animations = strings.clone(string(ed.text_buf[:ed.text_len]))
				mark_changed(true)
			}
			mu.layout_row(ctx, {80, -1}, 0)
			mu.label(ctx, "(name:from-to, ... then Enter)")
			if c { mark_changed() }
		}
	case .CollisionShape2D:
		if .ACTIVE in mu.header(ctx, "CollisionShape2D", {.EXPANDED}) {
			if edit_vec2(ctx, "Size", &n.size, 1) { n.size = {max(n.size.x, 0), max(n.size.y, 0)}; mark_changed() }
		}
	case .TouchButton:
		if .ACTIVE in mu.header(ctx, "TouchButton", {.EXPANDED}) {
			c := edit_vec2(ctx, "Size", &n.size, 1)
			if .CHANGE in edit_text(ctx, "Text", ed.text_buf[:], &ed.text_len) {
				n.text = strings.clone(string(ed.text_buf[:ed.text_len]))
				c = true
			}
			if .SUBMIT in edit_text(ctx, "Action", ed.font_buf[:], &ed.font_len) {
				n.action = strings.clone(string(ed.font_buf[:ed.font_len]))
				mark_changed(true)
			}
			if edit_color(ctx, "Color", &n.color) { c = true }
			mu.layout_row(ctx, {-1}, 0)
			mu.label(ctx, "Screen-space control. Action: Enter to apply")
			if c { mark_changed() }
		}
	case .Joystick:
		if .ACTIVE in mu.header(ctx, "Joystick", {.EXPANDED}) {
			c := false
			if edit_float(ctx, "Radius", &n.radius, 0.5, "%.0f") { n.radius = max(n.radius, 8); c = true }
			if edit_float(ctx, "Deadzone", &n.deadzone, 0.01) { n.deadzone = clamp(n.deadzone, 0, 0.95); c = true }
			if .SUBMIT in edit_text(ctx, "Actions", ed.font_buf[:], &ed.font_len) {
				n.action = strings.clone(string(ed.font_buf[:ed.font_len]))
				mark_changed(true)
			}
			if edit_color(ctx, "Color", &n.color) { c = true }
			mu.layout_row(ctx, {-1}, 0)
			mu.label(ctx, "Actions: left,right,up,down + Enter")
			if c { mark_changed() }
		}
	case .Camera2D:
		if .ACTIVE in mu.header(ctx, "Camera2D", {.EXPANDED}) {
			if edit_float(ctx, "Zoom", &n.zoom, 0.01) { n.zoom = max(n.zoom, 0.05); mark_changed() }
		}
	case .Label:
		if .ACTIVE in mu.header(ctx, "Label", {.EXPANDED}) {
			if .CHANGE in edit_text(ctx, "Text", ed.text_buf[:], &ed.text_len) {
				s, _ := strings.replace_all(string(ed.text_buf[:ed.text_len]), "\\n", "\n", context.temp_allocator)
				n.text = strings.clone(s)
				mark_changed()
			}
			if .SUBMIT in edit_text(ctx, "Font", ed.font_buf[:], &ed.font_len) {
				n.font_path = strings.clone(string(ed.font_buf[:ed.font_len]))
				mark_changed(true)
			}
			fs := f32(n.font_size)
			c1 := false
			if edit_float(ctx, "Font size", &fs, 0.2, "%.0f") { n.font_size = clamp(int(fs), 4, 512); c1 = true }
			mu.layout_row(ctx, {80, 70, 70, 70}, 0)
			mu.label(ctx, "Align")
			if .SUBMIT in mu.button(ctx, "Left") { n.align = .Left; c1 = true }
			if .SUBMIT in mu.button(ctx, "Center") { n.align = .Center; c1 = true }
			if .SUBMIT in mu.button(ctx, "Right") { n.align = .Right; c1 = true }
			c2 := edit_vec2(ctx, "Box size", &n.size, 1)
			c3 := edit_color(ctx, "Color", &n.color)
			if c1 || c2 || c3 { mark_changed() }
		}
	}

	if .ACTIVE in mu.header(ctx, "Script", {.EXPANDED}) {
		submit := .SUBMIT in edit_text(ctx, "Path", ed.script_buf[:], &ed.script_len)
		mu.layout_row(ctx, {52, 62, 52, 52, -1}, 0)
		set := .SUBMIT in mu.button(ctx, "Set")
		create := .SUBMIT in mu.button(ctx, "Create")
		open := .SUBMIT in mu.button(ctx, "Edit")
		ext := .SUBMIT in mu.button(ctx, "Ext")
		clear_ := .SUBMIT in mu.button(ctx, "Clear")
		path := string(ed.script_buf[:ed.script_len])
		if set || submit { attach(n, path) }
		if create { create_script(n, path) }
		if open && n.script_path != "" { open_script(n.script_path) }
		if ext && n.script_path != "" { open_external(n.script_path) }
		if clear_ { n.script_path = ""; set_buf(ed.script_buf[:], &ed.script_len, ""); mark_changed(true) }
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

tool_button :: proc(ctx: ^mu.Context, label: string, t: Tool) {
	active := ed.tool == t
	saved := ctx.style.colors
	if active {
		ctx.style.colors[.BUTTON] = {70, 110, 190, 255}
		ctx.style.colors[.BUTTON_HOVER] = {85, 125, 205, 255}
		ctx.style.colors[.BUTTON_FOCUS] = {85, 125, 205, 255}
	}
	if .SUBMIT in mu.button(ctx, label) { ed.tool = t }
	ctx.style.colors = saved
}

tabs_bar :: proc(ctx: ^mu.Context) {
	mu.layout_row(ctx, {90, 220, 90, -1}, 22)
	if .SUBMIT in mu.button(ctx, "Scene") { ed.tab = .Scene }
	label := "Script"
	if ed.doc != nil { label = fmt.tprintf("%s%s", ed.doc.path, ed.doc.dirty ? " *" : "") }
	if .SUBMIT in mu.button(ctx, label) { if ed.doc != nil { ed.tab = .Script; ed.code_focus = true } }
	if ed.tab == .Script && ed.doc != nil {
		if .SUBMIT in mu.button(ctx, "Save (Ctrl+S)") { doc_save(ed.doc) }
	} else { mu.label(ctx, "") }
	switch ed.tab {
	case .Scene:  mu.label(ctx, fmt.tprintf("Tool: %v  (W/E/R/B)   Drag rows in the tree to reparent", ed.tool))
	case .Script: mu.label(ctx, "Click the code to type; Tab/Shift+Tab indent")
	}
}
