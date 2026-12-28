package editor

import "core:slice"
import "core:strings"
import "../engine"
import "../uni"

// The text of an open script, and its cursors. Whatever changes it goes through `change()`: it writes down how to take that back,
// and what is tied to a place goes along (the other cursors, what was found wrong, and where the game has to stop).

TAB_W :: 4

Spot :: struct { y, x: int } // a line, and a byte of it

Caret :: struct { at, from: Spot, want: int } // where it is, the other end of what it chooses, and the column it goes back to

Cursors :: struct { main: Caret, more: []Caret }

Change :: struct { at: Spot, old, new: string }

Edit :: struct { changes: [dynamic]Change, before, after: Cursors } // what is undone at once

Doc :: struct {
	path:     string,
	stamp:    i64,                  // when its file was written (disk.odin)
	lines:    [dynamic][dynamic]u8, // there is always one
	crlf:     bool,                 // in its file the lines end as in Windows
	tabs:     bool,                 // its blocks are made with tabs
	cx, cy:   int,                  // the cursor: a byte of a line
	ax, ay:   int,                  // the other end of what is chosen
	want_col: int,                  // the column it goes back to when it goes up and down
	carets:   [dynamic]Caret,       // more cursors (Alt+click)

	edits:    [dynamic]Edit, // what has been done to it, and what was undone
	done:     int,           // how many of them are done now
	saved:    int,           // how many were when it was saved; -1 = there is no way back to that
	size:     int,           // of all of them, in bytes
	fresh:    bool,          // what comes now is another one, which began with `from`
	batch:    bool,          // and it all goes together
	from:     Cursors,
	version:  u64,           // it is another one with each change
	edit_ms:  u64,           // when the last one was, and in which line
	edit_y:   int,

	diags:    [dynamic]Diag, // what is wrong (diagnostics.odin)
	checked:  bool,
	decls:    [dynamic]Decl, // what it declares (code_names.odin), and the version they are of
	decls_of: u64,

	top, left:   int,  // the first line and the first column that are seen
	reveal:      bool, // the cursor has to be seen
	moved_ms:    u64,  // when the cursor moved
	drag:        Code_Drag, // what the mouse is choosing with the button down (code_editor.odin),
	drag_a:      Spot,      // what was chosen when it went down,
	drag_b:      Spot,
	drag_ms:     u64,       // and when it went beyond what is seen
	bar_at:      int,       // the place that the scroll bar was taken by
	hover_px:    [2]i32, // where the mouse rests, and since when
	hover_since: u64,
	hint_on:     bool, // the arguments of the call that is being written are shown
}

@(private = "file") EDITS_MAX :: 2000
@(private = "file") SIZE_MAX  :: 32 << 20
@(private = "file") TYPING_MS :: 600 // what is typed without stopping for longer than this is undone together

doc_new :: proc(path, text: string) -> ^Doc {
	d := new(Doc)
	d.path = strings.clone(path)
	d.crlf = strings.contains(text, "\r\n")
	d.fresh = true
	rest := plain(text)
	for line in strings.split_iterator(&rest, "\n") {
		l: [dynamic]u8
		append(&l, line)
		append(&d.lines, l)
		if !d.tabs { d.tabs = strings.has_prefix(line, "\t") }
	}
	if len(d.lines) == 0 || strings.has_suffix(text, "\n") { append(&d.lines, [dynamic]u8{}) }
	d.version = 1
	return d
}

doc_free :: proc(d: ^Doc) {
	for l in d.lines { delete(l) }
	for e in d.edits { edit_free(e) }
	cursors_free(d.from)
	diag_free(&d.diags)
	delete(d.lines); delete(d.edits); delete(d.diags); delete(d.decls); delete(d.carets)
	delete(d.path)
	free(d)
}

doc_open :: proc(path: string) -> ^Doc {
	data, ok := engine.read_file(project_path(path), context.temp_allocator)
	if !ok { set_status("cannot read %s", path); return nil }
	d := doc_new(path, string(data))
	d.stamp = engine.file_mtime(project_path(path))
	return d
}

doc_text :: proc(d: ^Doc, allocator := context.temp_allocator) -> string {
	return text_between(d, {}, {len(d.lines) - 1, len(d.lines[len(d.lines) - 1])}, allocator)
}

