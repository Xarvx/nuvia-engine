package engine

import "core:fmt"
import "core:math"
import "core:strconv"
import "core:strings"
import SDL "vendor:sdl2"

// TileMap: a grid of tiles taken from a tileset texture (tile `id` = cell `id` of the sheet, row-major,
// cells of `tile_size` pixels). Cells are sparse and may have negative coordinates. -1 / absent = empty.
// Scene format:
//   [TileMap] Level
//       texture = "tiles.png"
//       tile_size = Vec2(16, 16)
//       solid_tiles = "1,2"
//       map_offset = Vec2(0, 0)          <- cell of the first row/column
//       map = "-1,-1,1|1,1,1"             <- rows separated by '|', cells by ','
// Collision: solid tiles block CharacterBody2D.move_and_slide (axis-aligned; the TileMap's rotation is ignored).

tm_set :: proc(n: ^Node, x, y, id: int) {
	n.tm_rev += 1
	if id < 0 { delete_key(&n.tiles, [2]int{x, y}) } else { n.tiles[{x, y}] = id }
}

tm_get :: proc(n: ^Node, x, y: int) -> int {
	if id, ok := n.tiles[{x, y}]; ok { return id }
	return -1
}

tm_clear :: proc(n: ^Node) { n.tm_rev += 1; clear(&n.tiles) }

tm_columns :: proc(n: ^Node) -> int {
	if n.texture == nil || n.tile_size.x <= 0 { return 1 }
	return max(int(n.texture.size.x / n.tile_size.x), 1)
}

// bounds of used cells (inclusive)
tm_bounds :: proc(n: ^Node) -> (lo, hi: [2]int, ok: bool) {
	first := true
	for c in n.tiles {
		if first { lo, hi, first = c, c, false; continue }
		lo = {min(lo.x, c.x), min(lo.y, c.y)}
		hi = {max(hi.x, c.x), max(hi.y, c.y)}
	}
	return lo, hi, !first
}

tm_parse :: proc(n: ^Node, text: string) {
	tm_clear(n)
	ox, oy := int(n.map_offset.x), int(n.map_offset.y)
	for row, y in strings.split(text, "|", context.temp_allocator) {
		for cell, x in strings.split(row, ",", context.temp_allocator) {
			id, ok := strconv.parse_int(strings.trim_space(cell))
			if ok && id >= 0 { n.tiles[{ox + x, oy + y}] = id }
		}
	}
}

// Returns the `map` string and its offset (the min cell).
tm_serialize :: proc(n: ^Node, allocator := context.temp_allocator) -> (text: string, offset: [2]int) {
	lo, hi, ok := tm_bounds(n)
	if !ok { return "", {} }
	sb := strings.builder_make(allocator)
	for y in lo.y ..= hi.y {
		if y > lo.y { strings.write_byte(&sb, '|') }
		for x in lo.x ..= hi.x {
			if x > lo.x { strings.write_byte(&sb, ',') }
			fmt.sbprintf(&sb, "%d", tm_get(n, x, y))
		}
	}
	return strings.to_string(sb), lo
}

tm_set_solid :: proc(n: ^Node, text: string) {
	n.solid_tiles = strings.clone(text)
	clear(&n.solid_ids)
	for part in strings.split(text, ",", context.temp_allocator) {
		if id, ok := strconv.parse_int(strings.trim_space(part)); ok { append(&n.solid_ids, id) }
	}
}

tm_is_solid :: proc(n: ^Node, id: int) -> bool {
	for s in n.solid_ids { if s == id { return true } }
	return false
}

// local position -> cell
tm_local_to_map :: proc(n: ^Node, p: Vec2) -> [2]int {
	ts := Vec2{max(n.tile_size.x, 1), max(n.tile_size.y, 1)}
	return {int(math.floor(p.x / ts.x)), int(math.floor(p.y / ts.y))}
}

// Appends the world rects of solid tiles that intersect `area` (translation + scale of the node only).
tm_solid_rects :: proc(n: ^Node, area: Rect2, out: ^[dynamic]Rect2) {
	if len(n.solid_ids) == 0 || len(n.tiles) == 0 { return }
	t := node_global_transform(n)
	sx := math.sqrt(t.x.x * t.x.x + t.x.y * t.x.y)
	sy := math.sqrt(t.y.x * t.y.x + t.y.y * t.y.y)
	cw, ch := max(n.tile_size.x, 1) * sx, max(n.tile_size.y, 1) * sy
	if cw <= 0 || ch <= 0 { return }
	x0, x1 := int(math.floor((area.lo.x - t.o.x) / cw)), int(math.floor((area.hi.x - t.o.x) / cw))
	y0, y1 := int(math.floor((area.lo.y - t.o.y) / ch)), int(math.floor((area.hi.y - t.o.y) / ch))
	for y in y0 ..= y1 {
		for x in x0 ..= x1 {
			id := tm_get(n, x, y)
			if id < 0 || !tm_is_solid(n, id) { continue }
			lo := Vec2{t.o.x + f32(x) * cw, t.o.y + f32(y) * ch}
			append(out, Rect2{lo, lo + {cw, ch}})
		}
	}
}

// One batched draw call for the whole map.
tm_draw :: proc(t: Transform2D, n: ^Node) {
	if len(n.tiles) == 0 || g.renderer == nil { return }
	verts := make([dynamic]SDL.Vertex, 0, len(n.tiles) * 4, context.temp_allocator)
	idx := make([dynamic]i32, 0, len(n.tiles) * 6, context.temp_allocator)
	cols := tm_columns(n)
	ts := n.tile_size
	tex := n.texture
	uv_w, uv_h: f32 = 1, 1
	if tex != nil && tex.size.x > 0 && tex.size.y > 0 { uv_w, uv_h = ts.x / tex.size.x, ts.y / tex.size.y }
	tint := SDL.Color{u8(clamp(n.color.r, 0, 1) * 255), u8(clamp(n.color.g, 0, 1) * 255), u8(clamp(n.color.b, 0, 1) * 255), u8(clamp(n.color.a, 0, 1) * 255)}
	for cell, id in n.tiles {
		col := tint
		u0, v0: f32
		if tex != nil {
			u0, v0 = f32(id % cols) * uv_w, f32(id / cols) * uv_h
		} else { // no tileset yet: flat placeholder colour per id
			col = SDL.Color{u8(60 + (id * 53) % 180), u8(60 + (id * 97) % 180), u8(60 + (id * 31) % 180), 255}
		}
		lo := Vec2{f32(cell.x) * ts.x, f32(cell.y) * ts.y}
		corners := [4]Vec2{lo, lo + {ts.x, 0}, lo + ts, lo + {0, ts.y}}
		uvs := [4]SDL.FPoint{{u0, v0}, {u0 + uv_w, v0}, {u0 + uv_w, v0 + uv_h}, {u0, v0 + uv_h}}
		base := i32(len(verts))
		for i in 0 ..< 4 {
			p := transform_xform(t, corners[i])
			append(&verts, SDL.Vertex{position = {p.x, p.y}, color = col, tex_coord = uvs[i]})
		}
		append(&idx, base, base + 1, base + 2, base, base + 2, base + 3)
	}
	handle: ^SDL.Texture = nil
	if tex != nil { handle = tex.handle }
	SDL.RenderGeometry(g.renderer, handle, raw_data(verts), i32(len(verts)), raw_data(idx), i32(len(idx)))
}
