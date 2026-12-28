package engine

// The channel between a running game and the editor that started it (Debug only; see konsole.odin for when it exists), and the
// scripts that change while it runs.
//
// It is plain files in `.nuvia/`, beside the one that `--control` names. Each one is written whole (write_file_whole) and always
// by the same one of the two, so what is read is never half of something:
//   control    editor -> game : "run" or "pause"; and "tree" while somebody is looking at the nodes
//   live_cmd   editor -> game : what it has to do, one per line (live_obey). The game removes it when it has it, and only then
//                               the editor writes another one: nothing is lost, and nothing is done twice
//   live_tree  game -> editor : the nodes, one per line: depth, type, name, position and script, tab separated
//   dbg_...                   : the debugger (debug.odin)
// Nothing here exists in a release build: konsole_decide() gave Off, and live_update goes no further.

import "base:runtime"
import "core:fmt"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import SDL "vendor:sdl2"
import ks "../kscript"

Live :: struct {
	due:     u64,            // when the files are looked at again
	dir:     string,
	control: string,         // what the editor said the last time
	watched: bool,           // somebody is looking at the nodes
	tree:    string,         // what `live_tree` says
	seen:    map[string]i64, // script -> the date of its file when it was compiled
}
live: Live

LIVE_EVERY :: 200 // ms

live_file :: proc(name: string) -> string {
	if live.dir == "" { live.dir = filepath.dir(g.control_path) }
	return fmt.tprintf("%s/%s", live.dir, name)
}

// Every frame, but it only does something a few times a second.
live_update :: proc() {
	if g.edit_mode { return }
	now := SDL.GetTicks64()
	if now < live.due { return }
	live.due = now + LIVE_EVERY
	if g.control_path != "" { live_control() }
	if kon.mode != .Debug { return }
	live_reload_changed()
	if g.control_path == "" { return }
	live_take()
	live_show()
	debug_load_breaks()
}

// What the editor says once: afterwards the Konsole may say something else.
@(private = "file")
live_control :: proc() {
	data, ok := read_file(g.control_path, context.temp_allocator)
	if !ok || string(data) == live.control { return }
	set_text(&live.control, string(data))
	words := strings.fields(live.control, context.temp_allocator)
	user_pause(slice.contains(words, "pause"))
	live.watched = slice.contains(words, "tree")
}

// The editor, or the Konsole, stops everything: the window keeps showing the last frame.
user_pause :: proc(on: bool) { g.user_paused = on; audio_follow() }

// If the file could not be removed it would be read again, so nothing is done until it can.
@(private = "file")
live_take :: proc() {
	path := live_file("live_cmd")
	data, ok := read_file(path, context.temp_allocator)
	if !ok || !remove_file(path) { return }
	text := string(data)
	for line in strings.split_lines_iterator(&text) { live_obey(line) }
}

// "reload"; or "set", the path of a node, a property, and what it is now as a script would write it (tab separated).
@(private = "file")
live_obey :: proc(line: string) {
	f := strings.split_n(line, "\t", 4, context.temp_allocator)
	switch f[0] {
	case "reload": live_reload(true)
	case "set":
		if len(f) < 4 { return }
		n := node_get(g.root, f[1])
		if n == nil { return } // it is gone by now
		if _, problem := node_set_written(n, f[2], f[3]); problem != "" { warn("%s.%s: %s", f[1], f[2], problem) }
	}
}

// Gives a property, or a variable of the script of the node, what an expression is worth.
node_set_written :: proc(n: ^Node, property, expression: string) -> (v: ks.Value, problem: string) {
	v, problem = ks.eval_expression(&g.interp, expression)
	if problem != "" { return }
	ks.native_set(&g.interp, &n.native, property, v, 0)
	if g.interp.failed {
		problem = strings.clone(g.interp.error, context.temp_allocator)
		delete(g.interp.error, g.interp.memory)
		g.interp.failed, g.interp.error = false, ""
	}
	return
}

@(private = "file")
live_show :: proc() {
	if !live.watched { return }
	sb := strings.builder_make(context.temp_allocator)
	for c in g.root.children { live_write(&sb, c, 0) } // the root is not there: the paths begin at its children
	if strings.to_string(sb) == live.tree { return }
	set_text(&live.tree, strings.to_string(sb))
	write_file_whole(live_file("live_tree"), transmute([]byte)live.tree)
}

