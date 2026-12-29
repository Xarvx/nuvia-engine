package engine

import "base:runtime"
import "core:fmt"
import "core:math"
import "core:math/rand"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:time"
import SDL "vendor:sdl2"
import ks "../kscript"

ENGINE_NAME    :: "Nuvia Engine"
ENGINE_VERSION :: "0.1.0"
PHYSICS_FPS    :: 60
MAX_STEPS      :: 5    // of the physics in a frame: when the computer cannot keep up the game goes slower, and not worse and worse
GRAVITY_2D     :: 980  // units per second per second, unless the project or a script says something else
GRAVITY_3D     :: 9.81

Engine :: struct {
	interp:   ks.Interp,
	project:  Project,
	window:   ^SDL.Window,
	renderer: ^SDL.Renderer,
	root:     ^Node,
	doomed:   [dynamic]^Node, // freed, but still here until the frame ends
	tree_rev: int,            // another each time that a node enters, leaves or moves (tree_changed)
	solid_rev: int,           // the `tree_rev` in which the last solid one came (solid_came)
	lists:    Lists,          // the nodes by what is done with them (lists.odin)
	between:  Between,        // what is seen on its way between two steps of the physics (between.odin)
	menus:    Menu_State,     // who has the keys (menu.odin)
	silent:   bool,           // the scene goes away: nobody is told who stops touching whom (touch.odin)
	scenes:   map[string]^Scene_File, // the ones already read (scene.odin)
	scenes_rev: int,          // goes up each time one is read
	textures: map[string]^Texture,
	specks:   Texture,        // for the particles without a picture (particles.odin)
	fonts:    Fonts,          // and their letters, once drawn (font.odin)
	input:    Input_State,
	running:  bool,
	paused:   bool, // Android: app is in the background (no stepping/rendering, no GL calls)
	minimized: bool, // the window: it goes on, but nothing is drawn
	renderer_lost: bool, // the graphics card has forgotten everything (window.odin)
	problems: int,  // errors and warnings told so far (`nuvia check`)
	on_report: proc(error: bool, text: string), // hears them too: the editor
	control_path: string, // the file where the editor that started the game says what it wants of it (live.odin)
	game_paused:  bool,   // Game.paused: scripts, physics and tweens stop but for nodes with while_paused
	user_paused:  bool,   // paused from the editor: the window keeps drawing the last frame, nothing steps
	held:         bool,   // the debugger has had it stopped in this frame: how long that was is not time of the game
	speed:    f64,          // Game.speed: how many seconds of the game go by in each one of the clock
	time:     f64,
	fps:      f32,
	view_size: Vec2,
	backend:   Renderer_Backend, // the one that the project asks for (render_scene.odin)
	antialias: bool,   // 3D edge smoothing (render3d.odin: smooth_edges)
	most_triangles: int, // that the software renderer draws in an image; 0 = MOST_TRIANGLES (raster3d.odin)
	background: Color, // where nothing is drawn (project.nuvia: background)
	full:      bool,   // Game.fullscreen, when there is no window that is seen (window.odin)
	render_scale: f32, // internal 3D resolution relative to the window (project.nuvia: render_scale)
	pending_scene: string,
	headless: bool, // no window (used by tests / CI)
	edit_mode: bool, // editor: scenes are loaded but scripts are NOT executed
	talk:      Talk, // how much it has said (report.odin)
	heavy:     bool, // it has been told that its scripts keep too much
	together:  Together, // what the scripts of a frame take (scripts_run)
	placed:    int,  // nodes in the tree
	crowd:     Crowd, // who fills it (crowd.odin)
	frame:     int,  // how many there have been (step)
}

g: ^Engine

// ---------------- init / shutdown ----------------

