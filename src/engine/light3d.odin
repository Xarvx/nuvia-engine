package engine

import "base:intrinsics"
import "core:math"
import "core:simd"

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
light_bands :: #force_inline proc "contextless" (t: f32, bands: int) -> f32 {
	if bands <= 0 { return t }
	b := t * f32(bands)
	fl := whole(b)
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
		m.casts = true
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
mesh_lamps :: proc(scene: ^Render_Scene, m: ^Render_Mesh, out: ^[MAX_LAMPS]^Render_Lamp) -> int {
	count := 0
	score: [MAX_LAMPS]f32
	c, half := mesh_middle(m)
	for &lamp in scene.lamps {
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
		score[at], out[at] = sc, &lamp
	}
	return count
}

// Light of one lamp on eight points of a surface that look towards `n`: 1 next to it, 0 at `reach`, with the same soft wrap-around as
// the sun.
@(private)
lamp_light :: proc "contextless" (lamp: ^Render_Lamp, p, n: [3]F8, bands: int) -> F8 {
	d := [3]F8{F8(lamp.pos.x) - p.x, F8(lamp.pos.y) - p.y, F8(lamp.pos.z) - p.z}
	d2 := d.x * d.x + d.y * d.y + d.z * d.z
	a := simd.max(F8(1) - d2 * F8(1 / (lamp.reach * lamp.reach)), F8(0))
	if simd.reduce_max(a) <= 0 { return F8(0) }
	facing := (n.x * d.x + n.y * d.y + n.z * d.z) / simd.sqrt(simd.max(d2, F8(1e-8)))
	lit := simd.max(facing * F8(0.75) + F8(0.25), F8(0)) * a * a
	if bands > 0 { // light_bands
		b := lit * F8(f32(bands))
		fl := cast(F8)cast(I8)b
		fr := simd.clamp((b - fl - F8(0.35)) / F8(0.3), F8(0), F8(1))
		lit = (fl + fr * fr * (F8(3) - F8(2) * fr)) / F8(f32(bands))
	}
	if lamp.slot >= 0 && simd.reduce_max(lit) > 0.002 { lit *= F8(1) - lamp_shadow(lamp, p, n, facing) }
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
Lamp_Caster :: struct { pts: []Vec3, idx: []u32, c: Vec3, r: f32, mirrored: bool }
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
		append(&job.casters, Lamp_Caster{pts, m.mesh.idx[:], c, r, m.mirrored})
	}
	in_parallel(count * 6, rawptr(&job), draw_lamp_faces, 1)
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
				if c.mirrored { v[1], v[2] = v[2], v[1] }
				poly: [4]Vec3 // cut at LAMP_NEAR
				n := 0
				for k in 0 ..< 3 {
					a, b := v[k], v[(k + 1) % 3]
					if a.z >= LAMP_NEAR { poly[n] = a; n += 1 }
					if (a.z >= LAMP_NEAR) != (b.z >= LAMP_NEAR) { poly[n] = a + (b - a) * ((LAMP_NEAR - a.z) / (b.z - a.z)); n += 1 }
				}
				for &p in poly[:n] { iz := 1 / p.z; p = {(p.x * iz * (N - 2) + N) * 0.5, (p.y * iz * (N - 2) + N) * 0.5, iz} }
				for k in 1 ..< n - 1 { if tri, ok := shadow_tri(N, poly[0], poly[k], poly[k + 1]); ok { shadow_draw(out, N, &tri, 0, N) } }
			}
		}
	}
}

