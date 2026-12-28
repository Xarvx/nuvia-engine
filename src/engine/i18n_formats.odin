package engine

// XLSX and PO (gettext) for translation tables. Same cell model as CSV/JSON: see i18n_tools.odin.

import "core:fmt"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:unicode/utf8"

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
	z: Zip
	z.buf = make([dynamic]byte, context.temp_allocator)
	z.index = make([dynamic]byte, context.temp_allocator)
	zip_add(&z, "[Content_Types].xml", transmute([]byte)string(`<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/></Types>`))
	zip_add(&z, "_rels/.rels", transmute([]byte)string(`<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>`))
	zip_add(&z, "xl/workbook.xml", transmute([]byte)fmt.tprintf(`<?xml version="1.0" encoding="UTF-8" standalone="yes"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="%s" sheetId="1" r:id="rId1"/></sheets></workbook>`, xml_escape(sheet)))
	zip_add(&z, "xl/_rels/workbook.xml.rels", transmute([]byte)string(`<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/></Relationships>`))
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
	zip_add(&z, "xl/worksheets/sheet1.xml", transmute([]byte)strings.to_string(sb))
	all, _ := zip_end(&z)
	return all
}

// A tag of an XML text, or what is between two of them.
Xml_Piece :: struct {
	kind:    enum u8 { Text, Open, Close },
	name:    string, // without what goes before ':'
	attribs: string,
	text:    string,
	empty:   bool, // <t/>: nobody closes it
	plain:   bool, // CDATA: '&' is just '&'
}

// The next piece from `at` on. Comments and declarations are nothing. Whatever is wrong in the text, it ends.
xml_next :: proc(src: string, at: ^int) -> (p: Xml_Piece, more: bool) {
	upto :: proc(src: string, at: ^int, from: int, mark: string) -> string { // what there is up to `mark`, which is left behind
		rest := src[min(at^ + from, len(src)):]
		end := strings.index(rest, mark)
		if end < 0 { at^ = len(src); return rest }
		at^ = min(at^ + from + end + len(mark), len(src))
		return rest[:end]
	}
	for at^ < len(src) {
		rest := src[at^:]
		switch {
		case rest[0] != '<':
			end := strings.index_byte(rest, '<')
			if end < 0 { end = len(rest) }
			at^ += end
			return {kind = .Text, text = rest[:end]}, true
		case strings.has_prefix(rest, "<!--"): upto(src, at, 4, "-->")
		case strings.has_prefix(rest, "<![CDATA["): return {kind = .Text, text = upto(src, at, 9, "]]>"), plain = true}, true
		case strings.has_prefix(rest, "<!"), strings.has_prefix(rest, "<?"): upto(src, at, 1, ">")
		case:
			end := 1
			quote: u8
			for ; end < len(rest) && (quote != 0 || rest[end] != '>'); end += 1 { // a '>' between quotes does not close it
				if c := rest[end]; quote != 0 { if c == quote { quote = 0 } } else if c == '"' || c == '\'' { quote = c }
			}
			at^ += min(end + 1, len(rest))
			tag := rest[1:end]
			p.kind = .Open
			if strings.has_prefix(tag, "/") { p.kind = .Close; tag = tag[1:] }
			if strings.has_suffix(tag, "/") { p.empty = true; tag = tag[:len(tag) - 1] }
			stop := strings.index_any(tag, " \t\r\n")
			if stop < 0 { stop = len(tag) }
			p.name, p.attribs = tag[:stop], tag[stop:]
			if i := strings.index_byte(p.name, ':'); i >= 0 { p.name = p.name[i + 1:] }
			return p, true
		}
	}
	return
}

xml_attrib :: proc(attribs, name: string) -> string {
	rest := attribs
	for {
		eq := strings.index_byte(rest, '=')
		if eq < 0 { return "" }
		key := strings.trim_space(rest[:eq])
		rest = strings.trim_left_space(rest[eq + 1:])
		if rest == "" || (rest[0] != '"' && rest[0] != '\'') { return "" }
		end := strings.index_byte(rest[1:], rest[0])
		if end < 0 { return "" }
		if key == name { return rest[1:][:end] }
		rest = rest[end + 2:]
	}
}

@(private = "file")
xml_write_text :: proc(sb: ^strings.Builder, p: Xml_Piece) {
	rest := p.text
	for !p.plain {
		i := strings.index_byte(rest, '&')
		if i < 0 { break }
		strings.write_string(sb, rest[:i])
		rest = rest[i:]
		end := strings.index_byte(rest[:min(len(rest), 12)], ';')
		name := end > 0 ? rest[1:end] : ""
		r: rune = -1
		switch name {
		case "amp": r = '&'
		case "lt": r = '<'
		case "gt": r = '>'
		case "quot": r = '"'
		case "apos": r = '\''
		case:
			code, ok := 0, false
			if strings.has_prefix(name, "#x") { code, ok = strconv.parse_int(name[2:], 16) } else if strings.has_prefix(name, "#") { code, ok = strconv.parse_int(name[1:], 10) }
			if ok && code > 0 && code <= int(utf8.MAX_RUNE) { r = rune(code) }
		}
		if r < 0 { strings.write_byte(sb, '&'); rest = rest[1:]; continue }
		strings.write_rune(sb, r)
		rest = rest[end + 1:]
	}
	strings.write_string(sb, rest)
}

