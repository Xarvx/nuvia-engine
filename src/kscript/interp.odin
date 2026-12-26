package kscript

import "core:fmt"
import "core:math"
import "core:strings"

MAX_CALL_DEPTH :: 200
MAX_STEPS      :: 20_000_000 // per top-level call; guards against infinite loops

Slot :: struct {
	value:     Value,
	type_name: string,
	is_const:  bool,
}

Frame :: struct {
	scopes: [dynamic]map[string]Slot,
	self:   ^Instance,
	fn:     ^Func_Decl, // debugger: what runs in this frame, its script and the line being executed
	script: ^Script,
	line:   int,
}

Flow :: enum { Normal, Break, Continue, Return }

Interp :: struct {
	globals:  map[string]Value,
	frames:   [dynamic]^Frame,
	call_line: int, // line of the last call to the engine: its errors do not know theirs
	scripts:  map[string]^Script,
	failed:   bool,
	error:    string,
	last_reported: string,
	ret:      Value,
	steps:    int,
	depth:    int,
	// host hooks
	on_print: proc(msg: string),
	on_error: proc(msg: string),
	// GC: the host marks its own roots here with gc_mark_value (engine: node tree, tweens)
	gc_roots: proc(),
	dbg:      Debug, // breakpoints and stepping (debug.odin); inactive unless the host sets `dbg.pause`
}

interp_init :: proc(it: ^Interp) {
	it.globals = make(map[string]Value)
	it.scripts = make(map[string]^Script)
	it.on_print = proc(msg: string) { fmt.println(msg) }
	it.on_error = proc(msg: string) { fmt.eprintln("[KScript error]", msg) }
	register_builtins(it)
}

set_global :: proc(it: ^Interp, name: string, v: Value) { it.globals[name] = v }

register_builtin :: proc(it: ^Interp, name: string, fn: Builtin_Proc) {
	c := new(Callable)
	c.name = name
	c.builtin = fn
	it.globals[name] = c
}

rt_error :: proc(it: ^Interp, line: int, format: string, args: ..any) {
	if it.failed { return }
	it.failed = true
	at := line > 0 ? line : it.call_line
	msg := fmt.tprintf(format, ..args)
	if f := cur_frame(it); f != nil && f.script != nil && f.script.path != "" { it.error = fmt.aprintf("%s:%d: %s", f.script.path, at, msg); return }
	it.error = fmt.aprintf("line %d: %s", at, msg)
}

// ---------------- public API ----------------

compile :: proc(it: ^Interp, src, path: string) -> (^Script, string) {
	owned := strings.clone(path) // the caller's path may live in the temp allocator
	s, err := parse_script(src, owned)
	if err != "" { delete(owned); return nil, err }
	it.scripts[owned] = s
	return s, ""
}

instantiate :: proc(it: ^Interp, script: ^Script, owner: ^Native) -> ^Instance {
	inst := gc_new_instance()
	inst.script = script
	inst.owner = owner
	inst.fields = make(map[string]Value)
	inst.types = make(map[string]string)
	inst.consts = make(map[string]bool)
	if owner != nil { owner.instance = inst }

	for sd in script.signals {
		inst.fields[sd.name] = new_signal(sd.name)
	}
	// evaluate member initialisers in order, with `self` available
	frame := push_frame(it, inst)
	for m in script.members {
		v: Value
		if m.deferred { // @ready: filled in by run_ready_vars
			if m.type_name != "" { inst.types[m.name] = m.type_name }
			inst.fields[m.name] = nil
			continue
		}
		if m.init != nil { v = eval(it, m.init) }
		if it.failed { break }
		if m.type_name != "" {
			cv, ok := coerce(m.type_name, v)
			if !ok { rt_error(it, m.line, "cannot assign %s to '%s: %s'", type_name_of(v), m.name, m.type_name); break }
			v = cv
			inst.types[m.name] = m.type_name
		}
		inst.fields[m.name] = v
		if m.is_const { inst.consts[m.name] = true }
	}
	pop_frame(it, frame)
	report_if_failed(it)
	return inst
}

// Evaluates the `@ready var` initialisers (the node and its children are in the tree now). Called right before `_ready`.
run_ready_vars :: proc(it: ^Interp, inst: ^Instance) {
	if inst == nil { return }
	any := false
	for m in inst.script.members { if m.deferred { any = true; break } }
	if !any { return }
	top := it.depth == 0
	if top { it.steps = 0 }
	frame := push_frame(it, inst)
	for m in inst.script.members {
		if !m.deferred { continue }
		v: Value
		if m.init != nil { v = eval(it, m.init) }
		if it.failed { break }
		if m.type_name != "" {
			cv, ok := coerce(m.type_name, v)
			if !ok { rt_error(it, m.line, "cannot assign %s to '%s: %s'", type_name_of(v), m.name, m.type_name); break }
			v = cv
		}
		inst.fields[m.name] = v
	}
	pop_frame(it, frame)
	if top { report_if_failed(it) }
}

// An exported variable's declared type ("" if untyped), or ok = false when `name` is not an @export var.
export_type :: proc(script: ^Script, name: string) -> (type_name: string, ok: bool) {
	for m in script.members { if m.exported && m.name == name { return m.type_name, true } }
	return "", false
}

