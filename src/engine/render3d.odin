package engine

import "core:math"
import SDL "vendor:sdl2"

// Nuvia 3D: a small software rasterizer (z-buffer, perspective-correct colours) that draws into a low-res
// framebuffer which is then stretched under the 2D layer. Why software: it behaves identically on Windows,
// Linux, macOS and Android, needs no GPU API, and its soft look is part of Nuvia's style (see docs/3D.md).
//
// Conventions: right-handed, +Y up, a node looks down its local -Z ("forward"). Angles are DEGREES, ordered
// yaw(Y) -> pitch(X) -> roll(Z).

Mat4 :: matrix[4, 4]f32
Vec3 :: [3]f32

Mesh_Shape :: enum { Box, Sphere, Plane, Cylinder, Cone }
SHAPE_NAMES := [Mesh_Shape]string{.Box = "box", .Sphere = "sphere", .Plane = "plane", .Cylinder = "cylinder", .Cone = "cone"}

is_3d :: proc(n: ^Node) -> bool {
	#partial switch n.kind {
	case .Node3D, .Mesh3D, .Camera3D, .Sun3D, .Sky3D, .Walker3D, .Zone3D, .Joint3D, .Lamp3D: return true
	}
	return false
}

// ---------------- math ----------------

DEG :: math.PI / 180

rot_matrix :: proc(deg: Vec3) -> Mat4 {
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
	if n.parent != nil && is_3d(n.parent) { m = node_global_matrix3(n.parent) * m }
	return m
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

Mesh :: struct { pos, nrm: [dynamic]Vec3, idx: [dynamic]u32 }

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
				append(&m.pos, n * 0.5); append(&m.nrm, n)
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
			append(&m.pos, cone ? Vec3{0, 0.5, 0} : Vec3{cs * 0.5, 0.5, sn * 0.5}); append(&m.nrm, n)
			append(&m.pos, Vec3{cs * 0.5, -0.5, sn * 0.5}); append(&m.nrm, n)
		}
		for j in 0 ..< slices {
			t0 := u32(base + j * 2); b0 := t0 + 1; t1 := t0 + 2; b1 := t0 + 3
			if cone { append(&m.idx, t0, b1, b0) } else { append(&m.idx, t0, b1, b0, t0, t1, b1) }
		}
		caps := cone ? []f32{-1} : []f32{1, -1}
		for side in caps {
			c0 := u32(len(m.pos))
			append(&m.pos, Vec3{0, side * 0.5, 0}); append(&m.nrm, Vec3{0, side, 0})
			r0 := u32(len(m.pos))
			for j in 0 ..= slices {
				ph := f32(j) / f32(slices) * 2 * math.PI
				append(&m.pos, Vec3{math.cos(ph) * 0.5, side * 0.5, math.sin(ph) * 0.5}); append(&m.nrm, Vec3{0, side, 0})
			}
			for j in 0 ..< slices {
				a, b := r0 + u32(j), r0 + u32(j) + 1
				if side > 0 { append(&m.idx, c0, b, a) } else { append(&m.idx, c0, a, b) }
			}
		}
	}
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
		append(&m.nrm, n)
	}
	append(&m.idx, base, base + 1, base + 2, base, base + 2, base + 3)
}

// ---------------- framebuffer ----------------

@(private)
R3D :: struct {
	w, h:   int,
	color:  []u32,
	depth:  []f32,   // stores 1/z (bigger = nearer)
	tex:    ^SDL.Texture,
}
@(private) r3d: R3D

find_node_kind :: proc(n: ^Node, kind: Node_Kind) -> ^Node {
	if n.freed { return nil }
	if n.kind == kind { return n }
	for c in n.children { if r := find_node_kind(c, kind); r != nil { return r } }
	return nil
}

find_camera3d :: proc() -> ^Node { return find_node_kind(g.root, .Camera3D) }
scene_has_3d :: proc() -> bool { return find_camera3d() != nil }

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

