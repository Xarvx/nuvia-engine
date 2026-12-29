package engine

import "core:slice"

_ :: slice // used only when Jolt is built in

// Joint3D: ties two Physics3D bodies together (Jolt constraints). Same properties and rules as Joint2D (joint2d.odin): the node's position
// and rotation are the anchor, `a` is the body that moves, `b` what it hangs from (empty = the world).
//   pin     hinge around the joint's y axis, so a door works as it is (tilt the joint for other hinges). limit and motor in degrees
//   ball    turns freely around the anchor in every direction (chains, hanging lamps)
//   spring  elastic link between the centres of both bodies. length / hertz / damping
//   rope    the centres may come closer but never further than `length`
//   slider  `a` slides along the joint's x axis without turning. limit = units, motor = units per second
//   weld    glues both bodies together

when JOLT {

Joint3_Rec :: struct {
	node:   ^Node,     // nil = it is over; its memory goes in the next sync
	c:      rawptr,    // nil = it holds nothing right now
	ends:   Joint_Ends,
	seen:   int,
	body:   [2]^Rec3,  // what it hangs from (nil = the world), and what moves
	stamp:  [2]int,    // of those bodies
	cfg:    Joint_Cfg, // what Jolt knows
	tied:   bool,      // the two that follow are known
	frame:  [2]struct { p: Vec3, q: Quat }, // where it holds each body, as that body sees it
	length: f32,       // spring, rope: how far apart they were
	speed:  f32,       // of its motor right now
	force:  f32,       // how strong it is
	drives: bool,      // and it is moving the body
}

@(private = "file")
joint3d_of :: proc(n: ^Node) -> ^Joint3_Rec { return n.jrec3 != nil && n.jrec3.c != nil ? n.jrec3 : nil }

joint3d_active :: proc(n: ^Node) -> bool { return joint3d_of(n) != nil }

// pin: how much `a` has turned, in degrees.
joint3d_angle :: proc(n: ^Node) -> f32 {
	r := joint3d_of(n)
	return r != nil && r.cfg.type == .Pin ? HingeConstraint_GetCurrentAngle(r.c) / DEG : 0
}

// slider: how far `a` has gone along the axis.
joint3d_offset :: proc(n: ^Node) -> f32 {
	r := joint3d_of(n)
	return r != nil && r.cfg.type == .Slider ? SliderConstraint_GetCurrentPosition(r.c) : 0
}

// spring, rope: how long it is now.
joint3d_stretch :: proc(n: ^Node) -> f32 {
	r := joint3d_of(n)
	return r == nil || (r.cfg.type != .Spring && r.cfg.type != .Rope) ? 0 : vlen(held_at(r, 1) - held_at(r, 0))
}

// How hard the joint is pulling, in newtons (1 kg hanging still pulls with 9.81). Jolt gives the impulse of the last step.
joint3d_force :: proc(n: ^Node) -> f32 {
	r := joint3d_of(n)
	if r == nil { return 0 }
	v: Vec3
	#partial switch r.cfg.type {
	case .Pin:           HingeConstraint_GetTotalLambdaPosition(r.c, &v)
	case .Ball:          PointConstraint_GetTotalLambdaPosition(r.c, &v)
	case .Weld:          FixedConstraint_GetTotalLambdaPosition(r.c, &v)
	case .Spring, .Rope: v.x = DistanceConstraint_GetTotalLambdaPosition(r.c)
	case .Slider:
		side: [2]f32
		SliderConstraint_GetTotalLambdaPosition(r.c, &side)
		v = {side.x, side.y, SliderConstraint_GetTotalLambdaPositionLimits(r.c) + SliderConstraint_GetTotalLambdaMotor(r.c)}
	}
	return vlen(v) * PHYSICS_FPS
}

// After each step: the ones that pull harder than their break_force let go. They have to be told (`snapped`).
joints3d_break :: proc() -> []^Node {
	out := make([dynamic]^Node, context.temp_allocator)
	for r in p3.joints {
		n := r.node
		if n.joint.break_force <= 0 || joint3d_force(n) <= n.joint.break_force { continue }
		n.joint_broken = true
		untie(r)
		r.tied = false
		append(&out, n)
	}
	return out[:]
}

// The node leaves.
joint3d_drop :: proc(r: ^Joint3_Rec) {
	if r.node == nil { return }
	untie(r)
	r.node.jrec3, r.node = nil, nil
}

