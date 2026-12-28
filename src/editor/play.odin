package editor

import "core:fmt"
import "core:os"
import "../engine"

// The game started from the editor and the exporter: each one is a process of its own, and what it says goes to a file that the
// console shows (console.odin). What the editor and the game tell each other is in live.odin and debugger.odin.

@(private = "file")
Exporting :: struct { on: bool, process: os.Process, file: ^os.File, platform: string }
@(private = "file")
xp: Exporting

// A file of `.nuvia`, where the editor keeps what is only of this computer.
own_file :: proc(name: string) -> string { return fmt.tprintf("%s/.nuvia/%s", ed.project_dir, name) }

// That folder can be thrown away at any time: it is made again. No repository takes it, whatever the project's own .gitignore says.
own_dir :: proc() {
	if os.exists(own_file(".gitignore")) { return }
	os.make_directory_all(own_file(""))
	engine.write_file(own_file(".gitignore"), transmute([]byte)string("*\n"))
}

// Writes one of them.
own_write :: proc(name, text: string) -> bool {
	own_dir()
	return engine.write_file_whole(own_file(name), transmute([]byte)text)
}

// The handle must be inheritable: the child process writes in it.
@(private = "file")
log_open :: proc(path: string) -> (f: ^os.File, ok: bool) {
	own_dir()
	err: os.Error
	f, err = os.open(path, {.Write, .Create, .Trunc, .Inheritable}, os.Permissions_Default)
	return f, err == nil
}

// Runs the game, again if it was running. `scene` = a scene file to start from; main = the project's main scene; neither = the
// open scene.
play :: proc(scene := "", main := false) {
	if !save_all() { return } // it would not be what is seen here
	if ed.playing { stop_play() }
	sound_stop()
	target := scene != "" ? scene : ed.scene_path
	f, opened := log_open(own_file("play.log"))
	if !opened { set_status("cannot create log file"); return }
	ed.paused = false
	live_reset()
	dbg_reset()
	dbg_save_breaks()
	tell_game()
	command := make([dynamic]string, context.temp_allocator)
	append(&command, ed.exe_path, "run", ed.project_dir, "--control", own_file("control"))
	if !main { append(&command, "--scene", target) }
	p, err := os.process_start({command = command[:], stdout = f, stderr = f})
	if err != nil { os.close(f); set_status("cannot start the game"); return }
	ed.proc_, ed.log_file, ed.playing = p, f, true
	output_from(own_file("play.log"))
	set_status("Playing %s", main ? engine.g.project.main_scene : target)
}

stop_play :: proc() {
	if !ed.playing { return }
	log_event(.Info, "Game stopped")
	_ = os.process_kill(ed.proc_)
	_, _ = os.process_wait(ed.proc_)
	finish_play(0)
}

// What the game is told all the time: whether it goes on, and whether somebody is looking at its nodes.
tell_game :: proc() { own_write("control", fmt.tprintf("%s%s", ed.paused ? "pause" : "run", live.watching ? " tree" : "")) }

toggle_pause :: proc() {
	if !ed.playing { return }
	ed.paused = !ed.paused
	tell_game()
	set_status(ed.paused ? "Game paused" : "Game resumed")
}

@(private = "file")
finish_play :: proc(code: int) {
	ed.playing, ed.paused = false, false
	dbg_reset()
	live_reset()
	os.close(ed.log_file)
	ed.log_file = nil
	output_look()
	output_add(code == 0 ? T("-- game finished --") : fmt.tprintf(T("-- the game has failed (%s) --"), exit_name(code)))
}

// The numbers of Windows are known as 0xC0000005.
@(private = "file")
exit_name :: proc(code: int) -> string { return code > 255 || code < 0 ? fmt.tprintf("0x%X", u32(code)) : fmt.tprintf("%d", code) }

// Every frame, and also while the editor sleeps: what comes from the game and from the exporter. true = there is something to show.
poll_outside :: proc() -> (news: bool) {
	if !ed.playing && !xp.on { return }
	news = output_poll()
	if ed.playing {
		news |= dbg_poll()
		news |= live_poll()
		if state, err := os.process_wait(ed.proc_, 0); err == nil && state.exited { finish_play(state.exit_code); news = true }
	}
	if !xp.on { return }
	state, err := os.process_wait(xp.process, 0)
	if err != nil || !state.exited { return }
	xp.on = false
	os.close(xp.file)
	if !ed.playing || state.exit_code != 0 { output_from(own_file("export.log")); output_look() }
	set_status(state.exit_code == 0 ? "Exported for %s (see Output)" : "Export for %s FAILED (see Output)", xp.platform)
	return true
}

// How long the editor may sleep, in ms, before it looks at them again.
outside_every :: proc() -> u32 {
	if ed.playing && dbg.answered { return 10 } // a step is on its way
	return ed.playing || xp.on ? 50 : 1000
}

// Exports the open project, while the editor goes on. try: a game to try, in the phone that is plugged in. key: for Google Play, signed
// with it (shop.odin); its password goes where only the exporter sees it. new: that key has to be made.
export_platform :: proc(platform: string, key := "", pass := "", new := false, try := false) {
	if xp.on { set_status("It is still exporting for %s", xp.platform); return }
	if !save_all() { return }
	command := make([dynamic]string, context.temp_allocator)
	append(&command, ed.exe_path, "export", platform, ed.project_dir)
	if try { append(&command, "--debug", "--install") }
	surroundings: []string // none = those of the editor
	if key != "" {
		append(&command, "--aab", "--key", key)
		if new { append(&command, "--key-new") }
		all, _ := os.environ(context.temp_allocator)
		list := make([dynamic]string, context.temp_allocator)
		append(&list, ..all)
		append(&list, fmt.tprintf("%s=%s", KEY_PASS, pass))
		surroundings = list[:]
	}
	f, opened := log_open(own_file("export.log"))
	if !opened { set_status("cannot create export log"); return }
	p, err := os.process_start({command = command[:], env = surroundings, stdout = f, stderr = f})
	if err != nil { os.close(f); set_status("cannot start the exporter"); return }
	xp.on, xp.process, xp.file = true, p, f
	engine.set_text(&xp.platform, key != "" ? "Google Play" : platform)
	if !ed.playing { output_from(own_file("export.log")) }
	ed.console_tab = .Output
	set_status("Exporting for %s...", xp.platform)
}
