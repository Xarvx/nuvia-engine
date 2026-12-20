extends Node2D

var coins: int = 0

# A command of the game: type `give 5` in the Konsole. It works in debug and, if the developer
# turned the Konsole on for releases (konsole = on), in release too. With the Konsole off it is ignored.
func give(args):
    if args.size() == 0:
        Konsole.print("usage: give <n>")
        return
    coins += int(args[0])
    Konsole.print("coins:", coins)

func _ready():
    Konsole.register("give", give, "add coins: give <n>")
    Konsole.print("Konsole enabled:", Konsole.enabled)
    # Konsole.run("tree")        # run a command from code
    # Konsole.open()             # open it from code
