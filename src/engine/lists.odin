package engine

import "core:slice"

// The nodes of the game by what the engine does with them, so that each thing that happens in a frame goes over its own nodes
// and not over the whole tree. They are in the order of the tree: a node always comes after its parent. All of them are made
// again when something entered, left, moved or got another script or body (`g.tree_rev`).

Role :: enum u8 {
	Process,   // its script has a _process
	Physics,   // ... or a _physics_process
	Animated,  // it may be moving by itself: AnimatedSprite2D, Mesh3D
	Particles,
	Control,   // TouchButton, Joystick
	Menu,
	Solid_2D,  // Physics2D keeps a body for it: anything with a `body`, Walker2D, TileMap
	Zone_2D,
	Joint_2D,
	Solid_3D,
	Zone_3D,
	Joint_3D,
	Camera_2D,
	Camera_3D,
	Sun,
	Sky,
}

Lists :: struct {
	root: ^Node,
	rev:  int,
	of:   [Role][dynamic]^Node,
	flat: [dynamic]Hung, // what is drawn in 2D and what it hangs from (draw2d.odin)
	deep: [dynamic]Hung, // the same in 3D (render_scene.odin)
}

// A node and the place of its parent in the same list, which is always before it. -1 = it is the first one.
// With this, where everything is and whether it is seen is known in a single pass.
Hung :: struct { node: ^Node, from: int }

// The nodes with that role. Good until the tree changes: when scripts run in the middle, use a Round.
nodes_of :: proc(role: Role) -> []^Node { return lists_now().of[role][:] }

lists_now :: proc() -> ^Lists {
	l := &g.lists
	if l.root != g.root || l.rev != g.tree_rev {
		l.root, l.rev = g.root, g.tree_rev
		for &list in l.of { clear(&list) }
		clear(&l.flat)
		clear(&l.deep)
		if g.root != nil { list_branch(l, g.root, nil) }
	}
	return l
}

// The nodes above the one that is being looked at, with their place in `flat` and `deep`: they are there only when something
// inside them is drawn.
@(private = "file")
Above :: struct { up: ^Above, node: ^Node, flat, deep: int }

@(private = "file")
hang_flat :: proc(l: ^Lists, a: ^Above) -> int {
	if a == nil { return -1 }
	if a.flat < 0 {
		from := hang_flat(l, a.up)
		a.flat = len(l.flat)
		append(&l.flat, Hung{a.node, from})
	}
	return a.flat
}

@(private = "file")
hang_deep :: proc(l: ^Lists, a: ^Above) -> int {
	if a == nil { return -1 }
	if a.deep < 0 {
		from := hang_deep(l, a.up)
		a.deep = len(l.deep)
		append(&l.deep, Hung{a.node, from})
	}
	return a.deep
}

@(private = "file")
list_branch :: proc(l: ^Lists, n: ^Node, up: ^Above) {
	if n.freed { return }
	here := Above{up, n, -1, -1}
	if inst := n.native.instance; inst != nil && inst.script != nil {
		if "_process" in inst.script.funcs { append(&l.of[.Process], n) }
		if "_physics_process" in inst.script.funcs { append(&l.of[.Physics], n) }
	}
	#partial switch n.kind {
	case .Label:                   hang_flat(l, &here)
	case .ColorRect, .Sprite2D, .Shape2D:
		hang_flat(l, &here)
		if n.body != .None { append(&l.of[.Solid_2D], n) }
	case .AnimatedSprite2D:
		hang_flat(l, &here)
		append(&l.of[.Animated], n)
		if n.body != .None { append(&l.of[.Solid_2D], n) }
	case .Walker2D:                append(&l.of[.Solid_2D], n)
	case .TileMap:
		hang_flat(l, &here)
		if len(n.solid_ids) > 0 { append(&l.of[.Solid_2D], n) }
	case .Particles2D:
		hang_flat(l, &here)
		append(&l.of[.Particles], n)
	case .Zone2D:                  append(&l.of[.Zone_2D], n)
	case .Joint2D:                 append(&l.of[.Joint_2D], n)
	case .TouchButton, .Joystick:
		hang_flat(l, &here)
		append(&l.of[.Control], n)
	case .Menu:                    append(&l.of[.Menu], n)
	case .Camera2D:                append(&l.of[.Camera_2D], n)
	case .Lamp3D:                  hang_deep(l, &here)
	case .Mesh3D:
		hang_deep(l, &here)
		append(&l.of[.Animated], n)
		if n.body != .None { append(&l.of[.Solid_3D], n) }
	case .Particles3D:
		hang_deep(l, &here)
		append(&l.of[.Particles], n)
	case .Walker3D:                append(&l.of[.Solid_3D], n)
	case .Zone3D:                  append(&l.of[.Zone_3D], n)
	case .Joint3D:                 append(&l.of[.Joint_3D], n)
	case .Camera3D:                append(&l.of[.Camera_3D], n)
	case .Sun3D:                   append(&l.of[.Sun], n)
	case .Sky3D:                   append(&l.of[.Sky], n)
	}
	for c in n.children { list_branch(l, c, &here) }
}

// Goes over the nodes of a role while scripts run. The ones that leave the game before their turn do not get it; the ones that
// enter have it the next time.
//     r := round_of(.Process); for n in round_next(&r) { ... }
Round :: struct { nodes: []^Node, at, rev: int }

round_of :: proc(role: Role) -> Round { return {nodes = slice.clone(nodes_of(role), context.temp_allocator), rev = g.tree_rev} }

round_next :: proc(r: ^Round) -> (n: ^Node, ok: bool) {
	for r.at < len(r.nodes) {
		n = r.nodes[r.at]
		r.at += 1
		if r.rev == g.tree_rev || node_here(n) { return n, true }
	}
	return nil, false
}

// Is it in the game right now? Not when it left the tree, or when it or something above it was freed.
node_here :: proc(n: ^Node) -> bool {
	if !n.in_tree { return false }
	for p := n; p != nil; p = p.parent { if p.freed { return false } }
	return true
}

first_shown :: proc(role: Role) -> ^Node {
	for n in nodes_of(role) { if node_shown(n) { return n } }
	return nil
}

// Is it seen, as far as `visible` goes?
node_shown :: proc(n: ^Node) -> bool {
	for p := n; p != nil; p = p.parent { if !p.visible { return false } }
	return true
}
