package tests

import "core:fmt"
import "core:strings"
import "core:testing"
import SDL "vendor:sdl2"
import "../src/engine"
import ks "../src/kscript"

// The buttons and joysticks of the screen, and the menus: what touches them, what they say, and who has the keys.

@(private = "file") Did :: struct { what: enum { Down, Move, Up, Mouse, Press, Lift }, at: [2]f32, finger: i64 }

@(private = "file") clock: f64

// One frame of a game: what the fingers and the mouse do in it, and the keys that are down.
@(private = "file")
frame :: proc(did: []Did = nil, keys: []SDL.Scancode = nil) {
	in_ := &engine.g.input
	in_.keys_prev = in_.keys_now
	engine.virt_rotate()
	engine.input_begin_frame()
	for d in did {
		switch d.what {
		case .Down: engine.input_finger(.FINGERDOWN, d.finger + 1, d.at.x, d.at.y) // without a window, a place of the screen is itself
		case .Move: engine.input_finger(.FINGERMOTION, d.finger + 1, d.at.x, d.at.y)
		case .Up:   engine.input_finger(.FINGERUP, d.finger + 1, d.at.x, d.at.y)
		case .Mouse, .Press, .Lift:
			if d.at != {} && d.at != in_.mouse_pos { in_.mouse_delta, in_.mouse_pos = d.at - in_.mouse_pos, d.at }
			if d.what != .Mouse { engine.mouse_button(d.what == .Press) }
		}
	}
	down: engine.Key_Table
	for k in keys { down[k] = true }
	down[engine.PSEUDO_MOUSE] = in_.mouse_down
	engine.keys_take(&down)
	engine.step(1.0 / 60, &clock)
}

@(private = "file")
start :: proc(t: ^testing.T, scene, script: string, loc := #caller_location) -> ^engine.Node {
	main := play(t, scene, script, loc)
	clock = 0
	frame()
	return main
}

// A button is a key: its action is down while it is. What it takes is not a click for the game.
@(test)
a_button_on_the_screen :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		start(t, `[Node2D] Main
    script = "main.ks"
    [TouchButton] Below
        position = Vec2(100, 100)
        size = Vec2(200, 200)
    [TouchButton] Jump
        position = Vec2(100, 100)
        size = Vec2(40, 20)
        action = "jump"
`, `
func _ready():
    get_node("Jump").pressed.connect(self.on_pressed)
    get_node("Jump").released.connect(self.on_released)
    get_node("Below").pressed.connect(self.on_below)
func on_pressed(): print("pressed")
func on_released(): print("released")
func on_below(): print("below")
func _process(delta):
    if Input.is_action_just_pressed("jump"): print("jump")
    if Input.is_action_just_released("jump"): print("no jump")
    if Input.is_action_just_pressed("click"): print("click")
    if Input.is_action_just_released("click"): print("no click")
    if Input.is_mouse_button_pressed("left"): print("left")
    if Input.is_touch_free(0): print("free")
`)
		frame({{.Down, {119, 109}, 0}})
		said(t, "pressed\njump")
		frame({{.Move, {500, 500}, 0}}) // it is held until the finger lifts, wherever it is
		frame()
		said(t, "")
		frame({{.Up, {500, 500}, 0}})
		said(t, "released\nno jump")
		frame({{.Down, {121, 100}, 0}})
		said(t, "below")
		frame({{.Up, {121, 100}, 0}})
		frame()
		frame({{.Down, {300, 100}, 0}}) // there is nothing there
		said(t, "click\nleft\nfree")
		frame({{.Down, {100, 100}, 1}}) // with another finger
		said(t, "pressed\njump\nleft\nfree")
		frame({{.Up, {300, 100}, 0}, {.Up, {100, 100}, 1}})
		said(t, "released\nno jump\nno click")
		frame()

		// the mouse is one more finger, and a click that is shorter than a frame is not lost
		frame({{.Press, {100, 100}, 0}, {.Lift, {100, 100}, 0}})
		said(t, "pressed\njump")
		frame()
		said(t, "released\nno jump")
		frame({{.Press, {300, 100}, 0}})
		said(t, "click\nleft")
		frame({{.Mouse, {100, 100}, 0}}) // it goes over a button, but it was not pressed there
		said(t, "left")
		frame({{.Lift, {100, 100}, 0}})
		said(t, "no click")

		// what is hidden, or cannot be used, lets go; and who touches a button that cannot be used does not want what is behind
		jump := engine.node_get(engine.g.root, "Main/Jump")
		for off in 0 ..< 2 {
			frame({{.Down, {100, 100}, 0}})
			what_it_said()
			if off == 0 { jump.visible = false } else { jump.enabled = false }
			frame()
			said(t, "released\nno jump")
			frame({{.Up, {100, 100}, 0}})
			frame()
			frame({{.Down, {100, 100}, 0}})
			said(t, off == 0 ? "below" : "")
			frame({{.Up, {100, 100}, 0}})
			frame()
			jump.visible, jump.enabled = true, true
		}
	})
}

