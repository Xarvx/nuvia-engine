package editor

import "core:fmt"
import "core:strings"
import mu "vendor:microui"
import SDL "vendor:sdl2"
import "../engine"

// "Add node": the list of the types there are, with a search, the favourites, the last ones and what each one is for.

Node_Pick :: struct {
	open:     bool,
	focus:    bool,
	buf:      [64]u8, len: int,
	sel:      engine.Node_Kind,
	nav:      int, // keyboard: +1 / -1 asked for this frame
	click:    engine.Node_Kind, // to know a double click
	click_ms: u64,
	favorites: [dynamic]engine.Node_Kind,
	recents:   [dynamic]engine.Node_Kind,
}

np: Node_Pick

NODE_INFO :: struct { desc: string, tags: string }

node_info :: proc(k: engine.Node_Kind) -> NODE_INFO {
	switch k {
	case .Node:             return {"The simplest node: no position, no drawing. Use it to group other nodes or to hold a script with game logic.", "empty group logic"}
	case .Node2D:           return {"A node with a 2D position, rotation, scale and z-index. Parent of everything that lives in the 2D world.", "transform position 2d"}
	case .Sprite2D:         return {"Draws a PNG image at its position. Set 'texture' in the inspector or drop an image from the Files panel.", "image picture texture draw"}
	case .AnimatedSprite2D: return {"A sprite that plays frame animations (sheets cut into frames). Great for characters, coins and effects.", "animation frames sheet character"}
	case .ColorRect:        return {"A flat coloured rectangle. Perfect for prototypes, backgrounds, health bars and panels.", "rectangle box colour color panel"}
	case .Label:            return {"Draws text. Its text is translated automatically if you use language files. Supports TTF fonts.", "text font string ui"}
	case .TileMap:          return {"A grid of tiles painted with the Paint tool. Can mark tiles as solid for collisions.", "tiles grid level paint map"}
	case .Camera2D:         return {"Decides which part of the 2D world is visible. Follows its parent and can zoom.", "view follow zoom"}
	case .Shape2D:          return {"A flat box, circle or polygon with a colour. Can be solid for physics: floors, slopes, crates, balls.", "wall floor ramp ground solid box circle polygon collider hitbox physics"}
	case .Walker2D:         return {"A 2D character controller: set its velocity and it walks, jumps, climbs slopes and stops at walls.", "player enemy character controller platformer movement physics"}
	case .Zone2D:           return {"A zone that detects bodies entering or leaving (signals body_entered / body_exited). Coins, triggers, hazards.", "trigger area sensor coin detect"}
	case .Joint2D:          return {"Connects two bodies (hinge, spring, rope...) using Box2D joints.", "hinge spring rope physics connect"}
	case .Node3D:           return {"A node with a 3D position, rotation and scale. Parent of everything in the 3D world.", "transform position 3d"}
	case .Mesh3D:           return {"A 3D shape (box, sphere, cylinder, cone...) with a colour. Can be solid for physics.", "cube sphere model shape box 3d glb gltf obj texture picture"}
	case .Walker3D:         return {"A 3D character controller: walks, jumps and slides along floors and walls using Jolt physics.", "player character controller physics 3d"}
	case .Joint3D:          return {"Connects two 3D bodies: hinge, ball, spring, rope, slider or weld.", "hinge door spring rope chain physics connect 3d"}
	case .Zone3D:           return {"A 3D zone that detects bodies entering or leaving (signals body_entered / body_exited).", "trigger area sensor 3d"}
	case .Camera3D:         return {"The point of view of the 3D world: position, direction and field of view.", "view fov 3d"}
	case .Lamp3D:           return {"A lamp: lights what is around it, up to its range.", "light bulb point torch fire glow omni 3d"}
	case .Sun3D:            return {"The main light of the scene: direction, colour and strength.", "light lamp shadow 3d"}
	case .Sky3D:            return {"A gradient sky with ambient light and optional fog.", "background fog horizon 3d"}
	case .TouchButton:      return {"An on-screen button for phones. It triggers an input action like a keyboard key.", "mobile touch ui controls"}
	case .Joystick:         return {"A virtual joystick for phones. It drives four input actions (left/right/up/down).", "mobile touch ui controls gamepad"}
	}
	return {}
}

kind_category :: proc(k: engine.Node_Kind) -> string {
	for cat in NODE_MENU { for kk in cat.kinds { if kk == k { return cat.title } } }
	return ""
}

pick_open :: proc() {
	np.open, np.focus, np.len = true, true, 0
	np.sel = len(np.recents) > 0 ? np.recents[0] : .Sprite2D
}

