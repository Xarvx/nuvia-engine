package editor

import "core:fmt"
import "core:hash"
import "core:slice"
import "core:strings"
import mu "vendor:microui"
import SDL "vendor:sdl2"
import "../engine"
import ks "../kscript"

// The open scene: opening, saving, undoing, and what is done to its nodes.
//
// A node that another scene brought (`from` says which) can only have other values here: it is added, removed, renamed and moved
// in its own scene. So what is made here goes always after what a scene brought.

// ---------------- opening and saving ----------------

scene_root :: proc() -> ^Node {
	g := engine.g
	return len(g.root.children) == 0 ? nil : g.root.children[0]
}

open_scene :: proc(path: string) -> bool {
	if scene_root() != nil { scenes_look() } // the scenes that changed on disk are read again
	problems_forget()
	scene, err := engine.load_scene(path)
	if err != "" { set_status("%s", err); return false }
	put_scene(scene)
	engine.set_text(&ed.scene_path, engine.normalize_path(path))
	scene_remember(ed.scene_path)
	ed.view3d = scene_is_3d(scene)
	ed.selected = scene
	undo_clear()
	delete(ed.snap_base)
	ed.snap_base = engine.scene_to_string(scene)
	ed.changed = false
	scene_is_saved()
	ed.cam_pos = game_center()
	ed.cam_zoom = 1
	ed.fit_pending = true
	if len(ed.problems) > 0 { set_status("Opened %s, with %d problems: see the console", ed.scene_path, len(ed.problems)) } else { set_status("Opened %s", ed.scene_path) }
	return true
}

@(private = "file")
text_mark :: proc(text: string) -> u64 { return hash.fnv64a(transmute([]byte)text) }

// The scene is on disk as it is here.
scene_is_saved :: proc() { ed.saved, ed.dirty = text_mark(ed.snap_base), false }

// ---------------- what waits for the end of the frame ----------------

// By then the field that was being written has given its text to its node, and nobody is in the middle of drawing nodes that
// are about to go away.
later :: proc(c: Cmd) {
	if writing != 0 { mu.set_focus(&ed.ui.ctx, 0) }
	append(&ed.later, c)
}

// Opens another scene; before, the toolbar asks what to do with what is not saved.
request_open :: proc(path: string) {
	if writing != 0 { mu.set_focus(&ed.ui.ctx, 0) }
	engine.set_text(&ed.want_open, path)
}

request_quit :: proc() { later(.Quit) }

do_later :: proc() {
	@(static) waited: int
	if len(ed.later) == 0 && ed.want_open == "" { waited = 0; return }
	if writing != 0 && waited < 3 { waited += 1; return } // its panel has not been drawn yet
	waited, writing = 0, 0
	list := slice.clone(ed.later[:], context.temp_allocator)
	clear(&ed.later)
	for c in list { run_command(c) }
	if ed.want_open == "" { return }
	path := strings.clone(ed.want_open, context.temp_allocator)
	engine.set_text(&ed.want_open, "")
	if ed.dirty { ask(.Unsaved, T("Unsaved changes in this scene."), path) } else { open_scene(path) }
}

quit_now :: proc() {
	saved := save_all_docs()
	saved &= tr_save()
	if ed.dirty || !saved { ask(.Unsaved, ed.dirty ? T("Unsaved changes in this scene.") : T("Something could not be saved.")) } else { ed.quit = true }
}

// Scripts, texts and the open scene. False = something could not be saved: the status says what.
save_all :: proc() -> bool {
	ok := save_all_docs()
	ok &= tr_save()
	if scene_root() != nil && ed.scene_path != "" { ok &= save_current() }
	return ok
}

save_current :: proc() -> bool {
	root := scene_root()
	if root == nil || ed.scene_path == "" { return false }
	commit_if_idle_now()
	if !engine.save_scene(root, ed.scene_path) { set_status("ERROR: could not save %s", ed.scene_path); return false }
	scene_is_saved()
	set_status("Saved %s", ed.scene_path)
	return true
}

