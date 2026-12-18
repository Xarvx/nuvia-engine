package engine

import "core:math"
import ks "../kscript"

// 2D collisions: axis-aligned boxes. A body owns its direct `CollisionShape2D` children
// (rect of `size`, centred on the shape's origin, scaled by the global scale; rotation is ignored).
//   StaticBody2D    - solid, never moves.
//   CharacterBody2D - `velocity` + move_and_slide(): moves per axis and slides along StaticBody2Ds.
//   Area2D          - detects overlapping bodies (get_overlapping_bodies).

Rect2 :: struct { lo, hi: Vec2 }

COLLISION_EPS :: 0.001

shape_rect :: proc(s: ^Node) -> Rect2 {
	t := node_global_transform(s)
	sx := math.sqrt(t.x.x * t.x.x + t.x.y * t.x.y)
	sy := math.sqrt(t.y.x * t.y.x + t.y.y * t.y.y)
	half := Vec2{abs(s.size.x) * sx, abs(s.size.y) * sy} * 0.5
	return {t.o - half, t.o + half}
}

rects_overlap :: proc(a, b: Rect2) -> bool {
	return a.lo.x < b.hi.x - COLLISION_EPS && a.hi.x > b.lo.x + COLLISION_EPS &&
	       a.lo.y < b.hi.y - COLLISION_EPS && a.hi.y > b.lo.y + COLLISION_EPS
}

// Rects of the active shapes that are direct children of `body`.
body_rects :: proc(body: ^Node) -> [dynamic]Rect2 {
	out := make([dynamic]Rect2, context.temp_allocator)
	if body2d_kind(body) { // a Box2D body node: its box (rotation ignored, so Area2D sees its bounding box roughly)
		center, size := body2d_rect(body)
		t := node_global_transform(body)
		sx := math.sqrt(t.x.x * t.x.x + t.x.y * t.x.y)
		sy := math.sqrt(t.y.x * t.y.x + t.y.y * t.y.y)
		half := Vec2{abs(size.x) * sx, abs(size.y) * sy} * 0.5
		c := transform_xform(t, center)
		append(&out, Rect2{c - half, c + half})
		return out
	}
	for c in body.children {
		if c.kind == .CollisionShape2D && !c.freed { append(&out, shape_rect(c)) }
	}
	return out
}

is_solid_body :: proc(n: ^Node) -> bool { return n.kind == .StaticBody2D || n.kind == .CharacterBody2D }

collect_bodies :: proc(n: ^Node, kind: Node_Kind, out: ^[dynamic]^Node) {
	if n.freed { return }
	if n.kind == kind { append(out, n) }
	for c in n.children { collect_bodies(c, kind, out) }
}

collect_body_nodes :: proc(n: ^Node, out: ^[dynamic]^Node) {
	if n.freed { return }
	if body2d_kind(n) && n.body != .Static { append(out, n) }
	for c in n.children { collect_body_nodes(c, out) }
}

shift_global :: proc(n: ^Node, d: Vec2) {
	p := node_global_transform(n).o + d
	node_set_prop(&n.native, "global_position", ks.Vec2(p))
}

// Moves `body` by velocity * physics step, stopping/sliding against static bodies.
move_and_slide :: proc(body: ^Node) -> bool {
	dt := 1 / f32(PHYSICS_FPS)
	statics := make([dynamic]^Node, context.temp_allocator)
	if g.root != nil { collect_bodies(g.root, .StaticBody2D, &statics) }

	maps := make([dynamic]^Node, context.temp_allocator)
	if g.root != nil { collect_bodies(g.root, .TileMap, &maps) }

	body.on_floor, body.on_wall, body.on_ceiling = false, false, false
	motion := body.velocity * dt
	hit := false

	for axis in 0 ..< 2 {
		m := motion[axis]
		if m == 0 { continue }
		d: Vec2
		d[axis] = m
		shift_global(body, d)

		// solid rects: static shapes + the solid tiles around the body
		solids := make([dynamic]Rect2, context.temp_allocator)
		for s in statics { append(&solids, ..body_rects(s)[:]) }
		for br in body_rects(body) {
			area := Rect2{br.lo - {2, 2}, br.hi + {2, 2}}
			for tm in maps { tm_solid_rects(tm, area, &solids) }
		}
		for sr in solids {
			for br in body_rects(body) {
				if !rects_overlap(br, sr) { continue }
				fix: Vec2
				if m > 0 { fix[axis] = sr.lo[axis] - br.hi[axis] } else { fix[axis] = sr.hi[axis] - br.lo[axis] }
				shift_global(body, fix)
				body.velocity[axis] = 0
				hit = true
				if axis == 0 { body.on_wall = true } else if m > 0 { body.on_floor = true } else { body.on_ceiling = true }
			}
		}
	}
	return hit
}

// Emits body_entered / body_exited for areas whose overlap set changed since the last physics step.
update_areas :: proc() {
	if g.root == nil || g.edit_mode { return }
	areas := make([dynamic]^Node, context.temp_allocator)
	collect_bodies(g.root, .Area2D, &areas)
	for a in areas {
		if a.sig_entered == nil { continue } // nobody has asked for the signals yet
		if len(a.sig_entered.listeners) == 0 && len(a.sig_exited.listeners) == 0 && len(a.prev_overlaps) == 0 { continue }
		now := area_overlapping_bodies(a)
		prev := make([dynamic]^Node, context.temp_allocator)
		append(&prev, ..a.prev_overlaps[:])
		clear(&a.prev_overlaps)
		append(&a.prev_overlaps, ..now[:])
		for b in now {
			was := false
			for p in prev { if p == b { was = true } }
			if !was { ks.emit_signal(&g.interp, a.sig_entered, node_value(b)) }
		}
		for p in prev {
			still := false
			for b in now { if p == b { still = true } }
			if !still { ks.emit_signal(&g.interp, a.sig_exited, node_value(p)) }
		}
	}
}

area_overlapping_bodies :: proc(area: ^Node) -> [dynamic]^Node {
	out := make([dynamic]^Node, context.temp_allocator)
	if g.root == nil { return out }
	candidates := make([dynamic]^Node, context.temp_allocator)
	collect_bodies(g.root, .StaticBody2D, &candidates)
	collect_bodies(g.root, .CharacterBody2D, &candidates)
	collect_body_nodes(g.root, &candidates)
	mine := body_rects(area)
	for b in candidates {
		found := false
		for br in body_rects(b) {
			for ar in mine { if rects_overlap(ar, br) { found = true } }
		}
		if found { append(&out, b) }
	}
	return out
}
