package engine

import "core:fmt"
import "core:slice"
import "core:strings"
import SDL "vendor:sdl2"
import ks "../kscript"

// The global objects of the scripts: Input, Game, Audio, Physics2D... One row for each property and for each method; its text
// in `use` is what the arguments are checked against, what an error shows and what the editor tells (kscript/host.odin).
// Nodes are in props.odin and methods.odin; Save, Konsole and Flux, next to what they do.

Object :: struct { class: ks.Host_Class, vt: ks.Native_VTable, native: ks.Native }

add_object :: proc(o: ^Object, name: string, props: []ks.Host_Prop, methods: []ks.Host_Method) {
	o.class = {props, methods}
	o.vt = ks.class_vtable(&o.class)
	o.native = {class_name = name, vt = &o.vt}
	ks.set_global(&g.interp, name, &o.native)
}

@(private = "file") input_object, physics2d_object, physics3d_object, audio_object, locale_object, game_object, nuvia_object: Object

register_bindings :: proc() {
	it := &g.interp
	add_object(&input_object, "Input", input_props[:], input_methods[:])
	add_object(&physics2d_object, "Physics2D", physics2d_props[:], physics2d_methods[:])
	add_object(&physics3d_object, "Physics3D", physics3d_props[:], physics3d_methods[:])
	add_object(&audio_object, "Audio", audio_props[:], audio_methods[:])
	add_object(&locale_object, "Locale", locale_props[:], locale_methods[:])
	add_object(&game_object, "Game", game_props[:], game_methods[:])
	add_object(&nuvia_object, "Nuvia", nuvia_props[:], nil)
	add_object(&save_object, "Save", save_props[:], save_methods[:])
	add_object(&flux_object, "Flux", nil, flux_global_methods[:])
	konsole_register()

	// Sprite2D.new("Hero"): one for each type of node
	@(static) class: ks.Host_Class
	@(static) class_vt: ks.Native_VTable
	@(static) classes: [Node_Kind]ks.Native
	class = {methods = class_methods[:]}
	class_vt = ks.class_vtable(&class)
	for name, kind in NODE_KIND_NAMES {
		classes[kind] = {class_name = name, data = rawptr(uintptr(kind)), vt = &class_vt}
		ks.set_global(it, name, &classes[kind])
	}

	ks.register_builtin(it, "Color", proc(it: ^ks.Interp, a: []ks.Value) -> ks.Value { // Color("#ff8800"), Color(1.0, 0.5, 0.0, 1.0)
		c := Color{0, 0, 0, 1}
		ok := len(a) != 2
		if len(a) == 1 { c, ok = color_of(a[0]) } else {
			for v, i in a { f, is_number := ks.to_f64(v); ok &&= is_number && f - f == 0; c[i] = f32(f) }
		}
		if !ok { ks.rt_error(it, 0, "Color() needs a text like \"#ff8800\", or the amounts of red, green, blue and, if wanted, alpha (from 0.0 to 1.0)"); return nil }
		return color_value(c)
	}, 1, 4)
	ks.register_builtin(it, "tr", proc(it: ^ks.Interp, a: []ks.Value) -> ks.Value { return script_tr(it, a, false) }, 1)
	ks.register_builtin(it, "tr_n", proc(it: ^ks.Interp, a: []ks.Value) -> ks.Value { return script_tr(it, a, true) }, 2)
}

// GC: what the engine itself keeps alive.
gc_roots :: proc() {
	if g.root != nil { ks.gc_mark_value(&g.root.native) }
	for n in g.doomed { ks.gc_mark_value(&n.native) }
	for f in fluxes { ks.gc_mark_value(&f.native) }
	scenes_trace()
	physics3d_trace()
	physics2d_trace()
	konsole_trace()
	audio_trace()
}

@(private = "file")
class_methods := [?]ks.Host_Method{
	{use = "new(name: String = \"\") -> Node", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value {
		if nodes_full() { ks.rt_error(it, 0, "new: %s", TOO_MANY_NODES); return nil }
		n := node_new(Node_Kind(uintptr(self.data)))
		if name := a[0].(string); name != "" { if bad := node_rename(n, name); bad != "" { ks.rt_error(it, 0, "new: the name %s", bad); return nil } }
		return node_value(n)
	}},
}

