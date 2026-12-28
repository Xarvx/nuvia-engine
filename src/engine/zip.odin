package engine

import "core:compress/deflate"
import "core:encoding/endian"
import "core:hash"

// ZIP files: spreadsheets (.xlsx) and the games of Android (.apk). What is written goes without compressing; what is read may
// come compressed (deflate).

Zip :: struct {
	file:    ^File_Out,     // where it goes; nil = `buf`
	buf:     [dynamic]byte,
	at:      int,           // how much there is
	index:   [dynamic]byte, // it goes at the end
	count:   int,
	too_big: bool,          // it does not fit in a ZIP: 4 GB, 65535 files
}

@(private = "file")
zip_put :: proc(z: ^Zip, data: []byte) {
	if z.file != nil { file_out_write(z.file, data) } else { append(&z.buf, ..data) }
	z.at += len(data)
}

@(private = "file")
Numbers :: struct { bytes: [64]byte, n: int }
@(private = "file")
two :: proc(b: ^Numbers, values: ..int) { for v in values { endian.put_u16(b.bytes[b.n:], .Little, u16(v)); b.n += 2 } }
@(private = "file")
four :: proc(b: ^Numbers, values: ..int) { for v in values { endian.put_u32(b.bytes[b.n:], .Little, u32(v)); b.n += 4 } }

// Adds a file as it is. Its first byte is left at a multiple of `align`: what the system maps in memory needs it.
zip_add :: proc(z: ^Zip, name: string, data: []byte, align := 1) { zip_add_packed(z, name, 0, hash.crc32(data), len(data), data, align) }

// The same, when it is already compressed: `method` says how, and `size` what it is without compressing.
zip_add_packed :: proc(z: ^Zip, name: string, method: int, crc: u32, size: int, data: []byte, align := 1) {
	FULL :: int(max(u32))
	if z.count >= 0xFFFF || len(name) > 0xFFFF || size > FULL || z.at + len(data) + len(name) > FULL - 1 << 20 { z.too_big = true; return }
	pad := (align - (z.at + 30 + len(name)) % align) % align
	if pad > 0 && pad < 4 { pad += align } // it goes in an extra field, which has a head of 4 bytes
	from := z.at
	head: Numbers
	four(&head, 0x04034b50)
	two(&head, 20, 0x0800, method, 0, 0x21) // for version 2.0, names in UTF-8, 1 January 1980
	four(&head, int(crc), len(data), size)
	two(&head, len(name), pad)
	zip_put(z, head.bytes[:head.n])
	zip_put(z, transmute([]byte)name)
	if pad > 0 {
		empty: [4096]byte
		extra: Numbers
		two(&extra, 0xD935, pad - 4) // the one of Android's own tools for this
		zip_put(z, extra.bytes[:extra.n])
		for left := pad - 4; left > 0; left -= len(empty) { zip_put(z, empty[:min(left, len(empty))]) }
	}
	zip_put(z, data)

	line: Numbers
	four(&line, 0x02014b50)
	two(&line, 20, 20, 0x0800, method, 0, 0x21)
	four(&line, int(crc), len(data), size)
	two(&line, len(name), 0, 0, 0, 0) // no extra, no comment, first disk, nothing special
	four(&line, 0, from)
	append(&z.index, ..line.bytes[:line.n])
	append(&z.index, name)
	z.count += 1
}

// Gives what there is in `buf`. False = it was too big.
zip_end :: proc(z: ^Zip) -> (all: []byte, ok: bool) {
	from := z.at
	zip_put(z, z.index[:])
	end: Numbers
	four(&end, 0x06054b50)
	two(&end, 0, 0, z.count, z.count)
	four(&end, len(z.index), from)
	two(&end, 0)
	zip_put(z, end.bytes[:end.n])
	return z.buf[:], !z.too_big
}

Zip_File :: struct {
	name:   string,
	method: int,
	crc:    u32,
	size:   int,    // without compressing
	data:   []byte, // as it is in the ZIP
}

// Goes over the files of a ZIP: `at` starts being 0. Nothing in it is trusted: what is damaged ends the list.
zip_next :: proc(zip: []byte, at: ^int) -> (f: Zip_File, ok: bool) {
	number :: proc(b: []byte, at, size: int) -> int {
		if at < 0 || at + size > len(b) { return -1 }
		if size == 2 { v, _ := endian.get_u16(b[at:], .Little); return int(v) }
		v, _ := endian.get_u32(b[at:], .Little)
		return int(v)
	}
	piece :: proc(b: []byte, at, size: int) -> ([]byte, bool) {
		if at < 0 || size < 0 || at > len(b) || size > len(b) - at { return nil, false }
		return b[at:][:size], true
	}
	if at^ == 0 {
		end := len(zip) - 22 // there may be a comment after the end
		for end >= max(0, len(zip) - 22 - 0xFFFF) && number(zip, end, 4) != 0x06054b50 { end -= 1 }
		if number(zip, end, 4) != 0x06054b50 { return }
		at^ = number(zip, end + 16, 4)
		if at^ <= 0 { return }
	}
	p := at^
	if number(zip, p, 4) != 0x02014b50 || p + 46 > len(zip) { return }
	name := piece(zip, p + 46, number(zip, p + 28, 2)) or_return
	at^ = p + 46 + len(name) + number(zip, p + 30, 2) + number(zip, p + 32, 2)
	own := number(zip, p + 42, 4)
	f = {string(name), number(zip, p + 10, 2), u32(number(zip, p + 16, 4)), number(zip, p + 24, 4), nil}
	if number(zip, own, 4) != 0x04034b50 || own + 30 > len(zip) { return }
	f.data, ok = piece(zip, own + 30 + number(zip, own + 26, 2) + number(zip, own + 28, 2), number(zip, p + 20, 4))
	return
}

// What a file of a ZIP says.
zip_read :: proc(zip: []byte, name: string, allocator := context.temp_allocator) -> (data: []byte, ok: bool) {
	at := 0
	for f in zip_next(zip, &at) {
		if f.name != name { continue }
		switch f.method {
		case 0: return f.data, true
		case 8:
			if f.size > len(f.data) * 1100 { return } // deflate does not compress more than that: the size is a lie
			out := make([dynamic]byte, 0, f.size, allocator)
			if err := deflate.decompress_raw(&out, f.data, f.size, allocator = allocator); err != nil { return }
			return out[:], true
		}
		return
	}
	return
}
