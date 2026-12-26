package editor

// Autocomplete helpers for the script editor: what a completed function call looks like ("name(" with the cursor
// inside when it takes arguments) and suggestions for string arguments (action names, scene and sound files, node paths, signals).

import "core:fmt"
import "core:slice"
import "core:strings"
import "../engine"

// Does `item` name a function, and does it take arguments? Looks in the built-in docs, then in this script's `func`s.
ac_call_info :: proc(d: ^Doc, recv, item: string) -> (is_fn, has_args: bool) {
	full := recv != "" ? strings.concatenate({recv, ".", item}, context.temp_allocator) : item
	for e in doc_all() {
		if e.name != full && (recv != "" || e.name != item) { continue }
		open := strings.index_byte(e.sig, '(')
		if open < 0 { return false, false }
		close := strings.index_byte(e.sig[open:], ')')
		if close < 0 { return true, true }
		return true, strings.trim_space(e.sig[open + 1:open + close]) != ""
	}
	if recv == "" || recv == "self" {
		for l in d.lines {
			t := strings.trim_space(string(l[:]))
			if strings.has_prefix(t, "func ") {
				rest := t[5:]
				if strings.has_prefix(rest, item) && len(rest) > len(item) && rest[len(item)] == '(' {
					close := strings.index_byte(rest, ')')
					return true, close > len(item) + 1 && strings.trim_space(rest[len(item) + 1:close]) != ""
				}
			}
		}
	}
	return false, false
}

// Inside an unclosed string that is an argument of a call: returns the function name, its receiver ("Input" in
// Input.is_action_pressed), and the column right after the opening quote.
string_arg_context :: proc(line: []u8, cx: int) -> (fname, recv: string, qstart: int, ok: bool) {
	q := -1
	inq := false
	qc: u8
	i := 0
	for i < cx {
		c := line[i]
		if inq {
			if c == '\\' { i += 2; continue }
			if c == qc { inq = false }
		} else if c == '"' || c == '\'' { inq, qc, q = true, c, i }
		i += 1
	}
	if !inq || q < 0 { return }
	k := q - 1
	for k >= 0 && line[k] == ' ' { k -= 1 }
	if k < 0 || (line[k] != '(' && line[k] != ',') { return }
	depth := 0
	for k >= 0 { // the '(' that opens this argument list
		c := line[k]
		if c == ')' { depth += 1 } else if c == '(' { if depth == 0 { break }; depth -= 1 }
		k -= 1
	}
	if k < 0 { return }
	e := k
	s := e
	for s > 0 && is_ident_char(line[s - 1]) { s -= 1 }
	if s == e { return }
	fname = string(line[s:e])
	if s > 0 && line[s - 1] == '.' {
		re := s - 1
		rs := re
		for rs > 0 && is_ident_char(line[rs - 1]) { rs -= 1 }
		recv = string(line[rs:re])
	}
	return fname, recv, q + 1, true
}

collect_actions :: proc(n: ^engine.Node, out: ^map[string]bool) {
	if n.action != "" { for a in strings.split(n.action, ",", context.temp_allocator) { if t := strings.trim_space(a); t != "" { out[t] = true } } }
	for c in n.children { collect_actions(c, out) }
}

collect_paths :: proc(n: ^engine.Node, base: string, out: ^map[string]bool) {
	for c in n.children {
		p := base == "" ? c.name : strings.concatenate({base, "/", c.name}, context.temp_allocator)
		out[p] = true
		collect_paths(c, p, out)
	}
}

