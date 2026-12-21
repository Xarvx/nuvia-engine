package engine

import "core:fmt"
import "core:strings"
import SDL "vendor:sdl2"
import easy "vendor:stb/easy_font"
import tt "vendor:stb/truetype"
import "../uni"

// Text rendering.
//  - Built-in font: stb_easy_font (ASCII only, no font file needed; accents are drawn as small marks over the base letter).
//    It is a rough debug font. Real games should ship a .ttf.
//  - TTF fonts: baked with stb_truetype into an atlas covering Latin-1 (U+0020..U+00FF, so Spanish works).

FIRST_CHAR :: 32
NUM_CHARS  :: 224 // 32..255

// Alphabets beyond Latin-1 (Japanese, Chinese, Korean, Cyrillic, Greek...) are rasterised on demand into small atlas pages
// (DYN_PAGE x DYN_PAGE, up to DYN_MAX_PAGES), looking each character up in the font itself and then in the project's
// `font_fallback` list (project.nuvia: font_fallback = NotoSansJP.ttf, NotoSans.ttf). Latin-1 stays in the baked atlas.
DYN_PAGE      :: 1024
DYN_MAX_PAGES :: 8

Face :: struct { data: []byte, info: tt.fontinfo, hb: rawptr } // hb: the HarfBuzz font (shaping.odin), made on first use

Dyn_Glyph :: struct {
	tex:      ^Texture,
	uv0, uv1: Vec2,
	off0, off1: Vec2, // quad corners relative to the pen position on the baseline
	advance:  f32,
	face:     int,
}

Atlas_Page :: struct { tex: ^Texture, x, y, row_h: i32 }

Font :: struct {
	faces:    [dynamic]Face,        // [0] = this font, then the project's fallbacks (loaded when first needed)
	fb_loaded: bool,
	fb_epoch:  int,                 // which list of fallbacks (per language) the faces were loaded for
	dyn:      map[rune]Dyn_Glyph,
	dyn_gid:  map[u64]Dyn_Glyph,    // glyphs by (face, glyph id): the output of the shaper
	pages:    [dynamic]Atlas_Page,
	dyn_full: bool,
	builtin:  bool,
	size:     f32,
	tex:      ^Texture,
	chars:    [NUM_CHARS]tt.bakedchar,
	pw, ph:   i32,
	ascent:   f32,
	line_h:   f32,
}

Glyph :: struct { p0, p1, uv0, uv1: Vec2, tex: ^Texture } // tex nil = the font's own atlas (or solid quad for the built-in font)

Text_Align :: enum { Left, Center, Right }

Text_Layout :: struct {
	glyphs: [dynamic]Glyph,
	size:   Vec2, // bounding box of the laid-out text
}

fonts: map[string]^Font

builtin_scale :: proc(size: f32) -> f32 { return size / 10 }

// The font for a Label: `path`, or the current language's font when the Label has none (font_i18n.odin).
get_font :: proc(path: string, size: int) -> ^Font { return get_font_raw(language_font(path), size) }

get_font_raw :: proc(path: string, size: int) -> ^Font {
	px := f32(max(size, 4))
	key := fmt.tprintf("%s@%d", normalize_path(path), size)
	if f, ok := fonts[key]; ok { return f }

	f := new(Font)
	f.size = px
	if path == "" {
		f.builtin = true
		f.line_h = 12 * builtin_scale(px)
		f.ascent = 0
	} else if !bake_ttf(f, path, px) {
		free(f)
		return get_font_raw("", size) // fall back to the built-in font
	}
	fonts[strings.clone(key)] = f
	return f
}

