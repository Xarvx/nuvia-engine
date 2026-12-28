package engine

import "base:intrinsics"
import "core:math"
import "core:simd"
import SDL "vendor:sdl2"

// The 3D drawn by the processor. It looks the same everywhere and needs nothing from the graphics card (docs/RENDER.md).
//
//  1. The corners of the meshes: where they are on the screen, and their light; and from them, the triangles that are seen.
//  2. The rows of the image, in two rounds: which triangle is seen in each pixel, and then the colour of each stretch of pixels of
//     the same triangle. What is behind something else costs little, and never gets a colour.
//  3. The edges are smoothed.
//  4. The particles, over all that (particles3d.odin). Not before: a small one would be taken for an edge.
//
// All of it is shared out between threads (parallel.odin), and pixels go in groups of eight, which every processor of today does at
// once or in two halves.

@(private) F8 :: #simd[8]f32
@(private) I8 :: #simd[8]i32
@(private) U8 :: #simd[8]u32 // also yes or no for each: all the bits or none
@(private) COUNT8 :: F8{0, 1, 2, 3, 4, 5, 6, 7}

// The whole number just below. math.floor takes much longer, and this is done several times for each pixel; it only knows the numbers
// of an i32.
@(private)
whole :: #force_inline proc "contextless" (x: f32) -> f32 {
	i := f32(i32(x))
	return i > x ? i - 1 : i
}

@(private)
R3D :: struct {
	w, h:   int,
	color:  []u32,
	depth:  []f32,   // stores 1/z (bigger = nearer)
	who:    []u32,   // the triangle that is seen in each pixel: its number in `tris` + 1. 0 = the sky
	tex:    ^SDL.Texture,
	corners: [dynamic]Vtx, // of the last image; they are kept so that each one does not ask the system for memory
	tris:   [dynamic]Draw_Tri,
}
@(private) r3d: R3D

// (Re)creates the CPU buffers + the streaming texture the 3D view is shown through (both backends use it).
r3d_ensure :: proc(w, h: int) {
	if r3d.w == w && r3d.h == h && r3d.tex != nil { return }
	if r3d.tex != nil { SDL.DestroyTexture(r3d.tex) }
	delete(r3d.color); delete(r3d.depth); delete(r3d.who)
	r3d.w, r3d.h, r3d.tex = w, h, nil
	r3d.color, r3d.depth, r3d.who = make([]u32, w * h), make([]f32, w * h), make([]u32, w * h)
	if g.renderer == nil { return } // tests
	r3d.tex = SDL.CreateTexture(g.renderer, .ARGB8888, .STREAMING, i32(w), i32(h))
	SDL.SetTextureScaleMode(r3d.tex, .Linear)
}

@(private)
render_software :: proc(scene: ^Render_Scene, dst: ^SDL.Rect, dst_w, dst_h: int, scale: f32) {
	w, h := max(int(f32(dst_w) * scale), 16), max(int(f32(dst_h) * scale), 16)
	r3d_ensure(w, h)
	raster_scene(scene)
	SDL.UpdateTexture(r3d.tex, nil, raw_data(r3d.color), i32(w * 4))
	SDL.RenderCopy(g.renderer, r3d.tex, nil, dst)
}

// Draws the scene into r3d.color (whatever its size is). Needs no window.
@(private)
raster_scene :: proc(scene: ^Render_Scene) {
	view := view_of(&scene.camera, r3d.w, r3d.h)
	shadow := fit_shadow(scene, view.aspect, SHADOW_SIZE)
	if shadow.on { draw_shadow_map(scene, &shadow) }
	draw_lamp_maps(scene, choose_shadow_lamps(scene, view.aspect))
	for &lamp in scene.lamps { lamp_rect(&lamp, &view) }
	list := find_triangles(scene, &view, &shadow)
	in_parallel(r3d.h, rawptr(&list), draw_rows)
	if scene.antialias { smooth_edges() }
	if dots := find_dots(scene, &view); len(dots.all) > 0 { in_parallel(r3d.h, rawptr(&dots), draw_dot_rows) }
}

// For tests: draws what `cam` sees into a w x h image (0xAARRGGBB) without a window. card = the graphics card does it; nil = there is none.
render_to_pixels :: proc(cam: ^Node, w, h: int, card := false) -> []u32 {
	r3d_ensure(w, h)
	scene := extract_render_scene(cam)
	if card { return gl_to_pixels(&scene, w, h, r3d.color) ? r3d.color : nil }
	raster_scene(&scene)
	return r3d.color
}

// ---------------- the corners ----------------

// The triangles to draw. They are in r3d.tris, those of each piece together at its place.
@(private = "file")
Draw_List :: struct {
	corners, pieces: [dynamic]Piece,
	view:  ^View,
	light: ^Lighting,
	sky:   f32, // 1 / as far as the camera sees
}

// Some of the corners or of the triangles of a part of a mesh: what a thread takes each time.
@(private = "file")
Piece :: struct {
	of:       ^Shading,
	from, to: int, // in the lists of the mesh
	first:    int, // where its triangles go
	count:    int, // how many of them are seen
	cut:      int, // how many go through the near plane: they are left at the end of its place
	y0, y1:   i32, // the rows they are in
}
@(private = "file")
PIECE :: 512

