package main

import "core:encoding/endian"
import "core:fmt"
import "core:hash"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "engine"

// Android export: builds a signed .apk from the prebuilt template (libmain.so + libSDL2.so + classes.dex) and the
// project pack, with no Gradle involved. External tools (all from a normal Android Studio install):
//   aapt2 (build-tools)  : compiles the manifest + icon into the base APK
//   apksigner (build-tools, runs on the JDK) and keytool : signing (a debug keystore is created on first use)
//   adb (platform-tools) : only for `--install`
// APK = base.apk entries copied as they are + classes.dex + lib/arm64-v8a/*.so + assets/game.npk, all written by
// us. Native libraries are STORED and 16 KB aligned (required to run on Android 15+ devices with 16 KB pages).

ANDROID_MIN_API :: 29 // Odin's Android target floor

Android_Tools :: struct {
	sdk, build_tools, android_jar, aapt2, apksigner_jar, java, keytool, adb: string,
}

exe_suffix :: proc() -> string { return ODIN_OS == .Windows ? ".exe" : "" }

// "36.0.0" / "android-36" -> sortable number
version_key :: proc(s: string) -> int {
	key, part, parts := 0, 0, 0
	in_num := false
	for c in transmute([]byte)s {
		if c >= '0' && c <= '9' { part = part * 10 + int(c - '0'); in_num = true }
		else if in_num { key = key * 1000 + part; part = 0; parts += 1; in_num = false }
	}
	if in_num { key = key * 1000 + part; parts += 1 }
	for parts < 4 { key *= 1000; parts += 1 }
	return key
}

// Newest subdirectory of `dir` (by version number) that contains `must_have`.
newest_subdir :: proc(dir, must_have: string, stable_platform := false) -> string {
	infos, err := os.read_all_directory_by_path(dir, context.temp_allocator)
	if err != nil { return "" }
	best, best_key := "", -1
	for info in infos {
		if info.type != .Directory { continue }
		if stable_platform && (!strings.has_prefix(info.name, "android-") || strings.contains(info.name, ".")) { continue }
		full, _ := filepath.join({dir, info.name}, context.temp_allocator)
		if must_have != "" && !os.exists(fmt.tprintf("%s/%s", full, must_have)) { continue }
		if k := version_key(info.name); k > best_key { best, best_key = full, k }
	}
	return best
}

find_android_tools :: proc() -> (t: Android_Tools, ok: bool) {
	env :: proc(k: string) -> string { return os.get_env(k, context.temp_allocator) }
	cands: [dynamic]string
	append(&cands, env("ANDROID_HOME"), env("ANDROID_SDK_ROOT"))
	when ODIN_OS == .Windows { append(&cands, fmt.tprintf("%s/Android/Sdk", env("LOCALAPPDATA"))) }
	else when ODIN_OS == .Darwin { append(&cands, fmt.tprintf("%s/Library/Android/sdk", env("HOME"))) }
	else { append(&cands, fmt.tprintf("%s/Android/Sdk", env("HOME"))) }
	for c in cands { if c != "" && os.exists(c) { t.sdk = c; break } }
	if t.sdk == "" { fmt.eprintln("Android SDK not found: install Android Studio's SDK or set ANDROID_HOME"); return }

	bt_root := fmt.tprintf("%s/build-tools", t.sdk)
	t.build_tools = newest_subdir(bt_root, fmt.tprintf("aapt2%s", exe_suffix()))
	if t.build_tools == "" { fmt.eprintfln("no build-tools with aapt2 in %s (install them with the SDK Manager)", bt_root); return }
	t.aapt2 = fmt.tprintf("%s/aapt2%s", t.build_tools, exe_suffix())
	t.apksigner_jar = fmt.tprintf("%s/lib/apksigner.jar", t.build_tools)
	plat := newest_subdir(fmt.tprintf("%s/platforms", t.sdk), "android.jar", true)
	if plat == "" { fmt.eprintln("no Android platform (android.jar) installed: add one in the SDK Manager"); return }
	t.android_jar = fmt.tprintf("%s/android.jar", plat)
	t.adb = fmt.tprintf("%s/platform-tools/adb%s", t.sdk, exe_suffix())

	java_home := env("JAVA_HOME")
	t.java, t.keytool = "java", "keytool"
	if java_home != "" && os.exists(java_home) {
		t.java = fmt.tprintf("%s/bin/java%s", java_home, exe_suffix())
		t.keytool = fmt.tprintf("%s/bin/keytool%s", java_home, exe_suffix())
	}
	return t, true
}

