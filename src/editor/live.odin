package editor

// The "Live" tab of the console: the nodes of the game that is running, and where each one is, which can be changed.
// engine/live.odin is the other half, and tells what each file is for. What is changed here is the running game, never the scene.

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import mu "vendor:microui"
import SDL "vendor:sdl2"
import "../engine"

Live_Node :: struct {
	depth: int,
	kind, name, script: string, // part of `live.text`
	at:    [3]f64,
	axes:  int, // 2, 3, or 0 when it is nowhere
}

Live :: struct {
	text:       string, // what the game says of its nodes
	nodes:      [dynamic]Live_Node,
	chosen:     string, // the path of one; "" = none
	at:         [3]f64, // where that one is, in the fields
	mine_until: u64,    // until then the fields are not touched: the game has not had time to do what they say
	todo:       [dynamic]string, // what the game has to do and does not know yet
	watching:   bool,   // the tab is in sight, so the game writes
	stamp:      u64,
}
live: Live

// The game is over, or another one starts.
live_reset :: proc() {
	clear(&live.nodes)
	engine.set_text(&live.text, "")
	engine.set_text(&live.chosen, "")
	for order in live.todo { delete(order) }
	clear(&live.todo)
	engine.remove_file(own_file("live_tree"))
	engine.remove_file(own_file("live_cmd"))
}

// Something for the game to do: its name, and what it is about; the last word is the value. If the same thing was already waiting
// for its turn, only the last value is worth it.
live_ask :: proc(words: ..string) {
	order := strings.join(words, "\t")
	what := len(words) > 1 ? order[:len(order) - len(words[len(words) - 1])] : order
	for &o in live.todo { if strings.has_prefix(o, what) { delete(o); o = order; return } }
	append(&live.todo, order)
}

live_poll :: proc() -> (news: bool) {
	if watching := ed.console_tab == .Live; watching != live.watching { live.watching = watching; tell_game() }
	if len(live.todo) > 0 && !os.exists(own_file("live_cmd")) { // it has taken the others
		if own_write("live_cmd", strings.join(live.todo[:], "\n", context.temp_allocator)) {
			for order in live.todo { delete(order) }
			clear(&live.todo)
		}
	}
	now := SDL.GetTicks64()
	if !live.watching || now - live.stamp < 100 { return }
	live.stamp = now
	data, ok := engine.read_file(own_file("live_tree"), context.temp_allocator)
	if !ok || string(data) == live.text { return }
	engine.set_text(&live.text, string(data))
	live_read()
	return true
}

live_read :: proc() {
	clear(&live.nodes)
	text := live.text
	for line in strings.split_lines_iterator(&text) {
		f := strings.split(line, "\t", context.temp_allocator)
		if len(f) < 5 { continue }
		n := Live_Node{depth = strconv.parse_int(f[0]) or_else 0, kind = f[1], name = f[2], script = f[4]}
		for word in strings.split_iterator(&f[3], " ") {
			if n.axes < 3 { n.at[n.axes] = strconv.parse_f64(word) or_else 0; n.axes += 1 }
		}
		append(&live.nodes, n)
	}
	if live_find(live.chosen) < 0 { engine.set_text(&live.chosen, "") }
}

// The path to one of them, as a script would write it from the root of the game. The second of two that are called the same is Coin#2.
live_path :: proc(i: int) -> string {
	parts := make([dynamic]string, context.temp_allocator)
	for at := i; at >= 0; {
		n, up, same := live.nodes[at], at - 1, 1
		for ; up >= 0 && live.nodes[up].depth >= n.depth; up -= 1 { if live.nodes[up].depth == n.depth && live.nodes[up].name == n.name { same += 1 } }
		inject_at(&parts, 0, same > 1 ? fmt.tprintf("%s#%d", n.name, same) : n.name)
		at = up
	}
	return strings.join(parts[:], "/", context.temp_allocator)
}

live_find :: proc(path: string) -> int {
	if path == "" { return -1 }
	last := path[strings.last_index_byte(path, '/') + 1:]
	for n, i in live.nodes { if strings.has_prefix(last, n.name) && live_path(i) == path { return i } }
	return -1
}

