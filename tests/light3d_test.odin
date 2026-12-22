package tests

import "base:runtime"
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

	at :: proc(x: f32) -> int { return W / 2 + int(x / 10 / 0.7002 * H / 2) } // column of a floor point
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

	// a lamp lights what is near it, in its colour, and nothing past its range
	sun.energy, box.visible = 0, false
	px = engine.render_to_pixels(cam, W, H)
	night := light_of(px, W / 2, H / 2)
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

	// what the editor writes
	sun.shadow = 0.25
	text := engine.scene_to_string(root)
	testing.expect(t, strings.contains(text, "shadow = 0.25") && strings.contains(text, "shadow_range = 5") && strings.contains(text, "range = 3"))
}
