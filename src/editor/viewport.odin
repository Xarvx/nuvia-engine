package editor

import "core:fmt"
import "core:math"
import SDL "vendor:sdl2"
import mu "vendor:microui"
import "../engine"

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
		s := engine.control_size(n)
		return -s * 0.5, s, true
	case .Menu: // around its buttons
		engine.menu_place(n)
		for b, i in engine.menu_buttons(n) {
			half := engine.control_size(b) * b.scale * 0.5
			half = {abs(half.x), abs(half.y)}
			at := engine.dir_flip(b.position)
			lo, hi := at - half, at + half
			if i > 0 { lo, hi = {min(lo.x, off.x), min(lo.y, off.y)}, {max(hi.x, off.x + size.x), max(hi.y, off.y + size.y)} }
			off, size, area = lo, hi - lo, true
		}
		return
	case .Joystick:
		return {-n.radius, -n.radius}, {n.radius * 2, n.radius * 2}, true
	case .Label:
		s := engine.label_text(n).size
		if s.x <= 0 || s.y <= 0 { s = {40, f32(n.font_size)} }
		return {}, s, true
	}
	return {}, {}, false
}

// The corners of what a node takes up, in the world, one after the other. ok = false: it is only a mark in its place.
node_corners :: proc(n: ^Node) -> (corners: [4]Vec2, ok: bool) {
	off, size := node_bounds(n) or_return
	t := engine.node_global_transform(n)
	if n.kind == .Walker2D { t.x, t.y = {1, 0}, {0, 1} } // upright and unscaled, like its capsule
	for p, i in ([4]Vec2{off, off + {size.x, 0}, off + size, off + {0, size.y}}) { corners[i] = engine.transform_xform(t, p) }
	return corners, true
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

// The node that is on top at a place. What is hidden is not there, with all it holds; a scene that is locked, neither. `alone`: only it.
pick :: proc(n: ^Node, world: Vec2, best: ^^Node, best_z: ^int, on_screen := false, alone := false) {
	if !n.visible || (n.locked && n.scene_path != "") { return }
	still := on_screen || n.overlay || n.kind in engine.KINDS_CONTROL
	z := n.z_index + (still ? 1 << 40 : 0) // what stays on the screen is over the world
	if engine.is_2d(n) && !n.locked && z >= best_z^ && hit_test(n, world) { best^ = n; best_z^ = z }
	if alone { return }
	if !n.y_sort { for c in n.children { pick(c, world, best, best_z, still) }; return }
	for it in engine.in_order(n) { // it may be in a group of that one
		fixed, out := still, false
		for p := it.node.parent; p != n; p = p.parent { fixed ||= p.overlay; out ||= p.locked && p.scene_path != "" }
		if !out { pick(it.node, world, best, best_z, fixed, it.alone) }
	}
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

// What there is under the pointer: the node a click would choose, and the place of the world.
view_at :: proc(mx, my: i32) -> (under: ^Node, world: Vec2) {
	world = screen_to_world({f32(mx), f32(my)})
	z := min(int)
	if root := scene_root(); root != nil { pick(root, world, &under, &z) }
	return pick_level(under, false), snapped(world)
}

viewport_input :: proc(over_vp: bool, mx, my: i32) {
	@(static) prev_mouse: Vec2
	@(static) prev_left: bool
	mouse := Vec2{f32(mx), f32(my)}
	buttons := mouse_state(nil, nil)
	left := buttons & u32(SDL.BUTTON_LMASK) != 0
	pressed := left && !prev_left
	defer prev_mouse, prev_left = mouse, left
	pan := buttons & (u32(SDL.BUTTON_MMASK) | u32(SDL.BUTTON_RMASK)) != 0
	if ed.tool == .Hand && left { pan = true }
	if left && over_vp && SDL.GetKeyboardState(nil)[SDL.Scancode.SPACE] != 0 { pan = true } // Space + drag pans, like most editors
	if ed.drag == .None && over_vp && point_in(snap_chip_rect(), mx, my) { // each click, the next step of the grid
		ed.cursor = .Hand
		if pressed { prefs.grid = (prefs.grid + 1) % len(SNAP_VALUES); save_prefs() }
		return
	}
	world := screen_to_world(mouse)
	if ed.drag == .None { ed.gizmo_hover = over_vp && !pan && ed.tool != .Hand ? gizmo_hit(mouse) : .None }
	if over_vp {
		switch {
		case ed.drag == .Pan: ed.cursor = .SizeAll
		case ed.tool == .Hand: ed.cursor = .Hand
		case ed.gizmo_hover != .None || ed.drag != .None: ed.cursor = .SizeAll
		}
	}
	if n := brush_map(); n != nil && over_vp && left && !pan && ed.drag == .None { brush_use(n, prev_mouse, mouse, pressed) }
	if ed.drag == .None && over_vp {
		sel := ed.selected
		switch {
		case pan: ed.drag = .Pan
		case !pressed || ed.tool == .Paint:
		case editable_outline(sel) && outline_press(sel, mouse, ed.click_ctrl): // a corner or an edge of the chosen polygon
		case ed.gizmo_hover != .None && sel != nil && engine.is_2d(sel) && !sel.locked: drag_start(HANDLES[ed.gizmo_hover], world)
		case:
			hit: ^Node
			z := min(int)
			if root := scene_root(); root != nil { pick(root, world, &hit, &z) }
			hit = pick_level(hit, ed.clicks == 2)
			switch {
			case hit == nil: marquee_begin(mx, my, ed.click_ctrl || ed.click_shift)
			case ed.click_ctrl || ed.click_shift: sel_click(hit, true, false) // one more, or one less
			case:
				if !in_multi(hit) { clear(&sel_multi) }
				ed.selected = hit
				#partial switch ed.tool {
				case .Move:   drag_start(.Move, world)
				case .Rotate: drag_start(.Rotate, world)
				case .Scale:  drag_start(.Scale, world)
				}
				grip.still, grip.press = true, mouse
			}
		}
	}
	switch ed.drag {
	case .Pan: if pan { ed.cam_pos -= (mouse - prev_mouse) / ed.cam_zoom } else { ed.drag = .None }
	case .Move, .MoveX, .MoveY, .Rotate, .Scale:
		if far := mouse - grip.press; grip.still && max(abs(far.x), abs(far.y)) >= 4 { grip.still = false }
		if !left || ed.selected != grip.chosen.node { drag_end() } else if !grip.still { drag_go(world) }
	case .Corner: if left && editable_outline(ed.selected) { corner_move(ed.selected, ed.corner, mouse) } else { ed.drag = .None }
	case .Marquee: if left { ed.marq_b = {mx, my} } else { marquee_finish_2d(); ed.drag = .None }
	case .None:
	}
}

@(private = "file")
HANDLES := [Gizmo_Part]Drag_Mode{.None = .None, .AxisX = .MoveX, .AxisY = .MoveY, .Center = .Move, .Ring = .Rotate, .Corner = .Scale}

@(private = "file")
drag_start :: proc(mode: Drag_Mode, world: Vec2) {
	grip_take()
	ed.drag, grip.from = mode, world - grip.chosen.place.xy
}

@(private = "file")
drag_go :: proc(world: Vec2) {
	if from := grip.chosen.place.xy + grip.from; ed.drag != .Rotate && ed.drag != .Scale && grip_menu() { grip.from = from - grip.chosen.place.xy }
	c := &grip.chosen
	at, st := world - c.place.xy, snap_step()
	#partial switch ed.drag {
	case .Move, .MoveX, .MoveY:
		by := at - grip.from
		if by != {} { by = snapped(c.place.xy + by) - c.place.xy }
		grip_move({ed.drag == .MoveY ? 0 : by.x, ed.drag == .MoveX ? 0 : by.y, 0})
	case .Rotate:
		by := engine.angle_flip(math.atan2(at.y, at.x) - math.atan2(grip.from.y, grip.from.x)) / engine.DEG // upward axis: counterclockwise is positive
		by += math.round((grip.turned - by) / 360) * 360
		grip.turned = by
		step: f32 = ed.shift_down || st > 0 ? 15 : 0.1
		if by != 0 { by = math.round((c.own[1].x + by) / step) * step - c.own[1].x }
		grip_turn(by)
	case .Scale: grip_scale(max(linalg_length(at), 1) / max(linalg_length(grip.from), 1), {0, 1}, st > 0)
	}
}

