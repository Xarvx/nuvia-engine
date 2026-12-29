package tests

import "base:runtime"
import "core:fmt"
import "core:math"
import "core:math/rand"
import "core:os"
import "core:strings"
import "core:testing"
import "core:time"
import b2 "vendor:box2d"
import "../src/engine"
import ks "../src/kscript"

// What somebody who begins writes, or anybody in a hurry. It cannot work, but the rest of the game goes on, and what is wrong is said in
// words that tell what to do, a few times and no more.

@(private = "file")
CARELESS := [][2]string { // main.ks, and what it is told. "" = nothing: it is odd, but it is not wrong
	// names that nobody calls
	{"func _proces(delta):\n    pass", "main.ks:2: nobody calls _proces(): did you mean _process()?"},
	{"func _Ready():\n    pass", "main.ks:2: nobody calls _Ready(): did you mean _ready()?"},
	{"func _phisics_process(delta):\n    pass", "did you mean _physics_process()?"},
	{"func _input(event):\n    pass", "nobody calls _input(): a key is asked for in _process(delta)"},
	{"func _hit_by(other):\n    pass", ""},
	{"func _proces():\n    pass\nfunc _ready():\n    _proces()", ""}, // it is theirs
	// other languages
	{"let x = 1", "main.ks:2: 'let' cannot be here: variables are written: var name = value"},
	{"x = 1", "a variable is declared with var: var x = ..."},
	{"import random", "each file is one class"},
	{"// the start", "comments begin with #"},
	{"var x = 0\nfunc _ready():\n    x++", "main.ks:4: there is no '++': write x += 1"},
	{"var x = 1;", "write one statement per line"},
	{"func _ready() {\n}", "a block begins with ':'"},
	{"func _ready():\n    if visible then\n        pass", "write ':' instead of 'then'"},
	{"func _ready():\n    if visible:\n        pass\n    else if rotation:\n        pass", "write 'elif'"},
	{"func _ready():\n    print \"hi\"", "goes in parentheses: print(...)"},
	{"func _ready():\n    var v = Vector2(1, 2)", "there is no function 'Vector2': write Vec2"},
	{"func _ready():\n    await 3", "a function cannot stop and wait"},
	{"var a = None", "there is nothing called 'None': write null"},
	{"func _ready():\n    this.position.x = 3", "there is nothing called 'this': write self"},
	{"func _ready():\n    self.hide()", "Node2D has no method 'hide': write visible = false"},
	{"func _ready():\n    self.free()", "queue_free() takes it out of the game"},
	{"func _ready():\n    self.connect(\"ready\", self._ready)", "it is the signal who does it"},
	{"func _ready():\n    self.get_tree().quit()", "Game.quit()"},
	{"func _ready():\n    self.velocity = Vec2(1, 0)", "Node2D has no property 'velocity': Sprite2D, ColorRect, Shape2D, Walker2D and AnimatedSprite2D have it"},
	{"func _ready():\n    self.zoom = 2", "Node2D has no property 'zoom': Camera2D has it"},
	{"func _ready():\n    self.play(\"run\")", "AnimatedSprite2D and Particles2D have it"},
	{"func _ready():\n    Game.load_scene(\"a.nscn\")", "Game.change_scene(\"menu.nscn\")"},
	{"func _ready():\n    print(Input.is_key_down(\"A\"))", "Input.is_key_pressed(\"A\")"},
	{"func _ready():\n    print(“hi”)", "these quotes come from a text editor"},
	{"func _ready():\n    print（1）", "'（' is the wide one of a Chinese or Japanese keyboard: write '('"},
	{"func\u00A0_ready():\n\u00A0\u00A0\u00A0\u00A0print(\"copied\")", "copied"}, // from a web page: it runs
	// slips
	{"func fire():\n    pass\nfunc _ready():\n    fire", "main.ks:5: 'fire' alone does nothing: to call it, write fire()"},
	{"func _ready():\n    rotation == 3", "to give a value, write = once"},
	{"func total(a, b):\n    a + b", "write return before it"},
	{"func _ready():\n    if rotation = 3:\n        pass", "to compare, write =="},
	{"func _ready():\n    print(\"hi)", "this text is never closed: there is no \" at its end"},
	{"func _ready():\n    print(\"hi\"\n    pass", "this '(' is never closed"},
	{"func _ready():\nfunc _process(delta):\n    pass", "main.ks:2: expected indented lines after this ':'"},
	{"func _ready():\n    if visible:\n\tprint(1)\n        print(2)", "Line 4 begins with a tab and line 3 with spaces"},
	{"func _ready():\n    print(1)\n      print(2)", "inconsistent indentation: this line goes further in"},
	{"func _ready():\n    if visible:\n        var x = 3\n    print(x)", "'x' only lives inside the block of line 4"},
	{"func _process(delta):\n    postion.x += 1", "there is nothing called 'postion' (did you mean 'position'?)"},
	{"func _process(delta):\n    $Nope.position.x += 1", "there is no node 'Nope' here"},
	{"func _ready():\n    print(\"score: \" + 10)", "str() makes a text of anything"},
	{"func _ready():\n    if \"10\" > 5:\n        pass", "int() or float() make a number of a text"},
	{"var speed: int = 1.5", "cannot assign float to 'speed: int': int(round(x)) makes one of it"},
	{"var t = 0.25\nfunc _process(delta):\n    t += 0.01\n    $Text.font_size = 40 + t", "must be an int, got 40.26: int(round(x)) makes one of it"},
	{"func _process(delta):\n    position = Vec2(INF, 0)", "must be made of numbers"},
	{"func _process(delta):\n    Audio.play(\"nope\" + str(randi()) + \".wav\")", "that makes 10 like this one"},
	// what never ends
	{"func _process(delta):\n    while true:\n        pass", "It is the third time: _process() is not called any more until the script changes"},
	{"func _ready():\n    var start = Game.time\n    while Game.time - start < 2:\n        pass", "To wait for something, count the time in _process(delta) or use Flux"},
	{"func again():\n    again()\nfunc _process(delta):\n    again()", "stack overflow"},
	{"func _process(delta):\n    while true:\n        var a = \"x\" * 1000000", "too many things made at once"},
	{"func _process(delta):\n    while true:\n        add_child(Node2D.new())", "goes on without end"},
	{"signal s\nfunc _ready():\n    s.connect(self.again)\n    s.emit()\nfunc again():\n    s.emit()", "stack overflow"},
	// nodes that go away while they are used
	{"func _process(delta):\n    queue_free()\n    position.x += 1\n    add_child(Node2D.new())", "add_child: 'Careless' was already freed"},
	{"var enemy = null\nfunc _ready():\n    enemy = $Text\n    enemy.queue_free()\nfunc _process(delta):\n    enemy.position.x += 1", "was freed (check it first: 'if node:')"},
	{"func _process(delta):\n    for c in get_children():\n        c.queue_free()\n        c.queue_free()", ""},
	{"func _ready():\n    add_child(self)", "cannot be inside itself"},
	{"func _process(delta):\n    get_parent().get_parent().queue_free()", "the root of the game cannot be freed"},
	{"func _process(delta):\n    Game.change_scene(\"nope.nscn\")", "there is no scene nope.nscn"},
}

