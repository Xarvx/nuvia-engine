package main

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "editor"
import "engine"
import ks "kscript"

USAGE :: `Nuvia Engine %s

Usage:
  nuvia edit [project_dir]           Open the visual editor
  nuvia run [project_dir]            Run a project (default: current folder)
        [--scene <file.nscn>]
  nuvia new <dir> [name]             Create a new project from the starter template
  nuvia check <file.ks | dir>        Syntax-check KScript files
  nuvia export <platform> [dir]      Export a project. Platforms: windows, linux, macos, android
        [-o <out_dir>] [--install]       (--install: android only, adb install + launch)
  nuvia templates install <platform|all>   Download export templates (windows, linux, macos, android)
  nuvia fonts install <ja|ko|zh|tc|all>       Download the CJK fonts the editor needs to be shown in Japanese/Chinese/Korean
  nuvia version                      Print version
`

main :: proc() {
	exe := os.args[0]

	// An exported game is just this binary with a pack appended (or next to it).
	if engine.vfs_mount_embedded(exe) {
		if !engine.init() { os.exit(1) }
		ok := engine.run()
		engine.shutdown()
		if !ok { os.exit(1) }
		return
	}

	args := os.args[1:]
	if len(args) == 0 { fmt.printf(USAGE, engine.ENGINE_VERSION); return }

	switch args[0] {
	case "version", "--version", "-v":
		fmt.println(engine.ENGINE_NAME, engine.ENGINE_VERSION)
	case "edit":
		dir := len(args) > 1 ? args[1] : "" // no folder: the welcome screen (the editor never opens a project by itself)
		if dir == "" { editor.welcome_run(exe) } else { editor.run(exe, dir) }
	case "run":
		dir := "."
		scene := ""
		control := ""
		for i := 1; i < len(args); i += 1 {
			if args[i] == "--scene" && i + 1 < len(args) { scene = args[i + 1]; i += 1 }
			else if args[i] == "--control" && i + 1 < len(args) { control = args[i + 1]; i += 1 }
			else { dir = args[i] }
		}
		engine.vfs_mount_dir(dir)
		if !engine.init() { os.exit(1) }
		if scene != "" { engine.g.project.main_scene = scene }
		engine.g.control_path = control
		ok := engine.run()
		engine.shutdown()
		if !ok { os.exit(1) }
	case "new":
		if len(args) < 2 { fmt.eprintln("usage: nuvia new <dir> [name]"); os.exit(2) }
		empty := false
		for a in args[1:] { if a == "--empty" { empty = true } }
		pname := len(args) > 2 && args[2] != "--empty" ? args[2] : filepath.base(args[1])
		if !new_project(args[1], pname, empty) { os.exit(1) }
	case "check":
		if len(args) < 2 { fmt.eprintln("usage: nuvia check <file.ks | dir>"); os.exit(2) }
		if !check_path(args[1]) { os.exit(1) }
	case "templates":
		if len(args) < 3 || args[1] != "install" { fmt.eprintln("usage: nuvia templates install <windows|linux|macos|android|all>"); os.exit(2) }
		if !templates_install(args[2], filepath.dir(exe)) { os.exit(1) }
	case "fonts":
		if len(args) < 3 || args[1] != "install" { fmt.eprintln("usage: nuvia fonts install <ja|ko|zh|tc|all>"); os.exit(2) }
		if !fonts_install(args[2], filepath.dir(exe)) { os.exit(1) }
	case "export":
		if len(args) < 2 { fmt.eprintln("usage: nuvia export <windows|linux|android> [dir] [-o out]"); os.exit(2) }
		dir, out, install, debug := ".", "", false, false
		rest := args[2:]
		for i := 0; i < len(rest); i += 1 {
			if rest[i] == "-o" && i + 1 < len(rest) { out = rest[i + 1]; i += 1 }
			else if rest[i] == "--install" { install = true }
			else if rest[i] == "--debug" { debug = true }
			else { dir = rest[i] }
		}
		if out == "" { out = fmt.tprintf("%s/export/%s", dir, args[1]) }
		if !export_project(args[1], dir, out, exe, install, debug) { os.exit(1) }
	case:
		fmt.eprintfln("unknown command '%s'", args[0])
		fmt.printf(USAGE, engine.ENGINE_VERSION)
		os.exit(2)
	}
}

check_path :: proc(path: string) -> bool {
	ok_all := true
	check_file :: proc(p: string) -> bool {
		data, ok := engine.read_file(p)
		if !ok { fmt.eprintfln("cannot read %s", p); return false }
		_, err := ks.parse_script(string(data), p)
		if err != "" { fmt.eprintln(err); return false }
		fmt.printfln("ok  %s", p)
		return true
	}
	if strings.has_suffix(path, ".ks") { return check_file(path) }
	infos, err := os.read_all_directory_by_path(path, context.temp_allocator)
	if err != nil { fmt.eprintfln("cannot read directory %s", path); return false }
	for info in infos {
		full, _ := filepath.join({path, info.name}, context.temp_allocator)
		if info.type == .Directory { if !strings.has_prefix(info.name, ".") && !check_path(full) { ok_all = false } }
		else if strings.has_suffix(info.name, ".ks") { if !check_file(full) { ok_all = false } }
	}
	return ok_all
}

// `empty`: only project.nuvia and a main scene with one empty Node2D (no example script, no player).
new_project :: proc(dir, name: string, empty := false) -> bool {
	if os.exists(fmt.tprintf("%s/project.nuvia", dir)) { fmt.eprintln("project already exists there"); return false }
	os.make_directory_all(dir)
	files := [][2]string{
		{"project.nuvia", fmt.tprintf("name = \"%s\"\nmain_scene = \"main.nscn\"\nwidth = 1280\nheight = 720\n", name)},
		{"main.nscn", empty ? EMPTY_SCENE : STARTER_SCENE},
		{"main.ks", STARTER_SCRIPT},
	}
	if empty { files = files[:2] }
	for f in files {
		if !engine.write_file(fmt.tprintf("%s/%s", dir, f[0]), transmute([]byte)f[1]) { fmt.eprintfln("cannot write %s", f[0]); return false }
	}
	fmt.printfln("Created project '%s' in %s\nRun it with: nuvia run %s", name, dir, dir)
	return true
}

EMPTY_SCENE :: `[Node2D] Main
`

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
