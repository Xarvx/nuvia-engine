package engine

import "base:runtime"
import "core:math"
import "core:slice"
import "core:sync"
import "core:thread"
import ks "../kscript"

_ :: runtime // used only when Jolt is built in
_ :: math
_ :: slice
_ :: sync
_ :: thread
_ :: ks

// Physics3D on Jolt (jolt.odin). Same model and names as the 2D side (physics2d.odin):
//   Mesh3D whose `body` is "static", "dynamic" or "kinematic" *is* the body, with the form that is seen (shapes3d.odin).
//   Walker3D - a capsule standing on its feet that you steer by setting `velocity` (walker3d.odin).
//   Zone3D   - tells you which bodies are inside (zone3d.odin).
//   Joint3D  - ties two of them (joint3d.odin).
// A build without Jolt has the empty versions of nojolt.odin instead.
//
// Each node with a body has a record (`Node.rec3`) with what Jolt knows of it. Twice in each step, before the scripts and before Jolt,
// every record is compared with its node and Jolt hears what is different. Everything goes in the order of the tree, so that the same
// game always does the same.

Body_Mode :: enum { None, Static, Dynamic, Kinematic }
BODY_NAMES := [Body_Mode]string{.None = "none", .Static = "static", .Dynamic = "dynamic", .Kinematic = "kinematic"}

PHYSICS3D_AVAILABLE :: JOLT

