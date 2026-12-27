package editor

import "core:fmt"
import "core:math"
import SDL "vendor:sdl2"
import "../engine"
import ks "../kscript"

sdl_ticks :: proc() -> u64 { return SDL.GetTicks64() }

vp_center :: proc() -> Vec2 {
	return {f32(ed.viewport.x) + f32(ed.viewport.w) * 0.5, f32(ed.viewport.y) + f32(ed.viewport.h) * 0.5}
}

world_to_screen :: proc(p: Vec2) -> Vec2 { return (p - ed.cam_pos) * ed.cam_zoom + vp_center() }
screen_to_world :: proc(p: Vec2) -> Vec2 { return (p - vp_center()) / ed.cam_zoom + ed.cam_pos }

view_transform :: proc() -> engine.Transform2D {
	z := ed.cam_zoom
	return engine.Transform2D{x = {z, 0}, y = {0, z}, o = vp_center() - ed.cam_pos * z}
}

zoom_at :: proc(screen: Vec2, factor: f32) {
	before := screen_to_world(screen)
	ed.cam_zoom = clamp(ed.cam_zoom * factor, 0.05, 32)
	ed.cam_pos = before - (screen - vp_center()) / ed.cam_zoom
}

transform_inverse :: engine.transform_inverse

// Local-space rectangle of a node. `area` is false for nodes drawn only as a marker.
node_bounds :: proc(n: ^Node) -> (off, size: Vec2, area: bool) {
	#partial switch n.kind {
	case .ColorRect:
		return {}, n.size, n.size.x > 0 && n.size.y > 0
	case .Sprite2D:
		s := n.size
		if s == {} { s = n.texture != nil ? n.texture.size : Vec2{32, 32} }
		return n.centered ? -s * 0.5 : Vec2{}, s, true
	case .TileMap:
		lo, hi, ok := engine.tm_bounds(n)
		if !ok { return {}, {}, false }
		ts := n.tile_size
		return Vec2{f32(lo.x), f32(lo.y)} * ts, Vec2{f32(hi.x - lo.x + 1), f32(hi.y - lo.y + 1)} * ts, true
	case .AnimatedSprite2D:
		s := engine.sprite_cell_size(n)
		return n.centered ? -s * 0.5 : Vec2{}, s, true
	case .Walker2D: // standing on its origin
		h := max(n.height, n.radius * 2)
		return {-n.radius, -h}, {n.radius * 2, h}, true
	case .Shape2D, .Zone2D:
		if n.outline == .Circle { r := engine.outline_radius(n); return {-r, -r}, {r * 2, r * 2}, true }
		c := engine.outline_corners(n)
		lo, hi := c[0], c[0]
		for p in c { lo = {min(lo.x, p.x), min(lo.y, p.y)}; hi = {max(hi.x, p.x), max(hi.y, p.y)} }
		return lo, hi - lo, true
	case .TouchButton:
		return -n.size * 0.5, n.size, true
	case .Joystick:
		return {-n.radius, -n.radius}, {n.radius * 2, n.radius * 2}, true
	case .Label:
		f := engine.get_font(n.font_path, n.font_size)
		l := engine.layout_text(f, engine.display_text(n), n.align, n.size.x)
		s := l.size
		if s.x <= 0 || s.y <= 0 { s = {40, f32(n.font_size)} }
		return {}, s, true
	}
	return {}, {}, false
}

hit_test :: proc(n: ^Node, world: Vec2) -> bool {
	t := engine.node_global_transform(n)
	local := engine.transform_xform(transform_inverse(t), world)
	if n.kind == .Shape2D || n.kind == .Zone2D { return inside_outline(n, local) }
	if n.kind == .Walker2D { local = world - t.o } // upright and unscaled, like its capsule
	off, size, area := node_bounds(n)
	if area { return local.x >= off.x && local.y >= off.y && local.x <= off.x + size.x && local.y <= off.y + size.y }
	return abs(local.x) <= 10 / ed.cam_zoom && abs(local.y) <= 10 / ed.cam_zoom
}

// The node that is on top at a place. What is hidden is not there, with all it holds; a scene that is locked, neither.
pick :: proc(n: ^Node, world: Vec2, best: ^^Node, best_z: ^int) {
	if !n.visible || (n.locked && n.scene_path != "") { return }
	if engine.is_2d(n) && !n.locked && hit_test(n, world) && n.z_index >= best_z^ { best^ = n; best_z^ = n.z_index }
	for c in n.children { pick(c, world, best, best_z) }
}

