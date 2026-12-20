package editor

import "core:fmt"
import "core:strings"
import mu "vendor:microui"
import "../engine"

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
}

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
	s.open = true
}

settings_apply :: proc() {
	s := &ed.settings
	g := engine.g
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

settings_window :: proc(ctx: ^mu.Context, w, h: i32) {
	s := &ed.settings
	if !s.open { return }
	cnt := mu.get_container(ctx, T("Project settings"))
	if cnt.rect.w == 0 { cnt.rect = {(w - 560) / 2, 70, 560, min(h - 110, 640)}; cnt.open = true }
	if mu.begin_window(ctx, T("Project settings"), cnt.rect, {.NO_RESIZE}) {
		mu.layout_row(ctx, {-1}, 24)
		mu.label(ctx, T("Saved in project.nuvia. Drag the number fields, or double-click to type."))
		o := ORIENTATIONS
		r := RENDERERS
		text_row(ctx, T("Name"), s.name[:], &s.name_len)
		picker_field(ctx, T("Main scene"), s.main[:], &s.main_len, .File, T("Choose the first scene of the game"), []string{".nscn"}, label_w = 150)
		mu.layout_row(ctx, {-1}, 26)
		mu.label(ctx, T("WINDOW / GAME SIZE"))
		mu.layout_row(ctx, {150, 120, 120}, 26)
		mu.label(ctx, T("Width x Height"))
		num(ctx, &s.width, 1, "%.0f")
		num(ctx, &s.height, 1, "%.0f")
		choice_row(ctx, T("Orientation"), o[:], &s.orient)
		mu.layout_row(ctx, {-1}, 26)
		mu.label(ctx, T("PERFORMANCE / RENDER"))
		mu.layout_row(ctx, {150, 120}, 26)
		mu.label(ctx, T("Max FPS (0=off)"))
		num(ctx, &s.max_fps, 1, "%.0f")
		choice_row(ctx, T("3D renderer"), r[:], &s.renderer)
		mu.layout_row(ctx, {150, 120}, 26)
		mu.label(ctx, T("3D resolution"))
		num(ctx, &s.render_scale, 0.005, "%.2f")
		mu.layout_row(ctx, {150, 120}, 26)
		mu.label(ctx, T("2D gravity (px/s²)"))
		num(ctx, &s.gravity, 5, "%.0f")
		mu.layout_row(ctx, {150, -1}, 26)
		mu.label(ctx, T("3D smooth edges"))
		mu.checkbox(ctx, "", &s.aa)
		mu.layout_row(ctx, {-1}, 26)
		mu.label(ctx, T("LANGUAGES"))
		text_row(ctx, T("Translation files"), s.trans[:], &s.trans_len)
		text_row(ctx, T("Default language"), s.loc[:], &s.loc_len)
		text_row(ctx, T("Fallback language"), s.fbk[:], &s.fbk_len)
		text_row(ctx, T("Fallback fonts (.ttf, comma separated)"), s.ffb[:], &s.ffb_len)
		mu.layout_row(ctx, {-1}, 26)
		mu.label(ctx, T("EXPORT"))
		picker_field(ctx, T("Icon (png)"), s.icon[:], &s.icon_len, .File, T("Choose the game icon"), []string{".png"}, label_w = 150)
		text_row(ctx, T("Android package"), s.pkg[:], &s.pkg_len)
		text_row(ctx, T("Version"), s.ver[:], &s.ver_len)
		mu.layout_row(ctx, {150, 120}, 26)
		mu.label(ctx, T("Version code"))
		num(ctx, &s.version_code, 0.2, "%.0f")
		mu.layout_row(ctx, {-1}, 12)
		mu.layout_next(ctx)
		mu.layout_row(ctx, {120, 120, -1}, 30)
		if .SUBMIT in mu.button(ctx, T("Apply")) { settings_apply() }
		if .SUBMIT in mu.button(ctx, T("Apply & close")) { settings_apply(); s.open = false }
		if .SUBMIT in mu.button(ctx, T("Cancel")) { s.open = false }
		mu.end_window(ctx)
	}
	if !cnt.open { s.open = false } else if !s.open { cnt.open = false }
	_ = fmt.tprint
}
