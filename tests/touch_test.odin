package tests

import "core:strings"
import "core:testing"
import "../src/engine"
import ks "../src/kscript"

// What a game hears when things touch, enter a zone or leave, and what goes on moving when something under it changes.

// Runs a scene. `main.ks` is there for its root, `ear.ks` for the bodies and `zone.ks` for the zones: they print what they hear.
play :: proc(t: ^testing.T, scene, script: string, loc := #caller_location) -> ^engine.Node {
	EAR :: `
func _ready():
    touched.connect(self.on_touched)
    untouched.connect(self.on_untouched)
func on_touched(other): print("+" + self.name, other.name)
func on_untouched(other): print("-" + self.name, other.name)
`
	ZONE :: `
func _ready():
    body_entered.connect(self.on_entered)
    body_exited.connect(self.on_exited)
func on_entered(body): print(">" + self.name, body.name, len(overlapping()))
func on_exited(body): print("<" + self.name, body.name, len(overlapping()))
`
	project_with({"main.nscn", scene}, {"main.ks", script}, {"ear.ks", EAR}, {"zone.ks", ZONE})
	clear(&engine.g.interp.scripts)
	engine.g.scenes = nil
	clock = 0
	testing.expect(t, engine.change_scene("main.nscn"), loc = loc)
	return engine.node_find_child(engine.g.root, "Main")
}

@(private = "file") clock: f64

frames :: proc(count: int) { for _ in 0 ..< count { engine.step(1.0 / 60, &clock) } }

// Calls a function of its script.
call :: proc(n: ^engine.Node, name: string) { ks.call_method(&engine.g.interp, n.native.instance, name) }

said :: proc(t: ^testing.T, want: string, loc := #caller_location) {
	got := strings.trim_space(what_it_said())
	testing.expectf(t, got == want, "it said %q and not %q", got, want, loc = loc)
}

// The ground can be made of many pieces: a game sees one thing.
@(test)
one_touched_for_each_pair_2d :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		main := play(t, `[Node2D] Main
    script = "main.ks"
    [TileMap] Map
        position = Vec2(0, 100)
        tile_size = Vec2(16, 16)
        solid_tiles = "1"
        map = "1,-1,1,-1,1,-1,1|1,1,1,-1,1,1,1"
    [Shape2D] Crate
        script = "ear.ks"
        position = Vec2(56, 60)
        size = Vec2(100, 20)
        body = "dynamic"
        lock_rotation = true
    [Shape2D] Bowl
        position = Vec2(400, 100)
        shape = "polygon"
        points = [Vec2(-100, -60), Vec2(-40, 0), Vec2(40, 0), Vec2(100, -60), Vec2(100, 40), Vec2(-100, 40)]
        body = "static"
    [Shape2D] Ball
        script = "ear.ks"
        position = Vec2(330, 20)
        shape = "circle"
        size = Vec2(20, 20)
        body = "dynamic"
`, `
func up():
    $Crate.position.y -= 300
    $Crate.gravity_scale = 0
    $Ball.position.y -= 300
    $Ball.gravity_scale = 0

func heavier():
    $Crate.mass = 3
    $Ball.bounce = 0.1
`)
		if !testing.expect(t, main != nil) { return }
		frames(400) // the ball goes from side to side of the bowl
		said(t, "+Crate Map\n+Ball Bowl")
		call(main, "heavier") // the same crate, on the same ground
		frames(5)
		said(t, "")
		call(main, "up")
		frames(5)
		said(t, "-Crate Map\n-Ball Bowl")
	})
}