// They are touched where they are seen.
@(test)
controls_with_a_turn_and_a_scale :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		main := start(t, `[Node2D] Main
    [Node2D] Pad
        position = Vec2(100, 100)
        scale = Vec2(2, 2)
        [TouchButton] Bar
            position = Vec2(10, 0)
            size = Vec2(60, 10)
            rotation = 90
        [Joystick] Stick
            position = Vec2(200, 0)
            radius = 20
            deadzone = 0
`, "")
		bar, stick := engine.node_get(main, "Pad/Bar"), engine.node_get(main, "Pad/Stick")
		touch :: proc(n: ^engine.Node, at: [2]f32) -> bool { // is it what is touched there?
			frame({{.Down, at, 0}})
			held := n.ctl_held
			frame({{.Up, at, 0}})
			frame()
			return held
		}
		testing.expect(t, touch(bar, {120, 100}) && touch(bar, {120, 155}) && touch(bar, {129, 45})) // 20 wide and 120 high, around 120, 100
		testing.expect(t, !touch(bar, {140, 100}) && !touch(bar, {120, 165}))
		testing.expect(t, touch(stick, {500 + 55, 100}) && !touch(stick, {500 + 65, 100}))
		frame({{.Down, {500, 100}, 0}})
		frame({{.Move, {520, 100}, 0}})
		testing.expectf(t, abs(stick.stick.x - 0.5) < 0.01 && stick.stick.y == 0, "%v", stick.stick)
		frame({{.Up, {500, 100}, 0}})
		frame()
		stick.rotation = 90 // its right is now down
		frame({{.Down, {500, 100}, 0}})
		frame({{.Move, {500, 140}, 0}})
		testing.expectf(t, abs(stick.stick.x - 1) < 0.01 && abs(stick.stick.y) < 0.01, "%v", stick.stick)
		frame({{.Up, {500, 100}, 0}})
		frame()
		bar.scale = {0, 0}
		testing.expect(t, !touch(bar, {120, 100}) && !touch(bar, {0, 0}))
	})
}

@(test)
a_joystick_that_comes_to_the_finger :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		main := start(t, `[Node2D] Main
    script = "main.ks"
    [Joystick] Stick
        position = Vec2(200, 300)
        radius = 40
        deadzone = 0
        area = Vec2(400, 600)
    [TouchButton] Fire
        position = Vec2(100, 100)
    [Joystick] Fixed
        position = Vec2(350, 300)
        radius = 20
        deadzone = 0
        action = ""
`, `
func _process(delta):
    if Input.is_action_just_pressed("ui_right"): print("right")
    if Input.is_action_just_pressed("ui_up"): print("up")
`)
		stick, fire, fixed := engine.node_get(main, "Stick"), engine.node_get(main, "Fire"), engine.node_get(main, "Fixed")
		frame({{.Down, {60, 500}, 0}})
		testing.expect(t, stick.ctl_held && stick.ctl_at == {-140, 200} && stick.stick == {})
		frame({{.Move, {100, 500}, 0}})
		testing.expectf(t, stick.stick == {1, 0}, "%v", stick.stick)
		said(t, "right")
		frame({{.Down, {100, 100}, 1}, {.Move, {60, 460}, 0}}) // the others that are there go before it, and at the same time
		testing.expect(t, fire.ctl_held && stick.ctl_held && stick.stick == {0, -1})
		said(t, "up")
		frame({{.Up, {60, 460}, 0}, {.Up, {100, 100}, 1}})
		testing.expect(t, !stick.ctl_held && stick.ctl_at == {} && stick.stick == {})
		frame()
		frame({{.Down, {360, 300}, 0}})
		testing.expect(t, fixed.ctl_held && !stick.ctl_held && fixed.stick == {0.5, 0}) // this one stays: it moves as soon as it is touched
		frame({{.Up, {360, 300}, 0}})
		frame()
		frame({{.Down, {401, 300}, 0}}) // out of its area
		testing.expect(t, !stick.ctl_held)
	})
}

