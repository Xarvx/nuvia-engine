package engine

import "core:fmt"
import ks "../kscript"

// What makes itself again. A scene can be inside itself, like a tree whose branches are trees, and its script can make more of it: a fire that
// spreads, a cell that divides in two. But when each copy does it in each frame, in the next one there are twice as many, and then four times:
// in a quarter of a second there would be more nodes than anybody can play with. That is what comes out of beginning a scene again by adding it
// to the game, or of an enemy that brings another one from its own `_process`.

MANY_NODES :: 10_000

Crowd :: struct { // who fills the game
	path:   string, // a scene. The rest is about it:
	placed: int,    // how many nodes there were when they were counted
	most:   bool,   // half of them, or more, were of its copies
}

// Of a scene: what its own copies make of it.
Again :: struct {
	frame:  int, // when it was the last time (Engine.frame)
	made:   int, // nodes in that frame
	before: int, // and in the one before it
	times:  int, // for how many frames in a row it was twice as much
	until:  int, // the frame until which they make no more
}

// A script makes a scene.
scene_by_script :: proc(it: ^ks.Interp, path: string) -> (root: ^Node, err: string) {
	how_many :: proc(n: ^Node) -> (nodes: int) { nodes = 1; for c in n.children { nodes += how_many(c) }; return }
	f, own := scene_file(path), false
	if it.self != nil { for n := node_of(it.self); n != nil && !own; n = n.parent { own = n.scene_path == f.path } }
	if own {
		if why := without_end(f); why != "" {
			return nil, fmt.tprintf("%s makes itself again %s. To have more of something: from another scene, or only now and then, with a Timer. To begin a scene again: Game.change_scene(\"%s\")", f.path, why, f.path)
		}
	}
	root, err = load_scene(path)
	if own && err == "" { root.again = true; f.again.made += how_many(root) }
	return
}

@(private = "file")
without_end :: proc(f: ^Scene_File) -> string {
	TIMES  :: 3    // in a row. What spreads without doubling, like a fire, does it once or twice
	A_LOT  :: 1000 // nodes in a frame
	A_REST :: 60   // frames without trying: whoever wrote it may have put it right while it plays
	let_go :: proc(n: ^Node, path: string) {
		for c in n.children { if c.again && c.scene_path == path { node_queue_free(c) } else { let_go(c, path) } }
	}
	a := &f.again
	if g.frame != a.frame {
		in_a_row := g.frame == a.frame + 1
		a.times = in_a_row && a.before > 0 && a.made * 10 >= a.before * 19 ? a.times + 1 : 0
		a.before = in_a_row ? a.made : 0
		a.made, a.frame = 0, g.frame
	}
	if g.frame >= a.until {
		if a.times < TIMES || max(a.made, a.before) < A_LOT { return fills_the_game(f.path) ? fmt.tprintf("and again, and there are already %d nodes: it makes no more", MANY_NODES) : "" }
		let_go(g.root, f.path) // only those: the first one goes on
	}
	a.until = g.frame + A_REST
	return "in each frame, and so does each one of them: they would be twice as many each time, without end. The ones it made are gone, and it makes no more"
}

// Is `child` put inside itself without end?
endless :: proc(parent, child: ^Node) -> bool {
	MOST :: 64 // one inside another
	if child.scene_path == "" { return false }
	times := 0
	for p := parent; p != nil; p = p.parent { if p.scene_path == child.scene_path { times += 1 } }
	return times > MOST || (times > 0 && g != nil && fills_the_game(child.scene_path))
}

// Are most of the nodes, when there are too many, of the copies of that scene?
@(private = "file")
fills_the_game :: proc(path: string) -> bool {
	count :: proc(n: ^Node, path: string, inside: bool) -> (found: int) {
		here := inside || n.scene_path == path
		found = here ? 1 : 0
		for c in n.children { found += count(c, path, here) }
		return
	}
	if g.placed < MANY_NODES { return false }
	c := &g.crowd
	if c.path != path || abs(g.placed - c.placed) > c.placed / 20 { c^ = {path, g.placed, count(g.root, path, false) >= g.placed / 2} }
	return c.most
}
