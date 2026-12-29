package engine

import "core:math"
import "core:slice"
import "core:strings"
import "core:time"
import SDL "vendor:sdl2"
import easy "vendor:stb/easy_font"
import tt "vendor:stb/truetype"
import "../uni"

// Text.
//  - Without a font file: the thin letters of stb_easy_font, made of small rectangles, with the accents drawn over them. They
//    are there so that a game can say something from its first minute; a real one brings its own font.
//  - With one (.ttf, .otf, .ttc): each letter is drawn the first time it is needed, in big pictures ("sheets") that all the
//    fonts and sizes share, so a screen full of text takes a few draw calls. It is drawn as big as it will be seen: the letters
//    of a small game over a whole screen are as sharp as the screen. Where each one goes does not depend on that. What a font
//    does not have is looked for in the fallback fonts of the project (font_i18n.odin), and the scripts whose letters change
//    with their neighbours go through HarfBuzz (shaping.odin).

Fonts :: struct {
	files:   map[string]^Font_File,
	missing: map[string]time.Tick, // the files that could not be read, and when it was last tried
	sized:   map[Font_Key]^Font,
	sheets:  [dynamic]Sheet,
	rows:    [dynamic]Row,
	most:    int,       // how many sheets there may be
	full:    bool,      // there was no room for a letter: before the next frame everything is forgotten
	age:     int,       // goes up each time that happens
	forgot:  time.Tick, // when it last happened
}

Font_Key :: struct { path: string, size, sharp: int } // sharp: in thousandths

Font_File :: struct {
	path: string,
	data: []byte,
	info: tt.fontinfo,
	hb:   rawptr, // the HarfBuzz font, made on first use (hb.odin)
}

Font :: struct { // a font at one size
	builtin:  bool,
	size:     f32,            // in units of the game, like all that is said here
	sharp:    f32,            // how many pixels of the screen each one of them takes
	ascent:   f32,            // from the top of a line to where its letters stand
	line_h:   f32,
	faces:    [dynamic]Face,  // its own file, and then the fallbacks (read when they are first needed)
	fallback: int,            // which list of fallbacks those are (fallback_epoch); -1 = none was needed yet
	age:      int,            // of the sheets its letters are in
	by_rune:  map[rune]Letter,
	by_glyph: map[u64]Letter, // by face and number of glyph, which is what the shaper gives
}

Face :: struct { file: ^Font_File, scale: f32 } // units of the game in each one of the font

Letter :: struct { // drawn in a sheet
	tex:      ^Texture, // nil = there is nothing to see (a space)
	uv0, uv1: Vec2,
	p0, p1:   Vec2,     // its corners, from the place of the pen
	advance:  f32,      // how much the pen moves
}

Glyph :: struct { p0, p1, uv0, uv1: Vec2, tex: ^Texture } // a letter in its place; without a texture, a solid rectangle

Text_Align :: enum { Left, Center, Right }

Text_Layout :: struct {
	glyphs: [dynamic]Glyph,
	size:   Vec2, // of the box around the text
}

// ---------------- the fonts ----------------

// The font of a Label: `path`, or when it has none the one of a language, which is the current one if nobody says another.
get_font :: proc(path: string, size: int, lang := "", sharp := f32(1)) -> ^Font { return font_at(language_font(path, lang), size, sharp) }

@(private = "file")
font_at :: proc(path: string, wanted: int, sharp: f32) -> ^Font {
	size := clamp(wanted, 4, 512)
	key := Font_Key{path, size, clamp(int(sharp * 1000 + 0.5), min(4000 / size, 1000), max(512_000 / size, 1000))} // no letter is drawn smaller than 4 pixels nor bigger than 512
	if f, ok := g.fonts.sized[key]; ok { return f }
	file: ^Font_File
	if path != "" {
		file = font_file(path)
		if file == nil { return font_at("", size, sharp) } // meanwhile
	}
	f := new(Font)
	f.size, f.sharp = f32(size), f32(key.sharp) / 1000
	f.builtin = file == nil
	f.fallback = -1
	if f.builtin {
		f.line_h = f.size * 1.2
	} else {
		scale := tt.ScaleForPixelHeight(&file.info, f.size)
		append(&f.faces, Face{file, scale})
		up, down, gap: i32
		tt.GetFontVMetrics(&file.info, &up, &down, &gap)
		f.ascent = f32(up) * scale
		f.line_h = f.ascent - f32(down) * scale + f32(gap) * scale
	}
	key.path = strings.clone(path)
	g.fonts.sized[key] = f
	return f
}

