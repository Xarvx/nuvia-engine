package engine

import "base:runtime"
import "core:c"
import "core:math"
import "core:slice"
import "core:strings"
import SDL "vendor:sdl2"
import stbi "vendor:stb/image"

// The picture of each frame: the 3D world at the back (render_scene.odin), the 2D nodes over it, by z_index and then in the
// order of the tree, the on-screen controls and the Konsole.

Draw_Item :: struct { node: ^Node, z: int }

@(private = "file")
collect_draw :: proc(n: ^Node, items: ^[dynamic]Draw_Item) {
	if !n.visible || n.freed { return }
	#partial switch n.kind {
	case .Sprite2D, .AnimatedSprite2D, .ColorRect, .Label, .TileMap: append(items, Draw_Item{n, n.z_index})
	case .Shape2D: if n.color.a > 0 { append(items, Draw_Item{n, n.z_index}) }
	}
	for c in n.children { collect_draw(c, items) }
}

// The one that is used: the first of the tree that is visible.
find_camera :: proc() -> ^Node { return first_shown(.Camera_2D) }

// What is in the middle of the screen, and how big it is seen.
view_middle :: proc() -> (middle: Vec2, zoom: f32) {
	if cam := find_camera(); cam != nil { return node_global_transform(cam).o, max(cam.zoom, 0.01) }
	return g.view_size * 0.5, 1
}

render :: proc() {
	if g.renderer == nil || g.minimized { return }
	SDL.SetRenderDrawColor(g.renderer, 24, 26, 33, 255)
	SDL.RenderClear(g.renderer)

	if cam3 := find_camera3d(); cam3 != nil { // the 3D layer sits under everything 2D (UI, HUD, sprites)
		render_3d(cam3, nil, int(g.view_size.x), int(g.view_size.y), g.render_scale)
	}
	middle, zoom := view_middle()
	view := Transform2D{x = {zoom, 0}, y = {0, zoom}, o = g.view_size * 0.5 - middle * zoom}
	render_world(view, TRANSFORM_IDENTITY) // controls are screen-space: the camera does not move them
	konsole_draw()
	SDL.RenderPresent(g.renderer)
}

// Draws the node tree with `view` (world -> screen). Used by the game and by the editor viewport.
render_world :: proc(view: Transform2D, ui_view: Maybe(Transform2D) = nil) {
	fonts_tidy()
	items := make([dynamic]Draw_Item, context.temp_allocator)
	collect_draw(g.root, &items)
	slice.stable_sort_by(items[:], proc(a, b: Draw_Item) -> bool { return a.z < b.z })

	for it in items {
		n := it.node
		t := transform_mul(view, node_global_transform(n))
		#partial switch n.kind {
		case .TileMap: tm_draw(t, n)
		case .Shape2D: draw_outline(t, n)
		case .Label:
			if n.text == "" { continue }
			f := get_font(n.font_path, n.font_size)
			draw_layout(t, layout_text(f, display_text(n), n.align, n.size.x), n.color)
		case .ColorRect:
			if n.outline == .Circle { // drawn as a disc
				draw_disc(t, dir_flip(n.size * 0.5), max(n.size.x, n.size.y) * 0.5, n.color)
			} else { draw_quad(t, y_up() ? Vec2{0, -n.size.y} : {}, n.size, n.color, nil) } // with an upward axis it grows up from its position
		case .Sprite2D, .AnimatedSprite2D:
			if n.texture == nil { continue }
			texture_look_again(n.texture)
			size := sprite_cell_size(n)
			off := n.centered ? -size * 0.5 : (y_up() ? Vec2{0, -size.y} : {})
			draw_quad(t, off, size, n.color, n.texture, sprite_uv(n))
		}
	}
	draw_controls(ui_view.? or_else view)
}

// How big what we draw on is, in the units we draw with.
draw_area :: proc() -> Vec2 {
	w, h: i32
	SDL.RenderGetLogicalSize(g.renderer, &w, &h)
	if w == 0 || h == 0 { SDL.GetRendererOutputSize(g.renderer, &w, &h) }
	return {f32(w), f32(h)}
}

draw_quad :: proc(t: Transform2D, off, size: Vec2, c: Color, tex: ^Texture, uv := [2]Vec2{{0, 0}, {1, 1}}) {
	corners := [4]Vec2{off, off + {size.x, 0}, off + size, off + {0, size.y}}
	uvs := [4]SDL.FPoint{{uv[0].x, uv[0].y}, {uv[1].x, uv[0].y}, {uv[1].x, uv[1].y}, {uv[0].x, uv[1].y}}
	col := draw_color(c)
	verts: [4]SDL.Vertex
	for i in 0 ..< 4 {
		p := transform_xform(t, corners[i])
		verts[i] = SDL.Vertex{position = {p.x, p.y}, color = col, tex_coord = uvs[i]}
	}
	SDL.RenderGeometry(g.renderer, tex != nil ? tex.handle : nil, &verts[0], 4, raw_data(quad_indices(1)), 6)
}

// 0 1 2 0 2 3, 4 5 6 4 6 7...: the two triangles of each group of four corners.
quad_indices :: proc(quads: int) -> []i32 {
	@(static) all: [dynamic]i32
	if all.allocator.procedure == nil { all.allocator = runtime.default_allocator() }
	for i := i32(len(all) / 6 * 4); len(all) < quads * 6; i += 4 { append(&all, i, i + 1, i + 2, i, i + 2, i + 3) }
	return all[:quads * 6]
}

// Filled circle (a triangle fan) of `radius` around `center`, in the node's local space. Bigger ones have more sides.
draw_disc :: proc(t: Transform2D, center: Vec2, radius: f32, c: Color) {
	MOST :: 128
	sides := clamp(int(8 + math.sqrt(max(radius * scale_of(t), 0)) * 4), 12, MOST)
	col := draw_color(c)
	verts: [MOST + 1]SDL.Vertex
	idx: [MOST * 3]i32
	p := transform_xform(t, center)
	verts[0] = {position = {p.x, p.y}, color = col}
	for i in 0 ..< sides {
		a := f32(i) / f32(sides) * math.TAU
		p = transform_xform(t, center + Vec2{math.cos(a), math.sin(a)} * radius)
		verts[i + 1] = {position = {p.x, p.y}, color = col}
		idx[i * 3 + 1], idx[i * 3 + 2] = i32(i + 1), i32((i + 1) % sides + 1)
	}
	SDL.RenderGeometry(g.renderer, nil, &verts[0], i32(sides + 1), &idx[0], i32(sides * 3))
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