@(test)
careless_scripts :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		FRAMES :: 40
		for c in CARELESS {
			project_with({"main.nscn", "[Node2D] Main\n    [Node2D] Careless\n        script = \"main.ks\"\n        [Label] Text\n    [Node2D] Other\n        script = \"other.ks\"\n"},
				{"main.ks", strings.concatenate({"extends Node2D\n", c[0], "\n"}, context.temp_allocator)}, {"other.ks", "extends Node2D\nvar ticks = 0\nfunc _process(delta):\n    ticks += 1\n"})
			g := engine.g
			clear(&g.interp.scripts) // of another project
			ks.forget_reported(&g.interp)
			g.interp.max_steps = 20_000
			if !testing.expect(t, engine.change_scene("main.nscn"), c[0]) { continue }
			rest := 0.0
			for _ in 0 ..< FRAMES { engine.step(1.0 / 60, &rest) }
			said := what_it_said()
			testing.expectf(t, c[1] == "" ? said == "" : strings.contains(said, c[1]), "%s\n    is told: %s\n    and not: %s", c[0], said, c[1])
			testing.expectf(t, strings.count(said, "\n") <= 14, "%s\n    is told too much:\n%s", c[0], said)
			main := g.root.children[0] if len(g.root.children) > 0 else nil
			other := main != nil ? engine.node_get(main, "Other") : nil
			if !testing.expectf(t, other != nil, "%s\n    has taken the rest away", c[0]) { continue }
			ticks, _ := ks.field_of(other.native.instance, "ticks")^.(i64)
			testing.expectf(t, ticks >= FRAMES - 1, "%s\n    has stopped the rest: %d", c[0], ticks)
			free_all(context.temp_allocator)
		}
	})
}

