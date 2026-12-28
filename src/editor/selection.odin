package editor

// Multi-selection in the scene tree (Ctrl+click toggles, Shift+click selects a range) and
// copy / cut / paste of nodes through the system clipboard (so they can go to another scene or project).

import "core:fmt"
import "core:math"
import "core:strings"
import "../engine"
import ks "../kscript"

sel_multi: [dynamic]^Node // every selected node when more than one; empty = just ed.selected

in_multi :: proc(n: ^Node) -> bool {
	for m in sel_multi { if m == n { return true } }
	return false
}

// Drops freed nodes and forgets the multi-selection when the primary selection left it
// (a plain click in the viewport, a search, ...).
sel_clean :: proc() {
	for i := len(sel_multi) - 1; i >= 0; i -= 1 { if sel_multi[i].freed { ordered_remove(&sel_multi, i) } }
	if len(sel_multi) > 0 && !in_multi(ed.selected) { clear(&sel_multi) }
}

sel_click :: proc(n: ^Node, ctrl, shift: bool) {
	switch {
	case ctrl:
		if len(sel_multi) == 0 && ed.selected != nil { append(&sel_multi, ed.selected) }
		if in_multi(n) {
			for m, i in sel_multi { if m == n { ordered_remove(&sel_multi, i); break } }
			ed.selected = len(sel_multi) > 0 ? sel_multi[len(sel_multi) - 1] : nil
		} else {
			append(&sel_multi, n)
			ed.selected = n
		}
	case shift && ed.selected != nil:
		a, b := -1, -1
		for row, i in ed.tree_rows { if row.node == ed.selected { a = i }; if row.node == n { b = i } }
		if a < 0 || b < 0 { clear(&sel_multi); ed.selected = n; return }
		clear(&sel_multi)
		for i in min(a, b) ..= max(a, b) { append(&sel_multi, ed.tree_rows[i].node) }
		ed.selected = n
	case:
		clear(&sel_multi)
		ed.selected = n
	}
}

// All that is chosen, be it one or several.
sel_all :: proc() -> []^Node {
	if len(sel_multi) > 0 { return sel_multi[:] }
	if ed.selected == nil || ed.selected.freed { return nil }
	one := make([]^Node, 1, context.temp_allocator)
	one[0] = ed.selected
	return one
}

// The selected nodes without the scene root and without nodes whose ancestor is also selected.
sel_top_level :: proc() -> [dynamic]^Node {
	out := make([dynamic]^Node, context.temp_allocator)
	for n in sel_all() {
		if n.freed || n.parent == nil || n.parent == engine.g.root { continue }
		covered := false
		for p := n.parent; p != nil; p = p.parent { if len(sel_multi) > 0 && in_multi(p) || p == ed.selected && len(sel_multi) == 0 { covered = true; break } }
		if !covered { append(&out, n) }
	}
	return out
}

// ---------------- to move them ----------------

Taken :: struct {
	node:  ^Node,
	own:   [3]Vec3, // its position, its rotation and its scale, as the scene has them
	place: Vec3,    // where that is in the world. 2D: x and y
	axes:  [3]Vec3, // 3D: its own ones there
}

// What the mouse has taken in a view, or the arrows, to move it, turn it or change its size: how it was then.
Grip :: struct {
	chosen: Taken,          // the one whose handles are seen
	all:    [dynamic]Taken, // the ones that change: all that is chosen, but what is inside something that also is
	from:   Vec2,           // 2D: where it was taken, from the place of that one
	press:  Vec2,           // ... and in the window: until the mouse goes far enough from there it is only a click
	still:  bool,
	turned: f32,            // 2D: how far it has gone round: it may be more than once
	done:   bool,           // something has changed
}
grip: Grip

grip_take :: proc() {
	as_it_is :: proc(n: ^Node) -> (t: Taken) {
		t.node = n
		if engine.is_3d(n) {
			m := engine.node_global_matrix3(n)
			t.own, t.place = {n.pos3, n.rot3, n.scale3}, engine.mat_col(m, 3)
			for &a, i in t.axes { a = engine.vnorm(engine.mat_col(m, i)) }
		} else {
			o := engine.node_global_transform(n).o
			t.own, t.place = {{n.position.x, n.position.y, 0}, {n.rotation, 0, 0}, {n.scale.x, n.scale.y, 1}}, {o.x, o.y, 0}
		}
		return
	}
	grip_drop()
	n := ed.selected
	if n == nil || n.freed { return }
	grip.chosen = as_it_is(n)
	if len(sel_multi) < 2 { append(&grip.all, grip.chosen); return }
	for m in sel_top_level() { if !m.locked && (engine.is_2d(n) && engine.is_2d(m) || engine.is_3d(n) && engine.is_3d(m)) { append(&grip.all, as_it_is(m)) } }
}

// The place of a button that is in a Menu is said by its Menu: to move it is to move the Menu. true = that is what is taken now.
grip_menu :: proc() -> bool {
	m := engine.menu_of(ed.selected)
	if m == nil || m.locked || len(sel_multi) > 1 { return false }
	clear(&sel_multi)
	ed.selected = m
	grip_take()
	return true
}

grip_drop :: proc() {
	clear(&grip.all)
	grip.chosen, grip.done, grip.still, grip.turned = {}, false, false, 0
}

@(private = "file")
grip_changed :: proc() { grip.done = true; mark_changed() }

