package engine

import "core:fmt"
import "core:math"
import "core:slice"
import "core:strings"
import ks "../kscript"

// Every property a node has, one row each: its name, which nodes have it, what it takes and where it is kept. Scripts, scene
// files, the inspector, tweens and Flux all go through this table: a new property is one row here, and its line in docs/.
//
// The rows are in the order they are written in a scene, which is the order they are set in when it is loaded: a sprite
// sheet comes before the animation that needs it.

Kinds :: bit_set[Node_Kind]

KINDS_2D     :: Kinds{.Node2D, .Sprite2D, .ColorRect, .Camera2D, .Label, .Shape2D, .Walker2D, .Zone2D, .AnimatedSprite2D, .TileMap, .Particles2D, .TouchButton, .Joystick, .Menu, .Joint2D}
KINDS_3D     :: Kinds{.Node3D, .Mesh3D, .Camera3D, .Sun3D, .Lamp3D, .Sky3D, .Walker3D, .Zone3D, .Particles3D, .Joint3D}
KINDS_ALL    :: Kinds{.Node} + KINDS_2D + KINDS_3D
KINDS_BODY2D :: Kinds{.ColorRect, .Sprite2D, .AnimatedSprite2D, .Shape2D}
KINDS_BODY   :: KINDS_BODY2D + Kinds{.Mesh3D}
KINDS_WALKER :: Kinds{.Walker2D, .Walker3D}
KINDS_ZONE   :: Kinds{.Zone2D, .Zone3D}
KINDS_JOINT  :: Kinds{.Joint2D, .Joint3D}
KINDS_LAYERS :: KINDS_BODY + KINDS_WALKER + KINDS_ZONE + Kinds{.TileMap}
KINDS_SPRITE :: Kinds{.Sprite2D, .AnimatedSprite2D}
KINDS_TEXT   :: Kinds{.Label, .TouchButton}
KINDS_CONTROL :: Kinds{.TouchButton, .Joystick, .Menu}
KINDS_OVERLAY :: KINDS_BODY2D + Kinds{.Node2D, .Label, .TileMap, .Particles2D}
KINDS_PARTICLES :: Kinds{.Particles2D, .Particles3D}

Prop_Type :: enum u8 {
	Bool, Int, Float, Text, Vec2, Vec3, Color,
	Choice, // one of a few names; kept as an enum
	Layers, // a set of layers: a number, a name or a list of both
	Range,  // a number, or a Vec2 with a least and a most; kept as a Vec2
	Colors, // a list of colors, or a single one
	Signal, // made when somebody asks for it
	Own,    // `get` and `set` know what it is
}

Prop_Flag :: enum u8 {
	Read,    // only to be looked at
	Unsaved, // it means nothing in a scene file: it only exists while the game runs
	Above,   // `lo` itself is already too small
	Place,   // it is where the node is, or how it is turned
}

Prop :: struct {
	name:   string,
	also:   string,           // another name it answers to
	kinds:  Kinds,
	type:   Prop_Type,
	flags:  bit_set[Prop_Flag],
	at:     uintptr,          // where it is in Node
	lo, hi: f32,              // limits of a number, or of each part of a vector; none when they are equal
	names:  proc() -> []string, // Choice; "" = not for these nodes
	get:    proc(n: ^Node) -> ks.Value,                 // instead of reading `at`. A text it gives stays with the engine
	set:    proc(n: ^Node, v: ks.Value) -> string,      // instead of writing `at`, with a value that is already good. It gives "" or what is wrong
	after:  proc(n: ^Node),   // to do once it has changed
}

@(private = "file") ENDLESS :: max(f32)
@(private = "file") JOINT :: offset_of(Node, joint)
@(private = "file") SPRAY :: offset_of(Node, spray)

