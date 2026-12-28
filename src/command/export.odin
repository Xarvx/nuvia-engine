package command

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import "../engine"

// `nuvia export`: a game that does not need Nuvia. It is the runtime of its system, already built (an export template,
// templates.odin), with the pack of the files of the project:
//   windows : one .exe, with the pack inside, and SDL2.dll        exe.odin
//   linux   : a .tar with a folder                                tar.odin
//   macos   : a .tar with an .app                                 tar.odin
//   android : an .apk, signed                                     apk.odin

Target :: struct {
	id, folder, program: string, // folder: of its template. program: what there must be in it
	make: proc(x: ^Export) -> bool,
}

@(private)
TARGETS := []Target{
	{"windows", "windows_x86_64", "nuvia.exe", make_exe},
	{"linux", "linux_x86_64", "nuvia", make_linux},
	{"macos", "macos_arm64", "nuvia", make_app},
	{"android", "android_arm64", "libmain.so", make_apk},
}

Export :: struct {
	target:         Target,
	project:        engine.Project,
	dir, out:       string, // the folder of the project, and the one the game goes to
	name, id:       string, // of the game: as a file can be called, and with only letters and digits
	template:       string, // the folder of the template
	runtime:        []byte,
	mark:           engine.Runtime_Mark,
	mark_at:        int,
	pack:           []byte,
	icon:           engine.Picture, // no pixels = the game has none
	debug, install: bool,
	shop:           bool,   // android: an .aab, for Google Play
	key, key_name:  string, // android: of who makes the game
	key_new:        bool,   // ... and it is made, if there is none there
}

@(private)
export_command :: proc(c: Call) -> bool {
	x: Export
	for t in TARGETS { if t.id == c.words[0] { x.target = t } }
	if x.target.id == "" { fmt.eprintfln("there is no platform '%s': it can be %s", c.words[0], PLATFORMS); return false }
	ok: bool
	x.dir, _, ok = project_at(len(c.words) > 1 ? c.words[1] : ".")
	if !ok { return false }
	x.debug, x.install = "--debug" in c.options, "--install" in c.options
	x.shop, x.key, x.key_name, x.key_new = "--aab" in c.options, c.options["--key"], c.options["--key-name"], "--key-new" in c.options
	if x.target.id != "android" { for o in ([]string{"--install", "--aab", "--key", "--key-name"}) { if o in c.options { fmt.eprintfln("%s is only for android", o); return false } } }
	if x.shop && (x.install || x.debug) { fmt.eprintfln("%s is for an .apk: an .aab is only for Google Play", x.install ? "--install" : "--debug"); return false }

	// where it goes: a folder of the project is not part of the game
	x.out = c.options["-o"]
	skip: string
	if x.out == "" { x.out = fmt.tprintf("%s/export/%s", x.dir, x.target.id) } else {
		full, err := os.get_absolute_path(x.out, context.temp_allocator)
		if err != nil { fmt.eprintfln("%s cannot be a folder (%v)", x.out, err); return false }
		x.out = engine.normalize_path(full)
		inside: bool
		skip, inside = folder_inside(x.dir, x.out)
		if inside && skip == "" { fmt.eprintln("the game cannot be left among the files of the project, or the next one would have it inside: say another folder with -o"); return false }
	}
	return export(&x, c.program, skip)
}

// "/a/game", "/a/game/out/x" -> "out/x", true
folder_inside :: proc(dir, path: string) -> (rel: string, ok: bool) {
	if len(path) < len(dir) { return }
	same := ODIN_OS == .Windows ? strings.equal_fold(path[:len(dir)], dir) : path[:len(dir)] == dir
	if !same || (len(path) > len(dir) && path[len(dir)] != '/') { return }
	return strings.trim_left(path[len(dir):], "/"), true
}

@(private = "file")
export :: proc(x: ^Export, program, skip: string) -> bool {
	at, mark, found := template_look(x.target, program)
	if !found {
		fmt.eprintfln("what the games of %s are made of is not in %s", x.target.id, templates_folder(program))
		fmt.eprintfln("  nuvia templates install %s     downloads it (docs/EXPORT.md tells how to build it)", x.target.id)
		return false
	}
	if mark.level < engine.RUNTIME_LEVEL {
		if x.target.id == "windows" { fmt.eprintln("the template for windows is from an older Nuvia, which does not find its game inside: nuvia templates install windows"); return false }
		fmt.eprintfln("note: the template for %s is from an older Nuvia: what is newer may not work in the game", x.target.id)
	}
	if mark.quick == 0 { fmt.eprintln("note: what this game is made of was built without -Release: it will be several times slower") }
	if x.debug { fmt.println("note: --debug: whoever plays has the whole Konsole. It is not a game to give to people") }

	// what is broken is better found now than when somebody plays it
	if !check(x.dir, "", true, exported = true) { fmt.eprintln("nothing has been exported: the errors above have to be put right first"); return false }
	x.project = engine.g.project

	// players have no Konsole unless the game says so (docs/KONSOLE.md)
	konsole := x.debug ? "debug" : (x.project.konsole == "on" ? "on" : "off")
	files, ok := engine.project_files(x.dir, skip, x.project.export_skip)
	if ok { say_what_goes(files, x.project.export_skip); x.pack, ok = engine.pack_files(files, konsole) }
	if !ok { fmt.eprintln("nothing has been exported: the project cannot be read whole"); return false }
	x.runtime, ok = engine.read_file(at)
	if !ok { fmt.eprintfln("%s cannot be read", at); return false }
	x.template = filepath.dir(at)
	x.mark, x.mark_at = engine.runtime_mark_find(x.runtime)
	x.name, x.id = engine.file_name_of(x.project.name), id_of(x.project.name)
	x.icon = icon_of(x)
	if err := os.make_directory_all(x.out); err != nil && !os.is_dir(x.out) { fmt.eprintfln("the folder %s cannot be made (%v)", x.out, err); return false }
	return x.target.make(x)
}

