package kscript

import "core:fmt"
import "core:strings"

MAX_NESTING :: 64  // blocks and parentheses inside one another
MAX_CHAIN   :: 256 // operators, calls or indexes one after another in the same expression

Parser :: struct {
	src:     string, // only for the messages
	toks:    []Token,
	pos:     int,
	err:     string, // "path:line: what is wrong"
	script:  ^Script,
	nesting: int,
}

// said = where all its names are left, for who wants to know them (names_said).
parse_script :: proc(src: string, path: string, said: ^[dynamic]Said = nil) -> (script: ^Script, err: string) {
	toks, lerr, line := tokenize(src)
	defer delete(toks) // the texts stay: the tree uses them
	if lerr != "" { return nil, fmt.aprintf("%s:%d: %s", path, line, lerr) }
	p := Parser{src = src, toks = toks[:]}
	script = new(Script)
	script.path = path
	script.funcs = make(map[string]^Func_Decl)
	p.script = script

	skip_newlines(&p)
	for peek(&p).kind != .EOF && p.err == "" {
		parse_top_level(&p)
		skip_newlines(&p)
	}
	if p.err != "" { return nil, p.err }
	if bad := resolve_script(script, said); bad != "" { return nil, bad }
	return script, ""
}

@(private) peek :: proc(p: ^Parser, off := 0) -> ^Token { return &p.toks[min(p.pos + off, len(p.toks) - 1)] }
@(private) advance :: proc(p: ^Parser) -> ^Token {
	t := &p.toks[p.pos]
	if p.pos < len(p.toks) - 1 { p.pos += 1 }
	return t
}
@(private) check :: proc(p: ^Parser, k: Token_Kind) -> bool { return peek(p).kind == k }
@(private) match :: proc(p: ^Parser, k: Token_Kind) -> bool {
	if check(p, k) { advance(p); return true }
	return false
}
@(private) fail :: proc(p: ^Parser, msg: string, line := 0) {
	if p.err != "" { return }
	p.err = p.script.path == "" ? strings.clone(msg) : fmt.aprintf("%s:%d: %s", p.script.path, line > 0 ? line : peek(p).line, msg)
}
@(private) expect :: proc(p: ^Parser, k: Token_Kind, what := "") -> ^Token {
	if check(p, k) { return advance(p) }
	fail(p, fmt.tprintf("expected %s, found %s", what != "" ? what : token_text(k), token_text(peek(p).kind)))
	return peek(p)
}
// The end of a statement, or of a line outside the functions. `first` = the word it began with.
@(private) expect_end :: proc(p: ^Parser, first := "") {
	if match(p, .Newline) || p.err != "" { return }
	t := peek(p)
	last := p.toks[max(p.pos - 1, 0)]
	hint := word_hint(first)
	if hint == "" && last.kind == .Ident { hint = word_hint(last.text) }
	#partial switch t.kind {
	case .Ident, .String, .Int, .Float, .Dollar, .KW_True, .KW_False, .KW_Null, .KW_Self:
		if hint == "" && last.kind == .Ident { hint = fmt.tprintf("what a function takes goes in parentheses: %s(...)", last.text) }
	}
	fail(p, fmt.tprintf("expected the end of the line, found %s%s%s", token_text(t.kind), hint != "" ? ": " : "", hint))
}
@(private) skip_newlines :: proc(p: ^Parser) { for check(p, .Newline) { advance(p) } }
@(private) expect_ident :: proc(p: ^Parser, what: string) -> string { return expect(p, .Ident, what).text }
@(private) expect_name :: proc(p: ^Parser, what: string) -> (name: string, at: int) { t := expect(p, .Ident, what); return t.text, t.at }

// One level deeper (a block, a parenthesis...). Without a limit, a file with thousands of '(' would run out of stack.
@(private) deeper :: proc(p: ^Parser) -> bool {
	p.nesting += 1
	if p.nesting > MAX_NESTING { fail(p, "too many things inside one another: split this in smaller parts") }
	return p.err == ""
}

