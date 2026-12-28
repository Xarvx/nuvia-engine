package tests

import "core:math"
import "core:os"
import "core:strings"
import "core:testing"
import "core:time"
import "../src/engine"
import ks "../src/kscript"

RATE :: engine.AUDIO_RATE

// A .wav of 16 bits.
wav_file :: proc(rate, channels: int, samples: []i16) -> string {
	sb := strings.builder_make(context.temp_allocator)
	put :: proc(sb: ^strings.Builder, x: $T) { x := x; strings.write_bytes(sb, (transmute([^]u8)&x)[:size_of(T)]) }
	strings.write_string(&sb, "RIFF"); put(&sb, u32le(36 + len(samples) * 2)); strings.write_string(&sb, "WAVEfmt "); put(&sb, u32le(16))
	put(&sb, u16le(1)); put(&sb, u16le(channels)); put(&sb, u32le(rate)); put(&sb, u32le(rate * channels * 2)); put(&sb, u16le(channels * 2)); put(&sb, u16le(16))
	strings.write_string(&sb, "data"); put(&sb, u32le(len(samples) * 2))
	for x in samples { put(&sb, i16le(x)) }
	return strings.to_string(sb)
}

// What the sound card would get, some seconds of it.
@(private = "file")
hear :: proc(seconds: f32) -> [][2]f32 {
	out := make([][2]f32, int(seconds * RATE), context.temp_allocator)
	for left := out; len(left) > 0; left = left[min(1024, len(left)):] { engine.audio_mix(left[:min(1024, len(left))]) }
	return out
}

// How loud each side is: the top of the wave.
@(private = "file")
loudness :: proc(heard: [][2]f32) -> (l: [2]f32) { for s in heard { l = {max(l.x, abs(s.x)), max(l.y, abs(s.y))} }; return }

@(private = "file")
near :: proc(a, b: f32, off: f32 = 0.02) -> bool { return abs(a - b) <= off }

// Forgets the sounds and voices of the test before.
@(private = "file")
silence :: proc() {
	engine.audio_stop_all()
	hear(0.1)
	engine.audio_update(0)
	clear(&engine.audio.sounds)
	engine.audio.master, engine.audio.music, engine.audio.effects, engine.audio.squeeze = 1, 1, 1, 1
}

@(private = "file")
flat_wav :: proc(level: i16, seconds: f32) -> string { // a sound that is always the same
	samples := make([]i16, int(seconds * RATE), context.temp_allocator)
	for &x in samples { x = level }
	return wav_file(RATE, 1, samples)
}

@(test)
sounds_from_files :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		silence()
		beep := engine.load_sound("beep.ogg")
		testing.expect_value(t, beep.problem, "")
		testing.expect(t, beep.channels == 2 && beep.rate == 44100 && beep.samples != nil && abs(beep.frames - 22050) < 64)
		id := engine.audio_play(beep, 1, 1, false, false)
		l := loudness(hear(0.25))
		testing.expectf(t, near(l.x, 0.5, 0.05) && l.y < 0.03, "%v", l) // on the left
		testing.expect(t, engine.audio_is_playing(id))
		hear(0.3)
		testing.expect(t, !engine.audio_is_playing(id))

		// a long one is decoded as it is heard, and starts again without a gap
		song := engine.load_sound("song.ogg")
		testing.expect(t, song.problem == "" && song.samples == nil && song.channels == 1 && abs(song.frames - 220500) < 64)
		id = engine.audio_play(song, 1, 1, true, true)
		for second in 0 ..< 13 {
			heard := hear(1)
			l = loudness(heard[4000:40000])
			testing.expectf(t, near(l.x, f32(second % 10 + 1) / 12, 0.03) && l.x == l.y, "second %d: %v", second, l)
			quiet := 0
			for s in heard[2000:42000] { quiet = abs(s.x) < 0.001 ? quiet + 1 : 0; if quiet > 100 { break } }
			testing.expectf(t, quiet < 100, "there is a gap in second %d", second)
		}
		engine.audio_stop(id)
		hear(0.05)
		engine.audio_update(0)
		for v in engine.audio.voices { testing.expect(t, v.id == 0 && v.decoder == nil && v.part == nil) }

		// each kind of .wav gives the same
		tone :: proc(i, rate: int) -> f32 { return math.sin(f32(i) / f32(rate) * 300 * math.TAU) * 0.5 }
		for rate in ([]int{8000, 22050, 44100, 48000}) {
			for channels in 1 ..= 3 {
				samples := make([]i16, rate / 5 * channels, context.temp_allocator)
				for &x, i in samples { x = i % channels == 0 ? i16(tone(i / channels, rate) * 32767) : 0 }
				s := new(engine.Sound, context.temp_allocator)
				testing.expect_value(t, engine.sound_fill(s, transmute([]u8)wav_file(rate, channels, samples)), "")
				testing.expect_value(t, s.frames, rate / 5)
				engine.audio_play(s, 1, 1, false, false)
				heard := hear(0.19)
				for h, i in heard {
					want := tone(i, RATE)
					if !near(h.x, want, 0.03) || !near(h.y, channels == 1 ? want : 0, 0.03) { testing.expectf(t, false, "rate %d, %d channels: %v and not %v at %d", rate, channels, h, want, i); break }
				}
				hear(0.05)
			}
		}
		silence()
	})
}

