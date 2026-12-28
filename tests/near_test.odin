package tests

import "core:math"
import "core:math/rand"
import "core:strings"
import "core:testing"
import "../src/engine"

@(test)
who_is_near_2d :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		main := play(t, `[Node2D] Main
    script = "main.ks"
    [Shape2D] Ball
        position = Vec2(100, 0)
        shape = "circle"
        size = Vec2(20, 20)
        body = "dynamic"
        gravity_scale = 0
        layer = 2
    [Shape2D] Rod
        position = Vec2(0, -80)
        rotation = 90
        size = Vec2(40, 4)
        body = "static"
    [Walker2D] Hero
        position = Vec2(-50, 20)
        radius = 8
        height = 40
        gravity = 0
    [TileMap] Map
        position = Vec2(0, 200)
        tile_size = Vec2(10, 10)
        solid_tiles = "1"
        map = "1,-1,-1,1,-1,-1,1|1,1,1,1,1,1,1"
    [ColorRect] Ghost
        size = Vec2(500, 500)
`, `
func who(at, reach, mask = null):
    var names = []
    for n in Physics2D.near(at, reach, mask): names.append(n.name)
    print(names.join(","))
func _ready(): self.who(Vec2(0, 0), 95)
func test():
    var o = Vec2(0, 0)
    self.who(o, 41)
    self.who(o, 43)
    self.who(o, 59)
    self.who(o, 61)
    self.who(o, 89)
    self.who(o, 91)
    self.who(o, 1000)
    self.who(o, 1000, 2)
    self.who(o, 1000, [1, 2])
    self.who(o, 1000, 3)
    self.who(o, 1000, 4)
    self.who(Vec2(100, 0), 0)
    self.who(Vec2(109, 0), 0)
    self.who(Vec2(111, 0), 0)
    self.who(Vec2(107, 7), 1)
    self.who(Vec2(110, 10), 1)
    self.who(o, -5)
func crowd():
    for x in [6, 2, 4]:
        var n = Shape2D.new("N" + str(x))
        n.size = Vec2(40, 40)
        n.position = Vec2(300 + x, 0)
        n.body = "static"
        add_child(n)
    self.who(Vec2(300, 0), 0)
    $N4.queue_free()
    self.who(Vec2(300, 0), 0)
    self.who(Vec2(1e30, 0), 1e30)
func wrong(): Physics2D.near(Vec2(0, 0), 10, "nobody")
func far(): Physics2D.near(3, 10)
`)
		said(t, "Hero,Rod,Ball") // as soon as it begins: nothing waits for the first step
		frames(1)
		call(main, "test")
		// the walker is 42 away, the rod 60 (it is upright) and the ball 90
		said(t, "Hero\nHero\nHero,Rod\nHero,Rod\nHero,Rod,Ball\nHero,Rod,Ball,Map\nBall\nHero,Rod,Ball,Map\nHero,Rod,Ball,Map\n\nBall\nBall\n\nBall")
		call(main, "crowd")
		said(t, "N2,N4,N6\nN2,N6")
		for name in ([]string{"wrong", "far"}) {
			call(main, name)
			if m := what_it_said(); !testing.expectf(t, strings.contains(m, "main.ks:") && strings.contains(m, name == "far" ? "must be Vec2" : "near: the mask"), "%s", m) { return }
		}
	})
}

