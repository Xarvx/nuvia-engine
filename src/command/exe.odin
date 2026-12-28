package command

import "core:encoding/endian"
import "core:fmt"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:unicode/utf16"
import "../engine"

// The games of Windows: the runtime with its pack after it, in one file.
//
// What Windows shows of a program (its icon, its name, its version) is in a section of its file. The game gets one of its own
// at the end, and Windows is told to look there; the one of the runtime, with the icon of Nuvia, stays where it was and nobody
// looks at it.

@(private)
make_exe :: proc(x: ^Export) -> bool {
	program, ok := exe_dress(x.runtime, x)
	if !ok { fmt.eprintln("warning: the game keeps the icon and the name of Nuvia: its program is not like the ones that are known"); program = x.runtime }
	mark := x.mark
	mark.pack, mark.pack_size = u64le(len(program)), u64le(len(x.pack))
	engine.runtime_mark_put(program, x.mark_at, mark)

	path := fmt.tprintf("%s/%s.exe", x.out, x.name)
	o := engine.file_out_open(path)
	engine.file_out_write(&o, program)
	engine.file_out_write(&o, x.pack)
	if !engine.file_out_close(&o) { fmt.eprintfln("%s cannot be written: is the game open?", path); return false }

	SDL :: "SDL2.dll"
	from, to := fmt.tprintf("%s/%s", x.template, SDL), fmt.tprintf("%s/%s", x.out, SDL)
	library, found := engine.read_file(from)
	if !found { fmt.eprintfln("%s is not there, and the game does not work without it", from); return false }
	before, _ := engine.read_file(to)
	if !slice.equal(before, library) && !engine.write_file_whole(to, library) { fmt.eprintfln("%s cannot be written: is the game open?", to); return false }
	return done(x, path, fmt.tprintf(" (%s)\n  it goes with %s, beside it", size_text(len(program) + len(x.pack)), SDL))
}

// ---------------- the file of a program (PE) ----------------

@(private = "file")
get16 :: proc(b: []byte, at: int) -> int { v, _ := endian.get_u16(b[at:], .Little); return int(v) }
@(private = "file")
get32 :: proc(b: []byte, at: int) -> int { v, _ := endian.get_u32(b[at:], .Little); return int(v) }
@(private = "file")
put16 :: proc(b: []byte, at: int, v: int) { endian.put_u16(b[at:], .Little, u16(v)) }
@(private = "file")
put32 :: proc(b: []byte, at: int, v: int) { endian.put_u32(b[at:], .Little, u32(v)) }
@(private = "file")
up_to :: proc(n, step: int) -> int { return (n + step - 1) / step * step }

Resource :: struct { kind, id: int, data: []byte }

ICON, ICONS, VERSION :: 3, 14, 16 // kinds of resources: one size of an icon, the list of them, the texts

SECTION :: 40 // bytes of the line of a section

// A copy of the program, with what the game says of itself. A game does not open a terminal; one with Konsole for trying it
// does, because what it prints is seen there.
exe_dress :: proc(exe: []byte, x: ^Export) -> (out: []byte, ok: bool) {
	if len(exe) < 0x400 || exe[0] != 'M' || exe[1] != 'Z' { return }
	pe := get32(exe, 0x3C)
	if pe < 0x40 || pe + 24 + 112 + 16 * 8 > len(exe) || string(exe[pe:pe + 4]) != "PE\x00\x00" { return }
	head := pe + 24
	if get16(exe, head) != 0x20B || get32(exe, head + 108) < 16 { return } // 64 bits
	count, sections := get16(exe, pe + 6), head + get16(exe, pe + 20)
	section_step, file_step := get32(exe, head + 32), get32(exe, head + 36)
	line := sections + count * SECTION // where the one of the new section goes
	if section_step <= 0 || file_step <= 0 || line + SECTION > min(get32(exe, head + 60), len(exe)) { return }
	for b in exe[line:line + SECTION] { if b != 0 { return } } // there is something else there

	place := 0 // in memory, after all the others
	for i in 0 ..< count {
		s := sections + i * SECTION
		place = max(place, get32(exe, s + 12) + max(get32(exe, s + 8), get32(exe, s + 16)))
	}
	place = up_to(place, section_step)

	things := make([dynamic]Resource, context.temp_allocator)
	exe_resources(exe, sections, count, get32(exe, head + 112 + 2 * 8), &things)
	for i := len(things) - 1; i >= 0; i -= 1 {
		if things[i].kind == VERSION || (x.icon.pixels != nil && (things[i].kind == ICON || things[i].kind == ICONS)) { ordered_remove(&things, i) }
	}
	if x.icon.pixels != nil { icon_resources(x.icon, &things) }
	append(&things, Resource{VERSION, 1, version_resource(x)})
	section := resource_section(things[:], place)

	from := up_to(len(exe), file_step)
	out = make([]byte, from + up_to(len(section), file_step))
	copy(out, exe)
	copy(out[from:], section)
	copy(out[line:], ".game")
	put32(out, line + 8, len(section))
	put32(out, line + 12, place)
	put32(out, line + 16, len(out) - from)
	put32(out, line + 20, from)
	put32(out, line + 36, 0x40000040) // it is data, and it is read
	put16(out, pe + 6, count + 1)
	put32(out, head + 8, get32(out, head + 8) + len(out) - from)
	put32(out, head + 56, up_to(place + len(section), section_step))
	put32(out, head + 64, 0) // the sum of the file: Windows only looks at the ones of its drivers
	put16(out, head + 68, x.debug ? 3 : 2) // with a terminal, or with windows only
	put32(out, head + 112 + 2 * 8, place)
	put32(out, head + 112 + 2 * 8 + 4, len(section))
	put32(out, head + 112 + 4 * 8, 0) // if it was signed, that is no longer true
	put32(out, head + 112 + 4 * 8 + 4, 0)
	return out, true
}