// What a click on a node chooses. When another scene brought it, the whole of that scene; from there, each double click goes one
// level deeper, down to the node itself, and a click on something else of the same level chooses that.
pick_level :: proc(hit: ^Node, deeper: bool) -> ^Node {
	if hit == nil { return nil }
	levels := make([dynamic]^Node, context.temp_allocator) // from the outside in
	for n := hit; n != nil; n = n.from { inject_at(&levels, 0, n) }
	for n, i in levels { if n == ed.selected { return levels[min(deeper ? i + 1 : i, len(levels) - 1)] } }
	if ed.selected != nil && ed.selected.from != nil { for n in levels { if n.from == ed.selected.from { return n } } }
	return levels[0]
}

// Two presses in the view, one right after the other and in the same place.
view_pressed_twice :: proc(mx, my: i32) -> (twice: bool) {
	@(static) at: [2]i32
	@(static) when_: u64
	now := SDL.GetTicks64()
	twice = now - when_ < 400 && abs(mx - at.x) < 5 && abs(my - at.y) < 5
	at, when_ = {mx, my}, twice ? 0 : now // a third one starts again
	return
}

// What there is under the pointer: the node a click would choose, and the place of the world.
view_at :: proc(mx, my: i32) -> (under: ^Node, world: Vec2) {
	world = screen_to_world({f32(mx), f32(my)})
	z := min(int)
	if root := scene_root(); root != nil { pick(root, world, &under, &z) }
	if st := snap_step(); st > 0 { world = {math.round(world.x / st) * st, math.round(world.y / st) * st} } else { world = {math.round(world.x), math.round(world.y)} }
	return pick_level(under, false), world
}

