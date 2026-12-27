package editor

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:c"
import "core:strconv"
import "core:strings"
import img "vendor:stb/image"
import mu "vendor:microui"
import SDL "vendor:sdl2"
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
Tree_Rect :: struct { node: ^Node, r: mu.Rect }
Drop_Where :: enum { Before, After, Inside }

Editor :: struct {
	ui:         UI,
	exe_path:   string,
	project_dir: string,

	scene_path: string,
	dirty:      bool,
	selected:   ^Node,
	tree_click_node: ^Node, // double click on a row renames it
	tree_click_ms:   u64,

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
	cam3_moving_until: u64, // ticks until which the 3D view renders at low resolution (camera in motion)
	rclick: bool, rclick_pos: [2]i32, // a right click arrived this frame (from the event, not the polled state)
	marq_a, marq_b: [2]i32, // rectangle selection: start and current mouse (screen)
	marq_add:   bool,
	grab_off:   Vec2, // world offset between mouse and node origin while moving

	// undo/redo: snap_base is the scene as text now; each step is the small patch that goes back (undo) or forward (redo)
	undo:       [dynamic]engine.Text_Patch,
	redo:       [dynamic]engine.Text_Patch,
	snap_base:  string,
	changed:    bool,
	last_change_ms: u64,

	// inspector text buffers (microui textboxes need stable byte buffers)
	synced_for: ^Node,
	name_buf:   [128]u8, name_len:   int,
	script_buf: [256]u8, script_len: int,
	text_buf:   [512]u8, text_len:   int,
	font_buf:   [256]u8, font_len:   int,
	tex_buf:    [256]u8, tex_len:    int,
	model_buf:  [256]u8, model_len:  int,
	bone_buf:   [128]u8, bone_len:   int,
	newscene_buf: [128]u8, newscene_len: int,

	files:      [dynamic]string,
	empty_dirs: [dynamic]string, // folders with nothing inside, stored as "path/" so the Files panel can show them
	pending_open: string, // scene waiting for the "unsaved changes" answer

	// play
	proc_:      os.Process,
	playing:    bool,
	log_file:   ^os.File,
	log_path:   string,
	log_text:   string,
	log_stamp:  u64,
	log_scroll: bool,

	paused:     bool,   // game paused from the editor (control file)
	control_path: string,
	console_tab: int,   // 0 output, 1 problems
	log_filter: [64]u8, // text filter of the Output tab
	log_filter_len: int,
	log_level: int,     // 0 all, 1 warnings and errors, 2 errors only
	exp_buf: [MAX_EXPORTS][128]u8, exp_len: [MAX_EXPORTS]int, // @export variables of the selected node's script
	scene_tabs: [dynamic]string, // scenes shown as chips next to the section tabs (most recent last)
	side_filter: [64]u8, side_filter_len: int,
	select_off: bool, // typing in a field replaces its whole value (the cursor does not land at the end)
	edit_double_click: bool, // number fields: false = one click types the value (drag changes it), true = double click
	snap_idx: int,      // index into SNAP_VALUES (0 = off)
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
	tool_a:     f32,   // start angle / distance
	tool_b:     f32,   // start rotation
	tool_scale: Vec2,  // start scale
	paint_tile: int,   // TileMap paint tool: tile id (Shift+click erases)

	// scene tree drag & drop
	tree_rects:      [dynamic]Tree_Rect, // filled while building the UI (this frame)
	tree_rects_prev: [dynamic]Tree_Rect, // last frame: used for hit-testing
	dnd_node:   ^Node,
	chip_pos:   [2]i32, // drag chip (property drag, propdrag.odin)
	dnd_active: bool,
	dnd_start:  [2]i32,
	fit_pending: bool,

	// overlay card (hover documentation / diagnostics), drawn after the UI
	card:       Card,
	card_on:    bool,
	card_pos:   [2]i32,
	test_mouse: [2]i32, // self-test: pretend the pointer is here
	events:     [dynamic]Event_Entry,
	events_scroll: bool,
	ev_specific: bool, // a specific event was logged for the pending edit (skip the generic "edited")
	drag_prev:  Drag_Mode,
	tree_collapsed: map[^Node]bool,
	tree_filter: [64]u8,
	tree_filter_len: int,
	tree_query: string,
	tree_sel_seen: ^Node,
	collapsed:  map[string]bool, // folders collapsed in the Files tree
	settings:   Settings,
	docs:       [dynamic]^Doc, // open scripts (ed.doc is the visible one)
	find:       Find_State,
	ac:         Complete,
	close_popups: bool,
	lmb_latch: bool,
	alt_down: bool,   // Alt as seen in event order (a fast Alt+click would otherwise look like a plain click)
	click_alt: bool,  // Alt state at the last mouse press
	ctrl_down, shift_down: bool, // same for Ctrl / Shift
	click_ctrl, click_shift: bool,
	open_node_menu: bool, // the scene panel's + button asks the toolbar to open the Add Node popup
	test_click: string, // self-test: pretend this file was clicked in the Files panel
}

ed: Editor

// ---------------- entry ----------------

