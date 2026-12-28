package editor

import "core:fmt"
import "core:math"
import SDL "vendor:sdl2"
import "../engine"

// The handles of what is chosen in the 3D view: Move (axes of the world), Rotate (rings around them), Scale (its own axes).
// They are always as big on the screen, easy to take, and the one under the pointer lights up.

G3 :: struct {
	hover:  int, // the axis under the pointer; -1 = none
	active: bool,
	axis:   int, // the one that has been taken, and
	from:   f32, // where: how far along it, or at what angle
	len:    f32, // how long the handles were
	way:    Vec3, // the axis, as it was then
}

g3 := G3{hover = -1}

AXIS_COLORS := [3][4]u8{{235, 90, 90, 255}, {100, 220, 120, 255}, {100, 150, 255, 255}}

@(private = "file")
RING :: 0.85 // of the length of a handle

g3_active_tool :: proc() -> bool { return ed.tool == .Move || ed.tool == .Rotate || ed.tool == .Scale }

@(private = "file")
g3_axes :: proc(n: ^Node) -> [3]Vec3 {
	if ed.tool != .Scale { return {{1, 0, 0}, {0, 1, 0}, {0, 0, 1}} }
	m := engine.node_global_matrix3(n)
	return {engine.vnorm(engine.mat_col(m, 0)), engine.vnorm(engine.mat_col(m, 1)), engine.vnorm(engine.mat_col(m, 2))}
}

@(private = "file")
g3_length :: proc(v: ^engine.View, o: Vec3) -> f32 { return max(engine.vlen(o - v.pos) * 0.17, 0.05) }

@(private = "file")
ring_basis :: proc(axis: Vec3) -> (a, b: Vec3) {
	a = engine.vnorm(engine.vcross(axis, abs(axis.y) < 0.9 ? Vec3{0, 1, 0} : Vec3{1, 0, 0}))
	return a, engine.vcross(axis, a)
}

// How far along a line (o, axis) is the place that is nearest to a ray.
@(private = "file")
along_axis :: proc(from, way, o, axis: Vec3) -> (far: f32, ok: bool) {
	w := o - from
	b := engine.vdot(axis, way)
	if 1 - b * b < 1e-4 { return } // it is seen from its end
	return (b * engine.vdot(way, w) - engine.vdot(axis, w)) / (1 - b * b), true
}

// The angle around an axis of the place where a ray goes through its ring.
@(private = "file")
around_axis :: proc(from, way, o, axis: Vec3) -> (angle: f32, ok: bool) {
	d := engine.vdot(way, axis)
	if abs(d) < 1e-4 { return } // the ring is seen from its edge
	p := from + way * (engine.vdot(o - from, axis) / d) - o
	a, b := ring_basis(axis)
	return math.atan2(engine.vdot(p, b), engine.vdot(p, a)), true
}

// Which axis is under a point of the view; -1 = none.
@(private = "file")
g3_hit :: proc(v: ^engine.View, n: ^Node, at: Vec2) -> int {
	o := node_place3(n)
	long := g3_length(v, o)
	best, best_d := -1, f32(11)
	for axis, i in g3_axes(n) {
		far := f32(1e9)
		near :: proc(v: ^engine.View, at: Vec2, p, q: Vec3) -> f32 { a, b, ok := engine.view_line(v, p, q); return ok ? dist_to_segment(at, a, b) : 1e9 }
		if ed.tool == .Rotate {
			a, b := ring_basis(axis)
			for k in 0 ..< 48 { far = min(far, near(v, at, ring_point(o, a, b, long, k), ring_point(o, a, b, long, k + 1))) }
		} else { far = near(v, at, o, o + axis * long) }
		if far < best_d { best, best_d = i, far }
	}
	return best
}

@(private = "file")
ring_point :: proc(o, a, b: Vec3, long: f32, k: int) -> Vec3 {
	t := f32(k) / 48 * 2 * math.PI
	return o + (a * math.cos(t) + b * math.sin(t)) * long * RING
}

@(private = "file")
g3_begin :: proc(v: ^engine.View, n: ^Node, axis: int, at: Vec2) {
	grip_take()
	from, way := engine.view_ray(v, at)
	o := grip.chosen.place
	g3.axis, g3.way, g3.len = axis, g3_axes(n)[axis], g3_length(v, o)
	if ed.tool == .Rotate { g3.from, g3.active = around_axis(from, way, o, g3.way) } else { g3.from, g3.active = along_axis(from, way, o, g3.way) }
	if g3.active { ed.drag = .Move } else { grip_drop() }
}

@(private = "file")
g3_update :: proc(v: ^engine.View, at: Vec2) {
	from, way := engine.view_ray(v, at)
	if ed.tool == .Rotate {
		now, ok := around_axis(from, way, grip.chosen.place, g3.way)
		if !ok { return }
		by := now - g3.from
		step: f32 = ed.shift_down ? math.PI / 12 : math.PI / 1800 // 15 degrees, or a tenth of one
		by = math.round(by / step) * step
		grip_turn_around(g3.way, by)
		return
	}
	now, ok := along_axis(from, way, grip.chosen.place, g3.way)
	if !ok { return }
	by := now - g3.from
	if ed.tool == .Scale { grip_scale(1 + by / g3.len, {g3.axis}, ed.ctrl_down); return }
	step := ed.ctrl_down ? 0.5 : math.pow(10, math.floor(math.log10(max(g3.len, 0.001)))) / 100 // about a hundredth of its arrow
	by = math.round(by / step) * step
	grip_move(g3.way * by)
}

