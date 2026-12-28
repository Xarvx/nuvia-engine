package engine

import "core:math"

_ :: math // used only when Jolt is built in

// Walker3D: a character that walks, falls, jumps, and goes up slopes and steps. Jolt's virtual character slides it along what there is, and
// it pushes the loose bodies it walks into. For them it is a kinematic body: they bounce on it, and do not push it back. What it stands on
// takes it along.

when JOLT {

// What the record of a walker has besides its body, which is what the others touch.
Walk3 :: struct {
	char:      rawptr,         // Jolt's virtual character: it decides where it goes
	filter:    rawptr,
	listener:  rawptr,
	sees:      Filter3,
	floor_cos: f32,            // what is flatter than this is a floor
	carry:     Vec3,           // speed of the platform it stands on, or jumped from
	touching:  []^Node,        // what it touches after its step
	against:   [dynamic]^Rec3, // what came to it in the step of Jolt
}

@(private = "file") NEAR :: f32(0.04) // what is nearer than this touches it, so that standing still does not flicker

@(private = "file") listener_procs: Character_Listener_Procs

walkers3d_init :: proc() {
	listener_procs = {added = rawptr(on_contact), persisted = rawptr(on_contact)}
	CharacterContactListener_SetProcs(&listener_procs)
}

// Loose bodies do not move it, whatever falls on it or hits it, but for the one it stands on. And it pushes them, but for the ones that come
// at it by themselves: those bounce on its body.
@(private = "file")
on_contact :: proc "c" (user: rawptr, char: rawptr, c: ^Character_Contact, settings: ^Character_Contact_Settings) {
	if c.motion != .Dynamic { return }
	v, way := c.linear_velocity, c.contact_normal
	settings.can_push_character = c.surface_normal.y >= (^Rec3)(user).floor_cos
	settings.can_receive_impulses = v.x * way.x + v.y * way.y + v.z * way.z < 0.5
}

walker3d_make :: proc(r: ^Rec3) {
	n := r.node
	radius, height := walker3d_sizes(n)
	gap := min(f32(0.02), radius * 0.2) // Jolt keeps it this far from everything: with so much less it stops where it is seen to touch
	shape := upright_capsule(radius - gap, height - gap * 2, 0) // ... and by itself it holds it that much higher
	defer Shape_Destroy(shape)
	s: Character_Virtual_Settings
	CharacterVirtualSettings_Init(&s)
	s.base.shape, s.base.up, s.character_padding = shape, {0, 1, 0}, gap
	s.mass = 0 // it weighs nothing on what it stands on: it would throw light crates around
	s.max_strength = 100
	r.char = CharacterVirtual_Create(s, r.at, QUAT_IDENTITY, 0, p3.sys)
	r.sees = {me = r}
	r.filter = BodyFilter_Create(&r.sees)
	r.listener = CharacterContactListener_Create(r)
	CharacterVirtual_SetListener(r.char, r.listener)
	rules(r)
	look_around(r)
}

walker3d_free :: proc(r: ^Rec3) {
	if r.char == nil { return }
	CharacterBase_Destroy(r.char)
	CharacterContactListener_Destroy(r.listener)
	BodyFilter_Destroy(r.filter)
	r.char, r.listener, r.filter = nil, nil, nil
}

// A script put it somewhere, or what it is in moved.
walker3d_put :: proc(r: ^Rec3, at: Vec3) {
	CharacterVirtual_SetPosition(r.char, at)
	rules(r)
	look_around(r)
	r.node.on_floor = r.node.gravity > 0 && CharacterBase_GetGroundState(r.char) == 0
}

// What it sees and what is too steep for it, as the node says now.
@(private = "file")
rules :: proc(r: ^Rec3) {
	n := r.node
	r.sees.mask = n.mask
	slope := (clamp(n.max_slope, 1, 89) + 0.1) * DEG
	r.floor_cos = math.cos(slope)
	CharacterBase_SetMaxSlopeAngle(r.char, n.gravity > 0 ? slope : 0) // 0 = nothing is too steep for it
}

// Finds out what it touches where it is.
@(private = "file")
look_around :: proc(r: ^Rec3) { CharacterVirtual_RefreshContacts(r.char, LAYER_MOVING, p3.sys, r.filter, nil, p3_temp()) }

@(private = "file")
Contact3 :: struct { using contact: Character_Contact, rec: ^Rec3 }

@(private = "file")
contacts_near :: proc(r: ^Rec3, reach := NEAR) -> []Contact3 {
	out := make([dynamic]Contact3, context.temp_allocator)
	for i in 0 ..< CharacterVirtual_GetNumActiveContacts(r.char) {
		c: Contact3
		CharacterVirtual_GetActiveContact(r.char, i, &c)
		if c.was_discarded || c.distance > reach { continue }
		c.rec = rec3_of(c.body)
		if c.rec != nil { append(&out, c) }
	}
	return out[:]
}

// Speed of what is under its feet, turns included. In the air it keeps the one it left with, so that a jump on a moving platform lands on
// the platform.
@(private = "file")
carried :: proc(r: ^Rec3, at: Vec3, dt: f32) -> (v: Vec3) {
	floor: ^Rec3
	nearest := max(f32)
	for c in contacts_near(r, max(f32)) {
		if c.surface_normal.y < r.floor_cos { continue }
		d := abs(c.distance) + (c.rec.mode == .Static ? 0.005 : 0)
		if d < nearest { nearest, floor = d, c.rec }
	}
	if floor != nil { v = speed3_at(floor, at, dt) }
	return vlen(v) > LEAP_3D ? {} : v
}

// One fixed step. Mirrors walker2d_step: the script sets `velocity`, gravity and floors are ours. With gravity = 0 nothing pulls it down
// and it moves freely in every direction.
walker3d_step :: proc(r: ^Rec3, dt: f32) {
	n := r.node
	falls, was_on_floor := n.gravity > 0, n.on_floor
	at: Vec3
	CharacterVirtual_GetPosition(r.char, &at)
	rules(r)
	n.vel3 = sane(n.vel3, BIG_3D)
	if falls { if was_on_floor { n.vel3.y = max(n.vel3.y, 0) } else { n.vel3.y -= sane(n.gravity, BIG_3D) * dt } }
	if was_on_floor { r.carry = carried(r, at, dt) } else { r.carry.y = 0 }
	if !falls { r.carry = {} }
	if n.vel3.y > 0 { r.carry.y = max(r.carry.y, 0) } // jumping off something that goes down is still a jump

	FASTEST :: 500
	speed := n.vel3 + r.carry
	if l := vlen(speed); l > FASTEST { speed *= FASTEST / l }
	CharacterVirtual_SetLinearVelocity(r.char, speed)
	if falls {
		_, height := walker3d_sizes(n)
		CharacterVirtual_ExtendedUpdate(r.char, dt, {
			stick_to_floor_step_down = {0, -min(0.5, height * 0.3), 0},
			walk_stairs_step_up = {0, min(0.4, height * 0.25), 0},
			walk_stairs_min_step_forward = 0.02,
			walk_stairs_step_forward_test = 0.15,
			walk_stairs_cos_angle_forward_contact = math.cos(f32(75) * DEG),
		}, LAYER_MOVING, p3.sys, r.filter, nil, p3_temp())
	} else { CharacterVirtual_Update(r.char, dt, LAYER_MOVING, p3.sys, r.filter, nil, p3_temp()) }
	CharacterVirtual_GetPosition(r.char, &at)
	look_around(r) // what it has now is from before it moved

	contacts := contacts_near(r)
	n.on_floor, n.on_wall, n.on_ceiling = falls && CharacterBase_GetGroundState(r.char) == 0, false, false
	rises := was_on_floor && n.vel3.y <= 0 ? max(r.carry.y, 0) * dt : 0 // a loose platform that takes it up arrives there after it
	touching := make([dynamic]^Node, context.temp_allocator)
	for c in contacts {
		if !node_in(touching[:], c.rec.node) { append(&touching, c.rec.node) }
		way := c.contact_normal
		if c.surface_normal.y >= r.floor_cos { // a slope you can walk does not slow you down
			if !falls || (rises > 0 && c.distance <= rises + 0.005) { n.on_floor = true }
			continue
		}
		if way.y < -0.7 { n.on_ceiling = true } else { n.on_wall = true }
		if c.distance > 0.005 { continue }
		// It runs into it: it goes on along it, and no faster against it than it moves away
		into, most := vdot(n.vel3, way), min(vdot(speed3_at(c.rec, c.position, dt) - r.carry, way), 0)
		if into >= most { continue }
		up := max(n.vel3.y, 0)
		n.vel3 += way * (most - into)
		if falls { n.vel3.y = min(n.vel3.y, up) } // nobody climbs something steep by walking against it
	}
	r.touching = touching[:]
	if falls {
		if n.on_floor { n.vel3.y = 0 } else if was_on_floor && n.vel3.y > 0 { n.vel3.y += r.carry.y } // it takes with it the speed of what it jumped from
	}

	at = sane(at, FAR_3D)
	between_note(n, true)
	node3d_put_at(n, at) // the script owns the rotation; the capsule stays upright
	r.pos = n.pos3
	kinematic3d_go(r, at, QUAT_IDENTITY, true)
}

// It touches the body of this walker, or not any more.
walker3d_hit :: proc(walker, other: ^Node, on: bool) {
	if walker.rec3 == nil || other.rec3 == nil { return }
	list := &walker.rec3.against
	for x, i in list { if x == other.rec3 { if !on { ordered_remove(list, i) }; return } }
	if on { append(list, other.rec3) }
}

walker3d_forget_gone :: proc(r: ^Rec3) {
	#reverse for x, i in r.against { if x.node == nil { ordered_remove(&r.against, i) } }
}

// Who touches it: what it found in its own step, and what came to it in the one of Jolt.
walker3d_near :: proc(r: ^Rec3) -> []^Node {
	out := make([dynamic]^Node, context.temp_allocator)
	append(&out, ..r.touching)
	for x in r.against { if x.node != nil && !node_in(out[:], x.node) { append(&out, x.node) } }
	return out[:]
}

}
