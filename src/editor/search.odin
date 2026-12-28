package editor

// Global search ("go to anything"): Ctrl+P opens files and nodes, a leading ">" switches to commands
// (Ctrl+Shift+P), "@" to nodes only and ":" to "go to line" in the open script.

import "core:fmt"
import "core:strings"
import SDL "vendor:sdl2"
import mu "vendor:microui"
import "../engine"

Cmd :: enum {
	Save, Undo, Redo, Duplicate, Delete_Node, New_Node, Rename_Node, Play_Main, Play, Pause, Stop, Settings, Refresh, Quit,
	Set_Main, Zoom_In, Zoom_Out, Zoom_Reset, Find_In_Script, Show_2D, Show_3D, Tab_Script, Tab_Text,
	Export_Windows, Export_Linux, Export_Android,
}

Cmd_Info :: struct { cmd: Cmd, label: string, keys: string, icon: mu.Icon }

COMMANDS := [?]Cmd_Info{
	{.Save, "Save", "Ctrl+S", IC_SAVE}, {.Undo, "Undo", "Ctrl+Z", IC_UNDO}, {.Redo, "Redo", "Ctrl+Y", IC_REDO},
	{.Duplicate, "Duplicate", "Ctrl+D", IC_COPY}, {.Delete_Node, "Delete node", "Del", IC_TRASH},
	{.New_Node, "New node...", "Ctrl+A", IC_PLUS}, {.Rename_Node, "Rename node", "F2", IC_RENAME},
	{.Play_Main, "Play the game from its main scene", "F5", IC_PLAY}, {.Play, "Play only the open scene", "F6", IC_INSTANCE}, {.Pause, "Pause", "", IC_PAUSE}, {.Stop, "Stop", "F8", IC_STOP},
	{.Settings, "Project settings...", "", IC_GEAR}, {.Refresh, "Rescan the project's files", "", IC_REFRESH},
	{.Set_Main, "Make this the game's first scene", "", IC_SCENE},
	{.Zoom_In, "Bigger", "Ctrl +", IC_UP}, {.Zoom_Out, "Smaller", "Ctrl -", IC_DOWN}, {.Zoom_Reset, "Reset to 100%", "Ctrl 0", IC_REFRESH},
	{.Find_In_Script, "Find in script", "Ctrl+F", IC_SEARCH}, {.Show_2D, "Show 2D view", "", IC_SCENE}, {.Show_3D, "Show 3D view", "", IC_CUBE},
	{.Tab_Script, "Script editor", "", IC_SCRIPT}, {.Tab_Text, "Languages", "", IC_GLOBE},
	{.Export_Windows, "Export Windows", "", IC_EXPORT}, {.Export_Linux, "Export Linux", "", IC_EXPORT}, {.Export_Android, "Export Android", "", IC_EXPORT},
}

Hit_Kind :: enum { File, Node, Command, Line }

Hit :: struct {
	kind:  Hit_Kind,
	score: int,
	text:  string, // main label
	hint:  string, // right-aligned dim text (folder, shortcut, node type)
	path:  string,
	node:  ^engine.Node,
	cmd:   Cmd,
	line:  int,
	icon:  mu.Icon,
	color: [4]u8,
}

Search :: struct {
	open, focus: bool,
	from_code: bool,    // somebody was writing a script: the keyboard goes back there
	buf:  [128]u8,
	len:  int,
	sel:  int,
	nav:  int,
	hits: [dynamic]Hit, // rebuilt every frame (temp allocator)
	pick: bool,         // Enter / click pressed this frame
	recent: [dynamic]string, // recently opened files, newest first
	moved: bool,        // the selection changed by keyboard this frame
}
sr: Search

search_open :: proc(prefix := "") {
	sr.open, sr.focus, sr.sel, sr.nav = true, true, 0, 0
	copy(sr.buf[:], prefix)
	sr.len = len(prefix)
	sr.from_code = ed.code_focus
	ed.code_focus = false
	menu_close()
}

search_close :: proc() {
	sr.open = false
	if sr.from_code && ed.tab == .Script { ed.code_focus = true }
	mu.get_container(&ed.ui.ctx, T("Search")).open = false
}

