package editor

import "core:fmt"
import "core:slice"
import "core:strings"
import SDL "vendor:sdl2"
import "../engine"

// Script editor extras: open-document tabs, find / replace, comment toggle, line duplicate / move,
// bracket matching and autocomplete. The core (text model, cursor, highlighting) is in code_editor.odin.

DOC_TAB_H :: 30

// ---------------- open documents ----------------

save_all_docs :: proc() {
	for d in ed.docs { if d.dirty { doc_save(d) } }
}

find_doc :: proc(path: string) -> ^Doc {
	for d in ed.docs { if d.path == path { return d } }
	return nil
}

close_doc :: proc(i: int) {
	if i < 0 || i >= len(ed.docs) { return }
	d := ed.docs[i]
	if d.dirty { doc_save(d) }
	ordered_remove(&ed.docs, i)
	if ed.doc == d { ed.doc = len(ed.docs) > 0 ? ed.docs[min(i, len(ed.docs) - 1)] : nil }
	ed.ac.open = false
	ed.find.open = false
}

doc_index :: proc(d: ^Doc) -> int {
	for x, i in ed.docs { if x == d { return i } }
	return -1
}

switch_doc :: proc(d: ^Doc) {
	if ed.doc != d { ed.ac.open = false }
	ed.doc = d
	ed.tab = .Script
	ed.code_focus = true
}

Tab_Cell :: struct { r: SDL.Rect, close: SDL.Rect, doc: ^Doc }

doc_tab_cells :: proc() -> []Tab_Cell {
	cells := make([dynamic]Tab_Cell, context.temp_allocator)
	x := ed.viewport.x + 4
	for d in ed.docs {
		label := d.path
		w := text_width(&ed.ui, &ed.ui.fonts[.Sans], label) + 62
		r := SDL.Rect{x, ed.viewport.y + 3, w, DOC_TAB_H - 3}
		append(&cells, Tab_Cell{r, {r.x + r.w - 24, r.y + 5, 18, 18}, d})
		x += w + 2
	}
	return cells[:]
}

draw_doc_tabs :: proc(mx, my: i32) {
	rend := engine.g.renderer
	ui := &ed.ui
	fill_rect(rend, ed.viewport.x, ed.viewport.y, ed.viewport.w, DOC_TAB_H, C_BG)
	fill_rect(rend, ed.viewport.x, ed.viewport.y + DOC_TAB_H - 1, ed.viewport.w, 1, C_BORDER)
	for c in doc_tab_cells() {
		active := c.doc == ed.doc
		hov := point_in_sdl(c.r, mx, my)
		if active { fill_rect(rend, c.r.x, c.r.y, c.r.w, c.r.h, C_BG_DEEP); fill_rect(rend, c.r.x, c.r.y, c.r.w, 2, C_ACCENT) } else if hov { fill_rect(rend, c.r.x, c.r.y, c.r.w, c.r.h, {30, 33, 42, 255}) }
		draw_icon(rend, IC_SCRIPT, {c.r.x + 8, c.r.y + 6, 16, 16}, {240, 200, 110, 255})
		draw_text(ui, .Sans, c.r.x + 30, c.r.y + 4, c.doc.path, active ? C_TEXT : C_TEXT_DIM)
		if c.doc.dirty && !point_in_sdl(c.close, mx, my) {
			fill_rect(rend, c.close.x + 6, c.close.y + 6, 7, 7, C_WARN)
		} else if active || hov {
			ch := point_in_sdl(c.close, mx, my)
			if ch { fill_rect(rend, c.close.x, c.close.y, c.close.w, c.close.h, {64, 40, 44, 255}) }
			draw_icon(rend, IC_CLOSE, {c.close.x + 3, c.close.y + 5, 13, 13}, ch ? C_ERR : C_TEXT_DIM)
		}
	}
}

point_in_sdl :: proc(r: SDL.Rect, x, y: i32) -> bool { return x >= r.x && y >= r.y && x < r.x + r.w && y < r.y + r.h }

// ---------------- find / replace ----------------

