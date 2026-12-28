package editor

import "core:math"
import "core:strings"
import "../engine"
import "core:text/edit"
import "core:unicode/utf8"
import mu "vendor:microui"
import SDL "vendor:sdl2"

// SDL2 backend for microui (immediate-mode UI used by the editor), plus the editor's look:
// TrueType fonts (IBM Plex, SIL OFL, embedded), rounded frames, vector icons drawn with triangles, and
// tooltip / documentation cards drawn in an overlay pass after the UI.

FONT_SANS_DATA :: #load("fonts/IBMPlexSans-Regular.ttf")
FONT_BOLD_DATA :: #load("fonts/IBMPlexSans-SemiBold.ttf")
FONT_MONO_DATA :: #load("fonts/JetBrainsMono-Regular.ttf")
FONT_MONO_MEDIUM_DATA :: #load("fonts/JetBrainsMono-Medium.ttf")

Font_Id :: enum { Sans, Bold, Mono, Small, Large, Secret } // Secret: every letter is a dot

UI :: struct {
	ctx:      mu.Context,
	renderer: ^SDL.Renderer,
	scale:    f32, // UI scale: logical units -> physical pixels (renderer scale; fonts are baked at size * scale)
	want:     f32, // what the user asked for (the effective scale is clamped to what fits the window)
	least:    f32, // and never less than this
	fonts:    [Font_Id]UI_Font,
	// tooltips: a widget reports "I am hovered" each frame; after a short delay the text is shown
	tip_id:    mu.Id,
	tip_since: u64,
	tip_text:  string,
	tip_file:  string, // a picture of the project, that is seen instead (preview.odin)
	tip_rect:  mu.Rect,
	tip_seen:  bool,
	told:      proc(text: string, r: mu.Rect), // what is written, and where: for the tests (hand.odin)
	pictures:  [dynamic]Picture, // of this frame
}

// microui only knows icons: from this number on, they are the pictures of this frame.
@(private = "file") PICTURES :: 1 << 16
Picture :: struct { handle: ^SDL.Texture, part: SDL.Rect }

ui_picture :: proc(ctx: ^mu.Context, handle: ^SDL.Texture, part: SDL.Rect, r: mu.Rect, alpha: u8 = 255) {
	append(&ed.ui.pictures, Picture{handle, part})
	mu.draw_icon(ctx, mu.Icon(PICTURES + len(ed.ui.pictures) - 1), r, {255, 255, 255, alpha})
}

ui_font :: proc(ui: ^UI, id: Font_Id) -> ^UI_Font { return &ui.fonts[id] }

// ---------------- palette ----------------
// As they are on a dark background, with blue: what is seen says `paint` (look.odin).

C_BG        :: [4]u8{24, 26, 33, 255}   // panels
C_BG_DEEP   :: [4]u8{18, 20, 26, 255}   // inputs, code area
C_BG_RAISED :: [4]u8{32, 35, 44, 255}   // headers, bars
C_BORDER    :: [4]u8{46, 50, 62, 255}
C_EDGE      :: [4]u8{74, 82, 102, 255} // of menus and windows
C_OVER      :: [4]u8{40, 45, 58, 255}   // the row under the pointer
C_TEXT      :: [4]u8{228, 232, 242, 255}
C_TEXT_DIM  :: [4]u8{160, 168, 186, 255}
C_ACCENT    :: [4]u8{88, 145, 255, 255}
C_ACCENT_BG :: [4]u8{44, 66, 112, 255}  // behind what is chosen
C_ACCENT_LIT :: [4]u8{150, 190, 255, 255} // letters and icons of what is on
C_LINK      :: [4]u8{130, 180, 255, 255} // it goes to another place, or it is another one than it was
C_ALSO      :: [4]u8{36, 52, 84, 255}   // chosen too, but not the last one
C_SELECTED  :: [4]u8{50, 76, 128, 255}  // behind chosen letters
C_OK        :: [4]u8{98, 200, 130, 255}
C_WARN      :: [4]u8{232, 188, 80, 255}
C_ERR       :: [4]u8{238, 98, 98, 255}

mu_col :: proc(c: [4]u8) -> mu.Color { return transmute(mu.Color)paint(c) }

// ---------------- init ----------------

CODE_GLYPH_SCALE :: 1.07

fonts_set :: proc(ui: ^UI) {
	set :: proc(ui: ^UI, id: Font_Id, data: []byte, high: int, thick: f32) { font_set(&ui.fonts[id], data, f32(high) * ui.scale, ui.scale, thick, 0) }
	// On a dark background letters look thin: a power below 1 makes them heavier. On a light one they look as they are.
	light := prefs.theme == int(Theme.Light)
	thick: f32 = light ? 0.9 : 0.62
	set(ui, .Sans, FONT_SANS_DATA, prefs.letters, thick)
	set(ui, .Bold, FONT_BOLD_DATA, prefs.letters, thick)
	set(ui, .Small, FONT_SANS_DATA, prefs.letters - 2, thick)
	set(ui, .Large, FONT_BOLD_DATA, prefs.letters * 26 / LETTERS, thick)
	set(ui, .Secret, FONT_SANS_DATA, prefs.letters, thick)
	// The one of the code is a bit larger than its cells ask for, and heavier: letters are closer to each other and read better.
	font_set(&ui.fonts[.Mono], prefs.code_weight == 1 ? FONT_MONO_MEDIUM_DATA : FONT_MONO_DATA, f32(cell_w) / 0.6 * CODE_GLYPH_SCALE * ui.scale, ui.scale, light ? 0.75 : 0.5, f32(cell_w) * ui.scale)
	ui.fonts[.Secret].secret = true
	SDL.RenderSetScale(ui.renderer, ui.scale, ui.scale)
}

// Effective scale for a window of this physical size: what the user wants, but never so big that the panels
// (about 1000 x 620 logical units) stop fitting. Quantised to 5 % steps so that resizing does not draw every letter again all the time.
ui_apply_scale :: proc(ui: ^UI, phys_w, phys_h: i32) {
	eff := min(ui.want, f32(phys_w) / 1000, f32(phys_h) / 620)
	eff = max(math.floor(eff * 20) / 20, 1)
	if abs(eff - ui.scale) > 0.001 {
		ui.scale = eff
		fonts_set(ui)
	}
}

UI_SCALES := [?]f32{1, 1.1, 1.25, 1.5, 1.75, 2}

ui_size_set :: proc(which: int) {
	prefs.size = clamp(which, 0, len(UI_SCALES) - 1)
	size_changed()
	save_prefs()
	set_status("UI scale %d%%", int(ed.ui.want * 100 + 0.5))
}

size_changed :: proc() { ed.ui.want = max(UI_SCALES[prefs.size], ed.ui.least) }

