package editor

// Looking for anything (Ctrl+P): the files and the nodes whose name has those letters, and the orders of the editor. The first
// letter may say where: ">" among the orders (Ctrl+Shift+P), "@" the nodes, ":" a line of the open script, and "#" the text of all
// the files (Ctrl+Shift+F).

import "core:fmt"
import "core:mem/virtual"
import "core:strconv"
import "core:strings"
import "core:unicode/utf8"
import SDL "vendor:sdl2"
import mu "vendor:microui"
import "../engine"
import "../uni"

Cmd :: enum {
	Save, Undo, Redo, Duplicate, Delete_Node, New_Node, Rename_Node, Play_Main, Play, Pause, Stop, Settings, Editor_Settings, Refresh, Quit,
	Set_Main, Zoom_In, Zoom_Out, Zoom_Reset, Find_In_Script, Show_2D, Show_3D, Tab_Script, Tab_Text,
	Export_Windows, Export_Linux, Export_Macos, Export_Android, Export_Shop, Try_Phone,
}

Cmd_Info :: struct { cmd: Cmd, label: string, keys: string, icon: mu.Icon }

COMMANDS := [?]Cmd_Info{
	{.Save, "Save", "Ctrl+S", IC_SAVE}, {.Undo, "Undo", "Ctrl+Z", IC_UNDO}, {.Redo, "Redo", "Ctrl+Y", IC_REDO},
	{.Duplicate, "Duplicate", "Ctrl+D", IC_COPY}, {.Delete_Node, "Delete node", "Del", IC_TRASH},
	{.New_Node, "New node...", "Ctrl+A", IC_PLUS}, {.Rename_Node, "Rename node", "F2", IC_RENAME},
	{.Play_Main, "Play the game from its main scene", "F5", IC_PLAY}, {.Play, "Play only the open scene", "F6", IC_INSTANCE}, {.Pause, "Pause", "", IC_PAUSE}, {.Stop, "Stop", "F8", IC_STOP},
	{.Settings, "Project settings...", "", IC_GEAR}, {.Editor_Settings, "Editor settings...", "Ctrl+,", IC_GEAR}, {.Refresh, "Rescan the project's files", "", IC_REFRESH},
	{.Set_Main, "Make this the game's first scene", "", IC_SCENE},
	{.Zoom_In, "Bigger", "Ctrl +", IC_UP}, {.Zoom_Out, "Smaller", "Ctrl -", IC_DOWN}, {.Zoom_Reset, "Reset to 100%", "Ctrl 0", IC_REFRESH},
	{.Find_In_Script, "Find in script", "Ctrl+F", IC_SEARCH}, {.Show_2D, "Show 2D view", "", IC_SCENE}, {.Show_3D, "Show 3D view", "", IC_CUBE},
	{.Tab_Script, "Script editor", "", IC_SCRIPT}, {.Tab_Text, "Languages", "", IC_GLOBE},
	{.Export_Windows, "Export Windows", "", IC_EXPORT}, {.Export_Linux, "Export Linux", "", IC_EXPORT}, {.Export_Macos, "Export macOS", "", IC_EXPORT},
	{.Export_Android, "Export Android", "", IC_EXPORT}, {.Export_Shop, "Export for Google Play...", "", IC_EXPORT},
	{.Try_Phone, "Try it on the phone (Android)", "", IC_PLAY},
}

Hit_Kind :: enum { File, Node, Command, Line }

Hit :: struct {
	kind:  Hit_Kind,
	score: int,
	text:  string, // what is read,
	lit:   [2]int, // the part of it that was looked for,
	hint:  string, // and what is read at the right, smaller: its folder, its keys, its type
	path:  string, // of a file. Of a line: "" = the open script
	line:  int,    // from 0
	node:  ^Node,
	cmd:   Cmd,
	icon:  mu.Icon,
	tint:  [4]u8,
}

HITS_MOST :: 60

Search :: struct {
	open, focus: bool,
	from_code: bool,         // somebody was writing a script: the keyboard goes back there
	mark:   bool,            // what is after the first letter has to be chosen: what is written takes its place
	buf:    [256]u8,
	len:    int,
	hits:   [dynamic]Hit,    // the best ones, the first the best. They are found in each frame, and last as long
	sel:    int,
	look:   bool,            // the chosen one has to be seen
	take:   bool,            // ... and it is what was wanted
	recent: [dynamic]string, // the last files that were opened, the newest first
}
sr: Search

