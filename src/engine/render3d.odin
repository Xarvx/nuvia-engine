package engine

import "core:math"
import SDL "vendor:sdl2"

// The 3D world: its numbers, the built-in shapes and what a camera sees of them. It is drawn by the processor (raster3d.odin) or by
// the graphics card (render_gl.odin), in an image that is stretched under the 2D layer.
//
// Right-handed, +Y up; a node looks along its -Z ("forward"). Angles are in degrees: first around Y (yaw), then X (pitch), then Z (roll).

Mat4 :: matrix[4, 4]f32
Vec3 :: [3]f32

Mesh_Shape :: enum { Box, Sphere, Plane, Cylinder, Cone }
SHAPE_NAMES := [Mesh_Shape]string{.Box = "box", .Sphere = "sphere", .Plane = "plane", .Cylinder = "cylinder", .Cone = "cone"}

// ---------------- math ----------------

DEG :: math.PI / 180

rot_matrix :: proc(deg: Vec3) -> Mat4 {
	if deg == {} { return Mat4(1) }
	sx, cx := math.sin(deg.x * DEG), math.cos(deg.x * DEG)
	sy, cy := math.sin(deg.y * DEG), math.cos(deg.y * DEG)
	sz, cz := math.sin(deg.z * DEG), math.cos(deg.z * DEG)
	// R = Ry * Rx * Rz
	return Mat4{
		cy * cz + sy * sx * sz, -cy * sz + sy * sx * cz, sy * cx, 0,
		cx * sz,                 cx * cz,                 -sx,     0,
		-sy * cz + cy * sx * sz, sy * sz + cy * sx * cz,  cy * cx, 0,
		0, 0, 0, 1,
	}
}

node_local_matrix3 :: proc(n: ^Node) -> Mat4 {
	m := rot_matrix(n.rot3)
	for i in 0 ..< 3 { for r in 0 ..< 3 { m[r, i] *= n.scale3[i] } }
	m[0, 3], m[1, 3], m[2, 3] = n.pos3.x, n.pos3.y, n.pos3.z
	return m
}

node_global_matrix3 :: proc(n: ^Node) -> Mat4 {
	m := node_local_matrix3(n)
	if up, ok := node_parent_matrix3(n); ok { m = up * m }
	return m
}

// What a node moves with: its parent or a bone of it. ok = false when nothing 3D holds it.
node_parent_matrix3 :: proc(n: ^Node) -> (m: Mat4, ok: bool) {
	if n.parent == nil || !is_3d(n.parent) { return Mat4(1), false }
	m = node_global_matrix3(n.parent)
	if n.bone != "" { if b, found := bone_matrix(n); found { m = m * b } }
	return m, true
}

mat_col :: proc(m: Mat4, i: int) -> Vec3 { return {m[0, i], m[1, i], m[2, i]} }

vnorm :: proc(v: Vec3) -> Vec3 {
	l := math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
	if l < 1e-9 { return {} }
	return v / l
}
vdot :: proc(a, b: Vec3) -> f32 { return a.x * b.x + a.y * b.y + a.z * b.z }
vcross :: proc(a, b: Vec3) -> Vec3 { return {a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x} }
vlen :: proc(v: Vec3) -> f32 { return math.sqrt(vdot(v, v)) }

// Euler angles (degrees) of an orthonormal basis, inverse of rot_matrix.
euler_from_basis :: proc(x, y, z: Vec3) -> Vec3 {
	// rows of R: R[1][2] = -sx ...; columns are x, y, z
	sx := clamp(-z.y, -1, 1)
	pitch := math.asin(sx)
	yaw, roll: f32
	if abs(sx) < 0.99999 {
		yaw = math.atan2(z.x, z.z)
		roll = math.atan2(x.y, y.y)
	} else {
		yaw = math.atan2(-x.z, x.x)
	}
	return {pitch / DEG, yaw / DEG, roll / DEG}
}

