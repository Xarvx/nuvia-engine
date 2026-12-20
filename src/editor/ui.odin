package editor

import "core:fmt"
import "core:math"
import "core:os"
import "core:path/filepath"
import "core:strconv"
import "core:strings"
import "../engine"
import "core:text/edit"
import mu "vendor:microui"
import SDL "vendor:sdl2"
import tt "vendor:stb/truetype"

// SDL2 backend for microui (immediate-mode UI used by the editor), plus the editor's look:
// TrueType fonts (IBM Plex, SIL OFL, embedded), rounded frames, vector icons drawn with triangles, and
// tooltip / documentation cards drawn in an overlay pass after the UI.

FONT_SANS_DATA :: #load("fonts/IBMPlexSans-Regular.ttf")
FONT_BOLD_DATA :: #load("fonts/IBMPlexSans-SemiBold.ttf")
FONT_MONO_DATA :: #load("fonts/JetBrainsMono-Regular.ttf")
FONT_MONO_MEDIUM_DATA :: #load("fonts/JetBrainsMono-Medium.ttf")
code_medium: bool // code font weight: false = Regular, true = Medium (heavier, easier to read)

FIRST_CHAR :: 32
NUM_CHARS  :: 224 // Latin-1

CYR_FIRST :: 0x400 // Cyrillic block (U+0400-U+04FF): baked into a second atlas so the editor can be shown in Russian
CYR_NUM   :: 256

UI_Font :: struct {
	tex:    ^SDL.Texture,
	chars:  [NUM_CHARS]tt.bakedchar,
	cyr_tex: ^SDL.Texture,
	cyr:    [CYR_NUM]tt.bakedchar,
	dyn:    Cjk_Cache, // Japanese/Chinese/Korean glyphs, on demand (ui_cjk.odin)
	ascent: f32, // physical pixels (baked at size * scale)
	height: i32, // logical pixels
}

Font_Id :: enum { Sans, Bold, Mono, Small, Large }

UI :: struct {
	ctx:      mu.Context,
	renderer: ^SDL.Renderer,
	scale:    f32, // UI scale: logical units -> physical pixels (renderer scale; fonts are baked at size * scale)
	want:     f32, // what the user asked for (the effective scale is clamped to what fits the window)
	fonts:    [Font_Id]UI_Font,
	// tooltips: a widget reports "I am hovered" each frame; after a short delay the text is shown
	tip_id:    mu.Id,
	tip_since: u64,
	tip_text:  string,
	tip_rect:  mu.Rect,
	tip_seen:  bool,
}

ui_font :: proc(ui: ^UI, id: Font_Id) -> ^UI_Font { return &ui.fonts[id] }

// ---------------- palette ----------------

C_BG        :: [4]u8{24, 26, 33, 255}   // panels
C_BG_DEEP   :: [4]u8{18, 20, 26, 255}   // inputs, code area
C_BG_RAISED :: [4]u8{32, 35, 44, 255}   // headers, bars
C_BORDER    :: [4]u8{46, 50, 62, 255}
C_TEXT      :: [4]u8{228, 232, 242, 255}
C_TEXT_DIM  :: [4]u8{160, 168, 186, 255}
C_ACCENT    :: [4]u8{88, 145, 255, 255}
C_ACCENT_BG :: [4]u8{44, 66, 112, 255}
C_OK        :: [4]u8{98, 200, 130, 255}
C_WARN      :: [4]u8{232, 188, 80, 255}
C_ERR       :: [4]u8{238, 98, 98, 255}

mu_col :: proc(c: [4]u8) -> mu.Color { return mu.Color{c[0], c[1], c[2], c[3]} }

// ---------------- init ----------------

bake_font :: proc(ui: ^UI, id: Font_Id, data: []byte, px_logical: f32, gamma: f32 = 0.62) {
	f := &ui.fonts[id]
	if f.tex != nil { SDL.DestroyTexture(f.tex); f.tex = nil }
	px := px_logical * ui.scale
	asc, desc, gap: f32
	tt.GetScaledFontVMetrics(raw_data(data), 0, px, &asc, &desc, &gap)
	f.ascent = asc
	f.height = i32(math.ceil((asc - desc + gap) / ui.scale))
	cjk_free_cache(&f.dyn)
	{
		info: tt.fontinfo
		if tt.InitFont(&info, raw_data(data), 0) {
			upem := 1 / tt.ScaleForMappingEmToPixels(&info, 1)
			f.dyn.em_px = tt.ScaleForPixelHeight(&info, px) * upem
		}
		f.dyn.gamma = gamma
		f.dyn.renderer = ui.renderer
	}
	f.tex = bake_atlas(ui, data, px, gamma, FIRST_CHAR, NUM_CHARS, f.chars[:])
	if f.cyr_tex != nil { SDL.DestroyTexture(f.cyr_tex); f.cyr_tex = nil }
	f.cyr_tex = bake_atlas(ui, data, px, gamma, CYR_FIRST, CYR_NUM, f.cyr[:])
}

