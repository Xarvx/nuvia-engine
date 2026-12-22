package engine

import "core:math"

// Lamps and sun shadows, shared by the software and OpenGL renderers (both use these very formulas; see docs/3D.md).
//
// Sun shadows: a depth map of the scene seen from the sun. A shadow keeps the same place in the sun's view whatever it falls
// on, so the map only has to cover the casters that the camera could see, not the ground: small scenes get sharp shadows.
// Lamps (Lamp3D) light per pixel and cast no shadows.

MAX_LAMPS :: 8         // per mesh: the ones that reach it with most strength
SHADOW_SIZE :: 512     // texels per side, software
SHADOW_SIZE_GL :: 1024
SHADOW_FADE :: 0.2     // the last 20% of shadow_range fades out

Render_Lamp :: struct {
	pos:   Vec3,
	color: Vec3, // times energy
	reach: f32,
	x0, x1, y0, y1: int, // software: pixels it can light
}

// How to go from a world point to the shadow map: u, v = texels, d = height towards the sun.
Shadow_View :: struct {
	on:         bool,
	size:       f32,  // texels per side
	right, up, dir: Vec3,
	u0, v0:     f32,  // world position (along right / up) of the map's corner
	tu, tv:     f32,  // world size of a texel
	d0, d1:     f32,  // lowest and highest caster
	strength, reach: f32,
}

shadow_coord :: proc(s: ^Shadow_View, p: Vec3) -> Vec3 {
	return {(vdot(p, s.right) - s.u0) / s.tu, (vdot(p, s.up) - s.v0) / s.tv, vdot(p, s.dir)}
}

// How far a surface is pushed before it is compared, so that it does not shade itself.
shadow_offset :: proc(s: ^Shadow_View) -> f32 { return max(s.tu, s.tv) * 1.5 }
shadow_bias :: proc(s: ^Shadow_View) -> f32 { return max(s.tu, s.tv) * 0.5 }

// Share of the sun's light that a shadow may take from a surface. Those that look away from the sun take none: the soft
// wrap-around light already darkens them, and it hides the places where a shadow map is least precise.
shadow_weight :: proc(n_dot_sun: f32) -> f32 {
	t := clamp(n_dot_sun / 0.35, 0, 1)
	return t * t * (3 - 2 * t)
}

// Toon steps with soft edges.
light_bands :: proc(t: f32, bands: int) -> f32 {
	if bands <= 0 { return t }
	b := t * f32(bands)
	fl := math.floor(b)
	fr := clamp((b - fl - 0.35) / 0.3, 0, 1)
	return (fl + fr * fr * (3 - 2 * fr)) / f32(bands)
}

// Planes are left out: they are floors, and would make the map as big as the ground.
mesh_casts_shadow :: proc(m: ^Render_Mesh) -> bool { return !m.flat }

@(private = "file")
Bounds :: struct { lo, hi: Vec3 }

@(private = "file")
bounds_add :: proc(b: ^Bounds, p: Vec3) { for i in 0 ..< 3 { b.lo[i], b.hi[i] = min(b.lo[i], p[i]), max(b.hi[i], p[i]) } }

