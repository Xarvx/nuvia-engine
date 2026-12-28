package kscript

import "base:runtime"
import "core:fmt"
import "core:strconv"
import "core:strings"

// What the host (the engine) offers to the scripts: classes with properties and methods, one row each.
//
// A method is written as the scripts see it, "look_at(target: Vec3, up: Vec3 = null)". That text says how many arguments it
// takes and what each one has to be, it is what an error shows, and what the editor tells about it: they cannot disagree.

Host_Method :: struct {
	use: string,
	run: proc(it: ^Interp, self: ^Native, a: []Value) -> Value, // `a` has them all, and of the right type
	// worked out from `use` by host_methods()
	name:   string,
	params: []Host_Param,
	least:  int,  // arguments that cannot be left out
	more:   bool, // "...": and as many as wanted after those
}

Host_Param :: struct { name, type_name: string, type: Type, value: Value } // value: what it is when it is left out

Host_Prop :: struct {
	name: string,
	get:  proc(self: ^Native) -> Value,
	set:  proc(self: ^Native, v: Value) -> string, // nil = only to be read. It gives "", or what is wrong: "must be a bool"
}

Host_Class :: struct { props: []Host_Prop, methods: []Host_Method }

// Reads the `use` of a method. Once is enough: from then on it is only looked at.
host_method :: proc(m: ^Host_Method) {
	if m.name != "" { return }
	open := strings.index_byte(m.use, '(')
	inside := m.use[open + 1:strings.last_index_byte(m.use, ')')]
	params := make([dynamic]Host_Param, runtime.default_allocator()) // for as long as the program runs, whoever asked first
	for part in strings.split_iterator(&inside, ",") {
		p := Host_Param{name = strings.trim_space(part)}
		if p.name == "..." { m.more = true; break }
		if eq := strings.index_byte(p.name, '='); eq >= 0 {
			p.value = plain_value(strings.trim_space(p.name[eq + 1:]))
			p.name = strings.trim_space(p.name[:eq])
		} else if p.name != "" { m.least = len(params) + 1 }
		if colon := strings.index_byte(p.name, ':'); colon >= 0 {
			p.type_name = strings.trim_space(p.name[colon + 1:])
			p.type = type_from_name(p.type_name)
			p.name = strings.trim_space(p.name[:colon])
		}
		if p.name != "" { append(&params, p) }
	}
	m.params = params[:]
	m.name = m.use[:open]
}

@(private = "file")
plain_value :: proc(s: string) -> Value {
	switch s {
	case "null":  return nil
	case "true":  return true
	case "false": return false
	}
	if len(s) >= 2 && s[0] == '"' { return s[1:len(s) - 1] }
	if i, ok := strconv.parse_i64(s); ok { return i }
	if f, ok := strconv.parse_f64(s); ok { return f }
	return nil
}

// Runs a method with the arguments a script gave, if they are what it needs.
call_host :: proc(it: ^Interp, m: ^Host_Method, self: ^Native, args: []Value) -> Value {
	top := it.top
	defer it.top = top
	a, ok := host_args(it, m, args)
	return ok ? m.run(it, self, a) : nil
}

// The arguments as the method wants them: all of them, with the ones left out added, an int where a float is wanted made a
// float, and no number that is not one. They may take new places in `it.stack`: put `it.top` back when the method ends.
host_args :: proc(it: ^Interp, m: ^Host_Method, args: []Value) -> (a: []Value, ok: bool) {
	if len(args) < m.least || (len(args) > len(m.params) && !m.more) { rt_error(it, 0, "%s got %d %s", m.use, len(args), len(args) == 1 ? "argument" : "arguments"); return }
	a = args
	if len(args) < len(m.params) || (len(args) > 0 && !on_stack(it, args)) {
		top := it.top
		for x in args { push(it, x) or_return }
		for p in m.params[min(len(args), len(m.params)):] { push(it, p.value) or_return }
		a = it.stack[top:it.top]
	}
	for &p, i in m.params {
		if p.type == .Any || (i >= m.least && p.value == nil && is_null(a[i])) { continue }
		x, fits := coerce(p.type, a[i])
		#partial switch p.type {
		case .Object, .Callable: fits &&= !is_null(x)
		case .Float: f := x.(f64) or_else 0; fits &&= f - f == 0
		case .Vec2:  v := x.(Vec2) or_else {}; fits &&= v - v == {}
		case .Vec3:  v := x.(Vec3) or_else {}; fits &&= v - v == {}
		}
		if !fits { bad_argument(it, m, &p, a[i]); return }
		a[i] = x
	}
	return a, true
}

@(private = "file")
on_stack :: proc(it: ^Interp, args: []Value) -> bool {
	from := uintptr(raw_data(it.stack))
	p := uintptr(raw_data(args))
	return p >= from && p < from + uintptr(len(it.stack) * size_of(Value))
}