// Bakes `num` glyphs from code point `first` into an atlas texture (white with a coverage alpha). nil if the font has none of them.
bake_atlas :: proc(ui: ^UI, data: []byte, px, gamma: f32, first, num: int, chars: []tt.bakedchar) -> ^SDL.Texture {
	dim: i32 = 256
	pixels: []byte
	ok := false
	for dim <= 2048 {
		pixels = make([]byte, int(dim * dim), context.temp_allocator)
		if tt.BakeFontBitmap(raw_data(data), 0, px, raw_data(pixels), dim, dim, i32(first), i32(num), &chars[0]) > 0 { ok = true; break }
		dim *= 2
	}
	if !ok { return nil }
	rgba := make([]byte, int(dim * dim) * 4, context.temp_allocator)
	for i in 0 ..< int(dim * dim) { // plain 1:1 coverage looks thin on a dark background: a gamma curve (<1) thickens the strokes
		a := math.pow(f32(pixels[i]) / 255, gamma)
		rgba[i * 4], rgba[i * 4 + 1], rgba[i * 4 + 2], rgba[i * 4 + 3] = 255, 255, 255, u8(clamp(a * 255 + 0.5, 0, 255)) }
	surf := SDL.CreateRGBSurfaceWithFormatFrom(raw_data(rgba), dim, dim, 32, dim * 4, u32(SDL.PixelFormatEnum.RGBA32))
	SDL.SetHint(SDL.HINT_RENDER_SCALE_QUALITY, "1")
	tex := SDL.CreateTextureFromSurface(ui.renderer, surf)
	SDL.SetHint(SDL.HINT_RENDER_SCALE_QUALITY, "0")
	SDL.SetTextureBlendMode(tex, .BLEND)
	SDL.FreeSurface(surf)
	return tex
}

CODE_GLYPH_SCALE :: 1.07
CODE_GAMMA :: 0.5

bake_fonts :: proc(ui: ^UI) {
	bake_font(ui, .Sans, FONT_SANS_DATA, 15)
	bake_font(ui, .Bold, FONT_BOLD_DATA, 15)
	// The mono font is baked a touch larger than its advance (cell_w / 0.6) and a bit bolder: letters sit closer and read heavier.
	bake_font(ui, .Mono, code_medium ? FONT_MONO_MEDIUM_DATA : FONT_MONO_DATA, f32(cell_w) / 0.6 * CODE_GLYPH_SCALE, CODE_GAMMA)
	bake_font(ui, .Small, FONT_SANS_DATA, 13)
	bake_font(ui, .Large, FONT_BOLD_DATA, 26)
	SDL.RenderSetScale(ui.renderer, ui.scale, ui.scale)
}

// Effective scale for a window of this physical size: what the user wants, but never so big that the panels
// (about 1000 x 620 logical units) stop fitting. Quantised to 5 % steps so resizing does not rebake constantly.
ui_apply_scale :: proc(ui: ^UI, phys_w, phys_h: i32) {
	eff := min(ui.want, f32(phys_w) / 1000, f32(phys_h) / 620)
	eff = max(math.floor(eff * 20) / 20, 1)
	if abs(eff - ui.scale) > 0.001 {
		ui.scale = eff
		bake_fonts(ui)
	}
}

UI_SCALES :: [?]f32{1, 1.1, 1.25, 1.5, 1.75, 2}

ui_set_want :: proc(want: f32) {
	ed.ui.want = clamp(want, 1, 2)
	save_prefs()
	set_status("UI scale %d%%", int(ed.ui.want * 100 + 0.5))
}

ui_zoom_step :: proc(dir: int) {
	s := UI_SCALES
	best := 0
	for v, i in s { if abs(v - ed.ui.want) < abs(s[best] - ed.ui.want) { best = i } }
	ui_set_want(s[clamp(best + dir, 0, len(s) - 1)])
}

