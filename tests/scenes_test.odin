package tests

import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"
import "../src/engine"
import ks "../src/kscript"

// Reads a scene the way the editor does it, and gives it back written again.
@(private = "file")
again :: proc(t: ^testing.T, text: string, loc := #caller_location) -> string {
	root, err := engine.parse_scene(text, "again.nscn")
	testing.expect_value(t, err, "", loc = loc)
	if root == nil { return "" }
	out := engine.scene_to_string(root, context.temp_allocator)
	engine.node_destroy(root)
	return out
}

@(private = "file")
SLIME_KS :: "extends Node2D\n@export var speed: float = 1.0\n@export var title = \"x\"\n@export var friends: Array = []\nvar hidden = 1\n"
@(private = "file")
SLIME :: "[Node2D] Slime\n    script = \"slime.ks\"\n    speed = 3.5\n    [Sprite2D] Body\n        modulate = \"#00ff00\"\n        [Label] Tag\n            text = \"hi\"\n    [Label] Eye\n    [Label] Eye\n        text = \"right\"\n"

@(test)
every_example_scene_comes_back_the_same :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		engine.g.edit_mode = true
		dirs, _ := os.read_all_directory_by_path("examples", context.temp_allocator)
		count := 0
		for dir in dirs {
			if dir.type != .Directory { continue }
			engine.vfs_mount_dir(fmt.tprintf("examples/%s", dir.name))
			project, _ := engine.vfs_text("project.nuvia")
			engine.g.project = engine.parse_project(project)
			files, _ := engine.project_files(fmt.tprintf("examples/%s", dir.name))
			for file in files {
				if !strings.has_suffix(file.rel, ".nscn") { continue }
				root, err := engine.load_scene(file.rel)
				testing.expect_value(t, err, "")
				if root == nil { continue }
				first := engine.scene_to_string(root, context.temp_allocator)
				engine.node_destroy(root)
				second := again(t, first)
				testing.expectf(t, first == second, "%s/%s\n%s\n---- and then\n%s", dir.name, file.rel, first, second)
				count += 1
			}
			engine.scenes_forget()
			ks.gc_collect(&engine.g.interp)
		}
		testing.expect(t, count >= 25)
	})
}

