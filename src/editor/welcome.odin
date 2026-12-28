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
import "../uni"

// The first screen (`nuvia edit` without a folder): the projects there are, to open one, keep it at the top, take it off the
// list or throw it away, and to start another. No project is ever opened by itself. The arrows move, and Enter opens.

Recent :: struct {
	path, name: string,
	pinned: bool,
	last:   i64,  // seconds since 1970 of the last time it was open here
	exists: bool,
}

Welcome :: struct {
	recents:    [dynamic]Recent,
	search:     [128]u8, search_len: int,
	new_name:   [64]u8,  new_len: int,
	new_parent: [512]u8, new_parent_len: int,
	new_mode:    bool, // at the right there is what a new project asks for
	new_example: bool, // with a script and a square, to begin with something that moves
	message:    string,
	selected:   string, // the path of the chosen one
	focus:      int,    // the text that wants the keyboard: 1 = the search, 2 = the name of a new project
	look:       bool,   // the chosen one has to be seen
	done:       bool,
}

wl: Welcome

// What project.nuvia says, or the name of the folder.
project_display_name :: proc(dir: string) -> string {
	text, ok := engine.read_file(fmt.tprintf("%s/project.nuvia", dir), context.temp_allocator)
	if !ok { return strings.clone(filepath.base(dir)) }
	p := engine.parse_project(string(text))
	defer engine.project_destroy(&p)
	return strings.clone(p.name)
}

@(private = "file")
recent_free :: proc(r: Recent) { delete(r.path); delete(r.name) }

recents_load :: proc() {
	for r in wl.recents { recent_free(r) }
	clear(&wl.recents)
	text := user_file_read("projects.txt")
	for line in strings.split_lines_iterator(&text) {
		parts := strings.split(line, "\t", context.temp_allocator)
		if len(parts) < 3 { continue }
		r := Recent{pinned = parts[0] == "1", last = i64(strconv.parse_i64(parts[1]) or_else 0), path = strings.clone(parts[2])}
		r.exists = os.exists(fmt.tprintf("%s/project.nuvia", r.path))
		r.name = r.exists ? project_display_name(r.path) : strings.clone(filepath.base(r.path))
		append(&wl.recents, r)
	}
	slice.stable_sort_by(wl.recents[:], proc(a, b: Recent) -> bool { return a.pinned != b.pinned ? a.pinned : a.last > b.last })
}

recents_save :: proc() {
	sb := strings.builder_make(context.temp_allocator)
	for r in wl.recents { fmt.sbprintf(&sb, "%d\t%d\t%s\n", r.pinned ? 1 : 0, r.last, r.path) }
	user_file_write("projects.txt", strings.to_string(sb))
}

now_secs :: proc() -> i64 { return time.time_to_unix(time.now()) }

whole_path :: proc(dir: string) -> string {
	abs, err := filepath.abs(dir, context.temp_allocator)
	return engine.normalize_path(err == nil ? abs : dir)
}

// `dir` has been opened now.
recent_touch :: proc(dir: string) {
	full := whole_path(dir)
	recents_load()
	defer recents_save()
	for &r in wl.recents { if r.path == full { r.last = now_secs(); return } }
	append(&wl.recents, Recent{path = strings.clone(full), last = now_secs()})
}

