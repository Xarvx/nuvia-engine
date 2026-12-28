package editor

import "core:strings"
import mu "vendor:microui"
import "../engine"
import ks "../kscript"

// What the names of a script are: for its colours, for what is offered while it is written, for the cards of help, and to go to
// where something is declared. Which ones there are is asked to the engine and to the scripts: there are no lists of them here.

Tok :: enum u8 { Normal, Keyword, String, Number, Comment, Builtin, Func, Type, Mark } // Mark: $Player, @export

tok_colors := [Tok][3]u8{
	.Normal  = {212, 214, 222},
	.Keyword = {198, 120, 221},
	.String  = {152, 195, 121},
	.Number  = {209, 154, 102},
	.Comment = {118, 128, 146},
	.Builtin = {97, 175, 239},
	.Func    = {229, 192, 123},
	.Type    = {86, 182, 194},
	.Mark    = {224, 128, 128},
}

// ---------------- the pieces of a line ----------------

Piece_Kind :: enum u8 { Sign, Name, Number, Text, Path, Note, Comment } // Path: $Player/Body; Note: @export

Piece :: struct { kind: Piece_Kind, from, to: int }

// The next piece of a line, from `at` on, which goes on to where it ends. false = there are no more.
next_piece :: proc(line: string, at: ^int) -> (p: Piece, more: bool) {
	i := at^
	for i < len(line) && (line[i] == ' ' || line[i] == '\t') { i += 1 }
	at^ = i
	if i >= len(line) { return }
	p.from = i
	switch c := line[i]; {
	case c == '#':              p.kind, i = .Comment, len(line)
	case c == '"' || c == '\'': p.kind, i = .Text, text_end(line, i)
	case c == '$':              p.kind, i = .Path, path_end(line, i)
	case c == '@':              p.kind, i = .Note, i + 1 + name_end(line[i + 1:])
	case is_digit(c):
		p.kind, i = .Number, i + name_end(line[i:])
		if i + 1 < len(line) && line[i] == '.' && is_digit(line[i + 1]) { i += 1 + name_end(line[i + 1:]) }
	case is_word_byte(c):       p.kind, i = .Name, i + name_end(line[i:])
	case:                       i += 1
	}
	p.to, at^ = i, i
	return p, true
}

pieces_of :: proc(line: string) -> []Piece {
	out := make([dynamic]Piece, context.temp_allocator)
	at := 0
	for p in next_piece(line, &at) { append(&out, p) }
	return out[:]
}

// Where the text that begins there ends: after its other quote, or with the line.
text_end :: proc(line: string, at: int) -> int {
	for i := at + 1; i < len(line); i += 1 {
		if line[i] == '\\' { i += 1 } else if line[i] == line[at] { return i + 1 }
	}
	return len(line)
}

// $Player, $Player/Body, $"two words", $../Door
@(private = "file")
path_end :: proc(line: string, at: int) -> int {
	i := at + 1
	for i < len(line) {
		n := name_end(line[i:])
		switch {
		case line[i] == '"' || line[i] == '\'':    i = text_end(line, i)
		case strings.has_prefix(line[i:], ".."): i += 2
		case n > 0:                                i += n
		case: return i
		}
		if i >= len(line) || line[i] != '/' { return i }
		i += 1
	}
	return i
}

@(private = "file")
is_digit :: proc(c: u8) -> bool { return c >= '0' && c <= '9' }

is_sign :: proc(line: string, p: Piece, c: u8) -> bool { return p.kind == .Sign && line[p.from] == c }

// What a line says, without the comment that it may end with.
code_of :: proc(line: string) -> string {
	at := 0
	for p in next_piece(line, &at) { if p.kind == .Comment { return strings.trim_right_space(line[:p.from]) } }
	return strings.trim_right_space(line)
}

// The colour of each byte of a line.
highlight :: proc(line: string, out: []Tok) {
	at, last := 0, Piece{}
	for p in next_piece(line, &at) {
		tok: Tok
		switch p.kind {
		case .Sign:
		case .Number:      tok = .Number
		case .Text:        tok = .String
		case .Path, .Note: tok = .Mark
		case .Comment:     tok = .Comment
		case .Name:        tok = name_tok(line, p, last)
		}
		for &t in out[p.from:p.to] { t = tok }
		last = p
	}
}

