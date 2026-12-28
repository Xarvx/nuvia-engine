package engine

import "core:fmt"
import "core:slice"
import "core:strconv"
import "core:strings"
import SDL "vendor:sdl2"
import "../uni"

// ---------------------------------------------------------------------------------------------------------------------
// Languages: .nlf (Nuvia Language File), the translation table of a game. Format in docs/I18N.md.
//
//   nlf = 1
//   languages = en, es, pt            # first one is the fallback
//   name.es = Español                 # optional display names
//
//   [shop.coins]                      # one block per text; the key is whatever is between the brackets
//   note = Shown in the shop          # optional hint for translators
//   en.one = {n} coin
//   en.other = {n} coins
//   es.one = {n} moneda
//   es.other = {n} monedas
//   reviewed = es, de          # optional: cells a person has checked (editing a cell, or the first language, clears it)
//
// Plain texts are just `en = Start`, `es = Iniciar`. `\n` / `\t` / `\\` are escapes, `\s` is a space at one end; a value that starts with """
// runs on the following lines until a line that is exactly """.
// ---------------------------------------------------------------------------------------------------------------------

Nlf_Entry :: struct {
	key:    string,
	note:   string,
	values: map[string]string, // "es" or "es.one"
	reviewed: map[string]bool, // cells marked as reviewed (same names as `values`); nil until used
	comment:  string,          // the lines with # that go before it
}

Nlf :: struct {
	path:      string,
	languages: [dynamic]string,
	names:     map[string]string,
	entries:   [dynamic]Nlf_Entry,
	index:     map[string]int,
	comment:   string, // the lines with # at the beginning of the file, and at the end
	ending:    string,
}

nlf_find :: proc(t: ^Nlf, key: string) -> ^Nlf_Entry {
	if i, ok := t.index[key]; ok { return &t.entries[i] }
	return nil
}

// The text with that key. When there is none it makes it: after another one, or the last.
nlf_ensure :: proc(t: ^Nlf, key: string, after := "") -> ^Nlf_Entry {
	if e := nlf_find(t, key); e != nil { return e }
	at := len(t.entries)
	if i, ok := t.index[after]; ok { at = i + 1 }
	inject_at(&t.entries, at, Nlf_Entry{key = strings.clone(key), values = make(map[string]string)})
	if at == len(t.entries) - 1 { t.index[t.entries[at].key] = at } else { nlf_index(t) }
	return &t.entries[at]
}

// Of what cell: a language, or one of its forms ("es", "es.one").
nlf_set :: proc(t: ^Nlf, key, cell, text: string) {
	e := nlf_ensure(t, key)
	if old, had := &e.values[cell]; had {
		if old^ == text { return }
		set_text(old, text)
	} else { e.values[strings.clone(cell)] = strings.clone(text) }
	// a changed text is no longer reviewed; a changed source needs every review again
	nlf_review(e, cell, false)
	if len(t.languages) > 0 && cell_is_of(cell, t.languages[0]) {
		for c in e.reviewed { delete(c) }
		clear(&e.reviewed)
	}
}

// What a cell says: "" = nothing.
nlf_get :: proc(e: ^Nlf_Entry, lang: string, form := "") -> string {
	buf: [64]u8
	return e.values[cell_in(buf[:], lang, form)]
}

// The cell is no longer there.
nlf_unset :: proc(e: ^Nlf_Entry, cell: string) {
	k, v := delete_key(&e.values, cell)
	delete(k); delete(v)
	nlf_review(e, cell, false)
}

// Marks a cell as checked by a person, or not.
nlf_review :: proc(e: ^Nlf_Entry, cell: string, on: bool) {
	if e.reviewed[cell] == on { return }
	if on { e.reviewed[strings.clone(cell)] = true } else { k, _ := delete_key(&e.reviewed, cell); delete(k) }
}

nlf_reviewed :: proc(e: ^Nlf_Entry, lang: string, form := "") -> bool {
	buf: [64]u8
	return e.reviewed[cell_in(buf[:], lang, form)]
}

// Is it a text with forms, one of them for each number?
nlf_is_plural :: proc(e: ^Nlf_Entry) -> bool {
	for cell in e.values { if strings.index_byte(cell, '.') >= 0 { return true } }
	return false
}

