package editor

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strconv"
import "core:strings"
import mu "vendor:microui"
import SDL "vendor:sdl2"
import "../engine"

// Context menus (right click on the scene tree / file tree), the name and confirm dialogs they open, and the
// dedicated "Add node" picker (search, favourites, recents, description).

// ---------------- state ----------------

Ctx_Kind :: enum { None, Node, File, Folder, Files_Blank, Script }

Dlg_Op :: enum { None, New_Folder, New_Script, New_Scene, Rename_File, Rename_Node, Attach_Script, New_Lang }

Menus :: struct {
	// context menu
	kind:    Ctx_Kind,
	want:    bool, // a row asked the toolbar to open the popup
	claimed: bool, // a row already handled this frame's right click
	node:    ^Node,
	path:    string, // file or folder (relative to the project)
	// name dialog
	dlg_op:    Dlg_Op,
	dlg_dir:   string, // folder where the new thing is created
	dlg_path:  string, // item being renamed
	dlg_node:  ^Node,
	dlg_focus: bool,
	dlg_buf:   [128]u8, dlg_len: int,
	// confirm dialog
	conf_text: string,
	conf_path: string,
	conf_open: bool,
	// node picker
	pick_open:  bool,
	pick_focus: bool,
	pick_buf:   [64]u8, pick_len: int,
	pick_sel:   engine.Node_Kind,
	pick_nav:   int, // keyboard: +1 / -1 requested this frame
	pick_click: engine.Node_Kind, // double click detection
	pick_click_ms: u64,
	favorites:  [dynamic]engine.Node_Kind,
	recents:    [dynamic]engine.Node_Kind,
}

mn: Menus

// ---------------- right click helpers ----------------

right_clicked :: proc(ctx: ^mu.Context, id: mu.Id) -> bool {
	return ctx.hover_id == id && .RIGHT in ctx.mouse_pressed_bits
}

open_ctx :: proc(kind: Ctx_Kind, n: ^Node, path: string) {
	mn.kind, mn.node, mn.want, mn.claimed = kind, n, true, true
	mn.path = strings.clone(path) // the row's path lives in the temp allocator
	if n != nil { ed.selected = n }
}

// Right click on empty space of the current panel (when no row took it).
blank_right_click :: proc(ctx: ^mu.Context, kind: Ctx_Kind) {
	cnt := mu.get_current_container(ctx)
	if mn.claimed || ctx.hover_root != cnt || .RIGHT not_in ctx.mouse_pressed_bits { return }
	if !point_in(cnt.body, ctx.mouse_pos.x, ctx.mouse_pos.y) { return }
	open_ctx(kind, nil, "")
}

// ---------------- file operations ----------------

under :: proc(path, dir: string) -> bool { return len(path) > len(dir) && strings.has_prefix(path, dir) && path[len(dir)] == '/' }

project_path :: proc(rel: string) -> string { return fmt.tprintf("%s/%s", ed.project_dir, rel) }

join_rel :: proc(dir, name: string) -> string { return dir == "" ? name : fmt.tprintf("%s/%s", dir, name) }

parent_dir :: proc(rel: string) -> string {
	if i := strings.last_index_byte(rel, '/'); i >= 0 { return rel[:i] }
	return ""
}

script_template :: proc(extends_: string) -> string {
	return fmt.tprintf("extends %s\n\nfunc _ready():\n    pass\n\nfunc _process(delta):\n    pass\n", extends_)
}

make_folder :: proc(dir, name: string) {
	n := strings.trim_space(name)
	if n == "" || strings.contains(n, "..") { return }
	rel := join_rel(dir, n)
	full := project_path(rel)
	if os.exists(full) { set_status("%s already exists", rel); return }
	if err := os.make_directory_all(full); err != nil { set_status("ERROR: cannot create %s", rel); return }
	ed.collapsed[strings.clone(rel)] = false
	log_event(.Add, "Created folder %s", rel)
	scan_files()
}

make_script :: proc(dir, name: string, extends_ := "Node") -> string {
	n := strings.trim_space(name)
	if n == "" || strings.contains(n, "..") { return "" }
	if !strings.has_suffix(n, ".ks") { n = fmt.tprintf("%s.ks", n) }
	rel := join_rel(dir, n)
	full := project_path(rel)
	if os.exists(full) { set_status("%s already exists", rel); return "" }
	os.make_directory_all(filepath.dir(full))
	if !engine.write_file(full, transmute([]byte)script_template(extends_)) { set_status("ERROR: cannot create %s", rel); return "" }
	log_event(.Add, "Created script %s", rel)
	scan_files()
	return strings.clone(rel)
}

