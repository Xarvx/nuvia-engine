package engine

import "core:fmt"
import "core:os"
import "core:strings"
import SDL "vendor:sdl2"

// The window, and what draws in it.

_ :: fmt // Android
_ :: os // the others

@(private)
window_open :: proc(editor: bool) -> bool {
	SDL.SetHint(SDL.HINT_RENDER_SCALE_QUALITY, "0") // nearest: crisp pixel art
	// Touch is handled by the engine itself (input_finger: finger 0 also drives the mouse), so SDL must not
	// synthesize mouse events from fingers as well (that would double every tap).
	if !editor {
		SDL.SetHint(SDL.HINT_TOUCH_MOUSE_EVENTS, "0")
		for e in ([]SDL.EventType{.DROPFILE, .DROPTEXT}) { SDL.EventState(e, SDL.DISABLE) } // there is nothing to do with files that are dropped on a game
	}
	// the GPU 3D backend draws with OpenGL on the window's own context: SDL_Renderer must use its GL driver (not in the editor)
	if active_backend() == .GL && !editor {
		when ODIN_PLATFORM_SUBTARGET == .Android { SDL.SetHint(SDL.HINT_RENDER_DRIVER, "opengles2") } else { SDL.SetHint(SDL.HINT_RENDER_DRIVER, "opengl") }
	}
	title := editor ? "Nuvia Editor" : strings.clone_to_cstring(g.project.name, context.temp_allocator)
	w, h := i32(g.project.width), i32(g.project.height)
	if editor { w, h = 1440, 860 }
	flags := SDL.WindowFlags{.RESIZABLE, .HIDDEN} // until it is where it goes
	if !editor { flags += {.ALLOW_HIGHDPI} }
	when ODIN_PLATFORM_SUBTARGET == .Android { flags = {.FULLSCREEN, .SHOWN, .ALLOW_HIGHDPI} } // immersive, no window chrome
	g.window = SDL.CreateWindow(title, SDL.WINDOWPOS_CENTERED, SDL.WINDOWPOS_CENTERED, w, h, flags)
	if g.window == nil { cannot_start("its window cannot be opened (%s)", SDL.GetError()); return false }
	if editor { window_dark_titlebar(g.window, {21, 23, 30}) } else { window_icon() }
	if !renderer_open(editor) { cannot_start("nothing can be drawn on this screen (%s)", SDL.GetError()); return false }
	when ODIN_PLATFORM_SUBTARGET == .Android {
		ow, oh: i32
		SDL.GetWindowSize(g.window, &w, &h)
		SDL.GetRendererOutputSize(g.renderer, &ow, &oh)
		fmt.printfln("display: window %dx%d, renderer output %dx%d, logical %dx%d", w, h, ow, oh, g.project.width, g.project.height)
	} else {
		if os.get_env("NUVIA_HIDDEN", context.temp_allocator) == "" { // for tests: everything goes on, out of sight
			if !editor { window_grow() }
			SDL.ShowWindow(g.window)
			window_fit()
		}
	}
	if !editor && g.project.fullscreen { window_set_full(true) }
	return true
}

// How many times bigger than the game its window opens: the ones of big pixels would be a stamp on the screens of today. Always
// whole times, so that all the pixels are the same, and leaving a good part of the screen (`room`) free.
window_times :: proc(w, h: int, room: [2]int) -> int { return max(min(room.x * 3 / 4 / max(w, 1), room.y * 3 / 4 / max(h, 1)), 1) }

@(private = "file")
window_grow :: proc() {
	room: SDL.Rect
	if SDL.GetDisplayUsableBounds(max(SDL.GetWindowDisplayIndex(g.window), 0), &room) != 0 { return }
	times := i32(window_times(g.project.width, g.project.height, {int(room.w), int(room.h)}))
	if times < 2 { return }
	SDL.SetWindowSize(g.window, i32(g.project.width) * times, i32(g.project.height) * times)
	SDL.SetWindowPosition(g.window, SDL.WINDOWPOS_CENTERED, SDL.WINDOWPOS_CENTERED)
}