// Gives a text the forms that each language has, all with what it said; or takes them away, and it says what the last one did.
nlf_set_plural :: proc(t: ^Nlf, e: ^Nlf_Entry, on: bool) {
	for l in t.languages {
		text := strings.clone(nlf_text(e, l, on ? "" : "other"), context.temp_allocator)
		if on {
			if nlf_get(e, l) == "" { continue }
			nlf_unset(e, l)
			for form in plural_rule(l).forms { if nlf_get(e, l, form) == "" { nlf_set(t, e.key, cell_name(l, form), text) } }
		} else {
			for form in PLURAL_FORMS { if form != "" { nlf_unset(e, cell_name(l, form)) } }
			if text != "" { nlf_set(t, e.key, l, text) }
		}
	}
}

@(private = "file")
nlf_index :: proc(t: ^Nlf) {
	clear(&t.index)
	for e, i in t.entries { t.index[e.key] = i }
}

@(private = "file")
entry_free :: proc(e: ^Nlf_Entry) {
	delete(e.key); delete(e.note); delete(e.comment)
	for k, v in e.values { delete(k); delete(v) }
	for k in e.reviewed { delete(k) }
	delete(e.values); delete(e.reviewed)
}

nlf_free :: proc(t: ^Nlf) {
	if t == nil { return }
	for &e in t.entries { entry_free(&e) }
	for l in t.languages { delete(l) }
	for k, v in t.names { delete(k); delete(v) }
	delete(t.entries); delete(t.languages); delete(t.names); delete(t.index); delete(t.path); delete(t.comment); delete(t.ending)
	free(t)
}

nlf_add_language :: proc(t: ^Nlf, code: string) {
	for l in t.languages { if l == code { return } }
	append(&t.languages, strings.clone(code))
}

// With all it says.
nlf_remove_language :: proc(t: ^Nlf, code: string) {
	at, found := slice.linear_search(t.languages[:], code)
	if !found { return }
	gone := t.languages[at]
	ordered_remove(&t.languages, at)
	for &e in t.entries {
		cells := make([dynamic]string, context.temp_allocator)
		for cell in e.values { if cell_is_of(cell, gone) { append(&cells, cell) } }
		for cell in cells { nlf_unset(&e, cell) }
	}
	k, v := delete_key(&t.names, gone)
	delete(k); delete(v); delete(gone)
}

nlf_name_language :: proc(t: ^Nlf, code, name: string) {
	if old, had := &t.names[code]; had { set_text(old, name) } else if name != "" { t.names[strings.clone(code)] = strings.clone(name) }
}

@(private = "file")
cell_is_of :: proc(cell, lang: string) -> bool { return strings.has_prefix(cell, lang) && (len(cell) == len(lang) || cell[len(lang)] == '.') }

@(private = "file")
cell_in :: proc(buf: []u8, lang, form: string) -> string {
	n := len(lang) + 1 + len(form)
	if form == "" || n > len(buf) { return lang }
	copy(buf, lang)
	buf[len(lang)] = '.'
	copy(buf[len(lang) + 1:], form)
	return string(buf[:n])
}

// Can it be the code of a language? "es", "pt-BR", "zh-Hant-TW": anything else would break the line of the file where it goes.
lang_code_works :: proc(code: string) -> bool {
	rest, first := code, true
	for part in strings.split_iterator(&rest, "-") {
		for c in transmute([]byte)part { if !(c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c >= '0' && c <= '9' && !first) { return false } }
		if len(part) < 2 || len(part) > (first ? 3 : 8) { return false }
		first = false
	}
	return !first && !strings.has_suffix(code, "-") && code != PSEUDO_LOCALE
}

form_works :: proc(form: string) -> bool {
	for f in PLURAL_FORMS { if f == form { return true } }
	return false
}

no_form :: proc(form: string) -> string { return fmt.tprintf("there is no form '%s' (they are zero, one, two, few, many and other)", form) }

// What a cell is called: "es", or "es.few". In the temp allocator, or `lang`.
cell_name :: proc(lang, form: string) -> string { return form == "" ? lang : strings.concatenate({lang, ".", form}, context.temp_allocator) }

// The code of a language as they are written: "PT_br" -> "pt-BR", "zh-hant" -> "zh-Hant". In the temp allocator.
lang_code :: proc(code: string) -> string {
	b := transmute([]byte)strings.to_lower(strings.trim_space(code), context.temp_allocator)
	start := 0
	for i in 0 ..= len(b) {
		if i < len(b) && b[i] != '-' && b[i] != '_' { continue }
		part := b[start:i]
		if start > 0 {
			for &c, k in part { if c >= 'a' && c <= 'z' && (len(part) == 2 || (len(part) == 4 && k == 0)) { c -= 32 } }
		}
		if i < len(b) { b[i] = '-' }
		start = i + 1
	}
	return string(b)
}