// A text of the engine for a script, which gets its own copy.
@(private)
text_value :: proc(s: string) -> ks.Value { return s == "" ? "" : ks.gc_string(strings.clone(s)) }

// ---------------- Input ----------------

@(private = "file")
input_props := [?]ks.Host_Prop{
	{name = "mouse_position", get = proc(self: ^ks.Native) -> ks.Value { return world_flip(g.input.mouse_pos) }},
	{name = "mouse_delta", get = proc(self: ^ks.Native) -> ks.Value { return dir_flip(g.input.mouse_delta) }},
	{name = "mouse_mode", get = proc(self: ^ks.Native) -> ks.Value { return MOUSE_MODE_NAMES[g.input.mouse_mode] }, set = proc(self: ^ks.Native, v: ks.Value) -> string {
		s, is_text := v.(string)
		for name, mode in MOUSE_MODE_NAMES { if is_text && name == s { mouse_mode_set(mode); return "" } }
		return ks.must_be(one_of(slice.enumerated_array(&MOUSE_MODE_NAMES)), v)
	}},
	{name = "touch_count", get = proc(self: ^ks.Native) -> ks.Value {
		count := 0
		for t in g.input.touches { if t.active && t.down { count += 1 } }
		return i64(count)
	}},
}

@(private = "file")
input_methods := [?]ks.Host_Method{
	{use = "is_action_pressed(action: String) -> bool", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value { return action_down(known_action(a[0].(string))) }},
	{use = "is_action_just_pressed(action: String) -> bool", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value { return action_just_pressed(known_action(a[0].(string))) }},
	{use = "is_action_just_released(action: String) -> bool", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value { return action_just_released(known_action(a[0].(string))) }},
	{use = "get_axis(negative: String, positive: String) -> float", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value {
		return f64(action_strength(known_action(a[1].(string))) - action_strength(known_action(a[0].(string))))
	}},
	{use = "get_vector(left: String, right: String, up: String, down: String) -> Vec2", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value {
		s: [4]f32
		for &x, i in s { x = action_strength(known_action(a[i].(string))) }
		v := dir_flip({s[1] - s[0], s[3] - s[2]}) // up is +y when the axis goes up
		if l := linalg_len(v); l > 1 { v /= l }
		return v
	}},
	{use = "is_key_pressed(key: String) -> bool", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value { return key_down(a[0].(string)) }},
	{use = "is_mouse_button_pressed(button = \"left\") -> bool", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value {
		NAMES := [5]string{"left", "right", "middle", "x1", "x2"} // or a number from 0 to 4, in this order
		b := -1
		#partial switch x in a[0] {
		case i64: if x >= 0 && x < 5 { b = int(x) }
		case string: for name, i in NAMES { if strings.equal_fold(name, x) { b = i } }
		}
		if b < 0 { ks.rt_error(it, 0, "is_mouse_button_pressed: the button %s", ks.must_be(one_of(NAMES[:]), a[0])); return nil }
		return code_down(SDL.Scancode(PSEUDO_MOUSE + b))
	}},
	// Fingers: 0 is the first one that touched the screen
	{use = "is_touch_down(finger: int) -> bool", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value { t := touch_at(a[0].(i64)); return t.active && t.down }},
	{use = "is_touch_free(finger: int) -> bool", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value { t := touch_at(a[0].(i64)); return t.active && t.down && !t.taken }},
	{use = "is_touch_just_pressed(finger: int) -> bool", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value { t := touch_at(a[0].(i64)); return t.active && t.pressed }},
	{use = "is_touch_just_released(finger: int) -> bool", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value { t := touch_at(a[0].(i64)); return t.active && t.released }},
	{use = "get_touch_position(finger: int) -> Vec2", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value { return world_flip(touch_at(a[0].(i64)).pos) }},
	{use = "inject_touch(id: int, x: float, y: float, phase: String)", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value { // for tests: a real event, as if a finger did it
		kind: SDL.EventType
		switch a[3].(string) {
		case "down": kind = .FINGERDOWN
		case "move": kind = .FINGERMOTION
		case "up":   kind = .FINGERUP
		case: ks.rt_error(it, 0, "inject_touch: the phase %s", ks.must_be(`"down", "move" or "up"`, a[3])); return nil
		}
		if g.window == nil { return nil }
		wx, wy, w, h: i32
		SDL.GetWindowSize(g.window, &w, &h)
		if g.renderer != nil { SDL.RenderLogicalToWindow(g.renderer, f32(a[1].(f64)), f32(a[2].(f64)), &wx, &wy) }
		e: SDL.Event
		e.tfinger = {type = kind, fingerId = SDL.FingerID(a[0].(i64)), x = f32(wx) / f32(max(w, 1)), y = f32(wy) / f32(max(h, 1))}
		SDL.PushEvent(&e)
		return nil
	}},
}

