extends Node2D

# They turn around him, and burn who they touch.

const EVERY = 0.25

var level = 0
var wait = 0.0
var turn = 0.0

func _physics_process(delta):
    if level == 0:
        return
    var hero = Run.hero
    while get_child_count() < hero.how("fireflies", "count"):
        add_child(Game.instantiate("weapons/firefly.nscn"))
    turn = wrap(turn + 170 * delta, 0, 360)
    wait -= delta
    var all = get_children()
    for i in all.size():
        all[i].position = Vec2(hero.how("fireflies", "size"), 0).rotated(turn + 360.0 * i / all.size()) * Vec2(1, 0.8)
        if wait <= 0:
            for foe in Physics2D.near(all[i].global_position, 9, "foe"):
                foe.hurt(hero.how("fireflies", "damage"), hero.position, 90)
    if wait <= 0:
        wait = EVERY
