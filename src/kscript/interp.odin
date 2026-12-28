package kscript

import "base:runtime"
import "core:fmt"
import "core:hash"
import "core:math"
import "core:strings"
import "core:time"

// Runs scripts by walking their syntax tree. Names were already worked out by resolve.odin: the variables of a function are
// places in `stack`, the ones of a script are places in Instance.fields.
//
// A mistake in a script never stops the game: rt_error() marks it, everything unwinds to where the host came in
// (call_method, emit_signal...), it is reported there and the host goes on.

MAX_CALL_DEPTH :: 1000
MAX_STEPS      :: 20_000_000 // loop turns and calls of one top-level call; guards against infinite loops
MAX_TIME       :: 10.0       // its seconds, for the loops that do a lot in each turn
MAX_GARBAGE    :: 8_000_000  // what one top-level call may leave behind (gc.since), some 256 MB: nothing is collected until it ends
STACK_VALUES   :: 64 * 1024  // variables and arguments of all the calls in progress
NATIVE_STACK   :: 512 * 1024 // bytes of the thread's stack scripts may use (the host can allow more: Interp.native_stack)

Global :: struct { value: Value }

Frame :: struct {
	self:   ^Instance,
	fn:     ^Func_Decl, // nil: initial values of a script, or a loose expression
	script: ^Script,
	base:   int, // place of its first variable
	line:   int, // of the call it is making (and, while debugging, of the statement it runs)
}

Flow :: enum u8 { Normal, Break, Continue, Return, Failed }

Interp :: struct {
	globals:  map[string]^Global,
	scripts:  map[string]^Script,
	stack:    []Value,
	top:      int,       // first free place of `stack`
	base:     int,       // of the function that is running
	self:     ^Instance, // whose code it is
	frames:   [dynamic]Frame,
	depth:    int, // calls in progress
	steps:    int,
	look:     int,       // the step in which the clock is looked at
	looked:   time.Tick, // when it was
	spent:    f64,       // seconds until then
	max_steps, max_garbage: int,
	most:     int,       // gc.since cannot go past here in this call
	ret:      Value,
	failed:   bool,
	give_up:  bool, // the error is one of those that end the whole call, not only the function where it happens
	error:    string,         // "path:line: message", and who called it
	kind:     u64,            // of that error: its line, and what it says but for the names and numbers in it
	reported: map[string]int, // errors already shown and how many times each one happened
	alike:    map[u64]Alike,  // how many different ones of each kind
	memory:   runtime.Allocator, // for what is kept of an error: it may happen while the one of the context is only for a while
	native_top:   uintptr, // where the thread's stack was when the host came in
	native_stack: int,
	builtin:  string, // the function of builtins.odin that is running, for its messages
	// host hooks
	on_print: proc(msg: string),
	on_error: proc(msg: string),
	on_warn:  proc(msg: string),
	// GC: the host marks its own roots here with gc_mark_value (engine: node tree, tweens)
	gc_roots: proc(),
	dbg:      Debug, // breakpoints and stepping (debug.odin); inactive unless the host sets `dbg.pause`
}

interp_init :: proc(it: ^Interp) {
	for &c, i in ascii { c = u8(i) }
	it.stack = make([]Value, STACK_VALUES)
	it.frames = make([dynamic]Frame, 0, 64)
	it.memory = context.allocator
	it.reported, it.alike = make(map[string]int), make(map[u64]Alike)
	it.native_stack, it.max_steps, it.max_garbage = NATIVE_STACK, MAX_STEPS, MAX_GARBAGE
	it.on_print = proc(msg: string) { fmt.println(msg) }
	it.on_error = proc(msg: string) { fmt.eprintln("error:", msg) }
	it.on_warn = proc(msg: string) { fmt.eprintln("warning:", msg) }
	register_builtins(it)
}

set_global :: proc(it: ^Interp, name: string, v: Value) {
	if g, ok := it.globals[name]; ok { g.value = v; return } // scripts keep the address
	g := new(Global)
	g.value = v
	it.globals[name] = g
}

// `least` and `most` arguments (-1 = any number): the check and its message are the same for all.
register_builtin :: proc(it: ^Interp, name: string, fn: Builtin_Proc, least := 0, most := -1) {
	c := new(Callable)
	c^ = {name = name, builtin = fn, least = least, most = most}
	set_global(it, name, c)
}

// line = 0: the call in progress.
rt_error :: proc(it: ^Interp, line: int, format: string, args: ..any) {
	if it.failed { return }
	it.failed = true
	sb := strings.builder_make(it.memory)
	f := cur_frame(it)
	at := line > 0 || f == nil ? line : f.line
	if f != nil && f.script != nil && f.script.path != "" { fmt.sbprintf(&sb, "%s:%d: ", f.script.path, at) } // a loose expression: whoever asked for it knows where it is
	fmt.sbprintf(&sb, format, ..args)
	for i := len(it.frames) - 2; i >= max(0, len(it.frames) - 5); i -= 1 {
		c := it.frames[i]
		if c.fn != nil && c.line > 0 { fmt.sbprintf(&sb, "\n    called from %s:%d, in %s()", c.script.path, c.line, c.fn.name) }
	}
	it.error = strings.to_string(sb)
	it.kind = kind_of(f != nil && f.script != nil ? f.script.path : "", at, format, it.error)
}

// What is wrong in the same way in the same line: `font_size = 41.5` in one frame, `font_size = 41.6` in the next one.
kind_of :: proc(path: string, line: int, format, text: string) -> u64 {
	kind := hash.fnv64a(transmute([]u8)path) + u64(line)
	for i := 0; i + 3 < len(format); i += 1 { // "%s: %s" has no words of its own
		if is_letter(format[i]) && is_letter(format[i + 1]) && is_letter(format[i + 2]) { return hash.fnv64a(transmute([]u8)format, kind) }
	}
	for c in transmute([]u8)text { if !is_digit(c) && c != '.' && c != '-' { kind = (kind ~ u64(c)) * 0x100000001b3 } }
	return kind
}
@(private = "file") is_letter :: proc(c: u8) -> bool { return (c | 32) >= 'a' && (c | 32) <= 'z' }

// Where the host came in: the error, if there was one, ends here. The same one every frame would flood the log: it is shown
// once, and again when it has happened 100, 1000... times.
report_if_failed :: proc(it: ^Interp) {
	if !it.failed { return }
	defer if !it.give_up || it.depth == 0 { it.failed, it.give_up = false, false }
	if it.error == "" { return } // already said, on its way out
	context.allocator = it.memory // for who shows it, too
	defer { delete(it.error); it.error = "" }
	before, known := &it.reported[it.error]
	if !known { warn_once(it, it.error, it.kind, MOST_ALIKE, true); return }
	before^ += 1
	for n := 100; n <= before^; n *= 10 { if n == before^ { it.on_error(fmt.tprintf("%s (%d times so far)", it.error, n)) } }
}

Alike :: struct { count: int, last: time.Tick }
MOST_ALIKE :: 10 // of the same line, with another name or another number in them, one after another

// Something odd that is no reason to stop the script: it is said once for each line of code.
warn :: proc(it: ^Interp, format: string, args: ..any) {
	place, text := place_now(it), fmt.tprintf(format, ..args)
	warn_once(it, strings.concatenate({place, text}, context.temp_allocator), kind_of(place, 0, format, text), MOST_ALIKE)
}

// "player.ks:12: ", the line that is running; "" = no script is.
place_now :: proc(it: ^Interp) -> string {
	f := cur_frame(it)
	return f != nil && f.script != nil && f.script.path != "" ? fmt.tprintf("%s:%d: ", f.script.path, f.line) : ""
}

// The same for a text that already says where it is, up to `most` of the same kind. An `error` is worse than a warning: something is
// missing in the game.
warn_once :: proc(it: ^Interp, text: string, kind: u64, most: int, error := false) {
	if text in it.reported { return }
	context.allocator = it.memory
	if len(it.reported) > 512 { forget_reported(it) }
	a := it.alike[kind]
	now := time.tick_now()
	if time.tick_diff(a.last, now) > 20 * time.Second { a.count = 0 } // somebody who is correcting it, and not a game that does it in every frame
	a = {a.count + 1, now}
	it.alike[kind] = a
	if a.count > most { return }
	it.reported[strings.clone(text)] = 1
	said := a.count == most ? fmt.tprintf("%s\n    (that makes %d like this one: the next ones are not told)", text, most) : text
	if error { it.on_error(said) } else { it.on_warn(said) }
}

