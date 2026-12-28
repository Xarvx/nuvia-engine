package command

import "core:fmt"
import "core:hash"
import "core:os"
import "core:strings"
import "../engine"

// The games of Android: an .apk, or the .aab that Google Play asks for (aab.odin), made here and without Gradle, with the template
// (libmain.so, libSDL2.so and classes.dex) and the pack. What makes and signs them are tools of Android Studio:
//   aapt2      turns the manifest and the icon into what Android reads
//   apksigner  signs the .apk, and jarsigner the .aab (key.odin)
//   adb        puts it on the phone, for --install
// The libraries go without compressing and at multiples of 16 KB, as the newest phones want them.

OLDEST_ANDROID :: 29 // API: the first one that Odin builds for
TARGET_ANDROID :: 36 // the one the games are made for. Google Play asks for a newer one each August: 36 since 2026
KNOWS_ANDROID  :: 33 // the first android.jar that has all that the manifest says

// The manifest is not in the template: it changes with what the shops ask for, and the programs do not.
@(private = "file")
MANIFEST := #load("../../tools/android/AndroidManifest.xml.tmpl", string)

@(private)
Tools :: struct { aapt2, android_jar, apksigner, adb: string }

@(private = "file")
EXE :: ".exe" when ODIN_OS == .Windows else ""

@(private = "file")
SHOP_MOST :: 500_000_000 // bytes: what Google Play takes in the main piece of an .aab, and here there is no other one

