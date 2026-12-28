package tests

import "core:math"
import "core:testing"
import "../src/engine"
import ks "../src/kscript"

// Physics3D as a game sees it: the same as touch_test.odin asks of the 2D one, and that what is seen is what is solid.

@(private = "file")
global :: proc(main: ^engine.Node, path: string) -> engine.Vec3 { return engine.mat_col(engine.node_global_matrix3(engine.node_get(main, path)), 3) }

@(private = "file")
close :: proc(a, b: engine.Vec3, eps: f32) -> bool { return engine.vlen(a - b) <= eps }

// Everything is in its place when a script hears that something touched: what it does then stays done.
@(test)
scripts_have_the_last_word_3d :: proc(t: ^testing.T) {
	if !engine.PHYSICS3D_AVAILABLE { return }
	with_game(t, proc(t: ^testing.T) {
		main := play(t, `[Node3D] Main
    script = "main.ks"
    [Mesh3D] Floor
        position = Vec3(0, -0.5, 0)
        size = Vec3(60, 1, 10)
        body = "static"
    [Mesh3D] Back
        position = Vec3(-10, 2, 0)
        body = "dynamic"
    [Mesh3D] Pushed
        position = Vec3(0, 0.5, 0)
        body = "dynamic"
        friction = 0
    [Mesh3D] Block
        position = Vec3(20, 1, 0)
        size = Vec3(2, 2, 2)
        body = "static"
`, `
func _ready():
    var hit = Physics3D.raycast(Vec3(-5, 5, 0), Vec3(-5, -5, 0))
    print("ready", hit.node.name, round(hit.position.y), round(hit.normal.y))
    # nothing long, from the inside, and out of the inside
    print(Physics3D.raycast(Vec3(-5, 5, 0), Vec3(-5, 5, 0)), Physics3D.raycast(Vec3(20, 1, 0), Vec3(20, 1.5, 0)), Physics3D.raycast(Vec3(20, 1, 0), Vec3(20, 9, 0)))
    $Back.touched.connect(self.back)

func back(other):
    $Back.position = Vec3(-20, 30, 0)
    $Back.gravity_scale = 0

func push():
    $Pushed.position = Vec3(5, 0.5, 0)
    $Pushed.push(Vec3(2, 0, 0))

func add():
    var wall = Mesh3D.new()
    wall.name = "Wall"
    wall.body = "static"
    wall.position = Vec3(-20, 5, 0)
    add_child(wall)
    print(Physics3D.raycast(Vec3(-25, 5, 0), Vec3(-15, 5, 0)).node.name)
    wall.layer = 4
    print(Physics3D.raycast(Vec3(-25, 5, 0), Vec3(-15, 5, 0), 1))
`)
		if !testing.expect(t, main != nil) { return }
		said(t, "ready Floor 0 1\nnull null null")
		back, pushed := engine.node_get(main, "Back"), engine.node_get(main, "Pushed")
		frames(120)
		testing.expectf(t, back.pos3 == {-20, 30, 0}, "it was put back at %v", back.pos3)
		call(main, "push")
		frames(30)
		testing.expectf(t, close(pushed.pos3, {5.95, 0.5, 0}, 0.06), "half a second at 2: %v", pushed.pos3)
		call(main, "add")
		said(t, "Wall\nnull")
	})
}

// A body lives in the world. What is solid and still goes with what it is in.
@(test)
bodies_inside_other_nodes_3d :: proc(t: ^testing.T) {
	if !engine.PHYSICS3D_AVAILABLE { return }
	with_game(t, proc(t: ^testing.T) {
		main := play(t, `[Node3D] Main
    script = "main.ks"
    [Node3D] Raft
        position = Vec3(1, 0, 1)
        rotation = Vec3(0, 30, 0)
        [Mesh3D] Deck
            position = Vec3(0, 0, 5)
            size = Vec3(4, 1, 2)
            body = "static"
        [Mesh3D] Loose
            position = Vec3(0, 10, 0)
            body = "dynamic"
            gravity_scale = 0
    [Mesh3D] Floor
        position = Vec3(100, -0.5, 0)
        size = Vec3(20, 1, 20)
        body = "static"
    [Node3D] Slow
        position = Vec3(100, 0, 0)
        [Mesh3D] Asleep
            position = Vec3(0, 0.5, 0)
            body = "dynamic"
    [Mesh3D] Outer
        position = Vec3(0, 50, 0)
        body = "dynamic"
        gravity_scale = 0
        [Mesh3D] Inner
            position = Vec3(5, 0, 0)
            body = "dynamic"
            gravity_scale = 0
    [Node3D] Odd
        position = Vec3(0, 80, 0)
        rotation = Vec3(20, 40, 60)
        scale = Vec3(-1, 2, 0.5)
        [Node3D] Odder
            rotation = Vec3(-50, 10, 30)
            scale = Vec3(3, 1, -1)
            [Mesh3D] Still
                position = Vec3(1, 2, 3)
                rotation = Vec3(35, -70, 15)
                body = "dynamic"
                gravity_scale = 0
`, `
var moving = false
func go():
    $Raft.position += Vec3(20, 0, 0)
    $Raft.rotation = Vec3(0, 120, 0)
    $Outer.velocity = Vec3(1, 0, 0)
    moving = true

func _physics_process(delta):
    if moving: $Slow.position.x += 0.01

func look():
    var hit = Physics3D.raycast($Raft.position + Vec3(4.3, 5, -2.5), $Raft.position + Vec3(4.3, -5, -2.5))
    print(hit.node.name if hit != null else "nothing")
`)
		if !testing.expect(t, main != nil) { return }
		still := engine.node_get(main, "Odd/Odder/Still")
		frames(200)
		testing.expectf(t, close(still.pos3, {1, 2, 3}, 1e-3) && close(still.rot3, {35, -70, 15}, 1e-2), "what nobody moves stays: %v %v", still.pos3, still.rot3)
		loose, asleep := global(main, "Raft/Loose"), global(main, "Slow/Asleep")
		call(main, "go")
		frames(60)
		testing.expectf(t, close(global(main, "Raft/Loose"), loose, 1e-3), "a loose body does not go with it: %v, %v", loose, global(main, "Raft/Loose"))
		testing.expectf(t, close(global(main, "Slow/Asleep"), asleep, 1e-3), "nor when it sleeps: %v, %v", asleep, global(main, "Slow/Asleep"))
		call(main, "look")
		said(t, "Deck")
		testing.expectf(t, abs(global(main, "Outer").x - 0.9) < 0.1 && close(global(main, "Outer/Inner"), {5, 50, 0}, 1e-3), "each one goes on its own: %v %v", global(main, "Outer"), global(main, "Outer/Inner"))
	})
}

