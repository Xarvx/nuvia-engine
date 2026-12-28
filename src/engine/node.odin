package engine

import "base:runtime"
import "core:fmt"
import "core:slice"
import "core:strconv"
import "core:strings"
import ks "../kscript"

Node_Kind :: enum u8 {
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
	Particles2D,
	TouchButton,
	Joystick,
	Menu,
	Node3D,
	Mesh3D,
	Camera3D,
	Sun3D,
	Lamp3D,
	Sky3D,
	Walker3D,
	Zone3D,
	Particles3D,
	Joint2D,
	Joint3D,
}

NODE_KIND_NAMES := [Node_Kind]string{
	.Node = "Node", .Node2D = "Node2D", .Sprite2D = "Sprite2D",
	.ColorRect = "ColorRect", .Camera2D = "Camera2D", .Label = "Label",
	.Shape2D = "Shape2D", .Walker2D = "Walker2D", .Zone2D = "Zone2D", .AnimatedSprite2D = "AnimatedSprite2D",
	.TileMap = "TileMap", .Particles2D = "Particles2D", .TouchButton = "TouchButton", .Joystick = "Joystick", .Menu = "Menu",
	.Node3D = "Node3D", .Mesh3D = "Mesh3D", .Camera3D = "Camera3D", .Sun3D = "Sun3D", .Lamp3D = "Lamp3D", .Sky3D = "Sky3D", .Walker3D = "Walker3D", .Zone3D = "Zone3D", .Particles3D = "Particles3D",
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
	case "Button", "TextureButton", "TouchScreenButton": return "TouchButton"
	case "VBoxContainer", "HBoxContainer", "GridContainer", "ItemList", "PopupMenu": return "Menu (with a TouchButton for each option)"
	case "NinePatchRect", "TextureRect", "Panel", "PanelContainer": return "Sprite2D (with a 'border' that does not stretch)"
	case "GPUParticles2D", "CPUParticles2D": return "Particles2D"
	case "GPUParticles3D", "CPUParticles3D": return "Particles3D"
	case "CanvasLayer", "Control": return "Node2D (with overlay = true: the camera does not move it)"
	}
	return ""
}

