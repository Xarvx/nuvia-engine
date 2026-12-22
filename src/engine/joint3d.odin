package engine

import "core:fmt"
import ks "../kscript"

// Joint3D: ties two Mesh3D bodies together (Jolt constraints). Same properties and rules as Joint2D (joint2d.odin): the
// node's position and rotation are the anchor, `a` is the body that moves, `b` what it hangs from (empty = the world).
//   pin     hinge around the joint's y axis, so a door works as it is (tilt the joint for other hinges). limit and motor in degrees
//   ball    turns freely around the anchor in every direction (chains, hanging lamps)
//   spring  elastic link between the centres of both bodies. length / hertz / damping
//   rope    the centres may come closer but never further than `length`
//   slider  `a` slides along the joint's x axis without turning. limit = units, motor = units per second
//   weld    glues both bodies together

_keep_fmt3 :: proc() -> (string, ks.Value) { return fmt.tprint(""), nil } // the imports are only used when Jolt is built in

when !JOLT {
	joint3d_force :: proc(n: ^Node) -> f32 { return 0 }
	joint3d_active :: proc(n: ^Node) -> bool { return false }
	joint3d_angle :: proc(n: ^Node) -> f32 { return 0 }
	joint3d_offset :: proc(n: ^Node) -> f32 { return 0 }
	joint3d_stretch :: proc(n: ^Node) -> f32 { return 0 }
} else {

Joint3_Rec :: struct {
	c:      rawptr, // the Jolt constraint; nil when one of its bodies went away
	kind:   Joint_Kind,
	na, nb: ^Node,  // nb nil = the world
	a, b:   Body_ID,
	cfg:    Joint_Cfg, // see joint_cfg_key: what forces a rebuild
	motor:  f32,
	anchor: Vec3,   // spring / rope tied to the world
	apart:  bool,
	seen:   u64,
}

jp3: map[^Node]^Joint3_Rec

joint3d_trace :: proc() {
	for n, r in jp3 { ks.gc_mark_value(&n.native); if r.na != nil { ks.gc_mark_value(&r.na.native) }; if r.nb != nil { ks.gc_mark_value(&r.nb.native) } }
}

joint3d_unlink :: proc(r: ^Joint3_Rec) {
	if r.c == nil { return }
	PhysicsSystem_RemoveConstraint(p3.sys, r.c)
	Constraint_Destroy(r.c)
	r.c = nil
	if r.apart { delete_key(&p3.apart, body_pair(r.a, r.b)); r.apart = false }
	joint3d_wake(r.a)
	if r.nb != nil { joint3d_wake(r.b) }
}

// Wakes a body and everything tied to it, directly or not. Left to itself Jolt wakes a sleeping chain one link per step: it
// falls apart link by link and then jerks, with a peak of force that can snap a joint.
joint3d_wake :: proc(id: Body_ID) {
	todo := make([dynamic]Body_ID, context.temp_allocator)
	append(&todo, id)
	for i := 0; i < len(todo); i += 1 {
		BodyInterface_ActivateBody(p3.bi, todo[i])
		for _, r in jp3 {
			if r.c == nil || r.nb == nil || r.nb.body != .Dynamic { continue } // a fixed body does not pass it on
			other := r.a == todo[i] ? r.b : (r.b == todo[i] ? r.a : 0)
			if other == 0 { continue }
			known := false
			for t in todo { known |= t == other }
			if !known { append(&todo, other) }
		}
	}
}

// A constraint must never outlive its bodies.
joint3d_drop_body :: proc(id: Body_ID) { for _, r in jp3 { if r.a == id || (r.nb != nil && r.b == id) { joint3d_unlink(r) } } }

joint3d_reset :: proc() {
	for _, r in jp3 { joint3d_unlink(r); free(r) }
	clear(&jp3)
}

// Called once every body is up to date.
joint3d_sync :: proc(root: ^Node) {
	walk :: proc(n: ^Node) {
		if n.freed { return }
		if n.kind == .Joint3D && !n.joint_broken { joint3d_update(n) }
		for c in n.children { walk(c) }
	}
	walk(root)
	stale := make([dynamic]^Node, context.temp_allocator)
	for n, r in jp3 { if r.seen != p3.epoch { append(&stale, n) } }
	for n in stale { joint3d_forget(n) }
}

joint3d_forget :: proc(n: ^Node) {
	if r, ok := jp3[n]; ok { joint3d_unlink(r); free(r); delete_key(&jp3, n) }
}

joint3d_update :: proc(n: ^Node) {
	j := &n.joint
	body_of :: proc(n: ^Node) -> (Body_ID, bool) {
		if n == nil || n.freed { return 0, false }
		r, ok := p3.recs[n]
		return ok ? r.id : 0, ok && r.id != 0
	}
	na := j.a != "" ? node_get(n, j.a) : nil
	nb := j.b != "" ? node_get(n, j.b) : nil
	ia, ok_a := body_of(na)
	ib, ok_b := body_of(nb)
	if j.b == "" { ok_b = true }
	if !ok_a || !ok_b {
		if j.a == "" { joint_warn(n, "`a` is empty: set the body that moves") } else { joint_warn(n, fmt.tprintf("`%s` (\"%s\") is not a Mesh3D with a body", ok_a ? "b" : "a", ok_a ? j.b : j.a)) }
		joint3d_forget(n)
		return
	}
	if na == nb { joint_warn(n, "`a` and `b` are the same node"); return }
	n.joint_err = false

	key := joint_cfg_key(j^)
	r, found := jp3[n]
	if found && (r.c == nil || r.cfg != key || r.na != na || r.nb != nb || r.a != ia || r.b != ib) {
		joint3d_forget(n)
		found = false
	}
	if !found {
		r = new(Joint3_Rec)
		r.kind, r.na, r.nb, r.a, r.b, r.cfg = j.type, na, nb, ia, ib, key
		if !joint3d_make(r, n) { joint_warn(n, "Jolt could not create the joint"); free(r); return }
		jp3[n] = r
		joint3d_wake(r.a)
	}
	r.seen = p3.epoch
	if r.motor != j.motor_speed { joint3d_motor(r, j) }
}

// With a speed the motor turns / slides at it; without one, hertz > 0 pulls back to where the joint started.
joint3d_motor :: proc(r: ^Joint3_Rec, j: ^Joint_Cfg) {
	r.motor = j.motor_speed
	state: Motor_State = j.motor_speed != 0 ? .Velocity : (j.hertz > 0 ? .Position : .Off)
	#partial switch r.kind {
	case .Pin:
		HingeConstraint_SetTargetAngularVelocity(r.c, j.motor_speed * DEG)
		HingeConstraint_SetTargetAngle(r.c, 0)
		HingeConstraint_SetMotorState(r.c, state)
	case .Slider:
		SliderConstraint_SetTargetVelocity(r.c, j.motor_speed)
		SliderConstraint_SetTargetPosition(r.c, 0)
		SliderConstraint_SetMotorState(r.c, state)
	case: return
	}
	BodyInterface_ActivateBody(p3.bi, r.a)
}

