package engine

import "core:fmt"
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

// "#rrggbb", or "#rrggbbaa" when it is not whole.
color_to_hex :: proc(c: Color) -> string {
	b :: proc(f: f32) -> int { return int(clamp(f, 0, 1) * 255 + 0.5) }
	if c.a >= 1 { return fmt.tprintf("#%02x%02x%02x", b(c.r), b(c.g), b(c.b)) }
	return fmt.tprintf("#%02x%02x%02x%02x", b(c.r), b(c.g), b(c.b), b(c.a))
}

linalg_inverse :: proc(m: Mat4) -> Mat4 {
	// of a matrix that moves, turns and scales: M = [A t; 0 1]  ->  [A^-1  -A^-1 t]
	a := [3][3]f32{{m[0, 0], m[0, 1], m[0, 2]}, {m[1, 0], m[1, 1], m[1, 2]}, {m[2, 0], m[2, 1], m[2, 2]}}
	det := a[0][0] * (a[1][1] * a[2][2] - a[1][2] * a[2][1]) - a[0][1] * (a[1][0] * a[2][2] - a[1][2] * a[2][0]) + a[0][2] * (a[1][0] * a[2][1] - a[1][1] * a[2][0])
	if abs(det) < 1e-12 { return Mat4(1) }
	id := 1 / det
	r: Mat4
	r[0, 0] = (a[1][1] * a[2][2] - a[1][2] * a[2][1]) * id
	r[0, 1] = (a[0][2] * a[2][1] - a[0][1] * a[2][2]) * id
	r[0, 2] = (a[0][1] * a[1][2] - a[0][2] * a[1][1]) * id
	r[1, 0] = (a[1][2] * a[2][0] - a[1][0] * a[2][2]) * id
	r[1, 1] = (a[0][0] * a[2][2] - a[0][2] * a[2][0]) * id
	r[1, 2] = (a[0][2] * a[1][0] - a[0][0] * a[1][2]) * id
	r[2, 0] = (a[1][0] * a[2][1] - a[1][1] * a[2][0]) * id
	r[2, 1] = (a[0][1] * a[2][0] - a[0][0] * a[2][1]) * id
	r[2, 2] = (a[0][0] * a[1][1] - a[0][1] * a[1][0]) * id
	for i in 0 ..< 3 { r[i, 3] = -(r[i, 0] * m[0, 3] + r[i, 1] * m[1, 3] + r[i, 2] * m[2, 3]) }
	r[3, 3] = 1
	return r
}