// The resources that a program has. What does not make sense is left out.
exe_resources :: proc(exe: []byte, sections, count, place: int, things: ^[dynamic]Resource) {
	where_is :: proc(exe: []byte, sections, count, place: int) -> int {
		for i in 0 ..< count {
			s := sections + i * SECTION
			if start := get32(exe, s + 12); place >= start && place < start + get32(exe, s + 16) { return place - start + get32(exe, s + 20) }
		}
		return -1
	}
	base := where_is(exe, sections, count, place)
	if place == 0 || base < 0 { return }
	Level :: struct { at, kind, id: int }
	todo := make([dynamic]Level, context.temp_allocator)
	append(&todo, Level{base, -1, -1})
	for len(todo) > 0 && len(things) < 1000 {
		l := pop(&todo)
		if l.at + 16 > len(exe) { continue }
		for i in 0 ..< get16(exe, l.at + 12) + get16(exe, l.at + 14) {
			e := l.at + 16 + i * 8
			if e + 8 > len(exe) { break }
			name, to := get32(exe, e), get32(exe, e + 4)
			next := Level{base + to & 0x7FFFFFFF, l.kind, l.id}
			if l.kind < 0 { next.kind = name } else if l.id < 0 { next.id = name >= 1 << 31 ? i + 1 : name } // the ones with a name get a number
			if to >= 1 << 31 { if len(todo) < 1000 { append(&todo, next) }; continue }
			if next.at + 16 > len(exe) { continue }
			at, size := where_is(exe, sections, count, get32(exe, next.at)), get32(exe, next.at + 4)
			if at >= 0 && at + size <= len(exe) { append(things, Resource{next.kind, next.id, exe[at:at + size]}) }
		}
	}
}

// Kind, number and language: three levels of lists, and then the things. `place`: where the section is in memory.
@(private)
resource_section :: proc(things: []Resource, place: int) -> []byte {
	slice.sort_by(things, proc(a, b: Resource) -> bool { return a.kind != b.kind ? a.kind < b.kind : a.id < b.id })
	kinds := 0
	for t, i in things { if i == 0 || t.kind != things[i - 1].kind { kinds += 1 } }
	lists := 16 + kinds * 8
	languages := lists + kinds * 16 + len(things) * 8
	entries := languages + len(things) * 24
	data := entries + len(things) * 16
	size := data
	for t in things { size = up_to(size, 8) + len(t.data) }

	b := make([]byte, size, context.temp_allocator)
	put16(b, 14, kinds)
	k, at := 0, 0 // the kind, and where its list is
	next, free := lists, data
	for t, i in things {
		if i == 0 || t.kind != things[i - 1].kind {
			at = next
			put32(b, 16 + k * 8, t.kind)
			put32(b, 16 + k * 8 + 4, at | 1 << 31)
			next += 16
			k += 1
		}
		put16(b, at + 14, get16(b, at + 14) + 1)
		put32(b, next, t.id)
		put32(b, next + 4, (languages + i * 24) | 1 << 31)
		next += 8

		l, e := languages + i * 24, entries + i * 16
		put16(b, l + 14, 1)
		put32(b, l + 16, 0x409)
		put32(b, l + 20, e)
		free = up_to(free, 8)
		put32(b, e, place + free)
		put32(b, e + 4, len(t.data))
		copy(b[free:], t.data)
		free += len(t.data)
	}
	return b
}

