package engine

import "base:runtime"
import "core:fmt"
import "core:mem/virtual"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:time"
import ks "../kscript"

// Scene files (.nscn, docs/SCENES.md):
//
//   [Node2D] Main                       a node: [Type] Name. 4 spaces more = inside the one above
//       script = "main.ks"              a property: what is on the right is a KScript expression
//       speed = 3.5                     ... or an @export variable of its script
//       [Sprite2D] Player
//           position = Vec2(100, 80)
//       [enemies/slime.nscn] Slime1     everything another scene has, with its root called Slime1
//           position = Vec2(300, 80)    a change in that root
//           $Body.color = "#ff0000"     a change in a node inside it
//           [Label] Tag                 one node more
//           [Sprite2D] Body/Head/Hat    one node more, inside one of that scene
//
// A file is read once and kept: making its nodes again (Game.instantiate) only goes over what was read. What is wrong in it is
// told with its line. When it is a property, a script or a picture, the rest goes on without it, and the editor keeps the
// line to write it back: opening a scene and saving it never loses anything.

Scene_File :: struct {
	path:   string,       // the nodes that come from it keep this same text in `scene_path`
	error:  string,       // why it cannot be used: "slime.nscn:3: missing ']'"
	lines:  []Scene_Line,
	nodes:  int,          // how many of them are nodes
	stamp:  i64,          // when the file read had been written
	looked: time.Tick,    // when it was last compared with the one on disk
	memory: virtual.Arena, // everything above but the path
	whole:  ^Node,        // editor: the scene by itself, to know what the ones that use it change
	whole_rev: int,       // Engine.scenes_rev when it was made
	again:  Again,        // what its own copies make of it (crowd.odin)
}

Scene_Line :: struct {
	num:     int,         // in the file, from 1
	raw:     string,
	is_node: bool,
	node:    int,         // which node it speaks about, counting from the root = 0
	parent:  int,         // of a node: the one that holds it; -1 = none
	kind:    Node_Kind,
	scene:   string,      // of a node: "enemies/slime.nscn", instead of a kind
	path:    string,      // "Body/Head": where, inside what another scene brought
	name:    string,      // of the node, or of the property
	text:    string,      // of the value
	value:   ks.Expression,
	problem: string,      // why the value cannot be read
}

MAX_SCENE_DEPTH :: 32      // scenes inside scenes

// ---------------- reading ----------------

// All it gives lives in context.allocator.
@(private = "file")
scene_read :: proc(src, path: string) -> (lines: []Scene_Line, nodes: int, err: string) {
	list := make([dynamic]Scene_Line, 0, strings.count(src, "\n") + 1)
	open := make([dynamic]int, context.temp_allocator) // the node of each level, down to the last one
	text := strings.trim_prefix(strings.clone(src), "\ufeff") // some editors leave that mark at the start
	num := 0
	for line in strings.split_lines_iterator(&text) {
		num += 1
		l := Scene_Line{num = num, raw = strings.trim_space(line)}
		if l.raw == "" || l.raw[0] == '#' { continue }
		width := 0
		indent: for c in transmute([]u8)line {
			switch c {
			case ' ':  width += 1
			case '\t': width += 4
			case: break indent
			}
		}
		level := width / 4
		switch {
		case width % 4 != 0:    return nil, 0, fmt.tprintf("%s:%d: each level takes 4 spaces, and this line has %d", path, num, width)
		case level > len(open): return nil, 0, fmt.tprintf("%s:%d: bad indentation: it is too far to the right", path, num)
		}
		problem: string
		if l.raw[0] == '[' {
			problem = read_node_line(&l)
			if problem == "" && level == 0 && nodes > 0 { problem = "a scene has one root node, and this is another" }
			resize(&open, level)
			l.node, l.parent = nodes, level > 0 ? open[level - 1] : -1
			append(&open, nodes)
			nodes += 1
		} else if len(open) == 0 {
			problem = "a scene begins with its root node, like this: [Node2D] Main"
		} else {
			problem = read_prop_line(&l)
			l.node = open[max(level, 1) - 1]
		}
		if problem != "" { return nil, 0, fmt.tprintf("%s:%d: %s", path, num, problem) }
		append(&list, l)
	}
	if nodes == 0 { return nil, 0, fmt.tprintf("%s: there are no nodes in it", path) }
	return list[:], nodes, ""
}