parse_top_level :: proc(p: ^Parser) {
	t := peek(p)
	#partial switch t.kind {
	case .KW_Extends:
		advance(p)
		p.script.extends = expect_ident(p, "class name")
		expect_end(p)
	case .KW_Signal:
		advance(p)
		sd := Signal_Decl{line = t.line}
		sd.name, sd.at = expect_name(p, "signal name")
		if match(p, .LParen) {
			for !check(p, .RParen) && p.err == "" {
				append(&sd.params, expect_ident(p, "parameter"))
				if match(p, .Colon) { expect_ident(p, "type name") } // signal hit(damage: int): only a note for whoever reads it
				if !match(p, .Comma) { break }
			}
			expect(p, .RParen)
		}
		append(&p.script.signals, sd)
		expect_end(p)
	case .KW_Var, .KW_Const:
		append(&p.script.members, parse_var_decl(p))
	case .At: // annotations: @ready var x = $Child   /   @export var speed: float = 5.0
		deferred, exported := false, false
		for check(p, .At) && p.err == "" {
			advance(p)
			name := expect_ident(p, "annotation name")
			switch name {
			case "ready":  deferred = true
			case "export": exported = true
			case: fail(p, fmt.tprintf("unknown annotation @%s (known: @ready, @export)", name), t.line)
			}
			skip_newlines(p)
		}
		if p.err != "" { return }
		if !check(p, .KW_Var) { fail(p, "an annotation must be followed by 'var'"); return }
		d := parse_var_decl(p)
		d.deferred, d.exported = deferred, exported
		append(&p.script.members, d)
	case .KW_Func:
		f := parse_func(p)
		append(&p.script.order, f)
	case .Ident:
		hint := word_hint(t.text)
		if next := p.toks[min(p.pos + 1, len(p.toks) - 1)].kind; hint == "" && (next == .Assign || next == .Colon || next == .ColonAssign) { hint = fmt.tprintf("a variable is declared with var: var %s = ...", t.text) }
		fail(p, fmt.tprintf("'%s' cannot be here: %s", t.text, hint != "" ? hint : TOP_ONLY))
	case .Indent: wrong_indent(p)
	case:         fail(p, fmt.tprintf("%s cannot be here: %s", token_text(t.kind), TOP_ONLY))
	}
}
@(private) TOP_ONLY :: "outside the functions there are only extends, var, const, signal and func"

parse_var_decl :: proc(p: ^Parser) -> ^Var_Decl {
	kw := advance(p)
	d := new(Var_Decl)
	d.is_const = kw.kind == .KW_Const
	d.line = kw.line
	d.name, d.at = expect_name(p, "variable name")
	if match(p, .ColonAssign) {
		d.init = parse_expr(p)
	} else {
		if match(p, .Colon) { d.type_name = expect_ident(p, "type name"); d.type = type_from_name(d.type_name) }
		if match(p, .Assign) { d.init = parse_expr(p) }
	}
	if d.is_const && d.init == nil { fail(p, fmt.tprintf("the constant '%s' needs a value", d.name), d.line) }
	expect_end(p)
	return d
}

parse_func :: proc(p: ^Parser) -> ^Func_Decl {
	kw := advance(p)
	f := new(Func_Decl)
	f.line = kw.line
	f.script = p.script
	f.name, f.at = expect_name(p, "function name")
	expect(p, .LParen)
	for !check(p, .RParen) && p.err == "" {
		prm: Param
		prm.name, prm.at = expect_name(p, "parameter name")
		if match(p, .Colon) { prm.type_name = expect_ident(p, "type name"); prm.type = type_from_name(prm.type_name) }
		if match(p, .Assign) { prm.default = parse_expr(p) } else { f.required = len(f.params) + 1 }
		append(&f.params, prm)
		if !match(p, .Comma) { break }
	}
	expect(p, .RParen)
	if match(p, .Arrow) { f.ret_type = expect_ident(p, "return type"); f.ret = type_from_name(f.ret_type) }
	f.body = parse_block(p)
	return f
}

@(private) wrong_indent :: proc(p: ^Parser) { fail(p, fmt.tprintf("inconsistent indentation: this line goes further in than the one above, which does not open a block%s", mixed_indent(p.src))) }

@(private)
expect_colon :: proc(p: ^Parser) {
	if match(p, .Colon) { return }
	t := peek(p)
	why := ""
	#partial switch t.kind {
	case .Assign: why = ": to compare, write =="
	case .LBrace: why = ": a block begins with ':' and its lines go further in, without { }"
	case .Ident:  if t.text == "then" || t.text == "do" { why = fmt.tprintf(": write ':' instead of '%s'", t.text) }
	}
	fail(p, fmt.tprintf("expected ':', found %s%s", token_text(t.kind), why))
}