PROPS := [?]Prop{
	// ---- all the nodes
	{name = "name", kinds = KINDS_ALL, type = .Text, flags = {.Unsaved}, at = offset_of(Node, name), set = proc(n: ^Node, v: ks.Value) -> string { return node_rename(n, v.(string)) }},
	{name = "parent", kinds = KINDS_ALL, type = .Own, flags = {.Read, .Unsaved}, get = proc(n: ^Node) -> ks.Value { return node_value(n.parent) }},
	{name = "scene", kinds = KINDS_ALL, type = .Text, flags = {.Read, .Unsaved}, at = offset_of(Node, scene_path)},
	{name = "visible", kinds = KINDS_ALL, type = .Bool, at = offset_of(Node, visible)},
	{name = "while_paused", kinds = KINDS_ALL, type = .Bool, at = offset_of(Node, while_paused)},
	{name = "locked", kinds = KINDS_ALL, type = .Bool, at = offset_of(Node, locked)},

	// ---- where it is
	{name = "bone", kinds = KINDS_3D, type = .Text, at = offset_of(Node, bone), set = proc(n: ^Node, v: ks.Value) -> string { node_set_bone(n, v.(string)); return "" }},
	{name = "position", kinds = KINDS_3D, type = .Vec3, flags = {.Place}, at = offset_of(Node, pos3)},
	{name = "rotation", kinds = KINDS_3D, type = .Vec3, flags = {.Place}, at = offset_of(Node, rot3)},
	{name = "scale", kinds = KINDS_3D, type = .Vec3, at = offset_of(Node, scale3)},
	{name = "position", kinds = KINDS_2D, type = .Vec2, flags = {.Place}, at = offset_of(Node, position)},
	{name = "rotation", kinds = KINDS_2D, type = .Float, flags = {.Place}, at = offset_of(Node, rotation)},
	{name = "scale", kinds = KINDS_2D, type = .Vec2, at = offset_of(Node, scale)},
	{name = "overlay", kinds = KINDS_OVERLAY, type = .Bool, at = offset_of(Node, overlay), after = body_changed},
	{name = "z_index", kinds = KINDS_2D, type = .Int, at = offset_of(Node, z_index)},
	{name = "y_sort", kinds = KINDS_2D, type = .Bool, at = offset_of(Node, y_sort)},
	{name = "global_position", kinds = KINDS_2D, type = .Vec2, flags = {.Unsaved, .Place},
		get = proc(n: ^Node) -> ks.Value { return world_flip(node_global_transform(n).o) },
		set = proc(n: ^Node, v: ks.Value) -> string { return node_put_at(n, v.(ks.Vec2)) ? "" : too_far(n) }},
	{name = "global_position", kinds = KINDS_3D, type = .Vec3, flags = {.Unsaved, .Place},
		get = proc(n: ^Node) -> ks.Value { return mat_col(node_global_matrix3(n), 3) },
		set = proc(n: ^Node, v: ks.Value) -> string { return node3d_put_at(n, v.(ks.Vec3)) ? "" : too_far(n) }},
	{name = "forward", kinds = KINDS_3D, type = .Vec3, flags = {.Read, .Unsaved}, get = proc(n: ^Node) -> ks.Value { return -vnorm(mat_col(node_global_matrix3(n), 2)) }},
	{name = "right", kinds = KINDS_3D, type = .Vec3, flags = {.Read, .Unsaved}, get = proc(n: ^Node) -> ks.Value { return vnorm(mat_col(node_global_matrix3(n), 0)) }},
	{name = "up", kinds = KINDS_3D, type = .Vec3, flags = {.Read, .Unsaved}, get = proc(n: ^Node) -> ks.Value { return vnorm(mat_col(node_global_matrix3(n), 1)) }},

	// ---- what it collides with, and how
	{name = "layer", kinds = KINDS_LAYERS, type = .Layers, at = offset_of(Node, layer)},
	{name = "mask", kinds = KINDS_LAYERS, type = .Layers, at = offset_of(Node, mask)},
	{name = "shape", kinds = {.Shape2D, .Zone2D}, type = .Choice, at = offset_of(Node, outline), names = outline_names, after = outline_changed},
	{name = "shape", kinds = {.ColorRect, .Sprite2D, .AnimatedSprite2D}, type = .Choice, at = offset_of(Node, outline), names = proc() -> []string { return outline_names()[:2] }, after = outline_changed}, // they have no `points`
	{name = "body", kinds = KINDS_BODY2D, type = .Choice, at = offset_of(Node, body), names = body_names, after = body_changed},
	{name = "mass", kinds = KINDS_BODY2D, type = .Float, at = offset_of(Node, mass), hi = ENDLESS, flags = {.Above}},
	{name = "friction", kinds = KINDS_BODY2D, type = .Float, at = offset_of(Node, friction), hi = ENDLESS},
	{name = "bounce", kinds = KINDS_BODY2D, type = .Float, at = offset_of(Node, bounce), hi = 1},
	{name = "gravity_scale", kinds = KINDS_BODY2D, type = .Float, at = offset_of(Node, gravity_scale)},
	{name = "lock_rotation", kinds = KINDS_BODY2D, type = .Bool, at = offset_of(Node, lock_rotation)},
	{name = "velocity", kinds = KINDS_BODY2D, type = .Vec2,
		get = proc(n: ^Node) -> ks.Value { return dir_flip(physics2d_get_velocity(n)) },
		set = proc(n: ^Node, v: ks.Value) -> string { physics2d_set_velocity(n, dir_flip(v.(ks.Vec2))); return "" }},
	{name = "spin", kinds = KINDS_BODY2D, type = .Float,
		get = proc(n: ^Node) -> ks.Value { return f64(angle_flip(physics2d_get_spin(n))) },
		set = proc(n: ^Node, v: ks.Value) -> string { physics2d_set_spin(n, angle_flip(f32(v.(f64)))); return "" }},
	{name = "velocity", kinds = {.Walker2D}, type = .Vec2,
		get = proc(n: ^Node) -> ks.Value { return dir_flip(n.velocity) },
		set = proc(n: ^Node, v: ks.Value) -> string { n.velocity = dir_flip(v.(ks.Vec2)); return "" }},
	{name = "velocity", kinds = {.Walker3D}, type = .Vec3, at = offset_of(Node, vel3)},
	{name = "radius", kinds = {.Walker2D}, type = .Float, at = offset_of(Node, radius), lo = 0.5, hi = ENDLESS},
	{name = "height", kinds = {.Walker2D}, type = .Float, at = offset_of(Node, height), lo = 1, hi = ENDLESS},
	{name = "radius", kinds = {.Walker3D}, type = .Float, at = offset_of(Node, radius), lo = 0.02, hi = ENDLESS, flags = {.Above}},
	{name = "height", kinds = {.Walker3D}, type = .Float, at = offset_of(Node, height), lo = 0.1, hi = ENDLESS, flags = {.Above}},
	{name = "gravity", kinds = KINDS_WALKER, type = .Float, at = offset_of(Node, gravity)},
	{name = "max_slope", kinds = KINDS_WALKER, type = .Float, at = offset_of(Node, max_slope), hi = 89, flags = {.Above}},
	{name = "on_floor", kinds = KINDS_WALKER, type = .Bool, flags = {.Read, .Unsaved}, at = offset_of(Node, on_floor)},
	{name = "on_wall", kinds = KINDS_WALKER, type = .Bool, flags = {.Read, .Unsaved}, at = offset_of(Node, on_wall)},
	{name = "on_ceiling", kinds = KINDS_WALKER, type = .Bool, flags = {.Read, .Unsaved}, at = offset_of(Node, on_ceiling)},
	{name = "touched", kinds = KINDS_BODY + KINDS_WALKER, type = .Signal, at = offset_of(Node, sig_entered)},
	{name = "untouched", kinds = KINDS_BODY + KINDS_WALKER, type = .Signal, at = offset_of(Node, sig_exited)},
	{name = "body_entered", kinds = KINDS_ZONE, type = .Signal, at = offset_of(Node, sig_entered)},
	{name = "body_exited", kinds = KINDS_ZONE, type = .Signal, at = offset_of(Node, sig_exited)},

	// ---- pictures and models
	{name = "shape", kinds = {.Mesh3D, .Zone3D}, type = .Choice, at = offset_of(Node, shape), names = shape_names},
	{name = "model", kinds = {.Mesh3D}, type = .Text, at = offset_of(Node, model_path), set = proc(n: ^Node, v: ks.Value) -> string { mesh_set_model(n, v.(string)); return "" }},
	{name = "texture", kinds = KINDS_SPRITE + {.TileMap, .TouchButton, .Joystick}, type = .Text, get = node_picture, set = node_set_picture},
	{name = "texture_down", kinds = {.TouchButton}, type = .Text, get = node_picture2, set = node_set_picture2},
	{name = "texture_stick", kinds = {.Joystick}, type = .Text, get = node_picture2, set = node_set_picture2},
	{name = "border", kinds = {.Sprite2D, .TouchButton}, type = .Int, at = offset_of(Node, border), hi = 4096},
	{name = "hframes", kinds = {.AnimatedSprite2D}, type = .Int, at = offset_of(Node, hframes), lo = 1, hi = 1024, after = anim_refresh},
	{name = "vframes", kinds = {.AnimatedSprite2D}, type = .Int, at = offset_of(Node, vframes), lo = 1, hi = 1024, after = anim_refresh},
	{name = "size", kinds = KINDS_BODY2D + {.Zone2D, .TouchButton}, type = .Vec2, at = offset_of(Node, size)},
	{name = "points", kinds = {.Shape2D, .Zone2D}, type = .Own, get = outline_points_value, set = outline_set_points},
	{name = "centered", kinds = KINDS_SPRITE, type = .Bool, at = offset_of(Node, centered)},
	{name = "flip", kinds = KINDS_SPRITE, type = .Bool, at = offset_of(Node, flip)},
	{name = "tile_size", kinds = {.TileMap}, type = .Vec2, at = offset_of(Node, tile_size), lo = 1, hi = ENDLESS, after = tm_changed},
	{name = "solid_tiles", kinds = {.TileMap}, type = .Text, at = offset_of(Node, solid_tiles), set = tm_set_solid},
	{name = "modulate", also = "color", kinds = KINDS_SPRITE + {.TileMap}, type = .Color, at = offset_of(Node, color)},
	{name = "fill", kinds = KINDS_SPRITE, type = .Color, at = offset_of(Node, color2)},
	{name = "glow", kinds = KINDS_SPRITE, type = .Float, at = offset_of(Node, glow), hi = 1},
	{name = "map_offset", kinds = {.TileMap}, type = .Vec2, at = offset_of(Node, map_offset), get = proc(n: ^Node) -> ks.Value { return tm_offset(n) }},
	{name = "map", kinds = {.TileMap}, type = .Text, get = proc(n: ^Node) -> ks.Value { return tm_text(n) }, set = tm_set_text},
	{name = "zoom", kinds = {.Camera2D}, type = .Float, at = offset_of(Node, zoom), lo = 0.01, hi = ENDLESS},

	// ---- things that move by themselves
	{name = "fps", kinds = {.AnimatedSprite2D}, type = .Float, at = offset_of(Node, fps)},
	{name = "loop", kinds = {.AnimatedSprite2D, .Mesh3D}, type = .Bool, at = offset_of(Node, loop_anim)},
	{name = "play_speed", kinds = {.Mesh3D}, type = .Float, at = offset_of(Node, play_speed)},
	{name = "blend", kinds = {.Mesh3D}, type = .Float, at = offset_of(Node, blend), hi = ENDLESS},
	{name = "animations", kinds = {.AnimatedSprite2D}, type = .Text, at = offset_of(Node, animations), set = anim_set_list},
	{name = "animation", kinds = {.AnimatedSprite2D}, type = .Text, at = offset_of(Node, animation), set = anim_set},
	{name = "animation", kinds = {.Mesh3D}, type = .Text, at = offset_of(Node, animation), set = mesh_set_animation},
	{name = "playing", kinds = {.AnimatedSprite2D, .Mesh3D}, type = .Bool, at = offset_of(Node, playing)},
	{name = "frame", kinds = {.AnimatedSprite2D}, type = .Int, at = offset_of(Node, frame), set = proc(n: ^Node, v: ks.Value) -> string { n.frame = clamp(int(v.(i64)), 0, frame_count(n) - 1); return "" }},
	{name = "animation_time", kinds = {.Mesh3D}, type = .Float, flags = {.Unsaved}, at = offset_of(Node, anim_time), hi = ENDLESS,
		set = proc(n: ^Node, v: ks.Value) -> string { n.anim_time = min(f32(v.(f64)), mesh_animation_length(n)); return "" }},
	{name = "animation_length", kinds = {.Mesh3D}, type = .Float, flags = {.Read, .Unsaved}, get = proc(n: ^Node) -> ks.Value { return f64(mesh_animation_length(n)) }},
	{name = "animations", kinds = {.Mesh3D}, type = .Own, flags = {.Read, .Unsaved}, get = proc(n: ^Node) -> ks.Value { return texts_value(mesh_clips(n.model)) }},
	{name = "bones", kinds = {.Mesh3D}, type = .Own, flags = {.Read, .Unsaved}, get = proc(n: ^Node) -> ks.Value { return texts_value(bone_names(n.model)) }},
	{name = "morphs", kinds = {.Mesh3D}, type = .Own, flags = {.Read, .Unsaved}, get = proc(n: ^Node) -> ks.Value { return texts_value(mesh_morphs(n.model)) }},
	{name = "animation_finished", kinds = {.AnimatedSprite2D, .Mesh3D}, type = .Signal, at = offset_of(Node, sig_finished)},

	// ---- 3D looks
	{name = "size", kinds = {.Mesh3D, .Zone3D}, type = .Vec3, at = offset_of(Node, size3)},
	{name = "color", kinds = {.Mesh3D, .Sun3D, .Lamp3D}, type = .Color, at = offset_of(Node, color)},
	{name = "top", also = "color", kinds = {.Sky3D}, type = .Color, at = offset_of(Node, color)},
	{name = "bottom", kinds = {.Sky3D}, type = .Color, at = offset_of(Node, color2)},
	{name = "texture", kinds = {.Mesh3D}, type = .Text, get = node_picture, set = node_set_picture},
	{name = "glow", kinds = {.Mesh3D}, type = .Float, at = offset_of(Node, glow), hi = ENDLESS},
	{name = "texture_repeat", kinds = {.Mesh3D}, type = .Own, at = offset_of(Node, texture_repeat), get = proc(n: ^Node) -> ks.Value { return n.texture_repeat }, set = set_texture_repeat},
	{name = "energy", kinds = {.Sun3D, .Lamp3D}, type = .Float, at = offset_of(Node, energy), hi = ENDLESS},
	{name = "ambient", kinds = {.Sky3D}, type = .Float, at = offset_of(Node, energy), hi = ENDLESS},
	{name = "fog", kinds = {.Sky3D}, type = .Float, at = offset_of(Node, fog), hi = ENDLESS},
	{name = "bands", kinds = {.Sun3D}, type = .Int, at = offset_of(Node, bands), hi = 16},
	{name = "range", kinds = {.Lamp3D}, type = .Float, at = offset_of(Node, radius), hi = ENDLESS},
	{name = "shadow", kinds = {.Sun3D, .Lamp3D}, type = .Float, at = offset_of(Node, shadow), hi = 1},
	{name = "shadow_range", kinds = {.Sun3D}, type = .Float, at = offset_of(Node, shadow_range), hi = ENDLESS},
	{name = "fov", kinds = {.Camera3D}, type = .Float, at = offset_of(Node, fov), lo = 1, hi = 179},
	{name = "near", kinds = {.Camera3D}, type = .Float, at = offset_of(Node, near_clip), hi = ENDLESS, flags = {.Above}},
	{name = "far", kinds = {.Camera3D}, type = .Float, at = offset_of(Node, far_clip), hi = ENDLESS, flags = {.Above}},

	{name = "body", kinds = {.Mesh3D}, type = .Choice, at = offset_of(Node, body), names = body_names, after = body_changed},
	{name = "mass", kinds = {.Mesh3D}, type = .Float, at = offset_of(Node, mass), hi = ENDLESS, flags = {.Above}},
	{name = "friction", kinds = {.Mesh3D}, type = .Float, at = offset_of(Node, friction), hi = ENDLESS},
	{name = "bounce", kinds = {.Mesh3D}, type = .Float, at = offset_of(Node, bounce), hi = 1},
	{name = "gravity_scale", kinds = {.Mesh3D}, type = .Float, at = offset_of(Node, gravity_scale)},
	{name = "lock_rotation", kinds = {.Mesh3D}, type = .Bool, at = offset_of(Node, lock_rotation)},
	{name = "velocity", kinds = {.Mesh3D}, type = .Vec3,
		get = proc(n: ^Node) -> ks.Value { return physics3d_get_velocity(n) },
		set = proc(n: ^Node, v: ks.Value) -> string { physics3d_set_velocity(n, v.(ks.Vec3)); return "" }},
	{name = "spin", kinds = {.Mesh3D}, type = .Vec3,
		get = proc(n: ^Node) -> ks.Value { return physics3d_get_spin(n) },
		set = proc(n: ^Node, v: ks.Value) -> string { physics3d_set_spin(n, v.(ks.Vec3)); return "" }},

	// ---- particles
	{name = "playing", kinds = KINDS_PARTICLES, type = .Bool, at = offset_of(Node, playing)},
	{name = "rate", kinds = KINDS_PARTICLES, type = .Float, at = SPRAY + offset_of(Spray, rate), hi = 100_000},
	{name = "life", kinds = KINDS_PARTICLES, type = .Range, at = SPRAY + offset_of(Spray, life), hi = ENDLESS, flags = {.Above}},
	{name = "direction", kinds = {.Particles2D}, type = .Vec2,
		get = proc(n: ^Node) -> ks.Value { return dir_flip(n.spray.direction.xy) },
		set = proc(n: ^Node, v: ks.Value) -> string { n.spray.direction.xy = dir_flip(v.(ks.Vec2)); return "" }},
	{name = "direction", kinds = {.Particles3D}, type = .Vec3, at = SPRAY + offset_of(Spray, direction)},
	{name = "spread", kinds = KINDS_PARTICLES, type = .Float, at = SPRAY + offset_of(Spray, spread), hi = 360},
	{name = "speed", kinds = KINDS_PARTICLES, type = .Range, at = SPRAY + offset_of(Spray, speed)},
	{name = "gravity", kinds = KINDS_PARTICLES, type = .Float, at = offset_of(Node, gravity)},
	{name = "drag", kinds = KINDS_PARTICLES, type = .Float, at = SPRAY + offset_of(Spray, drag), hi = ENDLESS},
	{name = "area", kinds = {.Particles2D}, type = .Vec2, at = SPRAY + offset_of(Spray, area), hi = ENDLESS},
	{name = "area", kinds = {.Particles3D}, type = .Vec3, at = SPRAY + offset_of(Spray, area), hi = ENDLESS},
	{name = "size", kinds = KINDS_PARTICLES, type = .Range, at = SPRAY + offset_of(Spray, size), hi = ENDLESS},
	{name = "grow", kinds = KINDS_PARTICLES, type = .Float, at = SPRAY + offset_of(Spray, grow), hi = ENDLESS},
	{name = "angle", kinds = KINDS_PARTICLES, type = .Range, at = SPRAY + offset_of(Spray, angle)},
	{name = "spin", kinds = KINDS_PARTICLES, type = .Range, at = SPRAY + offset_of(Spray, spin)},
	{name = "trail", kinds = KINDS_PARTICLES, type = .Float, at = SPRAY + offset_of(Spray, trail), hi = ENDLESS},
	{name = "shape", kinds = KINDS_PARTICLES, type = .Choice, at = SPRAY + offset_of(Spray, shape), names = speck_names},
	{name = "texture", kinds = KINDS_PARTICLES, type = .Text, get = node_picture, set = node_set_picture},
	{name = "hframes", kinds = KINDS_PARTICLES, type = .Int, at = offset_of(Node, hframes), lo = 1, hi = 1024},
	{name = "vframes", kinds = KINDS_PARTICLES, type = .Int, at = offset_of(Node, vframes), lo = 1, hi = 1024},
	{name = "color", also = "modulate", kinds = KINDS_PARTICLES, type = .Color, at = offset_of(Node, color)},
	{name = "colors", kinds = KINDS_PARTICLES, type = .Colors, at = SPRAY + offset_of(Spray, colors)},
	{name = "glow", kinds = KINDS_PARTICLES, type = .Float, at = offset_of(Node, glow), hi = 1},
	{name = "follow", kinds = KINDS_PARTICLES, type = .Bool, at = SPRAY + offset_of(Spray, follow), after = proc(n: ^Node) { if n.in_tree { particles_clear(n) } }}, // the ones that are out are counted from another place
	{name = "head_start", kinds = KINDS_PARTICLES, type = .Float, at = SPRAY + offset_of(Spray, head_start), hi = ENDLESS},
	{name = "count", kinds = KINDS_PARTICLES, type = .Own, flags = {.Read, .Unsaved}, get = proc(n: ^Node) -> ks.Value { return i64(n.cloud != nil ? len(n.cloud.all) : 0) }},
	{name = "finished", kinds = KINDS_PARTICLES, type = .Signal, at = offset_of(Node, sig_finished)},

	// ---- texts and controls
	{name = "text", kinds = KINDS_TEXT, type = .Text, at = offset_of(Node, text)},
	{name = "translate", kinds = KINDS_TEXT, type = .Bool, get = proc(n: ^Node) -> ks.Value { return !n.no_translate }, set = proc(n: ^Node, v: ks.Value) -> string { n.no_translate = !v.(bool); return "" }},
	{name = "text_color", kinds = {.TouchButton}, type = .Color, at = offset_of(Node, color2)},
	{name = "action", kinds = {.TouchButton}, type = .Text, at = offset_of(Node, action)},
	{name = "font", kinds = KINDS_TEXT, type = .Text, at = offset_of(Node, font_path), set = node_set_font},
	{name = "font_size", kinds = KINDS_TEXT, type = .Int, at = offset_of(Node, font_size), lo = 1, hi = 512},
	{name = "align", kinds = {.Label}, type = .Choice, at = offset_of(Node, align), names = align_names},
	{name = "size", kinds = {.Label}, type = .Vec2, at = offset_of(Node, size)},
	{name = "wrap", kinds = {.Label}, type = .Bool, at = offset_of(Node, wrap)},
	{name = "outline", kinds = KINDS_TEXT, type = .Float, at = offset_of(Node, edge), hi = 64},
	{name = "outline_color", kinds = KINDS_TEXT, type = .Color, at = offset_of(Node, edge_color)},
	{name = "text_size", kinds = {.Label}, type = .Vec2, flags = {.Read, .Unsaved}, get = label_text_size},
	{name = "radius", kinds = {.Joystick}, type = .Float, at = offset_of(Node, radius), hi = ENDLESS, flags = {.Above}},
	{name = "deadzone", kinds = {.Joystick}, type = .Float, at = offset_of(Node, deadzone), hi = 0.95},
	{name = "area", kinds = {.Joystick}, type = .Vec2, at = offset_of(Node, area), hi = ENDLESS},
	{name = "enabled", kinds = {.TouchButton, .Joystick}, type = .Bool, at = offset_of(Node, enabled)},
	{name = "action", kinds = {.Joystick}, type = .Text, at = offset_of(Node, action), set = joystick_set_actions},
	{name = "color", also = "modulate", kinds = {.ColorRect, .Shape2D, .Label, .TouchButton, .Joystick}, type = .Color, at = offset_of(Node, color)},
	{name = "value", kinds = {.Joystick}, type = .Vec2, flags = {.Read, .Unsaved}, at = offset_of(Node, stick)},
	{name = "down", kinds = {.TouchButton, .Joystick}, type = .Bool, flags = {.Read, .Unsaved}, at = offset_of(Node, ctl_down)},
	{name = "pressed", kinds = {.TouchButton}, type = .Signal, at = offset_of(Node, sig_entered)},
	{name = "released", kinds = {.TouchButton}, type = .Signal, at = offset_of(Node, sig_exited)},
	{name = "columns", kinds = {.Menu}, type = .Int, at = offset_of(Node, columns), lo = 1, hi = 1000},
	{name = "gap", kinds = {.Menu}, type = .Float, at = offset_of(Node, gap)},
	{name = "alone", kinds = {.Menu}, type = .Bool, at = offset_of(Node, alone)},
	{name = "picked_color", kinds = {.Menu}, type = .Color, at = offset_of(Node, color)},
	{name = "picked", kinds = {.Menu}, type = .Own, flags = {.Unsaved}, get = proc(n: ^Node) -> ks.Value { return node_value(menu_picked(n)) }, set = menu_set_picked},
	{name = "chosen", kinds = {.Menu}, type = .Signal, at = offset_of(Node, sig_entered)},
	{name = "moved", kinds = {.Menu}, type = .Signal, at = offset_of(Node, sig_exited)},
	{name = "back", kinds = {.Menu}, type = .Signal, at = offset_of(Node, sig_finished)},

	// ---- joints
	{name = "type", kinds = {.Joint2D}, type = .Choice, at = JOINT + offset_of(Joint_Cfg, type), names = proc() -> []string { return joint_names()[:int(Joint_Kind.Ball)] }},
	{name = "type", kinds = {.Joint3D}, type = .Choice, at = JOINT + offset_of(Joint_Cfg, type), names = joint3d_names},
	{name = "a", kinds = KINDS_JOINT, type = .Text, at = JOINT + offset_of(Joint_Cfg, a), after = joint_ends_changed},
	{name = "b", kinds = KINDS_JOINT, type = .Text, at = JOINT + offset_of(Joint_Cfg, b), after = joint_ends_changed},
	{name = "collide", kinds = KINDS_JOINT, type = .Bool, at = JOINT + offset_of(Joint_Cfg, collide)},
	{name = "limit", kinds = KINDS_JOINT, type = .Vec2, at = JOINT + offset_of(Joint_Cfg, limit)},
	{name = "motor_speed", kinds = KINDS_JOINT, type = .Float, at = JOINT + offset_of(Joint_Cfg, motor_speed)},
	{name = "motor_force", kinds = KINDS_JOINT, type = .Float, at = JOINT + offset_of(Joint_Cfg, motor_force), hi = ENDLESS},
	{name = "length", kinds = KINDS_JOINT, type = .Float, at = JOINT + offset_of(Joint_Cfg, length), hi = ENDLESS},
	{name = "hertz", kinds = KINDS_JOINT, type = .Float, at = JOINT + offset_of(Joint_Cfg, hertz), hi = ENDLESS},
	{name = "damping", kinds = KINDS_JOINT, type = .Float, at = JOINT + offset_of(Joint_Cfg, damping), hi = ENDLESS},
	{name = "break_force", kinds = KINDS_JOINT, type = .Float, at = JOINT + offset_of(Joint_Cfg, break_force), hi = ENDLESS},
	{name = "broken", kinds = KINDS_JOINT, type = .Bool, flags = {.Unsaved}, at = offset_of(Node, joint_broken)}, // false = put it back together
	{name = "active", kinds = KINDS_JOINT, type = .Bool, flags = {.Read, .Unsaved}, get = proc(n: ^Node) -> ks.Value { return n.kind == .Joint3D ? joint3d_active(n) : joint2d_active(n) }},
	{name = "force", kinds = KINDS_JOINT, type = .Float, flags = {.Read, .Unsaved}, get = proc(n: ^Node) -> ks.Value { return f64(n.kind == .Joint3D ? joint3d_force(n) : joint2d_force(n)) }},
	{name = "angle", kinds = KINDS_JOINT, type = .Float, flags = {.Read, .Unsaved}, get = proc(n: ^Node) -> ks.Value { return f64(n.kind == .Joint3D ? joint3d_angle(n) : joint2d_angle(n)) }},
	{name = "offset", kinds = KINDS_JOINT, type = .Float, flags = {.Read, .Unsaved}, get = proc(n: ^Node) -> ks.Value { return f64(n.kind == .Joint3D ? joint3d_offset(n) : joint2d_offset(n)) }},
	{name = "stretch", kinds = KINDS_JOINT, type = .Float, flags = {.Read, .Unsaved}, get = proc(n: ^Node) -> ks.Value { return f64(n.kind == .Joint3D ? joint3d_stretch(n) : joint2d_stretch(n)) }},
	{name = "snapped", kinds = KINDS_JOINT, type = .Signal, at = offset_of(Node, sig_finished)},
}