// What `export_skip` leaves out, and what it could.
@(private = "file")
say_what_goes :: proc(files: []engine.Project_File, rules: []string) {
	count, size: int
	for f in files { if f.out { count += 1; size += f.size } }
	if count > 0 { fmt.printfln("export_skip leaves out %s, %s", plural(count, "file"), size_text(size)) }

	unread := engine.files_unread(files)
	size = 0
	for f in unread { size += f.size }
	if size < 1 << 20 { return } // a text with who made what does not weigh
	slice.sort_by(unread, proc(a, b: engine.Project_File) -> bool { return a.size > b.size })
	kinds := make([dynamic]string, context.temp_allocator)
	append(&kinds, ..rules)
	for f in unread {
		if f.size < 64 << 10 { break }
		name := f.rel[strings.last_index_byte(f.rel, '/') + 1:]
		dot := strings.last_index_byte(name, '.')
		kind := dot > 0 ? fmt.tprintf("*%s", strings.to_lower(name[dot:], context.temp_allocator)) : name
		if len(kinds) < len(rules) + 4 && !slice.contains(kinds[:], kind) { append(&kinds, kind) }
	}
	fmt.eprintfln("note: the game carries %s that Nuvia does not read, %s: %s%s", plural(len(unread), "file"), size_text(size), unread[0].rel, len(unread) > 1 ? "..." : "")
	fmt.eprintfln("  to leave that out, in project.nuvia: export_skip = %s", strings.join(kinds[:], ", ", context.temp_allocator))
}

// What a game for that system is made of. For Windows, this same program will do.
@(private)
template_look :: proc(t: Target, program: string) -> (path: string, mark: engine.Runtime_Mark, ok: bool) {
	look :: proc(path: string) -> (engine.Runtime_Mark, bool) {
		data, ok := engine.map_file(path)
		if !ok { return {}, false }
		defer engine.unmap_file(data)
		m, _ := engine.runtime_mark_find(data)
		return m, true
	}
	path = fmt.tprintf("%s/%s/%s", templates_folder(program), t.folder, t.program)
	mark, ok = look(path)
	if t.id == "windows" && ODIN_OS == .Windows && (!ok || mark.level < engine.RUNTIME_LEVEL) { path = program; mark, ok = look(path) }
	return
}

// Of a game that has one that can be read.
@(private = "file")
icon_of :: proc(x: ^Export) -> (p: engine.Picture) {
	if x.project.icon == "" { return }
	data, found := engine.read_file(fmt.tprintf("%s/%s", x.dir, x.project.icon), context.temp_allocator)
	ok := found
	if found { p, ok = engine.picture_read(data) }
	if !ok { fmt.eprintfln("warning: the icon %s cannot be read: the game gets the one of Nuvia", x.project.icon) }
	return
}

// Only letters and digits, for what cannot have anything else: "My Game!" -> "mygame".
id_of :: proc(name: string) -> string {
	sb := strings.builder_make(context.temp_allocator)
	for c in transmute([]byte)strings.to_lower(name, context.temp_allocator) { if (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') { strings.write_byte(&sb, c) } }
	id := strings.to_string(sb)
	if id == "" { return fmt.tprintf("game%08x", hash_of(name)) } // in other letters: two games are not the same one
	return id[0] <= '9' ? fmt.tprintf("game%s", id) : id
}

// The identifier for the systems that want one.
@(private)
package_of :: proc(x: ^Export) -> string { return x.project.package_name != "" ? x.project.package_name : fmt.tprintf("dev.nuvia.%s", x.id) }

@(private)
done :: proc(x: ^Export, path, more: string) -> bool {
	fmt.printfln("'%s' for %s: %s%s", x.project.name, x.target.id, path, more)
	return true
}

@(private)
size_text :: proc(bytes: int) -> string { return bytes < 1 << 20 ? fmt.tprintf("%d KB", (bytes + 1023) / 1024) : fmt.tprintf("%.1f MB", f64(bytes) / (1 << 20)) }