@(private)
Draw_Tri :: struct { v: [3]^Vtx, sh: ^Shading, y0, y1: i32 } // corners, clockwise on the screen; the rows it is in

@(private)
Vtx :: struct { x, y, iz: f32, a, b: V8 } // where it is on the screen, and 1 / z (0 = behind the near plane); a, b are divided by z

// What is interpolated over a triangle. a = colour (3), sun light a shadow may take, shadow map position (3), share left by
// the fog. b = world position (3), texture u, normal (3), texture v; only used with lamps or pictures.
@(private)
V8 :: #simd[8]f32

// A part of a mesh: how its corners are placed, and how its pixels are coloured.
@(private)
Shading :: struct {
	mesh:       ^Mesh,
	x, y, z, o: Vec3, // the axes of the mesh, as long as it is big, and its origin
	nx, ny, nz: Vec3, // the same, for where its corners look
	at:         int,  // the corner i of the mesh is r3d.corners[at + i]
	push, bias: f32,  // shadow_offset, shadow_bias
	glow:       f32,
	repeat:     Vec2,
	extra:      bool, // its corners need `b` too
	mirrored:   bool,

	base:       Vec3,
	sun, fog:   Vec3, // colour of the sun on it, and of what is far
	bands:      int,
	shadow:     ^Shadow_View,
	map_size:   int,
	lamps:      [MAX_LAMPS]^Render_Lamp,
	lamp_count: int,
	image:      ^Image3, // nil = plain colour
	cutout:     bool,
}

// Each triangle takes some 200 bytes while an image is made: a heavy model that is many times in sight would ask for gigabytes.
MOST_TRIANGLES :: 4_000_000

// Is there room for the triangles of one more mesh?
@(private)
room_for :: proc(m: ^Mesh, so_far: int) -> bool {
	most := g.most_triangles > 0 ? g.most_triangles : MOST_TRIANGLES
	if so_far == 0 || so_far + len(m.idx) / 3 <= most { return true }
	warn("there are too many triangles in sight (more than %d), and what is left is not drawn. The graphics card can take more: renderer = \"gl\" in project.nuvia", most)
	return false
}

@(private = "file")
find_triangles :: proc(scene: ^Render_Scene, view: ^View, shadow: ^Shadow_View) -> Draw_List {
	light := &scene.light
	list := Draw_List{view = view, light = light, sky = 1 / view.far}
	list.corners, list.pieces = make([dynamic]Piece, 0, len(scene.meshes) + 16, context.temp_allocator), make([dynamic]Piece, 0, len(scene.meshes) + 16, context.temp_allocator)
	corners, triangles := 0, 0
	for &m in scene.meshes {
		if !mesh_in_view(&m, view) || !room_for(m.mesh, triangles) { continue }
		all := Shading{
			mesh = m.mesh, o = mat_col(m.world, 3), push = shadow_offset(shadow), bias = shadow_bias(shadow), glow = m.glow, repeat = m.repeat,
			fog = light.sky_bottom, bands = light.bands, shadow = shadow, map_size = int(shadow.size), mirrored = m.mirrored,
		}
		for axis, i in ([3][2]^Vec3{{&all.x, &all.nx}, {&all.y, &all.ny}, {&all.z, &all.nz}}) {
			a := mat_col(m.world, i)
			long := max(vlen(a), 1e-6)
			axis[0]^, axis[1]^ = a * m.size[i], a / (long * max(long * m.size[i], 1e-6)) // what is stretched along an axis looks less that way
		}
		all.lamp_count = mesh_lamps(scene, &m, &all.lamps)
		for part in m.mesh.parts {
			s := new_clone(all, context.temp_allocator)
			s.at, s.base = corners - part.vfirst, m.color * part.color
			s.sun = s.base * light.sun_col
			s.image, s.cutout = m.image != nil ? m.image : part.image, m.image != nil ? m.image.cutout : part.cutout
			s.extra = s.lamp_count > 0 || s.image != nil
			for i := 0; i < part.vcount; i += PIECE { append(&list.corners, Piece{of = s, from = part.vfirst + i, to = part.vfirst + min(i + PIECE, part.vcount)}) }
			count := part.count / 3
			for i := 0; i < count; i += PIECE { append(&list.pieces, Piece{of = s, from = part.first + i * 3, to = part.first + min(i + PIECE, count) * 3, first = triangles + i, y0 = max(i32)}) }
			corners += part.vcount
			triangles += count
		}
	}
	non_zero_resize(&r3d.corners, corners)
	non_zero_resize(&r3d.tris, triangles)
	share :: proc(list: rawptr, pieces, work: int, what: proc(data: rawptr, from, to: int)) {
		if work < 1000 { what(list, 0, pieces) } else { in_parallel(pieces, list, what, max(pieces / 64, 1)) }
	}
	share(rawptr(&list), len(list.corners), corners, place_corners)
	share(rawptr(&list), len(list.pieces), triangles, choose_triangles)

	// those that go through the near plane, which are few: what is left of each one is a triangle, or two
	cuts := 0
	for p in list.pieces { cuts += p.cut }
	if cuts == 0 { return list }
	non_zero_resize(&r3d.tris, triangles + cuts * 2)
	spare := non_zero_make([]Vtx, cuts * 4, context.temp_allocator)
	rest := Piece{first = triangles, y0 = max(i32)}
	for p in list.pieces {
		for n in 0 ..< p.cut {
			whole: [3]Vtx3
			left: [4]Vtx3
			for v, k in r3d.tris[p.first + (p.to - p.from) / 3 - 1 - n].v { whole[k] = corner(p.of, view, light, int(uintptr(v) - uintptr(&r3d.corners[0])) / size_of(Vtx) - p.of.at) }
			count := clip_near(&whole, view.near, &left)
			for k in 0 ..< count { spare[k] = project(&left[k], view) }
			for k in 1 ..< count - 1 { add_triangle(&rest, p.of, view, &spare[0], &spare[k], &spare[k + 1]) }
			spare = spare[count:]
		}
	}
	append(&list.pieces, rest)
	return list
}