parse_block :: proc(p: ^Parser) -> (block: Block) {
	expect_colon(p)
	defer p.nesting -= 1
	if !deeper(p) { return }
	if !match(p, .Newline) {
		// single-line block: `if x: return 1`
		if s := parse_stmt(p); s != nil { append(&block, s) }
		return
	}
	if !match(p, .Indent) { fail(p, fmt.tprintf("expected indented lines after this ':'. If it has nothing to do yet, write pass in it%s", mixed_indent(p.src)), p.toks[max(p.pos - 1, 0)].line); return }
	for !check(p, .Dedent) && !check(p, .EOF) && p.err == "" {
		skip_newlines(p)
		if check(p, .Dedent) { break }
		if s := parse_stmt(p); s != nil { append(&block, s) }
	}
	match(p, .Dedent)
	return
}

parse_stmt :: proc(p: ^Parser) -> Stmt {
	t := peek(p)
	#partial switch t.kind {
	case .KW_Var, .KW_Const:
		return parse_var_decl(p)
	case .KW_If:
		advance(p)
		s := new(If_Stmt)
		s.line = t.line
		append(&s.conds, parse_expr(p))
		append(&s.blocks, parse_block(p))
		for check(p, .KW_Elif) && p.err == "" {
			advance(p)
			append(&s.conds, parse_expr(p))
			append(&s.blocks, parse_block(p))
		}
		if match(p, .KW_Else) {
			if check(p, .KW_If) { fail(p, "write 'elif' instead of 'else if'"); return nil }
			s.has_else = true
			s.else_ = parse_block(p)
		}
		return s
	case .KW_While:
		advance(p)
		s := new(While_Stmt)
		s.line = t.line
		s.cond = parse_expr(p)
		s.body = parse_block(p)
		return s
	case .KW_For:
		advance(p)
		s := new(For_Stmt)
		s.line = t.line
		s.var_name, s.at = expect_name(p, "loop variable")
		expect(p, .KW_In, "'in'")
		s.iter = parse_expr(p)
		s.body = parse_block(p)
		return s
	case .KW_Match:
		advance(p)
		s := new(Match_Stmt)
		s.line = t.line
		s.subject = parse_expr(p)
		expect_colon(p)
		expect(p, .Newline)
		expect(p, .Indent, "indented match body")
		for !check(p, .Dedent) && !check(p, .EOF) && p.err == "" {
			skip_newlines(p)
			if check(p, .Dedent) { break }
			arm: Match_Arm
			for p.err == "" { // 1, 2, 3:   several values for the same block
				if check(p, .Ident) && peek(p).text == "_" { advance(p); arm.any = true } else { append(&arm.patterns, parse_expr(p)) }
				if !match(p, .Comma) { break }
			}
			arm.block = parse_block(p)
			append(&s.arms, arm)
		}
		match(p, .Dedent)
		return s
	case .KW_Return:
		advance(p)
		s := new(Return_Stmt)
		s.line = t.line
		if !check(p, .Newline) { s.value = parse_expr(p) }
		expect_end(p)
		return s
	case .KW_Break:
		advance(p); expect(p, .Newline)
		s := new(Break_Stmt); s.line = t.line
		return s
	case .KW_Continue:
		advance(p); expect(p, .Newline)
		s := new(Continue_Stmt); s.line = t.line
		return s
	case .KW_Pass:
		advance(p); expect(p, .Newline)
		s := new(Pass_Stmt); s.line = t.line
		return s
	case .KW_Func: fail(p, "a function cannot be written inside another one"); return nil
	case .Indent:  wrong_indent(p); return nil
	}

	// expression or assignment
	e := parse_expr(p)
	if op := assign_operator(peek(p).kind); op != .EOF && p.err == "" {
		#partial switch _ in e {
		case ^Ident_Expr, ^Member, ^Index_Expr:
		case: fail(p, "only a variable, a property or an element of a list can be on the left of '='", t.line); return nil
		}
		advance(p)
		a := new(Assign)
		a.line = t.line
		a.target = e
		a.op = op
		a.value = parse_expr(p)
		expect_end(p)
		return a
	}
	s := new(Expr_Stmt)
	s.line = t.line
	s.expr = e
	expect_end(p, t.kind == .Ident ? t.text : "")
	if p.err == "" && !has_call(e) { fail(p, does_nothing(e), t.line) }
	return s
}