bake_ttf :: proc(f: ^Font, path: string, px: f32) -> bool {
	data, ok := vfs_read(path)
	if !ok { fmt.eprintfln("font not found: %s", path); return false }

	asc, desc, gap: f32
	tt.GetScaledFontVMetrics(raw_data(data), 0, px, &asc, &desc, &gap)
	f.ascent = asc
	f.line_h = asc - desc + gap

	dim: i32 = 256
	pixels: []byte
	for dim <= 4096 {
		pixels = make([]byte, int(dim * dim), context.temp_allocator)
		r := tt.BakeFontBitmap(raw_data(data), tt.GetFontOffsetForIndex(raw_data(data), 0), px, raw_data(pixels), dim, dim, FIRST_CHAR, NUM_CHARS, &f.chars[0])
		if r > 0 { break }
		dim *= 2
	}
	if dim > 4096 { fmt.eprintfln("font too large to bake: %s @ %v px", path, px); return false }
	f.pw, f.ph = dim, dim
	face: Face
	face.data = data
	if tt.InitFont(&face.info, raw_data(data), tt.GetFontOffsetForIndex(raw_data(data), 0)) { append(&f.faces, face) }

	tex := new(Texture)
	tex.size = {f32(dim), f32(dim)}
	if g.renderer != nil {
		rgba := make([]byte, int(dim * dim) * 4, context.temp_allocator)
		for i in 0 ..< int(dim * dim) {
			rgba[i * 4 + 0], rgba[i * 4 + 1], rgba[i * 4 + 2], rgba[i * 4 + 3] = 255, 255, 255, pixels[i]
		}
		surf := SDL.CreateRGBSurfaceWithFormatFrom(raw_data(rgba), dim, dim, 32, dim * 4, u32(SDL.PixelFormatEnum.RGBA32))
		if surf != nil {
			SDL.SetHint(SDL.HINT_RENDER_SCALE_QUALITY, "1") // smooth glyphs
			tex.handle = SDL.CreateTextureFromSurface(g.renderer, surf)
			SDL.SetHint(SDL.HINT_RENDER_SCALE_QUALITY, "0")
			SDL.SetTextureBlendMode(tex.handle, .BLEND)
			SDL.FreeSurface(surf)
		}
	}
	f.tex = tex
	return true
}

// The built-in font only has ASCII. Accented letters are drawn as the base letter plus a small mark (acute, tilde...)
// built from solid quads, so Spanish, Portuguese, French and German read correctly without shipping a font.
Mark :: enum u8 { None, Acute, Grave, Circumflex, Diaeresis, Tilde, Cedilla, Ring }

Mark_At :: struct { pos: int, mark: Mark, flip: bool } // `pos`: index of the base character in the ASCII buffer

fold_rune :: proc(r: rune) -> (base: u8, mark: Mark, flip: bool) {
	switch r {
	case 32 ..= 126: return u8(r), .None, false
	case 'á': return 'a', .Acute, false
	case 'à': return 'a', .Grave, false
	case 'ä': return 'a', .Diaeresis, false
	case 'â': return 'a', .Circumflex, false
	case 'ã': return 'a', .Tilde, false
	case 'å': return 'a', .Ring, false
	case 'Á': return 'A', .Acute, false
	case 'À': return 'A', .Grave, false
	case 'Ä': return 'A', .Diaeresis, false
	case 'Â': return 'A', .Circumflex, false
	case 'Ã': return 'A', .Tilde, false
	case 'Å': return 'A', .Ring, false
	case 'é': return 'e', .Acute, false
	case 'è': return 'e', .Grave, false
	case 'ë': return 'e', .Diaeresis, false
	case 'ê': return 'e', .Circumflex, false
	case 'É': return 'E', .Acute, false
	case 'È': return 'E', .Grave, false
	case 'Ë': return 'E', .Diaeresis, false
	case 'Ê': return 'E', .Circumflex, false
	case 'í': return 'i', .Acute, false
	case 'ì': return 'i', .Grave, false
	case 'ï': return 'i', .Diaeresis, false
	case 'î': return 'i', .Circumflex, false
	case 'Í': return 'I', .Acute, false
	case 'Ì': return 'I', .Grave, false
	case 'Ï': return 'I', .Diaeresis, false
	case 'Î': return 'I', .Circumflex, false
	case 'ó': return 'o', .Acute, false
	case 'ò': return 'o', .Grave, false
	case 'ö': return 'o', .Diaeresis, false
	case 'ô': return 'o', .Circumflex, false
	case 'õ': return 'o', .Tilde, false
	case 'Ó': return 'O', .Acute, false
	case 'Ò': return 'O', .Grave, false
	case 'Ö': return 'O', .Diaeresis, false
	case 'Ô': return 'O', .Circumflex, false
	case 'Õ': return 'O', .Tilde, false
	case 'ú': return 'u', .Acute, false
	case 'ù': return 'u', .Grave, false
	case 'ü': return 'u', .Diaeresis, false
	case 'û': return 'u', .Circumflex, false
	case 'Ú': return 'U', .Acute, false
	case 'Ù': return 'U', .Grave, false
	case 'Ü': return 'U', .Diaeresis, false
	case 'Û': return 'U', .Circumflex, false
	case 'ñ': return 'n', .Tilde, false
	case 'Ñ': return 'N', .Tilde, false
	case 'ç': return 'c', .Cedilla, false
	case 'Ç': return 'C', .Cedilla, false
	case 'ý', 'ÿ': return 'y', .Acute, false
	case '¿': return '?', .None, true
	case '¡': return '!', .None, true
	case '«', '»': return '"', .None, false
	case '–', '—': return '-', .None, false
	case '’', '‘': return '\'', .None, false
	}
	return '?', .None, false
}