@(private)
make_apk :: proc(x: ^Export) -> bool {
	tools := tools_find() or_return
	id := package_of(x)
	if problem := engine.package_problem(id); problem != "" { fmt.eprintfln("project.nuvia: package: %s", problem); return false }
	key := key_find(x.key, x.key_name, x.key_new) or_return

	parts: [3][]byte
	names := [3]string{"libmain.so", "libSDL2.so", "classes.dex"}
	for name, i in names { if i > 0 { parts[i] = template_file(x, name) or_return } }
	parts[0] = x.runtime

	turn := "sensorLandscape"
	switch x.project.orientation {
	case "portrait":  turn = "sensorPortrait"
	case "auto":      turn = "fullSensor"
	case "landscape":
	case:             if x.project.height > x.project.width { turn = "sensorPortrait" }
	}
	manifest := MANIFEST
	for what in ([][2]string{
		{"@PACKAGE@", id}, {"@VERSION_CODE@", fmt.tprint(x.project.version_code)}, {"@VERSION_NAME@", manifest_text(x.project.version)},
		{"@LABEL@", manifest_text(x.project.name)}, {"@ORIENTATION@", turn}, {"@OLDEST@", fmt.tprint(OLDEST_ANDROID)}, {"@TARGET@", fmt.tprint(TARGET_ANDROID)},
	}) { manifest, _ = strings.replace_all(manifest, what[0], what[1], context.temp_allocator) }

	// everything is done in a folder apart: what there was stays until the new one is complete
	desk := fmt.tprintf("%s/.making", x.out)
	os.remove_all(desk)
	defer os.remove_all(desk)
	for folder in ([]string{"mipmap-xxxhdpi", "mipmap-anydpi-v26", "values"}) { os.make_directory_all(fmt.tprintf("%s/res/%s", desk, folder)) }
	icon, back := x.icon, x.project.icon_background == "" ? "#ffffff" : x.project.icon_background
	if icon.pixels == nil { // the one of Nuvia
		icon, _ = engine.picture_read(template_file(x, "ic_launcher.png") or_return)
		if x.project.icon_background == "" { back = "#1e222e" }
	}
	if !icon_write(fmt.tprintf("%s/res", desk), icon, back) || !engine.write_file(fmt.tprintf("%s/AndroidManifest.xml", desk), transmute([]byte)manifest) {
		fmt.eprintfln("nothing can be written in %s", desk)
		return false
	}
	run_program("aapt2", {tools.aapt2, "compile", "--dir", "res", "-o", "res.zip"}, desk) or_return
	link := make([dynamic]string, context.temp_allocator)
	append(&link, tools.aapt2, "link", "-o", "base.zip", "--manifest", "AndroidManifest.xml", "-I", tools.android_jar)
	if x.shop { append(&link, "--proto-format") }
	append(&link, "res.zip")
	run_program("aapt2", link[:], desk) or_return
	base, found := engine.read_file(fmt.tprintf("%s/base.zip", desk))
	if !found { fmt.eprintln("aapt2 has not made its part"); return false }

	ext := x.shop ? ".aab" : ".apk"
	place :: proc(x: ^Export, name: string) -> string { return x.shop ? bundle_place(name) : name }
	unsigned := fmt.tprintf("%s/unsigned%s", desk, ext)
	file := engine.file_out_open(unsigned)
	z := engine.Zip{file = &file}
	at, count := 0, 0
	for f in engine.zip_next(base, &at) { engine.zip_add_packed(&z, place(x, f.name), f.method, f.crc, f.size, f.data, 4); count += 1 }
	if count == 0 { fmt.eprintln("what aapt2 has made cannot be read"); return false }
	engine.zip_add(&z, place(x, names[2]), parts[2], 4)
	for i in 0 ..< 2 { engine.zip_add(&z, place(x, fmt.tprintf("lib/arm64-v8a/%s", names[i])), parts[i], 16 << 10) }
	engine.zip_add(&z, place(x, "assets/game.npk"), x.pack, 4)
	if x.shop {
		engine.zip_add(&z, "base/native.pb", bundle_native())
		engine.zip_add(&z, "base/assets.pb", bundle_assets())
		engine.zip_add(&z, "BundleConfig.pb", bundle_config())
	}
	size := z.at
	_, fits := engine.zip_end(&z)
	written := engine.file_out_close(&file)
	if !fits { fmt.eprintfln("the game is too big for an %s, which can have 4 GB", ext); return false }
	if !written { fmt.eprintfln("%s cannot be written: is there room in the disk?", unsigned); return false }

	signed := fmt.tprintf("%s/signed%s", desk, ext)
	if x.shop { sign_aab(key, unsigned, signed) or_return } else { sign_apk(tools.apksigner, key, unsigned, signed) or_return }
	path := fmt.tprintf("%s/%s%s", x.out, x.name, ext)
	os.remove(path)
	if err := os.rename(signed, path); err != nil { fmt.eprintfln("%s cannot be written (%v)", path, err); return false }
	done(x, path, fmt.tprintf("\n  it is called %s for Android, version %s (%d), and it is signed with %s", id, x.project.version, x.project.version_code,
		key.own ? fmt.tprintf("your key '%s'", key.name) : "the key for trying things"))
	if x.shop {
		if !key.own { fmt.println("  Google Play only takes it with a key of yours: --key <file>") }
		if x.project.package_name == "" { fmt.println("  that name cannot be another one once it is published: say yours in project.nuvia, like package = com.studio.game") }
		if size > SHOP_MOST { fmt.printfln("  it is %s, and Google Play takes games of up to 500 MB in one piece", size_text(size)) }
	}

	if x.install {
		says, ran, put := run_program_says("adb", {tools.adb, "install", "-r", path})
		if !put {
			if ran { fmt.eprintfln("the phone has not taken it: %s", phone_problem(says)) }
			return false
		}
		run_program("adb", {tools.adb, "shell", "monkey", "-p", id, "-c", "android.intent.category.LAUNCHER", "1"}) or_return
		fmt.println("  it is on the phone, and open. What it says: adb logcat -s Nuvia SDL SDL/APP")
	}
	return true
}

// What adb says when it does not work, for people. What is not known is told as it is.
phone_problem :: proc(says: string) -> string {
	for p in ([][2]string{
		{"no devices", "none is plugged in, or USB debugging is off (Settings > Developer options)"},
		{"unauthorized", "its screen asks whether it trusts this computer"},
		{"offline", "it does not answer: unplug it and plug it in again"},
		{"more than one device", "there is more than one plugged in: leave only one"},
		{"UPDATE_INCOMPATIBLE", "it has this game signed with another key. Remove it from the phone first: its saved games go with it"},
		{"VERSION_DOWNGRADE", "it has a newer version of this game: version_code has to be higher"},
		{"INSUFFICIENT_STORAGE", "it has no room for it"},
		{"OLDER_SDK", "its Android is too old: the games need Android 10"},
		{"NO_MATCHING_ABIS", "its processor cannot run it: the games are for arm64"},
	}) { if strings.contains(says, p[0]) { return p[1] } }
	return strings.trim_space(says)
}

@(private = "file")
template_file :: proc(x: ^Export, name: string) -> (data: []byte, ok: bool) {
	data, ok = engine.read_file(fmt.tprintf("%s/%s", x.template, name))
	if !ok { fmt.eprintfln("%s is missing in %s: nuvia templates install android", name, x.template) }
	return
}