// Sets an @export var from the host (scene files). Returns false when the script has no such export.
set_export :: proc(it: ^Interp, inst: ^Instance, name: string, v: Value) -> (string, bool) {
	tn, ok := export_type(inst.script, name)
	if !ok { return "", false }
	val := v
	if tn != "" {
		cv, cok := coerce(tn, v)
		if !cok { return fmt.aprintf("cannot assign %s to '%s: %s'", type_name_of(v), name, tn), true }
		val = cv
	}
	inst.fields[name] = val
	return "", true
}

has_method :: proc(inst: ^Instance, name: string) -> bool {
	return inst != nil && name in inst.script.funcs
}

// Calls a script method by name from the host. Returns (result, found).
call_method :: proc(it: ^Interp, inst: ^Instance, name: string, args: ..Value) -> (Value, bool) {
	if inst == nil { return nil, false }
	fn, found := inst.script.funcs[name]
	if !found { return nil, false }
	top := it.depth == 0
	if top { it.steps = 0 }
	v := call_func(it, fn, inst, args)
	if top { report_if_failed(it) }
	return v, true
}

report_if_failed :: proc(it: ^Interp) {
	if it.failed {
		// the same error every frame would flood the log: report each distinct message once
		if it.error != it.last_reported {
			it.on_error(it.error)
			it.last_reported = it.error
		}
		it.failed = false
		it.error = ""
		// unwind any frames left over from the failure
		for len(it.frames) > 0 { pop_frame(it, it.frames[len(it.frames) - 1]) }
		it.depth = 0
	}
}

// ---------------- frames & scopes ----------------

push_frame :: proc(it: ^Interp, self: ^Instance) -> ^Frame {
	f := new(Frame)
	f.self = self
	f.scopes = make([dynamic]map[string]Slot)
	append(&f.scopes, make(map[string]Slot))
	append(&it.frames, f)
	return f
}
pop_frame :: proc(it: ^Interp, f: ^Frame) {
	for &s in f.scopes { delete(s) }
	delete(f.scopes)
	if len(it.frames) > 0 && it.frames[len(it.frames) - 1] == f { pop(&it.frames) }
	free(f)
}
cur_frame :: proc(it: ^Interp) -> ^Frame {
	if len(it.frames) == 0 { return nil }
	return it.frames[len(it.frames) - 1]
}
push_scope :: proc(f: ^Frame) { append(&f.scopes, make(map[string]Slot)) }
pop_scope :: proc(f: ^Frame) {
	s := pop(&f.scopes)
	delete(s)
}

// ---------------- type coercion ----------------

coerce :: proc(type_name: string, v: Value) -> (Value, bool) {
	switch type_name {
	case "", "Variant": return v, true
	case "int":
		if _, ok := v.(i64); ok { return v, true }
		return v, false
	case "float":
		#partial switch x in v {
		case f64: return v, true
		case i64: return f64(x), true
		}
		return v, false
	case "bool":
		if _, ok := v.(bool); ok { return v, true }
		return v, false
	case "String", "string":
		if _, ok := v.(string); ok { return v, true }
		return v, false
	case "Vec2":
		if _, ok := v.(Vec2); ok { return v, true }
		return v, false
	case "Vec3":
		if _, ok := v.(Vec3); ok { return v, true }
		return v, false
	case "Array":
		if _, ok := v.(^Array); ok { return v, true }
		return v, false
	case "Dict", "Dictionary":
		if _, ok := v.(^Dict); ok { return v, true }
		return v, false
	}
	// class types: lenient (null, native or script instance)
	#partial switch _ in v {
	case nil, ^Native, ^Instance: return v, true
	}
	return v, false
}

// ---------------- function calls ----------------

call_callable :: proc(it: ^Interp, c: ^Callable, args: []Value, line := 0) -> Value {
	if c.builtin != nil { return c.builtin(it, args) }
	if c.fn != nil { return call_func(it, c.fn, c.bound, args) }
	return nil
}

call_func :: proc(it: ^Interp, fn: ^Func_Decl, self: ^Instance, args: []Value) -> Value {
	if it.depth >= MAX_CALL_DEPTH {
		rt_error(it, fn.line, "stack overflow in '%s'", fn.name)
		return nil
	}
	if len(args) > len(fn.params) {
		rt_error(it, fn.line, "'%s' takes %d argument(s), got %d", fn.name, len(fn.params), len(args))
		return nil
	}
	it.depth += 1
	frame := push_frame(it, self)
	frame.fn = fn
	if self != nil { frame.script = self.script }
	for prm, i in fn.params {
		v: Value
		if i < len(args) {
			v = args[i]
		} else if prm.default != nil {
			v = eval(it, prm.default)
		} else {
			rt_error(it, fn.line, "missing argument '%s' in call to '%s'", prm.name, fn.name)
			break
		}
		if prm.type_name != "" {
			cv, ok := coerce(prm.type_name, v)
			if !ok { rt_error(it, fn.line, "argument '%s' expects %s, got %s", prm.name, prm.type_name, type_name_of(v)); break }
			v = cv
		}
		frame.scopes[0][prm.name] = Slot{value = v, type_name = prm.type_name}
	}
	it.ret = nil
	if !it.failed { exec_block(it, fn.body) }
	result := it.ret
	it.ret = nil
	pop_frame(it, frame)
	it.depth -= 1
	return result
}

