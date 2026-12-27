package engine

import "core:fmt"
import "core:strings"
import ks "../kscript"

// What goes wrong does not stop a game: it is told once, with the place it comes from, and the game goes on without that
// picture, that sound or that property.

// error = false: it is only odd. When the text does not start with its place, it gets one: the line of the scene being
// loaded, or the one of the script that is running.
tell :: proc(error: bool, format: string, args: ..any) {
	text := fmt.tprintf(format, ..args)
	if g == nil || g.interp.on_warn == nil { fmt.eprintfln("%s: %s", error ? "error" : "warning", text); return }
	if !has_place(text) {
		place := ks.place_now(&g.interp)
		if loading != nil && len(g.interp.frames) <= loading.frames { place = fmt.tprintf("%s:%d: ", loading.path, loading.line) }
		text = strings.concatenate({place, text}, context.temp_allocator)
	}
	ks.warn_once(&g.interp, text, error)
}

warn :: proc(format: string, args: ..any) { tell(false, format, ..args) }

// "main.nscn:12: ..."
@(private = "file")
has_place :: proc(text: string) -> bool {
	end := strings.index(text, ": ")
	if end < 0 { return false }
	path := strings.trim_right(text[:end], "0123456789")
	path = strings.trim_suffix(path, ":")
	return strings.has_suffix(path, ".ks") || strings.has_suffix(path, ".nscn")
}

@(private)
report_start :: proc() {
	report :: proc(kind, text: string) {
		g.problems += 1
		fmt.eprintfln("%s: %s", kind, text)
		konsole_log(fmt.tprintf("%s: %s", kind, text))
		if g.on_report != nil { g.on_report(kind == "error", text) }
	}
	g.interp.on_error = proc(text: string) { report("error", text) }
	g.interp.on_warn = proc(text: string) { report("warning", text) }
}
