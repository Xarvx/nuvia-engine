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
		if i == 1 && len(r.order) > 0 { batch_send(); batch.paint, batch.full = 0, false } // however much the world is, the menu over it is seen
		if r.mixed { slice.sort(r.order[:]) }
		for key in r.order {
			if batch.full { break }
			at := by_height ? int(who[key & PLACE]) : int(key & PLACE)
			n := all[at].node
			batch.node = n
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
	scale: Vec2, // pixels of the screen in each unit
	plain: bool, // there is no graphics card: SDL does it all by itself
	node:  ^Node, // the one whose things come now
	who:   ^Node, // the one of the last ones that are waiting
	paint: f32,   // how much is painted already
	full:  bool,  // it is too much: see MOST_PAINT
}
@(private = "file") batch: Batch
@(private = "file") BATCH_MOST :: 16384 // corners
@(private = "file") WASTE      :: 4096  // pixels
@(private = "file") LONG       :: 32768 // pixels of one side
@(private = "file") FAR        :: 1e6
@(private = "file") HUGE       :: 1e30  // from here on, what is between two corners may have no number

@(private = "file")
batch_open :: proc() {
	info: SDL.RendererInfo
	batch.area = draw_area()
	SDL.RenderGetScale(g.renderer, &batch.scale.x, &batch.scale.y)
	if batch.scale.x <= 0 || batch.scale.y <= 0 { batch.scale = 1 }
	batch.plain = SDL.GetRendererInfo(g.renderer, &info) == 0 && .SOFTWARE in info.flags
	batch.open, batch.paint, batch.full = true, 0, false
}

@(private = "file")
batch_close :: proc() {
	batch_send()
	batch.open, batch.node, batch.who = false, nil, nil
}

@(private = "file")
batch_send :: proc() {
	if batch.open { batch_measure() }
	if len(batch.index) > 0 {
		blend :: proc(mode: SDL.BlendMode) { if batch.tex != nil { SDL.SetTextureBlendMode(batch.tex, mode) } else { SDL.SetRenderDrawBlendMode(g.renderer, mode) } }
		if batch.adds { blend(.ADD) }
		if batch.plain { in_whole_pixels() }
		bad := SDL.RenderGeometry(g.renderer, batch.tex, raw_data(batch.verts), i32(len(batch.verts)), raw_data(batch.index), i32(len(batch.index)))
		if bad != 0 { warn("a part of what is on the screen cannot be drawn: %s", SDL.GetError()) }
		if batch.adds { blend(.BLEND) }
	}
	clear(&batch.verts)
	clear(&batch.index)
}

// How many times over the whole screen may be painted in a frame, with a graphics card and without one. A game paints it once or twice, and with
// a few dozens it is already slow everywhere; from here on each frame would take a second, or many, and nobody could even close the window. It
// comes from thousands of particles as large as the screen, or from a background that is added again in every frame.
@(private) MOST_PAINT       :: 400.0
@(private) MOST_PAINT_PLAIN :: 40.0

@(private)
too_much_paint :: proc(who: ^Node, most: f32) {
	warn("so much is drawn, one thing over another, that it would fill the screen more than %v times: '%s' is not seen whole, nor what comes after it. Is something added in every frame, or are the particles too many and too large?", most, who != nil ? who.name : "")
}

// What goes beyond that is not drawn, nor what is out of the screen: SDL, without a card, works for it as for the rest.
@(private = "file")
batch_measure :: proc() {
	half :: proc(p, q, r: SDL.FPoint) -> f32 { return abs((q.x - p.x) * (r.y - p.y) - (q.y - p.y) * (r.x - p.x)) * 0.5 }
	b := &batch
	screen, most := b.area.x * b.area.y, f32(b.plain ? MOST_PAINT_PLAIN : MOST_PAINT)
	kept, i := 0, 0
	#no_bounds_check for i + 2 < len(b.index) && !b.full { // every letter that is seen comes through here
		t := raw_data(b.index)[i:]
		two := i + 5 < len(b.index) && t[3] == t[0] && t[4] == t[2] // the halves of the same thing
		p, q, r := b.verts[t[0]].position, b.verts[t[1]].position, b.verts[t[2]].position
		s := two ? b.verts[t[5]].position : r
		wide := min(max(p.x, q.x, r.x, s.x), b.area.x) - max(min(p.x, q.x, r.x, s.x), 0)
		high := min(max(p.y, q.y, r.y, s.y), b.area.y) - max(min(p.y, q.y, r.y, s.y), 0)
		at, size := i, two ? 6 : 3
		i += size
		if !(wide > 0 && high > 0) { continue } // or it has a corner that is nowhere
		part := wide * high
		if part > screen / 256 { part = min(part, half(p, q, r) + half(p, r, s)) } // a thin line from corner to corner paints little
		b.paint += part
		if b.paint > screen * most { b.full = true; too_much_paint(b.who, most); break }
		if kept != at { copy(b.index[kept:][:size], t[:size]) }
		kept += size
	}
	resize(&b.index, kept)
}

