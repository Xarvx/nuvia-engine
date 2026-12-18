package engine

import "core:encoding/endian"
import "core:fmt"
import "core:path/filepath"
import "core:strings"

// Virtual file system: reads game files either from a project folder on disk
// (development) or from an .npk pack (exported games). Paths always use '/'.

NPK_MAGIC        :: "NPK1"
NPK_FOOTER_MAGIC :: "NPKF"
NPK_FOOTER_SIZE  :: 12 // u64 offset + 4 magic

VFS :: struct {
	root:    string,            // project dir when running from disk
	pack:    []byte,            // whole pack when running from .npk
	entries: map[string][2]u64, // path -> (offset, size) inside pack
}

vfs: VFS

normalize_path :: proc(p: string) -> string {
	s, _ := strings.replace_all(p, "\\", "/", context.temp_allocator)
	s = strings.trim_prefix(s, "res://")
	s = strings.trim_prefix(s, "./")
	return s
}

vfs_mount_dir :: proc(dir: string) { vfs.root = dir }

// Try to mount a pack appended to `exe_path`, or `<exe dir>/game.npk`.
vfs_mount_embedded :: proc(exe_path: string) -> bool {
	if data, ok := read_file(exe_path); ok {
		if len(data) > NPK_FOOTER_SIZE && string(data[len(data) - 4:]) == NPK_FOOTER_MAGIC {
			off, _ := endian.get_u64(data[len(data) - NPK_FOOTER_SIZE:], .Little)
			if int(off) < len(data) { if vfs_mount_pack(data[off:len(data) - NPK_FOOTER_SIZE]) { return true } }
		}
		delete(data)
	}
	dir := filepath.dir(exe_path)
	// next to the executable, or (macOS .app bundle) in ../Resources
	for pack_path in ([]string{fmt.tprintf("%s/game.npk", dir), fmt.tprintf("%s/../Resources/game.npk", dir)}) {
		if data, ok := read_file(pack_path); ok {
			if vfs_mount_pack(data) { return true }
		}
	}
	return false
}

vfs_mount_pack :: proc(data: []byte) -> bool {
	if len(data) < 8 || string(data[:4]) != NPK_MAGIC { return false }
	count, _ := endian.get_u32(data[4:], .Little)
	pos := 8
	vfs.pack = data
	vfs.entries = make(map[string][2]u64)
	for _ in 0 ..< count {
		if pos + 2 > len(data) { return false }
		plen, _ := endian.get_u16(data[pos:], .Little)
		pos += 2
		if pos + int(plen) + 16 > len(data) { return false }
		path := strings.clone(string(data[pos:pos + int(plen)]))
		pos += int(plen)
		off, _ := endian.get_u64(data[pos:], .Little)
		size, _ := endian.get_u64(data[pos + 8:], .Little)
		pos += 16
		if off + size > u64(len(data)) { return false }
		vfs.entries[path] = {off, size}
	}
	return true
}

vfs_read :: proc(path: string) -> ([]byte, bool) {
	p := normalize_path(path)
	if vfs.pack != nil {
		if e, ok := vfs.entries[p]; ok { return vfs.pack[e[0]:e[0] + e[1]], true }
		return nil, false
	}
	full := fmt.tprintf("%s/%s", vfs.root, p)
	return read_file(full)
}

// Frees a buffer returned by vfs_read / vfs_read_string once the caller is done with it
// (pack entries are slices of the mounted pack and must not be freed).
vfs_release :: proc(data: []byte) {
	if vfs.pack == nil && len(data) > 0 { delete(data) }
}

vfs_read_string :: proc(path: string) -> (string, bool) {
	b, ok := vfs_read(path)
	return string(b), ok
}