// Whoever was told that something is there is told when it is not, whatever the way it went.
@(test)
what_leaves_is_told_2d :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		main := play(t, `[Node2D] Main
    script = "main.ks"
    [Shape2D] Floor
        script = "ear.ks"
        position = Vec2(0, 100)
        size = Vec2(1000, 20)
        body = "static"
    [Zone2D] Zone
        script = "zone.ks"
        position = Vec2(0, 60)
        size = Vec2(1000, 200)
    [Shape2D] A
        position = Vec2(-200, 78)
        size = Vec2(20, 20)
        body = "dynamic"
    [Node2D] Group
        [Shape2D] B
            position = Vec2(0, 78)
            size = Vec2(20, 20)
            body = "dynamic"
    [Walker2D] W
        position = Vec2(200, 88)
`, `
func free_a(): $A.queue_free()
func free_group(): $Group.queue_free()
func take_out(): remove_child($W)
func free_zone(): $Zone.queue_free()
func free_floor(): $Floor.queue_free()
func no_body(): $A.body = "none"
`)
		if !testing.expect(t, main != nil) { return }
		frames(30)
		said(t, "+Floor A\n+Floor B\n>Zone A 3\n>Zone B 3\n>Zone W 3\n+Floor W")
		call(main, "free_a")
		frames(2)
		said(t, "-Floor A\n<Zone A 2")
		call(main, "free_group") // what is inside goes with it
		frames(2)
		said(t, "-Floor B\n<Zone B 1")
		call(main, "take_out")
		frames(2)
		said(t, "-Floor W\n<Zone W 0")

		main = play(t, `[Node2D] Main
    script = "main.ks"
    [Shape2D] Floor
        script = "ear.ks"
        position = Vec2(0, 100)
        size = Vec2(1000, 20)
        body = "static"
    [Zone2D] Zone
        script = "zone.ks"
        position = Vec2(0, 60)
        size = Vec2(1000, 200)
    [Shape2D] A
        position = Vec2(-200, 78)
        size = Vec2(20, 20)
        body = "dynamic"
    [Shape2D] B
        position = Vec2(200, 78)
        size = Vec2(20, 20)
        body = "dynamic"
`, `
func no_body(): $A.body = "none"
func free_zone(): $Zone.queue_free()
func free_floor(): $Floor.queue_free()
`)
		frames(30)
		said(t, "+Floor A\n+Floor B\n>Zone A 2\n>Zone B 2")
		call(main, "no_body")
		frames(2)
		said(t, "-Floor A\n<Zone A 1")
		call(main, "free_zone")
		frames(2)
		said(t, "<Zone B 0")
		call(main, "free_floor")
		frames(2)
		said(t, "-Floor B")
	})
}

// Nobody hears about a scene that goes away whole.
@(test)
changing_the_scene_is_silent :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		scene :: `[Node2D] Main
    [Shape2D] Floor
        script = "ear.ks"
        position = Vec2(0, 100)
        size = Vec2(1000, 20)
        body = "static"
    [Zone2D] Zone
        script = "zone.ks"
        position = Vec2(0, 60)
        size = Vec2(1000, 200)
    [Shape2D] A
        position = Vec2(-200, 78)
        size = Vec2(20, 20)
        body = "dynamic"
`
		play(t, scene, "")
		frames(30)
		said(t, "+Floor A\n>Zone A 1")
		testing.expect(t, engine.change_scene("main.nscn"))
		frames(30)
		said(t, "+Floor A\n>Zone A 1")
	})
}

// A body that rests goes to sleep; it wakes up when what holds it is not there any more.
@(test)
nothing_floats_2d :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		main := play(t, `[Node2D] Main
    script = "main.ks"
    [Shape2D] Gone
        position = Vec2(0, 100)
        size = Vec2(80, 20)
        body = "static"
    [Shape2D] A
        position = Vec2(0, 80)
        size = Vec2(20, 20)
        body = "dynamic"
    [Shape2D] Moved
        position = Vec2(200, 100)
        size = Vec2(80, 20)
        body = "static"
    [Shape2D] B
        position = Vec2(200, 80)
        size = Vec2(20, 20)
        body = "dynamic"
    [TileMap] Map
        position = Vec2(400, 90)
        solid_tiles = "1"
        map = "1,1,1"
    [Shape2D] C
        position = Vec2(424, 80)
        size = Vec2(14, 20)
        body = "dynamic"
    [Shape2D] Lift
        position = Vec2(600, 100)
        size = Vec2(80, 20)
        body = "kinematic"
    [Shape2D] D
        position = Vec2(600, 80)
        size = Vec2(20, 20)
        body = "dynamic"
    [Shape2D] Layered
        position = Vec2(800, 100)
        size = Vec2(80, 20)
        body = "static"
    [Shape2D] E
        position = Vec2(800, 80)
        size = Vec2(20, 20)
        body = "dynamic"
`, `
var lifting = false
var fastest = 0.0

func change():
    $Gone.queue_free()
    $Moved.position.x += 500
    $Map.erase_cell(1, 0)
    $Layered.layer = 4
    $E.mask = 1
    lifting = true

func _physics_process(delta):
    if lifting:
        $Lift.position.y -= 0.5
        fastest = max(fastest, abs($D.velocity.y))
`)
		if !testing.expect(t, main != nil) { return }
		of :: proc(main: ^engine.Node, name: string) -> f32 { return engine.node_find_child(main, name).position.y }
		frames(240)
		for name in ([]string{"A", "B", "C", "D", "E"}) { testing.expectf(t, abs(of(main, name) - 80) < 1, "%s rests at %v", name, of(main, name)) }
		call(main, "change")
		frames(60)
		for name in ([]string{"A", "B", "C", "E"}) { testing.expectf(t, of(main, name) > 200, "%s floats at %v", name, of(main, name)) }
		testing.expectf(t, abs(of(main, "D") - (of(main, "Lift") - 20)) < 1.5, "the lift takes it: %v on %v", of(main, "D"), of(main, "Lift"))
		fastest, _ := ks.to_f64(main.native.instance.fields[main.native.instance.script.lookup["fastest"]])
		testing.expectf(t, fastest < 90, "a lift at 30 pixels per second threw it at %v", fastest)

		engine.physics2d_set_gravity({0, 980})
		main = play(t, `[Node2D] Main
    [Shape2D] Floor
        position = Vec2(0, 100)
        size = Vec2(80, 20)
        body = "static"
    [Shape2D] A
        position = Vec2(0, 80)
        size = Vec2(20, 20)
        body = "dynamic"
`, "")
		frames(240)
		engine.physics2d_set_gravity({0, -980})
		frames(60)
		testing.expectf(t, of(main, "A") < -100, "the gravity changed and it stays at %v", of(main, "A"))
		engine.physics2d_set_gravity({0, 980})
	})
}