@(private = "file")
touch_at :: proc(i: i64) -> Touch { return i >= 0 && i < MAX_TOUCHES ? g.input.touches[i] : {} }

// ---------------- Physics2D, Physics3D ----------------

@(private = "file")
physics2d_props := [?]ks.Host_Prop{
	{name = "available", get = proc(self: ^ks.Native) -> ks.Value { return PHYSICS2D_AVAILABLE }},
	{name = "gravity", get = proc(self: ^ks.Native) -> ks.Value { return dir_flip(physics2d_gravity()) }, set = proc(self: ^ks.Native, v: ks.Value) -> string {
		p, ok := v.(ks.Vec2)
		if !ok || p - p != {} { return ks.must_be("a Vec2", v) }
		physics2d_set_gravity(dir_flip(p))
		return ""
	}},
}

@(private = "file")
physics2d_methods := [?]ks.Host_Method{
	{use = "raycast(from: Vec2, to: Vec2, mask = null) -> Dict", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value {
		mask := mask_of(it, "raycast", a[2]) or_else 0
		if it.failed { return nil }
		from := world_flip(a[0].(ks.Vec2))
		place, normal, node, hit := physics2d_raycast(from, world_flip(a[1].(ks.Vec2)), mask)
		return hit ? hit_value(world_flip(place), dir_flip(normal), linalg_len(place - from), node) : nil
	}},
	{use = "near(where: Vec2, radius: float, mask = null) -> Array", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value {
		mask := mask_of(it, "near", a[2]) or_else 0
		if it.failed { return nil }
		return nodes_value(physics2d_near(world_flip(a[0].(ks.Vec2)), f32(a[1].(f64)), mask))
	}},
}

@(private = "file")
physics3d_props := [?]ks.Host_Prop{
	{name = "available", get = proc(self: ^ks.Native) -> ks.Value { return PHYSICS3D_AVAILABLE }},
	{name = "gravity", get = proc(self: ^ks.Native) -> ks.Value { return physics3d_gravity() }, set = proc(self: ^ks.Native, v: ks.Value) -> string {
		p, ok := v.(ks.Vec3)
		if !ok || p - p != {} { return ks.must_be("a Vec3", v) }
		physics3d_set_gravity(p)
		return ""
	}},
}

@(private = "file")
physics3d_methods := [?]ks.Host_Method{
	{use = "raycast(from: Vec3, to: Vec3, mask = null) -> Dict", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value {
		mask := mask_of(it, "raycast", a[2]) or_else 0
		if it.failed { return nil }
		from := a[0].(ks.Vec3)
		place, normal, node, hit := physics3d_raycast(from, a[1].(ks.Vec3), mask)
		return hit ? hit_value(place, normal, vlen(place - from), node) : nil
	}},
	{use = "near(where: Vec3, radius: float, mask = null) -> Array", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value {
		mask := mask_of(it, "near", a[2]) or_else 0
		if it.failed { return nil }
		return nodes_value(physics3d_near(a[0].(ks.Vec3), f32(a[1].(f64)), mask))
	}},
}

// The layers that a question is about: all of them when nothing is said.
@(private = "file")
mask_of :: proc(it: ^ks.Interp, what: string, v: ks.Value) -> (mask: u32, ok: bool) {
	if ks.is_null(v) { return ALL_LAYERS, true }
	bad: string
	mask, bad = layers_of(v)
	if bad != "" { ks.rt_error(it, 0, "%s: the mask %s", what, bad) }
	return mask, bad == ""
}