prefs_file :: proc() -> string { return fmt.aprintf("%s/.nuvia/editor.txt", home_dir()) }

load_prefs :: proc() {
	data, ok := engine.read_file(prefs_file(), context.temp_allocator)
	if !ok { return }
	for line in strings.split_lines(string(data), context.temp_allocator) {
		if eq := strings.index_byte(line, '='); eq >= 0 { menus_prefs_load(strings.trim_space(line[:eq]), strings.trim_space(line[eq + 1:])) }
		if strings.has_prefix(line, "ui_scale") {
			if eq := strings.index_byte(line, '='); eq >= 0 {
				if v, vok := strconv.parse_f32(strings.trim_space(line[eq + 1:])); vok { ed.ui.want = clamp(v, 1, 2); ed.ui.scale = 1 }
			}
		} else if strings.has_prefix(line, "language") {
			if eq := strings.index_byte(line, '='); eq >= 0 { lang.want = strings.clone(strings.trim_space(line[eq + 1:])) }
		}
	}
}

save_prefs :: proc() {
	f := prefs_file()
	os.make_directory_all(filepath.dir(f))
	engine.write_file(f, transmute([]byte)fmt.tprintf("ui_scale = %.2f\nlanguage = %s\n%s", ed.ui.want, lang.want == "" ? "auto" : lang.want, menus_prefs_text()))
}

// Mouse position in UI (logical) units; `nil` outputs are allowed like SDL's.
mouse_state :: proc(x, y: ^i32) -> u32 {
	px, py: i32
	b := SDL.GetMouseState(&px, &py)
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
		set_clipboard = proc(_: rawptr, text: string) -> bool {
			SDL.SetClipboardText(clone_cstr(text))
			return true
		},
		get_clipboard = proc(_: rawptr) -> (string, bool) {
			t := SDL.GetClipboardText()
			if t == nil { return "", false }
			return string(t), true
		},
	)
	// the text-edit state needs allocators for its undo history (nil allocators crash on the 2nd keystroke)
	edit.init(&ui.ctx.textbox_state, context.allocator, context.allocator)

	if ui.scale < 0.5 { ui.scale = 1 }
	if ui.want < 0.5 { ui.want = ui.scale }
	bake_fonts(ui)
	icons_init(renderer)

	ctx := &ui.ctx
	ctx.style.font = mu.Font(&ui.fonts[.Sans])
	ctx.text_width = proc(font: mu.Font, str: string) -> i32 { return text_width(the_ui, (^UI_Font)(font), str) }
	ctx.text_height = proc(font: mu.Font) -> i32 { return (^UI_Font)(font).height }
	ctx.draw_frame = draw_frame

	st := ctx.style
	st.size = {72, 20}
	st.padding = 6
	st.spacing = 5
	st.indent = 16
	st.title_height = 28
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

	// the SDL renderer draws in the editor window: smooth scaling off, alpha blending on
	SDL.SetRenderDrawBlendMode(renderer, .BLEND)
}

clone_cstr :: proc(s: string) -> cstring {
	// SDL copies the clipboard text, so a temp allocation is enough
	return cstring(raw_data(append_nul(s)))
}

append_nul :: proc(s: string) -> []byte {
	b := make([]byte, len(s) + 1, context.temp_allocator)
	copy(b, s)
	return b
}

// ---------------- text ----------------

glyph_index :: proc(r: rune) -> int {
	if r < FIRST_CHAR || r >= FIRST_CHAR + NUM_CHARS { return int('?') - FIRST_CHAR }
	return int(r) - FIRST_CHAR
}

// The baked glyph for a rune and the atlas it lives in.
glyph_of :: proc(f: ^UI_Font, r: rune) -> (tt.bakedchar, ^SDL.Texture) {
	if r >= CYR_FIRST && r < CYR_FIRST + CYR_NUM && f.cyr_tex != nil { return f.cyr[int(r) - CYR_FIRST], f.cyr_tex }
	if r >= 0x2000 && f.dyn.em_px > 0 {
		if gl, ok := cjk_glyph(&f.dyn, r); ok { return gl.ch, gl.tex }
	}
	return f.chars[glyph_index(r)], f.tex
}

text_width :: proc(ui: ^UI, f: ^UI_Font, s: string) -> i32 {
	w: f32
	for r in s { ch, _ := glyph_of(f, r); w += ch.xadvance }
	return i32(math.ceil(w / ui.scale))
}

