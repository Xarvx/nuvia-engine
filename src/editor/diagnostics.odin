package editor

import "core:fmt"
import "base:runtime"
import "core:mem/virtual"
import "core:strings"
import "../engine"
import ks "../kscript"

// Live diagnostics for the script editor. Runs a few seconds after the user stops typing (see draw_code):
//  1. the real parser (syntax errors), with the message translated into plain words + a suggested fix;
//  2. a light static pass over the AST (unknown names, wrong argument counts, constant reassignment, dead code,
//     `while true` without break, integer division of literals). Approximate by design: warnings, never blocking.

Severity :: enum { Error, Warning, Info }

Diag :: struct {
	line:     int, // 0-based
	col0:     int, // byte columns of the underline (col1 == col0 -> whole line)
	col1:     int,
	sev:      Severity,
	msg:      string,
	hint:     string,
}

DIAG_DELAY_MS :: 2000 // quiet time after the last keystroke before the checks run

diag_free :: proc(list: ^[dynamic]Diag) {
	for d in list { delete(d.msg); delete(d.hint) }
	clear(list)
}

// ---------------- helpers ----------------

tok_name :: proc(s: string) -> string {
	switch s {
	case "Newline": return "the end of the line"
	case "EOF":     return "the end of the file"
	case "Indent":  return "extra indentation"
	case "Dedent":  return "less indentation"
	case "Ident":   return "a name"
	case "Int", "Float": return "a number"
	case "String":  return "a text"
	case "Colon":   return "':'"
	case "Comma":   return "','"
	case "Assign":  return "'='"
	case "LParen":  return "'('"
	case "RParen":  return "')'"
	case "LBracket": return "'['"
	case "RBracket": return "']'"
	case "RBrace":  return "'}'"
	case "Dot":     return "'.'"
	case "Arrow":   return "'->'"
	}
	if strings.has_prefix(s, "KW_") { return fmt.tprintf("the keyword '%s'", strings.to_lower(s[3:], context.temp_allocator)) }
	return s
}