// Reads the file of a font (once, for all its sizes). nil = it cannot be read; it has said why, and while developing it is
// looked for again.
@(private)
font_file :: proc(path: string) -> ^Font_File {
	p := normalize_path(path)
	if f, ok := g.fonts.files[p]; ok { return f }
	tried, failed := g.fonts.missing[p]
	if failed && (vfs.pack != nil || time.duration_seconds(time.tick_since(tried)) < 1) { return nil }
	data, found := vfs_read(p)
	f := new(Font_File)
	f.data = data
	problem := found ? font_start(f) : "it is not there"
	if problem != "" {
		if found { vfs_release(data) }
		free(f)
		warn("the font %s cannot be read: %s", p, problem)
		if failed { g.fonts.missing[p] = time.tick_now() } else { g.fonts.missing[strings.clone(p)] = time.tick_now() }
		return nil
	}
	f.path = strings.clone(p)
	g.fonts.files[f.path] = f
	return f
}

// The fallbacks of the current language go after the font's own file. What was drawn with those of another is forgotten.
@(private)
load_fallbacks :: proc(f: ^Font) {
	list := fallback_fonts()
	if f.fallback == fallback_epoch { return }
	f.fallback = fallback_epoch
	resize(&f.faces, 1)
	clear(&f.by_rune)
	clear(&f.by_glyph)
	main := &f.faces[0]
	em := main.scale / tt.ScaleForMappingEmToPixels(&main.file.info, 1) // the same em for all: by height, Arabic would look tiny
	for path in list {
		file := font_file(path)
		if file == nil || file == main.file { continue }
		append(&f.faces, Face{file, em * tt.ScaleForMappingEmToPixels(&file.info, 1)})
	}
}

// ---------------- the letters ----------------

SHEET      :: 1024 // pixels per side
SHEETS     :: 8    // when these are full everything is forgotten, and each letter is drawn again when it is needed
SHEETS_TOP :: 32   // there are more only when that would happen all the time

Sheet :: struct { tex: ^Texture, bottom: i32 } // free from there down
Row   :: struct { sheet: int, x, y, h: i32 }   // free from x on

// Before anything is drawn in a frame: letters are never thrown away while a text that uses them is being put together.
fonts_tidy :: proc() {
	fs := &g.fonts
	if !fs.full { return }
	fs.full = false
	if fs.age > 0 && time.duration_seconds(time.tick_since(fs.forgot)) < 2 { fs.most = min(max(fs.most, SHEETS) + 4, SHEETS_TOP) }
	fs.forgot = time.tick_now()
	letters_forget()
}

// The sheets are empty again: whoever has a letter looks at `age` before using it.
@(private)
letters_forget :: proc() {
	fs := &g.fonts
	fs.age += 1
	clear(&fs.rows)
	for &s in fs.sheets { s.bottom = 0; if s.tex.handle == nil { sheet_open(s.tex) } }
}

@(private = "file")
sheet_open :: proc(t: ^Texture) {
	if g.renderer == nil { return }
	t.handle = SDL.CreateTexture(g.renderer, .RGBA32, .STATIC, SHEET, SHEET)
	SDL.SetTextureBlendMode(t.handle, .BLEND)
	SDL.SetTextureScaleMode(t.handle, .Linear)
}

