package editor

import "core:fmt"
import "core:mem/virtual"
import "core:strconv"
import "core:strings"
import "../engine"
import ks "../kscript"

// Live diagnostics for the script editor. Runs a few seconds after the user stops typing (see draw_code):
//  1. the real parser (syntax, constants that change, wrong number of arguments...), with a suggested fix;
//  2. a light static pass over the AST (unknown names, dead code, `while true` without break, integer division of literals).
//     Approximate by design: warnings, never blocking.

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

diag_drop :: proc(list: ^[dynamic]Diag, i: int) {
	delete(list[i].msg); delete(list[i].hint)
	ordered_remove(list, i)
}

// What is underlined, in bytes of its line: a name, or all that it says.
diag_room :: proc(d: ^Doc, g: Diag) -> (from, to: int) {
	line := d.lines[g.line][:]
	if g.col1 > g.col0 && g.col1 <= len(line) { return g.col0, g.col1 }
	from = indent_of(line)
	return from, max(len(line), from + 1)
}

// ---------------- mistakes the parser finds ----------------

// What to do about each one, by how its message starts. The first that fits.
@(private = "file", rodata)
PARSE_HINTS := [][2]string {
	{"expected ':', found '='", "To compare use '==' (if hp == 3:), or '!=' for not equal. '=' only gives a value to a variable."},
	{"expected ':'", "Lines that open a block (if, elif, else, for, while, func, match) end with ':'."},
	{"expected ')'", "Close the parenthesis, or check that there is a comma between the arguments."},
	{"expected ']'", "Close the list with ']' and separate its elements with commas."},
	{"expected '}'", "Close the dictionary with '}' and separate its entries with commas."},
	{"expected '('", "Functions are written with parentheses: func name(args):"},
	{"expected indented", "Indent the next line by 4 spaces, or write 'pass' if the block should do nothing yet."},
	{"expected the end of the line", "Write one statement per line. A missing operator, comma or ':' before this point is the usual cause."},
	{"expected 'in'", "A for loop reads: for item in collection:"},
	{"expected 'else'", "It is written: a if condition else b"},
	{"expected a value, found '='", "To compare values use '=='. '=' only assigns, as a statement of its own."},
	{"expected a value, found the end", "Something is missing after the last operator or comma."},
	{"expected a value", "Add the missing value, or remove what is left over."},
	{"inconsistent indentation", "Use 4 spaces per level and do not mix tabs and spaces: this line should line up with an earlier one."},
	{"this text is never closed", "Add the matching \" (or ') at the end of the text."},
	{"unexpected character", "Remove it, or put it inside quotes if it is meant to be text."},
	{"cannot assign to constant", "Declare it with 'var' if it needs to change."},
	{"missing argument", "Give it that argument, or a value of its own where the function is written: func f(a = 0):"},
}

// "path:line: what is wrong" -> its line, what the card says, and what to do about it.
friendly_parse_error :: proc(raw, path: string) -> (line: int, msg, hint: string) {
	text := strings.trim_prefix(strings.trim_prefix(raw, path), ":")
	size: int
	n, _ := strconv.parse_int(text, 10, &size)
	line, text = max(n - 1, 0), strings.trim_prefix(text[size:], ": ")
	hint = strings.contains(text, "outside the functions there are only") ? "Move it inside a function such as _ready()." : "See the KScript guide (docs/KSCRIPT.md)."
	for h in PARSE_HINTS { if strings.has_prefix(text, h[0]) { hint = h[1]; break } }
	first := strings.to_upper(text[:min(1, len(text))], context.temp_allocator)
	return line, strings.concatenate({first, text[min(1, len(text)):]}), strings.clone(hint)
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
	script: ^ks.Script,
	fn:     ^ks.Func_Decl, // the one being looked at
	kind:   engine.Node_Kind,
	text:   string,
	lines:  []string,
	out:    ^[dynamic]Diag,
}

// Is there something with that name in the nodes that this script is for?
node_has :: proc(c: ^Checker, name: string) -> bool { return engine.find_prop(c.kind, name) != nil || engine.find_node_method(c.kind, name) != nil }

