package kscript

import "core:fmt"
import "core:strings"

Vec2 :: [2]f32
Vec3 :: [3]f32

// Dynamic value of KScript. `nil` (the union's zero value) is `null`.
Value :: union {
	bool,
	i64,
	f64,
	string,
	Vec2,
	Vec3,
	^Array,
	^Dict,
	^Native,
	^Instance,
	^Callable,
	^Signal,
}

Array :: struct { items: [dynamic]Value, gc_epoch: u32 }
Dict  :: struct { items: map[string]Value, order: [dynamic]string, gc_epoch: u32 }

// Bridge for engine objects (nodes, Input, ...). The kscript package knows nothing about the engine.
Native_VTable :: struct {
	get:  proc(self: ^Native, name: string) -> (Value, bool),
	set:  proc(self: ^Native, name: string, v: Value) -> bool,
	call: proc(it: ^Interp, self: ^Native, name: string, args: []Value) -> (Value, bool),
	// GC: mark every script Value this native keeps alive (children, signals...) with gc_mark_value
	trace: proc(self: ^Native),
}
Native :: struct {
	class_name: string,
	data:       rawptr,
	vt:         ^Native_VTable,
	instance:   ^Instance, // script attached to this native object (if any)
}

// A running instance of a Script attached to a native owner.
Instance :: struct {
	script: ^Script,
	fields: map[string]Value,
	types:  map[string]string,
	consts: map[string]bool,
	owner:  ^Native,
	gc_epoch: u32,
}

Builtin_Proc :: proc(it: ^Interp, args: []Value) -> Value

// Callable: script method bound to an instance, or a builtin.
Callable :: struct {
	name:     string,
	fn:       ^Func_Decl,
	bound:    ^Instance,
	builtin:  Builtin_Proc,
	gc_epoch: u32,
}

Signal :: struct {
	name:      string,
	listeners: [dynamic]^Callable,
	gc_epoch:  u32,
}

type_name_of :: proc(v: Value) -> string {
	switch x in v {
	case nil:        return "null"
	case bool:       return "bool"
	case i64:        return "int"
	case f64:        return "float"
	case string:     return "String"
	case Vec2:       return "Vec2"
	case Vec3:       return "Vec3"
	case ^Array:     return "Array"
	case ^Dict:      return "Dict"
	case ^Native:    return x.class_name
	case ^Instance:  return x.script.path
	case ^Callable:  return "Callable"
	case ^Signal:    return "Signal"
	}
	return "?"
}

truthy :: proc(v: Value) -> bool {
	switch x in v {
	case nil:        return false
	case bool:       return x
	case i64:        return x != 0
	case f64:        return x != 0
	case string:     return len(x) > 0
	case Vec2:       return x != {}
	case Vec3:       return x != {}
	case ^Array:     return len(x.items) > 0
	case ^Dict:      return len(x.items) > 0
	case ^Native, ^Instance, ^Callable, ^Signal: return true
	}
	return false
}

to_f64 :: proc(v: Value) -> (f64, bool) {
	#partial switch x in v {
	case i64: return f64(x), true
	case f64: return x, true
	case bool: return x ? 1 : 0, true
	}
	return 0, false
}

to_string :: proc(v: Value, allocator := context.temp_allocator) -> string {
	context.allocator = allocator
	switch x in v {
	case nil:     return "null"
	case bool:    return x ? "true" : "false"
	case i64:     return fmt.aprintf("%d", x)
	case f64:
		s := fmt.aprintf("%v", x)
		return s
	case string:  return x
	case Vec2:    return fmt.aprintf("(%v, %v)", x.x, x.y)
	case Vec3:    return fmt.aprintf("(%v, %v, %v)", x.x, x.y, x.z)
	case ^Array:
		sb := strings.builder_make()
		strings.write_byte(&sb, '[')
		for it, i in x.items {
			if i > 0 { strings.write_string(&sb, ", ") }
			if s, is_s := it.(string); is_s { fmt.sbprintf(&sb, "\"%s\"", s) } else { strings.write_string(&sb, to_string(it)) }
		}
		strings.write_byte(&sb, ']')
		return strings.to_string(sb)
	case ^Dict:
		sb := strings.builder_make()
		strings.write_byte(&sb, '{')
		for k, i in x.order {
			if i > 0 { strings.write_string(&sb, ", ") }
			fmt.sbprintf(&sb, "\"%s\": %s", k, to_string(x.items[k]))
		}
		strings.write_byte(&sb, '}')
		return strings.to_string(sb)
	case ^Native:   return fmt.aprintf("<%s>", x.class_name)
	case ^Instance: return fmt.aprintf("<%s>", x.script.path)
	case ^Callable: return fmt.aprintf("<Callable %s>", x.name)
	case ^Signal:   return fmt.aprintf("<Signal %s>", x.name)
	}
	return "?"
}

values_equal :: proc(a, b: Value) -> bool {
	if fa, ok := to_f64(a); ok {
		if _, isb := a.(bool); !isb {
			if fb, ok2 := to_f64(b); ok2 {
				if _, isb2 := b.(bool); !isb2 { return fa == fb }
			}
		}
	}
	switch x in a {
	case nil:       return b == nil
	case bool:      y, ok := b.(bool); return ok && x == y
	case i64, f64:  return false
	case string:    y, ok := b.(string); return ok && x == y
	case Vec2:      y, ok := b.(Vec2); return ok && x == y
	case Vec3:      y, ok := b.(Vec3); return ok && x == y
	case ^Array:
		y, ok := b.(^Array)
		if !ok { return false }
		if x == y { return true }
		if len(x.items) != len(y.items) { return false }
		for i in 0 ..< len(x.items) { if !values_equal(x.items[i], y.items[i]) { return false } }
		return true
	case ^Dict:     y, ok := b.(^Dict); return ok && x == y
	case ^Native:   y, ok := b.(^Native); return ok && x == y
	case ^Instance: y, ok := b.(^Instance); return ok && x == y
	case ^Callable: y, ok := b.(^Callable); return ok && x == y
	case ^Signal:   y, ok := b.(^Signal); return ok && x == y
	}
	return false
}

new_array :: proc() -> ^Array { a := new(Array); append(&gc.arrays, a); gc.since += 1; return a }
new_dict :: proc() -> ^Dict { d := new(Dict); d.items = make(map[string]Value); append(&gc.dicts, d); gc.since += 1; return d }
dict_set :: proc(d: ^Dict, k: string, v: Value) {
	if k in d.items {
		d.items[k] = v
	} else {
		ck := strings.clone(k)
		append(&d.order, ck)
		d.items[ck] = v
	}
}