search_open :: proc(prefix := "") {
	if !sr.open { sr.from_code = ed.code_focus }
	sr.open, sr.focus, sr.look, sr.take, sr.sel = true, true, true, false, 0
	set_buf(sr.buf[:], &sr.len, prefix)
	if d := ed.doc; prefix == "#" && ed.code_focus && d != nil { // what is chosen in the script
		a, b := chosen(d)
		if a.y == b.y && b.x > a.x && b.x - a.x < 100 {
			set_buf(sr.buf[:], &sr.len, strings.concatenate({"#", string(d.lines[a.y][a.x:b.x])}, context.temp_allocator))
			sr.mark = true
		}
	}
	ed.code_focus = false
	menu_close()
}

// back = whoever had the keyboard has it again.
search_close :: proc(back := true) {
	sr.open, sr.mark = false, false
	inside_forget()
	if back && sr.from_code && ed.tab == .Script { ed.code_focus = true }
}

// Remembers an opened file for when nothing is written yet.
search_note_file :: proc(path: string) {
	for r, i in sr.recent { if r == path { ordered_remove(&sr.recent, i); inject_at(&sr.recent, 0, r); return } }
	inject_at(&sr.recent, 0, strings.clone(path))
	if len(sr.recent) > 12 { delete(pop(&sr.recent)) }
}

// How well a name goes with some letters, which have to be in it in that order: -1 = they are not. It is better when they are
// together, when they begin a word, and in the name of a file than in its folder. Between two alike, the shortest name.
fuzzy :: proc(query, s: string) -> int {
	q := strings.trim_space(query)
	first, size := utf8.decode_rune_in_string(q)
	if size == 0 { return 0 }
	first = uni.fold(first)
	best, before, tries := -1, rune('/'), 0
	for r, i in s {
		starts := starts_word(before, r)
		before = r
		if uni.fold(r) != first || (tries > 0 && !starts) { continue }
		points := fuzzy_from(q, s, i)
		if points < 0 { break } // nor from any other place after it
		best = max(best, points)
		tries += 1
		if tries == 8 { break }
	}
	return best < 0 ? -1 : max(best * 4 - len(s), 0)
}

@(private = "file")
starts_word :: proc(before, r: rune) -> bool {
	if before == '/' || before == '_' || before == '.' || before == ' ' || before == '-' { return true }
	return before >= 'a' && before <= 'z' && r >= 'A' && r <= 'Z' // PlayerBody
}

@(private = "file")
fuzzy_from :: proc(q, s: string, from: int) -> int {
	base := strings.last_index_byte(s, '/') + 1
	points, run := 0, 0
	left := q
	before := from == 0 ? rune('/') : rune(s[from - 1])
	for r, i in s[from:] {
		left = strings.trim_left(left, " ") // it only separates: "player ks"
		want, size := utf8.decode_rune_in_string(left)
		if size == 0 { break }
		if uni.fold(r) == uni.fold(want) {
			points += 1 + run * 3
			if starts_word(before, r) { points += 8 }
			if from + i >= base { points += 3 }
			run += 1
			left = left[size:]
		} else { run = 0 }
		before = r
	}
	return strings.trim_left(left, " ") == "" ? points : -1
}

// ---------------- what is found ----------------

// Has it a place among the best ones?
@(private = "file")
hit_fits :: proc(score: int) -> bool { return score >= 0 && (len(sr.hits) < HITS_MOST || sr.hits[HITS_MOST - 1].score < score) }

@(private = "file")
hit_add :: proc(h: Hit) {
	if !hit_fits(h.score) { return }
	if len(sr.hits) == HITS_MOST { pop(&sr.hits) }
	at := len(sr.hits)
	for at > 0 && sr.hits[at - 1].score < h.score { at -= 1 }
	inject_at(&sr.hits, at, h)
}

