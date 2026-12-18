extends Node

# CI smoke test: a 3D crate (Jolt) and a 2D box (Box2D) must fall and come to rest.
var f = 0

func _physics_process(delta):
    f += 1
    if f == 240:
        var y3 = get_node("Crate").position.y
        var y2 = get_node("Box2").position.y
        print("SMOKE jolt=", Physics3D.available, " crate_y=", y3, " box2d=", Physics2D.available, " box_y=", y2)
        if Physics3D.available and y3 > 0.4 and y3 < 0.6 and Physics2D.available and y2 > 70 and y2 < 95:
            print("PHYSICS_SMOKE_OK")
