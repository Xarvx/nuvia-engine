package tests

import "base:runtime"
import "core:sync"
import "core:testing"
import "../src/engine"
import ks "../src/kscript"

add3 :: proc(parent: ^engine.Node, kind: engine.Node_Kind, name: string, pos: engine.Vec3, size := engine.Vec3{1, 1, 1}, body := engine.Body_Mode.None) -> ^engine.Node {
	n := engine.node_new(kind, name)
	n.pos3, n.size3, n.body = pos, size, body
	engine.node_add_child(parent, n)
	return n
}

steps3 :: proc(count: int) { for _ in 0 ..< count { engine.physics3d_step(1.0 / 60) } }

near3 :: proc(a, b, eps: f32) -> bool { return abs(a - b) <= eps }

// Runs `body` in an empty world of its own.
@(private = "file")
with_world :: proc(t: ^testing.T, body: proc(t: ^testing.T, root: ^engine.Node)) {
	when !engine.JOLT { return } else {
		sync.guard(&engine_g_lock)
		old := engine.g
		context.allocator = runtime.default_allocator()
		engine.g = new(engine.Engine)
		defer { free(engine.g); engine.g = old }
		engine.g.root = engine.node_new(.Node3D)
		engine.g.root.in_tree = true
		body(t, engine.g.root)
		engine.g.root = engine.node_new(.Node3D)
		steps3(1)
	}
}

@(test)
layers_and_rays_3d :: proc(t: ^testing.T) {
	with_world(t, proc(t: ^testing.T, root: ^engine.Node) {
		add3(root, .Mesh3D, "Floor", {0, -0.5, 0}, {40, 1, 40}, .Static)
		solid := add3(root, .Mesh3D, "Solid", {0, 3, 0}, body = .Dynamic)
		ghost := add3(root, .Mesh3D, "Ghost", {5, 3, 0}, body = .Dynamic)
		ghost.mask = 0b10 // the floor is on layer 1
		steps3(120)
		testing.expectf(t, near3(solid.pos3.y, 0.5, 0.05), "lands on the floor: %v", solid.pos3.y)
		testing.expectf(t, ghost.pos3.y < -2, "falls through what is not in its mask: %v", ghost.pos3.y)
		solid.layer = 0b100
		pos, normal, n, ok := engine.physics3d_raycast({0, 5, 0}, {0, -5, 0})
		testing.expect(t, ok && n == solid)
		testing.expectf(t, near3(normal.y, 1, 1e-3), "normal of the top face: %v", normal)
		_, _, n, ok = engine.physics3d_raycast({0, 5, 0}, {0, -5, 0}, 0b1)
		testing.expect(t, ok && n.name == "Floor")
		solid.mask = 0 // changing the mask at rest must take effect
		steps3(60)
		testing.expectf(t, solid.pos3.y < -1, "drops once it no longer collides: %v", solid.pos3.y)
		_ = pos
	})
}

@(test)
speed_before_body_3d :: proc(t: ^testing.T) {
	with_world(t, proc(t: ^testing.T, root: ^engine.Node) {
		b := add3(root, .Mesh3D, "Ball", {0, 0, 0}, body = .Dynamic)
		b.gravity_scale = 0
		testing.expect(t, engine.node_set_prop(&b.native, "velocity", ks.Vec3{6, 0, 0})) // right after creating it
		steps3(30)
		testing.expectf(t, b.pos3.x > 2.5, "keeps the speed it was given: %v", b.pos3.x)
		b.mass = 3 // rebuilds the body
		steps3(1)
		testing.expectf(t, engine.physics3d_get_velocity(b).x > 4, "and keeps it when rebuilt: %v", engine.physics3d_get_velocity(b))

		s := add3(root, .Mesh3D, "Top", {0, 5, 0}, body = .Dynamic)
		s.gravity_scale = 0
		testing.expect(t, engine.node_set_prop(&s.native, "spin", ks.Vec3{0, 90, 0}))
		steps3(10)
		testing.expectf(t, s.rot3.y > 10 && s.rot3.y < 16, "10 steps at 90 degrees per second: %v", s.rot3)
		l := add3(root, .Mesh3D, "Locked", {0, 9, 0}, body = .Dynamic)
		l.lock_rotation = true
		testing.expect(t, engine.node_set_prop(&l.native, "spin", ks.Vec3{0, 90, 0}))
		steps3(10)
		testing.expectf(t, abs(l.rot3.y) < 0.01, "lock_rotation: %v", l.rot3)
	})
}

