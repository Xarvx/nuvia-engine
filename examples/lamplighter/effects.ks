extends Node2D

# What is seen for a moment: numbers, rings of light, and the smoke of who is gone.

func number(at, n):
    if $Numbers.get_child_count() > 80:
        return
    var l = Label.new()
    l.text = str(round(n))
    l.size = Vec2(40, 0)
    l.align = "center"
    l.font_size = 11
    l.outline = 1
    l.outline_color = "#1a1026"
    l.color = "#fff0c0" if n < 25 else "#ffc050" if n < 60 else "#ff8040"
    l.position = at + Vec2(randf_range(-28, -12), -34)
    $Numbers.add_child(l)
    Flux.new().go(l, "position", l.position + Vec2(0, -14), 0.4).ease("out").then().call(l.queue_free)

func gone(at):
    $Smoke.burst(7, at + Vec2(0, -12), "#8a7ab8")
    $Sparks.burst(4, at + Vec2(0, -12), "#ffd080")

# A ring that opens until it is that big, and goes away.
func ring(at, radius, color, seconds = 0.4):
    var s = Sprite2D.new()
    s.texture = "art/ring.png"
    s.glow = 1.0
    s.modulate = color
    s.position = at
    s.size = Vec2(10, 10)
    add_child(s)
    Flux.new() \
        .go(s, "size", Vec2(radius, radius) * 2, seconds).ease("out") \
        .go(s, "modulate", color + "00", seconds).ease("in") \
        .then().call(s.queue_free)

# A light that goes out.
func flash(at, radius, color, seconds = 0.25):
    var s = Sprite2D.new()
    s.texture = "art/glow.png"
    s.glow = 1.0
    s.modulate = color
    s.position = at
    s.size = Vec2(radius, radius) * 2
    add_child(s)
    Flux.new().go(s, "modulate", color + "00", seconds).then().call(s.queue_free)
