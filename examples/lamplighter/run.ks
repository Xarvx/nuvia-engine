extends Node

# What lives as long as the game is open: the settings and the music. And who is who in the night of now, for all the
# others to find. It is a global (autoload.Run in project.nuvia).

var night = null     # night.ks
var hero = null      # hero.ks
var endless = false  # a night without a dawn: it lasts as long as he does

func _ready():
    while_paused = true
    if Save.has("language"):
        Locale.language = Save.get("language")
    Audio.volume = Save.get("volume", 0.8)
    Audio.play_music("sounds/night.wav", 0.45)

func _process(_delta):
    if Input.is_action_just_pressed("fullscreen"):
        Game.fullscreen = not Game.fullscreen

func next_language():
    var all = Locale.available
    Locale.language = all[(all.find(Locale.language) + 1) % all.size()]
    Save.set("language", Locale.language)

func next_volume():
    Audio.volume = 0.0 if Audio.volume > 0.95 else Audio.volume + 0.2
    Save.set("volume", Audio.volume)

func volume_text():
    return tr("menu.sound", {"n": round(Audio.volume * 100)})

# The night goes from ten to six, and each of its hours lasts a minute.
func clock(seconds):
    return "%02d:%02d" % [(22 + int(seconds) / 60) % 24, int(seconds) % 60]

# Without a dawn there is no hour to tell: what counts is how long it has been.
func lasted(seconds):
    return "%d:%02d" % [int(seconds) / 60, int(seconds) % 60]