search_find :: proc(written: string) -> []Hit {
	clear(&sr.hits)
	q, where_ := strings.trim_space(written), u8(0)
	if q != "" && strings.index_byte(">@#:", q[0]) >= 0 { where_, q = q[0], strings.trim_space(q[1:]) }
	switch where_ {
	case '>': find_commands(q)
	case '@': find_nodes(q)
	case '#': return find_inside(q)
	case ':':
		n := strconv.parse_int(q) or_else 0
		if d := ed.doc; d != nil && n > 0 {
			n = min(n, len(d.lines))
			hit_add({kind = .Line, text = fmt.tprintf(T("Go to line %d"), n), hint = d.path, line = n - 1, icon = IC_SCRIPT, tint = {240, 200, 110, 255}})
		}
	case:
		if q == "" { find_recent(); break }
		find_files(q)
		find_nodes(q)
		find_commands(q, plain = true)
	}
	return sr.hits[:]
}

// Nothing is written yet: the open scripts, and the last files.
@(private = "file")
find_recent :: proc() {
	add :: proc(path, hint: string, score: int) {
		icon, tint := file_icon(path)
		hit_add({kind = .File, score = score, text = path, hint = hint, path = path, icon = icon, tint = tint})
	}
	for d in ed.docs { add(d.path, T("open"), 1) }
	for path in sr.recent { if find_doc(path) == nil && file_there(path) { add(path, T("recent"), 0) } }
}

@(private = "file")
find_files :: proc(q: string) {
	for f in ed.files {
		score := fuzzy(q, f)
		if score < 0 || !hit_fits(score + 5) { continue }
		icon, tint := file_icon(f)
		hit_add({kind = .File, score = score + 5, text = base_name(f), hint = parent_dir(f), path = f, icon = icon, tint = tint})
	}
}

@(private = "file")
find_nodes :: proc(q: string) {
	visit :: proc(n, root: ^Node, q: string) {
		if score := fuzzy(q, n.name); score >= 0 && hit_fits(score) {
			icon, tint := kind_icon(n.kind)
			hint := engine.NODE_KIND_NAMES[n.kind]
			if n != root && n.parent != root { hint = fmt.tprintf("%s   %s", engine.node_own_path(root, n.parent), hint) }
			hit_add({kind = .Node, score = score, text = n.name, hint = hint, node = n, icon = icon, tint = tint})
		}
		for c in n.children { if !c.freed { visit(c, root, q) } }
	}
	if root := scene_root(); root != nil { visit(root, root, q) }
}

// plain = only those that say it as it is written, and after the files and the nodes: they are not what is most looked for.
@(private = "file")
find_commands :: proc(q: string, plain := false) {
	for c in COMMANDS {
		label := T(c.label) // it is found in English too
		if plain && !uni.has(label, q) && !uni.has(c.label, q) { continue }
		score := max(fuzzy(q, label), fuzzy(q, c.label))
		if score < 0 { continue }
		hit_add({kind = .Command, score = plain ? max(score - 30, 0) : score, text = label, hint = c.keys, cmd = c.cmd, icon = c.icon, tint = C_TEXT_DIM})
	}
}

// ---------------- a text inside the files ----------------

TEXT_FILES := []string{".ks", ".nscn", ".nlf", ".nuvia", ".md", ".txt", ".json", ".csv", ".xml", ".ini", ".cfg", ".toml", ".yaml", ".yml"}

// What the files say is read when something is looked for in them, and stays until the window closes.
Inside :: struct {
	memory: virtual.Arena,
	files:  [dynamic][2]string, // path and text
	read:   int,                // the `files_rev` there was; 0 = nothing has been read
	asked:  string,
	hits:   [dynamic]Hit,       // their texts are parts of those
	more:   bool,               // ... and there are others
}
inside: Inside

INSIDE_MOST :: 500
INSIDE_FILE :: 4 << 20 // nobody writes one so long

@(private = "file")
inside_forget :: proc() {
	clear(&inside.files); clear(&inside.hits)
	virtual.arena_destroy(&inside.memory)
	inside.read, inside.more = 0, false
	engine.set_text(&inside.asked, "")
}

// What a file says now, with what is not saved yet.
file_says :: proc(path: string) -> (text: string, ok: bool) {
	if d := find_doc(path); d != nil { return doc_text(d), true }
	if path == ed.scene_path { return ed.history.now, true }
	if tr.table != nil && path == tr.path { return tr.history.now, true }
	data := engine.read_file(project_path(path), context.temp_allocator) or_return
	return string(data), true
}