// "morph.smile", "morph.blink"...: one for each morph of the model of a Mesh3D, so they are not in the table.
MORPH_PREFIX :: "morph."

// ---------------- finding one ----------------

// For each kind of node, a small table from a name to its row (+ 1; 0 = free).
Name_Table :: [256]u8

@(private = "file") prop_names: [Node_Kind]Name_Table
@(private = "file") prop_names_ready: bool

// Tells apart most of the names a node has, looking at three letters.
@(private)
name_place :: #force_inline proc(s: string) -> u8 {
	n := len(s)
	return n == 0 ? 0 : u8(n * 7 + int(s[0]) * 31 + int(s[n / 2]) * 17 + int(s[n - 1]) * 5)
}

@(private)
name_table_add :: proc(t: ^Name_Table, name: string, index: int) {
	at := name_place(name)
	for t[at] != 0 { at += 1 }
	t[at] = u8(index + 1)
}

find_prop :: proc(kind: Node_Kind, name: string) -> ^Prop {
	if !prop_names_ready {
		prop_names_ready = true
		#assert(len(PROPS) < 200)
		for p, i in PROPS {
			for k in p.kinds {
				name_table_add(&prop_names[k], p.name, i)
				if p.also != "" { name_table_add(&prop_names[k], p.also, i) }
			}
		}
	}
	t := &prop_names[kind]
	for at := name_place(name); t[at] != 0; at += 1 {
		p := &PROPS[t[at] - 1]
		if p.name == name || (p.also == name && name != "") { return p }
	}
	return nil
}