@(test)
walker_touches_3d :: proc(t: ^testing.T) {
	with_world(t, proc(t: ^testing.T, root: ^engine.Node) {
		floor := add3(root, .Mesh3D, "Floor", {0, -0.5, 0}, {40, 1, 40}, .Static)
		wall := add3(root, .Mesh3D, "Wall", {3, 1.5, 0}, {1, 3, 6}, .Static)
		ghost := add3(root, .Mesh3D, "Ghost", {1.5, 1.5, 0}, {0.2, 3, 6}, .Static)
		ghost.layer = 0b10
		hero := add3(root, .Walker3D, "Hero", {0, 0.2, 0})
		hero.mask = 0b1
		steps3(30)
		testing.expect(t, hero.on_floor && !hero.on_wall && !hero.on_ceiling)
		flicker := 0
		for _ in 0 ..< 60 { steps3(1); if len(hero.near) != 1 || hero.near[0] != floor { flicker += 1 } }
		testing.expect_value(t, flicker, 0) // standing still touches the floor, always
		for _ in 0 ..< 60 { hero.vel3.x = 5; steps3(1) }
		testing.expectf(t, hero.on_wall && near3(hero.pos3.x, 2.13, 0.05), "ignores the ghost, stops at the wall: x %v on_wall %v", hero.pos3.x, hero.on_wall)
		testing.expect(t, engine.node_in(hero.near[:], wall) && !engine.node_in(hero.near[:], ghost))
		add3(root, .Mesh3D, "Roof", {2, 2.3, 0}, {6, 0.4, 6}, .Static)
		hero.vel3 = {0, 8, 0}
		bumped := false
		for _ in 0 ..< 10 { steps3(1); bumped |= hero.on_ceiling }
		testing.expect(t, bumped)
	})
}

@(test)
joints_3d :: proc(t: ^testing.T) {
	with_world(t, proc(t: ^testing.T, root: ^engine.Node) {
		tie :: proc(root: ^engine.Node, kind, a: string, pos: engine.Vec3, b := "") -> ^engine.Node {
			j := add3(root, .Joint3D, "J", pos)
			engine.node_set(j, "type", kind); engine.node_set(j, "a", a); engine.node_set(j, "b", b)
			return j
		}
		// hinge: a door pushed open stops at its limit
		door := add3(root, .Mesh3D, "Door", {0.5, 1, 0}, {1, 2, 0.1}, .Dynamic)
		pin := tie(root, "pin", "../Door", {0, 1, 0})
		pin.joint.limit = {-45, 45}
		// rope and spring from the world
		bob := add3(root, .Mesh3D, "Bob", {10, 4, 0}, {0.4, 0.4, 0.4}, .Dynamic)
		rope := tie(root, "rope", "../Bob", {10, 5, 0}); rope.joint.length = 2
		// slider driven by its motor up to the limit
		lift := add3(root, .Mesh3D, "Lift", {20, 0, 0}, {2, 0.2, 2}, .Dynamic)
		rail := tie(root, "slider", "../Lift", {20, 0, 0})
		rail.rot3 = {0, 0, 90} // its x axis points up
		rail.joint.limit, rail.joint.motor_speed = {0, 3}, 2
		// ball: hangs from another body, and the two do not collide with each other
		hook := add3(root, .Mesh3D, "Hook", {30, 5, 0}, body = .Static)
		lamp := add3(root, .Mesh3D, "Lamp", {30.6, 4.4, 0}, body = .Dynamic)
		tie(root, "ball", "../Lamp", {30, 5, 0}, "../Hook")
		// weld + a joint that breaks
		glued := add3(root, .Mesh3D, "Glued", {40, 5, 0}, body = .Dynamic)
		weld := tie(root, "weld", "../Glued", {40, 5, 0})
		heavy := add3(root, .Mesh3D, "Heavy", {50, 5, 0}, body = .Dynamic)
		heavy.mass = 5
		weak := tie(root, "weld", "../Heavy", {50, 5, 0}); weak.joint.break_force = 30

		steps3(1)
		testing.expect(t, engine.joint3d_active(pin) && engine.joint3d_active(rope) && engine.joint3d_active(rail) && engine.joint3d_active(weld))
		engine.physics3d_push(door, {0, 0, -8})
		widest: f32
		for _ in 0 ..< 180 { steps3(1); widest = max(widest, engine.joint3d_angle(pin)) }
		testing.expectf(t, widest > 44 && widest < 55, "opens up to its limit: %v", widest)
		testing.expectf(t, near3(engine.vlen(door.pos3 - {0, 1, 0}), 0.5, 0.02) && near3(door.pos3.y, 1, 0.02), "still on its hinge: %v", door.pos3)
		testing.expectf(t, near3(engine.joint3d_stretch(rope), 2, 0.03) && near3(bob.pos3.y, 3, 0.05), "rope %v at %v", engine.joint3d_stretch(rope), bob.pos3)
		testing.expectf(t, near3(engine.joint3d_force(rope), 9.81, 0.5), "1 kg pulls with its weight: %v", engine.joint3d_force(rope))
		testing.expectf(t, near3(lift.pos3.y, 3, 0.05) && near3(engine.joint3d_offset(rail), 3, 0.05), "lift %v", lift.pos3)
		testing.expectf(t, near3(engine.vlen(lamp.pos3 - hook.pos3), 0.849, 0.03) && lamp.pos3.y < 4.6, "lamp %v", lamp.pos3)
		testing.expectf(t, near3(glued.pos3.y, 5, 0.02), "weld %v", glued.pos3)
		testing.expectf(t, weak.joint_broken && heavy.pos3.y < 4, "30 N cannot hold 5 kg: %v", heavy.pos3)
		_, problem := engine.node_set(pin, "type", "wheel")
		testing.expect(t, problem != "" && pin.joint.type == .Pin) // only in 2D

		engine.node_queue_free(door) // a body that goes away takes its joint with it
		steps3(2)
		testing.expect(t, !engine.joint3d_active(pin))
	})
}