// In the middle of a step things come, go and change: what is asked right after already knows it.
@(test)
what_has_just_arrived_is_near :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		for dims in 2 ..= 3 {
			if dims == 3 && !engine.PHYSICS3D_AVAILABLE { continue }
			scene := `[Node2D] Main
    script = "main.ks"
    [Node2D] Pack
        [Shape2D] Inside
            position = Vec2(0, 100)
            size = Vec2(20, 20)
            body = "static"
    [Shape2D] Air
        position = Vec2(0, 200)
        size = Vec2(20, 20)
    [TileMap] Map
        position = Vec2(0, 300)
        tile_size = Vec2(20, 20)
        map = "1"
`
			code := `
func who(at, reach = 1):
    var names = []
    for n in Physics2D.near(at, reach): names.append(n.name)
    var hit = Physics2D.raycast(at - Vec2(40, 0), at + Vec2(40, 0))
    var on_the_way = "nobody" if hit == null else hit.node.name
    print(names.join(","), on_the_way)
func test():
    self.who(Vec2(0, 0))
    var n = Shape2D.new("New")
    n.size = Vec2(20, 20)
    n.body = "static"
    add_child(n)
    self.who(Vec2(0, 0))
    add_child(Label.new("Text"))
    self.who(Vec2(0, 0))
    n.queue_free()
    self.who(Vec2(0, 0))
    self.who(Vec2(0, 100))
    $Pack.queue_free()
    self.who(Vec2(0, 100))
    self.who(Vec2(0, 200))
    $Air.body = "static"
    self.who(Vec2(0, 200))
    $Air.body = "none"
    self.who(Vec2(0, 200))
    self.who(Vec2(10, 310))
    $Map.solid_tiles = "1"
    self.who(Vec2(10, 310))
`
			want := " nobody\nNew New\nNew New\n nobody\nInside Inside\n nobody\n nobody\nAir Air\n nobody\n nobody\nMap Map"
			if dims == 3 { // the same, but for the map
				change :: proc(s: ^string, from, to: string) { s^, _ = strings.replace_all(s^, from, to, context.temp_allocator) }
				at := strings.index(scene, "    [TileMap]")
				scene = scene[:at]
				for c in ([][2]string{{"Node2D", "Node3D"}, {"Shape2D", "Mesh3D"}, {"Vec2(20, 20)", "Vec3(2, 2, 2)"}, {"Vec2(0, 100)", "Vec3(0, 10, 0)"}, {"Vec2(0, 200)", "Vec3(0, 20, 0)"}}) { change(&scene, c[0], c[1]) }
				code = code[:strings.index(code, "    self.who(Vec2(10, 310))")]
				for c in ([][2]string{{"Physics2D", "Physics3D"}, {"Shape2D", "Mesh3D"}, {"Vec2(20, 20)", "Vec3(2, 2, 2)"}, {"Vec2(40, 0)", "Vec3(4, 0, 0)"}, {"reach = 1", "reach = 0.1"},
					{"Vec2(0, 0)", "Vec3(0, 0, 0)"}, {"Vec2(0, 100)", "Vec3(0, 10, 0)"}, {"Vec2(0, 200)", "Vec3(0, 20, 0)"}}) { change(&code, c[0], c[1]) }
				want = want[:strings.last_index(want, "\n nobody\nMap")]
			}
			main := play(t, scene, code)
			frames(1)
			what_it_said()
			call(main, "test")
			said(t, strings.trim_space(want))
		}
	})
}

// What moves is near where it is seen, and not where the last step left it.
@(test)
near_is_where_it_is_seen :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		_ = play(t, `[Node2D] Main
    script = "main.ks"
    [Shape2D] Ball
        shape = "circle"
        size = Vec2(20, 20)
        body = "dynamic"
        gravity_scale = 0
        velocity = Vec2(900, 0)
`, `
var seen = 0
var between = 0
var before = 0.0
func _process(delta):
    var x = $Ball.position.x
    if x > 100:
        seen += 1
        if len(Physics2D.near(Vec2(x + 10.5, 0), 1)) != 1 or len(Physics2D.near(Vec2(x - 10.5, 0), 1)) != 1: print("not here", x)
        if len(Physics2D.near(Vec2(x + 12, 0), 1)) != 0 or len(Physics2D.near(Vec2(x - 12, 0), 1)) != 0: print("too much", x)
        if len(Physics2D.near(Vec2(x, 9.5), 0)) != 1: print("not over it", x)
func test(): print(seen)
`)
		main := engine.node_find_child(engine.g.root, "Main")
		rest: f64
		for _ in 0 ..< 144 { engine.step(1.0 / 144, &rest) }
		call(main, "test")
		m := strings.trim_space(what_it_said())
		testing.expectf(t, len(m) == 3 && m[0] == '1', "%s", m) // seen more than a hundred times, and nothing else to tell
	})
}

@(test)
who_is_near_3d :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		main := play(t, `[Node3D] Main
    script = "main.ks"
    [Mesh3D] Ball
        position = Vec3(5, 0, 0)
        shape = "sphere"
        size = Vec3(2, 2, 2)
        body = "kinematic"
        layer = 2
    [Mesh3D] Box
        position = Vec3(0, 4, 0)
        rotation = Vec3(0, 0, 45)
        body = "static"
    [Walker3D] Hero
        position = Vec3(-3, -1, 0)
        gravity = 0
    [Mesh3D] Ghost
        size = Vec3(9, 9, 9)
`, `
func who(at, reach, mask = null):
    var names = []
    for n in Physics3D.near(at, reach, mask): names.append(n.name)
    print(names.join(","))
func test():
    var o = Vec3(0, 0, 0)
    self.who(o, 2.6)
    self.who(o, 2.7)
    self.who(o, 3.28)
    self.who(o, 3.31)
    self.who(o, 3.95)
    self.who(o, 4.05)
    self.who(o, 100, 2)
    self.who(o, 100, 3)
    self.who(o, 100, 4)
    self.who(Vec3(5, 0.9, 0), 0)
    self.who(Vec3(5, 1.1, 0), 0)
    self.who(Vec3(1e30, 0, 0), 1e30)
func wrong(): Physics3D.near(Vec3(0, 0, 0), 10, "nobody")
`)
		frames(1)
		what_it_said()
		call(main, "test") // the corner of the box points at us: it is 4 - 0.707 away
		said(t, "Hero\nHero\nHero,Box\nHero,Box\nHero,Box,Ball\nBall\nHero,Box,Ball\n\nBall")
		call(main, "wrong")
		if m := what_it_said(); !testing.expectf(t, strings.contains(m, "near: the mask"), "%s", m) { return }
	})
}