// The icon in each size that Windows uses: the big ones as PNG, and the small ones without compressing, as they have always been.
@(private = "file")
icon_resources :: proc(p: engine.Picture, things: ^[dynamic]Resource) {
	SIZES := [?]int{16, 24, 32, 48, 64, 128, 256}
	list := make([]byte, 6 + len(SIZES) * 14, context.temp_allocator)
	put16(list, 2, 1)
	put16(list, 4, len(SIZES))
	for size, i in SIZES {
		pixels := engine.picture_square(p, size)
		data := size >= 128 ? engine.png_of(pixels, size, size) : bitmap_of(pixels, size)
		append(things, Resource{ICON, i + 1, data})
		line := list[6 + i * 14:]
		line[0], line[1] = byte(size), byte(size) // 256 is written 0
		put16(line, 4, 1)
		put16(line, 6, 32)
		put32(line, 8, len(data))
		put16(line, 12, i + 1)
	}
	append(things, Resource{ICONS, 1, list})
}

@(private = "file")
bitmap_of :: proc(pixels: []u8, size: int) -> []byte {
	holes := (size + 31) / 32 * 4 // bytes per row of the list of what is not seen, a bit for each pixel
	b := make([]byte, 40 + size * size * 4 + size * holes, context.temp_allocator)
	put32(b, 0, 40)
	put32(b, 4, size)
	put32(b, 8, size * 2) // the picture and the holes
	put16(b, 12, 1)
	put16(b, 14, 32)
	for y in 0 ..< size { // from the bottom
		row := 40 + (size - 1 - y) * size * 4
		hole := 40 + size * size * 4 + (size - 1 - y) * holes
		for x in 0 ..< size {
			c := pixels[(y * size + x) * 4:]
			b[row + x * 4], b[row + x * 4 + 1], b[row + x * 4 + 2], b[row + x * 4 + 3] = c[2], c[1], c[0], c[3]
			if c[3] == 0 { b[hole + x / 8] |= 0x80 >> uint(x % 8) }
		}
	}
	return b
}

// What is seen in the properties of the file, and in the list of programs that are running.
@(private = "file")
version_resource :: proc(x: ^Export) -> []byte {
	// blocks inside blocks: length, length of its value, whether it is text, its name and its value, each one at a multiple of 4
	begin :: proc(b: ^[dynamic]byte, name: string, value: int, text: bool) -> int {
		for len(b) % 4 != 0 { append(b, 0) }
		at := len(b)
		append(b, 0, 0, byte(value), byte(value >> 8), text ? 1 : 0, 0)
		wide(b, name)
		for len(b) % 4 != 0 { append(b, 0) }
		return at
	}
	end :: proc(b: ^[dynamic]byte, at: int) { put16(b[:], at, len(b) - at) }
	wide :: proc(b: ^[dynamic]byte, s: string) -> int {
		letters := make([]u16, len(s) + 1, context.temp_allocator)
		n := utf16.encode_string(letters, s) + 1
		for l in letters[:n] { append(b, byte(l), byte(l >> 8)) }
		return n
	}
	numbers: [4]int
	rest := x.project.version
	for &n in numbers {
		part, more := strings.split_iterator(&rest, ".")
		if !more { break }
		digits := 0
		for digits < len(part) && part[digits] >= '0' && part[digits] <= '9' { digits += 1 }
		n = min(strconv.parse_int(part[:digits]) or_else 0, 0xFFFF)
	}

	b := make([dynamic]byte, context.temp_allocator)
	all := begin(&b, "VS_VERSION_INFO", 52, false)
	fixed: [52]byte
	put32(fixed[:], 0, 0xFEEF04BD)
	put32(fixed[:], 4, 0x10000)
	for at in ([]int{8, 16}) { // of the file, and of what it is part of
		put32(fixed[:], at, numbers[0] << 16 | numbers[1])
		put32(fixed[:], at + 4, numbers[2] << 16 | numbers[3])
	}
	put32(fixed[:], 24, 0x3F)
	put32(fixed[:], 32, 0x40004) // for Windows
	put32(fixed[:], 36, 1) // a program
	append(&b, ..fixed[:])
	texts := begin(&b, "StringFileInfo", 0, true)
	table := begin(&b, "040904B0", 0, true)
	for row in ([][2]string{
		{"FileDescription", x.project.name}, {"ProductName", x.project.name}, {"FileVersion", x.project.version}, {"ProductVersion", x.project.version},
		{"OriginalFilename", fmt.tprintf("%s.exe", x.name)}, {"InternalName", x.id},
	}) {
		line := begin(&b, row[0], 0, true)
		letters := wide(&b, row[1]) // before looking for the block: it may have moved
		put16(b[:], line + 2, letters)
		end(&b, line)
	}
	end(&b, table)
	end(&b, texts)
	info := begin(&b, "VarFileInfo", 0, true)
	language := begin(&b, "Translation", 4, false)
	append(&b, 0x09, 0x04, 0xB0, 0x04)
	end(&b, language)
	end(&b, info)
	end(&b, all)
	return b[:]
}
