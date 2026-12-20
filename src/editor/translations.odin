package editor

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import mu "vendor:microui"
import "../engine"

// "Languages" workspace: a spreadsheet for the game's .nlf files (docs/I18N.md). One row per text (and plural form),
// one column per language. Click a cell to edit it in the bar above; empty cells of a language are tinted red.

Tr_Row :: struct { entry: int, suffix: string }

Tr_State :: struct {
	files:      [dynamic]string, // project-relative paths
	cur:        int,
	table:      ^engine.Nlf,
	dirty:      bool,
	scanned:    bool,
	sel_row:    int,
	sel_col:    int,
	edit_key:   string, // "key|lang|suffix" of what the edit bar shows (reload the buffer when it changes)
	edit:       [2048]u8, edit_len: int,
	note:       [512]u8, note_len: int,
	rename:     [128]u8, rename_len: int,
	filter:     [64]u8, filter_len: int,
	new_key:    [128]u8, new_key_len: int,
	new_lang:   [16]u8, new_lang_len: int,
	only_missing: bool,
	only_unrev:  bool, // rows with a translation nobody marked as reviewed
}

tr: Tr_State

PLURAL_SUFFIXES :: [?]string{"", ".zero", ".one", ".two", ".few", ".many", ".other"}

tr_scan :: proc() {
	clear(&tr.files)
	for f in strings.split(engine.g.project.translations, ",", context.temp_allocator) {
		p := strings.trim_space(f)
		if p != "" { append(&tr.files, strings.clone(p)) }
	}
	walk :: proc(dir, root: string) {
		infos, err := os.read_all_directory_by_path(dir, context.temp_allocator)
		if err != nil { return }
		for info in infos {
			if strings.has_prefix(info.name, ".") || info.name == "export" { continue }
			full, _ := filepath.join({dir, info.name}, context.temp_allocator)
			if info.type == .Directory { walk(full, root); continue }
			if strings.has_suffix(info.name, ".nlf") {
				rel, _ := strings.replace_all(full[len(root):], "\\", "/", context.temp_allocator)
				rel = strings.trim_prefix(rel, "/")
				found := false
				for x in tr.files { if x == rel { found = true; break } }
				if !found { append(&tr.files, strings.clone(rel)) }
			}
		}
	}
	walk(ed.project_dir, ed.project_dir)
	tr.scanned = true
}

tr_full :: proc(rel: string) -> string { return fmt.tprintf("%s/%s", ed.project_dir, rel) }

tr_load :: proc(i: int) {
	tr.cur = clamp(i, 0, max(len(tr.files) - 1, 0))
	tr.table, tr.dirty, tr.sel_row, tr.sel_col, tr.edit_key = nil, false, -1, -1, ""
	if len(tr.files) == 0 { return }
	data, ok := engine.read_file(tr_full(tr.files[tr.cur]), context.temp_allocator)
	if !ok { set_status("cannot read %s", tr.files[tr.cur]); return }
	warns: [dynamic]string
	warns.allocator = context.temp_allocator
	tr.table = engine.nlf_parse(string(data), tr.files[tr.cur], &warns)
	for w in warns { log_event(.Error, "%s", w) }
}

tr_save :: proc() {
	if tr.table == nil || !tr.dirty { return }
	if engine.write_file(tr_full(tr.files[tr.cur]), transmute([]byte)engine.nlf_write(tr.table)) {
		tr.dirty = false
		set_status("Saved %s", tr.files[tr.cur])
		engine.i18n_reload(engine.g.project) // the viewport previews the new texts
	} else {
		set_status("ERROR: could not save %s", tr.files[tr.cur])
	}
}

// First time: a starting file so the workspace is useful right away.
tr_create_file :: proc() { tr_create_named("game") }