viewport_input :: proc(over_vp: bool, mx, my: i32) {
	@(static) prev_mouse: Vec2
	@(static) prev_left: bool
	ctx := &ed.ui.ctx
	buttons := mouse_state(nil, nil)
	left := buttons & u32(SDL.BUTTON_LMASK) != 0
	pan := buttons & (u32(SDL.BUTTON_MMASK) | u32(SDL.BUTTON_RMASK)) != 0
	if ed.tool == .Hand && left { pan = true }
	if left && over_vp && SDL.GetKeyboardState(nil)[SDL.Scancode.SPACE] != 0 { pan = true } // Space + drag pans, like most editors
	chip := snap_chip_rect()
	if left && !prev_left && ed.drag == .None && point_in_sdl(chip, mx, my) { // the snap chip cycles the grid step
		ed.snap_idx = (ed.snap_idx + 1) % len(SNAP_VALUES)
		prev_left = true
		return
	}
	if ed.drag == .None && point_in_sdl(chip, mx, my) { ed.cursor = .Hand; return }
	mouse := Vec2{f32(mx), f32(my)}
	world := screen_to_world(mouse)

	if ed.drag == .None && over_vp && !pan { ed.gizmo_hover = gizmo_hit(mouse) } else if ed.drag == .None { ed.gizmo_hover = .None }
	if ed.tool == .Hand { ed.gizmo_hover = .None }
	if over_vp {
		switch {
		case ed.drag == .Pan: ed.cursor = .SizeAll
		case ed.tool == .Hand: ed.cursor = .Hand
		case ed.gizmo_hover != .None || ed.drag != .None: ed.cursor = .SizeAll
		}
	}
	if ed.tool == .Paint && over_vp && left && !pan && ed.drag == .None {
		if tm := ed.selected; tm != nil && tm.kind == .TileMap {
			local := engine.transform_xform(transform_inverse(engine.node_global_transform(tm)), world)
			c := engine.tm_local_to_map(tm, local)
			id := .LSHIFT in SDL.GetModState() ? -1 : ed.paint_tile
			if engine.tm_get(tm, c.x, c.y) != id { engine.tm_set(tm, c.x, c.y, id); mark_changed() }
		}
	}
	if ed.drag == .None && over_vp {
		if pan {
			ed.drag = .Pan
		} else if left && !prev_left && ed.tool != .Paint && editable_outline(ed.selected) && outline_press(ed.selected, mouse, ed.click_ctrl) {
			// a corner or an edge of the selected polygon took the press
		} else if left && !prev_left && ed.tool != .Paint && ed.gizmo_hover != .None && ed.selected != nil && engine.is_2d(ed.selected) && !ed.selected.locked {
			sel := ed.selected
			origin := engine.node_global_transform(sel).o
			switch ed.gizmo_hover {
			case .AxisX:  ed.drag = .MoveX; ed.grab_off = origin - world
			case .AxisY:  ed.drag = .MoveY; ed.grab_off = origin - world
			case .Center: ed.drag = .Move;  ed.grab_off = origin - world
			case .Ring:
				ed.drag = .Rotate
				d := world - origin
				ed.tool_a = math.atan2(d.y, d.x)
				ed.tool_b = sel.rotation
			case .Corner:
				ed.drag = .Scale
				ed.tool_a = max(linalg_length(world - origin), 1)
				ed.tool_scale = sel.scale
			case .None:
			}
		} else if left && !prev_left && ed.tool != .Paint {
			hit: ^Node
			z := min(int)
			if root := scene_root(); root != nil { pick(root, world, &hit, &z) }
			hit = pick_level(hit, view_pressed_twice(mx, my))
			if hit == nil && over_vp {
				marquee_begin(mx, my, ed.click_ctrl || ed.click_shift)
			} else if hit != nil && (ed.click_ctrl || ed.click_shift) { // Ctrl / Shift + click adds or removes one node
				sel_click(hit, ed.click_ctrl, false)
				hit = nil
			} else {
				if !in_multi(hit) { clear(&sel_multi) }
				ed.selected = hit
			}
			if hit != nil && ed.drag == .None {
				origin := engine.node_global_transform(hit).o
				switch ed.tool {
				case .Move:
					ed.drag = .Move
					ed.grab_off = origin - world
				case .Rotate:
					ed.drag = .Rotate
					d := world - origin
					ed.tool_a = math.atan2(d.y, d.x)
					ed.tool_b = hit.rotation
				case .Scale:
					ed.drag = .Scale
					ed.tool_a = max(linalg_length(world - origin), 1)
					ed.tool_scale = hit.scale
				case .Paint, .Hand:
				}
			}
		}
	}
	switch ed.drag {
	case .Pan:
		if pan { ed.cam_pos -= (mouse - prev_mouse) / ed.cam_zoom } else { ed.drag = .None }
	case .Move, .MoveX, .MoveY:
		if left && ed.selected != nil {
			target := world + ed.grab_off
			cur0 := engine.node_global_transform(ed.selected).o
			if ed.drag == .MoveX { target.y = cur0.y } else if ed.drag == .MoveY { target.x = cur0.x }
			if st := snap_step(); st > 0 { target = {math.round(target.x / st) * st, math.round(target.y / st) * st} }
			cur := engine.node_global_transform(ed.selected).o
			if cur != target && ed.selected.kind != .Node {
				engine.node_set_prop(&ed.selected.native, "global_position", ks.Vec2(engine.world_flip(target))) // the property is in the user's axis
				mark_changed()
			}
		} else { ed.drag = .None }
	case .Rotate:
		if left && ed.selected != nil && engine.is_2d(ed.selected) {
			d := world - engine.node_global_transform(ed.selected).o
			rot := ed.tool_b + engine.angle_flip(math.atan2(d.y, d.x) - ed.tool_a) / engine.DEG // upward axis: counterclockwise is positive
			if .LSHIFT in SDL.GetModState() || snap_step() > 0 { step := f32(15); rot = math.round(rot / step) * step }
			if rot != ed.selected.rotation { ed.selected.rotation = rot; mark_changed() }
		} else { ed.drag = .None }
	case .Scale:
		if left && ed.selected != nil && engine.is_2d(ed.selected) {
			dist := max(linalg_length(world - engine.node_global_transform(ed.selected).o), 1)
			sc := ed.tool_scale * (dist / ed.tool_a)
			if snap_step() > 0 { sc = {math.round(sc.x * 10) / 10, math.round(sc.y * 10) / 10} } // 0.1 steps
			if sc != ed.selected.scale { ed.selected.scale = sc; mark_changed() }
		} else { ed.drag = .None }
	case .Corner:
		if left && editable_outline(ed.selected) { corner_move(ed.selected, ed.corner, mouse) } else { ed.drag = .None }
	case .Marquee:
		if left { ed.marq_b = {mx, my} } else { marquee_finish_2d(); ed.drag = .None }
	case .None:
	}
	_ = ctx
	if ed.drag_prev != ed.drag && ed.drag == .None && ed.selected != nil {
		sel := ed.selected
		#partial switch ed.drag_prev {
		case .Move, .MoveX, .MoveY: log_event(.Move, "Moved %s to (%.0f, %.0f)", node_label(sel), sel.position.x, sel.position.y)
		case .Rotate: log_event(.Change, "Rotated %s to %.1f deg", node_label(sel), sel.rotation)
		case .Scale: log_event(.Change, "Scaled %s to (%.2f, %.2f)", node_label(sel), sel.scale.x, sel.scale.y)
		}
	}
	ed.drag_prev = ed.drag
	prev_mouse = mouse
	prev_left = left
}