Find_State :: struct {
	open, replace: bool,
	focus:   int, // 0 text, 1 query, 2 replacement
	q:       [128]u8, ql: int,
	r:       [128]u8, rl: int,
}

find_q :: proc() -> string { return string(ed.find.q[:ed.find.ql]) }

lower :: proc(c: u8) -> u8 { return (c >= 'A' && c <= 'Z') ? c + 32 : c }

match_at :: proc(line: []u8, i: int, q: string) -> bool {
	if i < 0 || i + len(q) > len(line) { return false }
	for k in 0 ..< len(q) { if lower(line[i + k]) != lower(q[k]) { return false } }
	return true
}

match_from :: proc(line: []u8, q: string, from: int) -> int {
	for i := max(from, 0); i + len(q) <= len(line); i += 1 { if match_at(line, i, q) { return i } }
	return -1
}

match_before :: proc(line: []u8, q: string, limit: int) -> int { // last match starting before `limit`
	for i := min(limit - 1, len(line) - len(q)); i >= 0; i -= 1 { if match_at(line, i, q) { return i } }
	return -1
}

select_match :: proc(d: ^Doc, y, x, n: int) {
	d.ay, d.ax, d.cy, d.cx = y, x, y, x + n
	d.want_col = visual_col(d.lines[y][:], d.cx)
	d.reveal = true
}

find_next :: proc(d: ^Doc, forward: bool) -> bool {
	q := find_q()
	if q == "" { return false }
	n := len(d.lines)
	sy, sx, ey, ex := sel_range(d)
	if forward {
		for k in 0 ..= n {
			y := (ey + k) % n
			from := k == 0 ? ex : 0
			if i := match_from(d.lines[y][:], q, from); i >= 0 && (k < n || i < ex || y != ey || true) { select_match(d, y, i, len(q)); return true }
		}
	} else {
		for k in 0 ..= n {
			y := ((sy - k) % n + n) % n
			limit := k == 0 ? sx : len(d.lines[y]) + 1
			if i := match_before(d.lines[y][:], q, limit); i >= 0 { select_match(d, y, i, len(q)); return true }
		}
	}
	return false
}

// Re-search from the start of the current selection (called while typing the query).
find_live :: proc(d: ^Doc) {
	sy, sx, _, _ := sel_range(d)
	d.cy, d.cx, d.ay, d.ax = sy, sx, sy, sx
	find_next(d, true)
}

find_counts :: proc(d: ^Doc) -> (total, current: int) {
	q := find_q()
	if q == "" { return }
	sy, sx, _, _ := sel_range(d)
	for l, y in d.lines {
		from := 0
		for {
			i := match_from(l[:], q, from)
			if i < 0 { break }
			total += 1
			if y == sy && i == sx && has_sel(d) { current = total }
			from = i + max(len(q), 1)
		}
	}
	return
}

sel_is_match :: proc(d: ^Doc) -> bool {
	if !has_sel(d) || d.cy != d.ay { return false }
	_, sx, _, ex := sel_range(d)
	q := find_q()
	return q != "" && ex - sx == len(q) && match_at(d.lines[d.cy][:], sx, q)
}

replace_current :: proc(d: ^Doc) {
	if !sel_is_match(d) { find_next(d, true); return }
	before_edit(d, true)
	doc_delete_sel(d)
	doc_insert(d, string(ed.find.r[:ed.find.rl]))
	find_next(d, true)
}

replace_all :: proc(d: ^Doc) {
	q := find_q()
	if q == "" { return }
	rep := string(ed.find.r[:ed.find.rl])
	before_edit(d, true)
	count := 0
	for &l in d.lines {
		out := make([dynamic]u8, context.temp_allocator)
		i := 0
		for i < len(l) {
			if match_at(l[:], i, q) { append(&out, ..transmute([]u8)rep); i += len(q); count += 1 } else { append(&out, l[i]); i += 1 }
		}
		clear(&l)
		append(&l, ..out[:])
	}
	d.cx, d.cy, d.ax, d.ay = 0, 0, 0, 0
	set_status("Replaced %d occurrences", count)
}

