package engine

import "core:math"
import ks "../kscript"
import b2 "vendor:box2d"

// Physics2D on Box2D (vendor:box2d). Same idea as the 3D side: a ColorRect / Sprite2D / AnimatedSprite2D whose `body` is
// "static", "dynamic" or "kinematic" *is* the body, with its shape taken from its own size ("box") or "circle".
// Everything else that is solid takes part too, so dynamic bodies collide with it:
//   StaticBody2D (+ its CollisionShape2D children), TileMap solid tiles  -> static geometry
//   CharacterBody2D (+ shapes)                                           -> kinematic body that follows the node
// Box2D comes from `vendor:box2d`. Windows and macOS ship its library with Odin; on Linux and Android build it once
// (tools/box2d/README.md).
// Character movement (move_and_slide) is Box2D's capsule mover: it casts and slides the character against static
// geometry, tiles, slopes and bodies, and pushes dynamic bodies it walks into.

PHYSICS2D_AVAILABLE :: true

body2d_kind :: proc(n: ^Node) -> bool {
	#partial switch n.kind {
	case .ColorRect, .Sprite2D, .AnimatedSprite2D: return n.body != .None
	}
	return false
}

// Local-space rectangle (offset of its centre, size) used as the shape of a body node.
body2d_rect :: proc(n: ^Node) -> (center, size: Vec2) {
	#partial switch n.kind {
	case .ColorRect:
		return n.size * 0.5, n.size
	case .Sprite2D:
		s := n.size
		if s == {} { s = n.texture != nil ? n.texture.size : Vec2{32, 32} }
		return n.centered ? Vec2{} : s * 0.5, s
	case .AnimatedSprite2D:
		s := sprite_cell_size(n)
		return n.centered ? Vec2{} : s * 0.5, s
	}
	return {}, {32, 32}
}

body2d_capable :: proc(n: ^Node) -> bool {
	#partial switch n.kind {
	case .ColorRect, .Sprite2D, .AnimatedSprite2D: return true
	}
	return false
}

// KScript properties of a 2D body node (ColorRect / Sprite2D / AnimatedSprite2D with `body`).
body2d_get_prop :: proc(n: ^Node, name: string) -> (ks.Value, bool) {
	switch name {
	case "body": return BODY_NAMES[n.body], true
	case "mass": return f64(n.mass), true
	case "friction": return f64(n.friction), true
	case "bounce": return f64(n.bounce), true
	case "gravity_scale": return f64(n.gravity_scale), true
	case "lock_rotation": return n.lock_rotation, true
	case "spin": return f64(physics2d_get_spin(n)), true
	case "shape": return n.shape == .Sphere ? "circle" : "box", true
	case "velocity": return ks.Vec2(physics2d_get_velocity(n)), true
	case "touched", "untouched":
		if n.sig_entered == nil { n.sig_entered, n.sig_exited = ks.new_signal("touched"), ks.new_signal("untouched") }
		return name == "touched" ? n.sig_entered : n.sig_exited, true
	}
	return nil, false
}

body2d_set_prop :: proc(n: ^Node, name: string, v: ks.Value) -> bool {
	switch name {
	case "body": if s, ok := v.(string); ok { for nm, m in BODY_NAMES { if nm == s { n.body = m; return true } } }
	case "mass": if f, ok := ks.to_f64(v); ok && f > 0 { n.mass = f32(f); return true }
	case "friction": if f, ok := ks.to_f64(v); ok && f >= 0 { n.friction = f32(f); return true }
	case "bounce": if f, ok := ks.to_f64(v); ok && f >= 0 { n.bounce = f32(min(f, 1)); return true }
	case "gravity_scale": if f, ok := ks.to_f64(v); ok { n.gravity_scale = f32(f); return true }
	case "lock_rotation": if b, ok := v.(bool); ok { n.lock_rotation = b; return true }
	case "spin": if f, ok := ks.to_f64(v); ok { physics2d_set_spin(n, f32(f)); return true }
	case "shape": if s, ok := v.(string); ok { if s == "circle" { n.shape = .Sphere; return true } else if s == "box" { n.shape = .Box; return true } }
	case "velocity": if p, ok := v.(ks.Vec2); ok { physics2d_set_velocity(n, Vec2(p)); return true }
	}
	return false
}


LENGTH_UNITS :: 100 // pixels per Box2D meter