@(private = "file")
name_tok :: proc(line: string, p, last: Piece) -> Tok {
	word := line[p.from:p.to]
	called := strings.has_prefix(strings.trim_left_space(line[p.to:]), "(")
	if last.to > 0 && is_sign(line, last, '.') { return called ? .Builtin : .Normal }
	if _, is_keyword := ks.keyword_kind(word); is_keyword { return .Keyword }
	if last.kind == .Name && line[last.from:last.to] == "func" { return .Func }
	if ks.type_from_name(word) != .Object { return .Type }
	if engine.g != nil {
		if global := engine.g.interp.globals[word]; global != nil {
			_, is_object := global.value.(^ks.Native)
			return is_object ? .Type : .Builtin
		}
		for a in engine.g.project.autoloads { if a.name == word { return .Type } }
	}
	return called ? .Builtin : .Normal
}

// ---------------- what a script declares ----------------

Decl_Kind :: enum u8 { Var, Const, Signal, Func }

Decl :: struct {
	kind:   Decl_Kind,
	inside: bool,   // of a function: a variable of its own
	each:   bool,   // for name in value
	line:   int,
	at:     int,    // where its name is
	notes:  int,    // the line where the `##` that tell about it begin; its own when there are none
	name:   string,
	args:   string, // of a function or a signal: "from: Vec2, speed = 3"
	type:   string, // that it says it has, or that it gives
	value:  string, // the first one
	text:   string, // "@export var speed: float", "func jump(high: float) -> bool"
}

// What a line declares: a variable, a constant, a signal or a function, or the variable of a loop.
decl_in :: proc(line: string) -> (d: Decl, ok: bool) {
	at := 0
	p := next_piece(line, &at) or_return
	first := p.from
	for p.kind == .Note { p = next_piece(line, &at) or_return }
	if p.kind != .Name { return }
	switch line[p.from:p.to] {
	case "var":    d.kind = .Var
	case "const":  d.kind = .Const
	case "signal": d.kind = .Signal
	case "func":   d.kind = .Func
	case "for":    d.each = true
	case: return
	}
	p = next_piece(line, &at) or_return
	if p.kind != .Name { return }
	d.name, d.at, d.inside = line[p.from:p.to], p.from, first > 0
	d.text = line[first:p.to]
	code := code_of(line)
	depth, open, arrow := 0, 0, false
	for q in next_piece(code, &at) {
		word := code[q.from:q.to]
		switch {
		case d.each:
			if word != "in" { return }
			d.value = strings.trim_suffix(strings.trim_space(code[q.to:]), ":")
			return d, true
		case word == "(":
			if depth == 0 { open = q.to }
			depth += 1
		case word == ")":
			depth -= 1
			if depth == 0 && open > 0 && d.args == "" { d.args = code[open:q.from] }
			if depth == 0 { d.text = line[first:q.to] }
		case depth > 0:
		case d.kind == .Var || d.kind == .Const:
			if word == "=" { d.value = strings.trim_space(code[q.to:]); return d, true }
			if q.kind == .Name && d.type == "" { d.type, d.text = word, line[first:q.to] }
		case word == ">": arrow = true
		case arrow && q.kind == .Name: d.type, d.text = word, line[first:q.to]
		}
	}
	return d, !d.each
}

// What comes in the parentheses of a function, one by one.
args_of :: proc(d: Decl) -> []Decl {
	out := make([dynamic]Decl, context.temp_allocator)
	at, from, depth := 0, 0, 0
	add :: proc(out: ^[dynamic]Decl, part: string, of: Decl) {
		s := strings.trim_space(part)
		n := name_end(s)
		if n == 0 { return }
		a := Decl{name = s[:n], line = of.line, notes = of.line, inside = true, text = s}
		a.at = of.at + int(uintptr(raw_data(s)) - uintptr(raw_data(of.name))) // both are pieces of the same line
		rest := strings.trim_space(s[n:])
		if strings.has_prefix(rest, ":") { rest = strings.trim_space(rest[1:]); a.type = rest[:name_end(rest)]; rest = strings.trim_space(rest[len(a.type):]) }
		if strings.has_prefix(rest, "=") { a.value = strings.trim_space(rest[1:]) }
		append(out, a)
	}
	for p in next_piece(d.args, &at) {
		if p.kind != .Sign { continue }
		switch d.args[p.from] {
		case '(', '[', '{': depth += 1
		case ')', ']', '}': depth -= 1
		case ',': if depth == 0 { add(&out, d.args[from:p.from], d); from = p.to }
		}
	}
	add(&out, d.args[from:], d)
	return out[:]
}