// A body goes: no joint of Jolt can outlive it.
joints3d_let_go :: proc(b: ^Rec3) { for r in p3.joints { if r.c != nil && (r.body[0] == b || r.body[1] == b) { untie(r) } } }

// The bodies are up to date; now the joints. `fresh`: the tree is another. `last`: the step comes right after.
joints3d_sync :: proc(fresh, last: bool) {
	if fresh {
		was := slice.clone(p3.joints[:], context.temp_allocator)
		clear(&p3.joints)
		for n in nodes_of(.Joint_3D) {
			if n.jrec3 == nil { n.jrec3 = new_clone(Joint3_Rec{node = n, ends = {rev = -1}}) }
			n.jrec3.seen = p3.epoch
			append(&p3.joints, n.jrec3)
		}
		for r in was { if r.node == nil || r.seen != p3.epoch { joint3d_drop(r); free(r) } }
	}
	for r in p3.joints {
		n := r.node
		cfg := joint_cfg(n)
		if !joint_find_ends(n, &r.ends) || cfg.type != r.cfg.type || n.joint_broken { untie(r); r.tied = false }
		if n.joint_broken { continue }
		a, b := r.ends.a, r.ends.b
		if !joint_can(n, &r.ends, a != nil && a.rec3 != nil, b != nil && b.rec3 != nil) { untie(r); continue }
		body := [2]^Rec3{b == nil ? nil : b.rec3, a.rec3}
		stamp := [2]int{b == nil ? 0 : b.rec3.stamp, a.rec3.stamp}
		if r.c == nil || body != r.body || stamp != r.stamp {
			untie(r)
			r.body, r.stamp, r.cfg = body, stamp, cfg
			tie(r)
		} else if cfg != r.cfg {
			if cfg.collide != r.cfg.collide { apart(r, !cfg.collide) }
			r.cfg = cfg
			tune(r)
		}
		if last { drive(r) }
	}
}

// Left to itself Jolt wakes a sleeping chain one link in each step: it falls apart link by link and then jerks, with a peak of force that can
// snap a joint. Before each step, whoever is tied to one that is awake wakes up too.
joints3d_wake :: proc() {
	pass :: proc(r: ^Joint3_Rec) -> bool {
		a, b := r.body[0], r.body[1]
		if r.c == nil || a == nil || a.mode != .Dynamic || b.mode != .Dynamic || Body_IsActive(a.body) == Body_IsActive(b.body) { return false }
		BodyInterface_ActivateBody(p3.bi, a.id)
		BodyInterface_ActivateBody(p3.bi, b.id)
		return true
	}
	for {
		again := false
		for r in p3.joints { if pass(r) { again = true } }
		#reverse for r in p3.joints { if pass(r) { again = true } }
		if !again { return }
	}
}

@(private = "file")
untie :: proc(r: ^Joint3_Rec) {
	if r.c == nil { return }
	PhysicsSystem_RemoveConstraint(p3.sys, r.c)
	Constraint_Destroy(r.c)
	r.c = nil
	if !r.cfg.collide { apart(r, false) }
	if r.drives { r.drives = false; driven(r.body[1], -1) }
	for b in r.body { if b != nil { hold(b, -1) } }
}

// One joint more, or less, for a body. What hangs should swing; what is loose, come to rest.
@(private = "file")
hold :: proc(b: ^Rec3, more: int) {
	b.ties += more
	if b.mode != .Dynamic { return }
	MotionProperties_SetAngularDamping(Body_GetMotionProperties(b.body), b.ties > 0 ? SWINGS : ROLLS)
	BodyInterface_ActivateBody(p3.bi, b.id)
}

// The two ends go through each other, or not any more.
@(private = "file")
apart :: proc(r: ^Joint3_Rec, on: bool) {
	a, b := r.body[0], r.body[1]
	if a == nil { return }
	drop :: proc(list: ^[dynamic]^Rec3, x: ^Rec3) { for y, i in list { if y == x { unordered_remove(list, i); return } } }
	if on { append(&a.apart, b); append(&b.apart, a) } else { drop(&a.apart, b); drop(&b.apart, a) }
	for x in r.body {
		BodyInterface_InvalidateContactCache(p3.bi, x.id)
		if x.mode == .Dynamic { BodyInterface_ActivateBody(p3.bi, x.id) }
	}
}

