package engine

import "core:fmt"
import "core:strings"
import SDL "vendor:sdl2"
import ks "../kscript"

// KScript <-> engine bridge: how scripts see nodes, Input and Game.

node_vtable := ks.Native_VTable{get = node_get_prop_gc, set = node_set_prop, call = node_call, trace = node_trace}

// Scripts get their own (GC-tracked) copy of node strings: node memory can change or die independently.
node_get_prop_gc :: proc(self: ^ks.Native, name: string) -> (ks.Value, bool) {
	v, ok := node_get_prop(self, name)
	if s, is_s := v.(string); is_s && len(s) > 0 { return ks.gc_string(strings.clone(s)), ok }
	return v, ok
}

// GC: everything a node keeps alive besides its script instance (traversed by the Native itself).
node_trace :: proc(self: ^ks.Native) {
	n := cast(^Node)self.data
	for c in n.children { ks.gc_mark_value(&c.native) }
	if n.parent != nil { ks.gc_mark_value(&n.parent.native) } // holding a child keeps its ancestors valid
	for o in n.prev_overlaps { ks.gc_mark_value(&o.native) }
	for o in n.touching { ks.gc_mark_value(&o.native) }
	if n.sig_entered != nil { ks.gc_mark_value(n.sig_entered); ks.gc_mark_value(n.sig_exited) }
	if n.sig_finished != nil { ks.gc_mark_value(n.sig_finished) }
}

// GC roots owned by the engine: the live node tree and the active tweens.
gc_roots :: proc() {
	if g.root != nil { ks.gc_mark_value(&g.root.native) }
	for tw in tweens { ks.gc_mark_value(&tw.native) }
	for f in fluxes { ks.gc_mark_value(&f.native) }
	physics3d_trace()
	physics2d_trace()
	konsole_trace()
}

vec2_of :: proc(v: ks.Value) -> (Vec2, bool) {
	if x, ok := v.(ks.Vec2); ok { return Vec2(x), true }
	return {}, false
}

color_of :: proc(v: ks.Value) -> (Color, bool) {
	#partial switch x in v {
	case string: return color_from_hex(x)
	case ^ks.Array:
		if len(x.items) < 3 { return {}, false }
		c := Color{0, 0, 0, 1}
		for i in 0 ..< min(4, len(x.items)) {
			f, ok := ks.to_f64(x.items[i])
			if !ok { return {}, false }
			c[i] = f32(f)
		}
		return c, true
	}
	return {}, false
}

color_value :: proc(c: Color) -> ks.Value {
	a := ks.new_array()
	for i in 0 ..< 4 { append(&a.items, f64(c[i])) }
	return a
}

node_of :: proc(v: ks.Value) -> ^Node {
	if inst, ok := v.(^ks.Instance); ok && inst.owner != nil { return node_of(inst.owner) } // `self` in a script
	if n, ok := v.(^ks.Native); ok && n.vt == &node_vtable {
		node := cast(^Node)n.data
		if !node.freed || !node.in_tree { return node }
	}
	return nil
}

node_value :: proc(n: ^Node) -> ks.Value {
	if n == nil { return nil }
	return &n.native
}

