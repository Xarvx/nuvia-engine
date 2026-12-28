package editor

// The tiles of a TileMap: its sheet in the inspector, where one of them is taken, and the brush (B) that leaves it in the 2D view.

import "core:fmt"
import "core:math"
import "core:slice"
import "core:strings"
import SDL "vendor:sdl2"
import mu "vendor:microui"
import "../engine"

// ---------------- the sheet ----------------

@(private = "file") TILE_LEAST :: 28  // pixels: a smaller one could not be told from the others
@(private = "file") TILE_MOST  :: 64
@(private = "file") SHEET_HIGH :: 236 // from there on it scrolls

// How many tiles the picture has, to the right and down. Without a picture, the first colours.
sheet_size :: proc(n: ^Node) -> [2]int {
	if n.texture == nil { return {8, 4} }
	return {engine.tm_columns(n), max(int(n.texture.size.y / max(n.tile_size.y, 1)), 1)}
}

// A click takes a tile to paint with it, and a right click makes it solid, or not any more.
tile_rows :: proc(ctx: ^mu.Context, n: ^Node) {
	mu.layout_row(ctx, {LABEL_W, -1}, 0)
	name_cell(ctx, T("Paint tile"), "", false, false)
	mu.push_id(ctx, "paint tile")
	if tile, changed, _ := number_cell(ctx, 0, f64(ed.paint_tile), 0.1, "%.0f", true); changed { ed.paint_tile = max(int(tile + 0.5), 0) }
	mu.pop_id(ctx)

	size, pad := sheet_size(n), ctx.style.padding
	room := mu.get_current_container(ctx).body.w - 4 * pad
	side := [2]i32{clamp(room / i32(min(size.x, 1000)), TILE_LEAST, TILE_MOST), 0}
	side.y = clamp(i32(f32(side.x) * n.tile_size.y / max(n.tile_size.x, 1)), 8, 2 * TILE_MOST)
	whole := side * {i32(size.x), i32(size.y)}
	mu.layout_row(ctx, {-1}, min(whole.y + 2 * pad + (whole.x > room ? ctx.style.scrollbar_size : 0), SHEET_HIGH))
	mu.begin_panel(ctx, "sheet")
	mu.layout_row(ctx, {whole.x}, whole.y)
	r := mu.layout_next(ctx)
	id := mu.get_id(ctx, "tiles")
	mu.update_control(ctx, id, r, {})
	place :: proc(r: mu.Rect, side: [2]i32, cols, tile: int) -> mu.Rect { return {r.x + i32(tile % cols) * side.x, r.y + i32(tile / cols) * side.y, side.x, side.y} }

	count := size.x * size.y
	if t := n.texture; t != nil && t.handle != nil {
		mu.draw_rect(ctx, r, mu_col({54, 58, 72, 255})) // behind what the picture does not cover
		ui_picture(ctx, t.handle, {0, 0, i32(f32(size.x) * n.tile_size.x), i32(f32(size.y) * n.tile_size.y)}, r)
	} else { for i in 0 ..< count { mu.draw_rect(ctx, place(r, side, size.x, i), mu.Color(engine.tile_color(i))) } }
	for s in n.solid_ids {
		if s < 0 || s >= count { continue }
		at := place(r, side, size.x, s)
		mu.draw_rect(ctx, {at.x + at.w - 11, at.y + 2, 9, 9}, mu_col({20, 22, 28, 255}))
		mu.draw_rect(ctx, {at.x + at.w - 9, at.y + 4, 5, 5}, mu_col({255, 170, 60, 255}))
	}
	if ed.paint_tile < count { // a dark edge and a light one: it is seen on any picture
		at := place(r, side, size.x, ed.paint_tile)
		mu.draw_box(ctx, at, mu_col({20, 22, 28, 255}))
		mu.draw_box(ctx, mu.expand_rect(at, -1), mu_col({255, 255, 255, 255}))
		mu.draw_box(ctx, mu.expand_rect(at, -2), mu_col(C_ACCENT))
	}
	if ctx.hover_id == id && mu.mouse_over(ctx, r) {
		over := clamp(int((ctx.mouse_pos.y - r.y) / side.y), 0, size.y - 1) * size.x + clamp(int((ctx.mouse_pos.x - r.x) / side.x), 0, size.x - 1)
		at := place(r, side, size.x, over)
		mu.draw_box(ctx, at, mu_col(C_TEXT))
		says := engine.tm_is_solid(n, over) ? T("Tile %d, solid. Click: paint with it. Right click: solid or not.") : T("Tile %d. Click: paint with it. Right click: solid or not.")
		ui_tip(&ed.ui, id, at, true, fmt.tprintf(says, over))
		if ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == id { ed.paint_tile, ed.tool = over, .Paint }
		if right_clicked(ctx, id) { tile_solid(n, over) }
	}
	mu.end_panel(ctx)
	note(ctx, T("Paint (B): click places it, Shift+click erases, Ctrl+click takes the one that is there."))
	note(ctx, fmt.tprintf(T("Tiles: %d   Tileset columns: %d"), n.tiles.count, engine.tm_columns(n)))
}

