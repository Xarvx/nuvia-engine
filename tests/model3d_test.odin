package tests

import "base:runtime"
import "core:encoding/base64"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:sync"
import "core:testing"
import "../src/engine"
import ks "../src/kscript"

@(private = "file") MODELS :: #directory + "/../examples/models3d"

@(private = "file")
with_models :: proc(t: ^testing.T, body: proc(t: ^testing.T, root: ^engine.Node)) {
	sync.guard(&engine_g_lock)
	old := engine.g
	context.allocator = runtime.default_allocator() // models and buffers are kept
	engine.g = new(engine.Engine)
	defer { free(engine.g); engine.g = old }
	engine.g.headless = true
	engine.vfs_mount_dir(MODELS)
	defer engine.vfs_mount_dir("")
	engine.g.root = engine.node_new(.Node3D)
	body(t, engine.g.root)
	when engine.JOLT { engine.g.root = engine.node_new(.Node3D); steps3(1) }
}

@(test)
model_obj :: proc(t: ^testing.T) {
	with_models(t, proc(t: ^testing.T, root: ^engine.Node) {
		text := "# a quad and a triangle\nv 0 0 0\nv 1 0 0\nv 1 1 0\r\nv 0 1 0\nvt 0 0\nvt 1 1\nvn 0 0 2\nf 1/1 2/1 3/2 4/1\nf -4//1 -3//1 -2//1\n"
		m, err := engine.parse_model("x.obj", transmute([]u8)text)
		testing.expect_value(t, err, "")
		testing.expect_value(t, len(m.idx), 9)
		testing.expect_value(t, len(m.parts), 1)
		testing.expect(t, m.lo == {0, 0, 0} && m.hi == {1, 1, 0})
		for n in m.nrm { testing.expect(t, n == {0, 0, 1}) } // made for the quad, read (and made 1 long) for the triangle
		testing.expect(t, m.uv[0] == {0, 1} && m.uv[2] == {1, 0}) // v counts from the top here

		free_all(context.temp_allocator) // it is not of one frame
		for i in 0 ..< 64 { _ = make([]u8, 256, context.temp_allocator) }
		testing.expect(t, m.hi == {1, 1, 0} && m.pos[2] == {1, 1, 0} && m.nrm[2] == {0, 0, 1} && m.parts[0].count == 9)

		for bad in ([]string{"f 1 2 3", "f 1 0 1", "f 1 -2 1", "f 1/1 1 1", "f 1 x 1", "f 1//1 1 1"}) {
			_, err = engine.parse_model("x.obj", transmute([]u8)strings.concatenate({"v 0 0 0\n", bad, "\n"}))
			testing.expectf(t, err == "line 2: a face uses a point that does not exist", "%s: %s", bad, err)
		}
		_, err = engine.parse_model("x.obj", transmute([]u8)string("v 0 0 0\n"))
		testing.expect_value(t, err, "it has no triangles")

		tree := engine.load_model("tree.obj")
		testing.expect(t, tree != nil && tree == engine.load_model("./tree.obj"))
		if tree == nil { return }
		testing.expect_value(t, len(tree.parts), 2)
		testing.expect(t, tree.parts[0].image == nil && near3(tree.parts[0].color.r, 0.42, 1e-4))
		testing.expect(t, tree.parts[1].image != nil && tree.parts[1].cutout)
	})
}

@(test)
model_glb :: proc(t: ^testing.T) {
	with_models(t, proc(t: ^testing.T, root: ^engine.Node) {
		m := engine.load_model("house.glb")
		testing.expect(t, m != nil)
		if m == nil { return }
		testing.expect_value(t, len(m.parts), 4) // walls, wood, roof and the chimney, which is a node of its own
		testing.expectf(t, near3(m.hi.y, 4.8, 1e-3), "the chimney is moved by its node: %v", m.hi)
		testing.expect_value(t, len(m.images), 1)
		testing.expect(t, m.parts[0].image == m.parts[3].image)
		testing.expectf(t, near3(m.parts[2].color.r, 0.66, 0.01), "colours come back as they were chosen: %v", m.parts[2].color)
		testing.expect_value(t, m.images[0].levels[len(m.images[0].levels) - 1].w, 1)
	})
}

// A face can go inwards: an arrow, an L. All of it is drawn, once, and nothing that is out of it.
@(test)
model_faces_inwards :: proc(t: ^testing.T) {
	with_models(t, proc(t: ^testing.T, root: ^engine.Node) {
		Shape :: struct { text: string, area: f32, triangles: int }
		for s in ([]Shape{
			{"v 0 0 0\nv 0 0 1\nv 0 1 1\nv 0 1 0\nf 1 2 3 4\n", 1, 2},
			{"v 0.2 0 0.2\nv 0 0 1\nv -1 0 -1\nv 1 0 0\nf 1 2 3 4\n", 0, 2}, // an arrow, whose first corner is the one inside
			{"v 0 0 0\nv 2 0 0\nv 2 1 0\nv 1 1 0\nv 1 2 0\nv 0 2 0\nf 5 6 1 2 3 4\n", 3, 4}, // an L
			{"v 0 0 0\nv 0.0002 0 0\nv 0.0002 0.0001 0\nv 0.0001 0.0001 0\nv 0.0001 0.0002 0\nv 0 0.0002 0\nf 6 5 4 3 2 1\n", 3e-8, 4}, // a tiny one, seen from behind
		}) {
			m, err := engine.parse_model("x.obj", transmute([]u8)s.text)
			testing.expectf(t, err == "", "%s", err)
			if err != "" { continue }
			testing.expect_value(t, len(m.idx), s.triangles * 3)
			area, all: f32
			whole: engine.Vec3
			for i := 0; i < len(m.idx); i += 3 {
				a, b, c := m.pos[m.idx[i]], m.pos[m.idx[i + 1]], m.pos[m.idx[i + 2]]
				k := engine.vcross(b - a, c - a) / 2
				whole += k
				all += engine.vlen(k)
			}
			area = engine.vlen(whole)
			testing.expectf(t, near3(all / area, 1, 1e-3), "%s: its triangles cover each other: %v, and it has %v", s.text, all, area)
			if s.area > 0 { testing.expectf(t, near3(area / s.area, 1, 1e-3), "%s: %v and not %v", s.text, area, s.area) }
		}
	})
}

