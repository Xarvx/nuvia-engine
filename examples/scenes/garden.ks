extends Node2D

const COLORS = ["#ff6f91", "#ffd166", "#8ecae6", "#c8b6ff"]
var planted = 0

func _process(delta):
    if Input.is_action_just_pressed("click"):
        plant(Input.mouse_position)

func plant(where: Vec2):
    var flower = Game.instantiate("flowers/flower.nscn")
    flower.position = where
    flower.get_node("Petals").color = COLORS[planted % len(COLORS)]
    add_child(flower)
    planted += 1
    get_node("Hint").text = "Planted by a script: " + str(planted)
