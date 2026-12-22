extends Walker2D

# With y_axis = up: positive y is up. A walker does not care: jump() always goes up and its gravity pulls down.
const SPEED = 230.0
const JUMP = 560.0

func _physics_process(delta):
    velocity.x = Input.get_axis("ui_left", "ui_right") * SPEED
    if Input.is_action_just_pressed("ui_accept"):
        jump(JUMP)
    get_parent().get_node("Status").text = "floor=" + str(on_floor) + "  position=" + str(position) + "  gravity=" + str(Physics2D.gravity)
