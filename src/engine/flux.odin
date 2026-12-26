package engine

import "core:fmt"
import "core:math"
import "core:strings"
import ks "../kscript"

// Flux: Nuvia's animation timeline for properties (KScript global `Flux`). A Flux is a list of STAGES that run one
// after another; the steps inside a stage run in parallel.
//
//   var f = Flux.new()                                 # starts by itself on the next frame
//   f.go(box, "position", Vec2(300, 100), 0.6).ease("out_back")
//   f.go(box, "color", [1, 0, 0, 1], 0.6)              # same stage -> in parallel with the move
//   f.then().wait(0.2)                                 # new stage, after a pause
//   f.then().go(box, "scale", Vec2(2, 2), 0.3).ease("out_bounce")
//   f.loop(3).yoyo()                                   # 3 plays, every other one reversed
//   f.finished.connect(self.on_done)
//
// Every method that builds returns the Flux itself (chainable). See docs/FLUX.md.
// Game.tween(...) is the one-liner for a single property; both share the same easing curves.

Flux_Kind :: enum { Prop, Wait, Call }
Flux_Val :: enum { Float, Vec, Vec3, Color }

Flux_Step :: struct {
	kind:             Flux_Kind,
	node:             ^Node,
	prop:             string,
	vk:               Flux_Val,
	from0, to0:       [4]f32, // values captured the first time the step starts (loops/yoyo reuse them)
	has_from:         bool,
	dur, delay, t:    f32,
	ease:             string,
	cb:               ^ks.Callable,
	began, done:      bool,
}

Flux_State :: enum { Idle, Playing, Paused, Done }

Flux :: struct {
	stages:    [dynamic][dynamic]Flux_Step,
	build:     int,   // stage that go() appends to
	cur:       int,   // stage being played
	state:     Flux_State,
	autostart: bool,
	loops:     int,   // total plays; 0 = forever
	play_n:    int,   // plays completed
	yoyo:      bool,
	speed:     f32,
	sig:       ^ks.Signal,
	native:    ks.Native,
}

fluxes: [dynamic]^Flux

flux_vtable := ks.Native_VTable{get = flux_get, call = flux_call, trace = flux_trace}

flux_trace :: proc(self: ^ks.Native) {
	f := cast(^Flux)self.data
	ks.gc_mark_value(f.sig)
	for stage in f.stages {
		for s in stage {
			if s.cb != nil { ks.gc_mark_value(s.cb) }
			if f.state != .Done && s.node != nil { ks.gc_mark_value(&s.node.native) }
		}
	}
}

flux_finalize :: proc(self: ^ks.Native) {
	f := cast(^Flux)self.data
	for stage in f.stages {
		for s in stage { delete(s.prop); delete(s.ease) }
		delete(stage)
	}
	delete(f.stages)
	free(f)
}

flux_new :: proc(autostart: bool) -> ^Flux {
	f := new(Flux)
	f.speed, f.loops, f.autostart = 1, 1, autostart
	f.sig = ks.new_signal("finished")
	append(&f.stages, make([dynamic]Flux_Step))
	f.native = ks.Native{class_name = "Flux", data = f, vt = &flux_vtable}
	ks.gc_track_native(&f.native, flux_finalize)
	append(&fluxes, f)
	return f
}

flux_get :: proc(self: ^ks.Native, name: string) -> (ks.Value, bool) {
	f := cast(^Flux)self.data
	switch name {
	case "finished": return f.sig, true
	case "running":  return f.state == .Playing || (f.state == .Idle && f.autostart), true
	case "paused":   return f.state == .Paused, true
	case "done":     return f.state == .Done, true
	}
	return nil, false
}

flux_last_step :: proc(f: ^Flux) -> ^Flux_Step {
	st := &f.stages[f.build]
	return len(st) == 0 ? nil : &st[len(st) - 1]
}

flux_new_stage :: proc(f: ^Flux) {
	if len(f.stages[f.build]) > 0 { append(&f.stages, make([dynamic]Flux_Step)); f.build = len(f.stages) - 1 }
}

