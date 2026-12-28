package editor

import "core:math"
import "core:time"
import SDL "vendor:sdl2"
import "../engine"

// 3D view of the Scene tab: shown when the scene contains 3D nodes. Right-drag = orbit, middle-drag = pan,
// wheel = zoom, click = select (the meshes themselves, and the lines of what has none), F = look at what is chosen.

Vec3 :: [3]f32

scene_is_3d :: proc(n: ^Node) -> bool {
	if n == nil { return false }
	if engine.is_3d(n) { return true }
	for c in n.children { if scene_is_3d(c) { return true } }
	return false
}

node_place3 :: proc(n: ^Node) -> Vec3 { return engine.mat_col(engine.node_global_matrix3(n), 3) }

// ---------------- its camera ----------------

cam3_fill :: proc(c: ^Node) {
	engine.node_init_defaults(c, .Camera3D)
	y, p := ed.cam3_yaw * engine.DEG, ed.cam3_pitch * engine.DEG
	c.pos3 = ed.cam3_target + Vec3{math.sin(y) * math.cos(p), math.sin(p), math.cos(y) * math.cos(p)} * ed.cam3_dist
	c.rot3 = engine.look_rotation(c.pos3, ed.cam3_target, {0, 1, 0})
	c.near_clip, c.far_clip = max(ed.cam3_dist * 0.004, 0.005), max(c.far_clip, ed.cam3_dist * 6)
}

// What it sees, from the corner of the view.
view3 :: proc() -> engine.View {
	cam: Node
	cam3_fill(&cam)
	return engine.camera_view(&cam, int(ed.viewport.w), int(ed.viewport.h))
}

cam3_reset :: proc() {
	ed.cam3_yaw, ed.cam3_pitch, ed.cam3_dist, ed.cam3_target = 30, 25, 12, {0, 1, 0}
}

CAM3_NEAREST, CAM3_FARTHEST :: 0.5, 2000

cam3_zoom :: proc(closer: bool) {
	ed.cam3_dist = clamp(ed.cam3_dist * (closer ? 0.88 : 1.14), CAM3_NEAREST, CAM3_FARTHEST)
}

// Looks at some nodes, with all they have inside, from as far as it takes. Without any, at the whole scene.
cam3_fit :: proc(chosen: []^Node) {
	Area :: struct { lo, hi: Vec3, marks: bool }
	grow :: proc(n: ^Node, a: ^Area) {
		add :: proc(p: Vec3, a: ^Area) { for k in 0 ..< 3 { a.lo[k], a.hi[k] = min(a.lo[k], p[k]), max(a.hi[k], p[k]) } }
		if engine.is_3d(n) {
			edges := edges3(n)
			for e in edges { add(e[0], a); add(e[1], a) }
			if len(edges) == 0 && a.marks && n.kind != .Sky3D { add(node_place3(n), a) }
		}
		for c in n.children { if !c.freed && c.visible { grow(c, a) } }
	}
	look_at :: proc(nodes: []^Node) -> bool {
		for marks in ([2]bool{false, true}) { // see fit_selection
			a := Area{{max(f32), max(f32), max(f32)}, {min(f32), min(f32), min(f32)}, marks}
			for n in nodes { grow(n, &a) }
			if a.lo.x > a.hi.x { continue }
			size := engine.vlen(a.hi - a.lo)
			ed.cam3_target = (a.lo + a.hi) / 2
			ed.cam3_dist = size > 0 ? clamp(size * 0.95, 2, CAM3_FARTHEST) : clamp(ed.cam3_dist, 2, 12)
			return true
		}
		return false
	}
	if look_at(chosen) { return }
	if root := scene_root(); root != nil && look_at({root}) { return }
	cam3_reset() // there is nothing to look at
}

// ---------------- the mouse ----------------

