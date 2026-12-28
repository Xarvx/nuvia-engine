package kscript

import "core:fmt"
import "core:math"
import "core:math/rand"
import "core:reflect"
import "core:slice"
import "core:strconv"
import "core:strings"

// The functions every script has, and the methods of lists, dictionaries, texts and vectors.

// Argument `i` as a T, or an error that says which one is wrong.
@(private)
arg :: proc(it: ^Interp, name: string, a: []Value, i: int, $T: typeid, line := 0) -> (v: T, ok: bool) #optional_ok {
	v, ok = a[i].(T)
	when T == f64 { if n, is_int := a[i].(i64); is_int { return f64(n), true } }
	if ok { return }
	what := "a number"
	when T == i64 { what = "an int" }
	when T == string { what = "a String" }
	when T == Vec2 { what = "a Vec2" }
	when T == Vec3 { what = "a Vec3" }
	rt_error(it, line, "%s() needs %s%s, got %s", name, what, len(a) > 1 ? fmt.tprintf(" as argument %d", i + 1) : "", type_name_of(a[i]))
	return
}

@(private = "file") num :: proc(it: ^Interp, a: []Value, i: int) -> f64 { return arg(it, it.builtin, a, i, f64) }

@(private = "file")
all_ints :: proc(a: []Value) -> bool {
	for v in a { if _, ok := v.(i64); !ok { return false } }
	return true
}

