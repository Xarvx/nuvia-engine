package editor

// The script debugger, the editor's half. Where to stop is said by clicking the gutter of a script (or F9 on the line of the
// cursor) and is kept in `.nuvia/dbg_breaks`, which the running game reads (engine/debug.odin has the whole protocol). When the
// game stops, the "Debug" tab of the console shows where, who called whom and the variables, and the script opens at the line;
// F8 goes on, F10 steps over, F11 into and Shift+F11 out.

import "core:fmt"
import "core:slice"
import "core:strconv"
import "core:strings"
import SDL "vendor:sdl2"
import mu "vendor:microui"
import "../engine"

// Their texts are part of `dbg.text`.
Dbg_Frame :: struct { fn, path: string, line: int }
Dbg_Var   :: struct { name, type_name, value: string, changed: bool } // changed = since the last stop

Dbg :: struct {
	breaks: map[string]map[int]bool, // script -> its lines, from 0
	paused: bool,   // the game is stopped at a line
	stop:   int,    // which stop it is; the last one that was seen
	answered: bool, // ... and what to do then has been said: the next one is awaited
	text:   string, // what the game says of it
	path:   string,
	line:   int,    // from 0
	frames: [dynamic]Dbg_Frame,
	locals: [dynamic]Dbg_Var,
	selfs:  [dynamic]Dbg_Var,
	stamp:  u64,
}
dbg: Dbg

// ---------------- where to stop ----------------

dbg_has :: proc(path: string, line: int) -> bool {
	lines, any := dbg.breaks[path]
	return any && line in lines
}

dbg_set :: proc(path: string, line: int, on: bool) {
	lines, any := &dbg.breaks[path]
	if !any {
		if !on { return }
		lines = map_insert(&dbg.breaks, strings.clone(path), make(map[int]bool)) // `path` is of the script, which may be closed
	}
	if on { lines[line] = true } else { delete_key(lines, line) }
}

dbg_toggle :: proc(path: string, line: int) {
	dbg_set(path, line, !dbg_has(path, line))
	dbg_save_breaks()
	set_status(dbg_has(path, line) ? "Breakpoint at %s:%d" : "Breakpoint removed at %s:%d", path, line + 1)
}

// A file, or a folder with what it has, is in another place.
dbg_files_moved :: proc(from, to: string) {
	for old in dbg_paths() {
		if old != from && !under(old, from) { continue }
		new := strings.concatenate({to, old[len(from):]})
		key, lines := delete_key(&dbg.breaks, old)
		delete(key)
		dbg.breaks[new] = lines
	}
	dbg_save_breaks()
}