// Room for a picture of w x h.
@(private = "file")
sheet_place :: proc(w, h: i32) -> (tex: ^Texture, x, y: i32, ok: bool) {
	fs := &g.fonts
	if w > SHEET || h > SHEET { return }
	best := -1
	for r, i in fs.rows { if r.h >= h && r.x + w <= SHEET && (best < 0 || r.h < fs.rows[best].h) { best = i } }
	if best < 0 || fs.rows[best].h > h + h / 4 + 4 { // that would waste a lot: better a row of its size, if there is room
		tall := min((h + 3) &~ 3, SHEET)
		where_ := -1
		for s, i in fs.sheets { if s.bottom + tall <= SHEET { where_ = i; break } }
		if where_ < 0 && len(fs.sheets) < max(fs.most, SHEETS) {
			t := new(Texture)
			t.size = {SHEET, SHEET}
			sheet_open(t)
			where_ = len(fs.sheets)
			append(&fs.sheets, Sheet{tex = t})
		}
		if where_ >= 0 {
			best = len(fs.rows)
			append(&fs.rows, Row{sheet = where_, y = fs.sheets[where_].bottom, h = tall})
			fs.sheets[where_].bottom += tall
		}
	}
	if best < 0 { fs.full = true; return }
	r := &fs.rows[best]
	r.x += w
	return fs.sheets[r.sheet].tex, r.x - w, r.y, true
}

HAIR :: f32(0.01) // of a pixel: what should be in 12 can be in 11.9999, and without a graphics card SDL would cut it to 11

// A glyph of one of the faces of a font. Its `advance` is left for the caller: a shaper has its own.
@(private)
letter_by_glyph :: proc(f: ^Font, face: int, glyph: i32) -> Letter {
	key := u64(face) << 32 | u64(u32(glyph))
	if l, ok := f.by_glyph[key]; ok { return l }
	fc := f.faces[face]
	l: Letter
	gray, from, size, fits := glyph_picture(fc.file, glyph, fc.scale * f.sharp)
	if !fits { warn("the font %s has letters that cannot be drawn: it is damaged, or it is too old", fc.file.path) }
	if len(gray) > 0 {
		wide, tall := size.x + 2, size.y + 2 // with a pixel of air around it
		tex, x, y, room := sheet_place(wide, tall)
		if !room { return {} }
		if tex.handle != nil {
			rgba := make([][4]u8, int(wide * tall), context.temp_allocator)
			slice.fill(rgba, [4]u8{255, 255, 255, 0})
			for v, i in gray { rgba[(i / int(size.x) + 1) * int(wide) + i % int(size.x) + 1].a = v }
			SDL.UpdateTexture(tex.handle, &SDL.Rect{x, y, wide, tall}, raw_data(rgba), wide * 4)
		}
		l.tex = tex
		l.uv0 = {f32(x + 1), f32(y + 1)} / SHEET
		l.uv1 = {f32(x + 1 + size.x), f32(y + 1 + size.y)} / SHEET
		l.p0 = {f32(from.x), f32(from.y)} / f.sharp
		l.p1 = {f32(from.x + size.x) + HAIR, f32(from.y + size.y) + HAIR} / f.sharp
	}
	f.by_glyph[key] = l
	return l
}

// The letter for a character: from the font, from the first fallback that has it, or a "?".
@(private = "file")
letter_for :: proc(f: ^Font, r: rune) -> Letter {
	if l, ok := f.by_rune[r]; ok { return l }
	find :: proc(f: ^Font, r: rune) -> (face: int, glyph: i32) {
		if n := glyph_of(f.faces[0].file, r); n != 0 { return 0, n }
		load_fallbacks(f)
		for i in 1 ..< len(f.faces) { if n := glyph_of(f.faces[i].file, r); n != 0 { return i, n } }
		return
	}
	l: Letter
	face, glyph := find(f, r)
	if glyph != 0 || !is_invisible(r) {
		if glyph == 0 { face, glyph = find(f, '?') }
		l = letter_by_glyph(f, face, glyph)
		advance: i32
		tt.GetGlyphHMetrics(&f.faces[face].file.info, glyph, &advance, nil)
		l.advance = f32(advance) * f.faces[face].scale
	}
	f.by_rune[r] = l
	return l
}

