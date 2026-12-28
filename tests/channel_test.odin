package tests

import "base:runtime"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"
import "core:thread"
import "core:time"
import "../src/editor"
import "../src/engine"
import ks "../src/kscript"

// What a running game and the editor that started it tell each other, in files.

@(private = "file")
DIR :: "build/test_project/.nuvia"

@(private = "file")
says :: proc(name, text: string) { os.make_directory_all(DIR); _ = os.write_entire_file(fmt.tprintf("%s/%s", DIR, name), transmute([]u8)text) }

@(private = "file")
there :: proc(name: string) -> string { data, _ := os.read_entire_file(fmt.tprintf("%s/%s", DIR, name), context.temp_allocator); return string(data) }

// The game looks at the files, as it does a few times a second.
@(private = "file")
looks :: proc() { engine.live.due = 0; engine.live_update() }

@(private = "file")
with_channel :: proc(t: ^testing.T, body: proc(t: ^testing.T)) {
	@(static) test: proc(t: ^testing.T)
	test = body
	with_game(t, proc(t: ^testing.T) {
		os.remove_all(DIR)
		engine.live, engine.dbg = {}, {}
		engine.g.control_path = DIR + "/control"
		engine.kon.mode = .Debug
		engine.debug_install()
		defer { engine.live, engine.dbg, engine.kon.mode = {}, {}, .Off; engine.g.control_path = ""; os.remove_all(DIR) }
		test(t)
	})
}

@(test)
a_game_that_is_watched :: proc(t: ^testing.T) {
	with_channel(t, proc(t: ^testing.T) {
		project_with({"main.nscn", "[Node2D] Main\n    [Label] Coin\n        position = Vec2(10, 20.5)\n    [Label] Coin\n    [Mesh3D] Box\n        position = Vec3(1, 2, 3)\n    [Node] Rules\n        script = \"rules.ks\"\n"},
			{"rules.ks", "extends Node\nvar points = 1\n"})
		testing.expect(t, engine.change_scene("main.nscn"))
		coin := engine.g.root.children[0].children[0]

		// the nodes are only written while somebody looks at them
		says("control", "run")
		looks()
		testing.expect_value(t, there("live_tree"), "")
		says("control", "run tree")
		looks()
		testing.expect_value(t, there("live_tree"), "0\tNode2D\tMain\t0 0\t\n1\tLabel\tCoin\t10 20.5\t\n1\tLabel\tCoin\t0 0\t\n1\tMesh3D\tBox\t1 2 3\t\n1\tNode\tRules\t\trules.ks\n")

		// what the editor understands of that
		engine.set_text(&editor.live.text, there("live_tree"))
		editor.live_read()
		testing.expect_value(t, len(editor.live.nodes), 5)
		testing.expect_value(t, editor.live.nodes[3].at, [3]f64{1, 2, 3})
		for want, i in ([]string{"Main", "Main/Coin", "Main/Coin#2", "Main/Box", "Main/Rules"}) {
			testing.expect_value(t, editor.live_path(i), want)
			testing.expect_value(t, editor.live_find(want), i)
		}
		editor.live = {}

		// what it asks for is done once
		says("live_cmd", "set\tMain/Coin#2\tposition\tVec2(3, 4)\nset\tMain/Coin\ttext\t\"a \\\"b\\\"\"\nset\tMain/Rules\tpoints\t2 + 3\nset\tMain/Nobody\tposition\tVec2(0, 0)\nset\tMain/Coin\tposition\t\"no\"\nset\tMain/Coin\n")
		looks()
		testing.expect_value(t, there("live_cmd"), "")
		testing.expect_value(t, engine.g.root.children[0].children[1].position, engine.Vec2{3, 4})
		testing.expect_value(t, coin.text, "a \"b\"")
		points, _ := ks.native_get(&engine.g.interp, &engine.g.root.children[0].children[3].native, "points")
		testing.expect_value(t, points.(i64), 5)
		testing.expect_value(t, coin.position, engine.Vec2{10, 20.5})
		said := what_it_said()
		testing.expectf(t, strings.contains(said, "Main/Coin.position: ") && strings.count(said, "\n") == 1, "%q", said)

		// it is stopped, and what the Konsole says afterwards is not undone
		says("control", "pause tree")
		looks()
		testing.expect(t, engine.g.user_paused)
		engine.konsole_exec("resume")
		looks()
		testing.expect(t, !engine.g.user_paused)
		says("control", "run")
		looks()
		engine.konsole_exec("pause")
		looks()
		testing.expect(t, engine.g.user_paused && !engine.live.watched)
		engine.konsole_exec("resume")
	})
}

