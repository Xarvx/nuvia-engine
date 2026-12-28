package editor

import "core:fmt"
import "core:os"
import "core:strings"
import SDL "vendor:sdl2"
import mu "vendor:microui"
import "../engine"

// Dragging a file of the project onto the tree, the view, the inspector or the code. While it is dragged a label says what
// would happen; letting it go does just that: both come from the same Plan.

Drop_Act :: enum { None, Add, Give, Say, Move } // a new node; to a property of a node; its path in the code; to a folder

Plan :: struct {
	act:    Drop_Act,
	path:   string,
	kind:   engine.Node_Kind, // Add: what is made, when it is not a whole scene
	node:   ^Node,      // Add: who holds it. Give: who gets it
	prop:   string,     // Give, and what the new node has it in. Move: the folder
	place:  int,        // Add: among its brothers; -1 = the last one
	flat:   Vec2,       // Add: where, when it is dropped on the view
	deep:   Vec3,
	placed: bool,
	on_row: bool,       // of the tree: the mark goes there
	row:    mu.Rect,
	where_: Drop_Where,
	why:    string,     // None: what to say
}

File_Drag :: struct {
	path:   string, // pressed, and perhaps dragged
	on:     bool,
	active: bool,
	start:  [2]i32,
	plan:   Plan,
}

fd: File_Drag

// The property of a node that takes a file of that sort; "" = it has none.
file_prop :: proc(n: ^Node, sort: File_Sort) -> string {
	name := ""
	#partial switch sort {
	case .Script:  return "script"
	case .Picture: name = "texture"
	case .Model:   name = "model"
	case .Font:    name = "font"
	}
	return name != "" && n != nil && engine.find_prop(n.kind, name) != nil ? name : ""
}

file_drag_begin :: proc(path: string, mx, my: i32) {
	engine.set_text(&fd.path, path)
	fd.on, fd.active, fd.start, fd.plan = true, false, {mx, my}, {}
}

// The folder that is at that place of the list of files. false = it is not on the list.
files_folder_at :: proc(mx, my: i32) -> (dir: string, on_list: bool) {
	if !point_in(ed.files_body, mx, my) { return }
	if i := long_at(ed.files_list, mx, my, len(ed.files_shown)); i >= 0 { row := ed.files_shown[i]; dir = row.folder ? row.path : parent_dir(row.path) }
	return dir, true
}

// What dropping the file there would do.
drop_plan :: proc(path: string, mx, my: i32) -> (p: Plan) {
	root := scene_root()
	sort := file_sort(path)
	p.path, p.place = path, -1
	if ed.tab == .Script && ed.doc != nil && point_in(code_rect(), mx, my) { p.act = .Say; return }
	if dir, on_list := files_folder_at(mx, my); on_list { // another folder
		p.prop = dir
		if dir != parent_dir(path) { p.act = .Move }
		return
	}
	if root == nil { p.why = T("No scene open"); return }

	// ---- the inspector: the node that is chosen
	if point_in(insp_body, mx, my) {
		p.node = ed.selected
		if p.node == nil { p.why = T("Nothing selected"); return }
		p.prop = file_slot_at(path, mx, my)
		if p.prop == "" { p.prop = file_prop(p.node, sort) }
		if p.prop == "" { p.why = fmt.tprintf(T("%s has no place for this file"), node_label(p.node)); return }
		p.act = .Give
		return
	}

	// ---- a row of the tree, or below them all
	over_view := ed.tab == .Scene && point_in(ed.viewport, mx, my)
	if point_in(ed.tree_body, mx, my) {
		on_it: ^Node
		if target, where_, r, ok := drop_target(mx, my); ok {
			p.on_row, p.row, p.where_ = true, r, where_
			p.node = target
			if where_ == .Inside { on_it = target } else {
				p.node = target.parent
				p.place = 0
				for c in p.node.children { if c == target { break }; p.place += 1 }
				if where_ == .After { p.place += 1 }
			}
		} else { p.node, p.on_row = root, false }
		if sort == .Script && on_it == nil { on_it = p.on_row ? drop_row_node(mx, my) : nil; p.where_ = .Inside }
		if prop := file_prop(on_it, sort); prop != "" { p.act, p.node, p.prop = .Give, on_it, prop; return }
	} else if over_view {
		// ---- the view: at that place of the world
		p.node, p.placed = root, true
		under: ^Node
		if ed.is3d { under, p.deep = view3d_at(mx, my) } else { under, p.flat = view_at(mx, my) }
		if prop := file_prop(under, sort); prop != "" && (sort != .Picture || ed.is3d || under.kind in engine.KINDS_PARTICLES || under.kind == .TouchButton || under.kind == .Joystick) { p.act, p.node, p.prop = .Give, under, prop; return }
		if ed.is3d && (sort == .Picture || sort == .Font) || !ed.is3d && sort == .Model { p.why = ed.is3d ? T("Drop it on a Mesh3D") : T("A model goes in the 3D view"); return }
	} else { return }

	#partial switch sort {
	case .Scene:
		if engine.scene_uses(path, ed.scene_path) { p.why = T("This scene cannot be inside itself"); return }
	case .Picture: p.kind, p.prop = .Sprite2D, "texture"
	case .Model:   p.kind, p.prop = .Mesh3D, "model"
	case .Font:    p.kind, p.prop = .Label, "font"
	case .Script:  p.why = T("Drop it on a node: it will be its script"); return
	case .Sound:   p.why = fmt.tprintf(T("Sounds are played from a script: %s"), fmt.tprintf("Audio.play(\"%s\")", path)); return
	case: return
	}
	p.act = .Add
	return
}

