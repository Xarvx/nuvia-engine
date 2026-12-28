package editor

import "core:fmt"
import "core:math"
import "core:slice"
import "core:strings"
import mu "vendor:microui"
import SDL "vendor:sdl2"
import "../engine"
import "../uni"
import ks "../kscript"

// The settings of the project (Project > Project settings...): what project.nuvia says, in a window. SETTINGS says how each one is
// shown. What is written goes to a copy of the project; only "Apply" puts it in the file.

Settings :: struct {
	open:     bool,
	section:  int,
	query:    [48]u8, query_len: int,
	p:        engine.Project, // the copy
	// what is a list in the file is rows here
	actions:  [dynamic]Action_Row,
	globals:  [dynamic]engine.Autoload,
	fonts:    [dynamic]Font_Row,
	password: string, // the new one: only its mark is saved
	problem:  string,
	capture:  int,     // the action that waits for a key or a button; -1 = none
	waiting:  mu.Rect, // its button: a click there is not for the action
	pads:     [30]bool, // the buttons of the gamepads that were down
}

Action_Row :: struct { name, keys: string, builtin: bool }

// A language with fonts of its own: the one of the Labels that do not choose any, and those for the letters it does not have.
Font_Row :: struct { code, font, others: string }

SECTIONS := []string{"General", "Display", "Physics", "Input", "Languages", "Globals", "Konsole", "Export"}

@(private = "file")
Setting :: struct {
	section: int,
	label:   string,
	kind:    enum { Title, Note, Text, List, File, Whole, Number, Choice, Switch, Unless, Rows },
	at:      uintptr,  // its field in engine.Project
	hint:    string,   // Text: what there is when nothing is written
	words:   []string, // File: how it can end. Choice: the first one is what there is when nothing is said. Switch: no, yes
	choose:  string,   // File: the title of the list
	count:   int,      // Whole: how many numbers, one after the other in engine.Project
	step, least, most: f64,
	format:  string,
	rows:    proc(ctx: ^mu.Context), // Rows: a table of its own, under its label
	only:    proc() -> bool,
}

