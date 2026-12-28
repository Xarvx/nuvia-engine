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
			script_drop_prop(pd.node, pd.name, mx, my, ed.ctrl_down)
		}
		pd.on, pd.active = false, false
	}
}

// The label that follows the pointer while something is dragged: a property, a node, a file. It lasts one frame.
drag_chip :: proc(text: string, mx, my: i32) { ed.chip, ed.chip_pos = text, {mx + 14, my + 10} }

draw_drag_chip :: proc(ui: ^UI, win_w: i32) { // after the UI
	if ed.chip == "" { return }
	w := text_width(ui, &ui.fonts[.Sans], ed.chip) + 20
	x, y := max(min(ed.chip_pos.x, win_w - w - 4), 4), ed.chip_pos.y
	fill_round(ui.renderer, x - 1, y - 1, w + 2, tall(28), 5, C_ACCENT)
	fill_round(ui.renderer, x, y, w, tall(26), 4, {14, 16, 21, 250})
	draw_text(ui, .Sans, x + 10, y + 4, ed.chip, C_TEXT)
	ed.chip = ""
}
