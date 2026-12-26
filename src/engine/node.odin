package engine

import "core:fmt"
import "core:strings"
import ks "../kscript"

Node_Kind :: enum {
	Node,
	Node2D,
	Sprite2D,
	ColorRect,
	Camera2D,
	Label,
	Shape2D,
	Walker2D,
	Zone2D,
	AnimatedSprite2D,
	TileMap,
	TouchButton,
	Joystick,
	Node3D,
	Mesh3D,
	Camera3D,
	Sun3D,
	Lamp3D,
	Sky3D,
	Walker3D,
	Zone3D,
	Joint2D,
	Joint3D,
}

NODE_KIND_NAMES := [Node_Kind]string{
	.Node = "Node", .Node2D = "Node2D", .Sprite2D = "Sprite2D",
	.ColorRect = "ColorRect", .Camera2D = "Camera2D", .Label = "Label",
	.Shape2D = "Shape2D", .Walker2D = "Walker2D", .Zone2D = "Zone2D", .AnimatedSprite2D = "AnimatedSprite2D",
	.TileMap = "TileMap", .TouchButton = "TouchButton", .Joystick = "Joystick",
	.Node3D = "Node3D", .Mesh3D = "Mesh3D", .Camera3D = "Camera3D", .Sun3D = "Sun3D", .Lamp3D = "Lamp3D", .Sky3D = "Sky3D", .Walker3D = "Walker3D", .Zone3D = "Zone3D",
	.Joint2D = "Joint2D", .Joint3D = "Joint3D",
}

ALL_LAYERS :: u32(0xFFFF_FFFF)

JOYSTICK_DEFAULT_ACTIONS :: "ui_left,ui_right,ui_up,ui_down"

node_kind_from_name :: proc(name: string) -> (Node_Kind, bool) {
	for n, k in NODE_KIND_NAMES { if n == name { return k, true } }
	return .Node, false
}

// What to try instead of a node name people bring from other engines (or from Nuvia before the 2D and 3D physics matched).
kind_hint :: proc(name: string) -> string {
	switch name {
	case "CharacterBody2D": return "Walker2D"
	case "CharacterBody3D": return "Walker3D"
	case "OmniLight3D", "SpotLight3D": return "Lamp3D"
	case "DirectionalLight3D": return "Sun3D"
	case "Area2D": return "Zone2D"
	case "Area3D": return "Zone3D"
	case "HingeJoint3D", "PinJoint3D", "SliderJoint3D", "ConeTwistJoint3D", "Generic6DOFJoint3D": return "Joint3D"
	case "PinJoint2D", "GrooveJoint2D", "DampedSpringJoint2D": return "Joint2D"
	case "CollisionShape2D", "CollisionPolygon2D": return "Shape2D (or the shape of the body itself)"
	case "StaticBody2D", "RigidBody2D": return "Shape2D, ColorRect or Sprite2D with a 'body'"
	case "StaticBody3D", "RigidBody3D", "MeshInstance3D", "CollisionShape3D": return "Mesh3D (with a 'body' if it is solid)"
	}
	return ""
}

