package command

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "../engine"

// `nuvia new`: a project that already works, to change it from there. The editor uses it too (editor/welcome.odin).

@(private)
new_command :: proc(c: Call) -> bool {
	name := ""
	if len(c.words) > 1 { name = strings.trim_space(c.words[1]) } else if full, err := os.get_absolute_path(c.words[0], context.temp_allocator); err == nil { name = filepath.base(full) }
	return new_project(c.words[0], name, "--empty" in c.options)
}

// `empty`: only the settings and a scene with nothing in it.
new_project :: proc(dir, name: string, empty := false) -> bool {
	if os.exists(fmt.tprintf("%s/project.nuvia", dir)) { fmt.eprintfln("there is already a project in %s", dir); return false }
	if err := os.make_directory_all(dir); err != nil && !os.is_dir(dir) { fmt.eprintfln("the folder %s cannot be made (%v)", dir, err); return false }
	quoted, _ := strings.replace_all(name, "\"", "\\\"", context.temp_allocator)
	files := [][2]string{
		{"main.nscn", empty ? "[Node2D] Main\n" : STARTER_SCENE},
		{"main.ks", STARTER_SCRIPT},
		{"project.nuvia", fmt.tprintf("name = \"%s\"\nmain_scene = \"main.nscn\"\nwidth = 1280\nheight = 720\n", quoted)}, // the last one: with it there is a project
	}
	for f in files {
		if empty && f[0] == "main.ks" { continue }
		path := fmt.tprintf("%s/%s", dir, f[0])
		if os.exists(path) { fmt.printfln("%s was already there: it stays as it was", f[0]); continue }
		if !engine.write_file_whole(path, transmute([]byte)f[1]) { fmt.eprintfln("%s cannot be written", path); return false }
	}
	there := strings.index_byte(dir, ' ') < 0 ? dir : fmt.tprintf("\"%s\"", dir)
	fmt.printfln("Project '%s' made in %s\n  nuvia run %s     to play it\n  nuvia edit %s    to open it in the editor", name, dir, there, there)
	return true
}

STARTER_SCENE :: `[Node2D] Main
    script = "main.ks"
    [Camera2D] Camera
    [ColorRect] Player
        size = Vec2(48, 48)
        color = "#4cc9f0"
        position = Vec2(-24, -24)
`

STARTER_SCRIPT :: `extends Node2D

var speed: float = 300.0

func _ready():
    print("Hello from KScript!")

func _process(delta):
    var player = get_node("Player")
    var dir = Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down")
    player.position += dir * speed * delta
`
