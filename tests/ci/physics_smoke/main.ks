extends Node

# CI smoke test: a 3D crate (Jolt) and a 2D box (Box2D) must fall and come to rest,
# and a rope joint (Box2D) must hold its ball at the rope length. Same with a rope in 3D (Jolt).
# It needs 240 steps = 4 s: max_fps keeps a fast machine from spending its 900 frames before that.
var f = 0

func _physics_process(delta):
    f += 1
    if f == 240:
        var y3 = get_node("Crate").position.y
        var y2 = get_node("Box2").position.y
        var rope = get_node("Rope").stretch
        var rope3 = get_node("Rope3").stretch
        print("SMOKE jolt=", Physics3D.available, " crate_y=", y3, " box2d=", Physics2D.available, " box_y=", y2, " rope=", rope, " rope3d=", rope3)
        if Physics3D.available and y3 > 0.4 and y3 < 0.6 and Physics2D.available and y2 > 70 and y2 < 95 and get_node("Rope").active and rope > 55 and rope < 65 and rope3 > 1.9 and rope3 < 2.1:
            print("PHYSICS_SMOKE_OK")
        Game.quit()
