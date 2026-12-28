package editor

import "core:fmt"
import "core:strings"
import mu "vendor:microui"
import SDL "vendor:sdl2"
import "../engine"
import "../uni"

// "Add node": the list of the types there are, with a search, the favourites, the last ones and what each one is for.

Node_Pick :: struct {
	open, focus: bool,
	buf:       [64]u8, len: int,
	sel:       Type_Row,
	move:      int,  // how many rows the keyboard goes up or down in this frame
	take:      bool, // the chosen one is what was wanted
	favorites: [dynamic]engine.Node_Kind,
	recents:   [dynamic]engine.Node_Kind,
}

np: Node_Pick

// A type may be in more than one section. title = the row is the name of the section.
Type_Row :: struct { section: string, kind: engine.Node_Kind, title: bool }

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
	case .Particles2D:      return {"Many small pictures that come out of it and last for a moment: fire, smoke, rain, sparks, explosions.", "fire smoke rain snow sparks dust explosion magic effect emitter vfx"}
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
	case .Particles3D:      return {"Many small pictures that come out of it and last for a moment, always facing the camera: fire, smoke, rain, sparks.", "fire smoke rain snow sparks dust explosion magic effect emitter vfx 3d"}
	case .Camera3D:         return {"The point of view of the 3D world: position, direction and field of view.", "view fov 3d"}
	case .Lamp3D:           return {"A lamp: lights what is around it, up to its range.", "light bulb point torch fire glow omni 3d"}
	case .Sun3D:            return {"The main light of the scene: direction, colour and strength.", "light lamp shadow 3d"}
	case .Sky3D:            return {"A gradient sky with ambient light and optional fog.", "background fog horizon 3d"}
	case .TouchButton:      return {"A button on the screen, for a finger or the mouse, with a text or a picture. It presses an input action, as a key does.", "mobile touch ui controls click"}
	case .Joystick:         return {"A stick on the screen, for phones. It drives four input actions (left, right, up, down).", "mobile touch ui controls gamepad"}
	case .Menu:             return {"Puts the buttons inside it in a column, or in several, and lets the player choose one with the arrows, a gamepad, a finger or the mouse.", "options list buttons ui title pause levels grid column"}
	}
	return {}
}

kind_category :: proc(k: engine.Node_Kind) -> string {
	for cat in NODE_MENU { for kk in cat.kinds { if kk == k { return cat.title } } }
	return ""
}