// Every node type shares this struct (data-oriented: fields unused by a kind are ignored). What scripts and scenes see of it
// is in props.odin.
Node :: struct {
	// What every frame looks at in every node goes first and together: memory comes in pieces of 64 bytes, and it is slow.
	kind:     Node_Kind,
	visible:  bool,
	freed:    bool,           // queue_free'd: nobody sees it, and it goes away at the end of the frame
	in_tree:  bool,
	while_paused: bool,       // goes on (its children too) while Game.paused
	centered: bool,           // Sprite2D
	flip:     bool,           // sprites: it looks the other way
	y_sort:   bool,           // 2D: what is inside it is drawn by how low on the screen it is (draw2d.odin)
	body:     Body_Mode,      // what is solid: none | static | dynamic | kinematic
	parent:   ^Node,
	native:   ks.Native,      // bridge to KScript (native.instance = attached script)
	children: [dynamic]^Node,
	position: Vec2,           // 2D nodes
	rotation: f32,            // degrees
	scale:    Vec2,
	z_index:  int,
	size:     Vec2,           // of a ColorRect, a Shape2D... (a Sprite2D uses the one of its texture unless set)
	color:    Color,          // ... or what tints its picture
	texture:  ^Texture,

	name:     string,
	ready:    bool,
	script_path: string,      // attached .ks (kept even in edit mode, where it is not instantiated)
	script_vars: map[string]string, // @export values set in the scene: variable name -> KScript expression text
	scene_path: string,       // the scene file it comes from: "enemies/slime.nscn". The text belongs to the cache of scenes
	from:     ^Node,          // editor: the node with `scene_path` whose file has this one; nil = it is of the scene being edited
	lost:     [dynamic]string, // editor: lines of its scene that mean nothing now ("speed = 3"), kept for when they do
	autoload: bool,           // project autoload (Globals-style): survives change_scene
	levels:   int,            // of nodes inside it, itself included, at most (see node_add_child)

	locked:   bool,           // editor only: cannot be picked or dragged in the viewport
	zoom:     f32,            // Camera2D

	// Label
	no_translate: bool, // also TouchButton: show `text` as it is instead of looking it up in the language tables
	text:      string,
	font_path: string,  // "" = built-in font
	font_size: int,
	align:     Text_Align,
	wrap:      bool,    // Label: a line that does not fit in its box goes on in the next one
	edge:      f32,     // also TouchButton: how wide the line around its letters is
	edge_color: Color,
	written:   ^Written, // runtime: its letters in their places (font.odin)

	// Walker2D (runtime only, not serialised)
	velocity:   Vec2,
	on_floor:   bool,
	on_wall:    bool,
	on_ceiling: bool,

	// Zones, bodies and walkers (runtime only, touch.odin)
	sig_entered: ^ks.Signal,
	sig_exited:  ^ks.Signal,
	near:        [dynamic]^Node, // whom it touches. A zone: who is inside
	within:      [dynamic]^Node, // the zones that have it inside
	rec2:        ^Rec2,          // its body in Physics2D (physics2d.odin)
	jrec2:       ^Joint_Rec,     // ... and its joint (joint2d.odin)
	rec3:        ^Rec3,          // the same in Physics3D (physics3d.odin)
	jrec3:       ^Joint3_Rec,    // ... (joint3d.odin)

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
	tiles:       Tiles,        // tilemap.odin
	solid_tiles: string,       // "1,2,5" ids that block Walker2D and bodies
	solid_ids:   [dynamic]int,
	map_offset:  Vec2,         // cell of the first row/column of the `map` string (load-time only)

	// TouchButton / Joystick: screen-space virtual controls (touch_controls.odin). Position = centre.
	texture2: ^Texture,        // TouchButton: its picture while it is down. Joystick: the one of the stick
	border:   int,             // TouchButton, Sprite2D: pixels at the sides of its picture that do not stretch
	action:   string,          // TouchButton: action it presses. Joystick: "left,right,up,down" action names
	radius:   f32,             // Joystick
	deadzone: f32,             // Joystick: 0..0.95
	ctl_held: bool,            // runtime: a finger/mouse owns this control
	ctl_ptr:  int,             // runtime: that pointer (touch slot, -1 = mouse)
	ctl_down: bool,            // runtime: pressed
	stick:    Vec2,            // runtime: Joystick output, length 0..1
	area:     Vec2,            // Joystick: it comes to a finger that lands in this box around it
	ctl_at:   Vec2,            // runtime: how far from its place it has come
	enabled:  bool,            // TouchButton, Joystick: it can be used
	overlay:  bool,            // 2D: it is seen over the world, in its place of the screen

	// Menu (menu.odin)
	columns:  int,
	gap:      f32,             // pixels between its buttons
	alone:    bool,            // while it is seen, nothing that is under it can be touched
	picked:   ^Node,           // the button that was picked last: menu_picked() says which one is now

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
	glow:      f32,            // Mesh3D: light of its own (it does not light other things). Sprites and particles: how much of them is light
	fov:       f32,            // Camera3D: vertical field of view
	near_clip, far_clip: f32,  // Camera3D
	color2:    Color,          // Sky3D: horizon colour (colour = zenith). TouchButton: the one of its text. Sprites: what fills them
	energy:    f32,            // Sun3D / Lamp3D: light strength (Lamp3D range = `radius`). Sky3D: ambient strength
	fog:       f32,            // Sky3D: fog density towards the horizon colour
	shadow, shadow_range: f32, // Sun3D, Lamp3D: how dark shadows are (0 = none). Sun3D: how far from the camera they reach
	bands:     int,            // Sun3D: 0 = smooth light, N = N soft toon steps

	// Physics3D (physics3d.odin)
	mass, friction, bounce, gravity_scale: f32, // Mesh3D bodies
	height, gravity, max_slope: f32, // Walker2D / Walker3D (radius = `radius`; origin at the feet)
	lock_rotation: bool,       // bodies: never rotate
	layer, mask: u32,          // collision layers (bit n-1 = layer n): what I am / what I collide with
	tm_rev:    int,            // TileMap: bumped when tiles change (Physics2D rebuilds its shapes)
	between:   int,            // runtime: its place in g.between.list, plus one (between.odin). 0 = nothing moves it during the steps
	entered:   int,            // runtime: the step in which it entered the game
	vel3:      Vec3,           // Walker3D velocity (y is managed while airborne). Bodies: speed to start with (2D ones use `velocity`)
	spin0:     Vec3,           // bodies: spin to start with, degrees per second (2D ones use z)

	// Joint2D (joint2d.odin)
	joint:     Joint_Cfg,
	joint_told: bool,          // runtime: it was already told what is wrong with a / b, or nothing was
	joint_broken: bool,        // runtime: snapped by more than joint.break_force

	// Particles2D, Particles3D (particles.odin). They also use `playing`, `texture`, `hframes`, `vframes`, `color`, `glow` and `gravity`
	spray:     Spray,
	cloud:     ^Cloud,         // runtime: the ones that are out

	// 2D shape (shapes2d.odin): Shape2D, Zone2D and the body of a ColorRect / Sprite2D; `size` and `color` are shared
	outline:     Outline2D,
	points:      [dynamic]Vec2, // polygon corners, in the user's axes
	outline_rev: int,           // goes up when they change
	cut:         ^Cut,          // runtime: the polygon in triangles, to draw it (shapes2d.odin)
	outline_err: bool,          // runtime: already warned about a bad outline
}

