package engine

// XLSX and PO (gettext) for translation tables. Same cell model as CSV/JSON: see i18n_tools.odin.

import "core:encoding/xml"
import "core:fmt"
import "core:strconv"
import "core:strings"

// ---------------- XLSX ----------------

xml_escape :: proc(s: string) -> string {
	sb := strings.builder_make(context.temp_allocator)
	for r in s {
		switch r {
		case '&': strings.write_string(&sb, "&amp;")
		case '<': strings.write_string(&sb, "&lt;")
		case '>': strings.write_string(&sb, "&gt;")
		case '"': strings.write_string(&sb, "&quot;")
		case 0 ..< 9, 11, 12, 14 ..< 32: // not allowed in XML 1.0
		case: strings.write_rune(&sb, r)
		}
	}
	return strings.to_string(sb)
}

col_name :: proc(i: int) -> string {
	b: [8]u8
	n := 0
	c := i
	for {
		b[n] = u8('A' + c % 26); n += 1
		c = c / 26 - 1
		if c < 0 { break }
	}
	for j in 0 ..< n / 2 { b[j], b[n - 1 - j] = b[n - 1 - j], b[j] }
	return strings.clone(string(b[:n]), context.temp_allocator)
}

rows_to_xlsx :: proc(rows: [][]string, sheet := "Texts") -> []byte {
	z: Zip_Writer
	z.buf = make([dynamic]byte, context.temp_allocator)
	z.central = make([dynamic]byte, context.temp_allocator)
	zip_write_add(&z, "[Content_Types].xml", transmute([]byte)string(`<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/></Types>`))
	zip_write_add(&z, "_rels/.rels", transmute([]byte)string(`<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>`))
	zip_write_add(&z, "xl/workbook.xml", transmute([]byte)fmt.tprintf(`<?xml version="1.0" encoding="UTF-8" standalone="yes"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="%s" sheetId="1" r:id="rId1"/></sheets></workbook>`, xml_escape(sheet)))
	zip_write_add(&z, "xl/_rels/workbook.xml.rels", transmute([]byte)string(`<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/></Relationships>`))
	sb := strings.builder_make(context.temp_allocator)
	strings.write_string(&sb, `<?xml version="1.0" encoding="UTF-8" standalone="yes"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>`)
	for r, ri in rows {
		fmt.sbprintf(&sb, `<row r="%d">`, ri + 1)
		for c, ci in r {
			if c == "" { continue }
			fmt.sbprintf(&sb, `<c r="%s%d" t="inlineStr"><is><t xml:space="preserve">%s</t></is></c>`, col_name(ci), ri + 1, xml_escape(c))
		}
		strings.write_string(&sb, "</row>")
	}
	strings.write_string(&sb, "</sheetData></worksheet>")
	zip_write_add(&z, "xl/worksheets/sheet1.xml", transmute([]byte)strings.to_string(sb))
	return zip_write_finish(&z)
}

xml_text :: proc(doc: ^xml.Document, id: xml.Element_ID, sb: ^strings.Builder) {
	for v in doc.elements[id].value {
		switch x in v {
		case string: strings.write_string(sb, x)
		case xml.Element_ID: if doc.elements[x].kind == .Element { xml_text(doc, x, sb) }
		}
	}
}

// Text of a <si> / <is> element: every <t> inside (rich text splits it in runs); skips phonetic <rPh>.
xml_rich_text :: proc(doc: ^xml.Document, id: xml.Element_ID, sb: ^strings.Builder) {
	for v in doc.elements[id].value {
		if cid, ok := v.(xml.Element_ID); ok {
			e := doc.elements[cid]
			if e.ident == "t" { xml_text(doc, cid, sb) } else if e.ident == "r" || e.ident == "is" { xml_rich_text(doc, cid, sb) }
		}
	}
}

col_index :: proc(ref: string) -> int {
	n := 0
	for c in transmute([]u8)ref {
		if c >= 'A' && c <= 'Z' { n = n * 26 + int(c - 'A') + 1 } else if c >= 'a' && c <= 'z' { n = n * 26 + int(c - 'a') + 1 } else { break }
	}
	return n - 1
}

row_index :: proc(ref: string) -> int {
	i := 0
	for i < len(ref) && !(ref[i] >= '0' && ref[i] <= '9') { i += 1 }
	return (strconv.parse_int(ref[i:]) or_else 1) - 1
}