@(test)
sounds_that_cannot_be_heard :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		silence()
		ogg, _ := os.read_entire_file("tests/fixtures/beep.ogg", context.temp_allocator)
		song, _ := os.read_entire_file("tests/fixtures/song.ogg", context.temp_allocator)
		opus := "OggS\x00\x02\x00\x00\x00\x00\x00\x00\x00\x00\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x01\x13OpusHead\x01\x02\x00\x00\x00\x00\x00\x00\x00\x00\x00"
		broken := strings.clone(string(ogg), context.temp_allocator)
		(transmute([]u8)broken)[100] ~= 1 // in the first pages: there is nothing to save
		cut := string(song[:len(song) * 2 / 3])
		project_with({"a.wav", ""}, {"b.wav", "hello"}, {"c.wav", "RIFF1234WAVE"}, {"d.ogg", opus}, {"e.mp3", "ID3aaaaaaa"}, {"f.ogg", broken}, {"g.ogg", cut}, {"h.wav", "RIFF\x24\x00\x00\x00WAVEfmt \x10\x00\x00\x00\x01\x00\x01\x00\x44\xac\x00\x00\x88\x58\x01\x00\x02\x00\x10\x00data\x00\x00\x00\x00"},
			{"main.ks", `extends Node
func go():
    for name in ["none.wav", "a.wav", "b.wav", "c.wav", "d.ogg", "e.mp3", "f.ogg", "h.wav"]:
        for i in range(3):
            assert(Audio.play(name) == -1, name)
            assert(not Audio.is_playing(-1))
    Audio.play_music("none.ogg")
`})
		n := engine.node_new(.Node, "N")
		engine.node_add_child(engine.g.root, n)
		testing.expect_value(t, engine.attach_script(n, "main.ks"), "")
		ks.call_method(&engine.g.interp, n.native.instance, "go")
		said := what_it_said()
		for want in ([]string{"main.ks:5: the sound none.wav is not there", "a.wav is not a sound", "b.wav is not a sound", "c.wav cannot be read: ", "d.ogg is an Opus", "e.mp3 is an MP3", "f.ogg is damaged", "h.wav ", "main.ks:7: the sound none.ogg is not there"}) {
			testing.expectf(t, strings.contains(said, want), "%q is not in:\n%s", want, said)
		}
		testing.expectf(t, strings.count(said, "\n") == 9, "each thing is told once:\n%s", said)

		// one that is cut is heard as far as it goes
		s := engine.load_sound("g.ogg")
		testing.expect(t, strings.contains(what_it_said(), "g.ogg is damaged or cut: it is heard up to second"))
		testing.expectf(t, s.problem == "" && s.frames > 22050 * 2 && s.frames < 22050 * 8, "%q %d", s.problem, s.frames)
		id := engine.audio_play(s, 1, 1, false, true)
		hear(10)
		testing.expect(t, !engine.audio_is_playing(id))

		// damaged anywhere: it is never read out of place, and it ends
		for i in 0 ..< 200 {
			bad := transmute([]u8)strings.clone(string(ogg))
			for k in 0 ..< 1 + i % 5 { bad[(i * 7919 + k * 104729) % len(bad)] ~= u8(1 + i % 255) }
			x := engine.Sound{path = "x.ogg"}
			if engine.sound_fill(&x, bad) == "" { engine.audio_play(&x, 1, 1, false, false); hear(0.6) }
			engine.audio_update(0)
			if x.data == nil { delete(bad) }
			engine.sound_empty(&x)
		}
		what_it_said()
		silence()
	})
}

