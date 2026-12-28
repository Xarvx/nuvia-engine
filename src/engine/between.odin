package engine

import "core:math"

// The physics takes 60 steps per second, and many screens show 75, 120 or 144 pictures. What it moves would stay still in one and
// jump in the next, so between two of its steps each thing is seen on its way from where it was to where it is.
//
// It is really put there while `_process` runs and the frame is drawn: a camera, a label or a light that follows something finds it
// where it is seen, and goes along with it. Before the next step everything is back in its place: the physics and
// `_physics_process` never notice. At 60 pictures per second each one has its step, nothing is in between, and none of this is done.
//
// It is about whatever moves during the steps, be it the physics or a script who does it. What a script puts far away in one go is not
// seen on its way there, and what `_process` moves by itself is left to it.

// Where a node is, as it keeps it: its position and its turn. One of 2D has only x, y and the last.
Place :: [6]f32

Between :: struct {
	on:    bool,   // it is needed now: the frames do not go at the pace of the steps
	open:  bool,   // a step is being done: who moves in it is noted
	step:  int,    // how many there have been
	pace:  f64,    // how long a frame lasts, more or less
	part:  f32,    // how much is seen of the last step, from 0 to 1
	late:  f64,    // seconds that what is seen goes behind the time of the game
	most:  [2]f64, // the most time without a step that there has been after a frame, in this second and in the one before
	since: f64,    // seconds since this second began
	list:  [dynamic]Moving,
}

@(private = "file")
Moving :: struct {
	node:      ^Node,
	step:      int,    // the last one that moved it
	was, now:  Place,  // before that step and after it
	seen:      Place,  // where it has been put for this frame
	shown:     bool,   // it is there right now
	solid:     bool,   // in that step it was the physics
	far, turn: f32,    // how much it moved in the one before
	taken:     [6]int, // until which step each of its numbers belongs to `_process`
}

// Faster than this nobody goes: a script put it somewhere else. It is not seen on its way there, and a body that is put there takes
// nobody with it nor sweeps what is in between.
LEAP_2D :: f32(4000) // pixels per second
LEAP_3D :: f32(40)   // meters per second

@(private = "file") SNAP   :: 30          // degrees: the same, with what a script turns in a step
@(private = "file") MEMORY :: PHYSICS_FPS // steps that something is remembered since it moved

@(private = "file")
place_of :: proc(n: ^Node) -> Place {
	if is_2d(n) { return {n.position.x, n.position.y, 0, 0, 0, n.rotation} }
	return {n.pos3.x, n.pos3.y, n.pos3.z, n.rot3.x, n.rot3.y, n.rot3.z}
}

@(private = "file")
place_put :: proc(n: ^Node, p: Place) {
	if is_2d(n) { n.position, n.rotation = {p[0], p[1]}, p[5] } else { n.pos3, n.rot3 = {p[0], p[1], p[2]}, {p[3], p[4], p[5]} }
}

// ---------------- during the steps ----------------

// Before the steps of a frame that lasts `dt`. `rest`: the time that had no step yet.
between_begin :: proc(dt, rest: f64) {
	b := &g.between
	if b.pace <= 0 { b.pace = dt }
	off := dt - b.pace
	b.pace += abs(off) < b.pace * 0.1 ? off / 32 : clamp(off, b.pace * -0.25, b.pace * 0.25) // a frame that takes long is not another pace
	steps := b.pace * PHYSICS_FPS // in each frame
	if g.project.no_smooth_motion || g.edit_mode || steps > 2.5 { b.on = false; return }
	if abs(steps - max(math.round(steps), 1)) > 0.01 {
		if !b.on { b.late, b.most, b.since = rest, rest, 0 }
		b.on = true
	} else if b.part > 0.9 { b.on = false } // when it is not noticed
}

between_step :: proc() {
	g.between.step += 1
	g.between.open = g.between.on
}

// Something is about to move it: during a step, where it is until now is kept. `solid`: it is the physics.
between_note :: proc(n: ^Node, solid := false) {
	b := &g.between
	if !b.open || !n.in_tree { return }
	if n.between == 0 {
		append(&b.list, Moving{node = n})
		n.between = len(b.list)
	}
	m := &b.list[n.between - 1]
	if m.step != b.step {
		if m.step != b.step - 1 { m.far, m.turn = 0, 0 } // it was still
		m.step, m.was, m.solid = b.step, place_of(n), solid
	} else if solid && !m.solid { // in this same step a script has moved it before
		m.solid = true
		leap(m, place_of(n))
	}
}

// How much a script has moved it. When it is too much, and it did not come going that fast, that is where its way begins.
@(private = "file")
leap :: proc(m: ^Moving, here: Place) -> (far, turn: f32) {
	far = vlen({here[0] - m.was[0], here[1] - m.was[1], here[2] - m.was[2]})
	for i in 3 ..< 6 { turn = max(turn, abs(shortest(here[i] - m.was[i]))) }
	if far > max((is_2d(m.node) ? LEAP_2D : LEAP_3D) * STEP_TIME, m.far * 3) { for i in 0 ..< 3 { m.was[i] = here[i] } }
	if turn > max(SNAP, m.turn * 3) { for i in 3 ..< 6 { m.was[i] = here[i] } }
	return
}