@(private = "file")
hit_value :: proc(place, normal: ks.Value, distance: f32, node: ^Node) -> ks.Value {
	d := ks.new_dict()
	ks.dict_set(d, "position", place)
	ks.dict_set(d, "normal", normal)
	ks.dict_set(d, "distance", f64(distance))
	ks.dict_set(d, "node", node_value(node))
	return d
}

// ---------------- Audio ----------------

@(private = "file")
volume_of :: proc(v: ks.Value, to: ^f32) -> string {
	f, ok := ks.to_f64(v)
	if !ok || f - f != 0 { return ks.must_be("a number from 0.0 to 2.0", v) }
	to^ = clamp(f32(f), 0, 2)
	return ""
}

// The sound of a file. One that cannot be heard is told, once.
@(private = "file")
sound_of :: proc(path: ks.Value) -> ^Sound {
	s := load_sound(path.(string))
	if s.frames == 0 { tell(true, "the sound %s %s", s.path, s.problem) }
	return s
}

@(private = "file")
audio_props := [?]ks.Host_Prop{
	{name = "available", get = proc(self: ^ks.Native) -> ks.Value { return audio.ok }},
	{name = "volume", get = proc(self: ^ks.Native) -> ks.Value { return f64(audio.master) }, set = proc(self: ^ks.Native, v: ks.Value) -> string { return volume_of(v, &audio.master) }},
	{name = "music_volume", get = proc(self: ^ks.Native) -> ks.Value { return f64(audio.music) }, set = proc(self: ^ks.Native, v: ks.Value) -> string { return volume_of(v, &audio.music) }},
	{name = "sound_volume", get = proc(self: ^ks.Native) -> ks.Value { return f64(audio.effects) }, set = proc(self: ^ks.Native, v: ks.Value) -> string { return volume_of(v, &audio.effects) }},
}

@(private = "file")
audio_methods := [?]ks.Host_Method{
	{use = "play(path: String, volume: float = 1.0, pitch: float = 1.0, loop: bool = false) -> int", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value {
		return i64(audio_play(sound_of(a[0]), f32(a[1].(f64)), f32(a[2].(f64)), a[3].(bool), false))
	}},
	{use = "play_at(path: String, where, volume: float = 1.0, pitch: float = 1.0, loop: bool = false, reach: float = 0.0) -> int", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value {
		place := Voice_Place{reach = f32(a[5].(f64))}
		#partial switch at in a[1] {
		case ks.Vec2: p := world_flip(at); place.kind, place.at = .World_2D, {p.x, p.y, 0}
		case ks.Vec3: place.kind, place.at = .World_3D, at
		case:
			n := node_of(a[1])
			if n == nil || !(is_2d(n) || is_3d(n)) { ks.rt_error(it, 0, "play_at needs a place: a Vec2, a Vec3 or a node that has a position, got %s", ks.type_name_of(a[1])); return nil }
			place = {kind = is_3d(n) ? .World_3D : .World_2D, node = n, at = voice_node_at(n), reach = place.reach}
		}
		return i64(audio_play(sound_of(a[0]), f32(a[2].(f64)), f32(a[3].(f64)), a[4].(bool), false, 0, place))
	}},
	{use = "play_music(path: String, volume: float = 1.0, loop: bool = true, fade: float = 0.0) -> int", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value {
		return i64(audio_play_music(sound_of(a[0]), f32(a[1].(f64)), a[2].(bool), f32(a[3].(f64))))
	}},
	{use = "stop(id: int, seconds: float = 0.0)", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value { audio_stop(int(a[0].(i64)), f32(a[1].(f64))); return nil }},
	{use = "stop_music(seconds: float = 0.0)", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value { audio_stop_music(f32(a[0].(f64))); return nil }},
	{use = "stop_all()", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value { audio_stop_all(); return nil }},
	{use = "is_playing(id: int) -> bool", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value { return audio_is_playing(int(a[0].(i64))) }},
	{use = "set_volume(id: int, volume: float, seconds: float = 0.0)", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value { audio_set_volume(int(a[0].(i64)), f32(a[1].(f64)), f32(a[2].(f64))); return nil }},
	{use = "set_pitch(id: int, pitch: float)", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value { audio_set_pitch(int(a[0].(i64)), f32(a[1].(f64))); return nil }},
}