run :: proc(exe_path, project_dir: string) {
	engine.vfs_mount_dir(project_dir)
	if !engine.init(editor = true) { return }
	defer engine.shutdown()
	if os.get_env("NUVIA_EDITOR_SHOT", context.temp_allocator) == "" { recent_touch(project_dir) } // self-tests do not pollute the list

	ed = Editor{exe_path = exe_path, project_dir = project_dir, cam_zoom = 1, tool = .Move}
	dbg_load_breaks()
	load_prefs()
	lang_init()
	if v := os.get_env("NUVIA_EDITOR_UISCALE", context.temp_allocator); v != "" { ed.ui.want = strconv.parse_f32(v) or_else 1 }
	cam3_reset()
	SDL.SetWindowMinimumSize(engine.g.window, 900, 560)
	ed.log_path = fmt.aprintf("%s/.nuvia/play.log", project_dir)
	ed.control_path = fmt.aprintf("%s/.nuvia/control", project_dir)
	os.make_directory_all(fmt.tprintf("%s/.nuvia", project_dir))
	ui_init(&ed.ui, engine.g.renderer)
	SDL.StartTextInput()

	scan_files()
	open_scene(engine.g.project.main_scene)

	// self-test hooks (no user data involved): NUVIA_EDITOR_SHOT=<png> [NUVIA_EDITOR_SHOT_FRAMES=n]
	// [NUVIA_EDITOR_SCRIPT=<rel .ks>] [NUVIA_EDITOR_MOUSE=x,y] save a screenshot of the editor window only, then quit
	shot := os.get_env("NUVIA_EDITOR_SHOT", context.allocator)
	shot_frames := strconv.parse_int(os.get_env("NUVIA_EDITOR_SHOT_FRAMES", context.temp_allocator)) or_else 40
	if sc := os.get_env("NUVIA_EDITOR_SCRIPT", context.temp_allocator); sc != "" { open_script(sc) }
	if os.get_env("NUVIA_EDITOR_TAB", context.temp_allocator) == "text" { ed.tab = .Text }
	if os.get_env("NUVIA_EDITOR_LIVE_FAKE", context.temp_allocator) != "" { ed.console_tab = 3; live_sel = 2 }
	if os.get_env("NUVIA_EDITOR_EXPORT", context.temp_allocator) != "" { ed.tab = .Text; tr_scan(); tr_load(0); tr_export_xlsx(); tr_export_po(); ed.quit = true } // self-test: write the exchange files
	if os.get_env("NUVIA_EDITOR_CHECK", context.temp_allocator) != "" { ed.tab = .Text; tr_scan(); tr_load(0); report_build() } // self-test: open the text check
	if imp_path := os.get_env("NUVIA_EDITOR_IMPORT", context.temp_allocator); imp_path != "" { ed.tab = .Text; tr_scan(); tr_load(0); tr_import_open(imp_path) } // self-test: open the import preview
	mouse_at := os.get_env("NUVIA_EDITOR_MOUSE", context.allocator)
	n_frames := 0
	switch_list: []string
	keys: []string
	if k := os.get_env("NUVIA_EDITOR_KEYS", context.allocator); k != "" { keys = split_tokens(k) }
	if sw := os.get_env("NUVIA_EDITOR_SWITCH", context.allocator); sw != "" { switch_list = strings.split(sw, ",") }
	idle_ok := shot == "" && keys == nil && switch_list == nil && mouse_at == "" && os.get_env("NUVIA_EDITOR_NOIDLE", context.temp_allocator) == "" // self-tests count frames
	settle := 8 // frames still to draw after the last input (hover, popups and layouts need a couple to settle)
	for !ed.quit {
		free_all(context.temp_allocator)
		if idle_ok { // event-driven: sleep until input arrives or a timer is due, instead of redrawing 60 times a second
			now := SDL.GetTicks64()
			if settle > 0 || mouse_state(nil, nil) & u32(SDL.BUTTON_LMASK | SDL.BUTTON_RMASK | SDL.BUTTON_MMASK) != 0 || ed.lmb_latch {
				settle -= 1
			} else {
				wait: u32 = 500
				if ed.tab == .Script { wait = 100 } // caret blink + hover documentation timer
				if ed.playing { wait = min(wait, 50) } // poll the child's log
				if ed.ui.tip_seen && now - ed.ui.tip_since < 800 { wait = min(wait, 30) } // tooltip delay
				if anim3_moving() { wait = min(wait, 16) }
				if ed.status_until > now { wait = min(wait, 200) }
				if SDL.WaitEventTimeout(nil, i32(wait)) { settle = 8 }
			}
			if settle < 0 { settle = 0 }
		}
		if mouse_at != "" {
			parts := strings.split(mouse_at, ",", context.temp_allocator)
			if len(parts) == 2 { ed.test_mouse = {i32(strconv.parse_int(parts[0]) or_else 0), i32(strconv.parse_int(parts[1]) or_else 0)} }
		}
		if keys != nil && n_frames >= 12 && n_frames - 12 < len(keys) { inject_token(keys[n_frames - 12]) }
		if n_frames == 3 && os.get_env("NUVIA_EDITOR_MULTITEST", context.temp_allocator) != "" { multi_selftest(); ed.quit = true }
		if n_frames == 10 && os.get_env("NUVIA_EDITOR_G3TEST", context.temp_allocator) != "" { ed.tab = .Scene; ed.view3d = true; g3_selftest() }
		if n_frames == 5 && os.get_env("NUVIA_EDITOR_SETTINGS", context.temp_allocator) != "" { settings_open(); ed.settings.section = strconv.parse_int(os.get_env("NUVIA_EDITOR_SETTINGS", context.temp_allocator)) or_else 0 }
		if n_frames == 6 { if q := os.get_env("NUVIA_EDITOR_SETTINGS_QUERY", context.temp_allocator); q != "" { ed.settings.query_len = copy(ed.settings.query[:], q) } } // self-test: type in the search box
		if n_frames == 5 && os.get_env("NUVIA_EDITOR_SETTINGS_APPLY", context.temp_allocator) != "" { settings_apply() } // self-test: save the settings as they are
		if n_frames == 4 && os.get_env("NUVIA_EDITOR_LOGTEST", context.temp_allocator) != "" { ed.log_text = strings.clone("Nuvia ready. Use arrows/WASD.\nwarning: texture missing: coin.png\nmain.ks:9: error: cannot add Vec2 and String\nplayer.ks:3: runtime error: division by zero\nframe 300 ok\n") }
		if n_frames == 5 { if nm := os.get_env("NUVIA_EDITOR_COLORPICK", context.temp_allocator); nm != "" && scene_root() != nil { // self-test: select a node and open its colour picker
			if n := engine.node_get(scene_root(), nm); n != nil { ed.selected = n; cp_selftest = true }
		} }
		if n_frames == 8 { if pdv := os.get_env("NUVIA_EDITOR_PROPDROP", context.temp_allocator); pdv != "" && ed.doc != nil { // self-test "Node:prop[:ctrl]": drop a property at the middle of the code
			parts := strings.split(pdv, ":", context.temp_allocator)
			if n := engine.node_get(scene_root(), parts[0]); n != nil && len(parts) > 1 {
				ed.selected = n
				cr := code_rect()
				script_drop_prop(n, parts[1], cr.x + 200, cr.y + 40, len(parts) > 2)
				fmt.printfln("property rects seen: %d", len(pd.rects_prev))
			}
		} }
		if n_frames == 8 { if mt := os.get_env("NUVIA_EDITOR_MULTIEDIT", context.temp_allocator); mt != "" { // "A,B": select both, move A by +10 in x
			parts := strings.split(mt, ",", context.temp_allocator)
			a, b := engine.node_get(scene_root(), parts[0]), engine.node_get(scene_root(), parts[1])
			if a != nil && b != nil {
				clear(&sel_multi); append(&sel_multi, a, b); ed.selected = a
				snap := multi_snapshot(a)
				fmt.printfln("before: a=%v b=%v", a.position, b.position)
				a.position.x += 10; a.z_index = 7
				fmt.printfln("touched %d", multi_apply(a, snap))
				fmt.printfln("after: a=%v b=%v z=%d", a.position, b.position, b.z_index)
			}
		} }
		if n_frames == 8 && ed.tab == .Text { if v := os.get_env("NUVIA_EDITOR_TEXTSEL", context.temp_allocator); v != "" { tr.sel_row, tr.sel_col = strconv.parse_int(v) or_else 0, 0 } }
		if n_frames == 8 { if v := os.get_env("NUVIA_EDITOR_OUTLINE", context.temp_allocator); v != "" { if n := engine.node_get(scene_root(), v); n != nil { outline_selftest(n) } } }
		if n_frames == 5 { if v := os.get_env("NUVIA_EDITOR_VAROPEN", context.temp_allocator); v != "" { var_open[strings.clone(v)] = true } } // self-test: show the language versions of this file
		if n_frames == 5 && os.get_env("NUVIA_EDITOR_UNDOTEST", context.temp_allocator) != "" { // self-test: 3 edits, undo x3, redo x3 must give back the same texts
			texts: [4]string
			texts[0] = engine.scene_to_string(scene_root())
			if ed.selected.kind == .Node && len(ed.selected.children) > 0 { ed.selected = ed.selected.children[0] } // one that can move
			for i in 1 ..= 3 {
				if engine.is_3d(ed.selected) { ed.selected.pos3.x += f32(i) } else { ed.selected.position.x += f32(i) }
				mark_changed(true); commit_if_idle_now()
				texts[i] = engine.scene_to_string(scene_root())
			}
			ok := texts[0] != texts[3]
			same :: proc(want: string, what: string, i: int) -> bool {
				got := engine.scene_to_string(scene_root(), context.temp_allocator)
				if got != want { fmt.printfln("%s to %d gives\n%s\nand not\n%s", what, i, got, want) }
				return got == want
			}
			for i := 2; i >= 0; i -= 1 { do_undo(); ok &&= same(texts[i], "undo", i) }
			for i in 1 ..= 3 { do_redo(); ok &&= same(texts[i], "redo", i) }
			fmt.println("UNDOTEST", ok ? "OK" : "FAILED", "undo", len(ed.undo), "redo", len(ed.redo))
		}
		if n_frames == 5 { if pv := os.get_env("NUVIA_EDITOR_PLAYDBG", context.temp_allocator); pv != "" { // self-test "script.ks:line": breakpoint there, open it and Play
			parts := strings.split(pv, ":", context.temp_allocator)
			if len(parts) == 2 {
				open_script(parts[0]); dbg_set(strings.clone(parts[0]), (strconv.parse_int(parts[1]) or_else 1) - 1, true); dbg_save_breaks(); play(main = true)
			}
		} }
		if n_frames == 5 { if sq := os.get_env("NUVIA_EDITOR_SEARCH", context.temp_allocator); sq != "" { search_open(sq) } }
		if n_frames == 5 && os.get_env("NUVIA_EDITOR_NODEMENU", context.temp_allocator) != "" { ed.open_node_menu = true }
		if switch_list != nil && n_frames > 5 { ed.test_click = switch_list[n_frames % len(switch_list)] }
		frame()
		n_frames += 1
		if shot != "" && n_frames == shot_frames { save_shot(shot); ed.quit = true }
	}
	if ed.playing { stop_play() }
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
	ed.status = fmt.aprintf(T(format), ..args)
	log_event(strings.has_prefix(ed.status, "ERROR") || strings.has_prefix(ed.status, "cannot") ? .Error : .Info, "%s", ed.status)
	ed.status_until = SDL.GetTicks64() + 4000
}