flux_call :: proc(it: ^ks.Interp, self: ^ks.Native, name: string, args: []ks.Value) -> (ks.Value, bool) {
	f := cast(^Flux)self.data
	num :: proc(v: ks.Value) -> (f32, bool) { x, ok := ks.to_f64(v); return f32(x), ok }
	arg_num :: proc(args: []ks.Value, i: int) -> (f32, bool) {
		if len(args) != 1 { return 0, false }
		x, ok := ks.to_f64(args[i])
		return f32(x), ok
	}
	switch name {
	case "go":
		if len(args) != 4 { ks.rt_error(it, 0, "go(node, \"property\", target, seconds)"); return self, true }
		n := node_of(args[0])
		prop, ok1 := args[1].(string)
		dur, ok2 := num(args[3])
		if n == nil || !ok1 || !ok2 { ks.rt_error(it, 0, "go(node, \"property\", target, seconds): invalid node, property or duration"); return self, true }
		if _, ok := node_get_prop(&n.native, prop); !ok { ks.rt_error(it, 0, "go: %s has no property '%s'", NODE_KIND_NAMES[n.kind], prop); return self, true }
		s := Flux_Step{kind = .Prop, node = n, prop = strings.clone(prop), dur = max(dur, 0), ease = strings.clone("linear")}
		if v, ok := flux_convert(args[2], &s); !ok { ks.rt_error(it, 0, "go '%s': target must be a number, a Vec2, a Vec3 or a color like \"#ff8800\"", prop); delete(s.prop); delete(s.ease); return self, true } else { s.to0 = v }
		append(&f.stages[f.build], s)
	case "wait":
		d, ok := arg_num(args, 0)
		if !ok { ks.rt_error(it, 0, "wait(seconds)"); return self, true }
		flux_new_stage(f)
		append(&f.stages[f.build], Flux_Step{kind = .Wait, dur = max(d, 0), ease = strings.clone("linear")})
		flux_new_stage(f)
	case "call":
		cb: ^ks.Callable
		if len(args) == 1 { cb, _ = args[0].(^ks.Callable) }
		if cb == nil { ks.rt_error(it, 0, "call(callable), e.g. f.call(self.on_hit)"); return self, true }
		flux_new_stage(f)
		append(&f.stages[f.build], Flux_Step{kind = .Call, cb = cb, ease = strings.clone("linear")})
		flux_new_stage(f)
	case "then": flux_new_stage(f)
	case "ease":
		s := flux_last_step(f)
		e: string
		ok := false
		if len(args) == 1 { e, ok = args[0].(string) }
		if s == nil || s.kind != .Prop || !ok { ks.rt_error(it, 0, "ease(\"name\") applies to the last go(...)"); return self, true }
		if !ease_known(e) { ks.rt_error(it, 0, "unknown ease '%s' (see docs/FLUX.md: linear, in/out/in_out, sine, cubic, quart, expo, back, bounce, elastic)", e); return self, true }
		delete(s.ease)
		s.ease = strings.clone(e)
	case "delay":
		s := flux_last_step(f)
		d, ok := arg_num(args, 0)
		if s == nil || !ok { ks.rt_error(it, 0, "delay(seconds) applies to the last go(...)"); return self, true }
		s.delay = max(d, 0)
	case "loop":
		n := 0
		if len(args) == 1 { if v, ok := args[0].(i64); ok { n = int(max(v, 0)) } }
		f.loops = n
	case "yoyo": f.yoyo = true
	case "speed":
		if v, ok := arg_num(args, 0); ok { f.speed = max(v, 0) }
	case "play":
		if f.state == .Done { flux_reset(f) }
		f.state = .Playing
	case "pause": if f.state == .Playing { f.state = .Paused }
	case "restart":
		flux_reset(f)
		f.state = .Playing
	case "kill": f.state = .Done
	case: return nil, false
	}
	return self, true
}

flux_reset :: proc(f: ^Flux) {
	f.cur, f.play_n = 0, 0
	for &stage in f.stages { for &s in stage { s.began, s.done, s.t, s.has_from = false, false, 0, false } }
}

