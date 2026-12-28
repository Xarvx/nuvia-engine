extends Node2D

# It does not know whether it is the joystick, the keys or a gamepad.

const SPEED = 330

var moves = true

func _process(delta):
    if not moves:
        return
    var to = position + Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down") * SPEED * delta
    position = Vec2(clamp(to.x, 24, 1976), clamp(to.y, 24, 1176))