// A map can be placed, turned and sized like any other node, and what is seen is what is solid.
@(test)
maps_are_solid_where_they_are_seen :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		main := play(t, `[Node2D] Main
    script = "main.ks"
    [Node2D] Turned
        rotation = 90
        [TileMap] Map
            solid_tiles = "1"
            map = "-1,-1,1,1,1,1"
    [TileMap] Flipped
        position = Vec2(500, 0)
        scale = Vec2(-2, 1)
        solid_tiles = "1"
        map = "-1,1,1"
    [TileMap] Many
        position = Vec2(1000, 0)
        solid_tiles = "1"
        map = "-1*100"
`, `
func hit(x, y):
    var r = Physics2D.raycast(Vec2(x - 0.5, y), Vec2(x + 0.5, y))
    return r != null

func _ready():
    for i in 100: $Many.set_cell(i * 2, 0, 1)

func look():
    # turned 90 degrees, the row of tiles goes down from (0, 32) to (0, 96), and is 16 wide to the left
    print(round(Physics2D.raycast(Vec2(-8, -50), Vec2(-8, 200)).position.y), round(Physics2D.raycast(Vec2(50, 60), Vec2(-50, 60)).position.x))
    print(round(Physics2D.raycast(Vec2(600, 8), Vec2(300, 8)).position.x))
    $Turned.position.x += 100
    $Many.layer = 2

func look_again():
    print(Physics2D.raycast(Vec2(50, 60), Vec2(-50, 60)), round(Physics2D.raycast(Vec2(150, 60), Vec2(50, 60)).position.x))
    var left = 0
    for i in 100:
        if Physics2D.raycast(Vec2(1000 + i * 32 + 8, -50), Vec2(1000 + i * 32 + 8, 50), 1) != null: left += 1
    print(left)
`)
		if !testing.expect(t, main != nil) { return }
		frames(2)
		call(main, "look")
		said(t, "32 0\n468")
		frames(2)
		call(main, "look_again")
		said(t, "null 100\n0")
	})
}

