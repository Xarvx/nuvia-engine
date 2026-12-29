package engine

import "core:hash"
import "core:math"
import "core:mem"
import SDL "vendor:sdl2"
import ks "../kscript"

// Particles2D and Particles3D: many small pictures that come out of a node and last for a moment. Fire, smoke, rain, sparks.
//
// What they are like is in Node.spray, the same in 2D and in 3D, and the ones that are out in Node.cloud. They move once per frame, and
// where each one goes is worked out exactly for any length of time: a slow computer and a fast one see the same. They touch nothing.

PARTICLES_MOST :: 10_000 // of a node. The ones that do not fit do not come out
COLORS_MOST    :: 8

Speck_Shape :: enum { Soft, Circle, Box }
SPECK_NAMES := [Speck_Shape]string{.Soft = "soft", .Circle = "circle", .Box = "box"}

// The colours that something goes through.
Colors :: struct { of: [COLORS_MOST]Color, count: int }

// How they come out, and what becomes of them. Two numbers are a least and a most: each particle gets something in between.
Spray :: struct {
	rate:        f32,    // each second
	life:        Vec2,   // seconds
	direction:   Vec3,   // in the axes of the node. {} = to all sides
	spread:      f32,    // degrees that the fan, or the cone, is open
	speed:       Vec2,
	drag:        f32,    // how much the air stops them. (What makes them fall is Node.gravity)
	area:        Vec3,   // the box around the node where they are born
	size:        Vec2,
	grow:        f32,    // how many times its size one has at the end
	angle, spin: Vec2,   // degrees, and degrees per second
	trail:       f32,    // each one is as long as what it moves in these seconds
	shape:       Speck_Shape, // when there is no picture
	colors:      Colors, // through its life
	follow:      bool,   // the ones that are out go on moving with the node
	head_start:  f32,    // seconds that it has already been going when it starts
}

Tint  :: [4]u8 // red, green, blue, alpha
WHITE :: Tint{255, 255, 255, 255}

Particle :: struct {
	pos, vel:  Vec3, // in the world, or in the node when they follow it. In 2D without z, and in the axes of the engine
	age, life: f32,
	size, angle, spin: f32,
	tint:      Tint,
}

Cloud :: struct {
	all:    [dynamic]Particle, // the oldest first
	due:    f32,    // how much of the next one there is already
	was:    Vec3,   // where the node was in the last frame
	begun:  bool,
	still:  u64,    // editor: what they were like when they were left still, all in a number. 0 = they move
	busy:   bool,   // there is something to be over yet
	dice:   u64,    // its own: what comes out of a chimney does not change what a script gets from randf()
	lo, hi: Vec3,   // the box where they are...
	reach:  f32,    // ... and how far from their place they are seen
}

@(private = "file")
cloud_of :: proc(n: ^Node) -> ^Cloud {
	@(static) made: u64
	if n.cloud == nil {
		made += 1
		n.cloud = new(Cloud)
		n.cloud.all.allocator = context.allocator
		n.cloud.due, n.cloud.dice = 1, made * 0x9E3779B97F4A7C15 // the first one does not make you wait
	}
	return n.cloud
}

cloud_free :: proc(n: ^Node) {
	if n.cloud == nil { return }
	delete(n.cloud.all)
	free(n.cloud)
	n.cloud = nil
}

// ---------------- where and how they come out ----------------

// The axes and the place of a node, the same in 2D and in 3D.
@(private = "file")
Frame :: struct { x, y, z, o: Vec3, size: f32 } // size: how much bigger it makes things

@(private = "file")
frame_of :: proc(n: ^Node) -> (f: Frame) {
	if n.kind == .Particles2D {
		t := node_global_transform(n)
		return {{t.x.x, t.x.y, 0}, {t.y.x, t.y.y, 0}, {}, {t.o.x, t.o.y, 0}, abs(scale_of(t))}
	}
	m := node_global_matrix3(n)
	return {mat_col(m, 0), mat_col(m, 1), mat_col(m, 2), mat_col(m, 3), math.pow(abs(mat_volume(m)), 1.0 / 3)}
}

