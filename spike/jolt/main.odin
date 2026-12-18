// Spike: calling Jolt Physics (through the JoltC C wrapper, MIT) from Odin.
// Goal: prove that a sphere dropped on a floor falls, bounces/rests, and that the build is practical.
package jolt_spike

import "base:runtime"
import "core:fmt"

@(private)
Context :: runtime.Context // keeps the import used on every target

when ODIN_OS == .Windows {
	foreign import joltc "lib/joltc.lib"
} else {
	foreign import joltc { "lib/android/libjoltc.a", "lib/android/libJolt.a", "system:c++_static", "system:c++abi", "system:unwind" }
}

Vec3 :: struct { x, y, z: f32 }
Quat :: struct { x, y, z, w: f32 }
Body_ID :: u32
Object_Layer :: u32
Broad_Phase_Layer :: u8

Motion_Type :: enum i32 { Static = 0, Kinematic = 1, Dynamic = 2 }
Activation :: enum i32 { Activate = 0, Dont_Activate = 1 }

Job_System_Thread_Pool_Config :: struct { max_jobs, max_barriers: u32, num_threads: i32 }

Physics_System_Settings :: struct {
	max_bodies, num_body_mutexes, max_body_pairs, max_contact_constraints, _padding: u32,
	broad_phase_layer_interface: rawptr,
	object_layer_pair_filter:    rawptr,
	object_vs_broad_phase_layer_filter: rawptr,
}

DEFAULT_CONVEX_RADIUS :: 0.05

@(default_calling_convention = "c", link_prefix = "JPH_")
foreign joltc {
	RegisterDefaultAllocator :: proc() ---
	CreateFactory :: proc() ---
	DestroyFactory :: proc() ---
	RegisterTypes :: proc() ---
	TempAllocator_CreateDefault :: proc() -> rawptr ---
	JobSystemThreadPool_Create :: proc(config: ^Job_System_Thread_Pool_Config) -> rawptr ---
	ObjectLayerPairFilterTable_Create :: proc(n: u32) -> rawptr ---
	ObjectLayerPairFilterTable_EnableCollision :: proc(f: rawptr, a, b: Object_Layer) ---
	BroadPhaseLayerInterfaceTable_Create :: proc(n_obj, n_bp: u32) -> rawptr ---
	BroadPhaseLayerInterfaceTable_MapObjectToBroadPhaseLayer :: proc(i: rawptr, l: Object_Layer, bp: Broad_Phase_Layer) ---
	ObjectVsBroadPhaseLayerFilterTable_Create :: proc(bp: rawptr, n_bp: u32, pair: rawptr, n_obj: u32) -> rawptr ---
	PhysicsSystem_Create :: proc(s: ^Physics_System_Settings) -> rawptr ---
	PhysicsSystem_Destroy :: proc(s: rawptr) ---
	PhysicsSystem_GetBodyInterface :: proc(s: rawptr) -> rawptr ---
	PhysicsSystem_Update :: proc(s: rawptr, dt: f32, steps: i32, temp, jobs: rawptr) -> i32 ---
	PhysicsSystem_SetGravity :: proc(s: rawptr, g: ^Vec3) ---
	BoxShape_Create :: proc(half: ^Vec3, convex_radius: f32) -> rawptr ---
	SphereShape_Create :: proc(radius: f32) -> rawptr ---
	BodyCreationSettings_Create3 :: proc(shape: rawptr, pos: ^Vec3, rot: ^Quat, motion: Motion_Type, layer: Object_Layer) -> rawptr ---
	BodyCreationSettings_Destroy :: proc(s: rawptr) ---
	BodyInterface_CreateAndAddBody :: proc(bi: rawptr, s: rawptr, act: Activation) -> Body_ID ---
	BodyInterface_SetRestitution :: proc(bi: rawptr, id: Body_ID, r: f32) ---
	BodyInterface_SetLinearVelocity :: proc(bi: rawptr, id: Body_ID, v: ^Vec3) ---
	BodyInterface_GetCenterOfMassPosition :: proc(bi: rawptr, id: Body_ID, p: ^Vec3) ---
	BodyInterface_GetLinearVelocity :: proc(bi: rawptr, id: Body_ID, v: ^Vec3) ---
	BodyInterface_IsActive :: proc(bi: rawptr, id: Body_ID) -> bool ---
}

