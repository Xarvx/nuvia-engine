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
	buttons := SDL.GetMouseState(nil, nil)
	left := buttons & u32(SDL.BUTTON_LMASK) != 0
	orbit := buttons & u32(SDL.BUTTON_RMASK) != 0
	pan := buttons & u32(SDL.BUTTON_MMASK) != 0
	shift := .LSHIFT in SDL.GetModState()
	if ed.tool == .Hand && left { if shift { pan = true } else { orbit = true } } // Hand: left-drag navigates only
	if ed.tool == .Hand && over_vp { ed.cursor = .Hand }
	if g3_input(over_vp, mx, my, left, left && !prev_left) { prev = {mx, my}; prev_left = left; return }
	dx, dy := f32(mx - prev.x), f32(my - prev.y)
	if over_vp && ed.drag == .None {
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
			ed.selected = pick3d(scene_root(), &c, o, d, f32(vp.w), f32(vp.h), f32(mx - vp.x), f32(my - vp.y))
		}
	}
	prev = {mx, my}
	prev_left = left
}

pick3d :: proc(root: ^Node, cam: ^Node, o, d: Vec3, w, h, px, py: f32) -> ^Node {
	best: ^Node
	best_t: f32 = 1e9
	walk :: proc(n: ^Node, cam: ^Node, o, d: Vec3, w, h, px, py: f32, best: ^^Node, best_t: ^f32) {
		if n.visible && engine.is_3d(n) {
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
	walk(root, cam, o, d, w, h, px, py, &best, &best_t)
	return best
}

draw_viewport3d :: proc() {
	r := engine.g.renderer
	vp := SDL.Rect{ed.viewport.x, ed.viewport.y, ed.viewport.w, ed.viewport.h}
	SDL.SetRenderDrawColor(r, 36, 38, 46, 255)
	SDL.RenderFillRect(r, &vp)
	SDL.RenderSetClipRect(r, &vp)
	cam: Node; cam3_fill(&cam)
	engine.render_3d(&cam, &vp, int(vp.w), int(vp.h), max(engine.g.render_scale, 0.5))

	w, h := f32(vp.w), f32(vp.h)
	seg :: proc(cam: ^Node, vp: SDL.Rect, w, h: f32, a, b: Vec3, col: [4]u8) {
		pa, pb, ok := engine.project_segment(cam, w, h, a, b)
		if !ok { return }
		SDL.SetRenderDrawColor(engine.g.renderer, col.r, col.g, col.b, col.a)
		SDL.RenderDrawLineF(engine.g.renderer, pa.x + f32(vp.x), pa.y + f32(vp.y), pb.x + f32(vp.x), pb.y + f32(vp.y))
	}
	// ground grid (faint) with coloured X / Z axes
	for i in -10 ..= 10 {
		f := f32(i)
		col := [4]u8{255, 255, 255, 28}
		seg(&cam, vp, w, h, {f, 0, -10}, {f, 0, 10}, i == 0 ? [4]u8{90, 140, 255, 150} : col)
		seg(&cam, vp, w, h, {-10, 0, f}, {10, 0, f}, i == 0 ? [4]u8{255, 90, 90, 150} : col)
	}
	SDL.SetRenderDrawBlendMode(r, .BLEND)

	if sel := ed.selected; sel != nil && engine.is_3d(sel) {
		gm := engine.node_global_matrix3(sel)
		o := engine.mat_col(gm, 3)
		if sel.kind == .Mesh3D || sel.kind == .Zone3D {
			cx, cy, cz := engine.mat_col(gm, 0) * sel.size3.x * 0.5, engine.mat_col(gm, 1) * sel.size3.y * 0.5, engine.mat_col(gm, 2) * sel.size3.z * 0.5
			corner :: proc(o, cx, cy, cz: Vec3, i: int) -> Vec3 {
				return o + cx * ((i & 1) != 0 ? 1 : -1) + cy * ((i & 2) != 0 ? 1 : -1) + cz * ((i & 4) != 0 ? 1 : -1)
			}
			for i in 0 ..< 8 {
				for bit in ([]int{1, 2, 4}) {
					if i & bit == 0 { seg(&cam, vp, w, h, corner(o, cx, cy, cz, i), corner(o, cx, cy, cz, i | bit), {255, 190, 90, 255}) }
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
	// every camera / sun gets a small marker so they can be found in an empty-looking scene
	if root := scene_root(); root != nil { draw_markers3d(root, &cam, vp, w, h) }
	SDL.RenderSetClipRect(r, nil)
}

draw_markers3d :: proc(n: ^Node, cam: ^Node, vp: SDL.Rect, w, h: f32) {
	if n.visible && (n.kind == .Camera3D || n.kind == .Sun3D) && n != ed.selected {
		gm := engine.node_global_matrix3(n)
		o := engine.mat_col(gm, 3)
		if sp, ok := engine.project_point(cam, w, h, o); ok {
			c := n.kind == .Camera3D ? [4]u8{190, 160, 255, 255} : [4]u8{255, 220, 120, 255}
			SDL.SetRenderDrawColor(engine.g.renderer, c.r, c.g, c.b, c.a)
			x, y := sp.x + f32(vp.x), sp.y + f32(vp.y)
			SDL.RenderDrawLineF(engine.g.renderer, x - 6, y, x + 6, y)
			SDL.RenderDrawLineF(engine.g.renderer, x, y - 6, x, y + 6)
			f := -engine.vnorm(engine.mat_col(gm, 2))
			if p2, ok2 := engine.project_point(cam, w, h, o + f * 1.5); ok2 {
				SDL.RenderDrawLineF(engine.g.renderer, x, y, p2.x + f32(vp.x), p2.y + f32(vp.y))
			}
		}
	}
	for c in n.children { draw_markers3d(c, cam, vp, w, h) }
}
