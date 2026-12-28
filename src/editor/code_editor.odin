package editor

import "core:fmt"
import "core:math"
import "core:slice"
import SDL "vendor:sdl2"
import mu "vendor:microui"

// The script editor: its keys, its mouse and how it is seen. What changes the text is in code_text.odin, code_lines.odin and
// code_multi.odin; what the names are, in code_names.odin; what is offered while one writes, in code_complete.odin.

// The size of its letters (Ctrl+wheel): what each one takes. The numbers and the points where the game stops go on their left.
cell_w:   int = 11
line_h:   int = 24
gutter_w: int = 76

BAR_W :: 12 // the scroll bar

code_size_changed :: proc() {
	cell_w = prefs.code
	line_h = int(f32(cell_w) * 2.18 + 0.5)
	gutter_w = cell_w * 7 - 1
	if ed.ui.renderer != nil { fonts_set(&ed.ui) }
}

code_zoom :: proc(dir: int) {
	prefs.code = clamp(prefs.code + dir, 8, 20)
	if prefs.code == cell_w { return }
	code_size_changed()
	save_prefs()
	set_status("Code size %d%%", percent(cell_w, PREFS_FIRST.code))
}

// ---------------- the open scripts ----------------

save_all_docs :: proc() -> (ok: bool) {
	ok = true
	for d in ed.docs { if doc_dirty(d) { ok &= doc_save(d) } }
	return
}

find_doc :: proc(path: string) -> ^Doc {
	for d in ed.docs { if d.path == path { return d } }
	return nil
}

switch_doc :: proc(d: ^Doc) {
	if ed.doc != d { complete_close() }
	ed.doc, ed.tab, ed.code_focus = d, .Script, true
}

goto_line :: proc(d: ^Doc, line: int) {
	switch_doc(d)
	clear(&d.carets)
	cursor_to(d, {line, 0})
}

// It is saved first: if that cannot be, it stays open.
close_doc :: proc(d: ^Doc) -> bool {
	if doc_dirty(d) && !doc_save(d) { return false }
	drop_doc(d)
	return true
}

// Without saving it.
drop_doc :: proc(d: ^Doc) {
	i, found := slice.linear_search(ed.docs[:], d)
	if !found { return }
	ordered_remove(&ed.docs, i)
	if ed.doc == d { ed.doc = len(ed.docs) > 0 ? ed.docs[min(i, len(ed.docs) - 1)] : nil }
	if ed.find.doc == d { ed.find.doc = nil }
	complete_close()
	append(&ed.docs_closed, d) // who is using it now can go on: it is freed when the frame is over
}

docs_free_closed :: proc() {
	for d in ed.docs_closed { doc_free(d) }
	clear(&ed.docs_closed)
}

@(private = "file")
Tab_Cell :: struct { r, close: mu.Rect, doc: ^Doc, label: string }

@(private = "file") tabs_from: i32  // when they do not fit
@(private = "file") tabs_seen: ^Doc // the one in front is always seen, from the moment it is

@(private = "file")
doc_tab_cells :: proc() -> []Tab_Cell {
	cells := make([dynamic]Tab_Cell, context.temp_allocator)
	v, x := ed.viewport, i32(0)
	room := v.w - 8
	for d in ed.docs {
		label := base_name(d.path)
		for o in ed.docs { if o != d && base_name(o.path) == label { label = d.path } }
		w := text_width(&ed.ui, &ed.ui.fonts[.Sans], label) + 62
		append(&cells, Tab_Cell{{x, v.y + 3, w, doc_tab_h - 3}, {}, d, label})
		if d == ed.doc && tabs_seen != d { tabs_seen = d; tabs_from = max(min(tabs_from, x), x + w - room) }
		x += w + 2
	}
	tabs_from = clamp(tabs_from, 0, max(x - 2 - room, 0))
	for &c in cells { c.r.x += v.x + 4 - tabs_from; c.close = icon_at(c.r, c.r.x + c.r.w - 24, 18) }
	return cells[:]
}