// Everything is in its place when a script hears that something touched: what it does then stays done.
@(test)
scripts_have_the_last_word_2d :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		main := play(t, `[Node2D] Main
    script = "main.ks"
    [Shape2D] Floor
        position = Vec2(0, 100)
        size = Vec2(1000, 20)
        body = "static"
    [Shape2D] Back
        position = Vec2(-300, 60)
        size = Vec2(20, 20)
        body = "dynamic"
    [Shape2D] Pushed
        position = Vec2(0, 80)
        size = Vec2(20, 20)
        body = "dynamic"
        friction = 0
    [Shape2D] Inside
        position = Vec2(300, 100)
        size = Vec2(30, 60)
        body = "static"
    [Walker2D] Hero
        position = Vec2(100, 90)
        script = "ear.ks"
    [Shape2D] Ball
        position = Vec2(100, -200)
        shape = "circle"
        size = Vec2(20, 20)
        body = "dynamic"
        bounce = 1
`, `
func _ready():
    var hit = Physics2D.raycast(Vec2(-100, 0), Vec2(-100, 200))
    print("ready", hit.node.name, round(hit.position.y))
    print(Physics2D.raycast(Vec2(-100, 0), Vec2(-100, 0)), Physics2D.raycast(Vec2(300, 100), Vec2(300, 95)), Physics2D.raycast(Vec2(300, 95), Vec2(300, 0)))
    $Back.touched.connect(self.back)

func back(other):
    $Back.position = Vec2(-400, -500)
    $Back.gravity_scale = 0

func push():
    $Pushed.position = Vec2(-100, 80)
    $Pushed.push(Vec2(60, 0))

func add():
    var wall = Shape2D.new()
    wall.name = "Wall"
    wall.body = "static"
    wall.position = Vec2(-200, 0)
    add_child(wall)
    print(Physics2D.raycast(Vec2(-250, 0), Vec2(-150, 0)).node.name)
`)
		if !testing.expect(t, main != nil) { return }
		said(t, "ready Floor 90\nnull null null")
		back, pushed, hero := engine.node_get(main, "Back"), engine.node_get(main, "Pushed"), engine.node_get(main, "Hero")
		lowest := f32(0)
		for _ in 0 ..< 60 { frames(1); lowest = max(lowest, hero.position.y) }
		said(t, "+Hero Floor\n+Hero Ball\n-Hero Ball")
		testing.expectf(t, lowest < 90.6, "the ball that falls on it pushes it into the ground: %v", lowest)
		testing.expectf(t, back.position == {-400, -500}, "it was put back at %v", back.position)
		call(main, "push")
		frames(30)
		testing.expectf(t, abs(pushed.position.x + 70) < 1.5 && abs(pushed.position.y - 80) < 1, "half a second at 60: %v", pushed.position)
		call(main, "add")
		said(t, "Wall")
	})
}

// A body lives in the world. What is solid and still goes with what it is in.
@(test)
bodies_inside_other_nodes_2d :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		main := play(t, `[Node2D] Main
    script = "main.ks"
    [Node2D] Raft
        position = Vec2(100, 100)
        rotation = 30
        [Shape2D] Deck
            position = Vec2(0, 50)
            size = Vec2(40, 20)
            body = "static"
        [Shape2D] Loose
            position = Vec2(0, -100)
            size = Vec2(20, 20)
            body = "dynamic"
            gravity_scale = 0
        [Shape2D] Pusher
            position = Vec2(300, 0)
            size = Vec2(20, 20)
            body = "kinematic"
    [Shape2D] Outer
        position = Vec2(1000, 0)
        size = Vec2(20, 20)
        body = "dynamic"
        gravity_scale = 0
        [Shape2D] Inner
            position = Vec2(100, 0)
            size = Vec2(20, 20)
            body = "dynamic"
            gravity_scale = 0
`, `
func go():
    $Raft.position += Vec2(500, 0)
    $Raft.rotation = 90
    $Outer.velocity = Vec2(60, 0)

func look():
    print(Physics2D.raycast(Vec2(550, 0), Vec2(550, 200)).node.name)
`)
		if !testing.expect(t, main != nil) { return }
		global :: proc(main: ^engine.Node, path: string) -> engine.Vec2 { return engine.node_global_transform(engine.node_get(main, path)).o }
		frames(5)
		was := global(main, "Raft/Loose")
		call(main, "go")
		frames(60)
		now := global(main, "Raft/Loose")
		testing.expectf(t, abs(now.x - was.x) < 0.01 && abs(now.y - was.y) < 0.01, "a loose body does not go with it: %v, %v", was, now)
		call(main, "look") // turned 90 degrees, the deck is at the left of the raft
		said(t, "Deck")
		testing.expectf(t, abs(global(main, "Outer").x - 1060) < 0.5 && abs(global(main, "Outer/Inner").x - 1100) < 0.01, "each one goes on its own: %v %v", global(main, "Outer"), global(main, "Outer/Inner"))
		inner := engine.node_get(main, "Outer/Inner")
		testing.expectf(t, abs(inner.position.x - 40) < 0.5, "and inside it is written where it is: %v", inner.position)
	})
}