// Remembers an opened file for the empty-query list.
search_note_file :: proc(path: string) {
	for r, i in sr.recent { if r == path { ordered_remove(&sr.recent, i); break } }
	inject_at(&sr.recent, 0, strings.clone(path))
	if len(sr.recent) > 12 { pop(&sr.recent) }
}

// Fuzzy subsequence score: higher is better, -1 = no match. Rewards consecutive letters,
// word starts and matches in the file name over the folder.
fuzzy :: proc(q, s: string) -> int {
	if q == "" { return 0 }
	score, qi, run := 0, 0, 0
	base := strings.last_index_byte(s, '/') + 1
	for i in 0 ..< len(s) {
		if qi >= len(q) { break }
		c := lower(s[i])
		if c == lower(q[qi]) {
			bonus := 1 + run * 3
			if i == 0 || s[i - 1] == '/' || s[i - 1] == '_' || s[i - 1] == '.' || s[i - 1] == ' ' { bonus += 8 }
			if i >= base { bonus += 3 }
			score += bonus
			run += 1
			qi += 1
		} else { run = 0 }
	}
	if qi < len(q) { return -1 }
	return score * 4 - len(s) // shorter paths first on ties
}

collect_nodes :: proc(n: ^engine.Node, out: ^[dynamic]^engine.Node) {
	append(out, n)
	for c in n.children { collect_nodes(c, out) }
}

search_build :: proc(raw: string) {
	clear(&sr.hits)
	q := strings.trim_space(raw)
	mode := '*'
	if len(q) > 0 && (q[0] == '>' || q[0] == '@' || q[0] == ':' || q[0] == '#') { mode = rune(q[0]); q = strings.trim_space(q[1:]) }

	if mode == '#' {
		text_hits(q)
		return
	}
	if mode == ':' {
		n := 0
		for ch in q { if ch >= '0' && ch <= '9' { n = n * 10 + int(ch - '0') } }
		if ed.doc != nil && n > 0 {
			n = min(n, len(ed.doc.lines))
			append(&sr.hits, Hit{kind = .Line, text = fmt.tprintf(T("Go to line %d"), n), hint = ed.doc.path, line = n - 1, icon = IC_SCRIPT, color = {240, 200, 110, 255}})
		}
		return
	}
	if mode == '*' || mode == '>' {
		for c in COMMANDS {
			label := T(c.label)
			sc := max(fuzzy(q, label), fuzzy(q, c.label)) // match the translated and the English name
			if sc < 0 || (mode == '*' && q == "") { continue }
			if mode == '*' { // the mixed list only takes clear matches, ranked below files and nodes
				if !strings.contains(strings.to_lower(label, context.temp_allocator), strings.to_lower(q, context.temp_allocator)) && !strings.contains(strings.to_lower(c.label, context.temp_allocator), strings.to_lower(q, context.temp_allocator)) { continue }
				sc -= 30
			}
			append(&sr.hits, Hit{kind = .Command, score = sc, text = label, hint = c.keys, cmd = c.cmd, icon = c.icon, color = C_TEXT_DIM})
		}
	}
	if mode == '*' {
		if q == "" { // nothing typed: open scripts, then recent files
			for d in ed.docs { append(&sr.hits, Hit{kind = .File, score = 1000, text = d.path, hint = T("open"), path = d.path, icon = IC_SCRIPT, color = {240, 200, 110, 255}}) }
			for r in sr.recent {
				dup := false
				for h in sr.hits { if h.path == r { dup = true; break } }
				if !dup && file_there(r) { append(&sr.hits, Hit{kind = .File, score = 500, text = r, hint = T("recent"), path = r, icon = file_ic(r), color = file_col(r)}) }
			}
		} else {
			for f in ed.files {
				if sc := fuzzy(q, f); sc >= 0 {
					base := f[strings.last_index_byte(f, '/') + 1:]
					dir := base == f ? "" : f[:len(f) - len(base) - 1]
					append(&sr.hits, Hit{kind = .File, score = sc + 5, text = base, hint = dir, path = f, icon = file_ic(f), color = file_col(f)})
				}
			}
		}
	}
	if (mode == '*' && q != "") || mode == '@' {
		if root := scene_root(); root != nil {
			all := make([dynamic]^engine.Node, context.temp_allocator)
			collect_nodes(root, &all)
			for n in all {
				if sc := fuzzy(q, n.name); sc >= 0 {
					ic, col := kind_icon(n.kind)
					append(&sr.hits, Hit{kind = .Node, score = sc + (mode == '@' ? 5 : 0), text = n.name, hint = engine.NODE_KIND_NAMES[n.kind], node = n, icon = ic, color = col})
				}
			}
		}
	}
	// stable sort by score (insertion sort: lists are short after the cap below)
	{
		for i in 1 ..< len(sr.hits) {
			h := sr.hits[i]
			j := i - 1
			for j >= 0 && sr.hits[j].score < h.score { sr.hits[j + 1] = sr.hits[j]; j -= 1 }
			sr.hits[j + 1] = h
		}
	}
	if len(sr.hits) > 60 { resize(&sr.hits, 60) }
}

