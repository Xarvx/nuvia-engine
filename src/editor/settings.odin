package editor

import "core:fmt"
import "core:slice"
import "core:strings"
import SDL "vendor:sdl2"
import mu "vendor:microui"
import "../engine"
import ks "../kscript"

// Project settings window (Project > Project settings...): every key of project.nuvia, edited with fields and
// written back with "Apply".

Settings :: struct {
	open:      bool,
	name:      [96]u8, name_len: int,
	main:      [128]u8, main_len: int,
	icon:      [128]u8, icon_len: int,
	pkg:       [128]u8, pkg_len: int,
	ver:       [32]u8, ver_len: int,
	trans:     [256]u8, trans_len: int,
	loc:       [16]u8, loc_len: int,
	fbk:       [16]u8, fbk_len: int,
	ffb:       [256]u8, ffb_len: int, // font_fallback (comma separated)
	orient:    int, // 0 auto, 1 landscape, 2 portrait
	renderer:  int, // 0 auto, 1 software
	width, height, version_code, max_fps: f32,
	render_scale: f32,
	gravity: f32,
	aa:        bool,
	section:   int,
	query:     [48]u8, query_len: int, // search box above the section list
	actions:   [dynamic]Action_Row,
	capture:   int, // action row waiting for a key press (-1: none); capture_on tells if it is active
	capture_on: bool,
	keys_prev: [SDL.NUM_SCANCODES]u8,
	pad_prev:  [30]bool,
	mouse_prev: u32,
	cap_rect:  mu.Rect, // the "Press a key..." button (a click on it must not count as Mouse Left)
	globals:   [dynamic]Global_Row,
	lang_fonts: [dynamic]Lang_Font_Row,
	layers:    [32]Layer_Row,
	problem:   string,
	yaxis:     int, // 0 down, 1 up
	kon:       int, // 0 auto (debug only), 1 on (also in release), 2 off
	kkey:      [32]u8, kkey_len: int,
	kpass:     [64]u8, kpass_len: int, // typed here, hashed on Apply and cleared: only the hash is saved
	kpass_hash: string,
}

Action_Row :: struct { name: [48]u8, name_len: int, keys: [96]u8, keys_len: int, builtin: bool }
// One language of "Fonts per language": its own default font and the fallback fonts tried first (font.<code>, font_fallback.<code>)
Lang_Font_Row :: struct { code: [16]u8, code_len: int, font: [128]u8, font_len: int, fallback: [256]u8, fb_len: int }
Layer_Row :: struct { name: [40]u8, name_len: int }
Global_Row :: struct { name: [48]u8, name_len: int, path: [128]u8, path_len: int }

// Every setting by the label it shows, with the section it lives in (the search box lists the ones that match).
Setting_Entry :: struct { label: string, section: int }
SETTING_INDEX :: [?]Setting_Entry{
	{"Name", 0}, {"Main scene", 0},
	{"Width x Height", 1}, {"Orientation", 1}, {"Y axis", 1}, {"Max FPS (0=off)", 1}, {"3D renderer", 1}, {"3D resolution", 1}, {"3D smooth edges", 1},
	{"2D gravity (px/s²)", 2}, {"COLLISION LAYER NAMES", 2},
	{"INPUT ACTIONS", 3}, {"Add keyboard key", 3}, {"New action", 3},
	{"Translation files", 4}, {"Default language", 4}, {"Fallback language", 4}, {"Fallback fonts (.ttf, comma separated)", 4}, {"FONTS PER LANGUAGE", 4}, {"Add language font", 4},
	{"GLOBALS (AUTOLOAD)", 5}, {"Add global", 5},
	{"Konsole in release", 6}, {"Open with (release)", 6}, {"New password", 6}, {"Remove password", 6},
	{"Icon (png)", 7}, {"Android package", 7}, {"Version", 7}, {"Version code", 7},
}

SECTIONS :: [?]string{"General", "Display", "Physics", "Input", "Languages", "Globals", "Konsole", "Export"}

