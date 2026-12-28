package editor

import SDL "vendor:sdl2"
import mu "vendor:microui"
import "../engine"

// Letters that are made with several keys, as in Chinese, Japanese or Korean: what is being made is seen where it is going to be,
// and the system shows the letters to choose from next to it.

@(private = "file") making: string
@(private = "file") at, told: mu.Rect // where who is writing is, and what the system knows

compose :: proc(text: string) { if text != making { engine.set_text(&making, text) } }

// While it is so, the keys are not for the editor.
composing :: proc() -> bool { return making != "" }

// The place of the cursor, from what has the keyboard, in each frame.
writing_at :: proc(r: mu.Rect) { at = r }

draw_composing :: proc(ui: ^UI) { // over all the rest
	if at == {} { return }
	if at != told {
		told = at
		s := ui.scale
		SDL.SetTextInputRect(&SDL.Rect{i32(f32(at.x) * s), i32(f32(at.y) * s), i32(f32(max(at.w, 1)) * s), i32(f32(at.h) * s)})
	}
	if making != "" {
		w := text_width(ui, &ui.fonts[.Sans], making)
		fill_rect(ui.renderer, at.x - 1, at.y - 1, w + 8, at.h + 2, C_ACCENT)
		fill_rect(ui.renderer, at.x, at.y, w + 6, at.h, C_BG_RAISED)
		draw_text(ui, .Sans, at.x + 3, at.y + (at.h - ui.fonts[.Sans].height) / 2, making, C_TEXT)
	}
	at = {}
}
