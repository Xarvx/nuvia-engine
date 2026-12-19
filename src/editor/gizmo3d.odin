package editor

import "core:fmt"
import "core:math"
import SDL "vendor:sdl2"
import "../engine"
import ks "../kscript"

// 3D gizmos for the selected node: Move (world axes), Rotate (rings around the world axes), Scale (local axes).
// Constant size on screen, generous grab area, the axis under the pointer lights up.

G3 :: struct {
	hover:   int, // -1 none, else axis 0..2
	active:  bool,
	axis:    int,
	t0:      f32, // line parameter / ring angle where the drag started
	len:     f32,
	origin0: Vec3,
	scale0:  Vec3,
	basis0:  [3]Vec3, // normalised global columns when the drag started
}

g3 := G3{hover = -1}

AXIS_COLORS := [3][4]u8{{235, 90, 90, 255}, {100, 220, 120, 255}, {100, 150, 255, 255}}

g3_axes :: proc(sel: ^Node) -> [3]Vec3 {
	if ed.tool == .Scale {
		gm := engine.node_global_matrix3(sel)
		return {engine.vnorm(engine.mat_col(gm, 0)), engine.vnorm(engine.mat_col(gm, 1)), engine.vnorm(engine.mat_col(gm, 2))}
	}
	return {{1, 0, 0}, {0, 1, 0}, {0, 0, 1}}
}

g3_active_tool :: proc() -> bool { return ed.tool == .Move || ed.tool == .Rotate || ed.tool == .Scale }

g3_origin :: proc(sel: ^Node) -> Vec3 { return engine.mat_col(engine.node_global_matrix3(sel), 3) }

g3_length :: proc(cam: ^Node, o: Vec3) -> f32 {
	return max(engine.vlen(o - engine.mat_col(engine.node_global_matrix3(cam), 3)) * 0.17, 0.05)
}

ring_basis :: proc(axis: Vec3) -> (u, v: Vec3) {
	ref := abs(axis.y) < 0.9 ? Vec3{0, 1, 0} : Vec3{1, 0, 0}
	u = engine.vnorm(engine.vcross(axis, ref))
	v = engine.vcross(axis, u)
	return
}

// Parameter along the line (o + s * a) of the point closest to the ray (ro + u * d).
line_param :: proc(ro, d, o, a: Vec3) -> (s: f32, ok: bool) {
	w0 := o - ro
	b := engine.vdot(a, d)
	c := engine.vdot(a, w0)
	f := engine.vdot(d, w0)
	den := 1 - b * b
	if abs(den) < 1e-4 { return 0, false }
	return (b * f - c) / den, true
}

plane_angle :: proc(ro, d, o, axis: Vec3) -> (ang: f32, ok: bool) {
	dn := engine.vdot(d, axis)
	if abs(dn) < 1e-4 { return 0, false }
	t := engine.vdot(o - ro, axis) / dn
	q := ro + d * t - o
	u, v := ring_basis(axis)
	return math.atan2(engine.vdot(q, v), engine.vdot(q, u)), true
}

// Which axis handle is under the pointer (px, py are relative to the viewport). -1 = none.
g3_hit :: proc(cam: ^Node, w, h: f32, sel: ^Node, px, py: f32) -> int {
	o := g3_origin(sel)
	L := g3_length(cam, o)
	axes := g3_axes(sel)
	m := Vec2{px, py}
	best, best_d := -1, f32(11)
	for i in 0 ..< 3 {
		d: f32 = 1e9
		if ed.tool == .Rotate {
			u, v := ring_basis(axes[i])
			prev, pok := engine.project_point(cam, w, h, o + u * L * 0.85)
			for k in 1 ..= 48 {
				a := f32(k) / 48 * 2 * math.PI
				p, ok := engine.project_point(cam, w, h, o + (u * math.cos(a) + v * math.sin(a)) * L * 0.85)
				if ok && pok { d = min(d, dist_to_segment(m, prev, p)) }
				prev, pok = p, ok
			}
		} else {
			a, b, ok := engine.project_segment(cam, w, h, o, o + axes[i] * L)
			if ok { d = dist_to_segment(m, a, b) }
		}
		if d < best_d { best, best_d = i, d }
	}
	return best
}