@(private = "file")
SETTINGS := []Setting{
	{section = 0, kind = .Title, label = "GAME"},
	{section = 0, kind = .Text, label = "Name", at = offset_of(engine.Project, name), hint = "Nuvia Game"},
	{section = 0, kind = .File, label = "Main scene", at = offset_of(engine.Project, main_scene), words = {".nscn"}, choose = "Choose the first scene of the game"},
	{section = 0, kind = .Note, label = "Saved in project.nuvia. A number changes when it is dragged sideways, and a click lets you write it."},

	{section = 1, kind = .Title, label = "WINDOW / GAME SIZE"},
	{section = 1, kind = .Whole, label = "Width x Height", at = offset_of(engine.Project, width), count = 2, step = 1, least = 16, most = engine.MAX_VIEW, format = "%.0f"},
	{section = 1, kind = .Choice, label = "Orientation", at = offset_of(engine.Project, orientation), words = {"auto", "landscape", "portrait"}},
	{section = 1, kind = .Text, label = "Background", at = offset_of(engine.Project, background), hint = "#181a21"},
	{section = 1, kind = .Title, label = "Y AXIS"},
	{section = 1, kind = .Switch, label = "Y axis", at = offset_of(engine.Project, y_up), words = {"down", "up"}},
	{section = 1, kind = .Note, label = "Down: y grows towards the bottom of the screen (like most 2D engines). Up: y grows upwards, the origin is the bottom-left corner and positive rotation is counterclockwise. Changing it moves every node: choose it when the project starts."},
	{section = 1, kind = .Title, label = "PERFORMANCE / RENDER"},
	{section = 1, kind = .Whole, label = "Max FPS (0=off)", at = offset_of(engine.Project, max_fps), count = 1, step = 1, least = 0, most = 1000, format = "%.0f"},
	{section = 1, kind = .Choice, label = "3D renderer", at = offset_of(engine.Project, renderer), words = {"auto", "software", "gl"}},
	{section = 1, kind = .Number, label = "3D resolution", at = offset_of(engine.Project, render_scale), step = 0.005, least = 0.25, most = 1, format = "%.2f"},
	{section = 1, kind = .Unless, label = "3D smooth edges", at = offset_of(engine.Project, no_antialias)},

	{section = 2, kind = .Title, label = "PHYSICS"},
	{section = 2, kind = .Number, label = "2D gravity (px/s²)", at = offset_of(engine.Project, gravity), step = 5, least = -1e6, most = 1e6, format = "%.0f"},
	{section = 2, kind = .Unless, label = "Smooth motion", at = offset_of(engine.Project, no_smooth_motion)},
	{section = 2, kind = .Note, label = "The physics takes 60 steps per second. On a faster screen, what it moves is also seen on its way between two of them."},
	{section = 2, kind = .Rows, label = "COLLISION LAYER NAMES", rows = layer_rows},

	{section = 3, kind = .Rows, label = "INPUT ACTIONS", rows = action_rows},

	{section = 4, kind = .Title, label = "LANGUAGES"},
	{section = 4, kind = .Text, label = "Translation files", at = offset_of(engine.Project, translations)},
	{section = 4, kind = .Text, label = "Default language", at = offset_of(engine.Project, locale), hint = "auto"},
	{section = 4, kind = .Text, label = "Fallback language", at = offset_of(engine.Project, fallback_locale)},
	{section = 4, kind = .List, label = "Fallback fonts (.ttf, comma separated)", at = offset_of(engine.Project, font_fallback)},
	{section = 4, kind = .Rows, label = "FONTS PER LANGUAGE", rows = font_rows},

	{section = 5, kind = .Rows, label = "GLOBALS (AUTOLOAD)", rows = global_rows},

	{section = 6, kind = .Title, label = "KONSOLE (DEVELOPER CONSOLE)"},
	{section = 6, kind = .Note, label = "In development runs (Play, nuvia run) and debug exports the Konsole opens with the ` key (or F12). In a normal export it is OFF and cannot be turned on. Choose On only if you want your players to have a console that runs the commands your game registers (Konsole.register)."},
	{section = 6, kind = .Choice, label = "Konsole in release", at = offset_of(engine.Project, konsole), words = {"auto", "on", "off"}},
	{section = 6, kind = .Text, label = "Open with (release)", at = offset_of(engine.Project, konsole_key), hint = "ctrl+shift+f10", only = konsole_on},
	{section = 6, kind = .Rows, label = "PASSWORD", rows = password_rows, only = konsole_on},

	{section = 7, kind = .Title, label = "EXPORT"},
	{section = 7, kind = .File, label = "Icon (png)", at = offset_of(engine.Project, icon), words = {".png"}, choose = "Choose the game icon"},
	{section = 7, kind = .Text, label = "Behind the icon (Android)", at = offset_of(engine.Project, icon_background), hint = "#ffffff"},
	{section = 7, kind = .Text, label = "Android package", at = offset_of(engine.Project, package_name), hint = "com.studio.game"},
	{section = 7, kind = .Text, label = "Version", at = offset_of(engine.Project, version), hint = "1.0"},
	{section = 7, kind = .Whole, label = "Version code", at = offset_of(engine.Project, version_code), count = 1, step = 0.2, least = 1, most = 2_100_000_000, format = "%.0f"},
	{section = 7, kind = .List, label = "Leave out of the game", at = offset_of(engine.Project, export_skip), hint = "*.psd, art/drafts"},
	{section = 7, kind = .Note, label = "What is only for making the game, with commas between: *.psd is every file that ends like that, drafts a file or a folder wherever it is, and art/drafts the one that is there."},
}

@(private = "file")
SIDE :: 170 // the column of the names

// ---------------- the file ----------------

@(private = "file")
seen: i64 // when it was written, as far as is known here

