package tests

import "base:runtime"
import "core:encoding/endian"
import "core:mem"
import "core:os"
import "core:sync"
import "core:testing"
import "../src/engine"

// Exported games read their files out of one big pack: nobody may free a piece of it.
@(test)
sounds_from_a_pack :: proc(t: ^testing.T) {
	sync.guard(&engine_g_lock)
	old_g, old_vfs := engine.g, engine.vfs
	defer { engine.g = old_g; engine.vfs = old_vfs }
	context.allocator = runtime.default_allocator()
	engine.g = new(engine.Engine)

	wav, err := os.read_entire_file("examples/sparks/sounds/click.wav", context.allocator)
	if !testing.expect(t, err == nil) { return }
	NAME :: "pack_test_click.wav"
	pack := make([dynamic]u8)
	head: [8]u8
	copy(head[:], engine.NPK_MAGIC)
	endian.put_u32(head[4:], .Little, 1)
	append(&pack, ..head[:])
	entry: [2 + len(NAME) + 16]u8
	endian.put_u16(entry[:], .Little, len(NAME))
	copy(entry[2:], NAME)
	endian.put_u64(entry[2 + len(NAME):], .Little, u64(len(head) + len(entry)))
	endian.put_u64(entry[2 + len(NAME) + 8:], .Little, u64(len(wav)))
	append(&pack, ..entry[:])
	append(&pack, ..wav)
	if !testing.expect(t, engine.vfs_mount_pack(pack[:])) { return }

	_ = engine.localized_path(NAME) // so that its cache does not count below
	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator)
	track.bad_free_callback = mem.tracking_allocator_bad_free_callback_add_to_array
	context.allocator = mem.tracking_allocator(&track)
	s := engine.load_sound(NAME)
	testing.expect(t, s != nil && len(s.frames) > 0)
	for b in track.bad_free_array { testing.expectf(t, false, "freed something that is not its own: %v", b.location) }
	testing.expect(t, engine.load_sound(NAME) == s)
}