// lang/<name>.nlf with a starting table; it is added to the project's translation files.
tr_create_named :: proc(name: string) {
	n := strings.trim_space(name)
	if n == "" || strings.contains(n, "..") { return }
	n = strings.trim_suffix(n, ".nlf")
	rel := strings.has_prefix(n, "lang/") ? fmt.tprintf("%s.nlf", n) : fmt.tprintf("lang/%s.nlf", n)
	os.make_directory_all(tr_full("lang"))
	body := "nlf = 1\nlanguages = en, es\nname.en = English\nname.es = Español\n\n[menu.start]\nnote = Button on the title screen\nen = Start\nes = Iniciar\n"
	if os.exists(tr_full(rel)) { set_status("%s already exists", rel) } else if !engine.write_file(tr_full(rel), transmute([]byte)body) { set_status("cannot create %s", rel); return }
	p := &engine.g.project
	if !strings.contains(p.translations, rel) {
		p.translations = strings.clone(p.translations == "" ? rel : fmt.tprintf("%s, %s", p.translations, rel))
		engine.save_project(p^)
	}
	log_event(.Add, "Created %s", rel)
	tr_scan()
	for f, i in tr.files { if f == rel { tr_load(i) } }
	engine.i18n_reload(p^)
}

tr_rows :: proc(t: ^engine.Nlf) -> []Tr_Row {
	rows := make([dynamic]Tr_Row, context.temp_allocator)
	q := strings.to_lower(string(tr.filter[:tr.filter_len]), context.temp_allocator)
	for &e, i in t.entries {
		suffixes := make([dynamic]string, context.temp_allocator)
		for s in PLURAL_SUFFIXES {
			for l in t.languages {
				if fmt.tprintf("%s%s", l, s) in e.values { append(&suffixes, s); break }
			}
		}
		if len(suffixes) == 0 { append(&suffixes, "") }
		if q != "" {
			hit := strings.contains(strings.to_lower(e.key, context.temp_allocator), q)
			if !hit { for _, v in e.values { if strings.contains(strings.to_lower(v, context.temp_allocator), q) { hit = true; break } } }
			if !hit { continue }
		}
		for s in suffixes {
			if tr.only_unrev {
				pending := false
				for l, li in t.languages {
					name := fmt.tprintf("%s%s", l, s)
					if v, ok := e.values[name]; li > 0 && ok && v != "" && !e.reviewed[name] { pending = true }
				}
				if !pending { continue }
			}
			if tr.only_missing {
				miss := false
				for l in t.languages { if v, ok := e.values[fmt.tprintf("%s%s", l, s)]; !ok || v == "" { miss = true } }
				if !miss { continue }
			}
			append(&rows, Tr_Row{i, s})
		}
	}
	return rows[:]
}

placeholder_count :: proc(s: string) -> int {
	n := 0
	for c in transmute([]u8)s { if c == '{' { n += 1 } }
	return n
}

tr_cell_value :: proc(e: ^engine.Nlf_Entry, lang, suffix: string) -> (string, bool) {
	v, ok := e.values[fmt.tprintf("%s%s", lang, suffix)]
	return v, ok
}