node_get_prop :: proc(self: ^ks.Native, name: string) -> (ks.Value, bool) {
	n := cast(^Node)self.data
	switch name {
	case "name": return n.name, true
	case "parent": return node_value(n.parent), true
	case "visible": return n.visible, true
	case "locked": return n.locked, true
	case "while_paused": return n.while_paused, true
	}
	if is_3d(n) { return node3d_get_prop(n, name) }
	if !is_2d(n) { return nil, false }
	if body2d_capable(n) { if v, ok := body2d_get_prop(n, name); ok { return v, true } }
	if n.kind == .Joint2D { if v, ok := joint_get_prop(n, name); ok { return v, true } }
	#partial switch n.kind {
	case .Shape2D, .Zone2D:
		switch name {
		case "shape": return OUTLINE_NAMES[n.outline], true
		case "points": return outline_points_value(n), true
		}
	case .Walker2D:
		switch name {
		case "velocity": return ks.Vec2(dir_flip(n.velocity)), true
		case "on_floor": return n.on_floor, true
		case "on_wall": return n.on_wall, true
		case "on_ceiling": return n.on_ceiling, true
		case "height": return f64(n.height), true
		case "gravity": return f64(n.gravity), true
		case "max_slope": return f64(n.max_slope), true
		case "touched", "untouched":
			if n.sig_entered == nil { n.sig_entered, n.sig_exited = ks.new_signal("touched"), ks.new_signal("untouched") }
			return name == "touched" ? n.sig_entered : n.sig_exited, true
		}
	}
	switch name {
	case "layer": return i64(n.layer), true
	case "mask": return i64(n.mask), true
	case "position": return ks.Vec2(n.position), true
	case "global_position": return ks.Vec2(world_flip(node_global_transform(n).o)), true
	case "rotation": return f64(n.rotation), true
	case "scale": return ks.Vec2(n.scale), true
	case "z_index": return i64(n.z_index), true
	case "size": return ks.Vec2(n.size), true
	case "color", "modulate": return color_value(n.color), true
	case "centered": return n.centered, true
	case "zoom": return f64(n.zoom), true
	case "tile_size": return ks.Vec2(n.tile_size), true
	case "solid_tiles": return n.solid_tiles, true
	case "map_offset": return ks.Vec2(n.map_offset), true
	case "map":
		if n.kind == .TileMap { text, _ := tm_serialize(n); return text, true }
	case "hframes": return i64(n.hframes), true
	case "vframes": return i64(n.vframes), true
	case "frame": return i64(n.frame), true
	case "fps": return f64(n.fps), true
	case "playing": return n.playing, true
	case "loop": return n.loop_anim, true
	case "animations": return n.animations, true
	case "animation": return n.animation, true
	case "animation_finished":
		if n.kind == .AnimatedSprite2D {
			if n.sig_finished == nil { n.sig_finished = ks.new_signal("animation_finished") }
			return n.sig_finished, true
		}
	case "body_entered", "body_exited":
		if n.kind == .Zone2D {
			if n.sig_entered == nil {
				n.sig_entered = ks.new_signal("body_entered")
				n.sig_exited = ks.new_signal("body_exited")
			}
			return name == "body_entered" ? n.sig_entered : n.sig_exited, true
		}
	case "action": return n.action, true
	case "radius": return f64(n.radius), true
	case "deadzone": return f64(n.deadzone), true
	case "value": return ks.Vec2(n.stick), true      // Joystick output (length 0..1, y down)
	case "down": return n.ctl_down, true             // TouchButton pressed / Joystick held
	case "pressed", "released":
		if n.kind == .TouchButton {
			if n.sig_entered == nil {
				n.sig_entered = ks.new_signal("pressed")
				n.sig_exited = ks.new_signal("released")
			}
			return name == "pressed" ? n.sig_entered : n.sig_exited, true
		}
	case "text": return n.text, true
	case "translate": return !n.no_translate, true
	case "font": return n.font_path, true
	case "font_size": return i64(n.font_size), true
	case "align": return ALIGN_NAMES[n.align], true
	case "text_size":
		if n.kind == .Label {
			l := layout_text(get_font(n.font_path, n.font_size), display_text(n), n.align, n.size.x)
			return ks.Vec2(l.size), true
		}
	}
	return nil, false
}

// The bit of a named layer (project.nuvia: layer.<number> = name).
layer_bit :: proc(name: string) -> (u32, bool) {
	if name != "" { for nm, i in g.project.layer_names { if nm == name { return u32(1) << u32(i), true } } }
	return 0, false
}

// A layer set from KScript: an int bitmask (bit 0 = layer 1; -1 = all), a layer name, or an array of layer numbers and
// names [1, "enemies"].
layers_of :: proc(v: ks.Value) -> (u32, bool) {
	if i, ok := v.(i64); ok { return u32(i & 0xFFFF_FFFF), true }
	if s, ok := v.(string); ok { return layer_bit(s) }
	if a, ok := v.(^ks.Array); ok {
		m: u32
		for item in a.items {
			if s, is_s := item.(string); is_s { b, known := layer_bit(s); if !known { return 0, false }; m |= b; continue }
			i, is_int := item.(i64)
			if !is_int || i < 1 || i > 32 { return 0, false }
			m |= u32(1) << u32(i - 1)
		}
		return m, true
	}
	return 0, false
}

ALIGN_NAMES := [Text_Align]string{.Left = "left", .Center = "center", .Right = "right"}