// Every node type shares this struct (data-oriented: fields unused by a kind are ignored).
// Kind hierarchy: Node > Node2D > {Sprite2D, ColorRect, Camera2D, Label}
Node :: struct {
	name:     string,
	kind:     Node_Kind,
	parent:   ^Node,
	children: [dynamic]^Node,
	native:   ks.Native,      // bridge to KScript (native.instance = attached script)
	in_tree:  bool,
	ready:    bool,
	script_path: string,      // attached .ks (kept even in edit mode, where it is not instantiated)
	script_vars: map[string]string, // @export values set in the scene: variable name -> KScript expression text
	autoload: bool,           // project autoload (Globals-style): survives change_scene
	freed:    bool,           // queue_free'd: removed at end of frame

	// Node2D
	position: Vec2,
	rotation: f32,            // degrees
	scale:    Vec2,
	visible:  bool,
	while_paused: bool,       // goes on (its children too) while Game.paused
	locked:   bool,           // editor only: cannot be picked or dragged in the viewport
	z_index:  int,

	// ColorRect / Sprite2D
	size:     Vec2,           // ColorRect size (Sprite2D uses the texture size unless set)
	color:    Color,          // ColorRect colour / Sprite2D modulate
	texture:  ^Texture,
	centered: bool,
	no_translate: bool, // Label / TouchButton: show `text` as it is instead of looking it up in the language tables

	// Camera2D
	zoom:     f32,

	// Label
	text:      string,
	font_path: string,  // "" = built-in font
	font_size: int,
	align:     Text_Align,

	// Walker2D (runtime only, not serialised)
	velocity:   Vec2,
	on_floor:   bool,
	on_wall:    bool,
	on_ceiling: bool,

	// Zone2D / Zone3D (runtime only)
	sig_entered:   ^ks.Signal,
	sig_exited:    ^ks.Signal,
	prev_overlaps: [dynamic]^Node,
	touching:      [dynamic]^Node, // Walker2D / Walker3D: what it touches after the last step

	// AnimatedSprite2D: sprite sheet of hframes x vframes cells; `animations` = "idle:0-3,run:4-9"
	hframes, vframes: int,
	frame:      int,
	fps:        f32,
	playing:    bool,
	loop_anim:  bool,
	animations: string,
	animation:  string,   // current animation name ("" = whole sheet)
	anim_start, anim_end: int,
	anim_time:  f32,
	sig_finished: ^ks.Signal,

	// TileMap: sparse cells (x, y) -> tile id in the tileset texture (row-major, tile_size cells)
	tile_size:   Vec2,
	tiles:       map[[2]int]int,
	solid_tiles: string,       // "1,2,5" ids that block Walker2D and bodies
	solid_ids:   [dynamic]int,
	map_offset:  Vec2,         // cell of the first row/column of the `map` string (load-time only)

	// TouchButton / Joystick: screen-space virtual controls (touch_controls.odin). Position = centre.
	action:   string,          // TouchButton: action it presses. Joystick: "left,right,up,down" action names
	radius:   f32,             // Joystick
	deadzone: f32,             // Joystick: 0..0.95
	ctl_held: bool,            // runtime: a finger/mouse owns this control
	ctl_ptr:  int,             // runtime: that pointer (touch slot, -1 = mouse)
	ctl_down: bool,            // runtime: pressed
	stick:    Vec2,            // runtime: Joystick output, length 0..1

	// 3D (render3d.odin). Angles in DEGREES, +Y up, forward = -Z.
	pos3, rot3, scale3: Vec3,  // Node3D transform (all 3D kinds)
	size3:     Vec3,           // Mesh3D: box size / sphere diameter / ...
	shape:     Mesh_Shape,     // Mesh3D
	model:     ^Mesh,          // Mesh3D: drawn instead of the shape (model3d.odin); shared, never freed
	model_path: string,        // Mesh3D: what the scene asked for, kept even when it cannot be read
	pose:      ^Pose,          // Mesh3D: runtime, its model as it is now (rig3d.odin). Uses `animation`, `playing`, `loop_anim`, `anim_time` too
	morph_values: [dynamic]Morph_Value, // Mesh3D: what set_morph was told, by name
	bone:      string,         // any 3D node inside a Mesh3D: name of the bone of its model that it follows ("" = the model itself)
	bone_id, bone_seen: int,   // runtime: that bone in the rig (-1 = there is none) / Mesh.id it was looked up in (0 = not yet)
	bone_turn: Mat4,           // runtime: undoes the turn the bone has at rest
	play_speed, blend: f32,    // Mesh3D: animation speed (1 = normal) / seconds to change from one to another
	texture_repeat: Vec2,      // Mesh3D: how many times the picture repeats
	glow:      f32,            // Mesh3D: light of its own (it does not light other things)
	fov:       f32,            // Camera3D: vertical field of view
	near_clip, far_clip: f32,  // Camera3D
	color2:    Color,          // Sky3D: horizon colour (colour = zenith)
	energy:    f32,            // Sun3D / Lamp3D: light strength (Lamp3D range = `radius`). Sky3D: ambient strength
	fog:       f32,            // Sky3D: fog density towards the horizon colour
	shadow, shadow_range: f32, // Sun3D, Lamp3D: how dark shadows are (0 = none). Sun3D: how far from the camera they reach
	bands:     int,            // Sun3D: 0 = smooth light, N = N soft toon steps

	// Physics3D (physics3d.odin)
	body:      Body_Mode,      // Mesh3D: none | static | dynamic | kinematic
	mass, friction, bounce, gravity_scale: f32, // Mesh3D bodies
	height, gravity, max_slope: f32, // Walker2D / Walker3D (radius = `radius`; origin at the feet)
	lock_rotation: bool,       // bodies: never rotate
	layer, mask: u32,          // collision layers (bit n-1 = layer n): what I am / what I collide with
	tm_rev:    int,            // TileMap: bumped when tiles change (Physics2D rebuilds its shapes)
	vel3:      Vec3,           // Walker3D velocity (y is managed while airborne). Bodies: speed to start with (2D ones use `velocity`)
	spin0:     Vec3,           // bodies: spin to start with, degrees per second (2D ones use z)

	// Joint2D (joint2d.odin)
	joint:     Joint_Cfg,
	joint_err: bool,           // runtime: already warned that a / b is not a body
	joint_broken: bool,        // runtime: snapped by more than joint.break_force

	// 2D shape (shapes2d.odin): Shape2D, Zone2D and the body of a ColorRect / Sprite2D; `size` and `color` are shared
	outline:     Outline2D,
	points:      [dynamic]Vec2, // polygon corners, in the user's axes
	outline_rev: int,           // bumped when the points change (Physics2D rebuilds the body)
	outline_err: bool,          // runtime: already warned about a bad outline
}

