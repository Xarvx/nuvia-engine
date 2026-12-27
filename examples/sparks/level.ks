extends Node

# The rules: five sparks light the lighthouse. Lamps remember the way, Grumps and falls cost a heart.

const HEARTS = 3

var hearts = HEARTS
var time = 0.0
var got = []          # names of the sparks picked up
var happy = []        # names of the Grumps cheered up
var lit = []          # names of the lamps passed
var lamp = ""         # the last one: the place to come back to
var ended = false
var back = 0.0        # seconds until it comes back after a fall
var look = Vec3(0, 0, 0)
var hint_for = 0.0
var turn = 0.0

@ready var hero = $Hero

func _ready():
    $UI/Pause.while_paused = true
    $UI/Pause.chosen.connect(self.on_menu)
    $UI/Rest.chosen.connect(self.on_menu)
    $UI/End.chosen.connect(self.on_menu)
    $UI/Pad.visible = Game.touch_available
    $UI/PauseButton.pressed.connect(self.pause)
    for l in $Lamps.get_children():
        l.get_node("Light").energy = 0.0
    if Run.resume != null:
        var s = Run.resume
        time = float(s.time)
        hearts = s.hearts
        got = s.got
        happy = s.happy
        lit = s.lit
        lamp = s.lamp
        for name in lit:
            light(name)
        for name in got:
            $Sparks.get_node(name).queue_free()
        for name in happy:
            $Grumps.get_node(name).cheer(false)
        hero.place(spot())
    else:
        hint(tr("hint.start"), 6)
    look = hero.position
    refresh()

func spot():
    if lamp == "":
        return Vec3(0, 0.1, 3)
    return $Lamps.get_node(lamp).position + Vec3(0, 0.1, 1.6)

func remember():
    Save.set("game", {"time": time, "hearts": hearts, "got": got, "happy": happy, "lit": lit, "lamp": lamp})

func hint(text, seconds):
    $UI/Hint.text = text
    $UI/Hint.visible = true
    hint_for = seconds

func refresh():
    for i in HEARTS:
        $UI.get_node("Heart" + str(i + 1)).texture = "heart.png" if i < hearts else "heart_empty.png"
    $UI/Count.text = "%d / 5" % got.size()

func light(name):
    var l = $Lamps.get_node(name)
    l.get_node("Globe").color = "#ffd890"
    Game.tween(l.get_node("Globe"), "glow", 0.9, 0.6)
    Game.tween(l.get_node("Light"), "energy", 1.5, 0.6)

func lose_heart():
    hearts -= 1
    refresh()
    if hearts > 0:
        return
    hero.control = false
    $UI/Rest.open()
    $UI/Pad.visible = false
    $UI/PauseButton.visible = false

func pause():
    if ended or hearts <= 0 or Game.paused:
        return
    Game.paused = true
    $UI/Pad.visible = false
    $UI/PauseButton.visible = false
    $UI/Pause/Sound.text = Run.volume_text()
    $UI/Pause.open()

func on_menu(name):
    match name:
        "Resume":
            Game.paused = false
            $UI/Pause.visible = false
            $UI/Pad.visible = Game.touch_available
            $UI/PauseButton.visible = true
        "Sound":
            Run.next_volume()
            $UI/Pause/Sound.text = Run.volume_text()
        "Again":
            # from the last lamp, with all the hearts
            hearts = HEARTS
            remember()
            Run.resume = Save.get("game")
            Game.change_scene("level.nscn")
        "Menu":
            if not ended:
                if hearts <= 0:
                    hearts = HEARTS
                remember()
            Game.change_scene("menu.nscn")

func _physics_process(delta):
    if ended or hearts <= 0:
        return
    time += delta
    var p = hero.position

    if back > 0:
        back -= delta
        if back <= 0:
            hero.place(spot())
            hero.safe = 1.2
            lose_heart()
        return
    if p.y < hero.ground_y - 11:
        back = 0.5
        Audio.play("sounds/fall.wav", 0.7)
        return

    for s in $Sparks.get_children():
        if s.visible and s.position.distance_to(p + Vec3(0, 0.8, 0)) < 1.25:
            take(s)
    for l in $Lamps.get_children():
        if l.name != lamp and l.position.distance_to(p) < 4:
            if not lit.has(l.name):
                lit.append(l.name)
                light(l.name)
                Audio.play("sounds/lamp.wav")
                hint(tr("hint.lamp"), 2.5)
                hearts = HEARTS
                refresh()
            lamp = l.name
            remember()
    for e in $Grumps.get_children():
        if not e.happy:
            meet(e, p)

    if p.distance_to($Lighthouse.position) < 4.2:
        if got.size() == 5:
            finish()
        elif hint_for <= 0:
            hint(tr_n("hint.missing", 5 - got.size()), 2)

func take(s):
    got.append(s.name)
    s.visible = false
    s.queue_free()
    Audio.play("sounds/spark.wav", 1.0, 0.9 + got.size() * 0.08)     # each one a little higher
    refresh()
    remember()
    hint(tr("hint.all") if got.size() == 5 else tr("hint.spark"), 3)

func meet(e, p):
    var d = p - e.position
    var side = Vec2(d.x, d.z).length()
    if side > 0.95 or d.y > 1.35 or d.y < -1.3:
        return
    if d.y > 0.5:
        # from above it never hurts, and on the way down it is a hug
        if hero.velocity.y < 0:
            e.cheer()
            happy.append(e.name)
            remember()
            hero.bounce(8.5)
    elif hero.safe <= 0 and side < 0.75:
        hero.hurt(e.position)
        lose_heart()

func finish():
    ended = true
    hero.control = false
    hero.safe = 0.0
    Save.erase("game")
    var best = Save.get("best", 0.0)
    var record = best == 0 or time < best
    if record:
        Save.set("best", time)
    $UI/Pad.visible = false
    $UI/PauseButton.visible = false
    $UI/Hint.visible = false
    Audio.play("sounds/win.wav")
    $UI/End/Time.text = tr("end.time", {"time": Run.clock(time)})
    $UI/End/Record.text = tr("end.record") if record else tr("menu.best", {"time": Run.clock(best)})
    $Hero/Model.play("wave")
    hero.facing = 0.0
    # the light goes up, and then the day
    var f = Flux.new()
    f.go($Lighthouse/Lamp, "energy", 1.5, 1.2)
    f.go($Lighthouse/Bulb, "color", "#ffe8a8", 1.2)
    f.go($Lighthouse/Bulb, "glow", 1.0, 1.2)
    f.then().go($Sky, "top", "#5f8fd8", 3.5)
    f.go($Sky, "bottom", "#ffd3a8", 3.5)
    f.go($Sky, "ambient", 0.55, 3.5)
    f.go($Moon, "color", "#ffe2b8", 3.5)
    f.go($Moon, "energy", 1.0, 3.5)
    f.then().call(self.show_end)

func show_end():
    $UI/End.open()

func _process(delta):
    if Input.is_action_just_pressed("pause"):
        pause()
    if hint_for > 0:
        hint_for -= delta
        if hint_for <= 0:
            $UI/Hint.visible = false
    for s in $Sparks.get_children():
        s.rotation = Vec3(0, Game.time * 110, 0)
    if back <= 0:
        look = look.lerp(hero.position, min(delta * 7, 1))
    if ended:
        turn += delta
        $Camera.orbit($Lighthouse.position + Vec3(-5, 3.2, 1), sin(turn * 0.12) * 30, 12, 15)
    else:
        $Camera.orbit(look + Vec3(0, 1.1, -1.2), 0, 31, 10.5)
    $UI/Time.text = Run.clock(time)
