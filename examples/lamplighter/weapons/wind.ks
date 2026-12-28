extends Particles2D

# A gust to where he looks: it takes away who it finds.

var level = 0
var wait = 1.0

func _physics_process(delta):
    wait -= delta
    if level == 0 or wait > 0:
        return
    var hero = Run.hero
    wait = hero.how("wind", "every")
    var reach = hero.how("wind", "size")
    direction = hero.facing
    speed = Vec2(reach * 1.6, reach * 3.4)
    burst(26)
    Audio.play("sounds/wind.wav", 0.5, randf_range(0.85, 1))
    for foe in Physics2D.near(hero.position + hero.facing * reach * 0.6, reach * 0.6, "foe"):
        foe.hurt(hero.how("wind", "damage"), hero.position, 330)