// A new scene with one node. base = another scene it starts as, and goes on being: only what is changed here is its own.
create_scene :: proc(dir, written: string, base := "") -> bool {
	rel := new_path(dir, written, ".nscn") or_return
	kind := ed.view3d ? "Node3D" : "Node2D"
	write_new(rel, fmt.tprintf("[%s] %s\n", base != "" ? base : kind, name_from_path(rel))) or_return
	log_event(.Info, "Created scene %s", rel)
	scan_files()
	request_open(rel)
	return true
}

// "enemies/big_slime.nscn" -> "BigSlime"
name_from_path :: proc(path: string) -> string {
	sb := strings.builder_make(context.temp_allocator)
	first := true
	for c in transmute([]u8)engine.scene_stem(path) {
		if c == '_' || c == '-' || c == ' ' || c == '.' { first = true; continue }
		strings.write_byte(&sb, first && c >= 'a' && c <= 'z' ? c - 32 : c)
		first = false
	}
	return strings.builder_len(sb) > 0 ? strings.to_string(sb) : "Main"
}

// ---------------- another tree in its place ----------------

// The nodes the editor keeps are of the scene there was: none may be left, and the memory of all of them is given back.
@(private = "file")
put_scene :: proc(scene: ^Node) {
	g := engine.g
	ed.selected, ed.tree_click_node, ed.dnd_node, ed.dnd_active, ed.tree_sel_seen = nil, nil, nil, false, nil
	clear(&sel_multi)
	clear(&ed.tree_folded)
	clear(&ed.tree_rects); clear(&ed.tree_rects_prev)
	clear(&crumbs)
	mn.node, mn.dlg_node = nil, nil
	if pk.mode == .Node { pk.mode = .None }
	pk.from, pd.node, pd.on, cp.node = nil, nil, false, nil
	inspector_forget()
	for len(g.root.children) > 0 { engine.node_destroy(g.root.children[0]) }
	engine.node_add_child(g.root, scene)
	ks.gc_collect(&g.interp)
}

// Where a node is in its scene, to find it in the same one made again.
Place :: struct { path: string, steps: []int }

place_of :: proc(n: ^Node) -> (p: Place, ok: bool) {
	root := scene_root()
	if n == nil || n.freed || root == nil || !is_descendant(n, root) { return }
	steps := make([dynamic]int, context.temp_allocator)
	for m := n; m != root; m = m.parent { i, _ := slice.linear_search(m.parent.children[:], m); append(&steps, i) }
	slice.reverse(steps[:])
	return {strings.clone(engine.node_own_path(root, n), context.temp_allocator), steps[:]}, true
}

// near = when it is not there any more, what is nearest to where it was.
find_place :: proc(p: Place, near := false) -> ^Node {
	root := scene_root()
	if root == nil || p.path == "" { return root }
	if n := engine.node_get(root, p.path); n != nil { return n }
	if !near { return nil }
	n := root
	for i in p.steps { if i >= len(n.children) { break }; n = n.children[i] }
	return n
}

// Makes the open scene again as a text says, with the same nodes chosen and folded.
restore_scene :: proc(text: string) -> bool {
	scene, err := engine.parse_scene(text, ed.scene_path)
	if err != "" { set_status("the scene cannot be made again: %s", err); return false }
	Fold :: struct { at: Place, folded: bool }
	folds := make([dynamic]Fold, context.temp_allocator)
	for n, folded in ed.tree_folded { if at, ok := place_of(n); ok { append(&folds, Fold{at, folded}) } }
	others := make([dynamic]Place, context.temp_allocator)
	for n in sel_multi { if at, ok := place_of(n); ok { append(&others, at) } }
	chosen, any := place_of(ed.selected)
	picking := cp.open && cp.node == ed.selected

	put_scene(scene)
	for f in folds { if n := find_place(f.at); n != nil { ed.tree_folded[n] = f.folded } }
	if any { ed.selected = find_place(chosen, near = true) }
	for at in others { if n := find_place(at); n != nil && !in_multi(n) { append(&sel_multi, n) } }
	if len(sel_multi) < 2 || !in_multi(ed.selected) { clear(&sel_multi) }
	if picking { cp.node = ed.selected }
	ed.tree_sel_seen = ed.selected // it does not open what was folded
	if raw_data(text) != raw_data(ed.snap_base) { delete(ed.snap_base); ed.snap_base = strings.clone(text) }
	ed.changed = false
	ed.dirty = text_mark(text) != ed.saved
	return true
}

