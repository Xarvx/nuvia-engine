package engine

import "core:slice"
import ks "../kscript"

// Menu: a column of buttons, or several columns. It puts the TouchButtons that are right inside it in their places, and lets them be
// picked with the arrows and pressed with Enter, or with a gamepad, as well as with a finger or the mouse. docs/INPUT.md
//
//   [Menu] Main
//       position = Vec2(480, 200)
//       [TouchButton] Play
//       [TouchButton] Options

Menu_State :: struct {
	top:  ^Node,   // the last menu that was seen in the frame before, and the one the mouse was over. Only to compare them: they may be gone
	over: ^Node,
	way:  [2]int,  // where the arrows were pointing
	wait: f64,     // seconds until they count again
	used: enum u8 {None, Keys, Mouse, Finger}, // the last thing used. With a finger nobody needs to see which button is picked
}

MENU_KEYS :: -2 // among the pointers that hold a control, the key or the button of a gamepad that presses one of a menu

@(private = "file") REPEAT_FIRST :: 0.4  // seconds that an arrow has to be held to go on to the next one
@(private = "file") REPEAT_NEXT  :: 0.12 // ... and to the ones after it
@(private = "file") NEVER        :: 1e30

// The menu that puts it in its place, if there is one.
menu_of :: proc(n: ^Node) -> ^Node { return n != nil && n.kind == .TouchButton && n.parent != nil && n.parent.kind == .Menu ? n.parent : nil }

// Its buttons, but for the ones that are hidden.
menu_buttons :: proc(m: ^Node) -> []^Node {
	list := make([dynamic]^Node, context.temp_allocator)
	for c in m.children { if c.kind == .TouchButton && c.visible && !c.freed { append(&list, c) } }
	return list[:]
}

// The button that is picked. If the one that was cannot be any more, the one that follows it.
menu_picked :: proc(m: ^Node) -> ^Node {
	last: ^Node
	reached := m.picked == nil || m.picked.parent != m
	for c in m.children {
		reached ||= c == m.picked
		if c.kind != .TouchButton || !c.visible || !c.enabled || c.freed { continue }
		last = c
		if reached { return c }
	}
	return last
}

menu_set_picked :: proc(m: ^Node, v: ks.Value) -> string {
	b := node_of(v)
	if v != nil && (b == nil || menu_of(b) != m) { return ks.must_be("one of its buttons", v) } // null = the first one
	m.picked = b
	return ""
}

// Puts its buttons in their places, from its own down: the first row has its middle there. Each column is as wide as its widest button, each
// row as high as its highest one, and the ones that are hidden leave no hole.
menu_place :: proc(m: ^Node) {
	list := menu_buttons(m)
	if len(list) == 0 { return }
	size :: proc(b: ^Node) -> Vec2 { s := control_size(b) * b.scale; return {abs(s.x), abs(s.y)} }
	wide := make([]f32, clamp(m.columns, 1, len(list)), context.temp_allocator)
	for b, i in list { wide[i % len(wide)] = max(wide[i % len(wide)], size(b).x) }
	all := m.gap * f32(len(wide) - 1)
	for w in wide { all += w }
	y, before: f32
	for from := 0; from < len(list); from += len(wide) {
		row := list[from:min(from + len(wide), len(list))]
		high: f32
		for b in row { high = max(high, size(b).y) }
		if from > 0 { y += before * 0.5 + m.gap + high * 0.5 }
		before = high
		x := all * -0.5
		for b, i in row {
			if at := dir_flip({x + wide[i] * 0.5, y}); at - at == {} { b.position = at }
			x += wide[i] + m.gap
		}
	}
}

// All the ones that are seen.
menus_place :: proc() { for m in nodes_of(.Menu) { if node_shown(m) { menu_place(m) } } }

// The last one of the tree that is seen, which is also the one on top of the others.
@(private = "file")
menu_top :: proc() -> ^Node {
	#reverse for m in nodes_of(.Menu) { if node_shown(m) && menu_picked(m) != nil { return m } }
	return nil
}

// The menu that has the keys: that one, unless the mouse has gone over another.
@(private = "file")
menu_with_keys :: proc() -> ^Node {
	if g.menus.over != nil { for m in nodes_of(.Menu) { if m == g.menus.over && node_shown(m) && menu_picked(m) != nil { return m } } }
	return menu_top()
}

// Is it the one that is seen as picked?
menu_shows :: proc(b: ^Node) -> bool {
	m := menu_of(b)
	if m == nil || menu_picked(m) != b { return false }
	if g.edit_mode { return true }
	if g.menus.used == .Finger || g.menus.used == .None && ODIN_PLATFORM_SUBTARGET == .Android { return false }
	return menu_with_keys() == m
}

