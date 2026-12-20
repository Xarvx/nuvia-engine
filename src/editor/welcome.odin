package editor

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:time"
import mu "vendor:microui"
import SDL "vendor:sdl2"
import "../engine"

// Welcome screen (`nuvia edit` with no folder): the list of known projects with search, open, pin, remove from the
// list and delete from disk, plus "new project". The editor never opens a project on its own.

Recent :: struct {
	path:   string,
	name:   string,
	pinned: bool,
	last:   i64, // unix seconds of the last time it was opened in the editor
	exists: bool,
}

Welcome :: struct {
	recents:   [dynamic]Recent,
	search:    [128]u8,
	search_len: int,
	open_path: [512]u8,
	open_len:  int,
	new_name:  [64]u8,
	new_len:   int,
	new_parent: [512]u8,
	new_parent_len: int,
	confirm_delete: string, // path waiting for a second click
	message:   string,
	done:      bool,
	selected:  string, // path of the project picked in the list
	new_mode:  bool,
	new_example: bool, // include the example (a script and a square) in a new project; off = clean project   // the right column shows the new-project form
	click_ms:  u64,
}

wl: Welcome

home_dir :: proc() -> string {
	h := os.get_env("USERPROFILE", context.temp_allocator)
	if h == "" { h = os.get_env("HOME", context.temp_allocator) }
	return strings.clone(engine.normalize_path(h))
}

recents_file :: proc() -> string { return fmt.aprintf("%s/.nuvia/projects.txt", home_dir()) }

project_display_name :: proc(dir: string) -> string {
	text, ok := engine.read_file(fmt.tprintf("%s/project.nuvia", dir), context.temp_allocator)
	if ok {
		for line in strings.split_lines(string(text), context.temp_allocator) {
			l := strings.trim_space(line)
			if strings.has_prefix(l, "name") {
				if eq := strings.index_byte(l, '='); eq >= 0 {
					return strings.clone(strings.trim(strings.trim_space(l[eq + 1:]), "\""))
				}
			}
		}
	}
	return strings.clone(filepath.base(dir))
}

recents_load :: proc() {
	clear(&wl.recents)
	data, ok := engine.read_file(recents_file(), context.temp_allocator)
	if !ok { return }
	for line in strings.split_lines(string(data), context.temp_allocator) {
		parts := strings.split(line, "\t", context.temp_allocator)
		if len(parts) < 3 { continue }
		r := Recent{pinned = parts[0] == "1", last = i64(strconv.parse_i64(parts[1]) or_else 0), path = strings.clone(parts[2])}
		r.exists = os.exists(fmt.tprintf("%s/project.nuvia", r.path))
		r.name = r.exists ? project_display_name(r.path) : strings.clone(filepath.base(r.path))
		append(&wl.recents, r)
	}
}

recents_save :: proc() {
	sb := strings.builder_make(context.temp_allocator)
	for r in wl.recents { fmt.sbprintf(&sb, "%d\t%d\t%s\n", r.pinned ? 1 : 0, r.last, r.path) }
	f := recents_file()
	os.make_directory_all(filepath.dir(f))
	engine.write_file(f, transmute([]byte)strings.to_string(sb))
}

now_secs :: proc() -> i64 { return time.time_to_unix(time.now()) }

// Remember that `dir` was opened now (keeps its pin).
recent_touch :: proc(dir: string) {
	abs, aerr := filepath.abs(dir, context.temp_allocator)
	full := engine.normalize_path(aerr == nil ? abs : dir)
	recents_load()
	found := false
	for &r in wl.recents { if r.path == full { r.last = now_secs(); found = true } }
	if !found { append(&wl.recents, Recent{path = strings.clone(full), last = now_secs()}) }
	recents_save()
}

spawn_editor :: proc(exe, dir: string) -> bool {
	cmd := dir == "" ? []string{exe, "edit"} : []string{exe, "edit", dir}
	_, err := os.process_start(os.Process_Desc{command = cmd})
	return err == nil
}

