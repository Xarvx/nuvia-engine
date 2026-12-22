extends Node

# Joint3D: a door (pin), a chain (ball), a lift (slider with a motor), a fan (pin with a motor) and a spring.
var hero
var snapped = false

func _ready():
    hero = get_node("Hero")
    var top = get_node("Chain0")
    top.break_force = 160          # newtons
    top.snapped.connect(self.on_snap)

func on_snap():
    snapped = true
    print("the chain snapped")

func _physics_process(delta):
    var dir = Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down")
    hero.velocity = Vec3(dir.x * 5, hero.velocity.y, dir.y * 5)
    if Input.is_action_just_pressed("ui_accept"):
        get_node("Link5").mass += 3
    # the lift goes up and down between its limits
    var rail = get_node("Rail")
    if rail.offset > 2.95:
        rail.motor_speed = -1.2
    elif rail.offset < 0.05:
        rail.motor_speed = 1.2
    get_node("Info").text = "door " + str(int(get_node("Hinge").angle)) + " deg   lift " + str(int(rail.offset * 100)) + " cm   chain " + ("snapped" if snapped else str(int(get_node("Chain0").force)) + " N")

func _process(delta):
    get_node("Camera").orbit(Vec3(hero.position.x * 0.5, 2.4, -1), 0, 14, 13)
