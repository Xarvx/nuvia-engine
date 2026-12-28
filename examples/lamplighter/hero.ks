extends Walker2D

# The lamplighter. He only walks: what he carries does the rest. Each weapon is a node in Weapons, and it sleeps while its
# level is 0.

signal fell

const SPEED = 82.0
const LIFE = 100.0

var levels = {}               # what he carries: {"spark": 2}
var helps = {}                # what the things that help him give, in hundredths: {"speed": 16}
var life = LIFE
var safe = 0.0                # seconds that are left in which nothing hurts him
var facing = Vec2(1, 0)

func _ready():
    Run.hero = self
    take("spark")

func _physics_process(delta):
    if life <= 0:
        velocity = Vec2(0, 0)
        return
    var way = Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down")
    velocity = way * SPEED * more("speed")
    if way.length() > 0.1:
        facing = way.normalized()
        $Sprite.play("walk")
        if way.x != 0:
            $Sprite.flip = way.x < 0
    else:
        $Sprite.play("idle")
    safe = max(safe - delta, 0)

# One more of something: it is new, or it goes up a level.
func take(id):
    levels[id] = levels.get(id, 0) + 1
    if id in Things.WEAPONS:
        $Weapons.get_node(id).level = levels[id]
        return
    var gives = Things.HELPS[id]
    for what in gives:
        if what != "icon":
            helps[what] = gives[what][levels[id] - 1]
    if id == "soup":
        heal(40)

func more(what):
    return 1 + helps.get(what, 0) / 100.0

# How something he carries is now, with all that helps it.
func how(id, what):
    var n = Things.WEAPONS[id][what][levels[id] - 1]
    match what:
        "damage":
            return n * more("power")
        "size":
            return n * more("reach")
        "every":
            return n / more("haste")
    return n

func most():
    return LIFE * more("life")

func heal(n):
    life = min(life + n, most())
    show_life()

func hurt(harm):
    if safe > 0 or life <= 0:
        return
    life -= max(harm - helps.get("guard", 0), 1)
    safe = 0.5
    show_life()
    $Sprite.fill = "#ff4030"
    Game.tween($Sprite, "fill", "#ff403000", 0.3)
    $Camera.shake(4)
    Audio.play("sounds/hurt.wav", 0.8)
    if life <= 0:
        life = 0
        Game.tween($Sprite, "rotation", 90, 0.3, "out_bounce")
        Game.tween($Halo, "modulate", "#ffa85000", 0.5)
        fell.emit()

func show_life():
    $Life.visible = life < most()
    $Life/Left.size.x = max(24 * life / most(), 0)