// Game.preload: what something needs is in memory before it is used, and nothing of it has run.
@(test)
what_is_read_beforehand :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		read :: proc(name: string) -> bool {
			_, scene := engine.g.scenes[name]
			_, picture := engine.g.textures[name]
			_, script := engine.g.interp.scripts[name]
			_, sound := engine.audio.sounds[name]
			return scene || picture || script || sound
		}
		dot := [4]u8{255, 0, 0, 255}
		png := string(engine.png_of(dot[:], 1, 1))
		wav, _ := engine.read_file("examples/lamplighter/sounds/hit.wav", context.temp_allocator)
		KING :: "[Sprite2D] King\n    script = \"king.ks\"\n    roar = \"cries/roar.wav\"\n    goes_to = \"far/away.nscn\"\n    texture = \"art/king.png\"\n    [foes/parts/crown.nscn] Crown\n"
		dir := project_with({"foes/king.nscn", KING}, {"foes/parts/crown.nscn", "[Sprite2D] Crown\n    texture = \"art/crown.png\"\n"}, {"foes/broken.nscn", "[Sprite2D Oh\n"}, {"far/away.nscn", "[Node] Away\n"},
			{"king.ks", "extends Sprite2D\n@export var roar = \"\"\n@export var goes_to = \"\"\nvar a = shout()\nfunc shout():\n    print(\"it ran\")\n    return 1\n"},
			{"art/king.png", png}, {"art/crown.png", png}, {"art/more/other.png", png}, {"art/bad.png", "nothing"}, {"cries/roar.wav", string(wav)}, {"notes.txt", "hello"},
			{"main.ks", `func one(): Game.preload("foes/king.nscn")
func folder(): Game.preload("Art" if Nuvia.is_editor else "art")
func several(): Game.preload(["far", "foes/king.nscn"])
func empty(): Game.preload([])
func wrong_1(): Game.preload("foes/kin.nscn")
func wrong_2(): Game.preload("nowhere")
func wrong_3(): Game.preload(["art", 3])
func wrong_4(): Game.preload("art/bad.png")
func wrong_5(): Game.preload("foes/broken.nscn")
func wrong_6(): Game.preload("../out.png")
func wrong_7(): Game.preload("")
`}, {"main.nscn", "[Node] Main\n    script = \"main.ks\"\n"})
		main, err := engine.load_scene("main.nscn")
		if !testing.expect_value(t, err, "") { return }
		engine.node_add_child(engine.g.root, main)

		for f in ([]string{"foes/king.nscn", "foes/parts/crown.nscn", "king.ks", "art/king.png", "art/crown.png", "cries/roar.wav"}) { testing.expect(t, !read(f), f) }
		call(main, "one")
		for f in ([]string{"foes/king.nscn", "foes/parts/crown.nscn", "king.ks", "art/king.png", "art/crown.png", "cries/roar.wav"}) { testing.expect(t, read(f), f) }
		testing.expect(t, !read("far/away.nscn") && !read("art/more/other.png")) // another place, and somebody else's
		call(main, "folder")
		testing.expect(t, read("art/more/other.png"))
		call(main, "several")
		testing.expect(t, read("far/away.nscn"))
		call(main, "empty")
		said(t, "")
		for want, i in ([]string{"there is no scene foes/kin.nscn", `there is no file nor folder called "nowhere"`, "must be a path, like", "art/bad.png cannot be read", "foes/broken.nscn:1", "../out.png is not there", "there is no file nor folder"}) {
			call(main, fmt.tprintf("wrong_%d", i + 1))
			m := what_it_said()
			testing.expectf(t, strings.contains(m, "main.ks:") && strings.contains(m, "preload: ") && strings.contains(m, want), "%d: %s", i + 1, m)
		}

		// in an exported game the files are the ones of its pack
		here := engine.vfs_below("art")
		files, _ := engine.project_files(dir)
		pack, _ := engine.pack_files(files)
		testing.expect(t, engine.vfs_mount_pack(pack))
		there := engine.vfs_below("art")
		testing.expect_value(t, strings.join(there, " ", context.temp_allocator), "art/bad.png art/crown.png art/king.png art/more/other.png")
		testing.expect_value(t, strings.join(here, " ", context.temp_allocator), strings.join(there, " ", context.temp_allocator))
		testing.expect(t, len(engine.vfs_below("ART")) == 4 && len(engine.vfs_below("ar")) == 0 && len(engine.vfs_below("")) == 0)
		engine.vfs.pack = nil
	})
}