node_set_prop :: proc(self: ^ks.Native, name: string, v: ks.Value) -> bool {
	n := cast(^Node)self.data
	if name == "visible" { if b, ok := v.(bool); ok { n.visible = b; return true }; return false }
	if name == "locked" { if b, ok := v.(bool); ok { n.locked = b; return true }; return false }
	if name == "while_paused" { if b, ok := v.(bool); ok { n.while_paused = b; return true }; return false }
	if name == "name" { if s, ok := v.(string); ok { n.name = strings.clone(s); return true }; return false }
	if is_3d(n) { return node3d_set_prop(n, name, v) }
	if !is_2d(n) { return false }
	if body2d_capable(n) && body2d_set_prop(n, name, v) { return true }
	if n.kind == .Joint2D && joint_set_prop(n, name, v) { return true }
	#partial switch n.kind {
	case .Shape2D, .Zone2D:
		switch name {
		case "shape": return outline_set_shape(n, v)
		case "points": return outline_set_points(n, v)
		}
	case .Walker2D:
		switch name {
		case "velocity": if p, ok := vec2_of(v); ok { n.velocity = dir_flip(p); return true }
		case "radius": if f, ok := ks.to_f64(v); ok && f >= 0.5 { n.radius = f32(f); return true }
		case "height": if f, ok := ks.to_f64(v); ok && f >= 1 { n.height = f32(f); return true }
		case "gravity": if f, ok := ks.to_f64(v); ok { n.gravity = f32(f); return true }
		case "max_slope": if f, ok := ks.to_f64(v); ok && f > 0 && f < 89 { n.max_slope = f32(f); return true }
		}
		if name == "radius" { return false }
	}
	switch name {
	case "layer": if m, ok := layers_of(v); ok { n.layer = m; return true }
	case "mask": if m, ok := layers_of(v); ok { n.mask = m; return true }
	case "position": if p, ok := vec2_of(v); ok { n.position = p; return true }
	case "global_position":
		if p0, ok := vec2_of(v); ok {
			p := world_flip(p0) // the engine works y-down
			if n.parent != nil && is_2d(n.parent) {
				pt := node_global_transform(n.parent)
				// invert translation-only (rotation/scale of parents handled via inverse basis)
				det := pt.x.x * pt.y.y - pt.y.x * pt.x.y
				if det != 0 {
					d := p - pt.o
					n.position = local_flip({(d.x * pt.y.y - d.y * pt.y.x) / det, (d.y * pt.x.x - d.x * pt.x.y) / det}, true)
					return true
				}
			}
			n.position = local_flip(p, false)
			return true
		}
	case "rotation": if f, ok := ks.to_f64(v); ok { n.rotation = f32(f); return true }
	case "scale": if p, ok := vec2_of(v); ok { n.scale = p; return true }
	case "z_index": if i, ok := v.(i64); ok { n.z_index = int(i); return true }
	case "size": if p, ok := vec2_of(v); ok { n.size = p; return true }
	case "color", "modulate": if c, ok := color_of(v); ok { n.color = c; return true }
	case "centered": if b, ok := v.(bool); ok { n.centered = b; return true }
	case "zoom": if f, ok := ks.to_f64(v); ok { n.zoom = f32(f); return true }
	case "tile_size": if p, ok := vec2_of(v); ok && p.x >= 1 && p.y >= 1 { n.tile_size = p; return true }
	case "solid_tiles": if s, ok := v.(string); ok { tm_set_solid(n, s); return true }
	case "map_offset": if p, ok := vec2_of(v); ok { n.map_offset = p; return true }
	case "map": if s, ok := v.(string); ok && n.kind == .TileMap { tm_parse(n, s); return true }
	case "hframes": if i, ok := v.(i64); ok && i >= 1 && i <= 1024 { n.hframes = int(i); return true }
	case "vframes": if i, ok := v.(i64); ok && i >= 1 && i <= 1024 { n.vframes = int(i); return true }
	case "frame": if i, ok := v.(i64); ok { n.frame = clamp(int(i), 0, frame_count(n) - 1); return true }
	case "fps": if f, ok := ks.to_f64(v); ok { n.fps = f32(f); return true }
	case "playing": if b, ok := v.(bool); ok { n.playing = b; return true }
	case "loop": if b, ok := v.(bool); ok { n.loop_anim = b; return true }
	case "animations": if s, ok := v.(string); ok { n.animations = strings.clone(s); return true }
	case "animation": if s, ok := v.(string); ok { return anim_play(n, s) }
	case "texture": if s, ok := v.(string); ok { n.texture = load_texture(s); return n.texture != nil }
	case "action": if s, ok := v.(string); ok { if len(n.action) > 0 { delete(n.action) }; n.action = strings.clone(s); return true }
	case "radius": if f, ok := ks.to_f64(v); ok && f > 0 { n.radius = f32(f); return true }
	case "deadzone": if f, ok := ks.to_f64(v); ok { n.deadzone = f32(clamp(f, 0, 0.95)); return true }
	case "text": if s, ok := v.(string); ok { delete(n.text); n.text = strings.clone(s); return true }
	case "translate": if b, ok := v.(bool); ok { n.no_translate = !b; return true }
	case "font": if s, ok := v.(string); ok { n.font_path = strings.clone(s); return true }
	case "font_size": if i, ok := v.(i64); ok && i > 0 && i <= 512 { n.font_size = int(i); return true }
	case "align":
		if s, ok := v.(string); ok {
			for aname, a in ALIGN_NAMES { if aname == s { n.align = a; return true } }
		}
	}
	return false
}