find_open_bar :: proc(d: ^Doc, replace: bool) {
	if has_sel(d) && d.cy == d.ay {
		_, sx, _, ex := sel_range(d)
		set_buf(ed.find.q[:], &ed.find.ql, string(d.lines[d.cy][sx:ex]))
	}
	ed.find.open, ed.find.replace, ed.find.focus = true, replace, 1
	ed.ac.open = false
}

find_close :: proc() { ed.find.open = false; ed.find.focus = 0 }

Find_Layout :: struct { bar, q, r, prev, next, close, rep, all: SDL.Rect }

find_layout :: proc(ta: SDL.Rect) -> Find_Layout {
	w: i32 = 470
	h: i32 = ed.find.replace ? 70 : 38
	bar := SDL.Rect{ta.x + ta.w - w - 18, ta.y + 6, w, h}
	l := Find_Layout{bar = bar}
	l.q = {bar.x + 8, bar.y + 6, 220, 26}
	l.prev = {bar.x + 270, bar.y + 6, 28, 26}
	l.next = {bar.x + 302, bar.y + 6, 28, 26}
	l.close = {bar.x + w - 34, bar.y + 6, 26, 26}
	l.r = {bar.x + 8, bar.y + 38, 220, 26}
	l.rep = {bar.x + 234, bar.y + 38, 100, 26}
	l.all = {bar.x + 338, bar.y + 38, 100, 26}
	return l
}

draw_find_bar :: proc(d: ^Doc, ta: SDL.Rect) {
	if !ed.find.open { return }
	rend := engine.g.renderer
	ui := &ed.ui
	l := find_layout(ta)
	fill_rect(rend, l.bar.x - 1, l.bar.y - 1, l.bar.w + 2, l.bar.h + 2, C_BORDER)
	fill_rect(rend, l.bar.x, l.bar.y, l.bar.w, l.bar.h, C_BG_RAISED)
	field :: proc(ui: ^UI, rend: ^SDL.Renderer, r: SDL.Rect, text: string, focused: bool) {
		fill_rect(rend, r.x, r.y, r.w, r.h, focused ? C_ACCENT : C_BORDER)
		fill_rect(rend, r.x + 1, r.y + 1, r.w - 2, r.h - 2, C_BG_DEEP)
		SDL.RenderSetClipRect(rend, &SDL.Rect{r.x + 2, r.y, r.w - 4, r.h})
		tw := draw_text(ui, .Sans, r.x + 7, r.y + 3, text, C_TEXT)
		if focused && (SDL.GetTicks64() / 500) % 2 == 0 { fill_rect(rend, r.x + 8 + tw, r.y + 5, 2, r.h - 10, C_TEXT) }
		SDL.RenderSetClipRect(rend, nil)
	}
	field(ui, rend, l.q, find_q(), ed.find.focus == 1)
	total, cur := find_counts(d)
	info := find_q() == "" ? "" : (total == 0 ? T("no results") : (cur > 0 ? format_tmp(T("%d of %d"), cur, total) : format_tmp(T("%d found"), total)))
	draw_text(ui, .Small, l.q.x + l.q.w - 78, l.q.y + 6, info, total == 0 && find_q() != "" ? C_ERR : C_TEXT_DIM)
	btn :: proc(ui: ^UI, rend: ^SDL.Renderer, r: SDL.Rect, label: string, font: Font_Id) {
		fill_rect(rend, r.x, r.y, r.w, r.h, {44, 49, 62, 255})
		tw := text_width(ui, &ui.fonts[font], label)
		draw_text(ui, font, r.x + (r.w - tw) / 2, r.y + 3, label, C_TEXT)
	}
	btn(ui, rend, l.prev, "<", .Bold); btn(ui, rend, l.next, ">", .Bold); btn(ui, rend, l.close, "x", .Bold)
	if ed.find.replace {
		field(ui, rend, l.r, string(ed.find.r[:ed.find.rl]), ed.find.focus == 2)
		btn(ui, rend, l.rep, T("Replace"), .Sans); btn(ui, rend, l.all, T("Replace all"), .Sans)
	}
}

