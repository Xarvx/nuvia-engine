package engine

import "base:runtime"
import "core:c"
import "core:math"
import "core:slice"
import "core:strings"
import SDL "vendor:sdl2"
import stbi "vendor:stb/image"

// The picture of each frame: the 3D world at the back (render_scene.odin), the 2D nodes over it, by z_index and then in the
// order of the tree, the ones that stay on the screen (`overlay` and the controls) in the same way, and the Konsole.

// The one that is used: the first of the tree that is visible.
find_camera :: proc() -> ^Node { return first_shown(.Camera_2D) }

// What is in the middle of the screen, and how big it is seen.
view_middle :: proc() -> (middle: Vec2, zoom: f32) {
	if cam := find_camera(); cam != nil { return node_global_transform(cam).o, max(cam.zoom, 0.01) }
	return g.view_size * 0.5, 1
}

BACKGROUND :: Color{24.0 / 255, 26.0 / 255, 33.0 / 255, 1} // of a game that does not choose another

draw_frame :: proc() {
	if g.renderer == nil || g.minimized { return }
	back := draw_color(g.background)
	SDL.SetRenderDrawColor(g.renderer, back.r, back.g, back.b, 255)
	SDL.RenderClear(g.renderer)

	if cam3 := find_camera3d(); cam3 != nil { // the 3D layer sits under everything 2D (UI, HUD, sprites)
		render_3d(cam3, nil, int(g.view_size.x), int(g.view_size.y), g.render_scale)
	}
	middle, zoom := view_middle()
	view := Transform2D{x = {zoom, 0}, y = {0, zoom}, o = g.view_size * 0.5 - middle * zoom}
	render_world(view, TRANSFORM_IDENTITY) // the camera does not move what is on the screen
	konsole_draw()
}

// Where a node is, whether it and all that holds it are visible, and whether it stays on the screen.
@(private = "file")
Spot :: struct { t: Transform2D, shown, still: bool }

// Draws the node tree with `view` (world -> screen), and what stays on the screen with `still`. Used by the game and by the editor viewport.
render_world :: proc(view: Transform2D, still: Maybe(Transform2D) = nil) {
	Round :: struct { order: [dynamic]u64, last: u64, mixed: bool } // what is drawn: its z_index, and its place in the tree
	PLACE :: 1 << 32 - 1
	fonts_tidy()
	menus_place()
	batch_open()
	defer batch_close()

	all := lists_now().flat[:]
	spots := make([]Spot, len(all), context.temp_allocator)
	rounds: [2]Round // the world, and then what is over it
	for &r in rounds { r.order.allocator = context.temp_allocator }
	by_height := false
	for h, i in all {
		n, s := h.node, &spots[i]
		if !n.visible || (h.from >= 0 && !spots[h.from].shown) { continue }
		s.shown = true
		s.still = n.overlay || n.kind in KINDS_CONTROL || (h.from >= 0 && spots[h.from].still)
		if !is_2d(n) { continue }
		s.t = node_local_transform(n)
		if h.from >= 0 && held_flat(n) { s.t = transform_mul(spots[h.from].t, s.t) }
		by_height ||= n.y_sort
		#partial switch n.kind {
		case .Sprite2D, .AnimatedSprite2D, .TileMap:
			if n.texture != nil { texture_look_again(n.texture) } // now: nothing that is waiting to be drawn uses the old one
			if n.kind != .TileMap && (n.texture == nil || n.color.a <= 0) { continue }
		case .Particles2D:
			if n.texture != nil { texture_look_again(n.texture) }
			if n.color.a <= 0 { continue }
		case .Shape2D, .ColorRect, .Label: if n.color.a <= 0 { continue }
		case .TouchButton, .Joystick:
			if n.texture != nil { texture_look_again(n.texture) }
			if n.texture2 != nil { texture_look_again(n.texture2) }
		case: continue
		}
		r := &rounds[s.still ? 1 : 0]
		key := u64(clamp(n.z_index, -1 << 31, 1 << 31 - 1) + 1 << 31) << 32 | u64(i)
		append(&r.order, key)
		r.mixed ||= key < r.last
		r.last = key
	}
	who: []i32 // who is in each place, when it is not the one of the tree
	if by_height {
		places: []i32
		places, who = places_by_height(all, spots)
		for &r in rounds {
			r.mixed = len(r.order) > 1
			for &key in r.order { key = key &~ PLACE | u64(places[key & PLACE]) }
		}
	}
	for &r, i in rounds {
		v := i == 0 ? view : still.? or_else view
		if r.mixed { slice.sort(r.order[:]) }
		for key in r.order {
			at := by_height ? int(who[key & PLACE]) : int(key & PLACE)
			n := all[at].node
			if n.kind == .Particles2D { draw_particles(n.spray.follow ? transform_mul(v, spots[at].t) : v, n) } else { draw_node(n, transform_mul(v, spots[at].t)) }
		}
	}
}

