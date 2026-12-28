package engine

import "core:slice"

import ks "../kscript"

// Who touches whom and who is inside which zone, as far as the game has been told. After each step the physics (2D and 3D) and
// the zones find out what is new and tell it here, and only here:
//   touched / untouched            two bodies, or a body and a walker. Both hear it
//   body_entered / body_exited     the zone hears it
// Two nodes are one pair, whatever the number of pieces they are made of. And whoever was told that something is there will be
// told when it is not, also when one of the two is freed or taken out of the tree: then it happens as it leaves (node_exit_tree),
// and scripts can still look at it. Only a scene that goes away whole does it in silence.
//
// It is kept in the nodes. `near`: whom a body or a walker touches (each has the other), or who is inside a zone. `within`: the
// zones that have it inside.

@(private = "file")
drop :: proc(list: ^[dynamic]^Node, n: ^Node) {
	for x, i in list { if x == n { ordered_remove(list, i); return } }
}

node_in :: proc(list: []^Node, n: ^Node) -> bool {
	for x in list { if x == n { return true } }
	return false
}

is_near :: proc(a, b: ^Node) -> bool { return len(a.near) <= len(b.near) ? node_in(a.near[:], b) : node_in(b.near[:], a) }

is_heard :: proc(s: ^ks.Signal) -> bool { return s != nil && len(s.listeners) > 0 }

@(private = "file")
hear :: proc(n, other: ^Node, on: bool) {
	if !g.silent { ks.emit_signal(&g.interp, on ? n.sig_entered : n.sig_exited, node_value(other)) }
}

// From now on they touch, or they do not. Nothing happens when that was known, or when one of them has just left.
touch_tell :: proc(a, b: ^Node, on: bool) {
	if a == b || is_near(a, b) == on || (on && !(node_here(a) && node_here(b))) { return }
	if on { append(&a.near, b); append(&b.near, a) } else { drop(&a.near, b); drop(&b.near, a) }
	hear(a, b, on)
	hear(b, a, on)
}

zone_tell :: proc(zone, body: ^Node, on: bool) {
	if node_in(zone.near[:], body) == on || (on && !(node_here(zone) && node_here(body))) { return }
	if on { append(&zone.near, body); append(&body.within, zone) } else { drop(&zone.near, body); drop(&body.within, zone) }
	hear(zone, body, on)
}

// It leaves the tree: whoever had it near hears it, and it hears that they are not near any more.
touch_leave :: proc(n: ^Node) {
	for len(n.near) > 0 { if n.kind in KINDS_ZONE { zone_tell(n, n.near[0], false) } else { touch_tell(n, n.near[0], false) } }
	for len(n.within) > 0 { zone_tell(n.within[0], n, false) }
}

// What a zone has inside now (`inside`), or a walker touches: tells the difference with what it had.
near_now :: proc(n: ^Node, now: []^Node) {
	tell := n.kind in KINDS_ZONE ? zone_tell : touch_tell
	before := make([dynamic]^Node, 0, len(n.near), context.temp_allocator)
	append(&before, ..n.near[:])
	for x in before { if !node_in(now, x) { tell(n, x, false) } }
	for x in now { if !node_in(before[:], x) { tell(n, x, true) } }
}

// ---------------- what is near a place ----------------

// `far`: from the place to the nearest part of it. `middle`: to where it is, for the ones that are over that place.
Near :: struct { node: ^Node, far, middle: f32 }

nearest_first :: proc(found: []Near) -> []^Node {
	slice.stable_sort_by(found, proc(a, b: Near) -> bool { return a.far != b.far ? a.far < b.far : a.middle < b.middle })
	out := make([]^Node, len(found), context.temp_allocator)
	for near, i in found { out[i] = near.node }
	return out
}
