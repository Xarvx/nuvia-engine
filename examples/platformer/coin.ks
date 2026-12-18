extends Area2D

func _ready():
    body_entered.connect(self.on_body_entered)

func on_body_entered(body):
    print("coin picked by ", body.name)
    Audio.play("jump.wav", 0.4)
    queue_free()
