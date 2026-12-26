extends Mesh3D

# A platform that goes and comes back. body = "kinematic": whoever stands on it goes along.

@export var travel: Vec3 = Vec3(5, 0, 0)
@export var seconds: float = 3.0
@export var rest: float = 1.0

var start
var time = 0.0

func _ready():
    start = position

func _physics_process(delta):
    time += delta
    var round_trip = 2 * (seconds + rest)
    var t = time - floor(time / round_trip) * round_trip
    var k = 0.0
    if t < rest:
        k = 0.0
    elif t < rest + seconds:
        k = (t - rest) / seconds
    elif t < 2 * rest + seconds:
        k = 1.0
    else:
        k = 1 - (t - 2 * rest - seconds) / seconds
    k = k * k * (3 - 2 * k)
    position = start + travel * k