// Jolt body 1 = `b` (the base, or the world), body 2 = `a` (the part that moves).
joint3d_make :: proc(r: ^Joint3_Rec, n: ^Node) -> bool {
	j := &n.joint
	m := node_global_matrix3(n)
	at := mat_col(m, 3)
	ax, ay := jv(vnorm(mat_col(m, 0))), jv(vnorm(mat_col(m, 1)))
	anchor := jv(at)
	r.anchor = at

	bl := PhysicsSystem_GetBodyLockInterfaceNoLock(p3.sys)
	la, lb: Body_Lock
	BodyLockInterface_LockWrite(bl, r.a, &la)
	defer BodyLockInterface_UnlockWrite(bl, &la)
	if r.nb != nil { BodyLockInterface_LockWrite(bl, r.b, &lb) }
	defer if r.nb != nil { BodyLockInterface_UnlockWrite(bl, &lb) }
	moving, base := la.body, r.nb != nil ? lb.body : Body_GetFixedToWorldBody()
	if moving == nil || base == nil { return false }
	// loose bodies are heavily damped so that balls stop rolling; what hangs from a joint should swing
	if r.na.body == .Dynamic { MotionProperties_SetAngularDamping(Body_GetMotionProperties(moving), 0.2) }
	if r.nb != nil && r.nb.body == .Dynamic { MotionProperties_SetAngularDamping(Body_GetMotionProperties(base), 0.2) }

	limited := j.limit.x < j.limit.y
	motor :: proc(m: ^Motor_Settings, j: ^Joint_Cfg) {
		if j.hertz > 0 { m.spring = {0, j.hertz, j.damping} }
		if j.motor_force > 0 { m.min_force, m.max_force, m.min_torque, m.max_torque = -j.motor_force, j.motor_force, -j.motor_force, j.motor_force }
	}
	// chains need more solver steps than loose boxes, or a heavy end stretches them
	solver_steps :: proc(s: ^Constraint_Settings) { s.velocity_steps, s.position_steps = 24, 6 }
	switch j.type {
	case .Wheel: return false
	case .Pin:
		d: Hinge_Settings
		HingeConstraintSettings_Init(&d)
		solver_steps(&d.base)
		d.space = SPACE_WORLD
		d.point1, d.point2, d.axis1, d.axis2, d.normal1, d.normal2 = anchor, anchor, ay, ay, ax, ax
		if limited { d.limit_min, d.limit_max = clamp(j.limit.x, -180, 0) * DEG, clamp(j.limit.y, 0, 180) * DEG } // Jolt: the starting angle must be allowed
		motor(&d.motor, j)
		r.c = HingeConstraint_Create(&d, base, moving)
	case .Slider:
		d: Slider_Settings
		SliderConstraintSettings_Init(&d)
		solver_steps(&d.base)
		d.space = SPACE_WORLD
		d.point1, d.point2, d.axis1, d.axis2, d.normal1, d.normal2 = anchor, anchor, ax, ax, ay, ay
		if limited { d.limit_min, d.limit_max = min(j.limit.x, 0), max(j.limit.y, 0) }
		motor(&d.motor, j)
		r.c = SliderConstraint_Create(&d, base, moving)
	case .Ball:
		d: Point_Settings
		PointConstraintSettings_Init(&d)
		solver_steps(&d.base)
		d.space, d.point1, d.point2 = SPACE_WORLD, anchor, anchor
		r.c = PointConstraint_Create(&d, base, moving)
	case .Weld:
		d: Fixed_Settings
		FixedConstraintSettings_Init(&d)
		solver_steps(&d.base)
		d.space = SPACE_WORLD
		d.point1, d.point2, d.axis_x1, d.axis_x2, d.axis_y1, d.axis_y2 = anchor, anchor, ax, ax, ay, ay
		r.c = FixedConstraint_Create(&d, base, moving)
	case .Spring, .Rope:
		pa, pb := joint3d_ends(r)
		length := max(j.length > 0 ? j.length : vlen(pa - pb), 0.01)
		d: Distance_Settings
		DistanceConstraintSettings_Init(&d)
		solver_steps(&d.base)
		d.space, d.point1, d.point2 = SPACE_WORLD, jv(pb), jv(pa)
		d.min_distance, d.max_distance = j.type == .Spring ? length : 0, length
		if j.type == .Spring { d.spring = {0, j.hertz > 0 ? j.hertz : 4, j.damping} }
		r.c = DistanceConstraint_Create(&d, base, moving)
	}
	if r.c == nil { return false }
	PhysicsSystem_AddConstraint(p3.sys, r.c)
	if !j.collide && r.nb != nil {
		p3.apart[body_pair(r.a, r.b)] = true
		r.apart = true
		BodyInterface_InvalidateContactCache(p3.bi, r.a)
	}
	joint3d_motor(r, j)
	return true
}