@(private = "file")
drag_end :: proc() {
	if n := ed.selected; grip.done && n != nil && n == grip.chosen.node {
		#partial switch ed.drag {
		case .Move, .MoveX, .MoveY: log_event(.Move, "Moved %s to (%.0f, %.0f)", grip_label(), n.position.x, n.position.y)
		case .Rotate: log_event(.Change, "Rotated %s to %.1f deg", grip_label(), n.rotation)
		case .Scale:  log_event(.Change, "Scaled %s to (%.2f, %.2f)", grip_label(), n.scale.x, n.scale.y)
		}
	} else if grip.still { clear(&sel_multi) } // it was a click on one of the chosen ones: only that one is
	ed.drag = .None
	grip_drop()
}

line :: proc(a, b: Vec2) { SDL.RenderDrawLineF(engine.g.renderer, a.x, a.y, b.x, b.y) }

draw_viewport :: proc() {
	r := engine.g.renderer
	vp := SDL.Rect{ed.viewport.x, ed.viewport.y, ed.viewport.w, ed.viewport.h}
	SDL.SetRenderDrawColor(r, 36, 38, 46, 255)
	SDL.RenderFillRect(r, &vp)
	SDL.RenderSetClipRect(r, &vp)
	half := engine.g.view_size * 0.5
	if back, own := engine.color_from_hex(engine.g.project.background); own { // where the game would be seen, as it would be seen
		c := engine.draw_color(back)
		a, b := world_to_screen(game_center() - half), world_to_screen(game_center() + half)
		SDL.SetRenderDrawColor(r, c.r, c.g, c.b, 255)
		SDL.RenderFillRectF(r, &SDL.FRect{min(a.x, b.x), min(a.y, b.y), abs(b.x - a.x), abs(b.y - a.y)})
	}

	// grid
	step: f32 = 100
	for step * ed.cam_zoom < 24 { step *= 5 }
	tl := screen_to_world({f32(vp.x), f32(vp.y)})
	br := screen_to_world({f32(vp.x + vp.w), f32(vp.y + vp.h)})
	if base := SNAP_VALUES[prefs.grid]; base > 0 && base * ed.cam_zoom >= 6 && base < step { // fine grid = the snap step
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
	SDL.SetRenderDrawColor(r, 90, 110, 160, 255)
	frame_rect(game_center() - half, game_center() + half)

	particles_preview()
	engine.render_world(view_transform())

	if root := scene_root(); root != nil { draw_overlays(root) }
	draw_hud()
	SDL.RenderSetClipRect(r, nil)
}

// ---- snapping ----
SNAP_VALUES := [?]f32{0, 4, 8, 16, 32, 64}

// Grid step that applies right now: the chosen one (Ctrl turns it off), or 8 px while Ctrl is held with snapping off.
// The place for something that is put there by hand: one of the steps of the grid, or at least a whole pixel (from very near, a tenth).
snapped :: proc(p: Vec2) -> Vec2 {
	st := snap_step()
	if st == 0 { st = ed.cam_zoom > 8 ? 0.1 : 1 }
	return {math.round(p.x / st) * st, math.round(p.y / st) * st}
}

snap_step :: proc() -> f32 {
	base := SNAP_VALUES[prefs.grid]
	if base > 0 { return ed.ctrl_down ? 0 : base }
	return ed.ctrl_down ? 8 : 0
}

snap_chip_rect :: proc() -> mu.Rect {
	return {ed.viewport.x + 8, ed.viewport.y + ed.viewport.h - tall(30), wide(150), tall(22)}
}

// Bottom-left overlay: snapping chip, cursor position in world units and zoom.
draw_hud :: proc() {
	r := engine.g.renderer
	ui := &ed.ui
	mx, my: i32
	mouse_state(&mx, &my)
	chip := snap_chip_rect()
	hot := point_in(chip, mx, my)
	SDL.SetRenderDrawBlendMode(r, .BLEND)
	fill_rect(r, chip.x, chip.y, chip.w, chip.h, hot ? {44, 52, 74, 235} : {24, 27, 36, 215})
	base := SNAP_VALUES[prefs.grid]
	label := base > 0 ? fmt.tprintf(T("Snap %d px"), int(base)) : T("Snap off (Ctrl = 8)")
	draw_icon(r, IC_MAGNET, icon_at(chip, chip.x + 5), base > 0 ? C_ACCENT : C_TEXT_DIM)
	draw_text(ui, .Small, chip.x + 26, chip.y + 3, label, base > 0 ? C_TEXT : C_TEXT_DIM)
	if point_in(ed.viewport, mx, my) && !hot {
		w := engine.world_flip(screen_to_world({f32(mx), f32(my)}))
		txt := fmt.tprintf("%.0f, %.0f   %d%%", w.x, w.y, int(ed.cam_zoom * 100 + 0.5))
		fill_rect(r, chip.x + chip.w + 6, chip.y, chip.w, chip.h, {24, 27, 36, 215})
		draw_text(ui, .Small, chip.x + chip.w + 14, chip.y + 3, txt, C_TEXT_DIM)
	}
}

// Chooses a node, in the view where it is seen. If it is out of sight the view goes to it.
node_show :: proc(n: ^Node) {
	clear(&sel_multi)
	ed.selected, ed.tab = n, .Scene
	switch {
	case engine.is_3d(n):
		ed.view3d = true
		v := view3()
		p, ok := engine.view_point(&v, node_place3(n))
		if !ok || p.x < 0 || p.y < 0 || p.x > v.w || p.y > v.h { fit_selection() }
	case engine.is_2d(n):
		ed.view3d = false
		at := engine.node_global_transform(n).o
		p := world_to_screen(at)
		if !point_in(ed.viewport, i32(p.x), i32(p.y)) { ed.cam_pos = at }
	}
}

// F: what is chosen, with all it has inside, in the middle of the view. Without anything, what the game shows; in 3D, the whole scene.
fit_selection :: proc() {
	Area :: struct { lo, hi: Vec2, marks: bool }
	grow :: proc(n: ^Node, a: ^Area) {
		add :: proc(p: Vec2, a: ^Area) { a.lo = {min(a.lo.x, p.x), min(a.lo.y, p.y)}; a.hi = {max(a.hi.x, p.x), max(a.hi.y, p.y)} }
		if engine.is_2d(n) {
			corners, ok := node_corners(n)
			if ok { for p in corners { add(p, a) } } else if a.marks { add(engine.node_global_transform(n).o, a) }
		}
		for c in n.children { if !c.freed && c.visible { grow(c, a) } }
	}
	if ed.tab != .Scene { return }
	chosen := sel_all()
	if ed.view3d { cam3_fit(chosen); return }
	for marks in ([2]bool{false, true}) { // the place of what is only a mark matters when there is nothing else
		a := Area{{max(f32), max(f32)}, {min(f32), min(f32)}, marks}
		for n in chosen { if !is_scene_root(n) { grow(n, &a) } }
		if a.lo.x > a.hi.x { continue }
		size := a.hi - a.lo
		ed.cam_pos = (a.lo + a.hi) / 2
		if max(size.x, size.y) > 1 { ed.cam_zoom = clamp(min(f32(ed.viewport.w) / max(size.x, 1), f32(ed.viewport.h) / max(size.y, 1)) * 0.5, 0.05, 8) }
		return
	}
	fit_view()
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
		s, area := node_corners(n)
		if area {
			for &p in s { p = world_to_screen(p) }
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
			seen := [4]Vec2{-half, {half.x, -half.y}, half, {-half.x, half.y}}
			for &p in seen { p = world_to_screen(engine.transform_xform(t, p)) }
			for i in 0 ..< 4 { line(seen[i], seen[(i + 1) % 4]) }
		}
		if n.kind == .Joystick && selected && n.area != {} { // where it comes to the finger
			SDL.SetRenderDrawColor(r, 120, 220, 160, 200)
			h := n.area * 0.5
			box := [4]Vec2{-h, {h.x, -h.y}, h, {-h.x, h.y}}
			for &p in box { p = world_to_screen(engine.transform_xform(t, p)) }
			for i in 0 ..< 4 { line(box[i], box[(i + 1) % 4]) }
		}
		if n.kind == .Joint2D { draw_joint_links(n, t, selected) }
		if n.kind == .Particles2D && selected { draw_spray(n, t) }
		if n == brush_map() { draw_brush(n) }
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

// Middle of what the game shows when it starts (a scene without a Camera2D is seen from (0, 0)).
game_center :: proc() -> Vec2 {
	if scene_root() == nil { return {} }
	cam := engine.find_camera()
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