// Changing a body does not begin it again: it goes on with its speed.
@(test)
bodies_change_on_the_way_3d :: proc(t: ^testing.T) {
	if !engine.PHYSICS3D_AVAILABLE { return }
	with_game(t, proc(t: ^testing.T) {
		main := play(t, `[Node3D] Main
    script = "main.ks"
    [Mesh3D] A
        body = "dynamic"
        gravity_scale = 0
        velocity = Vec3(2, 0, 0)
        spin = Vec3(0, 90, 0)
    [Mesh3D] Far
        position = Vec3(0, 20, 0)
        size = Vec3(6, 1, 6)
        body = "kinematic"
    [Mesh3D] Box
        position = Vec3(0, 21, 0)
        body = "dynamic"
    [Mesh3D] InTheWay
        position = Vec3(50, 20, 0)
        body = "dynamic"
        gravity_scale = 0
    [Mesh3D] Light
        position = Vec3(-50, 0, 0)
        body = "dynamic"
        gravity_scale = 0
        mass = 2
    [Mesh3D] Crate
        script = "ear.ks"
        position = Vec3(200, 0.5, 0)
        body = "dynamic"
    [Mesh3D] Floor
        position = Vec3(200, -0.5, 0)
        size = Vec3(10, 1, 10)
        body = "static"
`, `
func change():
    $A.mass = 5
    $A.friction = 0.1
    $A.size = Vec3(2, 1, 1)
    $A.shape = "sphere"
    $A.layer = 3

func still(): $A.body = "static"
func again():
    $A.velocity = Vec3(0, 0, 2)
    $A.body = "dynamic"

func out(): remove_child($Light)
func push():
    $Light.push(Vec3(2, 0, 0))
    $Light.size = Vec3(5, 5, 5)

func jump(): $Far.position.x += 100
func freeze(): $Crate.body = "static"
func loose(): $Crate.body = "dynamic"
func no_floor(): $Floor.body = "none"
`)
		if !testing.expect(t, main != nil) { return }
		// how far something gets that begins at 1: the air takes a fifth of its speed each second
		far :: proc(seconds: f32) -> f32 { return seconds - 0.1 * seconds * seconds }
		a, light, box, way := engine.node_get(main, "A"), engine.node_get(main, "Light"), engine.node_get(main, "Box"), engine.node_get(main, "InTheWay")
		frames(60)
		testing.expectf(t, abs(a.pos3.x - 2 * far(1)) < 0.05, "%v", a.pos3)
		call(main, "change")
		spin := engine.physics3d_get_spin(a).y
		frames(1)
		testing.expectf(t, engine.physics3d_get_velocity(a).x > 1.5 && engine.physics3d_get_spin(a).y > spin * 0.9, "it lost its speed: %v %v", engine.physics3d_get_velocity(a), engine.physics3d_get_spin(a))
		call(main, "still")
		at := a.pos3
		frames(10)
		testing.expectf(t, a.pos3 == at, "%v", a.pos3)
		call(main, "again") // the speed that it had been given meanwhile
		frames(30)
		testing.expectf(t, close(a.pos3, at + {0, 0, 2 * far(0.5)}, 0.05), "%v", a.pos3)

		call(main, "push") // 2 / 2 = 1 unit per second, whatever its size
		frames(60)
		testing.expectf(t, abs(light.pos3.x + 50 - far(1)) < 0.05, "%v", light.pos3)
		x := light.pos3.x
		call(main, "out")
		frames(20)
		engine.node_add_child(main, light) // it goes on
		frames(30)
		testing.expectf(t, light.pos3.x - x > 0.3, "%v from %v", light.pos3, x)

		_ = what_it_said()
		call(main, "jump") // a script puts it somewhere else: it takes nobody there, nor sweeps the way
		frames(3)
		testing.expectf(t, abs(box.pos3.x) < 0.01 && way.pos3 == {50, 20, 0}, "thrown: %v %v", box.pos3, way.pos3)

		frames(100)
		_ = what_it_said()
		call(main, "freeze") // two that do not move are not touching
		frames(3)
		said(t, "-Crate Floor")
		call(main, "loose")
		frames(3)
		said(t, "+Crate Floor")
		call(main, "no_floor")
		frames(30)
		said(t, "-Crate Floor")
		testing.expect(t, engine.node_get(main, "Crate").pos3.y < 0.2)
	})
}

// The same game does the same.
@(test)
the_same_twice_3d :: proc(t: ^testing.T) {
	if !engine.PHYSICS3D_AVAILABLE { return }
	with_game(t, proc(t: ^testing.T) {
		SCRIPT :: `
func _ready():
    for i in 60:
        var b = Mesh3D.new()
        b.name = "B" + str(i)
        b.position = Vec3((i * 37) % 6 - 3, 2 + i * 0.8, (i * 13) % 5 - 2)
        b.size = Vec3(0.6 + (i % 9) * 0.05, 0.6, 0.6 + (i % 7) * 0.05)
        b.shape = ["box", "sphere", "cylinder", "cone"][i % 4]
        b.body = "dynamic"
        b.bounce = 0.3
        add_child(b)

var steps = 0
func _physics_process(delta):
    steps += 1
    if steps % 20 == 0:
        get_node("B" + str(steps / 20)).queue_free()
        $Arm.motor_speed = -$Arm.motor_speed
`
		SCENE :: `[Node3D] Main
    script = "main.ks"
    [Mesh3D] Floor
        position = Vec3(0, -0.5, 0)
        size = Vec3(30, 1, 30)
        body = "static"
    [Mesh3D] Bar
        position = Vec3(0, 1, 0)
        size = Vec3(4, 0.3, 0.3)
        body = "dynamic"
    [Joint3D] Arm
        position = Vec3(0, 1, 0)
        a = "../Bar"
        motor_speed = 120
    [Walker3D] Hero
        position = Vec3(4, 0, 0)
`
		run :: proc(t: ^testing.T) -> []engine.Vec3 {
			main := play(t, SCENE, SCRIPT)
			frames(300)
			out := make([]engine.Vec3, len(main.children) * 2, context.temp_allocator)
			for n, i in main.children { out[i * 2], out[i * 2 + 1] = n.pos3, n.rot3 }
			return out
		}
		first, second := run(t), run(t)
		testing.expect_value(t, len(first), len(second))
		for p, i in first { testing.expectf(t, p == second[i], "%v: %v and %v", i / 2, p, second[i]) }
	})
}

