package editor

import "core:fmt"
import "core:strings"
import mu "vendor:microui"
import "../engine"

// The menus of the right button (a node, a file, the code), and the dialogs: the one that asks for a name, the one that asks whether
// to go on and the one to export for Google Play (shop.odin).

Ctx_Kind :: enum { None, Node, File, Folder, Files_Blank, Script, Text, Language }

Dlg_Op :: enum { None, New_Folder, New_Script, New_Scene, Scene_From, Save_Branch, Rename_File, Rename_Node, Rename_Name, Attach_Script, New_Lang, New_Text, New_Language, Language_Name }

Dlg_Info :: struct { title, hint, ext: string }

@(private = "file", rodata)
DIALOGS := [Dlg_Op]Dlg_Info{
	.None          = {},
	.New_Folder    = {"New folder", "Folder name", ""},
	.New_Script    = {"New script", "Script name (.ks is added)", ".ks"},
	.New_Scene     = {"New scene", "Scene name (.nscn is added)", ".nscn"},
	.Scene_From    = {"New scene based on this one", "Scene name (.nscn is added)", ".nscn"},
	.Save_Branch   = {"Save as a scene", "Scene name (.nscn is added)", ".nscn"},
	.Rename_File   = {"Rename", "New name", ""},
	.Rename_Node   = {"Rename node", "Node name", ""},
	.Rename_Name   = {"Rename it everywhere", "New name", ""},
	.Attach_Script = {"New script for this node", "Script name (.ks is added)", ".ks"},
	.New_Lang      = {"New language file", "File name (.nlf is added)", ".nlf"},
	.New_Text      = {"New text", "Its key: menu.start, or what it says", ""},
	.New_Language  = {"New language", "Its code: es, pt-BR, zh-TW...", ""},
	.Language_Name = {"Name of the language", "As those who speak it write it", ""},
}

Question :: enum { None, Delete, Delete_Used, Unsaved, Not_Saved, Delete_Project, Replace, Rename }

// Enter gives the first answer, and Esc the last one.
@(private = "file", rodata)
QUESTIONS := [Question]struct { title: string, answers: []string }{
	.None    = {},
	.Delete  = {"Delete", {"Delete", "Cancel"}},
	.Delete_Used = {"Delete", {"Delete", "Who uses it", "Cancel"}},
	.Unsaved = {"Unsaved changes", {"Save", "Discard", "Cancel"}},
	.Not_Saved = {"Not saved", {"Bring it back", "Throw it away", "Later"}},
	.Delete_Project = {"Delete", {"Delete", "Cancel"}},
	.Replace = {"Replace", {"Replace", "Keep both", "Cancel"}},
	.Rename = {"Rename it everywhere", {"Only those", "All of them", "See them", "Cancel"}},
}

Menus :: struct {
	// the menu
	kind:    Ctx_Kind,
	want:    bool, // a row asked the toolbar to open it
	claimed: bool, // a row already took the right click of this frame
	node:    ^Node,
	path:    string, // the file or the folder; the key of a text, the code of a language
	// the dialog of a name
	dlg_op:    Dlg_Op,
	dlg_dir:   string, // where the new thing goes
	dlg_path:  string, // the file it is about
	dlg_node:  ^Node,
	dlg_focus: bool,
	dlg_bad:   bool,   // what was written cannot be: the status says why
	dlg_buf:   [256]u8, dlg_len: int,
	// the question
	ask:      Question,
	ask_text: string,
	ask_path: string, // the file it is about; in .Unsaved, the scene that is going to be opened ("" = the editor is closing); in .Not_Saved, the one of keep.odin
}

mn: Menus

// ---------------- the right button ----------------

right_clicked :: proc(ctx: ^mu.Context, id: mu.Id) -> bool { return ctx.hover_id == id && .RIGHT in ctx.mouse_pressed_bits }

