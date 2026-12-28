package engine

import "core:math"

// The forms of what is solid in 3D: what Jolt gets for each body (physics3d.odin) and what the zones look at (zone3d.odin). They are
// the ones that are seen: as wide, as mirrored and as slanted as the node, whatever it is in.

// What a body is made from.
Form3 :: struct {
	shape:   Mesh_Shape,
	model:   int,  // Mesh.id, 0 = none
	hull:    bool, // of that model: the tightest shape around it. Or else, its triangles
	thick:   f32,  // plane: how much of it hangs below what is seen
	size:    Vec3, // before its scale. Walker3D: radius and height
	x, y, z: Vec3, // the axes of the node as its body has them: scale, mirror and slant. The body itself only turns
}

// All but its axes.
form3_of :: proc(n: ^Node) -> (f: Form3) {
	switch {
	case n.kind == .Walker3D: f.size = {n.radius, n.height, 0}
	case n.model != nil:      f.size, f.model, f.hull = n.size3, n.model.id, n.body == .Dynamic // Jolt cannot move loose triangles
	case:                     f.size, f.shape, f.thick = n.size3, n.shape, n.shape == .Plane ? plane_thick(n) : 0
	}
	return
}

// A plane is as thin as nothing: something fast would be on the other side before anybody noticed.
@(private = "file")
plane_thick :: proc(n: ^Node) -> f32 { return n.body == .Static ? 1 : 0.1 }

// Radius and height of a Walker3D, from its feet (the node's origin). It stays upright: rotation and scale do not touch it.
walker3d_sizes :: proc(n: ^Node) -> (radius, height: f32) {
	radius = clamp(n.radius, 0.02, 1e5)
	return radius, clamp(n.height, radius * 2 + 0.01, 1e6)
}

// The turn of a matrix, and what is left of its axes without it.
turn_and_axes3 :: proc(m: Mat4) -> (turn: Quat, x, y, z: Vec3) {
	a, b, c := mat_col(m, 0), mat_col(m, 1), mat_col(m, 2)
	u := vnorm(a)
	v := vnorm(b - u * vdot(u, b))
	if u == {} || v == {} { return QUAT_IDENTITY, a, b, c } // inside something squashed flat
	w := vcross(u, v)
	return quat_from_basis(u, v, w), {vdot(u, a), 0, 0}, {vdot(u, b), vdot(v, b), 0}, {vdot(u, c), vdot(v, c), vdot(w, c)}
}

// ---------------- who is inside whom ----------------

// A solid in the world: a unit box, sphere, cylinder or cone (from -1 to 1), with its axes and so much more around it.
Solid3 :: struct {
	node:    ^Node,
	shape:   Mesh_Shape,
	o:       Vec3, // its middle
	x, y, z: Vec3, // half of its sides
	radius:  f32,
	lo, hi:  Vec3, // the box around it
}

solid3_of :: proc(n: ^Node) -> (s: Solid3) {
	m := node_global_matrix3(n)
	s.node, s.shape = n, .Box
	if n.kind == .Walker3D {
		radius, height := walker3d_sizes(n)
		s.o, s.y, s.radius = mat_col(m, 3) + {0, height * 0.5, 0}, {0, height * 0.5 - radius, 0}, radius
	} else {
		lo, hi := node_box(n)
		s.o = mat_point(m, (lo + hi) * 0.5)
		half := (hi - lo) * 0.5
		s.x, s.y, s.z = mat_col(m, 0) * half.x, mat_col(m, 1) * half.y, mat_col(m, 2) * half.z
		if n.shape != .Plane && (n.kind != .Mesh3D || n.model == nil) { s.shape = n.shape }
		if n.shape == .Plane && n.kind == .Mesh3D && n.model == nil { // what hangs below it
			down := vnorm(vcross(s.x, s.z)) * (plane_thick(n) * 0.5)
			if vdot(down, mat_col(m, 1)) > 0 { down = -down }
			s.o += down
			s.y = down
		}
	}
	for i in 0 ..< 3 {
		way: Vec3
		way[i] = 1
		s.hi[i], s.lo[i] = farthest(&s, way)[i], farthest(&s, -way)[i]
	}
	return
}