// The lines of a script of the project, as they are now: also when it is open and not saved.
script_lines :: proc(path: string) -> []string {
	out := make([dynamic]string, context.temp_allocator)
	if d := find_doc(path); d != nil { for l in d.lines { append(&out, string(l[:])) }; return out[:] }
	data, _ := engine.vfs_read_temp(path)
	text := string(data)
	for line in strings.split_lines_iterator(&text) { append(&out, line) }
	return out[:]
}

@(private = "file")
decls_in :: proc(lines: []string, out: ^[dynamic]Decl) {
	notes := -1
	for line, y in lines {
		d, ok := decl_in(line)
		word := strings.trim_left_space(line)
		switch {
		case ok:
			d.line, d.notes = y, notes >= 0 ? notes : y
			append(out, d)
			notes = -1
		case strings.has_prefix(word, "##"): if notes < 0 { notes = y }
		case !strings.has_prefix(word, "@"): notes = -1 // @export may have a line of its own
		}
	}
}

// Of an open script, in its order. It is looked at again when something has changed.
doc_decls :: proc(d: ^Doc) -> []Decl {
	if d.decls_of != d.version {
		lines := make([dynamic]string, 0, len(d.lines), context.temp_allocator)
		for l in d.lines { append(&lines, string(l[:])) }
		clear(&d.decls)
		decls_in(lines[:], &d.decls)
		d.decls_of = d.version
	}
	return d.decls[:]
}

script_decls :: proc(path: string) -> []Decl {
	if d := find_doc(path); d != nil { return doc_decls(d) }
	out := make([dynamic]Decl, context.temp_allocator)
	decls_in(script_lines(path), &out)
	return out[:]
}

// The function that a line is in.
func_at :: proc(d: ^Doc, y: int) -> (f: Decl, ok: bool) {
	#reverse for x in doc_decls(d) { if x.line <= y && !x.inside { return x, x.kind == .Func } }
	return
}

// The variables that a line of a function sees of it, the nearest first, and what came in its parentheses. Each one is of its block.
locals_at :: proc(d: ^Doc, y: int) -> []Decl {
	out := make([dynamic]Decl, context.temp_allocator)
	f, inside := func_at(d, y)
	if !inside { return nil }
	last, left := y, max(int) // how far to the left the lines from `last` to that one go
	#reverse for x in doc_decls(d) {
		if !x.inside || x.line > y { continue }
		if x.line <= f.line { break }
		for ; last > x.line; last -= 1 { if deep, says := line_deep(d, last); says || (last == y && deep > 0) { left = min(left, deep) } }
		deep, _ := line_deep(d, x.line)
		if x.line == y || deep < left || (deep == left && !x.each) { append(&out, x) }
	}
	append(&out, ..args_of(f))
	return out[:]
}

// How far to the right a line begins, and whether it says anything.
@(private = "file")
line_deep :: proc(d: ^Doc, y: int) -> (deep: int, says: bool) {
	line := d.lines[y][:]
	for deep < len(line) && (line[deep] == ' ' || line[deep] == '\t') { deep += 1 }
	return deep, deep < len(line) && line[deep] != '#'
}

// Its name and what follows: "speed: float", "jump(high: float) -> bool"
decl_label :: proc(d: Decl) -> string { return d.text[int(uintptr(raw_data(d.name)) - uintptr(raw_data(d.text))):] }

decl_icon :: proc(kind: Decl_Kind) -> (mu.Icon, [4]u8) {
	switch kind {
	case .Func:   return IC_CODE, {97, 175, 239, 255}
	case .Signal: return IC_SIGNAL, {229, 192, 123, 255}
	case .Const:  return IC_LOCK, {209, 154, 102, 255}
	case .Var:
	}
	return IC_SLIDERS, {152, 195, 121, 255}
}

// ---------------- what is known of a value before the game runs ----------------

Known :: struct {
	type:    ks.Type,           // .Any = nothing. .Object = one of these:
	is_node: bool,              // a node
	kind:    engine.Node_Kind,  // of this kind,
	node:    ^Node,             // this one of the open scene,
	script:  string,            // with this script;
	sure:    bool,              // and not of one that is also a Node;
	class:   bool,              // a kind of node: Sprite2D, which can make another;
	vt:      ^ks.Native_VTable, // something of the engine: Input, a Flux
	name:    string,            // called like this
}

