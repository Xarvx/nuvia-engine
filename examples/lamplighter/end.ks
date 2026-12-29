extends Menu

func _ready():
    chosen.connect(self.on_chosen)

func open(won):
    var night = Run.night
    Game.paused = true
    visible = true
    $Title.text = "end.won" if won else "end.lost"
    $Title.color = "#ffd860" if won else "#c0b0e8"
    var said = tr("end.lasted", {"time": Run.lasted(night.time)}) if Run.endless else tr("end.time", {"time": Run.clock(night.time)})
    $Done.text = said + "\n" + tr_n("end.kills", night.kills) + "\n" + tr_n("end.lamps", night.lamps) + "\n" + tr("end.level", {"n": night.level})
    var which = "best_endless" if Run.endless else "best"
    var best = Save.get(which, {"time": 0, "kills": 0})
    if night.time > best.time or night.time == best.time and night.kills > best.kills:
        Save.set(which, {"time": night.time, "kills": night.kills})

func on_chosen(button):
    Audio.play("sounds/click.wav")
    Audio.play_music("sounds/night.wav", 0.45)
    Game.change_scene("night.nscn" if button.name == "Again" else "menu.nscn")