@(private = "file")
read_node_line :: proc(l: ^Scene_Line) -> (problem: string) {
	l.is_node = true
	close := strings.index_byte(l.raw, ']')
	if close < 0 { return "missing ']'" }
	what := strings.trim_space(l.raw[1:close])
	l.name = strings.trim_space(l.raw[close + 1:])
	if cut := strings.last_index_byte(l.name, '/'); cut >= 0 { l.path, l.name = l.name[:cut], strings.trim_space(l.name[cut + 1:]) }
	if strings.has_suffix(what, ".nscn") {
		l.scene = strings.clone(normalize_path(what))
		if l.name == "" { l.name = scene_stem(l.scene) }
		return ""
	}
	known: bool
	l.kind, known = node_kind_from_name(what)
	return known ? "" : unknown_kind(what)
}

@(private)
unknown_kind :: proc(what: string) -> string {
	if hint := kind_hint(what); hint != "" { return fmt.tprintf("there is no node type '%s' -> try %s", what, hint) }
	names := NODE_KIND_NAMES
	return fmt.tprintf("there is no node type '%s'%s", what, ks.did_you_mean(what, slice.enumerated_array(&names)))
}

@(private = "file")
read_prop_line :: proc(l: ^Scene_Line) -> (problem: string) {
	rest := l.raw
	if rest[0] == '$' {
		rest = rest[1:]
		end := -1
		if strings.has_prefix(rest, `"`) {
			name := strings.builder_make() // a \ says that what follows is one more letter: Big \"hat\"
			for i := 1; i < len(rest) && end < 0; i += 1 {
				switch {
				case rest[i] == '"': end = i
				case rest[i] == '\\' && i + 1 < len(rest): i += 1; strings.write_byte(&name, rest[i])
				case: strings.write_byte(&name, rest[i])
				}
			}
			if end >= 0 { l.path, rest = strings.to_string(name), rest[end + 1:] }
		} else {
			end = strings.index_any(rest, ".= \t")
			if end >= 0 { l.path, rest = rest[:end], rest[end:] }
		}
		if end < 0 || l.path == "" || !strings.has_prefix(rest, ".") { return "a change inside another scene is written like $Body.color = \"#ff0000\", or $\"Big hat\".color" }
		rest = rest[1:]
	}
	eq := strings.index_byte(rest, '=')
	if eq < 0 { return "this is neither a node, [Type] Name, nor a property, name = value" }
	l.name, l.text = strings.trim_space(rest[:eq]), strings.trim_space(rest[eq + 1:])
	l.value, l.problem = ks.read_expression(l.text, context.allocator)
	if l.problem != "" { l.problem = fmt.aprintf("'%s': %s", l.name, l.problem) }
	return ""
}

// "enemies/slime.nscn" -> "slime"
scene_stem :: proc(path: string) -> string {
	return strings.trim_suffix(path[strings.last_index_byte(path, '/') + 1:], ".nscn")
}

// ---------------- files already read ----------------

// The scene of that path. When it cannot be used, `error` says why. While developing, a file that changed is read again: a
// game looks at most once a second, and the editor only when it calls scenes_refresh().
scene_file :: proc(path: string) -> ^Scene_File {
	p := normalize_path(path)
	f := g.scenes[p]
	for l := loading; f != nil && l != nil; l = l.up { if l.path == p { return f } } // its lines are being looked at right now
	if f != nil && (g.edit_mode || !scene_changed(f, 1)) { return f }
	if f == nil {
		f = new(Scene_File)
		f.path = strings.clone(p)
		g.scenes[f.path] = f
	}
	scene_load_file(f)
	return f
}

@(private = "file")
scene_load_file :: proc(f: ^Scene_File) {
	virtual.arena_destroy(&f.memory)
	f^ = {path = f.path, looked = time.tick_now()}
	g.scenes_rev += 1
	if err := virtual.arena_init_growing(&f.memory, 64 << 10); err != nil { f.error = "there is no memory left"; return }
	context.allocator = virtual.arena_allocator(&f.memory)
	if vfs.pack == nil { f.stamp = file_mtime(fmt.tprintf("%s/%s", vfs.root, f.path)) }
	text, ok := vfs_text(f.path)
	if !ok { f.error = fmt.aprintf("there is no scene %s", f.path); return }
	problem: string
	f.lines, f.nodes, problem = scene_read(text, f.path)
	f.error = strings.clone(problem)
}

// Is the file on disk another one? It is not looked at again until `wait` seconds have gone by.
@(private = "file")
scene_changed :: proc(f: ^Scene_File, wait: f64) -> bool {
	if vfs.pack != nil || time.duration_seconds(time.tick_since(f.looked)) < wait { return false }
	f.looked = time.tick_now()
	return file_mtime(fmt.tprintf("%s/%s", vfs.root, f.path)) != f.stamp
}

// Editor: has any of the scenes in use changed on disk?
scenes_changed :: proc() -> bool {
	for _, f in g.scenes { if scene_changed(f, 0) { return true } }
	return false
}