// Over the whole screen, without a frame. On a phone it always is, and it cannot be otherwise.
window_full :: proc() -> bool {
	when ODIN_PLATFORM_SUBTARGET == .Android { return true } else {
		if g.window == nil { return g.full }
		flags := SDL.GetWindowFlags(g.window)
		return .SHOWN in flags ? .FULLSCREEN in flags : g.full
	}
}

window_set_full :: proc(on: bool) {
	g.full = on
	when ODIN_PLATFORM_SUBTARGET != .Android {
		if g.window == nil || .SHOWN not_in SDL.GetWindowFlags(g.window) { return } // a test
		SDL.SetWindowFullscreen(g.window, on ? SDL.WINDOW_FULLSCREEN_DESKTOP : {})
	}
}

// A window that is bigger than the screen gets smaller, with the same shape: a game draws to its own size anyway.
@(private = "file")
window_fit :: proc() {
	room: SDL.Rect
	w, h, top, left, bottom, right: i32
	if SDL.GetDisplayUsableBounds(max(SDL.GetWindowDisplayIndex(g.window), 0), &room) != 0 { return }
	SDL.GetWindowSize(g.window, &w, &h)
	SDL.GetWindowBordersSize(g.window, &top, &left, &bottom, &right)
	room = {room.x + left, room.y + top, room.w - left - right, room.h - top - bottom}
	k := min(f32(room.w) / f32(max(w, 1)), f32(room.h) / f32(max(h, 1)))
	if k >= 1 || k <= 0 { return }
	w, h = i32(f32(w) * k), i32(f32(h) * k)
	SDL.SetWindowSize(g.window, w, h)
	SDL.SetWindowPosition(g.window, room.x + (room.w - w) / 2, room.y + (room.h - h) / 2)
}

@(private = "file")
renderer_open :: proc(editor: bool) -> bool {
	g.renderer = SDL.CreateRenderer(g.window, -1, {.ACCELERATED, .PRESENTVSYNC})
	if g.renderer == nil { g.renderer = SDL.CreateRenderer(g.window, -1, {.SOFTWARE}) }
	if g.renderer == nil { return false }
	if !editor { SDL.RenderSetLogicalSize(g.renderer, i32(g.project.width), i32(g.project.height)) }
	SDL.SetRenderDrawBlendMode(g.renderer, .BLEND)
	return true
}

// The graphics card has forgotten everything: a phone may take it away from a game that is in the background. It is opened and
// given all of it again; until it can be, nothing is drawn.
renderer_again :: proc() {
	if g.renderer != nil { SDL.DestroyRenderer(g.renderer) } // and its textures
	for _, t in g.textures { t.handle = nil; if t.white != nil { t.white.handle = nil } }
	g.specks.handle = nil
	for s in g.fonts.sheets { s.tex.handle = nil }
	r3d.tex = nil
	gl_close()
	if !renderer_open(false) { return }
	for _, t in g.textures { texture_fill(t) }
	letters_forget()
	g.renderer_lost = false
}

// Here it waits for the screen, when the graphics card does.
show_frame :: proc() { if g.renderer != nil && !g.minimized { SDL.RenderPresent(g.renderer) } }

// Times per second that the screen where the window is shows a new frame, if the graphics card waits for it. 0 = it does not, or nobody knows.
@(private)
screen_refresh :: proc() -> f64 {
	info: SDL.RendererInfo
	if g.renderer == nil || SDL.GetRendererInfo(g.renderer, &info) != 0 || .PRESENTVSYNC not_in info.flags { return 0 }
	mode: SDL.DisplayMode
	if SDL.GetCurrentDisplayMode(max(SDL.GetWindowDisplayIndex(g.window), 0), &mode) != 0 { return 0 }
	return f64(max(mode.refresh_rate, 0))
}
