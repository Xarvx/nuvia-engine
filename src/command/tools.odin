package command

import "core:fmt"
import "core:os"

// Programs of others that are needed for something: curl and tar to download, the ones of Android's SDK to make an .apk.
// How they ended is in `exit_code`: in Windows, Odin says `success` of all of them.

// Runs one and waits for it. What it says is only shown when it fails.
@(private)
run_program :: proc(what: string, command: []string, folder := "") -> bool {
	state, out, errors, err := os.process_exec(os.Process_Desc{command = command, working_dir = folder}, context.temp_allocator)
	if err != nil { fmt.eprintfln("%s: '%s' cannot be run (%v)", what, command[0], err); return false }
	if state.exit_code != 0 { fmt.eprintfln("%s: it did not work:\n%s%s", what, string(out), string(errors)); return false }
	return true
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
