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
