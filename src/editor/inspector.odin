package editor

import "core:fmt"
import "core:math"
import "core:os"
import "core:strconv"
import "core:strings"
import mu "vendor:microui"
import "../engine"
import ks "../kscript"

// The inspector: the properties of the node that is chosen. What a property is, and between which numbers it goes, is said in
// the table of the engine (engine.PROPS); INSPECTOR only says how each one is shown. What is changed here changes also in the
// other nodes that are chosen, and the name of what is not as it was can put it back (see prop_label).

Row :: struct {
	label:  string,  // in English, which is the key of its translation. Alone, it is a note
	prop:   string,
	step:   f32,     // what a number changes for each pixel it is dragged
	format: string,  // of a number
	long:   bool,    // a length: in 3D it is in meters and not in pixels
	live:   bool,    // a text that reaches the node with each letter, and not once it is written
	files:  []string, // a text that is the path of a file, which ends in one of these
	node:   bool,    // a text that is the path of another node
	names:  proc(n: ^Node) -> []string, // a text that is one of these, or none
	choose: string,  // the title of the list to choose from
	only:   proc(n: ^Node) -> bool, // it is there only then
	after:  proc(n: ^Node),
	draw:   proc(ctx: ^mu.Context, n: ^Node), // something that is not a property
}

Section :: struct {
	title: string, // "" = the type of the node
	kinds: engine.Kinds,
	shut:  bool,   // until somebody opens it
	rows:  []Row,
}

PICTURE_FILES := []string{".png", ".jpg", ".jpeg", ".bmp"}
MODEL_FILES   := []string{".glb", ".gltf", ".obj"}
FONT_FILES    := []string{".ttf", ".otf"}
SCRIPT_FILES  := []string{".ks"}

@(private = "file") is_solid  :: proc(n: ^Node) -> bool { return n.body != .None }
@(private = "file") is_loose  :: proc(n: ^Node) -> bool { return n.body == .Dynamic }
@(private = "file") is_moving :: proc(n: ^Node) -> bool { return n.body == .Dynamic || n.body == .Kinematic }
@(private = "file") animated  :: proc(n: ^Node) -> bool { return n.animation != "" }
@(private = "file") still     :: proc(n: ^Node) -> bool { return n.animation == "" }
@(private = "file") in_menu   :: proc(n: ^Node) -> bool { return engine.menu_of(n) != nil }
@(private = "file") pictured  :: proc(n: ^Node) -> bool { return n.texture != nil || n.texture2 != nil }
@(private = "file") has_clips :: proc(n: ^Node) -> bool { return n.animation != "" || len(engine.mesh_clips(n.model)) > 0 }