// ---------------- frame ----------------

frame :: proc() {
	ctx := &ed.ui.ctx
	w, h: i32
	window_size(&w, &h)

	mx, my: i32
	mouse_state(&mx, &my)
	over_vp := point_in(ed.viewport, mx, my) && ctx.hover_root == nil

	script_tab := ed.tab == .Script && ed.doc != nil
	e: SDL.Event
	for SDL.PollEvent(&e) {
		#partial switch e.type {
		case .MOUSEBUTTONDOWN:
			ed.click_alt, ed.click_ctrl, ed.click_shift = ed.alt_down, ed.ctrl_down, ed.shift_down
			if e.button.button == SDL.BUTTON_RIGHT { ed.rclick, ed.rclick_pos = true, {e.button.x, e.button.y} } // fast clicks never show in the polled state
		case .QUIT: request_quit()
		case .CONTROLLERDEVICEADDED: engine.pad_added(e.cdevice.which)
		case .CONTROLLERDEVICEREMOVED: engine.pad_removed(e.cdevice.which)
		case .MOUSEWHEEL:
			if over_vp {
				if script_tab && SDL.GetModState() & {.LCTRL, .RCTRL} != {} { code_zoom(e.wheel.y > 0 ? 1 : -1) } else if script_tab { code_scroll(ed.doc, e.wheel.y) } else if ed.tab == .Scene && ed.is3d { ed.cam3_dist = clamp(ed.cam3_dist * (e.wheel.y > 0 ? 0.88 : 1.14), 0.5, 200); ed.cam3_moving_until = SDL.GetTicks64() + 250 } else if ed.tab == .Scene { zoom_at(Vec2{f32(mx), f32(my)}, e.wheel.y > 0 ? 1.15 : 1 / 1.15) }
			}
		case .KEYDOWN, .KEYUP, .TEXTINPUT:
			if e.type != .TEXTINPUT {
				#partial switch e.key.keysym.sym {
				case .LALT, .RALT: ed.alt_down = e.type == .KEYDOWN
				case .LCTRL, .RCTRL: ed.ctrl_down = e.type == .KEYDOWN
				case .LSHIFT, .RSHIFT: ed.shift_down = e.type == .KEYDOWN
				}
			}
			if e.type == .KEYDOWN && (.LCTRL in e.key.keysym.mod || .RCTRL in e.key.keysym.mod) { // UI zoom works everywhere
				#partial switch e.key.keysym.sym {
				case .EQUALS, .PLUS, .KP_PLUS: ui_zoom_step(1); continue
				case .MINUS, .KP_MINUS: ui_zoom_step(-1); continue
				case .NUM0, .KP_0: ui_set_want(1); continue
				}
			}
			if e.type == .KEYDOWN && e.key.keysym.sym == .P && (.LCTRL in e.key.keysym.mod || .RCTRL in e.key.keysym.mod) && ed.tab != .Text { // global search works everywhere
				search_open((.LSHIFT in e.key.keysym.mod || .RSHIFT in e.key.keysym.mod) ? ">" : "")
				continue
			}
			if e.type == .KEYDOWN && e.key.keysym.sym == .F && (.LCTRL in e.key.keysym.mod || .RCTRL in e.key.keysym.mod) && (.LSHIFT in e.key.keysym.mod || .RSHIFT in e.key.keysym.mod) && ed.tab != .Text { // Ctrl+Shift+F: text in all files
				search_open("#")
				continue
			}
			if script_tab && ed.code_focus { // the code editor owns the keyboard
				#partial switch e.type {
				case .KEYDOWN:
					if e.key.keysym.sym == .F5 { play() } else if !dbg_key(e.key.keysym.sym, .LSHIFT in e.key.keysym.mod || .RSHIFT in e.key.keysym.mod) { doc_key(ed.doc, &e) }
				case .TEXTINPUT:
					doc_text_input(ed.doc, string(cstring(&e.text.text[0])))
				}
				continue
			}
			if e.type == .KEYDOWN { shortcut(&e) }
		}
		if layout_event(&e, w, h) { continue }
		ui_event(&ed.ui, &e, over_vp)
	}
	swap_tree_rects()
	if ed.tab != .Script { ed.code_focus = false }
	SDL.SetWindowTitle(engine.g.window, fmt.ctprintf("Nuvia Editor - %s - %s%s", engine.g.project.name, ed.scene_path, ed.dirty ? "*" : ""))

	mn.claimed = false
	poll_play()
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
	dbg_poll()
	commit_if_idle()

	SDL.SetRenderDrawColor(engine.g.renderer, 30, 30, 36, 255)
	SDL.RenderClear(engine.g.renderer)
	if ed.tab == .Scene && ed.is3d { draw_viewport3d() } else if ed.tab == .Scene { draw_viewport() } else if ed.tab == .Script { draw_code() } else { fill_rect(engine.g.renderer, ed.viewport.x, ed.viewport.y, ed.viewport.w, ed.viewport.h, C_BG_DEEP) }
	if ed.tab == .Scene { draw_marquee() }
	draw_crumbs()
	ui_render(&ed.ui)
	layout_draw(w, h)
	ui_tip_end(&ed.ui, w, h)
	draw_drag_chip(&ed.ui)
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

