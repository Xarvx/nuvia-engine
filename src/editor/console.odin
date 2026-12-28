package editor

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import mu "vendor:microui"
import SDL "vendor:sdl2"
import "../engine"
import "../uni"

// The console: what the game says, the problems of the open script and the tabs of the others.

Console_Tab :: enum { Output, Problems, Events, Live, Debug }

console_panel :: proc(ctx: ^mu.Context) {
	tabs := [Console_Tab]string{
		.Output   = T("Output"),
		.Problems = fmt.tprintf(T("Problems %d"), ed.doc != nil ? len(ed.doc.diags) : 0),
		.Events   = fmt.tprintf(T("Events %d"), len(ed.events)),
		.Live     = T("Live"),
		.Debug    = dbg.paused ? fmt.tprintf("%s *", T("Debug")) : T("Debug"),
	}
	levels := [Level]string{.Plain = T("All messages"), .Warning = T("Warnings+"), .Error = T("Errors only")}
	level_w: i32
	for l in levels { level_w = max(level_w, tab_width(ctx, l)) }
	widths: [len(tabs) + 4]i32 // each one what its text takes in this language; the filter has the rest
	for t, i in tabs { widths[i] = tab_width(ctx, t) }
	n := len(tabs)
	widths[n], widths[n + 1], widths[n + 2], widths[n + 3] = -(level_w + 2 * 28 + 3 * ctx.style.spacing + 1), level_w, 28, 28
	mu.layout_row(ctx, widths[:], 26)
	for t, tab in tabs {
		mu.push_id(ctx, uintptr(tab) + 1) // it is the same tab when its number changes
		if console_tab(ctx, t, ed.console_tab == tab) { ed.console_tab = tab }
		mu.pop_id(ctx)
	}
	#partial switch ed.console_tab {
	case .Output:
		tbox(ctx, out.filter[:], &out.filter_len, T("Filter output..."))
		if console_tab(ctx, levels[out.level], out.level > .Plain) { out.level = Level((int(out.level) + 1) % len(Level)) }
		if icon_button(ctx, IC_COPY, T("Copy the output")) { output_copy() }
		if icon_button(ctx, IC_TRASH, T("Clear")) { output_clear() }
	case .Events:
		for _ in 0 ..< 3 { mu.layout_next(ctx) }
		if icon_button(ctx, IC_TRASH, T("Clear")) { clear_events() }
	case .Debug:
		for _ in 0 ..< 3 { mu.layout_next(ctx) }
		if len(dbg_places()) > 0 && icon_button(ctx, IC_TRASH, T("Remove all the breakpoints")) { dbg_files_gone("") }
	}
	switch ed.console_tab {
	case .Output:   output_panel(ctx)
	case .Problems: problems_panel(ctx)
	case .Events:   events_panel(ctx)
	case .Live:     live_panel(ctx)
	case .Debug:    debug_panel(ctx)
	}
}

@(private = "file")
tab_width :: proc(ctx: ^mu.Context, label: string) -> i32 { return ctx.text_width(ctx.style.font, label) + 2 * ctx.style.padding + 10 }

console_tab :: proc(ctx: ^mu.Context, label: string, active: bool) -> bool {
	id := mu.get_id(ctx, label)
	r := mu.layout_next(ctx)
	mu.update_control(ctx, id, r, {})
	hovered := ctx.hover_id == id
	if active { mu_fill_round(ctx, r, 5, mu_col(C_ACCENT_BG)) } else if hovered { mu_fill_round(ctx, r, 5, mu_col({36, 40, 51, 255})) }
	mu.draw_control_text(ctx, label, r, .TEXT, {})
	return ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == id
}

