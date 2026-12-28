extends Node2D

# What is left on the ground until he takes it. One script for all of it, and not one for each: there can be hundreds.

const CELLS = {"amber": 0, "blue": 1, "violet": 2, "heart": 3, "magnet": 4, "chest": 5}
const MOST = 300             # with more than this, what falls makes bigger one that is there
const REACH = 50.0

var there = []               # those that wait: {"node": its picture, "what": "blue", "worth": 5}
var coming = []              # those that fly to him

# What a foe leaves: the more it is worth, the better its color.
func leave_worth(worth, at):
    if worth == 0:
        return
    if there.size() > MOST:
        var other = there.pick_random()
        if other.worth > 0:
            other.worth += worth
            other.node.frame = CELLS[color_of(other.worth)]
            return
    leave(color_of(worth), at, worth)

func color_of(worth):
    return "amber" if worth < 3 else "blue" if worth < 20 else "violet"

func leave(what, at, worth = 0):
    if what == "gems":
        for i in 6:
            leave_worth(3 + int(Run.night.time / 60), at + Vec2(18, 0).rotated(i * 60))
        return
    var s = AnimatedSprite2D.new()
    s.texture = "art/pickups.png"
    s.hframes = 8
    s.frame = CELLS[what]
    s.position = $../Field.inside(at)
    add_child(s)
    there.append({"node": s, "what": what, "worth": worth, "speed": -90.0})

func _physics_process(delta):
    var at = Run.hero.position + Vec2(0, -8)
    var reach = REACH * Run.hero.more("pull")
    for i in range(there.size() - 1, -1, -1):
        if there[i].node.position.distance_to(at) < reach:
            coming.append(there[i])
            there.remove_at(i)
    for i in range(coming.size() - 1, -1, -1):
        var drop = coming[i]
        drop.speed += 620 * delta # first it goes back a little
        drop.node.position = toward(drop.node.position, at, drop.speed * delta)
        if drop.node.position.distance_to(at) < 6:
            coming.remove_at(i)
            drop.node.queue_free()
            taken(drop)

func taken(drop):
    match drop.what:
        "heart":
            Run.hero.heal(30)
            Audio.play("sounds/heart.wav")
        "magnet":
            Audio.play("sounds/chest.wav", 0.5, 1.3)
            var left = []
            for other in there:
                if other.worth > 0:
                    coming.append(other)
                else:
                    left.append(other)
            there = left
        "chest":
            Audio.play("sounds/chest.wav")
            $../Choose.open(true)
        _:
            Audio.play("sounds/drop.wav", 0.3, randf_range(0.95, 1.1))
            Run.night.learn(drop.worth)
