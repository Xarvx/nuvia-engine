package engine

import "base:runtime"
import "core:math"
import "core:slice"
import ks "../kscript"
import b2 "vendor:box2d"

// Physics2D on Box2D (vendor:box2d). Same model and names as the 3D side (physics3d.odin):
//   Shape2D / ColorRect / Sprite2D / AnimatedSprite2D whose `body` is "static", "dynamic" or "kinematic" *is* the body,
//     with its form taken from its own shape and size (as Mesh3D).
//   Walker2D - a capsule standing on its feet that you steer by setting `velocity` (as Walker3D; walker2d.odin).
//   Zone2D   - tells you which bodies are inside (as Zone3D; zone2d.odin).
//   TileMap  - its solid tiles are static geometry.
//   Joint2D  - ties two of them (joint2d.odin).
// Box2D comes from `vendor:box2d`. Windows and macOS ship its library with Odin; on Linux and Android build it once
// (tools/box2d/README.md).
//
// Each node with a body has a record (`Node.rec2`) with what Box2D knows of it. Twice in each step, before the scripts and before
// Box2D, every record is compared with its node and Box2D hears what is different. The body is not made again: its speed, its
// joints and what it touches stay. Everything goes in the order of the tree, so that the same game always does the same.

PHYSICS2D_AVAILABLE :: true

LENGTH_UNITS :: 100 // pixels per Box2D meter
STEP_TIME :: f32(1) / PHYSICS_FPS
FAR_2D    :: 5e6 // nobody goes further than this from the origin
BIG_2D    :: 1e6 // nothing is bigger, nor faster in a second

Rec2 :: struct {
	node:  ^Node, // nil = it is over; its memory goes in the next p2_sync
	body:  b2.BodyId,
	mode:  Body_Mode, // a map is static and a walker kinematic
	seen:  int,
	place: int,       // in p2.recs

	// what Box2D knows
	form:  Form2,
	mass, friction, bounce, gravity_scale: f32,
	lock:  bool,
	layer, mask: u32,
	tiles: [dynamic]Tile_Shape, // TileMap

	// how the node was when both were in the same place: a difference is that a script moved it, or what it is in
	pos:   Vec2,
	rot:   f32,
	scale: Vec2,
	above: Transform2D,
	at:    Vec2, // that place in the world. Not of the dynamic ones: Box2D knows it
	turn:  f32,  // radians
	going: enum u8 { Still, Going, There }, // kinematic: it goes to `at` during the next step / it is there, and keeps the speed until the next one
	from:  b2.Transform, // where it goes from. Only while the walkers move
	moved: bool, // dynamic: in this step
	stray: bool, // dynamic: what it is in moved, and it did not
	twin:  bool, // dynamic: it is exactly where another one is
	met:   struct { step, count: int }, // how many others it met in that step
	mark:  int,  // touch_now
	found: int,  // physics2d_near: its place among the ones it has seen, plus one

	// Walker2D
	carry:    Vec2,      // speed of the platform it stands on, or jumped from
	floor:    b2.BodyId, // what it stands on
	touching: []^Node,   // what it touches after its step
}

// What the shapes of a body are made from.
Form2 :: struct {
	outline: Outline2D,
	rev:     int,       // of its points, or of the cells of a map
	center, size: Vec2, // before its scale. Walker2D: radius and height. TileMap: the size of a cell
	x, y:    Vec2,      // the axes of the node as its body has them: scale, mirror and slant. The body itself only turns
}

Tile_Shape :: struct { using rect: Tile_Rect, shape: b2.ShapeId }

P2 :: struct {
	world:   b2.WorldId,
	ready:   bool,
	gravity: Vec2,
	recs:    [dynamic]^Rec2, // in the order of the tree
	joints:  [dynamic]^Joint_Rec,
	ground:  b2.BodyId,      // what the joints without a `b` hang from
	root:    ^Node,          // the tree they were made from
	rev:     int,
	solid:   int,            // the last `solid_rev` it knows
	epoch:   int,
	look:    [dynamic]^Node, // they are not what they were: who touches them has to be looked at again after the step
	step:    int,
	marks:   int,
	contacts: [dynamic]b2.ContactData, // room for contacts2d_of
	room:    int,            // how many more pairs of shapes can meet
}
p2 := P2{gravity = {0, GRAVITY_2D}}

physics2d_trace :: proc() {
	for r in p2.recs { if r.node != nil { ks.gc_mark_value(&r.node.native) } }
	for r in p2.joints { joint_trace(r.node, &r.ends) }
	for n in p2.look { ks.gc_mark_value(&n.native) }
}

body2d_capable :: proc(n: ^Node) -> bool { return n.kind in KINDS_BODY2D }
body2d_kind :: proc(n: ^Node) -> bool { return n.kind in KINDS_BODY2D && n.body != .None }

// Local-space rectangle (offset of its centre, size) used as the shape of a body node.
body2d_rect :: proc(n: ^Node) -> (center, size: Vec2) {
	#partial switch n.kind {
	case .ColorRect:
		return dir_flip(n.size * 0.5), n.size // drawn upwards from its position with an upward axis
	case .Shape2D:
		return {}, n.size
	case .Sprite2D:
		s := n.size
		if s == {} { s = n.texture != nil ? n.texture.size : Vec2{32, 32} }
		return n.centered ? Vec2{} : dir_flip(s * 0.5), s
	case .AnimatedSprite2D:
		s := sprite_cell_size(n)
		return n.centered ? Vec2{} : dir_flip(s * 0.5), s
	}
	return {}, {32, 32}
}

