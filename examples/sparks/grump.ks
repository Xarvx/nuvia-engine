extends Walker3D

# A Grump walks around its place and runs after whoever comes near. Jump on it and it cheers up for good.

@export var area: float = 4.5     # how far from its place it goes

const WALK = 1.3
const RUN = 2.6

var home
var goal
var wait = 0.0
var happy = false
var facing = 0.0

func _ready():
    home = position
    goal = position

func cheer(sound = true):
    happy = true
    $Model.play("dance")
    Game.tween($Model, "morph.happy", 1.0, 0.3)
    $Glow.visible = true
    if sound:
        Audio.play_at("sounds/happy.wav", self, 1.4)

func flat(v):
    return Vec3(v.x, 0, v.z)

func chase(hero):
    return not happy and abs(hero.y - position.y) < 1.5 and flat(hero - home).length() < area + 1 and flat(hero - position).length() < 5

func _physics_process(delta):
    if happy:
        velocity = Vec3(0, velocity.y, 0)
        return
    var hero = $"../../Hero"
    var speed = WALK
    if hero.control and hero.safe <= 0 and chase(hero.position):
        goal = hero.position
        speed = RUN
        wait = 0.0
    var way = flat(goal - position)
    if way.length() < 0.3 or wait > 0:
        velocity = Vec3(0, velocity.y, 0)
        $Model.play("idle")
        wait -= delta
        if wait <= 0:
            wait = 0.0
            if way.length() < 0.3:
                wait = randf_range(0.5, 1.6)
                var a = randf_range(0, TAU)
                goal = home + Vec3(cos(a), 0, sin(a)) * randf_range(1, area)
        return
    way = way.normalized()
    velocity = Vec3(way.x * speed, velocity.y, way.z * speed)
    $Model.play("walk")
    $Model.play_speed = 1.8 if speed > WALK else 1.0
    var turn = rad_to_deg(atan2(way.x, way.z)) - facing
    while turn > 180:
        turn -= 360
    while turn < -180:
        turn += 360
    facing += turn * min(delta * 8, 1)
    $Model.rotation = Vec3(0, facing, 0)
    # do not walk off the island or into a wall
    if on_wall or flat(position + way * 0.5 - home).length() > area + 0.5:
        goal = home
        if on_wall:
            goal = position - way
