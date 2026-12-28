package tests

import "base:runtime"
import "core:encoding/endian"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:sync"
import "core:testing"
import "../src/command"
import "../src/engine"

// ---------------- what is written after `nuvia` ----------------

@(test)
words_and_options :: proc(t: ^testing.T) {
	call, problem := command.understand({"run", "game", "--scene", "x.nscn"})
	testing.expect_value(t, problem, "")
	testing.expect(t, len(call.words) == 1 && call.words[0] == "game" && call.options["--scene"] == "x.nscn")
	call, problem = command.understand({"export", "-o=out/x", "linux", "--debug", "my game"})
	testing.expect_value(t, problem, "")
	testing.expect(t, len(call.words) == 2 && call.words[1] == "my game" && call.options["-o"] == "out/x" && "--debug" in call.options)
	for bad in ([][2]string{
		{"patata", "there is no command 'patata'"}, {"run --scen x", "'run' has no option --scen"}, {"run --scene", "--scene needs a <scene.nscn> after it"},
		{"run a b", "'run' does not know what to do with 'b'"}, {"new", "'new' needs something more"}, {"export linux --debug=1", "--debug takes no value"},
	}) {
		_, problem = command.understand(strings.fields(bad[0], context.temp_allocator))
		testing.expect_value(t, problem, bad[1])
	}
	seen := make(map[string]bool, context.temp_allocator)
	for c in command.COMMANDS { testing.expect(t, !seen[c.name] && c.help != "" && c.run != nil && c.most >= c.least, c.name); seen[c.name] = true }
}

@(test)
names_for_files_and_systems :: proc(t: ^testing.T) {
	for c in ([][2]string{
		{"Sparks", "Sparks"}, {"AC/DC: live?", "AC DC live"}, {"  ..hidden.  ", "hidden"}, {"-rf", "rf"}, {"a\tb\nc", "a b c"}, {"***", "game"}, {"", "game"},
		{"Nul", "_Nul"}, {"com1.x", "_com1.x"}, {"Common", "Common"}, {"冒险 ñandú", "冒险 ñandú"}, {"\xff\xfe", "game"},
	}) { testing.expect_value(t, engine.file_name_of(c[0]), c[1]) }
	long := engine.file_name_of(strings.repeat("冒", 100, context.temp_allocator))
	testing.expect(t, len(long) <= 80 && len(long) % 3 == 0)

	testing.expect_value(t, command.id_of("My Game!"), "mygame")
	testing.expect_value(t, command.id_of("2048"), "game2048")
	testing.expect(t, command.id_of("冒险") != command.id_of("冒") && strings.has_prefix(command.id_of("冒险"), "game"))
	for id in ([]string{"com.studio.game", "a.b", "Dev.nuvia_x.g2"}) { testing.expect_value(t, engine.package_problem(id), "") }
	for id in ([]string{"", "game", "com.", ".com.x", "com..x", "com.2d", "com.my game", "com.my-game", "com._x", "cóm.x"}) { testing.expect(t, engine.package_problem(id) != "", id) }

	for c in ([][3]string{{"/a/b", "/a/b", ""}, {"/a/b", "/a/b/export/x", "export/x"}, {"/a/b", "/a/bc", "-"}, {"/a/b", "/a", "-"}}) {
		rel, inside := command.folder_inside(c[0], c[1])
		testing.expect_value(t, inside ? rel : "-", c[2])
	}
	for c in ([][2]string{{"36.0.0", "36 0 0 0"}, {"android-35", "35 0 0 0"}, {"36.1", "36 1 0 0"}, {"37.0.0-rc1", "-"}, {"android-Baklava", "-"}, {"", "-"}}) {
		v, ok := command.version_in(c[0])
		testing.expect_value(t, ok ? fmt.tprintf("%d %d %d %d", v[0], v[1], v[2], v[3]) : "-", c[1])
	}
}

// ---------------- the files of the games ----------------

@(private = "file")
Entry :: struct { path: string, data: []byte, can_run: bool }