// Where a name is read: a line of a script, and the node that has it.
Scope :: struct {
	path: string,
	doc:  ^Doc, // nil = it is not open
	y:    int,  // -1 = outside its functions
	node: ^Node,
	kind: engine.Node_Kind,
	sure: bool, // that node has this script
}

@(private = "file") DEEP :: 8 // var a = b, var b = a

scope_of :: proc(d: ^Doc, y: int) -> Scope {
	s := Scope{path = d.path, doc = d, y = y, node = script_owner_node(d.path)}
	s.sure = s.node != nil && s.node.script_path == d.path
	s.kind = s.sure ? s.node.kind : script_kind(d.path)
	return s
}

// The nodes a script is for.
script_kind :: proc(path: string) -> engine.Node_Kind {
	for line in script_lines(path) {
		if !strings.has_prefix(line, "extends ") { if strings.has_prefix(line, "func ") { break }; continue }
		kind, _ := engine.node_kind_from_name(code_of(line[8:]))
		return kind
	}
	return .Node
}

// The node of the open scene that has a script; when none does, the first of all.
script_owner_node :: proc(path: string) -> ^Node {
	find :: proc(n: ^Node, path: string) -> ^Node {
		if n.script_path == path { return n }
		for c in n.children { if found := find(c, path); found != nil { return found } }
		return nil
	}
	root := scene_root()
	if root == nil { return nil }
	found := find(root, path)
	return found != nil ? found : root
}

known_type :: proc(name: string) -> Known {
	if kind, is_kind := engine.node_kind_from_name(name); is_kind { return {type = .Object, is_node = true, kind = kind} }
	if name == "Flux" { return {type = .Object, vt = engine.flux_vtable(), name = "Flux"} }
	t := name != "" ? ks.type_from_name(name) : .Any
	return t != .Object ? {type = t} : {}
}

known_node :: proc(n: ^Node) -> Known {
	if n == nil { return {type = .Object, is_node = true} }
	return {type = .Object, is_node = true, kind = n.kind, sure = true, node = n, script = n.script_path}
}

// "Vec2", "Walker2D", "Flux"; "" = nothing is known.
known_name :: proc(k: Known) -> string {
	#partial switch k.type {
	case .Any:    return ""
	case .Object: return k.is_node ? engine.NODE_KIND_NAMES[k.kind] : k.name
	case .Bool:   return "bool"
	case .Int:    return "int"
	case .Float:  return "float"
	case .String: return "String"
	case .Vec2:   return "Vec2"
	case .Vec3:   return "Vec3"
	case .Array:  return "Array"
	case .Dict:   return "Dict"
	case .Callable: return "Callable"
	case .Signal: return "Signal"
	}
	return ""
}

// What a call gives, as its use says: "raycast(from: Vec2, to: Vec2) -> Dict".
@(private = "file")
known_use :: proc(use: string) -> Known {
	i := strings.index(use, "->")
	if i < 0 { return {} }
	rest := strings.trim_left_space(use[i + 2:])
	return known_type(rest[:name_end(rest)])
}

known_prop :: proc(kind: engine.Node_Kind, name: string) -> (k: Known, ok: bool) {
	p := engine.find_prop(kind, name)
	if p == nil && kind == .Node { for other in engine.Node_Kind { if p = engine.find_prop(other, name); p != nil { break } } }
	if p == nil { return }
	switch p.type {
	case .Bool:          k.type = .Bool
	case .Int, .Layers:  k.type = .Int
	case .Float:         k.type = .Float
	case .Text, .Choice: k.type = .String
	case .Vec2:          k.type = .Vec2
	case .Vec3:          k.type = .Vec3
	case .Color, .Colors: k.type = .Array
	case .Range:         k.type = .Any
	case .Signal:        k.type = .Signal
	case .Own:           if name == "parent" { k = known_node(nil) }
	}
	return k, true
}

find_decl :: proc(s: Scope, name: string) -> (d: Decl, ok: bool) {
	if s.doc != nil && s.y >= 0 { for x in locals_at(s.doc, s.y) { if x.name == name { return x, true } } }
	for x in scope_decls(s) { if x.name == name && !x.inside { return x, true } }
	return
}

@(private = "file")
scope_decls :: proc(s: Scope) -> []Decl { return s.doc != nil ? doc_decls(s.doc) : script_decls(s.path) }

