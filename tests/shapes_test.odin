package tests

import "core:math"
import "core:testing"
import "../src/engine"

@(private = "file")
area_of :: proc(p: []engine.Vec2) -> f32 {
	a: f32
	for _, i in p { a += engine.cross2(p[i], p[(i + 1) % len(p)]) }
	return abs(a) * 0.5
}

// Cutting an outline into triangles must keep its area, whatever its winding, dents or straight corners.
@(test)
triangles_cover_the_outline :: proc(t: ^testing.T) {
	bowl := []engine.Vec2{{-90, -50}, {-70, -50}, {-45, 20}, {45, 20}, {70, -50}, {90, -50}, {60, 40}, {-60, 40}}
	bowl_back := []engine.Vec2{{-60, 40}, {60, 40}, {90, -50}, {70, -50}, {45, 20}, {-45, 20}, {-70, -50}, {-90, -50}}
	straight := []engine.Vec2{{0, 0}, {50, 0}, {100, 0}, {100, 100}, {0, 100}, {0, 50}}
	comb := []engine.Vec2{{0, 0}, {10, 30}, {20, 0}, {30, 30}, {40, 0}, {50, 30}, {60, 0}, {60, 50}, {0, 50}}
	for p in ([][]engine.Vec2{bowl, bowl_back, straight, comb}) {
		tris, ok := engine.triangulate(p)
		testing.expect(t, ok)
		sum: f32
		for tri in tris { tri := tri; sum += area_of(tri[:]) }
		testing.expectf(t, abs(sum - area_of(p)) < 0.01, "area %v, triangles %v", area_of(p), sum)
	}
}

@(test)
bad_outlines_are_reported :: proc(t: ^testing.T) {
	bow := []engine.Vec2{{0, 0}, {100, 100}, {100, 0}, {0, 100}}
	flat := []engine.Vec2{{0, 0}, {50, 0}, {100, 0}}
	_, ok1 := engine.triangulate(bow)
	_, ok2 := engine.triangulate(flat)
	testing.expect(t, !ok1 && !ok2)
}

@(test)
convex_check_rejects_dents_and_stars :: proc(t: ^testing.T) {
	box := []engine.Vec2{{0, 0}, {10, 0}, {10, 10}, {0, 10}}
	dent := []engine.Vec2{{0, 0}, {10, 0}, {5, 3}, {0, 10}}
	star: [5]engine.Vec2
	for &p, i in star { a := f32(i * 2) / 5 * 2 * math.PI; p = {math.cos(a), math.sin(a)} * 50 }
	testing.expect(t, engine.polygon_is_convex(box))
	testing.expect(t, !engine.polygon_is_convex(dent))
	testing.expect(t, !engine.polygon_is_convex(star[:]))
}

@(test)
project_reads_layer_names :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	p := engine.parse_project("layer.1 = \"ground\"\nlayer.32 = far\nlayer.0 = no\nlayer.33 = no\nlayer.x = no\n")
	testing.expect_value(t, p.layer_names[0], "ground")
	testing.expect_value(t, p.layer_names[31], "far")
	named := 0
	for n in p.layer_names { if n != "" { named += 1 } }
	testing.expect_value(t, named, 2)
}