// A .tar, as the program that opens it reads it.
@(private = "file")
tar_read :: proc(t: ^testing.T, tar: []byte) -> []Entry {
	text :: proc(b: []byte) -> string { s := string(b); if i := strings.index_byte(s, 0); i >= 0 { s = s[:i] }; return s }
	octal :: proc(b: []byte) -> (n: int) { for c in text(b) { if c >= '0' && c <= '7' { n = n * 8 + int(c - '0') } }; return }
	list := make([dynamic]Entry, context.temp_allocator)
	at := 0
	for at + 512 <= len(tar) && tar[at] != 0 {
		h := tar[at:][:512]
		sum := 0
		for b, i in h { sum += i >= 148 && i < 156 ? ' ' : int(b) }
		testing.expect_value(t, octal(h[148:156]), sum)
		testing.expect_value(t, string(h[257:265]), "ustar\x0000")
		path := text(h[:100])
		if before := text(h[345:500]); before != "" { path = fmt.tprintf("%s/%s", before, path) }
		size := octal(h[124:136])
		append(&list, Entry{path, tar[at + 512:][:size], octal(h[100:108]) & 0o100 != 0})
		at += 512 + (size + 511) / 512 * 512
	}
	testing.expect_value(t, len(tar) - at, 1024)
	return list[:]
}

@(private = "file")
DESK :: "build/test_export"

@(private = "file")
put :: proc(path: string, data: string) {
	full := fmt.tprintf("%s/%s", DESK, path)
	os.make_directory_all(full[:strings.last_index_byte(full, '/')])
	_ = engine.write_file(full, transmute([]byte)data)
}

// `nuvia export`, from the words to the file, with a template that is made up.
@(private = "file")
exporting :: proc(t: ^testing.T, body: proc(t: ^testing.T, program: string)) {
	sync.guard(&engine_g_lock)
	old, old_vfs := engine.g, engine.vfs
	defer { engine.g = old; engine.vfs = old_vfs }
	context.allocator = runtime.default_allocator()
	engine.vfs = {}
	os.remove_all(DESK)
	defer os.remove_all(DESK)
	m := engine.runtime_mark()
	m.quick = 1
	mark := string(([^]byte)(&m)[:size_of(m)])
	for name in ([]string{"linux_x86_64", "macos_arm64"}) {
		put(fmt.tprintf("bin/templates/%s/nuvia", name), fmt.tprintf("a program %s and more", mark))
		put(fmt.tprintf("bin/templates/%s/libSDL2.so", name), "a library")
		put(fmt.tprintf("bin/templates/%s/.hidden", name), "no")
	}
	put("game/project.nuvia", "name = \"AC/DC: \\\"live\\\"\"\nversion = 1.2\nicon = icon.png\nkonsole = on\n")
	put("game/main.nscn", "[Node2D] Main\n")
	icon, _ := engine.read_file("examples/sparks/icon.png")
	if len(icon) == 0 { square := [4]u8{255, 0, 0, 255}; icon = engine.png_of(square[:], 1, 1) }
	put("game/icon.png", string(icon))
	body(t, DESK + "/bin/nuvia.exe")
}

