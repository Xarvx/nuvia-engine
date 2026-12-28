package kscript

import "core:fmt"
import "core:slice"

// After parsing: works out what every name of a script is (a variable of the function and its place in the frame, a field, a
// function, or something from outside) and finds the mistakes that can be seen without running it.

@(private = "file")
Known :: struct { name: string, index: int, type: Type, is_const: bool, info, line, at: int }

@(private)
Resolver :: struct {
	script: ^Script,
	fn:     ^Func_Decl,
	names:  [dynamic]Known, // variables that can be seen from here, the innermost last
	first:  int,            // where those of the current block start
	next:   int,            // first free place in the frame
	loops:  int,            // loops around this point
	member: ^Var_Decl,      // working on the initial value of this variable of the script
	said:   ^[dynamic]Said, // nil = nobody wants them
	err:    string,
}

// A name written in a script, and what it is there.
Said :: struct {
	name: string,
	at:   int,  // the byte of the text where it begins
	of:   int,  // where what it names is declared, there too: its own place when it is this one. -1 = it is not of this script
	own:  bool, // it is a variable of a function, or what came in its parentheses
	dot:  bool, // it is of what is before a dot
	set:  bool, // it gets a value
}

// All the names of a script, as they come in its text. err = it has a mistake, and then there are none.
names_said :: proc(src, path: string, allocator := context.allocator) -> (said: []Said, err: string) {
	context.allocator = allocator
	list: [dynamic]Said
	if _, err = parse_script(src, path, &list); err != "" { return nil, err }
	slice.sort_by(list[:], proc(a, b: Said) -> bool { return a.at < b.at })
	return list[:], ""
}

@(private = "file")
says :: proc(r: ^Resolver, name: string, at, of: int, own := false, dot := false) { if r.said != nil && at > 0 { append(r.said, Said{name = name, at = at, of = of, own = own, dot = dot}) } }

@(private)
resolve_script :: proc(s: ^Script, said: ^[dynamic]Said = nil) -> string {
	r := Resolver{script = s, said = said}
	r.names = make([dynamic]Known, context.temp_allocator)
	s.lookup = make(map[string]int)
	field :: proc(r: ^Resolver, f: Field_Info) {
		if i, taken := r.script.lookup[f.name]; taken { wrong(r, f.line, "'%s' is already declared in line %d", f.name, r.script.fields[i].line); return }
		r.script.lookup[f.name] = len(r.script.fields)
		append(&r.script.fields, f)
		says(r, f.name, f.at, f.at)
	}
	for sd in s.signals { field(&r, {name = sd.name, type_name = "Signal", type = .Signal, is_const = true, line = sd.line, at = sd.at}) }
	for m in s.members {
		m.index = len(s.fields)
		field(&r, {name = m.name, type_name = m.type_name, type = m.type, is_const = m.is_const, decl = m, line = m.line, at = m.at})
	}
	for f in s.order {
		if i, taken := s.lookup[f.name]; taken { wrong(&r, f.line, "'%s' is already declared in line %d", f.name, s.fields[i].line) }
		if old, twice := s.funcs[f.name]; twice { wrong(&r, f.line, "the function '%s' is already written in line %d", f.name, old.line) }
		s.funcs[f.name] = f
		says(&r, f.name, f.at, f.at)
	}
	for m in s.members { r.member = m; expr(&r, m.init) }
	r.member = nil
	for f in s.order { function(&r, f) }
	return r.err
}

// One loose expression (scene files, Konsole): everything in it comes from outside.
@(private)
resolve_expression :: proc(e: Expr) {
	nobody: Script
	r := Resolver{script = &nobody}
	expr(&r, e)
}

@(private = "file")
wrong :: proc(r: ^Resolver, line: int, format: string, args: ..any) {
	if r.err == "" { r.err = fmt.aprintf("%s:%d: %s", r.script.path, line, fmt.tprintf(format, ..args)) }
}

@(private = "file")
function :: proc(r: ^Resolver, f: ^Func_Decl) {
	r.fn, r.next, r.first, r.loops = f, 0, 0, 0
	clear(&r.names)
	f.plain = true
	for prm, i in f.params {
		if prm.default != nil || prm.type != .Any { f.plain = false }
		if i < f.required && prm.default != nil { wrong(r, f.line, "in '%s', the parameters with a value of their own ('%s') go last", f.name, prm.name) }
		expr(r, prm.default) // it can use the ones before it
		declare(r, prm.name, prm.type, prm.type_name, false, f.line, prm.at)
	}
	block(r, f.body)
	forget(r, 0, last_line(f.body))
}

