package editor

import "core:fmt"
import "core:math"
import "core:os"
import "core:path/filepath"
import "core:strings"
import SDL "vendor:sdl2"
import tt "vendor:stb/truetype"
import "../engine"

// Characters the editor fonts do not bake (Japanese, Chinese, Korean...) are rasterised on demand from the Noto Sans files in
// <nuvia dir>/fonts/ (installed with `nuvia fonts install`; they are big, so they are not embedded in the editor).
// The font for the editor's language goes first (ja -> JP, ko -> KR, zh -> SC), then the other ones.

CJK_PAGE :: 1024
CJK_MAX_PAGES :: 6

Cjk_Face :: struct { data: []byte, info: tt.fontinfo, upem: f32 }

Cjk_Page :: struct { tex: ^SDL.Texture, x, y, row_h: i32 }

Cjk_Glyph :: struct { ch: tt.bakedchar, tex: ^SDL.Texture }

// per UI font: the glyph cache and what is needed to rasterise at the font's size
Cjk_Cache :: struct {
	glyphs: map[rune]Cjk_Glyph,
	pages:  [dynamic]Cjk_Page,
	epoch:  int,
	em_px:  f32, // pixels per em of the main font (CJK faces are scaled to the same em so they sit on its baseline)
	gamma:  f32,
	renderer: ^SDL.Renderer,
}

cjk: struct {
	faces:  [dynamic]Cjk_Face,
	loaded: bool,
	epoch:  int,
	missing_noted: bool,
}

CJK_FILES :: [?]string{"NotoSansJP.ttf", "NotoSansKR.ttf", "NotoSansSC.ttf", "NotoSansTC.ttf"}

cjk_fonts_dir :: proc() -> string {
	exe, err := os.get_executable_path(context.temp_allocator)
	if err != nil { return "fonts" }
	d, _ := filepath.join({filepath.dir(exe), "fonts"}, context.temp_allocator)
	return d
}

// Forget the loaded faces and every cached glyph (the editor language changed, so the order of the faces changes).
cjk_reset :: proc() {
	for f in cjk.faces { delete(f.data) }
	clear(&cjk.faces)
	cjk.loaded = false
	cjk.epoch += 1
}

cjk_load :: proc() {
	cjk.loaded = true
	first := ""
	switch lang.code {
	case "ja": first = "NotoSansJP.ttf"
	case "ko": first = "NotoSansKR.ttf"
	case "zh": first = "NotoSansSC.ttf"
	case "zh-TW": first = "NotoSansTC.ttf"
	}
	order := make([dynamic]string, context.temp_allocator)
	if first != "" { append(&order, first) }
	for n in CJK_FILES { if n != first { append(&order, n) } }
	dir := cjk_fonts_dir()
	for n in order {
		path, _ := filepath.join({dir, n}, context.temp_allocator)
		data, ok := engine.read_file(path)
		if !ok { continue }
		face := Cjk_Face{data = data}
		if !tt.InitFont(&face.info, raw_data(data), tt.GetFontOffsetForIndex(raw_data(data), 0)) { delete(data); continue }
		face.upem = 1 / tt.ScaleForMappingEmToPixels(&face.info, 1)
		append(&cjk.faces, face)
	}
	if len(cjk.faces) == 0 && !cjk.missing_noted {
		cjk.missing_noted = true
		fmt.eprintfln("no CJK fonts in %s (nuvia fonts install ja|ko|zh|all): Japanese, Chinese and Korean text shows as '?'", dir)
	}
}

cjk_free_cache :: proc(c: ^Cjk_Cache) {
	for p in c.pages { SDL.DestroyTexture(p.tex) }
	clear(&c.pages)
	clear(&c.glyphs)
}

