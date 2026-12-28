package tests

import "base:runtime"
import "core:math"
import "core:strings"
import "core:sync"
import "core:testing"
import "../src/engine"

W :: 160
H :: 120

// A camera above a white floor looking straight down: 160 x 120 pixels, the middle one is the origin.
@(private = "file")
light_of :: proc(px: []u32, x, y: int) -> int { c := px[y * W + x]; return int(c >> 16 & 255) + int(c >> 8 & 255) + int(c & 255) }

@(test)
lamps_and_shadows_3d :: proc(t: ^testing.T) {
	sync.guard(&engine_g_lock)
	old := engine.g
	context.allocator = runtime.default_allocator() // the renderer keeps its buffers
	engine.g = new(engine.Engine)
	defer { free(engine.g); engine.g = old }
	root := engine.node_new(.Node3D)
	engine.g.root = root
	add :: proc(parent: ^engine.Node, kind: engine.Node_Kind, pos: engine.Vec3) -> ^engine.Node {
		n := engine.node_new(kind)
		n.pos3 = pos
		engine.node_add_child(parent, n)
		return n
	}
	cam := add(root, .Camera3D, {0, 10, 0})
	cam.rot3 = {-90, 0, 0}
	sky := add(root, .Sky3D, {})
	sky.fog, sky.energy = 0, 0.2
	sun := add(root, .Sun3D, {})
	sun.rot3 = {-45, 90, 0} // from the right (+x) at 45 degrees: shadows go to the left
	floor := add(root, .Mesh3D, {})
	floor.shape, floor.size3, floor.color = .Plane, {40, 1, 40}, {0.5, 0.5, 0.5, 1}
	box := add(root, .Mesh3D, {0, 2, 0}) // its shadow falls on x = -2

	at :: proc(x: f32) -> int { return W / 2 + int(math.floor(x / 10 / 0.7002 * H / 2)) } // column of a floor point; the ones of x and -x are as far from the middle
	px := engine.render_to_pixels(cam, W, H)
	lit, dark := light_of(px, at(2), H / 2), light_of(px, at(-2), H / 2)
	testing.expectf(t, f32(dark) < f32(lit) * 0.75, "the box shades the floor: %v against %v", dark, lit)
	testing.expect_value(t, light_of(px, at(-4), H / 2), lit)
	sun.shadow = 0
	px = engine.render_to_pixels(cam, W, H)
	testing.expect_value(t, light_of(px, at(-2), H / 2), lit) // shadow = 0 turns them off
	sun.shadow, sun.shadow_range = 0.6, 5 // the floor is 10 away
	px = engine.render_to_pixels(cam, W, H)
	testing.expect_value(t, light_of(px, at(-2), H / 2), lit)

	sun.visible = false
	px = engine.render_to_pixels(cam, W, H)
	testing.expect(t, light_of(px, at(2), H / 2) < lit / 2) // a hidden sun gives no light
	sun.visible = true
	testing.expect(t, engine.find_camera3d() == cam)
	cam.visible = false
	testing.expect(t, engine.find_camera3d() == nil)
	cam.visible = true

	// a lamp lights what is near it, in its colour, and nothing past its range
	sun.energy, box.visible = 0, false
	px = engine.render_to_pixels(cam, W, H)
	night := light_of(px, W / 2, H / 2)
	floor.glow = 0.5
	px = engine.render_to_pixels(cam, W, H)
	testing.expect(t, abs(light_of(px, W / 2, H / 2) - night - 3 * 64) <= 6) // light of its own, tinted by its colour
	floor.glow = 0
	lamp := add(root, .Lamp3D, {2, 1, 0})
	lamp.color, lamp.radius = {1, 0, 0, 1}, 3
	px = engine.render_to_pixels(cam, W, H)
	c := px[H / 2 * W + at(2)]
	testing.expectf(t, light_of(px, at(2), H / 2) > night + 60 && (c >> 16 & 255) > (c >> 8 & 255) + 60, "red light under the lamp: %x", c)
	testing.expect_value(t, light_of(px, at(-3), H / 2), night)
	lamp.energy = 0
	px = engine.render_to_pixels(cam, W, H)
	testing.expect_value(t, light_of(px, at(2), H / 2), night)

	// more lamps than a mesh can take: the strongest win
	for i in 0 ..< 12 { l := add(root, .Lamp3D, {f32(i), 1, 0}); l.energy = 0.1 }
	lamp.energy = 1
	px = engine.render_to_pixels(cam, W, H)
	testing.expect(t, light_of(px, at(2), H / 2) > night + 60)

	// the shadows of a lamp: a box between it and the floor, in the six directions of its map
	for c in root.children { if c.kind == .Lamp3D { c.energy = 0 } }
	lamp.energy, lamp.pos3, lamp.color, lamp.radius = 1, {0, 3, 0}, {1, 1, 1, 1}, 8
	box.visible, box.pos3, box.size3 = true, {1.5, 1.5, 0}, {0.6, 0.6, 0.6} // its shadow falls on x = 3
	px = engine.render_to_pixels(cam, W, H)
	open_, other := light_of(px, at(3), H / 2), light_of(px, at(-3), H / 2)
	testing.expectf(t, abs(open_ - other) <= 3, "shadow = 0 goes through: %v %v", open_, other)
	testing.expect(t, engine.node_set_prop(&lamp.native, "shadow", 1.0) && !engine.node_set_prop(&lamp.native, "shadow", 2.0))
	px = engine.render_to_pixels(cam, W, H)
	testing.expectf(t, light_of(px, at(3), H / 2) <= night + 6, "dark behind the box: %v, night %v", light_of(px, at(3), H / 2), night)
	testing.expectf(t, abs(light_of(px, at(-3), H / 2) - other) <= 8, "the other side stays: %v %v", light_of(px, at(-3), H / 2), other)
	box.visible = false
	px = engine.render_to_pixels(cam, W, H)
	for x in -5 ..= 5 { testing.expectf(t, light_of(px, at(f32(x)), H / 2) >= light_of(px, at(f32(x) < 0 ? -5 : 5), H / 2), "nothing shades itself at %v", x) }
	flat := light_of(px, at(3), H / 2)
	testing.expectf(t, abs(flat - other) <= 8, "the floor does not shade itself: %v %v", flat, other)
	// a globe around the lamp does not cover it; a plane that looks at it does
	box.visible, box.shape, box.pos3 = true, .Sphere, lamp.pos3
	cam.pos3 = {0, 2.5, 0} // under the globe
	px = engine.render_to_pixels(cam, W, H)
	inside := light_of(px, W / 2, H / 2)
	testing.expectf(t, inside > night + 100, "a globe lets its light out: %v", inside)
	box.shape, box.pos3, box.size3, box.rot3 = .Plane, {0, 2.7, 0}, {2, 1, 2}, {}
	px = engine.render_to_pixels(cam, W, H)
	testing.expectf(t, light_of(px, W / 2, H / 2) <= night + 6, "a plane is a wall: %v", light_of(px, W / 2, H / 2))
	cam.pos3, box.visible, box.shape = {0, 10, 0}, false, .Box

	// more shadows than maps: each map goes to one lamp, the strongest first
	scene := engine.Render_Scene{camera = {world = engine.node_global_matrix3(cam), fov = 70, near = 0.1, far = 100}, lamps = make([dynamic]engine.Render_Lamp, context.temp_allocator)}
	for i in 0 ..< 7 { append(&scene.lamps, engine.Render_Lamp{pos = {f32(i) - 3, 1, 0}, color = f32(i + 1), reach = 4, shadow = i == 6 ? 0 : 1, slot = -1}) }
	append(&scene.lamps, engine.Render_Lamp{pos = {0, 30, 0}, color = 50, reach = 4, shadow = 1, slot = -1}) // behind the camera
	testing.expect_value(t, engine.choose_shadow_lamps(&scene, 1), engine.MAX_SHADOW_LAMPS)
	for l, i in scene.lamps { testing.expectf(t, (l.slot >= 0) == (i >= 2 && i <= 5), "lamp %v has map %v", i, l.slot) }
	testing.expect(t, scene.lamps[5].slot == 0 && scene.lamps[5].shadow == 1)

	// what the editor writes
	testing.expect(t, strings.contains(engine.scene_to_string(lamp), "shadow = 1"))
	sun.shadow = 0.25
	lamp.radius = 3
	text := engine.scene_to_string(root)
	testing.expect(t, strings.contains(text, "shadow = 0.25") && strings.contains(text, "shadow_range = 5") && strings.contains(text, "range = 3"))
}
