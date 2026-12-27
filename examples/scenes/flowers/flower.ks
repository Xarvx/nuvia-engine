extends Node2D

## How far it leans to each side, in degrees.
@export var sway: float = 5.0

var time = 0.0

func _ready():
    time = position.x * 0.02 # so that they do not all lean at once

func _process(delta):
    time += delta
    rotation = sin(time * 2.0) * sway
