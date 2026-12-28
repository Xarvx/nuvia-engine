package editor

import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:slice"
import "core:strings"
import mu "vendor:microui"
import "../engine"
import "../uni"

// What goes to a translator or to another program, and what comes back: a file (CSV, Excel, JSON, PO) or what is copied in a
// spreadsheet. What comes with keys and languages is shown before it changes anything.

@(private = "file")
OUT :: "export" // the folder where they go, which is not of the game

@(private = "file")
TABLE_FILES :: []string{".csv", ".tsv", ".json", ".xlsx", ".po", ".pot"}

share_menus :: proc(ctx: ^mu.Context) {
	if menu_begin(ctx, "texts_import", 240) {
		if menu_item(ctx, IC_FILE, T("From a file...")) { pick_table() }
		if menu_item(ctx, IC_DOWNLOAD, T("Paste cells"), "Ctrl+V") { texts_paste() }
		menu_end(ctx)
	}
	if menu_begin(ctx, "texts_export", 240) {
		menu_header(ctx, T("TO A SPREADSHEET"))
		if menu_item(ctx, IC_EXPORT, "Excel (.xlsx)") { texts_export(.Xlsx) }
		if menu_item(ctx, IC_EXPORT, "CSV (,)") { texts_export(.Csv) }
		if menu_item(ctx, IC_EXPORT, "CSV (;)") { texts_export(.Csv_Semicolon) }
		if menu_item(ctx, IC_COPY, T("Copy the rows that are shown")) { copy_rows() }
		menu_sep(ctx)
		menu_header(ctx, T("TO OTHER PROGRAMS"))
		if menu_item(ctx, IC_EXPORT, "PO (Poedit, Weblate...)") { texts_export(.Po) }
		if menu_item(ctx, IC_EXPORT, "JSON") { texts_export(.Json) }
		menu_end(ctx)
	}
	if path, ok := pick_take("texts_import"); ok && path != "" { texts_import(path) }
}

// ---------------- out ----------------

Table_Kind :: enum { Xlsx, Csv, Csv_Semicolon, Json, Po }

texts_export :: proc(kind: Table_Kind) {
	t := tr.table
	if t == nil || len(t.languages) == 0 { return }
	put :: proc(name: string, data: []byte) -> bool {
		rel := fmt.tprintf("%s/%s", OUT, name)
		os.make_directory_all(project_path(OUT))
		if engine.write_file_whole(project_path(rel), data) { return true }
		set_status("ERROR: could not write %s", rel)
		return false
	}
	name := strings.trim_suffix(base_name(tr.path), ".nlf")
	made := ""
	switch kind {
	case .Xlsx:          made = fmt.tprintf("%s.xlsx", name); if !put(made, engine.rows_to_xlsx(engine.nlf_rows(t)[:])) { return }
	case .Csv:           made = fmt.tprintf("%s.csv", name); if !put(made, transmute([]byte)engine.nlf_to_csv(t, ',')) { return }
	case .Csv_Semicolon: made = fmt.tprintf("%s.csv", name); if !put(made, transmute([]byte)engine.nlf_to_csv(t, ';')) { return }
	case .Json:          made = fmt.tprintf("%s.json", name); if !put(made, transmute([]byte)engine.nlf_to_json(t)) { return }
	case .Po: // a file for each language, and an empty one to begin another
		first := t.languages[0]
		for l in t.languages { if !put(fmt.tprintf("%s.%s.po", name, l), transmute([]byte)engine.nlf_to_po(t, l, first)) { return } }
		if !put(fmt.tprintf("%s.pot", name), transmute([]byte)engine.nlf_to_po(t, first, first, true)) { return }
		set_status("Exported %d .po files + .pot to export/", len(t.languages))
		return
	}
	set_status("Exported %s", fmt.tprintf("%s/%s", OUT, made))
}

texts_copy_cell :: proc() {
	e := texts_entry()
	if e == nil { return }
	sb := strings.builder_make(context.temp_allocator)
	uni.csv_field(&sb, engine.nlf_get(e, tr.at.lang, tr.at.form), '\t')
	clipboard_put(strings.to_string(sb))
}

// With the names of the columns, so that what is pasted back here goes to its place.
@(private = "file")
copy_rows :: proc() {
	t := tr.table
	sb := strings.builder_make(context.temp_allocator)
	line := make([dynamic]string, context.temp_allocator)
	append(&line, "key", "form")
	append(&line, ..t.languages[:])
	uni.csv_row(&sb, line[:], '\t')
	rows := texts_rows()
	for r in rows {
		e := &t.entries[r.entry]
		clear(&line)
		append(&line, e.key, r.form)
		for l in t.languages { append(&line, engine.nlf_get(e, l, r.form)) }
		uni.csv_row(&sb, line[:], '\t')
	}
	clipboard_put(strings.to_string(sb))
	set_status("Copied %d rows: paste them in Excel or Sheets", len(rows))
}

