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

	JPlane :: struct { normal: Vec3, distance: f32 }
	JBox :: struct { min, max: Vec3 }
	Body_ID :: u32
	NO_BODY :: max(Body_ID)

	Motion_Type :: enum i32 { Static = 0, Kinematic = 1, Dynamic = 2 }
	Activation :: enum i32 { Activate = 0, Dont_Activate = 1 }
	Override_Mass :: enum i32 { Calculate_Mass_And_Inertia, Calculate_Inertia, Mass_And_Inertia_Provided }
	Motion_Quality :: enum i32 { Discrete = 0, Linear_Cast = 1 } // Linear_Cast: what goes fast does not jump over anything
	ONLY_MOVE :: i32(0b111) // which ways a body may go: x, y, z, and around each of them
	ALL_WAYS  :: i32(0b111111)

	Job :: proc "c" (arg: rawptr)
	Job_System_Config :: struct {
		data:         rawptr,
		queue_job:    proc "c" (data: rawptr, job: Job, arg: rawptr),
		queue_jobs:   proc "c" (data: rawptr, job: Job, args: [^]rawptr, count: u32),
		at_once:      u32,
		max_barriers: u32,
	}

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
	Body_Filter_Procs :: struct { should_collide, should_collide_locked: rawptr } // the ones that are nil are not asked

	Character_Contact :: struct {
		hash: u64,
		body: Body_ID,
		character, sub_shape: u32,
		position, linear_velocity, contact_normal, surface_normal: Vec3, // normals point from the surface to the character
		distance, fraction: f32,
		motion: Motion_Type,
		is_sensor: bool,
		character_ptr: rawptr,
		user_data: u64,
		material: rawptr,
		had_collision, was_discarded, can_push_character, is_back_facing: bool,
	}

	Character_Contact_Settings :: struct { can_push_character, can_receive_impulses: bool }
	Character_Listener_Procs :: struct {
		adjust_velocity, validate, character_validate, added, persisted, removed: rawptr,
		character_added, character_persisted, character_removed, solve, character_solve: rawptr,
	}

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
	Point_Settings :: struct { using base: Constraint_Settings, space: i32, point1, point2: Vec3 }
	Distance_Settings :: struct {
		using base: Constraint_Settings,
		space: i32,
		point1, point2: Vec3,
		min_distance, max_distance: f32,
		spring: Spring_Settings,
	}
	Fixed_Settings :: struct {
		using base: Constraint_Settings,
		space: i32,
		auto_detect: bool,
		point1, axis_x1, axis_y1, point2, axis_x2, axis_y2: Vec3,
	}
	Hinge_Settings :: struct {
		using base: Constraint_Settings,
		space: i32,
		point1, axis1, normal1, point2, axis2, normal2: Vec3,
		limit_min, limit_max: f32,
		limit_spring: Spring_Settings,
		max_friction: f32,
		motor: Motor_Settings,
	}
	Slider_Settings :: struct {
		using base: Constraint_Settings,
		space: i32,
		auto_detect: bool,
		point1, axis1, normal1, point2, axis2, normal2: Vec3,
		limit_min, limit_max: f32,
		limit_spring: Spring_Settings,
		max_friction: f32,
		motor: Motor_Settings,
	}

	Ray_Hit :: struct { body: Body_ID, fraction: f32, sub_shape: u32 }
	Ray_Settings :: struct { back_triangles, back_convex: i32, convex_is_solid: bool } // back faces: 0 = through them, 1 = they stop it
	CLOSEST_HIT :: i32(2)

	Extended_Update_Settings :: struct {
		stick_to_floor_step_down: Vec3,
		walk_stairs_step_up: Vec3,
		walk_stairs_min_step_forward: f32,
		walk_stairs_step_forward_test: f32,
		walk_stairs_cos_angle_forward_contact: f32,
		walk_stairs_step_down_extra: Vec3,
	}

	Character_Base_Settings :: struct {
		up: Vec3,
		supporting_volume: JPlane,
		max_slope_angle: f32,
		enhanced_internal_edge_removal: bool,
		shape: rawptr,
	}

	Character_Virtual_Settings :: struct {
		base: Character_Base_Settings,
		id: u32,
		mass, max_strength: f32,
		shape_offset: Vec3,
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

	// `#by_ptr` = the C side takes a pointer and only reads it.
	@(default_calling_convention = "c", link_prefix = "JPH_")
	foreign joltc {
		RegisterDefaultAllocator :: proc() ---
		CreateFactory :: proc() ---
		RegisterTypes :: proc() ---
		TempAllocatorImplWithMallocFallback_Create :: proc(size: u32) -> rawptr ---
		JobSystemCallback_Create :: proc(#by_ptr config: Job_System_Config) -> rawptr ---
		ObjectLayerPairFilterTable_Create :: proc(n: u32) -> rawptr ---
		ObjectLayerPairFilterTable_EnableCollision :: proc(f: rawptr, a, b: u32) ---
		BroadPhaseLayerInterfaceTable_Create :: proc(n_obj, n_bp: u32) -> rawptr ---
		BroadPhaseLayerInterfaceTable_MapObjectToBroadPhaseLayer :: proc(i: rawptr, l: u32, bp: u8) ---
		ObjectVsBroadPhaseLayerFilterTable_Create :: proc(bp: rawptr, n_bp: u32, pair: rawptr, n_obj: u32) -> rawptr ---

		PhysicsSystem_Create :: proc(#by_ptr s: Physics_System_Settings) -> rawptr ---
		PhysicsSystem_Destroy :: proc(s: rawptr) ---
		PhysicsSystem_GetBodyInterfaceNoLock :: proc(s: rawptr) -> rawptr ---
		PhysicsSystem_GetNarrowPhaseQueryNoLock :: proc(s: rawptr) -> rawptr ---
		PhysicsSystem_GetBodyPtr :: proc(s: rawptr, id: Body_ID) -> rawptr ---
		PhysicsSystem_OptimizeBroadPhase :: proc(s: rawptr) ---
		PhysicsSystem_Update :: proc(s: rawptr, dt: f32, steps: i32, temp, jobs: rawptr) -> i32 ---
		PhysicsSystem_SetGravity :: proc(s: rawptr, #by_ptr g: Vec3) ---
		PhysicsSystem_SetContactListener :: proc(s: rawptr, l: rawptr) ---
		PhysicsSystem_WereBodiesInContact :: proc(s: rawptr, a, b: Body_ID) -> bool ---
		PhysicsSystem_ActivateBodiesInAABox :: proc(s: rawptr, #by_ptr box: JBox, layer: u32) ---
		PhysicsSystem_AddConstraint :: proc(s: rawptr, c: rawptr) ---
		PhysicsSystem_RemoveConstraint :: proc(s: rawptr, c: rawptr) ---
		ContactListener_SetProcs :: proc(procs: ^Contact_Procs) ---
		ContactListener_Create :: proc(user: rawptr) -> rawptr ---
		BodyFilter_SetProcs :: proc(procs: ^Body_Filter_Procs) ---
		BodyFilter_Create :: proc(user: rawptr) -> rawptr ---
		BodyFilter_Destroy :: proc(f: rawptr) ---
		NarrowPhaseQuery_CastRay3 :: proc(q: rawptr, #by_ptr origin: Vec3, #by_ptr dir: Vec3, #by_ptr settings: Ray_Settings, collector: i32, callback: proc "c" (user: rawptr, hit: ^Ray_Hit), user: rawptr, bp_filter, obj_filter, body_filter, shape_filter: rawptr) -> bool ---

		BoxShape_Create :: proc(#by_ptr half: Vec3, convex_radius: f32) -> rawptr ---
		SphereShape_Create :: proc(radius: f32) -> rawptr ---
		CapsuleShape_Create :: proc(half_height, radius: f32) -> rawptr ---
		CylinderShapeSettings_Create :: proc(half_height, radius, convex_radius: f32) -> rawptr ---
		CylinderShapeSettings_CreateShape :: proc(s: rawptr) -> rawptr ---
		TaperedCylinderShapeSettings_Create :: proc(half_height, top_radius, bottom_radius, convex_radius: f32, material: rawptr) -> rawptr ---
		TaperedCylinderShapeSettings_CreateShape :: proc(s: rawptr) -> rawptr ---
		ConvexHullShapeSettings_Create :: proc(points: [^]Vec3, count: u32, radius: f32) -> rawptr ---
		ConvexHullShapeSettings_CreateShape :: proc(s: rawptr) -> rawptr ---
		MeshShapeSettings_Create2 :: proc(verts: [^]Vec3, vert_count: u32, tris: [^]Indexed_Triangle, tri_count: u32) -> rawptr ---
		MeshShapeSettings_Sanitize :: proc(s: rawptr) ---
		MeshShapeSettings_CreateShape :: proc(s: rawptr) -> rawptr ---
		RotatedTranslatedShape_Create :: proc(#by_ptr pos: Vec3, rot: ^Quat, shape: rawptr) -> rawptr --- // rot nil = as it is
		Shape_ScaleShape :: proc(shape: rawptr, #by_ptr scale: Vec3) -> rawptr ---
		ShapeSettings_Destroy :: proc(s: rawptr) ---
		Shape_Destroy :: proc(shape: rawptr) --- // whoever else uses it keeps it
		Shape_GetMassProperties :: proc(shape: rawptr, out: ^Mass_Properties) ---
		MassProperties_ScaleToMass :: proc(m: ^Mass_Properties, mass: f32) ---

		BodyCreationSettings_Create3 :: proc(shape: rawptr, #by_ptr pos: Vec3, #by_ptr rot: Quat, motion: Motion_Type, layer: u32) -> rawptr ---
		BodyCreationSettings_Destroy :: proc(s: rawptr) ---
		BodyCreationSettings_SetFriction :: proc(s: rawptr, v: f32) ---
		BodyCreationSettings_SetRestitution :: proc(s: rawptr, v: f32) ---
		BodyCreationSettings_SetLinearDamping :: proc(s: rawptr, v: f32) ---
		BodyCreationSettings_SetAngularDamping :: proc(s: rawptr, v: f32) ---
		BodyCreationSettings_SetGravityFactor :: proc(s: rawptr, v: f32) ---
		BodyCreationSettings_SetMotionQuality :: proc(s: rawptr, v: Motion_Quality) ---
		BodyCreationSettings_SetOverrideMassProperties :: proc(s: rawptr, v: Override_Mass) ---
		BodyCreationSettings_SetMassPropertiesOverride :: proc(s: rawptr, #by_ptr mp: Mass_Properties) ---
		BodyCreationSettings_SetUserData :: proc(s: rawptr, v: u64) ---

		BodyInterface_CreateAndAddBody :: proc(bi: rawptr, s: rawptr, act: Activation) -> Body_ID --- // NO_BODY = there is no room
		BodyInterface_RemoveAndDestroyBody :: proc(bi: rawptr, id: Body_ID) ---
		BodyInterface_SetPositionAndRotation :: proc(bi: rawptr, id: Body_ID, #by_ptr p: Vec3, #by_ptr r: Quat, act: Activation) ---
		BodyInterface_MoveKinematic :: proc(bi: rawptr, id: Body_ID, #by_ptr p: Vec3, #by_ptr r: Quat, dt: f32) ---
		BodyInterface_SetLinearVelocity :: proc(bi: rawptr, id: Body_ID, #by_ptr v: Vec3) ---
		BodyInterface_SetAngularVelocity :: proc(bi: rawptr, id: Body_ID, #by_ptr v: Vec3) ---
		BodyInterface_ActivateBody :: proc(bi: rawptr, id: Body_ID) ---
		BodyInterface_InvalidateContactCache :: proc(bi: rawptr, id: Body_ID) ---
		BodyInterface_SetShape :: proc(bi: rawptr, id: Body_ID, shape: rawptr, update_mass: bool, act: Activation) ---
		BodyInterface_SetFriction :: proc(bi: rawptr, id: Body_ID, v: f32) ---
		BodyInterface_SetRestitution :: proc(bi: rawptr, id: Body_ID, v: f32) ---
		BodyInterface_SetGravityFactor :: proc(bi: rawptr, id: Body_ID, v: f32) ---
		BodyInterface_GetUserData :: proc(bi: rawptr, id: Body_ID) -> u64 --- // 0 = it is not there any more

		Body_GetID :: proc(body: rawptr) -> Body_ID ---
		Body_GetUserData :: proc(body: rawptr) -> u64 ---
		Body_IsActive :: proc(body: rawptr) -> bool ---
		Body_SetAllowSleeping :: proc(body: rawptr, on: bool) ---
		Body_GetPosition :: proc(body: rawptr, out: ^Vec3) ---
		Body_GetRotation :: proc(body: rawptr, out: ^Quat) ---
		Body_GetLinearVelocity :: proc(body: rawptr, out: ^Vec3) ---
		Body_GetAngularVelocity :: proc(body: rawptr, out: ^Vec3) ---
		Body_GetPointVelocity :: proc(body: rawptr, #by_ptr at: Vec3, out: ^Vec3) ---
		Body_GetWorldSpaceBounds :: proc(body: rawptr, out: ^JBox) ---
		Body_GetWorldSpaceSurfaceNormal :: proc(body: rawptr, sub: u32, #by_ptr pos: Vec3, out: ^Vec3) ---
		Body_GetFixedToWorldBody :: proc() -> rawptr ---
		Body_GetMotionProperties :: proc(body: rawptr) -> rawptr ---
		MotionProperties_SetAngularDamping :: proc(m: rawptr, v: f32) ---
		MotionProperties_SetMassProperties :: proc(m: rawptr, ways: i32, #by_ptr mp: Mass_Properties) ---

		CharacterVirtualSettings_Init :: proc(s: ^Character_Virtual_Settings) ---
		CharacterVirtual_Create :: proc(#by_ptr s: Character_Virtual_Settings, #by_ptr pos: Vec3, #by_ptr rot: Quat, user: u64, sys: rawptr) -> rawptr ---
		CharacterVirtual_GetPosition :: proc(c: rawptr, p: ^Vec3) ---
		CharacterVirtual_SetPosition :: proc(c: rawptr, #by_ptr p: Vec3) ---
		CharacterVirtual_SetLinearVelocity :: proc(c: rawptr, #by_ptr v: Vec3) ---
		CharacterVirtual_SetListener :: proc(c: rawptr, l: rawptr) ---
		CharacterVirtual_RefreshContacts :: proc(c: rawptr, layer: u32, sys: rawptr, body_filter, shape_filter, temp: rawptr) ---
		CharacterVirtual_Update :: proc(c: rawptr, dt: f32, layer: u32, sys: rawptr, body_filter, shape_filter, temp: rawptr) ---
		CharacterVirtual_ExtendedUpdate :: proc(c: rawptr, dt: f32, #by_ptr s: Extended_Update_Settings, layer: u32, sys: rawptr, body_filter, shape_filter, temp: rawptr) ---
		CharacterVirtual_GetNumActiveContacts :: proc(c: rawptr) -> u32 ---
		CharacterVirtual_GetActiveContact :: proc(c: rawptr, i: u32, out: ^Character_Contact) ---
		CharacterBase_Destroy :: proc(c: rawptr) ---
		CharacterBase_GetGroundState :: proc(c: rawptr) -> i32 --- // 0 = on the ground
		CharacterBase_SetMaxSlopeAngle :: proc(c: rawptr, angle: f32) ---
		CharacterContactListener_SetProcs :: proc(procs: ^Character_Listener_Procs) ---
		CharacterContactListener_Create :: proc(user: rawptr) -> rawptr ---
		CharacterContactListener_Destroy :: proc(l: rawptr) ---

		Constraint_Destroy :: proc(c: rawptr) ---
		PointConstraintSettings_Init :: proc(s: ^Point_Settings) ---
		PointConstraint_Create :: proc(#by_ptr s: Point_Settings, b1, b2: rawptr) -> rawptr ---
		PointConstraint_GetTotalLambdaPosition :: proc(c: rawptr, out: ^Vec3) ---
		DistanceConstraintSettings_Init :: proc(s: ^Distance_Settings) ---
		DistanceConstraint_Create :: proc(#by_ptr s: Distance_Settings, b1, b2: rawptr) -> rawptr ---
		DistanceConstraint_SetDistance :: proc(c: rawptr, lo, hi: f32) ---
		DistanceConstraint_SetLimitsSpringSettings :: proc(c: rawptr, #by_ptr s: Spring_Settings) ---
		DistanceConstraint_GetTotalLambdaPosition :: proc(c: rawptr) -> f32 ---
		FixedConstraintSettings_Init :: proc(s: ^Fixed_Settings) ---
		FixedConstraint_Create :: proc(#by_ptr s: Fixed_Settings, b1, b2: rawptr) -> rawptr ---
		FixedConstraint_GetTotalLambdaPosition :: proc(c: rawptr, out: ^Vec3) ---
		HingeConstraintSettings_Init :: proc(s: ^Hinge_Settings) ---
		HingeConstraint_Create :: proc(#by_ptr s: Hinge_Settings, b1, b2: rawptr) -> rawptr ---
		HingeConstraint_GetCurrentAngle :: proc(c: rawptr) -> f32 ---
		HingeConstraint_SetLimits :: proc(c: rawptr, lo, hi: f32) ---
		HingeConstraint_SetMotorSettings :: proc(c: rawptr, #by_ptr s: Motor_Settings) ---
		HingeConstraint_SetMotorState :: proc(c: rawptr, s: Motor_State) ---
		HingeConstraint_SetTargetAngularVelocity :: proc(c: rawptr, v: f32) ---
		HingeConstraint_SetTargetAngle :: proc(c: rawptr, v: f32) ---
		HingeConstraint_GetTotalLambdaPosition :: proc(c: rawptr, out: ^Vec3) ---
		SliderConstraintSettings_Init :: proc(s: ^Slider_Settings) ---
		SliderConstraint_Create :: proc(#by_ptr s: Slider_Settings, b1, b2: rawptr) -> rawptr ---
		SliderConstraint_GetCurrentPosition :: proc(c: rawptr) -> f32 ---
		SliderConstraint_SetLimits :: proc(c: rawptr, lo, hi: f32) ---
		SliderConstraint_SetMotorSettings :: proc(c: rawptr, #by_ptr s: Motor_Settings) ---
		SliderConstraint_SetMotorState :: proc(c: rawptr, s: Motor_State) ---
		SliderConstraint_SetTargetVelocity :: proc(c: rawptr, v: f32) ---
		SliderConstraint_SetTargetPosition :: proc(c: rawptr, v: f32) ---
		SliderConstraint_GetTotalLambdaPosition :: proc(c: rawptr, out: ^[2]f32) ---
		SliderConstraint_GetTotalLambdaPositionLimits :: proc(c: rawptr) -> f32 ---
		SliderConstraint_GetTotalLambdaMotor :: proc(c: rawptr) -> f32 ---
	}
}
