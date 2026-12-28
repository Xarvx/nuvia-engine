package engine

import "core:math"
import b2 "vendor:box2d"

// Walker2D: a character that walks, falls, jumps and goes up slopes. It uses Box2D's capsule mover, which slides it along static
// geometry, tiles and bodies; and it pushes the dynamic bodies it walks into. They do not push it: for them it is a kinematic body.

// Capsule of a Walker2D around its feet (the node's origin). It stays upright: rotation and scale do not touch it.
walker2d_capsule :: proc(n: ^Node) -> b2.Capsule {
	r := clamp(n.radius, 0.5, BIG_2D * 0.5)
	h := clamp(n.height, r * 2, BIG_2D)
	return {center1 = {0, -r}, center2 = {0, -(h - r)}, radius = r}
}

@(private = "file")
Mover :: struct {
	cap:       b2.Capsule,
	filter:    b2.QueryFilter,
	falls:     bool,
	floor_cos, floor_tan: f32, // of the steepest slope it walks on
	planes: [24]b2.CollisionPlane, // of what it touches where it was looked for last: the loose bodies, and then the rest
	shapes: [24]b2.ShapeId,
	count, loose: int,
}

@(private = "file")
collect_plane :: proc "c" (shape: b2.ShapeId, plane: ^b2.PlaneResult, user: rawptr) -> bool {
	m := cast(^Mover)user
	if !plane.hit { return true }
	if m.count >= len(m.planes) { return false }
	at, p := m.count, plane.plane
	m.count += 1
	if b2.Body_GetType(b2.Shape_GetBody(shape)) == .dynamicBody { // the last planes have the last word
		m.planes[at], m.shapes[at] = m.planes[m.loose], m.shapes[m.loose]
		at = m.loose
		m.loose += 1
		if !m.falls || -p.normal.y < m.floor_cos { p.offset = min(p.offset, 0) } // what is loose stops it, but it takes it nowhere: only as a floor
	}
	m.planes[at] = {plane = p, pushLimit = max(f32), clipVelocity = true}
	m.shapes[at] = shape
	return true
}

@(private = "file")
look :: proc(m: ^Mover, at: Vec2, slack: f32 = 0) {
	m.count, m.loose = 0, 0
	cap := m.cap
	cap.radius += slack
	b2.World_CollideMover(p2.world, at, cap, m.filter, collect_plane, m)
}

@(private = "file")
is_floor :: proc(m: ^Mover, i: int) -> bool { return -m.planes[i].plane.normal.y >= m.floor_cos }

// Slides the capsule from `start` towards `start + delta`. Returns where it ends, and leaves in `m` what it touches there.
@(private = "file")
slide :: proc(m: ^Mover, start, delta: Vec2) -> Vec2 {
	target, at := start + delta, start
	for _ in 0 ..< 5 {
		look(m, at)
		res := b2.SolvePlanes(target - at, m.planes[:m.count])
		step := res.delta * b2.World_CastMover(p2.world, at, m.cap, res.delta, m.filter)
		at += step
		if abs(step.x) + abs(step.y) < 0.01 { break }
	}
	look(m, at)
	return at
}

// Walkable ground at most `reach` px under the capsule: how far down it is.
@(private = "file")
ground :: proc(m: ^Mover, at: Vec2, reach: f32) -> (dist: f32, ok: bool) {
	frac := b2.World_CastMover(p2.world, at, m.cap, {0, reach}, m.filter)
	if frac >= 1 { return }
	under := m^ // lean on it a little: a capsule that only just touches reports nothing
	look(&under, at + {0, reach * frac + 0.5})
	for i in 0 ..< under.count { if is_floor(&under, i) { return reach * frac, true } }
	return
}

// What it stands on: the nearest thing under it that it could walk on. Nil if there is nothing.
@(private = "file")
floor_of :: proc(m: ^Mover) -> (body: b2.BodyId) {
	most := min(f32)
	for i in 0 ..< m.count {
		if !is_floor(m, i) { continue }
		b := b2.Shape_GetBody(m.shapes[i])
		near := m.planes[i].plane.offset - (b2.Body_GetType(b) == .staticBody ? 0.5 : 0) // between two, the one that moves
		if near > most { most, body = near, b }
	}
	return
}

@(private = "file")
mover_of :: proc(n: ^Node) -> Mover {
	slope := (clamp(n.max_slope, 0, 89) + 0.1) * DEG
	return {cap = walker2d_capsule(n), falls = n.gravity > 0, filter = {categoryBits = MOVER_BIT, maskBits = u64(n.mask)}, floor_cos = math.cos(slope), floor_tan = math.tan(slope)}
}

// A script put it somewhere, or what it is in moved.
walker2d_put :: proc(r: ^Rec2, at: Vec2) {
	body2d_put(r, at, 0)
	m := mover_of(r.node)
	look(&m, at, 1.5)
	r.floor = floor_of(&m)
	r.node.on_floor = r.node.gravity > 0 && b2.Body_IsValid(r.floor)
}