init :: proc(headless := false, editor := false, no_project := false) -> bool {
	g = new(Engine)
	g.headless = headless
	g.edit_mode = editor
	g.speed = 1
	ks.interp_init(&g.interp)
	// scripts may use the stack this thread has, but for what the engine needs when the deepest of them calls it
	g.interp.native_stack = clamp(stack_room() - 256 << 10, 128 << 10, 4 << 20)
	report_start()
	g.interp.gc_roots = gc_roots
	register_bindings()

	ptext, ok := vfs_text("project.nuvia")
	if no_project { ptext, ok = "name = \"Nuvia\"\nwidth = 1280\nheight = 720\n", true } // welcome screen: no project yet
	if !ok {
		cannot_start("project.nuvia is not there")
		return false
	}
	warnings := make([dynamic]string, context.temp_allocator)
	project_use(parse_project(ptext, &warnings))
	for w in warnings { warn("%s", w); delete(w) }
	i18n_init(g.project)
	konsole_init()

	if !headless {
		if editor { SDL.SetHint(SDL.HINT_IME_SHOW_UI, "1") } // the letters to choose from, in Chinese or Japanese
		if SDL.Init({.VIDEO, .EVENTS}) != 0 {
			cannot_start("there is no screen to play on (%s)", SDL.GetError())
			return false
		}
		pads_init()
		if !window_open(editor) { return false }
		if !editor { audio_init() }
	}

	g.root = node_new(.Node, "root")
	g.root.in_tree = true
	return true
}

// Goes on with these settings. A game only looks at the size of its window and at the renderer when it starts.
project_use :: proc(p: Project) {
	g.project = p
	g.view_size = {f32(p.width), f32(p.height)}
	g.background = color_from_hex(p.background) or_else BACKGROUND
	g.render_scale = p.render_scale
	g.backend = parse_backend(p.renderer)
	physics2d_set_gravity({0, p.gravity})
	g.antialias = !p.no_antialias
	actions_setup(p)
}

shutdown :: proc() {
	if g == nil { return }
	report_end()
	save_write()
	audio_shutdown()
	gl_close()
	if g.renderer != nil { SDL.DestroyRenderer(g.renderer) }
	if g.window != nil { SDL.DestroyWindow(g.window) }
	if !g.headless { SDL.Quit() }
}

// ---------------- main loop ----------------

// CPU time of one frame, without what it waits for the screen. Logged every 5 s on Android, or with NUVIA_PERF=1:
// the headroom against the 16.7 ms budget tells how a slower phone would cope (a mid-range core is ~4-8x slower
// than a flagship one).
Perf :: struct { sum, worst: f64, n: int, on: bool, init: bool }
perf: Perf

perf_frame :: proc(ms: f64) {
	if !perf.init {
		perf.init = true
		perf.on = os.get_env("NUVIA_PERF", context.temp_allocator) != ""
		when ODIN_PLATFORM_SUBTARGET == .Android { perf.on = true }
		if perf.on { fmt.printfln("perf: the first frame, which loads things, %.0f ms", ms) }
		return
	}
	if !perf.on { return }
	perf.sum += ms; perf.n += 1; perf.worst = max(perf.worst, ms)
	if perf.n >= 300 {
		fmt.printfln("perf: cpu/frame avg %.2f ms, worst %.2f ms (budget 16.67 ms at 60 fps) | %.0f fps | objects %d",
			perf.sum / f64(perf.n), perf.worst, g.fps, ks.gc_object_count())
		perf.sum, perf.worst, perf.n = 0, 0, 0
	}
}

// While Game.paused, a node goes on only if it or something above it has while_paused.
goes_on :: proc(n: ^Node) -> bool {
	if !g.game_paused { return true }
	for p := n; p != nil; p = p.parent { if p.while_paused { return true } }
	return false
}

// Each call to a script has its limits (interp.odin), and all the ones of a frame have theirs: with thousands of scripts that do a
// little each, the window would not answer for minutes, and what they throw away would fill the memory, because nothing is freed until
// the frame ends. The ones that are left are the first ones of the next frame.
Together :: struct {
	most:  f64,    // seconds that they may take; 0 = MOST_SECONDS
	took:  f64,    // in this frame
	first: [2]int, // where the next round begins: the one of each step, and the one of each frame
	told:  bool,
}
@(private = "file") MOST_SECONDS :: 3.0
@(private = "file") MOST_THROWN  :: 256 // megabytes

