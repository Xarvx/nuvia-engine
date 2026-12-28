package tests

import "core:testing"
import "../src/uni"

@(test)
what_is_looked_for_is_found :: proc(t: ^testing.T) {
	for pair in ([][2]string{{"Cámara principal", "camara"}, {"Camara", "CÁMARA"}, {"cámara", "a\u0301m"}, {"ca\u0301mara", "cám"}, {"ca\u0301mara", "camara"}, {"año", "ANO"}, {"Straße", "stras"},
		{"Привет, МИР", "мир"}, {"Ёлка", "елка"}, {"言語デモ", "語デ"}, {"aaab", "aab"}, {"any", ""}, {"", ""}, {"3 × 4", "×"}}) {
		testing.expectf(t, uni.has(pair[0], pair[1]), "%q is in %q", pair[1], pair[0])
	}
	for pair in ([][2]string{{"camara", "camaras"}, {"", "a"}, {"ab", "ba"}, {"3 ÷ 4", "×"}, {"\xff\xfe", "a"}}) {
		testing.expectf(t, !uni.has(pair[0], pair[1]), "%q is not in %q", pair[1], pair[0])
	}
	testing.expect(t, uni.starts("Éclair", "ec") && !uni.starts("Éclair", "cl") && uni.starts("x", ""))

	// and where, with the bytes it takes there
	where_ :: proc(t: ^testing.T, text, query, found: string) {
		at, size := uni.find(text, query)
		testing.expectf(t, at >= 0 && text[at:at + size] == found, "%q in %q is at %d, %d", query, text, at, size)
	}
	where_(t, "La Cámara 2", "camara", "Cámara")
	where_(t, "la ca\u0301mara", "CAMARA", "ca\u0301mara")
	where_(t, "aaab", "AAB", "aab")
	where_(t, "x", "", "")
	at, _ := uni.find("camara", "x")
	testing.expect_value(t, at, -1)
}
