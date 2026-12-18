extends Node2D

# Allocates garbage every frame to exercise the GC: arrays, dicts, strings, callables, short-lived
# nodes with scripts (instances) and tweens. `keep` must survive every collection untouched.
signal ping
var frames = 0
var keep = {"name": "stay", "list": [1, 2, 3]}
var previous = null
var pings = 0

func _ready():
    ping.connect(self.on_ping)

func on_ping():
    pings += 1

func _process(delta):
    frames += 1
    for i in range(200):
        var a = [i, str(i) + "x", {"k": "v" + str(i)}]
        var s = "abc".to_upper() + str(i)
        var parts = "a,b,c".split(",")
    if previous != null:
        previous.died.emit()
        previous.queue_free()
    var blob = Game.instantiate("blob.nscn")
    add_child(blob)
    previous = blob
    var tw = Game.tween(blob, "position", Vec2(10, 10), 0.05)
    tw.finished.connect(self.on_ping)
    ping.emit()
    if frames % 100 == 0:
        print("frame ", frames, " objects=", Game.gc_objects, " collections=", Game.gc_collections, " keep=", keep["name"], keep["list"][2], " pings=", pings)
