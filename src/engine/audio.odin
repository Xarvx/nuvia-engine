package engine

import "core:math/linalg"
import "core:time"
import SDL "vendor:sdl2"
import vorbis "vendor:stb/vorbis"
import ks "../kscript"

// What is heard: a mixer of our own over the sound card that SDL opens, so it works wherever SDL does.
//
// Each sound that plays is a Voice. The sound card asks for more every few milliseconds, from a thread of its own: it only runs
// audio_mix(), with the device locked, and it neither asks for memory nor gives it back. The game starts and changes voices with
// the device locked too, and audio_update() puts away, once a frame, the ones that are over.
//
// Without a sound card everything goes on the same, in silence: the voices move on with the frames, and end when they would.

AUDIO_RATE :: 44100
VOICES     :: 32   // how many are heard at the same time. One more, and the oldest makes room for it
TOGETHER   :: 3    // how many of the same file can start at once: thirty blows in the same instant are not thirty sounds, only a much louder one
AT_ONCE    :: 30 * time.Millisecond
PART       :: 4096 // frames that are decoded in one go

Voice :: struct {
	id:      int, // 0 = free
	snd:     ^Sound,
	decoder: ^vorbis.vorbis, // of a long sound: gives its samples little by little
	part:    []i16,          // the last ones it gave
	have:    int,            // how many frames there are in `part`
	ended:   bool,           // it has no more to give
	at:      f64,            // the frame that is heard now, from the start of the samples, or of `part`
	pitch:   f32,            // 2 = twice as fast, and an octave higher
	loop, music: bool,
	leaving: bool,           // it is falling silent, and then it is over
	over:    bool,           // audio_update() will put it away
	volume:  f32,
	to:      f32,            // the volume it goes to...
	speed:   f32,            // ...and how much of it per second; 0 = at once
	place:   Voice_Place,
	ears:    [2]f32,         // how much of it reaches each side
	heard:   [2]f32,         // how loud each side was a moment ago: it changes little by little, or it would click
	started: bool,
	born:    time.Tick,
}

// Where a sound comes from.
Voice_Place :: struct {
	kind:  enum { Everywhere, World_2D, World_3D },
	node:  ^Node, // it goes with it, if there is one
	at:    Vec3,
	reach: f32,   // from here on it is not heard. 0 = the usual
}

Audio_State :: struct {
	dev:     SDL.AudioDeviceID,
	ok:      bool, // there is a sound card
	master, music, effects: f32,
	voices:  [VOICES + 16]Voice, // some more, for the ones that are leaving
	last_id: int,
	squeeze: f32, // all of it is turned down to this when it is too loud
	sounds:  map[string]^Sound,
}

audio := Audio_State{master = 1, music = 1, effects = 1, squeeze = 1}

// ---------------- the sound card ----------------

audio_init :: proc() {
	if SDL.InitSubSystem({.AUDIO}) != 0 || !audio_open() { warn("there will be no sound: %s", SDL.GetError()) }
}

@(private = "file")
audio_open :: proc() -> bool {
	callback :: proc "c" (userdata: rawptr, stream: [^]u8, length: i32) { audio_mix(([^][2]f32)(stream)[:length / size_of([2]f32)]) }
	want := SDL.AudioSpec{freq = AUDIO_RATE, format = SDL.AudioFormat(SDL.AUDIO_F32SYS), channels = 2, samples = 1024, callback = callback}
	got: SDL.AudioSpec
	audio.dev = SDL.OpenAudioDevice(nil, false, &want, &got, {}) // no changes allowed: SDL converts for us
	audio.ok = audio.dev != 0
	if audio.ok { SDL.PauseAudioDevice(audio.dev, false) }
	return audio.ok
}

// Headphones that are plugged in or out: what was playing goes on where it can be heard.
audio_device_changed :: proc(added: bool, which: u32) {
	if g.headless { return }
	if !added && audio.ok && which == u32(audio.dev) { audio_shutdown() }
	if !audio.ok { audio_open() }
}

