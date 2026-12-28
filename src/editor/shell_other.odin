#+build !windows
package editor

import "core:fmt"
import "core:os"
import "core:strings"
import "core:time"
import "../engine"

// What is asked of the system (Linux and macOS): to open a file with its program, to show it in its folder, to throw it away.

_ :: strings // Linux
_ :: time

HAS_BIN :: true // what is thrown away can be taken back

@(private = "file")
ask :: proc(command: []string) -> bool {
	p, err := os.process_start(os.Process_Desc{command = command})
	if err != nil { return false }
	_, _ = os.process_wait(p, 0)
	return true
}

when ODIN_OS == .Darwin { OPENER :: "open" } else { OPENER :: "xdg-open" }

open_external :: proc(rel: string) { if !ask({OPENER, project_path(rel)}) { set_status("cannot open %s", rel) } }

show_in_system :: proc(rel: string) {
	when ODIN_OS == .Darwin { done := ask({OPENER, "-R", project_path(rel)}) } else { done := ask({OPENER, project_path(parent_dir(rel))}) }
	if !done { set_status("cannot open %s", rel) }
}

// A file or a folder, with all it has: to the bin of the desktop, or it stays where it is. What is in another disk has its
// own bin there, which only `gio` knows how to find.
throw_away :: proc(path: string) -> bool {
	full, err := os.get_absolute_path(path, context.temp_allocator)
	if err != nil || !os.exists(full) { return false }
	name := base_name(full)
	free_name :: proc(folder, name: string) -> string { // there may be another one with that name
		for i in 1 ..< 1000 {
			other := i == 1 ? name : fmt.tprintf("%s %d", name, i)
			if !os.exists(fmt.tprintf("%s/%s", folder, other)) { return other }
		}
		return ""
	}
	when ODIN_OS == .Darwin {
		bin := fmt.tprintf("%s/.Trash", engine.home_dir())
		as := free_name(bin, name)
		return as != "" && os.rename(full, fmt.tprintf("%s/%s", bin, as)) == nil
	} else {
		state, _, _, problem := os.process_exec(os.Process_Desc{command = {"gio", "trash", full}}, context.temp_allocator)
		if problem == nil && state.exit_code == 0 { return true }
		// https://specifications.freedesktop.org/trash-spec: the thing in files/, and in info/ where it was
		data := os.get_env("XDG_DATA_HOME", context.temp_allocator)
		if data == "" { data = fmt.tprintf("%s/.local/share", engine.home_dir()) }
		files, info := fmt.tprintf("%s/Trash/files", data), fmt.tprintf("%s/Trash/info", data)
		os.make_directory_all(files)
		os.make_directory_all(info)
		as := free_name(files, name)
		if as == "" { return false }
		sb := strings.builder_make(context.temp_allocator)
		for b in transmute([]byte)full { // as in the address of a page
			switch b {
			case 'a' ..= 'z', 'A' ..= 'Z', '0' ..= '9', '/', '-', '_', '.', '~': strings.write_byte(&sb, b)
			case: fmt.sbprintf(&sb, "%%%02X", b)
			}
		}
		now := time.now()
		y, m, d := time.date(now)
		hour, minute, second := time.clock(now)
		note := fmt.tprintf("%s/%s.trashinfo", info, as)
		if !engine.write_file(note, transmute([]byte)fmt.tprintf("[Trash Info]\nPath=%s\nDeletionDate=%04d-%02d-%02dT%02d:%02d:%02d\n", strings.to_string(sb), y, int(m), d, hour, minute, second)) { return false }
		if os.rename(full, fmt.tprintf("%s/%s", files, as)) == nil { return true }
		os.remove(note)
		return false
	}
}