// The farthest point of a solid in a direction (of length 1).
@(private = "file")
farthest :: proc(s: ^Solid3, way: Vec3) -> Vec3 {
	side :: proc(v: f32) -> f32 { return v < 0 ? -1 : 1 }
	u := Vec3{vdot(way, s.x), vdot(way, s.y), vdot(way, s.z)}
	p := Vec3{side(u.x), side(u.y), side(u.z)}
	switch s.shape {
	case .Box, .Plane:
	case .Sphere: p = vnorm(u)
	case .Cylinder, .Cone:
		out := math.sqrt(u.x * u.x + u.z * u.z)
		p.x, p.z = out > 0 ? u.x / out : 0, out > 0 ? u.z / out : 0
		if s.shape == .Cone { p = u.y > out - u.y ? {0, 1, 0} : {p.x, -1, p.z} }
	}
	return s.o + s.x * p.x + s.y * p.y + s.z * p.z + way * s.radius
}

// Is some of one inside the other? What only touches it does not count.
//
// (GJK.) Every point of `a` minus every point of `b` make another solid, and they share a point when the origin is inside that one. It is
// looked for with the corners that are farthest towards it, keeping at most four.
solids_overlap :: proc(a, b: ^Solid3) -> bool {
	EDGE :: 0.001
	for i in 0 ..< 3 { if a.hi[i] - EDGE < b.lo[i] || b.hi[i] - EDGE < a.lo[i] { return false } }
	near := a.o - b.o // the nearest point to the origin so far
	corners: [4]Vec3
	count := 0
	for _ in 0 ..< 32 {
		way := -vnorm(near)
		if way == {} { return true }
		far := farthest(a, way) - farthest(b, -way)
		if vdot(far, way) < EDGE { return false } // the origin is on the other side
		corners[count] = far
		count += 1
		near = nearest_of(&corners, &count)
		if count == 4 { return true } // it is among them
	}
	return true // nobody can tell: it is right at the edge
}

// How far a place is from a solid. 0 = it is inside. (The same, with a single point as `b`, until it cannot get any nearer.)
solid_far :: proc(s: ^Solid3, place: Vec3) -> f32 {
	near := s.o - place
	corners: [4]Vec3
	count := 0
	for _ in 0 ..< 32 {
		far := vlen(near)
		if far < 1e-5 { return 0 }
		corner := farthest(s, near / -far) - place
		if far - vdot(corner, near) / far < 1e-4 * max(far, 1) { return far }
		corners[count] = corner
		count += 1
		near = nearest_of(&corners, &count)
		if count == 4 { return 0 } // it is among them
	}
	return vlen(near)
}

// The point nearest to the origin of what is between some corners, which keeps only the ones it depends on. All four = the origin is inside.
@(private = "file")
nearest_of :: proc(c: ^[4]Vec3, count: ^int) -> Vec3 {
	switch count^ {
	case 1: return c[0]
	case 2:
		p, keep := nearest_segment(c[0], c[1])
		keep_corners(c, count, keep)
		return p
	case 3:
		p, keep := nearest_triangle(c[0], c[1], c[2])
		keep_corners(c, count, keep)
		return p
	}
	best := Vec3(0)
	found := false
	kept: [3]int
	for face in ([4][4]int{{0, 1, 2, 3}, {0, 1, 3, 2}, {0, 2, 3, 1}, {1, 2, 3, 0}}) { // the last one is the corner in front
		p, q, r := c[face[0]], c[face[1]], c[face[2]]
		out := vcross(q - p, r - p)
		if vdot(out, c[face[3]] - p) > 0 { out = -out }
		if vdot(out, -p) <= 0 && vdot(out, c[face[3]] - p) != 0 { continue } // this face has the origin behind
		at, keep := nearest_triangle(p, q, r)
		if found && vdot(at, at) >= vdot(best, best) { continue }
		best, found = at, true
		for k, i in keep { kept[i] = k ? face[i] : -1 }
	}
	if !found { return {} }
	old := c^
	count^ = 0
	for k in kept { if k >= 0 { c[count^] = old[k]; count^ += 1 } }
	return best
}

@(private = "file")
keep_corners :: proc(c: ^[4]Vec3, count: ^int, keep: [3]bool) {
	left := 0
	for i in 0 ..< count^ { if keep[i] { c[left] = c[i]; left += 1 } }
	count^ = left
}

@(private = "file")
nearest_segment :: proc(a, b: Vec3) -> (p: Vec3, keep: [3]bool) {
	ab := b - a
	along, all := -vdot(a, ab), vdot(ab, ab)
	if along <= 0 || all == 0 { return a, {true, false, false} }
	if along >= all { return b, {false, true, false} }
	return a + ab * (along / all), {true, true, false}
}

