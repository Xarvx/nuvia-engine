extends Node

var hero
var cam
var yaw = 0.0
var spawned = 0
var f_was = false

func _ready():
    hero = get_node("Hero")
    cam = get_node("Camera")
    for i in 5:
        drop(Vec3(-1 + i * 0.4, 3 + i * 1.5, 0), "box")
    drop(Vec3(2, 8, 1), "sphere")
    get_node("Pad").body_entered.connect(self.on_pad)
    get_node("Pad").body_exited.connect(self.on_pad)

func on_pad(body):
    get_node("Count").text = "On the golden pad: " + str(get_node("Pad").overlapping().size())

func drop(pos, shape):
    var m = Mesh3D.new()
    m.shape = shape
    m.position = pos
    m.size = Vec3(1, 1, 1) if shape == "box" else Vec3(1.2, 1.2, 1.2)
    m.color = "#f2cc8f" if shape == "sphere" else "#81b29a"
    m.body = "dynamic"
    m.bounce = 0.45 if shape == "sphere" else 0.05
    add_child(m)
    spawned += 1

func _physics_process(delta):
    var dir = Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down")
    hero.velocity = Vec3(dir.x * 5, hero.velocity.y, dir.y * 5)
    if Input.is_action_just_pressed("ui_accept"):
        hero.jump(8)
    var f_now = Input.is_key_pressed("F") or Input.is_action_pressed("ui_cancel")
    if f_now and not f_was:
        drop(hero.position + Vec3(0, 4, -2), "box")
    f_was = f_now
    # the hero can shove crates
    var hit = Physics3D.raycast(hero.position + Vec3(0, 0.9, 0), hero.position + Vec3(0, 0.9, 0) + hero.forward * 1.0)
    if hit != null and hit.node != null:
        hit.node.push(Vec3(dir.x, 0, dir.y) * 0.3)

func _process(delta):
    cam.orbit(hero.position + Vec3(0, 1, 0), 0, 28, 13)