// Calls `_process` or `_physics_process` in every script that has it, in the order of the tree.
@(private = "file")
scripts_run :: proc(role: Role, delta: f64) {
	r := round_of(role)
	t := &g.together
	first := &t.first[role == .Physics ? 0 : 1]
	if first^ > 0 && first^ < len(r.nodes) { slice.rotate_left(r.nodes, first^) }
	from, at := time.tick_now(), first^
	first^ = 0
	steps := 0
	for n in round_next(&r) {
		inst := n.native.instance
		if inst == nil { continue }
		if role == .Physics { ks.call_method(&g.interp, inst, "_physics_process", delta) } else if goes_on(n) { ks.call_method(&g.interp, inst, "_process", delta) }
		steps += g.interp.steps
		if r.at % 8 != 0 && steps < 100_000 && ks.gc.since < MOST_THROWN * ks.MEGABYTE { continue } // the clock costs too
		now := time.tick_now()
		t.took += min(time.duration_seconds(time.tick_diff(from, now)), 0.25) // more than that is somebody in the debugger, or something big that is being read
		from, steps = now, 0
		slow := t.took > (t.most > 0 ? t.most : MOST_SECONDS)
		if (slow || ks.gc.since > MOST_THROWN * ks.MEGABYTE) && r.at < len(r.nodes) {
			first^ = (at + r.at) % len(r.nodes)
			if !t.told { t.told = true; too_much(role, r.nodes, slow) }
			return
		}
	}
}

@(private = "file")
too_much :: proc(role: Role, nodes: []^Node, slow: bool) {
	count := make(map[string]int, context.temp_allocator)
	most := ""
	for n in nodes { count[n.script_path] += 1; if count[n.script_path] > count[most] { most = n.script_path } }
	warn("the scripts of a single frame %s, so some of them wait for the next one: there are %d nodes with %s, and %d of them are %s. Are the ones that are over freed with queue_free()?",
		slow ? "take several seconds" : fmt.tprintf("throw away more than %d MB", MOST_THROWN), len(nodes), role == .Physics ? "_physics_process" : "_process", count[most], most)
}

// Advance the simulation by `real` seconds (also used by headless tests). `rest` = the time of the physics that has no step yet.
step :: proc(real: f64, rest: ^f64) {
	g.frame += 1
	between_back()
	save_update(real)
	dt := g.game_paused ? real : real * g.speed // what goes on while the game is paused, a menu, does it at its own pace
	if !g.game_paused { g.time += dt }
	if g.pending_scene != "" {
		path := g.pending_scene
		g.pending_scene = ""
		change_scene(path)
		delete(path)
	}
	if !g.edit_mode { controls_update(real) }
	phys_dt := 1.0 / f64(PHYSICS_FPS)
	steps := 0
	paused := g.game_paused
	if paused { // what is pressed meanwhile (the button that ends the pause) is not a new press for the physics
		phys_input_seen()
	} else {
		between_begin(dt, rest^)
		steps = steps_for(rest, dt, phys_dt, !g.between.on)
	}
	if steps == 0 && !g.game_paused { phys_input_keep() }
	g.together.took = 0
	begun := time.tick_now()
	for left := min(steps, MAX_STEPS * max(int(math.ceil(g.speed)), 1)); left > 0 && !g.game_paused; left -= 1 {
		between_step()
		physics2d_prepare()
		physics3d_prepare()
		g.input.in_physics = true
		scripts_run(.Physics, phys_dt)
		g.input.in_physics = false
		phys_input_seen()
		physics2d_step(f32(phys_dt))
		physics3d_step(f32(phys_dt))
		update_zones2d()
		update_zones3d()
		between_step_over()
		if time.duration_seconds(time.tick_since(begun)) > 0.05 { break } // they take longer than what they play: more of them would only be more waiting
	}
	if paused { between_put() } else { between_show(dt, rest^) }
	scripts_run(.Process, dt)
	update_fluxes(dt)
	update_animations(dt)
	update_particles(dt)
	audio_update(real)
	flush_freed()
	if ks.gc_step(&g.interp) { report_weight() } // safe point: no script is running
}