@(private = "file")
g3_end :: proc() {
	if n := ed.selected; grip.done && n != nil && !n.freed && n == grip.chosen.node {
		names := [3]string{"X", "Y", "Z"}
		name := names[g3.axis]
		#partial switch ed.tool {
		case .Move:   log_event(.Move, "Moved %s along %s to (%.2f, %.2f, %.2f)", grip_label(), name, n.pos3.x, n.pos3.y, n.pos3.z)
		case .Rotate: log_event(.Change, "Rotated %s around %s to (%.1f, %.1f, %.1f) deg", grip_label(), name, n.rot3.x, n.rot3.y, n.rot3.z)
		case .Scale:  log_event(.Change, "Scaled %s along %s to (%.2f, %.2f, %.2f)", grip_label(), name, n.scale3.x, n.scale3.y, n.scale3.z)
		}
	}
	g3.active, ed.drag = false, .None
	grip_drop()
}

draw_gizmo3d :: proc(v: ^engine.View, n: ^Node) {
	thick :: proc(v: ^engine.View, a, b: Vec3, c: [4]u8) {
		p, q, ok := engine.view_line(v, a, b)
		if !ok { return }
		corner, d := Vec2{f32(ed.viewport.x), f32(ed.viewport.y)}, q - p
		aside := linalg_length(d) > 0.01 ? Vec2{-d.y, d.x} / linalg_length(d) : {}
		SDL.SetRenderDrawColor(engine.g.renderer, c.r, c.g, c.b, c.a)
		for k in -1 ..= 1 { line(p + corner + aside * f32(k), q + corner + aside * f32(k)) }
	}
	o := node_place3(n)
	long := g3_length(v, o)
	for axis, i in g3_axes(n) {
		c := i == (g3.active ? g3.axis : g3.hover) ? [4]u8{255, 245, 120, 255} : AXIS_COLORS[i]
		if ed.tool == .Rotate {
			a, b := ring_basis(axis)
			for k in 0 ..< 48 { thick(v, ring_point(o, a, b, long, k), ring_point(o, a, b, long, k + 1), c) }
			continue
		}
		thick(v, o, o + axis * long, c)
		if tip, ok := engine.view_point(v, o + axis * long); ok {
			s: f32 = ed.tool == .Scale ? 5 : 4
			SDL.RenderFillRectF(engine.g.renderer, &SDL.FRect{tip.x + f32(ed.viewport.x) - s, tip.y + f32(ed.viewport.y) - s, s * 2, s * 2})
		}
	}
}

// Called in each frame. true = the mouse is for the handles.
g3_input :: proc(v: ^engine.View, at: Vec2, over_vp, left, pressed: bool) -> bool {
	n := ed.selected
	able := n != nil && !n.freed && engine.is_3d(n) && g3_active_tool()
	if g3.active {
		ed.cursor = .SizeAll
		if left && able && n == grip.chosen.node { g3_update(v, at) } else { g3_end() }
		return true
	}
	g3.hover = able && over_vp && !n.locked ? g3_hit(v, n, at) : -1
	if g3.hover < 0 { return false }
	ed.cursor = .SizeAll
	if pressed { g3_begin(v, n, g3.hover, at) }
	return g3.active
}

// NUVIA_EDITOR_G3TEST=1: drags the three handles of each tool and says what has changed.
g3_selftest :: proc() {
	find :: proc(n: ^Node) -> ^Node {
		if n.kind == .Mesh3D { return n }
		for c in n.children { if m := find(c); m != nil { return m } }
		return nil
	}
	n := find(scene_root())
	if n == nil { fmt.println("G3TEST: no Mesh3D"); return }
	ed.selected = n
	v := view3()
	for tool in ([]Tool{.Move, .Rotate, .Scale}) {
		ed.tool = tool
		for axis in 0 ..< 3 {
			o := node_place3(n)
			way := g3_axes(n)[axis]
			a, _ := ring_basis(way)
			at, ok := engine.view_point(&v, o + (tool == .Rotate ? a * RING : way) * g3_length(&v, o))
			if !ok { continue }
			place, turn, scale := n.pos3, n.rot3, n.scale3
			hit := g3_hit(&v, n, at)
			g3_begin(&v, n, axis, at)
			g3_update(&v, at + {30, -20})
			fmt.println(tool, "axis", axis, "hit", hit, "pos", n.pos3 - place, "rot", n.rot3 - turn, "scale", n.scale3 - scale)
			n.pos3, n.rot3, n.scale3 = place, turn, scale
			g3.active, ed.drag = false, .None
			grip_drop()
		}
	}
}