is_2d :: proc(n: ^Node) -> bool { return n.kind != .Node && !is_3d(n) }

node_new :: proc(kind: Node_Kind, name := "") -> ^Node {
	n := new(Node)
	node_init_defaults(n, kind)
	n.name = strings.clone(name == "" ? NODE_KIND_NAMES[kind] : name)
	if n.action != "" { n.action = strings.clone(n.action) }
	ks.gc_track_native(&n.native, node_finalize) // only heap nodes: node_init_defaults also runs on stack temporaries
	return n
}

node_init_defaults :: proc(n: ^Node, kind: Node_Kind) {
	n.kind = kind
	n.scale = {1, 1}
	n.visible = true
	n.color = {1, 1, 1, 1}
	n.zoom = 1
	n.centered = true
	n.font_size = 16
	if kind == .Shape2D || kind == .Zone2D { n.size = {32, 32} }
	if kind == .TouchButton { n.size = {48, 48} }
	n.radius, n.deadzone = 48, 0.2
	if kind == .Joystick { n.action = JOYSTICK_DEFAULT_ACTIONS } // literal: node_new replaces it with a heap copy
	n.hframes, n.vframes, n.fps, n.loop_anim = 1, 1, 10, true
	n.tile_size = {16, 16}
	n.scale3, n.size3, n.texture_repeat = {1, 1, 1}, {1, 1, 1}, {1, 1}
	n.play_speed, n.blend = 1, 0.2
	n.fov, n.near_clip, n.far_clip = 70, 0.1, 500
	n.energy = 1
	n.mass, n.friction, n.gravity_scale = 1, 0.5, 1
	n.layer, n.mask = 1, ALL_LAYERS
	#partial switch kind {
	case .Walker2D:
		n.radius, n.height, n.gravity, n.max_slope = 16, 48, 1400, 50
	case .Walker3D:
		n.radius, n.height, n.gravity, n.max_slope = 0.35, 1.8, 22, 50
	case .Sun3D:
		n.rot3 = {-50, -30, 0}
		n.color = {1, 0.96, 0.88, 1}
		n.shadow, n.shadow_range = 0.6, 40
	case .Lamp3D:
		n.color, n.radius = {1, 0.85, 0.6, 1}, 6
	case .Sky3D:
		n.color, n.color2 = {0.36, 0.52, 0.86, 1}, {0.86, 0.92, 1, 1}
		n.energy, n.fog = 0.45, 0.012
	case .Joint2D, .Joint3D:
		n.joint.damping = 0.5
	}
	n.native = ks.Native{class_name = NODE_KIND_NAMES[kind], data = n, vt = &node_vtable}
}

// GC finalizer: the node is unreachable (no tree, no script value). Releases only its own memory.
node_finalize :: proc(self: ^ks.Native) {
	n := cast(^Node)self.data
	for s in ([]string{n.name, n.text, n.font_path, n.script_path, n.animations, n.animation, n.solid_tiles, n.action, n.bone}) {
		if len(s) > 0 { delete(s) }
	}
	for k, v in n.script_vars { delete(k); delete(v) }
	pose_free(n)
	for v in n.morph_values { delete(v.name) }
	delete(n.morph_values)
	delete(n.script_vars)
	delete(n.children)
	delete(n.prev_overlaps)
	delete(n.touching)
	delete(n.tiles)
	delete(n.solid_ids)
	delete(n.points)
	if len(n.joint.a) > 0 { delete(n.joint.a) }
	if len(n.joint.b) > 0 { delete(n.joint.b) }
	free(n)
}

node_add_child :: proc(parent, child: ^Node) {
	if child.parent != nil { node_remove_child(child.parent, child) }
	child.parent = parent
	append(&parent.children, child) // names may repeat among siblings; get_node("X") returns the first one
	if parent.in_tree { node_enter_tree(child) }
}

