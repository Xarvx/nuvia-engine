package editor

import "core:fmt"
import "core:strings"
import "core:unicode/utf8"
import mu "vendor:microui"
import SDL "vendor:sdl2"
import "../engine"

// Integrated KScript editor: syntax highlighting, error markers (live parse), undo/redo,
// selection, clipboard, auto-indent. Text is stored as lines of bytes (UTF-8).

TAB_W    :: 4

Tok :: enum u8 { Normal, Keyword, String, Number, Comment, Builtin, Func, Type }

tok_colors := [Tok][3]u8{
	.Normal  = {212, 214, 222},
	.Keyword = {198, 120, 221},
	.String  = {152, 195, 121},
	.Number  = {209, 154, 102},
	.Comment = {118, 128, 146},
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
	err_line: int, // first error (gutter / status bar), -1 = none
	err_msg:  string,
	diags:    [dynamic]Diag,
	hover_px: [2]i32, // mouse position the hover timer is counting for
	hover_since: u64,
	edit_ms:  u64,
	checked:  bool,
	undo, redo: [dynamic]string,
	undo_cur, redo_cur: [dynamic]Cursor_State, // cursor / carets that go with each snapshot (parallel to undo / redo)
	snap_ms:  u64,
	reveal:   bool, // scroll to the cursor on next draw
	dragging: bool,
	sb_drag:  bool, // dragging the scrollbar thumb
	sb_off:   int,  // grab offset inside the thumb (px)
	carets:   [dynamic]Caret, // extra carets (Alt+click)
	batch:    bool,           // one undo step for a multi-caret edit
	stamp:    i64,            // when the file on disk was written (disk.odin)
}

// Cut / copy the selection to the clipboard.
script_clip :: proc(d: ^Doc, cut: bool) {
	if !has_sel(d) { return }
	SDL.SetClipboardText(clone_cstr(sel_text(d)))
	if cut { before_edit(d, true); doc_delete_sel(d) }
}

// Where the cursor, the selection and the extra carets were: saved with each undo step and restored with it.
Cursor_State :: struct { cx, cy, ax, ay: int, carets: [dynamic]Caret }

cursor_save :: proc(d: ^Doc) -> Cursor_State {
	return Cursor_State{d.cx, d.cy, d.ax, d.ay, slice_to_dyn(d.carets[:])}
}

slice_to_dyn :: proc(s: []Caret) -> [dynamic]Caret {
	out := make([dynamic]Caret, 0, len(s))
	append(&out, ..s)
	return out
}

cursor_restore :: proc(d: ^Doc, c: Cursor_State) {
	d.cy = clamp(c.cy, 0, len(d.lines) - 1)
	d.cx = clamp(c.cx, 0, len(d.lines[d.cy]))
	d.ay = clamp(c.ay, 0, len(d.lines) - 1)
	d.ax = clamp(c.ax, 0, len(d.lines[d.ay]))
	clear(&d.carets)
	for k in c.carets {
		if k.y >= 0 && k.y < len(d.lines) { append(&d.carets, Caret{k.x, k.y, k.want}) }
	}
	d.want_col = visual_col(d.lines[d.cy][:], d.cx)
}

// Code font metrics (Ctrl+wheel in the script editor changes them): the cell is the advance of the mono font.
cell_w:   int = 11
line_h:   int = 24
gutter_w: int = 76

// Ctrl+wheel in the script editor: the cell width (advance of the mono font) goes from 8 to 20 px.
code_zoom_to :: proc(adv: int) {
	cell_w = clamp(adv, 8, 20)
	line_h = int(f32(cell_w) * 2.18 + 0.5)
	gutter_w = cell_w * 7 - 1
	if ed.ui.renderer != nil { bake_fonts(&ed.ui) }
}

code_zoom :: proc(dir: int) {
	old := cell_w
	code_zoom_to(cell_w + dir)
	if cell_w != old { save_prefs(); set_status("Code size %d%%", cell_w * 100 / 11) }
}

