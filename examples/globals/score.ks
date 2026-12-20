extends Node

# Autoload: lives for the whole game, reachable from any script as `Score`.
var points: int = 0

func add(n: int):
    points += n
    print("score: ", points)