// ---------------- statements ----------------

exec_block :: proc(it: ^Interp, b: Block) -> Flow {
	f := cur_frame(it)
	push_scope(f)
	defer pop_scope(f)
	for s in b {
		fl := exec(it, s)
		if it.failed { return .Normal }
		if fl != .Normal { return fl }
	}
	return .Normal
}

tick :: proc(it: ^Interp, line: int) -> bool {
	it.steps += 1
	if it.steps > MAX_STEPS {
		rt_error(it, line, "script exceeded the execution limit (infinite loop?)")
		return false
	}
	return true
}

exec :: proc(it: ^Interp, s: Stmt) -> Flow {
	if it.dbg.active { debug_hook(it, s) }
	f := cur_frame(it)
	switch st in s {
	case ^Var_Decl:
		v: Value
		if st.init != nil { v = eval(it, st.init) }
		if it.failed { return .Normal }
		tn := st.type_name
		if tn != "" {
			cv, ok := coerce(tn, v)
			if !ok { rt_error(it, st.line, "cannot assign %s to '%s: %s'", type_name_of(v), st.name, tn); return .Normal }
			v = cv
		}
		f.scopes[len(f.scopes) - 1][st.name] = Slot{value = v, type_name = tn, is_const = st.is_const}
	case ^Assign:
		exec_assign(it, st)
	case ^Expr_Stmt:
		eval(it, st.expr)
	case ^If_Stmt:
		for c, i in st.conds {
			cv := eval(it, c)
			if it.failed { return .Normal }
			if truthy(cv) { return exec_block(it, st.blocks[i]) }
		}
		if st.has_else { return exec_block(it, st.else_) }
	case ^While_Stmt:
		for {
			if !tick(it, st.line) { return .Normal }
			cv := eval(it, st.cond)
			if it.failed || !truthy(cv) { break }
			fl := exec_block(it, st.body)
			if it.failed { return .Normal }
			if fl == .Break { break }
			if fl == .Return { return .Return }
		}
	case ^For_Stmt:
		return exec_for(it, st)
	case ^Match_Stmt:
		subj := eval(it, st.subject)
		if it.failed { return .Normal }
		for p, i in st.patterns {
			hit := p == nil
			if !hit {
				pv := eval(it, p)
				if it.failed { return .Normal }
				hit = values_equal(subj, pv)
			}
			if hit { return exec_block(it, st.blocks[i]) }
		}
	case ^Return_Stmt:
		v: Value
		if st.value != nil { v = eval(it, st.value) }
		if it.failed { return .Normal }
		it.ret = v
		return .Return
	case ^Break_Stmt:    return .Break
	case ^Continue_Stmt: return .Continue
	case ^Pass_Stmt:
	}
	return .Normal
}

exec_for :: proc(it: ^Interp, st: ^For_Stmt) -> Flow {
	iter := eval(it, st.iter)
	if it.failed { return .Normal }
	f := cur_frame(it)

	run_body :: proc(it: ^Interp, st: ^For_Stmt, f: ^Frame, v: Value) -> (stop: bool, fl: Flow) {
		if !tick(it, st.line) { return true, .Normal }
		push_scope(f)
		defer pop_scope(f)
		f.scopes[len(f.scopes) - 1][st.var_name] = Slot{value = v}
		r := exec_block(it, st.body)
		if it.failed { return true, .Normal }
		switch r {
		case .Break:  return true, .Normal
		case .Return: return true, .Return
		case .Continue, .Normal:
		}
		return false, .Normal
	}

	#partial switch x in iter {
	case i64:
		for i in 0 ..< x {
			if stop, fl := run_body(it, st, f, i); stop { return fl }
		}
	case ^Array:
		for i := 0; i < len(x.items); i += 1 {
			if stop, fl := run_body(it, st, f, x.items[i]); stop { return fl }
		}
	case ^Dict:
		keys := make([dynamic]string, context.temp_allocator)
		for k in x.order { append(&keys, k) }
		for k in keys {
			// keys are owned by the dict: hand the script its own copy
			if stop, fl := run_body(it, st, f, gc_string(strings.clone(k))); stop { return fl }
		}
	case string:
		for r in x {
			if stop, fl := run_body(it, st, f, gc_string(fmt.aprintf("%c", r))); stop { return fl }
		}
	case:
		rt_error(it, st.line, "cannot iterate over %s", type_name_of(iter))
	}
	return .Normal
}

exec_assign :: proc(it: ^Interp, st: ^Assign) {
	rhs := eval(it, st.value)
	if it.failed { return }
	if st.op != .Assign {
		cur := eval(it, st.target)
		if it.failed { return }
		op: Token_Kind
		#partial switch st.op {
		case .PlusAssign:    op = .Plus
		case .MinusAssign:   op = .Minus
		case .StarAssign:    op = .Star
		case .SlashAssign:   op = .Slash
		case .PercentAssign: op = .Percent
		}
		rhs = binary_op(it, op, cur, rhs, st.line)
		if it.failed { return }
	}
	assign_to(it, st.target, rhs, st.line)
}

