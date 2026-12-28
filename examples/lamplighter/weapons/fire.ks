extends Node2D

# A bottle on its way, and the fire that it is after it falls.

const FLIGHT = 0.5

var from = Vec2(0, 0)
var damage = 5.0
var reach = 34.0
var last = 3.0
var flying = 0.0
var beat = 0.0

func _ready():
    $Bottle.position = from - position
    $Fire.visible = false
    $Fire/Halo.size = Vec2(reach, reach) * 3
    $Fire/Flames.area = Vec2(reach * 1.5, reach)

func _physics_process(delta):
    if flying < FLIGHT:
        flying += delta
        var t = flying / FLIGHT
        $Bottle.position = lerp(from - position, Vec2(0, 0), t) - Vec2(0, 60 * sin(t * PI))
        $Bottle.rotation = t * 540
        if flying >= FLIGHT:
            $Bottle.visible = false
            $Fire.visible = true
            $Fire/Flames.play()
            Audio.play("sounds/glass.wav", 0.4, randf_range(0.9, 1.1))
        return
    last -= delta
    $Fire/Halo.modulate.a = 0.55 * clamp(last * 3, 0, 1)
    if last <= 0:
        $Fire/Flames.stop()
        if last < -1:
            queue_free()
        return
    beat -= delta
    if beat <= 0:
        beat = 0.3
        for foe in Physics2D.near(position, reach, "foe"):
            foe.hurt(damage)