// 0 <= x < 1
@(private = "file")
dice :: proc(c: ^Cloud) -> f32 {
	s := c.dice
	c.dice = s * 6364136223846793005 + 1442695040888963407
	x, turn := u32(((s >> 18) ~ s) >> 27), u32(s >> 59)
	return f32((x >> turn | x << (-turn & 31)) >> 8) / (1 << 24)
}

@(private = "file")
between :: proc(c: ^Cloud, least_most: Vec2) -> f32 {
	return least_most.x == least_most.y ? least_most.x : least_most.x + (least_most.y - least_most.x) * dice(c)
}

// One of the directions of the fan, or of the cone.
@(private = "file")
some_way :: proc(c: ^Cloud, s: ^Spray, flat: bool) -> Vec3 {
	open := s.direction == {} ? 360 : s.spread
	if flat {
		a := math.atan2(s.direction.y, s.direction.x) + (dice(c) - 0.5) * open * DEG
		return {math.cos(a), math.sin(a), 0}
	}
	ahead := s.direction == {} ? Vec3{0, 1, 0} : vnorm(s.direction)
	if open <= 0 { return ahead }
	along := 1 - dice(c) * (1 - math.cos(open * 0.5 * DEG)) // as many in each piece of the sphere as in any other as big
	aside, a := math.sqrt(max(1 - along * along, 0)), dice(c) * math.TAU
	x := vnorm(vcross(abs(ahead.y) < 0.9 ? Vec3{0, 1, 0} : Vec3{1, 0, 0}, ahead))
	return ahead * along + (x * math.cos(a) + vcross(ahead, x) * math.sin(a)) * aside
}

// What some time does to all of them: how much of their speed is left, how far it takes them, and what the gravity adds to both.
@(private = "file")
Drift :: struct { keep, run: f32, push, fall: Vec3 }

@(private = "file")
drift_of :: proc(drag, dt: f32, pull: Vec3) -> Drift {
	k := drag * dt
	if k < 1e-3 { return {1 - k, dt * (1 - k * 0.5), pull * dt, pull * (dt * dt * 0.5)} }
	keep := math.exp(-k)
	run := (1 - keep) / drag
	return {keep, run, pull * run, pull * ((dt - run) / drag)}
}

@(private = "file")
drift :: #force_inline proc(p: ^Particle, d: ^Drift, dt: f32) {
	p.pos += p.vel * d.run + d.fall
	p.vel = p.vel * d.keep + d.push
	p.angle += p.spin * dt
}

// The gravity, as the ones that are out feel it.
@(private = "file")
pull_of :: proc(n: ^Node, f: ^Frame) -> Vec3 {
	if n.gravity == 0 { return {} }
	down := n.kind == .Particles2D ? Vec3{0, 1, 0} : Vec3{0, -1, 0}
	if !n.spray.follow { return down * (n.gravity * f.size) }
	if n.kind == .Particles2D { // it is always down, whatever way the node is turned
		d := transform_xform_basis(transform_inverse({f.x.xy, f.y.xy, {}}), down.xy)
		return vnorm({d.x, d.y, 0}) * n.gravity
	}
	return vnorm({vdot(f.x, down), vdot(f.y, down), vdot(f.z, down)}) * n.gravity
}