// (Re)creates the CPU buffers + the streaming texture the 3D view is shown through (both backends use it).
r3d_ensure :: proc(w, h: int) {
	if r3d.w == w && r3d.h == h && r3d.tex != nil { return }
	if r3d.tex != nil { SDL.DestroyTexture(r3d.tex) }
	delete(r3d.color); delete(r3d.depth)
	r3d = R3D{w = w, h = h, color = make([]u32, w * h), depth = make([]f32, w * h)}
	if g.renderer == nil { return } // tests
	r3d.tex = SDL.CreateTexture(g.renderer, .ARGB8888, .STREAMING, i32(w), i32(h))
	SDL.SetTextureScaleMode(r3d.tex, .Linear)
}

@(private)
render_software :: proc(scene: ^Render_Scene, dst: ^SDL.Rect, dst_w, dst_h: int, scale: f32) {
	w, h := max(int(f32(dst_w) * scale), 16), max(int(f32(dst_h) * scale), 16)
	r3d_ensure(w, h)
	raster_scene(scene)
	SDL.UpdateTexture(r3d.tex, nil, raw_data(r3d.color), i32(w * 4))
	SDL.RenderCopy(g.renderer, r3d.tex, nil, dst)
}

// Draws the scene into r3d.color (whatever its size is). Needs no window.
@(private)
raster_scene :: proc(scene: ^Render_Scene) {
	w, h := r3d.w, r3d.h
	light := &scene.light

	// sky gradient + clear depth
	for y in 0 ..< h {
		t := f32(y) / f32(h - 1)
		c := light.sky_top + (light.sky_bottom - light.sky_top) * (t * t * (3 - 2 * t))
		px := pack(c)
		row := r3d.color[y * w:(y + 1) * w]
		for x in 0 ..< w { row[x] = px }
	}
	for i in 0 ..< len(r3d.depth) { r3d.depth[i] = 0 }

	cg := scene.camera.world
	view := View{
		pos = mat_col(cg, 3), right = vnorm(mat_col(cg, 0)), up = vnorm(mat_col(cg, 1)), back = vnorm(mat_col(cg, 2)),
		f = 1 / math.tan(clamp(scene.camera.fov, 5, 170) * DEG * 0.5), aspect = f32(w) / f32(h),
		near = max(scene.camera.near, 0.001), w = f32(w), h = f32(h),
	}
	shadow := fit_shadow(scene, view.aspect, SHADOW_SIZE)
	if shadow.on { draw_shadow_map(scene, &shadow) }
	for &lamp in scene.lamps { lamp_rect(&lamp, &view) }
	for &m in scene.meshes { draw_mesh(&m, &view, scene, &shadow) }

	if scene.antialias { smooth_edges() }
}

// For tests: draws what `cam` sees into a w x h image (0xAARRGGBB) without a window.
render_to_pixels :: proc(cam: ^Node, w, h: int) -> []u32 {
	r3d_ensure(w, h)
	scene := extract_render_scene(cam)
	raster_scene(&scene)
	return r3d.color
}

@(private)
View :: struct { pos, right, up, back: Vec3, f, aspect, near, w, h: f32 }

@(private)
pack :: proc(c: Vec3) -> u32 {
	return 0xFF000000 | u32(clamp(c.r, 0, 1) * 255 + 0.5) << 16 | u32(clamp(c.g, 0, 1) * 255 + 0.5) << 8 | u32(clamp(c.b, 0, 1) * 255 + 0.5)
}

@(private)
Vtx :: struct { x, y, iz: f32, a, b: V8 } // a, b are divided by z

// What is interpolated over a triangle. a = colour (3), sun light a shadow may take, shadow map position (3), share left by
// the fog. b = world position (3), -, normal (3), -; only used with lamps.
@(private)
V8 :: #simd[8]f32

@(private)
Shading :: struct {
	shadow:   ^Shadow_View,
	map_size: int,
	sun:      Vec3, // colour of the sun on this mesh
	base:     Vec3,
	lamps:    [MAX_LAMPS]Render_Lamp,
	lamp_count, bands: int,
}