// The same for one of them.
scene_is_old :: proc(path: string) -> bool {
	f := g.scenes[path]
	return f != nil && scene_changed(f, 0)
}

// Reads again the ones that changed. What the open scene changes in them is worked out against what was read before, so the
// editor writes it down first (scene_to_string) and makes it again after this.
scenes_refresh :: proc() {
	for _, f in g.scenes { if scene_changed(f, 0) { scene_load_file(f) } }
}

@(private)
scenes_trace :: proc() { for _, f in g.scenes { if f.whole != nil { ks.gc_mark_value(&f.whole.native) } } }

// They belong to the project: another one starts without them.
scenes_forget :: proc() {
	for _, f in g.scenes { virtual.arena_destroy(&f.memory); delete(f.path); free(f) }
	delete(g.scenes)
	g.scenes = nil
}

// ---------------- making the nodes ----------------

// What is being loaded, for the messages; the scene that brought it, in `up`.
Loading :: struct { path: string, line: int, up: ^Loading, frames: int, read: ^map[string]bool }
@(private) loading: ^Loading

@(private = "file")
once: struct { on: bool, read: map[string]bool }

// Editor: between scripts_once(true) and scripts_once(false) several scenes are loaded, and each script is read once for all of them.
scripts_once :: proc(on: bool) {
	once = {on, {}}
	once.read.allocator = context.temp_allocator
}
@(private = "file") scene_nodes: int // made so far

// Reads a scene and makes its nodes. Nothing of it runs yet: `_ready` comes when they enter the tree.
load_scene :: proc(path: string) -> (root: ^Node, err: string) {
	f := scene_file(path)
	if g.edit_mode { return scene_make(f) } // the scene to edit: its nodes are its own
	return scene_instance(f)
}

// The same for a text. `path` is only for the messages.
parse_scene :: proc(src, path: string) -> (root: ^Node, err: string) {
	memory: virtual.Arena
	if virtual.arena_init_growing(&memory, 64 << 10) != nil { return nil, "there is no memory left" }
	defer virtual.arena_destroy(&memory)
	f := Scene_File{path = path}
	{
		context.allocator = virtual.arena_allocator(&memory)
		f.lines, f.nodes, f.error = scene_read(src, path)
	}
	return scene_make(&f)
}

// Editor: a scene to put inside the one that is open.
instance_scene :: proc(path: string) -> (root: ^Node, err: string) { return scene_instance(scene_file(path)) }

// Is `other` that scene, or one of those it has inside, at any depth?
scene_uses :: proc(path, other: string) -> bool {
	look :: proc(path, other: string, seen: ^map[string]bool) -> bool {
		if path == other { return true }
		if path in seen^ { return false }
		seen[path] = true
		for l in scene_file(path).lines { if l.scene != "" && look(l.scene, other, seen) { return true } }
		return false
	}
	seen := make(map[string]bool, context.temp_allocator)
	return look(normalize_path(path), normalize_path(other), &seen)
}

// Editor: what a scene brought stays, as if it had been made here. `top` is the node that has it all inside.
scene_detach :: proc(top: ^Node) {
	free_them :: proc(n, top: ^Node) {
		for c in n.children {
			if c.from == top { c.from = top.from }
			free_them(c, top)
		}
	}
	free_them(top, top)
	top.scene_path = ""
}

// The node of the open scene that brought this one, or itself when it was made here.
scene_top :: proc(n: ^Node) -> ^Node {
	top := n
	for top.from != nil { top = top.from }
	return top
}

// The nodes of a scene that is used from another one, or by a script.
@(private = "file")
scene_instance :: proc(f: ^Scene_File) -> (root: ^Node, err: string) {
	root, err = scene_make(f)
	if err != "" { return }
	root.scene_path = f.path
	if g.edit_mode { for c in root.children { mark_from(c, root) } }
	return
}

@(private = "file")
mark_from :: proc(n, root: ^Node) {
	if n.from == nil { n.from = root }
	for c in n.children { mark_from(c, root) }
}

