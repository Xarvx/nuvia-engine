package editor

import "core:slice"
import "core:strings"

// Several cursors in a script (Alt+click, Ctrl+Alt+Up and Down, Ctrl+Shift+D): what is typed, deleted or pasted, and the arrows, go
// to all of them. And the brackets and quotes that are closed by themselves.

// Does something with each cursor, as if it was the only one; `change()` takes the others along. It is undone at once.
each_cursor :: proc(d: ^Doc, what: proc(d: ^Doc, data: rawptr), data: rawptr = nil) {
	n := len(d.carets)
	if n == 0 { what(d, data); return }
	was := d.batch
	d.batch = true
	append(&d.carets, caret_of(d)) // the main one goes the last: it is where one is looking at
	for i in 0 ..= n {
		caret_set(d, d.carets[i])
		what(d, data)
		d.carets[i] = caret_of(d)
	}
	d.batch = was
	pop(&d.carets)
	for i := len(d.carets) - 1; i >= 0; i -= 1 { // two that have met are one
		at := d.carets[i].at
		again := at == cursor(d)
		for o in d.carets[:i] { again ||= o.at == at }
		if again { ordered_remove(&d.carets, i) }
	}
	d.reveal = true
}

// One more. It is the main one from now on, and the view goes with it.
@(private = "file")
caret_add :: proc(d: ^Doc, from, at: Spot) {
	append(&d.carets, caret_of(d))
	choose(d, from, at)
	for c, i in d.carets { if c.at == at { ordered_remove(&d.carets, i); break } }
}

// One more, or one less if it was there.
caret_toggle :: proc(d: ^Doc, at: Spot) {
	for c, i in d.carets { if c.at == at { ordered_remove(&d.carets, i); return } }
	if at != cursor(d) { caret_add(d, at, at) } else if len(d.carets) > 0 { c := pop(&d.carets); choose(d, c.from, c.at) }
}

// One more, over the first or under the last.
caret_vertical :: proc(d: ^Doc, dir: int) {
	last := caret_of(d)
	for c in d.carets { if (c.at.y - last.at.y) * dir > 0 { last = c } }
	y := last.at.y + dir
	if y < 0 || y >= len(d.lines) { return }
	at := Spot{y, byte_at_col(d.lines[y][:], last.want)}
	caret_add(d, at, at)
	d.want_col = last.want
}

// One more in the next place that says the same as what is chosen; the first time, the word where the cursor is is chosen.
caret_next_same :: proc(d: ^Doc) {
	if !has_sel(d) { choose(d, word_at(d, cursor(d))); return }
	a, b := chosen(d)
	if a.y != b.y { return }
	word := string(d.lines[a.y][a.x:b.x])
	from := b
	for k in 0 ..= len(d.lines) {
		y := (b.y + k) % len(d.lines)
		line := string(d.lines[y][:])
		look: for x := k == 0 ? from.x : 0; true; {
			i := strings.index(line[x:], word)
			if i < 0 { break }
			at := Spot{y, x + i + len(word)}
			x = at.x
			if at == b { return } // all of them have one
			for c in d.carets { if c.at == at || c.from == at { continue look } }
			caret_add(d, {y, at.x - len(word)}, at)
			return
		}
	}
}

// ---------------- copying ----------------

@(private = "file")
whole_line: string // the last thing that was copied, if it was a line with nothing chosen: it is pasted over the one of the cursor

// What is chosen, or the line of the cursor. With several cursors, what each one has, in lines of their own.
doc_copy :: proc(d: ^Doc, cut: bool) {
	delete(whole_line)
	whole_line = ""
	if len(d.carets) == 0 && !has_sel(d) {
		whole_line = strings.concatenate({string(d.lines[d.cy][:]), "\n"})
		clipboard_put(whole_line)
		if cut { delete_lines(d) }
		return
	}
	all := make([dynamic]Caret, context.temp_allocator)
	append(&all, ..d.carets[:])
	append(&all, caret_of(d))
	slice.sort_by(all[:], proc(a, b: Caret) -> bool { return spot_less(a.at, b.at) })
	texts := make([dynamic]string, context.temp_allocator)
	for c in all { append(&texts, spot_less(c.at, c.from) ? text_between(d, c.at, c.from) : text_between(d, c.from, c.at)) }
	text := strings.join(texts[:], "\n", context.temp_allocator)
	if strings.trim(text, "\n") == "" { return }
	clipboard_put(text)
	if !cut { return }
	edit_start(d)
	each_cursor(d, proc(d: ^Doc, _: rawptr) { a, b := chosen(d); cursor_to(d, change(d, a, b, "")) })
}

