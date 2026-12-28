package engine

import "core:fmt"
import "core:math"
import "core:strings"
import ks "../kscript"

// Flux (docs/FLUX.md): things that change little by little, one after another or at the same time.
//
//   var f = Flux.new()                                 # starts by itself on the next frame
//   f.go(box, "position", Vec2(300, 100), 0.6).ease("out_back")
//   f.go(box, "color", "#ff6666", 0.6)                 # same stage -> at the same time as the move
//   f.wait(0.2)                                        # a stage of its own
//   f.go(box, "scale", Vec2(2, 2), 0.3).ease("out_bounce")
//   f.loop(3).yoyo()                                   # 3 plays, every other one backwards
//   f.finished.connect(self.on_done)
//
// Every method gives the Flux back, to go on with it. Game.tween(...) is a Flux of a single go().
//
// A Flux is a flat list of steps, each one with the number of its stage. Whatever a callback does to it (more steps, kill,
// restart) adds one to `changes`, and the update that called it looks again at everything.

Flux_Kind :: enum u8 { Go, Wait, Call }

Flux_Step :: struct {
	kind:     Flux_Kind,
	done:     bool,     // in this play
	has_from: bool,     // `from` is the value it had when the step began for the first time: every play starts there
	count:    int,      // how many numbers it moves: 1, 2 (Vec2), 3 (Vec3) or 4 (color)
	stage:    int,
	node:     ^Node,
	prop:     ^Prop,    // nil = `name` is a variable of its script, or "morph.smile"
	name:     string,
	from, to: [4]f32,
	delay, dur: f32,
	ease:     Ease,
	call:     ^ks.Callable,
}

Flux_State :: enum { Waiting, Playing, Paused, Done }

Flux :: struct {
	steps:     [dynamic]Flux_Step,
	last:      int,     // the stage that go() adds to
	state:     Flux_State,
	autostart: bool,
	stage:     int,     // the one that is playing
	time:      f32,     // since it began
	plays:     int,     // finished
	loops:     int,     // plays in all; 0 = without end
	yoyo:      bool,
	speed:     f32,
	tween:     bool,    // from Game.tween
	listed:    bool,    // it is in `fluxes`
	changes:   int,
	finished:  ^ks.Signal,
	native:    ks.Native,
}

fluxes: [dynamic]^Flux // the ones that are not over

flux_new :: proc(autostart: bool) -> ^Flux {
	f := new(Flux)
	f.speed, f.loops, f.autostart = 1, 1, autostart
	f.finished = ks.new_signal("finished")
	f.native = {class_name = "Flux", data = f, vt = flux_vtable()}
	ks.gc_track_native(&f.native, flux_finalize, size_of(Flux) + 100)
	flux_list(f)
	return f
}

// What a script can do with one.
flux_vtable :: proc() -> ^ks.Native_VTable {
	@(static) class: ks.Host_Class
	@(static) vt: ks.Native_VTable
	if vt.get == nil {
		class = {flux_props[:], flux_methods[:]}
		vt = ks.class_vtable(&class)
		vt.trace = flux_trace
	}
	return &vt
}

@(private = "file")
flux_list :: proc(f: ^Flux) { if !f.listed { f.listed = true; append(&fluxes, f) } }

// Its nodes stay in memory while somebody has the Flux, even when it is over: it can be played again.
@(private = "file")
flux_trace :: proc(self: ^ks.Native) {
	f := cast(^Flux)self.data
	ks.gc_mark_value(f.finished)
	for s in f.steps {
		if s.call != nil { ks.gc_mark_value(s.call) }
		if s.node != nil { ks.gc_mark_value(&s.node.native) }
	}
}

@(private = "file")
flux_finalize :: proc(self: ^ks.Native) {
	f := cast(^Flux)self.data
	for s in f.steps { delete(s.name) }
	delete(f.steps)
	free(f)
}

// ---------------- building ----------------

// A new stage, unless the last one is still empty.
@(private = "file")
flux_next_stage :: proc(f: ^Flux) { if n := len(f.steps); n > 0 && f.steps[n - 1].stage == f.last { f.last += 1 } }

