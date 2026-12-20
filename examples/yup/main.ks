extends Node2D

var frames: int = 0

func _process(delta):
    frames += 1
    if frames == 100:
        var hero = get_node("Hero")
        print("hero rests at ", hero.position, " on floor: ", hero.is_on_floor())
    if frames == 101:
        print("mouse: ", Input.mouse_position)