// ASCII bytes the built-in font prints for `line`, plus where the extra marks go. ß becomes "ss".
builtin_text :: proc(line: string) -> (buf: []byte, marks: [dynamic]Mark_At) {
	b := make([dynamic]byte, context.temp_allocator)
	marks = make([dynamic]Mark_At, context.temp_allocator)
	for r in line {
		if r == 'ß' { append(&b, 's', 's'); continue }
		base, mark, flip := fold_rune(r)
		if mark != .None || flip { append(&marks, Mark_At{len(b), mark, flip}) }
		append(&b, base)
	}
	return b[:], marks
}

// Quads for one mark over/under a character cell [x, x + cw] whose line starts at `top`.
add_mark_quads :: proc(out: ^[dynamic]Glyph, m: Mark, x, cw, top, s: f32, lift: f32) {
	cx := x + cw * 0.5 - 0.5 * s
	rect :: proc(out: ^[dynamic]Glyph, x0, y0, x1, y1: f32) { append(out, Glyph{p0 = {x0, y0}, p1 = {x1, y1}}) }
	y := top + (0.4 - lift) * s
	switch m {
	case .None:
	case .Acute:      rect(out, cx + 0.8 * s, y, cx + 1.8 * s, y + 1.1 * s); rect(out, cx, y + 1.1 * s, cx + 1.0 * s, y + 2.1 * s)
	case .Grave:      rect(out, cx - 0.4 * s, y, cx + 0.6 * s, y + 1.1 * s); rect(out, cx + 0.4 * s, y + 1.1 * s, cx + 1.4 * s, y + 2.1 * s)
	case .Circumflex: rect(out, cx, y, cx + 1.0 * s, y + 1.0 * s); rect(out, cx - 0.9 * s, y + 1.0 * s, cx + 0.1 * s, y + 2.0 * s); rect(out, cx + 0.9 * s, y + 1.0 * s, cx + 1.9 * s, y + 2.0 * s)
	case .Diaeresis:  rect(out, cx - 0.7 * s, y + 0.5 * s, cx + 0.3 * s, y + 1.5 * s); rect(out, cx + 0.8 * s, y + 0.5 * s, cx + 1.8 * s, y + 1.5 * s)
	case .Tilde:      rect(out, cx - 1.0 * s, y + 1.1 * s, cx, y + 2.0 * s); rect(out, cx, y + 0.3 * s, cx + 1.0 * s, y + 1.3 * s); rect(out, cx + 1.0 * s, y + 1.1 * s, cx + 2.0 * s, y + 2.0 * s)
	case .Cedilla:    rect(out, cx, top + 9.6 * s, cx + 1.0 * s, top + 10.6 * s); rect(out, cx - 0.8 * s, top + 10.6 * s, cx + 0.2 * s, top + 11.6 * s)
	case .Ring:       rect(out, cx - 0.4 * s, y + 0.2 * s, cx + 1.4 * s, y + 1.9 * s)
	}
}