// A .gltf with some numbers inside: `accessors` says how they are taken, all of them from the view 0.
@(private = "file")
gltf_of :: proc(numbers: []f32, body, accessors: string) -> []u8 {
	bytes := (cast([^]u8)raw_data(numbers))[:len(numbers) * 4]
	return transmute([]u8)fmt.tprintf(`{{"asset":{{"version":"2.0"}},%s,"accessors":[%s],"bufferViews":[{{"buffer":0,"byteLength":%d}}],"buffers":[{{"byteLength":%d,"uri":"data:application/octet-stream;base64,%s"}}]}}`,
		body, accessors, len(bytes), len(bytes), base64.encode(bytes, allocator = context.temp_allocator))
}

@(test)
model_triangle_kinds :: proc(t: ^testing.T) {
	with_models(t, proc(t: ^testing.T, root: ^engine.Node) {
		square := []f32{0, 0, 0, 1, 0, 0, 0, 1, 0, 1, 1, 0, 0, 2, 0} // a strip of three
		read :: proc(t: ^testing.T, numbers: []f32, mode, count: int, node := "") -> ^engine.Mesh {
			m, err := engine.parse_model("x.gltf", gltf_of(numbers, fmt.tprintf(`"nodes":[{{"mesh":0%s}}],"meshes":[{{"primitives":[{{"attributes":{{"POSITION":0}},"mode":%d}}]}}]`, node, mode),
				fmt.tprintf(`{{"bufferView":0,"componentType":5126,"count":%d,"type":"VEC3"}}`, count)))
			testing.expectf(t, err == "", "%s", err)
			return m
		}
		if m := read(t, square, 5, 5); m != nil {
			testing.expect_value(t, len(m.idx), 9)
			for n in m.nrm { testing.expectf(t, n == {0, 0, 1}, "the strip has a side that looks away: %v", m.nrm) }
		}
		if m := read(t, square, 5, 4, `,"scale":[-1,1,1]`); m != nil { for n in m.nrm { testing.expect(t, n == {0, 0, 1}, "a mirrored strip looks away") } }
		fan := []f32{0, 0, 0, 1, 0, 0, 1, 1, 0, 0, 1, 0, -1, 1, 0}
		if m := read(t, fan, 6, 5); m != nil {
			testing.expect_value(t, len(m.idx), 9)
			for n in m.nrm { testing.expectf(t, n == {0, 0, 1}, "the fan has a side that looks away: %v", m.nrm) }
			testing.expect(t, m.lo == {-1, 0, 0} && m.hi == {1, 1, 0})
		}
	})
}

// Which of its pictures' places is used, and where they are moved to.
@(test)
model_picture_places :: proc(t: ^testing.T) {
	with_models(t, proc(t: ^testing.T, root: ^engine.Node) {
		numbers := []f32{0, 0, 0, 1, 0, 0, 0, 1, 0, /* uv 0 */ 9, 9, 9, 9, 9, 9, /* uv 1 */ 0, 0, 1, 0, 0, 1}
		numbers[13] = transmute(f32)u32(0x7FC00000) // not a number, in the places that are not used
		m, err := engine.parse_model("x.gltf", gltf_of(numbers, `"nodes":[{"mesh":0}],"meshes":[{"primitives":[{"attributes":{"POSITION":0,"TEXCOORD_0":1,"TEXCOORD_1":2},"material":0}]}],
			"materials":[{"pbrMetallicRoughness":{"baseColorTexture":{"index":0,"texCoord":1,"extensions":{"KHR_texture_transform":{"offset":[0.5,0],"scale":[2,1],"rotation":1.5707963}}}}}]`,
			`{"bufferView":0,"componentType":5126,"count":3,"type":"VEC3"},{"bufferView":0,"byteOffset":36,"componentType":5126,"count":3,"type":"VEC2"},{"bufferView":0,"byteOffset":60,"componentType":5126,"count":3,"type":"VEC2"}`))
		testing.expectf(t, err == "", "%s", err)
		if err != "" { return }
		want := [3]engine.Vec2{{0.5, 0}, {0.5, 2}, {-0.5, 0}}
		for uv, i in m.uv { testing.expectf(t, near3(uv.x, want[i].x, 1e-4) && near3(uv.y, want[i].y, 1e-4), "%v is not in %v", m.uv, want) }
	})
}

// Things that a file can say and nobody can draw.
@(test)
model_odd_numbers :: proc(t: ^testing.T) {
	with_models(t, proc(t: ^testing.T, root: ^engine.Node) {
		MESH :: `"nodes":[{"mesh":0}],"meshes":[{"primitives":[{"attributes":{"POSITION":0}}]}]`
		PLACES :: `{"bufferView":0,"componentType":5126,"count":3,"type":"VEC3"}`
		for bad in ([]u32{0x7FC00000, 0x7F800000, 0xFF800000, 0x7F000000}) { // not a number, endless, and only far too large
			_, err := engine.parse_model("x.gltf", gltf_of({0, 0, 0, 1, 0, transmute(f32)bad, 0, 1, 0}, MESH, PLACES))
			testing.expect_value(t, err, "it has points that are nowhere (damaged file?)")
			_, err = engine.parse_model("x.gltf", gltf_of({0, 0, 0, 1, 0, 0, 0, 1, 0, 0, transmute(f32)bad, 0, 0, 0, 1, 1, 1},
				MESH + `,"animations":[{"channels":[{"sampler":0,"target":{"node":0,"path":"translation"}}],"samplers":[{"input":1,"output":2}]}]`,
				PLACES + `,{"bufferView":0,"byteOffset":36,"componentType":5126,"count":2,"type":"SCALAR"},{"bufferView":0,"byteOffset":44,"componentType":5126,"count":2,"type":"VEC3"}`))
			testing.expect_value(t, err, "its animations do not add up (damaged file?)")
		}
		_, err := engine.parse_model("x.obj", transmute([]u8)string("v 0 0 0\nv nan 0 0\n"))
		testing.expect_value(t, err, "line 2: bad vertex")
	})
}