@(private = "file")
place_corners :: proc(data: rawptr, from, to: int) {
	list := cast(^Draw_List)data
	for &p in list.corners[from:to] {
		for i in p.from ..< p.to {
			v, out := corner(p.of, list.view, list.light, i), &r3d.corners[p.of.at + i]
			if -v.p.z >= list.view.near { out^ = project(&v, list.view) } else { out.iz = 0 }
		}
	}
}

@(private = "file")
choose_triangles :: proc(data: rawptr, from, to: int) {
	list := cast(^Draw_List)data
	for &p in list.pieces[from:to] {
		s, idx := p.of, p.of.mesh.idx[p.from:p.to]
		for i := 0; i < len(idx); i += 3 {
			a, b, c := &r3d.corners[s.at + int(idx[i])], &r3d.corners[s.at + int(idx[i + 1])], &r3d.corners[s.at + int(idx[i + 2])]
			if s.mirrored { b, c = c, b }
			if a.iz > 0 && b.iz > 0 && c.iz > 0 { add_triangle(&p, s, list.view, a, b, c); continue }
			if a.iz > 0 || b.iz > 0 || c.iz > 0 { p.cut += 1; r3d.tris[p.first + len(idx) / 3 - p.cut] = {v = {a, b, c}} }
		}
	}
}

// What the corner i of a mesh carries, and where it is for the camera: z < 0 in front of it.
@(private = "file")
corner :: proc(s: ^Shading, view: ^View, light: ^Lighting, i: int) -> (v: Vtx3) {
	p, q := s.mesh.pos[i], s.mesh.nrm[i]
	world := s.o + s.x * p.x + s.y * p.y + s.z * p.z
	d := world - view.pos
	v.p = {vdot(d, view.right), vdot(d, view.up), vdot(d, view.back)}
	looks := vnorm(s.nx * q.x + s.ny * q.y + s.nz * q.z)
	facing := vdot(looks, light.sun_dir)
	t := facing * 0.5 + 0.5
	t = light_bands(t * t, light.bands)
	sky := light.sky_bottom + (light.sky_top - light.sky_bottom) * (looks.y * 0.5 + 0.5)
	lit := s.base * (sky * light.ambient + light.sun_col * t + s.glow)
	mist := clamp(1 - math.exp(-light.fog * max(-v.p.z, 0)), 0, 1)
	c := lit + (s.fog - lit) * mist
	taken: f32
	sc: Vec3
	if s.shadow.on {
		taken = t * shadow_weight(facing) * s.shadow.strength * (1 - mist)
		sc = shadow_coord(s.shadow, world + looks * s.push)
		sc.z += s.bias
	}
	v.a = {c.r, c.g, c.b, taken, sc.x, sc.y, sc.z, 1 - mist}
	if s.extra {
		uv := s.mesh.uv[i] * s.repeat
		v.b = {world.x, world.y, world.z, uv.x, looks.x, looks.y, looks.z, uv.y}
	}
	return
}

@(private = "file")
project :: #force_inline proc(v: ^Vtx3, view: ^View) -> Vtx {
	iz := 1 / -v.p.z
	return {(v.p.x * iz * view.f / view.aspect * 0.5 + 0.5) * view.w, (0.5 - v.p.y * iz * view.f * 0.5) * view.h, iz, v.a * V8(iz), v.b * V8(iz)}
}

// Unless it looks away, it is out of the screen, or it is so small that it falls between the middles of the pixels.
@(private = "file")
add_triangle :: proc(p: ^Piece, s: ^Shading, view: ^View, a, b, c: ^Vtx) {
	if !((b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x) <= -1e-6) { return } // front faces are counterclockwise: a negative area with y down
	left, right, top, bottom := min(a.x, b.x, c.x), max(a.x, b.x, c.x), min(a.y, b.y, c.y), max(a.y, b.y, c.y)
	if right < 0 || left > view.w || bottom < 0 || top > view.h { return }
	between :: #force_inline proc "contextless" (from, to, size: f32) -> bool { return whole(max(from, -1) - 0.501) == whole(min(to, size + 1) - 0.499) }
	if between(left, right, view.w) || between(top, bottom, view.h) { return }
	t := Draw_Tri{v = {a, c, b}, sh = s, y0 = i32(max(top, 0)), y1 = i32(min(bottom, view.h)) + 1}
	r3d.tris[p.first + p.count] = t
	p.count += 1
	p.y0, p.y1 = min(p.y0, t.y0), max(p.y1, t.y1)
}

