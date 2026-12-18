package engine

import "core:math"

Vec2  :: [2]f32
Color :: [4]f32 // r,g,b,a in 0..1

// 2D affine transform (Godot's Transform2D layout: x/y basis columns + origin).
Transform2D :: struct {
	x, y, o: Vec2,
}

TRANSFORM_IDENTITY :: Transform2D{x = {1, 0}, y = {0, 1}, o = {0, 0}}

transform_from :: proc(pos: Vec2, rot: f32, scale: Vec2) -> Transform2D {
	c, s := math.cos(rot), math.sin(rot)
	return Transform2D{x = {c * scale.x, s * scale.x}, y = {-s * scale.y, c * scale.y}, o = pos}
}

// parent * child
transform_mul :: proc(a, b: Transform2D) -> Transform2D {
	return Transform2D{
		x = transform_xform_basis(a, b.x),
		y = transform_xform_basis(a, b.y),
		o = transform_xform(a, b.o),
	}
}
transform_xform_basis :: proc(t: Transform2D, v: Vec2) -> Vec2 {
	return {t.x.x * v.x + t.y.x * v.y, t.x.y * v.x + t.y.y * v.y}
}
transform_xform :: proc(t: Transform2D, v: Vec2) -> Vec2 {
	return transform_xform_basis(t, v) + t.o
}

color_from_value_floats :: proc(r, g, b: f32, a: f32 = 1) -> Color { return {r, g, b, a} }

// "#rrggbb" or "#rrggbbaa"
color_from_hex :: proc(s: string) -> (c: Color, ok: bool) {
	h := s
	if len(h) > 0 && h[0] == '#' { h = h[1:] }
	if len(h) != 6 && len(h) != 8 { return {}, false }
	hex :: proc(ch: u8) -> (int, bool) {
		switch {
		case ch >= '0' && ch <= '9': return int(ch - '0'), true
		case ch >= 'a' && ch <= 'f': return int(ch - 'a') + 10, true
		case ch >= 'A' && ch <= 'F': return int(ch - 'A') + 10, true
		}
		return 0, false
	}
	vals: [4]f32 = {0, 0, 0, 1}
	for i in 0 ..< len(h) / 2 {
		hi, ok1 := hex(h[i * 2])
		lo, ok2 := hex(h[i * 2 + 1])
		if !ok1 || !ok2 { return {}, false }
		vals[i] = f32(hi * 16 + lo) / 255
	}
	return vals, true
}

transform_inverse :: proc(t: Transform2D) -> Transform2D {
	det := t.x.x * t.y.y - t.y.x * t.x.y
	if det == 0 { return TRANSFORM_IDENTITY }
	inv := 1 / det
	xx, xy := t.y.y * inv, -t.x.y * inv
	yx, yy := -t.y.x * inv, t.x.x * inv
	return Transform2D{x = {xx, xy}, y = {yx, yy}, o = {-(xx * t.o.x + yx * t.o.y), -(xy * t.o.x + yy * t.o.y)}}
}