// Loads the project's fallback fonts once (only when a character outside Latin-1 is needed).
load_fallbacks :: proc(f: ^Font) {
	list := fallback_fonts()
	if f.fb_loaded && f.fb_epoch == fallback_epoch { return }
	if f.fb_loaded { // the language changed: drop the old fallback faces and everything drawn with them
		for len(f.faces) > 1 { pop(&f.faces) }
		clear(&f.dyn)
		clear(&f.dyn_gid)
		for &pg in f.pages { pg.x, pg.y, pg.row_h = 0, 0, 0 }
		f.dyn_full = false
	}
	f.fb_loaded = true
	f.fb_epoch = fallback_epoch
	for p in list {
		data, ok := vfs_read(p)
		if !ok { fmt.eprintfln("fallback font not found: %s", p); continue }
		face: Face
		face.data = data
		if tt.InitFont(&face.info, raw_data(data), tt.GetFontOffsetForIndex(raw_data(data), 0)) { append(&f.faces, face) } else { fmt.eprintfln("not a font: %s", p) }
	}
}

// A new atlas page; false when the limit is reached (the character is then drawn as '?').
new_page :: proc(f: ^Font) -> bool {
	if len(f.pages) >= DYN_MAX_PAGES {
		if !f.dyn_full { f.dyn_full = true; fmt.eprintfln("font atlas full (%d pages): remaining characters show as '?'", DYN_MAX_PAGES) }
		return false
	}
	tex := new(Texture)
	tex.size = {DYN_PAGE, DYN_PAGE}
	if g.renderer != nil {
		tex.handle = SDL.CreateTexture(g.renderer, .RGBA32, .STATIC, DYN_PAGE, DYN_PAGE)
		if tex.handle != nil {
			SDL.SetTextureBlendMode(tex.handle, .BLEND)
			clear_px := make([]byte, DYN_PAGE * DYN_PAGE * 4, context.temp_allocator) // transparent white
			for i in 0 ..< DYN_PAGE * DYN_PAGE { clear_px[i * 4], clear_px[i * 4 + 1], clear_px[i * 4 + 2] = 255, 255, 255 }
			SDL.UpdateTexture(tex.handle, nil, raw_data(clear_px), DYN_PAGE * 4)
		}
	}
	append(&f.pages, Atlas_Page{tex = tex})
	return true
}

// The glyph for a character outside the baked range: found in the first face that has it, rasterised once and cached.
dyn_glyph :: proc(f: ^Font, r: rune) -> (^Dyn_Glyph, bool) {
	if gl, ok := &f.dyn[r]; ok { return gl, true }
	if len(f.faces) == 0 { return nil, false }
	load_fallbacks(f)
	fi := -1
	for &face, i in f.faces { if tt.FindGlyphIndex(&face.info, r) != 0 { fi = i; break } }
	if fi < 0 { return nil, false }
	face := &f.faces[fi]
	sc := tt.ScaleForPixelHeight(&face.info, f.size)
	if fi > 0 { // fallback faces: same em size as the main font (their ascent+descent differ a lot: Arabic would look tiny)
		main := &f.faces[0].info
		em_px := tt.ScaleForPixelHeight(main, f.size) / tt.ScaleForMappingEmToPixels(main, 1)
		sc = em_px * tt.ScaleForMappingEmToPixels(&face.info, 1)
	}
	adv, lsb: i32
	tt.GetCodepointHMetrics(&face.info, r, &adv, &lsb)
	x0, y0, x1, y1: i32
	tt.GetCodepointBitmapBox(&face.info, r, sc, sc, &x0, &y0, &x1, &y1)
	gw, gh := x1 - x0, y1 - y0
	gl := Dyn_Glyph{advance = f32(adv) * sc, face = fi}
	if gw > 0 && gh > 0 {
		if gw + 2 > DYN_PAGE || gh + 2 > DYN_PAGE { return nil, false }
		if len(f.pages) == 0 && !new_page(f) { return nil, false }
		pg := &f.pages[len(f.pages) - 1]
		if pg.x + gw + 1 > DYN_PAGE { pg.x, pg.y, pg.row_h = 0, pg.y + pg.row_h + 1, 0 } // next shelf
		if pg.y + gh + 1 > DYN_PAGE {
			if !new_page(f) { return nil, false }
			pg = &f.pages[len(f.pages) - 1]
		}
		bmp := make([]byte, int(gw * gh), context.temp_allocator)
		tt.MakeCodepointBitmap(&face.info, raw_data(bmp), gw, gh, gw, sc, sc, r)
		if pg.tex.handle != nil {
			rgba := make([]byte, int(gw * gh) * 4, context.temp_allocator)
			for i in 0 ..< int(gw * gh) { rgba[i * 4], rgba[i * 4 + 1], rgba[i * 4 + 2], rgba[i * 4 + 3] = 255, 255, 255, bmp[i] }
			SDL.UpdateTexture(pg.tex.handle, &SDL.Rect{pg.x, pg.y, gw, gh}, raw_data(rgba), gw * 4)
		}
		gl.tex = pg.tex
		gl.uv0 = {f32(pg.x) / DYN_PAGE, f32(pg.y) / DYN_PAGE}
		gl.uv1 = {f32(pg.x + gw) / DYN_PAGE, f32(pg.y + gh) / DYN_PAGE}
		gl.off0, gl.off1 = {f32(x0), f32(y0)}, {f32(x1), f32(y1)}
		pg.x += gw + 1
		pg.row_h = max(pg.row_h, gh)
	}
	f.dyn[r] = gl
	return &f.dyn[r], true
}