// After a script changed, its old errors are news again.
forget_reported :: proc(it: ^Interp) {
	for msg in it.reported { delete(msg, it.memory) }
	clear(&it.reported)
	clear(&it.alike)
}

// ---------------- scripts and instances ----------------

compile :: proc(it: ^Interp, src, path: string) -> (^Script, string) {
	mark := hash.fnv64a(transmute([]u8)src)
	if old, ok := it.scripts[path]; ok && old.hash == mark { return old, "" } // it has not changed
	owned := strings.clone(path) // the caller's path may live in the temp allocator
	s, err := parse_script(src, owned)
	if err != "" { delete(owned); return nil, err }
	s.hash = mark
	it.scripts[owned] = s
	return s, ""
}

instantiate :: proc(it: ^Interp, script: ^Script, owner: ^Native) -> ^Instance {
	inst := gc_new_instance()
	inst.script = script
	inst.owner = owner
	inst.fields = make([]Value, len(script.fields))
	if owner != nil { owner.instance = inst }
	for f, i in script.fields { if f.decl == nil { inst.fields[i] = new_signal(f.name) } }
	for m in script.members { if !m.deferred { init_field(it, inst, m) } }
	return inst
}

// Evaluates the `@ready var` initialisers (the node and its children are in the tree now). Called right before `_ready`.
run_ready_vars :: proc(it: ^Interp, inst: ^Instance) {
	if inst == nil { return }
	for m in inst.script.members { if m.deferred { init_field(it, inst, m) } }
}

@(private = "file")
init_field :: proc(it: ^Interp, inst: ^Instance, m: ^Var_Decl) {
	if m.init == nil {
		inst.fields[m.index] = zero_of(m.type)
		return
	}
	begin(it)
	old := enter(it, inst, inst.script, m.line)
	v := eval(it, m.init)
	if !it.failed { v = checked(it, m.type, m.type_name, m.name, v, m.line) }
	if !it.failed { inst.fields[m.index] = v }
	leave(it, old)
	report_if_failed(it)
}

// What to do with a value that a variable of that type cannot have.
@(private = "file")
to_fit :: proc(v: Value, t: Type) -> string {
	_, is_float := v.(f64)
	return is_float && t == .Int ? TO_INT : ""
}

// `var speed: float` without a value: 0.0, not null (which is not a float).
@(private)
zero_of :: proc(t: Type) -> Value {
	#partial switch t {
	case .Bool:   return false
	case .Int:    return i64(0)
	case .Float:  return f64(0)
	case .String: return ""
	case .Vec2:   return Vec2{}
	case .Vec3:   return Vec3{}
	case .Array:  return new_array()
	case .Dict:   return new_dict()
	}
	return nil
}

// An exported variable's declared type ("" if untyped), or ok = false when `name` is not an @export var.
export_type :: proc(script: ^Script, name: string) -> (type_name: string, ok: bool) {
	i, found := script.lookup[name]
	if !found || script.fields[i].decl == nil || !script.fields[i].decl.exported { return "", false }
	return script.fields[i].type_name, true
}

// What an @export variable has when nobody gives it a value. known = false: only the script itself could tell, by running.
export_default :: proc(script: ^Script, name: string) -> (v: Value, known: bool) {
	i, found := script.lookup[name]
	if !found || script.fields[i].decl == nil { return }
	decl := script.fields[i].decl
	if decl.init != nil { v, known = fixed_value(decl.init) } else if decl.type != .Array && decl.type != .Dict { v, known = zero_of(decl.type), true }
	if !known { return nil, false }
	return coerce(decl.type, v)
}

// Can an @export variable of the script have that value? "" = yes.
export_problem :: proc(script: ^Script, name: string, v: Value) -> string {
	i, found := script.lookup[name]
	if !found { return "" }
	f := &script.fields[i]
	if _, fits := coerce(f.type, v); fits { return "" }
	return fmt.tprintf("cannot assign %s to '%s: %s'%s", type_name_of(v), name, f.type_name, to_fit(v, f.type))
}

// Sets an @export var from the host (scene files). found = false: the script has none with that name.
set_export :: proc(it: ^Interp, inst: ^Instance, name: string, v: Value) -> (problem: string, found: bool) {
	if _, exported := export_type(inst.script, name); !exported { return "", false }
	problem = export_problem(inst.script, name, v)
	if problem == "" {
		i := inst.script.lookup[name]
		inst.fields[i], _ = coerce(inst.script.fields[i].type, v)
	}
	return problem, true
}

// A variable of a script, for the host. nil = it has none with that name.
field_of :: proc(inst: ^Instance, name: string) -> ^Value {
	if inst == nil { return nil }
	i, ok := inst.script.lookup[name]
	return ok ? &inst.fields[i] : nil
}

// Changes a variable of a script from the host. A number goes to an int rounded. false = it has none like that, or of another type.
set_variable :: proc(inst: ^Instance, name: string, v: Value) -> bool {
	if inst == nil { return false }
	i, found := inst.script.lookup[name]
	if !found || inst.script.fields[i].is_const { return false }
	v := v
	if f, is_float := v.(f64); is_float && inst.script.fields[i].type == .Int { v = i64(math.round(f)) }
	r, fits := coerce(inst.script.fields[i].type, v)
	if fits { inst.fields[i] = r }
	return fits
}

has_method :: proc(inst: ^Instance, name: string) -> bool { return inst != nil && name in inst.script.funcs }

// Hot reload: makes a live instance run `script` (a freshly compiled version of the same file). Its variables keep their
// values; constants, and what the new version adds, get their initial value.
hot_swap :: proc(it: ^Interp, inst: ^Instance, script: ^Script) {
	old, values := inst.script, inst.fields
	inst.script = script
	inst.fields = make([]Value, len(script.fields))
	forget_reported(it)
	for f, i in script.fields {
		if j, had := old.lookup[f.name]; had && (old.fields[j].decl == nil) == (f.decl == nil) && (f.decl == nil || !f.is_const) {
			if v, fits := coerce(f.type, values[j]); fits { inst.fields[i] = v; continue }
		}
		if f.decl == nil { inst.fields[i] = new_signal(f.name) } else if !f.decl.deferred { init_field(it, inst, f.decl) }
	}
	delete(values)
}

// ---------------- the host calls ----------------

// Whoever it calls has all the steps and all the time. And some room, even if another one has filled everything in this frame.
@(private = "file")
begin :: #force_inline proc(it: ^Interp) {
	if it.depth > 0 { return }
	it.steps, it.look, it.looked, it.spent = 0, LOOK_EVERY, {}, 0
	it.most = max(it.max_garbage, gc.since + it.max_garbage / 16)
}
@(private = "file") LOOK_EVERY :: 256 // steps

// Calls a script method by name. Returns (result, found). A method may leave out the last parameters it does not use:
// `func _process():` works too.
call_method :: proc(it: ^Interp, inst: ^Instance, name: string, args: ..Value) -> (Value, bool) {
	if inst == nil { return nil, false }
	fn, found := inst.script.funcs[name]
	if !found { return nil, false }
	begin(it)
	v := call_func(it, fn, inst, args[:min(len(args), len(fn.params))])
	report_if_failed(it)
	return v, true
}

call_callable :: proc(it: ^Interp, c: ^Callable, args: []Value) -> Value {
	if c == nil { return nil }
	begin(it)
	v := invoke(it, c, c.fn != nil ? args[:min(len(args), len(c.fn.params))] : args)
	report_if_failed(it)
	return v
}

emit_signal :: proc(it: ^Interp, s: ^Signal, args: ..Value) {
	if s == nil || len(s.listeners) == 0 { return }
	begin(it)
	signal_emit(it, s, args)
}

// ---------------- expressions outside a script ----------------
//
// The values of a scene file (`position = Vec2(1, 2)`), what somebody writes in Konsole. Their errors are in the temp allocator.

// Read once, it can be worked out as many times as wanted.
Expression :: struct { code: Expr, value: Value, constant: bool }

