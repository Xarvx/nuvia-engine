package engine

// The channel between a running game and the editor (Debug only; see konsole.odin for when it exists), plus script hot reload.
// Plain files next to `.nuvia/control`:
//   live_tree  game -> editor : the node tree, one node per line (depth, kind, name, x, y, script), tab separated
//   live_cmd   editor -> game : Konsole commands, one per line (the editor edits a position with `set`)
// Nothing here exists in a release build: konsole_decide() gave Off, and the loop never calls live_update.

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
		live.last_tree = strings.clone(tree)
		write_file(fmt.tprintf("%s/live_tree", dir), transmute([]byte)tree)
	}
	live_reload_changed()
	debug_load_breaks()
}

// ---------------- hot reload ----------------

// Recompiles every script of the running tree whose file changed on disk (checked while developing only).
live_reload_changed :: proc() {
	if vfs.pack != nil { return }
	changed := false
	for path in g.interp.scripts {
		t := file_mtime(fmt.tprintf("%s/%s", vfs.root, path))
		if t == 0 { continue }
		if old, known := live.mtimes[path]; !known { live.mtimes[strings.clone(path)] = t } else if old != t { live.mtimes[path] = t; changed = true }
	}
	if changed { reload_scripts() }
}

reload_scripts :: proc() -> (reloaded, failed: int) {
	fresh := make(map[string]^ks.Script, context.temp_allocator)
	swap :: proc(n: ^Node, fresh: ^map[string]^ks.Script, reloaded, failed: ^int) {
		if n.script_path != "" && n.native.instance != nil && !n.freed {
			key := normalize_path(n.script_path)
			if _, done := fresh[key]; !done {
				src, ok := vfs_read_string(n.script_path)
				fresh[key] = nil
				if ok {
					s, err := ks.compile(&g.interp, src, key)
					vfs_release(transmute([]byte)src)
					if err == "" { fresh[key] = s; reloaded^ += 1 } else {
						failed^ += 1
						fmt.eprintfln("reload failed: %s", err)
						konsole_log(fmt.tprintf("reload failed: %s", err))
						delete(err)
					}
				}
			}
			if s := fresh[key]; s != nil { ks.hot_swap(&g.interp, n.native.instance, s) }
		}
		for c in n.children { swap(c, fresh, reloaded, failed) }
	}
	swap(g.root, &fresh, &reloaded, &failed)
	if reloaded + failed > 0 { konsole_log(fmt.tprintf("scripts reloaded: %d%s", reloaded, failed > 0 ? fmt.tprintf(", failed: %d (the old version keeps running)", failed) : "")) }
	return
}
