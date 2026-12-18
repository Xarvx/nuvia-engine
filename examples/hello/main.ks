extends Node2D

var elapsed: float = 0.0

func _ready():
    print("Nuvia ready. Use arrows/WASD, ESC to quit.")

func _process(delta):
    elapsed += delta
    if Input.is_action_just_pressed("ui_cancel"):
        Game.quit()