// Another window of the editor, with that project; without one, with the list of them.
spawn_editor :: proc(exe, dir: string) -> bool {
	if hand_drives() { engine.set_text(&ed.status, fmt.tprintf("edit %s", dir)); return false } // one is enough for a test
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

@(private = "file")
say_there :: proc(format: string, args: ..any) { engine.set_text(&wl.message, fmt.tprintf(T(format), ..args)) }

welcome_run :: proc(exe_path: string) {
	if !engine.init(editor = true, no_project = true) { return }
	defer engine.shutdown()
	ed = Editor{exe_path = exe_path, project_dir = ".", cam_zoom = 1, tool = .Move}
	ed.ui.least = 1.25 // it is read from farther away
	load_prefs()
	lang_init()
	ui_init(&ed.ui, engine.g.renderer)
	SDL.StartTextInput()
	SDL.SetWindowTitle(engine.g.window, "Nuvia Editor")
	list_again()
	set_buf(wl.new_parent[:], &wl.new_parent_len, fmt.tprintf("%s/NuviaProjects", selftest_wanted() ? "." : engine.home_dir()))
	wl.focus = 1

	may_sleep := selftest_start()
	settle := 8
	for !wl.done && !ed.quit {
		engine.frame_over()
		if may_sleep { settle = wait_for_something(settle) }
		selftest_before_frame()
		welcome_frame()
		selftest_after_frame()
	}
	hand_over()
}

// As it is on disk. There is always a chosen one, so that Enter opens the last project.
@(private = "file")
list_again :: proc() {
	recents_load()
	if selected_recent() != nil { return }
	for r in wl.recents { if r.exists { engine.set_text(&wl.selected, r.path); break } }
}

@(private = "file")
welcome_frame :: proc() {
	ctx := &ed.ui.ctx
	prefs_settle()
	w, h: i32
	window_size(&w, &h)
	e: SDL.Event
	for SDL.PollEvent(&e) {
		if hand_ignores(&e) { continue }
		if e.type == .QUIT { wl.done = true }
		if e.type == .WINDOWEVENT && e.window.event == .FOCUS_GAINED { list_again(); prefs_look() } // another window may have opened one, or thrown it away
		if e.type == .KEYDOWN && welcome_key(e.key.keysym) { continue }
		if paths, _, all := dropped(&e); all && !dialog_is_open() && pk.mode == .None { // the folder of a project
			if dir, is_one := project_at(paths[0]); is_one { open_project(dir) } else { say_there("That folder has no project.nuvia") }
		}
		ui_event(&ed.ui, &e, false)
	}
	ed.cursor = .Arrow
	ui_tip_begin(&ed.ui)
	mu.begin(ctx)
	cw := min(w - 60, 1100)
	if panel_window(ctx, "Welcome", {(w - cw) / 2, 0, cw, h}, {.NO_TITLE, .NO_SCROLL}) {
		welcome_ui(ctx)
		mu.end_window(ctx)
	}
	prefs_window(ctx, w, h)
	picker_window(ctx, w, h)
	dialogs(ctx, w, h)
	mu.end(ctx)
	back := paint(C_BG_DEEP)
	SDL.SetRenderDrawColor(engine.g.renderer, back.r, back.g, back.b, 255)
	SDL.RenderClear(engine.g.renderer)
	ui_render(&ed.ui)
	ui_tip_end(&ed.ui, w, h)
	apply_cursor()
	ed.lmb_latch = false
	SDL.RenderPresent(engine.g.renderer)
}

// false = it is for what is being written.
@(private = "file")
welcome_key :: proc(key: SDL.Keysym) -> bool {
	sym := key.sym
	if dialog_is_open() { return sym == .ESCAPE && dialog_close() }
	if pk.mode != .None { return pick_key(sym) }
	if ctrl, _, _ := keys_held(key.mod); ctrl && sym == .COMMA { prefs_open(); return true }
	if prefs_shown { return sym == .ESCAPE && dialog_close() }
	#partial switch sym {
	case .ESCAPE:
		switch {
		case wl.new_mode:       wl.new_mode, wl.focus = false, 1
		case wl.search_len > 0: wl.search_len = 0
		case:                   return false
		}
	case .UP, .DOWN:
		if wl.new_mode { return false }
		list := the_ones_seen()
		if len(list) == 0 { return true }
		at := -1
		for r, i in list { if r.path == wl.selected { at = i } }
		engine.set_text(&wl.selected, list[clamp(at + (sym == .UP ? -1 : 1), 0, len(list) - 1)].path)
		wl.look = true
	case .RETURN, .KP_ENTER:
		if wl.new_mode { project_start(); return true }
		for r in the_ones_seen() { if r.path == wl.selected && r.exists { open_project(r.path); break } }
	case: return false
	}
	return true
}