// Rotation (degrees) that makes a node at `from` look at `to` (its -Z points at the target).
look_rotation :: proc(from, to, up: Vec3) -> Vec3 {
	zax := vnorm(from - to)
	if vlen(zax) == 0 { return {} }
	xax := vnorm(vcross(up, zax))
	if vlen(xax) == 0 { xax = vnorm(vcross({1, 0, 0}, zax)) } // looking straight along `up`
	yax := vcross(zax, xax)
	return euler_from_basis(xax, yax, zax)
}

// ---------------- primitive meshes ----------------

Mesh :: struct {
	pos, nrm: [dynamic]Vec3,
	uv:       [dynamic]Vec2, // (0, 0) = top left corner of the picture
	idx:      [dynamic]u32,
	parts:    [dynamic]Mesh_Part,
	images:   [dynamic]^Image3, // owned by the model
	lo, hi:   Vec3,   // box around it
	path:     string, // model file; "" = built-in shape
	id:       int,    // models: 1, 2, 3...
	stamp:    i64,    // models: when their file was written
	gpu:      GL_Mesh,
	rig:      ^Rig,   // bones and animations (rig3d.odin); nil = it never moves
	base:     ^Mesh,  // a Pose: the model it shares everything with but pos and nrm
	moved:    bool,   // a Pose: pos and nrm changed since they were sent to the GPU
	solid:    [2]Solid_Mesh, // models: what Physics3D makes from it, its triangles and the tightest shape around it (shapes3d.odin)
}
// Triangles that share a material.
Mesh_Part :: struct {
	first, count:   int, // indices
	vfirst, vcount: int, // vertices
	color:  Vec3,
	image:  ^Image3,     // nil = plain colour
	cutout: bool,        // skip the see-through pixels of the picture
}

@(private) meshes: [Mesh_Shape]^Mesh

get_mesh :: proc(shape: Mesh_Shape) -> ^Mesh {
	if meshes[shape] != nil { return meshes[shape] }
	m := new(Mesh)
	switch shape {
	case .Box:
		faces := [6][3]Vec3{ // normal, u, v  (u x v = normal)
			{{1, 0, 0}, {0, 0, -1}, {0, 1, 0}}, {{-1, 0, 0}, {0, 0, 1}, {0, 1, 0}},
			{{0, 1, 0}, {1, 0, 0}, {0, 0, -1}}, {{0, -1, 0}, {1, 0, 0}, {0, 0, 1}},
			{{0, 0, 1}, {1, 0, 0}, {0, 1, 0}}, {{0, 0, -1}, {-1, 0, 0}, {0, 1, 0}},
		}
		for f in faces { quad(m, f[0], f[1], f[2], 0.5) }
	case .Plane:
		quad(m, {0, 1, 0}, {1, 0, 0}, {0, 0, -1}, 0.5, 0)
	case .Sphere:
		stacks, slices := 14, 24
		for i in 0 ..= stacks {
			th := f32(i) / f32(stacks) * math.PI
			for j in 0 ..= slices {
				ph := f32(j) / f32(slices) * 2 * math.PI
				n := Vec3{math.sin(th) * math.cos(ph), math.cos(th), math.sin(th) * math.sin(ph)}
				append(&m.pos, n * 0.5); append(&m.nrm, n); append(&m.uv, Vec2{1 - f32(j) / f32(slices), f32(i) / f32(stacks)})
			}
		}
		for i in 0 ..< stacks {
			for j in 0 ..< slices {
				a := u32(i * (slices + 1) + j); b := a + u32(slices + 1); c := b + 1; d := a + 1
				append(&m.idx, a, c, b, a, d, c)
			}
		}
	case .Cylinder, .Cone:
		slices := 28
		cone := shape == .Cone
		base := len(m.pos)
		for j in 0 ..= slices {
			ph := f32(j) / f32(slices) * 2 * math.PI
			cs, sn := math.cos(ph), math.sin(ph)
			n := cone ? vnorm({cs, 0.5, sn}) : Vec3{cs, 0, sn}
			append(&m.pos, cone ? Vec3{0, 0.5, 0} : Vec3{cs * 0.5, 0.5, sn * 0.5}); append(&m.nrm, n); append(&m.uv, Vec2{1 - f32(j) / f32(slices), 0})
			append(&m.pos, Vec3{cs * 0.5, -0.5, sn * 0.5}); append(&m.nrm, n); append(&m.uv, Vec2{1 - f32(j) / f32(slices), 1})
		}
		for j in 0 ..< slices {
			t0 := u32(base + j * 2); b0 := t0 + 1; t1 := t0 + 2; b1 := t0 + 3
			if cone { append(&m.idx, t0, b1, b0) } else { append(&m.idx, t0, b1, b0, t0, t1, b1) }
		}
		caps := cone ? []f32{-1} : []f32{1, -1}
		for side in caps {
			c0 := u32(len(m.pos))
			append(&m.pos, Vec3{0, side * 0.5, 0}); append(&m.nrm, Vec3{0, side, 0}); append(&m.uv, Vec2{0.5, 0.5})
			r0 := u32(len(m.pos))
			for j in 0 ..= slices {
				ph := f32(j) / f32(slices) * 2 * math.PI
				append(&m.pos, Vec3{math.cos(ph) * 0.5, side * 0.5, math.sin(ph) * 0.5}); append(&m.nrm, Vec3{0, side, 0}); append(&m.uv, Vec2{0.5 + math.cos(ph) * 0.5, 0.5 + side * math.sin(ph) * 0.5})
			}
			for j in 0 ..< slices {
				a, b := r0 + u32(j), r0 + u32(j) + 1
				if side > 0 { append(&m.idx, c0, b, a) } else { append(&m.idx, c0, a, b) }
			}
		}
	}
	append(&m.parts, Mesh_Part{count = len(m.idx), vcount = len(m.pos), color = {1, 1, 1}})
	m.lo, m.hi = {-0.5, -0.5, -0.5}, {0.5, 0.5, 0.5}
	if shape == .Plane { m.lo.y, m.hi.y = 0, 0 }
	meshes[shape] = m
	return m
}

