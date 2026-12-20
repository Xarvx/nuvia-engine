package engine

// Moving translation tables in and out of Nuvia: CSV (Excel / Google Sheets), JSON, and a preview of what an import would change.
// The native format stays .nlf (docs/I18N.md); these are for handing texts to translators and tools.

import "core:encoding/json"
import "core:fmt"
import "core:slice"
import "core:strings"
import "../uni"

Cell :: struct {
	key, form, lang, text: string, // form: "" or a plural category ("one", "other"...)
	note: string,                   // only on cells with lang == "" (a note-only record)
}

Change_Kind :: enum { New_Text, New_Cell, Changed }

Change :: struct {
	cell: Cell,
	kind: Change_Kind,
	old:  string,
}

PLURAL_FORMS :: [?]string{"", "zero", "one", "two", "few", "many", "other"}

// ---------------- export ----------------

// key, form, note, then one column per language. One row per text and plural form.
nlf_rows :: proc(t: ^Nlf) -> [dynamic][]string {
	rows := make([dynamic][]string, context.temp_allocator)
	head := make([dynamic]string, context.temp_allocator)
	append(&head, "key", "form", "note")
	for l in t.languages { append(&head, l) }
	append(&rows, head[:])
	for &e in t.entries {
		for f in PLURAL_FORMS {
			any := false
			cols := make([dynamic]string, context.temp_allocator)
			append(&cols, e.key, f, f == "" ? e.note : "")
			for l in t.languages {
				k := f == "" ? l : fmt.tprintf("%s.%s", l, f)
				v, ok := e.values[k]
				if ok { any = true }
				append(&cols, v)
			}
			if any || f == "" { append(&rows, cols[:]) }
		}
	}
	return rows
}

nlf_to_csv :: proc(t: ^Nlf, sep: u8) -> string {
	sb := strings.builder_make(context.temp_allocator)
	strings.write_string(&sb, "\xEF\xBB\xBF") // Excel needs the BOM to read UTF-8
	for r in nlf_rows(t) { uni.csv_row(&sb, r, sep) }
	return strings.to_string(sb)
}

nlf_to_json :: proc(t: ^Nlf) -> string {
	sb := strings.builder_make(context.temp_allocator)
	strings.write_string(&sb, "{\n")
	for &e, i in t.entries {
		fmt.sbprintf(&sb, "  %s: {{", json_quote(e.key))
		first := true
		if e.note != "" { fmt.sbprintf(&sb, "\"_note\": %s", json_quote(e.note)); first = false }
		keys := make([dynamic]string, context.temp_allocator)
		for k in e.values { append(&keys, k) }
		slice.sort(keys[:])
		for k in keys {
			if !first { strings.write_string(&sb, ", ") }
			fmt.sbprintf(&sb, "%s: %s", json_quote(k), json_quote(e.values[k]))
			first = false
		}
		strings.write_string(&sb, i + 1 < len(t.entries) ? "},\n" : "}\n")
	}
	strings.write_string(&sb, "}\n")
	return strings.to_string(sb)
}

json_quote :: proc(s: string) -> string {
	sb := strings.builder_make(context.temp_allocator)
	strings.write_byte(&sb, '"')
	for r in s {
		switch r {
		case '"': strings.write_string(&sb, "\\\"")
		case '\\': strings.write_string(&sb, "\\\\")
		case '\n': strings.write_string(&sb, "\\n")
		case '\r': strings.write_string(&sb, "\\r")
		case '\t': strings.write_string(&sb, "\\t")
		case: if r < 0x20 { fmt.sbprintf(&sb, "\\u%04x", int(r)) } else { strings.write_rune(&sb, r) }
		}
	}
	strings.write_byte(&sb, '"')
	return strings.to_string(sb)
}

// ---------------- import: text -> cells ----------------

