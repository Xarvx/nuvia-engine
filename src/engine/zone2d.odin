package engine

import b2 "vendor:box2d"

// Zone2D: an invisible shape (shape + size, or points) that tells you which bodies are inside: signals body_entered /
// body_exited and the method overlapping(). Like Zone3D it sees dynamic and kinematic bodies and walkers, never the
// static ones. `mask` picks the layers it looks at. The test is exact (Box2D's distance between convex pieces), and what is
// only beside it, sharing an edge, is not inside.

@(private = "file")
Form :: struct { node: ^Node, pieces: []Piece2D, lo, hi: Vec2 }

@(private = "file")
form_now :: proc(n: ^Node) -> Form {
	f := Form{n, world_pieces(n), max(f32), min(f32)}
	for &p in f.pieces {
		lo, hi := piece_box(&p)
		f.lo, f.hi = {min(f.lo.x, lo.x), min(f.lo.y, lo.y)}, {max(f.hi.x, hi.x), max(f.hi.y, hi.y)}
	}
	return f
}

// What a zone can have inside, as it is right now.
@(private = "file")
forms_to_find :: proc() -> []Form {
	solid := nodes_of(.Solid_2D)
	out := make([dynamic]Form, 0, len(solid), context.temp_allocator)
	for n in solid { if n.kind == .Walker2D || (n.kind != .TileMap && n.body != .Static) { append(&out, form_now(n)) } }
	return out[:]
}

@(private = "file")
who_is_inside :: proc(z: ^Node, bodies: []Form) -> []^Node {
	EDGE :: 0.01
	apart :: proc(alo, ahi, blo, bhi: Vec2) -> bool { return ahi.x - EDGE < blo.x || bhi.x - EDGE < alo.x || ahi.y - EDGE < blo.y || bhi.y - EDGE < alo.y }
	overlap :: proc(a, b: ^Piece2D) -> bool {
		cache: b2.SimplexCache
		return b2.ComputeShapeDistance({
			proxyA = b2.MakeProxy(a.pts[:a.count], a.radius), proxyB = b2.MakeProxy(b.pts[:b.count], b.radius),
			transform = {p = {}, q = {1, 0}}, useRadii = true,
		}, &cache, nil).distance <= 0.001
	}
	out := make([dynamic]^Node, context.temp_allocator)
	zone := form_now(z)
	next: for &b in bodies {
		if apart(zone.lo, zone.hi, b.lo, b.hi) || z.mask & b.node.layer == 0 { continue }
		for &x in zone.pieces { for &y in b.pieces { if overlap(&x, &y) { append(&out, b.node); continue next } } }
	}
	return out[:]
}

// overlapping()
zone2d_inside :: proc(z: ^Node) -> []^Node {
	if !node_here(z) { return nil }
	away := between_back() // it is about where things are, and not about where they are seen
	defer if away { between_put() }
	return who_is_inside(z, forms_to_find())
}

// After each physics step: tells the zones what is new. The ones that nobody hears are not even looked at.
update_zones2d :: proc() {
	Found :: struct { zone: ^Node, inside: []^Node }
	found := make([dynamic]Found, context.temp_allocator)
	bodies: []Form
	for z in nodes_of(.Zone_2D) {
		if !is_heard(z.sig_entered) && !is_heard(z.sig_exited) && len(z.near) == 0 { continue }
		if bodies == nil { bodies = forms_to_find() }
		append(&found, Found{z, who_is_inside(z, bodies)})
	}
	for f in found { near_now(f.zone, f.inside) } // from here on scripts can do anything
}