@(private = "file")
drop_row_node :: proc(mx, my: i32) -> ^Node { n, _, _ := tree_row_at(mx, my); return n }

plan_text :: proc(p: Plan) -> string {
	switch p.act {
	case .None: return p.why
	case .Add:  return fmt.tprintf(T("Add %s to '%s'"), name_from_path(p.path[:dot_of(p.path)]), p.node.name)
	case .Give: return p.prop == "script" ? fmt.tprintf(T("Script of '%s'"), p.node.name) : fmt.tprintf(T("%s of '%s'"), p.prop, p.node.name)
	case .Say:  return fmt.tprintf("\"%s\"", p.path)
	case .Move: return fmt.tprintf(T("Move to %s"), p.prop == "" ? "/" : p.prop)
	}
	return ""
}

@(private = "file")
dot_of :: proc(path: string) -> int {
	dot := strings.last_index_byte(path, '.')
	return dot > strings.last_index_byte(path, '/') ? dot : len(path)
}

plan_do :: proc(p: Plan) {
	switch p.act {
	case .None: if p.why != "" { set_status("%s", p.why) }
	case .Give:
		ed.selected = p.node
		clear(&sel_multi)
		give_file(p.node, p.prop, p.path)
	case .Say: script_drop_text(fmt.tprintf("\"%s\"", p.path))
	case .Move: move_path(p.path, join_rel(p.prop, base_name(p.path)))
	case .Add:
		if !os.exists(project_path(p.path)) { set_status("there is no file %s", p.path); return }
		n: ^Node
		if p.prop == "" { n = add_scene(p.path, p.node, p.place) } else {
			n = engine.node_new(p.kind)
			engine.node_rename(n, name_from_path(p.path[:dot_of(p.path)]))
			if p.kind == .Label { engine.set_text(&n.text, "Text") }
			if !put_new(n, p.node, p.place) { return }
			give_file(n, p.prop, p.path)
			log_event(.Add, "Added %s under '%s'", node_label(n), p.node.name)
		}
		if n == nil || !p.placed { return }
		if engine.is_2d(n) { engine.node_put_at(n, engine.world_flip(p.flat)) }
		if engine.is_3d(n) { engine.node3d_put_at(n, p.deep) }
		mark_changed(true)
	}
}

// Called every frame after the UI is built, with the raw mouse (like prop_dnd).
file_dnd :: proc() {
	if !fd.on { return }
	mx, my: i32
	left := mouse_state(&mx, &my) & u32(SDL.BUTTON_LMASK) != 0
	dx, dy := mx - fd.start.x, my - fd.start.y
	if left {
		if dx * dx + dy * dy > 36 { fd.active = true }
		if !fd.active { return }
		fd.plan = drop_plan(fd.path, mx, my)
		text := plan_text(fd.plan)
		drag_chip(text != "" ? text : fd.path, mx, my)
		return
	}
	if fd.active { plan_do(drop_plan(fd.path, mx, my)) } else { file_clicked(fd.path) }
	fd.on, fd.active, fd.plan = false, false, {}
}