// Fills `set` with the candidates for a string argument; returns false when this call has none.
string_arg_candidates :: proc(d: ^Doc, fname, recv: string, set: ^map[string]bool) -> bool {
	f := strings.to_lower(fname, context.temp_allocator)
	files_with :: proc(set: ^map[string]bool, exts: []string) {
		for p in ed.files { for e in exts { if strings.has_suffix(p, e) { set[p] = true; break } } }
	}
	switch {
	case strings.contains(f, "action") || f == "get_axis" || f == "get_vector":
		for a in ([]string{"ui_left", "ui_right", "ui_up", "ui_down", "ui_accept", "ui_cancel", "click"}) { set[a] = true }
		for def in engine.g.project.inputs { set[def.name] = true }
		if root := scene_root(); root != nil { collect_actions(root, set) }
	case f == "change_scene" || f == "instantiate" || f == "load_scene" || f == "preload":
		files_with(set, {".nscn"})
	case recv == "Audio" || f == "play_sound" || f == "play_music":
		files_with(set, {".wav", ".ogg"})
	case strings.contains(f, "texture") || f == "load_image":
		files_with(set, {".png", ".jpg", ".jpeg", ".bmp"})
	case strings.contains(f, "model"):
		files_with(set, {".glb", ".gltf", ".obj"})
	case f == "play" || f == "play_once":
		collect_clips :: proc(n: ^Node, set: ^map[string]bool) {
			if n.model != nil && n.model.rig != nil { for c in n.model.rig.clips { set[c.name] = true } }
			for c in n.children { collect_clips(c, set) }
		}
		if root := scene_root(); root != nil { collect_clips(root, set) }
	case f == "set_morph" || f == "get_morph":
		collect_morphs :: proc(n: ^Node, set: ^map[string]bool) {
			if n.model != nil && n.model.rig != nil { for m in n.model.rig.morphs { set[m.name] = true } }
			for c in n.children { collect_morphs(c, set) }
		}
		if root := scene_root(); root != nil { collect_morphs(root, set) }
	case f == "load_font":
		files_with(set, {".ttf"})
	case f == "get_node" || f == "node_get" || f == "find_node":
		if root := scene_root(); root != nil { collect_paths(root, "", set) }
	case f == "connect" || f == "emit_signal" || f == "emit" || f == "disconnect":
		for l in d.lines {
			t := strings.trim_space(string(l[:]))
			if strings.has_prefix(t, "signal ") {
				rest := t[7:]
				n := 0
				for n < len(rest) && is_ident_char(rest[n]) { n += 1 }
				if n > 0 { set[rest[:n]] = true }
			}
		}
	case:
		return false
	}
	return true
}

// Called from ac_update: opens the list for a string argument. Returns true when the cursor is in one
// (even when nothing matched), so the normal identifier completion does not also run.
ac_arg_update :: proc(d: ^Doc) -> bool {
	line := d.lines[d.cy][:]
	fname, recv, qs, ok := string_arg_context(line, d.cx)
	if !ok { return false }
	set := make(map[string]bool, context.temp_allocator)
	if !string_arg_candidates(d, fname, recv, &set) { return false }
	prefix := strings.to_lower(string(line[qs:d.cx]), context.temp_allocator)
	names := make([dynamic]string, context.temp_allocator)
	for k in set {
		lk := strings.to_lower(k, context.temp_allocator)
		if prefix == "" || strings.contains(lk, prefix) { append(&names, k) }
	}
	slice.sort_by(names[:], proc(a, b: string) -> bool { return strings.to_lower(a, context.temp_allocator) < strings.to_lower(b, context.temp_allocator) })
	// matches that start with the typed text first
	slice.stable_sort_by(names[:], proc(a, b: string) -> bool { return false })
	if len(names) == 0 || (len(names) == 1 && strings.to_lower(names[0], context.temp_allocator) == prefix) { ac_close(); return true }
	for it in ed.ac.items { delete(it) }
	clear(&ed.ac.items)
	for n, i in names { if i < 12 { append(&ed.ac.items, strings.clone(n)) } }
	if !ed.ac.open || ed.ac.start != qs { ed.ac.sel = 0 }
	ed.ac.sel = min(ed.ac.sel, len(ed.ac.items) - 1)
	ed.ac.open, ed.ac.start, ed.ac.arg = true, qs, true
	delete(ed.ac.recv)
	ed.ac.recv = ""
	return true
}

// ---------------- dropping a node from the scene tree into the script ----------------
// Plain drop: `$Path` at the mouse. Ctrl: also declares `@ready var name = $Path` above the first function.
// Ctrl+Shift: declares `@export var name_path: String = "Path"` (editable per node in the inspector).

