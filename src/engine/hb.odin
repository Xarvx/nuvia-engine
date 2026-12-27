package engine

// Thin Odin bindings for the few HarfBuzz (MIT) functions Nuvia uses for complex scripts (Devanagari, Thai, Bengali...).
// Only compiled in when the build defines NUVIA_HARFBUZZ=true (build.ps1 does it when third_party/harfbuzz/<platform>/ has
// the library; tools/harfbuzz/README.md). Without it text in those scripts shows loose glyphs, as before.

HARFBUZZ :: #config(NUVIA_HARFBUZZ, false)

when HARFBUZZ {
	when ODIN_OS == .Windows {
		foreign import harfbuzz "../../third_party/harfbuzz/windows/harfbuzz.lib"
	} else when ODIN_OS == .Linux && ODIN_ARCH == .arm64 {
		foreign import harfbuzz { "../../third_party/harfbuzz/android/libharfbuzz.a", "system:c++_static", "system:c++abi", "system:unwind" }
	} else when ODIN_OS == .Linux {
		foreign import harfbuzz { "../../third_party/harfbuzz/linux/libharfbuzz.a", "system:stdc++" }
	} else {
		foreign import harfbuzz { "../../third_party/harfbuzz/macos/libharfbuzz.a", "system:c++" }
	}

	Hb_Glyph_Info :: struct { codepoint, mask, cluster, var1, var2: u32 }
	Hb_Glyph_Position :: struct { x_advance, y_advance, x_offset, y_offset: i32, var: u32 }

	HB_MEMORY_MODE_READONLY :: 1

	@(default_calling_convention = "c")
	foreign harfbuzz {
		hb_blob_create :: proc(data: [^]byte, length: u32, mode: i32, user_data: rawptr, destroy: rawptr) -> rawptr ---
		hb_face_create :: proc(blob: rawptr, index: u32) -> rawptr ---
		hb_font_create :: proc(face: rawptr) -> rawptr ---
		hb_ot_font_set_funcs :: proc(font: rawptr) ---
		hb_buffer_create :: proc() -> rawptr ---
		hb_buffer_clear_contents :: proc(buffer: rawptr) ---
		hb_buffer_add_utf8 :: proc(buffer: rawptr, text: cstring, text_length: i32, item_offset: u32, item_length: i32) ---
		hb_buffer_guess_segment_properties :: proc(buffer: rawptr) ---
		hb_shape :: proc(font: rawptr, buffer: rawptr, features: rawptr, num_features: u32) ---
		hb_buffer_get_glyph_infos :: proc(buffer: rawptr, length: ^u32) -> [^]Hb_Glyph_Info ---
		hb_buffer_get_glyph_positions :: proc(buffer: rawptr, length: ^u32) -> [^]Hb_Glyph_Position ---
	}
}

when HARFBUZZ {
	@(private = "file") hb_buf: rawptr

	// The letters of a run of text in one script, as the font wants them: joined, reordered and in their places.
	@(private)
	shape_run :: proc(face: Face, run: string) -> []Shaped_Glyph {
		file := face.file
		if file.hb == nil {
			blob := hb_blob_create(raw_data(file.data), u32(len(file.data)), HB_MEMORY_MODE_READONLY, nil, nil)
			file.hb = hb_font_create(hb_face_create(blob, 0))
			hb_ot_font_set_funcs(file.hb)
		}
		if hb_buf == nil { hb_buf = hb_buffer_create() }
		hb_buffer_clear_contents(hb_buf)
		hb_buffer_add_utf8(hb_buf, cstring(raw_data(run)), i32(len(run)), 0, i32(len(run)))
		hb_buffer_guess_segment_properties(hb_buf)
		hb_shape(file.hb, hb_buf, nil, 0)
		n: u32
		infos := hb_buffer_get_glyph_infos(hb_buf, &n)
		places := hb_buffer_get_glyph_positions(hb_buf, &n)
		out := make([]Shaped_Glyph, n, context.temp_allocator)
		for &s, i in out { // HarfBuzz works in units of the font
			s = {i32(infos[i].codepoint), f32(places[i].x_advance) * face.scale, Vec2{f32(places[i].x_offset), f32(places[i].y_offset)} * face.scale}
		}
		return out
	}
} else {
	@(private)
	shape_run :: proc(face: Face, run: string) -> []Shaped_Glyph { return nil }
}