when JOLT {

LAYER_STATIC :: 0 // Jolt's own layers: what stays put does not look for what stays put
LAYER_MOVING :: 1

Rec3 :: struct {
	node:  ^Node,     // nil = it is over; its memory goes in the next p3_sync
	body:  rawptr,
	id:    Body_ID,
	stamp: int,       // another one each time the body or its shape is made: what is tied to it has to be tied again
	mode:  Body_Mode, // a walker is kinematic
	seen:  int,
	place: int,       // in p3.recs

	// what Jolt knows
	form:  Form3,
	shape: rawptr,
	mass, friction, bounce, gravity_scale: f32,
	wide:  f32,       // dynamic: how far its mass is from its centre
	lock:  bool,
	layer, mask: u32,

	// how the node was when both were in the same place: a difference is that a script moved it, or what it is in
	pos, rot, scale: Vec3,
	above: Mat4,
	at:    Vec3, // that place in the world. Not of the dynamic ones: Jolt knows it
	turn:  Quat,
	going: enum u8 { Still, Going, There }, // kinematic: it goes to `at` during the next step / it is there, and keeps the speed until the next one
	from:  Vec3, // where it goes from. Only while the walkers move
	from_turn: Quat,
	stray: bool, // dynamic: what it is in moved, and it did not
	awake: bool, // after the last step
	woke:  bool, // ... and it was not before

	ties:   int,             // joints that hold it
	driven: int,             // ... and move it by themselves
	apart:  [dynamic]^Rec3,  // whom it goes through: a joint with `collide = false` ties them

	using walk: Walk3, // Walker3D
}

P3 :: struct {
	sys:     rawptr, // the world of this scene; nil = there is nothing solid in it
	bi:      rawptr,
	gravity: Vec3,
	recs:    [dynamic]^Rec3, // in the order of the tree
	joints:  [dynamic]^Joint3_Rec,
	root:    ^Node,          // the tree they were made from
	rev:     int,
	solid:   int,            // the last `solid_rev` it knows
	epoch:   int,
	stamps:  int,
	look:    [dynamic]^Node, // they are not what they were: who touches them has to be looked at again after the step
	news:    [dynamic][2]Body_ID, // pairs that Jolt says begin or end to touch. It says it from several threads
	lock:    sync.Mutex,
	ray:     Filter3,
}
p3 := P3{gravity = {0, -GRAVITY_3D, 0}}

// What is made once and good for every world.
@(private = "file")
Jolt :: struct { ready: bool, temp, jobs, places, pairs, ways, listener, ray_filter: rawptr }
@(private = "file")
jolt: Jolt

p3_temp :: proc() -> rawptr { return jolt.temp }

physics3d_trace :: proc() {
	for r in p3.recs { if r.node != nil { ks.gc_mark_value(&r.node.native) } }
	for r in p3.joints { joint_trace(r.node, &r.ends) }
	for n in p3.look { ks.gc_mark_value(&n.native) }
}

// ---------------- places ----------------

// What the children of `parent` are in, worked out once for all the ones that come one after another.
Above3 :: struct {
	parent: ^Node,
	bone:   string,
	known:  bool,
	inside: bool, // something 3D holds them
	m:      Mat4,
	back:   Mat4, // the other way round; only if `turned`
	turned: bool,
}

above3_of :: proc(a: ^Above3, n: ^Node) -> Mat4 {
	if !a.known || a.parent != n.parent || a.bone != n.bone {
		a.known, a.turned, a.parent, a.bone = true, false, n.parent, n.bone
		a.m, a.inside = node_parent_matrix3(n)
	}
	return a.m
}

FAR_3D :: 1e7 // nobody goes further than this from the origin
BIG_3D :: 1e6 // nothing is bigger, nor faster in a second

// Where a node is in the world, how its body is turned, and the axes that its shape has then.
@(private = "file")
place3 :: proc(n: ^Node, above: Mat4) -> (at: Vec3, turn: Quat, x, y, z: Vec3) {
	at = sane(mat_point(above, n.pos3), FAR_3D)
	if n.kind == .Walker3D { return at, QUAT_IDENTITY, {}, {}, {} } // always upright, and as big as it says
	turn, x, y, z = turn_and_axes3(above * rot_matrix(n.rot3))
	if turn != turn { turn = QUAT_IDENTITY }
	return at, turn, sane(x * n.scale3.x, BIG_3D), sane(y * n.scale3.y, BIG_3D), sane(z * n.scale3.z, BIG_3D)
}

// Puts a node there: its own place is worked out from what it is in. If that is so large, or so small, that no number says it, it stays.
node3d_put :: proc(n: ^Node, at: Vec3, turn: Quat, up: ^Above3) {
	above := above3_of(up, n)
	x, y, _ := quat_to_basis(turn)
	at := at
	if up.inside {
		if !up.turned { up.turned, up.back = true, linalg_inverse(above) }
		at = mat_point(up.back, at)
		x = vnorm(mat_dir(up.back, x))
		y = mat_dir(up.back, y)
		y = vnorm(y - x * vdot(x, y))
	}
	turned := euler_from_basis(x, y, vcross(x, y))
	if at - at == {} { n.pos3 = at }
	if turned - turned == {} { n.rot3 = turned }
}

// Where a body is right now. nil = the world.
pose3_of :: proc(r: ^Rec3) -> (at: Vec3, turn: Quat) {
	if r == nil { return {}, QUAT_IDENTITY }
	Body_GetPosition(r.body, &at)
	Body_GetRotation(r.body, &turn)
	return
}

// Jolt splits each step in jobs, and whoever waits for them does them too. Its own threads end the whole program when a number is too big for
// them (that is how its Windows library is made), so these are ours.
@(private = "file")
Jobs :: struct {
	guard: sync.Mutex,
	some:  sync.Sema,
	ring:  [1024]struct { job: Job, arg: rawptr },
	first, count: int,
	alone: bool, // there is no other thread
}

@(private = "file") jobs: Jobs

@(private = "file")
jobs_make :: proc() -> rawptr {
	jobs.alone = thread.create_and_start(jobs_worker, self_cleanup = true) == nil // one is enough: with three it was not faster
	one :: proc "c" (data: rawptr, job: Job, arg: rawptr) { jobs_put(job, arg) }
	some :: proc "c" (data: rawptr, job: Job, args: [^]rawptr, count: u32) { for i in 0 ..< count { jobs_put(job, args[i]) } }
	return JobSystemCallback_Create({queue_job = one, queue_jobs = some, at_once = jobs.alone ? 1 : 2, max_barriers = 8})
}

@(private = "file")
jobs_put :: proc "contextless" (job: Job, arg: rawptr) {
	if jobs.alone { job(arg); return }
	sync.mutex_lock(&jobs.guard)
	full := jobs.count == len(jobs.ring)
	if !full {
		jobs.ring[(jobs.first + jobs.count) % len(jobs.ring)] = {job, arg}
		jobs.count += 1
	}
	sync.mutex_unlock(&jobs.guard)
	if full { job(arg) } else { sync.sema_post(&jobs.some) }
}

@(private = "file")
jobs_worker :: proc() {
	for {
		sync.sema_wait(&jobs.some)
		sync.mutex_lock(&jobs.guard)
		x := jobs.ring[jobs.first]
		jobs.first = (jobs.first + 1) % len(jobs.ring)
		jobs.count -= 1
		sync.mutex_unlock(&jobs.guard)
		x.job(x.arg)
	}
}

// ---------------- the world ----------------

@(private = "file")
p3_init :: proc() -> bool {
	if p3.sys != nil { return true }
	if !jolt.ready {
		RegisterDefaultAllocator()
		CreateFactory()
		RegisterTypes()
		jolt.temp = TempAllocatorImplWithMallocFallback_Create(64 << 20) // Jolt only touches what it uses of it
		jolt.jobs = jobs_make()
		jolt.pairs = ObjectLayerPairFilterTable_Create(2)
		ObjectLayerPairFilterTable_EnableCollision(jolt.pairs, LAYER_STATIC, LAYER_MOVING)
		ObjectLayerPairFilterTable_EnableCollision(jolt.pairs, LAYER_MOVING, LAYER_MOVING)
		jolt.places = BroadPhaseLayerInterfaceTable_Create(2, 2)
		BroadPhaseLayerInterfaceTable_MapObjectToBroadPhaseLayer(jolt.places, LAYER_STATIC, 0)
		BroadPhaseLayerInterfaceTable_MapObjectToBroadPhaseLayer(jolt.places, LAYER_MOVING, 1)
		jolt.ways = ObjectVsBroadPhaseLayerFilterTable_Create(jolt.places, 2, jolt.pairs, 2)
		contact_procs = {validate = rawptr(on_meeting), added = rawptr(on_touch), removed = rawptr(on_leave)}
		ContactListener_SetProcs(&contact_procs)
		jolt.listener = ContactListener_Create(nil)
		filter_procs = {should_collide_locked = rawptr(on_filter)}
		BodyFilter_SetProcs(&filter_procs)
		jolt.ray_filter = BodyFilter_Create(&p3.ray)
		walkers3d_init()
		jolt.ready = true
	}
	p3.sys = PhysicsSystem_Create({
		max_bodies = MOST_BODIES, max_body_pairs = 65536, max_contact_constraints = 32768,
		broad_phase_layer_interface = jolt.places, object_layer_pair_filter = jolt.pairs, object_vs_broad_phase_layer_filter = jolt.ways,
	})
	if p3.sys == nil { return false }
	p3.bi = PhysicsSystem_GetBodyInterfaceNoLock(p3.sys)
	PhysicsSystem_SetGravity(p3.sys, p3.gravity)
	PhysicsSystem_SetContactListener(p3.sys, jolt.listener)
	return true
}

@(private = "file") MOST_BODIES :: 65536

// Tells Jolt what is different in the tree. `last`: the step comes right after. false = there is nothing solid.
@(private = "file")
p3_sync :: proc(last := false) -> bool {
	if g.root == nil || g.edit_mode { return false }
	solid := nodes_of(.Solid_3D)
	if p3.sys == nil && (len(solid) == 0 || !p3_init()) { return false }
	up: Above3
	p3.solid = g.solid_rev
	fresh := p3.root != g.root || p3.rev != g.tree_rev
	if fresh {
		p3.root, p3.rev = g.root, g.tree_rev
		p3.epoch += 1
		for n in solid { if n.rec3 != nil { n.rec3.seen = p3.epoch } }
		was := slice.clone(p3.recs[:], context.temp_allocator)
		clear(&p3.recs) // first go the ones that are not there any more; then come the new ones
		for r in was { if r.seen != p3.epoch { rec3_drop(r) } }
		for r in was { if r.node != nil && r.node.kind == .Walker3D { walker3d_forget_gone(r) } }
		for r in was { if r.node == nil { rec3_free(r) } }
		made := 0
		for n in solid {
			if n.rec3 == nil {
				if !rec3_make(n, &up) { continue }
				n.rec3.seen = p3.epoch
				made += 1
			}
			n.rec3.place = len(p3.recs)
			append(&p3.recs, n.rec3)
		}
		MANY :: 100
		if made > MANY { PhysicsSystem_OptimizeBroadPhase(p3.sys) }
	}
	for r in p3.recs { rec3_sync(r, &up, last) }
	joints3d_sync(fresh, last)
	return true
}

// Another scene begins: the same one twice is the same twice, so nothing is left of the one before.
physics3d_reset :: proc() {
	if p3.sys == nil { return }
	for r in p3.recs { if r.node != nil { return } } // something goes on
	for r in p3.joints { joint3d_drop(r); free(r) }
	for r in p3.recs { rec3_free(r) }
	clear(&p3.recs)
	clear(&p3.joints)
	clear(&p3.look)
	clear(&p3.news)
	PhysicsSystem_Destroy(p3.sys)
	p3.sys, p3.bi, p3.root = nil, nil, nil
}

// Called before the scripts of each step: what they ask (a raycast, who is in a zone) is about how things are now.
physics3d_prepare :: proc() { p3_sync() }

// The node leaves the tree.
physics3d_leave :: proc(n: ^Node) {
	if n.rec3 != nil { rec3_drop(n.rec3) }
	if n.jrec3 != nil { joint3d_drop(n.jrec3) }
}

physics3d_step :: proc(dt: f32) {
	if !p3_sync(last = true) { return }
	walkers3d_step(dt)
	for r in p3.recs { if r.going == .Going { BodyInterface_MoveKinematic(p3.bi, r.id, r.at, r.turn, dt) } }
	joints3d_wake()
	if PhysicsSystem_Update(p3.sys, dt, 1, jolt.temp, jolt.jobs) != 0 { warn("Physics3D: too many things touch at the same time, some go through others") }
	poses3d_out()
	snapped := joints3d_break()
	// Scripts hear it when everything is already in its place. From here on they can do anything
	touches3d_out()
	for n in snapped { ks.emit_signal(&g.interp, n.sig_finished) }
}

// physics -> nodes
@(private = "file")
poses3d_out :: proc() {
	up: Above3
	for r in p3.recs { // one inside another comes after it
		was := r.awake
		r.awake = Body_IsActive(r.body)
		r.woke = r.awake && !was
		if r.going == .Going { r.going = .There }
		if r.mode != .Dynamic { continue }
		above := above3_of(&up, r.node)
		if !was && !r.awake && !r.stray && above == r.above { continue }
		r.stray = false
		at, turn := pose3_of(r)
		if !(tame(at, 1e9) && tame([4]f32{turn.x, turn.y, turn.z, turn.w}, 2) && tame(physics3d_get_velocity(r.node), 1e5) && tame(physics3d_get_spin(r.node), 1e6)) {
			n := r.node
			went_wild(n)
			rec3_drop(r)
			n.vel3, n.spin0 = {}, {}
			p3.rev, p3.solid = -1, -1 // it has another body in the next step
			continue
		}
		between_note(r.node, true)
		node3d_put(r.node, at, turn, &up)
		r.pos, r.rot, r.above = r.node.pos3, r.node.rot3, above
	}
}

// ---------------- who touches whom ----------------

rec3_of :: proc(id: Body_ID) -> ^Rec3 { return (^Rec3)(uintptr(BodyInterface_GetUserData(p3.bi, id))) } // nil = that body is over

// Jolt says which pairs of shapes have news. A node can have many shapes, and Jolt forgets what touches what when it all sleeps: each
// pair of nodes is looked at, and then told.
@(private = "file")
touches3d_out :: proc() {
	Pair :: struct { a, b: ^Node, at: [2]int, on: bool }
	pairs := make([dynamic]Pair, context.temp_allocator)
	add :: proc(pairs: ^[dynamic]Pair, a, b: ^Node) {
		place :: proc(n: ^Node) -> int { return n.rec3 != nil ? n.rec3.place : -1 }
		p := Pair{a = a, b = b, at = {place(a), place(b)}}
		if p.at.x > p.at.y { p = {a = b, b = a, at = p.at.yx} }
		append(pairs, p)
	}
	for ids in p3.news { if a, b := rec3_of(ids.x), rec3_of(ids.y); a != nil && b != nil { add(&pairs, a.node, b.node) } }
	clear(&p3.news)
	for n in p3.look { for o in n.near { add(&pairs, n, o) } }
	clear(&p3.look)
	for r in p3.recs { if r.node != nil && r.woke { for o in r.node.near { add(&pairs, r.node, o) } } }
	slice.stable_sort_by(pairs[:], proc(p, q: Pair) -> bool { return p.at.x < q.at.x || (p.at.x == q.at.x && p.at.y < q.at.y) })
	for &p, i in pairs {
		p.on = i > 0 && pairs[i - 1].a == p.a && pairs[i - 1].b == p.b ? pairs[i - 1].on : bodies3_touch(p.a, p.b)
		if p.a.kind == .Walker3D { walker3d_hit(p.a, p.b, p.on) } else if p.b.kind == .Walker3D { walker3d_hit(p.b, p.a, p.on) }
	}

	Walker :: struct { node: ^Node, now: []^Node }
	walkers := make([dynamic]Walker, context.temp_allocator)
	for r in p3.recs { if r.node != nil && r.node.kind == .Walker3D { append(&walkers, Walker{r.node, walker3d_near(r)}) } }

	for p in pairs { if p.a.kind != .Walker3D && p.b.kind != .Walker3D { touch_tell(p.a, p.b, p.on) } }
	for w in walkers { near_now(w.node, w.now) }
}

@(private = "file")
bodies3_touch :: proc(a, b: ^Node) -> bool {
	if a.rec3 == nil || b.rec3 == nil { return false }
	if PhysicsSystem_WereBodiesInContact(p3.sys, a.rec3.id, b.rec3.id) { return true }
	return is_near(a, b) && !a.rec3.awake && !b.rec3.awake && (a.rec3.mode == .Dynamic || b.rec3.mode == .Dynamic) // they sleep
}

// It is not what it was: after the step, who touches it is looked at again.
@(private = "file")
look_again :: proc(n: ^Node) { if len(n.near) > 0 && n.in_tree && !node_in(p3.look[:], n) { append(&p3.look, n) } }

// What Jolt asks and says in the middle of a step, from any of its threads. It keeps the pointers to these.
@(private = "file") contact_procs: Contact_Procs
@(private = "file") filter_procs: Body_Filter_Procs

// Same rule as in 2D: two bodies collide when each one's mask holds the other's layer. It is asked again only after
// InvalidateContactCache.
@(private = "file")
on_meeting :: proc "c" (user: rawptr, b1, b2: rawptr, offset: ^Vec3, result: rawptr) -> i32 {
	a, b := (^Rec3)(uintptr(Body_GetUserData(b1))), (^Rec3)(uintptr(Body_GetUserData(b2)))
	if a == nil || b == nil { return Validate_Accept_All }
	if a.layer & b.mask == 0 || b.layer & a.mask == 0 { return Validate_Reject_All }
	for x in a.apart { if x == b { return Validate_Reject_All } }
	return Validate_Accept_All
}

@(private = "file")
on_touch :: proc "c" (user: rawptr, b1, b2: rawptr, manifold: rawptr, settings: rawptr) { on_news({Body_GetID(b1), Body_GetID(b2)}) }

@(private = "file")
on_leave :: proc "c" (user: rawptr, pair: ^Sub_Shape_Pair) { on_news({pair.body1, pair.body2}) }

@(private = "file")
on_news :: proc "c" (pair: [2]Body_ID) {
	context = runtime.default_context()
	sync.guard(&p3.lock)
	if n := len(p3.news); n == 0 || p3.news[n - 1] != pair { append(&p3.news, pair) }
}

// What a ray or a walker looks at.
Filter3 :: struct {
	mask: u32,
	me:   ^Rec3,    // the walker: the others are not in its way
	only: ^Rec3,    // nothing else counts
	but:  [8]^Rec3, // or everything but these, until the first nil
}

@(private = "file")
on_filter :: proc "c" (user: rawptr, body: rawptr) -> bool {
	f, r := (^Filter3)(user), (^Rec3)(uintptr(Body_GetUserData(body)))
	if r == nil || r.node == nil || r.node.layer & f.mask == 0 || (f.only != nil && r != f.only) || node_gone(r.node) { return false }
	for x in f.but { if x == nil { break } else if x == r { return false } }
	if f.me != nil {
		if r.node.kind == .Walker3D { return false }
		for x in f.me.apart { if x == r { return false } }
	}
	return true
}

// ---------------- a body ----------------

@(private = "file")
mode3_of :: proc(n: ^Node) -> Body_Mode { return n.kind == .Walker3D ? .Kinematic : n.body }

ROLLS    :: f32(3)   // how much what turns loses each second: balls come to rest instead of rolling forever
SWINGS   :: f32(0.2) // ... when it hangs from a joint
@(private = "file") SLOWS :: f32(0.2) // ... and what moves

@(private = "file")
rec3_make :: proc(n: ^Node, up: ^Above3) -> bool {
	r := new(Rec3)
	r.node, r.mode = n, mode3_of(n)
	r.pos, r.rot, r.scale, r.above = n.pos3, n.rot3, n.scale3, above3_of(up, n)
	r.form = form3_of(n)
	r.at, r.turn, r.form.x, r.form.y, r.form.z = place3(n, r.above)
	r.friction, r.bounce, r.layer, r.mask, r.gravity_scale = n.friction, n.bounce, n.layer, n.mask, n.gravity_scale
	r.shape = shape3_make(n, &r.form)
	if !body3_make(r) {
		warn("Physics3D: there is no room for more than %d bodies: %s has none", MOST_BODIES, n.name)
		rec3_free(r)
		return false
	}
	n.rec3 = r
	if n.kind == .Walker3D { walker3d_make(r) }
	return true
}

@(private = "file")
body3_make :: proc(r: ^Rec3) -> bool {
	walker := r.node.kind == .Walker3D
	motion := Motion_Type.Static
	#partial switch r.mode {
	case .Dynamic:   motion = .Dynamic
	case .Kinematic: motion = .Kinematic
	}
	s := BodyCreationSettings_Create3(r.shape, r.at, r.turn, motion, r.mode == .Static ? LAYER_STATIC : LAYER_MOVING)
	defer BodyCreationSettings_Destroy(s)
	BodyCreationSettings_SetUserData(s, u64(uintptr(r)))
	BodyCreationSettings_SetFriction(s, walker ? 0.6 : r.friction)
	BodyCreationSettings_SetRestitution(s, walker ? 0 : r.bounce)
	BodyCreationSettings_SetGravityFactor(s, sane(r.gravity_scale, BIG_3D))
	BodyCreationSettings_SetLinearDamping(s, SLOWS)
	BodyCreationSettings_SetAngularDamping(s, ROLLS)
	BodyCreationSettings_SetMotionQuality(s, r.mode == .Dynamic ? .Linear_Cast : .Discrete)
	mass := Mass_Properties{mass = 1} // a triangle mesh has no volume to get a mass from. Then mass3_out
	for i in 0 ..< 4 { mass.inertia[i * 5] = 1 }
	BodyCreationSettings_SetOverrideMassProperties(s, .Mass_And_Inertia_Provided)
	BodyCreationSettings_SetMassPropertiesOverride(s, mass)
	r.id = BodyInterface_CreateAndAddBody(p3.bi, s, r.mode == .Static ? .Dont_Activate : .Activate)
	if r.id == NO_BODY { return false }
	r.body = PhysicsSystem_GetBodyPtr(p3.sys, r.id)
	r.going = .Still
	p3.stamps += 1
	r.stamp = p3.stamps
	mass3_out(r)
	speed3_out(r)
	if r.mode != .Dynamic { wake_around3(r) } // the ones that sleep do not notice what is put there
	return true
}