@(test)
a_game_for_linux_and_macos :: proc(t: ^testing.T) {
	exporting(t, proc(t: ^testing.T, program: string) {
		testing.expect_value(t, command.obey({"export", "linux", DESK + "/game"}, program), 0)
		tar, _ := engine.read_file(DESK + "/game/export/linux/AC DC live.linux.tar")
		list := tar_read(t, tar)
		if !testing.expect_value(t, len(list), 4) { return }
		testing.expect(t, list[0].path == "AC DC live/acdclive" && list[0].can_run && strings.has_prefix(string(list[0].data), "a program"))
		testing.expect(t, list[1].path == "AC DC live/libSDL2.so" && string(list[1].data) == "a library")
		testing.expect(t, list[2].path == "AC DC live/game.npk" && !list[2].can_run)
		testing.expect(t, list[3].path == "AC DC live/run.sh" && list[3].can_run && strings.contains(string(list[3].data), "./acdclive"))
		testing.expect(t, engine.vfs_mount_pack(list[2].data))
		settings, _ := engine.vfs_read_string("project.nuvia")
		testing.expect(t, strings.has_suffix(settings, "konsole = on\n"))
		engine.vfs.pack = nil

		testing.expect_value(t, command.obey({"export", "macos", DESK + "/game", "-o", DESK + "/out"}, program), 0)
		tar, _ = engine.read_file(DESK + "/out/AC DC live.macos.tar")
		list = tar_read(t, tar)
		if !testing.expect_value(t, len(list), 5) { return }
		testing.expect_value(t, list[0].path, "AC DC live.app/Contents/Info.plist")
		for part in ([]string{"<string>AC/DC: &quot;live&quot;</string>", "<string>dev.nuvia.acdclive</string>", "<key>CFBundleIconFile</key>"}) { testing.expect(t, strings.contains(string(list[0].data), part), part) }
		testing.expect(t, list[3].path == "AC DC live.app/Contents/Resources/icon.icns" && strings.has_prefix(string(list[3].data), "icns"))
		size, _ := endian.get_u32(list[3].data[4:], .Big)
		testing.expect_value(t, int(size), len(list[3].data))
	})
}

@(test)
what_cannot_be_exported :: proc(t: ^testing.T) {
	exporting(t, proc(t: ^testing.T, program: string) {
		no :: proc(t: ^testing.T, program: string, words: ..string) { testing.expect(t, command.obey(words, program) != 0, strings.join(words, " ", context.temp_allocator)) }
		no(t, program, "export", "linux", DESK) // it is not a project
		no(t, program, "export", "amiga", DESK + "/game")
		no(t, program, "export", "linux", DESK + "/game", "-o", DESK + "/game") // among its own files
		no(t, program, "export", "linux", DESK + "/game", "--install")
		no(t, program, "export", "linux", DESK + "/game", "--aab")
		no(t, program, "export", "android", DESK + "/game", "--aab", "--debug")
		no(t, program, "export", "android", DESK + "/game") // there is no template
		testing.expect(t, !os.exists(DESK + "/game/export"))

		// the folder where it is left, when it is one of the project, is not part of the next game
		for _ in 0 ..< 2 { testing.expect_value(t, command.obey({"export", "linux", DESK + "/game", "-o", DESK + "/game/dist"}, program), 0) }
		tar, _ := engine.read_file(DESK + "/game/dist/AC DC live.linux.tar")
		testing.expect(t, engine.vfs_mount_pack(tar_read(t, tar)[2].data))
		testing.expect_value(t, len(engine.vfs.entries), 3)
		engine.vfs.pack = nil

		// what `export_skip` leaves out is not in it, and does not matter if it is broken; but the game has to be able to start
		put("game/drafts/a.ks", "func f(:\n")
		no(t, program, "export", "linux", DESK + "/game")
		put("game/project.nuvia", "export_skip = drafts, *.PSD\n")
		put("game/art/hero.psd", "layers")
		testing.expect_value(t, command.obey({"export", "linux", DESK + "/game", "-o", DESK + "/out"}, program), 0)
		tar, _ = engine.read_file(DESK + "/out/Nuvia Game.linux.tar")
		testing.expect(t, engine.vfs_mount_pack(tar_read(t, tar)[2].data))
		testing.expect(t, len(engine.vfs.entries) == 4 && engine.vfs_exists("icon.png") && !engine.vfs_exists("art/hero.psd") && !engine.vfs_exists("drafts/a.ks"))
		engine.vfs.pack = nil
		put("game/project.nuvia", "export_skip = main.nscn\n")
		os.remove(DESK + "/game/drafts/a.ks")
		no(t, program, "export", "linux", DESK + "/game")
		put("game/project.nuvia", "")

		put("game/main.ks", "func f(:\n")
		no(t, program, "export", "linux", DESK + "/game") // what is broken
	})
}

