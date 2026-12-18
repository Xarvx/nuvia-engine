package editor

import "core:fmt"
import "core:strings"
import mu "vendor:microui"
import SDL "vendor:sdl2"
import "../engine"
import ks "../kscript"

// Integrated KScript editor: syntax highlighting, error markers (live parse), undo/redo,
// selection, clipboard, auto-indent. Text is stored as lines of bytes (UTF-8).

CELL_W   :: 8
LINE_H   :: 18
GUTTER_W :: 52
TAB_W    :: 4

Tok :: enum u8 { Normal, Keyword, String, Number, Comment, Builtin, Func, Type }

tok_colors := [Tok][3]u8{
	.Normal  = {212, 214, 222},
	.Keyword = {198, 120, 221},
	.String  = {152, 195, 121},
	.Number  = {209, 154, 102},
	.Comment = {92, 99, 112},
	.Builtin = {97, 175, 239},
	.Func    = {229, 192, 123},
	.Type    = {86, 182, 194},
}

Doc :: struct {
	path:   string,
	lines:  [dynamic][dynamic]u8,
	cx, cy: int, // cursor: byte column, line
	ax, ay: int, // selection anchor
	want_col: int, // visual column kept while moving vertically
	top:    int, // first visible line
	left:   int, // horizontal scroll in cells
	dirty:  bool,
	err_line: int, // -1 = none
	err_msg:  string,
	edit_ms:  u64,
	checked:  bool,
	undo, redo: [dynamic]string,
	snap_ms:  u64,
	reveal:   bool, // scroll to the cursor on next draw
	dragging: bool,
}

KEYWORDS := []string{
	"extends", "var", "const", "func", "signal", "if", "elif", "else", "while", "for", "in", "return",
	"break", "continue", "pass", "and", "or", "not", "true", "false", "null", "self", "match",
}
TYPES := []string{
	"int", "float", "bool", "String", "Vec2", "Array", "Dict", "Variant", "Color",
	"Node", "Node2D", "Sprite2D", "ColorRect", "Camera2D", "Label", "CollisionShape2D", "StaticBody2D", "CharacterBody2D", "Area2D", "AnimatedSprite2D", "TileMap", "TouchButton", "Joystick", "Input", "Game",
}
BUILTINS := []string{
	"print", "str", "len", "range", "abs", "sign", "min", "max", "clamp", "lerp", "sqrt", "sin", "cos", "tan",
	"atan2", "floor", "ceil", "round", "pow", "deg_to_rad", "rad_to_deg", "randf", "randi", "randf_range",
	"randi_range", "push_error", "assert", "typeof", "get_node", "get_parent", "add_child", "queue_free",
	"PI", "TAU", "INF",
}

in_list :: proc(list: []string, s: string) -> bool {
	for x in list { if x == s { return true } }
	return false
}

is_ident_char :: proc(c: u8) -> bool {
	return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_'
}

// Classifies every byte of a line. `out` has the same length as `line`.
highlight :: proc(line: []u8, out: []Tok) {
	i := 0
	n := len(line)
	prev_word := ""
	for i < n {
		c := line[i]
		switch {
		case c == '#':
			for j in i ..< n { out[j] = .Comment }
			return
		case c == '"' || c == '\'':
			q := c
			j := i + 1
			for j < n && line[j] != q {
				if line[j] == '\\' && j + 1 < n { j += 1 }
				j += 1
			}
			end := min(j + 1, n)
			for k in i ..< end { out[k] = .String }
			i = end
		case c >= '0' && c <= '9':
			j := i
			for j < n && (is_ident_char(line[j]) || line[j] == '.') { j += 1 }
			for k in i ..< j { out[k] = .Number }
			i = j
		case is_ident_char(c):
			j := i
			for j < n && is_ident_char(line[j]) { j += 1 }
			word := string(line[i:j])
			t := Tok.Normal
			switch {
			case in_list(KEYWORDS, word): t = .Keyword
			case prev_word == "func": t = .Func
			case in_list(TYPES, word): t = .Type
			case in_list(BUILTINS, word): t = .Builtin
			}
			for k in i ..< j { out[k] = t }
			prev_word = word
			i = j
		case:
			out[i] = .Normal
			if c != ' ' { prev_word = "" }
			i += 1
		}
	}
}

