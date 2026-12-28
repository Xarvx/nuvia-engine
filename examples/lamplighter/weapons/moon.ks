extends Zone2D

var velocity = Vec2(0, 0)
var damage = 14.0
var age = 0.0

func _ready():
    body_entered.connect(self.on_found)

func _physics_process(delta):
    var to = Run.hero.position + Vec2(0, -14) - position
    age += delta
    velocity += to.normalized() * 520 * delta
    if age > 0.7:
        velocity = to.normalized() * velocity.length() # it is on its way back: it does not go around him
    position += velocity * delta
    rotation += 900 * delta
    if age > 0.7 and to.length() < 16 or age > 4:
        queue_free()

func on_found(foe):
    foe.hurt(damage, position - velocity, 80)
