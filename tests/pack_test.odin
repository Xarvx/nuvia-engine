package tests

import "base:runtime"
import "core:encoding/endian"
import "core:mem"
import "core:os"
import "core:strings"
import "core:sync"
import "core:testing"
import "../src/engine"
import ks "../src/kscript"

// Exported games read their files out of one big pack: nobody may free a piece of it.
@(test)
sounds_from_a_pack :: proc(t: ^testing.T) {
	sync.guard(&engine_g_lock)
	old_g, old_vfs := engine.g, engine.vfs
	defer { engine.g = old_g; engine.vfs = old_vfs }
	context.allocator = runtime.default_allocator()
	engine.g = new(engine.Engine)

	wav, err := os.read_entire_file("examples/sparks/sounds/click.wav", context.allocator)
	if !testing.expect(t, err == nil) { return }
	NAME :: "pack_test_click.wav"
	pack := make([dynamic]u8)
	head: [8]u8
	copy(head[:], engine.NPK_MAGIC)
	endian.put_u32(head[4:], .Little, 1)
	append(&pack, ..head[:])
	entry: [2 + len(NAME) + 16]u8
	endian.put_u16(entry[:], .Little, len(NAME))
	copy(entry[2:], NAME)
	endian.put_u64(entry[2 + len(NAME):], .Little, u64(len(head) + len(entry)))
	endian.put_u64(entry[2 + len(NAME) + 8:], .Little, u64(len(wav)))
	append(&pack, ..entry[:])
	append(&pack, ..wav)
	if !testing.expect(t, engine.vfs_mount_pack(pack[:])) { return }

	_ = engine.localized_path(NAME) // so that its cache does not count below
	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator)
	track.bad_free_callback = mem.tracking_allocator_bad_free_callback_add_to_array
	context.allocator = mem.tracking_allocator(&track)
	s := engine.load_sound(NAME)
	testing.expect(t, s.frames > 0)
	for b in track.bad_free_array { testing.expectf(t, false, "freed something that is not its own: %v", b.location) }
	testing.expect(t, engine.load_sound(NAME) == s)
}

@(test)
paths_have_one_name :: proc(t: ^testing.T) {
	for c in ([][2]string{{"a/b.png", "a/b.png"}, {"res://a/b.png", "a/b.png"}, {"./a//b.png", "a/b.png"}, {"a\\x\\..\\b.png", "a/b.png"}, {"../a", "../a"}, {"a/", "a"}, {"C:/x/./y", "C:/x/y"}, {"//host/x", "//host/x"}, {"", ""}}) {
		testing.expect_value(t, engine.normalize_path(c[0]), c[1])
	}
}

// What the exporter packs is what the game reads, whatever the capitals; a damaged pack is refused and changes nothing.
@(test)
a_packed_project :: proc(t: ^testing.T) {
	sync.guard(&engine_g_lock)
	old := engine.vfs
	defer engine.vfs = old
	engine.vfs = {}
	DIR :: "build/pack_test"
	os.make_directory_all(DIR + "/ui/export")
	os.make_directory_all(DIR + "/export")
	defer os.remove_all(DIR)
	for f in ([][2]string{{"project.nuvia", "name = x\nkonsole = on\n"}, {"ui/export/a.txt", "inside"}, {"ui/Hero.txt", "hero"}, {"empty.txt", ""}, {"export/old.txt", "no"}, {".hidden", "no"}}) {
		testing.expect(t, engine.write_file_whole(strings.concatenate({DIR, "/", f[0]}, context.temp_allocator), transmute([]byte)f[1]))
	}
	pack, ok := engine.pack_directory(DIR, "off")
	if !testing.expect(t, ok) { return }
	defer delete(pack)
	for cut in ([]int{0, 5, 20, 60}) { testing.expect(t, !engine.vfs_mount_pack(pack[:cut])) }
	testing.expect(t, engine.vfs.pack == nil)
	if !testing.expect(t, engine.vfs_mount_pack(pack)) { return }
	defer { delete(engine.vfs.entries); for k in engine.vfs.told { delete(k) }; delete(engine.vfs.told) }
	testing.expect_value(t, len(engine.vfs.entries), 4)
	read :: proc(path: string) -> string { b, found := engine.vfs_read(path); return found ? string(b) : "<none>" }
	testing.expect_value(t, read("ui/export/a.txt"), "inside")
	testing.expect_value(t, read("ui/hero.TXT"), "hero")
	testing.expect_value(t, read("ui/x/../Hero.txt"), "hero")
	testing.expect_value(t, read("empty.txt"), "")
	testing.expect_value(t, read("export/old.txt"), "<none>")
	testing.expect_value(t, read("project.nuvia"), "name = x\nkonsole = off\n")
}