// One flat quad (u x v = n) with half-size `h`; `y` is an optional offset along the normal (defaults to h).
@(private)
quad :: proc(m: ^Mesh, n, u, v: Vec3, h: f32, off := f32(-1)) {
	o := off < 0 ? h : off
	base := u32(len(m.pos))
	for s in ([4][2]f32{{-1, -1}, {1, -1}, {1, 1}, {-1, 1}}) {
		append(&m.pos, n * o + u * (s.x * h) + v * (s.y * h))
		append(&m.nrm, n); append(&m.uv, Vec2{0.5 + s.x * 0.5, 0.5 - s.y * 0.5})
	}
	append(&m.idx, base, base + 1, base + 2, base, base + 2, base + 3)
}

// The one that is used, like in 2D: the first of the tree that is visible.
find_camera3d :: proc() -> ^Node { return first_shown(.Camera_3D) }

// Draws the 3D layer of the scene seen by `cam` into `dst` (nil = the whole render target).
// `scale` = internal resolution relative to dst (0.5 = half size, softer and cheaper).
// The tree is first reduced to a Render_Scene (render_scene.odin); the backend only sees that.
render_3d :: proc(cam: ^Node, dst: ^SDL.Rect, dst_w, dst_h: int, scale: f32) {
	scene := extract_render_scene(cam)
	switch active_backend() {
	case .GL:
		if !render_gl(&scene, dst, dst_w, dst_h, scale) { render_software(&scene, dst, dst_w, dst_h, scale) }
	case .Software, .Auto: render_software(&scene, dst, dst_w, dst_h, scale)
	}
}

// What the camera sees, in an image of w x h.
@(private)
View :: struct { pos, right, up, back: Vec3, f, aspect, near, far, w, h: f32 }