register_builtins :: proc(it: ^Interp) {
	set_global(it, "PI", math.PI)
	set_global(it, "TAU", math.TAU)
	set_global(it, "INF", math.inf_f64(1))

	// ---- anything ----
	register_builtin(it, "print", proc(it: ^Interp, a: []Value) -> Value {
		sb := strings.builder_make(context.temp_allocator)
		for v, i in a {
			if i > 0 { strings.write_byte(&sb, ' ') }
			write_value(&sb, v)
		}
		it.on_print(strings.to_string(sb))
		return nil
	})
	register_builtin(it, "push_error", proc(it: ^Interp, a: []Value) -> Value {
		sb := strings.builder_make(context.temp_allocator)
		for v in a { write_value(&sb, v) }
		it.on_error(strings.to_string(sb))
		return nil
	})
	register_builtin(it, "assert", proc(it: ^Interp, a: []Value) -> Value {
		if !truthy(a[0]) { rt_error(it, 0, "%s", len(a) > 1 ? to_string(a[1]) : "assertion failed") }
		return nil
	}, 1, 2)
	register_builtin(it, "str", proc(it: ^Interp, a: []Value) -> Value {
		if len(a) == 1 { if s, ok := a[0].(string); ok { return s } }
		sb := strings.builder_make()
		for v in a { write_value(&sb, v) }
		return gc_string(strings.to_string(sb))
	})
	register_builtin(it, "int", proc(it: ^Interp, a: []Value) -> Value { // null = that text is not a number
		#partial switch x in a[0] {
		case i64:  return x
		case bool: return i64(x ? 1 : 0)
		case f64:
			if i, ok := whole(x); ok { return i }
			rt_error(it, 0, "int() of %v: it does not fit in an int", x)
			return nil
		case string:
			s := strings.trim_space(x)
			if v, ok := strconv.parse_i64(s); ok { return v }
			if f, ok := strconv.parse_f64(s); ok { if i, fits := whole(f); fits { return i } }
			return nil
		}
		rt_error(it, 0, "int() cannot make a number of %s", type_name_of(a[0]))
		return nil
	}, 1, 1)
	register_builtin(it, "float", proc(it: ^Interp, a: []Value) -> Value {
		if s, ok := a[0].(string); ok {
			f, is_number := strconv.parse_f64(strings.trim_space(s))
			return is_number ? f : nil
		}
		if b, ok := a[0].(bool); ok { return b ? 1.0 : 0.0 }
		f, ok := to_f64(a[0])
		if !ok { rt_error(it, 0, "float() cannot make a number of %s", type_name_of(a[0])) }
		return f
	}, 1, 1)
	register_builtin(it, "bool", proc(it: ^Interp, a: []Value) -> Value { return truthy(a[0]) }, 1, 1)
	register_builtin(it, "typeof", proc(it: ^Interp, a: []Value) -> Value { return type_name_of(a[0]) }, 1, 1)
	register_builtin(it, "len", proc(it: ^Interp, a: []Value) -> Value {
		#partial switch x in a[0] {
		case string: return i64(text_length(x))
		case ^Array: return i64(len(x.items))
		case ^Dict:  return i64(len(x.items))
		}
		rt_error(it, 0, "len() needs a list, a dictionary or a text, got %s", type_name_of(a[0]))
		return nil
	}, 1, 1)
	register_builtin(it, "range", proc(it: ^Interp, a: []Value) -> Value {
		from, to, step, ok := range_of(it, a)
		if !ok { return nil }
		count := u64(0)
		if step > 0 && to > from { count = (u64(to - from) - 1) / u64(step) + 1 }
		if step < 0 && to < from { count = (u64(from - to) - 1) / u64(-step) + 1 }
		if count > MAX_LIST { rt_error(it, 0, "range() of %d numbers is too much for a list", count); return nil }
		r := new_array(int(count))
		resize(&r.items, int(count))
		for &v, i in r.items { v = from + i64(i) * step }
		return r
	}, 1, 3)

	// ---- numbers ----
	simple :: proc(it: ^Interp, name: string, $f: proc "contextless" (x: f64) -> f64) {
		register_builtin(it, name, proc(it: ^Interp, a: []Value) -> Value { return f(num(it, a, 0)) }, 1, 1)
	}
	simple(it, "sin", math.sin_f64)
	simple(it, "cos", math.cos_f64)
	simple(it, "tan", math.tan_f64)
	simple(it, "asin", proc "contextless" (x: f64) -> f64 { return math.asin(clamp(x, -1, 1)) }) // 1.0000001 comes out of any sum
	simple(it, "acos", proc "contextless" (x: f64) -> f64 { return math.acos(clamp(x, -1, 1)) })
	simple(it, "atan", proc "contextless" (x: f64) -> f64 { return math.atan(x) })
	simple(it, "exp", math.exp_f64)
	simple(it, "floor", math.floor_f64)
	simple(it, "ceil", math.ceil_f64)
	simple(it, "round", math.round_f64)
	simple(it, "deg_to_rad", proc "contextless" (x: f64) -> f64 { return x * math.PI / 180 })
	simple(it, "rad_to_deg", proc "contextless" (x: f64) -> f64 { return x * 180 / math.PI })
	register_builtin(it, "atan2", proc(it: ^Interp, a: []Value) -> Value { return math.atan2(num(it, a, 0), num(it, a, 1)) }, 2, 2)
	register_builtin(it, "sqrt", proc(it: ^Interp, a: []Value) -> Value {
		x := num(it, a, 0)
		if x < 0 { rt_error(it, 0, "sqrt() of a negative number: %v", x) }
		return math.sqrt(max(x, 0))
	}, 1, 1)
	register_builtin(it, "log", proc(it: ^Interp, a: []Value) -> Value {
		x := num(it, a, 0)
		if x <= 0 { rt_error(it, 0, "log() needs a number greater than 0, got %v", x); return nil }
		return math.ln(x)
	}, 1, 1)
	register_builtin(it, "pow", proc(it: ^Interp, a: []Value) -> Value { return binary_op(it, .StarStar, num(it, a, 0), num(it, a, 1), 0) }, 2, 2)
	register_builtin(it, "abs", proc(it: ^Interp, a: []Value) -> Value {
		#partial switch x in a[0] {
		case i64:  return abs(x)
		case Vec2: return Vec2{abs(x.x), abs(x.y)}
		case Vec3: return Vec3{abs(x.x), abs(x.y), abs(x.z)}
		}
		return abs(num(it, a, 0))
	}, 1, 1)
	register_builtin(it, "sign", proc(it: ^Interp, a: []Value) -> Value { // of the type it was given, like abs()
		x := num(it, a, 0)
		s := x > 0 ? 1 : (x < 0 ? -1 : 0)
		return all_ints(a) ? Value(i64(s)) : Value(f64(s))
	}, 1, 1)
	register_builtin(it, "min", proc(it: ^Interp, a: []Value) -> Value { return best_of(it, a, .Lt) }, 1)
	register_builtin(it, "max", proc(it: ^Interp, a: []Value) -> Value { return best_of(it, a, .Gt) }, 1)
	register_builtin(it, "clamp", proc(it: ^Interp, a: []Value) -> Value {
		v := best_of(it, {a[0], a[1]}, .Gt)
		return best_of(it, {v, a[2]}, .Lt)
	}, 3, 3)
	register_builtin(it, "lerp", proc(it: ^Interp, a: []Value) -> Value {
		t := num(it, a, 2)
		#partial switch x in a[0] {
		case Vec2: return x + (arg(it, "lerp", a, 1, Vec2) - x) * f32(t)
		case Vec3: return x + (arg(it, "lerp", a, 1, Vec3) - x) * f32(t)
		case ^Array: // colours
			y, ok := a[1].(^Array)
			if !ok || len(x.items) != len(y.items) { rt_error(it, 0, "lerp() needs two lists with as many numbers each"); return nil }
			r := new_array()
			for v, i in x.items {
				pair := []Value{v, y.items[i]}
				from := num(it, pair, 0)
				append(&r.items, from + (num(it, pair, 1) - from) * t)
			}
			return r
		}
		x := num(it, a, 0)
		return x + (num(it, a, 1) - x) * t
	}, 3, 3)
	register_builtin(it, "toward", proc(it: ^Interp, a: []Value) -> Value { // toward(x, goal, step): gets closer, never goes past it
		step := num(it, a, 2)
		near :: proc(it: ^Interp, x, goal: [$N]f32, step: f64) -> Value {
			d := goal - x
			l := vector_length(d)
			return l <= f32(step) || l == 0 ? goal : x + d * (f32(step) / l)
		}
		#partial switch x in a[0] {
		case Vec2: return near(it, x, arg(it, "toward", a, 1, Vec2), step)
		case Vec3: return near(it, x, arg(it, "toward", a, 1, Vec3), step)
		}
		x, goal := num(it, a, 0), num(it, a, 1)
		r := abs(goal - x) <= step ? goal : x + (goal > x ? step : -step)
		return all_ints(a) ? Value(i64(r)) : Value(r)
	}, 3, 3)
	register_builtin(it, "snap", proc(it: ^Interp, a: []Value) -> Value { // snap(x, step): the nearest multiple of step
		near :: proc(x, step: f64) -> f64 { return step == 0 ? x : math.round(x / step) * step }
		#partial switch x in a[0] {
		case Vec2:
			s, each := a[1].(Vec2)
			if !each { s = f32(num(it, a, 1)) }
			return Vec2{f32(near(f64(x.x), f64(s.x))), f32(near(f64(x.y), f64(s.y)))}
		case Vec3:
			s, each := a[1].(Vec3)
			if !each { s = f32(num(it, a, 1)) }
			return Vec3{f32(near(f64(x.x), f64(s.x))), f32(near(f64(x.y), f64(s.y))), f32(near(f64(x.z), f64(s.z)))}
		}
		r := near(num(it, a, 0), num(it, a, 1))
		return all_ints(a) ? Value(i64(r)) : Value(r)
	}, 2, 2)
	register_builtin(it, "wrap", proc(it: ^Interp, a: []Value) -> Value { // wrap(x, from, to): past one end, it comes in by the other
		x, lo, hi := num(it, a, 0), num(it, a, 1), num(it, a, 2)
		if hi <= lo { rt_error(it, 0, "wrap() needs the last argument to be greater than the second"); return nil }
		if all_ints(a) { n := a[1].(i64); return n + (a[0].(i64) - n) %% (a[2].(i64) - n) }
		return lo + floor_mod(x - lo, hi - lo)
	}, 3, 3)
	register_builtin(it, "remap", proc(it: ^Interp, a: []Value) -> Value { // remap(x, 0, 10, 0, 1): from one range to another
		x, a0, a1, b0, b1 := num(it, a, 0), num(it, a, 1), num(it, a, 2), num(it, a, 3), num(it, a, 4)
		if a0 == a1 { rt_error(it, 0, "remap() cannot measure from %v to %v: there is nothing in between", a0, a1); return nil }
		return b0 + (x - a0) / (a1 - a0) * (b1 - b0)
	}, 5, 5)

	// ---- chance ----
	register_builtin(it, "seed", proc(it: ^Interp, a: []Value) -> Value { rand.reset(u64(arg(it, "seed", a, 0, i64))); return nil }, 1, 1)
	register_builtin(it, "randf", proc(it: ^Interp, a: []Value) -> Value { return rand.float64() }, 0, 0)
	register_builtin(it, "randi", proc(it: ^Interp, a: []Value) -> Value { return i64(rand.uint32()) }, 0, 0)
	register_builtin(it, "randf_range", proc(it: ^Interp, a: []Value) -> Value {
		lo, hi := num(it, a, 0), num(it, a, 1)
		return lo + rand.float64() * (hi - lo)
	}, 2, 2)
	register_builtin(it, "randi_range", proc(it: ^Interp, a: []Value) -> Value { // both ends included
		x, ok1 := whole(num(it, a, 0))
		y, ok2 := whole(num(it, a, 1))
		if !ok1 || !ok2 { rt_error(it, 0, "randi_range() needs two numbers that fit in an int"); return nil }
		lo, hi := min(x, y), max(x, y)
		return lo + i64(rand.uint64() % (u64(hi - lo) + 1))
	}, 2, 2)

	// ---- vectors ----
	register_builtin(it, "Vec2", proc(it: ^Interp, a: []Value) -> Value {
		if len(a) == 0 { return Vec2{} }
		if len(a) != 2 { rt_error(it, 0, "Vec2() takes 2 numbers (or none, for 0, 0), got %d", len(a)); return nil }
		return Vec2{f32(num(it, a, 0)), f32(num(it, a, 1))}
	})
	register_builtin(it, "Vec3", proc(it: ^Interp, a: []Value) -> Value {
		if len(a) == 0 { return Vec3{} }
		if len(a) != 3 { rt_error(it, 0, "Vec3() takes 3 numbers (or none, for 0, 0, 0), got %d", len(a)); return nil }
		return Vec3{f32(num(it, a, 0)), f32(num(it, a, 1)), f32(num(it, a, 2))}
	})
}