// A rope of 5000 bones, each one in the one before.
@(test)
model_long_chain :: proc(t: ^testing.T) {
	with_models(t, proc(t: ^testing.T, root: ^engine.Node) {
		LINKS :: 5000
		sb := strings.builder_make(context.temp_allocator)
		strings.write_string(&sb, `"scene":0,"scenes":[{"nodes":[0]}],"skins":[],"animations":[{}],"meshes":[{"primitives":[{"attributes":{"POSITION":0}}]}],"nodes":[`)
		for i in 0 ..< LINKS { fmt.sbprintf(&sb, `{{"name":"b%d","translation":[0,1,0],"children":[%d]}},`, i, i + 1) }
		strings.write_string(&sb, `{"name":"end","mesh":0}]`)
		m, err := engine.parse_model("x.gltf", gltf_of({0, 0, 0, 1, 0, 0, 0, 1, 0}, strings.to_string(sb), `{"bufferView":0,"componentType":5126,"count":3,"type":"VEC3"}`))
		testing.expectf(t, err == "", "%s", err)
		if err != "" { return }
		testing.expectf(t, m.lo.y == LINKS && m.hi.y == LINKS + 1, "the end of the rope is at %v", m.lo)
		testing.expect_value(t, len(engine.bone_names(m)), LINKS + 1)
		testing.expect_value(t, engine.bone_names(m)[LINKS], "end")
	})
}

// Names with spaces, letters written as %C3%B1, and the paths of another computer.
@(test)
model_files_beside :: proc(t: ^testing.T) {
	with_models(t, proc(t: ^testing.T, root: ^engine.Node) {
		red, blue := [4]u8{255, 0, 0, 255}, [4]u8{0, 0, 255, 255}
		numbers := []f32{0, 0, 0, 1, 0, 0, 0, 1, 0}
		project_with(
			{"wall.obj", "mtllib my colours.mtl\nv 0 0 0\nv 1 0 0\nv 0 1 0\nusemtl Red wall\nf 1 2 3\nusemtl Red roof\nf 1 2 3\nusemtl Painted\nf 1 2 3\nusemtl Far\nf 1 2 3\n"},
			{"my colours.mtl", "newmtl Red wall\nKd 1 0 0\nnewmtl Red roof\nKd 0.5 0 0\nnewmtl Painted\nmap_Kd -s 1 1 1 red.png\nnewmtl Far\nmap_Kd C:\\Users\\somebody\\my pictures\\blue sky.png\n"},
			{"red.png", string(engine.png_of(red[:], 1, 1))}, {"blue sky.png", string(engine.png_of(blue[:], 1, 1))},
			{"kit/door.obj", "mtllib paint/door.mtl\nv 0 0 0\nv 1 0 0\nv 0 1 0\nusemtl A\nf 1 2 3\n"},
			{"kit/paint/door.mtl", "newmtl A\nmap_Kd -clamp on -o 0.5 0 -mm 0 1 my red 2.png\n"}, {"kit/paint/my red 2.png", string(engine.png_of(red[:], 1, 1))},
			{"kit/gate.obj", "mtllib paint/gate.mtl\nv 0 0 0\nv 1 0 0\nv 0 1 0\nusemtl A\nf 1 2 3\n"}, {"kit/paint/gate.mtl", "newmtl A\nmap_Kd wood.png\n"}, {"kit/wood.png", string(engine.png_of(blue[:], 1, 1))},
			{"m/niño 1.bin", string((cast([^]u8)raw_data(numbers))[:36])},
			{"m/x.gltf", `{"asset":{"version":"2.0"},"nodes":[{"mesh":0}],"meshes":[{"primitives":[{"attributes":{"POSITION":0}}]}],"accessors":[{"bufferView":0,"componentType":5126,"count":3,"type":"VEC3"}],
				"bufferViews":[{"buffer":0,"byteLength":36}],"buffers":[{"byteLength":36,"uri":"ni%C3%B1o%201.bin"}]}`},
		)
		m := engine.load_model("wall.obj")
		testing.expect(t, m != nil && len(m.parts) == 4)
		if m == nil || len(m.parts) != 4 { return }
		testing.expect(t, m.parts[0].color == {1, 0, 0} && m.parts[1].color == {0.5, 0, 0}, "materials whose names begin the same are mixed up")
		testing.expect(t, m.parts[2].image != nil && m.parts[2].image.levels[0].px[0] == 0xFF0000FF)
		testing.expect(t, m.parts[3].image != nil && m.parts[3].image.levels[0].px[0] == 0xFFFF0000, "the picture with the path of another computer is not found")
		testing.expect(t, engine.load_model("m/x.gltf") != nil, "a name with %C3%B1 is not found")
		// options, and a picture that is next to the materials and not to the model
		m = engine.load_model("kit/door.obj")
		testing.expect(t, m != nil && len(m.parts) == 1 && m.parts[0].image != nil)
		m = engine.load_model("kit/gate.obj") // ... or the other way round
		testing.expect(t, m != nil && len(m.parts) == 1 && m.parts[0].image != nil)
		names :: proc(path: string) -> string {
			data, _ := engine.vfs_read_temp(path)
			return strings.join(engine.model_names(path, data), "|", context.temp_allocator)
		}
		testing.expect_value(t, names("kit/paint/door.mtl"), "my red 2.png")
		testing.expect_value(t, names("wall.obj"), "my colours.mtl")
		testing.expect_value(t, names("my colours.mtl"), "red.png|C:\\Users\\somebody\\my pictures\\blue sky.png")
		testing.expect_value(t, names("m/x.gltf"), "niño 1.bin")
	})
}