doc_save :: proc(d: ^Doc) -> bool {
	text := doc_text(d)
	if !strings.has_suffix(text, "\n") { text = strings.concatenate({text, "\n"}, context.temp_allocator) }
	if d.crlf { text, _ = strings.replace_all(text, "\n", "\r\n", context.temp_allocator) }
	if !engine.write_file_whole(project_path(d.path), transmute([]byte)text) { set_status("ERROR: could not save %s", d.path); return false }
	doc_is_saved(d)
	dbg_save_breaks() // the game that is running reads the script again now
	set_status("Saved %s", d.path)
	return true
}

// What it says is what its file says.
doc_is_saved :: proc(d: ^Doc) {
	d.saved, d.fresh = d.done, true
	d.stamp = engine.file_mtime(project_path(d.path))
}

doc_dirty :: proc(d: ^Doc) -> bool { return d.done != d.saved }

// Is it the same text? The lines may end in another way, and there may be empty ones after the last.
doc_says :: proc(d: ^Doc, text: string) -> bool { return same_text(text, doc_text(d)) }
same_text :: proc(a, b: string) -> bool { return strings.trim_right(plain(a), "\n") == strings.trim_right(plain(b), "\n") }

// Its file says that now. What is the same stays as it was, cursors included, and it can be undone.
doc_set_again :: proc(d: ^Doc, text: string) {
	if doc_says(d, text) { doc_is_saved(d); return }
	p := engine.text_patch_between(doc_text(d), plain(text))
	defer engine.text_patch_destroy(p)
	last := len(d.lines) - 1
	a, b := Spot{p.prefix, 0}, Spot{len(d.lines) - p.suffix, 0}
	put := p.lines > 0 ? strings.concatenate({p.middle, "\n"}, context.temp_allocator) : ""
	if p.suffix == 0 { // up to the end: there is no line after it
		b, put = {last, len(d.lines[last])}, p.middle
		if p.lines == 0 || p.prefix > last {
			a = {p.prefix - 1, len(d.lines[p.prefix - 1])}
			if p.lines > 0 { put = strings.concatenate({"\n", p.middle}, context.temp_allocator) }
		}
	}
	edit_start(d)
	top := d.top
	change(d, a, b, put)
	d.top, d.reveal = top, false
	doc_is_saved(d)
}

// Without the \r that Windows puts at the end of each line, nor the mark that some programs put at the beginning of a file.
@(private = "file")
plain :: proc(text: string) -> string { t, _ := strings.remove_all(text, "\r", context.temp_allocator); return strings.trim_prefix(t, "\uFEFF") }

text_between :: proc(d: ^Doc, a, b: Spot, allocator := context.temp_allocator) -> string {
	if a.y == b.y { return strings.clone(string(d.lines[a.y][a.x:b.x]), allocator) }
	sb := strings.builder_make(allocator)
	strings.write_bytes(&sb, d.lines[a.y][a.x:])
	for y in a.y + 1 ..= b.y {
		strings.write_byte(&sb, '\n')
		strings.write_bytes(&sb, y == b.y ? d.lines[y][:b.x] : d.lines[y][:])
	}
	return strings.to_string(sb)
}

// ---------------- changing it ----------------

// What comes now is undone apart from what there was; what is typed without stopping goes with the last thing.
edit_start :: proc(d: ^Doc, typing := false) {
	if d.batch || (typing && !d.fresh && d.edit_y == d.cy && sdl_ticks() - d.edit_ms < TYPING_MS) { return }
	d.fresh = true
	cursors_free(d.from)
	d.from = cursors_now(d)
}

// What there is from `a` to `b` is `text` now. It gives where that ends. A cursor in `a` stays there.
change :: proc(d: ^Doc, a, b: Spot, text: string) -> Spot {
	if a == b && text == "" { return a }
	if d.fresh || d.done == 0 {
		for len(d.edits) > d.done { e := pop(&d.edits); d.size -= edit_size(e); edit_free(e) } // what was undone cannot come back
		if d.saved > d.done { d.saved = -1 }
		append(&d.edits, Edit{before = d.from})
		d.done += 1
		d.from, d.fresh = {}, false
	}
	c := Change{a, text_between(d, a, b, context.allocator), strings.clone(text)}
	append(&d.edits[d.done - 1].changes, c)
	d.size += change_size(c)
	for len(d.edits) > 1 && (len(d.edits) > EDITS_MAX || d.size > SIZE_MAX) {
		d.size -= edit_size(d.edits[0])
		edit_free(d.edits[0])
		ordered_remove(&d.edits, 0)
		d.done -= 1
		d.saved = max(d.saved - 1, -1)
	}
	return put(d, a, b, text)
}