// Mouse position in UI (logical) units; `nil` outputs are allowed like SDL's.
mouse_state :: proc(x, y: ^i32) -> u32 {
	px, py: i32
	b: u32
	if hand_drives() { px, py, b = hand_mouse() } else { b = SDL.GetMouseState(&px, &py) }
	if ed.lmb_latch { b |= u32(SDL.BUTTON_LMASK) } // a click shorter than a frame still counts for one frame
	s := max(ed.ui.scale, 1)
	if x != nil { x^ = i32(f32(px) / s) }
	if y != nil { y^ = i32(f32(py) / s) }
	return b
}

// Window size in UI units.
window_size :: proc(w, h: ^i32) {
	pw, ph: i32
	SDL.GetWindowSize(engine.g.window, &pw, &ph)
	ui_apply_scale(&ed.ui, pw, ph)
	s := ed.ui.scale
	w^, h^ = i32(f32(pw) / s), i32(f32(ph) / s)
}

@(private = "file") the_ui: ^UI // the microui callbacks have no user pointer

ui_init :: proc(ui: ^UI, renderer: ^SDL.Renderer) {
	the_ui = ui
	ui.renderer = renderer
	mu.init(&ui.ctx,
		set_clipboard = proc(_: rawptr, text: string) -> bool { box_copy(text); return true },
		get_clipboard = proc(_: rawptr) -> (string, bool) { return box_paste(), true },
	)
	// the text-edit state needs allocators for its undo history (nil allocators crash on the 2nd keystroke)
	edit.init(&ui.ctx.textbox_state, context.allocator, context.allocator)

	if ui.scale < 0.5 { ui.scale = 1 }
	if ui.want < 0.5 { ui.want = ui.scale }
	fonts_set(ui)
	icons_init(renderer)
	SDL.SetHint(SDL.HINT_MOUSE_DOUBLE_CLICK_RADIUS, "8") // by default a finger's: 32 pixels

	ctx := &ui.ctx
	ctx.style.font = mu.Font(&ui.fonts[.Sans])
	ctx.text_width = proc(font: mu.Font, str: string) -> i32 { return text_width(the_ui, (^UI_Font)(font), str) }
	ctx.text_height = proc(font: mu.Font) -> i32 { return (^UI_Font)(font).height }
	ctx.draw_frame = draw_frame

	style_set(ctx.style)

	// the SDL renderer draws in the editor window: smooth scaling off, alpha blending on
	SDL.SetRenderDrawBlendMode(renderer, .BLEND)
}

style_set :: proc(st: ^mu.Style) {
	st.size = {72, tall(20)}
	st.padding = 6
	st.spacing = 5
	st.indent = 16
	st.title_height = tall(28)
	st.scrollbar_size = 9
	st.thumb_size = 9
	st.colors[.TEXT]         = mu_col(C_TEXT)
	st.colors[.BORDER]       = mu_col(C_BORDER)
	st.colors[.WINDOW_BG]     = mu_col(C_BG)
	st.colors[.TITLE_BG]      = mu_col(C_BG_RAISED)
	st.colors[.TITLE_TEXT]    = mu_col({150, 158, 178, 255})
	st.colors[.PANEL_BG]      = mu_col(C_BG)
	st.colors[.SELECTION_BG]  = mu_col(C_ACCENT_BG)
	st.colors[.BUTTON]       = mu_col({45, 50, 63, 255})
	st.colors[.BUTTON_HOVER]  = mu_col({58, 65, 82, 255})
	st.colors[.BUTTON_FOCUS]  = mu_col({70, 79, 101, 255})
	st.colors[.BASE]         = mu_col(C_BG_DEEP)
	st.colors[.BASE_HOVER]    = mu_col({26, 29, 37, 255})
	st.colors[.BASE_FOCUS]    = mu_col({30, 34, 44, 255})
	st.colors[.SCROLL_BASE]   = mu_col({20, 22, 28, 255})
	st.colors[.SCROLL_THUMB]  = mu_col({62, 68, 86, 255})
}

// Is this click the second one of a double click on the same thing? The system says how fast they have to be.
clicked_twice :: proc(what: uintptr) -> bool {
	same := ed.clicked_on == what
	ed.clicked_on = what
	return same && ed.clicks == 2
}

clipboard_put :: proc(text: string) {
	if hand_drives() { hand_copies(text) } else { SDL.SetClipboardText(strings.clone_to_cstring(text, context.temp_allocator)) }
}

// What was copied, here or in another program: "" = nothing that can be read.
clipboard :: proc() -> string {
	if hand_drives() { return strings.clone(hand_copied(), context.temp_allocator) }
	t := SDL.GetClipboardText()
	if t == nil { return "" }
	defer SDL.free(rawptr(t))
	s, _ := strings.remove_all(string(t), "\r", context.temp_allocator)
	return raw_data(s) == raw_data(string(t)) ? strings.clone(s, context.temp_allocator) : s
}

// ---------------- text ----------------

text_width :: proc(ui: ^UI, f: ^UI_Font, s: string) -> i32 {
	w: f32
	for r in s { w += letter_of(f, r).width }
	return i32(math.ceil(w / ui.scale))
}

// As much of a line as fits in a width: when that is not all of it, with three dots at the end.
fit_text :: proc(font: mu.Font, s: string, w: i32) -> string {
	f, room := (^UI_Font)(font), f32(w) * the_ui.scale
	dots := 3 * letter_of(f, '.').width
	x: f32
	cut := 0
	for r, i in s {
		if x + dots <= room { cut = i }
		x += letter_of(f, r).width
		if x > room { return strings.concatenate({s[:cut], "..."}, context.temp_allocator) }
	}
	return s
}

// Draws `s` with its top-left corner at (x, y) (UI units).
draw_text :: proc(ui: ^UI, id: Font_Id, x, y: i32, s: string, c: [4]u8) -> i32 { return text_put(ui, id, x, y, s, paint(c)) }

// With that colour, whatever the editor looks like. Letters go to whole pixels of the screen.
text_put :: proc(ui: ^UI, id: Font_Id, x, y: i32, s: string, c: [4]u8) -> i32 {
	f := &ui.fonts[id]
	pen, base := f32(x) * ui.scale, f32(y) * ui.scale + math.round(f.ascent)
	sheet: ^SDL.Texture
	for r in s {
		l := letter_of(f, r)
		if l.sheet != nil {
			if l.sheet != sheet { sheet = l.sheet; sheet_color(sheet, c) }
			letter_put(ui, l, {math.round(pen + l.from.x), math.round(base + l.from.y)})
		}
		pen += l.width
	}
	w := i32(math.ceil(pen / ui.scale)) - x
	if ui.told != nil { ui.told(f.secret ? strings.repeat("•", utf8.rune_count(s), context.temp_allocator) : s, {x, y, w, f.height}) }
	return w
}