INSPECTOR := []Section{
	{title = "Node", kinds = engine.KINDS_ALL, rows = {
		{draw = name_row},
		{draw = type_rows},
		{label = "Visible", prop = "visible"},
		{label = "While paused", prop = "while_paused"},
	}},
	{title = "Transform", kinds = engine.KINDS_2D, rows = {
		{label = "Position", prop = "position", step = 1, format = "%.1f", only = proc(n: ^Node) -> bool { return !in_menu(n) }},
		{label = "Its Menu puts it in its place", only = in_menu},
		{label = "Rotation", prop = "rotation", step = 0.5, format = "%.1f deg"},
		{label = "Scale", prop = "scale", step = 0.01, format = "%.2f"},
		{label = "Z index", prop = "z_index", step = 0.1, format = "%.0f"},
		{label = "Y sort", prop = "y_sort"},
		{label = "Overlay", prop = "overlay"},
	}},
	{title = "Transform 3D", kinds = engine.KINDS_3D, rows = {
		{label = "Position", prop = "position", step = 0.05, format = "%.2f"},
		{label = "Rotation", prop = "rotation", step = 0.5, format = "%.1f"},
		{label = "Scale", prop = "scale", step = 0.01, format = "%.2f"},
		{label = "Bone", prop = "bone", choose = "Choose the bone it follows", names = parent_bones, only = proc(n: ^Node) -> bool { return n.bone != "" || len(parent_bones(n)) > 0 }},
	}},

	{kinds = {.Sprite2D}, rows = {
		{label = "Texture", prop = "texture", files = PICTURE_FILES, choose = "Choose an image"},
		{label = "Size", prop = "size", step = 1, format = "%.1f"},
		{label = "Border", prop = "border", step = 0.2, format = "%.0f", only = pictured},
		{label = "Centered", prop = "centered"},
		{label = "Flip", prop = "flip"},
		{label = "Modulate", prop = "modulate"},
		{label = "Fill", prop = "fill"},
		{label = "Glow", prop = "glow", step = 0.01, format = "%.2f"},
	}},
	{kinds = {.AnimatedSprite2D}, rows = {
		{label = "Texture", prop = "texture", files = PICTURE_FILES, choose = "Choose an image"},
		{label = "H frames", prop = "hframes", step = 0.1, format = "%.0f"},
		{label = "V frames", prop = "vframes", step = 0.1, format = "%.0f"},
		{label = "Anims", prop = "animations"},
		{label = "Like idle:0-3, run:4-9, jump:10"},
		{label = "Animation", prop = "animation", names = sprite_animations},
		{label = "Playing", prop = "playing"},
		{label = "Frame", prop = "frame", step = 0.1, format = "%.0f", only = still},
		{label = "FPS", prop = "fps", step = 0.1, format = "%.1f"},
		{label = "Loop", prop = "loop"},
		{label = "Size", prop = "size", step = 1, format = "%.1f"},
		{label = "Centered", prop = "centered"},
		{label = "Flip", prop = "flip"},
		{label = "Modulate", prop = "modulate"},
		{label = "Fill", prop = "fill"},
		{label = "Glow", prop = "glow", step = 0.01, format = "%.2f"},
	}},
	{kinds = {.ColorRect}, rows = {
		{label = "Size", prop = "size", step = 1, format = "%.1f"},
		{label = "Color", prop = "color"},
	}},
	{kinds = {.Label}, rows = {
		{label = "Text", prop = "text", live = true},
		{label = "Font", prop = "font", files = FONT_FILES, choose = "Choose a font"},
		{label = "Font size", prop = "font_size", step = 0.2, format = "%.0f"},
		{label = "Align", prop = "align"},
		{label = "Box size", prop = "size", step = 1, format = "%.1f"},
		{label = "Wrap", prop = "wrap"},
		{label = "Color", prop = "color"},
		{label = "Outline", prop = "outline", step = 0.1, format = "%.1f"},
		{label = "Outline color", prop = "outline_color"},
		{label = "Translate", prop = "translate"},
	}},
	{kinds = {.TileMap}, rows = {
		{label = "Tileset", prop = "texture", files = PICTURE_FILES, choose = "Choose a tileset image"},
		{label = "Tile size", prop = "tile_size", step = 1, format = "%.0f"},
		{label = "Solid ids", prop = "solid_tiles"},
		{label = "Modulate", prop = "modulate"},
		{draw = tile_rows},
	}},
	{kinds = engine.KINDS_PARTICLES, rows = {
		{label = "Playing", prop = "playing"},
		{draw = burst_row},
		{label = "Rate", prop = "rate", step = 0.5, format = "%.1f /s"},
		{label = "Life", prop = "life", step = 0.01, format = "%.2f s"},
		{label = "Direction", prop = "direction", step = 0.01, format = "%.2f"},
		{label = "Spread", prop = "spread", step = 0.5, format = "%.0f deg"},
		{label = "Speed", prop = "speed", step = 1, format = "%.0f", long = true},
		{label = "Gravity", prop = "gravity", step = 2, format = "%.0f", long = true},
		{label = "Drag", prop = "drag", step = 0.01, format = "%.2f"},
		{label = "Area", prop = "area", step = 1, format = "%.0f", long = true},
		{label = "Follow", prop = "follow"},
		{label = "Head start", prop = "head_start", step = 0.02, format = "%.1f s"},
		{label = "Two numbers are a least and a most: each particle gets something in between."},
	}},
	{title = "Look", kinds = engine.KINDS_PARTICLES, rows = {
		{label = "Shape", prop = "shape", only = proc(n: ^Node) -> bool { return !pictured(n) }},
		{label = "Texture", prop = "texture", files = PICTURE_FILES, choose = "Choose an image"},
		{label = "H frames", prop = "hframes", step = 0.1, format = "%.0f", only = pictured},
		{label = "V frames", prop = "vframes", step = 0.1, format = "%.0f", only = pictured},
		{label = "Size", prop = "size", step = 0.5, format = "%.1f", long = true},
		{label = "Grow", prop = "grow", step = 0.01, format = "x %.2f"},
		{label = "Angle", prop = "angle", step = 1, format = "%.0f deg"},
		{label = "Spin", prop = "spin", step = 2, format = "%.0f deg"},
		{label = "Trail", prop = "trail", step = 0.001, format = "%.3f s"},
		{label = "Color", prop = "color"},
		{label = "Colors", prop = "colors"},
		{label = "The colors that each one goes through, from its birth to its end."},
		{label = "Glow", prop = "glow", step = 0.01, format = "%.2f"},
	}},
	{kinds = {.Camera2D}, rows = {{label = "Zoom", prop = "zoom", step = 0.01, format = "%.2f"}}},
	{kinds = {.Shape2D, .Zone2D}, rows = {
		{label = "Shape", prop = "shape", after = proc(n: ^Node) { if n.outline == .Polygon { outline_seed(n) } }},
		{draw = polygon_note, only = proc(n: ^Node) -> bool { return n.outline == .Polygon }},
		{label = "Size", prop = "size", step = 1, format = "%.1f", only = proc(n: ^Node) -> bool { return n.outline != .Polygon }},
		{label = "Color", prop = "color"},
	}},
	{kinds = {.Walker2D}, rows = {
		{label = "Radius", prop = "radius", step = 0.5, format = "%.1f"},
		{label = "Height", prop = "height", step = 0.5, format = "%.1f"},
		{label = "Gravity", prop = "gravity", step = 5, format = "%.0f"},
		{label = "Max slope", prop = "max_slope", step = 0.5, format = "%.0f deg"},
		{label = "Velocity", prop = "velocity", step = 1, format = "%.0f"},
	}},
	{kinds = {.Walker3D}, rows = {
		{label = "Radius", prop = "radius", step = 0.01, format = "%.2f"},
		{label = "Height", prop = "height", step = 0.02, format = "%.2f"},
		{label = "Gravity", prop = "gravity", step = 0.1, format = "%.1f"},
		{label = "Max slope", prop = "max_slope", step = 0.5, format = "%.0f deg"},
		{label = "Velocity", prop = "velocity", step = 0.05, format = "%.2f"},
	}},
	{kinds = {.TouchButton}, rows = {
		{label = "Text", prop = "text", live = true},
		{label = "Action", prop = "action"},
		{label = "Enabled", prop = "enabled"},
		{label = "Size", prop = "size", step = 1, format = "%.0f"},
		{label = "Texture", prop = "texture", files = PICTURE_FILES, choose = "Choose an image"},
		{label = "Texture down", prop = "texture_down", files = PICTURE_FILES, choose = "Choose an image", only = pictured},
		{label = "Border", prop = "border", step = 0.2, format = "%.0f", only = pictured},
		{label = "Color", prop = "color"},
		{label = "Text color", prop = "text_color"},
		{label = "Outline", prop = "outline", step = 0.1, format = "%.1f"},
		{label = "Outline color", prop = "outline_color"},
		{label = "Font", prop = "font", files = FONT_FILES, choose = "Choose a font"},
		{label = "Font size", prop = "font_size", step = 0.2, format = "%.0f"},
		{label = "Translate", prop = "translate"},
		{label = "It stays in its place on the screen, wherever the camera is"},
	}},
	{kinds = {.Joystick}, rows = {
		{label = "Actions", prop = "action"},
		{label = "Actions: left,right,up,down"},
		{label = "Enabled", prop = "enabled"},
		{label = "Radius", prop = "radius", step = 0.5, format = "%.0f"},
		{label = "Deadzone", prop = "deadzone", step = 0.01, format = "%.2f"},
		{label = "Area", prop = "area", step = 1, format = "%.0f"},
		{label = "It comes to a finger that lands in its area. With 0 it stays in its place."},
		{label = "Texture", prop = "texture", files = PICTURE_FILES, choose = "Choose an image"},
		{label = "Stick texture", prop = "texture_stick", files = PICTURE_FILES, choose = "Choose an image"},
		{label = "Color", prop = "color"},
	}},
	{kinds = {.Menu}, rows = {
		{label = "Columns", prop = "columns", step = 0.05, format = "%.0f"},
		{label = "Gap", prop = "gap", step = 0.5, format = "%.0f"},
		{label = "Picked color", prop = "picked_color"},
		{label = "Alone", prop = "alone"},
		{label = "Alone: while it is seen, what is under it cannot be touched"},
		{draw = menu_rows},
	}},

	{kinds = {.Mesh3D}, rows = {
		{label = "Shape", prop = "shape"},
		{label = "Model", prop = "model", files = MODEL_FILES, choose = "Choose a 3D model"},
		{label = "Animation", prop = "animation", names = proc(n: ^Node) -> []string { return engine.mesh_clips(n.model) }, only = has_clips},
		{label = "Playing", prop = "playing", only = animated},
		{label = "Loop", prop = "loop", only = animated},
		{label = "Speed", prop = "play_speed", step = 0.01, format = "%.2f", only = animated},
		{label = "Blend", prop = "blend", step = 0.01, format = "%.2f s", only = animated},
		{draw = morph_rows},
		{label = "Size", prop = "size", step = 0.05, format = "%.2f"},
		{label = "Color", prop = "color"},
		{label = "Glow", prop = "glow", step = 0.02, format = "%.2f"},
		{label = "Texture", prop = "texture", files = PICTURE_FILES, choose = "Choose an image"},
		{label = "Repeat", prop = "texture_repeat", step = 0.1, format = "%.1f", only = proc(n: ^Node) -> bool { return n.texture != nil || n.model != nil }},
	}},
	{kinds = {.Zone3D}, rows = {
		{label = "Shape", prop = "shape"},
		{label = "Size", prop = "size", step = 0.05, format = "%.2f"},
	}},
	{kinds = {.Camera3D}, rows = {
		{label = "FOV", prop = "fov", step = 0.5, format = "%.0f deg"},
		{label = "Near", prop = "near", step = 0.01, format = "%.2f"},
		{label = "Far", prop = "far", step = 1, format = "%.0f"},
	}},
	{kinds = {.Sun3D}, rows = {
		{label = "Energy", prop = "energy", step = 0.02, format = "%.2f"},
		{label = "Color", prop = "color"},
		{label = "Bands", prop = "bands", step = 0.1, format = "%.0f"},
		{label = "Shadow", prop = "shadow", step = 0.01, format = "%.2f"},
		{label = "Shadow range", prop = "shadow_range", step = 0.5, format = "%.0f"},
		{label = "The sun shines along its -Z. Bands 0 = smooth, 3-5 = soft toon."},
	}},
	{kinds = {.Lamp3D}, rows = {
		{label = "Energy", prop = "energy", step = 0.02, format = "%.2f"},
		{label = "Range", prop = "range", step = 0.05, format = "%.2f"},
		{label = "Color", prop = "color"},
		{label = "Shadow", prop = "shadow", step = 0.01, format = "%.2f"},
	}},
	{kinds = {.Sky3D}, rows = {
		{label = "Top", prop = "top"},
		{label = "Bottom", prop = "bottom"},
		{label = "Ambient", prop = "ambient", step = 0.02, format = "%.2f"},
		{label = "Fog", prop = "fog", step = 0.001, format = "%.3f"},
	}},

	{kinds = engine.KINDS_JOINT, rows = {
		{label = "Type", prop = "type"},
		{label = "Body a", prop = "a", node = true, choose = "Choose the body that moves"},
		{label = "Body b", prop = "b", node = true, choose = "Choose what it hangs from"},
		{label = "a moves, b = what it hangs from (empty = world)"},
		{label = "Collide", prop = "collide"},
		{label = "Limit", prop = "limit", step = 0.5, format = "%.2f"},
		{label = "Motor", prop = "motor_speed", step = 1, format = "%.1f"},
		{label = "Motor max", prop = "motor_force", step = 10, format = "%.0f"},
		{label = "Length", prop = "length", step = 1, format = "%.2f"},
		{label = "Hertz", prop = "hertz", step = 0.05, format = "%.2f"},
		{label = "Damping", prop = "damping", step = 0.01, format = "%.2f"},
		{label = "Break force", prop = "break_force", step = 10, format = "%.0f"},
	}},

	{title = "Physics", kinds = engine.KINDS_BODY, rows = {
		{label = "Body", prop = "body"},
		{label = "Shape", prop = "shape", only = proc(n: ^Node) -> bool { return is_solid(n) && n.kind != .Shape2D && n.kind != .Mesh3D }}, // theirs is above
		{label = "Friction", prop = "friction", step = 0.01, format = "%.2f", only = is_solid},
		{label = "Bounce", prop = "bounce", step = 0.01, format = "%.2f", only = is_solid},
		{label = "Mass", prop = "mass", step = 0.05, format = "%.2f", only = is_loose},
		{label = "Gravity scale", prop = "gravity_scale", step = 0.01, format = "%.2f", only = is_loose},
		{label = "Lock rotation", prop = "lock_rotation", only = is_loose},
		{label = "Velocity", prop = "velocity", step = 0.5, format = "%.1f", only = is_moving},
		{label = "Spin", prop = "spin", step = 0.5, format = "%.1f", only = is_moving},
	}},
	{title = "Collision layers", kinds = engine.KINDS_LAYERS, shut = true, rows = {
		{label = "Layer (what I am)", prop = "layer"},
		{label = "Mask (what I hit)", prop = "mask", only = proc(n: ^Node) -> bool { return n.kind not_in engine.KINDS_ZONE }},
		{label = "Mask (what I detect)", prop = "mask", only = proc(n: ^Node) -> bool { return n.kind in engine.KINDS_ZONE }},
	}},
}