assign_to :: proc(it: ^Interp, target: Expr, v: Value, line: int) {
	switch t in target {
	case ^Ident_Expr:
		set_var(it, t.name, v, line)
	case ^Member:
		obj := eval(it, t.object)
		if it.failed { return }
		switch o in obj {
		case Vec2:
			nv := o
			fv, ok := to_f64(v)
			if !ok { rt_error(it, line, "Vec2.%s expects a number", t.name); return }
			switch t.name {
			case "x": nv.x = f32(fv)
			case "y": nv.y = f32(fv)
			case: rt_error(it, line, "Vec2 has no member '%s'", t.name); return
			}
			assign_to(it, t.object, nv, line)
		case Vec3:
			nv := o
			fv, ok := to_f64(v)
			if !ok { rt_error(it, line, "Vec3.%s expects a number", t.name); return }
			switch t.name {
			case "x": nv.x = f32(fv)
			case "y": nv.y = f32(fv)
			case "z": nv.z = f32(fv)
			case: rt_error(it, line, "Vec3 has no member '%s'", t.name); return
			}
			assign_to(it, t.object, nv, line)
		case ^Native:   native_set(it, o, t.name, v, line)
		case ^Instance: instance_set(it, o, t.name, v, line)
		case ^Dict:     dict_set(o, t.name, v)
		case bool, i64, f64, string, ^Array, ^Callable, ^Signal:
			rt_error(it, line, "cannot set member '%s' on %s", t.name, type_name_of(obj))
		case nil:
			rt_error(it, line, "cannot set member '%s' on null", t.name)
		}
	case ^Index_Expr:
		obj := eval(it, t.object)
		idx := eval(it, t.index)
		if it.failed { return }
		#partial switch o in obj {
		case ^Array:
			i, ok := idx.(i64)
			if !ok { rt_error(it, line, "array index must be int"); return }
			if i < 0 { i += i64(len(o.items)) }
			if i < 0 || int(i) >= len(o.items) { rt_error(it, line, "array index %d out of range", i); return }
			o.items[i] = v
		case ^Dict:
			k, ok := idx.(string)
			if !ok { rt_error(it, line, "dictionary keys must be String"); return }
			dict_set(o, k, v)
		case: rt_error(it, line, "cannot index-assign %s", type_name_of(obj))
		}
	case ^Lit, ^Self_Expr, ^Unary, ^Binary, ^Call, ^Array_Lit, ^Dict_Lit, ^Ternary:
		rt_error(it, line, "invalid assignment target")
	}
}

set_var :: proc(it: ^Interp, name: string, v: Value, line: int) {
	f := cur_frame(it)
	for i := len(f.scopes) - 1; i >= 0; i -= 1 {
		if slot, ok := &f.scopes[i][name]; ok {
			if slot.is_const { rt_error(it, line, "cannot assign to constant '%s'", name); return }
			cv, cok := coerce(slot.type_name, v)
			if !cok { rt_error(it, line, "cannot assign %s to '%s: %s'", type_name_of(v), name, slot.type_name); return }
			slot.value = cv
			return
		}
	}
	if f.self != nil {
		if instance_has(f.self, name) { instance_set(it, f.self, name, v, line); return }
		o := f.self.owner
		if o != nil && o.vt.set != nil && o.vt.set(o, name, v) { return }
	}
	rt_error(it, line, "undefined variable '%s'", name)
}

instance_has :: proc(inst: ^Instance, name: string) -> bool {
	if name in inst.fields { return true }
	return false
}

instance_set :: proc(it: ^Interp, inst: ^Instance, name: string, v: Value, line: int) {
	if name in inst.fields {
		if inst.consts[name] { rt_error(it, line, "cannot assign to constant '%s'", name); return }
		tn := inst.types[name]
		cv, ok := coerce(tn, v)
		if !ok { rt_error(it, line, "cannot assign %s to '%s: %s'", type_name_of(v), name, tn); return }
		inst.fields[name] = cv
		return
	}
	if inst.owner != nil && inst.owner.vt.set != nil && inst.owner.vt.set(inst.owner, name, v) { return }
	rt_error(it, line, "'%s' has no property '%s'", inst.script.path, name)
}

native_set :: proc(it: ^Interp, n: ^Native, name: string, v: Value, line: int) {
	if n.instance != nil && name in n.instance.fields { instance_set(it, n.instance, name, v, line); return }
	if n.vt.set != nil && n.vt.set(n, name, v) { return }
	rt_error(it, line, "%s has no settable property '%s'", n.class_name, name)
}

// ---------------- expressions ----------------

lookup :: proc(it: ^Interp, name: string, line: int) -> (Value, bool) {
	f := cur_frame(it)
	if f != nil {
		for i := len(f.scopes) - 1; i >= 0; i -= 1 {
			if slot, ok := f.scopes[i][name]; ok { return slot.value, true }
		}
		if f.self != nil {
			if v, ok := instance_get(it, f.self, name); ok { return v, true }
		}
	}
	if v, ok := it.globals[name]; ok { return v, true }
	return nil, false
}

