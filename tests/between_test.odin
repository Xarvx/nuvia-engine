package tests

import "core:fmt"
import "core:math"
import "core:strings"
import "core:testing"
import "../src/engine"
import ks "../src/kscript"

// What the physics moves is seen on its way between two of its steps (engine/between.odin).

@(private = "file") rest: f64

@(private = "file")
go :: proc(fps: f64, count: int) { for _ in 0 ..< count { engine.step(1 / fps, &rest) } }

// Starts a scene and lets it find its pace.
@(private = "file")
scene_at :: proc(t: ^testing.T, fps: f64, scene, script: string, loc := #caller_location) -> ^engine.Node {
	main := play(t, scene, script, loc)
	rest, engine.g.between.pace, engine.g.between.on = 0, 0, false
	return main
}

@(private = "file")
inside :: proc(main: ^engine.Node, name: string) -> ^engine.Node { return engine.node_find_child(main, name) }

@(private = "file")
number :: proc(main: ^engine.Node, name: string) -> f64 {
	v: ks.Value
	for f, i in main.native.instance.script.fields { if f.name == name { v = main.native.instance.fields[i] } }
	x, _ := ks.to_f64(v)
	return x
}

// Things that go at the same speed move as much in every frame, whatever the screen, and whoever follows them goes with them.
@(test)
between_steps_all_moves_evenly :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		for fps in ([]f64{120, 144, 75, 90, 61, 45, 240, 165}) {
			main := scene_at(t, fps, `[Node2D] Main
    script = "main.ks"
    [Shape2D] Ball
        size = Vec2(20, 20)
        body = "dynamic"
        gravity_scale = 0
        velocity = Vec2(600, 0)
        [Node2D] Hat
            position = Vec2(0, -10)
    [Walker2D] Hero
        position = Vec2(0, 500)
        gravity = 0
    [Node2D] Lift
        position = Vec2(0, 900)
    [Camera2D] Camera
    [Label] Tag
`, `
func _physics_process(delta):
    $Hero.velocity = Vec2(600, 0)
    $Lift.position.x += 600 * delta
    $Lift.rotation += 90 * delta
func _process(delta):
    $Camera.position = $Ball.position
    $Tag.position = $Hero.global_position + Vec2(0, -30)
`)
			ball, hero, lift := inside(main, "Ball"), inside(main, "Hero"), inside(main, "Lift")
			go(fps, 200)
			each := 600 / f32(fps)
			for _ in 0 ..< 300 {
				a, b, c, turn := ball.position.x, hero.position.x, lift.position.x, lift.rotation
				go(fps, 1)
				for move in ([]f32{ball.position.x - a, hero.position.x - b, lift.position.x - c, (lift.rotation - turn) / 90 * 600}) {
					if abs(move - each) > each * 0.04 { testing.expectf(t, false, "%v fps: it moved %v and not %v", fps, move, each); return }
				}
				testing.expect(t, inside(main, "Camera").position == ball.position && inside(main, "Tag").position == hero.position + {0, -30})
				middle, _ := engine.view_middle()
				testing.expect(t, middle == ball.position, "the picture is of where they are")
				testing.expect(t, abs(engine.node_global_transform(inside(ball, "Hat")).o.x - ball.position.x) < 0.001)
			}
			testing.expect(t, what_it_said() == "")
		}
	})
}

// The same game has to be played on every screen: the physics and its scripts see the same at any pace.
@(test)
between_steps_the_game_is_the_same :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		first := ""
		for fps in ([]f64{60, 144, 75, 240, 50}) {
			main := scene_at(t, fps, `[Node2D] Main
    script = "main.ks"
    [Shape2D] Floor
        position = Vec2(200, 300)
        size = Vec2(3000, 20)
        body = "static"
    [Shape2D] Ball
        size = Vec2(20, 20)
        body = "dynamic"
        velocity = Vec2(170, -200)
        spin = 200
        bounce = 0.5
    [Walker2D] Hero
        position = Vec2(-300, 250)
    [Mesh3D] Stone
        body = "dynamic"
        position = Vec3(0, 9, 0)
        velocity = Vec3(1, 2, 3)
        spin = Vec3(300, 100, 50)
`, `
var steps = 0
var seen = 0
func _physics_process(delta):
    steps += 1
    $Hero.velocity.x = 130
    if steps % 40 == 0: $Hero.jump(300)
    if steps == 100: $Ball.push(Vec2(100, -300))
    if steps % 10 == 0 and steps <= 200: print($Ball.position, $Ball.rotation, $Hero.position, $Hero.velocity, $Stone.position, $Stone.rotation)
func _process(delta):
    seen += $Ball.position.x + $Hero.position.y + $Stone.rotation.x
    $Hero.rotation = seen
`)
			for number(main, "steps") < 201 { go(fps, 1) }
			got := what_it_said()
			if first == "" { first = strings.clone(got); testing.expect(t, strings.count(got, "\n") == 20, got) }
			testing.expectf(t, got == first, "at %v fps:\n%s\nand at 60:\n%s", fps, got, first)
		}
	})
}

