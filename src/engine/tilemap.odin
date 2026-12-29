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
// Solid tiles block walkers and bodies right where they are seen (physics2d.odin).

TM_FAR        :: 1_000_000 // the furthest cell in each axis
TM_MOST_TILES :: 1_000_000

// The cells are kept in blocks of 16 x 16: looking at a part of a map costs what there is in that part.
TILE_BLOCK :: 16

Tile_Block :: struct {
	at:    [2]int, // the cell (x, y) is in the block (x >> 4, y >> 4)
	count: int,    // of cells with a tile
	ids:   [TILE_BLOCK][TILE_BLOCK]i32, // by rows; -1 = empty
}

Tiles :: struct {
	blocks: map[[2]int]^Tile_Block,
	last:   ^Tile_Block,   // the one used last: cells are asked for one after another
	order:  [dynamic]^Tile_Block, // by rows, and each row from the left; see tile_blocks
	sorted: bool,
	count:  int,           // of cells with a tile
	told:   bool,          // that its picture does not have one of them
}

@(private = "file")
tile_block :: proc(t: ^Tiles, x, y: int) -> ^Tile_Block {
	at := [2]int{x >> 4, y >> 4}
	if t.last == nil || t.last.at != at {
		b, found := t.blocks[at]
		if !found { return nil }
		t.last = b
	}
	return t.last
}

@(private = "file")
tile_put :: proc(t: ^Tiles, x, y, id: int) {
	b := tile_block(t, x, y)
	if b == nil {
		if id < 0 { return }
		b = new(Tile_Block)
		b.at = {x >> 4, y >> 4}
		for &row in b.ids { for &cell in row { cell = -1 } }
		t.blocks[b.at] = b
		t.last, t.sorted = b, false
		ks.gc_grew(size_of(Tile_Block))
	}
	cell := &b.ids[y & 15][x & 15]
	more := int(id >= 0) - int(cell^ >= 0)
	cell^ = i32(id)
	b.count += more
	t.count += more
	if b.count == 0 {
		delete_key(&t.blocks, b.at)
		free(b)
		t.last, t.sorted = nil, false
	}
}

tiles_clear :: proc(t: ^Tiles) {
	for _, b in t.blocks { free(b) }
	delete(t.blocks)
	delete(t.order)
	t^ = {}
}

// All of them, by rows.
tile_blocks :: proc(t: ^Tiles) -> []^Tile_Block {
	if !t.sorted {
		t.sorted = true
		clear(&t.order)
		for _, b in t.blocks { append(&t.order, b) }
		slice.sort_by(t.order[:], proc(a, b: ^Tile_Block) -> bool { return a.at.y != b.at.y ? a.at.y < b.at.y : a.at.x < b.at.x })
	}
	return t.order[:]
}

// Goes over the cells that have a tile, row by row and each one from the left.
//     w := Tile_Walk{blocks = tile_blocks(&n.tiles)}; for cell, id in tile_next(&w) { ... }
Tile_Walk :: struct {
	blocks: []^Tile_Block,
	from, to, i, row, col: int, // the blocks from..<to are side by side; now in the one `i`
}

tile_next :: proc(w: ^Tile_Walk) -> (cell: [2]int, id: int, ok: bool) {
	for {
		if w.i >= w.to {
			w.row += 1
			w.i, w.col = w.from, 0
			if w.row >= TILE_BLOCK || w.from == w.to { // the next blocks
				if w.to >= len(w.blocks) { return }
				w.from, w.i, w.row = w.to, w.to, 0
				for w.to < len(w.blocks) && w.blocks[w.to].at.y == w.blocks[w.from].at.y { w.to += 1 }
			}
		}
		b := w.blocks[w.i]
		for w.col < TILE_BLOCK {
			x := w.col
			w.col += 1
			if t := b.ids[w.row][x]; t >= 0 { return b.at * TILE_BLOCK + {x, w.row}, int(t), true }
		}
		w.i += 1
		w.col = 0
	}
}

// False = too far, or too many. An id below 0 empties the cell.
tm_set :: proc(n: ^Node, x, y, id: int) -> bool {
	had := tm_get(n, x, y)
	if had == id || (id < 0 && had < 0) { return true }
	if id >= 0 && (x < -TM_FAR || x > TM_FAR || y < -TM_FAR || y > TM_FAR || id > TM_FAR || (had < 0 && n.tiles.count >= TM_MOST_TILES)) { return false }
	tile_put(&n.tiles, x, y, max(id, -1))
	n.tm_rev += 1
	return true
}

tm_get :: proc(n: ^Node, x, y: int) -> int {
	b := tile_block(&n.tiles, x, y)
	return b == nil ? -1 : int(b.ids[y & 15][x & 15])
}

tm_clear :: proc(n: ^Node) { n.tm_rev += 1; tiles_clear(&n.tiles) }

// Something else that its collisions depend on is different.
tm_changed :: proc(n: ^Node) { n.tm_rev += 1 }

