package engine

import "core:math"
import ks "../kscript"
import b2 "vendor:box2d"

// Physics2D on Box2D (vendor:box2d). Same model and names as the 3D side (physics3d.odin):
//   Shape2D / ColorRect / Sprite2D / AnimatedSprite2D whose `body` is "static", "dynamic" or "kinematic" *is* the body,
//     with its form taken from its own shape and size (as Mesh3D).
//   Walker2D - a capsule standing on its feet that you steer by setting `velocity` (as Walker3D).
//   Zone2D   - tells you which bodies are inside (as Zone3D; zone2d.odin).
//   TileMap  - its solid tiles are static geometry.
// Box2D comes from `vendor:box2d`. Windows and macOS ship its library with Odin; on Linux and Android build it once
// (tools/box2d/README.md).
// Walkers use Box2D's capsule mover: it casts and slides them against static geometry, tiles, slopes and bodies, and they
// push the dynamic bodies they walk into.

PHYSICS2D_AVAILABLE :: true

body2d_kind :: proc(n: ^Node) -> bool {
	#partial switch n.kind {
	case .ColorRect, .Sprite2D, .AnimatedSprite2D, .Shape2D: return n.body != .None
	}
	return false
}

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

body2d_capable :: proc(n: ^Node) -> bool {
	#partial switch n.kind {
	case .ColorRect, .Sprite2D, .AnimatedSprite2D, .Shape2D: return true
	}
	return false
}

// KScript properties of a 2D body node (Shape2D / ColorRect / Sprite2D / AnimatedSprite2D with `body`).
body2d_get_prop :: proc(n: ^Node, name: string) -> (ks.Value, bool) {
	switch name {
	case "body": return BODY_NAMES[n.body], true
	case "mass": return f64(n.mass), true
	case "friction": return f64(n.friction), true
	case "bounce": return f64(n.bounce), true
	case "gravity_scale": return f64(n.gravity_scale), true
	case "lock_rotation": return n.lock_rotation, true
	case "spin": return f64(angle_flip(physics2d_get_spin(n)) / DEG), true
	case "shape": return OUTLINE_NAMES[n.outline], true
	case "velocity": return ks.Vec2(dir_flip(physics2d_get_velocity(n))), true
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
	case "spin": if f, ok := ks.to_f64(v); ok { physics2d_set_spin(n, angle_flip(f32(f)) * DEG); return true }
	case "shape": return outline_set_shape(n, v)
	case "velocity": if p, ok := v.(ks.Vec2); ok { physics2d_set_velocity(n, dir_flip(Vec2(p))); return true }
	}
	return false
}


LENGTH_UNITS :: 100 // pixels per Box2D meter

