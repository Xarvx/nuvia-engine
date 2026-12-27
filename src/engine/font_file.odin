package engine

import "core:math"
import tt "vendor:stb/truetype"

// Font files that can be trusted. stb_truetype reads where the file says without looking whether that is inside of it, and
// gives up (it ends the program) when it finds something it does not know. So everything is looked at here first: a font that
// is cut short, damaged or of another kind is told, and the game goes on.

@(private = "file")
u16_at :: proc(d: []byte, at: int) -> int { return at >= 0 && at + 2 <= len(d) ? int(d[at]) << 8 | int(d[at + 1]) : 0 }
@(private = "file")
u32_at :: proc(d: []byte, at: int) -> int { return u16_at(d, at) << 16 | u16_at(d, at + 2) }

// Gets a file that has been read ready to give letters. "" = it can be used.
font_start :: proc(f: ^Font_File) -> (problem: string) {
	CUT :: "it is cut short or damaged"
	d := f.data
	if len(d) < 12 { return "it is not a font" }
	switch string(d[:4]) {
	case "wOFF", "wOF2": return "it is a font for web pages (.woff): it has to be converted to .ttf"
	}
	start := int(tt.GetFontOffsetForIndex(raw_data(d), 0))
	if start < 0 { return "it is not a .ttf or .otf font" }
	if start + 12 > len(d) { return CUT }
	needed := 0
	for i in 0 ..< u16_at(d, start + 4) { // its tables
		entry := start + 12 + i * 16
		if entry + 16 > len(d) { return CUT }
		at, size := u32_at(d, entry + 8), u32_at(d, entry + 12)
		if at + size > len(d) { return CUT }
		least := 0
		switch string(d[entry:][:4]) {
		case "cmap": least = 4 + u16_at(d, at + 2) * 8
		case "head": least = 54
		case "hhea": least = 36
		case "hmtx": least = 4
		case "maxp": least = 6
		case: continue
		}
		if size < least { return CUT }
		needed += 1
	}
	if needed < 5 || !tt.InitFont(&f.info, raw_data(d), i32(start)) { return "it has no letters that can be drawn" }

	// where the numbers in those tables point to
	info := &f.info
	if i16(u16_at(d, int(info.hhea) + 4)) <= i16(u16_at(d, int(info.hhea) + 6)) || u16_at(d, int(info.head) + 18) == 0 { return CUT } // no height
	widths := u16_at(d, int(info.hhea) + 34)
	if widths == 0 || int(info.hmtx) + widths * 4 > len(d) { return CUT }
	if info.glyf != 0 {
		if info.indexToLocFormat > 1 || int(info.loca) + (int(info.numGlyphs) + 1) * (info.indexToLocFormat == 0 ? 2 : 4) > len(d) { return CUT }
	}
	m := int(info.index_map) // which glyph each character has
	if m <= 0 || m + 16 > len(d) { return CUT }
	switch u16_at(d, m) {
	case 0: if m + u16_at(d, m + 2) > len(d) { return CUT }
	case 6: if m + 10 + u16_at(d, m + 8) * 2 > len(d) { return CUT }
	case 12, 13: if m + 16 + u32_at(d, m + 12) * 12 > len(d) { return CUT }
	case 4:
		ranges := u16_at(d, m + 6) // in bytes: two for each range
		if m + 16 + ranges * 4 > len(d) || u16_at(d, m + 8) > ranges || u16_at(d, m + 12) > ranges { return CUT }
		for i := 0; i < ranges; i += 2 {
			last, first := u16_at(d, m + 14 + i), u16_at(d, m + 16 + ranges + i)
			offset := u16_at(d, m + 16 + ranges * 3 + i)
			if offset == 0 || first == 0xFFFF || first > last { continue }
			if m + 16 + ranges * 3 + i + offset + (last - first) * 2 + 2 > len(d) { return CUT }
		}
	case: return "its list of characters is of an old kind"
	}
	return ""
}

// The glyph of a character. 0 = it does not have it.
glyph_of :: proc(f: ^Font_File, r: rune) -> i32 {
	if r == 0xFFFF { return 0 } // many fonts have nonsense there
	n := tt.FindGlyphIndex(&f.info, r)
	return n > 0 && n < f.info.numGlyphs ? n : 0
}

