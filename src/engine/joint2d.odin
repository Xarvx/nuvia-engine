package engine

import "core:fmt"
import "core:math"
import "core:slice"
import ks "../kscript"
import b2 "vendor:box2d"

// Joint2D: ties two Physics2D bodies together (Box2D joints). The node's position (and rotation) is the anchor:
//   pin     hinge around the anchor (doors, wheels, pendulums). limit = degrees, motor = degrees per second
//   spring  elastic link between the centres of both bodies. length / hertz / damping
//   rope    the centres may come closer but never further than `length`
//   slider  `a` slides along the joint's x axis (rotate the joint to change it). limit = pixels, motor = px/s
//   weld    glues both bodies together (hertz > 0 = a bit springy)
//   wheel   like slider with a free-spinning wheel and a suspension spring; motor = degrees per second of the wheel
// `a` is the body that moves, `b` what it hangs from (empty = the world). Both are paths relative to the joint
// ("Door", "../Crate"); they must be Physics2D bodies (body = static / dynamic / kinematic, or a Walker2D).
//
// It ties them as they are when it finds both, and remembers it: if one of them loses its body and has it again, it is tied in the same
// way. Everything but `type`, `a` and `b` changes in a joint that is already made.

Joint_Kind :: enum { Pin, Spring, Rope, Slider, Weld, Wheel, Ball } // Wheel: only 2D. Ball: only 3D

JOINT_NAMES := [Joint_Kind]string{.Pin = "pin", .Spring = "spring", .Rope = "rope", .Slider = "slider", .Weld = "weld", .Wheel = "wheel", .Ball = "ball"}

joint_kind_ok :: proc(n: ^Node, k: Joint_Kind) -> bool { return k != (n.kind == .Joint3D ? .Wheel : .Ball) }

Joint_Cfg :: struct {
	type:        Joint_Kind,
	a, b:        string,
	collide:     bool,
	limit:       Vec2,  // lo >= hi = no limit. pin: degrees; slider / wheel: pixels
	motor_speed: f32,   // pin / wheel: degrees per second; slider: pixels per second
	motor_force: f32,   // 0 = as strong as needed: see JOINT_STRONG
	length:      f32,   // spring / rope; 0 = the distance when the joint is created
	hertz:       f32,   // spring stiffness; for spring/wheel 0 = 4
	damping:     f32,
	break_force: f32,   // 0 = never breaks
}

// ---------------- the same in 2D and 3D ----------------

// The nodes that `a` and `b` name, looked for again when something in the tree changes.
Joint_Ends :: struct { a, b: ^Node, rev: int }

// false = they are not the ones there were.
joint_find_ends :: proc(n: ^Node, e: ^Joint_Ends) -> (same: bool) {
	if e.rev == g.tree_rev { return true }
	e.rev = g.tree_rev
	find :: proc(n: ^Node, path: string) -> ^Node { return path == "" ? nil : node_get(n, path) }
	a, b := find(n, n.joint.a), find(n, n.joint.b)
	same = a == e.a && b == e.b
	e.a, e.b = a, b
	return
}

// What a joint is like, with numbers that a physics library can take, and without what it does not need to know.
joint_cfg :: proc(n: ^Node) -> (c: Joint_Cfg) {
	BIG :: 1e6
	c = n.joint
	c.a, c.b, c.break_force = "", "", 0
	c.limit, c.motor_speed, c.length = sane(c.limit, BIG), sane(c.motor_speed, BIG), sane(c.length, BIG)
	c.motor_force, c.hertz, c.damping = sane(c.motor_force, 1e12), sane(c.hertz, 1000), sane(c.damping, 1000)
	return
}

joint_trace :: proc(n: ^Node, e: ^Joint_Ends) {
	if n == nil { return } // it is over
	for x in ([3]^Node{n, e.a, e.b}) { if x != nil { ks.gc_mark_value(&x.native) } }
}

