package engine

import "core:fmt"
import "core:math"
import b2 "vendor:box2d"
import ks "../kscript"

// The form of a Shape2D, a Zone2D or the body of a ColorRect / Sprite2D: "box" and "circle" come from `size`; "polygon" from `points` (any simple outline,
// convex or not, around the node's origin). Box2D only takes convex pieces of up to 8 corners, so an outline that is not
// one is cut into triangles. A Shape2D is to 2D what Mesh3D is to 3D: it draws itself, and with a `body` it is solid.

Outline2D :: enum { Box, Circle, Polygon }

OUTLINE_NAMES := [Outline2D]string{.Box = "box", .Circle = "circle", .Polygon = "polygon"}

MAX_OUTLINE_POINTS :: 256

// One convex piece: up to 8 corners, or a single centre with a radius (a circle).
Piece2D :: struct {
	pts:    [b2.MAX_POLYGON_VERTICES]Vec2,
	count:  int,
	radius: f32,
}

outline_set_points :: proc(n: ^Node, v: ks.Value) -> string {
	a, ok := v.(^ks.Array)
	if !ok { return ks.must_be("a list of Vec2", v) }
	if len(a.items) > MAX_OUTLINE_POINTS { return fmt.tprintf("can have up to %d points, and there are %d", MAX_OUTLINE_POINTS, len(a.items)) }
	for item in a.items { if p, is_v := item.(ks.Vec2); !is_v || p - p != {} { return fmt.tprintf("must be a list of Vec2, and it has %s", ks.to_string(item)) } }
	clear(&n.points)
	for item in a.items { append(&n.points, item.(ks.Vec2)) }
	outline_changed(n)
	return ""
}

outline_points_value :: proc(n: ^Node) -> ks.Value {
	a := ks.new_array()
	for p in n.points { append(&a.items, ks.Vec2(p)) }
	return a
}

outline_changed :: proc(n: ^Node) { n.outline_rev += 1; n.outline_err = false }

// Corners in the node's own space, y-down. A polygon without points yet is its `size` box.
outline_corners :: proc(n: ^Node) -> []Vec2 {
	out := make([dynamic]Vec2, context.temp_allocator)
	if n.outline == .Polygon && len(n.points) >= 3 {
		for p in n.points { append(&out, dir_flip(p)) }
	} else {
		h := Vec2{abs(n.size.x), abs(n.size.y)} * 0.5
		append(&out, Vec2{-h.x, -h.y}, Vec2{h.x, -h.y}, h, Vec2{-h.x, h.y})
	}
	return out[:]
}

outline_radius :: proc(n: ^Node) -> f32 { return max(abs(n.size.x), abs(n.size.y)) * 0.5 }

cross2 :: proc(a, b: Vec2) -> f32 { return a.x * b.y - a.y * b.x }

polygon_is_convex :: proc(p: []Vec2) -> bool {
	if len(p) < 3 { return false }
	sign: f32
	turns: f32
	for i in 0 ..< len(p) {
		a, b, c := p[i], p[(i + 1) % len(p)], p[(i + 2) % len(p)]
		k := cross2(b - a, c - b)
		turns += math.atan2(k, (b - a).x * (c - b).x + (b - a).y * (c - b).y)
		if abs(k) < 1e-6 { continue }
		if sign != 0 && (k > 0) != (sign > 0) { return false }
		sign = k
	}
	return sign != 0 && abs(turns) < 2 * math.PI + 0.1 // a star turns the same way all along, but more than once
}

// Ear clipping. `ok` is false when the outline crosses itself or has no area; the triangles found so far are returned.
triangulate :: proc(p: []Vec2) -> (tris: [][3]Vec2, ok: bool) {
	places: [][3]int
	places, ok = triangulate_places(p)
	tris = make([][3]Vec2, len(places), context.temp_allocator)
	for t, i in places { tris[i] = {p[t[0]], p[t[1]], p[t[2]]} }
	return
}

// The same, with the corners as places in `p`.
triangulate_places :: proc(p: []Vec2) -> (tris: [][3]int, ok: bool) {
	out := make([dynamic][3]int, context.temp_allocator)
	idx := make([dynamic]int, context.temp_allocator)
	area: f32
	for i in 0 ..< len(p) { area += cross2(p[i], p[(i + 1) % len(p)]) }
	if len(p) < 3 || abs(area) < 1e-3 { return nil, false }
	for i in 0 ..< len(p) { append(&idx, area > 0 ? i : len(p) - 1 - i) }

	inside :: proc(q, a, b, c: Vec2) -> bool {
		if q == a || q == b || q == c { return false }
		return cross2(b - a, q - a) >= 0 && cross2(c - b, q - b) >= 0 && cross2(a - c, q - c) >= 0
	}
	for len(idx) > 3 {
		cut := -1
		for i in 0 ..< len(idx) {
			t := [3]int{idx[(i + len(idx) - 1) % len(idx)], idx[i], idx[(i + 1) % len(idx)]}
			a, b, c := p[t[0]], p[t[1]], p[t[2]]
			k := cross2(b - a, c - b)
			if abs(k) < 1e-6 { cut = i; break } // straight or repeated corner: drop it, no triangle
			if k < 0 { continue }
			clean := true
			for j in idx { if inside(p[j], a, b, c) { clean = false; break } }
			if clean { append(&out, t); cut = i; break }
		}
		if cut < 0 { return out[:], false }
		ordered_remove(&idx, cut)
	}
	a, b, c := p[idx[0]], p[idx[1]], p[idx[2]]
	if cross2(b - a, c - b) > 1e-6 { append(&out, [3]int{idx[0], idx[1], idx[2]}) }
	return out[:], len(out) > 0
}