@(test)
joints_change_while_they_hold_3d :: proc(t: ^testing.T) {
	if !engine.PHYSICS3D_AVAILABLE { return }
	with_game(t, proc(t: ^testing.T) {
		main := play(t, `[Node3D] Main
    script = "main.ks"
    [Mesh3D] Door
        position = Vec3(0.5, 0, 0)
        size = Vec3(1, 2, 0.1)
        body = "dynamic"
        gravity_scale = 0
    [Joint3D] Hinge
        a = "../Door"
        limit = Vec2(-90, 90)
        motor_speed = 60
    [Mesh3D] Lift
        position = Vec3(10, 0, 0)
        size = Vec3(2, 0.2, 2)
        body = "dynamic"
    [Joint3D] Rail
        position = Vec3(10, 0, 0)
        rotation = Vec3(0, 0, 90)
        type = "slider"
        a = "../Lift"
        limit = Vec2(0, 3)
        motor_speed = 2
    [Mesh3D] Slow
        position = Vec3(20, 0, 0)
        body = "dynamic"
    [Joint3D] SlowRail
        position = Vec3(20, 0, 0)
        rotation = Vec3(0, 0, 90)
        type = "slider"
        a = "../Slow"
        motor_speed = 0.02
    [Mesh3D] Bob
        position = Vec3(30, -2, 0)
        size = Vec3(0.4, 0.4, 0.4)
        body = "dynamic"
    [Joint3D] Rope
        position = Vec3(30, 0, 0)
        type = "rope"
        a = "../Bob"
    [Mesh3D] Post
        position = Vec3(40, 0, 0)
        body = "static"
    [Mesh3D] Flag
        position = Vec3(40.7, 0, 0)
        body = "dynamic"
        gravity_scale = 0
    [Joint3D] Glue
        position = Vec3(40, 0, 0)
        type = "weld"
        a = "../Flag"
        b = "../Post"
`, `
func tighter(): $Hinge.limit = Vec2(-90, 45)
func down(): $Rail.motor_speed = -2
func longer(): $Rope.length = 3
func no_body(): $Door.body = "none"
func body(): $Door.body = "dynamic"
func bigger(): $Door.size = Vec3(1, 3, 0.2)
func free_door(): $Door.queue_free()
func wrong(): $Hinge.a = "../Dor"
func collide(): $Glue.collide = true
`)
		if !testing.expect(t, main != nil) { return }
		hinge, rail, rope := engine.node_get(main, "Hinge"), engine.node_get(main, "Rail"), engine.node_get(main, "Rope")
		frames(60)
		testing.expectf(t, abs(engine.joint3d_angle(hinge) - 60) < 1.5, "a second at 60 degrees: %v", engine.joint3d_angle(hinge))
		testing.expectf(t, abs(engine.joint3d_stretch(rope) - 2) < 0.02 && abs(engine.joint3d_force(rope) - 9.81) < 0.4, "rope %v pulls %v", engine.joint3d_stretch(rope), engine.joint3d_force(rope))
		call(main, "tighter")
		frames(60)
		testing.expectf(t, abs(engine.joint3d_angle(hinge) - 45) < 1.5, "the angle counts from where it began: %v", engine.joint3d_angle(hinge))
		call(main, "bigger") // it is tied again, in the same way
		frames(60)
		testing.expectf(t, abs(engine.joint3d_angle(hinge) - 45) < 1.5 && close(engine.node_get(main, "Door").pos3, {0.3536, 0, -0.3536}, 0.02), "%v %v", engine.joint3d_angle(hinge), engine.node_get(main, "Door").pos3)
		frames(60)
		testing.expectf(t, abs(engine.joint3d_offset(rail) - 3) < 0.03, "the lift is up: %v", engine.joint3d_offset(rail))
		slow, flag := engine.node_get(main, "Slow"), engine.node_get(main, "Flag")
		testing.expectf(t, abs(slow.pos3.y - 0.08) < 0.005, "four seconds at 0.02 per second: %v", slow.pos3)
		testing.expectf(t, close(flag.pos3, {40.7, 0, 0}, 0.01), "tied together they go through each other: %v", flag.pos3)
		call(main, "down")
		call(main, "longer")
		call(main, "collide")
		frames(100)
		testing.expectf(t, engine.joint3d_offset(rail) < 0.1, "the lift was sleeping: %v", engine.joint3d_offset(rail))
		testing.expectf(t, abs(engine.joint3d_stretch(rope) - 3) < 0.03, "a longer rope: %v", engine.joint3d_stretch(rope))
		testing.expectf(t, flag.pos3.x > 40.75, "now they push each other: %v", flag.pos3)

		call(main, "no_body")
		frames(5)
		testing.expect(t, !engine.joint3d_active(hinge))
		call(main, "body") // tied like the first time, and not like it is now
		frames(5)
		testing.expectf(t, engine.joint3d_active(hinge) && abs(engine.joint3d_angle(hinge) - 45) < 2, "tied again: %v", engine.joint3d_angle(hinge))
		call(main, "free_door")
		frames(5)
		testing.expect(t, !engine.joint3d_active(hinge))
		said(t, "") // one of the two is gone: it is not a mistake
		call(main, "wrong")
		frames(5)
		said(t, "Joint3D 'Hinge': `a` (\"../Dor\") is not a Physics3D body")
	})
}