instance_get :: proc(it: ^Interp, inst: ^Instance, name: string) -> (Value, bool) {
	if v, ok := inst.fields[name]; ok { return v, true }
	if fn, ok := inst.script.funcs[name]; ok {
		c := new_callable()
		c^ = {name = name, fn = fn, bound = inst}
		return c, true
	}
	if inst.owner != nil {
		if inst.owner.vt.get != nil {
			if v, ok := inst.owner.vt.get(inst.owner, name); ok { return v, true }
		}
	}
	return nil, false
}

native_get :: proc(it: ^Interp, n: ^Native, name: string) -> (Value, bool) {
	if n.instance != nil {
		if v, ok := instance_get(it, n.instance, name); ok { return v, true }
	}
	if n.vt.get != nil { return n.vt.get(n, name) }
	return nil, false
}

eval :: proc(it: ^Interp, e: Expr) -> Value {
	if it.failed { return nil }
	switch x in e {
	case ^Lit: return x.value
	case ^Ident_Expr:
		if v, ok := lookup(it, x.name, x.line); ok { return v }
		rt_error(it, x.line, "undefined identifier '%s'", x.name)
	case ^Self_Expr:
		f := cur_frame(it)
		if f == nil || f.self == nil { rt_error(it, x.line, "'self' used outside of a script instance"); return nil }
		return f.self
	case ^Unary:
		v := eval(it, x.operand)
		if it.failed { return nil }
		#partial switch x.op {
		case .KW_Not: return !truthy(v)
		case .Minus:
			#partial switch n in v {
			case i64:  return -n
			case f64:  return -n
			case Vec2: return -n
			case Vec3: return -n
			}
			rt_error(it, x.line, "cannot negate %s", type_name_of(v))
		}
	case ^Binary:
		// short-circuit logic first
		if x.op == .KW_And {
			l := eval(it, x.left)
			if it.failed || !truthy(l) { return false }
			return truthy(eval(it, x.right))
		}
		if x.op == .KW_Or {
			l := eval(it, x.left)
			if it.failed { return nil }
			if truthy(l) { return true }
			return truthy(eval(it, x.right))
		}
		l := eval(it, x.left)
		r := eval(it, x.right)
		if it.failed { return nil }
		return binary_op(it, x.op, l, r, x.line)
	case ^Ternary:
		c := eval(it, x.cond)
		if it.failed { return nil }
		return eval(it, truthy(c) ? x.then_ : x.else_)
	case ^Array_Lit:
		a := new_array()
		for item in x.items {
			append(&a.items, eval(it, item))
		}
		return a
	case ^Dict_Lit:
		d := new_dict()
		for k, i in x.keys {
			kv := eval(it, k)
			ks, ok := kv.(string)
			if !ok { rt_error(it, x.line, "dictionary keys must be String"); return nil }
			dict_set(d, ks, eval(it, x.values[i]))
		}
		return d
	case ^Member:
		obj := eval(it, x.object)
		if it.failed { return nil }
		return get_member(it, obj, x.name, x.line)
	case ^Index_Expr:
		obj := eval(it, x.object)
		idx := eval(it, x.index)
		if it.failed { return nil }
		return index_value(it, obj, idx, x.line)
	case ^Call:
		return eval_call(it, x)
	}
	return nil
}

get_member :: proc(it: ^Interp, obj: Value, name: string, line: int) -> Value {
	switch o in obj {
	case Vec2:
		switch name {
		case "x": return f64(o.x)
		case "y": return f64(o.y)
		}
	case Vec3:
		switch name {
		case "x": return f64(o.x)
		case "y": return f64(o.y)
		case "z": return f64(o.z)
		}
	case ^Native:
		if v, ok := native_get(it, o, name); ok { return v }
	case ^Instance:
		if v, ok := instance_get(it, o, name); ok { return v }
	case ^Dict:
		if v, ok := o.items[name]; ok { return v }
	case ^Signal:
		// methods handled in calls
	case bool, i64, f64, string, ^Array, ^Callable:
	case nil:
		rt_error(it, line, "cannot read '%s' of null", name)
		return nil
	}
	rt_error(it, line, "%s has no member '%s'", type_name_of(obj), name)
	return nil
}