shortcut :: proc(e: ^SDL.Event) {
	ctx := &ed.ui.ctx
	mod := e.key.keysym.mod
	ctrl := .LCTRL in mod || .RCTRL in mod
	shift := .LSHIFT in mod || .RSHIFT in mod
	if search_key(e.key.keysym.sym) { return }
	if picker_key(e.key.keysym.sym) { return }
	typing := ctx.focus_id != 0 || ed.tab == .Text // the Languages tab has no node shortcuts
	#partial switch e.key.keysym.sym {
	case .S: if ctrl { save_current() }
	case .Z: if ctrl && !typing { if shift { do_redo() } else { do_undo() } }
	case .Y: if ctrl && !typing { do_redo() }
	case .D: if ctrl && !typing { duplicate_selected() }
	case .C: if ctrl && !typing && ed.tab == .Scene { copy_nodes() }
	case .X: if ctrl && !typing && ed.tab == .Scene { cut_nodes() }
	case .V: if ctrl && !typing && ed.tab == .Scene { paste_nodes() }
	case .A: if ctrl && !typing && ed.tab == .Scene { pick_open() }
	case .F2: if !typing && ed.selected != nil && ed.tab == .Scene { open_name_dialog(.Rename_Node, n = ed.selected, initial = ed.selected.name) }
	case .DELETE: if !typing { delete_selected() }
	case .F5: play(main = true)
	case .F8, .F9, .F10, .F11: dbg_key(e.key.keysym.sym, shift)
	case .F6: play()
	case .F: if !typing { fit_selection() }
	case .Q: if !typing { ed.tool = .Hand }
	case .W: if !typing { ed.tool = .Move }
	case .E: if !typing { ed.tool = .Rotate }
	case .R: if !typing { ed.tool = .Scale }
	case .B: if !typing { ed.tool = .Paint }
	case .LEFT, .RIGHT, .UP, .DOWN:
		n := ed.selected
		if !typing && n != nil && engine.is_2d(n) {
			step: f32 = SNAP_VALUES[ed.snap_idx] > 0 ? SNAP_VALUES[ed.snap_idx] * (shift ? 4 : 1) : (shift ? 10 : 1)
			d := Vec2{}
			#partial switch e.key.keysym.sym {
			case .LEFT:  d.x = -step
			case .RIGHT: d.x = step
			case .UP:    d.y = -step
			case .DOWN:  d.y = step
			}
			n.position += d
			mark_changed()
		}
	}
}

