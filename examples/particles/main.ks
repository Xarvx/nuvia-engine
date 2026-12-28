extends Node2D

# Particles2D. Fire, smoke, sparks, snow and leaves are the same node with other settings: they are in main.nscn.
# From a script they come out while `playing` is true, and `burst` lets many out at once, where and in the color it is told.
const COLORS = ["#ff5a6a", "#ffc040", "#50d890", "#50a0ff", "#c070ff"]
var last = Vec2(0, 0)

func _ready():
    last = Input.mouse_position

func _process(delta):
    var here = Input.mouse_position
    $Wand.position = here
    $Wand.playing = here != last # while it moves
    last = here
    if Input.is_action_just_pressed("click"):
        party(here)
    elif Input.is_action_just_pressed("ui_accept"):
        party(Vec2(randf_range(200, 700), randf_range(100, 300)))

func party(place):
    for color in COLORS:
        $Party.burst(24, place, color)
