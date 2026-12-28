package editor

import "core:fmt"
import "core:slice"
import "core:strings"
import SDL "vendor:sdl2"
import mu "vendor:microui"
import "../engine"
import "../uni"

// Looking for something in the open script (Ctrl+F), and putting another thing in its place (Ctrl+H). It is a small window in the
// corner of the code. Where it is is found once, until the script or what is looked for changes.

Match :: struct { at: Spot, size: int }

Find_State :: struct {
	open, replace: bool,
	exact, words:  bool, // the same letters, capitals and accents too; only whole words
	enter:  int,         // who is to have the keyboard: 1 = what is looked for, 2 = what goes in its place, 3 = the code
	ids:    [2]mu.Id,
	q, r:   [256]u8,
	ql, rl: int,

	found:   [dynamic]Match, // in order,
	doc:     ^Doc,           // in this script, as it was then,
	version: u64,
	asked:   string,         // of this
	how:     [2]bool,
}

// Where it is in the open script.
find_all :: proc(d: ^Doc) -> []Match {
	f := &ed.find
	q := string(f.q[:f.ql])
	how := [2]bool{f.exact, f.words}
	if f.doc == d && f.version == d.version && f.asked == q && f.how == how { return f.found[:] }
	f.doc, f.version, f.how = d, d.version, how
	engine.set_text(&f.asked, q)
	clear(&f.found)
	if q == "" { return nil }
	for l, y in d.lines {
		line := l[:]
		for x := 0; x < len(line); {
			n := f.exact ? (strings.has_prefix(string(line[x:]), q) ? len(q) : 0) : uni.match(string(line[x:]), q)
			inside := f.words && n > 0 && (cuts_word(line, x) || cuts_word(line, x + n))
			if n > 0 && !inside { append(&f.found, Match{{y, x}, n}); x += n } else { x = next_byte(line, x) }
		}
	}
	return f.found[:]
}

// Is there a letter of a word at both sides?
@(private = "file")
cuts_word :: proc(line: []u8, x: int) -> bool { return x > 0 && x < len(line) && is_word_byte(line[x - 1]) && is_word_byte(line[x]) }

match_end :: proc(p: Match) -> Spot { return {p.at.y, p.at.x + p.size} }

// To the first one from there on, or to the last one before; round the script.
@(private = "file")
find_from :: proc(d: ^Doc, from: Spot, back := false) {
	list := find_all(d)
	if len(list) == 0 { return }
	i := 0
	for i < len(list) && spot_less(list[i].at, from) { i += 1 }
	p := list[(back ? i - 1 + len(list) : i) % len(list)]
	clear(&d.carets)
	choose(d, p.at, match_end(p))
}

find_next :: proc(d: ^Doc, back := false) {
	a, b := chosen(d)
	find_from(d, back ? a : b, back)
}

// The one that is chosen: its place in the list; -1 = what is chosen is none of them.
@(private = "file")
find_current :: proc(d: ^Doc) -> int {
	a, b := chosen(d)
	for p, i in find_all(d) { if p.at == a && match_end(p) == b { return i } }
	return -1
}

find_open :: proc(d: ^Doc, replace: bool) {
	f := &ed.find
	if a, b := chosen(d); a != b && a.y == b.y { set_buf(f.q[:], &f.ql, sel_text(d)) }
	f.open, f.replace, f.enter = true, replace, 1
	ed.code_focus = false
	complete_close()
}

find_close :: proc() {
	ed.find.open = false
	mu.set_focus(&ed.ui.ctx, 0)
	ed.code_focus = ed.tab == .Script && ed.doc != nil
}

replace_one :: proc(d: ^Doc) {
	if find_current(d) >= 0 {
		a, b := chosen(d)
		edit_start(d)
		cursor_to(d, change(d, a, b, string(ed.find.r[:ed.find.rl])))
	}
	find_from(d, cursor(d))
}

replace_all :: proc(d: ^Doc) {
	list := slice.clone(find_all(d), context.temp_allocator)
	if len(list) == 0 { return }
	edit_start(d)
	#reverse for p in list { change(d, p.at, match_end(p), string(ed.find.r[:ed.find.rl])) } // from the last one: the others stay where they were
	set_status("Replaced %d occurrences", len(list))
}

// The keys while the code does not have them. true = it was for this window.
find_key :: proc(sym: SDL.Keycode) -> bool {
	f, d := &ed.find, ed.doc
	if d == nil || ed.tab != .Script { return false }
	id := ed.ui.ctx.focus_id
	in_field := f.open && id != 0 && (id == f.ids[0] || id == f.ids[1])
	if ed.ctrl_down && (sym == .F || sym == .H) {
		if in_field { f.replace, f.enter = sym == .H, 1 } else { find_open(d, sym == .H) }
		return true
	}
	if !in_field { return false }
	#partial switch sym {
	case .ESCAPE:           find_close()
	case .RETURN, .KP_ENTER: if id == f.ids[1] { replace_one(d) } else { find_next(d, ed.shift_down) }
	case .F3:               find_next(d, ed.shift_down)
	case .TAB:              if f.replace { f.enter = id == f.ids[0] ? 2 : 1 }
	case .Z, .Y: // of the code: here there is little to undo
		if !ed.ctrl_down { return false }
		if sym == .Y || ed.shift_down { doc_redo(d) } else { doc_undo(d) }
	case: return false
	}
	return true
}