Rec2 :: struct {
	carry: Vec2, // Walker2D: speed of the platform it stands on, or jumped from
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

// Any node that needs the Box2D world: bodies, walkers and TileMaps with solid tiles.
scene_has_bodies2d :: proc(n: ^Node) -> bool {
	if n.freed { return false }
	if body2d_kind(n) || n.kind == .Walker2D { return true }
	if n.kind == .TileMap && len(n.solid_ids) > 0 { return true }
	for c in n.children { if scene_has_bodies2d(c) { return true } }
	return false
}

// Collision layers: Box2D filters are 64 bits. The low 32 are the user's layers; bit 62 is ours. Every shape except a
// walker's has it in its mask, and the mover queries with it, so walkers ignore each other (and themselves) while still honouring their own `mask`. Two bodies collide when each one's mask holds the other's layer.
MOVER_BIT :: u64(1) << 62

mover_filter :: proc(n: ^Node) -> b2.QueryFilter {
	return {categoryBits = MOVER_BIT, maskBits = u64(n.mask)}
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

// Slides the capsule from `start` towards `start + delta`. Returns where it ends and what it touches there.
walker2d_slide :: proc(start, delta: Vec2, cap: b2.Capsule, filter: b2.QueryFilter, ctx: ^Mover_Ctx) -> Vec2 {
	target := start + delta
	origin := start
	for _ in 0 ..< 5 {
		ctx.count = 0
		b2.World_CollideMover(p2.world, origin, cap, filter, collect_plane, ctx)
		res := b2.SolvePlanes(target - origin, ctx.planes[:ctx.count])
		frac := b2.World_CastMover(p2.world, origin, cap, res.delta, filter)
		step := res.delta * frac
		origin += step
		if abs(step.x) + abs(step.y) < 0.01 { break }
	}
	ctx.count = 0
	b2.World_CollideMover(p2.world, origin, cap, filter, collect_plane, ctx)
	return origin
}

// Walkable ground at most `reach` px under the capsule: how far down it is.
walker2d_ground :: proc(origin: Vec2, cap: b2.Capsule, filter: b2.QueryFilter, reach, floor_cos: f32) -> (dist: f32, ok: bool) {
	frac := b2.World_CastMover(p2.world, origin, cap, {0, reach}, filter)
	if frac >= 1 { return }
	ctx: Mover_Ctx // lean on it a little: a capsule that only just touches reports nothing
	b2.World_CollideMover(p2.world, origin + {0, reach * frac + 0.5}, cap, filter, collect_plane, &ctx)
	for i in 0 ..< ctx.count { if -ctx.planes[i].plane.normal.y >= floor_cos { return reach * frac, true } }
	return
}

// Speed of the kinematic body the capsule stands on, turns included: it takes the walker along.
walker2d_carry :: proc(origin: Vec2, cap: b2.Capsule, filter: b2.QueryFilter, floor_cos: f32) -> Vec2 {
	ctx: Mover_Ctx
	b2.World_CollideMover(p2.world, origin + {0, 2}, cap, filter, collect_plane, &ctx)
	for i in 0 ..< ctx.count {
		if -ctx.planes[i].plane.normal.y < floor_cos { continue }
		body := b2.Shape_GetBody(ctx.shapes[i])
		if b2.Body_GetType(body) != .kinematicBody { continue }
		o := b2.Body_GetPosition(body)
		w := b2.Body_GetAngularVelocity(body)
		d := origin - o
		v := b2.Body_GetLinearVelocity(body) + Vec2{-w * d.y, w * d.x}
		return abs(v.x) + abs(v.y) > 4000 ? {} : v // faster than that: a script put the platform somewhere else
	}
	return {}
}

// One fixed step of a Walker2D. Mirrors walker_step in physics3d.odin: the script sets `velocity`, gravity and floors are
// ours. With gravity = 0 nothing pulls it down and it moves freely in both axes (games seen from above).
walker2d_step :: proc(r: ^Rec2, n: ^Node, dt: f32) {
	falls := n.gravity > 0
	was_on_floor := n.on_floor
	if falls {
		if was_on_floor { if n.velocity.y > 0 { n.velocity.y = 0 } } else { n.velocity.y += n.gravity * dt }
	}
	cap, filter := walker2d_capsule(n), mover_filter(n)
	floor_cos := math.cos(n.max_slope * math.PI / 180)
	start := node_global_transform(n).o
	ctx: Mover_Ctx
	if was_on_floor { r.carry = walker2d_carry(start, cap, filter, floor_cos) } else { r.carry.y = 0 } // in the air it keeps the speed it left with
	if !falls { r.carry = {} }
	origin := walker2d_slide(start, (n.velocity + r.carry) * dt, cap, filter, &ctx)

	n.on_floor, n.on_wall, n.on_ceiling = false, false, false
	touch :: proc(n: ^Node, ctx: ^Mover_Ctx, floor_cos: f32) -> (steep: bool) {
		for i in 0 ..< ctx.count {
			ny := ctx.planes[i].plane.normal.y
			if -ny >= floor_cos { n.on_floor = true } else if ny > 0.7 { n.on_ceiling = true } else { n.on_wall = true; steep |= ny < -0.05 }
		}
		return
	}
	if touch(n, &ctx, floor_cos) && falls && !n.on_floor && n.velocity.y >= 0 && origin.y < start.y - 0.01 {
		// walking must not climb what is steeper than max_slope: try again without the push
		n.on_wall, n.on_ceiling = false, false
		origin = walker2d_slide(start, {r.carry.x * dt, (n.velocity.y + r.carry.y) * dt}, cap, filter, &ctx)
		_ = touch(n, &ctx, floor_cos)
		n.on_wall = true
	}
	if falls && !n.on_floor && n.velocity.y >= 0 { // stay glued to the ground when it goes down (slopes, small steps)
		reach := was_on_floor ? 2 + abs(origin.x - start.x) * math.tan(n.max_slope * math.PI / 180) : 1.5
		if d, ok := walker2d_ground(origin, cap, filter, reach, floor_cos); ok {
			n.on_floor = true
			if was_on_floor { origin.y += d }
		}
	}
	for i in 0 ..< ctx.count { // push the dynamic bodies it runs into
		dir := ctx.planes[i].plane.normal
		sb := b2.Shape_GetBody(ctx.shapes[i])
		if b2.Body_GetType(sb) != .dynamicBody || (falls && abs(dir.x) <= 0.5) { continue }
		into := -b2.Dot(n.velocity, dir) // speed against the surface
		cur := -b2.Dot(b2.Body_GetLinearVelocity(sb), dir)
		if into > cur {
			mass := max(b2.Body_GetMass(sb), 0.001)
			dv := (into - cur) * clamp(4 / mass, 0.1, 1)
			b2.Body_ApplyLinearImpulseToCenter(sb, -dir * dv * mass, true)
		}
	}
	if ctx.count > 0 {
		vx := n.velocity.x
		n.velocity = b2.ClipVector(n.velocity, raw_data(ctx.planes[:]), i32(ctx.count))
		if n.on_floor && !n.on_wall { n.velocity.x = vx } // a slope you can walk does not slow you down
	}
	if falls && n.on_floor && n.velocity.y > 0 { n.velocity.y = 0 }

	near := cap // what it touches, with a little slack so standing still does not flicker
	near.radius += 1.5
	ctx.count = 0
	b2.World_CollideMover(p2.world, origin, near, filter, collect_plane, &ctx)
	clear(&n.touching)
	for i in 0 ..< ctx.count {
		if o := cast(^Node)b2.Shape_GetUserData(ctx.shapes[i]); o != nil && !o.freed && !zone_has(n.touching, o) { append(&n.touching, o) }
	}

	keep := n.rotation // the script owns the rotation; the capsule stays upright
	set_gpose(n, origin, 0)
	n.rotation = keep
	b2.Body_SetTargetTransform(r.body, {p = origin, q = b2.MakeRot(0)}, dt, true)
	r.pos, r.rot = n.position, n.rotation
}

// global position, rotation (radians) and scale of a node
gpose :: proc(n: ^Node) -> (pos: Vec2, rot: f32, scale: Vec2) {
	t := node_global_transform(n)
	return t.o, math.atan2(t.x.y, t.x.x), {math.sqrt(t.x.x * t.x.x + t.x.y * t.x.y), math.sqrt(t.y.x * t.y.x + t.y.y * t.y.y)}
}

// Exact versions of b2.MakeRot / b2.Rot_GetAngle, which approximate (a box at 30 degrees would read back as 30.03).
rot_of :: proc(a: f32) -> b2.Rot { return {c = math.cos(a), s = math.sin(a)} }
angle_of :: proc(q: b2.Rot) -> f32 { return math.atan2(q.s, q.c) }

// The same angle (radians) between -PI and PI.
wrap_angle :: proc(a: f32) -> f32 { return a - 2 * math.PI * math.round(a / (2 * math.PI)) }

// Writes a global pose (radians) into the node's local transform (degrees).
set_gpose :: proc(n: ^Node, pos: Vec2, rot: f32) {
	rot := n.scale.x < 0 ? rot - math.PI : rot // gpose measures the x axis, which a mirrored node has backwards
	if n.parent != nil && is_2d(n.parent) {
		pt := node_global_transform(n.parent)
		prot := math.atan2(pt.x.y, pt.x.x)
		n.position = local_flip(transform_xform(transform_inverse(pt), pos), true)
		n.rotation = angle_flip(wrap_angle(rot - prot)) / DEG
	} else {
		n.position, n.rotation = local_flip(pos, false), angle_flip(wrap_angle(rot)) / DEG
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
	if n.kind != .Walker2D { d.filter.maskBits |= MOVER_BIT }
	return d
}

make_rec :: proc(r: ^Rec2, n: ^Node) -> bool {
	pos, rot, sc := gpose(n)
	bd := b2.DefaultBodyDef()
	bd.position = pos
	bd.rotation = rot_of(rot)
	bd.userData = rawptr(n)
	#partial switch n.kind {
	case .Walker2D:
		bd.type = .kinematicBody
		bd.rotation = b2.MakeRot(0) // always upright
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
	case .Walker2D:
		_ = b2.CreateCapsuleShape(r.body, shape_def(n, 1, 0.6, 0), walker2d_capsule(n))
		r.sig = rec_sig_now(n)
	case .TileMap:
		r.sig = build_tile_shapes(r.body, n)
	case:
		center, size := body2d_rect(n)
		half := Vec2{abs(size.x) * sc.x, abs(size.y) * sc.y} * 0.5
		off := center * Vec2{sc.x, sc.y * mirror_of(n)}
		area: f32
		pieces: []Piece2D
		switch n.outline {
		case .Circle: area = math.PI * max(half.x, half.y) * max(half.x, half.y)
		case .Box: area = 4 * half.x * half.y
		case .Polygon:
			pieces = outline_pieces(n, {x = {sc.x, 0}, y = {0, sc.y * mirror_of(n)}}, 1)
			for &p in pieces { area += polygon_area(p.pts[:p.count]) }
		}
		sd := shape_def(n, max(n.mass, 0.001) / max(area, 1), n.friction, n.bounce)
		switch n.outline {
		case .Circle:
			_ = b2.CreateCircleShape(r.body, sd, b2.Circle{center = off, radius = max(half.x, half.y)})
		case .Box:
			_ = b2.CreatePolygonShape(r.body, sd, b2.MakeOffsetBox(max(half.x, 0.5), max(half.y, 0.5), off, b2.MakeRot(0)))
		case .Polygon:
			for &p in pieces {
				hull := b2.ComputeHull(p.pts[:p.count])
				if hull.count >= 3 { _ = b2.CreatePolygonShape(r.body, sd, b2.MakePolygon(hull, 0)) }
			}
		}
		r.sig = body_sig2d(n)
	}
	return true
}

// -1 when the node (or a parent) is mirrored: rotation and positive scales alone cannot say it.
mirror_of :: proc(n: ^Node) -> f32 {
	t := node_global_transform(n)
	return cross2(t.x, t.y) < 0 ? -1 : 1
}

body_sig2d :: proc(n: ^Node) -> [8]f32 {
	_, size := body2d_rect(n)
	_, _, sc := gpose(n)
	form := f32(int(n.outline))
	if n.outline == .Polygon { form = (f32(n.outline_rev) + 3) * mirror_of(n) }
	return {form, size.x * sc.x, size.y * sc.y, n.mass, n.friction, n.bounce, n.lock_rotation ? 1 : 0, n.gravity_scale}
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
	case .Walker2D: return {n.radius, n.height, 0, 0, 0, 0, 0, 0}
	case .TileMap:
		t := node_global_transform(n)
		return {f32(0), f32(len(n.tiles)), max(n.tile_size.x, 1) * math.sqrt(t.x.x * t.x.x + t.x.y * t.x.y), max(n.tile_size.y, 1) * math.sqrt(t.y.x * t.y.x + t.y.y * t.y.y), t.o.x, t.o.y, f32(n.tm_rev), f32(len(n.solid_ids))}
	}
	return body_sig2d(n)
}

sync_node2d :: proc(n: ^Node) {
	if n.freed { return }
	tracked := body2d_kind(n) || n.kind == .Walker2D || (n.kind == .TileMap && len(n.solid_ids) > 0)
	if tracked {
		r, found := p2.recs[n]
		if found {
			stale := r.mode != n.body && body2d_kind(n)
			now := rec_sig_now(n)
			if n.kind == .TileMap { now[0] = r.sig[0] } // run count is only known when built
			if stale || sig_differs(r.sig, now) {
				if r.mode == .Dynamic && n.body == .Dynamic { n.velocity, n.spin0.z = physics2d_get_velocity(n), physics2d_get_spin(n) }
				rec_free2d(r); delete_key(&p2.recs, n); found = false
			}
		}
		if !found {
			r = new(Rec2)
			r.node = n
			if make_rec(r, n) { p2.recs[n] = r; start_speed2d(r, n) } else { free(r); r = nil }
		}
		if r != nil {
			r.seen = p2.epoch
			sync_in2d(r, n)
		}
	}
	for c in n.children { sync_node2d(c) }
}

// Speed a body was given before it existed in the world (or had before it was rebuilt).
start_speed2d :: proc(r: ^Rec2, n: ^Node) {
	if n.kind == .Walker2D || n.kind == .TileMap { return }
	if n.body == .Dynamic {
		if n.velocity != {} { b2.Body_SetLinearVelocity(r.body, n.velocity) }
		if n.spin0.z != 0 { b2.Body_SetAngularVelocity(r.body, n.spin0.z) }
	}
	n.velocity, n.spin0 = {}, {}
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
		if n.kind != .Walker2D { f.maskBits |= MOVER_BIT }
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
	case .Walker2D:
		if moved { // teleported by a script (its own steps update r.pos)
			b2.Body_SetTransform(r.body, pos, b2.MakeRot(0))
			n.velocity.y = 0
		}
	case:
		switch n.body {
		case .Static: if moved { b2.Body_SetTransform(r.body, pos, rot_of(rot)) }
		case .Kinematic: b2.Body_SetTargetTransform(r.body, {p = pos, q = rot_of(rot)}, 1.0 / f32(PHYSICS_FPS), true)
		case .Dynamic:
			if moved {
				b2.Body_SetTransform(r.body, pos, rot_of(rot))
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
	for n, r in p2.recs { if n.kind == .Walker2D { walker2d_step(r, n, dt) } }
	b2.World_Step(p2.world, dt, 4)
	joint2d_break()
	// contacts -> touched / untouched
	ev := b2.World_GetContactEvents(p2.world)
	for i in 0 ..< int(ev.beginCount) { emit_touch2d(ev.beginEvents[i].shapeIdA, ev.beginEvents[i].shapeIdB, true) }
	for i in 0 ..< int(ev.endCount) { emit_touch2d(ev.endEvents[i].shapeIdA, ev.endEvents[i].shapeIdB, false) }
	// physics -> nodes
	for n, r in p2.recs {
		if n.kind == .Walker2D || n.kind == .TileMap || n.body != .Dynamic { continue }
		set_gpose(n, b2.Body_GetPosition(r.body), angle_of(b2.Body_GetRotation(r.body)))
		r.pos, r.rot = n.position, n.rotation
	}
	walkers := make([dynamic]^Node, context.temp_allocator)
	for n in p2.recs { if n.kind == .Walker2D { append(&walkers, n) } }
	for n in walkers { walker_touches(n) }
}

emit_touch2d :: proc(a, b: b2.ShapeId, added: bool) {
	if !b2.Shape_IsValid(a) || !b2.Shape_IsValid(b) { return }
	na, nb := cast(^Node)b2.Shape_GetUserData(a), cast(^Node)b2.Shape_GetUserData(b)
	if na == nil || nb == nil || na.freed || nb.freed { return }
	if na.kind == .Walker2D || nb.kind == .Walker2D { return } // see walker_touches
	if na.sig_entered != nil { ks.emit_signal(&g.interp, added ? na.sig_entered : na.sig_exited, node_value(nb)) }
	if nb.sig_entered != nil { ks.emit_signal(&g.interp, added ? nb.sig_entered : nb.sig_exited, node_value(na)) }
}

physics2d_push :: proc(n: ^Node, v: Vec2) {
	if r, ok := p2.recs[n]; ok { b2.Body_ApplyLinearImpulseToCenter(r.body, v, true) } else { n.velocity += v / max(n.mass, 0.001) }
}

physics2d_get_velocity :: proc(n: ^Node) -> Vec2 {
	if r, ok := p2.recs[n]; ok { return b2.Body_GetLinearVelocity(r.body) }
	return n.velocity
}

physics2d_set_velocity :: proc(n: ^Node, v: Vec2) {
	if r, ok := p2.recs[n]; ok { if n.body == .Dynamic { sync_in2d(r, n) }; b2.Body_SetLinearVelocity(r.body, v); b2.Body_SetAwake(r.body, true) } else { n.velocity = v }
}

physics2d_get_spin :: proc(n: ^Node) -> f32 {
	if r, ok := p2.recs[n]; ok { return b2.Body_GetAngularVelocity(r.body) }
	return n.spin0.z
}

physics2d_set_spin :: proc(n: ^Node, v: f32) {
	if r, ok := p2.recs[n]; ok { if n.body == .Dynamic { sync_in2d(r, n) }; b2.Body_SetAngularVelocity(r.body, v); b2.Body_SetAwake(r.body, true) } else { n.spin0.z = v }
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