known_decl :: proc(s: Scope, d: Decl, depth: int) -> Known {
	switch d.kind {
	case .Func:   return {type = .Callable}
	case .Signal: return {type = .Signal}
	case .Var, .Const:
	}
	at := s
	if s.y >= 0 {
		at.y = -1
		if f, _ := func_at(s.doc, d.line); d.inside && f.line != d.line { at.y = d.line - 1 } // before it: var speed = speed * 2
	}
	k := known_type(d.type)
	if d.value == "" || (k.type != .Any && !k.is_node) { return k }
	v := known_value(at, d.value, depth + 1)
	if d.each { return v.type == .Int || v.type == .String ? v : strings.has_prefix(d.value, "range(") ? {type = .Int} : {} }
	return v.is_node || k.type == .Any ? v : k // var body: Node2D = $Body: which one it is says more
}

// self.path of a name that is alone: a variable, a property of its node, something of the whole project, or of the engine.
@(private = "file")
known_word :: proc(s: Scope, name: string, depth: int) -> Known {
	me := Known{type = .Object, is_node = true, kind = s.kind, sure = s.sure, node = s.sure ? s.node : nil, script = s.path}
	if name == "self" { return me }
	if d, ok := find_decl(s, name); ok { return known_decl(s, d, depth) }
	if engine.find_prop(s.kind, name) != nil { me.script = ""; return known_member(me, name, false, "", depth) }
	for a in engine.g.project.autoloads {
		if a.name != name { continue }
		if strings.has_suffix(a.path, ".ks") { return {type = .Object, is_node = true, kind = script_kind(a.path), sure = true, script = a.path} }
		return known_node(engine.scene_whole(a.path))
	}
	global := engine.g.interp.globals[name]
	if global == nil { return {} }
	if o, is_object := global.value.(^ks.Native); is_object {
		kind, is_kind := engine.node_kind_from_name(name)
		return {type = .Object, vt = o.vt, name = name, class = is_kind, kind = kind}
	}
	return known_type(ks.type_name_of(global.value)) // PI
}

// name(args), when it is not of anybody.
@(private = "file")
known_call :: proc(s: Scope, name, args: string) -> Known {
	for d in scope_decls(s) { if d.kind == .Func && d.name == name { return known_type(d.type) } }
	if m := engine.find_node_method(s.kind, name); m != nil { return known_method({is_node = true, kind = s.kind, node = s.node}, m, args) }
	if t := ks.type_from_name(name); t != .Object { return known_type(name) } // Vec2(1, 2)
	e, _ := doc_lookup(name, "")
	return known_use(e.sig)
}

@(private = "file")
known_method :: proc(k: Known, m: ^engine.Node_Method, args: string) -> Known {
	if k.node != nil {
		switch m.host.name {
		case "get_parent": return known_node(k.node.parent)
		case "get_node":
			text := strings.trim_space(args)
			if len(text) > 1 && text_end(text, 0) == len(text) { return known_node(engine.node_get(k.node, text[1:len(text) - 1])) }
		}
	}
	return known_use(m.use)
}

// (what is known).name, or (what is known).name(args)
known_member :: proc(k: Known, name: string, called: bool, args: string, depth: int) -> Known {
	switch {
	case k.class: return called && name == "new" ? {type = .Object, is_node = true, kind = k.kind, sure = true} : {}
	case k.is_node:
		if k.script != "" {
			inner := scope_in(k)
			if d, ok := find_decl(inner, name); ok { return d.kind == .Func && called ? known_type(d.type) : known_decl(inner, d, depth) }
		}
		if called {
			if m := engine.find_node_method(k.kind, name); m != nil { return known_method(k, m, args) }
			e, _ := doc_lookup(name, "")
			return known_use(e.sig)
		}
		if name == "parent" && k.node != nil { return known_node(k.node.parent) }
		p, _ := known_prop(k.kind, name)
		return p
	case k.vt != nil:
		if text := strings.trim_space(args); called && k.name == "Game" && name == "instantiate" && len(text) > 1 && text_end(text, 0) == len(text) && file_there(text[1:len(text) - 1]) {
			return known_node(engine.scene_whole(text[1:len(text) - 1]))
		}
		if use := object_use(k, name); use != "" { return called ? known_use(use) : {type = .Callable} }
		e, _ := doc_lookup(name, k.name)
		if i := strings.index(e.sig, "= "); i >= 0 { return known_value({}, e.sig[i + 2:], depth + 1) } // Game.paused = true
		return known_use(e.sig)
	case (k.type == .Vec2 || k.type == .Vec3) && !called: return {type = .Float}
	case called:
		e, _ := doc_lookup(name, "")
		got := known_use(e.sig)
		return got.type == .Vec2 ? {type = k.type} : got // normalized(): of the same size
	}
	return {}
}

