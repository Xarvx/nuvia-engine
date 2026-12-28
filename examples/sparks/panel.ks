extends Menu

# The menus of the game are heard.

func _ready():
    moved.connect(self.on_moved)
    chosen.connect(self.on_chosen)

func on_moved(_button):
    Audio.play("sounds/click.wav", 0.5)

func on_chosen(_button):
    Audio.play("sounds/click.wav")