// Without a card SDL does it all by itself, and in whole numbers: it drops the fraction of each corner, of how wide something is and of the
// part of the picture that it takes. What is 31.99997 is 31 for it, and there would be a crack between two tiles. So everything goes in
// whole numbers already, and a quarter past them.
//
// What is huge is too much for it. It stretches a picture whole before it cuts what is out of the screen: one of 100 000 pixels a side asks
// for 40 GB, and one with a side of more than 65 535 is not even tried. So when most of one is not seen it is only given what is. And what is
// very far away goes past the numbers it has.
@(private = "file")
in_whole_pixels :: proc() {
	b := &batch
	w, h: i32
	if b.tex != nil { SDL.QueryTexture(b.tex, nil, nil, &w, &h) }
	sheet := Vec2{f32(w), f32(h)}
	not_beyond :: proc(v: ^SDL.Vertex, far: f32) { for x in ([2]^f32{&v.position.x, &v.position.y}) { if !(abs(x^) <= far) { x^ = x^ > 0 ? far : -far } } }
	for &v in b.verts {
		not_beyond(&v, HUGE)
		at := Vec2{nearest(v.position.x * b.scale.x), nearest(v.position.y * b.scale.y)}
		v.position = {past(at.x) / b.scale.x, past(at.y) / b.scale.y}
		if w > 0 && h > 0 {
			part := Vec2{v.tex_coord.x, v.tex_coord.y} * sheet + 2 * HAIR // one for `part_inside`, and another one
			v.tex_coord = {min(past(math.floor(part.x)) / sheet.x, 1), min(past(math.floor(part.y)) / sheet.y, 1)}
		}
	}
	for i := 0; i + 5 < len(b.index); {
		t := b.index[i:][:6]
		i += 3
		if t[3] != t[0] || t[4] != t[2] { continue }
		v := [4]^SDL.Vertex{&b.verts[t[0]], &b.verts[t[1]], &b.verts[t[2]], &b.verts[t[5]]}
		from, to := v[0]^, v[2]^
		i += 3
		if v[1].position != {to.position.x, from.position.y} || v[3].position != {from.position.x, to.position.y} { // it is turned
			// If its sides are straight, SDL may take it for a rectangle that did not turn, and draw it in another way: not with a corner a hair away.
			for c in v { not_beyond(c, FAR) }
			i, j, k, l := v[0].position, v[1].position, v[2].position, v[3].position
			if j == {i.x, k.y} && l == {k.x, i.y} || j == {k.x, i.y} && l == {i.x, k.y} { v[0].position.x += (i.x > 0 ? -0.125 : 0.125) / b.scale.x }
			// And it leaves out a triangle, and says nothing, when its area times the place in the picture of its last corner does not fit in 32 bits:
			// a large picture was not there as soon as it turned a little. So the last corner is the nearest one to where the picture begins.
			q, last := [4]i32{t[0], t[1], t[2], t[5]}, 0
			for c, k in v { if max(c.tex_coord.x, c.tex_coord.y) < max(v[last].tex_coord.x, v[last].tex_coord.y) { last = k } }
			t[0], t[1], t[2] = q[(last + 1) % 4], q[(last + 2) % 4], q[last]
			t[3], t[4], t[5] = q[(last + 2) % 4], q[(last + 3) % 4], q[last]
			continue
		}
		wide, high := abs(to.position.x - from.position.x) * b.scale.x, abs(to.position.y - from.position.y) * b.scale.y
		seen := within(from.position.x, to.position.x, b.area.x) * b.scale.x * within(from.position.y, to.position.y, b.area.y) * b.scale.y
		large := w > 0 && (wide * high > seen * 4 + WASTE || max(wide, high) >= LONG)
		x, y: [2]f32
		uv: [2][2]f32
		x, uv[0] = one_side({from.position.x, to.position.x}, {from.tex_coord.x, to.tex_coord.x}, sheet.x, b.area.x, b.scale.x, large)
		y, uv[1] = one_side({from.position.y, to.position.y}, {from.tex_coord.y, to.tex_coord.y}, sheet.y, b.area.y, b.scale.y, large)
		for c, k in v { // the first one is always the one above on the left: if not, for SDL it is no rectangle
			right, down := int(k == 1 || k == 2), int(k >= 2)
			c.position, c.tex_coord = {x[right], y[down]}, {uv[0][right], uv[1][down]}
		}
	}
	for &v in b.verts { not_beyond(&v, FAR) }
}

// How much of what goes from `a` to `b` is between 0 and `most`.
@(private = "file")
within :: proc(a, b, most: f32) -> f32 { return max(min(max(a, b), most) - max(min(a, b), 0), 0) }

// A whole number, and a quarter more: away from 0, which is where SDL cuts to.
@(private = "file")
past :: proc(x: f32) -> f32 { return x < 0 ? x - 0.25 : x + 0.25 }