// Each form, as wide, as slanted and as mirrored as it is drawn.
@(test)
forms_are_solid_where_they_are_seen_3d :: proc(t: ^testing.T) {
	if !engine.PHYSICS3D_AVAILABLE { return }
	with_game(t, proc(t: ^testing.T) {
		main := play(t, `[Node3D] Main
    script = "main.ks"
    [Mesh3D] Cone
        shape = "cone"
        size = Vec3(2, 2, 2)
        body = "static"
    [Mesh3D] FlatCone
        position = Vec3(10, 0, 0)
        shape = "cone"
        size = Vec3(4, 2, 1)
        body = "static"
    [Mesh3D] Egg
        position = Vec3(20, 0, 0)
        shape = "sphere"
        size = Vec3(4, 2, 2)
        body = "static"
    [Mesh3D] Tube
        position = Vec3(30, 0, 0)
        shape = "cylinder"
        size = Vec3(4, 2, 1)
        body = "static"
    [Node3D] Stretched
        position = Vec3(40, 0, 0)
        scale = Vec3(4, 1, 1)
        [Mesh3D] Slanted
            rotation = Vec3(0, 0, 45)
            body = "static"
    [Mesh3D] Ground
        position = Vec3(50, 0, 0)
        shape = "plane"
        size = Vec3(4, 1, 4)
        body = "static"
    [Mesh3D] UpsideDown
        position = Vec3(60, 0, 0)
        scale = Vec3(1, -1, 1)
        shape = "cone"
        size = Vec3(2, 2, 2)
        body = "static"
`, `
func top(x, z = 0.0):
    var hit = Physics3D.raycast(Vec3(x, 5, z), Vec3(x, -5, z))
    return "-" if hit == null else str(round(hit.position.y * 100) / 100.0)

func look():
    print("cone", top(0.001), top(0.5), top(0.9), top(1.05), top(0.75, 0.75))
    print("flat cone", top(11), top(11.9), top(10, 0.45), top(10, 0.55))
    print("egg", top(20.001), top(21), top(21.9), top(22.05), top(20, 0.9))
    print("tube", top(31.9), top(32.05), top(30, 0.45), top(30, 0.55), top(31.8, 0.4))
    print("slanted", top(40), top(41.4), top(42.7), top(42.95))
    print("ground", top(51.9), top(52.1))
    print("upside down", top(60), top(60.9), top(61.05))
`)
		if !testing.expect(t, main != nil) { return }
		frames(1)
		call(main, "look")
		// a stretched one is made of flat faces: it is 1 % away from what a perfect one would be
		said(t, `cone 1 0 -0.8 - -
flat cone 0 -0.9 -0.8 -
egg 1 0.85 0.31 - 0.38
tube 1 - 1 - -
slanted 0.71 0.36 0.03 -
ground 0 -
upside down 1 1 -`)
	})
}

// A motor stops at its limit without pushing against it, and turns round at once even if something was holding it.
@(test)
motors_do_not_gather_strength :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		main := play(t, `[Node] Main
    script = "main.ks"
    [Shape2D] Press
        size = Vec2(40, 10)
        body = "dynamic"
    [Shape2D] Ceiling
        position = Vec2(0, -50)
        size = Vec2(60, 10)
        body = "static"
    [Joint2D] PressRail
        rotation = -90
        type = "slider"
        a = "../Press"
        motor_speed = 60
    [Shape2D] Gate
        position = Vec2(320, 0)
        size = Vec2(40, 6)
        body = "dynamic"
    [Joint2D] GatePin
        position = Vec2(300, 0)
        a = "../Gate"
        limit = Vec2(0, 180)
        motor_speed = 120
    [Mesh3D] Press3D
        size = Vec3(1, 0.2, 1)
        body = "dynamic"
    [Mesh3D] Ceiling3D
        position = Vec3(0, 1, 0)
        size = Vec3(2, 0.2, 2)
        body = "static"
    [Joint3D] PressRail3D
        rotation = Vec3(0, 0, 90)
        type = "slider"
        a = "../Press3D"
        motor_speed = 1
    [Mesh3D] Gate3D
        position = Vec3(10.5, 0, 0)
        size = Vec3(1, 1, 0.1)
        body = "dynamic"
    [Joint3D] GatePin3D
        position = Vec3(10, 0, 0)
        a = "../Gate3D"
        limit = Vec2(0, 180)
        motor_speed = 120
`, `
func back():
    $PressRail.motor_speed = -60
    $PressRail3D.motor_speed = -1
`)
		if !testing.expect(t, main != nil) { return }
		press, press3 := engine.node_get(main, "PressRail"), engine.node_get(main, "PressRail3D")
		gate, gate3 := engine.node_get(main, "GatePin"), engine.node_get(main, "GatePin3D")
		for i in 0 ..< 180 {
			frames(1)
			if i < 95 { continue }
			angle, angle3 := engine.joint2d_angle(gate), engine.joint3d_angle(gate3)
			if !testing.expectf(t, abs(abs(angle) - 180) < 1.5, "2D: the gate goes round: %v after %v steps", angle, i) { break }
			if engine.PHYSICS3D_AVAILABLE && !testing.expectf(t, abs(abs(angle3) - 180) < 1.5, "3D: the gate goes round: %v after %v steps", angle3, i) { break }
		}
		testing.expectf(t, abs(engine.joint2d_offset(press) - 40) < 1.5, "2D: %v", engine.joint2d_offset(press))
		call(main, "back")
		frames(30)
		testing.expectf(t, abs(engine.joint2d_offset(press) - 10) < 3, "2D: half a second at 60: %v", engine.joint2d_offset(press))
		if engine.PHYSICS3D_AVAILABLE { testing.expectf(t, abs(engine.joint3d_offset(press3) - 0.3) < 0.04, "3D: half a second at 1: %v", engine.joint3d_offset(press3)) }
	})
}