// All it needs lives in `allocator`. Nearly all of them are a value written down: only the value stays, not how it was written.
read_expression :: proc(src: string, allocator := context.allocator) -> (x: Expression, err: string) {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD(ignore = allocator == context.temp_allocator)
	x, err = parse_expression(src, context.temp_allocator)
	if err != "" || !x.constant { return parse_expression(src, allocator) }
	if text, is_text := x.value.(string); is_text { x.value = strings.clone(text, allocator) }
	x.code = nil
	return
}

@(private = "file")
parse_expression :: proc(src: string, allocator: runtime.Allocator) -> (x: Expression, err: string) {
	context.allocator = allocator
	toks, bad, _ := tokenize(src)
	if bad != "" { return {}, bad }
	p := Parser{toks = toks[:], script = new(Script)}
	x.code = parse_expr(&p)
	if p.err == "" && peek(&p).kind != .Newline && peek(&p).kind != .EOF { fail(&p, fmt.tprintf("there is something left after the value: %s", token_text(peek(&p).kind))) }
	if p.err != "" { return {}, p.err }
	resolve_expression(x.code)
	x.value, x.constant = fixed_value(x.code)
	return
}

// What the expression gives. Texts in it may belong to the expression: detach_value() before keeping them.
expression_value :: proc(it: ^Interp, x: ^Expression) -> (v: Value, err: string) {
	if x.constant { return x.value, "" }
	begin(it)
	old := enter(it, nil, nil, 0)
	v = eval(it, x.code)
	leave(it, old)
	if !it.failed { return v, "" }
	err = strings.clone(it.error, context.temp_allocator)
	delete(it.error, it.memory)
	it.failed, it.give_up, it.error = false, false, ""
	return nil, err
}

eval_expression :: proc(it: ^Interp, src: string) -> (Value, string) {
	x, err := read_expression(src, context.temp_allocator)
	if err != "" { return nil, err }
	v, problem := expression_value(it, &x)
	return detach_value(v), problem
}

// The ones that always give the same: 12, -0.5, "text", Vec2(3, 4).
@(private = "file")
fixed_value :: proc(e: Expr) -> (v: Value, ok: bool) {
	#partial switch x in e {
	case ^Lit: return x.value, true
	case ^Unary:
		if x.op != .Minus { return }
		inside := fixed_value(x.operand) or_return
		#partial switch n in inside {
		case i64: return -n, true
		case f64: return -n, true
		}
	case ^Call:
		name := x.callee.(^Ident_Expr) or_return
		size := name.name == "Vec2" ? 2 : (name.name == "Vec3" ? 3 : 0)
		if size == 0 || len(x.args) != size { return }
		c: Vec3
		for a, i in x.args {
			inside := fixed_value(a) or_return
			#partial switch n in inside {
			case i64: c[i] = f32(n)
			case f64: c[i] = f32(n)
			case: return
			}
		}
		return size == 2 ? Value(c.xy) : Value(c), true
	}
	return
}

// Makes a value independent from the expression it came from: its texts belong to the tree of the expression, so they are
// copied into GC-managed strings, recursively through arrays and dicts.
detach_value :: proc(v: Value, depth := 0) -> Value {
	if depth > 64 { return v }
	#partial switch x in v {
	case string: return gc_string(strings.clone(x))
	case ^Array: for &item in x.items { item = detach_value(item, depth + 1) }
	case ^Dict:  for _, &item in x.items { item = detach_value(item, depth + 1) }
	}
	return v
}

// ---------------- calls ----------------
//
// What each script call needs of the thread's stack limits how deep a script can go, so the procedures that call one another
// are small and not inlined: a call only pays for the kinds of statement and expression it goes through.

cur_frame :: proc(it: ^Interp) -> ^Frame { return len(it.frames) == 0 ? nil : &it.frames[len(it.frames) - 1] }

@(private = "file")
Entered :: struct { top, base: int, self: ^Instance }

@(private = "file")
enter :: proc(it: ^Interp, self: ^Instance, script: ^Script, line: int) -> Entered {
	old := Entered{it.top, it.base, it.self}
	append(&it.frames, Frame{self = self, script = script, base = it.top, line = line})
	it.base, it.self = it.top, self
	return old
}

@(private = "file")
leave :: proc(it: ^Interp, old: Entered) {
	pop(&it.frames)
	it.top, it.base, it.self = old.top, old.base, old.self
}

@(private)
push :: #force_inline proc(it: ^Interp, v: Value) -> bool {
	if it.top >= len(it.stack) { rt_overflow(it, nil); return false }
	#no_bounds_check it.stack[it.top] = v
	it.top += 1
	return true
}

// The arguments, one after another on top of the stack: the function that is called uses them right there.
@(private = "file")
push_args :: #force_no_inline proc(it: ^Interp, args: []Expr) -> bool {
	for a in args {
		v := eval(it, a)
		if it.failed || !push(it, v) { return false }
	}
	return true
}

call_func :: proc(it: ^Interp, fn: ^Func_Decl, self: ^Instance, args: []Value) -> Value {
	base := it.top
	for a in args { if !push(it, a) { it.top = base; return nil } }
	return run(it, fn, self, len(args))
}

// Runs a function with the last `count` values of the stack as arguments, and takes them out.
@(private = "file")
run :: #force_no_inline proc(it: ^Interp, wanted: ^Func_Decl, self: ^Instance, count: int) -> (result: Value) {
	base := it.top - count
	if fn, ok := may_run(it, wanted, self, count); ok {
		old_base, old_self := it.base, it.self
		it.base, it.self = base, self
		it.top = base + fn.slots
		it.depth += 1
		it.ret = nil
		flow := fn.plain || set_params(it, fn, count) ? exec_block(it, fn.body) : .Failed
		if flow == .Return { result = it.ret } else if flow == .Normal && fn.ret != .Any { no_return(it, fn) }
		it.ret = nil
		it.depth -= 1
		it.base, it.self = old_base, old_self
	}
	pop(&it.frames)
	it.top = base
	return
}

// Opens the frame of the call and looks whether it can go on. The function may be another one: a newer version of the script.
@(private = "file")
may_run :: #force_no_inline proc(it: ^Interp, wanted: ^Func_Decl, self: ^Instance, count: int) -> (^Func_Decl, bool) {
	fn := wanted
	if self != nil && self.script != fn.script { // the script was reloaded since somebody kept this function
		if now, still := self.script.funcs[fn.name]; still { fn = now } else { rt_error(it, 0, "the function '%s' is no longer in %s", fn.name, self.script.path) }
	}
	here := uintptr(&fn)
	append(&it.frames, Frame{self = self, fn = fn, script = fn.script, base = it.top - count, line = fn.line})
	if it.depth == 0 {
		it.native_top = here
		if fn.endless > 0 { // it did not end the last time: it has a tenth of the steps and of the time
			if fn.endless >= ENDLESS { return fn, false }
			it.steps, it.spent = it.max_steps - it.max_steps / 10, MAX_TIME * 0.9
		}
	}
	used := int(here > it.native_top ? here - it.native_top : it.native_top - here)
	if !tick(it, fn.line) || it.failed { return fn, false }
	if count > len(fn.params) || count < fn.required { rt_error(it, fn.line, "%s", bad_count(fn, count)); return fn, false }
	if it.depth >= MAX_CALL_DEPTH || used > it.native_stack || it.top - count + fn.slots >= len(it.stack) { rt_overflow(it, fn); return fn, false }
	return fn, true
}

// Values the call left out, and the declared types of all of them.
@(private = "file")
set_params :: #force_no_inline proc(it: ^Interp, fn: ^Func_Decl, count: int) -> bool {
	for &prm, i in fn.params {
		at := it.base + i
		if i >= count {
			v := eval(it, prm.default)
			if it.failed { return false }
			it.stack[at] = v
		}
		if prm.type == .Any { continue }
		v, fits := coerce(prm.type, it.stack[at])
		if !fits { rt_error(it, fn.line, "argument '%s' of '%s' must be %s, got %s", prm.name, fn.name, prm.type_name, type_name_of(v)); return false }
		it.stack[at] = v
	}
	return true
}