// Smaller copies of a picture with holes: what is not seen does not darken the rest.
@(test)
picture_with_holes :: proc(t: ^testing.T) {
	with_models(t, proc(t: ^testing.T, root: ^engine.Node) {
		px: [16][4]u8 // black that is not seen, but for a green corner
		px[0], px[1], px[4] = {0, 200, 0, 255}, {0, 100, 0, 255}, {0, 200, 0, 255}
		img := engine.image3_from_bytes(engine.png_of((cast([^]u8)&px)[:64], 4, 4))
		testing.expect(t, img != nil && img.cutout && len(img.levels) == 3)
		if img == nil { return }
		testing.expect_value(t, img.levels[0].px[0], 0xFF00C800)
		testing.expect_value(t, img.levels[0].px[5], 0x0000A700) // a hole beside it: (200 + 100 + 200) / 3
		testing.expect_value(t, img.levels[0].px[15], 0x0000A700) // and far from it
		testing.expect_value(t, img.levels[1].px[0], 0xBF00A700) // three of four
		testing.expect_value(t, img.levels[1].px[3] >> 24, 0)
		for &p in px { p = {10, 20, 30, 255} }
		px[0] = {250, 255, 30, 255}
		img = engine.image3_from_bytes(engine.png_of((cast([^]u8)&px)[:64], 4, 4))
		testing.expect_value(t, img.levels[1].px[0], 0xFF1E4F46) // (250 + 30) / 4, (255 + 60) / 4, 30
		testing.expect_value(t, img.levels[2].px[0], 0xFF1E2319)
	})
}

// Damaged files give an error (or an odd picture), never a crash.
@(test)
model_damaged :: proc(t: ^testing.T) {
	with_models(t, proc(t: ^testing.T, root: ^engine.Node) {
		data, err := os.read_entire_file(MODELS + "/house.glb", context.allocator)
		testing.expect(t, err == nil && len(data) > 20)
		if err != nil { return }
		for size := 0; size < len(data); size += 997 { _, e := engine.parse_model("cut.glb", data[:size]); testing.expect(t, e != "") }
		seed: u32 = 12345
		next :: proc(s: ^u32) -> int { s^ = s^ * 1664525 + 1013904223; return int(s^ >> 8) }
		json_size := int(data[12]) | int(data[13]) << 8
		copy_ := make([]u8, len(data))
		digits := "0123456789-e.,"
		for _ in 0 ..< 600 {
			copy(copy_, data)
			for _ in 0 ..< 3 {
				i := 20 + next(&seed) % json_size
				if copy_[i] >= '0' && copy_[i] <= '9' { copy_[i] = digits[next(&seed) % len(digits)] } else if next(&seed) % 4 == 0 { copy_[i] = u8(next(&seed)) }
			}
			_, _ = engine.parse_model("odd.glb", copy_)
			free_all(context.temp_allocator)
		}
	})
}

@(test)
textures_3d :: proc(t: ^testing.T) {
	with_models(t, proc(t: ^testing.T, root: ^engine.Node) {
		cam := add3(root, .Camera3D, "Cam", {0, 5, 0})
		cam.rot3 = {-90, 0, 0}
		add3(root, .Sky3D, "Sky", {}).fog = 0
		floor := add3(root, .Mesh3D, "Floor", {}, {4, 1, 4})
		floor.shape = .Plane
		px_left := engine.Image_Level{2, 1, make([]u32, 2)}
		px_left.px[0], px_left.px[1] = 0xFF0000FF, 0xFFFF0000 // red on the left, blue on the right
		img := new(engine.Image3)
		img.w, img.h = 2, 1
		append(&img.levels, px_left)
		tex := new(engine.Texture)
		tex.image3 = img
		floor.texture = tex
		red_blue :: proc(c: u32) -> (int, int) { return int(c >> 16 & 255), int(c & 255) }
		px := engine.render_to_pixels(cam, 160, 120)
		r, b := red_blue(px[60 * 160 + 60])
		testing.expectf(t, r > 80 && b < 40, "left half is red: %v %v", r, b)
		r, b = red_blue(px[60 * 160 + 100])
		testing.expectf(t, b > 80 && r < 40, "right half is blue: %v %v", r, b)

		sky := px[60 * 160 + 2]
		px_left.px[1], img.cutout = 0x00FF0000, true // holes
		px = engine.render_to_pixels(cam, 160, 120)
		testing.expectf(t, px[60 * 160 + 100] == sky, "see-through pixels are skipped: %x, sky is %x", px[60 * 160 + 100], sky)

		// the same picture whatever the rows are split into, and nothing left out between strips
		first := make([]u32, len(px))
		copy(first, px)
		for _ in 0 ..< 20 {
			px = engine.render_to_pixels(cam, 160, 120)
			for p, i in px { if p != first[i] { testing.expectf(t, false, "pixel %v changed", i); return } }
		}
	})
}