@(private = "file")
places :: proc(m: ^engine.Node) -> string {
	out: [dynamic]string
	out.allocator = context.temp_allocator
	for b in engine.menu_buttons(m) { append(&out, fmt.tprintf("%v,%v", int(b.position.x), int(b.position.y))) }
	return strings.join(out[:], " ", context.temp_allocator)
}

@(test)
a_menu_places_its_buttons :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		main := start(t, `[Node2D] Main
    [Menu] Menu
        position = Vec2(300, 100)
        gap = 10
        [TouchButton] A
            size = Vec2(100, 40)
        [Label] Title
            position = Vec2(7, 7)
        [TouchButton] B
            size = Vec2(60, 20)
        [TouchButton] C
            size = Vec2(80, 20)
            scale = Vec2(1, 2)
        [TouchButton] D
            size = Vec2(10, 10)
`, "")
		m := engine.node_get(main, "Menu")
		check :: proc(t: ^testing.T, m: ^engine.Node, want: string, loc := #caller_location) {
			frame()
			testing.expect_value(t, places(m), want, loc = loc)
		}
		check(t, m, "0,0 0,40 0,80 0,115")
		testing.expect(t, engine.node_get(m, "Title").position == {7, 7})
		engine.node_get(m, "B").visible = false
		check(t, m, "0,0 0,50 0,85")
		engine.node_get(m, "B").visible = true
		m.columns = 2 // 100 and 60 wide: 170 with what is between them
		check(t, m, "-35,0 55,0 -35,50 55,50")
		m.columns = 3
		check(t, m, "-80,0 10,0 90,0 -80,35")
		m.columns = 50
		check(t, m, "-90,0 0,0 80,0 135,0")
		engine.g.project.y_up = true // to the one who uses it, up is up: what is seen is the same
		m.columns = 1
		check(t, m, "0,0 0,-40 0,-80 0,-115")
		engine.g.project.y_up = false
		frame()

		// where they are is not kept in the scene; what else is said of them, is
		text := engine.node_to_string(main)
		testing.expect(t, strings.count(text, "position") == 2 && strings.contains(text, "scale = Vec2(1, 2)"), text)
		b := engine.node_get(m, "B")
		engine.node_remove_child(m, b)
		engine.node_add_child(main, b)
		testing.expect(t, strings.count(engine.node_to_string(main), "position") == 3)
	})
}

@(private = "file")
MENU :: `[Node2D] Main
    script = "main.ks"
    [Menu] Menu
        position = Vec2(300, 100)
        gap = 0
        [TouchButton] A
            size = Vec2(100, 40)
        [TouchButton] B
            size = Vec2(100, 40)
            action = "b"
        [TouchButton] C
            size = Vec2(100, 40)
    [Menu] Ask
        visible = false
        alone = true
        position = Vec2(600, 100)
        [TouchButton] Yes
            size = Vec2(100, 40)
        [TouchButton] No
            size = Vec2(100, 40)
`

@(private = "file")
MENU_KS :: `
func _ready():
    for m in [get_node("Menu"), get_node("Ask")]:
        m.chosen.connect(self.on_chosen)
        m.moved.connect(self.on_moved)
    get_node("Menu/B").pressed.connect(self.on_pressed)
    get_node("Menu/B").released.connect(self.on_released)
func on_chosen(b): print("chosen", b.name)
func on_moved(b): print("moved", b.name)
func on_pressed(): print("pressed")
func on_released(): print("released")
func _process(delta):
    if Input.is_action_just_pressed("ui_accept"): print("accept")
    if Input.is_action_just_released("ui_accept"): print("no accept")
    if Input.is_action_just_pressed("b"): print("b")
    if Input.is_action_just_pressed("click"): print("click")
`

