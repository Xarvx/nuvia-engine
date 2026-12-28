package kscript

import "core:fmt"
import "core:math"
import "core:strconv"
import "core:strings"
import "core:unicode/utf8"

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
	get:   proc(self: ^Native, name: string) -> (Value, bool),
	set:   proc(self: ^Native, name: string, v: Value) -> (found: bool, problem: string), // problem: "must be a bool", to go after the name
	call:  proc(it: ^Interp, self: ^Native, name: string, args: []Value) -> (Value, bool),
	use:   proc(self: ^Native, name: string) -> string, // how a method is called: "rotate(angle: float)"; "" = there is no such method
	names: proc(self: ^Native, out: ^[dynamic]string),  // of all it has, to tell what a wrong one may have wanted to be
	who:   proc(self: ^Native, name: string) -> string, // "Sprite2D and TileMap have it", when it does not but others do. nil = nobody knows
	// GC: mark every script Value this native keeps alive (children, signals...) with gc_mark_value
	trace: proc(self: ^Native),
	class: ^Host_Class, // host.odin
}
Native :: struct {
	class_name: string,
	data:       rawptr,
	vt:         ^Native_VTable,
	instance:   ^Instance, // script attached to this native object (if any)
	dead:       bool,      // the host has destroyed it: for a script it counts as null
	gc_epoch:   u32,
}

// A running instance of a Script attached to a native owner.
Instance :: struct {
	script:   ^Script,
	fields:   []Value, // one for each Script.fields
	owner:    ^Native,
	gc_epoch: u32,
}

Builtin_Proc :: proc(it: ^Interp, args: []Value) -> Value

// Callable: script method bound to an instance, a method of an engine object, or a builtin.
Callable :: struct {
	name:     string,
	fn:       ^Func_Decl,
	bound:    ^Instance,
	object:   ^Native,
	builtin:  Builtin_Proc,
	least, most: int, // arguments a builtin takes (most = -1: any number)
	gc_epoch: u32,
}

Signal :: struct {
	name:      string,
	listeners: [dynamic]^Callable,
	gc_epoch:  u32,
}

// What a variable, parameter or function was declared to hold.
Type :: enum u8 { Any, Bool, Int, Float, String, Vec2, Vec3, Array, Dict, Callable, Signal, Object }

type_from_name :: proc(name: string) -> Type {
	switch name {
	case "", "Variant", "void":  return .Any
	case "bool":                 return .Bool
	case "int":                  return .Int
	case "float":                return .Float
	case "String", "string":     return .String
	case "Vec2":                 return .Vec2
	case "Vec3":                 return .Vec3
	case "Array":                return .Array
	case "Dict", "Dictionary":   return .Dict
	case "Callable":             return .Callable
	case "Signal":               return .Signal
	}
	return .Object // a class: any node or engine object, or null
}

// The value as that type (an int becomes a float); false = it cannot be.
coerce :: proc(t: Type, v: Value) -> (Value, bool) {
	ok := true
	switch t {
	case .Any:
	case .Bool:   _, ok = v.(bool)
	case .Int:    _, ok = v.(i64)
	case .Float:
		if i, is_int := v.(i64); is_int { return f64(i), true }
		_, ok = v.(f64)
	case .String: _, ok = v.(string)
	case .Vec2:   _, ok = v.(Vec2)
	case .Vec3:   _, ok = v.(Vec3)
	case .Array:  _, ok = v.(^Array)
	case .Dict:   _, ok = v.(^Dict)
	case .Callable: if v != nil { _, ok = v.(^Callable) }
	case .Signal:   if v != nil { _, ok = v.(^Signal) }
	case .Object:
		#partial switch _ in v {
		case nil, ^Native, ^Instance:
		case: ok = false
		}
	}
	return v, ok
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
	case ^Instance:  return x.owner != nil ? x.owner.class_name : x.script.path
	case ^Callable:  return "Callable"
	case ^Signal:    return "Signal"
	}
	return "?"
}

// A node that no longer exists counts as null: `if target:` is enough to know whether it is still there.
is_null :: proc(v: Value) -> bool {
	#partial switch x in v {
	case nil:       return true
	case ^Native:   return x.dead
	case ^Instance: return x.owner != nil && x.owner.dead
	}
	return false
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
	case ^Native, ^Instance: return !is_null(v)
	case ^Callable, ^Signal: return true
	}
	return false
}

