package engine

import "core:fmt"
import "core:strconv"
import "core:strings"
import ks "../kscript"

// ---------------- AnimatedSprite2D ----------------
// A sprite sheet (hframes x vframes cells, row-major). Named animations are frame ranges:
//   animations = "idle:0-3,run:4-9"     (a single number "jump:10" is a one-frame range)

is_sprite :: proc(n: ^Node) -> bool { return n.kind == .Sprite2D || n.kind == .AnimatedSprite2D }

frame_count :: proc(n: ^Node) -> int { return max(n.hframes, 1) * max(n.vframes, 1) }

// size of one cell (or of the whole texture for a plain Sprite2D)
sprite_cell_size :: proc(n: ^Node) -> Vec2 {
	if n.texture == nil { return n.size != {} ? n.size : {32, 32} }
	if n.size != {} { return n.size }
	if n.kind == .AnimatedSprite2D { return n.texture.size / Vec2{f32(max(n.hframes, 1)), f32(max(n.vframes, 1))} }
	return n.texture.size
}

// uv rectangle (min, max) of the current frame
sprite_uv :: proc(n: ^Node) -> [2]Vec2 {
	if n.kind != .AnimatedSprite2D { return {{0, 0}, {1, 1}} }
	h, v := max(n.hframes, 1), max(n.vframes, 1)
	f := clamp(n.frame, 0, h * v - 1)
	cw, ch := 1 / f32(h), 1 / f32(v)
	x, y := f32(f % h) * cw, f32(f / h) * ch
	return {{x, y}, {x + cw, y + ch}}
}

// Parses "name:a-b" entries. Returns the range of `name`.
anim_lookup :: proc(n: ^Node, name: string) -> (from, to: int, ok: bool) {
	for entry in strings.split(n.animations, ",", context.temp_allocator) {
		e := strings.trim_space(entry)
		colon := strings.index_byte(e, ':')
		if colon < 0 || strings.trim_space(e[:colon]) != name { continue }
		range_ := strings.trim_space(e[colon + 1:])
		if dash := strings.index_byte(range_, '-'); dash >= 0 {
			a, ok1 := strconv.parse_int(strings.trim_space(range_[:dash]))
			b, ok2 := strconv.parse_int(strings.trim_space(range_[dash + 1:]))
			if ok1 && ok2 { return a, b, true }
		} else if a, ok1 := strconv.parse_int(range_); ok1 {
			return a, a, true
		}
		return 0, 0, false
	}
	return 0, 0, false
}

// Starts (or restarts) a named animation. "" plays the whole sheet.
anim_play :: proc(n: ^Node, name: string, restart := true) -> bool {
	from, to := 0, frame_count(n) - 1
	if name != "" {
		a, b, ok := anim_lookup(n, name)
		if !ok { return false }
		from, to = a, b
	}
	to = clamp(to, 0, frame_count(n) - 1)
	from = clamp(from, 0, to)
	if !restart && n.playing && n.animation == name { return true }
	n.animation = strings.clone(name)
	n.anim_start, n.anim_end = from, to
	n.anim_time = 0
	n.frame = from
	n.playing = true
	return true
}

update_animations :: proc(dt: f64) {
	d := dt
	if g.root != nil { walk_tree(g.root, anim_step, &d) }
}

@(private = "file")
anim_step :: proc(n: ^Node, data: rawptr) {
	if n.freed || !goes_on(n) { return }
	dt := (cast(^f64)data)^
	if n.pose != nil {
		if mesh_animation_step(n, f32(dt)) && n.sig_finished != nil { ks.emit_signal(&g.interp, n.sig_finished) }
		return
	}
	if n.kind != .AnimatedSprite2D || !n.playing { return }
	count := n.anim_end - n.anim_start + 1
	if count < 1 || n.fps <= 0 { return }
	n.anim_time += f32(dt)
	idx := int(n.anim_time * n.fps)
	if idx >= count {
		if n.loop_anim {
			period := f32(count) / n.fps
			for n.anim_time >= period { n.anim_time -= period }
			idx = min(int(n.anim_time * n.fps), count - 1)
		} else {
			idx = count - 1
			n.playing = false
		}
	}
	n.frame = n.anim_start + idx
	if !n.playing && n.sig_finished != nil { ks.emit_signal(&g.interp, n.sig_finished) }
}

// ---------------- Tween ----------------
// Game.tween(node, "position", Vec2(100, 0), 0.5, "out") -> Tween (signal `finished`, method kill()).
// Animates a float or Vec2 property from its current value. Eases: see flux.odin (linear, in/out/in_out, <mode>_<curve>).