// project.nuvia says something else: it was changed here or in another program, or a file it names has another name now.
project_reread :: proc() {
	path := project_path("project.nuvia")
	seen = engine.file_mtime(path)
	data, ok := engine.read_file(path, context.temp_allocator)
	if !ok { return }
	warnings := make([dynamic]string, context.temp_allocator)
	engine.project_use(engine.parse_project(string(data), &warnings))
	for w in warnings { log_event(.Error, "%s", w); delete(w) }
	engine.i18n_reload(engine.g.project)
	texts_show()
}

project_look :: proc() {
	t := engine.file_mtime(project_path("project.nuvia"))
	if seen == 0 { seen = t }
	if t == 0 || t == seen { return }
	if ed.settings.open { seen = t; set_status("%s has also changed outside: saving it here would undo that", "project.nuvia"); return }
	project_reread()
	set_status("%s has changed outside: this is how it is now", "project.nuvia")
}

project_save :: proc(p: engine.Project) -> bool {
	if !engine.save_project(p) { set_status("ERROR: could not save %s", "project.nuvia"); return false }
	project_reread()
	return true
}

set_main_scene :: proc() {
	project_look() // what another program has written there is not undone
	p := engine.g.project
	p.main_scene = ed.scene_path
	if project_save(p) { set_status("Main scene = %s", ed.scene_path) }
}

// ---------------- the copy ----------------

settings_open :: proc() {
	s := &ed.settings
	settings_forget()
	project_look()
	data, _ := engine.read_file(project_path("project.nuvia"), context.temp_allocator)
	s.p = engine.parse_project(string(data))
	for a in engine.DEFAULT_ACTIONS {
		keys := engine.default_action_keys(a.name)
		for def in s.p.inputs { if def.name == a.name { keys = def.keys } }
		append(&s.actions, Action_Row{strings.clone(a.name), strings.join(keys, ", "), true})
	}
	for def in s.p.inputs { if !is_builtin_action(def.name) { append(&s.actions, Action_Row{strings.clone(def.name), strings.join(def.keys, ", "), false}) } }
	for a in s.p.autoloads { append(&s.globals, engine.Autoload{strings.clone(a.name), strings.clone(a.path)}) }
	codes := make([dynamic]string, context.temp_allocator)
	for c in s.p.font_lang { append(&codes, c) }
	for c in s.p.fallback_lang { if c not_in s.p.font_lang { append(&codes, c) } }
	slice.sort(codes[:])
	for c in codes { append(&s.fonts, Font_Row{strings.clone(c), strings.clone(s.p.font_lang[c]), strings.join(s.p.fallback_lang[c], ", ")}) }
	s.open = true
}

settings_close :: proc() {
	mu.get_container(&ed.ui.ctx, T("Project settings")).open = false
	ed.settings.open = false
	settings_forget()
}

@(private = "file")
settings_forget :: proc() {
	s := &ed.settings
	s.capture = -1
	for r in s.actions { delete(r.name); delete(r.keys) }
	for r in s.globals { delete(r.name); delete(r.path) }
	for r in s.fonts { delete(r.code); delete(r.font); delete(r.others) }
	clear(&s.actions); clear(&s.globals); clear(&s.fonts)
	engine.set_text(&s.password, "")
	engine.set_text(&s.problem, "")
	engine.project_destroy(&s.p)
}

is_builtin_action :: proc(name: string) -> bool {
	for a in engine.DEFAULT_ACTIONS { if a.name == name { return true } }
	return false
}

@(private = "file")
parts :: proc(list: string) -> []string {
	out := make([dynamic]string, context.temp_allocator)
	rest := list
	for part in strings.split_iterator(&rest, ",") { if t := strings.trim_space(part); t != "" { append(&out, t) } }
	return out[:]
}

