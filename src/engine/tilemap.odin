package engine

import "core:fmt"
import "core:math"
import "core:slice"
import "core:strconv"
import "core:strings"
import SDL "vendor:sdl2"
import ks "../kscript"

// TileMap: a grid of tiles taken from a tileset texture (tile `id` = cell `id` of the sheet, row-major,
// cells of `tile_size` pixels). Cells are sparse and may have negative coordinates. -1 / absent = empty.
// Scene format:
//   [TileMap] Level
//       texture = "tiles.png"
//       tile_size = Vec2(16, 16)
//       solid_tiles = "1,2"
//       map_offset = Vec2(0, 0)          <- cell of the first row/column
//       map = "-1,-1,1|1,1,1"            <- rows separated by '|', cells by ','
// A map that is large and mostly empty says how many times a cell or an empty row is repeated: "-1*250,3|*40|1*3,2".
// Collision: solid tiles block Walker2D and bodies (axis-aligned; the TileMap's rotation is ignored).

TM_FAR        :: 1_000_000 // the furthest cell in each axis
TM_MOST_TILES :: 1_000_000

// False = too far, or too many. An id below 0 empties the cell.
tm_set :: proc(n: ^Node, x, y, id: int) -> bool {
	if id < 0 {
		if ([2]int{x, y}) in n.tiles { delete_key(&n.tiles, [2]int{x, y}); n.tm_rev += 1 }
		return true
	}
	if x < -TM_FAR || x > TM_FAR || y < -TM_FAR || y > TM_FAR || id > TM_FAR || (len(n.tiles) >= TM_MOST_TILES && ([2]int{x, y}) not_in n.tiles) { return false }
	if old, had := n.tiles[{x, y}]; had && old == id { return true }
	n.tiles[{x, y}] = id
	n.tm_rev += 1
	return true
}

tm_get :: proc(n: ^Node, x, y: int) -> int {
	if id, ok := n.tiles[{x, y}]; ok { return id }
	return -1
}

tm_clear :: proc(n: ^Node) { n.tm_rev += 1; clear(&n.tiles) }

// Something else that its collisions depend on is different.
tm_changed :: proc(n: ^Node) { n.tm_rev += 1 }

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

tm_same :: proc(a, b: ^Node) -> bool {
	if len(a.tiles) != len(b.tiles) { return false }
	for c, id in a.tiles { if tm_get(b, c.x, c.y) != id { return false } }
	return true
}

// The cell where `map` begins: the first column and the first row with something.
tm_offset :: proc(n: ^Node) -> Vec2 {
	lo, _, any := tm_bounds(n)
	return any ? {f32(lo.x), f32(lo.y)} : n.map_offset
}

// The whole map as a scene has it.
tm_text :: proc(n: ^Node) -> string {
	lo, hi, any := tm_bounds(n)
	if !any { return "" }
	sb := strings.builder_make(context.temp_allocator)
	if (hi.x - lo.x + 1) * (hi.y - lo.y + 1) <= max(len(n.tiles) * 8, 4096) {
		for y in lo.y ..= hi.y {
			if y > lo.y { strings.write_byte(&sb, '|') }
			for x in lo.x ..= hi.x {
				if x > lo.x { strings.write_byte(&sb, ',') }
				strings.write_int(&sb, tm_get(n, x, y))
			}
		}
		return strings.to_string(sb)
	}
	cells := make([dynamic][2]int, 0, len(n.tiles), context.temp_allocator)
	for c in n.tiles { append(&cells, c) }
	slice.sort_by(cells[:], proc(a, b: [2]int) -> bool { return a.y != b.y ? a.y < b.y : a.x < b.x })
	x, y := lo.x, lo.y
	for c in cells {
		if c.y > y {
			strings.write_byte(&sb, '|')
			if c.y > y + 1 { fmt.sbprintf(&sb, "*%d|", c.y - y - 1) }
			x, y = lo.x, c.y
		}
		if x > lo.x { strings.write_byte(&sb, ',') }
		if c.x > x { fmt.sbprintf(&sb, "-1*%d,", c.x - x) }
		strings.write_int(&sb, n.tiles[c])
		x = c.x + 1
	}
	return strings.to_string(sb)
}

// `map = "..."`: the first cell goes to `map_offset`. When it cannot be read nothing changes.
tm_set_text :: proc(n: ^Node, v: ks.Value) -> (problem: string) {
	old := n.tiles
	n.tiles = {}
	x0, y := int(n.map_offset.x), int(n.map_offset.y)
	rows := v.(string)
	row_number := 0
	read: for row in strings.split_iterator(&rows, "|") {
		row_number += 1
		r := strings.trim_space(row)
		if strings.has_prefix(r, "*") {
			count, ok := strconv.parse_int(r[1:], 10)
			if !ok || count < 0 { problem = fmt.tprintf("has \"%s\" where row %d should be", r, row_number); break read }
			y += count
			continue
		}
		x := x0
		for cell in strings.split_iterator(&r, ",") {
			c, times := strings.trim_space(cell), 1
			good := true
			if star := strings.index_byte(c, '*'); star >= 0 { times, good = strconv.parse_int(c[star + 1:], 10); c = c[:star] }
			id := -1
			if good && c != "" { id, good = strconv.parse_int(c, 10) } // "1,,2": one in the middle without tile
			if !good || times < 0 { problem = fmt.tprintf("has \"%s\" in row %d, which is not a tile", strings.trim_space(cell), row_number); break read }
			if id >= 0 && times > TM_MOST_TILES { problem = "is too large"; break read }
			if id >= 0 { for i in 0 ..< times { if !tm_set(n, x + i, y, id) { problem = "is too large"; break read } } }
			x += times
		}
		y += 1
	}
	if problem != "" { delete(n.tiles); n.tiles = old; return }
	delete(old)
	n.tm_rev += 1
	return ""
}

// `solid_tiles = "1,2"`
tm_set_solid :: proc(n: ^Node, v: ks.Value) -> string {
	set_text(&n.solid_tiles, v.(string))
	clear(&n.solid_ids)
	list := n.solid_tiles
	for part in strings.split_iterator(&list, ",") {
		s := strings.trim_space(part)
		if id, ok := strconv.parse_int(s, 10); ok { append(&n.solid_ids, id) } else if s != "" && !g.edit_mode { warn("%s: \"%s\" is not the number of a tile; solid_tiles is like 1,2,5", n.name, s) }
	}
	n.tm_rev += 1
	return ""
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
	tint := draw_color(n.color)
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