ORIENTATIONS :: [?]string{"auto", "landscape", "portrait"}
RENDERERS    :: [?]string{"auto", "software", "gl"}

index_of :: proc(list: []string, s: string) -> int {
	for x, i in list { if x == s { return i } }
	return 0
}

settings_open :: proc() {
	p := engine.g.project
	s := &ed.settings
	set_buf(s.name[:], &s.name_len, p.name)
	set_buf(s.main[:], &s.main_len, p.main_scene)
	set_buf(s.icon[:], &s.icon_len, p.icon)
	set_buf(s.pkg[:], &s.pkg_len, p.package_name)
	set_buf(s.ver[:], &s.ver_len, p.version)
	set_buf(s.trans[:], &s.trans_len, p.translations)
	set_buf(s.loc[:], &s.loc_len, p.locale == "" ? "auto" : p.locale)
	set_buf(s.fbk[:], &s.fbk_len, p.fallback_locale)
	set_buf(s.ffb[:], &s.ffb_len, strings.join(p.font_fallback, ", ", context.temp_allocator))
	o := ORIENTATIONS
	r := RENDERERS
	s.orient = index_of(o[:], p.orientation)
	s.renderer = index_of(r[:], p.renderer)
	s.width, s.height = f32(p.width), f32(p.height)
	s.version_code, s.max_fps = f32(p.version_code), f32(p.max_fps)
	s.render_scale = p.render_scale
	s.gravity = p.gravity
	s.aa = !p.no_antialias
	clear(&s.actions)
	clear(&s.globals)
	clear(&s.lang_fonts)
	{ // one row per language that has a font or fallback list
		codes := make([dynamic]string, context.temp_allocator)
		for c in p.font_lang { append(&codes, c) }
		for c in p.fallback_lang { if c not_in p.font_lang { append(&codes, c) } }
		slice.sort(codes[:])
		for c in codes {
			r: Lang_Font_Row
			set_buf(r.code[:], &r.code_len, c)
			set_buf(r.font[:], &r.font_len, p.font_lang[c] or_else "")
			set_buf(r.fallback[:], &r.fb_len, strings.join(p.fallback_lang[c] or_else nil, ", ", context.temp_allocator))
			append(&s.lang_fonts, r)
		}
	}
	for a in engine.DEFAULT_ACTIONS {
		r: Action_Row
		keys: []string
		for def in p.inputs { if def.name == a.name { keys = def.keys } }
		if keys == nil { keys = engine.default_action_keys(a.name) }
		set_buf(r.name[:], &r.name_len, a.name)
		set_buf(r.keys[:], &r.keys_len, strings.join(keys, ", ", context.temp_allocator))
		r.builtin = true
		append(&s.actions, r)
	}
	for def in p.inputs {
		if is_builtin_action(def.name) { continue }
		r: Action_Row
		set_buf(r.name[:], &r.name_len, def.name)
		set_buf(r.keys[:], &r.keys_len, strings.join(def.keys, ", ", context.temp_allocator))
		append(&s.actions, r)
	}
	for a in p.autoloads {
		r: Global_Row
		set_buf(r.name[:], &r.name_len, a.name)
		set_buf(r.path[:], &r.path_len, a.path)
		append(&s.globals, r)
	}
	for nm, i in p.layer_names { set_buf(s.layers[i].name[:], &s.layers[i].name_len, nm) }
	s.capture, s.capture_on, s.problem = -1, false, ""
	s.yaxis = p.y_up ? 1 : 0
	s.kon = p.konsole == "on" ? 1 : (p.konsole == "off" ? 2 : 0)
	set_buf(s.kkey[:], &s.kkey_len, p.konsole_key)
	s.kpass_len = 0
	s.kpass_hash = p.konsole_pass
	s.open = true
}

is_builtin_action :: proc(name: string) -> bool {
	for a in engine.DEFAULT_ACTIONS { if a.name == name { return true } }
	return false
}

