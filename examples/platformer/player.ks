extends CharacterBody2D

const SPEED = 220.0
const GRAVITY = 1400.0
const JUMP = -520.0
var frames = 0

func _physics_process(delta):
    velocity.y += GRAVITY * delta
    velocity.x = Input.get_axis("ui_left", "ui_right") * SPEED
    if is_on_floor() and Input.is_action_just_pressed("ui_accept"):
        velocity.y = JUMP
        Audio.play("jump.wav", 0.6)
    move_and_slide()
    frames += 1
    if frames % 30 == 0:
        print("pos=", global_position, " floor=", is_on_floor(), " wall=", is_on_wall())
