package editor

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "../engine"
import "../uni"

// The texts of the game in its languages: the .nlf files (docs/I18N.md), one of them open at a time. Here is what can be done with
// it. How it is seen is in texts_panel.odin, where each text is used and what is wrong in texts_check.odin, and what comes from
// other programs or goes to them in texts_share.odin.

Text_File :: struct { path: string, used: bool } // used = the game loads it

// A cell of the table, by its name: it goes on being the same one whatever is added, removed or hidden around it.
Text_Cell :: struct { key, form, lang: string }

Text_Row :: struct { entry: int, form: string } // of a text; with a plural, one for each form

Text_Show :: enum { All, Missing, Unreviewed, Places }

@(private = "file")
Forms :: bit_set[0 ..< len(engine.PLURAL_FORMS); u8]

Texts :: struct {
	files:     [dynamic]Text_File, // first those of the game
	files_rev: int,
	files_of:  string,             // the `translations` of the project when they were looked for
	tried:     int,                // the `files_rev` when the first one could not be opened
	path:      string,             // of the open one; "" = none
	stamp:     i64,                // when it had been written
	table:     ^engine.Nlf,
	history:   History,

	at:        Text_Cell,          // the chosen cell; without a key, none
	next:      Text_Cell,          // the one that is going to be, at the end of this frame
	moving:    bool,
	writes:    bool,               // and it will be written in
	query:     [64]u8, query_len: int,
	show:      Text_Show,
	stale:     bool,               // what follows has to be done again
	rows:      [dynamic]Text_Row,  // those that are seen
	row:       int,                // of the chosen cell; -1 = it is not among them
	needs:     [dynamic]Forms,     // which forms each language has
	missing:   [dynamic]int,       // how many cells of each language say nothing
}

tr: Texts

// ---------------- files ----------------

// The .nlf of the project, those that the game loads first.
texts_files :: proc() -> []Text_File {
	listed := engine.g.project.translations
	if tr.files_rev == ed.files_rev && tr.files_of == listed { return tr.files[:] }
	tr.files_rev = ed.files_rev
	engine.set_text(&tr.files_of, listed)
	for f in tr.files { delete(f.path) }
	clear(&tr.files)
	add :: proc(path: string, used: bool) {
		for f in tr.files { if f.path == path { return } }
		append(&tr.files, Text_File{strings.clone(path), used})
	}
	for part in strings.split_iterator(&listed, ",") {
		path := engine.normalize_path(strings.trim_space(part))
		if path != "" && file_there(path) { add(path, true) }
	}
	for path in ed.files { if file_sort(path) == .Texts { add(path, false) } }
	return tr.files[:]
}

// When there is none open, the first one. false = there is none.
texts_ready :: proc() -> bool {
	files := texts_files()
	if tr.table != nil && !file_there(tr.path) && !texts_dirty() { texts_close() } // it is no longer in the project
	if tr.table == nil && len(files) > 0 && tr.tried != ed.files_rev {
		tr.tried = ed.files_rev
		texts_open(files[0].path)
	}
	return tr.table != nil
}

texts_dirty :: proc() -> bool { return tr.table != nil && history_dirty(&tr.history) }

// Does the game load the open one?
texts_used :: proc() -> bool {
	for f in texts_files() { if f.path == tr.path { return f.used } }
	return false
}

// What was not saved is lost.
texts_close :: proc() {
	engine.nlf_free(tr.table)
	tr.table = nil
	engine.set_text(&tr.path, "")
	history_start(&tr.history, "")
	put_cell(&tr.at, {})
	tr.moving, tr.tried = false, -1
}

// Opens another file; what was written in the one there was is saved. false = it stays with that one.
texts_open :: proc(path: string) -> bool {
	if path == tr.path { return true }
	if tr.table != nil { texts_save() or_return }
	rel := strings.clone(path, context.temp_allocator)
	data, ok := engine.read_file(project_path(rel), context.temp_allocator)
	if !ok { set_status("cannot read %s", rel); return false }
	texts_close()
	engine.set_text(&tr.path, rel)
	tr.stamp = engine.file_mtime(project_path(rel))
	problems := make([dynamic]string, context.temp_allocator)
	tr.table = engine.nlf_parse(string(data), rel, &problems)
	for p in problems { log_event(.Error, "%s", p); delete(p) }
	text := engine.nlf_write(tr.table)
	defer delete(text)
	history_start(&tr.history, text)
	tr.stale = true
	return true
}

