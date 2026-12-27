package tests

import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"
import "../src/engine"
import ks "../src/kscript"

// The scripts of a game that is running are compiled again when their files change, without starting over.
@(test)
scripts_that_change_while_running :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		MAIN :: `extends Node2D
const STEP = %d
var count = 0
signal rang(n)

func _ready():
    print("main is ready")
    rang.connect(self.on_rang)

func on_rang(n):
    print("%s", n)

func tick():
    count += STEP
    rang.emit(count)
%s`
		OTHER :: "extends Node2D\n@export var speed = 1\n@ready var up = $\"..\"\n\nfunc _ready()%s\n    print(\"other is ready, at\", speed, \"in\", up.name)\n"
		change :: proc(path, text: string) { _ = os.write_entire_file(strings.concatenate({"build/test_project/", path}, context.temp_allocator), transmute([]u8)text) }
		expect_said :: proc(t: ^testing.T, want: string, loc := #caller_location) {
			got := what_it_said()
			testing.expectf(t, got == want, "it said %q and not %q", got, want, loc = loc)
		}
		tick :: proc(n: ^engine.Node) { ks.call_method(&engine.g.interp, n.native.instance, "tick") }

		project_with({"main.nscn", "[Node2D] Main\n    script = \"main.ks\"\n    [Node2D] Other\n        script = \"other.ks\"\n        speed = 7\n"},
			{"main.ks", fmt.tprintf(MAIN, 1, "one", "")}, {"other.ks", fmt.tprintf(OTHER, "(:")})
		testing.expect(t, engine.change_scene("main.nscn"))
		said := what_it_said()
		testing.expectf(t, strings.contains(said, "other.ks:5: ") && strings.has_suffix(said, "main is ready\n"), "%s", said)
		main_node := engine.g.root.children[0]
		other := main_node.children[0]
		tick(main_node)
		expect_said(t, "one 1\n")

		// what a script has keeps its value, and what it is connected to goes on
		change("main.ks", fmt.tprintf(MAIN, 10, "two", "var extra = 5\nfunc more():\n    return extra\n"))
		reloaded, failed := engine.reload_scripts()
		testing.expect_value(t, reloaded, 1)
		testing.expect_value(t, failed, 1) // the other one still does not compile
		what_it_said()
		tick(main_node)
		expect_said(t, "two 11\n")
		more, _ := ks.call_method(&engine.g.interp, main_node.native.instance, "more")
		testing.expect_value(t, more.(i64), 5)

		// a script that did not compile starts when it does, with what the scene says
		change("other.ks", fmt.tprintf(OTHER, ":"))
		reloaded, failed = engine.reload_scripts()
		testing.expect_value(t, reloaded, 1)
		testing.expect_value(t, failed, 0)
		testing.expect(t, other.native.instance != nil)
		expect_said(t, "other is ready, at 7 in Main\n")

		// one that stops compiling goes on as it was
		change("main.ks", "extends Node2D\nfunc tick():\n    print(\n")
		reloaded, failed = engine.reload_scripts()
		testing.expect_value(t, failed, 1)
		testing.expect(t, strings.contains(what_it_said(), "the old version keeps running"))
		tick(main_node)
		expect_said(t, "two 21\n")

		// nothing changed: nothing happens
		change("main.ks", fmt.tprintf(MAIN, 10, "two", "var extra = 5\nfunc more():\n    return extra\n"))
		engine.reload_scripts()
		what_it_said()
		engine.reload_scripts()
		expect_said(t, "")
	})
}
