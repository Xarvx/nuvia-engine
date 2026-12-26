extends Node

# A model with animations plays them by name: play("run") changes to it smoothly, play_once("jump") goes back by itself.
# A node inside the model with bone = "hand.R" moves with that bone: the sword, the hat and the backpack here.

var facing = 0.0

func _ready():
    print("animations: ", $Hero/Model.animations)
    print("bones: ", $Hero/Model.bones)
    $Hero/Model.animation_finished.connect(self.on_finished)

func on_finished():
    print("done: ", $Hero/Model.animation, " is back")

func _physics_process(delta):
    var hero = $Hero
    var model = $Hero/Model
    var dir = Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down")
    var speed = 1.6 if Input.is_action_pressed("walk") or dir.length() < 0.6 else 4.5
    hero.velocity = Vec3(dir.x * speed, hero.velocity.y, dir.y * speed)
    if dir.length() > 0.1:
        # models look along +Z
        var turn = rad_to_deg(atan2(dir.x, dir.y)) - facing
        while turn > 180:
            turn -= 360
        while turn < -180:
            turn += 360
        facing += turn * min(delta * 12, 1)
        model.rotation = Vec3(0, facing, 0)
        model.play("run" if speed > 2 else "walk")
    else:
        model.play("idle")
    if Input.is_action_just_pressed("ui_accept") and hero.jump(6.5):
        model.play_once("jump", 0.1)
    if Input.is_action_just_pressed("wave"):
        model.play_once("wave")
    if Input.is_action_just_pressed("swap"):
        var sword = $Hero/Model/Sword
        sword.bone = "hand.L" if sword.bone == "hand.R" else "hand.R"
        sword.position = Vec3(-sword.position.x, sword.position.y, sword.position.z)

func _process(delta):
    $Camera.orbit($Hero.position + Vec3(0, 1.1, 0), 0, 18, 6.5)