// Nodes with `layer` and `mask` that mean something right now (the editor shows them, the scene keeps them).
has_layers :: proc(n: ^Node) -> bool {
	#partial switch n.kind {
	case .Walker2D, .Zone2D, .TileMap, .Walker3D, .Zone3D: return true
	case .Mesh3D: return n.body != .None
	}
	return body2d_kind(n)
}

// ---------------- places ----------------

// What the children of `parent` are in, worked out once for all the ones that come one after another.
Above :: struct {
	parent: ^Node,
	known:  bool,
	out:    bool, // `overlay`: it does not matter
	inside: bool, // `parent` is a 2D node
	t:      Transform2D,
}

above_of :: proc(a: ^Above, n: ^Node) -> Transform2D {
	if !a.known || a.parent != n.parent || a.out != n.overlay {
		a.known, a.parent, a.out = true, n.parent, n.overlay
		a.inside = held_flat(n)
		a.t = a.inside ? node_global_transform(n.parent) : TRANSFORM_IDENTITY
	}
	return a.t
}

// Exact versions of b2.MakeRot / b2.Rot_GetAngle, which approximate (a box at 30 degrees would read back as 30.03).
rot_of :: proc(a: f32) -> b2.Rot { return a == 0 ? {1, 0} : {c = math.cos(a), s = math.sin(a)} }
angle_of :: proc(q: b2.Rot) -> f32 { return math.atan2(q.s, q.c) }

// The same angle (radians) between -PI and PI.
wrap_angle :: proc(a: f32) -> f32 { return a - 2 * math.PI * math.round(a / (2 * math.PI)) }

// Puts a node there: its local transform is worked out from what it is in. If that is so large, or so small, that no number says it, it stays.
node2d_put :: proc(n: ^Node, p: Vec2, q: b2.Rot, up: ^Above) {
	t := above_of(up, n)
	p, axis := p, Vec2{q.c, q.s}
	if up.inside {
		back := transform_inverse(t)
		p, axis = transform_xform(back, p), transform_xform_basis(back, axis)
	}
	if n.scale.x < 0 { axis = -axis } // it is the x axis of the body, which a mirrored node has backwards
	at, turn := local_flip(p, up.inside), angle_flip(math.atan2(axis.y, axis.x)) / DEG
	if at - at == {} { n.position = at }
	if turn - turn == 0 { n.rotation = turn }
}

// Where a node is in the world, how its body is turned, and the axes that its shape has then.
@(private = "file")
place2 :: proc(n: ^Node, above: Transform2D) -> (at: Vec2, turn: f32, x, y: Vec2) {
	t := transform_mul(above, node_local_transform(n))
	at = sane(t.o, FAR_2D)
	if n.kind == .Walker2D { return } // always upright, and as big as it says
	turn, x, y = turn_and_axes(t)
	return at, sane(turn, math.PI), sane(x, BIG_2D), sane(y, BIG_2D)
}

// The turn of a transform (radians), and what is left of its axes without it.
turn_and_axes :: proc(t: Transform2D) -> (turn: f32, x, y: Vec2) {
	if t.x.y == 0 && t.x.x > 0 { return 0, t.x, t.y }
	turn = math.atan2(t.x.y, t.x.x)
	c, s := math.cos(turn), math.sin(turn)
	return turn, {math.sqrt(t.x.x * t.x.x + t.x.y * t.x.y), 0}, {c * t.y.x + s * t.y.y, c * t.y.y - s * t.y.x}
}

// ---------------- the world ----------------

@(private = "file")
p2_init :: proc() -> bool {
	if p2.ready { return true }
	b2.SetLengthUnitsPerMeter(LENGTH_UNITS)
	def := b2.DefaultWorldDef()
	def.gravity = p2.gravity
	p2.world = b2.CreateWorld(def)
	b2.World_SetCustomFilterCallback(p2.world, on_meeting2d, nil)
	p2.ready = b2.World_IsValid(p2.world)
	return p2.ready
}

// Tells Box2D what is different in the tree. `last`: the step comes right after. false = there is nothing solid.
@(private = "file")
p2_sync :: proc(last := false) -> bool {
	if g.root == nil || g.edit_mode { return false }
	solid := nodes_of(.Solid_2D)
	if !p2.ready && (len(solid) == 0 || !p2_init()) { return false }
	up: Above
	p2.solid = g.solid_rev
	fresh := p2.root != g.root || p2.rev != g.tree_rev
	if fresh {
		p2.root, p2.rev = g.root, g.tree_rev
		p2.epoch += 1
		for n in solid { if n.rec2 != nil { n.rec2.seen = p2.epoch } }
		was := make([]^Rec2, len(p2.recs), context.temp_allocator)
		copy(was, p2.recs[:])
		clear(&p2.recs) // first go the ones that are not there any more; then come the new ones
		for r in was { if r.seen != p2.epoch || r.node == nil { rec2_drop(r); delete(r.tiles); free(r) } }
		for n in solid {
			if n.rec2 == nil { rec2_make(n, &up); n.rec2.seen = p2.epoch }
			n.rec2.place = len(p2.recs)
			append(&p2.recs, n.rec2)
		}
	}
	for r in p2.recs { rec2_sync(r, &up, last) }
	joints2d_sync(fresh, last)
	return true
}

