package editor

import "core:strings"
import SDL "vendor:sdl2"
import mu "vendor:microui"
import "../engine"

// Breadcrumbs: a thin strip above the viewport.
//   2D / 3D tab:  Main > Ground > Shape        (path of the selected node; click a name to select it)
//   Script tab:   scripts/player.ks > func jump  (file and function around the cursor; click the function to go to it)

BREAD_H :: 24

Crumb :: struct { r: mu.Rect, node: ^engine.Node, line: int }
crumbs: [dynamic]Crumb

crumbs_visible :: proc() -> bool { return ed.tab == .Scene || (ed.tab == .Script && ed.doc != nil) }

// Name of the top-level function that contains line `y` of the document ("" when outside any).
func_at :: proc(d: ^Doc, y: int) -> (name: string, line: int) {
	for i := min(y, len(d.lines) - 1); i >= 0; i -= 1 {
		t := string(d.lines[i][:])
		if strings.has_prefix(t, "func ") || strings.has_prefix(t, "static func ") {
			s := t[strings.index_byte(t, ' ') + 1:]
			if strings.has_prefix(t, "static ") { s = s[5:] }
			e := strings.index_byte(s, '(')
			if e < 0 { e = len(s) }
			return strings.trim_space(s[:e]), i
		}
	}
	return "", -1
}

// Draws the strip and handles clicks; called every frame after the viewport is drawn.
draw_crumbs :: proc() {
	clear(&crumbs)
	if !crumbs_visible() { return }
	ui := &ed.ui
	v := ed.viewport
	bar := mu.Rect{v.x, v.y - BREAD_H, v.w, BREAD_H}
	fill_rect(engine.g.renderer, bar.x, bar.y, bar.w, bar.h, C_BG)
	fill_rect(engine.g.renderer, bar.x, bar.y + bar.h - 1, bar.w, 1, C_BORDER)
	mx, my: i32
	left := mouse_state(&mx, &my) & u32(SDL.BUTTON_LMASK) != 0
	@(static) prev_left: bool
	click := left && !prev_left
	prev_left = left
	x := bar.x + 10
	seg :: proc(ui: ^UI, x: ^i32, bar: mu.Rect, text: string, node: ^engine.Node, line: int, last: bool, mx, my: i32, click: bool) {
		w := text_width(ui, &ui.fonts[.Sans], text)
		r := mu.Rect{x^ - 4, bar.y + 2, w + 8, bar.h - 5}
		hov := point_in(r, mx, my) && ed.ui.ctx.hover_root == nil
		if hov { fill_round(ui.renderer, r.x, r.y, r.w, r.h, 4, C_BG_RAISED) }
		draw_text(ui, .Sans, x^, bar.y + 3, text, last ? C_TEXT : (hov ? C_ACCENT : C_TEXT_DIM))
		append(&crumbs, Crumb{r, node, line})
		if hov && click {
			if node != nil && !node.freed { ed.selected = node; clear(&sel_multi) }
			if line >= 0 && ed.doc != nil { goto_line(ed.doc, line) }
		}
		x^ += w + 8
		if !last {
			draw_text(ui, .Sans, x^, bar.y + 3, ">", C_BORDER)
			x^ += text_width(ui, &ui.fonts[.Sans], ">") + 12
		}
	}
	if ed.tab == .Scene {
		n := ed.selected
		if n == nil { n = scene_root() }
		if n == nil { return }
		chain: [dynamic]^engine.Node
		chain.allocator = context.temp_allocator
		root := scene_root()
		for p := n; p != nil; p = (p == root ? nil : p.parent) { inject_at(&chain, 0, p) }
		for c, i in chain { seg(ui, &x, bar, c.name, c, -1, i == len(chain) - 1, mx, my, click) }
	} else {
		d := ed.doc
		fname, fl := func_at(d, d.cy)
		seg(ui, &x, bar, d.path, nil, -1, fname == "", mx, my, click)
		if fname != "" { seg(ui, &x, bar, strings.concatenate({"func ", fname}, context.temp_allocator), nil, fl, true, mx, my, click) }
	}
}