// ---------------- Locale: the languages of a game (docs/I18N.md) ----------------

@(private = "file")
locale_props := [?]ks.Host_Prop{
	{name = "language", get = proc(self: ^ks.Native) -> ks.Value { return text_value(i18n.locale) }, set = proc(self: ^ks.Native, v: ks.Value) -> string {
		s, ok := v.(string)
		if !ok { return ks.must_be("the code of a language, like \"es\"", v) }
		i18n_set_locale(s)
		return ""
	}},
	{name = "fallback", get = proc(self: ^ks.Native) -> ks.Value { return text_value(i18n.fallback) }, set = proc(self: ^ks.Native, v: ks.Value) -> string {
		s, ok := v.(string)
		if !ok { return ks.must_be("the code of a language, like \"en\"", v) }
		i18n_set_fallback(s)
		return ""
	}},
	{name = "available", get = proc(self: ^ks.Native) -> ks.Value { return texts_value(i18n.codes[:]) }},
}

@(private = "file")
locale_methods := [?]ks.Host_Method{
	{use = "tr(key: String, ...) -> String", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value { return script_tr(it, a, false) }},
	{use = "tr_n(key: String, count: float, ...) -> String", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value { return script_tr(it, a, true) }},
	{use = "has(key: String) -> bool", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value { return i18n_has_key(a[0].(string)) }},
	{use = "asset(path: String) -> String", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value { return text_value(localized_path(normalize_path(a[0].(string)))) }},
	{use = "name(language: String) -> String", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value { return text_value(language_name(a[0].(string))) }},
	{use = "reload()", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value { i18n_reload(g.project); return nil }},
}

// tr("key"), tr("key", {"name": "Ana"}), tr("key", a, b); tr_n("key", count, ...) picks the plural form.
@(private = "file")
script_tr :: proc(it: ^ks.Interp, args: []ks.Value, plural: bool) -> ks.Value {
	what := plural ? "tr_n" : "tr"
	key, ok := args[0].(string)
	if !ok { ks.rt_error(it, 0, "%s: the key %s", what, ks.must_be("a String", args[0])); return nil }
	names, values := make([dynamic]string, context.temp_allocator), make([dynamic]string, context.temp_allocator)
	rest := args[1:]
	count := f64(-1)
	if plural {
		is_number: bool
		count, is_number = ks.to_f64(rest[0])
		if !is_number { ks.rt_error(it, 0, "tr_n: the count %s", ks.must_be("a number", rest[0])); return nil }
		append(&names, "n")
		append(&values, count == f64(i64(count)) ? fmt.tprintf("%d", i64(count)) : ks.to_string(rest[0]))
		rest = rest[1:]
	}
	for a in rest { // {name}: from a Dict. {0}, {1}...: from a list, or one after another
		#partial switch x in a {
		case ^ks.Dict:  for k in x.order { append(&names, k); append(&values, ks.to_string(x.items[k])) }
		case ^ks.Array: for v in x.items { append(&values, ks.to_string(v)) }
		case:           append(&values, ks.to_string(a))
		}
	}
	return text_value(i18n_format(i18n_tr(key, count, plural), names[:], values[:]))
}

// ---------------- Game ----------------