@(test)
many_bodies_3d :: proc(t: ^testing.T) {
	if !engine.PHYSICS3D_AVAILABLE { return }
	with_game(t, proc(t: ^testing.T) {
		main := play(t, `[Node3D] Main
    script = "main.ks"
`, `
func _ready():
    for i in 6000:
        var b = Mesh3D.new()
        b.position = Vec3((i % 80) * 1.1, 0, (i / 80) * 1.1)
        b.body = "static"
        add_child(b)
    var last = Mesh3D.new()
    last.name = "Last"
    last.position = Vec3(79 * 1.1, 1, 74 * 1.1)
    last.body = "dynamic"
    add_child(last)
`)
		if !testing.expect(t, main != nil) { return }
		frames(30)
		said(t, "")
		testing.expectf(t, abs(engine.node_get(main, "Last").pos3.y - 1) < 0.05, "it rests on the last of 6000: %v", engine.node_get(main, "Last").pos3)
	})
}

// Nothing that a script writes breaks the world of the others.
@(test)
crazy_numbers_do_not_break_the_physics :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		main := play(t, `[Node] Main
    script = "main.ks"
    [Mesh3D] Floor
        position = Vec3(0, -0.5, 0)
        size = Vec3(40, 1, 40)
        body = "static"
    [Mesh3D] Crate
        position = Vec3(0, 3, 0)
        body = "dynamic"
    [Walker3D] Hero
        position = Vec3(5, 2, 0)
        mask = 1
    [Shape2D] Floor2D
        position = Vec2(0, 100)
        size = Vec2(1000, 20)
        body = "static"
    [Shape2D] Crate2D
        size = Vec2(20, 20)
        body = "dynamic"
    [Walker2D] Hero2D
        position = Vec2(100, 0)
        mask = 1
`, `
var solids = []
func _ready():
    var numbers = [0.0, 1e30, -1e30, 1e-30, 1e12]
    var shapes = ["box", "sphere", "cylinder", "cone", "plane"]
    for i in 25:
        for body in ["static", "dynamic", "kinematic"]:
            var n = Mesh3D.new()
            n.shape = shapes[i % 5]
            n.position = Vec3(-300 + i * 10, 200, 0)
            n.body = body
            n.layer = 2
            n.mask = 2
            add_child(n)
            solids.append(n)
            var f = Shape2D.new()
            f.shape = "circle" if i % 2 == 0 else "box"
            f.position = Vec2(-9000 + i * 100, -5000)
            f.body = body
            f.layer = 2
            f.mask = 2
            add_child(f)
            solids.append(f)
    for i in len(solids):
        var x = numbers[i / 6 % 5]
        var n = solids[i]
        n.mass = abs(x) + 1e-20
        n.gravity_scale = x
        match i % 7:
            0: n.position *= x
            1: n.size *= abs(x)
            2: n.scale *= x
            3: n.velocity = n.position * x
            4: n.push(n.position * x)
            5: n.rotation *= x
            6: n.friction = abs(x)
    var types = ["pin", "slider", "spring", "rope", "weld"]
    for i in 25:
        for k in 2:
            var x = numbers[i % 5]
            var joint = Joint3D.new() if k == 0 else Joint2D.new()
            joint.type = types[i / 5]
            joint.a = "../" + solids[i * 6 + 2 + k].name
            joint.limit = Vec2(-abs(x), abs(x))
            joint.hertz = abs(x)
            joint.damping = abs(x)
            joint.length = abs(x)
            joint.motor_speed = x
            joint.motor_force = abs(x)
            joint.position *= x
            add_child(joint)

func gravity():
    Physics2D.gravity = Vec2(1e30, -1e30)
    Physics3D.gravity = Vec3(1e30, -1e30, 1e30)
    print(Physics2D.raycast(Vec2(-1e30, 1e30), Vec2(1e30, -1e30), 4), Physics3D.raycast(Vec3(-1e30, 0, 0), Vec3(1e30, 1e30, 0), 4))

func gravity_back():
    Physics2D.gravity = Vec2(0, 980)
    Physics3D.gravity = Vec3(0, -9.81, 0)

func hero():
    $Hero.velocity = Vec3(1e30, 1e30, 1e30)
    $Hero2D.velocity = Vec2(1e30, 1e30)

func home():
    $Hero.velocity = Vec3(0, 0, 0)
    $Hero.position = Vec3(5, 2, 0)
    $Hero2D.velocity = Vec2(0, 0)
    $Hero2D.position = Vec2(100, 0)

func crates():
    $Crate.position = Vec3(0, 3, 0)
    $Crate.velocity = Vec3(0, 0, 0)
    $Crate2D.position = Vec2(0, 0)
    $Crate2D.velocity = Vec2(0, 0)

func walkers():
    $Hero.radius = 1e20
    $Hero.height = 1e-20
    $Hero2D.radius = 1e20
    $Hero2D.height = 1e-20

func small():
    $Hero.radius = 0.35
    $Hero.height = 1.8
    $Hero2D.radius = 10
    $Hero2D.height = 40
`)
		if !testing.expect(t, main != nil) { return }
		frames(100)
		call(main, "gravity")
		said(t, "null null")
		frames(2)
		call(main, "gravity_back")
		call(main, "crates")
		call(main, "hero")
		frames(5)
		call(main, "walkers")
		frames(5)
		call(main, "small")
		call(main, "home")
		frames(120)
		hero, hero2 := engine.node_get(main, "Hero"), engine.node_get(main, "Hero2D")
		testing.expectf(t, close(hero2_3(hero2), {100, 90, 0}, 0.5) && hero2.on_floor, "2D: the walker is at %v", hero2.position)
		testing.expectf(t, close(hero2_3(engine.node_get(main, "Crate2D")), {0, 80, 0}, 1), "2D: the crate is at %v", engine.node_get(main, "Crate2D").position)
		if engine.PHYSICS3D_AVAILABLE {
			testing.expectf(t, close(hero.pos3, {5, 0, 0}, 0.05) && hero.on_floor, "3D: the walker is at %v", hero.pos3)
			testing.expectf(t, close(engine.node_get(main, "Crate").pos3, {0, 0.5, 0}, 0.05), "3D: the crate is at %v", engine.node_get(main, "Crate").pos3)
		}
	})
}