// The same project, saved by programs that do not know of UTF-8.
@(test)
files_written_by_any_program :: proc(t: ^testing.T) {
	wide :: proc(s: string, big: bool) -> string { // UTF-16, with its mark
		out := make([dynamic]u8, context.temp_allocator)
		put :: proc(out: ^[dynamic]u8, u: u16, big: bool) { a, b := u8(u), u8(u >> 8); append(out, big ? b : a, big ? a : b) }
		put(&out, 0xFEFF, big)
		for r in s { put(&out, u16(r), big) }
		return string(out[:])
	}
	letters :: proc(s: string) -> string { // the ones of Windows
		out := make([dynamic]u8, context.temp_allocator)
		for r in s { append(&out, u8(r)) }
		return string(out[:])
	}
	with_game(t, proc(t: ^testing.T) {
		SCENE :: "[Node2D] Main\n    script = \"main.ks\"\n    [Label] Text\n        text = \"señal\"\n"
		SCRIPT :: "extends Node2D\n\nfunc _ready():\n    print($Text.text, \"ñandú\")\n"
		old_mac, _ := strings.replace_all(SCRIPT, "\n", "\r", context.temp_allocator)
		dos, _ := strings.replace_all(SCRIPT, "\n", "\r\n", context.temp_allocator)
		mark := strings.concatenate({"\xEF\xBB\xBF", SCRIPT}, context.temp_allocator)
		half := strings.concatenate({SCRIPT, "# ", letters("mañana"), " y ñ\n"}, context.temp_allocator) // two programs, one after the other
		for script in ([]string{SCRIPT, old_mac, dos, mark, half, letters(SCRIPT), wide(SCRIPT, false), wide(SCRIPT, true)}) {
			for scene in ([]string{SCENE, letters(SCENE), wide(SCENE, false)}) {
				project_with({"main.nscn", scene}, {"main.ks", script}, {"project.nuvia", wide("name = \"Año\"\nwidth = 321\n", false)})
				engine.scenes_forget()
				clear(&engine.g.interp.scripts)
				testing.expect(t, engine.change_scene("main.nscn"))
				testing.expect_value(t, what_it_said(), "señal ñandú\n")
				text, _ := engine.vfs_text("project.nuvia")
				p := engine.parse_project(text)
				testing.expect(t, p.name == "Año" && p.width == 321)
				engine.project_destroy(&p)
			}
		}
	})
}

// ---------------- too much of everything ----------------

@(test)
bodies_born_at_the_same_point :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		root := engine.g.root
		many: [600]^engine.Node // two circles, a heap of circles and one of boxes
		for &n, i in many {
			n = new_in(root, .ColorRect, "N")
			n.body, n.size, n.gravity_scale = .Dynamic, {20, 20}, 0
			n.outline = i < 300 ? .Circle : .Box
			n.position = i < 2 ? {-90000, 0} : i < 300 ? {0, 0} : {90000, 0}
		}
		rest := 0.0
		begun := time.tick_now()
		for _ in 0 ..< 60 { engine.step(1.0 / 60, &rest); engine.frame_over() }
		took := time.duration_seconds(time.tick_since(begun))
		testing.expectf(t, took < 8, "it takes %.1f s", took) // it was 34 s, and with the program optimised
		apart := math.abs(many[0].position.x - many[1].position.x) + math.abs(many[0].position.y - many[1].position.y)
		testing.expectf(t, apart > 15 && apart < 60, "two circles are %.1f away", apart)
		for a, i in many {
			testing.expect(t, engine.tame(a.position, 1e6))
			for b in many[i + 1:] {
				d := a.position - b.position
				if abs(d.x) + abs(d.y) < 4 { testing.expectf(t, false, "%v and %v are still one inside the other", a.position, b.position); return }
			}
		}
	})
}