Rec2 :: struct {
	node: ^Node,
	body: b2.BodyId,
	kind: Node_Kind,
	mode: Body_Mode,
	sig:  [8]f32,
	pos:  Vec2, // last local pose we wrote into the node (a difference = a script moved it)
	rot:  f32,
	seen: u64,
	layer, mask: u32, // filter applied to the shapes (re-applied when the node's change)
}

P2 :: struct {
	world:  b2.WorldId,
	recs:   map[^Node]^Rec2,
	epoch:  u64,
	ready:  bool,
	gravity: Vec2,
}
p2 := P2{gravity = {0, 980}}

physics2d_trace :: proc() { for n in p2.recs { ks.gc_mark_value(&n.native) }; joint2d_trace() }

p2_init :: proc() -> bool {
	if p2.ready { return true }
	b2.SetLengthUnitsPerMeter(LENGTH_UNITS)
	def := b2.DefaultWorldDef()
	def.gravity = p2.gravity
	p2.world = b2.CreateWorld(def)
	p2.ready = b2.World_IsValid(p2.world)
	return p2.ready
}

// Any node that needs the Box2D world: bodies, static/character bodies and TileMaps with solid tiles.
scene_has_bodies2d :: proc(n: ^Node) -> bool {
	if n.freed { return false }
	if body2d_kind(n) || n.kind == .StaticBody2D || n.kind == .CharacterBody2D { return true }
	if n.kind == .TileMap && len(n.solid_ids) > 0 { return true }
	for c in n.children { if scene_has_bodies2d(c) { return true } }
	return false
}

// Collision layers: Box2D filters are 64 bits. The low 32 are the user's layers; bit 62 is ours. Every shape except a
// character's has it in its mask, and the character mover queries with it, so movers ignore other characters (a
// character is one) while still honouring their own `mask`. Two bodies collide when each one's mask holds the other's layer.
MOVER_BIT :: u64(1) << 62

mover_filter :: proc(n: ^Node) -> b2.QueryFilter {
	return {categoryBits = MOVER_BIT | u64(n.layer), maskBits = u64(n.mask)}
}

// Creates the world (if the scene has anything solid) and brings it up to date; called before scripts run each step.
physics2d_prepare :: proc() {
	root := g.root
	if root == nil || g.edit_mode { return }
	if !p2.ready && !scene_has_bodies2d(root) { return }
	if !p2_init() { return }
	p2_sync()
}

p2_sync :: proc() {
	p2.epoch += 1
	sync_node2d(g.root)
	stale := make([dynamic]^Node, context.temp_allocator)
	for n, r in p2.recs { if r.seen != p2.epoch { append(&stale, n) } }
	for n in stale { rec_free2d(p2.recs[n]); delete_key(&p2.recs, n) }
	joint2d_sync(g.root)
}

Mover_Ctx :: struct {
	planes: [24]b2.CollisionPlane,
	shapes: [24]b2.ShapeId,
	count:  int,
}

collect_plane :: proc "c" (shape: b2.ShapeId, plane: ^b2.PlaneResult, user: rawptr) -> bool {
	c := cast(^Mover_Ctx)user
	if !plane.hit || c.count >= len(c.planes) { return true }
	c.planes[c.count] = b2.CollisionPlane{plane = plane.plane, pushLimit = max(f32), clipVelocity = true}
	c.shapes[c.count] = shape
	c.count += 1
	return true
}