// The least or the greatest: min(a, b, c...) or min(list).
@(private = "file")
best_of :: proc(it: ^Interp, a: []Value, op: Token_Kind) -> Value {
	list := a
	if len(a) == 1 {
		items, ok := a[0].(^Array)
		if !ok || len(items.items) == 0 { rt_error(it, 0, "%s() needs several values, or a list with something in it", it.builtin); return nil }
		list = items.items[:]
	}
	best := list[0]
	if len(list) == 1 { return best }
	for v in list[1:] {
		better, _ := binary_op(it, op, v, best, 0).(bool)
		if it.failed { return nil }
		if better { best = v }
	}
	return best
}

@(private)
range_of :: proc(it: ^Interp, a: []Value) -> (from, to, step: i64, ok: bool) {
	n: [3]i64
	for v, i in a {
		n[i], ok = v.(i64)
		if ok { continue }
		f := arg(it, "range", a, i, f64)
		n[i], ok = whole(f)
		if !ok { rt_error(it, 0, "range() cannot count up to %v", f) }
		if it.failed { return 0, 0, 0, false }
	}
	switch len(a) {
	case 1: to, step = n[0], 1
	case 2: from, to, step = n[0], n[1], 1
	case 3: from, to, step = n[0], n[1], n[2]
	}
	if step == 0 { rt_error(it, 0, "the step of range() cannot be 0") }
	return from, to, step, step != 0
}