@(private)
Vtx3 :: struct { p: Vec3, a, b: V8 }

// Clips a view-space triangle against the near plane (z = -near). Returns the polygon size (0, 3 or 4).
@(private)
clip_near :: proc(tri: ^[3]Vtx3, near: f32, out: ^[4]Vtx3) -> int {
	n := 0
	for i in 0 ..< 3 {
		a, b := &tri[i], &tri[(i + 1) % 3]
		a_in, b_in := -a.p.z >= near, -b.p.z >= near
		if a_in { out[n] = a^; n += 1 }
		if a_in != b_in {
			t := (-near - a.p.z) / (b.p.z - a.p.z)
			out[n] = Vtx3{a.p + (b.p - a.p) * t, a.a + (b.a - a.a) * V8(t), a.b + (b.b - a.b) * V8(t)}
			n += 1
		}
	}
	return n
}

// ---------------- the pixels ----------------

// Everything that lands on rows y0..<y1, in two rounds: first which triangle is seen in each pixel, and then their colours, so
// that what is behind something else costs little.
@(private)
draw_rows :: proc(data: rawptr, y0, y1: int) {
	list := cast(^Draw_List)data
	w := r3d.w
	#no_bounds_check {
		for i in y0 * w ..< y1 * w { r3d.depth[i] = list.sky }
		for i in y0 * w ..< y1 * w { r3d.who[i] = 0 }
	}
	for &p in list.pieces {
		if p.count == 0 || int(p.y1) < y0 || int(p.y0) >= y1 { continue }
		for &t, i in r3d.tris[p.first:][:p.count] { if int(t.y1) >= y0 && int(t.y0) < y1 { cover(&t, u32(p.first + i + 1), y0, y1) } }
	}
	for y in y0 ..< y1 {
		t := f32(y) / f32(r3d.h - 1)
		tint := list.light.sky_top + (list.light.sky_bottom - list.light.sky_top) * (t * t * (3 - 2 * t))
		sky := simd.extract(pack({F8(tint.r), F8(tint.g), F8(tint.b)}), 0)
		who, color := r3d.who[y * w:(y + 1) * w], r3d.color[y * w:(y + 1) * w]
		#no_bounds_check for x := 0; x < w; {
			from, it := x, who[x]
			for x < w && who[x] == it { x += 1 }
			if it == 0 {
				for &c in color[from:x] { c = sky }
				continue
			}
			shade(&r3d.tris[it - 1], y, from, x)
		}
	}
}

// Between which columns of a row a triangle is, counting from one where its three edges are worth `w` (positive = inside) and change
// by `d` from each column to the next. With one to spare on each side: whoever draws has the last word. from > to = none.
@(private)
row_span :: #force_inline proc "contextless" (w, d: [3]f32, columns: int) -> (from, to: int) {
	lo, hi := f32(0), f32(columns - 1)
	for i in 0 ..< 3 {
		if d[i] > 0 { lo = max(lo, -w[i] / d[i]) } else if d[i] < 0 { hi = min(hi, -w[i] / d[i]) } else if w[i] < 0 { return 1, 0 }
	}
	if !(hi >= -1 && lo <= hi + 2) { return 1, 0 } // numbers that are not numbers go this way too
	return max(int(lo) - 1, 0), min(int(hi) + 1, columns - 1)
}

