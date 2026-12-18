extends Label

func _process(delta):
    text = "FPS: %d\nPos: %s" % [Game.fps, get_node("../Player").position]