// A text of the manifest: there a \ means something, and a @ or a ? at the beginning is the name of something else.
@(private)
manifest_text :: proc(s: string) -> string {
	text, _ := strings.replace_all(s, "\\", "\\\\", context.temp_allocator)
	if strings.has_prefix(text, "@") || strings.has_prefix(text, "?") { text = fmt.tprintf("\\%s", text) }
	return engine.xml_escape(text)
}

// ---------------- the tools ----------------

@(private = "file")
env :: proc(name: string) -> string { return os.get_env(name, context.temp_allocator) }

@(private = "file")
first :: proc(places: []string, inside: string) -> string {
	for p in places { if p != "" && os.exists(fmt.tprintf("%s%s", p, inside)) { return p } }
	return ""
}

@(private = "file")
tools_find :: proc() -> (t: Tools, ok: bool) {
	home := engine.home_dir()
	sdk := first({env("ANDROID_HOME"), env("ANDROID_SDK_ROOT"), fmt.tprintf("%s/Android/Sdk", env("LOCALAPPDATA")),
		fmt.tprintf("%s/Android/Sdk", home), fmt.tprintf("%s/Library/Android/sdk", home)}, "/build-tools")
	if sdk == "" { fmt.eprintln("the SDK of Android is not found: install Android Studio, or say where it is in ANDROID_HOME"); return }
	tools := newest(fmt.tprintf("%s/build-tools", sdk), "aapt2" + EXE)
	platform := newest(fmt.tprintf("%s/platforms", sdk), "android.jar")
	if v, _ := version_in(platform[strings.last_index_byte(platform, '/') + 1:]); platform != "" && v[0] < KNOWS_ANDROID { platform = "" }
	if tools == "" || platform == "" { fmt.eprintfln("the SDK of Android in %s has no %s: add them in the SDK Manager of Android Studio", sdk, tools == "" ? "build-tools" : fmt.tprintf("platforms from %d on", KNOWS_ANDROID)); return }
	t.aapt2 = fmt.tprintf("%s/aapt2%s", tools, EXE)
	t.apksigner = fmt.tprintf("%s/lib/apksigner.jar", tools)
	t.android_jar = fmt.tprintf("%s/android.jar", platform)
	t.adb = fmt.tprintf("%s/platform-tools/adb%s", sdk, EXE)
	return t, true
}

// A program of Java: of the one that has been said, or of the one that comes in Android Studio, or whatever answers to its name.
@(private)
java_tool :: proc(name: string) -> string {
	inside := fmt.tprintf("/bin/%s%s", name, EXE)
	home := first({env("JAVA_HOME"), fmt.tprintf("%s/Android/Android Studio/jbr", env("ProgramFiles")), "/Applications/Android Studio.app/Contents/jbr/Contents/Home",
		"/opt/android-studio/jbr", fmt.tprintf("%s/android-studio/jbr", engine.home_dir())}, inside)
	return home == "" ? name : fmt.tprintf("%s%s", home, inside)
}

// The folder with the highest version, among the ones that have that file: "36.0.0", "android-35". "" = none.
@(private)
newest :: proc(dir, file: string) -> (best: string) {
	infos, err := os.read_all_directory_by_path(dir, context.temp_allocator)
	if err != nil { return }
	most := [4]int{-1, 0, 0, 0}
	for f in infos {
		v := version_in(f.name) or_continue
		if f.type != .Directory || !os.exists(fmt.tprintf("%s/%s/%s", dir, f.name, file)) { continue }
		for n, i in v {
			if n < most[i] { break }
			if n > most[i] { most, best = v, fmt.tprintf("%s/%s", dir, f.name); break }
		}
	}
	return
}

// "android-35" -> {35, 0, 0, 0}. Not of the ones that are not finished: "36.0.0-rc1", "android-Baklava".
version_in :: proc(name: string) -> (v: [4]int, ok: bool) {
	s := strings.trim_prefix(name, "android-")
	i := 0
	for c in transmute([]byte)s {
		switch {
		case c >= '0' && c <= '9': v[i] = min(v[i] * 10 + int(c - '0'), 1 << 30); ok = true
		case c == '.' && i < 3:    i += 1
		case: return {}, false
		}
	}
	return
}

@(private)
hash_of :: proc(text: string) -> u32 { return hash.crc32(transmute([]byte)text) }