viewport3d_input :: proc(over_vp: bool, mx, my: i32) {
	@(static) prev: [2]i32
	@(static) prev_left: bool
	buttons := mouse_state(nil, nil)
	left := buttons & u32(SDL.BUTTON_LMASK) != 0
	pressed := left && !prev_left
	moved := [2]f32{f32(mx - prev.x), f32(my - prev.y)}
	prev, prev_left = {mx, my}, left
	orbit := buttons & u32(SDL.BUTTON_RMASK) != 0
	pan := buttons & u32(SDL.BUTTON_MMASK) != 0
	if ed.tool == .Hand && left { if ed.shift_down { pan = true } else { orbit = true } } // Hand: left-drag navigates only
	if ed.tool == .Hand && over_vp { ed.cursor = .Hand }
	if ed.drag == .Marquee {
		if left { ed.marq_b = {mx, my} } else { marquee_finish_3d(); ed.drag = .None }
		return
	}
	v := view3()
	at := Vec2{f32(mx - ed.viewport.x), f32(my - ed.viewport.y)}
	if g3_input(&v, at, over_vp, left, pressed) || !over_vp || ed.drag != .None { return }
	switch {
	case orbit || pan:
		if moved == {} { return }
		if orbit {
			ed.cam3_yaw -= moved.x * 0.4
			ed.cam3_pitch = clamp(ed.cam3_pitch + moved.y * 0.4, -89, 89)
		} else { ed.cam3_target += (v.up * moved.y - v.right * moved.x) * (ed.cam3_dist * 0.0016) }
	case pressed && ed.tool != .Hand:
		hit, _ := pick3d(&v, at)
		hit = pick_level(hit, ed.clicks == 2)
		switch {
		case hit == nil: marquee_begin(mx, my, ed.click_ctrl || ed.click_shift)
		case ed.click_ctrl || ed.click_shift: sel_click(hit, true, false) // one more, or one less
		case: clear(&sel_multi); ed.selected = hit
		}
	}
}

// What there is under the pointer: the node a click would choose, and the place: on it, on the ground, or in front of the camera.
view3d_at :: proc(mx, my: i32) -> (under: ^Node, place: Vec3) {
	v := view3()
	at := Vec2{f32(mx - ed.viewport.x), f32(my - ed.viewport.y)}
	far: f32
	under, far = pick3d(&v, at)
	from, way := engine.view_ray(&v, at)
	if under == nil || under.kind != .Mesh3D {
		far = ed.cam3_dist
		if way.y != 0 && -from.y / way.y > 0 && -from.y / way.y < 40 * ed.cam3_dist { far = -from.y / way.y }
	}
	place = from + way * far
	for &c in place { c = math.round(c * 100) / 100 }
	return pick_level(under, false), place
}

// The node that is seen at a place of the view, and how far it is. What is hidden is not there; a scene that is locked, neither.
pick3d :: proc(v: ^engine.View, at: Vec2) -> (best: ^Node, far: f32) {
	Look :: struct { v: ^engine.View, at: Vec2, from, way: Vec3, best: ^Node, far: f32 }
	try :: proc(l: ^Look, n: ^Node, far: f32) { if far >= 0 && far < l.far { l.best, l.far = n, far } }
	walk :: proc(l: ^Look, n: ^Node) {
		if n.freed || !n.visible || (n.locked && n.scene_path != "") { return } // see pick
		if !n.locked && engine.is_3d(n) {
			if n.kind == .Mesh3D { try(l, n, engine.ray_hit_mesh(n, l.from, l.way)) } else {
				edges := edges3(n)
				for e in edges {
					a, b, ok := engine.view_line(l.v, e[0], e[1])
					if !ok || dist_to_segment(l.at, a, b) > 6 { continue }
					ab := b - a
					along := clamp(((l.at.x - a.x) * ab.x + (l.at.y - a.y) * ab.y) / max(ab.x * ab.x + ab.y * ab.y, 1e-6), 0, 1)
					try(l, n, engine.vlen(e[0] + (e[1] - e[0]) * along - l.v.pos))
				}
				if len(edges) == 0 && has_mark3(n) {
					p := node_place3(n)
					if m, ok := engine.view_point(l.v, p); ok && abs(m.x - l.at.x) < 14 && abs(m.y - l.at.y) < 14 { try(l, n, engine.vlen(p - l.v.pos)) }
				}
			}
		}
		for c in n.children { walk(l, c) }
	}
	l := Look{v = v, at = at, far = 1e9}
	l.from, l.way = engine.view_ray(v, at)
	if root := scene_root(); root != nil { walk(&l, root) }
	return l.best, l.far
}

// ---------------- the lines of what has no picture ----------------

