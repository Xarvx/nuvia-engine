extends Shape2D

# A street lamp. Staying by it for a moment lights it: the light burns those who are near, and while it lasts it heals him
# and nobody walks well inside it.

const TO_LIGHT = 1.5
const LASTS = 45.0
const REACH = 110.0

@export var start_lit: bool = false

var near = 0.0               # seconds that he has been by it
var lit = 0.0                # seconds of light that are left
var beat = 0.0

func _ready():
    $Halo.visible = false
    if start_lit:
        light(false)

func _physics_process(delta):
    var far = position.distance_to(Run.hero.position)
    if lit > 0:
        lit -= delta
        if lit <= 0:
            $Sprite.frame = 0
            $Halo.visible = false
        $Halo.modulate.a = min(lit / 8, 1) * (0.5 + 0.04 * sin(Game.time * 9))
        if far < REACH:
            Run.hero.heal(1.5 * delta)
        beat -= delta
        if beat <= 0:
            beat = 0.4
            for foe in Physics2D.near(position, REACH, "foe"):
                foe.slow = 0.5
        return
    near = min(near + delta, TO_LIGHT) if far < 44 else max(near - delta, 0)
    $Wait.visible = near > 0
    $Wait/Done.size.x = 24 * near / TO_LIGHT
    if near == TO_LIGHT:
        light(true)

func light(burst):
    near = 0.0
    lit = LASTS
    $Wait.visible = false
    $Sprite.frame = 1
    $Halo.visible = true
    if not burst:
        return
    Run.night.lamps += 1
    Audio.play("sounds/lamp.wav")
    Run.night.get_node("Effects").ring(position, REACH * 1.4, "#ffc060")
    Run.night.get_node("Drops").leave(["heart", "magnet", "gems"].pick_random(), position + Vec2(0, 26))
    for foe in Physics2D.near(position, REACH * 1.4, "foe"):
        foe.hurt(30 + Run.night.time * 0.3, position, 260)
