extends Node2D

func _ready():
    $Panel.chosen.connect(self.on_chosen)
    $Panel.moved.connect(self.on_moved)
    var phone = Nuvia.platform == "android"
    $Panel/Quit.visible = not phone
    $Panel/Screen.visible = not phone
    show_all()

func show_all():
    $Panel/Sound.text = Run.volume_text()
    $Panel/Language.text = Locale.name(Locale.language)
    if Save.has("best"):
        var best = Save.get("best")
        $Best.text = tr("menu.best", {"time": Run.clock(best.time), "n": best.kills})

func _process(_delta):
    $Halo.modulate.a = 0.42 + 0.03 * sin(Game.time * 7) + 0.02 * sin(Game.time * 17)

func on_moved(_button):
    Audio.play("sounds/click.wav", 0.4)

func on_chosen(button):
    Audio.play("sounds/click.wav")
    match button.name:
        "Play":
            Game.change_scene("night.nscn")
        "Sound":
            Run.next_volume()
            show_all()
        "Language":
            Run.next_language()
            show_all()
        "Screen":
            Game.fullscreen = not Game.fullscreen
        "Quit":
            Game.quit()
