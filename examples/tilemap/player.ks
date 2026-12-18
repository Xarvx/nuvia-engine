extends CharacterBody2D

var frames = 0

func _physics_process(delta):
    velocity.y += 900.0 * delta
    velocity.x = 80.0
    move_and_slide()
    frames += 1
    if frames % 30 == 0:
        print("pos=", global_position, " floor=", is_on_floor(), " wall=", is_on_wall())