find_window :: proc(ctx: ^mu.Context) {
	f, d := &ed.find, ed.doc
	if !f.open || d == nil || ed.tab != .Script { return }
	ta := text_area()
	w := min(ta.w - 24, wide(480))
	if w < 240 { return }
	if !panel_window(ctx, "Find", {ta.x + ta.w - w - BAR_W - 4, ta.y + 6, w, f.replace ? tall(72, 2) : tall(40)}, {.NO_TITLE, .NO_SCROLL}) { return }
	defer mu.end_window(ctx)

	list, now := find_all(d), find_current(d)
	count: string
	switch {
	case f.ql == 0:      count = ""
	case len(list) == 0: count = T("no results")
	case now >= 0:       count = fmt.tprintf(T("%d of %d"), now + 1, len(list))
	case:                count = fmt.tprintf(T("%d found"), len(list))
	}
	small := mu.Font(&ed.ui.fonts[.Small])
	count_w := max(ctx.text_width(small, count), 56)
	mu.layout_row(ctx, {-(count_w + 5 * 26 + 6 * 5), count_w, 26, 26, 26, 26, -1}, tall(26))
	f.ids[0] = find_field(ctx, f.q[:], &f.ql, T("Find..."), f.enter == 1)
	if string(f.q[:f.ql]) != f.asked { a, _ := chosen(d); find_from(d, a) } // as it is written
	r := mu.layout_next(ctx)
	mu.draw_text(ctx, small, count, {r.x, r.y + (r.h - ctx.text_height(small)) / 2}, mu_col(len(list) == 0 ? C_ERR : C_TEXT_DIM))
	// the keyboard goes back to what is looked for after each button
	if toggle(ctx, "Aa", T("The same letters: capitals and accents too"), f.exact) { f.exact, f.enter = !f.exact, 1 }
	if toggle(ctx, "[ab]", T("Only whole words"), f.words) { f.words, f.enter = !f.words, 1 }
	if icon_button(ctx, IC_UP, T("The one before (Shift+F3)"), enabled = len(list) > 0) { find_next(d, true); f.enter = 1 }
	if icon_button(ctx, IC_DOWN, T("The next one (F3)"), enabled = len(list) > 0) { find_next(d); f.enter = 1 }
	if icon_button(ctx, IC_CLOSE, T("Close (Esc)"), tint = C_TEXT_DIM) { find_close() }
	if f.replace {
		one, all := T("Replace"), T("Replace all")
		one_w, all_w := ctx.text_width(ctx.style.font, one) + 20, ctx.text_width(ctx.style.font, all) + 20
		mu.layout_row(ctx, {-(one_w + all_w + 2 * 5), one_w, -1}, tall(26))
		f.ids[1] = find_field(ctx, f.r[:], &f.rl, T("Put this in its place"), f.enter == 2)
		if .SUBMIT in mu.button(ctx, one) { replace_one(d); f.enter = 3 }
		if .SUBMIT in mu.button(ctx, all) { replace_all(d); f.enter = 3 }
	}
	if ctx.mouse_pressed_bits != {} { return } // the keyboard goes to where the mouse has been pressed, until the next frame
	if f.enter == 3 { mu.set_focus(ctx, 0); ed.code_focus = true }
	f.enter = 0
}

@(private = "file")
find_field :: proc(ctx: ^mu.Context, buf: []u8, size: ^int, hint: string, enter: bool) -> mu.Id {
	id := mu.get_id(ctx, uintptr(raw_data(buf)))
	if enter && ctx.mouse_pressed_bits == {} { mu.set_focus(ctx, id); box_enter(ctx, id, size^) }
	tbox(ctx, buf, size, hint)
	if ctx.focus_id == id { ed.code_focus = false }
	return id
}

// A few letters that are on or off.
@(private = "file")
toggle :: proc(ctx: ^mu.Context, label, tip: string, on: bool) -> bool {
	id := mu.get_id(ctx, label)
	r := mu.layout_next(ctx)
	mu.update_control(ctx, id, r, {})
	over := ctx.hover_id == id
	if on || over { mu_fill_round(ctx, r, 5, mu_col(on ? C_ACCENT_BG : {58, 65, 82, 255})) }
	small := mu.Font(&ed.ui.fonts[.Small])
	mu.draw_text(ctx, small, label, {r.x + (r.w - ctx.text_width(small, label)) / 2, r.y + (r.h - ctx.text_height(small)) / 2}, mu_col(on ? C_ACCENT_LIT : C_TEXT))
	ui_tip(&ed.ui, id, r, over, tip)
	return ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == id
}
