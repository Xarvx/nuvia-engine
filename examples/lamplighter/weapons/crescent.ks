extends Node2D

# A piece of moon that goes, cuts who it finds, and comes back.

var level = 0
var wait = 1.0

func _physics_process(delta):
    wait -= delta
    if level == 0 or wait > 0:
        return
    var hero = Run.hero
    wait = hero.how("crescent", "every")
    var foes = Physics2D.near(hero.position, 200, "foe")
    var way = hero.facing if foes.is_empty() else (foes[0].position - hero.position).normalized()
    var many = hero.how("crescent", "count")
    for i in many:
        var moon = Game.instantiate("weapons/moon.nscn")
        moon.position = hero.position + Vec2(0, -14)
        moon.velocity = way.rotated(360.0 * i / many) * 330
        moon.damage = hero.how("crescent", "damage")
        moon.scale = Vec2(1, 1) * hero.more("reach")
        Run.night.get_node("Shots").add_child(moon)
    Audio.play("sounds/wind.wav", 0.35, 1.5)
