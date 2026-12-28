package editor

import "core:fmt"
import "core:slice"
import "core:strings"
import SDL "vendor:sdl2"
import mu "vendor:microui"
import "../engine"
import "../uni"

// How the Languages tab looks, and what its keys do. The texts are in a sheet: a row for each one (for each form, when it has
// forms for one, few, many...) and a column for each language. The chosen cell is written in the field below. The arrows go from
// one to another, any letter begins to write, and Enter takes what was written and goes down.

@(private = "file")
ROW :: 26
@(private = "file")
HEAD :: 28
@(private = "file")
KEYS :: 190 // how wide the column of the keys is
@(private = "file")
CELL :: 150 // and the least that one of a language can be
@(private = "file")
BAR :: 118 // what is below the sheet
@(private = "file")
NAME :: 84

@(private = "file")
CELL_FIELD :: "texts.cell"
@(private = "file")
KEY_FIELD :: "texts.key"

@(private = "file")
sheet: struct {
	away:   bool,           // the last click was in another panel: the keys are not for this one
	seen:   mu.Frame_Index, // when it was last drawn
	enter:  string,         // the field that waits for the keyboard; "" = none
	again:  bool,           // the one of the cell has it, and is now for another cell
	seek:   bool,           // it is for the search
	search: mu.Id,
	look:   bool,           // the chosen cell has to be seen
	page:   int,            // how many rows fit
	writes: bool,           // the chosen cell is being written...
	draft:  string,         // ... and says this
}

texts_panel :: proc(ctx: ^mu.Context, r: mu.Rect) {
	if ctx.mouse_pressed_bits != {} {
		sheet.away = false
		for name in ([]string{"SCENE", "FILES", "INSPECTOR", "CONSOLE"}) { sheet.away ||= ctx.hover_root == mu.get_container(ctx, T(name)) }
	}
	if !panel_window(ctx, "Languages", r, {.NO_TITLE, .NO_SCROLL}) { return }
	defer mu.end_window(ctx)
	if ctx.frame - sheet.seen > 1 { sheet.away = false } // it has just been opened
	sheet.seen = ctx.frame
	if !texts_ready() { no_file(ctx); return }
	tools(ctx)
	if !texts_used() { not_used(ctx) }
	mu.layout_row(ctx, {-1}, -BAR)
	grid(ctx)
	bar(ctx)
	if !tr.moving { return }

	// another cell: the one there was keeps what was being written
	if sheet.writes { texts_write(tr.at, sheet.draft) }
	texts_choose_now()
	sheet.look = true
	switch {
	case tr.writes && sheet.writes: sheet.again = true
	case tr.writes:                 sheet.enter = CELL_FIELD
	case sheet.writes:              mu.set_focus(ctx, 0); writing = 0
	}
	sheet.writes = false
}

@(private = "file")
no_file :: proc(ctx: ^mu.Context) {
	mu.layout_row(ctx, {-1}, 30)
	if files := texts_files(); len(files) > 0 { mu.label(ctx, fmt.tprintf(T("cannot read %s"), files[0].path)); return }
	mu.label(ctx, T("This project has no translation file yet."))
	note(ctx, T("A .nlf file is a table of texts: one block per text, one line per language. It is plain text."))
	mu.layout_row(ctx, {260}, 32)
	if .SUBMIT in mu.button(ctx, T("Create lang/game.nlf")) { texts_new_file("game") }
}

@(private = "file")
not_used :: proc(ctx: ^mu.Context) {
	add := T("Add it to the game")
	w := ctx.text_width(ctx.style.font, add) + 30
	mu.layout_row(ctx, {-(w + ctx.style.spacing + 1), w}, 26)
	r := mu.layout_next(ctx)
	text := fit_text(ctx.style.font, T("The game does not load this file"), r.w - 30)
	mu.draw_icon(ctx, IC_WARNING, {r.x + 4, r.y + 5, 16, 16}, mu_col(C_WARN))
	mu.draw_text(ctx, ctx.style.font, text, {r.x + 28, r.y + (r.h - ctx.text_height(ctx.style.font)) / 2}, mu_col(C_TEXT))
	if .SUBMIT in mu.button(ctx, add) { texts_add_to_game(tr.path) }
}