format_tmp :: proc(f: string, args: ..any) -> string { return fmt.tprintf(f, ..args) }

find_mouse :: proc(d: ^Doc, ta: SDL.Rect, mx, my: i32) -> bool {
	if !ed.find.open { return false }
	l := find_layout(ta)
	if !point_in_sdl(l.bar, mx, my) { return false }
	switch {
	case point_in_sdl(l.q, mx, my): ed.find.focus = 1
	case point_in_sdl(l.prev, mx, my): find_next(d, false)
	case point_in_sdl(l.next, mx, my): find_next(d, true)
	case point_in_sdl(l.close, mx, my): find_close()
	case ed.find.replace && point_in_sdl(l.r, mx, my): ed.find.focus = 2
	case ed.find.replace && point_in_sdl(l.rep, mx, my): replace_current(d)
	case ed.find.replace && point_in_sdl(l.all, mx, my): replace_all(d)
	}
	return true
}

// Keys while a find field has the focus. Returns true when consumed.
find_key :: proc(d: ^Doc, e: ^SDL.Event) -> bool {
	mod := e.key.keysym.mod
	ctrl := .LCTRL in mod || .RCTRL in mod
	shift := .LSHIFT in mod || .RSHIFT in mod
	buf, n := ed.find.focus == 1 ? ed.find.q[:] : ed.find.r[:], ed.find.focus == 1 ? &ed.find.ql : &ed.find.rl
	#partial switch e.key.keysym.sym {
	case .ESCAPE: find_close(); return true
	case .RETURN, .KP_ENTER:
		if ed.find.focus == 1 { find_next(d, !shift) } else { replace_current(d) }
		return true
	case .TAB: if ed.find.replace { ed.find.focus = ed.find.focus == 1 ? 2 : 1 }; return true
	case .BACKSPACE:
		for n^ > 0 { n^ -= 1; if buf[n^] & 0xC0 != 0x80 { break } }
		if ed.find.focus == 1 { find_live(d) }
		return true
	case .V:
		if t := SDL.GetClipboardText(); ctrl && t != nil {
			s := string(t)
			if i := strings.index_byte(s, '\n'); i >= 0 { s = s[:i] }
			find_text_input(d, strings.trim_right(s, "\r"))
		}
		return true
	case .F3: find_next(d, !shift); return true
	case .F: if ctrl { return true }
	case .F5: return false
	}
	return true
}

find_text_input :: proc(d: ^Doc, s: string) {
	buf, n := ed.find.focus == 1 ? ed.find.q[:] : ed.find.r[:], ed.find.focus == 1 ? &ed.find.ql : &ed.find.rl
	k := min(len(s), len(buf) - n^)
	copy(buf[n^:], s[:k])
	n^ += k
	if ed.find.focus == 1 { find_live(d) }
}

// Yellow boxes behind every match on a visible line.
draw_find_marks :: proc(d: ^Doc, line: []u8, py: i32, ta: SDL.Rect) {
	if !ed.find.open || ed.find.ql == 0 { return }
	q := find_q()
	from := 0
	for {
		i := match_from(line, q, from)
		if i < 0 { break }
		c0 := visual_col(line, i)
		c1 := visual_col(line, i + len(q))
		fill_rect(engine.g.renderer, ta.x + i32((c0 - d.left) * cell_w), py, i32((c1 - c0) * cell_w), i32(line_h), {110, 90, 20, 255})
		from = i + max(len(q), 1)
	}
}

// ---------------- line commands ----------------

line_range :: proc(d: ^Doc) -> (int, int) {
	sy, _, ey, ex := sel_range(d)
	if has_sel(d) && ex == 0 && ey > sy { ey -= 1 }
	return sy, ey
}