// ---------------- methods ----------------

// Written as scripts call them. What a call asks for is looked up here once, when the script is loaded.
Method :: enum u8 {
	none,
	// lists
	size, is_empty, clear, append, push_back, pop_back, pop_front, insert, remove_at, erase, has, find, count, front, back, slice,
	duplicate, reverse, shuffle, pick_random, sort, sort_by, sum, join,
	// dictionaries
	get, keys, values,
	// texts
	length, to_upper, to_lower, strip, strip_edges, begins_with, ends_with, contains, replace, to_int, to_float, split, substr,
	// vectors
	length_squared, normalized, limit, dot, cross, distance_to, angle, rotated, lerp, abs,
}

@(private = "file", rodata)
METHOD_ARGS := [Method][2]i8 { // how many each one takes: least and most (-1 = any number)
	.none = {0, -1},
	.size = {}, .is_empty = {}, .clear = {}, .append = {1, -1}, .push_back = {1, -1}, .pop_back = {}, .pop_front = {}, .insert = {2, 2},
	.remove_at = {1, 1}, .erase = {1, 1}, .has = {1, 1}, .find = {1, 2}, .count = {1, 1}, .front = {}, .back = {}, .slice = {1, 2},
	.duplicate = {}, .reverse = {}, .shuffle = {}, .pick_random = {}, .sort = {}, .sort_by = {1, 1}, .sum = {}, .join = {0, 1},
	.get = {1, 2}, .keys = {}, .values = {},
	.length = {}, .to_upper = {}, .to_lower = {}, .strip = {}, .strip_edges = {}, .begins_with = {1, 1}, .ends_with = {1, 1}, .contains = {1, 1},
	.replace = {2, 2}, .to_int = {}, .to_float = {}, .split = {0, 1}, .substr = {1, 2},
	.length_squared = {}, .normalized = {}, .limit = {1, 1}, .dot = {1, 1}, .cross = {1, 1}, .distance_to = {1, 1}, .angle = {}, .rotated = {1, 1},
	.lerp = {2, 2}, .abs = {},
}

