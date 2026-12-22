package engine

import "core:fmt"
import "core:math"
import SDL "vendor:sdl2"
import b2 "vendor:box2d"
import ks "../kscript"

// The form of a CollisionShape2D: "box" and "circle" come from `size`; "polygon" from `points` (any simple outline,
// convex or not, around the node's origin). Box2D only takes convex pieces of up to 8 corners, so an outline that is not
// one is cut into triangles. `color` is transparent by default; give it one and the shape is also drawn.

Outline2D :: enum { Box, Circle, Polygon }

OUTLINE_NAMES := [Outline2D]string{.Box = "box", .Circle = "circle", .Polygon = "polygon"}

MAX_OUTLINE_POINTS :: 256

// One convex piece: up to 8 corners, or a single centre with a radius (a circle).
Piece2D :: struct {
	pts:    [b2.MAX_POLYGON_VERTICES]Vec2,
	count:  int,
	radius: f32,
}

outline_set_points :: proc(n: ^Node, v: ks.Value) -> bool {
	a, ok := v.(^ks.Array)
	if !ok || len(a.items) > MAX_OUTLINE_POINTS { return false }
	for item in a.items { if _, is_v := item.(ks.Vec2); !is_v { return false } }
	clear(&n.points)
	for item in a.items { append(&n.points, Vec2(item.(ks.Vec2))) }
	outline_changed(n)
	return true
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
	out := make([dynamic][3]Vec2, context.temp_allocator)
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
			a, b, c := p[idx[(i + len(idx) - 1) % len(idx)]], p[idx[i]], p[idx[(i + 1) % len(idx)]]
			k := cross2(b - a, c - b)
			if abs(k) < 1e-6 { cut = i; break } // straight or repeated corner: drop it, no triangle
			if k < 0 { continue }
			clean := true
			for j in idx { if inside(p[j], a, b, c) { clean = false; break } }
			if clean { append(&out, [3]Vec2{a, b, c}); cut = i; break }
		}
		if cut < 0 { return out[:], false }
		ordered_remove(&idx, cut)
	}
	a, b, c := p[idx[0]], p[idx[1]], p[idx[2]]
	if cross2(b - a, c - b) > 1e-6 { append(&out, [3]Vec2{a, b, c}) }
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
		fmt.eprintfln("warning: CollisionShape2D '%s': its points cross each other or have no area", n.name)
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

// Adds the CollisionShape2D children of `n` to `body` (when `create`), relative to the body's origin, and returns a
// signature of them: when it changes, the body has to be built again.
child_shapes :: proc(body: b2.BodyId, n: ^Node, friction, bounce: f32, create: bool) -> (count: int, sig: [8]f32) {
	_, _, bscale := gpose(n)
	for c in n.children {
		if c.kind != .CollisionShape2D || c.freed { continue }
		_, _, cs := gpose(c)
		half := Vec2{abs(c.size.x) * cs.x, abs(c.size.y) * cs.y} * 0.5
		off := dir_flip(Vec2{c.position.x * bscale.x, c.position.y * bscale.y})
		angle := angle_flip(c.rotation)
		has_points := c.outline == .Polygon && len(c.points) >= 3
		if !has_points && (half.x <= 0 || half.y <= 0) { continue }
		sig[0] += 1; sig[1] += half.x; sig[2] += half.y; sig[3] += off.x; sig[4] += off.y; sig[5] += angle
		sig[6] += f32(int(c.outline) * 7 + c.outline_rev * 3) + (c.scale.x < 0 ? 0.25 : 0) + (c.scale.y < 0 ? 0.5 : 0)
		count += 1
		if !create { continue }
		d := shape_def(n, 1, friction, bounce)
		switch c.outline {
		case .Circle:
			_ = b2.CreateCircleShape(body, d, b2.Circle{center = off, radius = max(half.x, half.y)})
		case .Box:
			_ = b2.CreatePolygonShape(body, d, b2.MakeOffsetBox(half.x, half.y, off, b2.MakeRot(angle)))
		case .Polygon:
			t := node_local_transform(c)
			for v in ([]^Vec2{&t.x, &t.y, &t.o}) { v^ *= bscale }
			for &p in outline_pieces(c, t, 1) {
				hull := b2.ComputeHull(p.pts[:p.count])
				if hull.count >= 3 { _ = b2.CreatePolygonShape(body, d, b2.MakePolygon(hull, 0)) }
			}
		}
	}
	return
}