// Those that have in the name or in the path what is being looked for.
@(private = "file")
the_ones_seen :: proc() -> []Recent {
	q := strings.trim_space(string(wl.search[:wl.search_len]))
	list := make([dynamic]Recent, context.temp_allocator)
	for r in wl.recents { if uni.has(r.name, q) || uni.has(r.path, q) { append(&list, r) } }
	return list[:]
}

@(private = "file")
selected_recent :: proc() -> ^Recent {
	for &r in wl.recents { if r.path == wl.selected { return &r } }
	return nil
}

@(private = "file")
recent_remove :: proc(path: string) {
	for r, i in wl.recents { if r.path == path { recent_free(r); ordered_remove(&wl.recents, i); break } }
	engine.set_text(&wl.selected, "")
	recents_save()
}

// The answer to whether it has to be deleted was yes.
project_throw_away :: proc(path: string) {
	name := strings.clone(filepath.base(path), context.temp_allocator)
	if !bin(path) { say_there("ERROR: cannot delete %s", path); return }
	recent_remove(path)
	say_there(HAS_BIN ? "'%s' is in the recycle bin" : "Deleted '%s' from disk", name)
}

@(private = "file")
new_folder :: proc() -> string {
	name := strings.trim_space(string(wl.new_name[:wl.new_len]))
	return name == "" ? "" : fmt.tprintf("%s/%s", strings.trim_right(strings.trim_space(string(wl.new_parent[:wl.new_parent_len])), "/\\"), engine.file_name_of(name))
}

@(private = "file")
project_start :: proc() {
	dir := new_folder()
	if dir == "" { say_there("Give the project a name"); wl.focus = 2; return }
	switch engine.project_new(dir, strings.trim_space(string(wl.new_name[:wl.new_len])), !wl.new_example) {
	case .There_Is_One:  say_there("There is already a project in %s", dir)
	case .Folder, .File: say_there("Nothing can be written in %s", dir)
	case .None:          open_project(dir)
	}
}

open_project :: proc(dir: string) {
	if spawn_editor(ed.exe_path, whole_path(dir)) { wl.done = true } else { say_there("Could not start the editor") }
}

// ---------------- what is drawn ----------------

@(private = "file")
C_CARD :: [4]u8{28, 31, 40, 255}

@(private = "file")
gap :: proc(ctx: ^mu.Context, h: i32) { mu.layout_row(ctx, {-1}, h); mu.layout_next(ctx) }

@(private = "file")
title_line :: proc(ctx: ^mu.Context, text: string) {
	mu_row(ctx, {-1}, 34)
	r := mu.layout_next(ctx)
	mu.push_clip_rect(ctx, r)
	mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Large]), text, {r.x + 4, r.y + 2}, mu_col(C_TEXT))
	mu.pop_clip_rect(ctx)
}

// A big thing to click: what it is, and in small letters what it does. `off`: it cannot be now.
@(private = "file")
card :: proc(ctx: ^mu.Context, id_of: string, icon: mu.Icon, tint: [4]u8, label, hint: string, h: i32, selected := false, off := false) -> (clicked: bool, r: mu.Rect) {
	mu.layout_row(ctx, {-1}, tall(h, 2))
	r = mu.layout_next(ctx)
	id := mu.get_id(ctx, id_of)
	mu.update_control(ctx, id, r, {})
	hov := !off && ctx.hover_id == id
	mu_fill_round(ctx, r, 6, mu_col(selected ? C_ACCENT_BG : hov ? C_OVER : C_CARD))
	if hov { ed.cursor = .Hand }
	mu.push_clip_rect(ctx, {r.x, r.y, r.w - 8, r.h})
	mu.draw_icon(ctx, icon, {r.x + 14, r.y + (r.h - 22) / 2, 22, 22}, mu_col(off ? {90, 95, 108, 255} : tint))
	mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Bold]), label, {r.x + 50, r.y + r.h / 2 - tall(20)}, mu_col(off ? C_TEXT_DIM : C_TEXT))
	mu.draw_text(ctx, mu.Font(&ed.ui.fonts[h > 58 ? .Sans : .Small]), hint, {r.x + 50, r.y + r.h / 2 + 2}, mu_col(C_TEXT_DIM))
	mu.pop_clip_rect(ctx)
	return !off && ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == id, r
}

