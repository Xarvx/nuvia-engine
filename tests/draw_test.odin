package tests

import "core:os"
import "core:testing"
import SDL "vendor:sdl2"
import "../src/engine"

@(private = "file") SIDE :: 64

@(private = "file") RED   :: 0xFFFF0000
@(private = "file") GREEN :: 0xFF00FF00
@(private = "file") BLUE  :: 0xFF0000FF

// A game that draws in memory, without a window.
@(private = "file")
with_screen :: proc(t: ^testing.T, body: proc(t: ^testing.T)) {
	@(static) todo: proc(t: ^testing.T)
	todo = body
	with_game(t, proc(t: ^testing.T) {
		g := engine.g
		surface := SDL.CreateRGBSurfaceWithFormat(0, SIDE, SIDE, 32, u32(SDL.PixelFormatEnum.ARGB8888))
		g.renderer = SDL.CreateSoftwareRenderer(surface)
		SDL.SetRenderDrawBlendMode(g.renderer, .BLEND)
		g.view_size = {SIDE, SIDE}
		todo(t)
		SDL.DestroyRenderer(g.renderer)
		SDL.FreeSurface(surface)
		g.renderer = nil
	})
}

@(private = "file")
picture :: proc() -> (px: [SIDE * SIDE]u32) {
	engine.draw_frame()
	SDL.RenderReadPixels(engine.g.renderer, nil, u32(SDL.PixelFormatEnum.ARGB8888), &px, SIDE * 4)
	return
}

@(private = "file")
pixel :: proc(x, y: int) -> u32 { px := picture(); return px[y * SIDE + x] }

@(private = "file")
add :: proc(parent: ^engine.Node, kind: engine.Node_Kind, name: string, color := u32(0xFFFFFFFF)) -> ^engine.Node {
	n := engine.node_new(kind, name)
	n.color = {f32(color >> 16 & 255) / 255, f32(color >> 8 & 255) / 255, f32(color & 255) / 255, 1}
	engine.node_add_child(parent, n)
	return n
}

@(test)
what_is_on_top :: proc(t: ^testing.T) {
	with_screen(t, proc(t: ^testing.T) {
		root := engine.g.root
		below := add(root, .Node2D, "Below")
		red := add(below, .ColorRect, "Red", RED)
		blue := add(root, .ColorRect, "Blue", BLUE)
		red.size, blue.size = {20, 20}, {10, 10}
		testing.expect_value(t, pixel(5, 5), BLUE) // the last of the tree
		testing.expect_value(t, pixel(15, 15), RED)
		red.z_index = 1
		testing.expect_value(t, pixel(5, 5), RED)
		blue.z_index = 1
		testing.expect_value(t, pixel(5, 5), BLUE)
		red.z_index, blue.z_index = -1, -2
		testing.expect_value(t, pixel(5, 5), RED)

		// what holds it moves it, and hides it
		below.position = {30, 0}
		testing.expect_value(t, pixel(5, 5), BLUE)
		testing.expect_value(t, pixel(45, 15), RED)
		below.scale = {0.5, 0.5}
		testing.expect(t, pixel(45, 15) != RED && pixel(35, 5) == RED)
		below.visible = false
		testing.expect(t, pixel(35, 5) != RED)
		below.visible, red.color.a = true, 0
		testing.expect(t, pixel(35, 5) != RED)
		red.color.a = 1
		testing.expect_value(t, pixel(35, 5), RED)

		// a new one, one that changes place in the tree, and one that goes away
		green := add(red, .ColorRect, "Green", GREEN)
		green.size, green.z_index = {4, 4}, -1
		testing.expect_value(t, pixel(31, 1), GREEN)
		engine.node_destroy(green)
		testing.expect_value(t, pixel(31, 1), RED)
		cam := add(root, .Camera2D, "Camera") // its place is the middle of the screen
		cam.position = {32 + 30, 32}
		testing.expect_value(t, pixel(5, 5), RED)
		cam.zoom = 2
		cam.position = {30, 0}
		testing.expect_value(t, pixel(32 + 15, 32 + 15), RED)
	})
}

