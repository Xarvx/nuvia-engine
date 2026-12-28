package editor

import "core:strings"

// Short reference for the hover cards of the script editor. One entry per line:
//   name | signature | description | example      ("\n" in the example = line break)
// `name` is "Receiver.method", a property or method of a node or a value, a builtin or a keyword; several with a comma
// between them share the card. A test (tests/docs_test.odin) makes sure that nothing is left without one. User functions get theirs from the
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
range|range(n) / range(from, to) / range(from, to, step)|The numbers from 0 (or from) up to, but not including, the last one. In a for loop it makes no list: it just counts. Lamp3D: how far its light reaches.|for i in range(3): print(i)   # 0 1 2\nfor i in range(10, 0, -2): print(i)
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
layer,mask|layer / mask|Bodies, walkers and zones: layer = what I am, mask = what I collide with (32 layers; int bitmask, a list of layer numbers, or names given in Project settings > Physics). Two bodies collide when each mask holds the other's layer.|enemy.layer = [3]\nenemy.mask = [1, 2]
body|body = "dynamic"|What the physics does with a Shape2D, a ColorRect, a sprite or a Mesh3D: "none", "static" (floors, walls), "dynamic" (it falls, and things push it) or "kinematic" (a script moves it, and it pushes the rest).|crate.body = "dynamic"
shape|shape = "circle"|The outline of a body or a zone. 2D: "box", "circle" and, in Shape2D and Zone2D, "polygon" (see points). Mesh3D, Zone3D: "box", "sphere", "plane", "cylinder" or "cone".|ball.shape = "circle"
points|points = [Vec2, Vec2, Vec2...]|Shape2D, Zone2D with shape = "polygon": its corners, going around, measured from its position.|rock.points = [Vec2(-20, 10), Vec2(0, -18), Vec2(24, 10)]\nrock.points[1].y = -30
mass|mass (float)|How heavy a dynamic body is (1 unless you say otherwise).|crate.mass = 5
friction|friction (float)|How much a body holds on to what it touches: 0 is ice, 0.5 is normal.|ice.friction = 0
bounce|bounce (0 to 1)|How much of its speed a body keeps when it bounces: 0 none, 1 all of it.|ball.bounce = 0.8
gravity_scale|gravity_scale (float)|How much gravity pulls a dynamic body: 1 is normal, with 0 it floats, and with less it goes up.|balloon.gravity_scale = -0.2
Joint2D|Joint2D|Ties two Physics2D bodies: type pin (hinge), spring, rope, slider, weld or wheel. Its position is the anchor; a = body that moves, b = what it hangs from (empty = world), both paths relative to the joint. Props: limit, motor_speed, motor_force, length, hertz, damping, collide, break_force (0 = never breaks); read angle, offset, stretch, force, active, broken. Signal snapped.|var j = Joint2D.new()\nj.type = "rope"\nj.position = Vec2(260, 40)\nj.a = "../Ball"\nadd_child(j)
Shape2D|Shape2D|A flat shape with a color: shape "box", "circle" (both from size) or "polygon" (points, a list of Vec2; dents are fine, crossing lines are not). Set body = "static", "dynamic" or "kinematic" (+ mass, friction, bounce, velocity) to make it a physics body, like Mesh3D.|var s = Shape2D.new()\ns.shape = "polygon"\ns.points = [Vec2(0, 0), Vec2(80, 40), Vec2(0, 40)]\ns.body = "static"
Walker2D|Walker2D|2D character (capsule, origin at the feet). Set velocity.x to walk; gravity and floors are handled for you (gravity = 0 for games seen from above). Properties: velocity, on_floor, on_wall, on_ceiling, radius, height, gravity, max_slope; method jump(speed). Same as Walker3D.|hero.velocity.x = Input.get_axis("ui_left", "ui_right") * 220\nif Input.is_action_just_pressed("ui_accept"): hero.jump(520)
Zone2D|Zone2D|Invisible 2D shape (shape + size, or points). Signals body_entered / body_exited and overlapping() list the dynamic or kinematic bodies and Walker2Ds inside; mask picks the layers it sees.|get_node("Coin").body_entered.connect(self.on_coin)
Joint3D|Joint3D|Ties two Mesh3D bodies, with the same properties as Joint2D: type pin (hinge around its y axis, like a door), ball, spring, rope, slider (along its x axis) or weld. limit and motor_speed of a pin are degrees; force is in newtons.|var j = Joint3D.new()\nj.type = "pin"\nj.position = Vec3(-0.5, 1, 0)\nj.a = "../Door"\nj.limit = Vec2(-90, 90)\nadd_child(j)
snapped|snapped()|Signal of a Joint2D / Joint3D: it was pulled harder than its break_force and let go. joint.broken = false puts it back.|rope.snapped.connect(self.on_snap)
Zone3D|Zone3D|Invisible 3D volume (shape + size). Signals body_entered / body_exited and overlapping() list the dynamic or kinematic bodies and Walker3Ds inside; mask picks the layers it sees.|get_node("Goal").body_entered.connect(self.reached)
touched,untouched|touched(other)|Signal of a body or walker (Mesh3D, Walker3D, Shape2D, Walker2D, ColorRect, Sprite2D): it started touching another body. Its pair is untouched(other).|crate.touched.connect(self.on_touch)
type|type = "pin"|Joint2D, Joint3D: how it ties its two bodies: "pin", "spring", "rope", "slider", "weld", "wheel" (2D) or "ball" (3D).|joint.type = "rope"
a,b|a / b|Joint2D, Joint3D: the bodies it ties, as paths from the joint. a is the one that moves; without b, it hangs from the world.|joint.a = "../Door"
collide|collide (bool)|Joint2D, Joint3D: whether its two bodies collide with each other (false unless you say otherwise).|joint.collide = true
motor_speed,motor_force|motor_speed / motor_force|Joints pin, slider and wheel: how fast they move by themselves (degrees or distance per second) and with how much force (0 = as much as they need: a hundred times what the two bodies weigh). They stop at their limit.|lift.motor_speed = 80
hertz,damping|hertz / damping|Joints spring, wheel and weld: how stiff they are, and how soon they stop shaking.|spring.hertz = 2
break_force,broken|break_force / broken|Joint2D, Joint3D: the force that breaks it (0 = nothing does), and whether it is broken; broken = false puts it back together. The signal snapped tells when.|rope.break_force = 3000
active,force,offset,stretch|active, force, offset, stretch|Joint2D, Joint3D: whether it ties its bodies right now, how hard it pulls, how far a slider or a wheel has moved, and how long a spring or a rope is (read only).|if rope.force > 2000: print("it is going to break")
overlapping|overlapping() -> Array|Zone2D / Zone3D: the bodies inside the zone right now.|for b in get_node("Pad").overlapping():\n    print(b.name)
Physics2D|Physics2D|Global for 2D physics (Box2D). gravity (Vec2, pixels/s2), available, raycast(from, to, mask) -> null or {position, normal, distance, node}, near(where, radius, mask) -> Array. Give a ColorRect / Sprite2D body = "static", "dynamic" or "kinematic" to make it solid.|var hit = Physics2D.raycast(a, b)\nif hit != null:\n    print(hit.node.name)
lock_rotation|lock_rotation|Dynamic body: never rotates (good for upright characters).|body.lock_rotation = true
Walker3D|Walker3D|3D character (capsule, origin at the feet). Set velocity x/z to walk; gravity and floors are handled for you. Properties: velocity, on_floor, on_wall, on_ceiling, radius, height, gravity, max_slope. Method jump(speed).|hero.velocity = Vec3(dir.x * 5, hero.velocity.y, dir.y * 5)\nif hero.on_floor:\n    hero.jump(8)
Physics3D|Physics3D|Global for 3D physics. gravity (Vec3), available, raycast(from, to, mask) -> null or {position, normal, distance, node}, near(where, radius, mask) -> Array. Give a Mesh3D body = "static", "dynamic" or "kinematic" to make it solid.|var hit = Physics3D.raycast(a, b)\nif hit != null:\n    hit.node.push(Vec3(0, 5, 0))
push|push(impulse)|Kicks a dynamic body (Mesh3D in 3D, ColorRect/Sprite2D in 2D) with an instant impulse.|crate.push(Vec3(0, 6, 0))
jump|jump(speed)|Walker2D / Walker3D: jumps if standing on something; returns whether it did. The speed is positive: up.|if Input.is_action_just_pressed("ui_accept"):\n    hero.jump(520)      # 3D: hero.jump(8)
radius,height|radius / height|Walker2D, Walker3D: the size of its body, a capsule that stands on its position. Joystick: radius is how big it is.|hero.radius = 12\nhero.height = 40
gravity|gravity (float)|Walker2D, Walker3D: how fast it falls. With 0 a Walker2D moves freely in both directions, for games seen from above.|hero.gravity = 0
max_slope|max_slope (degrees)|Walker2D, Walker3D: the steepest slope it can walk on (50 unless you say otherwise).|hero.max_slope = 35
Vec3|Vec3(x, y, z)|3D vector (same operators as Vec2). Fields x, y, z; methods length(), normalized(), limit(), dot(), cross(), distance_to(), lerp(), abs().|var v = Vec3(1, 2, 3)\nprint(v.cross(Vec3(0, 1, 0)))
Node3D|Node3D|Empty 3D node: a position, rotation (degrees) and scale that its children inherit. +Y is up, a node looks along its -Z.|var pivot = Node3D.new()
Mesh3D|Mesh3D|A solid primitive: shape "box", "sphere", "plane", "cylinder" or "cone", with size (Vec3) and color. Set body = "static", "dynamic" or "kinematic" (+ mass, friction, bounce, velocity) to make it a physics body.|var m = Mesh3D.new()\nm.shape = "sphere"\nm.color = "#f2cc8f"
model|mesh.model = file|Draws a .glb, .gltf or .obj file instead of the shape of a Mesh3D ("" = the shape again). size multiplies it. A static or kinematic body is solid triangle by triangle; a dynamic one collides like its outline, without dents.|var house = Mesh3D.new()\nhouse.model = "house.glb"\nhouse.body = "static"\nadd_child(house)
texture,texture_repeat|texture / texture_repeat|The picture of a sprite or a TileMap, from a PNG or JPEG file. On a Mesh3D (shape or model) it is tinted by color, and texture_repeat (a number or a Vec2) says how many times it repeats.|get_node("Hero").texture = "hero.png"\ncrate.texture = "crate.png"\nfloor.texture_repeat = Vec2(8, 8)
glow|mesh.glow = 0.8|Mesh3D: light of its own, from 0 (none) to 1 or more: a lit bulb, a star, a screen. It does not light what is around it: put a Lamp3D inside for that.|star.glow = 0.8
Camera3D|Camera3D|Looks at the scene. The first Camera3D in the tree draws the 3D layer. Properties: fov (degrees), near, far.|get_node("Camera").fov = 60
Sun3D|Sun3D|Directional light that shines along its -Z. Properties: color, energy, bands (0 = smooth, 3-5 = soft toon steps), shadow (0 = none, 1 = darkest), shadow_range (how far from the camera there are shadows).|get_node("Sun").bands = 4
Lamp3D|Lamp3D|Light that shines all around, up to its range. Properties: color, energy, range, shadow (0 = its light goes through walls; 1 = darkest). Up to 8 lamps light each mesh, and up to 4 cast shadows at a time.|var lamp = Lamp3D.new()\nlamp.position = Vec3(0, 2, 0)\nlamp.color = "#ffb060"\nlamp.range = 8\nadd_child(lamp)
shadow,shadow_range|shadow / shadow_range|Sun3D: how dark its shadows are (0 to 1, 0 turns them off) and how far from the camera they reach. Planes receive the shadows of the sun but do not cast them. Lamp3D has shadow too: 0 unless you say otherwise, and there planes do cast.|get_node("Sun").shadow = 0.8
energy|energy (float)|Sun3D, Lamp3D: how strong its light is: 1 is normal, 0 turns it off.|lamp.energy = 2
bands|bands (int)|Sun3D: 0 is smooth light; from 3 to 5, light in steps, as in a cartoon.|sun.bands = 4
top,bottom|top / bottom (colors)|Sky3D: its color high up and at the horizon. Far things melt into the one at the bottom.|sky.top = "#0d1230"\nsky.bottom = "#39406e"
ambient|ambient (float)|Sky3D: the light that reaches everything, also in the shade.|sky.ambient = 0.3
fog|fog (float)|Sky3D: how soon far things melt into the sky: 0 never, 0.01 a little.|sky.fog = 0.01
fov|fov (degrees)|Camera3D: how much it sees from top to bottom (70 unless you say otherwise). Less brings things closer, as a zoom.|camera.fov = 40
near,far|near / far|Camera3D: what is nearer than one or further than the other is not drawn.|camera.far = 500
Sky3D|Sky3D|Sky gradient + ambient light + fog. Properties: top, bottom, ambient, fog.|get_node("Sky").fog = 0.03
orbit|orbit(target, yaw, pitch, distance)|3D: places the node around a target point and looks at it (angles in degrees). Perfect for cameras.|get_node("Camera").orbit(Vec3(0, 1, 0), 30, 20, 10)
translate_local|translate_local(offset)|3D: moves along the node's own axes (x = right, y = up, -z = forward).|translate_local(Vec3(0, 0, -speed * delta))
forward|forward -> Vec3|3D: the direction the node is looking (global).|position += forward * 5 * delta
right,up|node.right, node.up -> Vec3|3D nodes: where their right side and their top point to, with length 1 (read only).|position += camera.right * speed * delta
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
_process|func _process(delta):|Called every frame. delta = seconds since the last frame. What the physics moves is where it is seen, so a camera or a label that follows it goes along smoothly.|func _process(delta):\n    position.x += 100 * delta
_physics_process|func _physics_process(delta):|Called at a fixed 60 Hz, whatever the screen shows. Use it to steer walkers and bodies.|func _physics_process(delta):\n    velocity.x = Input.get_axis("ui_left", "ui_right") * 220
_exit_tree|func _exit_tree():|Called when the node leaves the tree (freed or removed).|func _exit_tree():\n    print("bye")
get_node|get_node(path) -> Node|Finds a child node by path ("Player", "UI/Score").|var label = get_node("UI/Score")
get_parent|get_parent() -> Node|The parent node.|get_parent().queue_free()
get_children|get_children() -> Array|Array with the direct children.|for c in get_children(): print(c.name)
get_child_count|get_child_count() -> int|Number of direct children.|print(get_child_count())
name|node.name|The name of a node, the one that paths use. Two nodes with the same parent cannot share it: the second one gets a number.|print(body.name, " came in")
parent|node.parent|The node it hangs from, as get_parent().|parent.visible = false
scene|node.scene -> String|The scene file this node came from, when it is the first node of one; "" for the rest (read only).|if other.scene == "enemy.nscn": hit()
locked|node.locked = true|For the editor: it cannot be picked or moved with the mouse in the viewport.|locked = false
add_child|add_child(node)|Adds a node (e.g. from Game.instantiate) as a child.|add_child(Game.instantiate("coin.nscn"))
remove_child|remove_child(node)|Detaches a child without freeing it.|remove_child(old)
queue_free|queue_free()|Removes the node at the end of the frame. After that it counts as null for whoever kept it: ask with "if node:" before using it.|queue_free()
translate|translate(offset) / label.translate|Moves the node by a Vec2 (2D) or a Vec3 in world axes (3D). Label, TouchButton: translate = false shows the text as it is, without looking for a translation.|translate(Vec2(10, 0))
rotate|rotate(degrees)|Turns the node by an angle (a Vec3 of degrees in 3D).|rotate(90 * delta)
look_at|look_at(point)|Rotates the node to face a point. In 3D: look_at(target, up = Vec3(0, 1, 0)) points the node's -Z at the target.|look_at(target.global_position)
is_inside_tree|is_inside_tree() -> bool|True while the node is part of the scene tree.|if is_inside_tree(): fire()
on_floor|on_floor (bool)|Walker2D / Walker3D: standing on something it can walk on (read only).|if hero.on_floor: play("idle")
on_wall|on_wall (bool)|Walker2D / Walker3D: touching a wall, or a slope steeper than max_slope (read only).|if on_wall: velocity.x = -velocity.x
on_ceiling|on_ceiling (bool)|Walker2D / Walker3D: its head touches something (read only).|if on_ceiling: print("ouch")
body_entered|signal body_entered(body)|Zone2D / Zone3D: a body came in.|body_entered.connect(self.on_enter)
body_exited|signal body_exited(body)|Zone2D / Zone3D: a body left.|body_exited.connect(self.on_exit)
set_cell|set_cell(x, y, tile)|TileMap: puts a tile in a cell (-1 leaves it empty).|set_cell(3, 2, 1)
erase_cell|erase_cell(x, y)|TileMap: empties a cell.|erase_cell(3, 2)
get_cell|get_cell(x, y) -> int|TileMap: the tile of a cell (-1 = empty).|if get_cell(int(cell.x), int(cell.y)) == 1: print("wall")
local_to_map|local_to_map(position) -> Vec2|TileMap: local position to cell.|var cell = local_to_map(p)
world_to_map|world_to_map(position) -> Vec2|TileMap: world position to cell.|var cell = world_to_map(mouse)
map_to_local|map_to_local(cell) -> Vec2|TileMap: centre of a cell in local coordinates.|position = map_to_local(Vec2(2, 2))
tile_size|tile_size (Vec2)|TileMap: the size of each tile in its picture, and of each cell.|tile_size = Vec2(16, 16)
solid_tiles|solid_tiles = "0,1,2"|TileMap: the tiles that walkers and bodies cannot go through.|solid_tiles = "0,1,2"
map,map_offset|map / map_offset|TileMap: all its cells as text, which is what the scene saves, and the cell where that text starts. To change some, use set_cell.|print(map)
play|play(animation, blend)|AnimatedSprite2D, or a Mesh3D whose model has animations: starts one by name; does nothing if it is already playing. In 3D it changes smoothly from the one before in blend seconds (0.2 unless you say otherwise).|play("run")\nget_node("Hero").play("walk", 0.3)
play_once|play_once(animation, blend)|Mesh3D: plays an animation one time and goes back to the one before. If you call play() meanwhile, that one comes after it.|if Input.is_action_just_pressed("ui_accept"):\n    get_node("Hero").play_once("jump")
set_texture,load_texture|set_texture(path) -> bool|Sprites, TileMap, Mesh3D: changes the picture, as texture = path, and tells whether it could be read.|if not hat.set_texture("hat.png"): hat.visible = false
stop|stop()|AnimatedSprite2D, Mesh3D: stops the animation where it is. In 3D, animation = "" goes back to rest.|stop()
animations|mesh.animations|Mesh3D: names of the animations of its model (a list). animation is the one playing; loop, play_speed (1 = normal, negative = backwards), blend, animation_time and animation_length control it. AnimatedSprite2D: which frames each one has, as "idle:0-1,run:2-5".|print(get_node("Hero").animations)
animation|animation = "run"|AnimatedSprite2D, Mesh3D: the one that is playing. Changing it starts it from the beginning. In a Mesh3D "" goes back to rest.|if animation == "": play("idle")
playing|playing (bool)|AnimatedSprite2D, Mesh3D: whether the animation moves on; with false it stays where it is. Particles: whether more of them come out; with false the ones that are out last until their end.|playing = not playing
play_speed|play_speed (float)|Mesh3D: how fast its animations go: 1 is normal, 2 twice as fast, and with less than 0 they go backwards.|hero.play_speed = 1.5
blend|blend (seconds)|Mesh3D: how long it takes to change from one animation to another when play() does not say it (0.2).|hero.blend = 0.4
animation_time,animation_length|animation_time / animation_length|Mesh3D: the second its animation is at, which can be changed, and how many it lasts.|hero.animation_time = hero.animation_length / 2
frame|frame (int)|AnimatedSprite2D: which picture of the sheet it shows, from 0.|frame = 3
hframes,vframes|hframes / vframes|AnimatedSprite2D: how many pictures its sheet has across and down.|hframes = 4\nvframes = 2
fps|fps (float)|AnimatedSprite2D: pictures per second of its animations.|fps = 12
bone|node.bone|Any 3D node inside a Mesh3D: name of the bone of the model that it follows (a sword in a hand, a hat on a head). Its position is measured from the bone, with the axes of the model at rest. "" = it follows the model itself.|get_node("Hero/Sword").bone = "hand.R"
bones|mesh.bones|Mesh3D: names of the bones and moving parts of its model (a list).|print(get_node("Hero").bones)
morphs|mesh.morphs|Mesh3D: names of the shapes its model can take (shape keys in Blender, morph targets elsewhere): smile, blink... Change them with set_morph.|print(get_node("Face").morphs)
set_morph|set_morph(name, value)|Mesh3D: how much of a shape the model takes: 0 = none, 1 = all of it. It adds to what the animation does with it. To change it little by little, tween the property "morph.name".|get_node("Face").set_morph("smile", 1)\nGame.tween(get_node("Face"), "morph.smile", 1.0, 0.3)
get_morph|get_morph(name) -> float|Mesh3D: the value that set_morph gave to a shape of the model.|if get_node("Face").get_morph("smile") > 0.5: print("happy")
animation_finished|signal animation_finished|AnimatedSprite2D, Mesh3D: emitted when an animation that does not loop ends.|animation_finished.connect(self.on_anim_done)
Particles2D,Particles3D|Particles2D / Particles3D|Many small pictures that come out of it and last for a moment: fire, smoke, rain, sparks, an explosion. They come out while playing is true, rate of them each second, and burst lets many out at once. They touch nothing, and they are not nodes. In 3D they always face the camera.|var dust = Particles2D.new()\nadd_child(dust)\ndust.playing = false\ndust.burst(20)
rate|rate (float)|Particles: how many come out each second, while it is playing.|$Fire.rate = 80
life|life (seconds)|Particles: how long each one lasts. A number, or a Vec2 with the least and the most to give each one something in between.|$Fire.life = Vec2(0.5, 1.2)
direction|direction (Vec2 / Vec3)|Particles: where they go, in the axes of the node: if it turns, they go another way. With all zeros, to every side.|$Fire.direction = Vec2(0, -1)
spread|spread (degrees)|Particles: how open the fan in which they come out is, or the cone in 3D. 0 = all the same way, 360 = to every side.|$Fire.spread = 20
Particles2D.speed,Particles3D.speed|speed (pixels or meters per second)|Particles: how fast they come out. A number, or a Vec2 with the least and the most.|$Fire.speed = Vec2(60, 140)
Particles2D.gravity,Particles3D.gravity|gravity (float)|Particles: how much faster they fall each second. With less than 0 they go up.|$Sparks.gravity = 400
drag|drag (float)|Particles: how much the air stops them. With 1 they lose two thirds of their speed each second; with 0, nothing.|$Smoke.drag = 0.5
Particles2D.area,Particles3D.area|area (Vec2 / Vec3)|Particles: the size of the box, with the node in its middle, where they come out. Vec2(0, 0) = all of them at the same point.|$Rain.area = Vec2(960, 0)
Particles2D.size,Particles3D.size|size (pixels or meters)|Particles: how big each one is when it comes out. A number, or a Vec2 with the least and the most.|$Fire.size = Vec2(20, 40)
grow|grow (float)|Particles: how many times its size each one is at its end: with 0 it gets smaller until it is gone, with 1 it stays the same and with 3 it grows like smoke.|$Smoke.grow = 3
Particles2D.angle,Particles3D.angle|angle (degrees)|Particles: how each one is turned when it comes out. A number, or a Vec2 with the least and the most. Not with a trail, that goes the way it moves.|$Leaves.angle = Vec2(0, 360)
Particles2D.spin,Particles3D.spin|spin (degrees per second)|Particles: how fast each one turns. A number, or a Vec2 with the least and the most.|$Leaves.spin = Vec2(-90, 90)
trail|trail (seconds)|Particles: each one is as long as the way it goes in this time: sparks, rain, stars. 0 = no trail.|$Sparks.trail = 0.05
Particles2D.shape,Particles3D.shape|shape = "circle"|Particles: what they are like when they have no texture: "soft", "circle" or "box".|$Snow.shape = "circle"
Particles2D.texture,Particles3D.texture|texture = "leaf.png"|Particles: their picture. With hframes and vframes it is a sheet, and each one goes through its pictures along its life. "" = none, only their shape.|$Leaves.texture = "leaf.png"
Particles2D.color,Particles3D.color|color = "#ff8800"|Particles: a tint for all of them, also for those that are already out. The ones they go through are in colors.|$Smoke.color = "#ffffff80"
colors|colors = ["#ffcc00", "#ff000000"]|Particles: the colors that each one goes through from its birth to its end, up to 8, or only one. When the last one cannot be seen, they fade away.|$Fire.colors = ["#ffd070", "#ff6a20", "#c0200000"]
Particles2D.glow,Particles3D.glow|glow (0 to 1)|Particles: how much of them is light, that adds to what is behind instead of covering it: 0 for smoke, 1 for fire.|$Fire.glow = 1
follow|follow (bool)|Particles: whether the ones that are out go on moving with the node. With false they stay in the world, and what moves leaves a trail of them.|$Halo.follow = true
head_start|head_start (seconds)|Particles: how long it has been going when it starts: rain that is already falling everywhere, a chimney with its smoke.|$Rain.head_start = 2
Particles2D.count,Particles3D.count|count (int)|Particles: how many are out now (read only).|print($Fire.count)
Particles2D.finished,Particles3D.finished|signal finished|Particles: nothing more comes out, and the last one has just gone.|$Boom.finished.connect(self.queue_free)
burst|burst(count, at = null, color = null)|Particles: lets that many out at once, whether it is playing or not. at is a place of the world; without it, where the node is. color tints only these. One node is enough for all the hits of a game.|$Hits.burst(12, enemy.global_position, "#ff5040")
Particles2D.play,Particles3D.play|play()|Particles: they come out from now on. The same as playing = true.|$Fire.play()
Particles2D.stop,Particles3D.stop|stop()|Particles: no more come out; the ones that are out last until their end, and then it emits finished. The same as playing = false.|$Fire.stop()
Particles2D.clear,Particles3D.clear|clear()|Particles: takes away the ones that are out. Also useful after moving the node far away, so that the next ones do not come out on the way.|$Trail.clear()
overlay|overlay (bool)|2D nodes: with true it stays on the screen with all it has inside, over the world, wherever the camera is: a score, a life bar, a dialog. Its position is measured from the corner of the screen. What is inside a TouchButton, a Joystick or a Menu is already like that.|score.overlay = true\nscore.position = Vec2(16, 16)
TouchButton|TouchButton|A button on the screen, for a finger or the mouse: with a text, and a plain box or a picture (texture, texture_down, border). While it is down its action is too, as if a key pressed it. Signals pressed and released.|get_node("Jump").pressed.connect(self.on_jump)
Joystick|Joystick|A stick on the screen, for a finger or the mouse. It moves the four actions of its action property, and value says where it is. With an area it comes to the finger; texture and texture_stick are its pictures.|velocity = get_node("Stick").value * 200
Menu|Menu|Puts the TouchButtons that are right inside it in a column, or in several (columns, gap), and lets the player choose one: with the arrows and Enter, a gamepad, a finger or the mouse. The last Menu that is seen has the keys. Signals chosen(button) and moved(button).|func _ready():\n    get_node("Menu").chosen.connect(self.on_chosen)\nfunc on_chosen(button):\n    match button.name:\n        "Play": Game.change_scene("level.nscn")\n        "Quit": Game.quit()
chosen|signal chosen(button)|Menu: the player has chosen that button: with Enter or the gamepad, as soon as it is pressed; with a finger or the mouse, when it lifts on it.|menu.chosen.connect(self.on_chosen)
moved|signal moved(button)|Menu: the arrows or the mouse have gone to another of its buttons. For a sound.|menu.moved.connect(self.on_moved)
picked,picked_color|picked / picked_color|Menu: the button that Enter would press now, and the color it is seen with.|menu.picked = get_node("Menu/Continue")
columns,gap|columns / gap|Menu: how many columns its buttons are in (1 = one under another), and how many pixels there are between them.|levels.columns = 5
alone|alone (bool)|Menu: while it is seen, the fingers and the mouse only reach it, and what comes after it in the tree. For a question over other buttons, or a pause over the controls of the game.|pause_menu.alone = true
enabled|enabled (bool)|TouchButton, Joystick: with false it is seen paler, nothing can press it, and its Menu skips it.|get_node("Levels/Level3").enabled = Save.get("level2_done", false)
texture_down|texture_down = "down.png"|TouchButton: its picture while it is down. Without one, its texture is seen darker.|button.texture_down = "art/button_down.png"
texture_stick|texture_stick = "stick.png"|Joystick: the picture of the part that moves, at the same scale as its texture, which is the base.|stick.texture_stick = "art/stick.png"
outline,outline_color|outline / outline_color|Label, TouchButton: a line around the letters, that many pixels wide (0 = there is none), and its color, black unless you say otherwise. With it a text can be read over anything.|score.outline = 1\nscore.outline_color = "#1a1026"
Label.wrap|wrap (bool)|Label: what does not fit in the width of its box, size.x, goes on in the next line. Then text_size says how much it all takes.|story.size.x = 300\nstory.wrap = true
text_color|text_color = "#ffffff"|TouchButton: the color of its text. Its color is the one of the box, or the tint of the picture.|button.text_color = "#2a2433"
border|border (int)|Sprite2D, TouchButton: how many pixels at the four sides of its picture do not stretch. So a frame, or a button with round corners, looks right at any size.|panel.border = 12\npanel.size = Vec2(300, 180)
area|area (Vec2)|Joystick: a finger that lands in this box around it brings the stick there until it lifts. Vec2(0, 0) = it stays in its place.|stick.area = Vec2(500, 600)
pressed|signal pressed|TouchButton: emitted when a finger presses the button, or a key when it is in a Menu.|pressed.connect(self.on_jump)
released|signal released|TouchButton: emitted when the finger lifts.|released.connect(self.on_release)
down|down (bool)|TouchButton, Joystick: there is a finger on it (read only).|if get_node("Fire").down: shoot()
value|value (Vec2)|Joystick: where the stick is, from Vec2(0, 0) to length 1 (read only).|velocity = get_node("Stick").value * 200
deadzone|deadzone (0 to 0.95)|Joystick: how far the stick has to move before it counts.|stick.deadzone = 0.3
action|action = "jump"|TouchButton: the action it presses. Joystick: the four it moves, as "left,right,up,down".|button.action = "ui_accept"
Input.is_action_pressed|Input.is_action_pressed(action) -> bool|True while the action is held (keyboard or touch controls).|if Input.is_action_pressed("ui_right"): x += 1
Input.is_action_just_pressed|Input.is_action_just_pressed(action) -> bool|True only on the frame the action went down.|if Input.is_action_just_pressed("jump"): jump()
Input.is_action_just_released|Input.is_action_just_released(action) -> bool|True only on the frame the action was released.|if Input.is_action_just_released("fire"): stop_charging()
Input.is_key_pressed|Input.is_key_pressed(key) -> bool|True while a key is held (by name, e.g. "space").|if Input.is_key_pressed("space"): jump()
Input.is_mouse_button_pressed|Input.is_mouse_button_pressed(button = "left") -> bool|True while a mouse button is down: "left" (also the first finger), "right", "middle", "x1" or "x2".|if Input.is_mouse_button_pressed("right"): aim()
Input.mouse_position|Input.mouse_position -> Vec2|Pointer position in game coordinates (first finger on touch screens).|look_at(Input.mouse_position)
Input.get_axis|Input.get_axis(negative, positive) -> float|-1..1 from two actions.|var dir = Input.get_axis("ui_left", "ui_right")
Input.get_vector|Input.get_vector(left, right, up, down) -> Vec2|Direction from four actions; joystick strength is kept.|velocity = Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down") * 120
Physics2D.gravity|Physics2D.gravity -> Vec2|World gravity in pixels/s² (default (0, 980); the project default is set in Project settings).|Physics2D.gravity = Vec2(0, 500)
Physics3D.gravity|Physics3D.gravity -> Vec3|Gravity of the 3D world, in units/s². It does not change that of the walkers, which have their own.|Physics3D.gravity = Vec3(0, -4, 0)
Physics2D.available,Physics3D.available|Physics3D.available -> bool|Whether this engine was built with physics.|if not Physics3D.available: print("no physics")
Physics2D.near,Physics3D.near|Physics2D.near(where, radius, mask = all) -> Array|The bodies that have some of them within that distance, the nearest first: who is within reach, what an explosion catches, what to aim at. With radius 0, what is at that very point. mask: the layers it looks at, as in the property mask.|for e in Physics2D.near(global_position, 120, "enemies"):\n    e.hurt(10)
Physics2D.raycast,Physics3D.raycast|Physics2D.raycast(from, to, mask = all) -> null or {position, normal, distance, node}|The first solid thing on the way from one point to another, or null. mask: the layers it looks at, as in the property mask.|var hit = Physics2D.raycast(global_position, target)\nif hit and hit.node.name == "Hero": shoot()
Nuvia.version|Nuvia.version -> String|Engine version.|print(Nuvia.version)
Nuvia.platform|Nuvia.platform -> String|"windows", "linux", "macos", "android" or "other".|if Nuvia.platform == "windows": pass
Nuvia.project_name|Nuvia.project_name -> String|The project's name (Project settings).|print(Nuvia.project_name)
Nuvia.fps|Nuvia.fps -> float|Current frames per second.|print(Nuvia.fps)
Nuvia.is_editor|Nuvia.is_editor -> bool|True when the scene runs inside the editor (scripts do not run there).|print(Nuvia.is_editor)
Input.mouse_delta|Input.mouse_delta -> Vec2|Mouse movement since the last frame (also while the mouse is captured).|camera.rotation += Input.mouse_delta.x * 0.1
Input.mouse_mode|Input.mouse_mode = "visible"|Cursor mode: visible, hidden, confined (kept inside the window) or captured (endless movement, read it with mouse_delta).|Input.mouse_mode = "captured"
Input.touch_count|Input.touch_count -> int|Number of fingers on the screen.|if Input.touch_count >= 2: zoom_out()
Input.is_touch_down|Input.is_touch_down(finger) -> bool|True while that finger is down.|if Input.is_touch_down(1): second_finger()
Input.is_touch_free|Input.is_touch_free(finger) -> bool|True while that finger is down and no TouchButton or Joystick has it: to look around with it, for example.|if Input.is_touch_free(0): aim_at(Input.get_touch_position(0))
Input.is_touch_just_pressed|Input.is_touch_just_pressed(finger) -> bool|True on the frame the finger touched.|if Input.is_touch_just_pressed(0): tap()
Input.is_touch_just_released|Input.is_touch_just_released(finger) -> bool|True on the frame the finger lifted.|if Input.is_touch_just_released(0): release()
Input.get_touch_position|Input.get_touch_position(finger) -> Vec2|Finger position in game coordinates.|var p = Input.get_touch_position(0)
Input.inject_touch|Input.inject_touch(finger, x, y, phase)|For testing: the same as if a finger did it. phase is "down", "move" or "up".|Input.inject_touch(0, 100, 50, "down")
Game.quit|Game.quit()|Closes the game.|if Input.is_action_pressed("ui_cancel"): Game.quit()
Game.change_scene|Game.change_scene(path)|Loads another scene at the end of the frame.|Game.change_scene("level2.nscn")
Game.instantiate|Game.instantiate(path) -> Node|Creates the nodes of a scene file. Add the result with add_child.|var coin = Game.instantiate("coin.nscn")\nadd_child(coin)
Game.preload|Game.preload(path)|Reads now what will be needed later, so that the game does not jerk the first time that it appears: a scene with all that is in it, a picture, a sound, a model, a whole folder, or a list of them. Nothing is made and nothing runs.|func _ready():\n    Game.preload(["enemies", "sounds"])
Game.tween|Game.tween(node, "property", target, seconds, ease = "linear") -> Flux|Takes a property to a value little by little: a number, a vector, a color or a variable of its script. It gives a Flux of one step; for sequences use Flux.new().|Game.tween(self, "position", Vec2(200, 100), 1.0, "out")
Game.background|Game.background = "#181a21"|The color that is seen where nothing is drawn. At the start it is the one of the project settings.|Game.background = "#141a2a" if night else "#8ac6ff"
Game.time|Game.time -> float|Seconds since the game started.|print(Game.time)
Game.fps|Game.fps -> float|Current frames per second.|print(Game.fps)
Game.screen_size|Game.screen_size -> Vec2|Size of the game view in game units.|position = Game.screen_size / 2
Game.fullscreen|Game.fullscreen = true|Whether the game fills the whole screen. How it begins is in the project settings, and it stays the same when the scene changes. On a phone it is always true.|if Input.is_action_just_pressed("fullscreen"):\n    Game.fullscreen = not Game.fullscreen
Game.root|Game.root -> Node|The root of the scene tree.|print(Game.root.get_child_count())
Game.touch_available|Game.touch_available -> bool|True on devices with a touch screen.|joystick.visible = Game.touch_available
Game.gc_collect|Game.gc_collect()|Asks for all the memory that nobody uses to be freed when this frame ends. It is done alone, little by little; this is for a moment in which waiting does not matter.|Game.gc_collect()
Game.gc_objects,Game.gc_collections|Game.gc_objects, Game.gc_collections -> int|For testing: how many lists, dictionaries, texts and nodes are alive, and how many times the unused ones have been cleared.|print(Game.gc_objects)
tr|tr(key, args...)|Looks a text up in the .nlf files in the current language.|var s = tr("shop.coins", {"n": 3})
tr_n|tr_n(key, count, args...)|Same, choosing the plural form for count.|tr_n("shop.coins", 5)
Locale.language|Locale.language = "es"|Reads or changes the game language.|Locale.language = "es"
Locale.asset|Locale.asset(path) -> String|The file to use in the current language: logo.png becomes logo.es.png if it exists (textures and sounds do it by themselves).|var f = Locale.asset("intro.ogg")
Locale.fallback|Locale.fallback = "en"|The language that is used for the texts that the current one does not have.|Locale.fallback = "en"
Locale.available|Locale.available -> Array|The codes of the languages that the .nlf files have.|for code in Locale.available: print(Locale.name(code))
Locale.name|Locale.name(code) -> String|What a language is called, in that language.|button.text = Locale.name("ja")
Locale.has|Locale.has(key) -> bool|Is there a text with that key?|if Locale.has("hint." + name): show_hint()
Locale.tr,Locale.tr_n|Locale.tr(key, args...) / Locale.tr_n(key, count, args...)|The same as tr() and tr_n().|print(Locale.tr("menu.play"))
Locale.reload|Locale.reload()|Reads the .nlf files again.|Locale.reload()
Game.paused|Game.paused = true|Stops scripts, physics, animations and tweens (music goes on). Nodes with while_paused = true, and what is inside them, keep working: put it in the pause menu. Changing scene ends the pause.|Game.paused = not Game.paused
Game.speed|Game.speed = 0.5|How fast the time of the game goes: 1 is normal, 0.3 is slow motion and 2 is twice as fast (from 0.01 to 10). Scripts, physics, tweens, animations, particles and Game.time go with it; controls and sounds do not. Changing scene leaves it at 1.|Game.speed = 0.3\nFlux.new().wait(0.2).call(self.as_before)
while_paused|node.while_paused = true|This node and what it holds keep working while Game.paused is true.|get_node("PauseMenu").while_paused = true
Save.set|Save.set(key, value)|Remembers a value for the next time the game is opened: numbers, texts, true/false, vectors, lists and dictionaries. It is written to disk by itself.|Save.set("best", 120)
Save.get|Save.get(key, default = null)|What was saved with that key, or the default.|var best = Save.get("best", 0)
Save.has|Save.has(key) -> bool|Is there something saved with that key?|if Save.has("level"): pass
Save.erase|Save.erase(key) -> bool|Forgets one key.|Save.erase("level")
Save.clear|Save.clear()|Forgets everything.|Save.clear()
Save.keys|Save.keys() -> Array|The saved keys.|print(Save.keys())
Save.write|Save.write() -> bool|Writes to disk right now instead of a moment later. Returns whether it worked.|Save.write()
Save.path|Save.path -> String|The file where this game saves.|print(Save.path)
Konsole.register|Konsole.register(name, function, help = "")|Adds a command to the Konsole, the console inside the game. The function gets a list with what is written after the name.|Konsole.register("gold", self.give_gold, "gold <amount>")\n...\nfunc give_gold(args):\n    gold += int(args[0])
Konsole.print|Konsole.print(value, ...)|Writes in the Konsole.|Konsole.print("gold: ", gold)
Konsole.run|Konsole.run(line)|Does the same as writing that line in the Konsole.|Konsole.run("scene level2.nscn")
Konsole.open,Konsole.close,Konsole.toggle|Konsole.open() / close() / toggle()|Shows or hides the Konsole. On a phone, where there is no key for it, put it in a button.|Konsole.toggle()
Konsole.is_open|Konsole.is_open -> bool|Whether the Konsole is on the screen.|if Konsole.is_open: return
Konsole.enabled,Konsole.debug|Konsole.enabled, Konsole.debug -> bool|Whether this game has a Konsole, and whether it has the commands for developing. A game that has been exported does not, unless its project says so.|if Konsole.debug: Konsole.register("win", self.win)
Audio.play|Audio.play(path, volume = 1.0, pitch = 1.0, loop = false) -> int|Plays a sound (.wav or .ogg). pitch 2 is an octave higher and twice as fast. It gives a number, for stop, set_volume, set_pitch and is_playing.|Audio.play("jump.wav", 0.8, randf_range(0.9, 1.1))
Audio.play_at|Audio.play_at(path, where, volume = 1.0, pitch = 1.0, loop = false, reach = 0) -> int|Plays a sound that comes from a place: a Vec2, a Vec3 or a node, and then it goes with it. It is heard from the camera: less the further it is, and more on its side. From reach on it is not heard (0 = twice the width of the screen, or 40 in 3D).|Audio.play_at("bark.wav", self)\nAudio.play_at("fire.ogg", $Fire, 0.7, 1.0, true, 300)
Audio.play_music|Audio.play_music(path, volume = 1.0, loop = true, fade = 0.0) -> int|Plays music, instead of the one there was: there is one at a time. With fade, it comes in while the other leaves. If it is the one that is playing, it goes on.|Audio.play_music("theme.ogg", 0.8)\nAudio.play_music("boss.ogg", 0.8, true, 2.0)
Audio.stop_music|Audio.stop_music(seconds = 0.0)|Stops the music, little by little if it is told how long.|Audio.stop_music(1.5)
Audio.stop_all|Audio.stop_all()|Stops every sound.|Audio.stop_all()
Audio.stop,Audio.is_playing|Audio.stop(id, seconds = 0.0) / Audio.is_playing(id) -> bool|About one sound: the number that play, play_at or play_music gave. With seconds, it falls silent little by little.|var voice = Audio.play("hello.ogg")\n...\nif Audio.is_playing(voice): Audio.stop(voice, 0.5)
Audio.set_volume,Audio.set_pitch|Audio.set_volume(id, volume, seconds = 0.0) / Audio.set_pitch(id, pitch)|Changes a sound that is playing: the volume at once or little by little, and the pitch.|var engine = Audio.play("engine.wav", 0.5, 1.0, true)\n...\nAudio.set_pitch(engine, 1.0 + speed / 200)
Audio.available|Audio.available -> bool|False when the machine has no sound: everything goes on the same, in silence.|print(Audio.available)
Audio.volume,Audio.music_volume,Audio.sound_volume|Audio.volume, Audio.music_volume, Audio.sound_volume -> float|From 0 to 2: how loud everything is, only the music, and only the rest. For the options of a game.|Audio.music_volume = 0.5
Flux.new|Flux.new(autostart = true) -> Flux|Creates an animation timeline. Add steps with go / wait / call, group them with then().|var f = Flux.new()\nf.go(box, "position", Vec2(300, 100), 0.6).ease("out_back")\nf.then().go(box, "scale", Vec2(2, 2), 0.3)
go|go(node, "property", target, seconds) -> Flux|Flux: takes a property to a value little by little: a number, a vector, a color or a variable of its script. Steps in the same stage run at the same time.|f.go(box, "color", [1, 0, 0, 1], 0.5)
then|then() -> Flux|Flux: starts a new stage that runs after the previous one finished.|f.go(a, "position", p1, 1.0).then().go(a, "position", p2, 1.0)
wait|wait(seconds) -> Flux|Flux: pauses the timeline.|f.go(a, "scale", s, 0.3).wait(0.5).go(a, "scale", Vec2(1, 1), 0.3)
call|call(callable) -> Flux|Flux: runs a function when the timeline reaches this point.|f.call(self.on_hit)
ease|ease(name) -> Flux|Flux: easing of the last go(). linear, in, out, in_out, or one of those with a shape: sine, cubic, quart, expo, back, bounce, elastic (out_bounce, in_out_sine...).|f.go(a, "position", p, 1.0).ease("out_bounce")
delay|delay(seconds) -> Flux|Flux: delays the start of the last go().|f.go(a, "scale", s, 0.3).delay(0.2)
loop|loop(count = 0) -> Flux / node.loop|Flux: repeats the timeline count times (0 = forever). AnimatedSprite2D, Mesh3D: loop = true when the animation starts again each time it ends.|f.loop(3)
yoyo|yoyo() -> Flux|Flux: every other loop runs backwards.|f.loop(0).yoyo()
speed|speed(factor) -> Flux|Flux: playback speed multiplier.|f.speed(2.0)
pause|pause()|Flux: pauses the timeline.|f.pause()
restart|restart()|Flux: starts again from the beginning.|f.restart()
kill|kill()|Flux: stops it for good.|f.kill()
finished|signal finished|Flux: emitted when it ends.|f.finished.connect(self.on_done)
append|append(value, ...)|Array: adds elements at the end.|items.append(5)
pop_back|pop_back()|Array: removes and returns the last element.|var last = items.pop_back()
pop_front|pop_front()|Array: removes and returns the first element.|var first = items.pop_front()
size|size() -> int / node.size|Number of elements (Array, Dict) or characters (String). Nodes: how big it is, a Vec2 in pixels or a Vec3 in 3D (in a Label, the box its text is aligned in).|print(items.size())
has|has(value)|Array: contains the value? Dict: has the key?|if items.has(3): print("found")
find|find(value, from = 0) -> int|Array / String: place of the first match, -1 if there is none.|var i = items.find("x")
insert|insert(index, value)|Array: puts a value before that place.|items.insert(0, "first")
remove_at|remove_at(index)|Array: removes the element at index (-1 = the last one) and returns it.|items.remove_at(2)
erase|erase(value) -> bool|Array: removes the first match. Dict: removes the key. Returns whether it was there.|items.erase("x")
clear|clear()|Empties an Array, Dict or TileMap.|items.clear()
is_empty|is_empty() -> bool|True when it has no elements.|if items.is_empty(): return
front|front()|Array: first element.|var f = items.front()
back|back()|Array: its last element. Menu: a signal, for Esc, the B of a gamepad or the Back button of a phone while it is the last Menu that is seen; if nobody listens to it, the key is for the game.|var l = items.back()\nmenu.back.connect(self.close)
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
length_squared|length_squared() -> float|Vec2, Vec3: its length by itself. To know which of two is longer it is enough, and quicker.|if to_player.length_squared() < 100 * 100: chase()
length|length() -> float / joint.length|Vec2, Vec3: how long it is. String: number of characters. Joints: how long a rope or a spring is at rest (0 = what there is when it is made).|var d = (b - a).length()
normalized|normalized() -> Vec2|Vec2, Vec3: same direction with length 1.|var dir = (target - position).normalized()
limit|limit(most) -> Vec2 / joint.limit|Vec2, Vec3: the same, but never longer than that. Joints: how far they go, as Vec2(from, to): degrees in a pin, distance in a slider.|velocity = (velocity + push).limit(300)
dot|dot(other) -> float|Vec2, Vec3: how much two directions agree: 1 the same, 0 at right angles, -1 opposite (when both have length 1).|var facing = dir.dot(forward)
cross|cross(other)|Vec3: a direction at right angles to both. Vec2: a number, positive when other is to one side and negative to the other.|var side = forward.cross(Vec3(0, 1, 0))
distance_to|distance_to(other) -> float|Vec2, Vec3: distance to another point.|if position.distance_to(target) < 4: arrive()
angle|angle() -> float / joint.angle|Vec2: angle of the vector in degrees. Joints: how much a pin or a wheel has turned (read only).|rotation = dir.angle()
rotated|rotated(degrees) -> Vec2|Vec2: the vector turned by an angle.|var side = dir.rotated(90)
position|position (Vec2 / Vec3)|Where a node is, measured from its parent.|position += Vec2(10, 0)
global_position|global_position (Vec2 / Vec3)|Where a node is in the world, whatever its parents are.|print(global_position)
rotation|rotation (degrees)|Rotation of a node: a float in 2D, a Vec3 in 3D.|rotation += 90 * delta
spin|spin (degrees per second)|How fast a dynamic body turns: a float in 2D, a Vec3 (around each world axis) in 3D.|wheel.spin = 360
scale|scale (Vec2 / Vec3)|How many times bigger a node is, with all it holds.|scale = Vec2(2, 2)
visible|visible (bool)|Hides / shows the node and its children.|visible = false
modulate|modulate (color)|Sprites and TileMap: tint of the picture (white leaves it as it is). The same as color.|modulate = [1, 0.5, 0.5, 1]
color|color = "#ff8800"|Color of a node, as "#rrggbb", "#rrggbbaa" or a list [r, g, b, a] of numbers from 0 to 1. Its parts can be changed alone: color.a = 0.5. In a Sun3D or a Lamp3D, the one of its light.|box.color = "#44aaff"\nbox.color.a = 0.5
Color|Color("#ff8800") / Color(r, g, b, a = 1.0) -> Array|A color: the list [r, g, b, a] that the property color takes, with numbers from 0 to 1. Its parts are called r, g, b and a.|var half = Color("#ff8800")\nhalf.a = 0.5\nbox.color = half
centered|centered (bool)|Sprite2D, AnimatedSprite2D: whether its position is the middle of the picture (true) or a corner.|centered = false
zoom|zoom (float)|Camera2D: 1 is normal, 2 makes everything look twice as big.|zoom = lerp(zoom, 2.0, 0.1)
flip|flip (bool)|Sprite2D, AnimatedSprite2D: the picture looks the other way, left to right. What is inside the node stays where it is. To turn it upside down: scale.y = -1.|if velocity.x != 0: $Sprite.flip = velocity.x < 0
fill|fill (color)|Sprite2D, AnimatedSprite2D: a color that covers the picture and keeps its outline. Its alpha says how much: with "#ffffff00", as it is at the start, nothing. For the flash of a hit, someone frozen, a shadow.|$Sprite.fill = "#ffffff"\nGame.tween($Sprite, "fill", "#ffffff00", 0.2)
Sprite2D.glow,AnimatedSprite2D.glow|sprite.glow = 1|How much of the picture is light, from 0 to 1: light adds to what is behind instead of covering it. For halos, fire and magic.|$Halo.glow = 1
y_sort|y_sort (bool)|What this node holds is drawn by how low it is: what is lower goes in front, as in the games that are seen a little from above. What counts is the position of each one, so put its feet there. z_index still rules, and a group inside that has y_sort too mixes its own with the others.|$Field.y_sort = true
z_index|z_index (int)|Draw order: higher values are drawn on top.|z_index = 10
velocity|velocity (Vec2 / Vec3)|Walker2D / Walker3D: where it walks (gravity is added for you). Dynamic bodies: their current speed.|velocity.x = 200
text|text (String)|Label, TouchButton: what it says. When it is a key of the .nlf files, its translation is shown.|get_node("Score").text = "Score: " + str(score)
font,font_size|font / font_size|Label, TouchButton: its font file (.ttf or .otf; "" = the one of the language, or the built-in letters) and its height in pixels.|title.font = "fonts/Title.ttf"\ntitle.font_size = 40
align|align = "center"|Label: "left", "center" or "right", inside size.x when it has one.|title.align = "center"
text_size|text_size (Vec2)|Label: how much its text takes, in pixels (read only).|panel.size = label.text_size + Vec2(16, 8)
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
		for name in strings.split(parts[0], ",", context.allocator) { append(&doc_entries, Doc_Entry{name, parts[1], parts[2], ex}) }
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

doc_all :: proc() -> []Doc_Entry {
	doc_load()
	return doc_entries[:]
}
