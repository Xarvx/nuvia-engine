package editor

import "core:fmt"
import "core:strings"
import mu "vendor:microui"
import SDL "vendor:sdl2"
import "../engine"
import "../uni"

// The tree of the open scene: its rows, and moving a node by dragging its row.
//
// What another scene brought is folded until somebody asks to see it, and its rows are dimmer: here it can have other values,
// but it cannot be moved nor removed.

scene_panel :: proc(ctx: ^mu.Context) {
	root := scene_root()
	if root == nil { mu.label(ctx, T("No scene open")); return }
	mu.layout_row(ctx, {28, 28, 28, 28, 28, 28, 28}, 26)
	if icon_button(ctx, IC_PLUS, T("Add node")) { ed.open_node_menu = true }
	if sn := ed.selected; sn != nil && sn.script_path != "" {
		if icon_button(ctx, IC_SCRIPT, T("Open this node's script"), false, {240, 200, 110, 255}) { open_script(sn.script_path) }
	} else if icon_button(ctx, IC_FILE_PLUS, T("Attach a new script to the selected node"), false, {240, 200, 110, 255}, ed.selected != nil) {
		ask_script(ed.selected)
	}
	if icon_button(ctx, IC_COPY, T("Duplicate (Ctrl+D)")) { duplicate_selected() }
	if icon_button(ctx, IC_TRASH, T("Delete (Del)"), false, C_ERR) { delete_selected() }
	if icon_button(ctx, IC_UP, T("Move up")) { reorder_selected(-1) }
	if icon_button(ctx, IC_DOWN, T("Move down")) { reorder_selected(1) }
	if icon_button(ctx, IC_SCENE, T("Make this the game's first scene")) { set_main_scene() }
	mu.layout_row(ctx, {-1}, 26)
	tbox(ctx, ed.tree_filter[:], &ed.tree_filter_len, T("Filter nodes..."))
	elsewhere := ed.tree_sel_seen != ed.selected // it was not chosen here: its row is shown
	if elsewhere {
		ed.tree_sel_seen = ed.selected
		for p := ed.selected != nil ? ed.selected.parent : nil; p != nil; p = p.parent { if is_folded(p) { ed.tree_folded[p] = false } }
	}
	sel_clean()
	query := string(ed.tree_filter[:ed.tree_filter_len])
	tree_show(query)

	panel := mu.get_current_container(ctx)
	mu.layout_row(ctx, {-1}, -1)
	l := long_begin(ctx, "tree", len(ed.tree_rows), TREE_ROW)
	ed.tree_list, ed.tree_body = l, mu.get_current_container(ctx).body
	for i in l.first ..< l.last { draw_tree_row(ctx, ed.tree_rows[i].node, long_row(l, i), ed.tree_rows[i].depth, query == "" && is_folded(ed.tree_rows[i].node)) }
	if elsewhere { for row, i in ed.tree_rows { if row.node == ed.selected { long_show(ctx, l, i); break } } }
	tree_dnd(ctx, panel)
	long_end(ctx)
	blank_right_click(ctx, .Node, ed.tree_body)
}

TREE_ROW :: 24

is_folded :: proc(n: ^Node) -> bool {
	if folded, asked := ed.tree_folded[n]; asked { return folded }
	return n.scene_path != "" && !is_scene_root(n)
}

// The rows of the tree: the nodes, but what is folded. With a filter, those whose name has it, and the ones they are inside of.
tree_show :: proc(query: string) {
	add :: proc(n: ^Node, depth: i32, query: string) -> (any: bool) {
		if n.freed { return }
		first := len(ed.tree_rows)
		append(&ed.tree_rows, Tree_Row{n, depth})
		any = uni.has(n.name, query)
		if query == "" && is_folded(n) { return }
		for c in n.children { any |= add(c, depth + 1, query) }
		if !any { resize(&ed.tree_rows, first) }
		return
	}
	clear(&ed.tree_rows)
	if root := scene_root(); root != nil { add(root, 0, query) }
}