toggle_comment :: proc(d: ^Doc) {
	sy, ey := line_range(d)
	all, any_line := true, false
	min_ind := 1 << 30
	for y in sy ..= ey {
		l := d.lines[y][:]
		if strings.trim_space(string(l)) == "" { continue }
		any_line = true
		ind := indent_of(l)
		min_ind = min(min_ind, ind)
		if ind >= len(l) || l[ind] != '#' { all = false }
	}
	if !any_line { return }
	before_edit(d, true)
	for y in sy ..= ey {
		line := &d.lines[y]
		if strings.trim_space(string(line[:])) == "" { continue }
		delta := 0
		if all {
			ind := indent_of(line[:])
			n := 1
			if ind + 1 < len(line) && line[ind + 1] == ' ' { n = 2 }
			remove_range(line, ind, ind + n)
			delta = -n
		} else {
			inject_at(line, min_ind, '#', ' ')
			delta = 2
		}
		if y == d.cy { d.cx = max(0, d.cx + delta) }
		if y == d.ay { d.ax = max(0, d.ax + delta) }
	}
	d.reveal = true
}

duplicate_lines :: proc(d: ^Doc) {
	sy, ey := line_range(d)
	before_edit(d, true)
	n := ey - sy + 1
	for k in 0 ..< n {
		nl := make([dynamic]u8)
		append(&nl, ..d.lines[sy + k][:])
		inject_at(&d.lines, ey + 1 + k, nl)
	}
	d.cy += n; d.ay += n
	d.reveal = true
}

move_lines :: proc(d: ^Doc, dir: int) {
	sy, ey := line_range(d)
	if (dir < 0 && sy == 0) || (dir > 0 && ey + 1 >= len(d.lines)) { return }
	before_edit(d, true)
	if dir < 0 {
		l := d.lines[sy - 1]
		ordered_remove(&d.lines, sy - 1)
		inject_at(&d.lines, ey, l)
	} else {
		l := d.lines[ey + 1]
		ordered_remove(&d.lines, ey + 1)
		inject_at(&d.lines, sy, l)
	}
	d.cy += dir; d.ay += dir
	d.reveal = true
}

// ---------------- bracket matching ----------------

bracket_pair :: proc(d: ^Doc) -> (y1, x1, y2, x2: int, ok: bool) {
	line := d.lines[d.cy][:]
	x := -1
	if d.cx < len(line) && strings.contains_rune("()[]{}", rune(line[d.cx])) { x = d.cx } else if d.cx > 0 && strings.contains_rune("()[]{}", rune(line[d.cx - 1])) { x = d.cx - 1 }
	if x < 0 { return }
	c := line[x]
	open := c == '(' || c == '[' || c == '{'
	partner: u8 = c == '(' ? ')' : c == ')' ? '(' : c == '[' ? ']' : c == ']' ? '[' : c == '{' ? '}' : '{'
	depth := 0
	steps := 0
	y, i := d.cy, x
	for y >= 0 && y < len(d.lines) {
		l := d.lines[y][:]
		for i >= 0 && i < len(l) {
			steps += 1
			if steps > 40000 { return }
			ch := l[i]
			if ch == c { depth += 1 } else if ch == partner {
				depth -= 1
				if depth == 0 { return d.cy, x, y, i, true }
			}
			i += open ? 1 : -1
		}
		y += open ? 1 : -1
		if y >= 0 && y < len(d.lines) { i = open ? 0 : len(d.lines[y]) - 1 }
	}
	return
}

draw_bracket_marks :: proc(d: ^Doc, ta: SDL.Rect, visible_lines: int) {
	y1, x1, y2, x2, ok := bracket_pair(d)
	if !ok { return }
	rend := engine.g.renderer
	mark :: proc(rend: ^SDL.Renderer, d: ^Doc, ta: SDL.Rect, y, x, visible: int) {
		if y < d.top || y > d.top + visible { return }
		cx := ta.x + i32((visual_col(d.lines[y][:], x) - d.left) * cell_w)
		cy := ta.y + i32((y - d.top) * line_h)
		SDL.SetRenderDrawColor(rend, 230, 200, 90, 255)
		SDL.RenderDrawRect(rend, &SDL.Rect{cx, cy + 2, i32(cell_w), i32(line_h) - 4})
	}
	mark(rend, d, ta, y1, x1, visible_lines)
	mark(rend, d, ta, y2, x2, visible_lines)
}

