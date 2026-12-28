package editor

import "core:c"
import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import mu "vendor:microui"
import SDL "vendor:sdl2"
import img "vendor:stb/image"
import "../engine"

// Nuvia Editor: scene tree, viewport, inspector, file browser, console, undo/redo, play.
// The editor never executes scripts (engine.g.edit_mode); "Play" launches the game in a child process.

Node :: engine.Node
Vec2 :: engine.Vec2

Drag_Mode :: enum { None, Move, MoveX, MoveY, Pan, Rotate, Scale, Marquee, Corner } // Corner: a point of a polygon shape (outline_edit.odin)
Tool :: enum { Hand, Move, Rotate, Scale, Paint } // Hand only navigates: it never touches the scene
Gizmo_Part :: enum { None, AxisX, AxisY, Center, Ring, Corner }
Cursor_Kind :: enum { Arrow, IBeam, Hand, SizeAll, SizeWE, SizeNS }
Tab :: enum { Scene, Script, Text }
Tree_Row :: struct { node: ^Node, depth: i32 }
Drop_Where :: enum { Before, After, Inside }

Editor :: struct {
	ui:         UI,
	exe_path:   string,
	project_dir: string,

	scene_path: string,
	dirty:      bool,
	selected:   ^Node,

	// viewport camera: world point shown at the viewport centre
	cam_pos:    Vec2,
	cam_zoom:   f32,
	cam3_yaw, cam3_pitch, cam3_dist: f32, // 3D view (viewport3d.odin)
	cam3_target: [3]f32,
	view3d:     bool,   // workspace: 3D editor (chosen when a scene opens, switchable)
	is3d:       bool,   // the open scene has 3D nodes -> the Scene tab shows the 3D view
	viewport:   mu.Rect,
	drag:       Drag_Mode,
	corner:     int, // the point being dragged
	rclick: bool, rclick_pos: [2]i32, // a right click arrived this frame (from the event, not the polled state)
	clicks: int, clicked_on: uintptr, // those of the left button in a row, as the system counts them, and what the last one was on
	marq_a, marq_b: [2]i32, // rectangle selection: start and current mouse (screen)
	marq_add:   bool,

	history:    History, // of the scene
	changed:    bool,    // something that is not there yet
	last_change_ms: u64,

	files:      []string,   // of the project, in the order of the panel (files.odin)
	files_rev:  int,        // another one each time they are looked for
	file_rows:  []File_Row,
	files_shown: [dynamic]^File_Row, // those that are not in a closed folder, as they were drawn the last time
	files_list:  Long_List,
	files_body:  mu.Rect,            // where they are seen
	file_lit:    string, file_look: bool, // the one that is marked, and it has to be seen (file_find)
	later:      [dynamic]Cmd, // for the end of the frame (scene_edit.odin), and the scene to open then
	want_open:  string,
	want_node:  string, // the one to choose in it

	// play
	proc_:      os.Process,
	playing:    bool,
	log_file:   ^os.File,

	paused:     bool,   // game paused from the editor (control file)
	console_tab: Console_Tab,
	scene_tabs: [dynamic]string, // scenes shown as chips next to the section tabs (most recent last)
	side_filter: [64]u8, side_filter_len: int,
	status:     string,
	status_until: u64,
	quit:       bool,

	// script editor
	tab:        Tab,
	doc:        ^Doc,
	code_focus: bool,

	// transform tools
	tool:       Tool,
	gizmo_hover: Gizmo_Part,
	cursor:     Cursor_Kind, // wanted this frame (reset every frame, applied at the end)
	cursors:    [Cursor_Kind]^SDL.Cursor,
	cursor_now: Cursor_Kind,
	paint_tile: int,   // TileMap paint tool: tile id (Shift+click erases)

	// scene tree drag & drop
	tree_rows:  [dynamic]Tree_Row, // the ones there were the last time, also those that are scrolled out of sight
	tree_list:  Long_List,         // where they are
	tree_body:  mu.Rect,           // and where they are seen
	dnd_node:   ^Node,
	chip:       string, // what the label that follows the pointer says while something is dragged (propdrag.odin)
	chip_pos:   [2]i32,
	dnd_active: bool,
	dnd_start:  [2]i32,
	fit_pending: bool,

	// overlay card (hover documentation / diagnostics), drawn after the UI
	card:       Card,
	card_on:    bool,
	card_pos:   [2]i32,
	problems:   [dynamic]Problem, // of the open scene
	events:     [dynamic]Event_Entry,
	events_follow: Follow,
	ev_specific: bool, // a specific event was logged for the pending edit (skip the generic "edited")
	tree_folded: map[^Node]bool, // what was asked for; the rest, as is_folded says
	tree_filter: [64]u8,
	tree_filter_len: int,
	tree_sel_seen: ^Node,
	collapsed:  map[string]bool, // folders collapsed in the Files tree
	settings:   Settings,
	docs:       [dynamic]^Doc, // open scripts (ed.doc is the visible one)
	docs_closed: [dynamic]^Doc, // those that go when this frame is over
	find:       Find_State,
	ac:         Complete,
	to_list: bool, // when this window closes, the list of projects opens
	lmb_latch: bool,
	alt_down: bool,   // what is held, in the order of the events: a fast Alt+click would otherwise look like a plain one
	click_alt: bool,  // Alt state at the last mouse press
	click_front: bool, // it was on a menu, or there was a dialog
	ctrl_down, shift_down: bool,
	click_ctrl, click_shift: bool,
	open_node_menu: bool, // the scene panel's + button asks the toolbar to open the Add Node popup
}

