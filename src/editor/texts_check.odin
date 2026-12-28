package editor

import "core:fmt"
import "core:mem/virtual"
import "core:strings"
import "core:unicode"
import "core:unicode/utf8"
import mu "vendor:microui"
import "../engine"
import ks "../kscript"

// Where each text of the game is used: in a Label or a button of a scene, or in tr("key") in a script. And the window that says
// what is wrong in the open table: texts without a row, rows that nobody uses, what each language lacks, translations that have
// lost a {place}, and those that may not fit.

Text_Use :: struct {
	file: string,
	line: int,    // of a script, from 1
	node: string, // of a scene, from its root
}

@(private = "file")
Use :: struct {
	key, node: string,
	line:   int,
	sure:   bool,   // it is a key, and not only a text that says the same
	plural: bool,
	font:   string, // of a node: how it is drawn, to know how wide it is
	size:   int,    // 0 = it is not a node
	room:   f32,    // 0 = all it needs
}

@(private = "file")
Use_File :: struct {
	stamp: i64,
	live:  bool, // it was looked at as it is here, with what is not saved
	there: bool,
	stops: int,  // a script with a mistake: from this line on nothing is known; 0 = none
	uses:  [dynamic]Use,
}

places: struct { // what is known of the project
	files:  map[string]^Use_File,
	times:  int, // it has been looked at
	files_rev, scenes_rev: int,
	scene:  u64, // of the open one
	asked:  mu.Frame_Index,
	key:    string, // the last question, its answer, and when
	found:  [dynamic]Text_Use,
	at:     int,
}

// ---------------- where they are used ----------------

texts_used_in :: proc(key: string) -> []Text_Use {
	places_look()
	if places.at == places.times && places.key == key { return places.found[:] }
	places.at = places.times
	engine.set_text(&places.key, key)
	clear(&places.found)
	for path in ed.files {
		f := places.files[path]
		if f == nil { continue }
		for u in f.uses { if u.key == key { append(&places.found, Text_Use{path, u.line, u.node}) } }
	}
	return places.found[:]
}

// Reads again the scenes and the scripts that are not as they were.
@(private = "file")
places_look :: proc() {
	now := ed.ui.ctx.frame
	opened := now - places.asked > 1 // the tab has just been opened: until now somebody may have been writing a script
	places.asked = now
	if !opened && places.files_rev == ed.files_rev && places.scenes_rev == engine.g.scenes_rev && places.scene == ed.history.mark { return }
	for _, f in places.files { f.there = false }
	for path in ed.files {
		sort := file_sort(path)
		if sort != .Scene && sort != .Script { continue }
		f := places.files[path]
		if f == nil { f = new(Use_File); f.stamp = -1; places.files[strings.clone(path)] = f }
		f.there = true
		d := sort == .Script ? find_doc(path) : nil
		live := path == ed.scene_path || (d != nil && doc_dirty(d))
		stamp := sort == .Scene ? engine.scene_file(path).stamp : engine.file_mtime(project_path(path))
		if stamp == f.stamp && !live && !f.live { continue }
		f.stamp, f.live, f.stops = stamp, live, 0
		uses_clear(f)
		switch {
		case path == ed.scene_path: if root := scene_root(); root != nil { uses_of_nodes(f, root, root) }
		case sort == .Scene:
			root := scene_peek(path)
			if root == nil { continue }
			uses_of_nodes(f, root, root)
			engine.node_destroy(root)
		case live: f.stops = uses_of_code(f, doc_text(d))
		case: if data, ok := engine.read_file(project_path(path), context.temp_allocator); ok { f.stops = uses_of_code(f, string(data)) }
		}
	}
	gone := make([dynamic]string, context.temp_allocator)
	for path, f in places.files { if !f.there { append(&gone, path) } }
	for path in gone {
		name, f := delete_key(&places.files, path)
		uses_clear(f)
		delete(f.uses)
		free(f)
		delete(name)
	}
	places.times += 1
	places.files_rev, places.scenes_rev, places.scene = ed.files_rev, engine.g.scenes_rev, ed.history.mark
}

@(private = "file")
uses_clear :: proc(f: ^Use_File) {
	for u in f.uses { delete(u.key); delete(u.node); delete(u.font) }
	clear(&f.uses)
}

// Loads a scene only to look at it: what is wrong in it is said when somebody opens it.
@(private = "file")
scene_peek :: proc(path: string) -> ^Node {
	it := &engine.g.interp
	warn, error := it.on_warn, it.on_error
	it.on_warn, it.on_error = proc(text: string) {}, proc(text: string) {}
	root, _ := engine.load_scene(path)
	it.on_warn, it.on_error = warn, error
	return root
}