// The body goes. What was tied to it is loose, and whoever rested on it wakes up.
@(private = "file")
body3_free :: proc(r: ^Rec3) {
	if r.ties > 0 { joints3d_let_go(r) }
	wake_around3(r)
	BodyInterface_RemoveAndDestroyBody(p3.bi, r.id)
	r.body, r.id = nil, NO_BODY
}

// The node goes on without a body, or it leaves.
@(private = "file")
rec3_drop :: proc(r: ^Rec3) {
	n := r.node
	if n == nil { return }
	if r.mode == .Dynamic && n.body == .Dynamic { n.vel3, n.spin0 = physics3d_get_velocity(n), physics3d_get_spin(n) } // it goes on if it comes back
	look_again(n)
	body3_free(r)
	walker3d_free(r)
	r.node, n.rec3 = nil, nil
}

@(private = "file")
rec3_free :: proc(r: ^Rec3) {
	if r.shape != nil { Shape_Destroy(r.shape) }
	delete(r.apart)
	delete(r.against)
	free(r)
}

// It weighs what `mass` says, whatever its size.
mass3_of :: proc(r: ^Rec3) -> f32 { return clamp(r.mass, 0.001, 1e9) }

@(private = "file")
mass3_out :: proc(r: ^Rec3) {
	r.mass, r.lock = r.node.mass, r.node.lock_rotation
	if r.mode != .Dynamic { return }
	mass: Mass_Properties
	Shape_GetMassProperties(r.shape, &mass)
	if !(mass.mass > 0) { // squashed flat
		mass = {mass = 1}
		for i in 0 ..< 4 { mass.inertia[i * 5] = 0.1 }
	}
	r.wide = math.sqrt(max((mass.inertia[0] + mass.inertia[5] + mass.inertia[10]) * 0.5 / mass.mass, 0))
	MassProperties_ScaleToMass(&mass, mass3_of(r))
	MotionProperties_SetMassProperties(Body_GetMotionProperties(r.body), r.lock ? ONLY_MOVE : ALL_WAYS, mass)
	if r.lock { BodyInterface_SetAngularVelocity(p3.bi, r.id, {}) }
}

