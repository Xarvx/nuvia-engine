extends Node3D

# Particles3D: the same as Particles2D (examples/particles), always facing the camera. The rock hides what is behind it.
const COLORS = ["#ff5a6a", "#ffc040", "#50d890", "#50a0ff", "#c070ff"]
var time = 0.0

func _process(delta):
    time += delta
    $Fire/Light.energy = 1.3 + sin(time * 13) * 0.12 + sin(time * 31) * 0.08
    $Camera.orbit(Vec3(0, 1.1, 0), time * 8, 16, 7)
    if Input.is_action_just_pressed("ui_accept") or Input.is_action_just_pressed("click"):
        var place = Vec3(randf_range(-2, 2), randf_range(2, 3.5), randf_range(-2, 2))
        for color in COLORS:
            $Party.burst(20, place, color)