@(private)
view_of :: proc(c: ^Render_Camera, w, h: int) -> View {
	near := max(c.near, 0.001)
	return {
		pos = mat_col(c.world, 3), right = vnorm(mat_col(c.world, 0)), up = vnorm(mat_col(c.world, 1)), back = vnorm(mat_col(c.world, 2)),
		f = 1 / math.tan(clamp(c.fov, 5, 170) * DEG * 0.5), aspect = f32(w) / f32(h), near = near, far = max(c.far, near + 1), w = f32(w), h = f32(h),
	}
}

// False when the box of the mesh is completely outside what the camera sees.
@(private)
box_in_view :: proc(m: ^Render_Mesh, view: ^View) -> bool {
	lo, hi := m.mesh.lo * m.size, m.mesh.hi * m.size
	out: [6]int
	for i in 0 ..< 8 {
		c := mat_col(m.world, 0) * (i & 1 != 0 ? hi.x : lo.x) + mat_col(m.world, 1) * (i & 2 != 0 ? hi.y : lo.y) + mat_col(m.world, 2) * (i & 4 != 0 ? hi.z : lo.z) + mat_col(m.world, 3) - view.pos
		x, y, z := vdot(c, view.right) * view.f / view.aspect, vdot(c, view.up) * view.f, -vdot(c, view.back)
		if x < -z { out[0] += 1 }
		if x > z { out[1] += 1 }
		if y < -z { out[2] += 1 }
		if y > z { out[3] += 1 }
		if z < view.near { out[4] += 1 }
		if z > view.far { out[5] += 1 }
	}
	for n in out { if n == 8 { return false } }
	return true
}

// ---------------- helpers for tools (editor gizmos, picking) ----------------

// The mesh a Mesh3D draws: its model (as its animation has it now) or, without one, its shape.
node_mesh :: proc(n: ^Node) -> ^Mesh {
	if n.pose != nil { pose_update(n); return &n.pose.mesh }
	return n.model != nil ? n.model : get_mesh(n.shape)
}

// Opposite corners of a Mesh3D (or Zone3D), before the node's own transform.
node_box :: proc(n: ^Node) -> (lo, hi: Vec3) {
	if n.kind != .Mesh3D { return n.size3 * -0.5, n.size3 * 0.5 }
	m := node_mesh(n)
	return m.lo * n.size3, m.hi * n.size3
}

// Corner 0..7 of that box in the world.
node_box_corner :: proc(n: ^Node, gm: Mat4, i: int) -> Vec3 {
	lo, hi := node_box(n)
	return mat_col(gm, 0) * (i & 1 != 0 ? hi.x : lo.x) + mat_col(gm, 1) * (i & 2 != 0 ? hi.y : lo.y) + mat_col(gm, 2) * (i & 4 != 0 ? hi.z : lo.z) + mat_col(gm, 3)
}

// Projects a world point as seen by `cam` into a w x h area. ok = false when it is behind the camera.
project_point :: proc(cam: ^Node, w, h: f32, p: Vec3) -> (Vec2, bool) {
	cg := node_global_matrix3(cam)
	d := p - mat_col(cg, 3)
	x, y, z := vdot(d, vnorm(mat_col(cg, 0))), vdot(d, vnorm(mat_col(cg, 1))), -vdot(d, vnorm(mat_col(cg, 2)))
	if z < max(cam.near_clip, 0.001) { return {}, false }
	f := 1 / math.tan(clamp(cam.fov, 5, 170) * DEG * 0.5)
	return {(x / z * f / (w / h) * 0.5 + 0.5) * w, (0.5 - y / z * f * 0.5) * h}, true
}