@(private = "file")
nearest_triangle :: proc(a, b, c: Vec3) -> (p: Vec3, keep: [3]bool) {
	ab, ac := b - a, c - a
	n := vcross(ab, ac)
	area := vdot(n, n)
	inside := area > 1e-20
	if inside { // is the origin over it?
		u, v := vdot(vcross(-a, ac), n) / area, vdot(vcross(ab, -a), n) / area
		if u > 0 && v > 0 && u + v < 1 { return n * (vdot(a, n) / area), {true, true, true} }
	}
	// no: over one of its sides
	p, keep = nearest_segment(a, b)
	if q, k := nearest_segment(a, c); vdot(q, q) < vdot(p, p) { p, keep = q, {k[0], false, k[1]} }
	if q, k := nearest_segment(b, c); vdot(q, q) < vdot(p, p) { p, keep = q, {false, k[0], k[1]} }
	return
}

// ---------------- for Jolt ----------------

when !JOLT {

Solid_Mesh :: struct {}

} else {

Solid_Mesh :: struct { shape: rawptr, grow: f32, bad: bool } // made with the model `grow` times bigger

@(private = "file") THIN  :: 0.01 // nothing is less than this from its middle to its side
@(private = "file") ENOUGH :: 1e6

// The shape of a body. Whoever asks for it lets it go with Shape_Destroy. What cannot be made is a box.
shape3_make :: proc(n: ^Node, f: ^Form3) -> rawptr {
	if n.kind == .Walker3D {
		radius, height := walker3d_sizes(n)
		GAP :: 0.04 // what it stands on is not something it runs into
		gap := min(f32(GAP), radius * 0.2)
		return upright_capsule(radius, height - gap, gap)
	}
	a, b, c := sane(f.x * f.size.x, BIG_3D), sane(f.y * f.size.y, BIG_3D), sane(f.z * f.size.z, BIG_3D) // its sides
	if n.model != nil {
		if s := model_shape(n.model, f, a, b, c); s != nil { return s }
		warn("%s: the model %s has no usable collision shape: it gets a box", n.name, n.model.path)
		k := n.model.hi - n.model.lo
		half := half_sides(a * k.x, b * k.y, c * k.z)
		box := BoxShape_Create(half, box_edge(half))
		defer Shape_Destroy(box)
		middle := (n.model.hi + n.model.lo) * 0.5
		return RotatedTranslatedShape_Create(a * middle.x + b * middle.y + c * middle.z, nil, box)
	}
	half := half_sides(a, b, c)
	even := straight(a, b, c)
	round :: proc(p, q: f32) -> bool { return abs(p - q) <= 1e-3 * max(p, q) }
	points := make([dynamic]Vec3, context.temp_allocator)
	ring :: proc(points: ^[dynamic]Vec3, a, c, middle: Vec3, wide: f32, corners: int) {
		for i in 0 ..< corners {
			turn := f32(i) / f32(corners) * 2 * math.PI
			append(points, middle + (a * math.cos(turn) + c * math.sin(turn)) * (wide * 0.5))
		}
	}
	switch f.shape {
	case .Box:
		if even { return BoxShape_Create(half, box_edge(half)) }
		for i in 0 ..< 8 { append(&points, a * (i & 1 != 0 ? 0.5 : -0.5) + b * (i & 2 != 0 ? 0.5 : -0.5) + c * (i & 4 != 0 ? 0.5 : -0.5)) }
	case .Sphere:
		if even && round(half.x, half.y) && round(half.y, half.z) { return SphereShape_Create(half.x) }
		RINGS :: 10
		append(&points, b * 0.5, b * -0.5)
		for i in 1 ..< RINGS {
			down := f32(i) / RINGS * math.PI
			ring(&points, a, c, b * (math.cos(down) * 0.5), math.sin(down), 18)
		}
	case .Cylinder:
		if even && round(half.x, half.z) {
			s := CylinderShapeSettings_Create(half.y, half.x, box_edge(half))
			defer ShapeSettings_Destroy(s)
			if shape := CylinderShapeSettings_CreateShape(s); shape != nil { return shape }
		}
		ring(&points, a, c, b * 0.5, 1, 28)
		ring(&points, a, c, b * -0.5, 1, 28)
	case .Cone:
		if even && round(half.x, half.z) && b.y > 0 {
			s := TaperedCylinderShapeSettings_Create(half.y, 0, half.x, 0, nil)
			defer ShapeSettings_Destroy(s)
			if shape := TaperedCylinderShapeSettings_CreateShape(s); shape != nil { return shape }
		}
		append(&points, b * 0.5)
		ring(&points, a, c, b * -0.5, 1, 28)
	case .Plane:
		down := vnorm(vcross(a, c)) * f.thick
		if down == {} { down = {0, -f.thick, 0} }
		if vdot(down, f.y) > 0 { down = -down }
		if even {
			box := BoxShape_Create({half.x, f.thick * 0.5, half.z}, min(0.02, half.x * 0.5, half.z * 0.5))
			defer Shape_Destroy(box)
			return RotatedTranslatedShape_Create(down * 0.5, nil, box)
		}
		for i in 0 ..< 8 { append(&points, a * (i & 1 != 0 ? 0.5 : -0.5) + c * (i & 2 != 0 ? 0.5 : -0.5) + (i & 4 != 0 ? down : {})) }
	}
	if shape := hull_shape(points[:], min(0.02, min(half.x, half.y, half.z) * 0.2)); shape != nil { return shape }
	return BoxShape_Create(half, box_edge(half)) // squashed flat
}

// A capsule that begins `from` above the origin.
upright_capsule :: proc(radius, height, from: f32) -> rawptr {
	wide := min(radius, height * 0.5 - 0.002)
	capsule := CapsuleShape_Create(max(height * 0.5 - wide, 0.002), wide)
	defer Shape_Destroy(capsule)
	return RotatedTranslatedShape_Create({0, from + height * 0.5, 0}, nil, capsule)
}

@(private = "file")
straight :: proc(a, b, c: Vec3) -> bool { return max(abs(b.x), abs(c.x), abs(c.y)) <= 1e-4 * max(abs(a.x), abs(b.y), abs(c.z)) && a.y == 0 && a.z == 0 && b.z == 0 }

@(private = "file")
half_sides :: proc(a, b, c: Vec3) -> Vec3 {
	return {clamp(abs(a.x) * 0.5, THIN, ENOUGH), clamp(abs(b.y) * 0.5, THIN, ENOUGH), clamp(abs(c.z) * 0.5, THIN, ENOUGH)}
}

// How round its edges are: Jolt goes faster, and nothing gets caught in them.
@(private = "file")
box_edge :: proc(half: Vec3) -> f32 { return min(0.05, min(half.x, half.y, half.z) * 0.5) }

@(private = "file")
hull_shape :: proc(points: []Vec3, edge: f32) -> rawptr {
	s := ConvexHullShapeSettings_Create(raw_data(points), u32(len(points)), edge)
	defer ShapeSettings_Destroy(s)
	return ConvexHullShapeSettings_CreateShape(s)
}

@(private = "file")
triangles_shape :: proc(m: ^Mesh, points: []Vec3, mirrored: bool) -> rawptr {
	tris := make([]Indexed_Triangle, len(m.idx) / 3)
	defer delete(tris)
	for &t, i in tris {
		t.i = {m.idx[i * 3], m.idx[i * 3 + 1], m.idx[i * 3 + 2]}
		if mirrored { t.i = t.i.xzy }
	}
	s := MeshShapeSettings_Create2(raw_data(points), u32(len(points)), raw_data(tris), u32(len(tris)))
	defer ShapeSettings_Destroy(s)
	MeshShapeSettings_Sanitize(s)
	return MeshShapeSettings_CreateShape(s)
}

// Things that stay put or are moved by hand collide with every triangle of the model. Dynamic ones use the tightest shape without dents
// around it. It is worked out once for each model, however many nodes have it.
@(private = "file")
model_shape :: proc(m: ^Mesh, f: ^Form3, a, b, c: Vec3) -> rawptr {
	m := m.base != nil ? m.base : m
	k := m.hi - m.lo
	small := min(abs(a.x) * k.x, abs(b.y) * k.y, abs(c.z) * k.z)
	if !straight(a, b, c) { // no scale gives this: another shape
		points := make([]Vec3, len(m.pos))
		defer delete(points)
		for p, i in m.pos { points[i] = a * p.x + b * p.y + c * p.z }
		return f.hull ? hull_shape(points, min(0.02, small * 0.1)) : triangles_shape(m, points, vdot(vcross(a, b), c) < 0)
	}
	s := &m.solid[f.hull ? 1 : 0]
	if s.shape == nil && !s.bad {
		s.grow = 1
		if long := max(k.x, k.y, k.z); long > 0 && long < 1 { s.grow = 1 / long } // Jolt works in meters: tiny models lose their details
		points := make([]Vec3, len(m.pos))
		defer delete(points)
		for p, i in m.pos { points[i] = p * s.grow }
		s.shape = f.hull ? hull_shape(points, min(0.02, min(k.x, k.y, k.z) * s.grow * 0.1)) : triangles_shape(m, points, false)
		s.bad = s.shape == nil
	}
	if s.bad { return nil }
	scale := Vec3{a.x, b.y, c.z} / s.grow
	for &v in scale { if abs(v) < 1e-5 { v = v < 0 ? -1e-5 : 1e-5 } }
	return Shape_ScaleShape(s.shape, scale)
}

}