doc_undo :: proc(d: ^Doc) {
	if d.done == 0 { return }
	d.done -= 1
	e := &d.edits[d.done]
	cursors_free(e.after)
	e.after = cursors_now(d)
	#reverse for c in e.changes { put(d, c.at, end_of(c.at, c.new), c.old) }
	cursors_put(d, e.before)
}

doc_redo :: proc(d: ^Doc) {
	if d.done == len(d.edits) { return }
	e := &d.edits[d.done]
	d.done += 1
	for c in e.changes { put(d, c.at, end_of(c.at, c.old), c.new) }
	cursors_put(d, e.after)
}

@(private = "file")
put :: proc(d: ^Doc, a, b: Spot, text: string) -> (end: Spot) {
	m := Moved{a = a, b = b, kept = text != "", a_head = a.x <= indent_of(d.lines[a.y][:]), b_head = b.x <= indent_of(d.lines[b.y][:])}
	tail := slice.clone(d.lines[b.y][b.x:], context.temp_allocator)
	had, has := b.y - a.y, strings.count(text, "\n") // lines after the first
	for y in a.y + has + 1 ..= b.y { delete(d.lines[y]) }
	if had > has { remove_range(&d.lines, a.y + has + 1, b.y + 1) }
	if has > had {
		at, more := b.y + 1, has - had
		resize(&d.lines, len(d.lines) + more)
		copy(d.lines[at + more:], d.lines[at:len(d.lines) - more])
		slice.zero(d.lines[at:at + more])
	}
	resize(&d.lines[a.y], a.x)
	y, rest := a.y, text
	for {
		i := strings.index_byte(rest, '\n')
		append(&d.lines[y], i < 0 ? rest : rest[:i])
		if i < 0 { break }
		rest = rest[i + 1:]
		y += 1
		clear(&d.lines[y])
	}
	end = {y, len(d.lines[y])}
	append(&d.lines[y], ..tail)

	m.end = end
	d.cy, d.cx = expand_values(spot_moved(m, {d.cy, d.cx}))
	d.ay, d.ax = expand_values(spot_moved(m, {d.ay, d.ax}))
	for &c in d.carets { c.at, c.from = spot_moved(m, c.at), spot_moved(m, c.from) }
	if had > 0 || has > 0 {
		for i := len(d.diags) - 1; i >= 0; i -= 1 {
			now := line_moved(m, d.diags[i].line)
			if now >= 0 { d.diags[i].line = now } else { diag_drop(&d.diags, i) }
		}
		dbg_lines_moved(d.path, m)
	}
	d.version += 1
	d.checked, d.edit_ms, d.edit_y = false, sdl_ticks(), end.y
	return
}

// What there was from `a` to `b` ends in `end` now. head = nothing but spaces before it in its line; kept = there is something now.
Moved :: struct { a, b, end: Spot, a_head, b_head, kept: bool }

@(private = "file")
spot_moved :: proc(m: Moved, p: Spot) -> Spot {
	switch {
	case p.y < m.a.y || (p.y == m.a.y && p.x <= m.a.x): return p
	case p.y < m.b.y || (p.y == m.b.y && p.x < m.b.x):  return m.a // it was in what is gone
	case p.y == m.b.y:                                  return {m.end.y, m.end.x + p.x - m.b.x}
	}
	return {p.y + m.end.y - m.b.y, p.x}
}

// Where what a line said is now; -1 = it is gone.
line_moved :: proc(m: Moved, y: int) -> int {
	switch {
	case y < m.a.y || (y == m.a.y && !m.a_head): return y
	case y > m.b.y:                              return y + m.end.y - m.b.y
	case y == m.b.y && m.b_head:                 return m.end.y
	case y == m.a.y && (m.kept || m.b.y == y):   return y
	}
	return -1
}

@(private = "file")
end_of :: proc(at: Spot, text: string) -> Spot {
	n := strings.count(text, "\n")
	return n == 0 ? {at.y, at.x + len(text)} : {at.y + n, len(text) - strings.last_index_byte(text, '\n') - 1}
}

@(private = "file")
change_size :: proc(c: Change) -> int { return len(c.old) + len(c.new) + size_of(Change) }

@(private = "file")
edit_size :: proc(e: Edit) -> (size: int) { for c in e.changes { size += change_size(c) }; return }

@(private = "file")
edit_free :: proc(e: Edit) {
	for c in e.changes { delete(c.old); delete(c.new) }
	delete(e.changes)
	cursors_free(e.before)
	cursors_free(e.after)
}

