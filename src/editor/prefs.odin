package editor

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strconv"
import "core:strings"
import "../engine"

// What the editor remembers of the person who uses it, whatever the project: ~/.nuvia/editor.txt, a `key = value` in each line.
// The list of their projects is beside it (welcome.odin).

home_dir :: proc() -> string {
	h := os.get_env("USERPROFILE", context.temp_allocator)
	if h == "" { h = os.get_env("HOME", context.temp_allocator) }
	return engine.normalize_path(h)
}

// "" in a test: it starts from nothing and leaves everything as it was.
@(private = "file")
user_file :: proc(name: string) -> string { return selftest_wanted() ? "" : fmt.tprintf("%s/.nuvia/%s", home_dir(), name) }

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

load_prefs :: proc() {
	text := user_file_read("editor.txt")
	for line in strings.split_lines_iterator(&text) {
		eq := strings.index_byte(line, '=')
		if eq < 0 { continue }
		value := strings.trim_space(line[eq + 1:])
		size := i32(clamp(strconv.parse_int(value) or_else 0, 0, 10000))
		switch strings.trim_space(line[:eq]) {
		case "ui_scale":     if v, ok := strconv.parse_f32(value); ok && v >= 1 && v <= 2 { ed.ui.want = v }
		case "language":     engine.set_text(&lang.want, value)
		case "favorites":    kinds_from_csv(value, &np.favorites)
		case "recent":       kinds_from_csv(value, &np.recents)
		case "code_cell":    if size > 0 { code_zoom_to(int(size)) }
		case "code_font":    code_medium = value == "medium"
		case "field_edit":   ed.edit_double_click = value == "double"
		case "field_select": ed.select_off = value == "off"
		case "lay_left":     lay.left_w = size
		case "lay_right":    lay.right_w = size
		case "lay_console":  lay.console_h = size
		case "lay_split":    lay.left_split = size
		}
	}
}

save_prefs :: proc() {
	sb := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(&sb, "ui_scale = %.2f\nlanguage = %s\n", ed.ui.want, lang.want == "" ? "auto" : lang.want)
	fmt.sbprintf(&sb, "favorites = %s\nrecent = %s\n", kinds_to_csv(np.favorites[:]), kinds_to_csv(np.recents[:]))
	fmt.sbprintf(&sb, "code_cell = %d\ncode_font = %s\n", cell_w, code_medium ? "medium" : "regular")
	fmt.sbprintf(&sb, "field_edit = %s\nfield_select = %s\n", ed.edit_double_click ? "double" : "single", ed.select_off ? "off" : "on")
	fmt.sbprintf(&sb, "lay_left = %d\nlay_right = %d\nlay_console = %d\nlay_split = %d\n", lay.left_w, lay.right_w, lay.console_h, lay.left_split)
	user_file_write("editor.txt", strings.to_string(sb))
}
