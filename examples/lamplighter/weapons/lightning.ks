extends Node2D

# It falls on some of those that are on the screen.

var level = 0
var wait = 1.0

func _physics_process(delta):
    wait -= delta
    if level == 0 or wait > 0:
        return
    var hero = Run.hero
    var foes = Physics2D.near(hero.position, 210, "foe")
    if foes.is_empty():
        return
    wait = hero.how("lightning", "every")
    Audio.play("sounds/thunder.wav", 0.4, randf_range(0.9, 1.1))
    for i in hero.how("lightning", "count"):
        strike(foes.pick_random().position)

func strike(at):
    var hero = Run.hero
    var bolt = AnimatedSprite2D.new()
    bolt.texture = "art/bolt.png"
    bolt.hframes = 4
    bolt.frame = randi_range(0, 3)
    bolt.flip = randf() < 0.5
    bolt.glow = 0.7
    bolt.position = at + Vec2(0, -98)
    var effects = Run.night.get_node("Effects")
    effects.add_child(bolt)
    Flux.new().wait(0.08).go(bolt, "modulate", "#ffffff00", 0.14).then().call(bolt.queue_free)
    effects.flash(at, 70, "#a0b8ff")
    for foe in Physics2D.near(at, hero.how("lightning", "size"), "foe"):
        foe.hurt(hero.how("lightning", "damage"), at, 60)
