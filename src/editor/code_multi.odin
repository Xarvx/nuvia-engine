package editor

import "core:fmt"
import "core:strings"
import SDL "vendor:sdl2"

// Script editor: several carets (Alt+click, Ctrl+Alt+Up/Down), automatic closing of brackets and quotes, and a few
// line commands (delete line, new line above/below, select line, indent). Extra carets have no selection: typing,
// Backspace, Delete, Enter, Tab, paste and the arrows act on all of them; any selection or click clears them.

Caret :: struct { x, y, want: int }

Multi_Kind :: enum { Insert, Backspace, Delete, Enter, Tab, Move }

Multi_Arg :: struct {
	kind: Multi_Kind,
	text: string,
	ctrl: bool,
	e:    ^SDL.Event,
}

pair_close :: proc(c: u8) -> u8 {
	switch c {
	case '(': return ')'
	case '[': return ']'
	case '{': return '}'
	case '"': return '"'
	case '\'': return '\''
	}
	return 0
}

// ---------------- auto-closing ----------------

// Typing one character: skips over an existing closer, wraps a selection, or inserts the pair.
insert_typed :: proc(d: ^Doc, text: string) {
	if len(text) != 1 { doc_insert(d, text); return }
	c := text[0]
	line := d.lines[d.cy][:]
	next: u8 = d.cx < len(line) ? line[d.cx] : 0
	prev: u8 = d.cx > 0 ? line[d.cx - 1] : 0
	if !has_sel(d) && next == c && (c == ')' || c == ']' || c == '}' || c == '"' || c == '\'') {
		d.cx += 1
		d.ax, d.ay = d.cx, d.cy
		d.want_col = visual_col(line, d.cx)
		return
	}
	closer := pair_close(c)
	if closer == 0 { doc_insert(d, text); return }
	if has_sel(d) {
		sy, sx, _, _ := sel_range(d)
		inner := strings.clone(sel_text(d), context.temp_allocator)
		doc_insert(d, fmt.tprintf("%c%s%c", c, inner, closer))
		d.ax, d.ay = sx + 1, sy
		d.cx -= 1
		return
	}
	is_quote := c == '"' || c == '\''
	next_ok := next == 0 || next == ' ' || next == ')' || next == ']' || next == '}' || next == ',' || next == ':' || next == ';' || next == '.'
	prev_ok := !is_quote || (!is_word_byte(prev) && prev != c)
	if next_ok && prev_ok {
		doc_insert(d, fmt.tprintf("%c%c", c, closer))
		d.cx -= 1
		d.ax = d.cx
		d.want_col = visual_col(d.lines[d.cy][:], d.cx)
		return
	}
	doc_insert(d, text)
}

// Backspace between an empty pair removes both characters. Returns true when it did.
backspace_pair :: proc(d: ^Doc) -> bool {
	line := &d.lines[d.cy]
	if has_sel(d) || d.cx <= 0 || d.cx >= len(line) { return false }
	if pair_close(line[d.cx - 1]) != line[d.cx] { return false }
	before_edit(d)
	remove_range(line, d.cx - 1, d.cx + 1)
	d.cx -= 1
	d.ax, d.ay = d.cx, d.cy
	d.want_col = visual_col(line[:], d.cx)
	return true
}

// Enter between ([{ and its closer opens an indented line and keeps the closer on its own line.
enter_between_pair :: proc(d: ^Doc) -> bool {
	line := d.lines[d.cy][:]
	if has_sel(d) || d.cx <= 0 || d.cx >= len(line) { return false }
	o := line[d.cx - 1]
	if (o != '(' && o != '[' && o != '{') || pair_close(o) != line[d.cx] { return false }
	ind := indent_of(line)
	doc_insert(d, fmt.tprintf("\n%s\n%s", strings.repeat(" ", ind + TAB_W, context.temp_allocator), strings.repeat(" ", ind, context.temp_allocator)))
	d.cy -= 1
	d.cx = ind + TAB_W
	d.ax, d.ay = d.cx, d.cy
	return true
}

// ---------------- several carets ----------------

multi_op :: proc(d: ^Doc, a: ^Multi_Arg) {
	switch a.kind {
	case .Insert:    insert_typed(d, a.text)
	case .Backspace: doc_backspace(d, a.ctrl)
	case .Delete:    doc_delete(d, a.ctrl)
	case .Enter:     doc_enter(d)
	case .Tab:       doc_tab(d, false)
	case .Move:      doc_key_base(d, a.e)
	}
}