g3_begin :: proc(cam: ^Node, w, h: f32, sel: ^Node, axis: int, px, py: f32) {
	ro, rd := engine.camera_ray(cam, w, h, px, py)
	o := g3_origin(sel)
	axes := g3_axes(sel)
	g3.axis, g3.origin0, g3.scale0, g3.len = axis, o, sel.scale3, g3_length(cam, o)
	gm := engine.node_global_matrix3(sel)
	for i in 0 ..< 3 { g3.basis0[i] = engine.vnorm(engine.mat_col(gm, i)) }
	ok := false
	if ed.tool == .Rotate { g3.t0, ok = plane_angle(ro, rd, o, axes[axis]) } else { g3.t0, ok = line_param(ro, rd, o, axes[axis]) }
	g3.active = ok
	if ok { ed.drag = .Move }
}

g3_update :: proc(cam: ^Node, w, h: f32, sel: ^Node, px, py: f32) {
	ro, rd := engine.camera_ray(cam, w, h, px, py)
	axes := g3_axes(sel)
	a := axes[g3.axis]
	ctrl := .LCTRL in SDL.GetModState()
	shift := .LSHIFT in SDL.GetModState()
	switch ed.tool {
	case .Move:
		t, ok := line_param(ro, rd, g3.origin0, a)
		if !ok { return }
		d := t - g3.t0
		if ctrl { d = math.round(d / 0.5) * 0.5 }
		engine.node_set_prop(&sel.native, "global_position", ks.Vec3(g3.origin0 + a * d))
		mark_changed()
	case .Rotate:
		ang, ok := plane_angle(ro, rd, g3.origin0, a)
		if !ok { return }
		th := ang - g3.t0
		if shift { step := f32(math.PI / 12); th = math.round(th / step) * step }
		cs, sn := math.cos(th), math.sin(th)
		rot :: proc(c, n: Vec3, cs, sn: f32) -> Vec3 {
			return c * cs + engine.vcross(n, c) * sn + n * (engine.vdot(n, c) * (1 - cs))
		}
		cols: [3]Vec3
		for i in 0 ..< 3 { cols[i] = rot(g3.basis0[i], a, cs, sn) }
		if sel.parent != nil && engine.is_3d(sel.parent) { // into the parent's frame
			pm := engine.node_global_matrix3(sel.parent)
			pc := [3]Vec3{engine.vnorm(engine.mat_col(pm, 0)), engine.vnorm(engine.mat_col(pm, 1)), engine.vnorm(engine.mat_col(pm, 2))}
			for i in 0 ..< 3 { c := cols[i]; cols[i] = {engine.vdot(pc[0], c), engine.vdot(pc[1], c), engine.vdot(pc[2], c)} }
		}
		sel.rot3 = engine.euler_from_basis(cols[0], cols[1], cols[2])
		mark_changed()
	case .Scale:
		t, ok := line_param(ro, rd, g3.origin0, a)
		if !ok { return }
		f := 1 + (t - g3.t0) / g3.len
		s := max(g3.scale0[g3.axis] * f, 0.01)
		if ctrl { s = max(math.round(s / 0.1) * 0.1, 0.1) }
		sel.scale3 = g3.scale0
		sel.scale3[g3.axis] = s
		mark_changed()
	case .Hand, .Paint:
	}
}

g3_end :: proc(sel: ^Node) {
	g3.active = false
	ed.drag = .None
	names := [3]string{"X", "Y", "Z"}
	#partial switch ed.tool {
	case .Move:   log_event(.Move, "Moved %s along %s to (%.2f, %.2f, %.2f)", node_label(sel), names[g3.axis], sel.pos3.x, sel.pos3.y, sel.pos3.z)
	case .Rotate: log_event(.Change, "Rotated %s around %s to (%.1f, %.1f, %.1f) deg", node_label(sel), names[g3.axis], sel.rot3.x, sel.rot3.y, sel.rot3.z)
	case .Scale:  log_event(.Change, "Scaled %s along %s to (%.2f, %.2f, %.2f)", node_label(sel), names[g3.axis], sel.scale3.x, sel.scale3.y, sel.scale3.z)
	}
}

// Screen-space helpers: thick segments (3 px) with the viewport offset applied.
g3_seg :: proc(cam: ^Node, vp: SDL.Rect, w, h: f32, a, b: Vec3, col: [4]u8) {
	pa, pb, ok := engine.project_segment(cam, w, h, a, b)
	if !ok { return }
	r := engine.g.renderer
	SDL.SetRenderDrawColor(r, col.r, col.g, col.b, col.a)
	d := pb - pa
	l := math.sqrt(d.x * d.x + d.y * d.y)
	n := l > 0.01 ? Vec2{-d.y, d.x} / l : Vec2{}
	for k in -1 ..= 1 {
		o := n * f32(k)
		SDL.RenderDrawLineF(r, pa.x + o.x + f32(vp.x), pa.y + o.y + f32(vp.y), pb.x + o.x + f32(vp.x), pb.y + o.y + f32(vp.y))
	}
}