@(private)
draw_mesh :: proc(m: ^Render_Mesh, view: ^View, scene: ^Render_Scene, shadow: ^Shadow_View) {
	light := &scene.light
	mesh := get_mesh(m.shape)
	gm := m.world
	sz := m.size
	// world-space basis (with node scale) for positions; inverse-scale for normals
	cx, cy, cz := mat_col(gm, 0) * sz.x, mat_col(gm, 1) * sz.y, mat_col(gm, 2) * sz.z
	org := mat_col(gm, 3)
	lx, ly, lz := max(vlen(mat_col(gm, 0)), 1e-6), max(vlen(mat_col(gm, 1)), 1e-6), max(vlen(mat_col(gm, 2)), 1e-6)
	nx, ny, nz := mat_col(gm, 0) / lx, mat_col(gm, 1) / ly, mat_col(gm, 2) / lz
	// total scale along each local axis = |col| * size
	inv := Vec3{1 / max(lx * sz.x, 1e-6), 1 / max(ly * sz.y, 1e-6), 1 / max(lz * sz.z, 1e-6)}
	base := m.color
	fog_col := light.sky_bottom
	sh := Shading{shadow = shadow, map_size = int(shadow.size), sun = base * light.sun_col, base = base, bands = light.bands}
	sh.lamp_count = mesh_lamps(scene, m, &sh.lamps)
	push, bias := shadow_offset(shadow), shadow_bias(shadow)

	count := len(mesh.pos)
	verts := make([]Vtx3, count, context.temp_allocator)
	vz := make([]f32, count, context.temp_allocator) // view-space depth (positive = in front)
	for i in 0 ..< count {
		p := mesh.pos[i]
		world := org + cx * p.x + cy * p.y + cz * p.z
		d := world - view.pos
		verts[i].p = {vdot(d, view.right), vdot(d, view.up), vdot(d, view.back)} // z < 0 in front
		vz[i] = -verts[i].p.z
		// normal: R * (n / scale)
		q := mesh.nrm[i]
		nw := vnorm(nx * (q.x * inv.x) + ny * (q.y * inv.y) + nz * (q.z * inv.z))
		facing := vdot(nw, light.sun_dir)
		t := facing * 0.5 + 0.5
		t = light_bands(t * t, light.bands)
		hemi := light.sky_bottom + (light.sky_top - light.sky_bottom) * (nw.y * 0.5 + 0.5)
		lit := base * (hemi * light.ambient + light.sun_col * t)
		fogf := clamp(1 - math.exp(-light.fog * max(vz[i], 0)), 0, 1)
		c := lit + (fog_col - lit) * fogf
		cut: f32
		sc: Vec3
		if shadow.on {
			cut = t * shadow_weight(facing) * shadow.strength * (1 - fogf)
			sc = shadow_coord(shadow, world + nw * push)
			sc.z += bias
		}
		verts[i].a = {c.r, c.g, c.b, cut, sc.x, sc.y, sc.z, 1 - fogf}
		if sh.lamp_count > 0 { verts[i].b = {world.x, world.y, world.z, 0, nw.x, nw.y, nw.z, 0} }
	}

	tris := len(mesh.idx) / 3
	for t in 0 ..< tris {
		i0, i1, i2 := int(mesh.idx[t * 3]), int(mesh.idx[t * 3 + 1]), int(mesh.idx[t * 3 + 2])
		poly: [4]Vtx3
		cnt := clip_near([3]Vtx3{verts[i0], verts[i1], verts[i2]}, view.near, &poly)
		if cnt < 3 { continue }
		pv: [4]Vtx
		for k in 0 ..< cnt {
			p := poly[k]
			iz := 1 / -p.p.z
			ndc_x := p.p.x * iz * view.f / view.aspect
			ndc_y := p.p.y * iz * view.f
			pv[k] = Vtx{x = (ndc_x * 0.5 + 0.5) * view.w, y = (0.5 - ndc_y * 0.5) * view.h, iz = iz, a = p.a * V8(iz), b = p.b * V8(iz)}
		}
		for k in 1 ..< cnt - 1 {
			if sh.lamp_count > 0 { raster_tri(pv[0], pv[k], pv[k + 1], &sh, true) } else { raster_tri(pv[0], pv[k], pv[k + 1], &sh, false) }
		}
	}
}

