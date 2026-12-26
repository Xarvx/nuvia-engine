extends Node2D

# A column of buttons for the finger, the mouse, the keyboard and the gamepad. Tells which one was used: chosen("Play").

signal chosen(name)

const PLAIN = "#5a628f"
const PICKED = "#e0a040"

var buttons = []
var index = 0
var held = null
var stick = 0

func _ready():
    for n in get_children():
        if typeof(n) == "TouchButton":
            buttons.append(n)

func open():
    visible = true
    index = 0
    held = null

func shown():
    var out = []
    for b in buttons:
        if b.visible:
            out.append(b)
    return out

func _process(delta):
    if not visible:
        return
    var list = shown()
    var step = 0
    var v = Input.get_axis("ui_up", "ui_down")
    var way = 1 if v > 0.5 else (-1 if v < -0.5 else 0)
    if way != stick:
        step = way
    stick = way
    if step != 0:
        index = (index + step + list.size()) % list.size()
        Audio.play("sounds/click.wav", 0.5)
    index = min(index, list.size() - 1)
    for i in list.size():
        list[i].color = PICKED if i == index else PLAIN
        if list[i].down:
            index = i
            if held == null:
                held = list[i]
    # like any button: it counts when the finger lifts
    if held != null and not held.down:
        var name = held.name
        held = null
        pick(name)
    elif held == null and Input.is_action_just_pressed("ui_accept"):
        pick(list[index].name)

func pick(name):
    Audio.play("sounds/click.wav")
    chosen.emit(name)