pick_toggle_fav :: proc(k: engine.Node_Kind) {
	for f, i in np.favorites { if f == k { ordered_remove(&np.favorites, i); save_prefs(); return } }
	append(&np.favorites, k)
	save_prefs()
}

is_fav :: proc(k: engine.Node_Kind) -> bool {
	for f in np.favorites { if f == k { return true } }
	return false
}

pick_create :: proc(k: engine.Node_Kind) {
	add_node(k)
	for r, i in np.recents { if r == k { ordered_remove(&np.recents, i); break } }
	inject_at(&np.recents, 0, k)
	if len(np.recents) > 6 { resize(&np.recents, 6) }
	save_prefs()
	np.open = false
}

kind_from_name :: proc(s: string) -> (engine.Node_Kind, bool) {
	for k in engine.Node_Kind { if engine.NODE_KIND_NAMES[k] == s { return k, true } }
	return .Node, false
}

kinds_to_csv :: proc(list: []engine.Node_Kind) -> string {
	b: strings.Builder
	strings.builder_init(&b, context.temp_allocator)
	for k, i in list { if i > 0 { strings.write_byte(&b, ',') }; strings.write_string(&b, engine.NODE_KIND_NAMES[k]) }
	return strings.to_string(b)
}

kinds_from_csv :: proc(s: string, out: ^[dynamic]engine.Node_Kind) {
	clear(out)
	for part in strings.split(s, ",", context.temp_allocator) {
		if k, ok := kind_from_name(strings.trim_space(part)); ok { append(out, k) }
	}
}

pick_matches :: proc(k: engine.Node_Kind, q: string) -> bool {
	if q == "" { return true }
	info := node_info(k)
	hay := strings.to_lower(fmt.tprintf("%s %s %s %s", engine.NODE_KIND_NAMES[k], info.tags, info.desc, kind_category(k)), context.temp_allocator)
	for word in strings.fields(q, context.temp_allocator) { if !strings.contains(hay, word) { return false } }
	return true
}

pick_row :: proc(ctx: ^mu.Context, k: engine.Node_Kind, section: string, order: ^[dynamic]engine.Node_Kind) {
	append(order, k)
	mu.push_id(ctx, section)
	mu.push_id(ctx, uintptr(k))
	mu.layout_row(ctx, {-1}, 26)
	r := mu.layout_next(ctx)
	id := mu.get_id(ctx, "row")
	mu.update_control(ctx, id, r, {})
	hovered := ctx.hover_id == id
	selected := np.sel == k
	if selected { mu_fill_round(ctx, r, 5, mu_col(C_ACCENT_BG)) } else if hovered { mu_fill_round(ctx, r, 5, mu_col({36, 40, 51, 255})) }
	ic, col := kind_icon(k)
	mu.draw_icon(ctx, ic, {r.x + 6, r.y + 5, 16, 16}, mu_col(col))
	th := ctx.text_height(ctx.style.font)
	mu.draw_text(ctx, ctx.style.font, engine.NODE_KIND_NAMES[k], {r.x + 30, r.y + (r.h - th) / 2}, mu_col(C_TEXT))
	// favourite star
	sb := mu.Rect{r.x + r.w - 24, r.y + 2, 22, r.h - 4}
	sid := mu.get_id(ctx, "star")
	mu.update_control(ctx, sid, sb, {})
	sh := ctx.hover_id == sid
	fav := is_fav(k)
	if fav || hovered || sh { mu.draw_icon(ctx, fav ? IC_STAR_FILLED : IC_STAR, {sb.x + 3, sb.y + 1, 16, 16}, mu_col(fav ? [4]u8{255, 205, 90, 255} : (sh ? C_TEXT : C_TEXT_DIM))) }
	if sh { ui_tip(&ed.ui, sid, sb, true, fav ? T("Remove from favorites") : T("Add to favorites")) }
	if ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == sid { pick_toggle_fav(k) }
	else if ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == id {
		now := SDL.GetTicks64()
		if np.click == k && now - np.click_ms < 400 { pick_create(k) }
		np.sel, np.click, np.click_ms = k, k, now
	}
	mu.pop_id(ctx)
	mu.pop_id(ctx)
}

pick_header :: proc(ctx: ^mu.Context, text: string) {
	mu.layout_row(ctx, {-1}, 22)
	r := mu.layout_next(ctx)
	mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Small]), strings.to_upper(text, context.temp_allocator), {r.x + 6, r.y + 4}, mu_col(C_TEXT_DIM))
}

