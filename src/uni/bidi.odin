package uni

// Right-to-left text without external libraries: a simplified Unicode bidirectional algorithm (UAX #9: strong types,
// numbers, neutrals, mirroring, level reordering) plus Arabic joining (contextual forms through the Presentation
// Forms-B block, lam-alef ligatures). Hebrew only needs the reordering; Arabic needs both.
//
// Limits (documented in docs/FONTS.md): no embedding/override/isolate controls, marks (tashkeel) are not positioned
// (the font's GPOS is not read), and the font must contain the Presentation Forms glyphs (Noto Sans Arabic does).
// Scripts that need real shaping (Devanagari, Thai...) are not covered.

import "core:strings"

Kind :: enum u8 { L, R, AL, EN, AN, Neutral, Mark }

kind_of :: proc(r: rune) -> Kind {
	switch {
	case r >= '0' && r <= '9': return .EN
	case r >= 0x0660 && r <= 0x0669, r >= 0x066B && r <= 0x066C: return .AN
	case r >= 0x064B && r <= 0x065F, r == 0x0670, r >= 0x06D6 && r <= 0x06ED && r != 0x06DD && r != 0x06DE && r != 0x06E5 && r != 0x06E6: return .Mark
	case r >= 0x0590 && r <= 0x05FF, r >= 0xFB1D && r <= 0xFB4F, r >= 0x07C0 && r <= 0x08FF && r < 0x0860: return .R
	case r >= 0x0600 && r <= 0x06FF, r >= 0x0750 && r <= 0x077F, r >= 0x08A0 && r <= 0x08FF, r >= 0xFB50 && r <= 0xFDFF, r >= 0xFE70 && r <= 0xFEFF: return .AL
	case r < 0x80:
		if (r >= 'a' && r <= 'z') || (r >= 'A' && r <= 'Z') { return .L }
		return .Neutral
	case r >= 0x2000 && r <= 0x206F, r == 0xA0, r == 0xAB, r == 0xBB, r >= 0x00A1 && r <= 0x00BF: return .Neutral
	}
	return .L
}

has_rtl :: proc(s: string) -> bool {
	for r in s { if r >= 0x0590 && (kind_of(r) == .R || kind_of(r) == .AL) { return true } }
	return false
}

// ---------------- Arabic joining ----------------

Forms :: struct { iso, fin, ini, med: rune } // 0 = no such form

