package command

import "core:fmt"
import "core:hash"
import "core:os"
import "core:strings"
import "../engine"

// The games of Android: an .apk made here, without Gradle, with the template (libmain.so, libSDL2.so, classes.dex and the
// manifest) and the pack. What makes and signs it are tools of Android Studio:
//   aapt2      turns the manifest and the icon into what Android reads
//   apksigner  signs it; with a key for trying things, that is made the first time (~/.nuvia/debug.keystore)
//   adb        puts it on the phone, for --install
// The libraries go without compressing and at multiples of 16 KB, as the newest phones want them.

OLDEST_ANDROID :: 29 // API: the first one that Odin builds for

@(private = "file")
Tools :: struct { aapt2, android_jar, apksigner, java, keytool, adb: string }

@(private = "file")
EXE :: ".exe" when ODIN_OS == .Windows else ""

@(private)
make_apk :: proc(x: ^Export) -> bool {
	tools := tools_find() or_return
	id := package_of(x)
	if problem := engine.package_problem(id); problem != "" { fmt.eprintfln("project.nuvia: package: %s", problem); return false }

	parts: [3][]byte
	names := [3]string{"libmain.so", "libSDL2.so", "classes.dex"}
	for name, i in names { if i > 0 { parts[i] = template_file(x, name) or_return } }
	parts[0] = x.runtime
	manifest := string(template_file(x, "AndroidManifest.xml.tmpl") or_return)

	turn := "sensorLandscape"
	switch x.project.orientation {
	case "portrait":  turn = "sensorPortrait"
	case "auto":      turn = "fullSensor"
	case "landscape":
	case:             if x.project.height > x.project.width { turn = "sensorPortrait" }
	}
	for what in ([][2]string{
		{"@PACKAGE@", id}, {"@VERSION_CODE@", fmt.tprint(x.project.version_code)}, {"@VERSION_NAME@", manifest_text(x.project.version)},
		{"@LABEL@", manifest_text(x.project.name)}, {"@ORIENTATION@", turn},
	}) { manifest, _ = strings.replace_all(manifest, what[0], what[1], context.temp_allocator) }

	// everything is done in a folder apart: what there was stays until the new one is complete
	desk := fmt.tprintf("%s/.making", x.out)
	os.remove_all(desk)
	defer os.remove_all(desk)
	ICONS :: "res/mipmap-xxxhdpi"
	os.make_directory_all(fmt.tprintf("%s/%s", desk, ICONS))
	SIDE :: 192
	icon := x.icon.pixels != nil ? engine.png_of(engine.picture_square(x.icon, SIDE), SIDE, SIDE) : template_file(x, "ic_launcher.png") or_return
	if !engine.write_file(fmt.tprintf("%s/%s/ic_launcher.png", desk, ICONS), icon) || !engine.write_file(fmt.tprintf("%s/AndroidManifest.xml", desk), transmute([]byte)manifest) {
		fmt.eprintfln("nothing can be written in %s", desk)
		return false
	}
	run_program("aapt2", {tools.aapt2, "compile", "--dir", "res", "-o", "res.zip"}, desk) or_return
	run_program("aapt2", {tools.aapt2, "link", "-o", "base.apk", "--manifest", "AndroidManifest.xml", "-I", tools.android_jar, "res.zip"}, desk) or_return
	base, found := engine.read_file(fmt.tprintf("%s/base.apk", desk))
	if !found { fmt.eprintln("aapt2 has not made its part"); return false }

	unsigned := fmt.tprintf("%s/unsigned.apk", desk)
	file := engine.file_out_open(unsigned)
	z := engine.Zip{file = &file}
	at, count := 0, 0
	for f in engine.zip_next(base, &at) { engine.zip_add_packed(&z, f.name, f.method, f.crc, f.size, f.data, 4); count += 1 }
	if count == 0 { fmt.eprintln("what aapt2 has made cannot be read"); return false }
	engine.zip_add(&z, names[2], parts[2], 4)
	for i in 0 ..< 2 { engine.zip_add(&z, fmt.tprintf("lib/arm64-v8a/%s", names[i]), parts[i], 16 << 10) }
	engine.zip_add(&z, "assets/game.npk", x.pack, 4)
	_, fits := engine.zip_end(&z)
	written := engine.file_out_close(&file)
	if !fits { fmt.eprintln("the game is too big for an .apk, which can have 4 GB"); return false }
	if !written { fmt.eprintfln("%s cannot be written: is there room in the disk?", unsigned); return false }

	key := debug_key(tools) or_return
	signed := fmt.tprintf("%s/signed.apk", desk)
	run_program("apksigner", {tools.java, "-jar", tools.apksigner, "sign", "--ks", key, "--ks-pass", "pass:android", "--key-pass", "pass:android",
		"--min-sdk-version", fmt.tprint(OLDEST_ANDROID), "--v4-signing-enabled", "false", "--alignment-preserved", "true", "--out", signed, unsigned}) or_return
	path := fmt.tprintf("%s/%s.apk", x.out, x.name)
	os.remove(path)
	if err := os.rename(signed, path); err != nil { fmt.eprintfln("%s cannot be written (%v)", path, err); return false }
	done(x, path, fmt.tprintf("\n  it is called %s for Android, and it is signed with the key for trying things", id))

	if x.install {
		run_program("adb", {tools.adb, "install", "-r", path}) or_return
		run_program("adb", {tools.adb, "shell", "monkey", "-p", id, "-c", "android.intent.category.LAUNCHER", "1"}) or_return
		fmt.println("  it is on the phone, and open. What it says: adb logcat -s Nuvia SDL SDL/APP")
	}
	return true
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
tools_find :: proc() -> (t: Tools, ok: bool) {
	env :: proc(name: string) -> string { return os.get_env(name, context.temp_allocator) }
	first :: proc(places: []string, inside: string) -> string {
		for p in places { if p != "" && os.exists(fmt.tprintf("%s%s", p, inside)) { return p } }
		return ""
	}
	home := engine.home_dir()
	sdk := first({env("ANDROID_HOME"), env("ANDROID_SDK_ROOT"), fmt.tprintf("%s/Android/Sdk", env("LOCALAPPDATA")),
		fmt.tprintf("%s/Android/Sdk", home), fmt.tprintf("%s/Library/Android/sdk", home)}, "/build-tools")
	if sdk == "" { fmt.eprintln("the SDK of Android is not found: install Android Studio, or say where it is in ANDROID_HOME"); return }
	tools := newest(fmt.tprintf("%s/build-tools", sdk), "aapt2" + EXE)
	platform := newest(fmt.tprintf("%s/platforms", sdk), "android.jar")
	if tools == "" || platform == "" { fmt.eprintfln("the SDK of Android in %s has no %s: add them in the SDK Manager of Android Studio", sdk, tools == "" ? "build-tools" : "platforms"); return }
	t.aapt2 = fmt.tprintf("%s/aapt2%s", tools, EXE)
	t.apksigner = fmt.tprintf("%s/lib/apksigner.jar", tools)
	t.android_jar = fmt.tprintf("%s/android.jar", platform)
	t.adb = fmt.tprintf("%s/platform-tools/adb%s", sdk, EXE)

	// Java: the one that has been said, or the one that comes in Android Studio, or whatever answers to its name
	java := first({env("JAVA_HOME"), fmt.tprintf("%s/Android/Android Studio/jbr", env("ProgramFiles")), "/Applications/Android Studio.app/Contents/jbr/Contents/Home",
		"/opt/android-studio/jbr", fmt.tprintf("%s/android-studio/jbr", home)}, "/bin/java" + EXE)
	t.java = java == "" ? "java" : fmt.tprintf("%s/bin/java%s", java, EXE)
	t.keytool = java == "" ? "keytool" : fmt.tprintf("%s/bin/keytool%s", java, EXE)
	return t, true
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

@(private = "file")
debug_key :: proc(t: Tools) -> (path: string, ok: bool) {
	dir := fmt.tprintf("%s/.nuvia", engine.home_dir())
	path = fmt.tprintf("%s/debug.keystore", dir)
	if os.exists(path) { return path, true }
	os.make_directory_all(dir)
	fmt.printfln("a key to sign the games that are being tried: %s", path)
	ok = run_program("keytool", {t.keytool, "-genkeypair", "-keystore", path, "-storepass", "android", "-keypass", "android",
		"-alias", "nuviadebug", "-keyalg", "RSA", "-keysize", "2048", "-validity", "10000", "-dname", "CN=Nuvia Debug,O=Nuvia"})
	return
}

@(private)
hash_of :: proc(text: string) -> u32 { return hash.crc32(transmute([]byte)text) }