open_ctx :: proc(kind: Ctx_Kind, n: ^Node, path: string) {
	mn.kind, mn.node, mn.want, mn.claimed = kind, n, true, true
	engine.set_text(&mn.path, path)
	if n != nil { ed.selected = n }
}

// On the empty part of a panel, when no row took it.
blank_right_click :: proc(ctx: ^mu.Context, kind: Ctx_Kind, body: mu.Rect) {
	cnt := mu.get_current_container(ctx)
	if mn.claimed || ctx.hover_root != cnt || .RIGHT not_in ctx.mouse_pressed_bits { return }
	if point_in(body, ctx.mouse_pos.x, ctx.mouse_pos.y) { open_ctx(kind, nil, "") }
}

// ---------------- dialogs ----------------

open_name_dialog :: proc(op: Dlg_Op, dir := "", path := "", n: ^Node = nil, initial := "") {
	mn.dlg_op, mn.dlg_node, mn.dlg_focus, mn.dlg_bad = op, n, true, false
	engine.set_text(&mn.dlg_dir, dir)
	engine.set_text(&mn.dlg_path, path)
	set_buf(mn.dlg_buf[:], &mn.dlg_len, initial)
}

ask :: proc(q: Question, text: string, path := "") {
	engine.set_text(&mn.ask_text, text)
	engine.set_text(&mn.ask_path, path)
	mn.ask = q
}

@(private = "file")
answered :: proc(q: Question, answer: int) {
	if answer == len(QUESTIONS[q].answers) - 1 { ed.to_list = false; return }
	switch q {
	case .Delete: delete_path(mn.ask_path)
	case .Delete_Used: if answer == 0 { delete_path(mn.ask_path) } else { uses_open(mn.ask_path, !file_there(mn.ask_path)) }
	case .Delete_Project: project_throw_away(strings.clone(mn.ask_path, context.temp_allocator))
	case .Replace: bring_now(both = answer == 1)
	case .Rename: rename_answered(answer)
	case .Not_Saved:
		name := strings.clone(mn.ask_path, context.temp_allocator)
		if answer == 0 { unsaved_bring(name) } else { engine.remove_file(own_file(name)) }
	case .Unsaved:
		if answer == 0 && !save_all() { return } // it is not lost because it could not be saved
		if mn.ask_path == "" { ed.quit = true; return }
		ed.dirty = false
		request_open(mn.ask_path, strings.clone(ed.want_node, context.temp_allocator))
	case .None:
	}
}

// One of these is open: the keyboard is only for it.
dialog_is_open :: proc() -> bool { return mn.dlg_op != .None || mn.ask != .None || shop_is_open() }

dialogs :: proc(ctx: ^mu.Context, w, h: i32) {
	@(static) was: bool
	on := dialog_is_open()
	opened := on && !was
	was = on
	// a dark layer behind it, so it cannot be missed
	dim := mu.get_container(ctx, "ModalDim")
	dim.open = b32(on)
	dim.rect = {0, 0, w, h}
	if opened { mu.bring_to_front(ctx, dim) }
	if mu.begin_window(ctx, "ModalDim", dim.rect, {.NO_FRAME, .NO_TITLE, .NO_SCROLL, .NO_RESIZE}) {
		mu.draw_rect(ctx, dim.rect, {0, 0, 0, 120})
		mu.end_window(ctx)
	}
	front: ^mu.Container
	switch {
	case mn.dlg_op != .None: front = name_dialog(ctx, w, opened)
	case mn.ask != .None:    front = question_dialog(ctx, w, opened)
	case shop_is_open():     front = shop_dialog(ctx, w, opened)
	}
	if front != nil && ctx.next_hover_root == dim { ctx.next_hover_root = front } // a click on the dark layer does not put it in front
	node_picker(ctx, w, h)
}