@(test)
many_sounds_at_once :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		silence()
		project_with({"one.wav", flat_wav(8192, 0.5)}, {"loud.wav", flat_wav(32000, 0.5)})
		one, loud := engine.load_sound("one.wav"), engine.load_sound("loud.wav")

		// it is as loud as it is asked, by each volume, and nothing clicks: what changes does it little by little
		id := engine.audio_play(one, 0.5, 1, true, false)
		testing.expect(t, near(loudness(hear(0.1)).x, 0.125))
		engine.audio.effects = 0.5
		hear(0.05)
		testing.expect(t, near(loudness(hear(0.1)).x, 0.0625))
		engine.audio.effects = 1
		hear(0.05)
		engine.audio_set_volume(id, 1, 1) // in one second
		testing.expect(t, near(loudness(hear(0.5)).x, 0.1875))
		testing.expect(t, near(loudness(hear(0.6)).x, 0.25))
		engine.audio_stop(id, 0.5)
		testing.expect(t, !engine.audio_is_playing(id))
		before := f32(0.25)
		for s in hear(0.7) { testing.expect(t, abs(s.x - before) < 0.001); before = s.x }
		testing.expect_value(t, before, 0)

		// twice the pitch, half the time
		id = engine.audio_play(one, 1, 2, false, false)
		hear(0.24)
		testing.expect(t, engine.audio_is_playing(id))
		hear(0.03)
		testing.expect(t, !engine.audio_is_playing(id))
		silence()

		// more than there is room for: the oldest leaves, and all of them together are not cut
		first := engine.audio_play(one, 1, 1, false, false)
		ids: [engine.VOICES]int
		for &x in ids { x = engine.audio_play(loud, 1, 1, true, false) }
		testing.expect(t, !engine.audio_is_playing(first))
		for x in ids { testing.expect(t, engine.audio_is_playing(x)) }
		for s in hear(0.2) { testing.expect(t, abs(s.x) <= 1) }
		testing.expect(t, near(hear(0.1)[100].x, 1))
		silence()
		for &x in ids { x = engine.audio_play(one, 0.01, 1, true, false) }
		testing.expect_value(t, engine.audio_play(one, 1, 1, false, false), -1)
		testing.expect(t, strings.contains(what_it_said(), "sounds that never end"))
		for x in ids { testing.expect(t, engine.audio_is_playing(x)) }
		silence()
		for _ in 0 ..< 500 { engine.audio_stop(engine.audio_play(one, 1, 1, false, false), 1) } // many leaving at the same time
		silence()

		// thirty blows in the same instant are not thirty sounds: a few, and the rest have the number of the last one
		quiet := engine.load_sound("one.wav")
		for &x in ids { x = engine.audio_play(quiet, 0.2, 1, false, false) }
		testing.expect(t, ids[0] != ids[1] && ids[1] != ids[2] && ids[2] == ids[3] && ids[3] == ids[engine.VOICES - 1])
		testing.expect(t, near(loudness(hear(0.1)).x, 0.05 * engine.TOGETHER))
		time.sleep(engine.AT_ONCE + 5 * time.Millisecond)
		id = engine.audio_play(quiet, 0.2, 1, false, false)
		testing.expect(t, id != ids[2] && engine.audio_is_playing(id))
		silence()

		// the music: one at a time. Another comes in while the old one leaves, and asking for the same one leaves it as it is
		a := engine.audio_play_music(one, 1, true, 0)
		hear(0.1)
		testing.expect_value(t, engine.audio_play_music(one, 1, true, 0), a)
		b := engine.audio_play_music(loud, 0.25, true, 1)
		testing.expect(t, b != a && !engine.audio_is_playing(a) && engine.audio_is_playing(b))
		testing.expect(t, near(loudness(hear(0.5)).x, 0.25)) // half of each
		hear(0.6)
		testing.expect(t, near(loudness(hear(0.1)).x, 0.244))
		engine.audio_stop_music()
		testing.expect(t, !engine.audio_is_playing(b))
		silence()

		// numbers that make no sense do no harm
		nowhere, no_end := math.nan_f32(), math.inf_f32(1)
		for x in ([]f32{nowhere, no_end, -no_end, -1, 1e30}) {
			engine.audio_play(one, x, 1, true, false)
			engine.audio_play(one, 1, x, true, false, x)
			engine.audio_play(one, 1, 1, true, false, 0, {kind = .World_2D, at = {x, 0, 0}, reach = x})
			id = engine.audio_play(one, 1, 1, true, false)
			engine.audio_set_pitch(id, x)
			engine.audio_set_volume(id, x, x)
			engine.audio_update(0)
			for s in hear(0.1) { testing.expectf(t, abs(s.x) <= 1 && abs(s.y) <= 1, "%v with %v", s, x) }
			silence()
		}

		// without a sound card everything lasts the same
		id = engine.audio_play(one, 1, 1, false, false)
		for i in 0 ..< 29 { engine.audio_update(1.0 / 60); testing.expect(t, engine.audio_is_playing(id)) }
		for i in 0 ..< 3 { engine.audio_update(1.0 / 60) }
		testing.expect(t, !engine.audio_is_playing(id))
		silence()
	})
}