@(test)
a_scene_inside_another :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		MAIN :: "[Node2D] Main\n    [enemies/slime.nscn] Slime1\n        speed = 9\n        position = Vec2(300, 80)\n        $Body.modulate = \"#ff0000\"\n        $\"Eye#2\".text = \"left\"\n        [Label] Extra\n        [Sprite2D] Body/Tag/Hat\n            centered = false\n    [enemies/slime.nscn] Slime2\n"
		project_with({"enemies/slime.nscn", SLIME}, {"slime.ks", SLIME_KS}, {"main.nscn", MAIN})
		g := engine.g

		// in a game
		main, err := engine.load_scene("main.nscn")
		testing.expect_value(t, err, "")
		testing.expect_value(t, what_it_said(), "")
		engine.node_add_child(g.root, main)
		one, two := engine.node_get(main, "Slime1"), engine.node_get(main, "Slime2")
		value :: proc(n: ^engine.Node, name: string) -> ks.Value { v, _ := engine.node_get_value(n, name); return v }
		testing.expect(t, one.position == {300, 80} && two.position == {})
		testing.expect(t, ks.field_of(one.native.instance, "speed")^.(f64) == 9 && ks.field_of(two.native.instance, "speed")^.(f64) == 3.5)
		testing.expect(t, engine.node_get(one, "Body").color == {1, 0, 0, 1} && engine.node_get(two, "Body").color == {0, 1, 0, 1})
		testing.expect(t, engine.node_get(one, "Eye#2").text == "left" && engine.node_get(two, "Eye#2").text == "right" && engine.node_get(one, "Eye").text == "")
		testing.expect(t, engine.node_get(one, "Body/Tag/Hat") != nil && engine.node_get(one, "Extra") != nil && engine.node_get(two, "Extra") == nil)
		testing.expect_value(t, value(one, "scene").(string), "enemies/slime.nscn")
		engine.node_destroy(main)

		// in the editor: only what is not as in the other file is written
		g.edit_mode = true
		main, err = engine.load_scene("main.nscn")
		testing.expect_value(t, err, "")
		testing.expect_value(t, engine.scene_to_string(main, context.temp_allocator), MAIN)
		one, two = engine.node_get(main, "Slime1"), engine.node_get(main, "Slime2")
		body := engine.node_get(two, "Body")
		testing.expect(t, body.from == two && one.from == nil && engine.node_get(one, "Extra").from == nil)
		body.position = {5, 0}
		testing.expect(t, strings.contains(engine.node_to_string(main), "[enemies/slime.nscn] Slime2\n        $Body.position = Vec2(5, 0)\n"))
		body.position = {}
		testing.expect_value(t, engine.scene_to_string(main, context.temp_allocator), MAIN)
		testing.expect_value(t, engine.set_scene_property(two, "speed", "4"), "")
		testing.expect_value(t, engine.set_scene_property(two, "friends", "[1, \"b\"]"), "")
		testing.expect(t, strings.contains(engine.node_to_string(main), "Slime2\n        friends = [1, \"b\"]\n        speed = 4\n"))
		testing.expect_value(t, engine.set_scene_property(two, "speed", "3.5"), "")
		engine.forget_script_var(two, "friends")
		testing.expect_value(t, engine.scene_to_string(main, context.temp_allocator), MAIN)
		testing.expect(t, engine.set_scene_property(two, "speed", "\"fast\"") != "" && engine.set_scene_property(two, "hidden", "2") != "" && engine.set_scene_property(two, "sped", "2") != "")

		// one node by itself, for copying it: with the scene it comes from, or whole when it is part of one
		testing.expect_value(t, engine.node_to_string(engine.node_get(one, "Extra")), "[Label] Extra\n")
		testing.expect_value(t, engine.node_to_string(engine.node_get(two, "Body")), "[Sprite2D] Body\n    modulate = \"#00ff00\"\n    [Label] Tag\n        text = \"hi\"\n")

		// what the other file says from now on reaches the ones that did not change it
		slime, _ := strings.replace_all(SLIME, "#00ff00", "#0000ff", context.temp_allocator)
		slime, _ = strings.replace_all(slime, "\"right\"", "\"center\"", context.temp_allocator)
		testing.expect(t, !engine.scenes_changed())
		_ = os.write_entire_file("build/test_project/enemies/slime.nscn", transmute([]u8)slime)
		testing.expect(t, engine.scenes_changed())
		text := engine.scene_to_string(main, context.temp_allocator)
		engine.scenes_refresh()
		engine.node_destroy(main)
		main, err = engine.parse_scene(text, "main.nscn")
		testing.expect_value(t, err, "")
		testing.expect(t, engine.node_get(main, "Slime1/Body").color == {1, 0, 0, 1} && engine.node_get(main, "Slime2/Body").color == {0, 0, 1, 1})
		testing.expect(t, engine.node_get(main, "Slime1/Eye#2").text == "left" && engine.node_get(main, "Slime2/Eye#2").text == "center")
		testing.expect_value(t, engine.scene_to_string(main, context.temp_allocator), MAIN)
		testing.expect_value(t, what_it_said(), "")
		engine.node_destroy(main)
		engine.scenes_forget()
	})
}