@(test)
model_bodies_3d :: proc(t: ^testing.T) {
	when engine.JOLT {
		with_models(t, proc(t: ^testing.T, root: ^engine.Node) {
			house := add3(root, .Mesh3D, "House", {}, body = .Static)
			testing.expect(t, engine.mesh_set_model(house, "house.glb"))
			rock := add3(root, .Mesh3D, "Rock", {0, 1.5, 0}, body = .Dynamic)
			testing.expect(t, engine.mesh_set_model(rock, "rock.obj"))
			steps3(150)
			testing.expectf(t, rock.pos3.y > 0.1 && rock.pos3.y < 0.6, "rests on the floor inside the house: %v", rock.pos3)
			rock.pos3 = {30, 0, 0}
			steps3(1)
			pos, _, n, ok := engine.physics3d_raycast({0, 1, 6}, {0, 1, -6})
			testing.expectf(t, ok && n == house && near3(pos.z, -2.2, 0.01), "through the door to the back wall: %v", pos)
			pos, _, _, ok = engine.physics3d_raycast({2, 0.5, 6}, {2, 0.5, -6})
			testing.expectf(t, ok && near3(pos.z, 2.5, 0.01), "the front wall is solid: %v", pos)
			house.size3 = {2, 2, 2}
			steps3(1)
			pos, _, _, ok = engine.physics3d_raycast({4, 0.5, 9}, {4, 0.5, -6})
			testing.expectf(t, ok && near3(pos.z, 5, 0.02), "size grows the body too: %v", pos)
			house.body = .Kinematic // must not crash: a mesh of triangles has no mass of its own
			engine.tree_changed()
			steps3(2)
			_, _, n, ok = engine.physics3d_raycast({4, 0.5, 9}, {4, 0.5, -6})
			testing.expect(t, ok && n == house)
		})
	}
}

@(private = "file") ANIMATED :: #directory + "/../examples/animation3d"
@(private = "file") FACE :: #directory + "/../examples/face3d"

// Channels: linear moves, the short way for turns, steps and curves.
@(test)
rig_channels :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	h := f32(0.70710678)
	r := engine.Rig{nodes = make([]engine.Rig_Node, 4)}
	for &n in r.nodes { n = {parent = -1, rest = {q = {0, 0, 0, 1}, s = {1, 1, 1}}} }
	c := engine.Clip{name = "a", length = 2}
	append(&c.channels,
		engine.Channel{node = 0, path = .Move, times = {0, 1, 2}, values = {{0, 0, 0, 0}, {2, 0, 0, 0}, {2, 4, 0, 0}}},
		engine.Channel{node = 1, path = .Turn, times = {0, 2}, values = {{0, 0, 0, 1}, {0, -h, 0, -h}}}, // 90 degrees about Y, written the long way
		engine.Channel{node = 2, path = .Scale, kind = .Step, times = {0, 1}, values = {{1, 1, 1, 0}, {3, 3, 3, 0}}},
		engine.Channel{node = 3, path = .Move, kind = .Cubic, times = {0, 2}, values = {{}, {}, {1, 0, 0, 0}, {1, 0, 0, 0}, {2, 0, 0, 0}, {}}})
	append(&r.clips, c)
	out: [4]engine.Local3
	engine.rig_sample(&r, 0, 1.5, out[:], nil)
	testing.expectf(t, near3(out[0].t.x, 2, 1e-5) && near3(out[0].t.y, 2, 1e-5), "%v", out[0].t)
	engine.rig_sample(&r, 0, 1, out[:], nil)
	testing.expectf(t, near3(out[1].q.y, 0.38268, 1e-4) && near3(out[1].q.w, 0.92388, 1e-4), "45 degrees: %v", out[1].q)
	testing.expect(t, out[2].s == {3, 3, 3})
	testing.expectf(t, near3(out[3].t.x, 1, 1e-5), "slopes that match a line give a line: %v", out[3].t)
	engine.rig_sample(&r, 0, 0.99, out[:], nil)
	testing.expect(t, out[2].s == {1, 1, 1})
	engine.rig_sample(&r, 0, 50, out[:], nil)
	testing.expect(t, out[0].t == {2, 4, 0}) // stays at the end
}