// ---------------- reading and writing ----------------

prop_get :: proc(n: ^Node, p: ^Prop) -> ks.Value {
	if p.get != nil { return p.get(n) }
	at := rawptr(uintptr(n) + p.at)
	switch p.type {
	case .Bool:   return (^bool)(at)^
	case .Int:    return i64((^int)(at)^)
	case .Float:  return f64((^f32)(at)^)
	case .Text:   return (^string)(at)^
	case .Vec2:   return (^Vec2)(at)^
	case .Vec3:   return (^Vec3)(at)^
	case .Color:  return color_value((^Color)(at)^)
	case .Choice: return p.names()[(^int)(at)^]
	case .Layers: return i64((^u32)(at)^)
	case .Range:
		r := (^Vec2)(at)^
		return r.x == r.y ? f64(r.x) : r
	case .Colors:
		return colors_value((^Colors)(at)^)
	case .Signal:
		s := (^^ks.Signal)(at)
		if s^ == nil { s^ = ks.new_signal(p.name) }
		return s^
	case .Own:
	}
	return nil
}

// Gives "", or what is wrong with the value ("must be a number, got \"red\""), and then nothing changes. `soft` is for what
// moves by itself (tweens, Flux): a number beyond the limits stays at the limit.
prop_set :: proc(n: ^Node, p: ^Prop, value: ks.Value, soft := false) -> (problem: string) {
	if .Read in p.flags || p.type == .Signal || (p.type == .Own && p.set == nil) { return ks.READ_ONLY }
	if .Place in p.flags { between_note(n) }
	at := rawptr(uintptr(n) + p.at)
	mine := p.set == nil // or it is `set` who keeps it
	v := value
	#partial switch p.type {
	case .Bool:
		b, ok := v.(bool)
		if !ok { return ks.must_be("true or false", v) }
		if mine { (^bool)(at)^ = b }
	case .Int:
		i, ok := v.(i64)
		if f, is_float := v.(f64); is_float && soft && abs(f) < 1e15 { i, ok = i64(math.round(f)), true }
		if !ok { return ks.must_be("an int", v) }
		x := [1]f32{f32(i)}
		if p.lo != p.hi {
			if !within(p, x[:], soft) { return ks.must_be(limits_text(p), v) }
			if f32(i) != x[0] { i = i64(x[0]) }
		}
		v = i
		if mine { (^int)(at)^ = int(i) }
	case .Float:
		f, ok := ks.to_f64(v)
		if !ok || f - f != 0 { return ks.must_be("a number", v) }
		x := [1]f32{f32(f)}
		if !within(p, x[:], soft) { return ks.must_be(limits_text(p), v) }
		v = f64(x[0])
		if mine { (^f32)(at)^ = x[0] }
	case .Vec2:
		x, ok := v.(ks.Vec2)
		if !ok { return ks.must_be("a Vec2", v) }
		if !within(p, x[:], soft) { return ks.must_be(vector_limits(p), v) }
		v = x
		if mine { (^Vec2)(at)^ = x }
	case .Vec3:
		x, ok := v.(ks.Vec3)
		if !ok { return ks.must_be("a Vec3", v) }
		if !within(p, x[:], soft) { return ks.must_be(vector_limits(p), v) }
		v = x
		if mine { (^Vec3)(at)^ = x }
	case .Text:
		s, ok := v.(string)
		if !ok { return ks.must_be("a String", v) }
		if mine { set_text((^string)(at), s) }
	case .Color:
		c, ok := color_of(v)
		if !ok { return ks.must_be("a color like \"#ff8800\" or [1.0, 0.5, 0.0, 1.0]", v) }
		if mine { (^Color)(at)^ = c }
	case .Choice:
		s, ok := v.(string)
		index := -1
		for name, i in p.names() { if ok && name == s && name != "" { index = i } }
		if index < 0 { return ks.must_be(one_of(p.names()), v) }
		if mine { (^int)(at)^ = index }
	case .Layers:
		m, bad := layers_of(v)
		if bad != "" { return bad }
		if mine { (^u32)(at)^ = m }
	case .Range:
		x, ok := v.(ks.Vec2)
		if f, is_number := ks.to_f64(v); is_number { x, ok = f32(f), true }
		if !ok || x - x != {} { return ks.must_be("a number, or a Vec2 with the least and the most", v) }
		if !within(p, x[:], soft) { return ks.must_be(limits_text(p), v) }
		(^Vec2)(at)^ = x
	case .Colors:
		ramp, bad := colors_of(v)
		if bad != "" { return bad }
		(^Colors)(at)^ = ramp
	}
	if !mine { problem = p.set(n, v) }
	if problem == "" && p.after != nil { p.after(n) }
	return
}