@(test)
scenes_with_mistakes :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		project_with({"a.nscn", "[Node] A\n    [b.nscn] B\n"}, {"b.nscn", "[Node] B\n    [a.nscn] A\n"}, {"bad.ks", "func _ready(:\n"}, {"good.ks", SLIME_KS}, {"broken.nscn", "[Node] X\n    [Sprite2D Y\n"},
			{"part.nscn", "[Node2D] Part\n    [Node2D] Body\n        [Node2D] Head\n"})
		g := engine.g
		g.edit_mode = true
		refused := [][2]string{
			{"", "there are no nodes"},
			{"position = 1\n", "t.nscn:1: a scene begins with its root node, like this: [Node2D] Main"},
			{"[Node2D] A\n   [Node2D] B\n", "t.nscn:2: each level takes 4 spaces, and this line has 3"},
			{"[Node2D] A\n        [Node2D] B\n", "t.nscn:2: bad indentation"},
			{"[Node2D] A\n[Node2D] B\n", "t.nscn:2: a scene has one root node"},
			{"[Node2D A\n", "t.nscn:1: missing ']'"},
			{"[Spryte2D] A\n", "there is no node type 'Spryte2D' (did you mean 'Sprite2D'?)"},
			{"[CharacterBody2D] A\n", "Walker2D"},
			{"[Node2D] A\n    hello\n", "t.nscn:2: this is neither a node"},
			{"[Node2D] A\n    $.x = 1\n", "$Body.color"},
		}
		for r in refused {
			root, err := engine.parse_scene(r[0], "t.nscn")
			testing.expectf(t, root == nil && strings.contains(err, r[1]), "%q gives %q, not %q", r[0], err, r[1])
		}
		testing.expect_value(t, what_it_said(), "")

		// the rest goes on without what is wrong, and it is still there after saving
		told_of := [][2]string{
			{"positon = Vec2(1, 2)", "again.nscn:2: a Node2D has no 'positon' (did you mean 'position'?)"},
			{"position = 5", "again.nscn:2: 'position' must be a Vec2, got 5"},
			{"position = Vec2(1", "again.nscn:2: 'position': "},
			{"position = hello", "'position': "},
			{"$Nobody.position = Vec2(1, 2)", "'A' has nothing at 'Nobody'"},
			{"script = \"none.ks\"", "there is no script none.ks"},
			{"script = \"bad.ks\"", "bad.ks:1"},
			{"script = 5", "'script' must be the path of a .ks file"},
		}
		for r in told_of {
			text := fmt.tprintf("[Node2D] A\n    %s\n    [Node] B\n", r[0])
			testing.expect_value(t, again(t, text), text)
			got := what_it_said()
			testing.expectf(t, strings.contains(got, r[1]), "%q gives %q, not %q", r[0], got, r[1])
		}
		testing.expect_value(t, again(t, "[Node2D] A\n    script = \"good.ks\"\n    speed = 2\n"), "[Node2D] A\n    script = \"good.ks\"\n    speed = 2\n")
		testing.expect_value(t, what_it_said(), "")
		testing.expect_value(t, again(t, "[Node2D] A\n    script = \"good.ks\"\n    hidden = 2\n"), "[Node2D] A\n    script = \"good.ks\"\n    hidden = 2\n")
		testing.expect(t, strings.contains(what_it_said(), "@export"))
		testing.expect_value(t, again(t, "[Node2D] A\n    script = \"bad.ks\"\n    speed = 2\n"), "[Node2D] A\n    script = \"bad.ks\"\n    speed = 2\n") // when it is right again, it has its values
		what_it_said()

		// a change in a node that the other scene does not have: the closest one it has, and the line stays
		text := "[Node2D] A\n    [part.nscn] Part\n        $Body/Haed.rotation = 3\n"
		testing.expect_value(t, again(t, text), text)
		said := what_it_said()
		testing.expectf(t, strings.contains(said, "again.nscn:3: 'Part' has nothing at 'Body/Haed' (did you mean 'Head'?)"), "%s", said)

		// a scene that cannot be used leaves an empty node that remembers it
		for scene in ([]string{"nothing.nscn", "broken.nscn", "a.nscn"}) {
			text := fmt.tprintf("[Node2D] M\n    [%s] Here\n        position = Vec2(1, 2)\n", scene)
			root, err := engine.parse_scene(text, "t.nscn")
			testing.expect_value(t, err, "")
			testing.expect(t, engine.node_get(root, "Here") != nil)
			said := what_it_said()
			testing.expect(t, said != "", scene)
			if scene == "a.nscn" { testing.expectf(t, strings.contains(said, "a scene cannot be inside itself: a.nscn > b.nscn > a.nscn"), "%s", said) } else {
				testing.expect_value(t, engine.scene_to_string(root, context.temp_allocator), text)
			}
			engine.node_destroy(root)
		}
		engine.scenes_forget()
	})
}

