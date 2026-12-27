package editor

// Multi-selection in the scene tree (Ctrl+click toggles, Shift+click selects a range) and
// copy / cut / paste of nodes through the system clipboard (so they can go to another scene or project).

import "core:strings"
import SDL "vendor:sdl2"
import "../engine"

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
		for tr, i in ed.tree_rects_prev { if tr.node == ed.selected { a = i }; if tr.node == n { b = i } }
		if a < 0 || b < 0 { clear(&sel_multi); ed.selected = n; return }
		clear(&sel_multi)
		for i in min(a, b) ..= max(a, b) { append(&sel_multi, ed.tree_rects_prev[i].node) }
		ed.selected = n
	case:
		clear(&sel_multi)
		ed.selected = n
	}
}

// The selected nodes without the scene root and without nodes whose ancestor is also selected.
sel_top_level :: proc() -> [dynamic]^Node {
	out := make([dynamic]^Node, context.temp_allocator)
	cands := make([dynamic]^Node, context.temp_allocator)
	if len(sel_multi) > 0 { append(&cands, ..sel_multi[:]) } else if ed.selected != nil { append(&cands, ed.selected) }
	for n in cands {
		if n.freed || n.parent == nil || n.parent == engine.g.root { continue }
		covered := false
		for p := n.parent; p != nil; p = p.parent { if len(sel_multi) > 0 && in_multi(p) || p == ed.selected && len(sel_multi) == 0 { covered = true; break } }
		if !covered { append(&out, n) }
	}
	return out
}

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
	SDL.SetClipboardText(strings.clone_to_cstring(strings.to_string(sb), context.temp_allocator))
	set_status("Copied %d node(s)", len(list))
	return true
}

cut_nodes :: proc() { if copy_nodes() { delete_selected() } }

paste_nodes :: proc() {
	t := SDL.GetClipboardText()
	if t == nil { return }
	defer SDL.free(rawptr(t))
	text, _ := strings.replace_all(string(t), "\r\n", "\n", context.temp_allocator) // Windows turns \n into \r\n in the clipboard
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