@(test)
bodies_out_of_control :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) { // a car whose body has no size, tied to its wheels
		project_with({"main.nscn", `[Node2D] Main
    [ColorRect] Chassis
        position = Vec2(400, 440)
        body = "dynamic"
        mass = 3
    [ColorRect] WheelA
        position = Vec2(396, 462)
        shape = "circle"
        body = "dynamic"
        size = Vec2(30, 30)
    [ColorRect] WheelB
        position = Vec2(454, 462)
        shape = "circle"
        body = "dynamic"
        size = Vec2(30, 30)
    [Joint2D] AxleA
        position = Vec2(411, 477)
        rotation = 90
        type = "wheel"
        a = "../WheelA"
        b = "../Chassis"
        hertz = 5
        damping = 0.7
    [Joint2D] AxleB
        position = Vec2(469, 477)
        rotation = 90
        type = "wheel"
        a = "../WheelB"
        b = "../Chassis"
        hertz = 5
        damping = 0.7
`})
		testing.expect(t, engine.change_scene("main.nscn"))
		main := engine.g.root.children[0]
		rest := 0.0
		for _ in 0 ..< 300 {
			engine.step(1.0 / 60, &rest)
			for c in main.children { if !testing.expectf(t, engine.tame(c.position, 1e6) && abs(c.rotation) < 1e9, "%s is at %v", c.name, c.position) { return } }
		}
		testing.expect_value(t, what_it_said(), "")
		// and one that gets there in any other way goes back, and goes on
		n := engine.node_get(main, "WheelA")
		at := n.position
		b2.Body_SetTransform(n.rec2.body, {3e12, 0}, b2.Rot_identity)
		b2.Body_SetLinearVelocity(n.rec2.body, {5, 0})
		engine.step(1.0 / 60, &rest)
		testing.expectf(t, n.position == at, "%v is not %v", n.position, at)
		said := what_it_said()
		testing.expectf(t, strings.contains(said, "'WheelA' went out of control, so it is back where it was"), said)
		for _ in 0 ..< 30 { engine.step(1.0 / 60, &rest) }
		testing.expectf(t, engine.tame(n.position, 1e6) && n.position != at, "%v", n.position)
	})
}

// What is so large, so far or so long that no number says it: each thing does what it can, or says that it cannot, and stays where it was.
@(test)
numbers_without_end :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		project_with({"main.ks", `extends Node2D
func _process(delta):
    $Huge/Thing.global_position = Vec2(5e29, 1e30)
    $Huge/Thing.look_at(Vec2(-3e38, 1))
    $Tiny/Thing.global_position = Vec2(1e10, 0)
`}, {"deep.ks", `extends Node3D
func _process(delta):
    $Eye.orbit(Vec3(3, 0, 0), 3e38, 90, 45)
    $Thing.look_at(Vec3(-3e38, 1, 3e38))
func _physics_process(delta):
    $Thing.global_position = Vec3(3e38, 0, -3e38)
`}, {"main.nscn", `[Node2D] Main
    script = "main.ks"
    [Particles2D] Dust
        life = 3e38
        head_start = 3e38
        rate = 1000
    [Particles3D] Smoke
        life = 3e38
        head_start = 3e38
        rate = 1000
    [ColorRect] Box
        body = "dynamic"
    [Mesh3D] Ball
        body = "dynamic"
        mass = 0.000001
        gravity_scale = 1000000000000
        spin = Vec3(3e38, -1, 1000)
        scale = Vec3(1, 45, 1000)
    [Node2D] Tiny
        scale = Vec2(1e-30, 1e-30)
        [Node2D] Thing
            position = Vec2(3, 4)
    [Node2D] Huge
        scale = Vec2(1e30, 1e30)
        [Node2D] Thing
        [Joint2D] Pin
            position = Vec2(3e38, 5)
            a = "../../Box"
        [Joint2D] Rope
            type = "rope"
            position = Vec2(-3e38, 5)
            length = 3e38
            a = "../../Box"
        [Walker2D] Somebody
            position = Vec2(100, 0)
        [Menu] Choices
            [TouchButton] Yes
                text = "yes"
            [TouchButton] No
                text = "no"
    [Node3D] Huge3
        script = "deep.ks"
        scale = Vec3(3e38, 3e38, 3e38)
        [Node3D] Thing
            position = Vec3(3, 4, 5)
        [Camera3D] Eye
        [Joint3D] Pin
            position = Vec3(3e38, 5, 0)
            a = "../../Ball"
        [Walker3D] Somebody
            position = Vec3(100, 0, 0)
`})
		testing.expect(t, engine.change_scene("main.nscn"))
		main, rest := engine.g.root.children[0], 0.0
		for _ in 0 ..< 20 { engine.step(1.0 / 60, &rest) }
		look :: proc(t: ^testing.T, n: ^engine.Node) {
			testing.expectf(t, n.position - n.position == {} && n.rotation - n.rotation == 0 && n.pos3 - n.pos3 == {} && n.rot3 - n.rot3 == {}, "%s is at %v, %v, turned %v, %v", n.name, n.position, n.pos3, n.rotation, n.rot3)
			for c in n.children { look(t, c) }
		}
		look(t, main)
		there := engine.node_get(main, "Huge/Thing").position
		testing.expectf(t, engine.tame(there - {0.5, 1}, 0.001), "%v", there)
		testing.expect_value(t, engine.node_get(main, "Tiny/Thing").position, engine.Vec2{3, 4})
		testing.expect_value(t, engine.node_get(main, "Huge3/Thing").pos3, engine.Vec3{3, 4, 5})
		for name in ([]string{"Dust", "Smoke"}) {
			out := len(engine.node_get(main, name).cloud.all)
			testing.expectf(t, out > 0 && out <= 10_000, "%s: %d", name, out)
		}
		said := what_it_said()
		for name in ([]string{"Tiny", "Huge3"}) { testing.expectf(t, strings.contains(said, fmt.tprintf("cannot be there: the numbers are too large for something that is inside %s", name)), said) }
	})
}