to_f64 :: proc(v: Value) -> (f64, bool) {
	#partial switch x in v {
	case i64: return f64(x), true
	case f64: return x, true
	}
	return 0, false
}

// ---------------- as text ----------------

MAX_TEXT :: 1 << 20 // what a list prints: enough for anything somebody will read

@(private = "file")
Outer :: struct { list: rawptr, up: ^Outer } // the lists being written, innermost first

write_value :: proc(sb: ^strings.Builder, v: Value) { write_inside(sb, v, nil, 0) }

@(private = "file")
write_inside :: proc(sb: ^strings.Builder, v: Value, outer: ^Outer, depth: int) {
	// a list inside itself, or far too much of everything
	stop :: proc(sb: ^strings.Builder, p: rawptr, outer: ^Outer, depth: int) -> bool {
		if depth > 32 || strings.builder_len(sb^) > MAX_TEXT { return true }
		for o := outer; o != nil; o = o.up { if o.list == p { return true } }
		return false
	}
	switch x in v {
	case nil:     strings.write_string(sb, "null")
	case bool:    strings.write_string(sb, x ? "true" : "false")
	case i64:     strings.write_i64(sb, x)
	case f64:     write_shown(sb, x)
	case string:  strings.write_string(sb, x)
	case Vec2:    c := x; write_shown_list(sb, c[:])
	case Vec3:    c := x; write_shown_list(sb, c[:])
	case ^Array:
		if stop(sb, x, outer, depth) { strings.write_string(sb, "[...]"); return }
		here := Outer{x, outer}
		strings.write_byte(sb, '[')
		for item, i in x.items {
			if i > 0 { strings.write_string(sb, ", ") }
			if s, is_s := item.(string); is_s { strings.write_byte(sb, '"'); strings.write_string(sb, s); strings.write_byte(sb, '"') } else { write_inside(sb, item, &here, depth + 1) }
			if strings.builder_len(sb^) > MAX_TEXT { strings.write_string(sb, "..."); break }
		}
		strings.write_byte(sb, ']')
	case ^Dict:
		if stop(sb, x, outer, depth) { strings.write_string(sb, "{...}"); return }
		here := Outer{x, outer}
		strings.write_byte(sb, '{')
		for k, i in x.order {
			if i > 0 { strings.write_string(sb, ", ") }
			strings.write_byte(sb, '"'); strings.write_string(sb, k); strings.write_string(sb, "\": ")
			item := x.items[k]
			if s, is_s := item.(string); is_s { strings.write_byte(sb, '"'); strings.write_string(sb, s); strings.write_byte(sb, '"') } else { write_inside(sb, item, &here, depth + 1) }
			if strings.builder_len(sb^) > MAX_TEXT { strings.write_string(sb, "..."); break }
		}
		strings.write_byte(sb, '}')
	case ^Native:
		name: string
		if x.vt != nil && x.vt.get != nil && !x.dead { if n, ok := x.vt.get(x, "name"); ok { name, _ = n.(string) } }
		fmt.sbprintf(sb, "<%s%s%s%s>", x.dead ? "freed " : "", x.class_name, name != "" ? " " : "", name)
	case ^Instance: if x.owner != nil { write_inside(sb, x.owner, outer, depth) } else { fmt.sbprintf(sb, "<%s>", x.script.path) }
	case ^Callable: fmt.sbprintf(sb, "<Callable %s>", x.name)
	case ^Signal:   fmt.sbprintf(sb, "<Signal %s>", x.name)
	}
}

// A number for people: 1000000 and not 1e+06, 0.1 and not 0.10000000149011612 (the engine keeps 32 bits of its numbers, and
// this is how they look with 64).
@(private = "file")
write_shown :: proc(sb: ^strings.Builder, x: f64) {
	size := abs(x)
	if x == 0 { strings.write_byte(sb, '0'); return } // and not -0
	if x - x != 0 || size < 1e-4 || size >= 1e15 { fmt.sbprintf(sb, "%v", x); return }
	buf: [64]u8
	s := strconv.write_float(buf[:], x, 'f', -1, x != math.trunc(x) && f64(f32(x)) == x ? 32 : 64)
	strings.write_string(sb, strings.trim_prefix(s, "+"))
}