// How a method of an object of the engine is called.
@(private = "file")
object_use :: proc(k: Known, name: string) -> string { return k.vt.use(&ks.Native{vt = k.vt}, name) }

// To read the names of another script: the one that a node has.
scope_in :: proc(k: Known) -> Scope { return {k.script, find_doc(k.script), -1, k.node, k.kind, k.sure} }

@(private = "file")
Reader :: struct { s: Scope, text: string, pieces: []Piece, at, depth: int }

// From an open bracket to after its pair. It gives what is inside.
@(private = "file")
skip_group :: proc(r: ^Reader) -> string {
	from, depth := r.pieces[r.at].to, 0
	for r.at < len(r.pieces) {
		p := r.pieces[r.at]
		r.at += 1
		if p.kind != .Sign { continue }
		switch r.text[p.from] {
		case '(', '[', '{': depth += 1
		case ')', ']', '}': depth -= 1; if depth == 0 { return r.text[from:p.from] }
		}
	}
	return r.text[from:]
}

@(private = "file")
next_is :: proc(r: ^Reader, c: u8) -> bool { return r.at < len(r.pieces) && is_sign(r.text, r.pieces[r.at], c) }

// self, $Player.position, get_node("Eye"), Vec2(3, 4).normalized()... as far as it goes.
@(private = "file")
read_value :: proc(r: ^Reader) -> (k: Known) {
	if r.at >= len(r.pieces) || r.depth > DEEP { return }
	p := r.pieces[r.at]
	word := r.text[p.from:p.to]
	r.at += 1
	switch p.kind {
	case .Text:   k.type = .String
	case .Number: k.type = strings.contains_rune(word, '.') ? .Float : .Int
	case .Path:   k = known_path(r.s, word)
	case .Note, .Comment: return
	case .Name:
		if next_is(r, '(') { k = known_call(r.s, word, skip_group(r)) } else {
			switch word {
			case "true", "false": k.type = .Bool
			case "not", "null":   return
			case: k = known_word(r.s, word, r.depth)
			}
		}
	case .Sign:
		switch word {
		case "-": return read_value(r)
		case "(":
			r.at -= 1
			inside := skip_group(r)
			k = known_value(r.s, inside, r.depth + 1)
		case "[": r.at -= 1; skip_group(r); k.type = .Array
		case "{": r.at -= 1; skip_group(r); k.type = .Dict
		case: return
		}
	}
	for r.at < len(r.pieces) {
		if next_is(r, '[') { skip_group(r); k = {}; continue } // what a list has inside is not known
		if !next_is(r, '.') || r.at + 1 >= len(r.pieces) || r.pieces[r.at + 1].kind != .Name { return }
		q := r.pieces[r.at + 1]
		r.at += 2
		called := next_is(r, '(')
		args := called ? skip_group(r) : ""
		k = known_member(k, r.text[q.from:q.to], called, args, r.depth)
	}
	return
}

// What the value of an expression is.
known_value :: proc(s: Scope, text: string, depth := 0) -> Known {
	r := Reader{s = s, text = text, pieces = pieces_of(text), depth = depth}
	k := read_value(&r)
	if r.at >= len(r.pieces) { return k }
	p := r.pieces[r.at]
	switch text[p.from:p.to] {
	case "if": return k // a if c else b
	case "+", "-", "*", "/", "%":
		if k.type == .Int || k.type == .Float { // 2 * velocity
			r.at += 1
			if other := read_value(&r); other.type != .Int && other.type != .Any { return other }
		}
		return k.is_node ? {} : k
	case "<", ">", "=", "!", "and", "or", "in", "not": return {type = .Bool}
	}
	return {}
}

// $Player, $Player/Body, $"two words"
known_path :: proc(s: Scope, written: string) -> Known { return known_node(s.node != nil ? engine.node_get(s.node, path_text(written)) : nil) }