// Whether two nodes of the same kind have the same there.
prop_same :: proc(a, b: ^Node, p: ^Prop) -> bool {
	if p.type == .Signal { return true }
	if p.get != nil { return ks.values_equal(prop_get(a, p), prop_get(b, p)) }
	x, y := rawptr(uintptr(a) + p.at), rawptr(uintptr(b) + p.at)
	#partial switch p.type {
	case .Bool:         return (^bool)(x)^ == (^bool)(y)^
	case .Int, .Choice: return (^int)(x)^ == (^int)(y)^
	case .Float:        return (^f32)(x)^ == (^f32)(y)^
	case .Text:         return (^string)(x)^ == (^string)(y)^
	case .Vec2, .Range: return (^Vec2)(x)^ == (^Vec2)(y)^
	case .Vec3:         return (^Vec3)(x)^ == (^Vec3)(y)^
	case .Color:        return (^Color)(x)^ == (^Color)(y)^
	case .Layers:       return (^u32)(x)^ == (^u32)(y)^
	case .Colors:       return (^Colors)(x)^ == (^Colors)(y)^
	}
	return true
}

// Leaves it as it is in `from`, another node of the same kind: how the inspector puts a value back.
prop_reset :: proc(n, from: ^Node, p: ^Prop) {
	if p.flags & {.Read, .Unsaved} != {} || p.type == .Signal { return }
	if p.name == "map" || p.name == "map_offset" { n.map_offset = tm_offset(from); tm_set_text(n, prop_get(from, find_prop(n.kind, "map"))); return }
	prop_set(n, p, prop_get(from, p), soft = true)
	if p.name == "animation" { n.playing = from.playing } // choosing one starts it
}