@(private = "file")
scene_make :: proc(f: ^Scene_File) -> (root: ^Node, err: string) {
	if f.error != "" { return nil, f.error }
	read: map[string]bool // the scripts that have been read for this scene and for the ones inside
	read.allocator = context.temp_allocator
	here := Loading{path = f.path, up = loading, frames = len(g.interp.frames), read = loading != nil ? loading.read : once.on ? &once.read : &read}
	levels := 0
	for l := loading; l != nil; l = l.up {
		levels += 1
		if l.path != f.path && levels < MAX_SCENE_DEPTH { continue }
		chain := strings.builder_make(context.temp_allocator)
		write_chain(&chain, loading, l)
		return nil, fmt.tprintf("a scene cannot be inside itself: %s > %s", strings.to_string(chain), f.path)
	}
	if loading == nil { scene_nodes = 0 }
	loading = &here
	defer loading = here.up

	made := make([]^Node, f.nodes, context.temp_allocator)
	for &l in f.lines {
		here.line = l.num
		if !l.is_node { scene_apply(made[l.node], &l); continue }
		scene_nodes += 1
		if scene_nodes > MAX_NODES { return nil, fmt.tprintf("%s:%d: too many nodes: more than %d", f.path, l.num, MAX_NODES) }
		if !g.edit_mode && nodes_full() { return nil, fmt.tprintf("%s:%d: %s", f.path, l.num, TOO_MANY_NODES) }
		n := l.scene != "" ? scene_inside(&l) : node_new(l.kind, l.name)
		if l.scene == "" && l.name != "" { if bad := node_rename(n, l.name); bad != "" { warn("the name %s", bad) } }
		made[l.node] = n
		if l.parent < 0 { root = n; continue }
		parent := made[l.parent]
		if l.path != "" {
			if p := node_get(parent, l.path); p != nil { parent = p } else { warn("%s: '%s' goes directly in it", nothing_at(parent, l.path), l.name) }
		}
		if bad := node_add_child(parent, n); bad != "" { warn("'%s' is left out: %s", l.name, bad) }
	}
	return root, ""
}

@(private = "file")
write_chain :: proc(sb: ^strings.Builder, from, last: ^Loading) {
	if from != last { write_chain(sb, from.up, last); strings.write_string(sb, " > ") }
	strings.write_string(sb, from.path)
}

// A line like `[enemies/slime.nscn] Slime1`. If that scene cannot be used there is an empty node in its place.
@(private = "file")
scene_inside :: proc(l: ^Scene_Line) -> ^Node {
	f := scene_file(l.scene)
	n, err := scene_instance(f)
	if err != "" {
		tell(true, "%s", err)
		n = node_new(.Node2D, l.name)
		n.scene_path = f.path
	}
	if bad := node_rename(n, l.name); bad != "" { warn("the name %s", bad) }
	return n
}

@(private = "file")
nothing_at :: proc(n: ^Node, path: string) -> string {
	at, rest := n, path
	for part in strings.split_iterator(&rest, "/") {
		next := node_get(at, part)
		if next != nil { at = next; continue }
		names := make([]string, len(at.children), context.temp_allocator)
		for c, i in at.children { names[i] = c.name }
		return fmt.tprintf("'%s' has nothing at '%s'%s", n.name, path, ks.did_you_mean(part, names))
	}
	return fmt.tprintf("'%s' has nothing at '%s'", n.name, path)
}

@(private = "file")
scene_apply :: proc(owner: ^Node, l: ^Scene_Line) {
	n, problem := owner, l.problem
	if l.path != "" {
		n = node_get(owner, l.path)
		if n == nil { problem = nothing_at(owner, l.path) }
	}
	if problem == "" {
		v: ks.Value
		v, problem = ks.expression_value(&g.interp, &l.value)
		if problem != "" { problem = fmt.tprintf("'%s': %s", l.name, problem) } else { problem = scene_set(n, l.name, v, l.text) }
	}
	if problem == "" { return }
	tell(l.name == "script", "%s", problem)
	if g.edit_mode && !(l.name == "script" && n != nil && n.script_path != "") { append(&owner.lost, strings.clone(l.raw)) } // a script that does not compile is still its script
}

// Gives a node a property as a scene file does: also its script, and the @export variables of it. `text` is the value as it is
// written. It gives "", or what is wrong.
@(private = "file")
scene_set :: proc(n: ^Node, key: string, v: ks.Value, text: string) -> (problem: string) {
	if key == "script" {
		path, ok := v.(string)
		return ok ? attach_script(n, path) : fmt.tprintf("'script' %s", ks.must_be("the path of a .ks file", v))
	}
	found: bool
	found, problem = node_set(n, key, v)
	if found { return problem != "" ? fmt.tprintf("'%s' %s", key, problem) : "" }

	names := make([dynamic]string, context.temp_allocator)
	node_vtable.names(&n.native, &names)
	if n.script_path == "" { return fmt.tprintf("%s has no '%s'%s", ks.a_or_an(NODE_KIND_NAMES[n.kind]), key, ks.did_you_mean(key, names[:])) }
	script, compiled := g.interp.scripts[n.script_path]
	if !compiled { keep_script_var(n, key, text); return "" } // it will be there when the script can be read
	if _, exported := ks.export_type(script, key); !exported {
		if _, there := script.lookup[key]; there { return fmt.tprintf("'%s' of %s can only have a value here with @export before its var", key, n.script_path) }
		clear(&names)
		for m in script.members { if m.exported { append(&names, m.name) } }
		return fmt.tprintf("neither %s nor %s has '%s'%s", ks.a_or_an(NODE_KIND_NAMES[n.kind]), n.script_path, key, ks.did_you_mean(key, names[:]))
	}
	if inst := n.native.instance; inst != nil {
		if bad, _ := ks.set_export(&g.interp, inst, key, ks.detach_value(v)); bad != "" { return bad }
	} else if bad := ks.export_problem(script, key, v); bad != "" { return bad }
	keep_script_var(n, key, text)
	return ""
}

