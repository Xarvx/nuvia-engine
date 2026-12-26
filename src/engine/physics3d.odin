package engine

import "base:runtime"
import "core:fmt"
import "core:math"
import "core:sync"
import ks "../kscript"

// Physics3D: rigid bodies and a walking character on top of Jolt (jolt.odin). The friendly part is that there are no
// separate "body" and "shape" nodes: a Mesh3D whose `body` is "static", "dynamic" or "kinematic" simply *is* that body,
// with the collision shape taken from its own shape and size. A Walker3D is a capsule you steer by setting `velocity`.
// Bodies are created lazily and synced every fixed step (see physics3d_step).

@(private) _keep_math :: math.PI // imports are only used when Jolt is built in
@(private) _keep_ks :: ks.Value
@(private) _keep_fmt :: fmt.Info

@(private) _keep_rt :: runtime.Context
@(private) _keep_sync :: sync.Mutex

Body_Mode :: enum { None, Static, Dynamic, Kinematic }
BODY_NAMES := [Body_Mode]string{.None = "none", .Static = "static", .Dynamic = "dynamic", .Kinematic = "kinematic"}

PHYSICS3D_AVAILABLE :: JOLT

when !JOLT {
	physics3d_step :: proc(dt: f32) {}
	physics3d_reset :: proc() {}
	physics3d_push :: proc(n: ^Node, v: Vec3) {}
	physics3d_get_velocity :: proc(n: ^Node) -> Vec3 { return n.vel3 }
	physics3d_get_spin :: proc(n: ^Node) -> Vec3 { return n.spin0 }
	physics3d_set_spin :: proc(n: ^Node, v: Vec3) { n.spin0 = v }
	physics3d_set_velocity :: proc(n: ^Node, v: Vec3) { n.vel3 = v }
	physics3d_raycast :: proc(from, to: Vec3, mask := ALL_LAYERS) -> (pos, normal: Vec3, node: ^Node, ok: bool) { return }
	physics3d_gravity :: proc() -> Vec3 { return {0, -9.81, 0} }
	physics3d_trace :: proc() {}
	physics3d_contacts :: proc() {}
	physics3d_set_gravity :: proc(v: Vec3) {}
} else {

LAYER_STATIC :: 0
LAYER_MOVING :: 1

Rec :: struct {
	node:   ^Node,
	id:     Body_ID,
	char:   rawptr, // CharacterVirtual (Walker3D)
	shape:  rawptr,
	mode:   Body_Mode,
	sig:    [8]f32,  // what the body was built from: shape, size, mass, friction, bounce, gravity... (rebuild when it changes)
	pos:    Vec3,    // last position/rotation we wrote into the node: a difference means the script moved it
	rot:    Vec3,
	seen:   u64,
	layer, mask: u32, // as last seen by Jolt (contacts are filtered live, but cached ones must be dropped when these change)
	carry:  Vec3,     // Walker3D: speed of the platform it stands on, or jumped from
	filter: rawptr,   // Walker3D: body filter that reads `mask`
}

P3 :: struct {
	sys, bi, temp, jobs: rawptr,
	recs:    map[^Node]^Rec,
	by_body: map[Body_ID]^Node,
	epoch:   u64,
	ready, failed: bool,
	gravity: Vec3,
	events_lock: sync.Mutex, // Jolt calls back from several threads
	apart:   map[[2]Body_ID]bool, // bodies tied by a joint with collide = false
	ray_mask: u32,
	ray_filter: rawptr,
	events:  [dynamic][3]u32, // [kind (0 added, 1 removed), body1, body2] queued by Jolt callbacks, emitted after the step
}
p3 := P3{gravity = {0, -9.81, 0}}

// The GC must not free a node the physics world still points at (removed on the next step).
physics3d_trace :: proc() { for n in p3.recs { ks.gc_mark_value(&n.native) }; joint3d_trace() }

p3_init :: proc() -> bool {
	if p3.ready { return true }
	if p3.failed { return false }
	RegisterDefaultAllocator()
	CreateFactory()
	RegisterTypes()
	p3.temp = TempAllocator_CreateDefault()
	jc := Job_System_Config{max_jobs = 1024, max_barriers = 8, num_threads = 1}
	p3.jobs = JobSystemThreadPool_Create(&jc)
	pair := ObjectLayerPairFilterTable_Create(2)
	ObjectLayerPairFilterTable_EnableCollision(pair, LAYER_STATIC, LAYER_MOVING)
	ObjectLayerPairFilterTable_EnableCollision(pair, LAYER_MOVING, LAYER_STATIC)
	ObjectLayerPairFilterTable_EnableCollision(pair, LAYER_MOVING, LAYER_MOVING)
	bpi := BroadPhaseLayerInterfaceTable_Create(2, 2)
	BroadPhaseLayerInterfaceTable_MapObjectToBroadPhaseLayer(bpi, LAYER_STATIC, 0)
	BroadPhaseLayerInterfaceTable_MapObjectToBroadPhaseLayer(bpi, LAYER_MOVING, 1)
	ovb := ObjectVsBroadPhaseLayerFilterTable_Create(bpi, 2, pair, 2)
	s := Physics_System_Settings{max_bodies = 4096, num_body_mutexes = 0, max_body_pairs = 16384, max_contact_constraints = 8192,
		broad_phase_layer_interface = bpi, object_layer_pair_filter = pair, object_vs_broad_phase_layer_filter = ovb}
	p3.sys = PhysicsSystem_Create(&s)
	if p3.sys == nil { p3.failed = true; return false }
	p3.bi = PhysicsSystem_GetBodyInterface(p3.sys)
	p3.gravity = {0, -9.81, 0}
	g := JVec3{0, -9.81, 0}
	PhysicsSystem_SetGravity(p3.sys, &g)
	contact_procs = {validate = rawptr(on_contact_validate), added = rawptr(on_contact_added), removed = rawptr(on_contact_removed)}
	ContactListener_SetProcs(&contact_procs)
	PhysicsSystem_SetContactListener(p3.sys, ContactListener_Create(nil))
	filter_procs = {should_collide = rawptr(on_filter)}
	BodyFilter_SetProcs(&filter_procs)
	p3.ray_filter = BodyFilter_Create(&p3.ray_mask)
	p3.ready = true
	return true
}

filter_procs: Body_Filter_Procs // must outlive the filters, like contact_procs

// Raycasts and walkers: is this body on one of the wanted layers? `user` points at the mask.
on_filter :: proc "c" (user: rawptr, body: Body_ID) -> bool {
	context = runtime.default_context()
	n, ok := p3.by_body[body]
	return !ok || (n.layer & (cast(^u32)user)^) != 0
}

body_pair :: proc(a, b: Body_ID) -> [2]Body_ID { return a < b ? {a, b} : {b, a} }

// Same rule as in 2D: two bodies collide when each one's mask holds the other's layer.
on_contact_validate :: proc "c" (user: rawptr, b1, b2: rawptr, offset: ^JVec3, result: rawptr) -> i32 {
	context = runtime.default_context()
	ia, ib := Body_GetID(b1), Body_GetID(b2)
	if body_pair(ia, ib) in p3.apart { return Validate_Reject_All }
	a, ha := p3.by_body[ia]
	b, hb := p3.by_body[ib]
	if ha && hb && ((a.layer & b.mask) == 0 || (b.layer & a.mask) == 0) { return Validate_Reject_All }
	return Validate_Accept_All
}

contact_procs: Contact_Procs // must outlive the listener: JoltC keeps the pointer

on_contact_added :: proc "c" (user: rawptr, b1, b2: rawptr, manifold: rawptr, settings: rawptr) {
	context = runtime.default_context()
	sync.guard(&p3.events_lock)
	append(&p3.events, [3]u32{0, u32(Body_GetID(b1)), u32(Body_GetID(b2))})
}

on_contact_removed :: proc "c" (user: rawptr, pair: ^Sub_Shape_Pair) {
	context = runtime.default_context()
	sync.guard(&p3.events_lock)
	append(&p3.events, [3]u32{1, u32(pair.body1), u32(pair.body2)})
}

// Turns the queued Jolt contacts into `touched` / `untouched` signals (a pair of bodies = one event per node).
physics3d_contacts :: proc() {
	evs := p3.events
	p3.events = {}
	defer delete(evs)
	for e in evs {
		a, ha := p3.by_body[e[1]]
		b, hb := p3.by_body[e[2]]
		if !ha || !hb || a.freed || b.freed { continue }
		emit_touch(a, b, e[0] == 0)
		emit_touch(b, a, e[0] == 0)
	}
}

emit_touch :: proc(n, other: ^Node, added: bool) {
	if n.sig_entered == nil { return }
	ks.emit_signal(&g.interp, added ? n.sig_entered : n.sig_exited, node_value(other))
}

jv :: proc(v: Vec3) -> JVec3 { return {v.x, v.y, v.z} }
fv :: proc(v: JVec3) -> Vec3 { return {v.x, v.y, v.z} }

// Rotation matrix (columns x, y, z) -> quaternion.
quat_from_basis :: proc(x, y, z: Vec3) -> JQuat {
	tr := x.x + y.y + z.z
	q: JQuat
	if tr > 0 {
		s := math.sqrt(tr + 1) * 2
		q = {(y.z - z.y) / s, (z.x - x.z) / s, (x.y - y.x) / s, 0.25 * s}
	} else if x.x > y.y && x.x > z.z {
		s := math.sqrt(1 + x.x - y.y - z.z) * 2
		q = {0.25 * s, (y.x + x.y) / s, (z.x + x.z) / s, (y.z - z.y) / s}
	} else if y.y > z.z {
		s := math.sqrt(1 + y.y - x.x - z.z) * 2
		q = {(y.x + x.y) / s, 0.25 * s, (z.y + y.z) / s, (z.x - x.z) / s}
	} else {
		s := math.sqrt(1 + z.z - x.x - y.y) * 2
		q = {(z.x + x.z) / s, (z.y + y.z) / s, 0.25 * s, (x.y - y.x) / s}
	}
	l := math.sqrt(q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w)
	if l > 0 { q = {q.x / l, q.y / l, q.z / l, q.w / l} }
	return q
}

quat_to_basis :: proc(q: JQuat) -> (x, y, z: Vec3) {
	xx, yy, zz := q.x * q.x, q.y * q.y, q.z * q.z
	xy, xz, yz := q.x * q.y, q.x * q.z, q.y * q.z
	wx, wy, wz := q.w * q.x, q.w * q.y, q.w * q.z
	x = {1 - 2 * (yy + zz), 2 * (xy + wz), 2 * (xz - wy)}
	y = {2 * (xy - wz), 1 - 2 * (xx + zz), 2 * (yz + wx)}
	z = {2 * (xz + wy), 2 * (yz - wx), 1 - 2 * (xx + yy)}
	return
}

// World-space transform of a node, without its scale.
world_pose :: proc(n: ^Node) -> (pos: Vec3, q: JQuat) {
	m := node_global_matrix3(n)
	return mat_col(m, 3), quat_from_basis(vnorm(mat_col(m, 0)), vnorm(mat_col(m, 1)), vnorm(mat_col(m, 2)))
}

// Writes a world position/rotation into the node's local transform (parents are assumed unrotated-and-unscaled or at least
// affine; a rotated parent gets the rotation re-expressed relative to it).
set_world_pose :: proc(n: ^Node, pos: Vec3, q: JQuat) {
	bx, by, bz := quat_to_basis(q)
	if pm, held := node_parent_matrix3(n); held {
		inv := linalg_inverse(pm)
		n.pos3 = {inv[0, 0] * pos.x + inv[0, 1] * pos.y + inv[0, 2] * pos.z + inv[0, 3], inv[1, 0] * pos.x + inv[1, 1] * pos.y + inv[1, 2] * pos.z + inv[1, 3], inv[2, 0] * pos.x + inv[2, 1] * pos.y + inv[2, 2] * pos.z + inv[2, 3]}
		rot := proc(m: Mat4, v: Vec3) -> Vec3 { return {m[0, 0] * v.x + m[0, 1] * v.y + m[0, 2] * v.z, m[1, 0] * v.x + m[1, 1] * v.y + m[1, 2] * v.z, m[2, 0] * v.x + m[2, 1] * v.y + m[2, 2] * v.z} }
		n.rot3 = euler_from_basis(vnorm(rot(inv, bx)), vnorm(rot(inv, by)), vnorm(rot(inv, bz)))
	} else {
		n.pos3 = pos
		n.rot3 = euler_from_basis(bx, by, bz)
	}
}

// Collision shape of a Mesh3D, with its centre at the node origin. Returns the shape and a y offset it was built with.
make_shape :: proc(n: ^Node) -> rawptr {
	s := Vec3{abs(n.size3.x * n.scale3.x), abs(n.size3.y * n.scale3.y), abs(n.size3.z * n.scale3.z)}
	if n.model != nil { if shape := model_shape(n); shape != nil { return shape } }
	s = {max(s.x, 0.02), max(s.y, 0.02), max(s.z, 0.02)}
	switch n.shape {
	case .Box:
		h := jv(s * 0.5)
		return BoxShape_Create(&h, min(0.05, min(h.x, min(h.y, h.z)) * 0.5))
	case .Sphere:
		return SphereShape_Create(max(s.x, max(s.y, s.z)) * 0.5)
	case .Plane:
		// a thin slab hanging below the visible surface, so things cannot tunnel through it
		thick := max(n.body == .Static ? f32(1) : f32(0.1), 0.1)
		h := JVec3{s.x * 0.5, thick * 0.5, s.z * 0.5}
		box := BoxShape_Create(&h, min(0.02, h.y * 0.5))
		off := JVec3{0, -thick * 0.5, 0}
		q := JQuat{0, 0, 0, 1}
		return RotatedTranslatedShape_Create(&off, &q, box)
	case .Cylinder, .Cone:
		r := max(s.x, s.z) * 0.5
		return CylinderShape_Create(max(s.y * 0.5, 0.02), max(r, 0.02))
	}
	return nil
}

// Things that stay put or are moved by hand collide with every triangle of the model. Dynamic ones use the tightest shape
// without dents around it: bodies made of loose triangles cannot be simulated reliably.
model_shape :: proc(n: ^Node) -> rawptr {
	m := n.model
	k := n.size3 * n.scale3
	pts := make([]JVec3, len(m.pos))
	defer delete(pts)
	for p, i in m.pos { pts[i] = jv(p * k) }
	settings, shape: rawptr
	if n.body == .Dynamic {
		size := (m.hi - m.lo) * k
		settings = ConvexHullShapeSettings_Create(raw_data(pts), u32(len(pts)), min(0.02, min(abs(size.x), min(abs(size.y), abs(size.z))) * 0.1))
		shape = ConvexHullShapeSettings_CreateShape(settings)
	} else {
		tris := make([]Indexed_Triangle, len(m.idx) / 3)
		defer delete(tris)
		mirrored := k.x * k.y * k.z < 0
		for &t, i in tris {
			t.i = {m.idx[i * 3], m.idx[i * 3 + 1], m.idx[i * 3 + 2]}
			if mirrored { t.i = t.i.xzy }
		}
		settings = MeshShapeSettings_Create2(raw_data(pts), u32(len(pts)), raw_data(tris), u32(len(tris)))
		MeshShapeSettings_Sanitize(settings)
		shape = MeshShapeSettings_CreateShape(settings)
	}
	ShapeSettings_Destroy(settings)
	if shape == nil { fmt.eprintfln("note: %s: the model %s has no usable collision shape, using a plain one", n.name, m.path) }
	return shape
}

body_sig :: proc(n: ^Node) -> [8]f32 {
	return {f32(n.shape) + (n.lock_rotation ? 100 : 0) + (n.model != nil ? f32(n.model.id) * 1000 : 0), n.size3.x * n.scale3.x, n.size3.y * n.scale3.y, n.size3.z * n.scale3.z, n.mass, n.friction, n.bounce, n.gravity_scale}
}

rec_free :: proc(r: ^Rec) {
	if r.filter != nil { BodyFilter_Destroy(r.filter) }
	if r.id != 0 { joint3d_drop_body(r.id); BodyInterface_RemoveAndDestroyBody(p3.bi, r.id); delete_key(&p3.by_body, r.id) }
	if r.char != nil { CharacterBase_Destroy(r.char) }
	if r.shape != nil { Shape_Destroy(r.shape) }
	free(r)
}

make_body :: proc(r: ^Rec, n: ^Node) {
	pos, q := world_pose(n)
	r.shape = make_shape(n)
	if r.shape == nil { return }
	jp := jv(pos)
	motion := Motion_Type.Static
	layer: u32 = LAYER_STATIC
	switch n.body {
	case .Dynamic: motion, layer = .Dynamic, LAYER_MOVING
	case .Kinematic: motion, layer = .Kinematic, LAYER_MOVING
	case .Static, .None:
	}
	bcs := BodyCreationSettings_Create3(r.shape, &jp, &q, motion, layer)
	BodyCreationSettings_SetFriction(bcs, n.friction)
	BodyCreationSettings_SetRestitution(bcs, n.bounce)
	BodyCreationSettings_SetGravityFactor(bcs, n.gravity_scale)
	BodyCreationSettings_SetLinearDamping(bcs, 0.2)
	BodyCreationSettings_SetAngularDamping(bcs, 3.0) // balls come to rest instead of rolling forever
	if n.body == .Dynamic {
		mp: Mass_Properties
		mp.mass = max(n.mass, 0.001)
		BodyCreationSettings_SetOverrideMassProperties(bcs, .Calculate_Inertia)
		BodyCreationSettings_SetMassPropertiesOverride(bcs, &mp)
		if n.lock_rotation { BodyCreationSettings_SetAllowedDOFs(bcs, 0b111) } // the three translations
	}
	if n.body == .Kinematic && n.model != nil { // a triangle mesh has no volume to get a mass from
		mp := Mass_Properties{mass = 1}
		for i in 0 ..< 4 { mp.inertia[i * 5] = 1 }
		BodyCreationSettings_SetOverrideMassProperties(bcs, .Mass_And_Inertia_Provided)
		BodyCreationSettings_SetMassPropertiesOverride(bcs, &mp)
	}
	r.id = BodyInterface_CreateAndAddBody(p3.bi, bcs, .Activate)
	BodyCreationSettings_Destroy(bcs)
	p3.by_body[r.id] = n
	r.mode, r.sig = n.body, body_sig(n)
	r.pos, r.rot = n.pos3, n.rot3
	r.layer, r.mask = n.layer, n.mask
	if n.body == .Dynamic { // speed it was given before it had a body (or had before it was rebuilt)
		v, w := jv(n.vel3), jv(n.spin0 * DEG)
		if n.vel3 != {} { BodyInterface_SetLinearVelocity(p3.bi, r.id, &v) }
		if n.spin0 != {} { BodyInterface_SetAngularVelocity(p3.bi, r.id, &w) }
	}
	n.vel3, n.spin0 = {}, {}
}

walker_sig :: proc(n: ^Node) -> [8]f32 { return {n.radius, n.height, n.max_slope, 0, 0, 0, 0, 0} }

make_walker :: proc(r: ^Rec, n: ^Node) {
	pos, q := world_pose(n)
	radius, height := max(n.radius, 0.05), max(n.height, n.radius * 2 + 0.05)
	half := (height - 2 * radius) * 0.5
	cap := CapsuleShape_Create(max(half, 0.01), radius)
	off := JVec3{0, height * 0.5, 0} // the node origin is at the feet
	iq := JQuat{0, 0, 0, 1}
	r.shape = RotatedTranslatedShape_Create(&off, &iq, cap)
	st: Character_Virtual_Settings
	CharacterVirtualSettings_Init(&st)
	st.base.shape = r.shape
	st.base.up = {0, 1, 0}
	st.base.max_slope_angle = max(n.max_slope, 1) * DEG
	st.mass = 0 // mass > 0 makes Jolt add the weight of the character (M*g) as an impulse on whatever it stands on: it flung light crates around
	st.max_strength = 100 // pushes bodies it walks into; with mass 0 it adds no weight on what it stands on, and Jolt drops downward pushes
	jp := jv(pos)
	r.char = CharacterVirtual_Create(&st, &jp, &q, 0, p3.sys)
	r.sig = walker_sig(n)
	r.filter = BodyFilter_Create(&r.mask)
	r.pos, r.rot = n.pos3, n.rot3
}

sync_node :: proc(n: ^Node) {
	if n.freed { return }
	is_body := n.kind == .Mesh3D && n.body != .None
	if is_body || n.kind == .Walker3D {
		r, found := p3.recs[n]
		if found && ((is_body && (r.mode != n.body || r.sig != body_sig(n))) || (!is_body && r.sig != walker_sig(n))) {
			if is_body && r.mode == .Dynamic && n.body == .Dynamic { n.vel3, n.spin0 = physics3d_get_velocity(n), physics3d_get_spin(n) }
			rec_free(r)
			delete_key(&p3.recs, n)
			found = false
		}
		if !found {
			r = new(Rec)
			r.node = n
			if is_body { make_body(r, n) } else { make_walker(r, n) }
			if r.id == 0 && r.char == nil { free(r); r = nil } else { p3.recs[n] = r }
		}
		if r != nil {
			r.seen = p3.epoch
			if r.layer != n.layer || r.mask != n.mask {
				r.layer, r.mask = n.layer, n.mask
				if r.id != 0 { BodyInterface_InvalidateContactCache(p3.bi, r.id); BodyInterface_ActivateBody(p3.bi, r.id) }
			}
			if n.kind == .Walker3D { sync_walker(r, n) } else { sync_body_in(r, n) }
		}
	}
	for c in n.children { sync_node(c) }
}

// script -> physics: kinematic bodies follow their node; moving a dynamic body from a script teleports it.
sync_body_in :: proc(r: ^Rec, n: ^Node) {
	moved := n.pos3 != r.pos || n.rot3 != r.rot
	if n.body == .Static {
		if moved { // moving a static body (a lift, a door) just re-places it
			pos, q := world_pose(n); jp := jv(pos)
			BodyInterface_SetPositionAndRotation(p3.bi, r.id, &jp, &q, .Dont_Activate)
			r.pos, r.rot = n.pos3, n.rot3
		}
		return
	}
	if n.body == .Kinematic {
		pos, q := world_pose(n); jp := jv(pos)
		BodyInterface_MoveKinematic(p3.bi, r.id, &jp, &q, 1.0 / f32(PHYSICS_FPS))
	} else if moved {
		pos, q := world_pose(n); jp := jv(pos)
		BodyInterface_SetPositionAndRotation(p3.bi, r.id, &jp, &q, .Activate)
		z := JVec3{}
		BodyInterface_SetLinearVelocity(p3.bi, r.id, &z)
		BodyInterface_SetAngularVelocity(p3.bi, r.id, &z)
	}
	r.pos, r.rot = n.pos3, n.rot3
}

sync_walker :: proc(r: ^Rec, n: ^Node) {
	if n.pos3 != r.pos { // teleported by a script
		pos, _ := world_pose(n); jp := jv(pos)
		CharacterVirtual_SetPosition(r.char, &jp)
		n.vel3.y = 0
	}
}

// Kinematic bodies take along whoever stands on them, turns included. In the air it keeps the speed it left with, so that a
// jump on a moving platform lands on the platform.
walker_carry :: proc(r: ^Rec, n: ^Node, on_floor: bool) -> Vec3 {
	if !on_floor { return {r.carry.x, 0, r.carry.z} }
	floor_cos := math.cos(max(n.max_slope, 1) * DEG)
	for i in 0 ..< CharacterVirtual_GetNumActiveContacts(r.char) {
		c: Character_Contact
		CharacterVirtual_GetActiveContact(r.char, i, &c)
		if c.was_discarded || c.is_sensor || c.contact_normal.y < floor_cos { continue }
		b, ok := p3.by_body[c.body]
		if !ok || b.freed || b.body != .Kinematic { continue }
		v, w, o: JVec3
		q: JQuat
		BodyInterface_GetLinearVelocity(p3.bi, c.body, &v)
		BodyInterface_GetAngularVelocity(p3.bi, c.body, &w)
		BodyInterface_GetPositionAndRotation(p3.bi, c.body, &o, &q)
		at: JVec3
		CharacterVirtual_GetPosition(r.char, &at)
		got := fv(v) + vcross(fv(w), fv(at) - fv(o))
		if vlen(got) > 40 { return {} } // that was not a ride: a script put the platform somewhere else
		if n.vel3.y > 0 { got.y = max(got.y, 0) } // jumping off something that goes down is still a jump
		return got
	}
	return {}
}

walker_step :: proc(r: ^Rec, n: ^Node, dt: f32) {
	on_floor := CharacterBase_GetGroundState(r.char) == 0
	if on_floor && n.vel3.y < 0 { n.vel3.y = 0 }
	if !on_floor { n.vel3.y -= max(n.gravity, 0) * dt }
	r.carry = walker_carry(r, n, on_floor)
	jvel := jv(n.vel3 + r.carry)
	CharacterVirtual_SetLinearVelocity(r.char, &jvel)
	up := Extended_Update_Settings{
		stick_to_floor_step_down = {0, -0.5, 0},
		walk_stairs_step_up = {0, 0.4, 0},
		walk_stairs_min_step_forward = 0.02,
		walk_stairs_step_forward_test = 0.15,
		walk_stairs_cos_angle_forward_contact = math.cos(f32(75) * DEG),
		walk_stairs_step_down_extra = {},
	}
	CharacterVirtual_ExtendedUpdate(r.char, dt, &up, LAYER_MOVING, p3.sys, r.filter, nil, p3.temp)
	got: JVec3
	CharacterVirtual_GetLinearVelocity(r.char, &got)
	if on_floor || CharacterBase_GetGroundState(r.char) == 0 { n.on_floor = true } else { n.on_floor = false }
	if up_now := got.y - r.carry.y; n.vel3.y > 0 && up_now < n.vel3.y * 0.5 { n.vel3.y = up_now } // bumped a ceiling
	walker_contacts(r, n)
	cp: JVec3
	CharacterVirtual_GetPosition(r.char, &cp)
	keep := n.rot3 // the yaw stays whatever the script set
	set_world_pose(n, fv(cp), {0, 0, 0, 1})
	n.rot3 = keep
	r.pos = n.pos3
}

// What the walker touches: on_wall / on_ceiling (same rules as Walker2D) and the list behind touched / untouched.
walker_contacts :: proc(r: ^Rec, n: ^Node) {
	n.on_wall, n.on_ceiling = false, false
	floor_cos := math.cos(max(n.max_slope, 1) * DEG)
	clear(&n.touching)
	for i in 0 ..< CharacterVirtual_GetNumActiveContacts(r.char) {
		c: Character_Contact
		CharacterVirtual_GetActiveContact(r.char, i, &c)
		if c.was_discarded || c.is_sensor || c.distance > 0.04 { continue }
		ny := c.contact_normal.y
		if ny < -0.7 { n.on_ceiling = true } else if ny < floor_cos { n.on_wall = true }
		if b, ok := p3.by_body[c.body]; ok && !zone_has(n.touching, b) { append(&n.touching, b) }
	}
}

// One fixed step: create/sync bodies, advance Jolt, copy dynamic transforms back into the nodes.
physics3d_step :: proc(dt: f32) {
	root := g.root
	if root == nil || g.edit_mode { return }
	if !p3.ready && !scene_has_bodies(root) { return }
	if !p3_init() { return }
	p3.epoch += 1
	sync_node(root)
	// drop bodies whose node left the scene or was freed
	stale := make([dynamic]^Node, context.temp_allocator)
	for n, r in p3.recs { if r.seen != p3.epoch { append(&stale, n) } }
	for n in stale { rec_free(p3.recs[n]); delete_key(&p3.recs, n) }
	joint3d_sync(root)
	for n, r in p3.recs { if n.kind == .Walker3D { walker_step(r, n, dt) } }
	PhysicsSystem_Update(p3.sys, dt, 1, p3.temp, p3.jobs)
	physics3d_contacts()
	for n, r in p3.recs {
		if n.kind != .Mesh3D || n.body != .Dynamic || r.id == 0 { continue }
		jp: JVec3
		q: JQuat
		BodyInterface_GetPositionAndRotation(p3.bi, r.id, &jp, &q)
		set_world_pose(n, fv(jp), q)
		r.pos, r.rot = n.pos3, n.rot3
	}
	walkers := make([dynamic]^Node, context.temp_allocator) // signals last: scripts may do anything
	for n in p3.recs { if n.kind == .Walker3D { append(&walkers, n) } }
	for n in walkers { walker_touches(n) }
	joint3d_break()
}

scene_has_bodies :: proc(n: ^Node) -> bool {
	if n.freed { return false }
	if (n.kind == .Mesh3D && n.body != .None) || n.kind == .Walker3D { return true }
	for c in n.children { if scene_has_bodies(c) { return true } }
	return false
}

// Forget everything (scene change).
physics3d_reset :: proc() {
	if !p3.ready { return }
	joint3d_reset()
	for _, r in p3.recs { rec_free(r) }
	clear(&p3.recs)
	clear(&p3.by_body)
}

physics3d_push :: proc(n: ^Node, v: Vec3) {
	if r, ok := p3.recs[n]; ok && r.id != 0 {
		j := jv(v)
		BodyInterface_AddImpulse(p3.bi, r.id, &j)
		BodyInterface_ActivateBody(p3.bi, r.id)
	} else { n.vel3 += v / max(n.mass, 0.001) } // just created: it gets its body on the next step
}

physics3d_get_velocity :: proc(n: ^Node) -> Vec3 {
	if n.kind == .Mesh3D {
		if r, ok := p3.recs[n]; ok && r.id != 0 { j: JVec3; BodyInterface_GetLinearVelocity(p3.bi, r.id, &j); return fv(j) }
	}
	return n.vel3
}

physics3d_set_velocity :: proc(n: ^Node, v: Vec3) {
	if n.kind == .Mesh3D {
		if r, ok := p3.recs[n]; ok && r.id != 0 { if n.body == .Dynamic { sync_body_in(r, n) }; j := jv(v); BodyInterface_SetLinearVelocity(p3.bi, r.id, &j); BodyInterface_ActivateBody(p3.bi, r.id); return }
	}
	n.vel3 = v
}

// degrees per second around each world axis
physics3d_get_spin :: proc(n: ^Node) -> Vec3 {
	if r, ok := p3.recs[n]; ok && r.id != 0 { j: JVec3; BodyInterface_GetAngularVelocity(p3.bi, r.id, &j); return fv(j) / DEG }
	return n.spin0
}

physics3d_set_spin :: proc(n: ^Node, v: Vec3) {
	if r, ok := p3.recs[n]; ok && r.id != 0 {
		if n.body == .Dynamic { sync_body_in(r, n) }
		j := jv(v * DEG)
		BodyInterface_SetAngularVelocity(p3.bi, r.id, &j)
		BodyInterface_ActivateBody(p3.bi, r.id)
		return
	}
	n.spin0 = v
}

physics3d_raycast :: proc(from, to: Vec3, mask := ALL_LAYERS) -> (pos, normal: Vec3, node: ^Node, ok: bool) {
	if !p3.ready { return }
	p3.ray_mask = mask
	d := to - from
	jo, jd := jv(from), jv(d)
	hit: Ray_Hit
	if !NarrowPhaseQuery_CastRay(PhysicsSystem_GetNarrowPhaseQuery(p3.sys), &jo, &jd, &hit, nil, nil, p3.ray_filter) { return }
	if n, found := p3.by_body[hit.body]; found && !n.freed { node = n }
	pos = from + d * hit.fraction
	lock: Body_Lock
	bl := PhysicsSystem_GetBodyLockInterfaceNoLock(p3.sys)
	BodyLockInterface_LockWrite(bl, hit.body, &lock)
	if lock.body != nil { p, nn := jv(pos), JVec3{}; Body_GetWorldSpaceSurfaceNormal(lock.body, hit.sub_shape, &p, &nn); normal = fv(nn) }
	BodyLockInterface_UnlockWrite(bl, &lock)
	return pos, normal, node, true
}

physics3d_gravity :: proc() -> Vec3 { return p3.gravity }

physics3d_set_gravity :: proc(v: Vec3) {
	p3.gravity = v
	if p3.ready { j := jv(v); PhysicsSystem_SetGravity(p3.sys, &j) }
}

}