// The controls that a finger can touch, of the ones that are seen: while there is a menu with `alone`, its buttons and what comes after
// them in the tree, like another dialog over it. A menu without buttons would leave nothing to touch, so it does not count.
menu_reach :: proc(seen: []^Node) -> (from: int, alone: bool) {
	#reverse for m in nodes_of(.Menu) {
		if !m.alone || !node_shown(m) || menu_picked(m) == nil { continue }
		for c, i in seen { if menu_of(c) == m { return i, true } }
	}
	return
}

// Its button has been used: with a finger when it is lifted on it, with a key as soon as it is pressed.
menu_chosen :: proc(b: ^Node) {
	m := menu_of(b)
	if m == nil || !node_here(b) { return }
	m.picked = b
	ks.emit_signal(&g.interp, m.sig_entered, node_value(b))
}

// Another one is picked: `moved` tells it, for a sound.
@(private = "file")
menu_pick :: proc(m, b: ^Node) {
	if menu_picked(m) == b { return }
	m.picked = b
	ks.emit_signal(&g.interp, m.sig_exited, node_value(b))
}

// Once per frame, when the fingers and the mouse have already taken what they touch. `reach`: the controls they can touch.
menus_update :: proc(dt: f64, reach: []^Node) {
	s, in_ := &g.menus, &g.input
	for t in in_.touches { if t.active && t.pressed { s.used = .Finger } }
	if top := menu_top(); top != s.top { // another one has come, or that one is not seen any more
		s.top, s.over = top, nil
		s.way, s.wait = menu_way(), NEVER // an arrow that was already down is not for it
	}
	// the mouse picks what it goes over
	if in_.mouse_delta != {} && !kon.open && (in_.mouse_mode == .Visible || in_.mouse_mode == .Confined) {
		s.used = .Mouse
		#reverse for c in reach {
			if !control_hit(c, in_.mouse_pos) { continue }
			if m := menu_of(c); m != nil && c.enabled { s.over = m; menu_pick(m, c) }
			break
		}
	}

	// the arrows, and the sticks and crosses of the gamepads: the fingers go straight to the buttons
	way := menu_way()
	step: [2]int
	if way != s.way {
		for w, i in way { if w != s.way[i] { step[i] = w } } // the other arrow, that was already down, does not count again
		s.way, s.wait = way, REPEAT_FIRST
	} else if way != {} {
		s.wait -= dt
		if s.wait <= 0 { step, s.wait = way, REPEAT_NEXT }
	}
	m := menu_with_keys()
	if m == nil { return }
	if step != {} {
		s.used = .Keys
		menu_pick(m, menu_next(m, step))
	}
	if b := menu_picked(m); b != nil && !b.ctl_held && node_here(b) && node_shown(b) && action_state_keys("ui_accept", false) && !action_state_keys("ui_accept", true) {
		s.used = .Keys
		keys_use("ui_accept")
		b.ctl_held, b.ctl_ptr = true, MENU_KEYS
		control_hold(b, {key = MENU_KEYS})
		menu_chosen(b)
		return
	}
	if b := menu_with_back(); b != nil && action_state_keys("ui_cancel", false) && !action_state_keys("ui_cancel", true) {
		keys_use("ui_cancel") // the Esc that closes a menu does not open another
		ks.emit_signal(&g.interp, b.sig_finished)
	}
}

// The menu that is told of Esc: the last one that is seen and whose `back` somebody listens to. Without any, the key is for the game.
@(private = "file")
menu_with_back :: proc() -> ^Node {
	#reverse for m in nodes_of(.Menu) {
		if !node_shown(m) || menu_picked(m) == nil { continue }
		if m.sig_finished != nil && len(m.sig_finished.listeners) > 0 { return m }
		if m.alone { return nil } // it covers the ones below
	}
	return nil
}

@(private = "file")
menu_way :: proc() -> [2]int {
	way :: proc(back, on: string) -> int { return int(action_state_keys(on, false)) - int(action_state_keys(back, false)) }
	return {way("ui_left", "ui_right"), way("ui_up", "ui_down")}
}

// The button that is there from the one that is picked: after the last one comes the first, and the ones that cannot be used are skipped.
@(private = "file")
menu_next :: proc(m: ^Node, step: [2]int) -> ^Node {
	list, now := menu_buttons(m), menu_picked(m)
	at, _ := slice.linear_search(list, now)
	wide := clamp(m.columns, 1, len(list))
	x, y, rows := at % wide, at / wide, (len(list) + wide - 1) / wide
	if step.x != 0 {
		here := min(wide, len(list) - y * wide) // the last row may be shorter
		for i in 1 ..< here { if b := list[y * wide + (x + step.x * i + here * i) % here]; b.enabled { now = b; x = (x + step.x * i + here * i) % here; break } }
	}
	if step.y != 0 {
		for i in 1 ..< rows { if b := list[min((y + step.y * i + rows * i) % rows * wide + x, len(list) - 1)]; b.enabled && b != now { return b } }
	}
	return now
}
