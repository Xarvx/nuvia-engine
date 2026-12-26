package editor

import "core:strings"

// Short reference for the hover cards of the script editor. One entry per line:
//   name | signature | description | example      ("\n" in the example = line break)
// `name` is "Receiver.method", "Type.property" or a bare builtin / keyword. User functions get theirs from the
// `##` comment lines above them (see user_doc_for).

Doc_Entry :: struct { name, sig, desc, example: string }

DOC_TABLE :: `
print|print(value, ...)|Writes the values to the console (Output tab / logcat on Android).|print("hp = ", hp)
str|str(value) -> String|Converts any value to text.|var s = str(42)   # "42"
int|int(value) -> int|Converts to an integer: floats lose their decimals, texts are read (null when the text is not a number).|var n = int(3.9)   # 3\nif int(text) == null: print("not a number")
float|float(value) -> float|Converts to a float. Use it for decimal division: int / int is integer division.|var r = float(a) / b
bool|bool(value) -> bool|Truthiness of a value.|if bool(items): print("not empty")
typeof|typeof(value) -> String|Name of the value's type.|print(typeof(1.5))   # float
len|len(x) -> int|Elements of an Array or Dict, or characters of a String.|print(len(items), len("niño"))   # 4 characters
range|range(n) / range(from, to) / range(from, to, step)|The numbers from 0 (or from) up to, but not including, the last one. In a for loop it makes no list: it just counts.|for i in range(3): print(i)   # 0 1 2\nfor i in range(10, 0, -2): print(i)
sqrt|sqrt(x) -> float|Square root.|var d = sqrt(dx * dx + dy * dy)
sin|sin(radians) -> float|Sine. For an angle in degrees: sin(deg_to_rad(a)).|y = base + sin(t * 2.0) * 10.0
cos|cos(radians) -> float|Cosine.|x = cos(angle) * radius
tan|tan(radians) -> float|Tangent.|var slope = tan(angle)
asin|asin(x) -> float|The angle (radians) whose sine is x.|var a = rad_to_deg(asin(0.5))   # 30
acos|acos(x) -> float|The angle (radians) whose cosine is x.|var a = rad_to_deg(acos(dir.dot(forward)))
atan|atan(x) -> float|The angle (radians) whose tangent is x. For the angle of a direction use dir.angle(), in degrees.|var a = atan(slope)
atan2|atan2(y, x) -> float|Angle in radians of the vector (x, y). For a node's rotation use dir.angle(), in degrees.|var a = atan2(dir.y, dir.x)
floor|floor(x) -> float|Rounds down.|var cell = floor(pos.x / 16.0)
ceil|ceil(x) -> float|Rounds up.|var pages = ceil(count / 10.0)
round|round(x) -> float|Rounds to the nearest integer.|var px = round(x)
pow|pow(base, exponent) -> float|Power.|var area = pow(r, 2)
exp|exp(x) -> float|e raised to x. exp(-k * delta) is how much is left of something that fades.|speed *= exp(-3.0 * delta)
log|log(x) -> float|Natural logarithm of a number greater than 0.|var level = int(log(xp) / log(2))
deg_to_rad|deg_to_rad(degrees) -> float|Degrees to radians: node angles are degrees, but sin, cos and tan take radians.|var x = cos(deg_to_rad(rotation)) * 100
rad_to_deg|rad_to_deg(radians) -> float|Radians to degrees.|print(rad_to_deg(PI))   # 180
abs|abs(x)|Absolute value (int or float).|var dist = abs(a - b)
sign|sign(x)|-1, 0 or 1 according to the sign (int for an int, float for a float).|dir = sign(target.x - position.x)
min|min(a, b, ...) / min(list)|The smallest of several values, or of a list.|hp = min(hp + 1, max_hp)\nvar worst = min(scores)
max|max(a, b, ...) / max(list)|The largest of several values, or of a list.|hp = max(hp - dmg, 0)\nvar best = max(scores)
clamp|clamp(x, lo, hi)|Limits x to the range [lo, hi].|speed = clamp(speed, 0, 300)
lerp|lerp(a, b, t)|A point between a and b: t = 0 is a, 1 is b, 0.5 halfway. Works with numbers, Vec2, Vec3 and colors (lists).|position = lerp(position, target, 0.1)\ncolor = lerp([1, 1, 1, 1], [1, 0, 0, 1], heat)
toward|toward(x, goal, step)|x a step closer to goal, without going past it. Works with numbers, Vec2 and Vec3.|velocity.x = toward(velocity.x, 0, 900 * delta)\nposition = toward(position, target, speed * delta)
snap|snap(x, step)|The multiple of step that is nearest to x. Works with numbers, Vec2 and Vec3.|position = snap(position, 16)\nprint(snap(3.14159, 0.01))   # 3.14
wrap|wrap(x, from, to)|Keeps x between from and to going round: past one end, it comes in by the other.|angle = wrap(angle + 5, 0, 360)\nposition.x = wrap(position.x, 0, Game.screen_size.x)
remap|remap(x, from1, to1, from2, to2) -> float|Takes x from one range to another.|bar.size.x = remap(hp, 0, 100, 0, 240)
randf|randf() -> float|Random float in [0, 1).|if randf() < 0.25: spawn()
randi|randi() -> int|Random integer from 0 to 4294967295. For a range use randi_range.|var pick = randi() % 4
randf_range|randf_range(lo, hi) -> float|Random float between lo and hi.|var wait = randf_range(0.5, 2.0)
randi_range|randi_range(lo, hi) -> int|Random integer between lo and hi (inclusive).|var dice = randi_range(1, 6)
seed|seed(number)|Starts the random numbers from a known point: with the same seed, the same ones come out.|seed(1234)\nvar map = make_map()
layer|layer / mask|Bodies, walkers and zones: layer = what I am, mask = what I collide with (32 layers; int bitmask, a list of layer numbers, or names given in Project settings > Physics). Two bodies collide when each mask holds the other's layer.|enemy.layer = [3]\nenemy.mask = [1, 2]
Joint2D|Joint2D|Ties two Physics2D bodies: type pin (hinge), spring, rope, slider, weld or wheel. Its position is the anchor; a = body that moves, b = what it hangs from (empty = world), both paths relative to the joint. Props: limit, motor_speed, motor_force, length, hertz, damping, collide, break_force (0 = never breaks); read angle, offset, stretch, force, active, broken. Signal snapped.|var j = Joint2D.new()\nj.type = "rope"\nj.position = Vec2(260, 40)\nj.a = "../Ball"\nadd_child(j)
Shape2D|Shape2D|A flat shape with a color: shape "box", "circle" (both from size) or "polygon" (points, a list of Vec2; dents are fine, crossing lines are not). Set body = "static", "dynamic" or "kinematic" (+ mass, friction, bounce, velocity) to make it a physics body, like Mesh3D.|var s = Shape2D.new()\ns.shape = "polygon"\ns.points = [Vec2(0, 0), Vec2(80, 40), Vec2(0, 40)]\ns.body = "static"
Walker2D|Walker2D|2D character (capsule, origin at the feet). Set velocity.x to walk; gravity and floors are handled for you (gravity = 0 for games seen from above). Properties: velocity, on_floor, on_wall, on_ceiling, radius, height, gravity, max_slope; method jump(speed). Same as Walker3D.|hero.velocity.x = Input.get_axis("ui_left", "ui_right") * 220\nif Input.is_action_just_pressed("ui_accept"): hero.jump(520)
Zone2D|Zone2D|Invisible 2D shape (shape + size, or points). Signals body_entered / body_exited and overlapping() list the dynamic or kinematic bodies and Walker2Ds inside; mask picks the layers it sees.|get_node("Coin").body_entered.connect(self.on_coin)
Joint3D|Joint3D|Ties two Mesh3D bodies, with the same properties as Joint2D: type pin (hinge around its y axis, like a door), ball, spring, rope, slider (along its x axis) or weld. limit and motor_speed of a pin are degrees; force is in newtons.|var j = Joint3D.new()\nj.type = "pin"\nj.position = Vec3(-0.5, 1, 0)\nj.a = "../Door"\nj.limit = Vec2(-90, 90)\nadd_child(j)
snapped|snapped()|Signal of a Joint2D / Joint3D: it was pulled harder than its break_force and let go. joint.broken = false puts it back.|rope.snapped.connect(self.on_snap)
Zone3D|Zone3D|Invisible 3D volume (shape + size). Signals body_entered / body_exited and overlapping() list the dynamic or kinematic bodies and Walker3Ds inside (approximate: bounding sphere); mask picks the layers it sees.|get_node("Goal").body_entered.connect(self.reached)
touched|touched(other)|Signal of a body or walker (Mesh3D, Walker3D, Shape2D, Walker2D, ColorRect, Sprite2D): it started touching another body. Its pair is untouched(other).|crate.touched.connect(self.on_touch)
overlapping|overlapping() -> Array|Zone2D / Zone3D: the bodies inside the zone right now.|for b in get_node("Pad").overlapping():\n    print(b.name)
Physics2D|Physics2D|Global for 2D physics (Box2D). gravity (Vec2, pixels/s2), available, raycast(from, to, mask) -> null or {position, normal, distance, node}. Give a ColorRect / Sprite2D body = "static", "dynamic" or "kinematic" to make it solid.|var hit = Physics2D.raycast(a, b)\nif hit != null:\n    print(hit.node.name)
lock_rotation|lock_rotation|Dynamic body: never rotates (good for upright characters).|body.lock_rotation = true
Walker3D|Walker3D|3D character (capsule, origin at the feet). Set velocity x/z to walk; gravity and floors are handled for you. Properties: velocity, on_floor, on_wall, on_ceiling, radius, height, gravity, max_slope. Method jump(speed).|hero.velocity = Vec3(dir.x * 5, hero.velocity.y, dir.y * 5)\nif hero.on_floor:\n    hero.jump(8)
Physics3D|Physics3D|Global for 3D physics. gravity (Vec3), available, raycast(from, to, mask) -> null or {position, normal, distance, node}. Give a Mesh3D body = "static", "dynamic" or "kinematic" to make it solid.|var hit = Physics3D.raycast(a, b)\nif hit != null:\n    hit.node.push(Vec3(0, 5, 0))
push|push(impulse)|Kicks a dynamic body (Mesh3D in 3D, ColorRect/Sprite2D in 2D) with an instant impulse.|crate.push(Vec3(0, 6, 0))
jump|jump(speed)|Walker2D / Walker3D: jumps if standing on something; returns whether it did. The speed is positive: up.|if Input.is_action_just_pressed("ui_accept"):\n    hero.jump(520)      # 3D: hero.jump(8)
Vec3|Vec3(x, y, z)|3D vector (same operators as Vec2). Fields x, y, z; methods length(), normalized(), limit(), dot(), cross(), distance_to(), lerp(), abs().|var v = Vec3(1, 2, 3)\nprint(v.cross(Vec3(0, 1, 0)))
Node3D|Node3D|Empty 3D node: a position, rotation (degrees) and scale that its children inherit. +Y is up, a node looks along its -Z.|var pivot = Node3D.new()
Mesh3D|Mesh3D|A solid primitive: shape "box", "sphere", "plane", "cylinder" or "cone", with size (Vec3) and color. Set body = "static", "dynamic" or "kinematic" (+ mass, friction, bounce, velocity) to make it a physics body.|var m = Mesh3D.new()\nm.shape = "sphere"\nm.color = "#f2cc8f"
model|mesh.model = file|Draws a .glb, .gltf or .obj file instead of the shape of a Mesh3D ("" = the shape again). size multiplies it. A static or kinematic body is solid triangle by triangle; a dynamic one collides like its outline, without dents.|var house = Mesh3D.new()\nhouse.model = "house.glb"\nhouse.body = "static"\nadd_child(house)
texture_repeat|mesh.texture = file|A picture on a Mesh3D (shape or model), tinted by color. texture_repeat (a number or a Vec2) says how many times it repeats. Pixels that are less than half opaque are not drawn.|crate.texture = "crate.png"\nfloor.texture = "grass.png"\nfloor.texture_repeat = 12
glow|mesh.glow = 0.8|Mesh3D: light of its own, from 0 (none) to 1 or more: a lit bulb, a star, a screen. It does not light what is around it: put a Lamp3D inside for that.|star.glow = 0.8
Camera3D|Camera3D|Looks at the scene. The first Camera3D in the tree draws the 3D layer. Properties: fov (degrees), near, far.|get_node("Camera").fov = 60
Sun3D|Sun3D|Directional light that shines along its -Z. Properties: color, energy, bands (0 = smooth, 3-5 = soft toon steps), shadow (0 = none, 1 = darkest), shadow_range (how far from the camera there are shadows).|get_node("Sun").bands = 4
Lamp3D|Lamp3D|Light that shines all around, up to its range. Properties: color, energy, range, shadow (0 = its light goes through walls; 1 = darkest). Up to 8 lamps light each mesh, and up to 4 cast shadows at a time.|var lamp = Lamp3D.new()\nlamp.position = Vec3(0, 2, 0)\nlamp.color = "#ffb060"\nlamp.range = 8\nadd_child(lamp)
shadow|shadow / shadow_range|Sun3D: how dark its shadows are (0 to 1, 0 turns them off) and how far from the camera they reach. Planes receive the shadows of the sun but do not cast them. Lamp3D has shadow too: 0 unless you say otherwise, and there planes do cast.|get_node("Sun").shadow = 0.8
Sky3D|Sky3D|Sky gradient + ambient light + fog. Properties: top, bottom, ambient, fog.|get_node("Sky").fog = 0.03
orbit|orbit(target, yaw, pitch, distance)|3D: places the node around a target point and looks at it (angles in degrees). Perfect for cameras.|get_node("Camera").orbit(Vec3(0, 1, 0), 30, 20, 10)
translate_local|translate_local(offset)|3D: moves along the node's own axes (x = right, y = up, -z = forward).|translate_local(Vec3(0, 0, -speed * delta))
forward|forward -> Vec3|3D: the direction the node is looking (global).|position += forward * 5 * delta
Vec2|Vec2(x, y)|2D vector. Fields x, y; methods length(), normalized(), limit(), dot(), cross(), distance_to(), angle(), rotated(), lerp(), abs().|var v = Vec2(3, 4)\nprint(v.length())   # 5
push_error|push_error(message)|Logs an error with the script line, the game keeps running.|push_error("missing target")
assert|assert(condition, message = "")|Logs an error when the condition is false (does not stop the game).|assert(hp >= 0, "negative hp")
PI|PI|The constant 3.14159...|var half = PI / 2
TAU|TAU|2 * PI, one full turn in radians (for sin and cos).|x = cos(TAU * t) * 50
INF|INF|Positive infinity.|var best = INF
extends|extends <Type>|First line of a script: the node type it is attached to.|extends Node2D
var|var name: Type = value|Declares a variable (member of the script when at top level, local inside a function).|var speed: float = 120.0
const|const NAME = value|Declares a constant. It cannot be reassigned.|const GRAVITY = 900.0
func|func name(args) -> Type:|Declares a function. Parameters may have a type and a default value.|func add(a: int, b = 1) -> int:\n    return a + b
@ready|@ready var name = $Child|Fills the variable when the node and its children exist (just before _ready). $Child is short for get_node("Child"); $A/B reaches deeper.|@ready var title = $Title\n@ready var box = $Pivot/Box
@export|@export var name: Type = value|Shows the variable in the inspector under "Script variables"; each node can set its own value (saved in the scene).|@export var speed: float = 40.0
signal|signal name(args)|Declares a signal. Emit it with name.emit(...), listen with name.connect(self.function), stop listening with name.disconnect(self.function).|signal died(reason)\n...\ndied.emit("fell")
connect|signal.connect(self.function)|From now on the function is called each time the signal is emitted. Without parentheses: it is the function itself, not its result. Connecting it twice is the same as once.|get_node("Coin").body_entered.connect(self.on_coin)
disconnect|signal.disconnect(self.function)|The signal stops calling that function.|died.disconnect(self.on_died)
is_connected|signal.is_connected(self.function) -> bool|Does the signal call that function?|if not died.is_connected(self.on_died): died.connect(self.on_died)
emit|signal.emit(args...)|Calls every function connected to the signal, with those arguments (a function can leave out the last ones).|signal hit(damage)\n...\nhit.emit(3)
if|if cond: ... elif ...: ... else: ...|Conditional. Indentation defines the block.|if hp <= 0:\n    die()\nelse:\n    print("alive")
while|while cond:|Repeats while the condition is true. Make sure something can end it: a script that never ends is stopped, with an error.|while t < 1.0:\n    t += 0.1
for|for x in <array / dict / string / int>:|Goes through a list, the keys of a dictionary, the characters of a text, or range(n).|for e in enemies:\n    e.queue_free()
match|match value:|Compares a value against several patterns; _ is anything else. A line can have several patterns.|match state:\n    "idle", "wait": print("zzz")\n    _: print("?")
return|return value|Leaves the function, optionally giving back a value.|return hp > 0
break|break|Leaves the innermost loop.|if found: break
continue|continue|Skips to the next loop iteration.|if x % 2 == 0: continue
pass|pass|Does nothing; placeholder for an empty block.|func _ready():\n    pass
self|self|The node this script is attached to.|self.position = Vec2(0, 0)
_ready|func _ready():|Called once when the node and all its children entered the tree (children first).|func _ready():\n    print("hello")
_process|func _process(delta):|Called every frame. delta = seconds since the last frame.|func _process(delta):\n    position.x += 100 * delta
_physics_process|func _physics_process(delta):|Called at a fixed 60 Hz. Use it to steer walkers and bodies.|func _physics_process(delta):\n    velocity.x = Input.get_axis("ui_left", "ui_right") * 220
_exit_tree|func _exit_tree():|Called when the node leaves the tree (freed or removed).|func _exit_tree():\n    print("bye")
get_node|get_node(path) -> Node|Finds a child node by path ("Player", "UI/Score").|var label = get_node("UI/Score")
get_parent|get_parent() -> Node|The parent node.|get_parent().queue_free()
get_children|get_children() -> Array|Array with the direct children.|for c in get_children(): print(c.name)
get_child_count|get_child_count() -> int|Number of direct children.|print(get_child_count())
add_child|add_child(node)|Adds a node (e.g. from Game.instantiate) as a child.|add_child(Game.instantiate("coin.nscn"))
remove_child|remove_child(node)|Detaches a child without freeing it.|remove_child(old)
queue_free|queue_free()|Removes the node at the end of the frame. After that it counts as null for whoever kept it: ask with "if node:" before using it.|queue_free()
translate|translate(offset)|Moves the node by a Vec2 (2D) or a Vec3 in world axes (3D).|translate(Vec2(10, 0))
rotate|rotate(degrees)|Turns the node by an angle (a Vec3 of degrees in 3D).|rotate(90 * delta)
look_at|look_at(point)|Rotates the node to face a point. In 3D: look_at(target, up = Vec3(0, 1, 0)) points the node's -Z at the target.|look_at(target.global_position)
is_inside_tree|is_inside_tree() -> bool|True while the node is part of the scene tree.|if is_inside_tree(): fire()
on_floor|on_floor (bool)|Walker2D / Walker3D: standing on something it can walk on (read only).|if hero.on_floor: play("idle")
on_wall|on_wall (bool)|Walker2D / Walker3D: touching a wall, or a slope steeper than max_slope (read only).|if on_wall: velocity.x = -velocity.x
on_ceiling|on_ceiling (bool)|Walker2D / Walker3D: its head touches something (read only).|if on_ceiling: print("ouch")
body_entered|signal body_entered(body)|Zone2D / Zone3D: a body came in.|body_entered.connect(self.on_enter)
body_exited|signal body_exited(body)|Zone2D / Zone3D: a body left.|body_exited.connect(self.on_exit)
set_cell|set_cell(cell, tile_id)|TileMap: puts a tile in a cell (cell is a Vec2 of whole numbers).|set_cell(Vec2(3, 2), 1)
erase_cell|erase_cell(cell)|TileMap: clears a cell.|erase_cell(Vec2(3, 2))
get_cell|get_cell(cell) -> int|TileMap: tile id of a cell (-1 = empty).|if get_cell(c) == 1: print("wall")
local_to_map|local_to_map(position) -> Vec2|TileMap: local position to cell.|var cell = local_to_map(p)
world_to_map|world_to_map(position) -> Vec2|TileMap: world position to cell.|var cell = world_to_map(mouse)
map_to_local|map_to_local(cell) -> Vec2|TileMap: centre of a cell in local coordinates.|position = map_to_local(Vec2(2, 2))
play|play(animation, blend)|AnimatedSprite2D, or a Mesh3D whose model has animations: starts one by name; does nothing if it is already playing. In 3D it changes smoothly from the one before in blend seconds (0.2 unless you say otherwise).|play("run")\nget_node("Hero").play("walk", 0.3)
play_once|play_once(animation, blend)|Mesh3D: plays an animation one time and goes back to the one before. If you call play() meanwhile, that one comes after it.|if Input.is_action_just_pressed("ui_accept"):\n    get_node("Hero").play_once("jump")
stop|stop()|AnimatedSprite2D, Mesh3D: stops the animation where it is. In 3D, animation = "" goes back to rest.|stop()
animations|mesh.animations|Mesh3D: names of the animations of its model (a list). animation is the one playing; loop, play_speed (1 = normal, negative = backwards), blend, animation_time and animation_length control it.|print(get_node("Hero").animations)
bone|node.bone|Any 3D node inside a Mesh3D: name of the bone of the model that it follows (a sword in a hand, a hat on a head). Its position is measured from the bone, with the axes of the model at rest. "" = it follows the model itself.|get_node("Hero/Sword").bone = "hand.R"
bones|mesh.bones|Mesh3D: names of the bones and moving parts of its model (a list).|print(get_node("Hero").bones)
morphs|mesh.morphs|Mesh3D: names of the shapes its model can take (shape keys in Blender, morph targets elsewhere): smile, blink... Change them with set_morph.|print(get_node("Face").morphs)
set_morph|set_morph(name, value)|Mesh3D: how much of a shape the model takes: 0 = none, 1 = all of it. It adds to what the animation does with it. To change it little by little, tween the property "morph.name".|get_node("Face").set_morph("smile", 1)\nGame.tween(get_node("Face"), "morph.smile", 1.0, 0.3)
get_morph|get_morph(name) -> float|Mesh3D: the value that set_morph gave to a shape of the model.|if get_node("Face").get_morph("smile") > 0.5: print("happy")
animation_finished|signal animation_finished|AnimatedSprite2D, Mesh3D: emitted when an animation that does not loop ends.|animation_finished.connect(self.on_anim_done)
pressed|signal pressed|TouchButton: emitted when a finger presses the button.|pressed.connect(self.on_jump)
released|signal released|TouchButton: emitted when the finger lifts.|released.connect(self.on_release)
Input.is_action_pressed|Input.is_action_pressed(action) -> bool|True while the action is held (keyboard or touch controls).|if Input.is_action_pressed("ui_right"): x += 1
Input.is_action_just_pressed|Input.is_action_just_pressed(action) -> bool|True only on the frame the action went down.|if Input.is_action_just_pressed("jump"): jump()
Input.is_action_just_released|Input.is_action_just_released(action) -> bool|True only on the frame the action was released.|if Input.is_action_just_released("fire"): stop_charging()
Input.is_key_pressed|Input.is_key_pressed(key) -> bool|True while a key is held (by name, e.g. "space").|if Input.is_key_pressed("space"): jump()
Input.is_mouse_button_pressed|Input.is_mouse_button_pressed(button) -> bool|True while the mouse button (or the first finger) is down.|if Input.is_mouse_button_pressed(0): shoot()
Input.mouse_position|Input.mouse_position -> Vec2|Pointer position in game coordinates (first finger on touch screens).|look_at(Input.mouse_position)
Input.get_axis|Input.get_axis(negative, positive) -> float|-1..1 from two actions.|var dir = Input.get_axis("ui_left", "ui_right")
Input.get_vector|Input.get_vector(left, right, up, down) -> Vec2|Direction from four actions; joystick strength is kept.|velocity = Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down") * 120
Physics2D.gravity|Physics2D.gravity -> Vec2|World gravity in pixels/s² (default (0, 980); the project default is set in Project settings).|Physics2D.gravity = Vec2(0, 500)
Physics2D.raycast|Physics2D.raycast(from, to) -> null or {position, normal, distance, node}|First solid hit on the segment, or null.|var hit = Physics2D.raycast(a, b)
Nuvia.version|Nuvia.version -> String|Engine version.|print(Nuvia.version)
Nuvia.platform|Nuvia.platform -> String|"windows", "linux", "macos", "android" or "other".|if Nuvia.platform == "windows": pass
Nuvia.project_name|Nuvia.project_name -> String|The project's name (Project settings).|print(Nuvia.project_name)
Nuvia.fps|Nuvia.fps -> float|Current frames per second.|print(Nuvia.fps)
Nuvia.is_editor|Nuvia.is_editor -> bool|True when the scene runs inside the editor (scripts do not run there).|print(Nuvia.is_editor)
Input.mouse_delta|Input.mouse_delta -> Vec2|Mouse movement since the last frame (also while the mouse is captured).|camera.rotation += Input.mouse_delta.x * 0.1
Input.mouse_mode|Input.mouse_mode = "visible"|Cursor mode: visible, hidden, confined (kept inside the window) or captured (endless movement, read it with mouse_delta).|Input.mouse_mode = "captured"
Input.touch_count|Input.touch_count -> int|Number of fingers on the screen.|if Input.touch_count >= 2: zoom_out()
Input.is_touch_down|Input.is_touch_down(finger) -> bool|True while that finger is down.|if Input.is_touch_down(1): second_finger()
Input.is_touch_just_pressed|Input.is_touch_just_pressed(finger) -> bool|True on the frame the finger touched.|if Input.is_touch_just_pressed(0): tap()
Input.is_touch_just_released|Input.is_touch_just_released(finger) -> bool|True on the frame the finger lifted.|if Input.is_touch_just_released(0): release()
Input.get_touch_position|Input.get_touch_position(finger) -> Vec2|Finger position in game coordinates.|var p = Input.get_touch_position(0)
Game.quit|Game.quit()|Closes the game.|if Input.is_action_pressed("ui_cancel"): Game.quit()
Game.change_scene|Game.change_scene(path)|Loads another scene at the end of the frame.|Game.change_scene("level2.nscn")
Game.instantiate|Game.instantiate(path) -> Node|Creates the nodes of a scene file. Add the result with add_child.|var coin = Game.instantiate("coin.nscn")\nadd_child(coin)
Game.tween|Game.tween(node, "property", target, seconds, ease = "linear") -> Tween|Takes a property to a value little by little: a number, a vector or a color. For sequences use Flux.|Game.tween(self, "position", Vec2(200, 100), 1.0, "out")
Game.time|Game.time -> float|Seconds since the game started.|print(Game.time)
Game.fps|Game.fps -> float|Current frames per second.|print(Game.fps)
Game.screen_size|Game.screen_size -> Vec2|Size of the game view in game units.|position = Game.screen_size / 2
Game.root|Game.root -> Node|The root of the scene tree.|print(Game.root.get_child_count())
Game.touch_available|Game.touch_available -> bool|True on devices with a touch screen.|joystick.visible = Game.touch_available
Game.gc_collect|Game.gc_collect()|Requests a garbage collection at the end of the frame.|Game.gc_collect()
tr|tr(key, args...)|Looks a text up in the .nlf files in the current language.|var s = tr("shop.coins", {"n": 3})
tr_n|tr_n(key, count, args...)|Same, choosing the plural form for count.|tr_n("shop.coins", 5)
Locale.language|Locale.language = "es"|Reads or changes the game language.|Locale.language = "es"
Locale.asset|Locale.asset(path) -> String|The file to use in the current language: logo.png becomes logo.es.png if it exists (textures and sounds do it by themselves).|var f = Locale.asset("intro.ogg")
Game.paused|Game.paused = true|Stops scripts, physics, animations and tweens (music goes on). Nodes with while_paused = true, and what is inside them, keep working: put it in the pause menu. Changing scene ends the pause.|Game.paused = not Game.paused
while_paused|node.while_paused = true|This node and what it holds keep working while Game.paused is true.|get_node("PauseMenu").while_paused = true
Save.set|Save.set(key, value)|Remembers a value for the next time the game is opened: numbers, texts, true/false, vectors, lists and dictionaries. It is written to disk by itself.|Save.set("best", 120)
Save.get|Save.get(key, default = null)|What was saved with that key, or the default.|var best = Save.get("best", 0)
Save.has|Save.has(key) -> bool|Is there something saved with that key?|if Save.has("level"): pass
Save.erase|Save.erase(key) -> bool|Forgets one key.|Save.erase("level")
Save.clear|Save.clear()|Forgets everything.|Save.clear()
Save.keys|Save.keys() -> Array|The saved keys.|print(Save.keys())
Save.write|Save.write() -> bool|Writes to disk right now instead of a moment later. Returns whether it worked.|Save.write()
Save.path|Save.path -> String|The file where this game saves.|print(Save.path)
Audio.play|Audio.play(path, volume = 1.0)|Plays a sound effect (.wav / .ogg).|Audio.play("jump.wav")
Audio.play_music|Audio.play_music(path, volume = 1.0, loop = true)|Plays background music.|Audio.play_music("theme.ogg")
Audio.stop_music|Audio.stop_music()|Stops the music.|Audio.stop_music()
Audio.stop_all|Audio.stop_all()|Stops every sound.|Audio.stop_all()
Audio.volume|Audio.volume -> float|Master volume, 0..1 (assignable).|Audio.volume = 0.5
Flux.new|Flux.new(autostart = true) -> Flux|Creates an animation timeline. Add steps with go / wait / call, group them with then().|var f = Flux.new()\nf.go(box, "position", Vec2(300, 100), 0.6).ease("out_back")\nf.then().go(box, "scale", Vec2(2, 2), 0.3)
go|go(node, "property", target, seconds) -> Flux|Flux: animates a float, Vec2 or color property. Steps in the same stage run in parallel.|f.go(box, "color", [1, 0, 0, 1], 0.5)
then|then() -> Flux|Flux: starts a new stage that runs after the previous one finished.|f.go(a, "position", p1, 1.0).then().go(a, "position", p2, 1.0)
wait|wait(seconds) -> Flux|Flux: pauses the timeline.|f.go(a, "scale", s, 0.3).wait(0.5).go(a, "scale", Vec2(1, 1), 0.3)
call|call(callable) -> Flux|Flux: runs a function when the timeline reaches this point.|f.call(self.on_hit)
ease|ease(name) -> Flux|Flux: easing of the last go(). linear, in, out, in_out, or one of those with a shape: sine, cubic, quart, expo, back, bounce, elastic (out_bounce, in_out_sine...).|f.go(a, "position", p, 1.0).ease("out_bounce")
delay|delay(seconds) -> Flux|Flux: delays the start of the last go().|f.go(a, "scale", s, 0.3).delay(0.2)
loop|loop(count = 0) -> Flux|Flux: repeats the timeline count times (0 = forever).|f.loop(3)
yoyo|yoyo() -> Flux|Flux: every other loop runs backwards.|f.loop(0).yoyo()
speed|speed(factor) -> Flux|Flux: playback speed multiplier.|f.speed(2.0)
pause|pause()|Flux: pauses the timeline.|f.pause()
restart|restart()|Flux: starts again from the beginning.|f.restart()
kill|kill()|Flux / Tween: stops it for good.|f.kill()
finished|signal finished|Flux / Tween: emitted when it ends.|f.finished.connect(self.on_done)
append|append(value, ...)|Array: adds elements at the end.|items.append(5)
pop_back|pop_back()|Array: removes and returns the last element.|var last = items.pop_back()
pop_front|pop_front()|Array: removes and returns the first element.|var first = items.pop_front()
size|size() -> int|Number of elements (Array, Dict) or characters (String).|print(items.size())
has|has(value)|Array: contains the value? Dict: has the key?|if items.has(3): print("found")
find|find(value, from = 0) -> int|Array / String: place of the first match, -1 if there is none.|var i = items.find("x")
insert|insert(index, value)|Array: puts a value before that place.|items.insert(0, "first")
remove_at|remove_at(index)|Array: removes the element at index (-1 = the last one) and returns it.|items.remove_at(2)
erase|erase(value) -> bool|Array: removes the first match. Dict: removes the key. Returns whether it was there.|items.erase("x")
clear|clear()|Empties an Array, Dict or TileMap.|items.clear()
is_empty|is_empty() -> bool|True when it has no elements.|if items.is_empty(): return
front|front()|Array: first element.|var f = items.front()
back|back()|Array: last element.|var l = items.back()
duplicate|duplicate()|Array / Dict: a copy. The lists inside it are still shared.|var copy = items.duplicate()
reverse|reverse()|Array: reverses it in place.|items.reverse()
sort|sort()|Array of numbers or of texts: puts it in order, from least to greatest. For the opposite, reverse() afterwards.|scores.sort()\nscores.reverse()
sort_by|sort_by("property") / sort_by(self.function)|Array: puts it in order by a property of each element, or by what a function gives for each one.|enemies.sort_by("hp")\nenemies.sort_by(self.distance)\n\nfunc distance(e):\n    return position.distance_to(e.position)
slice|slice(from, to = end) -> Array|Array: the elements from one place up to (not including) another. Negative places count from the end.|var top = scores.slice(0, 3)\nvar last = scores.slice(-2)
count|count(value) -> int|Array: how many times it is there.|if hand.count("ace") == 4: print("wow")
sum|sum()|Array: all its elements added up (0 when it is empty).|var average = float(scores.sum()) / scores.size()
shuffle|shuffle()|Array: random order.|deck.shuffle()
pick_random|pick_random()|Array: random element.|var card = deck.pick_random()
join|join(separator) -> String|Array: joins the elements into a string.|print(names.join(", "))
keys|keys() -> Array|Dict: array with the keys.|for k in scores.keys(): print(k)
values|values() -> Array|Dict: array with the values.|var total = 0\nfor v in scores.values(): total += v
get|get(key, default = null)|Dict: value of a key or the default.|var hp = stats.get("hp", 10)
to_upper|to_upper() -> String|String: upper case.|print("abc".to_upper())
to_lower|to_lower() -> String|String: lower case.|print("ABC".to_lower())
strip|strip() -> String|String: removes spaces at both ends.|var s = input.strip()
begins_with|begins_with(text) -> bool|String: starts with text?|if name.begins_with("enemy_"): hit()
ends_with|ends_with(text) -> bool|String: ends with text?|if file.ends_with(".png"): load()
contains|contains(text) -> bool|String: contains text?|if line.contains("error"): flag()
replace|replace(from, to) -> String|String: replaces every occurrence.|var s = path.replace("\\", "/")
to_int|to_int() -> int|String: parses an integer.|var n = "42".to_int()
to_float|to_float() -> float|String: parses a float.|var f = "1.5".to_float()
split|split(separator) -> Array|String: splits into an Array. Without arguments, by spaces.|var parts = "a,b,c".split(",")
substr|substr(from, how_many) -> String|String: part of it. Without how_many, up to the end; a negative from counts from the end.|var head = name.substr(0, 3)
length|length() -> float|Vec2, Vec3: how long it is. String: number of characters.|var d = (b - a).length()
normalized|normalized() -> Vec2|Vec2, Vec3: same direction with length 1.|var dir = (target - position).normalized()
limit|limit(most) -> Vec2|Vec2, Vec3: the same, but never longer than that.|velocity = (velocity + push).limit(300)
dot|dot(other) -> float|Vec2, Vec3: how much two directions agree: 1 the same, 0 at right angles, -1 opposite (when both have length 1).|var facing = dir.dot(forward)
cross|cross(other)|Vec3: a direction at right angles to both. Vec2: a number, positive when other is to one side and negative to the other.|var side = forward.cross(Vec3(0, 1, 0))
distance_to|distance_to(other) -> float|Vec2, Vec3: distance to another point.|if position.distance_to(target) < 4: arrive()
angle|angle() -> float|Vec2: angle of the vector in degrees.|rotation = dir.angle()
rotated|rotated(degrees) -> Vec2|Vec2: the vector turned by an angle.|var side = dir.rotated(90)
position|position (Vec2)|Local position of a 2D node.|position += Vec2(10, 0)
global_position|global_position (Vec2)|Position in world coordinates.|print(global_position)
rotation|rotation (degrees)|Rotation of a node: a float in 2D, a Vec3 in 3D.|rotation += 90 * delta
spin|spin (degrees per second)|How fast a dynamic body turns: a float in 2D, a Vec3 (around each world axis) in 3D.|wheel.spin = 360
scale|scale (Vec2)|Scale of a 2D node.|scale = Vec2(2, 2)
visible|visible (bool)|Hides / shows the node and its children.|visible = false
modulate|modulate (color [r, g, b, a])|Tint color of a visual node.|modulate = [1, 0.5, 0.5, 1]
z_index|z_index (int)|Draw order: higher values are drawn on top.|z_index = 10
velocity|velocity (Vec2 / Vec3)|Walker2D / Walker3D: where it walks (gravity is added for you). Dynamic bodies: their current speed.|velocity.x = 200
text|text (String)|Label / TouchButton text.|get_node("Score").text = "Score: " + str(score)
`