// Moves `body` by velocity * physics step, sliding along everything solid. Returns true if it hit something.
// The character is a capsule fitted to its CollisionShape2D boxes (radius = half the shorter side).
move_and_slide :: proc(body: ^Node) -> bool {
	body.on_floor, body.on_wall, body.on_ceiling = false, false, false
	dt := 1 / f32(PHYSICS_FPS)
	rects := body_rects(body)
	if !p2.ready || len(rects) == 0 {
		shift_global(body, body.velocity * dt)
		return false
	}
	lo, hi := rects[0].lo, rects[0].hi
	for r in rects { lo = {min(lo.x, r.lo.x), min(lo.y, r.lo.y)}; hi = {max(hi.x, r.hi.x), max(hi.y, r.hi.y)} }
	size := hi - lo
	start := node_global_transform(body).o
	off := (lo + hi) * 0.5 - start
	rad := max(min(size.x, size.y) * 0.5, 0.5)
	span := max(size.x, size.y) * 0.5 - rad
	cap: b2.Capsule
	if size.y >= size.x {
		cap = {center1 = off + Vec2{0, -span}, center2 = off + Vec2{0, span}, radius = rad}
	} else {
		cap = {center1 = off + Vec2{-span, 0}, center2 = off + Vec2{span, 0}, radius = rad}
	}

	filter := mover_filter(body)
	target := start + body.velocity * dt
	origin := start
	for _ in 0 ..< 5 {
		ctx: Mover_Ctx
		b2.World_CollideMover(p2.world, origin, cap, filter, collect_plane, &ctx)
		res := b2.SolvePlanes(target - origin, ctx.planes[:ctx.count])
		frac := b2.World_CastMover(p2.world, origin, cap, res.delta, filter)
		step := res.delta * frac
		origin += step
		if abs(step.x) + abs(step.y) < 0.01 { break }
	}

	// final contacts: flags, velocity clipping and pushing bodies we run into
	ctx: Mover_Ctx
	b2.World_CollideMover(p2.world, origin, cap, filter, collect_plane, &ctx)
	hit := ctx.count > 0
	for i in 0 ..< ctx.count {
		n := ctx.planes[i].plane.normal
		if n.y < -0.7 { body.on_floor = true } else if n.y > 0.7 { body.on_ceiling = true } else { body.on_wall = true }
		sb := b2.Shape_GetBody(ctx.shapes[i])
		if b2.Body_GetType(sb) == .dynamicBody && abs(n.x) > 0.5 {
			into := -b2.Dot(body.velocity, n) // speed against the surface
			cur := -b2.Dot(b2.Body_GetLinearVelocity(sb), n)
			if into > cur {
				mass := max(b2.Body_GetMass(sb), 0.001)
				dv := (into - cur) * clamp(4 / mass, 0.1, 1)
				b2.Body_ApplyLinearImpulseToCenter(sb, -n * dv * mass, true)
			}
		}
	}
	if !body.on_floor && body.velocity.y >= 0 { // resting exactly on the surface can report no plane: probe a little below
		if b2.World_CastMover(p2.world, origin, cap, {0, 1.5}, filter) < 1 { body.on_floor, hit = true, true }
	}
	if ctx.count > 0 { body.velocity = b2.ClipVector(body.velocity, raw_data(ctx.planes[:]), i32(ctx.count)) }
	if body.on_floor && body.velocity.y > 0 { body.velocity.y = 0 }
	shift_global(body, origin - start)
	return hit
}

// global position, rotation (radians) and scale of a node
gpose :: proc(n: ^Node) -> (pos: Vec2, rot: f32, scale: Vec2) {
	t := node_global_transform(n)
	return t.o, math.atan2(t.x.y, t.x.x), {math.sqrt(t.x.x * t.x.x + t.x.y * t.x.y), math.sqrt(t.y.x * t.y.x + t.y.y * t.y.y)}
}

// Writes a global pose into the node's local transform.
set_gpose :: proc(n: ^Node, pos: Vec2, rot: f32) {
	if n.parent != nil && is_2d(n.parent) {
		pt := node_global_transform(n.parent)
		prot := math.atan2(pt.x.y, pt.x.x)
		n.position = local_flip(transform_xform(transform_inverse(pt), pos), true)
		n.rotation = angle_flip(rot - prot)
	} else {
		n.position, n.rotation = local_flip(pos, false), angle_flip(rot)
	}
}

shape_def :: proc(n: ^Node, density, friction, bounce: f32) -> b2.ShapeDef {
	d := b2.DefaultShapeDef()
	d.density = density
	d.material.friction = friction
	d.material.restitution = bounce
	d.enableContactEvents = true
	d.userData = rawptr(n)
	d.filter.categoryBits = u64(n.layer)
	d.filter.maskBits = u64(n.mask)
	if n.kind != .CharacterBody2D { d.filter.maskBits |= MOVER_BIT }
	return d
}

// Direct CollisionShape2D children of a StaticBody2D / CharacterBody2D as boxes of the body, relative to its origin.
add_child_boxes :: proc(body: b2.BodyId, n: ^Node, friction, bounce: f32) -> (count: int, sig: [8]f32) {
	_, _, bscale := gpose(n)
	for c in n.children {
		if c.kind != .CollisionShape2D || c.freed { continue }
		_, _, cs := gpose(c)
		half := Vec2{abs(c.size.x) * cs.x, abs(c.size.y) * cs.y} * 0.5
		if half.x <= 0 || half.y <= 0 { continue }
		off := dir_flip(Vec2{c.position.x * bscale.x, c.position.y * bscale.y})
		poly := b2.MakeOffsetBox(half.x, half.y, off, b2.MakeRot(angle_flip(c.rotation)))
		_ = b2.CreatePolygonShape(body, shape_def(n, 1, friction, bounce), poly)
		count += 1
		sig[0] += 1; sig[1] += half.x; sig[2] += half.y; sig[3] += off.x; sig[4] += off.y; sig[5] += angle_flip(c.rotation)
	}
	return
}

