package editor

// "Check texts": finds the texts a project uses (Label / TouchButton text in scenes, tr("...") / tr_n("...") in scripts)
// and compares them with the open translation table: texts without a row, rows nothing uses, empty cells per language.
// Also the import preview (CSV / JSON) and one level of undo for table-wide operations.

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:unicode/utf8"
import mu "vendor:microui"
import SDL "vendor:sdl2"
import "../engine"
import "../uni"

Used_Text :: struct { key, loc: string, from_scene: bool }

// A text drawn by a scene node: used to measure translations at the real font and size.
Label_Use :: struct { key, loc, font: string, font_size: int, box_w: f32 }

Report :: struct {
	open:     bool,
	used:     [dynamic]Used_Text,
	missing:  [dynamic]Used_Text,
	unused:   [dynamic]string,
	empty:    [dynamic]string, // "es: 3 empty"
	longer:   [dynamic]string, // "key [de]: 212 px vs 140 px (box 180)"
	labels:   [dynamic]Label_Use, // every Label/TouchButton text in the scenes, with the font it is drawn with
	arm_del:  bool,
}

Import_Preview :: struct {
	open:    bool,
	source:  string,
	changes: [dynamic]engine.Change,
	langs:   [dynamic]string,
	err:     string,
}

rep: Report
imp: Import_Preview
tr_snapshot: string // the table as it was before the last bulk operation (Undo)

// ---------------- scanning ----------------

unquote_at :: proc(s: string, i: int) -> (text: string, end: int, ok: bool) {
	if i >= len(s) || (s[i] != '"' && s[i] != '\'') { return }
	q := s[i]
	sb := strings.builder_make(context.temp_allocator)
	j := i + 1
	for j < len(s) {
		c := s[j]
		if c == '\\' && j + 1 < len(s) {
			switch s[j + 1] {
			case 'n': strings.write_byte(&sb, '\n')
			case 't': strings.write_byte(&sb, '\t')
			case: strings.write_byte(&sb, s[j + 1])
			}
			j += 2
			continue
		}
		if c == q { return strings.to_string(sb), j + 1, true }
		strings.write_byte(&sb, c)
		j += 1
	}
	return
}

add_used :: proc(list: ^[dynamic]Used_Text, key, where_: string, from_scene: bool) {
	if key == "" { return }
	for u in list { if u.key == key { return } }
	append(list, Used_Text{strings.clone(key), strings.clone(where_), from_scene})
}

scan_script :: proc(rel: string, out: ^[dynamic]Used_Text) {
	data, ok := engine.read_file(project_path(rel), context.temp_allocator)
	if !ok { return }
	ln := 0
	script_src := string(data)
	for line in strings.split_lines_iterator(&script_src) {
		ln += 1
		t := strings.trim_space(line)
		if strings.has_prefix(t, "#") { continue }
		i := 0
		for i < len(line) {
			at := -1
			for call in ([]string{"tr_n(", "tr("}) {
				if strings.has_prefix(line[i:], call) && (i == 0 || !is_ident_char(line[i - 1])) { at = i + len(call); break }
			}
			if at < 0 { i += 1; continue }
			k := at
			for k < len(line) && line[k] == ' ' { k += 1 }
			if text, end, ok2 := unquote_at(line, k); ok2 { add_used(out, text, fmt.tprintf("%s:%d", rel, ln), false); i = end } else { i = at }
		}
	}
}

