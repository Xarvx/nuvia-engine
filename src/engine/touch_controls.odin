package engine

import "core:math"
import "core:strings"
import SDL "vendor:sdl2"
import ks "../kscript"

// On-screen controls: TouchButton and Joystick. They live in SCREEN space (viewport pixels, the camera does not
// move them): a node's global position is where the control is drawn and hit-tested. Fingers (and the mouse,
// so they can be tried on a desktop) capture a control on press and keep it until release, like a real pad.
// Controls feed the action system: a pressed TouchButton / a pushed Joystick direction counts as
// Input.is_action_pressed(<action>), so existing keyboard-driven games work with them unchanged.

VIRT_PRESS_THRESHOLD :: 0.35 // analog strength at which an action counts as pressed

Virt_Action :: struct { name: string, strength: f32 }

virt_find :: proc(list: []Virt_Action, name: string) -> f32 {
	for v in list { if v.name == name { return v.strength } }
	return 0
}

virt_push :: proc(name: string, strength: f32) {
	if name == "" || strength <= 0 { return }
	virt_add(&g.input.virt_now, {{name, strength}})
}

// The strongest of both for each action. The names are copied.
virt_add :: proc(list: ^[dynamic]Virt_Action, more: []Virt_Action) {
	next: for m in more {
		for &v in list { if v.name == m.name { v.strength = max(v.strength, m.strength); continue next } }
		append(list, Virt_Action{strings.clone(m.name), m.strength})
	}
}

virt_clear :: proc(list: ^[dynamic]Virt_Action) {
	for v in list { delete(v.name) }
	clear(list)
}

// Start of a frame: last frame's virtual actions become "previous" (for just_pressed / just_released).
virt_rotate :: proc() {
	for v in g.input.virt_prev { delete(v.name) }
	delete(g.input.virt_prev)
	g.input.virt_prev = g.input.virt_now
	g.input.virt_now = nil
}

// Keyboard (1.0) or virtual (0..1) strength of an action.
action_strength :: proc(name: string) -> f32 {
	s := virt_find(g.input.virt_now[:], name)
	if action_state_keys(name, false) {
		analog := f32(0) // a stick or trigger bound to the action gives its own strength; any other held key gives 1
		digital := false
		for a in actions {
			if a.name != name { continue }
			for k in a.keys {
				if !g.input.keys_now[k] { continue }
				if is_axis_code(k) { analog = max(analog, pad_axis[int(k) - PSEUDO_AXIS]) } else { digital = true }
			}
		}
		s = max(s, digital || name == "click" ? 1 : analog)
	}
	return s
}

// ---------------- update ----------------

Pointer :: struct { key: int, pos: Vec2, pressed: bool } // key: touch slot, or -1 for the mouse

is_control :: proc(n: ^Node) -> bool { return n.kind == .TouchButton || n.kind == .Joystick }

collect_controls :: proc(n: ^Node, out: ^[dynamic]^Node) {
	if n.freed || !n.visible { return }
	if is_control(n) { append(out, n) }
	for c in n.children { collect_controls(c, out) }
}

control_hit :: proc(c: ^Node, p: Vec2) -> bool {
	o := node_global_transform(c).o
	if c.kind == .Joystick { return linalg_len(p - o) <= c.radius * 1.5 }
	h := c.size * 0.5
	return abs(p.x - o.x) <= h.x && abs(p.y - o.y) <= h.y
}

linalg_len :: proc(v: Vec2) -> f32 { return math.sqrt(v.x * v.x + v.y * v.y) }

control_signal :: proc(c: ^Node, released: bool) {
	if c.sig_entered == nil { return }
	ks.emit_signal(&g.interp, released ? c.sig_exited : c.sig_entered)
}

control_release :: proc(c: ^Node) {
	was := c.ctl_down
	c.ctl_held, c.ctl_down, c.stick = false, false, {}
	if was && c.kind == .TouchButton { control_signal(c, true) }
}

control_hold :: proc(c: ^Node, p: Pointer) {
	if c.kind == .TouchButton {
		if !c.ctl_down { c.ctl_down = true; control_signal(c, false) }
		return
	}
	c.ctl_down = true
	v := (p.pos - node_global_transform(c).o) / max(c.radius, 1)
	l := linalg_len(v)
	if l > 1 { v /= l; l = 1 }
	dz := clamp(c.deadzone, 0, 0.95)
	c.stick = l < dz ? Vec2{} : v / l * ((l - dz) / (1 - dz))
}