// "…: expected X, found Y" -> (plain message, suggestion)
friendly_parse_error :: proc(raw: string) -> (msg, hint: string) {
	// strip "file:line: " / "line N: "
	text := raw
	if i := strings.index(text, ": "); i >= 0 {
		rest := text[i + 2:]
		if j := strings.index(rest, ": "); j >= 0 && strings.contains(text[:i], ".ks") { rest = rest[j + 2:] }
		text = rest
	}
	if text == "" { text = raw }
	switch {
	case strings.has_prefix(text, "expected ") && strings.contains(text, ", found "):
		k := strings.index(text, ", found ")
		what, found := text[9:k], text[k + 8:]
		fname := tok_name(found)
		switch what {
		case "':'":
			if found == "Assign" {
				return strings.clone("'=' assigns a value; it can't be used to compare"),
				       strings.clone("In a condition use '==' (for example: if hp == 3:), or '!=' for not equal.")
			}
			return fmt.aprintf("A ':' is missing here (found %s)", fname),
			       strings.clone("Lines that open a block (if, elif, else, for, while, func, match) must end with ':'.")
		case "')'":
			return fmt.aprintf("Missing ')' (found %s)", fname),
			       strings.clone("Close the parenthesis you opened, or check that the commas between arguments are in place.")
		case "']'":
			return fmt.aprintf("Missing ']' (found %s)", fname), strings.clone("Close the bracket of the array / index.")
		case "'}'":
			return fmt.aprintf("Missing '}' (found %s)", fname), strings.clone("Close the dictionary with '}' and separate entries with commas.")
		case "'('":
			return fmt.aprintf("Expected '(' (found %s)", fname), strings.clone("Function declarations and calls need parentheses: func name(args):")
		case "indented block", "indented match body":
			return strings.clone("The block after this line is missing or not indented"),
			       strings.clone("Indent the next line by 4 spaces, or write 'pass' if the block should do nothing yet.")
		case "end of line", "newline":
			return fmt.aprintf("Unexpected %s after a complete statement", fname),
			       strings.clone("Write one statement per line. A missing operator, comma or ':' before this point is the usual cause.")
		case "'in'":
			return fmt.aprintf("Expected 'in' (found %s)", fname), strings.clone("A for loop reads: for item in collection:")
		case "'else'":
			return fmt.aprintf("Expected 'else' (found %s)", fname), strings.clone("A ternary is written: a if condition else b")
		}
		return fmt.aprintf("Expected %s but found %s", what, fname), strings.clone("Check the syntax of this line against docs/KSCRIPT.md.")
	case strings.contains(text, "in expression"):
		tk := ""
		if strings.has_prefix(text, "unexpected token ") { tk = text[17:strings.index(text, " in expression")] }
		switch tk {
		case "Assign":
			return strings.clone("'=' can't be used inside an expression"), strings.clone("To compare values use '=='. '=' only assigns, as its own statement.")
		case "Newline", "EOF":
			return strings.clone("The expression is incomplete: the line ends too early"),
			       strings.clone("An operand is missing after the last operator or comma.")
		case "RParen", "RBracket", "RBrace", "Comma":
			return fmt.aprintf("A value is missing before %s", tok_name(tk)), strings.clone("Add the missing value, or remove the extra separator.")
		}
		return fmt.aprintf("Unexpected %s in an expression", tok_name(tk)), strings.clone("A value, a name or '(' was expected here.")
	case strings.contains(text, "at top level"):
		return strings.clone("This statement can't be at the top of the script"),
		       strings.clone("Only extends, var, const, signal and func go at the top level. Move the statement inside a function such as _ready().")
	case strings.contains(text, "inconsistent indentation"):
		return strings.clone("The indentation doesn't match any open block"),
		       strings.clone("Use 4 spaces per level and don't mix tabs and spaces; this line should line up with an earlier one.")
	case strings.contains(text, "unterminated string"):
		return strings.clone("The text is missing its closing quote"), strings.clone("Add the matching \" (or ') at the end of the text.")
	case strings.contains(text, "unexpected character"):
		return strings.clone(text), strings.clone("Remove the character, or put it inside quotes if it is meant to be text.")
	}
	return strings.clone(text), strings.clone("Check the syntax near this line.")
}

levenshtein :: proc(a, b: string) -> int {
	if abs(len(a) - len(b)) > 3 { return 99 }
	prev := make([]int, len(b) + 1, context.temp_allocator)
	cur := make([]int, len(b) + 1, context.temp_allocator)
	for j in 0 ..= len(b) { prev[j] = j }
	for i in 1 ..= len(a) {
		cur[0] = i
		for j in 1 ..= len(b) {
			cost := a[i - 1] == b[j - 1] ? 0 : 1
			cur[j] = min(min(prev[j] + 1, cur[j - 1] + 1), prev[j - 1] + cost)
		}
		prev, cur = cur, prev
	}
	return prev[len(b)]
}

// ---------------- the static pass ----------------

Checker :: struct {
	script:  ^ks.Script,
	kind:    engine.Node_Kind,
	lines:   []string,
	out:     ^[dynamic]Diag,
	members: map[string]bool,
	consts:  map[string]bool,
	locals:  [dynamic]map[string]bool,
	probe:   engine.Node,
}

node_has_prop :: proc(c: ^Checker, name: string) -> bool {
	// Reading a property can create script objects (arrays, signals) that the GC links into its global list, so they
	// must NOT live in the checker's arena (it is destroyed right after; the dangling GC entries crashed the editor).
	context.allocator = runtime.heap_allocator()
	_, ok := engine.node_get_prop(&c.probe.native, name)
	if ok { return true }
	// methods / signals of the node classes live in the doc table
	return doc_known_name(name)
}

is_local :: proc(c: ^Checker, name: string) -> bool {
	for i := len(c.locals) - 1; i >= 0; i -= 1 { if c.locals[i][name] { return true } }
	return false
}