// The speed it was given when Jolt did not move it yet.
@(private = "file")
speed3_out :: proc(r: ^Rec3) {
	n := r.node
	if r.mode != .Dynamic { return }
	BodyInterface_SetLinearVelocity(p3.bi, r.id, sane(n.vel3, BIG_3D))
	if !r.lock { BodyInterface_SetAngularVelocity(p3.bi, r.id, sane(n.spin0, BIG_3D) * DEG) }
	n.vel3, n.spin0 = {}, {}
}

@(private = "file")
wake :: proc(r: ^Rec3) { if r.mode != .Static { BodyInterface_ActivateBody(p3.bi, r.id) } }

// script -> physics
@(private = "file")
rec3_sync :: proc(r: ^Rec3, up: ^Above3, last := false) {
	n, walker := r.node, r.node.kind == .Walker3D
	above := above3_of(up, n)
	form := form3_of(n)
	form.x, form.y, form.z = r.form.x, r.form.y, r.form.z
	moved := n.pos3 != r.pos || (n.rot3 != r.rot && !walker) // by a script
	at, turn, follows, other := r.at, r.turn, above != r.above, mode3_of(n) != r.mode
	if moved || follows || other || n.scale3 != r.scale { // or by what it is in, or it is another size
		x, y, z: Vec3
		at, turn, x, y, z = place3(n, above)
		// inside something that turns they are never exactly the same: the last digits do not make it another shape
		same :: proc(a, b: Vec3) -> bool { return vlen(a - b) <= 1e-4 * max(1, vlen(a)) }
		if !same(x, form.x) || !same(y, form.y) || !same(z, form.z) { form.x, form.y, form.z = x, y, z }
		if follows && !moved { r.stray = true }
		if walker && n.pos3.y != r.pos.y { n.vel3.y = 0 } // it was put somewhere else: it does not go on falling
		r.pos, r.rot, r.scale, r.above = n.pos3, n.rot3, n.scale3, above
	}

	if other {
		body3_free(r)
		Shape_Destroy(r.shape)
		r.mode, r.form, r.at, r.turn, r.stray = mode3_of(n), form, at, turn, false
		r.shape = shape3_make(n, &r.form)
		if !body3_make(r) { r.node, n.rec3 = nil, nil; tree_changed(); return } // it cannot be: one has just been freed
		look_again(n)
		return
	}
	if n.layer != r.layer || n.mask != r.mask {
		r.layer, r.mask = n.layer, n.mask
		BodyInterface_InvalidateContactCache(p3.bi, r.id)
		wake(r)
		wake_around3(r)
		look_again(n)
	}
	if form != r.form {
		if r.mode == .Static { wake_around3(r) }
		old := r.shape
		r.form = form
		r.shape = shape3_make(n, &r.form)
		BodyInterface_SetShape(p3.bi, r.id, r.shape, false, .Activate)
		Shape_Destroy(old)
		p3.stamps += 1
		r.stamp = p3.stamps
		mass3_out(r)
		if r.mode != .Dynamic { wake_around3(r) }
		if walker { walker3d_free(r); walker3d_make(r) }
		look_again(n)
	}
	if n.friction != r.friction || n.bounce != r.bounce {
		r.friction, r.bounce = n.friction, n.bounce
		if !walker {
			BodyInterface_SetFriction(p3.bi, r.id, r.friction)
			BodyInterface_SetRestitution(p3.bi, r.id, r.bounce)
			wake(r)
			if r.mode != .Dynamic { wake_around3(r) }
		}
	}
	if n.gravity_scale != r.gravity_scale {
		r.gravity_scale = n.gravity_scale
		if r.mode == .Dynamic { BodyInterface_SetGravityFactor(p3.bi, r.id, sane(r.gravity_scale, BIG_3D)); wake(r) }
	}
	if n.mass != r.mass || n.lock_rotation != r.lock {
		mass3_out(r)
		if r.mode == .Dynamic { wake(r) }
	}

	#partial switch r.mode {
	case .Static:
		if at == r.at && turn == r.turn { return }
		wake_around3(r)
		body3_put(r, at, turn)
		wake_around3(r)
	case .Kinematic:
		if walker { if moved || follows { walker3d_put(r, at) } } else { kinematic3d_go(r, at, turn, last) } // the steps of a walker are in walker3d_step
	case .Dynamic:
		if moved { body3_put(r, at, turn); r.stray = false }
	}
}