// ---------------- the panel ----------------

// The field being written, if any. When another node is chosen, the inspector goes on with the old one for one more frame: so
// the field sees that it was left, and what was written in it goes to its node and not to the other.
writing: mu.Id
writing_seen: mu.Frame_Index // the last time it was drawn
writing_off: bool // Esc: what was written is not wanted

@(private = "file")
insp: struct {
	node:     ^Node,
	base:     ^Node,       // the same node, as it was before anybody changed it
	fields:   map[string]^Field, // what is written in each one
	held:     mu.Id,       // a whole number that is being dragged, and where it goes between two of them
	fraction: f64,
	slots, slots_prev: [dynamic]File_Slot,
}

// Where the file of a property is shown: another one can be dropped there.
File_Slot :: struct { r: mu.Rect, prop: string, files: []string }

insp_body: mu.Rect // where the panel is

// The nodes of the scene that was open are going away.
inspector_forget :: proc() {
	insp.node, insp.base = nil, nil
	if writing != 0 { mu.set_focus(&ed.ui.ctx, 0); writing = 0 }
}

inspector_panel :: proc(ctx: ^mu.Context) {
	insp_body = mu.get_current_container(ctx).body
	n := ed.selected
	insp.slots, insp.slots_prev = insp.slots_prev, insp.slots
	clear(&insp.slots)
	if writing != 0 && insp.node != n {
		if ctx.focus_id == writing { mu.set_focus(ctx, 0) }
		if insp.node != nil && !insp.node.freed { n = insp.node } else { writing = 0 }
	}
	insp.node = n
	if n == nil { mu.label(ctx, T("Nothing selected")); return }
	insp.base = engine.node_base(n)
	if len(sel_multi) > 1 { mu_row(ctx, {-1}, 0); mu.label(ctx, fmt.tprintf(T("%d nodes selected: edits apply to all"), len(sel_multi))) }
	for &s in INSPECTOR {
		if n.kind not_in s.kinds { continue }
		title := s.title == "" ? engine.NODE_KIND_NAMES[n.kind] : T(s.title)
		if .ACTIVE not_in mu.header(ctx, title, s.shut ? {} : {.EXPANDED}) { continue }
		mu.push_id(ctx, uintptr(n))
		for &r in s.rows { row(ctx, n, &r) }
		mu.pop_id(ctx)
	}
	script_section(ctx, n)
	exports_section(ctx, n)
	lost_section(ctx, n)
}

@(private = "file")
row :: proc(ctx: ^mu.Context, n: ^Node, r: ^Row) {
	if r.only != nil && !r.only(n) { return }
	if r.draw != nil { r.draw(ctx, n); return }
	if r.prop == "" { note(ctx, T(r.label)); return }
	p := engine.find_prop(n.kind, r.prop)
	if p == nil { return }
	mu.push_id(ctx, r.label)
	defer mu.pop_id(ctx)
	label := T(r.label)
	if p.type == .Color { color_row(ctx, label, n, p); return }
	value := engine.prop_get(n, p)
	#partial switch p.type {
	case .Bool:
		@(static) on: bool // microui knows a box by where its value is, so it is always the same place
		on = value.(bool)
		mu.layout_row(ctx, {label_w, -1}, 0)
		prop_label(ctx, label, n, p)
		if .CHANGE in mu.checkbox(ctx, "", &on) { put(n, p, on, true) }
	case .Choice:
		names := p.names()
		mu.layout_row(ctx, {label_w, -1}, 0)
		prop_label(ctx, label, n, p)
		if picked := choice(ctx, names, value.(string)); picked >= 0 { put(n, p, names[picked], true) }
	case .Layers: layers_rows(ctx, label, n, p)
	case .Text:   text_row(ctx, n, p, r, label, value.(string))
	case .Colors: colors_row(ctx, n, p, label)
	case .Range:
		step, format := step_of(n, r)
		range_row(ctx, n, p, label, step, format)
	case: numbers_row(ctx, n, p, r, label, value)
	}
	if r.after != nil { for t in targets(n, p) { r.after(t) } }
}

