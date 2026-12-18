package engine

import "core:fmt"
import "core:strings"
import SDL "vendor:sdl2"
import easy "vendor:stb/easy_font"
import tt "vendor:stb/truetype"

// Text rendering.
//  - Built-in font: stb_easy_font (ASCII only, no font file needed; accents are folded: á -> a).
//    It is a rough debug font. Real games should ship a .ttf.
//  - TTF fonts: baked with stb_truetype into an atlas covering Latin-1 (U+0020..U+00FF, so Spanish works).

FIRST_CHAR :: 32
NUM_CHARS  :: 224 // 32..255

Font :: struct {
	builtin:  bool,
	size:     f32,
	tex:      ^Texture,
	chars:    [NUM_CHARS]tt.bakedchar,
	pw, ph:   i32,
	ascent:   f32,
	line_h:   f32,
}

Glyph :: struct { p0, p1, uv0, uv1: Vec2 }

Text_Align :: enum { Left, Center, Right }

Text_Layout :: struct {
	glyphs: [dynamic]Glyph,
	size:   Vec2, // bounding box of the laid-out text
}

fonts: map[string]^Font

builtin_scale :: proc(size: f32) -> f32 { return size / 10 }

get_font :: proc(path: string, size: int) -> ^Font {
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
		return get_font("", size) // fall back to the built-in font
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
		r := tt.BakeFontBitmap(raw_data(data), 0, px, raw_data(pixels), dim, dim, FIRST_CHAR, NUM_CHARS, &f.chars[0])
		if r > 0 { break }
		dim *= 2
	}
	if dim > 4096 { fmt.eprintfln("font too large to bake: %s @ %v px", path, px); return false }
	f.pw, f.ph = dim, dim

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

// Folds accented Latin letters to ASCII for the built-in font.
fold_ascii :: proc(r: rune) -> u8 {
	switch r {
	case 32 ..= 126: return u8(r)
	case 'á', 'à', 'ä', 'â', 'ã': return 'a'
	case 'Á', 'À', 'Ä', 'Â', 'Ã': return 'A'
	case 'é', 'è', 'ë', 'ê': return 'e'
	case 'É', 'È', 'Ë', 'Ê': return 'E'
	case 'í', 'ì', 'ï', 'î': return 'i'
	case 'Í', 'Ì', 'Ï', 'Î': return 'I'
	case 'ó', 'ò', 'ö', 'ô', 'õ': return 'o'
	case 'Ó', 'Ò', 'Ö', 'Ô', 'Õ': return 'O'
	case 'ú', 'ù', 'ü', 'û': return 'u'
	case 'Ú', 'Ù', 'Ü', 'Û': return 'U'
	case 'ñ': return 'n'
	case 'Ñ': return 'N'
	case 'ç': return 'c'
	case 'Ç': return 'C'
	case '¿': return '?'
	case '¡': return '!'
	}
	return '?'
}

line_width :: proc(f: ^Font, line: string) -> f32 {
	if f.builtin {
		buf := make([dynamic]byte, context.temp_allocator)
		for r in line { append(&buf, fold_ascii(r)) }
		return f32(easy.width(string(buf[:]))) * builtin_scale(f.size)
	}
	w: f32
	for r in line {
		idx := int(r) - FIRST_CHAR
		if idx < 0 || idx >= NUM_CHARS { idx = int('?') - FIRST_CHAR }
		w += f.chars[idx].xadvance
	}
	return w
}

// Lays out `text` (may contain '\n'); `box_w` > 0 aligns lines inside that width.
// Result lives in the temp allocator.
layout_text :: proc(f: ^Font, text: string, align: Text_Align, box_w: f32) -> Text_Layout {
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
			buf := make([dynamic]byte, context.temp_allocator)
			for r in l { append(&buf, fold_ascii(r)) }
			quads := make([]easy.Quad, 256 + len(buf) * 40, context.temp_allocator)
			n := easy.print(off_x, top, string(buf[:]), {255, 255, 255, 255}, quads, builtin_scale(f.size))
			for q in quads[:n] {
				append(&out.glyphs, Glyph{p0 = {q.tl.v.x, q.tl.v.y}, p1 = {q.br.v.x, q.br.v.y}})
			}
		} else {
			x := off_x
			y := top + f.ascent
			for r in l {
				idx := int(r) - FIRST_CHAR
				if idx < 0 || idx >= NUM_CHARS { idx = int('?') - FIRST_CHAR }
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
	handle: ^SDL.Texture
	if f.tex != nil { handle = f.tex.handle }
	SDL.RenderGeometry(g.renderer, handle, raw_data(verts[:]), i32(len(verts)), raw_data(idx[:]), i32(len(idx)))
}