// ---------------- document model ----------------

doc_open :: proc(rel_path: string) -> ^Doc {
	data, ok := engine.read_file(fmt.tprintf("%s/%s", ed.project_dir, rel_path), context.temp_allocator)
	if !ok { set_status("cannot read %s", rel_path); return nil }
	d := new(Doc)
	d.path = strings.clone(rel_path)
	d.err_line = -1
	doc_set_text(d, string(data))
	d.dirty = false
	d.checked = false
	d.edit_ms = 1
	return d
}

doc_set_text :: proc(d: ^Doc, text: string) {
	for &l in d.lines { delete(l) }
	clear(&d.lines)
	t, _ := strings.replace_all(text, "\r", "", context.temp_allocator)
	for part in strings.split(t, "\n", context.temp_allocator) {
		l := make([dynamic]u8)
		append(&l, ..transmute([]u8)part)
		append(&d.lines, l)
	}
	d.cx, d.cy, d.ax, d.ay = 0, 0, 0, 0
}

doc_text :: proc(d: ^Doc, allocator := context.temp_allocator) -> string {
	sb := strings.builder_make(allocator)
	for l, i in d.lines {
		if i > 0 { strings.write_byte(&sb, '\n') }
		strings.write_bytes(&sb, l[:])
	}
	return strings.to_string(sb)
}

doc_save :: proc(d: ^Doc) -> bool {
	text := doc_text(d)
	if !strings.has_suffix(text, "\n") { text = strings.concatenate({text, "\n"}, context.temp_allocator) }
	if engine.write_file(fmt.tprintf("%s/%s", ed.project_dir, d.path), transmute([]byte)text) {
		d.dirty = false
		set_status("Saved %s", d.path)
		return true
	}
	set_status("ERROR: could not save %s", d.path)
	return false
}

has_sel :: proc(d: ^Doc) -> bool { return d.cx != d.ax || d.cy != d.ay }

// ordered selection (start <= end)
sel_range :: proc(d: ^Doc) -> (sy, sx, ey, ex: int) {
	if d.ay < d.cy || (d.ay == d.cy && d.ax <= d.cx) { return d.ay, d.ax, d.cy, d.cx }
	return d.cy, d.cx, d.ay, d.ax
}

sel_text :: proc(d: ^Doc) -> string {
	sy, sx, ey, ex := sel_range(d)
	sb := strings.builder_make(context.temp_allocator)
	for y in sy ..= ey {
		l := d.lines[y][:]
		a := y == sy ? sx : 0
		b := y == ey ? ex : len(l)
		strings.write_bytes(&sb, l[a:b])
		if y != ey { strings.write_byte(&sb, '\n') }
	}
	return strings.to_string(sb)
}

// Called before any modification: groups edits into undo steps (pause > 600 ms).
before_edit :: proc(d: ^Doc, force := false) {
	now := SDL.GetTicks64()
	if force || now - d.snap_ms > 600 || len(d.undo) == 0 {
		append(&d.undo, strings.clone(doc_text(d)))
		if len(d.undo) > 200 { delete(d.undo[0]); ordered_remove(&d.undo, 0) }
		for s in d.redo { delete(s) }
		clear(&d.redo)
	}
	d.snap_ms = now
	d.dirty = true
	d.checked = false
	d.edit_ms = now
}

