package engine

import "core:fmt"
import "core:math/rand"
import "core:os"
import "core:strconv"
import "core:strings"
import SDL "vendor:sdl2"
import ks "../kscript"

ENGINE_NAME    :: "Nuvia Engine"
ENGINE_VERSION :: "0.1.0"
PHYSICS_FPS    :: 60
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
	lists:    Lists,          // the nodes by what is done with them (lists.odin)
	silent:   bool,           // the scene goes away: nobody is told who stops touching whom (touch.odin)
	scenes:   map[string]^Scene_File, // the ones already read (scene.odin)
	scenes_rev: int,          // goes up each time one is read
	textures: map[string]^Texture,
	fonts:    Fonts,          // and their letters, once drawn (font.odin)
	input:    Input_State,
	running:  bool,
	paused:   bool, // Android: app is in the background (no stepping/rendering, no GL calls)
	minimized: bool, // the window: it goes on, but nothing is drawn
	problems: int,  // errors and warnings told so far (`nuvia check`)
	on_report: proc(error: bool, text: string), // hears them too: the editor
	control_path: string, // editor "Pause": the file holds "pause" or "run" (polled ~5 times a second)
	game_paused:  bool,   // Game.paused: scripts, physics and tweens stop but for nodes with while_paused
	user_paused:  bool,   // paused from the editor: the window keeps drawing the last frame, nothing steps
	time:     f64,
	fps:      f32,
	view_size: Vec2,
	backend:   Renderer_Backend, // 3D backend (render_scene.odin)
	antialias: bool,   // 3D edge smoothing (render3d.odin: smooth_edges)
	render_scale: f32, // internal 3D resolution relative to the window (project.nuvia: render_scale)
	pending_scene: string,
	headless: bool, // no window (used by tests / CI)
	edit_mode: bool, // editor: scenes are loaded but scripts are NOT executed
}

g: ^Engine

// ---------------- init / shutdown ----------------