scan_scene :: proc(rel: string, out: ^[dynamic]Used_Text, labels: ^[dynamic]Label_Use = nil) {
	data, ok := engine.read_file(project_path(rel), context.temp_allocator)
	if !ok { return }
	kind := ""
	text, text_line := "", 0
	no_tr := false
	font, font_size, box_w := "", 16, f32(0)
	flush :: proc(rel, kind, text: string, line: int, no_tr: bool, out: ^[dynamic]Used_Text, labels: ^[dynamic]Label_Use, font: string, font_size: int, box_w: f32) {
		if (kind == "Label" || kind == "TouchButton") && text != "" && !no_tr {
			add_used(out, text, fmt.tprintf("%s:%d", rel, line), true)
			if labels != nil { append(labels, Label_Use{strings.clone(text), strings.clone(fmt.tprintf("%s:%d", rel, line)), strings.clone(font), font_size, box_w}) }
		}
	}
	ln := 0
	src := string(data)
	for line in strings.split_lines_iterator(&src) {
		ln += 1
		t := strings.trim_space(line)
		if strings.has_prefix(t, "[") {
			flush(rel, kind, text, text_line, no_tr, out, labels, font, font_size, box_w)
			kind, text, no_tr = "", "", false
			font, font_size, box_w = "", 16, 0
			if cl := strings.index_byte(t, ']'); cl > 1 { kind = t[1:cl] }
			continue
		}
		eq := strings.index_byte(t, '=')
		if eq < 0 { continue }
		name, val := strings.trim_space(t[:eq]), strings.trim_space(t[eq + 1:])
		if name == "text" { if s, _, ok2 := unquote_at(val, 0); ok2 { text, text_line = s, ln } }
		if name == "translate" && (val == "false" || val == "0") { no_tr = true }
		if name == "font" { if s, _, ok2 := unquote_at(val, 0); ok2 { font = s } }
		if name == "font_size" { font_size = strconv.parse_int(val) or_else 16 }
		if name == "size" && strings.has_prefix(val, "Vec2(") { // Vec2(w, h): the box a Label aligns its text in
			inner := strings.trim_suffix(val[5:], ")")
			if c := strings.index_byte(inner, ','); c > 0 { box_w = strconv.parse_f32(strings.trim_space(inner[:c])) or_else 0 }
		}
	}
	flush(rel, kind, text, text_line, no_tr, out, labels, font, font_size, box_w)
}

// Width in pixels of the widest line of `text` in a game font.
text_px :: proc(f: ^engine.Font, text: string) -> f32 {
	w: f32
	for line in strings.split(text, "\n", context.temp_allocator) { w = max(w, engine.line_width(f, line)) }
	return w
}

// Compares the project with the open table.
report_build :: proc() {
	clear(&rep.used); clear(&rep.missing); clear(&rep.unused); clear(&rep.empty); clear(&rep.longer); clear(&rep.labels)
	rep.arm_del = false
	for f in ed.files {
		if strings.has_suffix(f, ".ks") { scan_script(f, &rep.used) } else if strings.has_suffix(f, ".nscn") { scan_scene(f, &rep.used, &rep.labels) }
	}
	t := tr.table
	if t == nil { return }
	for u in rep.used {
		if engine.nlf_find(t, u.key) == nil && !engine.i18n_has_key(u.key) { append(&rep.missing, u) }
	}
	used_set := make(map[string]bool, context.temp_allocator)
	for u in rep.used { used_set[u.key] = true }
	for e in t.entries { if !(e.key in used_set) { append(&rep.unused, e.key) } }
	slice.sort(rep.unused[:])
	for l in t.languages {
		n := 0
		for &e in t.entries {
			has := false
			for s in engine.PLURAL_FORMS {
				if v, ok := e.values[s == "" ? l : fmt.tprintf("%s.%s", l, s)]; ok && v != "" { has = true; break }
			}
			if !has { n += 1 }
		}
		if n > 0 { append(&rep.empty, fmt.aprintf("%s: %d empty", l, n)) }
	}
	// Translations that do not fit: measured at the real font and size of every Label (what the player would see). A Label with
	// a box (size.x) overflows when the text becomes wider than the box; one without grows, so it is compared with the original.
	base_lang := engine.g.project.fallback_locale != "" ? engine.g.project.fallback_locale : (len(t.languages) > 0 ? t.languages[0] : "")
	screen_w := f32(engine.g.project.width)
	for lb in rep.labels {
		e := engine.nlf_find(t, lb.key)
		if e == nil { continue }
		base := e.values[base_lang] or_else lb.key
		font := engine.get_font(lb.font, lb.font_size)
		bw := text_px(font, base)
		for l in t.languages {
			if l == base_lang { continue }
			v := e.values[l] or_else ""
			if v == "" { continue }
			w := text_px(font, v)
			why := ""
			if lb.box_w > 0 { if w > lb.box_w && bw <= lb.box_w { why = fmt.aprintf("%.0f px, box %.0f", w, lb.box_w) } }
			else if w > screen_w * 0.9 && bw <= screen_w * 0.9 { why = fmt.aprintf("%.0f px, screen %.0f", w, screen_w) }
			else if w > bw * 1.4 && w - bw > 24 { why = fmt.aprintf("%.0f px vs %.0f px", w, bw) }
			if why != "" { append(&rep.longer, fmt.aprintf("%s [%s]: %s", short(e.key, 24), l, why)) }
		}
	}
	// texts only used from scripts: no font known, compared by characters
	in_labels := make(map[string]bool, context.temp_allocator)
	for lb in rep.labels { in_labels[lb.key] = true }
	for &e in t.entries {
		if e.key in in_labels { continue }
		base, ok := e.values[base_lang]
		bn := utf8.rune_count_in_string(base)
		if !ok || bn < 8 { continue }
		for l in t.languages {
			if l == base_lang || l == "ja" || l == "zh" || l == "ko" { continue } // CJK text is shorter by nature
			v := e.values[l] or_else ""
			n := utf8.rune_count_in_string(v)
			if f32(n) > f32(bn) * 1.4 { append(&rep.longer, fmt.aprintf("%s [%s]: %d vs %d chars", short(e.key, 24), l, n, bn)) }
		}
	}
	rep.open = true
}

