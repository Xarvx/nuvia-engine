package engine

import "base:intrinsics"
import "core:math"
import "core:simd"
import "core:slice"

// How the particles of the 3D world are seen. They come after all that is solid: what is in front hides them, and they hide nothing.
// Both renderers get the same squares, already in their place of the image and facing the camera, and leave in each pixel
//
//     what there was * (1 - how much they cover) + their colour
//
// The ones that glow cover nothing: they are light.

@(private)
Render_Cloud :: struct {
	all:    []Particle,
	spray:  ^Spray,
	node:   ^Node,        // only for the part of its picture that each one has
	world:  Mat4,         // from where they are to the world
	size:   f32,          // how much bigger that makes them
	image:  ^Image3,      // nil = the shape of the spray
	shades: [SHADES]Color,
	glow:   f32,
}

// A particle in the image.
@(private)
Dot :: struct {
	at:    Vec2,    // its middle, in pixels
	a, b:  Vec2,    // from there to the middle of its right side, and of its lower one
	iz:    f32,     // 1 / how far it is
	edge:  f32,     // of a circle: how fast it ends
	color: Color,   // what it adds, and how much it covers, where it is thickest
	uv:    [2]Vec2, // the part of the picture
	level: int,     // ... and which of its sizes
}

// The ones of a cloud, which go together: from the farthest to the nearest.
@(private)
Dot_Run :: struct { first, count: int, image: ^Image3, shape: Speck_Shape }

@(private)
Dots :: struct {
	all:    [dynamic]Dot,
	runs:   [dynamic]Dot_Run,
	smooth: bool,
	paint:  f32, // pixels that they fill, one over another
}

@(private)
cloud_seen :: proc(n: ^Node, m: Mat4) -> (cloud: Render_Cloud, ok: bool) {
	c := n.cloud
	if c == nil || len(c.all) == 0 || n.color.a <= 0 { return }
	cloud = {all = c.all[:], spray = &n.spray, node = n, world = Mat4(1), size = 1, image = texture_image3(n.texture), shades = shades_of(n), glow = clamp(n.glow, 0, 1)}
	if n.spray.follow { cloud.world, cloud.size = m, math.pow(abs(mat_volume(m)), 1.0 / 3) }
	return cloud, true
}

// The particles that the camera sees, in the order they are to be drawn.
@(private)
find_dots :: proc(scene: ^Render_Scene, view: ^View) -> (dots: Dots) {
	dots.all.allocator, dots.runs.allocator, dots.smooth = context.temp_allocator, context.temp_allocator, scene.antialias
	if len(scene.clouds) == 0 { return }
	far := make([]u64, len(scene.clouds), context.temp_allocator) // the clouds, the farthest first
	for &c, i in scene.clouds {
		o := c.node.cloud
		middle := mat_point(c.world, (o.lo + o.hi) * 0.5)
		if !box_in_view(c.world, o.lo - o.reach, o.hi + o.reach, view) { continue }
		far[i] = far_first(vdot(view.pos - middle, view.back)) << 32 | u64(i + 1)
	}
	slice.sort(far)
	total := 0
	for &c in scene.clouds { total += len(c.all) }
	reserve(&dots.all, total)
	for key in far {
		if key & 0xFFFFFFFF == 0 { continue }
		c := &scene.clouds[key & 0xFFFFFFFF - 1]
		run := Dot_Run{first = len(dots.all), image = c.image, shape = c.spray.shape}
		cloud_dots(&dots, c, &scene.light, view)
		run.count = len(dots.all) - run.first
		if run.count == 0 { continue }
		if c.glow < 1 { sort_dots(dots.all[run.first:]) } // light adds up the same in any order
		append(&dots.runs, run)
		if dots.paint > MOST_PAINT * view.w * view.h { too_much_paint(c.node, MOST_PAINT); break }
	}
	return
}

// Numbers that go down as `z` goes up.
@(private = "file")
far_first :: proc(z: f32) -> u64 {
	bits := transmute(u32)z
	return u64(~(bits >> 31 != 0 ? ~bits : bits | 1 << 31))
}

@(private = "file")
sort_dots :: proc(dots: []Dot) {
	keys := make([]u64, len(dots), context.temp_allocator)
	for d, i in dots { keys[i] = u64(transmute(u32)d.iz) << 32 | u64(i) } // it is never less than nothing
	slice.sort(keys)
	copy_ := slice.clone(dots, context.temp_allocator)
	for key, i in keys { dots[i] = copy_[key & 0xFFFFFFFF] }
}

