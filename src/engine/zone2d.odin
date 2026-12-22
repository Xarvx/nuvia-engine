package engine

import b2 "vendor:box2d"

// Zone2D: an invisible shape (shape + size, or points) that tells you which bodies are inside: signals body_entered /
// body_exited and the method overlapping(). Like Zone3D it sees dynamic and kinematic bodies and Walker2Ds, never the
// static ones. `mask` picks the layers it looks at. The test is exact (Box2D's distance between convex pieces).

ZONE_EPS :: 0.001

zone2d_collect :: proc(n: ^Node, zones, bodies: ^[dynamic]^Node) {
	if n.freed { return }
	if n.kind == .Zone2D && zones != nil { append(zones, n) }
	if n.kind == .Walker2D || (body2d_kind(n) && n.body != .Static) { append(bodies, n) }
	for c in n.children { zone2d_collect(c, zones, bodies) }
}

pieces_overlap :: proc(a, b: ^Piece2D) -> bool {
	cache: b2.SimplexCache
	in_ := b2.DistanceInput{
		proxyA = b2.MakeProxy(a.pts[:a.count], a.radius), proxyB = b2.MakeProxy(b.pts[:b.count], b.radius),
		transform = {p = {}, q = b2.MakeRot(0)}, useRadii = true,
	}
	return b2.ComputeShapeDistance(in_, &cache, nil).distance <= ZONE_EPS
}

zone2d_test :: proc(z: ^Node, bodies: []^Node) -> [dynamic]^Node {
	out := make([dynamic]^Node, context.temp_allocator)
	mine := world_pieces(z)
	next: for b in bodies {
		if (z.mask & b.layer) == 0 { continue }
		theirs := world_pieces(b)
		for &x in mine { for &y in theirs { if pieces_overlap(&x, &y) { append(&out, b); continue next } } }
	}
	return out
}

zone2d_inside :: proc(z: ^Node) -> [dynamic]^Node {
	bodies := make([dynamic]^Node, context.temp_allocator)
	if g.root != nil { zone2d_collect(g.root, nil, &bodies) }
	return zone2d_test(z, bodies[:])
}

// Emits body_entered / body_exited for zones whose contents changed since the last physics step.
update_zones2d :: proc() {
	if g.root == nil || g.edit_mode { return }
	zones := make([dynamic]^Node, context.temp_allocator)
	bodies := make([dynamic]^Node, context.temp_allocator)
	zone2d_collect(g.root, &zones, &bodies)
	for z in zones {
		if z.sig_entered == nil { continue } // nobody has asked for the signals yet
		if len(z.sig_entered.listeners) == 0 && len(z.sig_exited.listeners) == 0 && len(z.prev_overlaps) == 0 { continue }
		zone_emit(z, zone2d_test(z, bodies[:]))
	}
}