// The distance to boxes and balls of any size, turned any way, against what the maths say.
@(test)
how_far_a_solid_is :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		state := rand.create(5)
		context.random_generator = rand.default_random_generator(&state)
		some :: proc(k: f32) -> engine.Vec3 { return {rand.float32_range(-k, k), rand.float32_range(-k, k), rand.float32_range(-k, k)} }
		n := new_in(engine.g.root, .Mesh3D, "Solid")
		n.body = .Static
		worst := f32(0)
		for i in 0 ..< 3000 {
			n.shape = i % 2 == 0 ? .Box : .Sphere
			n.pos3, n.rot3 = some(4), some(180)
			n.size3 = {rand.float32_range(0.1, 6), rand.float32_range(0.1, 6), rand.float32_range(0.1, 6)}
			if n.shape == .Sphere { n.size3 = n.size3.x }
			p := some(8)
			s := engine.solid3_of(n)
			local := p - n.pos3
			m := engine.node_global_matrix3(n)
			want: f32
			if n.shape == .Sphere { want = max(engine.vlen(local) - n.size3.x * 0.5, 0) } else {
				out: engine.Vec3
				for a in 0 ..< 3 { out[a] = max(abs(engine.vdot(local, engine.mat_col(m, a))) - n.size3[a] * 0.5, 0) }
				want = engine.vlen(out)
			}
			got := engine.solid_far(&s, p)
			worst = max(worst, abs(got - want))
			if !testing.expectf(t, abs(got - want) < 0.005, "%v: %v and not %v (%v, %v, from %v)", n.shape, got, want, n.size3, n.rot3, local) { return }
			if want > 0 { testing.expect(t, got > 0) }
		}
		testing.expect(t, !math.is_nan(worst))
	})
}

// ---------------- how fast the game goes ----------------

@(test)
slower_and_faster :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		main := play(t, `[Node2D] Main
    script = "main.ks"
    [Shape2D] Ball
        shape = "circle"
        size = Vec2(20, 20)
        body = "dynamic"
        gravity_scale = 0
        velocity = Vec2(60, 0)
    [Node2D] Sign
    [Node2D] Menu
        while_paused = true
`, `
var counted = 0.0
var steps = 0
func _process(delta): counted += delta
func _physics_process(delta): steps += 1
func go(to):
    Game.speed = to
    counted = 0.0
    steps = 0
    $Sign.position = Vec2(0, 0)
    $Ball.position = Vec2(0, 0)
    $Ball.velocity = Vec2(60, 0)
    Game.tween($Sign, "position", Vec2(100, 0), 1.0)
func slow(): self.go(0.5)
func fast(): self.go(3)
func faster(): self.go(10)
func normal(): self.go(1)
func look(): print(snap(counted, 0.01), steps, round($Ball.position.x), round($Sign.position.x), Game.speed)
func wait(): Game.paused = true
func on(): Game.paused = false
func zero(): Game.speed = 0
func huge(): Game.speed = 11
func word(): Game.speed = "fast"
`)
		one :: proc(main: ^engine.Node, name: string) { call(main, name); frames(60); call(main, "look") }
		one(main, "normal"); said(t, "1 60 60 100 1")
		one(main, "slow"); said(t, "0.5 30 30 50 0.5")
		one(main, "fast"); said(t, "3 180 180 100 3")
		one(main, "faster"); said(t, "10 600 600 100 10") // more steps in each frame than a slow computer is let to do
		before := engine.g.time
		frames(6)
		testing.expectf(t, abs(engine.g.time - before - 1) < 1e-6, "%v", engine.g.time - before)

		// a pause menu goes at its own pace
		menu := engine.node_find_child(main, "Menu")
		menu.position = {}
		call(main, "wait")
		f, _ := engine.tween(menu, "position", engine.Vec2{100, 0}, 1, "linear")
		_ = f
		frames(30)
		testing.expectf(t, abs(menu.position.x - 50) < 2, "%v", menu.position)
		call(main, "on")
		what_it_said()
		for name in ([]string{"zero", "huge", "word"}) {
			call(main, name)
			m := what_it_said()
			testing.expectf(t, strings.contains(m, "from 0.01 to 10.0") && strings.contains(m, "main.ks:"), "%s", m)
		}
		testing.expect_value(t, engine.g.speed, 10)
		engine.change_scene("main.nscn") // another scene begins at its pace
		testing.expect_value(t, engine.g.speed, 1)
		what_it_said()
	})
}

