package editor

import "core:fmt"
import "core:strings"
import "core:sync"
import "core:thread"
import SDL "vendor:sdl2"
import mu "vendor:microui"
import stbi "vendor:stb/image"
import "../engine"

// What a file of the project has inside, without opening it. The pictures are seen in small wherever they are listed, and bigger under the
// pointer; the sounds are heard with a click.

// ---------------- pictures ----------------

SMALL :: 20  // of a row, in units of the interface
LARGE :: 256 // under the pointer: the longest side has no more than this

// A picture made to a size.
@(private = "file")
Shown :: struct {
	path:   string,
	stamp:  i64, // when the file it was made from was written; 0 = it has to be made
	handle: ^SDL.Texture, // nil = there is none yet, or it cannot be read
	part:   [2]i32, // of the texture, the pixels it has
	real:   [2]i32, // how big the picture is; 0 = it cannot be read
	bytes:  int,
}

@(private = "file") small: map[string]^Shown
@(private = "file") large: Shown
@(private = "file") made_for: f32 // the scale of the interface they are made for

// They are read and made small in a thread of its own, one after the other: a big one takes a tenth of a second.
@(private = "file")
work: struct {
	start:   sync.Sema,
	state:   enum { Free, Asked, Done }, // atomic: when it is Asked, the rest is of the thread
	started: bool,
	large:   bool,
	size:    int, // the pixels the longest side can have
	file:    string,
	it:      Shown,
	pixels:  []u8, // a square of size x size
}

@(private = "file")
work_goes :: proc() {
	for {
		sync.sema_wait(&work.start)
		it := &work.it
		it.handle, it.part, it.real, it.bytes, work.pixels = nil, {}, {}, 0, nil
		if data, ok := engine.read_file(work.file); ok {
			w, h, channels: i32
			if stbi.info_from_memory(raw_data(data), i32(len(data)), &w, &h, &channels) != 0 && int(w) * int(h) <= 100_000_000 {
				if p, good := engine.picture_read(data); good {
					it.real, it.bytes = {w, h}, len(data)
					k := f32(work.size) / f32(max(w, h))
					if work.large && k > 1 { k = k < 2 ? 1 : min(f32(int(k)), 8) } // a small one is seen with big pixels
					it.part = {max(i32(f32(w) * k + 0.5), 1), max(i32(f32(h) * k + 0.5), 1)}
					work.pixels = make([]u8, work.size * work.size * 4)
					engine.picture_put(work.pixels, work.size, p, {}, {int(it.part.x), int(it.part.y)})
					engine.picture_free(&p)
				}
			}
			delete(data)
		}
		sync.atomic_store(&work.state, .Done)
		SDL.PushEvent(&SDL.Event{type = .USEREVENT}) // the editor sleeps while nothing happens
		free_all(context.temp_allocator)
	}
}

// Takes what is done, and asks for the next one when there is somebody to do it.
@(private = "file")
work_ask :: proc(path: string, is_large: bool) {
	if sync.atomic_load(&work.state) == .Done {
		work.state = .Free
		it := work.it
		if it.real != {} {
			it.handle = SDL.CreateTexture(ed.ui.renderer, .RGBA32, .STATIC, i32(work.size), i32(work.size))
			SDL.UpdateTexture(it.handle, nil, raw_data(work.pixels), i32(work.size * 4))
			SDL.SetTextureBlendMode(it.handle, .BLEND)
			SDL.SetTextureScaleMode(it.handle, .Linear)
		}
		delete(work.pixels)
		to := &large
		if !work.large { to = small[it.path] }
		if to != nil {
			if to.handle != nil { SDL.DestroyTexture(to.handle) }
			if work.large { delete(to.path) } else { delete(it.path); it.path = to.path }
			to^ = it
		}
	}
	if path == "" || work.state != .Free { return }
	if !work.started {
		work.started = true
		if thread.create_and_start(work_goes, self_cleanup = true) == nil { work.state = .Asked; return } // there will be none
	}
	work.large, work.size = is_large, int(f32(is_large ? LARGE : SMALL) * ed.ui.scale + 0.5)
	engine.set_text(&work.file, project_path(path))
	work.it = {path = strings.clone(path), stamp = max(engine.file_mtime(work.file), 1)}
	sync.atomic_store(&work.state, .Asked)
	sync.sema_post(&work.start)
}

is_picture :: proc(path: string) -> bool { return path != "" && file_sort(path) == .Picture && file_there(path) }

// Draws a picture of the project in that square. false = there is nothing to be seen yet.
picture_small :: proc(ctx: ^mu.Context, path: string, r: mu.Rect, alpha: u8 = 255) -> bool {
	if made_for != ed.ui.scale { made_for = ed.ui.scale; for _, it in small { it.stamp = 0 }; large.stamp = 0 }
	it := small[path]
	if it == nil { it = new(Shown); it.path = strings.clone(path); small[it.path] = it }
	work_ask(it.stamp == 0 ? path : "", false)
	if it.handle == nil { return false }
	w, h := r.w * it.part.x / max(it.part.x, it.part.y), r.h * it.part.y / max(it.part.x, it.part.y)
	ui_picture(ctx, it.handle, {0, 0, it.part.x, it.part.y}, {r.x + (r.w - w) / 2, r.y + (r.h - h) / 2, max(w, 1), max(h, 1)}, alpha)
	return true
}