@(private = "file")
draw_doc_tabs :: proc(mx, my: i32) {
	rend, ui, v := ed.ui.renderer, &ed.ui, ed.viewport
	fill_rect(rend, v.x, v.y, v.w, doc_tab_h, C_BG)
	fill_rect(rend, v.x, v.y + doc_tab_h - 1, v.w, 1, C_BORDER)
	SDL.RenderSetClipRect(rend, &SDL.Rect{v.x, v.y, v.w, doc_tab_h})
	defer SDL.RenderSetClipRect(rend, nil)
	for c in doc_tab_cells() {
		active, over, on_close := c.doc == ed.doc, point_in(c.r, mx, my), point_in(c.close, mx, my)
		if active { fill_rect(rend, c.r.x, c.r.y, c.r.w, c.r.h, C_BG_DEEP); fill_rect(rend, c.r.x, c.r.y, c.r.w, 2, C_ACCENT) } else if over { fill_rect(rend, c.r.x, c.r.y, c.r.w, c.r.h, {30, 33, 42, 255}) }
		draw_icon(rend, IC_SCRIPT, icon_at(c.r, c.r.x + 8), {240, 200, 110, 255})
		draw_text(ui, .Sans, c.r.x + 30, c.r.y + 4, c.label, active ? C_TEXT : C_TEXT_DIM)
		switch {
		case doc_dirty(c.doc) && !on_close: fill_round(rend, c.close.x + 5, c.close.y + 5, 8, 8, 4, C_WARN)
		case active || over:
			if on_close { fill_round(rend, c.close.x, c.close.y, c.close.w, c.close.h, 4, {64, 40, 44, 255}) }
			draw_icon(rend, IC_CLOSE, {c.close.x + 3, c.close.y + 3, 12, 12}, on_close ? C_ERR : C_TEXT_DIM)
		}
	}
}

// ---------------- where things are ----------------

// Under the tabs.
code_rect :: proc() -> mu.Rect {
	v := ed.viewport
	return len(ed.docs) == 0 ? v : {v.x, v.y + doc_tab_h, v.w, v.h - doc_tab_h}
}

// The letters: without the numbers of the lines, nor what is said under them.
text_area :: proc() -> mu.Rect { r := code_rect(); return {r.x + i32(gutter_w), r.y, max(r.w - i32(gutter_w), 0), max(r.h - tall(28), 0)} }

@(private = "file")
rows_seen :: proc() -> int { return max(int(text_area().h) / line_h, 1) }

// The place of the text where the mouse is, the nearest one.
spot_at :: proc(d: ^Doc, mx, my: i32) -> Spot {
	ta := text_area()
	row := int(math.floor(f32(my - ta.y) / f32(line_h)))
	y := clamp(d.top + clamp(row, -1, rows_seen()), 0, len(d.lines) - 1)
	return {y, byte_at_col(d.lines[y][:], max((int(mx - ta.x) + cell_w / 2) / cell_w + d.left, 0))}
}

// The letter that is there; false = there is none.
@(private = "file")
letter_at :: proc(d: ^Doc, mx, my: i32) -> (at: Spot, ok: bool) {
	ta := text_area()
	if !point_in(ta, mx, my) { return }
	y, col := d.top + int(my - ta.y) / line_h, int(mx - ta.x) / cell_w + d.left
	if y >= len(d.lines) || col >= visual_col(d.lines[y][:], len(d.lines[y])) { return }
	return {y, byte_at_col(d.lines[y][:], col)}, true
}

@(private = "file")
x_of :: proc(d: ^Doc, at: Spot) -> i32 { return text_area().x + i32((visual_col(d.lines[at.y][:], at.x) - d.left) * cell_w) }

// The scroll bar, and the part of it that says where one is.
@(private = "file")
bar_of :: proc(d: ^Doc) -> (track, thumb: mu.Rect) {
	ta, rows := text_area(), rows_seen()
	track = {ta.x + ta.w - BAR_W, ta.y, BAR_W, ta.h}
	h := clamp(i32(int(ta.h) * rows / (len(d.lines) + rows - 1)), min(28, ta.h), ta.h)
	return track, {track.x, ta.y + i32(int(ta.h - h) * d.top / max(len(d.lines) - 1, 1)), BAR_W, h}
}

// ---------------- the keyboard ----------------

@(private = "file")
Move :: struct { sym: SDL.Keycode, ctrl, shift: bool }