is_2d :: proc(n: ^Node) -> bool { return n.kind in KINDS_2D }
is_3d :: proc(n: ^Node) -> bool { return n.kind in KINDS_3D }

// All the nodes there can be, in the tree or not. The next one is not made: that is some 250 MB already, and a fifth of a second for each frame.
MAX_NODES :: 100_000
TOO_MANY_NODES :: "there are 100000 nodes already. Are the ones that are over freed with queue_free()?"
nodes_full :: proc() -> bool { return ks.gc_tracked_count() >= MAX_NODES }

node_new :: proc(kind: Node_Kind, name := "") -> ^Node {
	n := new(Node)
	node_init_defaults(n, kind)
	n.name = strings.clone(name == "" ? NODE_KIND_NAMES[kind] : name)
	n.action = strings.clone(n.action) // it was a literal
	ks.gc_track_native(&n.native, node_finalize, size_of(Node) + 200) // only heap nodes: node_init_defaults also runs on stack temporaries
	return n
}

node_init_defaults :: proc(n: ^Node, kind: Node_Kind) {
	n.kind = kind
	n.scale = {1, 1}
	n.visible = true
	n.color = {1, 1, 1, 1}
	n.zoom = 1
	n.centered = true
	n.font_size, n.edge_color = 16, {0, 0, 0, 1}
	if kind == .Shape2D || kind == .Zone2D { n.size = {32, 32} }
	if kind in KINDS_SPRITE { n.color2 = {1, 1, 1, 0} } // white, but none of it: on its way to another one it never gets dark
	if kind == .TouchButton || kind == .Joystick { n.enabled = true }
	if kind == .TouchButton { n.size, n.color2 = {48, 48}, {1, 1, 1, 1} }
	if kind == .Menu { n.columns, n.gap, n.color = 1, 12, {1, 0.69, 0.25, 1} }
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
	case .Particles2D, .Particles3D:
		n.playing = true
		n.spray = {rate = 30, life = 1, spread = 30, grow = 1}
		n.spray.colors = {of = {0 = {1, 1, 1, 1}, 1 = {1, 1, 1, 0}}, count = 2}
		if kind == .Particles2D { n.spray.direction, n.spray.speed, n.spray.size = {0, -1, 0}, 100, 16 } else { n.spray.direction, n.spray.speed, n.spray.size = {0, 1, 0}, 2, 0.2 }
	}
	n.native = ks.Native{class_name = NODE_KIND_NAMES[kind], data = n, vt = &node_vtable}
}

