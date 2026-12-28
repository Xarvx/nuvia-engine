package editor

import mu "vendor:microui"

// How the editor looks, as whoever uses it has chosen (prefs.odin): its colours and the size of its letters.
//
// The colours of the interface are written in the code as they are on a dark background and with blue. `paint` gives the one that
// is seen instead, and all that draws the interface asks it: mu_col, for what goes through microui, and fill_rect, fill_round,
// draw_text, draw_letter and draw_icon by themselves. What has a colour of its own (a picture, the colour of a node, a tile, a
// shadow) goes without it: mu.Color and rect_put. So does the view of a scene, which is seen as it is in the game.

Theme :: enum int { Dark, Light }

Accent :: struct { name, said: string, hue, strong: f32 } // strong = how much of the colour is left

ACCENTS := [?]Accent {
	{"Blue", "blue", 220, 1}, {"Teal", "teal", 178, 0.62}, {"Green", "green", 140, 0.55}, {"Yellow", "yellow", 44, 0.85},
	{"Orange", "orange", 22, 0.9}, {"Pink", "pink", 330, 0.8}, {"Violet", "violet", 262, 0.95}, {"Gray", "gray", 220, 0.14},
}

// The family of the accent. The others stay as they are whatever it is: the blue of a node says that it is of 2D.
@(private = "file")
OF_ACCENT := [?][4]u8{C_ACCENT, C_ACCENT_BG, C_ACCENT_LIT, C_LINK, C_ALSO, C_SELECTED}

@(private = "file")
painted: [256]struct { from, to: [4]u8 } // there are few colours, and each letter asks for one

paint :: proc(c: [4]u8) -> [4]u8 {
	if c.a == 0 || (prefs.theme == int(Theme.Dark) && prefs.accent == 0) { return c }
	x := &painted[(transmute(u32)c * 0x9E3779B1) >> 24]
	if x.from != c { x^ = {c, seen_as(c, Theme(prefs.theme), prefs.accent)} }
	return x.to
}

seen_as :: proc(c: [4]u8, theme: Theme, accent: int) -> [4]u8 {
	h, s, l := hsl_of(c)
	for x in OF_ACCENT {
		if c.rgb != x.rgb { continue }
		a := ACCENTS[clamp(accent, 0, len(ACCENTS) - 1)]
		if theme == .Light { l = l < 0.4 ? 1 - l * 0.42 : l < 0.7 ? l * 0.72 : 1.07 - l } // what is behind the chosen, what says that it is, and letters
		return rgb_of(a.hue, s * a.strong, l, c.a)
	}
	if theme == .Dark { return c }
	// What is behind stays behind: the darkest is now the lightest. Letters and signs, that were light, are dark, and the ones
	// with a colour a bit more, or they would not be read.
	CURVE := [?][2]f32{{0, 1}, {0.086, 0.992}, {0.11, 0.965}, {0.21, 0.88}, {0.345, 0.74}, {0.435, 0.62}, {0.68, 0.40}, {0.92, 0.13}, {1, 0.05}}
	at := 1
	for at < len(CURVE) - 1 && l > CURVE[at].x { at += 1 }
	a, b := CURVE[at - 1], CURVE[at]
	seen := a.y + (b.y - a.y) * (l - a.x) / (b.x - a.x)
	return rgb_of(h, s, l > 0.4 ? seen * (1 - 0.25 * s) : seen, c.a)
}

accent_color :: proc(which: int) -> [4]u8 { return seen_as(C_ACCENT, Theme(prefs.theme), which) }

@(private = "file")
hsl_of :: proc(c: [4]u8) -> (h, s, l: f32) {
	r, g, b := f32(c.r) / 255, f32(c.g) / 255, f32(c.b) / 255
	hi, lo := max(r, g, b), min(r, g, b)
	l = (hi + lo) / 2
	d := hi - lo
	if d == 0 { return }
	s = d / (1 - abs(2 * l - 1))
	switch hi {
	case r: h = (g - b) / d * 60
	case g: h = (b - r) / d * 60 + 120
	case:   h = (r - g) / d * 60 + 240
	}
	return h < 0 ? h + 360 : h, s, l
}

@(private = "file")
rgb_of :: proc(h, s, l: f32, a: u8) -> [4]u8 {
	part :: proc(n, h, l, m: f32) -> u8 {
		k := n + h / 30
		if k >= 12 { k -= 12 }
		return u8(clamp(l - m * max(min(k - 3, 9 - k, 1), -1), 0, 1) * 255 + 0.5)
	}
	m := s * min(l, 1 - l)
	return {part(0, h, l, m), part(8, h, l, m), part(4, h, l, m), a}
}

// ---------------- the letters ----------------

LETTERS :: 15 // pixels: the sizes of the interface are written in the code for letters like these

// What has a line of text in it, or some, is so much higher with other letters, or lower,
tall :: proc(h: i32, lines: i32 = 1) -> i32 { return h + lines * (i32(prefs.letters) - LETTERS) }

// and so much wider, or narrower.
wide :: proc(w: i32) -> i32 { return w * i32(prefs.letters) / LETTERS }

// A row of cells with something to read, with its sizes for letters of 15. What is small is a picture, or a gap: that stays.
mu_row :: proc(ctx: ^mu.Context, widths: []i32, height: i32 = 0) {
	w: [16]i32
	for x, i in widths { w[i] = abs(x) > 44 ? wide(x) : x }
	mu.layout_row(ctx, w[:len(widths)], height >= 12 && height <= 60 ? tall(height) : height)
}

// The place of an icon in a row: in the middle of its height.
icon_at :: proc(r: mu.Rect, x: i32, size: i32 = 16) -> mu.Rect { return {x, r.y + (r.h - size) / 2, size, size} }

menu_h:    i32 = 38  // the bar of the menus,
tab_h:     i32 = 38  // that of the tabs,
bread_h:   i32 = 24  // where one is in the scene,
doc_tab_h: i32 = 30  // the open scripts,
label_w:   i32 = 104 // the names of the inspector
side_w:    i32 = 236 // and the list at the left of the code

// The colours or the letters are others now.
look_changed :: proc() {
	painted = {}
	menu_h, tab_h, bread_h, doc_tab_h = tall(38), tall(38), tall(24), tall(30)
	label_w, side_w = wide(104), (236 + wide(236)) / 2
	if ed.ui.renderer == nil { return } // it is still beginning
	fonts_set(&ed.ui)
	style_set(ed.ui.ctx.style)
}
