extends CharacterBody2D

# A character on Box2D: move_and_slide() slides along the ramp and pushes the crates.
const SPEED = 230.0
const GRAVITY = 1500.0
const JUMP = -560.0
var frames = 0

func _physics_process(delta):
    velocity.y += GRAVITY * delta
    velocity.x = Input.get_axis("ui_left", "ui_right") * SPEED
    if is_on_floor() and Input.is_action_just_pressed("ui_accept"):
        velocity.y = JUMP
    move_and_slide()
    get_parent().get_node("Status").text = "floor=" + str(is_on_floor()) + " wall=" + str(is_on_wall()) + " x=" + str(int(position.x)) + " y=" + str(int(position.y))