// One more, that came out of `o` some time ago.
@(private = "file")
born :: proc(n: ^Node, c: ^Cloud, f: ^Frame, o: Vec3, ago: f32, pull: Vec3, tint: Tint) {
	s, flat := &n.spray, n.kind == .Particles2D
	p := Particle{age = ago, life = between(c, s.life), size = between(c, s.size), angle = between(c, s.angle), spin = between(c, s.spin), tint = tint}
	if flat { p.angle, p.spin = angle_flip(p.angle), angle_flip(p.spin) }
	at, way := Vec3{}, some_way(c, s, flat) * between(c, s.speed)
	if s.area != {} { at = {dice(c) - 0.5, dice(c) - 0.5, flat ? 0 : dice(c) - 0.5} * s.area }
	if s.follow { p.pos, p.vel = o + at, way } else {
		p.pos, p.vel = o + f.x * at.x + f.y * at.y + f.z * at.z, f.x * way.x + f.y * way.y + f.z * way.z
		p.size *= f.size
		if flat { p.angle += math.atan2(f.x.y, f.x.x) / DEG }
	}
	if ago > 0 {
		if ago >= p.life { return }
		d := drift_of(s.drag, ago, pull)
		drift(&p, &d, ago)
	}
	if is_near(&p) { append(&c.all, p) }
}

// Many at once. at = a place of the world, in the axes of the engine; nil = where the node is.
particles_burst :: proc(n: ^Node, count: int, at: Maybe(Vec3) = nil, tint := WHITE) {
	c, f := cloud_of(n), frame_of(n)
	o := at.? or_else f.o
	if n.spray.follow { // from the world to the node
		d := o - f.o
		if n.kind == .Particles2D { p := transform_xform_basis(transform_inverse({f.x.xy, f.y.xy, {}}), d.xy); o = {p.x, p.y, 0} } else { o = mat_point(linalg_inverse(node_global_matrix3(n)), o) }
	}
	some := min(count, PARTICLES_MOST - len(c.all))
	for _ in 0 ..< some { born(n, c, &f, o, 0, {}, tint) }
	c.busy = true
}

// None is out any more, and the next ones come out from where the node is now, not on the way from where it was.
particles_clear :: proc(n: ^Node) {
	if n.cloud == nil { return }
	clear(&n.cloud.all)
	if n.in_tree { n.cloud.was = frame_of(n).o }
}

// ---------------- their life ----------------

update_particles :: proc(dt: f64) {
	r := round_of(.Particles)
	for n in round_next(&r) { if goes_on(n) && particles_step(n, f32(dt)) { ks.emit_signal(&g.interp, n.sig_finished) } }
}

// Some time goes by. over = nothing more comes out, and the last one has just gone.
particles_step :: proc(n: ^Node, dt: f32) -> (over: bool) {
	c, f := cloud_of(n), frame_of(n)
	if !c.begun {
		c.begun, c.was = true, f.o
		if n.playing && n.spray.head_start > 0 { particles_go(n, c, &f, min(n.spray.head_start, max(n.spray.life.x, n.spray.life.y))) }
	}
	particles_go(n, c, &f, dt)
	if n.playing || len(c.all) > 0 { c.busy = true; return false }
	over, c.busy = c.busy, false
	return
}

particles_out :: proc(n: ^Node) -> int { return n.cloud != nil ? len(n.cloud.all) : 0 }

// In the editor. When they do not move they stay as they are, or as they would be after a while if something about them changes.
particles_look :: proc(n: ^Node, moves: bool, dt: f32) {
	WHILE :: 3 // seconds, or what it has gone on for when it starts
	c, f := cloud_of(n), frame_of(n)
	if moves { c.still = 0; particles_step(n, dt); return }
	about := struct { s: Spray, f: Frame, gravity: f32, playing: b32 }{n.spray, f, n.gravity, b32(n.playing)}
	now := hash.fnv64a(mem.ptr_to_bytes(&about)) | 1
	if c.still == now { return }
	if c.still != 0 || !c.begun {
		clear(&c.all)
		c.begun, c.was, c.due = true, f.o, 1
		if n.playing { particles_go(n, c, &f, min(max(n.spray.life.x, n.spray.life.y), max(n.spray.head_start, WHILE))) }
	}
	c.still = now
}