@(private = "file")
no_return :: #force_no_inline proc(it: ^Interp, fn: ^Func_Decl) {
	if _, fits := coerce(fn.ret, nil); !fits { rt_error(it, fn.line, "'%s' must return %s, but it ended without a 'return'", fn.name, fn.ret_type) }
}

@(private = "file")
rt_overflow :: #force_no_inline proc(it: ^Interp, fn: ^Func_Decl) {
	rt_error(it, 0, "stack overflow%s%s%s: it calls itself without end, or too many times", fn != nil ? " in '" : "", fn != nil ? fn.name : "", fn != nil ? "'" : "")
	it.give_up = true
}

// Calls whatever a Callable is.
@(private)
invoke :: #force_no_inline proc(it: ^Interp, c: ^Callable, args: []Value) -> Value {
	if c.object != nil {
		if !c.object.dead { v, _ := c.object.vt.call(it, c.object, c.name, args); return v }
		rt_error(it, 0, "cannot call '%s': its %s was freed", c.name, c.object.class_name)
	} else if c.builtin == nil {
		if c.bound == nil || c.bound.owner == nil || !c.bound.owner.dead { return call_func(it, c.fn, c.bound, args) }
		rt_error(it, 0, "cannot call '%s': its node was freed", c.name)
	} else if len(args) < c.least || (c.most >= 0 && len(args) > c.most) {
		rt_error(it, 0, "%s() takes %s, got %d", c.name, how_many(c.least, c.most), len(args))
	} else {
		it.builtin = c.name
		return c.builtin(it, args)
	}
	return nil
}

@(private = "file")
bind :: proc(fn: ^Func_Decl, self: ^Instance) -> ^Callable {
	c := new_callable()
	c.name, c.fn, c.bound = fn.name, fn, self
	return c
}

// $Door.queue_free, without parentheses. nil = it has no method with that name.
@(private = "file")
bind_host :: #force_no_inline proc(n: ^Native, name: string) -> ^Callable {
	if n.vt.use == nil || n.vt.use(n, name) == "" { return nil }
	c := new_callable()
	c.name, c.object = name, n
	return c
}

// Everything somebody could have meant from here, for the messages about names that do not exist.
@(private = "file")
names_near :: proc(it: ^Interp, n: ^Native, inst: ^Instance, everywhere: bool) -> []string {
	out := make([dynamic]string, context.temp_allocator)
	if everywhere {
		if f := cur_frame(it); f != nil && f.fn != nil { for l in f.fn.locals { append(&out, l.name) } }
		for name in it.globals { append(&out, name) }
	}
	if inst != nil {
		for f in inst.script.fields { append(&out, f.name) }
		for f in inst.script.order { append(&out, f.name) }
	}
	if n != nil && !n.dead && n.vt.names != nil { n.vt.names(n, &out) }
	return out[:]
}

// my_function(...)
@(private = "file")
call_own :: #force_no_inline proc(it: ^Interp, c: ^Call) -> Value {
	base := it.top
	if !push_args(it, c.args[:]) { it.top = base; return nil }
	it.frames[len(it.frames) - 1].line = c.line
	return run(it, c.fn, it.self, len(c.args))
}

// print(...), get_node("x"): a global function, or a method of the node
@(private = "file")
call_name :: #force_no_inline proc(it: ^Interp, c: ^Call) -> (v: Value) {
	base := it.top
	if push_args(it, c.args[:]) {
		it.frames[len(it.frames) - 1].line = c.line
		id := c.callee.(^Ident_Expr)
		if id.global == nil { id.global = it.globals[id.name] }
		args := it.stack[base:it.top]
		if id.global != nil {
			if f, ok := id.global.value.(^Callable); ok { v = invoke(it, f, args) } else { cannot_call(it, c.line, "'%s' is not a function", id.name) }
		} else {
			v = call_of_owner(it, id, args)
		}
	}
	it.top = base
	return
}

@(private = "file")
call_of_owner :: #force_no_inline proc(it: ^Interp, id: ^Ident_Expr, args: []Value) -> Value {
	owner := it.self != nil ? it.self.owner : nil
	if owner != nil && !owner.dead && owner.vt.call != nil { if v, ok := owner.vt.call(it, owner, id.name, args); ok || it.failed { return v } }
	no_function(it, owner, id)
	return nil
}

@(private = "file")
no_function :: #force_no_inline proc(it: ^Interp, owner: ^Native, id: ^Ident_Expr) {
	if owner != nil && owner.vt.get != nil && !owner.dead {
		if _, has := owner.vt.get(owner, id.name); has { rt_error(it, id.line, "'%s' of %s is not a function: write it without parentheses", id.name, owner.class_name); return }
	}
	if hint := word_hint(id.name); hint != "" { rt_error(it, id.line, "there is no function '%s': %s", id.name, hint); return }
	rt_error(it, id.line, "there is no function '%s'%s", id.name, did_you_mean(id.name, names_near(it, owner, it.self, true)))
}

// object.method(...)
@(private = "file")
call_on :: #force_no_inline proc(it: ^Interp, c: ^Call) -> (v: Value) {
	m := c.callee.(^Member)
	base := it.top
	owner, obj := eval_kept(it, m.object, c.line)
	if !it.failed && push_args(it, c.args[:]) {
		it.frames[len(it.frames) - 1].line = c.line
		v = call_member(it, obj, m, it.stack[base:it.top], c.line)
		if m.method in CHANGES_LIST { give_back(it, m.object, owner, obj, c.line) }
	}
	it.top = base
	return
}

// (any expression)(...)
@(private = "file")
call_value :: #force_no_inline proc(it: ^Interp, c: ^Call) -> (v: Value) {
	base := it.top
	callee := eval(it, c.callee)
	if !it.failed && push_args(it, c.args[:]) {
		it.frames[len(it.frames) - 1].line = c.line
		if f, ok := callee.(^Callable); ok { v = invoke(it, f, it.stack[base:it.top]) } else { cannot_call(it, c.line, "%s is not callable", type_name_of(callee)) }
	}
	it.top = base
	return
}

// What the script of an object has under the name `m` asks for. The answer is kept for the next time.
@(private = "file")
look_up :: #force_inline proc(m: ^Member, script: ^Script) {
	if m.seen == script { return }
	m.seen = script
	m.fn = script.funcs[m.name]
	m.index = script.lookup[m.name] or_else -1
}

@(private = "file")
call_member :: #force_no_inline proc(it: ^Interp, obj: Value, m: ^Member, args: []Value, line: int) -> Value {
	#partial switch o in obj {
	case ^Native:   return call_object(it, o, o.instance, m, args, line)
	case ^Instance: return call_object(it, o.owner, o, m, args, line)
	case ^Signal:
		if m.name == "emit" { signal_emit(it, o, args); return nil }
		return signal_method(it, o, m.name, args, line)
	case nil:       of_nothing(it, line, "call", m); return nil
	case ^Dict:     if f, ok := o.items[m.name].(^Callable); ok { return invoke(it, f, args) }
	}
	v, ok := value_method(it, obj, m.method, args, line)
	if !ok { no_such_method(it, obj, m.name, line) }
	return v
}

// What to say after a member that does not exist: who has it, what is written here for that, or what it looks like.
@(private = "file")
wanted :: proc(owner, name: string, names: []string, n: ^Native = nil) -> string {
	if n != nil && n.vt.who != nil { if others := n.vt.who(n, name); others != "" { return fmt.tprintf(": %s", others) } }
	if hint := member_hint(owner, name); hint != "" { return fmt.tprintf(": %s", hint) }
	return did_you_mean(name, names)
}

@(private = "file")
no_such_method :: #force_no_inline proc(it: ^Interp, obj: Value, name: string, line: int) {
	what := type_name_of(obj)
	names := make([dynamic]string, context.temp_allocator)
	method_names(type_from_name(what), &names)
	rt_error(it, line, "%s has no method '%s'%s", what, name, wanted(what, name, names[:]))
}

