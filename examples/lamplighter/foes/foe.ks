extends Shape2D

# Whoever comes out of the dark. They all do the same, go for the lamplighter; what is different in each one is in its scene.

@export var hp: float = 10.0
@export var speed: float = 36.0
@export var harm: float = 5.0
@export var worth: int = 1            # what the drop that it leaves is worth
@export var boss: bool = false

var slow = 0.0                        # seconds that are left of going at half its speed

func _ready():
    $Sprite.frame = randi_range(0, $Sprite.hframes - 1) # so that they do not all move at once
    $Sprite.playing = true

func _physics_process(delta):
    var hero = Run.hero
    var to = hero.position - position
    var far = to.length()
    if far > 560 and not boss:
        position = Run.night.around() # he left it behind: it comes from another side
        return
    var want = to / max(far, 1) * speed
    if slow > 0:
        slow -= delta
        want *= 0.5
    velocity += (want - velocity) * min(delta * 7, 1) # little by little, so that a push is seen
    $Sprite.flip = to.x < 0
    if far < size.x / 2 + 9:
        hero.hurt(harm)

func hurt(damage, from = null, push = 0.0):
    if hp <= 0:
        return
    hp -= damage
    Run.night.hit(self, damage)
    if from and not boss:
        velocity += (position - from).normalized() * push
    if hp <= 0:
        Run.night.fallen(self)
        queue_free()
        return
    $Sprite.fill = "#fff0d8a0"
    Game.tween($Sprite, "fill", "#fff0d800", 0.15)