// Checks the Input and Globals tables; returns "" when they can be saved.
settings_check :: proc() -> string {
	s := &ed.settings
	for &r, i in s.actions {
		n := string(r.name[:r.name_len])
		if n == "" || strings.contains_any(n, " \t=#") { return fmt.tprintf(T("Input action %d needs a name without spaces"), i + 1) }
		for &r2, j in s.actions { if j < i && string(r2.name[:r2.name_len]) == n { return fmt.tprintf(T("Input action '%s' appears twice"), n) } }
		for k in strings.split(string(r.keys[:r.keys_len]), ",", context.temp_allocator) {
			t := strings.trim_space(k)
			if t != "" && engine.input_code(t) == .UNKNOWN { return fmt.tprintf(T("'%s' is not a key name (action %s)"), t, n) }
		}
	}
	for &r, i in s.lang_fonts {
		c := string(r.code[:r.code_len])
		if c == "" || strings.contains_any(c, " \t=#") { return fmt.tprintf(T("Language font %d needs a language code (es, ja, zh-TW...)"), i + 1) }
		for &r2, j in s.lang_fonts { if j < i && string(r2.code[:r2.code_len]) == c { return fmt.tprintf(T("Language '%s' appears twice in the fonts"), c) } }
	}
	for &r, i in s.layers {
		n := strings.trim_space(string(r.name[:r.name_len]))
		if n == "" { continue }
		for &r2, j in s.layers { if j < i && strings.trim_space(string(r2.name[:r2.name_len])) == n { return fmt.tprintf(T("Layer name '%s' appears twice"), n) } }
	}
	for &r, i in s.globals {
		n := string(r.name[:r.name_len])
		if !ks.is_name(n) { return fmt.tprintf(T("Global %d needs a name made of letters, digits and _"), i + 1) }
		if n in engine.g.interp.globals { return fmt.tprintf(T("'%s' is already used by the engine"), n) }
		for &r2, j in s.globals { if j < i && string(r2.name[:r2.name_len]) == n { return fmt.tprintf(T("Global '%s' appears twice"), n) } }
		if r.path_len == 0 { return fmt.tprintf(T("Global '%s' needs a script or scene"), n) }
	}
	return ""
}