// Somebody meant something with it: `fire` without its parentheses, == instead of =.
@(private = "file")
does_nothing :: proc(e: Expr) -> string {
	#partial switch x in e {
	case ^Ident_Expr:
		if hint := word_hint(x.name); hint != "" { return hint }
		return fmt.tprintf("'%s' alone does nothing: to call it, write %s()", x.name, x.name)
	case ^Member: return fmt.tprintf("'%s' alone does nothing: to call it, write %s()", x.name, x.name)
	case ^Binary: if x.op == .Eq { return "this only compares, and does nothing with the answer: to give a value, write = once" }
	case ^Lit:    if _, is_text := x.value.(string); is_text { return "a text alone does nothing: comments begin with #" }
	}
	return "this works something out and does nothing with it: write return before it, or keep it in a variable"
}

@(private = "file")
has_call :: proc(e: Expr) -> bool {
	any_call :: proc(list: []Expr) -> bool { for e in list { if has_call(e) { return true } }; return false }
	switch x in e {
	case ^Lit, ^Ident_Expr, ^Self_Expr: return false
	case ^Unary:      return has_call(x.operand)
	case ^Binary:     return has_call(x.left) || has_call(x.right)
	case ^Compare:    return any_call(x.items[:])
	case ^Call:       return true
	case ^Member:     return has_call(x.object)
	case ^Index_Expr: return has_call(x.object) || has_call(x.index)
	case ^Array_Lit:  return any_call(x.items[:])
	case ^Dict_Lit:   return any_call(x.keys[:]) || any_call(x.values[:])
	case ^Ternary:    return has_call(x.cond) || has_call(x.then_) || has_call(x.else_)
	}
	return false
}

// What somebody who comes from another language may write where it means nothing, and how it is said here. "" = nothing is known of it.
@(private)
word_hint :: proc(word: string) -> string {
	switch word {
	case "let", "local", "auto", "dim", "int", "float", "bool", "str", "string", "String", "double", "char", "val", "mut": return "variables are written: var name = value"
	case "def", "function", "fn", "fun", "sub", "void", "proc", "public", "private", "protected", "static", "override", "virtual": return "functions are written: func name(a, b):"
	case "elseif", "elsif", "elif": return "write elif, in line with its if"
	case "switch", "case", "default", "when", "select": return "to choose between several values, write match x: and inside, in a line for each, 1: or 2, 3: or _: for the rest"
	case "foreach", "repeat", "loop", "until", "do", "forever": return "loops are written: for x in list:, for i in 10: or while a < b:"
	case "try", "except", "catch", "finally", "raise", "throw": return "there is nothing to catch: what goes wrong is told, and the game goes on"
	case "await", "yield", "async": return "a function cannot stop and wait: connect the signal to another function, or use Flux.new().wait(2).call(self.name)"
	case "import", "include", "using", "require", "class", "class_name", "namespace", "package", "struct", "interface": return "each file is one class. The others are used through their scenes: Game.instantiate(\"enemy.nscn\")"
	case "enum": return "write each one: const WALK = 0. Or use texts, \"walk\""
	case "new": return "a node is made with Node2D.new(), and a whole scene with Game.instantiate(\"enemy.nscn\")"
	case "delete", "del", "destroy": return "a node goes away with node.queue_free(), and what is in a list with list.erase(x)"
	case "global", "nonlocal": return "the variables written outside the functions are already seen from all of them"
	case "end", "endif", "begin", "then", "fi", "done": return "a block begins with ':' and ends where its indentation does"
	case "echo", "puts", "printf", "println", "console", "Debug": return "to write something: print(\"text\", x)"
	case "onready": return "write @ready var x = $Child"
	case "export":  return "write @export var speed = 5.0"
	case "None", "nil", "NULL", "undefined", "nullptr": return "write null"
	case "True":    return "write true"
	case "False":   return "write false"
	case "this":    return "write self"
	case "elapsed", "Time", "OS": return "the seconds since the game began are Game.time"
	case "Vector2", "Vector2i", "vec2": return "write Vec2"
	case "Vector3", "Vector3i", "vec3": return "write Vec3"
	case "get_tree", "SceneTree": return "the game is called Game: Game.change_scene(\"menu.nscn\"), Game.paused, Game.quit()"
	case "preload", "load", "instance", "Instantiate", "PackedScene": return "a scene is brought with Game.instantiate(\"enemy.nscn\"), and a picture is only its path: texture = \"hero.png\""
	case "Timer", "sleep", "delay": return "to do something later: Flux.new().wait(2).call(self.name)"
	case "GetComponent": return "a node is taken with $Child or get_node(\"path\")"
	}
	return ""
}