@(private = "file")
move_cursor :: proc(d: ^Doc, data: rawptr) {
	k := (^Move)(data)
	a, b := chosen(d)
	at := cursor(d)
	keep_col := false
	#partial switch k.sym {
	case .LEFT:  at = a != b && !k.shift ? a : spot_before(d, at, k.ctrl)
	case .RIGHT: at = a != b && !k.shift ? b : spot_after(d, at, k.ctrl)
	case .END:   at = k.ctrl ? doc_end(d) : line_end(d, at.y)
	case .HOME:
		lead := indent_of(d.lines[at.y][:])
		at = k.ctrl ? {} : {at.y, at.x == lead ? 0 : lead}
	case: // up and down
		step := k.sym == .UP || k.sym == .DOWN ? 1 : max(rows_seen() - 1, 1)
		if k.sym == .UP || k.sym == .PAGEUP { step = -step }
		y := clamp(at.y + step, 0, len(d.lines) - 1)
		keep_col = y != at.y
		at = keep_col ? {y, byte_at_col(d.lines[y][:], d.want_col)} : step < 0 ? {} : doc_end(d)
	}
	cursor_to(d, at, k.shift, keep_col)
}

doc_key :: proc(d: ^Doc, e: ^SDL.Event) {
	ctrl, shift, alt := keys_held(e.key.keysym.mod)
	sym := e.key.keysym.sym
	if !ctrl && !alt && complete_key(d, sym) { return }
	offers := ed.ac.open
	#partial switch sym { // while these are held, nothing has been done yet
	case .LCTRL, .RCTRL, .LSHIFT, .RSHIFT, .LALT, .RALT, .LGUI, .RGUI, .CAPSLOCK, .MODE: return
	}
	complete_close()

	#partial switch sym {
	case .LEFT, .RIGHT, .UP, .DOWN, .HOME, .END, .PAGEUP, .PAGEDOWN:
		up := sym == .UP || sym == .PAGEUP
		if sym == .UP || sym == .DOWN {
			switch {
			case ctrl && alt:  caret_vertical(d, up ? -1 : 1); return
			case alt && shift: edit_start(d); duplicate_lines(d, below = !up); return
			case alt:          move_lines(d, up ? -1 : 1); return
			case ctrl:         d.top = clamp(d.top + (up ? -1 : 1), 0, len(d.lines) - 1); return
			}
		}
		if alt { return }
		if sym == .PAGEUP || sym == .PAGEDOWN { d.top = clamp(d.top + max(rows_seen() - 1, 1) * (up ? -1 : 1), 0, len(d.lines) - 1) } // the cursor stays where one looks at
		each_cursor(d, move_cursor, &Move{sym, ctrl, shift})
	case .RETURN, .KP_ENTER:
		if ctrl { new_line(d, above = shift); return }
		edit_start(d)
		each_cursor(d, proc(d: ^Doc, _: rawptr) { doc_enter(d) })
	case .BACKSPACE, .DELETE:
		m := Move{sym, ctrl, shift}
		edit_start(d, !ctrl && !has_sel(d))
		each_cursor(d, proc(d: ^Doc, data: rawptr) {
			m := (^Move)(data)
			if m.sym == .BACKSPACE { doc_backspace(d, m.ctrl) } else { doc_delete(d, m.ctrl) }
		}, &m)
		if offers { complete_update(d) }
	case .TAB:
		if ctrl {
			i, _ := slice.linear_search(ed.docs[:], d)
			switch_doc(ed.docs[(i + (shift ? len(ed.docs) - 1 : 1)) % len(ed.docs)])
			return
		}
		m := Move{sym, ctrl, shift}
		edit_start(d)
		each_cursor(d, proc(d: ^Doc, data: rawptr) { doc_tab(d, (^Move)(data).shift) }, &m)
	case .ESCAPE:
		d.hint_on = false
		switch {
		case offers:
		case len(d.carets) > 0: clear(&d.carets)
		case ed.find.open: find_close()
		case has_sel(d): cursor_to(d, cursor(d))
		}
	case .F3:  find_next(d, back = shift)
	case .F12: if shift { name_uses_open(d) } else { go_to(d, d.cy, d.cx) }
	case .F2:  rename_open(d)
	case:
		if !ctrl { return }
		#partial switch sym {
		case .S: save_all_docs()
		case .Z: if shift { doc_redo(d) } else { doc_undo(d) }
		case .Y: doc_redo(d)
		case .A: clear(&d.carets); choose(d, {}, doc_end(d)); d.reveal = false
		case .C: doc_copy(d, false)
		case .X: doc_copy(d, true)
		case .V: doc_paste(d)
		case .F: find_open(d, false)
		case .H: find_open(d, true)
		case .W: close_doc(d)
		case .D: if shift { caret_next_same(d) } else { duplicate_lines(d) }
		case .K: if shift { delete_lines(d) }
		case .L: select_lines(d)
		case .SPACE: complete_update(d, asked = true)
		case .SLASH, .KP_DIVIDE: toggle_comment(d)
		case .RIGHTBRACKET: indent_lines(d, false)
		case .LEFTBRACKET:  indent_lines(d, true)
		}
	}
}