audio_pause :: proc(pause: bool) { if audio.ok { SDL.PauseAudioDevice(audio.dev, SDL.bool(pause)) } }

// The sound stops, and goes on, with the game.
audio_follow :: proc() { audio_pause(g.paused || g.user_paused) }

audio_shutdown :: proc() {
	if !audio.ok { return }
	SDL.CloseAudioDevice(audio.dev) // it waits for its thread
	audio.ok, audio.dev = false, 0
}

@(private = "file", deferred_none = audio_unlock)
audio_guard :: proc() -> bool { if audio.ok { SDL.LockAudioDevice(audio.dev) }; return true }
@(private = "file")
audio_unlock :: proc() { if audio.ok { SDL.UnlockAudioDevice(audio.dev) } }

// ---------------- mixing: the thread of the sound card ----------------

audio_mix :: proc "contextless" (out: [][2]f32) {
	for &s in out { s = {} }
	if len(out) == 0 { return }
	seconds := f32(len(out)) / AUDIO_RATE
	for &v in audio.voices {
		if v.id == 0 || v.over { continue }
		if away := v.to - v.volume; v.speed <= 0 || abs(away) <= v.speed * seconds { v.volume = v.to } else { v.volume += away > 0 ? v.speed * seconds : -v.speed * seconds }
		loud := v.ears * (v.volume * audio.master * (v.music ? audio.music : audio.effects))
		if !v.started { v.started, v.heard = true, loud }
		voice_mix(&v, out, v.heard, loud)
		v.heard = loud
		if v.leaving && v.volume == 0 { v.over = true }
	}
	// Many sounds at once are louder than what the sound card takes: all of them are turned down, instead of being cut.
	peak: f32
	for s in out { peak = max(peak, abs(s.x), abs(s.y)) }
	from := audio.squeeze
	to := min(1, from + seconds * 2)
	if peak * to > 1 { to = 1 / peak }
	audio.squeeze = to
	if from == 1 && to == 1 { return }
	for &s, i in out {
		k := to + (from - to) * max(0, 1 - f32(i) / 64)
		s = {clamp(s.x * k, -1, 1), clamp(s.y * k, -1, 1)}
	}
}

// Adds a voice to `out`, going from a loudness to another. What falls between two frames of the sound is worked out from both.
@(private = "file")
voice_mix :: proc "contextless" (v: ^Voice, out: [][2]f32, from, to: [2]f32) {
	data, have := v.snd.samples, v.snd.frames
	if v.decoder != nil { data, have = v.part, v.have }
	step := f64(v.snd.rate) / AUDIO_RATE * f64(v.pitch)
	loud := from / 32768
	more := (to - from) / (32768 * f32(len(out)))
	for &o in out {
		i := int(v.at)
		for i + 1 >= have {
			if v.decoder != nil && !v.ended { voice_decode(v); have = v.have; i = int(v.at); continue }
			if i < have { break } // its last frame
			if !v.loop || v.decoder != nil { v.over = true; return }
			v.at -= f64(have)
			i = int(v.at)
		}
		j := i + 1 < have ? i + 1 : (v.loop && v.decoder == nil ? 0 : i)
		t := f32(v.at - f64(i))
		l, r: f32
		if v.snd.channels == 1 {
			a, b := f32(data[i]), f32(data[j])
			l = a + (b - a) * t
			r = l
		} else {
			a, b := f32(data[i * 2]), f32(data[j * 2])
			c, d := f32(data[i * 2 + 1]), f32(data[j * 2 + 1])
			l, r = a + (b - a) * t, c + (d - c) * t
		}
		o += {l * loud.x, r * loud.y}
		loud += more
		v.at += step
	}
}

