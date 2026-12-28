package tests

import "base:runtime"
import "core:math"
import "core:sync"
import "core:testing"
import "../src/engine"

@(private = "file")
add :: proc(parent: ^engine.Node, kind: engine.Node_Kind, pos: engine.Vec2, size: engine.Vec2 = {32, 32}, body: engine.Body_Mode = .None) -> ^engine.Node {
	n := engine.node_new(kind)
	n.position, n.size, n.body = pos, size, body
	engine.node_add_child(parent, n)
	return n
}

@(private = "file")
steps :: proc(count: int) { for _ in 0 ..< count { engine.physics2d_step(1.0 / 60) } }

// One world at a time: Physics2D is a singleton, like in a game.
@(test)
walkers_zones_and_polygons :: proc(t: ^testing.T) {
	sync.guard(&engine_g_lock)
	old := engine.g
	context.allocator = runtime.default_allocator() // the world outlives the test: not the test's own allocator
	engine.g = new(engine.Engine)
	defer { free(engine.g); engine.g = old }
	defer { engine.g.root = engine.node_new(.Node2D); steps(1) } // empties the world
	root := engine.node_new(.Node2D)
	engine.g.root = root
	root.in_tree = true

	_ = add(root, .Shape2D, {0, 100}, {2000, 40}, .Static) // its top is at y = 80
	_ = add(root, .Shape2D, {300, 40}, {40, 100}, .Static) // a wall, its left side at x = 280
	gentle := add(root, .Shape2D, {-300, 80}, body = .Static) // a ramp of 27 degrees going down to the left
	gentle.outline = .Polygon
	append(&gentle.points, engine.Vec2{0, 0}, engine.Vec2{200, 0}, engine.Vec2{200, -100})
	steep := add(root, .Shape2D, {600, 80}, body = .Static) // 63 degrees: more than max_slope
	steep.outline = .Polygon
	append(&steep.points, engine.Vec2{0, 0}, engine.Vec2{100, 0}, engine.Vec2{100, -200})

	hero := add(root, .Walker2D, {0, 0})
	zone := add(root, .Zone2D, {150, 60}, {40, 40})
	rock := add(root, .Shape2D, {800, 0}, body = .Dynamic)
	rock.outline = .Polygon
	append(&rock.points, engine.Vec2{-20, 0}, engine.Vec2{0, -20}, engine.Vec2{20, 0}, engine.Vec2{0, 20})
	ghost := add(root, .Shape2D, {150, 60}, {10, 10}, .Static)
	ghost.layer = 4 // out of the way of the hero
	hero.mask = 1

	steps(60) // falls and stands on its feet
	testing.expect(t, hero.on_floor)
	testing.expectf(t, abs(hero.position.y - 80) < 1.5, "feet at %v", hero.position.y)
	testing.expectf(t, rock.position.y > 40 && rock.position.y < 75, "rock at %v", rock.position)

	hero.velocity.x = 200
	entered := false
	for _ in 0 ..< 120 { steps(1); entered |= len(engine.zone2d_inside(zone)) == 1 }
	testing.expect(t, entered) // the static body in the zone never counts: only the hero
	testing.expectf(t, hero.on_wall && abs(hero.position.x - (280 - hero.radius)) < 1.5, "at the wall: %v", hero.position)
	testing.expect_value(t, len(engine.zone2d_inside(zone)), 0)

	hero.position, hero.velocity = {-320, 78}, {}
	steps(5)
	hero.velocity.x = 120
	steps(80)
	testing.expectf(t, hero.position.y < 30 && hero.on_floor, "up the ramp: %v", hero.position)
	hero.velocity.x = -120
	for _ in 0 ..< 40 { steps(1); testing.expect(t, hero.on_floor) } // glued on the way down

	hero.position, hero.velocity = {560, 78}, {}
	steps(5)
	for _ in 0 ..< 90 { hero.velocity.x = 200; steps(1) }
	testing.expectf(t, hero.position.y > 72 && hero.position.x < 640, "too steep to climb: %v", hero.position)

	hero.gravity = 0 // seen from above: free in both axes
	hero.position, hero.velocity = {-600, -100}, {}
	steps(30)
	testing.expectf(t, abs(hero.position.y + 100) < 0.01, "floats: %v", hero.position)
	hero.velocity = {60, 60}
	steps(60)
	testing.expectf(t, math.abs(hero.position.x + 540) < 0.5 && abs(hero.position.y + 40) < 0.5, "moves freely: %v", hero.position)
}

