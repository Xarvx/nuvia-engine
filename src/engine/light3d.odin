package engine

import "core:math"

// Lamps and sun shadows, shared by the software and OpenGL renderers (both use these very formulas; see docs/3D.md).
//
// Sun shadows: a depth map of the scene seen from the sun. A shadow keeps the same place in the sun's view whatever it falls
// on, so the map only has to cover the casters that the camera could see, not the ground: small scenes get sharp shadows.
// Lamps (Lamp3D) light per pixel. Those with `shadow` look at the scene in the six directions of a cube: see "lamp shadows".

MAX_LAMPS :: 8         // per mesh: the ones that reach it with most strength
SHADOW_SIZE :: 512     // texels per side, software
SHADOW_SIZE_GL :: 1024
SHADOW_FADE :: 0.2     // the last 20% of shadow_range fades out

Render_Lamp :: struct {
	pos:   Vec3,
	color: Vec3, // times energy
	reach: f32,
	x0, x1, y0, y1: int, // software: pixels it can light
	shadow: f32, // how dark its shadows are
	slot:  int,  // which of the maps it has; -1 = none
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
	lit := light_bands(t * a * a, bands)
	if lamp.slot >= 0 && lit > 0.002 { lit *= 1 - lamp_shadow(lamp, p, n, vdot(n, l) / math.sqrt(max(d2, 1e-8))) }
	return lit
}

// ---------------- lamp shadows ----------------
//
// Each lamp with a map sees the scene through the six faces of a cube, along the axes of the world. A point belongs to the
// face of its longest coordinate `m`, and its place there is the other two divided by m. The map keeps the nearest thing
// that looks at the lamp, so a lamp inside a globe is not covered by it. Planes do cast here: they make walls and ceilings.

MAX_SHADOW_LAMPS :: 4    // at a time: the ones that matter most to the camera
LAMP_MAP :: 160          // texels per side of a face, software
LAMP_MAP_GL :: 256
LAMP_NEAR :: 0.03        // what is closer to the lamp casts nothing
LAMP_PUSH :: 2.0         // texels a surface is pushed before it is compared, so that it does not shade itself
LAMP_GRAZE :: 0.15       // surfaces that hardly look at the lamp get less shadow, as with the sun

Cube_Face :: struct { right, up, out: Vec3 } // right x up looks back at the lamp
CUBE_FACES := [6]Cube_Face{
	{{0, 0, 1}, {0, 1, 0}, {1, 0, 0}}, {{0, 0, -1}, {0, 1, 0}, {-1, 0, 0}},
	{{1, 0, 0}, {0, 0, 1}, {0, 1, 0}}, {{1, 0, 0}, {0, 0, -1}, {0, -1, 0}},
	{{-1, 0, 0}, {0, 1, 0}, {0, 0, 1}}, {{1, 0, 0}, {0, 1, 0}, {0, 0, -1}},
}

// Gives a map to the lamps that matter most, and returns how many got one. When there are more than fit, the shadows of the
// last ones fade out before they lose theirs.
choose_shadow_lamps :: proc(scene: ^Render_Scene, aspect: f32) -> int {
	cam := scene.camera.world
	o, right, up, back := mat_col(cam, 3), vnorm(mat_col(cam, 0)), vnorm(mat_col(cam, 1)), vnorm(mat_col(cam, 2))
	th := math.tan(clamp(scene.camera.fov, 5, 170) * DEG * 0.5)
	best: [MAX_SHADOW_LAMPS + 1]int
	score: [MAX_SHADOW_LAMPS + 1]f32
	count := 0
	for &lamp, i in scene.lamps {
		if lamp.shadow <= 0 { continue }
		// is any of what it lights in view?
		d := lamp.pos - o
		x, y, z := abs(vdot(d, right)), abs(vdot(d, up)), -vdot(d, back)
		tx := th * aspect
		if z < -lamp.reach || x - z * tx > lamp.reach * math.sqrt(1 + tx * tx) || y - z * th > lamp.reach * math.sqrt(1 + th * th) { continue }
		sc := max(lamp.color.r, lamp.color.g, lamp.color.b) * lamp.reach / (vlen(d) + lamp.reach)
		at := count
		for at > 0 && score[at - 1] < sc { at -= 1 }
		if at > MAX_SHADOW_LAMPS { continue }
		count = min(count + 1, MAX_SHADOW_LAMPS + 1)
		for k := count - 1; k > at; k -= 1 { score[k], best[k] = score[k - 1], best[k - 1] }
		score[at], best[at] = sc, i
	}
	next := score[MAX_SHADOW_LAMPS]
	used := min(count, MAX_SHADOW_LAMPS)
	for k in 0 ..< used {
		lamp := &scene.lamps[best[k]]
		lamp.slot = k
		lamp.shadow = min(lamp.shadow, 1)
		if next > 0 { lamp.shadow *= clamp((score[k] - next) / (score[k] * 0.2), 0, 1) }
	}
	return used
}