// Characters that only say something about the ones around them.
@(private = "file")
is_invisible :: proc(r: rune) -> bool {
	switch r {
	case 0 ..< 32, 0x7F ..= 0x9F, 0xAD, 0x200B ..= 0x200F, 0x202A ..= 0x202E, 0x2060 ..= 0x206F, 0xFE00 ..= 0xFE0F, 0xFEFF: return true
	}
	return false
}

// ---------------- the built-in letters ----------------

// stb_easy_font has ASCII. The letters of the languages of Europe are one of those with a mark, made of rectangles too.
@(private = "file") Mark :: enum u8 { None, Acute, Grave, Circumflex, Caron, Diaeresis, Tilde, Cedilla, Ring, Dot, Line }

@(private = "file") Built :: struct { letters: string, mark: Mark, upside_down: bool }

@(private = "file")
MARKED := [Mark][2]string{ // the characters with each mark, and the letter under it
	.None       = {"\u00A0–—‘’‚“”„«»·•×÷ıłŁđĐøØðÐ°€£", " --'',\"\"\"\"\"..x/ilLdDoOdDoEL"},
	.Acute      = {"áéíóúýćńśźĺŕÁÉÍÓÚÝĆŃŚŹĹŔ", "aeiouycnszlrAEIOUYCNSZLR"},
	.Grave      = {"àèìòùÀÈÌÒÙ", "aeiouAEIOU"},
	.Circumflex = {"âêîôûĉĝĥĵŝŵŷÂÊÎÔÛĈĜĤĴŜŴŶ", "aeioucghjswyAEIOUCGHJSWY"},
	.Caron      = {"čďěňřšťžăğŭČĎĚŇŘŠŤŽĂĞŬ", "cdenrstzaguCDENRSTZAGU"},
	.Diaeresis  = {"äëïöüÿőűÄËÏÖÜŸŐŰ", "aeiouyouAEIOUYOU"},
	.Tilde      = {"ãñõĩũÃÑÕĨŨ", "anoiuANOIU"},
	.Cedilla    = {"çşţąęįųșțģķļņŗÇŞŢĄĘĮŲȘȚĢĶĻŅŖ", "cstaeiustgklnrCSTAEIUSTGKLNR"},
	.Ring       = {"åůÅŮ", "auAU"},
	.Dot        = {"żėġċŻĖĠĊİ", "zegcZEGCI"},
	.Line       = {"āēīōūĀĒĪŌŪ", "aeiouAEIOU"},
}

@(private = "file")
builtin_letter :: proc(r: rune) -> (b: Built, known: bool) {
	@(static) ascii := " !\"#$%&'()*+,-./0123456789:;<=>?@ABCDEFGHIJKLMNOPQRSTUVWXYZ[\\]^_`abcdefghijklmnopqrstuvwxyz{|}~"
	if r >= 32 && r < 127 { return {letters = ascii[r - 32:][:1]}, true }
	switch r {
	case '¿': return {"?", .None, true}, true
	case '¡': return {"!", .None, true}, true
	case 'ß': return {letters = "ss"}, true
	case 'æ': return {letters = "ae"}, true
	case 'Æ': return {letters = "AE"}, true
	case 'œ': return {letters = "oe"}, true
	case 'Œ': return {letters = "OE"}, true
	case '…': return {letters = "..."}, true
	case '©': return {letters = "(c)"}, true
	case '®': return {letters = "(R)"}, true
	case '\t': return {letters = "    "}, true
	}
	if is_invisible(r) { return {}, true }
	for pair, mark in MARKED {
		i := 0
		for c in pair[0] {
			if c == r { return {letters = pair[1][i:][:1], mark = mark}, true }
			i += 1
		}
	}
	return {letters = "?"}, false
}