@(private = "file")
name_dialog :: proc(ctx: ^mu.Context, w: i32, opened: bool) -> (cnt: ^mu.Container) {
	info := DIALOGS[mn.dlg_op]
	title := T(info.title)
	cnt = mu.get_container(ctx, title)
	if cnt.rect.w == 0 || mn.dlg_focus || opened { cnt.rect = {(w - wide(380)) / 2, 150, wide(380), tall(136, 4)}; cnt.open = true; mu.bring_to_front(ctx, cnt) }
	if mu.begin_window(ctx, title, cnt.rect, {.NO_RESIZE, .NO_SCROLL}) {
		mu_row(ctx, {-1}, 22)
		r := mu.layout_next(ctx)
		mu.push_clip_rect(ctx, r)
		mu.draw_text(ctx, ctx.style.font, mn.dlg_bad ? ed.status : T(info.hint), {r.x + 4, r.y + 2}, mu_col(mn.dlg_bad ? C_WARN : C_TEXT))
		mu.pop_clip_rect(ctx)
		mu_row(ctx, {-1}, 28)
		if mn.dlg_focus && ctx.mouse_pressed_bits == {} { mu.set_focus(ctx, mu.get_id(ctx, uintptr(raw_data(mn.dlg_buf[:])))); mn.dlg_focus = false } // not in the frame of the click: it would lose it at once
		res := tbox(ctx, mn.dlg_buf[:], &mn.dlg_len)
		if .CHANGE in res { mn.dlg_bad = false }
		mu_row(ctx, {110, 110, -1}, 28)
		done := .SUBMIT in mu.button(ctx, T("OK")) || .SUBMIT in res
		if .SUBMIT in mu.button(ctx, T("Cancel")) { cnt.open = false }
		mu.draw_box(ctx, cnt.rect, mu_col(C_ACCENT))
		if done { if dialog_apply(string(mn.dlg_buf[:mn.dlg_len])) { cnt.open = false } else { mn.dlg_bad, mn.dlg_focus = true, true } }
		mu.end_window(ctx)
	}
	if !cnt.open { mn.dlg_op = .None }
	return
}

@(private = "file")
question_dialog :: proc(ctx: ^mu.Context, w: i32, opened: bool) -> (cnt: ^mu.Container) {
	q := mn.ask
	title := T(QUESTIONS[q].title)
	width := max(wide(440), buttons_wide(ctx, QUESTIONS[q].answers) + 2 * ctx.style.padding)
	lines := wrap_text(&ed.ui, .Sans, mn.ask_text, width - 30)
	cnt = mu.get_container(ctx, title)
	if cnt.rect.w == 0 || !cnt.open || opened {
		cnt.rect = {(w - width) / 2, 150, width, tall(92, 2) + i32(len(lines)) * tall(22)}
		cnt.open = true
		mu.bring_to_front(ctx, cnt)
	}
	answer := -1
	if mu.begin_window(ctx, title, cnt.rect, {.NO_RESIZE, .NO_SCROLL}) {
		for line in lines {
			mu_row(ctx, {-1}, 18)
			r := mu.layout_next(ctx)
			mu.draw_text(ctx, ctx.style.font, line, {r.x + 4, r.y}, mu_col(C_TEXT))
		}
		mu_row(ctx, {-1}, 4)
		mu.layout_next(ctx)
		answer = buttons(ctx, QUESTIONS[q].answers)
		if .RETURN in ctx.key_pressed_bits { answer = 0 }
		mu.draw_box(ctx, cnt.rect, mu_col(C_ACCENT))
		mu.end_window(ctx)
	}
	if !cnt.open { answer = len(QUESTIONS[q].answers) - 1 }
	if answer < 0 { return }
	cnt.open = false
	mn.ask = .None
	answered(q, answer)
	return
}