// Does the text need the extra alphabets (anything beyond Latin Extended-A)?
needs_unicode :: proc(s: string) -> bool {
	for r in s { if r > 0x24F { return true } }
	return false
}

line_width :: proc(f: ^Font, line: string) -> f32 {
	if f.builtin {
		buf, _ := builtin_text(line)
		return f32(easy.width(string(buf))) * builtin_scale(f.size)
	}
	if use_shaping(f, line) { if sl, ok := shape_line(f, line); ok { return sl.width } }
	w: f32
	for r in uni.visual(line) {
		idx := int(r) - FIRST_CHAR
		if idx < 0 || idx >= NUM_CHARS {
			if gl, ok := dyn_glyph(f, r); ok { w += gl.advance; continue }
			idx = int('?') - FIRST_CHAR
		}
		w += f.chars[idx].xadvance
	}
	return w
}

// Lays out `text` (may contain '\n'); `box_w` > 0 aligns lines inside that width.
// Result lives in the temp allocator.
layout_text :: proc(f: ^Font, text: string, align: Text_Align, box_w: f32) -> Text_Layout {
	if f.builtin && len(fallback_fonts()) > 0 && needs_unicode(text) { // the built-in font is ASCII only: use the first fallback font
		fb := get_font(fallback_fonts()[0], int(f.size))
		out := layout_text(fb, text, align, box_w)
		for &gl in out.glyphs { if gl.tex == nil { gl.tex = fb.tex } } // the caller draws with the built-in font: make each glyph carry its atlas
		return out
	}
	out := Text_Layout{glyphs = make([dynamic]Glyph, context.temp_allocator)}
	lines := strings.split(text, "\n", context.temp_allocator)

	widths := make([]f32, len(lines), context.temp_allocator)
	max_w: f32
	for l, i in lines { widths[i] = line_width(f, l); max_w = max(max_w, widths[i]) }
	width := box_w > 0 ? box_w : max_w

	for l, i in lines {
		off_x: f32
		switch align {
		case .Left:   off_x = 0
		case .Center: off_x = (width - widths[i]) * 0.5
		case .Right:  off_x = width - widths[i]
		}
		top := f32(i) * f.line_h
		if f.builtin {
			buf, marks := builtin_text(l)
			sc := builtin_scale(f.size)
			quads := make([]easy.Quad, 256 + len(buf) * 40, context.temp_allocator)
			n := easy.print(off_x, top, string(buf), {255, 255, 255, 255}, quads, sc)
			first := len(out.glyphs)
			for q in quads[:n] {
				append(&out.glyphs, Glyph{p0 = {q.tl.v.x, q.tl.v.y}, p1 = {q.br.v.x, q.br.v.y}})
			}
			for m in marks {
				x0 := off_x + f32(easy.width(string(buf[:m.pos]))) * sc
				cw := f32(easy.width(string(buf[:m.pos + 1]))) * sc - (x0 - off_x)
				if m.flip { // ¿ ¡: the same glyph upside down (mirror its quads around the middle of the cell)
					lo, hi := x0 - 0.01, x0 + cw + 0.01
					ymin, ymax := f32(1e9), f32(-1e9)
					for k := first; k < len(out.glyphs); k += 1 {
						gl := out.glyphs[k]
						if gl.p0.x >= lo && gl.p1.x <= hi { ymin = min(ymin, gl.p0.y); ymax = max(ymax, gl.p1.y) }
					}
					for k := first; k < len(out.glyphs); k += 1 {
						gl := &out.glyphs[k]
						if gl.p0.x >= lo && gl.p1.x <= hi {
							y0, y1 := ymin + ymax - gl.p1.y, ymin + ymax - gl.p0.y
							gl.p0.y, gl.p1.y = y0, y1
						}
					}
				} else {
					add_mark_quads(&out.glyphs, m.mark, x0, cw, top, sc, buf[m.pos] == 'i' ? 1.6 : 0) // the dot of an i needs room
				}
			}
		} else if use_shaping(f, l) {
			if sl, ok := shape_line(f, l); ok {
				layout_shaped(&out.glyphs, f, sl, off_x, top + f.ascent)
			}
		} else {
			x := off_x
			y := top + f.ascent
			prev_x, prev_adv: f32 // the previous letter: combining marks (Arabic tashkeel) are centred on it
			for r in uni.visual(l) {
				idx := int(r) - FIRST_CHAR
				if idx < 0 || idx >= NUM_CHARS {
					if gl, ok := dyn_glyph(f, r); ok {
						dx: f32
						if uni.is_mark(r) && gl.advance < 0.5 { dx = (prev_x + prev_adv * 0.5) - (x + (gl.off0.x + gl.off1.x) * 0.5) }
						if gl.tex != nil { append(&out.glyphs, Glyph{p0 = {x + dx + gl.off0.x, y + gl.off0.y}, p1 = {x + dx + gl.off1.x, y + gl.off1.y}, uv0 = gl.uv0, uv1 = gl.uv1, tex = gl.tex}) }
						if !uni.is_mark(r) { prev_x, prev_adv = x, gl.advance }
						x += gl.advance
						continue
					}
					idx = int('?') - FIRST_CHAR
				}
				q: tt.aligned_quad
				tt.GetBakedQuad(&f.chars[0], f.pw, f.ph, i32(idx), &x, &y, &q, true)
				if q.x1 > q.x0 { // skip empty glyphs (space)
					append(&out.glyphs, Glyph{p0 = {q.x0, q.y0}, p1 = {q.x1, q.y1}, uv0 = {q.s0, q.t0}, uv1 = {q.s1, q.t1}})
				}
			}
		}
	}
	out.size = {width, f32(len(lines)) * f.line_h}
	return out
}