// What a script does is what is done, also in the middle of two steps.
@(test)
between_steps_a_script_decides :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		SCENE :: `[Node2D] Main
    script = "main.ks"
    [Shape2D] Ball
        size = Vec2(20, 20)
        body = "dynamic"
        gravity_scale = 0
        velocity = Vec2(600, 0)
    [Walker2D] Hero
        position = Vec2(0, 500)
        gravity = 0
`
		// put somewhere and stopped: exactly there
		main := scene_at(t, 144, SCENE, `
var frames = 0
func _physics_process(delta):
    if frames >= 100 and frames < 104: print($Ball.position)
func _process(delta):
    frames += 1
    if frames == 100:
        $Ball.position = Vec2(5, 7)
        $Ball.velocity = Vec2(0, 0)
        print($Ball.position)
`)
		go(144, 130)
		for line in strings.split_lines(strings.trim_space(what_it_said()), context.temp_allocator) { testing.expect_value(t, line, "(5, 7)") }

		// only one of its numbers: the other goes on
		main = scene_at(t, 144, SCENE, `
var frames = 0
func _process(delta):
    frames += 1
    $Hero.velocity = Vec2(600, 0)
    $Hero.position.y = 100 + sin(frames * 0.1) * 5
`)
		hero := inside(main, "Hero")
		go(144, 144)
		before := hero.position.x
		go(144, 288)
		testing.expectf(t, abs(hero.position.x - before - 1200) < 12, "in two seconds it moved %v", hero.position.x - before)
		moves: [2]f32
		for _ in 0 ..< 40 {
			x := hero.position.x
			go(144, 1)
			moves = {min(moves[0], hero.position.x - x - 600.0 / 144), max(moves[1], hero.position.x - x - 600.0 / 144)}
		}
		testing.expectf(t, moves[1] - moves[0] < 0.4, "and evenly: %v", moves)

		// each frame it is put on a whole pixel, or a little further: that does not hold it back
		for move in ([]string{"$Hero.position = Vec2(round($Hero.position.x), $Hero.position.y + 60 * delta)", "$Hero.position += Vec2(0, 60 * delta)", "$Hero.translate(Vec2(0, 60 * delta))"}) {
			main = scene_at(t, 144, SCENE, fmt.tprintf("func _process(delta):\n    $Hero.velocity = Vec2(600, 0)\n    %s\n", move))
			hero = inside(main, "Hero")
			go(144, 144)
			at := hero.position
			go(144, 288)
			testing.expectf(t, abs(hero.position.x - at.x - 1200) < 30 && abs(hero.position.y - at.y - 120) < 3, "%s: in two seconds it moved %v", move, hero.position - at)
		}

		// a push does not take it back to where it was seen, nor does something new in the game
		main = scene_at(t, 144, SCENE, `
var last = 0
func _physics_process(delta):
    if last > 0 and abs($Ball.position.x - last - 10) > 0.01: print("moved", $Ball.position.x - last)
    last = $Ball.position.x
func _process(delta):
    $Ball.push(Vec2(0, 1))
    $Ball.velocity.x = 600
    var n = Node.new()
    add_child(n)
    Physics2D.raycast(Vec2(0, 0), Vec2(1, 0))
    n.queue_free()
`)
		go(144, 300)
		testing.expect_value(t, what_it_said(), "")
	})
}