ed: Editor

// ---------------- entry ----------------

// The two paths are kept: they have to last.
run :: proc(exe_path, project_dir: string) {
	engine.vfs_mount_dir(project_dir)
	if !engine.init(editor = true) { return }
	defer engine.shutdown()
	recent_touch(project_dir)

	ed = Editor{exe_path = exe_path, project_dir = project_dir, cam_zoom = 1, tool = .Move}
	dbg_load_breaks()
	load_prefs()
	lang_init()
	if v := os.get_env("NUVIA_EDITOR_UISCALE", context.temp_allocator); v != "" { ed.ui.want = strconv.parse_f32(v) or_else 1 }
	cam3_reset()
	SDL.SetWindowMinimumSize(engine.g.window, 900, 560)
	ui_init(&ed.ui, engine.g.renderer)
	SDL.StartTextInput()

	engine.g.on_report = problem_heard
	scan_files()
	if prefs.reopen == 0 || !left_open() { open_scene(engine.g.project.main_scene) }
	unsaved_ask()

	may_sleep := selftest_start()
	settle := 8 // frames still to draw after the last input (hover, popups and layouts need a couple to settle)
	for !ed.quit {
		engine.frame_over()
		if may_sleep { settle = wait_for_something(settle) }
		selftest_before_frame()
		frame()
		selftest_after_frame()
	}
	keep_end()
	sound_stop()
	if ed.playing { stop_play() }
	hand_over()
	if ed.to_list { spawn_editor(ed.exe_path, "") }
}

// The editor only draws when there is a reason to, instead of 60 times a second: it sleeps until something comes in or a timer
// is due. Gives how many frames are still to be drawn.
wait_for_something :: proc(settle: int) -> int {
	now := SDL.GetTicks64()
	held := mouse_state(nil, nil) & u32(SDL.BUTTON_LMASK | SDL.BUTTON_RMASK | SDL.BUTTON_MMASK) != 0 || ed.lmb_latch
	if settle > 0 || held || sharp_wants_more() { return max(settle - 1, 0) }
	wait: u32 = 500
	if ed.tab == .Script { wait = 100 } // caret blink + hover documentation timer
	if ed.ui.tip_seen && now - ed.ui.tip_since < 800 { wait = min(wait, 30) } // tooltip delay
	if anim3_moving() || particles_moving() { wait = min(wait, 16) }
	if sounds_go_on() { wait = min(wait, 50) }
	if ed.status_until > now { wait = min(wait, 200) }
	for { // a game that is running, or something that is being exported, only wakes it up when it says something
		if poll_outside() { return 2 }
		left := i64(now + u64(wait)) - i64(SDL.GetTicks64())
		if left <= 0 { return 0 }
		if SDL.WaitEventTimeout(nil, i32(min(left, i64(outside_every())))) { return 8 }
	}
}