// A method of its script, one of the engine, or a variable that holds a function.
@(private = "file")
call_object :: #force_no_inline proc(it: ^Interp, n: ^Native, inst: ^Instance, m: ^Member, args: []Value, line: int) -> Value {
	if n != nil && n.dead { was_freed(it, "call", m.name, n, line); return nil }
	if inst != nil {
		look_up(m, inst.script)
		if m.fn != nil { return call_func(it, m.fn, inst, args) }
	}
	if n != nil && n.vt.call != nil {
		v, ok := n.vt.call(it, n, m.name, args)
		if ok || it.failed { return v }
	}
	if inst != nil && m.index >= 0 { if f, ok := inst.fields[m.index].(^Callable); ok { return invoke(it, f, args) } }
	no_method(it, n, inst, m.name, line)
	return nil
}

@(private = "file")
no_method :: #force_no_inline proc(it: ^Interp, n: ^Native, inst: ^Instance, name: string, line: int) {
	what := n != nil ? n.class_name : inst.script.path
	if n != nil && n.vt.get != nil { if _, has := n.vt.get(n, name); has { rt_error(it, line, "'%s' of %s is not a method: write it without parentheses", name, what); return } }
	rt_error(it, line, "%s has no method '%s'%s", what, name, wanted(what, name, names_near(it, n, inst, false), n))
}

// Something was asked of null: says where the null came from, when it can be seen.
@(private = "file")
of_nothing :: #force_no_inline proc(it: ^Interp, line: int, what: string, m: ^Member) {
	why: string
	#partial switch x in m.object {
	case ^Ident_Expr: why = fmt.tprintf(": '%s' has no value", x.name)
	case ^Member:     why = fmt.tprintf(": '%s' has no value", x.name)
	case ^Call:
		name: string
		#partial switch c in x.callee {
		case ^Ident_Expr: name = c.name
		case ^Member:     name = c.name
		}
		if name != "" { why = fmt.tprintf(": %s() gave nothing", name) }
		if name == "get_node" && len(x.args) == 1 { if path, ok := x.args[0].(^Lit); ok { why = fmt.tprintf(": there is no node '%s' here", to_string(path.value)) } }
	}
	rt_error(it, line, "cannot %s '%s' of null%s", what, m.name, why)
}

// Errors of what a call goes through, apart: making the list of what a message says takes room in the stack.
@(private = "file")
cannot_call :: #force_no_inline proc(it: ^Interp, line: int, format, a: string, b := "") {
	if b == "" { rt_error(it, line, format, a) } else { rt_error(it, line, format, a, b) }
}

@(private = "file")
was_freed :: #force_no_inline proc(it: ^Interp, what, name: string, n: ^Native, line: int) {
	rt_error(it, line, "cannot %s '%s': this %s was freed (check it first: 'if node:')", what, name, n.class_name)
}

// ---------------- signals ----------------

// Whoever listens cannot break the one who calls, nor the other listeners: each error is reported and the rest go on.
@(private = "file")
signal_emit :: #force_no_inline proc(it: ^Interp, s: ^Signal, args: []Value) {
	from := it.top
	for l in s.listeners { if !push(it, l) { break } } // a listener can connect and disconnect others
	gone := false
	for i in from ..< it.top {
		l := it.stack[i].(^Callable)
		if l.bound != nil && l.bound.owner != nil && l.bound.owner.dead { gone = true; continue }
		invoke(it, l, l.fn != nil ? args[:min(len(args), len(l.fn.params))] : args) // the last arguments can be left out
		report_if_failed(it)
	}
	it.top = from
	report_if_failed(it)
	if gone { // nodes that no longer exist stop listening
		n := 0
		for l in s.listeners { if l.bound == nil || l.bound.owner == nil || !l.bound.owner.dead { s.listeners[n] = l; n += 1 } }
		resize(&s.listeners, n)
	}
}

@(private = "file")
signal_method :: #force_no_inline proc(it: ^Interp, s: ^Signal, name: string, args: []Value, line: int) -> Value {
	if name != "connect" && name != "disconnect" && name != "is_connected" { rt_error(it, line, "Signal has no method '%s' (it has emit, connect, disconnect and is_connected)", name); return nil }
	f: ^Callable
	if len(args) == 1 { f, _ = args[0].(^Callable) }
	if f == nil { rt_error(it, line, "%s() needs a function without parentheses, like %s.%s(self.on_hit)", name, s.name, name); return nil }
	at := -1
	for l, i in s.listeners { if same_callable(l, f) { at = i; break } }
	switch name {
	case "connect":      if at < 0 { append(&s.listeners, f) } // twice is the same as once
	case "disconnect":   if at >= 0 { ordered_remove(&s.listeners, at) }
	case "is_connected": return at >= 0
	}
	return nil
}

// ---------------- statements ----------------

@(private)
exec_block :: proc(it: ^Interp, b: Block) -> Flow {
	for s in b { if flow := exec(it, s); flow != .Normal { return flow } }
	return .Normal
}

// One more turn of a loop, or one more call. false = it has gone too far.
@(private = "file")
tick :: #force_inline proc(it: ^Interp, line: int) -> bool {
	it.steps += 1
	return it.steps < it.look && gc.since <= it.most ? true : too_far(it, line)
}

@(private = "file")
too_far :: #force_no_inline proc(it: ^Interp, line: int) -> bool {
	now := time.tick_now()
	if it.steps <= it.max_steps && gc.since <= it.most { // only a look at the clock
		// A moment that lasts is not a loop without end: it is loading something big, or somebody is looking at it in the debugger
		if it.looked != {} { it.spent += min(time.duration_seconds(time.tick_diff(it.looked, now)), 0.25) }
		it.looked = now
		it.look = min(it.steps + LOOK_EVERY, it.max_steps + 1)
		if it.spent < MAX_TIME { return true }
	}
	it.give_up = true
	f := it.frames[0].fn // the one the engine called, and will call again
	if f != nil {
		f.endless = f.endless > 0 && time.duration_seconds(time.tick_diff(f.endless_at, now)) < 60 ? f.endless + 1 : 1
		f.endless_at = now
	}
	over := f != nil && f.endless == ENDLESS ? fmt.tprintf(". It is the third time: %s() is not called any more until the script changes", f.name) : ""
	if gc.since > it.most {
		rt_error(it, line, "too many things made at once: does this loop ever end? If it only has a lot to do, do a part of it in each frame%s", over)
	} else {
		rt_error(it, line, "this goes on without end, so it was stopped: the game waits while a function runs. To wait for something, count the time in _process(delta) or use Flux; if there is a lot to do, do a part of it in each frame%s", over)
	}
	return false
}

// A function that never ends stops the game for a second or more every time. After these many times one after another, it is left alone.
@(private = "file") ENDLESS :: 3

@(private = "file")
exec :: proc(it: ^Interp, s: Stmt) -> Flow {
	if it.dbg.active { debug_hook(it, s) }
	switch st in s {
	case ^Expr_Stmt:     eval(it, st.expr)
	case ^Assign:        exec_assign(it, st)
	case ^Var_Decl:      exec_var(it, st)
	case ^If_Stmt:       return exec_if(it, st)
	case ^While_Stmt:    return exec_while(it, st)
	case ^For_Stmt:      return exec_for(it, st)
	case ^Match_Stmt:    return exec_match(it, st)
	case ^Return_Stmt:   return exec_return(it, st)
	case ^Break_Stmt:    return .Break
	case ^Continue_Stmt: return .Continue
	case ^Pass_Stmt:
	}
	return it.failed ? .Failed : .Normal
}

@(private = "file")
exec_var :: #force_no_inline proc(it: ^Interp, st: ^Var_Decl) {
	v := st.init != nil ? eval(it, st.init) : zero_of(st.type)
	if st.type != .Any && !it.failed { v = checked(it, st.type, st.type_name, st.name, v, st.line) }
	#no_bounds_check it.stack[it.base + st.index] = v
}

@(private = "file")
exec_if :: #force_no_inline proc(it: ^Interp, st: ^If_Stmt) -> Flow {
	for c, i in st.conds {
		yes := truthy(eval(it, c))
		if it.failed { return .Failed }
		if yes { return exec_block(it, st.blocks[i]) }
	}
	return st.has_else ? exec_block(it, st.else_) : .Normal
}

@(private = "file")
exec_while :: #force_no_inline proc(it: ^Interp, st: ^While_Stmt) -> Flow {
	for tick(it, st.line) {
		yes := truthy(eval(it, st.cond))
		if it.failed || !yes { break }
		#partial switch exec_block(it, st.body) {
		case .Break:  return .Normal
		case .Return: return .Return
		case .Failed: return .Failed
		}
	}
	return it.failed ? .Failed : .Normal
}