@(private = "file")
declare :: proc(r: ^Resolver, name: string, type: Type, type_name: string, is_const: bool, line, at: int) -> int {
	for k in r.names[r.first:] { if k.name == name { wrong(r, line, "'%s' is already declared here, in line %d", name, k.line); break } }
	says(r, name, at, at, own = true)
	k := Known{name, r.next, type, is_const, len(r.fn.locals), line, at}
	append(&r.names, k)
	append(&r.fn.locals, Local_Info{name = name, type_name = type_name, index = k.index, from = line})
	r.next += 1
	r.fn.slots = max(r.fn.slots, r.next)
	return k.index
}

// The variables from number `keep` on stop existing after `line`.
@(private = "file")
forget :: proc(r: ^Resolver, keep, line: int) {
	for k in r.names[keep:] { r.fn.locals[k.info].to = line }
	resize(&r.names, keep)
}

@(private = "file")
block :: proc(r: ^Resolver, b: Block) {
	first, next, keep := r.first, r.next, len(r.names)
	r.first = keep
	for s in b { stmt(r, s) }
	forget(r, keep, last_line(b))
	r.first, r.next = first, next
}

@(private = "file")
stmt :: proc(r: ^Resolver, s: Stmt) {
	switch x in s {
	case ^Var_Decl:
		expr(r, x.init)
		x.index = declare(r, x.name, x.type, x.type_name, x.is_const, x.line, x.at)
	case ^Assign:
		expr(r, x.value)
		expr(r, x.target)
		if r.said != nil && len(r.said) > 0 { // the last name of what is before the "="
			#partial switch _ in x.target {
			case ^Ident_Expr, ^Member: r.said[len(r.said) - 1].set = true
			}
		}
		#partial switch t in x.target {
		case ^Ident_Expr:
			#partial switch t.kind {
			case .Local: #reverse for k in r.names { if k.name == t.name { if k.is_const { wrong(r, x.line, "cannot assign to constant '%s'", t.name) }; break } }
			case .Field: assign_field(r, t.index, x.line)
			case .Func:  wrong(r, x.line, "cannot assign to '%s': it is a function", t.name)
			}
		case ^Member: if t.own { assign_field(r, t.index, x.line) }
		}
	case ^Expr_Stmt: expr(r, x.expr)
	case ^If_Stmt:
		for c, i in x.conds { expr(r, c); block(r, x.blocks[i]) }
		block(r, x.else_)
	case ^While_Stmt:
		expr(r, x.cond)
		r.loops += 1
		block(r, x.body)
		r.loops -= 1
	case ^For_Stmt:
		expr(r, x.iter)
		if c, ok := x.iter.(^Call); ok && c.kind == .Name && len(c.args) >= 1 && len(c.args) <= 3 && c.callee.(^Ident_Expr).name == "range" { x.range = c }
		first, next, keep := r.first, r.next, len(r.names)
		r.first = keep
		x.index = declare(r, x.var_name, .Any, "", false, x.line, x.at)
		r.loops += 1
		block(r, x.body)
		r.loops -= 1
		forget(r, keep, max(x.line, last_line(x.body)))
		r.first, r.next = first, next
	case ^Match_Stmt:
		expr(r, x.subject)
		for arm in x.arms { for p in arm.patterns { expr(r, p) }; block(r, arm.block) }
	case ^Return_Stmt:   expr(r, x.value)
	case ^Break_Stmt:    if r.loops == 0 { wrong(r, x.line, "'break' only makes sense inside a loop") }
	case ^Continue_Stmt: if r.loops == 0 { wrong(r, x.line, "'continue' only makes sense inside a loop") }
	case ^Pass_Stmt:
	}
}

@(private = "file")
assign_field :: proc(r: ^Resolver, index, line: int) {
	f := r.script.fields[index]
	if f.is_const { wrong(r, line, f.decl == nil ? "cannot assign to '%s': it is a signal" : "cannot assign to constant '%s'", f.name) }
}