@(private = "file")
problems_panel :: proc(ctx: ^mu.Context) {
	mu.layout_row(ctx, {-1}, 22)
	if ed.doc == nil || len(ed.doc.diags) == 0 {
		mu.label(ctx, ed.doc == nil ? T("Open a script to see its problems.") : T("No problems found in the open script."))
		return
	}
	for dg, i in ed.doc.diags {
		mu.push_id(ctx, uintptr(i))
		r := mu.layout_next(ctx)
		id := mu.get_id(ctx, "diag")
		mu.update_control(ctx, id, r, {})
		hovered := ctx.hover_id == id
		if hovered { mu_fill_round(ctx, r, 4, mu_col({36, 40, 51, 255})) }
		ic := dg.sev == .Error ? IC_ERROR : (dg.sev == .Warning ? IC_WARNING : IC_INFO)
		col := dg.sev == .Error ? C_ERR : (dg.sev == .Warning ? C_WARN : C_ACCENT)
		mu.draw_icon(ctx, ic, {r.x + 6, r.y + 3, 16, 16}, mu_col(col))
		th := ctx.text_height(ctx.style.font)
		mu.draw_text(ctx, ctx.style.font, fmt.tprintf("%s:%d   %s", ed.doc.path, dg.line + 1, dg.msg), {r.x + 28, r.y + (r.h - th) / 2}, mu_col(C_TEXT))
		if hovered {
			badge, label := C_ERR, T("Error")
			if dg.sev == .Warning { badge, label = C_WARN, T("Warning") } else if dg.sev == .Info { badge, label = C_ACCENT, T("Note") }
			ed.card, ed.card_on = Card{icon = label, badge = badge, desc = dg.msg, hint = dg.hint}, true
			mx, my: i32
			mouse_state(&mx, &my)
			ed.card_pos = {mx + 12, my - 150}
		}
		if ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == id { goto_line(ed.doc, dg.line) }
		mu.pop_id(ctx)
	}
}

// ---------------- the output ----------------

Level :: enum { Plain, Warning, Error }

@(private = "file")
Row :: struct { text: string, level: Level } // part of `out.text`

// The end of what the game, or the exporter, has said: the part that somebody reads.
Output :: struct {
	text:   string,
	file:   string, // where it is written
	size:   i64,    // what that file had the last time
	from:   i64,    // what is before is not wanted any more
	stamp:  u64,
	rows:   [dynamic]Row, // the lines that are shown, with the filter and the level that there were
	made:   bool,
	sieve:  string,
	sieve_level: Level,
	follow: Follow,
	filter: [64]u8,
	filter_len: int,
	level:  Level,
}
out: Output

OUTPUT_SEEN :: 64 << 10

// Another one speaks from now on, and it begins.
output_from :: proc(file: string) {
	engine.set_text(&out.file, file)
	out.size, out.from, out.follow = 0, 0, {}
	output_set("")
}

output_clear :: proc() { out.from = out.size; output_set("") }

@(private = "file")
output_set :: proc(text: string) {
	clear(&out.rows)
	out.made = false
	engine.set_text(&out.text, text)
}

output_add :: proc(line: string) { output_set(fmt.tprintf("%s%s%s\n", out.text, out.text == "" || strings.has_suffix(out.text, "\n") ? "" : "\n", line)) }

// true = it has said something else.
output_poll :: proc() -> bool {
	now := SDL.GetTicks64()
	if now - out.stamp < 200 { return false }
	out.stamp = now
	return output_look()
}

output_look :: proc() -> (news: bool) {
	f, err := os.open(out.file)
	if err != nil { return }
	defer os.close(f)
	size, bad := os.file_size(f)
	if bad != nil || size == out.size { return }
	from := max(size - OUTPUT_SEEN, out.from)
	if _, lost := os.seek(f, from, .Start); lost != nil { return }
	data := make([]byte, int(max(size - from, 0)), context.temp_allocator)
	n, _ := os.read_full(f, data)
	text := string(data[:n])
	if from > out.from { text = text[strings.index_byte(text, '\n') + 1:] } // from the start of a line
	out.size = size
	output_set(text)
	return true
}

