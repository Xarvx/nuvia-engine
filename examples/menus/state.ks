extends Node

# What is not lost from one scene to the next (autoload.State in project.nuvia).

var level = 0

func reached():
    return Save.get("reached", 1)

func play(n):
    level = n
    Game.change_scene("level.nscn")

func won():
    Save.set("reached", min(max(reached(), level + 1), 8))
