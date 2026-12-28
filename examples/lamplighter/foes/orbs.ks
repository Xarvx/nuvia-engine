extends Node2D

# The Lady of the Night throws balls of darkness: now a ring of them, now some to where he is.

const ORB = "foes/orb.nscn"

var wait = 2.0
var turn = 0

func _physics_process(delta):
    wait -= delta
    if wait > 0:
        return
    turn += 1
    if turn % 3 == 0:
        wait = 2.4
        for i in 18:
            throw(i * 20.0)
    else:
        wait = 1.1
        var to = (Run.hero.position - get_parent().position).angle()
        for i in 5:
            throw(to + (i - 2) * 14)

func throw(angle):
    var orb = Game.instantiate(ORB)
    orb.position = get_parent().position + Vec2(0, -30)
    orb.velocity = Vec2(95, 0).rotated(angle)
    Run.night.get_node("Shots").add_child(orb)