settings_apply :: proc() -> bool {
	s := &ed.settings
	g := engine.g
	s.problem = settings_check()
	if s.problem != "" { set_status("ERROR: %s", s.problem); return false }
	{
		defs := make([dynamic]engine.Input_Def)
		for &r in s.actions {
			name := string(r.name[:r.name_len])
			keys := make([dynamic]string)
			for k in strings.split(string(r.keys[:r.keys_len]), ",", context.temp_allocator) { if t := strings.trim_space(k); t != "" { append(&keys, strings.clone(t)) } }
			if r.builtin { // only what differs from the built-in keys
				d := engine.default_action_keys(name)
				if strings.join(d, ",", context.temp_allocator) == strings.join(keys[:], ",", context.temp_allocator) { continue }
			}
			append(&defs, engine.Input_Def{strings.clone(name), keys[:]})
		}
		g.project.inputs = defs[:]
		engine.actions_setup(g.project)
		gl := make([dynamic]engine.Autoload)
		for &r in s.globals { append(&gl, engine.Autoload{strings.clone(string(r.name[:r.name_len])), strings.clone(string(r.path[:r.path_len]))}) }
		g.project.autoloads = gl[:]
		g.project.y_up = s.yaxis == 1
		for &r, i in s.layers {
			nm, _ := strings.remove_all(strings.trim_space(string(r.name[:r.name_len])), "\"", context.temp_allocator)
			g.project.layer_names[i] = strings.clone(nm)
		}
		g.view_size = {f32(g.project.width), f32(g.project.height)}
		g.project.konsole = s.kon == 1 ? "on" : (s.kon == 2 ? "off" : "")
		g.project.konsole_key = strings.clone(strings.trim_space(string(s.kkey[:s.kkey_len])))
		if s.kpass_len > 0 { s.kpass_hash = strings.clone(engine.konsole_hash(string(s.kpass[:s.kpass_len]))); s.kpass_len = 0 }
		g.project.konsole_pass = s.kpass_hash
	}
	o := ORIENTATIONS
	r := RENDERERS
	g.project.name = strings.clone(string(s.name[:s.name_len]))
	g.project.main_scene = strings.clone(string(s.main[:s.main_len]))
	g.project.icon = strings.clone(string(s.icon[:s.icon_len]))
	g.project.package_name = strings.clone(string(s.pkg[:s.pkg_len]))
	g.project.version = strings.clone(string(s.ver[:s.ver_len]))
	g.project.translations = strings.clone(strings.trim_space(string(s.trans[:s.trans_len])))
	g.project.locale = strings.clone(strings.trim_space(string(s.loc[:s.loc_len])))
	g.project.fallback_locale = strings.clone(strings.trim_space(string(s.fbk[:s.fbk_len])))
	{
		list := make([dynamic]string)
		for part in strings.split(string(s.ffb[:s.ffb_len]), ",", context.temp_allocator) { if t := strings.trim_space(part); t != "" { append(&list, strings.clone(t)) } }
		g.project.font_fallback = list[:]
	}
	{
		fl := make(map[string]string)
		fb := make(map[string][]string)
		for &r in s.lang_fonts {
			c := strings.clone(string(r.code[:r.code_len]))
			if r.font_len > 0 { fl[c] = strings.clone(strings.trim_space(string(r.font[:r.font_len]))) }
			list := make([dynamic]string)
			for part in strings.split(string(r.fallback[:r.fb_len]), ",", context.temp_allocator) { if t := strings.trim_space(part); t != "" { append(&list, strings.clone(t)) } }
			if len(list) > 0 { fb[c] = list[:] }
		}
		g.project.font_lang, g.project.fallback_lang = fl, fb
		engine.i18n.version += 1 // the fonts of the current language may have changed
	}
	if g.project.locale == "auto" { g.project.locale = "" }
	g.project.orientation = s.orient == 0 ? "" : strings.clone(o[s.orient])
	g.project.renderer = s.renderer == 0 ? "" : strings.clone(r[s.renderer])
	g.project.width, g.project.height = max(int(s.width), 16), max(int(s.height), 16)
	g.project.version_code, g.project.max_fps = max(int(s.version_code), 1), max(int(s.max_fps), 0)
	g.project.render_scale = clamp(s.render_scale, 0.25, 1)
	g.project.gravity = s.gravity
	g.project.no_antialias = !s.aa
	g.view_size = {f32(g.project.width), f32(g.project.height)}
	if engine.save_project(g.project) {
		log_event(.Change, "Project settings saved (project.nuvia)")
		set_status("Project settings saved")
	} else {
		set_status("ERROR: could not write project.nuvia")
	}
	return true
}

choice_row :: proc(ctx: ^mu.Context, label: string, names: []string, cur: ^int) {
	w := make([]i32, len(names) + 1, context.temp_allocator)
	w[0] = 110
	for i in 1 ..= len(names) { w[i] = 86 }
	mu.layout_row(ctx, w, 26)
	mu.label(ctx, label)
	for n, i in names {
		id := mu.get_id(ctx, n)
		r := mu.layout_next(ctx)
		mu.update_control(ctx, id, r, {})
		on := cur^ == i
		hov := ctx.hover_id == id
		mu_fill_round(ctx, r, 4, mu_col(on ? C_ACCENT_BG : (hov ? [4]u8{44, 49, 62, 255} : [4]u8{32, 35, 44, 255})))
		mu.draw_control_text(ctx, n, r, .TEXT, {})
		if ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == id { cur^ = i }
	}
}

text_row :: proc(ctx: ^mu.Context, label: string, buf: []u8, n: ^int) {
	mu.layout_row(ctx, {150, -1}, 26)
	mu.label(ctx, label)
	tbox(ctx, buf, n)
}

