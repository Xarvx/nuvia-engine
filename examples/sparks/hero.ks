extends Walker3D

# Nubi: walks, jumps (a longer press jumps higher), bounces and gets hurt. level.ks decides everything else.

const SPEED = 5.4
const JUMP = 9.2

var steer = Vec2(0, 0)
var facing = 180.0
var knock = Vec3(0, 0, 0)   # a push that fades away
var late = 0.0              # just left the floor: it may still jump
var early = 0.0             # pressed jump just before landing
var rising = false
var was_on_floor = true
var safe = 0.0              # seconds during which nothing hurts it
var control = true
var ground_y = 0.0

func bounce(speed):
    velocity = Vec3(velocity.x, speed, velocity.z)
    rising = false
    late = 0.0

func hurt(from):
    safe = 1.6
    var away = position - from
    away = Vec3(away.x, 0, away.z).normalized()
    knock = away * 9
    bounce(5)
    Audio.play("sounds/hurt.wav")

func place(at):
    position = at
    velocity = Vec3(0, 0, 0)
    knock = Vec3(0, 0, 0)
    steer = Vec2(0, 0)
    ground_y = at.y

func _physics_process(delta):
    var want = Vec2(0, 0)
    if control:
        want = Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down")
    steer = steer + (want - steer) * min(delta * (14 if on_floor else 6), 1)
    knock = knock * (1 - min(delta * 5, 1))
    velocity = Vec3(steer.x * SPEED + knock.x, velocity.y, steer.y * SPEED + knock.z)

    late = 0.12 if on_floor else late - delta
    early -= delta
    safe -= delta
    if control and Input.is_action_just_pressed("jump"):
        early = 0.12
    if early > 0 and late > 0:
        early = 0.0
        late = 0.0
        velocity = Vec3(velocity.x, JUMP, velocity.z)
        rising = true
        Audio.play("sounds/jump.wav", 0.7)
        $Model.play_once("jump", 0.08)
    if rising and velocity.y > 3 and not Input.is_action_pressed("jump"):
        velocity = Vec3(velocity.x, 3, velocity.z)
    if velocity.y <= 0:
        rising = false
    if on_floor:
        ground_y = position.y
        if not was_on_floor:
            Audio.play("sounds/land.wav", 0.6, randf_range(0.9, 1.1))
    was_on_floor = on_floor

    if want.length() > 0.1:
        var turn = rad_to_deg(atan2(want.x, want.y)) - facing
        while turn > 180:
            turn -= 360
        while turn < -180:
            turn += 360
        facing += turn * min(delta * 14, 1)
        $Model.play("run" if want.length() > 0.55 else "walk")
    elif control:
        $Model.play("idle")
    $Model.rotation = Vec3(0, facing, 0)
    $Model.visible = safe <= 0 or int(safe * 12) % 2 == 0