@(test)
platforms_carry_walkers_3d :: proc(t: ^testing.T) {
	with_world(t, proc(t: ^testing.T, root: ^engine.Node) {
		raft := add3(root, .Mesh3D, "Raft", {0, -0.25, 0}, {4, 0.5, 4}, .Kinematic)
		hero := add3(root, .Walker3D, "Hero", {1, 0.1, 0})
		steps3(30)
		testing.expect(t, hero.on_floor && near3(hero.pos3.x, 1, 0.01))
		off := 0
		for i in 0 ..< 120 { raft.pos3 += {2.0 / 60, i < 60 ? 1.0 / 60 : -1.0 / 60, 0}; steps3(1); if !hero.on_floor { off += 1 } }
		testing.expectf(t, near3(hero.pos3.x - raft.pos3.x, 1, 0.08) && near3(hero.pos3.y, 0, 0.06) && off == 0, "goes with it: hero %v raft %v, %v steps in the air", hero.pos3, raft.pos3, off)
		// a jump lands on the same place
		hero.vel3.y = 7
		up := f32(0)
		for _ in 0 ..< 60 { raft.pos3.x += 2.0 / 60; steps3(1); up = max(up, hero.pos3.y) }
		testing.expectf(t, up > 0.8 && hero.on_floor && near3(hero.pos3.x - raft.pos3.x, 1, 0.12), "up %v, hero %v raft %v", up, hero.pos3, raft.pos3)
		// walking on it adds up
		from := hero.pos3.x - raft.pos3.x
		for _ in 0 ..< 30 { hero.vel3.x = -2; raft.pos3.x += 2.0 / 60; steps3(1) }
		testing.expectf(t, near3(hero.pos3.x - raft.pos3.x, from - 1, 0.1), "%v from %v", hero.pos3.x - raft.pos3.x, from)
		// a merry-go-round
		hero.vel3.x = 0
		for _ in 0 ..< 30 { steps3(1) }
		raft.pos3 = {0, -0.25, 0}; hero.pos3 = {1.5, 0.05, 0}
		for _ in 0 ..< 20 { steps3(1) }
		for _ in 0 ..< 60 { raft.rot3.y += 1.5; steps3(1) }
		testing.expectf(t, near3(hero.pos3.x, 0, 0.15) && near3(hero.pos3.z, -1.5, 0.15), "a quarter turn: %v", hero.pos3)
	})
}