// ---------------- the row of tools ----------------

@(private = "file")
tools :: proc(ctx: ^mu.Context) {
	names := [?]string{T("New text"), T("Check texts"), T("Import"), T("Export")}
	icons := [?]mu.Icon{IC_PLUS, IC_CHECK_OK, IC_DOWNLOAD, IC_UPLOAD}
	shown := [Text_Show]string{.All = T("Every text"), .Missing = T("Missing"), .Unreviewed = T("Not reviewed"), .Places = T("Wrong {places}")}
	w := [6]i32{0, 140, 30, 30, 30, 30}
	need: i32 = 200 // for all of them with their names
	for n in names { need += ctx.text_width(ctx.style.font, n) + 30 + ctx.style.spacing }
	named := mu.get_current_container(ctx).body.w - 2 * ctx.style.padding - w[1] > need
	if named { for n, i in names { w[2 + i] = ctx.text_width(ctx.style.font, n) + 30 } }
	for x in w[1:] { w[0] -= x + ctx.style.spacing }
	w[0] -= 1
	mu.layout_row(ctx, w[:], 28)

	sheet.search = mu.get_id(ctx, uintptr(raw_data(tr.query[:])))
	if sheet.seek && ctx.mouse_down_bits == {} { sheet.seek = false; mu.set_focus(ctx, sheet.search); box_enter(ctx, sheet.search, tr.query_len) }
	found := tbox(ctx, tr.query[:], &tr.query_len, T("Search keys and texts..."))
	if .CHANGE in found { texts_filter() }
	if picked := choice(ctx, slice.enumerated_array(&shown), shown[tr.show]); picked >= 0 { tr.show = Text_Show(picked); texts_filter() }
	pressed := -1
	by: mu.Rect
	for n, i in names {
		if named ? .SUBMIT in mu.button(ctx, n) : icon_button(ctx, icons[i], n) { pressed, by = i, ctx.last_rect }
	}
	by.h += 2
	switch pressed {
	case 0: open_name_dialog(.New_Text)
	case 1: check_open()
	case 2: menu_toggle(ctx, "texts_import", by)
	case 3: menu_toggle(ctx, "texts_export", by)
	}
	share_menus(ctx)
}

// ---------------- the sheet ----------------