line :: proc(a, b: Vec2) { SDL.RenderDrawLineF(engine.g.renderer, a.x, a.y, b.x, b.y) }

draw_viewport :: proc() {
	r := engine.g.renderer
	vp := SDL.Rect{ed.viewport.x, ed.viewport.y, ed.viewport.w, ed.viewport.h}
	SDL.SetRenderDrawColor(r, 36, 38, 46, 255)
	SDL.RenderFillRect(r, &vp)
	SDL.RenderSetClipRect(r, &vp)

	// grid
	step: f32 = 100
	for step * ed.cam_zoom < 24 { step *= 5 }
	tl := screen_to_world({f32(vp.x), f32(vp.y)})
	br := screen_to_world({f32(vp.x + vp.w), f32(vp.y + vp.h)})
	if base := SNAP_VALUES[ed.snap_idx]; base > 0 && base * ed.cam_zoom >= 6 && base < step { // fine grid = the snap step
		SDL.SetRenderDrawColor(r, 42, 45, 55, 255)
		for x := math.floor(tl.x / base) * base; x <= br.x; x += base { line(world_to_screen({x, tl.y}), world_to_screen({x, br.y})) }
		for y := math.floor(tl.y / base) * base; y <= br.y; y += base { line(world_to_screen({tl.x, y}), world_to_screen({br.x, y})) }
	}
	SDL.SetRenderDrawColor(r, 48, 51, 62, 255)
	for x := math.floor(tl.x / step) * step; x <= br.x; x += step { line(world_to_screen({x, tl.y}), world_to_screen({x, br.y})) }
	for y := math.floor(tl.y / step) * step; y <= br.y; y += step { line(world_to_screen({tl.x, y}), world_to_screen({br.x, y})) }
	SDL.SetRenderDrawColor(r, 120, 60, 60, 255)
	line(world_to_screen({tl.x, 0}), world_to_screen({br.x, 0}))
	SDL.SetRenderDrawColor(r, 60, 120, 70, 255)
	line(world_to_screen({0, tl.y}), world_to_screen({0, br.y}))

	// the game window frame: what the Camera2D shows, or from the top-left corner down without one
	half := engine.g.view_size * 0.5
	SDL.SetRenderDrawColor(r, 90, 110, 160, 255)
	frame_rect(game_center() - half, game_center() + half)

	engine.render_world(view_transform())

	if root := scene_root(); root != nil { draw_overlays(root) }
	draw_hud()
	SDL.RenderSetClipRect(r, nil)
}

// ---- snapping ----
SNAP_VALUES := [?]f32{0, 4, 8, 16, 32, 64}

// Grid step that applies right now: the chosen one (Ctrl turns it off), or 8 px while Ctrl is held with snapping off.
snap_step :: proc() -> f32 {
	ctrl := SDL.GetModState() & {.LCTRL, .RCTRL} != {}
	base := SNAP_VALUES[ed.snap_idx]
	if base > 0 { return ctrl ? 0 : base }
	return ctrl ? 8 : 0
}

snap_chip_rect :: proc() -> SDL.Rect {
	return {ed.viewport.x + 8, ed.viewport.y + ed.viewport.h - 30, 150, 22}
}

