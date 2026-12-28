package editor

import "core:fmt"
import "core:strings"
import "core:unicode/utf8"
import "../engine"
import ks "../kscript"

// What is dropped on the code: a node, a property or a file, written as the script has to write it.

// A path that `$` can have without quotes.
path_is_plain :: proc(path: string) -> bool {
	for i in 0 ..< len(path) { if !is_word_byte(path[i]) && path[i] != '/' && path[i] != '.' { return false } }
	return path != ""
}

// How the script of `owner` names another node: `$Player/Body`, `$"two words"`, `self`.
node_ref_text :: proc(owner, n: ^Node) -> string {
	if owner == n { return "self" }
	path := node_rel_path(owner, n)
	return fmt.tprintf(path_is_plain(path) ? "$%s" : "$\"%s\"", path)
}

// A name for a variable that keeps a node, which nothing in the script has: "HealthBar" -> health_bar, health_bar_2
node_var_name :: proc(n: ^Node, d: ^Doc, suffix := "") -> string {
	sb := strings.builder_make(context.temp_allocator)
	was_small := false
	for r, i in n.name {
		letter := n.name[i:min(i + utf8.rune_size(r), len(n.name))]
		small := strings.to_lower(letter, context.temp_allocator)
		capital := small != letter
		switch {
		case !is_word_byte(n.name[i]): strings.write_byte(&sb, '_')
		case:
			if capital && was_small { strings.write_byte(&sb, '_') }
			strings.write_string(&sb, small)
		}
		was_small = !capital && is_word_byte(n.name[i])
	}
	base := strings.concatenate({strings.to_string(sb), suffix}, context.temp_allocator)
	if _, keyword := ks.keyword_kind(base); keyword || base == "" || (base[0] >= '0' && base[0] <= '9') { base = strings.concatenate({"node_", base}, context.temp_allocator) }
	name := base
	kind := script_kind(d.path)
	for k := 2; ; k += 1 {
		used := engine.find_prop(kind, name) != nil || engine.find_node_method(kind, name) != nil || name in engine.g.interp.globals
		for x in doc_decls(d) { used ||= x.name == name }
		if !used { return name }
		name = fmt.tprintf("%s_%d", base, k)
	}
}

// A line among the ones that declare something, before the functions.
@(private = "file")
declare :: proc(d: ^Doc, text: string) {
	y := 0
	for l, i in d.lines {
		line := string(l[:])
		if strings.has_prefix(line, "func ") { break }
		x, is_decl := decl_in(line)
		if strings.has_prefix(line, "extends ") || strings.has_prefix(line, "@") || (is_decl && !x.inside) { y = i + 1 }
	}
	if y == len(d.lines) { change(d, doc_end(d), doc_end(d), fmt.tprintf("\n%s", text)); return }
	here := cursor(d) == {y, 0}
	end := change(d, {y, 0}, {y, 0}, fmt.tprintf("%s\n", text))
	if here { cursor_to(d, end) } // what comes now goes in the line where it was
}

// The cursor goes to where the mouse is, and what is written there is undone together.
@(private = "file")
drop_here :: proc(mx, my: i32) -> ^Doc {
	d := ed.doc
	if d == nil { return nil }
	clear(&d.carets)
	edit_start(d)
	cursor_to(d, spot_at(d, mx, my))
	ed.code_focus = true
	return d
}

// `$Path`. Ctrl: also a `@ready var` of its own, over the functions. Ctrl+Shift: a `@export var` with its path, for the inspector.
script_drop_node :: proc(n: ^Node, mx, my: i32, ctrl, shift: bool) {
	if n == nil || n.freed { return }
	d := drop_here(mx, my)
	if d == nil { return }
	owner := script_owner_node(d.path)
	line := d.lines[d.cy][:]
	blank := indent_of(line) == len(line) // in an empty line it is only declared: a name alone there says nothing
	text: string
	switch {
	case ctrl && shift:
		text = node_var_name(n, d, "_path")
		declare(d, fmt.tprintf("@export var %s: String = \"%s\"", text, owner == n ? "." : node_rel_path(owner, n)))
		set_status("Added @export var %s", text)
	case ctrl:
		text = node_var_name(n, d)
		declare(d, fmt.tprintf("@ready var %s = %s", text, node_ref_text(owner, n)))
		set_status("Added @ready var %s", text)
	case: text, blank = node_ref_text(owner, n), false
	}
	if !blank { cursor_to(d, change(d, cursor(d), cursor(d), text)) }
}

// The code that reads a property of a node from the open script: `position` in its own, `$Player.position` in another. With a
// variable for it: `player.position`.
prop_code :: proc(n: ^Node, name: string, declared: bool) -> string {
	d := ed.doc
	if d == nil { return name }
	owner := script_owner_node(d.path)
	if owner == n { return name }
	return fmt.tprintf("%s.%s", declared ? node_var_name(n, d) : node_ref_text(owner, n), name)
}

script_drop_prop :: proc(n: ^Node, name: string, mx, my: i32, ctrl: bool) {
	d := drop_here(mx, my)
	if d == nil { return }
	owner := script_owner_node(d.path)
	text := prop_code(n, name, ctrl)
	if ctrl && owner != n {
		var_name := node_var_name(n, d)
		declare(d, fmt.tprintf("@ready var %s = %s", var_name, node_ref_text(owner, n)))
		set_status("Added @ready var %s", var_name)
	}
	cursor_to(d, change(d, cursor(d), cursor(d), text))
}

script_drop_text :: proc(text: string) {
	mx, my: i32
	mouse_state(&mx, &my)
	if d := drop_here(mx, my); d != nil { cursor_to(d, change(d, cursor(d), cursor(d), text)) }
}