// A node of that kind as it is before anybody changes it. Only to be read.
default_node :: proc(kind: Node_Kind) -> ^Node {
	@(static) all: [Node_Kind]^Node
	if all[kind] == nil {
		all[kind] = new(Node, runtime.default_allocator()) // for as long as the program runs, whoever asked first
		node_init_defaults(all[kind], kind)
	}
	return all[kind]
}

// GC finalizer: the node is unreachable (no tree, no script value). Releases only its own memory.
node_finalize :: proc(self: ^ks.Native) {
	n := cast(^Node)self.data
	for s in ([]string{n.name, n.text, n.font_path, n.script_path, n.animations, n.animation, n.solid_tiles, n.action, n.bone, n.model_path, n.joint.a, n.joint.b}) { delete(s) }
	for k, v in n.script_vars { delete(k); delete(v) }
	for line in n.lost { delete(line) }
	pose_free(n)
	cloud_free(n)
	for v in n.morph_values { delete(v.name) }
	delete(n.lost)
	delete(n.morph_values)
	delete(n.script_vars)
	delete(n.children)
	delete(n.near)
	delete(n.within)
	tiles_clear(&n.tiles)
	delete(n.solid_ids)
	delete(n.points)
	label_free(n)
	cut_free(n)
	free(n)
}

// ---------------- the tree ----------------
//
// Scripts run while the tree changes (`_ready`, `_exit_tree`, a signal in the middle of a step) and can change it again: add,
// take out or free any node. That is why everything here goes over a copy of the list of children and looks at each one
// again before touching it.

MAX_LEVELS :: 512 // nodes inside nodes

// Something entered, left, moved, or is not what it was: the lists made from the tree are old. No two trees have the same number.
tree_changed :: proc() {
	@(static) last: int
	if g != nil { last += 1; g.tree_rev = last }
}

// There is something solid that was not there. The physics has to know it before anybody asks what is around or on the way; the ones
// that leave can wait until the next step: they are not told to anybody (node_gone).
solid_came :: proc() { if g != nil { g.solid_rev = g.tree_rev } }

@(private = "file")
node_solid :: proc(n: ^Node) -> bool { return n.body != .None || n.kind == .Walker2D || n.kind == .Walker3D || (n.kind == .TileMap && len(n.solid_ids) > 0) }

// Was it freed, or something above it? They are still in the tree until the frame ends.
node_gone :: proc "contextless" (n: ^Node) -> bool {
	for p := n; p != nil; p = p.parent { if p.freed { return true } }
	return false
}

@(private = "file")
children_now :: proc(n: ^Node) -> []^Node { return slice.clone(n.children[:], context.temp_allocator) }

// Is `n` that node, or somewhere inside it?
node_is_inside :: proc(n, outer: ^Node) -> bool {
	for p := n; p != nil; p = p.parent { if p == outer { return true } }
	return false
}

// Levels of nodes from `n` down, itself included. It never needs to look further than the limit.
@(private = "file")
levels_below :: proc(n: ^Node, most: int) -> int {
	deepest := 0
	if most > 0 { for c in n.children { deepest = max(deepest, levels_below(c, most - 1)) } }
	return deepest + 1
}

