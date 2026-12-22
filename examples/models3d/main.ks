extends Node

# Mesh3D.model draws a .glb, .gltf or .obj file, and Mesh3D.texture puts a picture on any mesh.
# Static models are solid triangle by triangle (you can walk into the house); dynamic ones roll like their outline.

func _ready():
    var spots = [Vec2(-9, -3), Vec2(-7, 4), Vec2(7, -6), Vec2(9, 2), Vec2(-4, -13), Vec2(4, -14), Vec2(12, -10), Vec2(-13, -9)]
    for i in range(len(spots)):
        var tree = Mesh3D.new()
        tree.model = "tree.obj"
        var ground = Physics3D.raycast(Vec3(spots[i].x, 20, spots[i].y), Vec3(spots[i].x, -20, spots[i].y))
        tree.position = ground.position if ground != null else Vec3(spots[i].x, 0, spots[i].y)
        tree.rotation = Vec3(0, i * 77, 0)
        tree.size = Vec3(1, 1, 1) * (1.0 + (i % 3) * 0.2)
        add_child(tree)
    for i in range(6):
        var thing = Mesh3D.new()
        if i % 2 == 0:
            thing.texture = "crate.png"
        else:
            thing.model = "rock.obj"
            thing.color = "#a9a7a0"
        thing.body = "dynamic"
        thing.position = Vec3(4 + (i % 3) * 0.3, 0.6 + i * 1.1, 2)
        thing.rotation = Vec3(0, i * 20, 0)
        add_child(thing)

func _process(delta):
    var hero = get_node("Hero")
    get_node("Camera").orbit(hero.position + Vec3(0, 1.4, 0), 0, 24, 11)

func _physics_process(delta):
    var hero = get_node("Hero")
    var dir = Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down")
    hero.velocity = Vec3(dir.x * 5, hero.velocity.y, dir.y * 5)
    if Input.is_action_just_pressed("ui_accept"):
        hero.jump(7)