// Draws `s` with its top-left corner at (x, y) (UI units). Glyphs land on whole physical pixels.
draw_text :: proc(ui: ^UI, id: Font_Id, x, y: i32, s: string, c: [4]u8) -> i32 {
	f := &ui.fonts[id]
	sc := ui.scale
	SDL.SetTextureColorMod(f.tex, c[0], c[1], c[2])
	SDL.SetTextureAlphaMod(f.tex, c[3])
	if f.cyr_tex != nil {
		SDL.SetTextureColorMod(f.cyr_tex, c[0], c[1], c[2])
		SDL.SetTextureAlphaMod(f.cyr_tex, c[3])
	}
	for p in f.dyn.pages {
		SDL.SetTextureColorMod(p.tex, c[0], c[1], c[2])
		SDL.SetTextureAlphaMod(p.tex, c[3])
	}
	pen := f32(x) * sc
	base := f32(y) * sc + math.round(f.ascent)
	for r in s {
		ch, tex := glyph_of(f, r)
		w, h := i32(ch.x1 - ch.x0), i32(ch.y1 - ch.y0)
		if w > 0 && h > 0 {
			src := SDL.Rect{i32(ch.x0), i32(ch.y0), w, h}
			dst := SDL.FRect{math.round(pen + ch.xoff) / sc, math.round(base + ch.yoff) / sc, f32(w) / sc, f32(h) / sc}
			SDL.RenderCopyF(ui.renderer, tex, &src, &dst)
		}
		pen += ch.xadvance
	}
	return i32(math.ceil(pen / sc)) - x
}

// Fixed-width text (code editor): one cell per character.
ui_glyph :: proc(ui: ^UI, ch: u8, x, y: i32, c: [4]u8) {
	f := &ui.fonts[.Mono]
	sc := ui.scale
	g := f.chars[glyph_index(rune(ch))]
	w, h := i32(g.x1 - g.x0), i32(g.y1 - g.y0)
	if w <= 0 || h <= 0 { return }
	SDL.SetTextureColorMod(f.tex, c[0], c[1], c[2])
	SDL.SetTextureAlphaMod(f.tex, c[3])
	src := SDL.Rect{i32(g.x0), i32(g.y0), w, h}
	dst := SDL.FRect{math.round(f32(x) * sc + g.xoff) / sc, math.round(f32(y) * sc + f.ascent + g.yoff) / sc, f32(w) / sc, f32(h) / sc}
	SDL.RenderCopyF(ui.renderer, f.tex, &src, &dst)
}

// The same for any character (Latin-1 accents, Cyrillic, CJK...). Characters wider than a cell are squeezed into it so that
// the cursor and selection maths (one cell per character) stay valid.
ui_glyph_rune :: proc(ui: ^UI, r: rune, x, y: i32, c: [4]u8) {
	if r < 0x80 { ui_glyph(ui, u8(r), x, y, c); return }
	f := &ui.fonts[.Mono]
	sc := ui.scale
	g, tex := glyph_of(f, r)
	w, h := i32(g.x1 - g.x0), i32(g.y1 - g.y0)
	if w <= 0 || h <= 0 || tex == nil { return }
	SDL.SetTextureColorMod(tex, c[0], c[1], c[2])
	SDL.SetTextureAlphaMod(tex, c[3])
	src := SDL.Rect{i32(g.x0), i32(g.y0), w, h}
	k := f32(1)
	if g.xadvance > f32(cell_w) * sc * 1.05 { k = f32(cell_w) * sc / g.xadvance } // wide glyph: scale down to one cell
	dst := SDL.FRect{(math.round(f32(x) * sc) + g.xoff * k) / sc, (math.round(f32(y) * sc) + f.ascent + g.yoff * k) / sc, f32(w) * k / sc, f32(h) * k / sc}
	SDL.RenderCopyF(ui.renderer, tex, &src, &dst)
}

ui_text_mono :: proc(ui: ^UI, x, y: i32, s: string, c: [4]u8) {
	px := x
	for ch in s {
		ui_glyph_rune(ui, ch, px, y, c)
		px += i32(cell_w)
	}
}

// ---------------- primitives ----------------