// Moves a property of a node, or a variable of its script, to `target`.
flux_go :: proc(f: ^Flux, n: ^Node, name: string, target: ks.Value, seconds: f32) -> (problem: string) {
	p := find_prop(n.kind, name)
	now, found := flux_value(n, p, name)
	if !found { return fmt.tprintf("%s has no '%s'%s", ks.a_or_an(NODE_KIND_NAMES[n.kind]), name, did_you_mean_prop(n, name)) }
	if p != nil && .Read in p.flags { return fmt.tprintf("'%s' %s", name, ks.READ_ONLY) }
	range := p != nil && p.type == .Range // it goes from a least and a most to others
	_, count := parts_of(now, range)
	if count == 0 { return fmt.tprintf("'%s' cannot change little by little: only numbers, vectors and colors can", name) }
	to, given := parts_of(target, range)
	if given != count {
		WANTED := [5]string{"", "a number", "a Vec2", "a Vec3", "a color like \"#ff8800\" or [1.0, 0.5, 0.0, 1.0]"}
		return fmt.tprintf("'%s' %s", name, ks.must_be(range ? "a number or a Vec2" : WANTED[count], target))
	}
	append(&f.steps, Flux_Step{kind = .Go, stage = f.last, node = n, prop = p, name = p != nil ? "" : strings.clone(name), count = count, to = to, dur = max(seconds, 0)})
	f.changes += 1
	return ""
}

// A Flux with one step. It takes the place of the tween that was moving the same thing.
tween :: proc(n: ^Node, name: string, target: ks.Value, seconds: f32, ease := "linear") -> (f: ^Flux, problem: string) {
	e, known := ease_from_name(ease)
	if !known { return nil, ease_problem(ease) }
	f = flux_new(true)
	f.tween = true
	if problem = flux_go(f, n, name, target, seconds); problem != "" { f.state = .Done; return nil, problem }
	s := &f.steps[0]
	s.ease = e
	for old in fluxes {
		if old == f || !old.tween || old.state == .Done { continue }
		if o := &old.steps[0]; o.node == n && o.prop == s.prop && o.name == s.name { old.state = .Done }
	}
	return f, ""
}

// The numbers of a value that can change little by little. 0 = it is not one of those.
@(private = "file")
parts_of :: proc(v: ks.Value, range := false) -> (x: [4]f32, count: int) {
	if one, ok := ks.to_f64(v); ok && range { return {f32(one), f32(one), 0, 0}, one - one == 0 ? 2 : 0 }
	#partial switch t in v {
	case i64:     return {f32(t), 0, 0, 0}, 1
	case f64:     return {f32(t), 0, 0, 0}, t - t == 0 ? 1 : 0
	case ks.Vec2: return {t.x, t.y, 0, 0}, 2
	case ks.Vec3: return {t.x, t.y, t.z, 0}, 3
	case string, ^ks.Array: if c, ok := color_of(v); ok { return c, 4 }
	}
	return {}, 0
}

@(private = "file")
flux_value :: proc(n: ^Node, p: ^Prop, name: string) -> (v: ks.Value, found: bool) {
	if p != nil { return prop_get(n, p), true }
	if var := ks.field_of(n.native.instance, name); var != nil { return var^, true }
	return node_get_value(n, name)
}

@(private = "file")
did_you_mean_prop :: proc(n: ^Node, name: string) -> string {
	names := make([dynamic]string, context.temp_allocator)
	for p in PROPS { if n.kind in p.kinds { append(&names, p.name) } }
	if n.native.instance != nil { for f in n.native.instance.script.fields { append(&names, f.name) } }
	return ks.did_you_mean(name, names[:])
}

// ---------------- playing ----------------

// From the start. Back to where everything was the first time only if it is not a new beginning (`fresh`).
@(private = "file")
flux_rewind :: proc(f: ^Flux, fresh: bool) {
	last := flux_last_stage(f)
	f.stage, f.time = flux_backwards(f) ? last : 0, 0
	for &s in f.steps { s.done = false; if fresh { s.has_from = false } }
}