method_named :: proc(name: string) -> Method {
	for n, i in reflect.enum_field_names(Method) { if n == name { return Method(i) } }
	return .none
}

// Those that each type of value has.
@(rodata)
METHODS_OF := #partial [Type]bit_set[Method; u64] {
	.Array = {.size, .is_empty, .clear, .append, .push_back, .pop_back, .pop_front, .insert, .remove_at, .erase, .has, .find, .count, .front, .back, .slice, .duplicate, .reverse, .shuffle, .pick_random, .sort, .sort_by, .sum, .join},
	.Dict = {.size, .is_empty, .clear, .has, .get, .erase, .keys, .values, .duplicate},
	.String = {.length, .size, .is_empty, .to_upper, .to_lower, .strip, .strip_edges, .begins_with, .ends_with, .contains, .find, .replace, .to_int, .to_float, .split, .substr},
	.Vec2 = {.length, .length_squared, .normalized, .limit, .dot, .cross, .distance_to, .lerp, .abs, .angle, .rotated},
	.Vec3 = {.length, .length_squared, .normalized, .limit, .dot, .cross, .distance_to, .lerp, .abs},
}

CHANGES_LIST :: bit_set[Method; u64]{.clear, .append, .push_back, .pop_back, .pop_front, .insert, .remove_at, .erase, .reverse, .shuffle, .sort, .sort_by}

method_names :: proc(t: Type, out: ^[dynamic]string) {
	names := reflect.enum_field_names(Method)
	for m in METHODS_OF[t] { append(out, names[m]) }
	if t == .Signal { append(out, "emit", "connect", "disconnect", "is_connected") }
}

// "2", "1 to 3", "1 or more"
@(private)
how_many :: proc(least, most: int) -> string {
	if most < 0 { return fmt.tprintf("%d or more arguments", least) }
	if least == most { return least == 1 ? "1 argument" : (least == 0 ? "no arguments" : fmt.tprintf("%d arguments", least)) }
	return fmt.tprintf("%d to %d arguments", least, most)
}

// A method of a list, dictionary, text or vector. false = it has none with that name.
value_method :: proc(it: ^Interp, v: Value, m: Method, args: []Value, line: int) -> (Value, bool) {
	least, most := int(METHOD_ARGS[m][0]), int(METHOD_ARGS[m][1])
	if len(args) < least || (most >= 0 && len(args) > most) {
		rt_error(it, line, "%v() takes %s, got %d", m, how_many(least, most), len(args))
		return nil, true
	}
	#partial switch x in v {
	case ^Array: return array_method(it, x, m, args, line)
	case ^Dict:  return dict_method(it, x, m, args, line)
	case string: return string_method(it, x, m, args, line)
	case Vec2:   return vector_method(it, x, m, args, line)
	case Vec3:   return vector_method(it, x, m, args, line)
	}
	return nil, false
}

