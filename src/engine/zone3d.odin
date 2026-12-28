package engine

// Zone3D: an invisible volume (shape + size) that tells you which bodies are inside: signals body_entered / body_exited and the method
// overlapping(). Like Zone2D it sees dynamic and kinematic bodies and walkers, never the static ones. `mask` picks the layers it looks at.
// The test is exact (solids_overlap) for the plain shapes, and what is only beside it, touching a side, is not inside. A model counts as the
// box around it. It does not need Jolt.

// What a zone can have inside, as it is right now.
@(private = "file")
solids_to_find :: proc() -> []Solid3 {
	solid := nodes_of(.Solid_3D)
	out := make([dynamic]Solid3, 0, len(solid), context.temp_allocator)
	for n in solid { if n.kind == .Walker3D || n.body != .Static { append(&out, solid3_of(n)) } }
	return out[:]
}

@(private = "file")
who_is_inside :: proc(z: ^Node, bodies: []Solid3) -> []^Node {
	out := make([dynamic]^Node, context.temp_allocator)
	zone := solid3_of(z)
	for &b in bodies { if z.mask & b.node.layer != 0 && solids_overlap(&zone, &b) { append(&out, b.node) } }
	return out[:]
}

// What is solid around a place, the nearest first: the ones that have some of them less than `reach` away, where they are seen.
physics3d_near :: proc(place: Vec3, reach: f32, mask := ALL_LAYERS) -> []^Node {
	found := make([dynamic]Near, context.temp_allocator)
	if place - place != {} || !(reach >= 0) { return nil }
	next: for n in nodes_of(.Solid_3D) {
		if n.freed || n.layer & mask == 0 { continue }
		s := solid3_of(n)
		for i in 0 ..< 3 { if s.lo[i] > place[i] + reach || s.hi[i] < place[i] - reach { continue next } }
		if far := solid_far(&s, place); far <= reach { append(&found, Near{n, far, vlen(s.o - place)}) }
	}
	return nearest_first(found[:])
}

// overlapping()
zone3d_inside :: proc(z: ^Node) -> []^Node {
	if !node_here(z) { return nil }
	away := between_back()
	defer if away { between_put() }
	return who_is_inside(z, solids_to_find())
}

// After each physics step: tells the zones what is new. The ones that nobody hears are not even looked at.
update_zones3d :: proc() {
	Found :: struct { zone: ^Node, inside: []^Node }
	found := make([dynamic]Found, context.temp_allocator)
	bodies: []Solid3
	for z in nodes_of(.Zone_3D) {
		if !is_heard(z.sig_entered) && !is_heard(z.sig_exited) && len(z.near) == 0 { continue }
		if bodies == nil { bodies = solids_to_find() }
		append(&found, Found{z, who_is_inside(z, bodies)})
	}
	for f in found { near_now(f.zone, f.inside) } // from here on scripts can do anything
}
