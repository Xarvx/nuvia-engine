package tests

import "base:runtime"
import "core:os"
import "core:sync"
import "core:testing"
import "../src/engine"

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

		_, err = engine.parse_model("x.obj", transmute([]u8)string("v 0 0 0\nf 1 2 3\n"))
		testing.expect_value(t, err, "line 2: a face uses a point that does not exist")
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
			steps3(2)
			_, _, n, ok = engine.physics3d_raycast({4, 0.5, 9}, {4, 0.5, -6})
			testing.expect(t, ok && n == house)
		})
	}
}