flux_convert :: proc(v: ks.Value, s: ^Flux_Step) -> (out: [4]f32, ok: bool) {
	#partial switch x in v {
	case f64: s.vk = .Float; return {f32(x), 0, 0, 0}, true
	case i64: s.vk = .Float; return {f32(x), 0, 0, 0}, true
	case ks.Vec2: s.vk = .Vec; return {x.x, x.y, 0, 0}, true
	case string: // "#ff8800", like everywhere else
		c, good := color_from_hex(x)
		s.vk = .Color
		return ([4]f32)(c), good
	case ks.Vec3: s.vk = .Vec3; return {x.x, x.y, x.z, 0}, true
	case ^ks.Array:
		if len(x.items) == 4 {
			for i in 0 ..< 4 { d, good := ks.to_f64(x.items[i]); if !good { return {}, false }; out[i] = f32(d) }
			s.vk = .Color
			return out, true
		}
	}
	return {}, false
}

flux_read :: proc(s: ^Flux_Step) -> (out: [4]f32, ok: bool) {
	cur, got := node_get_prop(&s.node.native, s.prop)
	if !got { return {}, false }
	probe := Flux_Step{}
	out, ok = flux_convert(cur, &probe)
	if ok && probe.vk != s.vk { return {}, false }
	return
}

flux_write :: proc(s: ^Flux_Step, v: [4]f32) {
	switch s.vk {
	case .Float: node_set_prop(&s.node.native, s.prop, f64(v.x))
	case .Vec:   node_set_prop(&s.node.native, s.prop, ks.Vec2{v.x, v.y})
	case .Vec3:  node_set_prop(&s.node.native, s.prop, ks.Vec3{v.x, v.y, v.z})
	case .Color:
		a := ks.new_array()
		for i in 0 ..< 4 { append(&a.items, f64(v[i])) }
		node_set_prop(&s.node.native, s.prop, a)
	}
}

// Advances one step by `dt`; returns the time left over once it finished (so stages chain without losing time).
flux_step :: proc(f: ^Flux, s: ^Flux_Step, dt: f32, reverse: bool) -> (left: f32) {
	switch s.kind {
	case .Wait:
		s.t += dt
		if s.t >= s.dur { s.done = true; return s.t - s.dur }
		return -1
	case .Call:
		s.done = true
		if s.cb != nil { ks.call_callable(&g.interp, s.cb, nil) }
		return dt
	case .Prop:
		if s.node.freed { s.done = true; return dt }
		s.t += dt
		if s.t < s.delay { return -1 }
		if !s.began {
			s.began = true
			if !s.has_from {
				from, ok := flux_read(s)
				if !ok { s.done = true; return dt }
				s.from0, s.has_from = from, true
			}
		}
		a, b := s.from0, s.to0
		if reverse { a, b = b, a }
		k: f32 = 1
		run := s.t - s.delay
		if s.dur > 0 { k = ease_apply(s.ease, min(run / s.dur, 1)) }
		out: [4]f32
		for i in 0 ..< 4 { out[i] = a[i] + (b[i] - a[i]) * k }
		flux_write(s, out)
		if run >= s.dur { s.done = true; return run - s.dur }
		return -1
	}
	return -1
}

// While the game is paused: only the timelines that move something with while_paused.
flux_goes_on :: proc(f: ^Flux) -> bool {
	if !g.game_paused { return true }
	for stage in f.stages { for s in stage { if s.node != nil && !s.node.freed && goes_on(s.node) { return true } } }
	return false
}

update_fluxes :: proc(dt: f64) {
	for i := 0; i < len(fluxes); i += 1 {
		f := fluxes[i]
		if f.state == .Idle && f.autostart { f.state = .Playing }
		if f.state != .Playing || !flux_goes_on(f) { continue }
		rem := f32(dt) * f.speed
		guard := 0
		for f.state == .Playing && guard < 4096 {
			guard += 1
			stage := &f.stages[f.cur]
			if len(stage) == 0 { flux_stage_done(f); continue }
			rev := f.yoyo && f.play_n % 2 == 1
			least: f32 = max(f32)
			all := true
			for &s in stage {
				if s.done { continue }
				left := flux_step(f, &s, rem, rev)
				if left < 0 { all = false } else { least = min(least, left) }
			}
			if !all { break }
			rem = least == max(f32) ? 0 : least
			flux_stage_done(f)
		}
	}
	for i := len(fluxes) - 1; i >= 0; i -= 1 {
		if fluxes[i].state == .Done { unordered_remove(&fluxes, i) }
	}
}