// Can it tie them? It says why not, once. When it has already worked it is not a mistake: one of the two is gone.
joint_can :: proc(n: ^Node, e: ^Joint_Ends, solid_a, solid_b: bool) -> bool {
	j := &n.joint
	ok := solid_a && (solid_b || j.b == "") && e.a != e.b
	if !ok && !n.joint_told {
		what := "`a` and `b` are the same node"
		body := n.kind == .Joint3D ? "Physics3D" : "Physics2D"
		switch {
		case j.a == "": what = "`a` is empty: set the body that moves"
		case !solid_a:  what = fmt.tprintf("`a` (\"%s\") is not a %s body", j.a, body)
		case e.a != e.b: what = fmt.tprintf("`b` (\"%s\") is not a %s body", j.b, body)
		}
		warn("%s '%s': %s", NODE_KIND_NAMES[n.kind], n.name, what)
	}
	n.joint_told = true
	return ok
}

// A motor without `motor_force` is this many times as strong as it takes to lift the two bodies. More than that, and it would go through what
// is in its way, or take long to let go of it.
JOINT_STRONG :: 100

// The speed with which a motor stops right at its limit, and does not push against it.
joint_brake :: proc(speed, at, lo, hi: f32) -> f32 {
	most := abs(speed)
	return clamp(clamp(speed, (lo - at) * PHYSICS_FPS, (hi - at) * PHYSICS_FPS), -most, most)
}

// A little past 180 degrees is -179: the angle as the closest limit sees it.
joint_turned :: proc(at, lo, hi: f32) -> f32 {
	if at < lo && at + 360 - hi < lo - at { return at + 360 }
	if at > hi && lo - at + 360 < at - hi { return at - 360 }
	return at
}

// `a` or `b` is another path.
joint_ends_changed :: proc(n: ^Node) {
	n.joint_told = false
	if n.jrec2 != nil { n.jrec2.ends.rev = -1 }
	if n.jrec3 != nil { n.jrec3.ends.rev = -1 }
}

// ---------------- 2D ----------------

Joint_Rec :: struct {
	node:   ^Node,           // nil = it is over; its memory goes in the next sync
	id:     b2.JointId,
	ends:   Joint_Ends,
	seen:   int,
	body:   [2]b2.BodyId,    // of what it hangs from, and of what moves
	cfg:    Joint_Cfg,       // what Box2D knows
	tied:   bool,            // the two that follow are known
	anchor: [2]b2.Transform, // where it holds each body, as that body sees it
	length: f32,             // spring, rope: how far apart they were
	speed:  f32,             // of its motor right now
	force:  f32,             // and how strong it is
}

@(private = "file")
joint2d_of :: proc(n: ^Node) -> ^Joint_Rec { return n.jrec2 != nil && b2.Joint_IsValid(n.jrec2.id) ? n.jrec2 : nil }

joint2d_active :: proc(n: ^Node) -> bool { return joint2d_of(n) != nil }

// pin, wheel: how much `a` has turned, in degrees.
joint2d_angle :: proc(n: ^Node) -> f32 {
	r := joint2d_of(n)
	if r == nil || (r.cfg.type != .Pin && r.cfg.type != .Wheel) { return 0 }
	turn: [2]f32
	for body, i in r.body { turn[i] = angle_of(b2.MulRot(b2.Body_GetRotation(body), r.anchor[i].q)) }
	return angle_flip(wrap_angle(turn[1] - turn[0])) / DEG
}

// slider, wheel: how far `a` has gone along the axis, in pixels.
joint2d_offset :: proc(n: ^Node) -> f32 {
	r := joint2d_of(n)
	if r == nil || (r.cfg.type != .Slider && r.cfg.type != .Wheel) { return 0 }
	at: [2]Vec2
	for body, i in r.body { at[i] = b2.TransformPoint(b2.Body_GetTransform(body), r.anchor[i].p) }
	return b2.Dot(at[1] - at[0], b2.Rot_GetXAxis(b2.MulRot(b2.Body_GetRotation(r.body[0]), r.anchor[0].q)))
}

// spring, rope: how long it is now, in pixels.
joint2d_stretch :: proc(n: ^Node) -> f32 {
	r := joint2d_of(n)
	return r == nil || (r.cfg.type != .Spring && r.cfg.type != .Rope) ? 0 : b2.DistanceJoint_GetCurrentLength(r.id)
}