@(private = "file")
flux_backwards :: proc(f: ^Flux) -> bool { return f.yoyo && f.plays % 2 == 1 }

@(private = "file")
flux_last_stage :: proc(f: ^Flux) -> int { return len(f.steps) > 0 ? f.steps[len(f.steps) - 1].stage : 0 }

@(private = "file")
flux_length :: proc(f: ^Flux, stage: int) -> (seconds: f32) {
	for s in f.steps { if s.stage == stage && !flux_gone(s) { seconds = max(seconds, s.delay + s.dur) } }
	return
}

// Its node was freed: as if the step was not there.
@(private = "file")
flux_gone :: proc(s: Flux_Step) -> bool { return s.kind == .Go && s.node.freed }

update_fluxes :: proc(dt: f64) {
	for i in 0 ..< len(fluxes) { // the ones that callbacks make meanwhile start in the next frame
		f := fluxes[i]
		if f.state == .Waiting && f.autostart { f.state = .Playing; flux_rewind(f, true) }
		if f.state == .Playing && flux_goes_on(f) { flux_update(f, f32(dt) * f.speed) }
	}
	#reverse for f, i in fluxes { if f.state == .Done { f.listed = false; ordered_remove(&fluxes, i) } }
}

// While the game is paused, only the ones that move something with while_paused.
@(private = "file")
flux_goes_on :: proc(f: ^Flux) -> bool {
	if !g.game_paused { return true }
	for s in f.steps { if s.node != nil && !s.node.freed && goes_on(s.node) { return true } }
	return false
}

@(private = "file")
flux_update :: proc(f: ^Flux, dt: f32) {
	left := dt // what is left of the frame goes to the next stage
	played: f32 // how long the stages of this play that ended in this frame last
	again: for f.state == .Playing {
		f.time += left
		back := flux_backwards(f)
		length := flux_length(f, f.stage)
		changes := f.changes
		for i := 0; i < len(f.steps); i += 1 {
			s := &f.steps[i]
			if s.stage != f.stage || s.done { continue }
			if flux_gone(s^) { s.done = true; continue }
			at := f.time - (back ? length - s.delay - s.dur : s.delay) // backwards, the delay goes after
			if at < 0 { continue }
			s.done = at >= s.dur
			switch s.kind {
			case .Wait:
			case .Go: flux_move(s, s.dur > 0 ? min(at / s.dur, 1) : 1, back)
			case .Call:
				ks.call_callable(&g.interp, s.call, nil)
				if f.changes != changes { left = 0; continue again }
			}
		}
		if f.time < length { return }
		left = min(f.time - length, left)
		played += length
		f.time = 0
		last := flux_last_stage(f)
		if back ? f.stage > 0 : f.stage < last { f.stage += back ? -1 : 1; continue }

		f.plays += 1
		alone := len(f.steps) > 0
		for s in f.steps { alone &&= flux_gone(s) || s.kind == .Wait }
		if len(f.steps) == 0 || (f.loops != 0 && f.plays >= f.loops) || (f.loops == 0 && alone) {
			f.state = .Done
			ks.emit_signal(&g.interp, f.finished) // here it may be played again
			return
		}
		flux_rewind(f, false)
		if played <= 0 { return } // it takes no time: once per frame, or it would never end
		played = 0
	}
}

@(private = "file")
flux_move :: proc(s: ^Flux_Step, t: f32, back: bool) {
	if !s.has_from {
		now, _ := flux_value(s.node, s.prop, s.name)
		from, count := parts_of(now, s.prop != nil && s.prop.type == .Range)
		if count != s.count { s.done = true; return } // the variable is something else now
		s.from, s.has_from = from, true
	}
	k := ease_at(s.ease, t)
	x: [4]f32 = back ? s.to + (s.from - s.to) * k : s.from + (s.to - s.from) * k
	if t >= 1 { x = back ? s.from : s.to } // exactly there
	v: ks.Value
	switch s.count {
	case 1: v = f64(x[0])
	case 2: v = ks.Vec2(x.xy)
	case 3: v = ks.Vec3(x.xyz)
	case 4:
		if s.prop != nil && s.prop.type == .Color && s.prop.set == nil { (^Color)(uintptr(s.node) + s.prop.at)^ = x; return } // no list for each frame
		v = color_value(x)
	}
	if s.prop != nil { prop_set(s.node, s.prop, v, true); return }
	if !ks.set_variable(s.node.native.instance, s.name, v) { node_set(s.node, s.name, v, true) }
}