// Puts a body somewhere else, still.
body3_put :: proc(r: ^Rec3, at: Vec3, turn: Quat) {
	r.at, r.turn, r.going = at, turn, .Still
	BodyInterface_SetPositionAndRotation(p3.bi, r.id, at, turn, r.mode == .Static ? .Dont_Activate : .Activate)
	if r.mode != .Static { still(r) }
}

@(private = "file")
still :: proc(r: ^Rec3) {
	r.going = .Still
	BodyInterface_SetLinearVelocity(p3.bi, r.id, {})
	BodyInterface_SetAngularVelocity(p3.bi, r.id, {})
}

LEAP_TURN_3D :: f32(0.75) // radians in a step. The same as LEAP_3D (between.odin), with what it turns

// A kinematic body goes there during the next step, pushing what it finds. When there is nowhere else to go it stops.
kinematic3d_go :: proc(r: ^Rec3, at: Vec3, turn: Quat, last: bool) {
	if at == r.at && turn == r.turn {
		if r.going == .There && last { still(r) }
		return
	}
	if vlen(at - r.at) > LEAP_3D * STEP_TIME || quat_apart(turn, r.turn) > LEAP_TURN_3D {
		wake_around3(r)
		body3_put(r, at, turn)
		wake_around3(r)
		return
	}
	r.at, r.turn, r.going = at, turn, .Going
}

