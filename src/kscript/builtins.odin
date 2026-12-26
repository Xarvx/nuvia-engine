package kscript

import "core:math"
import "core:math/rand"
import "core:strings"
import "core:strconv"

register_builtins :: proc(it: ^Interp) {
	set_global(it, "PI", math.PI)
	set_global(it, "TAU", math.TAU)
	set_global(it, "INF", math.inf_f64(1))

	register_builtin(it, "print", proc(it: ^Interp, a: []Value) -> Value {
		sb := strings.builder_make(context.temp_allocator)
		for v, i in a {
			if i > 0 { strings.write_byte(&sb, ' ') }
			strings.write_string(&sb, to_string(v))
		}
		it.on_print(strings.to_string(sb))
		return nil
	})
	register_builtin(it, "str", proc(it: ^Interp, a: []Value) -> Value {
		sb := strings.builder_make()
		for v in a { strings.write_string(&sb, to_string(v)) }
		return gc_string(strings.to_string(sb))
	})
	register_builtin(it, "int", proc(it: ^Interp, a: []Value) -> Value {
		if len(a) != 1 { return nil }
		#partial switch x in a[0] {
		case i64: return x
		case f64: return i64(x)
		case bool: return i64(x ? 1 : 0)
		case string:
			v, ok := strconv.parse_i64(x)
			if ok { return v }
			f, ok2 := strconv.parse_f64(x)
			if ok2 { return i64(f) }
		}
		return nil
	})
	register_builtin(it, "float", proc(it: ^Interp, a: []Value) -> Value {
		if len(a) != 1 { return nil }
		if s, ok := a[0].(string); ok {
			f, ok2 := strconv.parse_f64(s)
			if ok2 { return f }
			return nil
		}
		if f, ok := to_f64(a[0]); ok { return f }
		return nil
	})
	register_builtin(it, "bool", proc(it: ^Interp, a: []Value) -> Value { return len(a) == 1 ? truthy(a[0]) : false })
	register_builtin(it, "typeof", proc(it: ^Interp, a: []Value) -> Value {
		return len(a) == 1 ? type_name_of(a[0]) : nil
	})
	register_builtin(it, "len", proc(it: ^Interp, a: []Value) -> Value {
		if len(a) != 1 { return nil }
		#partial switch x in a[0] {
		case string: return i64(len(x))
		case ^Array: return i64(len(x.items))
		case ^Dict:  return i64(len(x.items))
		}
		return nil
	})
	register_builtin(it, "range", proc(it: ^Interp, a: []Value) -> Value {
		start, stop, step: i64 = 0, 0, 1
		get :: proc(v: Value) -> i64 { if i, ok := v.(i64); ok { return i }; if f, ok := v.(f64); ok { return i64(f) }; return 0 }
		switch len(a) {
		case 1: stop = get(a[0])
		case 2: start = get(a[0]); stop = get(a[1])
		case 3: start = get(a[0]); stop = get(a[1]); step = get(a[2])
		case: return nil
		}
		if step == 0 { rt_error(it, 0, "range() step cannot be 0"); return nil }
		if (stop - start) / step > 10_000_000 { rt_error(it, 0, "range() too large"); return nil }
		arr := new_array()
		for i := start; (step > 0 && i < stop) || (step < 0 && i > stop); i += step { append(&arr.items, i) }
		return arr
	})

	// ---- math ----
	math1 :: proc(it: ^Interp, name: string, f: proc(x: f64) -> f64) {
		// closures are not available; each wrapper below is registered explicitly
	}
	register_builtin(it, "sqrt",  proc(it: ^Interp, a: []Value) -> Value { x, _ := arg_f(a, 0); return math.sqrt(x) })
	register_builtin(it, "sin",   proc(it: ^Interp, a: []Value) -> Value { x, _ := arg_f(a, 0); return math.sin(x) })
	register_builtin(it, "cos",   proc(it: ^Interp, a: []Value) -> Value { x, _ := arg_f(a, 0); return math.cos(x) })
	register_builtin(it, "tan",   proc(it: ^Interp, a: []Value) -> Value { x, _ := arg_f(a, 0); return math.tan(x) })
	register_builtin(it, "atan2", proc(it: ^Interp, a: []Value) -> Value { y, _ := arg_f(a, 0); x, _ := arg_f(a, 1); return math.atan2(y, x) })
	register_builtin(it, "floor", proc(it: ^Interp, a: []Value) -> Value { x, _ := arg_f(a, 0); return math.floor(x) })
	register_builtin(it, "ceil",  proc(it: ^Interp, a: []Value) -> Value { x, _ := arg_f(a, 0); return math.ceil(x) })
	register_builtin(it, "round", proc(it: ^Interp, a: []Value) -> Value { x, _ := arg_f(a, 0); return math.round(x) })
	register_builtin(it, "pow",   proc(it: ^Interp, a: []Value) -> Value { x, _ := arg_f(a, 0); y, _ := arg_f(a, 1); return math.pow(x, y) })
	register_builtin(it, "deg_to_rad", proc(it: ^Interp, a: []Value) -> Value { x, _ := arg_f(a, 0); return x * math.PI / 180 })
	register_builtin(it, "rad_to_deg", proc(it: ^Interp, a: []Value) -> Value { x, _ := arg_f(a, 0); return x * 180 / math.PI })
	register_builtin(it, "abs", proc(it: ^Interp, a: []Value) -> Value {
		if len(a) == 1 {
			#partial switch x in a[0] {
			case i64: return abs(x)
			case f64: return abs(x)
			}
		}
		return nil
	})
	register_builtin(it, "sign", proc(it: ^Interp, a: []Value) -> Value {
		x, _ := arg_f(a, 0)
		return f64(x > 0 ? 1 : (x < 0 ? -1 : 0))
	})
	register_builtin(it, "min", proc(it: ^Interp, a: []Value) -> Value {
		if len(a) != 2 { return nil }
		return binary_op(it, .Lt, a[1], a[0], 0).(bool) or_else false ? a[1] : a[0]
	})
	register_builtin(it, "max", proc(it: ^Interp, a: []Value) -> Value {
		if len(a) != 2 { return nil }
		return binary_op(it, .Gt, a[1], a[0], 0).(bool) or_else false ? a[1] : a[0]
	})
	register_builtin(it, "clamp", proc(it: ^Interp, a: []Value) -> Value {
		if len(a) != 3 { return nil }
		v := a[0]
		if lt, _ := binary_op(it, .Lt, v, a[1], 0).(bool); lt { v = a[1] }
		if gt, _ := binary_op(it, .Gt, v, a[2], 0).(bool); gt { v = a[2] }
		return v
	})
	register_builtin(it, "lerp", proc(it: ^Interp, a: []Value) -> Value {
		if len(a) != 3 { return nil }
		t, _ := to_f64(a[2])
		if va, ok := a[0].(Vec2); ok { if vb, ok2 := a[1].(Vec2); ok2 { return va + (vb - va) * f32(t) } }
		if va, ok := a[0].(Vec3); ok { if vb, ok2 := a[1].(Vec3); ok2 { return va + (vb - va) * f32(t) } }
		x, _ := to_f64(a[0]); y, _ := to_f64(a[1])
		return x + (y - x) * t
	})
	register_builtin(it, "randf", proc(it: ^Interp, a: []Value) -> Value { return rand.float64() })
	register_builtin(it, "randi", proc(it: ^Interp, a: []Value) -> Value { return i64(rand.uint32()) })
	register_builtin(it, "randf_range", proc(it: ^Interp, a: []Value) -> Value {
		lo, _ := arg_f(a, 0); hi, _ := arg_f(a, 1)
		return lo + rand.float64() * (hi - lo)
	})
	register_builtin(it, "randi_range", proc(it: ^Interp, a: []Value) -> Value {
		lo, _ := arg_f(a, 0); hi, _ := arg_f(a, 1)
		if hi < lo { return i64(lo) }
		return i64(lo) + i64(rand.int63_max(i64(hi - lo) + 1))
	})
	register_builtin(it, "Vec2", proc(it: ^Interp, a: []Value) -> Value {
		if len(a) == 0 { return Vec2{} }
		x, _ := arg_f(a, 0); y, _ := arg_f(a, 1)
		return Vec2{f32(x), f32(y)}
	})
	register_builtin(it, "Vec3", proc(it: ^Interp, a: []Value) -> Value {
		if len(a) == 0 { return Vec3{} }
		x, _ := arg_f(a, 0); y, _ := arg_f(a, 1); z, _ := arg_f(a, 2)
		return Vec3{f32(x), f32(y), f32(z)}
	})
	register_builtin(it, "push_error", proc(it: ^Interp, a: []Value) -> Value {
		sb := strings.builder_make(context.temp_allocator)
		for v in a { strings.write_string(&sb, to_string(v)) }
		it.on_error(strings.to_string(sb))
		return nil
	})
	register_builtin(it, "assert", proc(it: ^Interp, a: []Value) -> Value {
		if len(a) >= 1 && !truthy(a[0]) {
			msg := len(a) > 1 ? to_string(a[1]) : "assertion failed"
			rt_error(it, 0, "%s", msg)
		}
		return nil
	})
}