// Why it cannot be saved as it is, or "".
settings_problem :: proc() -> string {
	s := &ed.settings
	for r, i in s.actions {
		if r.name == "" || strings.contains_any(r.name, " \t=#") { return fmt.tprintf(T("Input action %d needs a name without spaces"), i + 1) }
		for q in s.actions[:i] { if q.name == r.name { return fmt.tprintf(T("Input action '%s' appears twice"), r.name) } }
		for k in parts(r.keys) { if engine.input_code(k) == .UNKNOWN { return fmt.tprintf("%s%s", fmt.tprintf(T("'%s' is not a key name (action %s)"), k, r.name), ks.did_you_mean(k, engine.key_names())) } }
	}
	for r, i in s.fonts {
		if r.code == "" || strings.contains_any(r.code, " \t=#") { return fmt.tprintf(T("Language font %d needs a language code (es, ja, zh-TW...)"), i + 1) }
		for q in s.fonts[:i] { if q.code == r.code { return fmt.tprintf(T("Language '%s' appears twice in the fonts"), r.code) } }
	}
	names := s.p.layer_names
	for n, i in names { for m in names[:i] { if n != "" && m == n { return fmt.tprintf(T("Layer name '%s' appears twice"), n) } } }
	for r, i in s.globals {
		if !ks.is_name(r.name) { return fmt.tprintf(T("Global %d needs a name made of letters, digits and _"), i + 1) }
		if r.name in engine.g.interp.globals { return fmt.tprintf(T("'%s' is already used by the engine"), r.name) }
		for q in s.globals[:i] { if q.name == r.name { return fmt.tprintf(T("Global '%s' appears twice"), r.name) } }
		if r.path == "" { return fmt.tprintf(T("Global '%s' needs a script or scene"), r.name) }
	}
	if s.p.package_name != "" { if problem := engine.package_problem(s.p.package_name); problem != "" { return fmt.tprintf("%s: %s", T("Android package"), problem) } }
	for color in ([]string{s.p.background, s.p.icon_background}) { if _, ok := engine.color_from_hex(color); !ok && color != "" { return fmt.tprintf(T("'%s' is not a colour: write it like #2a3050"), color) } }
	files := make([dynamic]string, context.temp_allocator)
	append(&files, s.p.main_scene, s.p.icon)
	append(&files, ..parts(s.p.translations))
	append(&files, ..s.p.font_fallback)
	for r in s.fonts { append(&files, r.font); append(&files, ..parts(r.others)) }
	for r in s.globals { append(&files, r.path) }
	for f in files { if f != "" && !engine.vfs_exists(f) { return fmt.tprintf(T("there is no file %s"), f) } }
	return ""
}

settings_apply :: proc() -> bool {
	s := &ed.settings
	problem := settings_problem()
	if problem == "" {
		p := s.p // with the rows: they only have to last until it is written
		context.allocator = context.temp_allocator
		inputs := make([dynamic]engine.Input_Def)
		for r in s.actions {
			keys := parts(r.keys)
			if r.builtin && slice.equal(keys, engine.default_action_keys(r.name)) { continue } // only what is not as always
			append(&inputs, engine.Input_Def{r.name, keys})
		}
		p.inputs, p.autoloads = inputs[:], s.globals[:]
		p.font_lang, p.fallback_lang = {}, {}
		for r in s.fonts {
			if r.font != "" { p.font_lang[r.code] = r.font }
			if others := parts(r.others); len(others) > 0 { p.fallback_lang[r.code] = others }
		}
		if p.locale == "auto" { p.locale = "" }
		if s.password != "" { p.konsole_pass = engine.konsole_hash(s.password) }
		if !engine.save_project(p) { problem = fmt.tprintf(T("ERROR: could not save %s"), "project.nuvia") }
	}
	engine.set_text(&s.problem, problem)
	if problem != "" { set_status("%s", problem); return false }
	if s.password != "" { engine.set_text(&s.p.konsole_pass, engine.konsole_hash(s.password)); engine.set_text(&s.password, "") }
	project_reread()
	log_event(.Change, "Project settings saved (project.nuvia)")
	set_status("Project settings saved")
	return true
}

// ---------------- a key for an action ----------------

