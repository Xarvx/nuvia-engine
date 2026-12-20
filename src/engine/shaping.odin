package engine

import SDL "vendor:sdl2"
import tt "vendor:stb/truetype"
import "../uni"

// Complex-script shaping (Devanagari, Bengali, Tamil, Thai, Lao, Khmer...): the text of a line is shaped by HarfBuzz into glyph
// ids with their advances and offsets, and every glyph is rasterised by stb_truetype by id (not by character) into the same
// on-demand atlas pages as the other alphabets. Needs a build with NUVIA_HARFBUZZ=true (engine/hb.odin); otherwise
// `shaping_available()` is false and these scripts are drawn as loose glyphs.

Shaped_Glyph :: struct { gid: i32, face: int, adv, xoff, yoff: f32 }
Shaped_Line  :: struct { glyphs: []Shaped_Glyph, width: f32 }

shaping_available :: proc() -> bool { return HARFBUZZ }

// Scripts that need shaping (not Arabic/Hebrew, which `uni` handles).
needs_shaping :: proc(s: string) -> bool {
	for r in s { if rune_needs_shaping(r) { return true } }
	return false
}

rune_needs_shaping :: proc(r: rune) -> bool {
	switch {
	case r >= 0x0900 && r <= 0x0DFF: return true // Devanagari ... Sinhala
	case r >= 0x0E00 && r <= 0x0EFF: return true // Thai, Lao
	case r >= 0x0F00 && r <= 0x0FFF: return true // Tibetan
	case r >= 0x1000 && r <= 0x109F: return true // Myanmar
	case r >= 0x1780 && r <= 0x17FF: return true // Khmer
	}
	return false
}

// Script class of a character for splitting a line into runs: 0 = Latin / common, otherwise the block of the complex script.
// Spaces, punctuation, digits and joiners (ZWJ/ZWNJ) are neutral (-1) and stay with the run they are in.
script_class :: proc(r: rune) -> int {
	switch {
	case r >= 0x0900 && r <= 0x097F: return 1
	case r >= 0x0980 && r <= 0x09FF: return 2
	case r >= 0x0A00 && r <= 0x0A7F: return 3
	case r >= 0x0A80 && r <= 0x0AFF: return 4
	case r >= 0x0B00 && r <= 0x0B7F: return 5
	case r >= 0x0B80 && r <= 0x0BFF: return 6
	case r >= 0x0C00 && r <= 0x0C7F: return 7
	case r >= 0x0C80 && r <= 0x0CFF: return 8
	case r >= 0x0D00 && r <= 0x0D7F: return 9
	case r >= 0x0D80 && r <= 0x0DFF: return 10
	case r >= 0x0E00 && r <= 0x0E7F: return 11
	case r >= 0x0E80 && r <= 0x0EFF: return 12
	case r >= 0x0F00 && r <= 0x0FFF: return 13
	case r >= 0x1000 && r <= 0x109F: return 14
	case r >= 0x1780 && r <= 0x17FF: return 15
	case r == 0x200C || r == 0x200D: return -1
	case r < 0x80: if (r >= 'a' && r <= 'z') || (r >= 'A' && r <= 'Z') { return 0 }; return -1
	case r >= 0x2000 && r <= 0x206F: return -1
	}
	return 0
}

// Splits a line into runs of one script each (neutral characters join the run before them); calls `emit(run_text)` for each.
split_runs :: proc(line: string, allocator := context.temp_allocator) -> []string {
	runs := make([dynamic]string, allocator)
	start, cur := 0, -2
	for r, i in line {
		c := script_class(r)
		if c == -1 { continue }
		if cur == -2 { cur = c; continue }
		if c != cur { append(&runs, line[start:i]); start, cur = i, c }
	}
	if start < len(line) { append(&runs, line[start:]) }
	return runs[:]
}

// Pixels per font unit of face `fi`, so that every face has the main font's em size (see dyn_glyph).
face_scale :: proc(f: ^Font, fi: int) -> f32 {
	face := &f.faces[fi]
	if fi == 0 { return tt.ScaleForPixelHeight(&face.info, f.size) }
	main := &f.faces[0].info
	em_px := tt.ScaleForPixelHeight(main, f.size) / tt.ScaleForMappingEmToPixels(main, 1)
	return em_px * tt.ScaleForMappingEmToPixels(&face.info, 1)
}

// The face that has every character of the line (main font first, then the fallbacks); else the one with its first complex character.
shaping_face :: proc(f: ^Font, line: string) -> int {
	load_fallbacks(f)
	for &face, i in f.faces {
		all := true
		for r in line { if r != ' ' && tt.FindGlyphIndex(&face.info, r) == 0 { all = false; break } }
		if all { return i }
	}
	for r in line {
		if rune_needs_shaping(r) {
			for &face, i in f.faces { if tt.FindGlyphIndex(&face.info, r) != 0 { return i } }
		}
	}
	return 0
}

// A glyph by id (as given by the shaper), rasterised once and cached in the font's atlas pages.
dyn_glyph_id :: proc(f: ^Font, fi: int, gid: i32) -> (^Dyn_Glyph, bool) {
	key := u64(fi) << 32 | u64(u32(gid))
	if gl, ok := &f.dyn_gid[key]; ok { return gl, true }
	face := &f.faces[fi]
	sc := face_scale(f, fi)
	x0, y0, x1, y1: i32
	tt.GetGlyphBitmapBox(&face.info, gid, sc, sc, &x0, &y0, &x1, &y1)
	gw, gh := x1 - x0, y1 - y0
	gl := Dyn_Glyph{face = fi}
	if gw > 0 && gh > 0 {
		if gw + 2 > DYN_PAGE || gh + 2 > DYN_PAGE { return nil, false }
		if len(f.pages) == 0 && !new_page(f) { return nil, false }
		pg := &f.pages[len(f.pages) - 1]
		if pg.x + gw + 1 > DYN_PAGE { pg.x, pg.y, pg.row_h = 0, pg.y + pg.row_h + 1, 0 }
		if pg.y + gh + 1 > DYN_PAGE {
			if !new_page(f) { return nil, false }
			pg = &f.pages[len(f.pages) - 1]
		}
		bmp := make([]byte, int(gw * gh), context.temp_allocator)
		tt.MakeGlyphBitmap(&face.info, raw_data(bmp), gw, gh, gw, sc, sc, gid)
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
	f.dyn_gid[key] = gl
	return &f.dyn_gid[key], true
}

// Does this line go through the shaper? (complex script, no right-to-left text, HarfBuzz present)
use_shaping :: proc(f: ^Font, line: string) -> bool {
	return HARFBUZZ && !f.builtin && needs_shaping(line) && !uni.has_rtl(line)
}

// Appends the glyph quads of a shaped line starting at pen position (x, baseline y); returns the new x.
layout_shaped :: proc(out: ^[dynamic]Glyph, f: ^Font, sl: Shaped_Line, x0, y: f32) {
	x := x0
	for sg in sl.glyphs {
		if gl, ok := dyn_glyph_id(f, sg.face, sg.gid); ok && gl.tex != nil {
			append(out, Glyph{
				p0 = {x + sg.xoff + gl.off0.x, y - sg.yoff + gl.off0.y}, p1 = {x + sg.xoff + gl.off1.x, y - sg.yoff + gl.off1.y},
				uv0 = gl.uv0, uv1 = gl.uv1, tex = gl.tex,
			})
		}
		x += sg.adv
	}
}

shaping_info :: proc() -> string { return shaper_name() }