// A place in something with `n` elements: -1 is the last one.
@(private = "file")
place_arg :: proc(it: ^Interp, name: string, args: []Value, n, line: int) -> (int, bool) {
	i, ok := arg(it, name, args, 0, i64, line)
	if !ok { return 0, false }
	if i < i64(-n) || i >= i64(n) { rt_error(it, line, "%s(%d): it only has %d element(s)", name, i, n); return 0, false }
	return int(i < 0 ? i + i64(n) : i), true
}

// The part of `n` elements that [from, to) covers; negative = counting from the end.
@(private = "file")
part :: proc(from, to: i64, n: int) -> (lo, hi: int) {
	in_range :: proc(i: i64, n: int) -> int { return int(clamp(i < 0 ? i + i64(n) : i, 0, i64(n))) }
	lo = in_range(from, n)
	return lo, max(lo, in_range(to, n))
}

@(private = "file")
array_method :: proc(it: ^Interp, a: ^Array, m: Method, args: []Value, line: int) -> (Value, bool) {
	#partial switch m {
	case .size:     return i64(len(a.items)), true
	case .is_empty: return len(a.items) == 0, true
	case .clear:    clear(&a.items); return nil, true
	case .append, .push_back:
		if len(a.items) >= MAX_LIST { rt_error(it, line, "this list is too long"); return nil, true }
		gc.since += cap(a.items) == 0 ? FIRST_ITEMS : len(args)
		append(&a.items, ..args)
		return nil, true
	case .pop_back:
		if len(a.items) == 0 { rt_error(it, line, "pop_back() of an empty list"); return nil, true }
		return pop(&a.items), true
	case .pop_front:
		if len(a.items) == 0 { rt_error(it, line, "pop_front() of an empty list"); return nil, true }
		v := a.items[0]
		ordered_remove(&a.items, 0)
		return v, true
	case .front: return len(a.items) > 0 ? a.items[0] : nil, true
	case .back:  return len(a.items) > 0 ? a.items[len(a.items) - 1] : nil, true
	case .insert:
		at, ok := arg(it, "insert", args, 0, i64, line)
		n := i64(len(a.items))
		if ok && (at < -n || at > n) { rt_error(it, line, "insert(%d): the list only has %d element(s)", at, n); ok = false }
		if ok {
			gc.since += cap(a.items) == 0 ? FIRST_ITEMS : 1
			inject_at(&a.items, int(at < 0 ? at + n : at), args[1])
		}
		return nil, true
	case .remove_at:
		i, ok := place_arg(it, "remove_at", args, len(a.items), line)
		if !ok { return nil, true }
		v := a.items[i]
		ordered_remove(&a.items, i)
		return v, true
	case .erase:
		for v, i in a.items { if values_equal(v, args[0]) { ordered_remove(&a.items, i); return true, true } }
		return false, true
	case .has:
		for v in a.items { if values_equal(v, args[0]) { return true, true } }
		return false, true
	case .find:
		from := len(args) > 1 ? arg(it, "find", args, 1, i64, line) : 0
		lo, _ := part(from, 0, len(a.items))
		for i in lo ..< len(a.items) { if values_equal(a.items[i], args[0]) { return i64(i), true } }
		return i64(-1), true
	case .count:
		n: i64
		for v in a.items { if values_equal(v, args[0]) { n += 1 } }
		return n, true
	case .slice:
		from := arg(it, "slice", args, 0, i64, line)
		to := len(args) > 1 ? arg(it, "slice", args, 1, i64, line) : i64(len(a.items))
		lo, hi := part(from, to, len(a.items))
		r := new_array(hi - lo)
		append(&r.items, ..a.items[lo:hi])
		return r, true
	case .duplicate:
		r := new_array(len(a.items))
		append(&r.items, ..a.items[:])
		return r, true
	case .reverse: slice.reverse(a.items[:]); return nil, true
	case .shuffle:
		for i := len(a.items) - 1; i > 0; i -= 1 { slice.swap(a.items[:], i, rand.int_max(i + 1)) }
		return nil, true
	case .pick_random: return len(a.items) > 0 ? a.items[rand.int_max(len(a.items))] : nil, true
	case .sort, .sort_by: sort_list(it, a, m == .sort ? nil : args[0], line); return nil, true
	case .sum:
		total: Value = i64(0)
		for v, i in a.items { total = i == 0 ? v : binary_op(it, .Plus, total, v, line); if it.failed { return nil, true } }
		return total, true
	case .join:
		between := len(args) > 0 ? arg(it, "join", args, 0, string, line) : ""
		sb := strings.builder_make()
		for v, i in a.items {
			if i > 0 { strings.write_string(&sb, between) }
			write_value(&sb, v)
			if strings.builder_len(sb) > MAX_STRING { rt_error(it, line, "this text would be too long"); break }
		}
		return gc_string(strings.to_string(sb)), true
	}
	return nil, false
}