// The same language as the table writes it.
nlf_language :: proc(t: ^Nlf, code: string) -> string {
	good := lang_code(code)
	if t != nil { for l in t.languages { if strings.equal_fold(l, good) { return l } } }
	return good
}

nlf_remove :: proc(t: ^Nlf, key: string) {
	i, ok := t.index[key]
	if !ok { return }
	clear(&t.index)
	entry_free(&t.entries[i])
	ordered_remove(&t.entries, i)
	nlf_index(t)
}

nlf_rename :: proc(t: ^Nlf, key, new_key: string) -> bool {
	if new_key == "" || nlf_find(t, new_key) != nil { return false }
	i, ok := t.index[key]
	if !ok { return false }
	clear(&t.index)
	set_text(&t.entries[i].key, new_key)
	nlf_index(t)
	return true
}

@(private = "file")
nlf_unescape :: proc(s: string) -> string { // in the temp allocator, or part of `s`
	if strings.index_byte(s, '\\') < 0 { return s }
	sb := strings.builder_make(context.temp_allocator)
	i := 0
	for i < len(s) {
		c := s[i]
		if c == '\\' && i + 1 < len(s) {
			switch s[i + 1] {
			case 'n': strings.write_byte(&sb, '\n')
			case 't': strings.write_byte(&sb, '\t')
			case '\\', '"': strings.write_byte(&sb, s[i + 1])
			case 's': strings.write_byte(&sb, ' ')
			case: strings.write_byte(&sb, c); strings.write_byte(&sb, s[i + 1])
			}
			i += 2
		} else {
			strings.write_byte(&sb, c)
			i += 1
		}
	}
	return strings.to_string(sb)
}

nlf_escape :: proc(s: string, sb: ^strings.Builder) {
	for i in 0 ..< len(s) {
		switch s[i] {
		case ' ': if i == 0 || i == len(s) - 1 { strings.write_string(sb, "\\s") } else { strings.write_byte(sb, ' ') } // it would not be seen, nor read
		case '"': if i == 0 && strings.has_prefix(s, "\"\"\"") { strings.write_byte(sb, '\\') }; strings.write_byte(sb, '"')
		case '\n': strings.write_string(sb, "\\n")
		case '\t': strings.write_string(sb, "\\t")
		case '\\': strings.write_string(sb, "\\\\")
		case '\r':
		case: strings.write_byte(sb, s[i])
		}
	}
}

// The key of the text that a line of the file is about, from 1.
nlf_key_at :: proc(text: string, num: int) -> (key: string) {
	rest := text
	for i := 1; i <= num; i += 1 {
		line := strings.split_lines_iterator(&rest) or_break
		l := strings.trim_space(line)
		if end := strings.last_index_byte(l, ']'); strings.has_prefix(l, "[") && end > 1 { key = nlf_unescape(l[1:end]) }
	}
	return
}