@(private = "file")
exec_match :: #force_no_inline proc(it: ^Interp, st: ^Match_Stmt) -> Flow {
	subject := eval(it, st.subject)
	for arm in st.arms {
		hit := arm.any
		for p in arm.patterns {
			if hit { break }
			hit = values_equal(subject, eval(it, p))
		}
		if it.failed { break }
		if hit { return exec_block(it, arm.block) }
	}
	return it.failed ? .Failed : .Normal
}

@(private = "file")
exec_return :: #force_no_inline proc(it: ^Interp, st: ^Return_Stmt) -> Flow {
	v := st.value != nil ? eval(it, st.value) : nil
	if fn := it.frames[len(it.frames) - 1].fn; fn != nil && fn.ret != .Any && !it.failed { v = checked_return(it, fn, v, st.line) }
	it.ret = v
	return it.failed ? .Failed : .Return
}

@(private = "file")
checked_return :: #force_no_inline proc(it: ^Interp, fn: ^Func_Decl, v: Value, line: int) -> Value {
	r, fits := coerce(fn.ret, v)
	if !fits { rt_error(it, line, "'%s' must return %s, got %s", fn.name, fn.ret_type, type_name_of(v)) }
	return r
}

@(private = "file")
exec_for :: #force_no_inline proc(it: ^Interp, st: ^For_Stmt) -> Flow {
	// one turn; false = the loop ends with `flow`
	turn :: #force_inline proc(it: ^Interp, st: ^For_Stmt, v: Value, flow: ^Flow) -> bool {
		if !tick(it, st.line) { flow^ = .Failed; return false }
		#no_bounds_check it.stack[it.base + st.index] = v
		#partial switch exec_block(it, st.body) {
		case .Break:  return false
		case .Return: flow^ = .Return; return false
		case .Failed: flow^ = .Failed; return false
		}
		return true
	}
	flow: Flow
	if st.range != nil {
		base := it.top
		ok := push_args(it, st.range.args[:])
		from, to, step: i64
		if ok {
			it.frames[len(it.frames) - 1].line = st.line
			from, to, step, ok = range_of(it, it.stack[base:it.top])
		}
		it.top = base
		if !ok { return .Failed }
		for i := from; step > 0 ? i < to : i > to; {
			turn(it, st, i, &flow) or_break
			next := i + step
			if (step > 0) != (next > i) { break } // past the last int
			i = next
		}
		return flow
	}
	over := eval(it, st.iter)
	if it.failed { return .Failed }
	#partial switch x in over {
	case i64:    for i in 0 ..< x { turn(it, st, i, &flow) or_break }
	case ^Array: for i := 0; i < len(x.items); i += 1 { turn(it, st, x.items[i], &flow) or_break }
	case string: for i := 0; i < len(x); { c, w := first_char(x[i:]); i += w; turn(it, st, c, &flow) or_break }
	case ^Dict:
		keys := make([]string, len(x.order), context.temp_allocator)
		for k, i in x.order { keys[i] = gc_string(strings.clone(k)) } // the loop can erase them from the dictionary
		for k in keys { if k in x.items { turn(it, st, k, &flow) or_break } }
	case: cannot_call(it, st.line, "cannot iterate over %s", type_name_of(over)); return .Failed
	}
	return flow
}

// ---------------- assignments ----------------

// The value of an expression, and whose property it is if it is one: a.b gives a too.
@(private = "file")
eval_kept :: #force_inline proc(it: ^Interp, e: Expr, line: int) -> (owner, v: Value) {
	if m, ok := e.(^Member); ok && !m.own {
		owner = eval(it, m.object)
		if !it.failed { v = get_member(it, owner, m, line) }
		return
	}
	return nil, eval(it, e)
}

// The list that a property of the engine gives ("colors", "points", "color") is a copy. When it changes, it goes back to where it
// came from: `$Star.color.a = 0.5` and `$Line.points[0] = Vec2(1, 2)` do what they say.
@(private = "file")
give_back :: proc(it: ^Interp, from: Expr, owner, v: Value, line: int) {
	if _, is_list := v.(^Array); !is_list || it.failed { return }
	#partial switch o in from {
	case ^Ident_Expr:
		if o.kind == .Other && it.self != nil && it.self.owner != nil { set_host(it, it.self.owner, o.name, v, line) }
	case ^Member:
		n, is_native := owner.(^Native)
		if !is_native || o.own { return }
		if n.instance != nil { look_up(o, n.instance.script); if o.index >= 0 { return } } // a variable of its script: the list itself
		set_host(it, n, o.name, v, line)
	}
}

// The value as the type of the variable, or an error.
@(private = "file")
checked :: #force_no_inline proc(it: ^Interp, t: Type, type_name, name: string, v: Value, line: int) -> Value {
	r, fits := coerce(t, v)
	if !fits { rt_error(it, line, "cannot assign %s to '%s: %s'%s", type_name_of(v), name, type_name, to_fit(v, t)) }
	return r
}

@(private = "file")
exec_assign :: #force_no_inline proc(it: ^Interp, st: ^Assign) {
	v := eval(it, st.value)
	if it.failed { return }
	#partial switch t in st.target {
	case ^Ident_Expr:
		place: ^Value
		#partial switch t.kind {
		case .Local: #no_bounds_check place = &it.stack[it.base + t.index]
		case .Field: place = &it.self.fields[t.index]
		case: set_outside(it, t, st.op, v, st.line); return
		}
		if st.op != .Assign { v = binary_op(it, st.op, place^, v, st.line) }
		if it.failed { return }
		if t.kind == .Field {
			f := &it.self.script.fields[t.index]
			if f.type != .Any { v = checked(it, f.type, f.type_name, f.name, v, st.line) }
		} else if t.type != .Any {
			r, fits := coerce(t.type, v)
			if !fits { rt_error(it, st.line, "cannot assign %s to '%s: %s'%s", type_name_of(v), t.name, declared_type(it, t), to_fit(v, t.type)) }
			v = r
		}
		if !it.failed { place^ = v }
	case ^Member:     assign_member(it, t, st.op, v, st.line)
	case ^Index_Expr:
		owner, obj := eval_kept(it, t.object, st.line)
		key := eval(it, t.index)
		if it.failed { return }
		if st.op != .Assign { v = binary_op(it, st.op, index_value(it, obj, key, st.line), v, st.line) }
		if !it.failed { set_index(it, obj, key, v, st.line); give_back(it, t.object, owner, obj, st.line) }
	}
}

@(private = "file")
declared_type :: proc(it: ^Interp, x: ^Ident_Expr) -> string {
	#reverse for l in it.frames[len(it.frames) - 1].fn.locals { if l.name == x.name && l.index == x.index && l.from <= x.line { return l.type_name } }
	return "?"
}

// position = ..., from the script of the node that has it.
@(private = "file")
set_outside :: #force_no_inline proc(it: ^Interp, x: ^Ident_Expr, op: Token_Kind, v: Value, line: int) {
	owner := it.self != nil ? it.self.owner : nil
	v := v
	if op != .Assign {
		now := eval(it, x)
		if it.failed { return }
		v = binary_op(it, op, now, v, line)
		if it.failed { return }
	}
	if owner != nil && set_host(it, owner, x.name, v, line) { return }
	if x.name in it.globals { rt_error(it, line, "cannot assign to '%s': it belongs to the engine", x.name) } else {
		no_such_name(it, owner, x.name, line)
	}
}

// A property of an engine object. false = it has none with that name.
@(private = "file")
set_host :: #force_no_inline proc(it: ^Interp, n: ^Native, name: string, v: Value, line: int) -> bool {
	found, problem := false, ""
	if n.vt.set != nil { found, problem = n.vt.set(n, name, v) }
	if !found && n.vt.get != nil { if _, found = n.vt.get(n, name); found { problem = READ_ONLY } }
	if problem != "" { rt_error(it, line, "'%s' of %s %s", name, n.class_name, problem) }
	return found
}