rename_path :: proc(rel, new_name: string) {
	n := strings.trim_space(new_name)
	if n == "" || strings.contains(n, "/") || strings.contains(n, "..") { return }
	dst := join_rel(parent_dir(rel), n)
	if dst == rel { return }
	if os.exists(project_path(dst)) { set_status("%s already exists", dst); return }
	if rel == ed.scene_path || under(ed.scene_path, rel) { set_status("Close the scene before renaming it") ; return }
	if os.rename(project_path(rel), project_path(dst)) != nil { set_status("ERROR: cannot rename %s", rel); return }
	log_event(.Change, "Renamed %s to %s (scripts and scenes that mention the old path are not updated)", rel, dst)
	for d in ed.docs { if d.path == rel { d.path = strings.clone(dst) } }
	scan_files()
}

delete_path :: proc(rel: string) {
	if rel == ed.scene_path || under(ed.scene_path, rel) { set_status("The open scene cannot be deleted"); return }
	for d in ed.docs { if d.path == rel || under(d.path, rel) { set_status("Close %s before deleting it", d.path); return } }
	full := project_path(rel)
	err := os.remove_all(full)
	if err != nil { set_status("ERROR: cannot delete %s", rel); return }
	log_event(.Remove, "Deleted %s", rel)
	scan_files()
}

count_under :: proc(rel: string) -> int {
	n := 0
	for f in ed.files { if under(f, rel) { n += 1 } }
	return n
}

// ---------------- dialogs ----------------

open_name_dialog :: proc(op: Dlg_Op, dir := "", path := "", n: ^Node = nil, initial := "") {
	mn.dlg_op, mn.dlg_dir, mn.dlg_path, mn.dlg_node = op, dir, path, n
	set_buf(mn.dlg_buf[:], &mn.dlg_len, initial)
	mn.dlg_focus = true
}

open_confirm :: proc(text, path: string) {
	mn.conf_text, mn.conf_path, mn.conf_open = text, path, true
}

dlg_title :: proc(op: Dlg_Op) -> string {
	switch op {
	case .New_Folder:    return "New folder"
	case .New_Script:    return "New script"
	case .New_Scene:     return "New scene"
	case .Rename_File:   return "Rename"
	case .Rename_Node:   return "Rename node"
	case .Attach_Script: return "New script for this node"
	case .New_Lang:      return "New language file"
	case .None:
	}
	return ""
}

dlg_hint :: proc(op: Dlg_Op) -> string {
	switch op {
	case .New_Folder:    return "Folder name"
	case .New_Script:    return "Script name (.ks is added)"
	case .New_Scene:     return "Scene name (.nscn is added)"
	case .Rename_File:   return "New name"
	case .Rename_Node:   return "Node name"
	case .Attach_Script: return "Script name (.ks is added)"
	case .New_Lang:      return "File name (.nlf is added)"
	case .None:
	}
	return ""
}

// A dimmed layer behind the dialog that is open, and an accent frame around the dialog, so it cannot be missed.
modal_dim :: proc(ctx: ^mu.Context, w, h: i32, on: bool) -> (just_opened: bool) {
	@(static) was: bool
	dim := mu.get_container(ctx, "ModalDim")
	just_opened = on && !was
	was = on
	dim.open = b32(on)
	if !on { return }
	dim.rect = {0, 0, w, h}
	if just_opened { mu.bring_to_front(ctx, dim) }
	if mu.begin_window(ctx, "ModalDim", dim.rect, {.NO_FRAME, .NO_TITLE, .NO_SCROLL, .NO_RESIZE}) {
		mu.draw_rect(ctx, mu.Rect{0, 0, w, h}, mu.Color{0, 0, 0, 120})
		mu.end_window(ctx)
	}
	return
}