// Draws a layout with transform `t`. The built-in font has no texture (solid quads).
draw_layout :: proc(t: Transform2D, f: ^Font, layout: Text_Layout, c: Color) {
	if len(layout.glyphs) == 0 { return }
	col := SDL.Color{u8(clamp(c.r, 0, 1) * 255), u8(clamp(c.g, 0, 1) * 255), u8(clamp(c.b, 0, 1) * 255), u8(clamp(c.a, 0, 1) * 255)}
	verts := make([dynamic]SDL.Vertex, 0, len(layout.glyphs) * 4, context.temp_allocator)
	idx := make([dynamic]i32, 0, len(layout.glyphs) * 6, context.temp_allocator)
	for gl in layout.glyphs {
		base := i32(len(verts))
		pts := [4]Vec2{gl.p0, {gl.p1.x, gl.p0.y}, gl.p1, {gl.p0.x, gl.p1.y}}
		uvs := [4]Vec2{gl.uv0, {gl.uv1.x, gl.uv0.y}, gl.uv1, {gl.uv0.x, gl.uv1.y}}
		for i in 0 ..< 4 {
			p := transform_xform(t, pts[i])
			append(&verts, SDL.Vertex{position = {p.x, p.y}, color = col, tex_coord = {uvs[i].x, uvs[i].y}})
		}
		append(&idx, base, base + 1, base + 2, base, base + 2, base + 3)
	}
	// one draw call per run of glyphs that share an atlas page
	start := 0
	for start < len(layout.glyphs) {
		tex := layout.glyphs[start].tex
		end := start
		for end < len(layout.glyphs) && layout.glyphs[end].tex == tex { end += 1 }
		handle: ^SDL.Texture
		if tex != nil { handle = tex.handle } else if f.tex != nil { handle = f.tex.handle }
		SDL.RenderGeometry(g.renderer, handle, raw_data(verts[:]), i32(len(verts)), raw_data(idx[start * 6:end * 6]), i32((end - start) * 6))
		start = end
	}
}
