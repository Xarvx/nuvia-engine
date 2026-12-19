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
	cw := min(w - 40, 820)
	x0 := (w - cw) / 2
	if panel_window(ctx, T("Welcome"), {x0, 0, cw, h}, {.NO_TITLE, .NO_SCROLL}) {
		welcome_ui(ctx, cw)
		mu.end_window(ctx)
	}
	mu.end(ctx)
	SDL.SetRenderDrawColor(engine.g.renderer, 18, 20, 26, 255)
	SDL.RenderClear(engine.g.renderer)
	ui_render(&ed.ui)
	ui_tip_end(&ed.ui, w, h)
	apply_cursor()
	ed.lmb_latch = false
	SDL.RenderPresent(engine.g.renderer)
}

welcome_ui :: proc(ctx: ^mu.Context, cw: i32) {
	mu.layout_row(ctx, {-1}, 16)
	mu.layout_next(ctx)
	mu.layout_row(ctx, {-1}, 44)
	r := mu.layout_next(ctx)
	mu.draw_icon(ctx, IC_NODE, {r.x + 4, r.y + 10, 24, 24}, mu_col(C_ACCENT))
	mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Bold]), "Nuvia Engine", {r.x + 38, r.y + 8}, mu_col(C_TEXT))
	mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Small]), fmt.tprintf(T("version %s  -  pick a project or create one"), engine.ENGINE_VERSION), {r.x + 38, r.y + 28}, mu_col(C_TEXT_DIM))

	// open by path / create
	mu.layout_row(ctx, {70, -90, 80}, 28)
	mu.label(ctx, T("Open path"))
	mu.textbox(ctx, wl.open_path[:], &wl.open_len)
	if .SUBMIT in mu.button(ctx, T("Open")) {
		dir := strings.trim_space(string(wl.open_path[:wl.open_len]))
		if os.exists(fmt.tprintf("%s/project.nuvia", dir)) { open_project(dir) } else { wl.message = T("That folder has no project.nuvia") }
	}
	mu.layout_row(ctx, {70, 160, 60, -90, 80}, 28)
	mu.label(ctx, T("New"))
	mu.textbox(ctx, wl.new_name[:], &wl.new_len)
	mu.label(ctx, T("in"))
	mu.textbox(ctx, wl.new_parent[:], &wl.new_parent_len)
	if .SUBMIT in mu.button(ctx, T("Create")) {
		name := strings.trim_space(string(wl.new_name[:wl.new_len]))
		parent := strings.trim_space(string(wl.new_parent[:wl.new_parent_len]))
		if name == "" { wl.message = T("Give the project a name") } else {
			dir := fmt.tprintf("%s/%s", parent, name)
			p, err := os.process_start(os.Process_Desc{command = []string{ed.exe_path, "new", dir, name}})
			if err != nil { wl.message = T("Could not run the project creator") } else {
				_, _ = os.process_wait(p)
				if os.exists(fmt.tprintf("%s/project.nuvia", dir)) { open_project(dir) } else { wl.message = T("Could not create the project (does the folder already exist?)") }
			}
		}
	}
	if wl.message != "" {
		mu.layout_row(ctx, {-1}, 22)
		mr := mu.layout_next(ctx)
		mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Small]), wl.message, {mr.x + 4, mr.y + 3}, mu_col(C_WARN))
	}

	mu.layout_row(ctx, {-1}, 10)
	mu.layout_next(ctx)
	mu.layout_row(ctx, {70, -1}, 28)
	mu.label(ctx, T("Search"))
	mu.textbox(ctx, wl.search[:], &wl.search_len)
	mu.layout_row(ctx, {-1}, 8)
	mu.layout_next(ctx)

	query := strings.to_lower(string(wl.search[:wl.search_len]), context.temp_allocator)
	list := make([dynamic]Recent, context.temp_allocator)
	for r in wl.recents {
		if query != "" && !strings.contains(strings.to_lower(r.name, context.temp_allocator), query) && !strings.contains(strings.to_lower(r.path, context.temp_allocator), query) { continue }
		append(&list, r)
	}
	slice.sort_by(list[:], recent_less)

	mu.layout_row(ctx, {-1}, -1)
	mu.begin_panel(ctx, "recents")
	if len(list) == 0 {
		mu.layout_row(ctx, {-1}, 40)
		mu.label(ctx, len(wl.recents) == 0 ? T("No projects yet. Create one above, or open a folder that has a project.nuvia.") : T("No project matches the search."))
	}
	changed := false
	for r in list {
		mu.push_id(ctx, r.path)
		mu.layout_row(ctx, {-270, 56, 56, 64, 64}, 52)
		cell := mu.layout_next(ctx)
		cid := mu.get_id(ctx, "card")
		mu.update_control(ctx, cid, cell, {})
		hov := ctx.hover_id == cid
		mu_fill_round(ctx, cell, 6, mu_col(hov ? [4]u8{36, 40, 51, 255} : [4]u8{28, 31, 40, 255}))
		if hov { ed.cursor = .Hand }
		if r.pinned { mu.draw_icon(ctx, IC_STAR, {cell.x + 8, cell.y + 8, 16, 16}, mu_col(C_WARN)) }
		mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Bold]), r.name, {cell.x + 30, cell.y + 5}, mu_col(r.exists ? C_TEXT : C_TEXT_DIM))
		sub := fmt.tprintf("%s   -   %s", r.exists ? ago(r.last) : T("folder missing"), r.path)
		mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Small]), sub, {cell.x + 30, cell.y + 29}, mu_col(C_TEXT_DIM))
		if r.exists && ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == cid { open_project(r.path) }
		if .SUBMIT in mu.button(ctx, T("Open")) && r.exists { open_project(r.path) }
		if .SUBMIT in mu.button(ctx, r.pinned ? T("Unpin") : T("Pin")) {
			for &x in wl.recents { if x.path == r.path { x.pinned = !x.pinned } }
			changed = true
		}
		if .SUBMIT in mu.button(ctx, T("Remove")) {
			for x, i in wl.recents { if x.path == r.path { ordered_remove(&wl.recents, i); break } }
			changed = true
			wl.message = fmt.aprintf(T("Removed '%s' from the list (its files were not touched)"), r.name)
		}
		armed := wl.confirm_delete == r.path
		if .SUBMIT in mu.button(ctx, armed ? T("Sure?") : T("Delete")) && r.exists {
			if armed {
				os.remove_all(r.path)
				for x, i in wl.recents { if x.path == r.path { ordered_remove(&wl.recents, i); break } }
				wl.confirm_delete = ""
				changed = true
				wl.message = fmt.aprintf(T("Deleted '%s' from disk"), r.name)
			} else {
				wl.confirm_delete = r.path
				wl.message = T("Click Delete again to erase the whole project folder from disk. This cannot be undone.")
			}
		}
		mu.pop_id(ctx)
		mu.layout_row(ctx, {-1}, 6)
		mu.layout_next(ctx)
		if changed { break }
	}
	mu.end_panel(ctx)
	if changed { recents_save() }
}

open_project :: proc(dir: string) {
	abs, aerr := filepath.abs(dir, context.temp_allocator)
	full := engine.normalize_path(aerr == nil ? abs : dir)
	if spawn_editor(ed.exe_path, full) { wl.done = true } else { wl.message = T("Could not start the editor") }
}
