extends Node2D

var frames: int = 0

func _process(delta):
    frames += 1
    if frames == 3 and Score.points == 0:
        Score.add(5)
        print("hub started: ", Audio_Hub.started)
        Game.change_scene("main.nscn")   # the scene is replaced; Score and Audio_Hub stay
    if frames == 10 and Score.points >= 5:
        print("autoload survived the scene change: ", Score.points)
    if Input.is_action_just_pressed("jump"):
        Score.add(1)
    if Input.is_action_just_pressed("fire"):
        print("fire! strength ", Input.get_axis("ui_cancel", "fire"))