// ---------------- scene lifecycle ----------------

scene_root :: proc() -> ^Node {
	g := engine.g
	if len(g.root.children) == 0 { return nil }
	return g.root.children[0]
}

open_scene :: proc(path: string) -> bool {
	g := engine.g
	scene, err := engine.load_scene(path)
	if err != "" { set_status("%s", err); return false }
	for len(g.root.children) > 0 { engine.node_destroy(g.root.children[0]) }
	engine.node_add_child(g.root, scene)
	ed.scene_path = strings.clone(path)
	scene_remember(path)
	ed.view3d = scene_is_3d(scene)
	ed.selected = scene
	ed.dirty = false
	ed.synced_for = nil
	undo_clear()
	delete(ed.snap_base)
	ed.snap_base = engine.scene_to_string(scene)
	ed.changed = false
	ed.cam_pos = game_center()
	ed.cam_zoom = 1
	ed.fit_pending = true
	set_status("Opened %s", path)
	return true
}

request_open :: proc(path: string) {
	if ed.dirty {
		ed.pending_open = strings.clone(path)
		// popup is opened by the toolbar code on the next frame
		return
	}
	open_scene(path)
}

request_quit :: proc() {
	save_all_docs()
	tr_save()
	if ed.dirty { ed.pending_open = "<quit>"; return }
	ed.quit = true
}

save_current :: proc() {
	save_all_docs()
	root := scene_root()
	if root == nil || ed.scene_path == "" { return }
	if engine.save_scene(root, ed.scene_path) {
		ed.dirty = false
		set_status("Saved %s", ed.scene_path)
	} else {
		set_status("ERROR: could not save %s", ed.scene_path)
	}
}

create_scene :: proc(name: string) {
	n := strings.trim_space(name)
	if n == "" { return }
	if !strings.has_suffix(n, ".nscn") { n = fmt.tprintf("%s.nscn", n) }
	full := fmt.tprintf("%s/%s", ed.project_dir, n)
	if os.exists(full) { set_status("%s already exists", n); return }
	text := "[Node2D] Main\n"
	engine.write_file(full, transmute([]byte)text)
	scan_files()
	request_open(n)
}

set_main_scene :: proc() {
	g := engine.g
	g.project.main_scene = strings.clone(ed.scene_path)
	if engine.save_project(g.project) { set_status("Main scene = %s", ed.scene_path) }
}

// ---------------- undo / redo ----------------

mark_changed :: proc(immediate := false) {
	ed.changed = true
	ed.dirty = true
	ed.last_change_ms = immediate ? 0 : SDL.GetTicks64()
}

// Called every frame: groups continuous edits (dragging, typing) into a single undo step.
commit_if_idle :: proc() {
	if !ed.changed { return }
	mouse := mouse_state(nil, nil)
	if mouse & u32(SDL.BUTTON_LMASK) != 0 { return }
	if ed.last_change_ms != 0 && SDL.GetTicks64() - ed.last_change_ms < 350 { return }
	root := scene_root()
	if root == nil { ed.changed = false; return }
	cur := engine.scene_to_string(root)
	if cur != ed.snap_base {
		if !ed.ev_specific { log_event(.Change, "Edited %s", node_label(ed.selected)) }
		ed.ev_specific = false
		undo_push(cur)
	}
	ed.changed = false
}