make_rec :: proc(r: ^Rec2, n: ^Node) -> bool {
	pos, rot, sc := gpose(n)
	bd := b2.DefaultBodyDef()
	bd.position = pos
	bd.rotation = b2.MakeRot(rot)
	bd.userData = rawptr(n)
	#partial switch n.kind {
	case .StaticBody2D:
		bd.type = .staticBody
	case .CharacterBody2D:
		bd.type = .kinematicBody
	case .TileMap:
		bd.type = .staticBody
		bd.position, bd.rotation = {}, b2.MakeRot(0)
	case:
		switch n.body {
		case .Static, .None: bd.type = .staticBody
		case .Dynamic:       bd.type = .dynamicBody
		case .Kinematic:     bd.type = .kinematicBody
		}
		bd.gravityScale = n.gravity_scale
		bd.motionLocks.angularZ = n.lock_rotation
	}
	r.body = b2.CreateBody(p2.world, bd)
	r.kind, r.mode = n.kind, n.body
	r.layer, r.mask = n.layer, n.mask
	r.pos, r.rot = n.position, n.rotation
	#partial switch n.kind {
	case .StaticBody2D, .CharacterBody2D:
		count, sig := add_child_boxes(r.body, n, 0.6, 0)
		r.sig = sig
		if count == 0 { b2.DestroyBody(r.body); return false }
	case .TileMap:
		r.sig = build_tile_shapes(r.body, n)
	case:
		center, size := body2d_rect(n)
		half := Vec2{abs(size.x) * sc.x, abs(size.y) * sc.y} * 0.5
		off := center * sc
		area: f32
		if n.shape == .Sphere {
			area = math.PI * max(half.x, half.y) * max(half.x, half.y)
		} else {
			area = max(4 * half.x * half.y, 1)
		}
		density := max(n.mass, 0.001) / max(area, 1)
		sd := shape_def(n, density, n.friction, n.bounce)
		if n.shape == .Sphere {
			_ = b2.CreateCircleShape(r.body, sd, b2.Circle{center = off, radius = max(half.x, half.y)})
		} else {
			_ = b2.CreatePolygonShape(r.body, sd, b2.MakeOffsetBox(max(half.x, 0.5), max(half.y, 0.5), off, b2.MakeRot(0)))
		}
		r.sig = body_sig2d(n)
	}
	return true
}

body_sig2d :: proc(n: ^Node) -> [8]f32 {
	_, size := body2d_rect(n)
	_, _, sc := gpose(n)
	return {f32(n.shape), size.x * sc.x, size.y * sc.y, n.mass, n.friction, n.bounce, n.lock_rotation ? 1 : 0, n.gravity_scale}
}

// One box per horizontal run of solid tiles.
build_tile_shapes :: proc(body: b2.BodyId, tm: ^Node) -> (sig: [8]f32) {
	t := node_global_transform(tm)
	cw, ch := max(tm.tile_size.x, 1) * math.sqrt(t.x.x * t.x.x + t.x.y * t.x.y), max(tm.tile_size.y, 1) * math.sqrt(t.y.x * t.y.x + t.y.y * t.y.y)
	rows := make(map[int][dynamic]int, context.temp_allocator)
	for cell, id in tm.tiles {
		if !tm_is_solid(tm, id) { continue }
		if cell.y not_in rows { rows[cell.y] = make([dynamic]int, context.temp_allocator) }
		append(&rows[cell.y], cell.x)
	}
	count := 0
	for y, xs in rows {
		xs := xs
		// sort + merge runs
		for i in 1 ..< len(xs) { j := i; for j > 0 && xs[j - 1] > xs[j] { xs[j - 1], xs[j] = xs[j], xs[j - 1]; j -= 1 } }
		start := 0
		for i in 0 ..< len(xs) {
			if i + 1 == len(xs) || xs[i + 1] != xs[i] + 1 {
				w := f32(xs[i] - xs[start] + 1) * cw
				center := Vec2{t.o.x + (f32(xs[start]) + f32(xs[i] - xs[start] + 1) * 0.5) * cw, t.o.y + (f32(y) + 0.5) * ch}
				_ = b2.CreatePolygonShape(body, shape_def(tm, 1, 0.6, 0), b2.MakeOffsetBox(w * 0.5, ch * 0.5, center, b2.MakeRot(0)))
				count += 1
				start = i + 1
			}
		}
	}
	return {f32(count), f32(len(tm.tiles)), cw, ch, t.o.x, t.o.y, f32(tm.tm_rev), f32(len(tm.solid_ids))}
}