// Where it holds one of the two, in the world.
@(private = "file")
held_at :: proc(r: ^Joint3_Rec, i: int) -> Vec3 {
	p, q := pose3_of(r.body[i])
	return p + quat_turn(q, r.frame[i].p)
}

// Springs and ropes go from the centre of a body to the centre of the other.
@(private = "file")
centres :: proc(r: ^Joint3_Rec) {
	if r.cfg.type != .Spring && r.cfg.type != .Rope { return }
	for b, i in r.body {
		if b == nil { continue }
		n, f := b.node, &b.form
		r.frame[i] = {{}, QUAT_IDENTITY}
		if n.kind == .Walker3D { r.frame[i].p.y = n.height * 0.5 } else if n.model != nil {
			c := (n.model.lo + n.model.hi) * 0.5 * f.size
			r.frame[i].p = sane(f.x * c.x + f.y * c.y + f.z * c.z, FAR_3D)
		}
	}
}

@(private = "file")
tie :: proc(r: ^Joint3_Rec) {
	if !r.tied {
		r.tied = true
		m := node_global_matrix3(r.node)
		turn, _, _, _ := turn_and_axes3(m)
		if turn != turn { turn = QUAT_IDENTITY }
		here := sane(mat_col(m, 3), FAR_3D)
		for b, i in r.body {
			p, q := pose3_of(b)
			r.frame[i] = {quat_turn(quat_back(q), here - p), quat_mul(quat_back(q), turn)}
		}
		centres(r)
		r.length = vlen(held_at(r, 1) - held_at(r, 0))
	}
	centres(r)
	at, x, y: [2]Vec3
	for b, i in r.body {
		_, q := pose3_of(b)
		at[i] = held_at(r, i)
		x[i], y[i], _ = quat_to_basis(quat_mul(q, r.frame[i].q))
	}
	world := Body_GetFixedToWorldBody()
	b1, b2 := r.body[0] != nil ? r.body[0].body : world, r.body[1].body
	// chains need more solver steps than loose boxes, or a heavy end stretches them
	fill :: proc(s: ^Constraint_Settings) { s.velocity_steps, s.position_steps = 24, 6 }
	switch r.cfg.type {
	case .Pin:
		d: Hinge_Settings
		HingeConstraintSettings_Init(&d)
		fill(&d.base)
		d.space, d.point1, d.point2, d.axis1, d.axis2, d.normal1, d.normal2 = SPACE_WORLD, at[0], at[1], y[0], y[1], x[0], x[1]
		r.c = HingeConstraint_Create(d, b1, b2)
	case .Slider:
		d: Slider_Settings
		SliderConstraintSettings_Init(&d)
		fill(&d.base)
		d.space, d.point1, d.point2, d.axis1, d.axis2, d.normal1, d.normal2 = SPACE_WORLD, at[0], at[1], x[0], x[1], y[0], y[1]
		r.c = SliderConstraint_Create(d, b1, b2)
	case .Ball:
		d: Point_Settings
		PointConstraintSettings_Init(&d)
		fill(&d.base)
		d.space, d.point1, d.point2 = SPACE_WORLD, at[0], at[1]
		r.c = PointConstraint_Create(d, b1, b2)
	case .Weld:
		d: Fixed_Settings
		FixedConstraintSettings_Init(&d)
		fill(&d.base)
		d.space, d.point1, d.point2, d.axis_x1, d.axis_x2, d.axis_y1, d.axis_y2 = SPACE_WORLD, at[0], at[1], x[0], x[1], y[0], y[1]
		r.c = FixedConstraint_Create(d, b1, b2)
	case .Spring, .Rope:
		d: Distance_Settings
		DistanceConstraintSettings_Init(&d)
		fill(&d.base)
		d.space, d.point1, d.point2, d.min_distance, d.max_distance = SPACE_WORLD, at[0], at[1], 0, max(r.length, 0.01)
		r.c = DistanceConstraint_Create(d, b1, b2)
	case .Wheel:
	}
	if r.c == nil { return }
	PhysicsSystem_AddConstraint(p3.sys, r.c)
	for b in r.body { if b != nil { hold(b, 1) } }
	if !r.cfg.collide { apart(r, true) }
	tune(r)
}