// The value as a scene file has it.
prop_write :: proc(sb: ^strings.Builder, n: ^Node, p: ^Prop) {
	#partial switch p.type {
	case .Float:
		f, _ := ks.to_f64(prop_get(n, p))
		ks.write_number(sb, f, 32)
	case .Color:
		color_write(sb, (^Color)(uintptr(n) + p.at)^)
	case .Colors:
		ramp := (^Colors)(uintptr(n) + p.at)
		strings.write_byte(sb, '[')
		for c, i in ramp.of[:ramp.count] { if i > 0 { strings.write_string(sb, ", ") }; color_write(sb, c) }
		strings.write_byte(sb, ']')
	case .Range:
		r := (^Vec2)(uintptr(n) + p.at)^
		if r.x == r.y { ks.write_number(sb, f64(r.x), 32) } else { ks.write_literal(sb, r) }
	case: ks.write_literal(sb, prop_get(n, p))
	}
}

@(private = "file")
color_write :: proc(sb: ^strings.Builder, c: Color) {
	for x in c { if x < 0 || x > 1 { ks.write_literal(sb, color_value(c)); return } } // brighter than what a "#" can say
	fmt.sbprintf(sb, "\"%s\"", color_to_hex(c))
}

// found = false: this kind of node has nothing with that name.
node_set :: proc(n: ^Node, name: string, v: ks.Value, soft := false) -> (found: bool, problem: string) {
	if p := find_prop(n.kind, name); p != nil { return true, prop_set(n, p, v, soft) }
	if n.kind == .Mesh3D && strings.has_prefix(name, MORPH_PREFIX) { return true, mesh_set_morph_prop(n, name[len(MORPH_PREFIX):], v) }
	return false, ""
}

