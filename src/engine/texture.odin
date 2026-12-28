package engine

import "core:fmt"
import "core:strings"
import "core:time"
import SDL "vendor:sdl2"
import stbi "vendor:stb/image"

// The pictures of a game, each one read once. One that is not there, or cannot be read, is a chequered square: it is seen
// where it should be, and while developing it is looked for again until it appears.

Texture :: struct {
	handle:    ^SDL.Texture,
	size:      Vec2,
	path:      string,    // what the scene asked for (and what is saved)
	file:      string,    // the file it was read from: `path`, or its version for the current language (assets_i18n.odin)
	missing:   bool,
	problem:   string,    // of a missing one: "is not there"
	tried:     time.Tick, // when it was last looked for
	stamp:     i64,       // when the file was written
	image3:    ^Image3,   // its pixels for 3D surfaces, made on first use (model3d.odin)
	no_image3: bool,
}

MISSING_SIZE :: 32 // pixels per side of the chequered square

// Always gives one: `missing` says whether it is the real picture.
load_texture :: proc(path: string) -> ^Texture {
	p := normalize_path(path)
	if t, known := g.textures[p]; known { texture_look_again(t); return t }
	t := new(Texture)
	t.path = strings.clone(p)
	g.textures[t.path] = t
	texture_fill(t)
	return t
}

// Editor: reads again the pictures whose file is another one now.
textures_refresh :: proc() {
	if vfs.pack != nil { return }
	for _, t in g.textures { if !t.missing && file_mtime(fmt.tprintf("%s/%s", vfs.root, t.file)) != t.stamp { texture_fill(t) } }
}

// While developing, a picture that was missing may have come.
texture_look_again :: proc(t: ^Texture) {
	if t.missing && vfs.pack == nil && time.duration_seconds(time.tick_since(t.tried)) >= 1 { texture_fill(t) }
}

// Reads the file for the current language. When it cannot, the texture keeps what it had.
texture_fill :: proc(t: ^Texture) -> bool {
	t.tried = time.tick_now()
	file := localized_path(t.path)
	w, h, channels: i32
	pixels: [^]u8
	data, found := vfs_read_temp(file)
	if found { pixels = stbi.load_from_memory(raw_data(data), i32(len(data)), &w, &h, &channels, 4) }
	defer stbi.image_free(pixels)
	if pixels == nil {
		t.problem = found ? "is not a picture that can be read (PNG and JPEG work)" : "is not there"
		if t.size == {} || (t.handle == nil && g.renderer != nil) {
			t.missing, t.size = true, {MISSING_SIZE, MISSING_SIZE}
			squares: [MISSING_SIZE * MISSING_SIZE]u32
			for &p, i in squares { p = (i % MISSING_SIZE / 8 + i / MISSING_SIZE / 8) % 2 == 0 ? 0xFFC45CFF : 0xFF33212B } // ABGR
			texture_upload(t, raw_data(squares[:]), MISSING_SIZE, MISSING_SIZE)
		}
		return false
	}
	texture_upload(t, pixels, w, h)
	t.size, t.missing, t.problem = {f32(w), f32(h)}, false, ""
	if vfs.pack == nil { t.stamp = file_mtime(fmt.tprintf("%s/%s", vfs.root, file)) }
	if t.file != file { delete(t.file); t.file = strings.clone(file) } // the cache of localized_path empties when the language changes
	image3_free(t.image3)
	t.image3, t.no_image3 = nil, false
	return true
}

@(private = "file")
texture_upload :: proc(t: ^Texture, pixels: rawptr, w, h: i32) {
	if g.renderer == nil { return }
	surface := SDL.CreateRGBSurfaceWithFormatFrom(pixels, w, h, 32, w * 4, u32(SDL.PixelFormatEnum.RGBA32))
	if surface == nil { return }
	defer SDL.FreeSurface(surface)
	handle := SDL.CreateTextureFromSurface(g.renderer, surface)
	if handle == nil { warn("the picture %s, of %dx%d, does not fit in this graphics card: %s", t.path, w, h, SDL.GetError()); return }
	if t.handle != nil { SDL.DestroyTexture(t.handle) }
	t.handle = handle
}
