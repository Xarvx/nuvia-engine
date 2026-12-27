#+build !windows
package editor

import "core:os"

// What is asked of the system (Linux and macOS): to open a file with its program, to show it in its folder, to throw it away.

HAS_BIN :: false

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

throw_away :: proc(rel: string) -> bool { return os.remove_all(project_path(rel)) == nil }