cjk_new_page :: proc(c: ^Cjk_Cache) -> bool {
	if len(c.pages) >= CJK_MAX_PAGES { return false }
	tex := SDL.CreateTexture(c.renderer, .RGBA32, .STATIC, CJK_PAGE, CJK_PAGE)
	if tex == nil { return false }
	SDL.SetTextureBlendMode(tex, .BLEND)
	px := make([]byte, CJK_PAGE * CJK_PAGE * 4, context.temp_allocator)
	for i in 0 ..< CJK_PAGE * CJK_PAGE { px[i * 4], px[i * 4 + 1], px[i * 4 + 2] = 255, 255, 255 }
	SDL.UpdateTexture(tex, nil, raw_data(px), CJK_PAGE * 4)
	append(&c.pages, Cjk_Page{tex = tex})
	return true
}

// A glyph the baked atlases do not have. ok = false when no face has it (the caller draws '?').
cjk_glyph :: proc(c: ^Cjk_Cache, r: rune) -> (Cjk_Glyph, bool) {
	if c.epoch != cjk.epoch { cjk_free_cache(c); c.epoch = cjk.epoch }
	if g, ok := c.glyphs[r]; ok { return g, g.tex != nil || g.ch.xadvance > 0 }
	if !cjk.loaded { cjk_load() }
	fi := -1
	for &face, i in cjk.faces { if tt.FindGlyphIndex(&face.info, r) != 0 { fi = i; break } }
	if fi < 0 { c.glyphs[r] = {}; return {}, false }
	face := &cjk.faces[fi]
	sc := c.em_px / face.upem
	adv, lsb: i32
	tt.GetCodepointHMetrics(&face.info, r, &adv, &lsb)
	x0, y0, x1, y1: i32
	tt.GetCodepointBitmapBox(&face.info, r, sc, sc, &x0, &y0, &x1, &y1)
	gw, gh := x1 - x0, y1 - y0
	out := Cjk_Glyph{ch = tt.bakedchar{xoff = f32(x0), yoff = f32(y0), xadvance = f32(adv) * sc}}
	if gw > 0 && gh > 0 && gw + 2 < CJK_PAGE && gh + 2 < CJK_PAGE {
		if len(c.pages) == 0 && !cjk_new_page(c) { return {}, false }
		pg := &c.pages[len(c.pages) - 1]
		if pg.x + gw + 1 > CJK_PAGE { pg.x, pg.y, pg.row_h = 0, pg.y + pg.row_h + 1, 0 }
		if pg.y + gh + 1 > CJK_PAGE {
			if !cjk_new_page(c) { return {}, false }
			pg = &c.pages[len(c.pages) - 1]
		}
		bmp := make([]byte, int(gw * gh), context.temp_allocator)
		tt.MakeCodepointBitmap(&face.info, raw_data(bmp), gw, gh, gw, sc, sc, r)
		rgba := make([]byte, int(gw * gh) * 4, context.temp_allocator)
		for i in 0 ..< int(gw * gh) {
			a := bmp[i]
			if c.gamma > 0 && c.gamma != 1 { a = u8(clamp(math.pow(f32(a) / 255, c.gamma) * 255 + 0.5, 0, 255)) }
			rgba[i * 4], rgba[i * 4 + 1], rgba[i * 4 + 2], rgba[i * 4 + 3] = 255, 255, 255, a
		}
		SDL.UpdateTexture(pg.tex, &SDL.Rect{pg.x, pg.y, gw, gh}, raw_data(rgba), gw * 4)
		out.tex = pg.tex
		out.ch.x0, out.ch.y0, out.ch.x1, out.ch.y1 = u16(pg.x), u16(pg.y), u16(pg.x + gw), u16(pg.y + gh)
		pg.x += gw + 1
		pg.row_h = max(pg.row_h, gh)
	}
	c.glyphs[r] = out
	return out, true
}

// Languages that need the CJK files: shows a hint in the console when they are missing.
cjk_language :: proc(code: string) -> bool { return code == "ja" || code == "ko" || code == "zh" || code == "zh-TW" }

cjk_installed :: proc() -> bool {
	if !cjk.loaded { cjk_load() }
	return len(cjk.faces) > 0
}

_ :: strings
