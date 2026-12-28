package editor

import "core:fmt"
import "core:math"
import "core:strconv"
import "core:strings"
import mu "vendor:microui"
import "../engine"
import ks "../kscript"

// Visual colour picker: the inspector shows a swatch and the code of the colour; clicking the swatch opens this window with a
// saturation/value square, a hue bar, an alpha bar and the RGBA sliders. Editing is live (undo groups it).

Color_Picker :: struct {
	open:  bool,
	node:  ^Node,         // the picker closes when another node is chosen
	prop:  ^engine.Prop,
	index: int,           // which one, when it is a list of colors
	h, s, v: f32,         // hue 0..360, saturation 0..1, value 0..1 (kept apart so greys do not lose their hue)
	last:  engine.Color,  // the colour the HSV was derived from: when it changes from outside the HSV is recomputed
	fresh: bool,
}

cp: Color_Picker
cp_selftest: bool // NUVIA_EDITOR_COLORPICK: open the picker of the first colour row drawn

hsv_to_rgb :: proc(h, s, v: f32) -> [3]f32 {
	hh := math.mod(h, 360) / 60
	i := int(hh)
	f := hh - f32(i)
	p, q, t := v * (1 - s), v * (1 - s * f), v * (1 - s * (1 - f))
	switch i % 6 {
	case 0: return {v, t, p}
	case 1: return {q, v, p}
	case 2: return {p, v, t}
	case 3: return {p, q, v}
	case 4: return {t, p, v}
	}
	return {v, p, q}
}

rgb_to_hsv :: proc(c: [3]f32, keep_h: f32) -> (h, s, v: f32) {
	mx, mn := max(c.r, c.g, c.b), min(c.r, c.g, c.b)
	d := mx - mn
	v = mx
	s = mx > 0 ? d / mx : 0
	if d <= 0 { return keep_h, s, v }
	switch mx {
	case c.r: h = 60 * math.mod((c.g - c.b) / d, 6)
	case c.g: h = 60 * ((c.b - c.r) / d + 2)
	case: h = 60 * ((c.r - c.g) / d + 4)
	}
	if h < 0 { h += 360 }
	return
}

color_hex :: proc(c: engine.Color) -> string {
	b :: proc(f: f32) -> int { return int(clamp(f, 0, 1) * 255 + 0.5) }
	if c.a >= 0.999 { return fmt.tprintf("#%02X%02X%02X", b(c.r), b(c.g), b(c.b)) }
	return fmt.tprintf("#%02X%02X%02X%02X", b(c.r), b(c.g), b(c.b), b(c.a))
}

parse_hex :: proc(s: string, c: ^engine.Color) -> bool {
	t := strings.trim_prefix(strings.trim_space(s), "#")
	if len(t) != 6 && len(t) != 8 { return false }
	v, ok := strconv.parse_u64_of_base(t, 16)
	if !ok { return false }
	if len(t) == 6 { v = v << 8 | 0xFF }
	c.r, c.g, c.b, c.a = f32((v >> 24) & 0xFF) / 255, f32((v >> 16) & 0xFF) / 255, f32((v >> 8) & 0xFF) / 255, f32(v & 0xFF) / 255
	return true
}

color_now :: proc(n: ^Node, p: ^engine.Prop, index := 0) -> engine.Color {
	if p.type != .Colors { return (^engine.Color)(uintptr(n) + p.at)^ }
	ramp := (^engine.Colors)(uintptr(n) + p.at)
	return ramp.of[min(index, ramp.count - 1)]
}

color_picker_open :: proc(n: ^Node, p: ^engine.Prop, index := 0) { cp = {open = true, node = n, prop = p, index = index, fresh = true, last = {-1, -1, -1, -1}} }