// What the keyboard writes.
doc_text_input :: proc(d: ^Doc, text: string) {
	if text == "" { return }
	written := text
	edit_start(d, !has_sel(d))
	each_cursor(d, proc(d: ^Doc, data: rawptr) { insert_typed(d, (^string)(data)^) }, &written)
	if c := text[len(text) - 1]; c == '(' || c == ',' { d.hint_on = true }
	if prefs.offers != 0 || ed.ac.open { complete_update(d) }
}

// ---------------- the mouse ----------------

Code_Drag :: enum u8 { None, Letters, Words, Lines, Bar }

@(private = "file") left_was, middle_was: bool

// What is chosen goes from where the button went down to where the mouse is, by letters, words or lines.
@(private = "file")
drag_to :: proc(d: ^Doc, mx, my: i32) {
	ta := text_area()
	if my < ta.y || my >= ta.y + ta.h { // beyond what is seen, a line each time
		if sdl_ticks() - d.drag_ms < 30 { return }
		d.drag_ms = sdl_ticks()
	}
	at := spot_at(d, mx, my)
	a, b := at, at
	#partial switch d.drag {
	case .Words: a, b = word_at(d, at)
	case .Lines: a, b = {at.y, 0}, at.y + 1 < len(d.lines) ? {at.y + 1, 0} : line_end(d, at.y)
	}
	if spot_less(at, d.drag_a) { choose(d, d.drag_b, a) } else { choose(d, d.drag_a, spot_less(b, d.drag_b) ? d.drag_b : b) }
}

code_mouse :: proc(d: ^Doc, over: bool, mx, my: i32) {
	buttons := mouse_state(nil, nil)
	left, middle := buttons & u32(SDL.BUTTON_LMASK) != 0, buttons & u32(SDL.BUTTON_MMASK) != 0
	pressed, pressed_middle := left && !left_was, middle && !middle_was
	left_was, middle_was = left, middle
	r, ta := code_rect(), text_area()
	track, thumb := bar_of(d)

	if ed.rclick && over && point_in(ta, ed.rclick_pos.x, ed.rclick_pos.y) { // its menu; the cursor goes there, unless it is on what is chosen
		if at := spot_at(d, ed.rclick_pos.x, ed.rclick_pos.y); !in_chosen(d, at) { clear(&d.carets); cursor_to(d, at) }
		ed.code_focus = true
		complete_close()
		mn.kind, mn.node, mn.want, mn.claimed = .Script, nil, true, true
	}
	switch {
	case !(pressed || pressed_middle): if d.drag != .None { if !left { d.drag = .None } else if d.drag == .Bar { bar_to(d, my) } else { drag_to(d, mx, my) } }
	case !over: if !ed.click_front { ed.code_focus = false } // whoever answers a question goes on writing after it
	case my < r.y: // the tabs
		for c in doc_tab_cells() {
			if !point_in(c.r, mx, my) { continue }
			if pressed_middle || point_in(c.close, mx, my) { close_doc(c.doc) } else { switch_doc(c.doc) }
		}
	case !pressed:
	case complete_mouse(d, ta, mx, my, true): ed.code_focus = true
	case my >= ta.y + ta.h: next_problem(d)
	case mx < ta.x: dbg_toggle(d.path, min(d.top + int(my - ta.y) / line_h, len(d.lines) - 1))
	case point_in(track, mx, my) && len(d.lines) > 1:
		d.drag, d.bar_at = .Bar, int(point_in(thumb, mx, my) ? my - thumb.y : thumb.h / 2)
		bar_to(d, my)
	case:
		ed.code_focus = true
		complete_close()
		at := spot_at(d, mx, my)
		if ed.click_alt { caret_toggle(d, at); return }
		clear(&d.carets)
		if ed.click_ctrl { if _, on := letter_at(d, mx, my); on && go_to(d, at.y, at.x) { return } }
		d.drag = ed.clicks == 2 ? .Words : ed.clicks >= 3 ? .Lines : .Letters
		d.drag_a, d.drag_b = at, at
		if ed.click_shift && ed.clicks < 2 { d.drag_a, d.drag_b = {d.ay, d.ax}, {d.ay, d.ax} }
		#partial switch d.drag {
		case .Words: d.drag_a, d.drag_b = word_at(d, at)
		case .Lines: d.drag_a, d.drag_b = {at.y, 0}, at.y + 1 < len(d.lines) ? {at.y + 1, 0} : line_end(d, at.y)
		}
		drag_to(d, mx, my)
	}
}