// While an action waits, the first key or button that goes down is for it. true = it was.
settings_capture :: proc(e: ^SDL.Event) -> bool {
	s := &ed.settings
	if !s.open || s.capture < 0 { return false }
	#partial switch e.type {
	case .KEYDOWN: capture_add(e.key.keysym.scancode)
	case .KEYUP, .TEXTINPUT:
	case .MOUSEBUTTONDOWN:
		if point_in(s.waiting, i32(f32(e.button.x) / ed.ui.scale), i32(f32(e.button.y) / ed.ui.scale)) || e.button.button < 1 || e.button.button > 5 { return false }
		capture_add(SDL.Scancode(engine.PSEUDO_MOUSE + int(e.button.button) - 1))
	case: return false
	}
	return true
}

@(private = "file")
capture_add :: proc(code: SDL.Scancode) {
	s := &ed.settings
	name := engine.input_code_name(code)
	if name == "" || s.capture >= len(s.actions) { return }
	r := &s.actions[s.capture]
	if !slice.contains(parts(r.keys), name) { engine.set_text(&r.keys, r.keys == "" ? name : fmt.tprintf("%s, %s", r.keys, name)) }
	s.capture = -1
}

@(private = "file")
capture_pads :: proc() {
	s := &ed.settings
	now := engine.pad_snapshot()
	for down, i in now { if down && !s.pads[i] && s.capture >= 0 { capture_add(SDL.Scancode(engine.PSEUDO_PAD + i)) } }
	s.pads = now
}

// ---------------- the window ----------------

@(private = "file")
name_of :: proc(ctx: ^mu.Context, label: string) {
	r := mu.layout_next(ctx)
	font := mu.Font(&ed.ui.fonts[.Sans])
	if ctx.text_width(font, label) > r.w - 4 { font = mu.Font(&ed.ui.fonts[.Small]) }
	if w := ctx.text_width(font, label); w > r.w - 4 { ui_tip(&ed.ui, mu.get_id(ctx, "name"), r, mu.mouse_over(ctx, r), label) }
	mu.push_clip_rect(ctx, r)
	mu.draw_text(ctx, font, label, {r.x + 2, r.y + (r.h - ctx.text_height(font)) / 2}, mu_col(C_TEXT))
	mu.pop_clip_rect(ctx)
}

@(private = "file")
title_row :: proc(ctx: ^mu.Context, title: string) {
	mu.layout_row(ctx, {-1}, 26)
	r := mu.layout_next(ctx)
	font := mu.Font(&ed.ui.fonts[.Bold])
	mu.draw_text(ctx, font, title, {r.x + 2, r.y + (r.h - ctx.text_height(font)) / 2}, mu_col(C_TEXT_DIM))
}

// A name and a text. `key` tells it apart from the other fields.
@(private = "file")
text_cell :: proc(ctx: ^mu.Context, key, label, value: string, hint := "") -> (text: string, given: bool) {
	mu.layout_row(ctx, {SIDE, -1}, 26)
	name_of(ctx, label)
	text, given = text_field(ctx, fmt.tprintf("settings.%s", key), value, hint = hint)
	return strings.trim_space(text), given
}

@(private = "file")
file_cell :: proc(ctx: ^mu.Context, key, label, value: string, ends: []string, choose: string) -> (text: string, given: bool) {
	mu.layout_row(ctx, {SIDE, -40, 30}, 26)
	name_of(ctx, label)
	token := fmt.tprintf("settings.%s", key)
	text, given = text_field(ctx, token, value)
	if icon_button(ctx, IC_FOLDER_OPEN, T("Choose from a list...")) { pick_file(token, T(choose), ends, value) }
	if picked, ok := pick_take(token); ok { return picked, picked != value }
	return strings.trim_space(text), given
}

