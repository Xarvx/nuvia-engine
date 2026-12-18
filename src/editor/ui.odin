package editor

import "core:text/edit"
import mu "vendor:microui"
import SDL "vendor:sdl2"

// SDL2 backend for microui (immediate-mode UI used by the editor).

UI :: struct {
	ctx:      mu.Context,
	atlas:    ^SDL.Texture,
	renderer: ^SDL.Renderer,
}

ui_init :: proc(ui: ^UI, renderer: ^SDL.Renderer) {
	ui.renderer = renderer
	mu.init(&ui.ctx,
		set_clipboard = proc(_: rawptr, text: string) -> bool {
			SDL.SetClipboardText(clone_cstr(text))
			return true
		},
		get_clipboard = proc(_: rawptr) -> (string, bool) {
			t := SDL.GetClipboardText()
			if t == nil { return "", false }
			return string(t), true
		},
	)
	// the text-edit state needs allocators for its undo history (nil allocators crash on the 2nd keystroke)
	edit.init(&ui.ctx.textbox_state, context.allocator, context.allocator)
	ui.ctx.text_width = mu.default_atlas_text_width
	ui.ctx.text_height = mu.default_atlas_text_height

	// atlas: white pixels, alpha = microui's built-in font/icon bitmap
	rgba: [mu.DEFAULT_ATLAS_WIDTH * mu.DEFAULT_ATLAS_HEIGHT][4]u8
	for a, i in mu.default_atlas_alpha { rgba[i] = {255, 255, 255, a} }
	ui.atlas = SDL.CreateTexture(renderer, .RGBA32, .STATIC, mu.DEFAULT_ATLAS_WIDTH, mu.DEFAULT_ATLAS_HEIGHT)
	SDL.UpdateTexture(ui.atlas, nil, &rgba[0], 4 * mu.DEFAULT_ATLAS_WIDTH)
	SDL.SetTextureBlendMode(ui.atlas, .BLEND)
}

clone_cstr :: proc(s: string) -> cstring {
	// SDL copies the clipboard text, so a temp allocation is enough
	return cstring(raw_data(append_nul(s)))
}

append_nul :: proc(s: string) -> []byte {
	b := make([]byte, len(s) + 1, context.temp_allocator)
	copy(b, s)
	return b
}

ui_event :: proc(ui: ^UI, e: ^SDL.Event, mouse_over_viewport: bool) {
	ctx := &ui.ctx
	#partial switch e.type {
	case .MOUSEMOTION: mu.input_mouse_move(ctx, e.motion.x, e.motion.y)
	case .MOUSEWHEEL:
		if !mouse_over_viewport { mu.input_scroll(ctx, e.wheel.x * 30, e.wheel.y * -30) }
	case .TEXTINPUT:
		mu.input_text(ctx, string(cstring(&e.text.text[0])))
	case .MOUSEBUTTONDOWN, .MOUSEBUTTONUP:
		btn: mu.Mouse
		switch e.button.button {
		case SDL.BUTTON_LEFT:   btn = .LEFT
		case SDL.BUTTON_RIGHT:  btn = .RIGHT
		case SDL.BUTTON_MIDDLE: btn = .MIDDLE
		case: return
		}
		if e.type == .MOUSEBUTTONDOWN { mu.input_mouse_down(ctx, e.button.x, e.button.y, btn) } else { mu.input_mouse_up(ctx, e.button.x, e.button.y, btn) }
	case .KEYDOWN, .KEYUP:
		k: mu.Key
		#partial switch e.key.keysym.sym {
		case .LSHIFT, .RSHIFT: k = .SHIFT
		case .LCTRL, .RCTRL:   k = .CTRL
		case .LALT, .RALT:     k = .ALT
		case .BACKSPACE:       k = .BACKSPACE
		case .DELETE:          k = .DELETE
		case .RETURN, .KP_ENTER: k = .RETURN
		case .LEFT:            k = .LEFT
		case .RIGHT:           k = .RIGHT
		case .HOME:            k = .HOME
		case .END:             k = .END
		case .A:               k = .A
		case .X:               k = .X
		case .C:               k = .C
		case .V:               k = .V
		case: return
		}
		if e.type == .KEYDOWN { mu.input_key_down(ctx, k) } else { mu.input_key_up(ctx, k) }
	}
}

ui_render :: proc(ui: ^UI) {
	r := ui.renderer
	cmd: ^mu.Command
	SDL.RenderSetClipRect(r, nil)
	for variant in mu.next_command_iterator(&ui.ctx, &cmd) {
		switch v in variant {
		case ^mu.Command_Clip:
			rect := SDL.Rect{v.rect.x, v.rect.y, v.rect.w, v.rect.h}
			if v.rect.w >= 0x100000 { SDL.RenderSetClipRect(r, nil) } else { SDL.RenderSetClipRect(r, &rect) }
		case ^mu.Command_Rect:
			SDL.SetRenderDrawColor(r, v.color.r, v.color.g, v.color.b, v.color.a)
			rect := SDL.Rect{v.rect.x, v.rect.y, v.rect.w, v.rect.h}
			SDL.RenderFillRect(r, &rect)
		case ^mu.Command_Text:
			SDL.SetTextureColorMod(ui.atlas, v.color.r, v.color.g, v.color.b)
			SDL.SetTextureAlphaMod(ui.atlas, v.color.a)
			x := v.pos.x
			for ch in v.str {
				if ch & 0xc0 == 0x80 { continue }
				src := mu.default_atlas[mu.DEFAULT_ATLAS_FONT + min(int(ch), 127)]
				dst := SDL.Rect{x, v.pos.y, src.w, src.h}
				s := SDL.Rect{src.x, src.y, src.w, src.h}
				SDL.RenderCopy(r, ui.atlas, &s, &dst)
				x += src.w
			}
		case ^mu.Command_Icon:
			src := mu.default_atlas[int(v.id)]
			x := v.rect.x + (v.rect.w - src.w) / 2
			y := v.rect.y + (v.rect.h - src.h) / 2
			SDL.SetTextureColorMod(ui.atlas, v.color.r, v.color.g, v.color.b)
			SDL.SetTextureAlphaMod(ui.atlas, v.color.a)
			s := SDL.Rect{src.x, src.y, src.w, src.h}
			dst := SDL.Rect{x, y, src.w, src.h}
			SDL.RenderCopy(r, ui.atlas, &s, &dst)
		case ^mu.Command_Jump:
		}
	}
	SDL.RenderSetClipRect(r, nil)
}

// Fixed-width text (used by the code editor): one cell per rune, atlas glyphs centred in the cell.
ui_glyph :: proc(ui: ^UI, ch: u8, x, y: i32, c: [4]u8) {
	src := mu.default_atlas[mu.DEFAULT_ATLAS_FONT + min(int(ch), 127)]
	SDL.SetTextureColorMod(ui.atlas, c[0], c[1], c[2])
	SDL.SetTextureAlphaMod(ui.atlas, c[3])
	s := SDL.Rect{src.x, src.y, src.w, src.h}
	dst := SDL.Rect{x + (CELL_W - src.w) / 2, y, src.w, src.h}
	SDL.RenderCopy(ui.renderer, ui.atlas, &s, &dst)
}

ui_text_mono :: proc(ui: ^UI, x, y: i32, s: string, c: [4]u8) {
	px := x
	for ch in s {
		if ch & 0xC0 != 0x80 {
			ui_glyph(ui, u8(min(int(ch), 127)), px, y, c)
			px += CELL_W
		}
	}
}
