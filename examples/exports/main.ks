extends Node2D

# @ready: the initialiser runs when the node and its children exist (like a variable filled in _ready).
@ready var title = $Title
@ready var box = $Pivot/Box

# @export: shown in the inspector ("Script variables") and saved in the scene, per node.
@export var greeting: String = "Hello from the script"
@export var speed: float = 40.0

var t: float = 0.0

func _ready():
    title.text = greeting
    print("exports ok:", greeting, speed)

func _process(delta):
    t += delta
    box.position.x = sin(t) * speed
    if Input.is_action_just_pressed("ui_cancel"):
        Game.quit()