// What another scene brought is said there, unless it has another text here.
@(private = "file")
uses_of_nodes :: proc(f: ^Use_File, root, n: ^Node) {
	brought := n.from != nil || n.scene_path != ""
	if n.kind in engine.KINDS_TEXT && !n.no_translate && n.text != "" && (!brought || n.text != engine.node_base(n).text) {
		append(&f.uses, Use{key = strings.clone(n.text), node = strings.clone(engine.node_path(root, n)), sure = true, font = strings.clone(n.font_path), size = n.font_size, room = n.size.x})
	}
	from := len(f.uses)
	for _, written in n.script_vars { uses_of_code(f, written) }
	for &u in f.uses[from:] { u.line, u.sure = 0, false; u.node = strings.clone(engine.node_path(root, n)) }
	for c in n.children { if !c.freed { uses_of_nodes(f, root, c) } }
}

// All the texts of a script: any of them may be a key. Gives the line where it cannot go on, or 0.
@(private = "file")
uses_of_code :: proc(f: ^Use_File, src: string) -> (stops: int) {
	tokens, problem, line := ks.tokenize(src, context.temp_allocator)
	for t, i in tokens {
		if t.kind != .String || t.text == "" { continue }
		u := Use{key = strings.clone(t.text), line = t.line}
		if i >= 2 && tokens[i - 1].kind == .LParen && tokens[i - 2].kind == .Ident {
			u.plural = tokens[i - 2].text == "tr_n"
			u.sure = u.plural || tokens[i - 2].text == "tr"
		}
		append(&f.uses, u)
	}
	return problem != "" ? line : 0
}

use_label :: proc(u: Text_Use) -> string { return u.line > 0 ? fmt.tprintf("%s:%d", u.file, u.line) : u.node == "" ? u.file : fmt.tprintf("%s  %s", u.file, u.node) }

// Goes there: to the line of the script, or to the node, which is chosen.
use_open :: proc(u: Text_Use) {
	file := strings.clone(u.file, context.temp_allocator)
	if u.line > 0 {
		open_script(file)
		if d := find_doc(file); d != nil { goto_line(d, u.line - 1) }
		return
	}
	if file != ed.scene_path { ed.tab = .Scene; request_open(file, u.node); return }
	if n := engine.node_get(scene_root(), u.node); n != nil { node_show(n) }
}

// ---------------- what is wrong ----------------

@(private = "file")
Row_Does :: enum { Nothing, Cell, Place, Next, Add, Remove }

@(private = "file")
Check_Row :: struct {
	does:       Row_Does,
	title:      bool,
	text, more: string,   // more = at the right, darker
	cell:       Text_Cell, // .Cell, and the language of .Next
	place:      Text_Use,  // .Place
}

@(private = "file")
Missing :: struct { key: string, node, plural: bool }

@(private = "file")
check: struct {
	open:    bool,
	mark:    u64, // of the table it speaks about
	times:   int, // and of what there was in the project
	memory:  virtual.Arena, // the texts of what follows
	rows:    [dynamic]Check_Row,
	missing: [dynamic]Missing,
	unused:  [dynamic]string,
}

check_open :: proc() { check.open, check.mark = true, 0 }
check_is_open :: proc() -> bool { return check.open && ed.tab == .Text && tr.table != nil }
check_close :: proc() { check.open = false }

// Until something changes.
@(private = "file")
kept :: proc(s: string) -> string { return strings.clone(s, virtual.arena_allocator(&check.memory)) }