@(private = "file")
cursors_now :: proc(d: ^Doc) -> Cursors { return {caret_of(d), slice.clone(d.carets[:])} }

@(private = "file")
cursors_free :: proc(c: Cursors) { delete(c.more) }

@(private = "file")
cursors_put :: proc(d: ^Doc, c: Cursors) {
	clear(&d.carets)
	append(&d.carets, ..c.more)
	choose(d, c.main.from, c.main.at)
	d.fresh = true
}

// ---------------- the cursor and what is chosen ----------------

cursor_to :: proc(d: ^Doc, at: Spot, extend := false, keep_col := false) {
	d.cy = clamp(at.y, 0, len(d.lines) - 1)
	d.cx = clamp(at.x, 0, len(d.lines[d.cy]))
	if !extend { d.ax, d.ay = d.cx, d.cy }
	if !keep_col { d.want_col = visual_col(d.lines[d.cy][:], d.cx) }
	d.reveal, d.moved_ms = true, sdl_ticks()
}

choose :: proc(d: ^Doc, from, to: Spot) { cursor_to(d, from); cursor_to(d, to, true) }

cursor :: proc(d: ^Doc) -> Spot { return {d.cy, d.cx} }

caret_of :: proc(d: ^Doc) -> Caret { return {{d.cy, d.cx}, {d.ay, d.ax}, d.want_col} }

caret_set :: proc(d: ^Doc, c: Caret) { d.cy, d.cx, d.ay, d.ax, d.want_col = c.at.y, c.at.x, c.from.y, c.from.x, c.want }

spot_less :: proc(a, b: Spot) -> bool { return a.y < b.y || (a.y == b.y && a.x < b.x) }

has_sel :: proc(d: ^Doc) -> bool { return d.cx != d.ax || d.cy != d.ay }

// Both ends, the first one first. They are the same one when nothing is chosen.
chosen :: proc(d: ^Doc) -> (a, b: Spot) {
	a, b = {d.ay, d.ax}, {d.cy, d.cx}
	if spot_less(b, a) { a, b = b, a }
	return
}

sel_text :: proc(d: ^Doc) -> string { a, b := chosen(d); return text_between(d, a, b) }

in_chosen :: proc(d: ^Doc, at: Spot) -> bool { a, b := chosen(d); return a != b && !spot_less(at, a) && !spot_less(b, at) }

// The word that is there; or a letter, when it is not of a word.
word_at :: proc(d: ^Doc, at: Spot) -> (a, b: Spot) {
	line := string(d.lines[at.y][:])
	from, to := name_start(line[:at.x]), at.x + name_end(line[at.x:])
	if from == to { to = next_byte(d.lines[at.y][:], at.x) }
	return {at.y, from}, {at.y, to}
}

line_end :: proc(d: ^Doc, y: int) -> Spot { return {y, len(d.lines[y])} }

doc_end :: proc(d: ^Doc) -> Spot { return line_end(d, len(d.lines) - 1) }

// The place before, or after: of a letter, or of a word. From the end of a line to the beginning of the next.
spot_before :: proc(d: ^Doc, at: Spot, word := false) -> Spot {
	if at.x == 0 { return at.y == 0 ? at : line_end(d, at.y - 1) }
	line := d.lines[at.y][:]
	return {at.y, word ? word_left(line, at.x) : prev_byte(line, at.x)}
}

spot_after :: proc(d: ^Doc, at: Spot, word := false) -> Spot {
	line := d.lines[at.y][:]
	if at.x >= len(line) { return at.y + 1 < len(d.lines) ? {at.y + 1, 0} : at }
	return {at.y, word ? word_right(line, at.x) : next_byte(line, at.x)}
}

// ---------------- writing ----------------

// In the place of what is chosen.
doc_insert :: proc(d: ^Doc, text: string, typing := false) {
	s := plain(text)
	if s == "" { return }
	edit_start(d, typing)
	a, b := chosen(d)
	cursor_to(d, change(d, a, b, s))
}

doc_backspace :: proc(d: ^Doc, word: bool) {
	if !word && backspace_pair(d) { return }
	a, b := chosen(d)
	alone := a == b
	if alone {
		a = spot_before(d, b, word)
		line := d.lines[b.y][:]
		if !word && b.x > 0 && b.x <= indent_of(line) { a.x = byte_at_col(line, (visual_col(line, b.x) - 1) / TAB_W * TAB_W) } // a whole step of the block
	}
	edit_start(d, alone && !word)
	cursor_to(d, change(d, a, b, ""))
}