// += gives .Plus and so on; .Assign = nothing to work out first; .EOF = not an assignment.
@(private)
assign_operator :: proc(k: Token_Kind) -> Token_Kind {
	#partial switch k {
	case .Assign:        return .Assign
	case .PlusAssign:    return .Plus
	case .MinusAssign:   return .Minus
	case .StarAssign:    return .Star
	case .SlashAssign:   return .Slash
	case .PercentAssign: return .Percent
	}
	return .EOF
}

// ---------- expressions ----------

parse_expr :: proc(p: ^Parser) -> Expr {
	defer p.nesting -= 1
	if !deeper(p) { return nil }
	e := parse_operators(p, 1)
	if check(p, .KW_If) { // value if cond else other
		t := new(Ternary)
		t.line = advance(p).line
		t.then_ = e
		t.cond = parse_operators(p, 1)
		expect(p, .KW_Else, "'else'")
		t.else_ = parse_expr(p)
		return t
	}
	return e
}

// How tight each operator binds; `not` is 3 and goes in front.
@(private) binds :: proc(k: Token_Kind) -> int {
	#partial switch k {
	case .KW_Or:  return 1
	case .KW_And: return 2
	case .Eq, .Neq, .Lt, .Le, .Gt, .Ge, .KW_In: return COMPARES
	case .Plus, .Minus: return 5
	case .Star, .Slash, .Percent: return 6
	}
	return 0
}
@(private) COMPARES :: 4

@(private)
parse_operators :: proc(p: ^Parser, least: int) -> Expr {
	left: Expr
	if check(p, .KW_Not) && least <= 3 {
		defer p.nesting -= 1
		if !deeper(p) { return nil }
		line := advance(p).line
		u := new(Unary)
		u^ = {op = .KW_Not, operand = parse_operators(p, 3), line = line}
		left = u
	} else {
		left = parse_unary(p)
	}
	compared: ^Binary // the last thing made was this comparison: one more makes a chain, a < b < c
	chain: ^Compare
	for n := 0; p.err == ""; n += 1 {
		k := peek(p).kind
		negated := k == .KW_Not && peek(p, 1).kind == .KW_In // x not in list
		if negated { k = .KW_In }
		if binds(k) == 0 || binds(k) < least { break }
		if n >= MAX_CHAIN { fail(p, "this expression is too long: split it in several lines"); break }
		line := advance(p).line
		if negated { advance(p) }
		right := parse_operators(p, binds(k) + 1)
		if binds(k) == COMPARES && !negated && (compared != nil || chain != nil) {
			if chain == nil {
				chain = new(Compare)
				chain.line = compared.line
				append(&chain.items, compared.left, compared.right)
				append(&chain.ops, compared.op)
				left = chain
			}
			append(&chain.items, right)
			append(&chain.ops, k)
			continue
		}
		b := new(Binary)
		b^ = {op = k, left = left, right = right, line = line}
		left = b
		compared, chain = nil, nil
		if negated {
			u := new(Unary)
			u^ = {op = .KW_Not, operand = b, line = line}
			left = u
		} else if binds(k) == COMPARES { compared = b }
	}
	return left
}