node_call :: proc(it: ^ks.Interp, self: ^ks.Native, name: string, args: []ks.Value) -> (ks.Value, bool) {
	n := cast(^Node)self.data
	if is_3d(n) { if r, ok := node3d_call(it, n, name, args); ok { return r, true } }
	if name == "push" && body2d_capable(n) && len(args) == 1 {
		if p, ok := vec2_of(args[0]); ok { physics2d_push(n, dir_flip(p)); return nil, true }
	}
	switch name {
	case "get_node":
		if len(args) == 1 { if p, ok := args[0].(string); ok { return node_value(node_get(n, p)), true } }
	case "get_parent": return node_value(n.parent), true
	case "get_children":
		a := ks.new_array()
		for c in n.children { append(&a.items, node_value(c)) }
		return a, true
	case "get_child_count": return i64(len(n.children)), true
	case "add_child":
		if len(args) == 1 {
			if c := node_of(args[0]); c != nil && c != n { node_add_child(n, c); return nil, true }
		}
	case "remove_child":
		if len(args) == 1 { if c := node_of(args[0]); c != nil && c.parent == n { node_remove_child(n, c); return nil, true } }
	case "queue_free": node_queue_free(n); return nil, true
	case "translate":
		if len(args) == 1 { if p, ok := vec2_of(args[0]); ok { n.position += p; return nil, true } }
	case "rotate":
		if len(args) == 1 { if f, ok := ks.to_f64(args[0]); ok { n.rotation += f32(f); return nil, true } }
	case "look_at":
		if len(args) == 1 {
			if p, ok := vec2_of(args[0]); ok {
				d := p - world_flip(node_global_transform(n).o) // both in the user's space
				n.rotation = atan2_f32(d.y, d.x) / DEG
				return nil, true
			}
		}
	case "jump": // Walker2D: jump(speed), only works while standing on something. Returns whether it jumped.
		if len(args) == 1 && n.kind == .Walker2D {
			if f, ok := ks.to_f64(args[0]); ok {
				if n.on_floor { n.velocity.y = -f32(f); n.on_floor = false; return true, true } // up, whatever the axis
				return false, true
			}
		}
	case "overlapping": // Zone2D: array of the bodies inside right now
		if len(args) == 0 && n.kind == .Zone2D {
			a := ks.new_array()
			for b in zone2d_inside(n) { append(&a.items, node_value(b)) }
			return a, true
		}
	case "set_cell":
		if n.kind == .TileMap && len(args) == 3 {
			x, ok1 := args[0].(i64); y, ok2 := args[1].(i64); id, ok3 := args[2].(i64)
			if ok1 && ok2 && ok3 { tm_set(n, int(x), int(y), int(id)); return nil, true }
		}
	case "erase_cell":
		if n.kind == .TileMap && len(args) == 2 {
			x, ok1 := args[0].(i64); y, ok2 := args[1].(i64)
			if ok1 && ok2 { tm_set(n, int(x), int(y), -1); return nil, true }
		}
	case "get_cell":
		if n.kind == .TileMap && len(args) == 2 {
			x, ok1 := args[0].(i64); y, ok2 := args[1].(i64)
			if ok1 && ok2 { return i64(tm_get(n, int(x), int(y))), true }
		}
	case "clear":
		if n.kind == .TileMap { tm_clear(n); return nil, true }
	case "local_to_map": // local position -> cell (as a Vec2 of whole numbers)
		if n.kind == .TileMap && len(args) == 1 {
			if p, ok := vec2_of(args[0]); ok { c := tm_local_to_map(n, dir_flip(p)); return ks.Vec2{f32(c.x), f32(c.y)}, true }
		}
	case "world_to_map": // world position -> cell (translation + scale only)
		if n.kind == .TileMap && len(args) == 1 {
			if p, ok := vec2_of(args[0]); ok {
				t := node_global_transform(n)
				sx, sy := max(abs(t.x.x), 0.0001), max(abs(t.y.y), 0.0001)
				pw := world_flip(p)
				c := tm_local_to_map(n, {(pw.x - t.o.x) / sx, (pw.y - t.o.y) / sy})
				return ks.Vec2{f32(c.x), f32(c.y)}, true
			}
		}
	case "map_to_local": // cell -> local position of the cell's centre
		if n.kind == .TileMap && len(args) == 1 {
			if p, ok := vec2_of(args[0]); ok { return ks.Vec2(dir_flip(Vec2{(p.x + 0.5) * n.tile_size.x, (p.y + 0.5) * n.tile_size.y})), true }
		}
	case "play":
		if n.kind == .AnimatedSprite2D {
			anim := n.animation
			if len(args) >= 1 { anim = args[0].(string) or_else anim }
			if !anim_play(n, anim, len(args) == 0) { ks.rt_error(it, 0, "no animation '%s' (animations = \"%s\")", anim, n.animations) }
			return nil, true
		}
	case "stop":
		if n.kind == .AnimatedSprite2D { n.playing = false; return nil, true }
	case "is_inside_tree": return n.in_tree, true
	case "set_texture", "load_texture":
		if len(args) == 1 { if s, ok := args[0].(string); ok { n.texture = load_texture(s); return n.texture != nil, true } }
	}
	return nil, false
}

// ---------------- class objects: `Sprite2D.new()` ----------------

class_vtable := ks.Native_VTable{call = class_call}

class_call :: proc(it: ^ks.Interp, self: ^ks.Native, name: string, args: []ks.Value) -> (ks.Value, bool) {
	if name == "new" {
		kind := Node_Kind(uintptr(self.data))
		return node_value(node_new(kind)), true
	}
	return nil, false
}