// A letter of the code: each one has a cell.
draw_letter :: proc(ui: ^UI, r: rune, x, y: i32, c: [4]u8) {
	f := &ui.fonts[.Mono]
	l := letter_of(f, r)
	if l.sheet == nil { return }
	sheet_color(l.sheet, paint(c))
	letter_put(ui, l, {math.round(f32(x) * ui.scale + l.from.x), math.round(f32(y) * ui.scale + f.ascent + l.from.y)})
}

draw_mono :: proc(ui: ^UI, x, y: i32, s: string, c: [4]u8) {
	col := 0
	for r in s { draw_letter(ui, r, x + i32(col * cell_w), y, c); col += cells_at(r, col) }
	if ui.told != nil { ui.told(s, {x, y, i32(col * cell_w), i32(line_h)}) }
}

@(private = "file")
sheet_color :: proc(sheet: ^SDL.Texture, c: [4]u8) {
	SDL.SetTextureColorMod(sheet, c[0], c[1], c[2])
	SDL.SetTextureAlphaMod(sheet, c[3])
}

@(private = "file")
letter_put :: proc(ui: ^UI, l: Letter, at: [2]f32) {
	from, sc := l.at, ui.scale
	SDL.RenderCopyF(ui.renderer, l.sheet, &from, &SDL.FRect{at.x / sc, at.y / sc, f32(from.w) / sc, f32(from.h) / sc})
}

// ---------------- primitives ----------------

fill_rect :: proc(r: ^SDL.Renderer, x, y, w, h: i32, c: [4]u8) { rect_put(r, x, y, w, h, paint(c)) }

rect_put :: proc(r: ^SDL.Renderer, x, y, w, h: i32, c: [4]u8) {
	if w <= 0 || h <= 0 { return }
	SDL.SetRenderDrawColor(r, c[0], c[1], c[2], c[3])
	rc := SDL.Rect{x, y, w, h}
	SDL.RenderFillRect(r, &rc)
}

// Rect with corners cut in 1 px steps (cheap "rounded" look, no geometry).
fill_round :: proc(r: ^SDL.Renderer, x, y, w, h, rad: i32, c: [4]u8) {
	rr := min(rad, min(w, h) / 2)
	if rr <= 0 { fill_rect(r, x, y, w, h, c); return }
	fill_rect(r, x, y + rr, w, h - 2 * rr, c)
	for i in 0 ..< rr {
		dy := f32(rr - i) - 0.5
		inset := rr - i32(math.sqrt(f32(rr * rr) - dy * dy) + 0.5)
		fill_rect(r, x + inset, y + i, w - 2 * inset, 1, c)
		fill_rect(r, x + inset, y + h - 1 - i, w - 2 * inset, 1, c)
	}
}

mu_fill_round :: proc(ctx: ^mu.Context, rect: mu.Rect, rad: i32, c: mu.Color) {
	rr := min(rad, min(rect.w, rect.h) / 2)
	if rr <= 0 { mu.draw_rect(ctx, rect, c); return }
	mu.draw_rect(ctx, {rect.x, rect.y + rr, rect.w, rect.h - 2 * rr}, c)
	for i in 0 ..< rr {
		dy := f32(rr - i) - 0.5
		inset := rr - i32(math.sqrt(f32(rr * rr) - dy * dy) + 0.5)
		mu.draw_rect(ctx, {rect.x + inset, rect.y + i, rect.w - 2 * inset, 1}, c)
		mu.draw_rect(ctx, {rect.x + inset, rect.y + rect.h - 1 - i, rect.w - 2 * inset, 1}, c)
	}
}

// ---------------- long lists ----------------

// A list whose rows are all as high: only those that are seen are made. The caller goes from `first` to `last` and draws each one
// in its place, long_row(l, i).
Long_List :: struct {
	first, last: int,
	over: int, // the row under the pointer; -1 = none
	id:   mu.Id,
	at:   mu.Rect, // the first row of all
}

// `row`: how high they are with letters of 15.
long_begin :: proc(ctx: ^mu.Context, name: string, count: int, row: i32) -> (l: Long_List) {
	height := tall(row)
	mu.begin_panel(ctx, name)
	body := mu.get_current_container(ctx).body
	mu.layout_row(ctx, {-1}, max(i32(count) * height, 1))
	all := mu.layout_next(ctx)
	l.id = mu.get_id(ctx, "rows")
	mu.update_control(ctx, l.id, all, {})
	l.at = {all.x, all.y, all.w, height}
	l.first = clamp(int(body.y - all.y) / int(height), 0, count)
	l.last = clamp(int(body.y + body.h - all.y) / int(height) + 1, l.first, count)
	l.over = -1
	if ctx.hover_id == l.id { l.over = long_at(l, ctx.mouse_pos.x, ctx.mouse_pos.y, count) }
	return
}

long_end :: proc(ctx: ^mu.Context) { mu.end_panel(ctx) }

long_row :: proc(l: Long_List, i: int) -> mu.Rect { return {l.at.x, l.at.y + i32(i) * l.at.h, l.at.w, l.at.h} }

// Is it seen, or is the list further up or down?
long_seen :: proc(l: Long_List, i: int) -> bool { return i >= l.first && i < l.last }

long_pressed :: proc(ctx: ^mu.Context, l: Long_List) -> bool { return ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == l.id }

// The row that is in a place; -1 = none.
long_at :: proc(l: Long_List, x, y: i32, count: int) -> int {
	if l.at.h <= 0 || x < l.at.x || x >= l.at.x + l.at.w || y < l.at.y { return -1 }
	i := int(y - l.at.y) / int(l.at.h)
	return i < count ? i : -1
}

// Moves the list as little as it takes for a row to be seen. Before long_end.
long_show :: proc(ctx: ^mu.Context, l: Long_List, i: int) {
	c, top := mu.get_current_container(ctx), i32(i) * l.at.h
	c.scroll.y = min(max(c.scroll.y, top + l.at.h + 2 * ctx.style.padding - c.body.h), top)
}

