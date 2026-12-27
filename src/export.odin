package main

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "engine"

// Export design (like Godot's export templates):
//   A game = a Nuvia *runtime binary built for the target platform* + the project's .npk pack.
//   windows : this very executable (+ SDL2.dll) with the pack appended -> single self-contained .exe
//   linux   : templates/linux_x86_64/nuvia (+ bundled libSDL2) + game.npk, written as a .tar (keeps the +x bit)
//   macos   : templates/macos_arm64/nuvia (+ libSDL2.dylib) -> <Name>.app inside a .tar
//   android : templates/android_arm64/{libmain.so,libSDL2.so,classes.dex} -> signed .apk (export_android.odin)
// Templates live in <nuvia dir>/templates/<target>/ .

Export_Target :: struct {
	id:           string,
	template_dir: string,
	binary:       string, // file inside template_dir
	out_name:     string, // %s = project name
}

export_targets := []Export_Target{
	{"windows", "windows_x86_64", "nuvia.exe",    "%s.exe"},
	{"linux",   "linux_x86_64",   "nuvia",        "%s.linux.tar"},
	{"macos",   "macos_arm64",    "nuvia",        "%s.macos.tar"},
	{"android", "android_arm64",  "libmain.so",   "%s.apk"},
}

export_project :: proc(platform, project_dir, out_dir, self_exe: string, install := false, debug := false) -> bool {
	target: Export_Target
	found := false
	for t in export_targets { if t.id == platform { target = t; found = true } }
	if !found { fmt.eprintfln("unknown platform '%s' (windows | linux | macos | android)", platform); return false }

	engine.vfs_mount_dir(project_dir)
	ptext, ok := engine.vfs_read_string("project.nuvia")
	if !ok { fmt.eprintfln("%s/project.nuvia not found", project_dir); return false }
	project := engine.parse_project(ptext)

	// A game with something broken is not exported: it is better to find it now than when somebody plays it.
	if !check_path(project_dir) { fmt.eprintln("export aborted: fix the errors above"); return false }

	// Release builds ship with the console off unless the developer chose `konsole = on`; --debug ships the full developer console.
	konsole_value := debug ? "debug" : (project.konsole == "on" ? "on" : "off")
	pack, pok := engine.pack_directory(project_dir, konsole_value)
	if !pok { fmt.eprintln("export aborted: could not pack project"); return false }
	os.make_directory_all(out_dir)

	nuvia_dir := filepath.dir(self_exe)
	// Runtime binary: for the host platform we can use ourselves as the template.
	template_path, _ := filepath.join({nuvia_dir, "templates", target.template_dir, target.binary}, context.temp_allocator)
	runtime_bytes, rok := engine.read_file(template_path)
	if !rok && platform == "windows" && ODIN_OS == .Windows {
		template_path = self_exe
		runtime_bytes, rok = engine.read_file(self_exe)
	}
	if !rok {
		fmt.eprintfln("export template missing: %s", template_path)
		fmt.eprintfln("download it:  nuvia templates install %s     (or build it: build.ps1 -Template %s, see docs/EXPORT.md)", platform, platform)
		return false
	}

	name := strings.trim_space(project.name)
	out_file := fmt.tprintf("%s/%s", out_dir, fmt.tprintf(target.out_name, name))
	switch platform {
	case "windows":
		if !engine.write_exe_with_pack(runtime_bytes, pack, out_file) { fmt.eprintln("cannot write", out_file); return false }
		// SDL2.dll must sit next to the exe
		dll_src, _ := filepath.join({filepath.dir(template_path), "SDL2.dll"}, context.temp_allocator)
		if dll, dok := engine.read_file(dll_src); dok {
			engine.write_file(fmt.tprintf("%s/SDL2.dll", out_dir), dll)
		} else {
			fmt.eprintfln("warning: SDL2.dll not found next to the template (%s); copy it next to the exe manually", dll_src)
		}
	case "linux":
		return export_linux(project, runtime_bytes, pack, filepath.dir(template_path), target.binary, out_dir)
	case "macos":
		return export_macos(project, runtime_bytes, pack, filepath.dir(template_path), target.binary, out_dir)
	case "android":
		tdir := filepath.dir(template_path)
		return export_android(project, project_dir, pack, tdir, out_dir, install)
	}
	fmt.printfln("Exported '%s' for %s -> %s", name, platform, out_dir)
	return true
}