@(private = "file")
setting_row :: proc(ctx: ^mu.Context, r: ^Setting) {
	if r.only != nil && !r.only() { return }
	at := rawptr(uintptr(&ed.settings.p) + r.at)
	label := T(r.label)
	mu.push_id(ctx, r.label)
	defer mu.pop_id(ctx)
	switch r.kind {
	case .Title: title_row(ctx, label)
	case .Note:  note(ctx, label)
	case .Rows:
		title_row(ctx, label)
		r.rows(ctx)
	case .Text:
		if text, given := text_cell(ctx, r.label, label, (^string)(at)^, r.hint); given { engine.set_text((^string)(at), text) }
	case .File:
		if text, given := file_cell(ctx, r.label, label, (^string)(at)^, r.words, r.choose); given { engine.set_text((^string)(at), text) }
	case .List:
		list := (^[]string)(at)
		if text, given := text_cell(ctx, r.label, label, strings.join(list^, ", ", context.temp_allocator), r.hint); given {
			for x in list { delete(x) }
			delete(list^)
			list^ = slice.clone(parts(text))
			for &x in list { x = strings.clone(x) }
		}
	case .Choice:
		value := (^string)(at)
		mu.layout_row(ctx, {SIDE, 200}, 26)
		name_of(ctx, label)
		if i := choice(ctx, r.words, value^ == "" ? r.words[0] : value^); i >= 0 { engine.set_text(value, i == 0 ? "" : r.words[i]) }
	case .Switch:
		mu.layout_row(ctx, {SIDE, 200}, 26)
		name_of(ctx, label)
		if i := choice(ctx, r.words, r.words[(^bool)(at)^ ? 1 : 0]); i >= 0 { (^bool)(at)^ = i == 1 }
	case .Unless:
		@(static) yes: bool // microui knows a box by where its value is
		yes = !(^bool)(at)^
		mu.layout_row(ctx, {SIDE, -1}, 26)
		name_of(ctx, label)
		if .CHANGE in mu.checkbox(ctx, "", &yes) { (^bool)(at)^ = !yes }
	case .Whole:
		w := [3]i32{SIDE, 110, 110}
		mu.layout_row(ctx, w[:r.count + 1], 26)
		name_of(ctx, label)
		for i in 0 ..< r.count {
			x := (^int)(uintptr(at) + uintptr(i * size_of(int)))
			if y, changed, _ := number_cell(ctx, i, f64(x^), r.step, r.format, true); changed { x^ = int(math.round(clamp(y, r.least, r.most))) }
		}
	case .Number:
		mu.layout_row(ctx, {SIDE, 110}, 26)
		name_of(ctx, label)
		x := (^f32)(at)
		if y, changed, _ := number_cell(ctx, 0, f64(x^), r.step, r.format, false); changed { x^ = f32(clamp(y, r.least, r.most)) }
	}
}

@(private = "file")
konsole_on :: proc() -> bool { return ed.settings.p.konsole == "on" }

@(private = "file")
layer_rows :: proc(ctx: ^mu.Context) {
	note(ctx, T("Scripts can use the name instead of the number: body.layer = \"enemies\". A layer without a name keeps working by its number."))
	names := &ed.settings.p.layer_names
	for row in 0 ..< 16 { // two columns: 1-16 and 17-32
		mu.layout_row(ctx, {26, 210, 26, 210}, 26)
		for i in ([2]int{row, row + 16}) {
			mu.label(ctx, fmt.tprint(i + 1))
			if text, given := text_field(ctx, fmt.tprintf("settings.layer%d", i), names[i]); given {
				name, _ := strings.remove_all(strings.trim_space(text), "\"", context.temp_allocator)
				engine.set_text(&names[i], name)
			}
		}
	}
}