@(private = "file")
hero2_3 :: proc(n: ^engine.Node) -> engine.Vec3 { return {n.position.x, n.position.y, 0} }

// Walkers: the same world for the 2D and the 3D one, and the same is asked of both. The 3D one is the 2D one upside down and a hundred
// times smaller.
@(private = "file")
hero_at :: proc(main: ^engine.Node, name: string, is_3d: bool) -> engine.Vec2 {
	n := engine.node_get(main, name)
	return is_3d ? {n.pos3.x, n.pos3.y} * 100 : {n.position.x, -n.position.y}
}

@(private = "file") WALKERS_2D :: `[Node2D] Main
    script = "main.ks"
    [Shape2D] Floor
        position = Vec2(0, 50)
        size = Vec2(4000, 100)
        body = "static"
    [Shape2D] Lift
        position = Vec2(1000, -5)
        size = Vec2(200, 10)
        body = "kinematic"
    [Walker2D] Rider
        position = Vec2(1000, -10)
        radius = 35
        height = 180
    [Walker2D] Faller
        position = Vec2(0, -800)
        radius = 35
        height = 180
    [Walker2D] Hero
        position = Vec2(-500, 0)
        radius = 35
        height = 180
    [Shape2D] Wall
        position = Vec2(-900, -100)
        size = Vec2(50, 200)
        body = "kinematic"
    [Shape2D] Ceiling
        position = Vec2(500, -240)
        size = Vec2(200, 20)
        body = "static"
    [Walker2D] Low
        position = Vec2(500, 0)
        radius = 35
        height = 180
    [Shape2D] Crate
        position = Vec2(1500, -215)
        size = Vec2(60, 60)
        body = "dynamic"
    [Walker2D] Porter
        position = Vec2(1500, 0)
        radius = 35
        height = 180
`

@(private = "file") WALKERS_3D :: `[Node3D] Main
    script = "main.ks"
    [Mesh3D] Floor
        position = Vec3(0, -0.5, 0)
        size = Vec3(40, 1, 40)
        body = "static"
    [Mesh3D] Lift
        position = Vec3(10, 0.05, 0)
        size = Vec3(2, 0.1, 2)
        body = "kinematic"
    [Walker3D] Rider
        position = Vec3(10, 0.1, 0)
    [Walker3D] Faller
        position = Vec3(0, 8, 0)
    [Walker3D] Hero
        position = Vec3(-5, 0, 0)
    [Mesh3D] Wall
        position = Vec3(-9, 1, 0)
        size = Vec3(0.5, 2, 2)
        body = "kinematic"
    [Mesh3D] Ceiling
        position = Vec3(5, 2.4, 0)
        size = Vec3(2, 0.2, 2)
        body = "static"
    [Walker3D] Low
        position = Vec3(5, 0, 0)
    [Mesh3D] Crate
        position = Vec3(15, 2.15, 0)
        size = Vec3(0.6, 0.6, 0.6)
        body = "dynamic"
    [Walker3D] Porter
        position = Vec3(15, 0, 0)
`

@(private = "file")
walkers_scene :: proc(t: ^testing.T, is_3d: bool, script: string) -> ^engine.Node {
	if is_3d { engine.physics3d_set_gravity({0, -9.81, 0}) } else { engine.physics2d_set_gravity({0, 981}) }
	return play(t, is_3d ? WALKERS_3D : WALKERS_2D, script)
}