name_known :: proc(c: ^Checker, name: string) -> bool {
	if is_local(c, name) || c.members[name] { return true }
	if name in c.script.funcs { return true }
	for s in c.script.signals { if s.name == name { return true } }
	if name in engine.g.interp.globals { return true }
	if name == "_" || name == "Tween" { return true }
	return node_has_prop(c, name)
}

add_diag :: proc(c: ^Checker, line: int, name: string, sev: Severity, msg, hint: string) {
	d := Diag{line = line - 1, sev = sev, msg = msg, hint = hint}
	if line >= 1 && line <= len(c.lines) {
		src := c.lines[line - 1]
		if name != "" {
			// first whole-word occurrence of the name on that line
			from := 0
			for from < len(src) {
				i := strings.index(src[from:], name)
				if i < 0 { break }
				i += from
				before_ok := i == 0 || !is_ident_char(src[i - 1])
				after_ok := i + len(name) >= len(src) || !is_ident_char(src[i + len(name)])
				if before_ok && after_ok { d.col0, d.col1 = i, i + len(name); break }
				from = i + 1
			}
		}
	}
	append(c.out, d)
}

suggest :: proc(c: ^Checker, name: string) -> string {
	best, best_d := "", 3
	consider :: proc(cand, name: string, best: ^string, best_d: ^int) {
		if cand == name || cand == "" { return }
		d := levenshtein(cand, name)
		if d < best_d^ { best^, best_d^ = cand, d }
	}
	for k in c.members { consider(k, name, &best, &best_d) }
	for k in c.script.funcs { consider(k, name, &best, &best_d) }
	for i := len(c.locals) - 1; i >= 0; i -= 1 { for k in c.locals[i] { consider(k, name, &best, &best_d) } }
	for k in engine.g.interp.globals { consider(k, name, &best, &best_d) }
	for e in doc_all() { if !strings.contains(e.name, ".") && !strings.contains(e.name, "(") { consider(e.name, name, &best, &best_d) } }
	return best
}

unknown_name :: proc(c: ^Checker, name: string, line: int, is_call: bool) {
	if name_known(c, name) { return }
	s := suggest(c, name)
	what := is_call ? "function" : "name"
	hint: string
	if s != "" {
		hint = fmt.aprintf("Did you mean '%s'? Otherwise declare it first (var %s = ...).", s, name)
	} else if is_call {
		hint = fmt.aprintf("Define it with 'func %s():' in this script, or check the spelling.", name)
	} else {
		hint = fmt.aprintf("Declare it first with 'var %s = ...', or check the spelling.", name)
	}
	add_diag(c, line, name, .Warning, fmt.aprintf("Unknown %s '%s'", what, name), hint)
}

check_expr :: proc(c: ^Checker, e: ks.Expr) {
	switch x in e {
	case ^ks.Lit, ^ks.Self_Expr:
	case ^ks.Ident_Expr: unknown_name(c, x.name, x.line, false)
	case ^ks.Unary: check_expr(c, x.operand)
	case ^ks.Binary:
		if x.op == .Slash {
			l, lok := x.left.(^ks.Lit)
			r, rok := x.right.(^ks.Lit)
			if lok && rok {
				_, li := l.value.(i64)
				_, ri := r.value.(i64)
				if li && ri { add_diag(c, x.line, "", .Info, strings.clone("Integer division: both numbers are ints, the result is truncated"), strings.clone("Use 3.0 / 2 (or float(a) / b) if you want the decimal result.")) }
			}
		}
		check_expr(c, x.left); check_expr(c, x.right)
	case ^ks.Call:
		if id, ok := x.callee.(^ks.Ident_Expr); ok {
			if fn, isfn := c.script.funcs[id.name]; isfn {
				required := 0
				for p in fn.params { if p.default == nil { required += 1 } }
				n := len(x.args)
				if n > len(fn.params) || n < required {
					want := required == len(fn.params) ? fmt.tprintf("%d", required) : fmt.tprintf("%d to %d", required, len(fn.params))
					add_diag(c, x.line, id.name, .Error, fmt.aprintf("'%s' takes %s argument(s) but %d were given", id.name, want, n),
						fmt.aprintf("Call it as %s(%s).", id.name, params_text(fn)))
				}
			} else {
				unknown_name(c, id.name, x.line, true)
			}
		} else {
			check_expr(c, x.callee)
		}
		for a in x.args { check_expr(c, a) }
	case ^ks.Member: check_expr(c, x.object)
	case ^ks.Index_Expr: check_expr(c, x.object); check_expr(c, x.index)
	case ^ks.Array_Lit: for i in x.items { check_expr(c, i) }
	case ^ks.Dict_Lit: for k in x.keys { check_expr(c, k) }; for v in x.values { check_expr(c, v) }
	case ^ks.Ternary: check_expr(c, x.cond); check_expr(c, x.then_); check_expr(c, x.else_)
	}
}