// Centre and radius of a ball around a mesh.
mesh_ball :: proc(m: ^Render_Mesh) -> (Vec3, f32) {
	c, half := mesh_middle(m)
	x, y, z := mat_col(m.world, 0) * half.x, mat_col(m.world, 1) * half.y, mat_col(m.world, 2) * half.z
	return c, vlen(x) + vlen(y) + vlen(z)
}

// Whether something in that ball can be in the map of a face. `c` is measured from the lamp.
ball_in_face :: proc(f: ^Cube_Face, c: Vec3, r, reach: f32) -> bool {
	if vlen(c) - r > reach { return false }
	m := vdot(c, f.out)
	return m + r > LAMP_NEAR && abs(vdot(c, f.right)) - m <= r * 1.4143 && abs(vdot(c, f.up)) - m <= r * 1.4143
}

@(private) lamp_maps: []f32 // six faces per lamp, one after another: 1 / distance along the axis of the face; 0 = nothing

@(private = "file")
Lamp_Caster :: struct { pts: []Vec3, idx: []u32, c: Vec3, r: f32 }
@(private = "file")
Lamp_Job :: struct { casters: [dynamic]Lamp_Caster, lamps: [MAX_SHADOW_LAMPS]Render_Lamp }

@(private)
draw_lamp_maps :: proc(scene: ^Render_Scene, count: int) {
	if count == 0 { return }
	if lamp_maps == nil { lamp_maps = make([]f32, MAX_SHADOW_LAMPS * 6 * LAMP_MAP * LAMP_MAP) }
	job := Lamp_Job{casters = make([dynamic]Lamp_Caster, context.temp_allocator)}
	for lamp in scene.lamps { if lamp.slot >= 0 { job.lamps[lamp.slot] = lamp } }
	for &m in scene.meshes {
		c, r := mesh_ball(&m)
		near := false
		for &lamp in job.lamps[:count] { if vlen(c - lamp.pos) - r < lamp.reach { near = true; break } }
		if !near { continue }
		x, y, z, o := mat_col(m.world, 0) * m.size.x, mat_col(m.world, 1) * m.size.y, mat_col(m.world, 2) * m.size.z, mat_col(m.world, 3)
		pts := make([]Vec3, len(m.mesh.pos), context.temp_allocator)
		for p, i in m.mesh.pos { pts[i] = o + x * p.x + y * p.y + z * p.z }
		append(&job.casters, Lamp_Caster{pts, m.mesh.idx[:], c, r})
	}
	parallel_rows(count * 6, rawptr(&job), draw_lamp_faces, 1)
}