// The place of each node, and the node of each place, when some have `y_sort`: what is inside one of them goes by how low on the screen
// it is, each thing with all that it holds, and in the order of the tree when it is the same. The things of one that is directly inside
// another go one by one among those of the other: they can be in groups.
@(private = "file")
places_by_height :: proc(all: []Hung, spots: []Spot) -> (places, who: []i32) {
	inside := make([]i32, len(all), context.temp_allocator) // how many it is with all that it holds
	#reverse for h, i in all { inside[i] += 1; if h.from >= 0 { inside[h.from] += inside[i] } }
	places, who = make([]i32, len(all), context.temp_allocator), make([]i32, len(all), context.temp_allocator)
	next := make([]i32, len(all), context.temp_allocator) // where the next thing that it holds goes
	open := make([]bool, len(all), context.temp_allocator)
	order := make([dynamic]u64, context.temp_allocator)
	for h, i in all {
		if places[i] == 0 && h.from >= 0 { places[i] = next[h.from]; next[h.from] += inside[i] } // 0 is only for the first of all
		next[i] = places[i] + 1
		who[places[i]] = i32(i)
		if !h.node.y_sort || open[i] { continue }
		open[i] = true
		clear(&order)
		for j := i + 1; j < i + int(inside[i]); { // all that it holds comes after it
			append(&order, sortable(spots[j].t.o.y) << 32 | u64(j))
			open[j] = all[j].node.y_sort
			j += open[j] ? 1 : int(inside[j])
		}
		slice.sort(order[:])
		at := places[i] + 1
		for key in order {
			j := key & (1 << 32 - 1)
			places[j] = at
			at += open[j] ? 1 : inside[j]
		}
	}
	return
}

// A number that goes before another one when `f` is less than the other's.
@(private = "file")
sortable :: proc(f: f32) -> u64 {
	bits := transmute(u32)f
	return u64(bits >> 31 != 0 ? ~bits : bits | 1 << 31)
}

// What is seen of what a node with `y_sort` holds, in the order it is drawn. `alone`: what that one holds comes on its own, among the others.
In_Order :: struct { node: ^Node, alone: bool, low: f32 }

in_order :: proc(n: ^Node) -> []In_Order {
	put :: proc(out: ^[dynamic]In_Order, n: ^Node) {
		for c in n.children {
			if !c.visible { continue }
			append(out, In_Order{c, c.y_sort, is_2d(c) ? node_global_transform(c).o.y : 0})
			if c.y_sort { put(out, c) }
		}
	}
	out := make([dynamic]In_Order, context.temp_allocator)
	put(&out, n)
	slice.stable_sort_by(out[:], proc(a, b: In_Order) -> bool { return a.low < b.low })
	return out[:]
}

@(private = "file")
draw_node :: proc(n: ^Node, t: Transform2D) {
	#partial switch n.kind {
	case .TileMap: tm_draw(t, n)
	case .Shape2D: draw_outline(t, n)
	case .Label:   draw_label(t, n)
	case .TouchButton: draw_button(t, n)
	case .Joystick:    draw_joystick(t, n)
	case .ColorRect:
		if n.outline == .Circle { // drawn as a disc
			draw_disc(t, dir_flip(n.size * 0.5), max(n.size.x, n.size.y) * 0.5, n.color)
		} else { draw_quad(t, y_up() ? Vec2{0, -n.size.y} : {}, n.size, n.color, nil) } // with an upward axis it grows up from its position
	case .Sprite2D, .AnimatedSprite2D: draw_sprite(t, n)
	}
}