// ... or there is not such a thing any more. "" = everything.
dbg_files_gone :: proc(rel: string) {
	for old in dbg_paths() {
		if rel != "" && old != rel && !under(old, rel) { continue }
		key, lines := delete_key(&dbg.breaks, old)
		delete(key)
		delete(lines)
	}
	dbg_save_breaks()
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

// The scripts that have some, in order.
@(private = "file")
dbg_paths :: proc() -> []string {
	list := make([dynamic]string, context.temp_allocator)
	for path, lines in dbg.breaks { if len(lines) > 0 { append(&list, path) } }
	slice.sort_by(list[:], path_less)
	return list[:]
}

Dbg_Place :: struct { path: string, line: int }

dbg_places :: proc() -> []Dbg_Place {
	list := make([dynamic]Dbg_Place, context.temp_allocator)
	for path in dbg_paths() {
		first := len(list)
		for y in dbg.breaks[path] { append(&list, Dbg_Place{path, y}) }
		slice.sort_by(list[first:], proc(a, b: Dbg_Place) -> bool { return a.line < b.line })
	}
	return list[:]
}

dbg_save_breaks :: proc() {
	sb := strings.builder_make(context.temp_allocator)
	for p in dbg_places() { fmt.sbprintf(&sb, "%s\t%d\n", p.path, p.line + 1) }
	own_write("dbg_breaks", strings.to_string(sb))
}

dbg_load_breaks :: proc() {
	data, ok := engine.read_file(own_file("dbg_breaks"), context.temp_allocator)
	if !ok { return }
	text := string(data)
	for line in strings.split_lines_iterator(&text) {
		tab := strings.last_index_byte(line, '\t')
		if tab <= 0 { continue }
		if n := strconv.parse_int(strings.trim_space(line[tab + 1:])) or_else 0; n > 0 { dbg_set(line[:tab], n - 1, true) }
	}
}

// ---------------- while the game is stopped ----------------

// The game is gone, or a new one starts.
dbg_reset :: proc() {
	dbg.paused, dbg.answered, dbg.stop = false, false, 0
	dbg_read("")
	engine.remove_file(own_file("dbg_state"))
	engine.remove_file(own_file("dbg_cmd"))
}

@(private = "file")
dbg_read :: proc(text: string) {
	key :: proc(fn: string, kind: string, name: string) -> string { return strings.concatenate({fn, "\t", kind, "\t", name}, context.temp_allocator) }
	was := make(map[string]string, context.temp_allocator)
	if len(dbg.frames) > 0 {
		in_ := strings.clone(dbg.frames[0].fn, context.temp_allocator)
		for v in dbg.locals { was[key(in_, "L", v.name)] = strings.clone(v.value, context.temp_allocator) }
		for v in dbg.selfs { was[key(dbg.path, "S", v.name)] = strings.clone(v.value, context.temp_allocator) }
	}
	clear(&dbg.frames); clear(&dbg.locals); clear(&dbg.selfs)
	engine.set_text(&dbg.text, text)
	dbg.path = ""
	rest := dbg.text
	for line in strings.split_lines_iterator(&rest) {
		f := strings.split(line, "\t", context.temp_allocator)
		if len(f) < 4 { continue }
		switch f[0] {
		case "P": dbg.path, dbg.line, dbg.stop = f[1], (strconv.parse_int(f[2]) or_else 1) - 1, strconv.parse_int(f[3]) or_else 0
		case "F": append(&dbg.frames, Dbg_Frame{f[1], f[2], (strconv.parse_int(f[3]) or_else 1) - 1})
		case "L", "S":
			local := f[0] == "L"
			before, known := was[key(local ? (len(dbg.frames) > 0 ? dbg.frames[0].fn : "") : dbg.path, f[0], f[1])]
			append(local ? &dbg.locals : &dbg.selfs, Dbg_Var{f[1], f[2], f[3], known && before != f[3]})
		}
	}
}

// Has the game stopped somewhere, or gone on? The file of a stop that has been answered is still there for a moment.
dbg_poll :: proc() -> (news: bool) {
	now := SDL.GetTicks64()
	if now - dbg.stamp < (dbg.answered ? 10 : 100) { return }
	dbg.stamp = now
	data, ok := engine.read_file(own_file("dbg_state"), context.temp_allocator)
	if !ok {
		news = dbg.paused
		dbg.paused, dbg.answered = false, false
		return
	}
	text := string(data)
	first := strings.split(text[:max(strings.index_byte(text, '\n'), 0)], "\t", context.temp_allocator)
	if len(first) < 4 || first[0] != "P" || (strconv.parse_int(first[3]) or_else 0) == dbg.stop { return }
	dbg_read(text)
	dbg.paused, dbg.answered = true, false
	dbg_show(dbg.path, dbg.line)
	ed.console_tab = .Debug
	return true
}

// Opens the script at a line.
dbg_show :: proc(path: string, line: int) {
	if path == "" { return }
	open_script(path)
	if d := ed.doc; d != nil && d.path == path { goto_line(d, line) }
}

dbg_send :: proc(order: string) {
	if !dbg.paused || !own_write("dbg_cmd", order) { return }
	dbg.paused, dbg.answered = false, true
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

// ---------------- the panel ----------------

debug_panel :: proc(ctx: ^mu.Context) {
	if !dbg.paused { places_panel(ctx); return }
	names := [?]string{T("Continue"), T("Step over"), T("Step into"), T("Step out")}
	orders := [?]string{"continue", "over", "in", "out"}
	widths: [len(names) + 1]i32
	for name, i in names { widths[i] = ctx.text_width(ctx.style.font, name) + 24 }
	widths[len(names)] = -1
	mu.layout_row(ctx, widths[:], 28)
	for name, i in names { if .SUBMIT in mu.button(ctx, name) { dbg_send(orders[i]); return } }
	mu.label(ctx, fmt.tprintf(T("Paused at %s:%d   (F8 continue, F10 over, F11 into, Shift+F11 out)"), dbg.path, dbg.line + 1))

	mu.layout_row(ctx, {mu.get_current_container(ctx).body.w * 2 / 5, -1}, -1)
	mu.begin_panel(ctx, "dbg_calls")
	note(ctx, T("Call stack"))
	for f, i in dbg.frames {
		mu.push_id(ctx, uintptr(i))
		mu.layout_row(ctx, {-1}, 22)
		r := mu.layout_next(ctx)
		id := mu.get_id(ctx, "frame")
		mu.update_control(ctx, id, r, {})
		if ctx.hover_id == id { mu_fill_round(ctx, r, 4, mu_col({36, 40, 51, 255})); ed.cursor = .Hand }
		th := ctx.text_height(ctx.style.font)
		mu.draw_text(ctx, ctx.style.font, fmt.tprintf("%s%s    %s:%d", i == 0 ? "> " : "  ", f.fn, f.path, f.line + 1), {r.x + 6, r.y + (r.h - th) / 2}, mu_col(i == 0 ? C_WARN : C_TEXT))
		if ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == id { dbg_show(f.path, f.line) }
		mu.pop_id(ctx)
	}
	mu.end_panel(ctx)
	mu.begin_panel(ctx, "dbg_values")
	variables(ctx, T("Locals"), dbg.locals[:])
	variables(ctx, T("Script variables"), dbg.selfs[:])
	mu.end_panel(ctx)

	variables :: proc(ctx: ^mu.Context, title: string, list: []Dbg_Var) {
		note(ctx, title)
		if len(list) == 0 { mu.layout_row(ctx, {-1}, 20); mu.label(ctx, T("(none)")) }
		th := ctx.text_height(ctx.style.font)
		for &v in list {
			mu.layout_row(ctx, {-1}, 20)
			r := mu.layout_next(ctx)
			y := r.y + (r.h - th) / 2
			mu.draw_text(ctx, ctx.style.font, fit_text(ctx.style.font, v.name, 120), {r.x + 6, y}, mu_col(C_TEXT))
			mu.draw_text(ctx, ctx.style.font, fit_text(ctx.style.font, v.type_name, 74), {r.x + 132, y}, mu_col(C_TEXT_DIM))
			mu.draw_text(ctx, ctx.style.font, v.value, {r.x + 212, y}, mu_col(v.changed ? C_WARN : C_TEXT))
			if mu.mouse_over(ctx, r) && ctx.text_width(ctx.style.font, v.value) > r.w - 212 { ui_tip(&ed.ui, mu.get_id(ctx, uintptr(&v)), r, true, v.value) }
		}
	}
}

// Where the game is going to stop: a click goes there, and the bin takes it away.
@(private = "file")
places_panel :: proc(ctx: ^mu.Context) {
	places := dbg_places()
	mu.layout_row(ctx, {-1}, 26)
	switch {
	case ed.playing: mu.label(ctx, T("Running... (it stops at the breakpoints you set)"))
	case len(places) == 0: mu.label(ctx, T("Click the gutter of a script (or press F9) to set a breakpoint, then press Play."))
	case: mu.label(ctx, fmt.tprintf(T("%d breakpoints"), len(places)))
	}
	if len(places) == 0 { return }
	mu.layout_row(ctx, {-1}, -1)
	l := long_begin(ctx, "places", len(places), 24)
	defer long_end(ctx)
	th := ctx.text_height(ctx.style.font)
	for i in l.first ..< l.last {
		p, r := places[i], long_row(l, i)
		over := i == l.over
		if over { mu_fill_round(ctx, r, 4, mu_col({36, 40, 51, 255})); ed.cursor = .Hand }
		mu_fill_round(ctx, {r.x + 8, r.y + 7, 10, 10}, 5, {226, 70, 70, 255})
		mu.draw_text(ctx, ctx.style.font, fmt.tprintf("%s:%d", p.path, p.line + 1), {r.x + 26, r.y + (r.h - th) / 2}, mu_col(C_TEXT))
		if !over { continue }
		b := mu.Rect{r.x + r.w - 26, r.y + 1, 22, 22}
		on := point_in(b, ctx.mouse_pos.x, ctx.mouse_pos.y)
		mu.draw_icon(ctx, IC_TRASH, {b.x + 3, b.y + 3, 16, 16}, mu_col(on ? C_ERR : C_TEXT_DIM))
		if on { ui_tip(&ed.ui, l.id + mu.Id(i), b, true, T("Do not stop here")) }
		if long_pressed(ctx, l) { if on { dbg_toggle(p.path, p.line) } else { dbg_show(p.path, p.line) } }
	}
}
