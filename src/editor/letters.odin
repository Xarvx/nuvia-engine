package editor

import "core:fmt"
import "core:math"
import "core:os"
import "core:path/filepath"
import "core:strings"
import SDL "vendor:sdl2"
import tt "vendor:stb/truetype"
import "../engine"
import "../uni"

// The letters of the editor. Each one is drawn the first time that it is needed, in a sheet of its font, from the first file that
// has it: the one of the font, those that `nuvia fonts install` leaves beside the program, and those of the system. So the editor
// can be shown, and the texts of a game written, in any language that this computer can read.

@(private = "file")
SHEET :: 512 // pixels per side
@(private = "file")
SHEETS :: 12 // of a font; when they are full everything is forgotten, and each letter is drawn again when it is needed

Letter :: struct {
	sheet: ^SDL.Texture, // nil = there is nothing to see
	at:    SDL.Rect,     // in the sheet
	from:  [2]f32,       // where its corner goes, from the pen (y goes down)
	width: f32,          // how much the pen advances
	drawn: bool,
}

@(private = "file")
Sheet :: struct { tex: ^SDL.Texture, x, y, row: i32 }

// Sizes in pixels of the screen, but for `height`.
UI_Font :: struct {
	own:    engine.Font_File,
	scale:  f32,            // from the units of its file
	em:     f32,            // that of the other files is the same, and their letters look as big
	ascent: f32,
	height: i32,            // of a line, in UI units
	cell:   f32,            // no letter is wider; 0 = each one is as wide as it is
	secret: bool,           // they are all dots
	weight: [256]u8,        // how each gray is drawn
	common: [256]Letter,    // nearly everything that is written
	rest:   map[rune]Letter,
	sheets: [dynamic]Sheet, // the last one is being filled
}

// high = pixels of its lines. thick: on a dark background letters look thin, and a power below 1 makes them heavier.
font_set :: proc(f: ^UI_Font, data: []byte, high, ui_scale, thick, cell: f32) {
	font_forget(f)
	f.own = {data = data}
	if engine.font_start(&f.own) != "" { return } // it is inside of the program: it is always right
	up, down, gap: i32
	tt.GetFontVMetrics(&f.own.info, &up, &down, &gap)
	f.scale = tt.ScaleForPixelHeight(&f.own.info, high)
	f.em = f.scale / tt.ScaleForMappingEmToPixels(&f.own.info, 1)
	f.ascent = f32(up) * f.scale
	f.height = i32(math.ceil(f32(up - down + gap) * f.scale / ui_scale))
	f.cell = cell
	for &w, i in f.weight { w = u8(math.pow(f32(i) / 255, thick) * 255 + 0.5) }
}

@(private = "file")
font_forget :: proc(f: ^UI_Font) {
	for s in f.sheets { SDL.DestroyTexture(s.tex) } // what was drawn with them in this frame goes out before
	clear(&f.sheets)
	clear(&f.rest)
	f.common = {}
}

// Another language goes first now.
letters_forget :: proc() { for &f in ed.ui.fonts { font_forget(&f) } }

letter_of :: proc(f: ^UI_Font, r: rune) -> Letter {
	if r >= 0 && int(r) < len(f.common) {
		if !f.common[r].drawn { l := letter_draw(f, r); f.common[r] = l }
		return f.common[r]
	}
	if l, ok := f.rest[r]; ok { return l }
	l := letter_draw(f, r)
	f.rest[r] = l
	return l
}

