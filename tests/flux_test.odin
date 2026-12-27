package tests

import "core:strings"
import "core:testing"
import "../src/engine"
import ks "../src/kscript"

// A node called Main with this script, already in the tree.
@(private = "file")
main_with :: proc(t: ^testing.T, src: string, loc := #caller_location) -> ^engine.Node {
	project_with({"main.ks", src})
	if old := engine.node_find_child(engine.g.root, "Main"); old != nil { engine.node_destroy(old) }
	delete_key(&engine.g.interp.scripts, "main.ks")
	n := engine.node_new(.Node2D, "Main")
	testing.expect_value(t, engine.attach_script(n, "main.ks"), "", loc = loc)
	engine.node_add_child(engine.g.root, n)
	return n
}

@(private = "file")
advance :: proc(seconds: f64, frames := 1) { for _ in 0 ..< frames { engine.update_fluxes(seconds / f64(frames)) } }

@(test)
flux_plays_its_stages :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		n := main_with(t, `extends Node2D
var f
var power: int = 0
func _ready():
    f = Flux.new()
    f.go(self, "position", Vec2(100, 0), 1.0)
    f.go(self, "rotation", 90, 0.5).delay(0.5)
    f.then().go(self, "scale", Vec2(3, 3), 1.0)
    f.wait(0.5)
    f.call(self.say)
    f.go(self, "power", 10, 1.0)
    f.finished.connect(self.over)
func say():
    print("called")
func over():
    print("over", f.done, f.running)
`)
		near :: proc(a, b: f32) -> bool { return abs(a - b) < 0.01 }
		advance(0.25)
		testing.expectf(t, near(n.position.x, 25) && n.rotation == 0, "%v %v", n.position, n.rotation)
		advance(0.5, 7)
		testing.expectf(t, near(n.position.x, 75) && near(n.rotation, 45) && n.scale == 1, "%v %v", n.position, n.rotation)
		advance(0.75) // the rest of the frame goes to the next stage
		testing.expectf(t, n.position == {100, 0} && n.rotation == 90 && near(n.scale.x, 2), "%v %v %v", n.position, n.rotation, n.scale)
		advance(0.99)
		testing.expect_value(t, what_it_said(), "")
		advance(0.02)
		testing.expect_value(t, what_it_said(), "called\n")
		advance(0.5)
		power := ks.field_of(n.native.instance, "power")
		testing.expect_value(t, power^.(i64), 5) // an int variable goes through whole numbers
		advance(10)
		testing.expect(t, power^.(i64) == 10 && what_it_said() == "over true false\n" && len(engine.fluxes) == 0)
	})
}

@(test)
flux_goes_back_and_repeats :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		n := main_with(t, `extends Node2D
var f
func _ready():
    f = Flux.new().go(self, "position", Vec2(10, 0), 1.0).then().go(self, "position", Vec2(10, 10), 1.0).loop(2).yoyo()
    f.finished.connect(self.over)
func over():
    print("over")
func again():
    f.play()
func stop():
    f.kill()
func hold():
    f.pause()
`)
		at :: proc(n: ^engine.Node, x, y: f32) -> bool { return abs(n.position.x - x) < 0.01 && abs(n.position.y - y) < 0.01 }
		advance(1.5, 9)
		testing.expectf(t, at(n, 10, 5), "%v", n.position)
		advance(1, 9)
		testing.expectf(t, at(n, 10, 5), "on the way back: %v", n.position)
		advance(1, 9)
		testing.expectf(t, at(n, 5, 0), "%v", n.position)
		advance(1, 9)
		testing.expectf(t, at(n, 0, 0) && what_it_said() == "over\n", "%v", n.position)
		it := &engine.g.interp
		n.position = {20, 0}
		ks.call_method(it, n.native.instance, "again") // from where it is now
		advance(0.5)
		testing.expectf(t, at(n, 15, 0), "%v", n.position)
		ks.call_method(it, n.native.instance, "hold")
		advance(5)
		testing.expectf(t, at(n, 15, 0), "%v", n.position)
		ks.call_method(it, n.native.instance, "again")
		advance(0.25)
		testing.expectf(t, at(n, 12.5, 0), "%v", n.position)
		ks.call_method(it, n.native.instance, "stop")
		advance(5)
		testing.expectf(t, at(n, 12.5, 0) && what_it_said() == "", "%v", n.position)

		// what lasts nothing, repeated without end, takes one turn for each frame; and it ends when its node goes away
		n = main_with(t, "extends Node2D\nvar turns = 0\nfunc _ready():\n    Flux.new().go(self, \"rotation\", 1, 0).call(self.turn).loop()\nfunc turn():\n    turns += 1\n")
		advance(1, 10)
		testing.expect_value(t, ks.field_of(n.native.instance, "turns")^.(i64), 10)
		box := engine.node_new(.ColorRect, "Box")
		engine.node_add_child(engine.g.root, box)
		_, bad := engine.tween(box, "size", ks.Vec2{1, 1}, 1)
		testing.expect_value(t, bad, "")
		engine.node_destroy(box)
		engine.node_destroy(n)
		advance(1, 2)
		advance(3)
		testing.expect(t, len(engine.fluxes) <= 1) // the one with a call() goes on: the function is still there
		clear(&engine.fluxes)
	})
}

@(test)
flux_says_what_is_wrong :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		says :: proc(t: ^testing.T, code, want: string, loc := #caller_location) {
			main_with(t, strings.concatenate({"extends Node2D\nvar title = \"x\"\nfunc _ready():\n    ", code, "\n"}, context.temp_allocator), loc = loc)
			advance(0.1)
			got := what_it_said()
			testing.expectf(t, strings.contains(got, want), "%s\n gives %q\n and not %q", code, got, want, loc = loc)
			clear(&engine.fluxes)
		}
		says(t, "Flux.new().go(self, \"positon\", Vec2(1, 1), 1)", "a Node2D has no 'positon' (did you mean 'position'?)")
		says(t, "Flux.new().go(self, \"position\", 3, 1)", "'position' must be a Vec2, got 3")
		says(t, "Flux.new().go(self, \"title\", \"y\", 1)", "'title' cannot change little by little")
		says(t, "Flux.new().go(self, \"visible\", false, 1)", "'visible' cannot change little by little")
		says(t, "Flux.new().go(5, \"position\", 3, 1)", "'node' must be a Node, got 5")
		says(t, "Flux.new().go(self, \"position\", Vec2(1, 1), 1).ease(\"out_bounc\")", "there is no ease 'out_bounc' (did you mean 'out_bounce'?)")
		says(t, "Flux.new().wait(1).ease(\"out\")", "ease() is for the go() that comes right before it")
		says(t, "Game.tween(self, \"position\", Vec2(1, 1), 1, \"fast\")", "there is no ease 'fast'")
		for name in engine.ease_names() {
			e, known := engine.ease_from_name(name)
			testing.expectf(t, known && abs(engine.ease_at(e, 0)) < 0.001 && abs(engine.ease_at(e, 1) - 1) < 0.001, "%s does not go from 0 to 1", name)
		}

		// a second tween of the same thing takes the place of the first; of another thing, both go on
		n := main_with(t, "extends Node2D\nfunc _ready():\n    Game.tween(self, \"position\", Vec2(100, 0), 1)\n    Game.tween(self, \"position\", Vec2(0, 100), 1)\n    Game.tween(self, \"rotation\", 10, 1)\n")
		advance(0.5)
		testing.expectf(t, n.position == {0, 50} && n.rotation == 5, "%v %v", n.position, n.rotation)
		clear(&engine.fluxes)
	})
}
