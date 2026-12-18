extends Node2D

signal died
var data = [1, 2, 3]
var label = "blob"

func _ready():
    died.connect(self.on_died)

func on_died():
    label = label + "!"