@(private = "file")
check_make :: proc() {
	places_look()
	if check.mark == tr.history.mark && check.times == places.times { return }
	check.mark, check.times = tr.history.mark, places.times
	virtual.arena_destroy(&check.memory)
	if virtual.arena_init_growing(&check.memory, 64 << 10) != nil { check.open = false; return }
	clear(&check.rows)
	clear(&check.missing)
	clear(&check.unused)
	t := tr.table
	if len(t.languages) == 0 { return }

	add :: proc(does: Row_Does, text: string, more := "", cell := Text_Cell{}, place := Text_Use{}) {
		append(&check.rows, Check_Row{does, false, kept(text), kept(more), {kept(cell.key), kept(cell.form), kept(cell.lang)}, {kept(place.file), place.line, kept(place.node)}})
	}
	title :: proc(text: string) { append(&check.rows, Check_Row{title = true, text = kept(text)}) }

	// the texts of the project
	seen := make(map[string]bool, context.temp_allocator) // true = it is a key
	said := make([dynamic]Check_Row, context.temp_allocator)
	total := 0
	for path in ed.files {
		f := places.files[path]
		if f == nil { continue }
		for u in f.uses {
			known, there := seen[u.key]
			seen[u.key] = known || u.sure
			if !u.sure || (there && known) { continue }
			total += 1
			if in_a_table(u.key) || strings.index_proc(u.key, unicode.is_letter) < 0 { continue } // "0" needs no translation
			append(&check.missing, Missing{kept(u.key), u.size > 0, u.plural})
			append(&said, Check_Row{text = u.key, place = {path, u.line, u.node}})
		}
	}
	add(.Nothing, fmt.tprintf(T("%d texts found in scenes and scripts; the table has %d."), total, len(t.entries)))
	for path in ed.files { if f := places.files[path]; f != nil && f.stops > 0 { add(.Place, fmt.tprintf(T("%s has a mistake: what is after it is not counted here"), path), "", {}, {path, f.stops, ""}) } }

	title(fmt.tprintf(T("WITHOUT A ROW IN THE TABLE (%d)"), len(said)))
	for r in said { add(.Place, r.text, use_label(r.place), {}, r.place) }
	if len(said) > 0 { add(.Add, T("Add them to the table")) }

	for e in t.entries { if e.key not_in seen { append(&check.unused, kept(e.key)) } }
	title(fmt.tprintf(T("IN THE TABLE BUT NOT FOUND IN SCENES OR SCRIPTS (%d)"), len(check.unused)))
	if len(check.unused) > 0 { add(.Nothing, T("A script that builds the key at run time (tr(name)) cannot be seen here: check before deleting.")) }
	for key in check.unused { add(.Cell, key, "", {key, "", t.languages[0]}) }
	if len(check.unused) > 0 { add(.Remove, T("Delete them from the table")) }

	// the languages
	title(T("EMPTY TEXTS BY LANGUAGE"))
	tr.stale = true
	texts_rows()
	whole := true
	for code, c in t.languages {
		if tr.missing[c] == 0 { continue }
		whole = false
		add(.Next, fmt.tprintf("%s  %s", code, texts_language_name(code)), fmt.tprintf("%d", tr.missing[c]), {lang = code})
	}
	if whole { add(.Nothing, T("Every language is complete.")) }

	Wrong :: struct { cell: Text_Cell, why: string }
	list := make([dynamic]Wrong, context.temp_allocator)
	for &e in t.entries {
		for code, c in t.languages {
			for form in engine.PLURAL_FORMS { if text_wrong_places(&e, c, form) { append(&list, Wrong{{e.key, form, code}, places_said(&e, form)}) } }
		}
	}
	if len(list) > 0 { title(fmt.tprintf(T("NOT THE SAME {PLACES} AS THE ORIGINAL (%d)"), len(list))) }
	for w in list { add(.Cell, cell_said(w.cell), w.why, w.cell) }

	// how wide they are
	clear(&list)
	measured := make(map[string]bool, context.temp_allocator)
	for path in ed.files {
		f := places.files[path]
		if f == nil { continue }
		for &u in f.uses {
			if u.size == 0 { continue }
			measured[u.key] = true
			e := engine.nlf_find(t, u.key)
			if e == nil { continue }
			first := engine.nlf_get(e, t.languages[0])
			original := drawn_wide(&u, t.languages[0], first != "" ? first : u.key)
			for code in t.languages[1:] {
				if text := engine.nlf_get(e, code); text != "" { if why := too_wide(&u, drawn_wide(&u, code, text), original); why != "" { append(&list, Wrong{{e.key, "", code}, why}) } }
			}
		}
	}
	for &e in t.entries { // of those that only a script shows, nobody knows with which letters: they are counted
		if measured[e.key] { continue }
		original := utf8.rune_count(engine.nlf_get(&e, t.languages[0]))
		if original < 8 { continue }
		for code in t.languages[1:] {
			if code == "ja" || code == "ko" || strings.has_prefix(code, "zh") { continue } // each one says more
			letters := utf8.rune_count(engine.nlf_get(&e, code))
			if letters * 10 > original * 14 { append(&list, Wrong{{e.key, "", code}, fmt.tprintf(T("%d letters, the original has %d"), letters, original)}) }
		}
	}
	if len(list) > 0 { title(fmt.tprintf(T("WIDER THAN THEIR BOX, OR 140%% OF THE ORIGINAL (%d): may not fit"), len(list))) }
	for w in list { add(.Cell, cell_said(w.cell), w.why, w.cell) }
}

@(private = "file")
cell_said :: proc(c: Text_Cell) -> string { return fmt.tprintf("%s [%s]", one_line(c.key), engine.cell_name(c.lang, c.form)) }

