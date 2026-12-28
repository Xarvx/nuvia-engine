package tests

import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"
import SDL "vendor:sdl2"
import "../src/engine"
import ks "../src/kscript"

@(private = "file") SIDE :: 64

@(private = "file") RED   :: 0xFFFF0000
@(private = "file") GREEN :: 0xFF00FF00
@(private = "file") BLUE  :: 0xFF0000FF

// A game that draws in memory, without a window.
@(private = "file")
with_screen :: proc(t: ^testing.T, body: proc(t: ^testing.T), background := "") {
	@(static) todo: proc(t: ^testing.T)
	@(static) back: string
	todo, back = body, background
	with_game(t, proc(t: ^testing.T) {
		g := engine.g
		surface := SDL.CreateRGBSurfaceWithFormat(0, SIDE, SIDE, 32, u32(SDL.PixelFormatEnum.ARGB8888))
		g.renderer = SDL.CreateSoftwareRenderer(surface)
		SDL.SetRenderDrawBlendMode(g.renderer, .BLEND)
		if back != "" { engine.project_use({width = SIDE, height = SIDE, background = back}) }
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

// The camera does not move what is on the screen, which is over the world: `overlay`, the controls, and all that is inside them.
@(test)
what_stays_on_the_screen :: proc(t: ^testing.T) {
	with_screen(t, proc(t: ^testing.T) {
		root := engine.g.root
		cam := add(root, .Camera2D, "Camera")
		cam.position = {132, 32}
		score := add(root, .ColorRect, "Score", BLUE)
		score.size, score.overlay = {10, 10}, true
		world := add(root, .ColorRect, "World", RED)
		world.position, world.size, world.z_index = {100, 0}, {64, 64}, 100
		testing.expect(t, pixel(5, 5) == BLUE && pixel(15, 5) == RED)
		inside := add(score, .ColorRect, "Inside", GREEN) // it goes with the one that holds it
		inside.position, inside.size = {2, 20}, {4, 4}
		testing.expect(t, pixel(3, 21) == GREEN && pixel(3, 15) == RED)
		hero := add(root, .Node2D, "Hero") // ... and wherever it is, its place is one of the screen
		hero.position, hero.scale = {500, 500}, {3, 3}
		bar := add(hero, .ColorRect, "Bar", GREEN)
		bar.position, bar.size, bar.overlay = {20, 0}, {10, 10}, true
		testing.expect(t, pixel(25, 5) == GREEN && pixel(31, 5) == RED)
		place, _ := engine.node_get_value(bar, "global_position")
		testing.expect(t, place.(ks.Vec2) == {20, 0})
		engine.node_put_at(bar, {40, 0})
		testing.expect(t, bar.position == {40, 0} && pixel(45, 5) == GREEN)
		cam.position, cam.zoom = {130, 40}, 2
		testing.expect(t, pixel(5, 5) == BLUE && pixel(9, 9) == BLUE && pixel(11, 11) == RED && pixel(45, 5) == GREEN)

		// a button is one more of them: what comes after it covers it
		b := add(root, .TouchButton, "Button", GREEN)
		b.position, b.size = {32, 32}, {20, 20}
		seen := pixel(32, 32)
		testing.expect(t, seen != RED && seen != BLUE)
		menu := add(root, .Menu, "Menu")
		menu.position = {32, 32}
		panel := add(menu, .ColorRect, "Panel", BLUE)
		panel.position, panel.size = {-16, -16}, {32, 32}
		testing.expect(t, pixel(32, 32) == BLUE && pixel(18, 18) == BLUE)
		yes := add(menu, .TouchButton, "Yes", GREEN)
		yes.size = {10, 10}
		testing.expect(t, pixel(32, 32) != BLUE && pixel(40, 40) == BLUE)
		b.z_index = 1
		testing.expect(t, pixel(24, 24) != BLUE && pixel(18, 18) == BLUE)
		menu.visible = false
		testing.expect(t, pixel(18, 18) == RED)
	})
}

// A picture whose border is not like its middle: 12 x 12, 4 of border. Red corners, green sides, blue inside.
@(private = "file")
framed :: proc() -> string {
	px: [12 * 12][4]u8
	for &p, i in px {
		x, y := i % 12, i / 12
		side := int(x < 4 || x >= 8) + int(y < 4 || y >= 8)
		p = side == 2 ? {255, 0, 0, 255} : side == 1 ? {0, 255, 0, 255} : {0, 0, 255, 255}
	}
	return string(engine.png_of((cast([^]u8)&px)[:size_of(px)], 12, 12))
}

@(test)
a_picture_with_a_border :: proc(t: ^testing.T) {
	with_screen(t, proc(t: ^testing.T) {
		project_with({"frame.png", framed()})
		n := add(engine.g.root, .Sprite2D, "Panel")
		engine.node_set(n, "texture", "frame.png")
		n.position, n.size = {32, 32}, {60, 40}
		testing.expect_value(t, pixel(10, 32), GREEN) // it stretches with the rest: 20 px
		n.border = 4
		testing.expect_value(t, pixel(10, 32), BLUE)
		px := picture()
		for at in ([][3]int{{3, 13, 0}, {60, 13, 0}, {3, 50, 0}, {60, 50, 0}, {32, 13, 1}, {32, 50, 1}, {3, 32, 1}, {60, 32, 1}, {8, 18, 2}, {55, 45, 2}}) {
			want := at.z == 0 ? u32(RED) : at.z == 1 ? u32(GREEN) : u32(BLUE)
			testing.expectf(t, px[at.y * SIDE + at.x] == want, "%v is %x", at, px[at.y * SIDE + at.x])
		}
		n.size = {60, 4} // there is no room for both sides: half of it each
		testing.expect(t, pixel(32, 31) == GREEN && pixel(32, 32) == GREEN && pixel(32, 28) != GREEN)
		n.size = {-60, 40} // turned around it is as big
		testing.expect(t, pixel(3, 13) == RED && pixel(10, 32) == BLUE)
		n.border = 4096 // nonsense
		testing.expect(t, pixel(3, 13) == RED)
		n.size = {}
		picture()
	})
}

@(test)
buttons_with_pictures :: proc(t: ^testing.T) {
	with_screen(t, proc(t: ^testing.T) {
		red, blue := [4]u8{255, 0, 0, 255}, [4]u8{0, 0, 255, 255}
		square: [20 * 10][4]u8
		for &p in square { p = {0, 255, 0, 255} }
		project_with({"red.png", string(engine.png_of(red[:], 1, 1))}, {"blue.png", string(engine.png_of(blue[:], 1, 1))}, {"green.png", string(engine.png_of((cast([^]u8)&square)[:size_of(square)], 20, 10))})
		b := add(engine.g.root, .TouchButton, "Button")
		b.position = {32, 32}
		b.size = {}
		engine.node_set(b, "texture", "green.png") // without a size, the one of the picture
		testing.expect(t, pixel(32, 32) == GREEN && pixel(23, 28) == GREEN && pixel(21, 32) != GREEN && pixel(32, 38) != GREEN)
		testing.expect(t, engine.control_hit(b, {40, 36}) && !engine.control_hit(b, {40, 38}))
		b.ctl_down = true
		p := pixel(32, 32) >> 8 & 255
		testing.expectf(t, p > 160 && p < 200, "%d", p) // the same one, darker
		engine.node_set(b, "texture_down", "blue.png")
		testing.expect_value(t, pixel(32, 32), BLUE)
		b.ctl_down, b.enabled = false, false
		p = pixel(32, 32) >> 8 & 255
		testing.expectf(t, p > 80 && p < 120, "%d", p)
		b.enabled, b.rotation = true, 90 // as wide as it was high
		testing.expect(t, pixel(32, 24) == GREEN && pixel(24, 32) != GREEN)
		b.rotation, b.scale = 0, {2, 4}
		testing.expect(t, pixel(14, 14) == GREEN && pixel(50, 50) == GREEN)

		// the two pictures of a joystick are seen at the same scale
		b.visible = false
		s := add(engine.g.root, .Joystick, "Stick")
		s.position, s.radius = {32, 32}, 20
		engine.node_set(s, "texture", "green.png")
		engine.node_set(s, "texture_stick", "red.png")
		testing.expect(t, pixel(14, 14) == GREEN && pixel(50, 50) == GREEN && pixel(54, 32) != GREEN)
		testing.expect(t, pixel(32, 32) == RED && pixel(32, 29) == GREEN && pixel(34, 32) == GREEN) // 2 x 4 px
		s.stick, s.ctl_at = {1, 0}, {-4, 0}
		testing.expect(t, pixel(42, 32) == RED && pixel(9, 32) == GREEN && pixel(50, 32) != GREEN)
	})
}

// What a button says does not come out of it: it is smaller, and it is the letters that are, not a picture of them.
@(test)
the_text_of_a_button_fits :: proc(t: ^testing.T) {
	with_screen(t, proc(t: ^testing.T) {
		b := add(engine.g.root, .TouchButton, "Button", 0)
		b.position, b.size, b.font_size = {32, 32}, {60, 30}, 20
		wide :: proc(b: ^engine.Node, text: string) -> (lo, hi: int) {
			engine.set_text(&b.text, text)
			lo, hi = SIDE, -1
			for p, i in picture() { if p >> 8 & 255 > 100 { lo, hi = min(lo, i % SIDE), max(hi, i % SIDE) } }
			return
		}
		lo, hi := wide(b, "Go")
		testing.expectf(t, lo > 10 && hi < 54 && abs(lo + hi - 63) <= 5, "%d to %d", lo, hi)
		size := engine.button_text(b, 52).size
		testing.expect(t, size.y > 20)
		lo, hi = wide(b, "A very long one")
		testing.expectf(t, lo >= 5 && hi <= 58 && hi - lo > 40, "%d to %d", lo, hi)
		small := engine.button_text(b, 52).size
		testing.expectf(t, small.x <= 52 && small.y < size.y, "%v", small)
		b.size.x = 200
		testing.expect_value(t, engine.button_text(b, 192).size.y, size.y)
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

// The square of a particle is there, with its colour, over what is behind. What glows adds up to it instead of covering it.
@(test)
particles_on_the_screen :: proc(t: ^testing.T) {
	with_screen(t, proc(t: ^testing.T) {
		root := engine.g.root
		behind := add(root, .ColorRect, "Behind", 0xFF404040)
		behind.size = {SIDE, SIDE}
		n := add(root, .Particles2D, "Dust", 0xFFFF8000)
		n.position, n.playing = {20, 30}, false
		n.spray.life, n.spray.speed, n.spray.size, n.spray.shape = 10, 0, 10, .Box
		n.spray.colors.count = 1
		engine.particles_burst(n, 1)
		testing.expect_value(t, pixel(20, 30), 0xFFFF8000)
		testing.expect_value(t, pixel(16, 26), 0xFFFF8000)
		testing.expect_value(t, pixel(28, 30), 0xFF404040)
		n.glow = 1
		testing.expect_value(t, pixel(20, 30), 0xFFFFC040)
		testing.expect_value(t, pixel(28, 30), 0xFF404040)
		n.glow = 0.5 // half of it covers and half is light
		half := pixel(20, 30)
		testing.expectf(t, half >> 16 & 255 > 200 && abs(int(half >> 8 & 255) - 0xA0) < 4 && half & 255 < 0x40, "%x", half)
		n.glow = 0

		// each one goes through the colours, and gets bigger or smaller
		n.spray.colors = {of = {0 = {1, 1, 1, 1}, 1 = {0, 0, 1, 1}, 2 = {1, 1, 1, 0}}, count = 3}
		n.spray.grow = 3
		p := &n.cloud.all[0]
		n.color = {1, 1, 1, 1}
		p.age = 5.01
		middle := pixel(20, 30)
		testing.expectf(t, middle >> 16 & 255 < 8 && middle & 255 > 248, "%x", middle)
		testing.expect(t, pixel(28, 30) != 0xFF404040)
		p.age = 9.99
		testing.expectf(t, pixel(20, 30) == 0xFF404040, "%x", pixel(20, 30))

		// one that leaves a trail goes from where it is back to where it was
		n.spray.colors.count, n.spray.grow, n.spray.trail = 1, 1, 0.1
		p.age, p.vel = 5, {200, 0, 0}
		testing.expect_value(t, pixel(5, 30), 0xFFFFFFFF)
		testing.expect_value(t, pixel(27, 30), 0xFF404040)
		p.age = 0.01 // but not before it was born
		testing.expect_value(t, pixel(5, 30), 0xFF404040)

		// a round one has no corners, and a soft one fades from its middle
		n.spray.trail, n.spray.shape = 0, .Circle
		testing.expect(t, pixel(20, 30) == 0xFFFFFFFF && pixel(15, 25) == 0xFF404040)
		n.spray.shape = .Soft
		soft := picture()
		testing.expect(t, soft[30 * SIDE + 20] & 255 > soft[30 * SIDE + 22] & 255 && soft[30 * SIDE + 22] & 255 > 0x40)

		// its node may be gone from the screen: they are where they came out
		n.position = {-500, 0}
		testing.expect(t, pixel(20, 30) != 0xFF404040)
		n.visible = false
		testing.expect_value(t, pixel(20, 30), 0xFF404040)
	})
}

// In 3D they face the camera, what is in front hides them, and they hide nothing that is in front of them.
@(test)
particles_in_the_world :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		defer engine.gl_close()
		W, H :: 160, 100
		root := engine.g.root
		cam := engine.node_new(.Camera3D, "Camera")
		cam.pos3 = {0, 0, 5}
		engine.node_add_child(root, cam)
		wall := engine.node_new(.Mesh3D, "Wall")
		wall.size3, wall.pos3 = {1, 1, 0.1}, {-1, 0, 1}
		engine.node_add_child(root, wall)
		n := engine.node_new(.Particles3D, "Dust")
		n.playing, n.color = false, {1, 0, 0, 1}
		n.spray.life, n.spray.speed, n.spray.size, n.spray.shape = 10, 0, 1, .Box
		n.spray.colors.count = 1
		engine.node_add_child(root, n)
		engine.particles_burst(n, 1, engine.Vec3{1, 0, 0})
		engine.particles_burst(n, 1, engine.Vec3{-1, 0, 0})
		engine.particles_step(n, 0.001)
		for card in ([]bool{false, true}) {
			px := engine.render_to_pixels(cam, W, H, card)
			if card && px == nil { continue }
			red :: proc(c: u32) -> bool { return c >> 16 & 255 > 240 && c >> 8 & 255 < 16 }
			view := engine.camera_view(cam, W, H)
			look :: proc(view: ^engine.View, px: []u32, at: engine.Vec3) -> u32 { p, _ := engine.view_point(view, at); return px[int(p.y) * W + int(p.x)] }
			testing.expectf(t, red(look(&view, px, {1, 0, 0})), "card %v: %x", card, look(&view, px, {1, 0, 0}))
			testing.expect(t, red(look(&view, px, {1.45, 0.45, 0})) && !red(look(&view, px, {1.6, 0, 0})))
			testing.expect(t, !red(look(&view, px, {-1, 0, 0}))) // it is behind the wall
		}
	})
}

// The processor and the graphics card have the same formulas written twice. Where there is no card there is nothing to compare.
@(test)
the_card_draws_the_same :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		defer engine.gl_close()
		engine.g.edit_mode, engine.g.antialias = true, true // no scripts
		COLUMNS, ROWS :: 320, 200
		for name in ([]string{"stage3d", "lamps3d", "models3d", "animation3d", "face3d", "physics3d", "particles3d", "sparks"}) {
			engine.vfs_mount_dir(fmt.tprintf("examples/%s", name))
			engine.scenes_forget()
			scene, why := engine.load_scene(name == "sparks" ? "level.nscn" : "main.nscn")
			if !testing.expectf(t, scene != nil, "%s: %s", name, why) { continue }
			engine.node_add_child(engine.g.root, scene)
			defer engine.node_destroy(scene)
			for _ in 0 ..< 30 { engine.update_particles(1.0 / 30) }
			cam := engine.find_camera3d()
			if !testing.expectf(t, cam != nil, "%s has no camera", name) { continue }
			ours := make([]u32, COLUMNS * ROWS, context.temp_allocator)
			copy(ours, engine.render_to_pixels(cam, COLUMNS, ROWS))
			theirs := engine.render_to_pixels(cam, COLUMNS, ROWS, card = true)
			if theirs == nil { return }
			sum, other: int
			for c, i in ours {
				most := 0
				for shift in ([]u32{0, 8, 16}) { d := abs(int(c >> shift & 255) - int(theirs[i] >> shift & 255)); sum += d; most = max(most, d) }
				if most > 40 { other += 1 } // the edges are smoothed in another way
			}
			apart, part := f32(sum) / (3 * COLUMNS * ROWS), 100 * f32(other) / (COLUMNS * ROWS)
			testing.expectf(t, apart < 1.5 && part < 1.5, "%s: %.2f of 255 apart, and %.2f %% of the pixels are others", name, apart, part)
		}
	})
}

// project.nuvia says which color there is where nothing is drawn, and a script can change it. What is no color leaves it as it was.
@(test)
the_color_behind_everything :: proc(t: ^testing.T) {
	with_screen(t, proc(t: ^testing.T) {
		play(t, "[Node2D] Main\n    script = \"main.ks\"\n", `extends Node2D
func _ready():
    print(Game.background)
    Game.background = "#ff0000"
func bad(): Game.background = "reddish"
`)
		said(t, "[0.0627451, 0.1254902, 0.1882353, 1]")
		testing.expect_value(t, pixel(5, 5), RED)
		call(engine.node_find_child(engine.g.root, "Main"), "bad")
		testing.expect(t, strings.contains(what_it_said(), "must be a color like"))
		testing.expect_value(t, pixel(5, 5), RED)
	}, background = "#102030")
}