// How hard the joint is pulling right now (mass * px/s^2: a body of mass 1 hanging still pulls with 980).
joint2d_force :: proc(n: ^Node) -> f32 {
	r := joint2d_of(n)
	return r == nil ? 0 : b2.Length(b2.Joint_GetConstraintForce(r.id))
}

// After each step: the ones that pull harder than their break_force let go. They have to be told (`snapped`).
joints2d_break :: proc() -> []^Node {
	out := make([dynamic]^Node, context.temp_allocator)
	for r in p2.joints {
		n := r.node
		if n.joint.break_force <= 0 || joint2d_force(n) <= n.joint.break_force { continue }
		n.joint_broken = true
		untie(r)
		r.tied = false
		append(&out, n)
	}
	return out[:]
}

@(private = "file")
untie :: proc(r: ^Joint_Rec) {
	if b2.Joint_IsValid(r.id) { b2.DestroyJoint(r.id) }
	r.id = {}
	if b2.Body_IsValid(r.body[1]) { b2.Body_SetSleepThreshold(r.body[1], STILL_2D) }
}

// The node leaves.
joint2d_drop :: proc(r: ^Joint_Rec) {
	if r.node == nil { return }
	untie(r)
	r.node.jrec2, r.node = nil, nil
}

// The bodies are up to date; now the joints. `fresh`: the tree is another. `last`: the step comes right after.
joints2d_sync :: proc(fresh, last: bool) {
	if fresh {
		was := slice.clone(p2.joints[:], context.temp_allocator)
		clear(&p2.joints)
		for n in nodes_of(.Joint_2D) {
			if n.jrec2 == nil { n.jrec2 = new_clone(Joint_Rec{node = n, ends = {rev = -1}}) }
			n.jrec2.seen = p2.epoch
			append(&p2.joints, n.jrec2)
		}
		for r in was { if r.node == nil || r.seen != p2.epoch { joint2d_drop(r); free(r) } }
	}
	for r in p2.joints {
		n := r.node
		cfg := joint_cfg(n)
		if !joint_find_ends(n, &r.ends) || cfg.type != r.cfg.type || n.joint_broken { untie(r); r.tied = false }
		if n.joint_broken { continue }
		a, b := r.ends.a, r.ends.b
		if !joint_can(n, &r.ends, a != nil && a.rec2 != nil, b != nil && b.rec2 != nil) { untie(r); continue }
		body := [2]b2.BodyId{b == nil ? ground() : b.rec2.body, a.rec2.body}
		if body != r.body || !b2.Joint_IsValid(r.id) {
			untie(r)
			r.body, r.cfg = body, cfg
			tie(r)
		} else if cfg != r.cfg {
			r.cfg = cfg
			tune(r)
		} else if centres(r) { b2.Joint_SetLocalFrameA(r.id, r.anchor[0]); b2.Joint_SetLocalFrameB(r.id, r.anchor[1]) }
		if last { drive(r) }
	}
}

// What its motor does in the next step.
@(private = "file")
drive :: proc(r: ^Joint_Rec) {
	c := &r.cfg
	if c.motor_speed == 0 || (c.type != .Pin && c.type != .Slider && c.type != .Wheel) { return }
	speed, force := c.motor_speed, strength(r)
	if c.limit.x < c.limit.y {
		#partial switch c.type {
		case .Pin:    lo, hi := pin_limits(c); speed = joint_brake(speed, joint_turned(joint2d_angle(r.node), lo, hi), lo, hi)
		case .Slider: speed = joint_brake(speed, joint2d_offset(r.node), c.limit.x, c.limit.y)
		}
	}
	if speed == r.speed && force == r.force { return }
	r.speed, r.force = speed, force
	#partial switch c.type {
	case .Pin:    b2.RevoluteJoint_SetTargetMotorSpeed(r.id, angle_flip(speed) * DEG); b2.RevoluteJoint_SetMaxMotorTorque(r.id, force)
	case .Slider: b2.PrismaticJoint_SetTargetMotorSpeed(r.id, speed); b2.PrismaticJoint_SetMaxMotorForce(r.id, force)
	case .Wheel:  b2.WheelJoint_SetMaxMotorTorque(r.id, force)
	}
}