@(private = "file")
inside_read :: proc() {
	inside_forget()
	if virtual.arena_init_growing(&inside.memory, 1 << 20) != nil { return }
	inside.read = ed.files_rev
	for path in ed.files {
		if !is_text(path) { continue }
		if text, ok := file_says(path); ok && len(text) < INSIDE_FILE { append(&inside.files, [2]string{path, strings.clone(text, virtual.arena_allocator(&inside.memory))}) }
	}
}

is_text :: proc(path: string) -> bool {
	low := strings.to_lower(path, context.temp_allocator)
	for end in TEXT_FILES { if strings.has_suffix(low, end) { return true } }
	return false
}

@(private = "file")
find_inside :: proc(q: string) -> []Hit {
	if inside.read != ed.files_rev { inside_read() }
	if inside.asked == q { return inside.hits[:] }
	engine.set_text(&inside.asked, q)
	clear(&inside.hits)
	inside.more = false
	if q == "" { return nil }
	for f in inside.files {
		text := f[1]
		icon, tint := file_icon(f[0])
		for from, y := 0, 0; from < len(text); { // from the start of a line, which is the number y
			at, size := uni.find(text[from:], q)
			if at < 0 { break }
			at += from
			y += strings.count(text[from:at], "\n")
			start := strings.last_index_byte(text[:at], '\n') + 1
			end := strings.index_byte(text[at:], '\n')
			end = end < 0 ? len(text) : at + end
			for start < at && (text[start] == ' ' || text[start] == '\t') { start += 1 }
			if len(inside.hits) == INSIDE_MOST { inside.more = true; return inside.hits[:] }
			append(&inside.hits, Hit{kind = .Line, text = strings.trim_right(text[start:end], "\r"), lit = {at - start, min(at + size, end) - start}, path = f[0], line = y, icon = icon, tint = tint})
			from = end + 1
			y += 1
		}
	}
	return inside.hits[:]
}

// ---------------- going there ----------------

@(private = "file")
search_go :: proc(h: Hit) {
	path := strings.clone(h.path, context.temp_allocator)
	search_close()
	switch h.kind {
	case .File: file_clicked(path)
	case .Node: if !h.node.freed { node_show(h.node) }
	case .Line: if path != "" { open_line(path, h.line) } else if ed.doc != nil { ed.tab = .Script; goto_line(ed.doc, h.line) }
	case .Command: later(h.cmd)
	}
}

// Shows a line of a file, from 0: a script opens there; of a scene, the node that it speaks about; and of the texts of the game, the text.
open_line :: proc(path: string, y: int) {
	text, _ := file_says(path)
	#partial switch file_sort(path) {
	case .Script: use_open({file = path, line = y + 1})
	case .Scene:  use_open({file = path, node = engine.scene_node_at(text, y + 1)})
	case .Texts:
		if !texts_open(path) { return }
		ed.tab = .Text
		texts_go(engine.nlf_key_at(text, y + 1))
	case:
		if path == "project.nuvia" { settings_open(); return }
		if is_text(path) { open_external(path) } else { file_clicked(path) }
		return
	}
	search_note_file(path)
}

run_command :: proc(c: Cmd) {
	switch c {
	case .Save: save_all()
	case .Undo: do_undo()
	case .Redo: do_redo()
	case .Duplicate: duplicate_selected()
	case .Delete_Node: delete_selected()
	case .New_Node: pick_open()
	case .Rename_Node: ask_rename(ed.selected)
	case .Play_Main: play(main = true)
	case .Play: play()
	case .Quit: quit_now()
	case .Pause: toggle_pause()
	case .Stop: stop_play()
	case .Settings: settings_open()
	case .Editor_Settings: prefs_open()
	case .Refresh: scan_files()
	case .Set_Main: set_main_scene()
	case .Zoom_In: ui_size_set(prefs.size + 1)
	case .Zoom_Out: ui_size_set(prefs.size - 1)
	case .Zoom_Reset: ui_size_set(0)
	case .Find_In_Script:
		if ed.doc != nil { ed.tab = .Script; find_open(ed.doc, false) }
	case .Show_2D: ed.tab, ed.view3d = .Scene, false
	case .Show_3D: ed.tab, ed.view3d = .Scene, true
	case .Tab_Script: ed.tab = .Script; ed.code_focus = ed.doc != nil
	case .Tab_Text: ed.tab = .Text
	case .Export_Windows: export_platform("windows")
	case .Export_Linux: export_platform("linux")
	case .Export_Macos: export_platform("macos")
	case .Export_Android: export_platform("android")
	case .Export_Shop: shop_open()
	case .Try_Phone: export_platform("android", try = true)
	}
}