// Parses a .nlf. Problems are collected in `warnings` (file:line: message) but never abort: a half-written table is
// still useful while a translator is typing.
nlf_parse :: proc(src, path: string, warnings: ^[dynamic]string = nil) -> ^Nlf {
	t := new(Nlf)
	t.path = strings.clone(path)
	t.names = make(map[string]string)
	t.index = make(map[string]int)
	note :: proc(w: ^[dynamic]string, path: string, line: int, msg: string) {
		if w != nil { append(w, fmt.aprintf("%s:%d: %s", path, line, msg)) }
	}
	keep :: proc(comments: ^strings.Builder, place: ^string) { // the ones before something stay with it
		if strings.builder_len(comments^) > 0 { set_text(place, strings.concatenate({place^, strings.to_string(comments^)}, context.temp_allocator)) }
		strings.builder_reset(comments)
	}
	cur: ^Nlf_Entry
	comments := strings.builder_make(context.temp_allocator)
	lines := strings.split_lines(src, context.temp_allocator)
	for li := 0; li < len(lines); li += 1 {
		raw := lines[li]
		if li == 0 { raw = strings.trim_prefix(raw, "\xEF\xBB\xBF") }
		l := strings.trim_space(raw)
		if l == "" { continue }
		if l[0] == '#' || l[0] == ';' {
			if l != NLF_FIRST_LINE { strings.write_string(&comments, l); strings.write_byte(&comments, '\n') }
			continue
		}
		if l[0] == '[' {
			end := strings.last_index_byte(l, ']')
			if end < 2 { note(warnings, path, li + 1, "bad block header (expected [key])"); cur = nil; continue }
			key := nlf_unescape(l[1:end])
			if nlf_find(t, key) != nil { note(warnings, path, li + 1, fmt.tprintf("duplicate key '%s'", key)) }
			cur = nlf_ensure(t, key)
			keep(&comments, &cur.comment)
			continue
		}
		eq := strings.index_byte(l, '=')
		if eq < 0 { note(warnings, path, li + 1, "expected 'name = value'"); continue }
		name := strings.trim_space(l[:eq])
		val := strings.trim_left(l[eq + 1:], " \t")
		if strings.has_prefix(val, "\"\"\"") { // multi-line
			sb := strings.builder_make(context.temp_allocator)
			first := strings.trim_prefix(val, "\"\"\"")
			count := 0
			closed := false
			if strings.has_suffix(strings.trim_right_space(first), "\"\"\"") { // """one line"""
				strings.write_string(&sb, strings.trim_suffix(strings.trim_right_space(first), "\"\"\""))
				closed = true
			} else {
				if strings.trim_space(first) != "" { strings.write_string(&sb, first); count = 1 }
				for li += 1; li < len(lines); li += 1 {
					cl := strings.trim_right_space(lines[li])
					if strings.has_suffix(cl, "\"\"\"") { // closing quotes alone on a line, or at the end of the last one
						rest := strings.trim_suffix(cl, "\"\"\"")
						if rest != "" { if count > 0 { strings.write_byte(&sb, '\n') }; strings.write_string(&sb, rest) }
						closed = true
						break
					}
					if count > 0 { strings.write_byte(&sb, '\n') }
					strings.write_string(&sb, cl)
					count += 1
				}
			}
			if !closed { note(warnings, path, li, "unterminated \"\"\" value") }
			val = strings.to_string(sb)
		} else {
			val = nlf_unescape(strings.trim_right_space(val))
		}
		if cur == nil {
			keep(&comments, &t.comment)
			switch {
			case name == "nlf":
			case name == "languages":
				for p in strings.split(val, ",", context.temp_allocator) {
					c := strings.trim_space(p)
					if c != "" { nlf_add_language(t, c) }
				}
			case strings.has_prefix(name, "name."): if old, had := &t.names[name[5:]]; had { set_text(old, val) } else { t.names[strings.clone(name[5:])] = strings.clone(val) }
			case: note(warnings, path, li + 1, fmt.tprintf("unknown header '%s'", name))
			}
			continue
		}
		if name == "note" {
			set_text(&cur.note, val)
		} else if name == "reviewed" {
			for p in strings.split(val, ",", context.temp_allocator) { if c := strings.trim_space(p); c != "" { nlf_review(cur, c, true) } }
		} else {
			base, form := name, ""
			if dot := strings.index_byte(name, '.'); dot >= 0 { base, form = name[:dot], name[dot + 1:] }
			if !form_works(form) { note(warnings, path, li + 1, fmt.tprintf("'%s': %s", name, no_form(form))) }
			nlf_add_language(t, base)
			if old, had := &cur.values[name]; had { set_text(old, val) } else { cur.values[strings.clone(name)] = strings.clone(val) }
		}
	}
	keep(&comments, &t.ending)
	return t
}

NLF_FIRST_LINE :: "# Nuvia Language File - edit with any text editor (docs/I18N.md)"