live_panel :: proc(ctx: ^mu.Context) {
	if !ed.playing {
		mu.layout_row(ctx, {-1}, 44)
		mu.text(ctx, T("Play the game (F5) to see its node tree here and edit positions while it runs. Changes affect the running game only."))
		return
	}
	if len(live.nodes) == 0 { mu.layout_row(ctx, {-1}, 28); mu.label(ctx, T("Waiting for the game...")); return }
	live_fields(ctx)

	mu.layout_row(ctx, {-1}, -1)
	l := long_begin(ctx, "live", len(live.nodes), 22)
	chosen, th := live_find(live.chosen), ctx.text_height(ctx.style.font)
	small := mu.Font(&ed.ui.fonts[.Small])
	for i in l.first ..< l.last {
		n, r := live.nodes[i], long_row(l, i)
		if i == chosen { mu_fill_round(ctx, r, 4, mu_col(C_ACCENT_BG)) } else if i == l.over { mu_fill_round(ctx, r, 4, mu_col({36, 40, 51, 255})) }
		x := r.x + 8 + i32(n.depth) * 16
		kind, _ := engine.node_kind_from_name(n.kind)
		icon, tint := kind_icon(kind)
		mu.draw_icon(ctx, icon, {x, r.y + 3, 16, 16}, mu_col(tint))
		mu.draw_text(ctx, ctx.style.font, n.name, {x + 22, r.y + (r.h - th) / 2}, mu_col(C_TEXT))
		if n.script != "" { mu.draw_text(ctx, small, n.script, {x + 34 + ctx.text_width(ctx.style.font, n.name), r.y + 4}, mu_col(C_TEXT_DIM)) }
		if n.axes > 0 {
			place := n.axes == 3 ? fmt.tprintf("%.2f, %.2f, %.2f", n.at.x, n.at.y, n.at.z) : fmt.tprintf("%.0f, %.0f", n.at.x, n.at.y)
			mu.draw_text(ctx, small, place, {r.x + r.w - ctx.text_width(small, place) - 10, r.y + 4}, mu_col(C_TEXT_DIM))
		}
	}
	if long_pressed(ctx, l) && l.over >= 0 {
		engine.set_text(&live.chosen, live_path(l.over))
		live.mine_until = 0
	}
	long_end(ctx)
}

// Where the chosen one is. The fields follow it while nobody is writing in them.
@(private = "file")
live_fields :: proc(ctx: ^mu.Context) {
	button := T("Reload scripts")
	button_w := ctx.text_width(ctx.style.font, button) + 24
	i := live_find(live.chosen)
	if i < 0 || live.nodes[i].axes == 0 {
		mu.layout_row(ctx, {-button_w - ctx.style.spacing - 1, button_w}, 28)
		mu.label(ctx, i < 0 ? T("Pick a node to edit its position.") : live.chosen)
		if .SUBMIT in mu.button(ctx, button) { live_ask("reload") }
		return
	}
	n := live.nodes[i]
	NUMBER :: 92
	numbers := i32(n.axes) * (NUMBER + ctx.style.spacing)
	mu.layout_row(ctx, {-button_w - numbers - ctx.style.spacing - 1, NUMBER, NUMBER, n.axes == 3 ? NUMBER : button_w, button_w}, 28)
	mu.label(ctx, live.chosen)
	changed := false
	for k in 0 ..< n.axes {
		field := &live.at[k]
		if ctx.focus_id != mu.get_id(ctx, uintptr(field)) && SDL.GetTicks64() > live.mine_until { field^ = n.at[k] }
		changed |= .CHANGE in num(ctx, field, n.axes == 3 ? 0.05 : 1, n.axes == 3 ? "%.2f" : "%.1f")
	}
	if changed {
		live.mine_until = SDL.GetTicks64() + 800
		value := n.axes == 3 ? fmt.tprintf("Vec3(%.4f, %.4f, %.4f)", live.at.x, live.at.y, live.at.z) : fmt.tprintf("Vec2(%.4f, %.4f)", live.at.x, live.at.y)
		live_ask("set", live.chosen, "position", value)
	}
	if .SUBMIT in mu.button(ctx, button) { live_ask("reload") }
}