@(private = "file")
write_shown_list :: proc(sb: ^strings.Builder, c: []f32) {
	for x, i in c { strings.write_string(sb, i == 0 ? "(" : ", "); write_shown(sb, f64(x)) }
	strings.write_byte(sb, ')')
}

// A string is given back as it is: it is not a copy.
to_string :: proc(v: Value, allocator := context.temp_allocator) -> string {
	if s, ok := v.(string); ok { return s }
	sb := strings.builder_make(allocator)
	write_value(&sb, v)
	return strings.to_string(sb)
}

// The value as a script would write it: this is how scenes and saved games keep things. It gives "", or what cannot be written.
write_literal :: proc(sb: ^strings.Builder, v: Value, depth := 0) -> (cannot: string) {
	if depth > 32 { return "a list that holds itself" }
	numbers :: proc(sb: ^strings.Builder, name: string, c: []f32) {
		strings.write_string(sb, name)
		for x, i in c { strings.write_string(sb, i == 0 ? "(" : ", "); write_number(sb, f64(x), 32) }
		strings.write_byte(sb, ')')
	}
	switch x in v {
	case nil:    strings.write_string(sb, "null")
	case bool:   strings.write_string(sb, x ? "true" : "false")
	case i64:    strings.write_i64(sb, x)
	case f64:
		at := strings.builder_len(sb^)
		write_number(sb, x, 64)
		if strings.index_any(string(sb.buf[at:]), ".e") < 0 { strings.write_string(sb, ".0") } // it was a float: it comes back as one
	case string: write_quoted(sb, x)
	case Vec2:   c := x; numbers(sb, "Vec2", c[:])
	case Vec3:   c := x; numbers(sb, "Vec3", c[:])
	case ^Array:
		strings.write_byte(sb, '[')
		for item, i in x.items {
			if i > 0 { strings.write_string(sb, ", ") }
			if bad := write_literal(sb, item, depth + 1); bad != "" { return bad }
		}
		strings.write_byte(sb, ']')
	case ^Dict:
		strings.write_byte(sb, '{')
		for k, i in x.order {
			if i > 0 { strings.write_string(sb, ", ") }
			write_quoted(sb, k)
			strings.write_string(sb, ": ")
			if bad := write_literal(sb, x.items[k], depth + 1); bad != "" { return bad }
		}
		strings.write_byte(sb, '}')
	case ^Native, ^Instance: return "a node"
	case ^Callable:          return "a function"
	case ^Signal:            return "a signal"
	}
	return ""
}

// With as few digits as give the same number back, for a number of 32 or 64 bits.
write_number :: proc(sb: ^strings.Builder, f: f64, bits: int) {
	if f == 0 || f - f != 0 { strings.write_byte(sb, '0'); return } // -0 too, and what is not a number or has no end
	buf: [64]u8
	s := strconv.write_float(buf[:], f, 'g', -1, bits)
	if len(s) > 0 && s[0] == '+' { s = s[1:] }
	strings.write_string(sb, s)
}

write_quoted :: proc(sb: ^strings.Builder, s: string) {
	strings.write_byte(sb, '"')
	for c in transmute([]u8)s {
		switch c {
		case '"':  strings.write_string(sb, `\"`)
		case '\\': strings.write_string(sb, `\\`)
		case '\n': strings.write_string(sb, `\n`)
		case '\r': strings.write_string(sb, `\r`)
		case '\t': strings.write_string(sb, `\t`)
		case 0:    strings.write_string(sb, `\0`)
		case:      strings.write_byte(sb, c)
		}
	}
	strings.write_byte(sb, '"')
}

// ---------------- equality ----------------