arg_f :: proc(a: []Value, i: int) -> (f64, bool) {
	if i >= len(a) { return 0, false }
	return to_f64(a[i])
}

// ---------------- methods on built-in types ----------------

array_method :: proc(it: ^Interp, a: ^Array, name: string, args: []Value, line: int) -> (Value, bool) {
	switch name {
	case "size": return i64(len(a.items)), true
	case "append", "push_back":
		for v in args { append(&a.items, v) }
		return nil, true
	case "pop_back":
		if len(a.items) == 0 { rt_error(it, line, "pop_back on empty Array"); return nil, true }
		return pop(&a.items), true
	case "pop_front":
		if len(a.items) == 0 { rt_error(it, line, "pop_front on empty Array"); return nil, true }
		v := a.items[0]
		ordered_remove(&a.items, 0)
		return v, true
	case "clear": clear(&a.items); return nil, true
	case "is_empty": return len(a.items) == 0, true
	case "has":
		if len(args) == 1 { for v in a.items { if values_equal(v, args[0]) { return true, true } } }
		return false, true
	case "find":
		if len(args) == 1 { for v, i in a.items { if values_equal(v, args[0]) { return i64(i), true } } }
		return i64(-1), true
	case "insert":
		if len(args) == 2 {
			if i, ok := args[0].(i64); ok && i >= 0 && int(i) <= len(a.items) { inject_at(&a.items, int(i), args[1]) }
		}
		return nil, true
	case "remove_at":
		if len(args) == 1 {
			if i, ok := args[0].(i64); ok && i >= 0 && int(i) < len(a.items) { ordered_remove(&a.items, int(i)) }
		}
		return nil, true
	case "erase":
		if len(args) == 1 { for v, i in a.items { if values_equal(v, args[0]) { ordered_remove(&a.items, i); break } } }
		return nil, true
	case "front": return len(a.items) > 0 ? a.items[0] : nil, true
	case "back":  return len(a.items) > 0 ? a.items[len(a.items) - 1] : nil, true
	case "duplicate":
		r := new_array()
		append(&r.items, ..a.items[:])
		return r, true
	case "reverse":
		for i in 0 ..< len(a.items) / 2 { a.items[i], a.items[len(a.items) - 1 - i] = a.items[len(a.items) - 1 - i], a.items[i] }
		return nil, true
	case "shuffle":
		for i := len(a.items) - 1; i > 0; i -= 1 { j := int(rand.int63_max(i64(i + 1))); a.items[i], a.items[j] = a.items[j], a.items[i] }
		return nil, true
	case "pick_random":
		if len(a.items) == 0 { return nil, true }
		return a.items[int(rand.int63_max(i64(len(a.items))))], true
	case "join":
		sep := ""
		if len(args) == 1 { sep, _ = args[0].(string) }
		sb := strings.builder_make()
		for v, i in a.items {
			if i > 0 { strings.write_string(&sb, sep) }
			strings.write_string(&sb, to_string(v))
		}
		return gc_string(strings.to_string(sb)), true
	}
	return nil, false
}