// false = it could not, and what was written is still here.
texts_save :: proc() -> bool {
	if !texts_dirty() { return true }
	os.make_directory_all(project_path(parent_dir(tr.path)))
	if !engine.write_file_whole(project_path(tr.path), transmute([]byte)tr.history.now) { set_status("ERROR: could not save %s", tr.path); return false }
	history_saved(&tr.history)
	tr.stamp = engine.file_mtime(project_path(tr.path))
	set_status("Saved %s", tr.path)
	return true
}

// The scene is seen with the texts as they are here, saved or not.
texts_show :: proc() { if tr.table != nil { engine.i18n_put(tr.path, tr.history.now) } }

// lang/<name>.nlf, with something to begin from. The game will load it.
texts_new_file :: proc(name: string) -> bool {
	rel := new_path(strings.has_prefix(strings.trim_space(name), "lang/") ? "" : "lang", name, ".nlf") or_return
	write_new(rel, "nlf = 1\nlanguages = en, es\nname.en = English\nname.es = Español\n\n[menu.start]\nnote = Button on the title screen\nen = Start\nes = Iniciar\n") or_return
	log_event(.Info, "Created %s", rel)
	scan_files()
	texts_add_to_game(rel)
	texts_open(rel)
	return true
}

// The game loads this file too.
texts_add_to_game :: proc(path: string) {
	project_look() // what another program has written there is not undone
	p := engine.g.project
	p.translations = p.translations == "" ? path : fmt.tprintf("%s, %s", p.translations, path)
	project_save(p)
}

// Its path is another one.
texts_moved :: proc(path: string) {
	if tr.table == nil || tr.path == path { return }
	engine.set_text(&tr.path, path)
	engine.set_text(&tr.table.path, path)
	tr.stamp = engine.file_mtime(project_path(path))
}

// What other programs write in them.
texts_look :: proc() {
	@(static) seen: i64
	now: i64
	for f in texts_files() { if f.used { now += engine.file_mtime(project_path(f.path)) } }
	if now != seen {
		if seen != 0 { engine.i18n_reload(engine.g.project); texts_show() }
		seen = now
	}
	if tr.table == nil { return }
	t := engine.file_mtime(project_path(tr.path))
	if t == 0 || t == tr.stamp { return }
	tr.stamp = t
	data, ok := engine.read_file(project_path(tr.path), context.temp_allocator)
	if !ok { return }
	table := engine.nlf_parse(string(data), tr.path)
	defer engine.nlf_free(table)
	text := engine.nlf_write(table)
	defer delete(text)
	if text == tr.history.now { history_saved(&tr.history); return }
	if texts_dirty() { set_status("%s has also changed outside: saving it here would undo that", tr.path); return }
	texts_put(text)
	history_step(&tr.history, text)
	history_saved(&tr.history)
	texts_show()
	set_status("%s has changed outside: this is how it is now", tr.path)
}

// ---------------- changes ----------------

// Something in the table is another thing: one step more to undo.
texts_changed :: proc() {
	tr.stale = true
	text := engine.nlf_write(tr.table)
	defer delete(text)
	if history_step(&tr.history, text) { texts_show() }
}

// Makes the table again as a text says, and goes to what is different.
texts_put :: proc(text: string) -> bool {
	old := tr.table
	tr.table = engine.nlf_parse(text, tr.path)
	tr.stale = true
	if cell, found := first_change(old, tr.table); found { texts_choose(cell, false) }
	engine.nlf_free(old)
	return true
}