@(private = "file")
builtin_line :: proc(out: ^[dynamic]Glyph, line: string, top, size: f32) -> f32 {
	s := size / 10
	x: f32
	for r in line {
		b, _ := builtin_letter(r)
		for i in 0 ..< len(b.letters) {
			first := len(out)
			quads: [32]easy.Quad
			for q in quads[:easy.print(x, top, b.letters[i:][:1], {255, 255, 255, 255}, quads[:], s)] {
				append(out, Glyph{p0 = q.tl.v.xy, p1 = q.br.v.xy})
			}
			if b.upside_down { // around the middle of the letter
				lo, hi := max(f32), min(f32)
				for q in out[first:] { lo, hi = min(lo, q.p0.y), max(hi, q.p1.y) }
				for &q in out[first:] { q.p0.y, q.p1.y = lo + hi - q.p1.y, lo + hi - q.p0.y }
			}
			w := f32(easy.width(b.letters[i:][:1])) * s
			add_mark(out, b.mark, x, w, top, s, b.letters == "i" ? 1.6 : 0) // the dot of an i needs room
			x += w
		}
	}
	return x
}

// The rectangles of a mark, over or under a letter that takes [x, x + w] of a line that starts at `top`.
@(private = "file")
add_mark :: proc(out: ^[dynamic]Glyph, m: Mark, x, w, top, s, lift: f32) {
	Rect :: [4]f32 // from the middle of the letter, in units of the font: x0, y0, x1, y1
	parts: []Rect
	switch m {
	case .None:       return
	case .Acute:      parts = {{0.8, 0, 1.8, 1.1}, {0, 1.1, 1.0, 2.1}}
	case .Grave:      parts = {{-0.4, 0, 0.6, 1.1}, {0.4, 1.1, 1.4, 2.1}}
	case .Circumflex: parts = {{0, 0, 1, 1}, {-0.9, 1, 0.1, 2}, {0.9, 1, 1.9, 2}}
	case .Caron:      parts = {{0, 1, 1, 2}, {-0.9, 0, 0.1, 1}, {0.9, 0, 1.9, 1}}
	case .Diaeresis:  parts = {{-0.7, 0.5, 0.3, 1.5}, {0.8, 0.5, 1.8, 1.5}}
	case .Tilde:      parts = {{-1, 1.1, 0, 2}, {0, 0.3, 1, 1.3}, {1, 1.1, 2, 2}}
	case .Ring:       parts = {{-0.4, 0.2, 1.4, 1.9}}
	case .Dot:        parts = {{0, 0.5, 1, 1.5}}
	case .Line:       parts = {{-0.9, 0.8, 1.9, 1.7}}
	case .Cedilla:    parts = {{0, 9.2, 1, 10.2}, {-0.8, 10.2, 0.2, 11.2}}
	}
	up := m == .Cedilla ? 0 : lift
	from := Vec2{x + w * 0.5 - 0.5 * s, top + (0.4 - up) * s}
	for p in parts { append(out, Glyph{p0 = from + p.xy * s, p1 = from + p.zw * s}) }
}

// ---------------- the text ----------------

// The built-in letters do not know every alphabet: a text with others is written with the first fallback font there is.
@(private = "file")
font_for_text :: proc(f: ^Font, text: string) -> ^Font {
	if !f.builtin || len(fallback_fonts()) == 0 { return f }
	for r in text {
		if _, known := builtin_letter(r); known { continue }
		for path in fallback_fonts() { if other := font_at(path, int(f.size), f.sharp); !other.builtin { return other } }
		break
	}
	return f
}

// Adds the letters of a line, from x = 0. Returns how wide it is.
@(private = "file")
put_line :: proc(out: ^[dynamic]Glyph, f: ^Font, line: string, top: f32) -> f32 {
	if f.builtin { return builtin_line(out, line, top, f.size) }
	if f.age != g.fonts.age { f.age = g.fonts.age; clear(&f.by_rune); clear(&f.by_glyph) }
	if f.fallback >= 0 { load_fallbacks(f) } // the language may have changed
	y := top + f.ascent
	if use_shaping(line) { return put_shaped(out, f, line, y) }
	x, middle: f32 // of the last letter: the marks that go over it (Arabic) are put there
	for r in uni.visual(line) {
		l := letter_for(f, r == '\t' ? ' ' : r)
		at := x
		if !uni.is_mark(r) { middle = x + l.advance * 0.5 } else if l.advance < 0.5 { at = middle - (l.p0.x + l.p1.x) * 0.5 }
		if l.tex != nil { append(out, Glyph{{at, y} + l.p0, {at, y} + l.p1, l.uv0, l.uv1, l.tex}) }
		x += r == '\t' ? l.advance * 4 : l.advance
	}
	return x
}

