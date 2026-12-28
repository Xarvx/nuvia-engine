package editor

// Script debugger, editor side. Breakpoints are set by clicking the gutter of a script (or F9 on the cursor line) and are kept in
// `.nuvia/dbg_breaks`, which the running game reads (engine/debug.odin has the whole protocol). When the game stops on one the
// "Debug" tab of the console shows where, the call stack and the variables, the script opens at the line, and
// F8 continue / F10 step over / F11 step into / Shift+F11 step out resume it.

import "core:fmt"
import "core:strconv"
import "core:strings"
import SDL "vendor:sdl2"
import mu "vendor:microui"
import "../engine"

Dbg_Frame :: struct { fn, path: string, line: int }
Dbg_Var   :: struct { name, type_name, value: string }

Dbg :: struct {
	breaks:  map[string]map[int]bool, // script path -> 0-based lines
	paused:  bool,
	path:    string,
	line:    int, // 0-based
	frames:  [dynamic]Dbg_Frame,
	locals:  [dynamic]Dbg_Var,
	selfs:   [dynamic]Dbg_Var,
	raw:     string,
	stamp:   u64,
}
dbg: Dbg

DEBUG_TAB :: 4

dbg_dir :: proc() -> string { return fmt.tprintf("%s/.nuvia", ed.project_dir) }

dbg_has :: proc(path: string, line: int) -> bool {
	if m, ok := dbg.breaks[path]; ok { return line in m }
	return false
}

// A script has another path.
dbg_moved :: proc(old, new: string) {
	if old not_in dbg.breaks { return }
	key, lines := delete_key(&dbg.breaks, old)
	delete(key)
	dbg.breaks[strings.clone(new)] = lines
}

dbg_save_breaks :: proc() {
	sb := strings.builder_make(context.temp_allocator)
	for path, lines in dbg.breaks { for l in lines { fmt.sbprintf(&sb, "%s\t%d\n", path, l + 1) } }
	engine.write_file(fmt.tprintf("%s/dbg_breaks", dbg_dir()), transmute([]byte)strings.to_string(sb))
}

dbg_load_breaks :: proc() {
	data, ok := engine.read_file(fmt.tprintf("%s/dbg_breaks", dbg_dir()), context.temp_allocator)
	if !ok { return }
	text := string(data)
	for line in strings.split_lines_iterator(&text) {
		f := strings.split(strings.trim_space(line), "\t", context.temp_allocator)
		if len(f) < 2 { continue }
		n := strconv.parse_int(f[1]) or_else 0
		if n <= 0 { continue }
		dbg_set(f[0], n - 1, true)
	}
}

dbg_set :: proc(path: string, line: int, on: bool) {
	lines, any := &dbg.breaks[path]
	if !any {
		if !on { return }
		lines = map_insert(&dbg.breaks, strings.clone(path), make(map[int]bool)) // `path` is of the script, which may be closed
	}
	if on { lines[line] = true } else { delete_key(lines, line) }
}

// The lines of a script are in another place: the points where the game stops go with what they were on.
dbg_lines_moved :: proc(path: string, m: Moved) {
	if dbg.paused && dbg.path == path { if y := line_moved(m, dbg.line); y >= 0 { dbg.line = y } }
	lines, any := &dbg.breaks[path]
	if !any || len(lines) == 0 { return }
	now := make(map[int]bool)
	for y in lines { if to := line_moved(m, y); to >= 0 { now[to] = true } }
	delete(lines^)
	lines^ = now
}

dbg_toggle :: proc(path: string, line: int) {
	dbg_set(path, line, !dbg_has(path, line))
	dbg_save_breaks()
	set_status(dbg_has(path, line) ? "Breakpoint at %s:%d" : "Breakpoint removed at %s:%d", path, line + 1)
}

dbg_clear_state :: proc() {
	dbg.paused = false
	for f in dbg.frames { delete(f.fn); delete(f.path) }
	for v in dbg.locals { delete(v.name); delete(v.type_name); delete(v.value) }
	for v in dbg.selfs { delete(v.name); delete(v.type_name); delete(v.value) }
	clear(&dbg.frames); clear(&dbg.locals); clear(&dbg.selfs)
	delete(dbg.raw)
	dbg.raw = ""
	delete(dbg.path)
	dbg.path = ""
}

// The game is gone or a new one starts: forget the pause.
dbg_reset :: proc() {
	dbg_clear_state()
	engine.remove_file(fmt.tprintf("%s/dbg_state", dbg_dir()))
	engine.remove_file(fmt.tprintf("%s/dbg_cmd", dbg_dir()))
}

// Every frame while a game runs: reads the state file the paused game writes.
dbg_poll :: proc() {
	if !ed.playing { if dbg.paused || dbg.raw != "" { dbg_clear_state() }; return }
	now := SDL.GetTicks64()
	if now - dbg.stamp < 100 { return }
	dbg.stamp = now
	data, ok := engine.read_file(fmt.tprintf("%s/dbg_state", dbg_dir()), context.temp_allocator)
	if !ok || len(data) == 0 {
		if dbg.paused { dbg_clear_state() }
		return
	}
	if string(data) == dbg.raw { return }
	first := !dbg.paused
	dbg_clear_state()
	dbg.raw = strings.clone(string(data))
	text := dbg.raw
	for line in strings.split_lines_iterator(&text) {
		f := strings.split(line, "\t", context.temp_allocator)
		if len(f) < 3 { continue }
		switch f[0] {
		case "P": dbg.path, dbg.line = strings.clone(f[1]), (strconv.parse_int(f[2]) or_else 1) - 1
		case "F": if len(f) >= 4 { append(&dbg.frames, Dbg_Frame{strings.clone(f[1]), strings.clone(f[2]), (strconv.parse_int(f[3]) or_else 1) - 1}) }
		case "L": if len(f) >= 4 { append(&dbg.locals, Dbg_Var{strings.clone(f[1]), strings.clone(f[2]), strings.clone(f[3])}) }
		case "S": if len(f) >= 4 { append(&dbg.selfs, Dbg_Var{strings.clone(f[1]), strings.clone(f[2]), strings.clone(f[3])}) }
		}
	}
	dbg.paused = true
	_ = first
	dbg_show(dbg.path, dbg.line)
	ed.console_tab = DEBUG_TAB
}