// Lists and dictionaries are equal when what they hold is; everything else that lives in memory, when it is the same thing.
values_equal :: proc(a, b: Value, depth := 0) -> bool {
	switch x in a {
	case nil: return is_null(b)
	case bool: y, ok := b.(bool); return ok && x == y
	case i64:
		#partial switch y in b {
		case i64: return x == y
		case f64: return f64(x) == y
		}
		return false
	case f64:
		#partial switch y in b {
		case i64: return x == f64(y)
		case f64: return x == y
		}
		return false
	case string:    y, ok := b.(string); return ok && x == y
	case Vec2:      y, ok := b.(Vec2); return ok && x == y
	case Vec3:      y, ok := b.(Vec3); return ok && x == y
	case ^Array:
		y, ok := b.(^Array)
		if !ok || x == y { return ok }
		if len(x.items) != len(y.items) || depth > 32 { return false }
		for i in 0 ..< len(x.items) { if !values_equal(x.items[i], y.items[i], depth + 1) { return false } }
		return true
	case ^Dict:
		y, ok := b.(^Dict)
		if !ok || x == y { return ok }
		if len(x.items) != len(y.items) || depth > 32 { return false }
		for k, v in x.items { w, has := y.items[k]; if !has || !values_equal(v, w, depth + 1) { return false } }
		return true
	case ^Native, ^Instance:
		p, q := native_of(a), native_of(b)
		if p != nil || q != nil { return p == q || (is_null(a) && is_null(b)) }
		y, ok := b.(^Instance)
		return ok && a.(^Instance) == y
	case ^Callable: y, ok := b.(^Callable); return ok && same_callable(x, y)
	case ^Signal:   y, ok := b.(^Signal); return ok && x == y
	}
	return false
}

// The engine object behind a value: itself, or the one that carries the script.
native_of :: proc(v: Value) -> ^Native {
	#partial switch x in v {
	case ^Native:   return x
	case ^Instance: return x.owner
	}
	return nil
}

// `self.on_hit` makes a new Callable every time it is written: two are the same when they would run the same.
same_callable :: proc(a, b: ^Callable) -> bool {
	if a == b { return true }
	if a.builtin != nil || b.builtin != nil { return a.builtin == b.builtin }
	return a.bound == b.bound && a.object == b.object && a.name == b.name
}

// ---------------- lists, dictionaries and texts ----------------

// With room for `count` elements.
new_array :: proc(count := 0) -> ^Array {
	a := new(Array)
	if count > 0 { reserve(&a.items, count) }
	a.gc_epoch = gc.epoch
	append(&gc.arrays, a)
	gc.since += ARRAY_UNITS + count
	return a
}
new_dict :: proc() -> ^Dict {
	d := new(Dict)
	d.items = make(map[string]Value)
	d.gc_epoch = gc.epoch
	append(&gc.dicts, d)
	gc.since += DICT_UNITS
	return d
}

// The key is copied.
dict_set :: proc(d: ^Dict, k: string, v: Value) {
	if old, had := &d.items[k]; had { old^ = v; return }
	ck := strings.clone(k)
	append(&d.order, ck)
	d.items[ck] = v
	gc.since += len(d.items) == 1 ? FIRST_ENTRY + ENTRY_UNITS : ENTRY_UNITS
}

dict_erase :: proc(d: ^Dict, k: string) -> bool {
	if k not_in d.items { return false }
	delete_key(&d.items, k)
	for own, i in d.order { if own == k { ordered_remove(&d.order, i); delete(own); break } }
	return true
}

dict_clear :: proc(d: ^Dict) {
	for k in d.order { delete(k) }
	clear(&d.items); clear(&d.order)
}

// Texts are counted in characters, not bytes: "niño" has 4.
text_length :: proc(s: string) -> int { return utf8.rune_count_in_string(s) }

// Where character number `at` starts (len(s) when there are not so many).
text_offset :: proc(s: string, at: int) -> int {
	i := 0
	for n := 0; n < at && i < len(s); n += 1 { _, w := utf8.decode_rune_in_string(s[i:]); i += w }
	return i
}

@(private) ascii: [128]u8 // every character of one byte, in order (filled by interp_init)

// The first character of `s` as a text of its own. The usual ones are always there: nothing is reserved for them.
first_char :: proc(s: string) -> (text: string, size: int) {
	if len(s) == 0 { return "", 0 }
	if s[0] < 128 { return string(ascii[s[0]:][:1]), 1 }
	_, w := utf8.decode_rune_in_string(s)
	return gc_string(strings.clone(s[:w])), w
}