// Angles are degrees everywhere a game sees them, and a mirrored node keeps its rotation.
@(test)
angles_2d_are_degrees :: proc(t: ^testing.T) {
	sync.guard(&engine_g_lock)
	old := engine.g
	context.allocator = runtime.default_allocator()
	engine.g = new(engine.Engine)
	defer { free(engine.g); engine.g = old }
	defer { engine.g.root = engine.node_new(.Node2D); steps(1) }
	root := engine.node_new(.Node2D)
	engine.g.root = root
	root.in_tree = true

	tm := engine.node_global_transform(add(root, .Node2D, {}))
	testing.expect_value(t, tm.x, engine.Vec2{1, 0})
	turned := add(root, .Node2D, {})
	turned.rotation = 90
	x := engine.node_global_transform(turned).x
	testing.expectf(t, abs(x.x) < 1e-5 && abs(x.y - 1) < 1e-5, "x axis after 90 degrees: %v", x)

	hero := add(root, .Walker2D, {500, 0})
	hero.scale.x, hero.rotation = -1, 10 // looking the other way
	free_box := add(root, .Shape2D, {0, 0}, body = .Dynamic)
	free_box.scale.x, free_box.rotation, free_box.gravity_scale = -1, 30, 0
	wheel := add(root, .Shape2D, {200, 0}, body = .Dynamic)
	wheel.gravity_scale = 0
	steps(1)
	testing.expect(t, engine.node_set_prop(&wheel.native, "spin", f64(90)))
	steps(30)
	testing.expect_value(t, hero.rotation, 10)
	testing.expectf(t, abs(free_box.rotation - 30) < 0.001, "mirrored box at %v", free_box.rotation)
	testing.expectf(t, abs(wheel.rotation - 45) < 1, "half a second at 90 degrees per second: %v", wheel.rotation)
}

@(test)
platforms_carry_walkers_2d :: proc(t: ^testing.T) {
	sync.guard(&engine_g_lock)
	old := engine.g
	context.allocator = runtime.default_allocator()
	engine.g = new(engine.Engine)
	defer { free(engine.g); engine.g = old }
	defer { engine.g.root = engine.node_new(.Node2D); steps(1) }
	root := engine.node_new(.Node2D)
	engine.g.root = root
	root.in_tree = true
	raft := add(root, .Shape2D, {0, 100}, {200, 20}, .Kinematic)
	hero := add(root, .Walker2D, {40, 60})
	steps(60)
	testing.expect(t, hero.on_floor && abs(hero.position.x - 40) < 0.5)
	off := 0
	for i in 0 ..< 120 { raft.position += {2, i < 60 ? -1 : 1}; steps(1); if !hero.on_floor { off += 1 } }
	testing.expectf(t, abs(hero.position.x - raft.position.x - 40) < 5 && abs(hero.position.y - (raft.position.y - 10)) < 4 && off <= 2, "goes with it: hero %v raft %v, %v steps in the air", hero.position, raft.position, off)
	hero.velocity.y = -300
	up := f32(0)
	for _ in 0 ..< 90 { raft.position.x += 2; steps(1); up = max(up, 90 - hero.position.y) }
	testing.expectf(t, up > 30 && hero.on_floor && abs(hero.position.x - raft.position.x - 40) < 8, "up %v hero %v raft %v", up, hero.position, raft.position)
}