@(private = "file")
expr :: proc(r: ^Resolver, e: Expr) {
	switch x in e {
	case ^Lit, ^Self_Expr:
	case ^Ident_Expr: name(r, x)
	case ^Unary:      expr(r, x.operand)
	case ^Binary:     expr(r, x.left); expr(r, x.right)
	case ^Compare:    for i in x.items { expr(r, i) }
	case ^Call:
		x.kind = .Value
		#partial switch c in x.callee {
		case ^Ident_Expr:
			name(r, c)
			#partial switch c.kind {
			case .Func:  x.kind, x.fn = .Own, c.fn
			case .Other: x.kind = .Name
			}
		case ^Member:
			expr(r, c)
			if !c.own { x.kind = .Method }
			if _, is_self := c.object.(^Self_Expr); is_self { if fn, ok := r.script.funcs[c.name]; ok { x.kind, x.fn = .Own, fn } }
		case: expr(r, x.callee)
		}
		for a in x.args { expr(r, a) }
		if x.kind == .Own && (len(x.args) > len(x.fn.params) || len(x.args) < x.fn.required) { wrong(r, x.line, "%s", bad_count(x.fn, len(x.args))) }
	case ^Member:
		expr(r, x.object)
		x.index = -1
		x.method = method_named(x.name)
		of := -1
		if _, is_self := x.object.(^Self_Expr); is_self {
			if i, ok := r.script.lookup[x.name]; ok { x.own, x.index, of = true, i, r.script.fields[i].at; too_soon(r, i, x.line) }
			if fn, ok := r.script.funcs[x.name]; ok { of = fn.at }
		}
		says(r, x.name, x.at, of, dot = true)
	case ^Index_Expr: expr(r, x.object); expr(r, x.index)
	case ^Array_Lit:  for i in x.items { expr(r, i) }
	case ^Dict_Lit:   for k, i in x.keys { expr(r, k); expr(r, x.values[i]) }
	case ^Ternary:    expr(r, x.cond); expr(r, x.then_); expr(r, x.else_)
	}
}

@(private = "file")
name :: proc(r: ^Resolver, x: ^Ident_Expr) {
	of := -1
	defer says(r, x.name, x.at, of, own = x.kind == .Local)
	#reverse for k in r.names { if k.name == x.name { x.kind, x.index, x.type, of = .Local, k.index, k.type, k.at; return } }
	if i, ok := r.script.lookup[x.name]; ok { x.kind, x.index, of = .Field, i, r.script.fields[i].at; too_soon(r, i, x.line); return }
	if fn, ok := r.script.funcs[x.name]; ok { x.kind, x.fn, of = .Func, fn, fn.at; return }
	x.kind = .Other
}

// `var a = b + 1` before `var b`: when a is worked out, b holds nothing yet.
@(private = "file")
too_soon :: proc(r: ^Resolver, index, line: int) {
	other := r.script.fields[index].decl
	if r.member == nil || other == nil { return }
	if (other.deferred && !r.member.deferred) || (other.deferred == r.member.deferred && other.index >= r.member.index) {
		wrong(r, line, other.deferred && !r.member.deferred ? "'%s' (line %d) is @ready: it has no value until the node is in the scene" : "'%s' has no value yet: it is declared later, in line %d", other.name, other.line)
	}
}

// 'add' takes 2 arguments, got 3
@(private)
bad_count :: proc(fn: ^Func_Decl, got: int) -> string {
	want := how_many(fn.required, len(fn.params))
	if got < fn.required { return fmt.tprintf("missing argument '%s' in call to '%s' (it takes %s, got %d)", fn.params[got].name, fn.name, want, got) }
	return fmt.tprintf("'%s' takes %s, got %d", fn.name, want, got)
}

@(private)
last_line :: proc(b: Block) -> int {
	if len(b) == 0 { return 0 }
	s := b[len(b) - 1]
	line := stmt_line(s)
	#partial switch x in s {
	case ^If_Stmt:
		for blk in x.blocks { line = max(line, last_line(blk)) }
		line = max(line, last_line(x.else_))
	case ^While_Stmt: line = max(line, last_line(x.body))
	case ^For_Stmt:   line = max(line, last_line(x.body))
	case ^Match_Stmt: for arm in x.arms { line = max(line, last_line(arm.block)) }
	}
	return line
}
