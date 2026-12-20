package engine

// Script debugger channel between a running game and the editor (Debug only, exactly like live.odin; a release never installs it).
// Plain files next to `.nuvia/control`:
//   dbg_breaks  editor -> game : breakpoints, one `path<TAB>line` (1-based) per line; re-read when the file changes
//   dbg_state   game -> editor : exists while the game is paused: `P path line` then the snapshot of kscript/debug.odin
//   dbg_cmd     editor -> game : `continue`, `in`, `over` or `out`; the game resumes and deletes dbg_state
// While paused the game keeps pumping window events (so the OS does not call it "not responding") but does not run or draw.

import "core:fmt"
import "core:strconv"
import "core:strings"
import SDL "vendor:sdl2"
import ks "../kscript"

Debugger :: struct { breaks_mtime: i64 }
dbg: Debugger

// Installs the pause hook (only when the Konsole is in Debug mode, i.e. a debug build run by the editor).
debug_install :: proc() {
	if kon.mode != .Debug { return }
	g.interp.dbg.pause = debug_pause
}

debug_load_breaks :: proc() {
	if kon.mode != .Debug || g.control_path == "" || g.edit_mode { return }
	path := fmt.tprintf("%s/dbg_breaks", live_dir())
	t := file_mtime(path)
	if t == dbg.breaks_mtime { return }
	dbg.breaks_mtime = t
	breaks := make(map[string]map[int]bool)
	if data, ok := read_file(path, context.temp_allocator); ok {
		text := string(data)
		for line in strings.split_lines_iterator(&text) {
			f := strings.split(strings.trim_space(line), "\t", context.temp_allocator)
			if len(f) < 2 { continue }
			n := strconv.parse_int(f[1]) or_else 0
			if n <= 0 { continue }
			key := strings.clone(normalize_path(f[0]))
			if key not_in breaks { breaks[key] = make(map[int]bool) }
			m := &breaks[key]
			m[n] = true
		}
	}
	ks.debug_set_breaks(&g.interp, breaks)
}

debug_pause :: proc(it: ^ks.Interp, path: string, line: int) {
	dir := live_dir()
	state := fmt.tprintf("P\t%s\t%d\n%s", path, line, ks.debug_snapshot(it))
	write_file(fmt.tprintf("%s/dbg_state", dir), transmute([]byte)state)
	konsole_log(fmt.tprintf("paused at %s:%d", path, line))
	cmd_path := fmt.tprintf("%s/dbg_cmd", dir)
	remove_file(cmd_path)
	for {
		SDL.PumpEvents()
		if SDL.HasEvent(.QUIT) { g.running = false; ks.debug_resume(it, .Run); break }
		if data, ok := read_file(cmd_path, context.temp_allocator); ok {
			remove_file(cmd_path)
			mode := ks.Debug_Mode.Run
			switch strings.trim_space(string(data)) {
			case "in":   mode = .Step_In
			case "over": mode = .Step_Over
			case "out":  mode = .Step_Out
			}
			ks.debug_resume(it, mode)
			break
		}
		debug_load_breaks() // breakpoints can change while paused
		SDL.Delay(30)
	}
	remove_file(fmt.tprintf("%s/dbg_state", dir))
}
