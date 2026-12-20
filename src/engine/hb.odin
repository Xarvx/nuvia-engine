package engine

import "core:strings"
import tt "vendor:stb/truetype"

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
		hb_buffer_destroy :: proc(buffer: rawptr) ---
		hb_buffer_clear_contents :: proc(buffer: rawptr) ---
		hb_buffer_add_utf8 :: proc(buffer: rawptr, text: cstring, text_length: i32, item_offset: u32, item_length: i32) ---
		hb_buffer_guess_segment_properties :: proc(buffer: rawptr) ---
		hb_shape :: proc(font: rawptr, buffer: rawptr, features: rawptr, num_features: u32) ---
		hb_buffer_get_length :: proc(buffer: rawptr) -> u32 ---
		hb_buffer_get_glyph_infos :: proc(buffer: rawptr, length: ^u32) -> [^]Hb_Glyph_Info ---
		hb_buffer_get_glyph_positions :: proc(buffer: rawptr, length: ^u32) -> [^]Hb_Glyph_Position ---
		hb_version_string :: proc() -> cstring ---
	}
}

when HARFBUZZ {
	hb_buf: rawptr

	// The HarfBuzz font of a face is made once and kept in `Face.hb`.
	hb_font_of :: proc(face: ^Face) -> rawptr {
		if face.hb == nil {
			blob := hb_blob_create(raw_data(face.data), u32(len(face.data)), HB_MEMORY_MODE_READONLY, nil, nil)
			hf := hb_face_create(blob, 0)
			face.hb = hb_font_create(hf)
			hb_ot_font_set_funcs(face.hb)
		}
		return face.hb
	}

	shape_line :: proc(f: ^Font, line: string) -> (out: Shaped_Line, ok: bool) {
		if len(f.faces) == 0 { return }
		all := make([dynamic]Shaped_Glyph, context.temp_allocator)
		w: f32
		for run in split_runs(line) { // one script (and one face) per run, so the shaper picks the right rules
			fi := shaping_face(f, run)
			face := &f.faces[fi]
			if hb_buf == nil { hb_buf = hb_buffer_create() }
			hb_buffer_clear_contents(hb_buf)
			hb_buffer_add_utf8(hb_buf, strings.clone_to_cstring(run, context.temp_allocator), i32(len(run)), 0, i32(len(run)))
			hb_buffer_guess_segment_properties(hb_buf)
			hb_shape(hb_font_of(face), hb_buf, nil, 0)
			n: u32
			infos := hb_buffer_get_glyph_infos(hb_buf, &n)
			poss := hb_buffer_get_glyph_positions(hb_buf, &n)
			sc := face_scale(f, fi) // HarfBuzz works in font units: pixels per unit
			for i in 0 ..< int(n) {
				g := Shaped_Glyph{gid = i32(infos[i].codepoint), face = fi, adv = f32(poss[i].x_advance) * sc, xoff = f32(poss[i].x_offset) * sc, yoff = f32(poss[i].y_offset) * sc}
				append(&all, g)
				w += g.adv
			}
		}
		return Shaped_Line{glyphs = all[:], width = w}, true
	}
} else {
	shape_line :: proc(f: ^Font, line: string) -> (out: Shaped_Line, ok: bool) { return }
}


shaper_name :: proc() -> string {
	when HARFBUZZ { return strings.concatenate({"HarfBuzz ", string(hb_version_string())}, context.temp_allocator) } else { return "no shaper (build without NUVIA_HARFBUZZ)" }
}

// Keeps the imports used when the build has no HarfBuzz.
@(private)
hb_imports_used :: proc() { _ = strings.clone; _ = tt.InitFont }
