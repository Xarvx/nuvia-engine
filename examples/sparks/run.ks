extends Node

# What lives as long as the game is open: settings, music and the game in progress.
# It is a global (autoload.Run in project.nuvia), so the menu and the level both use it.

var resume = null     # the lamp to go on from, or null = from the beginning

func _ready():
    if Save.has("language"):
        Locale.language = Save.get("language")
    Audio.volume = Save.get("volume", 0.8)
    Audio.play_music("sounds/night.wav", 0.5)

func next_language():
    var all = Locale.available
    Locale.language = all[(all.find(Locale.language) + 1) % all.size()]
    Save.set("language", Locale.language)

func next_volume():
    var v = Audio.volume + 0.2
    if v > 1.01:
        v = 0.0
    Audio.volume = v
    Save.set("volume", v)

func volume_text():
    return tr("menu.sound", {"n": round(Audio.volume * 100)})

func clock(seconds):
    return "%d:%02d" % [int(seconds) / 60, int(seconds) % 60]