// Bounding rectangle in the world.
outline_rect :: proc(n: ^Node) -> Rect2 {
	t := node_global_transform(n)
	if n.outline == .Circle {
		r := outline_radius(n) * scale_of(t)
		return {t.o - r, t.o + r}
	}
	corners := outline_corners(n)
	first := transform_xform(t, corners[0])
	out := Rect2{first, first}
	for c in corners {
		p := transform_xform(t, c)
		out.lo = {min(out.lo.x, p.x), min(out.lo.y, p.y)}
		out.hi = {max(out.hi.x, p.x), max(out.hi.y, p.y)}
	}
	return out
}

// ---- exact overlap, for areas with circles or polygons ----

// True when some shape of `n` is not a plain box: then rectangles alone are not a good enough answer.
has_curved_shape :: proc(n: ^Node) -> bool {
	if body2d_kind(n) { return n.shape == .Sphere }
	for c in n.children { if c.kind == .CollisionShape2D && !c.freed && c.outline != .Box { return true } }
	return false
}

world_pieces :: proc(n: ^Node) -> []Piece2D {
	out := make([dynamic]Piece2D, context.temp_allocator)
	if body2d_kind(n) {
		center, size := body2d_rect(n)
		t := node_global_transform(n)
		t.o = transform_xform(t, center)
		probe := Node{size = size, outline = n.shape == .Sphere ? .Circle : .Box}
		append(&out, ..outline_pieces(&probe, t, scale_of(t)))
		return out[:]
	}
	for c in n.children {
		if c.kind != .CollisionShape2D || c.freed { continue }
		t := node_global_transform(c)
		append(&out, ..outline_pieces(c, t, scale_of(t)))
	}
	return out[:]
}

pieces_overlap :: proc(a, b: ^Piece2D) -> bool {
	cache: b2.SimplexCache
	in_ := b2.DistanceInput{
		proxyA = b2.MakeProxy(a.pts[:a.count], a.radius), proxyB = b2.MakeProxy(b.pts[:b.count], b.radius),
		transform = {p = {}, q = b2.MakeRot(0)}, useRadii = true,
	}
	return b2.ComputeShapeDistance(in_, &cache, nil).distance <= COLLISION_EPS
}

shapes_overlap :: proc(a, b: ^Node) -> bool {
	pa, pb := world_pieces(a), world_pieces(b)
	for &x in pa { for &y in pb { if pieces_overlap(&x, &y) { return true } } }
	return false
}

// ---- drawing ----

draw_outline :: proc(t: Transform2D, n: ^Node) {
	if n.outline == .Circle { draw_disc(t, {}, outline_radius(n), n.color); return }
	c := n.color
	col := SDL.Color{u8(clamp(c.r, 0, 1) * 255), u8(clamp(c.g, 0, 1) * 255), u8(clamp(c.b, 0, 1) * 255), u8(clamp(c.a, 0, 1) * 255)}
	tris, _ := triangulate(outline_corners(n))
	if len(tris) == 0 { return }
	verts := make([]SDL.Vertex, len(tris) * 3, context.temp_allocator)
	for tri, i in tris {
		for p, k in tri { q := transform_xform(t, p); verts[i * 3 + k] = SDL.Vertex{position = {q.x, q.y}, color = col} }
	}
	SDL.RenderGeometry(g.renderer, nil, raw_data(verts), i32(len(verts)), nil, 0)
}
