package engine

import "core:fmt"
import "core:math"
import "core:strings"
import ks "../kscript"
import b2 "vendor:box2d"

// Joint2D: ties two Physics2D bodies together (Box2D joints). The node's position (and rotation) is the anchor:
//   pin     hinge around the anchor (doors, wheels, pendulums). limit = degrees, motor = degrees per second
//   spring  elastic link between the origins of both bodies. length / hertz / damping
//   rope    the origins may come closer but never further than `length`
//   slider  `a` slides along the joint's x axis (rotate the joint to change it). limit = pixels, motor = px/s
//   weld    glues both bodies together (hertz > 0 = a bit springy)
//   wheel   like slider with a free-spinning wheel and a suspension spring; motor = degrees per second of the wheel
// `a` is the body that moves, `b` what it hangs from (empty = the world). Both are paths relative to the joint
// ("Door", "../Crate"); they must be Physics2D bodies (body = static / dynamic / kinematic, or a Walker2D).

Joint_Kind :: enum { Pin, Spring, Rope, Slider, Weld, Wheel, Ball } // Wheel: only 2D. Ball: only 3D

JOINT_NAMES := [Joint_Kind]string{.Pin = "pin", .Spring = "spring", .Rope = "rope", .Slider = "slider", .Weld = "weld", .Wheel = "wheel", .Ball = "ball"}

joint_kind_ok :: proc(n: ^Node, k: Joint_Kind) -> bool { return k != (n.kind == .Joint3D ? .Wheel : .Ball) }

Joint_Cfg :: struct {
	type:        Joint_Kind,
	a, b:        string,
	collide:     bool,
	limit:       Vec2,  // lo >= hi = no limit. pin: degrees; slider / wheel: pixels
	motor_speed: f32,   // pin / wheel: degrees per second; slider: pixels per second
	motor_force: f32,   // 0 = as strong as needed
	length:      f32,   // spring / rope; 0 = the distance when the joint is created
	hertz:       f32,   // spring stiffness; for spring/wheel 0 = 4
	damping:     f32,
	break_force: f32,   // 0 = never breaks
}

JOINT_UNLIMITED :: f32(1e8)

Joint_Rec :: struct {
	node:  ^Node,
	joint: b2.JointId,
	na, nb: ^Node,
	ba, bb: b2.BodyId, // bodies it was built on (a rebuilt body invalidates the joint)
	cfg:   Joint_Cfg,  // strings blanked, motor_speed zeroed: what forces a rebuild
	motor_on: bool,
	seen:  u64,
}

jp2: struct {
	recs:   map[^Node]^Joint_Rec,
	ground: b2.BodyId,
}

joint2d_trace :: proc() {
	for n, r in jp2.recs { ks.gc_mark_value(&n.native); if r.na != nil { ks.gc_mark_value(&r.na.native) }; if r.nb != nil { ks.gc_mark_value(&r.nb.native) } }
}

// KScript properties of Joint2D and Joint3D.
joint_get_prop :: proc(n: ^Node, name: string) -> (ks.Value, bool) {
	j := &n.joint
	is3 := n.kind == .Joint3D
	switch name {
	case "type": return JOINT_NAMES[j.type], true
	case "a": return j.a, true
	case "b": return j.b, true
	case "collide": return j.collide, true
	case "limit": return ks.Vec2(j.limit), true
	case "motor_speed": return f64(j.motor_speed), true
	case "motor_force": return f64(j.motor_force), true
	case "length": return f64(j.length), true
	case "hertz": return f64(j.hertz), true
	case "damping": return f64(j.damping), true
	case "break_force": return f64(j.break_force), true
	case "broken": return n.joint_broken, true
	case "force": return f64(is3 ? joint3d_force(n) : joint2d_force(n)), true
	case "snapped":
		if n.sig_finished == nil { n.sig_finished = ks.new_signal("snapped") }
		return n.sig_finished, true
	case "active": return is3 ? joint3d_active(n) : joint2d_active(n), true
	case "angle": return f64(is3 ? joint3d_angle(n) : joint2d_angle(n)), true
	case "offset": return f64(is3 ? joint3d_offset(n) : joint2d_offset(n)), true
	case "stretch": return f64(is3 ? joint3d_stretch(n) : joint2d_stretch(n)), true
	}
	return nil, false
}

