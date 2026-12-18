extends Node2D

var count = 0
var space_was = false
var click_was = false
var seed = 7

func _ready():
    for i in 6:
        crate(Vec2(520 + (i % 3) * 36, 100 + i * 50))
    ball(Vec2(200, 80))
    ball(Vec2(700, 60))

func rnd():
    seed = (seed * 1103515245 + 12345) % 2147483648
    return float(seed % 1000) / 1000.0

func crate(pos):
    var c = ColorRect.new()
    c.size = Vec2(30, 30)
    c.position = pos
    c.rotation = rnd() * 0.5
    c.color = "#ef476f" if rnd() < 0.5 else "#ffd166"
    c.body = "dynamic"
    c.friction = 0.6
    add_child(c)
    count += 1

func ball(pos):
    var b = ColorRect.new()
    b.size = Vec2(30, 30)
    b.position = pos
    b.color = "#06d6a0"
    b.body = "dynamic"
    b.shape = "circle"
    b.bounce = 0.6
    add_child(b)
    count += 1

func _physics_process(delta):
    var space = Input.is_action_pressed("ui_accept")
    if space and not space_was:
        crate(Vec2(100 + rnd() * 760, 40))
    space_was = space
    var click = Input.is_mouse_button_pressed(0)
    if click and not click_was:
        ball(Input.mouse_position)
    click_was = click

func _process(delta):
    get_node("Count").text = "bodies: " + str(count)