@(private = "file")
bar_to :: proc(d: ^Doc, my: i32) {
	track, thumb := bar_of(d)
	room := int(track.h - thumb.h)
	if room > 0 { d.top = clamp(int(my - track.y) - d.bar_at, 0, room) * (len(d.lines) - 1) / room }
}

code_wheel :: proc(d: ^Doc, notches: i32, mx, my: i32) {
	switch {
	case ed.ctrl_down:       code_zoom(notches > 0 ? 1 : -1)
	case my < code_rect().y: tabs_from -= notches * 60
	case complete_wheel(d, text_area(), mx, my, int(notches)):
	case ed.shift_down:      d.left = max(d.left - int(notches) * 6, 0)
	case:                    d.top = clamp(d.top - int(notches) * 3, 0, len(d.lines) - 1)
	}
}

// To the next thing that is wrong, from the cursor on.
@(private = "file")
next_problem :: proc(d: ^Doc) {
	best: ^Diag
	for &g in d.diags {
		if g.sev == .Info { continue }
		turn :: proc(d: ^Doc, line: int) -> int { return line > d.cy ? line - d.cy : line - d.cy + len(d.lines) }
		if best == nil || turn(d, g.line) < turn(d, best.line) { best = &g }
	}
	if best != nil { from, _ := diag_room(d, best^); goto_line(d, best.line); cursor_to(d, {best.line, from}) }
}

// ---------------- how it looks ----------------