// "BC12" -> 54; -1 = it does not say.
@(private = "file")
column_of :: proc(cell: string) -> (column: int) {
	for c in transmute([]byte)cell {
		letter := c & 0xDF
		if letter < 'A' || letter > 'Z' { break }
		column = min(column * 26 + int(letter - 'A') + 1, 1 << 20)
	}
	return column - 1
}

// The texts that a sheet has apart, each one once.
@(private = "file")
xlsx_shared :: proc(src: string) -> []string {
	list := make([dynamic]string, context.temp_allocator)
	sb := strings.builder_make(context.temp_allocator)
	in_text, how_it_sounds := false, false // <rPh>: how a text in Japanese is read, which is not part of it
	at := 0
	for p in xml_next(src, &at) {
		switch p.kind {
		case .Open:
			switch p.name {
			case "si": strings.builder_reset(&sb); if p.empty { append(&list, "") }
			case "t": in_text = !p.empty
			case "rPh": how_it_sounds = !p.empty
			}
		case .Close:
			switch p.name {
			case "si": append(&list, strings.clone(strings.to_string(sb), context.temp_allocator))
			case "t": in_text = false
			case "rPh": how_it_sounds = false
			}
		case .Text: if in_text && !how_it_sounds { xml_write_text(&sb, p) }
		}
	}
	return list[:]
}

MAX_COLUMNS :: 1000 // what is farther to the right is not a table of texts

// The first sheet of an .xlsx as rows of text, without the empty ones. Shared texts, texts inside the sheet and numbers are understood.
xlsx_to_rows :: proc(data: []byte) -> (rows: [dynamic][]string, err: string) {
	rows = make([dynamic][]string, context.temp_allocator)
	sheet, ok := zip_read(data, "xl/worksheets/sheet1.xml")
	if !ok { // some programs call it something else
		at := 0
		for f in zip_next(data, &at) {
			if strings.has_prefix(f.name, "xl/worksheets/") && strings.has_suffix(f.name, ".xml") { sheet, ok = zip_read(data, f.name); break }
		}
	}
	if !ok { return rows, "this is not an .xlsx, or its first sheet cannot be read" }
	shared: []string
	if list, has := zip_read(data, "xl/sharedStrings.xml"); has { shared = xlsx_shared(string(list)) }

	row := make([dynamic]string, context.temp_allocator)
	sb := strings.builder_make(context.temp_allocator)
	column := 0
	kind := ""
	in_text, how_it_sounds, a_sheet := false, false, false
	at := 0
	for p in xml_next(string(sheet), &at) {
		switch p.kind {
		case .Open:
			switch p.name {
			case "sheetData": a_sheet = true
			case "row": clear(&row); column = 0
			case "c":
				if c := column_of(xml_attrib(p.attribs, "r")); c >= 0 { column = c }
				kind = xml_attrib(p.attribs, "t")
				strings.builder_reset(&sb)
				if p.empty { column += 1 }
			case "v", "t": in_text = !p.empty
			case "rPh": how_it_sounds = !p.empty
			}
		case .Close:
			switch p.name {
			case "c":
				text := strings.to_string(sb)
				if kind == "s" { i := strconv.parse_int(text, 10) or_else -1; text = i >= 0 && i < len(shared) ? shared[i] : "" }
				if text != "" && column < MAX_COLUMNS {
					for len(row) <= column { append(&row, "") }
					row[column] = strings.clone(text, context.temp_allocator)
				}
				column += 1
			case "v", "t": in_text = false
			case "rPh": how_it_sounds = false
			case "row":
				if len(row) > 0 { append(&rows, slice.clone(row[:], context.temp_allocator)) }
				clear(&row)
			}
		case .Text: if in_text && !how_it_sounds { xml_write_text(&sb, p) }
		}
	}
	if !a_sheet { return rows, "the first sheet of the .xlsx cannot be read" }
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
	code, _ := strings.replace_all(lang, "-", "_", context.temp_allocator) // as gettext writes them
	fmt.sbprintf(&sb, "msgid \"\"\nmsgstr \"\"\n\"Content-Type: text/plain; charset=UTF-8\\n\"\n\"Language: %s\\n\"\n\"Plural-Forms: %s\\n\"\n\n", code, pl.expr)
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

// A .po file as cells. The language comes from the header (`Language: es`) or from `lang_hint` (e.g. the file name); when `t`
// has no texts in es-ES but it does in es, es it is.
cells_from_po :: proc(text, lang_hint: string, t: ^Nlf = nil) -> (cells: [dynamic]Cell, langs: [dynamic]string, err: string) {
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
	lang = nlf_language(t, lang)
	if d := strings.index_byte(lang, '-'); d > 0 && t != nil && !slice.contains(t.languages[:], lang) {
		in_china := lang[:d] != "zh" || strings.has_suffix(lang, "-CN") || strings.has_suffix(lang, "-SG") // the others write in another way
		if in_china && slice.contains(t.languages[:], lang[:d]) { lang = lang[:d] }
	}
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