// letters that join to the next one (dual joining) have `ini`; right-joining letters only have iso/fin
arabic_forms :: proc(r: rune) -> (f: Forms, ok: bool) {
	switch r {
	case 0x0621: return {0xFE80, 0, 0, 0}, true
	case 0x0622: return {0xFE81, 0xFE82, 0, 0}, true
	case 0x0623: return {0xFE83, 0xFE84, 0, 0}, true
	case 0x0624: return {0xFE85, 0xFE86, 0, 0}, true
	case 0x0625: return {0xFE87, 0xFE88, 0, 0}, true
	case 0x0626: return {0xFE89, 0xFE8A, 0xFE8B, 0xFE8C}, true
	case 0x0627: return {0xFE8D, 0xFE8E, 0, 0}, true
	case 0x0628: return {0xFE8F, 0xFE90, 0xFE91, 0xFE92}, true
	case 0x0629: return {0xFE93, 0xFE94, 0, 0}, true
	case 0x062A: return {0xFE95, 0xFE96, 0xFE97, 0xFE98}, true
	case 0x062B: return {0xFE99, 0xFE9A, 0xFE9B, 0xFE9C}, true
	case 0x062C: return {0xFE9D, 0xFE9E, 0xFE9F, 0xFEA0}, true
	case 0x062D: return {0xFEA1, 0xFEA2, 0xFEA3, 0xFEA4}, true
	case 0x062E: return {0xFEA5, 0xFEA6, 0xFEA7, 0xFEA8}, true
	case 0x062F: return {0xFEA9, 0xFEAA, 0, 0}, true
	case 0x0630: return {0xFEAB, 0xFEAC, 0, 0}, true
	case 0x0631: return {0xFEAD, 0xFEAE, 0, 0}, true
	case 0x0632: return {0xFEAF, 0xFEB0, 0, 0}, true
	case 0x0633: return {0xFEB1, 0xFEB2, 0xFEB3, 0xFEB4}, true
	case 0x0634: return {0xFEB5, 0xFEB6, 0xFEB7, 0xFEB8}, true
	case 0x0635: return {0xFEB9, 0xFEBA, 0xFEBB, 0xFEBC}, true
	case 0x0636: return {0xFEBD, 0xFEBE, 0xFEBF, 0xFEC0}, true
	case 0x0637: return {0xFEC1, 0xFEC2, 0xFEC3, 0xFEC4}, true
	case 0x0638: return {0xFEC5, 0xFEC6, 0xFEC7, 0xFEC8}, true
	case 0x0639: return {0xFEC9, 0xFECA, 0xFECB, 0xFECC}, true
	case 0x063A: return {0xFECD, 0xFECE, 0xFECF, 0xFED0}, true
	case 0x0641: return {0xFED1, 0xFED2, 0xFED3, 0xFED4}, true
	case 0x0642: return {0xFED5, 0xFED6, 0xFED7, 0xFED8}, true
	case 0x0643: return {0xFED9, 0xFEDA, 0xFEDB, 0xFEDC}, true
	case 0x0644: return {0xFEDD, 0xFEDE, 0xFEDF, 0xFEE0}, true
	case 0x0645: return {0xFEE1, 0xFEE2, 0xFEE3, 0xFEE4}, true
	case 0x0646: return {0xFEE5, 0xFEE6, 0xFEE7, 0xFEE8}, true
	case 0x0647: return {0xFEE9, 0xFEEA, 0xFEEB, 0xFEEC}, true
	case 0x0648: return {0xFEED, 0xFEEE, 0, 0}, true
	case 0x0649: return {0xFEEF, 0xFEF0, 0, 0}, true
	case 0x064A: return {0xFEF1, 0xFEF2, 0xFEF3, 0xFEF4}, true
	// Persian / Urdu extras
	case 0x067E: return {0xFB56, 0xFB57, 0xFB58, 0xFB59}, true
	case 0x0686: return {0xFB7A, 0xFB7B, 0xFB7C, 0xFB7D}, true
	case 0x0698: return {0xFB8A, 0xFB8B, 0, 0}, true
	case 0x06A9: return {0xFB8E, 0xFB8F, 0xFB90, 0xFB91}, true
	case 0x06AF: return {0xFB92, 0xFB93, 0xFB94, 0xFB95}, true
	case 0x06CC: return {0xFBFC, 0xFBFD, 0xFBFE, 0xFBFF}, true
	}
	return {}, false
}

is_mark :: proc(r: rune) -> bool { return r >= 0x064B && r <= 0x065F || r == 0x0670 }

is_transparent :: proc(r: rune) -> bool { return kind_of(r) == .Mark && r >= 0x0600 && r <= 0x06FF }

// lam + alef variant ligature: (isolated, final)
lam_alef :: proc(alef: rune) -> (iso, fin: rune, ok: bool) {
	switch alef {
	case 0x0622: return 0xFEF5, 0xFEF6, true
	case 0x0623: return 0xFEF7, 0xFEF8, true
	case 0x0625: return 0xFEF9, 0xFEFA, true
	case 0x0627: return 0xFEFB, 0xFEFC, true
	}
	return 0, 0, false
}

// Logical Arabic letters -> contextual presentation forms (still in logical order).
shape_arabic :: proc(in_: []rune, allocator := context.temp_allocator) -> []rune {
	out := make([dynamic]rune, 0, len(in_), allocator)
	joins_left :: proc(r: rune) -> bool { f, ok := arabic_forms(r); return ok && f.ini != 0 } // can connect to the following letter
	n := len(in_)
	i := 0
	for i < n {
		r := in_[i]
		f, ok := arabic_forms(r)
		if !ok { append(&out, r); i += 1; continue }
		// previous joinable letter (skip marks)
		prev_j := false
		for k := i - 1; k >= 0; k -= 1 {
			if is_transparent(in_[k]) { continue }
			prev_j = joins_left(in_[k])
			break
		}
		// next letter (skip marks)
		nx := -1
		for k := i + 1; k < n; k += 1 {
			if is_transparent(in_[k]) { continue }
			nx = k
			break
		}
		if r == 0x0644 && nx >= 0 { // lam + alef
			if iso, fin, lig := lam_alef(in_[nx]); lig {
				append(&out, prev_j ? fin : iso)
				for k := i + 1; k < nx; k += 1 { append(&out, in_[k]) } // marks between them stay
				i = nx + 1
				continue
			}
		}
		next_j := false
		if nx >= 0 { _, nok := arabic_forms(in_[nx]); next_j = nok && f.ini != 0 }
		form: rune
		switch {
		case f.ini != 0 && prev_j && next_j: form = f.med
		case f.ini != 0 && next_j:           form = f.ini
		case prev_j && f.fin != 0:           form = f.fin
		case: form = f.iso
		}
		append(&out, form != 0 ? form : r)
		i += 1
	}
	return out[:]
}