@(private)
Vtx3 :: struct { p: Vec3, a, b: V8 }

// Clips a view-space triangle against the near plane (z = -near). Returns the polygon size (0, 3 or 4).
@(private)
clip_near :: proc(tri: [3]Vtx3, near: f32, out: ^[4]Vtx3) -> int {
	n := 0
	for i in 0 ..< 3 {
		a, b := tri[i], tri[(i + 1) % 3]
		a_in, b_in := -a.p.z >= near, -b.p.z >= near
		if a_in { out[n] = a; n += 1 }
		if a_in != b_in {
			t := (-near - a.p.z) / (b.p.z - a.p.z)
			out[n] = Vtx3{a.p + (b.p - a.p) * t, a.a + (b.a - a.a) * V8(t), a.b + (b.b - a.b) * V8(t)}
			n += 1
		}
	}
	return n
}

@(private)
raster_tri :: proc(a, b0, c0: Vtx, sh: ^Shading, $LAMPS: bool) {
	b, c := b0, c0
	area := (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
	if area >= 0 { return }  // back face (front faces are CCW in NDC = negative area with y down)
	b, c = c0, b0
	area = -area
	if area < 1e-6 { return }
	w, h := r3d.w, r3d.h
	minx := max(int(math.floor(min(a.x, b.x, c.x))), 0)
	maxx := min(int(math.ceil(max(a.x, b.x, c.x))), w - 1)
	miny := max(int(math.floor(min(a.y, b.y, c.y))), 0)
	maxy := min(int(math.ceil(max(a.y, b.y, c.y))), h - 1)
	if minx > maxx || miny > maxy { return }
	inv_area := 1 / area

	// edge functions w_i(p) = edge(v_j, v_k, p); each step in x/y is constant
	e0dx, e0dy := -(c.y - b.y), (c.x - b.x)   // opposite a
	e1dx, e1dy := -(a.y - c.y), (a.x - c.x)   // opposite b
	e2dx, e2dy := -(b.y - a.y), (b.x - a.x)   // opposite c
	px0, py0 := f32(minx) + 0.5, f32(miny) + 0.5
	r0 := (c.x - b.x) * (py0 - b.y) - (c.y - b.y) * (px0 - b.x)
	r1 := (a.x - c.x) * (py0 - c.y) - (a.y - c.y) * (px0 - c.x)
	r2 := (b.x - a.x) * (py0 - a.y) - (b.y - a.y) * (px0 - a.x)

	shadows := sh.shadow.on
	reach := sh.shadow.reach
	sm := shadow_map
	#no_bounds_check for y in miny ..= maxy {
		w0, w1, w2 := r0, r1, r2
		row := y * w
		when LAMPS {
			near: [MAX_LAMPS]^Render_Lamp // the ones that reach this row, and between which columns
			near_count := 0
			nx0, nx1 := w, -1
			lit_x := -2
			lit: Vec3
			for &lamp in sh.lamps[:sh.lamp_count] {
				if y < lamp.y0 || y > lamp.y1 { continue }
				near[near_count] = &lamp
				near_count += 1
				nx0, nx1 = min(nx0, lamp.x0), max(nx1, lamp.x1)
			}
		}
		for x in minx ..= maxx {
			if w0 >= 0 && w1 >= 0 && w2 >= 0 {
				iz := (w0 * a.iz + w1 * b.iz + w2 * c.iz) * inv_area
				if iz > r3d.depth[row + x] {
					r3d.depth[row + x] = iz
					k := inv_area / iz
					v := transmute([8]f32)((a.a * V8(w0) + b.a * V8(w1) + c.a * V8(w2)) * V8(k))
					col := Vec3{v[0], v[1], v[2]}
					if shadows && v[3] > 0.002 && iz * reach > 1 {
						s := shadow_at(sm, sh.map_size, {v[4], v[5], v[6]})
						if s > 0 { col -= sh.sun * (s * v[3] * min((1 - 1 / (iz * reach)) / SHADOW_FADE, 1)) }
					}
					when LAMPS {
						if x >= nx0 && x <= nx1 {
							if x > lit_x + 1 { // lamp light changes slowly: once every two pixels is enough
								lit_x = x
								lit = {}
								q := transmute([8]f32)((a.b * V8(w0) + b.b * V8(w1) + c.b * V8(w2)) * V8(k))
								for i in 0 ..< near_count {
									lamp := near[i]
									if x < lamp.x0 || x > lamp.x1 { continue }
									lit += lamp.color * lamp_light(lamp, {q[0], q[1], q[2]}, {q[4], q[5], q[6]}, sh.bands)
								}
							}
							col += sh.base * lit * v[7]
						}
					}
					r3d.color[row + x] = pack(col)
				}
			}
			w0 += e0dx; w1 += e1dx; w2 += e2dx
		}
		r0 += e0dy; r1 += e1dy; r2 += e2dy
	}
}