// ---------------- autocomplete ----------------

Complete :: struct {
	open:  bool,
	items: [dynamic]string,
	sel:   int,
	start: int, // byte column where the word being completed starts
	recv:  string,
	arg:   bool, // completing the inside of a string argument (action names, files, ...)
}

ac_close :: proc() { ed.ac.open = false }

add_candidate :: proc(set: ^map[string]bool, s: string, prefix: string) {
	if len(s) < len(prefix) || (len(prefix) > 0 && !strings.has_prefix(strings.to_lower(s, context.temp_allocator), prefix)) { return }
	if s == prefix { return }
	set[s] = true
}

// Global objects: after `Name.` only their own members are offered.
SINGLETONS :: [?]string{"Input", "Game", "Flux", "Audio", "Save", "Locale", "Physics2D", "Physics3D", "Nuvia"}

ac_update :: proc(d: ^Doc, force := false) {
	if has_sel(d) { ac_close(); return }
	ed.ac.arg = false
	if ac_arg_update(d) { return }
	line := d.lines[d.cy][:]
	s := d.cx
	for s > 0 && is_ident_char(line[s - 1]) { s -= 1 }
	prefix := strings.to_lower(string(line[s:d.cx]), context.temp_allocator)
	member := s > 0 && line[s - 1] == '.'
	if !force && !member && len(prefix) < 2 { ac_close(); return }
	// not inside a comment or a string
	hl := make([]Tok, len(line), context.temp_allocator)
	if len(line) > 0 { highlight(line, hl) }
	if s < len(line) && (hl[s] == .Comment || hl[s] == .String) { ac_close(); return }
	if s > 0 && s - 1 < len(hl) && (hl[s - 1] == .Comment || hl[s - 1] == .String) { ac_close(); return }

	set := make(map[string]bool, context.temp_allocator)
	recv := ""
	if member {
		re := s - 1
		rs := re
		for rs > 0 && is_ident_char(line[rs - 1]) { rs -= 1 }
		recv = string(line[rs:re])
		found := false
		singleton := false
		for k in SINGLETONS { if k == recv { singleton = true } }
		for a in engine.g.project.autoloads { // a project global: offer what its script declares
			if a.name != recv { continue }
			singleton, found = true, true
			if strings.has_suffix(a.path, ".ks") {
				if data, ok := engine.read_file(project_path(a.path), context.temp_allocator); ok {
					src := string(data)
					for line in strings.split_lines_iterator(&src) {
						for kw in ([]string{"func ", "var ", "const ", "signal "}) {
							if strings.has_prefix(line, kw) {
								rest := line[len(kw):]
								n := 0
								for n < len(rest) && is_ident_char(rest[n]) { n += 1 }
								if n > 0 { add_candidate(&set, rest[:n], prefix) }
							}
						}
					}
				}
			}
		}
		for e in doc_all() {
			if dot := strings.index_byte(e.name, '.'); dot >= 0 && e.name[:dot] == recv { add_candidate(&set, e.name[dot + 1:], prefix); found = true }
		}
		// a variable (e.g. a node): offer what nodes have (never the Input / Audio / Game functions, those need their own name)
		if !found && !singleton { for e in doc_all() { if !strings.contains_rune(e.name, '.') { add_candidate(&set, e.name, prefix) } } }
		for l in d.lines { // functions / vars declared in this script (self.x)
			t := strings.trim_space(string(l[:]))
			for kw in ([]string{"func ", "var ", "const ", "signal "}) {
				if strings.has_prefix(t, kw) {
					rest := t[len(kw):]
					n := 0
					for n < len(rest) && is_ident_char(rest[n]) { n += 1 }
					if recv == "self" { add_candidate(&set, rest[:n], prefix) }
				}
			}
		}
	} else {
		for k in KEYWORDS { add_candidate(&set, k, prefix) }
		for k in TYPES { add_candidate(&set, k, prefix) }
		for k in BUILTINS { add_candidate(&set, k, prefix) }
		for a in engine.g.project.autoloads { add_candidate(&set, a.name, prefix) }
		for e in doc_all() { if !strings.contains_rune(e.name, '.') { add_candidate(&set, e.name, prefix) } }
		for l, y in d.lines { // every word already in the script
			i := 0
			for i < len(l) {
				if is_ident_char(l[i]) {
					j := i
					for j < len(l) && is_ident_char(l[j]) { j += 1 }
					if !(y == d.cy && j == d.cx) && j - i >= 3 && !(l[i] >= '0' && l[i] <= '9') { add_candidate(&set, string(l[i:j]), prefix) }
					i = j
				} else { i += 1 }
			}
		}
	}
	names := make([dynamic]string, context.temp_allocator)
	for k in set { append(&names, k) }
	slice.sort_by(names[:], proc(a, b: string) -> bool { return strings.to_lower(a, context.temp_allocator) < strings.to_lower(b, context.temp_allocator) })
	if len(names) == 0 { ac_close(); return }
	for it in ed.ac.items { delete(it) }
	clear(&ed.ac.items)
	for n, i in names { if i < 10 { append(&ed.ac.items, strings.clone(n)) } }
	if !ed.ac.open || ed.ac.start != s { ed.ac.sel = 0 }
	ed.ac.sel = min(ed.ac.sel, len(ed.ac.items) - 1)
	ed.ac.open, ed.ac.start = true, s
	delete(ed.ac.recv)
	ed.ac.recv = strings.clone(recv)
}