index_value :: proc(it: ^Interp, obj, idx: Value, line: int) -> Value {
	#partial switch o in obj {
	case ^Array:
		i, ok := idx.(i64)
		if !ok { rt_error(it, line, "array index must be int"); return nil }
		if i < 0 { i += i64(len(o.items)) }
		if i < 0 || int(i) >= len(o.items) { rt_error(it, line, "array index %d out of range (size %d)", i, len(o.items)); return nil }
		return o.items[i]
	case ^Dict:
		k, ok := idx.(string)
		if !ok { rt_error(it, line, "dictionary keys must be String"); return nil }
		if v, found := o.items[k]; found { return v }
		rt_error(it, line, "key '%s' not found", k)
		return nil
	case string:
		i, ok := idx.(i64)
		if !ok { rt_error(it, line, "string index must be int"); return nil }
		if i < 0 { i += i64(len(o)) }
		if i < 0 || int(i) >= len(o) { rt_error(it, line, "string index out of range"); return nil }
		return gc_string(strings.clone(o[i:i + 1])) // never alias another string's memory
	case Vec2:
		i, ok := idx.(i64)
		if ok && (i == 0 || i == 1) { return f64(o[i]) }
	case Vec3:
		i, ok := idx.(i64)
		if ok && i >= 0 && i <= 2 { return f64(o[i]) }
	}
	rt_error(it, line, "cannot index %s", type_name_of(obj))
	return nil
}

eval_call :: proc(it: ^Interp, c: ^Call) -> Value {
	// evaluate args (temp allocation: lifetime = this call)
	args := make([dynamic]Value, 0, len(c.args), context.temp_allocator)

	// method call: obj.name(args)
	if m, ok := c.callee.(^Member); ok {
		obj := eval(it, m.object)
		if it.failed { return nil }
		for a in c.args { append(&args, eval(it, a)) }
		if it.failed { return nil }
		return call_member(it, obj, m.name, args[:], c.line)
	}

	// bare call `get_node("x")`: not a variable => method of the owner node (implicit self)
	if id, ok := c.callee.(^Ident_Expr); ok {
		if _, found := lookup(it, id.name, id.line); !found {
			f := cur_frame(it)
			if f != nil && f.self != nil && f.self.owner != nil {
				for a in c.args { append(&args, eval(it, a)) }
				if it.failed { return nil }
				return call_member(it, f.self, id.name, args[:], c.line)
			}
		}
	}

	callee := eval(it, c.callee)
	if it.failed { return nil }
	for a in c.args { append(&args, eval(it, a)) }
	if it.failed { return nil }
	if cb, ok := callee.(^Callable); ok { return call_callable(it, cb, args[:], c.line) }
	rt_error(it, c.line, "%s is not callable", type_name_of(callee))
	return nil
}

call_member :: proc(it: ^Interp, obj: Value, name: string, args: []Value, line: int) -> Value {
	switch o in obj {
	case ^Native:
		if o.instance != nil {
			if fn, ok := o.instance.script.funcs[name]; ok { return call_func(it, fn, o.instance, args) }
		}
		if o.vt.call != nil {
			it.call_line = line
			if v, ok := o.vt.call(it, o, name, args); ok { return v }
		}
	case ^Instance:
		if fn, ok := o.script.funcs[name]; ok { return call_func(it, fn, o, args) }
		if v, ok := o.fields[name]; ok {
			if cb, isc := v.(^Callable); isc { return call_callable(it, cb, args, line) }
		}
		if o.owner != nil && o.owner.vt.call != nil {
			it.call_line = line
			if v, ok := o.owner.vt.call(it, o.owner, name, args); ok { return v }
		}
	case ^Signal:
		return signal_method(it, o, name, args, line)
	case ^Array:
		if v, ok := array_method(it, o, name, args, line); ok { return v }
	case ^Dict:
		if v, ok := dict_method(it, o, name, args, line); ok { return v }
		if v, ok := o.items[name]; ok {
			if cb, isc := v.(^Callable); isc { return call_callable(it, cb, args, line) }
		}
	case string:
		if v, ok := string_method(it, o, name, args, line); ok { return v }
	case Vec2:
		if v, ok := vec2_method(it, o, name, args, line); ok { return v }
	case Vec3:
		if v, ok := vec3_method(it, o, name, args, line); ok { return v }
	case bool, i64, f64, ^Callable:
	case nil:
		rt_error(it, line, "cannot call '%s' on null", name)
		return nil
	}
	if !it.failed { rt_error(it, line, "%s has no method '%s'", type_name_of(obj), name) }
	return nil
}

// Host-side emit (engine -> script), with the same step/error handling as call_method.
emit_signal :: proc(it: ^Interp, s: ^Signal, args: ..Value) {
	if s == nil || len(s.listeners) == 0 { return }
	top := it.depth == 0
	if top { it.steps = 0 }
	signal_method(it, s, "emit", args, 0)
	if top { report_if_failed(it) }
}

signal_method :: proc(it: ^Interp, s: ^Signal, name: string, args: []Value, line: int) -> Value {
	switch name {
	case "emit":
		// copy listeners: a handler may connect/disconnect while emitting
		ls := make([dynamic]^Callable, context.temp_allocator)
		for l in s.listeners { append(&ls, l) }
		for l in ls {
			call_callable(it, l, args, line)
			if it.failed { break }
		}
		return nil
	case "connect":
		if len(args) != 1 { rt_error(it, line, "connect(callable) takes 1 argument"); return nil }
		if cb, ok := args[0].(^Callable); ok { append(&s.listeners, cb); return nil }
		rt_error(it, line, "connect expects a method, e.g. connect(self.on_hit)")
	case "disconnect":
		if len(args) == 1 {
			if cb, ok := args[0].(^Callable); ok {
				for l, i in s.listeners {
					if l.fn == cb.fn && l.bound == cb.bound { ordered_remove(&s.listeners, i); break }
				}
			}
		}
		return nil
	}
	rt_error(it, line, "Signal has no method '%s'", name)
	return nil
}

