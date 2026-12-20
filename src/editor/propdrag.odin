package editor

import "core:fmt"
import "core:strings"
import SDL "vendor:sdl2"
import mu "vendor:microui"
import "../engine"

// Dragging a property name from the inspector into the script editor writes the code that reads it:
//   the open script belongs to the selected node  ->  `position`            (properties are bare names in its own script)
//   another node                                   ->  `$Player.position`
// Ctrl also declares `@ready var <node>` for the node and uses it: `player.position` (like dropping a node does).

Prop_Rect :: struct { r: mu.Rect, eng: string }

Prop_Drag :: struct {
	rects, rects_prev: [dynamic]Prop_Rect,
	on, active:   bool,
	eng:          string,
	node:         ^engine.Node,
	start:        [2]i32,
	chip, name:   string, // drag chip text; the property identifier
	rev:          map[string]string, // translated label -> English label (both persistent strings of the language table)
	rev_code:     string,
}

pd: Prop_Drag
in_inspector: bool

// English label of an inspector label (it may be translated), or "" when it is not a known UI text.
english_of :: proc(label: string) -> string {
	if pd.rev == nil || pd.rev_code != lang.code {
		clear(&pd.rev)
		if pd.rev == nil { pd.rev = make(map[string]string) }
		pd.rev_code = lang.code
		for &e in lang.table.entries {
			pd.rev[e.key] = e.key
			if v, ok := e.values[lang.code]; ok && v != "" { pd.rev[v] = e.key }
		}
	}
	return pd.rev[label] or_else ""
}

// `Z index` -> `z_index`: the identifier KScript uses for a property shown with this English label.
prop_ident :: proc(eng: string) -> string {
	sb := strings.builder_make(context.temp_allocator)
	for i in 0 ..< len(eng) {
		c := eng[i]
		switch {
		case c >= 'A' && c <= 'Z': strings.write_byte(&sb, c + 32)
		case (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_': strings.write_byte(&sb, c)
		case c == ' ' || c == '-': strings.write_byte(&sb, '_')
		case c == '(' : return strings.to_string(sb) // "Max FPS (0=off)": the text after the bracket is not part of the name
		}
	}
	return strings.to_string(sb)
}

// A property label of the inspector: draws like mu.label and remembers where it is so it can be dragged.
prop_label :: proc(ctx: ^mu.Context, label: string) {
	r := mu.layout_next(ctx)
	mu.draw_control_text(ctx, label, r, .TEXT, {})
	if !in_inspector || ed.selected == nil || label == "" || mu.check_clip(ctx, r) == .ALL { return }
	if eng := english_of(label); eng != "" { append(&pd.rects, Prop_Rect{r, eng}) }
}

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
	pd.chip = ""
	if left && !prev_left && !pd.on && ed.selected != nil {
		for pr in pd.rects_prev {
			if !point_in(pr.r, mx, my) { continue }
			name := prop_ident(pr.eng)
			if name == "" { continue }
			if _, ok := engine.node_get_prop(&ed.selected.native, name); !ok { continue } // not a script-visible property of this node
			pd.on, pd.active, pd.eng, pd.name, pd.node, pd.start = true, false, pr.eng, name, ed.selected, {mx, my}
			break
		}
	}
	if !pd.on { return }
	if left {
		dx, dy := mx - pd.start.x, my - pd.start.y
		if dx * dx + dy * dy > 36 { pd.active = true }
		if pd.active {
			over_code := ed.tab == .Script && ed.doc != nil && point_in(code_rect(), mx, my)
			pd.chip = over_code ? fmt.tprintf("%s   (Ctrl: @ready var)", prop_code(pd.node, pd.name, false)) : pd.name
			ed.chip_pos = {mx + 14, my + 10}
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
prop_code :: proc(n: ^engine.Node, name: string, declare: bool) -> string {
	d := ed.doc
	if d == nil { return name }
	owner := script_owner_node(d.path)
	if owner == n { return name }
	if declare { return fmt.tprintf("%s.%s", node_var_name(n, d), name) }
	return fmt.tprintf("%s.%s", node_ref_text(owner, n), name)
}

script_drop_prop :: proc(n: ^engine.Node, name: string, mx, my: i32, ctrl: bool) {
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

// Small label that follows the pointer while a property is dragged (drawn after the UI).
draw_drag_chip :: proc(ui: ^UI) {
	if pd.chip == "" { return }
	w := text_width(ui, &ui.fonts[.Sans], pd.chip) + 20
	x, y := ed.chip_pos.x, ed.chip_pos.y
	fill_round(ui.renderer, x - 1, y - 1, w + 2, 28, 5, C_ACCENT)
	fill_round(ui.renderer, x, y, w, 26, 4, {14, 16, 21, 250})
	draw_text(ui, .Sans, x + 10, y + 4, pd.chip, C_TEXT)
}