// The files may be others now: those that have changed are read again when somebody looks at them.
pictures_refresh :: proc() {
	for path, it in small { if it.stamp != 0 && engine.file_mtime(project_path(path)) != it.stamp { it.stamp = 0 } }
	if large.stamp != 0 && engine.file_mtime(project_path(large.path)) != large.stamp { large.stamp = 0 }
}

// The picture under the pointer, next to what it belongs to. Over everything else, as the other tips (ui_tip_end).
picture_tip :: proc(ui: ^UI, path: string, by: mu.Rect, win_w, win_h: i32) {
	ready := large.path == path && large.stamp != 0
	work_ask(ready ? "" : path, true)
	if large.path != path || large.stamp == 0 { return }
	says := large.real == {} ? T("It cannot be read: PNG and JPEG work") : fmt.tprintf("%d x %d px,  %s", large.real.x, large.real.y, size_text(large.bytes))
	if rule := engine.left_out(engine.g.project.export_skip, path); rule != "" { says = fmt.tprintf("%s.  %s", says, T("Out of the exported game")) }
	pic := [2]i32{i32(f32(large.part.x) / ui.scale), i32(f32(large.part.y) / ui.scale)}
	w := max(pic.x, text_width(ui, &ui.fonts[.Small], says)) + 20
	h := pic.y + tall(34) + (pic.y > 0 ? 6 : 0)
	x := by.x + by.w + 8
	if x + w > win_w - 4 { x = max(by.x - w - 8, 4) }
	y := clamp(by.y + by.h / 2 - h / 2, 4, max(win_h - h - 4, 4))
	fill_round(ui.renderer, x - 1, y - 1, w + 2, h + 2, 5, C_BORDER)
	fill_round(ui.renderer, x, y, w, h, 4, {14, 16, 21, 250})
	at := [2]i32{x + (w - pic.x) / 2, y + 10}
	for v := i32(0); v < pic.y; v += 8 { // what can be seen through it
		for u := i32(0); u < pic.x; u += 8 { fill_rect(ui.renderer, at.x + u, at.y + v, min(8, pic.x - u), min(8, pic.y - v), (u / 8 + v / 8) % 2 == 0 ? {58, 62, 74, 255} : {44, 47, 57, 255}) }
	}
	if large.handle != nil { SDL.RenderCopy(ui.renderer, large.handle, &SDL.Rect{0, 0, large.part.x, large.part.y}, &SDL.Rect{at.x, at.y, pic.x, pic.y}) }
	draw_text(ui, .Small, x + 10, y + h - tall(24), says, C_TEXT)
}

size_text :: proc(bytes: int) -> string {
	switch {
	case bytes < 1000:      return fmt.tprintf("%d B", bytes)
	case bytes < 1000_000:  return fmt.tprintf("%d KB", (bytes + 999) / 1000)
	}
	return fmt.tprintf("%.1f MB", f64(bytes) / 1e6)
}

// ---------------- sounds ----------------

// A sound of the project that is heard here. It is read each time, and not kept with those of the scenes: the file may be another one.
@(private = "file")
Heard :: struct { snd: engine.Sound, path: string, id: int }

@(private = "file") heard: [dynamic]^Heard // the ones that are not silent yet
@(private = "file") heard_at: u64          // when it was last looked at

sound_is_on :: proc(path: string) -> bool {
	for h in heard { if h.path == path && engine.audio_is_playing(h.id) { return true } }
	return false
}

// From the start; or, if it is playing, it stops.
sound_click :: proc(path: string) {
	on := sound_is_on(path)
	sound_stop()
	if on { return }
	if !engine.audio.ok && !hand_drives() { engine.audio_init() } // a test makes no noise
	h := new(Heard)
	h.path = strings.clone(path)
	h.snd.path = h.path
	append(&heard, h)
	if problem := engine.sound_read(&h.snd, path); problem != "" { set_status("%s %s", path, problem); return }
	h.id = engine.audio_play(&h.snd, 1, 1, false, false)
	if len(heard) == 1 { heard_at = sdl_ticks() }
	set_status("Sounds are played from a script: %s", fmt.tprintf("Audio.play(\"%s\")", path))
}

sound_stop :: proc() { for h in heard { engine.audio_stop(h.id, 0.05) } }

// Every frame. true = something is still playing, and there is a frame to draw when it ends.
sounds_go_on :: proc() -> bool {
	now := sdl_ticks()
	if len(heard) == 0 { // the sound card has not to be awake for nothing
		if engine.audio.ok && now - heard_at > 5000 { engine.audio_shutdown() }
		return false
	}
	engine.audio_update(f64(now - heard_at) / 1000)
	heard_at = now
	for i := 0; i < len(heard); {
		h := heard[i]
		if engine.audio_uses(&h.snd) { i += 1; continue }
		engine.sound_empty(&h.snd)
		delete(h.path)
		free(h)
		unordered_remove(&heard, i)
	}
	return len(heard) > 0
}
