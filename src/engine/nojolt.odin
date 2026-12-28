package engine

// Physics3D in a build without Jolt: there is none. The 3D bodies stay where they are, a game that has them is told so, and the
// zones still work.

when !JOLT {

Rec3 :: struct {}
Joint3_Rec :: struct { ends: Joint_Ends }

physics3d_prepare :: proc() {
	if len(nodes_of(.Solid_3D)) + len(nodes_of(.Joint_3D)) > 0 { warn("this Nuvia was built without 3D physics: the 3D bodies, walkers and joints do nothing (see tools/jolt/README.md)") }
}
physics3d_step :: proc(dt: f32) {}
physics3d_reset :: proc() {}
physics3d_trace :: proc() {}
physics3d_leave :: proc(n: ^Node) {}
physics3d_push :: proc(n: ^Node, v: Vec3) {}
physics3d_get_velocity :: proc(n: ^Node) -> Vec3 { return n.vel3 }
physics3d_set_velocity :: proc(n: ^Node, v: Vec3) { n.vel3 = v }
physics3d_get_spin :: proc(n: ^Node) -> Vec3 { return n.spin0 }
physics3d_set_spin :: proc(n: ^Node, v: Vec3) { n.spin0 = v }
physics3d_raycast :: proc(from, to: Vec3, mask := ALL_LAYERS) -> (pos, normal: Vec3, node: ^Node, ok: bool) { return }
physics3d_gravity :: proc() -> Vec3 { return {0, -GRAVITY_3D, 0} }
physics3d_set_gravity :: proc(v: Vec3) {}

joint3d_active :: proc(n: ^Node) -> bool { return false }
joint3d_force :: proc(n: ^Node) -> f32 { return 0 }
joint3d_angle :: proc(n: ^Node) -> f32 { return 0 }
joint3d_offset :: proc(n: ^Node) -> f32 { return 0 }
joint3d_stretch :: proc(n: ^Node) -> f32 { return 0 }

}