@(private = "file")
draw_sprite :: proc(t: Transform2D, n: ^Node) {
	size := sprite_cell_size(n)
	off := n.centered ? -size * 0.5 : (y_up() ? Vec2{0, -size.y} : {})
	put :: proc(t: Transform2D, off, size: Vec2, c: Color, tex: ^Texture, n: ^Node) {
		if n.border > 0 { draw_picture(t, off, size, c, tex, n.border, n.flip); return }
		uv := sprite_uv(n)
		if n.flip { uv[0].x, uv[1].x = uv[1].x, uv[0].x }
		draw_quad(t, off, size, c, tex, uv)
	}
	glow, fill := clamp(n.glow, 0, 1), n.color2
	for light in ([2]bool{false, true}) { // the part that covers what is behind, and the part that is light
		c := n.color
		c.a *= light ? glow : 1 - glow
		if c.a <= 0 { continue }
		batch.light = light
		if fill.a < 1 { put(t, off, size, c, n.texture, n) }
		if fill.a > 0 { put(t, off, size, {fill.r, fill.g, fill.b, fill.a * c.a}, texture_white(n.texture), n) }
	}
	batch.light = false
}

// How big what we draw on is, in the units we draw with.
draw_area :: proc() -> Vec2 {
	w, h: i32
	SDL.RenderGetLogicalSize(g.renderer, &w, &h)
	if w > 0 && h > 0 { return {f32(w), f32(h)} }
	scale: Vec2
	SDL.GetRendererOutputSize(g.renderer, &w, &h)
	SDL.RenderGetScale(g.renderer, &scale.x, &scale.y) // the editor's
	return Vec2{f32(w), f32(h)} / {max(scale.x, 0.01), max(scale.y, 0.01)}
}

// ---------------- the batch ----------------

// Things drawn one after the other with the same picture go to the graphics card together, in one call.
@(private = "file")
Batch :: struct {
	open:  bool, // while it is not, each thing goes on its own: the editor draws its own lines in between
	light: bool, // what comes now adds to what is behind
	tex:   ^SDL.Texture,
	adds:  bool, // it is light: it adds to what is behind instead of covering it
	verts: [dynamic]SDL.Vertex,
	index: [dynamic]i32,
	area:  Vec2, // how much is seen, from 0, 0
	plain: bool, // there is no graphics card: SDL does it all by itself
}
@(private = "file") batch: Batch
@(private = "file") BATCH_MOST :: 16384 // corners
@(private = "file") LARGE      :: 4096 * 2048 // pixels
@(private = "file") LONG       :: 32768       // pixels of one side
@(private = "file") FAR        :: 1e6

@(private = "file")
batch_open :: proc() {
	info: SDL.RendererInfo
	batch.area = draw_area()
	batch.plain = SDL.GetRendererInfo(g.renderer, &info) == 0 && .SOFTWARE in info.flags
	batch.open = true
}

@(private = "file")
batch_close :: proc() {
	batch_send()
	batch.open = false
}

@(private = "file")
batch_send :: proc() {
	if len(batch.index) > 0 {
		blend :: proc(mode: SDL.BlendMode) { if batch.tex != nil { SDL.SetTextureBlendMode(batch.tex, mode) } else { SDL.SetRenderDrawBlendMode(g.renderer, mode) } }
		if batch.adds { blend(.ADD) }
		if batch.plain { tame_large_ones() }
		bad := SDL.RenderGeometry(g.renderer, batch.tex, raw_data(batch.verts), i32(len(batch.verts)), raw_data(batch.index), i32(len(batch.index)))
		if bad != 0 { warn("a part of what is on the screen cannot be drawn: %s", SDL.GetError()) }
		if batch.adds { blend(.BLEND) }
	}
	clear(&batch.verts)
	clear(&batch.index)
}

// Without a card, what is huge is too much for SDL. It stretches a picture whole before it cuts what is out of the screen: one of 100 000
// pixels a side asks for 40 GB, and one with a side of more than 65 535 is not even tried. So of the large ones it is only given what is
// seen. And it counts in whole numbers: what is very far away goes past them.
@(private = "file")
tame_large_ones :: proc() {
	b := &batch
	w, h: i32
	if b.tex != nil { SDL.QueryTexture(b.tex, nil, nil, &w, &h) }
	for i := 0; w > 0 && h > 0 && i + 5 < len(b.index); i += 6 {
		t := b.index[i:][:6]
		if t[3] != t[0] || t[4] != t[2] { continue }
		v := [4]^SDL.Vertex{&b.verts[t[0]], &b.verts[t[1]], &b.verts[t[2]], &b.verts[t[5]]}
		from, to := v[0]^, v[2]^
		if v[1].position != {to.position.x, from.position.y} || v[3].position != {from.position.x, to.position.y} { continue } // it is turned
		wide, high := abs(to.position.x - from.position.x), abs(to.position.y - from.position.y)
		if wide * high < LARGE && max(wide, high) < LONG { continue }
		only_seen(&from.position.x, &to.position.x, &from.tex_coord.x, &to.tex_coord.x, f32(w), b.area.x)
		only_seen(&from.position.y, &to.position.y, &from.tex_coord.y, &to.tex_coord.y, f32(h), b.area.y)
		for c, k in v {
			x, y := k == 0 || k == 3 ? from : to, k < 2 ? from : to
			c.position, c.tex_coord = {x.position.x, y.position.y}, {x.tex_coord.x, y.tex_coord.y}
		}
	}
	for &v in b.verts { for x in ([2]^f32{&v.position.x, &v.position.y}) { if !(abs(x^) <= FAR) { x^ = x^ > 0 ? FAR : -FAR } } }
}