// Gives `child` a name no sibling uses (Sprite2D, Sprite2D2, ...). The editor does it for newly created nodes only.
node_unique_name :: proc(parent, child: ^Node) {
	base := child.name
	idx := 2
	for {
		clash := false
		for c in parent.children { if c != child && c.name == child.name { clash = true; break } }
		if !clash { break }
		child.name = fmt.aprintf("%s%d", base, idx)
		idx += 1
	}
}

node_remove_child :: proc(parent, child: ^Node) {
	for c, i in parent.children {
		if c == child { ordered_remove(&parent.children, i); break }
	}
	child.parent = nil
	node_exit_tree(child)
}

node_find_child :: proc(parent: ^Node, name: string) -> ^Node {
	for c in parent.children { if c.name == name { return c } }
	return nil
}

// Resolve "Child/Grandchild", "../Sibling", "." relative to `from`.
node_get :: proc(from: ^Node, path: string) -> ^Node {
	cur := from
	if strings.has_prefix(path, "/") {
		cur = g.root
	}
	for part in strings.split(path, "/", context.temp_allocator) {
		switch part {
		case "", ".":
		case "..":
			if cur.parent == nil { return nil }
			cur = cur.parent
		case:
			cur = node_find_child(cur, part)
			if cur == nil { return nil }
		}
	}
	return cur
}

node_enter_tree :: proc(n: ^Node) {
	n.in_tree = true
	for c in n.children { node_enter_tree(c) }
	// `_ready` fires children-first, once.
	if !n.ready {
		n.ready = true
		if n.native.instance != nil {
			ks.run_ready_vars(&g.interp, n.native.instance) // @ready var x = $Child
			ks.call_method(&g.interp, n.native.instance, "_ready")
		}
	}
}

node_exit_tree :: proc(n: ^Node) {
	if !n.in_tree { return }
	n.in_tree = false
	for c in n.children { node_exit_tree(c) }
	if n.native.instance != nil { ks.call_method(&g.interp, n.native.instance, "_exit_tree") }
}

node_queue_free :: proc(n: ^Node) { n.freed = true }

// Detaches and tears down a subtree.
node_destroy :: proc(n: ^Node) {
	if n.parent != nil { node_remove_child(n.parent, n) } else { node_exit_tree(n) }
	for len(n.children) > 0 { node_destroy(n.children[len(n.children) - 1]) }
	delete(n.children)
	n.children = nil // node_finalize frees it too
	pose_free(n)
	n.freed = true
	n.native.dead = true // for a script it is now like null
	n.native.instance = nil // the GC reclaims the script instance; a tombstone must not keep a dangling pointer
	// NOTE: the Node memory is kept as a tombstone (scripts may still hold a ^Native pointing at it; every
	// native accessor checks `freed`). The GC finalizes it (node_finalize) once nothing references it.
}

// Y axis (project.nuvia `y_axis = up`, docs/Y_AXIS.md). Node data (position, velocity, rotation, scene files, the inspector) is in
// the USER's coordinates. Inside the engine every transform is y-down (what the renderer and Box2D use): node_local_transform
// converts, and the few places that hand data back to the user convert the other way.
//   up mode: x right, y UP, origin = bottom-left corner of the screen for top-level nodes, positive rotation = counterclockwise.
y_up :: proc() -> bool { return g != nil && g.project.y_up }

// user -> internal / internal -> user for a point in world space (a global position). Its own inverse.
world_flip :: proc(p: Vec2) -> Vec2 { return y_up() ? Vec2{p.x, f32(g.project.height) - p.y} : p }
// the same for a direction or a speed (no origin)
dir_flip :: proc(v: Vec2) -> Vec2 { return y_up() ? Vec2{v.x, -v.y} : v }
// an angle
angle_flip :: proc(a: f32) -> f32 { return y_up() ? -a : a }

// A local position in user coordinates <-> in internal ones, for a child of a 2D node (`under_2d`) or a top-level node.
local_flip :: proc(p: Vec2, under_2d: bool) -> Vec2 {
	if !y_up() { return p }
	return under_2d ? Vec2{p.x, -p.y} : world_flip(p)
}

node_local_transform :: proc(n: ^Node) -> Transform2D {
	if y_up() { return transform_from(local_flip(n.position, n.parent != nil && is_2d(n.parent)), -n.rotation * DEG, n.scale) }
	return transform_from(n.position, n.rotation * DEG, n.scale)
}

node_global_transform :: proc(n: ^Node) -> Transform2D {
	t := node_local_transform(n)
	if n.parent != nil && is_2d(n.parent) { t = transform_mul(node_global_transform(n.parent), t) }
	return t
}