// Another scene begins: the same one twice is the same twice, so nothing is left of the one before.
physics2d_reset :: proc() {
	if !p2.ready { return }
	for r in p2.recs { if r.node != nil { return } } // something goes on
	for r in p2.recs { delete(r.tiles); free(r) }
	for r in p2.joints { joint2d_drop(r); free(r) }
	clear(&p2.recs)
	clear(&p2.joints)
	clear(&p2.look)
	b2.DestroyWorld(p2.world)
	p2.world, p2.ground, p2.ready, p2.root = {}, {}, false, nil
}

// Called before the scripts of each step: what they ask (a raycast, who is in a zone) is about how things are now.
physics2d_prepare :: proc() { p2_sync() }

// The node leaves the tree.
physics2d_leave :: proc(n: ^Node) {
	if n.rec2 != nil { rec2_drop(n.rec2) }
	if n.jrec2 != nil { joint2d_drop(n.jrec2) }
}

physics2d_step :: proc(dt: f32) {
	if !p2_sync(last = true) { return }
	walkers2d_step(dt)
	for r in p2.recs { if r.going == .Going { b2.Body_SetTargetTransform(r.body, {p = r.at, q = rot_of(r.turn)}, dt, true) } }
	p2.step += 1
	p2.room = MOST_PAIRS - int(b2.World_GetCounters(p2.world).contactCount)
	b2.World_Step(p2.world, dt, 4)
	if p2.room <= 0 { warn("Physics2D: too many things touch at the same time, some go through others") }
	poses2d_out()
	snapped := joints2d_break()
	// Scripts hear it when everything is already in its place. From here on they can do anything
	touches2d_out()
	for n in snapped { ks.emit_signal(&g.interp, n.sig_finished) }
}

// physics -> nodes
@(private = "file")
poses2d_out :: proc() {
	ev := b2.World_GetBodyEvents(p2.world) // only of the ones that moved
	for e in ev.moveEvents[:ev.moveCount] { if n := cast(^Node)e.userData; n != nil && n.rec2 != nil { n.rec2.moved = true } }
	up: Above
	for r in p2.recs { // one inside another comes after it
		n, moved := r.node, r.moved
		r.moved = false
		if r.going == .Going { r.going = .There }
		if r.mode != .Dynamic { continue }
		if moved && !(tame(b2.Body_GetPosition(r.body), 1e9) && tame(b2.Body_GetLinearVelocity(r.body), 1e6) && tame([1]f32{b2.Body_GetAngularVelocity(r.body)}, 1e6)) { // Box2D would crash with that body
			went_wild(n)
			rec2_drop(r)
			n.velocity, n.spin0.z = {}, 0
			p2.rev, p2.solid = -1, -1 // it has another one in the next step
			continue
		}
		if r.twin { // two circles with the same centre have nowhere to go: a hair to one side is enough
			r.twin = false
			b2.Body_SetTransform(r.body, b2.Body_GetPosition(r.body) + b2.RotateVector(b2.MakeRot(f32(r.place) * 2.4), {0.05, 0}), b2.Body_GetRotation(r.body))
			for s in shapes_of(r) { b2.Shape_SetFilter(s, {}); b2.Shape_SetFilter(s, filter_of(n)) } // Box2D would go on with what it found when they met
		}
		t := above_of(&up, n)
		if !moved && !r.stray && t == r.above { continue }
		r.stray = false
		body := b2.Body_GetTransform(r.body)
		between_note(n, true)
		node2d_put(n, body.p, body.q, &up)
		r.pos, r.rot, r.above = n.position, n.rotation, t
	}
}

// ---------------- who touches whom ----------------

@(private = "file")
Touch_Pair :: struct { a, b: ^Node, at: [2]int, on: bool }

// Box2D says which pairs of shapes have news. A node can have many shapes: each pair of nodes is looked at, and then told.
@(private = "file")
touches2d_out :: proc() {
	pairs := make([dynamic]Touch_Pair, context.temp_allocator)
	add :: proc(pairs: ^[dynamic]Touch_Pair, a, b: ^Node) {
		if a == nil || b == nil || a.kind == .Walker2D || b.kind == .Walker2D { return } // walkers find it out by themselves
		place :: proc(n: ^Node) -> int { return n.rec2 != nil ? n.rec2.place : -1 }
		p := Touch_Pair{a = a, b = b, at = {place(a), place(b)}}
		if p.at.x > p.at.y { p = {a = b, b = a, at = p.at.yx} }
		append(pairs, p)
	}
	whose :: proc(s: b2.ShapeId) -> ^Node { return b2.Shape_IsValid(s) ? cast(^Node)b2.Shape_GetUserData(s) : nil }
	ev := b2.World_GetContactEvents(p2.world)
	for e in ev.beginEvents[:ev.beginCount] { add(&pairs, whose(e.shapeIdA), whose(e.shapeIdB)) }
	for e in ev.endEvents[:ev.endCount] { add(&pairs, whose(e.shapeIdA), whose(e.shapeIdB)) }
	for n in p2.look { for o in n.near { add(&pairs, n, o) } }
	clear(&p2.look)
	slice.stable_sort_by(pairs[:], proc(p, q: Touch_Pair) -> bool { return p.at.x < q.at.x || (p.at.x == q.at.x && p.at.y < q.at.y) })
	for from := 0; from < len(pairs); {
		to := from + 1
		for to < len(pairs) && pairs[to].a == pairs[from].a { to += 1 }
		touch_now(pairs[from:to])
		from = to
	}

	Walker :: struct { node: ^Node, now: []^Node }
	walkers := make([dynamic]Walker, context.temp_allocator)
	for r in p2.recs { if r.node != nil && r.node.kind == .Walker2D { append(&walkers, Walker{r.node, walker2d_near(r)}) } }

	for p in pairs { touch_tell(p.a, p.b, p.on) }
	for w in walkers { near_now(w.node, w.now) }
}