joint_set_prop :: proc(n: ^Node, name: string, v: ks.Value) -> bool {
	j := &n.joint
	setstr :: proc(dst: ^string, v: ks.Value) -> bool {
		s, ok := v.(string)
		if !ok { return false }
		if len(dst^) > 0 { delete(dst^) }
		dst^ = strings.clone(s)
		return true
	}
	switch name {
	case "type":
		if s, ok := v.(string); ok { for nm, k in JOINT_NAMES { if nm == s && joint_kind_ok(n, k) { j.type = k; return true } } }
	case "a": return setstr(&j.a, v)
	case "b": return setstr(&j.b, v)
	case "collide": if b, ok := v.(bool); ok { j.collide = b; return true }
	case "limit": if p, ok := vec2_of(v); ok { j.limit = p; return true }
	case "motor_speed": if f, ok := ks.to_f64(v); ok { j.motor_speed = f32(f); return true }
	case "motor_force": if f, ok := ks.to_f64(v); ok && f >= 0 { j.motor_force = f32(f); return true }
	case "length": if f, ok := ks.to_f64(v); ok && f >= 0 { j.length = f32(f); return true }
	case "hertz": if f, ok := ks.to_f64(v); ok && f >= 0 { j.hertz = f32(f); return true }
	case "damping": if f, ok := ks.to_f64(v); ok && f >= 0 { j.damping = f32(f); return true }
	case "break_force": if f, ok := ks.to_f64(v); ok && f >= 0 { j.break_force = f32(f); return true }
	case "broken": if b, ok := v.(bool); ok { n.joint_broken = b; return true } // false = put it back together
	}
	return false
}

joint2d_rec_of :: proc(n: ^Node) -> ^Joint_Rec {
	if r, ok := jp2.recs[n]; ok && b2.Joint_IsValid(r.joint) { return r }
	return nil
}

joint2d_active :: proc(n: ^Node) -> bool { return joint2d_rec_of(n) != nil }

// pin: current angle (degrees) of `a` relative to `b`
joint2d_angle :: proc(n: ^Node) -> f32 {
	r := joint2d_rec_of(n)
	if r == nil { return 0 }
	#partial switch n.joint.type {
	case .Pin: return b2.RevoluteJoint_GetCurrentAngle(r.joint) / DEG
	case .Wheel:
		return wrap_angle(angle_of(b2.Body_GetRotation(r.bb)) - angle_of(b2.Body_GetRotation(r.ba))) / DEG
	}
	return 0
}

// slider / wheel: how far `a` has slid along the axis (pixels)
joint2d_offset :: proc(n: ^Node) -> f32 {
	r := joint2d_rec_of(n)
	if r == nil { return 0 }
	#partial switch n.joint.type {
	case .Slider: return b2.PrismaticJoint_GetCurrentTranslation(r.joint)
	case .Wheel:
		fa := b2.Joint_GetLocalFrameA(r.joint)
		fb := b2.Joint_GetLocalFrameB(r.joint)
		pa := b2.TransformPoint(b2.Body_GetTransform(r.ba), fa.p)
		pb := b2.TransformPoint(b2.Body_GetTransform(r.bb), fb.p)
		axis := b2.Rot_GetXAxis(b2.MulRot(b2.Body_GetRotation(r.ba), fa.q))
		return (pb.x - pa.x) * axis.x + (pb.y - pa.y) * axis.y
	}
	return 0
}

// spring / rope: current length (pixels)
joint2d_stretch :: proc(n: ^Node) -> f32 {
	r := joint2d_rec_of(n)
	if r == nil { return 0 }
	#partial switch n.joint.type {
	case .Spring, .Rope: return b2.DistanceJoint_GetCurrentLength(r.joint)
	}
	return 0
}

// How hard the joint is pulling right now (mass * px/s^2: a body of mass 1 hanging still pulls with 980).
joint2d_force :: proc(n: ^Node) -> f32 {
	r := joint2d_rec_of(n)
	return r == nil ? 0 : linalg_len(b2.Joint_GetConstraintForce(r.joint))
}

// After each step: joints that pull harder than their break_force let go and emit `snapped`.
joint2d_break :: proc() {
	gone := make([dynamic]^Node, context.temp_allocator)
	for n in jp2.recs { if n.joint.break_force > 0 && !n.freed && joint2d_force(n) > n.joint.break_force { append(&gone, n) } }
	for n in gone { n.joint_broken = true; joint2d_free(jp2.recs[n]); delete_key(&jp2.recs, n) }
	for n in gone { if n.sig_finished != nil { ks.emit_signal(&g.interp, n.sig_finished) } }
}

joint2d_ground :: proc() -> b2.BodyId {
	if !b2.Body_IsValid(jp2.ground) {
		bd := b2.DefaultBodyDef()
		bd.type = .staticBody
		jp2.ground = b2.CreateBody(p2.world, bd)
	}
	return jp2.ground
}

joint_cfg_key :: proc(c: Joint_Cfg) -> Joint_Cfg {
	k := c
	k.a, k.b, k.motor_speed, k.break_force = "", "", 0, 0
	return k
}