@(private = "file")
cloud_dots :: proc(dots: ^Dots, c: ^Render_Cloud, light: ^Lighting, view: ^View) {
	THIN :: 0.6 // half of a side, in pixels: what is thinner is drawn this thick and fainter, or it would twinkle
	s := c.spray
	seen :: proc(view: ^View, p: Vec3, z: f32) -> Vec2 {
		k := view.f / z
		return {(vdot(p, view.right) * k / view.aspect + 1) * 0.5 * view.w, (1 - vdot(p, view.up) * k) * 0.5 * view.h}
	}
	sheet := c.image != nil && c.node.hframes * c.node.vframes > 1
	for &p in c.all {
		place := s.follow ? mat_point(c.world, p.pos) : p.pos
		from := place - view.pos
		z := -vdot(from, view.back)
		if !(z > view.near) || z > view.far { continue }
		life := p.age / p.life
		half := p.size * c.size * (1 + (s.grow - 1) * life) * 0.5
		tint := c.shades[min(int(life * SHADES), SHADES - 1)]
		if p.tint != WHITE { for k in 0 ..< 4 { tint[k] *= f32(p.tint[k]) / 255 } }
		alpha := tint.a * min((z - view.near) / max(half * 2, 1e-4), 1) // it goes away as it reaches the camera
		if !(alpha > 0.002) { continue }
		pixels := view.f * 0.5 * view.h / z // that something as big as 1 takes
		wide := half * pixels
		if wide < THIN { alpha *= wide / THIN; wide = THIN }

		d := Dot{at = seen(view, from, z), iz = 1 / z}
		long := wide
		way := Vec2{1, 0} // where its right side is
		if s.trail > 0 {
			v := s.follow ? mat_dir(c.world, p.vel) : p.vel
			tail := from - v * min(s.trail, p.age)
			if behind := -vdot(tail, view.back); behind > view.near {
				line := d.at - seen(view, tail, behind)
				if l := math.sqrt(line.x * line.x + line.y * line.y); l > 1e-3 { way, long = line / l, wide + l * 0.5; d.at -= line * 0.5 }
			}
		} else {
			if p.angle != 0 { way = {math.cos(p.angle * DEG), -math.sin(p.angle * DEG)} }
			if half * pixels < THIN { alpha *= half * pixels / THIN } // it is that thin both ways
		}
		d.a, d.b = way * long, Vec2{-way.y, way.x} * wide
		reach := Vec2{abs(d.a.x) + abs(d.b.x), abs(d.a.y) + abs(d.b.y)}
		lo, hi := Vec2{max(d.at.x - reach.x, 0), max(d.at.y - reach.y, 0)}, Vec2{min(d.at.x + reach.x, view.w), min(d.at.y + reach.y, view.h)}
		if !(lo.x < hi.x && lo.y < hi.y) { continue }
		dots.paint += min((hi.x - lo.x) * (hi.y - lo.y), 4 * long * wide)
		if dots.paint > MOST_PAINT * view.w * view.h { return }
		mist := clamp(1 - math.exp(-light.fog * z), 0, 1)
		covers := alpha * (1 - c.glow)
		rgb := tint.rgb * ((1 - mist) * alpha) + light.sky_bottom * (mist * covers)
		d.color = {rgb.r, rgb.g, rgb.b, covers}
		d.edge = wide * 0.5
		if c.image != nil {
			d.uv = sheet ? speck_uv(c.node, life) : {{0, 0}, {1, 1}}
			part := d.uv[1] - d.uv[0]
			texels := max(f32(c.image.w) * part.x / long, f32(c.image.h) * part.y / wide) * 0.5 // in each pixel
			d.level = image_level(texels * texels, len(c.image.levels))
			level := &c.image.levels[d.level]
			border := Vec2{min(0.5 / f32(level.w), part.x * 0.5), min(0.5 / f32(level.h), part.y * 0.5)} // it does not mix with what is beyond
			d.uv = {d.uv[0] + border, d.uv[1] - border}
		}
		append(&dots.all, d)
	}
}

// ---------------- by the processor ----------------