keep_script_var :: proc(n: ^Node, key, text: string) {
	if n.script_vars == nil { n.script_vars = make(map[string]string) }
	if old, had := &n.script_vars[key]; had { set_text(old, text) } else { n.script_vars[strings.clone(key)] = strings.clone(text) }
}

forget_script_var :: proc(n: ^Node, key: string) {
	if key not_in n.script_vars { return }
	k, v := delete_key(&n.script_vars, key)
	delete(k); delete(v)
}

// The same for a value that somebody writes: the inspector, the Konsole.
set_scene_property :: proc(n: ^Node, key, text: string) -> (problem: string) {
	v, err := ks.eval_expression(&g.interp, text)
	return err != "" ? err : scene_set(n, key, v, text)
}

// ---------------- scripts ----------------

// Gives a node its script; "" = none. While editing it is read, to know its variables, but never runs. When it cannot be read
// the node keeps the path: it will have it when it is right (live.odin).
attach_script :: proc(n: ^Node, path: string) -> (problem: string) {
	p := normalize_path(path)
	if n.script_path != "" && n.script_path != p { // the values were for the other one
		for k, v in n.script_vars { delete(k); delete(v) }
		clear(&n.script_vars)
	}
	set_text(&n.script_path, p)
	n.native.instance = nil
	tree_changed()
	if p == "" { return "" }
	script: ^ks.Script
	script, problem = read_script(p)
	if problem != "" { return }
	if !script_fits(script.extends, n.kind) {
		if _, known := node_kind_from_name(script.extends); known {
			warn("%s is for %s (extends %s), and '%s' is %s", p, ks.a_or_an(script.extends), script.extends, n.name, ks.a_or_an(NODE_KIND_NAMES[n.kind]))
		} else { warn("%s: extends %s: %s", p, script.extends, unknown_kind(script.extends)) }
	}
	if !g.edit_mode { ks.instantiate(&g.interp, script, &n.native) }
	return ""
}

// The script of that path, ready to use. The editor reads it again for each scene it loads: it may have changed.
read_script :: proc(path: string) -> (script: ^ks.Script, problem: string) {
	known: bool
	script, known = g.interp.scripts[path]
	if known && (!g.edit_mode || (loading != nil && loading.read[path])) { return }
	there: bool
	script, problem, there = compile_file(path)
	if !there { return nil, fmt.tprintf("there is no script %s", path) }
	if problem == "" && loading != nil { loading.read[script.path] = true }
	return
}

// The script of that path as its file is now, and what is wrong with it.
compile_file :: proc(path: string) -> (script: ^ks.Script, problem: string, there: bool) {
	src := vfs_text(path) or_return
	err: string
	{
		context.allocator = runtime.default_allocator() // it is for all the nodes that have it
		script, err = ks.compile(&g.interp, src, path)
	}
	if err != "" { defer delete(err, runtime.default_allocator()); return nil, fmt.tprintf("%s", err), true }
	if !g.edit_mode { tell_never_called(script, src) }
	return script, "", true
}

tell_never_called :: proc(script: ^ks.Script, src: string) {
	for fn in script.order { if why, sure := never_called(fn.name, src); sure { warn("%s:%d: %s", script.path, fn.line, why) } }
}

// The functions of a script that the engine calls by itself.
CALLED := []string{"_ready", "_process", "_physics_process", "_exit_tree"}

// What is wrong with a function that nobody calls and was meant to be one of those: "_proces", "_Ready", or what other engines call them.
// `sure` = it cannot be for somebody else.
never_called :: proc(name, src: string) -> (why: string, sure: bool) {
	for c in CALLED { if name == c { return } }
	is, how := "", ""
	switch name {
	case "_input", "_unhandled_input", "_unhandled_key_input", "_gui_input": how = "a key is asked for in _process(delta), with Input.is_action_just_pressed(\"jump\")"
	case "_init", "__init__", "_enter_tree", "_start", "_awake", "Start", "Awake": is = "_ready"
	case "_update", "Update", "LateUpdate":      is = "_process"
	case "_integrate_forces", "FixedUpdate":     is = "_physics_process"
	case "OnDestroy", "OnDisable", "_notification": is = "_exit_tree"
	case: if name[0] == '_' || same_letters(name) { is = ks.closest(name, CALLED) }
	}
	if is == "" && how == "" && !strings.has_prefix(name, "_on_") { return }
	if words_like(src, name) > 1 { return } // somebody uses it
	switch {
	case how != "": return fmt.tprintf("nobody calls %s(): %s", name, how), true
	case is != "":  return fmt.tprintf("nobody calls %s(): did you mean %s()?", name, is), name[0] == '_' || !same_letters(name)
	}
	return fmt.tprintf("nobody calls %s(): connect it to its signal in _ready(), like this: $Button.pressed.connect(%s)", name, name), false
}

