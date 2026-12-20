package kscript

import "core:fmt"
import "core:strings"

Parser :: struct {
	toks: []Token,
	pos:  int,
	err:  string,
	script: ^Script,
}

parse_script :: proc(src: string, path: string) -> (script: ^Script, err: string) {
	toks, lerr, lok := tokenize(src)
	if !lok { return nil, lerr }
	p := Parser{toks = toks[:]}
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
	return script, ""
}

@(private) peek :: proc(p: ^Parser, off := 0) -> Token {
	i := min(p.pos + off, len(p.toks) - 1)
	return p.toks[i]
}
@(private) advance :: proc(p: ^Parser) -> Token {
	t := p.toks[p.pos]
	if p.pos < len(p.toks) - 1 { p.pos += 1 }
	return t
}
@(private) check :: proc(p: ^Parser, k: Token_Kind) -> bool { return peek(p).kind == k }
@(private) match :: proc(p: ^Parser, k: Token_Kind) -> bool {
	if check(p, k) { advance(p); return true }
	return false
}
@(private) fail :: proc(p: ^Parser, msg: string) {
	if p.err == "" { p.err = fmt.aprintf("%s:%d: %s", p.script.path, peek(p).line, msg) }
}
@(private) expect :: proc(p: ^Parser, k: Token_Kind, what: string) -> Token {
	if check(p, k) { return advance(p) }
	fail(p, fmt.tprintf("expected %s, found %v", what, peek(p).kind))
	return peek(p)
}
@(private) skip_newlines :: proc(p: ^Parser) { for check(p, .Newline) { advance(p) } }

@(private) expect_ident :: proc(p: ^Parser, what: string) -> string {
	t := expect(p, .Ident, what)
	return t.text
}

parse_top_level :: proc(p: ^Parser) {
	t := peek(p)
	#partial switch t.kind {
	case .KW_Extends:
		advance(p)
		p.script.extends = expect_ident(p, "class name")
		expect(p, .Newline, "end of line")
	case .KW_Signal:
		advance(p)
		sd := Signal_Decl{name = expect_ident(p, "signal name")}
		if match(p, .LParen) {
			for !check(p, .RParen) && p.err == "" {
				append(&sd.params, expect_ident(p, "parameter"))
				if !match(p, .Comma) { break }
			}
			expect(p, .RParen, "')'")
		}
		append(&p.script.signals, sd)
		expect(p, .Newline, "end of line")
	case .KW_Var, .KW_Const:
		d := parse_var_decl(p)
		if d != nil { append(&p.script.members, d) }
	case .At: // annotations: @ready var x = $Child   /   @export var speed: float = 5.0
		deferred, exported := false, false
		for check(p, .At) && p.err == "" {
			advance(p)
			name := expect_ident(p, "annotation name")
			switch name {
			case "ready":  deferred = true
			case "export": exported = true
			case: fail(p, fmt.tprintf("unknown annotation @%s (known: @ready, @export)", name))
			}
			skip_newlines(p)
		}
		if p.err == "" && check(p, .KW_Var) {
			d := parse_var_decl(p)
			if d != nil { d.deferred, d.exported = deferred, exported; append(&p.script.members, d) }
		} else if p.err == "" { fail(p, "an annotation must be followed by 'var'"); advance(p) }
	case .KW_Func:
		f := parse_func(p)
		if f != nil { p.script.funcs[f.name] = f }
	case:
		fail(p, fmt.tprintf("unexpected %v at top level", t.kind))
		advance(p)
	}
}

parse_var_decl :: proc(p: ^Parser) -> ^Var_Decl {
	kw := advance(p)
	d := new(Var_Decl)
	d.is_const = kw.kind == .KW_Const
	d.line = kw.line
	d.name = expect_ident(p, "variable name")
	if match(p, .ColonAssign) {
		d.init = parse_expr(p)
	} else {
		if match(p, .Colon) { d.type_name = expect_ident(p, "type name") }
		if match(p, .Assign) { d.init = parse_expr(p) }
	}
	expect(p, .Newline, "end of line")
	return d
}

parse_func :: proc(p: ^Parser) -> ^Func_Decl {
	kw := advance(p)
	f := new(Func_Decl)
	f.line = kw.line
	f.name = expect_ident(p, "function name")
	expect(p, .LParen, "'('")
	for !check(p, .RParen) && p.err == "" {
		prm := Param{name = expect_ident(p, "parameter name")}
		if match(p, .Colon) { prm.type_name = expect_ident(p, "type name") }
		if match(p, .Assign) { prm.default = parse_expr(p) }
		append(&f.params, prm)
		if !match(p, .Comma) { break }
	}
	expect(p, .RParen, "')'")
	if match(p, .Arrow) { f.ret_type = expect_ident(p, "return type") }
	f.body = parse_block(p)
	return f
}