KEYWORDS := []string{
	"extends", "var", "const", "func", "signal", "if", "elif", "else", "while", "for", "in", "return",
	"break", "continue", "pass", "and", "or", "not", "true", "false", "null", "self", "match",
}
TYPES := []string{
	"int", "float", "bool", "String", "Vec2", "Array", "Dict", "Callable", "Signal", "Color",
	"Node", "Node2D", "Sprite2D", "ColorRect", "Camera2D", "Label", "Shape2D", "Walker2D", "Zone2D", "AnimatedSprite2D", "TileMap", "TouchButton", "Joystick", "Node3D", "Mesh3D", "Camera3D", "Sun3D", "Lamp3D", "Sky3D", "Walker3D", "Zone3D", "Joint2D", "Joint3D", "Physics2D", "Physics3D", "Vec3", "Input", "Game", "Audio", "Save", "Flux", "Tween", "Locale", "Nuvia",
}
BUILTINS := []string{
	"print", "str", "len", "range", "abs", "sign", "min", "max", "clamp", "lerp", "toward", "snap", "wrap", "remap",
	"sqrt", "sin", "cos", "tan", "asin", "acos", "atan", "atan2", "floor", "ceil", "round", "pow", "exp", "log",
	"deg_to_rad", "rad_to_deg", "randf", "randi", "randf_range", "randi_range", "seed", "push_error", "assert", "typeof",
	"tr", "tr_n", "get_node", "get_parent", "add_child", "queue_free",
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
	d.stamp = engine.file_mtime(project_path(rel_path))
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
	clear(&d.carets)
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
	if engine.write_file_whole(project_path(d.path), transmute([]byte)text) {
		d.dirty = false
		d.stamp = engine.file_mtime(project_path(d.path))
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
	if d.batch { d.dirty, d.checked, d.edit_ms = true, false, now; return }
	if force || now - d.snap_ms > 600 || len(d.undo) == 0 {
		append(&d.undo, strings.clone(doc_text(d)))
		append(&d.undo_cur, cursor_save(d))
		if len(d.undo) > 200 { delete(d.undo[0]); ordered_remove(&d.undo, 0); delete(d.undo_cur[0].carets); ordered_remove(&d.undo_cur, 0) }
		for s in d.redo { delete(s) }
		clear(&d.redo)
		for c in d.redo_cur { delete(c.carets) }
		clear(&d.redo_cur)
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
	if !ctrl && backspace_pair(d) { return }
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
	if enter_between_pair(d) { return }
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
	append(&d.redo_cur, cursor_save(d))
	text := pop(&d.undo)
	cur := pop(&d.undo_cur)
	doc_set_text(d, text)
	cursor_restore(d, cur)
	delete(cur.carets)
	delete(text)
	d.dirty = true; d.checked = false; d.edit_ms = SDL.GetTicks64(); d.reveal = true
	d.snap_ms = 0
}

doc_redo :: proc(d: ^Doc) {
	if len(d.redo) == 0 { return }
	append(&d.undo, strings.clone(doc_text(d)))
	append(&d.undo_cur, cursor_save(d))
	text := pop(&d.redo)
	cur := pop(&d.redo_cur)
	doc_set_text(d, text)
	cursor_restore(d, cur)
	delete(cur.carets)
	delete(text)
	d.dirty = true; d.checked = false; d.edit_ms = SDL.GetTicks64(); d.reveal = true
	d.snap_ms = 0
}

// ---------------- input ----------------

// Returns true when the event was consumed.
doc_key_base :: proc(d: ^Doc, e: ^SDL.Event) -> bool {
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

doc_key :: proc(d: ^Doc, e: ^SDL.Event) -> bool {
	mod := e.key.keysym.mod
	ctrl := .LCTRL in mod || .RCTRL in mod
	shift := .LSHIFT in mod || .RSHIFT in mod
	alt := .LALT in mod || .RALT in mod
	sym := e.key.keysym.sym
	if ed.find.open && ed.find.focus != 0 && find_key(d, e) { return true }
	if ac_key(d, e) { return true }
	#partial switch sym {
	case .F: if ctrl { find_open_bar(d, false); return true }
	case .H: if ctrl { find_open_bar(d, true); return true }
	case .F3: find_next(d, !shift); return true
	case .ESCAPE:
		if len(d.carets) > 0 { clear(&d.carets); return true }
		if ed.find.open { find_close(); return true }
	case .SLASH, .KP_DIVIDE: if ctrl { toggle_comment(d); return true }
	case .D: if ctrl { duplicate_lines(d); return true }
	case .W: if ctrl { close_doc(doc_index(d)); return true }
	case .SPACE: if ctrl { ac_update(d, true); return true }
	case .UP:
		if ctrl && alt { add_caret_vertical(d, -1); return true }
		if alt && shift { duplicate_lines(d); d.cy -= 1; d.ay -= 1; return true }
		if alt { move_lines(d, -1); return true }
	case .DOWN:
		if ctrl && alt { add_caret_vertical(d, 1); return true }
		if alt && shift { duplicate_lines(d); return true }
		if alt { move_lines(d, 1); return true }
	case .K: if ctrl && shift { delete_lines(d); return true }
	case .L: if ctrl { select_line(d); return true }
	case .RETURN, .KP_ENTER: if ctrl { new_line_below(d, shift); return true }
	case .RIGHTBRACKET: if ctrl { indent_lines(d, false); return true }
	case .LEFTBRACKET: if ctrl { indent_lines(d, true); return true }
	case .TAB:
		if ctrl && len(ed.docs) > 1 {
			i := doc_index(d)
			switch_doc(ed.docs[(i + (shift ? len(ed.docs) - 1 : 1)) % len(ed.docs)])
			return true
		}
	case .S: if ctrl { save_all_docs(); return true }
	}
	if len(d.carets) > 0 && multi_key(d, e) { return true }
	r := doc_key_base(d, e)
	if sym == .BACKSPACE || sym == .DELETE { if ed.ac.open { ac_update(d) } }
	return r
}

doc_text_input :: proc(d: ^Doc, text: string) {
	if ed.find.open && ed.find.focus != 0 { find_text_input(d, text); return }
	if len(d.carets) > 0 { multi_insert_text(d, text) } else { insert_typed(d, text) }
	if len(text) == 1 && (is_ident_char(text[0]) || text[0] == '.' || text[0] == '"' || text[0] == '\'' || (ed.ac.open && ed.ac.arg)) { ac_update(d) } else { ac_close() }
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
	doc_diagnose(d)
}

// ---------------- documentation lookup ----------------

// "## text" lines directly above a declaration (func / var / const / signal) become its hover documentation:
//   ## Moves the player.
//   ## Usage: move(Vec2(1, 0))
//   func move(dir):
user_doc_for :: proc(d: ^Doc, word: string) -> (e: Doc_Entry, ok: bool) {
	for l, i in d.lines {
		line := strings.trim_space(string(l[:]))
		decl := ""
		for kw in ([]string{"func ", "var ", "const ", "signal "}) {
			if strings.has_prefix(line, kw) {
				rest := strings.trim_space(line[len(kw):])
				n := 0
				for n < len(rest) && is_ident_char(rest[n]) { n += 1 }
				if rest[:n] == word { decl = line }
			}
		}
		if decl == "" { continue }
		first := i
		for first > 0 && strings.has_prefix(strings.trim_space(string(d.lines[first - 1][:])), "##") { first -= 1 }
		desc := make([dynamic]string, context.temp_allocator)
		ex := make([dynamic]string, context.temp_allocator)
		in_ex := false
		for k in first ..< i {
			t := strings.trim_space(string(d.lines[k][:]))[2:]
			t = strings.trim_prefix(t, " ")
			low := strings.to_lower(t, context.temp_allocator)
			for tag in ([]string{"uso:", "usage:", "ejemplo:", "example:"}) {
				if strings.has_prefix(low, tag) { in_ex = true; t = strings.trim_space(t[len(tag):]) }
			}
			if in_ex {
				t = strings.trim_space(t)
				if strings.has_prefix(t, "{") && strings.has_suffix(t, "}") { t = strings.trim_space(t[1:len(t) - 1]) } // {example} placeholder braces
				if t != "" { append(&ex, t) }
			} else { append(&desc, t) }
		}
		e.name = word
		e.sig = strings.trim_suffix(decl, ":")
		e.desc = strings.join(desc[:], "\n", context.temp_allocator)
		e.desc, _ = strings.replace_all(e.desc, "\\n", "\n", context.temp_allocator)
		e.example = strings.join(ex[:], "\n", context.temp_allocator)
		return e, true
	}
	return
}

word_bounds :: proc(line: []u8, bx: int) -> (s, e: int) {
	if bx < 0 || bx >= len(line) || !is_ident_char(line[bx]) { return 0, 0 }
	s, e = bx, bx
	for s > 0 && is_ident_char(line[s - 1]) { s -= 1 }
	for e < len(line) && is_ident_char(line[e]) { e += 1 }
	return
}

// The card to show for the text under (line, byte column), if any.
card_at :: proc(d: ^Doc, y, bx: int) -> (c: Card, ok: bool) {
	for dg in d.diags {
		if dg.line != y { continue }
		line_len := len(d.lines[y])
		c0, c1 := dg.col0, dg.col1
		if c1 <= c0 { c0, c1 = indent_of(d.lines[y][:]), line_len }
		if bx >= c0 && bx < max(c1, c0 + 1) {
			badge := C_ERR
			label := T("Error")
			if dg.sev == .Warning { badge, label = C_WARN, T("Warning") } else if dg.sev == .Info { badge, label = C_ACCENT, T("Note") }
			return Card{icon = label, badge = badge, desc = dg.msg, hint = dg.hint}, true
		}
	}
	line := d.lines[y][:]
	s, e := word_bounds(line, bx)
	if s == e { return }
	word := string(line[s:e])
	if s > 0 && line[s - 1] == '.' { // method / property: Receiver.word
		rs := s - 1
		re := rs
		for rs > 0 && is_ident_char(line[rs - 1]) { rs -= 1 }
		recv := string(line[rs:re])
		if ent, found := doc_lookup(word, recv); found { return Card{sig = ent.sig, desc = ent.desc, example = ent.example}, true }
	}
	if ent, found := user_doc_for(d, word); found && (ent.desc != "" || ent.example != "") {
		return Card{sig = ent.sig, desc = ent.desc, example = ent.example}, true
	}
	if ent, found := doc_lookup(word, ""); found { return Card{sig = ent.sig, desc = ent.desc, example = ent.example}, true }
	return
}

// ---------------- mouse + draw ----------------

code_rect :: proc() -> mu.Rect {
	if len(ed.docs) == 0 { return ed.viewport }
	v := ed.viewport
	return {v.x, v.y + DOC_TAB_H, v.w, v.h - DOC_TAB_H}
}

text_area :: proc(r: mu.Rect) -> mu.Rect { return {r.x + i32(gutter_w), r.y, r.w - i32(gutter_w), r.h - i32(line_h) - 4} }

doc_pos_from_mouse :: proc(d: ^Doc, r: mu.Rect, mx, my: i32) -> (x, y: int) {
	ta := text_area(r)
	y = clamp(d.top + int(my - ta.y) / line_h, 0, len(d.lines) - 1)
	col := max(0, (int(mx - ta.x) + cell_w / 2) / cell_w + d.left)
	x = byte_at_col(d.lines[y][:], col)
	return
}

SB_W :: 12

// Vertical scrollbar geometry: track rect and thumb (y, h) for the current scroll position.
code_sb :: proc(d: ^Doc, ta: mu.Rect) -> (track: SDL.Rect, ty, th: i32) {
	track = SDL.Rect{ta.x + ta.w - SB_W, ta.y, SB_W, ta.h}
	vis := max(1, int(ta.h) / line_h)
	total := len(d.lines) + vis - 1
	th = max(28, i32(int(ta.h) * vis / max(total, 1)))
	th = min(th, ta.h)
	span := int(ta.h - th)
	ty = ta.y + i32(span * d.top / max(1, len(d.lines) - 1))
	return
}

// Selects the word under (x, y) (double click) or the whole line (triple click).
select_word_at :: proc(d: ^Doc, x, y: int) {
	line := d.lines[y][:]
	a, b := x, x
	if x < len(line) && is_word_byte(line[x]) || x > 0 && x <= len(line) && is_word_byte(line[x - 1]) {
		if a > 0 && (a >= len(line) || !is_word_byte(line[a])) { a -= 1; b = a }
		for a > 0 && is_word_byte(line[a - 1]) { a -= 1 }
		for b < len(line) && is_word_byte(line[b]) { b += 1 }
	} else if x < len(line) { b = x + 1 }
	d.ay, d.ax, d.cy, d.cx = y, a, y, b
	d.reveal = true
}

select_line_at :: proc(d: ^Doc, y: int) {
	d.ay, d.ax = y, 0
	if y + 1 < len(d.lines) { d.cy, d.cx = y + 1, 0 } else { d.cy, d.cx = y, len(d.lines[y]) }
}

code_mouse :: proc(d: ^Doc, over: bool, mx, my: i32) {
	@(static) prev_left: bool
	@(static) last_ms: u64
	@(static) last_pos: [2]i32
	@(static) clicks: int
	@(static) prev_right: bool
	buttons := mouse_state(nil, nil)
	left := buttons & u32(SDL.BUTTON_LMASK) != 0
	right := buttons & u32(SDL.BUTTON_RMASK) != 0
	r := code_rect()
	ta := text_area(r)
	if ed.rclick && over && point_in(ta, ed.rclick_pos.x, ed.rclick_pos.y) { // right click: context menu (the cursor goes there unless it is inside the selection)
		x, y := doc_pos_from_mouse(d, r, ed.rclick_pos.x, ed.rclick_pos.y)
		inside := false
		if has_sel(d) {
			sy, sx, ey, ex := sel_range(d)
			inside = (y > sy || (y == sy && x >= sx)) && (y < ey || (y == ey && x <= ex))
		}
		if !inside { clear(&d.carets); place_cursor(d, x, y, false) }
		ed.code_focus = true
		ac_close()
		mn.kind, mn.node, mn.want, mn.claimed = .Script, nil, true, true
	}
	prev_right = right
	_ = prev_right
	track, ty, th := code_sb(d, ta)
	if left && !prev_left && over && len(d.lines) > 1 && point_in_sdl(track, mx, my) && !code_overlay_click(d, ta, mx, my) {
		if my >= ty && my < ty + th { d.sb_off = int(my - ty) } else { // click on the track: centre the thumb there
			d.sb_off = int(th / 2)
			d.top = clamp(int(my - ta.y) - d.sb_off, 0, int(ta.h - th)) * max(1, len(d.lines) - 1) / max(1, int(ta.h - th))
		}
		d.sb_drag = true
	} else if left && !prev_left && over && code_overlay_click(d, ta, mx, my) {
		ed.code_focus = true // clicked a tab, the find bar or the completion list
	} else if left && !prev_left && over && mx >= r.x && mx < r.x + i32(gutter_w) && my >= ta.y && my < ta.y + ta.h {
		dbg_toggle(d.path, d.top + int(my - ta.y) / line_h) // click on the gutter: breakpoint
	} else if left && !prev_left {
		if over && point_in(ta, mx, my) {
			ed.code_focus = true
			ed.find.focus = 0
			ac_close()
			d.dragging = true
			x, y := doc_pos_from_mouse(d, r, mx, my)
			now := SDL.GetTicks64()
			if now - last_ms < 400 && abs(mx - last_pos.x) < 5 && abs(my - last_pos.y) < 5 { clicks += 1 } else { clicks = 1 }
			last_ms, last_pos = now, {mx, my}
			if ed.click_alt || SDL.GetModState() & {.LALT, .RALT} != {} { // Alt+click: one more caret
				add_caret(d, x, y)
				d.dragging = false
				clicks = 1
			} else if clicks == 2 {
				clear(&d.carets)
				select_word_at(d, x, y)
				d.dragging = false // dragging after the double click would shrink the word to the mouse position
			} else if clicks >= 3 {
				clear(&d.carets)
				select_line_at(d, y)
				d.dragging = false
			} else {
				clear(&d.carets)
				place_cursor(d, x, y, SDL.GetModState() & {.LSHIFT, .RSHIFT} != {})
				d.want_col = visual_col(d.lines[d.cy][:], d.cx)
			}
		} else if !(over && point_in(r, mx, my)) {
			ed.code_focus = false
		}
	}
	if d.sb_drag {
		if left && th < ta.h {
			d.top = clamp(int(my - ta.y) - d.sb_off, 0, int(ta.h - th)) * max(1, len(d.lines) - 1) / max(1, int(ta.h - th))
		} else { d.sb_drag = false }
	}
	if d.dragging && !d.sb_drag {
		if left {
			x, y := doc_pos_from_mouse(d, r, mx, my)
			place_cursor(d, x, y, true)
		} else { d.dragging = false }
	}
	prev_left = left
}

code_overlay_click :: proc(d: ^Doc, ta_mu: mu.Rect, mx, my: i32) -> bool {
	ta := SDL.Rect{ta_mu.x, ta_mu.y, ta_mu.w, ta_mu.h}
	if len(ed.docs) > 0 && my >= ed.viewport.y && my < ed.viewport.y + DOC_TAB_H {
		for c in doc_tab_cells() {
			if point_in_sdl(c.close, mx, my) { close_doc(doc_index(c.doc)); return true }
			if point_in_sdl(c.r, mx, my) { switch_doc(c.doc); return true }
		}
		return true
	}
	if ac_mouse(d, ta, mx, my) { return true }
	if find_mouse(d, ta, mx, my) { return true }
	return false
}

code_scroll :: proc(d: ^Doc, dy: i32) {
	if SDL.GetModState() & {.LSHIFT, .RSHIFT} != {} { d.left = max(0, d.left - int(dy) * 6); return }
	d.top = clamp(d.top - int(dy) * 3, 0, max(0, len(d.lines) - 1))
}

draw_code :: proc() {
	d := ed.doc
	r := code_rect()
	rend := engine.g.renderer
	ui := &ed.ui
	fill_rect(rend, ed.viewport.x, ed.viewport.y, ed.viewport.w, ed.viewport.h, C_BG_DEEP)
	if len(ed.docs) > 0 {
		tmx, tmy: i32
		mouse_state(&tmx, &tmy)
		draw_doc_tabs(tmx, tmy)
	}
	if d == nil {
		draw_text(ui, .Sans, r.x + 24, r.y + 24, T("Open a script from Files or the Inspector (Script > Edit)."), C_TEXT_DIM)
		return
	}
	ta := text_area(r)
	visible_lines := int(ta.h) / line_h
	visible_cols := int(ta.w) / cell_w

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

	// diagnostics run once the user has been quiet for a while (not on every keystroke)
	if !d.checked && SDL.GetTicks64() - d.edit_ms > DIAG_DELAY_MS { doc_check(d) }

	SDL.RenderSetClipRect(rend, &SDL.Rect{ta.x, ta.y, ta.w, ta.h})
	sy, sx, ey, ex := sel_range(d)
	toks := make([]Tok, 4096, context.temp_allocator)
	for i in 0 ..< visible_lines + 1 {
		y := d.top + i
		if y >= len(d.lines) { break }
		py := ta.y + i32(i * line_h)
		line := d.lines[y][:]
		if y == d.cy && !has_sel(d) { fill_rect(rend, ta.x, py, ta.w, i32(line_h), {26, 29, 38, 255}) }
		// selection
		if has_sel(d) && y >= sy && y <= ey {
			a := y == sy ? visual_col(line, sx) : 0
			b := y == ey ? visual_col(line, ex) : visual_col(line, len(line)) + 1
			fill_rect(rend, ta.x + i32((a - d.left) * cell_w), py, i32((b - a) * cell_w), i32(line_h), {50, 76, 128, 255})
		}
		for k in 1 ..< indent_of(line) / TAB_W + 1 { // indent guides
			gx := ta.x + i32((k * TAB_W - d.left) * cell_w)
			if k * TAB_W <= indent_of(line) && gx >= ta.x { fill_rect(rend, gx, py, 1, i32(line_h), {44, 49, 63, 255}) }
		}
		draw_find_marks(d, line, py, SDL.Rect{ta.x, ta.y, ta.w, ta.h})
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
				r, _ := utf8.decode_rune(line[k:])
				ui_glyph_rune(ui, r, ta.x + i32((col - d.left) * cell_w), py, {c[0], c[1], c[2], 255})
			}
			col += 1
		}
		// squiggles under diagnostics
		for dg in d.diags {
			if dg.line != y { continue }
			c0, c1 := dg.col0, dg.col1
			if c1 <= c0 { c0, c1 = indent_of(line), len(line) }
			if c1 <= c0 { c1 = c0 + 1 }
			x0 := ta.x + i32((visual_col(line, c0) - d.left) * cell_w)
			x1 := ta.x + i32((visual_col(line, min(c1, len(line))) - d.left) * cell_w)
			if x1 <= x0 { x1 = x0 + i32(cell_w) }
			sc := dg.sev == .Error ? C_ERR : (dg.sev == .Warning ? C_WARN : C_ACCENT)
			for x := x0; x < x1; x += 2 {
				fill_rect(rend, x, py + i32(line_h) - 3 + ((x - x0) / 2 % 2), 2, 1, sc)
			}
		}
	}
	draw_bracket_marks(d, SDL.Rect{ta.x, ta.y, ta.w, ta.h}, visible_lines)
	SDL.RenderSetClipRect(rend, nil)
	if len(d.lines) > visible_lines {
		track, ty, th := code_sb(d, ta)
		smx, smy: i32
		mouse_state(&smx, &smy)
		hot := d.sb_drag || point_in_sdl(track, smx, smy)
		fill_rect(rend, track.x, track.y, track.w, track.h, hot ? C_BG : C_BG_DEEP)
		for dg in d.diags { // error / warning ticks on the track
			if dg.sev == .Info { continue }
			my := track.y + i32(int(track.h) * dg.line / max(1, len(d.lines)))
			fill_rect(rend, track.x, my, track.w, 3, dg.sev == .Error ? C_ERR : C_WARN)
		}
		fill_rect(rend, track.x + 2, ty, track.w - 4, th, hot ? {104, 112, 140, 255} : {64, 70, 92, 255})
	}
	SDL.RenderSetClipRect(rend, &SDL.Rect{ta.x, ta.y, ta.w, ta.h})
	// cursor (blinks while idle)
	if ed.code_focus && (SDL.GetTicks64() / 500) % 2 == 0 && d.cy >= d.top && d.cy < d.top + visible_lines + 1 {
		col := visual_col(d.lines[d.cy][:], d.cx) - d.left
		fill_rect(rend, ta.x + i32(col * cell_w), ta.y + i32((d.cy - d.top) * line_h), 2, i32(line_h), {240, 242, 250, 255})
	}
	if ed.code_focus && (SDL.GetTicks64() / 500) % 2 == 0 {
		for c in d.carets {
			if c.y < d.top || c.y >= d.top + visible_lines + 1 || c.y >= len(d.lines) { continue }
			col := visual_col(d.lines[c.y][:], c.x) - d.left
			fill_rect(rend, ta.x + i32(col * cell_w), ta.y + i32((c.y - d.top) * line_h), 2, i32(line_h), {240, 242, 250, 255})
		}
	}
	SDL.RenderSetClipRect(rend, nil)

	// gutter
	fill_rect(rend, r.x, r.y, i32(gutter_w), ta.h, {21, 23, 30, 255})
	SDL.RenderSetClipRect(rend, &SDL.Rect{r.x, r.y, i32(gutter_w), ta.h})
	for i in 0 ..< visible_lines + 1 {
		y := d.top + i
		if y >= len(d.lines) { break }
		sev := -1
		for dg in d.diags { if dg.line == y { sev = sev < 0 ? int(dg.sev) : min(sev, int(dg.sev)) } }
		c := y == d.cy ? C_TEXT : [4]u8{92, 99, 116, 255}
		if dbg_has(d.path, y) { fill_round(rend, r.x + i32(gutter_w) - 14, ta.y + i32(i * line_h) + (i32(line_h) - 10) / 2, 10, 10, 5, {226, 70, 70, 255}) }
		if sev >= 0 {
			ic := sev == 0 ? IC_ERROR : (sev == 1 ? IC_WARNING : IC_INFO)
			ccol := sev == 0 ? C_ERR : (sev == 1 ? C_WARN : C_ACCENT)
			draw_icon(rend, ic, {r.x + 4, ta.y + i32(i * line_h) + 2, 14, 14}, ccol)
		}
		num := fmt.tprintf("%4d", y + 1)
		ui_text_mono(ui, r.x + 20, ta.y + i32(i * line_h), num, c)
	}
	SDL.RenderSetClipRect(rend, nil)
	if dbg.paused && dbg.path == d.path && dbg.line >= d.top && dbg.line <= d.top + visible_lines { // the line the game is stopped at
		fill_rect(rend, r.x, ta.y + i32((dbg.line - d.top) * line_h), r.w, i32(line_h), {232, 188, 80, 50})
	}

	draw_autocomplete(d, SDL.Rect{ta.x, ta.y, ta.w, ta.h})
	draw_find_bar(d, SDL.Rect{ta.x, ta.y, ta.w, ta.h})

	// status bar
	bar := SDL.Rect{r.x, r.y + r.h - i32(line_h) - 4, r.w, i32(line_h) + 4}
	fill_rect(rend, bar.x, bar.y, bar.w, bar.h, C_BG_RAISED)
	fill_rect(rend, bar.x, bar.y, bar.w, 1, C_BORDER)
	SDL.RenderSetClipRect(rend, &bar)
	errs, warns := 0, 0
	for dg in d.diags { if dg.sev == .Error { errs += 1 } else if dg.sev == .Warning { warns += 1 } }
	x := bar.x + 10
	pending := !d.checked
	if errs > 0 || warns > 0 {
		draw_icon(rend, IC_ERROR, {x, bar.y + 4, 14, 14}, errs > 0 ? C_ERR : C_BG_RAISED)
		x += 16 + draw_text(ui, .Small, x + 16, bar.y + 5, fmt.tprintf("%d", errs), errs > 0 ? C_ERR : C_TEXT_DIM) + 8
		draw_icon(rend, IC_WARNING, {x, bar.y + 4, 14, 14}, warns > 0 ? C_WARN : C_TEXT_DIM)
		x += 16 + draw_text(ui, .Small, x + 16, bar.y + 5, fmt.tprintf("%d", warns), warns > 0 ? C_WARN : C_TEXT_DIM) + 14
	} else {
		draw_icon(rend, IC_CHECK_OK, {x, bar.y + 4, 14, 14}, pending ? C_TEXT_DIM : C_OK)
		x += 20
		x += draw_text(ui, .Small, x, bar.y + 5, pending ? T("checking soon...") : T("No problems"), pending ? C_TEXT_DIM : C_OK) + 14
	}
	info := fmt.tprintf("%s%s    Ln %d, Col %d", d.path, d.dirty ? " *" : "", d.cy + 1, visual_col(d.lines[d.cy][:], d.cx) + 1)
	if errs + warns > 0 && d.err_msg != "" { info = d.err_msg }
	draw_text(ui, .Small, x, bar.y + 5, info, errs > 0 ? C_TEXT : C_TEXT_DIM)
	SDL.RenderSetClipRect(rend, nil)

	// hover documentation: rest the pointer on a name (or an underline) for a moment
	mx, my: i32
	mouse_state(&mx, &my)
	if point_in(ta, mx, my) && ed.ui.ctx.hover_root == nil {
		ed.cursor = .IBeam
		if abs(mx - d.hover_px.x) > 2 || abs(my - d.hover_px.y) > 2 { d.hover_px, d.hover_since = {mx, my}, SDL.GetTicks64() }
		if SDL.GetTicks64() - d.hover_since > 550 {
			y := clamp(d.top + int(my - ta.y) / line_h, 0, len(d.lines) - 1)
			col := int(mx - ta.x) / cell_w + d.left
			bx := byte_at_col(d.lines[y][:], col)
			if col < visual_col(d.lines[y][:], len(d.lines[y])) + 1 {
				if card, ok := card_at(d, y, bx); ok {
					ed.card, ed.card_on = card, true
					ed.card_pos = {mx + 12, my + 20}
				}
			}
		}
	} else { d.hover_since = SDL.GetTicks64() }
}