save_shot :: proc(path: string) {
	w, h: i32
	SDL.GetRendererOutputSize(engine.g.renderer, &w, &h)
	pix := make([]byte, int(w * h) * 4, context.temp_allocator)
	SDL.RenderReadPixels(engine.g.renderer, nil, u32(SDL.PixelFormatEnum.ABGR8888), raw_data(pix), w * 4)
	for i in 0 ..< int(w * h) { pix[i * 4 + 3] = 255 }
	img.write_png(strings.clone_to_cstring(path, context.temp_allocator), w, h, 4, raw_data(pix), c.ptrdiff_t(w) * 4)
}

set_status :: proc(format: string, args: ..any) {
	engine.set_text(&ed.status, fmt.tprintf(T(format), ..args))
	log_event(strings.has_prefix(format, "ERROR") || strings.has_prefix(format, "cannot") ? .Error : .Info, "%s", ed.status)
	ed.status_until = SDL.GetTicks64() + 4000
}

// ---------------- frame ----------------

frame :: proc() {
	ctx := &ed.ui.ctx
	docs_free_closed()
	prefs_settle()
	w, h: i32
	window_size(&w, &h)

	mx, my: i32
	mouse_state(&mx, &my)
	over_vp := point_in(ed.viewport, mx, my) && ctx.hover_root == nil

	script_tab := ed.tab == .Script && ed.doc != nil
	e: SDL.Event
	events: for SDL.PollEvent(&e) {
		if hand_ignores(&e) || settings_capture(&e) { continue }
		#partial switch e.type {
		case .MOUSEBUTTONDOWN:
			ed.click_alt, ed.click_ctrl, ed.click_shift = ed.alt_down, ed.ctrl_down, ed.shift_down
			engine.set_text(&ed.file_lit, "")
			compose("")
			at := [2]i32{i32(f32(e.button.x) / ed.ui.scale), i32(f32(e.button.y) / ed.ui.scale)}
			if e.button.button == SDL.BUTTON_RIGHT { ed.rclick, ed.rclick_pos = true, at } // fast clicks never show in the polled state
			ed.click_front = dialog_is_open() || pk.mode != .None || menu_at(at.x, at.y)
		case .QUIT: request_quit()
		case .WINDOWEVENT:
			#partial switch e.window.event {
			case .FOCUS_GAINED: disk_back(); prefs_look()
			case .FOCUS_LOST:
				compose("")
				if prefs.autosave > 0 { save_by_itself() }
			case .CLOSE: request_quit() // there may be another window, that nobody sees (render_gl.odin), and then there is no .QUIT
			}
		case .AUDIODEVICEREMOVED: if e.adevice.iscapture == 0 && engine.audio.ok { engine.audio_device_changed(false, e.adevice.which) } // the headphones
		case .CONTROLLERDEVICEADDED: engine.pad_added(e.cdevice.which)
		case .CONTROLLERDEVICEREMOVED: engine.pad_removed(e.cdevice.which)
		case .TEXTEDITING: compose(string(cstring(&e.edit.text[0])))
		case .MOUSEWHEEL: if over_vp { wheel_event(e.wheel.y, script_tab, mx, my) }
		case .KEYDOWN, .KEYUP, .TEXTINPUT:
			if key_event(&e, script_tab) {
				if ed.tab == .Text && tr.moving { break events } // what comes next is for the other cell
				continue
			}
		case .DROPFILE, .DROPTEXT, .DROPCOMPLETE: if paths, at, all := dropped(&e); all { bring(paths, at) }
		}
		if layout_event(&e, w, h) { continue }
		ui_event(&ed.ui, &e, over_vp)
	}
	swap_prop_rects()
	if ed.tab != .Script { ed.code_focus = false }
	SDL.SetWindowTitle(engine.g.window, fmt.ctprintf("Nuvia Editor - %s - %s%s", engine.g.project.name, ed.scene_path, ed.dirty ? "*" : ""))

	mn.claimed = false
	poll_outside()
	ui_tip_begin(&ed.ui)
	ed.card_on = false
	ed.cursor = .Arrow
	mu.begin(ctx)
	build_ui(w, h)
	if ed.fit_pending && ed.viewport.w > 0 { fit_view(); ed.fit_pending = false }
	ed.is3d = ed.view3d
	if script_tab { code_mouse(ed.doc, over_vp, mx, my) } else if ed.tab == .Scene && ed.is3d { viewport3d_input(over_vp, mx, my) } else if ed.tab == .Scene { viewport_input(over_vp, mx, my) }
	layout_cursor(mx, my, w, h)
	ed.rclick = false
	mu.end(ctx)
	prop_dnd()
	file_dnd()
	commit_if_idle()
	do_later()
	uses_go()
	disk_watch()
	keep_look()
	sounds_go_on()

	back := paint(C_BG)
	SDL.SetRenderDrawColor(engine.g.renderer, back.r, back.g, back.b, 255)
	SDL.RenderClear(engine.g.renderer)
	switch ed.tab {
	case .Scene:
		if ed.is3d { draw_viewport3d() } else { draw_viewport() }
		draw_marquee()
	case .Script: draw_code()
	case .Text:   fill_rect(engine.g.renderer, ed.viewport.x, ed.viewport.y, ed.viewport.w, ed.viewport.h, C_BG_DEEP)
	}
	draw_crumbs()
	ui_render(&ed.ui)
	layout_draw(w, h)
	ui_tip_end(&ed.ui, w, h)
	draw_drag_chip(&ed.ui, w)
	draw_composing(&ed.ui)
	if ed.card_on { draw_card(&ed.ui, ed.card_pos.x, ed.card_pos.y, ed.card, w, h) }
	ed.lmb_latch = false
	apply_cursor()
	SDL.RenderPresent(engine.g.renderer)
}