// First round: the pixels of the rows y0..<y1 where a triangle is in front of what there was are its own. Rows start from the same
// numbers whoever draws them, so the strips of different threads always match.
@(private = "file")
cover :: proc(t: ^Draw_Tri, who: u32, y0, y1: int) {
	a, b, c := t.v[0], t.v[1], t.v[2]
	w, h := r3d.w, r3d.h
	minx, maxx := int(clamp(min(a.x, b.x, c.x), 0, f32(w - 1))), int(clamp(max(a.x, b.x, c.x), 0, f32(w - 1)))
	miny, maxy := int(clamp(min(a.y, b.y, c.y), 0, f32(h - 1))), int(clamp(max(a.y, b.y, c.y), 0, f32(h - 1)))
	inv_area := 1 / ((b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x))
	x, y := f32(minx) + 0.5, f32(miny) + 0.5
	// each edge is worth 0 on its line and more towards the other corner; it changes by dx, dy from one pixel to the next
	edge := [3]f32{(c.x - b.x) * (y - b.y) - (c.y - b.y) * (x - b.x), (a.x - c.x) * (y - c.y) - (a.y - c.y) * (x - c.x), (b.x - a.x) * (y - a.y) - (b.y - a.y) * (x - a.x)}
	dx, dy := [3]f32{b.y - c.y, c.y - a.y, a.y - b.y}, [3]f32{c.x - b.x, a.x - c.x, b.x - a.x}
	iz := [3]f32{a.iz, b.iz, c.iz} * inv_area
	zx := dx[0] * iz[0] + dx[1] * iz[1] + dx[2] * iz[2]
	#no_bounds_check for y in max(miny, y0) ..= min(maxy, y1 - 1) {
		e := edge + dy * f32(y - miny)
		from, to := row_span(e, dx, maxx - minx + 1)
		z := e[0] * iz[0] + e[1] * iz[1] + e[2] * iz[2]
		hole: Along
		if t.sh.cutout { hole = along(a, b, c, minx, y) }
		for at := minx + from; at <= minx + to; at += 8 {
			x := min(at, w - 8) // the last ones again: they are as they were left
			n := F8(f32(x - minx)) + COUNT8
			i := y * w + x
			was := intrinsics.unaligned_load(cast(^F8)&r3d.depth[i])
			depth := F8(z) + F8(zx) * n
			mine := simd.lanes_ge(simd.min(F8(e[0]) + F8(dx[0]) * n, simd.min(F8(e[1]) + F8(dx[1]) * n, F8(e[2]) + F8(dx[2]) * n)), F8(0)) & simd.lanes_gt(depth, was)
			if simd.reduce_or(mine) == 0 { continue }
			if t.sh.cutout { // the see-through pixels of its picture are not
				some := int(intrinsics.count_trailing_zeros(transmute(u8)simd.extract_msbs(mine)))
				mine &= simd.lanes_ge(picture_at(&hole, t.sh.image, n, F8(1) / (F8(hole.z[0]) + F8(hole.z[1]) * n), some), U8(128 << 24))
			}
			intrinsics.unaligned_store(cast(^F8)&r3d.depth[i], simd.select(mine, depth, was))
			intrinsics.unaligned_store(cast(^U8)&r3d.who[i], simd.select(mine, U8(who), intrinsics.unaligned_load(cast(^U8)&r3d.who[i])))
		}
	}
}

@(private = "file")
edges_at :: #force_inline proc(a, b, c: ^Vtx, x, y: int) -> (e, dx: [3]f32) {
	px, py := f32(x) + 0.5, f32(y) + 0.5
	return {(c.x - b.x) * (py - b.y) - (c.y - b.y) * (px - b.x), (a.x - c.x) * (py - c.y) - (a.y - c.y) * (px - c.x), (b.x - a.x) * (py - a.y) - (b.y - a.y) * (px - a.x)},
		{b.y - c.y, c.y - a.y, a.y - b.y}
}

@(private = "file")
mix3 :: #force_inline proc "contextless" (a, b, c: $T, e: [3]f32) -> T { return a * T(e[0]) + b * T(e[1]) + c * T(e[2]) }

// The place in its picture, and 1 / z, along a row of a triangle: at one of its pixels, how much it changes from each to the next,
// and to the row below. All of it is worth the area of the triangle times what it should: that goes away when it is divided.
@(private = "file")
Along :: struct { z, u, v: [3]f32 }

@(private = "file")
along :: proc(a, b, c: ^Vtx, x, y: int) -> (l: Along) {
	e, dx := edges_at(a, b, c, x, y)
	pa, pb, pc := transmute([8]f32)a.b, transmute([8]f32)b.b, transmute([8]f32)c.b
	for way, i in ([3][3]f32{e, dx, {c.x - b.x, a.x - c.x, b.x - a.x}}) {
		l.z[i], l.u[i], l.v[i] = mix3(a.iz, b.iz, c.iz, way), mix3(pa[3], pb[3], pc[3], way), mix3(pa[7], pb[7], pc[7], way)
	}
	return
}

// What a picture has for the pixels `n` of the row. k = 1 / what z is worth in them; `inside` = one that is in the triangle.
@(private = "file")
picture_at :: proc(l: ^Along, img: ^Image3, n, k: F8, inside := 0) -> U8 {
	u, v := (F8(l.u[0]) + F8(l.u[1]) * n) * k, (F8(l.v[0]) + F8(l.v[1]) * n) * k
	// which size of it fits: that changes slowly, so it is the same for the eight
	us, vs, ks := simd.to_array(u), simd.to_array(v), simd.to_array(k)
	w, h := f32(img.w) * ks[inside], f32(img.h) * ks[inside]
	right := Vec2{(l.u[1] - us[inside] * l.z[1]) * w, (l.v[1] - vs[inside] * l.z[1]) * h}
	down := Vec2{(l.u[2] - us[inside] * l.z[2]) * w, (l.v[2] - vs[inside] * l.z[2]) * h}
	return texels(&img.levels[image_level(max(right.x * right.x + right.y * right.y, down.x * down.x + down.y * down.y), len(img.levels))], u, v)
}