// How fast the point of a body that is there goes in this step.
speed3_at :: proc(r: ^Rec3, at: Vec3, dt: f32) -> (v: Vec3) {
	#partial switch r.mode {
	case .Dynamic:   Body_GetPointVelocity(r.body, at, &v)
	case .Kinematic: if r.going == .Going { v = (r.at + quat_turn(r.turn, quat_turn(quat_back(r.from_turn), at - r.from)) - at) / dt } // exactly there
	}
	return
}

// The walkers move before the rest, and what is moved by hand has to be for them where it will be after this step. If not, a lift that goes
// down would be in their way.
@(private = "file")
walkers3d_step :: proc(dt: f32) {
	any := false
	for r in p3.recs { if r.node.kind == .Walker3D { any = true; break } }
	if !any { return }
	for r in p3.recs {
		if r.going != .Going { continue }
		r.from, r.from_turn = pose3_of(r)
		BodyInterface_SetPositionAndRotation(p3.bi, r.id, r.at, r.turn, .Dont_Activate)
		BodyInterface_SetLinearVelocity(p3.bi, r.id, {})
		BodyInterface_SetAngularVelocity(p3.bi, r.id, {})
	}
	for r in p3.recs { if r.node.kind == .Walker3D { walker3d_step(r, dt) } }
	for r in p3.recs { if r.going == .Going && r.node.kind != .Walker3D { BodyInterface_SetPositionAndRotation(p3.bi, r.id, r.from, r.from_turn, .Dont_Activate) } }
}

