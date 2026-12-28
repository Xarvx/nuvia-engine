package engine

import "core:encoding/endian"
import "core:strings"
import "core:time"
import SDL "vendor:sdl2"
import vorbis "vendor:stb/vorbis"

// The sounds of a game, each file read once: .wav and .ogg (Vorbis). The samples are kept as they are in the file, with 16 bits;
// a long .ogg is not even decoded: whoever plays it does that little by little (audio.odin), so a song takes in memory what its
// file takes and starts at once.

Sound :: struct {
	path:     string,
	rate:     int,       // frames per second
	channels: int,       // 1 or 2
	frames:   int,       // how long it is; 0 = it could not be read
	samples:  []i16,     // all of them: the ones of each channel by turns
	data:     []byte,    // nil, or the .ogg to decode while it plays
	problem:  string,    // "is not there"
	tried:    time.Tick, // when it was last looked for
}

WHOLE_SECONDS :: 8 // an .ogg up to this long is decoded when it is read

// Always gives one: `frames` is 0 when there is nothing to hear, and `problem` says why.
load_sound :: proc(path: string) -> ^Sound {
	p := localized_path(normalize_path(path)) // its version for the current language, if there is one
	s, known := audio.sounds[p]
	if known && (s.frames > 0 || vfs.pack != nil || time.duration_seconds(time.tick_since(s.tried)) < 1) { return s }
	if !known {
		s = new(Sound)
		s.path = strings.clone(p)
		audio.sounds[s.path] = s
	}
	s.tried = time.tick_now()
	s.problem = sound_read(s, p)
	return s
}

// Reads a file of the game in a Sound that has nothing. problem = why it cannot be.
sound_read :: proc(s: ^Sound, path: string) -> (problem: string) {
	data, found := vfs_read(path)
	if !found { return "is not there" }
	problem = sound_fill(s, data)
	if s.data == nil { vfs_release(data) }
	return
}

// Whatever its name ends in, the first bytes say what a file is.
sound_fill :: proc(s: ^Sound, data: []byte) -> (problem: string) {
	starts :: proc(data: []byte, with: string) -> bool { return len(data) >= len(with) && string(data[:len(with)]) == with }
	switch {
	case len(data) > int(max(i32)): return "is too big"
	case starts(data, "RIFF"), starts(data, "RIFX"): return read_wav(s, data)
	case starts(data, "OggS"): return read_ogg(s, data)
	case starts(data, "ID3"), len(data) > 1 && data[0] == 0xFF && data[1] & 0xE0 == 0xE0: return "is an MP3: save it as .ogg (Vorbis) or .wav"
	case starts(data, "fLaC"): return "is a FLAC: save it as .ogg (Vorbis) or .wav"
	}
	return "is not a sound that can be read (.wav and .ogg work)"
}

// Gives back what sound_read() put in it. No voice may be using it: audio_uses().
sound_empty :: proc(s: ^Sound) {
	delete(s.samples)
	vfs_release(s.data)
	s.samples, s.data, s.frames = nil, nil, 0
}

@(private = "file")
usual :: proc(rate, channels: int) -> bool { return rate >= 1000 && rate <= 384000 && channels >= 1 && channels <= 16 }

@(private = "file")
read_wav :: proc(s: ^Sound, data: []byte) -> (problem: string) {
	spec: SDL.AudioSpec
	buf: [^]u8
	n: u32
	if SDL.LoadWAV_RW(SDL.RWFromConstMem(raw_data(data), i32(len(data))), true, &spec, &buf, &n) == nil {
		return strings.concatenate({"cannot be read: ", string(SDL.GetError())}, context.temp_allocator)
	}
	defer SDL.FreeWAV(buf)
	bits, inside := int(SDL.AUDIO_BITSIZE(spec.format)), int(spec.channels) // `inside`: channels of the file. From the third on they are left out
	if !usual(int(spec.freq), inside) || bits == 0 { return "is not a sound that can be read" }
	s.rate, s.channels = int(spec.freq), min(inside, 2)
	size := bits / 8
	frames := int(n) / (size * inside)
	if frames == 0 { return "is empty" }
	s.samples = make([]i16, frames * s.channels)
	is_float, signed := SDL.AUDIO_ISFLOAT(spec.format), SDL.AUDIO_ISSIGNED(spec.format)
	for &x, i in s.samples {
		at := &buf[(i / s.channels * inside + i % s.channels) * size]
		switch {
		case is_float:         f := (^f32)(at)^; x = f - f == 0 ? i16(clamp(f, -1, 1) * 32767) : 0
		case bits == 32:       x = i16((^i32)(at)^ >> 16)
		case bits == 16:       x = signed ? (^i16)(at)^ : i16(int((^u16)(at)^) - 32768)
		case:                  x = i16(signed ? int(i8(at^)) : int(at^) - 128) << 8
		}
	}
	s.frames = frames
	return ""
}

@(private = "file")
read_ogg :: proc(s: ^Sound, data: []byte) -> (problem: string) {
	good := data[:ogg_good_part(data)]
	decoder := vorbis.open_memory(raw_data(good), i32(len(good)), nil, nil)
	if decoder == nil {
		if strings.contains(string(data[:min(len(data), 64)]), "OpusHead") { return "is an Opus: save it as .ogg with Vorbis, or .wav" }
		return len(good) < len(data) ? "is damaged" : "is not a sound that can be read"
	}
	defer vorbis.close(decoder)
	info := vorbis.get_info(decoder)
	if !usual(int(info.sample_rate), int(info.channels)) { return "is not a sound that can be read" }
	s.rate, s.channels = int(info.sample_rate), min(int(info.channels), 2)
	frames := int(vorbis.stream_length_in_samples(decoder))
	if frames <= 0 || frames > int(max(i32)) { return "is empty" }
	if len(good) < len(data) { warn("the sound %s is damaged or cut: it is heard up to second %d", s.path, frames / s.rate) }
	if frames > WHOLE_SECONDS * s.rate {
		s.data, s.frames = good, frames
		return ""
	}
	samples := make([]i16, frames * s.channels)
	have := 0
	for have < len(samples) {
		n := int(vorbis.get_samples_short_interleaved(decoder, i32(s.channels), &samples[have], i32(len(samples) - have)))
		if n <= 0 { break }
		have += n * s.channels
	}
	if have == 0 { delete(samples); return "is empty" }
	s.samples, s.frames = samples, have / s.channels
	return ""
}

// How much of an .ogg is as it was written. It is a row of pages, and each one carries a sum of what it has: the decoder does
// not look at it, and trusts too much what it reads.
@(private)
ogg_good_part :: proc(data: []byte) -> (good: int) {
	@(static) table: [256]u32
	if table[1] == 0 {
		for &x, i in table {
			x = u32(i) << 24
			for _ in 0 ..< 8 { x = x << 1 ~ (x >> 31 != 0 ? 0x04C11DB7 : 0) }
		}
	}
	for {
		page := data[good:]
		if len(page) < 27 || string(page[:4]) != "OggS" { return }
		size := 27 + int(page[26])
		if len(page) < size { return }
		for part in page[27:size] { size += int(part) }
		if len(page) < size { return }
		sum: u32
		for b, i in page[:size] { sum = sum << 8 ~ table[u8(sum >> 24) ~ (i >= 22 && i < 26 ? 0 : b)] }
		if sum != (endian.get_u32(page[22:26], .Little) or_else 0) { return }
		good += size
	}
}