@(test)
model_animation :: proc(t: ^testing.T) {
	with_models(t, proc(t: ^testing.T, root: ^engine.Node) {
		engine.vfs_mount_dir(ANIMATED)
		// parts that turn: at 1/16 of a turn the sails (6 x 6, crossed) are narrower
		mill := add3(root, .Mesh3D, "Mill", {})
		testing.expect(t, engine.mesh_set_model(mill, "windmill.glb"))
		_, rest := engine.node_box(mill)
		testing.expectf(t, near3(rest.y, 7.2, 1e-3) && near3(rest.x, 3, 1e-3), "at rest: %v", rest)
		testing.expect(t, engine.mesh_play(mill, "spin", 0))
		_, start := engine.node_box(mill)
		testing.expectf(t, near3(start.y, 7.2, 1e-3), "starts where it was: %v", start)
		engine.mesh_animation_step(mill, 1) // 45 degrees
		_, turned := engine.node_box(mill)
		testing.expectf(t, turned.y < 6.95 && turned.y > 6.3, "turned: %v", turned)
		engine.mesh_animation_step(mill, 7.5) // one whole turn and half a second
		testing.expectf(t, near3(mill.anim_time, 0.5, 1e-3) && mill.playing, "goes round: %v", mill.anim_time)
		testing.expect(t, mill.model.hi == rest) // the model itself is not touched

		// a skeleton: at rest every vertex is where the file has it
		a, b := add3(root, .Mesh3D, "A", {}), add3(root, .Mesh3D, "B", {3, 0, 0})
		testing.expect(t, engine.mesh_set_model(a, "nubi.glb") && engine.mesh_set_model(b, "nubi.glb"))
		m := a.model
		testing.expect_value(t, len(m.rig.clips), 5)
		testing.expect_value(t, len(m.rig.skin), len(m.pos))
		for p, i in m.pos {
			d := p - m.rig.pos[i]
			if abs(d.x) + abs(d.y) + abs(d.z) > 1e-4 { testing.expectf(t, false, "vertex %v moved %v", i, d); break }
		}
		testing.expect(t, !engine.mesh_play(a, "fly", 0) && a.pose == nil)
		testing.expect(t, engine.mesh_play(a, "RUN", 0) && a.animation == "run")
		testing.expect(t, engine.mesh_play(b, "idle", 0))
		engine.mesh_animation_step(a, 0.15)
		na, nb := engine.node_mesh(a), engine.node_mesh(b)
		testing.expect(t, na != nb && raw_data(na.idx) == raw_data(nb.idx)) // own vertices, shared triangles
		testing.expectf(t, na.hi.z - na.lo.z > nb.hi.z - nb.lo.z + 0.2, "one runs, the other stands: %v %v", na.hi - na.lo, nb.hi - nb.lo)
		for n in na.nrm { if !near3(n.x * n.x + n.y * n.y + n.z * n.z, 1, 1e-3) { testing.expectf(t, false, "normal %v", n); break } }

		// changing takes `fade` seconds and starts from what was seen
		before := na.pos[len(na.pos) - 1]
		testing.expect(t, engine.mesh_play(a, "idle", 0.2, restart = false))
		first := engine.node_mesh(a).pos[len(na.pos) - 1]
		testing.expectf(t, near3(first.x, before.x, 1e-3) && near3(first.y, before.y, 1e-3) && near3(first.z, before.z, 1e-3), "no jump: %v %v", before, first)
		engine.mesh_animation_step(a, 0.1)
		time := a.anim_time
		testing.expect(t, engine.mesh_play(a, "idle", 0.2, restart = false) && a.anim_time == time) // already playing: nothing happens
		engine.mesh_animation_step(b, 0.1); engine.mesh_animation_step(a, 0.2); engine.mesh_animation_step(b, 0.2)
		pa, pb := engine.node_mesh(a).pos[0], engine.node_mesh(b).pos[0]
		testing.expectf(t, near3(pa.y, pb.y, 1e-3), "both stand now: %v %v", pa, pb)

		// once, and back
		testing.expect(t, engine.mesh_play_once(a, "jump", 0))
		testing.expect(t, !engine.mesh_animation_step(a, 0.6) && a.animation == "jump")
		testing.expect(t, engine.mesh_animation_step(a, 0.2) && a.animation == "idle" && a.playing)
		a.loop_anim = false
		engine.mesh_play(a, "wave", 0)
		testing.expect(t, engine.mesh_animation_step(a, 9) && !a.playing && near3(a.anim_time, 1.8, 1e-3)) // stays at the end
		testing.expect(t, !engine.mesh_animation_step(a, 9))
		a.play_speed = -1
		engine.mesh_play(a, "wave", 0)
		testing.expect(t, near3(a.anim_time, 1.8, 1e-3) && engine.mesh_animation_step(a, 2) && a.anim_time == 0)

		// it is saved; another model without that animation leaves it at rest
		text := engine.scene_to_string(b)
		testing.expectf(t, strings.contains(text, "animation = \"idle\"") && !strings.contains(text, "playing"), "%s", text)
		engine.mesh_play(a, "", 0)
		testing.expect(t, a.pose == nil && engine.node_mesh(a) == m)
		testing.expect(t, engine.mesh_set_model(b, "windmill.glb") && b.pose == nil && b.animation == "idle")
	})
}

// What hangs from a bone moves exactly like the skin of that bone.
@(test)
model_bones :: proc(t: ^testing.T) {
	with_models(t, proc(t: ^testing.T, root: ^engine.Node) {
		engine.vfs_mount_dir(ANIMATED)
		far :: proc(a, b: engine.Vec3) -> f32 { d := a - b; return abs(d.x) + abs(d.y) + abs(d.z) }
		at :: proc(n: ^engine.Node) -> engine.Vec3 { return engine.mat_col(engine.node_global_matrix3(n), 3) }
		body := add3(root, .Mesh3D, "Body", {4, 1, -2})
		body.rot3 = {0, 30, 0}
		testing.expect(t, engine.mesh_set_model(body, "nubi.glb"))
		names := engine.bone_names(body.model)
		testing.expectf(t, len(names) == 11 && names[0] == "hips", "%v", names)

		hat := add3(body, .Mesh3D, "Hat", {0, 0.5, 0})
		engine.node_set_bone(hat, "HEAD")
		gm := engine.node_global_matrix3(hat)
		testing.expectf(t, far(engine.mat_col(gm, 3), {4, 1 + 1.18 + 0.5, -2}) < 1e-4, "at rest: %v", engine.mat_col(gm, 3))
		testing.expectf(t, far(engine.mat_col(gm, 1), {0, 1, 0}) < 1e-4, "straight at rest: %v", engine.mat_col(gm, 1))

		// a point of the hand, by hanging and by skinning
		rig := body.model.rig
		hand := engine.bone_find(body.model, "hand.R")
		v := -1
		for s, i in rig.skin { if s.weight[0] == 1 && rig.bones[s.bone[0]].node == hand { v = i; break } }
		testing.expect(t, v >= 0)
		dot := add3(body, .Node3D, "Dot", rig.pos[v] - engine.Vec3{-0.31, 0.84, 0})
		engine.node_set_bone(dot, "hand.R")
		first := at(dot)
		skin_at :: proc(body: ^engine.Node, v: int) -> engine.Vec3 {
			p := engine.node_mesh(body).pos[v] * body.size3
			m := engine.node_global_matrix3(body)
			return engine.mat_col(m, 0) * p.x + engine.mat_col(m, 1) * p.y + engine.mat_col(m, 2) * p.z + engine.mat_col(m, 3)
		}
		moved := f32(0)
		for clip in ([]string{"run", "wave", "jump"}) {
			engine.mesh_play(body, clip, 0.1)
			for _ in 0 ..< 9 {
				engine.mesh_animation_step(body, 0.07)
				a := at(dot) // asked before the vertices move
				b := skin_at(body, v)
				testing.expectf(t, far(a, b) < 1e-3, "%s %v: %v, skin %v", clip, body.anim_time, a, b)
				moved = max(moved, far(a, first))
			}
		}
		testing.expectf(t, moved > 0.5, "%v", moved)

		// placing it by hand in the world, and a bigger model: it goes along but keeps its own size
		testing.expect(t, engine.node_set_prop(&dot.native, "global_position", ks.Vec3{1, 2, 3}))
		testing.expectf(t, far(at(dot), {1, 2, 3}) < 1e-4, "%v", at(dot))
		engine.mesh_play(body, "", 0)
		body.size3 = {2, 2, 2}
		gm = engine.node_global_matrix3(hat)
		testing.expectf(t, far(engine.mat_col(gm, 3), {4, 1 + 2.36 + 0.5, -2}) < 1e-4 && far(engine.mat_col(gm, 1), {0, 1, 0}) < 1e-4, "%v", gm)

		text := engine.scene_to_string(body)
		testing.expectf(t, strings.contains(text, "bone = \"hand.R\""), "%s", text)

		// a bone that is not there: it hangs from the model itself, until another model has it
		engine.node_set_bone(hat, "sails")
		testing.expect(t, far(at(hat), {4, 1.5, -2}) < 1e-4)
		body.size3 = {1, 1, 1}
		testing.expect(t, engine.mesh_set_model(body, "windmill.glb"))
		testing.expectf(t, near3(at(hat).y, 1 + 4.2 + 0.5, 1e-3), "%v", at(hat)) // parts that move have names too
	})
}