note :: proc(ctx: ^mu.Context, text: string) {
	small := mu.Font(&ed.ui.fonts[.Small])
	width := mu.get_current_container(ctx).body.w - 3 * ctx.style.padding
	for line in wrap_text(&ed.ui, .Small, text, width) {
		mu_row(ctx, {-1}, 16)
		r := mu.layout_next(ctx)
		mu.draw_text(ctx, small, line, {r.x + 2, r.y}, mu_col(C_TEXT_DIM))
	}
}

// ---------------- giving a value ----------------

// The nodes a change goes to: this one, and the others that are chosen and have the same.
targets :: proc(n: ^Node, p: ^engine.Prop) -> []^Node {
	out := make([dynamic]^Node, context.temp_allocator)
	append(&out, n)
	if n != ed.selected { return out[:] }
	for m in sel_multi {
		if m == n || m.freed { continue }
		if q := engine.find_prop(m.kind, p.name); q != nil && q.type == p.type { append(&out, m) }
	}
	return out[:]
}

set_or_say :: proc(n: ^Node, p: ^engine.Prop, v: ks.Value) -> bool {
	problem := engine.prop_set(n, p, v, soft = true) // a number past its limit stays at the limit
	if problem != "" { set_status("'%s' %s", p.name, problem) }
	return problem == ""
}

// Gives the node, and the others that are chosen, that value. done = false: more like it are coming, so together they are one
// step to undo.
put :: proc(n: ^Node, p: ^engine.Prop, v: ks.Value, done := false) -> bool {
	for t in targets(n, p) { set_or_say(t, engine.find_prop(t.kind, p.name), v) or_return }
	mark_changed(done)
	return true
}

// Only one of the numbers of a vector: changing x leaves the y of each node alone.
put_part :: proc(n: ^Node, p: ^engine.Prop, part: int, x: f64, done := false) {
	for t in targets(n, p) {
		q := engine.find_prop(t.kind, p.name)
		v := engine.prop_get(t, q)
		#partial switch &old in v {
		case ks.Vec2: old[part] = f32(x)
		case ks.Vec3: old[part] = f32(x)
		case: v = x
		}
		set_or_say(t, q, v)
	}
	mark_changed(done)
}

// Puts a property back as it was: as the scene that brought the node says, or as in a new one.
put_back :: proc(n: ^Node, p: ^engine.Prop) {
	for t in targets(n, p) { engine.prop_reset(t, engine.node_base(t), engine.find_prop(t.kind, p.name)) }
	mark_changed(true)
}

// Gives a node the file of one of its properties, or of its script. "" = none.
give_file :: proc(n: ^Node, prop, path: string) {
	if path != "" && !os.exists(project_path(path)) { set_status("there is no file %s", path); return }
	if prop == "script" {
		if path == n.script_path { return }
		if problem := engine.attach_script(n, path); problem != "" { set_status("%s", problem) }
		mark_changed(true)
		return
	}
	p := engine.find_prop(n.kind, prop)
	if p == nil { return }
	old := strings.clone(n.model_path, context.temp_allocator)
	put(n, p, path, true)
	if prop == "model" && path != "" && n.model == nil {
		put(n, p, old, true)
		set_status("cannot read the model %s (see Output)", path)
	}
}

// ---------------- the name of a property ----------------

// It can be dragged to the code (propdrag.odin). While the property is not as it was, passing over it shows an arrow that puts
// it back; when it is one that another scene brought, the name is also in another colour.
prop_label :: proc(ctx: ^mu.Context, label: string, n: ^Node, p: ^engine.Prop) {
	changed := p.flags & {.Read, .Unsaved} == {} && !engine.prop_same(n, insp.base, p)
	r, back := name_cell(ctx, label, p.name, changed, engine.scene_top(n).scene_path != "")
	if back { put_back(n, p) }
	if doc, found := doc_lookup(p.name, engine.NODE_KIND_NAMES[n.kind]); found && !changed { cell_tip(ctx, r, doc.desc) }
}

@(private = "file")
cell_tip :: proc(ctx: ^mu.Context, r: mu.Rect, text: string) {
	over := mu.mouse_over(ctx, r) && ctx.mouse_down_bits == {}
	ui_tip(&ed.ui, mu.get_id(ctx, "tip"), r, over, text)
}

name_cell :: proc(ctx: ^mu.Context, label, name: string, changed, inside: bool) -> (r: mu.Rect, back: bool) {
	r = mu.layout_next(ctx)
	seen := mu.check_clip(ctx, r) != .ALL
	font := mu.Font(&ed.ui.fonts[.Sans])
	if ctx.text_width(font, label) > r.w - 4 { font = mu.Font(&ed.ui.fonts[.Small]) }
	mu.push_clip_rect(ctx, r)
	mu.draw_text(ctx, font, label, {r.x + 2, r.y + (r.h - ctx.text_height(font)) / 2}, mu_col(changed && inside ? C_LINK : C_TEXT))
	mu.pop_clip_rect(ctx)
	if seen && name != "" { append(&pd.rects, Prop_Rect{r, name}) }
	if !changed { return }
	b := mu.Rect{r.x + r.w - 20, r.y + (r.h - 20) / 2, 20, 20}
	id := mu.get_id(ctx, "back")
	mu.update_control(ctx, id, b, {})
	if mu.mouse_over(ctx, r) && ctx.mouse_down_bits == {} {
		on := ctx.hover_id == id
		mu_fill_round(ctx, b, 4, mu_col(on ? C_ACCENT_BG : C_OVER))
		mu.draw_icon(ctx, IC_UNDO, {b.x + 3, b.y + 3, 14, 14}, mu_col(on ? C_TEXT : C_TEXT_DIM))
		if on { ed.cursor = .Hand }
		ui_tip(&ed.ui, id, b, on, T("Put it back as it was"))
	}
	back = ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == id
	return
}

// ---------------- numbers ----------------

// Widths for a label + n equal fields. The last one goes to the edge, as the ones of text do.
field_widths :: proc(ctx: ^mu.Context, n: int, out: []i32) {
	body := mu.get_current_container(ctx).body.w
	avail := body - label_w - i32(n) * ctx.style.spacing - 2 * ctx.style.padding
	out[0] = label_w
	for i in 1 ..< n { out[i] = max(avail / i32(n), 24) }
	out[n] = -1
}

@(private = "file")
step_of :: proc(n: ^Node, r: ^Row) -> (step: f32, format: string) { return r.long && engine.is_3d(n) ? r.step * 0.02 : r.step, r.long && engine.is_3d(n) ? "%.2f" : r.format }

@(private = "file")
numbers_row :: proc(ctx: ^mu.Context, n: ^Node, p: ^engine.Prop, r: ^Row, label: string, value: ks.Value) {
	x, count := numbers_of(value)
	step, format := step_of(n, r)
	if n.kind == .Joint3D && (r.prop == "length" || r.prop == "motor_speed" && n.joint.type == .Slider || r.prop == "limit" && n.joint.type == .Slider) { step *= 0.02 } // metres, not pixels
	if n.kind == .Mesh3D && r.prop == "velocity" { step *= 0.1 }
	w: [4]i32
	field_widths(ctx, count, w[:])
	mu.layout_row(ctx, w[:count + 1], 0)
	prop_label(ctx, label, n, p)
	for i in 0 ..< count { if y, changed, done := number_cell(ctx, i, x[i], f64(step), T(format), p.type == .Int); changed { put_part(n, p, i, y, done) } }
}