selection_path :: proc() -> [dynamic]int {
	path := make([dynamic]int, context.temp_allocator)
	n := ed.selected
	for n != nil && n.parent != nil && n.parent != engine.g.root {
		for c, i in n.parent.children { if c == n { inject_at(&path, 0, i) } }
		n = n.parent
	}
	return path
}

restore_scene :: proc(text: string) {
	g := engine.g
	path := selection_path()
	scene, err := engine.parse_scene(text, ed.scene_path)
	if err != "" { set_status("undo failed: %s", err); return }
	for len(g.root.children) > 0 { engine.node_destroy(g.root.children[0]) }
	engine.node_add_child(g.root, scene)
	sel := scene
	for i in path {
		if i < len(sel.children) { sel = sel.children[i] } else { break }
	}
	ed.selected = sel
	ed.synced_for = nil
	delete(ed.snap_base)
	ed.snap_base = strings.clone(text)
	ed.dirty = true
	ed.changed = false
}

UNDO_MAX :: 500

undo_clear :: proc() {
	for p in ed.undo { engine.text_patch_destroy(p) }
	for p in ed.redo { engine.text_patch_destroy(p) }
	clear(&ed.undo); clear(&ed.redo)
}

// The scene is now `cur`: remember how to go back to snap_base.
undo_push :: proc(cur: string) {
	append(&ed.undo, engine.text_patch_between(cur, ed.snap_base))
	if len(ed.undo) > UNDO_MAX { engine.text_patch_destroy(ed.undo[0]); ordered_remove(&ed.undo, 0) }
	for p in ed.redo { engine.text_patch_destroy(p) }
	clear(&ed.redo)
	delete(ed.snap_base)
	ed.snap_base = strings.clone(cur)
}

// Pops a patch from `from`, applies it to the current scene text and leaves the way back in `to`.
undo_step :: proc(from, to: ^[dynamic]engine.Text_Patch) {
	p := pop(from)
	target, ok := engine.text_patch_apply(ed.snap_base, p)
	if !ok { engine.text_patch_destroy(p); set_status("undo failed: the history does not fit"); return }
	append(to, engine.text_patch_between(target, ed.snap_base))
	engine.text_patch_destroy(p)
	restore_scene(target)
	delete(target)
}

do_undo :: proc() {
	commit_if_idle_now()
	if len(ed.undo) == 0 { return }
	undo_step(&ed.undo, &ed.redo)
	log_event(.Info, "Undo")
}

do_redo :: proc() {
	commit_if_idle_now()
	if len(ed.redo) == 0 { return }
	undo_step(&ed.redo, &ed.undo)
	log_event(.Info, "Redo")
}

commit_if_idle_now :: proc() {
	ed.last_change_ms = 0
	if ed.changed {
		root := scene_root()
		if root != nil {
			cur := engine.scene_to_string(root)
			if cur != ed.snap_base { undo_push(cur) }
		}
		ed.changed = false
	}
}

// ---------------- node operations ----------------

add_node :: proc(kind: engine.Node_Kind) {
	parent := ed.selected
	if parent == nil { parent = scene_root() }
	if parent == nil { return }
	n := engine.node_new(kind)
	engine.node_unique_name(parent, n)
	engine.node_add_child(parent, n)
	ed.selected = n
	log_event(.Add, "Added %s under '%s'", node_label(n), parent.name)
	mark_changed(true)
}

delete_selected :: proc() {
	list := sel_top_level() // the scene root cannot be deleted
	if len(list) == 0 { return }
	parent := list[0].parent
	for n in list {
		log_event(.Remove, "Deleted %s", node_label(n))
		engine.node_destroy(n)
	}
	clear(&sel_multi)
	ed.selected = parent
	mark_changed(true)
}

duplicate_selected :: proc() {
	list := sel_top_level()
	if len(list) == 0 { return }
	clear(&sel_multi)
	for n in list {
		copy_node, err := engine.parse_scene(engine.node_to_string(n), ed.scene_path)
		if err != "" { set_status("%s", err); return }
		engine.node_add_child(n.parent, copy_node)
		ed.selected = copy_node
		if len(list) > 1 { append(&sel_multi, copy_node) }
		log_event(.Add, "Duplicated %s", node_label(n))
	}
	mark_changed(true)
}

move_child_to :: proc(parent, n: ^Node, idx: int) {
	cur := -1
	for c, i in parent.children { if c == n { cur = i } }
	if cur < 0 { return }
	ordered_remove(&parent.children, cur)
	inject_at(&parent.children, clamp(idx, 0, len(parent.children)), n)
}

reorder_selected :: proc(delta: int) {
	n := ed.selected
	if n == nil || n.parent == nil || n.parent == engine.g.root { return }
	for c, i in n.parent.children {
		if c == n { move_child_to(n.parent, n, i + delta); break }
	}
	log_event(.Move, "Reordered %s", node_label(n))
	mark_changed(true)
}

indent_selected :: proc() { // become a child of the previous sibling
	n := ed.selected
	if n == nil || n.parent == nil || n.parent == engine.g.root { return }
	for c, i in n.parent.children {
		if c == n && i > 0 {
			prev := n.parent.children[i - 1]
			engine.node_add_child(prev, n)
			log_event(.Move, "%s is now a child of '%s'", node_label(n), prev.name)
			mark_changed(true)
			break
		}
	}
}