line_width :: proc(f: ^Font, line: string) -> f32 {
	glyphs := make([dynamic]Glyph, context.temp_allocator)
	return put_line(&glyphs, font_for_text(f, line), line, 0)
}

// Lines are measured many times to know where to cut them: always with the same room, or a long text would ask for a lot of memory.
@(private = "file")
Cutting :: struct { letters: [dynamic]Glyph, cuts: [dynamic]int }

// Where to cut a line that does not fit in `room`: at the last space, or between two letters of those that are written without
// any (or when a word alone is longer than that). `next` = where the following one begins.
@(private = "file")
line_cut :: proc(with: ^Cutting, f: ^Font, line: string, room: f32) -> (end, next: int) {
	measure :: proc(with: ^Cutting, f: ^Font, text: string) -> f32 { clear(&with.letters); return put_line(&with.letters, f, text, 0) }
	loose :: proc(r: rune) -> bool { // of a writing that has no spaces
		switch r {
		case 0x2E80 ..= 0x9FFF, 0xAC00 ..= 0xD7AF, 0xF900 ..= 0xFAFF, 0xFE30 ..= 0xFE4F, 0xFF00 ..= 0xFFEF, 0x20000 ..= 0x3FFFF: return true
		}
		return false
	}
	part := line // what may fit: the whole of a very long one is not to be measured for each of the lines that come out of it
	for n := 32; n < len(line); n *= 2 {
		for n < len(line) && line[n] & 0xC0 == 0x80 { n += 1 }
		if measure(with, f, line[:n]) > room + f.size * 4 { part = line[:n]; break }
	}
	cuts := &with.cuts
	for letters in ([]bool{false, true}) { // between two words or, if not even the first one fits, between two letters
		clear(cuts)
		append(cuts, 0)
		last: rune
		for r, i in part {
			space := (r == ' ' || r == '\t') && last != ' ' && last != '\t' || r != ' ' && (loose(r) || loose(last)) && !is_closing(r)
			if i > 0 && (letters ? !uni.is_mark(r) : space) { append(cuts, i) }
			last = r
		}
		append(cuts, len(part))
		good, bad := 0, len(cuts) // the last one that fits
		for bad - good > 1 { if mid := (good + bad) / 2; measure(with, f, part[:cuts[mid]]) <= room { good = mid } else { bad = mid } }
		end = cuts[good]
		if end > 0 { break }
	}
	if end == 0 { return len(line), len(line) } // not even its first letter
	next = end
	for next < len(line) && (line[next] == ' ' || line[next] == '\t') { next += 1 }
	return
}

// The signs that never begin a line.
@(private = "file")
is_closing :: proc(r: rune) -> bool {
	switch r {
	case '、', '。', '，', '．', '！', '？', '：', '；', '）', '」', '』', '】', '〉', '》', 'ー', '々', ')', '.', ',', '!', '?', ':', ';': return true
	}
	return false
}

