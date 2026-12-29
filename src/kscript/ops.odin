package kscript

import "core:fmt"
import "core:math"
import "core:strings"

// What the operators do with each kind of value.

MAX_STRING :: 32 << 20 // bytes; `s = s + s` in a loop gets there in a moment, and nobody wants a longer text
MAX_LIST   :: 1 << 22  // elements

binary_op :: proc(it: ^Interp, op: Token_Kind, a, b: Value, line: int) -> Value {
	// numbers, which is nearly always; the rest is apart so that they do not pay for it
	#partial switch x in a {
	case i64:
		#partial switch y in b {
		case i64: return ints(it, op, x, y, line)
		case f64: return floats(it, op, f64(x), y, line)
		}
	case f64:
		#partial switch y in b {
		case i64: return floats(it, op, x, f64(y), line)
		case f64: return floats(it, op, x, y, line)
		}
	}
	return other_op(it, op, a, b, line)
}

@(private = "file")
other_op :: #force_no_inline proc(it: ^Interp, op: Token_Kind, a, b: Value, line: int) -> Value {
	#partial switch op {
	case .Eq:    return values_equal(a, b)
	case .Neq:   return !values_equal(a, b)
	case .KW_In: return value_in(it, a, b, line)
	}
	#partial switch x in a {
	case Vec2: if v, ok := vectors(it, op, x, b, line); ok { return v }
	case Vec3: if v, ok := vectors(it, op, x, b, line); ok { return v }
	case i64, f64: // 2 * vector
		n, _ := to_f64(a)
		#partial switch y in b {
		case Vec2: if op == .Star { return y * f32(n) }
		case Vec3: if op == .Star { return y * f32(n) }
		}
	case string:
		if op == .Percent { return format_percent(it, x, b, line) }
		if n, ok := b.(i64); ok && op == .Star {
			if n <= 0 { return "" }
			if n > MAX_STRING || len(x) * int(n) > MAX_STRING { rt_error(it, line, "this text would be too long"); return nil }
			return gc_string(strings.repeat(x, int(n)))
		}
		if y, ok := b.(string); ok {
			#partial switch op {
			case .Plus:
				if len(x) + len(y) > MAX_STRING { rt_error(it, line, "this text would be too long"); return nil }
				return gc_string(strings.concatenate({x, y}))
			case .Lt: return x < y
			case .Le: return x <= y
			case .Gt: return x > y
			case .Ge: return x >= y
			}
		}
	case ^Array:
		if y, ok := b.(^Array); ok && op == .Plus {
			if len(x.items) + len(y.items) > MAX_LIST { rt_error(it, line, "this list would be too long"); return nil }
			r := new_array(len(x.items) + len(y.items))
			append(&r.items, ..x.items[:])
			append(&r.items, ..y.items[:])
			return r
		}
	}
	_, text_a := a.(string)
	_, text_b := b.(string)
	hint := ""
	switch {
	case op == .Plus && text_a != text_b: hint = " (str() makes a text of anything)"
	case a == nil || b == nil:            hint = " (something here has no value)"
	case text_a != text_b && (is_number(a) || is_number(b)): hint = " (int() or float() make a number of a text)"
	}
	rt_error(it, line, "cannot use '%s' with %s and %s%s", TOKEN_SIGN[op], type_name_of(a), type_name_of(b), hint)
	return nil
}

@(private = "file")
is_number :: proc(v: Value) -> bool {
	#partial switch _ in v {
	case i64, f64: return true
	}
	return false
}

@(private = "file")
ints :: #force_inline proc(it: ^Interp, op: Token_Kind, x, y: i64, line: int) -> Value {
	#partial switch op {
	case .Plus:  return x + y
	case .Minus: return x - y
	case .Star:  return x * y
	case .Slash:
		if y == 0 { return by_zero(it, line) }
		return y == -1 ? -x : x / y // the lowest int divided by -1 does not fit in one, and the processor stops there
	case .Percent:
		if y == 0 { return by_zero(it, line) }
		return y == -1 ? 0 : x %% y
	case .StarStar:
		if y < 0 { return floats(it, op, f64(x), f64(y), line) }
		r, b, n := i64(1), x, y
		for n > 0 { if n & 1 == 1 { r *= b }; b *= b; n >>= 1 }
		return r
	case .Lt:  return x < y
	case .Le:  return x <= y
	case .Gt:  return x > y
	case .Ge:  return x >= y
	case .Eq:  return x == y
	case .Neq: return x != y
	}
	return other_op(it, op, x, y, line)
}

@(private = "file")
by_zero :: #force_no_inline proc(it: ^Interp, line: int) -> Value { rt_error(it, line, "division by zero"); return nil }

@(private = "file")
floats :: proc(it: ^Interp, op: Token_Kind, x, y: f64, line: int) -> Value {
	#partial switch op {
	case .Plus:  return x + y
	case .Minus: return x - y
	case .Star:  return x * y
	case .Slash:    return y == 0 ? by_zero(it, line) : x / y
	case .Percent:  return y == 0 ? by_zero(it, line) : floor_mod(x, y)
	case .StarStar: return power(it, x, y, line)
	case .Lt:  return x < y
	case .Le:  return x <= y
	case .Gt:  return x > y
	case .Ge:  return x >= y
	case .Eq:  return x == y
	case .Neq: return x != y
	}
	return other_op(it, op, x, y, line)
}