// ready, Ready, physicsProcess: one of the four, but for its _ and its capitals.
@(private = "file")
same_letters :: proc(name: string) -> bool {
	plain :: proc(s: string) -> string { t, _ := strings.remove_all(strings.to_lower(s, context.temp_allocator), "_", context.temp_allocator); return t }
	for c in CALLED { if plain(name) == plain(c) { return true } }
	return false
}

// How many times that word is in a text.
@(private = "file")
words_like :: proc(text, word: string) -> (count: int) {
	letter :: proc(s: string, i: int) -> bool { return i >= 0 && i < len(s) && (s[i] == '_' || s[i] >= 0x80 || (s[i] | 32 >= 'a' && s[i] | 32 <= 'z') || (s[i] >= '0' && s[i] <= '9')) }
	for at := 0; at < len(text); {
		i := strings.index(text[at:], word)
		if i < 0 { break }
		at += i
		if !letter(text, at - 1) && !letter(text, at + len(word)) { count += 1 }
		at += len(word)
	}
	return
}

// `extends` says which nodes a script is for.
script_fits :: proc(extends: string, kind: Node_Kind) -> bool {
	switch extends {
	case "", "Node": return true
	case "Node2D":   return kind in KINDS_2D
	case "Node3D":   return kind in KINDS_3D
	}
	k, known := node_kind_from_name(extends)
	return known && k == kind
}

// ---------------- the scene of the game ----------------

// Goes to another scene. If it cannot be loaded, the one there was stays.
change_scene :: proc(path: string) -> bool {
	scene, err := load_scene(path)
	if err != "" { tell(true, "%s", err); return false }
	g.silent = true
	for c in slice.clone(g.root.children[:], context.temp_allocator) { if !c.autoload { node_destroy(c) } }
	g.silent = false
	physics2d_reset()
	physics3d_reset()
	g.game_paused, g.speed = false, 1
	node_add_child(g.root, scene)
	return true
}

// Names a project cannot give to an autoload: "" = this one is good.
autoload_name_problem :: proc(name: string) -> string {
	if !ks.is_name(name) { return "it has to be a single word: letters, numbers and _, not starting with a number" }
	if name in g.interp.globals { return "the engine already has something with that name" }
	return ""
}

// Makes the autoloads of the project, in its order. Each one is a global with its name: `Score.points`.
autoloads_start :: proc() {
	for a in g.project.autoloads {
		if bad := autoload_name_problem(a.name); bad != "" { tell(true, "autoload '%s': %s", a.name, bad); continue }
		n: ^Node
		if strings.has_suffix(a.path, ".nscn") {
			err: string
			n, err = load_scene(a.path)
			if err != "" { tell(true, "autoload '%s': %s", a.name, err); continue }
			node_rename(n, a.name)
		} else {
			script, bad := read_script(normalize_path(a.path))
			if bad != "" { tell(true, "autoload '%s': %s", a.name, bad); continue }
			kind, _ := node_kind_from_name(script.extends)
			n = node_new(kind, a.name)
			attach_script(n, a.path)
		}
		n.autoload = true
		ks.set_global(&g.interp, a.name, &n.native)
		node_add_child(g.root, n)
	}
}

// ---------------- writing ----------------
//
// Only what is not as in a node just made: files stay small and easy to compare. For the nodes that another scene brought,
// only what is not as in that scene.

scene_to_string :: proc(root: ^Node, allocator := context.allocator) -> string {
	w := Writer{sb = strings.builder_make(allocator), own = root.from}
	write_node(&w, root, 0, "")
	return strings.to_string(w.sb)
}

// One node with everything inside, as a scene of its own.
node_to_string :: proc(n: ^Node) -> string { return scene_to_string(n, context.temp_allocator) }

save_scene :: proc(root: ^Node, path: string) -> bool {
	p := normalize_path(path)
	if !write_file_whole(fmt.tprintf("%s/%s", vfs.root, p), transmute([]byte)node_to_string(root)) { return false }
	if f := g.scenes[p]; f != nil { scene_load_file(f) } // what was known of it is old
	return true
}