// ---------------- undo for bulk operations ----------------

tr_remember :: proc() { if tr.table != nil { delete(tr_snapshot); tr_snapshot = strings.clone(engine.nlf_write(tr.table)) } }

tr_undo :: proc() {
	if tr_snapshot == "" || tr.table == nil { return }
	warns: [dynamic]string
	warns.allocator = context.temp_allocator
	tr.table = engine.nlf_parse(tr_snapshot, tr.files[tr.cur], &warns)
	tr.dirty, tr.edit_key = true, ""
	delete(tr_snapshot)
	tr_snapshot = ""
	set_status("Undone")
}

// ---------------- export / import ----------------

tr_export :: proc(json_fmt: bool, sep: u8) {
	if tr.table == nil { return }
	base := strings.trim_suffix(tr.files[tr.cur][strings.last_index_byte(tr.files[tr.cur], '/') + 1:], ".nlf")
	ext := json_fmt ? "json" : (sep == ';' ? "csv" : "csv")
	rel := fmt.tprintf("export/%s.%s", base, ext)
	os.make_directory_all(project_path("export"))
	text := json_fmt ? engine.nlf_to_json(tr.table) : engine.nlf_to_csv(tr.table, sep)
	if engine.write_file(project_path(rel), transmute([]byte)text) {
		set_status("Exported %s", rel)
		log_event(.Add, "Exported texts to %s", rel)
	} else { set_status("ERROR: could not write %s", rel) }
}

tr_export_xlsx :: proc() {
	if tr.table == nil { return }
	base := strings.trim_suffix(tr.files[tr.cur][strings.last_index_byte(tr.files[tr.cur], '/') + 1:], ".nlf")
	rel := fmt.tprintf("export/%s.xlsx", base)
	os.make_directory_all(project_path("export"))
	if engine.write_file(project_path(rel), engine.rows_to_xlsx(engine.nlf_rows(tr.table)[:])) {
		set_status("Exported %s", rel)
		log_event(.Add, "Exported texts to %s", rel)
	} else { set_status("ERROR: could not write %s", rel) }
}

// One .po per language (game.es.po ...) plus a template (game.pot) with every msgstr empty.
tr_export_po :: proc() {
	t := tr.table
	if t == nil || len(t.languages) == 0 { return }
	base := strings.trim_suffix(tr.files[tr.cur][strings.last_index_byte(tr.files[tr.cur], '/') + 1:], ".nlf")
	fallback := engine.g.project.fallback_locale != "" ? engine.g.project.fallback_locale : t.languages[0]
	os.make_directory_all(project_path("export"))
	n := 0
	for l in t.languages {
		if engine.write_file(project_path(fmt.tprintf("export/%s.%s.po", base, l)), transmute([]byte)engine.nlf_to_po(t, l, fallback)) { n += 1 }
	}
	engine.write_file(project_path(fmt.tprintf("export/%s.pot", base)), transmute([]byte)engine.nlf_to_po(t, fallback, fallback, true))
	set_status("Exported %d .po files + .pot to export/", n)
	log_event(.Add, "Exported %d .po files to export/", n)
}