@(private = "file")
grid :: proc(ctx: ^mu.Context) {
	rows, t := texts_rows(), tr.table
	count := len(t.languages)
	padding := ctx.style.padding
	ctx.style.padding = 0
	mu.begin_panel(ctx, "sheet", {.NO_FRAME})
	ctx.style.padding = padding
	defer mu.end_panel(ctx)
	cnt := mu.get_current_container(ctx)
	body := cnt.body
	w := max((body.w - KEYS) / i32(max(count, 1)), CELL)
	mu.layout_row(ctx, {KEYS + w * i32(count)}, HEAD + i32(len(rows)) * ROW)
	all := mu.layout_next(ctx) // most of it is out of sight: only what is seen is drawn
	mu.draw_rect(ctx, body, mu_col(C_BG_DEEP))
	chosen, _ := slice.linear_search(t.languages[:], tr.at.lang)
	sheet.page = int(body.h - HEAD) / ROW
	if sheet.look && tr.row >= 0 && chosen >= 0 { // the least it has to move
		sheet.look = false
		cnt.scroll.x = clamp(cnt.scroll.x, i32(chosen + 1) * w - (body.w - KEYS), i32(chosen) * w)
		cnt.scroll.y = clamp(cnt.scroll.y, i32(tr.row + 1) * ROW - (body.h - HEAD), i32(tr.row) * ROW)
	}

	// what is under the pointer: -1 is the line of the names, or the column of the keys
	id := mu.get_id(ctx, "cells")
	mu.update_control(ctx, id, body, {})
	row, lang := -2, -2
	if p := ctx.mouse_pos; ctx.hover_id == id {
		row = p.y < body.y + HEAD ? -1 : int(p.y - all.y - HEAD) / ROW
		lang = p.x < body.x + KEYS ? -1 : int(p.x - all.x - KEYS) / int(w)
		if row >= len(rows) { row = -2 }
		if lang >= count { lang = -2 }
	}
	left, right := ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == id, right_clicked(ctx, id)
	if (left || right) && row > -2 && lang > -2 { clicked(rows, row, lang, right) }

	place :: proc(ctx: ^mu.Context, r: mu.Rect) -> bool { return mu.check_clip(ctx, r) != .ALL }
	first := clamp(int(body.y - all.y) / ROW, 0, len(rows))
	last := clamp(int(body.y + body.h - all.y - HEAD) / ROW + 1, first, len(rows))
	mu.push_clip_rect(ctx, {body.x + KEYS, body.y + HEAD, body.w - KEYS, body.h - HEAD})
	for r, k in rows[first:last] {
		i := first + k
		e := &t.entries[r.entry]
		for c in 0 ..< count {
			at := mu.Rect{all.x + KEYS + i32(c) * w, all.y + HEAD + i32(i) * ROW, w, ROW}
			if !place(ctx, at) { continue }
			draw_cell(ctx, at, e, c, r.form, i == tr.row && c == chosen, row == i && lang == c, i % 2 == 1)
			if row == i && lang == c && text_wrong_places(e, c, r.form) { ui_tip(&ed.ui, id + mu.Id(i * count + c), at, true, places_said(e, r.form)) }
		}
	}
	mu.pop_clip_rect(ctx)

	// the keys and the names stay in sight
	mu.push_clip_rect(ctx, {body.x, body.y + HEAD, KEYS, body.h - HEAD})
	font, small := ctx.style.font, mu.Font(&ed.ui.fonts[.Small])
	middle := (ROW - ctx.text_height(font)) / 2
	for r, k in rows[first:last] {
		i := first + k
		at := mu.Rect{body.x, all.y + HEAD + i32(i) * ROW, KEYS, ROW}
		mu.draw_rect(ctx, at, mu_col(i == tr.row ? {44, 52, 74, 255} : row == i ? C_OVER : {30, 33, 42, 255}))
		room: i32 = KEYS - 16
		if r.form != "" { fw := ctx.text_width(small, r.form); room -= fw + 8; mu.draw_text(ctx, small, r.form, {at.x + KEYS - 8 - fw, at.y + middle + 1}, mu_col(C_TEXT_DIM)) }
		if k == 0 || rows[i - 1].entry != r.entry { mu.draw_text(ctx, font, fit_text(font, one_line(t.entries[r.entry].key), room), {at.x + 8, at.y + middle}, mu_col(C_TEXT)) }
	}
	mu.pop_clip_rect(ctx)
	bold := mu.Font(&ed.ui.fonts[.Bold])
	middle = (HEAD - ctx.text_height(bold)) / 2
	mu.draw_rect(ctx, {body.x, body.y, body.w, HEAD}, mu_col({38, 42, 54, 255}))
	mu.draw_text(ctx, bold, fmt.tprintf("%s (%d)", T("Key"), len(t.entries)), {body.x + 8, body.y + middle}, mu_col(C_TEXT))
	mu.push_clip_rect(ctx, {body.x + KEYS, body.y, body.w - KEYS, HEAD})
	for code, c in t.languages {
		at := mu.Rect{all.x + KEYS + i32(c) * w, body.y, w, HEAD}
		if !place(ctx, at) { continue }
		over := row == -1 && lang == c
		if over { mu.draw_rect(ctx, at, mu_col({52, 58, 74, 255})); ed.cursor = .Hand }
		if over && tr.missing[c] > 0 { ui_tip(&ed.ui, id + mu.Id(c), at, true, T("Goes to the next one that is missing")) }
		said := missing_mark(ctx, at, c)
		cw := ctx.text_width(bold, code)
		mu.draw_text(ctx, bold, code, {at.x + 8, at.y + middle}, mu_col(C_TEXT))
		mu.draw_text(ctx, small, fit_text(small, shown_line(texts_language_name(code)), w - cw - said - 28), {at.x + 16 + cw, at.y + middle + 1}, mu_col(C_TEXT_DIM))
		mu.draw_rect(ctx, {at.x, at.y, 1, at.h}, mu_col(C_BORDER))
	}
	mu.pop_clip_rect(ctx)
	mu.draw_rect(ctx, {body.x + KEYS - 1, body.y, 1, min(body.h, all.h)}, mu_col(C_EDGE))
	if len(rows) == 0 {
		text := len(t.entries) > 0 ? T("No text matches.") : T("No texts yet: Ctrl+N makes one.")
		mu.draw_text(ctx, font, text, {body.x + 8, body.y + HEAD + 10}, mu_col(C_TEXT_DIM))
	}
}