params_text :: proc(fn: ^ks.Func_Decl) -> string {
	sb := strings.builder_make(context.temp_allocator)
	for p, i in fn.params {
		if i > 0 { strings.write_string(&sb, ", ") }
		strings.write_string(&sb, p.name)
		if p.default != nil { strings.write_string(&sb, " = ...") }
	}
	return strings.to_string(sb)
}

block_has_break :: proc(b: ks.Block) -> bool {
	for s in b {
		#partial switch x in s {
		case ^ks.Break_Stmt, ^ks.Return_Stmt: return true
		case ^ks.If_Stmt:
			for blk in x.blocks { if block_has_break(blk) { return true } }
			if block_has_break(x.else_) { return true }
		case ^ks.Match_Stmt:
			for blk in x.blocks { if block_has_break(blk) { return true } }
		}
	}
	return false
}

stmt_line :: proc(s: ks.Stmt) -> int {
	switch x in s {
	case ^ks.Var_Decl: return x.line
	case ^ks.Assign: return x.line
	case ^ks.Expr_Stmt: return x.line
	case ^ks.If_Stmt: return x.line
	case ^ks.While_Stmt: return x.line
	case ^ks.For_Stmt: return x.line
	case ^ks.Return_Stmt: return x.line
	case ^ks.Break_Stmt: return x.line
	case ^ks.Continue_Stmt: return x.line
	case ^ks.Pass_Stmt: return x.line
	case ^ks.Match_Stmt: return x.line
	}
	return 0
}

check_block :: proc(c: ^Checker, b: ks.Block) {
	append(&c.locals, make(map[string]bool, context.temp_allocator))
	defer pop(&c.locals)
	ended := false
	for s, i in b {
		if ended {
			add_diag(c, stmt_line(s), "", .Warning, strings.clone("Unreachable code"), strings.clone("Nothing after return / break / continue in the same block runs. Remove it or move it before."))
			break
		}
		check_stmt(c, s)
		#partial switch _ in s {
		case ^ks.Return_Stmt, ^ks.Break_Stmt, ^ks.Continue_Stmt: ended = i < len(b) - 1
		}
	}
}