// The lists of an .aab, as Google's bundletool 1.18.3 writes them for the same game.
@(test)
the_lists_of_an_aab :: proc(t: ^testing.T) {
	hex :: proc(data: []byte) -> string { sb := strings.builder_make(context.temp_allocator); for b in data { fmt.sbprintf(&sb, "%02x", b) }; return strings.to_string(sb) }
	testing.expect_value(t, hex(command.bundle_config()), "0a081206312e31382e3312061204080110021a110a0f6173736574732f67616d652e6e706b")
	testing.expect_value(t, hex(command.bundle_native()), "0a150a0d6c69622f61726d36342d76386112040a020803")
	testing.expect_value(t, hex(command.bundle_assets()), "0a0a0a066173736574731200")
	for c in ([][2]string{
		{"AndroidManifest.xml", "base/manifest/AndroidManifest.xml"}, {"classes.dex", "base/dex/classes.dex"}, {"resources.pb", "base/resources.pb"},
		{"res/mipmap/ic.png", "base/res/mipmap/ic.png"}, {"assets/game.npk", "base/assets/game.npk"},
	}) { testing.expect_value(t, command.bundle_place(c[0]), c[1]) }

	LIST :: "Keystore type: PKCS12\r\n\r\nYour keystore contains 3 entries\r\n\r\nAlias name: my, game\r\nCreation date: Dec 28, 2026\r\nEntry type: PrivateKeyEntry\r\nCertificate chain length: 1\r\n\r\nAlias name: friend\r\nEntry type: trustedCertEntry\r\n\r\nAlias name: other\r\nEntry type: PrivateKeyEntry\r\n"
	names := command.key_names(LIST)
	testing.expect(t, len(names) == 2 && names[0] == "my, game" && names[1] == "other")
	testing.expect_value(t, len(command.key_names("")), 0)
	for c in ([][2]string{{"C:/keys/My Game.keystore", "mygame"}, {"studio-2.jks", "studio-2"}, {"/home/a/ключ.keystore", "game"}}) { testing.expect_value(t, command.key_name_for(c[0]), c[1]) }
}

@(test)
starting_a_project :: proc(t: ^testing.T) {
	exporting(t, proc(t: ^testing.T, program: string) {
		put("old/main.ks", "mine")
		testing.expect_value(t, command.obey({"new", DESK + "/old", "Say \"hi\""}, program), 0)
		mine, _ := engine.read_file(DESK + "/old/main.ks")
		testing.expect_value(t, string(mine), "mine")
		text, _ := engine.read_file(DESK + "/old/project.nuvia")
		testing.expect_value(t, engine.parse_project(string(text)).name, "Say \"hi\"")
		testing.expect(t, command.obey({"new", DESK + "/old"}, program) != 0) // there is one already

		testing.expect_value(t, command.obey({"new", "--empty", DESK + "/a/New One"}, program), 0)
		testing.expect(t, !os.exists(DESK + "/a/New One/main.ks"))
		text, _ = engine.read_file(DESK + "/a/New One/project.nuvia")
		testing.expect_value(t, engine.parse_project(string(text)).name, "New One")
		testing.expect_value(t, command.obey({"check", DESK + "/a/New One"}, program), 0)
		root, inside, ok := command.project_of(DESK + "/a/New One/main.nscn")
		testing.expect(t, ok && inside == "main.nscn" && strings.has_suffix(root, "/a/New One"))
	})
}