// Which of these pairs touch now. All of them are of the same `a`: when they are many, what it touches is looked at only once.
@(private = "file")
touch_now :: proc(run: []Touch_Pair) {
	r := run[0].a.rec2
	if r == nil { return }
	if len(run) < 4 { for &p in run { p.on = bodies_touch(p.a, p.b) }; return }
	p2.marks += 1
	for c in contacts2d_of(r.body) {
		for s in ([2]b2.ShapeId{c.shapeIdA, c.shapeIdB}) { if n := cast(^Node)b2.Shape_GetUserData(s); n != nil && n.rec2 != nil { n.rec2.mark = p2.marks } }
	}
	for &p in run { p.on = p.b.rec2 != nil && p.b.rec2.mark == p2.marks }
}

// They are good until it is asked again.
contacts2d_of :: proc(body: b2.BodyId) -> []b2.ContactData {
	most := int(b2.Body_GetContactCapacity(body))
	if most <= 0 { return nil }
	if len(p2.contacts) < most { resize(&p2.contacts, most) }
	return b2.Body_GetContactData(body, p2.contacts[:most])
}

@(private = "file")
bodies_touch :: proc(a, b: ^Node) -> bool {
	if a.rec2 == nil || b.rec2 == nil { return false }
	few, other := a.rec2.body, b.rec2.body
	if b2.Body_GetContactCapacity(other) < b2.Body_GetContactCapacity(few) { few, other = other, few }
	for c in contacts2d_of(few) { if b2.Shape_GetBody(c.shapeIdA) == other || b2.Shape_GetBody(c.shapeIdB) == other { return true } }
	return false
}

// It is not what it was: after the step, who touches it is looked at again.
@(private = "file")
look_again :: proc(n: ^Node) { if len(n.near) > 0 && n.in_tree && !node_in(p2.look[:], n) { append(&p2.look, n) } }

// ---------------- a body ----------------

// Collision layers: Box2D filters are 64 bits. The low 32 are the user's layers; bit 62 is ours. Every shape except a walker's has
// it in its mask, and the mover queries with it, so walkers ignore each other (and themselves) while still honouring their own
// `mask`. Two bodies collide when each one's mask holds the other's layer.
MOVER_BIT :: u64(1) << 62

@(private = "file")
filter_of :: proc(n: ^Node) -> b2.Filter { return {categoryBits = u64(n.layer), maskBits = u64(n.mask) | (n.kind == .Walker2D ? 0 : MOVER_BIT)} }

// Pairs of shapes that are near each other, at the same time. In 3D they are the same. With more, a step takes too long to play; and with
// millions (a scene that puts itself inside again and again), Box2D asks for more memory than there is and falls.
@(private = "file") MOST_PAIRS :: 65536

// Box2D asks it when two shapes come near for the first time, or again.
@(private = "file")
on_meeting2d :: proc "c" (a, b: b2.ShapeId, _: rawptr) -> bool {
	if p2.room <= 0 || !they_meet(a, b) { return false }
	p2.room -= 1
	return true
}

// A thousand bodies born at the same point would be half a million pairs, and seconds without a frame: of the ones that are in its very
// middle, each one meets a few in every step, and that is enough to push them apart. In a pile where each one has its place, all of them
// count.
@(private = "file")
they_meet :: proc "contextless" (a, b: b2.ShapeId) -> bool {
	MOST :: 8
	of :: proc "contextless" (s: b2.ShapeId) -> ^Rec2 { n := cast(^Node)b2.Shape_GetUserData(s); return n != nil ? n.rec2 : nil }
	x, y := of(a), of(b)
	if x == nil || y == nil || (x.mode != .Dynamic && y.mode != .Dynamic) { return true }
	d := b2.Body_GetPosition(x.body) - b2.Body_GetPosition(y.body)
	far := abs(d.x) + abs(d.y)
	if far < 0.001 {
		later := x.mode == .Dynamic && (y.mode != .Dynamic || x.place > y.place) ? x : y
		later.twin = true
	}
	thin :: proc "contextless" (r: ^Rec2) -> f32 { return min(abs(r.form.size.x * r.form.x.x), abs(r.form.size.y * r.form.y.y)) }
	if x.mode != .Dynamic || y.mode != .Dynamic || far > min(thin(x), thin(y)) * 0.9 { return true }
	for r in ([2]^Rec2{x, y}) { if r.met.step != p2.step { r.met = {p2.step, 0} } }
	if x.met.count >= MOST || y.met.count >= MOST { return false }
	x.met.count += 1
	y.met.count += 1
	return true
}

@(private = "file")
shape_def :: proc(n: ^Node) -> b2.ShapeDef {
	d := b2.DefaultShapeDef()
	d.density = 1 // then mass_out
	d.updateBodyMass = false
	d.material.friction, d.material.restitution = n.friction, n.bounce
	if n.kind not_in KINDS_BODY2D { d.material.friction, d.material.restitution = 0.6, 0 }
	d.enableContactEvents = true
	d.invokeContactCreation = true // so that what is resting finds what is put under it
	d.userData = rawptr(n)
	d.filter = filter_of(n)
	d.enableCustomFiltering = n.kind in KINDS_BODY2D
	return d
}