search_run :: proc(h: Hit) {
	search_close()
	switch h.kind {
	case .File:
		file_clicked(h.path)
		search_note_file(h.path)
	case .Node:
		if h.node != nil && !h.node.freed { ed.selected = h.node; ed.tab = .Scene }
	case .Line:
		if h.path != "" { // a text hit in some file
			file_clicked(h.path)
			search_note_file(h.path)
			if d := ed.doc; d != nil && d.path == h.path { goto_line(d, h.line) }
			return
		}
		if d := ed.doc; d != nil {
			ed.tab = .Script
			ed.code_focus = true
			place_cursor(d, 0, h.line, false)
		}
	case .Command: later(h.cmd)
	}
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
	case .Refresh: scan_files()
	case .Set_Main: set_main_scene()
	case .Zoom_In: ui_zoom_step(1)
	case .Zoom_Out: ui_zoom_step(-1)
	case .Zoom_Reset: ui_set_want(1)
	case .Find_In_Script:
		if ed.doc != nil { ed.tab = .Script; ed.code_focus = true; ed.find.open = true; ed.find.focus = 1 }
	case .Show_2D: ed.tab, ed.view3d = .Scene, false
	case .Show_3D: ed.tab, ed.view3d = .Scene, true
	case .Tab_Script: ed.tab = .Script; ed.code_focus = ed.doc != nil
	case .Tab_Text: ed.tab = .Text
	case .Export_Windows: export_platform("windows")
	case .Export_Linux: export_platform("linux")
	case .Export_Android: export_platform("android")
	}
}

search_window :: proc(ctx: ^mu.Context, w, h: i32) {
	if !sr.open { return }
	title := T("Search")
	cnt := mu.get_container(ctx, title)
	if cnt.rect.w == 0 || sr.focus { cnt.rect = {(w - 620) / 2, max(h / 8, 30), 620, 420}; cnt.open = true }
	if mu.begin_window(ctx, title, cnt.rect, {.NO_RESIZE, .NO_SCROLL, .NO_TITLE}) {
		mu.layout_row(ctx, {-1}, 30)
		if sr.focus && ctx.mouse_pressed_bits == {} { mu.set_focus(ctx, mu.get_id(ctx, uintptr(raw_data(sr.buf[:])))); sr.focus = false }
		tbox(ctx, sr.buf[:], &sr.len, T("File, node, > command, @ node, : line, # text"), whole = false) // the "#" it may start with stays
		search_build(string(sr.buf[:sr.len]))
		n := len(sr.hits)
		if sr.nav != 0 && n > 0 { sr.sel = clamp(sr.sel + sr.nav, 0, n - 1) }
		sr.moved = sr.nav != 0
		sr.nav = 0
		sr.sel = clamp(sr.sel, 0, max(0, n - 1))
		if sr.pick && n > 0 { sr.pick = false; search_run(sr.hits[sr.sel]); mu.end_window(ctx); return }
		sr.pick = false

		mu.layout_row(ctx, {-1}, 340)
		mu.begin_panel(ctx, "sr_list")
		if n == 0 { mu.layout_row(ctx, {-1}, 26); mu.label(ctx, T("No results.")) }
		for hit, i in sr.hits {
			mu.push_id(ctx, uintptr(i))
			mu.layout_row(ctx, {-1}, 26)
			r := mu.layout_next(ctx)
			id := mu.get_id(ctx, "row")
			mu.update_control(ctx, id, r, {})
			hov := ctx.hover_id == id
			if i == sr.sel { mu_fill_round(ctx, r, 5, mu_col(C_ACCENT_BG)) } else if hov { mu_fill_round(ctx, r, 5, mu_col({36, 40, 51, 255})) }
			mu.draw_icon(ctx, hit.icon, {r.x + 6, r.y + 5, 16, 16}, mu_col(hit.color))
			th := ctx.text_height(ctx.style.font)
			mu.draw_text(ctx, ctx.style.font, hit.text, {r.x + 30, r.y + (r.h - th) / 2}, mu_col(C_TEXT))
			if hit.hint != "" {
				sf := mu.Font(&ed.ui.fonts[.Small])
				hw := ctx.text_width(sf, hit.hint)
				mu.draw_text(ctx, sf, hit.hint, {r.x + r.w - hw - 10, r.y + (r.h - ctx.text_height(sf)) / 2}, mu_col(C_TEXT_DIM))
			}
			if ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == id {
				sr.sel, sr.pick = i, true // a single click opens, like a menu
			}
			if i == sr.sel && sr.moved { // keep the selection visible while arrowing
				pc := mu.get_current_container(ctx)
				if r.y < pc.body.y { pc.scroll.y -= pc.body.y - r.y } else if r.y + r.h > pc.body.y + pc.body.h { pc.scroll.y += r.y + r.h - pc.body.y - pc.body.h }
			}
			mu.pop_id(ctx)
		}
		mu.end_panel(ctx)
		mu.end_window(ctx)
	}
	if !cnt.open { sr.open = false }
}