@(private = "file")
strength :: proc(r: ^Joint_Rec) -> f32 {
	c := &r.cfg
	if c.motor_force > 0 { return c.motor_force }
	d := b2.Body_GetMassData(r.body[1])
	f := JOINT_STRONG * max(GRAVITY_2D, b2.Length(p2.gravity)) * (d.mass + b2.Body_GetMass(r.body[0]))
	return c.type == .Slider ? f : f * (math.sqrt(d.rotationalInertia / max(d.mass, 1e-6)) + b2.Distance(d.center, r.anchor[1].p))
}

// Box2D counts angles from -180 to 180 and would lose its way beyond.
@(private = "file")
pin_limits :: proc(c: ^Joint_Cfg) -> (lo, hi: f32) {
	MOST :: 179
	return clamp(c.limit.x, -MOST, MOST), clamp(c.limit.y, -MOST, MOST)
}

@(private = "file")
ground :: proc() -> b2.BodyId {
	if !b2.Body_IsValid(p2.ground) { p2.ground = b2.CreateBody(p2.world, b2.DefaultBodyDef()) }
	return p2.ground
}

// Springs and ropes go from the centre of a body to the centre of the other, wherever it is now: a ColorRect that grows has it in
// another place.
@(private = "file")
centres :: proc(r: ^Joint_Rec) -> (changed: bool) {
	if r.cfg.type != .Spring && r.cfg.type != .Rope { return }
	for n, i in ([2]^Node{r.ends.b, r.ends.a}) {
		if n == nil { continue }
		f := &n.rec2.form
		if p := sane(f.x * f.center.x + f.y * f.center.y, FAR_2D); r.anchor[i] != {p, {1, 0}} { r.anchor[i], changed = {p, {1, 0}}, true }
	}
	return
}

@(private = "file")
tie :: proc(r: ^Joint_Rec) {
	n := r.node
	if !r.tied {
		r.tied = true
		t := node_global_transform(n)
		turn, _, _ := turn_and_axes(t)
		here := b2.Transform{sane(t.o, FAR_2D), rot_of(sane(turn, math.PI))}
		for body, i in r.body { r.anchor[i] = b2.InvMulTransforms(b2.Body_GetTransform(body), here) }
		centres(r)
		at: [2]Vec2
		for body, i in r.body { at[i] = b2.TransformPoint(b2.Body_GetTransform(body), r.anchor[i].p) }
		r.length = b2.Distance(at[0], at[1])
	}
	centres(r)
	fill :: proc(d: ^b2.JointDef, r: ^Joint_Rec) { // for Box2D body A is what it hangs from, and body B the one that moves
		d.userData, d.collideConnected = r.node, r.cfg.collide
		d.bodyIdA, d.bodyIdB = r.body[0], r.body[1]
		d.localFrameA, d.localFrameB = r.anchor[0], r.anchor[1]
	}
	switch r.cfg.type {
	case .Pin:           d := b2.DefaultRevoluteJointDef();  fill(&d.base, r); r.id = b2.CreateRevoluteJoint(p2.world, d)
	case .Slider:        d := b2.DefaultPrismaticJointDef(); fill(&d.base, r); r.id = b2.CreatePrismaticJoint(p2.world, d)
	case .Wheel:         d := b2.DefaultWheelJointDef();     fill(&d.base, r); r.id = b2.CreateWheelJoint(p2.world, d)
	case .Weld:          d := b2.DefaultWeldJointDef();      fill(&d.base, r); r.id = b2.CreateWeldJoint(p2.world, d)
	case .Spring, .Rope: d := b2.DefaultDistanceJointDef();  fill(&d.base, r); r.id = b2.CreateDistanceJoint(p2.world, d)
	case .Ball: return
	}
	if b2.Joint_IsValid(r.id) { tune(r) } // it makes none with what it does not like
}

