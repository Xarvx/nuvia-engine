extends Node

# A model can store shapes that it takes little by little (shape keys in Blender): face.morphs is the list.
# set_morph("smile", 0.5) changes one at once; a tween of "morph.smile", in half a second. They add to what the
# animation does, so the face keeps blinking and talking whatever its mood is.

var moods = {
    "happy": {"smile": 1.0, "brows_up": 0.3},
    "sad": {"sad": 1.0},
    "angry": {"frown": 1.0, "sad": 0.5},
    "wow": {"wide": 1.0, "brows_up": 1.0, "open": 0.7},
}
var mood = ""

func _ready():
    print("morphs: ", $Face.morphs)

func feel(name):
    mood = "" if name == mood else name      # the same button again: back to normal
    var want = moods[mood] if mood != "" else {}
    for morph in $Face.morphs:
        Game.tween($Face, "morph." + morph, want.get(morph, 0.0), 0.3, "in_out")

func _process(delta):
    for name in moods:
        if Input.is_action_just_pressed(name):
            feel(name)
    if Input.is_action_just_pressed("talk"):
        $Face.play("idle" if $Face.animation == "talk" else "talk")
        $Talk.text = "QUIET" if $Face.animation == "talk" else "TALK"
