package engine

import "core:strings"

// Fonts per language (project.nuvia):
//   font.ja = fonts/MPLUS.ttf               the font Labels without their own font use while the language is ja
//   font_fallback.zh = fonts/NotoSansSC.ttf the fallback fonts tried first in zh (then the general font_fallback list)
// The exact language is tried first (`zh-TW`), then the language without region (`zh`). Han characters look different in
// Japanese, Simplified and Traditional Chinese, so each language needs its own font first.

@(private = "file") cache_version := -1
@(private = "file") cache_font: string
@(private = "file") cache_list: []string
@(private = "file") cache_joined: string
fallback_epoch := 0 // bumps when the list of fallback fonts for the current language changes

@(private = "file")
lang_codes :: proc(code: string) -> [2]string { // "" = there is no more general one
	i := strings.index_byte(code, '-')
	return {code, i > 0 ? code[:i] : ""}
}

@(private = "file")
refresh_cache :: proc() {
	if cache_version == i18n.version { return }
	cache_version = i18n.version
	cache_font = ""
	list := make([dynamic]string)
	for code in lang_codes(i18n.locale) {
		if code == "" { continue }
		if cache_font == "" { if f, ok := g.project.font_lang[code]; ok { cache_font = f } }
		if l, ok := g.project.fallback_lang[code]; ok { for p in l { append(&list, p) } }
	}
	for p in g.project.font_fallback { append(&list, p) }
	joined := strings.join(list[:], "|")
	if joined != cache_joined { fallback_epoch += 1 }
	delete(cache_joined)
	cache_joined = joined
	delete(cache_list)
	cache_list = list[:]
}

// The fallback fonts for the current language, most specific first.
fallback_fonts :: proc() -> []string {
	refresh_cache()
	return cache_list
}

// The font to use when a Label asks for `path`: its own, or the language's when it has none.
language_font :: proc(path: string, lang := "") -> string {
	if path != "" { return path }
	if lang != "" && lang != i18n.locale {
		for code in lang_codes(lang) { if f, ok := g.project.font_lang[code]; ok && code != "" { return f } }
		return ""
	}
	refresh_cache()
	return cache_font
}
