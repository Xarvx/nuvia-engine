package editor

import "core:fmt"
import "core:math"
import SDL "vendor:sdl2"
import "../engine"

// Editing the corners of a "polygon" Shape2D or Zone2D in the 2D view: drag a corner to move it, Ctrl+click an edge to
// add one there, Ctrl+click a corner to remove it. Corners are kept in the user's axes (engine/shapes2d.odin).

CORNER_GRAB :: 9 // pixels
CORNER_CUT  :: 5 // to remove one, the click has to be on its square: short edges must still take new corners

editable_outline :: proc(n: ^Node) -> bool {
	return n != nil && (n.kind == .Shape2D || n.kind == .Zone2D) && n.outline == .Polygon && !n.locked && n.visible && len(n.points) >= 3
}

// Turns a shape into a polygon that starts as its box, so there is something to drag.
outline_seed :: proc(n: ^Node) {
	if len(n.points) >= 3 { return }
	clear(&n.points)
	h := Vec2{max(n.size.x, 8), max(n.size.y, 8)} * 0.5
	append(&n.points, Vec2{-h.x, -h.y}, Vec2{h.x, -h.y}, h, Vec2{-h.x, h.y})
	engine.outline_changed(n)
}

corner_screen :: proc(n: ^Node, i: int) -> Vec2 {
	return world_to_screen(engine.transform_xform(engine.node_global_transform(n), engine.dir_flip(n.points[i])))
}

corner_at :: proc(n: ^Node, mouse: Vec2, reach: f32 = CORNER_GRAB) -> int {
	best, best_d := -1, reach
	for _, i in n.points { if d := linalg_length(corner_screen(n, i) - mouse); d <= best_d { best, best_d = i, d } }
	return best
}

// The edge under the mouse, as the index of its first corner.
edge_at :: proc(n: ^Node, mouse: Vec2) -> int {
	best, best_d := -1, f32(CORNER_GRAB - 2)
	for _, i in n.points {
		a, b := corner_screen(n, i), corner_screen(n, (i + 1) % len(n.points))
		ab := b - a
		l := ab.x * ab.x + ab.y * ab.y
		if l < 1 { continue }
		k := clamp(((mouse.x - a.x) * ab.x + (mouse.y - a.y) * ab.y) / l, 0, 1)
		if d := linalg_length(a + ab * k - mouse); d < best_d { best, best_d = i, d }
	}
	return best
}

corner_move :: proc(n: ^Node, i: int, mouse: Vec2) {
	if i < 0 || i >= len(n.points) { return }
	w := screen_to_world(mouse)
	if st := snap_step(); st > 0 { w = {math.round(w.x / st) * st, math.round(w.y / st) * st} }
	p := engine.dir_flip(engine.transform_xform(transform_inverse(engine.node_global_transform(n)), w))
	p = {math.round(p.x * 10) / 10, math.round(p.y * 10) / 10}
	if p != n.points[i] { n.points[i] = p; engine.outline_changed(n); mark_changed() }
}

// A press in the view. True when it was for a corner or an edge (and nothing else should react to it).
outline_press :: proc(n: ^Node, mouse: Vec2, ctrl: bool) -> bool {
	i := corner_at(n, mouse, ctrl ? CORNER_CUT : CORNER_GRAB)
	if i >= 0 {
		if ctrl {
			if len(n.points) > 3 { ordered_remove(&n.points, i); engine.outline_changed(n); mark_changed(true) } else { set_status("A polygon needs at least 3 points") }
			return true
		}
		ed.drag, ed.corner = .Corner, i
		return true
	}
	if !ctrl || len(n.points) >= engine.MAX_OUTLINE_POINTS { return false }
	e := edge_at(n, mouse)
	if e < 0 { return false }
	inject_at(&n.points, e + 1, Vec2{})
	ed.drag, ed.corner = .Corner, e + 1
	corner_move(n, e + 1, mouse)
	return true
}

