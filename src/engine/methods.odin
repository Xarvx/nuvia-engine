package engine

import "core:math"
import "core:fmt"
import "core:strings"
import ks "../kscript"

// What a script can ask a node to do, one row each, and how a script sees a node in general. The text in `use` is what the
// arguments are checked against, what an error shows and what the editor tells about it: "jump(speed: float) -> bool".

Node_Method :: struct {
	kinds: Kinds,
	moves: bool, // it changes where the node is, or how it is turned
	use:   string,
	run:   proc(n: ^Node, a: []ks.Value) -> ks.Value, // `a`: all the arguments, already checked
	host:  ks.Host_Method, // worked out from `use`
}

NODE_METHODS := [?]Node_Method{
	// ---- the tree
	{kinds = KINDS_ALL, use = "get_node(path: String) -> Node", run = proc(n: ^Node, a: []ks.Value) -> ks.Value { return node_value(node_get(n, a[0].(string))) }},
	{kinds = KINDS_ALL, use = "get_parent() -> Node", run = proc(n: ^Node, a: []ks.Value) -> ks.Value { return node_value(n.parent) }},
	{kinds = KINDS_ALL, use = "get_children() -> Array", run = proc(n: ^Node, a: []ks.Value) -> ks.Value { return nodes_value(n.children[:]) }},
	{kinds = KINDS_ALL, use = "get_child_count() -> int", run = proc(n: ^Node, a: []ks.Value) -> ks.Value {
		count := 0
		for c in n.children { if !c.freed { count += 1 } }
		return i64(count)
	}},
	{kinds = KINDS_ALL, use = "add_child(node: Node)", run = proc(n: ^Node, a: []ks.Value) -> ks.Value {
		child := node_arg(a[0], "add_child")
		if child == nil { return nil }
		if problem := node_add_child(n, child); problem != "" { ks.rt_error(&g.interp, 0, "add_child: %s", problem) }
		return nil
	}},
	{kinds = KINDS_ALL, use = "remove_child(node: Node)", run = proc(n: ^Node, a: []ks.Value) -> ks.Value {
		child := node_arg(a[0], "remove_child")
		if child == nil { return nil }
		if child.parent != n { ks.rt_error(&g.interp, 0, "remove_child: '%s' is not a child of '%s'", child.name, n.name); return nil }
		node_remove_child(n, child)
		return nil
	}},
	{kinds = KINDS_ALL, use = "queue_free()", run = proc(n: ^Node, a: []ks.Value) -> ks.Value {
		if n == g.root { ks.rt_error(&g.interp, 0, "the root of the game cannot be freed; Game.quit() ends the game") }
		node_queue_free(n)
		return nil
	}},
	{kinds = KINDS_ALL, use = "is_inside_tree() -> bool", run = proc(n: ^Node, a: []ks.Value) -> ks.Value { return n.in_tree }},

	// ---- moving
	{kinds = KINDS_2D, moves = true, use = "translate(by: Vec2)", run = proc(n: ^Node, a: []ks.Value) -> ks.Value { give(n, &n.position, n.position + a[0].(ks.Vec2)); return nil }},
	{kinds = KINDS_2D, moves = true, use = "rotate(degrees: float)", run = proc(n: ^Node, a: []ks.Value) -> ks.Value { give(n, &n.rotation, n.rotation + f32(a[0].(f64))); return nil }},
	{kinds = KINDS_2D, moves = true, use = "look_at(target: Vec2)", run = proc(n: ^Node, a: []ks.Value) -> ks.Value {
		d := a[0].(ks.Vec2) - world_flip(node_global_transform(n).o) // both in the user's space
		if d != {} { give(n, &n.rotation, math.atan2(d.y, d.x) / DEG) }
		return nil
	}},
	{kinds = KINDS_3D, moves = true, use = "translate(by: Vec3)", run = proc(n: ^Node, a: []ks.Value) -> ks.Value { give(n, &n.pos3, n.pos3 + a[0].(ks.Vec3)); return nil }}, // in the axes of its parent
	{kinds = KINDS_3D, moves = true, use = "translate_local(by: Vec3)", run = proc(n: ^Node, a: []ks.Value) -> ks.Value { // in its own axes
		by, m := a[0].(ks.Vec3), rot_matrix(n.rot3)
		give(n, &n.pos3, n.pos3 + mat_col(m, 0) * by.x + mat_col(m, 1) * by.y + mat_col(m, 2) * by.z)
		return nil
	}},
	{kinds = KINDS_3D, moves = true, use = "rotate(degrees: Vec3)", run = proc(n: ^Node, a: []ks.Value) -> ks.Value { give(n, &n.rot3, n.rot3 + a[0].(ks.Vec3)); return nil }},
	{kinds = KINDS_3D, moves = true, use = "look_at(target: Vec3, up: Vec3 = null)", run = proc(n: ^Node, a: []ks.Value) -> ks.Value {
		give(n, &n.rot3, look_rotation(mat_col(node_global_matrix3(n), 3), a[0].(ks.Vec3), a[1].(ks.Vec3) or_else {0, 1, 0}))
		return nil
	}},
	{kinds = KINDS_3D, moves = true, use = "orbit(target: Vec3, yaw: float, pitch: float, distance: float)", run = proc(n: ^Node, a: []ks.Value) -> ks.Value { // around it and looking at it: for cameras
		t := a[0].(ks.Vec3)
		yaw, pitch := f32(a[1].(f64)) * DEG, clamp(f32(a[2].(f64)), -89, 89) * DEG
		if !give(n, &n.pos3, t + Vec3{math.sin(yaw) * math.cos(pitch), math.sin(pitch), math.cos(yaw) * math.cos(pitch)} * f32(max(a[3].(f64), 0.01))) { return nil }
		give(n, &n.rot3, look_rotation(n.pos3, t, {0, 1, 0}))
		return nil
	}},

	// ---- bodies, walkers and zones
	{kinds = KINDS_BODY2D, use = "push(impulse: Vec2)", run = proc(n: ^Node, a: []ks.Value) -> ks.Value { physics2d_push(n, dir_flip(a[0].(ks.Vec2))); return nil }},
	{kinds = {.Mesh3D}, use = "push(impulse: Vec3)", run = proc(n: ^Node, a: []ks.Value) -> ks.Value { physics3d_push(n, a[0].(ks.Vec3)); return nil }},
	{kinds = KINDS_WALKER, use = "jump(speed: float) -> bool", run = proc(n: ^Node, a: []ks.Value) -> ks.Value { // only from the floor. It tells whether it jumped
		up := f32(a[0].(f64))
		if !n.on_floor || !(n.kind == .Walker2D ? give(n, &n.velocity.y, -up) : give(n, &n.vel3.y, up)) { return false } // up, whatever the axis
		n.on_floor = false
		return true
	}},
	{kinds = {.Zone2D}, use = "overlapping() -> Array", run = proc(n: ^Node, a: []ks.Value) -> ks.Value { return nodes_value(zone2d_inside(n)) }},
	{kinds = {.Zone3D}, use = "overlapping() -> Array", run = proc(n: ^Node, a: []ks.Value) -> ks.Value { return nodes_value(zone3d_inside(n)) }},

	// ---- pictures and animations
	{kinds = KINDS_SPRITE + KINDS_PARTICLES + {.TileMap, .TouchButton, .Joystick, .Mesh3D}, use = "set_texture(path: String) -> bool", run = node_load_picture},
	{kinds = KINDS_SPRITE + KINDS_PARTICLES + {.TileMap, .TouchButton, .Joystick, .Mesh3D}, use = "load_texture(path: String) -> bool", run = node_load_picture},
	{kinds = {.AnimatedSprite2D}, use = "play(name: String = null)", run = proc(n: ^Node, a: []ks.Value) -> ks.Value {
		name, given := a[0].(string)
		if !given { name = n.animation }
		if !anim_play(n, name, !given) { ks.rt_error(&g.interp, 0, "there is no animation '%s' in %s (it has: %s)", name, n.name, anim_names(n)) }
		return nil
	}},
	{kinds = {.Mesh3D}, use = "play(name: String = null, blend: float = null)", run = proc(n: ^Node, a: []ks.Value) -> ks.Value {
		name, given := a[0].(string)
		if !given { name = n.animation }
		ok := true
		if n.pose != nil && n.pose.once && given { // it comes after the one of play_once
			next := clip_find(n.model, name)
			if next >= 0 { n.pose.back = next } else { ok = false }
		} else { ok = mesh_play(n, name, mesh_fade(n, a[1]), !given) }
		if !ok { mesh_no_clip(n, name) }
		return nil
	}},
	{kinds = {.Mesh3D}, use = "play_once(name: String = null, blend: float = null)", run = proc(n: ^Node, a: []ks.Value) -> ks.Value {
		name := a[0].(string) or_else n.animation
		if !mesh_play_once(n, name, mesh_fade(n, a[1])) { mesh_no_clip(n, name) }
		return nil
	}},
	{kinds = {.AnimatedSprite2D, .Mesh3D} + KINDS_PARTICLES, use = "stop()", run = proc(n: ^Node, a: []ks.Value) -> ks.Value { // it stays as it is. A Mesh3D goes back to rest with animation = ""
		n.playing = false
		if n.pose != nil { n.pose.once = false }
		return nil
	}},
	{kinds = {.Mesh3D}, use = "set_morph(name: String, value: float)", run = proc(n: ^Node, a: []ks.Value) -> ks.Value { // 0 = as it was, 1 = all the way
		name := a[0].(string)
		if !node_set_morph(n, name, f32(a[1].(f64))) { ks.rt_error(&g.interp, 0, "there is no morph '%s' in %s (it has: %s)", name, n.model_path, morph_names(n.model)) }
		return nil
	}},
	{kinds = {.Mesh3D}, use = "get_morph(name: String) -> float", run = proc(n: ^Node, a: []ks.Value) -> ks.Value { f, _ := node_get_morph(n, a[0].(string)); return f64(f) }},

	// ---- particles
	{kinds = KINDS_PARTICLES, use = "play()", run = proc(n: ^Node, a: []ks.Value) -> ks.Value { n.playing = true; return nil }},
	{kinds = {.Particles2D}, use = "burst(count: int, at: Vec2 = null, color = null)", run = node_burst},
	{kinds = {.Particles3D}, use = "burst(count: int, at: Vec3 = null, color = null)", run = node_burst},
	{kinds = KINDS_PARTICLES, use = "clear()", run = proc(n: ^Node, a: []ks.Value) -> ks.Value { particles_clear(n); return nil }},

	// ---- tiles. A cell is a Vec2 of whole numbers
	{kinds = {.TileMap}, use = "set_cell(x: int, y: int, id: int)", run = proc(n: ^Node, a: []ks.Value) -> ks.Value {
		if !tm_set(n, int(a[0].(i64)), int(a[1].(i64)), int(a[2].(i64))) { ks.rt_error(&g.interp, 0, "set_cell: cells go from -%d to %d, and tiles up to %d", TM_FAR, TM_FAR, TM_MOST_TILES) }
		return nil
	}},
	{kinds = {.TileMap}, use = "erase_cell(x: int, y: int)", run = proc(n: ^Node, a: []ks.Value) -> ks.Value { tm_set(n, int(a[0].(i64)), int(a[1].(i64)), -1); return nil }},
	{kinds = {.TileMap}, use = "get_cell(x: int, y: int) -> int", run = proc(n: ^Node, a: []ks.Value) -> ks.Value { return i64(tm_get(n, int(a[0].(i64)), int(a[1].(i64)))) }},
	{kinds = {.TileMap}, use = "clear()", run = proc(n: ^Node, a: []ks.Value) -> ks.Value { tm_clear(n); return nil }},
	{kinds = {.TileMap}, use = "local_to_map(position: Vec2) -> Vec2", run = proc(n: ^Node, a: []ks.Value) -> ks.Value { return cell_value(tm_local_to_map(n, dir_flip(a[0].(ks.Vec2)))) }},
	{kinds = {.TileMap}, use = "world_to_map(position: Vec2) -> Vec2", run = proc(n: ^Node, a: []ks.Value) -> ks.Value {
		return cell_value(tm_local_to_map(n, transform_xform(transform_inverse(node_global_transform(n)), world_flip(a[0].(ks.Vec2)))))
	}},
	{kinds = {.TileMap}, use = "map_to_local(cell: Vec2) -> Vec2", run = proc(n: ^Node, a: []ks.Value) -> ks.Value { return dir_flip((a[0].(ks.Vec2) + {0.5, 0.5}) * n.tile_size) }}, // its centre
}