@(private = "file")
first_change :: proc(old, new: ^engine.Nlf) -> (cell: Text_Cell, found: bool) {
	if len(new.languages) == 0 { return }
	lang := slice.contains(new.languages[:], tr.at.lang) ? tr.at.lang : new.languages[0]
	for &e, i in new.entries {
		was := engine.nlf_find(old, e.key)
		if was == nil { return {e.key, first_form(&e), lang}, true }
		for l in new.languages {
			for form in engine.PLURAL_FORMS {
				if engine.nlf_get(&e, l, form) != engine.nlf_get(was, l, form) || engine.nlf_reviewed(&e, l, form) != engine.nlf_reviewed(was, l, form) { return {e.key, form, l}, true }
			}
		}
		if e.note != was.note { return {e.key, first_form(&e), lang}, true }
		if len(old.entries) > len(new.entries) && old.entries[i].key != e.key { return {e.key, first_form(&e), lang}, true } // there was one here that is gone
	}
	return
}

// The first row a text has.
@(private = "file")
first_form :: proc(e: ^engine.Nlf_Entry) -> string {
	for form in engine.PLURAL_FORMS {
		for cell in e.values { if _, f := cell_parts(cell); f == form { return form } }
	}
	return ""
}

// "es.few" -> "es", "few"
@(private = "file")
cell_parts :: proc(cell: string) -> (lang, form: string) {
	dot := strings.index_byte(cell, '.')
	return dot < 0 ? cell : cell[:dot], dot < 0 ? "" : cell[dot + 1:]
}

texts_entry :: proc() -> ^engine.Nlf_Entry { return tr.table == nil || tr.at.key == "" ? nil : engine.nlf_find(tr.table, tr.at.key) }

// What a cell is going to say. true = it is not what it said.
texts_put_cell :: proc(at: Text_Cell, text: string) -> bool {
	e := engine.nlf_find(tr.table, at.key)
	if e == nil || engine.nlf_get(e, at.lang, at.form) == text { return false }
	cell := engine.cell_name(at.lang, at.form)
	if text != "" { engine.nlf_set(tr.table, at.key, cell, text); return true }
	plural := engine.nlf_is_plural(e)
	engine.nlf_set(tr.table, at.key, cell, "") // with what comes with it: what was reviewed no longer is
	engine.nlf_unset(e, cell)
	if plural && !engine.nlf_is_plural(e) { engine.nlf_set(tr.table, at.key, cell, "") } // it goes on having forms
	return true
}

texts_write :: proc(at: Text_Cell, text: string) { if texts_put_cell(at, text) { texts_changed() } }

// false = it cannot be, and the status says why.
texts_add :: proc(written: string) -> bool {
	key := many_lines(written)
	if !key_works(key) { return false }
	engine.nlf_ensure(tr.table, key, tr.at.key)
	texts_changed()
	log_event(.Add, "Added text '%s'", key)
	if len(tr.table.languages) > 0 { texts_choose({key, "", tr.table.languages[0]}, true) }
	return true
}

@(private = "file")
key_works :: proc(key: string) -> bool {
	if strings.trim_space(key) == "" { set_status("Write a name for it"); return false }
	if engine.nlf_find(tr.table, key) != nil { set_status("%s already exists", key); return false }
	return true
}

texts_rename :: proc(e: ^engine.Nlf_Entry, key: string) {
	if key == e.key || !key_works(key) { return }
	chosen := e.key == tr.at.key
	engine.nlf_rename(tr.table, e.key, key)
	if chosen { engine.set_text(&tr.at.key, key) }
	texts_changed()
	log_event(.Change, "Renamed text '%s'", key)
}

texts_note :: proc(e: ^engine.Nlf_Entry, note: string) {
	engine.set_text(&e.note, note)
	texts_changed()
}

texts_remove :: proc(key: string) {
	name := strings.clone(key, context.temp_allocator)
	chosen, row := name == tr.at.key, tr.row
	engine.nlf_remove(tr.table, name)
	texts_changed()
	log_event(.Remove, "Deleted text '%s'", name)
	if rows := texts_rows(); chosen && len(rows) > 0 { // what comes to its place
		r := rows[clamp(row, 0, len(rows) - 1)]
		texts_choose({tr.table.entries[r.entry].key, r.form, tr.at.lang}, false)
	}
}

// One form for every number, or those that each language has.
texts_set_plural :: proc(e: ^engine.Nlf_Entry, on: bool) {
	key := strings.clone(e.key, context.temp_allocator)
	engine.nlf_set_plural(tr.table, e, on)
	if on && !engine.nlf_is_plural(e) { texts_give_forms(key) }
	texts_changed()
	if tr.at.key == key { texts_choose({key, first_form(engine.nlf_find(tr.table, key)), tr.at.lang}, false) }
}