// Second round: the colours of the pixels x0..<x1 of a row, all of them of the same triangle.
@(private = "file")
shade :: proc(t: ^Draw_Tri, y, x0, x1: int) {
	a, b, c, sh := t.v[0], t.v[1], t.v[2], t.sh
	// what the corners carry, at the first pixel and how much it changes from each to the next (as in Along)
	e, dx := edges_at(a, b, c, x0, y)
	z, zx := mix3(a.iz, b.iz, c.iz, e), mix3(a.iz, b.iz, c.iz, dx)
	first, step := transmute([8]f32)mix3(a.a, b.a, c.a, e), transmute([8]f32)mix3(a.a, b.a, c.a, dx)
	at :: #force_inline proc "contextless" (first, step: ^[8]f32, i: int, n, k: F8) -> F8 { return (F8(first[i]) + F8(step[i]) * n) * k }

	near: [MAX_LAMPS]^Render_Lamp // the ones that reach these pixels
	near_count := 0
	place, place_step: [8]f32
	if sh.lamp_count > 0 {
		for lamp in sh.lamps[:sh.lamp_count] {
			if y >= lamp.y0 && y <= lamp.y1 && x1 > lamp.x0 && x0 <= lamp.x1 { near[near_count] = lamp; near_count += 1 }
		}
		if near_count > 0 { place, place_step = transmute([8]f32)mix3(a.b, b.b, c.b, e), transmute([8]f32)mix3(a.b, b.b, c.b, dx) }
	}
	picture: Along
	if sh.image != nil { picture = along(a, b, c, x0, y) }
	reach := (e[0] + e[1] + e[2]) / max(sh.shadow.reach, 0.001) // times k = how much of the reach of the shadows is gone

	for x := x0; x < x1; x += 8 {
		n := F8(f32(x - x0)) + COUNT8
		k := F8(1) / simd.max(F8(z) + F8(zx) * n, F8(1e-20))
		color := [3]F8{at(&first, &step, 0, n, k), at(&first, &step, 1, n, k), at(&first, &step, 2, n, k)}
		if sh.shadow.on {
			taken := at(&first, &step, 3, n, k) * simd.clamp((F8(1) - k * F8(reach)) / F8(SHADOW_FADE), F8(0), F8(1))
			if simd.reduce_max(taken) > 0.002 {
				taken *= shadow_at(shadow_map, sh.map_size, I8(0), at(&first, &step, 4, n, k), at(&first, &step, 5, n, k), at(&first, &step, 6, n, k))
				for &v, i in color { v -= F8(sh.sun[i]) * taken }
			}
		}
		if near_count > 0 {
			p := [3]F8{at(&place, &place_step, 0, n, k), at(&place, &place_step, 1, n, k), at(&place, &place_step, 2, n, k)}
			looks := [3]F8{at(&place, &place_step, 4, n, k), at(&place, &place_step, 5, n, k), at(&place, &place_step, 6, n, k)}
			lit: [3]F8
			for lamp in near[:near_count] {
				if x + 8 <= lamp.x0 || x > lamp.x1 { continue }
				l := lamp_light(lamp, p, looks, sh.bands)
				for &v, i in lit { v += F8(lamp.color[i]) * l }
			}
			keeps := at(&first, &step, 7, n, k)
			for &v, i in color { v += F8(sh.base[i]) * lit[i] * keeps }
		}
		if sh.image != nil { // the picture colours the light, not the fog
			texel := picture_at(&picture, sh.image, n, k)
			mist := F8(1) - at(&first, &step, 7, n, k)
			for &v, i in color {
				fog := F8(sh.fog[i]) * mist
				v = (v - fog) * cast(F8)cast(I8)(simd.shr(texel, U8(u32(i) * 8)) & U8(255)) * F8(1.0 / 255) + fog
			}
		}
		px := pack(color)
		#no_bounds_check {
			to := r3d.color[y * r3d.w + x:]
			if x + 8 <= x1 { intrinsics.unaligned_store(cast(^U8)&to[0], px) } else { px := simd.to_array(px); copy(to[:x1 - x], px[:]) } // only its own: the next ones are of other triangles
		}
	}
}

// 0..1 -> 0xFFRRGGBB
@(private = "file")
pack :: #force_inline proc "contextless" (c: [3]F8) -> U8 {
	to :: #force_inline proc "contextless" (v: F8) -> U8 { return cast(U8)cast(I8)(simd.clamp(v, F8(0), F8(1)) * F8(255) + F8(0.5)) }
	return U8(0xFF000000) | simd.shl(to(c[0]), U8(16)) | simd.shl(to(c[1]), U8(8)) | to(c[2])
}

// Which smaller copy of a picture to use when a pixel covers `texels2` (squared) of its texels.
@(private)
image_level :: #force_inline proc "contextless" (texels2: f32, count: int) -> int {
	if !(texels2 > 2) { return 0 }
	e := int((transmute(u32)texels2 >> 23) & 255) - 127 // log2
	return clamp((e + 1) / 2, 0, count - 1)
}