// Shape signatures come from float math (a rotated node's scale is a square root): compare with a tolerance,
// or a spinning body would be rebuilt (and its velocity lost) every few frames.
sig_differs :: proc(a, b: [8]f32) -> bool {
	for i in 0 ..< 8 { if abs(a[i] - b[i]) > 1e-3 * max(1, abs(a[i])) { return true } }
	return false
}

rec_sig_now :: proc(n: ^Node) -> [8]f32 {
	#partial switch n.kind {
	case .StaticBody2D, .CharacterBody2D:
		sig: [8]f32
		_, _, bs := gpose(n)
		for c in n.children {
			if c.kind != .CollisionShape2D || c.freed { continue }
			_, _, cs := gpose(c)
			half := Vec2{abs(c.size.x) * cs.x, abs(c.size.y) * cs.y} * 0.5
			if half.x <= 0 || half.y <= 0 { continue }
			sig[0] += 1; sig[1] += half.x; sig[2] += half.y; sig[3] += c.position.x * bs.x; sig[4] += dir_flip(c.position * bs).y; sig[5] += angle_flip(c.rotation)
		}
		return sig
	case .TileMap:
		t := node_global_transform(n)
		return {f32(0), f32(len(n.tiles)), max(n.tile_size.x, 1) * math.sqrt(t.x.x * t.x.x + t.x.y * t.x.y), max(n.tile_size.y, 1) * math.sqrt(t.y.x * t.y.x + t.y.y * t.y.y), t.o.x, t.o.y, f32(n.tm_rev), f32(len(n.solid_ids))}
	}
	return body_sig2d(n)
}

sync_node2d :: proc(n: ^Node) {
	if n.freed { return }
	tracked := body2d_kind(n) || n.kind == .StaticBody2D || n.kind == .CharacterBody2D || (n.kind == .TileMap && len(n.solid_ids) > 0)
	if tracked {
		r, found := p2.recs[n]
		if found {
			stale := r.mode != n.body && body2d_kind(n)
			now := rec_sig_now(n)
			if n.kind == .TileMap { now[0] = r.sig[0] } // run count is only known when built
			if stale || sig_differs(r.sig, now) {
				rec_free2d(r); delete_key(&p2.recs, n); found = false
			}
		}
		if !found {
			r = new(Rec2)
			r.node = n
			if make_rec(r, n) { p2.recs[n] = r } else { free(r); r = nil }
		}
		if r != nil {
			r.seen = p2.epoch
			sync_in2d(r, n)
		}
	}
	for c in n.children { sync_node2d(c) }
}

rec_free2d :: proc(r: ^Rec2) {
	if b2.Body_IsValid(r.body) { b2.DestroyBody(r.body) }
	free(r)
}

apply_filter2d :: proc(r: ^Rec2, n: ^Node) {
	r.layer, r.mask = n.layer, n.mask
	buf: [64]b2.ShapeId
	for sh in b2.Body_GetShapes(r.body, buf[:]) {
		f := b2.Shape_GetFilter(sh)
		f.categoryBits = u64(n.layer)
		f.maskBits = u64(n.mask)
		if n.kind != .CharacterBody2D { f.maskBits |= MOVER_BIT }
		b2.Shape_SetFilter(sh, f)
	}
	b2.Body_SetAwake(r.body, true)
}