// What a method works out for a node. False = the numbers are so large that it would be nowhere: the script hears about it.
@(private)
give :: proc(n: ^Node, to: ^$T, v: T) -> bool {
	if v - v != (T{}) { ks.rt_error(&g.interp, 0, "the numbers are too large for %s", n.name); return false }
	to^ = v
	return true
}

@(private = "file")
cell_value :: proc(c: [2]int) -> ks.Value { return ks.Vec2{f32(c.x), f32(c.y)} }

nodes_value :: proc(nodes: []^Node) -> ks.Value {
	a := ks.new_array(len(nodes))
	for n in nodes { if !n.freed { append(&a.items, node_value(n)) } }
	return a
}

@(private = "file")
node_load_picture :: proc(n: ^Node, a: []ks.Value) -> ks.Value {
	node_set(n, "texture", a[0])
	return n.texture != nil && !n.texture.missing
}

@(private = "file")
node_burst :: proc(n: ^Node, a: []ks.Value) -> ks.Value {
	at: Maybe(Vec3)
	#partial switch x in a[1] {
	case ks.Vec2: p := world_flip(x); at = Vec3{p.x, p.y, 0}
	case ks.Vec3: at = x
	}
	tint := WHITE
	if a[2] != nil {
		c, ok := color_of(a[2])
		if !ok { ks.rt_error(&g.interp, 0, "burst: the color %s", ks.must_be("like \"#ff8800\" or [1.0, 0.5, 0.0, 1.0]", a[2])); return nil }
		tint = transmute(Tint)draw_color(c)
	}
	particles_burst(n, int(a[0].(i64)), at, tint)
	return nil
}