Tween :: struct {
	node:   ^Node,
	prop:   string,
	from:   ks.Value,
	to:     ks.Value,
	dur, t: f32,
	ease:   string,
	sig:    ^ks.Signal,
	active: bool,
	native: ks.Native,
}

tweens: [dynamic]^Tween

tween_vtable := ks.Native_VTable{get = tween_get, call = tween_call, trace = tween_trace}

tween_trace :: proc(self: ^ks.Native) {
	tw := cast(^Tween)self.data
	ks.gc_mark_value(tw.sig)
	if tw.active && tw.node != nil { ks.gc_mark_value(&tw.node.native) } // a running tween keeps its target alive
}

// GC finalizer: nobody references this Tween (it is no longer in `tweens` and no script holds it).
tween_finalize :: proc(self: ^ks.Native) {
	tw := cast(^Tween)self.data
	delete(tw.prop)
	delete(tw.ease)
	free(tw)
}

tween_get :: proc(self: ^ks.Native, name: string) -> (ks.Value, bool) {
	tw := cast(^Tween)self.data
	switch name {
	case "finished": return tw.sig, true
	case "running": return tw.active, true
	}
	return nil, false
}

tween_call :: proc(it: ^ks.Interp, self: ^ks.Native, name: string, args: []ks.Value) -> (ks.Value, bool) {
	if name == "kill" { (cast(^Tween)self.data).active = false; return nil, true }
	return nil, false
}

tween_start :: proc(n: ^Node, prop: string, target: ks.Value, dur: f32, ease: string) -> (^Tween, string) {
	to := target
	from, ok := node_get_prop(&n.native, prop)
	if !ok { return nil, fmt.aprintf("cannot tween '%s' on %s", prop, NODE_KIND_NAMES[n.kind]) }
	_, to_vec := to.(ks.Vec2)
	_, from_vec := from.(ks.Vec2)
	_, to_vec3 := to.(ks.Vec3)
	_, from_vec3 := from.(ks.Vec3)
	if to_vec != from_vec || to_vec3 != from_vec3 { return nil, fmt.aprintf("tween '%s': target must be %s", prop, from_vec ? "a Vec2" : (from_vec3 ? "a Vec3" : "a number")) }
	if !to_vec && !to_vec3 {
		f, ok1 := ks.to_f64(from)
		t, ok2 := ks.to_f64(to)
		if !ok1 || !ok2 { return nil, fmt.aprintf("tween '%s': only floats, Vec2 and Vec3 are supported", prop) }
		if _, is_int := from.(i64); is_int { return nil, fmt.aprintf("tween '%s': integer properties are not supported", prop) }
		from, to = f, t
	}
	for old in tweens { if old.active && old.node == n && old.prop == prop { old.active = false } }
	tw := new(Tween)
	tw.node, tw.prop, tw.from, tw.to = n, strings.clone(prop), from, to
	tw.dur = max(dur, 0.0001)
	tw.ease = strings.clone(ease) // `ease` comes from a script string: never keep it
	tw.sig = ks.new_signal("finished")
	tw.active = true
	tw.native = ks.Native{class_name = "Tween", data = tw, vt = &tween_vtable}
	ks.gc_track_native(&tw.native, tween_finalize)
	append(&tweens, tw)
	return tw, ""
}

update_tweens :: proc(dt: f64) {
	for i := 0; i < len(tweens); i += 1 {
		tw := tweens[i]
		if !tw.active { continue }
		if tw.node.freed { tw.active = false; continue }
		if !goes_on(tw.node) { continue }
		tw.t += f32(dt)
		k := ease_apply(tw.ease, min(tw.t / tw.dur, 1))
		switch f in tw.from {
		case ks.Vec2:
			b := tw.to.(ks.Vec2)
			node_set_prop(&tw.node.native, tw.prop, f + (b - f) * k)
		case ks.Vec3:
			b := tw.to.(ks.Vec3)
			node_set_prop(&tw.node.native, tw.prop, f + (b - f) * k)
		case f64:
			b := tw.to.(f64)
			node_set_prop(&tw.node.native, tw.prop, f + (b - f) * f64(k))
		case bool, i64, string, ^ks.Array, ^ks.Dict, ^ks.Native, ^ks.Instance, ^ks.Callable, ^ks.Signal:
		}
		if tw.t >= tw.dur {
			tw.active = false
			ks.emit_signal(&g.interp, tw.sig)
		}
	}
	// drop finished tweens from the list (scripts may still hold the Tween value)
	for i := len(tweens) - 1; i >= 0; i -= 1 {
		if !tweens[i].active { unordered_remove(&tweens, i) }
	}
}