// ---------------- in ----------------

@(private = "file")
pick_table :: proc() {
	files := make([dynamic]string, context.temp_allocator)
	fits :: proc(name: string) -> bool {
		low := strings.to_lower(name, context.temp_allocator)
		for end in TABLE_FILES { if strings.has_suffix(low, end) { return true } }
		return false
	}
	infos, _ := os.read_all_directory_by_path(project_path(OUT), context.temp_allocator) // it usually comes back to where it went out
	slice.sort_by(infos, proc(a, b: os.File_Info) -> bool { return path_less(a.name, b.name) })
	for i in infos { if i.type == .Regular && fits(i.name) { append(&files, fmt.tprintf("%s/%s", OUT, i.name)) } }
	for f in ed.files { if fits(f) { append(&files, f) } }
	pick_paths("texts_import", T("Choose a .csv, .json, .xlsx or .po to import"), files[:])
}

texts_import :: proc(path: string) {
	data, ok := engine.read_file(project_path(path), context.temp_allocator)
	if !ok { set_status("cannot read %s", path); return }
	low := strings.to_lower(path, context.temp_allocator)
	switch {
	case strings.has_suffix(low, ".xlsx"): preview_open(path, engine.cells_from_xlsx(data))
	case strings.has_suffix(low, ".json"): preview_open(path, engine.cells_from_json(uni.text_of(data)))
	case strings.has_suffix(low, ".po"), strings.has_suffix(low, ".pot"):
		parts := strings.split(base_name(path), ".", context.temp_allocator) // game.es.po
		preview_open(path, engine.cells_from_po(uni.text_of(data), len(parts) >= 3 ? parts[len(parts) - 2] : "", tr.table))
	case: preview_open(path, engine.cells_from_csv(uni.text_of(data)))
	}
}

// A block of cells, from the chosen one: over the rows that are shown and the languages to its right. When its first line says
// what each column is, it goes to its place as a file does.
texts_paste :: proc() {
	text := clipboard()
	if strings.trim_space(text) == "" { set_status("There is nothing to paste"); return }
	block := uni.csv_parse(text, '\t')
	for name in block[0] {
		if !strings.equal_fold(strings.trim_space(name), "key") { continue }
		cells, langs, problem := engine.cells_from_rows(block)
		if problem != "" { break }
		preview_open(T("What was copied"), cells, langs, problem)
		return
	}
	column, found := slice.linear_search(tr.table.languages[:], tr.at.lang)
	rows := texts_rows()
	if !found || tr.row < 0 { set_status("Select a cell first"); return }
	count := 0
	for line, i in block {
		if tr.row + i >= len(rows) { break }
		r := rows[tr.row + i]
		for cell, c in line {
			if column + c >= len(tr.table.languages) { break }
			if texts_put_cell({tr.table.entries[r.entry].key, r.form, tr.table.languages[column + c]}, cell) { count += 1 }
		}
	}
	if count > 0 { texts_changed() }
	set_status("Pasted %d cells", count)
}

// ---------------- what an import would do ----------------

@(private = "file")
preview: struct {
	open:    bool,
	fresh:   bool,
	memory:  virtual.Arena, // the texts of what follows
	from:    string,
	problem: string,
	changes: [dynamic]engine.Change,
	langs:   [dynamic]string, // those that the table does not have
	counts:  [engine.Change_Kind]int,
}

share_is_open :: proc() -> bool { return preview.open }

share_close :: proc() {
	preview.open = false
	virtual.arena_destroy(&preview.memory)
	preview.from, preview.problem = "", ""
	clear(&preview.changes)
	clear(&preview.langs)
}

@(private = "file")
kept :: proc(s: string) -> string { return strings.clone(s, virtual.arena_allocator(&preview.memory)) }