node_var_name :: proc(n: ^Node, d: ^Doc, suffix := "") -> string {
	sb := strings.builder_make(context.temp_allocator)
	for i in 0 ..< len(n.name) {
		c := n.name[i]
		switch {
		case c >= 'A' && c <= 'Z':
			if i > 0 && n.name[i - 1] >= 'a' && n.name[i - 1] <= 'z' { strings.write_byte(&sb, '_') }
			strings.write_byte(&sb, c + 32)
		case (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_': strings.write_byte(&sb, c)
		case: strings.write_byte(&sb, '_')
		}
	}
	base := strings.to_string(sb)
	if base == "" || (base[0] >= '0' && base[0] <= '9') { base = strings.concatenate({"node_", base}, context.temp_allocator) }
	base = strings.concatenate({base, suffix}, context.temp_allocator)
	name := base
	k := 2
	for {
		used := false
		for l in d.lines {
			t := strings.trim_space(string(l[:]))
			if strings.contains(t, fmt.tprintf("var %s ", name)) || strings.contains(t, fmt.tprintf("var %s:", name)) || strings.has_suffix(t, fmt.tprintf("var %s", name)) { used = true; break }
		}
		if !used { break }
		name = fmt.tprintf("%s_%d", base, k)
		k += 1
	}
	return name
}

script_owner_node :: proc(path: string) -> ^Node {
	found: ^Node
	walk :: proc(n: ^Node, path: string, found: ^^Node) {
		if found^ == nil && n.script_path == path { found^ = n }
		for c in n.children { walk(c, path, found) }
	}
	if root := scene_root(); root != nil { walk(root, path, &found); if found == nil { found = root } }
	return found
}

// `$Path` text that reaches `n` from the node that owns the open script.
node_ref_text :: proc(owner, n: ^Node) -> string {
	if owner == n { return "self" }
	p := node_rel_path(owner, n)
	simple := true
	for i in 0 ..< len(p) { c := p[i]; if !(is_ident_char(c) || c == '/') { simple = false } }
	return simple ? strings.concatenate({"$", p}, context.temp_allocator) : fmt.tprintf("$\"%s\"", p)
}

insert_decl_line :: proc(d: ^Doc, text: string) {
	idx := 0
	for l, y in d.lines {
		t := strings.trim_space(string(l[:]))
		if strings.has_prefix(t, "extends ") || strings.has_prefix(t, "signal ") || strings.has_prefix(t, "var ") || strings.has_prefix(t, "const ") || strings.has_prefix(t, "@") { idx = y + 1 }
		if strings.has_prefix(t, "func ") { break }
	}
	line := make([dynamic]u8)
	append(&line, ..transmute([]u8)text)
	inject_at(&d.lines, idx, line)
	if d.cy >= idx { d.cy += 1 }
	if d.ay >= idx { d.ay += 1 }
}

script_drop_node :: proc(n: ^Node, mx, my: i32, ctrl, shift: bool) {
	d := ed.doc
	if d == nil || n == nil || n.freed { return }
	owner := script_owner_node(d.path)
	before_edit(d, true)
	x, y := doc_pos_from_mouse(d, code_rect(), mx, my)
	clear(&d.carets)
	place_cursor(d, x, y, false)
	blank := strings.trim_space(string(d.lines[clamp(y, 0, len(d.lines) - 1)][:])) == "" // dropped on an empty line: only declare, do not leave the name alone there
	insert := ""
	switch {
	case ctrl && shift:
		name := node_var_name(n, d, "_path")
		p := owner == n ? "." : node_rel_path(owner, n)
		insert_decl_line(d, fmt.tprintf("@export var %s: String = \"%s\"", name, p))
		insert = name
		set_status("Added @export var %s", name)
	case ctrl:
		name := node_var_name(n, d)
		insert_decl_line(d, fmt.tprintf("@ready var %s = %s", name, node_ref_text(owner, n)))
		insert = name
		set_status("Added @ready var %s", name)
	case:
		insert = node_ref_text(owner, n)
	}
	// the cursor may have moved by a line when the declaration went above it
	d.cy = clamp(d.cy, 0, len(d.lines) - 1)
	d.cx = clamp(d.cx, 0, len(d.lines[d.cy]))
	d.ax, d.ay = d.cx, d.cy
	if !(blank && (ctrl || shift)) { doc_insert(d, insert) }
	ed.code_focus = true
	d.reveal = true
}