node_get_value :: proc(n: ^Node, name: string) -> (v: ks.Value, found: bool) {
	if p := find_prop(n.kind, name); p != nil { return prop_get(n, p), true }
	if n.kind == .Mesh3D && strings.has_prefix(name, MORPH_PREFIX) {
		f, ok := node_get_morph(n, name[len(MORPH_PREFIX):])
		return f64(f), ok
	}
	return nil, false
}

// The same for whoever only has the Native. A text belongs to the engine: ks.gc_string() a copy before a script gets it.
node_get_prop :: proc(self: ^ks.Native, name: string) -> (ks.Value, bool) { return node_get_value(cast(^Node)self.data, name) }
node_set_prop :: proc(self: ^ks.Native, name: string, v: ks.Value) -> bool {
	found, problem := node_set(cast(^Node)self.data, name, v)
	return found && problem == ""
}

// Puts a copy of `s` in `dst`. It may be part of what was there.
set_text :: proc(dst: ^string, s: string) {
	if dst^ == s { return }
	old := dst^
	dst^ = strings.clone(s)
	delete(old)
}

// ---------------- limits ----------------

@(private = "file")
within :: proc(p: ^Prop, parts: []f32, soft: bool) -> bool {
	for &x in parts {
		if x - x != 0 { return false } // not a number, or without end
		if p.lo == p.hi || (x <= p.hi && (.Above in p.flags ? x > p.lo : x >= p.lo)) { continue }
		if !soft { return false }
		x = clamp(x, .Above in p.flags ? p.lo + 0.001 : p.lo, p.hi)
	}
	return true
}

@(private = "file")
limits_text :: proc(p: ^Prop) -> string {
	if p.lo == p.hi { return "a number" }
	above := .Above in p.flags
	if p.hi == ENDLESS { return above ? fmt.tprintf("more than %v", p.lo) : fmt.tprintf("%v or more", p.lo) }
	return above ? fmt.tprintf("more than %v and at most %v", p.lo, p.hi) : fmt.tprintf("between %v and %v", p.lo, p.hi)
}

@(private = "file")
vector_limits :: proc(p: ^Prop) -> string { return p.lo == p.hi ? "made of numbers" : fmt.tprintf("%s in each axis", limits_text(p)) }

// `"box", "circle" or "polygon"`
one_of :: proc(names: []string) -> string {
	sb := strings.builder_make(context.temp_allocator)
	last := -1
	for name, i in names { if name != "" { last = i } }
	first := true
	for name, i in names {
		if name == "" { continue }
		fmt.sbprintf(&sb, "%s\"%s\"", first ? "" : (i == last ? " or " : ", "), name)
		first = false
	}
	return strings.to_string(sb)
}

// ---------------- names of the choices ----------------

@(private = "file") outline_names :: proc() -> []string { return slice.enumerated_array(&OUTLINE_NAMES) }
@(private = "file") shape_names :: proc() -> []string { return slice.enumerated_array(&SHAPE_NAMES) }
@(private = "file") body_names :: proc() -> []string { return slice.enumerated_array(&BODY_NAMES) }
@(private = "file") speck_names :: proc() -> []string { return slice.enumerated_array(&SPECK_NAMES) }
@(private = "file") align_names :: proc() -> []string { return slice.enumerated_array(&ALIGN_NAMES) }
@(private = "file") joint_names :: proc() -> []string { return slice.enumerated_array(&JOINT_NAMES) }
@(private = "file") joint3d_names :: proc() -> []string {
	@(static) names: [Joint_Kind]string
	names = JOINT_NAMES
	names[.Wheel] = "" // only in 2D
	return slice.enumerated_array(&names)
}

ALIGN_NAMES := [Text_Align]string{.Left = "left", .Center = "center", .Right = "right"}

// ---------------- the ones that do more than keeping a value ----------------

// It is among the solid ones now, or it is not (lists.odin).
@(private = "file")
body_changed :: proc(n: ^Node) { tree_changed(); solid_came() }

// Puts it at a place of the world, wherever its parent is.
node_put_at :: proc(n: ^Node, place: Vec2) -> (ok: bool) {
	p := world_flip(place) // the engine works y-down
	held := held_flat(n)
	at := local_flip(held ? transform_xform(transform_inverse(node_global_transform(n.parent)), p) : p, held)
	ok = at - at == {}
	if ok { n.position = at }
	return
}

node3d_put_at :: proc(n: ^Node, p: Vec3) -> (ok: bool) {
	held, is_held := node_parent_matrix3(n)
	at := is_held ? mat_point(linalg_inverse(held), p) : p
	ok = at - at == {}
	if ok { n.pos3 = at }
	return
}

@(private = "file")
too_far :: proc(n: ^Node) -> string { return fmt.tprintf("cannot be there: the numbers are too large for something that is inside %s", n.parent != nil ? n.parent.name : "it") }

// Where a node is in the world, to leave it there when another one holds it (the editor, when a row of the tree is dragged).
World_Place :: struct { flat: Transform2D, deep: Mat4 }

world_place :: proc(n: ^Node) -> (p: World_Place) {
	if is_2d(n) { p.flat = node_global_transform(n) } else if is_3d(n) { p.deep = node_global_matrix3(n) }
	return
}

// Without the crumbs that are left by going to the world and back: 536 and not 535.99994.
tidy :: proc(x: f32) -> f32 { return abs(x) < 1e6 ? math.round(x * 10000) / 10000 : x }