// Wakes the bodies that are where this one is now: the ones that sleep do not notice what comes or goes.
@(private = "file")
wake_around3 :: proc(r: ^Rec3) {
	box: JBox
	Body_GetWorldSpaceBounds(r.body, &box)
	PhysicsSystem_ActivateBodiesInAABox(p3.sys, {box.min - 0.05, box.max + 0.05}, LAYER_STATIC)
}

// ---------------- what scripts ask ----------------

// The record of a body that Jolt moves. If a script has just put it somewhere, or changed it, that goes first.
@(private = "file")
dynamic3d :: proc(n: ^Node) -> ^Rec3 {
	r := n.rec3
	if r == nil || n.body != .Dynamic || r.mode != .Dynamic { return nil }
	if !between_untouched(n) && (n.pos3 != r.pos || n.rot3 != r.rot) { up: Above3; rec3_sync(r, &up) }
	return r
}

physics3d_push :: proc(n: ^Node, v: Vec3) {
	if r := dynamic3d(n); r != nil {
		speed: Vec3
		Body_GetLinearVelocity(r.body, &speed)
		BodyInterface_SetLinearVelocity(p3.bi, r.id, sane(speed + v / mass3_of(r), BIG_3D))
		wake(r)
	} else if n.rec3 == nil || n.body == .Dynamic { give(n, &n.vel3, n.vel3 + v / clamp(n.mass, 0.001, 1e9)) } // it will have a body in the next step
}

