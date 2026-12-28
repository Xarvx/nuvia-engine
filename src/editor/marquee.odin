package editor

// Rectangle selection in the 2D and 3D viewports: drag on empty space and everything the rectangle touches
// (or contains) is selected. Ctrl / Shift add to the current selection. What another scene brought counts as a whole.

import "core:slice"
import mu "vendor:microui"
import SDL "vendor:sdl2"
import "../engine"

marquee_begin :: proc(mx, my: i32, add: bool) {
	ed.drag = .Marquee
	ed.marq_a, ed.marq_b, ed.marq_add = {mx, my}, {mx, my}, add
	if !add { clear(&sel_multi); ed.selected = nil }
}

marquee_rect :: proc() -> mu.Rect {
	x0, x1 := min(ed.marq_a.x, ed.marq_b.x), max(ed.marq_a.x, ed.marq_b.x)
	y0, y1 := min(ed.marq_a.y, ed.marq_b.y), max(ed.marq_a.y, ed.marq_b.y)
	return {x0, y0, x1 - x0, y1 - y0}
}

marquee_big_enough :: proc() -> bool { r := marquee_rect(); return r.w > 4 || r.h > 4 }

// Applies the nodes found by the rectangle to the selection.
marquee_apply :: proc(touched: []^Node) {
	found := make([dynamic]^Node, context.temp_allocator)
	for n in touched {
		top := engine.scene_top(n)
		if !is_scene_root(top) && !slice.contains(found[:], top) { append(&found, top) }
	}
	if len(found) == 0 { return }
	if ed.marq_add {
		if len(sel_multi) == 0 && ed.selected != nil { append(&sel_multi, ed.selected) }
		for n in found { if !in_multi(n) { append(&sel_multi, n) } }
	} else {
		clear(&sel_multi)
		if len(found) > 1 { append(&sel_multi, ..found[:]) }
	}
	ed.selected = found[len(found) - 1]
	if len(sel_multi) == 1 { clear(&sel_multi) }
}

marquee_finish_2d :: proc() {
	if !marquee_big_enough() { return }
	r := marquee_rect()
	a := screen_to_world({f32(r.x), f32(r.y)})
	b := screen_to_world({f32(r.x + r.w), f32(r.y + r.h)})
	lo, hi := Vec2{min(a.x, b.x), min(a.y, b.y)}, Vec2{max(a.x, b.x), max(a.y, b.y)}
	found := make([dynamic]^Node, context.temp_allocator)
	root := scene_root()
	walk :: proc(n: ^Node, root: ^Node, lo, hi: Vec2, out: ^[dynamic]^Node) {
		if !n.visible || (n.locked && n.scene_path != "") { return } // see pick
		if n != root && engine.is_2d(n) && !n.locked {
			corners, area := node_corners(n)
			if !area { corners = engine.node_global_transform(n).o }
			a, b := corners[0], corners[0]
			for p in corners { a, b = {min(a.x, p.x), min(a.y, p.y)}, {max(b.x, p.x), max(b.y, p.y)} }
			if b.x >= lo.x && a.x <= hi.x && b.y >= lo.y && a.y <= hi.y { append(out, n) }
		}
		for c in n.children { walk(c, root, lo, hi, out) }
	}
	if root != nil { walk(root, root, lo, hi, &found) }
	marquee_apply(found[:])
}

// What it takes up has to be touched by the rectangle; of what has no edges, its place.
marquee_finish_3d :: proc() {
	if !marquee_big_enough() { return }
	walk :: proc(v: ^engine.View, n, root: ^Node, lo, hi: Vec2, out: ^[dynamic]^Node) {
		if n.freed || !n.visible || (n.locked && n.scene_path != "") { return }
		if n != root && engine.is_3d(n) && !n.locked && n.kind != .Sky3D {
			a, b := Vec2{1e18, 1e18}, Vec2{-1e18, -1e18}
			add :: proc(p: Vec2, a, b: ^Vec2) { a^ = {min(a.x, p.x), min(a.y, p.y)}; b^ = {max(b.x, p.x), max(b.y, p.y)} }
			edges := edges3(n)
			for e in edges { if p, q, ok := engine.view_line(v, e[0], e[1]); ok { add(p, &a, &b); add(q, &a, &b) } }
			if len(edges) == 0 { if p, ok := engine.view_point(v, node_place3(n)); ok { add(p, &a, &b) } }
			if a.x <= hi.x && b.x >= lo.x && a.y <= hi.y && b.y >= lo.y { append(out, n) }
		}
		for c in n.children { walk(v, c, root, lo, hi, out) }
	}
	r := marquee_rect()
	lo := Vec2{f32(r.x - ed.viewport.x), f32(r.y - ed.viewport.y)}
	found := make([dynamic]^Node, context.temp_allocator)
	v := view3()
	if root := scene_root(); root != nil { walk(&v, root, root, lo, lo + {f32(r.w), f32(r.h)}, &found) }
	marquee_apply(found[:])
}

draw_marquee :: proc() {
	if ed.drag != .Marquee || !marquee_big_enough() { return }
	r := marquee_rect()
	rend := engine.g.renderer
	SDL.SetRenderDrawBlendMode(rend, .BLEND)
	box := SDL.Rect{r.x, r.y, r.w, r.h}
	SDL.SetRenderDrawColor(rend, C_ACCENT[0], C_ACCENT[1], C_ACCENT[2], 40)
	SDL.RenderFillRect(rend, &box)
	SDL.SetRenderDrawColor(rend, C_ACCENT[0], C_ACCENT[1], C_ACCENT[2], 230)
	SDL.RenderDrawRect(rend, &box)
}