draw_code :: proc() {
	d, rend, ui := ed.doc, ed.ui.renderer, &ed.ui
	v := ed.viewport
	mx, my: i32
	mouse_state(&mx, &my)
	fill_rect(rend, v.x, v.y, v.w, v.h, C_BG_DEEP)
	if d == nil {
		draw_text(ui, .Sans, v.x + 24, v.y + 24, T("Open a script from Files or the Inspector (Script > Edit)."), C_TEXT_DIM)
		return
	}
	draw_doc_tabs(mx, my)
	ta, rows := text_area(), rows_seen()
	cols := int(ta.w) / cell_w
	if d.reveal {
		d.reveal = false
		d.top = max(min(d.top, d.cy), d.cy - rows + 1)
		col := visual_col(d.lines[d.cy][:], d.cx)
		d.left = max(min(d.left, max(col - 2, 0)), col - cols + 4)
	}
	d.top, d.left = clamp(d.top, 0, len(d.lines) - 1), max(d.left, 0)
	if !d.checked && sdl_ticks() - d.edit_ms > DIAG_DELAY_MS { doc_diagnose(d) }

	SDL.RenderSetClipRect(rend, &SDL.Rect{ta.x, ta.y, ta.w, ta.h})
	last := min(d.top + rows, len(d.lines) - 1)
	draw_marks(d, last)
	for y in d.top ..= last { draw_line(d, y, cols) }
	for g in d.diags { if g.line >= d.top && g.line <= last { draw_wave(d, g) } }
	if ed.code_focus {
		if a, b, ok := bracket_pair(d); ok { draw_box(d, a); draw_box(d, b) }
		if (sdl_ticks() - d.moved_ms) / 500 % 2 == 0 {
			draw_cursor(d, cursor(d))
			for c in d.carets { draw_cursor(d, c.at) }
		}
		if ed.ctrl_down { draw_link(d, mx, my) }
	}
	SDL.RenderSetClipRect(rend, nil)
	draw_bar(d, mx, my)
	draw_gutter(d, last)
	if dbg.paused && dbg.path == d.path && dbg.line >= d.top && dbg.line <= last { // where the game has stopped
		fill_rect(rend, v.x, row_y(d, dbg.line), v.w, i32(line_h), {232, 188, 80, 50})
	}
	draw_complete(d, ta)
	draw_call_hint(d, ta)
	draw_code_status(d)
	if ed.code_focus { writing_at({x_of(d, cursor(d)), row_y(d, d.cy), 2, i32(line_h)}) }

	if at, on := letter_at(d, mx, my); point_in(ta, mx, my) && ui.ctx.hover_root == nil {
		ed.cursor = .IBeam
		if abs(mx - d.hover_px.x) > 2 || abs(my - d.hover_px.y) > 2 { d.hover_px, d.hover_since = {mx, my}, sdl_ticks() }
		if on && d.drag == .None && !ed.ac.open && sdl_ticks() - d.hover_since > 550 { // what the mouse rests on
			if card, ok := card_at(d, at.y, at.x); ok { ed.card, ed.card_on, ed.card_pos = card, true, {mx + 12, my + 20} }
		}
	} else { d.hover_since = sdl_ticks() }
}

@(private = "file")
row_y :: proc(d: ^Doc, y: int) -> i32 { return text_area().y + i32((y - d.top) * line_h) }

// Under the letters: the line of the cursor, what is chosen, and where what is looked for is.
@(private = "file")
draw_marks :: proc(d: ^Doc, last: int) {
	rend := ed.ui.renderer
	from_to :: proc(d: ^Doc, a, b: Spot, last: int, c: [4]u8) {
		for y in max(a.y, d.top) ..= min(b.y, last) {
			x0 := x_of(d, {y, y == a.y ? a.x : 0})
			x1 := y == b.y ? x_of(d, b) : x_of(d, line_end(d, y)) + i32(cell_w) // its end is chosen too
			fill_rect(ed.ui.renderer, x0, row_y(d, y), x1 - x0, i32(line_h), c)
		}
	}
	if !has_sel(d) && d.cy >= d.top && d.cy <= last { ta := text_area(); fill_rect(rend, ta.x, row_y(d, d.cy), ta.w, i32(line_h), {26, 29, 38, 255}) }
	if ed.find.open {
		list := find_all(d)
		i, _ := slice.binary_search_by(list, d.top, proc(p: Match, y: int) -> slice.Ordering { return p.at.y < y ? .Less : .Greater })
		for ; i < len(list) && list[i].at.y <= last; i += 1 { from_to(d, list[i].at, match_end(list[i]), last, {110, 90, 20, 255}) }
	}
	a, b := chosen(d)
	if a != b { from_to(d, a, b, last, C_SELECTED) }
	for c in d.carets { if c.at != c.from { if spot_less(c.at, c.from) { from_to(d, c.at, c.from, last, C_SELECTED) } else { from_to(d, c.from, c.at, last, C_SELECTED) } } }
}

@(private = "file")
draw_line :: proc(d: ^Doc, y, cols: int) {
	ui, line := &ed.ui, string(d.lines[y][:])
	x0, py := text_area().x - i32(d.left * cell_w), row_y(d, y)
	lead := visual_col(d.lines[y][:], indent_of(d.lines[y][:]))
	for k := TAB_W; k <= lead; k += TAB_W { if k >= d.left { fill_rect(ui.renderer, x0 + i32(k * cell_w), py, 1, i32(line_h), {44, 49, 63, 255}) } }
	draw_code_text(ui, line, x0, py, d.left - 1, d.left + cols)
}