// ---------------- KScript ----------------

flux_object: Object

flux_global_methods := [?]ks.Host_Method{
	{use = "new(autostart: bool = true) -> Flux", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value { return &flux_new(a[0].(bool)).native }},
}

@(private = "file")
flux_props := [?]ks.Host_Prop{
	{name = "finished", get = proc(self: ^ks.Native) -> ks.Value { return (cast(^Flux)self.data).finished }},
	{name = "running", get = proc(self: ^ks.Native) -> ks.Value { f := cast(^Flux)self.data; return f.state == .Playing || (f.state == .Waiting && f.autostart) }},
	{name = "paused", get = proc(self: ^ks.Native) -> ks.Value { return (cast(^Flux)self.data).state == .Paused }},
	{name = "done", get = proc(self: ^ks.Native) -> ks.Value { return (cast(^Flux)self.data).state == .Done }},
}

@(private = "file")
flux_methods := [?]ks.Host_Method{
	{use = "go(node: Node, property: String, target, seconds: float) -> Flux", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value {
		n := node_arg(a[0], "go")
		if n == nil { return nil }
		if bad := flux_go(cast(^Flux)self.data, n, a[1].(string), a[2], f32(a[3].(f64))); bad != "" { ks.rt_error(it, 0, "go: %s", bad) }
		return self
	}},
	{use = "wait(seconds: float) -> Flux", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value {
		f := cast(^Flux)self.data
		flux_next_stage(f)
		append(&f.steps, Flux_Step{kind = .Wait, stage = f.last, dur = f32(max(a[0].(f64), 0))})
		flux_next_stage(f)
		f.changes += 1
		return self
	}},
	{use = "call(function: Callable) -> Flux", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value {
		f := cast(^Flux)self.data
		flux_next_stage(f)
		append(&f.steps, Flux_Step{kind = .Call, stage = f.last, call = a[0].(^ks.Callable)})
		flux_next_stage(f)
		f.changes += 1
		return self
	}},
	{use = "then() -> Flux", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value { flux_next_stage(cast(^Flux)self.data); return self }}, // what comes next waits for all the previous
	{use = "ease(name: String) -> Flux", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value {
		s := flux_last_go(it, cast(^Flux)self.data, "ease")
		if s == nil { return nil }
		e, known := ease_from_name(a[0].(string))
		if !known { ks.rt_error(it, 0, "ease: %s", ease_problem(a[0].(string))); return nil }
		s.ease = e
		return self
	}},
	{use = "delay(seconds: float) -> Flux", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value {
		if s := flux_last_go(it, cast(^Flux)self.data, "delay"); s != nil { s.delay = f32(max(a[0].(f64), 0)) }
		return self
	}},
	{use = "loop(times: int = 0) -> Flux", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value { (cast(^Flux)self.data).loops = int(max(a[0].(i64), 0)); return self }},
	{use = "yoyo() -> Flux", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value { (cast(^Flux)self.data).yoyo = true; return self }},
	{use = "speed(times: float) -> Flux", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value { (cast(^Flux)self.data).speed = f32(max(a[0].(f64), 0)); return self }},
	{use = "play() -> Flux", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value {
		f := cast(^Flux)self.data
		if f.state == .Paused { f.state = .Playing } else if f.state != .Playing { flux_restart(f) }
		return self
	}},
	{use = "pause() -> Flux", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value {
		f := cast(^Flux)self.data
		if f.state == .Playing { f.state = .Paused } else if f.state == .Waiting { f.autostart = false }
		f.changes += 1
		return self
	}},
	{use = "restart() -> Flux", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value { flux_restart(cast(^Flux)self.data); return self }},
	{use = "kill() -> Flux", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value { f := cast(^Flux)self.data; f.state = .Done; f.changes += 1; return self }},
}