// What is put somewhere is not seen on its way there, and neither is what has just arrived.
@(test)
between_steps_nobody_is_seen_flying :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		main := scene_at(t, 120, `[Node2D] Main
    script = "main.ks"
    [Node2D] Ghost
    [Walker2D] Hero
        position = Vec2(0, 500)
        gravity = 0
    [ColorRect] Lift
        position = Vec2(0, 1000)
        body = "kinematic"
    [Shape2D] Ball
        position = Vec2(0, 2000)
        body = "dynamic"
        gravity_scale = 0
`, `
var steps = 0
func _physics_process(delta):
    steps += 1
    $Hero.velocity = Vec2(60, 0)
    if steps % 7 == 0:
        $Ghost.position = Vec2(900, 0) if $Ghost.position.x == 0 else Vec2(0, 0)
        $Ghost.rotation = 180 - $Ghost.rotation
        $Hero.position.x = 2000 if $Hero.position.x < 1000 else 0
        $Lift.position = Vec2(3000, 1000) if $Lift.position.x < 1000 else Vec2(0, 1000)
        $Ball.position = Vec2(5000, 2000) if $Ball.position.x < 1000 else Vec2(0, 2000)
        var c = ColorRect.new("New")
        c.gravity_scale = 0
        c.layer = 2
        c.mask = 4
        add_child(c)
        c.position = Vec2(30, 30)
        c.body = "dynamic"
        c.velocity = Vec2(60, 0)
`)
		for _ in 0 ..< 300 {
			go(120, 1)
			for c in main.children {
				x := c.position.x
				good := false
				switch c.name {
				case "Ghost": good = (x == 0 || x == 900) && (c.rotation == 0 || c.rotation == 180)
				case "Hero":  good = x < 100 || abs(x - 2000) < 100
				case "Lift":  good = x == 0 || x == 3000
				case "Ball":  good = abs(x) < 1 || abs(x - 5000) < 1
				case: good = x >= 30
				}
				if !good { testing.expectf(t, false, "%s is seen at %v, %v", c.name, x, c.rotation); return }
			}
		}
		testing.expect_value(t, what_it_said(), "")
	})
}

// Nodes that go away, that change of place in the tree, another scene and a pause.
@(test)
between_steps_come_and_go :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		main := scene_at(t, 144, `[Node2D] Main
    script = "main.ks"
    [Node2D] Box
        position = Vec2(1000, 0)
    [Camera2D] Camera
        while_paused = true
`, `
var frames = 0
var list = []
func _physics_process(delta):
    for i in range(3):
        var b = ColorRect.new("B")
        b.body = "dynamic"
        b.gravity_scale = 0
        b.velocity = Vec2(600, i)
        b.position = Vec2(0, i * 100)
        add_child(b)
        list.append(b)
func _process(delta):
    frames += 1
    if frames % 3 == 0 and len(list) > 30:
        list[0].queue_free()
        list.remove_at(0)
        list[1].queue_free()
        remove_child(list[2])
        $Box.add_child(list[2])
        list[2].position = Vec2(1, 2)
        list.remove_at(2)
        list.remove_at(1)
        remove_child(list[0])
        list.remove_at(0)
`)
		go(144, 600)
		b := &engine.g.between
		for m, i in b.list { testing.expect(t, m.node.in_tree && !m.node.freed && m.node.between == i + 1) }
		testing.expect(t, len(b.list) > 100)
		testing.expect_value(t, what_it_said(), "")
		ks.gc_collect(&engine.g.interp)

		// while it is paused nothing moves, and then it goes on from there
		one := b.list[0].node
		engine.g.game_paused = true
		go(144, 1)
		at := one.position
		go(144, 50)
		testing.expect(t, one.position == at)
		engine.g.game_paused = false
		go(144, 1)
		testing.expectf(t, abs(one.position.x - at.x - 600.0 / 144) < 0.2, "%v -> %v", at, one.position)
		engine.node_destroy(main)
		testing.expect(t, len(b.list) == 0)
	})
}