// A line of code with its colours; of a long one, only the columns that are seen.
draw_code_text :: proc(ui: ^UI, line: string, x, y: i32, first := 0, last := max(int)) {
	toks := make([]Tok, len(line), context.temp_allocator)
	if len(line) <= 4000 { highlight(line, toks) } // nobody reads the colours of a longer one
	col := 0
	for r, i in line {
		if col > last { break }
		if col >= first && r != ' ' && r != '\t' { c := tok_colors[toks[i]]; draw_letter(ui, r, x + i32(col * cell_w), y, {c[0], c[1], c[2], 255}) }
		col += cells_at(r, col)
	}
}

@(private = "file")
diag_color :: proc(s: Severity) -> [4]u8 { return s == .Error ? C_ERR : s == .Warning ? C_WARN : C_ACCENT }

@(private = "file")
draw_wave :: proc(d: ^Doc, g: Diag) {
	from, to := diag_room(d, g)
	x0 := x_of(d, {g.line, from})
	x1, y := max(x_of(d, {g.line, to}), x0 + i32(cell_w)), row_y(d, g.line) + i32(line_h) - 3
	for x := x0; x < x1; x += 2 { fill_rect(ed.ui.renderer, x, y + (x - x0) / 2 % 2, 2, 1, diag_color(g.sev)) }
}

@(private = "file")
draw_box :: proc(d: ^Doc, at: Spot) {
	x, y, w, h := x_of(d, at), row_y(d, at.y), i32(cell_w), i32(line_h)
	c := paint({230, 200, 90, 255})
	SDL.SetRenderDrawColor(ed.ui.renderer, c.r, c.g, c.b, 255)
	SDL.RenderDrawRect(ed.ui.renderer, &SDL.Rect{x, y + 1, w, h - 2})
}

@(private = "file")
draw_cursor :: proc(d: ^Doc, at: Spot) { fill_rect(ed.ui.renderer, x_of(d, at), row_y(d, at.y), 2, i32(line_h), {240, 242, 250, 255}) }

// With Ctrl, the name under the mouse is a way to where it is declared.
@(private = "file")
draw_link :: proc(d: ^Doc, mx, my: i32) {
	at := letter_at(d, mx, my) or_else Spot{-1, 0}
	if at.y < 0 { return }
	f, ok := find_at(d, at.y, at.x)
	if !ok || (f.path == "" && f.node == nil && f.file == "" && !(f.known.is_node && f.known.script != "")) { return }
	x0, x1 := x_of(d, {at.y, f.from}), x_of(d, {at.y, f.from + len(f.word)})
	fill_rect(ed.ui.renderer, x0, row_y(d, at.y) + i32(line_h) - 2, x1 - x0, 1, C_ACCENT)
	ed.cursor = .Hand
}

@(private = "file")
draw_bar :: proc(d: ^Doc, mx, my: i32) {
	if len(d.lines) <= rows_seen() { return }
	rend := ed.ui.renderer
	track, thumb := bar_of(d)
	hot := d.drag == .Bar || point_in(track, mx, my)
	fill_rect(rend, track.x, track.y, track.w, track.h, hot ? C_BG : C_BG_DEEP)
	fill_rect(rend, thumb.x + 2, thumb.y, thumb.w - 4, thumb.h, hot ? {104, 112, 140, 255} : {64, 70, 92, 255})
	tick :: proc(d: ^Doc, track: mu.Rect, line: int, h: i32, c: [4]u8) { fill_rect(ed.ui.renderer, track.x, track.y + i32(int(track.h) * line / len(d.lines)), track.w, h, c) }
	if ed.find.open {
		seen := i32(-1)
		for p in find_all(d) { if at := i32(int(track.h) * p.at.y / len(d.lines)); at != seen { seen = at; tick(d, track, p.at.y, 2, {190, 156, 50, 255}) } }
	}
	for g in d.diags { if g.sev != .Info { tick(d, track, g.line, 3, diag_color(g.sev)) } }
}

