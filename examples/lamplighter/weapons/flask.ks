extends Node2D

# It throws bottles of oil, and where they fall it burns for a while.

var level = 0
var wait = 1.0

func _physics_process(delta):
    wait -= delta
    if level == 0 or wait > 0:
        return
    var hero = Run.hero
    wait = hero.how("flask", "every")
    var foes = Physics2D.near(hero.position, 170, "foe")
    for i in hero.how("flask", "count"):
        var to = hero.position + Vec2(randf_range(60, 130), 0).rotated(randf_range(0, 360))
        if not foes.is_empty():
            to = foes.pick_random().position
        var fire = Game.instantiate("weapons/fire.nscn")
        fire.damage = hero.how("flask", "damage")
        fire.reach = hero.how("flask", "size")
        fire.last = hero.how("flask", "lasts")
        fire.from = hero.position
        fire.position = to
        Run.night.get_node("Fires").add_child(fire)