ac_accept :: proc(d: ^Doc) {
	if !ed.ac.open || ed.ac.sel >= len(ed.ac.items) { return }
	item := ed.ac.items[ed.ac.sel]
	before_edit(d, true)
	line := &d.lines[d.cy]
	remove_range(line, ed.ac.start, d.cx)
	inject_at(line, ed.ac.start, ..transmute([]u8)item)
	d.cx = ed.ac.start + len(item)
	if !ed.ac.arg { // a function: add the parentheses; the cursor goes inside when it takes arguments
		is_fn, has_args := ac_call_info(d, ed.ac.recv, item)
		if is_fn && !(d.cx < len(line) && line[d.cx] == '(') {
			inject_at(line, d.cx, '(', ')')
			d.cx += has_args ? 1 : 2
		}
	}
	d.ax, d.ay = d.cx, d.cy
	d.want_col = visual_col(line[:], d.cx)
	d.reveal = true
	ac_close()
}

ac_key :: proc(d: ^Doc, e: ^SDL.Event) -> bool {
	if !ed.ac.open { return false }
	#partial switch e.key.keysym.sym {
	case .UP:   ed.ac.sel = (ed.ac.sel + len(ed.ac.items) - 1) % len(ed.ac.items); return true
	case .DOWN: ed.ac.sel = (ed.ac.sel + 1) % len(ed.ac.items); return true
	case .TAB, .RETURN, .KP_ENTER: ac_accept(d); return true
	case .ESCAPE: ac_close(); return true
	case .LEFT, .RIGHT, .HOME, .END, .PAGEUP, .PAGEDOWN: ac_close()
	}
	return false
}

AC_ROW :: 22

ac_rect :: proc(d: ^Doc, ta: SDL.Rect) -> SDL.Rect {
	wmax: i32 = 0
	for it in ed.ac.items { wmax = max(wmax, i32(len(it)) * i32(cell_w)) }
	w := max(wmax + 24, 160)
	h := i32(len(ed.ac.items)) * AC_ROW + 8
	x := ta.x + i32((visual_col(d.lines[d.cy][:], ed.ac.start) - d.left) * cell_w)
	y := ta.y + i32((d.cy - d.top + 1) * line_h)
	if y + h > ta.y + ta.h { y = ta.y + i32((d.cy - d.top) * line_h) - h }
	x = clamp(x, ta.x, max(ta.x + ta.w - w - 8, ta.x))
	return {x, y, w, h}
}