// How many texts a language lacks, at the right of its row or of its column. It gives how wide it is.
@(private = "file")
missing_mark :: proc(ctx: ^mu.Context, r: mu.Rect, column: int) -> i32 {
	if column >= len(tr.missing) { return 0 }
	if tr.missing[column] == 0 { mu.draw_icon(ctx, IC_CHECK_OK, {r.x + r.w - 22, r.y + (r.h - 14) / 2, 14, 14}, mu_col(C_OK)); return 16 }
	font := mu.Font(&ed.ui.fonts[.Small])
	text := fmt.tprintf("%d", tr.missing[column])
	w := ctx.text_width(font, text)
	mu.draw_text(ctx, font, text, {r.x + r.w - 8 - w, r.y + (r.h - ctx.text_height(font)) / 2}, mu_col({255, 140, 140, 255}))
	return w
}

@(private = "file")
clicked :: proc(rows: []Text_Row, row, lang: int, right: bool) {
	languages := tr.table.languages[:]
	if row < 0 {
		if lang < 0 { return }
		if right { open_ctx(.Language, nil, languages[lang]) } else { texts_next_missing(languages[lang], false) }
		return
	}
	key := tr.table.entries[rows[row].entry].key
	twice := !right && clicked_twice(uintptr(row << 16 | (lang + 1)))
	texts_choose({key, rows[row].form, lang >= 0 ? languages[lang] : tr.at.key != "" ? tr.at.lang : languages[0]}, twice && lang >= 0)
	if twice && lang < 0 { sheet.enter = KEY_FIELD }
	if right { open_ctx(.Text, nil, key) }
}

@(private = "file")
draw_cell :: proc(ctx: ^mu.Context, r: mu.Rect, e: ^engine.Nlf_Entry, column: int, form: string, chosen, over, odd: bool) {
	lang := tr.table.languages[column]
	text := in_a_line(chosen && sheet.writes ? sheet.draft : engine.nlf_get(e, lang, form))
	if odd { mu.draw_rect(ctx, r, mu_col({26, 29, 38, 255})) }
	switch {
	case text == "" && text_missing(e, column, form): mu.draw_rect(ctx, r, mu_col({90, 36, 40, 150}))
	case text_wrong_places(e, column, form):          mu.draw_rect(ctx, r, mu_col({110, 80, 30, 150}))
	case chosen:                                      mu.draw_rect(ctx, r, mu_col(C_ACCENT_BG))
	}
	if over && !chosen { mu.draw_rect(ctx, r, {255, 255, 255, 16}) }
	mu.draw_rect(ctx, {r.x, r.y, 1, r.h}, mu_col(C_BORDER))
	if engine.nlf_reviewed(e, lang, form) { mu.draw_rect(ctx, {r.x + 1, r.y + 4, 3, r.h - 8}, mu_col(C_OK)) }
	if chosen { mu.draw_box(ctx, r, mu_col(C_ACCENT)) }
	color := C_TEXT
	if text == "" && form != "" { // the plain text is good for every number, and not all the languages have all the forms
		text, color = text_needs(column, form) ? in_a_line(engine.nlf_get(e, lang)) : "-", {110, 118, 136, 255}
	}
	if text == "" { return }
	font := ctx.style.font
	line := shown_line(fit_text(font, text, r.w - 16))
	x := uni.has_rtl(text) ? r.x + r.w - 8 - ctx.text_width(font, line) : r.x + 8
	mu.draw_text(ctx, font, line, {x, r.y + (r.h - ctx.text_height(font)) / 2}, mu_col(color))
}

// As it is drawn, from left to right: Arabic and Hebrew are read the other way.
shown_line :: proc(line: string) -> string { return uni.visual(line) }

// To be read, not written: a \n would be in the middle of the words.
@(private = "file")
in_a_line :: proc(text: string) -> string {
	line, _ := strings.replace_all(text, "\n", " ¶ ", context.temp_allocator)
	return line
}