// The same turn (degrees), taken the short way.
@(private = "file")
shortest :: proc(turn: f32) -> f32 { return abs(turn) <= 180 ? turn : turn - 360 * math.round(turn / 360) }

between_step_over :: proc() {
	b := &g.between
	if !b.open { return }
	b.open = false
	#reverse for &m, i in b.list {
		if m.step != b.step {
			if m.step < b.step - MEMORY { drop(i) }
			continue
		}
		m.now = place_of(m.node)
		if m.node.entered == b.step { m.was = m.now } // it has just arrived: it does not come from anywhere
		if m.solid {
			m.far = vlen({m.now[0] - m.was[0], m.now[1] - m.was[1], m.now[2] - m.was[2]})
			m.turn = 0
			for a in 3 ..< 6 { m.turn = max(m.turn, abs(shortest(m.now[a] - m.was[a]))) }
		} else { m.far, m.turn = leap(&m, m.now) }
	}
}

// ---------------- while it is seen ----------------

// After the steps: how much of the last one is seen in this frame. What is seen goes behind the game by the most that the steps have been
// late in the last seconds, so it always moves as much as the frame lasts, however many steps there were in it. When there is less to
// wait for, it catches up so slowly that nobody notices.
between_show :: proc(dt, rest: f64) {
	b := &g.between
	b.part = 1
	if !b.on { return }
	b.since += dt
	if b.since > 1 { b.most, b.since = {rest, b.most[0]}, 0 }
	b.most[0] = max(b.most[0], rest)
	b.late = max(b.most[0], b.most[1], b.late - dt * 0.03)
	b.part = f32(clamp(1 + (rest - b.late) * PHYSICS_FPS, 0, 1))
	between_put()
}

// Everything goes where it is seen.
between_put :: proc() {
	b := &g.between
	if !b.on { return }
	back := 1 - b.part
	for &m in b.list {
		if m.step != b.step { continue }
		m.seen, m.shown = m.now, true
		if back <= 0 || m.was == m.now { continue } // but if a script moves it now, that has to be known
		for i in 0 ..< 3 { if m.taken[i] < b.step { m.seen[i] += (m.was[i] - m.now[i]) * back } }
		way: Vec3
		for i in 0 ..< 3 { if m.taken[i + 3] < b.step { way[i] = shortest(m.was[i + 3] - m.now[i + 3]) } }
		if is_2d(m.node) || max(abs(way.x), abs(way.y), abs(way.z)) < 4 {
			for i in 0 ..< 3 { m.seen[i + 3] += way[i] * back }
		} else if m.taken[3] < b.step && m.taken[4] < b.step && m.taken[5] < b.step { // three angles can say a small turn in a very different way
			quat :: proc(deg: Vec3) -> Quat { m := rot_matrix(deg); return quat_from_basis(mat_col(m, 0), mat_col(m, 1), mat_col(m, 2)) }
			turn := euler_from_basis(quat_to_basis(quat_mix(quat({m.now[3], m.now[4], m.now[5]}), quat({m.was[3], m.was[4], m.was[5]}), back)))
			m.seen[3], m.seen[4], m.seen[5] = turn.x, turn.y, turn.z
		}
		place_put(m.node, m.seen)
	}
}

// Everything goes back to where it really is, but for what a script has moved meanwhile. Returns whether something was elsewhere.
between_back :: proc() -> (away: bool) {
	for &m in g.between.list { if m.shown { take_back(&m); away = true } }
	return
}

@(private = "file")
take_back :: proc(m: ^Moving) {
	m.shown = false
	here := place_of(m.node)
	if here == m.seen { place_put(m.node, m.now); return }
	for i in 0 ..< 6 { // one by one: a script that sets only the x leaves the y to the physics
		if here[i] == m.seen[i] { here[i] = m.now[i] } else { m.taken[i] = g.between.step + MEMORY }
	}
	m.now = here
	place_put(m.node, here)
}

// Whether it is where it was put to be seen: no script has moved it since. If one has, that is where it is from now on.
between_untouched :: proc(n: ^Node) -> bool {
	if n.between == 0 { return false }
	m := &g.between.list[n.between - 1]
	if !m.shown { return false }
	if place_of(n) == m.seen { return true }
	take_back(m)
	return false
}

// Whether it is not seen where it really is, because of itself or of what it is in.
between_away :: proc(n: ^Node) -> bool {
	b := &g.between
	if !b.on || b.part >= 1 { return false }
	for p := n; p != nil; p = p.parent { if p.between != 0 && b.list[p.between - 1].shown { return true } }
	return false
}

// It leaves the game.
between_forget :: proc(n: ^Node) {
	if n.between == 0 { return }
	if m := &g.between.list[n.between - 1]; m.shown { take_back(m) }
	drop(n.between - 1)
}

@(private = "file")
drop :: proc(i: int) {
	list := &g.between.list
	list[i].node.between = 0
	unordered_remove(list, i)
	if i < len(list) { list[i].node.between = i + 1 }
}