// script -> physics
sync_in2d :: proc(r: ^Rec2, n: ^Node) {
	if r.layer != n.layer || r.mask != n.mask { apply_filter2d(r, n) }
	moved := n.position != r.pos || n.rotation != r.rot
	pos, rot, _ := gpose(n)
	#partial switch n.kind {
	case .TileMap: return
	case .CharacterBody2D:
		b2.Body_SetTargetTransform(r.body, {p = pos, q = b2.MakeRot(rot)}, 1.0 / f32(PHYSICS_FPS), true)
	case .StaticBody2D:
		if moved { b2.Body_SetTransform(r.body, pos, b2.MakeRot(rot)) }
	case:
		switch n.body {
		case .Static: if moved { b2.Body_SetTransform(r.body, pos, b2.MakeRot(rot)) }
		case .Kinematic: b2.Body_SetTargetTransform(r.body, {p = pos, q = b2.MakeRot(rot)}, 1.0 / f32(PHYSICS_FPS), true)
		case .Dynamic:
			if moved {
				b2.Body_SetTransform(r.body, pos, b2.MakeRot(rot))
				b2.Body_SetLinearVelocity(r.body, {})
				b2.Body_SetAngularVelocity(r.body, 0)
			}
		case .None:
		}
	}
	r.pos, r.rot = n.position, n.rotation
}

physics2d_step :: proc(dt: f32) {
	root := g.root
	if root == nil || g.edit_mode { return }
	if !p2.ready && !scene_has_bodies2d(root) { return }
	if !p2_init() { return }
	p2_sync()
	b2.World_Step(p2.world, dt, 4)
	// contacts -> touched / untouched
	ev := b2.World_GetContactEvents(p2.world)
	for i in 0 ..< int(ev.beginCount) { emit_touch2d(ev.beginEvents[i].shapeIdA, ev.beginEvents[i].shapeIdB, true) }
	for i in 0 ..< int(ev.endCount) { emit_touch2d(ev.endEvents[i].shapeIdA, ev.endEvents[i].shapeIdB, false) }
	// physics -> nodes
	for n, r in p2.recs {
		if n.kind == .StaticBody2D || n.kind == .CharacterBody2D || n.kind == .TileMap || n.body != .Dynamic { continue }
		set_gpose(n, b2.Body_GetPosition(r.body), b2.Rot_GetAngle(b2.Body_GetRotation(r.body)))
		r.pos, r.rot = n.position, n.rotation
	}
}

emit_touch2d :: proc(a, b: b2.ShapeId, added: bool) {
	if !b2.Shape_IsValid(a) || !b2.Shape_IsValid(b) { return }
	na, nb := cast(^Node)b2.Shape_GetUserData(a), cast(^Node)b2.Shape_GetUserData(b)
	if na == nil || nb == nil || na.freed || nb.freed { return }
	if na.sig_entered != nil { ks.emit_signal(&g.interp, added ? na.sig_entered : na.sig_exited, node_value(nb)) }
	if nb.sig_entered != nil { ks.emit_signal(&g.interp, added ? nb.sig_entered : nb.sig_exited, node_value(na)) }
}

physics2d_push :: proc(n: ^Node, v: Vec2) {
	if r, ok := p2.recs[n]; ok { b2.Body_ApplyLinearImpulseToCenter(r.body, v, true) }
}

physics2d_get_velocity :: proc(n: ^Node) -> Vec2 {
	if r, ok := p2.recs[n]; ok { return b2.Body_GetLinearVelocity(r.body) }
	return {}
}

physics2d_set_velocity :: proc(n: ^Node, v: Vec2) {
	if r, ok := p2.recs[n]; ok { b2.Body_SetLinearVelocity(r.body, v); b2.Body_SetAwake(r.body, true) }
}

physics2d_get_spin :: proc(n: ^Node) -> f32 {
	if r, ok := p2.recs[n]; ok { return b2.Body_GetAngularVelocity(r.body) }
	return 0
}

physics2d_set_spin :: proc(n: ^Node, v: f32) {
	if r, ok := p2.recs[n]; ok { b2.Body_SetAngularVelocity(r.body, v); b2.Body_SetAwake(r.body, true) }
}

physics2d_raycast :: proc(from, to: Vec2, mask := ALL_LAYERS) -> (pos, normal: Vec2, node: ^Node, ok: bool) {
	if !p2.ready { return }
	res := b2.World_CastRayClosest(p2.world, from, to - from, {categoryBits = 0xFFFF_FFFF_FFFF_FFFF, maskBits = u64(mask)})
	if !res.hit { return }
	if b2.Shape_IsValid(res.shapeId) { node = cast(^Node)b2.Shape_GetUserData(res.shapeId); if node != nil && node.freed { node = nil } }
	return res.point, res.normal, node, true
}

physics2d_gravity :: proc() -> Vec2 { return p2.gravity }

physics2d_set_gravity :: proc(v: Vec2) {
	p2.gravity = v
	if p2.ready { b2.World_SetGravity(p2.world, v) }
}