// Keyboard for the search window; called first from shortcut().
search_key :: proc(sym: SDL.Keycode) -> bool {
	if !sr.open { return false }
	#partial switch sym {
	case .ESCAPE: search_close(); return true
	case .DOWN: sr.nav = 1; return true
	case .UP: sr.nav = -1; return true
	case .RETURN, .KP_ENTER: sr.pick = true; return true
	case .TAB: sr.nav = 1; return true
	}
	return false
}

file_ic :: proc(f: string) -> mu.Icon { ic, _ := file_icon(f); return ic }
file_col :: proc(f: string) -> [4]u8 { _, c := file_icon(f); return c }

// ---------------- "# text": looks for text inside the project's files ----------------

TEXT_EXTS :: [?]string{".ks", ".nscn", ".nlf", ".nuvia", ".md", ".txt"}
MAX_TEXT_HITS :: 200

Text_Cache :: struct { query: string, hits: [dynamic]Hit, files_rev: int }
tc: Text_Cache

// Case-insensitive search of `q` (at least 2 characters) in every text file; open scripts are read from their buffer
// so unsaved edits count. The result is cached until the query or the file list changes.
text_hits :: proc(q: string) {
	if len(q) < 2 { return }
	if tc.query != q || tc.files_rev != ed.files_rev {
		for h in tc.hits { delete(h.text); delete(h.hint) }
		clear(&tc.hits)
		delete(tc.query)
		tc.query, tc.files_rev = strings.clone(q), ed.files_rev
		lq := strings.to_lower(q, context.temp_allocator)
		files: for f in ed.files {
			ok := false
			for e in TEXT_EXTS { if strings.has_suffix(f, e) { ok = true } }
			if !ok { continue }
			lines := make([dynamic]string, context.temp_allocator)
			opened := false
			for d in ed.docs {
				if d.path == f {
					opened = true
					for l in d.lines { append(&lines, string(l[:])) }
				}
			}
			if !opened {
				data, rok := engine.vfs_read(f)
				if !rok || len(data) > 1 << 20 { continue }
				for l in strings.split_lines(string(data), context.temp_allocator) { append(&lines, l) }
			}
			for l, i in lines {
				if !strings.contains(strings.to_lower(l, context.temp_allocator), lq) { continue }
				t := strings.trim_space(l)
				if len(t) > 90 { t = t[:90] }
				append(&tc.hits, Hit{kind = .Line, score = 1000 - len(tc.hits), text = strings.clone(t), hint = strings.clone(fmt.tprintf("%s:%d", f, i + 1)), path = f, line = i, icon = file_ic(f), color = file_col(f)})
				if len(tc.hits) >= MAX_TEXT_HITS { break files }
			}
		}
	}
	append(&sr.hits, ..tc.hits[:])
}