// Puts `child` inside `parent`, after its other children; if it was already there it becomes the last one. It leaves the
// place where it was. It gives "", or why it cannot be. Names may repeat: get_node("X") finds the first one.
node_add_child :: proc(parent, child: ^Node) -> (problem: string) {
	cannot :: proc(parent, child: ^Node) -> string {
		switch {
		case child.freed:                    return fmt.tprintf("'%s' was already freed", child.name)
		case parent.freed:                   return fmt.tprintf("'%s' was already freed", parent.name)
		case g != nil && child == g.root:    return "the root of the game cannot be inside another node"
		case child == parent:                return fmt.tprintf("'%s' cannot be inside itself", child.name)
		case node_is_inside(parent, child):  return fmt.tprintf("'%s' is inside '%s'", parent.name, child.name)
		}
		return ""
	}
	if problem = cannot(parent, child); problem != "" { return }
	depth := 0
	for p := parent; p != nil; p = p.parent { depth += 1 }
	if child.levels == 0 || depth + child.levels > MAX_LEVELS { child.levels = levels_below(child, MAX_LEVELS) }
	if depth + child.levels > MAX_LEVELS { return fmt.tprintf("there would be more than %d nodes one inside another", MAX_LEVELS) }
	if endless(parent, child) { return fmt.tprintf("%s is put inside itself again and again, and that has no end. To begin a scene again: Game.change_scene(\"%s\")", child.scene_path, child.scene_path) }

	if child.parent == parent {
		if i, found := slice.linear_search(parent.children[:], child); found { ordered_remove(&parent.children, i); append(&parent.children, child) }
		tree_changed()
		return
	}
	if child.parent != nil {
		node_remove_child(child.parent, child)
		if problem = cannot(parent, child); problem != "" || child.parent != nil { return } // its `_exit_tree` did something else
	}
	child.parent = parent
	append(&parent.children, child)
	for p, levels := parent, child.levels + 1; p != nil && p.levels < levels; p, levels = p.parent, levels + 1 { p.levels = levels }
	tree_changed()
	if parent.in_tree { node_enter_tree(child) }
	return
}

// A scene can be inside itself: a tree whose branches are trees. But one that adds itself in each frame does it twice in the next one, and
// then four times, and in a quarter of a second there are more nodes than anybody can play with.
@(private = "file")
endless :: proc(parent, child: ^Node) -> bool {
	MOST :: 64 // one inside another
	if child.scene_path == "" { return false }
	times := 0
	for p := parent; p != nil; p = p.parent { if p.scene_path == child.scene_path { times += 1 } }
	return times > MOST || (times > 0 && g != nil && g.placed >= MANY_NODES)
}

node_remove_child :: proc(parent, child: ^Node) {
	if child.parent != parent { return }
	if i, found := slice.linear_search(parent.children[:], child); found { ordered_remove(&parent.children, i) }
	child.parent = nil
	if !child.freed { tree_changed() } // of a freed one it is known since then, and no list has it
	node_exit_tree(child)
}

node_enter_tree :: proc(n: ^Node) {
	if n.in_tree || n.freed { return }
	n.in_tree = true
	n.entered = g.between.step
	if node_solid(n) { solid_came() }
	g.placed += 1
	if g.placed == MANY_NODES && len(g.interp.frames) > 0 { warn("there are already %d nodes in the game. Free the ones that are over with queue_free(); and for a big map, a TileMap is a single node", MANY_NODES) }
	for c in children_now(n) { if c.parent == n { node_enter_tree(c) } }
	// `_ready` comes once in a lifetime, and after the ones of its children
	if !n.in_tree || n.ready { return }
	n.ready = true
	if n.native.instance == nil { return }
	ks.run_ready_vars(&g.interp, n.native.instance) // @ready var x = $Child
	ks.call_method(&g.interp, n.native.instance, "_ready")
}

MANY_NODES :: 10_000

node_exit_tree :: proc(n: ^Node) {
	if !n.in_tree { return }
	n.in_tree = false
	g.placed -= 1
	for c in children_now(n) { if c.parent == n { node_exit_tree(c) } }
	node_let_go(n)
	if n.native.instance != nil { ks.call_method(&g.interp, n.native.instance, "_exit_tree") }
}

// It is not anywhere any more: nothing touches it, and it has no body.
@(private = "file")
node_let_go :: proc(n: ^Node) {
	between_forget(n)
	touch_leave(n)
	physics2d_leave(n)
	physics3d_leave(n)
}

// From now on nobody sees it; at the end of the frame it goes away, with everything inside.
node_queue_free :: proc(n: ^Node) {
	if n.freed || n == g.root { return }
	n.freed = true
	tree_changed()
	append(&g.doomed, n)
}

flush_freed :: proc() {
	for i := 0; i < len(g.doomed); i += 1 { node_destroy(g.doomed[i]) } // `_exit_tree` may add more
	clear(&g.doomed)
}