// A ray thrown in `_process` goes over what is seen: it does not run into the body it comes from, however fast it goes.
@(test)
between_steps_rays :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		main := scene_at(t, 144, `[Node2D] Main
    script = "main.ks"
    [Shape2D] Ball
        size = Vec2(20, 20)
        body = "dynamic"
        gravity_scale = 0
        velocity = Vec2(3000, 0)
    [Shape2D] Target
        position = Vec2(200, 0)
        size = Vec2(40, 40)
        body = "dynamic"
        gravity_scale = 0
        velocity = Vec2(3000, 0)
    [Mesh3D] Ball3
        shape = "sphere"
        size = Vec3(0.4, 0.4, 0.4)
        body = "dynamic"
        gravity_scale = 0
        velocity = Vec3(35, 0, 0)
    [Mesh3D] Target3
        position = Vec3(4, 0, 0)
        body = "dynamic"
        gravity_scale = 0
        velocity = Vec3(35, 0, 0)
`, `
var frames = 0
func _process(delta):
    frames += 1
    if frames < 60: return
    var hit = Physics2D.raycast($Ball.position, $Ball.position + Vec2(400, 0))
    if hit == null or hit.node != $Target or abs(hit.position.x - $Target.position.x + 20) > 0.05: print(frames, hit, $Ball.position, $Target.position)
    var deep = Physics3D.raycast($Ball3.position, $Ball3.position + Vec3(9, 0, 0))
    if deep == null or deep.node != $Target3 or abs(deep.position.x - $Target3.position.x + 0.5) > 0.01: print(frames, deep, $Ball3.position, $Target3.position)
`)
		if !engine.JOLT { main.children[2].visible = false; return }
		go(144, 200)
		testing.expect_value(t, what_it_said(), "")
	})
}

// A turn is seen by the short way, also when its three angles are said in a very different manner.
@(test)
between_steps_turns :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		main := scene_at(t, 144, `[Node2D] Main
    script = "main.ks"
    [Shape2D] Wheel
        size = Vec2(20, 20)
        body = "dynamic"
        gravity_scale = 0
        spin = 700
    [Mesh3D] Stone
        body = "dynamic"
        gravity_scale = 0
        spin = Vec3(500, 40, 90)
`, "func _process(delta): pass\n")
		wheel, stone := inside(main, "Wheel"), inside(main, "Stone")
		go(144, 20)
		before: f32
		looked := 0
		for _ in 0 ..< 400 {
			was, basis := wheel.rotation, engine.rot_matrix(stone.rot3)
			go(144, 1)
			turned := math.remainder(wheel.rotation - was, 360)
			if abs(turned - 700.0 / 144) > 0.3 { testing.expectf(t, false, "the wheel turned %v", turned); return }
			now := engine.rot_matrix(stone.rot3)
			if !engine.JOLT { continue }
			most: f32
			for i in 0 ..< 3 { most = max(most, math.acos(clamp(engine.vdot(engine.mat_col(basis, i), engine.mat_col(now, i)), -1, 1)) / engine.DEG) }
			if most < 0.5 { break } // it slows down
			if before > 0 && abs(most / before - 1) > 0.06 { testing.expectf(t, false, "the stone turned %v and then %v", before, most); return }
			before = most
			looked += 1
		}
		testing.expectf(t, looked > 60 || !engine.JOLT, "%v", looked)
	})
}

// At the pace of the physics, or when the project does not want it, there is nothing to do.
@(test)
between_steps_only_when_needed :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		SCENE :: `[Node2D] Main
    script = "main.ks"
    [Shape2D] Ball
        body = "dynamic"
        gravity_scale = 0
        velocity = Vec2(600, 0)
`
		for fps in ([]f64{60, 30, 20, 59.94, 60.05}) {
			main := scene_at(t, fps, SCENE, "func _process(delta): pass\n")
			go(fps, 300)
			testing.expectf(t, len(engine.g.between.list) == 0, "%v fps", fps)
			testing.expect(t, abs(inside(main, "Ball").position.x / 10 - math.round(inside(main, "Ball").position.x / 10)) < 0.01)
		}
		engine.g.project.no_smooth_motion = true
		main := scene_at(t, 144, SCENE, "func _process(delta): pass\n")
		for _ in 0 ..< 200 {
			go(144, 1)
			x := inside(main, "Ball").position.x / 10
			if abs(x - math.round(x)) > 0.01 { testing.expectf(t, false, "%v", x); return }
		}
		testing.expect(t, len(engine.g.between.list) == 0)
		p := engine.parse_project("smooth_motion = false\n")
		testing.expect(t, p.no_smooth_motion && strings.contains(engine.project_text(p, ""), "smooth_motion = false"))
		testing.expect(t, !strings.contains(engine.project_text(engine.parse_project(""), ""), "smooth_motion"))
		_ = fmt.tprint
	})
}