places_said :: proc(e: ^engine.Nlf_Entry, form: string) -> string {
	places := engine.text_places(engine.nlf_text(e, tr.table.languages[0], form))
	if len(places) == 0 { return T("The original has no {places}") }
	return fmt.tprintf(T("The original has these {places}: %s"), strings.join(places, ", ", context.temp_allocator))
}

// ---------------- the chosen cell ----------------

// The keyboard goes to the field that waits for it: not while a button of the mouse is down, or it would lose it at once.
@(private = "file")
enter :: proc(ctx: ^mu.Context, key: string) {
	if sheet.enter != key || ctx.mouse_down_bits != {} || len(ed.later) > 0 || dialog_is_open() { return }
	if field_enter(ctx, key) { sheet.enter = "" }
}

@(private = "file")
bar :: proc(ctx: ^mu.Context) {
	sheet.writes = false
	e, languages := texts_entry(), tr.table.languages[:]
	column, known := slice.linear_search(languages, tr.at.lang)
	if e == nil || !known {
		mu.layout_row(ctx, {-1}, 28)
		mu.label(ctx, T("Click a cell to edit it. Empty cells are tinted red."))
		return
	}
	name :: proc(ctx: ^mu.Context, text: string, color := C_TEXT_DIM) {
		r := mu.layout_next(ctx)
		font := mu.Font(&ed.ui.fonts[.Small])
		mu.draw_text(ctx, font, fit_text(font, text, r.w - 2), {r.x + 2, r.y + (r.h - ctx.text_height(font)) / 2}, mu_col(color))
	}

	// what it says
	at := tr.at
	mu.layout_row(ctx, {NAME, -36, 30}, 28)
	name(ctx, engine.cell_name(at.lang, at.form), C_TEXT)
	enter(ctx, CELL_FIELD)
	text, given := text_field(ctx, CELL_FIELD, engine.nlf_get(e, at.lang, at.form), lines = true, again = sheet.again)
	sheet.again = false
	if given { texts_write(at, text) } else if field_writes(ctx, CELL_FIELD) { sheet.writes = true; engine.set_text(&sheet.draft, text) }
	done := engine.nlf_reviewed(e, at.lang, at.form)
	if icon_button(ctx, IC_CHECK_OK, done ? T("Reviewed (click to undo)") : T("Mark as reviewed"), done, C_TEXT, column > 0 && engine.nlf_get(e, at.lang, at.form) != "") {
		engine.nlf_review(e, engine.cell_name(at.lang, at.form), !done)
		texts_changed()
	}

	// what the original says
	mu.layout_row(ctx, {NAME, -1}, 18)
	name(ctx, column > 0 ? languages[0] : "")
	name(ctx, column > 0 ? shown_line(in_a_line(engine.nlf_text(e, languages[0], at.form))) : T("The other languages are translated from this one"))

	// the text it belongs to
	wide := mu.get_current_container(ctx).body.w
	mu.layout_row(ctx, {NAME, max(wide / 3 - 30, 100), 40, -71, 30, 30}, 28)
	name(ctx, T("Key"))
	enter(ctx, KEY_FIELD)
	if key, changed := text_field(ctx, KEY_FIELD, e.key, lines = true); changed { texts_rename(e, key) }
	name(ctx, T("Note"))
	if said, changed := text_field(ctx, "texts.note", e.note, hint = T("For whoever translates it"), lines = true); changed { texts_note(e, said) }
	plural := engine.nlf_is_plural(e)
	if icon_button(ctx, IC_LAYERS, plural ? T("One form for every number") : T("Plural forms: one for each kind of number"), plural) { texts_set_plural(e, !plural) }
	gone := icon_button(ctx, IC_TRASH, T("Delete text"))

	used_line(ctx, e.key)
	if gone { texts_remove(e.key) }
}