@(private = "file")
action_rows :: proc(ctx: ^mu.Context) {
	s := &ed.settings
	note(ctx, T("Each action lists the keys that trigger it (names like Space, Left, A, Left Shift). Use Input.is_action_pressed(\"name\"). The ui_* actions come with defaults."))
	capture_pads()
	drop := -1
	add, wait := T("Add keyboard key"), T("Press a button...")
	w := max(ctx.text_width(ctx.style.font, add), ctx.text_width(ctx.style.font, wait)) + 20
	for &a, i in s.actions {
		mu.push_id(ctx, uintptr(i + 1))
		mu.layout_row(ctx, {120, -(w + 28 + 2 * ctx.style.spacing + 1), w, 28}, 26)
		if a.builtin { name_of(ctx, a.name) } else if text, given := text_field(ctx, fmt.tprintf("settings.action%d", i), a.name); given { engine.set_text(&a.name, strings.trim_space(text)) }
		if text, given := text_field(ctx, fmt.tprintf("settings.keys%d", i), a.keys, whole = false); given { engine.set_text(&a.keys, strings.trim_space(text)) }
		if .SUBMIT in mu.button(ctx, s.capture == i ? wait : add) { s.capture = s.capture == i ? -1 : i }
		if s.capture == i { s.waiting = ctx.last_rect }
		if a.builtin { mu.layout_next(ctx) } else if icon_button(ctx, IC_CLOSE_X, T("Remove")) { drop = i }
		mu.pop_id(ctx)
	}
	if drop >= 0 { delete(s.actions[drop].name); delete(s.actions[drop].keys); ordered_remove(&s.actions, drop); s.capture = -1 }
	if buttons(ctx, {"New action"}) == 0 {
		name := "action"
		for n := 1;; n += 1 {
			name = fmt.tprintf("action%d", n)
			used := false
			for a in s.actions { used ||= a.name == name }
			if !used { break }
		}
		append(&s.actions, Action_Row{strings.clone(name), "", false})
	}
}

@(private = "file")
font_rows :: proc(ctx: ^mu.Context) {
	s := &ed.settings
	note(ctx, T("Han characters look different in Japanese and Chinese, so each language can have its own fonts. 'Font' is used by the Labels that do not choose one; 'Fallback fonts' are tried first in that language, then the general list above."))
	drop := -1
	for &f, i in s.fonts {
		mu.push_id(ctx, uintptr(i + 1))
		if text, given := text_cell(ctx, fmt.tprintf("code%d", i), T("Language code"), f.code); given { engine.set_text(&f.code, text) }
		if text, given := file_cell(ctx, fmt.tprintf("font%d", i), T("Font"), f.font, FONT_FILES, "Choose a font"); given { engine.set_text(&f.font, text) }
		if text, given := text_cell(ctx, fmt.tprintf("others%d", i), T("Fallback fonts"), f.others); given { engine.set_text(&f.others, text) }
		if buttons(ctx, {"Remove"}, SIDE) == 0 { drop = i }
		mu.pop_id(ctx)
	}
	if drop >= 0 { f := s.fonts[drop]; delete(f.code); delete(f.font); delete(f.others); ordered_remove(&s.fonts, drop) }
	if buttons(ctx, {"Add language font"}) == 0 { append(&s.fonts, Font_Row{}) }
}

@(private = "file")
global_rows :: proc(ctx: ^mu.Context) {
	s := &ed.settings
	note(ctx, T("Scripts or scenes created when the game starts, in this order. They stay alive when the scene changes and any script can use them by name, e.g. Score.points. Pick names of your own."))
	drop, up := -1, -1
	for &g, i in s.globals {
		mu.push_id(ctx, uintptr(i + 1))
		if text, given := text_cell(ctx, fmt.tprintf("global%d", i), T("Name"), g.name); given { engine.set_text(&g.name, text) }
		if text, given := file_cell(ctx, fmt.tprintf("path%d", i), T("Script or scene"), g.path, {".ks", ".nscn"}, "Choose a script or scene"); given { engine.set_text(&g.path, text) }
		switch buttons(ctx, i > 0 ? {"Remove", "Move up"} : {"Remove"}, SIDE) {
		case 0: drop = i
		case 1: up = i
		}
		mu.pop_id(ctx)
	}
	if up > 0 { slice.swap(s.globals[:], up, up - 1) }
	if drop >= 0 { delete(s.globals[drop].name); delete(s.globals[drop].path); ordered_remove(&s.globals, drop) }
	if buttons(ctx, {"Add global"}) == 0 { append(&s.globals, engine.Autoload{}) }
}

