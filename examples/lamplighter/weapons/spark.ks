extends Node2D

# Sparks that fly to whoever is nearest.

var level = 0
var wait = 0.5
var left = 0            # those that are still to go, of the ones of this time

func _physics_process(delta):
    wait -= delta
    if level == 0 or wait > 0:
        return
    var hero = Run.hero
    var foes = Physics2D.near(hero.position, 230, "foe")
    if foes.is_empty():
        return
    if left == 0:
        left = hero.how("spark", "count")
    left -= 1
    wait = 0.07 if left > 0 else hero.how("spark", "every")
    var spark = Game.instantiate("weapons/spark.nscn")
    spark.position = hero.position + Vec2(0, -18)
    spark.velocity = (foes[left % foes.size()].position + Vec2(0, -10) - spark.position).normalized() * 260
    spark.damage = hero.how("spark", "damage")
    spark.through = hero.how("spark", "through")
    Run.night.get_node("Shots").add_child(spark)
    Audio.play("sounds/spark.wav", 0.35, randf_range(0.9, 1.1))