// Bottom-left overlay: snapping chip, cursor position in world units and zoom.
draw_hud :: proc() {
	r := engine.g.renderer
	ui := &ed.ui
	mx, my: i32
	mouse_state(&mx, &my)
	chip := snap_chip_rect()
	hot := point_in_sdl(chip, mx, my)
	SDL.SetRenderDrawBlendMode(r, .BLEND)
	fill_rect(r, chip.x, chip.y, chip.w, chip.h, hot ? {44, 52, 74, 235} : {24, 27, 36, 215})
	base := SNAP_VALUES[ed.snap_idx]
	label := base > 0 ? fmt.tprintf(T("Snap %d px"), int(base)) : T("Snap off (Ctrl = 8)")
	draw_icon(r, IC_MAGNET, {chip.x + 5, chip.y + 3, 16, 16}, base > 0 ? C_ACCENT : C_TEXT_DIM)
	draw_text(ui, .Small, chip.x + 26, chip.y + 3, label, base > 0 ? C_TEXT : C_TEXT_DIM)
	if point_in(ed.viewport, mx, my) && !hot {
		w := engine.world_flip(screen_to_world({f32(mx), f32(my)}))
		txt := fmt.tprintf("%.0f, %.0f   %d%%", w.x, w.y, int(ed.cam_zoom * 100 + 0.5))
		fill_rect(r, chip.x + chip.w + 6, chip.y, 150, chip.h, {24, 27, 36, 215})
		draw_text(ui, .Small, chip.x + chip.w + 14, chip.y + 3, txt, C_TEXT_DIM)
	}
}

// F: frames the selected node (its bounds), or the whole game window when nothing useful is selected.
fit_selection :: proc() {
	n := ed.selected
	if ed.tab != .Scene { return }
	if ed.is3d || n == nil || !engine.is_2d(n) || n.parent == engine.g.root || n.parent == nil { fit_view(); return }
	t := engine.node_global_transform(n)
	off, size, area := node_bounds(n)
	if !area { ed.cam_pos = t.o; return }
	centre := engine.transform_xform(t, off + size * 0.5)
	ext := Vec2{abs(size.x * t.x.x) + abs(size.y * t.y.x), abs(size.x * t.x.y) + abs(size.y * t.y.y)}
	ed.cam_pos = centre
	if ext.x > 1 && ext.y > 1 { ed.cam_zoom = clamp(min(f32(ed.viewport.w) / ext.x, f32(ed.viewport.h) / ext.y) * 0.5, 0.05, 8) }
}

frame_rect :: proc(a, b: Vec2) {
	p := [4]Vec2{world_to_screen(a), world_to_screen({b.x, a.y}), world_to_screen(b), world_to_screen({a.x, b.y})}
	for i in 0 ..< 4 { line(p[i], p[(i + 1) % 4]) }
}

draw_overlays :: proc(n: ^Node, inside_hidden := false) {
	r := engine.g.renderer
	selected := n == ed.selected || in_multi(n)
	hidden := inside_hidden || !n.visible
	if engine.is_2d(n) && (!hidden || selected) {
		t := engine.node_global_transform(n)
		off, size, area := node_bounds(n)
		if area {
			c := [4]Vec2{off, off + {size.x, 0}, off + size, off + {0, size.y}}
			s: [4]Vec2
			for i in 0 ..< 4 { s[i] = world_to_screen(engine.transform_xform(t, c[i])) }
			if selected { SDL.SetRenderDrawColor(r, 255, 170, 60, 255) } else if n.kind == .Shape2D || n.kind == .Zone2D || n.kind == .Walker2D { SDL.SetRenderDrawColor(r, 80, 220, 140, 230) } else { SDL.SetRenderDrawColor(r, 255, 255, 255, 40) }
			#partial switch n.kind {
			case .Shape2D, .Zone2D: draw_outline_overlay(n, t, selected)
			case .Walker2D: draw_capsule_overlay(n, t.o)
			case: for i in 0 ..< 4 { line(s[i], s[(i + 1) % 4]) }
			}
		}
		if n.kind == .Camera2D {
			half := engine.g.view_size * 0.5 / max(n.zoom, 0.05)
			SDL.SetRenderDrawColor(r, 200, 120, 255, selected ? 255 : 120)
			c := [4]Vec2{-half, {half.x, -half.y}, half, {-half.x, half.y}}
			s: [4]Vec2
			for i in 0 ..< 4 { s[i] = world_to_screen(engine.transform_xform(t, c[i])) }
			for i in 0 ..< 4 { line(s[i], s[(i + 1) % 4]) }
		}
		if n.kind == .Joint2D { draw_joint_links(n, t, selected) }
		if selected && n.kind == .TileMap && ed.tool == .Paint { draw_tile_grid(n) }
		if n == ed.selected { draw_gizmo(t.o) }
		if !area || selected {
			p := world_to_screen(t.o)
			if selected { SDL.SetRenderDrawColor(r, 255, 170, 60, 255) } else { SDL.SetRenderDrawColor(r, 150, 200, 255, 200) }
			line(p - {8, 0}, p + {8, 0})
			line(p - {0, 8}, p + {0, 8})
		}
	}
	for c in n.children { draw_overlays(c, hidden) }
}

