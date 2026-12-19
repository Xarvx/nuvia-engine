package editor

import "core:math"
import "core:strconv"
import "core:strings"
import img "vendor:stb/image"
import mu "vendor:microui"
import SDL "vendor:sdl2"

// SVG icons: tools/icons/svg/*.svg are rasterised by tools/icons/svgtool.py into white-on-transparent atlases
// (icons_16/24/32/48.png + icons.idx); here they are loaded as SDL textures and tinted at draw time.
// An id without an SVG falls back to the hand-coded vector icon in ui.odin.

ICON_SIZES :: [4]i32{16, 24, 32, 48}
ICON_DATA  :: [4][]byte{#load("icons/icons_16.png"), #load("icons/icons_24.png"), #load("icons/icons_32.png"), #load("icons/icons_48.png")}
ICON_INDEX :: #load("icons/icons.idx", string)

Icon_Atlas :: struct {
	tex:   [4]^SDL.Texture,
	cols:  i32,
	index: map[string]i32,
	ready: bool,
}

icon_atlas: Icon_Atlas

icons_init :: proc(r: ^SDL.Renderer) {
	if icon_atlas.ready { return }
	lines := strings.split_lines(ICON_INDEX, context.temp_allocator)
	if len(lines) < 2 { return }
	icon_atlas.cols = i32(strconv.parse_int(strings.trim_space(lines[0])) or_else 16)
	for l, i in lines[1:] {
		name := strings.trim_space(l)
		if name != "" { icon_atlas.index[strings.clone(name)] = i32(i) }
	}
	data := ICON_DATA
	for d, i in data {
		w, h, ch: i32
		px := img.load_from_memory(raw_data(d), i32(len(d)), &w, &h, &ch, 4)
		if px == nil { return }
		surf := SDL.CreateRGBSurfaceWithFormatFrom(px, w, h, 32, w * 4, u32(SDL.PixelFormatEnum.RGBA32))
		SDL.SetHint(SDL.HINT_RENDER_SCALE_QUALITY, "1")
		icon_atlas.tex[i] = SDL.CreateTextureFromSurface(r, surf)
		SDL.SetHint(SDL.HINT_RENDER_SCALE_QUALITY, "0")
		SDL.SetTextureBlendMode(icon_atlas.tex[i], .BLEND)
		SDL.FreeSurface(surf)
		img.image_free(px)
	}
	icon_atlas.ready = true
}

// Draws the SVG icon for `id` into `rc` (UI units, centred, at most 22 units wide). Returns false when there is none.
draw_svg_icon :: proc(r: ^SDL.Renderer, id: mu.Icon, rc: mu.Rect, col: [4]u8) -> bool {
	if !icon_atlas.ready { return false }
	name := svg_icon_name(id)
	if name == "" { return false }
	idx, ok := icon_atlas.index[name]
	if !ok { return false }
	sc := max(ed.ui.scale, 1)
	size := f32(min(min(rc.w, rc.h), 22)) * 1.14 // the 24-unit grid keeps a 2-unit margin: draw slightly larger
	phys := size * sc
	sizes := ICON_SIZES
	best := 0
	for s, i in sizes { if abs(f32(s) - phys) < abs(f32(sizes[best]) - phys) { best = i } }
	S := sizes[best]
	src := SDL.Rect{(idx % icon_atlas.cols) * S, (idx / icon_atlas.cols) * S, S, S}
	px := math.round((f32(rc.x) + f32(rc.w) / 2) * sc - phys / 2)
	py := math.round((f32(rc.y) + f32(rc.h) / 2) * sc - phys / 2)
	dst := SDL.FRect{px / sc, py / sc, phys / sc, phys / sc}
	t := icon_atlas.tex[best]
	SDL.SetTextureColorMod(t, col[0], col[1], col[2])
	SDL.SetTextureAlphaMod(t, col[3])
	SDL.RenderCopyF(r, t, &src, &dst)
	return true
}