// The open one as it is now, or another one that the game loads.
@(private = "file")
in_a_table :: proc(key: string) -> bool {
	if engine.nlf_find(tr.table, key) != nil { return true }
	for f in engine.i18n.files { if f.path != tr.path && engine.nlf_find(f, key) != nil { return true } }
	return false
}

// In pixels of the game: its widest line, with the font that node has in that language.
@(private = "file")
drawn_wide :: proc(u: ^Use, lang, text: string) -> (w: f32) {
	font := engine.get_font(u.font, u.size, lang)
	rest := text
	for line in strings.split_lines_iterator(&rest) { w = max(w, engine.line_width(font, line)) }
	return
}

@(private = "file")
too_wide :: proc(u: ^Use, w, original: f32) -> string {
	screen := f32(engine.g.project.width)
	switch {
	case u.room > 0:
		if w > u.room && original <= u.room { return fmt.tprintf(T("%.0f px, its box has %.0f"), w, u.room) }
	case w > screen * 0.9 && original <= screen * 0.9: return fmt.tprintf(T("%.0f px, the screen has %.0f"), w, screen)
	case w > original * 1.4 && w - original > 24:      return fmt.tprintf(T("%.0f px, the original has %.0f"), w, original)
	}
	return ""
}

// ---------------- the window ----------------

@(private = "file")
CHECK_ROW :: 24

check_window :: proc(ctx: ^mu.Context, w, h: i32) {
	if !check_is_open() { return }
	title := T("Check texts")
	cnt := mu.get_container(ctx, title)
	if cnt.rect.w == 0 || !cnt.open || check.mark == 0 { cnt.rect = {6, menu_h + 6, max(ed.viewport.x - 14, wide(420)), h - menu_h - 14}; cnt.open = true; mu.bring_to_front(ctx, cnt) } // the sheet is seen beside it
	chosen: Maybe(Check_Row)
	if mu.begin_window(ctx, title, cnt.rect, {.NO_RESIZE, .NO_SCROLL}) {
		check_make()
		mu.layout_row(ctx, {-1}, -1)
		l := long_begin(ctx, "check", len(check.rows), CHECK_ROW)
		for i in l.first ..< l.last {
			r := long_row(l, i)
			row := &check.rows[i]
			over := l.over == i && row.does != .Nothing
			font := row.title ? mu.Font(&ed.ui.fonts[.Bold]) : ctx.style.font
			small := mu.Font(&ed.ui.fonts[.Small])
			y := r.y + (r.h - ctx.text_height(font)) / 2
			x := r.x + (row.title ? 4 : 16)
			if row.does == .Add || row.does == .Remove { // a button as wide as what it says
				at := mu.Rect{x, r.y + 1, ctx.text_width(font, row.text) + 24, r.h - 2}
				over &&= point_in(at, ctx.mouse_pos.x, ctx.mouse_pos.y)
				mu_fill_round(ctx, at, 4, mu_col(over ? {70, 79, 101, 255} : {45, 50, 63, 255}))
				mu.draw_text(ctx, font, row.text, {at.x + 12, y}, mu_col(C_TEXT))
			} else {
				if over { mu_fill_round(ctx, r, 4, mu_col(C_OVER)) }
				more := fit_text(small, row.more, r.w / 2)
				taken := ctx.text_width(small, more)
				mu.draw_text(ctx, font, shown_line(fit_text(font, one_line(row.text), r.w - taken - 30)), {x, y}, mu_col(row.title || row.does == .Nothing ? C_TEXT_DIM : C_TEXT))
				mu.draw_text(ctx, small, more, {r.x + r.w - 8 - taken, y + 1}, mu_col(C_TEXT_DIM))
			}
			if !over { continue }
			ed.cursor = .Hand
			if long_pressed(ctx, l) { chosen = row^ }
		}
		long_end(ctx)
		mu.end_window(ctx)
	}
	if !cnt.open { check.open = false }
	row, any := chosen.?
	if !any { return }
	switch row.does {
	case .Nothing:
	case .Cell:   texts_choose(row.cell, false)
	case .Place:  use_open(row.place)
	case .Next:   texts_next_missing(row.cell.lang, false)
	case .Add:
		for m in check.missing {
			engine.nlf_ensure(tr.table, m.key)
			if m.node { engine.nlf_set(tr.table, m.key, tr.table.languages[0], m.key) }
			if m.plural { texts_give_forms(m.key) }
		}
		log_event(.Add, "Added %d texts found in the project", len(check.missing))
		texts_changed()
	case .Remove:
		for key in check.unused { engine.nlf_remove(tr.table, key) }
		set_status("Deleted %d unused texts. Undo brings them back.", len(check.unused))
		texts_changed()
	}
}