ago :: proc(secs: i64) -> string {
	if secs <= 0 { return T("never opened") }
	d := now_secs() - secs
	switch {
	case d < 90:         return T("just now")
	case d < 3600:       return fmt.tprintf(T("%d min ago"), d / 60)
	case d < 86400:      return fmt.tprintf(T("%d h ago"), d / 3600)
	case d < 86400 * 60: return fmt.tprintf(T("%d days ago"), d / 86400)
	}
	return fmt.tprintf(T("%d months ago"), d / (86400 * 30))
}

recent_less :: proc(a, b: Recent) -> bool {
	if a.pinned != b.pinned { return a.pinned }
	return a.last > b.last
}

welcome_run :: proc(exe_path: string) {
	if !engine.init(editor = true, no_project = true) { return }
	defer engine.shutdown()
	ed = Editor{exe_path = exe_path, cam_zoom = 1, tool = .Move}
	load_prefs()
	ed.ui.want = max(ed.ui.want, 1.25) // the welcome screen is read from a distance: bigger text
	lang_init()
	ui_init(&ed.ui, engine.g.renderer)
	SDL.StartTextInput()
	SDL.SetWindowTitle(engine.g.window, "Nuvia Editor")
	recents_load()
	set_buf(wl.new_parent[:], &wl.new_parent_len, fmt.tprintf("%s/NuviaProjects", home_dir()))

	shot := os.get_env("NUVIA_EDITOR_SHOT", context.allocator)
	n_frames := 0
	for !wl.done {
		free_all(context.temp_allocator)
		welcome_frame()
		n_frames += 1
		if shot != "" && n_frames == 30 { save_shot(shot); wl.done = true }
	}
}

welcome_frame :: proc() {
	ctx := &ed.ui.ctx
	w, h: i32
	window_size(&w, &h)
	e: SDL.Event
	for SDL.PollEvent(&e) {
		if e.type == .QUIT { wl.done = true }
		ui_event(&ed.ui, &e, false)
	}
	ed.cursor = .Arrow
	ui_tip_begin(&ed.ui)
	mu.begin(ctx)
	// centred column
	cw := min(w - 60, 1100)
	x0 := (w - cw) / 2
	if panel_window(ctx, T("Welcome"), {x0, 0, cw, h}, {.NO_TITLE, .NO_SCROLL}) {
		welcome_ui(ctx, cw)
		mu.end_window(ctx)
	}
	picker_window(ctx, w, h)
	mu.end(ctx)
	SDL.SetRenderDrawColor(engine.g.renderer, 18, 20, 26, 255)
	SDL.RenderClear(engine.g.renderer)
	ui_render(&ed.ui)
	ui_tip_end(&ed.ui, w, h)
	apply_cursor()
	ed.lmb_latch = false
	SDL.RenderPresent(engine.g.renderer)
}

// Big action button (the four project actions): disabled ones are dimmed and ignore clicks.
wl_action :: proc(ctx: ^mu.Context, icon: mu.Icon, label, hint: string, enabled: bool, tint: [4]u8 = C_TEXT) -> bool {
	r := mu.layout_next(ctx)
	id := mu.get_id(ctx, label)
	mu.update_control(ctx, id, r, {})
	hov := enabled && ctx.hover_id == id
	mu_fill_round(ctx, r, 6, mu_col(hov ? [4]u8{50, 57, 74, 255} : [4]u8{32, 35, 44, 255}))
	if hov { ed.cursor = .Hand }
	col := enabled ? tint : [4]u8{90, 95, 108, 255}
	mu.draw_icon(ctx, icon, {r.x + 14, r.y + (r.h - 18) / 2, 18, 18}, mu_col(col))
	mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Bold]), label, {r.x + 44, r.y + 7}, mu_col(enabled ? C_TEXT : C_TEXT_DIM))
	mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Small]), hint, {r.x + 44, r.y + 27}, mu_col(C_TEXT_DIM))
	return enabled && ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == id
}