// Esc: closes the dialog or the window that is in front. false = there was none.
dialog_close :: proc() -> bool {
	ctx := &ed.ui.ctx
	switch {
	case mn.dlg_op != .None: mu.get_container(ctx, T(DIALOGS[mn.dlg_op].title)).open = false; mn.dlg_op = .None
	case mn.ask != .None: mu.get_container(ctx, T(QUESTIONS[mn.ask].title)).open = false; mn.ask = .None; ed.to_list = false
	case shop_is_open(): mu.get_container(ctx, T("Export for Google Play")).open = false; shop_shut()
	case pk.mode != .None: pick_close()
	case cp.open: cp.open = false
	case ed.settings.open: settings_close()
	case prefs_shown: prefs_close()
	case share_is_open(): share_close()
	case check_is_open(): check_close()
	case: return false
	}
	mu.set_focus(ctx, 0)
	return true
}

// Does what the dialog was opened for. false = it cannot be with that name, and the status says why.
@(private = "file")
dialog_apply :: proc(text: string) -> bool {
	n := mn.dlg_node
	switch mn.dlg_op {
	case .New_Folder:  return make_folder(mn.dlg_dir, text)
	case .New_Script:
		rel := make_script(mn.dlg_dir, text) or_return
		open_script(rel)
	case .New_Scene:   return create_scene(mn.dlg_dir, text)
	case .Scene_From:  return create_scene(mn.dlg_dir, text, mn.dlg_path)
	case .Save_Branch: return n == nil || save_as_scene(n, mn.dlg_dir, text)
	case .Rename_File: return rename_path(mn.dlg_path, text)
	case .New_Lang:    return texts_new_file(text)
	case .New_Text:    return tr.table == nil || texts_add(text)
	case .New_Language: return tr.table == nil || texts_add_language(text)
	case .Language_Name: if tr.table != nil { texts_name_language(mn.dlg_path, text) }
	case .Rename_Node: return n == nil || rename_node(n, text)
	case .Rename_Name: return rename_to(text)
	case .Attach_Script:
		if n == nil { return true }
		rel := make_script(mn.dlg_dir, text, engine.NODE_KIND_NAMES[n.kind]) or_return
		give_file(n, "script", rel)
		open_script(rel)
	case .None:
	}
	return true
}

// ---------------- the menu (the toolbar builds it, so its ids are always the same) ----------------

ctx_menu_popup :: proc(ctx: ^mu.Context) {
	if mn.want { mn.want = false; menu_open(ctx, "menu_ctx") }
	if !menu_begin(ctx, "menu_ctx", 260) { return }
	switch mn.kind {
	case .Node:                 node_menu(ctx)
	case .File:                 file_menu(ctx)
	case .Script:               code_menu(ctx)
	case .Folder, .Files_Blank: folder_menu(ctx)
	case .Text:                 text_menu(ctx)
	case .Language:             language_menu(ctx)
	case .None:
	}
	menu_end(ctx)
}