// Changing a body does not begin it again: it goes on with its speed.
@(test)
bodies_change_on_the_way_2d :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		main := play(t, `[Node2D] Main
    script = "main.ks"
    [Shape2D] A
        size = Vec2(20, 20)
        body = "dynamic"
        gravity_scale = 0
        velocity = Vec2(60, 0)
        spin = 90
    [Shape2D] Far
        position = Vec2(0, 500)
        size = Vec2(100, 10)
        body = "kinematic"
    [Shape2D] Box
        position = Vec2(0, 485)
        size = Vec2(20, 20)
        body = "dynamic"
    [Shape2D] InTheWay
        position = Vec2(1000, 500)
        size = Vec2(20, 20)
        body = "dynamic"
        gravity_scale = 0
    [Shape2D] Light
        position = Vec2(-500, 0)
        size = Vec2(20, 20)
        body = "dynamic"
        gravity_scale = 0
        mass = 2
`, `
func change():
    $A.mass = 5
    $A.friction = 0.1
    $A.size = Vec2(40, 10)
    $A.shape = "circle"
    $A.layer = 3

func still():
    $A.body = "static"

func again():
    $A.velocity = Vec2(0, 30)
    $A.body = "dynamic"

func out():
    remove_child($Light)

func back(): pass

func push():
    $Light.push(Vec2(20, 0))
    $Light.size = Vec2(200, 200)

func jump():
    $Far.position.x += 2000
`)
		if !testing.expect(t, main != nil) { return }
		a, light, box, way := engine.node_get(main, "A"), engine.node_get(main, "Light"), engine.node_get(main, "Box"), engine.node_get(main, "InTheWay")
		frames(30)
		testing.expectf(t, abs(a.position.x - 30) < 0.5 && abs(a.rotation - 45) < 1, "%v %v", a.position, a.rotation)
		call(main, "change")
		frames(30)
		testing.expectf(t, abs(a.position.x - 60) < 0.6 && abs(a.rotation - 90) < 1.5, "it lost its speed: %v %v", a.position, a.rotation)
		call(main, "still")
		frames(10)
		testing.expectf(t, abs(a.position.x - 60) < 0.6, "%v", a.position)
		call(main, "again") // the speed that it had been given meanwhile
		frames(30)
		testing.expectf(t, abs(a.position.x - 60) < 0.6 && abs(a.position.y - 15) < 0.6, "%v", a.position)

		call(main, "push") // 20 / 2 = 10 pixels per second, whatever its size
		frames(60)
		testing.expectf(t, abs(light.position.x + 490) < 0.3, "%v", light.position)
		call(main, "out")
		frames(20)
		engine.node_add_child(main, light) // it goes on
		frames(60)
		testing.expectf(t, abs(light.position.x + 480) < 0.4, "%v", light.position)

		call(main, "jump") // a script puts it somewhere else: it takes nobody there, nor sweeps the way
		frames(3)
		testing.expectf(t, abs(box.position.x) < 1 && abs(way.position.x - 1000) < 0.01 && way.position.y == 500, "thrown: %v %v", box.position, way.position)
	})
}

// The same game does the same.
@(test)
the_same_twice_2d :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		SCRIPT :: `
func _ready():
    for i in 60:
        var b = Shape2D.new()
        b.name = "B" + str(i)
        b.position = Vec2((i * 37) % 300, -i * 25)
        b.size = Vec2(12 + i % 9, 12 + i % 7)
        if i % 3 == 0: b.shape = "circle"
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
		SCENE :: `[Node2D] Main
    script = "main.ks"
    [Shape2D] Floor
        position = Vec2(150, 220)
        size = Vec2(500, 20)
        body = "static"
    [Shape2D] Bar
        position = Vec2(150, 100)
        size = Vec2(160, 10)
        body = "dynamic"
    [Joint2D] Arm
        position = Vec2(150, 100)
        a = "../Bar"
        motor_speed = 120