@(test)
a_game_that_says_too_much :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		out :: proc(text: string) { strings.write_string(&told, text); strings.write_byte(&told, '\n') }
		for i in 0 ..< 30_000 { engine.game_says("hello", out) }
		said := what_it_said()
		count := strings.count(said, "\n")
		testing.expectf(t, count > 9_000 && count < 14_000 && strings.contains(said, "this game is saying too much"), "%d lines", count)
		engine.g.talk.at._nsec -= 60 * i64(time.Second) // a minute goes by
		engine.game_says("one more", out)
		said = what_it_said()
		testing.expectf(t, strings.has_suffix(said, " lines were left out)\none more\n"), said)
		engine.game_says(strings.repeat("ñ", 200_000, context.temp_allocator), out)
		said = what_it_said()
		testing.expect(t, len(said) < 101_000 && strings.has_suffix(said, "bytes more)\n"))
	})
}

@(test)
nodes_without_end :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		project_with({"main.ks", "extends Node2D\nvar made = 0\nfunc _process(delta):\n    for i in 30000:\n        Node2D.new()\n        kept.append(Node2D.new())\n        made += 1\nvar kept = []\n"})
		n := new_in(engine.g.root, .Node2D, "N")
		testing.expect_value(t, engine.attach_script(n, "main.ks"), "")
		rest := 0.0
		for _ in 0 ..< 6 { engine.step(1.0 / 60, &rest); ks.gc_collect(&engine.g.interp) }
		said := what_it_said()
		testing.expectf(t, strings.contains(said, "there are 100000 nodes already") && strings.count(said, "\n") <= 3, said)
		made, _ := ks.field_of(n.native.instance, "made")^.(i64)
		testing.expectf(t, made > 90_000 && made < 110_000, "%d", made)
	})
}