@(private = "file")
draw_tree_row :: proc(ctx: ^mu.Context, n: ^Node, r: mu.Rect, depth: i32, folded: bool) {
	mu.push_id(ctx, uintptr(n))
	defer mu.pop_id(ctx)
	id := mu.get_id(ctx, "row")
	mu.update_control(ctx, id, r, {})
	hovered := ctx.hover_id == id
	selected := n == ed.selected || in_multi(n)
	if selected { mu_fill_round(ctx, r, 5, mu_col(n == ed.selected ? C_ACCENT_BG : [4]u8{36, 52, 84, 255})) } else if hovered { mu_fill_round(ctx, r, 5, mu_col(C_OVER)) }
	ind := depth * 14
	for k in 0 ..< depth { mu.draw_rect(ctx, {r.x + 13 + k * 14, r.y, 1, r.h}, mu_col(C_BORDER)) }
	if len(n.children) > 0 {
		cb := mu.Rect{r.x + 2 + ind, r.y + 2, 20, r.h - 4}
		cid := mu.get_id(ctx, "fold")
		mu.update_control(ctx, cid, cb, {})
		ch := ctx.hover_id == cid
		if ch { mu_fill_round(ctx, cb, 4, mu_col({50, 56, 72, 255})) }
		mu.draw_icon(ctx, folded ? IC_CHEVRON_R : IC_CHEVRON_D, {cb.x + 2, cb.y + 2, 16, 16}, mu_col(ch ? C_TEXT : C_TEXT_DIM))
		if ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == cid { ed.tree_folded[n] = !folded }
	}

	brings := n.scene_path != "" // it is another scene, with all it has
	left := r // what the buttons at the right leave free
	if engine.is_2d(n) || engine.is_3d(n) {
		if row_button(ctx, "eye", &left, n.visible ? IC_EYE : IC_EYE_OFF, C_TEXT_DIM, n.visible ? T("Hide in the editor and the game") : T("Show")) {
			n.visible = !n.visible
			log_event(.Change, "%s %s", n.visible ? "Showed" : "Hid", node_label(n))
			mark_changed(true)
		}
		if row_button(ctx, "lock", &left, n.locked ? IC_LOCK : IC_UNLOCK, n.locked ? [4]u8{255, 190, 100, 255} : C_TEXT_DIM, n.locked ? T("Unlock: it can be picked and moved again") : T("Lock: it cannot be picked or moved in the viewport"), n.locked || hovered) {
			n.locked = !n.locked
			log_event(.Change, "%s %s", n.locked ? "Locked" : "Unlocked", node_label(n))
			mark_changed(true)
		}
	}
	if n.script_path != "" {
		if row_button(ctx, "script", &left, IC_SCRIPT, {240, 200, 110, 255}, fmt.tprintf(T("Open %s"), n.script_path)) { ed.selected = n; open_script(n.script_path) }
	} else if row_button(ctx, "attach", &left, IC_FILE_PLUS, {150, 140, 100, 255}, T("Attach a new script"), hovered && !brings && n.from == nil) {
		ed.selected = n
		ask_script(n)
	}
	if brings && row_button(ctx, "scene", &left, IC_SCENE, C_ACCENT, fmt.tprintf(T("Open %s"), n.scene_path)) { request_open(n.scene_path) }
	if len(n.lost) > 0 && row_button(ctx, "lost", &left, IC_WARNING, C_WARN, T("Its scene file says things that mean nothing: see them in the inspector")) { ed.selected = n }

	ic, col := kind_icon(n.kind)
	name := selected ? [4]u8{235, 240, 255, 255} : (brings ? [4]u8{150, 190, 255, 255} : (n.from != nil ? [4]u8{160, 168, 186, 255} : C_TEXT))
	if !n.visible { col = {col[0] / 2, col[1] / 2, col[2] / 2, 255}; if !selected { name = C_TEXT_DIM } }
	mu.draw_icon(ctx, ic, {r.x + 22 + ind, r.y + 4, 16, 16}, mu_col(col))
	mu.push_clip_rect(ctx, left)
	mu.draw_text(ctx, ctx.style.font, n.name, {r.x + 44 + ind, r.y + (r.h - ctx.text_height(ctx.style.font)) / 2}, mu_col(name))
	mu.pop_clip_rect(ctx)

	if ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == id {
		ctrl, shift := ed.click_ctrl || ed.ctrl_down, ed.click_shift || ed.shift_down
		sel_click(n, ctrl, shift)
		if clicked_twice(uintptr(n)) && !ctrl && !shift { ask_rename(n) }
	}
	if right_clicked(ctx, id) { open_ctx(.Node, n, "") }
	if hovered {
		tip := engine.NODE_KIND_NAMES[n.kind]
		if brings { tip = fmt.tprintf("%s (%s)", tip, n.scene_path) } else if n.from != nil { tip = fmt.tprintf(T("%s, part of %s"), tip, n.from.scene_path) }
		ui_tip(&ed.ui, id, r, true, tip)
	}
}

// A small button at the right end of a row; `left` is what is still free. show = false: only while the pointer is on it.
@(private = "file")
row_button :: proc(ctx: ^mu.Context, key: string, left: ^mu.Rect, icon: mu.Icon, tint: [4]u8, tip: string, show := true) -> bool {
	b := mu.Rect{left.x + left.w - 24, left.y + 1, 22, left.h - 2}
	left.w -= 24
	id := mu.get_id(ctx, key)
	mu.update_control(ctx, id, b, {})
	on := ctx.hover_id == id
	if on { mu_fill_round(ctx, b, 4, mu_col(C_ACCENT_BG)); ed.cursor = .Hand }
	if on || show { mu.draw_icon(ctx, icon, {b.x + 3, b.y + 3, 16, 16}, mu_col(on ? C_TEXT : tint)) }
	if on { ui_tip(&ed.ui, id, b, true, tip) }
	return ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == id
}

ask_rename :: proc(n: ^Node) { if made_here(n) { open_name_dialog(.Rename_Node, n = n, initial = n.name) } }

