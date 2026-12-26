package engine

import "base:runtime"
import "core:c/libc"
import "core:fmt"
import "core:strings"
import SDL "vendor:sdl2"
import vorbis "vendor:stb/vorbis"

// Audio: SDL2 device + a small software mixer (no extra dependencies, so it also works wherever SDL does).
// Everything is decoded once to 44.1 kHz stereo f32 and cached by path. WAV and OGG Vorbis are supported.
// The device callback runs on another thread: voices are only touched under SDL.LockAudioDevice.

AUDIO_RATE :: 44100
MAX_VOICES :: 32

Sound :: struct {
	path:   string,
	frames: []f32, // interleaved stereo
}

Voice :: struct {
	snd:   ^Sound, // nil = free slot
	pos:   int,    // in frames
	vol:   f32,
	loop:  bool,
	music: bool,
	id:    int,
}

Audio_State :: struct {
	dev:     SDL.AudioDeviceID,
	ok:      bool,
	master:  f32,
	voices:  [MAX_VOICES]Voice,
	next_id: int,
	sounds:  map[string]^Sound,
}

audio: Audio_State

audio_init :: proc() {
	audio.master = 1
	audio.next_id = 1
	if SDL.InitSubSystem({.AUDIO}) != 0 {
		fmt.eprintln("audio disabled:", SDL.GetError())
		return
	}
	want := SDL.AudioSpec{freq = AUDIO_RATE, format = SDL.AudioFormat(SDL.AUDIO_F32SYS), channels = 2, samples = 1024, callback = audio_callback}
	got: SDL.AudioSpec
	audio.dev = SDL.OpenAudioDevice(nil, false, &want, &got, {}) // no changes allowed: SDL converts for us
	if audio.dev == 0 {
		fmt.eprintln("audio disabled:", SDL.GetError())
		return
	}
	audio.ok = true
	SDL.PauseAudioDevice(audio.dev, false)
}

audio_pause :: proc(pause: bool) {
	if audio.ok { SDL.PauseAudioDevice(audio.dev, SDL.bool(pause)) }
}

audio_shutdown :: proc() {
	if audio.ok { SDL.CloseAudioDevice(audio.dev); audio.ok = false }
}

audio_callback :: proc "c" (userdata: rawptr, stream: [^]u8, length: i32) {
	context = runtime.default_context()
	out := ([^]f32)(rawptr(stream))[:length / 4]
	for i in 0 ..< len(out) { out[i] = 0 }
	frames := len(out) / 2
	for &v in audio.voices {
		if v.snd == nil { continue }
		total := len(v.snd.frames) / 2
		gain := v.vol * audio.master
		for f in 0 ..< frames {
			if v.pos >= total {
				if v.loop && total > 0 { v.pos = 0 } else { v.snd = nil; break }
			}
			out[f * 2] += v.snd.frames[v.pos * 2] * gain
			out[f * 2 + 1] += v.snd.frames[v.pos * 2 + 1] * gain
			v.pos += 1
		}
	}
	for i in 0 ..< len(out) { out[i] = clamp(out[i], -1, 1) }
}

// ---------------- decoding ----------------

// interleaved `channels` -> stereo f32 at AUDIO_RATE (linear resampling)
@(private = "file")
to_device_format :: proc(src: []f32, channels, rate: int) -> []f32 {
	if channels < 1 || rate < 1 { return nil }
	in_frames := len(src) / channels
	if in_frames == 0 { return nil }
	out_frames := max(1, in_frames * AUDIO_RATE / rate)
	out := make([]f32, out_frames * 2)
	for f in 0 ..< out_frames {
		pos := f64(f) * f64(rate) / AUDIO_RATE
		i0 := min(int(pos), in_frames - 1)
		i1 := min(i0 + 1, in_frames - 1)
		t := f32(pos - f64(i0))
		for ch in 0 ..< 2 {
			c := min(ch, channels - 1)
			a, b := src[i0 * channels + c], src[i1 * channels + c]
			out[f * 2 + ch] = a + (b - a) * t
		}
	}
	return out
}

