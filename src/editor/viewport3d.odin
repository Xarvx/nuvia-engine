package editor

import "core:math"
import SDL "vendor:sdl2"
import "../engine"

// 3D view of the Scene tab: shown when the scene contains 3D nodes. Right-drag = orbit, middle-drag = pan,
// wheel = zoom, click = select (rays against mesh boxes), F = re-centre on the selection.

Vec3 :: [3]f32

scene_is_3d :: proc(n: ^Node) -> bool {
	if n == nil { return false }
	if engine.is_3d(n) { return true }
	for c in n.children { if scene_is_3d(c) { return true } }
	return false
}

cam3_fill :: proc(c: ^Node) {
	engine.node_init_defaults(c, .Camera3D)
	y, p := ed.cam3_yaw * engine.DEG, ed.cam3_pitch * engine.DEG
	c.pos3 = ed.cam3_target + Vec3{math.sin(y) * math.cos(p), math.sin(p), math.cos(y) * math.cos(p)} * ed.cam3_dist
	c.rot3 = engine.look_rotation(c.pos3, ed.cam3_target, {0, 1, 0})
}

cam3_reset :: proc() {
	ed.cam3_yaw, ed.cam3_pitch, ed.cam3_dist, ed.cam3_target = 30, 25, 12, {0, 1, 0}
}

viewport3d_input :: proc(over_vp: bool, mx, my: i32) {
	@(static) prev: [2]i32
	@(static) prev_left: bool
	buttons := mouse_state(nil, nil)
	left := buttons & u32(SDL.BUTTON_LMASK) != 0
	orbit := buttons & u32(SDL.BUTTON_RMASK) != 0
	pan := buttons & u32(SDL.BUTTON_MMASK) != 0
	shift := .LSHIFT in SDL.GetModState()
	if ed.tool == .Hand && left { if shift { pan = true } else { orbit = true } } // Hand: left-drag navigates only
	if ed.tool == .Hand && over_vp { ed.cursor = .Hand }
	if ed.drag == .Marquee {
		if left { ed.marq_b = {mx, my} } else { marquee_finish_3d(); ed.drag = .None }
		prev, prev_left = {mx, my}, left
		return
	}
	if g3_input(over_vp, mx, my, left, left && !prev_left) { prev = {mx, my}; prev_left = left; return }
	dx, dy := f32(mx - prev.x), f32(my - prev.y)
	if over_vp && ed.drag == .None {
		if orbit || pan { ed.cam3_moving_until = SDL.GetTicks64() + 250 }
		if orbit {
			ed.cam3_yaw -= dx * 0.4
			ed.cam3_pitch = clamp(ed.cam3_pitch + dy * 0.4, -89, 89)
		} else if pan {
			c: Node; cam3_fill(&c)
			m := engine.node_global_matrix3(&c)
			k := ed.cam3_dist * 0.0016
			ed.cam3_target += (-engine.mat_col(m, 0) * dx + engine.mat_col(m, 1) * dy) * k
		} else if left && !prev_left && ed.tool != .Hand {
			c: Node; cam3_fill(&c)
			vp := ed.viewport
			o, d := engine.camera_ray(&c, f32(vp.w), f32(vp.h), f32(mx - vp.x), f32(my - vp.y))
			hit := pick_level(pick3d(scene_root(), &c, o, d, f32(vp.w), f32(vp.h), f32(mx - vp.x), f32(my - vp.y)), view_pressed_twice(mx, my))
			if hit == nil { marquee_begin(mx, my, ed.click_ctrl || ed.click_shift) } else if ed.click_ctrl || ed.click_shift { sel_click(hit, ed.click_ctrl, false) } else {
				if !in_multi(hit) { clear(&sel_multi) }
				ed.selected = hit
			}
		}
	}
	prev = {mx, my}
	prev_left = left
}