// One side of a rectangle: from where to where in the screen, and in a picture of so many pixels. `large`: only with the pixels of the
// picture that are seen, or when each one of them is wider than the screen, with the one in the middle.
@(private = "file")
one_side :: proc(on, of: [2]f32, pixels, screen, scale: f32, large: bool) -> (at, part: [2]f32) {
	a, b, p, q := math.round(on[0] * scale), math.round(on[1] * scale), math.floor(of[0] * pixels), math.floor(of[1] * pixels)
	if a > b { a, b, p, q = b, a, q, p }
	if large && p != q {
		each := (b - a) / (q - p) // what one of them takes on the screen
		from, first, last := p, min(p, q), max(p, q)
		lo, hi, mirrored := clamp(a, 0, screen * scale), clamp(b, 0, screen * scale), p > q
		p, q = clamp(from + (lo - a) / each, first, last), clamp(from + (hi - a) / each, first, last)
		if abs(each) > 1024 {
			middle := min(math.floor((p + q) * 0.5), last - 1)
			p, q = mirrored ? middle + 1 : middle, mirrored ? middle : middle + 1
			a, b = lo, hi
		} else {
			p, q = mirrored ? math.ceil(p) : math.floor(p), mirrored ? math.floor(q) : math.ceil(q)
			a, b = a + (p - from) * each, a + (q - from) * each
		}
		a, b = math.round(a), math.round(b)
	}
	at = {past(a) / scale, past(a) / scale}
	if b > a { at[1] = (past(a) + b - a + 0.25) / scale }
	if pixels > 0 { part = {min((p + 0.25) / pixels, 1), clamp((q + (p <= q ? 0.25 : -0.25)) / pixels, 0, 1)} }
	return
}

// Where a point of something goes on the screen. What is straight goes where a pixel begins, and it covers the same ones as without this. But
// the card asks the picture for the color in the middle of each pixel, and when that was right between two of the picture, a tile took at
// its sides the color of the one that is beside it in the sheet.
seat :: proc(t: Transform2D, p: Vec2) -> Vec2 {
	q := transform_xform(t, p)
	if !batch.open || is_turned(t) { return q }
	s := batch.scale
	return {nearest(q.x * s.x) / s.x, nearest(q.y * s.y) / s.y}
}

// The nearest whole number. What is in between, or a hair from there, always goes to the same side.
@(private = "file")
nearest :: proc(x: f32) -> f32 { return math.floor(x + 0.49) }

// Not by a quarter of a turn, or two or three.
is_turned :: proc(t: Transform2D) -> bool { return (t.x.y != 0 || t.y.x != 0) && (t.x.x != 0 || t.y.y != 0) }

// The part of a picture that something takes. What is turned cannot go on whole pixels.
part_for :: proc(t: Transform2D, part: [2]Vec2, tex: ^Texture) -> [2]Vec2 { return tex != nil && is_turned(t) ? part_inside(part, tex) : part }

// A hair less at each side, for what does not go on whole pixels: not to see what is beyond.
part_inside :: proc(part: [2]Vec2, tex: ^Texture) -> [2]Vec2 {
	hair := HAIR / tex.size
	for &h, i in hair { if part[0][i] > part[1][i] { h = -h } } // it is seen in a mirror
	return {part[0] + hair, part[1] - hair}
}

// Room for some corners and for the triangles between them, which are to be written at once: `first` is the number of the first
// corner. After that, batch_done().
batch_add :: proc(tex: ^Texture, corners, indices: int, light := false) -> (v: []SDL.Vertex, index: []i32, first: i32) {
	b := &batch
	adds := light || b.light
	if b.verts.allocator.procedure == nil { b.verts.allocator, b.index.allocator = runtime.default_allocator(), runtime.default_allocator() }
	handle := tex != nil ? tex.handle : nil
	if handle != b.tex || adds != b.adds || len(b.verts) + corners > BATCH_MOST { batch_send() }
	b.tex, b.adds, b.who = handle, adds, b.node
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

draw_quad :: proc(t: Transform2D, off, size: Vec2, c: Color, tex: ^Texture, part := [2]Vec2{{0, 0}, {1, 1}}) {
	if !batch_sees_box(t, off, off + size) { return }
	p := [4]Vec2{seat(t, off), seat(t, off + {size.x, 0}), seat(t, off + size), seat(t, off + {0, size.y})}
	col, uv := draw_color(c), part_for(t, part, tex)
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
	at: [4][4]SDL.Vertex
	for &row, y in at { for &c, x in row { p := seat(t, off + {places[0][x], places[1][y]}); c = {{p.x, p.y}, col, {parts[0][x], parts[1][y]}} } }
	v, index, first := batch_add(tex, 9 * 4, 9 * 6)
	for i in 0 ..< 9 {
		x, y, q := i % 3, i / 3, v[i * 4:]
		q[0], q[1], q[2], q[3] = at[y][x], at[y][x + 1], at[y + 1][x + 1], at[y + 1][x]
	}
	quads_index(index, first)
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