parse_block :: proc(p: ^Parser) -> Block {
	expect(p, .Colon, "':'")
	block: Block
	if !match(p, .Newline) {
		// single-line block: `if x: return 1`
		if s := parse_stmt(p); s != nil { append(&block, s) }
		return block
	}
	expect(p, .Indent, "indented block")
	for !check(p, .Dedent) && !check(p, .EOF) && p.err == "" {
		skip_newlines(p)
		if check(p, .Dedent) { break }
		if s := parse_stmt(p); s != nil { append(&block, s) }
	}
	match(p, .Dedent)
	return block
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
		for check(p, .KW_Elif) {
			advance(p)
			append(&s.conds, parse_expr(p))
			append(&s.blocks, parse_block(p))
		}
		if match(p, .KW_Else) {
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
		s.var_name = expect_ident(p, "loop variable")
		expect(p, .KW_In, "'in'")
		s.iter = parse_expr(p)
		s.body = parse_block(p)
		return s
	case .KW_Match:
		advance(p)
		s := new(Match_Stmt)
		s.line = t.line
		s.subject = parse_expr(p)
		expect(p, .Colon, "':'")
		expect(p, .Newline, "newline")
		expect(p, .Indent, "indented match body")
		for !check(p, .Dedent) && !check(p, .EOF) && p.err == "" {
			skip_newlines(p)
			if check(p, .Dedent) { break }
			if check(p, .Ident) && peek(p).text == "_" {
				advance(p)
				append(&s.patterns, nil)
			} else {
				append(&s.patterns, parse_expr(p))
			}
			append(&s.blocks, parse_block(p))
		}
		match(p, .Dedent)
		return s
	case .KW_Return:
		advance(p)
		s := new(Return_Stmt)
		s.line = t.line
		if !check(p, .Newline) { s.value = parse_expr(p) }
		expect(p, .Newline, "end of line")
		return s
	case .KW_Break:
		advance(p); expect(p, .Newline, "end of line")
		s := new(Break_Stmt); s.line = t.line
		return s
	case .KW_Continue:
		advance(p); expect(p, .Newline, "end of line")
		s := new(Continue_Stmt); s.line = t.line
		return s
	case .KW_Pass:
		advance(p); expect(p, .Newline, "end of line")
		s := new(Pass_Stmt); s.line = t.line
		return s
	}

	// expression or assignment
	e := parse_expr(p)
	#partial switch peek(p).kind {
	case .Assign, .PlusAssign, .MinusAssign, .StarAssign, .SlashAssign, .PercentAssign:
		op := advance(p).kind
		a := new(Assign)
		a.line = t.line
		a.target = e
		a.op = op
		a.value = parse_expr(p)
		expect(p, .Newline, "end of line")
		return a
	}
	s := new(Expr_Stmt)
	s.line = t.line
	s.expr = e
	expect(p, .Newline, "end of line")
	return s
}

// ---------- expressions ----------

parse_expr :: proc(p: ^Parser) -> Expr {
	e := parse_or(p)
	if check(p, .KW_If) { // ternary: value if cond else other
		line := advance(p).line
		cond := parse_or(p)
		expect(p, .KW_Else, "'else'")
		other := parse_expr(p)
		t := new(Ternary)
		t^ = {cond = cond, then_ = e, else_ = other, line = line}
		return t
	}
	return e
}

@(private) bin :: proc(op: Token_Kind, l, r: Expr, line: int) -> Expr {
	b := new(Binary)
	b^ = {op = op, left = l, right = r, line = line}
	return b
}

