package command

import "core:fmt"
import "core:os"
import "core:strings"
import "../editor"
import "../engine"

// What `nuvia <command>` does. Each command is a row of COMMANDS: what it understands and the help that is given of it come
// from there.

Command :: struct {
	name, takes, help: string,
	least, most:       int, // how many words it takes, without the options
	options:           []Option,
	run:               proc(c: Call) -> bool, // false = it could not
}

Option :: struct { name, value, help: string } // value: what comes after it. No help = it is not for people

Call :: struct {
	command: ^Command,
	words:   []string,
	options: map[string]string,
	program: string, // this one, with its whole path
}

COMMANDS := []Command{
	{"edit", "[project]", "Open the editor: the list of your projects, or one of them", 0, 1, nil, edit_command},
	{"run", "[project | scene.nscn]", "Play a project, or one of its scenes", 0, 1, {
		{"--scene", "scene.nscn", "start with this scene"},
		{"--control", "file", ""}, // the editor
	}, run_command},
	{"new", "<folder> [name]", "Start a project", 1, 2, {{"--empty", "", "without the example script"}}, new_command},
	{"check", "[file | folder]", "Look for mistakes: settings, scripts, scenes and the files they name", 0, 1, nil, check_command},
	{"export", "<platform> [project]", "Make the game that people will play: for " + PLATFORMS, 1, 2, {
		{"-o", "folder", "where to leave it (the folder export/<platform> of the project)"},
		{"--debug", "", "with the whole Konsole: to try it, not for players"},
		{"--install", "", "android: put it on the phone that is plugged in (adb), and open it"},
		{"--aab", "", "android: what Google Play asks for, instead of an .apk"},
		{"--key", "file", "android: sign it with your key. Its password is asked, or it is in NUVIA_KEY_PASS"},
		{"--key-name", "name", "which one of the keys of that file, if it has more than one"},
		{"--key-new", "", ""}, // the editor: if there is no key there, one is made
	}, export_command},
	{"key", "<file>", "Make the key that signs your games of Android, like my.keystore", 1, 1, nil, key_command},
	{"templates", "[install <platform>]", "What the games are made of: which there are, or download those of a platform (or all)", 0, 2, nil, templates_command},
	{"fonts", "[install <language>]", "Letters of Japanese, Korean and Chinese for the editor, if the system has none: ja, ko, zh, tc (or all)", 0, 2, nil, fonts_command},
	{"version", "", "Which Nuvia this is", 0, 0, nil, version_command},
}

PLATFORMS :: "windows, linux, macos, android"

// Does what has been asked, and gives the exit code: 1 = it could not, 2 = it was not understood.
obey :: proc(words: []string, program: string) -> int {
	if len(words) == 0 {
		if alone_on_its_terminal() { edit_command({program = program}); return 0 } // somebody has opened it from its folder
		help_all()
		return 0
	}
	switch words[0] {
	case "help", "--help", "-h", "/?":
		if len(words) > 1 { if c := command_called(words[1]); c != nil { help_of(c); return 0 } }
		help_all()
		return 0
	case "--version", "-v": return obey({"version"}, program)
	}
	for w in words[1:] { if w == "--help" || w == "-h" { return obey({"help", words[0]}, program) } }

	call, problem := understand(words)
	if problem != "" {
		fmt.eprintln(problem)
		if call.command != nil { help_of(call.command) } else { fmt.eprintln("nuvia help: what there is") }
		return 2
	}
	call.program = program
	return call.command.run(call) ? 0 : 1
}

// "run game --scene x.nscn" -> the command, its words and its options, or what is wrong with it.
understand :: proc(words: []string) -> (call: Call, problem: string) {
	c := command_called(words[0])
	if c == nil { return call, fmt.tprintf("there is no command '%s'", words[0]) }
	call.command = c
	call.options = make(map[string]string, context.temp_allocator)
	list := make([dynamic]string, context.temp_allocator)
	next: for i := 1; i < len(words); i += 1 {
		w := words[i]
		if len(w) < 2 || w[0] != '-' { append(&list, w); continue }
		name, value, joined := w, "", false
		if eq := strings.index_byte(w, '='); eq > 0 { name, value, joined = w[:eq], w[eq + 1:], true }
		for o in c.options {
			if o.name != name { continue }
			switch {
			case o.value == "" && joined: return call, fmt.tprintf("%s takes no value", name)
			case o.value != "" && !joined:
				if i + 1 == len(words) { return call, fmt.tprintf("%s needs a <%s> after it", name, o.value) }
				i += 1
				value = words[i]
			}
			call.options[o.name] = value
			continue next
		}
		return call, fmt.tprintf("'%s' has no option %s", c.name, name)
	}
	call.words = list[:]
	if len(list) < c.least { return call, fmt.tprintf("'%s' needs something more", c.name) }
	if len(list) > c.most { return call, fmt.tprintf("'%s' does not know what to do with '%s'", c.name, list[c.most]) }
	return
}