// What most rows have: an icon, a name and, at the right and smaller, something more. lit = a part of the name to be seen first.
// file = when it is a picture of the project, it is seen instead of the icon.
row_draw :: proc(ctx: ^mu.Context, r: mu.Rect, icon: mu.Icon, tint: [4]u8, name: string, more := "", chosen := false, over := false, indent: i32 = 0, lit := [2]int{}, file := "") {
	if chosen { mu_fill_round(ctx, r, 5, mu_col(C_ACCENT_BG)) } else if over { mu_fill_round(ctx, r, 5, mu_col(C_OVER)) }
	if over { ed.cursor = .Hand }
	font, small := ctx.style.font, mu.Font(&ed.ui.fonts[.Small])
	x, y := r.x + 30 + indent, r.y + (r.h - ctx.text_height(font)) / 2
	extra := fit_text(small, more, r.w * 3 / 5)
	extra_w := extra == "" ? 0 : ctx.text_width(small, extra) + 10
	if !is_picture(file) || !picture_small(ctx, file, {x - 26, r.y + (r.h - SMALL) / 2, SMALL, SMALL}) { mu.draw_icon(ctx, icon, icon_at(r, x - 24), mu_col(tint)) }
	if lit.y > lit.x { mu_fill_round(ctx, {x + ctx.text_width(font, name[:lit.x]) - 1, r.y + 3, ctx.text_width(font, name[lit.x:lit.y]) + 2, r.h - 6}, 3, {110, 92, 40, 255}) }
	mu.draw_text(ctx, font, fit_text(font, name, r.x + r.w - extra_w - 8 - x), {x, y}, mu_col(C_TEXT))
	mu.draw_text(ctx, small, extra, {r.x + r.w - extra_w, r.y + (r.h - ctx.text_height(small)) / 2}, mu_col(C_TEXT_DIM))
}

// For a list that grows by its end: while the last row is in sight, the ones that come will be too. One goes away by moving it, and
// comes back by going to the end again.
Follow :: struct { away: bool, at: i32 }

long_follow :: proc(ctx: ^mu.Context, l: Long_List, f: ^Follow, count: int) {
	c := mu.get_current_container(ctx)
	room := c.body.h - 2 * ctx.style.padding
	f.away = c.scroll.y < c.content_size.y - room && (f.away || c.scroll.y < f.at)
	if !f.away { f.at = max(i32(count) * l.at.h - room, 0); c.scroll.y = f.at }
}

drawing_panel: bool // what is being drawn is one of the panels, not a window over them

draw_frame :: proc(ctx: ^mu.Context, rect: mu.Rect, colorid: mu.Color_Type) {
	c := ctx.style.colors[colorid]
	#partial switch colorid {
	case .SCROLL_BASE:
		mu.draw_rect(ctx, rect, c)
		return
	case .SCROLL_THUMB:
		mu_fill_round(ctx, rect, 4, c)
		return
	case .TITLE_BG:
		mu.draw_rect(ctx, rect, c)
		mu.draw_rect(ctx, {rect.x, rect.y + rect.h - 1, rect.w, 1}, ctx.style.colors[.BORDER])
		return
	case .WINDOW_BG, .PANEL_BG:
		if colorid == .WINDOW_BG && !drawing_panel { // over the panels, that have the same colour: an edge and a shadow
			dark: u8 = prefs.theme == int(Theme.Light) ? 9 : 22
			for i in i32(2) ..= 8 { mu.draw_rect(ctx, {rect.x - i, rect.y - i + 2, rect.w + 2 * i, rect.h + 2 * i}, {0, 0, 0, dark}) }
			mu.draw_rect(ctx, {rect.x - 1, rect.y - 1, rect.w + 2, rect.h + 2}, mu_col(C_EDGE))
		}
		mu.draw_rect(ctx, rect, c)
		return
	}
	// buttons, inputs: 1px border + 4px rounding
	if colorid == .BASE && rect.w > 48 && rect.h >= 20 && point_in(rect, ctx.mouse_pos.x, ctx.mouse_pos.y) && ctx.hover_root != nil && ctx.hover_root == ctx.container_stack.items[ctx.container_stack.idx - 1] { ed.cursor = .IBeam }
	mu_fill_round(ctx, rect, 4, ctx.style.colors[.BORDER])
	mu_fill_round(ctx, {rect.x + 1, rect.y + 1, rect.w - 2, rect.h - 2}, 3, c)
}

// ---------------- events ----------------

ui_event :: proc(ui: ^UI, e: ^SDL.Event, mouse_over_viewport: bool) {
	ctx := &ui.ctx
	#partial switch e.type {
	case .MOUSEMOTION: mu.input_mouse_move(ctx, i32(f32(e.motion.x) / ui.scale), i32(f32(e.motion.y) / ui.scale))
	case .MOUSEWHEEL:
		if mouse_over_viewport { return }
		if ed.shift_down { mu.input_scroll(ctx, e.wheel.y * -30, 0) } else { mu.input_scroll(ctx, e.wheel.x * 30, e.wheel.y * -30) }
	case .TEXTINPUT:
		mu.input_text(ctx, string(cstring(&e.text.text[0])))
	case .MOUSEBUTTONDOWN, .MOUSEBUTTONUP:
		btn: mu.Mouse
		switch e.button.button {
		case SDL.BUTTON_LEFT:   btn = .LEFT
		case SDL.BUTTON_RIGHT:  btn = .RIGHT
		case SDL.BUTTON_MIDDLE: btn = .MIDDLE
		case: return
		}
		bx, by := i32(f32(e.button.x) / ui.scale), i32(f32(e.button.y) / ui.scale)
		if e.type == .MOUSEBUTTONDOWN && btn == .LEFT { ed.lmb_latch, ed.clicks = true, int(e.button.clicks) }
		if e.type == .MOUSEBUTTONDOWN { mu.input_mouse_down(ctx, bx, by, btn) } else { mu.input_mouse_up(ctx, bx, by, btn) }
	case .KEYDOWN, .KEYUP:
		k: mu.Key
		#partial switch e.key.keysym.sym {
		case .LSHIFT, .RSHIFT: k = .SHIFT
		case .LCTRL, .RCTRL:   k = .CTRL
		case .LALT, .RALT:
			k = .ALT
			if e.key.keysym.sym == .RALT { mu.input_key_up(ctx, .CTRL) } // AltGr: Windows says Ctrl first, and Ctrl+A is not a letter with a tail
		case .BACKSPACE:       k = .BACKSPACE
		case .DELETE:          k = .DELETE
		case .RETURN, .KP_ENTER: k = .RETURN
		case .LEFT:            k = .LEFT
		case .RIGHT:           k = .RIGHT
		case .HOME:            k = .HOME
		case .END:             k = .END
		case .A:               k = .A
		case .X:               k = .X
		case .C:               k = .C
		case .V:               k = .V
		case: return
		}
		if e.type == .KEYDOWN { mu.input_key_down(ctx, k) } else { mu.input_key_up(ctx, k) }
	}
}

// ---------------- render ----------------

