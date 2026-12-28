extends Node

var time = 0.0

func _ready():
    $Panel.chosen.connect(self.on_chosen)
    $Panel/Continue.visible = Save.has("game")
    $Panel/Quit.visible = Nuvia.platform != "android"
    if Save.has("best"):
        $Best.text = tr("menu.best", {"time": Run.clock(Save.get("best"))})
    refresh()

func refresh():
    $Panel/Sound.text = Run.volume_text()
    $Panel/Language.text = Locale.name(Locale.language)
    if Save.has("best"):
        $Best.text = tr("menu.best", {"time": Run.clock(Save.get("best"))})

func on_chosen(button):
    match button.name:
        "Continue":
            Run.resume = Save.get("game")
            Game.change_scene("level.nscn")
        "New":
            Run.resume = null
            Save.erase("game")
            Game.change_scene("level.nscn")
        "Sound":
            Run.next_volume()
            refresh()
        "Language":
            Run.next_language()
            refresh()
        "Quit":
            Game.quit()

func _process(delta):
    time += delta
    $Camera.orbit(Vec3(1.2, 1.6, 0), 12 + sin(time * 0.2) * 14, 10, 9)
    $Star.rotation = Vec3(0, time * 90, 0)
    $Star.position = Vec3(-1.1, 2.4 + sin(time * 2) * 0.12, 1.2)