// One side of a picture, that goes from `a` to `b` on a screen of so many pixels, and from `u` to `v` in a picture of so many: it stays with
// the pixels of the picture that are seen. When each of them is wider than the screen, with the one in the middle.
@(private = "file")
only_seen :: proc(a, b, u, v: ^f32, pixels, screen: f32) {
	from, to := u^ * pixels, v^ * pixels
	each := (b^ - a^) / (to - from) // what one of them takes on the screen
	lo, hi := clamp(a^, 0, screen), clamp(b^, 0, screen)
	p, q := from + (lo - a^) / each, from + (hi - a^) / each
	if abs(each) > 1024 {
		middle := math.floor((p + q) * 0.5)
		p, q = p <= q ? middle : middle + 1, p <= q ? middle + 1 : middle
		a^, b^ = lo, hi
	} else {
		p, q = p <= q ? math.floor(p) : math.ceil(p), p <= q ? math.ceil(q) : math.floor(q)
		a^, b^ = a^ + (p - from) * each, a^ + (q - from) * each
	}
	u^, v^ = clamp((p + 0.01) / pixels, 0, 1), clamp((q + (p < q ? 0.01 : -0.01)) / pixels, 0, 1) // SDL drops the fraction, and with less than a whole one it counts one less
}

// Room for some corners and for the triangles between them, which are to be written at once: `first` is the number of the first
// corner. After that, batch_done().
batch_add :: proc(tex: ^Texture, corners, indices: int, light := false) -> (v: []SDL.Vertex, index: []i32, first: i32) {
	b := &batch
	adds := light || b.light
	if b.verts.allocator.procedure == nil { b.verts.allocator, b.index.allocator = runtime.default_allocator(), runtime.default_allocator() }
	handle := tex != nil ? tex.handle : nil
	if handle != b.tex || adds != b.adds || len(b.verts) + corners > BATCH_MOST { batch_send() }
	b.tex, b.adds = handle, adds
	at, from := len(b.verts), len(b.index)
	non_zero_resize(&b.verts, at + corners)
	non_zero_resize(&b.index, from + indices)
	return b.verts[at:], b.index[from:], i32(at)
}

batch_done :: proc() { if !batch.open { batch_send() } }

// Is any of a box on the screen? Always yes for what is drawn on its own.
batch_sees :: proc(lo, hi: Vec2) -> bool {
	return !batch.open || !(hi.x < 0 || hi.y < 0 || lo.x > batch.area.x || lo.y > batch.area.y)
}

// The same for a box that is turned and moved by `t`.
batch_sees_box :: proc(t: Transform2D, lo, hi: Vec2) -> bool {
	middle, half := transform_xform(t, (lo + hi) * 0.5), (hi - lo) * 0.5
	reach := Vec2{abs(t.x.x * half.x) + abs(t.y.x * half.y), abs(t.x.y * half.x) + abs(t.y.y * half.y)}
	return batch_sees(middle - reach, middle + reach)
}

// The two triangles of each group of four corners.
quads_index :: proc(index: []i32, first: i32) {
	for i := 0; i + 5 < len(index); i += 6 {
		a := first + i32(i / 6 * 4)
		index[i], index[i + 1], index[i + 2], index[i + 3], index[i + 4], index[i + 5] = a, a + 1, a + 2, a, a + 2, a + 3
	}
}

draw_quad :: proc(t: Transform2D, off, size: Vec2, c: Color, tex: ^Texture, uv := [2]Vec2{{0, 0}, {1, 1}}) {
	if !batch_sees_box(t, off, off + size) { return }
	p := [4]Vec2{transform_xform(t, off), transform_xform(t, off + {size.x, 0}), transform_xform(t, off + size), transform_xform(t, off + {0, size.y})}
	col := draw_color(c)
	v, index, first := batch_add(tex, 4, 6)
	v[0] = {{p[0].x, p[0].y}, col, {uv[0].x, uv[0].y}}
	v[1] = {{p[1].x, p[1].y}, col, {uv[1].x, uv[0].y}}
	v[2] = {{p[2].x, p[2].y}, col, {uv[1].x, uv[1].y}}
	v[3] = {{p[3].x, p[3].y}, col, {uv[0].x, uv[1].y}}
	quads_index(index, first)
	batch_done()
}