// ---------------- undo / redo ----------------

mark_changed :: proc(immediate := false) {
	ed.changed = true
	ed.dirty = true
	ed.last_change_ms = immediate ? 0 : SDL.GetTicks64()
}

// Called every frame: groups continuous edits (dragging, typing) into a single undo step.
commit_if_idle :: proc() {
	if !ed.changed { return }
	if mouse_state(nil, nil) & u32(SDL.BUTTON_LMASK) != 0 { return }
	if ed.last_change_ms != 0 && SDL.GetTicks64() - ed.last_change_ms < 350 { return }
	commit_if_idle_now()
}

commit_if_idle_now :: proc() {
	if !ed.changed { return }
	ed.changed = false
	ed.last_change_ms = 0
	defer ed.ev_specific = false
	root := scene_root()
	if root == nil { return }
	now := engine.scene_to_string(root)
	defer delete(now)
	if now != ed.snap_base {
		if !ed.ev_specific { log_event(.Change, "Edited %s", node_label(ed.selected)) }
		undo_push(now)
	}
	ed.dirty = text_mark(now) != ed.saved
}

UNDO_MAX :: 500

undo_clear :: proc() {
	for p in ed.undo { engine.text_patch_destroy(p) }
	for p in ed.redo { engine.text_patch_destroy(p) }
	clear(&ed.undo); clear(&ed.redo)
}

// The scene is now `cur`: remember how to go back to snap_base.
undo_push :: proc(cur: string) {
	append(&ed.undo, engine.text_patch_between(cur, ed.snap_base))
	if len(ed.undo) > UNDO_MAX { engine.text_patch_destroy(ed.undo[0]); ordered_remove(&ed.undo, 0) }
	for p in ed.redo { engine.text_patch_destroy(p) }
	clear(&ed.redo)
	delete(ed.snap_base)
	ed.snap_base = strings.clone(cur)
}

// Takes a patch, applies it to the text of the scene and leaves the way back in `to`.
@(private = "file")
undo_step :: proc(from, to: ^[dynamic]engine.Text_Patch) -> bool {
	commit_if_idle_now()
	if len(from) == 0 { return false }
	p := pop(from)
	defer engine.text_patch_destroy(p)
	text, ok := engine.text_patch_apply(ed.snap_base, p)
	if !ok { set_status("undo failed: the history does not fit"); return false }
	defer delete(text)
	back := engine.text_patch_between(text, ed.snap_base)
	if !restore_scene(text) { engine.text_patch_destroy(back); return false }
	append(to, back)
	return true
}

do_undo :: proc() { if undo_step(&ed.undo, &ed.redo) { log_event(.Info, "Undo") } }
do_redo :: proc() { if undo_step(&ed.redo, &ed.undo) { log_event(.Info, "Redo") } }

// ---------------- what can be done to a node ----------------

// Was it made in this scene? If another one brought it, says where it can be changed.
made_here :: proc(n: ^Node) -> bool {
	if n == nil { return false }
	if n.from == nil { return true }
	set_status("'%s' is part of %s: open that scene to change it, or detach '%s' from its scene", n.name, n.from.scene_path, engine.scene_top(n).name)
	return false
}

is_scene_root :: proc(n: ^Node) -> bool { return n == nil || n.parent == nil || n.parent == engine.g.root }

// The place of a child among its brothers, without counting `skip`.
@(private = "file")
place_among :: proc(n: ^Node, skip: ^Node = nil) -> (place: int) {
	for c in n.parent.children { if c == n { break }; if c != skip { place += 1 } }
	return
}