// The next part of a long sound, after what is left of the one there was. A song that repeats goes on from the start, without a gap.
@(private = "file")
voice_decode :: proc "contextless" (v: ^Voice) {
	ch := v.snd.channels
	heard := min(int(v.at), v.have)
	copy(v.part, v.part[heard * ch:v.have * ch])
	v.have -= heard
	v.at -= f64(heard)
	for again in 0 ..< 2 {
		n := int(vorbis.get_samples_short_interleaved(v.decoder, i32(ch), &v.part[v.have * ch], i32(len(v.part) - v.have * ch)))
		if n > 0 { v.have += n; return }
		if !v.loop || again == 1 { break }
		vorbis.seek_start(v.decoder)
	}
	v.ended = true
}

// ---------------- the game ----------------

// What a script asks for can be anything, also infinite or no number at all: the thread of the sound card must never see that.
@(private = "file")
good_volume :: proc(v: f32) -> f32 { return v > 0 ? min(v, 16) : 0 }
@(private = "file")
good_pitch :: proc(p: f32) -> f32 { return p > 0.05 ? min(p, 20) : 0.05 }

// Starts a sound and gives its number, or -1 when there is nothing to hear.
audio_play :: proc(snd: ^Sound, volume, pitch: f32, loop, music: bool, fade: f32 = 0, place := Voice_Place{}) -> int {
	if snd == nil || snd.frames == 0 { return -1 }
	v := Voice{snd = snd, pitch = good_pitch(pitch), loop = loop, music = music, place = place, ears = {1, 1}}
	v.volume = good_volume(volume)
	v.to = v.volume
	v.born = time.tick_now()
	if fade > 0 { v.volume, v.speed = 0, v.to / fade }
	if snd.samples == nil { // before the lock: it takes a moment
		v.decoder = vorbis.open_memory(raw_data(snd.data), i32(len(snd.data)), nil, nil)
		if v.decoder == nil { return -1 }
		v.part = make([]i16, PART * snd.channels)
	}
	if place.kind != .Everywhere { v.ears = voice_ears(&v) }

	audio_guard()
	playing, alike := 0, 0
	slot, oldest, last: ^Voice
	for &o in audio.voices {
		if o.id == 0 || o.over { slot = &o; continue }
		if o.leaving { continue }
		playing += 1
		if o.loop || o.music { continue }
		if oldest == nil || o.id < oldest.id { oldest = &o }
		if o.snd == snd && time.tick_diff(o.born, v.born) < AT_ONCE { alike += 1; if last == nil || o.id > last.id { last = &o } }
	}
	if alike >= TOGETHER && !loop && !music { voice_free(&v); return last.id }
	if playing >= VOICES {
		if oldest == nil { voice_free(&v); warn("there are already %d sounds that never end: stop with Audio.stop(id) the ones that are not needed", VOICES); return -1 }
		voice_leave(oldest, 0)
	}
	if slot == nil { for &o in audio.voices { if o.leaving && (slot == nil || o.volume < slot.volume) { slot = &o } } } // the one that is nearly silent
	voice_free(slot)
	audio.last_id += 1
	v.id = audio.last_id
	slot^ = v
	return v.id
}

// The music of the game: there is one at a time. The same one goes on; another comes in, in `fade` seconds, while the old one leaves.
audio_play_music :: proc(snd: ^Sound, volume: f32, loop: bool, fade: f32) -> int {
	if snd == nil || snd.frames == 0 { return -1 }
	if v := audio_find(audio_music()); v != nil && v.snd == snd && v.loop == loop {
		audio_set_volume(v.id, volume, fade)
		return v.id
	}
	audio_stop_music(fade)
	return audio_play(snd, volume, 1, loop, true, fade)
}

@(private = "file")
audio_find :: proc(id: int) -> ^Voice {
	if id <= 0 { return nil }
	for &v in audio.voices { if v.id == id && !v.leaving && !v.over { return &v } }
	return nil
}

// The number of the music that is playing; -1 = none.
audio_music :: proc() -> int {
	for v in audio.voices { if v.id != 0 && v.music && !v.leaving && !v.over { return v.id } }
	return -1
}

audio_is_playing :: proc(id: int) -> bool { return audio_find(id) != nil }

