package editor

import "core:fmt"
import mu "vendor:microui"
import "../engine"

// Activity log shown in the console's "Events" tab: what the user (and the editor) did, newest at the bottom.

Event_Kind :: enum { Info, Add, Remove, Change, Move, Error }

Event_Entry :: struct {
	ms:   u64, // SDL ticks when it happened
	kind: Event_Kind,
	text: string,
}

MAX_EVENTS :: 500

log_event :: proc(kind: Event_Kind, format: string, args: ..any) {
	append(&ed.events, Event_Entry{ms = sdl_ticks(), kind = kind, text = fmt.aprintf(T(format), ..args)})
	if len(ed.events) > MAX_EVENTS {
		delete(ed.events[0].text)
		ordered_remove(&ed.events, 0)
	}
	ed.events_scroll = true
	if kind != .Info && kind != .Error { ed.ev_specific = true }
}

event_color :: proc(k: Event_Kind) -> [4]u8 {
	switch k {
	case .Add:    return C_OK
	case .Remove: return C_ERR
	case .Change: return C_ACCENT
	case .Move:   return C_WARN
	case .Error:  return C_ERR
	case .Info:   return C_TEXT_DIM
	}
	return C_TEXT_DIM
}

node_label :: proc(n: ^Node) -> string {
	if n == nil { return "(none)" }
	return fmt.tprintf("%s '%s'", engine.NODE_KIND_NAMES[n.kind], n.name)
}

events_panel :: proc(ctx: ^mu.Context) {
	if len(ed.events) == 0 {
		mu.layout_row(ctx, {-1}, 0)
		mu.label(ctx, T("Nothing yet. Adding, deleting, moving, rotating or renaming nodes shows up here."))
		return
	}
	mu.layout_row(ctx, {-1}, 22)
	for ev in ed.events {
		r := mu.layout_next(ctx)
		secs := ev.ms / 1000
		stamp := fmt.tprintf("%02d:%02d", secs / 60 % 60, secs % 60)
		col := event_color(ev.kind)
		mu_fill_round(ctx, {r.x + 4, r.y + 8, 7, 7}, 3, mu_col(col))
		th := ctx.text_height(ctx.style.font)
		mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Small]), stamp, {r.x + 18, r.y + (r.h - 13) / 2}, mu_col(C_TEXT_DIM))
		mu.draw_text(ctx, ctx.style.font, ev.text, {r.x + 70, r.y + (r.h - th) / 2}, mu_col(ev.kind == .Info ? C_TEXT_DIM : C_TEXT))
	}
	if ed.events_scroll {
		cnt := mu.get_current_container(ctx)
		cnt.scroll.y = cnt.content_size.y
		ed.events_scroll = false
	}
}

clear_events :: proc() {
	for e in ed.events { delete(e.text) }
	clear(&ed.events)
}