@(private = "file")
letter_draw :: proc(f: ^UI_Font, r: rune) -> Letter {
	l := Letter{drawn = true}
	r := f.secret ? '•' : r
	switch r { // they only say how to join or to order the others
	case 0xAD, 0x200B ..= 0x200F, 0x202A ..= 0x202E, 0x2060 ..= 0x2069, 0xFE00 ..= 0xFE0F, 0xFEFF: return l
	}
	file, scale := &f.own, f.scale
	glyph := engine.glyph_of(file, r)
	if glyph == 0 {
		file, glyph = letter_elsewhere(r)
		if file == nil { return r == '?' ? l : letter_of(f, '?') }
		scale = f.em * tt.ScaleForMappingEmToPixels(&file.info, 1)
	}
	advance, side: i32
	tt.GetGlyphHMetrics(&file.info, glyph, &advance, &side)
	if room := f.cell * f32(max(uni.cells(r), 1)); f.cell > 0 && f32(advance) * scale > room { scale = room / f32(advance) }
	l.width = f32(advance) * scale
	gray, from, size, fits := engine.glyph_picture(file, glyph, scale)
	if !fits && r != '?' { return letter_of(f, '?') }
	if len(gray) == 0 { return l }
	s := sheet_with_room(f, size)
	if s == nil { return l }
	pixels := make([][4]u8, len(gray), context.temp_allocator)
	for g, i in gray { pixels[i] = {255, 255, 255, f.weight[g]} }
	l.sheet, l.at, l.from = s.tex, {s.x, s.y, size.x, size.y}, {f32(from.x), f32(from.y)}
	SDL.UpdateTexture(s.tex, &l.at, raw_data(pixels), size.x * 4)
	s.x += size.x + 1
	s.row = max(s.row, size.y)
	return l
}

@(private = "file")
sheet_with_room :: proc(f: ^UI_Font, size: [2]i32) -> ^Sheet {
	if size.x > SHEET || size.y > SHEET { return nil }
	if len(f.sheets) > 0 {
		s := &f.sheets[len(f.sheets) - 1]
		if s.x + size.x > SHEET { s.x, s.y, s.row = 0, s.y + s.row + 1, 0 }
		if s.y + size.y <= SHEET { return s }
	}
	if len(f.sheets) == SHEETS { font_forget(f) }
	tex := SDL.CreateTexture(ed.ui.renderer, .RGBA32, .STATIC, SHEET, SHEET)
	if tex == nil { return nil }
	SDL.SetTextureBlendMode(tex, .BLEND)
	SDL.SetTextureScaleMode(tex, .Nearest) // each one goes to whole pixels
	append(&f.sheets, Sheet{tex = tex})
	return &f.sheets[len(f.sheets) - 1]
}

// ---------------- the other files ----------------

@(private = "file")
Other :: struct { file, lang: string } // lang = the language that it is made for, which goes first when it is that of the editor

when ODIN_OS == .Windows {
	@(private = "file")
	OTHERS := []Other{
		{"segoeui.ttf", ""},                                              // Arabic, Hebrew, Armenian, Georgian
		{"LeelawUI.ttf", ""}, {"Nirmala.ttf", ""}, {"Nirmala.ttc", ""},   // Thai, Lao, Khmer; those of India
		{"mmrtext.ttf", ""}, {"ebrima.ttf", ""}, {"himalaya.ttf", ""},    // Burmese; those of Africa; Tibetan
		{"NotoSansSC.ttf", "zh"}, {"msyh.ttc", "zh"}, {"simsun.ttc", "zh"},
		{"NotoSansJP.ttf", "ja"}, {"YuGothM.ttc", "ja"}, {"msgothic.ttc", "ja"},
		{"NotoSansKR.ttf", "ko"}, {"malgun.ttf", "ko"},
		{"NotoSansTC.ttf", "zh-TW"}, {"msjh.ttc", "zh-TW"},
		{"seguisym.ttf", ""},                                             // signs
	}
} else when ODIN_OS == .Darwin {
	@(private = "file")
	OTHERS := []Other{
		{"NotoSansSC.ttf", "zh"}, {"NotoSansJP.ttf", "ja"}, {"NotoSansKR.ttf", "ko"}, {"NotoSansTC.ttf", "zh-TW"},
		{"Arial Unicode.ttf", ""},                                        // nearly all of them
		{"Hiragino Sans GB.ttc", "zh"}, {"AppleSDGothicNeo.ttc", "ko"},
		{"GeezaPro.ttc", ""}, {"ArialHB.ttc", ""}, {"Thonburi.ttc", ""}, {"Kohinoor.ttc", ""},
	}
} else {
	@(private = "file")
	OTHERS := []Other{
		{"DejaVuSans.ttf", ""},                                           // Arabic, Hebrew, Armenian, Georgian, signs
		{"NotoSansArabic-Regular.ttf", ""}, {"NotoSansHebrew-Regular.ttf", ""}, {"NotoSansThai-Regular.ttf", ""},
		{"NotoSansDevanagari-Regular.ttf", ""}, {"NotoSansBengali-Regular.ttf", ""}, {"NotoSansTamil-Regular.ttf", ""},
		{"FreeSans.ttf", ""},                                             // a bit of everything
		{"NotoSansSC.ttf", "zh"}, {"NotoSansJP.ttf", "ja"}, {"NotoSansKR.ttf", "ko"}, {"NotoSansTC.ttf", "zh-TW"},
		{"NotoSansCJK-Regular.ttc", "zh"}, {"wqy-microhei.ttc", "zh"}, {"DroidSansFallbackFull.ttf", "zh"},
	}
}