@(private = "file")
shapes_of :: proc(r: ^Rec2) -> []b2.ShapeId { return b2.Body_GetShapes(r.body, make([]b2.ShapeId, b2.Body_GetShapeCount(r.body), context.temp_allocator)) }

@(private = "file")
mode_of :: proc(n: ^Node) -> Body_Mode { return n.kind == .TileMap ? .Static : n.kind == .Walker2D ? .Kinematic : n.body }

@(private = "file")
type_of :: proc(m: Body_Mode) -> b2.BodyType { return m == .Dynamic ? .dynamicBody : m == .Kinematic ? .kinematicBody : .staticBody }

// All but its axes.
@(private = "file")
form_of :: proc(n: ^Node) -> (f: Form2) {
	#partial switch n.kind {
	case .Walker2D: f.size = {n.radius, n.height}
	case .TileMap:  f.size, f.rev = {max(n.tile_size.x, 1), max(n.tile_size.y, 1)}, n.tm_rev
	case:
		f.outline = n.outline
		if f.outline == .Polygon { f.rev = n.outline_rev }
		f.center, f.size = body2d_rect(n)
	}
	return
}

@(private = "file")
rec2_make :: proc(n: ^Node, up: ^Above) {
	r := new(Rec2)
	n.rec2 = r
	r.node, r.mode = n, mode_of(n)
	r.pos, r.rot, r.scale, r.above = n.position, n.rotation, n.scale, above_of(up, n)
	r.form = form_of(n)
	r.at, r.turn, r.form.x, r.form.y = place2(n, r.above)
	r.friction, r.bounce, r.layer, r.mask = n.friction, n.bounce, n.layer, n.mask
	r.gravity_scale, r.lock = n.gravity_scale, n.lock_rotation

	d := b2.DefaultBodyDef()
	d.type = type_of(r.mode)
	d.position, d.rotation = r.at, rot_of(r.turn)
	d.userData = rawptr(n)
	d.gravityScale, d.motionLocks.angularZ = sane(r.gravity_scale, BIG_2D), r.lock
	r.body = b2.CreateBody(p2.world, d)
	shapes_out(r)
	mass_out(r)
	speed_out(r)
}

@(private = "file")
mass2_of :: proc(n: ^Node) -> f32 { return clamp(n.mass, 0.001, 1e9) }

// The node goes on without a body, or it leaves.
@(private = "file")
rec2_drop :: proc(r: ^Rec2) {
	n := r.node
	if n == nil { return }
	if r.mode == .Dynamic && n.body == .Dynamic { n.velocity, n.spin0.z = physics2d_get_velocity(n), physics2d_get_spin(n) } // it goes on if it comes back
	look_again(n)
	b2.DestroyBody(r.body) // whoever rested on it wakes up
	r.node, n.rec2 = nil, nil
}

// It weighs what `mass` says, whatever its size.
@(private = "file")
mass_out :: proc(r: ^Rec2) {
	r.mass = r.node.mass
	if r.mode != .Dynamic { return }
	b2.Body_UpdateMassFromShapes(r.body)
	d := b2.Body_GetMassData(r.body)
	if !(d.mass > 0) || !(d.rotationalInertia < 1e30) { d = {1, {}, 100} } // squashed flat, or as big as the world
	d.rotationalInertia *= mass2_of(r.node) / d.mass
	d.mass = mass2_of(r.node)
	d.rotationalInertia = max(d.rotationalInertia, d.mass) // like a wheel of a pixel and a half, at least: with less, anything makes it spin like mad
	b2.Body_SetMassData(r.body, d)
}

// The speed it was given when Box2D did not move it yet.
@(private = "file")
speed_out :: proc(r: ^Rec2) {
	n := r.node
	if r.mode != .Dynamic { return }
	b2.Body_SetLinearVelocity(r.body, sane(n.velocity, BIG_2D))
	b2.Body_SetAngularVelocity(r.body, sane(n.spin0.z, BIG_2D) * DEG)
	n.velocity, n.spin0.z = {}, 0
}

@(private = "file")
shapes_out :: proc(r: ^Rec2) {
	n, f, d := r.node, &r.form, shape_def(r.node)
	#partial switch n.kind {
	case .TileMap:  tiles_out(r, d); return
	case .Walker2D: _ = b2.CreateCapsuleShape(r.body, d, walker2d_capsule(n)); return
	}
	middle := sane(f.x * f.center.x + f.y * f.center.y, BIG_2D)
	half := sane(Vec2{abs(f.size.x * f.x.x), abs(f.size.y * f.y.y)} * 0.5, BIG_2D)
	switch {
	case f.outline == .Circle: // as world_pieces has it
		radius := sane(max(abs(f.size.x), abs(f.size.y)) * 0.5 * scale_of({x = f.x, y = f.y}), BIG_2D)
		_ = b2.CreateCircleShape(r.body, d, {center = middle, radius = max(radius, 0.5)})
	case f.outline == .Box && abs(f.y.x) <= 1e-4 * abs(f.y.y):
		_ = b2.CreatePolygonShape(r.body, d, b2.MakeOffsetBox(max(half.x, 0.5), max(half.y, 0.5), middle, b2.MakeRot(0)))
	case f.outline == .Box: // slanted: turned, inside something stretched
		w, h := f.x * f.size.x * 0.5, f.y * f.size.y * 0.5
		_ = polygon_out(r, d, {middle - w - h, middle + w - h, middle + w + h, middle - w + h})
	case:
		for &p in outline_pieces(n, {x = f.x, y = f.y}, 1) { _ = polygon_out(r, d, p.pts[:p.count]) }
	}
	if r.mode == .Static { wake_around(r) }
}