// Clickable card that is not a project (new project / open a folder).
wl_card :: proc(ctx: ^mu.Context, icon: mu.Icon, label, hint: string, selected: bool) -> bool {
	mu.layout_row(ctx, {-1}, 56)
	r := mu.layout_next(ctx)
	id := mu.get_id(ctx, label)
	mu.update_control(ctx, id, r, {})
	hov := ctx.hover_id == id
	mu_fill_round(ctx, r, 6, mu_col(selected ? C_ACCENT_BG : (hov ? [4]u8{36, 40, 51, 255} : [4]u8{24, 27, 35, 255})))
	if hov { ed.cursor = .Hand }
	mu.draw_icon(ctx, icon, {r.x + 14, r.y + 17, 22, 22}, mu_col(C_ACCENT))
	mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Bold]), label, {r.x + 52, r.y + 9}, mu_col(C_TEXT))
	mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Sans]), hint, {r.x + 52, r.y + 30}, mu_col(C_TEXT_DIM))
	return ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == id
}

wl_create :: proc() {
	name := strings.trim_space(string(wl.new_name[:wl.new_len]))
	parent := strings.trim_space(string(wl.new_parent[:wl.new_parent_len]))
	if name == "" { wl.message = T("Give the project a name"); return }
	dir := fmt.tprintf("%s/%s", parent, name)
	p, err := os.process_start(os.Process_Desc{command = wl.new_example ? []string{ed.exe_path, "new", dir, name} : []string{ed.exe_path, "new", dir, name, "--empty"}})
	if err != nil { wl.message = T("Could not run the project creator"); return }
	_, _ = os.process_wait(p)
	if os.exists(fmt.tprintf("%s/project.nuvia", dir)) { open_project(dir) } else { wl.message = T("Could not create the project (does the folder already exist?)") }
}