@(private = "file")
welcome_ui :: proc(ctx: ^mu.Context) {
	if v, ok := pick_take("welcome_open"); ok { if os.exists(fmt.tprintf("%s/project.nuvia", v)) { open_project(v) } else { say_there("That folder has no project.nuvia") } }
	if v, ok := pick_take("welcome_parent"); ok { set_buf(wl.new_parent[:], &wl.new_parent_len, v) }

	gap(ctx, 14)
	mu.layout_row(ctx, {-1}, tall(64, 3))
	r := mu.layout_next(ctx)
	mu.draw_icon(ctx, IC_NODE, {r.x + 6, r.y + 12, 34, 34}, mu_col(C_ACCENT))
	mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Large]), "Nuvia Engine", {r.x + 54, r.y + 2}, mu_col(C_TEXT))
	mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Sans]), fmt.tprintf(T("version %s  -  pick a project or create one"), engine.ENGINE_VERSION), {r.x + 54, r.y + 10 + ed.ui.fonts[.Large].height}, mu_col(C_TEXT_DIM))
	mu.layout_set_next(ctx, {r.x + r.w - 36, r.y + 4, 32, 32}, false)
	if icon_button(ctx, IC_GEAR, fmt.tprintf("%s  (Ctrl+,)", T("Editor settings..."))) { prefs_open() }
	if wl.message != "" {
		mu_row(ctx, {-1}, 26)
		r = mu.layout_next(ctx)
		mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Sans]), wl.message, {r.x + 4, r.y + 4}, mu_col(C_WARN))
	}

	SIDE :: 330
	mu.layout_row(ctx, {-wide(SIDE) - 12, wide(SIDE)}, -1)
	mu.begin_panel(ctx, "wl_left")
	projects_list(ctx)
	mu.end_panel(ctx)
	mu.begin_panel(ctx, "wl_right")
	if wl.new_mode { new_form(ctx) } else { project_actions(ctx) }
	mu.end_panel(ctx)
}

@(private = "file")
wants_focus :: proc(ctx: ^mu.Context, which: int, buf: []u8) {
	if wl.focus == which && ctx.mouse_pressed_bits == {} { wl.focus = 0; mu.set_focus(ctx, mu.get_id(ctx, uintptr(raw_data(buf)))) }
}

@(private = "file")
projects_list :: proc(ctx: ^mu.Context) {
	mu_row(ctx, {-1}, 32)
	wants_focus(ctx, 1, wl.search[:])
	if .CHANGE in tbox(ctx, wl.search[:], &wl.search_len, T("Search projects...")) { if list := the_ones_seen(); len(list) > 0 { engine.set_text(&wl.selected, list[0].path) } }
	gap(ctx, 8)
	if new, _ := card(ctx, "new", IC_PLUS, C_ACCENT, T("New project"), T("Start an empty project in a folder you choose"), 56, wl.new_mode); new { wl.new_mode, wl.focus = true, 2 }
	gap(ctx, 4)
	if open, _ := card(ctx, "open", IC_FOLDER_OPEN, C_ACCENT, T("Open a folder..."), T("Pick a folder that already has a project.nuvia"), 56); open { pick_folder("welcome_open", T("Choose a project folder")) }
	gap(ctx, 14)
	list := the_ones_seen()
	if len(list) == 0 {
		mu_row(ctx, {-1}, 50)
		mu.label(ctx, len(wl.recents) == 0 ? T("No projects yet. Create one, or open a folder that has a project.nuvia.") : T("No project matches the search."))
	}
	panel := mu.get_current_container(ctx)
	for p in list {
		mu.push_id(ctx, p.path)
		defer mu.pop_id(ctx)
		selected := wl.selected == p.path && !wl.new_mode
		clicked, cell := card(ctx, "card", p.pinned ? IC_STAR_FILLED : IC_NODE, p.pinned ? C_WARN : p.exists ? C_ACCENT : C_TEXT_DIM, p.name, fmt.tprintf("%s   -   %s", p.exists ? ago(p.last) : T("folder missing"), p.path), 62, selected)
		if selected && wl.look {
			wl.look = false
			if cell.y < panel.body.y { panel.scroll.y -= panel.body.y - cell.y } else if below := cell.y + cell.h - panel.body.y - panel.body.h; below > 0 { panel.scroll.y += below + 8 }
		}
		if clicked {
			if clicked_twice(uintptr(mu.get_id(ctx, "card"))) && p.exists { open_project(p.path) }
			engine.set_text(&wl.selected, p.path)
			wl.new_mode = false
		}
		gap(ctx, 4)
	}
}

