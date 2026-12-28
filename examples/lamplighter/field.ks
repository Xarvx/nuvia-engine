extends Node2D

# The place: grass, a wood that closes it, stones and trees here and there, and the lamps.

const HALF = 1400.0          # from the middle to the wood
const TILE = 32

func _ready():
    var ground = $../Ground
    for y in range(-56, 56):
        for x in range(-56, 56):
            ground.set_cell(x, y, randi_range(0, 3) if randf() < 0.8 else randi_range(4, 7))
    for side in 4: # what closes it cannot be seen: the trees are only its picture
        var wall = Shape2D.new()
        wall.body = "static"
        wall.color = "#00000000"
        wall.size = Vec2(HALF * 2 + 400, 200)
        wall.position = Vec2(0, HALF + 100).rotated(side * 90)
        wall.rotation = side * 90
        add_child(wall)
    for row in 4:
        for i in range(-30, 31):
            for side in 4:
                var at = Vec2(i * 56 + randf_range(-14, 14), HALF + 14 + row * 46 + randf_range(-10, 10)).rotated(side * 90)
                tree(at, false)
    for i in 150:
        var at = free_place(70)
        if randf() < 0.45:
            tree(at, true)
        else:
            prop(at)
    for y in range(-1, 3):
        for x in range(-1, 3):
            lamp(Vec2(x * 720 - 360 + randf_range(-130, 130), y * 720 - 360 + randf_range(-130, 130)))
    lamp(Vec2(46, -30), true)

# Somewhere that is not too near the middle, where the lamplighter begins.
func free_place(gap):
    while true:
        var at = Vec2(randf_range(-HALF, HALF), randf_range(-HALF, HALF))
        if at.length() > gap:
            return at

func inside(at):
    return Vec2(clamp(at.x, 30 - HALF, HALF - 30), clamp(at.y, 30 - HALF, HALF - 30))

func tree(at, solid):
    picture("art/trees.png", 4, randi_range(0, 3), at, -51, solid, 16)

func prop(at):
    var which = randi_range(0, 9)
    picture("art/props.png", 10, which, at, -15, which in [1, 3, 4, 5, 9], 16)

# Its position is where it touches the ground: with y_sort, that is what says who goes in front.
func picture(file, cells, which, at, up, solid, wide):
    var base = Shape2D.new() if solid else Node2D.new()
    if solid:
        base.shape = "circle"
        base.size = Vec2(wide, wide)
        base.color = "#00000000"
        base.body = "static"
    base.position = at
    var s = AnimatedSprite2D.new()
    s.texture = file
    s.hframes = cells
    s.frame = which
    s.position = Vec2(0, up)
    s.flip = randf() < 0.5
    base.add_child(s)
    $Trees.add_child(base)

func lamp(at, lit = false):
    var l = Game.instantiate("lamp.nscn")
    l.position = inside(at)
    l.start_lit = lit
    $Lamps.add_child(l)
