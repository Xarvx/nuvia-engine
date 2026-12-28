package tests

import "base:runtime"
import "core:math"
import "core:math/rand"
import "core:testing"
import "../src/engine"

@(private = "file") STEP :: 1.0 / 60

@(private = "file")
Seen :: struct { real, told: f64, shake: f64, none, double: int, frames: int }

// Frames that the screen shows at `fps`, seen by a clock that is read up to `late` seconds after.
@(private = "file")
watch :: proc(fps, late: f64, seconds: f64, steady: bool) -> (s: Seen) {
	state := rand.create(7)
	context.random_generator = rand.default_random_generator(&state)
	c: engine.Clock
	rest, last: f64
	n := int(seconds * fps)
	usual := int(math.round(60 / fps))
	for i in 1 ..= n {
		now := f64(i) / fps + rand.float64() * late
		dt := now - last
		last = now
		told := steady ? engine.clock_tick(&c, dt) : dt
		steps: int
		if steady { steps = engine.steps_for(&rest, told, STEP) } else { rest += dt; for rest >= STEP { rest -= STEP; steps += 1 } }
		s.real, s.told, s.frames = now, s.told + told, i
		if i <= 60 { continue } // it is finding out
		s.shake = max(s.shake, abs(told - 1 / fps))
		if steps < usual { s.none += 1 } else if steps > usual { s.double += 1 }
	}
	return
}

@(test)
frames_have_an_even_pace :: proc(t: ^testing.T) {
	for fps in ([]f64{60, 59.94, 60.05, 30, 20}) {
		raw, got := watch(fps, 0.002, 60, false), watch(fps, 0.002, 60, true)
		testing.expectf(t, got.shake < raw.shake * 0.3, "%v fps: a frame strays up to %.2f ms, and before %.2f", fps, got.shake * 1000, raw.shake * 1000)
		testing.expectf(t, got.none + got.double <= 5, "%v fps: %d frames without a step and %d with two; before %d and %d", fps, got.none, got.double, raw.none, raw.double)
		testing.expectf(t, abs(got.told - got.real) < 0.01, "%v fps: the time of the game goes %v off", fps, got.told - got.real)
	}
	for fps in ([]f64{144, 90, 75, 45, 240}) { // there is no way to have the same steps in each one, but neither more nor less in all
		got := watch(fps, 0.001, 60, true)
		testing.expectf(t, abs(got.told - got.real) < 0.01, "%v fps: the time of the game goes %v off", fps, got.told - got.real)
	}
	raw, got := watch(120, 0.005, 60, false), watch(120, 0.005, 60, true)
	testing.expectf(t, got.shake < raw.shake * 0.4, "120 fps, read very late: a frame strays up to %.2f ms, and before %.2f", got.shake * 1000, raw.shake * 1000)
	// read on a screen of 120 Hz: some frames are late, and the next one is not
	c: engine.Clock
	for ms, i in ([]f64{8.3, 8.4, 8.2, 8.4, 8.3, 8.2, 8.5, 8.3, 8.4, 8.2, 8.67, 11.74, 4.50, 8.83, 10.25, 6.65, 7.58, 9.39, 8.07, 8.74, 12.07, 4.80, 9.23, 7.85}) {
		told := engine.clock_tick(&c, ms / 1000) * 1000
		testing.expectf(t, i < 4 || (told > 7.5 && told < 10), "%v ms were %v", ms, told)
	}
}