// Runs a command, returns its (stdout+stderr) text. Prints it when the command fails.
run_tool :: proc(what: string, cmd: []string) -> bool {
	state, out, errb, err := os.process_exec(os.Process_Desc{command = cmd}, context.temp_allocator)
	if err != nil {
		fmt.eprintfln("%s: cannot run '%s' (%v)", what, cmd[0], err)
		return false
	}
	if !state.success {
		fmt.eprintfln("%s failed:\n%s%s", what, string(out), string(errb))
		return false
	}
	return true
}

debug_keystore :: proc(t: Android_Tools) -> (path: string, ok: bool) {
	home := os.get_env(ODIN_OS == .Windows ? "USERPROFILE" : "HOME", context.temp_allocator)
	dir := fmt.tprintf("%s/.nuvia", home)
	os.make_directory_all(dir)
	path = fmt.tprintf("%s/debug.keystore", dir)
	if os.exists(path) { return path, true }
	fmt.println("creating debug keystore", path)
	ok = run_tool("keytool", {t.keytool, "-genkeypair", "-keystore", path, "-storepass", "android", "-keypass", "android",
		"-alias", "nuviadebug", "-keyalg", "RSA", "-keysize", "2048", "-validity", "10000", "-dname", "CN=Nuvia Debug,O=Nuvia"})
	return
}

// ---------------- minimal zip merge ----------------

Zip_Out :: struct {
	buf:     [dynamic]byte,
	entries: [dynamic]Zip_Central,
}
Zip_Central :: struct { name: string, method, flags: u16, crc, csize, usize, offset: u32 }

put16 :: proc(b: ^[dynamic]byte, v: u16) { append(b, byte(v), byte(v >> 8)) }
put32 :: proc(b: ^[dynamic]byte, v: u32) { append(b, byte(v), byte(v >> 8), byte(v >> 16), byte(v >> 24)) }

// Writes one local entry whose payload is `data` (already compressed when method == 8). Pads the extra field so the
// payload starts at a multiple of `align` (only meaningful for stored entries).
zip_add :: proc(z: ^Zip_Out, name: string, method: u16, crc: u32, usize: u32, data: []byte, align: int) {
	off := len(z.buf)
	pad := 0
	if align > 1 {
		pad = (align - (off + 30 + len(name)) % align) % align
		if pad > 0 && pad < 4 { pad += align }
	}
	put32(&z.buf, 0x04034b50)
	put16(&z.buf, 20); put16(&z.buf, 0x0800) // version needed, flags: UTF-8 names, no data descriptor
	put16(&z.buf, method); put16(&z.buf, 0); put16(&z.buf, 0x21) // time 00:00, date 1980-01-01
	put32(&z.buf, crc); put32(&z.buf, u32(len(data))); put32(&z.buf, usize)
	put16(&z.buf, u16(len(name))); put16(&z.buf, u16(pad))
	append(&z.buf, name)
	if pad > 0 {
		put16(&z.buf, 0xD935); put16(&z.buf, u16(pad - 4))
		for _ in 0 ..< pad - 4 { append(&z.buf, 0) }
	}
	append(&z.buf, ..data)
	append(&z.entries, Zip_Central{name, method, 0x0800, crc, u32(len(data)), usize, u32(off)})
}

zip_add_stored :: proc(z: ^Zip_Out, name: string, data: []byte) {
	align := strings.has_suffix(name, ".so") ? 16384 : 4
	zip_add(z, name, 0, hash.crc32(data), u32(len(data)), data, align)
}

