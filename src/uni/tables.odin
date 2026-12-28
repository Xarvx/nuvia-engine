package uni

// Plain-text helpers for translation tables: CSV / TSV (RFC 4180) and pseudo-localisation. No dependencies.

import "core:strings"
import "core:unicode/utf16"
import "core:unicode/utf8"

// What Windows calls ANSI in western Europe: the letters from 0x80 to 0x9F, which are not where Unicode has them.
@(private)
WESTERN := [32]rune{'€', 0x81, '‚', 'ƒ', '„', '…', '†', '‡', 'ˆ', '‰', 'Š', '‹', 'Œ', 0x8D, 'Ž', 0x8F, 0x90, '‘', '’', '“', '”', '•', '–', '—', '˜', '™', 'š', '›', 'œ', 0x9D, 'ž', 'Ÿ'}

// A text as other programs leave it, in UTF-8, without its mark and with lines that end in \n: Excel saves in UTF-16 ("Unicode text")
// or in the ANSI of Windows ("CSV"), where an é is not UTF-8, and so did the notepad for many years. What is already right is not copied.
text_of :: proc(data: []byte, allocator := context.temp_allocator) -> string {
	text := unmarked(data, allocator)
	if strings.index_byte(text, '\r') >= 0 && strings.index_byte(text, '\n') < 0 { text, _ = strings.replace_all(text, "\r", "\n", allocator) } // an old Mac
	return text
}

@(private = "file")
unmarked :: proc(data: []byte, allocator := context.temp_allocator) -> string {
	if strings.has_prefix(string(data), "\xEF\xBB\xBF") { return string(data[3:]) }
	if utf8.valid_string(string(data)) { return string(data) }
	sb := strings.builder_make(allocator)
	if big := strings.has_prefix(string(data), "\xFE\xFF"); big || strings.has_prefix(string(data), "\xFF\xFE") {
		units := make([]u16, len(data) / 2 - 1, context.temp_allocator)
		for &u, i in units {
			a, b := u16(data[i * 2 + 2]), u16(data[i * 2 + 3])
			u = big ? a << 8 | b : b << 8 | a
		}
		for at := 0; at < len(units); {
			r := rune(units[at])
			at += 1
			if r >= 0xD800 && r < 0xDC00 && at < len(units) { r = utf16.decode_surrogate_pair(r, rune(units[at])); at += 1 }
			strings.write_rune(&sb, r)
		}
		return strings.to_string(sb)
	}
	for at := 0; at < len(data); { // what is UTF-8 stays as it is, and what is not is a letter of Windows
		r, size := utf8.decode_rune(data[at:])
		if b := data[at]; r == utf8.RUNE_ERROR && size <= 1 { r = b >= 0x80 && b < 0xA0 ? WESTERN[b - 0x80] : rune(b) }
		strings.write_rune(&sb, r)
		at += max(size, 1)
	}
	return strings.to_string(sb)
}

// Rows of fields. Quotes may hold separators, line breaks and doubled quotes. A UTF-8 BOM at the start is skipped.
csv_parse :: proc(src: string, sep: u8, allocator := context.temp_allocator) -> [][]string {
	text := src
	if strings.has_prefix(text, "\xEF\xBB\xBF") { text = text[3:] }
	rows := make([dynamic][]string, allocator)
	row := make([dynamic]string, allocator)
	field := strings.builder_make(allocator)
	in_q, had_any := false, false
	flush_field :: proc(row: ^[dynamic]string, field: ^strings.Builder, allocator := context.temp_allocator) {
		append(row, strings.clone(strings.to_string(field^), allocator))
		strings.builder_reset(field)
	}
	i := 0
	for i < len(text) {
		c := text[i]
		if in_q {
			if c == '"' {
				if i + 1 < len(text) && text[i + 1] == '"' { strings.write_byte(&field, '"'); i += 2; continue }
				in_q = false
			} else { strings.write_byte(&field, c) }
			i += 1
			continue
		}
		switch c {
		case '"':
			if strings.builder_len(field) == 0 { in_q = true } else { strings.write_byte(&field, c) }
			had_any = true
		case sep:
			flush_field(&row, &field, allocator)
			had_any = true
		case '\r':
		case '\n':
			if had_any || len(row) > 0 || strings.builder_len(field) > 0 {
				flush_field(&row, &field, allocator)
				append(&rows, row[:])
				row = make([dynamic]string, allocator)
			}
			had_any = false
		case:
			strings.write_byte(&field, c)
			had_any = true
		}
		i += 1
	}
	if had_any || len(row) > 0 || strings.builder_len(field) > 0 {
		flush_field(&row, &field, allocator)
		append(&rows, row[:])
	}
	return rows[:]
}