doc_delete_sel :: proc(d: ^Doc) {
	if !has_sel(d) { return }
	sy, sx, ey, ex := sel_range(d)
	tail := make([dynamic]u8, context.temp_allocator)
	append(&tail, ..d.lines[ey][ex:])
	resize(&d.lines[sy], sx)
	append(&d.lines[sy], ..tail[:])
	for _ in sy + 1 ..= ey {
		delete(d.lines[sy + 1])
		ordered_remove(&d.lines, sy + 1)
	}
	d.cx, d.cy = sx, sy
	d.ax, d.ay = sx, sy
}

doc_insert :: proc(d: ^Doc, s_in: string) {
	s, _ := strings.replace_all(s_in, "\r", "", context.temp_allocator)
	if s == "" { return }
	before_edit(d)
	doc_delete_sel(d)
	parts := strings.split(s, "\n", context.temp_allocator)
	line := &d.lines[d.cy]
	tail := make([dynamic]u8, context.temp_allocator)
	append(&tail, ..line[d.cx:])
	resize(line, d.cx)
	append(line, ..transmute([]u8)parts[0])
	if len(parts) == 1 {
		d.cx += len(parts[0])
		append(line, ..tail[:])
	} else {
		for i in 1 ..< len(parts) {
			nl := make([dynamic]u8)
			append(&nl, ..transmute([]u8)parts[i])
			inject_at(&d.lines, d.cy + i, nl)
		}
		d.cy += len(parts) - 1
		d.cx = len(parts[len(parts) - 1])
		append(&d.lines[d.cy], ..tail[:])
	}
	d.ax, d.ay = d.cx, d.cy
	d.want_col = visual_col(d.lines[d.cy][:], d.cx)
	d.reveal = true
}

// ---------------- columns (UTF-8 aware: one cell per rune) ----------------

visual_col :: proc(line: []u8, bx: int) -> int {
	col := 0
	for i in 0 ..< min(bx, len(line)) { if line[i] & 0xC0 != 0x80 { col += 1 } }
	return col
}

byte_at_col :: proc(line: []u8, col: int) -> int {
	c := 0
	for i in 0 ..< len(line) {
		if line[i] & 0xC0 != 0x80 {
			if c == col { return i }
			c += 1
		}
	}
	return len(line)
}

prev_byte :: proc(line: []u8, bx: int) -> int {
	i := bx - 1
	for i > 0 && line[i] & 0xC0 == 0x80 { i -= 1 }
	return max(i, 0)
}

next_byte :: proc(line: []u8, bx: int) -> int {
	i := bx + 1
	for i < len(line) && line[i] & 0xC0 == 0x80 { i += 1 }
	return min(i, len(line))
}

// ---------------- editing commands ----------------

place_cursor :: proc(d: ^Doc, x, y: int, extend: bool) {
	d.cy = clamp(y, 0, len(d.lines) - 1)
	d.cx = clamp(x, 0, len(d.lines[d.cy]))
	if !extend { d.ax, d.ay = d.cx, d.cy }
	d.reveal = true
}

is_word_byte :: proc(c: u8) -> bool { return is_ident_char(c) || c >= 0x80 }

word_left :: proc(line: []u8, bx: int) -> int {
	i := bx
	for i > 0 && !is_word_byte(line[i - 1]) { i -= 1 }
	for i > 0 && is_word_byte(line[i - 1]) { i -= 1 }
	return i
}
word_right :: proc(line: []u8, bx: int) -> int {
	i := bx
	for i < len(line) && !is_word_byte(line[i]) { i += 1 }
	for i < len(line) && is_word_byte(line[i]) { i += 1 }
	return i
}

indent_of :: proc(line: []u8) -> int {
	n := 0
	for n < len(line) && line[n] == ' ' { n += 1 }
	return n
}

