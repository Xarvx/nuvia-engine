extends Walker2D

# Set the velocity and the engine does the rest: gravity, the ramp, pushing the crates.
const SPEED = 230.0
const JUMP = 560.0
var frames = 0

func _physics_process(delta):
    velocity.x = Input.get_axis("ui_left", "ui_right") * SPEED
    if Input.is_action_just_pressed("ui_accept"):
        jump(JUMP)
    get_parent().get_node("Status").text = "floor=" + str(on_floor) + " wall=" + str(on_wall) + " x=" + str(int(position.x)) + " y=" + str(int(position.y))