// ---------------- Input ----------------

input_native := ks.Native{class_name = "Input", vt = &input_vtable}
input_vtable := ks.Native_VTable{get = input_get, set = input_set, call = input_call}

input_get :: proc(self: ^ks.Native, name: string) -> (ks.Value, bool) {
	switch name {
	case "mouse_position": return ks.Vec2(world_flip(g.input.mouse_pos)), true
	case "mouse_delta": return ks.Vec2(dir_flip(g.input.mouse_delta)), true
	case "mouse_mode": return g.input.mouse_mode == "" ? "visible" : g.input.mouse_mode, true
	case "touch_count":
		c := 0
		for t in g.input.touches { if t.active && t.down { c += 1 } }
		return i64(c), true
	}
	return nil, false
}

// Input.mouse_mode = "visible" | "hidden" | "confined" (stays inside the window) | "captured" (hidden, endless movement: use mouse_delta)
input_set :: proc(self: ^ks.Native, name: string, v: ks.Value) -> bool {
	if name != "mouse_mode" { return false }
	mode, ok := v.(string)
	if !ok { return false }
	switch mode {
	case "visible", "hidden", "confined", "captured":
	case: return false
	}
	g.input.mouse_mode = strings.clone(mode)
	SDL.ShowCursor(mode == "visible" || mode == "confined" ? 1 : 0)
	SDL.SetWindowGrab(g.window, mode == "confined" || mode == "captured")
	SDL.SetRelativeMouseMode(mode == "captured" ? true : false)
	return true
}

input_call :: proc(it: ^ks.Interp, self: ^ks.Native, name: string, args: []ks.Value) -> (ks.Value, bool) {
	arg_s :: proc(a: []ks.Value) -> string { if len(a) > 0 { if s, ok := a[0].(string); ok { return s } }; return "" }
	switch name {
	case "is_action_pressed":       return action_down(arg_s(args)), true
	case "is_action_just_pressed":  return action_just_pressed(arg_s(args)), true
	case "is_action_just_released": return action_just_released(arg_s(args)), true
	case "is_key_pressed":          return key_down(arg_s(args)), true
	case "is_mouse_button_pressed": return g.input.mouse_down, true
	// Touch: index = finger slot (0 = first finger down). Positions are in viewport coordinates.
	case "is_touch_down", "is_touch_just_pressed", "is_touch_just_released", "get_touch_position":
		if len(args) != 1 { return nil, false }
		i, ok := args[0].(i64)
		if !ok || i < 0 || i >= MAX_TOUCHES { return nil, false }
		t := g.input.touches[i]
		switch name {
		case "is_touch_down":          return t.active && t.down, true
		case "is_touch_just_pressed":  return t.active && t.pressed, true
		case "is_touch_just_released": return t.active && t.released, true
		}
		return ks.Vec2(world_flip(t.pos)), true
	case "inject_touch": // test utility: pushes a REAL SDL finger event (id, x, y, "down"|"move"|"up")
		if len(args) == 4 && g.window != nil {
			id, ok1 := args[0].(i64)
			x, ok2 := ks.to_f64(args[1])
			y, ok3 := ks.to_f64(args[2])
			phase, ok4 := args[3].(string)
			if !(ok1 && ok2 && ok3 && ok4) { return nil, false }
			wx, wy: i32
			if g.renderer != nil { SDL.RenderLogicalToWindow(g.renderer, f32(x), f32(y), &wx, &wy) }
			w, h: i32
			SDL.GetWindowSize(g.window, &w, &h)
			ev: SDL.Event
			ev.tfinger = {type = phase == "down" ? .FINGERDOWN : phase == "up" ? .FINGERUP : .FINGERMOTION,
				fingerId = SDL.FingerID(id), x = f32(wx) / f32(w), y = f32(wy) / f32(h)}
			SDL.PushEvent(&ev)
			return nil, true
		}
	case "get_axis":
		if len(args) == 2 {
			neg, pos := args[0].(string) or_else "", args[1].(string) or_else ""
			return f64(action_strength(pos) - action_strength(neg)), true
		}
	case "get_vector":
		if len(args) == 4 {
			s :: proc(v: ks.Value) -> string { return v.(string) or_else "" }
			x := action_strength(s(args[1])) - action_strength(s(args[0]))
			y := action_strength(s(args[3])) - action_strength(s(args[2]))
			if y_up() { y = -y } // get_vector(left, right, up, down): up is +y in an upward axis
			v := ks.Vec2{x, y}
			if l := linalg_len(Vec2(v)); l > 1 { v /= l }
			return v, true
		}
	}
	return nil, false
}

// ---------------- Physics2D ----------------

physics2d_native := ks.Native{class_name = "Physics2D", vt = &physics2d_vtable}
physics2d_vtable := ks.Native_VTable{get = physics2d_get, set = physics2d_set, call = physics2d_call}