@(private = "file") FAR :: 1e7 // from here on the numbers have no room for how they move
@(private = "file") is_near :: #force_inline proc(p: ^Particle) -> bool { return max(abs(p.pos.x), abs(p.pos.y), abs(p.pos.z)) < FAR } // false too when it is nowhere

@(private = "file")
particles_go :: proc(n: ^Node, c: ^Cloud, f: ^Frame, dt: f32) {
	s := &n.spray
	pull := pull_of(n, f)
	d := drift_of(s.drag, dt, pull)
	kept := 0
	for i in 0 ..< len(c.all) {
		p := c.all[i]
		p.age += dt
		if !(p.age < p.life) { continue }
		drift(&p, &d, dt)
		if !is_near(&p) { continue }
		c.all[kept] = p
		kept += 1
	}
	resize(&c.all, kept)

	if n.playing && s.rate > 0 {
		c.due += min(s.rate * dt, PARTICLES_MOST) // of a time without end there are only the last ones
		count := int(c.due)
		c.due -= f32(count)
		for left := min(count, PARTICLES_MOST - kept) - 1; left >= 0; left -= 1 { // each one at its moment, and where the node was then
			ago := (c.due + f32(left)) / s.rate
			o := s.follow ? Vec3{} : f.o + (c.was - f.o) * (dt > 0 ? min(ago / dt, 1) : 0)
			born(n, c, f, o, ago, pull, WHITE)
		}
	}
	c.was = f.o

	c.lo, c.hi = FAR, -FAR
	size, speed: f32
	for &p in c.all {
		for k in 0 ..< 3 { c.lo[k], c.hi[k] = min(c.lo[k], p.pos[k]), max(c.hi[k], p.pos[k]) }
		size, speed = max(size, p.size), max(speed, vdot(p.vel, p.vel))
	}
	c.reach = size * max(s.grow, 1) * 0.75 + math.sqrt(speed) * s.trail // 0.75: a square that is turned
}

// ---------------- how they are seen ----------------

// How each one is, from its birth to its end, in so many steps: it is worked out once for all of them.
@(private) SHADES :: 64

@(private)
shades_of :: proc(n: ^Node) -> (table: [SHADES]Color) {
	ramp := &n.spray.colors
	for &c, i in table {
		at := f32(i) / (SHADES - 1) * f32(ramp.count - 1)
		k := min(int(at), max(ramp.count - 2, 0))
		a, b := ramp.of[k], ramp.of[min(k + 1, ramp.count - 1)]
		c = (a + (b - a) * (at - f32(k))) * n.color
	}
	return
}

// Which part of the picture one has: the pictures of a sheet go by along its life.
@(private)
speck_uv :: proc(n: ^Node, t: f32) -> [2]Vec2 {
	h, v := max(n.hframes, 1), max(n.vframes, 1)
	if h * v == 1 { return {{0, 0}, {1, 1}} }
	return sheet_part(clamp(int(t * f32(h * v)), 0, h * v - 1), h, v)
}

// The ones without a picture have these: a soft one and a round one, side by side.
@(private = "file") SPECK_PIXELS :: 64

@(private = "file")
specks :: proc() -> ^Texture {
	N :: SPECK_PIXELS
	if g.specks.handle != nil { return &g.specks }
	pixels: [N * 2 * N]u32
	for y in 0 ..< N {
		for x in 0 ..< N {
			px, py := (f32(x) + 0.5) / (N / 2) - 1, (f32(y) + 0.5) / (N / 2) - 1
			r2 := px * px + py * py
			soft := max(1 - r2, 0)
			pixels[y * N * 2 + x] = u32(soft * soft * 255 + 0.5) << 24 | 0xFFFFFF
			pixels[y * N * 2 + N + x] = u32(clamp((1 - math.sqrt(r2)) * (N / 2), 0, 1) * 255 + 0.5) << 24 | 0xFFFFFF
		}
	}
	texture_upload(&g.specks, &pixels, N * 2, N)
	if g.specks.handle != nil { SDL.SetTextureScaleMode(g.specks.handle, .Linear) }
	return &g.specks
}