// body of a node, if it has one in the world
joint_body :: proc(n: ^Node) -> (b2.BodyId, bool) {
	if n == nil || n.freed { return {}, false }
	if r, ok := p2.recs[n]; ok && b2.Body_IsValid(r.body) { return r.body, true }
	return {}, false
}

// centre of a body's shape, in the body's own frame (Walker2D: the origin)
joint_center :: proc(n: ^Node) -> Vec2 {
	if n != nil && body2d_kind(n) {
		c, _ := body2d_rect(n)
		_, _, sc := gpose(n)
		return c * Vec2{sc.x, sc.y * mirror_of(n)}
	}
	return {}
}

joint_warn :: proc(n: ^Node, what: string) {
	if n.joint_err { return }
	n.joint_err = true
	fmt.eprintfln("warning: %s '%s': %s", NODE_KIND_NAMES[n.kind], n.name, what)
}

joint2d_free :: proc(r: ^Joint_Rec) {
	if b2.Joint_IsValid(r.joint) { b2.DestroyJoint(r.joint) }
	free(r)
}

// Called by p2_sync after every body is up to date.
joint2d_sync :: proc(root: ^Node) {
	for _, r in jp2.recs { r.seen = 0 }
	joint2d_walk(root)
	stale := make([dynamic]^Node, context.temp_allocator)
	for n, r in jp2.recs { if r.seen != p2.epoch { append(&stale, n) } }
	for n in stale { joint2d_free(jp2.recs[n]); delete_key(&jp2.recs, n) }
}

joint2d_walk :: proc(n: ^Node) {
	if n.freed { return }
	if n.kind == .Joint2D { joint2d_update(n) }
	for c in n.children { joint2d_walk(c) }
}

joint2d_update :: proc(n: ^Node) {
	if n.joint_broken { return } // its record is dropped as stale
	j := &n.joint
	na := j.a != "" ? node_get(n, j.a) : nil
	nb := j.b != "" ? node_get(n, j.b) : nil
	ba, ok_a := joint_body(na)
	bb: b2.BodyId
	ok_b := true
	if nb != nil || j.b != "" { bb, ok_b = joint_body(nb) }
	if !ok_a || !ok_b {
		if j.a == "" { joint_warn(n, "`a` is empty: set the body that moves") } else if !ok_a { joint_warn(n, fmt.tprintf("`a` (\"%s\") is not a Physics2D body", j.a)) } else { joint_warn(n, fmt.tprintf("`b` (\"%s\") is not a Physics2D body", j.b)) }
		if r, found := jp2.recs[n]; found { joint2d_free(r); delete_key(&jp2.recs, n) }
		return
	}
	if na == nb { joint_warn(n, "`a` and `b` are the same node"); return }
	n.joint_err = false
	if j.b == "" { nb = nil }

	key := joint_cfg_key(j^)
	r, found := jp2.recs[n]
	if found && (!b2.Joint_IsValid(r.joint) || r.cfg != key || r.na != na || r.nb != nb || r.ba != ba || (nb != nil && r.bb != bb)) {
		joint2d_free(r); delete_key(&jp2.recs, n); found = false
	}
	if !found {
		r = new(Joint_Rec)
		r.node, r.na, r.nb, r.ba, r.bb, r.cfg = n, na, nb, ba, bb, key
		if !joint2d_make(r, n, ba, bb, nb == nil) { free(r); return }
		jp2.recs[n] = r
	}
	r.seen = p2.epoch
	joint2d_motor(r, n)
}

joint2d_motor :: proc(r: ^Joint_Rec, n: ^Node) {
	j := &n.joint
	on := j.motor_speed != 0
	#partial switch j.type {
	case .Pin:
		if on != r.motor_on { b2.RevoluteJoint_EnableMotor(r.joint, on) }
		b2.RevoluteJoint_SetTargetMotorSpeed(r.joint, j.motor_speed * DEG)
	case .Slider:
		if on != r.motor_on { b2.PrismaticJoint_EnableMotor(r.joint, on) }
		b2.PrismaticJoint_SetTargetMotorSpeed(r.joint, j.motor_speed)
	case .Wheel:
		if on != r.motor_on { b2.WheelJoint_EnableMotor(r.joint, on) }
		b2.WheelJoint_SetTargetMotorSpeed(r.joint, j.motor_speed * DEG)
	}
	if on && !r.motor_on { b2.Joint_WakeBodies(r.joint) }
	r.motor_on = on
}