// ---------------- operators ----------------

binary_op :: proc(it: ^Interp, op: Token_Kind, a, b: Value, line: int) -> Value {
	#partial switch op {
	case .Eq:  return values_equal(a, b)
	case .Neq: return !values_equal(a, b)
	case .KW_In: return value_in(it, a, b, line)
	}

	// int (op) int
	if ia, ok := a.(i64); ok {
		if ib, ok2 := b.(i64); ok2 {
			#partial switch op {
			case .Plus:  return ia + ib
			case .Minus: return ia - ib
			case .Star:  return ia * ib
			case .Slash:
				if ib == 0 { rt_error(it, line, "integer division by zero"); return nil }
				return ia / ib
			case .Percent:
				if ib == 0 { rt_error(it, line, "integer modulo by zero"); return nil }
				return ia %% ib
			case .StarStar:
				if ib >= 0 {
					r: i64 = 1
					for _ in 0 ..< ib { r *= ia }
					return r
				}
				return math.pow(f64(ia), f64(ib))
			case .Lt: return ia < ib
			case .Le: return ia <= ib
			case .Gt: return ia > ib
			case .Ge: return ia >= ib
			}
		}
	}
	// numeric mix
	_, a_bool := a.(bool)
	_, b_bool := b.(bool)
	if fa, ok := to_f64(a); ok && !a_bool {
		if fb, ok2 := to_f64(b); ok2 && !b_bool {
			#partial switch op {
			case .Plus:  return fa + fb
			case .Minus: return fa - fb
			case .Star:  return fa * fb
			case .Slash: return fa / fb
			case .Percent: return math.mod(fa, fb)
			case .StarStar: return math.pow(fa, fb)
			case .Lt: return fa < fb
			case .Le: return fa <= fb
			case .Gt: return fa > fb
			case .Ge: return fa >= fb
			}
		}
	}
	// Vec2
	if va, ok := a.(Vec2); ok {
		if vb, ok2 := b.(Vec2); ok2 {
			#partial switch op {
			case .Plus:  return va + vb
			case .Minus: return va - vb
			case .Star:  return va * vb
			case .Slash: return va / vb
			}
		}
		if fb, ok2 := to_f64(b); ok2 {
			#partial switch op {
			case .Star:  return va * f32(fb)
			case .Slash: return va / f32(fb)
			}
		}
	}
	if vb, ok := b.(Vec2); ok {
		if fa, ok2 := to_f64(a); ok2 && op == .Star { return vb * f32(fa) }
	}
	// Vec3
	if va, ok := a.(Vec3); ok {
		if vb, ok2 := b.(Vec3); ok2 {
			#partial switch op {
			case .Plus:  return va + vb
			case .Minus: return va - vb
			case .Star:  return va * vb
			case .Slash: return va / vb
			}
		}
		if fb, ok2 := to_f64(b); ok2 {
			#partial switch op {
			case .Star:  return va * f32(fb)
			case .Slash: return va / f32(fb)
			}
		}
	}
	if vb, ok := b.(Vec3); ok {
		if fa, ok2 := to_f64(a); ok2 && op == .Star { return vb * f32(fa) }
	}
	// strings
	if sa, ok := a.(string); ok {
		#partial switch op {
		case .Plus:
			if sb, ok2 := b.(string); ok2 { return gc_string(strings.concatenate({sa, sb})) }
			rt_error(it, line, "cannot add String and %s (use str())", type_name_of(b))
			return nil
		case .Star:
			if n, ok2 := b.(i64); ok2 && n >= 0 { return gc_string(strings.repeat(sa, int(n))) }
		case .Percent:
			return format_percent(sa, b)
		case .Lt, .Le, .Gt, .Ge:
			if sb, ok2 := b.(string); ok2 {
				c := strings.compare(sa, sb)
				#partial switch op {
				case .Lt: return c < 0
				case .Le: return c <= 0
				case .Gt: return c > 0
				case .Ge: return c >= 0
				}
			}
		}
	}
	// arrays
	if aa, ok := a.(^Array); ok && op == .Plus {
		if ab, ok2 := b.(^Array); ok2 {
			r := new_array()
			append(&r.items, ..aa.items[:])
			append(&r.items, ..ab.items[:])
			return r
		}
	}
	rt_error(it, line, "unsupported operands for %v: %s and %s", op, type_name_of(a), type_name_of(b))
	return nil
}

value_in :: proc(it: ^Interp, needle, hay: Value, line: int) -> Value {
	#partial switch h in hay {
	case ^Array:
		for v in h.items { if values_equal(v, needle) { return true } }
		return false
	case ^Dict:
		if k, ok := needle.(string); ok { return k in h.items }
		return false
	case string:
		if n, ok := needle.(string); ok { return strings.contains(h, n) }
	}
	rt_error(it, line, "'in' not supported for %s", type_name_of(hay))
	return nil
}