dict_method :: proc(it: ^Interp, d: ^Dict, name: string, args: []Value, line: int) -> (Value, bool) {
	switch name {
	case "size": return i64(len(d.items)), true
	case "has":
		if len(args) == 1 { if k, ok := args[0].(string); ok { return k in d.items, true } }
		return false, true
	case "get":
		if len(args) >= 1 {
			if k, ok := args[0].(string); ok {
				if v, found := d.items[k]; found { return v, true }
				return len(args) > 1 ? args[1] : nil, true
			}
		}
		return nil, true
	case "keys":
		r := new_array()
		for k in d.order { append(&r.items, gc_string(strings.clone(k))) }
		return r, true
	case "values":
		r := new_array()
		for k in d.order { append(&r.items, d.items[k]) }
		return r, true
	case "erase":
		if len(args) == 1 {
			if k, ok := args[0].(string); ok {
				delete_key(&d.items, k)
				for ok2, i in d.order { if ok2 == k { ordered_remove(&d.order, i); delete(ok2); break } }
			}
		}
		return nil, true
	case "clear":
		for k in d.order { delete(k) }
		clear(&d.items); clear(&d.order)
		return nil, true
	case "is_empty": return len(d.items) == 0, true
	}
	return nil, false
}

string_method :: proc(it: ^Interp, s: string, name: string, args: []Value, line: int) -> (Value, bool) {
	arg_s :: proc(a: []Value, i: int) -> string { if i < len(a) { if v, ok := a[i].(string); ok { return v } }; return "" }
	switch name {
	case "length", "size": return i64(len(s)), true
	case "to_upper": return gc_string(strings.to_upper(s)), true
	case "to_lower": return gc_string(strings.to_lower(s)), true
	case "strip", "strip_edges": return gc_string(strings.clone(strings.trim_space(s))), true
	case "begins_with": return strings.has_prefix(s, arg_s(args, 0)), true
	case "ends_with":   return strings.has_suffix(s, arg_s(args, 0)), true
	case "contains":    return strings.contains(s, arg_s(args, 0)), true
	case "find":        return i64(strings.index(s, arg_s(args, 0))), true
	case "replace":
		r, ours := strings.replace_all(s, arg_s(args, 0), arg_s(args, 1))
		return gc_string(ours ? r : strings.clone(s)), true // nothing to replace: it is still somebody else's text
	case "is_empty": return len(s) == 0, true
	case "to_int":
		v, _ := strconv.parse_i64(s)
		return v, true
	case "to_float":
		v, _ := strconv.parse_f64(s)
		return v, true
	case "split":
		parts := strings.split(s, arg_s(args, 0), context.temp_allocator)
		r := new_array()
		for p in parts { append(&r.items, gc_string(strings.clone(p))) } // parts alias `s`: copy them
		return r, true
	case "substr":
		from, _ := arg_f(args, 0)
		n := f64(len(s))
		if len(args) > 1 { n, _ = arg_f(args, 1) }
		lo := clamp(int(from), 0, len(s))
		hi := clamp(lo + int(n), lo, len(s))
		return gc_string(strings.clone(s[lo:hi])), true
	}
	return nil, false
}