doc_backspace :: proc(d: ^Doc, ctrl: bool) {
	if has_sel(d) { before_edit(d, true); doc_delete_sel(d); return }
	if d.cx > 0 {
		before_edit(d)
		line := &d.lines[d.cy]
		from := prev_byte(line[:], d.cx)
		if ctrl { from = word_left(line[:], d.cx) }
		// inside leading whitespace: delete back to the previous tab stop
		if indent_of(line[:]) >= d.cx && d.cx % TAB_W != 0 && !ctrl { from = d.cx - d.cx % TAB_W } else if indent_of(line[:]) >= d.cx && d.cx >= TAB_W && !ctrl { from = d.cx - TAB_W }
		remove_range(line, from, d.cx)
		d.cx = from
	} else if d.cy > 0 {
		before_edit(d, true)
		prev := &d.lines[d.cy - 1]
		d.cx = len(prev)
		append(prev, ..d.lines[d.cy][:])
		delete(d.lines[d.cy])
		ordered_remove(&d.lines, d.cy)
		d.cy -= 1
	}
	d.ax, d.ay = d.cx, d.cy
	d.reveal = true
}

doc_delete :: proc(d: ^Doc, ctrl: bool) {
	if has_sel(d) { before_edit(d, true); doc_delete_sel(d); return }
	line := &d.lines[d.cy]
	if d.cx < len(line) {
		before_edit(d)
		to := ctrl ? word_right(line[:], d.cx) : next_byte(line[:], d.cx)
		remove_range(line, d.cx, to)
	} else if d.cy + 1 < len(d.lines) {
		before_edit(d, true)
		append(line, ..d.lines[d.cy + 1][:])
		delete(d.lines[d.cy + 1])
		ordered_remove(&d.lines, d.cy + 1)
	}
	d.reveal = true
}

remove_range :: proc(line: ^[dynamic]u8, from, to: int) {
	if to <= from { return }
	copy(line[from:], line[to:])
	resize(line, len(line) - (to - from))
}

doc_enter :: proc(d: ^Doc) {
	line := d.lines[d.cy][:]
	indent := indent_of(line)
	before := strings.trim_right_space(string(line[:d.cx]))
	extra := strings.has_suffix(before, ":") ? TAB_W : 0
	doc_insert(d, fmt.tprintf("\n%s", strings.repeat(" ", min(indent, d.cx) + extra, context.temp_allocator)))
}