// At the end of each frame: all that was asked to the temp allocator is given back. It keeps only its first block, of 4 MB, so a
// frame that needs more would ask the system for the rest again and again: the block gets as big as the last frames needed, and
// smaller when they no longer do.
frame_over :: proc() {
	defer free_all(context.temp_allocator)
	if context.temp_allocator.data != &runtime.global_default_temp_allocator_data { return }
	arena := &runtime.global_default_temp_allocator_data.arena
	m := &frame_memory
	m.most = max(m.most, arena.total_used)
	m.frames += 1
	short := arena.curr_block != nil && arena.curr_block.prev != nil
	if !short && m.frames < 600 { return }
	want := clamp(m.most + m.most / 4, 4 * runtime.Megabyte, 64 * runtime.Megabyte)
	if (short && arena.minimum_block_size < want) || arena.total_capacity > want * 2 {
		runtime.arena_destroy(arena)
		arena.minimum_block_size = want
	}
	m^ = {}
}
@(private = "file") frame_memory: struct { most: uint, frames: int }

// Runs the game until it ends. false = it could not even start: its first scene does not load.
run :: proc() -> bool {
	// NUVIA_FIXED_STEP=1: every frame lasts 1/60 s whatever the clock says, and the dice always fall the same way. Two runs give the
	// same pictures, so two versions of the engine can be compared.
	fixed := os.get_env("NUVIA_FIXED_STEP", context.temp_allocator) != ""
	if fixed { rand.reset(1) }
	debug_load_breaks() // before any script runs, so a breakpoint in _ready works
	autoloads_start()
	if !change_scene(g.project.main_scene) { return false }
	g.running = true
	freq := f64(SDL.GetPerformanceFrequency())
	seconds :: proc(from: u64, freq: f64) -> f64 { return f64(SDL.GetPerformanceCounter() - from) / freq }
	begun := SDL.GetPerformanceCounter()
	last := begun
	clock: Clock
	rest := 0.0
	fps_acc, fps_frames := 0.0, 0
	// NUVIA_QUIT_AFTER_FRAMES=N: exit after N frames (smoke tests / CI)
	quit_after := strconv.parse_int(os.get_env("NUVIA_QUIT_AFTER_FRAMES", context.temp_allocator)) or_else 0
	frame := 0
	refresh := 0.0
	for g.running {
		now := SDL.GetPerformanceCounter()
		dt := fixed ? 1.0 / 60 : f64(now - last) / freq
		if g.held { g.held = false; audio_follow(); if !fixed { dt = clock.pace > 0 ? clock.pace : 1.0 / 60 } } // it lasted what they do
		last = now
		fps_acc += dt; fps_frames += 1
		if fps_acc >= 0.5 { g.fps = f32(f64(fps_frames) / fps_acc); fps_acc = 0; fps_frames = 0 }

		poll_events()
		if g.paused { // backgrounded: sleep until the OS wakes us (rendering now would hit a dead GL surface)
			SDL.Delay(50)
			last = SDL.GetPerformanceCounter()
			frame_over()
			continue
		}
		if g.renderer_lost { renderer_again() }
		live_update()
		if g.user_paused {
			draw_frame()
			show_frame()
			SDL.Delay(30)
			last = SDL.GetPerformanceCounter()
			frame += 1
			frame_over()
			continue
		}
		work_start := SDL.GetPerformanceCounter()
		step(fixed ? dt : min(clock_tick(&clock, dt), 0.25), &rest)
		draw_frame()
		if perf.on && g.renderer != nil { SDL.RenderFlush(g.renderer) } // or what SDL does with it would not be counted
		work := seconds(work_start, freq)
		show_frame()
		if !g.held { perf_frame((refresh > 0 ? work : seconds(work_start, freq)) * 1000) }
		if !fixed {
			if frame % 60 == 0 { refresh = screen_refresh() } // the window may have gone to another one
			most := g.project.max_fps > 0 ? f64(g.project.max_fps) : max(refresh, 240) // when nothing makes it wait it would use the whole computer
			if wait := clock_wait(&clock, f64(now - begun) / freq, work, seconds(begun, freq), most, refresh); wait >= 0.001 { SDL.Delay(u32(wait * 1000)) }
		}
		frame += 1
		if quit_after > 0 && frame >= quit_after { // NUVIA_SHOT=<png>: save the last frame (docs, CI, bug reports)
			if shot := os.get_env("NUVIA_SHOT", context.temp_allocator); shot != "" { save_screenshot(shot) }
			g.running = false
		}
		if g.minimized || g.renderer == nil { SDL.Delay(10) } // without drawing there is no monitor to wait for
		frame_over()
	}
	return true
}