@(private = "file")
live_write :: proc(sb: ^strings.Builder, n: ^Node, depth: int) {
	if n.freed { return }
	fmt.sbprintf(sb, "%d\t%s\t%s\t", depth, NODE_KIND_NAMES[n.kind], n.name)
	if is_2d(n) { p := n.position; live_numbers(sb, p[:]) } else if is_3d(n) { p := n.pos3; live_numbers(sb, p[:]) }
	fmt.sbprintf(sb, "\t%s\n", n.script_path)
	for c in n.children { live_write(sb, c, depth + 1) }
}

@(private = "file")
live_numbers :: proc(sb: ^strings.Builder, p: []f32) {
	for x, i in p {
		if i > 0 { strings.write_byte(sb, ' ') }
		ks.write_number(sb, f64(x), 32)
	}
}

// ---------------- the scripts that change ----------------

// The nodes with a script, whether it could be read or not.
@(private = "file")
scripted :: proc(n: ^Node, out: ^[dynamic]^Node) {
	if n.freed { return }
	if n.script_path != "" { append(out, n) }
	for c in n.children { scripted(c, out) }
}

// Compiles again the scripts of the running tree when the file of one changes (only while developing).
live_reload_changed :: proc() {
	if vfs.pack != nil { return }
	look :: proc(path: string, changed: ^bool) {
		t := file_mtime(fmt.tprintf("%s/%s", vfs.root, path))
		if t == 0 { return }
		if old, known := live.seen[path]; !known { live.seen[strings.clone(path)] = t } else if old != t { live.seen[path] = t; changed^ = true }
	}
	changed := false
	for path in g.interp.scripts { look(path, &changed) }
	nodes := make([dynamic]^Node, context.temp_allocator)
	scripted(g.root, &nodes)
	for n in nodes { if n.native.instance == nil { look(n.script_path, &changed) } } // it did not compile: it may do now
	if changed { live_reload(false) }
}

// Somebody has asked for it: then it is said also when there was nothing to do.
live_reload :: proc(asked: bool) {
	reloaded, failed := reload_scripts()
	text: string
	switch {
	case failed > 0:        text = fmt.tprintf("scripts reloaded: %d, with errors: %d", reloaded, failed)
	case reloaded > 0:      text = fmt.tprintf("scripts reloaded: %d", reloaded)
	case asked:             text = "no script has changed"
	case: return
	}
	fmt.println(text)
	konsole_log(text)
}

reload_scripts :: proc() -> (reloaded, failed: int) {
	nodes := make([dynamic]^Node, context.temp_allocator)
	scripted(g.root, &nodes)
	fresh := make(map[string]^ks.Script, context.temp_allocator) // nil = it cannot be used
	for n in nodes {
		if n.freed { continue }
		s, done := fresh[n.script_path]
		if !done {
			old := g.interp.scripts[n.script_path]
			if src, ok := vfs_read_temp(n.script_path); ok {
				err: string
				{
					context.allocator = runtime.default_allocator() // as in read_script()
					s, err = ks.compile(&g.interp, string(src), n.script_path)
				}
				if err != "" {
					failed += 1
					g.interp.on_error(fmt.tprintf("%s%s", err, old != nil ? " (the old version keeps running)" : ""))
					delete(err, runtime.default_allocator())
				} else if s != old { reloaded += 1 }
			}
			fresh[n.script_path] = s
		}
		inst := n.native.instance
		if s == nil || (inst != nil && inst.script == s) { continue }
		if inst != nil { ks.hot_swap(&g.interp, inst, s); continue }
		// it starts now: with what the scene says, as if it had been there from the beginning
		vars := make(map[string]string, context.temp_allocator)
		for k, text in n.script_vars { vars[k] = strings.clone(text, context.temp_allocator) }
		if attach_script(n, n.script_path) != "" { continue }
		for k, text in vars { if bad := set_scene_property(n, k, text); bad != "" { warn("%s: %s", n.name, bad) } }
		if n.in_tree {
			ks.run_ready_vars(&g.interp, n.native.instance)
			ks.call_method(&g.interp, n.native.instance, "_ready")
		}
	}
	return
}