// How many tiles its picture has, to the right and down.
tile_sheet :: proc(n: ^Node) -> [2]int {
	if n.texture == nil { return {} }
	size := n.texture.size / {max(n.tile_size.x, 1), max(n.tile_size.y, 1)}
	return {int(size.x + 0.001), int(size.y + 0.001)} // with a tile_size of 100.0 / 7 there are seven
}

// The part of the picture that a tile takes. ok = false: it does not have that one.
tile_part :: proc(n: ^Node, id: int, sheet: [2]int) -> (part: [2]Vec2, ok: bool) {
	if n.texture.missing { return {{0, 0}, {1, 1}}, true } // each one is the square that says so
	if id >= sheet.x * sheet.y { return }
	at := Vec2{f32(id % sheet.x), f32(id / sheet.x)}
	from, to := at * n.tile_size / n.texture.size, (at + 1) * n.tile_size / n.texture.size
	return {from, {min(to.x, 1), min(to.y, 1)}}, true
}

// It is not drawn, and it is told once for each map.
no_such_tile :: proc(n: ^Node, id: int, sheet: [2]int, place := "") {
	if n.tiles.told { return }
	n.tiles.told = true
	count := sheet.x * sheet.y
	has := count > 0 ? fmt.tprintf("it has %d, from 0 to %d", count, count - 1) : "it has none"
	warn("%s%s: %s has no tile %d: with tile_size = Vec2(%v, %v) %s", place, n.name, n.texture.path, id, n.tile_size.x, n.tile_size.y, has)
}

// bounds of used cells (inclusive)
tm_bounds :: proc(n: ^Node) -> (lo, hi: [2]int, ok: bool) {
	w := Tile_Walk{blocks = tile_blocks(&n.tiles)}
	for c in tile_next(&w) {
		if !ok { lo, hi, ok = c, c, true; continue }
		lo = {min(lo.x, c.x), min(lo.y, c.y)}
		hi = {max(hi.x, c.x), max(hi.y, c.y)}
	}
	return
}

