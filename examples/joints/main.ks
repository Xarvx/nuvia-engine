extends Node2D

# Joint2D: pin (the yellow arm), rope (green ball), spring (red box), slider (the blue lift with a motor),
# wheel (the car's suspension) and weld / bridge (planks pinned one to the next, built here in code).
const PLANKS = 8
var lift_dir = -1.0

func _ready():
    bridge(Vec2(620, 300), 40.0)

func joint(kind, pos, a, b):
    var j = Joint2D.new()
    j.type = kind
    j.position = pos
    j.a = "../" + a
    if b != "":
        j.b = "../" + b
    add_child(j)
    return j

func bridge(origin, w):
    var left = ColorRect.new()
    left.name = "PostL"
    left.position = origin + Vec2(-20, -10)
    left.size = Vec2(20, 90)
    left.body = "static"
    add_child(left)
    var right = ColorRect.new()
    right.name = "PostR"
    right.position = origin + Vec2(PLANKS * w, -10)
    right.size = Vec2(20, 90)
    right.body = "static"
    add_child(right)
    var prev = "PostL"
    for i in PLANKS:
        var p = ColorRect.new()
        p.name = "Plank" + str(i)
        p.position = origin + Vec2(i * w, 0)
        p.size = Vec2(w - 2, 10)
        p.color = "#e9c46a"
        p.body = "dynamic"
        p.friction = 0.8
        add_child(p)
        joint("pin", origin + Vec2(i * w, 5), p.name, prev)
        prev = p.name
    joint("pin", origin + Vec2(PLANKS * w, 5), "PostR", prev)
    # a few crates to test it
    for i in 3:
        var c = ColorRect.new()
        c.size = Vec2(26, 26)
        c.position = origin + Vec2(80 + i * 60, -120 - i * 40)
        c.color = "#ef476f"
        c.body = "dynamic"
        add_child(c)

func _physics_process(delta):
    var lift = get_node("LiftRail")
    # the lift motor bounces between its two limits
    var off = lift.offset
    if off <= -195.0:
        lift_dir = 1.0
    elif off >= -5.0:
        lift_dir = -1.0
    lift.motor_speed = 80.0 * lift_dir
    var drive = Input.get_axis("ui_left", "ui_right") * 700.0    # degrees per second
    get_node("AxleA").motor_speed = drive
    get_node("AxleB").motor_speed = drive
    get_node("Status").text = "arm angle " + str(int(get_node("ArmPin").angle)) + "  rope " + str(int(get_node("BallRope").stretch)) + "  lift " + str(int(off))