init :: proc(headless := false, editor := false, no_project := false) -> bool {
	g = new(Engine)
	g.headless = headless
	g.edit_mode = editor
	ks.interp_init(&g.interp)
	// scripts may use the stack this thread has, but for what the engine needs when the deepest of them calls it
	g.interp.native_stack = clamp(stack_room() - 256 << 10, 128 << 10, 4 << 20)
	g.interp.on_print = proc(msg: string) { fmt.println(msg); konsole_log(msg) }
	report_start()
	g.interp.gc_roots = gc_roots
	register_bindings()

	ptext, ok := vfs_read_string("project.nuvia")
	if no_project { ptext, ok = "name = \"Nuvia\"\nwidth = 1280\nheight = 720\n", true } // welcome screen: no project yet
	if !ok {
		fmt.eprintln("error: project.nuvia not found (run from a project folder or pass its path)")
		return false
	}
	warnings := make([dynamic]string, context.temp_allocator)
	project_use(parse_project(ptext, &warnings))
	for w in warnings { warn("%s", w); delete(w) }
	g.backend = parse_backend(g.project.renderer)
	if g.backend == .Auto && !editor { g.backend = AUTO_BACKEND }
	i18n_init(g.project)
	konsole_init()

	if !headless {
		if SDL.Init({.VIDEO, .EVENTS}) != 0 {
			fmt.eprintln("SDL_Init failed:", SDL.GetError())
			return false
		}
		pads_init()
		SDL.SetHint(SDL.HINT_RENDER_SCALE_QUALITY, "0") // nearest: crisp pixel art
		// Touch is handled by the engine itself (input_finger: finger 0 also drives the mouse), so SDL must not
		// synthesize mouse events from fingers as well (that would double every tap).
		if !editor { SDL.SetHint(SDL.HINT_TOUCH_MOUSE_EVENTS, "0") }
		title := strings.clone_to_cstring(g.project.name, context.temp_allocator)
		win_w, win_h := i32(g.project.width), i32(g.project.height)
		flags := SDL.WindowFlags{.RESIZABLE, .SHOWN, .ALLOW_HIGHDPI}
		when ODIN_PLATFORM_SUBTARGET == .Android { flags = {.FULLSCREEN, .SHOWN, .ALLOW_HIGHDPI} } // immersive, no window chrome
		if editor { win_w, win_h = 1440, 860; flags = {.RESIZABLE, .SHOWN}; title = "Nuvia Editor" }
		if os.get_env("NUVIA_HIDDEN", context.temp_allocator) != "" { flags += {.HIDDEN}; flags -= {.SHOWN} } // for tests: everything goes on, out of sight
		g.window = SDL.CreateWindow(title, SDL.WINDOWPOS_CENTERED, SDL.WINDOWPOS_CENTERED, win_w, win_h, flags)
		if g.window == nil { fmt.eprintln("CreateWindow failed:", SDL.GetError()); return false }
		if editor { window_dark_titlebar(g.window, {21, 23, 30}) }
		// the GPU 3D backend draws with OpenGL on the window's own context: SDL_Renderer must use its GL driver (not in the editor)
		if g.backend == .GL && !editor {
			when ODIN_PLATFORM_SUBTARGET == .Android { SDL.SetHint(SDL.HINT_RENDER_DRIVER, "opengles2") } else { SDL.SetHint(SDL.HINT_RENDER_DRIVER, "opengl") }
		}
		g.renderer = SDL.CreateRenderer(g.window, -1, {.ACCELERATED, .PRESENTVSYNC})
		if g.renderer == nil { g.renderer = SDL.CreateRenderer(g.window, -1, {.SOFTWARE}) }
		if g.renderer == nil { fmt.eprintln("CreateRenderer failed:", SDL.GetError()); return false }
		if !editor { SDL.RenderSetLogicalSize(g.renderer, i32(g.project.width), i32(g.project.height)) }
		SDL.SetRenderDrawBlendMode(g.renderer, .BLEND)
		when ODIN_PLATFORM_SUBTARGET == .Android {
			ww, wh, ow, oh: i32
			SDL.GetWindowSize(g.window, &ww, &wh)
			SDL.GetRendererOutputSize(g.renderer, &ow, &oh)
			fmt.printfln("display: window %dx%d, renderer output %dx%d, logical %dx%d", ww, wh, ow, oh, g.project.width, g.project.height)
		}
		if !editor { audio_init() }
	}

	g.root = node_new(.Node, "root")
	g.root.in_tree = true
	return true
}

// Goes on with these settings. The size of the window and the renderer are only looked at when it starts.
project_use :: proc(p: Project) {
	g.project = p
	g.view_size = {f32(p.width), f32(p.height)}
	g.render_scale = p.render_scale
	physics2d_set_gravity({0, p.gravity})
	g.antialias = !p.no_antialias
	actions_setup(p)
}

shutdown :: proc() {
	if g == nil { return }
	save_write()
	audio_shutdown()
	if g.renderer != nil { SDL.DestroyRenderer(g.renderer) }
	if g.window != nil { SDL.DestroyWindow(g.window) }
	if !g.headless { SDL.Quit() }
}

// ---------------- main loop ----------------

// CPU time of one frame (step + render, excluding vsync waits). Logged every 5 s on Android, or with NUVIA_PERF=1:
// the headroom against the 16.7 ms budget tells how a slower phone would cope (a mid-range core is ~4-8x slower
// than a flagship one).
Perf :: struct { sum, worst: f64, n: int, on: bool, init: bool }
perf: Perf

