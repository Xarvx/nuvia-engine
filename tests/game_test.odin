package tests

import "base:runtime"
import "core:strings"
import "core:sync"
import "core:testing"
import "core:time"
import "../src/engine"
import ks "../src/kscript"

told: strings.Builder // what the engine says while with_game() runs: errors, warnings and print()
missing: int // times that it said that it has no 3D physics, which is not in `told`: every test with something in 3D would have to expect it

// The engine is one, `engine.g`: the tests that touch it go one at a time. If one of them crashed nobody gives its turn back, so after a
// minute without news the next one takes it, or all the rest would wait for ever.
@(deferred_none = engine_turn_over)
engine_turn :: proc() {
	seen, since := sync.atomic_load(&turns), time.tick_now()
	for !sync.mutex_try_lock(&in_use) {
		time.sleep(time.Millisecond)
		if now := sync.atomic_load(&turns); now != seen { seen, since = now, time.tick_now() }
		if time.duration_seconds(time.tick_since(since)) > 60 { break }
	}
	sync.atomic_add(&turns, 1)
}

@(private = "file") engine_turn_over :: proc() { sync.mutex_unlock(&in_use) }
@(private = "file") in_use: sync.Mutex
@(private = "file") turns: int

// Runs `body` in a game without a window: with its scripts, its global objects and an empty tree.
with_game :: proc(t: ^testing.T, body: proc(t: ^testing.T)) {
	engine_turn()
	old := engine.g
	context.allocator = runtime.default_allocator()
	engine.g = new(engine.Engine)
	g := engine.g
	g.headless, g.speed = true, 1
	g.project = engine.parse_project("")
	engine.vfs_mount_dir("tests/fixtures")
	ks.gc_forget() // what earlier tests made is theirs
	ks.interp_init(&g.interp)
	engine.register_bindings()
	engine.actions_setup(g.project)
	strings.builder_reset(&told)
	missing = 0
	say :: proc(text: string) {
		if !engine.PHYSICS3D_AVAILABLE && strings.contains(text, "without 3D physics") { missing += 1; return }
		strings.write_string(&told, text)
		strings.write_byte(&told, '\n')
	}
	g.interp.on_print, g.interp.on_error, g.interp.on_warn = say, say, say
	g.interp.gc_roots = engine.gc_roots
	g.root = engine.node_new(.Node, "root")
	g.root.in_tree = true
	body(t)
	for len(g.root.children) > 0 { engine.node_destroy(g.root.children[0]) }
	engine.g = old
	ks.gc_forget()
	free(g)
}

// What has been said since the last time.
what_it_said :: proc() -> string {
	s := strings.clone(strings.to_string(told), context.temp_allocator)
	strings.builder_reset(&told)
	return s
}
