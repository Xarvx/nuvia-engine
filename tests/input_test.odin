package tests

import "core:sync"
import "core:testing"
import "../src/engine"

engine_g_lock: sync.Mutex // tests run in parallel: hold it while a test sets the global engine.g

// A tap that goes down and up between two polls must last exactly one frame, for the finger and for the mouse it drives.
@(test)
quick_tap_lasts_one_frame :: proc(t: ^testing.T) {
	sync.guard(&engine_g_lock)
	engine.g = new(engine.Engine)
	defer { free(engine.g); engine.g = nil }
	in_ := &engine.g.input
	for _ in 0 ..< 3 { // several taps in a row: none is lost, no slot leaks
		engine.input_begin_frame()
		engine.input_finger(.FINGERDOWN, 7, 0.5, 0.5)
		engine.input_finger(.FINGERUP, 7, 0.5, 0.5)
		testing.expect(t, in_.touches[0].active && in_.touches[0].down && in_.touches[0].pressed)
		testing.expect(t, !in_.touches[0].released)
		testing.expect(t, in_.mouse_down && !in_.mouse_prev)

		engine.input_begin_frame()
		testing.expect(t, !in_.touches[0].down && in_.touches[0].released && !in_.touches[0].pressed)
		testing.expect(t, !in_.mouse_down && in_.mouse_prev)

		engine.input_begin_frame()
		testing.expect(t, !in_.touches[0].active && !in_.touches[0].released && !in_.mouse_prev)
	}
	// a normal press still ends in the frame of its release
	engine.input_begin_frame()
	engine.input_finger(.FINGERDOWN, 7, 0.5, 0.5)
	engine.input_begin_frame()
	testing.expect(t, in_.touches[0].down && in_.mouse_down)
	engine.input_finger(.FINGERUP, 7, 0.5, 0.5)
	testing.expect(t, !in_.touches[0].down && in_.touches[0].released && !in_.mouse_down)
}

// Every press reaches _physics_process exactly once, whatever the fps: from keys, the mouse and on-screen buttons.
@(test)
physics_sees_every_press_once :: proc(t: ^testing.T) {
	sync.guard(&engine_g_lock)
	engine.g = new(engine.Engine)
	defer { free(engine.g); engine.g = nil }
	engine.actions_setup({})
	in_ := &engine.g.input
	for per_step in 1 ..= 4 { // frames for each physics step (1 = 60 fps, 4 = 240 fps)
		for source in 0 ..< 3 {
			for held in 1 ..= 5 { // frames that it is down
				for from in 0 ..< per_step {
					name := source == 0 ? "ui_accept" : source == 1 ? "click" : "jump"
					presses, releases := 0, 0
					for frame in 0 ..< 24 {
						down := frame >= 4 + from && frame < 4 + from + held
						if source == 0 { in_.keys_now[engine.actions[4].keys[0]] = down }
						if source == 1 { in_.mouse_down = down }
						engine.virt_rotate()
						if source == 2 && down { engine.virt_push("jump", 1) }
						if frame % per_step != 0 { engine.phys_input_keep(); continue }
						for _ in 0 ..< (per_step == 1 ? 2 : 1) { // slow frames make two steps
							in_.in_physics = true
							if engine.action_just_pressed(name) { presses += 1 }
							if engine.action_just_released(name) { releases += 1 }
							in_.in_physics = false
							engine.phys_input_seen()
						}
					}
					testing.expectf(t, presses == 1 && releases == 1, "%s: %d frames down, %d frames per step: %d presses, %d releases", name, held, per_step, presses, releases)
				}
			}
		}
	}
}