@(private = "file") doc_entries: [dynamic]Doc_Entry
@(private = "file") doc_ready: bool

doc_load :: proc() {
	if doc_ready { return }
	doc_ready = true
	for line in strings.split_lines(DOC_TABLE, context.allocator) {
		if line == "" { continue }
		parts := strings.split_n(line, "|", 4, context.allocator)
		if len(parts) != 4 { continue }
		ex, _ := strings.replace_all(parts[3], "\\n", "\n", context.allocator)
		append(&doc_entries, Doc_Entry{parts[0], parts[1], parts[2], ex})
	}
}

// Documentation for `word`; `receiver` is the identifier before a '.' (may be empty).
doc_lookup :: proc(word, receiver: string) -> (Doc_Entry, bool) {
	doc_load()
	if receiver != "" {
		full := strings.concatenate({receiver, ".", word}, context.temp_allocator)
		for e in doc_entries { if e.name == full { return e, true } }
	}
	for e in doc_entries { if e.name == word { return e, true } }
	return {}, false
}

doc_known_name :: proc(word: string) -> bool {
	doc_load()
	for e in doc_entries {
		if e.name == word { return true }
		if i := strings.index_byte(e.name, '.'); i >= 0 && e.name[i + 1:] == word { return true }
	}
	return false
}

doc_all :: proc() -> []Doc_Entry {
	doc_load()
	return doc_entries[:]
}