// The next cell, with a color in it. true = it has been clicked.
color_swatch :: proc(ctx: ^mu.Context, c: engine.Color, open := false) -> bool {
	id := mu.get_id(ctx, "swatch")
	r := mu.layout_next(ctx)
	mu.update_control(ctx, id, r, {})
	mu_fill_round(ctx, r, 4, mu_col(open ? C_ACCENT : ctx.hover_id == id ? C_TEXT_DIM : C_BORDER))
	// checker behind the alpha so transparency shows
	inner := mu.Rect{r.x + 1, r.y + 1, r.w - 2, r.h - 2}
	mu_fill_round(ctx, inner, 3, mu.Color{200, 200, 200, 255})
	mu.draw_rect(ctx, {inner.x + inner.w / 2, inner.y, inner.w / 2, inner.h / 2}, mu.Color{150, 150, 150, 255})
	mu.draw_rect(ctx, {inner.x, inner.y + inner.h / 2, inner.w / 2, inner.h / 2}, mu.Color{150, 150, 150, 255})
	mu.draw_rect(ctx, inner, mu.Color{u8(clamp(c.r, 0, 1) * 255), u8(clamp(c.g, 0, 1) * 255), u8(clamp(c.b, 0, 1) * 255), u8(clamp(c.a, 0, 1) * 255)})
	if ctx.hover_id == id { ed.cursor = .Hand }
	return ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == id
}

// A colour as a value for a property: "#ff8800", or a list when it is brighter than what that can say.
color_said :: proc(c: engine.Color) -> ks.Value {
	for x in c { if x < 0 || x > 1 { return engine.color_value(c) } }
	return color_hex(c)
}

// Row of the inspector: the name, a swatch that opens the picker, and the colour as text: #RRGGBB, or #RRGGBBAA.
color_row :: proc(ctx: ^mu.Context, label: string, n: ^Node, p: ^engine.Prop) {
	c := color_now(n, p)
	mu.layout_row(ctx, {label_w, 44, -1}, 0)
	prop_label(ctx, label, n, p)
	if color_swatch(ctx, c, cp.open && cp.node == n && cp.prop == p) || cp_selftest {
		cp_selftest = false
		color_picker_open(n, p)
	}
	if text, given := text_field(ctx, p.name, color_hex(c)); given {
		if parse_hex(text, &c) { put(n, p, color_said(c), true) } else { set_status("'%s' is not a color: write it like #FF8800", text) }
	}
}

// A draggable area: returns the mouse position inside r (0..1) while the button is held on it.
drag_area :: proc(ctx: ^mu.Context, name: string, r: mu.Rect) -> (x, y: f32, active: bool) {
	id := mu.get_id(ctx, name)
	mu.update_control(ctx, id, r, {})
	if ctx.focus_id == id && .LEFT in ctx.mouse_down_bits {
		x = clamp(f32(ctx.mouse_pos.x - r.x) / f32(max(r.w - 1, 1)), 0, 1)
		y = clamp(f32(ctx.mouse_pos.y - r.y) / f32(max(r.h - 1, 1)), 0, 1)
		return x, y, true
	}
	return 0, 0, false
}