// The shape cut into convex pieces, every corner passed through `t`. The radius of a circle is multiplied by `rscale`.
outline_pieces :: proc(n: ^Node, t: Transform2D, rscale: f32) -> []Piece2D {
	out := make([dynamic]Piece2D, context.temp_allocator)
	if n.outline == .Circle {
		if r := outline_radius(n) * rscale; r > 0 {
			p := Piece2D{count = 1, radius = r}
			p.pts[0] = t.o
			append(&out, p)
		}
		return out[:]
	}
	corners := outline_corners(n)
	for &c in corners { c = transform_xform(t, c) }
	if len(corners) <= b2.MAX_POLYGON_VERTICES && polygon_is_convex(corners) {
		p := Piece2D{count = len(corners)}
		for c, i in corners { p.pts[i] = c }
		append(&out, p)
		return out[:]
	}
	tris, ok := triangulate(corners)
	if !ok && n.outline == .Polygon && !n.outline_err {
		n.outline_err = true
		warn("%s '%s': its points cross each other or have no area", NODE_KIND_NAMES[n.kind], n.name)
	}
	for tri in tris {
		p := Piece2D{count = 3}
		for c, i in tri { p.pts[i] = c }
		append(&out, p)
	}
	return out[:]
}

scale_of :: proc(t: Transform2D) -> f32 {
	return max(math.sqrt(t.x.x * t.x.x + t.x.y * t.x.y), math.sqrt(t.y.x * t.y.x + t.y.y * t.y.y))
}

polygon_area :: proc(p: []Vec2) -> f32 {
	a: f32
	for i in 0 ..< len(p) { a += cross2(p[i], p[(i + 1) % len(p)]) }
	return abs(a) * 0.5
}

piece_box :: proc(p: ^Piece2D) -> (lo, hi: Vec2) {
	lo, hi = p.pts[0], p.pts[0]
	for q in p.pts[1:p.count] { lo, hi = {min(lo.x, q.x), min(lo.y, q.y)}, {max(hi.x, q.x), max(hi.y, q.y)} }
	return lo - p.radius, hi + p.radius
}

// Convex pieces of a body or a zone, in the world.
world_pieces :: proc(n: ^Node) -> []Piece2D {
	t := node_global_transform(n)
	if n.kind == .Walker2D {
		c := walker2d_capsule(n)
		p := Piece2D{count = 2, radius = c.radius}
		p.pts[0], p.pts[1] = t.o + c.center1, t.o + c.center2
		out := make([]Piece2D, 1, context.temp_allocator)
		out[0] = p
		return out
	}
	if n.kind == .Shape2D || n.kind == .Zone2D { return outline_pieces(n, t, scale_of(t)) }
	center, size := body2d_rect(n)
	t.o = transform_xform(t, center)
	probe := Node{size = size, outline = n.outline}
	return outline_pieces(&probe, t, scale_of(t))
}

// ---- drawing ----

// A polygon cut into triangles, to draw it. It is cut again when its points change.
Cut :: struct { rev: int, y_up: bool, tris: [dynamic][3]Vec2, lo, hi: Vec2 }

@(private = "file")
outline_cut :: proc(n: ^Node) -> ^Cut {
	if n.cut == nil { n.cut = new(Cut) } else if n.cut.rev == n.outline_rev && n.cut.y_up == y_up() { return n.cut }
	k := n.cut
	k.rev, k.y_up = n.outline_rev, y_up()
	clear(&k.tris)
	corners := outline_corners(n)
	tris, _ := triangulate(corners)
	append(&k.tris, ..tris)
	k.lo, k.hi = corners[0], corners[0]
	for p in corners { k.lo, k.hi = {min(k.lo.x, p.x), min(k.lo.y, p.y)}, {max(k.hi.x, p.x), max(k.hi.y, p.y)} }
	return k
}

cut_free :: proc(n: ^Node) {
	if n.cut == nil { return }
	delete(n.cut.tris)
	free(n.cut)
	n.cut = nil
}

draw_outline :: proc(t: Transform2D, n: ^Node) {
	if n.outline == .Circle { draw_disc(t, {}, outline_radius(n), n.color); return }
	if n.outline == .Box || len(n.points) < 3 {
		size := Vec2{abs(n.size.x), abs(n.size.y)}
		draw_quad(t, size * -0.5, size, n.color, nil)
		return
	}
	k := outline_cut(n)
	if len(k.tris) == 0 || !batch_sees_box(t, k.lo, k.hi) { return }
	col := draw_color(n.color)
	v, index, first := batch_add(nil, len(k.tris) * 3, len(k.tris) * 3)
	for tri, i in k.tris {
		for p, c in tri { q := transform_xform(t, p); v[i * 3 + c] = {{q.x, q.y}, col, {}} }
	}
	for &x, i in index { x = first + i32(i) }
	batch_done()
}
