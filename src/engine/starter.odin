package engine

import "core:fmt"
import "core:os"
import "core:strings"

// A project that already works, to change it from there: `nuvia new` and the first screen of the editor.

New_Problem :: enum { None, There_Is_One, Folder, File }

// `empty`: only the settings and a scene with nothing in it. What there already was in the folder stays as it was, and goes in
// `kept`.
project_new :: proc(dir, name: string, empty := false, kept: ^[dynamic]string = nil) -> New_Problem {
	if os.exists(fmt.tprintf("%s/project.nuvia", dir)) { return .There_Is_One }
	if err := os.make_directory_all(dir); err != nil && !os.is_dir(dir) { return .Folder }
	quoted, _ := strings.replace_all(name, "\"", "\\\"", context.temp_allocator)
	files := [][2]string{
		{"main.nscn", empty ? "[Node2D] Main\n" : STARTER_SCENE},
		{"main.ks", empty ? "" : STARTER_SCRIPT},
		{"project.nuvia", fmt.tprintf("name = \"%s\"\nmain_scene = \"main.nscn\"\nwidth = 1280\nheight = 720\n", quoted)}, // the last one: with it there is a project
	}
	for f in files {
		if f[1] == "" { continue }
		path := fmt.tprintf("%s/%s", dir, f[0])
		if os.exists(path) { if kept != nil { append(kept, f[0]) }; continue }
		if !write_file_whole(path, transmute([]byte)f[1]) { return .File }
	}
	return .None
}

@(private = "file")
STARTER_SCENE :: `[Node2D] Main
    script = "main.ks"
    [Camera2D] Camera
    [ColorRect] Player
        size = Vec2(48, 48)
        color = "#4cc9f0"
        position = Vec2(-24, -24)
`

@(private = "file")
STARTER_SCRIPT :: `extends Node2D

var speed: float = 300.0

func _ready():
    print("Hello from KScript!")

func _process(delta):
    var player = get_node("Player")
    var dir = Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down")
    player.position += dir * speed * delta
`