dialogs :: proc(ctx: ^mu.Context, w, h: i32) {
	opened := modal_dim(ctx, w, h, mn.dlg_op != .None || mn.conf_open)
	// ---- name dialog
	if mn.dlg_op != .None {
		title := T(dlg_title(mn.dlg_op))
		cnt := mu.get_container(ctx, title)
		if cnt.rect.w == 0 || mn.dlg_focus || opened { cnt.rect = {(w - 330) / 2, 150, 330, 120}; cnt.open = true; mu.bring_to_front(ctx, cnt) }
		if mu.begin_window(ctx, title, cnt.rect, {.NO_RESIZE, .NO_SCROLL}) {
			mu.layout_row(ctx, {-1}, 22)
			mu.label(ctx, T(dlg_hint(mn.dlg_op)))
			mu.layout_row(ctx, {-1}, 28)
			if mn.dlg_focus && ctx.mouse_pressed_bits == {} { mu.set_focus(ctx, mu.get_id(ctx, uintptr(raw_data(mn.dlg_buf[:])))); mn.dlg_focus = false } // not on the click frame: it would unfocus at once
			res := tbox(ctx, mn.dlg_buf[:], &mn.dlg_len)
			mu.layout_row(ctx, {110, 110, -1}, 28)
			ok := .SUBMIT in res
			if .SUBMIT in mu.button(ctx, T("OK")) { ok = true }
			cancel := .SUBMIT in mu.button(ctx, T("Cancel"))
			mu.draw_box(ctx, mu.Rect{0, 0, cnt.rect.w, cnt.rect.h}, mu.Color{C_ACCENT[0], C_ACCENT[1], C_ACCENT[2], 255})
			if ok { dialog_apply(string(mn.dlg_buf[:mn.dlg_len])); mn.dlg_op = .None; cnt.open = false }
			if cancel { mn.dlg_op = .None; cnt.open = false }
			mu.end_window(ctx)
		}
		if !cnt.open { mn.dlg_op = .None }
	}
	// ---- confirm dialog
	if mn.conf_open {
		cnt := mu.get_container(ctx, T("Delete"))
		if cnt.rect.w == 0 || !cnt.open || opened { cnt.rect = {(w - 360) / 2, 150, 360, 130}; cnt.open = true; mu.bring_to_front(ctx, cnt) }
		if mu.begin_window(ctx, T("Delete"), cnt.rect, {.NO_RESIZE, .NO_SCROLL}) {
			mu.layout_row(ctx, {-1}, 44)
			mu.text(ctx, mn.conf_text)
			mu.layout_row(ctx, {110, 110, -1}, 28)
			if .SUBMIT in mu.button(ctx, T("Delete")) { delete_path(mn.conf_path); mn.conf_open = false; cnt.open = false }
			if .SUBMIT in mu.button(ctx, T("Cancel")) { mn.conf_open = false; cnt.open = false }
			mu.end_window(ctx)
		}
		if !cnt.open { mn.conf_open = false }
	}
	node_picker(ctx, w, h)
}

dialog_apply :: proc(text: string) {
	switch mn.dlg_op {
	case .New_Folder: make_folder(mn.dlg_dir, text)
	case .New_Script:
		if rel := make_script(mn.dlg_dir, text); rel != "" { open_script(rel) }
	case .New_Scene:
		n := strings.trim_space(text)
		if n != "" { create_scene(join_rel(mn.dlg_dir, n)) }
	case .Rename_File: rename_path(mn.dlg_path, text)
	case .New_Lang: tr_create_named(text)
	case .Rename_Node:
		if n := mn.dlg_node; n != nil && !n.freed && strings.trim_space(text) != "" {
			log_event(.Change, "Renamed '%s' to '%s'", n.name, strings.trim_space(text))
			n.name = strings.clone(strings.trim_space(text))
			ed.synced_for = nil
			mark_changed(true)
		}
	case .Attach_Script:
		if n := mn.dlg_node; n != nil && !n.freed {
			if rel := make_script(mn.dlg_dir, text, engine.NODE_KIND_NAMES[n.kind]); rel != "" {
				n.script_path = rel
				ed.synced_for = nil
				mark_changed(true)
				open_script(rel)
			}
		}
	case .None:
	}
}

// ---------------- the context menu popup (built by the toolbar so ids match) ----------------

