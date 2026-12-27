package editor

import "core:os"
import "../engine"

// Editor translations (UI text of the editor itself; the game's own languages live in engine/i18n.odin).
// Texts in the source are written in English and are also the keys: T("Add node") returns the translation for the
// current language, or the English text when there is none. The table is src/editor/lang/editor.nlf (same .nlf format as
// the games use, docs/I18N.md), embedded in the executable.
//
// Node names, KScript (keywords, API names, code) and file names are never translated.

EDITOR_LANG_DATA :: #load("lang/editor.nlf", string)

Lang_State :: struct {
	table: ^engine.Nlf,
	index: map[string]^engine.Nlf_Entry,
	code:  string, // "en" when nothing to translate
	want:  string, // what the user chose: a code, or "" / "auto"
}

lang: Lang_State

lang_init :: proc() {
	lang.table = engine.nlf_parse(EDITOR_LANG_DATA, "editor.nlf")
	lang.index = make(map[string]^engine.Nlf_Entry)
	for &e in lang.table.entries { lang.index[e.key] = &e }
	if f := os.get_env("NUVIA_EDITOR_LANG", context.temp_allocator); f != "" { engine.set_text(&lang.want, f) } // a test
	lang_apply()
}

lang_available :: proc() -> []string { return lang.table.languages[:] }

lang_apply :: proc() {
	code := lang.want
	if code == "auto" || code == "" {
		code = "en"
		list := engine.i18n_preferred_languages()
		for l in list {
			for c in lang.table.languages { if c == l { code = c; break } }
			if code != "en" { break }
		}
		if code == "zh" { // Hong Kong and Macau read traditional characters too
			for l in list { if l == "zh-HK" || l == "zh-MO" || l == "zh-hant" { code = "zh-TW"; break } }
		}
	}
	if lang.code != code { cjk_reset() } // the CJK font order depends on the language
	lang.code = code
}

// Translation of an English UI text (or format string).
T :: proc(s: string) -> string {
	if lang.code == "en" || lang.code == "" { return s }
	if e, ok := lang.index[s]; ok {
		if v, found := e.values[lang.code]; found && v != "" { return v }
	}
	return s
}

lang_name :: proc(code: string) -> string {
	if n, ok := lang.table.names[code]; ok && n != "" { return n }
	return engine.language_name(code)
}

lang_set :: proc(want: string) {
	engine.set_text(&lang.want, want)
	lang_apply()
	save_prefs()
}