attrib :: proc(e: xml.Element, key: string) -> string {
	for a in e.attribs { if a.key == key { return a.val } }
	return ""
}

// First worksheet of an .xlsx as rows of text. Shared strings, inline strings and numbers are understood.
xlsx_to_rows :: proc(data: []byte) -> (rows: [dynamic][]string, err: string) {
	rows = make([dynamic][]string, context.temp_allocator)
	sheet_xml, ok := zip_read_entry(data, "xl/worksheets/sheet1.xml")
	if !ok {
		// the first sheet may have another name: use the workbook relationships only when sheet1 is missing
		return rows, "this is not an .xlsx with a first sheet (xl/worksheets/sheet1.xml)"
	}
	shared := make([dynamic]string, context.temp_allocator)
	if sst, sok := zip_read_entry(data, "xl/sharedStrings.xml"); sok {
		doc, xerr := xml.parse_bytes(sst, allocator = context.temp_allocator)
		if xerr != .None { return rows, "cannot read the shared strings" }
		for e, id in doc.elements {
			if e.ident == "si" && e.kind == .Element {
				sb := strings.builder_make(context.temp_allocator)
				xml_rich_text(doc, xml.Element_ID(id), &sb)
				append(&shared, strings.to_string(sb))
			}
		}
	}
	doc, xerr := xml.parse_bytes(sheet_xml, allocator = context.temp_allocator)
	if xerr != .None { return rows, "cannot read the sheet" }
	grid := make(map[[2]int]string, context.temp_allocator)
	max_r, max_c := -1, -1
	for e, id in doc.elements {
		if e.ident != "c" || e.kind != .Element { continue }
		ref := attrib(e, "r")
		if ref == "" { continue }
		r, c := row_index(ref), col_index(ref)
		text := ""
		kind := attrib(e, "t")
		for v in e.value {
			cid, isid := v.(xml.Element_ID)
			if !isid { continue }
			child := doc.elements[cid]
			sb := strings.builder_make(context.temp_allocator)
			switch child.ident {
			case "v":
				xml_text(doc, cid, &sb)
				if kind == "s" { idx := strconv.parse_int(strings.to_string(sb)) or_else -1; if idx >= 0 && idx < len(shared) { text = shared[idx] } } else { text = strings.to_string(sb) }
			case "is":
				xml_rich_text(doc, cid, &sb)
				text = strings.to_string(sb)
			}
		}
		_ = id
		grid[{r, c}] = text
		max_r, max_c = max(max_r, r), max(max_c, c)
	}
	for r in 0 ..= max_r {
		row := make([]string, max_c + 1, context.temp_allocator)
		for c in 0 ..= max_c { row[c] = grid[{r, c}] or_else "" }
		append(&rows, row)
	}
	return rows, ""
}

cells_from_xlsx :: proc(data: []byte) -> (cells: [dynamic]Cell, langs: [dynamic]string, err: string) {
	rows, e := xlsx_to_rows(data)
	if e != "" { return make([dynamic]Cell, context.temp_allocator), make([dynamic]string, context.temp_allocator), e }
	return cells_from_rows(rows[:])
}

// ---------------- PO (gettext) ----------------

// Plural forms of a language: the categories in gettext's msgstr[n] order, and its Plural-Forms expression.
Po_Plural :: struct { forms: []string, expr: string }

PF_OTHER := [?]string{"other"}
PF_ONE_OTHER := [?]string{"one", "other"}
PF_SLAVIC := [?]string{"one", "few", "many"}
PF_HE := [?]string{"one", "two", "other"}
PF_AR := [?]string{"zero", "one", "two", "few", "many", "other"}