// Everything is as it was when it was taken: to the last digit, which going there and back would not give.
grip_back :: proc() {
	if !grip.done { return }
	for t in grip.all {
		n := t.node
		if n.freed { continue }
		if engine.is_3d(n) { n.pos3, n.rot3, n.scale3 = t.own[0], t.own[1], t.own[2] } else { n.position, n.rotation, n.scale = t.own[0].xy, t.own[1].x, t.own[2].xy }
	}
	grip.done = false
	mark_changed()
}

// Esc while the mouse is moving something. true = it was.
grip_cancel :: proc() -> bool {
	if grip.chosen.node == nil { return false }
	grip_back()
	grip_drop()
	ed.drag, g3.active = .None, false
	return true
}

// Everything goes that far from where it was.
grip_move :: proc(by: Vec3) {
	if by == {} { grip_back(); return }
	for t in grip.all {
		if t.node.freed { continue }
		to := t.place + by
		// the property is in the axes of who uses it
		if engine.is_3d(t.node) { engine.node_set_prop(&t.node.native, "global_position", ks.Vec3(to)) } else { engine.node_set_prop(&t.node.native, "global_position", ks.Vec2(engine.world_flip(to.xy))) }
		for &x in t.node.position { x = engine.tidy(x) }
		for &x in t.node.pos3 { x = engine.tidy(x) }
	}
	grip_changed()
}

// 2D: so many degrees, each one around its own place.
grip_turn :: proc(by: f32) {
	if by == 0 { grip_back(); return }
	for t in grip.all { if !t.node.freed { t.node.rotation = engine.tidy(t.own[1].x + by) } }
	grip_changed()
}

// 3D: so many radians around an axis of the world.
grip_turn_around :: proc(axis: Vec3, by: f32) {
	if by == 0 { grip_back(); return }
	c, s := math.cos(by), math.sin(by)
	for t in grip.all {
		if t.node.freed { continue }
		axes := t.axes
		for &a in axes { a = a * c + engine.vcross(axis, a) * s + axis * (engine.vdot(axis, a) * (1 - c)) }
		if m, held := engine.node_parent_matrix3(t.node); held { // as its parent sees them
			x, y, z := engine.vnorm(engine.mat_col(m, 0)), engine.vnorm(engine.mat_col(m, 1)), engine.vnorm(engine.mat_col(m, 2))
			for &a in axes { a = {engine.vdot(x, a), engine.vdot(y, a), engine.vdot(z, a)} }
		}
		t.node.rot3 = engine.euler_from_basis(axes[0], axes[1], axes[2])
		for &x in t.node.rot3 { x = engine.tidy(x) }
	}
	grip_changed()
}

// So many times what it was, along some of its axes. steps = in tenths.
grip_scale :: proc(k: f32, axes: bit_set[0 ..< 3], steps: bool) {
	if k == 1 { grip_back(); return }
	for t in grip.all {
		if t.node.freed { continue }
		to := t.own[2]
		for i in axes {
			to[i] *= k
			fine: f32 = steps ? 10 : abs(to[i]) < 0.1 ? 1000 : 100
			to[i] = math.round(to[i] * fine) / fine
			if least: f32 = steps ? 0.1 : 0.01; abs(to[i]) < least { to[i] = t.own[2][i] < 0 ? -least : least } // never to nothing: nobody could take it any more
		}
		if engine.is_3d(t.node) { t.node.scale3 = to } else { t.node.scale = to.xy }
	}
	grip_changed()
}

// Who has been moved, for the list of events.
grip_label :: proc() -> string {
	name := node_label(ed.selected)
	return len(grip.all) > 1 ? fmt.tprintf(T("%s and %d more"), name, len(grip.all) - 1) : name
}

// ---------------- to copy them ----------------

CLIP_MAGIC :: "#nuvia-nodes\n"
CLIP_SEP   :: "\n#nuvia-next\n"

copy_nodes :: proc() -> bool {
	list := sel_top_level()
	if len(list) == 0 { return false }
	sb := strings.builder_make(context.temp_allocator)
	strings.write_string(&sb, CLIP_MAGIC)
	for n, i in list {
		if i > 0 { strings.write_string(&sb, CLIP_SEP) }
		strings.write_string(&sb, engine.node_to_string(n))
	}
	clipboard_put(strings.to_string(sb))
	set_status("Copied %d node(s)", len(list))
	return true
}

cut_nodes :: proc() { if copy_nodes() { delete_selected() } }

paste_nodes :: proc() {
	text := clipboard()
	if !strings.has_prefix(text, CLIP_MAGIC) { set_status("Nothing to paste: copy nodes first (Ctrl+C)"); return }
	parent := ed.selected != nil ? ed.selected : scene_root()
	if parent == nil { return }
	clear(&sel_multi)
	made := make([dynamic]^Node, context.temp_allocator)
	for part in strings.split(text[len(CLIP_MAGIC):], CLIP_SEP, context.temp_allocator) {
		n, err := engine.parse_scene(part, ed.scene_path)
		if err != "" { set_status("%s", err); continue }
		if !scenes_fit(n) || !put_new(n, parent) { engine.node_destroy(n); continue }
		append(&made, n)
	}
	if len(made) == 0 { return }
	if len(made) > 1 { append(&sel_multi, ..made[:]) }
	log_event(.Add, "Pasted %d node(s) under '%s'", len(made), parent.name)
}

// Can all the scenes that a node has inside be in this one?
@(private = "file")
scenes_fit :: proc(n: ^Node) -> bool {
	if n.scene_path != "" && !scene_fits(n.scene_path) { return false }
	for c in n.children { if !scenes_fit(c) { return false } }
	return true
}
