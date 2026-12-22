extends ColorRect

signal moved(pos)

const SPEED: float = 280.0
var trail: Array = []

func _process(delta):
    var dir: Vec2 = Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down")
    if dir.length() > 0:
        position += dir * SPEED * delta
        moved.emit(position)
    rotation += delta * (60.0 if dir.x != 0 else 0.0)