// Draws a glyph: a picture in grays that just fits it, whose corner goes at `from` (from the pen; y goes down). It is empty
// when there is nothing to see. fits = false: what the file says about that glyph makes no sense.
glyph_picture :: proc(f: ^Font_File, glyph: i32, scale: f32) -> (gray: []byte, from, size: [2]i32, fits: bool) {
	if !outline_fits(f, int(glyph)) { return }
	verts: [^]tt.vertex
	n := tt.GetGlyphShape(&f.info, glyph, &verts)
	fits = true
	if n <= 0 { return }
	defer tt.FreeShape(&f.info, verts)
	// The box is measured. The file has it too, but in some fonts it is wrong, and then stb_truetype gives up.
	lo, hi := Vec2{max(f32), max(f32)}, Vec2{min(f32), min(f32)}
	for v in verts[:n] {
		points := [3]Vec2{{f32(v.x), f32(v.y)}, {f32(v.cx), f32(v.cy)}, {f32(v.cx1), f32(v.cy1)}}
		for p in points[:v.type == u8(tt.vmove.vcubic) ? 3 : v.type == u8(tt.vmove.vcurve) ? 2 : 1] {
			lo = {min(lo.x, p.x), min(lo.y, p.y)}
			hi = {max(hi.x, p.x), max(hi.y, p.y)}
		}
	}
	from = {i32(math.floor(lo.x * scale)), i32(math.floor(-hi.y * scale))}
	size = [2]i32{i32(math.ceil(hi.x * scale)), i32(math.ceil(-lo.y * scale))} - from
	if size.x <= 0 || size.y <= 0 || size.x > SHEET || size.y > SHEET { return }
	gray = make([]byte, int(size.x * size.y), context.temp_allocator)
	tt.Rasterize(&tt._bitmap{w = size.x, h = size.y, stride = size.x, pixels = raw_data(gray)}, 0.35, verts, n, scale, scale, 0, 0, from.x, from.y, true, f.info.userdata)
	return
}

// Is everything that draws a glyph inside the file, and written in a way that stb_truetype knows? The outlines of .otf fonts
// are written in another way, and it looks at those by itself.
outline_fits :: proc(f: ^Font_File, glyph: int, depth := 0) -> bool {
	d, info := f.data, &f.info
	if glyph < 0 || glyph >= int(info.numGlyphs) { return depth > 0 } // as a part of another, it is left out
	if info.glyf == 0 { return true }
	place :: proc(f: ^Font_File, i: int) -> int {
		loca := int(f.info.loca)
		return int(f.info.glyf) + (f.info.indexToLocFormat == 0 ? u16_at(f.data, loca + i * 2) * 2 : u32_at(f.data, loca + i * 4))
	}
	p := place(f, glyph)
	if p == place(f, glyph + 1) { return true } // nothing to see: a space
	if p + 10 > len(d) || depth > 8 { return false }
	contours := int(i16(u16_at(d, p)))
	p += 10
	if contours == 0 { return true }
	if contours > 0 {
		p += contours * 2
		if p + 2 > len(d) { return false }
		points := u16_at(d, p - 2) + 1
		p += 2 + u16_at(d, p)
		numbers := 0 // how many bytes those of the points take
		for n := 0; n < points; {
			if p >= len(d) { return false }
			flags, times := d[p], 1
			p += 1
			if flags & 8 != 0 {
				if p >= len(d) { return false }
				times += int(d[p])
				p += 1
			}
			times = min(times, points - n)
			numbers += times * ((flags & 2 != 0 ? 1 : flags & 16 != 0 ? 0 : 2) + (flags & 4 != 0 ? 1 : flags & 32 != 0 ? 0 : 2))
			n += times
		}
		return p + numbers <= len(d)
	}
	for { // made of other glyphs, as an accented letter
		if p + 4 > len(d) { return false }
		flags, part := u16_at(d, p), u16_at(d, p + 2)
		if flags & 2 == 0 { return false } // placed by making two points meet, which stb_truetype does not know
		p += 4 + (flags & 1 != 0 ? 4 : 2) + (flags & 8 != 0 ? 2 : flags & 0x40 != 0 ? 4 : flags & 0x80 != 0 ? 8 : 0)
		if p > len(d) || !outline_fits(f, part, depth + 1) { return false }
		if flags & 0x20 == 0 { return true }
	}
}