// Appends a key / button name to the keys of the row being captured.
capture_add :: proc(s: ^Settings, name: string) {
	if name == "" || s.capture < 0 || s.capture >= len(s.actions) { return }
	r := &s.actions[s.capture]
	cur := string(r.keys[:r.keys_len])
	set_buf(r.keys[:], &r.keys_len, cur == "" ? name : fmt.tprintf("%s, %s", cur, name))
	s.capture_on = false
}

// Keeps the previous mouse / gamepad state fresh while nothing is being captured.
capture_idle :: proc(s: ^Settings) {
	mx, my: i32
	s.mouse_prev = mouse_state(&mx, &my)
	s.pad_prev = engine.pad_snapshot()
}

// One row of the key capture: while `capture_on`, the first key, mouse button or gamepad button that goes down is appended.
capture_key :: proc(s: ^Settings) {
	mx, my: i32
	mb := mouse_state(&mx, &my)
	over_button := point_in(s.cap_rect, mx, my)
	for b in 0 ..< 5 {
		bit := u32(1) << u32(b)
		if mb & bit != 0 && s.mouse_prev & bit == 0 && !over_button && s.capture_on { capture_add(s, engine.input_code_name(SDL.Scancode(engine.PSEUDO_MOUSE + b))) }
	}
	s.mouse_prev = mb
	pads := engine.pad_snapshot()
	for v, i in pads {
		if v && !s.pad_prev[i] && s.capture_on { capture_add(s, engine.input_code_name(SDL.Scancode(engine.PSEUDO_PAD + i))) }
	}
	s.pad_prev = pads
	state := SDL.GetKeyboardState(nil)
	for sc in 4 ..< SDL.NUM_SCANCODES {
		down := state[sc]
		if down != 0 && s.keys_prev[sc] == 0 && s.capture >= 0 && s.capture < len(s.actions) {
			capture_add(s, string(SDL.GetScancodeName(SDL.Scancode(sc))))
			s.capture_on = false
		}
		s.keys_prev[sc] = down
	}
}

section_header :: proc(ctx: ^mu.Context, title: string) {
	mu.layout_row(ctx, {-1}, 26)
	mu.label(ctx, title)
}

