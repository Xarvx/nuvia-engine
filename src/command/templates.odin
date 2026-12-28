package command

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:time"
import "../engine"

// Export templates: the runtime that the games of each system are made with, already built, one .tar.gz for each:
//   https://github.com/<TEMPLATES_REPO>/releases/download/v<version of Nuvia>/<folder>.tar.gz
// They live in <folder of nuvia>/templates/<folder>/. NUVIA_TEMPLATES_URL says another place to bring them from.

TEMPLATES_REPO :: "Xarvx/nuvia-export-templates"

@(private)
templates_command :: proc(c: Call) -> bool {
	if len(c.words) == 0 {
		for t in TARGETS {
			state := fmt.tprintf("it is not here: nuvia templates install %s", t.id)
			if at, m, ok := template_look(t, c.program); ok {
				state = at == c.program ? "this same program" : m.level < engine.RUNTIME_LEVEL ? "here, but from an older Nuvia" : "here"
				if m.quick == 0 { state = fmt.tprintf("%s (built without -Release: it is slow)", state) }
			}
			fmt.printfln("  %-8s %s", t.id, state)
		}
		return true
	}
	if c.words[0] != "install" || len(c.words) < 2 { help_of(c.command); return false }
	found, all_ok := false, true
	for t in TARGETS {
		if c.words[1] != "all" && c.words[1] != t.id { continue }
		found = true
		if !template_install(t, c.program) { all_ok = false }
	}
	if !found { fmt.eprintfln("there is no platform '%s': it can be %s, all", c.words[1], PLATFORMS) }
	return found && all_ok
}

@(private)
templates_folder :: proc(program: string) -> string { return fmt.tprintf("%s/templates", filepath.dir(program)) }

// It takes the place of the old one when it is complete.
@(private = "file")
template_install :: proc(t: Target, program: string) -> bool {
	base := strings.trim_right(os.get_env("NUVIA_TEMPLATES_URL", context.temp_allocator), "/")
	if base == "" { base = fmt.tprintf("https://github.com/%s/releases/download/v%s", TEMPLATES_REPO, engine.ENGINE_VERSION) }
	place := fmt.tprintf("%s/%s", templates_folder(program), t.folder)
	fresh := fmt.tprintf("%s.new", place)
	os.remove_all(fresh)
	os.make_directory_all(fresh)
	defer os.remove_all(fresh)

	PACKED :: "template.tar.gz"
	if !download(fmt.tprintf("%s/%s.tar.gz", base, t.folder), fmt.tprintf("%s/%s", fresh, PACKED)) {
		fmt.eprintfln("the template for %s has not come", t.id)
		return false
	}
	// from its own folder: a tar takes the C: of a path for the name of a computer
	if !run_program("tar", {"tar", "-xzf", PACKED}, fresh) { return false }
	os.remove(fmt.tprintf("%s/%s", fresh, PACKED))
	if !os.exists(fmt.tprintf("%s/%s", fresh, t.program)) { fmt.eprintfln("what has come for %s has no %s in it", t.id, t.program); return false }

	os.remove_all(place)
	for _ in 0 ..< 20 { // an antivirus may be looking at the files
		if os.rename(fresh, place) == nil { fmt.printfln("template for %s: %s", t.id, place); return true }
		time.sleep(100 * time.Millisecond)
	}
	fmt.eprintfln("%s cannot be written: is it being used?", place)
	return false
}
