package editor

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strconv"
import "core:strings"
import "../engine"

// What the editor remembers of the person who uses it, whatever the project: ~/.nuvia/editor.txt, a `key = value` in each line.
// The list of their projects is beside it (welcome.odin). What is chosen in View > Editor settings is a row in PREFS: where it is,
// how it is written in that file and how it is shown in the window (prefs_window.odin).

Prefs :: struct {
	letters, size, theme, accent: int, // how it looks: pixels, and which of UI_SCALES, of Theme and of ACCENTS
	code, code_weight: int, // the letters of the code: how wide each one is; 1 = thicker
	offers, pairs:     int, // names are offered while one writes; a ( comes with its )
	number_click:      int, // 1 = a number takes two clicks to be written
	whole:             int, // to enter a field chooses all that it has
	grid:              int, // of the 2D view: which of SNAP_VALUES
	autosave:          int, // 1 = when another window is used, 2 = each minute too
	reopen:            int, // a project opens as it was left
}

PREFS_FIRST :: Prefs{letters = LETTERS, code = 11, offers = 1, pairs = 1, whole = 1, reopen = 1}
prefs := PREFS_FIRST

Pref :: struct {
	kind:  enum { Title, Note, Step, Choice, Switch, Colors, Language, Panels },
	label: string,
	key:   string,   // in the file,
	at:    uintptr,  // its field in Prefs,
	names: []string, // and how its values are written there, in order. None = the number
	seen:  []string, // Choice: how they are read in the window
	least, most, full: int, // Step: full = what is 100 %
	after: proc(),   // it is another one now
}

OFF_ON := []string{"off", "on"}

PREFS := []Pref{
	{kind = .Title, label = "HOW IT LOOKS"},
	{kind = .Step, label = "Size of the letters", key = "letters", at = offset_of(Prefs, letters), least = 12, most = 21, full = LETTERS, after = look_changed},
	{kind = .Choice, label = "Size of everything", key = "ui_scale", at = offset_of(Prefs, size), names = {"1.00", "1.10", "1.25", "1.50", "1.75", "2.00"}, seen = {"100%", "110%", "125%", "150%", "175%", "200%"}, after = size_changed},
	{kind = .Choice, label = "Dark or light", key = "theme", at = offset_of(Prefs, theme), names = {"dark", "light"}, seen = {"Dark", "Light"}, after = look_changed},
	{kind = .Colors, label = "Color of what is chosen", key = "accent", at = offset_of(Prefs, accent), after = look_changed},
	{kind = .Language, label = "Language"},
	{kind = .Panels, label = "Size of the panels"},

	{kind = .Title, label = "CODE"},
	{kind = .Step, label = "Size of its letters", key = "code_cell", at = offset_of(Prefs, code), least = 8, most = 20, full = 11, after = code_size_changed},
	{kind = .Choice, label = "Weight of its letters", key = "code_font", at = offset_of(Prefs, code_weight), names = {"regular", "medium"}, seen = {"Normal", "Heavier"}, after = look_changed},
	{kind = .Switch, label = "Offer names while writing", key = "code_offers", at = offset_of(Prefs, offers), names = OFF_ON},
	{kind = .Switch, label = "Close brackets and quotes", key = "code_pairs", at = offset_of(Prefs, pairs), names = OFF_ON},

	{kind = .Title, label = "EDITING"},
	{kind = .Choice, label = "To write a number", key = "field_edit", at = offset_of(Prefs, number_click), names = {"single", "double"}, seen = {"Click on it", "Double-click on it"}},
	{kind = .Switch, label = "Select the whole value when editing", key = "field_select", at = offset_of(Prefs, whole), names = OFF_ON},
	{kind = .Choice, label = "Grid of the 2D view (px)", key = "grid", at = offset_of(Prefs, grid), names = {"off", "4", "8", "16", "32", "64"}, seen = {"None", "4", "8", "16", "32", "64"}},

	{kind = .Title, label = "SAVING"},
	{kind = .Choice, label = "Save by itself", key = "autosave", at = offset_of(Prefs, autosave), names = {"off", "leaving", "minute"}, seen = {"Never", "When going to another window", "Also every minute"}},
	{kind = .Switch, label = "Open each project as it was left", key = "reopen", at = offset_of(Prefs, reopen), names = OFF_ON},
	{kind = .Note, label = "What is not saved yet is kept apart every few seconds: if the editor closes by accident, it is offered when the project is opened again."},
}

