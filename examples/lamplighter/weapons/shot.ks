extends Zone2D

# What flies straight, and hurts who it finds.

var velocity = Vec2(0, 0)
var damage = 10.0
var through = 1          # how many it can hurt before it goes out
var last = 1.3           # seconds that it flies

func _ready():
    rotation = velocity.angle()
    body_entered.connect(self.on_found)

func _physics_process(delta):
    position += velocity * delta
    last -= delta
    if last <= 0:
        queue_free()

func on_found(foe):
    foe.hurt(damage, position - velocity, 70)
    through -= 1
    if through == 0:
        queue_free()
