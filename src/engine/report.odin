package engine

import "core:fmt"
import "core:strings"
import "core:time"
import "core:unicode/utf8"
import ks "../kscript"

// What goes wrong does not stop a game: it is told once, with the place it comes from, and the game goes on without that
// picture, that sound or that property.

// error = false: it is only odd. When the text does not start with its place, it gets one: the line of the scene being
// loaded, or the one of the script that is running.
tell :: proc(error: bool, format: string, args: ..any) {
	text := fmt.tprintf(format, ..args)
	if g == nil || g.interp.on_warn == nil { fmt.eprintfln("%s: %s", error ? "error" : "warning", text); return }
	place := place_of(text)
	if place == "" {
		place = ks.place_now(&g.interp)
		if loading != nil && len(g.interp.frames) <= loading.frames { place = fmt.tprintf("%s:%d: ", loading.path, loading.line) }
		text = strings.concatenate({place, text}, context.temp_allocator)
	}
	ks.warn_once(&g.interp, text, ks.kind_of(place, 0, format, text), place != "" ? ks.MOST_ALIKE : 50, error)
}

warn :: proc(format: string, args: ..any) { tell(false, format, ..args) }

// The "main.nscn:12" it starts with, if it does.
@(private = "file")
place_of :: proc(text: string) -> string {
	end := strings.index(text, ": ")
	if end < 0 { return "" }
	path := strings.trim_right(text[:end], "0123456789")
	path = strings.trim_suffix(path, ":")
	return strings.has_suffix(path, ".ks") || strings.has_suffix(path, ".nscn") ? text[:end] : ""
}

// What a game says goes to the terminal, to Konsole and, from the editor, to a file. A `print` left in the `_process` of a hundred
// enemies would fill the disk and stop the game: there is room for so much at once, and it comes back little by little.
@(private = "file") LINES :: 10_000.0 // and a tenth of it every second
@(private = "file") BYTES :: 1_000_000.0
@(private = "file") LONGEST :: 100_000
Talk :: struct { lines, bytes: f64, at: time.Tick, full: bool, left_out: int } // what has been used of it, and how many lines did not fit

game_says :: proc(text: string, out: proc(text: string)) {
	t := &g.talk
	now := time.tick_now()
	back := time.duration_seconds(time.tick_diff(t.at, now)) / 10
	t.at = now
	t.lines, t.bytes = max(t.lines - LINES * back, 0), max(t.bytes - BYTES * back, 0)
	text := text
	if len(text) > LONGEST {
		cut := LONGEST
		for cut > 0 && !utf8.rune_start(text[cut]) { cut -= 1 }
		text = fmt.tprintf("%s... (and %d bytes more)", text[:cut], len(text) - cut)
	}
	if !t.full && (t.lines + 1 > LINES || t.bytes + f64(len(text)) > BYTES) {
		t.full = true
		out("(this game is saying too much: a part of it is left out from here)")
	}
	if t.full && (t.lines > LINES * 0.9 || t.bytes > BYTES * 0.9) { t.left_out += 1; return }
	t.full = false
	if t.left_out > 0 { say_left_out(out) }
	t.lines, t.bytes = t.lines + 1, t.bytes + f64(len(text))
	out(text)
}

@(private = "file")
say_left_out :: proc(out: proc(text: string)) {
	left := g.talk.left_out
	g.talk.left_out = 0
	out(fmt.tprintf("(%d lines were left out)", left))
}

@(private)
report_start :: proc() {
	report :: proc(kind, text: string) {
		g.problems += 1
		game_says(fmt.tprintf("%s: %s", kind, text), proc(text: string) { fmt.eprintln(text); konsole_log(text) })
		if g.on_report != nil { g.on_report(kind == "error", text) }
	}
	g.interp.on_print = proc(text: string) { game_says(text, printed) }
	g.interp.on_error = proc(text: string) { report("error", text) }
	g.interp.on_warn = proc(text: string) { report("warning", text) }
}

@(private = "file")
printed :: proc(text: string) { fmt.println(text); konsole_log(text) }

@(private)
report_end :: proc() { if g.talk.left_out > 0 { say_left_out(printed) } }

// At the end of a frame, after a collection: what the scripts keep only grows, or there is no end to the nodes they make.
@(private)
report_weight :: proc() {
	if ks.gc.live > 256 * ks.MEGABYTE && !g.heavy {
		g.heavy = true
		warn("what the scripts keep (nodes, lists, texts) already takes %d MB: is there a list that only grows, or nodes that are never freed with queue_free()?", ks.gc.live / ks.MEGABYTE)
	}
}