// From least to greatest. by: nil = the elements themselves; a text = that property of each one; a function = what it gives.
@(private = "file")
sort_list :: proc(it: ^Interp, a: ^Array, by: Value, line: int) {
	Keyed :: struct { key, item: Value }
	list := make([]Keyed, len(a.items), context.temp_allocator)
	for v, i in a.items { list[i] = {v, v} }
	if by != nil {
		name, is_name := by.(string)
		fn, is_fn := by.(^Callable)
		if !is_name && !is_fn { rt_error(it, line, "sort_by() needs the name of a property, or a function without parentheses"); return }
		for &k in list { // the function could even change the list: the copy is what counts
			k.key = is_fn ? invoke(it, fn, {k.item}) : read_property(it, k.item, name, line)
			if it.failed { return }
		}
	}
	texts, numbers := 0, 0
	for k in list {
		#partial switch _ in k.key {
		case string:   texts += 1
		case i64, f64: numbers += 1
		}
	}
	if texts != len(list) && numbers != len(list) { rt_error(it, line, "only a list of numbers, or a list of texts, can be put in order"); return }
	slice.stable_sort_by(list, proc(a, b: Keyed) -> bool {
		if s, ok := a.key.(string); ok { return s < b.key.(string) }
		x, whole_x := a.key.(i64)
		y, whole_y := b.key.(i64)
		if whole_x && whole_y { return x < y }
		return (to_f64(a.key) or_else 0) < (to_f64(b.key) or_else 0)
	})
	resize(&a.items, len(list))
	for k, i in list { a.items[i] = k.item }
}

@(private = "file")
dict_method :: proc(it: ^Interp, d: ^Dict, m: Method, args: []Value, line: int) -> (Value, bool) {
	#partial switch m {
	case .size:     return i64(len(d.items)), true
	case .is_empty: return len(d.items) == 0, true
	case .clear:    dict_clear(d); return nil, true
	case .has:      k, ok := args[0].(string); return ok && k in d.items, true
	case .get:
		if v, found := d.items[arg(it, "get", args, 0, string, line)]; found { return v, true }
		return len(args) > 1 ? args[1] : nil, true
	case .erase: return dict_erase(d, arg(it, "erase", args, 0, string, line)), true
	case .keys:
		r := new_array()
		for k in d.order { append(&r.items, gc_string(strings.clone(k))) }
		return r, true
	case .values:
		r := new_array()
		for k in d.order { append(&r.items, d.items[k]) }
		return r, true
	case .duplicate:
		r := new_dict()
		for k in d.order { dict_set(r, k, d.items[k]) }
		return r, true
	}
	return nil, false
}

