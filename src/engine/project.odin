package engine

import "core:fmt"
import "core:slice"
import "core:strconv"
import "core:strings"

// project.nuvia: the settings of a game, one `key = value` per line. Lines that start with # or ; are comments.

Project :: struct {
	name:       string,
	main_scene: string,
	width:      int,
	height:     int,
	fullscreen: bool,   // project.nuvia: fullscreen = on. Scripts can change it with Game.fullscreen
	// export metadata (all optional)
	icon:         string, // launcher icon (png) relative to the project
	package_name: string, // Android application id, default dev.nuvia.<name>
	orientation:  string, // landscape | portrait | auto (default: from width/height)
	version:      string, // user-visible version, default "1.0"
	version_code: int,    // Android versionCode, default 1
	gravity:      f32,    // 2D gravity (px/s^2, down); project.nuvia: gravity = 980. Scripts can change it with Physics2D.gravity
	render_scale: f32,    // 3D internal resolution (0.25..1, default 0.5: soft and cheap)
	translations:    string, // project.nuvia: translations = a.nlf, b.nlf (docs/I18N.md)
	locale:          string, // project.nuvia: locale = auto | es | ...  (default auto: the device language if the game has it)
	font_fallback:   []string, // project.nuvia: font_fallback = a.ttf, b.ttf (fonts tried for characters the Label's font lacks: CJK, Cyrillic...)
	font_lang:       map[string]string,   // project.nuvia: font.<lang> = x.ttf (font_i18n.odin)
	fallback_lang:   map[string][]string, // project.nuvia: font_fallback.<lang> = a.ttf, b.ttf
	fallback_locale: string, // project.nuvia: fallback_locale = en (default: first language of the tables)
	renderer:     string, // 3D backend: auto | software | gl (project.nuvia: renderer)
	no_antialias: bool,   // project.nuvia: antialias = false turns the 3D edge smoothing off
	inputs:       []Input_Def, // project.nuvia: input.<action> = Key, Key (replaces/extends the built-in ui_* actions)
	autoloads:    []Autoload,  // project.nuvia: autoload.<Name> = path.ks|path.nscn (created at start, live across scenes, global by <Name>)
	layer_names:  [32]string,  // project.nuvia: layer.<1..32> = name (2D collision layers; scripts can use the name)
	y_up:         bool,   // project.nuvia: y_axis = up (default down). See node.odin y_up()
	konsole:      string, // project.nuvia: konsole = on | off (docs/KONSOLE.md). The exporter writes off | on | debug into the pack
	konsole_key:  string, // combo that opens the console of a release build with konsole = on (default ctrl+shift+f10)
	konsole_pass: string, // sha256 (konsole_hash) of its optional password
	format:       int,    // project.nuvia: format = N (files written by older/newer editors; 0 = none)
	max_fps:      int,    // frame cap (0 = unlimited, i.e. vsync only). Default: 60 on Android, 0 elsewhere
	no_smooth_motion: bool, // project.nuvia: smooth_motion = false shows what the physics moves only where each step leaves it (between.odin)
	background:   string, // project.nuvia: background = #181a21 (what is seen where nothing is drawn). Scripts can change it with Game.background
	icon_background: string, // project.nuvia: icon_background = #2a3050 (what is behind an icon that has holes, where the system paints it whole: Android)
	export_skip:  []string, // project.nuvia: export_skip = *.psd, drafts (files that are not in the exported game: left_out)
}

PROJECT_FORMAT :: 1 // bump when project.nuvia changes in a way older editors would misread
MAX_VIEW       :: 8192 // pixels per side: more than any screen, and what every graphics card can still draw

Input_Def :: struct { name: string, keys: []string } // keys: SDL scancode names ("Space", "Left", "A", "Left Shift"...)
Autoload  :: struct { name, path: string }

// Phones refresh at 90/120/144 Hz: rendering that fast burns battery and heats mid-range devices for no gain in a
// 60 Hz-designed game, so Android defaults to 60. Set `max_fps = 0` (or 120) in project.nuvia to opt out.
when ODIN_PLATFORM_SUBTARGET == .Android { DEFAULT_MAX_FPS :: 60 } else { DEFAULT_MAX_FPS :: 0 }