// Runs `a` once per caret. Edits go from the bottom caret to the top one so earlier positions stay valid, and the
// carets already processed are shifted by what each edit did to the text.
multi_run :: proc(d: ^Doc, a: ^Multi_Arg) {
	edit := a.kind != .Move
	all := make([dynamic]Caret, context.temp_allocator)
	append(&all, Caret{d.cx, d.cy, d.want_col})
	for c in d.carets { append(&all, c) }
	order := make([]int, len(all), context.temp_allocator)
	for i in 0 ..< len(order) { order[i] = i }
	// descending by (y, x)
	for i in 1 ..< len(order) {
		k := i
		for k > 0 && (all[order[k]].y > all[order[k - 1]].y || (all[order[k]].y == all[order[k - 1]].y && all[order[k]].x > all[order[k - 1]].x)) {
			order[k], order[k - 1] = order[k - 1], order[k]
			k -= 1
		}
	}
	if edit { before_edit(d, true); d.batch = true }
	res := make([]Caret, len(all), context.temp_allocator)
	for idx, n in order {
		c := all[idx]
		d.cx, d.cy, d.ax, d.ay, d.want_col = c.x, c.y, c.x, c.y, c.want
		ox, oy := c.x, c.y
		lines_before := len(d.lines)
		multi_op(d, a)
		nx, ny := d.cx, d.cy
		res[idx] = {nx, ny, d.want_col}
		if edit {
			dl := len(d.lines) - lines_before
			for j in order[:n] {
				r := &res[j]
				if r.y > oy { r.y += dl } else if r.y == oy && r.x >= ox { r.y += ny - oy; r.x = r.x - ox + nx }
			}
		}
	}
	d.batch = false
	d.cx, d.cy, d.want_col = res[0].x, res[0].y, res[0].want
	d.ax, d.ay = d.cx, d.cy
	clear(&d.carets)
	for r in res[1:] {
		if r.y == d.cy && r.x == d.cx { continue }
		dup := false
		for e in d.carets { if e.x == r.x && e.y == r.y { dup = true } }
		if !dup { append(&d.carets, Caret{clamp(r.x, 0, len(d.lines[clamp(r.y, 0, len(d.lines) - 1)])), clamp(r.y, 0, len(d.lines) - 1), r.want}) }
	}
	d.reveal = true
}

add_caret :: proc(d: ^Doc, x, y: int) {
	if x == d.cx && y == d.cy { return }
	for c, i in d.carets { if c.x == x && c.y == y { ordered_remove(&d.carets, i); return } }
	append(&d.carets, Caret{x, y, visual_col(d.lines[y][:], x)})
}

add_caret_vertical :: proc(d: ^Doc, dir: int) {
	// from the outermost caret in that direction
	y, want := d.cy, d.want_col
	for c in d.carets { if (dir > 0 && c.y > y) || (dir < 0 && c.y < y) { y, want = c.y, c.want } }
	ny := y + dir
	if ny < 0 || ny >= len(d.lines) { return }
	add_caret(d, byte_at_col(d.lines[ny][:], want), ny)
	d.carets[len(d.carets) - 1].want = want
}

// Keys that act on every caret. Returns true when handled.
multi_key :: proc(d: ^Doc, e: ^SDL.Event) -> bool {
	mod := e.key.keysym.mod
	ctrl := .LCTRL in mod || .RCTRL in mod
	shift := .LSHIFT in mod || .RSHIFT in mod
	alt := .LALT in mod || .RALT in mod
	a := Multi_Arg{ctrl = ctrl, e = e}
	#partial switch e.key.keysym.sym {
	case .BACKSPACE: a.kind = .Backspace
	case .DELETE:    a.kind = .Delete
	case .RETURN, .KP_ENTER: a.kind = .Enter
	case .TAB:
		if shift || ctrl { clear(&d.carets); return false }
		a.kind = .Tab
	case .LEFT, .RIGHT, .UP, .DOWN, .HOME, .END:
		if shift || alt { clear(&d.carets); return false }
		a.kind = .Move
	case .V:
		if !ctrl { return false }
		t := SDL.GetClipboardText()
		if t == nil { return true }
		a.kind, a.text = .Insert, string(t)
	case .ESCAPE: clear(&d.carets); return true
	case: return false
	}
	multi_run(d, &a)
	return true
}

multi_insert_text :: proc(d: ^Doc, text: string) {
	a := Multi_Arg{kind = .Insert, text = text}
	multi_run(d, &a)
}