apply_cursor :: proc() {
	if ed.cursors[ed.cursor] == nil {
		id: SDL.SystemCursor
		switch ed.cursor {
		case .Arrow:   id = .ARROW
		case .IBeam:   id = .IBEAM
		case .Hand:    id = .HAND
		case .SizeAll: id = .SIZEALL
		case .SizeWE:  id = .SIZEWE
		case .SizeNS:  id = .SIZENS
		}
		ed.cursors[ed.cursor] = SDL.CreateSystemCursor(id)
	}
	if ed.cursors[ed.cursor] != nil { SDL.SetCursor(ed.cursors[ed.cursor]) }
}

point_in :: proc(r: mu.Rect, x, y: i32) -> bool { return x >= r.x && y >= r.y && x < r.x + r.w && y < r.y + r.h }

// Over the view: it goes nearer or farther, or the code goes up and down.
@(private = "file")
wheel_event :: proc(notches: i32, script_tab: bool, mx, my: i32) {
	if notches == 0 { return }
	switch {
	case script_tab: code_wheel(ed.doc, notches, mx, my)
	case ed.tab != .Scene:
	case ed.is3d: cam3_zoom(notches > 0)
	case: zoom_at({f32(mx), f32(my)}, notches > 0 ? 1.15 : 1 / 1.15)
	}
}

// What is held down. With AltGr, Windows says that Ctrl is too: it is not, or ] and @ would be shortcuts in half of the keyboards.
keys_held :: proc(mod: SDL.Keymod) -> (ctrl, shift, alt: bool) {
	return .RCTRL in mod || (.LCTRL in mod && .RALT not_in mod), mod & {.LSHIFT, .RSHIFT} != {}, mod & {.LALT, .RALT} != {}
}

// The keyboard: what is in front of the rest has it first. true = somebody has used it, and the panels do not get it.
@(private = "file")
key_event :: proc(e: ^SDL.Event, script_tab: bool) -> bool {
	in_front := dialog_is_open() || pk.mode != .None
	in_code := script_tab && ed.code_focus && !in_front
	if e.type == .TEXTINPUT {
		compose("")
		if in_code { doc_text_input(ed.doc, string(cstring(&e.text.text[0]))) } else if !in_front { texts_typed() }
		return in_code
	}
	ed.ctrl_down, ed.shift_down, ed.alt_down = keys_held(e.key.keysym.mod)
	if e.type == .KEYUP { return in_code }
	if composing() { if e.key.keysym.sym == .ESCAPE { compose("") }; return true } // they are for the letter that is being made
	sym := e.key.keysym.sym
	if ed.ctrl_down { // the size of everything, wherever one is
		#partial switch sym {
		case .EQUALS, .PLUS, .KP_PLUS: ui_size_set(prefs.size + 1); return true
		case .MINUS, .KP_MINUS:        ui_size_set(prefs.size - 1); return true
		case .NUM0, .KP_0:             ui_size_set(0); return true
		}
	}
	if sym == .ESCAPE && menu_close() { return true }
	if pk.mode != .None { return pick_key(sym) } // it may have been opened from a dialog
	if shop_is_open() && sym == .TAB { shop_tab(); return true }
	if dialog_is_open() { return sym == .ESCAPE && dialog_close() }
	if ed.ctrl_down && (sym == .P || (sym == .F && ed.shift_down)) {
		search_open(sym == .F ? "#" : ed.shift_down ? ">" : "")
		return true
	}
	if ed.ctrl_down && sym == .COMMA { prefs_open(); return true }
	if !in_code { return shortcut(sym) }
	#partial switch sym {
	case .F5: later(.Play_Main)
	case .F6: later(.Play)
	case: if !dbg_key(sym, ed.shift_down) { doc_key(ed.doc, e) }
	}
	return true
}

