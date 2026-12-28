package engine

import "base:runtime"
import "core:c"
import "core:math"
import SDL "vendor:sdl2"
import stbi "vendor:stb/image"

// The icon of a game (project.nuvia: icon), in the sizes that each system wants it.

Picture :: struct { pixels: []u8, w, h: int } // RGBA, from the top

picture_read :: proc(data: []byte) -> (p: Picture, ok: bool) {
	w, h, channels: i32
	pixels := stbi.load_from_memory(raw_data(data), i32(len(data)), &w, &h, &channels, 4)
	if pixels == nil { return }
	return {pixels[:int(w) * int(h) * 4], int(w), int(h)}, true
}

picture_free :: proc(p: ^Picture) { stbi.image_free(raw_data(p.pixels)); p^ = {} }

// The whole picture in a square of `size` pixels per side, in the middle, with nothing around it.
picture_square :: proc(p: Picture, size: int) -> []u8 {
	out := make([]u8, size * size * 4, context.temp_allocator)
	k := f64(size) / f64(max(p.w, p.h))
	w, h := max(int(f64(p.w) * k + 0.5), 1), max(int(f64(p.h) * k + 0.5), 1)
	picture_put(out, size, p, {(size - w) / 2, (size - h) / 2}, {w, h})
	return out
}

// Puts it, `wide` pixels big, in a square of `size` pixels per side that has nothing there, with its corner at `at`. A small one grows
// in blocks, as pixel art does, and the others without steps in their edges.
picture_put :: proc(out: []u8, size: int, p: Picture, at, wide: [2]int) {
	w, h := wide.x, wide.y
	grows := w >= p.w
	blocks := grows && (max(p.w, p.h) <= 64 || w >= p.w * 4)
	for y in max(-at.y, 0) ..< min(h, size - at.y) {
		y0, y1 := f64(y) * f64(p.h) / f64(h), f64(y + 1) * f64(p.h) / f64(h)
		for x in max(-at.x, 0) ..< min(w, size - at.x) {
			to := out[((y + at.y) * size + x + at.x) * 4:]
			x0, x1 := f64(x) * f64(p.w) / f64(w), f64(x + 1) * f64(p.w) / f64(w)
			if blocks { copy(to[:4], p.pixels[(int((y0 + y1) / 2) * p.w + int((x0 + x1) / 2)) * 4:]); continue }
			sum: [4]f64 // of the pixels that fall in this one, each as much as it does; what is not seen gives no colour
			if grows { // it is between four of them
				mx, my := (x0 + x1) / 2 - 0.5, (y0 + y1) / 2 - 0.5
				ix, iy := math.floor(mx), math.floor(my)
				for corner in 0 ..< 4 {
					sx, sy := clamp(int(ix) + corner & 1, 0, p.w - 1), clamp(int(iy) + corner >> 1, 0, p.h - 1)
					part := (corner & 1 == 1 ? mx - ix : 1 - mx + ix) * (corner >> 1 == 1 ? my - iy : 1 - my + iy)
					s := p.pixels[(sy * p.w + sx) * 4:]
					a := f64(s[3]) * part
					sum += {f64(s[0]) * a, f64(s[1]) * a, f64(s[2]) * a, a}
				}
				if sum.a <= 0 { continue }
				for i in 0 ..< 3 { to[i] = u8(sum[i] / sum.a + 0.5) }
				to[3] = u8(min(sum.a + 0.5, 255))
				continue
			}
			for sy in int(y0) ..< min(int(y1) + 1, p.h) {
				tall := min(f64(sy + 1), y1) - max(f64(sy), y0)
				for sx in int(x0) ..< min(int(x1) + 1, p.w) {
					part := tall * (min(f64(sx + 1), x1) - max(f64(sx), x0))
					if part <= 0 { continue }
					s := p.pixels[(sy * p.w + sx) * 4:]
					a := f64(s[3]) * part
					sum += {f64(s[0]) * a, f64(s[1]) * a, f64(s[2]) * a, a}
				}
			}
			if sum.a <= 0 { continue }
			for i in 0 ..< 3 { to[i] = u8(sum[i] / sum.a + 0.5) }
			to[3] = u8(min(sum.a / ((y1 - y0) * (x1 - x0)) + 0.5, 255))
		}
	}
}

// (In the temp allocator.)
png_of :: proc(pixels: []u8, w, h: int) -> []byte {
	Out :: struct { bytes: [dynamic]byte, ctx: runtime.Context }
	out := Out{make([dynamic]byte, context.temp_allocator), context}
	stbi.write_png_to_func(proc "c" (to, data: rawptr, size: c.int) {
		out := (^Out)(to)
		context = out.ctx
		append(&out.bytes, ..([^]byte)(data)[:size])
	}, rawptr(&out), i32(w), i32(h), 4, raw_data(pixels), c.ptrdiff_t(w) * 4)
	return out.bytes[:]
}

// The window has the icon of the game: in the task bar, and in its own bar.
@(private)
window_icon :: proc() {
	when ODIN_OS == .Windows { if vfs.pack != nil { return } } // the program has it, in every size (command/exe.odin)
	if g.project.icon == "" { return }
	data, found := vfs_read_temp(g.project.icon)
	if !found { return } // `nuvia check` says it
	p, ok := picture_read(data)
	if !ok { warn("project.nuvia: icon: %s is not a picture that can be read (PNG and JPEG work)", g.project.icon); return }
	defer picture_free(&p)
	SIZE :: 64
	surface := SDL.CreateRGBSurfaceWithFormatFrom(raw_data(picture_square(p, SIZE)), SIZE, SIZE, 32, SIZE * 4, u32(SDL.PixelFormatEnum.RGBA32))
	if surface == nil { return }
	SDL.SetWindowIcon(g.window, surface)
	SDL.FreeSurface(surface)
}