ask_script :: proc(n: ^Node) { if n != nil { open_name_dialog(.Attach_Script, dir = parent_dir(ed.scene_path), n = n, initial = strings.to_lower(n.name, context.temp_allocator)) } }

is_descendant :: proc(n, ancestor: ^Node) -> bool {
	for p := n; p != nil; p = p.parent { if p == ancestor { return true } }
	return false
}

// ---------------- dragging a row ----------------

// The row under the pointer. The ones that are scrolled out of sight do not count.
tree_row_at :: proc(mx, my: i32) -> (n: ^Node, r: mu.Rect, ok: bool) {
	i := point_in(ed.tree_body, mx, my) ? long_at(ed.tree_list, mx, my, len(ed.tree_rows)) : -1
	if i < 0 || ed.tree_rows[i].node.freed { return }
	return ed.tree_rows[i].node, long_row(ed.tree_list, i), true
}

// Where something that is dropped there would go: before that row, after it or inside.
drop_target :: proc(mx, my: i32) -> (target: ^Node, where_: Drop_Where, r: mu.Rect, ok: bool) {
	target, r = tree_row_at(mx, my) or_return
	where_ = .Inside
	if n := target; !is_scene_root(n) {
		part := f32(my - r.y) / f32(max(r.h, 1))
		if part < 0.25 { where_ = .Before } else if part > 0.75 && (is_folded(n) || len(n.children) == 0) { where_ = .After } // under an open one is its first child
	}
	return target, where_, r, true
}

draw_drop_mark :: proc(ctx: ^mu.Context, r: mu.Rect, where_: Drop_Where) {
	col := mu.Color{255, 200, 80, 255}
	switch where_ {
	case .Before: mu.draw_rect(ctx, {r.x, r.y - 1, r.w, 2}, col)
	case .After:  mu.draw_rect(ctx, {r.x, r.y + r.h - 1, r.w, 2}, col)
	case .Inside: mu.draw_box(ctx, r, col); mu.draw_box(ctx, {r.x + 1, r.y + 1, r.w - 2, r.h - 2}, col)
	}
}

// While something is dragged over the tree: near its ends it scrolls, and a folded node opens when the pointer waits on it.
@(private = "file")
drag_over_tree :: proc(ctx: ^mu.Context, mx, my: i32) {
	@(static) on: ^Node
	@(static) since: u64
	EDGE :: 22
	b := ed.tree_body
	if !point_in(b, mx, my) { on = nil; return }
	cnt := mu.get_current_container(ctx)
	if my < b.y + EDGE { cnt.scroll.y = max(cnt.scroll.y - 6, 0) }
	if my > b.y + b.h - EDGE { cnt.scroll.y = min(cnt.scroll.y + 6, max(cnt.content_size.y - b.h, 0)) }
	if n, _, _ := tree_row_at(mx, my); n != on { on, since = n, SDL.GetTicks64() }
	if on != nil && len(on.children) > 0 && is_folded(on) && SDL.GetTicks64() - since > 700 { ed.tree_folded[on] = false }
}

// Drag a row onto another to put it inside, before or after. It runs inside the list, where it draws where it would go.
@(private = "file")
tree_dnd :: proc(ctx: ^mu.Context, panel: ^mu.Container) {
	@(static) prev_left: bool
	mx, my: i32
	left := mouse_state(&mx, &my) & u32(SDL.BUTTON_LMASK) != 0
	defer prev_left = left

	if fd.active { // a file (filedrag.odin)
		drag_over_tree(ctx, mx, my)
		if fd.plan.act != .None && fd.plan.on_row { draw_drop_mark(ctx, fd.plan.row, fd.plan.where_) }
		return
	}
	if left && !prev_left && ed.dnd_node == nil && ctx.hover_root == panel {
		if n, _, ok := tree_row_at(mx, my); ok && !is_scene_root(n) { ed.dnd_node, ed.dnd_start, ed.dnd_active = n, {mx, my}, false }
	}
	n := ed.dnd_node
	if n == nil { return }
	over_code := ed.tab == .Script && ed.doc != nil && point_in(code_rect(), mx, my)
	if left {
		dx, dy := mx - ed.dnd_start.x, my - ed.dnd_start.y
		if dx * dx + dy * dy > 36 { ed.dnd_active = true }
		if !ed.dnd_active { return }
		drag_over_tree(ctx, mx, my)
		if target, where_, r, ok := drop_target(mx, my); ok && !is_descendant(target, n) && n.from == nil { draw_drop_mark(ctx, r, where_) }
		drag_chip(over_code ? T("Drop: $path   (Ctrl: @ready var   Ctrl+Shift: @export var)") : n.name, mx, my)
		return
	}
	if ed.dnd_active {
		if over_code {
			script_drop_node(n, mx, my, ed.ctrl_down, ed.shift_down)
		} else if target, where_, _, ok := drop_target(mx, my); ok { perform_drop(n, target, where_) }
	}
	ed.dnd_node, ed.dnd_active = nil, false
}