@(private = "file")
polygon_out :: proc(r: ^Rec2, d: b2.ShapeDef, points: []Vec2) -> b2.ShapeId {
	for &p in points { p = sane(p, BIG_2D) }
	hull := b2.ComputeHull(points)
	return hull.count >= 3 ? b2.CreatePolygonShape(r.body, d, b2.MakePolygon(hull, 0)) : {}
}

// Only what is different from what there was: a hole in a large map does not touch the rest of it.
@(private = "file")
tiles_out :: proc(r: ^Rec2, d: b2.ShapeDef) {
	old, now := r.tiles, tm_solid_rects(r.node)
	defer delete(old)
	gone :: proc(t: Tile_Shape) { if b2.Shape_IsValid(t.shape) { b2.DestroyShape(t.shape, false) } }
	r.tiles = make([dynamic]Tile_Shape, 0, len(now))
	i := 0
	for rect in now {
		for ; i < len(old) && tile_rect_before(old[i], rect); i += 1 { gone(old[i]) }
		if i < len(old) && old[i].rect == rect { append(&r.tiles, old[i]); i += 1; continue }
		corners := tile_corners(r, rect)
		append(&r.tiles, Tile_Shape{rect, polygon_out(r, d, corners[:])})
		wake_in(r, corners[:])
	}
	for ; i < len(old); i += 1 { gone(old[i]) }
}

@(private = "file")
tile_corners :: proc(r: ^Rec2, rect: Tile_Rect) -> [4]Vec2 {
	lo, hi := Vec2{f32(rect.lo.x), f32(rect.lo.y)} * r.form.size, Vec2{f32(rect.hi.x + 1), f32(rect.hi.y + 1)} * r.form.size
	out := [4]Vec2{lo, {hi.x, lo.y}, hi, {lo.x, hi.y}}
	for &c in out { c = r.form.x * c.x + r.form.y * c.y }
	return out
}

// script -> physics
@(private = "file")
rec2_sync :: proc(r: ^Rec2, up: ^Above, last := false) {
	n, walker := r.node, r.node.kind == .Walker2D
	above := above_of(up, n)
	form := form_of(n)
	form.x, form.y = r.form.x, r.form.y
	moved := n.position != r.pos || (n.rotation != r.rot && !walker) // by a script
	at, turn, follows := r.at, r.turn, above != r.above
	if moved || follows || n.scale != r.scale { // or by what it is in, or it is another size
		x, y: Vec2
		at, turn, x, y = place2(n, above)
		// inside something that turns they are never exactly the same: the last digits do not make it another shape
		same :: proc(a, b: Vec2) -> bool { return abs(a.x - b.x) <= 1e-4 * max(1, abs(a.x)) && abs(a.y - b.y) <= 1e-4 * max(1, abs(a.y)) }
		if !same(x, form.x) || !same(y, form.y) { form.x, form.y = x, y }
		if follows && !moved { r.stray = true }
		if walker && n.position.y != r.pos.y { n.velocity.y = 0 } // it was put somewhere else: it does not go on falling
		r.pos, r.rot, r.scale, r.above = n.position, n.rotation, n.scale, above
	}

	if mode := mode_of(n); mode != r.mode {
		r.mode, r.going = mode, .Still
		b2.Body_SetType(r.body, type_of(mode))
		b2.Body_SetLinearVelocity(r.body, {})
		b2.Body_SetAngularVelocity(r.body, 0)
		mass_out(r)
		speed_out(r)
		look_again(n)
	}
	if n.layer != r.layer || n.mask != r.mask {
		r.layer, r.mask = n.layer, n.mask
		for s in shapes_of(r) { b2.Shape_SetFilter(s, filter_of(n)) }
		b2.Body_SetAwake(r.body, true)
		wake_around(r)
		look_again(n)
	}
	if form != r.form {
		if other := r.form; n.kind != .TileMap || form.size != other.size || form.x != other.x || form.y != other.y {
			for s in shapes_of(r) { b2.DestroyShape(s, false) }
			clear(&r.tiles)
		}
		r.form = form
		shapes_out(r)
		mass_out(r)
		b2.Body_SetAwake(r.body, true)
		look_again(n)
	}
	if n.friction != r.friction || n.bounce != r.bounce {
		r.friction, r.bounce = n.friction, n.bounce
		if n.kind in KINDS_BODY2D { for s in shapes_of(r) { b2.Shape_SetFriction(s, n.friction); b2.Shape_SetRestitution(s, n.bounce) } }
		b2.Body_SetAwake(r.body, true)
		b2.Body_WakeTouching(r.body)
	}
	if n.gravity_scale != r.gravity_scale {
		r.gravity_scale = n.gravity_scale
		b2.Body_SetGravityScale(r.body, sane(n.gravity_scale, BIG_2D))
		b2.Body_SetAwake(r.body, true)
	}
	if n.lock_rotation != r.lock {
		r.lock = n.lock_rotation
		b2.Body_SetMotionLocks(r.body, {angularZ = r.lock})
		mass_out(r)
		b2.Body_SetAwake(r.body, true)
	}
	if n.mass != r.mass { mass_out(r) }

	#partial switch r.mode {
	case .Static:
		if at == r.at && turn == r.turn { return }
		b2.Body_WakeTouching(r.body)
		body2d_put(r, at, turn)
		wake_around(r)
	case .Kinematic:
		if walker { if moved || follows { walker2d_put(r, at) } } else { kinematic2d_go(r, at, turn, last) } // the steps of a walker are in walker2d_step
	case .Dynamic:
		if moved { body2d_put(r, at, turn); b2.Body_SetAwake(r.body, true); r.stray = false }
	}
}