@(private = "file")
opened: map[string]^engine.Font_File // by name; nil = it is not here, or it cannot be read

@(private = "file")
letter_elsewhere :: proc(r: rune) -> (file: ^engine.Font_File, glyph: i32) {
	for first in ([2]bool{true, false}) {
		for o in OTHERS {
			if (o.lang == lang.code) != first { continue }
			if o.file not_in opened { opened[o.file] = other_open(o.file) }
			file = opened[o.file]
			if file == nil { continue }
			glyph = engine.glyph_of(file, r)
			if glyph > 0 { return }
		}
	}
	return nil, 0
}

@(private = "file")
other_open :: proc(name: string) -> ^engine.Font_File {
	path := other_find(name)
	if path == "" { return nil }
	data, ok := engine.map_file(path) // some have 20 MB, of which very little is read
	if !ok { return nil }
	f := new(engine.Font_File)
	f.data = data
	if engine.font_start(f) != "" { engine.unmap_file(data); free(f); return nil }
	return f
}

@(private = "file")
other_find :: proc(name: string) -> string {
	if exe, err := os.get_executable_path(context.temp_allocator); err == nil {
		if path := fmt.tprintf("%s/fonts/%s", filepath.dir(exe), name); os.exists(path) { return path }
	}
	env :: proc(name: string) -> string { return os.get_env(name, context.temp_allocator) }
	when ODIN_OS == .Windows {
		for folder in ([]string{fmt.tprintf("%s/Fonts", env("SystemRoot")), fmt.tprintf("%s/Microsoft/Windows/Fonts", env("LOCALAPPDATA"))}) {
			if path := fmt.tprintf("%s/%s", folder, name); os.exists(path) { return path }
		}
		return ""
	} else { // each system puts them in folders of its own
		@(static) places: map[string]string
		@(static) looked: bool
		look :: proc(folder: string, depth := 0) {
			infos, _ := os.read_all_directory_by_path(folder, context.temp_allocator)
			for i in infos {
				path := fmt.tprintf("%s/%s", folder, i.name)
				if i.type == .Directory { if depth < 5 { look(path, depth + 1) }; continue }
				for o in OTHERS { if o.file == i.name && o.file not_in places { places[o.file] = strings.clone(path) } }
			}
		}
		if !looked {
			looked = true
			home := env("HOME")
			folders := ODIN_OS == .Darwin ? []string{"/System/Library/Fonts", "/Library/Fonts", fmt.tprintf("%s/Library/Fonts", home)} : []string{"/usr/share/fonts", "/usr/local/share/fonts", fmt.tprintf("%s/.local/share/fonts", home), fmt.tprintf("%s/.fonts", home)}
			for f in folders { look(f) }
		}
		return places[name]
	}
}

_ :: strings
