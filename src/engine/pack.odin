package engine

import "core:encoding/endian"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"

// Builds an .npk pack from every file under `project_dir` (skipping dot-folders and `export/`).
// Layout: "NPK1" u32 count | entries{u16 pathlen, path, u64 offset, u64 size}... | data
// project.nuvia text with its `konsole` line replaced by `konsole = <value>` (what the exporter packs; see konsole.odin).
project_text_with_konsole :: proc(text, value: string) -> string {
	sb := strings.builder_make()
	src := text
	for line in strings.split_lines_iterator(&src) {
		eq := strings.index_byte(line, '=')
		if eq >= 0 && strings.trim_space(line[:eq]) == "konsole" { continue }
		strings.write_string(&sb, line)
		strings.write_byte(&sb, '\n')
	}
	fmt.sbprintf(&sb, "konsole = %s\n", value)
	return strings.to_string(sb)
}

// `konsole`: when not empty, the packed project.nuvia gets `konsole = <konsole>` (off | on | debug): the ONLY thing the runtime reads.
pack_directory :: proc(project_dir: string, konsole := "") -> (pack: []byte, ok: bool) {
	Item :: struct { rel: string, full: string }
	items: [dynamic]Item
	defer delete(items)

	walk :: proc(dir, root: string, items: ^[dynamic]Item) {
		infos, err := os.read_all_directory_by_path(dir, context.temp_allocator)
		if err != nil { return }
		for info in infos {
			if strings.has_prefix(info.name, ".") || info.name == "export" { continue }
			full, _ := filepath.join({dir, info.name}, context.temp_allocator)
			if info.type == .Directory {
				walk(full, root, items)
			} else {
				rel := normalize_path(full[len(root):])
				rel = strings.trim_prefix(rel, "/")
				append(items, Item{strings.clone(rel), strings.clone(full)})
			}
		}
	}
	walk(project_dir, project_dir, &items)
	if len(items) == 0 { return nil, false }

	header_size := 8
	for it in items { header_size += 2 + len(it.rel) + 16 }

	buf := make([dynamic]byte)
	resize(&buf, header_size)
	copy(buf[:4], NPK_MAGIC)
	endian.put_u32(buf[4:], .Little, u32(len(items)))
	pos := 8
	data_off := header_size
	blobs := make([dynamic][]byte)
	defer delete(blobs)
	for it in items {
		data, rok := read_file(it.full)
		if !rok { fmt.eprintfln("pack: cannot read %s", it.full); return nil, false }
		if konsole != "" && it.rel == "project.nuvia" {
			rewritten := project_text_with_konsole(string(data), konsole)
			delete(data)
			data = transmute([]byte)rewritten
		}
		append(&blobs, data)
		endian.put_u16(buf[pos:], .Little, u16(len(it.rel)))
		pos += 2
		copy(buf[pos:], it.rel)
		pos += len(it.rel)
		endian.put_u64(buf[pos:], .Little, u64(data_off))
		endian.put_u64(buf[pos + 8:], .Little, u64(len(data)))
		pos += 16
		data_off += len(data)
	}
	for b in blobs { append(&buf, ..b); delete(b) }
	return buf[:], true
}

// Writes `exe` + pack + footer (u64 pack offset + "NPKF") so the exe is self-contained.
write_exe_with_pack :: proc(exe_bytes: []byte, pack: []byte, out_path: string) -> bool {
	out := make([dynamic]byte, 0, len(exe_bytes) + len(pack) + NPK_FOOTER_SIZE)
	defer delete(out)
	append(&out, ..exe_bytes)
	off := len(out)
	append(&out, ..pack)
	footer: [NPK_FOOTER_SIZE]byte
	endian.put_u64(footer[:], .Little, u64(off))
	copy(footer[8:], NPK_FOOTER_MAGIC)
	append(&out, ..footer[:])
	return write_file(out_path, out[:])
}