physics2d_get :: proc(self: ^ks.Native, name: string) -> (ks.Value, bool) {
	switch name {
	case "available": return PHYSICS2D_AVAILABLE, true
	case "gravity": return ks.Vec2(dir_flip(physics2d_gravity())), true
	}
	return nil, false
}

physics2d_set :: proc(self: ^ks.Native, name: string, v: ks.Value) -> bool {
	if name == "gravity" { if p, ok := vec2_of(v); ok { physics2d_set_gravity(dir_flip(p)); return true } }
	return false
}

// Physics2D.raycast(from, to, mask = all) -> null, or {position, normal, distance, node}
physics2d_call :: proc(it: ^ks.Interp, self: ^ks.Native, name: string, args: []ks.Value) -> (ks.Value, bool) {
	if name == "raycast" && (len(args) == 2 || len(args) == 3) {
		a0, ok1 := vec2_of(args[0])
		b0, ok2 := vec2_of(args[1])
		if !ok1 || !ok2 { return nil, true }
		a, b := world_flip(a0), world_flip(b0)
		mask := ALL_LAYERS
		if len(args) == 3 { m, ok := layers_of(args[2]); if !ok { return nil, true }; mask = m }
		pos, normal, node, hit := physics2d_raycast(a, b, mask)
		if !hit { return nil, true }
		d := ks.new_dict()
		ks.dict_set(d, "position", ks.Vec2(world_flip(pos)))
		ks.dict_set(d, "normal", ks.Vec2(dir_flip(normal)))
		ks.dict_set(d, "distance", f64(linalg_len(pos - a)))
		if node != nil { ks.dict_set(d, "node", &node.native) } else { ks.dict_set(d, "node", nil) }
		return d, true
	}
	return nil, false
}

// ---------------- Physics3D ----------------

physics3d_native := ks.Native{class_name = "Physics3D", vt = &physics3d_vtable}
physics3d_vtable := ks.Native_VTable{get = physics3d_get, set = physics3d_set, call = physics3d_call}

physics3d_get :: proc(self: ^ks.Native, name: string) -> (ks.Value, bool) {
	switch name {
	case "available": return PHYSICS3D_AVAILABLE, true
	case "gravity": return ks.Vec3(physics3d_gravity()), true
	}
	return nil, false
}

physics3d_set :: proc(self: ^ks.Native, name: string, v: ks.Value) -> bool {
	if name == "gravity" { if p, ok := vec3_of(v); ok { physics3d_set_gravity(p); return true } }
	return false
}

// Physics3D.raycast(from, to, mask = all) -> null, or {position, normal, distance, node}
physics3d_call :: proc(it: ^ks.Interp, self: ^ks.Native, name: string, args: []ks.Value) -> (ks.Value, bool) {
	if name == "raycast" && (len(args) == 2 || len(args) == 3) {
		a, ok1 := vec3_of(args[0])
		b, ok2 := vec3_of(args[1])
		if !ok1 || !ok2 { return nil, true }
		mask := ALL_LAYERS
		if len(args) == 3 { m, ok := layers_of(args[2]); if !ok { return nil, true }; mask = m }
		pos, normal, node, hit := physics3d_raycast(a, b, mask)
		if !hit { return nil, true }
		d := ks.new_dict()
		ks.dict_set(d, "position", ks.Vec3(pos))
		ks.dict_set(d, "normal", ks.Vec3(normal))
		ks.dict_set(d, "distance", f64(vlen(pos - a)))
		if node != nil { ks.dict_set(d, "node", &node.native) } else { ks.dict_set(d, "node", nil) }
		return d, true
	}
	return nil, false
}

// ---------------- Audio ----------------

audio_native := ks.Native{class_name = "Audio", vt = &audio_vtable}
audio_vtable := ks.Native_VTable{get = audio_get, set = audio_set, call = audio_call}

audio_get :: proc(self: ^ks.Native, name: string) -> (ks.Value, bool) {
	switch name {
	case "volume": return f64(audio.master), true
	case "available": return audio.ok, true
	}
	return nil, false
}

audio_set :: proc(self: ^ks.Native, name: string, v: ks.Value) -> bool {
	if name == "volume" { if f, ok := ks.to_f64(v); ok { audio.master = clamp(f32(f), 0, 2); return true } }
	return false
}

