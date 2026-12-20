package editor

// Panel layout of the editor window. The sizes are the user's (drag the thin bars between panels; saved in the
// preferences). `Panel_Id` / `Dock_Area` / `lay.dock` are the seam for re-docking panels later: every panel is
// placed from this table (see `panel_rect`), so moving one to another side only changes `lay.dock`, not the panels.

import "core:strconv"
import mu "vendor:microui"
import SDL "vendor:sdl2"
import "../engine"

Panel_Id  :: enum { Scene, Files, Inspector, Console }
Dock_Area :: enum { Left, Right, Bottom }

Layout :: struct {
	left_w, right_w, console_h: i32, // 0 = automatic (a share of the window)
	left_split: i32,                 // height of the top-left panel (Scene); 0 = automatic
	dock: [Panel_Id]Dock_Area,
}

lay := Layout{dock = {.Scene = .Left, .Files = .Left, .Inspector = .Right, .Console = .Bottom}}

Splitter :: enum { None, Left, Right, Console, Left_Split }

SPLIT_HIT :: 6

lay_drag: Splitter
lay_hover: Splitter

// Fills the global panel sizes for a window of w x h (user sizes first, automatic otherwise, always within limits).
layout_compute :: proc(w, h: i32) -> (tree_h: i32) {
	left_w = lay.left_w > 0 ? lay.left_w : clamp(w * 22 / 100, 230, 360)
	right_w = lay.right_w > 0 ? lay.right_w : clamp(w * 25 / 100, 290, 420)
	console_h = lay.console_h > 0 ? lay.console_h : clamp(h * 24 / 100, 150, 240)
	left_w = clamp(left_w, 160, max(w / 2 - 40, 160))
	right_w = clamp(right_w, 200, max(w / 2 - 40, 200))
	console_h = clamp(console_h, 70, max(h - MENU_H - TAB_H - 120, 70))
	tree_h = lay.left_split > 0 ? lay.left_split : (h - MENU_H) * 55 / 100
	tree_h = clamp(tree_h, 90, max(h - MENU_H - 90, 90))
	return
}

splitter_at :: proc(mx, my, w, h: i32) -> Splitter {
	tree_h := layout_compute(w, h)
	if my < MENU_H { return .None }
	switch {
	case abs(mx - left_w) <= SPLIT_HIT / 2 && my < h: return .Left
	case abs(mx - (w - right_w)) <= SPLIT_HIT / 2: return .Right
	case mx > left_w && mx < w - right_w && abs(my - (h - console_h)) <= SPLIT_HIT / 2: return .Console
	case mx < left_w && abs(my - (MENU_H + tree_h)) <= SPLIT_HIT / 2: return .Left_Split
	}
	return .None
}

// Returns true when the event was used (the UI must not see it).
layout_event :: proc(e: ^SDL.Event, w, h: i32) -> bool {
	sc := ed.ui.scale // events come in window pixels, the layout is in UI units
	#partial switch e.type {
	case .MOUSEBUTTONDOWN:
		if e.button.button == SDL.BUTTON_LEFT {
			if s := splitter_at(i32(f32(e.button.x) / sc), i32(f32(e.button.y) / sc), w, h); s != .None && !popup_open() {
				lay_drag = s
				return true
			}
		}
	case .MOUSEMOTION:
		if lay_drag != .None {
			mx, my := i32(f32(e.motion.x) / sc), i32(f32(e.motion.y) / sc)
			switch lay_drag {
			case .Left:       lay.left_w = clamp(mx, 160, max(w / 2 - 40, 160))
			case .Right:      lay.right_w = clamp(w - mx, 200, max(w / 2 - 40, 200))
			case .Console:    lay.console_h = clamp(h - my, 70, max(h - MENU_H - TAB_H - 120, 70))
			case .Left_Split: lay.left_split = clamp(my - MENU_H, 90, max(h - MENU_H - 90, 90))
			case .None:
			}
			return true
		}
	case .MOUSEBUTTONUP:
		if lay_drag != .None && e.button.button == SDL.BUTTON_LEFT {
			lay_drag = .None
			save_prefs()
			return true
		}
	}
	return false
}

popup_open :: proc() -> bool {
	for name in POPUPS { if mu.get_container(&ed.ui.ctx, name).open { return true } }
	return false
}

layout_cursor :: proc(mx, my, w, h: i32) {
	lay_hover = lay_drag != .None ? lay_drag : splitter_at(mx, my, w, h)
	#partial switch lay_hover {
	case .Left, .Right: ed.cursor = .SizeWE
	case .Console, .Left_Split: ed.cursor = .SizeNS
	}
}

layout_draw :: proc(w, h: i32) {
	if lay_hover == .None { return }
	tree_h := layout_compute(w, h)
	r := engine.g.renderer
	SDL.SetRenderDrawColor(r, C_ACCENT[0], C_ACCENT[1], C_ACCENT[2], 255)
	switch lay_hover {
	case .Left:       SDL.RenderFillRect(r, &SDL.Rect{left_w - 1, MENU_H, 2, h - MENU_H})
	case .Right:      SDL.RenderFillRect(r, &SDL.Rect{w - right_w - 1, MENU_H, 2, h - MENU_H})
	case .Console:    SDL.RenderFillRect(r, &SDL.Rect{left_w, h - console_h - 1, w - left_w - right_w, 2})
	case .Left_Split: SDL.RenderFillRect(r, &SDL.Rect{0, MENU_H + tree_h - 1, left_w, 2})
	case .None:
	}
}

layout_reset :: proc() {
	lay.left_w, lay.right_w, lay.console_h, lay.left_split = 0, 0, 0, 0
	save_prefs()
}

layout_prefs_load :: proc(key, value: string) -> bool {
	v, ok := strconv.parse_int(value)
	if !ok { return false }
	switch key {
	case "lay_left":    lay.left_w = i32(v)
	case "lay_right":   lay.right_w = i32(v)
	case "lay_console": lay.console_h = i32(v)
	case "lay_split":   lay.left_split = i32(v)
	case: return false
	}
	return true
}