po_plural :: proc(lang: string) -> Po_Plural {
	base := lang
	if d := strings.index_byte(lang, '-'); d >= 0 { base = lang[:d] }
	switch base {
	case "ja", "zh", "ko", "vi", "th", "id", "ms": return {PF_OTHER[:], "nplurals=1; plural=0;"}
	case "fr", "pt": return {PF_ONE_OTHER[:], "nplurals=2; plural=(n > 1);"}
	case "ru", "uk": return {PF_SLAVIC[:], "nplurals=3; plural=(n%10==1 && n%100!=11 ? 0 : n%10>=2 && n%10<=4 && (n%100<12 || n%100>14) ? 1 : 2);"}
	case "pl": return {PF_SLAVIC[:], "nplurals=3; plural=(n==1 ? 0 : n%10>=2 && n%10<=4 && (n%100<12 || n%100>14) ? 1 : 2);"}
	case "he": return {PF_HE[:], "nplurals=3; plural=(n==1 ? 0 : n==2 ? 1 : 2);"}
	case "ar": return {PF_AR[:], "nplurals=6; plural=(n==0 ? 0 : n==1 ? 1 : n==2 ? 2 : n%100>=3 && n%100<=10 ? 3 : n%100>=11 ? 4 : 5);"}
	}
	return {PF_ONE_OTHER[:], "nplurals=2; plural=(n != 1);"}
}

po_quote :: proc(s: string) -> string {
	sb := strings.builder_make(context.temp_allocator)
	strings.write_byte(&sb, '"')
	for r in s {
		switch r {
		case '"': strings.write_string(&sb, "\\\"")
		case '\\': strings.write_string(&sb, "\\\\")
		case '\n': strings.write_string(&sb, "\\n")
		case '\t': strings.write_string(&sb, "\\t")
		case '\r': strings.write_string(&sb, "\\r")
		case: strings.write_rune(&sb, r)
		}
	}
	strings.write_byte(&sb, '"')
	return strings.to_string(sb)
}

// One .po for `lang`. msgctxt = our key (so equal English texts with different meanings stay apart), msgid = the text of
// the fallback language, msgstr = the text in `lang`. `template` leaves every msgstr empty (a .pot).
nlf_to_po :: proc(t: ^Nlf, lang, fallback: string, template := false) -> string {
	sb := strings.builder_make(context.temp_allocator)
	pl := po_plural(lang)
	fmt.sbprintf(&sb, "msgid \"\"\nmsgstr \"\"\n\"Content-Type: text/plain; charset=UTF-8\\n\"\n\"Language: %s\\n\"\n\"Plural-Forms: %s\\n\"\n\n", lang, pl.expr)
	for &e in t.entries {
		src := fallback
		_, has_plural := e.values[fmt.tprintf("%s.other", src)]
		if !has_plural { _, has_plural = e.values[fmt.tprintf("%s.one", src)] }
		if e.note != "" { for line in strings.split_lines(e.note, context.temp_allocator) { fmt.sbprintf(&sb, "#. %s\n", line) } }
		fmt.sbprintf(&sb, "msgctxt %s\n", po_quote(e.key))
		if !has_plural {
			fmt.sbprintf(&sb, "msgid %s\nmsgstr %s\n\n", po_quote(e.values[src] or_else e.key), template ? `""` : po_quote(e.values[lang] or_else ""))
			continue
		}
		one := e.values[fmt.tprintf("%s.one", src)] or_else (e.values[fmt.tprintf("%s.other", src)] or_else e.key)
		other := e.values[fmt.tprintf("%s.other", src)] or_else one
		fmt.sbprintf(&sb, "msgid %s\nmsgid_plural %s\n", po_quote(one), po_quote(other))
		for form, i in pl.forms {
			v := template ? "" : (e.values[fmt.tprintf("%s.%s", lang, form)] or_else "")
			fmt.sbprintf(&sb, "msgstr[%d] %s\n", i, po_quote(v))
		}
		strings.write_byte(&sb, '\n')
	}
	return strings.to_string(sb)
}

po_unquote :: proc(s: string) -> string {
	t := strings.trim_space(s)
	if len(t) < 2 || t[0] != '"' { return "" }
	t = t[1:]
	if i := strings.last_index_byte(t, '"'); i >= 0 { t = t[:i] }
	sb := strings.builder_make(context.temp_allocator)
	i := 0
	for i < len(t) {
		if t[i] == '\\' && i + 1 < len(t) {
			switch t[i + 1] {
			case 'n': strings.write_byte(&sb, '\n')
			case 't': strings.write_byte(&sb, '\t')
			case 'r': strings.write_byte(&sb, '\r')
			case: strings.write_byte(&sb, t[i + 1])
			}
			i += 2
		} else { strings.write_byte(&sb, t[i]); i += 1 }
	}
	return strings.to_string(sb)
}