nlf_write :: proc(t: ^Nlf) -> string {
	sb := strings.builder_make()
	strings.write_string(&sb, NLF_FIRST_LINE + "\n")
	strings.write_string(&sb, t.comment)
	strings.write_string(&sb, "nlf = 1\nlanguages = ")
	for l, i in t.languages {
		if i > 0 { strings.write_string(&sb, ", ") }
		strings.write_string(&sb, l)
	}
	strings.write_byte(&sb, '\n')
	for l in t.languages {
		if n, ok := t.names[l]; ok && n != "" { fmt.sbprintf(&sb, "name.%s = %s\n", l, n) }
	}
	cells := make([dynamic]string, context.temp_allocator) // in the order they are written: the languages, and in each one its forms
	for l in t.languages { for form in PLURAL_FORMS { append(&cells, cell_name(l, form)) } }
	for &e in t.entries {
		strings.write_byte(&sb, '\n')
		strings.write_string(&sb, e.comment)
		strings.write_byte(&sb, '[')
		nlf_escape(e.key, &sb)
		strings.write_string(&sb, "]\n")
		if e.note != "" { strings.write_string(&sb, "note = "); nlf_escape(e.note, &sb); strings.write_byte(&sb, '\n') }
		if len(e.reviewed) > 0 {
			strings.write_string(&sb, "reviewed = ")
			first := true
			for name in cells {
				if !e.reviewed[name] { continue }
				if !first { strings.write_string(&sb, ", ") }
				strings.write_string(&sb, name)
				first = false
			}
			strings.write_byte(&sb, '\n')
		}
		value :: proc(sb: ^strings.Builder, name, text: string) {
			strings.write_string(sb, name)
			strings.write_string(sb, " = ")
			nlf_escape(text, sb)
			strings.write_byte(sb, '\n')
		}
		written := 0
		for name in cells { if v, ok := e.values[name]; ok { value(&sb, name, v); written += 1 } }
		if written == len(e.values) { continue }
		rest := make([dynamic]string, context.temp_allocator) // "es.fwe": it is no form, and even so somebody wrote it
		for name in e.values { if !slice.contains(cells[:], name) { append(&rest, name) } }
		slice.sort(rest[:])
		for name in rest { value(&sb, name, e.values[name]) }
	}
	if t.ending != "" { strings.write_byte(&sb, '\n'); strings.write_string(&sb, t.ending) }
	return strings.to_string(sb)
}

// ---------------------------------------------------------------------------------------------------------------------
// Runtime
// ---------------------------------------------------------------------------------------------------------------------

I18n :: struct {
	files:    [dynamic]^Nlf,
	locale:   string, // current language code, e.g. "es" or "es-MX"
	fallback: string,
	merged:   map[string]^Nlf_Entry, // key -> entry of one of `files` (later ones win)
	codes:    [dynamic]string,       // every language found, in order of appearance
	names:    map[string]string,
	version:  int,                   // bumps when the locale or the tables change (cache invalidation)
}

i18n: I18n

// Native names for the languages the engine knows; used when a table has no `name.xx` line.
LANGUAGE_NAMES :: [?][2]string{
	{"en", "English"}, {"es", "Español"}, {"pt", "Português"}, {"fr", "Français"}, {"de", "Deutsch"}, {"it", "Italiano"},
	{"nl", "Nederlands"}, {"pl", "Polski"}, {"ru", "Русский"}, {"uk", "Українська"}, {"tr", "Türkçe"}, {"ca", "Català"},
	{"ja", "日本語"}, {"zh", "中文"}, {"zh-TW", "繁體中文"}, {"ko", "한국어"}, {"ar", "العربية"}, {"sv", "Svenska"}, {"cs", "Čeština"},
	{"da", "Dansk"}, {"fi", "Suomi"}, {"nb", "Norsk bokmål"}, {"no", "Norsk"}, {"hu", "Magyar"}, {"ro", "Română"}, {"sk", "Slovenčina"},
	{"sl", "Slovenščina"}, {"hr", "Hrvatski"}, {"sr", "Српски"}, {"bg", "Български"}, {"el", "Ελληνικά"}, {"lt", "Lietuvių"}, {"lv", "Latviešu"},
	{"et", "Eesti"}, {"vi", "Tiếng Việt"}, {"id", "Bahasa Indonesia"}, {"ms", "Bahasa Melayu"}, {"fil", "Filipino"}, {"th", "ไทย"}, {"hi", "हिन्दी"},
	{"bn", "বাংলা"}, {"ta", "தமிழ்"}, {"he", "עברית"}, {"fa", "فارسی"}, {"eu", "Euskara"}, {"gl", "Galego"}, {"ga", "Gaeilge"}, {"cy", "Cymraeg"},
}

language_name :: proc(code: string) -> string {
	if n, ok := i18n.names[code]; ok && n != "" { return n }
	base := code
	if d := strings.index_byte(code, '-'); d >= 0 { base = code[:d] }
	for p in LANGUAGE_NAMES { if p[0] == code || p[0] == base { return p[1] } }
	return code
}