pref_value :: proc(r: ^Pref, from: ^Prefs) -> ^int { return (^int)(uintptr(from) + r.at) }

// How a value is written in the file.
@(private = "file")
written :: proc(r: ^Pref, x: int) -> string {
	if r.kind == .Colors { return ACCENTS[x].said }
	return len(r.names) > 0 ? r.names[x] : fmt.tprint(x)
}

// What the file says, if it can be understood. If not, it stays as it was.
@(private = "file")
pref_read :: proc(r: ^Pref, text: string) {
	at := pref_value(r, &prefs)
	x, is_number := strconv.parse_f64(text)
	count := r.kind == .Colors ? len(ACCENTS) : len(r.names)
	if count == 0 && is_number { at^ = int(clamp(x, f64(r.least), f64(r.most))) }
	for i in 0 ..< count {
		y, also := strconv.parse_f64(written(r, i))
		if text == written(r, i) || (is_number && also && x == y) { at^ = i } // 1.5 is 1.50
	}
}

// In a test it is another folder, or none ("").
@(private = "file")
user_file :: proc(name: string) -> string {
	dir := selftest_wanted() ? selftest_user() : fmt.tprintf("%s/.nuvia", engine.home_dir())
	return dir == "" ? "" : fmt.tprintf("%s/%s", dir, name)
}

user_file_read :: proc(name: string) -> string {
	path := user_file(name)
	if path == "" { return "" }
	data, _ := engine.read_file(path, context.temp_allocator)
	return string(data)
}

user_file_write :: proc(name, text: string) {
	path := user_file(name)
	if path == "" { return }
	os.make_directory_all(filepath.dir(path))
	engine.write_file_whole(path, transmute([]byte)text)
}

@(private = "file")
prefs_written: i64 // when it was, as far as is known here

load_prefs :: proc() {
	text := user_file_read("editor.txt")
	prefs_written = engine.file_mtime(user_file("editor.txt"))
	prefs_say(text)
	code_size_changed()
	size_changed()
	look_changed()
}

// Another editor has been here: what was chosen in it is for all. Its panels are its own.
prefs_look :: proc() {
	path := user_file("editor.txt")
	if path == "" || engine.file_mtime(path) == prefs_written { return }
	panels, tongue := lay, strings.clone(lang.want, context.temp_allocator)
	load_prefs()
	lay = panels
	if lang.want != tongue { lang_apply() }
}

prefs_say :: proc(text: string) {
	text := text
	for line in strings.split_lines_iterator(&text) {
		eq := strings.index_byte(line, '=')
		if eq < 0 { continue }
		key, value := strings.trim_space(line[:eq]), strings.trim_space(line[eq + 1:])
		size := i32(clamp(strconv.parse_int(value) or_else 0, 0, 10000))
		switch key {
		case "language":    engine.set_text(&lang.want, value)
		case "android_key": engine.set_text(&shop_key, value)
		case "favorites":   kinds_from_csv(value, &np.favorites)
		case "recent":      kinds_from_csv(value, &np.recents)
		case "lay_left":    lay.left_w = size
		case "lay_right":   lay.right_w = size
		case "lay_console": lay.console_h = size
		case "lay_split":   lay.left_split = size
		case: for &r in PREFS { if r.key == key && key != "" { pref_read(&r, value) } }
		}
	}
}

save_prefs :: proc() {
	sb := strings.builder_make(context.temp_allocator)
	for &r in PREFS { if r.key != "" { fmt.sbprintf(&sb, "%s = %s\n", r.key, written(&r, pref_value(&r, &prefs)^)) } }
	fmt.sbprintf(&sb, "language = %s\n", lang.want == "" ? "auto" : lang.want)
	fmt.sbprintf(&sb, "favorites = %s\nrecent = %s\n", kinds_to_csv(np.favorites[:]), kinds_to_csv(np.recents[:]))
	fmt.sbprintf(&sb, "lay_left = %d\nlay_right = %d\nlay_console = %d\nlay_split = %d\n", lay.left_w, lay.right_w, lay.console_h, lay.left_split)
	if shop_key != "" { fmt.sbprintf(&sb, "android_key = %s\n", shop_key) }
	user_file_write("editor.txt", strings.to_string(sb))
	prefs_written = engine.file_mtime(user_file("editor.txt"))
}