// The separator a file uses (`,` `;` or tab), judged by its first line.
csv_detect_sep :: proc(src: string) -> u8 {
	text := src
	if strings.has_prefix(text, "\xEF\xBB\xBF") { text = text[3:] }
	counts: [3]int
	in_q := false
	for i in 0 ..< len(text) {
		c := text[i]
		if c == '"' { in_q = !in_q }
		if c == '\n' && !in_q { break }
		if in_q { continue }
		switch c {
		case ',': counts[0] += 1
		case ';': counts[1] += 1
		case '\t': counts[2] += 1
		}
	}
	best := 0
	for k in 1 ..< 3 { if counts[k] > counts[best] { best = k } }
	seps := [3]u8{',', ';', '\t'}
	return seps[best]
}

csv_field :: proc(sb: ^strings.Builder, s: string, sep: u8) {
	needs := false
	for i in 0 ..< len(s) { c := s[i]; if c == sep || c == '"' || c == '\n' || c == '\r' { needs = true; break } }
	if !needs && (strings.has_prefix(s, " ") || strings.has_suffix(s, " ")) { needs = true }
	if !needs { strings.write_string(sb, s); return }
	strings.write_byte(sb, '"')
	for i in 0 ..< len(s) { if s[i] == '"' { strings.write_byte(sb, '"') }; strings.write_byte(sb, s[i]) }
	strings.write_byte(sb, '"')
}

csv_row :: proc(sb: ^strings.Builder, fields: []string, sep: u8) {
	for f, i in fields { if i > 0 { strings.write_byte(sb, sep) }; csv_field(sb, f, sep) }
	strings.write_string(sb, "\r\n")
}

// ---------------- pseudo-localisation ----------------
// "Hello {name}" -> "[!Ĥéļļö {name} ~~~!]": accented letters, ~35% longer, markers at both ends. {placeholders}
// and \n are left alone. Used to spot texts that are cut off, hard-coded or missing a key.
pseudo :: proc(s: string, allocator := context.temp_allocator) -> string {
	sb := strings.builder_make(allocator)
	strings.write_string(&sb, "[!")
	depth, letters := 0, 0
	for r in s {
		if r == '{' { depth += 1 }
		if depth > 0 { strings.write_rune(&sb, r); if r == '}' { depth -= 1 }; continue }
		out := r
		switch r {
		case 'a': out = 'á'
		case 'b': out = 'ƀ'
		case 'c': out = 'ç'
		case 'd': out = 'đ'
		case 'e': out = 'é'
		case 'g': out = 'ĝ'
		case 'h': out = 'ĥ'
		case 'i': out = 'í'
		case 'j': out = 'ĵ'
		case 'k': out = 'ķ'
		case 'l': out = 'ļ'
		case 'n': out = 'ñ'
		case 'o': out = 'ö'
		case 'r': out = 'ŕ'
		case 's': out = 'š'
		case 't': out = 'ţ'
		case 'u': out = 'ú'
		case 'w': out = 'ŵ'
		case 'y': out = 'ý'
		case 'z': out = 'ž'
		case 'A': out = 'Á'
		case 'E': out = 'É'
		case 'I': out = 'Í'
		case 'O': out = 'Ö'
		case 'U': out = 'Ú'
		case 'N': out = 'Ñ'
		case 'C': out = 'Ç'
		case 'S': out = 'Š'
		}
		strings.write_rune(&sb, out)
		if r != '\n' { letters += 1 }
	}
	for _ in 0 ..< (letters * 35 + 99) / 100 { strings.write_byte(&sb, '~') }
	strings.write_string(&sb, "!]")
	return strings.to_string(sb)
}
