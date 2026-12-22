package engine

import "core:math"
import ks "../kscript"

// Zone3D: an invisible volume (box, sphere or cylinder from its shape + size) that tells you which bodies are inside:
// signals body_entered / body_exited and the method overlapping(). It sees dynamic and kinematic Mesh3D bodies and
// Walker3Ds. The test is approximate on purpose (a body counts as inside when its bounding sphere touches the zone) so it
// works the same with or without Jolt and costs almost nothing.

zone_distance :: proc(z: ^Node, gm: Mat4, p: Vec3) -> f32 {
	// signed-ish distance from point p to the zone's surface (<= 0 inside)
	d := p - mat_col(gm, 3)
	ax, ay, az := vnorm(mat_col(gm, 0)), vnorm(mat_col(gm, 1)), vnorm(mat_col(gm, 2))
	l := Vec3{vdot(d, ax), vdot(d, ay), vdot(d, az)}
	half := Vec3{abs(z.size3.x * z.scale3.x), abs(z.size3.y * z.scale3.y), abs(z.size3.z * z.scale3.z)} * 0.5
	switch z.shape {
	case .Sphere:
		return vlen(l) - max(half.x, max(half.y, half.z))
	case .Cylinder, .Cone:
		r := max(half.x, half.z)
		dx := max(math.sqrt(l.x * l.x + l.z * l.z) - r, 0)
		dy := max(abs(l.y) - half.y, 0)
		if dx == 0 && dy == 0 { return -1 }
		return math.sqrt(dx * dx + dy * dy)
	case .Box, .Plane:
		q := Vec3{abs(l.x) - half.x, abs(l.y) - half.y, abs(l.z) - half.z}
		out := vlen(Vec3{max(q.x, 0), max(q.y, 0), max(q.z, 0)})
		if out == 0 { return -1 }
		return out
	}
	return 1e9
}

// Centre points + radius that stand for a body when testing against a zone.
zone_probe :: proc(n: ^Node) -> (pts: [3]Vec3, count: int, radius: f32, ok: bool) {
	if n.freed { return }
	#partial switch n.kind {
	case .Mesh3D:
		if n.body != .Dynamic && n.body != .Kinematic { return }
		gm := node_global_matrix3(n)
		s := Vec3{abs(n.size3.x * n.scale3.x), abs(n.size3.y * n.scale3.y), abs(n.size3.z * n.scale3.z)}
		if n.model != nil { s *= n.model.hi - n.model.lo }
		pts[0] = (node_box_corner(n, gm, 0) + node_box_corner(n, gm, 7)) * 0.5
		return pts, 1, max(s.x, max(s.y, s.z)) * 0.5, true
	case .Walker3D:
		gm := node_global_matrix3(n)
		o := mat_col(gm, 3)
		r := max(n.radius, 0.05)
		pts[0], pts[1], pts[2] = o + Vec3{0, r, 0}, o + Vec3{0, n.height * 0.5, 0}, o + Vec3{0, max(n.height - r, r), 0}
		return pts, 3, r, true
	}
	return
}

zone_collect :: proc(n: ^Node, zones, bodies: ^[dynamic]^Node) {
	if n.freed { return }
	if n.kind == .Zone3D { append(zones, n) }
	if n.kind == .Mesh3D || n.kind == .Walker3D { append(bodies, n) }
	for c in n.children { zone_collect(c, zones, bodies) }
}

zone_has :: proc(list: [dynamic]^Node, n: ^Node) -> bool {
	for x in list { if x == n { return true } }
	return false
}

// Emits body_entered / body_exited for zones whose contents changed since the last step.
update_zones :: proc() {
	if g.root == nil || g.edit_mode { return }
	zones := make([dynamic]^Node, context.temp_allocator)
	bodies := make([dynamic]^Node, context.temp_allocator)
	zone_collect(g.root, &zones, &bodies)
	for z in zones {
		now := zone_inside(z, bodies[:])
		if z.sig_entered == nil && len(z.prev_overlaps) == 0 && len(now) == 0 { continue }
		zone_emit(z, now)
	}
}

// Remembers who is inside (`now`) and tells whoever listens what changed. Shared by Zone2D and Zone3D.
zone_emit :: proc(z: ^Node, now: [dynamic]^Node) {
	prev := make([dynamic]^Node, context.temp_allocator)
	append(&prev, ..z.prev_overlaps[:])
	clear(&z.prev_overlaps)
	append(&z.prev_overlaps, ..now[:])
	if z.sig_entered == nil { return } // nobody asked for the signals (overlapping() still works)
	for b in now { if !zone_has(prev, b) { ks.emit_signal(&g.interp, z.sig_entered, node_value(b)) } }
	for p in prev { if !zone_has(now, p) && !p.freed { ks.emit_signal(&g.interp, z.sig_exited, node_value(p)) } }
}

// touched / untouched of a walker (2D and 3D): compares what it touches now (`touching`) with the step before. The other
// side hears about it too.
walker_touches :: proc(n: ^Node) {
	prev := make([dynamic]^Node, context.temp_allocator)
	append(&prev, ..n.prev_overlaps[:])
	clear(&n.prev_overlaps)
	append(&n.prev_overlaps, ..n.touching[:])
	tell :: proc(n, other: ^Node, added: bool) {
		if n.freed || n.sig_entered == nil { return }
		ks.emit_signal(&g.interp, added ? n.sig_entered : n.sig_exited, node_value(other))
	}
	now := make([dynamic]^Node, context.temp_allocator)
	append(&now, ..n.touching[:])
	for b in now { if !zone_has(prev, b) { tell(n, b, true); tell(b, n, true) } }
	for b in prev { if !zone_has(now, b) { tell(n, b, false); tell(b, n, false) } }
}

zone_inside :: proc(z: ^Node, bodies: []^Node) -> [dynamic]^Node {
	out := make([dynamic]^Node, context.temp_allocator)
	gm := node_global_matrix3(z)
	for b in bodies {
		if (z.mask & b.layer) == 0 { continue }
		pts, count, r, ok := zone_probe(b)
		if !ok { continue }
		for i in 0 ..< count {
			if zone_distance(z, gm, pts[i]) <= r { append(&out, b); break }
		}
	}
	return out
}