// Joint2D: lines to the bodies it ties, and its axis (slider / wheel).
draw_joint_links :: proc(n: ^Node, t: engine.Transform2D, selected: bool) {
	r := engine.g.renderer
	SDL.SetRenderDrawColor(r, 255, 200, 90, selected ? 255 : 150)
	p := world_to_screen(t.o)
	for path in ([2]string{n.joint.a, n.joint.b}) {
		if path == "" { continue }
		if o := engine.node_get(n, path); o != nil && o != n { line(p, world_to_screen(engine.node_global_transform(o).o)) }
	}
	if n.joint.type == .Slider || n.joint.type == .Wheel {
		SDL.SetRenderDrawColor(r, 120, 230, 255, selected ? 255 : 150)
		line(world_to_screen(engine.transform_xform(t, {-30, 0})), world_to_screen(engine.transform_xform(t, {30, 0})))
	}
}

// Cell grid of the selected TileMap while painting (skipped when cells would be too small to see).
draw_tile_grid :: proc(n: ^Node) {
	ts := n.tile_size
	if ts.x < 1 || ts.y < 1 || ts.x * ed.cam_zoom < 6 { return }
	t := engine.node_global_transform(n)
	inv := transform_inverse(t)
	a := engine.transform_xform(inv, screen_to_world({f32(ed.viewport.x), f32(ed.viewport.y)}))
	b := engine.transform_xform(inv, screen_to_world({f32(ed.viewport.x + ed.viewport.w), f32(ed.viewport.y + ed.viewport.h)}))
	lo, hi := Vec2{min(a.x, b.x), min(a.y, b.y)}, Vec2{max(a.x, b.x), max(a.y, b.y)}
	SDL.SetRenderDrawColor(engine.g.renderer, 255, 255, 255, 36)
	for x := math.floor(lo.x / ts.x) * ts.x; x <= hi.x; x += ts.x {
		line(world_to_screen(engine.transform_xform(t, {x, lo.y})), world_to_screen(engine.transform_xform(t, {x, hi.y})))
	}
	for y := math.floor(lo.y / ts.y) * ts.y; y <= hi.y; y += ts.y {
		line(world_to_screen(engine.transform_xform(t, {lo.x, y})), world_to_screen(engine.transform_xform(t, {hi.x, y})))
	}
}

// Middle of what the game shows when it starts (a scene without a Camera2D is seen from (0, 0)).
game_center :: proc() -> Vec2 {
	root := scene_root()
	if root == nil { return {} }
	cam := engine.find_camera(root)
	return cam == nil ? engine.g.view_size * 0.5 : engine.node_global_transform(cam).o
}

// Frames the game window rectangle inside the viewport (key F).
fit_view :: proc() {
	vs := engine.g.view_size
	if vs.x <= 0 || vs.y <= 0 { return }
	ed.cam_pos = game_center()
	ed.cam_zoom = clamp(min(f32(ed.viewport.w) / vs.x, f32(ed.viewport.h) / vs.y) * 0.9, 0.05, 32)
}

linalg_length :: proc(v: Vec2) -> f32 { return math.sqrt(v.x * v.x + v.y * v.y) }

// ---- gizmo: generous hit areas (screen pixels around the selected node's origin) ----
GIZMO_AXIS   :: 76
GIZMO_RING   :: 60
GIZMO_CORNER :: 48

dist_to_segment :: proc(p, a, b: Vec2) -> f32 {
	ab := b - a
	l2 := ab.x * ab.x + ab.y * ab.y
	t := l2 > 0 ? clamp(((p.x - a.x) * ab.x + (p.y - a.y) * ab.y) / l2, 0, 1) : 0
	return linalg_length(p - (a + ab * t))
}

