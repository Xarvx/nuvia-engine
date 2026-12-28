package editor

import mu "vendor:microui"

// The menus: those of the bar, the one of the right button and the lists that fall from a field. There is one open at most. It
// stays inside the window: near the bottom it goes up, and when it is taller than the window it scrolls.

@(private = "file")
menu: struct {
	cnt:  ^mu.Container,  // nil = none
	name: string,
	by:   mu.Rect,        // what it falls from, or the point where the pointer was
	bar:  bool,           // one of the bar: then the pointer over another of its buttons opens that one
	need: i32,            // how wide its texts are
	seen: mu.Frame_Index, // the last frame it was drawn
}

// `by`: what it falls from. Without it, it opens at the pointer.
menu_open :: proc(ctx: ^mu.Context, name: string, by := mu.Rect{}, bar := false) {
	menu_close()
	mu.open_popup(ctx, name)
	menu = {mu.get_container(ctx, name), name, by.w > 0 ? by : {ctx.mouse_pos.x, ctx.mouse_pos.y, 0, 0}, bar, 0, ctx.frame}
	menu.cnt.rect = {menu.by.x, menu.by.y + menu.by.h, 1, 1}
}

// The same button opens it and closes it.
menu_toggle :: proc(ctx: ^mu.Context, name: string, by: mu.Rect, bar := false) {
	if menu_is_open(name) && menu.by == by { menu_close() } else { menu_open(ctx, name, by, bar) }
}

menu_is_open :: proc(name := "") -> bool {
	if menu.cnt != nil && (!menu.cnt.open || ed.ui.ctx.frame - menu.seen > 1) { menu.cnt.open = false; menu.cnt = nil } // what it belonged to is gone
	return menu.cnt != nil && (name == "" || menu.name == name)
}

menu_at :: proc(x, y: i32) -> bool { return menu_is_open() && point_in(menu.cnt.rect, x, y) }

// false = there was none.
menu_close :: proc() -> bool {
	if !menu_is_open() { return false }
	menu.cnt.open = false
	menu.cnt = nil
	return true
}

// Between menu_begin and menu_end go its rows. It has to be called where menu_open was: with the same ids around.
menu_begin :: proc(ctx: ^mu.Context, name: string, width: i32) -> bool {
	w, h: i32
	window_size(&w, &h)
	room := menu.by.h == 0 ? h : max(h - menu.by.y - menu.by.h, menu.by.y) // below or above its button, not over it
	opt := mu.Options{.POPUP, .AUTO_SIZE, .NO_RESIZE, .NO_TITLE, .CLOSED}
	if menu.cnt == nil || menu.cnt.content_size.y + 2 * ctx.style.padding <= room { opt += {.NO_SCROLL} }
	if !mu.begin_window(ctx, name, {}, opt) { return false }
	menu.seen = ctx.frame
	r := &mu.get_current_container(ctx).rect // where it is going to be in the next frame: only now its size is known
	r.h = min(r.h, room)
	r.x = clamp(menu.by.x, 0, max(w - r.w, 0))
	r.y = menu.by.y + menu.by.h
	if r.y + r.h > h { r.y = menu.by.y >= r.h ? menu.by.y - r.h : h - r.h }
	mu.layout_row(ctx, {max(width, menu.need)}, 26)
	return true
}

menu_end :: proc(ctx: ^mu.Context) { mu.end_window(ctx) }

// A button of the bar.
menu_button :: proc(ctx: ^mu.Context, label, name: string) {
	id := mu.get_id(ctx, label)
	r := mu.layout_next(ctx)
	mu.update_control(ctx, id, r, {})
	over, open := ctx.hover_id == id, menu_is_open(name)
	if over || open { mu_fill_round(ctx, r, 5, mu_col({52, 58, 74, 255})) }
	mu.draw_control_text(ctx, label, r, .TEXT, {})
	by := mu.Rect{r.x, r.y, r.w, r.h + 2}
	if ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == id {
		menu_toggle(ctx, name, by, bar = true)
	} else if over && !open && menu_is_open() && menu.bar { menu_open(ctx, name, by, bar = true) }
}

// A row: true when it is clicked, and then the menu closes.
menu_item :: proc(ctx: ^mu.Context, icon: mu.Icon, label: string, shortcut := "", enabled := true) -> bool {
	id := mu.get_id(ctx, label)
	r := mu.layout_next(ctx)
	mu.update_control(ctx, id, r, {})
	if ctx.hover_id == id && enabled { mu_fill_round(ctx, r, 4, mu_col(C_ACCENT_BG)) }
	col := enabled ? C_TEXT : [4]u8{100, 106, 122, 255}
	if icon != .NONE { mu.draw_icon(ctx, icon, {r.x + 6, r.y + (r.h - 16) / 2, 16, 16}, mu_col(enabled ? [4]u8{150, 160, 185, 255} : col)) }
	font, small := ctx.style.font, mu.Font(&ed.ui.fonts[.Small])
	y := r.y + (r.h - ctx.text_height(font)) / 2
	mu.draw_text(ctx, font, label, {r.x + 30, y}, mu_col(col))
	need := 30 + ctx.text_width(font, label) + 10
	if shortcut != "" {
		w := ctx.text_width(small, shortcut)
		mu.draw_text(ctx, small, shortcut, {r.x + r.w - w - 8, y + 1}, mu_col(C_TEXT_DIM))
		need += w + 14
	}
	menu.need = max(menu.need, need)
	if !enabled || ctx.mouse_pressed_bits != {.LEFT} || ctx.focus_id != id { return false }
	mu.get_current_container(ctx).open = false
	return true
}

menu_header :: proc(ctx: ^mu.Context, text: string) {
	r := mu.layout_next(ctx)
	small := mu.Font(&ed.ui.fonts[.Small])
	mu.draw_text(ctx, small, text, {r.x + 8, r.y + 6}, mu_col(C_TEXT_DIM))
	menu.need = max(menu.need, ctx.text_width(small, text) + 16)
}

menu_sep :: proc(ctx: ^mu.Context) {
	r := mu.layout_next(ctx)
	mu.draw_rect(ctx, {r.x + 4, r.y + r.h / 2, r.w - 8, 1}, mu_col(C_BORDER))
}
