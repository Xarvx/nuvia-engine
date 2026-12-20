package engine

// Gives the editor window a dark title bar to match its palette (Windows 10 2004+ / 11); no-op elsewhere.

import SDL "vendor:sdl2"

when ODIN_OS == .Windows {
	foreign import dwmapi "system:dwmapi.lib"

	@(default_calling_convention = "system")
	foreign dwmapi {
		DwmSetWindowAttribute :: proc(hwnd: rawptr, attr: u32, value: rawptr, size: u32) -> i32 ---
	}
}

// caption: title bar colour as {r, g, b} (honoured on Windows 11; Windows 10 only switches to its dark title bar).
window_dark_titlebar :: proc(window: ^SDL.Window, caption: [3]u8) {
	when ODIN_OS == .Windows {
		info: SDL.SysWMinfo
		SDL.GetVersion(&info.version)
		if !SDL.GetWindowWMInfo(window, &info) { return }
		hwnd := rawptr(info.info.win.window)
		on: i32 = 1
		if DwmSetWindowAttribute(hwnd, 20, &on, size_of(on)) != 0 { DwmSetWindowAttribute(hwnd, 19, &on, size_of(on)) }
		col := u32(caption[0]) | u32(caption[1]) << 8 | u32(caption[2]) << 16 // COLORREF 0x00BBGGRR
		DwmSetWindowAttribute(hwnd, 35, &col, size_of(col))
		text := u32(0xE6) | u32(0xE8) << 8 | u32(0xF0) << 16
		DwmSetWindowAttribute(hwnd, 36, &text, size_of(text))
	} else {
		_, _ = window, caption
	}
}