tr_import_open :: proc(path: string) {
	imp = {}
	imp.source = strings.clone(path)
	data, ok := engine.read_file(project_path(path), context.temp_allocator)
	if !ok { imp.err = "cannot read the file"; imp.open = true; return }
	is_xlsx := strings.has_suffix(path, ".xlsx")
	is_po := strings.has_suffix(path, ".po") || strings.has_suffix(path, ".pot")
	cells: [dynamic]engine.Cell
	langs: [dynamic]string
	err: string
	switch {
	case is_xlsx: cells, langs, err = engine.cells_from_xlsx(data)
	case is_po:
		hint := ""
		parts := strings.split(path[strings.last_index_byte(path, '/') + 1:], ".", context.temp_allocator) // game.es.po
		if len(parts) >= 3 { hint = parts[len(parts) - 2] }
		cells, langs, err = engine.cells_from_po(string(data), hint)
	case strings.has_suffix(path, ".json"): cells, langs, err = engine.cells_from_json(string(data))
	case: cells, langs, err = engine.cells_from_csv(string(data))
	}
	imp.err = strings.clone(err)
	if err == "" && tr.table != nil {
		plan := engine.plan_import(tr.table, cells[:]) // lives in the temp allocator: copy everything the window keeps
		for l in langs { append(&imp.langs, strings.clone(l)) }
		for ch in plan {
			c := ch
			c.cell.key, c.cell.text, c.cell.note = strings.clone(c.cell.key), strings.clone(c.cell.text), strings.clone(c.cell.note)
			c.cell.lang, c.cell.form, c.old = strings.clone(c.cell.lang), strings.clone(c.cell.form), strings.clone(c.old)
			append(&imp.changes, c)
		}
	}
	imp.open = true
}

// ---------------- copy / paste (Excel, Sheets: tab separated) ----------------

tr_copy_table :: proc() {
	t := tr.table
	if t == nil { return }
	sb := strings.builder_make(context.temp_allocator)
	for row in tr_rows(t) {
		e := &t.entries[row.entry]
		fields := make([dynamic]string, context.temp_allocator)
		append(&fields, row.suffix == "" ? e.key : fmt.tprintf("%s [%s]", e.key, row.suffix[1:]))
		for l in t.languages { v, _ := tr_cell_value(e, l, row.suffix); append(&fields, v) }
		for f, i in fields {
			if i > 0 { strings.write_byte(&sb, '\t') }
			if strings.contains_any(f, "\t\n\"") { strings.write_byte(&sb, '"'); esc, _ := strings.replace_all(f, "\"", "\"\"", context.temp_allocator)
				strings.write_string(&sb, esc); strings.write_byte(&sb, '"') } else { strings.write_string(&sb, f) }
		}
		strings.write_byte(&sb, '\n')
	}
	SDL.SetClipboardText(strings.clone_to_cstring(strings.to_string(sb), context.temp_allocator))
	set_status("Table copied (paste it in Excel or Sheets)")
}

// Pastes a block of cells starting at the selected one (columns after the key: languages).
tr_paste :: proc() {
	t := tr.table
	if t == nil || tr.sel_row < 0 || tr.sel_col < 0 { set_status("Select a cell first"); return }
	clip := SDL.GetClipboardText()
	if clip == nil { return }
	defer SDL.free(rawptr(clip))
	rows := tr_rows(t)
	block := uni.csv_parse(string(clip), '\t')
	tr_remember()
	n := 0
	for r, ri in block {
		if tr.sel_row + ri >= len(rows) { break }
		row := rows[tr.sel_row + ri]
		e := &t.entries[row.entry]
		for cell, ci in r {
			if tr.sel_col + ci >= len(t.languages) { break }
			engine.nlf_set(t, e.key, fmt.tprintf("%s%s", t.languages[tr.sel_col + ci], row.suffix), cell)
			n += 1
		}
	}
	tr.dirty, tr.edit_key = true, ""
	set_status("Pasted %d cells", n)
}

// ---------------- the two floating windows ----------------

short :: proc(s: string, n: int) -> string {
	one, _ := strings.replace_all(s, "\n", " ", context.temp_allocator)
	if len(one) <= n { return one }
	return fmt.tprintf("%s...", one[:n])
}