ctx_menu_popup :: proc(ctx: ^mu.Context) {
	if mn.want {
		mn.want = false
		for name in POPUPS { mu.get_container(ctx, name).open = false }
		mu.open_popup(ctx, "menu_ctx")
	}
	if !mu.begin_popup(ctx, "menu_ctx") { return }
	mu.layout_row(ctx, {236}, 26)
	P :: "menu_ctx"
	switch mn.kind {
	case .Node:
		n := mn.node
		is_root := n == nil || n.parent == nil || n.parent == engine.g.root
		if menu_item(ctx, IC_PLUS, T("Add child node..."), "Ctrl+A", true, P) { pick_open() }
		menu_sep(ctx)
		if menu_item(ctx, IC_RENAME, T("Rename"), "F2", true, P) { open_name_dialog(.Rename_Node, n = n, initial = n.name) }
		if menu_item(ctx, IC_COPY, T("Duplicate"), "Ctrl+D", !is_root, P) { duplicate_selected() }
		if menu_item(ctx, IC_TRASH, T("Delete node"), T("Del"), !is_root, P) { delete_selected() }
		menu_sep(ctx)
		if menu_item(ctx, IC_UP, T("Move up"), "", !is_root, P) { reorder_selected(-1) }
		if menu_item(ctx, IC_DOWN, T("Move down"), "", !is_root, P) { reorder_selected(1) }
		if menu_item(ctx, IC_INDENT, T("Make child of previous"), "", !is_root, P) { indent_selected() }
		if menu_item(ctx, IC_OUTDENT, T("Move out of parent"), "", !is_root, P) { outdent_selected() }
		menu_sep(ctx)
		if n != nil && n.script_path != "" {
			if menu_item(ctx, IC_SCRIPT, fmt.tprintf(T("Open %s"), n.script_path), "", true, P) { open_script(n.script_path) }
			if menu_item(ctx, IC_CLOSE_X, T("Detach script"), "", true, P) { n.script_path = ""; ed.synced_for = nil; mark_changed(true) }
		} else if n != nil {
			if menu_item(ctx, IC_SCRIPT, T("Attach new script..."), "", true, P) {
				open_name_dialog(.Attach_Script, dir = parent_dir(ed.scene_path), n = n)
			}
		}
	case .File:
		p := mn.path
		if menu_item(ctx, IC_FILE, T("Open"), "", true, P) { file_clicked(p) }
		if menu_item(ctx, IC_EXPORT, T("Show in the system"), "", true, P) { open_external(p) }
		menu_sep(ctx)
		if menu_item(ctx, IC_RENAME, T("Rename"), "F2", true, P) { open_name_dialog(.Rename_File, path = p, initial = filepath.base(p)) }
		if menu_item(ctx, IC_TRASH, T("Delete"), "", true, P) { open_confirm(fmt.aprintf(T("Delete %s? This cannot be undone."), p), p) }
		menu_sep(ctx)
		dir := parent_dir(p)
		if menu_item(ctx, IC_FOLDER_PLUS, T("New folder here..."), "", true, P) { open_name_dialog(.New_Folder, dir = dir) }
		if menu_item(ctx, IC_SCRIPT, T("New script here..."), "", true, P) { open_name_dialog(.New_Script, dir = dir) }
		if menu_item(ctx, IC_SCENE, T("New scene here..."), "", true, P) { open_name_dialog(.New_Scene, dir = dir) }
	case .Script:
		d := ed.doc
		if d == nil { break }
		sel := has_sel(d)
		if menu_item(ctx, IC_COPY, T("Cut"), "Ctrl+X", sel, P) { script_clip(d, true) }
		if menu_item(ctx, IC_COPY, T("Copy"), "Ctrl+C", sel, P) { script_clip(d, false) }
		if menu_item(ctx, IC_DOWNLOAD, T("Paste"), "Ctrl+V", true, P) {
			if t := SDL.GetClipboardText(); t != nil { before_edit(d, true); doc_insert(d, string(t)) }
		}
		if menu_item(ctx, IC_RECT, T("Select all"), "Ctrl+A", true, P) { d.ax, d.ay = 0, 0; d.cy = len(d.lines) - 1; d.cx = len(d.lines[d.cy]) }
		menu_sep(ctx)
		if menu_item(ctx, IC_SEARCH, T("Find..."), "Ctrl+F", true, P) { find_open_bar(d, false) }
		if menu_item(ctx, IC_REFRESH, T("Find and replace..."), "Ctrl+H", true, P) { find_open_bar(d, true) }
		if menu_item(ctx, IC_CURSOR, T("Go to line..."), "Ctrl+P :", true, P) { search_open(":") }
		menu_sep(ctx)
		if menu_item(ctx, IC_CODE, T("Comment / uncomment"), "Ctrl+/", true, P) { toggle_comment(d) }
		if menu_item(ctx, IC_COPY_PATH, T("Duplicate line"), "Ctrl+Shift+D", true, P) { duplicate_lines(d) }
		if menu_item(ctx, IC_INDENT, T("Indent"), "Ctrl+]", true, P) { indent_lines(d, false) }
		if menu_item(ctx, IC_OUTDENT, T("Unindent"), "Ctrl+[", true, P) { indent_lines(d, true) }
		menu_sep(ctx)
		if menu_item(ctx, IC_SAVE, T("Save"), "Ctrl+S", d.dirty, P) { doc_save(d) }
	case .Folder, .Files_Blank:
		p := mn.kind == .Folder ? mn.path : ""
		if menu_item(ctx, IC_FOLDER_PLUS, T("New folder..."), "", true, P) { open_name_dialog(.New_Folder, dir = p) }
		if menu_item(ctx, IC_SCRIPT, T("New script..."), "", true, P) { open_name_dialog(.New_Script, dir = p) }
		if menu_item(ctx, IC_SCENE, T("New scene..."), "", true, P) { open_name_dialog(.New_Scene, dir = p) }
		menu_sep(ctx)
		if mn.kind == .Folder {
			if menu_item(ctx, IC_RENAME, T("Rename"), "F2", true, P) { open_name_dialog(.Rename_File, path = p, initial = filepath.base(p)) }
			cnt := count_under(p)
			if menu_item(ctx, IC_TRASH, T("Delete folder"), "", true, P) {
				open_confirm(fmt.aprintf(T("Delete folder %s and its %d files? This cannot be undone."), p, cnt), p)
			}
			if menu_item(ctx, IC_EXPORT, T("Show in the system"), "", true, P) { open_external(p) }
		}
		if menu_item(ctx, IC_REFRESH, T("Rescan the project's files"), "", true, P) { scan_files() }
	case .None:
	}
	mu.end_popup(ctx)
}

