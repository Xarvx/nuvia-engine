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
			t := engine.node_global_transform(n)
			off, size, area := node_bounds(n)
			if area {
				cs := [4]Vec2{off, off + {size.x, 0}, off + size, off + {0, size.y}}
				mn_, mx_ := Vec2{1e18, 1e18}, Vec2{-1e18, -1e18}
				for c in cs {
					w := engine.transform_xform(t, c)
					mn_ = {min(mn_.x, w.x), min(mn_.y, w.y)}
					mx_ = {max(mx_.x, w.x), max(mx_.y, w.y)}
				}
				if mx_.x >= lo.x && mn_.x <= hi.x && mx_.y >= lo.y && mn_.y <= hi.y { append(out, n) }
			} else if t.o.x >= lo.x && t.o.x <= hi.x && t.o.y >= lo.y && t.o.y <= hi.y { append(out, n) }
		}
		for c in n.children { walk(c, root, lo, hi, out) }
	}
	if root != nil { walk(root, root, lo, hi, &found) }
	marquee_apply(found[:])
}

marquee_finish_3d :: proc() {
	if !marquee_big_enough() { return }
	r := marquee_rect()
	vp := ed.viewport
	rx0, ry0, rx1, ry1 := f32(r.x - vp.x), f32(r.y - vp.y), f32(r.x + r.w - vp.x), f32(r.y + r.h - vp.y)
	cam: Node
	cam3_fill(&cam)
	w, h := f32(vp.w), f32(vp.h)
	found := make([dynamic]^Node, context.temp_allocator)
	root := scene_root()
	walk :: proc(n: ^Node, root, cam: ^Node, w, h, rx0, ry0, rx1, ry1: f32, out: ^[dynamic]^Node) {
		if !n.visible || (n.locked && n.scene_path != "") { return }
		if n != root && engine.is_3d(n) && !n.locked {
			m := engine.node_global_matrix3(n)
			hit := false
			if n.kind == .Mesh3D { // the 8 corners of its box: touching the rectangle is enough
				mn_, mx_ := Vec2{1e18, 1e18}, Vec2{-1e18, -1e18}
				any := false
				for i in 0 ..< 8 {
					p := engine.node_box_corner(n, m, i)
					if sp, ok := engine.project_point(cam, w, h, p); ok {
						any = true
						mn_ = {min(mn_.x, sp.x), min(mn_.y, sp.y)}
						mx_ = {max(mx_.x, sp.x), max(mx_.y, sp.y)}
					}
				}
				hit = any && mx_.x >= rx0 && mn_.x <= rx1 && mx_.y >= ry0 && mn_.y <= ry1
			} else if sp, ok := engine.project_point(cam, w, h, engine.mat_col(m, 3)); ok {
				hit = sp.x >= rx0 && sp.x <= rx1 && sp.y >= ry0 && sp.y <= ry1
			}
			if hit { append(out, n) }
		}
		for c in n.children { walk(c, root, cam, w, h, rx0, ry0, rx1, ry1, out) }
	}
	if root != nil { walk(root, root, &cam, w, h, rx0, ry0, rx1, ry1, &found) }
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