// t: from where they are to the screen.
@(private)
draw_particles :: proc(t: Transform2D, n: ^Node) {
	c, s := n.cloud, &n.spray
	if c == nil || len(c.all) == 0 || !batch_sees_box(t, c.lo.xy - c.reach, c.hi.xy + c.reach) { return }
	sheet := n.texture != nil && n.hframes * n.vframes > 1
	glow := clamp(n.glow, 0, 1)
	shades := shades_of(n)
	for adds in ([2]bool{false, true}) { // the part that covers what is behind, and the part that is light
		part := adds ? glow : 1 - glow
		if part <= 0 { continue }
		picture, whole := n.texture, [2]Vec2{{0, 0}, {1, 1}}
		if picture == nil && (s.shape != .Box || adds) { // SDL's own drawing, without a card, only adds what has a picture
			picture = specks()
			switch s.shape {
			case .Soft:   whole = {{0, 0}, {0.5, 1}}
			case .Circle: whole = {{0.5, 0}, {1, 1}}
			case .Box:    whole = {{0.73, 0.46}, {0.77, 0.54}} // the middle of the round one, which is white
			}
		}
		table: [SHADES]Tint
		for &col, i in table { shade := shades[i]; shade.a *= part; col = transmute(Tint)draw_color(shade) }
		AT_ONCE :: 1024
		for first := 0; first < len(c.all); first += AT_ONCE {
			some := c.all[first:min(first + AT_ONCE, len(c.all))]
			v, index, corner := batch_add(picture, len(some) * 4, len(some) * 6, adds)
			quads_index(index, corner)
			for &p, i in some {
				life := p.age / p.life
				mid, a, b := speck_sides(&p, s, life)
				o, x, y := transform_xform(t, mid), transform_xform_basis(t, a), transform_xform_basis(t, b)
				uv := sheet ? part_inside(speck_uv(n, life), picture) : whole
				col := table[min(int(life * SHADES), SHADES - 1)]
				if p.tint != WHITE { for k in 0 ..< 4 { col[k] = u8(u32(col[k]) * u32(p.tint[k]) / 255) } }
				paint := transmute(SDL.Color)col
				to := v[i * 4:][:4]
				to[0] = {{o.x - x.x - y.x, o.y - x.y - y.y}, paint, {uv[0].x, uv[0].y}}
				to[1] = {{o.x + x.x - y.x, o.y + x.y - y.y}, paint, {uv[1].x, uv[0].y}}
				to[2] = {{o.x + x.x + y.x, o.y + x.y + y.y}, paint, {uv[1].x, uv[1].y}}
				to[3] = {{o.x - x.x + y.x, o.y - x.y + y.y}, paint, {uv[0].x, uv[1].y}}
			}
			batch_done()
		}
	}
}

// The middle of one, and half of its sides. With a trail it goes from where it is back to where it was, but not before it was born.
@(private = "file")
speck_sides :: #force_inline proc(p: ^Particle, s: ^Spray, life: f32) -> (mid, a, b: Vec2) {
	mid = p.pos.xy
	half := p.size * (1 + (s.grow - 1) * life) * 0.5
	if s.trail > 0 {
		v := p.vel.xy
		if speed := math.sqrt(v.x * v.x + v.y * v.y); speed > 1e-6 {
			way, long := v / speed, min(s.trail, p.age) * 0.5
			return mid - v * long, way * (half + speed * long), Vec2{-way.y, way.x} * half
		}
	}
	if p.angle == 0 { return mid, {half, 0}, {0, half} }
	cs, sn := math.cos(p.angle * DEG) * half, math.sin(p.angle * DEG) * half
	return mid, {cs, sn}, {-sn, cs}
}