@(private = "file")
numbers_of :: proc(v: ks.Value) -> (x: [3]f64, count: int) {
	#partial switch y in v {
	case i64:     return {f64(y), 0, 0}, 1
	case f64:     return {y, 0, 0}, 1
	case ks.Vec2: return {f64(y.x), f64(y.y), 0}, 2
	case ks.Vec3: return {f64(y.x), f64(y.y), f64(y.z)}, 3
	}
	return {}, 1
}

// done = it was written: it is not going to go on changing, as when it is dragged.
number_cell :: proc(ctx: ^mu.Context, i: int, x, step: f64, format: string, whole: bool) -> (y: f64, changed, done: bool) {
	@(static) at: [3]f64 // a field is known by where its number is, so it is always the same place
	id := mu.get_id(ctx, uintptr(&at[i]))
	at[i] = x
	if whole && insp.held == id {
		if ctx.focus_id == id && ctx.mouse_down_bits == {.LEFT} { at[i] = insp.fraction } else { insp.held = 0 }
	}
	res := num(ctx, &at[i], step, format)
	changed, done = .CHANGE in res, .SUBMIT in res
	if changed && whole && !done { insp.held, insp.fraction = id, at[i] }
	return at[i], changed, done
}

// A number. Dragging it sideways changes it (with Shift, little by little; with Ctrl, fast). A click, or two (prefs.odin),
// lets it be written, also as a sum: 64 * 3. Then it also says .SUBMIT.
num :: proc(ctx: ^mu.Context, v: ^f64, step: f64, format: string) -> (res: mu.Result_Set) {
	@(static) open: mu.Id // the one being written
	@(static) buf, was: [64]u8
	@(static) length, was_length: int
	@(static) pressed: mu.Id // the button went down on it
	@(static) pressed_at: i32
	@(static) dragged: bool

	id := mu.get_id(ctx, uintptr(v))
	r := mu.layout_next(ctx)
	if open == id && writing != id { open = 0 }
	if open == id {
		writing_seen = ctx.frame
		mu.textbox_raw(ctx, buf[:], &length, id, r)
		if ctx.hover_id == id { ed.cursor = .IBeam }
		if ctx.focus_id == id { return }
		open, writing = 0, 0
		text := string(buf[:length])
		if writing_off { writing_off = false; return }
		if text == string(was[:was_length]) { return }
		if x, ok := number_written(text); ok { if x != v^ { v^ = x; res = {.CHANGE, .SUBMIT} } } else { set_status("'%s' is not a number", text) }
		return
	}
	mu.update_control(ctx, id, r)
	if ctx.hover_id == id { ed.cursor = .SizeWE }
	if ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == id { pressed, pressed_at, dragged = id, ctx.mouse_pos.x, false }
	if pressed == id {
		if ctx.mouse_down_bits == {.LEFT} && ctx.focus_id == id {
			dragged ||= abs(ctx.mouse_pos.x - pressed_at) > 3
			if by := f64(ctx.mouse_delta.x) * step; dragged && by != 0 {
				v^ += by * (.SHIFT in ctx.key_down_bits ? 0.1 : (.CTRL in ctx.key_down_bits ? 10 : 1))
				res = {.CHANGE}
			}
		} else {
			pressed = 0
			twice := clicked_twice(uintptr(id))
			if !dragged && mu.mouse_over(ctx, r) && (twice || prefs.number_click == 0) {
				open = id
				length = len(number_text(buf[:], v^))
				was, was_length = buf, length
				mu.set_focus(ctx, id)
				ctx.textbox_state.id = u64(id)
				ctx.textbox_state.selection = {length, prefs.whole == 0 ? length : 0}
				writing, writing_seen = id, ctx.frame
			}
		}
	}
	mu.draw_control_frame(ctx, id, r, .BASE, {})
	shown: [64]u8
	text := fmt.bprintf(shown[:], format, v^)
	if strings.has_prefix(text, "-") && strings.index_any(text, "123456789") < 0 { text = text[1:] } // "-0.0"
	mu.draw_control_text(ctx, text, r, .TEXT, {.ALIGN_CENTER})
	return
}

// The shortest text that is read back as the same number. Most of them are kept with half the digits: 0.1, and not
// 0.10000000149.
number_text :: proc(buf: []u8, x: f64) -> string {
	if x == math.trunc(x) && abs(x) < 1 << 53 { return fmt.bprintf(buf, "%d", i64(x)) }
	sb := strings.builder_from_bytes(buf)
	ks.write_number(&sb, x, f64(f32(x)) == x ? 32 : 64)
	return strings.to_string(sb)
}

// "12.5", or a sum: "64 * 3". Nothing with names in it: a field is no place to call things.
number_written :: proc(text: string) -> (x: f64, ok: bool) {
	t := strings.trim_space(text)
	if y, plain := strconv.parse_f64(t); plain { return y, y - y == 0 }
	if t == "" { return }
	for c in transmute([]u8)t { if strings.index_byte("0123456789.+-*/%() ", c) < 0 { return } }
	y, problem := ks.eval_expression(&engine.g.interp, t)
	if problem != "" { return }
	x, ok = ks.to_f64(y)
	return x, ok && x - x == 0
}

// ---------------- texts ----------------

@(private = "file")
Field :: struct { buf: []u8, len: int, was: string, id: mu.Id }

@(private = "file")
entered: mu.Id // the box that has the keyboard, once its text has been chosen
@(private = "file")
entered_at: mu.Frame_Index // ... and the last frame where it was: in a window that opens again it is entered again

// The cursor goes to the end; whole = with all of it chosen, so that what is written takes its place (prefs.odin).
box_enter :: proc(ctx: ^mu.Context, id: mu.Id, length: int, whole := true) {
	entered, entered_at = id, ctx.frame
	ctx.textbox_state.id = u64(id)
	ctx.textbox_state.selection = {length, whole && prefs.whole != 0 ? 0 : length}
}

// A box to write in. `hint`: what is seen while there is nothing in it. `whole`: when it is entered, all it has is chosen.
tbox :: proc(ctx: ^mu.Context, buf: []u8, len_: ^int, hint := "", whole := true) -> mu.Result_Set {
	id := mu.get_id(ctx, uintptr(raw_data(buf)))
	res := mu.textbox(ctx, buf, len_)
	if ctx.focus_id != id && entered == id { entered = 0 }
	if ctx.focus_id == id {
		if entered != id || ctx.frame - entered_at > 1 { box_enter(ctx, id, len_^, whole) }
		entered_at = ctx.frame
		r, st := ctx.last_rect, ctx.style
		written := ctx.text_width(st.font, string(buf[:min(ctx.textbox_state.selection[0], len_^)]))
		writing_at({r.x + st.padding + clamp(written, 0, max(r.w - 2 * st.padding, 0)), r.y, 1, r.h})
	}
	if r := ctx.last_rect; hint != "" && len_^ == 0 {
		font := mu.Font(&ed.ui.fonts[.Small])
		mu.push_clip_rect(ctx, r)
		mu.draw_text(ctx, font, hint, {r.x + 8, r.y + (r.h - ctx.text_height(font)) / 2}, mu_col(C_TEXT_DIM))
		mu.pop_clip_rect(ctx)
	}
	return res
}

// One for a password: dots are seen, and it cannot be copied from there.
secret_box :: proc(ctx: ^mu.Context, buf: []u8, len_: ^int, hint: string) -> mu.Result_Set {
	font := ctx.style.font
	ctx.style.font, box_secret = mu.Font(&ed.ui.fonts[.Secret]), true
	defer ctx.style.font, box_secret = font, false
	return tbox(ctx, buf, len_, hint)
}

set_buf :: proc(buf: []u8, len_: ^int, s: string) {
	n := min(len(buf), len(s))
	copy(buf, s[:n])
	len_^ = n
}