// The one that waits for the game to stop, and tells it what to do then. With a "-" before, it takes the places away first.
@(private = "file")
Answers :: struct { list: []string, seen: [dynamic]string, over: bool }

@(private = "file")
goes_with :: proc(t: ^testing.T, answers: ^Answers) -> ks.Value {
	answers.seen = make([dynamic]string, runtime.default_allocator()) // the one of a test is only for its thread
	person := thread.create_and_start_with_poly_data(answers, proc(a: ^Answers) {
		last := ""
		for answer in a.list {
			state := ""
			for _ in 0 ..< 500 {
				if a.over { return }
				data, err := os.read_entire_file(DIR + "/dbg_state", context.allocator)
				state = string(data)
				if err == nil && state != last { break }
				time.sleep(5 * time.Millisecond)
			}
			last = state
			append(&a.seen, state)
			if answer[0] == '-' { _ = os.write_entire_file(DIR + "/dbg_breaks", "") }
			_ = os.write_entire_file(DIR + "/dbg_cmd.new", transmute([]u8)strings.trim_prefix(answer, "-"))
			os.rename(DIR + "/dbg_cmd.new", DIR + "/dbg_cmd")
		}
	})
	v, _ := ks.call_method(&engine.g.interp, engine.g.root.children[0].native.instance, "go")
	answers.over = true
	thread.join(person)
	thread.destroy(person)
	testing.expect(t, engine.g.held && there("dbg_state") == "" && there("dbg_cmd") == "")
	engine.g.held = false
	return v
}

@(test)
a_game_that_stops_at_a_line :: proc(t: ^testing.T) {
	with_channel(t, proc(t: ^testing.T) {
		project_with({"main.nscn", "[Node] Main\n    script = \"main.ks\"\n"},
			{"main.ks", "extends Node\nvar total = 0\n\nfunc go():\n    for i in 3:\n        total += add(i)\n    return total\n\nfunc add(n):\n    var more = n * 10\n    return more\n"})
		testing.expect(t, engine.change_scene("main.nscn"))
		says("dbg_breaks", "main.ks\t6\nmain.ks\t2x\n\t4\nother.ks\t1\n")
		looks()
		testing.expect_value(t, len(engine.g.interp.dbg.breaks), 2)

		answers := Answers{list = {"in", "over", "out", "continue", "continue"}}
		testing.expect_value(t, goes_with(t, &answers).(i64), 30)
		for want, i in ([]string{
			"P\tmain.ks\t6\t1\nF\tgo\tmain.ks\t6\nL\ti\tint\t0\nS\ttotal\tint\t0\n",
			"P\tmain.ks\t10\t2\nF\tadd\tmain.ks\t10\nF\tgo\tmain.ks\t6\nL\tn\tint\t0\nS\ttotal\tint\t0\n",
			"P\tmain.ks\t11\t3\nF\tadd\tmain.ks\t11\nF\tgo\tmain.ks\t6\nL\tn\tint\t0\nL\tmore\tint\t0\nS\ttotal\tint\t0\n",
			"P\tmain.ks\t6\t4\nF\tgo\tmain.ks\t6\nL\ti\tint\t1\nS\ttotal\tint\t0\n",
			"P\tmain.ks\t6\t5\nF\tgo\tmain.ks\t6\nL\ti\tint\t2\nS\ttotal\tint\t10\n",
		}) { if i < len(answers.seen) { testing.expect_value(t, answers.seen[i], want) } else { testing.fail_now(t, "it did not stop so many times") } }

		// a place that is taken away right before it goes on: it does not stop there again
		again := Answers{list = {"-continue", "continue", "continue"}}
		goes_with(t, &again)
		testing.expect_value(t, len(again.seen), 1)
		what_it_said()
	})
}