// Puts the letters of a text (with '\n' between its lines) in their places. With `box_w` the lines are aligned inside that
// width; without it, to the longest one. `wrap`: those that are longer than that go on in the next line. It lasts until the frame ends.
layout_text :: proc(font: ^Font, text: string, align: Text_Align, box_w: f32, wrap := false) -> Text_Layout {
	f := font_for_text(font, text)
	Line :: struct { first: int, width: f32 }
	out := Text_Layout{glyphs = make([dynamic]Glyph, 0, len(text), context.temp_allocator)}
	lines := make([dynamic]Line, context.temp_allocator)
	with := Cutting{make([dynamic]Glyph, context.temp_allocator), make([dynamic]int, context.temp_allocator)}
	width := box_w
	rest := text
	for whole in strings.split_iterator(&rest, "\n") {
		for line, more := strings.trim_suffix(whole, "\r"), true; more; {
			end, next := len(line), len(line)
			if wrap && box_w > 0 { end, next = line_cut(&with, f, line, box_w) }
			first := len(out.glyphs)
			w := put_line(&out.glyphs, f, line[:end], f32(len(lines)) * f.line_h)
			append(&lines, Line{first, w})
			if box_w <= 0 { width = max(width, w) }
			line, more = line[next:], next < len(line)
		}
	}
	if text == "" || strings.has_suffix(text, "\n") { append(&lines, Line{first = len(out.glyphs)}) }
	for line, i in lines {
		x := align == .Left ? 0 : (width - line.width) * (align == .Center ? 0.5 : 1)
		for &q in out.glyphs[line.first:i + 1 < len(lines) ? lines[i + 1].first : len(out.glyphs)] {
			if f.builtin { q.p0.x += x; q.p1.x += x; continue }
			size := q.p1 - q.p0 // on whole pixels, or they would look blurred
			q.p0 = {math.floor((q.p0.x + x) * f.sharp + 0.5), math.floor(q.p0.y * f.sharp + 0.5)} / f.sharp
			q.p1 = q.p0 + size
		}
	}
	out.size = {width, f32(len(lines)) * f.line_h}
	return out
}

draw_layout :: proc(t: Transform2D, layout: Text_Layout, c: Color) { draw_glyphs(t, layout.glyphs[:], c) }

// The text of a node, with the line around its letters: the same ones below, moved to each side.
draw_written :: proc(t: Transform2D, n: ^Node, c: Color) {
	w, at := n.written, t
	if t.x.y == 0 && t.y.x == 0 && w.sharp == w.seen && g.renderer != nil && !w.font.builtin { // its letters have the size they are seen with: they begin where a pixel of the screen does
		scale: Vec2
		SDL.RenderGetScale(g.renderer, &scale.x, &scale.y)
		if scale.x > 0 && scale.y > 0 { at.o = {math.floor(t.o.x * scale.x + 0.5) + HAIR, math.floor(t.o.y * scale.y + 0.5) + HAIR} / scale }
	}
	if edge := with_alpha(n.edge_color, c.a); n.edge > 0 && edge.a > 0 {
		round := n.edge >= 2 // a thin one also fills its corners
		steps := round ? 16 : 8
		for i in 0 ..< steps {
			a := f32(i) * math.TAU / f32(steps)
			to := Vec2{math.cos(a), math.sin(a)}
			if !round { to = {math.round(to.x), math.round(to.y)} }
			side := at
			side.o = transform_xform(at, to * n.edge)
			draw_glyphs(side, w.glyphs[:], edge)
		}
	}
	draw_glyphs(at, w.glyphs[:], c)
}

@(private = "file")
draw_glyphs :: proc(t: Transform2D, glyphs: []Glyph, c: Color) {
	col := draw_color(c)
	for rest := glyphs; len(rest) > 0; { // the letters that share a sheet go together
		n := 1
		for n < len(rest) && rest[n].tex == rest[0].tex { n += 1 }
		v, index, first := batch_add(rest[0].tex, n * 4, n * 6)
		for q, i in rest[:n] {
			at := [4]Vec2{q.p0, {q.p1.x, q.p0.y}, q.p1, {q.p0.x, q.p1.y}}
			uv := [4]Vec2{q.uv0, {q.uv1.x, q.uv0.y}, q.uv1, {q.uv0.x, q.uv1.y}}
			for k in 0 ..< 4 {
				p := transform_xform(t, at[k])
				v[i * 4 + k] = {{p.x, p.y}, col, {uv[k].x, uv[k].y}}
			}
		}
		quads_index(index, first)
		rest = rest[n:]
	}
	batch_done()
}