translations_panel :: proc(ctx: ^mu.Context, r: mu.Rect) {
	if !tr.scanned { tr_scan(); tr_load(0) }
	if !panel_window(ctx, "Languages", r, {.NO_TITLE, .NO_SCROLL}) { return }
	defer mu.end_window(ctx)

	if len(tr.files) == 0 || tr.table == nil {
		mu.layout_row(ctx, {-1}, 30)
		mu.label(ctx, T("This project has no translation file yet."))
		mu.label(ctx, T("A .nlf file is a table of texts: one block per text, one line per language. It is plain text."))
		mu.layout_row(ctx, {260, -1}, 32)
		if .SUBMIT in mu.button(ctx, T("Create lang/game.nlf")) { tr_create_file() }
		return
	}
	t := tr.table

	// ---- toolbar
	mu.layout_row(ctx, {260, 90, 90, 14, 130, -1}, 28)
	if .SUBMIT in mu.button(ctx, fmt.tprintf("%s%s", tr.files[tr.cur], tr.dirty ? " *" : "")) && len(tr.files) > 1 {
		tr_save(); tr_load((tr.cur + 1) % len(tr.files))
		return
	}
	if .SUBMIT in mu.button(ctx, T("Save")) { tr_save() }
	if .SUBMIT in mu.button(ctx, T("Reload")) { tr_load(tr.cur); return }
	mu.layout_next(ctx)
	mu.label(ctx, T("Show only missing"))
	mu.checkbox(ctx, "", &tr.only_missing)

	mu.layout_row(ctx, {240, 10, 180, 120, 10, 60, 140, -1}, 28)
	tbox(ctx, tr.filter[:], &tr.filter_len)
	if tr.filter_len == 0 && ctx.focus_id == 0 {
		rc := ctx.last_rect
		mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Small]), T("Search keys and texts..."), {rc.x + 8, rc.y + 7}, mu_col(C_TEXT_DIM))
	}
	mu.layout_next(ctx)
	tbox(ctx, tr.new_key[:], &tr.new_key_len)
	if .SUBMIT in mu.button(ctx, T("Add key")) && tr.new_key_len > 0 {
		key := string(tr.new_key[:tr.new_key_len])
		if engine.nlf_find(t, key) != nil { set_status("%s already exists", key) } else {
			engine.nlf_ensure(t, key)
			tr.dirty, tr.new_key_len = true, 0
			log_event(.Add, "Added text '%s'", key)
		}
	}
	mu.layout_next(ctx)
	tbox(ctx, tr.new_lang[:], &tr.new_lang_len)
	if .SUBMIT in mu.button(ctx, T("Add language")) && tr.new_lang_len > 0 {
		engine.nlf_add_language(t, strings.to_lower(string(tr.new_lang[:tr.new_lang_len]), context.temp_allocator))
		tr.dirty, tr.new_lang_len = true, 0
		log_event(.Add, "Added language '%s'", t.languages[len(t.languages) - 1])
	}

	// ---- exchange with other tools
	if v, ok := pick_take("tr_import"); ok { tr_import_open(v) }
	mu.layout_row(ctx, {110, 100, 100, 100, 100, 100, 110, 70, -1}, 28)
	if .SUBMIT in mu.button(ctx, T("Check texts")) { report_build() }
	if .SUBMIT in mu.button(ctx, T("Export CSV")) { tr_export(false, ',') }
	if .SUBMIT in mu.button(ctx, T("Import...")) { pick_file("tr_import", T("Choose a .csv, .json, .xlsx or .po to import"), []string{".csv", ".tsv", ".json", ".xlsx", ".po"}) }
	if .SUBMIT in mu.button(ctx, T("Export JSON")) { tr_export(true, ',') }
	if .SUBMIT in mu.button(ctx, T("Copy table")) { tr_copy_table() }
	if .SUBMIT in mu.button(ctx, T("Paste cells")) { tr_paste() }
	if .SUBMIT in mu.button(ctx, T("Export CSV (;)")) { tr_export(false, ';') }
	if tr_snapshot != "" && .SUBMIT in mu.button(ctx, T("Undo")) { tr_undo(); return }

	mu.layout_row(ctx, {110, 110, 110, -1}, 28)
	if .SUBMIT in mu.button(ctx, T("Export XLSX")) { tr_export_xlsx() }
	if .SUBMIT in mu.button(ctx, T("Export PO")) { tr_export_po() }
	mu.label(ctx, T("Only not reviewed"))
	mu.checkbox(ctx, "", &tr.only_unrev)

	// ---- preview language (what Labels show in the viewport and what Play uses is the game's own setting)
	mu.layout_row(ctx, {120, -1}, 26)
	mu.label(ctx, T("Preview language"))
	{
		widths := make([dynamic]i32, context.temp_allocator)
		for l in t.languages { append(&widths, max(text_width(&ed.ui, &ed.ui.fonts[.Sans], l) + 22, 44)) }
		append(&widths, 150, -1)
		// second row, one button per language
		mu.layout_row(ctx, widths[:], 26)
		for l in t.languages {
			cur := engine.i18n.locale == l
			prev_font := ctx.style.font
			if cur { ctx.style.font = mu.Font(&ed.ui.fonts[.Bold]) }
			if .SUBMIT in mu.button(ctx, l) { engine.i18n_set_locale(l) }
			ctx.style.font = prev_font
		}
		if .SUBMIT in mu.button(ctx, engine.i18n.locale == engine.PSEUDO_LOCALE ? T("xx (pseudo) *") : T("xx (pseudo)")) { engine.i18n_set_locale(engine.PSEUDO_LOCALE) }
	}

	rows := tr_rows(t)
	ncol := len(t.languages)

	// ---- edit bar for the selected cell
	valid := tr.sel_row >= 0 && tr.sel_row < len(rows) && tr.sel_col >= 0 && tr.sel_col < ncol
	if valid {
		row := rows[tr.sel_row]
		e := &t.entries[row.entry]
		lang := t.languages[tr.sel_col]
		id := fmt.tprintf("%s|%s|%s", e.key, lang, row.suffix)
		if id != tr.edit_key {
			tr.edit_key = strings.clone(id)
			v, _ := tr_cell_value(e, lang, row.suffix)
			set_buf(tr.edit[:], &tr.edit_len, v)
			set_buf(tr.note[:], &tr.note_len, e.note)
			set_buf(tr.rename[:], &tr.rename_len, e.key)
			usage_build(e.key)
		}
		mu.layout_row(ctx, {120, -1}, 56)
		mu.label(ctx, fmt.tprintf("%s%s", lang, row.suffix))
		ctx.style.font = mu.Font(&ed.ui.fonts[.Mono])
		if .CHANGE in tbox(ctx, tr.edit[:], &tr.edit_len) {
			engine.nlf_set(t, e.key, fmt.tprintf("%s%s", lang, row.suffix), string(tr.edit[:tr.edit_len]))
			tr.dirty = true
		}
		ctx.style.font = mu.Font(&ed.ui.fonts[.Sans])
		mu.layout_row(ctx, {120, 270, 170}, 22)
		mu.label(ctx, T("Used in"))
		if len(use_locs) == 0 {
			mu.label(ctx, T("not found in any script or scene"))
		} else {
			sb := strings.builder_make(context.temp_allocator)
			for l, i in use_locs { if i > 0 { strings.write_string(&sb, ",  ") }; strings.write_string(&sb, l) }
			mu.label(ctx, strings.to_string(sb))
		}
		if tr.sel_col > 0 {
			cell := fmt.tprintf("%s%s", lang, row.suffix)
			done := e.reviewed[cell]
			if .SUBMIT in mu.button(ctx, done ? T("Reviewed (click to undo)") : T("Mark as reviewed")) {
				if e.reviewed == nil { e.reviewed = make(map[string]bool) }
				if done { delete_key(&e.reviewed, strings.clone(cell)) } else { e.reviewed[strings.clone(cell)] = true }
				tr.dirty = true
			}
		} else { mu.layout_next(ctx) }
		mu.layout_row(ctx, {120, 300, 70, 140, 120, -1}, 28)
		mu.label(ctx, T("Key"))
		if .SUBMIT in tbox(ctx, tr.rename[:], &tr.rename_len) {
			nk := string(tr.rename[:tr.rename_len])
			if engine.nlf_rename(t, e.key, nk) { tr.dirty = true; log_event(.Change, "Renamed text '%s'", nk) } else { set_status("%s already exists", nk) }
		}
		mu.label(ctx, T("Note"))
		if .CHANGE in tbox(ctx, tr.note[:], &tr.note_len) { e.note = strings.clone(string(tr.note[:tr.note_len])); tr.dirty = true }
		if .SUBMIT in mu.button(ctx, T("Plural forms")) {
			// plain -> one + other, for every language that has a plain text
			for l in t.languages {
				if v, ok := e.values[l]; ok {
					engine.nlf_set(t, e.key, fmt.tprintf("%s.one", l), v)
					engine.nlf_set(t, e.key, fmt.tprintf("%s.other", l), v)
					delete_key(&e.values, l)
				}
			}
			tr.dirty = true
		}
		if .SUBMIT in mu.button(ctx, T("Delete text")) {
			engine.nlf_remove(t, e.key)
			tr.dirty, tr.sel_row, tr.edit_key = true, -1, ""
			return
		}
	} else {
		mu.layout_row(ctx, {-1}, 28)
		mu.label(ctx, T("Click a cell to edit it. Empty cells are tinted red."))
	}

	// ---- the table
	key_w: i32 = 230
	mu.layout_row(ctx, {-1}, -1)
	mu.begin_panel(ctx, "trtable")
	defer mu.end_panel(ctx)
	pr := mu.get_current_container(ctx).body
	avail := pr.w - key_w - 20
	col_w := max(avail / i32(max(ncol, 1)), 170)
	row_h: i32 = 26
	total_w := key_w + col_w * i32(ncol)

	mu.layout_row(ctx, {total_w}, row_h)
	hdr := mu.layout_next(ctx)
	mu.draw_rect(ctx, {hdr.x, hdr.y, total_w, hdr.h}, mu_col({38, 42, 54, 255}))
	mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Bold]), T("Key"), {hdr.x + 8, hdr.y + 4}, mu_col(C_TEXT))
	for l, c in t.languages {
		mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Bold]), fmt.tprintf("%s  %s", l, lang_name_for(t, l)), {hdr.x + key_w + i32(c) * col_w + 8, hdr.y + 4}, mu_col(C_TEXT))
	}
	for row, ri in rows {
		e := &t.entries[row.entry]
		mu.layout_row(ctx, {total_w}, row_h)
		rr := mu.layout_next(ctx)
		mu.push_id(ctx, uintptr(ri))
		first, _ := tr_cell_value(e, t.languages[0], row.suffix)
		// key column
		kr := mu.Rect{rr.x, rr.y, key_w, rr.h}
		kid := mu.get_id(ctx, "k")
		mu.update_control(ctx, kid, kr, {})
		if ri % 2 == 1 { mu.draw_rect(ctx, {rr.x, rr.y, total_w, rr.h}, mu_col({26, 29, 38, 255})) }
		if ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == kid { tr.sel_row, tr.sel_col = ri, max(tr.sel_col, 0) }
		mu.push_clip_rect(ctx, kr)
		kt := row.suffix == "" ? e.key : fmt.tprintf("%s  [%s]", e.key, row.suffix[1:])
		mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Sans]), kt, {kr.x + 8, kr.y + 4}, mu_col(C_TEXT))
		mu.pop_clip_rect(ctx)
		for l, c in t.languages {
			cr := mu.Rect{rr.x + key_w + i32(c) * col_w, rr.y, col_w, rr.h}
			cid := mu.get_id(ctx, fmt.tprintf("c%d", c))
			mu.update_control(ctx, cid, cr, {})
			v, has := tr_cell_value(e, l, row.suffix)
			sel := ri == tr.sel_row && c == tr.sel_col
			hov := ctx.hover_id == cid
			if sel { mu.draw_rect(ctx, cr, mu_col(C_ACCENT_BG)) } else if hov { mu.draw_rect(ctx, cr, mu_col({36, 40, 51, 255})) }
			if v == "" && first != "" && !sel { mu.draw_rect(ctx, {cr.x + 1, cr.y + 1, cr.w - 2, cr.h - 2}, mu_col({90, 36, 40, 120})) }
			if v != "" && first != "" && placeholder_count(v) != placeholder_count(first) && !sel {
				mu.draw_rect(ctx, {cr.x + 1, cr.y + 1, cr.w - 2, cr.h - 2}, mu_col({110, 80, 30, 120}))
			}
			if c > 0 && v != "" && e.reviewed[fmt.tprintf("%s%s", l, row.suffix)] { mu.draw_rect(ctx, {cr.x + 1, cr.y + 4, 3, cr.h - 8}, mu_col(C_OK)) }
			if ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == cid { tr.sel_row, tr.sel_col = ri, c }
			mu.push_clip_rect(ctx, mu.Rect{cr.x + 2, cr.y, cr.w - 4, cr.h})
			one_line, _ := strings.replace_all(v, "\n", " ↵ ", context.temp_allocator)
			mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Sans]), one_line, {cr.x + 8, cr.y + 4}, mu_col(has ? C_TEXT : C_TEXT_DIM))
			mu.pop_clip_rect(ctx)
			mu.draw_rect(ctx, {cr.x, cr.y, 1, cr.h}, mu_col(C_BORDER))
			if hov { ed.cursor = .Hand }
		}
		mu.pop_id(ctx)
	}
	if len(rows) == 0 {
		mu.layout_row(ctx, {-1}, 28)
		mu.label(ctx, tr.filter_len > 0 || tr.only_missing ? T("No text matches.") : T("No texts yet. Type a key above and press Add key."))
	}
}

lang_name_for :: proc(t: ^engine.Nlf, code: string) -> string {
	if n, ok := t.names[code]; ok && n != "" { return n }
	return engine.language_name(code)
}