@(test)
where_the_game_is_to_stop :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		open_project({"project.nuvia", "name = Stops\nmain_scene = main.nscn\n"}, {"main.nscn", "[Node] Main\n    script = \"player.ks\"\n"}, {"player.ks", "extends Node\n"},
			{"enemies/slime.ks", "extends Node\n"}, {"enemies/bat 2.ks", "extends Node\n"})
		defer close_project()
		places :: proc() -> string {
			sb := strings.builder_make(context.temp_allocator)
			for p, i in editor.dbg_places() { fmt.sbprintf(&sb, "%s%s:%d", i > 0 ? ", " : "", p.path, p.line + 1) }
			return strings.to_string(sb)
		}
		for p in ([]editor.Dbg_Place{{"player.ks", 9}, {"player.ks", 2}, {"enemies/slime.ks", 1}, {"enemies/bat 2.ks", 0}, {"player.ks", 4}}) { editor.dbg_set(p.path, p.line, true) }
		editor.dbg_set("player.ks", 4, false)
		editor.dbg_set("nobody.ks", 4, false)
		testing.expect_value(t, places(), "enemies/bat 2.ks:1, enemies/slime.ks:2, player.ks:3, player.ks:10")

		// they go with their files, though nobody has those scripts open, and are there the next time
		testing.expect(t, editor.move_path("enemies", "monsters/small"))
		testing.expect(t, editor.rename_path("player.ks", "hero"))
		testing.expect_value(t, places(), "monsters/small/bat 2.ks:1, monsters/small/slime.ks:2, hero.ks:3, hero.ks:10")
		editor.dbg = {}
		editor.dbg_load_breaks()
		testing.expect_value(t, places(), "monsters/small/bat 2.ks:1, monsters/small/slime.ks:2, hero.ks:3, hero.ks:10")
		editor.dbg_files_gone("monsters/small/slime.ks")
		testing.expect_value(t, places(), "monsters/small/bat 2.ks:1, hero.ks:3, hero.ks:10")
		editor.dbg_files_gone("monsters")
		testing.expect_value(t, places(), "hero.ks:3, hero.ks:10")
		editor.dbg_files_gone("")
		testing.expect_value(t, places(), "")
		what_it_said()
	})
}

@(test)
what_the_console_understands :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		open_project({"main.nscn", "[Node] Main\n"}, {"player.ks", "extends Node\n"}, {"enemies/bat 2.ks", "extends Node\n"})
		defer { close_project(); editor.out = {} }
		Line :: struct { text: string, level: editor.Level, path: string, y: int }
		for l in ([]Line{
			{"error: player.ks:5: array index 5 out of range (size 1)", .Error, "player.ks", 4},
			{"player.ks:3: runtime error: division by zero", .Error, "player.ks", 2},
			{"warning: main.nscn:1: that means nothing", .Warning, "main.nscn", 0},
			{"  at _process (enemies/bat 2.ks:12)", .Plain, "enemies/bat 2.ks", 11},
			{"somewhere.ks:3: it is not of this project", .Plain, "", 0},
			{"12:30, no errors", .Plain, "", 0},
			{"apksigner: signing FAILED", .Error, "", 0},
			{"Warning: something of another tool", .Warning, "", 0},
			{"player.ks: nothing", .Plain, "", 0},
			{"", .Plain, "", 0},
		}) {
			testing.expectf(t, editor.line_level(l.text) == l.level, "%q is %v", l.text, editor.line_level(l.text))
			path, y, ok := editor.line_place(l.text)
			testing.expectf(t, path == l.path && y == l.y && ok == (l.path != ""), "%q is of %q, %d", l.text, path, y)
		}

		// what a program writes in a file is seen as it comes, and what was cleaned does not come back
		file := "build/test_project/.nuvia/play.log"
		os.make_directory_all("build/test_project/.nuvia")
		_ = os.write_entire_file(file, transmute([]u8)string("one\ntwo\n"))
		editor.output_from(file)
		testing.expect(t, editor.output_look() && editor.out.text == "one\ntwo\n" && !editor.output_look())
		editor.output_clear()
		testing.expect_value(t, editor.out.text, "")
		_ = os.write_entire_file(file, transmute([]u8)string("one\ntwo\nthree"))
		testing.expect(t, editor.output_look() && editor.out.text == "three")
		editor.output_add("-- the end --")
		testing.expect_value(t, editor.out.text, "three\n-- the end --\n")
		long := strings.repeat("0123456789 a line that is not short\n", 4000, context.temp_allocator)
		_ = os.write_entire_file(file, transmute([]u8)long)
		editor.output_from(file)
		testing.expect(t, editor.output_look() && len(editor.out.text) > editor.OUTPUT_SEEN / 2 && len(editor.out.text) <= editor.OUTPUT_SEEN && strings.has_prefix(editor.out.text, "0123"))
	})
}
