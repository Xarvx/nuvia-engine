package engine

import "../uni"

// Scripts whose letters change shape, order and place with their neighbours (Devanagari, Bengali, Tamil, Thai, Lao, Khmer...):
// HarfBuzz says which glyphs a line needs and where each one goes, and they are drawn by number in the same sheets as the rest
// (font.odin). It needs a build with NUVIA_HARFBUZZ=true (hb.odin); without it these scripts are drawn letter by letter.

Shaped_Glyph :: struct { glyph: i32, advance: f32, offset: Vec2 } // in pixels, y up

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

// The face that has every character of the line (main font first, then the fallbacks); else the one with its first complex character.
shaping_face :: proc(f: ^Font, line: string) -> int {
	load_fallbacks(f)
	find: for face, i in f.faces {
		for r in line { if r != ' ' && glyph_of(face.file, r) == 0 { continue find } }
		return i
	}
	for r in line {
		if !rune_needs_shaping(r) { continue }
		for face, i in f.faces { if glyph_of(face.file, r) != 0 { return i } }
	}
	return 0
}

// Does this line go through the shaper? (complex script, no right-to-left text, HarfBuzz present)
@(private)
use_shaping :: proc(line: string) -> bool { return HARFBUZZ && needs_shaping(line) && !uni.has_rtl(line) }

// Adds the letters of a line that goes through the shaper, standing on `y`, from x = 0. Returns how wide it is.
@(private)
put_shaped :: proc(out: ^[dynamic]Glyph, f: ^Font, line: string, y: f32) -> f32 {
	x: f32
	for run in split_runs(line) { // one script (and one face) per run, so that the shaper picks the right rules
		face := shaping_face(f, run)
		for sg in shape_run(f.faces[face], run) {
			l := letter_by_glyph(f, face, sg.glyph)
			at := Vec2{x + sg.offset.x, y - sg.offset.y}
			if l.tex != nil { append(out, Glyph{at + l.p0, at + l.p1, l.uv0, l.uv1, l.tex}) }
			x += sg.advance
		}
	}
	return x
}