// a.b = v, and also a.b.x = v when a.b is a vector: vectors are values, so the whole of it is stored again where it came from.
@(private = "file")
assign_member :: #force_no_inline proc(it: ^Interp, t: ^Member, op: Token_Kind, v: Value, line: int) {
	whose, owner, key: Value // of the vector; worked out only once
	cur: Value
	#partial switch o in t.object {
	case ^Member:
		if !o.own { owner = eval(it, o.object); if it.failed { return }; cur = get_member(it, owner, o, line) } else { cur = eval(it, o) }
	case ^Index_Expr:
		whose, owner = eval_kept(it, o.object, line)
		key = eval(it, o.index)
		if it.failed { return }
		cur = index_value(it, owner, key, line)
	case: cur = eval(it, t.object)
	}
	if it.failed { return }

	at := t.name == "x" ? 0 : t.name == "y" ? 1 : t.name == "z" ? 2 : 3
	new: Value
	#partial switch vec in cur {
	case ^Array:
		i := color_part(vec, t.name)
		if i < 0 { set_member(it, cur, t, nil, line); return } // it says that there is no such thing
		v := v
		if op != .Assign { v = binary_op(it, op, vec.items[i], v, line); if it.failed { return } }
		f, ok := to_f64(v)
		if !ok { rt_error(it, line, "the '%s' of a color is a number from 0 to 1, got %s", t.name, type_name_of(v)); return }
		vec.items[i] = f
		if o, inside := t.object.(^Index_Expr); inside { give_back(it, o.object, whose, owner, line) } else { give_back(it, t.object, owner, cur, line) }
		return
	case Vec2, Vec3:
		size := 2
		if _, is3 := cur.(Vec3); is3 { size = 3 }
		if at >= size { rt_error(it, line, "%s has no member '%s'", type_name_of(cur), t.name); return }
		c: Vec3
		if size == 2 { c.xy = cur.(Vec2) } else { c = cur.(Vec3) }
		v := v
		if op != .Assign { v = binary_op(it, op, f64(c[at]), v, line); if it.failed { return } }
		f, ok := to_f64(v)
		if !ok { rt_error(it, line, "%s.%s expects a number, got %s", type_name_of(cur), t.name, type_name_of(v)); return }
		c[at] = f32(f)
		new = size == 2 ? Value(c.xy) : Value(c)
	case:
		v := v
		if op != .Assign { v = binary_op(it, op, get_member(it, cur, t, line), v, line); if it.failed { return } }
		set_member(it, cur, t, v, line)
		return
	}
	#partial switch o in t.object {
	case ^Ident_Expr:
		#partial switch o.kind {
		case .Local: #no_bounds_check it.stack[it.base + o.index] = new
		case .Field: it.self.fields[o.index] = new
		case: set_outside(it, o, .Assign, new, line)
		}
	case ^Member:     if o.own { it.self.fields[o.index] = new } else { set_member(it, owner, o, new, line) }
	case ^Index_Expr: set_index(it, owner, key, new, line); give_back(it, o.object, whose, owner, line)
	case: rt_error(it, line, "this %s is only a copy: keep it in a variable to change its '%s'", type_name_of(cur), t.name)
	}
}

@(private = "file")
set_member :: proc(it: ^Interp, obj: Value, m: ^Member, v: Value, line: int) {
	#partial switch o in obj {
	case ^Native, ^Instance:
		inst: ^Instance
		n: ^Native
		if x, is_native := o.(^Native); is_native { inst, n = x.instance, x } else { inst = o.(^Instance); n = inst.owner }
		if inst != nil {
			look_up(m, inst.script)
			if m.index >= 0 { set_field(it, inst, m.index, v, line); return }
		}
		if n != nil {
			if n.dead { was_freed(it, "change", m.name, n, line); return }
			if set_host(it, n, m.name, v, line) { return }
		}
		rt_error(it, line, "%s has no property '%s'%s", type_name_of(obj), m.name, wanted(type_name_of(obj), m.name, names_near(it, n, inst, false), n))
	case ^Dict: dict_set(o, m.name, v)
	case nil:   of_nothing(it, line, "set", m)
	case:       rt_error(it, line, "cannot set '%s' on %s", m.name, type_name_of(obj))
	}
}

@(private = "file")
set_field :: proc(it: ^Interp, inst: ^Instance, index: int, v: Value, line: int) {
	f := &inst.script.fields[index]
	if f.is_const { rt_error(it, line, f.decl == nil ? "cannot assign to '%s': it is a signal" : "cannot assign to constant '%s'", f.name); return }
	r := checked(it, f.type, f.type_name, f.name, v, line)
	if !it.failed { inst.fields[index] = r }
}

@(private = "file")
set_index :: proc(it: ^Interp, obj, key, v: Value, line: int) {
	#partial switch o in obj {
	case ^Array: if i, ok := array_place(it, o, key, line); ok { o.items[i] = v }
	case ^Dict:
		k, ok := key.(string)
		if !ok { rt_error(it, line, "dictionary keys must be String, got %s (use str())", type_name_of(key)); return }
		dict_set(o, k, v)
	case string: rt_error(it, line, "a String cannot be changed letter by letter: make a new one")
	case: rt_error(it, line, "cannot index-assign %s", type_name_of(obj))
	}
}

// ---------------- the host reads and writes ----------------

native_get :: proc(it: ^Interp, n: ^Native, name: string) -> (Value, bool) {
	if n.instance != nil {
		if f := field_of(n.instance, name); f != nil { return f^, true }
		if fn, ok := n.instance.script.funcs[name]; ok { return bind(fn, n.instance), true }
	}
	if n.vt.get != nil { if v, ok := n.vt.get(n, name); ok { return v, true } }
	if c := bind_host(n, name); c != nil { return c, true }
	return nil, false
}

// `name` of an object, a dictionary or a vector, as `value.name` would read it.
read_property :: proc(it: ^Interp, v: Value, name: string, line: int) -> Value {
	m := Member{name = name, index = -1}
	return get_member(it, v, &m, line)
}

native_set :: proc(it: ^Interp, n: ^Native, name: string, v: Value, line: int) {
	m := Member{name = name, index = -1}
	set_member(it, n, &m, v, line)
}

// ---------------- expressions ----------------

// After an error everything gives null until the statement ends; only calls look at `failed`, so nothing else happens.
eval :: proc(it: ^Interp, e: Expr) -> Value {
	switch x in e {
	case ^Lit: return x.value
	case ^Ident_Expr:
		switch x.kind {
		case .Local: #no_bounds_check { return it.stack[it.base + x.index] }
		case .Field: return it.self.fields[x.index]
		case .Func:  return bind(x.fn, it.self)
		case .Other: return find_name(it, x)
		}
	case ^Binary: return eval_binary(it, x)
	case ^Call:
		if it.failed { return nil }
		switch x.kind {
		case .Own:    return call_own(it, x)
		case .Name:   return call_name(it, x)
		case .Method: return call_on(it, x)
		case .Value:  return call_value(it, x)
		}
	case ^Member:     return x.own ? it.self.fields[x.index] : eval_member(it, x)
	case ^Index_Expr: return eval_index(it, x)
	case ^Self_Expr:  return eval_self(it, x)
	case ^Unary:      return eval_unary(it, x)
	case ^Compare:    return eval_compare(it, x)
	case ^Ternary:    return eval_ternary(it, x)
	case ^Array_Lit:  return eval_array(it, x)
	case ^Dict_Lit:   return eval_dict(it, x)
	}
	return nil
}

@(private = "file")
eval_binary :: #force_no_inline proc(it: ^Interp, x: ^Binary) -> Value {
	l := eval(it, x.left)
	#partial switch x.op {
	case .KW_And: return truthy(l) && !it.failed ? truthy(eval(it, x.right)) : false
	case .KW_Or:  return truthy(l) || it.failed ? true : truthy(eval(it, x.right))
	}
	return binary_op(it, x.op, l, eval(it, x.right), x.line)
}

@(private = "file")
eval_member :: #force_no_inline proc(it: ^Interp, x: ^Member) -> Value { return get_member(it, eval(it, x.object), x, x.line) }

@(private = "file")
eval_index :: #force_no_inline proc(it: ^Interp, x: ^Index_Expr) -> Value {
	obj := eval(it, x.object)
	return index_value(it, obj, eval(it, x.index), x.line)
}