// The smooth texels of eight places (u, v) of a picture, which repeats.
@(private)
texels :: proc "contextless" (lv: ^Image_Level, u, v: F8) -> U8 {
	part :: #force_inline proc "contextless" (x: F8) -> F8 { // 0 <= x < 1
		f := x - cast(F8)cast(I8)x
		f = simd.select(simd.lanes_lt(f, F8(0)), f + F8(1), f)
		return simd.select(simd.lanes_ge(f, F8(0)) & simd.lanes_lt(f, F8(1)), f, F8(0)) // the ones that are too big, or not even numbers
	}
	Pairs :: #simd[16]u16 // two of the bytes of each texel
	mix :: #force_inline proc "contextless" (a, b: U8, t: Pairs) -> U8 {
		BYTES :: U8(0x00FF00FF)
		s := Pairs(256) - t
		rb := simd.shr(transmute(Pairs)(a & BYTES) * s + transmute(Pairs)(b & BYTES) * t, Pairs(8))
		ga := transmute(Pairs)(simd.shr(a, U8(8)) & BYTES) * s + transmute(Pairs)(simd.shr(b, U8(8)) & BYTES) * t
		return transmute(U8)rb | transmute(U8)ga & U8(0xFF00FF00)
	}
	w, h := I8(i32(lv.w)), I8(i32(lv.h))
	x, y := cast(I8)(part(u) * F8(f32(lv.w) * 256)) - I8(128), cast(I8)(part(v) * F8(f32(lv.h) * 256)) - I8(128) // in 256ths, from the centre of the first one
	tx, ty := transmute(U8)(x & I8(255)), transmute(U8)(y & I8(255))
	x0, y0 := simd.shr(x, U8(8)), simd.shr(y, U8(8))
	x1, y1 := x0 + I8(1), y0 + I8(1)
	x0, y0 = simd.select(simd.lanes_lt(x0, I8(0)), w - I8(1), x0), simd.select(simd.lanes_lt(y0, I8(0)), h - I8(1), y0)
	x1, y1 = simd.select(simd.lanes_ge(x1, w), I8(0), x1), simd.select(simd.lanes_ge(y1, h), I8(0), y1)
	left, right, up, down := simd.to_array(x0), simd.to_array(x1), simd.to_array(y0 * w), simd.to_array(y1 * w)
	a, b, c, d: [8]u32
	#no_bounds_check for i in 0 ..< 8 { a[i], b[i], c[i], d[i] = lv.px[up[i] + left[i]], lv.px[up[i] + right[i]], lv.px[down[i] + left[i]], lv.px[down[i] + right[i]] }
	across := transmute(Pairs)(tx | simd.shl(tx, U8(16)))
	return mix(mix(simd.from_array(a), simd.from_array(b), across), mix(simd.from_array(c), simd.from_array(d), across), transmute(Pairs)(ty | simd.shl(ty, U8(16))))
}

// ---------------- edge smoothing ----------------
// A small post filter in the spirit of FXAA, run on the low-res 3D image before it is stretched to the screen. It finds
// edges from colour contrast AND from the depth buffer (so a green box on a green floor still gets smoothed), then blends
// the pixel with samples taken along the edge. Cheap: only edge pixels pay for it.

@(private = "file") aa_src: []u32
@(private = "file") aa_luma: []f32
@(private = "file") F4 :: #simd[4]f32

@(private)
luma_of :: proc(c: u32) -> f32 {
	return (f32((c >> 16) & 255) * 0.299 + f32((c >> 8) & 255) * 0.587 + f32(c & 255) * 0.114) / 255
}

// The colour between four pixels: blue, green, red, 0..255.
@(private = "file")
sample_bilinear :: #force_inline proc "contextless" (src: []u32, w, h: int, x, y: f32) -> F4 {
	bytes :: #force_inline proc "contextless" (c: u32) -> F4 { return cast(F4)(cast(#simd[4]i32)(transmute(#simd[4]u8)c)) }
	fx, fy := clamp(x - 0.5, 0, f32(w - 1)), clamp(y - 0.5, 0, f32(h - 1))
	x0, y0 := int(fx), int(fy)
	x1, y1 := min(x0 + 1, w - 1), min(y0 + 1, h - 1)
	tx, ty := F4(fx - f32(x0)), F4(fy - f32(y0))
	#no_bounds_check {
		a, b, c, d := bytes(src[y0 * w + x0]), bytes(src[y0 * w + x1]), bytes(src[y1 * w + x0]), bytes(src[y1 * w + x1])
		top, bottom := a + (b - a) * tx, c + (d - c) * tx
		return top + (bottom - top) * ty
	}
}

@(private)
smooth_edges :: proc() {
	w, h := r3d.w, r3d.h
	if w < 3 || h < 3 { return }
	if len(aa_src) != len(r3d.color) { delete(aa_src); delete(aa_luma); aa_src, aa_luma = make([]u32, len(r3d.color)), make([]f32, len(r3d.color)) }
	in_parallel(h, nil, luma_rows) // once per pixel: each one is looked at five times
	in_parallel(h, nil, smooth_rows)
}

@(private = "file")
luma_rows :: proc(_: rawptr, y0, y1: int) {
	i, to := y0 * r3d.w, y1 * r3d.w
	#no_bounds_check {
		for ; i + 8 <= to; i += 8 {
			c := intrinsics.unaligned_load(cast(^U8)&r3d.color[i])
			intrinsics.unaligned_store(cast(^U8)&aa_src[i], c)
			part :: #force_inline proc "contextless" (c: U8, by: u32) -> F8 { return cast(F8)(simd.shr(c, U8(by)) & U8(255)) }
			intrinsics.unaligned_store(cast(^F8)&aa_luma[i], (part(c, 16) * F8(0.299) + part(c, 8) * F8(0.587) + part(c, 0) * F8(0.114)) / F8(255))
		}
		for ; i < to; i += 1 { aa_src[i] = r3d.color[i]; aa_luma[i] = luma_of(r3d.color[i]) }
	}
}