// A scene that adds itself in each frame would be twice as many in the next one: it is told what to write in its place.
@(test)
a_scene_inside_itself :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		scene :: proc(name, code: string) -> bool {
			PARTS :: "    [Node2D] A\n    [Node2D] B\n    [Node2D] C\n    [Node2D] D\n"
			project_with({fmt.tprintf("%s.ks", name), code}, {fmt.tprintf("%s.nscn", name), fmt.tprintf("[Node2D] Main\n    script = \"%s.ks\"\n%s", name, name == "tree" ? "" : PARTS)})
			return engine.change_scene(fmt.tprintf("%s.nscn", name))
		}
		rest := 0.0
		for c in ([][4]string{ // inside itself, or beside
			{"often", "_process(delta)", "add_child", "instantiate: often.nscn makes itself again in each frame, and so does each one of them: they would be twice as many each time, without end. The ones it made are gone"},
			{"twice", "_process(delta)", "get_parent().add_child", "instantiate: twice.nscn makes itself again in each frame, and so does each one of them"},
			{"born", "_ready()", "add_child", "add_child: born.nscn is put inside itself again and again, and that has no end"},
		}) {
			testing.expect(t, scene(c[0], fmt.tprintf("extends Node2D\nfunc %s:\n    %s(Game.instantiate(\"%s.nscn\"))\n", c[1], c[2], c[0])))
			most := 0
			for _ in 0 ..< 16 { engine.step(1.0 / 60, &rest); most = max(most, engine.g.placed) }
			said := what_it_said()
			testing.expectf(t, strings.contains(said, c[3]) && strings.contains(said, fmt.tprintf("To begin a scene again: Game.change_scene(\"%s.nscn\")", c[0])), said)
			testing.expectf(t, most < 4000, "%s: %d nodes", c[0], most)
			if c[0] != "born" { testing.expect_value(t, engine.g.placed, 5) } // the first one goes on
		}
		// a tree whose branches are trees
		testing.expect(t, scene("tree", "extends Node2D\nfunc _ready():\n    if get_node(\"../../../..\"):\n        return\n    for i in 3:\n        add_child(Game.instantiate(\"tree.nscn\"))\n"))
		testing.expect_value(t, what_it_said(), "")
		testing.expect_value(t, engine.g.placed, 1 + 3 + 9 + 27)
	})
}

// The one that does it once in each frame, and the others do not, comes to have too many as well, but little by little: there it stops.
// And a fire that spreads as fast as it can has nothing to do with this.
@(test)
a_scene_that_makes_more :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		project_with({"level.nscn", strings.concatenate({"[Node2D] Main\n    script = \"level.ks\"\n", strings.repeat("    [Node2D] Part\n", 200, context.temp_allocator)}, context.temp_allocator)},
			{"level.ks", "extends Node2D\nvar life = 100\nfunc _process(delta):\n    if get_parent().name == \"root\":\n        add_child(Game.instantiate(\"level.nscn\"))\n"},
			{"fire.nscn", "[Node2D] Fire\n    script = \"fire.ks\"\n    [Node2D] Light\n    [Node2D] Smoke\n"},
			{"fire.ks", "extends Node2D\nvar spread = false\nfunc _process(delta):\n    if spread:\n        return\n    spread = true\n    for x in [-1, 0, 1]:\n        for y in [-1, 0, 1]:\n            var at = position + Vec2(x, y)\n            if get_parent().burns(at):\n                var other = Game.instantiate(\"fire.nscn\")\n                other.position = at\n                get_parent().add_child(other)\n"},
			{"field.nscn", "[Node2D] Field\n    script = \"field.ks\"\n"},
			{"field.ks", "extends Node2D\nvar taken = {}\nfunc _ready():\n    if burns(Vec2(0, 0)):\n        add_child(Game.instantiate(\"fire.nscn\"))\nfunc burns(at):\n    if str(at) in taken or abs(at.x) > 20 or abs(at.y) > 20:\n        return false\n    taken[str(at)] = true\n    return true\n"})
		testing.expect(t, engine.change_scene("level.nscn"))
		rest := 0.0
		for _ in 0 ..< 60 { engine.step(1.0 / 60, &rest) }
		said := what_it_said()
		testing.expectf(t, strings.contains(said, "instantiate: level.nscn makes itself again and again, and there are already 10000 nodes: it makes no more"), said)
		testing.expectf(t, engine.g.placed > 10_000 && engine.g.placed < 10_300, "%d", engine.g.placed)
		testing.expect(t, engine.change_scene("field.nscn"))
		for _ in 0 ..< 30 { engine.step(1.0 / 60, &rest) }
		testing.expect_value(t, what_it_said(), "")
		testing.expect_value(t, engine.g.placed, 1 + 41 * 41 * 3)
	})
}