// The letters of a Label are kept in their places until something changes.
@(test)
a_label_changes_its_letters :: proc(t: ^testing.T) {
	with_screen(t, proc(t: ^testing.T) {
		label := add(engine.g.root, .Label, "Label")
		engine.set_text(&label.text, "II")
		label.font_size = 20
		box :: proc() -> (lo, hi: [2]int, count: int) { // of what is lit
			lo, hi = {SIDE, SIDE}, {-1, -1}
			for p, i in picture() { if p >> 8 & 255 > 100 { lo, hi, count = {min(lo.x, i % SIDE), min(lo.y, i / SIDE)}, {max(hi.x, i % SIDE), max(hi.y, i / SIDE)}, count + 1 } }
			return
		}
		lo, hi, count := box()
		testing.expect(t, count > 10 && hi.x < SIDE / 2)
		kept := engine.label_text(label)
		first := raw_data(kept.glyphs)
		size := kept.size
		testing.expect(t, engine.label_text(label) == kept && raw_data(kept.glyphs) == first)

		engine.set_text(&label.text, "IIII")
		_, wide, more := box()
		testing.expectf(t, more == count * 2 && wide.x > hi.x, "%d lit and then %d", count, more)
		testing.expect(t, engine.label_text(label).size.x > size.x * 1.9)
		label.font_size = 40
		_, tall, _ := box()
		testing.expect(t, tall.y > wide.y)
		label.font_size = 20
		engine.set_text(&label.text, "II")
		label.size.x, label.align = SIDE, .Right
		right, _, again := box()
		testing.expectf(t, again == count && right.x > SIDE / 2, "%d lit from %v", again, right)
		label.align = .Left
		left, _, _ := box()
		testing.expect_value(t, left, lo)
		engine.set_text(&label.text, "I\nI")
		_, two, _ := box()
		testing.expect(t, two.y > hi.y)
		engine.set_text(&label.text, "")
		_, _, count = box()
		testing.expect_value(t, count, 0)
	})
}

@(test)
a_polygon_changes_on_the_way :: proc(t: ^testing.T) {
	with_screen(t, proc(t: ^testing.T) {
		main := play_shape(t, `[Shape2D] Main
    shape = "polygon"
    points = [Vec2(0, 0), Vec2(40, 0), Vec2(40, 40), Vec2(0, 40)]
    color = "#ff0000"
    script = "main.ks"
`, `
func dent():
    self.points = [Vec2(0, 0), Vec2(40, 0), Vec2(40, 40), Vec2(20, 10), Vec2(0, 40)]
func circle():
    self.shape = "circle"
    self.size = Vec2(40, 40)
`)
		testing.expect(t, pixel(20, 30) == RED && pixel(39, 39) == RED && pixel(41, 20) != RED)
		call(main, "dent")
		testing.expect(t, pixel(20, 30) != RED && pixel(20, 5) == RED && pixel(38, 30) == RED)
		call(main, "circle")
		testing.expect(t, pixel(20, 30) != RED && pixel(10, 10) == RED && pixel(18, 18) != RED)
	})
}

@(private = "file")
play_shape :: proc(t: ^testing.T, scene, script: string) -> ^engine.Node {
	main := play(t, scene, script)
	engine.step(1.0 / 60, &rest)
	return main
}
@(private = "file") rest: f64

// The graphics card loses all it had, and the game goes on as if nothing had happened.
@(test)
the_graphics_card_forgets :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		g := engine.g
		SDL.SetHint(SDL.HINT_VIDEODRIVER, "dummy") // a screen that nobody sees
		SDL.SetHint(SDL.HINT_RENDER_DRIVER, "software")
		defer SDL.SetHint(SDL.HINT_RENDER_DRIVER, "")
		if !testing.expect(t, SDL.InitSubSystem({.VIDEO}) == 0) { return }
		defer SDL.QuitSubSystem({.VIDEO})
		g.project.width, g.project.height, g.view_size = SIDE, SIDE, {SIDE, SIDE}
		g.window = SDL.CreateWindow("", 0, 0, SIDE, SIDE, {.HIDDEN})
		defer { SDL.DestroyRenderer(g.renderer); SDL.DestroyWindow(g.window); g.renderer, g.window = nil, nil }
		icon, err := os.read_entire_file("examples/languages/flag.png", context.temp_allocator)
		main := play_shape(t, `[Node2D] Main
    script = "main.ks"
    [Sprite2D] Picture
        texture = "icon.png"
        position = Vec2(16, 16)
        size = Vec2(32, 32)
    [Sprite2D] NotThere
        texture = "nothing.png"
        position = Vec2(48, 16)
    [Label] Text
        text = "Hello"
        position = Vec2(0, 36)
`, "")
		_ = main
		if err == nil { _ = os.write_entire_file("build/test_project/icon.png", icon) }
		engine.renderer_again() // the first time it is opened
		if !testing.expect(t, g.renderer != nil && !g.renderer_lost) { return }
		before := picture()
		colors: map[u32]bool
		colors.allocator = context.temp_allocator
		for p in before { colors[p] = true }
		testing.expectf(t, len(colors) > 4, "only %d colours", len(colors))
		g.renderer_lost = true
		engine.renderer_again()
		testing.expect(t, picture() == before)
		testing.expect(t, picture() == before)
	})
}