ui_render :: proc(ui: ^UI) {
	r := ui.renderer
	cmd: ^mu.Command
	SDL.RenderSetClipRect(r, nil)
	for variant in mu.next_command_iterator(&ui.ctx, &cmd) {
		switch v in variant {
		case ^mu.Command_Clip:
			rect := SDL.Rect{v.rect.x, v.rect.y, v.rect.w, v.rect.h}
			if v.rect.w >= 0x100000 { SDL.RenderSetClipRect(r, nil) } else { SDL.RenderSetClipRect(r, &rect) }
		case ^mu.Command_Rect:
			rect_put(r, v.rect.x, v.rect.y, v.rect.w, v.rect.h, transmute([4]u8)v.color) // they come painted, or with a colour of their own
		case ^mu.Command_Text:
			f := (^UI_Font)(v.font)
			id := Font_Id.Sans
			for &font, i in ui.fonts { if f == &font { id = i } }
			text_put(ui, id, v.pos.x, v.pos.y, v.str, transmute([4]u8)v.color)
		case ^mu.Command_Icon:
			if i := int(v.id) - PICTURES; i >= 0 {
				p, to := &ui.pictures[i], SDL.Rect{v.rect.x, v.rect.y, v.rect.w, v.rect.h}
				SDL.SetTextureAlphaMod(p.handle, v.color.a)
				SDL.RenderCopy(r, p.handle, &p.part, &to)
				SDL.SetTextureAlphaMod(p.handle, 255) // it may be one of the scene
				continue
			}
			icon_put(r, v.id, v.rect, transmute([4]u8)v.color)
		case ^mu.Command_Jump:
		}
	}
	clear(&ui.pictures)
	SDL.RenderSetClipRect(r, nil)
}

// ---------------- tooltips ----------------

// Call right after a widget with its id / rect / hover state; shows `text`, or a picture, after the pointer rests on it.
ui_tip :: proc(ui: ^UI, id: mu.Id, rect: mu.Rect, hovered: bool, text: string, picture := "") {
	if !hovered { return }
	if ui.tip_id != id { ui.tip_id, ui.tip_since = id, SDL.GetTicks64() }
	ui.tip_text, ui.tip_file, ui.tip_rect, ui.tip_seen = text, picture, rect, true
}

// Frame start: forget the tooltip unless a widget re-requests it this frame.
ui_tip_begin :: proc(ui: ^UI) { ui.tip_seen = false }

ui_tip_end :: proc(ui: ^UI, win_w, win_h: i32) {
	if !ui.tip_seen { ui.tip_id = 0; return }
	if SDL.GetTicks64() - ui.tip_since < 450 { return }
	if ui.tip_file != "" { picture_tip(ui, ui.tip_file, ui.tip_rect, win_w, win_h); return }
	if ui.tip_text == "" { return }
	lines := wrap_text(ui, .Sans, ui.tip_text, win_w * 2 / 3)
	lines = lines[:min(len(lines), 12)]
	w: i32
	for line in lines { w = max(w, text_width(ui, &ui.fonts[.Sans], line) + 24) }
	line_high := tall(18)
	h := 14 + line_high * i32(len(lines))
	x := clamp(ui.tip_rect.x + ui.tip_rect.w / 2 - w / 2, 4, max(win_w - w - 4, 4))
	y := ui.tip_rect.y + ui.tip_rect.h + 6
	if y + h > win_h { y = ui.tip_rect.y - h - 6 }
	fill_round(ui.renderer, x - 1, y - 1, w + 2, h + 2, 5, C_BORDER)
	fill_round(ui.renderer, x, y, w, h, 4, {14, 16, 21, 250})
	for line, i in lines { draw_text(ui, .Sans, x + 12, y + 6 + line_high * i32(i), line, C_TEXT) }
}

// ---------------- icon buttons ----------------

// Square icon button with tooltip. `active` paints it as selected (accent). Returns true on click.
icon_button :: proc(ctx: ^mu.Context, icon: mu.Icon, tip: string, active := false, tint: [4]u8 = C_TEXT, enabled := true) -> bool {
	id := mu.get_id(ctx, tip)
	r := mu.layout_next(ctx)
	mu.update_control(ctx, id, r, {})
	clicked := enabled && ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == id
	hovered := ctx.hover_id == id
	bg := [4]u8{0, 0, 0, 0}
	switch {
	case active:  bg = C_ACCENT_BG
	case hovered && enabled: bg = {58, 65, 82, 255}
	case:         bg = {0, 0, 0, 0}
	}
	if bg[3] != 0 { mu_fill_round(ctx, r, 5, mu_col(bg)) }
	col := tint
	if !enabled { col = {90, 95, 110, 255} } else if active { col = C_ACCENT_LIT }
	sz := min(min(r.w, r.h), 22)
	ir := mu.Rect{r.x + (r.w - sz) / 2, r.y + (r.h - sz) / 2, sz, sz}
	mu.draw_icon(ctx, icon, ir, mu_col(col))
	ui_tip(&ed.ui, id, r, hovered, tip)
	return clicked
}

// ---------------- vector icons ----------------

IC_PLAY      :: mu.Icon(100)
IC_PAUSE     :: mu.Icon(101)
IC_STOP      :: mu.Icon(102)
IC_SAVE      :: mu.Icon(103)
IC_UNDO      :: mu.Icon(104)
IC_REDO      :: mu.Icon(105)
IC_PLUS      :: mu.Icon(106)
IC_TRASH     :: mu.Icon(107)
IC_UP        :: mu.Icon(108)
IC_DOWN      :: mu.Icon(109)
IC_INDENT    :: mu.Icon(110)
IC_OUTDENT   :: mu.Icon(111)
IC_MOVE      :: mu.Icon(112)
IC_ROTATE    :: mu.Icon(113)
IC_SCALE     :: mu.Icon(114)
IC_PAINT     :: mu.Icon(115)
IC_FOLDER    :: mu.Icon(116)
IC_FILE      :: mu.Icon(117)
IC_SCRIPT    :: mu.Icon(118)
IC_SCENE     :: mu.Icon(119)
IC_NODE      :: mu.Icon(120)
IC_COPY      :: mu.Icon(121)
IC_REFRESH   :: mu.Icon(122)
IC_WARNING   :: mu.Icon(123)
IC_ERROR     :: mu.Icon(124)
IC_INFO      :: mu.Icon(125)
IC_IMAGE     :: mu.Icon(126)
IC_RECT      :: mu.Icon(127)
IC_TEXT      :: mu.Icon(128)
IC_CAMERA    :: mu.Icon(129)
IC_BODY      :: mu.Icon(130)
IC_AREA      :: mu.Icon(131)
IC_SHAPE     :: mu.Icon(132)
IC_TILES     :: mu.Icon(133)
IC_TOUCH     :: mu.Icon(134)
IC_STICK     :: mu.Icon(135)
IC_EXPORT    :: mu.Icon(136)
IC_FIT       :: mu.Icon(137)
IC_HAND      :: mu.Icon(143)
IC_STAR      :: mu.Icon(145)
IC_GLOBE     :: mu.Icon(149)
IC_EYE       :: mu.Icon(147)
IC_EYE_OFF   :: mu.Icon(148)
IC_GEAR      :: mu.Icon(146)
IC_CHEVRON_R :: mu.Icon(144)
IC_CHEVRON_D :: mu.Icon(138)
IC_FONT      :: mu.Icon(139)
IC_AUDIO     :: mu.Icon(140)
IC_CHECK_OK  :: mu.Icon(141)