check_stmt :: proc(c: ^Checker, s: ks.Stmt) {
	switch x in s {
	case ^ks.Var_Decl:
		if x.init != nil { check_expr(c, x.init) }
		c.locals[len(c.locals) - 1][x.name] = true
		if x.is_const { c.consts[x.name] = true }
	case ^ks.Assign:
		if id, ok := x.target.(^ks.Ident_Expr); ok {
			if c.consts[id.name] && !is_local(c, id.name) {
				add_diag(c, x.line, id.name, .Error, fmt.aprintf("Can't assign to the constant '%s'", id.name), strings.clone("Declare it with 'var' if it needs to change."))
			} else if !name_known(c, id.name) {
				s := suggest(c, id.name)
				hint := s != "" ? fmt.aprintf("Did you mean '%s'? Otherwise declare it first with 'var %s = ...'.", s, id.name) : fmt.aprintf("Declare it first with 'var %s = ...'.", id.name)
				add_diag(c, x.line, id.name, .Warning, fmt.aprintf("Assignment to undeclared variable '%s'", id.name), hint)
			}
		} else {
			check_expr(c, x.target)
		}
		check_expr(c, x.value)
	case ^ks.Expr_Stmt: check_expr(c, x.expr)
	case ^ks.If_Stmt:
		for cond in x.conds { check_expr(c, cond) }
		for blk in x.blocks { check_block(c, blk) }
		if x.has_else { check_block(c, x.else_) }
	case ^ks.While_Stmt:
		check_expr(c, x.cond)
		if lit, ok := x.cond.(^ks.Lit); ok {
			if b, isb := lit.value.(bool); isb && b && !block_has_break(x.body) {
				add_diag(c, x.line, "while", .Warning, strings.clone("Infinite loop: 'while true' never exits"),
					strings.clone("Add a 'break' (or 'return') inside, otherwise the frame hangs until the step limit stops the script."))
			}
		}
		check_block(c, x.body)
	case ^ks.For_Stmt:
		check_expr(c, x.iter)
		append(&c.locals, make(map[string]bool, context.temp_allocator))
		c.locals[len(c.locals) - 1][x.var_name] = true
		check_block(c, x.body)
		pop(&c.locals)
	case ^ks.Return_Stmt: if x.value != nil { check_expr(c, x.value) }
	case ^ks.Break_Stmt, ^ks.Continue_Stmt, ^ks.Pass_Stmt:
	case ^ks.Match_Stmt:
		check_expr(c, x.subject)
		for blk in x.blocks { check_block(c, blk) }
	}
}

check_script :: proc(c: ^Checker) {
	for m in c.script.members {
		c.members[m.name] = true
		if m.is_const { c.consts[m.name] = true }
	}
	append(&c.locals, make(map[string]bool, context.temp_allocator))
	for m in c.script.members { if m.init != nil { check_expr(c, m.init) } }
	for _, fn in c.script.funcs {
		append(&c.locals, make(map[string]bool, context.temp_allocator))
		for p in fn.params {
			c.locals[len(c.locals) - 1][p.name] = true
			if p.default != nil { check_expr(c, p.default) }
		}
		check_block(c, fn.body)
		pop(&c.locals)
	}
}

// ---------------- entry ----------------

// Replaces d.diags with fresh results. Parser/AST memory lives in a temporary arena.
doc_diagnose :: proc(d: ^Doc) {
	keep := context.allocator
	if d.diags.allocator.procedure == nil { d.diags = make([dynamic]Diag, keep) }
	diag_free(&d.diags)
	d.err_line, d.err_msg = -1, ""
	text := doc_text(d)

	arena: virtual.Arena
	_ = virtual.arena_init_growing(&arena)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	script, err := ks.parse_script(text, d.path)
	context.allocator = keep

	if err != "" {
		msg, hint := friendly_parse_error(err)
		line := parse_err_line(err)
		diag := Diag{line = max(line, 0), sev = .Error, msg = msg, hint = hint}
		append(&d.diags, diag)
		d.err_line = diag.line
		d.err_msg = fmt.aprintf("line %d: %s", diag.line + 1, msg)
		return
	}

	c := Checker{script = script, out = &d.diags}
	c.lines = strings.split_lines(text, context.temp_allocator)
	c.members = make(map[string]bool, context.temp_allocator)
	c.consts = make(map[string]bool, context.temp_allocator)
	c.locals = make([dynamic]map[string]bool, context.temp_allocator)
	c.kind, _ = engine.node_kind_from_name(script.extends)
	engine.node_init_defaults(&c.probe, c.kind)
	context.allocator = virtual.arena_allocator(&arena) // map iteration helpers may allocate
	check_script(&c)
	context.allocator = keep
	// results were built with `keep`-allocated strings (fmt.aprintf ran under the arena above for some): clone to be safe
	for &dg in d.diags {
		dg.msg = strings.clone(dg.msg, keep)
		dg.hint = strings.clone(dg.hint, keep)
	}
	for dg in d.diags { if dg.sev == .Error && d.err_line < 0 { d.err_line = dg.line; d.err_msg = fmt.aprintf("line %d: %s", dg.line + 1, dg.msg) } }
}