// Puts a body somewhere else, still.
body2d_put :: proc(r: ^Rec2, at: Vec2, turn: f32) {
	r.at, r.turn, r.going = at, turn, .Still
	b2.Body_SetTransform(r.body, at, rot_of(turn))
	if r.mode == .Static { return }
	b2.Body_SetLinearVelocity(r.body, {})
	b2.Body_SetAngularVelocity(r.body, 0)
}

LEAP_TURN :: f32(1) // radians in a step. The same as LEAP_2D (between.odin), with what it turns

// A kinematic body goes there during the next step, pushing what it finds. When there is nowhere else to go it stops.
kinematic2d_go :: proc(r: ^Rec2, at: Vec2, turn: f32, last: bool) {
	if at == r.at && turn == r.turn {
		if r.going == .There && last { body2d_put(r, at, turn) }
		return
	}
	// The ones on it have to notice, and Box2D does not begin to move a body that sleeps if it goes slowly
	b2.Body_SetAwake(r.body, true)
	b2.Body_WakeTouching(r.body)
	if linalg_len(at - r.at) > LEAP_2D * STEP_TIME || abs(wrap_angle(turn - r.turn)) > LEAP_TURN {
		body2d_put(r, at, turn)
		wake_around(r)
		return
	}
	r.at, r.turn, r.going = at, turn, .Going
}

// How fast the point of a body that is there goes in this step.
speed2_at :: proc(body: b2.BodyId, at: Vec2, dt: f32) -> Vec2 {
	if !b2.Body_IsValid(body) { return {} }
	if b2.Body_GetType(body) == .dynamicBody { return b2.Body_GetWorldPointVelocity(body, at) }
	n := cast(^Node)b2.Body_GetUserData(body)
	if n == nil || n.rec2 == nil || n.rec2.going != .Going { return {} }
	r := n.rec2
	return (b2.TransformPoint({p = r.at, q = rot_of(r.turn)}, b2.InvTransformPoint(r.from, at)) - at) / dt // exactly there
}

// The walkers move before the rest, and what is moved by hand has to be for them where it will be after this step. If not, a lift that goes
// down would be in their way.
@(private = "file")
walkers2d_step :: proc(dt: f32) {
	any := false
	for r in p2.recs { if r.node.kind == .Walker2D { any = true; break } }
	if !any { return }
	for r in p2.recs { if r.going == .Going { r.from = b2.Body_GetTransform(r.body); b2.Body_SetTransform(r.body, r.at, rot_of(r.turn)) } }
	for r in p2.recs { if r.node.kind == .Walker2D { walker2d_step(r, dt) } }
	for r in p2.recs { if r.going == .Going && r.node.kind != .Walker2D { b2.Body_SetTransform(r.body, r.from.p, r.from.q) } }
}

// Wakes the bodies that are where this one is now: the ones that sleep do not notice what is put there.
@(private = "file")
wake_around :: proc(r: ^Rec2) {
	if r.node.kind == .TileMap {
		for t in r.tiles { corners := tile_corners(r, t); wake_in(r, corners[:]) }
		return
	}
	for &p in world_pieces(r.node) { lo, hi := piece_box(&p); wake_box(lo, hi) }
}

// The same, around some points of the body.
@(private = "file")
wake_in :: proc(r: ^Rec2, points: []Vec2) {
	q := rot_of(r.turn)
	lo, hi := Vec2(max(f32)), Vec2(min(f32))
	for p in points {
		w := r.at + Vec2{q.c * p.x - q.s * p.y, q.s * p.x + q.c * p.y}
		lo, hi = {min(lo.x, w.x), min(lo.y, w.y)}, {max(hi.x, w.x), max(hi.y, w.y)}
	}
	wake_box(lo, hi)
}

@(private = "file")
wake_box :: proc(lo, hi: Vec2) {
	found := make([dynamic]b2.BodyId, context.temp_allocator)
	collect :: proc "c" (shape: b2.ShapeId, user: rawptr) -> bool {
		context = runtime.default_context()
		body := b2.Shape_GetBody(shape)
		if b2.Body_GetType(body) == .dynamicBody && !b2.Body_IsAwake(body) { append((^[dynamic]b2.BodyId)(user), body) }
		return true
	}
	_ = b2.World_OverlapAABB(p2.world, {}, {sane(lo - 2, FAR_2D * 1.5), sane(hi + 2, FAR_2D * 1.5)}, {categoryBits = max(u64), maskBits = max(u64)}, collect, &found)
	for body in found { b2.Body_SetAwake(body, true) }
}

// ---------------- what scripts ask ----------------

// The record of a body that Box2D moves. If a script has just put it somewhere, or changed it, that goes first.
@(private = "file")
dynamic2d :: proc(n: ^Node) -> ^Rec2 {
	r := n.rec2
	if r == nil || n.body != .Dynamic || r.mode != .Dynamic { return nil }
	if !between_untouched(n) && (n.position != r.pos || n.rotation != r.rot) { up: Above; rec2_sync(r, &up) }
	return r
}

physics2d_push :: proc(n: ^Node, v: Vec2) {
	if r := dynamic2d(n); r != nil {
		b2.Body_SetLinearVelocity(r.body, sane(b2.Body_GetLinearVelocity(r.body) + v / mass2_of(n), BIG_2D))
		b2.Body_SetAwake(r.body, true)
	} else if n.rec2 == nil || n.body == .Dynamic { give(n, &n.velocity, n.velocity + v / mass2_of(n)) } // it will have a body in the next step
}

