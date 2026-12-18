extends Node2D

var frames = 0

func _ready():
    var hero = get_node("Hero")
    hero.animation_finished.connect(self.on_finished)
    var tw = Game.tween(get_node("Box"), "position", Vec2(200, 100), 1.0, "in_out")
    tw.finished.connect(self.on_tween_done)
    print("start frame=", hero.frame)

func on_tween_done():
    print("tween done box=", get_node("Box").position)
    var hero = get_node("Hero")
    hero.loop = false
    hero.play("blink")

func on_finished():
    print("animation finished on frame ", get_node("Hero").frame)

func _process(delta):
    frames += 1
    if frames % 20 == 0:
        print("t=", frames, " frame=", get_node("Hero").frame, " box.x=", get_node("Box").position.x)