perf_frame :: proc(ms: f64, frame: int) {
	if !perf.init {
		perf.init = true
		perf.on = os.get_env("NUVIA_PERF", context.temp_allocator) != ""
		when ODIN_PLATFORM_SUBTARGET == .Android { perf.on = true }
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

// Calls `_process` or `_physics_process` in every script that has it, in the order of the tree.
@(private = "file")
scripts_run :: proc(role: Role, delta: f64) {
	r := round_of(role)
	for n in round_next(&r) {
		inst := n.native.instance
		if inst == nil { continue }
		if role == .Physics { ks.call_method(&g.interp, inst, "_physics_process", delta) } else if goes_on(n) { ks.call_method(&g.interp, inst, "_process", delta) }
	}
}

// Advance the simulation by `dt` seconds (also used by headless tests).
step :: proc(dt: f64, accum: ^f64) {
	save_update(dt)
	if !g.game_paused { g.time += dt }
	if g.pending_scene != "" {
		path := g.pending_scene
		g.pending_scene = ""
		change_scene(path)
		delete(path)
	}
	if !g.edit_mode { controls_update() }
	if g.game_paused { // what is pressed meanwhile (the button that ends the pause) is not a new press for the physics
		phys_input_seen()
	} else { accum^ += dt }
	phys_dt := 1.0 / f64(PHYSICS_FPS)
	steps := 0
	for accum^ >= phys_dt && steps < 5 && !g.game_paused { // cap avoids spiral of death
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
		accum^ -= phys_dt
		steps += 1
	}
	if steps == 5 { accum^ = 0 }
	if steps == 0 && !g.game_paused { phys_input_keep() }
	scripts_run(.Process, dt)
	update_fluxes(dt)
	update_animations(dt)
	audio_update(dt)
	flush_freed()
	if ks.gc_should_collect() { ks.gc_collect(&g.interp) } // safe point: no script is running
}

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
	last := SDL.GetPerformanceCounter()
	accum := 0.0
	fps_acc, fps_frames := 0.0, 0
	// NUVIA_QUIT_AFTER_FRAMES=N: exit after N frames (smoke tests / CI)
	quit_after := strconv.parse_int(os.get_env("NUVIA_QUIT_AFTER_FRAMES", context.temp_allocator)) or_else 0
	frame := 0
	for g.running {
		now := SDL.GetPerformanceCounter()
		dt := fixed ? 1.0 / 60 : min(f64(now - last) / freq, 0.25)
		last = now
		fps_acc += dt; fps_frames += 1
		if fps_acc >= 0.5 { g.fps = f32(f64(fps_frames) / fps_acc); fps_acc = 0; fps_frames = 0 }

		poll_events()
		if g.paused { // backgrounded: sleep until the OS wakes us (rendering now would hit a dead GL surface)
			SDL.Delay(50)
			last = SDL.GetPerformanceCounter()
			continue
		}
		if g.control_path != "" && frame % 12 == 0 { poll_control() }
		if frame % 12 == 6 { live_update() }
		if g.user_paused {
			render()
			SDL.Delay(30)
			last = SDL.GetPerformanceCounter()
			frame += 1
			free_all(context.temp_allocator)
			continue
		}
		work_start := SDL.GetPerformanceCounter()
		step(dt, &accum)
		render()
		perf_frame(f64(SDL.GetPerformanceCounter() - work_start) / freq * 1000, frame)
		if g.project.max_fps > 0 { // cap: sleep away what is left of the frame budget (vsync may add its own wait)
			budget := 1000.0 / f64(g.project.max_fps)
			spent := f64(SDL.GetPerformanceCounter() - now) / freq * 1000
			if spent < budget - 1 { SDL.Delay(u32(budget - spent - 1)) }
		}
		frame += 1
		if quit_after > 0 && frame >= quit_after { // NUVIA_SHOT=<png>: save the last frame (docs, CI, bug reports)
			if shot := os.get_env("NUVIA_SHOT", context.temp_allocator); shot != "" { save_screenshot(shot) }
			g.running = false
		}
		if g.minimized { SDL.Delay(10) } // without drawing there is no monitor to wait for
		free_all(context.temp_allocator)
	}
	return true
}

// Editor -> game control channel (Pause / Resume). A plain file keeps it portable and dependency free.
poll_control :: proc() {
	data, ok := read_file(g.control_path, context.temp_allocator)
	if !ok { return }
	want := strings.has_prefix(strings.trim_space(string(data)), "pause")
	if want != g.user_paused {
		g.user_paused = want
		audio_pause(want)
	}
}