fill_rect :: proc(r: ^SDL.Renderer, x, y, w, h: i32, c: [4]u8) {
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
		if !mouse_over_viewport { mu.input_scroll(ctx, e.wheel.x * 30, e.wheel.y * -30) }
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
		if e.type == .MOUSEBUTTONDOWN && btn == .LEFT { ed.lmb_latch = true }
		if e.type == .MOUSEBUTTONDOWN { mu.input_mouse_down(ctx, bx, by, btn) } else { mu.input_mouse_up(ctx, bx, by, btn) }
	case .KEYDOWN, .KEYUP:
		k: mu.Key
		#partial switch e.key.keysym.sym {
		case .LSHIFT, .RSHIFT: k = .SHIFT
		case .LCTRL, .RCTRL:   k = .CTRL
		case .LALT, .RALT:     k = .ALT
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
			fill_rect(r, v.rect.x, v.rect.y, v.rect.w, v.rect.h, {v.color.r, v.color.g, v.color.b, v.color.a})
		case ^mu.Command_Text:
			f := (^UI_Font)(v.font)
			id := Font_Id.Sans
			if f == &ui.fonts[.Bold] { id = .Bold } else if f == &ui.fonts[.Small] { id = .Small } else if f == &ui.fonts[.Mono] { id = .Mono } else if f == &ui.fonts[.Large] { id = .Large }
			draw_text(ui, id, v.pos.x, v.pos.y, v.str, {v.color.r, v.color.g, v.color.b, v.color.a})
		case ^mu.Command_Icon:
			draw_icon(r, v.id, v.rect, {v.color.r, v.color.g, v.color.b, v.color.a})
		case ^mu.Command_Jump:
		}
	}
	SDL.RenderSetClipRect(r, nil)
}

// ---------------- tooltips ----------------

// Call right after a widget with its id / rect / hover state; shows `text` after the pointer rests on it.
ui_tip :: proc(ui: ^UI, id: mu.Id, rect: mu.Rect, hovered: bool, text: string) {
	if !hovered { return }
	if ui.tip_id != id { ui.tip_id, ui.tip_since = id, SDL.GetTicks64() }
	ui.tip_text, ui.tip_rect, ui.tip_seen = text, rect, true
}

// Frame start: forget the tooltip unless a widget re-requests it this frame.
ui_tip_begin :: proc(ui: ^UI) { ui.tip_seen = false }

ui_tip_end :: proc(ui: ^UI, win_w, win_h: i32) {
	if !ui.tip_seen { ui.tip_id = 0; return }
	if SDL.GetTicks64() - ui.tip_since < 450 || ui.tip_text == "" { return }
	w := text_width(ui, &ui.fonts[.Sans], ui.tip_text) + 24
	h: i32 = 32
	x := clamp(ui.tip_rect.x + ui.tip_rect.w / 2 - w / 2, 4, win_w - w - 4)
	y := ui.tip_rect.y + ui.tip_rect.h + 6
	if y + h > win_h { y = ui.tip_rect.y - h - 6 }
	fill_round(ui.renderer, x - 1, y - 1, w + 2, h + 2, 5, C_BORDER)
	fill_round(ui.renderer, x, y, w, h, 4, {14, 16, 21, 250})
	draw_text(ui, .Sans, x + 12, y + 6, ui.tip_text, C_TEXT)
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
	if !enabled { col = {90, 95, 110, 255} } else if active { col = {150, 190, 255, 255} }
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

// Draws one of the vector icons into `rc`. Designed on a 16x16 grid.
draw_icon :: proc(r: ^SDL.Renderer, id: mu.Icon, rc: mu.Rect, col: [4]u8) {
	if draw_svg_icon(r, id, rc, col) { return }
	s := f32(min(min(rc.w, rc.h), 22)) / 16
	if s <= 0 { return }
	ox := f32(rc.x) + (f32(rc.w) - 16 * s) / 2
	oy := f32(rc.y) + (f32(rc.h) - 16 * s) / 2
	p := proc(ox, oy, s, x, y: f32) -> [2]f32 { return {ox + x * s, oy + y * s} }
	R :: proc(r: ^SDL.Renderer, ox, oy, s, x, y, w, h: f32, c: [4]u8) {
		fill_rect(r, i32(math.round(ox + x * s)), i32(math.round(oy + y * s)), max(i32(math.round(w * s)), 1), max(i32(math.round(h * s)), 1), c)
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
		R(r, ox, oy, s, 4.5, 2, 6, 4, {20, 22, 28, 200}); R(r, ox, oy, s, 4.5, 9, 7, 5, {20, 22, 28, 200})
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
