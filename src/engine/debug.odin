package engine

// The script debugger of a running game: it stops at the lines that the editor says and waits there (Debug only, exactly like
// live.odin; a release never installs it). Files in `.nuvia/`, each one written whole:
//   dbg_breaks  editor -> game : where to stop, one `path<TAB>line` (from 1) per line; read again when the file changes
//   dbg_state   game -> editor : exists while it is stopped: `P path line n`, being this the stop number n since it started, and
//                                then the snapshot of kscript/debug.odin
//   dbg_cmd     editor -> game : `continue`, `in`, `over` or `out`: the game removes both files and goes on
// While it is stopped it listens to the window, so that the system does not think that it has died, but it neither runs nor draws.

import "base:runtime"
import "core:fmt"
import "core:strconv"
import "core:strings"
import SDL "vendor:sdl2"
import ks "../kscript"

Debugger :: struct {
	breaks_at: i64, // the date of `dbg_breaks` when it was read
	stops:     int, // how many times it has stopped
}
dbg: Debugger

// Installs the pause hook (only when the Konsole is in Debug mode, i.e. a debug build run by the editor).
debug_install :: proc() {
	if kon.mode != .Debug { return }
	g.interp.dbg.pause = debug_pause
}

debug_load_breaks :: proc() {
	if kon.mode != .Debug || g.control_path == "" || g.edit_mode { return }
	path := live_file("dbg_breaks")
	t := file_mtime(path)
	if t == dbg.breaks_at { return }
	dbg.breaks_at = t
	breaks := make(map[string]map[int]bool)
	if data, ok := read_file(path, context.temp_allocator); ok {
		text := string(data)
		for line in strings.split_lines_iterator(&text) {
			tab := strings.last_index_byte(line, '\t')
			if tab <= 0 { continue }
			n := strconv.parse_int(strings.trim_space(line[tab + 1:])) or_else 0
			if n <= 0 { continue }
			script := normalize_path(line[:tab])
			lines, any := &breaks[script]
			if !any { lines = map_insert(&breaks, strings.clone(script), make(map[int]bool)) }
			lines[n] = true
		}
	}
	ks.debug_set_breaks(&g.interp, breaks)
}

debug_pause :: proc(it: ^ks.Interp, path: string, line: int) {
	state, order := live_file("dbg_state"), live_file("dbg_cmd")
	remove_file(order) // it was for another stop
	dbg.stops += 1
	write_file_whole(state, transmute([]byte)fmt.tprintf("P\t%s\t%d\t%d\n%s", path, line, dbg.stops, ks.debug_snapshot(it)))
	konsole_log(fmt.tprintf("stopped at %s:%d", path, line))
	audio_pause(true)
	mode := ks.Debug_Mode.Run
	for turn := 0; true; turn += 1 {
		runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD() // it may be here for hours
		SDL.PumpEvents()
		if SDL.HasEvent(.QUIT) { g.running = false; break }
		if data, ok := read_file(order, context.temp_allocator); ok && remove_file(order) {
			debug_load_breaks() // this one may have been taken away right before going on
			switch strings.trim_space(string(data)) {
			case "in":   mode = .Step_In
			case "over": mode = .Step_Over
			case "out":  mode = .Step_Out
			}
			break
		}
		if turn % 10 == 9 { debug_load_breaks() } // they can change meanwhile
		SDL.Delay(10)
	}
	ks.debug_resume(it, mode)
	remove_file(state)
	g.held = true
}