NON_MOVING :: 0
MOVING :: 1

spike_main :: proc() {
	RegisterDefaultAllocator()
	CreateFactory()
	RegisterTypes()
	temp := TempAllocator_CreateDefault()
	jobs := JobSystemThreadPool_Create(nil)

	pair := ObjectLayerPairFilterTable_Create(2)
	ObjectLayerPairFilterTable_EnableCollision(pair, NON_MOVING, MOVING)
	ObjectLayerPairFilterTable_EnableCollision(pair, MOVING, NON_MOVING)
	bpi := BroadPhaseLayerInterfaceTable_Create(2, 2)
	BroadPhaseLayerInterfaceTable_MapObjectToBroadPhaseLayer(bpi, NON_MOVING, 0)
	BroadPhaseLayerInterfaceTable_MapObjectToBroadPhaseLayer(bpi, MOVING, 1)
	ovb := ObjectVsBroadPhaseLayerFilterTable_Create(bpi, 2, pair, 2)

	settings := Physics_System_Settings{
		max_bodies = 1024, max_body_pairs = 1024, max_contact_constraints = 1024,
		broad_phase_layer_interface = bpi, object_layer_pair_filter = pair, object_vs_broad_phase_layer_filter = ovb,
	}
	sys := PhysicsSystem_Create(&settings)
	bi := PhysicsSystem_GetBodyInterface(sys)

	half := Vec3{50, 1, 50}
	floor_shape := BoxShape_Create(&half, DEFAULT_CONVEX_RADIUS)
	fpos := Vec3{0, -1, 0}
	fs := BodyCreationSettings_Create3(floor_shape, &fpos, nil, .Static, NON_MOVING)
	BodyInterface_CreateAndAddBody(bi, fs, .Dont_Activate)
	BodyCreationSettings_Destroy(fs)

	ball_shape := SphereShape_Create(0.5)
	bpos := Vec3{0, 5, 0}
	bs := BodyCreationSettings_Create3(ball_shape, &bpos, nil, .Dynamic, MOVING)
	ball := BodyInterface_CreateAndAddBody(bi, bs, .Activate)
	BodyCreationSettings_Destroy(bs)
	BodyInterface_SetRestitution(bi, ball, 0.5)

	min_y: f32 = 1e9
	first_contact_step := -1
	prev_vy: f32 = 0
	steps := 0
	for steps < 600 {
		PhysicsSystem_Update(sys, 1.0 / 60.0, 1, temp, jobs)
		steps += 1
		p, v: Vec3
		BodyInterface_GetCenterOfMassPosition(bi, ball, &p)
		BodyInterface_GetLinearVelocity(bi, ball, &v)
		if first_contact_step < 0 && prev_vy < -1 && v.y > prev_vy + 0.5 { first_contact_step = steps }
		prev_vy = v.y
		min_y = min(min_y, p.y)
		if steps % 60 == 0 || !BodyInterface_IsActive(bi, ball) {
			fmt.printfln("t=%.2fs y=%.3f vy=%.3f active=%v", f32(steps) / 60, p.y, v.y, BodyInterface_IsActive(bi, ball))
		}
		if !BodyInterface_IsActive(bi, ball) { break }
	}
	p: Vec3
	BodyInterface_GetCenterOfMassPosition(bi, ball, &p)
	fmt.printfln("first impact at step %d, final y=%.3f (sphere radius 0.5, floor top y=0 -> expect ~0.5)", first_contact_step, p.y)
	ok := first_contact_step > 0 && abs(p.y - 0.5) < 0.05
	fmt.println(ok ? "PASS jolt sphere fell, bounced and settled on the floor" : "FAIL")

	PhysicsSystem_Destroy(sys)
	DestroyFactory()
}

when ODIN_OS == .Windows {
	main :: proc() { spike_main() }
} else {
	// Android: exported so a JNI/SDL entry point (or the engine runtime) can call it.
	@(export)
	nuvia_jolt_spike :: proc "c" () {
		context = runtime.default_context()
		spike_main()
	}
}