zip_finish :: proc(z: ^Zip_Out) -> []byte {
	cd_start := len(z.buf)
	for e in z.entries {
		put32(&z.buf, 0x02014b50)
		put16(&z.buf, 20); put16(&z.buf, 20); put16(&z.buf, e.flags); put16(&z.buf, e.method)
		put16(&z.buf, 0); put16(&z.buf, 0x21)
		put32(&z.buf, e.crc); put32(&z.buf, e.csize); put32(&z.buf, e.usize)
		put16(&z.buf, u16(len(e.name))); put16(&z.buf, 0); put16(&z.buf, 0) // name, extra, comment lengths
		put16(&z.buf, 0); put16(&z.buf, 0); put32(&z.buf, 0)                // disk, internal attrs, external attrs
		put32(&z.buf, e.offset)
		append(&z.buf, e.name)
	}
	cd_size := len(z.buf) - cd_start
	put32(&z.buf, 0x06054b50)
	put16(&z.buf, 0); put16(&z.buf, 0)
	put16(&z.buf, u16(len(z.entries))); put16(&z.buf, u16(len(z.entries)))
	put32(&z.buf, u32(cd_size)); put32(&z.buf, u32(cd_start)); put16(&z.buf, 0)
	return z.buf[:]
}

// Copies every entry of `base` (a zip) into `z`, re-aligning stored ones.
zip_copy_entries :: proc(z: ^Zip_Out, base: []byte) -> bool {
	eocd := -1
	for i := len(base) - 22; i >= max(0, len(base) - 65557); i -= 1 {
		if base[i] == 0x50 && base[i + 1] == 0x4b && base[i + 2] == 5 && base[i + 3] == 6 { eocd = i; break }
	}
	if eocd < 0 { return false }
	count, _ := endian.get_u16(base[eocd + 10:], .Little)
	cd_off, _ := endian.get_u32(base[eocd + 16:], .Little)
	pos := int(cd_off)
	for _ in 0 ..< count {
		if pos + 46 > len(base) { return false }
		if sig, _ := endian.get_u32(base[pos:], .Little); sig != 0x02014b50 { return false }
		method, _ := endian.get_u16(base[pos + 10:], .Little)
		crc, _ := endian.get_u32(base[pos + 16:], .Little)
		csize, _ := endian.get_u32(base[pos + 20:], .Little)
		usize, _ := endian.get_u32(base[pos + 24:], .Little)
		nlen, _ := endian.get_u16(base[pos + 28:], .Little)
		elen, _ := endian.get_u16(base[pos + 30:], .Little)
		clen, _ := endian.get_u16(base[pos + 32:], .Little)
		lho, _ := endian.get_u32(base[pos + 42:], .Little)
		name := string(base[pos + 46:pos + 46 + int(nlen)])
		lnlen, _ := endian.get_u16(base[int(lho) + 26:], .Little)
		lelen, _ := endian.get_u16(base[int(lho) + 28:], .Little)
		data_off := int(lho) + 30 + int(lnlen) + int(lelen)
		if data_off + int(csize) > len(base) { return false }
		zip_add(z, strings.clone(name), method, crc, usize, base[data_off:data_off + int(csize)], method == 0 ? 4 : 0)
		pos += 46 + int(nlen) + int(elen) + int(clen)
	}
	return true
}

// ---------------- export ----------------