audio_call :: proc(it: ^ks.Interp, self: ^ks.Native, name: string, args: []ks.Value) -> (ks.Value, bool) {
	path_arg :: proc(it: ^ks.Interp, a: []ks.Value) -> ^Sound {
		if len(a) < 1 { return nil }
		p, ok := a[0].(string)
		if !ok { return nil }
		s := load_sound(p)
		if s == nil { ks.rt_error(it, 0, "cannot load sound '%s' (.wav / .ogg)", p) }
		return s
	}
	vol_arg :: proc(a: []ks.Value) -> f32 {
		if len(a) >= 2 { if f, ok := ks.to_f64(a[1]); ok { return f32(f) } }
		return 1
	}
	switch name {
	case "play":
		return i64(audio_play(path_arg(it, args), vol_arg(args), false, false)), true
	case "play_music":
		loop := true
		if len(args) >= 3 { loop = args[2].(bool) or_else true }
		return i64(audio_play(path_arg(it, args), vol_arg(args), loop, true)), true
	case "stop_music": audio_stop_music(); return nil, true
	case "stop_all": audio_stop_all(); return nil, true
	case "stop":
		if len(args) == 1 { if i, ok := args[0].(i64); ok { audio_stop(int(i)); return nil, true } }
	case "is_playing":
		if len(args) == 1 { if i, ok := args[0].(i64); ok { return audio_is_playing(int(i)), true } }
	}
	return nil, false
}

// ---------------- Locale (languages, docs/I18N.md) ----------------

locale_native := ks.Native{class_name = "Locale", vt = &locale_vtable}
locale_vtable := ks.Native_VTable{get = locale_get, set = locale_set, call = locale_call}

locale_get :: proc(self: ^ks.Native, name: string) -> (ks.Value, bool) {
	switch name {
	case "language": return ks.gc_string(strings.clone(i18n.locale)), true
	case "fallback": return ks.gc_string(strings.clone(i18n.fallback)), true
	case "available":
		a := ks.new_array()
		for c in i18n.codes { append(&a.items, ks.gc_string(strings.clone(c))) }
		return a, true
	}
	return nil, false
}

locale_set :: proc(self: ^ks.Native, name: string, v: ks.Value) -> bool {
	s, ok := v.(string)
	if !ok { return false }
	switch name {
	case "language": i18n_set_locale(s); return true
	case "fallback": i18n.fallback = strings.clone(s); i18n.version += 1; return true
	}
	return false
}

// Collects `{name}` values: a Dict (names) or an Array (positional) or loose extra arguments.
locale_fmt_args :: proc(args: []ks.Value, names: ^[dynamic]string, values: ^[dynamic]string) {
	for a in args {
		#partial switch x in a {
		case ^ks.Dict:
			for k in x.order { append(names, k); append(values, ks.to_string(x.items[k], context.temp_allocator)) }
		case ^ks.Array:
			for v in x.items { append(values, ks.to_string(v, context.temp_allocator)) }
		case:
			append(values, ks.to_string(a, context.temp_allocator))
		}
	}
}

// tr("key") / tr("key", {"name": "Ana"}) / tr("key", a, b) ; tr_n("key", count, ...) picks the plural form.
script_tr :: proc(args: []ks.Value, plural: bool) -> ks.Value {
	if len(args) < 1 { return nil }
	key, ok := args[0].(string)
	if !ok { return nil }
	names, values: [dynamic]string
	names.allocator, values.allocator = context.temp_allocator, context.temp_allocator
	rest := args[1:]
	count := f64(-1)
	if plural {
		if len(rest) < 1 { return ks.gc_string(strings.clone(key)) }
		count, _ = ks.to_f64(rest[0])
		append(&names, "n")
		append(&values, ks.to_string(rest[0], context.temp_allocator))
		rest = rest[1:]
	}
	locale_fmt_args(rest, &names, &values)
	text := i18n_tr(key, count, plural)
	return ks.gc_string(strings.clone(i18n_format(text, names[:], values[:])))
}

locale_call :: proc(it: ^ks.Interp, self: ^ks.Native, name: string, args: []ks.Value) -> (ks.Value, bool) {
	switch name {
	case "tr": return script_tr(args, false), true
	case "tr_n": return script_tr(args, true), true
	case "has": if len(args) == 1 { if k, ok := args[0].(string); ok { return i18n_has_key(k), true } }
	case "asset": if len(args) == 1 { if k, ok := args[0].(string); ok { return ks.gc_string(strings.clone(localized_path(normalize_path(k)))), true } }
	case "name": if len(args) == 1 { if c, ok := args[0].(string); ok { return ks.gc_string(strings.clone(language_name(c))), true } }
	case "reload":
		files: [dynamic]string
		for f in i18n.files { append(&files, f.path) }
		clear(&i18n.files)
		for f in files { i18n_load_file(f) }
		return nil, true
	}
	return nil, false
}

// ---------------- Game (engine singleton) ----------------

game_native := ks.Native{class_name = "Game", vt = &game_vtable}
game_vtable := ks.Native_VTable{get = game_get, set = game_set, call = game_call}

game_set :: proc(self: ^ks.Native, name: string, v: ks.Value) -> bool {
	if name == "paused" { if b, ok := v.(bool); ok { g.game_paused = b; return true } }
	return false
}