// The name, the version and the icon of a game, inside the program: put in this same one, which nobody is going to run.
@(test)
a_program_with_the_icon_of_the_game :: proc(t: ^testing.T) {
	when ODIN_OS == .Windows {
		path, _ := os.get_executable_path(context.temp_allocator)
		exe, read := engine.read_file(path)
		if !testing.expect(t, read) { return }
		defer delete(exe)
		pixels := [16]u8{255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 0, 0, 0, 0}
		x := command.Export{name = "Sparks", id = "sparks", icon = {pixels[:], 2, 2}}
		x.project.name, x.project.version = "Sparks", "1.2.3"
		out, ok := command.exe_dress(exe, &x)
		if !testing.expect(t, ok) { return }
		defer delete(out)

		number :: proc(b: []byte, at, size: int) -> int { n := 0; for i in 0 ..< size { n |= int(b[at + i]) << uint(i * 8) }; return n }
		pe := number(out, 0x3C, 4)
		head := pe + 24
		count, sections := number(out, pe + 6, 2), head + number(out, pe + 20, 2)
		testing.expect_value(t, count, number(exe, pe + 6, 2) + 1)
		testing.expect_value(t, number(out, head + 68, 2), 2) // it opens no terminal
		last := sections + (count - 1) * 40
		testing.expect_value(t, number(out, last + 16, 4) + number(out, last + 20, 4), len(out))
		testing.expect_value(t, number(out, head + 56, 4), (number(out, last + 12, 4) + number(out, last + 8, 4) + 4095) / 4096 * 4096)

		things := make([dynamic]command.Resource, context.temp_allocator)
		command.exe_resources(out, sections, count, number(out, head + 128, 4), &things)
		icons, lists, versions := 0, 0, 0
		for r in things {
			switch r.kind {
			case command.ICON: icons += 1
			case command.ICONS: lists += 1; testing.expect_value(t, number(r.data, 4, 2), 7)
			case command.VERSION:
				versions += 1
				testing.expect_value(t, number(r.data, 0, 2), len(r.data))
				testing.expect(t, strings.contains(string(r.data), "S\x00p\x00a\x00r\x00k\x00s\x00"))
			}
		}
		testing.expect(t, icons == 7 && lists == 1 && versions == 1)

		// cut anywhere, it is not touched and nothing breaks
		for size in ([]int{0, 100, 0x3F0, 0x400, 0x500}) { _, fine := command.exe_dress(exe[:size], &x); testing.expect(t, !fine || size >= 0x400) }
	}
}

@(test)
pictures_as_icons :: proc(t: ^testing.T) {
	two := [8]u8{200, 100, 50, 255, 0, 0, 0, 0} // one seen and one that is not
	p := engine.Picture{two[:], 2, 1}
	big := engine.picture_square(p, 4) // in the middle, in blocks
	testing.expect(t, big[(1 * 4 + 1) * 4 + 3] == 255 && big[(1 * 4 + 2) * 4 + 3] == 0 && big[3] == 0)
	small := engine.picture_square(p, 1) // half of it is seen, with its colour
	testing.expect_value(t, [4]u8{small[0], small[1], small[2], small[3]}, [4]u8{200, 100, 50, 128})
	// one that is not small grows without steps: from black to white, all the grays there are in between
	half := make([]u8, 100 * 100 * 4, context.temp_allocator)
	for i in 0 ..< 100 * 100 { v := u8(i % 100 < 50 ? 0 : 255); copy(half[i * 4:], []u8{v, v, v, 255}) }
	row := engine.picture_square({half, 100, 100}, 200)[100 * 200 * 4:]
	testing.expect(t, row[0] == 0 && row[98 * 4] == 0 && row[99 * 4] == 64 && row[100 * 4] == 191 && row[101 * 4] == 255 && row[199 * 4 + 3] == 255)
	again, ok := engine.picture_read(engine.png_of(two[:], 2, 1))
	defer engine.picture_free(&again)
	testing.expect(t, ok && again.w == 2 && again.h == 1 && again.pixels[0] == 200 && again.pixels[7] == 0)
}