// CSV/TSV text -> cells. The header names the columns: `key`, optional `form`, optional `note`, every other column is a language.
cells_from_rows :: proc(rows: [][]string) -> (cells: [dynamic]Cell, langs: [dynamic]string, err: string) {
	cells = make([dynamic]Cell, context.temp_allocator)
	langs = make([dynamic]string, context.temp_allocator)
	if len(rows) < 1 { return cells, langs, "the file is empty" }
	key_c, form_c, note_c := -1, -1, -1
	lang_c := make([dynamic]int, context.temp_allocator)
	for h, i in rows[0] {
		name := strings.to_lower(strings.trim_space(h), context.temp_allocator)
		switch name {
		case "key": key_c = i
		case "form": form_c = i
		case "note": note_c = i
		case "": 
		case:
			append(&lang_c, i)
			append(&langs, name)
		}
	}
	if key_c < 0 { return cells, langs, "the first row needs a 'key' column" }
	if len(langs) == 0 { return cells, langs, "no language columns found (en, es, ...)" }
	at :: proc(r: []string, i: int) -> string { return i >= 0 && i < len(r) ? r[i] : "" }
	for r in rows[1:] {
		key := strings.trim_space(at(r, key_c))
		if key == "" { continue }
		form := strings.trim_space(at(r, form_c))
		if note_c >= 0 && at(r, note_c) != "" { append(&cells, Cell{key = key, note = at(r, note_c)}) }
		for c, li in lang_c { append(&cells, Cell{key = key, form = form, lang = langs[li], text = at(r, c)}) }
	}
	return cells, langs, ""
}

cells_from_csv :: proc(text: string) -> ([dynamic]Cell, [dynamic]string, string) {
	return cells_from_rows(uni.csv_parse(text, uni.csv_detect_sep(text)))
}

cells_from_json :: proc(text: string) -> (cells: [dynamic]Cell, langs: [dynamic]string, err: string) {
	cells = make([dynamic]Cell, context.temp_allocator)
	langs = make([dynamic]string, context.temp_allocator)
	val, jerr := json.parse(transmute([]byte)text, allocator = context.temp_allocator)
	if jerr != .None { return cells, langs, fmt.tprintf("not valid JSON (%v)", jerr) }
	obj, ok := val.(json.Object)
	if !ok { return cells, langs, "the JSON must be an object: { \"key\": { \"en\": \"...\" } }" }
	keys := make([dynamic]string, context.temp_allocator)
	for k in obj { append(&keys, k) }
	slice.sort(keys[:])
	for key in keys {
		inner, iok := obj[key].(json.Object)
		if !iok { continue }
		for k, v in inner {
			s, sok := v.(json.String)
			if !sok { continue }
			if k == "_note" { append(&cells, Cell{key = key, note = string(s)}); continue }
			lang, form := k, ""
			if d := strings.index_byte(k, '.'); d >= 0 { lang, form = k[:d], k[d + 1:] }
			seen := false
			for l in langs { if l == lang { seen = true } }
			if !seen { append(&langs, lang) }
			append(&cells, Cell{key = key, form = form, lang = lang, text = string(s)})
		}
	}
	return cells, langs, ""
}

// ---------------- preview and apply ----------------

cell_slot :: proc(c: Cell) -> string { return c.form == "" ? c.lang : fmt.tprintf("%s.%s", c.lang, c.form) }

// What importing `cells` would do to `t`. Empty cells never overwrite text (a half-filled sheet is safe to import).
plan_import :: proc(t: ^Nlf, cells: []Cell) -> [dynamic]Change {
	out := make([dynamic]Change, context.temp_allocator)
	for c in cells {
		e := nlf_find(t, c.key)
		if c.lang == "" { // note
			if e == nil || e.note != c.note { append(&out, Change{cell = c, kind = e == nil ? .New_Text : .Changed, old = e != nil ? e.note : ""}) }
			continue
		}
		if c.text == "" { continue }
		if e == nil { append(&out, Change{cell = c, kind = .New_Text}); continue }
		old, has := e.values[cell_slot(c)]
		if !has { append(&out, Change{cell = c, kind = .New_Cell}) } else if old != c.text { append(&out, Change{cell = c, kind = .Changed, old = old}) }
	}
	return out
}

apply_import :: proc(t: ^Nlf, changes: []Change, langs: []string) {
	for l in langs { nlf_add_language(t, l) }
	for ch in changes {
		c := ch.cell
		if c.lang == "" { e := nlf_ensure(t, c.key); e.note = strings.clone(c.note); continue }
		nlf_set(t, c.key, cell_slot(c), c.text)
	}
}