physics2d_get_velocity :: proc(n: ^Node) -> Vec2 { return n.rec2 != nil && n.rec2.mode == n.body ? b2.Body_GetLinearVelocity(n.rec2.body) : n.velocity }

physics2d_set_velocity :: proc(n: ^Node, v: Vec2) {
	if r := dynamic2d(n); r != nil { b2.Body_SetLinearVelocity(r.body, sane(v, BIG_2D)); b2.Body_SetAwake(r.body, true) } else { n.velocity = v }
}

// In degrees per second.
physics2d_get_spin :: proc(n: ^Node) -> f32 { return n.rec2 != nil && n.rec2.mode == n.body ? b2.Body_GetAngularVelocity(n.rec2.body) / DEG : n.spin0.z }

physics2d_set_spin :: proc(n: ^Node, v: f32) {
	if r := dynamic2d(n); r != nil { b2.Body_SetAngularVelocity(r.body, sane(v, BIG_2D) * DEG); b2.Body_SetAwake(r.body, true) } else { n.spin0.z = v }
}

// How far it is seen from where its body is, between two steps.
@(private = "file")
seen_off2 :: proc(n: ^Node, shape: b2.ShapeId) -> Vec2 {
	return between_away(n) ? node_global_transform(n).o - b2.Body_GetPosition(b2.Shape_GetBody(shape)) : {}
}

// Before a question that is not asked between two steps: before the first one, or about something that has just arrived.
@(private = "file")
p2_up_to_date :: proc() {
	if p2.root == g.root && p2.solid == g.solid_rev { return }
	away := between_back()
	p2_sync()
	if away { between_put() }
}

// What is solid around a place, the nearest first: the ones that have some of them less than `reach` away.
physics2d_near :: proc(place: Vec2, reach: f32, mask := ALL_LAYERS) -> []^Node {
	p2_up_to_date()
	if !p2.ready || g.edit_mode || place - place != {} || !(reach >= 0) { return nil }
	Look :: struct { ctx: runtime.Context, at: Vec2, reach: f32, mask: u32, found: [dynamic]Near }
	see :: proc "c" (shape: b2.ShapeId, user: rawptr) -> bool {
		look := (^Look)(user)
		context = look.ctx
		n := cast(^Node)b2.Shape_GetUserData(shape)
		if n == nil || n.rec2 == nil || n.layer & look.mask == 0 || node_gone(n) { return true }
		at := look.at - seen_off2(n, shape) // it is where it is seen
		far := b2.Shape_TestPoint(shape, at) ? 0 : linalg_len(at - b2.Shape_GetClosestPoint(shape, at))
		if far > look.reach { return true }
		if n.rec2.found > 0 { near := &look.found[n.rec2.found - 1]; near.far = min(near.far, far); return true } // another part of the same one
		append(&look.found, Near{n, far, linalg_len(at - b2.Body_GetPosition(b2.Shape_GetBody(shape)))})
		n.rec2.found = len(look.found)
		return true
	}
	look := Look{context, sane(place, FAR_2D), sane(reach, BIG_2D), mask, make([dynamic]Near, context.temp_allocator)}
	box := look.reach + (g.between.on ? LEAP_2D * STEP_TIME : 0) + 0.01
	_ = b2.World_OverlapAABB(p2.world, look.at, {-box, box}, {categoryBits = max(u64), maskBits = max(u64)}, see, &look)
	for near in look.found { near.node.rec2.found = 0 }
	return nearest_first(look.found[:])
}

// The first thing on the way, but for the one it starts in.
physics2d_raycast :: proc(from, to: Vec2, mask := ALL_LAYERS) -> (pos, normal: Vec2, node: ^Node, ok: bool) {
	p2_up_to_date()
	start := sane(from, FAR_2D)
	way := sane(to - from, FAR_2D)
	if !p2.ready || g.edit_mode || way == {} { return }
	Hit :: struct { mask: u32, start, pos, normal: Vec2, node: ^Node }
	nearest :: proc "c" (shape: b2.ShapeId, point, normal: Vec2, fraction: f32, user: rawptr) -> f32 {
		context = runtime.default_context()
		n := cast(^Node)b2.Shape_GetUserData(shape)
		h := (^Hit)(user)
		if fraction == 0 || n == nil || n.layer & h.mask == 0 || node_gone(n) { return -1 }
		off := seen_off2(n, shape) // what it starts in, or runs into, is where it is seen
		if off != {} && b2.Shape_TestPoint(shape, h.start - off) { return -1 }
		h.pos, h.normal, h.node = point + off, normal, n
		return fraction
	}
	hit := Hit{mask = mask, start = start}
	_ = b2.World_CastRay(p2.world, start, way, {categoryBits = max(u64), maskBits = max(u64)}, nearest, &hit)
	return hit.pos, hit.normal, hit.node, hit.node != nil
}

physics2d_gravity :: proc() -> Vec2 { return p2.gravity }

physics2d_set_gravity :: proc(v: Vec2) {
	if v == p2.gravity { return }
	p2.gravity = sane(v, BIG_2D)
	if !p2.ready { return }
	b2.World_SetGravity(p2.world, p2.gravity)
	for r in p2.recs { if r.node != nil && r.mode == .Dynamic { b2.Body_SetAwake(r.body, true) } }
}