@(test)
a_menu_and_the_keys :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		main := start(t, MENU, MENU_KS)
		m, ask := engine.node_get(main, "Menu"), engine.node_get(main, "Ask")
		a, b := engine.node_get(m, "A"), engine.node_get(m, "B")
		testing.expect(t, engine.menu_picked(m) == a && engine.menu_shows(a) && !engine.menu_shows(b))
		frame(keys = {.DOWN})
		testing.expect(t, engine.menu_picked(m) == b && engine.menu_shows(b))
		said(t, "moved B")
		for _ in 0 ..< 20 { frame(keys = {.DOWN}) } // held, but not for so long
		said(t, "")
		for _ in 0 ..< 13 { frame(keys = {.DOWN}) } // after 0.4 s it goes on, each 0.12 s, and round
		said(t, "moved C\nmoved A")
		frame()
		frame(keys = {.UP})
		said(t, "moved C")
		frame(keys = {.UP, .LEFT}) // another way is another press
		frame()
		said(t, "")
		frame(keys = {.S}) // its other key
		said(t, "moved A")
		frame()

		// one that cannot be used, or is not seen, is skipped
		b.enabled = false
		frame(keys = {.DOWN})
		said(t, "moved C")
		b.enabled, a.visible = true, false
		frame()
		frame(keys = {.DOWN})
		said(t, "moved B")
		a.visible = true
		frame()

		// Enter chooses at once, and only once. For the rest of the game that key is not down
		frame(keys = {.RETURN})
		said(t, "pressed\nchosen B\nb")
		testing.expect(t, b.ctl_down)
		for _ in 0 ..< 5 { frame(keys = {.RETURN}) }
		said(t, "")
		frame()
		said(t, "released")
		testing.expect(t, !b.ctl_down)
		frame()
		said(t, "")

		// a menu over the other: it has the keys, but not the ones that were already down
		frame(keys = {.RETURN, .DOWN})
		what_it_said()
		ask.visible = true
		for _ in 0 ..< 60 { frame(keys = {.RETURN, .DOWN}) }
		said(t, "")
		testing.expect(t, engine.menu_shows(engine.node_get(ask, "Yes")) && !engine.menu_shows(engine.menu_picked(m)))
		frame()
		frame(keys = {.DOWN})
		frame(keys = {.SPACE})
		said(t, "moved No\nchosen No")
		ask.visible = false
		frame(keys = {.SPACE}) // it goes back to the first one, with the key still down
		testing.expect(t, engine.menu_shows(engine.menu_picked(m)))
		said(t, "")
		frame()

		// without a menu the key is for the game again
		m.visible = false
		frame(keys = {.SPACE})
		frame()
		said(t, "accept\nno accept")
	})
}

@(test)
a_menu_with_columns_and_the_keys :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		main := start(t, `[Node2D] Main
    [Menu] Menu
        columns = 3
        [TouchButton] A
        [TouchButton] B
        [TouchButton] C
        [TouchButton] D
        [TouchButton] E
        [TouchButton] F
            enabled = false
        [TouchButton] G
`, "")
		m := engine.node_get(main, "Menu")
		go :: proc(t: ^testing.T, m: ^engine.Node, key: SDL.Scancode, want: string, loc := #caller_location) {
			frame(keys = {key})
			frame()
			testing.expect_value(t, engine.menu_picked(m).name, want, loc = loc)
		}
		go(t, m, .LEFT, "C")
		go(t, m, .RIGHT, "A")
		go(t, m, .RIGHT, "B")
		go(t, m, .DOWN, "E")
		go(t, m, .RIGHT, "D") // F is skipped
		go(t, m, .LEFT, "E")
		go(t, m, .DOWN, "G") // the last row is shorter
		go(t, m, .RIGHT, "G")
		go(t, m, .DOWN, "A")
		go(t, m, .UP, "G")
		go(t, m, .UP, "D")
		go(t, m, .LEFT, "E")
		go(t, m, .UP, "B")
		go(t, m, .RIGHT, "C")
		go(t, m, .DOWN, "G") // under C there is F, which cannot be used
	})
}