game_get :: proc(self: ^ks.Native, name: string) -> (ks.Value, bool) {
	switch name {
	case "root": return node_value(g.root), true
	case "time": return g.time, true
	case "paused": return g.game_paused, true
	case "fps": return f64(g.fps), true
	case "screen_size": return ks.Vec2(g.view_size), true
	case "touch_available": return SDL.GetNumTouchDevices() > 0, true
	case "gc_objects": return i64(ks.gc_object_count()), true     // live tracked script objects (arrays, dicts, strings...)
	case "gc_collections": return i64(ks.gc.collections), true
	}
	return nil, false
}

game_call :: proc(it: ^ks.Interp, self: ^ks.Native, name: string, args: []ks.Value) -> (ks.Value, bool) {
	switch name {
	case "quit": g.running = false; return nil, true
	case "gc_collect": ks.gc_request(); return nil, true // runs at the end of the frame (a script cannot collect mid-call)
	case "change_scene":
		if len(args) == 1 { if p, ok := args[0].(string); ok { g.pending_scene = strings.clone(p); return nil, true } }
	case "tween":
		// tween(node, "prop", target, duration, ease = "linear")
		if len(args) >= 4 {
			n := node_of(args[0])
			prop, ok1 := args[1].(string)
			dur, ok2 := ks.to_f64(args[3])
			if n == nil || !ok1 || !ok2 { ks.rt_error(it, 0, "tween(node, \"prop\", target, seconds, ease)"); return nil, true }
			ease := len(args) >= 5 ? args[4].(string) or_else "linear" : "linear"
			tw, err := tween_start(n, prop, args[2], f32(dur), ease)
			if err != "" { ks.rt_error(it, 0, "%s", err); return nil, true }
			return &tw.native, true
		}
	case "instantiate":
		if len(args) == 1 {
			if p, ok := args[0].(string); ok {
				n, err := load_scene(p)
				if err != "" { ks.rt_error(it, 0, "%s", err); return nil, true }
				return node_value(n), true
			}
		}
	}
	return nil, false
}

// ---------------- Nuvia (facts about the engine and the running game; read-only) ----------------

nuvia_native := ks.Native{class_name = "Nuvia", vt = &nuvia_vtable}
nuvia_vtable := ks.Native_VTable{get = nuvia_get}

nuvia_get :: proc(self: ^ks.Native, name: string) -> (ks.Value, bool) {
	switch name {
	// these texts belong to the engine: never give them to the garbage collector, it would free them
	case "version":      return ENGINE_VERSION, true
	case "platform":     return (ODIN_PLATFORM_SUBTARGET == .Android ? "android" : ODIN_OS == .Windows ? "windows" : ODIN_OS == .Linux ? "linux" : ODIN_OS == .Darwin ? "macos" : "other"), true
	case "project_name": return g.project.name, true
	case "is_editor":    return g.edit_mode, true
	case "fps":          return f64(g.fps), true
	}
	return nil, false
}

register_bindings :: proc() {
	it := &g.interp
	ks.set_global(it, "Nuvia", &nuvia_native)
	ks.set_global(it, "Konsole", &konsole_native)
	input_native.vt = &input_vtable
	ks.set_global(it, "Input", &input_native)
	ks.set_global(it, "Game", &game_native)
	ks.set_global(it, "Flux", &flux_global)
	audio_native.vt = &audio_vtable
	ks.set_global(it, "Audio", &audio_native)
	save_native.vt = &save_vtable
	ks.set_global(it, "Save", &save_native)
	locale_native.vt = &locale_vtable
	ks.set_global(it, "Locale", &locale_native)
	ks.register_builtin(it, "tr", proc(it: ^ks.Interp, a: []ks.Value) -> ks.Value { return script_tr(a, false) })
	ks.register_builtin(it, "tr_n", proc(it: ^ks.Interp, a: []ks.Value) -> ks.Value { return script_tr(a, true) })
	ks.set_global(it, "Physics3D", &physics3d_native)
	ks.set_global(it, "Physics2D", &physics2d_native)
	for k in Node_Kind {
		n := new(ks.Native)
		n^ = {class_name = "Class", data = rawptr(uintptr(k)), vt = &class_vtable}
		ks.set_global(it, NODE_KIND_NAMES[k], n)
	}
	ks.register_builtin(it, "Color", proc(it: ^ks.Interp, a: []ks.Value) -> ks.Value {
		if len(a) == 1 { if s, ok := a[0].(string); ok { if c, ok2 := color_from_hex(s); ok2 { return color_value(c) } } }
		r, _ := ks.arg_f(a, 0); gg, _ := ks.arg_f(a, 1); b, _ := ks.arg_f(a, 2)
		al, ok := ks.arg_f(a, 3)
		if !ok { al = 1 }
		return color_value({f32(r), f32(gg), f32(b), f32(al)})
	})
}

atan2_f32 :: proc(y, x: f32) -> f32 {
	// avoid importing core:math here twice; thin wrapper
	return atan2_impl(y, x)
}

format_error :: proc(format: string, args: ..any) -> string { return fmt.aprintf(format, ..args) }
