package engine

// Minimal ZIP reader/writer for .xlsx files (no dependency): writing stores entries uncompressed, reading handles stored and deflate.

import "core:compress/deflate"
import "core:encoding/endian"
import "core:hash"
import "core:strings"

Zip_Writer :: struct {
	buf:     [dynamic]byte,
	central: [dynamic]byte,
	count:   int,
}

zip_put16 :: proc(b: ^[dynamic]byte, v: u16) { t: [2]byte; endian.put_u16(t[:], .Little, v); append(b, ..t[:]) }
zip_put32 :: proc(b: ^[dynamic]byte, v: u32) { t: [4]byte; endian.put_u32(t[:], .Little, v); append(b, ..t[:]) }

zip_write_add :: proc(z: ^Zip_Writer, name: string, data: []byte) {
	crc := hash.crc32(data)
	off := u32(len(z.buf))
	// local header
	zip_put32(&z.buf, 0x04034b50); zip_put16(&z.buf, 20); zip_put16(&z.buf, 0x0800) // UTF-8 names
	zip_put16(&z.buf, 0); zip_put16(&z.buf, 0); zip_put16(&z.buf, 0x21) // stored, fixed time/date
	zip_put32(&z.buf, crc); zip_put32(&z.buf, u32(len(data))); zip_put32(&z.buf, u32(len(data)))
	zip_put16(&z.buf, u16(len(name))); zip_put16(&z.buf, 0)
	append(&z.buf, ..transmute([]byte)name)
	append(&z.buf, ..data)
	// central directory entry
	c := &z.central
	zip_put32(c, 0x02014b50); zip_put16(c, 20); zip_put16(c, 20); zip_put16(c, 0x0800)
	zip_put16(c, 0); zip_put16(c, 0); zip_put16(c, 0x21)
	zip_put32(c, crc); zip_put32(c, u32(len(data))); zip_put32(c, u32(len(data)))
	zip_put16(c, u16(len(name))); zip_put16(c, 0); zip_put16(c, 0); zip_put16(c, 0); zip_put16(c, 0)
	zip_put32(c, 0); zip_put32(c, off)
	append(c, ..transmute([]byte)name)
	z.count += 1
}

zip_write_finish :: proc(z: ^Zip_Writer) -> []byte {
	start := u32(len(z.buf))
	append(&z.buf, ..z.central[:])
	zip_put32(&z.buf, 0x06054b50); zip_put16(&z.buf, 0); zip_put16(&z.buf, 0)
	zip_put16(&z.buf, u16(z.count)); zip_put16(&z.buf, u16(z.count))
	zip_put32(&z.buf, u32(len(z.central))); zip_put32(&z.buf, start); zip_put16(&z.buf, 0)
	return z.buf[:]
}

// The bytes of one entry (stored or deflate), or ok = false.
zip_read_entry :: proc(zip: []byte, name: string, allocator := context.temp_allocator) -> (data: []byte, ok: bool) {
	n := len(zip)
	if n < 22 { return }
	eocd := -1
	for i := n - 22; i >= max(0, n - 22 - 65535); i -= 1 { if zip[i] == 0x50 && zip[i + 1] == 0x4b && zip[i + 2] == 5 && zip[i + 3] == 6 { eocd = i; break } }
	if eocd < 0 { return }
	count, _ := endian.get_u16(zip[eocd + 10:], .Little)
	off32, _ := endian.get_u32(zip[eocd + 16:], .Little)
	p := int(off32)
	for _ in 0 ..< int(count) {
		if p + 46 > n { return }
		method, _ := endian.get_u16(zip[p + 10:], .Little)
		csize, _ := endian.get_u32(zip[p + 20:], .Little)
		usize, _ := endian.get_u32(zip[p + 24:], .Little)
		nlen, _ := endian.get_u16(zip[p + 28:], .Little)
		xlen, _ := endian.get_u16(zip[p + 30:], .Little)
		clen, _ := endian.get_u16(zip[p + 32:], .Little)
		lho, _ := endian.get_u32(zip[p + 42:], .Little)
		ename := string(zip[p + 46:p + 46 + int(nlen)])
		if ename == name {
			l := int(lho)
			if l + 30 > n { return }
			lnl, _ := endian.get_u16(zip[l + 26:], .Little)
			lxl, _ := endian.get_u16(zip[l + 28:], .Little)
			start := l + 30 + int(lnl) + int(lxl)
			if start + int(csize) > n { return }
			raw := zip[start:start + int(csize)]
			switch method {
			case 0: return raw, true
			case 8:
				out := make([dynamic]byte, 0, int(usize), allocator)
				if err := deflate.decompress_raw(&out, raw, int(usize), allocator = allocator); err != nil { return }
				return out[:], true
			}
			return
		}
		p += 46 + int(nlen) + int(xlen) + int(clen)
	}
	return
}

_ :: strings