// ---------------- line commands ----------------

delete_lines :: proc(d: ^Doc) {
	sy, ey := line_range(d)
	before_edit(d, true)
	for _ in sy ..= ey {
		delete(d.lines[sy])
		ordered_remove(&d.lines, sy)
	}
	if len(d.lines) == 0 { append(&d.lines, make([dynamic]u8)) }
	d.cy = clamp(sy, 0, len(d.lines) - 1)
	d.cx = min(byte_at_col(d.lines[d.cy][:], d.want_col), len(d.lines[d.cy]))
	d.ax, d.ay = d.cx, d.cy
	d.reveal = true
}

new_line_below :: proc(d: ^Doc, above: bool) {
	before_edit(d, true)
	ind := indent_of(d.lines[d.cy][:])
	if !above && strings.has_suffix(strings.trim_right_space(string(d.lines[d.cy][:])), ":") { ind += TAB_W }
	nl := make([dynamic]u8)
	for _ in 0 ..< ind { append(&nl, ' ') }
	at := above ? d.cy : d.cy + 1
	inject_at(&d.lines, at, nl)
	d.cy, d.cx = at, ind
	d.ax, d.ay = d.cx, d.cy
	d.reveal = true
}

select_line :: proc(d: ^Doc) {
	sy, ey := line_range(d)
	d.ay, d.ax = sy, 0
	if ey + 1 < len(d.lines) { d.cy, d.cx = ey + 1, 0 } else { d.cy, d.cx = ey, len(d.lines[ey]) }
	d.reveal = true
}

indent_lines :: proc(d: ^Doc, out: bool) {
	sy, ey := line_range(d)
	before_edit(d, true)
	for y in sy ..= ey {
		line := &d.lines[y]
		if out {
			n := min(indent_of(line[:]), TAB_W)
			remove_range(line, 0, n)
			if y == d.cy { d.cx = max(0, d.cx - n) }
			if y == d.ay { d.ax = max(0, d.ax - n) }
		} else {
			inject_at(line, 0, ' ', ' ', ' ', ' ')
			if y == d.cy { d.cx += TAB_W }
			if y == d.ay { d.ax += TAB_W }
		}
	}
}

// Self-test (NUVIA_EDITOR_MULTITEST=1): exercises the multi-caret edits on a scratch document, prints PASS/FAIL.
multi_selftest :: proc() {
	d := new(Doc)
	check :: proc(d: ^Doc, what, want: string) {
		got := doc_text(d)
		fmt.printfln("%s %s: %q", got == want ? "PASS" : "FAIL", what, got)
		if got != want { fmt.printfln("     wanted %q", want) }
	}
	doc_set_text(d, "x\ny\nz")
	d.cx, d.cy, d.ax, d.ay = 1, 0, 1, 0
	add_caret(d, 1, 1)
	add_caret(d, 1, 2)
	multi_insert_text(d, "(")
	check(d, "auto-close on 3 carets", "x()\ny()\nz()")
	multi_insert_text(d, "1")
	check(d, "type inside", "x(1)\ny(1)\nz(1)")
	multi_insert_text(d, ")")
	check(d, "skip over closer", "x(1)\ny(1)\nz(1)")
	a := Multi_Arg{kind = .Backspace}
	multi_run(d, &a); multi_run(d, &a); multi_run(d, &a)
	check(d, "3 backspaces", "x\ny\nz")
	multi_insert_text(d, "[")
	a.kind = .Backspace
	multi_run(d, &a)
	check(d, "backspace removes an empty pair", "x\ny\nz")
	a.kind = .Enter
	multi_run(d, &a)
	check(d, "enter on 3 carets", "x\n\ny\n\nz\n")
	doc_set_text(d, "foo = [")
	d.cx, d.cy, d.ax, d.ay = 7, 0, 7, 0
	insert_typed(d, "]")
	d.cx, d.ax = 7, 7
	check(d, "pair after [ when typing ]", "foo = []")
	doc_enter(d)
	check(d, "enter between brackets", "foo = [\n    \n]")
	doc_set_text(d, "say hello")
	d.ax, d.ay, d.cx, d.cy = 4, 0, 9, 0
	insert_typed(d, "\"")
	check(d, "wrap selection in quotes", "say \"hello\"")
	doc_set_text(d, "it")
	d.cx, d.cy, d.ax, d.ay = 2, 0, 2, 0
	insert_typed(d, "'")
	check(d, "no pair after a word (apostrophe)", "it'")
}