// What a phone shows of the icon of a game, whatever its shape is.
@(test)
the_icon_of_a_phone :: proc(t: ^testing.T) {
	SIDE, MIDDLE :: 432, 216
	at :: proc(layer: []u8, x, y: int) -> [4]u8 { c := layer[(y * SIDE + x) * 4:]; return {c[0], c[1], c[2], c[3]} }
	made :: proc(side: int, paint: proc(x, y: int) -> [4]u8) -> engine.Picture {
		pixels := make([]u8, side * side * 4, context.temp_allocator)
		for y in 0 ..< side { for x in 0 ..< side { c := paint(x, y); copy(pixels[(y * side + x) * 4:], c[:]) } }
		return {pixels, side, side}
	}
	// one that fills its square, with round corners: it fills everything, with the colour that is nearest
	layer, whole := command.icon_layer(made(64, proc(x, y: int) -> [4]u8 {
		corner := [2]int{max(8 - x, x - 55, 0), max(8 - y, y - 55, 0)}
		if corner.x * corner.x + corner.y * corner.y > 64 { return {} }
		return x < 32 ? {200, 0, 0, 255} : {0, 0, 200, 255}
	}))
	testing.expect(t, whole)
	for y in 0 ..< SIDE { for x in 0 ..< SIDE { if c := at(layer, x, y); c != {200, 0, 0, 255} && c != {0, 0, 200, 255} { testing.expectf(t, false, "%d, %d: %v", x, y, c); return } } }
	testing.expect(t, at(layer, 0, 0).r == 200 && at(layer, SIDE - 1, SIDE - 1).b == 200 && at(layer, 100, 430).r == 200)
	// a drawing that is small and at a side: in the middle, and as big as it can be inside of the circle that nobody cuts
	layer, whole = command.icon_layer(made(100, proc(x, y: int) -> [4]u8 { return x >= 5 && x < 35 && y >= 50 && y < 80 ? {0, 200, 0, 255} : {} }))
	testing.expect(t, !whole)
	x0, x1, y0, y1, most := SIDE, 0, SIDE, 0, 0
	for y in 0 ..< SIDE {
		for x in 0 ..< SIDE {
			if at(layer, x, y).a == 0 { continue }
			x0, x1, y0, y1 = min(x0, x), max(x1, x), min(y0, y), max(y1, y)
			most = max(most, (x - MIDDLE) * (x - MIDDLE) + (y - MIDDLE) * (y - MIDDLE))
		}
	}
	testing.expectf(t, abs(x0 + x1 - SIDE) <= 4 && abs(y0 + y1 - SIDE) <= 4, "from %d to %d, and from %d to %d", x0, x1, y0, y1)
	testing.expectf(t, most <= 134 * 134 && most > 128 * 128, "%d", most)
	// one with nothing to see is no reason to break
	_, whole = command.icon_layer(made(8, proc(x, y: int) -> [4]u8 { return {} }))
	testing.expect(t, !whole)

	testing.expect(t, strings.contains(command.phone_problem("adb.exe: no devices/emulators found"), "USB debugging"))
	testing.expect_value(t, command.phone_problem(" Failure [SOMETHING_NEW]\n"), "Failure [SOMETHING_NEW]")
}

// ---------------- ZIP ----------------

@(test)
zip_files :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	z: engine.Zip
	engine.zip_add(&z, "a.txt", transmute([]byte)string("hello"))
	engine.zip_add(&z, "lib/x.so", make([]byte, 5000), 16 << 10)
	engine.zip_add(&z, "empty", nil, 4)
	all, ok := engine.zip_end(&z)
	testing.expect(t, ok)
	at, count := 0, 0
	for f in engine.zip_next(all, &at) {
		if f.name == "lib/x.so" { testing.expect_value(t, (uintptr(raw_data(f.data)) - uintptr(raw_data(all))) % (16 << 10), 0) }
		count += 1
	}
	testing.expect_value(t, count, 3)
	hello, found := engine.zip_read(all, "a.txt")
	testing.expect(t, found && string(hello) == "hello")
	_, found = engine.zip_read(all, "b.txt")
	testing.expect(t, !found)

	// whatever is damaged, nothing is read out of its place
	for i in 0 ..< len(all) {
		if i > 200 && i < len(all) - 200 { continue }
		bad := make([]byte, len(all))
		for v in ([]byte{0, 1, 0x7F, 0xFF}) {
			copy(bad, all)
			bad[i] = v
			at = 0
			for f in engine.zip_next(bad, &at) { _ = f }
			_, _ = engine.zip_read(bad, "a.txt")
		}
	}
	for size in 0 ..< 60 { at = 0; _, more := engine.zip_next(all[:size], &at); testing.expect(t, !more) }
}
