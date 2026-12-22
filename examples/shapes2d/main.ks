extends Node2D
# Shape2D: circles and polygons (also with dents, like the bowl), solid or loose, and a joint that snaps. Click or tap to drop a ball.

var dropped: int = 0
var in_goal: int = 0
var timer: float = 0.0

func drop(at: Vec2, layer_name: String):
    var ball = Shape2D.new()
    ball.size = Vec2(22, 22)
    ball.position = at
    ball.shape = "circle"
    ball.color = "#ef8354" if layer_name == "balls" else "#8d99ae80"
    ball.body = "dynamic"
    ball.bounce = 0.3
    ball.layer = layer_name
    if layer_name == "ghosts":
        ball.mask = "ground"    # ghosts only touch the ground, never each other or the balls
    add_child(ball)
    dropped += 1

func show():
    get_node("Info").text = "Balls: " + str(dropped) + "   In the circle: " + str(in_goal) + "   Rope: " + ("broken" if get_node("Chain").broken else str(int(get_node("Chain").force)))

func _ready():
    get_node("Goal").body_entered.connect(self.on_goal)
    get_node("Chain").snapped.connect(self.on_snap)
    for i in 5:
        drop(Vec2(250 + i * 20, 40 - i * 26), "balls")
    drop(Vec2(60, 200), "ghosts")

func on_goal(body):
    in_goal += 1
    print("in the circle: ", body.name)

func on_snap():
    print("the rope snapped")

func _process(delta):
    timer += delta
    if timer > 2.0 and not get_node("Chain").broken:
        get_node("Lamp").push(Vec2(40, 0))    # swing harder and harder until the rope gives up
    if Input.is_action_just_pressed("click"):
        drop(Input.mouse_position, "balls")
    show()
