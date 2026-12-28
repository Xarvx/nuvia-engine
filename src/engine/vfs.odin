package engine

import "base:runtime"
import "core:encoding/endian"
import "core:fmt"
import "core:slice"
import "core:strings"
import "../uni"

// Virtual file system: reads game files either from a project folder on disk
// (development) or from an .npk pack (exported games). Paths always use '/'.

NPK_MAGIC :: "NPK1"

VFS :: struct {
	root:    string,            // project dir when running from disk
	pack:    []byte,            // whole pack when running from .npk
	entries: map[string][2]u64, // path -> (offset, size) inside pack
	told:    map[string]bool,   // paths already warned about
	out:     map[string]bool,   // `nuvia check`: the files that the exported game will not have, in lower case. Who reads one is told
}

vfs: VFS

// One way of writing each path, whatever the way it was given: "res://ui\\./x.png" and "ui/sub/../x.png" are "ui/x.png".
normalize_path :: proc(p: string) -> string {
	s := strings.trim_prefix(p, "res://")
	ready := true
	from := 0
	for i in 0 ..= len(s) {
		if i < len(s) && s[i] != '/' { if s[i] == '\\' { ready = false; break }; continue }
		part := s[from:i]
		if (part == "" && len(s) > 0) || part == "." || part == ".." { ready = false; break }
		from = i + 1
	}
	if ready { return s }

	s, _ = strings.replace_all(s, "\\", "/", context.temp_allocator)
	start := strings.has_prefix(s, "//") ? "//" : strings.has_prefix(s, "/") ? "/" : "" // a full path (or one of the network)
	parts := make([dynamic]string, context.temp_allocator)
	for part in strings.split_iterator(&s, "/") {
		switch {
		case part == "" || part == ".":
		case part == ".." && len(parts) > 0 && parts[len(parts) - 1] != "..": pop(&parts)
		case: append(&parts, part)
		}
	}
	return strings.concatenate({start, strings.join(parts[:], "/", context.temp_allocator)}, context.temp_allocator)
}

vfs_mount_dir :: proc(dir: string) { vfs.root = dir } // `dir` is kept: it has to last

// `data` is kept while the game runs. Nothing changes unless the whole pack makes sense.
vfs_mount_pack :: proc(data: []byte) -> bool {
	if len(data) < 8 || string(data[:4]) != NPK_MAGIC { return false }
	count, _ := endian.get_u32(data[4:], .Little)
	pos := 8
	if u64(count) * 18 > u64(len(data)) { return false } // 18 = the least that an entry takes
	entries := make(map[string][2]u64, int(count))
	for _ in 0 ..< count {
		if pos + 2 > len(data) { delete(entries); return false }
		plen, _ := endian.get_u16(data[pos:], .Little)
		pos += 2
		if pos + int(plen) + 16 > len(data) { delete(entries); return false }
		path := string(data[pos:pos + int(plen)])
		pos += int(plen)
		off, _ := endian.get_u64(data[pos:], .Little)
		size, _ := endian.get_u64(data[pos + 8:], .Little)
		pos += 16
		if off > u64(len(data)) || size > u64(len(data)) - off { delete(entries); return false }
		entries[path] = {off, size}
	}
	delete(vfs.entries)
	vfs.pack, vfs.entries = data, entries
	return true
}

// Where a file is in the pack. Windows does not mind capitals and the pack does: a game that asked for "Hero.png" when
// the file is "hero.png" worked while developing, so it must work when exported too.
@(private = "file")
vfs_entry :: proc(p: string) -> (e: [2]u64, ok: bool) {
	if e, ok = vfs.entries[p]; ok { return }
	for name, found in vfs.entries {
		if len(name) == len(p) && strings.equal_fold(name, p) {
			vfs_tell(p, fmt.tprintf("the file is called \"%s\"", name))
			return found, true
		}
	}
	return
}

@(private = "file")
vfs_tell :: proc(p, what: string) {
	if vfs.told[p] { return }
	context.allocator = runtime.default_allocator() // the one there is may be only for a while: the one of a scene that is being read
	vfs.told[strings.clone(p)] = true
	warn("\"%s\": %s", p, what)
}

vfs_read :: proc(path: string, allocator := context.allocator) -> ([]byte, bool) {
	p := normalize_path(path)
	if p == "" { return nil, false }
	if vfs.pack != nil {
		e, ok := vfs_entry(p)
		return ok ? vfs.pack[e[0]:e[0] + e[1]] : nil, ok
	}
	if p == ".." || strings.has_prefix(p, "../") {
		vfs_tell(p, "it is out of the project's folder, so an exported game would not have it")
		return nil, false
	}
	if len(vfs.out) > 0 && vfs.out[strings.to_lower(p, context.temp_allocator)] { warn("%s", stays_out(p)) }
	return read_file(fmt.tprintf("%s/%s", vfs.root, p), allocator)
}

// Frees a buffer returned by vfs_read once the caller is done with it
// (pack entries are slices of the mounted pack and must not be freed).
vfs_release :: proc(data: []byte) {
	if vfs.pack == nil && len(data) > 0 { delete(data) }
}

// A file that is only needed until the end of the frame: nothing to release.
vfs_read_temp :: proc(path: string) -> ([]byte, bool) { return vfs_read(path, context.temp_allocator) }

// The same for a file of text: it comes in UTF-8, whatever program wrote it.
vfs_text :: proc(path: string) -> (string, bool) {
	data, ok := vfs_read_temp(path)
	return uni.text_of(data), ok
}

// The files that there are in a folder and in the ones inside it, in alphabetical order. (In the temp allocator.)
vfs_below :: proc(folder: string) -> []string {
	out := make([dynamic]string, context.temp_allocator)
	p := normalize_path(folder)
	if p == "" || p == ".." || strings.has_prefix(p, "../") { return nil }
	if vfs.pack != nil {
		for name in vfs.entries { if len(name) > len(p) && name[len(p)] == '/' && strings.equal_fold(name[:len(p)], p) { append(&out, name) } }
	} else if files, ok := project_files(fmt.tprintf("%s/%s", vfs.root, p)); ok {
		for f in files { append(&out, fmt.tprintf("%s/%s", p, f.rel)) }
	}
	slice.sort(out[:])
	return out[:]
}

vfs_exists :: proc(path: string) -> bool {
	p := normalize_path(path)
	if p == "" || p == ".." || strings.has_prefix(p, "../") { return false }
	if vfs.pack != nil { _, ok := vfs_entry(p); return ok }
	return file_mtime(fmt.tprintf("%s/%s", vfs.root, p)) != 0
}