// The places of the project where a text is used: a click goes there.
@(private = "file")
used_line :: proc(ctx: ^mu.Context, key: string) {
	mu.layout_row(ctx, {-1}, 22)
	r := mu.layout_next(ctx)
	font := mu.Font(&ed.ui.fonts[.Small])
	y := r.y + (r.h - ctx.text_height(font)) / 2
	mu.draw_text(ctx, font, T("Used in"), {r.x + 2, y}, mu_col(C_TEXT_DIM))
	x := r.x + NAME + ctx.style.spacing
	uses := texts_used_in(key)
	if len(uses) == 0 { mu.draw_text(ctx, font, fit_text(font, T("not found in any script or scene"), r.x + r.w - x), {x, y}, mu_col(C_TEXT_DIM)); return }
	link :: proc(ctx: ^mu.Context, x: i32, r: mu.Rect, id: mu.Id, text: string) -> (pressed: bool, at: mu.Rect) {
		font := mu.Font(&ed.ui.fonts[.Small])
		at = {x, r.y, ctx.text_width(font, text) + 12, r.h}
		mu.update_control(ctx, id, at, {})
		if ctx.hover_id == id { mu_fill_round(ctx, at, 4, mu_col(C_OVER)); ed.cursor = .Hand }
		mu.draw_text(ctx, font, text, {x + 6, r.y + (r.h - ctx.text_height(font)) / 2}, mu_col({130, 180, 255, 255}))
		return ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == id, at
	}
	for u, i in uses {
		text := use_label(u)
		if room := r.x + r.w - x - (i < len(uses) - 1 ? 40 : 0); i > 0 && ctx.text_width(font, text) + 12 > room { // the rest, in a list
			if pressed, by := link(ctx, x, r, mu.get_id(ctx, "uses"), fmt.tprintf("+%d", len(uses) - i)); pressed { menu_toggle(ctx, "texts_uses", by) }
			break
		}
		pressed, by := link(ctx, x, r, mu.get_id(ctx, fmt.tprintf("use%d", i)), text)
		if pressed { use_open(u); return }
		x += by.w
	}
	if menu_begin(ctx, "texts_uses", 260) {
		for u, i in uses {
			mu.push_id(ctx, uintptr(i))
			icon, _ := file_icon(u.file)
			chosen := menu_item(ctx, icon, use_label(u))
			mu.pop_id(ctx)
			if chosen { use_open(u); break }
		}
		menu_end(ctx)
	}
}

// ---------------- the keyboard ----------------

// Something is over the sheet, and the keys are for it.
@(private = "file")
covered :: proc() -> bool { return !texts_have_keys() || tr.table == nil || ed.settings.open || cp.open || np.open || sr.open || share_is_open() }

texts_have_keys :: proc() -> bool { return ed.tab == .Text && !sheet.away }

// A letter while nobody is writing: the chosen cell begins to be written with it.
texts_typed :: proc() {
	if !covered() && ed.ui.ctx.focus_id == 0 && texts_entry() != nil { field_enter(&ed.ui.ctx, CELL_FIELD) }
}

// true = that key was for the sheet.
texts_key :: proc(sym: SDL.Keycode) -> bool {
	ctx := &ed.ui.ctx
	if covered() { return false }
	ctrl, shift := ed.ctrl_down, ed.shift_down
	writes := field_writes(ctx, CELL_FIELD)
	if ctrl && sym == .F && !shift { sheet.seek = true; return true }
	if ctrl && sym == .N { open_name_dialog(.New_Text); return true }
	if ctx.focus_id != 0 && !writes {
		if ctx.focus_id != sheet.search { return false }
		#partial switch sym {
		case .DOWN, .RETURN, .KP_ENTER: texts_first() // down to what it has found
		case .ESCAPE:                   tr.query_len = 0; texts_filter()
		case: return false
		}
		mu.set_focus(ctx, 0)
		return true
	}
	some := texts_entry() != nil
	#partial switch sym {
	case .RETURN, .KP_ENTER, .F2:
		switch {
		case !some:            texts_first()
		case ctrl:             texts_next_missing(tr.at.lang, writes)
		case !writes:          sheet.enter = CELL_FIELD
		case sym == .F2:
		case:                  texts_step(0, shift ? -1 : 1, true)
		}
	case .TAB:      texts_step(shift ? -1 : 1, 0, writes)
	case .UP:       texts_step(0, -1, writes)
	case .DOWN:     texts_step(0, 1, writes)
	case .PAGEUP:   texts_step(0, -max(sheet.page - 1, 1), writes)
	case .PAGEDOWN: texts_step(0, max(sheet.page - 1, 1), writes)
	case .HOME, .END:
		if writes && !ctrl { return false }
		far := sym == .HOME ? -max(i32) : max(i32)
		texts_step(ctrl ? 0 : int(far), ctrl ? int(far) : 0, writes)
	case .LEFT, .RIGHT:
		if writes { return false }
		texts_step(sym == .LEFT ? -1 : 1, 0, false)
	case .DELETE, .BACKSPACE:
		if writes || !some { return false }
		texts_write(tr.at, "")
	case .C, .X:
		if writes || !some || !ctrl { return false }
		texts_copy_cell()
		if sym == .X { texts_write(tr.at, "") }
	case .V:
		if writes || !ctrl { return false }
		texts_paste()
	case: return false
	}
	return true
}