// Puts together what the files say.
@(private = "file")
i18n_rebuild :: proc() {
	clear(&i18n.merged)
	clear(&i18n.codes)
	clear(&i18n.names)
	for f in i18n.files {
		next: for l in f.languages {
			for c in i18n.codes { if c == l { continue next } }
			append(&i18n.codes, l)
		}
		for k, v in f.names { i18n.names[k] = v }
		for &e in f.entries { i18n.merged[e.key] = &e }
	}
	if i18n.fallback == "" && len(i18n.codes) > 0 { set_text(&i18n.fallback, i18n.codes[0]) }
	i18n.version += 1
}

// Reads every file listed in `translations` (the editor does it after saving a table; scripts via Locale.reload()).
i18n_reload :: proc(p: Project) {
	old := i18n.files
	i18n.files = {}
	list := p.translations
	for part in strings.split_iterator(&list, ",") {
		path := strings.trim_space(part)
		if path == "" { continue }
		src, ok := vfs_read_temp(path)
		if !ok { warn("project.nuvia: there is no translations file \"%s\"", path); continue }
		problems := make([dynamic]string, context.temp_allocator)
		append(&i18n.files, nlf_parse(string(src), path, &problems))
		for w in problems { warn("%s", w); delete(w) }
	}
	i18n_rebuild()
	for t in old { nlf_free(t) } // now nothing points to them
	delete(old)
}

// How one of those files is now in the editor, saved or not.
i18n_put :: proc(path, text: string) {
	for &t in i18n.files {
		if t.path != path { continue }
		old := t
		t = nlf_parse(text, path)
		i18n_rebuild()
		nlf_free(old)
	}
}

// Languages the device is set to, most preferred first, as "es-MX" and "es" (no table needed).
i18n_preferred_languages :: proc() -> []string {
	out := make([dynamic]string, context.temp_allocator)
	list := SDL.GetPreferredLocales()
	if list == nil { return out[:] }
	defer SDL.free(rawptr(list))
	for i := 0; list[i].language != nil; i += 1 {
		lang := strings.to_lower(string(list[i].language), context.temp_allocator)
		if list[i].country != nil { append(&out, fmt.tprintf("%s-%s", lang, strings.to_upper(string(list[i].country), context.temp_allocator))) }
		append(&out, lang)
	}
	return out[:]
}

// The language of the device, among those of the game.
i18n_system_locale :: proc() -> string { return i18n_best_language(i18n_preferred_languages()) }

// The first of them that the game has: "es-MX", then "es", then the Spanish of another country.
i18n_best_language :: proc(wanted: []string) -> string {
	base :: proc(code: string) -> string { d := strings.index_byte(code, '-'); return d > 0 ? code[:d] : code }
	for code in wanted {
		if i18n_has_language(code) { return code }
		if code == "zh-HK" || code == "zh-MO" || strings.has_prefix(code, "zh-Hant") { if i18n_has_language("zh-TW") { return "zh-TW" } } // they read the same letters
		if i18n_has_language(base(code)) { return base(code) }
		for c in i18n.codes { if strings.equal_fold(base(c), base(code)) { return c } }
	}
	return ""
}

PSEUDO_LOCALE :: "xx" // virtual language for checking layouts and missing keys; never saved in a table

i18n_has_language :: proc(code: string) -> bool {
	if code == PSEUDO_LOCALE { return true }
	for c in i18n.codes { if strings.equal_fold(c, code) { return true } }
	return false
}

i18n_set_locale :: proc(code: string) {
	code := code
	for c in i18n.codes { if strings.equal_fold(c, code) { code = c; break } } // as the tables write it
	if code == i18n.locale { return }
	base := code
	if d := strings.index_byte(code, '-'); d > 0 { base = code[:d] }
	if len(i18n.codes) > 0 && !i18n_has_language(code) && !i18n_has_language(base) {
		warn("this game has no language \"%s\" (it has: %s)", code, strings.join(i18n.codes[:], ", ", context.temp_allocator))
	}
	set_text(&i18n.locale, code)
	i18n.version += 1
	textures_relocalize()
}

// The one for what is not translated.
i18n_set_fallback :: proc(code: string) {
	if code == i18n.fallback { return }
	set_text(&i18n.fallback, code)
	i18n.version += 1
	textures_relocalize()
}