@(test)
walkers_do_the_same_in_2d_and_3d :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		SCRIPT :: `
var lift = 0.0  # units per step, up
var wall = 0.0
var walk = 0.0

func move(n, x, y): n.position += Vec2(x * 100, y * -100) if up < 0 else Vec3(x, y, 0)

func _physics_process(delta):
    if lift != 0.0: move($Lift, 0, lift)
    if wall != 0.0: move($Wall, wall, 0)
    $Faller.rotation += 3.0 if up < 0 else Vec3(0, 3, 0)
    if walk != 0.0: $Hero.velocity.x = walk * ratio
    if walk != 0.0: $Porter.velocity.x = walk * ratio

func jump(name, speed): get_node(name).velocity.y = up * speed * ratio
func rider_jumps(): jump("Rider", 3)
func low_jumps(): jump("Low", 9)
func lift_up(): lift = 5 / 60.0
func lift_down(): lift = -5 / 60.0
func lift_stop(): lift = 0.0
func wall_go(): wall = 2 / 60.0
func wall_stop(): wall = 0.0
func walk_right(): walk = 3.0
func walk_stop():
    walk = 0.0
    $Hero.velocity.x = 0
    $Porter.velocity.x = 0
`
		for is_3d in ([2]bool{false, true}) {
			if is_3d && !engine.PHYSICS3D_AVAILABLE { continue }
			which := is_3d ? "3D" : "2D"
			main := walkers_scene(t, is_3d, is_3d ? "var ratio = 1.0\nvar up = 1.0\n" + SCRIPT : "var ratio = 100.0\nvar up = -1.0\n" + SCRIPT)
			if !testing.expect(t, main != nil) { return }
			rider, faller, hero := engine.node_get(main, "Rider"), engine.node_get(main, "Faller"), engine.node_get(main, "Hero")
			low, porter := engine.node_get(main, "Low"), engine.node_get(main, "Porter")
			gravity := hero.gravity / (is_3d ? 1 : 100)

			frames(30) // half a second
			fell := 800 - hero_at(main, "Faller", is_3d).y
			testing.expectf(t, abs(fell - 100 * gravity * 0.125) < 100 * gravity * 0.01, "%s: one that turns falls like the others: %v", which, fell)
			testing.expectf(t, rider.on_floor && hero.on_floor && low.on_floor && porter.on_floor, "%s: all of them stand", which)
			testing.expectf(t, abs(hero_at(main, "Hero", is_3d).y) < 1 && abs(hero_at(main, "Rider", is_3d).y - 10) < 1, "%s: on the floor, neither in it nor over it: %v %v", which, hero_at(main, "Hero", is_3d), hero_at(main, "Rider", is_3d))

			// a fast lift
			call(main, "lift_up")
			off, far := 0, f32(0)
			ride :: proc(main: ^engine.Node, rider: ^engine.Node, is_3d: bool, steps: int, off: ^int, far: ^f32) {
				for _ in 0 ..< steps {
					frames(1)
					if !rider.on_floor { off^ += 1 }
					far^ = max(far^, abs(hero_at(main, "Rider", is_3d).y - hero_at(main, "Lift", is_3d).y - 5))
				}
			}
			ride(main, rider, is_3d, 60, &off, &far)
			testing.expectf(t, off == 0 && far < 1, "%s: up: %v steps in the air, %v away", which, off, far)
			call(main, "lift_down")
			ride(main, rider, is_3d, 30, &off, &far)
			testing.expectf(t, off <= 1 && far < 1.5, "%s: down: %v steps in the air, %v away", which, off, far)

			// a jump takes the speed of the lift
			call(main, "lift_up")
			frames(5)
			from := hero_at(main, "Rider", is_3d).y
			call(main, "rider_jumps")
			frames(1)
			call(main, "lift_stop")
			top := from
			for _ in 0 ..< int(60 * 2 * 8 / gravity) + 10 { frames(1); top = max(top, hero_at(main, "Rider", is_3d).y) }
			want := 100 * (8 * 8) / (2 * gravity)
			testing.expectf(t, abs(top - from - want) < want * 0.1, "%s: 3 of the jump and 5 of the lift: %v and not %v", which, top - from, want)
			testing.expectf(t, rider.on_floor, "%s: and it lands", which)

			// the ceiling stops it at once
			call(main, "low_jumps")
			steps := 0
			for ; steps < 60; steps += 1 { frames(1); if steps > 0 && low.on_floor { break } }
			most := int(60 * (2 * math.sqrt(2 * 0.5 / gravity))) + 6 // there are 50 up to it
			testing.expectf(t, steps <= most, "%s: it does not hang from the ceiling: %v steps", which, steps)

			// a wall that comes pushes it, and it does not go through
			call(main, "wall_go")
			gap := f32(1000)
			for _ in 0 ..< 180 { frames(1); gap = min(gap, hero_at(main, "Hero", is_3d).x - hero_at(main, "Wall", is_3d).x - 25 - 35) }
			testing.expectf(t, gap > -2 && hero_at(main, "Hero", is_3d).x > -260 && abs(hero_at(main, "Hero", is_3d).y) < 1, "%s: the wall takes it: %v, %v", which, hero_at(main, "Hero", is_3d), gap)
			call(main, "wall_stop")

			// it walks, with something on its head
			begin, crate := hero_at(main, "Porter", is_3d), hero_at(main, "Crate", is_3d)
			testing.expectf(t, abs(begin.x - 1500) < 1 && abs(begin.y) < 1 && crate.y > 205, "%s: the crate rests on it: %v %v", which, begin, crate)
			call(main, "walk_right")
			sunk := f32(0)
			for _ in 0 ..< 60 { frames(1); sunk = min(sunk, hero_at(main, "Porter", is_3d).y) }
			end := hero_at(main, "Porter", is_3d)
			testing.expectf(t, abs(end.x - begin.x - 300) < 10 && sunk > -2, "%s: a second at 3: %v, down to %v", which, end - begin, sunk)
			testing.expectf(t, porter.on_floor && !porter.on_wall, "%s: %v %v", which, porter.on_floor, porter.on_wall)
		}
	})
}

// Something fast finds what is in its way, however thin it is, and a walker that stands still is not a ghost for it.
@(test)
fast_things_do_not_go_through :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		engine.physics2d_set_gravity({0, 980})
		main := play(t, `[Node] Main
    script = "main.ks"
    [Shape2D] Thin
        position = Vec2(1000, 0)
        size = Vec2(4, 400)
        body = "static"
    [Shape2D] Bullet
        position = Vec2(0, -100)
        size = Vec2(6, 6)
        shape = "circle"
        body = "dynamic"
        gravity_scale = 0
    [Shape2D] Floor
        position = Vec2(3000, 50)
        size = Vec2(2000, 100)
        body = "static"
    [Walker2D] Guard
        position = Vec2(3000, 0)
        radius = 35
        height = 180
    [Shape2D] Ball
        position = Vec2(2600, -90)
        size = Vec2(40, 40)
        shape = "circle"
        body = "dynamic"
        gravity_scale = 0
        bounce = 1
    [Mesh3D] Thin3D
        position = Vec3(10, 0, 0)
        size = Vec3(0.02, 4, 4)
        body = "static"
    [Mesh3D] Bullet3D
        position = Vec3(0, 1, 0)
        size = Vec3(0.06, 0.06, 0.06)
        shape = "sphere"
        body = "dynamic"
        gravity_scale = 0
    [Mesh3D] Floor3D
        position = Vec3(30, -0.5, 0)
        size = Vec3(20, 1, 20)
        body = "static"
    [Walker3D] Guard3D
        position = Vec3(30, 0, 0)
    [Mesh3D] Ball3D
        position = Vec3(26, 0.9, 0)
        size = Vec3(0.4, 0.4, 0.4)
        shape = "sphere"
        body = "dynamic"
        gravity_scale = 0
        bounce = 1
`, `
func shoot():
    $Bullet.velocity = Vec2(30000, 0)
    $Bullet3D.velocity = Vec3(300, 0, 0)
    $Ball.velocity = Vec2(600, 0)
    $Ball3D.velocity = Vec3(6, 0, 0)
`)
		if !testing.expect(t, main != nil) { return }
		frames(10)
		call(main, "shoot")
		frames(60)
		x :: proc(main: ^engine.Node, name: string) -> f32 { n := engine.node_get(main, name); return engine.is_2d(n) ? n.position.x / 100 : n.pos3.x }
		testing.expectf(t, x(main, "Bullet") < 10, "2D: the wall stops the bullet: %v", x(main, "Bullet"))
		testing.expectf(t, x(main, "Ball") < 28.5 && abs(x(main, "Guard") - 30) < 0.01, "2D: the ball comes back: %v, %v", x(main, "Ball"), x(main, "Guard"))
		if engine.PHYSICS3D_AVAILABLE {
			testing.expectf(t, x(main, "Bullet3D") < 10, "3D: the wall stops the bullet: %v", x(main, "Bullet3D"))
			testing.expectf(t, x(main, "Ball3D") < 28.5 && abs(x(main, "Guard3D") - 30) < 0.01, "3D: the ball comes back: %v, %v", x(main, "Ball3D"), x(main, "Guard3D"))
		}
	})
}

