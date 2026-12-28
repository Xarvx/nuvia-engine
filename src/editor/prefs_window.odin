package editor

import "core:fmt"
import mu "vendor:microui"

// "Editor settings" (View > Editor settings, Ctrl+,): the rows of PREFS, in a window. What is chosen is seen, and kept, at once.

prefs_shown: bool

@(private = "file")
prefs_at: mu.Rect // where the window is: with another language it has another name, and for microui it is another one

@(private = "file")
from_code: bool // somebody was writing a script: the keyboard goes back there

// The same keys close it.
prefs_open :: proc() {
	if prefs_shown { prefs_close(); return }
	from_code = ed.code_focus
	prefs_shown, prefs_at, ed.code_focus = true, {}, false
	menu_close()
}

prefs_close :: proc() {
	mu.get_container(&ed.ui.ctx, T("Editor settings")).open = false
	prefs_shown = false
	if from_code && ed.tab == .Script { ed.code_focus = true }
}

prefs_window :: proc(ctx: ^mu.Context, w, h: i32) {
	if !prefs_shown { return }
	title := T("Editor settings")
	cnt := mu.get_container(ctx, title)
	if prefs_at.w == 0 || cnt.rect.w == 0 || !cnt.open {
		if prefs_at.w == 0 { size := [2]i32{640, 660}; prefs_at = {(w - size.x) / 2, 50, size.x, size.y} }
		cnt.rect, cnt.open = prefs_at, true
		mu.bring_to_front(ctx, cnt)
	}
	// With another size of everything there is more room, or less
	cnt.rect.w, cnt.rect.h = min(prefs_at.w, w - 20), min(prefs_at.h, h - 60)
	cnt.rect.x, cnt.rect.y = clamp(cnt.rect.x, 0, max(w - cnt.rect.w, 0)), clamp(cnt.rect.y, 0, max(h - cnt.rect.h, 0))
	if mu.begin_window(ctx, title, cnt.rect, {.NO_RESIZE}) {
		for &r, i in PREFS {
			mu.push_id(ctx, uintptr(i + 1))
			pref_row(ctx, &r)
			mu.pop_id(ctx)
		}
		mu.end_window(ctx)
	}
	prefs_at.x, prefs_at.y = cnt.rect.x, cnt.rect.y
	if !cnt.open { prefs_close() }
}

@(private = "file")
after: proc() // of what has changed in this frame: it is drawn with the letters that there were

// A frame begins.
prefs_settle :: proc() {
	if after == nil { return }
	go := after
	after = nil
	go()
}

@(private = "file")
pref_row :: proc(ctx: ^mu.Context, r: ^Pref) {
	NAMES, ROW :: 270, 30 // they do not grow with the letters: what is being pressed stays under the mouse
	label := T(r.label)
	#partial switch r.kind {
	case .Title: title_row(ctx, label); return
	case .Note:  note(ctx, label); return
	case .Step:  mu.layout_row(ctx, {NAMES, 30, 60, 30, 26}, ROW)
	case .Colors:
		w: [len(ACCENTS) + 2]i32
		for &x in w { x = 26 }
		w[0] = NAMES
		mu.layout_row(ctx, w[:], ROW)
	case: mu.layout_row(ctx, {NAMES, 240, 26}, ROW)
	}
	name_of(ctx, label)
	at, first := pref_value(r, &prefs), PREFS_FIRST
	was := at^
	switch r.kind {
	case .Title, .Note:
	case .Step:
		if .SUBMIT in mu.button(ctx, "−") { at^ = max(at^ - 1, r.least) }
		cell := mu.layout_next(ctx)
		mu.draw_control_text(ctx, fmt.tprintf("%d%%", percent(at^, r.full)), cell, .TEXT, {.ALIGN_CENTER})
		if .SUBMIT in mu.button(ctx, "+") { at^ = min(at^ + 1, r.most) }
	case .Choice:
		seen := make([]string, len(r.seen), context.temp_allocator)
		for s, i in r.seen { seen[i] = T(s) }
		if i := choice(ctx, seen, seen[at^]); i >= 0 { at^ = i }
	case .Switch:
		@(static) on: bool // microui knows a box by where its value is
		on = at^ != 0
		if .CHANGE in mu.checkbox(ctx, "", &on) { at^ = on ? 1 : 0 }
	case .Colors:
		for a, i in ACCENTS {
			mu.push_id(ctx, uintptr(i + 1))
			c := accent_color(i)
			if color_swatch(ctx, {f32(c.r) / 255, f32(c.g) / 255, f32(c.b) / 255, 1}, at^ == i) { at^ = i }
			ui_tip(&ed.ui, mu.get_id(ctx, "tip"), ctx.last_rect, mu.mouse_over(ctx, ctx.last_rect), T(a.name))
			mu.pop_id(ctx)
		}
	case .Language:
		codes := lang_available()
		names := make([]string, len(codes) + 1, context.temp_allocator)
		names[0] = T("Automatic (device language)")
		now := names[0]
		for code, i in codes { names[i + 1] = lang_name(code); if lang.want == code { now = names[i + 1] } }
		if i := choice(ctx, names, now); i >= 0 { lang_set(i == 0 ? "auto" : codes[i - 1]) }
	case .Panels:
		if .SUBMIT in mu.button(ctx, T("Reset")) { layout_reset() }
	}
	if r.key == "" { return }
	if before := pref_value(r, &first)^; at^ != before && icon_button(ctx, IC_UNDO, T("As it was at first")) { at^ = before }
	if at^ == was { return }
	after = r.after
	save_prefs()
}

percent :: proc(x, full: int) -> int { return (x * 200 + full) / (2 * full) }