// ---------------- the list at the left ----------------

texts_side :: proc(ctx: ^mu.Context, height: i32) {
	if side_header(ctx, T("LANGUAGE FILES"), T("New language file...")) { open_name_dialog(.New_Lang, dir = "lang") }
	ready := texts_ready()
	files := texts_files()
	mu.layout_row(ctx, {-1}, clamp(i32(len(files)) * 26 + 12, 43, height * 35 / 100))
	l := long_begin(ctx, "side_lang", len(files), 26)
	if len(files) == 0 { mu.layout_row(ctx, {-1}, 26); mu.label(ctx, T("No translation file yet.")) }
	for i in l.first ..< l.last {
		f, r := files[i], long_row(l, i)
		open := ready && f.path == tr.path
		row_draw(ctx, r, IC_GLOBE, f.used ? {120, 220, 170, 255} : C_TEXT_DIM, base_name(f.path), f.used ? "" : T("not in use"), open, i == l.over)
		if open && texts_dirty() { row_unsaved(ctx, r) }
	}
	if l.over >= 0 && right_clicked(ctx, l.id) { open_ctx(.File, nil, files[l.over].path) }
	wanted := long_pressed(ctx, l) && !(ready && files[l.over].path == tr.path) ? files[l.over].path : ""
	long_end(ctx)
	if wanted != "" { texts_open(wanted) }
	if tr.table == nil { return }
	if side_header(ctx, T("LANGUAGES"), T("New language...")) { ask_language() }
	if code, ok := pick_take("texts_language"); ok { if code == "" { open_name_dialog(.New_Language) } else { texts_add_language(code) } }
	texts_rows() // what each one lacks
	mu.layout_row(ctx, {-1}, -1)
	mu.begin_panel(ctx, "side_languages")
	for code, c in tr.table.languages { language_row(ctx, code, c) }
	language_row(ctx, engine.PSEUDO_LOCALE, -1)
	mu.end_panel(ctx)
}

// A language, what it lacks, and an eye to see the scene in it.
@(private = "file")
language_row :: proc(ctx: ^mu.Context, code: string, column: int) {
	mu.layout_row(ctx, {-1}, 26)
	r := mu.layout_next(ctx)
	row, eye := mu.Rect{r.x, r.y, r.w - 28, r.h}, mu.Rect{r.x + r.w - 26, r.y, 26, r.h}
	id := mu.get_id(ctx, code)
	mu.push_id(ctx, code)
	eye_id := mu.get_id(ctx, "eye")
	mu.pop_id(ctx)
	if column >= 0 { mu.update_control(ctx, id, row, {}) }
	mu.update_control(ctx, eye_id, eye, {})
	over := ctx.hover_id == id && column >= 0
	if column >= 0 && code == tr.at.lang { mu_fill_round(ctx, row, 4, mu_col(C_ACCENT_BG)) } else if over { mu_fill_round(ctx, row, 4, mu_col(C_OVER)) }
	font, small := ctx.style.font, mu.Font(&ed.ui.fonts[.Small])
	y := r.y + (r.h - ctx.text_height(font)) / 2
	taken := column >= 0 ? missing_mark(ctx, row, column) : 0
	name := fit_text(font, column >= 0 ? shown_line(texts_language_name(code)) : T("Test language"), row.w - taken - ctx.text_width(small, code) - 34)
	mu.draw_text(ctx, font, name, {r.x + 8, y}, mu_col(column >= 0 ? C_TEXT : C_TEXT_DIM))
	mu.draw_text(ctx, small, code, {r.x + 16 + ctx.text_width(font, name), y + 1}, mu_col(C_TEXT_DIM))
	seen, over_eye := engine.i18n.locale == code, ctx.hover_id == eye_id
	if over_eye { mu_fill_round(ctx, eye, 4, mu_col({52, 58, 74, 255})) }
	mu.draw_icon(ctx, IC_EYE, {eye.x + 5, eye.y + 5, 16, 16}, mu_col(seen ? C_ACCENT : over_eye ? C_TEXT : {86, 93, 110, 255}))
	if over || over_eye { ed.cursor = .Hand }
	ui_tip(&ed.ui, eye_id, eye, over_eye, column >= 0 ? T("See the scene in this language") : T("See the scene with longer texts and accents: what does not change is not in the table"))
	pressed := ctx.mouse_pressed_bits == {.LEFT}
	if pressed && ctx.focus_id == eye_id { engine.i18n_set_locale(code) }
	if column < 0 { return }
	if right_clicked(ctx, id) { open_ctx(.Language, nil, code) }
	if !pressed || ctx.focus_id != id { return }
	if rows := texts_rows(); tr.at.key != "" { texts_choose({tr.at.key, tr.at.form, code}, false) } else if len(rows) > 0 { texts_choose({tr.table.entries[rows[0].entry].key, rows[0].form, code}, false) }
}