// The edges of what a node takes up: of its shape, or the box around its model. Most of them have none.
edges3 :: proc(n: ^Node) -> [][2]Vec3 {
	Edges :: [dynamic][2]Vec3
	line :: proc(e: ^Edges, a, b: Vec3) { append(e, [2]Vec3{a, b}) }
	// a and b are its two radiuses. part = how much of it, of a whole one
	ring :: proc(e: ^Edges, o, a, b: Vec3, part: f32 = 1) {
		count := int(24 * part)
		for i in 0 ..< count {
			s, t := f32(i) / 12 * math.PI, f32(i + 1) / 12 * math.PI
			line(e, o + a * math.cos(s) + b * math.sin(s), o + a * math.cos(t) + b * math.sin(t))
		}
	}
	e := make(Edges, context.temp_allocator)
	if n.kind != .Mesh3D && n.kind != .Zone3D && n.kind != .Walker3D { return nil }
	if n.kind == .Walker3D { // it stays upright, whatever it is in
		radius, height := engine.walker3d_sizes(n)
		x, y, z := Vec3{radius, 0, 0}, Vec3{0, radius, 0}, Vec3{0, 0, radius}
		low := node_place3(n) + y
		high := low + {0, height - 2 * radius, 0}
		for o in ([2]Vec3{low, high}) { ring(&e, o, x, z) }
		for side in ([4]Vec3{x, -x, z, -z}) { line(&e, low + side, high + side) }
		for a in ([2]Vec3{x, z}) { ring(&e, high, a, y, 0.5); ring(&e, low, a, -y, 0.5) }
		return e[:]
	}
	m := engine.node_global_matrix3(n)
	lo, hi := engine.node_box(n)
	middle, half := (lo + hi) / 2, (hi - lo) / 2
	x, y, z := engine.mat_col(m, 0), engine.mat_col(m, 1), engine.mat_col(m, 2)
	o := engine.mat_col(m, 3) + x * middle.x + y * middle.y + z * middle.z
	x *= half.x; y *= half.y; z *= half.z
	switch n.kind == .Mesh3D ? engine.Mesh_Shape.Box : n.shape {
	case .Box:
		for a in ([4]Vec3{y + z, y - z, -y + z, -y - z}) { line(&e, o + a - x, o + a + x) }
		for a in ([4]Vec3{x + z, x - z, -x + z, -x - z}) { line(&e, o + a - y, o + a + y) }
		for a in ([4]Vec3{x + y, x - y, -x + y, -x - y}) { line(&e, o + a - z, o + a + z) }
	case .Sphere: ring(&e, o, x, y); ring(&e, o, y, z); ring(&e, o, z, x)
	case .Cylinder:
		ring(&e, o + y, x, z); ring(&e, o - y, x, z)
		for side in ([4]Vec3{x, -x, z, -z}) { line(&e, o + side - y, o + side + y) }
	case .Cone:
		ring(&e, o - y, x, z)
		for side in ([4]Vec3{x, -x, z, -z}) { line(&e, o + side - y, o + y) }
	case .Plane:
		c := [4]Vec3{o - x - z, o + x - z, o + x + z, o - x + z}
		for i in 0 ..< 4 { line(&e, c[i], c[(i + 1) % 4]) }
	}
	return e[:]
}

// Is there a mark in its place? Nothing else of it is seen.
@(private = "file")
has_mark3 :: proc(n: ^Node) -> bool {
	#partial switch n.kind {
	case .Camera3D, .Sun3D, .Lamp3D, .Joint3D, .Particles3D: return true
	case .Node3D: return len(n.children) == 0
	}
	return false
}

// ---------------- the drawing ----------------

// A line of the world. down = so many pixels lower.
line3 :: proc(v: ^engine.View, a, b: Vec3, c: [4]u8, down: f32 = 0) {
	p, q, ok := engine.view_line(v, a, b)
	if !ok { return }
	corner := Vec2{f32(ed.viewport.x), f32(ed.viewport.y) + down}
	SDL.SetRenderDrawColor(engine.g.renderer, c.r, c.g, c.b, c.a)
	line(p + corner, q + corner)
}

anim3_last: u64
// The selected model moves in the view, so that its animation can be seen without playing the game.
anim3_preview :: proc() {
	now := SDL.GetTicks64()
	dt := f32(min(now - anim3_last, 100)) / 1000
	anim3_last = now
	if !anim3_moving() { return }
	n := ed.selected
	if engine.mesh_animation_step(n, dt) { engine.mesh_play(n, n.animation, 0) } // without loop: start over
}
anim3_moving :: proc() -> bool {
	n := ed.selected
	return n != nil && !n.freed && n.pose != nil && n.playing && ed.tab == .Scene
}