@(private = "file")
password_rows :: proc(ctx: ^mu.Context) {
	s := &ed.settings
	if text, given := text_cell(ctx, "password", T("New password"), s.password); given { engine.set_text(&s.password, text) }
	if s.p.konsole_pass == "" { note(ctx, T("No password: anyone who knows the key combination can open it. Default combination: ctrl+shift+f10.")); return }
	note(ctx, T("A password is set. Type a new one to change it. Only a hash is saved."))
	if buttons(ctx, {"Remove password"}) == 0 { engine.set_text(&s.p.konsole_pass, "") }
}

@(private = "file")
button_wide :: proc(ctx: ^mu.Context, name: string) -> i32 { return max(ctx.text_width(ctx.style.font, T(name)) + 36, 110) }

// How wide a row of them is.
buttons_wide :: proc(ctx: ^mu.Context, names: []string) -> (wide: i32) {
	for n in names { wide += button_wide(ctx, n) + ctx.style.spacing }
	return wide - ctx.style.spacing
}

// Buttons in a row, each one as wide as its text. Gives which one was pressed, or -1.
buttons :: proc(ctx: ^mu.Context, names: []string, from: i32 = 0) -> (pressed: int) {
	widths := make([dynamic]i32, context.temp_allocator)
	if from > 0 { append(&widths, from) }
	for n in names { append(&widths, button_wide(ctx, n)) }
	mu.layout_row(ctx, widths[:], 28)
	if from > 0 { mu.layout_next(ctx) }
	pressed = -1
	for n, i in names { if .SUBMIT in mu.button(ctx, T(n)) { pressed = i } }
	return
}

settings_window :: proc(ctx: ^mu.Context, w, h: i32) {
	s := &ed.settings
	if !s.open { return }
	title := T("Project settings")
	cnt := mu.get_container(ctx, title)
	if cnt.rect.w == 0 || !cnt.open { cnt.rect = {(w - 760) / 2, 60, 760, min(h - 90, 660)}; cnt.open = true; mu.bring_to_front(ctx, cnt) }
	done := false
	if mu.begin_window(ctx, title, cnt.rect, {.NO_RESIZE}) {
		// The section of this frame: when another one is chosen, the field that is being written there has yet to give what it has
		section, query := s.section, strings.trim_space(string(s.query[:s.query_len]))
		mu.layout_row(ctx, {190, -1}, -76)
		mu.begin_panel(ctx, "settings_sections")
		mu.layout_row(ctx, {-1}, 28)
		tbox(ctx, s.query[:], &s.query_len, T("Search settings..."))
		for name, i in SECTIONS {
			mu.layout_row(ctx, {-1}, 30)
			id, r := mu.get_id(ctx, name), mu.layout_next(ctx)
			mu.update_control(ctx, id, r, {})
			mu_fill_round(ctx, r, 4, mu_col(section == i && query == "" ? C_ACCENT_BG : ctx.hover_id == id ? C_OVER : {0, 0, 0, 0}))
			mu.draw_control_text(ctx, T(name), r, .TEXT, {})
			if ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == id { s.section, s.query_len, s.capture = i, 0, -1 }
		}
		mu.end_panel(ctx)
		mu.begin_panel(ctx, "settings_body")
		found := false
		for &r in SETTINGS {
			if query == "" { if r.section == section { setting_row(ctx, &r) }; continue }
			if r.kind == .Title || r.kind == .Note { continue }
			if !uni.has(T(r.label), query) && !uni.has(r.label, query) { continue }
			found = true
			setting_row(ctx, &r)
		}
		if query != "" && !found { mu.layout_row(ctx, {-1}, 26); mu.label(ctx, T("No results.")) }
		mu.end_panel(ctx)
		mu.layout_row(ctx, {-1}, 22)
		r := mu.layout_next(ctx)
		if s.problem != "" { mu.draw_text(ctx, ctx.style.font, s.problem, {r.x + 4, r.y + 2}, mu_col(C_WARN)) }
		switch buttons(ctx, {"Apply", "Apply & close", "Cancel"}) {
		case 0: settings_apply()
		case 1: done = settings_apply()
		case 2: done = true
		}
		mu.end_window(ctx)
	}
	if done || !cnt.open { settings_close() }
}
