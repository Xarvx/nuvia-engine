extends Node2D

# Move with the on-screen joystick (or WASD / arrows: same actions). JUMP / B are TouchButtons that press the
# "jump" / "fire" actions. The mouse also drives the controls, so this works on a desktop.
var frame = 0
var jumps = 0
var log = []

func _ready():
    get_node("Jump").pressed.connect(self.on_jump)
    get_node("Jump").released.connect(self.on_jump_released)

func on_jump():
    jumps += 1

func on_jump_released():
    log.append("jump released")

func _process(delta):
    frame += 1
    var v = Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down")
    var p = get_node("Player")
    p.position = p.position + v * 120.0 * delta
    if Input.is_action_just_pressed("jump"):
        log.append("jump just_pressed")
    if Input.is_action_pressed("fire"):
        p.color = "#ff4444"
    else:
        p.color = "#ffcc33"
    get_node("Info").text = "v=" + str(v) + " jumps=" + str(jumps)

