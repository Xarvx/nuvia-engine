package engine

import "core:math"
import "core:slice"
import "core:strings"
import SDL "vendor:sdl2"
import ks "../kscript"

// On-screen controls: TouchButton and Joystick. They live in SCREEN space (viewport pixels, the camera does not
// move them): they are drawn, and touched, where their nodes are, with their turn and their scale. Fingers (and the mouse,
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

// ---------------- update ----------------

Pointer :: struct { key: int, pos: Vec2, pressed: bool } // key: touch slot, -1 for the mouse, or MENU_KEYS

// The ones that are seen, from the one below to the one on top, and the ones that are not.
@(private = "file")
controls_now :: proc() -> (seen, hidden: []^Node) {
	yes, no := make([dynamic]^Node, context.temp_allocator), make([dynamic]^Node, context.temp_allocator)
	mixed := false
	for n in nodes_of(.Control) {
		mixed ||= len(yes) > 0 && n.z_index != yes[0].z_index
		append(node_shown(n) ? &yes : &no, n)
	}
	if mixed { slice.stable_sort_by(yes[:], proc(a, b: ^Node) -> bool { return a.z_index < b.z_index }) }
	return yes[:], no[:]
}

// The names of all the actions that the controls of the game give.
control_actions :: proc(out: ^[dynamic]string) {
	for n in nodes_of(.Control) {
		list := n.action
		for name in strings.split_iterator(&list, ",") { if s := strings.trim_space(name); s != "" { append(out, s) } }
	}
}

// `action = "left,right,up,down"` of a Joystick
joystick_set_actions :: proc(n: ^Node, v: ks.Value) -> string {
	set_text(&n.action, v.(string))
	if commas := strings.count(n.action, ","); n.action != "" && commas != 3 && !g.edit_mode {
		warn("%s: a Joystick gives four actions, separated by commas: left, right, up, down; it has \"%s\"", n.name, n.action)
	}
	return ""
}

// How big a button is, before its scale: like a Sprite2D, without a size it takes the one of its picture.
control_size :: proc(c: ^Node) -> Vec2 { return c.size == {} && c.texture != nil ? c.texture.size : c.size }

// A place of the screen as a control sees it: its middle is 0, 0. ok = false: it is so small that there is nothing to touch.
@(private = "file")
control_point :: proc(c: ^Node, p: Vec2) -> (at: Vec2, ok: bool) {
	t := node_global_transform(c)
	if abs(t.x.x * t.y.y - t.x.y * t.y.x) < 1e-9 { return }
	return transform_xform(transform_inverse(t), p), true
}

control_hit :: proc(c: ^Node, p: Vec2) -> bool {
	at := control_point(c, p) or_return
	if c.kind == .Joystick { return linalg_len(at) <= c.radius * 1.5 }
	h := control_size(c) * 0.5
	return abs(at.x) <= abs(h.x) && abs(at.y) <= abs(h.y)
}

// Does a finger there bring this Joystick to it?
@(private = "file")
control_calls :: proc(c: ^Node, p: Vec2) -> bool {
	if c.kind != .Joystick || c.area == {} { return false }
	at := control_point(c, p) or_return
	return abs(at.x) <= c.area.x * 0.5 && abs(at.y) <= c.area.y * 0.5
}

linalg_len :: proc(v: Vec2) -> f32 { return math.sqrt(v.x * v.x + v.y * v.y) }

// A finger or a click that is for a control is not a click for the game.
@(private = "file")
pointer_take :: proc(key: int) {
	in_ := &g.input
	if key >= 0 { in_.touches[key].taken = true }
	if key <= 0 { in_.mouse_taken = true; code_use(SDL.Scancode(PSEUDO_MOUSE)) } // the first finger is also the mouse
}

control_release :: proc(c: ^Node) {
	was := c.ctl_down
	c.ctl_held, c.ctl_down, c.stick, c.ctl_at = false, false, {}, {}
	if was && c.kind == .TouchButton { ks.emit_signal(&g.interp, c.sig_exited) }
}

control_hold :: proc(c: ^Node, p: Pointer) {
	was := c.ctl_down
	c.ctl_down = true
	if c.kind == .TouchButton {
		if !was { ks.emit_signal(&g.interp, c.sig_entered) }
		return
	}
	at, _ := control_point(c, p.pos)
	if !was && c.area != {} { c.ctl_at = at }
	c.stick = stick_shape((at - c.ctl_at) / max(c.radius, 1), c.deadzone)
}

