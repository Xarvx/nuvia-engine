extends Node2D

# Flux demo. Run with  nuvia run examples/flux --frames 400 : prints PASS/FAIL checks and quits.
var done_seq = false
var calls = 0
var t = 0.0
var checks = 0

func _ready():
    var box = get_node("Box")
    var ball = get_node("Ball")

    # sequence: move + recolor together, wait, then grow with a bounce, then a callback
    var f = Flux.new()
    f.go(box, "position", Vec2(500, 60), 0.5).ease("out_cubic")
    f.go(box, "color", [0.2, 1.0, 0.4, 1.0], 0.5)
    f.then().wait(0.1)
    f.then().go(box, "scale", Vec2(2, 2), 0.3).ease("out_bounce")
    f.call(self.on_call)
    f.finished.connect(self.on_seq_done)

    # loop 4 plays, every other one reversed (yoyo); ends where it started after an even count
    var g = Flux.new()
    g.go(ball, "position", Vec2(400, 200), 0.2).ease("in_out_sine")
    g.loop(4).yoyo()

func on_call():
    calls += 1

func on_seq_done():
    done_seq = true

func check(name, ok):
    checks += 1
    if ok:
        print("PASS ", name)
    else:
        print("FAIL ", name)

func _process(delta):
    t += delta
    if t > 1.5 and checks == 0:
        var box = get_node("Box")
        var ball = get_node("Ball")
        check("sequence finished signal", done_seq)
        check("call step ran once", calls == 1)
        check("box reached x=500", abs(box.position.x - 500.0) < 0.5)
        check("box color is green", abs(box.color[1] - 1.0) < 0.01)
        check("box scaled to 2", abs(box.scale.x - 2.0) < 0.01)
        check("yoyo loop returned to start", abs(ball.position.x - 60.0) < 0.5)
        Game.quit()