// Scenes that nobody would write: something comes out, or a message; never a crash, and what comes out can be read again.
@(test)
scenes_of_all_kinds_of_junk :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		project_with({"slime.nscn", SLIME}, {"slime.ks", SLIME_KS})
		engine.g.edit_mode = true
		base := "[Node2D] Main\n    script = \"slime.ks\"\n    speed = 2.5\n    [slime.nscn] S\n        $Body/Tag.text = \"a\\n\\\"b\\\"\"\n        [Label] Body/Hat\n    [TileMap] Map\n        map_offset = Vec2(-3, 2)\n        map = \"1,1,1,-1,2|-1,-1,-1,-1,-1|4,-1,-1,-1,-1\"\n    [Joint2D] J\n        type = \"rope\"\n        a = \"../S\"\n    [Label] L\n        text = \"ñ 字\"\n        color = [2.0, 0.5, 0.0, 1.0]\n"
		testing.expect_value(t, again(t, base), base)
		testing.expect_value(t, what_it_said(), "")
		seed: u32 = 7
		next :: proc(seed: ^u32, n: int) -> int { seed^ = seed^ * 1664525 + 1013904223; return int(seed^ >> 8) % n }
		BITS := [?]string{"[", "]", "$", "\"", "=", "\n", "    ", "/", "#2", ".", "[slime.nscn] ", "|", "-", "99999999999999999999", "Vec2(", "\\", "\x00", "\xff", ";", "*", ","}
		read := 0
		for _ in 0 ..< 1500 {
			sb := strings.builder_make(context.temp_allocator)
			strings.write_string(&sb, base)
			for _ in 0 ..= next(&seed, 3) {
				at := next(&seed, len(sb.buf))
				switch next(&seed, 3) {
				case 0: ordered_remove(&sb.buf, at)
				case 1: inject_at(&sb.buf, at, ..transmute([]u8)BITS[next(&seed, len(BITS))])
				case 2: n := min(next(&seed, 40), len(sb.buf) - at); remove_range(&sb.buf, at, at + n)
				}
				if len(sb.buf) == 0 { break }
			}
			root, err := engine.parse_scene(strings.to_string(sb), "junk.nscn")
			if root == nil { testing.expect(t, err != ""); continue }
			first := engine.scene_to_string(root, context.temp_allocator)
			engine.node_destroy(root)
			second := again(t, first)
			testing.expectf(t, first == second, "from\n%s\n---- comes\n%s\n---- and then\n%s", strings.to_string(sb), first, second)
			read += 1
			if read % 100 == 0 { ks.gc_collect(&engine.g.interp) }
		}
		testing.expectf(t, read > 300, "%d of them could be read", read)
		engine.scenes_forget()
	})
}