// A text to write in the next cell. It shows `value` until somebody writes in it, and gives what was written when it is left,
// or with Enter; live = also with each letter. `key` tells it apart from the others of this node. lines = it may have several:
// they are written in one, with \n between them. again = the value is of another thing now, and who was writing goes on with it.
text_field :: proc(ctx: ^mu.Context, key, value: string, live := false, hint := "", whole := true, lines := false, again := false) -> (text: string, given: bool) {
	f := insp.fields[key]
	if f == nil { f = new(Field); insp.fields[strings.clone(key)] = f }
	shown := lines ? one_line(value) : value
	if len(f.buf) == 0 || again || writing != mu.get_id(ctx, uintptr(raw_data(f.buf))) {
		f.len = 0
		field_room(ctx, f, len(shown) + 512)
		set_buf(f.buf, &f.len, shown)
		if again { engine.set_text(&f.was, shown); box_enter(ctx, writing, f.len, whole) }
	}
	f.id = mu.get_id(ctx, uintptr(raw_data(f.buf)))
	box_lines = lines
	if ctx.focus_id == f.id {
		more := 64 + strings.builder_len(ctx.text_input)
		if .V in ctx.key_pressed_bits && .CTRL in ctx.key_down_bits { more += len(box_paste()) }
		field_room(ctx, f, more)
	}
	id := f.id
	res := tbox(ctx, f.buf, &f.len, hint, whole)
	box_lines = false
	if ctx.hover_id == id { ed.cursor = .IBeam }
	written := string(f.buf[:f.len])
	text = lines ? many_lines(written) : written
	writing_seen = ctx.focus_id == id || writing == id ? ctx.frame : writing_seen
	if ctx.focus_id == id {
		if writing != id { writing = id; engine.set_text(&f.was, shown) }
		return text, live && .CHANGE in res
	}
	if writing != id { return text, false }
	writing = 0
	if writing_off { writing_off = false; return lines ? many_lines(f.was) : f.was, f.was != shown }
	return text, written != shown
}

@(private = "file")
box_lines: bool // the box that is being made may have several lines
@(private = "file")
box_secret: bool // ... or a password

// What is copied and pasted in a box, that has a single line: its \n are those of the text, or there are none.
box_copy :: proc(text: string) { if !box_secret { clipboard_put(box_lines ? many_lines(text) : text) } }
box_paste :: proc() -> string {
	text := strings.trim_right(clipboard(), "\n")
	if box_lines { return one_line(text) }
	s, _ := strings.replace_all(text, "\n", " ", context.temp_allocator)
	return s
}

// What is written may be longer than anybody thought. The id of a box is where its text is: with more room, it is another one.
@(private = "file")
field_room :: proc(ctx: ^mu.Context, f: ^Field, more: int) {
	if len(f.buf) - f.len >= more { return }
	buf := make([]u8, (f.len + more) * 2)
	copy(buf, f.buf[:f.len])
	delete(f.buf)
	f.buf = buf
	old := f.id
	f.id = mu.get_id(ctx, uintptr(raw_data(f.buf)))
	if old == 0 { return }
	if ctx.focus_id == old { mu.set_focus(ctx, f.id) }
	if ctx.textbox_state.id == u64(old) { ctx.textbox_state.id = u64(f.id) }
	if writing == old { writing = f.id }
	if entered == old { entered = f.id }
}

// Gives the keyboard to a field that is on the screen, with all it has chosen. false = it is not there yet.
field_enter :: proc(ctx: ^mu.Context, key: string) -> bool {
	f := insp.fields[key]
	if f == nil { return false }
	mu.set_focus(ctx, f.id)
	box_enter(ctx, f.id, f.len)
	return true
}

// Is somebody writing in that field?
field_writes :: proc(ctx: ^mu.Context, key: string) -> bool {
	f := insp.fields[key]
	return f != nil && f.id != 0 && ctx.focus_id == f.id
}

@(private = "file")
text_row :: proc(ctx: ^mu.Context, n: ^Node, p: ^engine.Prop, r: ^Row, label, value: string) {
	switch {
	case r.names != nil && r.prop == "bone":
		text, given := chooser_row(ctx, n, p.name, label, value, r, p)
		if !given { return }
		if text != "" && engine.bone_find(n.parent != nil ? n.parent.model : nil, text) < 0 { set_status("the model has no bone '%s'", text); return }
		put(n, p, text, true)
	case r.names != nil:
		names := make([dynamic]string, context.temp_allocator)
		append(&names, T("(none)"))
		append(&names, ..r.names(n))
		mu.layout_row(ctx, {label_w, -1}, 0)
		prop_label(ctx, label, n, p)
		if picked := choice(ctx, names[:], value == "" ? names[0] : value); picked >= 0 { put(n, p, picked == 0 ? "" : names[picked], true) }
	case r.files != nil:
		if path, given := chooser_row(ctx, n, p.name, label, value, r, p); given { give_file(n, p.name, path) }
	case r.node:
		if path, given := chooser_row(ctx, n, p.name, label, value, r, p); given { put(n, p, path, true) }
	case:
		mu.layout_row(ctx, {label_w, -1}, 0)
		prop_label(ctx, label, n, p)
		if text, given := text_field(ctx, p.name, value, r.live, lines = true); given { put(n, p, text, !r.live) }
	}
}

// A text to write or to choose from a list: a file, a node, a bone.
@(private = "file")
chooser_row :: proc(ctx: ^mu.Context, n: ^Node, key, label, value: string, r: ^Row, p: ^engine.Prop) -> (text: string, given: bool) {
	mu.layout_row(ctx, {label_w, -40, 30}, tall(26))
	if p != nil { prop_label(ctx, label, n, p) } else if _, back := name_cell(ctx, label, "", n.script_path != insp.base.script_path, engine.scene_top(n).scene_path != ""); back { return insp.base.script_path, true }
	text, given = text_field(ctx, key, value)
	if r.files != nil {
		c := ctx.last_rect
		append(&insp.slots, File_Slot{{c.x - label_w, c.y, c.w + label_w + 40, c.h}, key, r.files})
	}
	token := fmt.tprintf("%p %s", n, key)
	if icon_button(ctx, r.files != nil ? IC_FOLDER_OPEN : IC_NODE, T("Choose from a list...")) {
		switch {
		case r.files != nil: pick_file(token, T(r.choose), r.files, value)
		case r.names != nil: pick_name(token, T(r.choose), r.names(n), value)
		case: pick_node(token, T(r.choose), n, value)
		}
	}
	if picked, ok := pick_take(token); ok { return picked, picked != value }
	return
}

// The property that would take that file if it was dropped there: "" = none.
file_slot_at :: proc(path: string, mx, my: i32) -> (prop: string) {
	low := strings.to_lower(path, context.temp_allocator)
	for s in insp.slots_prev {
		fits := false
		for end in s.files { fits ||= strings.has_suffix(low, end) }
		if !fits { continue }
		if point_in(s.r, mx, my) { return s.prop }
		if prop == "" { prop = s.prop } // the first one that can have it
	}
	return
}

// The lines of a text in a single one, as KScript writes it: with \n between them, \t for a tab and \\ for \.
one_line :: proc(s: string) -> string {
	if strings.index_any(s, "\n\t\\") < 0 { return s }
	sb := strings.builder_make(context.temp_allocator)
	for c in transmute([]u8)s {
		switch c {
		case '\n': strings.write_string(&sb, `\n`)
		case '\t': strings.write_string(&sb, `\t`)
		case '\\': strings.write_string(&sb, `\\`)
		case: strings.write_byte(&sb, c)
		}
	}
	return strings.to_string(sb)
}