// "%d items, %s" % [3, "x"]   (GDScript-style formatting)
format_percent :: proc(fmt_str: string, arg: Value) -> Value {
	one := [1]Value{arg}
	args := one[:]
	if arr, ok := arg.(^Array); ok { args = arr.items[:] }
	sb := strings.builder_make()
	ai := 0
	i := 0
	for i < len(fmt_str) {
		c := fmt_str[i]
		if c != '%' { strings.write_byte(&sb, c); i += 1; continue }
		i += 1
		if i >= len(fmt_str) { break }
		if fmt_str[i] == '%' { strings.write_byte(&sb, '%'); i += 1; continue }
		// like C: %5d leaves room for 5 characters, %-5s fills on the right, %02d fills with zeros
		left, zeros := false, false
		for i < len(fmt_str) && (fmt_str[i] == '-' || fmt_str[i] == '0') { if fmt_str[i] == '-' { left = true } else { zeros = true }; i += 1 }
		width := 0
		for i < len(fmt_str) && fmt_str[i] >= '0' && fmt_str[i] <= '9' { width = min(width * 10 + int(fmt_str[i] - '0'), 1000); i += 1 }
		prec := -1
		if fmt_str[i] == '.' {
			i += 1
			prec = 0
			for i < len(fmt_str) && fmt_str[i] >= '0' && fmt_str[i] <= '9' { prec = min(prec * 10 + int(fmt_str[i] - '0'), 100); i += 1 }
		}
		if i >= len(fmt_str) { break }
		spec := fmt_str[i]
		i += 1
		v: Value
		if ai < len(args) { v = args[ai]; ai += 1 }
		from := len(sb.buf)
		number := false
		switch spec {
		case 'd':
			if f, ok := to_f64(v); ok { fmt.sbprintf(&sb, "%d", i64(f)); number = true } else { strings.write_string(&sb, to_string(v)) }
		case 'f':
			f, _ := to_f64(v)
			fmt.sbprintf(&sb, "%.*f", prec < 0 ? 6 : prec, f)
			number = true
		case: strings.write_string(&sb, to_string(v))
		}
		if room := width - strings.rune_count(string(sb.buf[from:])); room > 0 {
			zeros &&= number && !left
			at := left ? len(sb.buf) : from
			if zeros && sb.buf[from] == '-' { at += 1 }
			for _ in 0 ..< room { inject_at(&sb.buf, at, zeros ? '0' : ' ') }
		}
	}
	return gc_string(strings.to_string(sb))
}

// Evaluates a single expression (used by scene files: `position = Vec2(1, 2)`).
eval_expression :: proc(it: ^Interp, src: string) -> (Value, string) {
	// Tokens and AST are throw-away: they live in the temp allocator (freed at end of frame) and the result
	// is detached from them below. Only error text is copied to the heap.
	e: Expr
	heap := context.allocator
	{
		context.allocator = context.temp_allocator
		toks, lerr, lok := tokenize(src)
		if !lok { return nil, strings.clone(lerr, heap) }
		p := Parser{toks = toks[:]}
		p.script = new(Script)
		p.script.path = "<expr>"
		e = parse_expr(&p)
		if p.err == "" && peek(&p).kind != .Newline && peek(&p).kind != .EOF { fail(&p, "unexpected trailing tokens") }
		if p.err != "" { return nil, strings.clone(p.err, heap) }
	}
	frame := push_frame(it, nil)
	v := eval(it, e)
	pop_frame(it, frame)
	if it.failed {
		err := it.error
		it.failed = false
		it.error = ""
		return nil, err
	}
	return detach_value(v), ""
}

// Makes a value independent from the (temporary) AST it was evaluated from: string literals alias AST memory,
// so they are copied into GC-managed strings, recursively through arrays and dicts.
detach_value :: proc(v: Value) -> Value {
	switch x in v {
	case string: return gc_string(strings.clone(x))
	case ^Array:
		for &item in x.items { item = detach_value(item) }
	case ^Dict:
		for _, &item in x.items { item = detach_value(item) }
	case nil, bool, i64, f64, Vec2, Vec3, ^Native, ^Instance, ^Callable, ^Signal:
	}
	return v
}

// Hot reload: makes a live instance run `script` (a freshly compiled version of the same file). Its variables keep their
// values; variables and signals that the new version adds get their initial value. Callables created before the swap keep
// running the old code until they are fetched again.
hot_swap :: proc(it: ^Interp, inst: ^Instance, script: ^Script) {
	inst.script = script
	for sd in script.signals { if !(sd.name in inst.fields) { inst.fields[sd.name] = new_signal(sd.name) } }
	frame := push_frame(it, inst)
	for m in script.members {
		if m.name in inst.fields { continue }
		v: Value
		if m.init != nil && !m.deferred { v = eval(it, m.init) }
		if it.failed { break }
		if m.type_name != "" {
			if cv, ok := coerce(m.type_name, v); ok { v = cv }
			inst.types[m.name] = m.type_name
		}
		inst.fields[m.name] = v
		if m.is_const { inst.consts[m.name] = true }
	}
	pop_frame(it, frame)
	report_if_failed(it)
}