path_text :: proc(written: string) -> string {
	path, _ := strings.remove_all(strings.trim_prefix(written, "$"), "\"", context.temp_allocator)
	path, _ = strings.remove_all(path, "'", context.temp_allocator)
	return path
}

// What is known of what is written just before a dot, or a parenthesis.
known_before :: proc(s: Scope, text: string) -> Known {
	pieces := pieces_of(text)
	from := value_from(text, pieces)
	if from < 0 { return {} }
	r := Reader{s = s, text = text, pieces = pieces[from:]}
	return read_value(&r)
}

// The first piece of the value that a text ends with: in "print(a, b.c(1)" it is b. -1 = it does not end with one.
value_from :: proc(text: string, pieces: []Piece) -> int {
	from := len(pieces)
	for from > 0 {
		from -= 1
		p := pieces[from]
		if p.kind == .Sign {
			depth := 0
			for { // a whole group: (...), [...]
				if pieces[from].kind == .Sign {
					switch text[pieces[from].from] {
					case ')', ']', '}': depth += 1
					case '(', '[', '{': depth -= 1
					}
				}
				if depth <= 0 || from == 0 { break }
				from -= 1
			}
			if depth != 0 || !strings.contains_rune("([{", rune(text[pieces[from].from])) { return -1 }
			if from > 0 && !is_sign(text, pieces[from], '{') {
				q := pieces[from - 1]
				_, keyword := ks.keyword_kind(text[q.from:q.to])
				if q.kind == .Name && !keyword { from -= 1 } else if is_sign(text, q, ')') || is_sign(text, q, ']') { continue }
			}
		}
		if from == 0 || !is_sign(text, pieces[from - 1], '.') { break }
		from -= 1
	}
	return from < len(pieces) ? from : -1
}

// ---------------- cards, and going there ----------------

// What the name in a place of a script is.
Found :: struct {
	word:  string,
	from:  int,     // where it begins in its line
	decl:  Decl,    // it is declared here
	path:  string,  // in this script; "" = it is of the engine
	node:  ^Node,   // or it is a node
	recv:  string,  // or it is of this object: Input
	file:  string,  // or it is a file of the project
	known: Known,
}

find_at :: proc(d: ^Doc, y, x: int) -> (f: Found, ok: bool) {
	line := string(d.lines[y][:])
	at, last, p := 0, Piece{}, Piece{}
	for {
		last = p
		p = next_piece(line, &at) or_return
		if x < p.to || (x == p.to && x == len(line)) { break }
	}
	if x < p.from { return }
	f.word, f.from = line[p.from:p.to], p.from
	s := scope_of(d, y)
	#partial switch p.kind {
	case .Path:
		f.known = known_path(s, f.word)
		f.node = f.known.node
		return f, f.node != nil
	case .Text:
		f.file = strings.trim_suffix(f.word[1:], f.word[:1])
		return f, file_there(f.file)
	case .Name:
	case: return
	}
	if last.to > 0 && is_sign(line, last, '.') {
		k := known_before(s, line[:last.from])
		f.recv = k.name
		if k.is_node && k.script != "" {
			inner := scope_in(k)
			if decl, found := find_decl(inner, f.word); found { f.decl, f.path = decl, k.script }
		}
		f.known = known_member(k, f.word, false, "", 0)
		return f, true
	}
	if decl, found := find_decl(s, f.word); found { f.decl, f.path = decl, d.path }
	f.known = known_word(s, f.word, 0)
	if f.word == "self" { f.node = f.known.node }
	return f, true
}

// What the `##` lines over something say about it:
//   ## Moves the player.
//   ## Usage: move(Vec2(1, 0))
//   func move(dir):
decl_card :: proc(path: string, d: Decl) -> (c: Card) {
	lines := script_lines(path)
	text, example := make([dynamic]string, context.temp_allocator), make([dynamic]string, context.temp_allocator)
	in_example := false
	for y in d.notes ..< d.line {
		t := strings.trim_space(lines[y])
		if !strings.has_prefix(t, "##") { continue }
		t = strings.trim_prefix(t[2:], " ")
		low := strings.to_lower(t, context.temp_allocator)
		for tag in ([]string{"uso:", "usage:", "ejemplo:", "example:"}) { if strings.has_prefix(low, tag) { in_example = true; t = strings.trim_space(t[len(tag):]) } }
		if in_example {
			if strings.has_prefix(t, "{") && strings.has_suffix(t, "}") { t = strings.trim_space(t[1:len(t) - 1]) }
			if t != "" { append(&example, t) }
		} else { append(&text, t) }
	}
	c.sig = d.text
	c.desc = strings.join(text[:], "\n", context.temp_allocator)
	c.desc, _ = strings.replace_all(c.desc, "\\n", "\n", context.temp_allocator)
	c.example = strings.join(example[:], "\n", context.temp_allocator)
	return
}

