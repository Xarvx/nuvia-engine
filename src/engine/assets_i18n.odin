package engine

import "core:fmt"
import "core:strings"

// Files per language. A texture or a sound can have versions for each language next to it: `logo.png` is the normal one,
// `logo.es.png` is used when the language is Spanish, `logo.es-MX.png` for Mexican Spanish. The search goes from the exact
// language to the language without region, then the project's fallback language, and ends at the file itself.
// Nothing to configure: a scene or script asks for "logo.png" and gets the right one (docs/I18N.md).

vfs_exists :: proc(path: string) -> bool {
	p := normalize_path(path)
	if vfs.pack != nil { _, ok := vfs.entries[p]; return ok }
	return file_mtime(fmt.tprintf("%s/%s", vfs.root, p)) != 0
}

@(private = "file") loc_cache: map[string]string
@(private = "file") loc_cache_version := -1

// The file to use for `base` in the current language (`base` itself when there is no version for it). The result stays valid.
localized_path :: proc(base: string) -> string {
	if loc_cache_version != i18n.version {
		for k, v in loc_cache { delete(k); delete(v) }
		clear(&loc_cache)
		loc_cache_version = i18n.version
	}
	if r, ok := loc_cache[base]; ok { return r }
	found := base
	if i18n.locale != "" && i18n.locale != PSEUDO_LOCALE {
		slash := strings.last_index_byte(base, '/')
		dot := strings.last_index_byte(base, '.')
		if dot > slash + 1 {
			stem, ext := base[:dot], base[dot:]
			lang := i18n.locale
			if i := strings.index_byte(lang, '-'); i > 0 { lang = lang[:i] }
			for code in ([]string{i18n.locale, lang, i18n.fallback}) {
				if code == "" { continue }
				cand := fmt.tprintf("%s.%s%s", stem, code, ext)
				if vfs_exists(cand) { found = cand; break }
			}
		}
	}
	r := strings.clone(found)
	loc_cache[strings.clone(base)] = r
	return r
}

// The language changed: textures that have a version for it swap their pixels in place (nodes keep the same pointer).
textures_relocalize :: proc() {
	for _, t in g.textures {
		if t.file != localized_path(t.path) { texture_fill(t) }
	}
}