// Box2D body A = `b` (the base, or the ground), body B = `a` (the part that moves).
joint2d_make :: proc(r: ^Joint_Rec, n: ^Node, a_body, b_body: b2.BodyId, world_base: bool) -> bool {
	j := &n.joint
	moving := a_body
	base := world_base ? joint2d_ground() : b_body
	anchor_pos, anchor_rot, _ := gpose(n)
	anchor := b2.Transform{p = anchor_pos, q = rot_of(anchor_rot)}
	t_base, t_move := b2.Body_GetTransform(base), b2.Body_GetTransform(moving)

	setup :: proc(d: ^b2.JointDef, base, moving: b2.BodyId, fa, fb: b2.Transform, collide: bool, n: ^Node) {
		d.bodyIdA, d.bodyIdB = base, moving
		d.localFrameA, d.localFrameB = fa, fb
		d.collideConnected = collide
		d.userData = rawptr(n)
		d.drawScale = 1
	}
	fa := b2.InvMulTransforms(t_base, anchor)
	fb := b2.InvMulTransforms(t_move, anchor)
	force := j.motor_force > 0 ? j.motor_force : JOINT_UNLIMITED
	limited := j.limit.x < j.limit.y
	hertz := j.hertz
	damping := j.damping

	switch j.type {
	case .Ball: return false
	case .Pin:
		d := b2.DefaultRevoluteJointDef()
		setup(&d.base, base, moving, fa, fb, j.collide, n)
		if limited { d.enableLimit, d.lowerAngle, d.upperAngle = true, clamp(j.limit.x * DEG, -3.1, 3.1), clamp(j.limit.y * DEG, -3.1, 3.1) }
		d.enableMotor, d.maxMotorTorque = true, force
		d.enableSpring, d.hertz, d.dampingRatio = hertz > 0, hertz, damping
		r.joint = b2.CreateRevoluteJoint(p2.world, d)
	case .Slider:
		d := b2.DefaultPrismaticJointDef()
		setup(&d.base, base, moving, fa, fb, j.collide, n)
		if limited { d.enableLimit, d.lowerTranslation, d.upperTranslation = true, j.limit.x, j.limit.y }
		d.enableMotor, d.maxMotorForce = true, force
		d.enableSpring, d.hertz, d.dampingRatio = hertz > 0, hertz, damping
		r.joint = b2.CreatePrismaticJoint(p2.world, d)
	case .Wheel:
		d := b2.DefaultWheelJointDef()
		setup(&d.base, base, moving, fa, fb, j.collide, n)
		if limited { d.enableLimit, d.lowerTranslation, d.upperTranslation = true, j.limit.x, j.limit.y }
		d.enableMotor, d.maxMotorTorque = true, force
		d.enableSpring, d.hertz, d.dampingRatio = true, hertz > 0 ? hertz : 4, damping
		r.joint = b2.CreateWheelJoint(p2.world, d)
	case .Weld:
		d := b2.DefaultWeldJointDef()
		setup(&d.base, base, moving, fa, fb, j.collide, n)
		d.linearHertz, d.angularHertz = hertz, hertz
		d.linearDampingRatio, d.angularDampingRatio = damping, damping
		r.joint = b2.CreateWeldJoint(p2.world, d)
	case .Spring, .Rope:
		// anchors: the centre of each body (the joint's own position stands in for the world)
		oa, ob := world_base ? Vec2{} : joint_center(r.nb), joint_center(r.na)
		pa := world_base ? anchor_pos : b2.Body_GetWorldPoint(base, oa)
		pb := b2.Body_GetWorldPoint(moving, ob)
		la := world_base ? anchor_pos : oa
		d := b2.DefaultDistanceJointDef()
		setup(&d.base, base, moving, {p = la, q = b2.MakeRot(0)}, {p = ob, q = b2.MakeRot(0)}, j.collide, n)
		length := j.length
		if length <= 0 { length = math.sqrt((pb.x - pa.x) * (pb.x - pa.x) + (pb.y - pa.y) * (pb.y - pa.y)) }
		length = max(length, 2)
		d.length = length
		d.enableSpring = true
		if j.type == .Spring {
			d.hertz, d.dampingRatio = hertz > 0 ? hertz : 4, damping
		} else {
			d.hertz = 0 // no spring force: the limit alone holds the rope
			d.enableLimit, d.minLength, d.maxLength = true, 1, length
		}
		r.joint = b2.CreateDistanceJoint(p2.world, d)
	}
	if !b2.Joint_IsValid(r.joint) { joint_warn(n, "Box2D could not create the joint"); return false }
	// the motor starts disabled: joint2d_motor turns it on when motor_speed != 0
	#partial switch j.type {
	case .Pin: b2.RevoluteJoint_EnableMotor(r.joint, false)
	case .Slider: b2.PrismaticJoint_EnableMotor(r.joint, false)
	case .Wheel: b2.WheelJoint_EnableMotor(r.joint, false)
	}
	return true
}