STILL_2D :: 0.05 * LENGTH_UNITS // slower than this for half a second, a body goes to sleep

// Tells Box2D everything about a joint but what it ties.
@(private = "file")
tune :: proc(r: ^Joint_Rec) {
	id, c := r.id, &r.cfg
	limited, on, springy := c.limit.x < c.limit.y, c.motor_speed != 0, c.hertz > 0
	hertz := springy ? c.hertz : 4
	turn := angle_flip(c.motor_speed) * DEG
	r.speed, r.force = c.motor_speed, strength(r)
	b2.Joint_SetCollideConnected(id, c.collide)
	switch c.type {
	case .Pin:
		lo, hi := pin_limits(c)
		if y_up() { lo, hi = -hi, -lo }
		b2.RevoluteJoint_EnableLimit(id, limited)
		if limited { b2.RevoluteJoint_SetLimits(id, lo * DEG, hi * DEG) }
		b2.RevoluteJoint_EnableMotor(id, on)
		b2.RevoluteJoint_SetMaxMotorTorque(id, r.force)
		b2.RevoluteJoint_SetTargetMotorSpeed(id, turn)
		b2.RevoluteJoint_EnableSpring(id, springy)
		b2.RevoluteJoint_SetSpringHertz(id, c.hertz)
		b2.RevoluteJoint_SetSpringDampingRatio(id, c.damping)
	case .Slider:
		b2.PrismaticJoint_EnableLimit(id, limited)
		if limited { b2.PrismaticJoint_SetLimits(id, c.limit.x, c.limit.y) }
		b2.PrismaticJoint_EnableMotor(id, on)
		b2.PrismaticJoint_SetMaxMotorForce(id, r.force)
		b2.PrismaticJoint_SetTargetMotorSpeed(id, c.motor_speed)
		b2.PrismaticJoint_EnableSpring(id, springy)
		b2.PrismaticJoint_SetSpringHertz(id, c.hertz)
		b2.PrismaticJoint_SetSpringDampingRatio(id, c.damping)
	case .Wheel:
		b2.WheelJoint_EnableLimit(id, limited)
		if limited { b2.WheelJoint_SetLimits(id, c.limit.x, c.limit.y) }
		b2.WheelJoint_EnableMotor(id, on)
		b2.WheelJoint_SetMaxMotorTorque(id, r.force)
		b2.WheelJoint_SetTargetMotorSpeed(id, turn)
		b2.WheelJoint_EnableSpring(id, true)
		b2.WheelJoint_SetSpringHertz(id, hertz)
		b2.WheelJoint_SetSpringDampingRatio(id, c.damping)
	case .Weld:
		b2.WeldJoint_SetLinearHertz(id, c.hertz)
		b2.WeldJoint_SetAngularHertz(id, c.hertz)
		b2.WeldJoint_SetLinearDampingRatio(id, c.damping)
		b2.WeldJoint_SetAngularDampingRatio(id, c.damping)
	case .Spring, .Rope:
		length := max(c.length > 0 ? c.length : r.length, 2)
		rope := c.type == .Rope
		b2.DistanceJoint_SetRestLength(id, length)
		b2.DistanceJoint_EnableLimit(id, rope)
		if rope { b2.DistanceJoint_SetLimits(id, 1, length) }
		b2.DistanceJoint_EnableSpring(id, true) // that of a rope pulls nothing: only its limit holds
		b2.DistanceJoint_SetSpringHertz(id, rope ? 0 : hertz)
		b2.DistanceJoint_SetSpringDampingRatio(id, c.damping)
	case .Ball:
	}
	// Box2D would take a slow motor for something that is still, and it would stop by itself
	LEVER :: 8
	speed := c.type == .Slider ? abs(c.motor_speed) : c.type == .Pin || c.type == .Wheel ? abs(turn) * LEVER : 0
	b2.Body_SetSleepThreshold(r.body[1], speed > 0 ? clamp(speed / 4, 0.01, STILL_2D) : STILL_2D)
	b2.Joint_WakeBodies(id)
}