// Something else is looked for: other rows are seen.
@(private = "file")
texts_filter :: proc() { tr.stale, sheet.look = true, true }

@(private = "file")
ask_language :: proc() {
	codes, names := make([dynamic]string, context.temp_allocator), make([dynamic]string, context.temp_allocator)
	append(&codes, "")
	append(&names, T("Another one..."))
	known := engine.LANGUAGE_NAMES
	for l in known { if !slice.contains(tr.table.languages[:], l[0]) { append(&codes, l[0]); append(&names, l[1]) } }
	pick_named("texts_language", T("New language"), codes[:], names[:])
}

// ---------------- the menus of the right button ----------------

text_menu :: proc(ctx: ^mu.Context) {
	e := tr.table == nil ? nil : engine.nlf_find(tr.table, mn.path)
	if e == nil { return }
	plural := engine.nlf_is_plural(e)
	if menu_item(ctx, IC_PLUS, T("New text after this one..."), "Ctrl+N") { open_name_dialog(.New_Text) }
	if menu_item(ctx, IC_COPY, T("Copy its key")) { clipboard_put(e.key); set_status("Copied: %s", e.key) }
	if menu_item(ctx, IC_LAYERS, plural ? T("One form for every number") : T("Plural forms: one for each kind of number")) { texts_set_plural(e, !plural) }
	if menu_item(ctx, IC_CHECK_OK, T("Mark as reviewed in every language")) { texts_review(e.key, "", true) }
	menu_sep(ctx)
	if menu_item(ctx, IC_TRASH, T("Delete text")) { texts_remove(e.key) }
}

language_menu :: proc(ctx: ^mu.Context) {
	if tr.table == nil { return }
	code := mn.path
	i, known := slice.linear_search(tr.table.languages[:], code)
	if !known { return }
	if menu_item(ctx, IC_EYE, T("See the scene in this language"), "", engine.i18n.locale != code) { engine.i18n_set_locale(code) }
	if menu_item(ctx, IC_SEARCH, T("Next text that is missing"), "", i < len(tr.missing) && tr.missing[i] > 0) { texts_next_missing(code, false) }
	if menu_item(ctx, IC_CHECK_OK, T("Mark all its texts as reviewed"), "", i > 0) { texts_review("", code, true) }
	menu_sep(ctx)
	if menu_item(ctx, IC_RENAME, T("Its name...")) { open_name_dialog(.Language_Name, path = code, initial = texts_language_name(code)) }
	if menu_item(ctx, IC_CHEVRON_LEFT, T("Move to the left"), "", i > 0) { texts_move_language(code, -1) }
	if menu_item(ctx, IC_CHEVRON_R, T("Move to the right"), "", i < len(tr.table.languages) - 1) { texts_move_language(code, 1) }
	menu_sep(ctx)
	if menu_item(ctx, IC_TRASH, T("Remove this language"), "", len(tr.table.languages) > 1) { texts_remove_language(code) }
}