// Opens the script at a line (breakpoint hit, click on a stack frame).
dbg_show :: proc(path: string, line: int) {
	if path == "" { return }
	open_script(path)
	if d := ed.doc; d != nil && d.path == path { goto_line(d, line) }
}

dbg_send :: proc(cmd: string) {
	if !dbg.paused { return }
	engine.write_file(fmt.tprintf("%s/dbg_cmd", dbg_dir()), transmute([]byte)cmd)
	dbg.paused = false // the next state file (if the game stops again) brings it back
	delete(dbg.raw)
	dbg.raw = ""
}

// F8 / F9 / F10 / F11 (also with the code editor focused). Returns true when the key was used.
dbg_key :: proc(sym: SDL.Keycode, shift: bool) -> bool {
	#partial switch sym {
	case .F8: // stopped at a line, the game goes on; if it was already going, it ends
		if dbg.paused { dbg_send("continue"); return true }
		if ed.playing { stop_play(); return true }
	case .F9:
		if ed.tab == .Script && ed.doc != nil { dbg_toggle(ed.doc.path, ed.doc.cy); return true }
	case .F10: if dbg.paused { dbg_send("over"); return true }
	case .F11: if dbg.paused { dbg_send(shift ? "out" : "in"); return true }
	}
	return false
}

// Is the game stopped at this line of this document? (highlighted in the code)
dbg_at :: proc(path: string, line: int) -> bool { return dbg.paused && dbg.path == path && dbg.line == line }

dbg_var_rows :: proc(ctx: ^mu.Context, vars: []Dbg_Var) {
	for v, i in vars {
		mu.push_id(ctx, uintptr(i))
		mu.layout_row(ctx, {150, 80, -1}, 20)
		mu.label(ctx, v.name)
		mu.label(ctx, v.type_name)
		mu.label(ctx, v.value)
		mu.pop_id(ctx)
	}
}

debug_panel :: proc(ctx: ^mu.Context) {
	if !dbg.paused {
		mu.layout_row(ctx, {-1}, 26)
		mu.label(ctx, ed.playing ? T("Running... (it stops at the breakpoints you set)") : T("Click the gutter of a script (or press F9) to set a breakpoint, then press Play."))
		if ed.playing { return }
		mu.layout_row(ctx, {-1}, 22)
		total := 0
		for _, m in dbg.breaks { total += len(m) }
		mu.label(ctx, fmt.tprintf(T("%d breakpoints"), total))
		return
	}
	mu.layout_row(ctx, {110, 110, 110, 110, -1}, 28)
	if .SUBMIT in mu.button(ctx, T("Continue")) { dbg_send("continue"); return }
	if .SUBMIT in mu.button(ctx, T("Step over")) { dbg_send("over"); return }
	if .SUBMIT in mu.button(ctx, T("Step into")) { dbg_send("in"); return }
	if .SUBMIT in mu.button(ctx, T("Step out")) { dbg_send("out"); return }
	mu.label(ctx, fmt.tprintf(T("Paused at %s:%d   (F8 continue, F10 over, F11 into, Shift+F11 out)"), dbg.path, dbg.line + 1))

	mu.layout_row(ctx, {-1}, -1)
	mu.begin_panel(ctx, "dbg_panel")
	defer mu.end_panel(ctx)
	mu.layout_row(ctx, {-1}, 22)
	mu.label(ctx, T("Call stack"))
	for f, i in dbg.frames {
		mu.push_id(ctx, uintptr(i))
		mu.layout_row(ctx, {-1}, 22)
		r := mu.layout_next(ctx)
		id := mu.get_id(ctx, "frame")
		mu.update_control(ctx, id, r, {})
		if ctx.hover_id == id { mu_fill_round(ctx, r, 4, mu_col({36, 40, 51, 255})) }
		th := ctx.text_height(ctx.style.font)
		mu.draw_text(ctx, ctx.style.font, fmt.tprintf("%s%s    %s:%d", i == 0 ? "> " : "  ", f.fn, f.path, f.line + 1), {r.x + 6, r.y + (r.h - th) / 2}, mu_col(i == 0 ? C_WARN : C_TEXT))
		if ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == id { dbg_show(f.path, f.line) }
		mu.pop_id(ctx)
	}
	mu.layout_row(ctx, {-1}, 22)
	mu.label(ctx, T("Locals"))
	if len(dbg.locals) == 0 { mu.layout_row(ctx, {-1}, 20); mu.label(ctx, T("(none)")) }
	dbg_var_rows(ctx, dbg.locals[:])
	mu.layout_row(ctx, {-1}, 22)
	mu.label(ctx, T("Script variables"))
	if len(dbg.selfs) == 0 { mu.layout_row(ctx, {-1}, 20); mu.label(ctx, T("(none)")) }
	dbg_var_rows(ctx, dbg.selfs[:])
}
