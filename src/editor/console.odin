package editor

import "core:fmt"
import "core:strings"
import mu "vendor:microui"
import SDL "vendor:sdl2"

// The console: what the game says, the problems of the open script and the tabs of the others.

console_panel :: proc(ctx: ^mu.Context) {
	nprob := 0
	if ed.doc != nil { nprob = len(ed.doc.diags) }
	tabs := [DEBUG_TAB + 1]string{T("Output"), fmt.tprintf(T("Problems %d"), nprob), fmt.tprintf(T("Events %d"), len(ed.events)), T("Live"), dbg.paused ? fmt.tprintf("%s *", T("Debug")) : T("Debug")}
	levels := [3]string{T("All messages"), T("Warnings+"), T("Errors only")}
	level_w: i32
	for l in levels { level_w = max(level_w, tab_width(ctx, l)) }
	widths: [len(tabs) + 4]i32 // each one what its text takes in this language; the filter has the rest
	for t, i in tabs { widths[i] = tab_width(ctx, t) }
	widths[len(tabs)], widths[len(tabs) + 1], widths[len(tabs) + 2], widths[len(tabs) + 3] = -(level_w + 2 * 28 + 3 * ctx.style.spacing + 1), level_w, 28, 28
	mu.layout_row(ctx, widths[:], 26)
	for t, i in tabs {
		mu.push_id(ctx, uintptr(i + 1)) // it is the same tab when its number changes
		if console_tab(ctx, t, ed.console_tab == i) { ed.console_tab = i }
		mu.pop_id(ctx)
	}
	if ed.console_tab == 0 {
		tbox(ctx, ed.log_filter[:], &ed.log_filter_len, T("Filter output..."))
		if console_tab(ctx, levels[ed.log_level], ed.log_level > 0) { ed.log_level = (ed.log_level + 1) % 3 }
		if icon_button(ctx, IC_COPY, T("Copy the output")) { SDL.SetClipboardText(strings.clone_to_cstring(ed.log_text, context.temp_allocator)); set_status("Output copied") }
	} else { mu.layout_next(ctx); mu.layout_next(ctx); mu.layout_next(ctx) }
	if icon_button(ctx, IC_TRASH, T("Clear")) { if ed.console_tab == 2 { clear_events() } else { delete(ed.log_text); ed.log_text = "" } }

	if ed.console_tab == 2 { events_panel(ctx); return }
	if ed.console_tab == 3 { live_panel(ctx); return }
	if ed.console_tab == DEBUG_TAB { debug_panel(ctx); return }

	if ed.console_tab == 1 {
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
		return
	}

	mu.layout_row(ctx, {-1}, 0)
	if ed.log_text == "" && !ed.playing { mu.label(ctx, T("Play (F5) runs the game from its main scene (F6: only the open scene); its output appears here.")) }
	filt := strings.to_lower(string(ed.log_filter[:ed.log_filter_len]), context.temp_allocator)
	shown := 0
	for line, li in strings.split_lines(ed.log_text, context.temp_allocator) {
		if line == "" { continue }
		lv := log_line_level(line)
		if lv < ed.log_level { continue }
		if filt != "" && !strings.contains(strings.to_lower(line, context.temp_allocator), filt) { continue }
		shown += 1
		log_row(ctx, line, li, lv)
	}
	if shown == 0 && ed.log_text != "" { mu.layout_row(ctx, {-1}, 0); mu.label(ctx, T("No messages match the filter.")) }
	if ed.log_scroll {
		cnt := mu.get_current_container(ctx)
		cnt.scroll.y = cnt.content_size.y
		ed.log_scroll = false
	}
}

// 0 info, 1 warning, 2 error (decided from the words in the line).
log_line_level :: proc(line: string) -> int {
	l := strings.to_lower(line, context.temp_allocator)
	if strings.contains(l, "error") || strings.contains(l, "panic") || strings.contains(l, "failed") { return 2 }
	if strings.contains(l, "warn") { return 1 }
	return 0
}

// Finds "path.ks:12" in a log line (what runtime errors print). Returns the script path and the 0-based line.
log_location :: proc(line: string) -> (path: string, ln: int, ok: bool) {
	i := strings.index(line, ".ks:")
	if i < 0 { return }
	s := i
	for s > 0 && line[s - 1] != ' ' && line[s - 1] != '(' && line[s - 1] != '[' && line[s - 1] != '"' { s -= 1 }
	e := i + 4
	n := 0
	for e < len(line) && line[e] >= '0' && line[e] <= '9' { n = n * 10 + int(line[e] - '0'); e += 1 }
	if e == i + 4 { return }
	return line[s:i + 3], max(n - 1, 0), true
}

// One output line: coloured by level, clickable when it names a script position.
log_row :: proc(ctx: ^mu.Context, line: string, idx: int, level: int) {
	mu.push_id(ctx, uintptr(idx))
	defer mu.pop_id(ctx)
	mu.layout_row(ctx, {-1}, 20)
	r := mu.layout_next(ctx)
	id := mu.get_id(ctx, "log")
	path, ln, has_loc := log_location(line)
	if has_loc { mu.update_control(ctx, id, r, {}) }
	hov := has_loc && ctx.hover_id == id
	if hov { mu_fill_round(ctx, r, 4, mu_col({36, 40, 51, 255})); ed.cursor = .Hand }
	col := level == 2 ? C_ERR : (level == 1 ? C_WARN : C_TEXT)
	th := ctx.text_height(ctx.style.font)
	if level > 0 { mu.draw_icon(ctx, level == 2 ? IC_ERROR : IC_WARNING, {r.x + 2, r.y + 2, 16, 16}, mu_col(col)) }
	mu.draw_text(ctx, ctx.style.font, line, {r.x + 22, r.y + (r.h - th) / 2}, mu_col(col))
	if hov { ui_tip(&ed.ui, id, r, true, fmt.tprintf(T("Open %s"), path)) }
	if has_loc && ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == id {
		open_script(path)
		if ed.doc != nil { goto_line(ed.doc, ln) }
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

goto_line :: proc(d: ^Doc, line: int) {
	ed.tab = .Script
	ed.code_focus = true
	d.cy = clamp(line, 0, len(d.lines) - 1)
	d.cx, d.ax, d.ay = 0, 0, d.cy
	d.reveal = true
}