// Takes a node out of the tree and undoes it, with everything inside. Its memory stays while some script can still reach it,
// and there it is like null: `freed` for the engine, `native.dead` for KScript. Then the GC calls node_finalize.
node_destroy :: proc(n: ^Node) {
	if n.native.dead { return }
	if !n.freed { n.freed = true; tree_changed() }
	if n.parent != nil { node_remove_child(n.parent, n) } else { node_exit_tree(n) }
	node_let_go(n)
	n.native.dead = true
	n.native.instance = nil // the GC takes it: whoever still has the node must not have a pointer to nothing
	inside := n.children
	n.children = nil
	for c in inside { c.parent, c.freed = nil, true; node_destroy(c) }
	delete(inside)
	pose_free(n)
	cloud_free(n)
}

// ---------------- names and paths ----------------

// Gives "", or why it cannot be called like that.
node_rename :: proc(n: ^Node, name: string) -> string {
	s := strings.trim_space(name)
	if s == "" { return "cannot be empty" }
	if s == "." || s == ".." { return fmt.tprintf("cannot be \"%s\": it already means something in a path", s) }
	for c in transmute([]u8)s {
		if c == '/' { return fmt.tprintf("cannot be \"%s\": '/' separates the names of a path", s) }
		if c < 32 { return "must be a single line of text" }
	}
	set_text(&n.name, s)
	tree_changed() // the paths that somebody follows may lead somewhere else
	return ""
}

// Gives `child` a name that no other child of `parent` has (Sprite2D, Sprite2D2, ...). The editor does it with new nodes.
node_unique_name :: proc(parent, child: ^Node) {
	taken :: proc(parent, child: ^Node, name: string) -> bool {
		for c in parent.children { if c != child && c.name == name { return true } }
		return false
	}
	if !taken(parent, child, child.name) { return }
	word, next := strings.trim_right(child.name, "0123456789"), 2 // after "Coin7" comes "Coin8"
	if number, ok := strconv.parse_int(child.name[len(word):], 10); ok && word != "" && number < 1 << 40 { next = number + 1 } else { word = child.name }
	name := fmt.tprintf("%s%d", word, next)
	for ; taken(parent, child, name); next += 1 { name = fmt.tprintf("%s%d", word, next) }
	set_text(&child.name, name)
}

node_find_child :: proc(parent: ^Node, name: string) -> ^Node {
	for c in parent.children { if !c.freed && c.name == name { return c } }
	return node_find_repeated(parent, name)
}

// "Child/Grandchild", "../Sibling", "." from a node; "/Main" from the root of the game. nil = there is nothing there.
node_get :: proc(from: ^Node, path: string) -> ^Node {
	cur := strings.has_prefix(path, "/") ? g.root : from
	rest := path
	for part in strings.split_iterator(&rest, "/") {
		switch part {
		case "", ".":
		case "..": cur = cur.parent
		case:      cur = node_find_child(cur, part)
		}
		if cur == nil { return nil }
	}
	return cur
}

// How `from` would write the path to a node inside it.
node_path :: proc(from, n: ^Node) -> string {
	parts := make([dynamic]string, context.temp_allocator)
	for p := n; p != nil && p != from; p = p.parent { append(&parts, p.name) }
	slice.reverse(parts[:])
	return strings.join(parts[:], "/", context.temp_allocator)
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
	if y_up() { return transform_from(local_flip(n.position, held_flat(n)), -n.rotation * DEG, n.scale) }
	return transform_from(n.position, n.rotation * DEG, n.scale)
}

node_global_transform :: proc(n: ^Node) -> Transform2D {
	t := node_local_transform(n)
	if held_flat(n) { t = transform_mul(node_global_transform(n.parent), t) }
	return t
}

// Is its place measured from its parent? With `overlay` it is measured from the corner of the screen, whatever it is in.
held_flat :: proc(n: ^Node) -> bool { return n.parent != nil && is_2d(n.parent) && !n.overlay }