parse_or :: proc(p: ^Parser) -> Expr {
	l := parse_and(p)
	for check(p, .KW_Or) { line := advance(p).line; l = bin(.KW_Or, l, parse_and(p), line) }
	return l
}
parse_and :: proc(p: ^Parser) -> Expr {
	l := parse_not(p)
	for check(p, .KW_And) { line := advance(p).line; l = bin(.KW_And, l, parse_not(p), line) }
	return l
}
parse_not :: proc(p: ^Parser) -> Expr {
	if check(p, .KW_Not) {
		line := advance(p).line
		u := new(Unary)
		u^ = {op = .KW_Not, operand = parse_not(p), line = line}
		return u
	}
	return parse_cmp(p)
}
parse_cmp :: proc(p: ^Parser) -> Expr {
	l := parse_add(p)
	for {
		#partial switch peek(p).kind {
		case .Eq, .Neq, .Lt, .Le, .Gt, .Ge, .KW_In:
			t := advance(p)
			l = bin(t.kind, l, parse_add(p), t.line)
			continue
		}
		break
	}
	return l
}
parse_add :: proc(p: ^Parser) -> Expr {
	l := parse_mul(p)
	for check(p, .Plus) || check(p, .Minus) {
		t := advance(p)
		l = bin(t.kind, l, parse_mul(p), t.line)
	}
	return l
}
parse_mul :: proc(p: ^Parser) -> Expr {
	l := parse_unary(p)
	for check(p, .Star) || check(p, .Slash) || check(p, .Percent) {
		t := advance(p)
		l = bin(t.kind, l, parse_unary(p), t.line)
	}
	return l
}
parse_unary :: proc(p: ^Parser) -> Expr {
	if check(p, .Minus) {
		line := advance(p).line
		u := new(Unary)
		u^ = {op = .Minus, operand = parse_unary(p), line = line}
		return u
	}
	return parse_pow(p)
}
parse_pow :: proc(p: ^Parser) -> Expr {
	l := parse_postfix(p)
	if check(p, .StarStar) {
		t := advance(p)
		return bin(.StarStar, l, parse_unary(p), t.line) // right-assoc
	}
	return l
}

parse_postfix :: proc(p: ^Parser) -> Expr {
	e := parse_primary(p)
	for p.err == "" {
		#partial switch peek(p).kind {
		case .LParen:
			line := advance(p).line
			c := new(Call)
			c.callee = e
			c.line = line
			for !check(p, .RParen) && p.err == "" {
				append(&c.args, parse_expr(p))
				if !match(p, .Comma) { break }
			}
			expect(p, .RParen, "')'")
			e = c
			continue
		case .Dot:
			line := advance(p).line
			m := new(Member)
			m^ = {object = e, name = expect_ident(p, "member name"), line = line}
			e = m
			continue
		case .LBracket:
			line := advance(p).line
			ix := new(Index_Expr)
			ix^ = {object = e, index = parse_expr(p), line = line}
			expect(p, .RBracket, "']'")
			e = ix
			continue
		}
		break
	}
	return e
}

parse_primary :: proc(p: ^Parser) -> Expr {
	t := advance(p)
	#partial switch t.kind {
	case .Int:    l := new(Lit); l^ = {value = t.i, line = t.line}; return l
	case .Float:  l := new(Lit); l^ = {value = t.f, line = t.line}; return l
	case .String: l := new(Lit); l^ = {value = t.text, line = t.line}; return l
	case .KW_True:  l := new(Lit); l^ = {value = true, line = t.line}; return l
	case .KW_False: l := new(Lit); l^ = {value = false, line = t.line}; return l
	case .KW_Null:  l := new(Lit); l^ = {value = nil, line = t.line}; return l
	case .KW_Self:  s := new(Self_Expr); s.line = t.line; return s
	case .Ident:    i := new(Ident_Expr); i^ = {name = t.text, line = t.line}; return i
	case .Dollar: // $Child, $Child/Sub, $"path with spaces", $../Sibling  ==  get_node("...")
		sb := strings.builder_make()
		for p.err == "" {
			k := peek(p)
			if k.kind == .Ident || k.kind == .String { strings.write_string(&sb, k.text); advance(p) } else if k.kind == .Dot && peek(p, 1).kind == .Dot { strings.write_string(&sb, ".."); advance(p); advance(p) } else { break }
			nk := peek(p).kind
			nn := peek(p, 1).kind
			if nk == .Slash && (nn == .Ident || nn == .String || nn == .Dot) { strings.write_byte(&sb, '/'); advance(p) } else { break }
		}
		if strings.builder_len(sb) == 0 { fail(p, "expected a node name after '$'"); return nil }
		callee := new(Ident_Expr); callee^ = {name = "get_node", line = t.line}
		lit := new(Lit); lit^ = {value = strings.to_string(sb), line = t.line}
		c := new(Call); c.callee = callee; c.line = t.line
		append(&c.args, lit)
		return c
	case .LParen:
		e := parse_expr(p)
		expect(p, .RParen, "')'")
		return e
	case .LBracket:
		a := new(Array_Lit)
		a.line = t.line
		for !check(p, .RBracket) && p.err == "" {
			append(&a.items, parse_expr(p))
			if !match(p, .Comma) { break }
		}
		expect(p, .RBracket, "']'")
		return a
	case .LBrace:
		d := new(Dict_Lit)
		d.line = t.line
		for !check(p, .RBrace) && p.err == "" {
			append(&d.keys, parse_expr(p))
			expect(p, .Colon, "':'")
			append(&d.values, parse_expr(p))
			if !match(p, .Comma) { break }
		}
		expect(p, .RBrace, "'}'")
		return d
	}
	fail(p, fmt.tprintf("unexpected token %v in expression", t.kind))
	return nil
}