parse_unary :: proc(p: ^Parser) -> Expr {
	if !check(p, .Minus) && !check(p, .Plus) { return parse_power(p) }
	defer p.nesting -= 1
	if !deeper(p) { return nil }
	t := advance(p)
	operand := parse_unary(p)
	if t.kind == .Plus { return operand }
	if lit, ok := operand.(^Lit); ok { // -5 is a number like any other
		#partial switch v in lit.value {
		case i64: lit.value = -v; return lit
		case f64: lit.value = -v; return lit
		}
	}
	u := new(Unary)
	u^ = {op = .Minus, operand = operand, line = t.line}
	return u
}

parse_power :: proc(p: ^Parser) -> Expr {
	base := parse_postfix(p)
	if !check(p, .StarStar) { return base }
	b := new(Binary)
	b^ = {op = .StarStar, left = base, line = advance(p).line}
	b.right = parse_unary(p) // 2 ** 3 ** 2 = 2 ** (3 ** 2)
	return b
}

parse_postfix :: proc(p: ^Parser) -> Expr {
	e := parse_primary(p)
	for n := 0; p.err == ""; n += 1 {
		if n >= MAX_CHAIN { fail(p, "this expression is too long: split it in several lines"); break }
		#partial switch peek(p).kind {
		case .LParen:
			c := new(Call)
			c.line = advance(p).line
			c.callee = e
			for !check(p, .RParen) && p.err == "" {
				append(&c.args, parse_expr(p))
				if !match(p, .Comma) { break }
			}
			expect(p, .RParen)
			e = c
			continue
		case .Dot:
			m := new(Member)
			m.line = advance(p).line
			m.object = e
			m.name, m.at = expect_name(p, "member name")
			e = m
			continue
		case .LBracket:
			ix := new(Index_Expr)
			ix.line = advance(p).line
			ix.object = e
			ix.index = parse_expr(p)
			expect(p, .RBracket)
			e = ix
			continue
		}
		break
	}
	return e
}

parse_primary :: proc(p: ^Parser) -> Expr {
	literal :: proc(v: Value, line: int) -> Expr { l := new(Lit); l^ = {value = v, line = line}; return l }
	t := advance(p)
	#partial switch t.kind {
	case .Int:      return literal(t.i, t.line)
	case .Float:    return literal(t.f, t.line)
	case .String:   return literal(t.text, t.line)
	case .KW_True:  return literal(true, t.line)
	case .KW_False: return literal(false, t.line)
	case .KW_Null:  return literal(nil, t.line)
	case .KW_Self:  s := new(Self_Expr); s.line = t.line; return s
	case .Ident:    i := new(Ident_Expr); i.name, i.line, i.at = t.text, t.line, t.at; return i
	case .Dollar: // $Child, $Child/Sub, $"path with spaces", $../Sibling  ==  get_node("...")
		sb := strings.builder_make()
		for p.err == "" {
			k := peek(p)
			if k.kind == .Ident || k.kind == .String { strings.write_string(&sb, k.text); advance(p) } else if k.kind == .Dot && peek(p, 1).kind == .Dot { strings.write_string(&sb, ".."); advance(p); advance(p) } else { break }
			nk := peek(p).kind
			nn := peek(p, 1).kind
			if nk == .Slash && (nn == .Ident || nn == .String || nn == .Dot) { strings.write_byte(&sb, '/'); advance(p) } else { break }
		}
		if strings.builder_len(sb) == 0 { fail(p, "expected a node name after '$'", t.line); return nil }
		callee := new(Ident_Expr)
		callee.name, callee.line = "get_node", t.line
		c := new(Call)
		c.callee, c.line = callee, t.line
		append(&c.args, literal(strings.to_string(sb), t.line))
		return c
	case .LParen:
		e := parse_expr(p)
		expect(p, .RParen)
		return e
	case .LBracket:
		a := new(Array_Lit)
		a.line = t.line
		for !check(p, .RBracket) && p.err == "" {
			append(&a.items, parse_expr(p))
			if !match(p, .Comma) { break }
		}
		expect(p, .RBracket)
		return a
	case .LBrace:
		d := new(Dict_Lit)
		d.line = t.line
		for !check(p, .RBrace) && p.err == "" {
			append(&d.keys, parse_expr(p))
			expect(p, .Colon)
			append(&d.values, parse_expr(p))
			if !match(p, .Comma) { break }
		}
		expect(p, .RBrace)
		return d
	}
	fail(p, fmt.tprintf("expected a value, found %s", token_text(t.kind)), t.line)
	return nil
}
