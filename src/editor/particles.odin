package editor

import "core:strings"
import mu "vendor:microui"
import SDL "vendor:sdl2"
import "../engine"

// The particles of the scene that is open. Those of the node that is chosen, and of what it has inside, move as in the game; the
// others stay as they would be after a while: a scene full of them does not keep the computer busy.

@(private = "file")
seen_at: u64

@(private = "file")
moves :: proc(n: ^Node) -> bool {
	for p := n; p != nil; p = p.parent { if p == ed.selected || in_multi(p) { return p == n || !is_scene_root(p) } }
	return false
}

// Before the view is drawn.
particles_preview :: proc() {
	now := SDL.GetTicks64()
	dt := f32(min(now - seen_at, 100)) / 1000
	seen_at = now
	for n in engine.nodes_of(.Particles) { engine.particles_look(n, moves(n), dt) }
}

particles_moving :: proc() -> bool {
	if ed.tab != .Scene { return false }
	for n in engine.nodes_of(.Particles) { if (n.playing || engine.particles_out(n) > 0) && moves(n) { return true } }
	return false
}

// ---------------- in the inspector ----------------

// A least and a most. While they are the same it is a single number, and the first one changes both.
range_row :: proc(ctx: ^mu.Context, n: ^Node, p: ^engine.Prop, label: string, step: f32, format: string) {
	now := (^Vec2)(uintptr(n) + p.at)^
	w: [3]i32
	field_widths(ctx, 2, w[:])
	mu.layout_row(ctx, w[:], 0)
	prop_label(ctx, label, n, p)
	for i in 0 ..< 2 {
		x, changed, done := number_cell(ctx, i, f64(now[i]), f64(step), format, false)
		if !changed { continue }
		for t in targets(n, p) {
			q := engine.find_prop(t.kind, p.name)
			r := (^Vec2)(uintptr(t) + q.at)^
			if i == 0 && r.x == r.y { r = f32(x) } else { r[i] = f32(x) }
			set_or_say(t, q, r)
		}
		mark_changed(done)
	}
}

// A list of colors: a click on one opens the picker, + adds one like the last and - takes out the one that is being picked, or the
// last. Below, all of them as text.
colors_row :: proc(ctx: ^mu.Context, n: ^Node, p: ^engine.Prop, label: string) {
	SWATCH :: 19
	ramp := (^engine.Colors)(uintptr(n) + p.at)^
	w: [engine.COLORS_MOST + 3]i32
	w[0] = LABEL_W
	for i in 0 ..< ramp.count { w[i + 1] = SWATCH }
	w[ramp.count + 1], w[ramp.count + 2] = 22, 22
	spacing := ctx.style.spacing
	defer ctx.style.spacing = spacing
	ctx.style.spacing = 2
	mu.layout_row(ctx, w[:ramp.count + 3], 0)
	prop_label(ctx, label, n, p)
	for c, i in ramp.of[:ramp.count] {
		mu.push_id(ctx, uintptr(i + 1))
		if color_swatch(ctx, c, cp.open && cp.node == n && cp.prop == p && cp.index == i) { color_picker_open(n, p, i) }
		mu.pop_id(ctx)
	}
	give :: proc(n: ^Node, p: ^engine.Prop, ramp: engine.Colors) { put(n, p, engine.colors_value(ramp), true) }
	if icon_button(ctx, IC_PLUS, T("One more color"), enabled = ramp.count < engine.COLORS_MOST) {
		ramp.of[ramp.count] = ramp.of[ramp.count - 1]
		ramp.count += 1
		give(n, p, ramp)
	}
	if icon_button(ctx, IC_MINUS, T("One color less"), enabled = ramp.count > 1) {
		at := cp.open && cp.node == n && cp.prop == p ? min(cp.index, ramp.count - 1) : ramp.count - 1
		for i in at ..< ramp.count - 1 { ramp.of[i] = ramp.of[i + 1] }
		ramp.count -= 1
		if cp.prop == p { cp.open = false }
		give(n, p, ramp)
	}

	ctx.style.spacing = spacing
	sb := strings.builder_make(context.temp_allocator)
	for c, i in ramp.of[:ramp.count] { if i > 0 { strings.write_string(&sb, ", ") }; strings.write_string(&sb, color_hex(c)) }
	mu.layout_row(ctx, {LABEL_W, -1}, 0)
	mu.layout_next(ctx)
	text, given := text_field(ctx, p.name, strings.to_string(sb))
	if !given { return }
	said: engine.Colors
	for part in strings.split(text, ",", context.temp_allocator) {
		if strings.trim_space(part) == "" { continue }
		if said.count == engine.COLORS_MOST { set_status("There can be up to %d colors", engine.COLORS_MOST); break }
		if !parse_hex(part, &said.of[said.count]) { set_status("'%s' is not a color: write it like #FF8800", strings.trim_space(part)); return }
		said.count += 1
	}
	if said.count > 0 { give(n, p, said) }
}

burst_row :: proc(ctx: ^mu.Context, n: ^Node) {
	mu.layout_row(ctx, {LABEL_W, -1}, 0)
	mu.layout_next(ctx)
	if .SUBMIT in mu.button(ctx, T("Try a burst")) { engine.particles_burst(n, 30) }
}

// ---------------- in the view ----------------

// The box where they are born, and to where they go: the two sides of the fan, or its middle when it is a whole circle.
draw_spray :: proc(n: ^Node, t: engine.Transform2D) {
	SDL.SetRenderDrawColor(engine.g.renderer, 120, 220, 160, 220)
	s := &n.spray
	if h := s.area.xy * 0.5; h != {} {
		box := [4]Vec2{-h, {h.x, -h.y}, h, {-h.x, h.y}}
		for &p in box { p = world_to_screen(engine.transform_xform(t, p)) }
		for i in 0 ..< 4 { line(box[i], box[(i + 1) % 4]) }
	}
	if s.direction == {} { return }
	LONG :: 46 // pixels of the screen
	from := world_to_screen(t.o)
	way := engine.transform_xform_basis(t, s.direction.xy)
	for side in ([2]f32{-0.5, 0.5}) {
		turned := engine.transform_xform_basis(engine.transform_from({}, s.spread < 360 ? side * s.spread * engine.DEG : 0, {1, 1}), way)
		line(from, from + turned * (LONG / max(engine.vlen({turned.x, turned.y, 0}), 1e-6)))
		if s.spread >= 360 { break }
	}
}

draw_spray3 :: proc(v: ^engine.View, n: ^Node, c: [4]u8) {
	s := &n.spray
	m := engine.node_global_matrix3(n)
	x, y, z, o := engine.mat_col(m, 0), engine.mat_col(m, 1), engine.mat_col(m, 2), engine.mat_col(m, 3)
	if s.area != {} {
		a, b, d := x * s.area.x * 0.5, y * s.area.y * 0.5, z * s.area.z * 0.5
		for k in ([4][2]f32{{-1, -1}, {-1, 1}, {1, -1}, {1, 1}}) {
			line3(v, o - a + b * k[0] + d * k[1], o + a + b * k[0] + d * k[1], c)
			line3(v, o - b + a * k[0] + d * k[1], o + b + a * k[0] + d * k[1], c)
			line3(v, o - d + a * k[0] + b * k[1], o + d + a * k[0] + b * k[1], c)
		}
	}
	if s.direction != {} { line3(v, o, o + engine.vnorm(x * s.direction.x + y * s.direction.y + z * s.direction.z), c) }
}
