extends Node2D

# A night, from ten to six. Who comes and when, what is learnt on the way, and how it ends. If it is an endless one
# (Run.endless), at six it goes on, harder each hour.

const HOUR = 60.0
const DAWN = HOUR * 8
const SEEN = 390.0       # from the lamplighter to where nobody sees who arrives
const MOST = 320         # that are there at once

# For each hour: who comes (some of them twice, so they come twice as often), how many there are at least, and the seconds
# from one arrival to the next.
const HOURS = [
    {"who": ["gloom"], "many": 14, "every": 0.7},
    {"who": ["gloom", "gloom", "moth"], "many": 28, "every": 0.5},
    {"who": ["gloom", "moth", "scarecrow"], "many": 43, "every": 0.4},
    {"who": ["scarecrow", "ghost", "gloom"], "many": 59, "every": 0.38},
    {"who": ["ghost", "wolf", "moth"], "many": 82, "every": 0.32},
    {"who": ["wolf", "scarecrow", "ghost"], "many": 113, "every": 0.26},
    {"who": ["ghost", "wolf", "scarecrow", "moth"], "many": 153, "every": 0.2},
    {"who": ["wolf", "ghost", "scarecrow", "gloom"], "many": 198, "every": 0.16},
]

# What comes only once: [when, who, how many, all around him].
const EVENTS = [
    [1.6 * HOUR, "moth", 24, true],
    [2.5 * HOUR, "gloom", 40, true],
    [3.0 * HOUR, "king", 1, false],
    [4.4 * HOUR, "wolf", 16, false],
    [5.2 * HOUR, "scarecrow", 44, true],
    [6.0 * HOUR, "king", 2, false],
    [6.6 * HOUR, "ghost", 50, true],
    [7.0 * HOUR, "night", 1, false],
]

var time = 0.0
var next = 0.0           # when somebody else comes
var event = 0            # the first of EVENTS that has not come
var later = 0            # how many times something came after dawn, in an endless night
var kills = 0
var lamps = 0
var level = 1
var xp = 0
var over = false

func _ready():
    Run.night = self
    Game.preload(["art", "foes", "weapons", "sounds"]) # so that nothing has to be read in the middle of the night
    $Field/Hero.fell.connect(self.on_fell)
    $Hud.show_all()
    $Hud.show_carried()
    $Stick.visible = Game.touch_available
    $Stop.visible = Game.touch_available

func _process(_delta):
    if Input.is_action_just_pressed("pause") and not Game.paused and not over:
        $Pause.open()

func _physics_process(delta):
    if over:
        return
    time += delta
    if time >= DAWN and not Run.endless:
        dawn()
        return
    while event < EVENTS.size() and time >= EVENTS[event][0]:
        happen(EVENTS[event])
        event += 1
    if Run.endless and time >= DAWN + later * HOUR / 2:
        goes_on()
        later += 1
    next -= delta
    if next <= 0:
        var hour = HOURS[min(int(time / HOUR), HOURS.size() - 1)]
        next = hour.every
        var there = $Field/Foes.get_child_count()
        var more = clamp((hour.many + int(beyond() * 30) - there) / 6, 1, 8) # the further from what there should be, the more at a time
        for i in more:
            if there + i < MOST:
                comes(hour.who.pick_random(), around())

func happen(event):
    var angle = randf_range(0, 360)
    for i in event[2]:
        var turn = 360.0 * i / event[2] if event[3] else angle + randf_range(-20, 20)
        comes(event[1], $Field/Hero.position + Vec2(SEEN - 40 if event[3] else SEEN, 0).rotated(turn))
    if event[1] == "king" or event[1] == "night":
        Audio.play("sounds/roar.wav")
        $Hud.say(tr("say." + event[1]))

# The hours after the one in which it should have dawned.
func beyond():
    return max(time - DAWN, 0) / HOUR

# In an endless night, every half an hour: one of the big ones, or many all around him.
func goes_on():
    var half = later / 2
    if later % 2 == 1:
        happen([time, ["ghost", "scarecrow", "wolf"][half % 3], 40, true])
    elif half % 2 == 0:
        happen([time, "king", min(2 + half / 2, 5), false])
    else:
        happen([time, "night", min(1 + half / 4, 3), false])

func comes(who, at):
    var foe = Game.instantiate("foes/" + who + ".nscn")
    foe.position = $Field.inside(at)
    foe.hp *= (1 + time / HOUR * 0.22) * pow(1.2, beyond()) # they are harder as the night goes on
    foe.harm *= 1 + beyond() * 0.15
    $Field/Foes.add_child(foe)
    if foe.boss:
        $Hud.boss(foe)

# Somewhere that is not seen, but not far.
func around():
    return $Field.inside($Field/Hero.position + Vec2(SEEN, 0).rotated(randf_range(0, 360)))

# ---- what foes tell

func hit(foe, damage):
    $Effects.number(foe.position, damage)
    Audio.play("sounds/hit.wav", 0.25, randf_range(0.9, 1.15))

func fallen(foe):
    kills += 1
    $Effects.gone(foe.position)
    Audio.play("sounds/pop.wav", 0.35, randf_range(0.85, 1.2))
    if foe.boss:
        $Drops.leave("chest", foe.position)
        $Field/Hero/Camera.shake(8)
        slowly()
    else:
        $Drops.leave_worth(foe.worth, foe.position)
    $Hud.show_kills()

# A moment in which everything goes slower.
func slowly():
    Game.speed = 0.25
    Flux.new().wait(0.15).call(self.as_before)

func as_before():
    Game.speed = 1

# ---- what he learns

func need():
    return 5 + (level - 1) * 4 + max(level - 20, 0) * 18

func learn(n):
    xp += n * $Field/Hero.more("learns")
    if xp >= need():
        xp -= need()
        level += 1
        Audio.play("sounds/level.wav", 0.8)
        $Choose.open(false)
    $Hud.show_all()

# ---- how it ends

func on_fell():
    over = true
    Audio.stop_music(0.6)
    Audio.play("sounds/lose.wav")
    Game.speed = 0.3
    Flux.new().wait(0.5).call(self.the_end)

func dawn():
    over = true
    Audio.stop_music(1)
    Audio.play("sounds/win.wav")
    for foe in $Field/Foes.get_children():
        $Effects.gone(foe.position)
        foe.queue_free()
    $Hud/Dawn.visible = true
    Game.tween($Hud/Dawn, "color", "#ffb46050", 2.5)
    Flux.new().wait(3).call(self.the_end)

func the_end():
    $End.open(time >= DAWN and not Run.endless)