doc_tab :: proc(d: ^Doc, shift: bool) {
	sy, _, ey, _ := sel_range(d)
	if has_sel(d) && sy != ey || shift {
		if !has_sel(d) { sy, ey = d.cy, d.cy }
		before_edit(d, true)
		for y in sy ..= ey {
			line := &d.lines[y]
			if shift {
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
		return
	}
	doc_insert(d, strings.repeat(" ", TAB_W - visual_col(d.lines[d.cy][:], d.cx) % TAB_W, context.temp_allocator))
}

doc_undo :: proc(d: ^Doc) {
	if len(d.undo) == 0 { return }
	append(&d.redo, strings.clone(doc_text(d)))
	text := pop(&d.undo)
	doc_set_text(d, text)
	delete(text)
	d.dirty = true; d.checked = false; d.edit_ms = SDL.GetTicks64(); d.reveal = true
	d.snap_ms = 0
}

doc_redo :: proc(d: ^Doc) {
	if len(d.redo) == 0 { return }
	append(&d.undo, strings.clone(doc_text(d)))
	text := pop(&d.redo)
	doc_set_text(d, text)
	delete(text)
	d.dirty = true; d.checked = false; d.edit_ms = SDL.GetTicks64(); d.reveal = true
	d.snap_ms = 0
}

// ---------------- input ----------------

// Returns true when the event was consumed.
doc_key :: proc(d: ^Doc, e: ^SDL.Event) -> bool {
	mod := e.key.keysym.mod
	ctrl := .LCTRL in mod || .RCTRL in mod
	shift := .LSHIFT in mod || .RSHIFT in mod
	line := d.lines[d.cy][:]
	#partial switch e.key.keysym.sym {
	case .S: if ctrl { doc_save(d); return true }
	case .Z: if ctrl { if shift { doc_redo(d) } else { doc_undo(d) }; return true }
	case .Y: if ctrl { doc_redo(d); return true }
	case .A: if ctrl { d.ax, d.ay = 0, 0; d.cy = len(d.lines) - 1; d.cx = len(d.lines[d.cy]); return true }
	case .C:
		if ctrl { if has_sel(d) { SDL.SetClipboardText(clone_cstr(sel_text(d))) }; return true }
	case .X:
		if ctrl {
			if has_sel(d) { SDL.SetClipboardText(clone_cstr(sel_text(d))); before_edit(d, true); doc_delete_sel(d) }
			return true
		}
	case .V:
		if ctrl {
			if t := SDL.GetClipboardText(); t != nil { before_edit(d, true); doc_insert(d, string(t)) }
			return true
		}
	case .RETURN, .KP_ENTER: doc_enter(d); return true
	case .BACKSPACE: doc_backspace(d, ctrl); return true
	case .DELETE: doc_delete(d, ctrl); return true
	case .TAB: doc_tab(d, shift); return true
	case .LEFT:
		if !shift && has_sel(d) { sy, sx, _, _ := sel_range(d); place_cursor(d, sx, sy, false) }
		else if ctrl { place_cursor(d, word_left(line, d.cx), d.cy, shift) }
		else if d.cx > 0 { place_cursor(d, prev_byte(line, d.cx), d.cy, shift) }
		else if d.cy > 0 { place_cursor(d, len(d.lines[d.cy - 1]), d.cy - 1, shift) }
		d.want_col = visual_col(d.lines[d.cy][:], d.cx)
		return true
	case .RIGHT:
		if !shift && has_sel(d) { _, _, ey, ex := sel_range(d); place_cursor(d, ex, ey, false) }
		else if ctrl { place_cursor(d, word_right(line, d.cx), d.cy, shift) }
		else if d.cx < len(line) { place_cursor(d, next_byte(line, d.cx), d.cy, shift) }
		else if d.cy + 1 < len(d.lines) { place_cursor(d, 0, d.cy + 1, shift) }
		d.want_col = visual_col(d.lines[d.cy][:], d.cx)
		return true
	case .UP, .DOWN, .PAGEUP, .PAGEDOWN:
		step := 1
		if e.key.keysym.sym == .PAGEUP || e.key.keysym.sym == .PAGEDOWN { step = 20 }
		if e.key.keysym.sym == .UP || e.key.keysym.sym == .PAGEUP { step = -step }
		ny := clamp(d.cy + step, 0, len(d.lines) - 1)
		place_cursor(d, byte_at_col(d.lines[ny][:], d.want_col), ny, shift)
		return true
	case .HOME:
		if ctrl { place_cursor(d, 0, 0, shift) } else {
			ind := indent_of(line)
			place_cursor(d, d.cx == ind ? 0 : ind, d.cy, shift)
		}
		d.want_col = visual_col(d.lines[d.cy][:], d.cx)
		return true
	case .END:
		if ctrl { place_cursor(d, len(d.lines[len(d.lines) - 1]), len(d.lines) - 1, shift) } else { place_cursor(d, len(line), d.cy, shift) }
		d.want_col = visual_col(d.lines[d.cy][:], d.cx)
		return true
	}
	return ctrl // swallow other ctrl combos so they do not type characters
}

doc_text_input :: proc(d: ^Doc, text: string) {
	doc_insert(d, text)
}

// ---------------- parse check ----------------

parse_err_line :: proc(msg: string) -> int {
	// formats: "file.ks:12: msg" or "line 12: msg"
	i := 0
	for i < len(msg) {
		if msg[i] >= '0' && msg[i] <= '9' && i > 0 && (msg[i - 1] == ':' || msg[i - 1] == ' ') {
			n := 0
			for i < len(msg) && msg[i] >= '0' && msg[i] <= '9' { n = n * 10 + int(msg[i] - '0'); i += 1 }
			return n - 1
		}
		i += 1
	}
	return -1
}

doc_check :: proc(d: ^Doc) {
	d.checked = true
	d.err_line = -1
	d.err_msg = ""
	_, err := ks.parse_script(doc_text(d), d.path)
	if err != "" {
		d.err_line = parse_err_line(err)
		d.err_msg = strings.clone(err)
	}
}

// ---------------- mouse + draw ----------------

code_rect :: proc() -> mu.Rect { return ed.viewport }

text_area :: proc(r: mu.Rect) -> mu.Rect { return {r.x + GUTTER_W, r.y, r.w - GUTTER_W, r.h - LINE_H - 4} }

doc_pos_from_mouse :: proc(d: ^Doc, r: mu.Rect, mx, my: i32) -> (x, y: int) {
	ta := text_area(r)
	y = clamp(d.top + int(my - ta.y) / LINE_H, 0, len(d.lines) - 1)
	col := max(0, (int(mx - ta.x) + CELL_W / 2) / CELL_W + d.left)
	x = byte_at_col(d.lines[y][:], col)
	return
}

code_mouse :: proc(d: ^Doc, over: bool, mx, my: i32) {
	@(static) prev_left: bool
	buttons := SDL.GetMouseState(nil, nil)
	left := buttons & u32(SDL.BUTTON_LMASK) != 0
	r := code_rect()
	ta := text_area(r)
	if left && !prev_left {
		if over && point_in(ta, mx, my) {
			ed.code_focus = true
			d.dragging = true
			x, y := doc_pos_from_mouse(d, r, mx, my)
			place_cursor(d, x, y, SDL.GetModState() & {.LSHIFT, .RSHIFT} != {})
			d.want_col = visual_col(d.lines[d.cy][:], d.cx)
		} else if !(over && point_in(r, mx, my)) {
			ed.code_focus = false
		}
	}
	if d.dragging {
		if left {
			x, y := doc_pos_from_mouse(d, r, mx, my)
			place_cursor(d, x, y, true)
		} else { d.dragging = false }
	}
	prev_left = left
}

code_scroll :: proc(d: ^Doc, dy: i32) {
	d.top = clamp(d.top - int(dy) * 3, 0, max(0, len(d.lines) - 1))
}

draw_code :: proc() {
	d := ed.doc
	r := code_rect()
	rend := engine.g.renderer
	area := SDL.Rect{r.x, r.y, r.w, r.h}
	SDL.SetRenderDrawColor(rend, 30, 32, 40, 255)
	SDL.RenderFillRect(rend, &area)
	if d == nil {
		ui_text_mono(&ed.ui, r.x + 20, r.y + 20, "Open a script from Files or the Inspector (Script > Open).", {150, 150, 160, 255})
		return
	}
	ta := text_area(r)
	visible_lines := int(ta.h) / LINE_H
	visible_cols := int(ta.w) / CELL_W

	if d.reveal {
		d.reveal = false
		if d.cy < d.top { d.top = d.cy }
		if d.cy >= d.top + visible_lines { d.top = d.cy - visible_lines + 1 }
		col := visual_col(d.lines[d.cy][:], d.cx)
		if col < d.left { d.left = col }
		if col >= d.left + visible_cols - 2 { d.left = col - visible_cols + 3 }
	}
	d.top = clamp(d.top, 0, max(0, len(d.lines) - 1))
	d.left = max(d.left, 0)

	if !d.checked && SDL.GetTicks64() - d.edit_ms > 400 { doc_check(d) }

	SDL.RenderSetClipRect(rend, &SDL.Rect{ta.x, ta.y, ta.w, ta.h})
	sy, sx, ey, ex := sel_range(d)
	toks := make([]Tok, 4096, context.temp_allocator)
	for i in 0 ..< visible_lines + 1 {
		y := d.top + i
		if y >= len(d.lines) { break }
		py := ta.y + i32(i * LINE_H)
		line := d.lines[y][:]
		if y == d.err_line {
			SDL.SetRenderDrawColor(rend, 90, 36, 40, 255)
			SDL.RenderFillRect(rend, &SDL.Rect{ta.x, py, ta.w, LINE_H})
		} else if y == d.cy && !has_sel(d) {
			SDL.SetRenderDrawColor(rend, 40, 43, 54, 255)
			SDL.RenderFillRect(rend, &SDL.Rect{ta.x, py, ta.w, LINE_H})
		}
		// selection
		if has_sel(d) && y >= sy && y <= ey {
			a := y == sy ? visual_col(line, sx) : 0
			b := y == ey ? visual_col(line, ex) : visual_col(line, len(line)) + 1
			SDL.SetRenderDrawColor(rend, 62, 90, 140, 255)
			SDL.RenderFillRect(rend, &SDL.Rect{ta.x + i32((a - d.left) * CELL_W), py, i32((b - a) * CELL_W), LINE_H})
		}
		// text
		if len(line) <= len(toks) {
			for k in 0 ..< len(line) { toks[k] = .Normal }
			highlight(line, toks[:len(line)])
		}
		col := 0
		for k in 0 ..< len(line) {
			if line[k] & 0xC0 == 0x80 { continue }
			if col >= d.left && col < d.left + visible_cols + 1 && line[k] != ' ' {
				c := tok_colors[len(line) <= len(toks) ? toks[k] : .Normal]
				ui_glyph(&ed.ui, line[k], ta.x + i32((col - d.left) * CELL_W), py, {c[0], c[1], c[2], 255})
			}
			col += 1
		}
	}
	// cursor (blinks while idle)
	if ed.code_focus && (SDL.GetTicks64() / 500) % 2 == 0 && d.cy >= d.top && d.cy < d.top + visible_lines + 1 {
		col := visual_col(d.lines[d.cy][:], d.cx) - d.left
		SDL.SetRenderDrawColor(rend, 240, 240, 250, 255)
		SDL.RenderFillRect(rend, &SDL.Rect{ta.x + i32(col * CELL_W), ta.y + i32((d.cy - d.top) * LINE_H), 2, LINE_H})
	}
	SDL.RenderSetClipRect(rend, nil)

	// gutter
	SDL.SetRenderDrawColor(rend, 26, 28, 35, 255)
	SDL.RenderFillRect(rend, &SDL.Rect{r.x, r.y, GUTTER_W, ta.h})
	SDL.RenderSetClipRect(rend, &SDL.Rect{r.x, r.y, GUTTER_W, ta.h})
	for i in 0 ..< visible_lines + 1 {
		y := d.top + i
		if y >= len(d.lines) { break }
		c := y == d.err_line ? [4]u8{240, 100, 100, 255} : (y == d.cy ? [4]u8{200, 200, 210, 255} : [4]u8{100, 105, 120, 255})
		ui_text_mono(&ed.ui, r.x + 6, ta.y + i32(i * LINE_H), fmt.tprintf("%4d", y + 1), c)
	}
	SDL.RenderSetClipRect(rend, nil)

	// status bar
	bar := SDL.Rect{r.x, r.y + r.h - LINE_H - 4, r.w, LINE_H + 4}
	SDL.SetRenderDrawColor(rend, 24, 26, 32, 255)
	SDL.RenderFillRect(rend, &bar)
	SDL.RenderSetClipRect(rend, &bar)
	if d.err_msg != "" {
		ui_text_mono(&ed.ui, bar.x + 8, bar.y + 3, d.err_msg, {240, 110, 110, 255})
	} else {
		info := fmt.tprintf("%s%s   Ln %d, Col %d   Ctrl+S save  Ctrl+Z undo   syntax OK", d.path, d.dirty ? "*" : "", d.cy + 1, visual_col(d.lines[d.cy][:], d.cx) + 1)
		ui_text_mono(&ed.ui, bar.x + 8, bar.y + 3, info, {140, 150, 170, 255})
	}
	SDL.RenderSetClipRect(rend, nil)
}
