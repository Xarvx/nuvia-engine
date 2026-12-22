package engine

// Thin Odin bindings for the parts of Jolt Physics (through the JoltC C wrapper, MIT) that Nuvia uses.
// Only compiled in when the build defines NUVIA_JOLT=true (build scripts do it when third_party/jolt/<platform>/ has the
// libraries). Without it Physics3D reports "not available in this build" and 3D bodies simply stay where they are.

JOLT :: #config(NUVIA_JOLT, false)

when JOLT {
	when ODIN_OS == .Windows {
		foreign import joltc { "../../third_party/jolt/windows/joltc.lib", "../../third_party/jolt/windows/Jolt.lib" }
	} else when ODIN_OS == .Linux && ODIN_ARCH == .arm64 {
		foreign import joltc { "../../third_party/jolt/android/libjoltc.a", "../../third_party/jolt/android/libJolt.a", "system:c++_static", "system:c++abi", "system:unwind" }
	} else when ODIN_OS == .Linux {
		foreign import joltc { "../../third_party/jolt/linux/libjoltc.a", "../../third_party/jolt/linux/libJolt.a", "system:stdc++" }
	} else {
		foreign import joltc { "../../third_party/jolt/macos/libjoltc.a", "../../third_party/jolt/macos/libJolt.a", "system:c++" }
	}

	JVec3 :: struct { x, y, z: f32 }
	JQuat :: struct { x, y, z, w: f32 }
	JPlane :: struct { normal: JVec3, distance: f32 }
	Body_ID :: u32

	Motion_Type :: enum i32 { Static = 0, Kinematic = 1, Dynamic = 2 }
	Activation :: enum i32 { Activate = 0, Dont_Activate = 1 }
	Override_Mass :: enum i32 { Calculate_Mass_And_Inertia, Calculate_Inertia, Mass_And_Inertia_Provided }

	Job_System_Config :: struct { max_jobs, max_barriers: u32, num_threads: i32 }

	Physics_System_Settings :: struct {
		max_bodies, num_body_mutexes, max_body_pairs, max_contact_constraints, _padding: u32,
		broad_phase_layer_interface: rawptr,
		object_layer_pair_filter:    rawptr,
		object_vs_broad_phase_layer_filter: rawptr,
	}

	Contact_Procs :: struct { validate, added, persisted, removed: rawptr }
	Sub_Shape_Pair :: struct { body1: Body_ID, sub1: u32, body2: Body_ID, sub2: u32 }

	Indexed_Triangle :: struct { i: [3]u32, material, user: u32 }
	Mass_Properties :: struct { mass: f32, inertia: [16]f32 }

	Validate_Accept_All :: i32(0)
	Validate_Reject_All :: i32(3)
	Body_Filter_Procs :: struct { should_collide, should_collide_locked: rawptr }

	Character_Contact :: struct {
		hash: u64,
		body: Body_ID,
		character, sub_shape: u32,
		position, linear_velocity, contact_normal, surface_normal: JVec3, // normals point from the surface to the character
		distance, fraction: f32,
		motion: Motion_Type,
		is_sensor: bool,
		character_ptr: rawptr,
		user_data: u64,
		material: rawptr,
		had_collision, was_discarded, can_push_character, is_back_facing: bool,
	}

	Body_Lock :: struct { iface, mutex, body: rawptr }

	// Constraints (joint3d.odin)
	Motor_State :: enum i32 { Off = 0, Velocity = 1, Position = 2 }
	SPACE_WORLD :: i32(1)
	Spring_Settings :: struct { mode: i32, frequency, damping: f32 } // mode 0 = frequency + damping
	Motor_Settings :: struct { spring: Spring_Settings, min_force, max_force, min_torque, max_torque: f32 }
	Constraint_Settings :: struct {
		enabled: bool,
		priority, velocity_steps, position_steps: u32,
		draw_size: f32,
		user_data: u64,
	}
	Point_Settings :: struct { using base: Constraint_Settings, space: i32, point1, point2: JVec3 }
	Distance_Settings :: struct {
		using base: Constraint_Settings,
		space: i32,
		point1, point2: JVec3,
		min_distance, max_distance: f32,
		spring: Spring_Settings,
	}
	Fixed_Settings :: struct {
		using base: Constraint_Settings,
		space: i32,
		auto_detect: bool,
		point1, axis_x1, axis_y1, point2, axis_x2, axis_y2: JVec3,
	}
	Hinge_Settings :: struct {
		using base: Constraint_Settings,
		space: i32,
		point1, axis1, normal1, point2, axis2, normal2: JVec3,
		limit_min, limit_max: f32,
		limit_spring: Spring_Settings,
		max_friction: f32,
		motor: Motor_Settings,
	}
	Slider_Settings :: struct {
		using base: Constraint_Settings,
		space: i32,
		auto_detect: bool,
		point1, axis1, normal1, point2, axis2, normal2: JVec3,
		limit_min, limit_max: f32,
		limit_spring: Spring_Settings,
		max_friction: f32,
		motor: Motor_Settings,
	}

	Ray_Hit :: struct { body: Body_ID, fraction: f32, sub_shape: u32 }

	Extended_Update_Settings :: struct {
		stick_to_floor_step_down: JVec3,
		walk_stairs_step_up: JVec3,
		walk_stairs_min_step_forward: f32,
		walk_stairs_step_forward_test: f32,
		walk_stairs_cos_angle_forward_contact: f32,
		walk_stairs_step_down_extra: JVec3,
	}

	Character_Base_Settings :: struct {
		up: JVec3,
		supporting_volume: JPlane,
		max_slope_angle: f32,
		enhanced_internal_edge_removal: bool,
		shape: rawptr,
	}

	Character_Virtual_Settings :: struct {
		base: Character_Base_Settings,
		id: u32,
		mass, max_strength: f32,
		shape_offset: JVec3,
		back_face_mode: i32,
		predictive_contact_distance: f32,
		max_collision_iterations, max_constraint_iterations: u32,
		min_time_remaining, collision_tolerance, character_padding: f32,
		max_num_hits: u32,
		hit_reduction_cos_max_angle, penetration_recovery_speed: f32,
		inner_body_shape: rawptr,
		inner_body_id_override: u32,
		inner_body_layer: u32,
	}

	@(default_calling_convention = "c", link_prefix = "JPH_")
	foreign joltc {
		RegisterDefaultAllocator :: proc() ---
		CreateFactory :: proc() ---
		DestroyFactory :: proc() ---
		RegisterTypes :: proc() ---
		TempAllocator_CreateDefault :: proc() -> rawptr ---
		JobSystemThreadPool_Create :: proc(config: ^Job_System_Config) -> rawptr ---
		ObjectLayerPairFilterTable_Create :: proc(n: u32) -> rawptr ---
		ObjectLayerPairFilterTable_EnableCollision :: proc(f: rawptr, a, b: u32) ---
		BroadPhaseLayerInterfaceTable_Create :: proc(n_obj, n_bp: u32) -> rawptr ---
		BroadPhaseLayerInterfaceTable_MapObjectToBroadPhaseLayer :: proc(i: rawptr, l: u32, bp: u8) ---
		ObjectVsBroadPhaseLayerFilterTable_Create :: proc(bp: rawptr, n_bp: u32, pair: rawptr, n_obj: u32) -> rawptr ---
		PhysicsSystem_Create :: proc(s: ^Physics_System_Settings) -> rawptr ---
		PhysicsSystem_Destroy :: proc(s: rawptr) ---
		PhysicsSystem_GetBodyInterface :: proc(s: rawptr) -> rawptr ---
		PhysicsSystem_GetNarrowPhaseQuery :: proc(s: rawptr) -> rawptr ---
		PhysicsSystem_Update :: proc(s: rawptr, dt: f32, steps: i32, temp, jobs: rawptr) -> i32 ---
		PhysicsSystem_SetGravity :: proc(s: rawptr, g: ^JVec3) ---
		PhysicsSystem_GetGravity :: proc(s: rawptr, g: ^JVec3) ---
		BoxShape_Create :: proc(half: ^JVec3, convex_radius: f32) -> rawptr ---
		SphereShape_Create :: proc(radius: f32) -> rawptr ---
		CapsuleShape_Create :: proc(half_height, radius: f32) -> rawptr ---
		CylinderShape_Create :: proc(half_height, radius: f32) -> rawptr ---
		RotatedTranslatedShape_Create :: proc(pos: ^JVec3, rot: ^JQuat, shape: rawptr) -> rawptr ---
		ConvexHullShapeSettings_Create :: proc(points: [^]JVec3, count: u32, radius: f32) -> rawptr ---
		ConvexHullShapeSettings_CreateShape :: proc(s: rawptr) -> rawptr ---
		MeshShapeSettings_Create2 :: proc(verts: [^]JVec3, vert_count: u32, tris: [^]Indexed_Triangle, tri_count: u32) -> rawptr ---
		MeshShapeSettings_Sanitize :: proc(s: rawptr) ---
		MeshShapeSettings_CreateShape :: proc(s: rawptr) -> rawptr ---
		ShapeSettings_Destroy :: proc(s: rawptr) ---
		Shape_Destroy :: proc(shape: rawptr) ---
		BodyCreationSettings_Create3 :: proc(shape: rawptr, pos: ^JVec3, rot: ^JQuat, motion: Motion_Type, layer: u32) -> rawptr ---
		BodyCreationSettings_Destroy :: proc(s: rawptr) ---
		BodyCreationSettings_SetFriction :: proc(s: rawptr, v: f32) ---
		BodyCreationSettings_SetRestitution :: proc(s: rawptr, v: f32) ---
		BodyCreationSettings_SetLinearDamping :: proc(s: rawptr, v: f32) ---
		BodyCreationSettings_SetAngularDamping :: proc(s: rawptr, v: f32) ---
		BodyCreationSettings_SetGravityFactor :: proc(s: rawptr, v: f32) ---
		BodyCreationSettings_SetOverrideMassProperties :: proc(s: rawptr, v: Override_Mass) ---
		BodyCreationSettings_SetMassPropertiesOverride :: proc(s: rawptr, mp: ^Mass_Properties) ---
		BodyCreationSettings_SetUserData :: proc(s: rawptr, v: u64) ---
		Body_GetID :: proc(body: rawptr) -> Body_ID ---
		ContactListener_SetProcs :: proc(procs: ^Contact_Procs) ---
		ContactListener_Create :: proc(user: rawptr) -> rawptr ---
		PhysicsSystem_SetContactListener :: proc(s: rawptr, l: rawptr) ---
		BodyInterface_CreateAndAddBody :: proc(bi: rawptr, s: rawptr, act: Activation) -> Body_ID ---
		BodyInterface_RemoveAndDestroyBody :: proc(bi: rawptr, id: Body_ID) ---
		BodyInterface_SetPositionAndRotation :: proc(bi: rawptr, id: Body_ID, p: ^JVec3, r: ^JQuat, act: Activation) ---
		BodyInterface_GetPositionAndRotation :: proc(bi: rawptr, id: Body_ID, p: ^JVec3, r: ^JQuat) ---
		BodyInterface_MoveKinematic :: proc(bi: rawptr, id: Body_ID, p: ^JVec3, r: ^JQuat, dt: f32) ---
		BodyInterface_SetLinearVelocity :: proc(bi: rawptr, id: Body_ID, v: ^JVec3) ---
		BodyInterface_GetLinearVelocity :: proc(bi: rawptr, id: Body_ID, v: ^JVec3) ---
		BodyInterface_SetAngularVelocity :: proc(bi: rawptr, id: Body_ID, v: ^JVec3) ---
		BodyInterface_AddImpulse :: proc(bi: rawptr, id: Body_ID, v: ^JVec3) ---
		BodyInterface_AddForce :: proc(bi: rawptr, id: Body_ID, v: ^JVec3) ---
		BodyInterface_AddTorque :: proc(bi: rawptr, id: Body_ID, v: ^JVec3) ---
		BodyInterface_ActivateBody :: proc(bi: rawptr, id: Body_ID) ---
		BodyInterface_IsActive :: proc(bi: rawptr, id: Body_ID) -> bool ---
		BodyInterface_SetGravityFactor :: proc(bi: rawptr, id: Body_ID, v: f32) ---
		NarrowPhaseQuery_CastRay :: proc(q: rawptr, origin: ^JVec3, dir: ^JVec3, hit: ^Ray_Hit, bp_filter, obj_filter, body_filter: rawptr) -> bool ---
		CharacterVirtualSettings_Init :: proc(s: ^Character_Virtual_Settings) ---
		CharacterVirtual_Create :: proc(s: ^Character_Virtual_Settings, pos: ^JVec3, rot: ^JQuat, user: u64, sys: rawptr) -> rawptr ---
		CharacterBase_Destroy :: proc(c: rawptr) ---
		CharacterVirtual_GetPosition :: proc(c: rawptr, p: ^JVec3) ---
		CharacterVirtual_SetPosition :: proc(c: rawptr, p: ^JVec3) ---
		CharacterVirtual_SetLinearVelocity :: proc(c: rawptr, v: ^JVec3) ---
		CharacterVirtual_GetLinearVelocity :: proc(c: rawptr, v: ^JVec3) ---
		CharacterVirtual_ExtendedUpdate :: proc(c: rawptr, dt: f32, s: ^Extended_Update_Settings, layer: u32, sys: rawptr, body_filter, shape_filter, temp: rawptr) ---
		CharacterBase_GetGroundState :: proc(c: rawptr) -> i32 ---
		CharacterVirtual_GetNumActiveContacts :: proc(c: rawptr) -> u32 ---
		CharacterVirtual_GetActiveContact :: proc(c: rawptr, i: u32, out: ^Character_Contact) ---
		BodyFilter_SetProcs :: proc(procs: ^Body_Filter_Procs) ---
		BodyFilter_Create :: proc(user: rawptr) -> rawptr ---
		BodyFilter_Destroy :: proc(f: rawptr) ---
		BodyCreationSettings_SetAllowedDOFs :: proc(s: rawptr, v: i32) ---
		BodyInterface_GetAngularVelocity :: proc(bi: rawptr, id: Body_ID, v: ^JVec3) ---
		BodyInterface_InvalidateContactCache :: proc(bi: rawptr, id: Body_ID) ---
		PhysicsSystem_GetBodyLockInterfaceNoLock :: proc(s: rawptr) -> rawptr ---
		BodyLockInterface_LockWrite :: proc(l: rawptr, id: Body_ID, out: ^Body_Lock) ---
		BodyLockInterface_UnlockWrite :: proc(l: rawptr, lock: ^Body_Lock) ---
		Body_GetWorldSpaceSurfaceNormal :: proc(body: rawptr, sub: u32, pos: ^JVec3, out: ^JVec3) ---
		Body_GetFixedToWorldBody :: proc() -> rawptr ---
		Body_GetMotionProperties :: proc(body: rawptr) -> rawptr ---
		MotionProperties_SetAngularDamping :: proc(m: rawptr, v: f32) ---
		PhysicsSystem_AddConstraint :: proc(s: rawptr, c: rawptr) ---
		PhysicsSystem_RemoveConstraint :: proc(s: rawptr, c: rawptr) ---
		Constraint_Destroy :: proc(c: rawptr) ---
		PointConstraintSettings_Init :: proc(s: ^Point_Settings) ---
		PointConstraint_Create :: proc(s: ^Point_Settings, b1, b2: rawptr) -> rawptr ---
		PointConstraint_GetTotalLambdaPosition :: proc(c: rawptr, out: ^JVec3) ---
		DistanceConstraintSettings_Init :: proc(s: ^Distance_Settings) ---
		DistanceConstraint_Create :: proc(s: ^Distance_Settings, b1, b2: rawptr) -> rawptr ---
		DistanceConstraint_GetTotalLambdaPosition :: proc(c: rawptr) -> f32 ---
		FixedConstraintSettings_Init :: proc(s: ^Fixed_Settings) ---
		FixedConstraint_Create :: proc(s: ^Fixed_Settings, b1, b2: rawptr) -> rawptr ---
		FixedConstraint_GetTotalLambdaPosition :: proc(c: rawptr, out: ^JVec3) ---
		HingeConstraintSettings_Init :: proc(s: ^Hinge_Settings) ---
		HingeConstraint_Create :: proc(s: ^Hinge_Settings, b1, b2: rawptr) -> rawptr ---
		HingeConstraint_GetCurrentAngle :: proc(c: rawptr) -> f32 ---
		HingeConstraint_SetMotorState :: proc(c: rawptr, s: Motor_State) ---
		HingeConstraint_SetTargetAngularVelocity :: proc(c: rawptr, v: f32) ---
		HingeConstraint_SetTargetAngle :: proc(c: rawptr, v: f32) ---
		HingeConstraint_GetTotalLambdaPosition :: proc(c: rawptr, out: ^JVec3) ---
		SliderConstraintSettings_Init :: proc(s: ^Slider_Settings) ---
		SliderConstraint_Create :: proc(s: ^Slider_Settings, b1, b2: rawptr) -> rawptr ---
		SliderConstraint_GetCurrentPosition :: proc(c: rawptr) -> f32 ---
		SliderConstraint_SetMotorState :: proc(c: rawptr, s: Motor_State) ---
		SliderConstraint_SetTargetVelocity :: proc(c: rawptr, v: f32) ---
		SliderConstraint_SetTargetPosition :: proc(c: rawptr, v: f32) ---
		SliderConstraint_GetTotalLambdaPosition :: proc(c: rawptr, out: ^[2]f32) ---
		SliderConstraint_GetTotalLambdaPositionLimits :: proc(c: rawptr) -> f32 ---
		SliderConstraint_GetTotalLambdaMotor :: proc(c: rawptr) -> f32 ---
	}
}