@(private = "file")
put_at_place :: proc(n: ^Node, place: int) {
	list := &n.parent.children
	i, _ := slice.linear_search(list[:], n)
	ordered_remove(list, i)
	brought := 0
	for c, k in list { if c.from != nil { brought = k + 1 } }
	inject_at(list, clamp(place, brought, len(list)), n)
	engine.tree_changed()
}

// Takes a node into another one, or to another place in the same one (-1 = the last). What it has inside goes with it, and it
// does not move in the view.
move_node :: proc(n, parent: ^Node, place := -1) -> bool {
	if is_scene_root(n) || is_descendant(parent, n) || !made_here(n) { return false }
	if parent != n.parent {
		at := engine.world_place(n)
		if problem := engine.node_add_child(parent, n); problem != "" { set_status("%s", problem); return false }
		engine.node_unique_name(parent, n)
		engine.world_put_back(n, at)
	}
	put_at_place(n, place < 0 ? len(parent.children) : place)
	mark_changed(true)
	return true
}

rename_node :: proc(n: ^Node, name: string) -> bool {
	s := strings.trim_space(name)
	if s == n.name { return true }
	if !made_here(n) { return false }
	if !is_scene_root(n) { for c in n.parent.children { if c != n && c.name == s { set_status("there is already a '%s' there", s); return false } } }
	old := strings.clone(n.name, context.temp_allocator)
	if engine.node_rename(n, s) != "" { set_status("The name of a node cannot be empty, nor be . or .., nor have / in it"); return false }
	log_event(.Change, "Renamed '%s' to '%s'", old, n.name)
	mark_changed(true)
	return true
}

// Puts a node that has just been made inside another one, and chooses it.
put_new :: proc(n, parent: ^Node, place := -1) -> bool {
	if problem := engine.node_add_child(parent, n); problem != "" { set_status("%s", problem); return false }
	engine.node_unique_name(parent, n)
	if place >= 0 { put_at_place(n, place) }
	ed.selected = n
	ed.tree_folded[parent] = false
	mark_changed(true)
	return true
}

add_node :: proc(kind: engine.Node_Kind) {
	parent := ed.selected != nil ? ed.selected : scene_root()
	if parent == nil { return }
	n := engine.node_new(kind)
	clear(&sel_multi)
	if put_new(n, parent) { log_event(.Add, "Added %s under '%s'", node_label(n), parent.name) }
}

delete_selected :: proc() {
	list := sel_top_level()
	if len(list) == 0 { if ed.selected != nil { set_status("The first node of a scene cannot be deleted") }; return }
	parent := list[0].parent
	gone := 0
	for n in list {
		if !made_here(n) { continue }
		log_event(.Remove, "Deleted %s", node_label(n))
		engine.node_destroy(n)
		gone += 1
	}
	if gone == 0 { return }
	clear(&sel_multi)
	ed.selected = parent
	mark_changed(true)
}

duplicate_selected :: proc() {
	list := sel_top_level()
	if len(list) == 0 { return }
	clear(&sel_multi)
	for n in list {
		twin, err := engine.parse_scene(engine.node_to_string(n), ed.scene_path)
		if err != "" { set_status("%s", err); return }
		if !put_new(twin, n.parent, place_among(n) + 1) { return }
		if len(list) > 1 { append(&sel_multi, twin) }
		log_event(.Add, "Duplicated %s", node_label(n))
	}
}

reorder_selected :: proc(by: int) {
	n := ed.selected
	if is_scene_root(n) { return }
	was := place_among(n)
	if was + by < 0 || was + by >= len(n.parent.children) || !move_node(n, n.parent, was + by) { return }
	log_event(.Move, "Reordered %s", node_label(n))
}

indent_selected :: proc() { // into the brother that is before it
	n := ed.selected
	if is_scene_root(n) { return }
	place := place_among(n)
	if place == 0 { return }
	into := n.parent.children[place - 1]
	if move_node(n, into) { log_event(.Move, "%s is now a child of '%s'", node_label(n), into.name) }
}

outdent_selected :: proc() { // out of its parent, right after it
	n := ed.selected
	if is_scene_root(n) || is_scene_root(n.parent) { return }
	out_of := n.parent
	if move_node(n, out_of.parent, place_among(out_of) + 1) { log_event(.Move, "%s moved out of '%s'", node_label(n), out_of.name) }
}