many_lines :: proc(s: string) -> string {
	if strings.index_byte(s, '\\') < 0 { return s }
	sb := strings.builder_make(context.temp_allocator)
	for i := 0; i < len(s); i += 1 {
		c := s[i]
		if c == '\\' && i + 1 < len(s) {
			switch s[i + 1] {
			case 'n':  c, i = '\n', i + 1
			case 't':  c, i = '\t', i + 1
			case '\\': i += 1
			}
		}
		strings.write_byte(&sb, c)
	}
	return strings.to_string(sb)
}

// ---------------- one of a few ----------------

// A button with the one there is now; a click opens the list. It gives the one that is picked, or -1.
choice :: proc(ctx: ^mu.Context, names: []string, now: string) -> (picked: int) {
	id := mu.get_id(ctx, "choice")
	r := mu.layout_next(ctx)
	mu.update_control(ctx, id, r, {})
	mu.draw_control_frame(ctx, id, r, .BUTTON, {})
	mu.draw_control_text(ctx, now, {r.x, r.y, r.w - 24, r.h}, .TEXT, {})
	mu.draw_icon(ctx, IC_CHEVRON_D, {r.x + r.w - 22, r.y + (r.h - 16) / 2, 16, 16}, mu_col(C_TEXT_DIM))
	if ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == id { menu_toggle(ctx, "choices", {r.x, r.y, r.w, r.h + 2}) }
	picked = -1
	if menu_begin(ctx, "choices", max(r.w - 2 * ctx.style.padding, 120)) {
		for s, i in names { if s != "" && menu_item(ctx, s == now ? IC_CHECK_OK : .NONE, s) { picked = i } }
		menu_end(ctx)
	}
	return
}

// 32 boxes in two rows; the first one is layer 1.
@(private = "file")
layers_rows :: proc(ctx: ^mu.Context, label: string, n: ^Node, p: ^engine.Prop) {
	bits := u32(engine.prop_get(n, p).(i64))
	mu_row(ctx, {-1}, 0)
	prop_label(ctx, fmt.tprintf("%s  (%d ... %d)", label, 1, 32), n, p)
	names := engine.g.project.layer_names
	for line in 0 ..< 2 {
		w: [16]i32
		for &x in w { x = 18 }
		mu.layout_row(ctx, w[:], 0)
		for i in 0 ..< 16 {
			@(static) on: bool
			layer := u32(line * 16 + i)
			on = bits >> layer & 1 != 0
			mu.push_id(ctx, uintptr(layer + 1))
			if .CHANGE in mu.checkbox(ctx, "", &on) { put(n, p, i64(bits ~ u32(1) << layer), true) }
			cell_tip(ctx, ctx.last_rect, names[layer] != "" ? fmt.tprintf("%d  %s", layer + 1, names[layer]) : fmt.tprintf("%d", layer + 1))
			mu.pop_id(ctx)
		}
	}
	said := strings.builder_make(context.temp_allocator)
	for name, i in names { if name != "" && bits >> u32(i) & 1 != 0 { fmt.sbprintf(&said, "%s%d %s", strings.builder_len(said) > 0 ? ", " : "", i + 1, name) } }
	if strings.builder_len(said) > 0 { note(ctx, strings.to_string(said)) } // names from Project settings > Physics
}

// ---------------- rows that are not a property ----------------

@(private = "file")
name_row :: proc(ctx: ^mu.Context, n: ^Node) {
	mu.layout_row(ctx, {label_w, -1}, 0)
	name_cell(ctx, T("Name"), "", false, false)
	if n.from != nil { mu.label(ctx, n.name); return } // it is said in the scene that brought it
	if name, given := text_field(ctx, "name", n.name); given { rename_node(n, name) }
}

@(private = "file")
type_rows :: proc(ctx: ^mu.Context, n: ^Node) {
	mu.layout_row(ctx, {label_w, -1}, 0)
	name_cell(ctx, T("Type"), "", false, false)
	mu.label(ctx, engine.NODE_KIND_NAMES[n.kind])
	if n.scene_path != "" {
		mu.layout_row(ctx, {label_w, -1}, 0)
		name_cell(ctx, T("Scene"), "", false, false)
		if link(ctx, n.scene_path, T("Open that scene: what is changed there changes in all the places where it is used")) { request_open(n.scene_path) }
		if n.from == nil {
			mu.layout_row(ctx, {label_w, -1}, 0)
			mu.layout_next(ctx)
			if .SUBMIT in mu.button(ctx, T("Detach from its scene")) { detach_scene(n) }
		}
	}
	if n.from != nil {
		mu.layout_row(ctx, {label_w, -1}, 0)
		name_cell(ctx, T("Part of"), "", false, false)
		if link(ctx, n.from.scene_path, T("Open that scene: what is changed there changes in all the places where it is used")) { request_open(n.from.scene_path) }
	}
}

// A text that does something when it is clicked.
@(private = "file")
link :: proc(ctx: ^mu.Context, text, tip: string) -> bool {
	r := mu.layout_next(ctx)
	id := mu.get_id(ctx, text)
	mu.update_control(ctx, id, r, {})
	on := ctx.hover_id == id
	if on { ed.cursor = .Hand; mu_fill_round(ctx, r, 4, mu_col(C_OVER)) }
	mu.push_clip_rect(ctx, r)
	mu.draw_icon(ctx, IC_SCENE, {r.x + 4, r.y + (r.h - 16) / 2, 16, 16}, mu_col(C_ACCENT))
	mu.draw_text(ctx, ctx.style.font, text, {r.x + 26, r.y + (r.h - ctx.text_height(ctx.style.font)) / 2}, mu_col(C_LINK))
	mu.pop_clip_rect(ctx)
	ui_tip(&ed.ui, id, r, on, tip)
	return ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == id
}

@(private = "file")
polygon_note :: proc(ctx: ^mu.Context, n: ^Node) {
	note(ctx, fmt.tprintf(T("%d points. Drag them in the view; Ctrl+click an edge to add one, or a point to remove it."), len(n.points)))
}

@(private = "file")
menu_rows :: proc(ctx: ^mu.Context, n: ^Node) {
	mu.layout_row(ctx, {label_w, -1}, 0)
	mu.layout_next(ctx)
	if .SUBMIT in mu.button(ctx, T("Add a button")) { add_menu_button(n) }
}

@(private = "file")
morph_rows :: proc(ctx: ^mu.Context, n: ^Node) {
	if n.model == nil || n.model.rig == nil || len(n.model.rig.morphs) == 0 { return }
	mu_row(ctx, {-1}, 0)
	mu.label(ctx, T("Morphs"))
	for m in n.model.rig.morphs {
		@(static) v: f32
		v, _ = engine.node_get_morph(n, m.name)
		was, _ := engine.node_get_morph(insp.base, m.name)
		mu.push_id(ctx, m.name)
		mu.layout_row(ctx, {label_w, -1}, 0)
		if _, back := name_cell(ctx, m.name, "", v != was, engine.scene_top(n).scene_path != ""); back { engine.node_set_morph(n, m.name, was); mark_changed(true) }
		if .CHANGE in mu.slider(ctx, &v, min(v, 0), max(v, 1), 0.01, "%.2f") { engine.node_set_morph(n, m.name, v); mark_changed() }
		mu.pop_id(ctx)
	}
}