// A .po file as cells. The language comes from the header (`Language: es`) or from `lang_hint` (e.g. the file name).
cells_from_po :: proc(text, lang_hint: string) -> (cells: [dynamic]Cell, langs: [dynamic]string, err: string) {
	cells = make([dynamic]Cell, context.temp_allocator)
	langs = make([dynamic]string, context.temp_allocator)
	Entry :: struct { ctx, id, id_plural, note: string, strs: map[int]string, has_ctx: bool }
	entries := make([dynamic]Entry, context.temp_allocator)
	cur: Entry
	cur.strs = make(map[int]string, context.temp_allocator)
	field := ""
	idx := 0
	started := false
	flush :: proc(entries: ^[dynamic]Entry, cur: ^Entry, started: ^bool) {
		if started^ { append(entries, cur^) }
		cur^ = {}
		cur.strs = make(map[int]string, context.temp_allocator)
		started^ = false
	}
	append_to :: proc(cur: ^Entry, field: string, idx: int, s: string) {
		switch field {
		case "ctx": cur.ctx = strings.concatenate({cur.ctx, s}, context.temp_allocator)
		case "id": cur.id = strings.concatenate({cur.id, s}, context.temp_allocator)
		case "plural": cur.id_plural = strings.concatenate({cur.id_plural, s}, context.temp_allocator)
		case "str": cur.strs[idx] = strings.concatenate({cur.strs[idx] or_else "", s}, context.temp_allocator)
		}
	}
	src := text
	for line in strings.split_lines_iterator(&src) {
		l := strings.trim_space(line)
		switch {
		case l == "": flush(&entries, &cur, &started); field = ""
		case strings.has_prefix(l, "#."): note := strings.trim_space(l[2:]); cur.note = cur.note == "" ? note : strings.concatenate({cur.note, "\n", note}, context.temp_allocator); started = true
		case l[0] == '#': 
		case strings.has_prefix(l, "msgctxt"): if started && field == "str" { flush(&entries, &cur, &started) }; field = "ctx"; cur.has_ctx = true; started = true; append_to(&cur, field, 0, po_unquote(l[7:]))
		case strings.has_prefix(l, "msgid_plural"): field = "plural"; append_to(&cur, field, 0, po_unquote(l[12:]))
		case strings.has_prefix(l, "msgid"): if started && field == "str" { flush(&entries, &cur, &started) }; field = "id"; started = true; append_to(&cur, field, 0, po_unquote(l[5:]))
		case strings.has_prefix(l, "msgstr"):
			rest := l[6:]
			idx = 0
			if len(rest) > 0 && rest[0] == '[' {
				cl := strings.index_byte(rest, ']')
				if cl > 0 { idx = strconv.parse_int(rest[1:cl]) or_else 0; rest = rest[cl + 1:] }
			}
			field = "str"
			append_to(&cur, field, idx, po_unquote(rest))
		case l[0] == '"': append_to(&cur, field, idx, po_unquote(l))
		}
	}
	flush(&entries, &cur, &started)
	lang := lang_hint
	for e in entries {
		if e.id == "" && !e.has_ctx { // header
			for h in strings.split(e.strs[0] or_else "", "\n", context.temp_allocator) {
				if strings.has_prefix(h, "Language:") { if v := strings.trim_space(h[9:]); v != "" { lang = strings.clone(v, context.temp_allocator) } }
			}
		}
	}
	if lang == "" { return cells, langs, "the .po has no 'Language:' header: name the file like game.es.po" }
	lang = strings.to_lower(strings.trim_space(lang), context.temp_allocator)
	if i := strings.index_byte(lang, '_'); i >= 0 { lang = lang[:i] }
	append(&langs, lang)
	pl := po_plural(lang)
	for e in entries {
		if e.id == "" && !e.has_ctx { continue }
		key := e.has_ctx && e.ctx != "" ? e.ctx : e.id
		if e.note != "" { append(&cells, Cell{key = key, note = e.note}) }
		if e.id_plural == "" {
			append(&cells, Cell{key = key, lang = lang, text = e.strs[0] or_else ""})
		} else {
			for form, i in pl.forms { append(&cells, Cell{key = key, form = form, lang = lang, text = e.strs[i] or_else ""}) }
		}
	}
	return cells, langs, ""
}