@(private = "file")
node_menu :: proc(ctx: ^mu.Context) {
	n := mn.node
	if menu_item(ctx, IC_PLUS, T("Add child node..."), "Ctrl+A") { pick_open() }
	if n == nil {
		if menu_item(ctx, IC_DOWNLOAD, T("Paste"), "Ctrl+V") { paste_nodes() }
		return
	}
	loose := !is_scene_root(n) && n.from == nil // it can be moved and removed
	menu_sep(ctx)
	if menu_item(ctx, IC_RENAME, T("Rename"), "F2", n.from == nil) { ask_rename(n) }
	if menu_item(ctx, IC_COPY, T("Duplicate"), "Ctrl+D", !is_scene_root(n)) { duplicate_selected() }
	if menu_item(ctx, IC_COPY, T("Copy"), "Ctrl+C", !is_scene_root(n)) { copy_nodes() }
	if menu_item(ctx, IC_DOWNLOAD, T("Paste"), "Ctrl+V") { paste_nodes() }
	if menu_item(ctx, IC_TRASH, T("Delete node"), T("Del"), loose) { delete_selected() }
	menu_sep(ctx)
	if menu_item(ctx, IC_UP, T("Move up"), "", loose) { reorder_selected(-1) }
	if menu_item(ctx, IC_DOWN, T("Move down"), "", loose) { reorder_selected(1) }
	if menu_item(ctx, IC_INDENT, T("Make child of previous"), "", loose) { indent_selected() }
	if menu_item(ctx, IC_OUTDENT, T("Move out of parent"), "", loose) { outdent_selected() }
	menu_sep(ctx)
	if n.script_path != "" {
		if menu_item(ctx, IC_SCRIPT, fmt.tprintf(T("Open %s"), n.script_path)) { open_script(n.script_path) }
		if menu_item(ctx, IC_CLOSE_X, T("Detach script")) { give_file(n, "script", "") }
	} else if menu_item(ctx, IC_SCRIPT, T("Attach new script...")) { ask_script(n) }
	if n.scene_path != "" {
		menu_sep(ctx)
		if menu_item(ctx, IC_SCENE, fmt.tprintf(T("Open %s"), n.scene_path)) { request_open(n.scene_path) }
		if menu_item(ctx, IC_CLOSE_X, T("Detach from its scene"), "", n.from == nil) { detach_scene(n) }
	} else if loose {
		menu_sep(ctx)
		if menu_item(ctx, IC_SCENE, T("Save as a scene...")) { open_name_dialog(.Save_Branch, dir = parent_dir(ed.scene_path), n = n, initial = strings.to_lower(n.name, context.temp_allocator)) }
	}
}

@(private = "file")
file_menu :: proc(ctx: ^mu.Context) {
	p, dir := mn.path, parent_dir(mn.path)
	sort := file_sort(p)
	if sort != .Other && sort != .Sound && menu_item(ctx, IC_FILE, file_prop(ed.selected, sort) != "" && sort != .Script ? fmt.tprintf(T("Give it to '%s'"), ed.selected.name) : T("Open")) { file_clicked(p) }
	if sort == .Sound && menu_item(ctx, sound_is_on(p) ? IC_STOP : IC_PLAY, sound_is_on(p) ? T("Stop it") : T("Hear it")) { sound_click(p) }
	if sort == .Scene {
		if menu_item(ctx, IC_INSTANCE, T("Add to the open scene"), "", p != ed.scene_path) { add_scene(p) }
		if menu_item(ctx, IC_SCENE, T("New scene based on this one...")) { open_name_dialog(.Scene_From, dir = dir, path = p) }
	}
	if menu_item(ctx, IC_EXPORT, T("Open with another program")) { open_external(p) }
	if menu_item(ctx, IC_FOLDER_OPEN, T("Show in the system")) { show_in_system(p) }
	if menu_item(ctx, IC_COPY_PATH, T("Copy its path")) { clipboard_put(p); set_status("Copied: %s", p) }
	if sort != .Texts && p != "project.nuvia" && menu_item(ctx, IC_SEARCH, T("Who uses it")) { uses_open(p) } // the game takes its texts by itself
	menu_sep(ctx)
	if menu_item(ctx, IC_RENAME, T("Rename")) { open_name_dialog(.Rename_File, path = p, initial = base_name(p)) }
	if menu_item(ctx, IC_TRASH, T("Delete")) { ask_delete(p, false) }
	skip_item(ctx, p)
	menu_sep(ctx)
	if menu_item(ctx, IC_FOLDER_PLUS, T("New folder here...")) { open_name_dialog(.New_Folder, dir = dir) }
	if menu_item(ctx, IC_SCRIPT, T("New script here...")) { open_name_dialog(.New_Script, dir = dir) }
	if menu_item(ctx, IC_SCENE, T("New scene here...")) { open_name_dialog(.New_Scene, dir = dir) }
}