settings_section :: proc(ctx: ^mu.Context, s: ^Settings) {
	o := ORIENTATIONS
	r := RENDERERS
	switch s.section {
	case 0: // General
		section_header(ctx, T("GAME"))
		text_row(ctx, T("Name"), s.name[:], &s.name_len)
		picker_field(ctx, T("Main scene"), s.main[:], &s.main_len, .File, T("Choose the first scene of the game"), []string{".nscn"}, label_w = 150)
		mu.layout_row(ctx, {-1}, 40)
		mu.label(ctx, T("Saved in project.nuvia. Drag the number fields, or double-click to type."))
	case 1: // Display
		section_header(ctx, T("WINDOW / GAME SIZE"))
		mu.layout_row(ctx, {150, 120, 120}, 26)
		mu.label(ctx, T("Width x Height"))
		num(ctx, &s.width, 1, "%.0f")
		num(ctx, &s.height, 1, "%.0f")
		choice_row(ctx, T("Orientation"), o[:], &s.orient)
		section_header(ctx, T("Y AXIS"))
		ya := [?]string{"down", "up"}
		choice_row(ctx, T("Y axis"), ya[:], &s.yaxis)
		mu.layout_row(ctx, {-1}, 66)
		mu.text(ctx, T("Down: y grows towards the bottom of the screen (like most 2D engines). Up: y grows upwards, the origin is the bottom-left corner and positive rotation is counterclockwise. Changing it moves every node: choose it when the project starts."))
		section_header(ctx, T("PERFORMANCE / RENDER"))
		mu.layout_row(ctx, {150, 120}, 26)
		mu.label(ctx, T("Max FPS (0=off)"))
		num(ctx, &s.max_fps, 1, "%.0f")
		choice_row(ctx, T("3D renderer"), r[:], &s.renderer)
		mu.layout_row(ctx, {150, 120}, 26)
		mu.label(ctx, T("3D resolution"))
		num(ctx, &s.render_scale, 0.005, "%.2f")
		mu.layout_row(ctx, {150, -1}, 26)
		mu.label(ctx, T("3D smooth edges"))
		mu.checkbox(ctx, "", &s.aa)
	case 2: // Physics
		section_header(ctx, T("PHYSICS"))
		mu.layout_row(ctx, {150, 120}, 26)
		mu.label(ctx, T("2D gravity (px/s²)"))
		num(ctx, &s.gravity, 5, "%.0f")
		section_header(ctx, T("COLLISION LAYER NAMES"))
		mu.layout_row(ctx, {-1}, 48)
		mu.text(ctx, T("Scripts can use the name instead of the number: body.layer = \"enemies\". A layer without a name keeps working by its number."))
		for row in 0 ..< 16 { // two columns: 1-16 and 17-32
			mu.layout_row(ctx, {26, 210, 26, 210}, 26)
			for i in ([2]int{row, row + 16}) {
				mu.push_id(ctx, uintptr(i + 1))
				mu.label(ctx, fmt.tprintf("%d", i + 1))
				tbox(ctx, s.layers[i].name[:], &s.layers[i].name_len)
				mu.pop_id(ctx)
			}
		}
	case 3: // Input
		section_header(ctx, T("INPUT ACTIONS"))
		mu.layout_row(ctx, {-1}, 44)
		mu.text(ctx, T("Each action lists the keys that trigger it (names like Space, Left, A, Left Shift). Use Input.is_action_pressed(\"name\"). The ui_* actions come with defaults."))
		if s.capture_on { capture_key(s) } else {
			capture_idle(s) // keep the key state fresh so a held key does not count when capture starts
			state := SDL.GetKeyboardState(nil)
			for sc in 4 ..< SDL.NUM_SCANCODES { s.keys_prev[sc] = state[sc] }
		}
		del := -1
		for &a, i in s.actions {
			mu.push_id(ctx, uintptr(i))
			mu.layout_row(ctx, {120, -150, 112, 28}, 26)
			if a.builtin { mu.label(ctx, string(a.name[:a.name_len])) } else { tbox(ctx, a.name[:], &a.name_len) }
			tbox(ctx, a.keys[:], &a.keys_len)
			waiting := s.capture_on && s.capture == i
			if .SUBMIT in mu.button(ctx, waiting ? T("Press a button...") : T("Add keyboard key")) { s.capture, s.capture_on = i, !waiting }
			if waiting { s.cap_rect = ctx.last_rect }
			if !a.builtin { if .SUBMIT in mu.button(ctx, "x") { del = i } } else { mu.label(ctx, "") }
			mu.pop_id(ctx)
		}
		if del >= 0 { ordered_remove(&s.actions, del); s.capture_on = false }
		mu.layout_row(ctx, {160, -1}, 30)
		if .SUBMIT in mu.button(ctx, T("New action")) { a: Action_Row; set_buf(a.name[:], &a.name_len, fmt.tprintf("action%d", len(s.actions) + 1)); append(&s.actions, a) }
	case 4: // Languages
		section_header(ctx, T("LANGUAGES"))
		text_row(ctx, T("Translation files"), s.trans[:], &s.trans_len)
		text_row(ctx, T("Default language"), s.loc[:], &s.loc_len)
		text_row(ctx, T("Fallback language"), s.fbk[:], &s.fbk_len)
		text_row(ctx, T("Fallback fonts (.ttf, comma separated)"), s.ffb[:], &s.ffb_len)
		section_header(ctx, T("FONTS PER LANGUAGE"))
		mu.layout_row(ctx, {-1}, 66)
		mu.text(ctx, T("Han characters look different in Japanese and Chinese, so each language can have its own fonts. 'Font' is used by the Labels that do not choose one; 'Fallback fonts' are tried first in that language, then the general list above."))
		del_f := -1
		for &lr, i in s.lang_fonts {
			mu.push_id(ctx, uintptr(i))
			mu.layout_row(ctx, {-1}, 4)
			mu.layout_next(ctx)
			text_row(ctx, T("Language code"), lr.code[:], &lr.code_len)
			picker_field(ctx, T("Font"), lr.font[:], &lr.font_len, .File, T("Choose a font"), []string{".ttf"}, label_w = 150)
			text_row(ctx, T("Fallback fonts"), lr.fallback[:], &lr.fb_len)
			mu.layout_row(ctx, {150, 90, -1}, 26)
			mu.label(ctx, "")
			if .SUBMIT in mu.button(ctx, T("Remove")) { del_f = i }
			mu.pop_id(ctx)
		}
		if del_f >= 0 { ordered_remove(&s.lang_fonts, del_f) }
		mu.layout_row(ctx, {200, -1}, 30)
		if .SUBMIT in mu.button(ctx, T("Add language font")) { lr: Lang_Font_Row; append(&s.lang_fonts, lr) }
	case 5: // Globals
		section_header(ctx, T("GLOBALS (AUTOLOAD)"))
		mu.layout_row(ctx, {-1}, 66)
		mu.text(ctx, T("Scripts or scenes created when the game starts, in this order. They stay alive when the scene changes and any script can use them by name, e.g. Score.points. Pick names of your own."))
		del, up := -1, -1
		for &gr, i in s.globals {
			mu.push_id(ctx, uintptr(i))
			mu.layout_row(ctx, {-1}, 4)
			mu.layout_next(ctx)
			text_row(ctx, T("Name"), gr.name[:], &gr.name_len)
			picker_field(ctx, T("Script or scene"), gr.path[:], &gr.path_len, .File, T("Choose a script or scene"), []string{".ks", ".nscn"}, label_w = 150)
			mu.layout_row(ctx, {150, 90, 90, -1}, 26)
			mu.label(ctx, "")
			if i > 0 && .SUBMIT in mu.button(ctx, T("Move up")) { up = i }
			if !(i > 0) { mu.label(ctx, "") }
			if .SUBMIT in mu.button(ctx, T("Remove")) { del = i }
			mu.pop_id(ctx)
		}
		if up > 0 { s.globals[up], s.globals[up - 1] = s.globals[up - 1], s.globals[up] }
		if del >= 0 { ordered_remove(&s.globals, del) }
		mu.layout_row(ctx, {160, -1}, 30)
		if .SUBMIT in mu.button(ctx, T("Add global")) { gr: Global_Row; append(&s.globals, gr) }
	case 6: // Konsole
		section_header(ctx, T("KONSOLE (DEVELOPER CONSOLE)"))
		mu.layout_row(ctx, {-1}, 66)
		mu.text(ctx, T("In development runs (Play, nuvia run) and debug exports the Konsole opens with the ` key (or F12). In a normal export it is OFF and cannot be turned on. Choose On only if you want your players to have a console that runs the commands your game registers (Konsole.register)."))
		kon := [?]string{"auto", "on", "off"}
		choice_row(ctx, T("Konsole in release"), kon[:], &s.kon)
		if s.kon == 1 {
			text_row(ctx, T("Open with (release)"), s.kkey[:], &s.kkey_len)
			text_row(ctx, T("New password"), s.kpass[:], &s.kpass_len)
			mu.layout_row(ctx, {-1}, 44)
			mu.text(ctx, s.kpass_hash != "" ? T("A password is set. Type a new one to change it. Only a hash is saved.") : T("No password: anyone who knows the key combination can open it. Default combination: ctrl+shift+f10."))
			if s.kpass_hash != "" {
				mu.layout_row(ctx, {200, -1}, 28)
				if .SUBMIT in mu.button(ctx, T("Remove password")) { s.kpass_hash = "" }
			}
		}
	case 7: // Export
		section_header(ctx, T("EXPORT"))
		picker_field(ctx, T("Icon (png)"), s.icon[:], &s.icon_len, .File, T("Choose the game icon"), []string{".png"}, label_w = 150)
		text_row(ctx, T("Android package"), s.pkg[:], &s.pkg_len)
		text_row(ctx, T("Version"), s.ver[:], &s.ver_len)
		mu.layout_row(ctx, {150, 120}, 26)
		mu.label(ctx, T("Version code"))
		num(ctx, &s.version_code, 0.2, "%.0f")
	}
}