@(private = "file")
preview_open :: proc(from: string, cells: [dynamic]engine.Cell, langs: [dynamic]string, problem: string) {
	share_close()
	if tr.table == nil || virtual.arena_init_growing(&preview.memory, 64 << 10) != nil { return }
	preview.open, preview.fresh, preview.counts = true, true, {}
	preview.from, preview.problem = kept(from), kept(problem)
	if problem != "" { return }
	last := ""
	for c in engine.plan_import(tr.table, cells[:]) {
		x := c
		x.cell = {kept(c.cell.key), kept(c.cell.form), kept(c.cell.lang), kept(c.cell.text), kept(c.cell.note)}
		x.old = kept(c.old)
		append(&preview.changes, x)
		if x.kind != .New_Text || x.cell.key != last { preview.counts[x.kind] += 1 } // a new text is one, however many languages it has
		if x.kind == .New_Text { last = x.cell.key }
	}
	for l in langs { if code := engine.nlf_language(tr.table, l); !slice.contains(tr.table.languages[:], code) && !slice.contains(preview.langs[:], code) { append(&preview.langs, kept(code)) } }
}

share_window :: proc(ctx: ^mu.Context, w, h: i32) {
	if !preview.open { return }
	if tr.table == nil { share_close(); return }
	title := T("Import preview")
	cnt := mu.get_container(ctx, title)
	if cnt.rect.w == 0 || preview.fresh { cnt.rect = {(w - 700) / 2, 80, 700, min(h - 140, 560)}; cnt.open = true; mu.bring_to_front(ctx, cnt) }
	preview.fresh = false
	done := !mu.begin_window(ctx, title, cnt.rect, {.NO_RESIZE, .NO_SCROLL})
	if !done {
		mu.layout_row(ctx, {-1}, 22)
		mu.label(ctx, preview.from)
		if preview.problem != "" { note(ctx, fmt.tprintf("%s: %s", T("Cannot import"), preview.problem)) } else {
			mu.label(ctx, fmt.tprintf(T("%d new texts, %d new translations, %d changed. Empty cells never overwrite anything."), preview.counts[.New_Text], preview.counts[.New_Cell], preview.counts[.Changed]))
			if len(preview.langs) > 0 { mu.label(ctx, fmt.tprintf(T("New languages: %s"), strings.join(preview.langs[:], ", ", context.temp_allocator))) }
		}
		mu.layout_row(ctx, {-1}, -38)
		preview_rows(ctx)
		mu.layout_row(ctx, {140, 140}, 30)
		something := preview.problem == "" && (len(preview.changes) > 0 || len(preview.langs) > 0)
		if something && .SUBMIT in mu.button(ctx, T("Apply")) {
			engine.apply_import(tr.table, preview.changes[:], preview.langs[:])
			set_status("Imported %d changes from %s", len(preview.changes), preview.from)
			texts_changed()
			done = true
		}
		if .SUBMIT in mu.button(ctx, something ? T("Cancel") : T("Close")) { done = true }
		mu.end_window(ctx)
	}
	if done || !cnt.open { cnt.open = false; share_close() }
}

@(private = "file")
preview_rows :: proc(ctx: ^mu.Context) {
	l := long_begin(ctx, "changes", len(preview.changes), 24)
	defer long_end(ctx)
	font, small := ctx.style.font, mu.Font(&ed.ui.fonts[.Small])
	for i in l.first ..< l.last {
		r, c := long_row(l, i), &preview.changes[i]
		y := r.y + (r.h - ctx.text_height(font)) / 2
		if i % 2 == 1 { mu.draw_rect(ctx, r, mu_col({26, 29, 38, 255})) }
		cell := c.cell.lang == "" ? T("note") : engine.cell_name(c.cell.lang, c.cell.form)
		new := one_line(c.cell.lang == "" ? c.cell.note : c.cell.text)
		sign, tint := "+", C_OK
		if c.kind == .Changed { sign, tint = "~", C_WARN }
		mu.draw_text(ctx, font, sign, {r.x + 6, y}, mu_col(tint))
		name, room := r.w * 32 / 100, r.w * 60 / 100 - 70
		mu.draw_text(ctx, font, fit_text(font, one_line(c.cell.key), name), {r.x + 22, y}, mu_col(C_TEXT))
		mu.draw_text(ctx, small, cell, {r.x + 28 + name, y + 1}, mu_col(C_TEXT_DIM))
		x := r.x + 28 + name + 70
		if c.kind == .Changed { // what it said, and what it is going to say
			was := shown_line(fit_text(font, one_line(c.old), room / 2 - 16))
			mu.draw_text(ctx, font, was, {x, y}, mu_col(C_TEXT_DIM))
			x += ctx.text_width(font, was) + 8
			mu.draw_icon(ctx, IC_CHEVRON_R, {x, r.y + 4, 16, 16}, mu_col(C_TEXT_DIM))
			x += 22
		}
		mu.draw_text(ctx, font, shown_line(fit_text(font, new, r.x + r.w - 6 - x)), {x, y}, mu_col(C_TEXT))
	}
}