sanitize_package :: proc(name: string) -> string {
	sb := strings.builder_make(context.temp_allocator)
	for c in transmute([]byte)strings.to_lower(name, context.temp_allocator) {
		if (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') { strings.write_byte(&sb, c) }
	}
	s := strings.to_string(sb)
	if s == "" || (s[0] >= '0' && s[0] <= '9') { s = fmt.tprintf("game%s", s) }
	return s
}

xml_escape :: proc(s: string) -> string {
	r, _ := strings.replace_all(s, "&", "&amp;", context.temp_allocator)
	r, _ = strings.replace_all(r, "<", "&lt;", context.temp_allocator)
	r, _ = strings.replace_all(r, "\"", "&quot;", context.temp_allocator)
	return r
}

export_android :: proc(project: engine.Project, project_dir: string, pack: []byte, template_dir, out_dir: string, install: bool) -> bool {
	tools, tok := find_android_tools()
	if !tok { return false }

	read_t :: proc(dir, name: string) -> ([]byte, bool) {
		b, ok := engine.read_file(fmt.tprintf("%s/%s", dir, name))
		if !ok { fmt.eprintfln("export template incomplete: %s/%s missing (build.ps1 -Template android, or download the templates: docs/EXPORT.md)", dir, name) }
		return b, ok
	}
	main_so := read_t(template_dir, "libmain.so") or_return
	sdl_so := read_t(template_dir, "libSDL2.so") or_return
	dex := read_t(template_dir, "classes.dex") or_return
	manifest_tmpl := read_t(template_dir, "AndroidManifest.xml.tmpl") or_return

	name := strings.trim_space(project.name)
	pkg := project.package_name != "" ? project.package_name : fmt.tprintf("dev.nuvia.%s", sanitize_package(name))
	orientation := "sensorLandscape"
	switch project.orientation {
	case "portrait": orientation = "sensorPortrait"
	case "auto":     orientation = "fullSensor"
	case "landscape": orientation = "sensorLandscape"
	case: if project.height > project.width { orientation = "sensorPortrait" }
	}

	stage := fmt.tprintf("%s/.apk_staging", out_dir)
	os.remove_all(stage)
	os.make_directory_all(fmt.tprintf("%s/res/mipmap-xxxhdpi", stage))
	defer if os.get_env("NUVIA_KEEP_STAGING", context.temp_allocator) == "" { os.remove_all(stage) }

	manifest := string(manifest_tmpl)
	for kv in ([][2]string{{"@PACKAGE@", pkg}, {"@VERSION_CODE@", fmt.tprintf("%d", project.version_code)}, {"@VERSION_NAME@", project.version}, {"@LABEL@", xml_escape(name)}, {"@ORIENTATION@", orientation}}) {
		manifest, _ = strings.replace_all(manifest, kv[0], kv[1], context.temp_allocator)
	}
	engine.write_file(fmt.tprintf("%s/AndroidManifest.xml", stage), transmute([]byte)manifest)

	icon, iok := engine.read_file(fmt.tprintf("%s/%s", project_dir, project.icon))
	if project.icon == "" || !iok { icon, iok = engine.read_file(fmt.tprintf("%s/ic_launcher.png", template_dir)) }
	if iok { engine.write_file(fmt.tprintf("%s/res/mipmap-xxxhdpi/ic_launcher.png", stage), icon) }

	compiled := fmt.tprintf("%s/res.zip", stage)
	base_apk := fmt.tprintf("%s/base.apk", stage)
	if iok { run_tool("aapt2 compile", {tools.aapt2, "compile", "--dir", fmt.tprintf("%s/res", stage), "-o", compiled}) or_return }
	link := make([dynamic]string, context.temp_allocator)
	append(&link, tools.aapt2, "link", "-o", base_apk, "--manifest", fmt.tprintf("%s/AndroidManifest.xml", stage), "-I", tools.android_jar)
	if iok { append(&link, compiled) }
	run_tool("aapt2 link", link[:]) or_return

	base, bok := engine.read_file(base_apk)
	if !bok { fmt.eprintln("aapt2 produced no base.apk"); return false }
	z: Zip_Out
	if !zip_copy_entries(&z, base) { fmt.eprintln("cannot read aapt2's base.apk"); return false }
	zip_add_stored(&z, "classes.dex", dex)
	zip_add_stored(&z, "lib/arm64-v8a/libmain.so", main_so)
	zip_add_stored(&z, "lib/arm64-v8a/libSDL2.so", sdl_so)
	zip_add_stored(&z, "assets/game.npk", pack)
	unsigned := fmt.tprintf("%s/unsigned.apk", stage)
	if !engine.write_file(unsigned, zip_finish(&z)) { fmt.eprintln("cannot write", unsigned); return false }

	ks := debug_keystore(tools) or_return
	apk := fmt.tprintf("%s/%s.apk", out_dir, name)
	os.remove(apk)
	run_tool("apksigner sign", {tools.java, "-jar", tools.apksigner_jar, "sign", "--ks", ks, "--ks-pass", "pass:android", "--key-pass", "pass:android",
		"--min-sdk-version", fmt.tprintf("%d", ANDROID_MIN_API), "--v4-signing-enabled", "false", "--alignment-preserved", "true", "--out", apk, unsigned}) or_return
	fmt.printfln("Exported '%s' for android -> %s  (package %s, signed with the debug key)", name, apk, pkg)

	if install {
		fmt.println("installing on the connected device (adb)...")
		run_tool("adb install", {tools.adb, "install", "-r", apk}) or_return
		run_tool("adb launch", {tools.adb, "shell", "monkey", "-p", pkg, "-c", "android.intent.category.LAUNCHER", "1"}) or_return
		fmt.printfln("launched %s; logs: adb logcat -s Nuvia SDL SDL/APP", pkg)
	}
	return true
}