// When there are as many lines as cursors, each one has its own.
doc_paste :: proc(d: ^Doc) {
	Paste :: struct { text: string, lines: []string }
	p := Paste{text = clipboard()}
	if p.text == "" { return }
	edit_start(d)
	if p.text == whole_line && len(d.carets) == 0 && !has_sel(d) {
		at := cursor(d)
		change(d, {at.y, 0}, {at.y, 0}, p.text)
		cursor_to(d, {at.y + 1, at.x})
		return
	}
	if len(d.carets) > 0 {
		lines := strings.split_lines(p.text, context.temp_allocator)
		if len(lines) == len(d.carets) + 1 { p.lines = lines }
	}
	each_cursor(d, proc(d: ^Doc, data: rawptr) {
		p := (^Paste)(data)
		text := p.text
		if p.lines != nil {
			k := 0
			for c in d.carets { if spot_less(c.at, cursor(d)) { k += 1 } }
			text = p.lines[k]
		}
		doc_insert(d, text)
	}, &p)
}

// ---------------- pairs ----------------

@(private = "file")
closer_of :: proc(c: u8) -> u8 {
	switch c {
	case '(': return ')'
	case '[': return ']'
	case '{': return '}'
	case '"', '\'': return c
	}
	return 0
}

// What the keyboard writes. A bracket or a quote comes with its other half, goes around what is chosen, and is not written twice.
insert_typed :: proc(d: ^Doc, text: string) {
	if len(text) != 1 || prefs.pairs == 0 { doc_insert(d, text, true); return }
	c := text[0]
	line := d.lines[d.cy][:]
	next, prev: u8
	if d.cx < len(line) { next = line[d.cx] }
	if d.cx > 0 { prev = line[d.cx - 1] }
	quote, closer := c == '"' || c == '\'', closer_of(c)
	if has_sel(d) && closer != 0 {
		a, b := chosen(d)
		inside := sel_text(d)
		edit_start(d)
		end := change(d, a, b, strings.concatenate({text, inside, string([]u8{closer})}, context.temp_allocator))
		choose(d, {a.y, a.x + 1}, {end.y, end.x - 1})
		return
	}
	if !has_sel(d) && next == c && (quote || c == ')' || c == ']' || c == '}') { cursor_to(d, {d.cy, d.cx + 1}); return }
	in_text := false
	at := 0
	for p in next_piece(string(line), &at) { if p.from < d.cx && (p.kind == .Comment || (p.kind == .Text && d.cx < p.to)) { in_text = true } }
	room := next == 0 || strings.index_byte(" )]},:;.", next) >= 0
	if closer == 0 || in_text || !room || (quote && (is_word_byte(prev) || prev == c)) { doc_insert(d, text, true); return }
	doc_insert(d, string([]u8{c, closer}), true)
	cursor_to(d, {d.cy, d.cx - 1})
}

// Between the two halves of a pair, both go.
backspace_pair :: proc(d: ^Doc) -> bool {
	line := d.lines[d.cy][:]
	if prefs.pairs == 0 || has_sel(d) || d.cx == 0 || d.cx >= len(line) || closer_of(line[d.cx - 1]) != line[d.cx] { return false }
	edit_start(d, true)
	cursor_to(d, change(d, {d.cy, d.cx - 1}, {d.cy, d.cx + 1}, ""))
	return true
}

// Between ( and ), another line, deeper, and the closing one has its own.
enter_between_pair :: proc(d: ^Doc) -> bool {
	line := d.lines[d.cy][:]
	if has_sel(d) || d.cx == 0 || d.cx >= len(line) { return false }
	c := line[d.cx - 1]
	if (c != '(' && c != '[' && c != '{') || closer_of(c) != line[d.cx] { return false }
	lead := string(line[:indent_of(line)])
	edit_start(d)
	at := cursor(d)
	change(d, at, at, strings.concatenate({"\n", lead, indent_unit(d), "\n", lead}, context.temp_allocator))
	cursor_to(d, line_end(d, at.y + 1))
	return true
}