tm_same :: proc(a, b: ^Node) -> bool {
	if a.tiles.count != b.tiles.count { return false }
	w := Tile_Walk{blocks = tile_blocks(&a.tiles)}
	for c, id in tile_next(&w) { if tm_get(b, c.x, c.y) != id { return false } }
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
	if (hi.x - lo.x + 1) * (hi.y - lo.y + 1) <= max(n.tiles.count * 8, 4096) {
		for y in lo.y ..= hi.y {
			if y > lo.y { strings.write_byte(&sb, '|') }
			for x in lo.x ..= hi.x {
				if x > lo.x { strings.write_byte(&sb, ',') }
				strings.write_int(&sb, tm_get(n, x, y))
			}
		}
		return strings.to_string(sb)
	}
	x, y := lo.x, lo.y
	w := Tile_Walk{blocks = tile_blocks(&n.tiles)}
	for c, id in tile_next(&w) {
		if c.y > y {
			strings.write_byte(&sb, '|')
			if c.y > y + 1 { fmt.sbprintf(&sb, "*%d|", c.y - y - 1) }
			x, y = lo.x, c.y
		}
		if x > lo.x { strings.write_byte(&sb, ',') }
		if c.x > x { fmt.sbprintf(&sb, "-1*%d,", c.x - x) }
		strings.write_int(&sb, id)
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
	if problem != "" { tiles_clear(&n.tiles); n.tiles = old; return }
	tiles_clear(&old)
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
	tree_changed() // with solid tiles it has a body
	solid_came()
	return ""
}

tm_is_solid :: proc(n: ^Node, id: int) -> bool {
	for s in n.solid_ids { if s == id { return true } }
	return false
}

Tile_Rect :: struct { lo, hi: [2]int } // cells, both included

tile_rect_before :: proc(a, b: Tile_Rect) -> bool { return a.lo.y != b.lo.y ? a.lo.y < b.lo.y : a.lo.x < b.lo.x }

// The solid tiles in few rectangles, from top to bottom and from left to right: the ones of a row that are together, and with
// them the ones of the rows below that are just as wide. So there are no joins in a floor or a wall for things to trip on.
tm_solid_rects :: proc(n: ^Node) -> []Tile_Rect {
	most := -1
	for id in n.solid_ids { if id <= TM_FAR { most = max(most, id) } }
	solid := make([]bool, most + 1, context.temp_allocator)
	for id in n.solid_ids { if id >= 0 && id <= most { solid[id] = true } }

	out := make([dynamic]Tile_Rect, context.temp_allocator)
	above, row := make([dynamic]int, context.temp_allocator), make([dynamic]int, context.temp_allocator) // rectangles that end in the row before, and in this one
	next, y := 0, min(int)
	run: Tile_Rect
	going := false

	close :: proc(out: ^[dynamic]Tile_Rect, above, row: ^[dynamic]int, next: ^int, run: Tile_Rect) {
		for next^ < len(above) && out[above[next^]].lo.x < run.lo.x { next^ += 1 }
		if next^ < len(above) {
			if r := &out[above[next^]]; r.lo.x == run.lo.x && r.hi.x == run.hi.x { r.hi.y = run.hi.y; append(row, above[next^]); return }
		}
		append(row, len(out))
		append(out, run)
	}
	w := Tile_Walk{blocks = tile_blocks(&n.tiles)}
	for c, id in tile_next(&w) {
		if id > most || !solid[id] { continue }
		if going && c.y == run.lo.y && c.x == run.hi.x + 1 { run.hi.x = c.x; continue }
		if going { close(&out, &above, &row, &next, run) }
		if c.y != y {
			above, row = row, above
			clear(&row)
			if c.y != y + 1 { clear(&above) }
			next, y = 0, c.y
		}
		run, going = {c, c}, true
	}
	if going { close(&out, &above, &row, &next, run) }
	return out[:]
}

// local position -> cell
tm_local_to_map :: proc(n: ^Node, p: Vec2) -> [2]int {
	ts := Vec2{max(n.tile_size.x, 1), max(n.tile_size.y, 1)}
	return {int(math.floor(p.x / ts.x)), int(math.floor(p.y / ts.y))}
}

// While there is no picture, each tile has a colour of its own.
tile_color :: proc(id: int) -> SDL.Color { return {u8(60 + (id * 53) % 180), u8(60 + (id * 97) % 180), u8(60 + (id * 31) % 180), 255} }

// Only what is seen, with few calls.
tm_draw :: proc(t: Transform2D, n: ^Node) {
	if n.tiles.count == 0 || g.renderer == nil || t.x.x * t.y.y == t.y.x * t.x.y { return }
	// the part of the map that is on the screen, in cells
	ts := n.tile_size
	inv := transform_inverse(t)
	area := draw_area()
	lo, hi: Vec2 = max(f32), min(f32)
	for c in ([4]Vec2{{0, 0}, {area.x, 0}, area, {0, area.y}}) {
		p := transform_xform(inv, c) / ts
		lo, hi = {min(lo.x, p.x), min(lo.y, p.y)}, {max(hi.x, p.x), max(hi.y, p.y)}
	}
	FAR :: f32(TM_FAR + 1)
	x0, y0 := int(math.floor(clamp(lo.x, -FAR, FAR))), int(math.floor(clamp(lo.y, -FAR, FAR)))
	x1, y1 := int(math.floor(clamp(hi.x, -FAR, FAR))), int(math.floor(clamp(hi.y, -FAR, FAR)))

	tex := n.texture
	sheet := tile_sheet(n)
	unknown := -1
	tint := draw_color(n.color)

	corner :: proc(p, uv: Vec2, col: SDL.Color) -> SDL.Vertex { return {{p.x, p.y}, col, {uv.x, uv.y}} }
	for b in tile_blocks(&n.tiles) {
		at := b.at * TILE_BLOCK
		if at.x > x1 || at.y > y1 || at.x + TILE_BLOCK <= x0 || at.y + TILE_BLOCK <= y0 { continue }
		from, to := [2]int{max(x0 - at.x, 0), max(y0 - at.y, 0)}, [2]int{min(x1 - at.x, TILE_BLOCK - 1), min(y1 - at.y, TILE_BLOCK - 1)}
		quads := 0
		for y in from.y ..= to.y { for x in from.x ..= to.x { if b.ids[y][x] >= 0 { quads += 1 } } }
		if quads == 0 { continue }
		v, index, first := batch_add(tex, quads * 4, quads * 6)
		quads_index(index, first)
		corners: [TILE_BLOCK + 1][TILE_BLOCK + 1]Vec2 // each one is of four tiles, and the same for all of them: there are no cracks between them
		for y in from.y ..= to.y + 1 { for x in from.x ..= to.x + 1 { corners[y][x] = seat(t, Vec2{f32(at.x + x), f32(at.y + y)} * ts) } }
		for y in from.y ..= to.y {
			for x in from.x ..= to.x {
				id := int(b.ids[y][x])
				if id < 0 { continue }
				col := tint
				part := [2]Vec2{{0, 0}, {1, 1}}
				if tex == nil { col = tile_color(id) } else {
					there: bool
					part, there = tile_part(n, id, sheet)
					if !there { unknown, col = id, {} }
				}
				part = part_for(t, part, tex)
				a, b := part[0], part[1]
				v[0], v[1] = corner(corners[y][x], a, col), corner(corners[y][x + 1], {b.x, a.y}, col)
				v[2], v[3] = corner(corners[y + 1][x + 1], b, col), corner(corners[y + 1][x], {a.x, b.y}, col)
				v = v[4:]
			}
		}
	}
	batch_done()
	if unknown >= 0 { no_such_tile(n, unknown, sheet) }
}
