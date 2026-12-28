extends Node2D

# Seven stars in a field that is bigger than the screen. What is in Hud, the joystick, the button and the menus stay where they are.

const STARS = 7

var taken = 0

func _ready():
    var n = State.level
    $Hud/Name.text = "Level %d" % max(n, 1)
    for i in 60:
        var f = ColorRect.new()
        f.position = Vec2((i * 397) % 1980, (i * 271 + i * i * 13) % 1180)
        f.size = Vec2(8, 8)
        f.shape = "circle"
        f.color = ["#ffffff", "#ffe27a", "#f7a8b8"][i % 3]
        $Flowers.add_child(f)
    for i in STARS:
        var s = Sprite2D.new()
        s.texture = "star.png"
        s.color = "#ffe27a"
        s.position = Vec2(120 + (i * 613 + n * 251) % 1760, 120 + (i * 389 + n * 173) % 960)
        $Stars.add_child(s)
    $Pause.chosen.connect(self.on_pause)
    $Pause.back.connect(self.go_on)
    $Won.chosen.connect(self.on_won)
    count()

func count():
    $Hud/Count.text = "%d / %d" % [taken, STARS]

func _process(_delta):
    if Input.is_action_just_pressed("pause") and not $Won.visible:
        Game.paused = true
        $Pause.visible = true
    for s in $Stars.get_children():
        s.rotation = sin(Game.time * 3 + s.position.x) * 15
        if s.position.distance_to($Hero.position) < 40:
            s.queue_free()
            taken += 1
            count()
            if taken == STARS:
                State.won()
                $Hero.moves = false
                $Won.visible = true

func go_on():
    Game.paused = false
    $Pause.visible = false

func on_pause(button):
    if button.name == "Resume":
        go_on()
    else:
        Game.change_scene("main.nscn")

func on_won(button):
    if button.name == "Next":
        State.play(min(State.level + 1, 8))
    else:
        Game.change_scene("main.nscn")