// A text that says nothing yet has a form for each kind of number of the first language.
texts_give_forms :: proc(key: string) {
	first := tr.table.languages[0]
	for form in engine.plural_rule(first).forms { engine.nlf_set(tr.table, key, engine.cell_name(first, form), "") }
}

// Marks as checked by a person what a text says in a language, or all of them. lang = "": in every language; key = "": every text.
texts_review :: proc(key, lang: string, on: bool) {
	for &e in tr.table.entries {
		if key != "" && e.key != key { continue }
		for cell, text in e.values {
			l, _ := cell_parts(cell)
			if text != "" && l != tr.table.languages[0] && (lang == "" || l == lang) { engine.nlf_review(&e, cell, on) }
		}
	}
	texts_changed()
}

// ---------------- languages ----------------

texts_add_language :: proc(written: string) -> bool {
	code := engine.lang_code(written)
	if !engine.lang_code_works(code) { set_status("'%s' is not the code of a language: es, pt-BR, zh-TW...", strings.trim_space(written)); return false }
	if slice.contains(tr.table.languages[:], code) { set_status("%s already exists", code); return false }
	engine.nlf_add_language(tr.table, code)
	texts_changed()
	log_event(.Add, "Added language '%s'", code)
	if e := texts_entry(); e != nil { texts_choose({tr.at.key, tr.at.form, code}, false) }
	return true
}

texts_name_language :: proc(code, name: string) {
	engine.nlf_name_language(tr.table, code, strings.trim_space(name))
	texts_changed()
}

texts_remove_language :: proc(code: string) {
	name := strings.clone(code, context.temp_allocator)
	engine.nlf_remove_language(tr.table, name)
	texts_changed()
	if tr.at.lang == name && len(tr.table.languages) > 0 { texts_choose({tr.at.key, tr.at.form, tr.table.languages[0]}, false) }
	set_status("Removed the language '%s' and its texts. Undo brings them back.", name)
}

// The first one is the original, and what the others lack is said in it.
texts_move_language :: proc(code: string, by: int) {
	list := tr.table.languages[:]
	i, found := slice.linear_search(list, code)
	if j := i + by; found && j >= 0 && j < len(list) { slice.swap(list, i, j); texts_changed() }
}

texts_language_name :: proc(code: string) -> string {
	if name := tr.table.names[code]; name != "" { return name }
	return engine.language_name(code)
}

// ---------------- the chosen cell ----------------

@(private = "file")
put_cell :: proc(to: ^Text_Cell, c: Text_Cell) {
	engine.set_text(&to.key, c.key)
	engine.set_text(&to.form, c.form)
	engine.set_text(&to.lang, c.lang)
}

// It is so when this frame ends: before that, the field gives its text to the cell there was. write = the keyboard goes to its field.
texts_choose :: proc(c: Text_Cell, write: bool) {
	put_cell(&tr.next, c)
	tr.moving, tr.writes = true, write
}

// Chooses the text with that key, in the language there was.
texts_go :: proc(key: string) {
	e := engine.nlf_find(tr.table, key)
	if e == nil || len(tr.table.languages) == 0 { return }
	texts_choose({key, first_form(e), slice.contains(tr.table.languages[:], tr.at.lang) ? tr.at.lang : tr.table.languages[0]}, false)
}

texts_choose_now :: proc() {
	tr.moving = false
	put_cell(&tr.at, tr.next)
	tr.stale = true // the one there was may have been seen only because it was the chosen one
}

// The first of the rows that are shown.
texts_first :: proc() {
	rows := texts_rows()
	if len(rows) == 0 || len(tr.table.languages) == 0 { return }
	lang := slice.contains(tr.table.languages[:], tr.at.lang) ? tr.at.lang : tr.table.languages[0]
	texts_choose({tr.table.entries[rows[0].entry].key, rows[0].form, lang}, false)
}

