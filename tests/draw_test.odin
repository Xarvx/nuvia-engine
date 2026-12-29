package tests

import "core:fmt"
import "core:math/linalg"
import "core:math/rand"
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
		said := what_it_said()
		testing.expect(t, !strings.contains(said, "cannot be drawn"), said) // SDL refused something: draw2d.odin
		SDL.DestroyRenderer(g.renderer)
		SDL.FreeSurface(surface)
		g.renderer = nil
	})
}

// The same with each way that this computer has of using its graphics card, in a window that nobody sees. Without a card there is nothing to try.
@(private = "file")
with_cards :: proc(t: ^testing.T, body: proc(t: ^testing.T, card: string)) {
	@(static) todo: proc(t: ^testing.T, card: string)
	@(static) which: i32
	@(static) info: SDL.RendererInfo
	todo = body
	if SDL.InitSubSystem({.VIDEO}) != 0 { return }
	defer SDL.QuitSubSystem({.VIDEO})
	for which = 0; which < SDL.GetNumRenderDrivers(); which += 1 {
		if SDL.GetRenderDriverInfo(which, &info) != 0 || .SOFTWARE in info.flags { continue }
		with_game(t, proc(t: ^testing.T) {
			g := engine.g
			window := SDL.CreateWindow("", 0, 0, SIDE, SIDE, {.HIDDEN, .BORDERLESS})
			if window == nil { return }
			defer SDL.DestroyWindow(window)
			g.renderer = SDL.CreateRenderer(window, which, {})
			if g.renderer == nil { return }
			SDL.SetRenderDrawBlendMode(g.renderer, .BLEND)
			g.view_size = {SIDE, SIDE}
			todo(t, string(info.name))
			said := what_it_said()
			testing.expectf(t, !strings.contains(said, "cannot be drawn"), "%s: %s", info.name, said)
			SDL.DestroyRenderer(g.renderer)
			g.renderer = nil
		})
	}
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

// A small game on a big screen: its letters are drawn as big as they are seen, and not drawn small and then blown up.
@(test)
letters_as_sharp_as_the_screen :: proc(t: ^testing.T) {
	with_screen(t, proc(t: ^testing.T) {
		g := engine.g
		engine.vfs_mount_dir("examples/sparks")
		label := add(g.root, .Label, "Label")
		label.position = {3, 2}
		engine.set_text(&label.font_path, "font.ttf")
		button := add(g.root, .TouchButton, "Button")
		engine.set_text(&button.font_path, "font.ttf")
		button.position, button.size = {40, 44}, {44, 20}
		engine.set_text(&label.text, "Rá")
		engine.set_text(&button.text, "ge")
		seen :: proc(label, button: ^engine.Node, times: int) -> [SIDE * SIDE]u32 { // the same on the screen, in a game that many times smaller
			k := f32(times)
			label.position, button.position, button.size = engine.Vec2{8, 4} / k, engine.Vec2{40.3, 44.3} / k, engine.Vec2{44, 20} / k
			label.font_size, button.font_size = 24 / times, 12 / times
			SDL.RenderSetScale(engine.g.renderer, k, k)
			engine.g.view_size = engine.Vec2{SIDE, SIDE} / k
			picture() // it has just changed: it may be on its way to another size
			return picture()
		}
		plain := seen(label, button, 1)
		size := engine.label_text(label).size
		lit := 0
		for p in plain { lit += int(p & 255 > 100) }
		testing.expectf(t, lit > 120, "%d", lit)
		for times in ([]int{2, 3}) {
			again := seen(label, button, times)
			different := 0
			for p, i in again {
				x, y := i % SIDE, i / SIDE
				if y >= 28 && (x < 19 || x >= 61 || y < 35 || y >= 53) { continue } // the frame of the button is of the game: it does get bigger
				different += int(abs(int(p & 255) - int(plain[i] & 255)) > 40)
			}
			testing.expectf(t, different <= 6, "%d times: %d pixels are not the same", times, different)
			testing.expect(t, linalg.length(engine.label_text(label).size * f32(times) - size) < 0.1) // it takes the same, whatever they are drawn at
		}

		// while it grows, only now and then are they drawn again; once it is still, as big as they are seen
		drawn := 0
		last := f32(0)
		for i in 0 ..< 60 {
			label.scale = 1 + f32(i) / 30
			picture()
			if now := engine.label_text(label).sharp; now != last { drawn += 1; last = now }
		}
		testing.expectf(t, drawn <= 5 && last < 3 * 3 * 1.5, "%d times, and the last at %f", drawn, last)
		picture()
		testing.expect(t, abs(engine.label_text(label).sharp - 3 * (1 + 59.0 / 30)) < 0.01)
	})
}

// The line around the letters is below all of them, and it goes away with them.
@(test)
letters_with_an_outline :: proc(t: ^testing.T) {
	with_screen(t, proc(t: ^testing.T) {
		label := add(engine.g.root, .Label, "Label")
		label.position = {8, 8}
		label.font_size = 20
		engine.set_text(&label.text, "HI")
		seen :: proc() -> (white, red: int) {
			for p in picture() { r, g := p >> 16 & 255, p >> 8 & 255; white += int(g > 200); red += int(r > 200 && g < 60) }
			return
		}
		plain, none := seen()
		label.edge_color = {1, 0, 0, 1}
		still, _ := seen()
		testing.expect(t, plain > 20 && none == 0 && still == plain)
		last := 0
		for edge in ([]f32{1, 2, 4}) {
			label.edge = edge
			white, red := seen()
			testing.expectf(t, white == plain && red > last, "%v: %d white, %d red", edge, white, red)
			last = red
		}
		label.color.a = 0
		white, red := seen()
		testing.expect(t, white == 0 && red == 0)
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

// Two halves: the left one is red and the right one has nothing.
@(private = "file")
half_red :: proc(color := [4]u8{255, 0, 0, 255}) -> string {
	px: [8 * 4][4]u8
	for &p, i in px { p = i % 8 < 4 ? color : {} }
	return string(engine.png_of((cast([^]u8)&px)[:size_of(px)], 8, 4))
}

@(test)
sprites_that_flip_glow_and_fill :: proc(t: ^testing.T) {
	with_screen(t, proc(t: ^testing.T) {
		project_with({"half.png", half_red()}, {"frame.png", framed()})
		n := add(engine.g.root, .Sprite2D, "Hero")
		engine.node_set(n, "texture", "half.png")
		n.position, n.size = {32, 32}, {40, 20}
		none := pixel(1, 1)
		both :: proc(left, right: u32) -> bool { px := picture(); return px[32 * SIDE + 20] == left && px[32 * SIDE + 44] == right }
		testing.expect(t, both(RED, none))
		n.flip = true
		testing.expect(t, both(none, RED))
		n.scale.x = -1 // and turned around it is as it was
		testing.expect(t, both(RED, none))
		n.scale.x, n.flip = 1, false

		// one color covers it, but not where there is nothing
		set :: proc(n: ^engine.Node, name: string, v: ks.Value) { engine.node_set(n, name, v) }
		testing.expect_value(t, n.color2, engine.Color{1, 1, 1, 0}) // white, but none of it
		set(n, "fill", "#00ff00")
		testing.expect(t, both(GREEN, none))
		n.flip = true
		testing.expect(t, both(none, GREEN))
		n.flip = false
		set(n, "fill", "#00ff0080")
		p := pixel(20, 32)
		testing.expectf(t, abs(int(p >> 16 & 255) - 127) <= 2 && abs(int(p >> 8 & 255) - 128) <= 2 && p & 255 <= 1, "%x", p)
		n.color.a = 0 // what is not seen has no color either
		testing.expect(t, both(none, none))
		n.color.a = 1

		// another picture in the same file
		set(n, "fill", "#0000ff")
		_ = os.write_entire_file("build/test_project/half.png", transmute([]u8)strings.repeat(framed(), 1, context.temp_allocator))
		n.texture.stamp = -1
		engine.textures_refresh()
		testing.expect(t, both(BLUE, BLUE))
		set(n, "texture", "nowhere.png") // the chequered square, all of it
		testing.expect(t, both(BLUE, BLUE))
		what_it_said()

		// light adds to what is behind
		back := add(engine.g.root, .ColorRect, "Back", BLUE)
		back.size, back.z_index = {64, 64}, -1
		project_with({"half2.png", half_red()})
		set(n, "texture", "half2.png")
		set(n, "fill", "#ffffff00")
		testing.expect(t, both(RED, BLUE))
		n.glow = 1
		testing.expectf(t, both(0xFFFF00FF, BLUE), "%x", pixel(20, 32))
		n.glow = 0.5 // half of it covers, and the other half adds
		p = pixel(20, 32)
		testing.expectf(t, p >> 16 & 255 >= 252 && abs(int(p & 255) - 128) <= 2, "%x", p)
		n.glow = 1
		set(n, "fill", "#00ff00")
		testing.expectf(t, both(0xFF00FFFF, BLUE), "%x", pixel(20, 32))

		// each frame of a sheet on its own, and the sides that do not stretch
		n.visible = false
		a := add(engine.g.root, .AnimatedSprite2D, "Sheet")
		set(a, "texture", "half2.png")
		a.hframes, a.position, a.size = 2, {32, 32}, {40, 20}
		testing.expect(t, both(RED, RED))
		a.flip = true
		testing.expect(t, both(RED, RED))
		a.frame = 1
		testing.expect(t, both(BLUE, BLUE))
		a.visible = false
		edge: [6 * 6][4]u8 // the left side is not like the right one
		for &q, i in edge { q = i % 6 < 2 ? {255, 0, 0, 255} : i % 6 >= 4 ? {0, 255, 0, 255} : {0, 0, 0, 255} }
		project_with({"edge.png", string(engine.png_of((cast([^]u8)&edge)[:size_of(edge)], 6, 6))})
		b := add(engine.g.root, .Sprite2D, "Panel")
		set(b, "texture", "edge.png")
		b.position, b.size, b.border = {32, 32}, {60, 40}, 2
		sides :: proc() -> [2]u32 { px := picture(); return {px[32 * SIDE + 3], px[32 * SIDE + 61]} }
		testing.expect_value(t, sides(), [2]u32{RED, GREEN})
		b.flip = true
		testing.expect_value(t, sides(), [2]u32{GREEN, RED})
		testing.expect(t, pixel(5, 32) != GREEN) // they are as wide as before
		what_it_said()
	})
}

@(test)
what_is_lower_is_in_front :: proc(t: ^testing.T) {
	with_screen(t, proc(t: ^testing.T) {
		field := add(engine.g.root, .Node2D, "Field")
		red, blue := add(field, .ColorRect, "Red", RED), add(field, .ColorRect, "Blue", BLUE)
		red.size, blue.size = {60, 40}, {60, 40}
		red.position.y, blue.position.y = 10, 0
		testing.expect_value(t, pixel(20, 20), BLUE)
		field.y_sort = true
		testing.expect_value(t, pixel(20, 20), RED)
		blue.position.y = 11
		testing.expect_value(t, pixel(20, 20), BLUE)
		red.position.y = 11 // the same: the last of the tree
		testing.expect_value(t, pixel(20, 20), BLUE)
		red.z_index = 1
		testing.expect_value(t, pixel(20, 20), RED)
		red.z_index = 0

		// each one goes with all it has, wherever that is
		green := add(red, .ColorRect, "Hat", GREEN)
		green.size, green.position = {60, 40}, {0, 5}
		blue.position.y = 12
		testing.expect_value(t, pixel(20, 20), BLUE)
		blue.position.y = 10
		testing.expect_value(t, pixel(20, 20), GREEN)
		green.position.y = -9
		testing.expect_value(t, pixel(20, 20), GREEN)

		// a group is a thing among others, unless it is also one of these
		group := add(field, .Node2D, "Group")
		engine.node_remove_child(field, blue)
		engine.node_add_child(group, blue)
		blue.position.y = 60
		blue.size.y = -60
		testing.expect_value(t, pixel(20, 20), GREEN) // the group is at 0
		group.y_sort = true
		testing.expect_value(t, pixel(20, 20), BLUE)
		group.position.y = -55
		blue.size.y = 60
		testing.expect_value(t, pixel(20, 20), GREEN)
		group.visible = false
		testing.expect_value(t, pixel(20, 20), GREEN)
		group.visible, group.overlay = true, true
		testing.expect_value(t, pixel(20, 20), BLUE) // over the world
	})
}

// Things in groups, groups in groups, some by height and some not: what is on top is always the last of engine.in_order, which is what
// a click of the editor goes by.
@(test)
the_order_by_height_is_only_one :: proc(t: ^testing.T) {
	with_screen(t, proc(t: ^testing.T) {
		state := rand.create(11)
		context.random_generator = rand.default_random_generator(&state)
		for round in 0 ..< 60 {
			root := add(engine.g.root, .Node2D, "Round")
			all := make([dynamic]^engine.Node, context.temp_allocator)
			append(&all, root)
			for i in 0 ..< 40 {
				under := rand.choice(all[:])
				n := add(under, rand.int_max(3) == 0 ? .Node2D : .ColorRect, "N", u32(i * 6 + 5) | 0xFF000000)
				n.y_sort = rand.int_max(3) == 0
				n.position.y = f32(rand.int_max(5)) - 2
				n.size = {300, 300}
				n.position.x = -20
				n.visible = rand.int_max(12) > 0
				append(&all, n)
			}
			for n in all { if n.kind == .ColorRect { n.size.y = 2000; n.position.y -= 100 } }
			root.y_sort = round % 2 == 0
			last :: proc(n: ^engine.Node, alone: bool, best: ^^engine.Node) {
				if !n.visible { return }
				if n.kind == .ColorRect { best^ = n }
				if n.y_sort { if !alone { for it in engine.in_order(n) { last(it.node, it.alone, best) } } } else if !alone { for c in n.children { last(c, false, best) } }
			}
			top: ^engine.Node
			last(root, false, &top)
			want := top == nil ? 0 : u32(top.color.b * 255 + 0.5)
			got := pixel(10, 10) & 255
			if !testing.expectf(t, top == nil || got == want, "round %d: %d is on top, and not %d", round, got, want) { return }
			engine.node_destroy(root)
		}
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
    [Sprite2D] Shade
        texture = "icon.png"
        position = Vec2(56, 56)
        size = Vec2(16, 16)
        fill = "#ff00ffc0"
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

// A heavy model that is many times in sight would ask for gigabytes: what does not fit is not drawn, and it is said.
@(test)
too_many_triangles :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		root := engine.g.root
		cam := add(root, .Camera3D, "Camera")
		cam.pos3 = {0, 0, 5}
		add(root, .Sky3D, "Sky").fog = 0
		for i in 0 ..< 3 {
			ball := add(root, .Mesh3D, "Ball", RED)
			ball.shape, ball.pos3, ball.glow = .Sphere, {f32(i - 1) * 2, 0, 0}, 1
		}
		red :: proc(cam: ^engine.Node, x: int) -> bool { c := engine.render_to_pixels(cam, SIDE, SIDE)[SIDE * SIDE / 2 + x]; return c >> 16 & 255 > c & 255 + 60 }
		testing.expect(t, red(cam, 14) && red(cam, 32) && red(cam, 50))
		testing.expect_value(t, what_it_said(), "")
		engine.g.most_triangles = 1 // the first one is always drawn, however heavy
		testing.expect(t, red(cam, 14) && !red(cam, 32) && !red(cam, 50))
		testing.expect(t, strings.contains(what_it_said(), "too many triangles in sight"))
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

// Thousands of particles as large as the screen: some of them are seen, it is said once, and what is solid is still there.
@(test)
a_cloud_too_thick :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		defer engine.gl_close()
		root := engine.g.root
		cam := engine.node_new(.Camera3D, "Camera")
		cam.pos3 = {0, 0, 5}
		engine.node_add_child(root, cam)
		fog := engine.node_new(.Particles3D, "Fog")
		fog.playing, fog.color = false, {1, 0, 0, 0.5}
		fog.spray.life, fog.spray.speed, fog.spray.size, fog.spray.shape = 10, 0, 50, .Box
		fog.spray.colors.count = 1
		engine.node_add_child(root, fog)
		engine.particles_burst(fog, 1000, engine.Vec3{})
		engine.particles_step(fog, 0.001)
		for card in ([]bool{false, true}) {
			px := engine.render_to_pixels(cam, SIDE, SIDE, card)
			if card && px == nil { continue }
			testing.expectf(t, px[SIDE * SIDE / 2] >> 16 & 255 > 240, "card %v: %x", card, px[SIDE * SIDE / 2])
			said := what_it_said()
			testing.expectf(t, card || strings.contains(said, "'Fog' is not seen whole") && strings.contains(said, "more than 400 times"), said)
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

// Without a graphics card, SDL makes room for a whole picture before it cuts what is out of the screen: a scale with three zeros too many
// asked for gigabytes, and nothing was seen.
@(test)
a_huge_picture :: proc(t: ^testing.T) {
	with_screen(t, proc(t: ^testing.T) {
		project_with({"half3.png", half_red()})
		n := add(engine.g.root, .Sprite2D, "S")
		engine.node_set(n, "texture", "half3.png") // 8 x 4
		none := pixel(1, 1)
		seen :: proc(n: ^engine.Node, x, scale, angle: f32) -> (left, right: u32) {
			n.position, n.scale, n.rotation = {x, 32}, {scale, scale}, angle
			px := picture()
			return px[32 * SIDE + 5], px[32 * SIDE + 40]
		}
		for scale in ([]f32{100, 600, 1000}) { // the two halves are where they have to be, and also when it is flipped
			for flip in ([]bool{false, true}) {
				n.flip = flip
				left, right := seen(n, 20, scale, 0)
				testing.expectf(t, left == (flip ? none : RED) && right == (flip ? RED : none), "%v times larger, flipped: %v: %x and %x", scale, flip, left, right)
			}
		}
		n.flip = false
		n.size = {40, 100_000} // it ends on the screen at both sides
		left, right := seen(n, 20, 1, 0)
		testing.expectf(t, left == RED && right == none, "%x and %x", left, right)
		n.flip = true
		left, right = seen(n, 45, 1, 0)
		testing.expectf(t, left == none && right == none && pixel(50, 32) == RED, "%x and %x", left, right)
		n.flip, n.size = false, {100_000, 4} // and one that is only long
		left, right = seen(n, 80, 1, 0)
		testing.expectf(t, left == RED && right == RED, "%x and %x", left, right)
		left, right = seen(n, -20, 1, 0)
		testing.expectf(t, left == none && right == none, "%x and %x", left, right)
		n.size = {}
		for scale in ([]f32{1100, 3000, 100_000, 1e7}) { // no more than one of its pixels is seen
			left, right = seen(n, 80, scale, 0)
			testing.expectf(t, left == RED && right == RED, "%v times larger: %x and %x", scale, left, right)
			left, right = seen(n, -20, scale, 0)
			testing.expectf(t, left == none && right == none, "%v times larger: %x and %x", scale, left, right)
		}
		for scale in ([]f32{3000, 1e7, 1e20, 1e38}) { for angle in ([]f32{0, 30, 90}) { seen(n, 20, scale, angle) } } // whatever it draws, it goes on
	})
}

// Pictures of 2 x 2 in a row: all of them red, and the last one green. `down`: one under another.
@(private = "file")
row_of :: proc(count: int, down := false) -> string {
	px := make([][4]u8, count * 4, context.temp_allocator)
	for &p, i in px {
		at := down ? i / 4 : i % (count * 2) / 2
		p = at == count - 1 ? {0, 255, 0, 255} : {255, 0, 0, 255}
	}
	w, h := down ? 2 : count * 2, down ? count * 2 : 2
	return string(engine.png_of((cast([^]u8)raw_data(px))[:len(px) * 4], w, h))
}

// 6/7 + 1/7 goes a hair past the end, and when something has a corner out of its picture SDL draws neither that nor what goes with it: with
// seven in a row, somebody who walked was not there in one step of each seven, and a map with seven tiles was never seen.
@(test)
the_last_picture_of_a_sheet :: proc(t: ^testing.T) {
	for cols in 1 ..= 1024 {
		for i in 0 ..< cols {
			p := engine.sheet_part(i, cols, 1)
			if p[0].x < 0 || p[1].x > 1 || p[1].x <= p[0].x { testing.expectf(t, false, "the %d of %d: %v", i, cols, p); return }
		}
	}
	with_screen(t, proc(t: ^testing.T) {
		root := engine.g.root
		for count in ([]int{7, 13, 15, 51, 56}) {
			for down in ([]bool{false, true}) {
				file := fmt.tprintf("row%d%v.png", count, down)
				project_with({file, row_of(count, down)})
				a, b := add(root, .AnimatedSprite2D, "A"), add(root, .AnimatedSprite2D, "B") // the same picture: they are drawn together
				for n, i in ([]^engine.Node{a, b}) {
					engine.node_set(n, "texture", file)
					if down { n.vframes = count } else { n.hframes = count }
					n.position, n.size = {f32(16 + 32 * i), 16}, {20, 20}
				}
				b.frame = count - 1
				dust := add(root, .Particles2D, "Dust")
				engine.node_set(dust, "texture", file)
				if down { dust.vframes = count } else { dust.hframes = count }
				dust.position, dust.playing = {16, 48}, false
				dust.spray.life, dust.spray.speed, dust.spray.size, dust.spray.colors.count = 10, 0, 20, 1
				engine.particles_burst(dust, 1)
				px := picture()
				testing.expectf(t, px[16 * SIDE + 16] == RED && px[16 * SIDE + 48] == GREEN && px[48 * SIDE + 16] == RED, "%d, down: %v", count, down)
				dust.cloud.all[0].age = 9.999
				testing.expectf(t, pixel(16, 48) == GREEN, "a particle with %d, down: %v: %x", count, down, pixel(16, 48))
				for n in ([]^engine.Node{a, b, dust}) { engine.node_destroy(n) }
			}
		}
	})
}

// A map with a tile that its picture does not have: that one is not seen, all the others are, and it is told once.
@(test)
the_tiles_of_a_map :: proc(t: ^testing.T) {
	with_screen(t, proc(t: ^testing.T) {
		project_with({"seven.png", row_of(7)}, {"seven2.png", row_of(7)})
		n := add(engine.g.root, .TileMap, "Level")
		engine.node_set(n, "texture", "seven.png")
		engine.node_set(n, "tile_size", ks.Vec2{2, 2})
		engine.node_set(n, "map", "0,1,2,3,4,5,6")
		n.scale = {4, 4}
		none := pixel(60, 60)
		row :: proc() -> (seen: [8]u32) { px := picture(); for &c, i in seen { c = px[4 * SIDE + 4 + i * 8] }; return }
		testing.expect_value(t, row(), [8]u32{RED, RED, RED, RED, RED, RED, GREEN, none})
		testing.expect_value(t, what_it_said(), "")

		engine.node_set(n, "map", "0,1,99,3,7,5,6,0")
		testing.expect_value(t, row(), [8]u32{RED, RED, none, RED, none, RED, GREEN, RED})
		row()
		said := what_it_said()
		testing.expectf(t, strings.count(said, "has no tile") == 1 && strings.contains(said, "Level: seven.png has no tile") && strings.contains(said, "Vec2(2, 2) it has 7, from 0 to 6"), "%s", said)

		m := add(engine.g.root, .TileMap, "Other") // each tile larger than the picture
		engine.node_set(m, "texture", "seven.png")
		engine.node_set(m, "map", "0")
		row()
		said = what_it_said()
		testing.expect(t, strings.contains(said, "Other: seven.png has no tile 0: with tile_size = Vec2(16, 16) it has none"), said)
		engine.node_destroy(m)

		// a picture that is missing says so in every cell, and nothing else is told about it
		engine.node_set(n, "texture", "nowhere7.png")
		what_it_said()
		seen := row()
		for c, i in seen { testing.expectf(t, c != none, "the cell %d", i) }
		testing.expect_value(t, what_it_said(), "")

		// seven in a picture that is not a multiple of seven
		wide: [100 * 2][4]u8
		for &p, i in wide { p = i % 100 >= 87 ? {0, 255, 0, 255} : {255, 0, 0, 255} }
		project_with({"wide7.png", string(engine.png_of((cast([^]u8)&wide)[:size_of(wide)], 100, 2))})
		engine.node_set(n, "texture", "wide7.png")
		engine.node_set(n, "tile_size", ks.Vec2{100.0 / 7, 2})
		engine.node_set(n, "map", "6")
		n.scale = {1, 4}
		testing.expect_value(t, pixel(8, 4), GREEN)
		testing.expect_value(t, engine.tile_sheet(n), [2]int{7, 1})
		testing.expect_value(t, what_it_said(), "")
	})
}

@(test)
a_tile_that_is_not_there_in_a_scene :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		project_with({"seven3.png", row_of(7)}, {"level7.nscn", "[TileMap] Level\n    texture = \"seven3.png\"\n    tile_size = Vec2(2, 2)\n    map = \"0,6,9\"\n"},
			{"game7.nscn", "[Node2D] Game\n    [level7.nscn] Level\n"})
		engine.check_project()
		said := what_it_said()
		testing.expectf(t, strings.count(said, "has no tile") == 1 && strings.contains(said, "level7.nscn: Level: seven3.png has no tile 9"), "%s", said)
	})
}

// Nine pictures of so many pixels a side: the one in the middle is green, and all those around it are red.
@(private = "file")
nine_of :: proc(side: int) -> string {
	px := make([][4]u8, side * side * 9, context.temp_allocator)
	for &p, i in px { p = i % (side * 3) / side == 1 && i / (side * 3) / side == 1 ? {0, 255, 0, 255} : {255, 0, 0, 255} }
	return string(engine.png_of((cast([^]u8)raw_data(px))[:len(px) * 4], side * 3, side * 3))
}

// How many pixels are green, how many are of the blue that is behind everything, and how many of the red that is not to be seen.
@(private = "file")
colors_seen :: proc() -> (green, blue, others: int) {
	px := picture()
	for c in px { if c & 0xFFFFFF == GREEN & 0xFFFFFF { green += 1 } else if c & 0xFFFFFF == BLUE & 0xFFFFFF { blue += 1 } else { others += 1 } }
	return
}

@(private = "file")
SOMEWHERE :: [?]engine.Vec2{{0, 0}, {0.5, 0.5}, {3.5, -2}, {-7, 4.5}, {0.25, 0.75}, {-5.25, -0.5}, {1.137, 6.61}, {-3.3, 2.9}, {4.49, 0.51}, {-0.001, 5.999}}

// From wherever it is looked at, between two tiles nothing of what is behind is seen, and no tile takes at its sides the color of the one
// that is beside it in the sheet. Nor does somebody with an animation, nor a particle. And what has an odd number of pixels has them all.
@(private = "file")
whole_and_alone :: proc(t: ^testing.T, card: string) {
	root := engine.g.root
	engine.g.background = {0, 0, 1, 1}
	project_with({"nine.png", nine_of(8)})
	cam := add(root, .Camera2D, "Camera")

	level := add(root, .TileMap, "Level")
	engine.node_set(level, "texture", "nine.png")
	engine.node_set(level, "tile_size", ks.Vec2{8, 8})
	for y in -10 ..< 10 { for x in -10 ..< 10 { engine.tm_set(level, x, y, 4) } }
	for turn in ([]f32{0, 90, 180, 45, 1}) {
		if card == "" && turn != 0 && turn != 90 && turn != 180 { continue } // SDL leaves out some pixels of what is turned
		for zoom in ([]f32{1, 1.5, 2, 3.3}) {
			for at in SOMEWHERE {
				level.rotation, cam.zoom, cam.position = turn, zoom, at
				_, blue, others := colors_seen()
				if !testing.expectf(t, blue == 0 && others == 0, "%s: a map turned %v, %v times larger, from %v: %d pixels of what is behind and %d of another tile", card, turn, zoom, at, blue, others) { return }
			}
		}
	}
	engine.node_destroy(level)

	cam.zoom, cam.position = 1, {}
	hero := add(root, .AnimatedSprite2D, "Hero")
	engine.node_set(hero, "texture", "nine.png")
	hero.hframes, hero.vframes, hero.frame = 3, 3, 4
	for turn in ([]f32{0, 90, 45, 10}) {
		for scale in ([]f32{1, 1.7, 3, -2}) {
			for at, i in SOMEWHERE {
				hero.rotation, hero.scale, hero.position, hero.flip = turn, {scale, abs(scale)}, at, i % 2 == 1
				green, _, others := colors_seen()
				if !testing.expectf(t, green > 40 && others == 0, "%s: turned %v, %v times larger, in %v: %d pixels, and %d of the picture beside it", card, turn, scale, at, green, others) { return }
			}
		}
	}
	engine.node_destroy(hero)

	dust := add(root, .Particles2D, "Dust")
	engine.node_set(dust, "texture", "nine.png")
	dust.hframes, dust.vframes, dust.playing = 3, 3, false
	dust.spray.life, dust.spray.speed, dust.spray.size, dust.spray.colors.count = 10, 0, 8, 1
	engine.particles_burst(dust, 1)
	dust.cloud.all[0].age = 5 // the one in the middle
	for size in ([]f32{8, 16, 13.3}) {
		for at in SOMEWHERE {
			dust.cloud.all[0].size, dust.cloud.all[0].pos = size, {at.x, at.y, 0}
			green, _, others := colors_seen()
			if !testing.expectf(t, green > 40 && others == 0, "%s: a particle of %v in %v: %d pixels, and %d of the picture beside it", card, size, at, green, others) { return }
		}
	}
	engine.node_destroy(dust)

	ODD :: 15
	board: [ODD * ODD][4]u8
	for &p, i in board { p = (i % ODD + i / ODD) % 2 == 0 ? {0, 255, 0, 255} : {255, 0, 0, 255} }
	project_with({"board15.png", string(engine.png_of((cast([^]u8)&board)[:size_of(board)], ODD, ODD))})
	chess := add(root, .Sprite2D, "Chess") // its middle is in its place: its sides are at half a pixel
	engine.node_set(chess, "texture", "board15.png")
	for at in SOMEWHERE {
		chess.position = at
		px := picture()
		count, alike := 0, 0
		for c, i in px {
			if c & 0xFFFFFF == BLUE & 0xFFFFFF { continue }
			count += 1
			if px[i + 1] == c || px[i + SIDE] == c { alike += 1 }
		}
		if !testing.expectf(t, count == ODD * ODD && alike == 0, "%s: in %v it has %d pixels of %d, and %d are twice", card, at, count, ODD * ODD, alike) { return }
	}
}

@(test)
nothing_between_two_tiles :: proc(t: ^testing.T) {
	with_screen(t, proc(t: ^testing.T) { whole_and_alone(t, "") })
	with_cards(t, whole_and_alone)
}

// A square picture whose four quarters are red, green, blue and white, as they are read.
@(private = "file")
quarters :: proc(side: int) -> string {
	px := make([][4]u8, side * side, context.temp_allocator)
	of := [4][4]u8{{255, 0, 0, 255}, {0, 255, 0, 255}, {0, 0, 255, 255}, {255, 255, 255, 255}}
	for &p, i in px { p = of[int(i % side >= side / 2) + int(i / side >= side / 2) * 2] }
	return string(engine.png_of((cast([^]u8)raw_data(px))[:len(px) * 4], side, side))
}

// However it is turned or mirrored, each quarter is where it should. A large one that is a little turned is there too: without a card SDL left it out.
@(private = "file")
each_quarter :: proc(t: ^testing.T, card: string) {
	of := [4]u32{RED, GREEN, BLUE, 0xFFFFFFFF}
	project_with({"small.png", quarters(32)}, {"large.png", quarters(1024)})
	n := add(engine.g.root, .Sprite2D, "Quarters")
	n.position = {32, 32}
	for file in ([]string{"small.png", "large.png"}) {
		engine.node_set(n, "texture", file)
		for turn in ([]f32{0, 90, 180, 270, -90, 1, 30, -120}) {
			for mirror in ([]engine.Vec2{{1, 1}, {-1, 1}, {1, -1}, {-1, -1}}) {
				n.rotation, n.scale = turn, mirror
				px := picture()
				for at in ([]engine.Vec2{{-8, -8}, {8, -8}, {-8, 8}, {8, 8}}) {
					own := engine.transform_xform(engine.transform_inverse(engine.node_global_transform(n)), n.position + at)
					want := of[int(own.x > 0) + int(own.y > 0) * 2] & 0xFFFFFF
					got := px[int(32 + at.y) * SIDE + int(32 + at.x)] & 0xFFFFFF
					if !testing.expectf(t, got == want, "%s: %s turned %v and mirrored %v: at %v there is %6x and not %6x", card, file, turn, mirror, at, got, want) { return }
				}
			}
		}
	}
}

@(test)
pictures_that_turn :: proc(t: ^testing.T) {
	with_screen(t, proc(t: ^testing.T) { each_quarter(t, "") })
	with_cards(t, each_quarter)
}

// A background that is added again in every frame, or thousands of particles as large as the screen. From some point on they are not drawn: a frame
// would take seconds. It is said once, and what is over the world, like a menu, is still seen.
@(test)
one_thing_over_another :: proc(t: ^testing.T) {
	with_screen(t, proc(t: ^testing.T) {
		g := engine.g
		project_with({"quarters.png", quarters(32)})
		for _ in 0 ..< 300 {
			n := add(g.root, .Sprite2D, "Sky")
			engine.node_set(n, "texture", "quarters.png")
			n.scale, n.color.a = {8, 8}, 0.5
		}
		add(g.root, .ColorRect, "Last", RED).size = {64, 64}
		menu := add(g.root, .ColorRect, "Menu", GREEN)
		menu.size, menu.overlay = {10, 10}, true
		px := picture()
		testing.expect(t, px[5 * SIDE + 5] == GREEN && px[40 * SIDE + 40] != RED)
		said := what_it_said()
		testing.expectf(t, strings.contains(said, "'Sky' is not seen whole") && strings.contains(said, "more than 40 times"), said)
		picture()
		testing.expect_value(t, what_it_said(), "") // only once

		// half as many are fine
		for len(g.root.children) > 39 + 2 { engine.node_destroy(g.root.children[0]) }
		px = picture()
		testing.expect(t, px[5 * SIDE + 5] == GREEN && px[40 * SIDE + 40] == RED)
		testing.expect_value(t, what_it_said(), "")

		// particles, and with numbers without end
		for len(g.root.children) > 0 { engine.node_destroy(g.root.children[0]) }
		fog := add(g.root, .Particles2D, "Fog")
		fog.spray.size, fog.spray.life, fog.spray.rate, fog.spray.head_start = 1000, max(f32), 100_000, max(f32)
		rest := 0.0
		for _ in 0 ..< 3 { engine.step(1.0 / 60, &rest); picture() }
		testing.expect(t, strings.contains(what_it_said(), "'Fog' is not seen whole"))
	})
}