@(private = "file")
power :: #force_no_inline proc(it: ^Interp, x, y: f64, line: int) -> Value {
	r := math.pow(x, y)
	if math.is_nan(r) || (x == 0 && y < 0) { rt_error(it, line, "%v ** %v has no result", x, y); return nil }
	return r
}

// -1 % 4 = 3, with ints and with floats: what is needed to go round in circles.
@(private)
floor_mod :: proc(x, y: f64) -> f64 {
	r := math.mod(x, y)
	return r != 0 && (r < 0) != (y < 0) ? r + y : r
}

@(private = "file")
vectors :: proc(it: ^Interp, op: Token_Kind, x: [$N]f32, b: Value, line: int) -> (r: Value, ok: bool) {
	y, same := b.([N]f32)
	if !same {
		if op != .Star && op != .Slash { return nil, false }
		#partial switch n in b {
		case i64: y = f32(n)
		case f64: y = f32(n)
		case: return nil, false
		}
	}
	#partial switch op {
	case .Plus:  return x + y, true
	case .Minus: return x - y, true
	case .Star:  return x * y, true
	case .Slash:
		for c in y { if c == 0 { return by_zero(it, line), true } }
		return x / y, true
	}
	return nil, false
}

@(private = "file")
value_in :: proc(it: ^Interp, what, place: Value, line: int) -> Value {
	#partial switch h in place {
	case ^Array:
		for v in h.items { if values_equal(v, what) { return true } }
		return false
	case ^Dict:
		k, ok := what.(string)
		return ok && k in h.items
	case string: if s, ok := what.(string); ok { return strings.contains(h, s) }
	}
	rt_error(it, line, "'in' cannot look for %s inside %s", type_name_of(what), type_name_of(place))
	return nil
}

// A float as an int, without its decimals. false = it does not fit in one (or it is not even a number).
whole :: proc(f: f64) -> (i64, bool) { return f > -9.2e18 && f < 9.2e18 ? i64(f) : 0, f > -9.2e18 && f < 9.2e18 }

// "%d %s %.2f" % [a, b, c], like C: %5d leaves room for 5 characters, %-5s fills on the right, %02d fills with zeros.
@(private)
format_percent :: proc(it: ^Interp, text: string, arg: Value, line: int) -> Value {
	one := [1]Value{arg}
	args := one[:]
	if list, ok := arg.(^Array); ok { args = list.items[:] }
	sb := strings.builder_make()
	used := 0
	i := 0
	bad: string
	at :: proc(s: string, i: int) -> u8 { return i < len(s) ? s[i] : 0 }
	number :: proc(s: string, i: ^int, most: int) -> int {
		n := 0
		for ; is_digit(at(s, i^)); i^ += 1 { n = min(n * 10 + int(s[i^] - '0'), most) }
		return n
	}
	for i < len(text) && bad == "" {
		c := text[i]
		i += 1
		if c != '%' { strings.write_byte(&sb, c); continue }
		if at(text, i) == '%' { strings.write_byte(&sb, '%'); i += 1; continue }
		left, zeros := false, false
		for ; at(text, i) == '-' || at(text, i) == '0'; i += 1 { if text[i] == '-' { left = true } else { zeros = true } }
		width := number(text, &i, 1000)
		decimals := -1
		if at(text, i) == '.' { i += 1; decimals = number(text, &i, 100) }
		kind := at(text, i)
		i += 1
		from := len(sb.buf)
		switch kind {
		case 's', 'd', 'f', 'x':
			used += 1
			if used > len(args) { continue } // said below, when it is known how many there are
			v := args[used - 1]
			if kind == 's' { zeros = false; write_value(&sb, v); break }
			n, ok := to_f64(v)
			if !ok { bad = fmt.tprintf("%%%c needs a number, got %s", kind, type_name_of(v)); break }
			w, fits := whole(n)
			if exact, is_int := v.(i64); is_int { w = exact }
			switch {
			case kind == 'f': fmt.sbprintf(&sb, "%.*f", decimals < 0 ? 6 : decimals, n)
			case !fits:       fmt.sbprintf(&sb, "%v", n)
			case kind == 'x': fmt.sbprintf(&sb, "%x", w)
			case:             strings.write_i64(&sb, w)
			}
		case 0: bad = "it ends with a lonely '%' (write %% for the sign itself)"
		case:   bad = fmt.tprintf("there is no '%%%c': only %%s, %%d, %%f and %%x (write %%%% for the sign itself)", rune(kind))
		}
		if bad != "" { break } // nothing was written: there is nothing to give room to
		if room := width - strings.rune_count(string(sb.buf[from:])); room > 0 {
			zeros &&= !left
			at := left ? len(sb.buf) : from
			if zeros && sb.buf[from] == '-' { at += 1 }
			for _ in 0 ..< room { inject_at(&sb.buf, at, zeros ? '0' : ' ') }
		}
	}
	if bad == "" && used != len(args) { bad = fmt.tprintf("it has %d place(s) for values and got %d", used, len(args)) }
	if bad != "" { strings.builder_destroy(&sb); rt_error(it, line, "cannot fill the text \"%s\": %s", text, bad); return nil }
	return gc_string(strings.to_string(sb))
}
