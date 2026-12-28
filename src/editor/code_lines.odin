package editor

import "core:strings"

// What is done to whole lines of a script (comment, duplicate, move...), and the brackets that go together.

// The lines that are chosen, or the one of the cursor. The last one does not count when only its beginning is.
@(private = "file")
lines_chosen :: proc(d: ^Doc) -> (first, last: int) {
	a, b := chosen(d)
	return a.y, b.y > a.y && b.x == 0 ? b.y - 1 : b.y
}

@(private = "file")
is_blank :: proc(line: []u8) -> bool { return indent_of(line) == len(line) }

toggle_comment :: proc(d: ^Doc) {
	first, last := lines_chosen(d)
	all, least := true, max(int)
	for y in first ..= last {
		line := d.lines[y][:]
		if is_blank(line) { continue }
		at := indent_of(line)
		least = min(least, at)
		all &&= line[at] == '#'
	}
	if least == max(int) { return }
	edit_start(d)
	for y in first ..= last {
		line := d.lines[y][:]
		if is_blank(line) { continue }
		if !all { insert_before(d, {y, least}, "# "); continue }
		at := indent_of(line)
		change(d, {y, at}, {y, at + (strings.has_prefix(string(line[at:]), "# ") ? 2 : 1)}, "")
	}
	d.reveal = true
}

indent_lines :: proc(d: ^Doc, back: bool) {
	first, last := lines_chosen(d)
	edit_start(d)
	for y in first ..= last {
		line := d.lines[y][:]
		if back {
			lead := string(line[:indent_of(line)])
			change(d, {y, len(lead_less(lead))}, {y, len(lead)}, "")
		} else if !is_blank(line) || first == last { insert_before(d, {y, 0}, indent_unit(d)) }
	}
	d.reveal = true
}

// `change()` leaves the cursors that are there where they are: these ones go after what is put, but for the beginning of a choice.
@(private = "file")
insert_before :: proc(d: ^Doc, at: Spot, text: string) {
	a, _ := chosen(d)
	at_cursor, at_other := cursor(d) == at, Spot{d.ay, d.ax} == at
	end := change(d, at, at, text)
	if has_sel(d) && at == a && at.x == 0 { return }
	if at_cursor { d.cx = end.x }
	if at_other { d.ax = end.x }
}

duplicate_lines :: proc(d: ^Doc, below := true) {
	first, last := lines_chosen(d)
	text := text_between(d, {first, 0}, line_end(d, last))
	a, b := Spot{d.ay, d.ax}, cursor(d)
	edit_start(d)
	change(d, line_end(d, last), line_end(d, last), strings.concatenate({"\n", text}, context.temp_allocator))
	n := below ? last - first + 1 : 0 // the cursor goes with the one that is new
	choose(d, {a.y + n, a.x}, {b.y + n, b.x})
}

// Up or down, with where the game stops in them.
move_lines :: proc(d: ^Doc, dir: int) {
	first, last := lines_chosen(d)
	if (dir < 0 && first == 0) || (dir > 0 && last + 1 >= len(d.lines)) { return }
	a, b := Spot{d.ay + dir, d.ax}, Spot{d.cy + dir, d.cx}
	other := dir < 0 ? first - 1 : last + 1 // the one that goes to the other side
	stops := dbg_has(d.path, other)
	text := strings.clone(string(d.lines[other][:]), context.temp_allocator)
	edit_start(d)
	if dir < 0 {
		change(d, {other, 0}, {first, 0}, "")
		change(d, line_end(d, last - 1), line_end(d, last - 1), strings.concatenate({"\n", text}, context.temp_allocator))
	} else {
		change(d, line_end(d, last), line_end(d, other), "")
		change(d, {first, 0}, {first, 0}, strings.concatenate({text, "\n"}, context.temp_allocator))
	}
	if stops { dbg_set(d.path, dir < 0 ? last : first, true) }
	choose(d, a, {clamp(b.y, 0, len(d.lines) - 1), b.x})
}

delete_lines :: proc(d: ^Doc) {
	first, last := lines_chosen(d)
	a, b := Spot{first, 0}, Spot{last + 1, 0}
	if last + 1 >= len(d.lines) { // there is none after them
		b = line_end(d, last)
		if first > 0 { a = line_end(d, first - 1) }
	}
	edit_start(d)
	change(d, a, b, "")
	y := min(first, len(d.lines) - 1)
	cursor_to(d, {y, byte_at_col(d.lines[y][:], d.want_col)}, keep_col = true)
}

// An empty one under this one, or over it, wherever the cursor is.
new_line :: proc(d: ^Doc, above: bool) {
	line := d.lines[d.cy][:]
	lead := string(line[:indent_of(line)])
	edit_start(d)
	if above {
		change(d, {d.cy, 0}, {d.cy, 0}, strings.concatenate({lead, "\n"}, context.temp_allocator))
		y := d.cy > 0 && indent_of(d.lines[d.cy - 1][:]) == len(d.lines[d.cy - 1]) && d.cx > 0 ? d.cy - 1 : d.cy
		cursor_to(d, line_end(d, y))
		return
	}
	cursor_to(d, line_end(d, d.cy))
	doc_enter(d)
}

select_lines :: proc(d: ^Doc) {
	first, last := lines_chosen(d)
	choose(d, {first, 0}, last + 1 < len(d.lines) ? Spot{last + 1, 0} : line_end(d, last))
}

// ---------------- brackets that go together ----------------

// The one beside the cursor, and its pair. The ones that are in a text or in a comment do not count.
bracket_pair :: proc(d: ^Doc) -> (a, b: Spot, ok: bool) {
	signs :: proc(d: ^Doc, y: int) -> []Piece { return pieces_of(string(d.lines[y][:])) }
	side :: proc(c: u8) -> int { return c == '(' || c == '[' || c == '{' ? 1 : c == ')' || c == ']' || c == '}' ? -1 : 0 }
	line := d.lines[d.cy][:]
	at := -1
	here := signs(d, d.cy)
	for p, i in here { if p.kind == .Sign && side(line[p.from]) != 0 && (p.from == d.cx || p.from == d.cx - 1) { at = i; if p.from == d.cx { break } } }
	if at < 0 { return }
	a = {d.cy, here[at].from}
	dir := side(line[here[at].from])
	depth, y, i := 0, d.cy, at
	for seen := 0; seen < 2000; seen += 1 { // lines
		text := d.lines[y][:]
		for i >= 0 && i < len(here) {
			if p := here[i]; p.kind == .Sign {
				depth += side(text[p.from])
				if depth == 0 { return a, {y, p.from}, true }
			}
			i += dir
		}
		y += dir
		if y < 0 || y >= len(d.lines) { return }
		here = signs(d, y)
		i = dir > 0 ? 0 : len(here) - 1
	}
	return
}
