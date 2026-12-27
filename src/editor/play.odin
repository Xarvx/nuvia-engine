package editor

import "core:fmt"
import "core:os"
import "core:strings"
import SDL "vendor:sdl2"
import "../engine"

// The game started from the editor and the exporter: each one is a process of its own, and what it says goes to a file that the
// console shows.

@(private = "file")
Exporting :: struct { on: bool, process: os.Process, file: ^os.File, platform: string }
@(private = "file")
xp: Exporting

// The handle must be inheritable: the child process writes in it.
@(private = "file")
log_open :: proc(path: string) -> (f: ^os.File, ok: bool) {
	err: os.Error
	f, err = os.open(path, {.Write, .Create, .Trunc, .Inheritable}, os.Permissions_Default)
	return f, err == nil
}

@(private = "file")
export_log :: proc() -> string { return fmt.tprintf("%s/.nuvia/export.log", ed.project_dir) }

// Runs the game. `scene` = a scene file to start from; main = the project's main scene; neither = the open scene.
play :: proc(scene := "", main := false) {
	if ed.playing || !save_all() { return } // it would not be what is seen here
	target := scene != "" ? scene : ed.scene_path
	f, opened := log_open(ed.log_path)
	if !opened { set_status("cannot create log file"); return }
	command := make([dynamic]string, context.temp_allocator)
	append(&command, ed.exe_path, "run", ed.project_dir, "--control", ed.control_path)
	if !main { append(&command, "--scene", target) }
	p, err := os.process_start({command = command[:], stdout = f, stderr = f})
	if err != nil { os.close(f); set_status("cannot start the game"); return }
	ed.proc_, ed.log_file = p, f
	ed.playing, ed.paused = true, false
	live_clear()
	dbg_reset()
	dbg_save_breaks()
	engine.remove_file(fmt.tprintf("%s/.nuvia/live_cmd", ed.project_dir))
	write_control("run")
	engine.set_text(&ed.log_text, "")
	set_status("Playing %s", main ? engine.g.project.main_scene : target)
}

stop_play :: proc() {
	if !ed.playing { return }
	log_event(.Info, "Game stopped")
	_ = os.process_kill(ed.proc_)
	_, _ = os.process_wait(ed.proc_)
	finish_play()
}

write_control :: proc(word: string) { engine.write_file(ed.control_path, transmute([]byte)word) }

toggle_pause :: proc() {
	if !ed.playing { return }
	ed.paused = !ed.paused
	write_control(ed.paused ? "pause" : "run")
	set_status(ed.paused ? "Game paused" : "Game resumed")
}

@(private = "file")
finish_play :: proc() {
	ed.playing, ed.paused = false, false
	dbg_reset()
	os.close(ed.log_file)
	ed.log_file = nil
	log_look(ed.log_path)
	engine.set_text(&ed.log_text, fmt.tprintf("%s\n-- game finished --\n", ed.log_text))
	ed.log_scroll = true
}

// Every frame: what the game and the exporter have said, and whether they are over.
poll_play :: proc() {
	if !ed.playing && !xp.on { return }
	now := SDL.GetTicks64()
	if now - ed.log_stamp > 250 { ed.log_stamp = now; log_look(ed.playing ? ed.log_path : export_log()) }
	if ed.playing { if state, err := os.process_wait(ed.proc_, 0); err == nil && state.exited { finish_play() } }
	if !xp.on { return }
	state, err := os.process_wait(xp.process, 0)
	if err != nil || !state.exited { return }
	xp.on = false
	os.close(xp.file)
	if !ed.playing { log_look(export_log()) }
	set_status(state.exit_code == 0 ? "Exported for %s (see Output)" : "Export for %s FAILED (see Output)", xp.platform)
}

// Something of ours is running: the window does not sleep for long.
busy_outside :: proc() -> bool { return ed.playing || xp.on }

// Exports the open project, while the editor goes on.
export_platform :: proc(platform: string) {
	if xp.on { set_status("It is still exporting for %s", xp.platform); return }
	if !save_all() { return }
	f, opened := log_open(export_log())
	if !opened { set_status("cannot create export log"); return }
	p, err := os.process_start({command = []string{ed.exe_path, "export", platform, ed.project_dir}, stdout = f, stderr = f})
	if err != nil { os.close(f); set_status("cannot start the exporter"); return }
	xp.on, xp.process, xp.file = true, p, f
	engine.set_text(&xp.platform, platform)
	if !ed.playing { engine.set_text(&ed.log_text, "") }
	ed.console_tab = 0
	set_status("Exporting for %s...", platform)
}

LOG_SEEN :: 64 << 10 // the end of the output, which is what the console shows

@(private = "file")
log_look :: proc(path: string) {
	f, err := os.open(path)
	if err != nil { return }
	defer os.close(f)
	size, serr := os.file_size(f)
	if serr != nil { return }
	from := max(size - LOG_SEEN, 0)
	if from > 0 { if _, bad := os.seek(f, from, .Start); bad != nil { return } }
	data := make([]byte, int(size - from), context.temp_allocator)
	n, _ := os.read_full(f, data)
	text := string(data[:n])
	if from > 0 { text = text[strings.index_byte(text, '\n') + 1:] } // from the start of a line
	if text == ed.log_text { return }
	engine.set_text(&ed.log_text, text)
	ed.log_scroll = true
}
