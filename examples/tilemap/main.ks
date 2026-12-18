extends Node2D

func _ready():
    var lv = get_node("Level")
    lv.set_cell(14, 9, 2)
    lv.set_cell(14, 8, 2)
    lv.set_cell(3, 7, 3)
    print("cell(14,9)=", lv.get_cell(14, 9), " world_to_map=", lv.world_to_map(Vec2(-100, 100)))