// Chooses the part of the world the shadow map covers. `aspect` = width / height of the image.
fit_shadow :: proc(scene: ^Render_Scene, aspect: f32, size: int) -> (s: Shadow_View) {
	l := &scene.light
	if l.shadow <= 0 || l.shadow_range <= 0 || l.sun_col == {} { return }
	s.dir = l.sun_dir
	s.right = vnorm(vcross(abs(s.dir.y) > 0.99 ? Vec3{0, 0, 1} : Vec3{0, 1, 0}, s.dir))
	s.up = vcross(s.dir, s.right)
	s.size, s.strength, s.reach = f32(size), min(l.shadow, 1), l.shadow_range
	to_sun :: proc(s: ^Shadow_View, p: Vec3) -> Vec3 { return {vdot(p, s.right), vdot(p, s.up), vdot(p, s.dir)} }
	none := Bounds{{1e30, 1e30, 1e30}, {-1e30, -1e30, -1e30}}

	// what the camera sees, up to shadow_range
	seen := none
	cam := scene.camera.world
	o := mat_col(cam, 3)
	bounds_add(&seen, to_sun(&s, o))
	th := math.tan(clamp(scene.camera.fov, 5, 170) * DEG * 0.5)
	for sx in ([2]f32{-1, 1}) {
		for sy in ([2]f32{-1, 1}) {
			p := o + (vnorm(mat_col(cam, 0)) * (sx * th * aspect) + vnorm(mat_col(cam, 1)) * (sy * th) - vnorm(mat_col(cam, 2))) * s.reach
			bounds_add(&seen, to_sun(&s, p))
		}
	}
	// the casters in it
	all := none
	for &m in scene.meshes {
		if !mesh_casts_shadow(&m) { continue }
		c, half := mesh_middle(&m)
		x, y, z := mat_col(m.world, 0) * half.x, mat_col(m.world, 1) * half.y, mat_col(m.world, 2) * half.z
		b := none
		for i in 0 ..< 8 { bounds_add(&b, to_sun(&s, c + x * (i & 1 != 0 ? 1 : -1) + y * (i & 2 != 0 ? 1 : -1) + z * (i & 4 != 0 ? 1 : -1))) }
		if b.hi.x < seen.lo.x || b.lo.x > seen.hi.x || b.hi.y < seen.lo.y || b.lo.y > seen.hi.y || b.hi.z < seen.lo.z { continue }
		bounds_add(&all, b.lo); bounds_add(&all, b.hi)
	}
	if all.lo.x > all.hi.x { return }
	for i in 0 ..< 2 { all.lo[i], all.hi[i] = max(all.lo[i], seen.lo[i]), min(all.hi[i], seen.hi[i]) }
	// Texel sizes go in steps and the corner sits on whole texels: otherwise shadow edges crawl when something moves.
	texel :: proc(extent, size: f32) -> f32 { return math.pow(f32(2), math.ceil(math.log2(max(extent, 0.01) / (size - 4)) * 4) / 4) }
	s.tu, s.tv = texel(all.hi.x - all.lo.x, s.size), texel(all.hi.y - all.lo.y, s.size)
	s.u0, s.v0 = (math.floor(all.lo.x / s.tu) - 1) * s.tu, (math.floor(all.lo.y / s.tv) - 1) * s.tv
	s.d0, s.d1 = all.lo.z, all.hi.z
	s.on = true
	return
}

// Centre of a mesh's box in the world, and half its size along the node's own axes.
mesh_middle :: proc(m: ^Render_Mesh) -> (centre, half: Vec3) {
	mid := (m.mesh.lo + m.mesh.hi) * 0.5 * m.size
	return mat_col(m.world, 3) + mat_col(m.world, 0) * mid.x + mat_col(m.world, 1) * mid.y + mat_col(m.world, 2) * mid.z, (m.mesh.hi - m.mesh.lo) * 0.5 * m.size
}

// The lamps that reach a mesh, strongest first (at most MAX_LAMPS).
mesh_lamps :: proc(scene: ^Render_Scene, m: ^Render_Mesh, out: ^[MAX_LAMPS]Render_Lamp) -> int {
	count := 0
	score: [MAX_LAMPS]f32
	c, half := mesh_middle(m)
	for lamp in scene.lamps {
		// distance to the mesh's box
		d := lamp.pos - c
		away: Vec3
		for i in 0 ..< 3 {
			axis := mat_col(m.world, i)
			len := max(vlen(axis), 1e-6)
			away[i] = max(abs(vdot(d, axis / len)) - len * half[i], 0)
		}
		near := vlen(away)
		if near >= lamp.reach { continue }
		sc := (1 - near / lamp.reach) * max(lamp.color.r, lamp.color.g, lamp.color.b)
		at := count
		for at > 0 && score[at - 1] < sc { at -= 1 }
		if at >= MAX_LAMPS { continue }
		count = min(count + 1, MAX_LAMPS)
		for i := count - 1; i > at; i -= 1 { score[i], out[i] = score[i - 1], out[i - 1] }
		score[at], out[at] = sc, lamp
	}
	return count
}

// Light of one lamp on a surface point: 1 next to it, 0 at `reach`, with the same soft wrap-around as the sun.
lamp_light :: proc(lamp: ^Render_Lamp, p, n: Vec3, bands: int) -> f32 {
	l := lamp.pos - p
	d2 := vdot(l, l)
	r2 := lamp.reach * lamp.reach
	if d2 >= r2 { return 0 }
	a := 1 - d2 / r2
	t := vdot(n, l) / math.sqrt(max(d2, 1e-8)) * 0.75 + 0.25
	if t <= 0 { return 0 }
	return light_bands(t * a * a, bands)
}