// ---------------- helpers for tools (editor gizmos, picking) ----------------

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

// Distance along the ray to a Mesh3D's bounding box (all primitives fit inside the unit cube). -1 = miss.
ray_hit_mesh :: proc(n: ^Node, origin, dir: Vec3) -> f32 {
	inv := linalg_inverse(node_global_matrix3(n))
	lo := Vec3{inv[0, 0] * origin.x + inv[0, 1] * origin.y + inv[0, 2] * origin.z + inv[0, 3], inv[1, 0] * origin.x + inv[1, 1] * origin.y + inv[1, 2] * origin.z + inv[1, 3], inv[2, 0] * origin.x + inv[2, 1] * origin.y + inv[2, 2] * origin.z + inv[2, 3]}
	ld := Vec3{inv[0, 0] * dir.x + inv[0, 1] * dir.y + inv[0, 2] * dir.z, inv[1, 0] * dir.x + inv[1, 1] * dir.y + inv[1, 2] * dir.z, inv[2, 0] * dir.x + inv[2, 1] * dir.y + inv[2, 2] * dir.z}
	lo /= n.size3; ld /= n.size3
	half := Vec3{0.5, 0.5, 0.5}
	if n.shape == .Plane { half.y = 0.02 }
	t0, t1: f32 = 0, 1e9
	for i in 0 ..< 3 {
		if abs(ld[i]) < 1e-8 {
			if abs(lo[i]) > half[i] { return -1 }
			continue
		}
		a, b := (-half[i] - lo[i]) / ld[i], (half[i] - lo[i]) / ld[i]
		if a > b { a, b = b, a }
		t0, t1 = max(t0, a), min(t1, b)
		if t0 > t1 { return -1 }
	}
	// t is in local units along a non-normalised direction: convert to world distance (ld was not renormalised, so
	// the parameter is the same in world space as long as `dir` has unit length and the matrices are affine)
	return t0
}


// ---------------- edge smoothing ----------------
// A small post filter in the spirit of FXAA, run on the low-res 3D image before it is stretched to the screen. It finds
// edges from colour contrast AND from the depth buffer (so a green box on a green floor still gets smoothed), then blends
// the pixel with samples taken along the edge. Cheap: only edge pixels pay for it.

@(private) aa_src: []u32
@(private) aa_luma: []f32

@(private)
luma_of :: proc(c: u32) -> f32 {
	return (f32((c >> 16) & 255) * 0.299 + f32((c >> 8) & 255) * 0.587 + f32(c & 255) * 0.114) / 255
}

@(private)
rgb_of :: proc(c: u32) -> [3]f32 { return {f32((c >> 16) & 255), f32((c >> 8) & 255), f32(c & 255)} }