// Outline of a circle or polygon shape, plus its corners when it is selected.
draw_outline_overlay :: proc(n: ^Node, t: engine.Transform2D, selected: bool) {
	r := engine.g.renderer
	if n.outline == .Circle {
		SEG :: 40
		rad := engine.outline_radius(n)
		prev := world_to_screen(engine.transform_xform(t, {rad, 0}))
		for i in 1 ..= SEG {
			a := f32(i) / SEG * 2 * math.PI
			p := world_to_screen(engine.transform_xform(t, {math.cos(a) * rad, math.sin(a) * rad}))
			line(prev, p)
			prev = p
		}
		return
	}
	c := engine.outline_corners(n)
	for _, i in c { line(world_to_screen(engine.transform_xform(t, c[i])), world_to_screen(engine.transform_xform(t, c[(i + 1) % len(c)]))) }
	if !selected || n != ed.selected || !editable_outline(n) { return }
	mx, my: i32
	mouse_state(&mx, &my)
	hot := ed.drag == .Corner ? ed.corner : corner_at(n, {f32(mx), f32(my)})
	for _, i in n.points {
		p := corner_screen(n, i)
		s: f32 = i == hot ? 5 : 4
		SDL.SetRenderDrawColor(r, 20, 22, 28, 255)
		SDL.RenderFillRectF(r, &SDL.FRect{p.x - s - 1, p.y - s - 1, s * 2 + 2, s * 2 + 2})
		SDL.SetRenderDrawColor(r, 255, i == hot ? 230 : 170, i == hot ? 160 : 60, 255)
		SDL.RenderFillRectF(r, &SDL.FRect{p.x - s, p.y - s, s * 2, s * 2})
	}
}

// The capsule a Walker2D collides with: feet on the origin, always upright.
draw_capsule_overlay :: proc(n: ^Node, feet: Vec2) {
	HALF :: 12
	c := engine.walker2d_capsule(n)
	pt :: proc(c: Vec2, r, a: f32) -> Vec2 { return world_to_screen(c + Vec2{math.cos(a), math.sin(a)} * r) }
	low, top := feet + c.center1, feet + c.center2
	first := pt(low, c.radius, 0)
	prev := first
	for i in 1 ..= HALF { p := pt(low, c.radius, math.PI * f32(i) / HALF); line(prev, p); prev = p }
	for i in 0 ..= HALF { p := pt(top, c.radius, math.PI + math.PI * f32(i) / HALF); line(prev, p); prev = p }
	line(prev, first)
}

inside_outline :: proc(n: ^Node, p: Vec2) -> bool {
	if n.outline == .Circle { return linalg_length(p) <= engine.outline_radius(n) }
	c := engine.outline_corners(n)
	inside := false
	for _, i in c {
		a, b := c[i], c[(i + 1) % len(c)]
		if (a.y > p.y) != (b.y > p.y) && p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x { inside = !inside }
	}
	return inside
}

outline_selftest :: proc(n: ^Node) { // NUVIA_EDITOR_OUTLINE=<node path>
	ed.selected = n
	outline_seed(n)
	n.outline = .Polygon
	before := len(n.points)
	mid := (corner_screen(n, 0) + corner_screen(n, 1)) * 0.5
	added := outline_press(n, mid, true) && len(n.points) == before + 1 && ed.drag == .Corner
	goal := corner_screen(n, 1) + {0, -30}
	corner_move(n, 1, goal)
	moved := linalg_length(corner_screen(n, 1) - goal) < 1 + ed.cam_zoom * (snap_step() + 0.1)
	ed.drag = .None
	grabbed := outline_press(n, corner_screen(n, 2), false) && ed.drag == .Corner && ed.corner == 2
	ed.drag = .None
	extra := outline_press(n, (corner_screen(n, 2) + corner_screen(n, 3)) * 0.5, true)
	ed.drag = .None
	removed := outline_press(n, corner_screen(n, 3), true) && len(n.points) == before + 1
	fmt.println("OUTLINETEST", added && moved && grabbed && extra && removed ? "OK" : "FAILED", added, moved, grabbed, extra, removed, n.points[:])
}