@(private)
command_called :: proc(name: string) -> ^Command {
	for &c in COMMANDS { if c.name == name { return &c } }
	return nil
}

@(private = "file")
help_all :: proc() {
	fmt.printfln("%s %s\n", engine.ENGINE_NAME, engine.ENGINE_VERSION)
	for c in COMMANDS { fmt.printfln("  nuvia %-32s %s", fmt.tprintf("%s %s", c.name, c.takes), c.help) }
	fmt.printfln("  nuvia %-32s %s", "help [command]", "This, or everything about one of them")
}

@(private)
help_of :: proc(c: ^Command) {
	fmt.printfln("nuvia %s %s\n  %s", c.name, c.takes, c.help)
	for o in c.options {
		if o.help == "" { continue }
		fmt.printfln("    %-22s %s", o.value == "" ? o.name : fmt.tprintf("%s <%s>", o.name, o.value), o.help)
	}
}

// ---------------- the short ones ----------------

@(private = "file")
version_command :: proc(c: Call) -> bool {
	fmt.println(engine.ENGINE_NAME, engine.ENGINE_VERSION)
	return true
}

@(private = "file")
edit_command :: proc(c: Call) -> bool {
	terminal_hide()
	if len(c.words) == 0 { editor.welcome_run(c.program); return true } // it never opens a project by itself
	root, _, ok := project_at(c.words[0])
	if !ok { return false }
	editor.run(c.program, root)
	return true
}

@(private = "file")
run_command :: proc(c: Call) -> bool {
	root, inside, ok := project_at(len(c.words) > 0 ? c.words[0] : ".")
	if !ok { return false }
	scene := c.options["--scene"]
	if scene == "" && strings.has_suffix(inside, ".nscn") { scene = inside }
	engine.vfs_mount_dir(root)
	return engine.play(scene, c.options["--control"])
}

@(private = "file")
check_command :: proc(c: Call) -> bool {
	path := len(c.words) > 0 ? c.words[0] : "."
	root, inside, has_project := project_of(path)
	if root == "" { fmt.eprintfln("there is nothing at %s", path); return false }
	return check(root, len(c.words) > 0 ? inside : "", has_project) // from a folder of the project, all of it
}

// Looks for mistakes in a project, or only in a file or a folder of it (engine/check.odin). False = something does not work.
@(private)
check :: proc(root, inside: string, has_project: bool, exported := false) -> bool {
	@(static) errors, warnings: int
	engine.vfs_mount_dir(root)
	if !engine.init(headless = true, editor = true, no_project = !has_project) { return false }
	errors, warnings = 0, engine.g.problems // those of the settings
	engine.g.on_report = proc(error: bool, text: string) { if error { errors += 1 } else { warnings += 1 } }
	count := engine.check_project(inside, exported)
	engine.g.on_report = nil
	if errors + warnings == 0 { fmt.printfln("All good: %s checked", plural(count, "file")) } else {
		fmt.printfln("%s checked: %s, %s", plural(count, "file"), plural(errors, "error"), plural(warnings, "warning"))
	}
	return errors == 0
}

@(private)
plural :: proc(n: int, what: string) -> string { return fmt.tprintf("%d %s%s", n, what, n == 1 ? "" : "s") }

// The project something belongs to: the nearest folder with a project.nuvia, going up. Without one, the folder it is in.
// "" = there is nothing there. What it gives lasts: the engine and the editor keep it.
project_of :: proc(path: string) -> (root, inside: string, ok: bool) {
	full, err := os.get_absolute_path(path, context.temp_allocator)
	if err != nil || !os.exists(full) { return }
	full, _ = strings.replace_all(full, "\\", "/", context.temp_allocator)
	full = strings.trim_right(full, "/")
	for dir := full; dir != ""; dir = dir[:max(strings.last_index_byte(dir, '/'), 0)] {
		if os.exists(fmt.tprintf("%s/project.nuvia", dir)) { return strings.clone(dir), strings.clone(strings.trim_prefix(full[len(dir):], "/")), true }
	}
	if os.is_dir(full) { return strings.clone(full), "", false }
	cut := strings.last_index_byte(full, '/')
	return strings.clone(full[:cut]), strings.clone(full[cut + 1:]), false
}

// The same for who cannot do without a project: it says so when there is none.
@(private)
project_at :: proc(path: string) -> (root, inside: string, ok: bool) {
	root, inside, ok = project_of(path)
	switch {
	case root == "": fmt.eprintfln("there is nothing at %s", path)
	case !ok:        fmt.eprintfln("%s is not part of a project: there is no project.nuvia in it, nor in the folders it is in", path == "." ? "this folder" : path)
	}
	return
}
