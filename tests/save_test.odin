package tests

import "base:runtime"
import "core:os"
import "core:strings"
import "core:sync"
import "core:testing"
import "../src/engine"
import ks "../src/kscript"

@(test)
save_and_pause :: proc(t: ^testing.T) {
	sync.guard(&engine_g_lock)
	old := engine.g
	context.allocator = runtime.default_allocator()
	engine.g = new(engine.Engine)
	defer { free(engine.g); engine.g = old }
	engine.g.headless = true
	ks.gc_forget() // what earlier tests made is theirs
	defer ks.gc_forget()
	ks.interp_init(&engine.g.interp)
	it := &engine.g.interp
	call :: proc(name: string, args: ..ks.Value) -> ks.Value { v, _ := engine.save_call(&engine.g.interp, &engine.save_native, name, args); return v }

	FILE :: "build/save_test.save"
	os.remove(FILE); os.remove(FILE + ".bad")
	engine.save_open(FILE)
	testing.expect(t, call("get", "best") == nil && call("get", "best", i64(7)).(i64) == 7)
	list := ks.new_array()
	append(&list.items, ks.Value(i64(1)), ks.Value(f64(2.0)), ks.Value("dos \"tres\"\n= ñ"), ks.Value(true), ks.Value(nil), ks.Vec2{1, -2}, ks.Vec3{0.1, 2, 3e-7})
	d := ks.new_dict()
	ks.dict_set(d, "list", list)
	ks.dict_set(d, "a key", 0.1)
	call("set", "best", i64(-42)); call("set", "all", d); call("set", "odd = \"key\"", "x"); call("set", "gone", 1.0)
	testing.expect(t, call("erase", "gone").(bool) && !call("erase", "gone").(bool))
	append(&list.items, ks.Value(i64(99))) // later changes stay out
	testing.expect(t, call("write").(bool))
	first, _ := os.read_entire_file(FILE, context.allocator)

	engine.save_open(FILE) // another day
	testing.expect_value(t, call("get", "best").(i64), -42)
	testing.expect_value(t, call("get", "odd = \"key\"").(string), "x")
	testing.expect_value(t, len(call("keys").(^ks.Array).items), 3)
	all := call("get", "all").(^ks.Dict)
	back := all.items["list"].(^ks.Array)
	testing.expect_value(t, len(back.items), 7)
	testing.expect(t, all.items["a key"].(f64) == 0.1 && back.items[1].(f64) == 2 && back.items[2].(string) == "dos \"tres\"\n= ñ" && back.items[3].(bool) && back.items[4] == nil)
	testing.expect(t, back.items[5].(ks.Vec2) == ks.Vec2{1, -2} && back.items[6].(ks.Vec3) == ks.Vec3{0.1, 2, 3e-7})
	call("set", "again", i64(1)); call("erase", "again"); call("write")
	second, _ := os.read_entire_file(FILE, context.allocator)
	testing.expectf(t, string(first) == string(second), "%s\n%s", string(first), string(second))

	// what cannot be saved says so and leaves things as they were
	it.failed = false
	node := engine.node_new(.Node)
	call("set", "best", &node.native)
	testing.expect(t, it.failed); it.failed = false
	probe: engine.Flux_Step
	tint, tint_ok := engine.flux_convert("#ff0080", &probe)
	testing.expect(t, tint_ok && probe.vk == .Color && tint.r == 1 && tint.g == 0)
	loop := ks.new_array(); append(&loop.items, ks.Value(loop))
	call("set", "best", loop)
	testing.expect(t, it.failed && call("get", "best").(i64) == -42)
	clear(&loop.items); it.failed = false

	// damaged files: what can be read is read, nothing crashes, nothing runs
	_ = os.write_entire_file(FILE, transmute([]u8)string("nuvia-save 1\n\"a\" = 1\n\"b\" = Game.quit()\n\"c\" = [1, 2\nxx\n\"d\" = \"ok\"\n\"e\" = 99999999999999999999999\n"))
	engine.save_open(FILE)
	testing.expect(t, call("get", "a").(i64) == 1 && call("get", "d").(string) == "ok" && !call("has", "b").(bool) && !call("has", "c").(bool) && !call("has", "e").(bool))
	testing.expect(t, os.exists(FILE + ".bad"))
	seed: u32 = 99
	junk := make([]u8, len(first))
	for _ in 0 ..< 60 {
		copy(junk, first)
		for _ in 0 ..< 4 { seed = seed * 1664525 + 1013904223; junk[int(seed >> 8) % len(junk)] = u8(seed >> 16) }
		_ = os.write_entire_file(FILE, junk)
		engine.save_open(FILE)
		for k in call("keys").(^ks.Array).items { call("get", k) }
	}
	deep := strings.concatenate({"nuvia-save 1\n\"a\" = ", strings.repeat("[", 100000)})
	_ = os.write_entire_file(FILE, transmute([]u8)deep)
	engine.save_open(FILE)
	call("clear")
	testing.expect_value(t, len(call("keys").(^ks.Array).items), 0)
	os.remove(FILE); os.remove(FILE + ".bad")

	// the engine's own texts survive the garbage collector
	engine.g.project.name = "Game"
	for name in ([]string{"platform", "version", "project_name"}) { v, ok := engine.nuvia_get(nil, name); testing.expect(t, ok && v.(string) != "") }
	ks.gc_collect(it)
	again, _ := engine.nuvia_get(nil, "project_name")
	testing.expect_value(t, again.(string), "Game")

	// so does what the scripts replace, and nodes with children are freed just once
	word := strings.clone("abc")
	same, _ := ks.string_method(it, word, .replace, {"x", "y"}, 0)
	testing.expect(t, raw_data(same.(string)) != raw_data(word))
	for _ in 0 ..< 50 {
		parent := engine.node_new(.Node2D)
		for _ in 0 ..< 9 { engine.node_add_child(parent, engine.node_new(.Node2D)) }
		engine.node_destroy(parent)
		testing.expect(t, parent.children == nil)
	}
	ks.gc_collect(it)

	// pause: only what is inside while_paused goes on
	engine.g.root = engine.node_new(.Node)
	world, menu, title := engine.node_new(.Node2D, "World"), engine.node_new(.Node2D, "Menu"), engine.node_new(.Node2D, "Title")
	engine.node_add_child(engine.g.root, world); engine.node_add_child(engine.g.root, menu); engine.node_add_child(menu, title)
	testing.expect(t, engine.node_set_prop(&menu.native, "while_paused", true))
	engine.tween_start(world, "position", ks.Vec2{10, 0}, 1, "linear")
	engine.tween_start(title, "position", ks.Vec2{10, 0}, 1, "linear")
	engine.game_set(&engine.game_native, "paused", true)
	accum := 0.0
	for _ in 0 ..< 30 { engine.step(1.0 / 60, &accum) }
	testing.expectf(t, world.position.x == 0 && near3(title.position.x, 5, 0.01) && engine.g.time == 0 && accum == 0, "%v %v", world.position, title.position)
	engine.game_set(&engine.game_native, "paused", false)
	for _ in 0 ..< 30 { engine.step(1.0 / 60, &accum) }
	testing.expectf(t, near3(world.position.x, 5, 0.01) && near3(title.position.x, 10, 0.01), "%v %v", world.position, title.position)
	testing.expect(t, strings.contains(engine.scene_to_string(menu), "while_paused = true"))
}