draw_autocomplete :: proc(d: ^Doc, ta: SDL.Rect) {
	if !ed.ac.open || len(ed.ac.items) == 0 || d.cy < d.top { return }
	rend := engine.g.renderer
	ui := &ed.ui
	r := ac_rect(d, ta)
	fill_rect(rend, r.x - 1, r.y - 1, r.w + 2, r.h + 2, C_BORDER)
	fill_rect(rend, r.x, r.y, r.w, r.h, C_BG_RAISED)
	for it, i in ed.ac.items {
		y := r.y + 4 + i32(i) * AC_ROW
		if i == ed.ac.sel { fill_rect(rend, r.x + 2, y, r.w - 4, AC_ROW, C_ACCENT_BG) }
		ui_text_mono(ui, r.x + 10, y + 1, it, i == ed.ac.sel ? [4]u8{255, 255, 255, 255} : C_TEXT)
	}
	if ent, ok := doc_lookup(ed.ac.items[ed.ac.sel], ed.ac.recv); ok {
		tw := text_width(ui, &ui.fonts[.Small], ent.sig) + 16
		fill_rect(rend, r.x + r.w + 4, r.y, tw, 26, C_BG_RAISED)
		draw_text(ui, .Small, r.x + r.w + 12, r.y + 6, ent.sig, C_TEXT_DIM)
	}
}

ac_mouse :: proc(d: ^Doc, ta: SDL.Rect, mx, my: i32) -> bool {
	if !ed.ac.open { return false }
	r := ac_rect(d, ta)
	if !point_in_sdl(r, mx, my) { ac_close(); return false }
	i := int((my - r.y - 4) / AC_ROW)
	if i >= 0 && i < len(ed.ac.items) { ed.ac.sel = i; ac_accept(d) }
	return true
}

// NUVIA_EDITOR_KEYS="text{ctrl+f}more{return}": one token per frame is pushed as SDL events (self-test of the editor).
inject_token :: proc(tok: string) {
	if len(tok) > 2 && tok[0] == '{' {
		name := tok[1:len(tok) - 1]
		mod: SDL.Keymod
		for strings.has_prefix(name, "ctrl+") || strings.has_prefix(name, "shift+") || strings.has_prefix(name, "alt+") {
			if strings.has_prefix(name, "ctrl+") { mod += {.LCTRL}; name = name[5:] } else if strings.has_prefix(name, "shift+") { mod += {.LSHIFT}; name = name[6:] } else { mod += {.LALT}; name = name[4:] }
		}
		sym: SDL.Keycode
		switch name {
		case "f": sym = .F
		case "h": sym = .H
		case "d": sym = .D
		case "w": sym = .W
		case "a": sym = .A
		case "space": sym = .SPACE
		case "slash": sym = .SLASH
		case "tab": sym = .TAB
		case "return": sym = .RETURN
		case "esc": sym = .ESCAPE
		case "up": sym = .UP
		case "down": sym = .DOWN
		case "backspace": sym = .BACKSPACE
		case "f3": sym = .F3
		case "end": sym = .END
		case: return
		}
		e := SDL.Event{}
		e.key = {type = .KEYDOWN, keysym = {sym = sym, mod = mod}}
		SDL.PushEvent(&e)
		return
	}
	for ch in tok {
		e := SDL.Event{}
		e.text.type = .TEXTINPUT
		buf: [4]u8
		n := 0
		if ch < 0x80 { buf[0] = u8(ch); n = 1 }
		copy(e.text.text[:], buf[:n])
		SDL.PushEvent(&e)
	}
}

split_tokens :: proc(s: string) -> []string {
	out := make([dynamic]string)
	i := 0
	for i < len(s) {
		if s[i] == '{' {
			j := strings.index_byte(s[i:], '}')
			if j < 0 { break }
			append(&out, s[i:i + j + 1])
			i += j + 1
		} else {
			j := i
			for j < len(s) && s[j] != '{' { j += 1 }
			append(&out, s[i:j])
			i = j
		}
	}
	return out[:]
}
