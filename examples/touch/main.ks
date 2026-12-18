extends Node2D

# Multitouch demo: the Dot follows finger 0 (also the "mouse"), the Label shows every finger.
# With a screenless run (CI) `Input.inject_touch` pushes real SDL finger events through the same path.
var frame = 0
var log = []

func _process(delta):
    frame += 1
    if Input.is_touch_just_pressed(0):
        log.append("down0@" + str(Input.get_touch_position(0)))
    if Input.is_touch_just_released(0):
        log.append("up0")
    if Input.is_action_just_pressed("click"):
        log.append("click")
    if Input.touch_count > 0:
        get_node("Dot").position = Input.get_touch_position(0) - Vec2(8, 8)
    get_node("Info").text = "touches: " + str(Input.touch_count)

    # scripted two-finger gesture (only to verify in headless-ish runs)
    if frame == 5: Input.inject_touch(0, 100, 50, "down")
    if frame == 8: Input.inject_touch(1, 200, 120, "down")
    if frame == 10:
        log.append("t=" + str(Input.touch_count) + " f1=" + str(Input.get_touch_position(1)) + " mouse=" + str(Input.mouse_position) + " down=" + str(Input.is_mouse_button_pressed(0)))
        Input.inject_touch(0, 120, 60, "move")
    if frame == 12:
        log.append("moved0=" + str(Input.get_touch_position(0)))
        Input.inject_touch(1, 200, 120, "up")
    if frame == 14:
        log.append("t=" + str(Input.touch_count) + " f1down=" + str(Input.is_touch_down(1)))
        Input.inject_touch(0, 120, 60, "up")
    if frame == 17:
        log.append("t=" + str(Input.touch_count) + " mouse_down=" + str(Input.is_mouse_button_pressed(0)))
        for l in log:
            print(l)