// A scene as its own file has it, for the editor to compare. nil = that file cannot be used.
scene_whole :: proc(path: string) -> ^Node {
	f := scene_file(path)
	if f.error != "" { return nil }
	if f.whole == nil || f.whole_rev != g.scenes_rev {
		was := loading
		loading = nil
		f.whole, _ = scene_instance(f)
		loading = was
		f.whole_rev = g.scenes_rev // that may have read some more
	}
	return f.whole
}

// How a node was before anybody changed it here: as the scene that brought it says, or just made.
node_base :: proc(n: ^Node) -> ^Node {
	top := scene_top(n)
	if top.scene_path != "" {
		if whole := scene_whole(top.scene_path); whole != nil {
			if n == top { return whole }
			if b := node_get(whole, node_own_path(top, n)); b != nil && b.kind == n.kind { return b }
		}
	}
	return default_node(n.kind)
}

@(private = "file")
Writer :: struct {
	sb:   strings.Builder,
	own:  ^Node, // `from` of the nodes that are written whole; of the rest, only the changes
	keys: [dynamic]string, // written for the node at hand
}

@(private = "file")
written_whole :: proc(w: ^Writer, n: ^Node) -> bool { return n.from == nil || n.from == w.own }

@(private = "file")
write_node :: proc(w: ^Writer, n: ^Node, depth: int, inside: string) {
	pad(w, depth)
	fmt.sbprintf(&w.sb, "[%s] %s%s%s\n", n.scene_path != "" ? n.scene_path : NODE_KIND_NAMES[n.kind], inside, inside != "" ? "/" : "", n.name)
	base := default_node(n.kind)
	whole: ^Node
	if n.scene_path != "" { whole = scene_whole(n.scene_path) }
	if whole != nil && whole.kind == n.kind { base = whole }
	write_props(w, n, base, depth + 1, "")
	Added :: struct { n: ^Node, inside: string }
	added := make([dynamic]Added, context.temp_allocator)
	changes :: proc(w: ^Writer, n, base: ^Node, depth: int, at: string, added: ^[dynamic]Added) {
		for c in n.children {
			if c.freed { continue }
			if written_whole(w, c) { if at != "" { append(added, Added{c, at}) }; continue }
			name := node_own_name(c)
			path := at == "" ? name : fmt.tprintf("%s/%s", at, name)
			b := base != nil ? node_find_child(base, name) : nil
			if b != nil && b.kind == c.kind { write_props(w, c, b, depth, path) }
			changes(w, c, b, depth, path, added)
		}
	}
	if whole != nil { changes(w, n, whole, depth + 1, "", &added) }
	for line in n.lost { if !already_written(w, line) { pad(w, depth + 1); strings.write_string(&w.sb, line); strings.write_byte(&w.sb, '\n') } }
	for c in n.children { if !c.freed && written_whole(w, c) { write_node(w, c, depth + 1, "") } }
	for a in added { write_node(w, a.n, depth + 1, a.inside) }
}

// A line that meant nothing when it was read is old when what it says has been written since.
@(private = "file")
already_written :: proc(w: ^Writer, line: string) -> bool {
	eq := strings.index_byte(line, '=')
	if eq < 0 { return false }
	for k in w.keys { if k == strings.trim_space(line[:eq]) { return true } }
	return false
}

@(private = "file")
pad :: proc(w: ^Writer, depth: int) { for _ in 0 ..< depth { strings.write_string(&w.sb, "    ") } }

@(private = "file")
write_key :: proc(w: ^Writer, depth: int, at, key: string) {
	pad(w, depth)
	from := len(w.sb.buf)
	if at != "" { write_scene_path(&w.sb, at) }
	strings.write_string(&w.sb, key)
	append(&w.keys, strings.clone(string(w.sb.buf[from:]), context.temp_allocator))
	strings.write_string(&w.sb, " = ")
}