@(private)
game_props := [?]ks.Host_Prop{
	{name = "root", get = proc(self: ^ks.Native) -> ks.Value { return node_value(g.root) }},
	{name = "time", get = proc(self: ^ks.Native) -> ks.Value { return g.time }},
	{name = "paused", get = proc(self: ^ks.Native) -> ks.Value { return g.game_paused }, set = proc(self: ^ks.Native, v: ks.Value) -> string {
		b, ok := v.(bool)
		if !ok { return ks.must_be("true or false", v) }
		g.game_paused = b
		return ""
	}},
	{name = "speed", get = proc(self: ^ks.Native) -> ks.Value { return g.speed }, set = proc(self: ^ks.Native, v: ks.Value) -> string {
		f, ok := ks.to_f64(v)
		if !ok || !(f >= 0.01 && f <= 10) { return ks.must_be("a number from 0.01 to 10.0", v) } // with nothing, not even who has to bring it back would go on
		g.speed = f
		return ""
	}},
	{name = "fullscreen", get = proc(self: ^ks.Native) -> ks.Value { return window_full() }, set = proc(self: ^ks.Native, v: ks.Value) -> string {
		b, ok := v.(bool)
		if !ok { return ks.must_be("true or false", v) }
		if b != window_full() { window_set_full(b) }
		return ""
	}},
	{name = "background", get = proc(self: ^ks.Native) -> ks.Value { return color_value(g.background) }, set = proc(self: ^ks.Native, v: ks.Value) -> string {
		c, ok := color_of(v)
		if !ok { return ks.must_be("a color like \"#ff8800\" or [1.0, 0.5, 0.0, 1.0]", v) }
		g.background = c
		return ""
	}},
	{name = "fps", get = proc(self: ^ks.Native) -> ks.Value { return f64(g.fps) }},
	{name = "screen_size", get = proc(self: ^ks.Native) -> ks.Value { return g.view_size }},
	{name = "touch_available", get = proc(self: ^ks.Native) -> ks.Value { return SDL.GetNumTouchDevices() > 0 }},
	{name = "gc_objects", get = proc(self: ^ks.Native) -> ks.Value { return i64(ks.gc_object_count()) }}, // arrays, dictionaries, texts, nodes... that are alive
	{name = "gc_collections", get = proc(self: ^ks.Native) -> ks.Value { return i64(ks.gc.collections) }},
}

@(private = "file")
game_methods := [?]ks.Host_Method{
	{use = "quit()", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value { g.running = false; return nil }},
	{use = "change_scene(path: String)", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value { // when this frame ends
		if f := scene_file(a[0].(string)); f.error != "" { ks.rt_error(it, 0, "change_scene: %s", f.error); return nil }
		set_text(&g.pending_scene, a[0].(string))
		return nil
	}},
	{use = "instantiate(path: String) -> Node", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value {
		n, err := scene_by_script(it, a[0].(string))
		if err != "" { ks.rt_error(it, 0, "instantiate: %s", err); return nil }
		return node_value(n)
	}},
	{use = "preload(path)", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value { // a file, a folder, or a list of them
		list := a[0].(^ks.Array) or_else nil
		for v in list != nil ? list.items[:] : a[:1] {
			path, ok := v.(string)
			problem := ok ? preload(path) : ks.must_be("a path, like \"sounds/hit.wav\" or \"sounds\", or a list of them", v)
			if problem != "" { ks.rt_error(it, 0, "preload: %s", problem); return nil }
		}
		return nil
	}},
	{use = "tween(node: Node, property: String, target, seconds: float, ease: String = \"linear\") -> Flux", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value {
		n := node_arg(a[0], "tween")
		if n == nil { return nil }
		f, problem := tween(n, a[1].(string), a[2], f32(a[3].(f64)), a[4].(string))
		if problem != "" { ks.rt_error(it, 0, "tween: %s", problem); return nil }
		return &f.native
	}},
	{use = "gc_collect()", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value { ks.gc_request(); return nil }}, // when this frame ends
}

// ---------------- Nuvia: facts about the engine and the game that is running ----------------

@(private = "file")
nuvia_props := [?]ks.Host_Prop{
	// these texts are always there: they must not go to the garbage collector, it would free them
	{name = "version", get = proc(self: ^ks.Native) -> ks.Value { return ENGINE_VERSION }},
	{name = "platform", get = proc(self: ^ks.Native) -> ks.Value { return ODIN_PLATFORM_SUBTARGET == .Android ? "android" : ODIN_OS == .Windows ? "windows" : ODIN_OS == .Linux ? "linux" : ODIN_OS == .Darwin ? "macos" : "other" }},
	{name = "project_name", get = proc(self: ^ks.Native) -> ks.Value { return g.project.name }},
	{name = "is_editor", get = proc(self: ^ks.Native) -> ks.Value { return g.edit_mode }},
	{name = "fps", get = proc(self: ^ks.Native) -> ks.Value { return f64(g.fps) }},
}
