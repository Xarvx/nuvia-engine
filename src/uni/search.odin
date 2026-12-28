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

starts :: proc(text, query: string) -> bool {
	is_accent :: proc(r: rune) -> bool { return r >= 0x300 && r < 0x370 } // some systems write it apart, after its letter
	rest := text
	for q in query {
		if is_accent(q) { continue }
		r, size := utf8.decode_rune_in_string(rest)
		for size > 0 && is_accent(r) { rest = rest[size:]; r, size = utf8.decode_rune_in_string(rest) }
		if size == 0 || fold(r) != fold(q) { return false }
		rest = rest[size:]
	}
	return true
}