// What there is under the pointer: the node a click would choose, and the place: on it, on the ground, or in front of the camera.
view3d_at :: proc(mx, my: i32) -> (under: ^Node, place: Vec3) {
	cam: Node; cam3_fill(&cam)
	vp := ed.viewport
	w, h, x, y := f32(vp.w), f32(vp.h), f32(mx - vp.x), f32(my - vp.y)
	o, d := engine.camera_ray(&cam, w, h, x, y)
	under = pick3d(scene_root(), &cam, o, d, w, h, x, y)
	t := ed.cam3_dist
	if under != nil && under.kind == .Mesh3D { t = engine.ray_hit_mesh(under, o, d) } else if d.y != 0 && -o.y / d.y > 0 && -o.y / d.y < 500 { t = -o.y / d.y }
	place = o + d * t
	for &c in place { c = math.round(c * 100) / 100 }
	return pick_level(under, false), place
}

pick3d :: proc(root: ^Node, cam: ^Node, o, d: Vec3, w, h, px, py: f32) -> ^Node {
	best: ^Node
	best_t: f32 = 1e9
	walk :: proc(n: ^Node, cam: ^Node, o, d: Vec3, w, h, px, py: f32, best: ^^Node, best_t: ^f32) {
		if !n.visible || (n.locked && n.scene_path != "") { return } // see pick
		if !n.locked && engine.is_3d(n) {
			if n.kind == .Mesh3D {
				if t := engine.ray_hit_mesh(n, o, d); t >= 0 && t < best_t^ { best^, best_t^ = n, t }
			} else if n.kind != .Node3D || len(n.children) == 0 {
				p := engine.mat_col(engine.node_global_matrix3(n), 3)
				if sp, ok := engine.project_point(cam, w, h, p); ok {
					if abs(sp.x - px) < 14 && abs(sp.y - py) < 14 {
						t := engine.vlen(p - o)
						if t < best_t^ { best^, best_t^ = n, t }
					}
				}
			}
		}
		for c in n.children { walk(c, cam, o, d, w, h, px, py, best, best_t) }
	}
	if root != nil { walk(root, cam, o, d, w, h, px, py, &best, &best_t) }
	return best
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

draw_viewport3d :: proc() {
	r := engine.g.renderer
	vp := SDL.Rect{ed.viewport.x, ed.viewport.y, ed.viewport.w, ed.viewport.h}
	SDL.SetRenderDrawColor(r, 36, 38, 46, 255)
	SDL.RenderFillRect(r, &vp)
	SDL.RenderSetClipRect(r, &vp)
	cam: Node; cam3_fill(&cam)
	anim3_preview()
	// While the camera is moving the scene is drawn at a lower resolution (the software rasteriser's cost is per pixel):
	// navigation stays fluid and the full quality returns a moment after it stops.
	scale := max(engine.g.render_scale, 0.5)
	if SDL.GetTicks64() < ed.cam3_moving_until { scale = min(scale, 0.3) }
	engine.render_3d(&cam, &vp, int(vp.w), int(vp.h), scale)

	w, h := f32(vp.w), f32(vp.h)
	seg :: proc(cam: ^Node, vp: SDL.Rect, w, h: f32, a, b: Vec3, col: [4]u8, dy: f32 = 0) {
		pa, pb, ok := engine.project_segment(cam, w, h, a, b)
		if !ok { return }
		SDL.SetRenderDrawColor(engine.g.renderer, col.r, col.g, col.b, col.a)
		SDL.RenderDrawLineF(engine.g.renderer, pa.x + f32(vp.x), pa.y + f32(vp.y) + dy, pb.x + f32(vp.x), pb.y + f32(vp.y) + dy)
	}
	// ground grid: thin lines every unit, stronger every 5, bold coloured X / Z axes; lines are cut into pieces
	// whose opacity fades with distance from the origin so the far end melts into the background
	SDL.SetRenderDrawBlendMode(r, .BLEND)
	EXT :: 24
	PIECES :: 8
	fade_line :: proc(cam: ^Node, vp: SDL.Rect, w, h: f32, a, b: Vec3, col: [4]u8, seg: proc(cam: ^Node, vp: SDL.Rect, w, h: f32, a, b: Vec3, col: [4]u8, dy: f32)) {
		for k in 0 ..< PIECES {
			p0 := a + (b - a) * (f32(k) / PIECES)
			p1 := a + (b - a) * (f32(k + 1) / PIECES)
			mid := (p0 + p1) * 0.5
			fade := clamp(1 - math.sqrt(mid.x * mid.x + mid.z * mid.z) / EXT, 0, 1)
			c := col
			c.a = u8(f32(col.a) * (0.25 + 0.75 * fade))
			seg(cam, vp, w, h, p0, p1, {18, 22, 40, u8(f32(c.a) * 0.7)}, 1) // dark edge so the line reads on light floors too
			seg(cam, vp, w, h, p0, p1, c, 0)
		}
	}
	for i in -EXT ..= EXT {
		f := f32(i)
		if i == 0 { continue }
		col := [4]u8{190, 200, 225, 70}
		if i % 5 == 0 { col = {210, 220, 245, 135} }
		fade_line(&cam, vp, w, h, {f, 0, -EXT}, {f, 0, EXT}, col, seg)
		fade_line(&cam, vp, w, h, {-EXT, 0, f}, {EXT, 0, f}, col, seg)
	}
	for o in ([?]f32{-0.02, 0, 0.02}) { // 3 parallel lines = a bold axis
		fade_line(&cam, vp, w, h, {-EXT, 0, o}, {EXT, 0, o}, {255, 96, 96, 235}, seg)
		fade_line(&cam, vp, w, h, {o, 0, -EXT}, {o, 0, EXT}, {96, 150, 255, 235}, seg)
	}

	if sel := ed.selected; sel != nil && engine.is_3d(sel) {
		gm := engine.node_global_matrix3(sel)
		o := engine.mat_col(gm, 3)
		if sel.kind == .Mesh3D || sel.kind == .Zone3D {
			for i in 0 ..< 8 {
				for bit in ([]int{1, 2, 4}) {
					if i & bit == 0 { seg(&cam, vp, w, h, engine.node_box_corner(sel, gm, i), engine.node_box_corner(sel, gm, i | bit), {255, 190, 90, 255}) }
				}
			}
		}
		ax := engine.vnorm(engine.mat_col(gm, 0)); ay := engine.vnorm(engine.mat_col(gm, 1)); az := engine.vnorm(engine.mat_col(gm, 2))
		if g3_active_tool() { draw_gizmo3d(&cam, vp, w, h, sel) } else {
		// local axes
		seg(&cam, vp, w, h, o, o + ax, {255, 90, 90, 255})
		seg(&cam, vp, w, h, o, o + ay, {110, 230, 110, 255})
		seg(&cam, vp, w, h, o, o + az, {100, 150, 255, 255})
		}
		if sel.kind == .Camera3D || sel.kind == .Sun3D { // where it looks
			seg(&cam, vp, w, h, o, o - az * 2.5, {255, 230, 120, 255})
		}
	}
	if sel := ed.selected; sel != nil && sel.kind == .Lamp3D { // how far it reaches
		o := engine.mat_col(engine.node_global_matrix3(sel), 3)
		STEPS :: 40
		for plane in 0 ..< 3 {
			at :: proc(o: Vec3, r: f32, plane, i: int) -> Vec3 {
				a := f32(i) / STEPS * 2 * math.PI
				p: Vec3
				p[plane], p[(plane + 1) % 3] = math.cos(a) * r, math.sin(a) * r
				return o + p
			}
			for i in 0 ..< STEPS { seg(&cam, vp, w, h, at(o, sel.radius, plane, i), at(o, sel.radius, plane, i + 1), {255, 190, 90, 130}) }
		}
	}
	// every camera / sun / lamp gets a small marker so they can be found in an empty-looking scene
	if root := scene_root(); root != nil { draw_markers3d(root, &cam, vp, w, h) }
	SDL.RenderSetClipRect(r, nil)
}

// Joint3D: a cross, lines to the bodies it ties, and its axis (hinge: y, slider: x).
draw_joint3d :: proc(n: ^Node, cam: ^Node, vp: SDL.Rect, w, h: f32) {
	r := engine.g.renderer
	seg :: proc(cam: ^Node, vp: SDL.Rect, w, h: f32, a, b: Vec3) {
		if pa, pb, ok := engine.project_segment(cam, w, h, a, b); ok { SDL.RenderDrawLineF(engine.g.renderer, pa.x + f32(vp.x), pa.y + f32(vp.y), pb.x + f32(vp.x), pb.y + f32(vp.y)) }
	}
	alpha: u8 = n == ed.selected ? 255 : 150
	gm := engine.node_global_matrix3(n)
	o := engine.mat_col(gm, 3)
	SDL.SetRenderDrawColor(r, 255, 200, 90, alpha)
	for path in ([2]string{n.joint.a, n.joint.b}) {
		if path == "" { continue }
		if t := engine.node_get(n, path); t != nil && t != n { seg(cam, vp, w, h, o, engine.mat_col(engine.node_global_matrix3(t), 3)) }
	}
	if sp, ok := engine.project_point(cam, w, h, o); ok {
		x, y := sp.x + f32(vp.x), sp.y + f32(vp.y)
		SDL.RenderDrawLineF(r, x - 6, y, x + 6, y)
		SDL.RenderDrawLineF(r, x, y - 6, x, y + 6)
	}
	if n.joint.type == .Pin || n.joint.type == .Slider {
		axis := engine.vnorm(engine.mat_col(gm, n.joint.type == .Pin ? 1 : 0)) * 0.6
		SDL.SetRenderDrawColor(r, 120, 230, 255, alpha)
		seg(cam, vp, w, h, o - axis, o + axis)
	}
}

draw_markers3d :: proc(n: ^Node, cam: ^Node, vp: SDL.Rect, w, h: f32) {
	if !n.visible { return }
	if n.kind == .Joint3D { draw_joint3d(n, cam, vp, w, h) }
	if (n.kind == .Camera3D || n.kind == .Sun3D || n.kind == .Lamp3D) && n != ed.selected {
		gm := engine.node_global_matrix3(n)
		o := engine.mat_col(gm, 3)
		if sp, ok := engine.project_point(cam, w, h, o); ok {
			c := n.kind == .Camera3D ? [4]u8{190, 160, 255, 255} : n.kind == .Lamp3D ? [4]u8{255, 170, 90, 255} : [4]u8{255, 220, 120, 255}
			SDL.SetRenderDrawColor(engine.g.renderer, c.r, c.g, c.b, c.a)
			x, y := sp.x + f32(vp.x), sp.y + f32(vp.y)
			SDL.RenderDrawLineF(engine.g.renderer, x - 6, y, x + 6, y)
			SDL.RenderDrawLineF(engine.g.renderer, x, y - 6, x, y + 6)
			if n.kind == .Lamp3D { // rays all around
				for d in ([4]Vec2{{5, 5}, {-5, 5}, {5, -5}, {-5, -5}}) { SDL.RenderDrawLineF(engine.g.renderer, x, y, x + d.x, y + d.y) }
				for ch in n.children { draw_markers3d(ch, cam, vp, w, h) }
				return
			}
			f := -engine.vnorm(engine.mat_col(gm, 2))
			if p2, ok2 := engine.project_point(cam, w, h, o + f * 1.5); ok2 {
				SDL.RenderDrawLineF(engine.g.renderer, x, y, p2.x + f32(vp.x), p2.y + f32(vp.y))
			}
		}
	}
	for c in n.children { draw_markers3d(c, cam, vp, w, h) }
}