`
		run :: proc(t: ^testing.T) -> []engine.Vec2 {
			main := play(t, SCENE, SCRIPT)
			frames(400)
			out := make([]engine.Vec2, len(main.children), context.temp_allocator)
			for n, i in main.children { out[i] = n.position }
			return out
		}
		first, second := run(t), run(t)
		testing.expect_value(t, len(first), len(second))
		for p, i in first { testing.expectf(t, p == second[i], "%v: %v and %v", i, p, second[i]) }
	})
}

@(test)
joints_change_while_they_hold_2d :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		main := play(t, `[Node2D] Main
    script = "main.ks"
    [Shape2D] Door
        position = Vec2(50, 0)
        size = Vec2(100, 10)
        body = "dynamic"
        gravity_scale = 0
    [Joint2D] Hinge
        a = "../Door"
        limit = Vec2(-90, 90)
        motor_speed = 60
    [Shape2D] Lift
        position = Vec2(500, 0)
        size = Vec2(60, 10)
        body = "dynamic"
    [Joint2D] Rail
        position = Vec2(500, 0)
        rotation = -90
        type = "slider"
        a = "../Lift"
        limit = Vec2(0, 100)
        motor_speed = 100
    [Shape2D] Slow
        position = Vec2(700, 0)
        size = Vec2(60, 10)
        body = "dynamic"
    [Joint2D] SlowRail
        position = Vec2(700, 0)
        rotation = -90
        type = "slider"
        a = "../Slow"
        motor_speed = 3
    [Shape2D] Bob
        position = Vec2(1000, 100)
        size = Vec2(20, 20)
        body = "dynamic"
    [Joint2D] Rope
        position = Vec2(1000, 0)
        type = "rope"
        a = "../Bob"
    [Shape2D] Wheel
        position = Vec2(1200, 0)
        shape = "circle"
        size = Vec2(40, 40)
        body = "dynamic"
    [Joint2D] Axle
        position = Vec2(1200, 0)
        rotation = 90
        type = "wheel"
        a = "../Wheel"
        motor_speed = 90
        limit = Vec2(-10, 10)
`, `
func tighter(): $Hinge.limit = Vec2(-90, 45)
func down(): $Rail.motor_speed = -100
func longer(): $Rope.length = 160
func no_body(): $Door.body = "none"
func body(): $Door.body = "dynamic"
func free_door(): $Door.queue_free()
func wrong(): $Hinge.a = "../Dor"
`)
		if !testing.expect(t, main != nil) { return }
		hinge, rail, rope, axle := engine.node_get(main, "Hinge"), engine.node_get(main, "Rail"), engine.node_get(main, "Rope"), engine.node_get(main, "Axle")
		frames(60)
		testing.expectf(t, abs(engine.joint2d_angle(hinge) - 60) < 1.5, "a second at 60 degrees: %v", engine.joint2d_angle(hinge))
		testing.expectf(t, abs(engine.joint2d_angle(axle) - 90) < 4 && abs(engine.joint2d_offset(axle)) < 10.5, "wheel tied to the world: %v %v", engine.joint2d_angle(axle), engine.joint2d_offset(axle))
		testing.expectf(t, abs(engine.joint2d_stretch(rope) - 100) < 1 && abs(engine.joint2d_force(rope) - 980) < 30, "rope %v pulls %v", engine.joint2d_stretch(rope), engine.joint2d_force(rope))
		call(main, "tighter")
		frames(60)
		testing.expectf(t, abs(engine.joint2d_angle(hinge) - 45) < 1.5, "the angle counts from where it began: %v", engine.joint2d_angle(hinge))
		frames(120)
		testing.expectf(t, abs(engine.joint2d_offset(rail) - 100) < 1, "the lift is up: %v", engine.joint2d_offset(rail))
		slow := engine.node_get(main, "Slow")
		testing.expectf(t, abs(slow.position.y + 12) < 1, "four seconds at 3 pixels per second: %v", slow.position)
		call(main, "down")
		call(main, "longer")
		frames(60)
		testing.expectf(t, engine.joint2d_offset(rail) < 10, "the lift was sleeping: %v", engine.joint2d_offset(rail))
		testing.expectf(t, abs(engine.joint2d_stretch(rope) - 160) < 2, "a longer rope: %v", engine.joint2d_stretch(rope))

		call(main, "no_body")
		frames(5)
		testing.expect(t, !engine.joint2d_active(hinge))
		call(main, "body") // tied like the first time, and not like it is now
		frames(5)
		testing.expectf(t, engine.joint2d_active(hinge) && abs(engine.joint2d_angle(hinge) - 45) < 2, "tied again: %v", engine.joint2d_angle(hinge))
		call(main, "free_door")
		frames(5)
		testing.expect(t, !engine.joint2d_active(hinge))
		said(t, "") // one of the two is gone: it is not a mistake
		call(main, "wrong")
		frames(5)
		said(t, "Joint2D 'Hinge': `a` (\"../Dor\") is not a Physics2D body")
	})
}

// ---------------- the same in 3D ----------------

@(test)
one_touched_for_each_pair_3d :: proc(t: ^testing.T) {
	if !engine.PHYSICS3D_AVAILABLE { return }
	with_game(t, proc(t: ^testing.T) {
		main := play(t, `[Node3D] Main
    script = "main.ks"
    [Mesh3D] Floor
        position = Vec3(0, -0.5, 0)
        size = Vec3(40, 1, 40)
        body = "static"
    [Mesh3D] Crate
        script = "ear.ks"
        position = Vec3(0, 1, 0)
        body = "dynamic"
    [Mesh3D] Crate2
        position = Vec3(5, 0.5, 0)
        body = "dynamic"