@(private = "file")
output_rows :: proc() -> []Row {
	filter := string(out.filter[:out.filter_len])
	if out.made && out.sieve == filter && out.sieve_level == out.level { return out.rows[:] }
	if out.made { out.follow = {} } // they are others: from the end again
	engine.set_text(&out.sieve, filter)
	out.made, out.sieve_level = true, out.level
	clear(&out.rows)
	rest := out.text
	for line in strings.split_lines_iterator(&rest) {
		if line == "" { continue }
		level := line_level(line)
		if level >= out.level && uni.has(line, filter) { append(&out.rows, Row{line, level}) }
	}
	return out.rows[:]
}

// How bad what a line says is. The engine begins with "error:" or "warning:"; the tools of the exporters, each one as it likes.
line_level :: proc(line: string) -> Level {
	switch {
	case uni.has(line, "error:"), uni.starts(line, "error"), uni.starts(line, "panic"), uni.has(line, "failed"), uni.has(line, "failure"): return .Error
	case uni.has(line, "warning:"), uni.starts(line, "warn"): return .Warning
	}
	return .Plain
}

// The place that a line names: "main.nscn:12: ...", "... (enemies/my slime.ks:3)". `y` = the line, from 0.
line_place :: proc(line: string) -> (path: string, y: int, ok: bool) {
	for i := 0; i < len(line); i += 1 {
		if line[i] != ':' { continue }
		end := i + 1
		for end < len(line) && line[end] >= '0' && line[end] <= '9' { end += 1 }
		if end == i + 1 { continue }
		for from := 0; from < i; from += 1 { // the longest one that is a file of the project: names may have spaces
			if from > 0 && strings.index_byte(` (["'`, line[from - 1]) < 0 { continue }
			if file_there(line[from:i]) { return line[from:i], max((strconv.parse_int(line[i + 1:end]) or_else 1) - 1, 0), true }
		}
	}
	return
}

// What is shown, which may be less than all of it.
@(private = "file")
output_copy :: proc() {
	sb := strings.builder_make(context.temp_allocator)
	for r in output_rows() { strings.write_string(&sb, r.text); strings.write_byte(&sb, '\n') }
	clipboard_put(strings.to_string(sb))
	set_status("Output copied")
}

@(private = "file")
output_panel :: proc(ctx: ^mu.Context) {
	rows := output_rows()
	if len(rows) == 0 {
		mu.layout_row(ctx, {-1}, 0)
		if out.text != "" { mu.label(ctx, T("No messages match the filter.")) } else if !ed.playing { mu.label(ctx, T("Play (F5) runs the game from its main scene (F6: only the open scene); its output appears here.")) }
		return
	}
	mu.layout_row(ctx, {-1}, -1)
	l := long_begin(ctx, "output", len(rows), 20)
	defer long_end(ctx)
	th := ctx.text_height(ctx.style.font)
	for i in l.first ..< l.last {
		row, r := rows[i], long_row(l, i)
		col := row.level == .Error ? C_ERR : (row.level == .Warning ? C_WARN : C_TEXT)
		if i == l.over {
			path, y, somewhere := line_place(row.text)
			if somewhere {
				mu_fill_round(ctx, r, 4, mu_col({36, 40, 51, 255}))
				ed.cursor = .Hand
				ui_tip(&ed.ui, l.id + mu.Id(i), r, true, fmt.tprintf(T("Open %s"), path))
				if long_pressed(ctx, l) { file_clicked(path); if d := ed.doc; d != nil && d.path == path { goto_line(d, y) } }
			} else if ctx.text_width(ctx.style.font, row.text) > r.w - 26 { ui_tip(&ed.ui, l.id + mu.Id(i), r, true, row.text) }
		}
		if row.level > .Plain { mu.draw_icon(ctx, row.level == .Error ? IC_ERROR : IC_WARNING, {r.x + 2, r.y + 2, 16, 16}, mu_col(col)) }
		mu.draw_text(ctx, ctx.style.font, row.text, {r.x + 22, r.y + (r.h - th) / 2}, mu_col(col))
	}
	long_follow(ctx, l, &out.follow, len(rows))
}