outdent_selected :: proc() { // become a sibling of the parent, right after it
	n := ed.selected
	if n == nil || n.parent == nil || n.parent == engine.g.root { return }
	parent := n.parent
	grand := parent.parent
	if grand == nil || grand == engine.g.root { return }
	idx := 0
	for c, i in grand.children { if c == parent { idx = i } }
	engine.node_add_child(grand, n)
	move_child_to(grand, n, idx + 1)
	log_event(.Move, "%s moved out of '%s'", node_label(n), parent.name)
	mark_changed(true)
}

// ---------------- files ----------------

scan_files :: proc() {
	clear(&ed.files)
	clear(&ed.empty_dirs)
	walk :: proc(dir, root: string) {
		infos, err := os.read_all_directory_by_path(dir, context.temp_allocator)
		if err != nil { return }
		for info in infos {
			if strings.has_prefix(info.name, ".") || info.name == "export" || info.name == "build" { continue }
			full, _ := filepath.join({dir, info.name}, context.temp_allocator)
			if info.type == .Directory {
				walk(full, root)
				if sub, serr := os.read_all_directory_by_path(full, context.temp_allocator); serr == nil && len(sub) == 0 {
					append(&ed.empty_dirs, strings.concatenate({strings.trim_prefix(engine.normalize_path(full[len(root):]), "/"), "/"}))
				}
				continue
			}
			rel := strings.trim_prefix(engine.normalize_path(full[len(root):]), "/")
			append(&ed.files, strings.clone(rel))
		}
	}
	walk(ed.project_dir, ed.project_dir)
}

open_external :: proc(rel_path: string) {
	full := fmt.tprintf("%s/%s", ed.project_dir, rel_path)
	when ODIN_OS == .Windows {
		cmd := []string{"cmd", "/c", "start", "", full}
	} else when ODIN_OS == .Darwin {
		cmd := []string{"open", full}
	} else {
		cmd := []string{"xdg-open", full}
	}
	p, err := os.process_start(os.Process_Desc{command = cmd})
	if err == nil { _, _ = os.process_wait(p, 0) } else { set_status("cannot open %s", rel_path) }
}

// ---------------- play ----------------

// Runs the game. `scene` = a scene file to start from; main = the project's main scene; neither = the open scene.
play :: proc(scene := "", main := false) {
	if ed.playing { return }
	save_current()
	target := scene != "" ? scene : ed.scene_path
	// the handle must be inheritable so the child process can write its stdout/stderr into it
	f, ferr := os.open(ed.log_path, {.Write, .Create, .Trunc, .Inheritable}, os.Permissions_Default)
	if ferr != nil { set_status("cannot create log file"); return }
	desc := os.Process_Desc{
		command = main ? []string{ed.exe_path, "run", ed.project_dir, "--control", ed.control_path} : []string{ed.exe_path, "run", ed.project_dir, "--scene", target, "--control", ed.control_path},
		stdout = f,
		stderr = f,
	}
	p, err := os.process_start(desc)
	if err != nil { os.close(f); set_status("cannot start the game"); return }
	ed.proc_ = p
	ed.log_file = f
	ed.playing = true
	ed.paused = false
	live_clear()
	dbg_reset()
	dbg_save_breaks()
	engine.remove_file(fmt.tprintf("%s/.nuvia/live_cmd", ed.project_dir))
	write_control("run")
	delete(ed.log_text)
	ed.log_text = ""
	set_status("Playing %s", main ? engine.g.project.main_scene : target)
}

stop_play :: proc() {
	if !ed.playing { return }
	log_event(.Info, "Game stopped")
	_ = os.process_kill(ed.proc_)
	_, _ = os.process_wait(ed.proc_)
	finish_play()
}

write_control :: proc(word: string) { engine.write_file(ed.control_path, transmute([]byte)word) }

toggle_pause :: proc() {
	if !ed.playing { return }
	ed.paused = !ed.paused
	write_control(ed.paused ? "pause" : "run")
	set_status(ed.paused ? "Game paused" : "Game resumed")
}

// Runs `nuvia export <platform>` for the open project and shows the result in the console.
export_platform :: proc(platform: string) {
	save_current()
	out := fmt.tprintf("%s/.nuvia/export.log", ed.project_dir)
	f, ferr := os.open(out, {.Write, .Create, .Trunc, .Inheritable}, os.Permissions_Default)
	if ferr != nil { set_status("cannot create export log"); return }
	desc := os.Process_Desc{command = []string{ed.exe_path, "export", platform, ed.project_dir}, stdout = f, stderr = f}
	p, err := os.process_start(desc)
	if err != nil { os.close(f); set_status("cannot start the exporter"); return }
	state, _ := os.process_wait(p)
	os.close(f)
	data, _ := engine.read_file(out, context.temp_allocator)
	delete(ed.log_text)
	ed.log_text = strings.clone(string(data))
	ed.log_scroll = true
	ed.console_tab = 0
	set_status(state.exit_code == 0 ? "Exported for %s (see Output)" : "Export for %s FAILED (see Output)", platform)
}

finish_play :: proc() {
	ed.playing = false
	ed.paused = false
	dbg_reset()
	if ed.log_file != nil { os.close(ed.log_file); ed.log_file = nil }
	read_log()
	ed.log_text = strings.concatenate({ed.log_text, "\n-- game finished --\n"})
	ed.log_scroll = true
}

poll_play :: proc() {
	if !ed.playing { return }
	now := SDL.GetTicks64()
	if now - ed.log_stamp > 250 { ed.log_stamp = now; read_log() }
	state, err := os.process_wait(ed.proc_, 0)
	if err == nil && state.exited { finish_play() }
}