// A whole picture, as big as it is wanted. `border`: the pixels at its four sides that do not stretch, only what is inside them does: a
// frame or a button can be as wide as it has to, and its corners are always the same.
draw_picture :: proc(t: Transform2D, off, size: Vec2, c: Color, tex: ^Texture, border: int, flip := false) {
	if border <= 0 || min(tex.size.x, tex.size.y) <= 0 { draw_quad(t, off, size, c, tex, flip ? {{1, 0}, {0, 1}} : {{0, 0}, {1, 1}}); return }
	if !batch_sees_box(t, off, off + size) { return }
	b := f32(border)
	k := min(1, abs(size.x) / (b * 2), abs(size.y) / (b * 2)) // when there is no room for both sides they are smaller
	places: [2][4]f32 // along x, along y
	parts: [2][4]f32  // of the picture
	for i in 0 ..< 2 {
		side, part := math.copy_sign(b * k, size[i]), min(b / tex.size[i], 0.5)
		places[i] = {0, side, size[i] - side, size[i]}
		parts[i] = {0, part, 1 - part, 1}
	}
	if flip { parts[0] = {1, parts[0][2], parts[0][1], 0} }
	col := draw_color(c)
	v, index, first := batch_add(tex, 16, 54)
	for y in 0 ..< 4 {
		for x in 0 ..< 4 {
			p := transform_xform(t, off + {places[0][x], places[1][y]})
			v[y * 4 + x] = {{p.x, p.y}, col, {parts[0][x], parts[1][y]}}
			if x == 3 || y == 3 { continue }
			a, at := first + i32(y * 4 + x), (y * 3 + x) * 6
			index[at], index[at + 1], index[at + 2], index[at + 3], index[at + 4], index[at + 5] = a, a + 1, a + 5, a, a + 5, a + 4
		}
	}
	batch_done()
}

// Filled circle (a triangle fan) of `radius` around `center`, in the node's local space. Bigger ones have more sides.
draw_disc :: proc(t: Transform2D, center: Vec2, radius: f32, c: Color) {
	if !batch_sees_box(t, center - abs(radius), center + abs(radius)) { return }
	sides := clamp(int(8 + math.sqrt(max(radius * scale_of(t), 0)) * 4), 12, 128)
	col := draw_color(c)
	v, index, first := batch_add(nil, sides + 1, sides * 3)
	put :: proc(t: Transform2D, p: Vec2, col: SDL.Color) -> SDL.Vertex { q := transform_xform(t, p); return {{q.x, q.y}, col, {}} }
	v[0] = put(t, center, col)
	cs, sn := math.cos(math.TAU / f64(sides)), math.sin(math.TAU / f64(sides))
	x, y := f64(1), f64(0)
	for i in 0 ..< sides { // each corner is the one before, turned
		v[i + 1] = put(t, center + Vec2{f32(x), f32(y)} * radius, col)
		x, y = x * cs - y * sn, x * sn + y * cs
		index[i * 3], index[i * 3 + 1], index[i * 3 + 2] = first, first + i32(i + 1), first + i32((i + 1) % sides + 1)
	}
	batch_done()
}

// 0..1 -> 0..255
draw_color :: proc(c: Color) -> SDL.Color {
	to :: proc(x: f32) -> u8 { return u8(clamp(x, 0, 1) * 255) }
	return {to(c.r), to(c.g), to(c.b), to(c.a)}
}

// Saves the current render target as a PNG (what the player would see).
save_screenshot :: proc(path: string) -> bool {
	w, h: i32
	SDL.GetRendererOutputSize(g.renderer, &w, &h)
	pix := make([]byte, int(w) * int(h) * 4, context.temp_allocator)
	SDL.RenderReadPixels(g.renderer, nil, u32(SDL.PixelFormatEnum.ABGR8888), raw_data(pix), w * 4)
	for i in 0 ..< int(w) * int(h) { pix[i * 4 + 3] = 255 }
	return stbi.write_png(strings.clone_to_cstring(path, context.temp_allocator), w, h, 4, raw_data(pix), c.ptrdiff_t(w) * 4) != 0
}
