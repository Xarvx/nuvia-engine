extends Menu

func _ready():
    chosen.connect(self.on_chosen)
    moved.connect(self.on_moved)
    back.connect(self.close)

func open():
    Game.paused = true
    $Sound.text = Run.volume_text()
    visible = true

func close():
    visible = false
    Game.paused = false

func on_moved(_button):
    Audio.play("sounds/click.wav", 0.4)

func on_chosen(button):
    Audio.play("sounds/click.wav")
    match button.name:
        "Continue":
            close()
        "Sound":
            Run.next_volume()
            $Sound.text = Run.volume_text()
        "Screen":
            Game.fullscreen = not Game.fullscreen
        "Leave":
            Game.change_scene("menu.nscn")