@(private = "file")
draw_gutter :: proc(d: ^Doc, last: int) {
	rend, r, ta := ed.ui.renderer, code_rect(), text_area()
	h := i32(line_h)
	fill_rect(rend, r.x, ta.y, i32(gutter_w), ta.h, {21, 23, 30, 255})
	SDL.RenderSetClipRect(rend, &SDL.Rect{r.x, ta.y, i32(gutter_w), ta.h})
	defer SDL.RenderSetClipRect(rend, nil)
	for y in d.top ..= last {
		at := row_y(d, y)
		if dbg_has(d.path, y) { fill_round(rend, ta.x - 14, at + (h - 10) / 2, 10, 10, 5, {226, 70, 70, 255}) }
		draw_mono(&ed.ui, r.x + 20, at, fmt.tprintf("%4d", y + 1), y == d.cy ? C_TEXT : {92, 99, 116, 255})
	}
	for want in ([]Severity{.Info, .Warning, .Error}) { // the worst of each line is over the others
		for g in d.diags {
			if g.sev != want || g.line < d.top || g.line > last { continue }
			fill_rect(rend, r.x + 3, row_y(d, g.line) + 1, 17, 17, {21, 23, 30, 255})
			draw_icon(rend, want == .Error ? IC_ERROR : want == .Warning ? IC_WARNING : IC_INFO, {r.x + 4, row_y(d, g.line) + 2, 14, 14}, diag_color(want))
		}
	}
}

// Under the code: what is wrong, which script it is, and where the cursor is.
@(private = "file")
draw_code_status :: proc(d: ^Doc) {
	rend, ui, r := ed.ui.renderer, &ed.ui, code_rect()
	y := text_area().y + text_area().h
	sign := i32(14)
	sign_y := y + (tall(28) - sign) / 2
	fill_rect(rend, r.x, y, r.w, r.y + r.h - y, C_BG_RAISED)
	fill_rect(rend, r.x, y, r.w, 1, C_BORDER)
	SDL.RenderSetClipRect(rend, &SDL.Rect{r.x, y, r.w, r.y + r.h - y})
	defer SDL.RenderSetClipRect(rend, nil)
	errors, warnings := 0, 0
	said: ^Diag // of the line of the cursor, or the first of all
	for &g in d.diags {
		if g.sev == .Info { continue }
		if g.sev == .Error { errors += 1 } else { warnings += 1 }
		if said == nil || (g.line == d.cy && said.line != d.cy) { said = &g }
	}
	place := fmt.tprintf(T("Ln %d, Col %d"), d.cy + 1, visual_col(d.lines[d.cy][:], d.cx) + 1)
	if n := len(d.carets); n > 0 { place = fmt.tprintf("%s   %s", fmt.tprintf(T("%d cursors"), n + 1), place) }
	right := r.x + r.w - 12 - text_width(ui, &ui.fonts[.Small], place)
	y += (tall(28) - ui.fonts[.Small].height) / 2
	draw_text(ui, .Small, right, y, place, C_TEXT_DIM)
	x := r.x + 10
	if errors + warnings > 0 {
		draw_icon(rend, IC_ERROR, {x, sign_y, sign, sign}, errors > 0 ? C_ERR : C_TEXT_DIM)
		x += 18 + draw_text(ui, .Small, x + 18, y, fmt.tprintf("%d", errors), errors > 0 ? C_ERR : C_TEXT_DIM) + 10
		draw_icon(rend, IC_WARNING, {x, sign_y, sign, sign}, warnings > 0 ? C_WARN : C_TEXT_DIM)
		x += 18 + draw_text(ui, .Small, x + 18, y, fmt.tprintf("%d", warnings), warnings > 0 ? C_WARN : C_TEXT_DIM) + 14
	} else {
		draw_icon(rend, IC_CHECK_OK, {x, sign_y, sign, sign}, d.checked ? C_OK : C_TEXT_DIM)
		x += 20 + draw_text(ui, .Small, x + 20, y, d.checked ? T("No problems") : T("checking soon..."), d.checked ? C_OK : C_TEXT_DIM) + 14
	}
	text := said != nil ? fmt.tprintf("%d: %s", said.line + 1, said.msg) : fmt.tprintf("%s%s", d.path, doc_dirty(d) ? " *" : "")
	draw_text(ui, .Small, x, y, fit_text(mu.Font(&ui.fonts[.Small]), text, max(right - x - 16, 0)), errors > 0 ? C_TEXT : C_TEXT_DIM)
}
