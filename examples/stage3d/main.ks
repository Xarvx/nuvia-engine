extends Node

# Stage 3D: first light of the 3D layer. The 2D Label above is drawn on top of the 3D world.
var yaw = 20.0
var pitch = 18.0
var dist = 10.0
var t = 0.0

func _process(delta):
    t += delta
    yaw += Input.get_axis("ui_left", "ui_right") * 90 * delta
    pitch = clamp(pitch + Input.get_axis("ui_down", "ui_up") * 60 * delta, 5, 80)
    var cam = get_node("Camera")
    cam.orbit(Vec3(0, 1, 0), yaw, pitch, dist)

    var crate = get_node("Crate")
    crate.rotation = Vec3(0, t * 40, 0)
    var ball = get_node("Ball")
    ball.position = Vec3(0, 0.8 + abs(sin(t * 2.0)) * 1.2, 0)