// How many pixels the view has for each one of the screen, of each side: as many as can be drawn in time, by the graphics card or by the
// processor. With every change in the editor the view is drawn again, so nothing in it goes faster than this.
@(private = "file") SHARPNESS := [?]f32{0.35, 0.5, 0.75, 1}
@(private = "file") sharp: struct { level, seen: int, ms: f32, last: time.Tick, settled: bool } = {level = 1, ms = max(f32)}

// An image has been drawn since `start`: would there be time for more pixels, or must there be fewer? What counts is the fastest one of a
// few: anything may hold one of them up.
@(private = "file")
sharp_look :: proc(start: time.Tick) {
	SLOW, FAST :: 14, 8 // milliseconds
	ms, rest := f32(time.duration_milliseconds(time.tick_since(start))), time.duration_milliseconds(time.tick_diff(sharp.last, start))
	sharp.last = time.tick_now()
	if sharp.settled && rest > 100 { return } // a processor that was asleep takes longer
	sharp.seen += 1
	if sharp.seen > 1 { sharp.ms = min(sharp.ms, ms) } // the first one has more to do: room for an image of another size, new models
	if sharp.seen < 5 { return }
	was, more := sharp.level, SHARPNESS[min(sharp.level + 1, len(SHARPNESS) - 1)] / SHARPNESS[sharp.level]
	if sharp.ms > SLOW { sharp.level = max(was - 1, 0) } else if sharp.ms * more * more < FAST { sharp.level = min(was + 1, len(SHARPNESS) - 1) }
	sharp.settled = sharp.level == was
	sharp.seen, sharp.ms = sharp.settled ? 1 : 0, max(f32)
}

// It has not made up its mind yet: some more images are wanted, even if nothing happens.
sharp_wants_more :: proc() -> bool { return ed.tab == .Scene && ed.is3d && !sharp.settled }

draw_viewport3d :: proc() {
	r := engine.g.renderer
	vp := SDL.Rect{ed.viewport.x, ed.viewport.y, ed.viewport.w, ed.viewport.h}
	SDL.SetRenderDrawColor(r, 36, 38, 46, 255)
	SDL.RenderFillRect(r, &vp)
	SDL.RenderSetClipRect(r, &vp)
	cam: Node
	cam3_fill(&cam)
	anim3_preview()
	particles_preview()
	start := time.tick_now()
	engine.render_3d(&cam, &vp, int(vp.w), int(vp.h), SHARPNESS[sharp.level] * ed.ui.scale)
	sharp_look(start)

	v := view3()
	SDL.SetRenderDrawBlendMode(r, .BLEND)
	draw_ground(&v)
	if root := scene_root(); root != nil { draw_overlays3(&v, root) }
	if n := ed.selected; n != nil && !n.freed && engine.is_3d(n) {
		if g3_active_tool() { draw_gizmo3d(&v, n) } else { // its own axes
			m := engine.node_global_matrix3(n)
			for c, i in AXIS_COLORS { line3(&v, engine.mat_col(m, 3), engine.mat_col(m, 3) + engine.vnorm(engine.mat_col(m, i)), c) }
		}
	}
	SDL.RenderSetClipRect(r, nil)
}