// ---------------- node picker ----------------

NODE_INFO :: struct { desc: string, tags: string }

node_info :: proc(k: engine.Node_Kind) -> NODE_INFO {
	switch k {
	case .Node:             return {"The simplest node: no position, no drawing. Use it to group other nodes or to hold a script with game logic.", "empty group logic"}
	case .Node2D:           return {"A node with a 2D position, rotation, scale and z-index. Parent of everything that lives in the 2D world.", "transform position 2d"}
	case .Sprite2D:         return {"Draws a PNG image at its position. Set 'texture' in the inspector or drop an image from the Files panel.", "image picture texture draw"}
	case .AnimatedSprite2D: return {"A sprite that plays frame animations (sheets cut into frames). Great for characters, coins and effects.", "animation frames sheet character"}
	case .ColorRect:        return {"A flat coloured rectangle. Perfect for prototypes, backgrounds, health bars and panels.", "rectangle box colour color panel"}
	case .Label:            return {"Draws text. Its text is translated automatically if you use language files. Supports TTF fonts.", "text font string ui"}
	case .TileMap:          return {"A grid of tiles painted with the Paint tool. Can mark tiles as solid for collisions.", "tiles grid level paint map"}
	case .Camera2D:         return {"Decides which part of the 2D world is visible. Follows its parent and can zoom.", "view follow zoom"}
	case .Shape2D:          return {"A flat box, circle or polygon with a colour. Can be solid for physics: floors, slopes, crates, balls.", "wall floor ramp ground solid box circle polygon collider hitbox physics"}
	case .Walker2D:         return {"A 2D character controller: set its velocity and it walks, jumps, climbs slopes and stops at walls.", "player enemy character controller platformer movement physics"}
	case .Zone2D:           return {"A zone that detects bodies entering or leaving (signals body_entered / body_exited). Coins, triggers, hazards.", "trigger area sensor coin detect"}
	case .Joint2D:          return {"Connects two bodies (hinge, spring, rope...) using Box2D joints.", "hinge spring rope physics connect"}
	case .Node3D:           return {"A node with a 3D position, rotation and scale. Parent of everything in the 3D world.", "transform position 3d"}
	case .Mesh3D:           return {"A 3D shape (box, sphere, cylinder, cone...) with a colour. Can be solid for physics.", "cube sphere model shape box 3d glb gltf obj texture picture"}
	case .Walker3D:         return {"A 3D character controller: walks, jumps and slides along floors and walls using Jolt physics.", "player character controller physics 3d"}
	case .Joint3D:          return {"Connects two 3D bodies: hinge, ball, spring, rope, slider or weld.", "hinge door spring rope chain physics connect 3d"}
	case .Zone3D:           return {"A 3D zone that detects bodies entering or leaving (signals body_entered / body_exited).", "trigger area sensor 3d"}
	case .Camera3D:         return {"The point of view of the 3D world: position, direction and field of view.", "view fov 3d"}
	case .Lamp3D:           return {"A lamp: lights what is around it, up to its range.", "light bulb point torch fire glow omni 3d"}
	case .Sun3D:            return {"The main light of the scene: direction, colour and strength.", "light lamp shadow 3d"}
	case .Sky3D:            return {"A gradient sky with ambient light and optional fog.", "background fog horizon 3d"}
	case .TouchButton:      return {"An on-screen button for phones. It triggers an input action like a keyboard key.", "mobile touch ui controls"}
	case .Joystick:         return {"A virtual joystick for phones. It drives four input actions (left/right/up/down).", "mobile touch ui controls gamepad"}
	}
	return {}
}