vec2_method :: proc(it: ^Interp, v: Vec2, name: string, args: []Value, line: int) -> (Value, bool) {
	arg_v :: proc(a: []Value, i: int) -> Vec2 { if i < len(a) { if x, ok := a[i].(Vec2); ok { return x } }; return {} }
	switch name {
	case "length":         return f64(math.sqrt(v.x * v.x + v.y * v.y)), true
	case "length_squared": return f64(v.x * v.x + v.y * v.y), true
	case "normalized":
		l := math.sqrt(v.x * v.x + v.y * v.y)
		if l == 0 { return Vec2{}, true }
		return v / l, true
	case "dot": o := arg_v(args, 0); return f64(v.x * o.x + v.y * o.y), true
	case "distance_to":
		o := arg_v(args, 0) - v
		return f64(math.sqrt(o.x * o.x + o.y * o.y)), true
	case "angle": return f64(math.atan2(v.y, v.x)) * 180 / math.PI, true // degrees, like every angle of a node
	case "rotated":
		a, _ := arg_f(args, 0)
		a *= math.PI / 180
		c, s := f32(math.cos(a)), f32(math.sin(a))
		return Vec2{v.x * c - v.y * s, v.x * s + v.y * c}, true
	case "lerp":
		o := arg_v(args, 0)
		t, _ := arg_f(args, 1)
		return v + (o - v) * f32(t), true
	case "abs": return Vec2{abs(v.x), abs(v.y)}, true
	}
	return nil, false
}

vec3_method :: proc(it: ^Interp, v: Vec3, name: string, args: []Value, line: int) -> (Value, bool) {
	arg_v :: proc(a: []Value, i: int) -> Vec3 { if i < len(a) { if x, ok := a[i].(Vec3); ok { return x } }; return {} }
	len3 :: proc(v: Vec3) -> f32 { return math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z) }
	switch name {
	case "length":         return f64(len3(v)), true
	case "length_squared": return f64(v.x * v.x + v.y * v.y + v.z * v.z), true
	case "normalized":
		l := len3(v)
		if l == 0 { return Vec3{}, true }
		return v / l, true
	case "dot": o := arg_v(args, 0); return f64(v.x * o.x + v.y * o.y + v.z * o.z), true
	case "cross":
		o := arg_v(args, 0)
		return Vec3{v.y * o.z - v.z * o.y, v.z * o.x - v.x * o.z, v.x * o.y - v.y * o.x}, true
	case "distance_to": return f64(len3(arg_v(args, 0) - v)), true
	case "lerp":
		o := arg_v(args, 0)
		t, _ := arg_f(args, 1)
		return v + (o - v) * f32(t), true
	case "abs": return Vec3{abs(v.x), abs(v.y), abs(v.z)}, true
	}
	return nil, false
}