// The ground where the camera looks: a line for each unit, a stronger one every five, and the axes x and z of the world. From
// farther away they are five times more apart. All of them fade away, so that the ground has no edge.
@(private = "file")
draw_ground :: proc(v: ^engine.View) {
	SIDE, PIECES :: 24, 8 // lines to each side, and pieces of a line: each one has its own colour
	step: f32 = 1
	for ed.cam3_dist > 30 * step { step *= 5 }
	middle := Vec3{math.round(ed.cam3_target.x / (5 * step)) * 5 * step, 0, math.round(ed.cam3_target.z / (5 * step)) * 5 * step}
	Ground :: struct { v: ^engine.View, middle: Vec3, reach: f32 }
	faded :: proc(g: ^Ground, a, b: Vec3, c: [4]u8) {
		for k in 0 ..< PIECES {
			p, q := a + (b - a) * (f32(k) / PIECES), a + (b - a) * (f32(k + 1) / PIECES)
			left := clamp(1.15 - engine.vlen((p + q) / 2 - g.middle) / g.reach, 0, 1)
			if left == 0 { continue }
			alpha := u8(f32(c.a) * left)
			line3(g.v, p, q, {DARK.r, DARK.g, DARK.b, u8(f32(alpha) * 0.7)}, 1)
			line3(g.v, p, q, {c.r, c.g, c.b, alpha})
		}
	}
	g := Ground{v, middle, SIDE * step}
	x, z := Vec3{g.reach, 0, 0}, Vec3{0, 0, g.reach}
	for i in -SIDE ..= SIDE {
		f, c := f32(i) * step, i % 5 == 0 ? [4]u8{210, 220, 245, 135} : [4]u8{190, 200, 225, 70}
		if middle.x + f != 0 { faded(&g, middle + {f, 0, 0} - z, middle + {f, 0, 0} + z, c) }
		if middle.z + f != 0 { faded(&g, middle + {0, 0, f} - x, middle + {0, 0, f} + x, c) }
	}
	for o in ([?]f32{-0.02, 0, 0.02}) { // three lines together are a thick one
		if abs(middle.z) <= g.reach { faded(&g, {middle.x, 0, o * step} - x, {middle.x, 0, o * step} + x, {255, 96, 96, 235}) }
		if abs(middle.x) <= g.reach { faded(&g, {o * step, 0, middle.z} - z, {o * step, 0, middle.z} + z, {96, 150, 255, 235}) }
	}
}

@(private = "file")
DARK :: [4]u8{18, 22, 40, 150} // under a line, so that it is also seen on what is light

// What is chosen, and what would not be seen otherwise: zones, where a character is, cameras, lights and joints.
@(private = "file")
draw_overlays3 :: proc(v: ^engine.View, n: ^Node, inside_hidden := false) {
	hidden, chosen := inside_hidden || !n.visible, n == ed.selected || in_multi(n)
	if engine.is_3d(n) && (chosen || !hidden) {
		_, c := kind_icon(n.kind)
		c.a = 230
		if chosen { c = {255, 190, 90, 255} }
		if chosen || n.kind != .Mesh3D { for e in edges3(n) { line3(v, e[0], e[1], DARK, 1); line3(v, e[0], e[1], c) } }
		m := engine.node_global_matrix3(n)
		o, ahead := engine.mat_col(m, 3), -engine.vnorm(engine.mat_col(m, 2))
		if p, ok := engine.view_point(v, o); ok && has_mark3(n) && (n != ed.selected || n.kind == .Joint3D) {
			at := p + Vec2{f32(ed.viewport.x), f32(ed.viewport.y)}
			SDL.SetRenderDrawColor(engine.g.renderer, c.r, c.g, c.b, 255)
			line(at - {6, 0}, at + {6, 0})
			line(at - {0, 6}, at + {0, 6})
			if n.kind == .Lamp3D { line(at - {5, 5}, at + {5, 5}); line(at - {5, -5}, at + {5, -5}) } // rays all around
		}
		#partial switch n.kind {
		case .Camera3D, .Sun3D: line3(v, o, o + ahead * (chosen ? 2.5 : 1.5), chosen ? {255, 230, 120, 255} : c) // where it looks
		case .Particles3D: if chosen { draw_spray3(v, n, {120, 220, 160, 220}) }
		case .Lamp3D: // how far it reaches
			if !chosen { break }
			for plane in 0 ..< 3 {
				a, b: Vec3
				a[plane], b[(plane + 1) % 3] = n.radius, n.radius
				for i in 0 ..< 40 {
					s, t := f32(i) / 20 * math.PI, f32(i + 1) / 20 * math.PI
					line3(v, o + a * math.cos(s) + b * math.sin(s), o + a * math.cos(t) + b * math.sin(t), {255, 190, 90, 130})
				}
			}
		case .Joint3D: // the bodies it ties, and its axis
			for path in ([2]string{n.joint.a, n.joint.b}) {
				if path == "" { continue }
				if t := engine.node_get(n, path); t != nil && t != n && engine.is_3d(t) { line3(v, o, node_place3(t), c) }
			}
			if n.joint.type == .Pin || n.joint.type == .Slider {
				axis := engine.vnorm(engine.mat_col(m, n.joint.type == .Pin ? 1 : 0)) * 0.6
				line3(v, o - axis, o + axis, {120, 230, 255, c.a})
			}
		}
	}
	for ch in n.children { if !ch.freed { draw_overlays3(v, ch, hidden) } }
}
