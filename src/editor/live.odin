package editor

// "Live" tab of the console: the node tree of the game that Play started, and position editing while it runs.
// The game (Debug only) writes `.nuvia/live_tree` ~5 times a second and executes the Konsole commands the editor puts in
// `.nuvia/live_cmd`; see engine/live.odin. Edits here change the running game, never the saved scene.

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import mu "vendor:microui"
import SDL "vendor:sdl2"
import "../engine"

Live_Node :: struct { depth: int, kind, name, script, path: string, x, y: f32, has_pos: bool }

live_nodes: [dynamic]Live_Node
live_sel: int = -1
live_stamp: u64
live_raw: string
live_x, live_y: f64 // the fields being edited (copied from the selected node)
live_shown: int = -2 // which node the fields were copied for

live_dir_path :: proc() -> string { return fmt.tprintf("%s/.nuvia", ed.project_dir) }

live_clear :: proc() {
	for n in live_nodes { delete(n.kind); delete(n.name); delete(n.script); delete(n.path) }
	clear(&live_nodes)
	delete(live_raw)
	live_raw, live_sel, live_shown = "", -1, -2
	engine.remove_file(fmt.tprintf("%s/live_tree", live_dir_path()))
}

live_fake :: proc() -> bool { return os.get_env("NUVIA_EDITOR_LIVE_FAKE", context.temp_allocator) != "" } // self-test: pretend a game is running

live_poll :: proc() {
	if !ed.playing && !live_fake() { if len(live_nodes) > 0 || live_raw != "" { live_clear() }; return }
	now := SDL.GetTicks64()
	if now - live_stamp < 250 { return }
	live_stamp = now
	data, ok := engine.read_file(fmt.tprintf("%s/live_tree", live_dir_path()), context.temp_allocator)
	if !ok || string(data) == live_raw { return }
	selected_path := live_sel >= 0 && live_sel < len(live_nodes) ? strings.clone(live_nodes[live_sel].path, context.temp_allocator) : ""
	for n in live_nodes { delete(n.kind); delete(n.name); delete(n.script); delete(n.path) }
	clear(&live_nodes)
	delete(live_raw)
	live_raw = strings.clone(string(data))
	stack := make([dynamic]string, context.temp_allocator)
	text := live_raw
	for line in strings.split_lines_iterator(&text) {
		f := strings.split(line, "\t", context.temp_allocator)
		if len(f) < 6 { continue }
		depth := strconv.parse_int(f[0]) or_else 0
		for len(stack) > depth { pop(&stack) }
		append(&stack, f[2])
		n := Live_Node{depth = depth, kind = strings.clone(f[1]), name = strings.clone(f[2]), script = strings.clone(f[5])}
		n.path = strings.clone(strings.join(stack[:], "/", context.temp_allocator))
		if f[3] != "" { n.has_pos = true; n.x = f32(strconv.parse_f64(f[3]) or_else 0); n.y = f32(strconv.parse_f64(f[4]) or_else 0) }
		append(&live_nodes, n)
	}
	live_sel = -1
	for n, i in live_nodes { if n.path == selected_path { live_sel = i } }
}

live_send :: proc(cmd: string) {
	path := fmt.tprintf("%s/live_cmd", live_dir_path())
	old, _ := engine.read_file(path, context.temp_allocator)
	engine.write_file(path, transmute([]byte)strings.concatenate({string(old), cmd, "\n"}, context.temp_allocator))
}

live_panel :: proc(ctx: ^mu.Context) {
	live_poll()
	if !ed.playing && !live_fake() {
		mu.layout_row(ctx, {-1}, 44)
		mu.text(ctx, T("Play the game (F5) to see its node tree here and edit positions while it runs. Changes affect the running game only."))
		return
	}
	if len(live_nodes) == 0 { mu.layout_row(ctx, {-1}, 22); mu.label(ctx, T("Waiting for the game...")); return }
	if live_sel >= 0 && live_sel < len(live_nodes) {
		n := live_nodes[live_sel]
		if live_shown != live_sel { live_x, live_y, live_shown = f64(n.x), f64(n.y), live_sel }
		mu.layout_row(ctx, {260, 70, 100, 100, 150}, 28)
		mu.label(ctx, n.path)
		if n.has_pos {
			mu.label(ctx, T("Position"))
			cx := .CHANGE in num(ctx, &live_x, 1, "%.1f")
			cy := .CHANGE in num(ctx, &live_y, 1, "%.1f")
			if cx || cy { live_send(fmt.tprintf("set \"%s\" position Vec2(%f, %f)", n.path, live_x, live_y)) }
		}
		if .SUBMIT in mu.button(ctx, T("Reload scripts")) { live_send("reload") }
	} else {
		mu.layout_row(ctx, {-150, 150}, 28)
		mu.label(ctx, T("Pick a node to edit its position."))
		if .SUBMIT in mu.button(ctx, T("Reload scripts")) { live_send("reload") }
	}
	mu.layout_row(ctx, {-1}, 22)
	for n, i in live_nodes {
		mu.push_id(ctx, uintptr(i))
		r := mu.layout_next(ctx)
		id := mu.get_id(ctx, "live")
		mu.update_control(ctx, id, r, {})
		if live_sel == i { mu_fill_round(ctx, r, 4, mu_col(C_ACCENT_BG)) } else if ctx.hover_id == id { mu_fill_round(ctx, r, 4, mu_col({36, 40, 51, 255})) }
		th := ctx.text_height(ctx.style.font)
		label := n.script != "" ? fmt.tprintf("%s  [%s]  %s", n.name, n.kind, n.script) : fmt.tprintf("%s  [%s]", n.name, n.kind)
		mu.draw_text(ctx, ctx.style.font, label, {r.x + 8 + f32i(n.depth) * 16, r.y + (r.h - th) / 2}, mu_col(C_TEXT))
		if ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == id { live_sel = i }
		mu.pop_id(ctx)
	}
}

f32i :: proc(i: int) -> i32 { return i32(i) }