// Saving the settings keeps the comments, the order and what this version does not know.
@(test)
project_settings_text :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	warnings: [dynamic]string
	before := "\xEF\xBB\xBF# my game\nheight = 720\nname = \"Say \\\"hi\\\"\"\n\nfuture = 3\ninput.jump = Space\nwidth = wide\n"
	p := engine.parse_project(before, &warnings)
	testing.expect_value(t, p.name, "Say \"hi\"")
	testing.expect_value(t, p.width, 1280)
	testing.expect_value(t, len(warnings), 2) // future, width
	p.height = 360
	p.inputs = nil
	text := engine.project_text(p, before)
	testing.expectf(t, strings.has_prefix(text, "# my game\nheight = 360\nname = \"Say \\\"hi\\\"\"\n\nfuture = 3\nwidth = 1280\n"), "%s", text)
	testing.expect(t, !strings.contains(text, "input.jump"))
	again := engine.parse_project(text)
	testing.expect(t, again.name == p.name && again.height == 360 && again.width == 1280)
	testing.expect_value(t, engine.project_text(again, text), text)
}

@(test)
what_a_check_finds :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		look :: proc(inside := "") -> (count: int, said: string) {
			g := engine.g
			g.edit_mode = true
			ks.forget_reported(&g.interp)
			text, _ := engine.vfs_read_string("project.nuvia")
			g.project = engine.parse_project(text)
			count = engine.check_project(inside)
			engine.scenes_forget()
			return count, what_it_said()
		}
		GOOD :: "extends Node2D\nconst LEVELS = [\"level2.nscn\", \"main.nscn\"]\nfunc _ready():\n    Audio.play(\"sounds/hit.wav\")\n    var s = \"level\" + str(3) + \".nscn\"\n    print(\"cannot find photo.png\", s, \".ks\", \"a.txt\")\n    Game.asset(\"art/logo.png\")\n"
		files := [][2]string{
			{"project.nuvia", "name = \"T\"\nmain_scene = \"main.nscn\"\nautoload.Score = score.ks\n"},
			{"main.nscn", "[Node2D] Main\n    script = \"main.ks\"\n    [level2.nscn] L\n"}, {"level2.nscn", "[Node2D] Level\n"},
			{"main.ks", GOOD}, {"score.ks", "extends Node\nvar points = 0\n"}, {"sounds/hit.wav", "x"}, {"art/logo.es.png", "x"},
			{".hidden/bad.ks", "func (\n"}, {"export/bad.ks", "func (\n"},
		}
		project_with(..files)
		count, said := look()
		testing.expect_value(t, count, 4)
		testing.expect_value(t, said, "")

		more := make([dynamic][2]string, context.temp_allocator)
		append(&more, ..files)
		more[0][1] = "name = \"T\"\nmain_scene = \"Main.nscn\"\nautoload.Score = points.ks\nautoload.Input = score.ks\nicon = icon.png\n"
		more[1][1] = "[Node2D] Main\n    script = \"main.ks\"\n    [Level2.nscn] L\n    [Label] T\n        font = \"none.ttf\"\n"
		append(&more, [2]string{"bad/broken.ks", "func f(:\n"}, [2]string{"bad/broken.nscn", "[Node2D A\n"},
			[2]string{"bad/odd.ks", "extends Node\nfunc f():\n    Game.change_scene(\"bad/nothing.nscn\")\n    Audio.play(\"Sounds/hit.wav\")\n"},
			[2]string{"bad/odd.nscn", "[Node2D] A\n    positon = 1\n    [Sprite2D] B\n        texture = \"none.png\"\n"})
		project_with(..more[:])
		count, said = look()
		testing.expect_value(t, count, 8)
		for want in ([]string{
			"project.nuvia: main_scene: the file is called main.nscn, not Main.nscn", "project.nuvia: autoload.Score: there is no file points.ks", "autoload.Input: the engine already has something with that name", "icon: there is no file icon.png",
			"main.nscn:5: the font none.ttf cannot be read: it is not there", "bad/broken.ks:1", "bad/broken.nscn:1: missing ']'",
			"bad/odd.ks:3: there is no file bad/nothing.nscn", "bad/odd.ks:4: the file is called sounds/hit.wav, not Sounds/hit.wav", "bad/odd.nscn:2: a Node2D has no 'positon'", "bad/odd.nscn:4: the picture none.png is not there",
		}) { testing.expectf(t, strings.contains(said, want), "it does not say %q:\n%s", want, said) }
		when ODIN_OS == .Windows { testing.expect(t, strings.contains(said, "main.nscn:3: the file is called level2.nscn, not Level2.nscn")) }

		// only a folder, or only a file
		count, said = look("bad")
		testing.expect(t, count == 4 && !strings.contains(said, "project.nuvia") && strings.contains(said, "bad/broken.ks:1"))
		count, said = look("score.ks")
		testing.expect(t, count == 1 && said == "")
	})
}