color_picker_window :: proc(ctx: ^mu.Context, w, h: i32) {
	if !cp.open { return }
	if cp.node != ed.selected || cp.node == nil || cp.node.kind not_in cp.prop.kinds { cp.open = false; return }
	c := color_now(cp.node, cp.prop, cp.index)
	give :: proc(c: engine.Color) {
		if cp.prop.type == .Colors {
			ramp := (^engine.Colors)(uintptr(cp.node) + cp.prop.at)^
			ramp.of[min(cp.index, ramp.count - 1)] = c
			put(cp.node, cp.prop, engine.colors_value(ramp))
		} else { put(cp.node, cp.prop, color_said(c)) }
		cp.last = color_now(cp.node, cp.prop, cp.index)
	}
	title := T("Color")
	cnt := mu.get_container(ctx, title)
	if cp.fresh {
		high := tall(420, 5)
		cnt.rect = {max(ctx.mouse_pos.x - 230, 8), clamp(ctx.mouse_pos.y - 40, 8, max(h - high - 10, 8)), 220, high}
		cnt.open = true
		cp.fresh = false
		mu.bring_to_front(ctx, cnt)
	}
	if mu.begin_window(ctx, title, cnt.rect, {.NO_RESIZE}) {
		if c != cp.last { cp.h, cp.s, cp.v = rgb_to_hsv({c.r, c.g, c.b}, cp.h); cp.last = c }
		changed := false
		SZ :: 170
		CELL :: 5
		// saturation (x) / value (y) square at the current hue
		mu.layout_row(ctx, {SZ}, SZ)
		sv := mu.layout_next(ctx)
		for yy := i32(0); yy < SZ; yy += CELL {
			for xx := i32(0); xx < SZ; xx += CELL {
				col := hsv_to_rgb(cp.h, f32(xx + CELL / 2) / SZ, 1 - f32(yy + CELL / 2) / SZ)
				mu.draw_rect(ctx, {sv.x + xx, sv.y + yy, min(CELL, SZ - xx), min(CELL, SZ - yy)}, mu.Color{u8(col.r * 255), u8(col.g * 255), u8(col.b * 255), 255})
			}
		}
		if x, y, on := drag_area(ctx, "sv", sv); on { cp.s, cp.v = x, 1 - y; changed = true }
		cx, cy := sv.x + i32(cp.s * f32(SZ - 1)), sv.y + i32((1 - cp.v) * f32(SZ - 1))
		mu.draw_rect(ctx, {cx - 6, cy, 13, 1}, mu.Color{255, 255, 255, 255})
		mu.draw_rect(ctx, {cx, cy - 6, 1, 13}, mu.Color{255, 255, 255, 255})
		// hue bar
		mu.layout_row(ctx, {SZ}, 16)
		hb := mu.layout_next(ctx)
		for xx := i32(0); xx < SZ; xx += 2 {
			col := hsv_to_rgb(f32(xx) / SZ * 360, 1, 1)
			mu.draw_rect(ctx, {hb.x + xx, hb.y, 2, hb.h}, mu.Color{u8(col.r * 255), u8(col.g * 255), u8(col.b * 255), 255})
		}
		if x, _, on := drag_area(ctx, "hue", hb); on { cp.h = x * 359.99; changed = true }
		mu.draw_rect(ctx, {hb.x + i32(cp.h / 360 * f32(SZ - 1)) - 1, hb.y - 1, 3, hb.h + 2}, mu.Color{255, 255, 255, 255})
		// alpha bar (over a checker)
		mu.layout_row(ctx, {SZ}, 16)
		ab := mu.layout_next(ctx)
		rgb := hsv_to_rgb(cp.h, cp.s, cp.v)
		for xx := i32(0); xx < SZ; xx += 8 {
			for k in 0 ..< 2 {
				g := u8((int(xx / 8) + k) % 2 == 0 ? 200 : 140)
				mu.draw_rect(ctx, {ab.x + xx, ab.y + i32(k) * 8, min(8, SZ - xx), 8}, mu.Color{g, g, g, 255})
			}
		}
		for xx := i32(0); xx < SZ; xx += 2 {
			mu.draw_rect(ctx, {ab.x + xx, ab.y, 2, ab.h}, mu.Color{u8(rgb.r * 255), u8(rgb.g * 255), u8(rgb.b * 255), u8(f32(xx) / SZ * 255)})
		}
		if x, _, on := drag_area(ctx, "alpha", ab); on { c.a = x; changed = true }
		mu.draw_rect(ctx, {ab.x + i32(clamp(c.a, 0, 1) * f32(SZ - 1)) - 1, ab.y - 1, 3, ab.h + 2}, mu.Color{255, 255, 255, 255})
		if changed {
			rgb = hsv_to_rgb(cp.h, cp.s, cp.v)
			c.r, c.g, c.b = rgb.r, rgb.g, rgb.b
			give(c)
		}
		// exact values
		names := [4]string{"R", "G", "B", "A"}
		for i in 0 ..< 4 {
			@(static) v: f32
			v = c[i] * 255
			mu_row(ctx, {18, -1}, 0)
			mu.label(ctx, names[i])
			mu.push_id(ctx, names[i])
			if .CHANGE in mu.slider(ctx, &v, 0, max(v, 255), 1, "%.0f") { c[i] = v / 255; give(c) }
			mu.pop_id(ctx)
		}
		mu.end_window(ctx)
	}
	if !cnt.open { cp.open = false }
}