@(private = "file")
mesh_fade :: proc(n: ^Node, given: ks.Value) -> f32 { return f32(max(given.(f64) or_else f64(n.blend), 0)) }

@(private = "file")
mesh_no_clip :: proc(n: ^Node, name: string) {
	ks.rt_error(&g.interp, 0, "there is no animation '%s' in %s (it has: %s)", name, n.model_path == "" ? "a Mesh3D without model" : n.model_path, clip_names(n.model))
}

// ---------------- nodes as values ----------------

node_value :: proc(n: ^Node) -> ks.Value {
	if n == nil || n.native.dead { return nil }
	return &n.native
}

// The node in a value: itself, or the one whose script it is. nil = it is something else, or it was freed.
node_of :: proc(v: ks.Value) -> ^Node {
	x := ks.native_of(v)
	if x == nil || x.vt != &node_vtable || x.dead { return nil }
	return cast(^Node)x.data
}

// The same for an argument of `what`: if it is not a node, the script hears about it.
node_arg :: proc(v: ks.Value, what: string) -> ^Node {
	n := node_of(v)
	if n == nil { ks.rt_error(&g.interp, 0, "%s needs a node, got %s", what, ks.type_name_of(v)) }
	return n
}

// ---------------- what KScript asks ----------------

node_vtable := ks.Native_VTable{
	get = proc(self: ^ks.Native, name: string) -> (v: ks.Value, found: bool) {
		n := cast(^Node)self.data
		v, found = node_get_value(n, name)
		if s, is_text := v.(string); is_text && s != "" {
			// scripts get their own copy: the text of a node can change or go away. The names of the choices are always there
			if p := find_prop(n.kind, name); p == nil || p.type != .Choice { v = ks.gc_string(strings.clone(s)) }
		}
		return
	},
	set = proc(self: ^ks.Native, name: string, v: ks.Value) -> (found: bool, problem: string) { return node_set(cast(^Node)self.data, name, v) },
	call = proc(it: ^ks.Interp, self: ^ks.Native, name: string, args: []ks.Value) -> (v: ks.Value, found: bool) {
		n := cast(^Node)self.data
		m := find_node_method(n.kind, name)
		if m == nil { return nil, false }
		top := it.top
		a, ok := ks.host_args(it, &m.host, args)
		if ok {
			if m.moves { between_note(n) }
			v = m.run(n, a)
		}
		it.top = top
		return v, true
	},
	use = proc(self: ^ks.Native, name: string) -> string {
		m := find_node_method((cast(^Node)self.data).kind, name)
		return m != nil ? m.use : ""
	},
	names = proc(self: ^ks.Native, out: ^[dynamic]string) {
		kind := (cast(^Node)self.data).kind
		for &p in PROPS { if kind in p.kinds { append(out, p.name) } }
		for &m in node_methods() { if kind in m.kinds { append(out, m.host.name) } }
	},
	who = proc(self: ^ks.Native, name: string) -> string { // the other kinds of node, as flat or as deep as this one, that have it
		kind := (cast(^Node)self.data).kind
		others: Kinds
		for &p in PROPS { if p.name == name || (p.also == name && name != "") { others += p.kinds } }
		for &m in node_methods() { if m.host.name == name { others += m.kinds } }
		if kind in KINDS_2D { others &= KINDS_2D } else if kind in KINDS_3D { others &= KINDS_3D }
		if others == {} { return "" }
		sb := strings.builder_make(context.temp_allocator)
		many, i := card(others), 0
		for other in others {
			if i == 4 && many > 5 { fmt.sbprintf(&sb, " and %d more", many - 4); break }
			fmt.sbprintf(&sb, "%s%s", i == 0 ? "" : i == many - 1 ? " and " : ", ", NODE_KIND_NAMES[other])
			i += 1
		}
		strings.write_string(&sb, many == 1 ? " has it" : " have it")
		return strings.to_string(sb)
	},
	trace = node_trace,
}

