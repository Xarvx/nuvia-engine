extends CharacterBody2D

# With y_axis = up: positive y is up, so gravity is negative and a jump is a positive velocity.
const SPEED = 230.0
const JUMP = 560.0

func _physics_process(delta):
    velocity.y += Physics2D.gravity.y * delta * 1.5
    velocity.x = Input.get_axis("ui_left", "ui_right") * SPEED
    if is_on_floor() and Input.is_action_just_pressed("ui_accept"):
        velocity.y = JUMP
    move_and_slide()
    get_parent().get_node("Status").text = "floor=" + str(is_on_floor()) + "  position=" + str(position) + "  gravity=" + str(Physics2D.gravity)
