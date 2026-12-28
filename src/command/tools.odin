package command

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "../engine"

// Programs of others that are needed for something: curl and tar to download, the ones of Android's SDK to make an .apk.
// How they ended is in `exit_code`: in Windows, Odin says `success` of all of them.

// A folder that goes beside nuvia, with what it downloads: "templates", "fonts".
@(private)
beside :: proc(program, folder: string) -> string { return fmt.tprintf("%s/%s", engine.normalize_path(filepath.dir(program)), folder) }

// Runs one and waits for it. What it says is only shown when it fails.
@(private)
run_program :: proc(what: string, command: []string, folder := "") -> bool {
	says, ran, ok := run_program_says(what, command, folder)
	if ran && !ok { fmt.eprintfln("%s: it did not work:\n%s", what, says) }
	return ok
}

// The same, for what it says, also when it does not work. ran = false: it could not even be run. (In the temp allocator.)
@(private)
run_program_says :: proc(what: string, command: []string, folder := "") -> (says: string, ran, ok: bool) {
	state, out, errors, err := os.process_exec(os.Process_Desc{command = command, working_dir = folder}, context.temp_allocator)
	if err != nil { fmt.eprintfln("%s: '%s' cannot be run (%v)", what, command[0], err); return }
	return strings.concatenate({string(out), string(errors)}, context.temp_allocator), true, state.exit_code == 0
}

// Brings a file from the net, saying how it goes. What there was at `path` stays until the new one has come whole.
@(private)
download :: proc(url, path: string) -> bool {
	fmt.printfln("downloading %s", url)
	aside := fmt.tprintf("%s.part", path)
	p, err := os.process_start(os.Process_Desc{command = {"curl", "-fL", "--retry", "2", "--progress-bar", "-o", aside, url}, stderr = os.stderr})
	if err != nil { fmt.eprintfln("'curl', which is what downloads, cannot be run (%v)", err); return false }
	state, werr := os.process_wait(p)
	if werr != nil || state.exit_code != 0 { os.remove(aside); return false }
	os.remove(path)
	if rerr := os.rename(aside, path); rerr != nil { fmt.eprintfln("%s cannot be written (%v)", path, rerr); return false }
	return true
}