`, `
func up():
    $Crate.position.y += 30
    $Crate.gravity_scale = 0

func heavier(): $Crate.mass = 3
func nudge(): $Crate.push(Vec3(0, 0.5, 0))
`)
		if !testing.expect(t, main != nil) { return }
		frames(400) // long enough to go to sleep
		said(t, "+Crate Floor")
		call(main, "heavier")
		frames(300)
		said(t, "")
		call(main, "nudge") // it wakes up in its place
		frames(300)
		said(t, "")
		call(main, "up")
		frames(5)
		said(t, "-Crate Floor")
	})
}

@(test)
what_leaves_is_told_3d :: proc(t: ^testing.T) {
	if !engine.PHYSICS3D_AVAILABLE { return }
	with_game(t, proc(t: ^testing.T) {
		main := play(t, `[Node3D] Main
    script = "main.ks"
    [Mesh3D] Floor
        script = "ear.ks"
        position = Vec3(0, -0.5, 0)
        size = Vec3(40, 1, 40)
        body = "static"
    [Zone3D] Zone
        script = "zone.ks"
        size = Vec3(40, 4, 40)
    [Mesh3D] A
        position = Vec3(-5, 0.5, 0)
        body = "dynamic"
    [Node3D] Group
        [Mesh3D] B
            position = Vec3(0, 0.5, 0)
            body = "dynamic"
    [Mesh3D] C
        position = Vec3(5, 0.5, 0)
        body = "dynamic"
`, `
func free_a(): $A.queue_free()
func free_group(): $Group.queue_free()
func free_floor(): $Floor.queue_free()
func free_zone(): $Zone.queue_free()
`)
		if !testing.expect(t, main != nil) { return }
		frames(300)
		said(t, "+Floor A\n+Floor B\n+Floor C\n>Zone A 3\n>Zone B 3\n>Zone C 3")
		call(main, "free_a")
		frames(2)
		said(t, "-Floor A\n<Zone A 2")
		call(main, "free_group")
		frames(2)
		said(t, "-Floor B\n<Zone B 1")
		call(main, "free_zone")
		frames(2)
		said(t, "<Zone C 0")
		call(main, "free_floor")
		frames(2)
		said(t, "-Floor C")
	})
}

@(test)
nothing_floats_3d :: proc(t: ^testing.T) {
	if !engine.PHYSICS3D_AVAILABLE { return }
	with_game(t, proc(t: ^testing.T) {
		main := play(t, `[Node3D] Main
    script = "main.ks"
    [Mesh3D] Gone
        position = Vec3(0, -0.5, 0)
        size = Vec3(4, 1, 4)
        body = "static"
    [Mesh3D] A
        position = Vec3(0, 0.5, 0)
        body = "dynamic"
    [Mesh3D] Moved
        position = Vec3(10, -0.5, 0)
        size = Vec3(4, 1, 4)
        body = "static"
    [Mesh3D] B
        position = Vec3(10, 0.5, 0)
        body = "dynamic"
    [Mesh3D] Lift
        position = Vec3(20, -0.5, 0)
        size = Vec3(4, 1, 4)
        body = "kinematic"
    [Mesh3D] D
        position = Vec3(20, 0.5, 0)
        body = "dynamic"
    [Mesh3D] Layered
        position = Vec3(30, -0.5, 0)
        size = Vec3(4, 1, 4)
        body = "static"
    [Mesh3D] E
        position = Vec3(30, 0.5, 0)
        body = "dynamic"
    [Mesh3D] Wall
        position = Vec3(-10, 20, 0)
        size = Vec3(1, 1, 1)
        body = "static"
    [Mesh3D] Floor
        position = Vec3(-10, -0.5, 0)
        size = Vec3(8, 1, 4)
        body = "static"
    [Mesh3D] F
        position = Vec3(-10, 0.5, 0)
        body = "dynamic"