// So many languages to the right, and rows down.
texts_step :: proc(across, down: int, write: bool) {
	rows, languages := texts_rows(), tr.table.languages[:]
	if len(rows) == 0 || len(languages) == 0 { return }
	column, _ := slice.linear_search(languages, tr.at.lang)
	r := rows[tr.row < 0 ? 0 : clamp(tr.row + down, 0, len(rows) - 1)]
	texts_choose({tr.table.entries[r.entry].key, r.form, languages[clamp(max(column, 0) + across, 0, len(languages) - 1)]}, write)
}

// The next cell of a language that says nothing, after the chosen one.
texts_next_missing :: proc(lang: string, write: bool) {
	rows := texts_rows()
	column, found := slice.linear_search(tr.table.languages[:], lang)
	if !found { return }
	for i in 1 ..= len(rows) {
		r := rows[(max(tr.row, -1) + i) %% len(rows)]
		e := &tr.table.entries[r.entry]
		if text_missing(e, column, r.form) { texts_choose({e.key, r.form, lang}, write); return }
	}
	if tr.missing[column] > 0 { set_status("What is missing in '%s' is not among the rows that are shown", lang) } else { set_status("Nothing is missing in '%s'", lang) }
}

// ---------------- rows ----------------

// Does a language say nothing where it should? A plain text is good for every number.
text_missing :: proc(e: ^engine.Nlf_Entry, column: int, form: string) -> bool {
	lang := tr.table.languages[column]
	if engine.nlf_get(e, lang, form) != "" { return false }
	if form == "" { return !engine.nlf_is_plural(e) }
	return text_needs(column, form) && engine.nlf_get(e, lang) == ""
}

// Is that one of the forms of a language?
text_needs :: proc(column: int, form: string) -> bool {
	for f, i in engine.PLURAL_FORMS { if f == form { return column < len(tr.needs) && i in tr.needs[column] } }
	return false
}

// Has a translation other {places} than the original?
text_wrong_places :: proc(e: ^engine.Nlf_Entry, column: int, form: string) -> bool {
	if column == 0 { return false }
	text := engine.nlf_get(e, tr.table.languages[column], form)
	if text == "" { return false }
	original := engine.nlf_text(e, tr.table.languages[0], form)
	return original != "" && engine.places_differ(original, text, form)
}

texts_rows :: proc() -> []Text_Row {
	if !tr.stale || tr.table == nil { return tr.rows[:] }
	t := tr.table
	tr.stale, tr.row = false, -1
	clear(&tr.rows)
	resize(&tr.needs, len(t.languages))
	resize(&tr.missing, len(t.languages))
	all: Forms
	for l, c in t.languages {
		tr.needs[c], tr.missing[c] = {}, 0
		for form, i in engine.PLURAL_FORMS { if slice.contains(engine.plural_rule(l).forms, form) { tr.needs[c] += {i} } }
		all += tr.needs[c]
	}
	query := strings.trim_space(string(tr.query[:tr.query_len]))
	for &e, i in t.entries {
		found := query == "" || text_has(&e, query)
		plural := engine.nlf_is_plural(&e)
		for form, f in engine.PLURAL_FORMS {
			if !plural && form != "" { break }
			there := !plural || f in all
			if !there { for l in t.languages { there ||= engine.nlf_get(&e, l, form) != "" } }
			if !there { continue }
			wanted := tr.show == .All
			for l, c in t.languages {
				missing := text_missing(&e, c, form)
				if missing { tr.missing[c] += 1 }
				#partial switch tr.show {
				case .Missing:    wanted ||= missing
				case .Unreviewed: wanted ||= c > 0 && engine.nlf_get(&e, l, form) != "" && !engine.nlf_reviewed(&e, l, form)
				case .Places:     wanted ||= text_wrong_places(&e, c, form)
				}
			}
			chosen := e.key == tr.at.key && form == tr.at.form
			if !(found && wanted) && !chosen { continue } // what is being written does not go away
			if chosen { tr.row = len(tr.rows) }
			append(&tr.rows, Text_Row{i, form})
		}
	}
	return tr.rows[:]
}

@(private = "file")
text_has :: proc(e: ^engine.Nlf_Entry, query: string) -> bool {
	if uni.has(e.key, query) || uni.has(e.note, query) { return true }
	for _, text in e.values { if uni.has(text, query) { return true } }
	return false
}