draw_gizmo3d :: proc(cam: ^Node, vp: SDL.Rect, w, h: f32, sel: ^Node) {
	if !g3_active_tool() { return }
	o := g3_origin(sel)
	L := g3_length(cam, o)
	axes := g3_axes(sel)
	hov := g3.active ? g3.axis : g3.hover
	r := engine.g.renderer
	for i in 0 ..< 3 {
		col := i == hov ? [4]u8{255, 245, 120, 255} : AXIS_COLORS[i]
		if ed.tool == .Rotate {
			u, v := ring_basis(axes[i])
			prev := o + u * L * 0.85
			for k in 1 ..= 48 {
				a := f32(k) / 48 * 2 * math.PI
				p := o + (u * math.cos(a) + v * math.sin(a)) * L * 0.85
				g3_seg(cam, vp, w, h, prev, p, col)
				prev = p
			}
			continue
		}
		tip := o + axes[i] * L
		g3_seg(cam, vp, w, h, o, tip, col)
		if sp, ok := engine.project_point(cam, w, h, tip); ok {
			s: f32 = ed.tool == .Scale ? 5 : 4
			SDL.RenderFillRectF(r, &SDL.FRect{sp.x + f32(vp.x) - s, sp.y + f32(vp.y) - s, s * 2, s * 2})
		}
	}
}

// Called each frame from viewport3d_input. Returns true while the gizmo owns the mouse.
g3_input :: proc(over_vp: bool, mx, my: i32, left, left_pressed: bool) -> bool {
	sel := ed.selected
	if sel == nil || sel.freed || !engine.is_3d(sel) || !g3_active_tool() { g3.hover = -1; if g3.active { g3.active = false; ed.drag = .None }; return false }
	cam: Node; cam3_fill(&cam)
	vp := ed.viewport
	w, h := f32(vp.w), f32(vp.h)
	px, py := f32(mx - vp.x), f32(my - vp.y)
	if g3.active {
		ed.cursor = .SizeAll
		if left { g3_update(&cam, w, h, sel, px, py) } else { g3_end(sel) }
		return true
	}
	g3.hover = over_vp ? g3_hit(&cam, w, h, sel, px, py) : -1
	if g3.hover >= 0 {
		ed.cursor = .SizeAll
		if left_pressed { g3_begin(&cam, w, h, sel, g3.hover, px, py); return g3.active }
	}
	return false
}

// NUVIA_EDITOR_G3TEST=1: drags every tool's X/Y/Z handle with synthetic pixels and prints what changed.
g3_selftest :: proc() {
	first: ^Node
	find :: proc(n: ^Node, out: ^^Node) {
		if out^ == nil && n.kind == .Mesh3D { out^ = n }
		for c in n.children { find(c, out) }
	}
	find(scene_root(), &first)
	if first == nil { fmt.println("G3TEST: no Mesh3D"); return }
	ed.selected = first
	cam: Node; cam3_fill(&cam)
	vp := ed.viewport
	w, h := f32(vp.w), f32(vp.h)
	for tool in ([]Tool{.Move, .Rotate, .Scale}) {
		ed.tool = tool
		for axis in 0 ..< 3 {
			o := g3_origin(first)
			L := g3_length(&cam, o)
			axes := g3_axes(first)
			target := o + axes[axis] * L * (tool == .Rotate ? 0.0 : 1.0)
			if tool == .Rotate { u, _ := ring_basis(axes[axis]); target = o + u * L * 0.85 }
			p, ok := engine.project_point(&cam, w, h, target)
			if !ok { continue }
			hit := g3_hit(&cam, w, h, first, p.x, p.y)
			before_p, before_r, before_s := first.pos3, first.rot3, first.scale3
			g3_begin(&cam, w, h, first, axis, p.x, p.y)
			g3_update(&cam, w, h, first, p.x + 30, p.y - 20)
			fmt.println(tool, "axis", axis, "hit", hit, "pos", first.pos3 - before_p, "rot", first.rot3 - before_r, "scale", first.scale3 - before_s)
			first.pos3, first.rot3, first.scale3 = before_p, before_r, before_s
			g3.active = false
			ed.drag = .None
		}
	}
}
