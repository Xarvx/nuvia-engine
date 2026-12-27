package nuvia_android

// Android runtime entry. Built as libmain.so (see build.ps1 -Template android); SDL's SDLActivity loads it and
// calls SDL_main on its own thread. The game pack is `assets/game.npk` inside the APK.

import "base:runtime"
import "core:c"
import "core:fmt"
import "core:thread"
import SDL "vendor:sdl2"
import "../engine"

foreign import liblog "system:log"
foreign liblog {
	__android_log_write :: proc(prio: c.int, tag: cstring, text: cstring) -> c.int ---
}

foreign import libc "system:c"
foreign libc {
	pipe :: proc(fds: ^[2]c.int) -> c.int ---
	dup2 :: proc(old, new: c.int) -> c.int ---
	read :: proc(fd: c.int, buf: rawptr, n: c.size_t) -> c.ssize_t ---
}

ANDROID_LOG_INFO  :: 4
ANDROID_LOG_ERROR :: 6

pipe_read_fd: c.int

// stdout/stderr go nowhere on Android: send them to logcat (tag "Nuvia") through a pipe + reader thread.
redirect_stdio_to_logcat :: proc() {
	fds: [2]c.int
	if pipe(&fds) != 0 { return }
	dup2(fds[1], 1)
	dup2(fds[1], 2)
	pipe_read_fd = fds[0]
	thread.create_and_start(proc() {
		buf: [1024]u8
		line: [dynamic]u8
		for {
			n := read(pipe_read_fd, &buf[0], len(buf))
			if n <= 0 { return }
			for b in buf[:n] {
				if b == '\n' || len(line) >= 900 {
					append(&line, 0)
					__android_log_write(ANDROID_LOG_INFO, "Nuvia", cstring(raw_data(line)))
					clear(&line)
				} else if b != '\r' { append(&line, b) }
			}
		}
	})
}

// Reads assets/game.npk through SDL's RWops (relative paths resolve to the APK assets on Android).
load_pack :: proc() -> []byte {
	rw := SDL.RWFromFile("game.npk", "rb")
	if rw == nil { return nil }
	defer SDL.RWclose(rw)
	size := SDL.RWsize(rw)
	if size <= 0 { return nil }
	data := make([]byte, int(size))
	if SDL.RWread(rw, raw_data(data), 1, uint(size)) != uint(size) { delete(data); return nil }
	return data
}

@(export, link_name = "SDL_main")
sdl_main :: proc "c" (argc: c.int, argv: [^]cstring) -> c.int {
	context = runtime.default_context()
	redirect_stdio_to_logcat()
	fmt.println("Nuvia", engine.ENGINE_VERSION, "starting (Android)")

	pack := load_pack()
	if pack == nil || !engine.vfs_mount_pack(pack) {
		fmt.eprintln("error: assets/game.npk missing or invalid")
		return 1
	}
	if !engine.init() { return 1 }
	ok := engine.run()
	engine.shutdown()
	return ok ? 0 : 1
}