@(test)
sounds_with_a_place :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		silence()
		engine.g.view_size = {1000, 600}
		project_with({"one.wav", flat_wav(16384, 0.5)}, {"main.nscn", "[Node2D] Main\n    script = \"main.ks\"\n    [Node2D] Thing\n"}, {"main.ks", `extends Node2D
var id = 0
func at(x):
    Audio.stop_all()
    id = Audio.play_at("one.wav", Vec2(x, 300), 1.0, 1.0, true)
func follow():
    Audio.stop_all()
    id = Audio.play_at("one.wav", $Thing, 1.0, 1.0, true, 400)
func wrong():
    Audio.play_at("one.wav", 3)
func three(x):
    Audio.stop_all()
    id = Audio.play_at("one.wav", Vec3(x, 0, 0), 1.0, 1.0, true)
`})
		testing.expect(t, engine.change_scene("main.nscn"))
		main_node := engine.g.root.children[0]
		call :: proc(n: ^engine.Node, name: string, args: ..ks.Value) -> [2]f32 {
			ks.call_method(&engine.g.interp, n.native.instance, name, ..args)
			hear(0.1)
			return loudness(hear(0.05))
		}
		middle := call(main_node, "at", 500.0) // without a camera, the middle of the screen
		testing.expectf(t, near(middle.x, 0.5) && near(middle.y, 0.5), "%v", middle)
		right := call(main_node, "at", 900.0)
		testing.expectf(t, right.y > right.x * 2 && right.y < 0.5 && right.y > 0.2, "%v", right)
		left := call(main_node, "at", 100.0)
		testing.expect(t, near(left.x, right.y, 0.001) && near(left.y, right.x, 0.001))
		testing.expect_value(t, call(main_node, "at", 5000.0), [2]f32{0, 0})

		// with a camera, from where it is; and a sound that follows a node goes with it
		cam := engine.node_new(.Camera2D, "Cam")
		cam.position = {4900, 300}
		engine.node_add_child(main_node, cam)
		testing.expect(t, call(main_node, "at", 5000.0).x > 0.3)
		thing := main_node.children[0]
		thing.position = {4900, 300}
		followed := call(main_node, "follow")
		testing.expectf(t, near(followed.x, 0.5), "%v", followed)
		thing.position.x += 300
		engine.audio_update(0)
		hear(0.05)
		followed = loudness(hear(0.05))
		testing.expectf(t, followed.x < 0.04 && followed.y > 0.02 && followed.y < 0.05, "%v", followed)

		// when its node is gone, one that repeats ends
		engine.node_queue_free(thing)
		engine.flush_freed()
		engine.audio_update(0)
		hear(0.3)
		engine.audio_update(0)
		for v in engine.audio.voices { testing.expect(t, v.id == 0) }

		// in 3D
		testing.expect(t, near(call(main_node, "three", 5.0).x, 0.5)) // there is no camera: everywhere
		cam3 := engine.node_new(.Camera3D, "Cam3")
		engine.node_add_child(main_node, cam3)
		three := call(main_node, "three", 10.0)
		testing.expectf(t, three.y > three.x * 2 && near(three.y, 0.5 * 0.5625), "%v", three)
		cam3.rot3.y = 180 // it looks the other way
		engine.audio_update(0)
		hear(0.05)
		turned := loudness(hear(0.05))
		testing.expect(t, near(turned.x, three.y, 0.001) && near(turned.y, three.x, 0.001))
		what_it_said()
		call(main_node, "wrong")
		testing.expect(t, strings.contains(what_it_said(), "play_at needs a place"))
		silence()
	})
}