// `warnings`: what it could not understand ("line 3: ..."); each keeps its default. The strings of the result are its own.
parse_project :: proc(source: string, warnings: ^[dynamic]string = nil) -> Project {
	inputs := make([dynamic]Input_Def)
	autoloads := make([dynamic]Autoload)
	p := Project{name = strings.clone("Nuvia Game"), main_scene = strings.clone("main.nscn"), width = 1280, height = 720, version = strings.clone("1.0"), version_code = 1, max_fps = DEFAULT_MAX_FPS, render_scale = 0.5, gravity = GRAVITY_2D}
	text := skip_bom(source)
	line := 0
	for raw in strings.split_lines_iterator(&text) {
		line += 1
		key, val, ok := setting_of(raw)
		if !ok {
			if l := strings.trim_space(raw); l != "" && l[0] != '#' && l[0] != ';' { warn_setting(warnings, line, "expected 'name = value'") }
			continue
		}
		name := key
		if i := strings.index_byte(key, '.'); i > 0 { name = key[:i + 1] }
		switch name {
		case "name":            set_text(&p.name, val)
		case "main_scene":      set_text(&p.main_scene, val)
		case "width":           p.width = setting_int(warnings, line, key, val, p.width, 1, MAX_VIEW)
		case "height":          p.height = setting_int(warnings, line, key, val, p.height, 1, MAX_VIEW)
		case "fullscreen":      p.fullscreen = setting_yes(warnings, line, key, val, false)
		case "icon":            set_text(&p.icon, val)
		case "background", "icon_background":
			if _, is_color := color_from_hex(val); is_color || val == "" { set_text(key == "background" ? &p.background : &p.icon_background, val) } else { warn_setting(warnings, line, "%s must be a colour like #2a3050, not '%s'", key, val) }
		case "package":         set_text(&p.package_name, val)
		case "orientation":     set_text(&p.orientation, setting_choice(warnings, line, key, val, {"landscape", "portrait", "auto"}))
		case "version":         set_text(&p.version, val)
		case "version_code":    p.version_code = setting_int(warnings, line, key, val, p.version_code, 1, 2_100_000_000)
		case "gravity":         p.gravity = setting_float(warnings, line, key, val, p.gravity, -1e6, 1e6)
		case "render_scale":    p.render_scale = setting_float(warnings, line, key, val, p.render_scale, 0.25, 1)
		case "renderer":        set_text(&p.renderer, val)
		case "translations":    set_text(&p.translations, val)
		case "locale":          set_text(&p.locale, val)
		case "fallback_locale": set_text(&p.fallback_locale, val)
		case "font_fallback":   p.font_fallback = clone_list(val)
		case "y_axis":          p.y_up = setting_choice(warnings, line, key, val, {"down", "up"}) == "up"
		case "konsole":         set_text(&p.konsole, setting_choice(warnings, line, key, val, {"off", "on", "debug"}))
		case "konsole_key":     set_text(&p.konsole_key, val)
		case "konsole_pass":    set_text(&p.konsole_pass, val)
		case "format":          p.format = setting_int(warnings, line, key, val, 0, 0, 1 << 20)
		case "antialias":       p.no_antialias = !setting_yes(warnings, line, key, val, true)
		case "smooth_motion":   p.no_smooth_motion = !setting_yes(warnings, line, key, val, true)
		case "max_fps":         p.max_fps = setting_int(warnings, line, key, val, p.max_fps, 0, 1000)
		case "export_skip":     p.export_skip = clone_list(val)
		case "input.":          append(&inputs, Input_Def{strings.clone(key[len(name):]), clone_list(val)})
		case "autoload.":       append(&autoloads, Autoload{strings.clone(key[len(name):]), strings.clone(val)})
		case "font.":
			if p.font_lang == nil { p.font_lang = make(map[string]string) }
			p.font_lang[strings.clone(key[len(name):])] = strings.clone(val)
		case "font_fallback.":
			if p.fallback_lang == nil { p.fallback_lang = make(map[string][]string) }
			p.fallback_lang[strings.clone(key[len(name):])] = clone_list(val)
		case "layer.":
			i, is_int := strconv.parse_int(key[len(name):])
			if is_int && i >= 1 && i <= 32 { p.layer_names[i - 1] = strings.clone(val) } else { warn_setting(warnings, line, "'%s': the layers go from 1 to 32", key) }
		case: warn_setting(warnings, line, "there is no setting called '%s'", key)
		}
	}
	p.inputs, p.autoloads = inputs[:], autoloads[:]
	return p
}

// Of a project that nobody else has.
project_destroy :: proc(p: ^Project) {
	drop :: proc(list: []string) { for s in list { delete(s) }; delete(list) }
	for s in ([]string{p.name, p.main_scene, p.background, p.icon, p.icon_background, p.package_name, p.orientation, p.version, p.translations, p.locale, p.fallback_locale, p.renderer, p.konsole, p.konsole_key, p.konsole_pass}) { delete(s) }
	drop(p.font_fallback)
	drop(p.export_skip)
	for code, font in p.font_lang { delete(code); delete(font) }
	delete(p.font_lang)
	for code, fonts in p.fallback_lang { delete(code); drop(fonts) }
	delete(p.fallback_lang)
	for def in p.inputs { delete(def.name); drop(def.keys) }
	delete(p.inputs)
	for a in p.autoloads { delete(a.name); delete(a.path) }
	delete(p.autoloads)
	for s in p.layer_names { delete(s) }
	p^ = {}
}

