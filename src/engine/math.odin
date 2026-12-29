package engine

import "core:fmt"
import "core:math"

Vec2  :: [2]f32
Color :: [4]f32 // r,g,b,a in 0..1
Quat  :: [4]f32 // x, y, z, w: a turn in 3D
QUAT_IDENTITY :: Quat{0, 0, 0, 1}

// 2D affine transform (Godot's Transform2D layout: x/y basis columns + origin).
Transform2D :: struct {
	x, y, o: Vec2,
}

TRANSFORM_IDENTITY :: Transform2D{x = {1, 0}, y = {0, 1}, o = {0, 0}}

transform_from :: proc(pos: Vec2, rot: f32, scale: Vec2) -> Transform2D {
	if rot == 0 { return {x = {scale.x, 0}, y = {0, scale.y}, o = pos} } // most nodes
	c, s := math.cos(rot), math.sin(rot)
	if abs(c) < 1e-5 { c = 0 } else if abs(s) < 1e-5 { s = 0 } // a quarter of a turn is as straight as none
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
	ax, ay, bx, by, ox, oy := f64(t.x.x), f64(t.x.y), f64(t.y.x), f64(t.y.y), f64(t.o.x), f64(t.o.y) // what is very large, or very small, fits when it is multiplied
	det := ax * by - bx * ay
	if det == 0 { return TRANSFORM_IDENTITY }
	return Transform2D{
		x = {f32(by / det), f32(-ay / det)},
		y = {f32(-bx / det), f32(ax / det)},
		o = {f32((bx * oy - by * ox) / det), f32((ay * ox - ax * oy) / det)},
	}
}

// "#rrggbb", or "#rrggbbaa" when it is not whole.
color_to_hex :: proc(c: Color) -> string {
	b :: proc(f: f32) -> int { return int(clamp(f, 0, 1) * 255 + 0.5) }
	if c.a >= 1 { return fmt.tprintf("#%02x%02x%02x", b(c.r), b(c.g), b(c.b)) }
	return fmt.tprintf("#%02x%02x%02x%02x", b(c.r), b(c.g), b(c.b), b(c.a))
}

// How much bigger something is after it: < 0 when it is also mirrored.
mat_volume :: proc(m: Mat4) -> f32 { return vdot(mat_col(m, 0), vcross(mat_col(m, 1), mat_col(m, 2))) }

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

// A place, or only a direction, taken through a matrix that moves, turns and scales.
mat_point :: proc(m: Mat4, p: Vec3) -> Vec3 { return mat_dir(m, p) + mat_col(m, 3) }
mat_dir :: proc(m: Mat4, v: Vec3) -> Vec3 { return mat_col(m, 0) * v.x + mat_col(m, 1) * v.y + mat_col(m, 2) * v.z }

// Turn of three axes (perpendicular, of length 1, right-handed) -> quaternion.
quat_from_basis :: proc(x, y, z: Vec3) -> Quat {
	q: Quat
	if t := x.x + y.y + z.z; t > 0 {
		s := math.sqrt(t + 1) * 2
		q = {(y.z - z.y) / s, (z.x - x.z) / s, (x.y - y.x) / s, 0.25 * s}
	} else if x.x > y.y && x.x > z.z {
		s := math.sqrt(1 + x.x - y.y - z.z) * 2
		q = {0.25 * s, (y.x + x.y) / s, (z.x + x.z) / s, (y.z - z.y) / s}
	} else if y.y > z.z {
		s := math.sqrt(1 + y.y - x.x - z.z) * 2
		q = {(y.x + x.y) / s, 0.25 * s, (z.y + y.z) / s, (z.x - x.z) / s}
	} else {
		s := math.sqrt(1 + z.z - x.x - y.y) * 2
		q = {(z.x + x.z) / s, (z.y + y.z) / s, 0.25 * s, (x.y - y.x) / s}
	}
	l := math.sqrt(q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w)
	return l > 0 ? q / l : QUAT_IDENTITY
}

quat_to_basis :: proc(q: Quat) -> (x, y, z: Vec3) {
	xx, yy, zz := q.x * q.x, q.y * q.y, q.z * q.z
	xy, xz, yz := q.x * q.y, q.x * q.z, q.y * q.z
	wx, wy, wz := q.w * q.x, q.w * q.y, q.w * q.z
	return {1 - 2 * (yy + zz), 2 * (xy + wz), 2 * (xz - wy)}, {2 * (xy - wz), 1 - 2 * (xx + zz), 2 * (yz + wx)}, {2 * (xz + wy), 2 * (yz - wx), 1 - 2 * (xx + yy)}
}

quat_turn :: proc(q: Quat, v: Vec3) -> Vec3 {
	t := vcross(q.xyz, v) * 2
	return v + t * q.w + vcross(q.xyz, t)
}

// How much one is turned from the other, in radians.
quat_apart :: proc(a, b: Quat) -> f32 { return 2 * math.acos(min(abs(a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w), 1)) }

quat_back :: proc(q: Quat) -> Quat { return {-q.x, -q.y, -q.z, q.w} }

// First b, then a.
quat_mul :: proc(a, b: Quat) -> Quat {
	v := b.xyz * a.w + a.xyz * b.w + vcross(a.xyz, b.xyz)
	return {v.x, v.y, v.z, a.w * b.w - vdot(a.xyz, b.xyz)}
}

// What a script writes can be any number. The physics libraries lose their way with the ones whose squares do not fit: what goes to them
// is `most` at the most in each direction.
sane :: proc{sane_number, sane_vector}
sane_number :: proc(v, most: f32) -> f32 { return v == v ? clamp(v, -most, most) : 0 }
sane_vector :: proc(v: [$N]f32, most: f32) -> (out: [N]f32) {
	for x, i in v { out[i] = sane_number(x, most) }
	return
}

// What they give back can be wild too: a tiny body tied to a heavy one may shake harder and harder, until its numbers mean nothing.
tame :: proc(v: [$N]f32, most: f32) -> bool {
	for x in v { if !(abs(x) <= most) { return false } }
	return true
}

went_wild :: proc(n: ^Node) {
	warn("'%s' went out of control, so it is back where it was, and still. It happens when bodies tied by joints are of very different sizes or weights, or one is inside the other", n.name)
}