pick_open :: proc() {
	np.open, np.focus, np.len, np.take = true, true, 0, false
	np.sel = len(np.recents) > 0 ? {section = T("Recent"), kind = np.recents[0]} : {section = T("Visual"), kind = .Sprite2D}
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

kinds_to_csv :: proc(list: []engine.Node_Kind) -> string {
	b: strings.Builder
	strings.builder_init(&b, context.temp_allocator)
	for k, i in list { if i > 0 { strings.write_byte(&b, ',') }; strings.write_string(&b, engine.NODE_KIND_NAMES[k]) }
	return strings.to_string(b)
}

kinds_from_csv :: proc(s: string, out: ^[dynamic]engine.Node_Kind) {
	clear(out)
	for part in strings.split(s, ",", context.temp_allocator) {
		if k, ok := engine.node_kind_from_name(strings.trim_space(part)); ok { append(out, k) }
	}
}

pick_matches :: proc(k: engine.Node_Kind, q: string) -> bool {
	info := node_info(k)
	about := fmt.tprintf("%s %s %s %s", engine.NODE_KIND_NAMES[k], info.tags, info.desc, kind_category(k))
	for word in strings.fields(q, context.temp_allocator) { if !uni.has(about, word) { return false } }
	return true
}

// The rows there are for what is written.
type_rows :: proc(query: string) -> []Type_Row {
	rows := make([dynamic]Type_Row, context.temp_allocator)
	add :: proc(rows: ^[dynamic]Type_Row, section: string, kinds: []engine.Node_Kind) {
		if len(kinds) == 0 { return }
		append(rows, Type_Row{section = section, title = true})
		for k in kinds { append(rows, Type_Row{section = section, kind = k}) }
	}
	if query != "" {
		found := make([dynamic]engine.Node_Kind, context.temp_allocator)
		for cat in NODE_MENU { for k in cat.kinds { if pick_matches(k, query) { append(&found, k) } } }
		add(&rows, T("Results"), found[:])
		return rows[:]
	}
	add(&rows, T("Favorites"), np.favorites[:])
	add(&rows, T("Recent"), np.recents[:])
	for cat in NODE_MENU { add(&rows, T(cat.title), cat.kinds) }
	return rows[:]
}

// Where the chosen row is, after moving it as many rows as asked for: the titles do not count. -1 = there are none.
type_at :: proc(rows: []Type_Row, move: int) -> int {
	at := -1
	for r, i in rows { if r == np.sel { at = i; break } }
	if at < 0 { for r, i in rows { if !r.title && r.kind == np.sel.kind { at = i; break } } } // it is somewhere else now
	if at < 0 { return len(rows) > 1 ? 1 : -1 }
	step, left := move < 0 ? -1 : 1, abs(move)
	for i := at + step; i > 0 && i < len(rows) && left > 0; i += step { if !rows[i].title { at = i; left -= 1 } }
	return at
}

@(private = "file")
type_draw :: proc(ctx: ^mu.Context, r: mu.Rect, row: Type_Row, chosen, over: bool) {
	if row.title {
		small := mu.Font(&ed.ui.fonts[.Small])
		mu.draw_text(ctx, small, strings.to_upper(row.section, context.temp_allocator), {r.x + 6, r.y + 8}, mu_col(C_TEXT_DIM))
		return
	}
	icon, tint := kind_icon(row.kind)
	row_draw(ctx, r, icon, tint, engine.NODE_KIND_NAMES[row.kind], "", chosen, over)
	fav, on := is_fav(row.kind), over && ctx.mouse_pos.x >= r.x + r.w - 26 // the star
	if fav || over { mu.draw_icon(ctx, fav ? IC_STAR_FILLED : IC_STAR, {r.x + r.w - 21, r.y + 5, 16, 16}, mu_col(fav ? {255, 205, 90, 255} : on ? C_TEXT : C_TEXT_DIM)) }
	if on { ui_tip(&ed.ui, mu.get_id(ctx, engine.NODE_KIND_NAMES[row.kind]), {r.x + r.w - 26, r.y, 26, r.h}, true, fav ? T("Remove from favorites") : T("Add to favorites")) }
}

node_picker :: proc(ctx: ^mu.Context, w, h: i32) {
	if !np.open { return }
	title := T("Add node")
	cnt := mu.get_container(ctx, title)
	if cnt.rect.w == 0 || np.focus { cnt.rect = {(w - 640) / 2, max((h - 460) / 2, 40), 640, 460}; cnt.open = true; mu.bring_to_front(ctx, cnt) }
	if mu.begin_window(ctx, title, cnt.rect, {.NO_RESIZE, .NO_SCROLL}) {
		parent := ed.selected != nil ? ed.selected : scene_root()
		mu.layout_row(ctx, {-1}, 20)
		mu.label(ctx, fmt.tprintf(T("New node under: %s"), parent != nil ? parent.name : "-"))
		mu.layout_row(ctx, {-1}, 28)
		opened := np.focus
		if np.focus && ctx.mouse_pressed_bits == {} { mu.set_focus(ctx, mu.get_id(ctx, uintptr(raw_data(np.buf[:])))); np.focus = false }
		written := .CHANGE in tbox(ctx, np.buf[:], &np.len, T("Search nodes..."))

		rows := type_rows(strings.trim_space(string(np.buf[:np.len])))
		if written && len(rows) > 1 { np.sel = rows[1] } // the first one after its title
		at := type_at(rows, np.move)
		if at >= 0 { np.sel = rows[at] }
		if np.take && at >= 0 { pick_create(np.sel.kind) }

		mu.layout_row(ctx, {260, -1}, 330)
		l := long_begin(ctx, "pick_list", len(rows), 26)
		for i in l.first ..< l.last { type_draw(ctx, long_row(l, i), rows[i], i == at, i == l.over) }
		if at < 0 { mu.layout_row(ctx, {-1}, 26); mu.label(ctx, T("No node matches.")) }
		if at >= 0 && (opened || written || np.move != 0) { long_show(ctx, l, at) }
		if long_pressed(ctx, l) && !rows[l.over].title {
			k := rows[l.over].kind
			if r := long_row(l, l.over); ctx.mouse_pos.x >= r.x + r.w - 26 { pick_toggle_fav(k) } else {
				np.sel = rows[l.over]
				if clicked_twice(uintptr(l.id) + uintptr(l.over)) { pick_create(k) }
			}
		}
		long_end(ctx)
		np.move, np.take = 0, false

		// right: description
		mu.begin_panel(ctx, "pick_info")
		k := np.sel.kind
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
		if .SUBMIT in mu.button(ctx, T("Create node")) && at >= 0 { pick_create(k) }
		if .SUBMIT in mu.button(ctx, T("Cancel")) { np.open = false }
		mu.label(ctx, T("Enter = create, Esc = close, star = favorite"))
		mu.end_window(ctx)
	}
	np.open = np.open && bool(cnt.open)
	cnt.open = b32(np.open)
}

// The keyboard is for this window while it is open. false = that key is for what is being written.
picker_key :: proc(sym: SDL.Keycode) -> bool {
	if !np.open { return false }
	#partial switch sym {
	case .ESCAPE:           np.open = false
	case .UP:               np.move -= 1
	case .DOWN:             np.move += 1
	case .PAGEUP:           np.move -= 10
	case .PAGEDOWN:         np.move += 10
	case .RETURN, .KP_ENTER: np.take = true
	case: return false
	}
	return true
}
