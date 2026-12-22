extends Walker2D

const SPEED = 220.0
const JUMP = 520.0
var frames = 0

func _physics_process(delta):
    velocity.x = Input.get_axis("ui_left", "ui_right") * SPEED
    if Input.is_action_just_pressed("ui_accept") and jump(JUMP):
        Audio.play("jump.wav", 0.6)
    frames += 1
    if frames % 30 == 0:
        print("pos=", global_position, " floor=", on_floor, " wall=", on_wall)