// What is askew because of a holder that is wider than tall cannot be said with a turn and a scale: it takes the nearest.
world_put_back :: proc(n: ^Node, p: World_Place) {
	near :: proc(a, b: Vec3) -> bool { return vlen(a - b) <= 1e-4 * max(vlen(a), vlen(b), 1e-3) }
	if is_2d(n) {
		node_put_at(n, world_flip(p.flat.o))
		for &x in n.position { x = tidy(x) }
		now := node_global_transform(n)
		if near({now.x.x, now.x.y, 0}, {p.flat.x.x, p.flat.x.y, 0}) && near({now.y.x, now.y.y, 0}, {p.flat.y.x, p.flat.y.y, 0}) { return }
		t := p.flat
		if held_flat(n) { t = transform_mul(transform_inverse(node_global_transform(n.parent)), t) }
		wide := math.sqrt(t.x.x * t.x.x + t.x.y * t.x.y)
		if wide < 1e-9 { return }
		n.rotation = tidy(angle_flip(math.atan2(t.x.y, t.x.x)) / DEG)
		n.scale = {tidy(wide), tidy((t.x.x * t.y.y - t.x.y * t.y.x) / wide)}
	} else if is_3d(n) {
		node3d_put_at(n, mat_col(p.deep, 3))
		for &x in n.pos3 { x = tidy(x) }
		now := node_global_matrix3(n)
		if near(mat_col(now, 0), mat_col(p.deep, 0)) && near(mat_col(now, 1), mat_col(p.deep, 1)) && near(mat_col(now, 2), mat_col(p.deep, 2)) { return }
		m := p.deep
		if held, ok := node_parent_matrix3(n); ok { m = linalg_inverse(held) * m }
		x, y, z := mat_col(m, 0), mat_col(m, 1), mat_col(m, 2)
		size := Vec3{vlen(x), vlen(y), vlen(z)}
		if min(size.x, size.y, size.z) < 1e-9 { return }
		if vdot(vcross(x, y), z) < 0 { size.x = -size.x }
		n.rot3 = euler_from_basis(x / size.x, y / size.y, z / size.z)
		n.scale3 = size
		for i in 0 ..< 3 { n.rot3[i], n.scale3[i] = tidy(n.rot3[i]), tidy(n.scale3[i]) }
	}
}

@(private = "file")
node_picture :: proc(n: ^Node) -> ks.Value { return n.texture != nil ? n.texture.path : "" }

@(private = "file")
node_set_picture :: proc(n: ^Node, v: ks.Value) -> string {
	path := v.(string)
	n.texture = path == "" ? nil : load_texture(path)
	if n.texture != nil && n.texture.missing { warn("the picture %s %s", n.texture.path, n.texture.problem) }
	return ""
}

@(private = "file")
node_picture2 :: proc(n: ^Node) -> ks.Value { return n.texture2 != nil ? n.texture2.path : "" }

@(private = "file")
node_set_picture2 :: proc(n: ^Node, v: ks.Value) -> string {
	n.texture, n.texture2 = n.texture2, n.texture // the same, with the other one
	problem := node_set_picture(n, v)
	n.texture, n.texture2 = n.texture2, n.texture
	return problem
}

// The file is read now: if it cannot be, that is told with the line that asks for it.
@(private = "file")
node_set_font :: proc(n: ^Node, v: ks.Value) -> string {
	set_text(&n.font_path, normalize_path(v.(string)))
	if n.font_path != "" { font_file(n.font_path) }
	return ""
}

@(private = "file")
set_texture_repeat :: proc(n: ^Node, v: ks.Value) -> string {
	r, ok := v.(ks.Vec2)
	if !ok {
		f, is_number := ks.to_f64(v)
		if !is_number { return ks.must_be("a Vec2 or a number", v) }
		r = {f32(f), f32(f)}
	}
	if r - r != {} { return "must be made of numbers" }
	n.texture_repeat = r
	return ""
}

@(private = "file")
label_text_size :: proc(n: ^Node) -> ks.Value {
	return label_text(n).size
}

texts_value :: proc(texts: []string) -> ks.Value {
	a := ks.new_array(len(texts))
	for s in texts { append(&a.items, ks.gc_string(strings.clone(s))) }
	return a
}

// ---------------- values with a meaning for the engine ----------------

color_of :: proc(v: ks.Value) -> (Color, bool) {
	#partial switch x in v {
	case string: return color_from_hex(x)
	case ^ks.Array:
		if len(x.items) != 3 && len(x.items) != 4 { return {}, false }
		c := Color{0, 0, 0, 1}
		for item, i in x.items {
			f, ok := ks.to_f64(item)
			if !ok || f - f != 0 { return {}, false }
			c[i] = f32(f)
		}
		return c, true
	}
	return {}, false
}

colors_value :: proc(ramp: Colors) -> ks.Value {
	a := ks.new_array(ramp.count)
	for i in 0 ..< ramp.count { append(&a.items, color_value(ramp.of[i])) }
	return a
}

// A list of colors, or a single one.
colors_of :: proc(v: ks.Value) -> (ramp: Colors, problem: string) {
	if c, ok := color_of(v); ok { ramp.of[0], ramp.count = c, 1; return }
	a, is_list := v.(^ks.Array)
	if is_list && len(a.items) == 0 { return {}, "needs at least one color" }
	if !is_list { return {}, ks.must_be("a color, or a list of them like [\"#ffcc00\", \"#ff000000\"]", v) }
	if len(a.items) > COLORS_MOST { return {}, fmt.tprintf("can have up to %d colors, and there are %d", COLORS_MOST, len(a.items)) }
	for item, i in a.items {
		c, ok := color_of(item)
		if !ok { return {}, fmt.tprintf("has something else among its colors: each one %s", ks.must_be("like \"#ff8800\" or [1.0, 0.5, 0.0, 1.0]", item)) }
		ramp.of[i] = c
	}
	ramp.count = len(a.items)
	return
}

color_value :: proc(c: Color) -> ks.Value {
	a := ks.new_array(4)
	for x in c { append(&a.items, f64(x)) }
	return a
}

// The bit of a named layer (project.nuvia: layer.<number> = name).
layer_bit :: proc(name: string) -> (u32, bool) {
	if name != "" { for nm, i in g.project.layer_names { if nm == name { return u32(1) << u32(i), true } } }
	return 0, false
}

// Layers as a script gives them: an int bitmask (bit 0 = layer 1; -1 = all), the name of one, or a list of numbers and names,
// [1, "enemies"].
layers_of :: proc(v: ks.Value) -> (layers: u32, problem: string) {
	#partial switch x in v {
	case i64: return u32(x & 0xFFFF_FFFF), ""
	case string:
		if b, known := layer_bit(x); known { return b, "" }
		names := make([dynamic]string, context.temp_allocator)
		for name in g.project.layer_names { if name != "" { append(&names, name) } }
		if len(names) == 0 { return 0, fmt.tprintf("cannot be \"%s\": this project has no layers with a name", x) }
		return 0, fmt.tprintf("cannot be \"%s\": the layers of this project are %s", x, strings.join(names[:], ", ", context.temp_allocator))
	case ^ks.Array:
		for item in x.items {
			if i, is_int := item.(i64); is_int && i >= 1 && i <= 32 { layers |= u32(1) << u32(i - 1); continue }
			if _, is_text := item.(string); !is_text { return 0, fmt.tprintf("must be a list of layers from 1 to 32, or their names; it has %s", ks.to_string(item)) }
			one, bad := layers_of(item)
			if bad != "" { return 0, bad }
			layers |= one
		}
		return layers, ""
	}
	return 0, ks.must_be("a layer: its name, a list of them like [1, 3], or a number with their bits", v)
}