node_picker :: proc(ctx: ^mu.Context, w, h: i32) {
	if !np.open { return }
	title := T("Add node")
	cnt := mu.get_container(ctx, title)
	if cnt.rect.w == 0 || np.focus { cnt.rect = {(w - 640) / 2, max((h - 460) / 2, 40), 640, 460}; cnt.open = true }
	if mu.begin_window(ctx, title, cnt.rect, {.NO_RESIZE, .NO_SCROLL}) {
		parent := ed.selected != nil ? ed.selected : scene_root()
		mu.layout_row(ctx, {-1}, 20)
		mu.label(ctx, fmt.tprintf(T("New node under: %s"), parent != nil ? parent.name : "-"))
		mu.layout_row(ctx, {-1}, 28)
		if np.focus && ctx.mouse_pressed_bits == {} { mu.set_focus(ctx, mu.get_id(ctx, uintptr(raw_data(np.buf[:])))); np.focus = false }
		tbox(ctx, np.buf[:], &np.len, T("Search nodes..."))
		q := strings.to_lower(strings.trim_space(string(np.buf[:np.len])), context.temp_allocator)

		mu.layout_row(ctx, {260, -1}, 330)
		order := make([dynamic]engine.Node_Kind, context.temp_allocator)
		mu.begin_panel(ctx, "pick_list")
		if q != "" {
			any := false
			for cat in NODE_MENU { for k in cat.kinds { if pick_matches(k, q) {
				if !any { pick_header(ctx, T("Results")); any = true }
				pick_row(ctx, k, "r", &order)
			} } }
			if !any { mu.layout_row(ctx, {-1}, 26); mu.label(ctx, T("No node matches.")) }
		} else {
			if len(np.favorites) > 0 {
				pick_header(ctx, T("Favorites"))
				for k in np.favorites { pick_row(ctx, k, "f", &order) }
			}
			if len(np.recents) > 0 {
				pick_header(ctx, T("Recent"))
				for k in np.recents { pick_row(ctx, k, "c", &order) }
			}
			for cat in NODE_MENU {
				pick_header(ctx, T(cat.title))
				for k in cat.kinds { pick_row(ctx, k, "a", &order) }
			}
		}
		mu.end_panel(ctx)

		// keyboard: Up / Down move the selection, Enter creates
		if len(order) > 0 {
			cur := -1
			for k, i in order { if k == np.sel { cur = i; break } }
			if cur < 0 || (q != "" && cur >= len(order)) { cur = 0; np.sel = order[0] }
			if np.nav != 0 { cur = clamp(cur + np.nav, 0, len(order) - 1); np.sel = order[cur]; np.nav = 0 }
		}

		// right: description
		mu.begin_panel(ctx, "pick_info")
		k := np.sel
		ic, col := kind_icon(k)
		mu.layout_row(ctx, {36, -1}, 36)
		ir := mu.layout_next(ctx)
		mu.draw_icon(ctx, ic, {ir.x + 6, ir.y + 6, 22, 22}, mu_col(col))
		nr := mu.layout_next(ctx)
		mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Bold]), engine.NODE_KIND_NAMES[k], {nr.x, nr.y + 4}, mu_col(C_TEXT))
		mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Small]), T(kind_category(k)), {nr.x, nr.y + 22}, mu_col(C_TEXT_DIM))
		mu.layout_row(ctx, {-1}, 0)
		mu.text(ctx, T(node_info(k).desc))
		mu.layout_row(ctx, {-1}, 8)
		mu.layout_next(ctx)
		mu.layout_row(ctx, {-1}, 0)
		mu.text(ctx, fmt.tprintf(T("In .nscn files: [%s] Name"), engine.NODE_KIND_NAMES[k]))
		mu.end_panel(ctx)

		mu.layout_row(ctx, {150, 120, -1}, 30)
		if .SUBMIT in mu.button(ctx, T("Create node")) { pick_create(np.sel) }
		if .SUBMIT in mu.button(ctx, T("Cancel")) { np.open = false; cnt.open = false }
		mu.label(ctx, T("Enter = create, Esc = close, star = favorite"))
		mu.end_window(ctx)
	}
	if !cnt.open { np.open = false }
}

// Keyboard for the picker, called first from shortcut(); returns true when the key was used.
picker_key :: proc(sym: SDL.Keycode) -> bool {
	if !np.open { return false }
	#partial switch sym {
	case .ESCAPE: np.open = false; mu.get_container(&ed.ui.ctx, T("Add node")).open = false; return true
	case .DOWN:   np.nav = 1; return true
	case .UP:     np.nav = -1; return true
	case .RETURN, .KP_ENTER: pick_create(np.sel); mu.get_container(&ed.ui.ctx, T("Add node")).open = false; return true
	}
	return false
}