// The pixels a lamp can light: those of a box around its sphere.
@(private)
lamp_rect :: proc(lamp: ^Render_Lamp, view: ^View) {
	d := lamp.pos - view.pos
	c := Vec3{vdot(d, view.right), vdot(d, view.up), -vdot(d, view.back)}
	r := lamp.reach
	lamp.x0, lamp.x1, lamp.y0, lamp.y1 = 0, int(view.w), 0, int(view.h)
	if c.z - r <= view.near {
		if c.z + r <= view.near { lamp.x1 = -1 } // behind the camera
		return
	}
	lo, hi := Vec2{1e30, 1e30}, Vec2{-1e30, -1e30}
	for z in ([2]f32{c.z - r, c.z + r}) {
		for s in ([2]f32{-r, r}) {
			p := Vec2{(c.x + s) / z, (c.y + s) / z}
			lo, hi = {min(lo.x, p.x), min(lo.y, p.y)}, {max(hi.x, p.x), max(hi.y, p.y)}
		}
	}
	px :: proc(v, size: f32) -> int { return int(clamp((v * 0.5 + 0.5) * size, -1, size)) }
	lamp.x0, lamp.x1 = px(lo.x * view.f / view.aspect, view.w), px(hi.x * view.f / view.aspect, view.w)
	lamp.y0, lamp.y1 = px(-hi.y * view.f, view.h), px(-lo.y * view.f, view.h)
}

// ---------------- software shadow map ----------------

@(private) shadow_map: []f32 // height of the nearest caster to the sun; -1e30 = none

@(private)
draw_shadow_map :: proc(scene: ^Render_Scene, s: ^Shadow_View) {
	n := int(s.size)
	if len(shadow_map) != n * n { delete(shadow_map); shadow_map = make([]f32, n * n) }
	#no_bounds_check for i in 0 ..< n * n { shadow_map[i] = -1e30 }
	for &m in scene.meshes {
		if !mesh_casts_shadow(&m) { continue }
		mesh := m.mesh
		x, y, z, o := mat_col(m.world, 0) * m.size.x, mat_col(m.world, 1) * m.size.y, mat_col(m.world, 2) * m.size.z, mat_col(m.world, 3)
		pts := make([]Vec3, len(mesh.pos), context.temp_allocator)
		for p, i in mesh.pos { pts[i] = shadow_coord(s, o + x * p.x + y * p.y + z * p.z) }
		for i := 0; i + 2 < len(mesh.idx); i += 3 { shadow_tri(n, pts[mesh.idx[i]], pts[mesh.idx[i + 1]], pts[mesh.idx[i + 2]]) }
	}
}

@(private = "file")
shadow_tri :: proc(n: int, a, b, c: Vec3) {
	area := (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
	if area < 1e-6 { return } // looks away from the sun
	x0, x1 := max(int(math.ceil(min(a.x, b.x, c.x) - 0.5)), 0), min(int(math.floor(max(a.x, b.x, c.x) - 0.5)), n - 1)
	y0, y1 := max(int(math.ceil(min(a.y, b.y, c.y) - 0.5)), 0), min(int(math.floor(max(a.y, b.y, c.y) - 0.5)), n - 1)
	inv := 1 / area
	// height is linear over the triangle
	dzx := ((b.z - a.z) * (c.y - a.y) - (c.z - a.z) * (b.y - a.y)) * inv
	dzy := ((c.z - a.z) * (b.x - a.x) - (b.z - a.z) * (c.x - a.x)) * inv
	#no_bounds_check for y in y0 ..= y1 {
		py := f32(y) + 0.5
		row := shadow_map[y * n:(y + 1) * n]
		for x in x0 ..= x1 {
			px := f32(x) + 0.5
			if (c.x - b.x) * (py - b.y) - (c.y - b.y) * (px - b.x) < 0 { continue }
			if (a.x - c.x) * (py - c.y) - (a.y - c.y) * (px - c.x) < 0 { continue }
			if (b.x - a.x) * (py - a.y) - (b.y - a.y) * (px - a.x) < 0 { continue }
			z := a.z + dzx * (px - a.x) + dzy * (py - a.y)
			if z > row[x] { row[x] = z }
		}
	}
}

// 0 = lit, 1 = in shadow; soft edges (2x2 texels). `c` comes from shadow_coord, with the bias already added to c.z.
@(private)
shadow_at :: #force_inline proc "contextless" (sm: []f32, n: int, c: Vec3) -> f32 {
	fx, fy := c.x - 0.5, c.y - 0.5
	if !(fx >= 0 && fy >= 0 && fx < f32(n - 1) && fy < f32(n - 1)) { return 0 }
	x, y := int(fx), int(fy)
	tx, ty := fx - f32(x), fy - f32(y)
	i := y * n + x
	#no_bounds_check {
		a: f32 = sm[i] > c.z ? 1 : 0
		b: f32 = sm[i + 1] > c.z ? 1 : 0
		d: f32 = sm[i + n] > c.z ? 1 : 0
		e: f32 = sm[i + n + 1] > c.z ? 1 : 0
		top := a + (b - a) * tx
		return top + (d + (e - d) * tx - top) * ty
	}
}