// Makes a tile solid, or not any more.
tile_solid :: proc(n: ^Node, tile: int) {
	ids := make([dynamic]int, context.temp_allocator)
	for s in n.solid_ids { if s != tile && !slice.contains(ids[:], s) { append(&ids, s) } }
	if !engine.tm_is_solid(n, tile) { append(&ids, tile) }
	slice.sort(ids[:])
	sb := strings.builder_make(context.temp_allocator)
	for s, i in ids {
		if i > 0 { strings.write_byte(&sb, ',') }
		strings.write_int(&sb, s)
	}
	put(n, engine.find_prop(.TileMap, "solid_tiles"), strings.to_string(sb), true)
}

// ---------------- the brush ----------------

// The one that is painted now, if there is one.
brush_map :: proc() -> ^Node {
	n := ed.selected
	return ed.tool == .Paint && n != nil && !n.freed && n.kind == .TileMap && !n.locked ? n : nil
}

@(private = "file")
cell_under :: proc(n: ^Node, screen: Vec2) -> [2]int {
	return engine.tm_local_to_map(n, engine.transform_xform(engine.transform_inverse(engine.node_global_transform(n)), screen_to_world(screen)))
}

// While the button is down. Ctrl takes the tile that is there, instead of leaving one.
brush_use :: proc(n: ^Node, before, mouse: Vec2, pressed: bool) {
	at := cell_under(n, mouse)
	if ed.ctrl_down {
		if id := engine.tm_get(n, at.x, at.y); id >= 0 { ed.paint_tile = id }
		return
	}
	paint_line(n, pressed ? at : cell_under(n, before), at, ed.shift_down ? -1 : ed.paint_tile)
}

// All the tiles from one to another: a mouse that goes fast is not seen in most of them.
paint_line :: proc(n: ^Node, from, to: [2]int, id: int) {
	way := to - from
	steps := max(abs(way.x), abs(way.y), 1)
	for i in 0 ..= steps {
		at := from + {int(math.round(f32(way.x) * f32(i) / f32(steps))), int(math.round(f32(way.y) * f32(i) / f32(steps)))}
		if engine.tm_get(n, at.x, at.y) == id { continue }
		engine.tm_set(n, at.x, at.y, id)
		mark_changed()
	}
}

// The cells, unless they are too small to be seen, and under the pointer what a click would leave.
draw_brush :: proc(n: ^Node) {
	r, ts := engine.g.renderer, n.tile_size
	if ts.x < 1 || ts.y < 1 { return }
	t := engine.node_global_transform(n)
	spot :: proc(t: engine.Transform2D, p: Vec2) -> Vec2 { return world_to_screen(engine.transform_xform(t, p)) }
	if ts.x * ed.cam_zoom >= 6 {
		inv := engine.transform_inverse(t)
		lo, hi := Vec2{max(f32), max(f32)}, Vec2{min(f32), min(f32)}
		vp := ed.viewport
		for c in ([4][2]i32{{vp.x, vp.y}, {vp.x + vp.w, vp.y}, {vp.x + vp.w, vp.y + vp.h}, {vp.x, vp.y + vp.h}}) { // it may be turned
			p := engine.transform_xform(inv, screen_to_world({f32(c.x), f32(c.y)}))
			lo, hi = {min(lo.x, p.x), min(lo.y, p.y)}, {max(hi.x, p.x), max(hi.y, p.y)}
		}
		SDL.SetRenderDrawColor(r, 255, 255, 255, 36)
		for x := math.floor(lo.x / ts.x) * ts.x; x <= hi.x; x += ts.x { line(spot(t, {x, lo.y}), spot(t, {x, hi.y})) }
		for y := math.floor(lo.y / ts.y) * ts.y; y <= hi.y; y += ts.y { line(spot(t, {lo.x, y}), spot(t, {hi.x, y})) }
	}
	mx, my: i32
	mouse_state(&mx, &my)
	if !point_in(ed.viewport, mx, my) || ed.drag != .None { return }
	cell := cell_under(n, {f32(mx), f32(my)})
	a := Vec2{f32(cell.x), f32(cell.y)} * ts
	corners := [4]Vec2{spot(t, a), spot(t, a + {ts.x, 0}), spot(t, a + ts), spot(t, a + {0, ts.y})}
	c := [4]u8{255, 255, 255, 255}
	switch {
	case ed.ctrl_down: c = {255, 230, 120, 255} // it is taken
	case ed.shift_down: c = {255, 110, 110, 255} // it is erased
	case:
		v: [4]SDL.Vertex
		tint := SDL.Color{255, 255, 255, 170}
		part, at: Vec2
		if tex := n.texture; tex != nil && tex.size.x > 0 && tex.size.y > 0 {
			cols := engine.tm_columns(n)
			part = ts / tex.size
			at = Vec2{f32(ed.paint_tile % cols), f32(ed.paint_tile / cols)} * part
		} else { tint = engine.tile_color(ed.paint_tile); tint.a = 170 }
		for uv, i in ([4]Vec2{at, at + {part.x, 0}, at + part, at + {0, part.y}}) { v[i] = {{corners[i].x, corners[i].y}, tint, {uv.x, uv.y}} }
		order := [6]i32{0, 1, 2, 0, 2, 3}
		SDL.RenderGeometry(r, n.texture == nil ? nil : n.texture.handle, &v[0], 4, &order[0], 6)
	}
	SDL.SetRenderDrawColor(r, c.r, c.g, c.b, c.a)
	for i in 0 ..< 4 { line(corners[i], corners[(i + 1) % 4]) }
}