physics3d_get_velocity :: proc(n: ^Node) -> (v: Vec3) {
	if n.rec3 == nil || n.rec3.mode != n.body || n.body == .Static { return n.vel3 }
	Body_GetLinearVelocity(n.rec3.body, &v)
	return
}

physics3d_set_velocity :: proc(n: ^Node, v: Vec3) {
	if r := dynamic3d(n); r != nil { BodyInterface_SetLinearVelocity(p3.bi, r.id, sane(v, BIG_3D)); wake(r) } else { n.vel3 = v }
}

// In degrees per second around each axis of the world.
physics3d_get_spin :: proc(n: ^Node) -> (v: Vec3) {
	if n.rec3 == nil || n.rec3.mode != n.body || n.body == .Static { return n.spin0 }
	Body_GetAngularVelocity(n.rec3.body, &v)
	return v / DEG
}

physics3d_set_spin :: proc(n: ^Node, v: Vec3) {
	r := dynamic3d(n)
	if r == nil { n.spin0 = v; return }
	if !r.lock { BodyInterface_SetAngularVelocity(p3.bi, r.id, sane(v, BIG_3D) * DEG) }
	wake(r)
}

@(private = "file")
cast3 :: proc(start, way: Vec3, how: Ray_Settings, what: Filter3) -> (hit: Ray_Hit) {
	nearest :: proc "c" (user: rawptr, hit: ^Ray_Hit) { (^Ray_Hit)(user)^ = hit^ }
	hit.body = NO_BODY
	p3.ray = what
	NarrowPhaseQuery_CastRay3(PhysicsSystem_GetNarrowPhaseQueryNoLock(p3.sys), start, way, how, CLOSEST_HIT, nearest, &hit, nil, nil, jolt.ray_filter, nil)
	return
}

// The first thing on the way, but for the one it starts in.
physics3d_raycast :: proc(from, to: Vec3, mask := ALL_LAYERS) -> (pos, normal: Vec3, node: ^Node, ok: bool) {
	if p3.root != g.root || p3.solid != g.solid_rev { // before the first step, or about something that has just arrived
		away := between_back()
		p3_sync()
		if away { between_put() }
	}
	start := sane(from, FAR_3D)
	way := sane(to - from, FAR_3D)
	if p3.sys == nil || g.edit_mode || way == {} { return }
	what := Filter3{mask = mask}
	for skip := 0;; skip += 1 {
		hit := cast3(start, way, {back_triangles = 1}, what)
		r := hit.body != NO_BODY ? rec3_of(hit.body) : nil
		if r == nil { return }
		pos = start + way * hit.fraction
		Body_GetWorldSpaceSurfaceNormal(r.body, hit.sub_shape, pos, &normal)
		if vdot(normal, way) > 0 { normal = -normal } // the back of a triangle
		if between_away(r.node) { // what it starts in, or runs into, is where it is seen
			at, _ := pose3_of(r)
			off := mat_col(node_global_matrix3(r.node), 3) - at
			if skip < len(what.but) {
				if h := cast3(start - off, way, {convex_is_solid = true}, {mask = mask, only = r}); h.body != NO_BODY && h.fraction == 0 { what.but[skip] = r; continue }
			}
			pos += off
		}
		return pos, normal, r.node, true
	}
}

physics3d_gravity :: proc() -> Vec3 { return p3.gravity }

physics3d_set_gravity :: proc(v: Vec3) {
	if v == p3.gravity { return }
	p3.gravity = sane(v, BIG_3D)
	if p3.sys == nil { return }
	PhysicsSystem_SetGravity(p3.sys, p3.gravity)
	for r in p3.recs { if r.node != nil && r.mode == .Dynamic { wake(r) } }
}

}
