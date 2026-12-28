package engine

import "core:math"

// When each frame starts, how long the game is told that it lasted, and how many steps of the physics go in it.
//
// The screen shows the frames at an even pace, but the clock is read when the computer finds the moment, a little before or
// after: a thing that moves with those times trembles, and a frame with no step followed by one with two is a jump. So a frame
// that comes about when it was expected lasts what the others do, and what is left over or missing is given back little by
// little: the time of the game never strays from the real one.

Clock :: struct {
	pace:  f64, // seconds from one frame to the next, as it seems
	owed:  f64, // what went by and the game was not told: less than a frame, and it can be negative
	last:  f64, // how long the last frame took
	grip:  f64, // how much of what is left over is given back each time: a lot while the pace is being found out
	stray: int, // goes up when frames do not come when expected, and down slowly when they do
	due:   f64, // when the last frame had to be ready (clock_wait)
}

// `dt` seconds went by since the last frame. Returns the ones the game is told.
//
// A frame that is late is usually followed by one that comes early, so what counts is all that went by and was not told. The margins
// come from real screens: at 120 Hz it is common to read 12 ms and then 5.
clock_tick :: proc(c: ^Clock, dt: f64) -> f64 {
	all, before := c.owed + dt, c.last
	c.last = dt
	frames, off := 0.0, 0.0
	if c.pace > 0 {
		frames = max(math.floor(all / c.pace + 0.35), 1) // it may have missed some
		off = all - frames * c.pace
		odd := dt / c.pace
		another := abs(odd - math.round(odd)) > 0.12 && abs(dt - before) < dt * 0.1 // even, and yet not when expected
		c.stray = another || abs(off) > c.pace * 0.45 ? c.stray + 2 : max(c.stray - 1, 0)
	}
	if frames < 1 || frames > 4 || off < c.pace * -0.55 || c.stray > 12 {
		if c.stray > 12 || c.pace <= 0 { c.pace, c.stray, c.grip = clamp(dt, 0, 0.1), 0, 0.5 } // it is another pace
		c.owed = 0
		return max(all, 0)
	}
	told := frames * c.pace + off * c.grip
	c.owed = off * (1 - c.grip)
	c.pace += off / frames * c.grip * c.grip * 0.25
	c.grip = max(c.grip * 0.97, 0.1)
	return told
}

// How many steps of `step` seconds go in a frame of `dt`. `rest` = the time that has no step yet; it goes a little below zero when
// a step came early, so that frames that last about as long as a step have one each. When what is seen does not depend on it
// (between.odin), `each` = false: a step as soon as its time has come.
steps_for :: proc(rest: ^f64, dt, step: f64, each := true) -> int {
	rest^ += dt
	n := int(math.floor(rest^ / step + 1e-6))
	if even := int(math.round(dt / step)); each && even > 0 {
		if left := rest^ - f64(even) * step; left >= step * -0.5 && left < step { n = even }
	}
	n = max(n, 0)
	rest^ -= f64(n) * step
	return n
}

// How long to sleep so that there are not more than `most` frames per second. The last one started at `start`, was ready to be
// shown `work` seconds later, and it is `now`. `refresh` = times per second that the screen shows a new one, when it makes us wait
// for them (0 = it does not).
clock_wait :: proc(c: ^Clock, start, work, now, most, refresh: f64) -> f64 {
	if most <= 0 { return 0 }
	each := 1 / most
	if refresh > 0 && refresh <= most * 1.02 { // the screen already does it, unless nobody sees the window
		return max(each - (now - start) - 0.001, 0)
	}
	c.due = c.due + each < start ? start + each : c.due + each // when it cannot keep up, what is late is not made up for
	if refresh <= 0 { return max(c.due - now, 0) }
	return max(c.due - 0.5 / refresh - work - now, 0) // ready half a turn of the screen before, so that it is always the same one that shows it
}