// Share of the light of a lamp that something takes from each point. The faces leave a border of one texel, for soft edges.
@(private = "file")
lamp_shadow :: proc "contextless" (lamp: ^Render_Lamp, p, n: [3]F8, facing: F8) -> F8 {
	N :: LAMP_MAP
	w := simd.clamp(facing / F8(LAMP_GRAZE), F8(0), F8(1))
	d := [3]F8{p.x - F8(lamp.pos.x), p.y - F8(lamp.pos.y), p.z - F8(lamp.pos.z)}
	d += n * (simd.max(simd.abs(d.x), simd.max(simd.abs(d.y), simd.abs(d.z))) * F8(2 * LAMP_PUSH / (N - 2)))
	x, y, z := simd.abs(d.x), simd.abs(d.y), simd.abs(d.z)
	by_x := simd.lanes_ge(x, y) & simd.lanes_ge(x, z)
	by_y := simd.lanes_ge(y, z) // when it is not by_x
	pick :: #force_inline proc "contextless" (by_x, by_y: U8, x, y, z: $T) -> T { return simd.select(by_x, x, simd.select(by_y, y, z)) }
	sign :: #force_inline proc "contextless" (d, v: F8) -> F8 { return simd.select(simd.lanes_gt(d, F8(0)), v, -v) }
	side :: #force_inline proc "contextless" (d: F8, face: i32) -> I8 { return simd.select(simd.lanes_gt(d, F8(0)), I8(face), I8(face + 1)) }
	m := simd.max(pick(by_x, by_y, x, y, z), F8(LAMP_NEAR))
	u, v := pick(by_x, by_y, sign(d.x, d.z), d.x, -sign(d.z, d.x)), pick(by_x, by_y, d.y, sign(d.y, d.z), d.y)
	face := pick(by_x, by_y, side(d.x, 0), side(d.y, 2), side(d.z, 4))
	k := F8(N - 2) / m
	s := shadow_at(lamp_maps, N, (I8(i32(lamp.slot * 6)) + face) * I8(N * N), (u * k + F8(N)) * F8(0.5), (v * k + F8(N)) * F8(0.5), k * F8(1.0 / (N - 3)))
	return s * w * w * (F8(3) - F8(2) * w) * F8(lamp.shadow)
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
@(private = "file") shadow_tris: [dynamic]Shadow_Tri // of the last image

@(private)
draw_shadow_map :: proc(scene: ^Render_Scene, s: ^Shadow_View) {
	Piece :: struct { mesh: ^Mesh, mirrored: bool, x, y, z, o: Vec3, from, to, first, count, y0, y1: int } // some triangles of a mesh, its axes in the map, and as in raster3d.odin
	Job :: struct { n: int, pieces: [dynamic]Piece }
	job := Job{n = int(s.size), pieces = make([dynamic]Piece, 0, len(scene.meshes) + 16, context.temp_allocator)}
	if len(shadow_map) != job.n * job.n { delete(shadow_map); shadow_map = make([]f32, job.n * job.n) }
	triangles := 0
	for &m in scene.meshes {
		if !m.casts || !room_for(m.mesh, triangles) { continue }
		turn :: proc(s: ^Shadow_View, v: Vec3) -> Vec3 { return {vdot(v, s.right) / s.tu, vdot(v, s.up) / s.tv, vdot(v, s.dir)} }
		p := Piece{mesh = m.mesh, mirrored = m.mirrored, x = turn(s, mat_col(m.world, 0) * m.size.x), y = turn(s, mat_col(m.world, 1) * m.size.y), z = turn(s, mat_col(m.world, 2) * m.size.z), o = shadow_coord(s, mat_col(m.world, 3)), y0 = job.n}
		count := len(m.mesh.idx) / 3
		for i := 0; i < count; i += 512 {
			p.from, p.to, p.first = i, min(i + 512, count), triangles + i
			append(&job.pieces, p)
		}
		triangles += count
	}
	non_zero_resize(&shadow_tris, triangles)
	find :: proc(data: rawptr, from, to: int) {
		job := cast(^Job)data
		for &p in job.pieces[from:to] {
			for i in p.from ..< p.to {
				v: [3]Vec3
				for &c, k in v { at := p.mesh.pos[p.mesh.idx[i * 3 + k]]; c = p.o + p.x * at.x + p.y * at.y + p.z * at.z }
				if p.mirrored { v[1], v[2] = v[2], v[1] }
				t := shadow_tri(job.n, v[0], v[1], v[2]) or_continue
				shadow_tris[p.first + p.count] = t
				p.count += 1
				p.y0, p.y1 = min(p.y0, int(t.y0)), max(p.y1, int(t.y1))
			}
		}
	}
	if triangles < 1000 { find(&job, 0, len(job.pieces)) } else { in_parallel(len(job.pieces), rawptr(&job), find, max(len(job.pieces) / 64, 1)) }
	in_parallel(job.n, rawptr(&job), proc(data: rawptr, y0, y1: int) {
		job := cast(^Job)data
		#no_bounds_check for i in y0 * job.n ..< y1 * job.n { shadow_map[i] = -1e30 }
		for &p in job.pieces {
			if p.count == 0 || p.y1 < y0 || p.y0 >= y1 { continue }
			for &t in shadow_tris[p.first:][:p.count] { if int(t.y0) < y1 && int(t.y1) >= y0 { shadow_draw(shadow_map, job.n, &t, y0, y1) } }
		}
	}, 64)
}

@(private = "file")
Shadow_Tri :: struct { a, b, c: Vec3, zx, zy: f32, x0, x1, y0, y1: i32 }

// False = it is not seen in a map of n x n: it looks away from the light, or falls between texels.
@(private = "file")
shadow_tri :: proc(n: int, a, b, c: Vec3) -> (t: Shadow_Tri, ok: bool) {
	area := (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
	if !(area >= 1e-6) { return }
	ab, bc, ca := b.xy - a.xy, c.xy - b.xy, a.xy - c.xy
	// needles (the poles of a sphere): rounding decides which way they look
	if area < 1e-4 * max(ab.x * ab.x + ab.y * ab.y, bc.x * bc.x + bc.y * bc.y, ca.x * ca.x + ca.y * ca.y) { return }
	t.a, t.b, t.c = a, b, c
	size := f32(n) // the centre of the first texel is at 0.5
	t.x0, t.x1 = i32(clamp(min(a.x, b.x, c.x) + 0.4999, 0, size)), i32(clamp(max(a.x, b.x, c.x) + 0.5, 0, size)) - 1
	t.y0, t.y1 = i32(clamp(min(a.y, b.y, c.y) + 0.4999, 0, size)), i32(clamp(max(a.y, b.y, c.y) + 0.5, 0, size)) - 1
	inv := 1 / area
	// height is linear over the triangle
	t.zx = ((b.z - a.z) * (c.y - a.y) - (c.z - a.z) * (b.y - a.y)) * inv
	t.zy = ((c.z - a.z) * (b.x - a.x) - (b.z - a.z) * (c.x - a.x)) * inv
	return t, t.x0 <= t.x1 && t.y0 <= t.y1
}

// Its rows from..<to. n is at least 8.
@(private = "file")
shadow_draw :: proc "contextless" (out: []f32, n: int, t: ^Shadow_Tri, from, to: int) {
	a, b, c, x0, x1 := t.a, t.b, t.c, int(t.x0), int(t.x1)
	dx := [3]f32{b.y - c.y, c.y - a.y, a.y - b.y}
	px := f32(x0) + 0.5
	#no_bounds_check for y in max(int(t.y0), from) ..= min(int(t.y1), to - 1) {
		py := f32(y) + 0.5
		e := [3]f32{(c.x - b.x) * (py - b.y) + dx[0] * (px - b.x), (a.x - c.x) * (py - c.y) + dx[1] * (px - c.x), (b.x - a.x) * (py - a.y) + dx[2] * (px - a.x)}
		first, last := row_span(e, dx, x1 - x0 + 1)
		z := a.z + t.zx * (px - a.x) + t.zy * (py - a.y)
		for at := x0 + first; at <= x0 + last; at += 8 { // eight texels together
			x := min(at, n - 8)
			k := F8(f32(x - x0)) + COUNT8
			was := intrinsics.unaligned_load(cast(^F8)&out[y * n + x])
			inside := simd.lanes_ge(simd.min(F8(e[0]) + F8(dx[0]) * k, simd.min(F8(e[1]) + F8(dx[1]) * k, F8(e[2]) + F8(dx[2]) * k)), F8(0))
			intrinsics.unaligned_store(cast(^F8)&out[y * n + x], simd.select(inside, simd.max(F8(z) + F8(t.zx) * k, was), was))
		}
	}
}

// 0 = lit, 1 = in shadow; soft edges (2x2 texels). A map has n x n heights and starts at `first`; u, v = texels in it, h = the height
// of the point, a little above where it is.
@(private)
shadow_at :: proc "contextless" (maps: []f32, n: int, first: I8, u, v, h: F8) -> F8 {
	fx, fy, last := u - F8(0.5), v - F8(0.5), F8(f32(n - 1))
	inside := simd.lanes_ge(fx, F8(0)) & simd.lanes_ge(fy, F8(0)) & simd.lanes_lt(fx, last) & simd.lanes_lt(fy, last)
	if simd.reduce_or(inside) == 0 { return F8(0) }
	fx, fy = simd.select(inside, fx, F8(0)), simd.select(inside, fy, F8(0))
	x, y := cast(I8)fx, cast(I8)fy
	tx, ty := fx - cast(F8)x, fy - cast(F8)y
	a, b, c, d: [8]f32
	places := simd.to_array(first + y * I8(i32(n)) + x)
	#no_bounds_check for at, i in places { at := int(at); a[i], b[i], c[i], d[i] = maps[at], maps[at + 1], maps[at + n], maps[at + n + 1] }
	covers :: #force_inline proc "contextless" (a: [8]f32, h: F8) -> F8 { return simd.select(simd.lanes_gt(simd.from_array(a), h), F8(1), F8(0)) }
	ca, cb, cc, cd := covers(a, h), covers(b, h), covers(c, h), covers(d, h)
	top := ca + (cb - ca) * tx
	return simd.select(inside, top + (cc + (cd - cc) * tx - top) * ty, F8(0))
}