`, `
var lifting = false
var fastest = 0.0

func change():
    $Gone.queue_free()
    $Moved.position.x += 5
    $Layered.layer = 4
    $E.mask = 1
    $Wall.position = Vec3(-9.5, 0.5, 0)
    lifting = true

func _physics_process(delta):
    if lifting:
        $Lift.position.y += 0.005
        fastest = max(fastest, abs($D.velocity.y))
`)
		if !testing.expect(t, main != nil) { return }
		of :: proc(main: ^engine.Node, name: string) -> engine.Vec3 { return engine.node_find_child(main, name).pos3 }
		frames(240)
		for name in ([]string{"A", "B", "D", "E", "F"}) { testing.expectf(t, abs(of(main, name).y - 0.5) < 0.05, "%s rests at %v", name, of(main, name)) }
		call(main, "change")
		frames(60)
		for name in ([]string{"A", "B", "E"}) { testing.expectf(t, of(main, name).y < -2, "%s floats at %v", name, of(main, name)) }
		testing.expectf(t, abs(of(main, "D").y - (of(main, "Lift").y + 1)) < 0.05, "the lift takes it: %v on %v", of(main, "D"), of(main, "Lift"))
		testing.expectf(t, of(main, "F").x < -10.3, "the wall that comes pushes it: %v", of(main, "F"))
		fastest, _ := ks.to_f64(main.native.instance.fields[main.native.instance.script.lookup["fastest"]])
		testing.expectf(t, fastest < 1, "a lift at 0.3 per second threw it at %v", fastest)

		main = play(t, `[Node3D] Main
    [Mesh3D] Floor
        position = Vec3(0, -0.5, 0)
        size = Vec3(4, 1, 4)
        body = "static"
    [Mesh3D] A
        position = Vec3(0, 0.5, 0)
        body = "dynamic"
`, "")
		frames(240)
		engine.physics3d_set_gravity({0, 9.81, 0})
		frames(60)
		testing.expectf(t, of(main, "A").y > 2, "the gravity changed and it stays at %v", of(main, "A"))
		engine.physics3d_set_gravity({0, -9.81, 0})
	})
}

// The size of what collides is the size of what is seen, and a zone is as big as it looks.
@(test)
solid_where_it_is_seen_3d :: proc(t: ^testing.T) {
	if !engine.PHYSICS3D_AVAILABLE { return }
	with_game(t, proc(t: ^testing.T) {
		main := play(t, `[Node3D] Main
    script = "main.ks"
    [Node3D] Big
        scale = Vec3(2, 3, 2)
        [Mesh3D] Block
            position = Vec3(0, 0.5, 0)
            body = "static"
    [Mesh3D] Stick
        position = Vec3(20, 0, 0)
        size = Vec3(10, 0.1, 0.1)
        body = "kinematic"
    [Zone3D] Above
        script = "zone.ks"
        position = Vec3(20, 2, 0)
        size = Vec3(2, 2, 2)
    [Zone3D] Around
        script = "zone.ks"
        position = Vec3(24, 0, 0)
        shape = "sphere"
        size = Vec3(1, 1, 1)
    [Node3D] Double
        position = Vec3(20, 0, 5)
        scale = Vec3(2, 2, 2)
        [Zone3D] Wide
            script = "zone.ks"
            size = Vec3(1, 1, 5.2)
`, `
func _ready():
    var r = Physics3D.raycast(Vec3(0, 10, 0), Vec3(0, -10, 0))
    print(r.position.y if r != null else "nothing yet")

func _physics_process(delta):
    if Physics3D.raycast(Vec3(0.9, 10, 0.9), Vec3(0.9, -10, 0.9)) == null: print("nothing at the corner")
`)
		if !testing.expect(t, main != nil) { return }
		frames(2)
		said(t, "3\n>Around Stick 1\n>Wide Stick 1")
	})
}
