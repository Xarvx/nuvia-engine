package tests

import "base:runtime"
import "core:math/rand"
import "core:os"
import "core:strings"
import "core:sync"
import "core:testing"
import SDL "vendor:sdl2"
import "../src/engine"
import ks "../src/kscript"

// The examples are what people look at first. Each one is checked, as `nuvia check` does, and then plays four seconds with somebody that
// presses all the keys it listens to, and clicks here and there. None of them may have anything to complain about.
@(test)
every_example_plays :: proc(t: ^testing.T) {
	sync.guard(&engine_g_lock)
	old := engine.g
	context.allocator = runtime.default_allocator()
	defer engine.g = old
	folders, err := os.read_all_directory_by_path("examples", context.allocator)
	testing.expect(t, err == nil && len(folders) > 20)
	for f in folders { if f.type == .Directory { example_plays(t, strings.concatenate({"examples/", f.name})) } }
}

@(private = "file")
complaints: strings.Builder

@(private = "file")
example_plays :: proc(t: ^testing.T, path: string) {
	SAVED :: "build/example.save"
	ks.gc_forget() // what was made before is of others
	engine.vfs_mount_dir(path)
	rand.reset(1)
	if !testing.expectf(t, engine.init(headless = true), "%s does not start", path) { return }
	g := engine.g
	strings.builder_reset(&complaints)
	g.on_report = proc(error: bool, text: string) {
		if !engine.PHYSICS3D_AVAILABLE && strings.contains(text, "without 3D physics") { return }
		strings.write_string(&complaints, "\n    ")
		strings.write_string(&complaints, text)
	}
	g.interp.on_print = proc(text: string) {}
	os.remove(SAVED)
	engine.save_open(SAVED)

	g.edit_mode = true // as the editor: the scripts do not run
	engine.check_project()
	g.edit_mode = false
	testing.expectf(t, strings.builder_len(complaints) == 0, "%s: checking it:%s", path, strings.to_string(complaints))
	strings.builder_reset(&complaints)

	surface := SDL.CreateRGBSurfaceWithFormat(0, i32(g.view_size.x), i32(g.view_size.y), 32, u32(SDL.PixelFormatEnum.ARGB8888))
	g.renderer = SDL.CreateSoftwareRenderer(surface)
	SDL.SetRenderDrawBlendMode(g.renderer, .BLEND)
	engine.autoloads_start()
	testing.expectf(t, engine.change_scene(g.project.main_scene), "%s: its first scene does not open", path)
	g.running = true
	rest := 0.0
	for frame := 0; frame < 240 && g.running; frame += 1 {
		in_ := &g.input
		in_.keys_prev = in_.keys_now
		engine.virt_rotate()
		engine.input_begin_frame()
		down: engine.Key_Table
		action := engine.actions[(frame / 16) % len(engine.actions)]
		down[action.keys[0]] = frame % 16 < 10
		engine.keys_take(&down)
		x, y := (frame / 24) % 5, (frame / 24) % 3
		in_.mouse_pos = {(f32(x) + 0.5) / 5, (f32(y) + 0.5) / 3} * g.view_size
		if frame % 24 == 12 { engine.mouse_button(true) }
		if frame % 24 == 16 { engine.mouse_button(false) }
		engine.step(1.0 / 60, &rest)
		if frame % 48 == 0 { engine.draw_frame() }
		engine.frame_over()
	}
	testing.expectf(t, strings.builder_len(complaints) == 0, "%s: playing it:%s", path, strings.to_string(complaints))

	for len(g.root.children) > 0 { engine.node_destroy(g.root.children[0]) }
	engine.shutdown()
	SDL.FreeSurface(surface)
	os.remove(SAVED)
	engine.save_open(SAVED) // the next one that saves does not find this game
	ks.gc_forget()
	free(g)
}