kind_category :: proc(k: engine.Node_Kind) -> string {
	for cat in NODE_MENU { for kk in cat.kinds { if kk == k { return cat.title } } }
	return ""
}

pick_open :: proc() {
	mn.pick_open, mn.pick_focus, mn.pick_len = true, true, 0
	mn.pick_sel = len(mn.recents) > 0 ? mn.recents[0] : .Sprite2D
}

pick_toggle_fav :: proc(k: engine.Node_Kind) {
	for f, i in mn.favorites { if f == k { ordered_remove(&mn.favorites, i); save_prefs(); return } }
	append(&mn.favorites, k)
	save_prefs()
}

is_fav :: proc(k: engine.Node_Kind) -> bool {
	for f in mn.favorites { if f == k { return true } }
	return false
}

pick_create :: proc(k: engine.Node_Kind) {
	add_node(k)
	for r, i in mn.recents { if r == k { ordered_remove(&mn.recents, i); break } }
	inject_at(&mn.recents, 0, k)
	if len(mn.recents) > 6 { resize(&mn.recents, 6) }
	save_prefs()
	mn.pick_open = false
}

kind_from_name :: proc(s: string) -> (engine.Node_Kind, bool) {
	for k in engine.Node_Kind { if engine.NODE_KIND_NAMES[k] == s { return k, true } }
	return .Node, false
}

kinds_to_csv :: proc(list: []engine.Node_Kind) -> string {
	b: strings.Builder
	strings.builder_init(&b, context.temp_allocator)
	for k, i in list { if i > 0 { strings.write_byte(&b, ',') }; strings.write_string(&b, engine.NODE_KIND_NAMES[k]) }
	return strings.to_string(b)
}

kinds_from_csv :: proc(s: string, out: ^[dynamic]engine.Node_Kind) {
	clear(out)
	for part in strings.split(s, ",", context.temp_allocator) {
		if k, ok := kind_from_name(strings.trim_space(part)); ok { append(out, k) }
	}
}

pick_matches :: proc(k: engine.Node_Kind, q: string) -> bool {
	if q == "" { return true }
	info := node_info(k)
	hay := strings.to_lower(fmt.tprintf("%s %s %s %s", engine.NODE_KIND_NAMES[k], info.tags, info.desc, kind_category(k)), context.temp_allocator)
	for word in strings.fields(q, context.temp_allocator) { if !strings.contains(hay, word) { return false } }
	return true
}

