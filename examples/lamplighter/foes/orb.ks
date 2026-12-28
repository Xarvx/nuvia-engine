extends Zone2D

var velocity = Vec2(0, 0)
var last = 6.0

func _ready():
    body_entered.connect(self.on_found)

func _physics_process(delta):
    position += velocity * delta
    last -= delta
    if last <= 0:
        queue_free()

func on_found(hero):
    hero.hurt(18)
    queue_free()
