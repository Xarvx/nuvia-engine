package tests

import "core:strings"
import "core:testing"
import "../src/engine"

// Particles2D and Particles3D: how many come out, where they go, what a script can do with them, and how they are seen.

@(test)
particles_come_and_go :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		for kind in ([]string{"2D", "3D"}) {
			scene, _ := strings.replace_all(`[Node$] Main
    script = "main.ks"
    [Particles$] Fire
        rate = 60
        life = 0.5
`, "$", kind, context.temp_allocator)
			main := play(t, scene, `
func _ready(): $Fire.finished.connect(self.on_finished)
func on_finished(): print("finished", $Fire.count)
func count(): print($Fire.count)
func stop(): $Fire.stop()
func go(): $Fire.play()
func boom():
    $Fire.burst(5)
    print($Fire.count, $Fire.playing)
func none():
    $Fire.clear()
    print($Fire.count)
`)
			fire := engine.node_find_child(main, "Fire")
			frames(1)
			testing.expect(t, len(fire.cloud.all) >= 1) // the first one does not make you wait
			frames(60)
			testing.expectf(t, abs(len(fire.cloud.all) - 30) <= 1, "there are %d, and half a second of them is 30", len(fire.cloud.all))
			call(main, "stop"); frames(20)
			testing.expect(t, len(fire.cloud.all) > 5) // the ones that are out go on
			frames(40); call(main, "count")
			said(t, "finished 0\n0") // and it is said once
			call(main, "boom"); said(t, "5 false")
			frames(40); said(t, "finished 0")
			call(main, "go"); frames(10)
			testing.expect(t, len(fire.cloud.all) > 8)
			call(main, "none"); said(t, "0")

			// while the game is paused they stay as they are
			frames(10)
			count, place := len(fire.cloud.all), fire.cloud.all[0].pos
			engine.g.game_paused = true
			frames(20)
			testing.expect(t, len(fire.cloud.all) == count && fire.cloud.all[0].pos == place)
			engine.g.game_paused = false

			// the ones that do not fit do not come out
			engine.particles_burst(fire, 1_000_000)
			testing.expect_value(t, len(fire.cloud.all), engine.PARTICLES_MOST)
			fire.spray.rate = 100_000
			frames(5)
			testing.expect_value(t, len(fire.cloud.all), engine.PARTICLES_MOST)
			testing.expect_value(t, what_it_said(), "")
		}
	})
}

// Where each one goes does not depend on how many pictures per second there are.
@(test)
a_slow_computer_sees_the_same_particles :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		for kind in ([]engine.Node_Kind{.Particles2D, .Particles3D}) {
			for follow in ([]bool{false, true}) {
				all: [2]^engine.Node
				for pace, i in ([2]int{30, 144}) {
					n := engine.node_new(kind, "Fire")
					engine.node_add_child(engine.g.root, n)
					n.spray.rate, n.spray.life, n.spray.drag, n.gravity = 40, 9, 0.8, 30
					n.spray.speed, n.spray.area, n.spray.spin, n.spray.follow = {50, 90}, {10, 10, 10}, {-90, 90}, follow
					n.position, n.rotation, n.scale = {30, 40}, 25, {2, 2}
					n.pos3, n.rot3, n.scale3 = {30, 40, 5}, {10, 25, 30}, 2
					engine.particles_burst(n, 0)
					n.cloud.dice = 7
					for _ in 0 ..< pace { engine.particles_step(n, 1 / f32(pace)) }
					all[i] = n
				}
				a, b := all[0].cloud.all[:], all[1].cloud.all[:]
				testing.expectf(t, abs(len(a) - len(b)) <= 1 && len(a) > 38, "%d and %d", len(a), len(b))
				for i in 0 ..< min(len(a), len(b)) {
					off := a[i].pos - b[i].pos
					testing.expectf(t, max(abs(off.x), abs(off.y), abs(off.z)) < 0.2 && abs(a[i].angle - b[i].angle) < 0.2, "%v, follow %v, %d: %v and %v", kind, follow, i, a[i], b[i])
				}
			}
		}
	})
}