// What a card says about the place where the mouse rests.
card_at :: proc(d: ^Doc, y, x: int) -> (c: Card, ok: bool) {
	for g in d.diags {
		if g.line != y { continue }
		from, to := diag_room(d, g)
		if x < from || x >= to { continue }
		c = {icon = T("Error"), badge = C_ERR, desc = g.msg, hint = g.hint}
		if g.sev == .Warning { c.icon, c.badge = T("Warning"), C_WARN } else if g.sev == .Info { c.icon, c.badge = T("Note"), C_ACCENT }
		return c, true
	}
	f := find_at(d, y, x) or_return
	is := known_name(f.known)
	switch {
	case f.path != "":
		c = decl_card(f.path, f.decl)
		if f.decl.type == "" && is != "" && (f.decl.kind == .Var || f.decl.kind == .Const) { c.sig = strings.concatenate({c.sig, ": ", is}, context.temp_allocator) }
		return c, c.desc != "" || c.example != "" || f.decl.line != y
	case f.node != nil && f.word != "self":
		return {sig = strings.concatenate({f.word, ": ", is}, context.temp_allocator), desc = f.node.script_path}, true
	case f.file != "": return
	}
	e := doc_lookup(f.word, f.recv) or_return
	return {sig = e.sig, desc = e.desc, example = e.example}, true
}

// To where the name in a place is declared: its line, its node in the scene, or its file.
go_to :: proc(d: ^Doc, y, x: int) -> bool {
	f := find_at(d, y, x) or_return
	switch {
	case f.path != "":
		path := strings.clone(f.path, context.temp_allocator)
		open_script(path)
		if o := find_doc(path); o != nil { goto_line(o, f.decl.line); cursor_to(o, {f.decl.line, f.decl.at}) }
	case f.node != nil: node_show(f.node)
	case f.file != "":  file_clicked(strings.clone(f.file, context.temp_allocator))
	case f.known.is_node && f.known.script != "": open_script(strings.clone(f.known.script, context.temp_allocator)) // the name of an autoload
	case: return false
	}
	return true
}

// How the call that is being written is used, and which of its arguments comes now.
call_at :: proc(d: ^Doc) -> (use: string, arg: int, ok: bool) {
	line := string(d.lines[d.cy][:d.cx])
	pieces := pieces_of(line)
	depth := 0
	#reverse for p, i in pieces {
		if p.kind != .Sign { continue }
		switch line[p.from] {
		case ')', ']', '}': depth += 1
		case ',': if depth == 0 { arg += 1 }
		case '(', '[', '{':
			if depth > 0 { depth -= 1; continue }
			if line[p.from] != '(' || i == 0 || pieces[i - 1].kind != .Name { arg = 0; continue }
			q := pieces[i - 1]
			use = use_of(scope_of(d, d.cy), line, pieces[:i - 1], line[q.from:q.to])
			return use, arg, use != ""
		}
	}
	return
}

// How name(...) is called, after those pieces of its line.
use_of :: proc(s: Scope, line: string, before: []Piece, name: string) -> string {
	if n := len(before); n > 0 {
		last := before[n - 1]
		if last.kind == .Name && line[last.from:last.to] == "func" { return "" }
		if is_sign(line, last, '.') {
			k := known_before(s, line[:last.from])
			switch {
			case k.is_node:
				if k.script != "" { for d in script_decls(k.script) { if d.kind == .Func && d.name == name { return d.text[5:] } } }
				if m := engine.find_node_method(k.kind, name); m != nil { return m.use }
			case k.vt != nil: return object_use(k, name)
			}
			e, _ := doc_lookup(name, "")
			return e.sig
		}
	}
	if _, keyword := ks.keyword_kind(name); keyword { return "" }
	for d in scope_decls(s) { if d.kind == .Func && d.name == name { return d.text[5:] } }
	if m := engine.find_node_method(s.kind, name); m != nil { return m.use }
	e, _ := doc_lookup(name, "")
	return e.sig
}