@(private = "file")
smooth_rows :: proc(_: rawptr, y0, y1: int) {
	w := r3d.w
	for y in max(y0, 1) ..< min(y1, r3d.h - 1) {
		x := 1
		for ; x + 8 <= w - 1; x += 8 { // most of the image has no edges: eight pixels are looked at together
			if edges := has_edges(y * w + x, w); edges != {} { for k in 0 ..< 8 { if k in edges { smooth_pixel(x + k, y) } } }
		}
		for ; x < w - 1; x += 1 { smooth_pixel(x, y) }
	}
}

// Which of the eight pixels from `i` on are an edge: what smooth_pixel looks at first.
@(private = "file")
has_edges :: #force_inline proc "contextless" (i, w: int) -> bit_set[0 ..< 8; u8] {
	at :: #force_inline proc "contextless" (from: []f32, i: int) -> F8 { #no_bounds_check return intrinsics.unaligned_load(cast(^F8)&from[i]) }
	l, d := aa_luma, r3d.depth
	lm, a, b, c, e := at(l, i), at(l, i - w - 1), at(l, i - w + 1), at(l, i + w - 1), at(l, i + w + 1)
	lmin, lmax := simd.min(simd.min(a, b), simd.min(c, e)), simd.max(simd.max(a, b), simd.max(c, e))
	lmin, lmax = simd.min(lm, lmin), simd.max(lm, lmax)
	zm, f, g, h, j := at(d, i), at(d, i - 1), at(d, i + 1), at(d, i - w), at(d, i + w)
	zmin, zmax := simd.min(simd.min(f, g), simd.min(h, j)), simd.max(simd.max(f, g), simd.max(h, j))
	zmin, zmax = simd.min(zm, zmin), simd.max(zm, zmax)
	found := simd.lanes_ge(lmax - lmin, simd.max(F8(0.03), lmax * F8(0.1))) | simd.lanes_gt(zmax - zmin, zmax * F8(0.12))
	return transmute(bit_set[0 ..< 8; u8])simd.extract_msbs(found)
}

@(private = "file")
smooth_pixel :: proc(x, y: int) {
	w, h := r3d.w, r3d.h
	src, luma, dep := aa_src, aa_luma, r3d.depth
	i := y * w + x
	#no_bounds_check {
		lm := luma[i]
		lnw, lne := luma[i - w - 1], luma[i - w + 1]
		lsw, lse := luma[i + w - 1], luma[i + w + 1]
		lmin := min(lm, min(min(lnw, lne), min(lsw, lse)))
		lmax := max(lm, max(max(lnw, lne), max(lsw, lse)))
		// depth edge: 1/z of the cross neighbours differs a lot from the centre
		zc := dep[i]
		zmax := max(max(dep[i - 1], dep[i + 1]), max(dep[i - w], dep[i + w]), zc)
		zmin := min(min(dep[i - 1], dep[i + 1]), min(dep[i - w], dep[i + w]), zc)
		depth_edge := zmax - zmin > zmax * 0.12
		if lmax - lmin < max(0.03, lmax * 0.1) && !depth_edge { return }

		dx := -((lnw + lne) - (lsw + lse))
		dy := (lnw + lsw) - (lne + lse)
		if abs(dx) + abs(dy) < 1e-4 && depth_edge { // no colour gradient: follow the depth edge instead
			znw, zne := dep[i - w - 1], dep[i - w + 1]
			zsw, zse := dep[i + w - 1], dep[i + w + 1]
			dx = -((znw + zne) - (zsw + zse))
			dy = (znw + zsw) - (zne + zse)
		}
		reduce := max((lnw + lne + lsw + lse) * 0.25 * 0.125, 1.0 / 128)
		rcp := 1 / (min(abs(dx), abs(dy)) + reduce)
		dx, dy = clamp(dx * rcp, -6, 6), clamp(dy * rcp, -6, 6)
		if dx == 0 && dy == 0 { return }
		px, py := f32(x) + 0.5, f32(y) + 0.5
		a := (sample_bilinear(src, w, h, px + dx * (1.0 / 3 - 0.5), py + dy * (1.0 / 3 - 0.5)) +
		      sample_bilinear(src, w, h, px + dx * (2.0 / 3 - 0.5), py + dy * (2.0 / 3 - 0.5))) * F4(0.5)
		b := a * F4(0.5) + (sample_bilinear(src, w, h, px - dx * 0.5, py - dy * 0.5) + sample_bilinear(src, w, h, px + dx * 0.5, py + dy * 0.5)) * F4(0.25)
		lb := simd.reduce_add_ordered(b * F4{0.114, 0.587, 0.299, 0}) / 255
		out := simd.to_array(cast(#simd[4]i32)(((lb < lmin || lb > lmax) && !depth_edge ? a : b) + F4(0.5)))
		r3d.color[i] = 0xFF000000 | u32(out[2]) << 16 | u32(out[1]) << 8 | u32(out[0])
	}
}