// `$Body/Head.`, or `$"Big hat".` when the names have more than letters.
@(private = "file")
write_scene_path :: proc(sb: ^strings.Builder, path: string) {
	plain := true
	for c in transmute([]u8)path { plain &&= c == '_' || c == '/' || c >= 128 || (c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') }
	if plain { fmt.sbprintf(sb, "$%s.", path); return }
	strings.write_string(sb, `$"`)
	for c in transmute([]u8)path {
		if c == '"' || c == '\\' { strings.write_byte(sb, '\\') }
		strings.write_byte(sb, c)
	}
	strings.write_string(sb, `".`)
}

// The properties in which `n` is not like `base`. at = where it is inside the scene that brought it, "" = it is written whole.
@(private = "file")
write_props :: proc(w: ^Writer, n, base: ^Node, depth: int, at: string) {
	if at == "" { w.keys = make([dynamic]string, context.temp_allocator) }
	same_script := n.script_path == base.script_path
	if !same_script { write_key(w, depth, at, "script"); ks.write_quoted(&w.sb, n.script_path); strings.write_byte(&w.sb, '\n') }
	if len(n.script_vars) > 0 {
		names := make([dynamic]string, 0, len(n.script_vars), context.temp_allocator)
		for k, v in n.script_vars { if old, had := base.script_vars[k]; !same_script || !had || old != v { append(&names, k) } }
		slice.sort(names[:])
		for k in names { write_key(w, depth, at, k); strings.write_string(&w.sb, n.script_vars[k]); strings.write_byte(&w.sb, '\n') }
	}
	animated := false
	for &p in PROPS {
		if n.kind not_in p.kinds || p.flags & {.Read, .Unsaved} != {} || p.type == .Signal { continue }
		if n.kind == .Mesh3D && p.name == "size" { write_morphs(w, n, base, depth, at) } // after the model and its animation
		same := prop_same(n, base, &p)
		switch p.name { // the ones that depend on others
		case "animation": animated = !same
		case "playing": // setting the animation starts it
			same = n.playing == (animated ? n.animation != "" : base.playing)
		case "frame": same ||= n.animation != "" // it is the animation that moves it
		case "position": same ||= menu_of(n) != nil // its menu says where it is
		case "map_offset", "map": // the text begins at the offset: one is not enough without the other
			same = tm_same(n, base) || (p.name == "map_offset" && tm_offset(n) == base.map_offset)
		}
		if same { continue }
		write_key(w, depth, at, p.name)
		prop_write(&w.sb, n, &p)
		strings.write_byte(&w.sb, '\n')
	}
}

@(private = "file")
write_morphs :: proc(w: ^Writer, n, base: ^Node, depth: int, at: string) {
	for v in n.morph_values {
		was, _ := node_get_morph(base, v.name)
		if v.value == was { continue }
		write_key(w, depth, at, fmt.tprintf("%s%s", MORPH_PREFIX, v.name))
		ks.write_number(&w.sb, f64(v.value), 32)
		strings.write_byte(&w.sb, '\n')
	}
}

// ---------------- names that repeat ----------------

// The name that finds this node and none of its brothers: "Coin", and "Coin#2" for the second one called like that.
node_own_name :: proc(n: ^Node) -> string {
	if n.parent == nil { return n.name }
	place := 1
	for c in n.parent.children {
		if c == n { break }
		if !c.freed && c.name == n.name { place += 1 }
	}
	return place == 1 ? n.name : fmt.tprintf("%s#%d", n.name, place)
}

// The path from `top` to a node inside it that finds that one and no other.
node_own_path :: proc(top, n: ^Node) -> string {
	parts := make([dynamic]string, context.temp_allocator)
	for p := n; p != nil && p != top; p = p.parent { append(&parts, node_own_name(p)) }
	slice.reverse(parts[:])
	return strings.join(parts[:], "/", context.temp_allocator)
}

// The node that a line of the text of a scene speaks about, as its root would find it. "" = the root, or that text is not a scene.
scene_node_at :: proc(text: string, num: int) -> string {
	at := ""
	for l in scene_nodes_at(text) { if l.num > num { break }; at = l.node }
	return at
}

// The same of all the lines that say something. (In the temp allocator.)
scene_nodes_at :: proc(text: string) -> []struct { num: int, node: string } {
	context.allocator = context.temp_allocator
	out: [dynamic]struct { num: int, node: string }
	lines, nodes, _ := scene_read(text, "")
	paths := make([]string, nodes)
	times := make(map[string]int) // the second one with the same name is Coin#2
	inside :: proc(up, path: string) -> string { return up == "" || path == "" ? strings.concatenate({up, path}) : strings.concatenate({up, "/", path}) }
	for l in lines {
		if l.is_node && l.node > 0 {
			path := inside(paths[l.parent], inside(l.path, l.name))
			times[path] += 1
			paths[l.node] = times[path] > 1 ? fmt.aprintf("%s#%d", path, times[path]) : path
		}
		append(&out, struct { num: int, node: string }{l.num, l.is_node ? paths[l.node] : inside(paths[l.node], l.path)})
	}
	return out[:]
}

// "Coin#2" -> the second child called "Coin"
@(private)
node_find_repeated :: proc(parent: ^Node, name: string) -> ^Node {
	cut := strings.last_index_byte(name, '#')
	if cut <= 0 { return nil }
	place, ok := strconv.parse_int(name[cut + 1:], 10)
	if !ok || place < 2 { return nil }
	for c in parent.children {
		if c.freed || c.name != name[:cut] { continue }
		place -= 1
		if place == 0 { return c }
	}
	return nil
}