add_diag :: proc(c: ^Checker, line: int, name: string, sev: Severity, msg, hint: string) {
	d := Diag{line = line - 1, sev = sev, msg = msg, hint = hint}
	if line >= 1 && line <= len(c.lines) {
		src := c.lines[line - 1]
		at, last := 0, Piece{}
		for p in next_piece(src, &at) {
			if p.kind == .Name && src[p.from:p.to] == name && !(last.to > 0 && is_sign(src, last, '.')) { d.col0, d.col1 = p.from, p.to; break }
			last = p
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
	for f in c.script.fields { consider(f.name, name, &best, &best_d) }
	for f in c.script.order { consider(f.name, name, &best, &best_d) }
	if c.fn != nil { for l in c.fn.locals { consider(l.name, name, &best, &best_d) } }
	for k in engine.g.interp.globals { consider(k, name, &best, &best_d) }
	for e in doc_all() { if !strings.contains(e.name, ".") && !strings.contains(e.name, "(") { consider(e.name, name, &best, &best_d) } }
	return best
}

// Names of the script itself were already found by the parser: only the ones from outside are left.
check_name :: proc(c: ^Checker, x: ^ks.Ident_Expr, is_call, assigned: bool) {
	name := x.name
	if x.kind != .Other || name in engine.g.interp.globals || node_has(c, name) { return }
	s := suggest(c, name)
	hint: string
	switch {
	case s != "":  hint = fmt.aprintf("Did you mean '%s'? Otherwise declare it first (%s %s).", s, is_call ? "func" : "var", name)
	case is_call:  hint = fmt.aprintf("Define it with 'func %s():' in this script, or check the spelling.", name)
	case:          hint = fmt.aprintf("Declare it first with 'var %s = ...', or check the spelling.", name)
	}
	msg := assigned ? fmt.aprintf("Assignment to undeclared variable '%s'", name) : fmt.aprintf("Unknown %s '%s'", is_call ? "function" : "name", name)
	add_diag(c, x.line, name, .Warning, msg, hint)
}

check_expr :: proc(c: ^Checker, e: ks.Expr) {
	switch x in e {
	case ^ks.Lit, ^ks.Self_Expr:
	case ^ks.Ident_Expr: check_name(c, x, false, false)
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
	case ^ks.Compare: for i in x.items { check_expr(c, i) }
	case ^ks.Call:
		if id, ok := x.callee.(^ks.Ident_Expr); ok { check_name(c, id, true, false) } else { check_expr(c, x.callee) }
		for a in x.args { check_expr(c, a) }
	case ^ks.Member: check_expr(c, x.object)
	case ^ks.Index_Expr: check_expr(c, x.object); check_expr(c, x.index)
	case ^ks.Array_Lit: for i in x.items { check_expr(c, i) }
	case ^ks.Dict_Lit: for k in x.keys { check_expr(c, k) }; for v in x.values { check_expr(c, v) }
	case ^ks.Ternary: check_expr(c, x.cond); check_expr(c, x.then_); check_expr(c, x.else_)
	}
}

block_has_break :: proc(b: ks.Block) -> bool {
	for s in b {
		#partial switch x in s {
		case ^ks.Break_Stmt, ^ks.Return_Stmt: return true
		case ^ks.If_Stmt:
			for blk in x.blocks { if block_has_break(blk) { return true } }
			if block_has_break(x.else_) { return true }
		case ^ks.Match_Stmt:
			for arm in x.arms { if block_has_break(arm.block) { return true } }
		}
	}
	return false
}

check_block :: proc(c: ^Checker, b: ks.Block) {
	ended := false
	for s, i in b {
		if ended {
			add_diag(c, ks.stmt_line(s), "", .Warning, strings.clone("Unreachable code"), strings.clone("Nothing after return / break / continue in the same block runs. Remove it or move it before."))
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
	case ^ks.Var_Decl: check_expr(c, x.init)
	case ^ks.Assign:
		if id, ok := x.target.(^ks.Ident_Expr); ok { check_name(c, id, false, true) } else { check_expr(c, x.target) }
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
		check_block(c, x.body)
	case ^ks.Return_Stmt: check_expr(c, x.value)
	case ^ks.Break_Stmt, ^ks.Continue_Stmt, ^ks.Pass_Stmt:
	case ^ks.Match_Stmt:
		check_expr(c, x.subject)
		for arm in x.arms { for p in arm.patterns { check_expr(c, p) }; check_block(c, arm.block) }
	}
}

check_script :: proc(c: ^Checker) {
	for m in c.script.members { check_expr(c, m.init) }
	for fn in c.script.order {
		c.fn = fn
		if why, sure := engine.never_called(fn.name, c.text); why != "" { add_diag(c, fn.line, fn.name, sure ? .Warning : .Info, fmt.aprintf("%s%s", strings.to_upper(why[:1], context.temp_allocator), why[1:]), fmt.aprintf("The engine calls these by itself: %s.", strings.join(engine.CALLED, ", ", context.temp_allocator))) }
		for p in fn.params { check_expr(c, p.default) }
		check_block(c, fn.body)
	}
}

// ---------------- entry ----------------

// Replaces d.diags with fresh results. Parser/AST memory lives in a temporary arena.
doc_diagnose :: proc(d: ^Doc) {
	keep := context.allocator
	if d.diags.allocator.procedure == nil { d.diags = make([dynamic]Diag, keep) }
	diag_free(&d.diags)
	d.checked = true
	text := doc_text(d)

	arena: virtual.Arena
	_ = virtual.arena_init_growing(&arena)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	script, err := ks.parse_script(text, d.path)
	context.allocator = keep

	if err != "" {
		line, msg, hint := friendly_parse_error(err, d.path)
		append(&d.diags, Diag{line = min(line, len(d.lines) - 1), sev = .Error, msg = msg, hint = hint})
		return
	}

	c := Checker{script = script, text = text, out = &d.diags}
	c.lines = strings.split_lines(text, context.temp_allocator)
	c.kind, _ = engine.node_kind_from_name(script.extends)
	context.allocator = virtual.arena_allocator(&arena) // map iteration helpers may allocate
	check_script(&c)
	context.allocator = keep
	// results were built with `keep`-allocated strings (fmt.aprintf ran under the arena above for some): clone to be safe
	for &dg in d.diags {
		dg.msg = strings.clone(dg.msg, keep)
		dg.hint = strings.clone(dg.hint, keep)
	}
}