@(private = "file")
eval_self :: #force_no_inline proc(it: ^Interp, x: ^Self_Expr) -> Value {
	if it.self == nil { rt_error(it, x.line, "'self' used outside of a script instance"); return nil }
	return it.self.owner != nil ? Value(it.self.owner) : Value(it.self)
}

@(private = "file")
eval_unary :: #force_no_inline proc(it: ^Interp, x: ^Unary) -> Value {
	v := eval(it, x.operand)
	if x.op == .KW_Not { return !truthy(v) }
	#partial switch n in v {
	case i64:  return -n
	case f64:  return -n
	case Vec2: return -n
	case Vec3: return -n
	}
	rt_error(it, x.line, "cannot negate %s", type_name_of(v))
	return nil
}

@(private = "file")
eval_compare :: #force_no_inline proc(it: ^Interp, x: ^Compare) -> Value {
	l := eval(it, x.items[0])
	for op, i in x.ops {
		r := eval(it, x.items[i + 1])
		yes, _ := binary_op(it, op, l, r, x.line).(bool)
		if it.failed || !yes { return false }
		l = r
	}
	return true
}

@(private = "file")
eval_ternary :: #force_no_inline proc(it: ^Interp, x: ^Ternary) -> Value {
	yes := truthy(eval(it, x.cond))
	return eval(it, yes ? x.then_ : x.else_)
}

@(private = "file")
eval_array :: #force_no_inline proc(it: ^Interp, x: ^Array_Lit) -> Value {
	a := new_array(len(x.items))
	for item in x.items { append(&a.items, eval(it, item)) }
	return a
}

@(private = "file")
eval_dict :: #force_no_inline proc(it: ^Interp, x: ^Dict_Lit) -> Value {
	d := new_dict()
	for k, i in x.keys {
		key, ok := eval(it, k).(string)
		if !ok { rt_error(it, x.line, "dictionary keys must be String"); return nil }
		dict_set(d, key, eval(it, x.values[i]))
	}
	return d
}

// A name from outside the script: a property of its node, or something global.
@(private = "file")
find_name :: #force_no_inline proc(it: ^Interp, x: ^Ident_Expr) -> Value {
	owner := it.self != nil ? it.self.owner : nil
	class := owner != nil ? owner.class_name : ""
	if x.global == nil || raw_data(x.lacks) != raw_data(class) {
		if owner != nil && owner.vt.get != nil { if v, ok := owner.vt.get(owner, x.name); ok { return v } }
		if x.global == nil { x.global = it.globals[x.name] }
		if x.global == nil { return find_method_name(it, owner, x) }
		x.lacks = class // this kind of node has nothing called like that: do not ask again
	}
	return x.global.value
}

@(private = "file")
find_method_name :: #force_no_inline proc(it: ^Interp, owner: ^Native, x: ^Ident_Expr) -> Value {
	if owner != nil && !owner.dead { if c := bind_host(owner, x.name); c != nil { return c } }
	no_such_name(it, owner, x.name, x.line)
	return nil
}

@(private = "file")
no_such_name :: #force_no_inline proc(it: ^Interp, owner: ^Native, name: string, line: int) {
	if f := cur_frame(it); f != nil && f.fn != nil {
		for l in f.fn.locals {
			if l.name != name { continue }
			rt_error(it, line, l.from > line ? "'%s' has no value yet: it is declared later, in line %d" : "'%s' only lives inside the block of line %d: declare it before that block", name, l.from)
			return
		}
	}
	if hint := word_hint(name); hint != "" { rt_error(it, line, "there is nothing called '%s': %s", name, hint); return }
	rt_error(it, line, "there is nothing called '%s'%s", name, did_you_mean(name, names_near(it, owner, it.self, true)))
}

@(private = "file")
get_member :: #force_no_inline proc(it: ^Interp, obj: Value, m: ^Member, line: int) -> Value {
	switch o in obj {
	case ^Native, ^Instance:
		inst: ^Instance
		n: ^Native
		if x, is_native := o.(^Native); is_native { inst, n = x.instance, x } else { inst = o.(^Instance); n = inst.owner }
		if inst != nil {
			look_up(m, inst.script)
			if m.index >= 0 { return inst.fields[m.index] }
			if m.fn != nil { return bind(m.fn, inst) }
		}
		if n != nil {
			if n.dead { was_freed(it, "read", m.name, n, line); return nil }
			if n.vt.get != nil { if v, ok := n.vt.get(n, m.name); ok { return v } }
			if c := bind_host(n, m.name); c != nil { return c }
		}
		no_member(it, obj, n, inst, m.name, line)
		return nil
	case Vec2:
		switch m.name {
		case "x": return f64(o.x)
		case "y": return f64(o.y)
		}
	case Vec3:
		switch m.name {
		case "x": return f64(o.x)
		case "y": return f64(o.y)
		case "z": return f64(o.z)
		}
	case ^Dict: if v, ok := o.items[m.name]; ok { return v }
	case ^Callable:
		switch o.name {
		case "Vec2", "Vec3": rt_error(it, line, "there is no %s.%s: write its numbers, like %s", o.name, m.name, o.name == "Vec2" ? "Vec2(0, 0)" : "Vec3(0, 0, 0)")
		case "Color":        rt_error(it, line, "there is no Color.%s: write it as \"#ff8800\"", m.name)
		case: rt_error(it, line, "'%s' is a function: call it, %s(), before asking for its '%s'", o.name, o.name, m.name)
		}
		return nil
	case ^Array: if i := color_part(o, m.name); i >= 0 { return o.items[i] }
	case bool, i64, f64, string, ^Signal:
	case nil: of_nothing(it, line, "read", m); return nil
	}
	no_member(it, obj, nil, nil, m.name, line)
	return nil
}

// A color is a list of four numbers, and they also have a name: r, g, b and a.
@(private = "file")
color_part :: proc(a: ^Array, name: string) -> int {
	if len(a.items) != 4 || len(name) != 1 { return -1 }
	return strings.index_byte("rgba", name[0])
}

@(private = "file")
no_member :: #force_no_inline proc(it: ^Interp, obj: Value, n: ^Native, inst: ^Instance, name: string, line: int) {
	rt_error(it, line, "%s has no member '%s'%s", type_name_of(obj), name, wanted(type_name_of(obj), name, names_near(it, n, inst, false), n))
}

@(private = "file")
array_place :: proc(it: ^Interp, a: ^Array, key: Value, line: int) -> (int, bool) {
	i, ok := key.(i64)
	if !ok { rt_error(it, line, "array index must be int, got %s%s", type_name_of(key), type_name_of(key) == "float" ? " (use int())" : ""); return 0, false }
	n := i64(len(a.items))
	if i >= n || i < -n { rt_error(it, line, "array index %d out of range (size %d)", i, n); return 0, false }
	return int(i < 0 ? i + n : i), true // -1 is the last one
}

@(private = "file")
index_value :: #force_no_inline proc(it: ^Interp, obj, key: Value, line: int) -> Value {
	#partial switch o in obj {
	case ^Array:
		i, ok := array_place(it, o, key, line)
		return ok ? o.items[i] : nil
	case ^Dict:
		k, ok := key.(string)
		if !ok { rt_error(it, line, "dictionary keys must be String, got %s (use str())", type_name_of(key)); return nil }
		if v, found := o.items[k]; found { return v }
		rt_error(it, line, "key '%s' not found (get(\"%s\", other) does not fail)", k, k)
		return nil
	case string:
		i, ok := key.(i64)
		if !ok { rt_error(it, line, "string index must be int, got %s", type_name_of(key)); return nil }
		n := i64(text_length(o))
		if i >= n || i < -n { rt_error(it, line, "string index %d out of range (length %d)", i, n); return nil }
		c, _ := first_char(o[text_offset(o, int(i < 0 ? i + n : i)):])
		return c
	case Vec2: if i, ok := key.(i64); ok && (i == 0 || i == 1) { return f64(o[i]) }
	case Vec3: if i, ok := key.(i64); ok && i >= 0 && i <= 2 { return f64(o[i]) }
	}
	rt_error(it, line, "cannot index %s", type_name_of(obj))
	return nil
}