// true = it was for the window that looks for things, or for the one that adds nodes.
@(private = "file")
shortcut :: proc(sym: SDL.Keycode) -> bool {
	ctx := &ed.ui.ctx
	ctrl, shift := ed.ctrl_down, ed.shift_down
	if search_key(sym) || picker_key(sym) || texts_key(sym) || find_key(sym) { return true }
	typing := ctx.focus_id != 0 || texts_have_keys() // while they are for the texts, they are not for the nodes
	undoes := ctx.focus_id == 0 || writing != 0 // what is being written is given first, and it is what is undone
	#partial switch sym {
	case .ESCAPE:
		switch {
		case dialog_close(), grip_cancel():
		case fd.on || pd.on || ed.dnd_node != nil: fd.on, fd.active, pd.on, pd.active, ed.dnd_node, ed.dnd_active = false, false, false, false, nil, false // nothing is dropped
		case writing != 0: writing_off = true; mu.set_focus(ctx, 0) // what was written is not wanted
		case: mu.set_focus(ctx, 0)
		}
	case .S: if ctrl { later(.Save) }
	case .Z: if ctrl && undoes { later(shift ? .Redo : .Undo) }
	case .Y: if ctrl && undoes { later(.Redo) }
	case .D: if ctrl && !typing { duplicate_selected() }
	case .C: if ctrl && !typing && ed.tab == .Scene { copy_nodes() }
	case .X: if ctrl && !typing && ed.tab == .Scene { cut_nodes() }
	case .V: if ctrl && !typing && ed.tab == .Scene { paste_nodes() }
	case .A: if ctrl && !typing && ed.tab == .Scene { pick_open() }
	case .F2: if !typing && ed.tab == .Scene { ask_rename(ed.selected) }
	case .DELETE: if !typing { delete_selected() }
	case .F5: later(.Play_Main)
	case .F8, .F9, .F10, .F11: dbg_key(sym, shift)
	case .F6: later(.Play)
	case .F: if !typing && !ctrl { fit_selection() }
	case .Q: if !typing && !ctrl { ed.tool = .Hand }
	case .W: if !typing && !ctrl { ed.tool = .Move }
	case .E: if !typing && !ctrl { ed.tool = .Rotate }
	case .R: if !typing && !ctrl { ed.tool = .Scale }
	case .B: if !typing && !ctrl { ed.tool = .Paint }
	case .LEFT, .RIGHT, .UP, .DOWN:
		if n := ed.selected; !typing && ed.tab == .Scene && ed.drag == .None && n != nil && !n.locked && engine.is_2d(n) {
			step: f32 = SNAP_VALUES[prefs.grid] > 0 ? SNAP_VALUES[prefs.grid] * (shift ? 4 : 1) : (shift ? 10 : 1)
			by: Vec3
			#partial switch sym {
			case .LEFT:  by.x = -step
			case .RIGHT: by.x = step
			case .UP:    by.y = -step
			case .DOWN:  by.y = step
			}
			if !grip_menu() { grip_take() }
			grip_move(by)
			grip_drop()
		}
	}
	return false
}

// File > Projects: opens the welcome screen in a new editor process and closes this one (asks about unsaved changes).
close_to_welcome :: proc() {
	ed.to_list = true
	request_quit()
}