fill_tri :: proc(r: ^SDL.Renderer, a, b, c: [2]f32, col: [4]u8) {
	cc := SDL.Color{col[0], col[1], col[2], col[3]}
	v := [3]SDL.Vertex{{position = {a.x, a.y}, color = cc}, {position = {b.x, b.y}, color = cc}, {position = {c.x, c.y}, color = cc}}
	SDL.RenderGeometry(r, nil, &v[0], 3, nil, 0)
}

fill_quad :: proc(r: ^SDL.Renderer, a, b, c, d: [2]f32, col: [4]u8) {
	fill_tri(r, a, b, c, col)
	fill_tri(r, a, c, d, col)
}

thick_line :: proc(r: ^SDL.Renderer, a, b: [2]f32, w: f32, col: [4]u8) {
	d := b - a
	l := math.sqrt(d.x * d.x + d.y * d.y)
	if l < 0.001 { return }
	n := [2]f32{-d.y, d.x} / l * (w / 2)
	fill_quad(r, a + n, b + n, b - n, a - n, col)
}

fill_disc :: proc(r: ^SDL.Renderer, c: [2]f32, rad: f32, col: [4]u8) {
	SEG :: 20
	for i in 0 ..< SEG {
		a0 := f32(i) / SEG * 2 * math.PI
		a1 := f32(i + 1) / SEG * 2 * math.PI
		fill_tri(r, c, c + {math.cos(a0), math.sin(a0)} * rad, c + {math.cos(a1), math.sin(a1)} * rad, col)
	}
}

arc :: proc(r: ^SDL.Renderer, c: [2]f32, rad: f32, a0, a1, w: f32, col: [4]u8) {
	N :: 14
	prev := c + {math.cos(a0), math.sin(a0)} * rad
	for i in 1 ..= N {
		a := a0 + (a1 - a0) * f32(i) / N
		p := c + {math.cos(a), math.sin(a)} * rad
		thick_line(r, prev, p, w, col)
		prev = p
	}
}

draw_icon :: proc(r: ^SDL.Renderer, id: mu.Icon, rc: mu.Rect, col: [4]u8) { icon_put(r, id, rc, paint(col)) }

