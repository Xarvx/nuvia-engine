package engine

import "base:intrinsics"
import "core:fmt"
import "core:mem"
import "core:os"
import "core:path/filepath"
import "core:strings"
import SDL "vendor:sdl2"

// This program as a game. An exported one is the runtime of its system (an export template, which on Windows can be nuvia.exe
// itself) with the pack of its files: inside the program on Windows, in game.npk elsewhere.

RUNTIME_LEVEL :: 2 // goes up when what is made with this Nuvia may not work in the runtime of the one before

// It is in the bytes of every runtime. The exporter looks for it there: it tells how new the runtime is, and in it the
// runtime is told where its pack is.
Runtime_Mark :: struct {
	name:            [16]u8,
	level:           u64le,
	quick:           u64le, // 1 = it was built with -Release
	pack, pack_size: u64le, // where the pack is in the file of the program; 0 = it has none
}

@(private = "file")
mark := Runtime_Mark{name = "NUVIA RUNTIME :)", level = RUNTIME_LEVEL, quick = u64le(ODIN_OPTIMIZATION_MODE > .Minimal)}

// Of the program that is running. (Nobody changes it while it runs, but the exporter did in its file.)
runtime_mark :: proc() -> Runtime_Mark { return intrinsics.volatile_load(&mark) }

// The mark in the bytes of a runtime. at = -1: it is from before there were marks.
runtime_mark_find :: proc(program: []byte) -> (m: Runtime_Mark, at: int) {
	name := mark.name
	at = strings.index(string(program), string(name[:]))
	if at < 0 || at + size_of(Runtime_Mark) > len(program) { return {level = 1, quick = 1}, -1 }
	mem.copy(&m, &program[at], size_of(m))
	return
}

runtime_mark_put :: proc(program: []byte, at: int, m: Runtime_Mark) {
	m := m
	mem.copy(&program[at], &m, size_of(m))
}

INCOMPLETE :: "part of this game is missing or damaged: it has to be downloaded or copied again"

// Finds the files of the game that this program is. A `problem` = it is a game, but it cannot be played.
mount_game :: proc(exe: string) -> (is_game: bool, problem: string) {
	if m := runtime_mark(); m.pack != 0 {
		data, ok := map_file(exe)
		if !ok || u64(m.pack) > u64(len(data)) || u64(m.pack_size) > u64(len(data)) - u64(m.pack) { return true, INCOMPLETE }
		if !vfs_mount_pack(data[m.pack:][:m.pack_size]) { return true, INCOMPLETE }
		return true, ""
	}
	dir := filepath.dir(exe)
	for place in ([]string{"game.npk", "../Resources/game.npk"}) { // beside it, or where it goes in an .app of macOS
		data, ok := map_file(fmt.tprintf("%s/%s", dir, place))
		if ok { return true, vfs_mount_pack(data) ? "" : INCOMPLETE }
	}
	return
}

// Plays what is mounted, from beginning to end. False = it could not start.
play :: proc(scene := "", control := "") -> (ok: bool) {
	ok = init()
	if ok {
		if scene != "" { set_text(&g.project.main_scene, scene) }
		g.control_path = control
		ok = run()
		if !ok { cannot_start("its first scene cannot be opened") }
	}
	shutdown()
	return
}

// Whoever plays a game does not see the texts of a terminal: they are told in a window of the system.
cannot_start :: proc(format: string, args: ..any) {
	why := fmt.tprintf(format, ..args)
	fmt.eprintfln("error: %s", why)
	is_game := vfs.pack != nil || runtime_mark().pack != 0 || ODIN_PLATFORM_SUBTARGET == .Android
	if !is_game { return } // it is being developed
	if os.get_env("NUVIA_HIDDEN", context.temp_allocator) != "" { return }
	name := g != nil && g.project.name != "" ? g.project.name : "Nuvia"
	text := strings.clone_to_cstring(fmt.tprintf("The game cannot start: %s.", why), context.temp_allocator)
	SDL.ShowSimpleMessageBox(SDL.MESSAGEBOX_ERROR, strings.clone_to_cstring(name, context.temp_allocator), text, g != nil ? g.window : nil)
}