// Runs once per frame before scripts: captures/releases controls and publishes their virtual actions.
controls_update :: proc(dt: f64) {
	in_ := &g.input
	menus_place()
	seen, hidden := controls_now()
	reach, alone := menu_reach(seen)
	ctls := seen[reach:]
	for list in ([][]^Node{hidden, seen[:reach]}) { for c in list { if c.ctl_held { control_release(c) } } } // hidden, or covered, while a finger was on it

	ps := make([dynamic]Pointer, context.temp_allocator)
	for t, i in in_.touches { if t.active && t.down { append(&ps, Pointer{i, t.pos, t.pressed}) } }
	if in_.mouse_down && !(in_.touches[0].active && in_.touches[0].down) {
		append(&ps, Pointer{-1, in_.mouse_pos, !in_.mouse_prev})
	}
	if keys_used("ui_accept") { append(&ps, Pointer{key = MENU_KEYS}) }

	claimed := make([dynamic]int, context.temp_allocator)
	for c in ctls {
		if !c.ctl_held { continue }
		if !c.enabled { control_release(c); continue }
		found := false
		for p in ps {
			if p.key == c.ctl_ptr && !p.pressed { found = true; append(&claimed, p.key); control_hold(c, p); break }
		}
		if found { continue }
		where_ := c.ctl_ptr >= 0 ? in_.touches[c.ctl_ptr].pos : in_.mouse_pos
		on_it := c.ctl_ptr != MENU_KEYS && control_hit(c, where_) // a finger that goes away before it is lifted chooses nothing
		control_release(c)
		if on_it { menu_chosen(c) }
	}
	for p in ps {
		if !p.pressed { continue }
		taken := false
		for k in claimed { if k == p.key { taken = true } }
		if taken { continue }
		on: ^Node
		for hit in ([]proc(c: ^Node, p: Vec2) -> bool{control_hit, control_calls}) { // the ones that are there go before those that would come
			#reverse for c in ctls { if on == nil && !c.ctl_held && !c.freed && hit(c, p.pos) { on = c } } // the topmost one is the last of the tree
		}
		if on != nil || alone { pointer_take(p.key) } // also when it is not enabled: whoever touches it does not want to touch what is behind
		if on == nil || !on.enabled { continue }
		on.ctl_held, on.ctl_ptr = true, p.key
		append(&claimed, p.key)
		if m := menu_of(on); m != nil { m.picked = on }
		control_hold(on, p)
	}
	menus_update(dt, ctls)

	for c in ctls {
		if !c.ctl_held || c.freed { continue }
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

with_alpha :: proc(c: Color, a: f32) -> Color { return {c.r, c.g, c.b, c.a * a} }

@(private = "file") DISABLED :: 0.4 // how much is seen of one that cannot be used

draw_joystick :: proc(t: Transform2D, c: ^Node) {
	at, r, color := c.ctl_at, c.radius, with_alpha(c.color, c.enabled ? 1 : DISABLED)
	if c.texture != nil { draw_quad(t, at - r, {r, r} * 2, color, c.texture) } else {
		draw_disc(t, at, r, with_alpha(color, 0.22))
		draw_disc(t, at, r * 0.97, with_alpha(color, 0.12))
	}
	at += c.stick * r * 0.7
	if c.texture2 != nil { // both pictures are seen at the same scale
		size := Vec2{r, r} * 0.84
		if c.texture != nil && min(c.texture.size.x, c.texture.size.y) > 0 { size = c.texture2.size / c.texture.size * r * 2 }
		draw_quad(t, at - size * 0.5, size, color, c.texture2)
	} else { draw_disc(t, at, r * 0.42, with_alpha(color, c.ctl_held ? 0.75 : 0.45)) }
}

draw_button :: proc(t: Transform2D, c: ^Node) {
	size, color, ink := control_size(c), c.color, with_alpha(c.color2, c.ctl_down ? 1 : 0.85)
	picked := menu_shows(c)
	if picked { color = c.parent.color }
	if !c.enabled { color.a *= DISABLED; ink.a *= DISABLED }
	if picture := c.ctl_down && c.texture2 != nil ? c.texture2 : c.texture; picture != nil {
		if c.ctl_down && c.texture2 == nil { color.rgb *= 0.7 } // it has none for when it is down: darker
		draw_picture(t, size * -0.5, size, color, picture, c.border)
	} else {
		draw_quad(t, size * -0.5 - {2, 2}, size + {4, 4}, with_alpha(color, picked ? 0.9 : 0.25), nil)
		draw_quad(t, size * -0.5, size, with_alpha(color, c.ctl_down ? 0.7 : 0.3), nil)
	}
	if c.text != "" {
		w := button_text(c, abs(size.x) - 8, sharp_for(c, t))
		draw_written(transform_mul(t, {x = {1, 0}, y = {0, 1}, o = w.size * -0.5}), c, ink)
	}
}