// Draws one of the vector icons into `rc`, with that colour. Designed on a 16x16 grid.
icon_put :: proc(r: ^SDL.Renderer, id: mu.Icon, rc: mu.Rect, col: [4]u8) {
	if draw_svg_icon(r, id, rc, col) { return }
	s := f32(min(min(rc.w, rc.h), 22)) / 16
	if s <= 0 { return }
	ox := f32(rc.x) + (f32(rc.w) - 16 * s) / 2
	oy := f32(rc.y) + (f32(rc.h) - 16 * s) / 2
	p := proc(ox, oy, s, x, y: f32) -> [2]f32 { return {ox + x * s, oy + y * s} }
	R :: proc(r: ^SDL.Renderer, ox, oy, s, x, y, w, h: f32, c: [4]u8) {
		rect_put(r, i32(math.round(ox + x * s)), i32(math.round(oy + y * s)), max(i32(math.round(w * s)), 1), max(i32(math.round(h * s)), 1), c)
	}
	L :: proc(r: ^SDL.Renderer, ox, oy, s, x0, y0, x1, y1, w: f32, c: [4]u8) {
		thick_line(r, {ox + x0 * s, oy + y0 * s}, {ox + x1 * s, oy + y1 * s}, max(w * s, 1), c)
	}
	dim := [4]u8{col[0], col[1], col[2], col[3] / 2}
	th: f32 = 1.5

	switch id {
	// microui's own icons
	case .CLOSE:
		L(r, ox, oy, s, 4, 4, 12, 12, th, col); L(r, ox, oy, s, 12, 4, 4, 12, th, col)
	case .CHECK:
		L(r, ox, oy, s, 3, 8.5, 6.5, 12, 2, col); L(r, ox, oy, s, 6.5, 12, 13, 4.5, 2, col)
	case .COLLAPSED:
		fill_tri(r, p(ox, oy, s, 5, 3), p(ox, oy, s, 5, 13), p(ox, oy, s, 12, 8), col)
	case .EXPANDED:
		fill_tri(r, p(ox, oy, s, 3, 5), p(ox, oy, s, 13, 5), p(ox, oy, s, 8, 12), col)
	case .NONE, .RESIZE:
	case IC_PLAY:
		fill_tri(r, p(ox, oy, s, 4, 2), p(ox, oy, s, 4, 14), p(ox, oy, s, 14, 8), col)
	case IC_PAUSE:
		R(r, ox, oy, s, 3.5, 2.5, 3.2, 11, col); R(r, ox, oy, s, 9.3, 2.5, 3.2, 11, col)
	case IC_STOP:
		R(r, ox, oy, s, 3, 3, 10, 10, col)
	case IC_SAVE:
		R(r, ox, oy, s, 2, 2, 12, 12, col)
		hole := paint({20, 22, 28, 200})
		R(r, ox, oy, s, 4.5, 2, 6, 4, hole); R(r, ox, oy, s, 4.5, 9, 7, 5, hole)
	case IC_UNDO, IC_REDO:
		mir := id == IC_REDO
		mx :: proc(m: bool, x: f32) -> f32 { return m ? 16 - x : x }
		prev := p(ox, oy, s, mx(mir, 8 + 4.5 * math.cos(f32(-math.PI))), 9)
		for i in 1 ..= 14 {
			a := -math.PI + (1.15 * math.PI) * f32(i) / 14
			q := p(ox, oy, s, mx(mir, 8 + 4.5 * math.cos(a)), 9 + 4.5 * math.sin(a))
			thick_line(r, prev, q, th * s, col)
			prev = q
		}
		hx := mx(mir, 3.5)
		fill_tri(r, p(ox, oy, s, hx - 3, 9.5), p(ox, oy, s, hx + 3, 9.5), p(ox, oy, s, hx, 13.5), col)
	case IC_PLUS:
		R(r, ox, oy, s, 7, 3, 2, 10, col); R(r, ox, oy, s, 3, 7, 10, 2, col)
	case IC_TRASH:
		R(r, ox, oy, s, 3, 3.5, 10, 1.6, col); R(r, ox, oy, s, 6, 1.8, 4, 1.7, col)
		fill_quad(r, p(ox, oy, s, 4, 6), p(ox, oy, s, 12, 6), p(ox, oy, s, 11, 14), p(ox, oy, s, 5, 14), col)
	case IC_UP:
		L(r, ox, oy, s, 4, 10, 8, 5.5, 2, col); L(r, ox, oy, s, 12, 10, 8, 5.5, 2, col)
	case IC_DOWN, IC_CHEVRON_D:
		L(r, ox, oy, s, 4, 6, 8, 10.5, 2, col); L(r, ox, oy, s, 12, 6, 8, 10.5, 2, col)
	case IC_STAR:
		c := p(ox, oy, s, 8, 8.6)
		for k in 0 ..< 5 {
			a0 := f32(k) * 2 * math.PI / 5 - math.PI / 2
			a1 := a0 + 2 * math.PI / 5
			am := a0 + math.PI / 5
			fill_tri(r, c, c + {math.cos(a0), math.sin(a0)} * 7.4 * s, c + {math.cos(am), math.sin(am)} * 3.2 * s, col)
			fill_tri(r, c, c + {math.cos(am), math.sin(am)} * 3.2 * s, c + {math.cos(a1), math.sin(a1)} * 7.4 * s, col)
		}
	case IC_GEAR:
		c := p(ox, oy, s, 8, 8)
		arc(r, c, 4.6 * s, 0, 2 * math.PI, 2.4 * s, col)
		for k in 0 ..< 8 {
			a := f32(k) * math.PI / 4
			L(r, ox, oy, s, 8 + math.cos(a) * 5.2, 8 + math.sin(a) * 5.2, 8 + math.cos(a) * 7.4, 8 + math.sin(a) * 7.4, 2.2, col)
		}
	case IC_GLOBE:
		c := p(ox, oy, s, 8, 8)
		arc(r, c, 6.4 * s, 0, 2 * math.PI, 1.4 * s, col)
		L(r, ox, oy, s, 1.8, 8, 14.2, 8, 1.2, col)
		L(r, ox, oy, s, 8, 1.6, 8, 14.4, 1.2, col)
		arc(r, c - {5.2 * s, 0}, 5.6 * s, -0.9, 0.9, 1.2 * s, col)
		arc(r, c + {5.2 * s, 0}, 5.6 * s, math.PI - 0.9, math.PI + 0.9, 1.2 * s, col)
	case IC_EYE, IC_EYE_OFF:
		c := p(ox, oy, s, 8, 8)
		arc(r, c + {0, 3 * s}, 6.2 * s, -math.PI * 0.82, -math.PI * 0.18, 1.5 * s, col)
		arc(r, c - {0, 3 * s}, 6.2 * s, math.PI * 0.18, math.PI * 0.82, 1.5 * s, col)
		if id == IC_EYE { arc(r, c, 1.9 * s, 0, 2 * math.PI, 3.4 * s, col) } else { L(r, ox, oy, s, 2.5, 13, 13.5, 3, 1.6, col) }
	case IC_CHEVRON_R:
		L(r, ox, oy, s, 6, 4, 10.5, 8, 2, col); L(r, ox, oy, s, 6, 12, 10.5, 8, 2, col)
	case IC_INDENT:
		R(r, ox, oy, s, 7, 3, 7, 1.6, col); R(r, ox, oy, s, 7, 7.2, 7, 1.6, col); R(r, ox, oy, s, 2, 11.4, 12, 1.6, col)
		fill_tri(r, p(ox, oy, s, 2, 4), p(ox, oy, s, 2, 9), p(ox, oy, s, 5.5, 6.5), col)
	case IC_OUTDENT:
		R(r, ox, oy, s, 7, 3, 7, 1.6, col); R(r, ox, oy, s, 7, 7.2, 7, 1.6, col); R(r, ox, oy, s, 2, 11.4, 12, 1.6, col)
		fill_tri(r, p(ox, oy, s, 5.5, 4), p(ox, oy, s, 5.5, 9), p(ox, oy, s, 2, 6.5), col)
	case IC_MOVE:
		L(r, ox, oy, s, 8, 2, 8, 14, 1.5, col); L(r, ox, oy, s, 2, 8, 14, 8, 1.5, col)
		fill_tri(r, p(ox, oy, s, 8, 0.5), p(ox, oy, s, 5.5, 4), p(ox, oy, s, 10.5, 4), col)
		fill_tri(r, p(ox, oy, s, 8, 15.5), p(ox, oy, s, 5.5, 12), p(ox, oy, s, 10.5, 12), col)
		fill_tri(r, p(ox, oy, s, 0.5, 8), p(ox, oy, s, 4, 5.5), p(ox, oy, s, 4, 10.5), col)
		fill_tri(r, p(ox, oy, s, 15.5, 8), p(ox, oy, s, 12, 5.5), p(ox, oy, s, 12, 10.5), col)
	case IC_ROTATE, IC_REFRESH:
		arc(r, p(ox, oy, s, 8, 8), 5 * s, -0.4, math.PI * 1.55, th * s, col)
		fill_tri(r, p(ox, oy, s, 8.5, 0.5), p(ox, oy, s, 8.5, 6), p(ox, oy, s, 13, 3.2), col)
	case IC_SCALE:
		R(r, ox, oy, s, 2, 7, 7, 7, dim)
		L(r, ox, oy, s, 5, 11, 13, 3, 1.6, col)
		fill_tri(r, p(ox, oy, s, 14, 2), p(ox, oy, s, 8.5, 3), p(ox, oy, s, 13, 7.5), col)
	case IC_PAINT:
		L(r, ox, oy, s, 4, 12, 12, 3, 2.4, col)
		fill_disc(r, p(ox, oy, s, 4, 12.5), 2.6 * s, col)
		R(r, ox, oy, s, 8, 13.5, 7, 1.5, dim)
	case IC_FOLDER:
		R(r, ox, oy, s, 1.5, 3.5, 5.5, 2.5, col); R(r, ox, oy, s, 1.5, 5.5, 13, 8, col)
	case IC_FILE:
		R(r, ox, oy, s, 3.5, 1.5, 9, 13, col)
		fill_tri(r, p(ox, oy, s, 9, 1.5), p(ox, oy, s, 12.5, 5), p(ox, oy, s, 9, 5), dim)
	case IC_SCRIPT:
		R(r, ox, oy, s, 3.5, 1.5, 9, 13, dim)
		L(r, ox, oy, s, 6.5, 6, 4.8, 8, 1.4, col); L(r, ox, oy, s, 4.8, 8, 6.5, 10, 1.4, col)
		L(r, ox, oy, s, 9.5, 6, 11.2, 8, 1.4, col); L(r, ox, oy, s, 11.2, 8, 9.5, 10, 1.4, col)
	case IC_SCENE:
		R(r, ox, oy, s, 2, 4, 12, 9, dim); R(r, ox, oy, s, 2, 2, 12, 3, col)
		fill_tri(r, p(ox, oy, s, 6.5, 6.5), p(ox, oy, s, 6.5, 11.5), p(ox, oy, s, 10.5, 9), col)
	case IC_NODE:
		fill_disc(r, p(ox, oy, s, 8, 8), 3.6 * s, col)
		arc(r, p(ox, oy, s, 8, 8), 6 * s, 0, 2 * math.PI, 1.2 * s, dim)
	case IC_COPY:
		R(r, ox, oy, s, 5, 5, 9, 9, col); R(r, ox, oy, s, 2, 2, 8, 8, dim)
	case IC_WARNING:
		fill_tri(r, p(ox, oy, s, 8, 1.5), p(ox, oy, s, 15, 14), p(ox, oy, s, 1, 14), col)
		R(r, ox, oy, s, 7.2, 6, 1.6, 4, {20, 22, 28, 255}); R(r, ox, oy, s, 7.2, 11, 1.6, 1.6, {20, 22, 28, 255})
	case IC_ERROR:
		fill_disc(r, p(ox, oy, s, 8, 8), 6.5 * s, col)
		L(r, ox, oy, s, 5.5, 5.5, 10.5, 10.5, 1.6, {20, 22, 28, 255}); L(r, ox, oy, s, 10.5, 5.5, 5.5, 10.5, 1.6, {20, 22, 28, 255})
	case IC_INFO:
		fill_disc(r, p(ox, oy, s, 8, 8), 6.5 * s, col)
		R(r, ox, oy, s, 7.2, 7, 1.6, 4.6, {20, 22, 28, 255}); R(r, ox, oy, s, 7.2, 4.4, 1.6, 1.6, {20, 22, 28, 255})
	case IC_CHECK_OK:
		fill_disc(r, p(ox, oy, s, 8, 8), 6.5 * s, col)
		L(r, ox, oy, s, 5, 8.2, 7.2, 10.5, 1.6, {20, 22, 28, 255}); L(r, ox, oy, s, 7.2, 10.5, 11, 5.8, 1.6, {20, 22, 28, 255})
	case IC_IMAGE:
		R(r, ox, oy, s, 1.5, 2.5, 13, 11, dim)
		fill_tri(r, p(ox, oy, s, 2.5, 12.5), p(ox, oy, s, 6.5, 6.5), p(ox, oy, s, 10, 12.5), col)
		fill_tri(r, p(ox, oy, s, 7.5, 12.5), p(ox, oy, s, 11, 8), p(ox, oy, s, 14, 12.5), col)
		fill_disc(r, p(ox, oy, s, 11.5, 5.5), 1.4 * s, col)
	case IC_RECT:
		R(r, ox, oy, s, 2, 3.5, 12, 9, col)
	case IC_TEXT:
		R(r, ox, oy, s, 3, 3, 10, 2, col); R(r, ox, oy, s, 7, 3, 2, 10, col)
	case IC_CAMERA:
		R(r, ox, oy, s, 1.5, 4.5, 13, 8.5, col); R(r, ox, oy, s, 5, 2.5, 4, 2.5, col)
		fill_disc(r, p(ox, oy, s, 8, 8.8), 2.4 * s, {20, 22, 28, 255})
	case IC_BODY:
		R(r, ox, oy, s, 2.5, 2.5, 11, 11, dim); fill_disc(r, p(ox, oy, s, 8, 8), 3 * s, col)
	case IC_AREA:
		for i in 0 ..< 4 {
			x := f32(2 + i * 3)
			R(r, ox, oy, s, x, 2, 1.8, 1.6, col); R(r, ox, oy, s, x, 12.4, 1.8, 1.6, col)
			R(r, ox, oy, s, 2, x, 1.6, 1.8, col); R(r, ox, oy, s, 12.4, x, 1.6, 1.8, col)
		}
	case IC_SHAPE:
		R(r, ox, oy, s, 3, 3, 10, 1.4, col); R(r, ox, oy, s, 3, 11.6, 10, 1.4, col)
		R(r, ox, oy, s, 3, 3, 1.4, 10, col); R(r, ox, oy, s, 11.6, 3, 1.4, 10, col)
		for q in 0 ..< 4 { R(r, ox, oy, s, q % 2 == 0 ? 1.5 : 12, q < 2 ? 1.5 : 12, 2.5, 2.5, col) }
	case IC_TILES:
		R(r, ox, oy, s, 2, 2, 5.5, 5.5, col); R(r, ox, oy, s, 8.5, 8.5, 5.5, 5.5, col)
		R(r, ox, oy, s, 8.5, 2, 5.5, 5.5, dim); R(r, ox, oy, s, 2, 8.5, 5.5, 5.5, dim)
	case IC_TOUCH:
		arc(r, p(ox, oy, s, 8, 8), 6 * s, 0, 2 * math.PI, 1.4 * s, col); fill_disc(r, p(ox, oy, s, 8, 8), 2.6 * s, col)
	case IC_STICK:
		arc(r, p(ox, oy, s, 8, 8), 6.3 * s, 0, 2 * math.PI, 1.4 * s, dim); fill_disc(r, p(ox, oy, s, 9.5, 6.5), 3.2 * s, col)
	case IC_EXPORT:
		R(r, ox, oy, s, 2, 9, 1.6, 5, col); R(r, ox, oy, s, 12.4, 9, 1.6, 5, col); R(r, ox, oy, s, 2, 12.6, 12, 1.6, col)
		L(r, ox, oy, s, 8, 10, 8, 2.5, 1.6, col)
		fill_tri(r, p(ox, oy, s, 8, 0.8), p(ox, oy, s, 4.5, 4.6), p(ox, oy, s, 11.5, 4.6), col)
	case IC_HAND:
		R(r, ox, oy, s, 4, 7, 9, 7, col)
		for k in 0 ..< 4 { R(r, ox, oy, s, 4 + f32(k) * 2.4, 2 + f32(k % 2 == 0 ? 0 : 1) * 0.8, 1.6, 6, col) }
		L(r, ox, oy, s, 4, 10, 2, 7, 1.8, col)
	case IC_FIT:
		for q in 0 ..< 4 {
			x := q % 2 == 0 ? f32(2) : 14
			y := q < 2 ? f32(2) : 14
			dx: f32 = q % 2 == 0 ? 4 : -4
			dy: f32 = q < 2 ? 4 : -4
			L(r, ox, oy, s, x, y, x + dx, y, 1.5, col); L(r, ox, oy, s, x, y, x, y + dy, 1.5, col)
		}
	case IC_FONT:
		R(r, ox, oy, s, 3, 3, 10, 2, col); R(r, ox, oy, s, 7, 3, 2, 10, col); R(r, ox, oy, s, 5, 12, 6, 1.4, col)
	case IC_AUDIO:
		R(r, ox, oy, s, 2, 6, 3, 4, col); fill_tri(r, p(ox, oy, s, 5, 6), p(ox, oy, s, 9, 3), p(ox, oy, s, 9, 13), col); fill_tri(r, p(ox, oy, s, 5, 10), p(ox, oy, s, 9, 13), p(ox, oy, s, 5, 6), col)
		arc(r, p(ox, oy, s, 9, 8), 4 * s, -0.9, 0.9, 1.3 * s, col)
	}
}