welcome_ui :: proc(ctx: ^mu.Context, cw: i32) {
	mu.layout_row(ctx, {-1}, 14)
	mu.layout_next(ctx)
	mu.layout_row(ctx, {-1}, 64)
	r := mu.layout_next(ctx)
	mu.draw_icon(ctx, IC_NODE, {r.x + 6, r.y + 12, 34, 34}, mu_col(C_ACCENT))
	mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Large]), "Nuvia Engine", {r.x + 54, r.y + 2}, mu_col(C_TEXT))
	mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Sans]), fmt.tprintf(T("version %s  -  pick a project or create one"), engine.ENGINE_VERSION), {r.x + 54, r.y + 36}, mu_col(C_TEXT_DIM))

	// folder picker answers
	if v, ok := pick_take("welcome_open"); ok {
		if os.exists(fmt.tprintf("%s/project.nuvia", v)) { open_project(v) } else { wl.message = T("That folder has no project.nuvia") }
	}
	if v, ok := pick_take("welcome_parent"); ok { set_buf(wl.new_parent[:], &wl.new_parent_len, v) }

	if wl.message != "" {
		mu.layout_row(ctx, {-1}, 26)
		mr := mu.layout_next(ctx)
		mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Sans]), wl.message, {mr.x + 4, mr.y + 4}, mu_col(C_WARN))
	}

	side: i32 = 330
	mu.layout_row(ctx, {-side - 12, side}, -1)
	mu.begin_panel(ctx, "wl_left")
	mu.layout_row(ctx, {-1}, 32)
	tbox(ctx, wl.search[:], &wl.search_len)
	if wl.search_len == 0 && ctx.focus_id == 0 {
		sr := ctx.last_rect
		mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Sans]), T("Search projects..."), {sr.x + 8, sr.y + 7}, mu_col(C_TEXT_DIM))
	}
	mu.layout_row(ctx, {-1}, 8)
	mu.layout_next(ctx)
	if wl_card(ctx, IC_PLUS, T("New project"), T("Start an empty project in a folder you choose"), wl.new_mode) { wl.new_mode, wl.selected = true, "" }
	mu.layout_row(ctx, {-1}, 4)
	mu.layout_next(ctx)
	if wl_card(ctx, IC_FOLDER_OPEN, T("Open a folder..."), T("Pick a folder that already has a project.nuvia"), false) { pick_folder("welcome_open", T("Choose a project folder"), "") }
	mu.layout_row(ctx, {-1}, 14)
	mu.layout_next(ctx)

	query := strings.to_lower(string(wl.search[:wl.search_len]), context.temp_allocator)
	list := make([dynamic]Recent, context.temp_allocator)
	for r in wl.recents {
		if query != "" && !strings.contains(strings.to_lower(r.name, context.temp_allocator), query) && !strings.contains(strings.to_lower(r.path, context.temp_allocator), query) { continue }
		append(&list, r)
	}
	slice.sort_by(list[:], recent_less)
	if len(list) == 0 {
		mu.layout_row(ctx, {-1}, 50)
		mu.label(ctx, len(wl.recents) == 0 ? T("No projects yet. Create one, or open a folder that has a project.nuvia.") : T("No project matches the search."))
	}
	for r in list {
		mu.push_id(ctx, r.path)
		mu.layout_row(ctx, {-1}, 62)
		cell := mu.layout_next(ctx)
		cid := mu.get_id(ctx, "card")
		mu.update_control(ctx, cid, cell, {})
		hov := ctx.hover_id == cid
		sel := wl.selected == r.path && !wl.new_mode
		mu_fill_round(ctx, cell, 6, mu_col(sel ? C_ACCENT_BG : (hov ? [4]u8{36, 40, 51, 255} : [4]u8{28, 31, 40, 255})))
		if hov { ed.cursor = .Hand }
		mu.draw_icon(ctx, r.pinned ? IC_STAR_FILLED : IC_NODE, {cell.x + 14, cell.y + 20, 22, 22}, mu_col(r.pinned ? C_WARN : (r.exists ? C_ACCENT : C_TEXT_DIM)))
		mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Bold]), r.name, {cell.x + 52, cell.y + 9}, mu_col(r.exists ? C_TEXT : C_TEXT_DIM))
		sub := fmt.tprintf("%s   -   %s", r.exists ? ago(r.last) : T("folder missing"), r.path)
		mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Sans]), sub, {cell.x + 52, cell.y + 34}, mu_col(C_TEXT_DIM))
		if ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == cid {
			now := sdl_ticks()
			if wl.selected == r.path && now - wl.click_ms < 450 && r.exists { open_project(r.path) }
			wl.selected, wl.new_mode, wl.click_ms = strings.clone(r.path), false, now
			wl.confirm_delete = ""
		}
		mu.pop_id(ctx)
		mu.layout_row(ctx, {-1}, 6)
		mu.layout_next(ctx)
	}
	mu.end_panel(ctx)

	// right column: the four actions for the selected project, or the new-project form
	mu.begin_panel(ctx, "wl_right")
	changed := false
	if wl.new_mode {
		mu.layout_row(ctx, {-1}, 34)
		hr := mu.layout_next(ctx)
		mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Large]), T("New project"), {hr.x + 4, hr.y + 2}, mu_col(C_TEXT))
		mu.layout_row(ctx, {-1}, 24)
		mu.label(ctx, T("Name"))
		mu.layout_row(ctx, {-1}, 32)
		tbox(ctx, wl.new_name[:], &wl.new_len)
		mu.layout_row(ctx, {-1}, 24)
		mu.label(ctx, T("Where to create it"))
		mu.layout_row(ctx, {-40, 34}, 32)
		tbox(ctx, wl.new_parent[:], &wl.new_parent_len)
		if icon_button(ctx, IC_FOLDER_OPEN, T("Choose from a list..."), false, C_TEXT) { pick_folder("welcome_parent", T("Where should the project folder go?"), string(wl.new_parent[:wl.new_parent_len])) }
		mu.layout_row(ctx, {-1}, 30)
		mu.checkbox(ctx, T("Include a small example (script and player)"), &wl.new_example)
		mu.layout_row(ctx, {-1}, 8)
		mu.layout_next(ctx)
		mu.layout_row(ctx, {-1}, 54)
		name := strings.trim_space(string(wl.new_name[:wl.new_len]))
		if wl_action(ctx, IC_PLUS, T("Create project"), name == "" ? T("Give it a name first") : fmt.tprintf("%s/%s", string(wl.new_parent[:wl.new_parent_len]), name), name != "", C_OK) { wl_create() }
	} else {
		sel: ^Recent
		for &x in wl.recents { if x.path == wl.selected { sel = &x } }
		mu.layout_row(ctx, {-1}, 34)
		hr := mu.layout_next(ctx)
		mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Large]), sel != nil ? sel.name : T("No project selected"), {hr.x + 4, hr.y + 2}, mu_col(C_TEXT))
		mu.layout_row(ctx, {-1}, 40)
		dr := mu.layout_next(ctx)
		mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Sans]), sel != nil ? (sel.exists ? ago(sel.last) : T("folder missing")) : T("Click a project in the list."), {dr.x + 4, dr.y + 2}, mu_col(C_TEXT_DIM))
		has := sel != nil
		mu.layout_row(ctx, {-1}, 54)
		if wl_action(ctx, IC_PLAY, T("Open"), T("Open it in the editor (or double-click it)"), has && sel.exists, C_OK) { open_project(sel.path) }
		mu.layout_row(ctx, {-1}, 6)
		mu.layout_next(ctx)
		mu.layout_row(ctx, {-1}, 54)
		pinned := has && sel.pinned
		if wl_action(ctx, pinned ? IC_STAR : IC_STAR_FILLED, pinned ? T("Unpin") : T("Pin"), pinned ? T("Stop keeping it at the top") : T("Keep it at the top of the list"), has, C_WARN) {
			for &x in wl.recents { if x.path == wl.selected { x.pinned = !x.pinned } }
			changed = true
		}
		mu.layout_row(ctx, {-1}, 6)
		mu.layout_next(ctx)
		mu.layout_row(ctx, {-1}, 54)
		if wl_action(ctx, IC_CLOSE, T("Remove from the list"), T("Its files are not touched"), has) {
			for x, i in wl.recents { if x.path == wl.selected { wl.message = fmt.aprintf(T("Removed '%s' from the list (its files were not touched)"), x.name); ordered_remove(&wl.recents, i); break } }
			wl.selected = ""
			changed = true
		}
		mu.layout_row(ctx, {-1}, 6)
		mu.layout_next(ctx)
		mu.layout_row(ctx, {-1}, 54)
		armed := has && wl.confirm_delete == wl.selected
		if wl_action(ctx, IC_TRASH, armed ? T("Sure? Click again") : T("Delete from disk"), armed ? T("This erases the whole folder. It cannot be undone.") : T("Erases the project folder"), has && sel.exists, C_ERR) {
			if armed {
				os.remove_all(wl.selected)
				for x, i in wl.recents { if x.path == wl.selected { wl.message = fmt.aprintf(T("Deleted '%s' from disk"), x.name); ordered_remove(&wl.recents, i); break } }
				wl.confirm_delete, wl.selected = "", ""
				changed = true
			} else { wl.confirm_delete = strings.clone(wl.selected) }
		}
	}
	mu.end_panel(ctx)
	if changed { recents_save() }
}

open_project :: proc(dir: string) {
	abs, aerr := filepath.abs(dir, context.temp_allocator)
	full := engine.normalize_path(aerr == nil ? abs : dir)
	if spawn_editor(ed.exe_path, full) { wl.done = true } else { wl.message = T("Could not start the editor") }
}