// One fixed step. The same as walker3d_step: the script sets `velocity`, gravity and floors are ours. With gravity = 0 nothing pulls it down
// and it moves freely in every direction (games seen from above).
walker2d_step :: proc(r: ^Rec2, dt: f32) {
	n, start := r.node, r.at
	falls, was_on_floor := n.gravity > 0, n.on_floor
	m := mover_of(n)
	n.velocity = sane(n.velocity, BIG_2D)
	if falls { if was_on_floor { n.velocity.y = min(n.velocity.y, 0) } else { n.velocity.y += sane(n.gravity, BIG_2D) * dt } }
	// In the air it keeps the speed of what it left, so that a jump on a moving platform lands on the platform
	if was_on_floor { r.carry = speed2_at(r.floor, start, dt) } else { r.carry.y = 0 }
	if !falls || linalg_len(r.carry) > LEAP_2D { r.carry = {} }
	if n.velocity.y < 0 { r.carry.y = min(r.carry.y, 0) } // jumping off something that goes down is still a jump
	at := slide(&m, start, (n.velocity + r.carry) * dt)

	n.on_floor, n.on_wall, n.on_ceiling = false, false, false
	touch :: proc(n: ^Node, m: ^Mover) -> (steep: bool) {
		for i in 0 ..< m.count {
			ny := m.planes[i].plane.normal.y
			if is_floor(m, i) { n.on_floor = true } else if ny > 0.7 { n.on_ceiling = true } else { n.on_wall = true; steep |= ny < -0.05 }
		}
		return
	}
	if touch(n, &m) && falls && !n.on_floor && n.velocity.y >= 0 && at.y < start.y + r.carry.y * dt - 0.01 {
		// walking must not climb what is steeper than max_slope: try again without the push
		n.on_wall, n.on_ceiling = false, false
		at = slide(&m, start, {r.carry.x * dt, (n.velocity.y + r.carry.y) * dt})
		_ = touch(n, &m)
		n.on_wall = true
	}
	if falls && !n.on_floor && n.velocity.y >= 0 { // stay glued to the ground when it goes down (slopes, small steps)
		reach := was_on_floor ? 2 + abs(at.x - start.x) * m.floor_tan : 1.5
		if d, ok := ground(&m, at, reach); ok {
			n.on_floor = true
			if was_on_floor { at.y += d }
		}
	}
	for i in 0 ..< m.count { // push the dynamic bodies it runs into, but for the ones that come at it by themselves: those bounce on its body
		dir := m.planes[i].plane.normal
		body := b2.Shape_GetBody(m.shapes[i])
		if b2.Body_GetType(body) != .dynamicBody || (falls && abs(dir.x) <= 0.5) { continue }
		into := -b2.Dot(n.velocity, dir) // speed against the surface
		cur := -b2.Dot(b2.Body_GetLinearVelocity(body), dir)
		if into > cur && cur > -50 {
			mass := max(b2.Body_GetMass(body), 0.001)
			dv := (into - cur) * clamp(4 / mass, 0.1, 1)
			b2.Body_ApplyLinearImpulseToCenter(body, -dir * dv * mass, true)
		}
	}

	look(&m, at, 0.5) // a little slack, so that standing still does not flicker
	for i in 0 ..< m.count { // what it runs into: it goes on along it, and no faster against it than it moves away
		way := m.planes[i].plane.normal
		if is_floor(&m, i) { continue } // a slope you can walk does not slow you down
		into, most := b2.Dot(n.velocity, way), min(b2.Dot(speed2_at(b2.Shape_GetBody(m.shapes[i]), at, dt) - r.carry, way), 0)
		if into >= most { continue }
		up := min(n.velocity.y, 0)
		n.velocity += way * (most - into)
		if falls { n.velocity.y = max(n.velocity.y, up) } // nobody climbs something steep by walking against it
	}
	if falls {
		if n.on_floor { n.velocity.y = min(n.velocity.y, 0) } else if was_on_floor && n.velocity.y < 0 { n.velocity.y += r.carry.y } // it takes with it the speed of what it jumped from
	}

	look(&m, at, 1.5)
	r.floor = floor_of(&m)
	touching := make([dynamic]^Node, context.temp_allocator)
	for s in m.shapes[:m.count] { if o := cast(^Node)b2.Shape_GetUserData(s); o != nil && !node_in(touching[:], o) { append(&touching, o) } }
	r.touching = touching[:]

	at = sane(at, FAR_2D)
	keep := n.rotation // the script owns the rotation; the capsule stays upright
	up: Above
	between_note(n, true)
	node2d_put(n, at, {1, 0}, &up)
	n.rotation = keep
	r.pos, r.above = n.position, up.t
	kinematic2d_go(r, at, 0, true)
}

// Who touches it: what it found in its own step, and what came to it in the one of Box2D (something fast will be gone when it looks
// again).
walker2d_near :: proc(r: ^Rec2) -> []^Node {
	out := make([dynamic]^Node, context.temp_allocator)
	append(&out, ..r.touching)
	for c in contacts2d_of(r.body) {
		for s in ([2]b2.ShapeId{c.shapeIdA, c.shapeIdB}) {
			if o := cast(^Node)b2.Shape_GetUserData(s); o != nil && o != r.node && !node_in(out[:], o) { append(&out, o) }
		}
	}
	return out[:]
}
