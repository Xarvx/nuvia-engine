extends Node2D

# It rings, and who hears it from near is hurt and thrown back.

var level = 0
var wait = 1.0

func _physics_process(delta):
    wait -= delta
    if level == 0 or wait > 0:
        return
    var hero = Run.hero
    wait = hero.how("bell", "every")
    var reach = hero.how("bell", "size")
    Run.night.get_node("Effects").ring(hero.position + Vec2(0, -12), reach, "#ffd070", 0.45)
    Audio.play("sounds/bell.wav", 0.4)
    for foe in Physics2D.near(hero.position, reach, "foe"):
        foe.hurt(hero.how("bell", "damage"), hero.position, 230)