// Called once after the project is parsed: loads `translations = a.nlf, b.nlf` and picks the language.
i18n_init :: proc(p: Project) {
	set_text(&i18n.fallback, p.fallback_locale)
	i18n_reload(p)
	want := p.locale
	if want == "" || want == "auto" { want = i18n_system_locale() }
	set_text(&i18n.locale, want == "" ? i18n.fallback : want)
	i18n.version += 1
}

// What a text says in a language, in one of its forms: "es-MX" falls back to "es", and a form that is not there to another one.
nlf_text :: proc(e: ^Nlf_Entry, lang: string, form := "") -> string {
	if form != "" { for f in ([?]string{form, "other", "many", "few", "two", "one", "zero"}) { if v := nlf_get(e, lang, f); v != "" { return v } } }
	if v := e.values[lang]; v != "" { return v }
	if d := strings.last_index_byte(lang, '-'); d > 0 { return nlf_text(e, lang[:d], form) }
	return ""
}

// Translated text for `key` (the key itself when nothing matches, so a missing line is visible but harmless).
i18n_tr :: proc(key: string, count: f64 = -1, plural := false) -> string {
	e, ok := i18n.merged[key]
	if !ok { return key }
	cat := ""
	if i18n.locale == PSEUDO_LOCALE { // virtual language: the fallback text, accented and longer (see uni.pseudo)
		if plural { cat = plural_category(i18n.fallback, count) }
		if v := nlf_text(e, i18n.fallback, cat); v != "" { return uni.pseudo(v, context.temp_allocator) }
		return key
	}
	if plural { cat = plural_category(i18n.locale, count) }
	if v := nlf_text(e, i18n.locale, cat); v != "" { return v }
	if i18n.fallback != "" {
		if plural { cat = plural_category(i18n.fallback, count) }
		if v := nlf_text(e, i18n.fallback, cat); v != "" { return v }
	}
	return key
}

i18n_has_key :: proc(key: string) -> bool { return key in i18n.merged }

// The places of a text where something goes: "{n} of {max}" has n and max. In the temp allocator.
text_places :: proc(text: string) -> []string {
	list := make([dynamic]string, context.temp_allocator)
	for at := 0; at < len(text); {
		i := strings.index_byte(text[at:], '{')
		if i < 0 { break }
		end := strings.index_byte(text[at + i:], '}')
		if end < 0 { break }
		if name := text[at + i + 1:at + i + end]; !slice.contains(list[:], name) { append(&list, name) }
		at += i + end + 1
	}
	return list[:]
}

// Do they not have the same places? Then a translation loses something, or shows {this}. In the forms of a plural the count may
// be left out: "one coin".
places_differ :: proc(a, b: string, form := "") -> bool {
	if strings.index_byte(a, '{') < 0 && strings.index_byte(b, '{') < 0 { return false }
	x, y := text_places(a), text_places(b)
	for name in x { if !slice.contains(y, name) && !(form != "" && name == "n") { return true } }
	for name in y { if !slice.contains(x, name) && !(form != "" && name == "n") { return true } }
	return false
}

// Replaces {name} with values[name] (and {0}, {1}... with positional values). Unknown placeholders stay as they are.
i18n_format :: proc(text: string, names: []string, values: []string) -> string {
	if strings.index_byte(text, '{') < 0 { return text }
	sb := strings.builder_make(context.temp_allocator)
	i := 0
	for i < len(text) {
		if text[i] == '{' {
			end := strings.index_byte(text[i:], '}')
			if end > 0 {
				name := text[i + 1:i + end]
				done := false
				for n, k in names { if n == name && k < len(values) { strings.write_string(&sb, values[k]); done = true; break } }
				if !done {
					if idx, ok := strconv.parse_int(name); ok && idx >= 0 && idx < len(values) { strings.write_string(&sb, values[idx]); done = true }
				}
				if done { i += end + 1; continue }
			}
		}
		strings.write_byte(&sb, text[i])
		i += 1
	}
	return strings.to_string(sb)
}

// The text a Label / TouchButton shows: its `text` looked up as a key unless `translate` is off. Texts that are not
// keys are shown untouched, so plain strings keep working.
display_text :: proc(n: ^Node) -> string {
	if n.no_translate || n.text == "" || len(i18n.merged) == 0 { return n.text }
	if i18n_has_key(n.text) { return i18n_tr(n.text) }
	return n.text
}