// `key = value` or `key = "value"`. The value is a piece of the line, or lives in the temp allocator.
@(private = "file")
setting_of :: proc(line: string) -> (key, val: string, ok: bool) {
	l := strings.trim_space(line)
	if l == "" || l[0] == '#' || l[0] == ';' { return }
	eq := strings.index_byte(l, '=')
	if eq < 1 { return }
	key = strings.trim_space(l[:eq])
	val = strings.trim_space(l[eq + 1:])
	if len(val) >= 2 && val[0] == '"' && val[len(val) - 1] == '"' {
		val = val[1:len(val) - 1]
		if strings.contains(val, "\\\"") { val, _ = strings.replace_all(val, "\\\"", "\"", context.temp_allocator) }
	} else { val = strings.trim(val, "\"") }
	return key, val, true
}

@(private = "file")
warn_setting :: proc(warnings: ^[dynamic]string, line: int, format: string, args: ..any) {
	if warnings != nil { append(warnings, fmt.aprintf("project.nuvia:%d: %s", line, fmt.tprintf(format, ..args))) }
}

@(private = "file")
setting_int :: proc(warnings: ^[dynamic]string, line: int, key, val: string, now, least, most: int) -> int {
	n, ok := strconv.parse_int(val)
	if !ok { warn_setting(warnings, line, "%s must be a whole number, not '%s'", key, val); return now }
	if n < least || n > most { warn_setting(warnings, line, "%s must be from %d to %d", key, least, most) }
	return clamp(n, least, most)
}

@(private = "file")
setting_float :: proc(warnings: ^[dynamic]string, line: int, key, val: string, now, least, most: f32) -> f32 {
	n, ok := strconv.parse_f32(val)
	if !ok { warn_setting(warnings, line, "%s must be a number, not '%s'", key, val); return now }
	if n < least || n > most { warn_setting(warnings, line, "%s must be from %v to %v", key, least, most) }
	return clamp(n, least, most)
}

// One of those words, with any capitals. "" when it is none of them, which is like not saying it.
@(private = "file")
setting_choice :: proc(warnings: ^[dynamic]string, line: int, key, val: string, words: []string) -> string {
	for w in words { if strings.equal_fold(val, w) { return w } }
	if val != "" { warn_setting(warnings, line, "%s can be %s, not '%s'", key, strings.join(words, ", ", context.temp_allocator), val) }
	return ""
}

// on or off, or as somebody else would write it. `now` when it is something else.
@(private = "file")
setting_yes :: proc(warnings: ^[dynamic]string, line: int, key, val: string, now: bool) -> bool {
	switch strings.to_lower(val, context.temp_allocator) {
	case "on", "true", "yes", "1":  return true
	case "off", "false", "no", "0": return false
	case "": return now
	}
	warn_setting(warnings, line, "%s can be on or off, not '%s'", key, val)
	return now
}