read_log :: proc() {
	data, ok := engine.read_file(ed.log_path, context.temp_allocator)
	if !ok { return }
	text := string(data)
	if len(text) > 64 * 1024 { text = text[len(text) - 64 * 1024:] } // keep the tail
	if text == ed.log_text { return }
	delete(ed.log_text)
	ed.log_text = strings.clone(text)
	ed.log_scroll = true
}

// ---------------- scripts / tree DnD helpers ----------------

open_script :: proc(path: string) {
	if path == "" { return }
	if d := find_doc(path); d != nil { switch_doc(d); return }
	d := doc_open(path)
	if d == nil { return }
	append(&ed.docs, d)
	switch_doc(d)
}

swap_tree_rects :: proc() {
	ed.tree_rects, ed.tree_rects_prev = ed.tree_rects_prev, ed.tree_rects
	clear(&ed.tree_rects)
	swap_prop_rects()
}

is_descendant :: proc(n, ancestor: ^Node) -> bool {
	for p := n; p != nil; p = p.parent { if p == ancestor { return true } }
	return false
}

drop_target :: proc(mx, my: i32) -> (target: ^Node, where_: Drop_Where, r: mu.Rect, ok: bool) {
	for tr in ed.tree_rects_prev {
		if !point_in(tr.r, mx, my) { continue }
		if is_descendant(tr.node, ed.dnd_node) { return }
		frac := f32(my - tr.r.y) / f32(max(tr.r.h, 1))
		is_root := tr.node.parent == engine.g.root
		switch {
		case !is_root && frac < 0.25: where_ = .Before
		case !is_root && frac > 0.75: where_ = .After
		case: where_ = .Inside
		}
		return tr.node, where_, tr.r, true
	}
	return
}

perform_drop :: proc(n, target: ^Node, where_: Drop_Where) {
	log_event(.Move, "Dragged %s %s %s", node_label(n), where_ == .Inside ? T("into") : (where_ == .Before ? T("before") : T("after")), node_label(target))
	engine.node_remove_child(n.parent, n)
	switch where_ {
	case .Inside:
		engine.node_add_child(target, n)
	case .Before, .After:
		p := target.parent
		engine.node_add_child(p, n)
		idx := 0
		for c, i in p.children { if c == target { idx = i } }
		move_child_to(p, n, where_ == .Before ? idx : idx + 1)
	}
	ed.selected = n
	mark_changed(true)
}

// Drag a row onto another to reparent/reorder. Runs inside the Scene window (draws the drop indicator).
tree_dnd :: proc(ctx: ^mu.Context) {
	@(static) prev_left: bool
	mx, my: i32
	buttons := mouse_state(&mx, &my)
	left := buttons & u32(SDL.BUTTON_LMASK) != 0
	root := scene_root()

	if left && !prev_left && ed.dnd_node == nil {
		for tr in ed.tree_rects_prev {
			if tr.node != root && point_in(tr.r, mx, my) { ed.dnd_node = tr.node; ed.dnd_start = {mx, my}; ed.dnd_active = false }
		}
	}
	if ed.dnd_node != nil {
		if left {
			dx, dy := mx - ed.dnd_start.x, my - ed.dnd_start.y
			if dx * dx + dy * dy > 36 { ed.dnd_active = true }
			if ed.dnd_active {
				col := mu.Color{255, 200, 80, 255}
				if t, w, r, ok := drop_target(mx, my); ok && t != nil {
					switch w {
					case .Before: mu.draw_rect(ctx, {r.x, r.y - 1, r.w, 2}, col)
					case .After:  mu.draw_rect(ctx, {r.x, r.y + r.h - 1, r.w, 2}, col)
					case .Inside:
						mu.draw_rect(ctx, {r.x, r.y, r.w, 2}, col)
						mu.draw_rect(ctx, {r.x, r.y + r.h - 2, r.w, 2}, col)
						mu.draw_rect(ctx, {r.x, r.y, 2, r.h}, col)
						mu.draw_rect(ctx, {r.x + r.w - 2, r.y, 2, r.h}, col)
					}
				}
				mu.draw_text(ctx, ctx.style.font, ed.dnd_node.name, {mx + 12, my - 8}, {255, 255, 255, 255})
				if ed.tab == .Script && ed.doc != nil && point_in(code_rect(), mx, my) {
					mu.draw_text(ctx, ctx.style.font, T("Drop: $path   (Ctrl: @ready var   Ctrl+Shift: @export var)"), {mx + 12, my + 12}, {255, 220, 120, 255})
				}
			}
		} else {
			if ed.dnd_active && ed.tab == .Script && ed.doc != nil && point_in(code_rect(), mx, my) {
				mods := SDL.GetModState()
				script_drop_node(ed.dnd_node, mx, my, mods & {.LCTRL, .RCTRL} != {} || ed.ctrl_down, mods & {.LSHIFT, .RSHIFT} != {} || ed.shift_down)
			} else if ed.dnd_active {
				if t, w, _, ok := drop_target(mx, my); ok && t != nil { perform_drop(ed.dnd_node, t, w) }
			}
			ed.dnd_node = nil
			ed.dnd_active = false
		}
	}
	prev_left = left
}

// File > Projects: opens the welcome screen in a new editor process and closes this one (asks about unsaved changes).
close_to_welcome :: proc() {
	save_all_docs()
	if spawn_editor(ed.exe_path, "") { request_quit() }
}