gizmo_hit :: proc(mouse: Vec2) -> Gizmo_Part {
	n := ed.selected
	if n == nil || !engine.is_2d(n) || n.freed { return .None }
	c := world_to_screen(engine.node_global_transform(n).o)
	switch ed.tool {
	case .Move:
		if abs(mouse.x - c.x) <= 11 && abs(mouse.y - c.y) <= 11 { return .Center }
		dx := dist_to_segment(mouse, c, c + {GIZMO_AXIS, 0})
		dy := dist_to_segment(mouse, c, c + {0, GIZMO_AXIS})
		if min(dx, dy) <= 10 { return dx <= dy ? .AxisX : .AxisY }
	case .Rotate:
		if abs(linalg_length(mouse - c) - GIZMO_RING) <= 10 { return .Ring }
	case .Scale:
		for k in 0 ..< 4 {
			sx: f32 = k % 2 == 0 ? -1 : 1
			sy: f32 = k < 2 ? -1 : 1
			if linalg_length(mouse - (c + {sx * GIZMO_CORNER, sy * GIZMO_CORNER})) <= 12 { return .Corner }
		}
	case .Paint, .Hand:
	}
	return .None
}

gline :: proc(a, b: Vec2) {
	line(a, b)
	d := b - a
	l := linalg_length(d)
	if l < 0.01 { return }
	nrm := Vec2{-d.y, d.x} / l
	line(a + nrm, b + nrm); line(a - nrm, b - nrm)
}

gizmo_color :: proc(on: bool, r, g, b: u8) {
	SDL.SetRenderDrawColor(engine.g.renderer, on ? 255 : r, on ? 245 : g, on ? 120 : b, 255)
}

// Tool hint drawn around the selected node's origin; the part under the pointer lights up.
draw_gizmo :: proc(origin: Vec2) {
	r := engine.g.renderer
	c := world_to_screen(origin)
	hov := ed.gizmo_hover
	#partial switch ed.drag {
	case .MoveX: hov = .AxisX
	case .MoveY: hov = .AxisY
	case .Move:  hov = .Center
	case .Rotate: hov = .Ring
	case .Scale: hov = .Corner
	}
	switch ed.tool {
	case .Move:
		gizmo_color(hov == .AxisX, 235, 90, 90)
		gline(c, c + {GIZMO_AXIS, 0})
		gline(c + {GIZMO_AXIS, 0}, c + {GIZMO_AXIS - 10, -6}); gline(c + {GIZMO_AXIS, 0}, c + {GIZMO_AXIS - 10, 6})
		gizmo_color(hov == .AxisY, 90, 220, 120)
		gline(c, c + {0, GIZMO_AXIS})
		gline(c + {0, GIZMO_AXIS}, c + {-6, GIZMO_AXIS - 10}); gline(c + {0, GIZMO_AXIS}, c + {6, GIZMO_AXIS - 10})
		gizmo_color(hov == .Center, 240, 240, 250)
		SDL.RenderFillRectF(r, &SDL.FRect{c.x - 6, c.y - 6, 12, 12})
	case .Rotate:
		gizmo_color(hov == .Ring, 255, 210, 90)
		prev := c + {GIZMO_RING, 0}
		for i in 1 ..= 48 {
			a := f32(i) / 48 * 2 * math.PI
			p := c + {math.cos(a) * GIZMO_RING, math.sin(a) * GIZMO_RING}
			gline(prev, p)
			prev = p
		}
		if ed.selected != nil {
			a := ed.selected.rotation * engine.DEG
			line(c, c + {math.cos(a) * GIZMO_RING, math.sin(a) * GIZMO_RING})
		}
	case .Paint, .Hand:
	case .Scale:
		gizmo_color(hov == .Corner, 120, 200, 255)
		for k in 0 ..< 4 {
			sx: f32 = k % 2 == 0 ? -1 : 1
			sy: f32 = k < 2 ? -1 : 1
			p := c + {sx * GIZMO_CORNER, sy * GIZMO_CORNER}
			SDL.RenderFillRectF(r, &SDL.FRect{p.x - 6, p.y - 6, 12, 12})
		}
		line(c - {GIZMO_CORNER, GIZMO_CORNER}, c + {GIZMO_CORNER, GIZMO_CORNER}); line(c - {GIZMO_CORNER, -GIZMO_CORNER}, c + {GIZMO_CORNER, -GIZMO_CORNER})
	}
}
