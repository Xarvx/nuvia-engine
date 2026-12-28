package uni

import "core:unicode"
import "core:unicode/utf8"

// Looking for something in a text, whatever the case of the letters and their accents: "camara" finds "Cámara".

// The letters of Europe without their marks, from U+00C0 to U+017F. 0 = it is not a letter.
@(private = "file")
PLAIN := [?]string{
	"aaaaaaaceeeeiiiidnooooo\x00ouuuuyts", "aaaaaaaceeeeiiiidnooooo\x00ouuuuyty",
	"aaaaaaccccccccddddeeeeeeeeeegggg", "gggghhhhiiiiiiiiiiiijjkkklllllll", "lllnnnnnnnnnoooooooorrrrrrssssss", "ssttttttuuuuuuuuuuuuwwyyyzzzzzzs",
}

// A letter in small, and without its mark.
fold :: proc(r: rune) -> rune {
	if r < 0x80 { return r >= 'A' && r <= 'Z' ? r + 32 : r }
	if r >= 0xC0 && r < 0x180 {
		i := int(r) - 0xC0
		if c := PLAIN[i / 32][i % 32]; c != 0 { return rune(c) }
		return r
	}
	if r == 'ё' || r == 'Ё' { return 'е' }
	return unicode.to_lower(r)
}

// Is that somewhere in a text? Nothing is in all of them.
has :: proc(text, query: string) -> bool {
	first, size := utf8.decode_rune_in_string(query)
	if size == 0 { return true }
	first = fold(first)
	for r, i in text { if fold(r) == first && starts(text[i:], query) { return true } }
	return false
}

starts :: proc(text, query: string) -> bool { return match(text, query) >= 0 }

// The bytes of `text` that are `query`, which has to be at its beginning; -1 = it is not there.
match :: proc(text, query: string) -> int {
	is_accent :: proc(r: rune) -> bool { return r >= 0x300 && r < 0x370 } // some systems write it apart, after its letter
	at := 0
	accents :: proc(text: string, at: ^int) {
		for at^ < len(text) {
			r, size := utf8.decode_rune_in_string(text[at^:])
			if !is_accent(r) { return }
			at^ += size
		}
	}
	for q in query {
		if is_accent(q) { continue }
		accents(text, &at)
		r, size := utf8.decode_rune_in_string(text[at:])
		if size == 0 || fold(r) != fold(q) { return -1 }
		at += size
	}
	accents(text, &at)
	return at
}

// The places a letter takes where all of them are as wide, as in code: none those that go over the one before, two the wide ones
// of Asia and the little pictures.
cells :: proc(r: rune) -> int {
	switch r {
	case 0 ..< 0x300: return 1
	case 0x200B ..= 0x200F, 0x202A ..= 0x202E, 0x2060 ..= 0x2069, 0xFE00 ..= 0xFE0F, 0xFEFF: return 0 // they only say how to join the others
	}
	return unicode.is_nonspacing_mark(r) ? 0 : unicode.normalized_east_asian_width(r)
}