// Is any voice still reading it? The ones that have just been stopped do, until the next audio_update().
audio_uses :: proc(snd: ^Sound) -> bool {
	for v in audio.voices { if v.id != 0 && v.snd == snd { return true } }
	return false
}

audio_set_volume :: proc(id: int, volume, seconds: f32) {
	audio_guard()
	v := audio_find(id)
	if v == nil { return }
	v.to = good_volume(volume)
	v.speed = seconds > 0 ? abs(v.to - v.volume) / seconds : 0
}

audio_set_pitch :: proc(id: int, pitch: f32) {
	audio_guard()
	if v := audio_find(id); v != nil { v.pitch = good_pitch(pitch) }
}

@(private = "file")
voice_leave :: proc(v: ^Voice, seconds: f32) {
	v.leaving, v.to = true, 0
	v.speed = seconds > 0 ? v.volume / seconds : 0
}

audio_stop :: proc(id: int, seconds: f32 = 0) {
	audio_guard()
	if v := audio_find(id); v != nil { voice_leave(v, seconds) }
}

audio_stop_music :: proc(seconds: f32 = 0) { audio_stop(audio_music(), seconds) }

audio_stop_all :: proc() {
	audio_guard()
	for &v in audio.voices { if v.id != 0 { voice_leave(&v, 0) } }
}

@(private = "file")
voice_free :: proc(v: ^Voice) {
	if v.decoder != nil { vorbis.close(v.decoder) }
	delete(v.part)
	v^ = {}
}

// Once a frame: puts away what is over, and hears each thing from where the camera is now.
audio_update :: proc(dt: f64) {
	any := false
	{
		audio_guard()
		for &v in audio.voices {
			if v.id == 0 { continue }
			if v.over { voice_free(&v); continue }
			any = true
			if v.place.kind == .Everywhere { continue }
			if n := v.place.node; n != nil {
				if !n.freed { v.place.at = voice_node_at(n) } else {
					v.place.node = nil
					if v.loop && !v.leaving { voice_leave(&v, 0.2) } // nobody is left to stop it
				}
			}
			v.ears = voice_ears(&v)
		}
	}
	if audio.ok || !any { return }
	out: [512][2]f32
	for left := int(min(dt, 0.25) * AUDIO_RATE); left > 0; left -= len(out) { audio_mix(out[:min(left, len(out))]) }
}

audio_trace :: proc() { for &v in audio.voices { if v.id != 0 && v.place.node != nil { ks.gc_mark_value(&v.place.node.native) } } }

// ---------------- where a sound is ----------------

REACH_3D :: 40 // how far things are heard in a 3D world. In 2D, twice the width of what the camera sees

@(private)
voice_node_at :: proc(n: ^Node) -> Vec3 {
	if is_3d(n) { return mat_col(node_global_matrix3(n), 3) }
	o := node_global_transform(n).o
	return {o.x, o.y, 0}
}

// How much of it reaches each side: less the further it is, and more on the side it is on.
@(private = "file")
voice_ears :: proc(v: ^Voice) -> [2]f32 {
	away: Vec3
	side, reach: f32
	switch v.place.kind {
	case .Everywhere: return {1, 1}
	case .World_2D:
		middle, zoom := view_middle()
		wide := g.view_size.x / zoom
		away = v.place.at - {middle.x, middle.y, 0}
		side, reach = away.x / (wide * 0.5), wide * 2
	case .World_3D:
		cam := find_camera3d()
		if cam == nil { return {1, 1} }
		m := node_global_matrix3(cam)
		away = v.place.at - mat_col(m, 3)
		side, reach = linalg.dot(away, vnorm(mat_col(m, 0))) / max(linalg.length(away), 1), REACH_3D
	}
	if v.place.reach > 0 { reach = v.place.reach }
	near := 1 - linalg.length(away) / reach
	if !(near > 0) { return {} } // too far, or nowhere
	near *= near
	side = clamp(side, -1, 1) * 0.7 // never on one side only
	return {near * min(1, 1 - side), near * min(1, 1 + side)}
}