@(private = "file")
parent_bones :: proc(n: ^Node) -> []string { return n.parent != nil && n.parent.kind == .Mesh3D ? engine.bone_names(n.parent.model) : nil }

@(private = "file")
sprite_animations :: proc(n: ^Node) -> []string {
	out := make([dynamic]string, context.temp_allocator)
	list := n.animations
	for entry in strings.split_iterator(&list, ",") {
		if colon := strings.index_byte(entry, ':'); colon > 0 { append(&out, strings.trim_space(entry[:colon])) }
	}
	return out[:]
}

// ---------------- the script ----------------

@(private = "file")
script_section :: proc(ctx: ^mu.Context, n: ^Node) {
	if .ACTIVE not_in mu.header(ctx, T("Script"), {.EXPANDED}) { return }
	mu.push_id(ctx, uintptr(n))
	defer mu.pop_id(ctx)
	r := Row{files = SCRIPT_FILES, choose = "Choose a script"}
	if path, given := chooser_row(ctx, n, "script", T("Path"), n.script_path, &r, nil); given { give_file(n, "script", path) }
	if n.script_path == "" {
		mu_row(ctx, {-1}, 0)
		if .SUBMIT in mu.button(ctx, T("Attach new script...")) { open_name_dialog(.Attach_Script, dir = parent_dir(ed.scene_path), n = n, initial = strings.to_lower(n.name, context.temp_allocator)) }
		return
	}
	w: [4]i32
	field_widths(ctx, 3, w[:])
	third := (label_w + 3 * w[1]) / 3
	mu.layout_row(ctx, {third, third, third}, 0)
	if .SUBMIT in mu.button(ctx, T("Edit")) { open_script(n.script_path) }
	if .SUBMIT in mu.button(ctx, T("Open outside")) { open_external(n.script_path) }
	if .SUBMIT in mu.button(ctx, T("Detach")) { give_file(n, "script", "") }
}

// Every `@export var` of the script, to give it a value for this node.
@(private = "file")
exports_section :: proc(ctx: ^mu.Context, n: ^Node) {
	script := engine.g.interp.scripts[n.script_path]
	if script == nil { return }
	any := false
	for m in script.members { any ||= m.exported }
	if !any || .ACTIVE not_in mu.header(ctx, T("Script variables"), {.EXPANDED}) { return }
	mu.push_id(ctx, uintptr(n))
	for m in script.members { if m.exported { export_row(ctx, n, script, m) } }
	mu.pop_id(ctx)
}

@(private = "file")
export_row :: proc(ctx: ^mu.Context, n: ^Node, script: ^ks.Script, m: ^ks.Var_Decl) {
	mu.push_id(ctx, m.name)
	defer mu.pop_id(ctx)
	text, own := n.script_vars[m.name]
	v, known := ks.export_default(script, m.name)
	if own {
		x, problem := ks.read_expression(text, context.temp_allocator)
		if problem == "" && x.constant { v, known = ks.coerce(m.type, x.value) } else { known = false }
	}
	was: string
	had: bool
	if insp.base.script_path == n.script_path { was, had = insp.base.script_vars[m.name] }
	changed := own != had || text != was
	inside := engine.scene_top(n).scene_path != ""

	count := 0
	#partial switch _ in v {
	case i64, f64: count = 1
	case ks.Vec2:  count = 2
	case ks.Vec3:  count = 3
	}
	w: [4]i32
	if known && count > 0 { field_widths(ctx, count, w[:]) } else { w = {label_w, -1, 0, 0}; count = 0 }
	mu.layout_row(ctx, w[:max(count, 1) + 1], 0)
	r, back := name_cell(ctx, m.name, m.name, changed, inside)
	if !changed && m.type_name != "" { cell_tip(ctx, r, fmt.tprintf("%s: %s", m.name, m.type_name)) }
	if back {
		for t in same_script(n) { if had { engine.keep_script_var(t, m.name, was) } else { engine.forget_script_var(t, m.name) } }
		mark_changed(true)
		return
	}
	sb := strings.builder_make(context.temp_allocator)
	done := true
	switch {
	case count > 0:
		x, _ := numbers_of(v)
		_, whole := v.(i64)
		given := false
		for i in 0 ..< count {
			step := max(abs(x[i]) * 0.01, 0.01)
			if y, moved, written := number_cell(ctx, i, x[i], whole ? max(step, 0.1) : step, whole ? "%.0f" : "%.2f", whole); moved { x[i] = y; given = true; done = written }
		}
		if !given { return }
		if count > 1 { fmt.sbprintf(&sb, "Vec%d(", count) }
		for i in 0 ..< count {
			if i > 0 { strings.write_string(&sb, ", ") }
			figures: [64]u8
			figure := number_text(figures[:], whole ? math.round(x[i]) : x[i])
			strings.write_string(&sb, figure)
			if count == 1 && !whole && strings.index_any(figure, ".e") < 0 { strings.write_string(&sb, ".0") } // it was not a whole number
		}
		if count > 1 { strings.write_byte(&sb, ')') }
	case known && m.type != .Any || (known && v != nil):
		#partial switch x in v {
		case bool:
			@(static) on: bool
			on = x
			if .CHANGE not_in mu.checkbox(ctx, "", &on) { return }
			strings.write_string(&sb, on ? "true" : "false")
		case string:
			written, given := text_field(ctx, m.name, x, lines = true)
			if !given { return }
			ks.write_quoted(&sb, written)
		case: return
		}
	case: // a list, a node, a sum: as it is written in a script
		written, given := text_field(ctx, m.name, text)
		if !given { return }
		if strings.trim_space(written) == "" { for t in same_script(n) { engine.forget_script_var(t, m.name) }; mark_changed(true); return }
		strings.write_string(&sb, written)
	}
	for t in same_script(n) { if problem := engine.set_scene_property(t, m.name, strings.to_string(sb)); problem != "" { set_status("%s", problem); return } }
	mark_changed(done)
}

@(private = "file")
same_script :: proc(n: ^Node) -> []^Node {
	out := make([dynamic]^Node, context.temp_allocator)
	append(&out, n)
	if n == ed.selected { for m in sel_multi { if m != n && !m.freed && m.script_path == n.script_path { append(&out, m) } } }
	return out[:]
}

// ---------------- what was not understood ----------------

// What the scene file says of this node and means nothing (engine/scene.odin): it stays in the file until somebody takes it out.
@(private = "file")
lost_section :: proc(ctx: ^mu.Context, n: ^Node) {
	if len(n.lost) == 0 || .ACTIVE not_in mu.header(ctx, T("Not understood"), {.EXPANDED}) { return }
	mu.push_id(ctx, uintptr(n))
	defer mu.pop_id(ctx)
	note(ctx, T("The scene file says this of the node, but it means nothing now. It stays there until you take it out."))
	for line, i in n.lost {
		mu.push_id(ctx, uintptr(i + 1))
		mu_row(ctx, {-40, 30}, 26)
		r := mu.layout_next(ctx)
		mu.push_clip_rect(ctx, r)
		mu.draw_text(ctx, mu.Font(&ed.ui.fonts[.Small]), line, {r.x + 2, r.y + 6}, mu_col(C_WARN))
		mu.pop_clip_rect(ctx)
		out := icon_button(ctx, IC_TRASH, T("Take it out of the scene"), false, C_ERR)
		mu.pop_id(ctx)
		if out {
			delete(n.lost[i])
			ordered_remove(&n.lost, i)
			mark_changed(true)
			break
		}
	}
}