@(private = "file")
strength :: proc(r: ^Joint3_Rec) -> f32 {
	c, a, b := &r.cfg, r.body[1], r.body[0]
	if c.motor_force > 0 { return c.motor_force }
	if c.motor_speed == 0 { return max(f32) } // then it is only a spring
	f := JOINT_STRONG * max(GRAVITY_3D, vlen(p3.gravity)) * (mass3_of(a) + (b != nil && b.mode == .Dynamic ? mass3_of(b) : 0))
	return c.type == .Slider ? f : f * (a.wide + vlen(r.frame[1].p))
}

@(private = "file")
motor :: proc(r: ^Joint3_Rec) {
	r.force = strength(r)
	f := r.force
	m := Motor_Settings{spring = {0, r.cfg.hertz > 0 ? r.cfg.hertz : 2, r.cfg.damping}, min_force = -f, max_force = f, min_torque = -f, max_torque = f}
	if r.cfg.type == .Pin { HingeConstraint_SetMotorSettings(r.c, m) } else { SliderConstraint_SetMotorSettings(r.c, m) }
}

// Tells Jolt everything about a joint but what it ties.
@(private = "file")
tune :: proc(r: ^Joint3_Rec) {
	c := &r.cfg
	// With a speed the motor goes at it; without one, hertz > 0 pulls back to where the joint started
	state: Motor_State = c.motor_speed != 0 ? .Velocity : c.hertz > 0 ? .Position : .Off
	lo, hi := limits(c)
	#partial switch c.type {
	case .Pin:
		HingeConstraint_SetLimits(r.c, lo * DEG, hi * DEG)
		motor(r)
		HingeConstraint_SetTargetAngularVelocity(r.c, r.speed * DEG)
		HingeConstraint_SetTargetAngle(r.c, 0)
		HingeConstraint_SetMotorState(r.c, state)
	case .Slider:
		SliderConstraint_SetLimits(r.c, lo, hi)
		motor(r)
		SliderConstraint_SetTargetVelocity(r.c, r.speed)
		SliderConstraint_SetTargetPosition(r.c, 0)
		SliderConstraint_SetMotorState(r.c, state)
	case .Spring, .Rope:
		length := max(c.length > 0 ? c.length : r.length, 0.01)
		DistanceConstraint_SetDistance(r.c, c.type == .Spring ? length : 0, length)
		DistanceConstraint_SetLimitsSpringSettings(r.c, {0, c.type == .Rope ? 0 : c.hertz > 0 ? c.hertz : 4, c.damping})
	}
	for b in r.body { if b != nil && b.mode == .Dynamic { BodyInterface_ActivateBody(p3.bi, b.id) } }
}

// Jolt needs them to have in them where the joint began.
@(private = "file")
limits :: proc(c: ^Joint_Cfg) -> (lo, hi: f32) {
	most := c.type == .Pin ? f32(180) : max(f32)
	if c.limit.x >= c.limit.y { return -most, most }
	return clamp(c.limit.x, -most, 0), clamp(c.limit.y, 0, most)
}

// What its motor does in the next step.
@(private = "file")
drive :: proc(r: ^Joint3_Rec) {
	c := &r.cfg
	if c.type != .Pin && c.type != .Slider { return }
	speed := c.motor_speed
	on := speed != 0
	if on && c.limit.x < c.limit.y {
		lo, hi := limits(c)
		at, slack := joint3d_offset(r.node), f32(0.005)
		if c.type == .Pin { at, slack = joint_turned(joint3d_angle(r.node), lo, hi), 0.2 }
		on = abs((speed > 0 ? hi : lo) - at) > slack
		speed = joint_brake(speed, at, lo, hi)
	}
	if speed != r.speed {
		r.speed = speed
		if c.type == .Pin { HingeConstraint_SetTargetAngularVelocity(r.c, speed * DEG) } else { SliderConstraint_SetTargetVelocity(r.c, speed) }
	}
	if on && strength(r) != r.force { motor(r) }
	if on == r.drives { return }
	r.drives = on // Jolt would take a slow one for something that is still, and it would go to sleep half way
	driven(r.body[1], on ? 1 : -1)
}

@(private = "file")
driven :: proc(b: ^Rec3, more: int) {
	b.driven += more
	if b.mode != .Dynamic { return }
	Body_SetAllowSleeping(b.body, b.driven == 0)
	if b.driven > 0 { BodyInterface_ActivateBody(p3.bi, b.id) }
}

}