// In a game with a lot of nodes, a few that make themselves again are nothing.
@(test)
a_scene_that_divides :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		project_with({"many.nscn", "[Node2D] Main\n    script = \"many.ks\"\n"}, {"many.ks", "extends Node2D\nfunc _ready():\n    for i in 12000:\n        add_child(Node2D.new())\n    add_child(Game.instantiate(\"cell.nscn\"))\n"},
			{"cell.nscn", "[Node2D] Cell\n    script = \"cell.ks\"\n"}, {"cell.ks", "extends Node2D\nvar left = 6\nfunc _process(delta):\n    if left > 0:\n        left -= 1\n        var other = Game.instantiate(\"cell.nscn\")\n        other.left = left\n        get_parent().add_child(other)\n"})
		testing.expect(t, engine.change_scene("many.nscn"))
		rest := 0.0
		for _ in 0 ..< 12 { engine.step(1.0 / 60, &rest) }
		said := what_it_said()
		testing.expectf(t, strings.count(said, "\n") == 1 && strings.contains(said, "already 10000 nodes in the game"), said)
		testing.expect_value(t, engine.g.placed, 1 + 12000 + 64)
	})
}

// When a step of the physics takes longer than what it plays, a frame has one and not five: more of them would only be more waiting.
@(test)
steps_that_are_slow :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		project_with({"main.ks", "extends Node\nvar times = 0\nvar work = 0\nfunc _physics_process(delta):\n    times += 1\n    for i in work: pass\n"})
		n := new_in(engine.g.root, .Node, "N")
		testing.expect_value(t, engine.attach_script(n, "main.ks"), "")
		for c in ([][2]i64{{0, 5}, {5_000_000, 1}}) {
			ks.field_of(n.native.instance, "times")^, ks.field_of(n.native.instance, "work")^ = i64(0), c[0]
			rest := 0.0
			engine.step(0.25, &rest)
			testing.expect_value(t, ks.field_of(n.native.instance, "times")^.(i64), c[1])
		}
	})
}

// A thousand scripts that do a little each are too much for a frame: some of them wait for the next one, and then they go first.
@(test)
all_the_scripts_of_a_frame :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		project_with({"main.ks", "extends Node\nvar times = 0\nfunc _process(delta):\n    times += 1\n    for i in 20000: pass\n"})
		nodes: [64]^engine.Node
		for &n in nodes { n = new_in(engine.g.root, .Node, "N"); testing.expect_value(t, engine.attach_script(n, "main.ks"), "") }
		engine.g.together.most = 0.01
		rest := 0.0
		for _ in 0 ..< 12 { engine.step(1.0 / 60, &rest) }
		least, most := max(i64), i64(0)
		for n in nodes { times := ks.field_of(n.native.instance, "times")^.(i64); least = min(least, times); most = max(most, times) }
		testing.expectf(t, most < 12 && most - least <= 1, "from %d to %d times", least, most)
		said := what_it_said()
		testing.expectf(t, strings.contains(said, "the scripts of a single frame take several seconds, so some of them wait for the next one: there are 64 nodes with _process, and 64 of them are main.ks.") && strings.count(said, "\n") == 1, said)
		engine.g.together.most = 0
		for _ in 0 ..< 3 { engine.step(1.0 / 60, &rest) }
		for n in nodes { testing.expect(t, ks.field_of(n.native.instance, "times")^.(i64) >= least + 3) }
	})
}

// Hundreds of floors in the same place, and hundreds of things on them: each pair takes memory, and there is an end to it.
@(test)
too_many_pairs :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		for i in 0 ..< 600 {
			n := new_in(engine.g.root, .ColorRect, "R")
			n.size, n.body = {40, 40}, i % 2 == 0 ? .Static : .Dynamic
		}
		rest := 0.0
		for _ in 0 ..< 3 { engine.step(1.0 / 60, &rest) }
		testing.expect_value(t, what_it_said(), "Physics2D: too many things touch at the same time, some go through others\n")
	})
}

// ---------------- examples that somebody has spoiled ----------------