@(test)
model_morphs :: proc(t: ^testing.T) {
	with_models(t, proc(t: ^testing.T, root: ^engine.Node) {
		engine.vfs_mount_dir(FACE)
		face := add3(root, .Mesh3D, "Face", {})
		testing.expect(t, engine.mesh_set_model(face, "face.glb"))
		if face.model == nil { return }
		m := face.model
		testing.expect_value(t, engine.morph_names(m), "smile, sad, open, blink, wide, frown, brows_up")
		same :: proc(a, b: []engine.Vec3) -> f32 { worst: f32; for v, i in a { d := v - b[i]; worst = max(worst, abs(d.x) + abs(d.y) + abs(d.z)) }; return worst }
		testing.expect(t, engine.node_mesh(face) == m, "nothing on: the model itself is drawn")

		// one by hand: each vertex goes where the file says, half way with 0.5
		smile := m.rig.morphs[engine.morph_find(m, "SMILE")]
		testing.expect(t, len(smile.deltas) > 50 && len(smile.deltas) < len(m.pos) / 2)
		testing.expect(t, engine.node_set_morph(face, "Smile", 0.5))
		half := engine.node_mesh(face)
		testing.expect(t, half != m)
		d := smile.deltas[len(smile.deltas) / 2]
		testing.expect(t, near3(half.pos[d.vert].y, m.pos[d.vert].y + d.pos.y * 0.5, 1e-5))
		for n in half.nrm { l := n.x * n.x + n.y * n.y + n.z * n.z; if abs(l - 1) > 1e-3 { testing.expectf(t, false, "normal %v", n); break } }
		testing.expect(t, engine.node_set_morph(face, "smile", 0))
		testing.expect(t, same(engine.node_mesh(face).pos[:], m.pos[:]) < 1e-5)

		// unknown names, silly values
		testing.expect(t, !engine.node_set_morph(face, "grin", 1))
		testing.expect(t, engine.node_set_morph(face, "sad", 1e30))
		v, _ := engine.node_get_morph(face, "sad")
		testing.expect_value(t, v, f32(engine.MORPH_MAX))
		engine.node_set_morph(face, "sad", 0)

		// an animation blinks, and what the script says goes on top
		blink := m.rig.morphs[engine.morph_find(m, "blink")].deltas[0]
		rig := m.rig
		engine.mesh_play(face, "idle", 0)
		face.anim_time = 1.0 // eyes closed
		out, w := make([]engine.Local3, len(rig.nodes)), make([]f32, len(rig.morphs))
		engine.rig_sample(rig, 0, 1.0, out, w)
		testing.expectf(t, near3(w[3], 1, 0.01) && w[0] == 0, "%v", w)
		engine.node_mesh(face)
		testing.expect(t, near3(face.pose.applied[3], 1, 0.01))
		p := face.pose.base_pos[blink.vert] - rig.pos[blink.vert]
		testing.expectf(t, near3(p.x, blink.pos.x, 1e-3) && near3(p.y, blink.pos.y, 1e-3), "%v %v", p, blink.pos)
		engine.node_set_morph(face, "smile", 1)
		engine.node_mesh(face)
		testing.expect(t, near3(face.pose.applied[3], 1, 0.01) && face.pose.applied[0] == 1)
		// changing to another one is smooth: half way, half closed
		face.playing = false
		engine.mesh_play(face, "talk", 1)
		engine.mesh_animation_step(face, 0.5)
		engine.rig_sample(rig, 1, face.anim_time, out, w)
		engine.node_mesh(face)
		testing.expectf(t, near3(face.pose.applied[3], 0.5 + w[3] / 2, 0.02), "%v, %v", face.pose.applied[3], w[3])
		// back to rest: the smile stays
		engine.mesh_play(face, "", 0)
		engine.node_mesh(face)
		testing.expect(t, face.pose != nil && face.pose.applied[0] == 1 && face.pose.applied[3] == 0)
		testing.expect(t, engine.mesh_play_once(face, "talk", 0) && face.pose.back == -1)
		engine.mesh_play(face, "", 0)

		// scenes and tweens; another model and back
		text := engine.scene_to_string(face)
		testing.expectf(t, strings.contains(text, "morph.smile = 1") && !strings.contains(text, "morph.sad"), "%s", text)
		other := engine.node_new(.Mesh3D)
		testing.expect(t, engine.set_scene_property(other, "model", "\"face.glb\"") == "" && engine.set_scene_property(other, "morph.smile", "0.25") == "")
		got, ok := engine.node_get_prop(&other.native, "morph.smile")
		testing.expect(t, ok && got.(f64) == 0.25)
		_, ok = engine.node_get_prop(&other.native, "morph.grin")
		testing.expect(t, !ok)
		engine.mesh_set_model(face, "")
		testing.expect(t, face.pose == nil)
		engine.mesh_set_model(face, "face.glb")
		testing.expect(t, face.pose != nil && face.pose.extra[0] == 1)
	})
}