// ---------------- the text of a Label, or of a button ----------------

// What it says, with the letters in their places. They are only put there again when something of it is not the same.
Written :: struct {
	text:   string,         // ours, like the letters
	font:   ^Font,
	sharp:  f32,            // how many pixels of the screen its letters were drawn for in each unit
	seen:   f32,            // and how many it took the last time
	age, fallback: int,     // of the letters (Fonts.age, fallback_epoch)
	align:  Text_Align,
	wrap:   bool,
	width:  f32,
	glyphs: [dynamic]Glyph,
	size:   Vec2,           // of the box around the text
	lo, hi: Vec2,           // the box of the letters: they may come out of the other one
}

// Without `sharp` it is only for knowing how big it is: the letters it has are good.
label_text :: proc(n: ^Node, sharp := f32(0)) -> ^Written { return write_down(n, n.align, n.size.x, sharp) }

// What a button says goes in one line as wide as its letters, but if that is more than `room` they are smaller: it has to fit in every language.
button_text :: proc(n: ^Node, room: f32, sharp := f32(0)) -> ^Written { return write_down(n, .Center, max(room, 1), sharp, fit = true) }

// How many pixels of the screen each unit of the text of a node takes, there where `t` puts it, to draw its letters at that size. While it
// changes (it grows, the camera comes closer, someone pulls from the window) the ones it has are good, unless they would look too big.
sharp_for :: proc(n: ^Node, t: Transform2D) -> f32 {
	scale := Vec2{1, 1}
	if g.renderer != nil { SDL.RenderGetScale(g.renderer, &scale.x, &scale.y) }
	now := math.round(clamp(max(linalg_len(t.x) * scale.x, linalg_len(t.y) * scale.y), 0.01, 100) * 1000) / 1000
	if now != now { return 1 }
	w := n.written
	if w == nil { return now }
	still := now == w.seen
	w.seen = now
	return still ? now : now > w.sharp * 1.5 ? now * 1.4 : w.sharp
}

@(private = "file")
write_down :: proc(n: ^Node, align: Text_Align, width, wanted: f32, fit := false) -> ^Written {
	w := n.written
	sharp := wanted > 0 ? wanted : w != nil ? w.sharp : 1
	f, text := get_font(n.font_path, n.font_size, sharp = sharp), display_text(n)
	fallback_fonts() // they may be others now: the language changed
	if w == nil { w = new(Written); w.seen = wanted; n.written = w } else if w.font == f && w.age == g.fonts.age && w.fallback == fallback_epoch && w.align == align && w.wrap == n.wrap && w.width == width && w.text == text { return w }
	l := layout_text(f, text, align, fit ? 0 : width, n.wrap)
	if fit && l.size.x > width { l = layout_text(get_font(n.font_path, int(f32(n.font_size) * width / l.size.x), sharp = sharp), text, align, 0) }
	if w.text != text { delete(w.text); w.text = strings.clone(text) }
	w.font, w.sharp, w.age, w.fallback, w.align, w.wrap, w.width, w.size = f, sharp, g.fonts.age, fallback_epoch, align, n.wrap, width, l.size
	clear(&w.glyphs)
	append(&w.glyphs, ..l.glyphs[:])
	w.lo, w.hi = {}, {}
	for q, i in w.glyphs {
		w.lo = i == 0 ? q.p0 : {min(w.lo.x, q.p0.x), min(w.lo.y, q.p0.y)}
		w.hi = i == 0 ? q.p1 : {max(w.hi.x, q.p1.x), max(w.hi.y, q.p1.y)}
	}
	return w
}

label_free :: proc(n: ^Node) {
	if n.written == nil { return }
	delete(n.written.text)
	delete(n.written.glyphs)
	free(n.written)
	n.written = nil
}

draw_label :: proc(t: Transform2D, n: ^Node) {
	if n.text == "" { return }
	if w := label_text(n, sharp_for(n, t)); batch_sees_box(t, w.lo - n.edge, w.hi + n.edge) { draw_written(t, n, n.color) }
}
