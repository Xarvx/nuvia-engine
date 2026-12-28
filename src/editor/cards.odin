package editor

import "core:strings"
import "core:unicode/utf8"

// Floating information cards (hover documentation, diagnostics). Drawn in the overlay pass, above the UI.

Card :: struct {
	icon:    string, // "" or a label such as "Error" / "Warning" / "Tip" shown as a small badge
	badge:   [4]u8,
	sig:     string, // signature (monospace)
	desc:    string, // wrapped paragraph
	hint:    string, // second paragraph (suggested fix), wrapped
	example: string, // monospace block, may have several lines
}

// The lines in which a text fits in a width: they are cut at the spaces, and also between two letters where there are none, as in
// Chinese or Japanese. A word that does not fit in a whole line is cut anywhere.
wrap_text :: proc(ui: ^UI, id: Font_Id, text: string, w: i32) -> []string {
	together :: proc(r: rune) -> bool { return r < 0x2E80 || (r >= 0xAC00 && r < 0xD7B0) || r > 0x3FFFF } // it is of a word
	out := make([dynamic]string, context.temp_allocator)
	f, room := &ui.fonts[id], f32(w) * ui.scale
	rest := text
	for line in strings.split_lines_iterator(&rest) {
		from, end, next := 0, 0, 0 // of this line: where it begins, where it may end, and where the next one would begin
		x, back: f32               // how wide it is, and how much of that goes before `next`
		before := ' '
		for r, i in line {
			width := letter_of(f, r).width
			switch {
			case r == ' ':
				if before != ' ' { end = i }
				next, back = i + 1, x + width
			case before != ' ' && !(together(before) && together(r)) && !strings.contains_rune("、。，．！？：；）」』】〉》”’…ー", r) && !strings.contains_rune("（「『【〈《“‘", before):
				end, next, back = i, i, x
			}
			if x + width > room && r != ' ' && i > from {
				if next <= from { end, next, back = i, i, x }
				append(&out, line[from:end])
				x -= back
				from, next, back = next, 0, 0
			}
			x += width
			before = r
		}
		append(&out, line[from:])
	}
	return out[:]
}

CARD_W :: 400

draw_card :: proc(ui: ^UI, ax, ay: i32, c: Card, win_w, win_h: i32) {
	pad: i32 = 10
	inner := i32(CARD_W) - 2 * pad
	desc := c.desc != "" ? wrap_text(ui, .Sans, c.desc, inner) : nil
	hint := c.hint != "" ? wrap_text(ui, .Sans, c.hint, inner) : nil
	ex_lines := c.example != "" ? strings.split_lines(c.example, context.temp_allocator) : nil
	max_cols := int(inner - 16) / cell_w

	line_h := ui.fonts[.Sans].height + 2
	h := 2 * pad
	if c.icon != "" { h += 22 }
	if c.sig != "" { h += line_h + 4 }
	h += i32(len(desc)) * line_h
	if len(hint) > 0 { h += 6 + i32(len(hint)) * line_h }
	if len(ex_lines) > 0 { h += 8 + i32(len(ex_lines)) * line_h + 10 }

	x := clamp(ax, 4, win_w - CARD_W - 4)
	y := ay
	if y + h > win_h - 4 { y = max(4, ay - h - 28) }

	r := ui.renderer
	fill_round(r, x - 1, y - 1, CARD_W + 2, h + 2, 7, {52, 58, 74, 255})
	fill_round(r, x, y, CARD_W, h, 6, {15, 17, 23, 252})
	cy := y + pad
	if c.icon != "" {
		bw := text_width(ui, &ui.fonts[.Small], c.icon) + 14
		fill_round(r, x + pad, cy, bw, 18, 4, {c.badge[0], c.badge[1], c.badge[2], 60})
		draw_text(ui, .Small, x + pad + 7, cy + 2, c.icon, c.badge)
		cy += 22
	}
	if c.sig != "" {
		draw_mono(ui, x + pad, cy, c.sig, {129, 187, 255, 255})
		cy += line_h + 4
	}
	for l in desc { draw_text(ui, .Sans, x + pad, cy, l, C_TEXT); cy += line_h }
	if len(hint) > 0 {
		cy += 6
		for l in hint { draw_text(ui, .Sans, x + pad, cy, l, {150, 212, 170, 255}); cy += line_h }
	}
	if len(ex_lines) > 0 {
		cy += 8
		fill_round(r, x + pad, cy, inner, i32(len(ex_lines)) * line_h + 8, 4, {26, 29, 38, 255})
		fill_rect(r, x + pad, cy + 3, 2, i32(len(ex_lines)) * line_h + 2, C_ACCENT)
		ty := cy + 4
		for l in ex_lines {
			s := l
			if utf8.rune_count(s) > max_cols { s, _ = strings.substring_to(s, max_cols) }
			highlight_line_at(ui, x + pad + 10, ty, s)
			ty += line_h
		}
	}
}

// Syntax-highlighted single line (used by the example blocks).
highlight_line_at :: proc(ui: ^UI, x, y: i32, s: string) {
	if len(s) == 0 { return }
	toks := make([]Tok, len(s), context.temp_allocator)
	highlight(transmute([]u8)s, toks)
	px := x
	for r, i in s {
		col := tok_colors[toks[i]]
		if r != ' ' { draw_letter(ui, r, px, y, {col[0], col[1], col[2], 255}) }
		px += i32(cell_w)
	}
}
