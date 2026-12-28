extends Node2D

# Three menus. Each one says which of its buttons is chosen; it is a Menu who listens to the arrows, the gamepad, the fingers and the mouse.

func _ready():
    for n in range(1, 9):
        var b = TouchButton.new()
        b.name = "Level" + str(n)
        b.text = str(n)
        b.size = Vec2(90, 80)
        b.texture = "button.png"
        b.texture_down = "button_down.png"
        b.border = 16
        b.font_size = 28
        b.color = "#5d7fb5"
        b.enabled = n <= State.reached()
        $Levels.add_child(b)
    $Home.chosen.connect(self.on_home)
    $Levels.chosen.connect(self.on_level)
    $Levels.back.connect(self.home)
    $Sure.chosen.connect(self.on_sure)
    $Sure.back.connect(self.home)
    if State.level > 0:       # back from a level
        levels()

func _process(_delta):
    $Camera.position = Vec2(480 + sin(Game.time * 0.2) * 260, 270)

func home():
    $Levels.visible = false
    $Sure.visible = false
    $Home.visible = true

func levels():
    $Home.visible = false
    $Levels.visible = true
    $Levels.picked = $Levels.get_node("Level" + str(State.reached()))

func on_home(button):
    match button.name:
        "Play":
            State.play(State.reached())
        "Levels":
            levels()
        "Quit":
            $Sure.visible = true          # over the other one, that cannot be touched any more
            $Sure.picked = $Sure/No

func on_level(button):
    State.play(int(button.text))

func on_sure(button):
    if button.name == "Yes":
        Game.quit()
    home()