// The rows y0..<y1 of all of them, over what is already there.
@(private)
draw_dot_rows :: proc(data: rawptr, y0, y1: int) {
	dots := cast(^Dots)data
	for &run in dots.runs {
		for &d in dots.all[run.first:][:run.count] {
			a, b, edges := d.a, d.b, Vec2{}
			if dots.smooth && run.shape == .Box && run.image == nil { // half a pixel more at each side, where it fades
				long, wide := math.sqrt(a.x * a.x + a.y * a.y), math.sqrt(b.x * b.x + b.y * b.y)
				edges = {long + 0.5, wide + 0.5}
				a, b = a * (edges.x / long), b * (edges.y / wide)
			}
			reach := abs(a.y) + abs(b.y)
			if d.at.y + reach <= f32(y0) || d.at.y - reach >= f32(y1) { continue }
			draw_dot(&d, &run, a, b, edges, max(y0, int(d.at.y - reach)), min(y1, int(min(d.at.y + reach, f32(y1))) + 1))
		}
	}
}

@(private = "file")
draw_dot :: proc(d: ^Dot, run: ^Dot_Run, a, b, edges: Vec2, y0, y1: int) {
	w := r3d.w
	area := a.x * b.y - a.y * b.x
	if !(area > 1e-6) { return }
	// u and v go from -1 to 1 across it: how much they change from a pixel to the next, and to the one below
	ux, uy, vx, vy := b.y / area, -b.x / area, -a.y / area, a.x / area
	uv_mid, uv_half := (d.uv[0] + d.uv[1]) * 0.5, (d.uv[1] - d.uv[0]) * 0.5
	color := [3]F8{F8(d.color.r), F8(d.color.g), F8(d.color.b)}
	for y in y0 ..< y1 {
		down := f32(y) + 0.5 - d.at.y
		u0, v0 := uy * down, vy * down // in the column of its middle
		lo, hi := -d.at.x, f32(w) - d.at.x // the columns where both are between -1 and 1, counted from there
		for e in ([2][2]f32{{u0, ux}, {v0, vx}}) {
			if abs(e[1]) < 1e-9 { if abs(e[0]) > 1 { lo, hi = 1, 0 }; continue }
			p, q := (-1 - e[0]) / e[1], (1 - e[0]) / e[1]
			lo, hi = max(lo, min(p, q)), min(hi, max(p, q))
		}
		if !(lo < hi) { continue }
		x0, x1 := max(int(d.at.x + lo + 0.5), 0), min(int(d.at.x + hi + 0.5), w)
		#no_bounds_check for x := x0; x < x1; x += 8 {
			at := max(min(x, w - 8), 0)
			i := y * w + at
			n := F8(f32(at) + 0.5 - d.at.x) + COUNT8
			lane := I8(i32(at)) + I8{0, 1, 2, 3, 4, 5, 6, 7}
			mine := simd.lanes_ge(lane, I8(i32(x))) & simd.lanes_lt(lane, I8(i32(x1))) & simd.lanes_ge(F8(d.iz), intrinsics.unaligned_load(cast(^F8)&r3d.depth[i]))
			if simd.reduce_or(mine) == 0 { continue }
			u, v := F8(u0) + F8(ux) * n, F8(v0) + F8(vx) * n
			alpha, c := F8(1), color
			if run.image != nil {
				texel := texels(&run.image.levels[d.level], F8(uv_mid.x) + u * F8(uv_half.x), F8(uv_mid.y) + v * F8(uv_half.y))
				for &part, k in c { part *= cast(F8)cast(I8)(simd.shr(texel, U8(u32(k) * 8)) & U8(255)) * F8(1.0 / 255) }
				alpha = cast(F8)cast(I8)(simd.shr(texel, U8(24))) * F8(1.0 / 255)
			} else if run.shape != .Box {
				left := F8(1) - u * u - v * v
				if run.shape == .Soft { left = simd.max(left, F8(0)); alpha = left * left } else { alpha = simd.clamp(left * F8(d.edge), F8(0), F8(1)) }
			} else if edges != {} {
				alpha = simd.clamp((F8(1) - simd.abs(u)) * F8(edges.x), F8(0), F8(1)) * simd.clamp((F8(1) - simd.abs(v)) * F8(edges.y), F8(0), F8(1))
			}
			was := intrinsics.unaligned_load(cast(^U8)&r3d.color[i])
			keeps := F8(1) - alpha * F8(d.color.a)
			out := U8(0xFF000000)
			for part, k in c {
				shift := U8(u32(16 - k * 8))
				old := cast(F8)cast(I8)(simd.shr(was, shift) & U8(255))
				sum := old * keeps + simd.min(part * alpha, F8(1)) * F8(255) + F8(0.5)
				out |= simd.shl(cast(U8)cast(I8)simd.min(sum, F8(255)), shift)
			}
			intrinsics.unaligned_store(cast(^U8)&r3d.color[i], simd.select(mine, out, was))
		}
	}
}