doc_delete :: proc(d: ^Doc, word: bool) {
	a, b := chosen(d)
	alone := a == b
	if alone { b = spot_after(d, a, word) }
	edit_start(d, alone && !word)
	cursor_to(d, change(d, a, b, ""))
}

// One step of a block, as this script writes them.
indent_unit :: proc(d: ^Doc) -> string { return d.tabs ? "\t" : "    " }

// Another line, as deep as this one; deeper after what opens a block, and less after what ends one.
doc_enter :: proc(d: ^Doc) {
	if enter_between_pair(d) { return }
	a, b := chosen(d)
	line := d.lines[a.y][:]
	lead := string(line[:min(indent_of(line), a.x)])
	before := strings.trim_left_space(code_of(string(line[:a.x])))
	first := before[:name_end(before)]
	switch {
	case before == "" && a == b && a.x == len(line) && a.x > 0: a.x = 0 // a line of nothing but spaces is left without them
	case strings.has_suffix(before, ":") || strings.has_suffix(before, "(") || strings.has_suffix(before, "[") || strings.has_suffix(before, "{"):
		lead = strings.concatenate({lead, indent_unit(d)}, context.temp_allocator)
	case first == "return" || first == "break" || first == "continue" || first == "pass": lead = lead_less(lead)
	}
	edit_start(d, a == b)
	cursor_to(d, change(d, a, b, strings.concatenate({"\n", lead}, context.temp_allocator)))
}

// The same spaces with a step less.
lead_less :: proc(lead: string) -> string {
	if strings.has_suffix(lead, "\t") { return lead[:len(lead) - 1] }
	n := 0
	for n < TAB_W && n < len(lead) && lead[len(lead) - 1 - n] == ' ' { n += 1 }
	return lead[:len(lead) - n]
}

doc_tab :: proc(d: ^Doc, back: bool) {
	a, b := chosen(d)
	if back || a.y != b.y { indent_lines(d, back); return }
	col := visual_col(d.lines[a.y][:], a.x)
	doc_insert(d, d.tabs ? "\t" : strings.repeat(" ", TAB_W - col % TAB_W, context.temp_allocator), true)
}

// ---------------- letters, words and columns ----------------

is_word_byte :: proc(c: u8) -> bool { return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_' || c >= 0x80 }

// The bytes of the name that a text begins with, and where the one it ends with begins.
name_end :: proc(s: string) -> int { n := 0; for n < len(s) && is_word_byte(s[n]) { n += 1 }; return n }
name_start :: proc(s: string) -> int { n := len(s); for n > 0 && is_word_byte(s[n - 1]) { n -= 1 }; return n }

word_left :: proc(line: []u8, x: int) -> int {
	i := x
	for i > 0 && !is_word_byte(line[i - 1]) { i -= 1 }
	return name_start(string(line[:i]))
}

word_right :: proc(line: []u8, x: int) -> int {
	i := x
	for i < len(line) && !is_word_byte(line[i]) { i += 1 }
	return i + name_end(string(line[i:]))
}

indent_of :: proc(line: []u8) -> int {
	n := 0
	for n < len(line) && (line[n] == ' ' || line[n] == '\t') { n += 1 }
	return n
}

// The cells that a letter takes in that column.
cells_at :: proc(r: rune, col: int) -> int { return r == '\t' ? TAB_W - col % TAB_W : uni.cells(r) }

visual_col :: proc(line: []u8, x: int) -> (col: int) {
	for r in string(line[:min(x, len(line))]) { col += cells_at(r, col) }
	return
}

columns :: proc(s: string) -> (n: int) { for r in s { n += cells_at(r, n) }; return }

byte_at_col :: proc(line: []u8, col: int) -> int {
	at := 0
	for r, i in string(line) {
		if at >= col && uni.cells(r) > 0 { return i }
		at += cells_at(r, at)
		if at > col { return i }
	}
	return len(line)
}

// The next letter, or the one before, with the marks that go over it.
next_byte :: proc(line: []u8, x: int) -> int {
	for r, i in string(line[x:]) { if i > 0 && uni.cells(r) > 0 { return x + i } }
	return len(line)
}

prev_byte :: proc(line: []u8, x: int) -> int {
	last := 0
	for r, i in string(line[:x]) { if uni.cells(r) > 0 { last = i } }
	return last
}
