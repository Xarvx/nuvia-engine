extends Camera2D

# It trembles when something hits hard.

var rest = position
var force = 0.0

func shake(n):
    force = max(force, n)

func _process(delta):
    force = max(force - delta * 14, 0)
    position = rest + Vec2(randf_range(-force, force), randf_range(-force, force))