// ---------------- the window ----------------

@(test)
over_the_whole_screen :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		main := play(t, "[Node2D] Main\n    script = \"main.ks\"\n", `
func test():
    print(Game.fullscreen)
    Game.fullscreen = not Game.fullscreen
    print(Game.fullscreen)
    Game.fullscreen = false
    print(Game.fullscreen)
func bad(): Game.fullscreen = 1
`)
		call(main, "test")
		said(t, "false\ntrue\nfalse")
		call(main, "bad")
		m := what_it_said()
		testing.expectf(t, strings.contains(m, "true or false"), "%s", m)
	})
	yes := engine.parse_project("fullscreen = on\n")
	testing.expect(t, yes.fullscreen && strings.contains(engine.project_text(yes, ""), "fullscreen = on"))
	testing.expect(t, !strings.contains(engine.project_text(engine.parse_project(""), ""), "fullscreen"))
	for text in ([]string{"fullscreen = true\n", "fullscreen = \"On\"\n", "fullscreen = 1"}) { testing.expect(t, engine.parse_project(text).fullscreen) }
	told: [dynamic]string
	defer { for w in told { delete(w) }; delete(told) }
	p := engine.parse_project("fullscreen = si\nantialias = off\nsmooth_motion = perhaps\n", &told)
	testing.expect(t, !p.fullscreen && p.no_antialias && !p.no_smooth_motion)
	testing.expectf(t, len(told) == 2 && strings.contains(told[0], "fullscreen can be on or off, not 'si'"), "%v", told)

	// how big the window opens, in the screen of a computer, a laptop and a big one
	for c in ([][5]int{{640, 360, 1920, 1040, 2}, {320, 180, 1920, 1040, 4}, {480, 270, 1920, 1040, 2}, {960, 540, 1920, 1040, 1}, {1280, 720, 1920, 1040, 1}, {640, 360, 1366, 728, 1},
		{320, 180, 1366, 728, 3}, {1280, 720, 3840, 2120, 2}, {4000, 3000, 1920, 1040, 1}, {0, 0, 1920, 1040, 780}}) {
		got := engine.window_times(c[0], c[1], {c[2], c[3]})
		testing.expectf(t, got == c[4], "%dx%d in %dx%d: %d times", c[0], c[1], c[2], c[3], got)
	}
}

// A color is a list with names for its parts, and a list that belongs to the engine keeps what is changed in it.
@(test)
parts_of_what_a_node_has :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		main := play(t, `[ColorRect] Main
    script = "main.ks"
    [Sprite2D] Star
        modulate = "#ff8000"
    [Shape2D] Wall
        shape = "polygon"
        points = [Vec2(0, 0), Vec2(10, 0), Vec2(10, 10)]
    [Particles2D] Fire
        colors = ["#ffffff", "#ff0000", "#00000000"]
`, `extends ColorRect
var mine = [0.1, 0.2, 0.3, 0.4]
func test():
    $Star.modulate.a = 0.5
    print($Star.modulate.a, $Star.modulate.r)
    $Star.modulate.a *= 0.5
    $Star.modulate.g += 0.25
    print($Star.modulate.a, snap($Star.modulate.g, 0.01))
    $Star.modulate[2] = 1
    print($Star.modulate[2], $Star.modulate.b)
    mine.a = 1
    print(mine, mine.r)
    var c = $Star.modulate
    c.a = 1
    print($Star.modulate.a, c.a)
    $Wall.points[1] = Vec2(20, 0)
    $Wall.points[2].y = 30
    $Wall.points.append(Vec2(0, 30))
    print($Wall.points)
    $Fire.colors.remove_at(1)
    $Fire.colors[0].a = 0.5
    print($Fire.colors.size(), snap($Fire.colors[0].a, 0.1))
    color.a = 0.25
    print(color.a, color[3])
    self.mine[0] = 7
    self.mine.append(8)
    print(mine)
func bad(): $Star.modulate.a = "x"
func worse(): $Star.modulate.w = 1
func list(): mine.g = 2
`)
		call(main, "test")
		said(t, "0.5 1\n0.25 0.75\n1 1\n[0.1, 0.2, 0.3, 1] 0.1\n0.25 1\n[(0, 0), (20, 0), (10, 30), (0, 30)]\n2 0.5\n0.25 0.25\n[7, 0.2, 0.3, 1, 8]")
		for name in ([]string{"bad", "worse", "list"}) {
			call(main, name)
			m := what_it_said()
			want := name == "bad" ? "the 'a' of a color is a number from 0 to 1, got String" : name == "worse" ? "cannot set 'w' on Array" : "cannot set 'g' on Array"
			testing.expectf(t, strings.contains(m, want), "%s: %s", name, m)
		}
	})
}
