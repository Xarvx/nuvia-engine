extends Sprite2D

# The light he carries burns those who come near, and they walk worse inside it.

const EVERY = 0.4

var level = 0
var wait = 0.0

func _physics_process(delta):
    visible = level > 0
    wait -= delta
    if level == 0 or wait > 0:
        return
    wait = EVERY
    var hero = Run.hero
    var reach = hero.how("lantern", "size")
    size = Vec2(reach, reach) * 2.3
    for foe in Physics2D.near(hero.position, reach, "foe"):
        foe.slow = EVERY
        foe.hurt(hero.how("lantern", "damage"))