@(test)
maps_as_text :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		n, m := engine.node_new(.TileMap), engine.node_new(.TileMap)
		seed: u32 = 3
		next :: proc(seed: ^u32, n: int) -> int { seed^ = seed^ * 1664525 + 1013904223; return int(seed^ >> 8) % n }
		for round in 0 ..< 60 {
			engine.tm_clear(n)
			for _ in 0 ..< next(&seed, 200) {
				x, y := next(&seed, 60) - 30, next(&seed, 30) - 15
				for i in 0 ..< 1 + next(&seed, 12) { engine.tm_set(n, x + i, y, next(&seed, 4) - 1) }
			}
			if round % 10 == 9 { engine.tm_set(n, 500, 900, 7) } // far away
			engine.node_set(m, "map_offset", engine.tm_offset(n))
			_, bad := engine.node_set(m, "map", engine.tm_text(n))
			testing.expect_value(t, bad, "")
			testing.expectf(t, engine.tm_same(n, m), "round %d: %s", round, engine.tm_text(n))
			testing.expect_value(t, engine.tm_text(m), engine.tm_text(n))
		}
		for bad in ([]string{"a", "1*", "1*x", "1**2", "1,,x", "99999999999999999999", "1*99999999999", "1;2"}) {
			before := strings.clone(engine.tm_text(m), context.temp_allocator)
			_, problem := engine.node_set(m, "map", bad)
			testing.expectf(t, problem != "" && engine.tm_text(m) == before, "%q is taken as a map", bad)
		}
		testing.expect(t, !engine.tm_set(n, max(int), 0, 1) && !engine.tm_set(n, 0, min(int), 1))
		engine.node_destroy(n); engine.node_destroy(m)
	})
}

@(test)
a_scene_that_starts_as_another :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		BIG :: "[slime.nscn] Big\n    speed = 7\n    scale = Vec2(2, 2)\n    $Body.modulate = \"#0000ff\"\n    [Label] Body/Crown\n"
		MAIN :: "[Node2D] Main\n    [big.nscn] Boss\n        $Body.modulate = \"#ffffff\"\n        $Body/Crown.text = \"king\"\n        [Label] Name\n"
		project_with({"slime.nscn", SLIME}, {"slime.ks", SLIME_KS}, {"big.nscn", BIG}, {"main.nscn", MAIN})
		g := engine.g
		main, err := engine.load_scene("main.nscn")
		testing.expect_value(t, err, "")
		engine.node_add_child(g.root, main)
		boss := engine.node_get(main, "Boss")
		testing.expect(t, boss.scale == {2, 2} && ks.field_of(boss.native.instance, "speed")^.(f64) == 7)
		testing.expect(t, engine.node_get(boss, "Body").color == {1, 1, 1, 1} && engine.node_get(boss, "Body/Crown").text == "king" && engine.node_get(boss, "Body/Tag").text == "hi")
		engine.node_destroy(main)

		g.edit_mode = true
		big: ^engine.Node
		big, err = engine.load_scene("big.nscn")
		testing.expect(t, err == "" && big.scene_path == "slime.nscn" && big.from == nil && engine.node_get(big, "Body").from == big && engine.node_get(big, "Body/Crown").from == nil)
		testing.expect_value(t, engine.scene_to_string(big, context.temp_allocator), BIG)
		testing.expect_value(t, engine.node_base(big).scale, engine.Vec2{1, 1})
		engine.prop_reset(big, engine.node_base(big), engine.find_prop(.Node2D, "scale"))
		testing.expect(t, !strings.contains(engine.node_to_string(big), "scale"))
		engine.scene_detach(big)
		testing.expect(t, strings.has_prefix(engine.node_to_string(big), "[Node2D] Big\n    script = \"slime.ks\"\n    speed = 7\n") && strings.contains(engine.node_to_string(big), "[Label] Eye"))
		engine.node_destroy(big)

		main, err = engine.load_scene("main.nscn")
		testing.expect_value(t, engine.scene_to_string(main, context.temp_allocator), MAIN)
		boss = engine.node_get(main, "Boss")
		testing.expect(t, engine.node_get(boss, "Body").from == boss && engine.node_get(boss, "Body/Crown").from == boss && engine.scene_top(engine.node_get(boss, "Body/Tag")) == boss)
		testing.expect_value(t, engine.node_base(engine.node_get(boss, "Body")).color, engine.Color{0, 0, 1, 1}) // as big.nscn says, not slime.nscn
		testing.expect(t, engine.scene_uses("main.nscn", "slime.nscn") && engine.scene_uses("big.nscn", "slime.nscn") && !engine.scene_uses("slime.nscn", "big.nscn") && engine.scene_uses("a.nscn", "a.nscn"))
		engine.scene_detach(boss) // now it is made here, but it was still slime.nscn inside big.nscn
		testing.expect(t, boss.scene_path == "" && engine.node_get(boss, "Body").from == nil)
		testing.expect_value(t, what_it_said(), "")
		engine.node_destroy(main)
		engine.scenes_forget()
	})
}