@(private = "file")
decode_wav :: proc(data: []byte) -> []f32 {
	spec: SDL.AudioSpec
	buf: [^]u8
	n: u32
	if SDL.LoadWAV_RW(SDL.RWFromConstMem(raw_data(data), i32(len(data))), true, &spec, &buf, &n) == nil { return nil }
	defer SDL.FreeWAV(buf)
	bytes := buf[:n]
	bits := int(SDL.AUDIO_BITSIZE(spec.format))
	count := int(n) / (bits / 8)
	samples := make([]f32, count, context.temp_allocator)
	for i in 0 ..< count {
		switch {
		case SDL.AUDIO_ISFLOAT(spec.format) && bits == 32:
			samples[i] = (^f32)(&bytes[i * 4])^
		case bits == 32:
			samples[i] = f32((^i32)(&bytes[i * 4])^) / 2147483648
		case bits == 16 && SDL.AUDIO_ISSIGNED(spec.format):
			samples[i] = f32((^i16)(&bytes[i * 2])^) / 32768
		case bits == 16:
			samples[i] = (f32((^u16)(&bytes[i * 2])^) - 32768) / 32768
		case bits == 8 && SDL.AUDIO_ISSIGNED(spec.format):
			samples[i] = f32(i8(bytes[i])) / 128
		case bits == 8:
			samples[i] = (f32(bytes[i]) - 128) / 128
		}
	}
	return to_device_format(samples, int(spec.channels), int(spec.freq))
}

@(private = "file")
decode_ogg :: proc(data: []byte) -> []f32 {
	ch, rate: i32
	pcm: [^]i16
	n := vorbis.decode_memory(raw_data(data), i32(len(data)), &ch, &rate, &pcm)
	if n <= 0 || pcm == nil { return nil }
	defer libc.free(pcm) // it comes from malloc, not from our allocator
	count := int(n) * int(ch)
	samples := make([]f32, count, context.temp_allocator)
	for i in 0 ..< count { samples[i] = f32(pcm[i]) / 32768 }
	return to_device_format(samples, int(ch), int(rate))
}

load_sound :: proc(path: string) -> ^Sound {
	p := localized_path(normalize_path(path)) // a version for the current language, if there is one
	if s, ok := audio.sounds[p]; ok { return s }
	data, ok := vfs_read(p)
	if !ok { return nil }
	defer vfs_release(data) // in an exported game it is a slice of the pack
	frames: []f32
	if strings.has_suffix(strings.to_lower(p, context.temp_allocator), ".ogg") { frames = decode_ogg(data) } else { frames = decode_wav(data) }
	if frames == nil { return nil }
	s := new(Sound)
	s.path = strings.clone(p)
	s.frames = frames
	audio.sounds[s.path] = s
	return s
}

// ---------------- playback ----------------

// returns a voice id, or -1 when audio is unavailable
audio_play :: proc(snd: ^Sound, vol: f32, loop, music: bool) -> int {
	if !audio.ok || snd == nil { return -1 }
	SDL.LockAudioDevice(audio.dev)
	defer SDL.UnlockAudioDevice(audio.dev)
	if music { for &v in audio.voices { if v.music { v.snd = nil } } }
	slot := -1
	for v, i in audio.voices { if v.snd == nil { slot = i; break } }
	if slot < 0 { return -1 } // all voices busy
	id := audio.next_id
	audio.next_id += 1
	audio.voices[slot] = Voice{snd = snd, vol = vol, loop = loop, music = music, id = id}
	return id
}

audio_stop :: proc(id: int) {
	if !audio.ok { return }
	SDL.LockAudioDevice(audio.dev)
	defer SDL.UnlockAudioDevice(audio.dev)
	for &v in audio.voices { if v.snd != nil && v.id == id { v.snd = nil } }
}

audio_stop_music :: proc() {
	if !audio.ok { return }
	SDL.LockAudioDevice(audio.dev)
	defer SDL.UnlockAudioDevice(audio.dev)
	for &v in audio.voices { if v.music { v.snd = nil } }
}

audio_stop_all :: proc() {
	if !audio.ok { return }
	SDL.LockAudioDevice(audio.dev)
	defer SDL.UnlockAudioDevice(audio.dev)
	for &v in audio.voices { v.snd = nil }
}

audio_is_playing :: proc(id: int) -> bool {
	if !audio.ok { return false }
	SDL.LockAudioDevice(audio.dev)
	defer SDL.UnlockAudioDevice(audio.dev)
	for v in audio.voices { if v.snd != nil && v.id == id { return true } }
	return false
}