@(test)
a_menu_and_the_mouse_and_the_fingers :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		main := start(t, MENU, MENU_KS)
		m, ask := engine.node_get(main, "Menu"), engine.node_get(main, "Ask")
		b, c := engine.node_get(m, "B"), engine.node_get(m, "C")
		frame({{.Mouse, {300, 140}, 0}})
		said(t, "moved B")
		frame({{.Mouse, {310, 140}, 0}})
		frame({{.Mouse, {10, 10}, 0}}) // out of it, it is still the picked one
		said(t, "")
		testing.expect(t, engine.menu_shows(b))
		frame({{.Press, {300, 180}, 0}}) // it goes there and presses at the same time
		said(t, "")
		testing.expect(t, engine.menu_picked(m) == c)
		frame({{.Lift, {300, 180}, 0}})
		said(t, "chosen C")
		frame({{.Press, {300, 140}, 0}})
		what_it_said()
		frame({{.Mouse, {10, 10}, 0}})
		frame({{.Lift, {10, 10}, 0}}) // it was taken away from it: no
		said(t, "released")

		// with a finger nobody needs to see which one is picked
		frame({{.Down, {300, 100}, 0}})
		testing.expect(t, !engine.menu_shows(engine.menu_picked(m)))
		frame({{.Up, {300, 100}, 0}})
		said(t, "chosen A")
		frame(keys = {.DOWN})
		testing.expect(t, engine.menu_shows(b))
		said(t, "moved B")
		frame()

		// what is under a menu that is alone cannot be touched, and lets go
		frame({{.Down, {300, 100}, 0}})
		what_it_said()
		ask.visible = true
		frame()
		testing.expect(t, !engine.node_get(m, "A").ctl_held)
		frame({{.Up, {300, 100}, 0}})
		frame()
		frame({{.Down, {300, 100}, 0}})
		frame({{.Up, {300, 100}, 0}})
		frame({{.Mouse, {300, 180}, 0}})
		said(t, "")
		frame({{.Down, {600, 100}, 0}})
		frame({{.Up, {600, 100}, 0}})
		said(t, "chosen Yes")
		frame()

		frame({{.Down, {10, 10}, 0}}) // nor the game
		frame({{.Up, {10, 10}, 0}})
		said(t, "")
		frame()

		// without it, both can be used, and the keys go where the mouse was
		ask.alone = false
		frame({{.Mouse, {300, 180}, 0}})
		said(t, "moved C")
		testing.expect(t, engine.menu_shows(c) && !engine.menu_shows(engine.menu_picked(ask)))
		frame(keys = {.RETURN})
		said(t, "chosen C")
		frame()
		frame({{.Mouse, {600, 152}, 0}})
		said(t, "moved No")
		testing.expect(t, engine.menu_shows(engine.menu_picked(ask)))
		for x in ask.children { x.visible = false } // a menu without buttons is nothing
		ask.alone = true
		frame(keys = {.RETURN})
		said(t, "chosen C")
	})
}

// What a script can do while a menu speaks, and with the one that is picked.
@(test)
a_menu_and_its_script :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		main := start(t, `[Node2D] Main
    script = "main.ks"
    [Menu] Menu
        [TouchButton] A
        [TouchButton] B
    [TouchButton] Other
`, `
func _ready():
    var m = get_node("Menu")
    print(m.picked.name)
    m.picked = get_node("Menu/B")
    print(m.picked.name)
    m.chosen.connect(self.on_chosen)
func other(): get_node("Menu").picked = get_node("Other")
func nothing(): get_node("Menu").picked = null
func on_chosen(b):
    print("chosen", b.name)
    if b.name == "B": b.queue_free()
    else: get_node("Menu").queue_free()
func empty():
    var m = Menu.new()
    print(m.picked, m.columns, m.gap)
    add_child(m)
`)
		m := engine.node_get(main, "Menu")
		said(t, "A\nB")
		call(main, "other")
		if text := what_it_said(); !strings.contains(text, "'picked' of Menu must be one of its buttons") { testing.expect(t, false, text) }
		testing.expect(t, engine.menu_picked(m).name == "B")
		call(main, "nothing") // it begins again
		testing.expect(t, engine.menu_picked(m).name == "A")
		frame(keys = {.DOWN})
		frame(keys = {.RETURN})
		frame()
		ks.gc_collect(&engine.g.interp)
		frame()
		testing.expect(t, engine.menu_picked(m).name == "A")
		frame(keys = {.RETURN})
		frame()
		said(t, "chosen B\nchosen A")
		ks.gc_collect(&engine.g.interp)
		frame(keys = {.RETURN})
		frame()
		call(main, "empty")
		said(t, "null 1 12")
		frame(keys = {.RETURN})
		frame({{.Mouse, {5, 5}, 0}}, {.DOWN})
		said(t, "")
	})
}