// Two or three things of an example, changed at random: a line less, a number for another one, a name for another one, some letters less.
// Whatever it says, it ends. (The same dice every time: what fails here fails always.)
@(test)
spoiled_examples :: proc(t: ^testing.T) {
	engine_turn()
	old := engine.g
	context.allocator = runtime.default_allocator()
	defer engine.g = old
	NUMBERS := []string{"0", "-1", "0.5", "1e9", "1e30", "-1e-30", "INF", "(INF - INF)", "9223372036854775807", "null", "\"\"", "\"x\"", "[]", "{}", "[1, 2, 3]", "true", "Vec2(1e20, -1e20)", "Vec3(1e20, 0, -1)", "self", "print", "7", "100000"}
	names := make([dynamic]string)
	for p in engine.PROPS { append(&names, p.name) }
	for m in engine.NODE_METHODS { append(&names, m.use[:strings.index_byte(m.use, '(')]) }
	for n in engine.NODE_KIND_NAMES { append(&names, n) }
	words :: proc(s: string, digits: bool) -> [dynamic][2]int { // from, to
		letter :: proc(c: u8) -> bool { return c == '_' || (c | 32 >= 'a' && c | 32 <= 'z') || (c >= '0' && c <= '9') }
		out := make([dynamic][2]int)
		for i := 0; i < len(s); {
			if !letter(s[i]) { i += 1; continue }
			from := i
			for i < len(s) && letter(s[i]) { i += 1 }
			if !digits || (s[from] >= '0' && s[from] <= '9') { append(&out, [2]int{from, i}) }
		}
		return out
	}
	for name, turn in ([]string{"joints", "tilemap", "physics2d", "flux", "touch", "gamepad", "shapes2d", "globals", "konsole", "physics3d", "joints3d", "animation"}) {
		dir, to := strings.concatenate({"examples/", name}), strings.concatenate({"build/test_spoiled/", name})
		files, _ := engine.project_files(dir, "", nil)
		sources := make([dynamic]string)
		for f in files {
			path := strings.concatenate({to, "/", f.rel})
			os.make_directory_all(path[:strings.last_index_byte(path, '/')])
			testing.expect(t, engine.copy_file_whole(strings.concatenate({dir, "/", f.rel}), path), path)
			if strings.has_suffix(f.rel, ".ks") || strings.has_suffix(f.rel, ".nscn") { append(&sources, strings.clone(f.rel)) }
		}
		for round in 0 ..< 6 {
			rand.reset(u64(turn * 1000 + round))
			what := strings.builder_make()
			spoiled := make(map[string]string)
			for _ in 0 ..= rand.int_max(3) {
				f := sources[rand.int_max(len(sources))]
				s, again := spoiled[f]
				if !again { data, _ := engine.read_file(strings.concatenate({dir, "/", f})); s = string(data) }
				from, upto, put := 0, 0, ""
				switch rand.int_max(5) {
				case 0: // a line less, or twice
					lines := strings.split_lines(s)
					pick := rand.int_max(len(lines))
					for l in lines[:pick] { from += len(l) + 1 }
					from = min(from, len(s))
					upto = min(from + len(lines[pick]) + 1, len(s))
					if rand.int_max(2) == 0 { put = strings.concatenate({s[from:upto], s[from:upto]}) }
				case 1: // a number
					w := words(s, true)
					if len(w) == 0 { continue }
					p := w[rand.int_max(len(w))]
					from, upto, put = p[0], p[1], NUMBERS[rand.int_max(len(NUMBERS))]
				case 2: // a name
					w := words(s, false)
					if len(w) == 0 { continue }
					p, q := w[rand.int_max(len(w))], w[rand.int_max(len(w))]
					from, upto, put = p[0], p[1], rand.int_max(2) == 0 ? s[q[0]:q[1]] : names[rand.int_max(len(names))]
				case 3: // some letters
					if len(s) < 8 { continue }
					from = rand.int_max(len(s) - 6)
					upto = from + 1 + rand.int_max(5)
				case: // it was not saved whole
					from, upto = rand.int_max(len(s) + 1), len(s)
				}
				fmt.sbprintf(&what, " [%s at %d: %q for %q]", f, from, put, s[from:min(upto, from + 40)])
				spoiled[f] = strings.concatenate({s[:from], put, s[upto:]})
			}
			for f, s in spoiled { _ = os.write_entire_file(strings.concatenate({to, "/", f}), transmute([]byte)s) }
			_ = os.write_entire_file("build/test_spoiled/last.txt", transmute([]byte)strings.to_string(what)) // who is it, if this crashes
			begun := time.tick_now()
			_, checking, playing := play_project(to, 40, 100_000)
			took := time.duration_seconds(time.tick_since(begun))
			testing.expectf(t, took < 10, "%s%s takes %.1f s", name, strings.to_string(what), took)
			testing.expectf(t, strings.count(checking, "\n") + strings.count(playing, "\n") < 200, "%s%s says too much", name, strings.to_string(what))
			for f in spoiled { testing.expect(t, engine.copy_file_whole(strings.concatenate({dir, "/", f}), strings.concatenate({to, "/", f}))) }
		}
	}
}