@(test)
model_morph_kinds :: proc(t: ^testing.T) {
	with_models(t, proc(t: ^testing.T, root: ^engine.Node) {
		// a triangle without normals, seen from both sides, on from the start, without names; the second one leaves it as it is
		f := []f32{0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0} // positions; 0 0 1 goes to a single vertex
		bytes := make([dynamic]u8)
		append(&bytes, ..(cast([^]u8)raw_data(f))[:len(f) * 4])
		append(&bytes, 1, 0, 0, 0) // the place of the only change
		data := base64.encode(bytes[:])
		json := strings.concatenate({`{"asset":{"version":"2.0"},"nodes":[{"mesh":0},{"mesh":0,"translation":[0,0,5]}],"meshes":[{"weights":[1,0],"primitives":[{"attributes":{"POSITION":0},"material":0,"targets":[{"POSITION":1},{"POSITION":2}]}]}],
			"materials":[{"doubleSided":true}],
			"accessors":[{"bufferView":0,"componentType":5126,"count":3,"type":"VEC3"},
				{"componentType":5126,"count":3,"type":"VEC3","sparse":{"count":1,"indices":{"bufferView":2,"componentType":5123},"values":{"bufferView":1}}},
				{"componentType":5126,"count":3,"type":"VEC3"}],
			"bufferViews":[{"buffer":0,"byteLength":36},{"buffer":0,"byteOffset":36,"byteLength":12},{"buffer":0,"byteOffset":72,"byteLength":4}],
			"buffers":[{"byteLength":76,"uri":"data:application/octet-stream;base64,`, data, `"}]}`})
		m, err := engine.parse_model("tri.gltf", transmute([]u8)json)
		testing.expectf(t, err == "", "%s", err)
		if err != "" { return }
		testing.expect_value(t, engine.morph_names(m), "morph1, morph2, morph1_2, morph2_2") // two nodes: each has its own
		testing.expect_value(t, len(m.pos), 12)
		testing.expectf(t, m.pos[1] == {1, 0, 1} && m.pos[4] == {1, 0, 1} && m.pos[7] == {1, 0, 6}, "it starts with its first shape on: %v", m.pos)
		h := f32(0.70710678)
		testing.expectf(t, near3(m.nrm[0].x, -h, 1e-4) && near3(m.nrm[0].z, h, 1e-4) && near3(m.nrm[3].z, -h, 1e-4), "faces turn with it: %v", m.nrm)
		testing.expect_value(t, len(m.rig.morphs[1].deltas), 0)
		n := add3(root, .Mesh3D, "Tri", {})
		n.model = m
		testing.expect(t, engine.node_set_morph(n, "morph1", -1))
		testing.expect(t, engine.node_mesh(n).pos[1] == {1, 0, 0} && engine.node_mesh(n).pos[7] == {1, 0, 6})
	})
}

@(test)
model_animation_damaged :: proc(t: ^testing.T) {
	with_models(t, proc(t: ^testing.T, root: ^engine.Node) {
		for file in ([]string{ANIMATED + "/nubi.glb", FACE + "/face.glb"}) {
			data, err := os.read_entire_file(file, context.allocator)
			testing.expect(t, err == nil)
			if err != nil { return }
			seed: u32 = 777
			next :: proc(s: ^u32) -> int { s^ = s^ * 1664525 + 1013904223; return int(s^ >> 8) }
			json_size := int(data[12]) | int(data[13]) << 8
			copy_ := make([]u8, len(data))
			digits := "0123456789-e.,"
			read := 0
			for round in 0 ..< 400 {
				copy(copy_, data)
				for _ in 0 ..< (round % 4 == 0 ? 3 : 1) {
					i := 20 + next(&seed) % json_size
					if copy_[i] >= '0' && copy_[i] <= '9' { copy_[i] = digits[next(&seed) % (round % 4 == 0 ? len(digits) : 10)] } else if round % 4 == 0 { copy_[i] = u8(next(&seed)) }
				}
				for _ in 0 ..< (round % 2) * 20 { copy_[20 + json_size + next(&seed) % (len(data) - 20 - json_size)] = u8(next(&seed)) }
				m, e := engine.parse_model("odd.glb", copy_)
				if e == "" && m.rig != nil {
					read += 1
					n := engine.node_new(.Mesh3D)
					n.model = m
					for c in m.rig.clips { engine.mesh_play(n, c.name, 0.1); engine.mesh_animation_step(n, 0.05); engine.node_mesh(n) }
					for q in m.rig.morphs { engine.node_set_morph(n, q.name, 0.5); engine.node_mesh(n) }
					hung := add3(n, .Node3D, "Hung", {})
					for b in engine.bone_names(m) { engine.node_set_bone(hung, b); engine.node_global_matrix3(hung) }
					engine.pose_free(n)
				}
				free_all(context.temp_allocator)
			}
			testing.expectf(t, read > 50, "only %v could be read", read)
		}
	})
}