pick_row :: proc(ctx: ^mu.Context, k: engine.Node_Kind, section: string, order: ^[dynamic]engine.Node_Kind) {
	append(order, k)
	mu.push_id(ctx, section)
	mu.push_id(ctx, uintptr(k))
	mu.layout_row(ctx, {-1}, 26)
	r := mu.layout_next(ctx)
	id := mu.get_id(ctx, "row")
	mu.update_control(ctx, id, r, {})
	hovered := ctx.hover_id == id
	selected := mn.pick_sel == k
	if selected { mu_fill_round(ctx, r, 5, mu_col(C_ACCENT_BG)) } else if hovered { mu_fill_round(ctx, r, 5, mu_col({36, 40, 51, 255})) }
	ic, col := kind_icon(k)
	mu.draw_icon(ctx, ic, {r.x + 6, r.y + 5, 16, 16}, mu_col(col))
	th := ctx.text_height(ctx.style.font)
	mu.draw_text(ctx, ctx.style.font, engine.NODE_KIND_NAMES[k], {r.x + 30, r.y + (r.h - th) / 2}, mu_col(C_TEXT))
	// favourite star
	sb := mu.Rect{r.x + r.w - 24, r.y + 2, 22, r.h - 4}
	sid := mu.get_id(ctx, "star")
	mu.update_control(ctx, sid, sb, {})
	sh := ctx.hover_id == sid
	fav := is_fav(k)
	if fav || hovered || sh { mu.draw_icon(ctx, fav ? IC_STAR_FILLED : IC_STAR, {sb.x + 3, sb.y + 1, 16, 16}, mu_col(fav ? [4]u8{255, 205, 90, 255} : (sh ? C_TEXT : C_TEXT_DIM))) }
	if sh { ui_tip(&ed.ui, sid, sb, true, fav ? T("Remove from favorites") : T("Add to favorites")) }
	if ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == sid { pick_toggle_fav(k) }
	else if ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == id {
		now := SDL.GetTicks64()
		if mn.pick_click == k && now - mn.pick_click_ms < 400 { pick_create(k) }
		mn.pick_sel, mn.pick_click, mn.pick_click_ms = k, k, now
	}
	mu.pop_id(ctx)
	mu.pop_id(ctx)
}

pick_header :: proc(ctx: ^mu.Context, text: string) {
	mu.layout_row(ctx, {-1}, 22)
	r := mu.layout_next(ctx)
	mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Small]), strings.to_upper(text, context.temp_allocator), {r.x + 6, r.y + 4}, mu_col(C_TEXT_DIM))
}