// A slow frame, another pace, and the steps that the physics must have in the end.
@(test)
the_clock_follows_the_real_time :: proc(t: ^testing.T) {
	c: engine.Clock
	real, told, rest: f64
	steps := 0
	tick :: proc(c: ^engine.Clock, dt: f64, real, told, rest: ^f64, steps: ^int) -> f64 {
		v := engine.clock_tick(c, dt)
		real^ += dt
		told^ += v
		steps^ += engine.steps_for(rest, v, STEP)
		return v
	}
	for _ in 0 ..< 200 { tick(&c, 1.0 / 60, &real, &told, &rest, &steps) }
	testing.expect(t, abs(tick(&c, 0.21, &real, &told, &rest, &steps) - 0.21) < 0.002) // something heavy
	testing.expect(t, abs(tick(&c, 1.0 / 60, &real, &told, &rest, &steps) - 1.0 / 60) < 0.0005) // and on as if nothing
	for _ in 0 ..< 200 { tick(&c, 1.0 / 48, &real, &told, &rest, &steps) } // too much to draw
	testing.expect(t, abs(tick(&c, 1.0 / 48, &real, &told, &rest, &steps) - 1.0 / 48) < 0.0005)
	for i in 0 ..< 400 { tick(&c, i % 3 == 0 ? 0.004 : 0.019, &real, &told, &rest, &steps) } // no order at all
	for _ in 0 ..< 200 { tick(&c, 0.0021, &real, &told, &rest, &steps) }
	testing.expectf(t, abs(told - real) < 0.01, "%v told, %v went by", told, real)
	testing.expectf(t, abs(f64(steps) * STEP - told) < STEP, "%d steps in %v s", steps, told)
	testing.expect(t, engine.clock_tick(&c, 0) >= 0)
}

// `max_fps` on screens of every kind.
@(test)
no_more_frames_than_asked :: proc(t: ^testing.T) {
	play :: proc(most, screen, work: f64, waits: bool) -> (fps, worst: f64) {
		state := rand.create(3)
		context.random_generator = rand.default_random_generator(&state)
		c: engine.Clock
		now, first, last: f64
		n := 0
		for now < 20 {
			start := now
			busy := work * (0.8 + rand.float64() * 0.4)
			now += busy
			shown := waits ? math.ceil(now * screen) / screen : now // the screen makes us wait
			if n == 60 { first = shown } else if n > 60 { worst = max(worst, shown - last) }
			last = shown
			now = shown + 0.0001
			wait := engine.clock_wait(&c, start, busy, now, most, waits ? screen : 0)
			now += math.floor(wait * 1000) / 1000 // it sleeps whole milliseconds
			n += 1
		}
		return f64(n - 61) / (last - first), worst
	}
	for screen in ([]f64{60, 59.94, 75, 90, 120, 144, 240}) {
		fps, worst := play(60, screen, 0.003, true)
		testing.expectf(t, fps > min(screen, 60) - 0.7 && fps < 60.7, "at most 60 on a screen of %v: %v", screen, fps)
		testing.expectf(t, worst < 1.0 / 60 + 1.01 / screen, "on a screen of %v a frame lasts %.1f ms", screen, worst * 1000)
	}
	fps, _ := play(60, 0, 0.003, false)
	testing.expectf(t, abs(fps - 60) < 0.7, "without a screen that waits: %v", fps)
	fps, _ = play(1000, 60, 0.003, true)
	testing.expectf(t, abs(fps - 60) < 0.7, "%v", fps)
	fps, _ = play(60, 0, 0.030, false)
	testing.expectf(t, fps > 30, "it cannot do more than %v", fps)
}

// The memory of a frame: one block as big as the frames need, and small again when they need little.
@(test)
the_memory_of_a_frame :: proc(t: ^testing.T) {
	arena := &runtime.global_default_temp_allocator_data.arena
	if !testing.expect(t, context.temp_allocator.data == &runtime.global_default_temp_allocator_data) { return }
	frame :: proc(megabytes: int) -> (last: []u8) {
		for _ in 0 ..< megabytes { last = make([]u8, runtime.Megabyte, context.temp_allocator); last[17] = 1 }
		return
	}
	for _ in 0 ..< 3 { frame(20); engine.frame_over() }
	block := arena.curr_block
	testing.expect(t, block != nil && block.prev == nil && arena.total_capacity >= 20 * runtime.Megabyte && arena.total_capacity < 40 * runtime.Megabyte)
	last := frame(20)
	testing.expect(t, arena.curr_block == block && last[18] == 0) // it fits, and it is clean
	engine.frame_over()
	testing.expect(t, arena.total_used == 0)
	frame(200) // a level that loads: the next frames do not keep so much
	engine.frame_over()
	frame(1)
	testing.expect(t, arena.total_capacity <= 64 * runtime.Megabyte)
	for _ in 0 ..< 1300 { frame(1); engine.frame_over() }
	frame(1)
	testing.expect(t, arena.total_capacity < 5 * runtime.Megabyte)
}