// Esc, the B of a gamepad and the Back of a phone: the last menu that listens to `back` keeps the key, and the game does not see it.
@(test)
a_menu_that_closes :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		main := start(t, `[Node2D] Main
    script = "main.ks"
    [Menu] Under
        [TouchButton] A
    [Menu] Over
        visible = false
        [TouchButton] B
`, `
func _ready(): get_node("Over").back.connect(self.close)
func _process(delta):
    if Input.is_action_just_pressed("ui_cancel"): print("game")
func open(): get_node("Over").visible = true
func close():
    print("close")
    get_node("Over").visible = false
func listen(): get_node("Under").back.connect(self.under)
func under(): print("under")
func cover():
    get_node("Over").visible = true
    get_node("Over").alone = true
    get_node("Over").back.disconnect(self.close)
`)
		frame(keys = {.ESCAPE}) // nobody listens to the one below: it is for the game
		frame()
		said(t, "game")
		call(main, "open")
		frame(keys = {.ESCAPE})
		frame(keys = {.ESCAPE})
		frame()
		frame(keys = {.ESCAPE}) // it is closed
		frame()
		said(t, "close\ngame")
		call(main, "listen")
		frame(keys = {.ESCAPE})
		frame()
		call(main, "open")
		frame(keys = {.ESCAPE})
		frame()
		said(t, "under\nclose")
		call(main, "cover") // what is under a menu that is alone does not hear anything
		frame(keys = {.ESCAPE})
		frame()
		said(t, "game")
	})
}

// The Back button of a phone is Esc; when nobody looks at Esc, it goes out of the game like in any other app.
@(test)
the_back_button_of_a_phone :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		out := false
		press :: proc(down: bool) -> bool { // a frame of the game
			table: engine.Key_Table
			table[SDL.Scancode.AC_BACK] = down
			engine.phone_back(&table)
			in_ := &engine.g.input
			in_.keys_prev = in_.keys_now
			engine.keys_take(&table)
			rest: f64
			engine.step(1.0 / 60, &rest)
			return engine.phone_back_out()
		}
		start(t, "[Node2D] Main\n    script = \"main.ks\"\n", "func _process(delta): pass\n")
		for i in 0 ..< 40 { out ||= press(false) }
		testing.expect(t, !out)
		testing.expect(t, press(true)) // once
		testing.expect(t, !press(true) && !press(false))

		start(t, "[Node2D] Main\n    script = \"main.ks\"\n", `
func _process(delta):
    if Input.is_action_just_pressed("ui_cancel"): print("back")
`)
		out = false
		for i in 0 ..< 40 { out ||= press(false) }
		out ||= press(true) || press(true) || press(false)
		testing.expect(t, !out)
		said(t, "back")

		start(t, "[Node2D] Main\n    [Menu] Menu\n        script = \"main.ks\"\n        [TouchButton] A\n", `
func _ready(): back.connect(self.close)
func close(): print("close")
`)
		out = false
		for i in 0 ..< 40 { out ||= press(false) }
		out ||= press(true) || press(false)
		testing.expect(t, !out)
		said(t, "close")
	})
}

// A paused game has its menus and its buttons: only the scripts are still.
@(test)
menus_of_a_paused_game :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		start(t, `[Node2D] Main
    script = "main.ks"
    [Menu] Menu
        position = Vec2(100, 100)
        [TouchButton] A
            size = Vec2(40, 20)
    [TouchButton] Go
        position = Vec2(300, 100)
        size = Vec2(40, 20)
`, `
func _ready():
    get_node("Menu").chosen.connect(self.on_chosen)
    get_node("Go").pressed.connect(self.on_go)
    Game.paused = true
func _process(_delta): if Input.is_action_just_pressed("ui_accept"): print("never")
func on_chosen(b): print("chosen", b.name)
func on_go():
    print("go")
    Game.paused = false
`)
		frame(keys = {.RETURN})
		frame()
		frame({{.Down, {300, 100}, 0}})
		frame({{.Up, {300, 100}, 0}})
		said(t, "chosen A\ngo")
		testing.expect(t, !engine.g.game_paused)
	})
}