@(private = "file")
draw_lamp_faces :: proc(data: rawptr, f0, f1: int) {
	job := cast(^Lamp_Job)data
	N :: LAMP_MAP
	for i in f0 ..< f1 {
		lamp, f := &job.lamps[i / 6], &CUBE_FACES[i % 6]
		out := lamp_maps[i * N * N:(i + 1) * N * N]
		#no_bounds_check for &v in out { v = 0 }
		for &c in job.casters {
			if !ball_in_face(f, c.c - lamp.pos, c.r, lamp.reach) { continue }
			#no_bounds_check for t := 0; t + 2 < len(c.idx); t += 3 {
				v: [3]Vec3 // right, up, distance
				for k in 0 ..< 3 { d := c.pts[c.idx[t + k]] - lamp.pos; v[k] = {vdot(d, f.right), vdot(d, f.up), vdot(d, f.out)} }
				if v[0].z < LAMP_NEAR && v[1].z < LAMP_NEAR && v[2].z < LAMP_NEAR { continue }
				if v[0].x > v[0].z && v[1].x > v[1].z && v[2].x > v[2].z { continue }
				if -v[0].x > v[0].z && -v[1].x > v[1].z && -v[2].x > v[2].z { continue }
				if v[0].y > v[0].z && v[1].y > v[1].z && v[2].y > v[2].z { continue }
				if -v[0].y > v[0].z && -v[1].y > v[1].z && -v[2].y > v[2].z { continue }
				poly: [4]Vec3 // cut at LAMP_NEAR
				n := 0
				for k in 0 ..< 3 {
					a, b := v[k], v[(k + 1) % 3]
					if a.z >= LAMP_NEAR { poly[n] = a; n += 1 }
					if (a.z >= LAMP_NEAR) != (b.z >= LAMP_NEAR) { poly[n] = a + (b - a) * ((LAMP_NEAR - a.z) / (b.z - a.z)); n += 1 }
				}
				for &p in poly[:n] { iz := 1 / p.z; p = {(p.x * iz * (N - 2) + N) * 0.5, (p.y * iz * (N - 2) + N) * 0.5, iz} }
				for k in 1 ..< n - 1 { shadow_tri(out, N, poly[0], poly[k], poly[k + 1]) }
			}
		}
	}
}

// Share of the light of a lamp that something takes from a point. The faces leave a border of one texel, for soft edges.
@(private)
lamp_shadow :: proc(lamp: ^Render_Lamp, p, n: Vec3, facing: f32) -> f32 {
	w := clamp(facing / LAMP_GRAZE, 0, 1)
	if w <= 0 { return 0 }
	N :: LAMP_MAP
	d := p - lamp.pos
	d += n * (max(abs(d.x), abs(d.y), abs(d.z)) * (2 * LAMP_PUSH / (N - 2)))
	a := Vec3{abs(d.x), abs(d.y), abs(d.z)}
	m, u, v: f32
	face: int
	if a.x >= a.y && a.x >= a.z { m, u, v, face = a.x, d.x > 0 ? d.z : -d.z, d.y, d.x > 0 ? 0 : 1 } else if a.y >= a.z { m, u, v, face = a.y, d.x, d.y > 0 ? d.z : -d.z, d.y > 0 ? 2 : 3 } else { m, u, v, face = a.z, d.z > 0 ? -d.x : d.x, d.y, d.z > 0 ? 4 : 5 }
	if m < LAMP_NEAR { return 0 }
	first := (lamp.slot * 6 + face) * N * N
	k := f32(N - 2) / m
	s := shadow_at(lamp_maps[first:first + N * N], N, {(u * k + N) * 0.5, (v * k + N) * 0.5, 1 / (m * (1 - 1.0 / (N - 2)))})
	return s * w * w * (3 - 2 * w) * lamp.shadow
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
		for i := 0; i + 2 < len(mesh.idx); i += 3 { shadow_tri(shadow_map, n, pts[mesh.idx[i]], pts[mesh.idx[i + 1]], pts[mesh.idx[i + 2]]) }
	}
}

@(private = "file")
shadow_tri :: proc(out: []f32, n: int, a, b, c: Vec3) {
	area := (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
	if area < 1e-6 { return } // looks away from the light
	ab, bc, ca := b.xy - a.xy, c.xy - b.xy, a.xy - c.xy
	// needles (the poles of a sphere): rounding decides which way they look
	if area < 1e-4 * max(ab.x * ab.x + ab.y * ab.y, bc.x * bc.x + bc.y * bc.y, ca.x * ca.x + ca.y * ca.y) { return }
	x0, x1 := max(int(math.ceil(min(a.x, b.x, c.x) - 0.5)), 0), min(int(math.floor(max(a.x, b.x, c.x) - 0.5)), n - 1)
	y0, y1 := max(int(math.ceil(min(a.y, b.y, c.y) - 0.5)), 0), min(int(math.floor(max(a.y, b.y, c.y) - 0.5)), n - 1)
	inv := 1 / area
	// height is linear over the triangle
	dzx := ((b.z - a.z) * (c.y - a.y) - (c.z - a.z) * (b.y - a.y)) * inv
	dzy := ((c.z - a.z) * (b.x - a.x) - (b.z - a.z) * (c.x - a.x)) * inv
	#no_bounds_check for y in y0 ..= y1 {
		py := f32(y) + 0.5
		row := out[y * n:(y + 1) * n]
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
