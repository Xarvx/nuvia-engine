package engine

// The channel between a running game and the editor (Debug only; see konsole.odin for when it exists), plus script hot reload.
// Plain files next to `.nuvia/control`:
//   live_tree  game -> editor : the node tree, one node per line (depth, kind, name, x, y, script), tab separated
//   live_cmd   editor -> game : Konsole commands, one per line (the editor edits a position with `set`)
// Nothing here exists in a release build: konsole_decide() gave Off, and the loop never calls live_update.

import "base:runtime"
import "core:fmt"
import "core:path/filepath"
import "core:strings"
import ks "../kscript"

Live :: struct {
	last_tree: string,
	dir:       string,
	mtimes:    map[string]i64, // script path -> modification time when it was last compiled
}
live: Live

live_dir :: proc() -> string {
	if live.dir == "" { live.dir = filepath.dir(g.control_path) }
	return live.dir
}

live_tree_text :: proc() -> string {
	sb := strings.builder_make(context.temp_allocator)
	emit :: proc(sb: ^strings.Builder, n: ^Node, depth: int) {
		if n.freed { return }
		x, y := "", ""
		if is_2d(n) { x, y = fmt.tprintf("%.1f", n.position.x), fmt.tprintf("%.1f", n.position.y) }
		fmt.sbprintf(sb, "%d\t%s\t%s\t%s\t%s\t%s\n", depth, NODE_KIND_NAMES[n.kind], n.name, x, y, n.script_path)
		for c in n.children { emit(sb, c, depth + 1) }
	}
	for c in g.root.children { emit(&sb, c, 0) } // the root itself is not shown: paths start at its children
	return strings.to_string(sb)
}

// Called ~5 times a second from the main loop.
live_update :: proc() {
	if kon.mode != .Debug || g.control_path == "" || g.edit_mode { return }
	dir := live_dir()
	cmd_path := fmt.tprintf("%s/live_cmd", dir)
	if data, ok := read_file(cmd_path, context.temp_allocator); ok {
		remove_file(cmd_path)
		text := string(data)
		for line in strings.split_lines_iterator(&text) { if l := strings.trim_space(line); l != "" { konsole_exec(l) } }
	}
	tree := live_tree_text()
	if tree != live.last_tree {
		set_text(&live.last_tree, tree)
		write_file(fmt.tprintf("%s/live_tree", dir), transmute([]byte)tree)
	}
	live_reload_changed()
	debug_load_breaks()
}

// ---------------- hot reload ----------------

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
		if old, known := live.mtimes[path]; !known { live.mtimes[strings.clone(path)] = t } else if old != t { live.mtimes[path] = t; changed^ = true }
	}
	changed := false
	for path in g.interp.scripts { look(path, &changed) }
	nodes := make([dynamic]^Node, context.temp_allocator)
	scripted(g.root, &nodes)
	for n in nodes { if n.native.instance == nil { look(n.script_path, &changed) } } // it did not compile: it may do now
	if changed { reload_scripts() }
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
					delete(err)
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
	if reloaded + failed > 0 { konsole_log(fmt.tprintf("scripts reloaded: %d%s", reloaded, failed > 0 ? fmt.tprintf(", failed: %d", failed) : "")) }
	return
}
