extends Node2D

# What is said at the edges of the screen. It asks the night, and the night does not know what it looks like.

var watched = null           # the foe whose life is seen below
var full = 1.0               # and how much it had

func _process(_delta):
    var night = Run.night
    $Clock.text = Run.lasted(night.time) if Run.endless else Run.clock(night.time)
    if watched:
        $Boss/Left.size.x = 240 * watched.hp / full
    $Boss.visible = watched != null
    var at = way_to_light()
    $Arrow.visible = at != null
    if at != null:
        $Arrow.position = at.limit(150) + Vec2(320, 180)
        $Arrow.rotation = at.angle()

func boss(foe):
    watched = foe
    full = foe.hp

# From him to the nearest lamp that is out, if it is not on the screen.
func way_to_light():
    var best = null
    for lamp in $../Field/Lamps.get_children():
        if lamp.lit <= 0:
            var to = lamp.position - Run.hero.position
            if best == null or to.length() < best.length():
                best = to
    if best != null and (abs(best.x) > 300 or abs(best.y) > 160):
        return best
    return null

func show_all():
    var night = Run.night
    $Learnt/Done.size.x = 640 * min(night.xp / night.need(), 1)
    $Level.text = tr("hud.level", {"n": night.level})
    show_kills()

func show_kills():
    $Kills.text = str(Run.night.kills)

# What he carries, in small.
func show_carried():
    for old in $Carried.get_children():
        old.queue_free()
    var weapons = 0
    var helps = 0
    for id in Run.hero.levels:
        var s = AnimatedSprite2D.new()
        s.texture = "art/small.png"
        s.hframes = 4
        s.vframes = 4
        s.frame = Things.about(id).icon
        if id in Things.WEAPONS:
            s.position = Vec2(weapons * 18, 0)
            weapons += 1
        else:
            s.position = Vec2(helps * 18, 18)
            helps += 1
        $Carried.add_child(s)

func say(text):
    $Said.text = text
    $Said.color = "#ffe0a0"
    Flux.new().wait(2.2).go($Said, "color", "#ffe0a000", 0.8)