@(private = "file")
new_form :: proc(ctx: ^mu.Context) {
	title_line(ctx, T("New project"))
	mu_row(ctx, {-1}, 24)
	mu.label(ctx, T("Name"))
	mu_row(ctx, {-1}, 32)
	wants_focus(ctx, 2, wl.new_name[:])
	tbox(ctx, wl.new_name[:], &wl.new_len)
	mu_row(ctx, {-1}, 24)
	mu.label(ctx, T("Where to create it"))
	mu_row(ctx, {-40, 34}, 32)
	tbox(ctx, wl.new_parent[:], &wl.new_parent_len)
	if icon_button(ctx, IC_FOLDER_OPEN, T("Choose from a list..."), false, C_TEXT) { pick_folder("welcome_parent", T("Where should the project folder go?"), string(wl.new_parent[:wl.new_parent_len])) }
	mu_row(ctx, {-1}, 30)
	mu.checkbox(ctx, T("Include a small example (script and player)"), &wl.new_example)
	gap(ctx, 8)
	dir := new_folder()
	if start, _ := card(ctx, "start", IC_PLUS, C_OK, T("Create project"), dir == "" ? T("Give it a name first") : dir, 54, off = dir == ""); start { project_start() }
}

@(private = "file")
project_actions :: proc(ctx: ^mu.Context) {
	p := selected_recent()
	title_line(ctx, p != nil ? p.name : T("No project selected"))
	mu_row(ctx, {-1}, 40)
	r := mu.layout_next(ctx)
	mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Sans]), p == nil ? T("Click a project in the list.") : p.exists ? ago(p.last) : T("folder missing"), {r.x + 4, r.y + 2}, mu_col(C_TEXT_DIM))
	gone := p == nil || !p.exists
	if yes, _ := card(ctx, "open", IC_PLAY, C_OK, T("Open"), T("Open it in the editor (or double-click it)"), 54, off = gone); yes { open_project(p.path) }
	gap(ctx, 6)
	pinned := p != nil && p.pinned
	if yes, _ := card(ctx, "pin", pinned ? IC_STAR : IC_STAR_FILLED, C_WARN, pinned ? T("Unpin") : T("Pin"), pinned ? T("Stop keeping it at the top") : T("Keep it at the top of the list"), 54, off = p == nil); yes {
		p.pinned = !p.pinned
		recents_save()
		recents_load()
		wl.look = true
		return
	}
	gap(ctx, 6)
	if yes, _ := card(ctx, "remove", IC_CLOSE, C_TEXT, T("Remove from the list"), T("Its files are not touched"), 54, off = p == nil); yes {
		say_there("Removed '%s' from the list (its files were not touched)", p.name)
		recent_remove(strings.clone(p.path, context.temp_allocator))
		return
	}
	gap(ctx, 6)
	if yes, _ := card(ctx, "delete", IC_TRASH, C_ERR, T("Delete from disk"), HAS_BIN ? T("The whole folder goes to the recycle bin") : T("Erases the project folder"), 54, off = gone); yes {
		ask(.Delete_Project, fmt.tprintf("%s %s", fmt.tprintf(T("Delete folder %s, with everything in it?"), p.path), HAS_BIN ? T("It goes to the recycle bin.") : T("This cannot be undone.")), p.path)
	}
}