// ---------------- bidirectional reordering ----------------

mirror :: proc(r: rune) -> rune {
	switch r {
	case '(': return ')'
	case ')': return '('
	case '[': return ']'
	case ']': return '['
	case '{': return '}'
	case '}': return '{'
	case '<': return '>'
	case '>': return '<'
	case '«': return '»'
	case '»': return '«'
	}
	return r
}

// One line of logical text -> the string to draw left to right (visual order, Arabic shaped, brackets mirrored).
// Returns the input untouched when it has no right-to-left characters.
visual :: proc(line: string, allocator := context.temp_allocator) -> string {
	if !has_rtl(line) { return line }
	logical := make([dynamic]rune, context.temp_allocator)
	for r in line { append(&logical, r) }
	shaped := shape_arabic(logical[:], context.temp_allocator)
	n := len(shaped)
	kinds := make([]Kind, n, context.temp_allocator)
	for r, i in shaped { kinds[i] = kind_of(r) }

	base := 0 // paragraph direction: first strong character decides
	for k in kinds { if k == .L { break }; if k == .R || k == .AL { base = 1; break } }

	// numbers: after Arabic letters, European digits become Arabic numbers
	last_strong := Kind.Neutral
	for i in 0 ..< n {
		#partial switch kinds[i] {
		case .L, .R, .AL: last_strong = kinds[i]
		case .EN: if last_strong == .AL { kinds[i] = .AN }
		}
	}
	// marks follow the letter they sit on
	for i in 0 ..< n { if kinds[i] == .Mark { kinds[i] = i > 0 ? kinds[i - 1] : (base == 1 ? .R : .L) } }

	dir :: proc(k: Kind) -> int { // 0 = ltr, 1 = rtl, -1 = neutral
		switch k {
		case .L: return 0
		case .R, .AL, .AN: return 1
		case .EN: return 0
		case .Neutral, .Mark: return -1
		}
		return -1
	}
	levels := make([]int, n, context.temp_allocator)
	last := base // direction of the previous strong run (starts as the paragraph's)
	for i in 0 ..< n {
		k := kinds[i]
		switch k {
		case .L: levels[i] = base == 0 ? 0 : 2
		case .R, .AL: levels[i] = base == 0 ? 1 : 1
		case .EN, .AN: levels[i] = (base == 0 && k == .EN) ? 0 : 2
		case .Neutral, .Mark:
			// look for the next strong/number direction
			nd := base
			for j := i + 1; j < n; j += 1 { if d := dir(kinds[j]); d >= 0 { nd = d; break } }
			d := (last == nd) ? last : base
			levels[i] = d == 0 ? (base == 0 ? 0 : 2) : 1
			continue
		}
		if d := dir(k); d >= 0 { last = d }
	}
	// reorder (UAX #9 rule L2): reverse runs from the highest level down to the lowest odd one
	order := make([]int, n, context.temp_allocator)
	for i in 0 ..< n { order[i] = i }
	hi, lo_odd := 0, 99
	for l in levels { hi = max(hi, l); if l % 2 == 1 { lo_odd = min(lo_odd, l) } }
	for lvl := hi; lvl >= lo_odd && lvl >= 1; lvl -= 1 {
		i := 0
		for i < n {
			if levels[order[i]] >= lvl {
				j := i
				for j < n && levels[order[j]] >= lvl { j += 1 }
				for a, b := i, j - 1; a < b; a, b = a + 1, b - 1 { order[a], order[b] = order[b], order[a] }
				i = j
			} else { i += 1 }
		}
	}
	// marks go after their letter when drawn left to right (the reversal put them before it)
	for p := 0; p < n; p += 1 {
		if is_mark(shaped[order[p]]) && levels[order[p]] % 2 == 1 {
			q := p
			for q < n && is_mark(shaped[order[q]]) { q += 1 }
			if q < n {
				base_idx := order[q]
				for k := q; k > p; k -= 1 { order[k] = order[k - 1] }
				order[p] = base_idx
				// the marks are now p+1..q in their reversed order; restore logical order
				for a, b := p + 1, q; a < b; a, b = a + 1, b - 1 { order[a], order[b] = order[b], order[a] }
			}
			p = q
		}
	}
	sb := strings.builder_make(allocator)
	for idx in order {
		r := shaped[idx]
		if levels[idx] % 2 == 1 { r = mirror(r) }
		strings.write_rune(&sb, r)
	}
	return strings.to_string(sb)
}