// With `y_axis = up` a joint turns, slides and stops the way that the script sees.
@(test)
joints_with_the_y_up :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		SCENE :: `[Node2D] Main
    script = "main.ks"
    [Shape2D] Arm
        position = Vec2(50, 300)
        size = Vec2(100, 10)
        body = "dynamic"
    [Joint2D] Pin
        position = Vec2(0, 300)
        a = "../Arm"
        limit = Vec2(-20, 70)
        motor_speed = 90
    [Shape2D] Lift
        position = Vec2(300, 300)
        size = Vec2(60, 10)
        body = "dynamic"
    [Joint2D] Rail
        position = Vec2(300, 300)
        rotation = 90
        type = "slider"
        a = "../Lift"
        limit = Vec2(-10, 80)
        motor_speed = 100
`
		for up in ([2]bool{false, true}) {
			was := engine.g.project.y_up
			engine.g.project.y_up = up
			defer engine.g.project.y_up = was
			engine.physics2d_set_gravity({0, 980})
			main := play(t, SCENE, "func back():\n    $Pin.motor_speed = -90\n    $Rail.motor_speed = -100\n")
			if !testing.expect(t, main != nil) { return }
			arm, lift, pin, rail := engine.node_get(main, "Arm"), engine.node_get(main, "Lift"), engine.node_get(main, "Pin"), engine.node_get(main, "Rail")
			look :: proc(n: ^engine.Node) -> engine.Vec2 { // as a script sees it
				v, _ := engine.node_get_value(n, "position")
				p, _ := v.(ks.Vec2)
				return {f32(p.x), f32(p.y)}
			}
			frames(90)
			testing.expectf(t, abs(engine.joint2d_angle(pin) - 70) < 1 && abs(arm.rotation - 70) < 1, "up %v: %v %v", up, engine.joint2d_angle(pin), arm.rotation)
			testing.expectf(t, engine.vlen({look(arm).x, look(arm).y, 0} - {17.1, 347, 0}) < 1, "up %v: the arm is at %v", up, look(arm))
			testing.expectf(t, abs(engine.joint2d_offset(rail) - 80) < 1 && abs(look(lift).y - 380) < 1, "up %v: %v, %v", up, engine.joint2d_offset(rail), look(lift))
			call(main, "back")
			frames(120)
			testing.expectf(t, abs(engine.joint2d_angle(pin) + 20) < 1 && abs(look(arm).y - 282.9) < 1, "up %v: back %v, %v", up, engine.joint2d_angle(pin), look(arm))
			testing.expectf(t, abs(engine.joint2d_offset(rail) + 10) < 1 && abs(look(lift).y - 290) < 1, "up %v: back %v, %v", up, engine.joint2d_offset(rail), look(lift))
		}
	})
}

// The edges of a zone, and a body made of very many pieces that changes of layer.
@(test)
edges_and_many_pieces :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		main := play(t, `[Node] Main
    script = "main.ks"
    [Zone2D] Zone
        script = "zone.ks"
        size = Vec2(100, 100)
    [Shape2D] Beside
        position = Vec2(75, 0)
        size = Vec2(50, 50)
        body = "kinematic"
    [Shape2D] Corner
        position = Vec2(-58, -58)
        shape = "circle"
        size = Vec2(20, 20)
        body = "kinematic"
    [Shape2D] In
        position = Vec2(-49, 74)
        size = Vec2(50, 50)
        body = "kinematic"
    [Zone3D] Zone3
        script = "zone.ks"
        size = Vec3(2, 2, 2)
    [Mesh3D] Beside3
        position = Vec3(1.5, 0, 0)
        body = "kinematic"
    [Mesh3D] Corner3
        position = Vec3(-1.3, -1.3, 1.3)
        shape = "sphere"
        body = "kinematic"
    [Mesh3D] In3
        position = Vec3(0, 1.49, 0)
        body = "kinematic"
    [TileMap] Holes
        position = Vec2(2000, 0)
        tile_size = Vec2(10, 10)
        solid_tiles = "1"
        map = "-1*200"
    [Shape2D] Drop
        position = Vec2(2905, -40)
        size = Vec2(6, 6)
        body = "dynamic"
`, `
func _ready():
    for i in 100: $Holes.set_cell(i * 2, 0, 1)
func other_layer(): $Holes.layer = 2
func only_first(): $Drop.mask = 1
`)
		if !testing.expect(t, main != nil) { return }
		frames(60)
		said(t, ">Zone In 1\n>Zone3 In3 1")
		drop := engine.node_get(main, "Drop")
		testing.expectf(t, abs(drop.position.y + 3) < 1, "it rests on one of a hundred tiles: %v", drop.position)
		call(main, "only_first")
		frames(5)
		testing.expectf(t, abs(drop.position.y + 3) < 1, "%v", drop.position)
		call(main, "other_layer")
		frames(30)
		testing.expectf(t, drop.position.y > 20, "all of them are on the other layer now: %v", drop.position)
	})
}

// A Nuvia without Jolt tells it, once, to the games that need it, and only to them.
@(test)
without_3d_physics :: proc(t: ^testing.T) {
	if engine.PHYSICS3D_AVAILABLE { return }
	with_game(t, proc(t: ^testing.T) {
		main := play(t, "[Node3D] Main\n    script = \"main.ks\"\n    [Mesh3D] Rock\n", "func add():\n    $Rock.body = \"dynamic\"\n")
		if !testing.expect(t, main != nil) { return }
		frames(3)
		testing.expect_value(t, missing, 0)
		call(main, "add")
		frames(3)
		testing.expect_value(t, missing, 1)
	})
}