// They come out where the node is, or where one says; from there they are on their own unless they follow it.
@(test)
where_particles_are :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		near :: proc(a, b: engine.Vec3) -> bool { d := a - b; return max(abs(d.x), abs(d.y), abs(d.z)) < 0.01 }
		for up in ([]bool{false, true}) {
			engine.g.project.y_up = up
			here, there := engine.world_flip({100, 0}), engine.world_flip({20, 30}) // the axes of the engine go down
			main := play(t, `[Node2D] Main
    script = "main.ks"
    [Node2D] Holder
        position = Vec2(100, 0)
        rotation = 90
        scale = Vec2(2, 2)
        [Particles2D] Spark
            playing = false
            life = 10
            speed = 0
            size = 3
`, `
func here(): $Holder/Spark.burst(1)
func there(): $Holder/Spark.burst(1, Vec2(20, 30), "#ff000080")
func follow(): $Holder/Spark.follow = true
func move(): $Holder.position = Vec2(200, 50)
func up():
    $Holder.rotation = 0
    $Holder/Spark.speed = 10
    $Holder/Spark.spread = 0
    print($Holder/Spark.direction)
`)
			spark := engine.node_find_child(engine.node_find_child(main, "Holder"), "Spark")
			call(main, "here"); call(main, "there")
			c := spark.cloud
			testing.expectf(t, near(c.all[0].pos, {here.x, here.y, 0}) && abs(c.all[0].size - 6) < 0.01 && c.all[0].tint == engine.WHITE, "%v", c.all[0])
			testing.expectf(t, near(c.all[1].pos, {there.x, there.y, 0}), "%v", c.all[1])
			testing.expect_value(t, c.all[1].tint, engine.Tint{255, 0, 0, 128})
			call(main, "move"); frames(1)
			testing.expect(t, near(c.all[0].pos, {here.x, here.y, 0}))

			call(main, "follow")
			testing.expect_value(t, len(c.all), 0) // they were counted from another place
			call(main, "here"); call(main, "there")
			testing.expect(t, near(c.all[0].pos, {}) && c.all[0].size == 3)
			at := engine.transform_xform(engine.node_global_transform(spark), c.all[1].pos.xy)
			testing.expect(t, near({at.x, at.y, 0}, {there.x, there.y, 0}))

			// up is up, whatever way the y goes
			call(main, "up"); call(main, "here")
			testing.expectf(t, near(c.all[2].vel, {0, -10, 0}), "%v", c.all[2].vel)
			said(t, up ? "(0, 1)" : "(0, -1)")
		}

		engine.g.project.y_up = false
		main := play(t, `[Node3D] Main
    script = "main.ks"
    [Node3D] Holder
        position = Vec3(5, 0, 0)
        rotation = Vec3(0, 90, 0)
        [Particles3D] Spark
            playing = false
            follow = true
            life = 10
            speed = 0
`, `
func there(): $Holder/Spark.burst(2, Vec3(1, 2, 3))
`)
		spark := engine.node_find_child(engine.node_find_child(main, "Holder"), "Spark")
		call(main, "there")
		testing.expect(t, near(engine.mat_point(engine.node_global_matrix3(spark), spark.cloud.all[1].pos), {1, 2, 3}))

		// what goes fast leaves them all along its way
		fast := engine.node_new(.Particles2D, "Fast")
		engine.node_add_child(engine.g.root, fast)
		fast.spray.rate, fast.spray.speed = 600, 0
		engine.particles_step(fast, 1.0 / 60)
		fast.position = {100, 0}
		engine.particles_step(fast, 1.0 / 60)
		out := fast.cloud.all[len(fast.cloud.all) - 10:]
		for p, i in out { testing.expectf(t, abs(p.pos.x - f32(i + 1) * 10) < 2, "%d: %v", i, p.pos) }
		fast.position = {500, 0}
		engine.particles_clear(fast) // and not when it is somewhere else
		engine.particles_step(fast, 1.0 / 60)
		for p in fast.cloud.all { testing.expect(t, p.pos.x == 500) }
	})
}