// In software too, there is nothing further than `far`, nor behind.
@(test)
what_the_camera_reaches :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		root := engine.g.root
		cam := add(root, .Camera3D, "Camera")
		cam.near_clip, cam.far_clip = 0.1, 20
		box := add(root, .Mesh3D, "Box", RED)
		box.glow = 1
		sky := add(root, .Sky3D, "Sky")
		sky.fog = 0
		middle :: proc(cam: ^engine.Node) -> bool { c := engine.render_to_pixels(cam, SIDE, SIDE)[SIDE * SIDE / 2 + SIDE / 2]; return c >> 16 & 255 > c & 255 + 60 }
		for z, i in ([]f32{-5, -19, -22, 5, 0.6, -5}) {
			box.pos3 = {0, 0, z}
			testing.expectf(t, middle(cam) == (i != 2 && i != 3 && i != 4), "at %v", z)
		}
		box.pos3 = {0, 0, -0.4} // it is inside: a box is not seen from there, but nothing breaks
		middle(cam)
		box.pos3 = {0, 0, -5}
		cam.rot3 = {0, 180, 0}
		testing.expect(t, !middle(cam))
		cam.rot3 = {}
		box.size3 = {max(f32), max(f32), max(f32)} // nonsense does no harm
		middle(cam)
	})
}

// scale = Vec3(-1, 1, 1) is how a model is turned around: it is seen from outside, and so are its shadows.
@(test)
a_mirrored_solid :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		root := engine.g.root
		cam := add(root, .Camera3D, "Camera")
		cam.pos3 = {1, 1.8, 2.6}
		cam.rot3 = engine.look_rotation(cam.pos3, {0, 0.5, 0}, {0, 1, 0})
		sun := add(root, .Sun3D, "Sun")
		sun.rot3, sun.shadow = {-50, -30, 0}, 0.7
		lamp := add(root, .Lamp3D, "Lamp", RED)
		lamp.pos3, lamp.radius, lamp.shadow, lamp.energy = {2, 2, 2}, 8, 1, 2
		floor := add(root, .Mesh3D, "Floor")
		floor.shape, floor.size3 = .Plane, {10, 1, 10}
		solid := add(root, .Mesh3D, "Solid")
		solid.pos3 = {0, 0.5, 0}
		for shape in ([]engine.Mesh_Shape{.Box, .Cone, .Sphere}) { // the two halves of each one are alike
			solid.shape = shape
			look :: proc(cam, solid: ^engine.Node, scale, size: engine.Vec3) -> []u32 {
				solid.scale3, solid.size3 = scale, size
				seen := engine.render_to_pixels(cam, SIDE, SIDE)
				copied := make([]u32, len(seen), context.temp_allocator)
				copy(copied, seen)
				return copied
			}
			as_it_is := look(cam, solid, {1, 1, 1}, {1, 1, 1})
			solid.visible = false
			nothing := look(cam, solid, {1, 1, 1}, {1, 1, 1})
			solid.visible = true
			different :: proc(a, b: []u32) -> (count: int) { for c, i in a { for shift in ([]u32{0, 8, 16}) { if abs(int(c >> shift & 255) - int(b[i] >> shift & 255)) > 12 { count += 1; break } } }; return }
			testing.expect(t, different(as_it_is, nothing) > SIDE)
			for way, i in ([]engine.Vec3{{-1, 1, 1}, {1, 1, -1}, {-1, 1, -1}}) {
				testing.expectf(t, different(as_it_is, look(cam, solid, way, {1, 1, 1})) <= SIDE / 16, "a %v with scale = %v", shape, way)
				testing.expectf(t, different(as_it_is, look(cam, solid, {1, 1, 1}, way)) <= SIDE / 16, "a %v with size = %v", shape, way)
			}
		}
	})
}