// Where a spring or rope is tied: the centre of `a`, and the centre of `b` or the joint itself.
joint3d_ends :: proc(r: ^Joint3_Rec) -> (a, b: Vec3) {
	a = mat_col(node_global_matrix3(r.na), 3)
	return a, r.nb != nil ? mat_col(node_global_matrix3(r.nb), 3) : r.anchor
}

joint3d_rec_of :: proc(n: ^Node) -> ^Joint3_Rec {
	if r, ok := jp3[n]; ok && r.c != nil { return r }
	return nil
}

joint3d_active :: proc(n: ^Node) -> bool { return joint3d_rec_of(n) != nil }

joint3d_angle :: proc(n: ^Node) -> f32 {
	r := joint3d_rec_of(n)
	return r != nil && r.kind == .Pin ? HingeConstraint_GetCurrentAngle(r.c) / DEG : 0
}

joint3d_offset :: proc(n: ^Node) -> f32 {
	r := joint3d_rec_of(n)
	return r != nil && r.kind == .Slider ? SliderConstraint_GetCurrentPosition(r.c) : 0
}

joint3d_stretch :: proc(n: ^Node) -> f32 {
	r := joint3d_rec_of(n)
	if r == nil || (r.kind != .Spring && r.kind != .Rope) { return 0 }
	a, b := joint3d_ends(r)
	return vlen(a - b)
}

// How hard the joint is pulling, in newtons (1 kg hanging still pulls with 9.81). Jolt gives the impulse of the last step.
joint3d_force :: proc(n: ^Node) -> f32 {
	r := joint3d_rec_of(n)
	if r == nil { return 0 }
	v: JVec3
	#partial switch r.kind {
	case .Pin: HingeConstraint_GetTotalLambdaPosition(r.c, &v)
	case .Ball: PointConstraint_GetTotalLambdaPosition(r.c, &v)
	case .Weld: FixedConstraint_GetTotalLambdaPosition(r.c, &v)
	case .Spring, .Rope: v.x = DistanceConstraint_GetTotalLambdaPosition(r.c)
	case .Slider:
		side: [2]f32
		SliderConstraint_GetTotalLambdaPosition(r.c, &side)
		v = {side.x, side.y, SliderConstraint_GetTotalLambdaPositionLimits(r.c) + SliderConstraint_GetTotalLambdaMotor(r.c)}
	}
	return vlen(fv(v)) * f32(PHYSICS_FPS)
}

// After each step: joints that pull harder than their break_force let go and emit `snapped`.
joint3d_break :: proc() {
	gone := make([dynamic]^Node, context.temp_allocator)
	for n in jp3 { if n.joint.break_force > 0 && !n.freed && joint3d_force(n) > n.joint.break_force { append(&gone, n) } }
	for n in gone { n.joint_broken = true; joint3d_forget(n) }
	for n in gone { if n.sig_finished != nil { ks.emit_signal(&g.interp, n.sig_finished) } }
}

}