@(private = "file") method_places: [Node_Kind]Name_Table
@(private = "file") methods_ready: bool

// All of them, with their names and what they take.
node_methods :: proc() -> []Node_Method {
	if !methods_ready {
		methods_ready = true
		#assert(len(NODE_METHODS) < 200)
		for &m, i in NODE_METHODS {
			m.host.use = m.use
			ks.host_method(&m.host)
			for k in m.kinds { name_table_add(&method_places[k], m.host.name, i) }
		}
	}
	return NODE_METHODS[:]
}

find_node_method :: proc(kind: Node_Kind, name: string) -> ^Node_Method {
	if !methods_ready { node_methods() }
	t := &method_places[kind]
	for at := name_place(name); t[at] != 0; at += 1 { if m := &NODE_METHODS[t[at] - 1]; m.host.name == name { return m } }
	return nil
}

// GC: everything a node keeps alive besides its script instance (traversed by the Native itself).
node_trace :: proc(self: ^ks.Native) {
	n := cast(^Node)self.data
	for c in n.children { ks.gc_mark_value(&c.native) }
	if n.parent != nil { ks.gc_mark_value(&n.parent.native) } // holding a child keeps its ancestors valid
	if n.from != nil { ks.gc_mark_value(&n.from.native) }
	if n.picked != nil { ks.gc_mark_value(&n.picked.native) }
	for o in n.near { ks.gc_mark_value(&o.native) }
	for o in n.within { ks.gc_mark_value(&o.native) }
	ks.gc_mark_value(n.sig_entered)
	ks.gc_mark_value(n.sig_exited)
	ks.gc_mark_value(n.sig_finished)
}