flux_stage_done :: proc(f: ^Flux) {
	f.cur += 1
	if f.cur < len(f.stages) { return }
	f.play_n += 1
	empty := true
	for stage in f.stages { if len(stage) > 0 { empty = false } }
	if empty { f.state = .Done; ks.emit_signal(&g.interp, f.sig); return }
	if f.loops != 0 && f.play_n >= f.loops {
		f.state = .Done
		ks.emit_signal(&g.interp, f.sig)
		return
	}
	// next play: keep captured start values (so loops repeat the same motion), only rewind the timers
	f.cur = 0
	for &stage in f.stages { for &s in stage { s.began, s.done, s.t = false, false, 0 } }
}

// ---------------- easing curves ----------------
// "linear", "in" / "out" / "in_out" (quadratic), or "<in|out|in_out>_<curve>" with curve = sine cubic quart expo back
// bounce elastic (also quad).

ease_curves :: [?]string{"quad", "sine", "cubic", "quart", "expo", "back", "bounce", "elastic"}

ease_known :: proc(name: string) -> bool {
	if name == "linear" || name == "in" || name == "out" || name == "in_out" { return true }
	_, curve := ease_split(name)
	for c in ease_curves { if c == curve { return true } }
	return false
}

ease_split :: proc(name: string) -> (mode: string, curve: string) {
	if strings.has_prefix(name, "in_out_") { return "in_out", name[7:] }
	if strings.has_prefix(name, "in_") { return "in", name[3:] }
	if strings.has_prefix(name, "out_") { return "out", name[4:] }
	return "", ""
}

ease_in_curve :: proc(curve: string, k: f32) -> f32 {
	PI :: math.PI
	switch curve {
	case "quad":   return k * k
	case "sine":   return 1 - math.cos(k * PI / 2)
	case "cubic":  return k * k * k
	case "quart":  return k * k * k * k
	case "expo":   return k == 0 ? 0 : math.pow(2, 10 * k - 10)
	case "back":   c1 :: 1.70158; c3 :: c1 + 1; return c3 * k * k * k - c1 * k * k
	case "bounce": return 1 - ease_out_curve("bounce", 1 - k)
	case "elastic":
		if k == 0 || k == 1 { return k }
		return -math.pow(2, 10 * k - 10) * math.sin((k * 10 - 10.75) * (2 * PI / 3))
	}
	return k
}

ease_out_curve :: proc(curve: string, k: f32) -> f32 {
	PI :: math.PI
	switch curve {
	case "bounce":
		n1 :: 7.5625; d1 :: 2.75
		switch {
		case k < 1 / d1:   return n1 * k * k
		case k < 2 / d1:   x := k - 1.5 / d1;   return n1 * x * x + 0.75
		case k < 2.5 / d1: x := k - 2.25 / d1;  return n1 * x * x + 0.9375
		case:              x := k - 2.625 / d1; return n1 * x * x + 0.984375
		}
	case "elastic":
		if k == 0 || k == 1 { return k }
		return math.pow(2, -10 * k) * math.sin((k * 10 - 0.75) * (2 * PI / 3)) + 1
	}
	return 1 - ease_in_curve(curve, 1 - k)
}

ease_apply :: proc(name: string, k: f32) -> f32 {
	switch name {
	case "linear": return k
	case "in":     return k * k
	case "out":    return 1 - (1 - k) * (1 - k)
	case "in_out": return k < 0.5 ? 2 * k * k : 1 - 2 * (1 - k) * (1 - k)
	}
	mode, curve := ease_split(name)
	switch mode {
	case "in":     return ease_in_curve(curve, k)
	case "out":    return ease_out_curve(curve, k)
	case "in_out":
		if k < 0.5 { return ease_in_curve(curve, k * 2) / 2 }
		return 1 - ease_in_curve(curve, (1 - k) * 2) / 2
	}
	return k
}

// Flux global: Flux.new(autostart = true)
flux_global_call :: proc(it: ^ks.Interp, self: ^ks.Native, name: string, args: []ks.Value) -> (ks.Value, bool) {
	if name == "new" {
		auto := true
		if len(args) >= 1 { auto = args[0].(bool) or_else true }
		return &flux_new(auto).native, true
	}
	return nil, false
}
flux_global_vtable := ks.Native_VTable{call = flux_global_call}
flux_global := ks.Native{class_name = "Flux", vt = &flux_global_vtable}

_ :: fmt