// Runs once per frame before scripts: captures/releases controls and publishes their virtual actions.
controls_update :: proc() {
	ctls := make([dynamic]^Node, context.temp_allocator)
	collect_controls(g.root, &ctls)
	// nodes that disappeared (hidden / freed) while held must not stay pressed: handled by the tree walk below
	// only for visible ones, so also reset invisible held controls lazily when they become visible again.

	ps := make([dynamic]Pointer, context.temp_allocator)
	for t, i in g.input.touches { if t.active && t.down { append(&ps, Pointer{i, t.pos, t.pressed}) } }
	if g.input.mouse_down && !(g.input.touches[0].active && g.input.touches[0].down) {
		append(&ps, Pointer{-1, g.input.mouse_pos, !g.input.mouse_prev})
	}

	claimed := make([dynamic]int, context.temp_allocator)
	for c in ctls {
		if !c.ctl_held { continue }
		found := false
		for p in ps {
			if p.key == c.ctl_ptr && !p.pressed { found = true; append(&claimed, p.key); control_hold(c, p); break }
		}
		if !found { control_release(c) }
	}
	for p in ps {
		if !p.pressed { continue }
		taken := false
		for k in claimed { if k == p.key { taken = true } }
		if taken { continue }
		for i := len(ctls) - 1; i >= 0; i -= 1 { // topmost (last in tree order) first
			c := ctls[i]
			if c.ctl_held || !control_hit(c, p.pos) { continue }
			c.ctl_held, c.ctl_ptr = true, p.key
			append(&claimed, p.key)
			control_hold(c, p)
			break
		}
	}

	for c in ctls {
		if !c.ctl_held { continue }
		if c.kind == .TouchButton { virt_push(c.action, 1); continue }
		parts := strings.split(c.action, ",", context.temp_allocator)
		if len(parts) != 4 { continue }
		virt_push(strings.trim_space(parts[0]), max(-c.stick.x, 0))
		virt_push(strings.trim_space(parts[1]), max(c.stick.x, 0))
		virt_push(strings.trim_space(parts[2]), max(-c.stick.y, 0))
		virt_push(strings.trim_space(parts[3]), max(c.stick.y, 0))
	}
}

// ---------------- drawing ----------------

draw_circle :: proc(center: Vec2, r: f32, c: Color) {
	SEG :: 32
	col := SDL.Color{u8(clamp(c.r, 0, 1) * 255), u8(clamp(c.g, 0, 1) * 255), u8(clamp(c.b, 0, 1) * 255), u8(clamp(c.a, 0, 1) * 255)}
	verts: [SEG + 1]SDL.Vertex
	indices: [SEG * 3]i32
	verts[0] = SDL.Vertex{position = {center.x, center.y}, color = col}
	for i in 0 ..< SEG {
		a := f32(i) / SEG * 2 * math.PI
		verts[i + 1] = SDL.Vertex{position = {center.x + math.cos(a) * r, center.y + math.sin(a) * r}, color = col}
		indices[i * 3], indices[i * 3 + 1], indices[i * 3 + 2] = 0, i32(i + 1), i32((i + 1) % SEG + 1)
	}
	SDL.RenderGeometry(g.renderer, nil, &verts[0], SEG + 1, &indices[0], SEG * 3)
}

with_alpha :: proc(c: Color, a: f32) -> Color { return {c.r, c.g, c.b, c.a * a} }

// Draws every visible control. `view` maps node positions to screen pixels (identity in the game: controls are
// screen-space; the editor passes its own view so they can be placed in the viewport).
draw_controls :: proc(view: Transform2D) {
	ctls := make([dynamic]^Node, context.temp_allocator)
	collect_controls(g.root, &ctls)
	s := view.x.x
	for c in ctls {
		center := transform_xform(view, node_global_transform(c).o)
		t := Transform2D{x = {s, 0}, y = {0, s}, o = center}
		if c.kind == .Joystick {
			r := c.radius * s
			draw_circle(center, r, with_alpha(c.color, 0.22))
			draw_circle(center, r * 0.97, with_alpha(c.color, 0.12))
			thumb := center + c.stick * r * 0.7
			draw_circle(thumb, r * 0.42, with_alpha(c.color, c.ctl_held ? 0.75 : 0.45))
			continue
		}
		half := c.size * 0.5
		draw_quad(t, -half - {2, 2}, c.size + {4, 4}, with_alpha(c.color, 0.25), nil)
		draw_quad(t, -half, c.size, with_alpha(c.color, c.ctl_down ? 0.7 : 0.3), nil)
		if c.text != "" {
			f := get_font(c.font_path, c.font_size)
			lay := layout_text(f, display_text(c), .Left, 0)
			tt := Transform2D{x = {s, 0}, y = {0, s}, o = center - lay.size * 0.5 * s}
			draw_layout(tt, f, lay, {1, 1, 1, c.ctl_down ? 1 : 0.85})
		}
	}
}