// Like project_point for a segment, clipping it against the near plane first.
project_segment :: proc(cam: ^Node, w, h: f32, a, b: Vec3) -> (pa, pb: Vec2, ok: bool) {
	cg := node_global_matrix3(cam)
	o, back := mat_col(cg, 3), vnorm(mat_col(cg, 2))
	near := max(cam.near_clip, 0.001)
	da, db := -vdot(a - o, back), -vdot(b - o, back) // depths
	if da < near && db < near { return {}, {}, false }
	a2, b2 := a, b
	if da < near { a2 = a + (b - a) * ((near - da) / (db - da)) }
	if db < near { b2 = b + (a - b) * ((near - db) / (da - db)) }
	p1, ok1 := project_point(cam, w, h, a2)
	p2, ok2 := project_point(cam, w, h, b2)
	return p1, p2, ok1 && ok2
}

// Ray through pixel (px, py) of a w x h area: origin and unit direction in world space.
camera_ray :: proc(cam: ^Node, w, h, px, py: f32) -> (origin, dir: Vec3) {
	cg := node_global_matrix3(cam)
	f := 1 / math.tan(clamp(cam.fov, 5, 170) * DEG * 0.5)
	nx, ny := px / w * 2 - 1, 1 - py / h * 2
	dir = vnorm(-vnorm(mat_col(cg, 2)) + vnorm(mat_col(cg, 0)) * (nx * (w / h) / f) + vnorm(mat_col(cg, 1)) * (ny / f))
	return mat_col(cg, 3), dir
}

// Distance along the ray to a Mesh3D: its box, or the triangles of its model. -1 = miss.
ray_hit_mesh :: proc(n: ^Node, origin, dir: Vec3) -> f32 {
	inv := linalg_inverse(node_global_matrix3(n))
	lo := Vec3{inv[0, 0] * origin.x + inv[0, 1] * origin.y + inv[0, 2] * origin.z + inv[0, 3], inv[1, 0] * origin.x + inv[1, 1] * origin.y + inv[1, 2] * origin.z + inv[1, 3], inv[2, 0] * origin.x + inv[2, 1] * origin.y + inv[2, 2] * origin.z + inv[2, 3]}
	ld := Vec3{inv[0, 0] * dir.x + inv[0, 1] * dir.y + inv[0, 2] * dir.z, inv[1, 0] * dir.x + inv[1, 1] * dir.y + inv[1, 2] * dir.z, inv[2, 0] * dir.x + inv[2, 1] * dir.y + inv[2, 2] * dir.z}
	lo /= n.size3; ld /= n.size3
	mesh := node_mesh(n)
	blo, bhi := mesh.lo, mesh.hi
	for i in 0 ..< 3 { if bhi[i] - blo[i] < 0.04 { mid := (blo[i] + bhi[i]) * 0.5; blo[i], bhi[i] = min(blo[i], mid - 0.02), max(bhi[i], mid + 0.02) } } // flat things
	t0, t1: f32 = 0, 1e9
	for i in 0 ..< 3 {
		if abs(ld[i]) < 1e-8 {
			if lo[i] < blo[i] || lo[i] > bhi[i] { return -1 }
			continue
		}
		a, b := (blo[i] - lo[i]) / ld[i], (bhi[i] - lo[i]) / ld[i]
		if a > b { a, b = b, a }
		t0, t1 = max(t0, a), min(t1, b)
		if t0 > t1 { return -1 }
	}
	// t is in local units along a non-normalised direction: convert to world distance (ld was not renormalised, so
	// the parameter is the same in world space as long as `dir` has unit length and the matrices are affine)
	if n.model == nil { return t0 }
	best: f32 = -1
	for i := 0; i + 2 < len(mesh.idx); i += 3 {
		a := mesh.pos[mesh.idx[i]]
		e1, e2 := mesh.pos[mesh.idx[i + 1]] - a, mesh.pos[mesh.idx[i + 2]] - a
		p := vcross(ld, e2)
		det := vdot(e1, p)
		if abs(det) < 1e-12 { continue }
		s := lo - a
		u := vdot(s, p) / det
		q := vcross(s, e1)
		v := vdot(ld, q) / det
		t := vdot(e2, q) / det
		if u >= 0 && v >= 0 && u + v <= 1 && t >= 0 && (best < 0 || t < best) { best = t }
	}
	return best
}