node_picker :: proc(ctx: ^mu.Context, w, h: i32) {
	if !mn.pick_open { return }
	title := T("Add node")
	cnt := mu.get_container(ctx, title)
	if cnt.rect.w == 0 || mn.pick_focus { cnt.rect = {(w - 640) / 2, max((h - 460) / 2, 40), 640, 460}; cnt.open = true }
	if mu.begin_window(ctx, title, cnt.rect, {.NO_RESIZE, .NO_SCROLL}) {
		parent := ed.selected != nil ? ed.selected : scene_root()
		mu.layout_row(ctx, {-1}, 20)
		mu.label(ctx, fmt.tprintf(T("New node under: %s"), parent != nil ? parent.name : "-"))
		mu.layout_row(ctx, {-1}, 28)
		if mn.pick_focus && ctx.mouse_pressed_bits == {} { mu.set_focus(ctx, mu.get_id(ctx, uintptr(raw_data(mn.pick_buf[:])))); mn.pick_focus = false }
		tbox(ctx, mn.pick_buf[:], &mn.pick_len)
		if mn.pick_len == 0 && ctx.focus_id == 0 {
			rr := ctx.last_rect
			mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Small]), T("Search nodes..."), {rr.x + 8, rr.y + 8}, mu_col(C_TEXT_DIM))
		}
		q := strings.to_lower(strings.trim_space(string(mn.pick_buf[:mn.pick_len])), context.temp_allocator)

		mu.layout_row(ctx, {260, -1}, 330)
		order := make([dynamic]engine.Node_Kind, context.temp_allocator)
		mu.begin_panel(ctx, "pick_list")
		if q != "" {
			any := false
			for cat in NODE_MENU { for k in cat.kinds { if pick_matches(k, q) {
				if !any { pick_header(ctx, T("Results")); any = true }
				pick_row(ctx, k, "r", &order)
			} } }
			if !any { mu.layout_row(ctx, {-1}, 26); mu.label(ctx, T("No node matches.")) }
		} else {
			if len(mn.favorites) > 0 {
				pick_header(ctx, T("Favorites"))
				for k in mn.favorites { pick_row(ctx, k, "f", &order) }
			}
			if len(mn.recents) > 0 {
				pick_header(ctx, T("Recent"))
				for k in mn.recents { pick_row(ctx, k, "c", &order) }
			}
			for cat in NODE_MENU {
				pick_header(ctx, T(cat.title))
				for k in cat.kinds { pick_row(ctx, k, "a", &order) }
			}
		}
		mu.end_panel(ctx)

		// keyboard: Up / Down move the selection, Enter creates
		if len(order) > 0 {
			cur := -1
			for k, i in order { if k == mn.pick_sel { cur = i; break } }
			if cur < 0 || (q != "" && cur >= len(order)) { cur = 0; mn.pick_sel = order[0] }
			if mn.pick_nav != 0 { cur = clamp(cur + mn.pick_nav, 0, len(order) - 1); mn.pick_sel = order[cur]; mn.pick_nav = 0 }
		}

		// right: description
		mu.begin_panel(ctx, "pick_info")
		k := mn.pick_sel
		ic, col := kind_icon(k)
		mu.layout_row(ctx, {36, -1}, 36)
		ir := mu.layout_next(ctx)
		mu.draw_icon(ctx, ic, {ir.x + 6, ir.y + 6, 22, 22}, mu_col(col))
		nr := mu.layout_next(ctx)
		mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Bold]), engine.NODE_KIND_NAMES[k], {nr.x, nr.y + 4}, mu_col(C_TEXT))
		mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Small]), T(kind_category(k)), {nr.x, nr.y + 22}, mu_col(C_TEXT_DIM))
		mu.layout_row(ctx, {-1}, 0)
		mu.text(ctx, T(node_info(k).desc))
		mu.layout_row(ctx, {-1}, 8)
		mu.layout_next(ctx)
		mu.layout_row(ctx, {-1}, 0)
		mu.text(ctx, fmt.tprintf(T("In .nscn files: [%s] Name"), engine.NODE_KIND_NAMES[k]))
		mu.end_panel(ctx)

		mu.layout_row(ctx, {150, 120, -1}, 30)
		if .SUBMIT in mu.button(ctx, T("Create node")) { pick_create(mn.pick_sel) }
		if .SUBMIT in mu.button(ctx, T("Cancel")) { mn.pick_open = false; cnt.open = false }
		mu.label(ctx, T("Enter = create, Esc = close, star = favorite"))
		mu.end_window(ctx)
	}
	if !cnt.open { mn.pick_open = false }
}

// Keyboard for the picker, called first from shortcut(); returns true when the key was used.
picker_key :: proc(sym: SDL.Keycode) -> bool {
	if !mn.pick_open { return false }
	#partial switch sym {
	case .ESCAPE: mn.pick_open = false; mu.get_container(&ed.ui.ctx, T("Add node")).open = false; return true
	case .DOWN:   mn.pick_nav = 1; return true
	case .UP:     mn.pick_nav = -1; return true
	case .RETURN, .KP_ENTER: pick_create(mn.pick_sel); mu.get_container(&ed.ui.ctx, T("Add node")).open = false; return true
	}
	return false
}

// ---------------- persistence of favourites / recents (in editor.txt) ----------------

menus_prefs_load :: proc(key, value: string) {
	switch key {
	case "favorites": kinds_from_csv(value, &mn.favorites)
	case "recent":    kinds_from_csv(value, &mn.recents)
	case "lay_left", "lay_right", "lay_console", "lay_split": layout_prefs_load(key, value)
	case "field_select": ed.select_off = value == "off"
	case "field_edit": ed.edit_double_click = value == "double"
	case "code_font": code_medium = value == "medium"
	case "code_cell": if v, ok := strconv.parse_int(value); ok { code_zoom_to(v) }
	}
}

menus_prefs_text :: proc() -> string {
	return fmt.tprintf("favorites = %s\nrecent = %s\ncode_cell = %d\ncode_font = %s\nfield_edit = %s\nfield_select = %s\nlay_left = %d\nlay_right = %d\nlay_console = %d\nlay_split = %d\n", kinds_to_csv(mn.favorites[:]), kinds_to_csv(mn.recents[:]), cell_w, code_medium ? "medium" : "regular", ed.edit_double_click ? "double" : "single", ed.select_off ? "off" : "on", lay.left_w, lay.right_w, lay.console_h, lay.left_split)
}

_ :: strconv