@(test)
names_that_need_care_in_a_scene :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		project_with({"slime.nscn", "[Node2D] Slime\n    [Label] it's a \"tag\"\n    [Label] back\\slash\n    [Label] dot.dot = 1\n"})
		engine.g.edit_mode = true
		text := "[Node2D] Main\n    [slime.nscn] S\n        $\"back\\\\slash\".text = \"b\"\n        $\"dot.dot = 1\".text = \"c\"\n        $\"it's a \\\"tag\\\"\".text = \"a\"\n"
		root, err := engine.parse_scene(text, "t.nscn")
		testing.expect_value(t, err, "")
		testing.expect_value(t, what_it_said(), "")
		s := engine.node_get(root, "S")
		testing.expect(t, s.children[0].text == "a" && s.children[1].text == "b" && s.children[2].text == "c")
		first := engine.scene_to_string(root, context.temp_allocator)
		testing.expect_value(t, again(t, first), first)
		testing.expectf(t, strings.count(first, "$") == 3, "%s", first)
		// a number at the end goes on counting
		for want in ([]string{"Coin", "Coin2", "Coin3"}) {
			n := engine.node_new(.Node, "Coin")
			engine.node_add_child(root, n)
			engine.node_unique_name(root, n)
			testing.expect_value(t, n.name, want)
		}
		n := engine.node_new(.Node, "Coin2")
		engine.node_add_child(root, n)
		engine.node_unique_name(root, n)
		testing.expect_value(t, n.name, "Coin4")
		engine.node_destroy(root)
		engine.scenes_forget()
	})
}

@(test)
the_node_of_a_line :: proc(t: ^testing.T) {
	TEXT :: "# notes\n[Node2D] Main\n    speed = 1\n\n    [ColorRect] Coin\n        size = Vec2(1, 2)\n        [Label] Name\n    [ColorRect] Coin\n        color = \"#fff\"\n        [Label] Name\n            text = \"x\"\n    [slime.nscn] Slime\n        $Body.color = \"#000\"\n        [Label] Body/Extra\n"
	for path, i in ([?]string{"", "", "", "", "Coin", "Coin", "Coin/Name", "Coin#2", "Coin#2", "Coin#2/Name", "Coin#2/Name", "Slime", "Slime/Body"}) {
		testing.expectf(t, engine.scene_node_at(TEXT, i + 1) == path, "line %d: %q, not %q", i + 1, engine.scene_node_at(TEXT, i + 1), path)
	}
	testing.expect_value(t, engine.scene_node_at(TEXT, 1000), engine.scene_node_at(TEXT, 14))
	testing.expect_value(t, engine.scene_node_at("nothing of a scene", 1), "")
	testing.expect_value(t, engine.scene_node_at("", 0), "")
}
