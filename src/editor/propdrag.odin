package editor

import "core:fmt"
import SDL "vendor:sdl2"
import mu "vendor:microui"
import "../engine"

// Dragging a property name from the inspector into the script editor writes the code that reads it:
//   the open script belongs to the selected node  ->  `position`            (properties are bare names in its own script)
//   another node                                   ->  `$Player.position`
// Ctrl also declares `@ready var <node>` for the node and uses it: `player.position` (like dropping a node does).

Prop_Rect :: struct { r: mu.Rect, name: string }

Prop_Drag :: struct {
	rects, rects_prev: [dynamic]Prop_Rect, // where the inspector shows each name (filled by name_cell)
	on, active: bool,
	node:       ^Node,
	start:      [2]i32,
	name:       string, // the property
}

pd: Prop_Drag

swap_prop_rects :: proc() {
	pd.rects, pd.rects_prev = pd.rects_prev, pd.rects
	clear(&pd.rects)
}

// Called every frame after the UI is built (like tree_dnd, with the raw mouse).
prop_dnd :: proc() {
	@(static) prev_left: bool
	mx, my: i32
	left := mouse_state(&mx, &my) & u32(SDL.BUTTON_LMASK) != 0
	defer prev_left = left
	if left && !prev_left && !pd.on && ed.selected != nil {
		for pr in pd.rects_prev {
			if !point_in(pr.r, mx, my) { continue }
			pd.on, pd.active, pd.node, pd.start = true, false, ed.selected, {mx, my}
			engine.set_text(&pd.name, pr.name) // the one of the row is not kept
			break
		}
	}
	if !pd.on { return }
	if left {
		dx, dy := mx - pd.start.x, my - pd.start.y
		if dx * dx + dy * dy > 36 { pd.active = true }
		if pd.active {
			over_code := ed.tab == .Script && ed.doc != nil && point_in(code_rect(), mx, my)
			drag_chip(over_code ? fmt.tprintf("%s   (Ctrl: @ready var)", prop_code(pd.node, pd.name, false)) : pd.name, mx, my)
		}
	} else {
		if pd.active && pd.node != nil && !pd.node.freed && ed.tab == .Script && ed.doc != nil && point_in(code_rect(), mx, my) {
			mods := SDL.GetModState()
			script_drop_prop(pd.node, pd.name, mx, my, mods & {.LCTRL, .RCTRL} != {} || ed.ctrl_down)
		}
		pd.on, pd.active = false, false
	}
}

// The code that reads `name` of `n` from the open script.
prop_code :: proc(n: ^Node, name: string, declare: bool) -> string {
	d := ed.doc
	if d == nil { return name }
	owner := script_owner_node(d.path)
	if owner == n { return name }
	if declare { return fmt.tprintf("%s.%s", node_var_name(n, d), name) }
	return fmt.tprintf("%s.%s", node_ref_text(owner, n), name)
}

script_drop_prop :: proc(n: ^Node, name: string, mx, my: i32, ctrl: bool) {
	d := ed.doc
	if d == nil || n == nil { return }
	owner := script_owner_node(d.path)
	before_edit(d, true)
	x, y := doc_pos_from_mouse(d, code_rect(), mx, my)
	clear(&d.carets)
	place_cursor(d, x, y, false)
	insert := name
	if owner != n {
		if ctrl {
			var_name := node_var_name(n, d)
			insert_decl_line(d, fmt.tprintf("@ready var %s = %s", var_name, node_ref_text(owner, n)))
			insert = fmt.tprintf("%s.%s", var_name, name)
			set_status("Added @ready var %s", var_name)
		} else {
			insert = fmt.tprintf("%s.%s", node_ref_text(owner, n), name)
		}
	}
	d.cy = clamp(d.cy, 0, len(d.lines) - 1)
	d.cx = clamp(d.cx, 0, len(d.lines[d.cy]))
	d.ax, d.ay = d.cx, d.cy
	doc_insert(d, insert)
	ed.code_focus = true
	d.reveal = true
}

// Puts a text in the code, where the pointer is.
script_drop_text :: proc(text: string) {
	d := ed.doc
	if d == nil { return }
	mx, my: i32
	mouse_state(&mx, &my)
	before_edit(d, true)
	x, y := doc_pos_from_mouse(d, code_rect(), mx, my)
	clear(&d.carets)
	place_cursor(d, x, y, false)
	doc_insert(d, text)
	ed.code_focus = true
	d.reveal = true
}

// The label that follows the pointer while something is dragged: a property, a node, a file. It lasts one frame.
drag_chip :: proc(text: string, mx, my: i32) { ed.chip, ed.chip_pos = text, {mx + 14, my + 10} }

draw_drag_chip :: proc(ui: ^UI, win_w: i32) { // after the UI
	if ed.chip == "" { return }
	w := text_width(ui, &ui.fonts[.Sans], ed.chip) + 20
	x, y := max(min(ed.chip_pos.x, win_w - w - 4), 4), ed.chip_pos.y
	fill_round(ui.renderer, x - 1, y - 1, w + 2, 28, 5, C_ACCENT)
	fill_round(ui.renderer, x, y, w, 26, 4, {14, 16, 21, 250})
	draw_text(ui, .Sans, x + 10, y + 4, ed.chip, C_TEXT)
	ed.chip = ""
}