settings_window :: proc(ctx: ^mu.Context, w, h: i32) {
	s := &ed.settings
	if !s.open { return }
	cnt := mu.get_container(ctx, T("Project settings"))
	if cnt.rect.w == 0 { cnt.rect = {(w - 760) / 2, 60, 760, min(h - 90, 660)}; cnt.open = true }
	if mu.begin_window(ctx, T("Project settings"), cnt.rect, {.NO_RESIZE}) {
		mu.layout_row(ctx, {190, -1}, -76)
		mu.begin_panel(ctx, "settings_sections")
		mu.layout_row(ctx, {-1}, 28)
		tbox(ctx, s.query[:], &s.query_len)
		names := SECTIONS
		if s.query_len > 0 { // search: the settings whose label matches, in the current language or in English
			q := strings.to_lower(string(s.query[:s.query_len]), context.temp_allocator)
			found := 0
			for e, k in SETTING_INDEX {
				shown := T(e.label)
				if !strings.contains(strings.to_lower(shown, context.temp_allocator), q) && !strings.contains(strings.to_lower(e.label, context.temp_allocator), q) { continue }
				found += 1
				mu.layout_row(ctx, {-1}, 40)
				id := mu.get_id(ctx, uintptr(k + 1000))
				rc := mu.layout_next(ctx)
				mu.update_control(ctx, id, rc, {})
				hov := ctx.hover_id == id
				mu_fill_round(ctx, rc, 4, mu_col(s.section == e.section ? C_ACCENT_BG : (hov ? [4]u8{44, 49, 62, 255} : [4]u8{0, 0, 0, 0})))
				mu.draw_control_text(ctx, shown, {rc.x, rc.y, rc.w, 22}, .TEXT, {})
				mu.draw_control_text(ctx, T(names[e.section]), {rc.x, rc.y + 18, rc.w, 20}, .TEXT, {})
				if ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == id { s.section = e.section }
			}
			if found == 0 { mu.layout_row(ctx, {-1}, 26); mu.label(ctx, T("No results.")) }
		}
		for n, i in names {
			if s.query_len > 0 { break }
			mu.layout_row(ctx, {-1}, 30)
			id := mu.get_id(ctx, n)
			rc := mu.layout_next(ctx)
			mu.update_control(ctx, id, rc, {})
			on := s.section == i
			hov := ctx.hover_id == id
			mu_fill_round(ctx, rc, 4, mu_col(on ? C_ACCENT_BG : (hov ? [4]u8{44, 49, 62, 255} : [4]u8{0, 0, 0, 0})))
			mu.draw_control_text(ctx, T(n), rc, .TEXT, {})
			if ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == id { s.section = i }
		}
		mu.end_panel(ctx)
		mu.begin_panel(ctx, "settings_body")
		settings_section(ctx, s)
		mu.end_panel(ctx)
		if s.problem != "" { mu.layout_row(ctx, {-1}, 26); mu.label(ctx, s.problem) } else { mu.layout_row(ctx, {-1}, 8); mu.layout_next(ctx) }
		mu.layout_row(ctx, {120, 140, 120, -1}, 30)
		if .SUBMIT in mu.button(ctx, T("Apply")) { settings_apply() }
		if .SUBMIT in mu.button(ctx, T("Apply & close")) { if settings_apply() { s.open = false } }
		if .SUBMIT in mu.button(ctx, T("Cancel")) { s.open = false }
		mu.end_window(ctx)
	}
	if !cnt.open { s.open = false } else if !s.open { cnt.open = false }
}