@(private)
sample_bilinear :: proc(src: []u32, w, h: int, x, y: f32) -> [3]f32 {
	fx, fy := clamp(x - 0.5, 0, f32(w - 1)), clamp(y - 0.5, 0, f32(h - 1))
	x0, y0 := int(fx), int(fy)
	x1, y1 := min(x0 + 1, w - 1), min(y0 + 1, h - 1)
	tx, ty := fx - f32(x0), fy - f32(y0)
	a := rgb_of(src[y0 * w + x0]); b := rgb_of(src[y0 * w + x1])
	c := rgb_of(src[y1 * w + x0]); d := rgb_of(src[y1 * w + x1])
	top := a + (b - a) * tx
	bot := c + (d - c) * tx
	return top + (bot - top) * ty
}

@(private)
smooth_edges :: proc() {
	w, h := r3d.w, r3d.h
	if w < 3 || h < 3 { return }
	if len(aa_src) != len(r3d.color) { delete(aa_src); delete(aa_luma); aa_src, aa_luma = make([]u32, len(r3d.color)), make([]f32, len(r3d.color)) }
	copy(aa_src, r3d.color)
	src := aa_src
	dep := r3d.depth
	luma := aa_luma // once per pixel: each one is looked at five times
	#no_bounds_check for c, i in src { luma[i] = luma_of(c) }
	#no_bounds_check for y in 1 ..< h - 1 {
		for x in 1 ..< w - 1 {
			i := y * w + x
			lm := luma[i]
			lnw, lne := luma[i - w - 1], luma[i - w + 1]
			lsw, lse := luma[i + w - 1], luma[i + w + 1]
			lmin := min(lm, min(min(lnw, lne), min(lsw, lse)))
			lmax := max(lm, max(max(lnw, lne), max(lsw, lse)))
			// depth edge: 1/z of the cross neighbours differs a lot from the centre (0 = sky)
			zc := dep[i]
			zmax := max(max(dep[i - 1], dep[i + 1]), max(dep[i - w], dep[i + w]), zc)
			zmin := min(min(dep[i - 1], dep[i + 1]), min(dep[i - w], dep[i + w]), zc)
			depth_edge := zmax - zmin > zmax * 0.12
			if lmax - lmin < max(0.03, lmax * 0.1) && !depth_edge { continue }

			dx := -((lnw + lne) - (lsw + lse))
			dy := (lnw + lsw) - (lne + lse)
			if abs(dx) + abs(dy) < 1e-4 && depth_edge { // no colour gradient: follow the depth edge instead
				znw, zne := dep[i - w - 1], dep[i - w + 1]
				zsw, zse := dep[i + w - 1], dep[i + w + 1]
				dx = -((znw + zne) - (zsw + zse))
				dy = (znw + zsw) - (zne + zse)
			}
			reduce := max((lnw + lne + lsw + lse) * 0.25 * 0.125, 1.0 / 128)
			rcp := 1 / (min(abs(dx), abs(dy)) + reduce)
			dx, dy = clamp(dx * rcp, -6, 6), clamp(dy * rcp, -6, 6)
			if dx == 0 && dy == 0 { continue }
			px, py := f32(x) + 0.5, f32(y) + 0.5
			a := (sample_bilinear(src, w, h, px + dx * (1.0 / 3 - 0.5), py + dy * (1.0 / 3 - 0.5)) +
			      sample_bilinear(src, w, h, px + dx * (2.0 / 3 - 0.5), py + dy * (2.0 / 3 - 0.5))) * 0.5
			b := a * 0.5 + (sample_bilinear(src, w, h, px - dx * 0.5, py - dy * 0.5) + sample_bilinear(src, w, h, px + dx * 0.5, py + dy * 0.5)) * 0.25
			lb := (b.r * 0.299 + b.g * 0.587 + b.b * 0.114) / 255
			out := (lb < lmin || lb > lmax) && !depth_edge ? a : b
			r3d.color[i] = 0xFF000000 | u32(clamp(out.r, 0, 255) + 0.5) << 16 | u32(clamp(out.g, 0, 255) + 0.5) << 8 | u32(clamp(out.b, 0, 255) + 0.5)
		}
	}
}
