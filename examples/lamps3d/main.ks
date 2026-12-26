extends Node

# Lamp3D: street lamps, a torch that flickers and a coloured light that circles the fountain. The moon (a Sun3D) casts
# shadows, and so do the lamps with shadow > 0: the one in the house only gets out through the door.
var t = 0.0
var day = false
var fairy

func _ready():
    fairy = Lamp3D.new()
    fairy.color = "#58d0ff"
    fairy.range = 5
    fairy.shadow = 0.8
    add_child(fairy)

func _process(delta):
    t += delta
    fairy.position = Vec3(cos(t) * 2.4, 1.2, sin(t) * 2.4)
    var hero = get_node("Hero")
    hero.get_node("Torch").energy = 1.1 + sin(t * 13) * 0.12 + sin(t * 31) * 0.08
    get_node("Camera").orbit(Vec3(hero.position.x * 0.5, 1.5, hero.position.z * 0.5 - 2), 0, 24, 14)
    if Input.is_action_just_pressed("ui_accept"):
        day = not day
        set_day(day)

func set_day(on):
    var moon = get_node("Moon")
    var sky = get_node("Sky")
    moon.color = "#fff4e0" if on else "#8ea6dd"
    moon.energy = 1.0 if on else 0.55
    sky.top = "#5c85db" if on else "#0b1026"
    sky.bottom = "#dbebff" if on else "#26304f"
    sky.ambient = 0.45 if on else 0.35
    # the street lamps go off by day
    for post in ["Post0", "Post1", "Post2"]:
        get_node(post + "/Light").energy = 0 if on else 1.3

func _physics_process(delta):
    var dir = Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down")
    get_node("Hero").velocity = Vec3(dir.x * 5, get_node("Hero").velocity.y, dir.y * 5)