// The ones it would have after some time are there from the start, as many and as far as they would be.
@(test)
particles_with_a_head_start :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		n := engine.node_new(.Particles2D, "Rain")
		engine.node_add_child(engine.g.root, n)
		n.spray.rate, n.spray.life, n.spray.speed, n.spray.spread, n.spray.head_start = 50, 2, 100, 0, 60
		engine.particles_step(n, 1.0 / 60)
		testing.expectf(t, abs(len(n.cloud.all) - 100) <= 2, "%d", len(n.cloud.all))
		for p in n.cloud.all { testing.expect(t, abs(p.pos.y + p.age * 100) < 0.1) }
	})
}

// A number or a least and a most; a color or a list of them. They are read as they are written, and kept in a scene.
@(test)
settings_of_particles :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		main := play(t, `[Node2D] Main
    script = "main.ks"
    [Particles2D] Fire
        size = Vec2(4, 8)
        colors = ["#ffcc00", "#ff0000", "#00000000"]
`, `
func read():
    var f = $Fire
    print(f.size, f.life, len(f.colors), f.colors[1])
func write():
    var f = $Fire
    f.size = 5
    f.speed = Vec2(10, 20)
    f.colors = "#ffffff"
    print(f.size, f.speed, len(f.colors))
func little():
    Game.tween($Fire, "size", Vec2(9, 19), 0.5)
func same():
    Game.tween($Fire, "size", 3, 0.5)
func a(): $Fire.life = 0
func b(): $Fire.colors = []
func c(): $Fire.colors = ["#fff", "#fff", "#fff", "#fff", "#fff", "#fff", "#fff", "#fff", "#fff"]
func d(): $Fire.size = "big"
func e(): $Fire.shape = "star"
func f(): $Fire.colors = ["#ffcc00", "blue sky"]
func g(): $Fire.size = Vec2(3, -1)
func h(): $Fire.burst(1, null, "blue sky")
func i(): $Fire.burst(1, Vec3(1, 2, 3))
`)
		fire := engine.node_find_child(main, "Fire")
		call(main, "read")
		said(t, "(4, 8) 1 3 [1, 0, 0, 1]")
		call(main, "write")
		said(t, "5 (10, 20) 1")
		text := engine.node_to_string(main)
		for line in ([]string{"\n        size = 5\n", "\n        speed = Vec2(10, 20)\n", "\n        colors = [\"#ffffff\"]\n"}) { testing.expectf(t, strings.contains(text, line), "%q is not in\n%s", line, text) }
		testing.expect(t, !strings.contains(text, "life ="))

		call(main, "little"); frames(15)
		testing.expectf(t, abs(fire.spray.size.x - 7) < 0.2 && abs(fire.spray.size.y - 12) < 0.4, "%v", fire.spray.size)
		frames(20); call(main, "same"); frames(40)
		testing.expect_value(t, fire.spray.size, engine.Vec2{3, 3})
		testing.expect_value(t, what_it_said(), "")

		for name, i in ([]string{"a", "b", "c", "d", "e", "f", "g", "h", "i"}) {
			call(main, name)
			WANT := [?]string{"'life' of Particles2D must be more than 0", "'colors' of Particles2D needs at least one color", "'colors' of Particles2D can have up to 8 colors, and there are 9", "'size' of Particles2D must be a number, or a Vec2 with the least and the most, got \"big\"",
				"'shape' of Particles2D must be \"soft\", \"circle\" or \"box\"", "each one must be like \"#ff8800\" or [1.0, 0.5, 0.0, 1.0], got \"blue sky\"", "'size' of Particles2D must be 0 or more", "burst: the color must be like", "'at'"}
			got := what_it_said()
			testing.expectf(t, strings.contains(got, WANT[i]), "%s: %q", name, got)
		}
	})
}
