extends Walker2D

var frames = 0

func _physics_process(delta):
    velocity.x = 80.0
    frames += 1
    if frames % 30 == 0:
        print("pos=", global_position, " floor=", on_floor, " wall=", on_wall)