string_method :: proc(it: ^Interp, s: string, m: Method, args: []Value, line: int) -> (Value, bool) {
	#partial switch m {
	case .length, .size: return i64(text_length(s)), true
	case .is_empty:      return len(s) == 0, true
	case .to_upper:      return gc_string(strings.to_upper(s)), true
	case .to_lower:      return gc_string(strings.to_lower(s)), true
	case .strip, .strip_edges: return gc_string(strings.clone(strings.trim_space(s))), true
	case .begins_with: return strings.has_prefix(s, arg(it, "begins_with", args, 0, string, line)), true
	case .ends_with:   return strings.has_suffix(s, arg(it, "ends_with", args, 0, string, line)), true
	case .contains:    return strings.contains(s, arg(it, "contains", args, 0, string, line)), true
	case .find:
		what := arg(it, "find", args, 0, string, line)
		from := len(args) > 1 ? arg(it, "find", args, 1, i64, line) : 0
		lo, _ := part(from, 0, from < 0 ? text_length(s) : max(int))
		at := text_offset(s, lo)
		i := strings.index(s[at:], what)
		return i64(i < 0 ? -1 : lo + text_length(s[at:][:i])), true
	case .replace:
		old := arg(it, "replace", args, 0, string, line)
		new := arg(it, "replace", args, 1, string, line)
		if len(new) > len(old) && strings.count(s, old) * (len(new) - len(old)) > MAX_STRING - len(s) { rt_error(it, line, "this text would be too long"); return nil, true }
		r, ours := strings.replace_all(s, old, new)
		return gc_string(ours ? r : strings.clone(s)), true // nothing to replace: it is still somebody else's text
	case .to_int:
		v, _ := strconv.parse_i64(strings.trim_space(s))
		return v, true
	case .to_float:
		v, _ := strconv.parse_f64(strings.trim_space(s))
		return v, true
	case .split:
		pieces: []string
		if len(args) == 0 { pieces = strings.fields(s, context.temp_allocator) } else { pieces = strings.split(s, arg(it, "split", args, 0, string, line), context.temp_allocator) }
		r := new_array()
		for p in pieces { append(&r.items, gc_string(strings.clone(p))) } // they are parts of `s`: copied
		return r, true
	case .substr: // substr(from, how many)
		from := arg(it, "substr", args, 0, i64, line)
		n := text_length(s)
		lo, hi := part(from, i64(n), n)
		if len(args) > 1 { hi = lo + int(clamp(arg(it, "substr", args, 1, i64, line), 0, i64(hi - lo))) }
		a := text_offset(s, lo)
		return gc_string(strings.clone(s[a:][:text_offset(s[a:], hi - lo)])), true
	}
	return nil, false
}

@(private)
vector_length :: proc(v: [$N]f32) -> f32 {
	sum: f32
	for c in v { sum += c * c }
	return math.sqrt(sum)
}

@(private = "file")
vector_method :: proc(it: ^Interp, v: [$N]f32, m: Method, args: []Value, line: int) -> (Value, bool) {
	V :: [N]f32
	dot :: proc(a, b: V) -> (sum: f32) { for i in 0 ..< N { sum += a[i] * b[i] }; return }
	#partial switch m {
	case .length:         return f64(vector_length(v)), true
	case .length_squared: return f64(dot(v, v)), true
	case .normalized:
		l := vector_length(v)
		return l == 0 ? V{} : v / l, true
	case .limit: // no longer than that
		most, l := f32(arg(it, "limit", args, 0, f64, line)), vector_length(v)
		return l > most && l > 0 ? v * (max(most, 0) / l) : v, true
	case .dot:         return f64(dot(v, arg(it, "dot", args, 0, V, line))), true
	case .distance_to: return f64(vector_length(arg(it, "distance_to", args, 0, V, line) - v)), true
	case .lerp:        return v + (arg(it, "lerp", args, 0, V, line) - v) * f32(arg(it, "lerp", args, 1, f64, line)), true
	case .abs:
		r := v
		for &c in r { c = abs(c) }
		return r, true
	}
	when N == 2 {
		#partial switch m {
		case .cross: o := arg(it, "cross", args, 0, V, line); return f64(v.x * o.y - v.y * o.x), true
		case .angle: return f64(math.atan2(v.y, v.x)) * 180 / math.PI, true // degrees, like every angle of a node
		case .rotated:
			a := arg(it, "rotated", args, 0, f64, line) * math.PI / 180
			c, s := f32(math.cos(a)), f32(math.sin(a))
			return V{v.x * c - v.y * s, v.x * s + v.y * c}, true
		}
	} else {
		if m == .cross {
			o := arg(it, "cross", args, 0, V, line)
			return V{v.y * o.z - v.z * o.y, v.z * o.x - v.x * o.z, v.x * o.y - v.y * o.x}, true
		}
	}
	return nil, false
}