// A row of the tree dropped on another one. When it is one of several that are chosen, all of them go.
perform_drop :: proc(dragged, target: ^Node, where_: Drop_Where) {
	list := make([dynamic]^Node, context.temp_allocator)
	if in_multi(dragged) { append(&list, ..sel_top_level()[:]) } else { append(&list, dragged) }
	after := where_ == .After ? target : nil
	for n in list {
		if n == target || is_descendant(target, n) { continue }
		moved: bool
		switch {
		case where_ == .Inside: moved = move_node(n, target)
		case after != nil:      moved = move_node(n, target.parent, place_among(after, n) + 1)
		case:                   moved = move_node(n, target.parent, place_among(target, n))
		}
		if !moved { return }
		if where_ != .Inside { after = n } // the next one goes after this one
		log_event(.Move, "Dragged %s %s %s", node_label(n), where_ == .Inside ? T("into") : (where_ == .Before ? T("before") : T("after")), node_label(target))
	}
	ed.selected = dragged
}

// ---------------- scenes inside this one ----------------

// Could that scene be put in this one? Not if it has this one inside.
scene_fits :: proc(path: string) -> bool {
	if !engine.scene_uses(path, ed.scene_path) { return true }
	if engine.normalize_path(path) == ed.scene_path { set_status("A scene cannot be inside itself") } else { set_status("%s cannot be inside %s, because it already has that one inside", path, ed.scene_path) }
	return false
}

// Puts another scene inside the open one. Nothing of it is copied: what is changed there changes here.
add_scene :: proc(path: string, parent: ^Node = nil, place := -1) -> ^Node {
	into := parent != nil ? parent : scene_root()
	if into == nil || !scene_fits(path) { return nil }
	n, err := engine.instance_scene(path)
	if err != "" { set_status("%s", err); return nil }
	if n.name == "Main" { engine.node_rename(n, name_from_path(path)) } // it says nothing here
	clear(&sel_multi)
	if !put_new(n, into, place) { return nil }
	log_event(.Add, "Added %s under '%s'", node_label(n), into.name)
	return n
}

// Takes a node, with what it has inside, to a scene of its own that stays in its place: it can be used again in others.
save_as_scene :: proc(n: ^Node, dir, written: string) -> bool {
	if is_scene_root(n) || !made_here(n) { return false }
	rel := new_path(dir, written, ".nscn") or_return
	flat, deep := n.position, n.pos3
	n.position, n.pos3 = {}, {} // where it is belongs to this scene
	text := engine.node_to_string(n)
	n.position, n.pos3 = flat, deep
	write_new(rel, text) or_return
	scan_files()
	tied, err := engine.instance_scene(rel)
	if err != "" { set_status("%s", err); return false }
	engine.node_rename(tied, n.name)
	tied.position, tied.pos3 = flat, deep
	parent, place := n.parent, place_among(n)
	engine.node_destroy(n)
	clear(&sel_multi)
	put_new(tied, parent, place) or_return
	set_status("%s is now a scene of its own: %s", node_label(tied), rel)
	return true
}

// What another scene brought stays as if it had been made here: it can be changed freely, and what changes there stops coming.
detach_scene :: proc(n: ^Node) -> bool {
	if n == nil || n.scene_path == "" || !made_here(n) { return false }
	set_status("'%s' is no longer tied to %s", n.name, n.scene_path)
	engine.scene_detach(n)
	mark_changed(true)
	return true
}

// ---------------- what is wrong in the scene ----------------

Problem :: struct { error: bool, text: string }

// The engine says it while it loads: what a scene asks for and is not there, a line that means nothing...
problem_heard :: proc(error: bool, text: string) {
	append(&ed.problems, Problem{error, strings.clone(text)})
	log_event(.Error, "%s", text)
}

// What is still wrong is said again.
problems_forget :: proc() {
	for p in ed.problems { delete(p.text) }
	clear(&ed.problems)
	ks.forget_reported(&engine.g.interp)
}