@(private = "file")
flux_restart :: proc(f: ^Flux) {
	f.plays, f.state = 0, .Playing
	f.changes += 1
	flux_rewind(f, true)
	flux_list(f)
}

@(private = "file")
flux_last_go :: proc(it: ^ks.Interp, f: ^Flux, what: string) -> ^Flux_Step {
	if n := len(f.steps); n > 0 && f.steps[n - 1].kind == .Go { return &f.steps[n - 1] }
	ks.rt_error(it, 0, "%s() is for the go() that comes right before it", what)
	return nil
}

// ---------------- easing curves ----------------
//
// "linear", "in" / "out" / "in_out" (quad), or "<in|out|in_out>_<curve>".

Ease_Mode  :: enum u8 { Linear, In, Out, In_Out }
Ease_Curve :: enum u8 { Quad, Sine, Cubic, Quart, Expo, Back, Bounce, Elastic }
Ease :: struct { mode: Ease_Mode, curve: Ease_Curve }

@(private = "file") EASE_MODES  := [Ease_Mode]string{.Linear = "linear", .In = "in", .Out = "out", .In_Out = "in_out"}
@(private = "file") EASE_CURVES := [Ease_Curve]string{.Quad = "quad", .Sine = "sine", .Cubic = "cubic", .Quart = "quart", .Expo = "expo", .Back = "back", .Bounce = "bounce", .Elastic = "elastic"}

ease_from_name :: proc(name: string) -> (e: Ease, known: bool) {
	for m, mode in EASE_MODES {
		if name == m { return {mode, .Quad}, true }
		if mode == .Linear || !strings.has_prefix(name, m) || name[len(m)] != '_' { continue }
		for c, curve in EASE_CURVES { if name[len(m) + 1:] == c { return {mode, curve}, true } }
	}
	return
}

// The names that ease() and tween() take.
ease_names :: proc() -> []string {
	names := make([dynamic]string, context.temp_allocator)
	for m, mode in EASE_MODES {
		append(&names, m)
		if mode != .Linear { for c in EASE_CURVES { append(&names, fmt.tprintf("%s_%s", m, c)) } }
	}
	return names[:]
}

@(private = "file")
ease_problem :: proc(name: string) -> string {
	return fmt.tprintf("there is no ease '%s'%s. They are linear, in, out, in_out, and those three with _quad, _sine, _cubic, _quart, _expo, _back, _bounce or _elastic", name, ks.did_you_mean(name, ease_names()))
}

// `k` goes from 0 to 1.
ease_at :: proc(e: Ease, k: f32) -> f32 {
	switch e.mode {
	case .Linear: return k
	case .In:     return ease_in(e.curve, k)
	case .Out:    return 1 - ease_in(e.curve, 1 - k)
	case .In_Out: return k < 0.5 ? ease_in(e.curve, k * 2) / 2 : 1 - ease_in(e.curve, (1 - k) * 2) / 2
	}
	return k
}

@(private = "file")
ease_in :: proc(curve: Ease_Curve, k: f32) -> f32 {
	switch curve {
	case .Quad:  return k * k
	case .Sine:  return 1 - math.cos(k * math.PI / 2)
	case .Cubic: return k * k * k
	case .Quart: return k * k * k * k
	case .Expo:  return k == 0 ? 0 : math.pow(2, 10 * k - 10)
	case .Back:  BACK :: 1.70158; return (BACK + 1) * k * k * k - BACK * k * k
	case .Bounce:
		N :: 7.5625
		D :: 2.75
		x := 1 - k
		switch {
		case x < 1 / D:   return 1 - N * x * x
		case x < 2 / D:   x -= 1.5 / D; return 1 - (N * x * x + 0.75)
		case x < 2.5 / D: x -= 2.25 / D; return 1 - (N * x * x + 0.9375)
		case:             x -= 2.625 / D; return 1 - (N * x * x + 0.984375)
		}
	case .Elastic: return k == 0 || k == 1 ? k : -math.pow(2, 10 * k - 10) * math.sin((k * 10 - 10.75) * (2 * math.PI / 3))
	}
	return k
}