@(private = "file")
bad_argument :: #force_no_inline proc(it: ^Interp, m: ^Host_Method, p: ^Host_Param, got: Value) {
	what := p.type_name
	#partial switch p.type {
	case .Callable: what = "a function, without parentheses"
	case .Object:   what = a_or_an(p.type_name)
	}
	hint := ""
	if _, is_float := got.(f64); is_float && p.type == .Int { what, hint = "an int", TO_INT }
	is := type_name_of(got)
	if n := native_of(got); n != nil && n.dead { is = "one that was freed" } else if is_plain(got) { is = to_string(got) }
	rt_error(it, 0, "%s: '%s' must be %s, got %s%s", m.use, p.name, what, is, hint)
}

find_method :: proc(list: []Host_Method, name: string) -> ^Host_Method {
	for &m in list { if m.name == name { return &m } }
	return nil
}

// ---------------- whole classes ----------------

// Everything a Native needs to behave as a Host_Class says.
class_vtable :: proc(c: ^Host_Class) -> Native_VTable {
	for &m in c.methods { host_method(&m) }
	return {
		class = c,
		get = proc(self: ^Native, name: string) -> (Value, bool) {
			for &p in self.vt.class.props { if p.name == name { return p.get(self), true } }
			return nil, false
		},
		set = proc(self: ^Native, name: string, v: Value) -> (found: bool, problem: string) {
			for &p in self.vt.class.props { if p.name == name { return true, p.set != nil ? p.set(self, v) : READ_ONLY } }
			return false, ""
		},
		call = proc(it: ^Interp, self: ^Native, name: string, args: []Value) -> (Value, bool) {
			m := find_method(self.vt.class.methods, name)
			if m == nil { return nil, false }
			return call_host(it, m, self, args), true
		},
		use = proc(self: ^Native, name: string) -> string { m := find_method(self.vt.class.methods, name); return m != nil ? m.use : "" },
		names = proc(self: ^Native, out: ^[dynamic]string) {
			for p in self.vt.class.props { append(out, p.name) }
			for m in self.vt.class.methods { append(out, m.name) }
		},
	}
}

READ_ONLY :: "cannot be changed: it is only to be read"

// "must be a bool, got String"
must_be :: proc(what: string, got: Value) -> string {
	if _, ok := got.(f64); ok && what == "an int" { return fmt.tprintf("must be an int, got %s%s", to_string(got), TO_INT) }
	if s, ok := got.(string); ok { return fmt.tprintf("must be %s, got \"%s\"", what, s) }
	return fmt.tprintf("must be %s, got %s", what, is_plain(got) ? to_string(got) : type_name_of(got))
}

@(private = "file")
is_plain :: proc(v: Value) -> bool {
	#partial switch _ in v {
	case bool, i64, f64, Vec2, Vec3: return true
	}
	return false
}

@(private) TO_INT :: ": int(round(x)) makes one of it"

// "a Label", "an AnimatedSprite2D"
a_or_an :: proc(name: string) -> string {
	return fmt.tprintf("%s %s", name != "" && strings.index_byte("AEIOUaeiou", name[0]) >= 0 ? "an" : "a", name)
}

// ---------------- did you mean...? ----------------

// " (did you mean 'position'?)", or nothing when no name is close enough.
did_you_mean :: proc(name: string, options: []string) -> string {
	s := closest(name, options)
	return s != "" ? fmt.tprintf(" (did you mean '%s'?)", s) : ""
}

closest :: proc(name: string, options: []string) -> string {
	plain :: proc(s: string) -> string { // is_on_floor, isOnFloor, IsOnFloor: the same to somebody who does not remember it well
		b := make([dynamic]u8, 0, len(s), context.temp_allocator)
		for c in transmute([]u8)s { if c != '_' { append(&b, c >= 'A' && c <= 'Z' ? c + 32 : c) } }
		return string(b[:])
	}
	mine := plain(name)
	if len(mine) < 2 { return "" }
	best, best_score := "", max(1, len(mine) / 3) + 1
	for o in options {
		if o == name || len(o) < 2 { continue }
		other := plain(o)
		score := best_score
		if other == mine { score = 0 } else if abs(len(other) - len(mine)) < best_score { score = edits(mine, other, best_score) }
		if score > 1 && min(len(mine), len(other)) >= 4 && (strings.contains(mine, other) || strings.contains(other, mine)) { score = min(score, 2) }
		if score < best_score { best, best_score = o, score }
	}
	return best
}

// How many letters have to be added, taken out, changed or swapped to go from one to the other (`most` = that many or more).
@(private = "file")
edits :: proc(a, b: string, most: int) -> int {
	MOST_LETTERS :: 40
	if len(a) > MOST_LETTERS || len(b) > MOST_LETTERS { return most }
	before, last, now: [MOST_LETTERS + 1]int
	for j in 0 ..= len(b) { last[j] = j }
	for i in 1 ..= len(a) {
		now[0] = i
		for j in 1 ..= len(b) {
			now[j] = min(last[j] + 1, now[j - 1] + 1, last[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
			if i > 1 && j > 1 && a[i - 1] == b[j - 2] && a[i - 2] == b[j - 1] { now[j] = min(now[j], before[j - 2] + 1) }
		}
		before, last = last, now
	}
	return min(last[len(b)], most)
}