// ---------------- the window ----------------

search_window :: proc(ctx: ^mu.Context, w, h: i32) {
	if !sr.open { return }
	cnt := mu.get_container(ctx, "Search")
	if sr.focus {
		size := [2]i32{min(wide(620), w - 40), min(420, h - 60)}
		cnt.rect = {(w - size.x) / 2, clamp((h - size.y) / 3, 20, 120), size.x, size.y}
		cnt.open = true
		mu.bring_to_front(ctx, cnt)
	} else if ctx.mouse_pressed_bits != {} && !point_in(cnt.rect, ctx.mouse_pos.x, ctx.mouse_pos.y) { search_close(back = false); return }
	if !mu.begin_window(ctx, "Search", cnt.rect, {.NO_RESIZE, .NO_SCROLL, .NO_TITLE}) { return }
	defer mu.end_window(ctx)
	mu_row(ctx, {-1}, 30)
	box := mu.get_id(ctx, uintptr(raw_data(sr.buf[:])))
	if sr.focus && ctx.mouse_pressed_bits == {} { mu.set_focus(ctx, box); sr.focus = false }
	if .CHANGE in tbox(ctx, sr.buf[:], &sr.len, T("File, node, > command, @ node, : line, # text"), whole = false) { sr.sel, sr.look = 0, true }
	if sr.mark && ctx.focus_id == box { ctx.textbox_state.selection = {sr.len, 1}; sr.mark = false }

	hits := search_find(string(sr.buf[:sr.len]))
	sr.sel = clamp(sr.sel, 0, max(len(hits) - 1, 0))
	if sr.take {
		sr.take = false
		if len(hits) > 0 { search_go(hits[sr.sel]); return }
	}
	if len(hits) == 0 {
		mu_row(ctx, {-1}, 26)
		mu.label(ctx, sr.len > 1 ? T("No results.") : "")
		return
	}
	more := inside.more && raw_data(hits) == raw_data(inside.hits)
	mu.layout_row(ctx, {-1}, more ? -tall(26) : -1)
	l := long_begin(ctx, "hits", len(hits), 26)
	for i in l.first ..< l.last { hit_draw(ctx, long_row(l, i), hits[i], i == sr.sel, i == l.over) }
	if sr.look { long_show(ctx, l, sr.sel); sr.look = false }
	pressed := long_pressed(ctx, l) ? l.over : -1
	long_end(ctx)
	if more { note(ctx, T("There are more: write a longer text.")) }
	if pressed >= 0 { search_go(hits[pressed]) }
}

@(private = "file")
hit_draw :: proc(ctx: ^mu.Context, r: mu.Rect, h: Hit, chosen, over: bool) {
	text, lit, hint := h.text, h.lit, h.hint
	if h.kind == .Line && h.path != "" { hint = fmt.tprintf("%s:%d", h.path, h.line + 1) }
	font := ctx.style.font
	room := r.w - ctx.text_width(mu.Font(&ed.ui.fonts[.Small]), hint) - 60
	if lit.y > 0 && ctx.text_width(font, text[:lit.y]) > room { // the line is long: from a little before what was looked for
		from := lit.x
		for from > 0 && ctx.text_width(font, text[from:lit.x]) < room / 3 { _, size := utf8.decode_last_rune_in_string(text[:from]); from -= size }
		text, lit = strings.concatenate({"...", text[from:]}, context.temp_allocator), lit - from + 3
	}
	row_draw(ctx, r, h.icon, h.tint, text, hint, chosen, over, lit = lit, file = h.kind == .File ? h.path : "")
}

// The keyboard is for this window while it is open. false = that key is for what is being written.
search_key :: proc(sym: SDL.Keycode) -> bool {
	if !sr.open { return false }
	move :: proc(by: int) { sr.sel, sr.look = max(sr.sel + by, 0), true }
	#partial switch sym {
	case .ESCAPE:           search_close()
	case .UP:               move(-1)
	case .DOWN, .TAB:       move(1)
	case .PAGEUP:           move(-12)
	case .PAGEDOWN:         move(12)
	case .RETURN, .KP_ENTER: sr.take = true
	case: return false
	}
	return true
}