// In the exported game, or out of it. When it is a rule for more files that leaves it out, only the settings can say something else.
@(private = "file")
skip_item :: proc(ctx: ^mu.Context, path: string) {
	rule := engine.left_out(engine.g.project.export_skip, path)
	switch {
	case rule == "":             if menu_item(ctx, IC_MINUS, T("Leave out of the game"), "", path != "project.nuvia" && path != engine.g.project.main_scene) { file_skip(path) }
	case skips_only(rule, path): if menu_item(ctx, IC_PLUS, T("Put it in the game")) { file_skip(path) }
	case:                        menu_item(ctx, IC_MINUS, T("Out of the exported game"), rule, false)
	}
}

@(private = "file")
folder_menu :: proc(ctx: ^mu.Context) {
	p := mn.kind == .Folder ? mn.path : ""
	if menu_item(ctx, IC_FOLDER_PLUS, T("New folder...")) { open_name_dialog(.New_Folder, dir = p) }
	if menu_item(ctx, IC_SCRIPT, T("New script...")) { open_name_dialog(.New_Script, dir = p) }
	if menu_item(ctx, IC_SCENE, T("New scene...")) { open_name_dialog(.New_Scene, dir = p) }
	menu_sep(ctx)
	if p != "" {
		if menu_item(ctx, IC_RENAME, T("Rename")) { open_name_dialog(.Rename_File, path = p, initial = base_name(p)) }
		if menu_item(ctx, IC_TRASH, T("Delete folder")) { ask_delete(p, true) }
		if menu_item(ctx, IC_SEARCH, T("Who uses what it has")) { uses_open(p, true) }
		skip_item(ctx, p)
	}
	if menu_item(ctx, IC_FOLDER_OPEN, T("Show in the system")) { if p != "" { show_in_system(p) } else { open_external("") } }
	if menu_item(ctx, IC_REFRESH, T("Rescan the project's files")) { later(.Refresh) }
}

@(private = "file")
code_menu :: proc(ctx: ^mu.Context) {
	d := ed.doc
	if d == nil { return }
	sel := has_sel(d)
	if menu_item(ctx, IC_COPY, T("Cut"), "Ctrl+X", sel) { doc_copy(d, true) }
	if menu_item(ctx, IC_COPY, T("Copy"), "Ctrl+C", sel) { doc_copy(d, false) }
	if menu_item(ctx, IC_DOWNLOAD, T("Paste"), "Ctrl+V") { doc_paste(d) }
	if menu_item(ctx, IC_RECT, T("Select all"), "Ctrl+A") { choose(d, {}, doc_end(d)) }
	menu_sep(ctx)
	if menu_item(ctx, IC_EXTERNAL_LINK, T("Go to where it is declared"), "F12") { if !go_to(d, d.cy, d.cx) { set_status("There is nothing to go to here") } }
	if menu_item(ctx, IC_LINK, T("Who uses it"), "Shift+F12") { name_uses_open(d) }
	if menu_item(ctx, IC_RENAME, T("Rename it everywhere..."), "F2") { rename_open(d) }
	if menu_item(ctx, IC_SEARCH, T("Find..."), "Ctrl+F") { find_open(d, false) }
	if menu_item(ctx, IC_REFRESH, T("Find and replace..."), "Ctrl+H") { find_open(d, true) }
	if menu_item(ctx, IC_CURSOR, T("Go to line..."), "Ctrl+P :") { search_open(":") }
	menu_sep(ctx)
	if menu_item(ctx, IC_CODE, T("Comment / uncomment"), "Ctrl+/") { toggle_comment(d) }
	if menu_item(ctx, IC_COPY_PATH, T("Duplicate line"), "Ctrl+D") { duplicate_lines(d) }
	if menu_item(ctx, IC_INDENT, T("Indent"), "Ctrl+]") { indent_lines(d, false) }
	if menu_item(ctx, IC_OUTDENT, T("Unindent"), "Ctrl+[") { indent_lines(d, true) }
	menu_sep(ctx)
	if menu_item(ctx, IC_SAVE, T("Save"), "Ctrl+S", doc_dirty(d)) { doc_save(d) }
}