// What is wrong with an identifier for Android and macOS. "" = nothing.
package_problem :: proc(id: string) -> string {
	parts, letters := 1, 0 // letters: of this part
	for c in transmute([]byte)id {
		letter := (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
		switch {
		case c == '.' && letters > 0:  parts += 1; letters = 0
		case letter || (letters > 0 && (c == '_' || (c >= '0' && c <= '9'))): letters += 1
		case: letters = -1 << 30
		}
	}
	if letters > 0 && parts > 1 { return "" }
	return fmt.tprintf("'%s' cannot be the identifier of a game: it has to be like com.studio.game, with letters, digits and _", id)
}

// "a, b , c" -> its parts.
@(private = "file")
clone_list :: proc(val: string) -> []string {
	list := make([dynamic]string)
	rest := val
	for part in strings.split_iterator(&rest, ",") { if t := strings.trim_space(part); t != "" { append(&list, strings.clone(t)) } }
	return list[:]
}

// Some editors begin their files with an invisible mark (BOM).
skip_bom :: proc(text: string) -> string { return strings.trim_prefix(text, "\xEF\xBB\xBF") }

// Writes the settings in project.nuvia. What was there keeps its order, its comments and the settings of other versions
// of Nuvia: only the values that changed are different.
save_project :: proc(p: Project) -> bool {
	path := fmt.tprintf("%s/project.nuvia", vfs.root)
	old, _ := read_file(path, context.temp_allocator)
	return write_file_whole(path, transmute([]byte)project_text(p, string(old)))
}

// The text of project.nuvia for these settings, on top of the text it had (in the temp allocator).
project_text :: proc(p: Project, before := "") -> string {
	Line :: struct { key, val: string, done: bool }
	lines := make([dynamic]Line, context.temp_allocator)
	put :: proc(lines: ^[dynamic]Line, key, val: string) { append(lines, Line{key, val, false}) }
	text :: proc(lines: ^[dynamic]Line, key, val: string) {
		if val == "" { return }
		s, _ := strings.replace_all(val, "\"", "\\\"", context.temp_allocator)
		put(lines, key, fmt.tprintf("\"%s\"", s))
	}
	list :: proc(l: []string) -> string { return strings.join(l, ", ", context.temp_allocator) }

	text(&lines, "name", p.name == "" ? "Nuvia Game" : p.name)
	text(&lines, "main_scene", p.main_scene)
	put(&lines, "width", fmt.tprint(p.width))
	put(&lines, "height", fmt.tprint(p.height))
	if p.fullscreen { put(&lines, "fullscreen", "on") }
	text(&lines, "background", p.background)
	text(&lines, "icon", p.icon)
	text(&lines, "icon_background", p.icon_background)
	text(&lines, "package", p.package_name)
	text(&lines, "orientation", p.orientation)
	text(&lines, "version", p.version == "" ? "1.0" : p.version)
	put(&lines, "version_code", fmt.tprint(max(p.version_code, 1)))
	if p.gravity != GRAVITY_2D { put(&lines, "gravity", fmt.tprintf("%v", p.gravity)) }
	put(&lines, "render_scale", fmt.tprintf("%v", p.render_scale))
	text(&lines, "renderer", p.renderer)
	text(&lines, "translations", p.translations)
	text(&lines, "locale", p.locale)
	text(&lines, "font_fallback", list(p.font_fallback))
	for code in sorted_keys(p.font_lang) { text(&lines, fmt.tprintf("font.%s", code), p.font_lang[code]) }
	for code in sorted_keys(p.fallback_lang) { text(&lines, fmt.tprintf("font_fallback.%s", code), list(p.fallback_lang[code])) }
	text(&lines, "fallback_locale", p.fallback_locale)
	if p.no_antialias { put(&lines, "antialias", "false") }
	put(&lines, "max_fps", fmt.tprint(p.max_fps))
	if p.no_smooth_motion { put(&lines, "smooth_motion", "false") }
	text(&lines, "export_skip", list(p.export_skip))
	for def in p.inputs { put(&lines, fmt.tprintf("input.%s", def.name), list(def.keys)) }
	for nm, i in p.layer_names { text(&lines, fmt.tprintf("layer.%d", i + 1), nm) }
	for a in p.autoloads { put(&lines, fmt.tprintf("autoload.%s", a.name), a.path) }
	if p.y_up { put(&lines, "y_axis", "up") }
	if p.konsole != "" { put(&lines, "konsole", p.konsole) }
	text(&lines, "konsole_key", p.konsole_key)
	text(&lines, "konsole_pass", p.konsole_pass)
	put(&lines, "format", fmt.tprint(max(p.format, PROJECT_FORMAT)))

	sb := strings.builder_make(context.temp_allocator)
	rest := skip_bom(before)
	next: for raw in strings.split_lines_iterator(&rest) {
		key, val, ok := setting_of(raw)
		if !ok || !setting_known(key) { fmt.sbprintln(&sb, strings.trim_right_space(raw)); continue }
		for &l in lines {
			if l.key != key { continue }
			if !l.done {
				_, now, _ := setting_of(fmt.tprintf("x = %s", l.val))
				if now == val { fmt.sbprintln(&sb, strings.trim_right_space(raw)) } else { fmt.sbprintfln(&sb, "%s = %s", key, l.val) }
			}
			l.done = true
			continue next
		}
	}
	for l in lines { if !l.done { fmt.sbprintfln(&sb, "%s = %s", l.key, l.val) } }
	return strings.to_string(sb)
}

@(private = "file")
sorted_keys :: proc(m: map[string]$V) -> []string {
	keys := make([dynamic]string, context.temp_allocator)
	for k in m { append(&keys, k) }
	slice.sort(keys[:])
	return keys[:]
}

@(private = "file")
setting_known :: proc(key: string) -> bool {
	switch key {
	case "name", "main_scene", "width", "height", "fullscreen", "background", "icon", "icon_background", "package", "orientation", "version", "version_code", "gravity", "render_scale",
	     "renderer", "translations", "locale", "fallback_locale", "font_fallback", "y_axis", "konsole", "konsole_key", "konsole_pass",
	     "format", "antialias", "max_fps", "smooth_motion", "export_skip":
		return true
	}
	for prefix in ([]string{"input.", "font.", "font_fallback.", "layer.", "autoload."}) { if strings.has_prefix(key, prefix) { return true } }
	return false
}