text_check_windows :: proc(ctx: ^mu.Context, w, h: i32) {
	t := tr.table
	if rep.open && t != nil {
		cnt := mu.get_container(ctx, T("Check texts"))
		if cnt.rect.w == 0 || !cnt.open { cnt.rect = {(w - 620) / 2, 80, 620, min(h - 140, 560)}; cnt.open = true }
		if mu.begin_window(ctx, T("Check texts"), cnt.rect, {.NO_RESIZE}) {
			mu.layout_row(ctx, {-1}, 24)
			mu.label(ctx, fmt.tprintf(T("%d texts found in scenes and scripts; the table has %d."), len(rep.used), len(t.entries)))
			mu.layout_row(ctx, {-1}, 26)
			mu.label(ctx, fmt.tprintf(T("WITHOUT A ROW IN THE TABLE (%d)"), len(rep.missing)))
			for u, i in rep.missing { if i >= 8 { break }; mu.layout_row(ctx, {-1}, 22); mu.label(ctx, fmt.tprintf("%s   (%s)", short(u.key, 46), u.loc)) }
			if len(rep.missing) > 8 { mu.layout_row(ctx, {-1}, 22); mu.label(ctx, fmt.tprintf(T("... and %d more"), len(rep.missing) - 8)) }
			if len(rep.missing) > 0 {
				mu.layout_row(ctx, {260, -1}, 30)
				if .SUBMIT in mu.button(ctx, fmt.tprintf(T("Add %d texts to the table"), len(rep.missing))) {
					tr_remember()
					for u in rep.missing {
						e := engine.nlf_ensure(t, u.key)
						_ = e
						if u.from_scene && len(t.languages) > 0 { engine.nlf_set(t, u.key, t.languages[0], u.key) }
					}
					tr.dirty = true
					log_event(.Add, "Added %d texts found in the project", len(rep.missing))
					report_build()
				}
			}
			mu.layout_row(ctx, {-1}, 26)
			mu.label(ctx, fmt.tprintf(T("IN THE TABLE BUT NOT FOUND IN SCENES OR SCRIPTS (%d)"), len(rep.unused)))
			mu.layout_row(ctx, {-1}, 22)
			mu.label(ctx, T("A script that builds the key at run time (tr(name)) cannot be seen here: check before deleting."))
			for k, i in rep.unused { if i >= 8 { break }; mu.layout_row(ctx, {-1}, 22); mu.label(ctx, short(k, 60)) }
			if len(rep.unused) > 8 { mu.layout_row(ctx, {-1}, 22); mu.label(ctx, fmt.tprintf(T("... and %d more"), len(rep.unused) - 8)) }
			if len(rep.unused) > 0 {
				mu.layout_row(ctx, {260, -1}, 30)
				if .SUBMIT in mu.button(ctx, rep.arm_del ? T("Click again to delete them") : fmt.tprintf(T("Delete %d unused texts"), len(rep.unused))) {
					if rep.arm_del {
						tr_remember()
						for k in rep.unused { engine.nlf_remove(t, k) }
						tr.dirty, tr.sel_row, tr.edit_key = true, -1, ""
						log_event(.Change, "Deleted %d unused texts", len(rep.unused))
						report_build()
					} else { rep.arm_del = true }
				}
			}
			mu.layout_row(ctx, {-1}, 26)
			mu.label(ctx, T("EMPTY TEXTS BY LANGUAGE"))
			if len(rep.empty) == 0 { mu.layout_row(ctx, {-1}, 22); mu.label(ctx, T("Every language is complete.")) }
			for s in rep.empty { mu.layout_row(ctx, {-1}, 22); mu.label(ctx, s) }
			if len(rep.longer) > 0 {
				mu.layout_row(ctx, {-1}, 26)
				mu.label(ctx, fmt.tprintf(T("WIDER THAN THEIR BOX, OR 140%% OF THE ORIGINAL (%d): may not fit"), len(rep.longer)))
				for s, i in rep.longer { if i >= 6 { break }; mu.layout_row(ctx, {-1}, 22); mu.label(ctx, s) }
				if len(rep.longer) > 6 { mu.layout_row(ctx, {-1}, 22); mu.label(ctx, fmt.tprintf(T("... and %d more"), len(rep.longer) - 6)) }
			}
			mu.layout_row(ctx, {120, 120, -1}, 30)
			if .SUBMIT in mu.button(ctx, T("Check again")) { report_build() }
			if .SUBMIT in mu.button(ctx, T("Close")) { rep.open = false; cnt.open = false }
			mu.end_window(ctx)
		}
		if !cnt.open { rep.open = false }
	}
	if imp.open {
		cnt := mu.get_container(ctx, T("Import preview"))
		if cnt.rect.w == 0 || !cnt.open { cnt.rect = {(w - 640) / 2, 90, 640, min(h - 160, 520)}; cnt.open = true }
		if mu.begin_window(ctx, T("Import preview"), cnt.rect, {.NO_RESIZE}) {
			mu.layout_row(ctx, {-1}, 24)
			mu.label(ctx, imp.source)
			if imp.err != "" {
				mu.layout_row(ctx, {-1}, 26); mu.label(ctx, fmt.tprintf("%s: %s", T("Cannot import"), T(imp.err)))
			} else {
				nt, nc, ch := 0, 0, 0
				seen_new := make(map[string]bool, context.temp_allocator)
				for c in imp.changes {
					switch c.kind {
					case .New_Text: if !(c.cell.key in seen_new) { seen_new[c.cell.key] = true; nt += 1 }
					case .New_Cell: nc += 1
					case .Changed:  ch += 1
					}
				}
				mu.layout_row(ctx, {-1}, 24)
				mu.label(ctx, fmt.tprintf(T("%d new texts, %d new translations, %d changed. Empty cells never overwrite anything."), nt, nc, ch))
				for c, i in imp.changes {
					if i >= 12 { break }
					mu.layout_row(ctx, {-1}, 22)
					tag := c.kind == .Changed ? "~" : "+"
					if c.cell.lang == "" {
						mu.label(ctx, fmt.tprintf("%s %s [%s]: %s", tag, short(c.cell.key, 28), T("note"), short(c.cell.note, 40)))
					} else if c.kind == .Changed {
						mu.label(ctx, fmt.tprintf("%s %s [%s]: %s  ->  %s", tag, short(c.cell.key, 24), engine.cell_slot(c.cell), short(c.old, 22), short(c.cell.text, 22)))
					} else { mu.label(ctx, fmt.tprintf("%s %s [%s]: %s", tag, short(c.cell.key, 28), engine.cell_slot(c.cell), short(c.cell.text, 40))) }
				}
				if len(imp.changes) > 12 { mu.layout_row(ctx, {-1}, 22); mu.label(ctx, fmt.tprintf(T("... and %d more"), len(imp.changes) - 12)) }
				mu.layout_row(ctx, {160, 120, -1}, 32)
				if .SUBMIT in mu.button(ctx, T("Apply")) && len(imp.changes) > 0 && tr.table != nil {
					tr_remember()
					engine.apply_import(tr.table, imp.changes[:], imp.langs[:])
					tr.dirty, tr.edit_key = true, ""
					log_event(.Change, "Imported %d changes from %s", len(imp.changes), imp.source)
					imp.open = false; cnt.open = false
				}
			}
			mu.layout_row(ctx, {160, 120, -1}, 32)
			if .SUBMIT in mu.button(ctx, T("Cancel")) { imp.open = false; cnt.open = false }
			mu.end_window(ctx)
		}
		if !cnt.open { imp.open = false }
	}
}

// Where a key is used: every script (`tr("key")`, `tr_n`) and scene (Label text, TouchButton) that mentions it, as `file:line`.
// Rebuilt when another cell is selected, so it follows edits without scanning on every frame.
use_locs: [dynamic]string

usage_build :: proc(key: string) {
	for l in use_locs { delete(l) }
	clear(&use_locs)
	for f in ed.files {
		tmp := make([dynamic]Used_Text, context.temp_allocator)
		if strings.has_suffix(f, ".ks") { scan_script(f, &tmp) } else if strings.has_suffix(f, ".nscn") { scan_scene(f, &tmp) } else { continue }
		for u in tmp { if u.key == key { append(&use_locs, strings.clone(u.loc)) } }
	}
}
