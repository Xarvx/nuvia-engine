package engine

import "core:c"
import "core:fmt"
import "core:math"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"
import SDL "vendor:sdl2"
import stbi "vendor:stb/image"
import ks "../kscript"

ENGINE_NAME    :: "Nuvia Engine"
ENGINE_VERSION :: "0.1.0"
PHYSICS_FPS    :: 60

Project :: struct {
	name:       string,
	main_scene: string,
	width:      int,
	height:     int,
	// export metadata (all optional)
	icon:         string, // launcher icon (png) relative to the project
	package_name: string, // Android application id, default dev.nuvia.<name>
	orientation:  string, // landscape | portrait | auto (default: from width/height)
	version:      string, // user-visible version, default "1.0"
	version_code: int,    // Android versionCode, default 1
	gravity:      f32,    // 2D gravity (px/s^2, down); project.nuvia: gravity = 980. Scripts can change it with Physics2D.gravity
	render_scale: f32,    // 3D internal resolution (0.25..1, default 0.5: soft and cheap)
	translations:    string, // project.nuvia: translations = a.nlf, b.nlf (docs/I18N.md)
	locale:          string, // project.nuvia: locale = auto | es | ...  (default auto: the device language if the game has it)
	font_fallback:   []string, // project.nuvia: font_fallback = a.ttf, b.ttf (fonts tried for characters the Label's font lacks: CJK, Cyrillic...)
	font_lang:       map[string]string,   // project.nuvia: font.<lang> = x.ttf (font_i18n.odin)
	fallback_lang:   map[string][]string, // project.nuvia: font_fallback.<lang> = a.ttf, b.ttf
	fallback_locale: string, // project.nuvia: fallback_locale = en (default: first language of the tables)
	renderer:     string, // 3D backend: auto | software (project.nuvia: renderer)
	no_antialias: bool,   // project.nuvia: antialias = false turns the 3D edge smoothing off
	inputs:       []Input_Def, // project.nuvia: input.<action> = Key, Key (replaces/extends the built-in ui_* actions)
	autoloads:    []Autoload,  // project.nuvia: autoload.<Name> = path.ks|path.nscn (created at start, live across scenes, global by <Name>)
	layer_names:  [32]string,  // project.nuvia: layer.<1..32> = name (2D collision layers; scripts can use the name)
	y_up:         bool,   // project.nuvia: y_axis = up (default down). See node.odin y_up()
	konsole:      string, // project.nuvia: konsole = on | off (docs/KONSOLE.md). The exporter writes off | on | debug into the pack
	konsole_key:  string, // combo that opens the console of a release build with konsole = on (default ctrl+shift+f10)
	konsole_pass: string, // sha256 (konsole_hash) of its optional password
	format:       int,    // project.nuvia: format = N (files written by older/newer editors; 0 = none)
	max_fps:      int,    // frame cap (0 = unlimited, i.e. vsync only). Default: 60 on Android, 0 elsewhere
}

PROJECT_FORMAT :: 1 // bump when project.nuvia changes in a way older editors would misread

Input_Def :: struct { name: string, keys: []string } // keys: SDL scancode names ("Space", "Left", "A", "Left Shift"...)
Autoload  :: struct { name, path: string }

// Phones refresh at 90/120/144 Hz: rendering that fast burns battery and heats mid-range devices for no gain in a
// 60 Hz-designed game, so Android defaults to 60. Set `max_fps = 0` (or 120) in project.nuvia to opt out.
when ODIN_PLATFORM_SUBTARGET == .Android { DEFAULT_MAX_FPS :: 60 } else { DEFAULT_MAX_FPS :: 0 }

Texture :: struct {
	handle: ^SDL.Texture,
	size:   Vec2,
	path:   string, // what the scene asked for (and what is saved)
	file:   string, // the file really loaded: `path`, or its version for the current language (assets_i18n.odin)
	image3: ^Image3, // its pixels for 3D surfaces, made on first use (model3d.odin)
	no_image3: bool,
}

Input_State :: struct {
	keys_prev:  [SDL.NUM_SCANCODES]bool,
	keys_now:   [SDL.NUM_SCANCODES]bool,
	// Edge detection for _physics_process: updated after each physics step, not each frame. Frames that run no
	// physics step (monitor faster than 60 Hz) would otherwise swallow a key press ("I can't jump").
	phys_keys_prev:  [SDL.NUM_SCANCODES]bool,
	phys_mouse_prev: bool,
	phys_virt_prev:  [dynamic]Virt_Action,
	// what was down in frames without a physics step (more fps than steps): the next step still gets to see it
	phys_keys_tap:  [SDL.NUM_SCANCODES]bool,
	phys_mouse_tap: bool,
	phys_virt_tap:  [dynamic]Virt_Action,
	in_physics: bool,
	mouse_pos:  Vec2,       // logical (viewport) coordinates
	mouse_down: bool,
	mouse_prev: bool,
	mouse_fresh:  bool,     // went down since the last poll
	mouse_lift:   bool,     // ... and up again too: the release waits for the next frame (see mouse_button)
	mouse_delta: Vec2,      // movement since the last frame (works while the mouse is captured)
	mouse_mode: string,     // visible | hidden | confined | captured
	virt_now:   [dynamic]Virt_Action, // actions held by on-screen controls this frame
	virt_prev:  [dynamic]Virt_Action,
	touches:    [MAX_TOUCHES]Touch,
}

MAX_TOUCHES :: 10

// One finger. The slot index (0 = first finger down) is what scripts use as the touch index.
Touch :: struct {
	active:   bool,  // slot in use (finger down, or lifted this frame)
	id:       i64,   // SDL finger id
	pos:      Vec2,  // logical coordinates
	down:     bool,
	pressed:  bool,  // went down since the last poll
	released: bool,  // went up since the last poll
	lift:     bool,  // went down AND up since the last poll: the release waits for the next frame
}

Engine :: struct {
	interp:   ks.Interp,
	project:  Project,
	window:   ^SDL.Window,
	renderer: ^SDL.Renderer,
	root:     ^Node,
	textures: map[string]^Texture,
	input:    Input_State,
	running:  bool,
	paused:   bool, // Android: app is in the background (no stepping/rendering, no GL calls)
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

// ---------------- project ----------------

parse_project :: proc(source: string) -> Project {
	text := source
	inputs := make([dynamic]Input_Def)
	autoloads := make([dynamic]Autoload)
	p := Project{name = "Nuvia Game", main_scene = "main.nscn", width = 1280, height = 720, version = "1.0", version_code = 1, max_fps = DEFAULT_MAX_FPS, render_scale = 0.5, gravity = 980}
	for line in strings.split_lines_iterator(&text) {
		l := strings.trim_space(line)
		if l == "" || l[0] == '#' || l[0] == ';' { continue }
		eq := strings.index_byte(l, '=')
		if eq < 0 { continue }
		key := strings.trim_space(l[:eq])
		val := strings.trim(strings.trim_space(l[eq + 1:]), "\"")
		if strings.has_prefix(key, "input.") {
			keys := make([dynamic]string)
			for part in strings.split(val, ",", context.temp_allocator) { if t := strings.trim_space(part); t != "" { append(&keys, strings.clone(t)) } }
			append(&inputs, Input_Def{strings.clone(key[6:]), keys[:]})
			continue
		}
		if strings.has_prefix(key, "font.") {
			if p.font_lang == nil { p.font_lang = make(map[string]string) }
			p.font_lang[strings.clone(key[5:])] = strings.clone(val)
			continue
		}
		if strings.has_prefix(key, "font_fallback.") {
			if p.fallback_lang == nil { p.fallback_lang = make(map[string][]string) }
			list := make([dynamic]string)
			for part in strings.split(val, ",", context.temp_allocator) { if t := strings.trim_space(part); t != "" { append(&list, strings.clone(t)) } }
			p.fallback_lang[strings.clone(key[14:])] = list[:]
			continue
		}
		if strings.has_prefix(key, "layer.") {
			if i, ok := strconv.parse_int(key[6:]); ok && i >= 1 && i <= 32 { p.layer_names[i - 1] = strings.clone(val) }
			continue
		}
		if strings.has_prefix(key, "autoload.") { append(&autoloads, Autoload{strings.clone(key[9:]), strings.clone(val)}); continue }
		switch key {
		case "name":       p.name = strings.clone(val)
		case "main_scene": p.main_scene = strings.clone(val)
		case "width":      p.width = strconv.parse_int(val) or_else 1280
		case "height":     p.height = strconv.parse_int(val) or_else 720
		case "icon":         p.icon = strings.clone(val)
		case "package":      p.package_name = strings.clone(val)
		case "orientation":  p.orientation = strings.clone(val)
		case "version":      p.version = strings.clone(val)
		case "version_code": p.version_code = strconv.parse_int(val) or_else 1
		case "gravity":      p.gravity = strconv.parse_f32(val) or_else 980
		case "render_scale": p.render_scale = clamp(strconv.parse_f32(val) or_else 0.5, 0.25, 1)
		case "renderer":     p.renderer = strings.clone(val)
		case "translations": p.translations = strings.clone(val)
		case "locale":       p.locale = strings.clone(val)
		case "fallback_locale": p.fallback_locale = strings.clone(val)
		case "font_fallback":
			list := make([dynamic]string)
			for part in strings.split(val, ",", context.temp_allocator) { if t := strings.trim_space(part); t != "" { append(&list, strings.clone(t)) } }
			p.font_fallback = list[:]
		case "y_axis":       p.y_up = strings.to_lower(val, context.temp_allocator) == "up"
		case "konsole":      p.konsole = strings.to_lower(val, context.temp_allocator); p.konsole = strings.clone(p.konsole)
		case "konsole_key":  p.konsole_key = strings.clone(val)
		case "konsole_pass": p.konsole_pass = strings.clone(val)
		case "format":       p.format = strconv.parse_int(val) or_else 0
		case "antialias":    p.no_antialias = val == "false" || val == "0" || val == "off"
		case "max_fps":      p.max_fps = max(strconv.parse_int(val) or_else 0, 0)
		}
	}
	p.inputs, p.autoloads = inputs[:], autoloads[:]
	return p
}

// ---------------- init / shutdown ----------------

init :: proc(headless := false, editor := false, no_project := false) -> bool {
	g = new(Engine)
	g.headless = headless
	g.edit_mode = editor
	ks.interp_init(&g.interp)
	// scripts may use the stack this thread has, but for what the engine needs when the deepest of them calls it
	g.interp.native_stack = clamp(stack_room() - 256 << 10, 128 << 10, 4 << 20)
	g.interp.on_print = proc(msg: string) { fmt.println(msg); konsole_log(msg) }
	g.interp.gc_roots = gc_roots
	register_bindings()

	ptext, ok := vfs_read_string("project.nuvia")
	if no_project { ptext, ok = "name = \"Nuvia\"\nwidth = 1280\nheight = 720\n", true } // welcome screen: no project yet
	if !ok {
		fmt.eprintln("error: project.nuvia not found (run from a project folder or pass its path)")
		return false
	}
	g.project = parse_project(ptext)
	g.view_size = {f32(g.project.width), f32(g.project.height)}
	g.render_scale = g.project.render_scale
	p2.gravity = {0, g.project.gravity}
	g.antialias = !g.project.no_antialias
	g.backend = parse_backend(g.project.renderer)
	if g.backend == .Auto && !editor { g.backend = AUTO_BACKEND }
	i18n_init(g.project)
	actions_setup(g.project)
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

shutdown :: proc() {
	if g == nil { return }
	save_write()
	audio_shutdown()
	if g.renderer != nil { SDL.DestroyRenderer(g.renderer) }
	if g.window != nil { SDL.DestroyWindow(g.window) }
	if !g.headless { SDL.Quit() }
}

// ---------------- textures ----------------

load_texture :: proc(path: string) -> ^Texture {
	p := normalize_path(path)
	if t, ok := g.textures[p]; ok { return t }
	// NOTE: `p` lives in the temp allocator; the cache key must be the cloned `tex.path` below
	tex := new(Texture)
	tex.path = strings.clone(p)
	if !texture_fill(tex) { delete(tex.path); free(tex); return nil }
	g.textures[tex.path] = tex
	return tex
}

// (Re)loads the pixels of `tex` from the file for the current language. On failure the texture keeps what it had.
texture_fill :: proc(tex: ^Texture) -> bool {
	file := localized_path(tex.path)
	data, ok := vfs_read(file)
	if !ok { fmt.eprintfln("texture not found: %s", file); return false }
	defer vfs_release(data)
	w, h, ch: i32
	pixels := stbi.load_from_memory(raw_data(data), i32(len(data)), &w, &h, &ch, 4)
	if pixels == nil { fmt.eprintfln("cannot decode image: %s", file); return false }
	defer stbi.image_free(pixels)
	tex.size = {f32(w), f32(h)}
	if tex.file != file { delete(tex.file); tex.file = strings.clone(file) } // the cache of localized_path empties when the language changes
	image3_free(tex.image3)
	tex.image3, tex.no_image3 = nil, false
	if !g.headless {
		surf := SDL.CreateRGBSurfaceWithFormatFrom(pixels, w, h, 32, w * 4, u32(SDL.PixelFormatEnum.RGBA32))
		if surf != nil {
			if tex.handle != nil { SDL.DestroyTexture(tex.handle) }
			tex.handle = SDL.CreateTextureFromSurface(g.renderer, surf)
			SDL.FreeSurface(surf)
		}
	}
	return true
}

// ---------------- scenes ----------------
//
// .nscn format:
//   [Node2D] Main                  <- node line: [Type] Name (indent 4 spaces = child)
//       script = "main.ks"         <- property line: key = KScript expression
//       [Sprite2D] Player
//           position = Vec2(100, 80)
//           texture = "player.png"

Scene_Line :: struct { indent: int, text: string, num: int }

load_scene :: proc(path: string) -> (root: ^Node, err: string) {
	src, ok := vfs_read_string(path)
	if !ok { return nil, fmt.aprintf("scene not found: %s", path) }
	// parse_scene copies everything it keeps (names, properties are evaluated immediately): the text is temporary
	defer vfs_release(transmute([]byte)src)
	return parse_scene(src, path)
}

parse_scene :: proc(src, path: string) -> (root: ^Node, err: string) {

	stack: [dynamic]^Node
	defer delete(stack)
	num := 0
	text := src
	for line in strings.split_lines_iterator(&text) {
		num += 1
		stripped := strings.trim_right_space(line)
		body := strings.trim_left_space(stripped)
		if body == "" || body[0] == '#' { continue }
		indent := 0
		for c in stripped { if c == ' ' { indent += 1 } else if c == '\t' { indent += 4 } else { break } }
		depth := indent / 4

		if body[0] == '[' {
			close := strings.index_byte(body, ']')
			if close < 0 { return nil, fmt.aprintf("%s:%d: missing ']'", path, num) }
			type_name := strings.trim_space(body[1:close])
			name := strings.trim_space(body[close + 1:])
			kind, kok := node_kind_from_name(type_name)
			if !kok {
				hint := kind_hint(type_name)
				return nil, fmt.aprintf("%s:%d: unknown node type '%s'%s%s", path, num, type_name, hint != "" ? " -> try " : "", hint)
			}
			n := node_new(kind, name)
			if depth > len(stack) { return nil, fmt.aprintf("%s:%d: bad indentation", path, num) }
			resize(&stack, depth)
			if depth == 0 {
				if root != nil { return nil, fmt.aprintf("%s:%d: scene already has a root node", path, num) }
				root = n
			} else {
				node_add_child(stack[depth - 1], n)
			}
			append(&stack, n)
		} else {
			if len(stack) == 0 { return nil, fmt.aprintf("%s:%d: property before any node", path, num) }
			eq := strings.index_byte(body, '=')
			if eq < 0 { return nil, fmt.aprintf("%s:%d: expected 'key = value'", path, num) }
			key := strings.trim_space(body[:eq])
			expr := strings.trim_space(body[eq + 1:])
			n := stack[len(stack) - 1]
			if perr := set_scene_property(n, key, expr); perr != "" {
				return nil, fmt.aprintf("%s:%d: %s", path, num, perr)
			}
		}
	}
	if root == nil { return nil, fmt.aprintf("%s: empty scene", path) }
	return root, ""
}

set_scene_property :: proc(n: ^Node, key, expr: string) -> string {
	v, err := ks.eval_expression(&g.interp, expr)
	if err != "" { return err }
	if key == "script" {
		path, ok := v.(string)
		if !ok { return "script must be a path string" }
		return attach_script(n, path)
	}
	if !node_set_prop(&n.native, key, v) {
		if n.script_path != "" { // an @export variable of the attached script
			if script, ok := g.interp.scripts[normalize_path(n.script_path)]; ok {
				if _, is_export := ks.export_type(script, key); is_export {
					if n.script_vars == nil { n.script_vars = make(map[string]string) }
					if old, had := n.script_vars[key]; had { delete(old); n.script_vars[key] = strings.clone(expr) } else { n.script_vars[strings.clone(key)] = strings.clone(expr) }
					if inst := n.native.instance; inst != nil {
						if msg, _ := ks.set_export(&g.interp, inst, key, v); msg != "" { return msg }
					}
					return ""
				}
				return fmt.aprintf("'%s' is not an @export variable of %s", key, n.script_path)
			}
		}
		return fmt.aprintf("cannot set '%s' on %s", key, NODE_KIND_NAMES[n.kind])
	}
	return ""
}

attach_script :: proc(n: ^Node, path: string) -> string {
	script, cached := g.interp.scripts[normalize_path(path)]
	if !cached || g.edit_mode { // the editor always recompiles: the file may have changed on disk
		src, ok := vfs_read_string(path)
		if !ok { return fmt.aprintf("script not found: %s", path) }
		s, err := ks.compile(&g.interp, src, normalize_path(path))
		vfs_release(transmute([]byte)src)
		if err != "" { return err }
		script = s
	}
	n.script_path = strings.clone(path)
	if !g.edit_mode { ks.instantiate(&g.interp, script, &n.native) }
	return ""
}

change_scene :: proc(path: string) -> bool {
	scene, err := load_scene(path)
	if err != "" { fmt.eprintln("error:", err); return false }
	for i := len(g.root.children) - 1; i >= 0; i -= 1 { if c := g.root.children[i]; !c.autoload { node_destroy(c) } }
	node_add_child(g.root, scene)
	g.game_paused = false
	return true
}

valid_global_name :: proc(s: string) -> bool {
	if s == "" || (s[0] >= '0' && s[0] <= '9') { return false }
	for c in transmute([]u8)s { if !(c == '_' || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9')) { return false } }
	return true
}

// Names a project must not reuse for an autoload: the engine's own globals, node classes and script keywords.
reserved_global :: proc(s: string) -> bool {
	for r in ([]string{"Input", "Game", "Flux", "Audio", "Save", "Locale", "Physics2D", "Physics3D", "Nuvia", "Color", "Vec2", "Vec3", "PI", "TAU", "INF", "self", "null", "true", "false"}) { if r == s { return true } }
	for k in Node_Kind { if NODE_KIND_NAMES[k] == s { return true } }
	return false
}

// Creates the project's autoloads (in file order) under the root. Each one is a global named after it: `Score.points`.
autoloads_start :: proc() {
	for a in g.project.autoloads {
		if !valid_global_name(a.name) || reserved_global(a.name) { fmt.eprintfln("error: autoload '%s': the name is not valid or is used by the engine", a.name); continue }
		n: ^Node
		if strings.has_suffix(a.path, ".nscn") {
			scene, err := load_scene(a.path)
			if err != "" { fmt.eprintfln("error: autoload %s: %s", a.name, err); continue }
			n = scene
			n.name = strings.clone(a.name)
		} else {
			n = node_new(.Node, a.name)
			if err := attach_script(n, a.path); err != "" { fmt.eprintfln("error: autoload %s: %s", a.name, err); continue }
		}
		n.autoload = true
		ks.set_global(&g.interp, a.name, &n.native)
		node_add_child(g.root, n)
	}
}

// ---------------- main loop ----------------

key_down :: proc(name: string) -> bool {
	sc := SDL.GetScancodeFromName(strings.clone_to_cstring(name, context.temp_allocator))
	return sc != .UNKNOWN && g.input.keys_now[sc]
}

Action_Binding :: struct { name: string, keys: []SDL.Scancode }
DEFAULT_ACTIONS :: [?]Action_Binding{
	{"ui_left",   {.LEFT, .A}},
	{"ui_right",  {.RIGHT, .D}},
	{"ui_up",     {.UP, .W}},
	{"ui_down",   {.DOWN, .S}},
	{"ui_accept", {.RETURN, .SPACE}},
	{"ui_cancel", {.ESCAPE}},
}

actions: [dynamic]Action_Binding

// Built-in ui_* actions, then the project's `input.<name>` lines: the same name replaces the default, a new name adds an action.
actions_setup :: proc(p: Project) {
	clear(&actions)
	for a in DEFAULT_ACTIONS { append(&actions, a) }
	for def in p.inputs {
		keys := make([dynamic]SDL.Scancode)
		for k in def.keys {
			if sc := input_code(k); sc != .UNKNOWN { append(&keys, sc) }
		}
		found := false
		for &a in actions { if a.name == def.name { a.keys = keys[:]; found = true } }
		if !found { append(&actions, Action_Binding{def.name, keys[:]}) }
	}
}

// The default keys of a built-in action (the editor shows them when the project does not override it).
default_action_keys :: proc(name: string) -> []string {
	for a in DEFAULT_ACTIONS {
		if a.name == name {
			out := make([dynamic]string, context.temp_allocator)
			for k in a.keys { append(&out, input_code_name(k)) }
			return out[:]
		}
	}
	return nil
}

// Is the action down now / was it down before? "Before" is the last frame, or the last step inside _physics_process.
action_state :: proc(name: string, before: bool) -> bool {
	in_ := &g.input
	if action_state_keys(name, before) { return true }
	if before { return virt_find(in_.in_physics ? in_.phys_virt_prev[:] : in_.virt_prev[:], name) >= VIRT_PRESS_THRESHOLD }
	return virt_find(in_.virt_now[:], name) >= VIRT_PRESS_THRESHOLD || in_.in_physics && virt_find(in_.phys_virt_tap[:], name) >= VIRT_PRESS_THRESHOLD
}

action_state_keys :: proc(name: string, before: bool) -> bool {
	in_ := &g.input
	table := !before ? &in_.keys_now : in_.in_physics ? &in_.phys_keys_prev : &in_.keys_prev
	tap := in_.in_physics && !before
	for a in actions {
		if a.name == name {
			for k in a.keys { if table[k] || tap && in_.phys_keys_tap[k] { return true } }
		}
	}
	if name == "click" {
		if before { return in_.in_physics ? in_.phys_mouse_prev : in_.mouse_prev }
		return in_.mouse_down || tap && in_.phys_mouse_tap
	}
	return false
}
action_down :: proc(name: string) -> bool { return action_state(name, false) }
action_just_pressed :: proc(name: string) -> bool { return action_state(name, false) && !action_state(name, true) }
action_just_released :: proc(name: string) -> bool { return !action_state(name, false) && action_state(name, true) }

// A physics step has seen the input: from now on it is "before".
phys_input_seen :: proc() {
	in_ := &g.input
	for k in 0 ..< len(in_.keys_now) { in_.phys_keys_prev[k] = in_.keys_now[k] || in_.phys_keys_tap[k] }
	in_.phys_mouse_prev = in_.mouse_down || in_.phys_mouse_tap
	in_.phys_virt_prev, in_.phys_virt_tap = in_.phys_virt_tap, in_.phys_virt_prev
	virt_add(&in_.phys_virt_prev, in_.virt_now[:])
	virt_clear(&in_.phys_virt_tap)
	in_.phys_keys_tap, in_.phys_mouse_tap = {}, false
}

// A frame without physics steps: keeps what is down for the next one.
phys_input_keep :: proc() {
	in_ := &g.input
	for k in 0 ..< len(in_.keys_now) { in_.phys_keys_tap[k] |= in_.keys_now[k] }
	in_.phys_mouse_tap |= in_.mouse_down
	virt_add(&in_.phys_virt_tap, in_.virt_now[:])
}

// IMPORTANT: once SDL_RenderSetLogicalSize is active, SDL's renderer event watcher rewrites every mouse event
// (x/y) and finger event (normalized x/y) IN PLACE into logical-viewport coordinates before we see them. Converting
// them again (RenderWindowToLogical) double-applies the letterbox: it is invisible when the window has the game's
// aspect ratio (desktop) but on a 19.5:9 phone it pushes touches away from the screen centre, so buttons only
// reacted on their outer half. Events are therefore used as delivered.
logical_size :: proc() -> Vec2 {
	if g.renderer != nil && !g.edit_mode { return {f32(g.project.width), f32(g.project.height)} }
	w, h: i32 = 1, 1
	if g.window != nil { SDL.GetWindowSize(g.window, &w, &h) }
	return {f32(w), f32(h)}
}

touch_slot :: proc(id: i64, create: bool) -> int {
	for &t, i in g.input.touches { if t.active && t.id == id { return i } }
	if !create { return -1 }
	for &t, i in g.input.touches { if !t.active { t = {active = true, id = id}; return i } }
	return -1
}

// A quick tap can go down and up between two polls. Reading only the final state would lose it, so such a press stays
// down for one whole frame and the release is applied by the next input_begin_frame. The same goes for fingers.
mouse_button :: proc(down: bool) {
	if down {
		g.input.mouse_down, g.input.mouse_fresh, g.input.mouse_lift = true, true, false
	} else if g.input.mouse_fresh {
		g.input.mouse_lift = true
	} else {
		g.input.mouse_down = false
	}
}

// Start of a frame, before its events: this frame's state becomes "previous" and delayed releases are applied.
input_begin_frame :: proc() {
	g.input.mouse_prev = g.input.mouse_down
	if g.input.mouse_lift { g.input.mouse_down = false }
	g.input.mouse_fresh, g.input.mouse_lift = false, false
	g.input.mouse_delta = {}
	for &t in g.input.touches {
		t.pressed, t.released = false, false
		if t.active && !t.down { t.active = false } // lifted last frame: free the slot
		if t.lift { t.down, t.released, t.lift = false, true, false }
	}
}

// Applies a finger event (normalized 0..1 window coordinates). The first finger also drives the mouse so
// every game that handles clicks works on touch screens without extra code.
input_finger :: proc(kind: SDL.EventType, id: i64, nx, ny: f32) {
	pos := Vec2{nx, ny} * logical_size()
	slot := touch_slot(id, kind == .FINGERDOWN)
	if slot < 0 { return }
	t := &g.input.touches[slot]
	t.pos = pos
	#partial switch kind {
	case .FINGERDOWN: t.down, t.pressed, t.lift = true, true, false
	case .FINGERUP:
		if t.pressed { t.lift = true } else { t.down, t.released = false, true }
	}
	if slot == 0 {
		g.input.mouse_pos = pos
		if kind != .FINGERMOTION { mouse_button(kind == .FINGERDOWN) }
	}
}

poll_events :: proc() {
	g.input.keys_prev = g.input.keys_now
	virt_rotate()
	input_begin_frame()
	e: SDL.Event
	for SDL.PollEvent(&e) {
		if konsole_event(&e) { continue }
		#partial switch e.type {
		case .QUIT: g.running = false
		case .APP_DIDENTERBACKGROUND: g.paused = true; audio_pause(true); save_write() // the system may close it without a word
		case .APP_DIDENTERFOREGROUND: g.paused = false; audio_pause(false)
		case .APP_TERMINATING: g.running = false; save_write()
		case .KEYDOWN:
			// Ctrl+Alt+L: next language (then the pseudo-language xx). Only while developing: a game exported with a pack ignores it.
			if e.key.keysym.sym == .L && .LCTRL in e.key.keysym.mod && .LALT in e.key.keysym.mod && vfs.pack == nil && !g.edit_mode {
				codes := i18n.codes
				if len(codes) > 0 {
					next := codes[0]
					if i18n.locale == PSEUDO_LOCALE { next = codes[0] } else {
						for c, i in codes { if c == i18n.locale { next = i + 1 < len(codes) ? codes[i + 1] : PSEUDO_LOCALE } }
					}
					i18n_set_locale(next)
					fmt.printfln("[language] %s", next)
				}
			}
		case .CONTROLLERDEVICEADDED:   pad_added(e.cdevice.which)
		case .CONTROLLERDEVICEREMOVED: pad_removed(e.cdevice.which)
		case .MOUSEBUTTONDOWN: if e.button.button == SDL.BUTTON_LEFT { mouse_button(true) }
		case .MOUSEBUTTONUP:   if e.button.button == SDL.BUTTON_LEFT { mouse_button(false) }
		case .MOUSEMOTION:
			g.input.mouse_pos = {f32(e.motion.x), f32(e.motion.y)}
			g.input.mouse_delta += {f32(e.motion.xrel), f32(e.motion.yrel)}
		case .FINGERDOWN, .FINGERUP, .FINGERMOTION:
			input_finger(e.type, i64(e.tfinger.fingerId), e.tfinger.x, e.tfinger.y)
		}
	}
	state := SDL.GetKeyboardState(nil)
	for i in 0 ..< int(SDL.NUM_SCANCODES) { g.input.keys_now[i] = state[i] != 0 && !kon.open }
	pads_poll(&g.input.keys_now, kon.open)
	if kon.open { g.input.mouse_down = false }
}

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

// Visits the tree in draw/process order (depth first).
walk_tree :: proc(n: ^Node, visit: proc(n: ^Node, data: rawptr), data: rawptr) {
	visit(n, data)
	for i := 0; i < len(n.children); i += 1 { walk_tree(n.children[i], visit, data) }
}

// While Game.paused, a node goes on only if it or something above it has while_paused.
goes_on :: proc(n: ^Node) -> bool {
	if !g.game_paused { return true }
	for p := n; p != nil; p = p.parent { if p.while_paused { return true } }
	return false
}

Delta_Ctx :: struct { delta: f64 }

call_process :: proc(n: ^Node, data: rawptr) {
	if n.freed || n.native.instance == nil { return }
	if !goes_on(n) { return }
	ctx := cast(^Delta_Ctx)data
	ks.call_method(&g.interp, n.native.instance, "_process", ctx.delta)
}
call_physics :: proc(n: ^Node, data: rawptr) {
	if n.freed || n.native.instance == nil { return }
	ctx := cast(^Delta_Ctx)data
	ks.call_method(&g.interp, n.native.instance, "_physics_process", ctx.delta)
}

flush_freed :: proc(n: ^Node) {
	for i := len(n.children) - 1; i >= 0; i -= 1 {
		c := n.children[i]
		if c.freed { node_destroy(c) } else { flush_freed(c) }
	}
}

// Advance the simulation by `dt` seconds (also used by headless tests).
step :: proc(dt: f64, accum: ^f64) {
	save_update(dt)
	if !g.game_paused { g.time += dt }
	if g.pending_scene != "" {
		p := g.pending_scene
		g.pending_scene = ""
		change_scene(p)
	}
	if !g.edit_mode { controls_update() }
	if g.game_paused { // what is pressed meanwhile (the button that ends the pause) is not a new press for the physics
		phys_input_seen()
	} else { accum^ += dt }
	phys_dt := 1.0 / f64(PHYSICS_FPS)
	steps := 0
	for accum^ >= phys_dt && steps < 5 { // cap avoids spiral of death
		ctx := Delta_Ctx{phys_dt}
		physics2d_prepare()
		g.input.in_physics = true
		walk_tree(g.root, call_physics, &ctx)
		g.input.in_physics = false
		phys_input_seen()
		physics2d_step(f32(phys_dt))
		physics3d_step(f32(phys_dt))
		update_zones()
		update_zones2d()
		accum^ -= phys_dt
		steps += 1
	}
	if steps == 5 { accum^ = 0 }
	if steps == 0 && !g.game_paused { phys_input_keep() }
	ctx := Delta_Ctx{dt}
	walk_tree(g.root, call_process, &ctx)
	update_tweens(dt)
	update_fluxes(dt)
	update_animations(dt)
	flush_freed(g.root)
	if ks.gc_should_collect() { ks.gc_collect(&g.interp) } // safe point: no script is running
}

run :: proc() {
	debug_load_breaks() // before any script runs, so a breakpoint in _ready works
	autoloads_start()
	if !change_scene(g.project.main_scene) { return }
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
		dt := min(f64(now - last) / freq, 0.25)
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
		free_all(context.temp_allocator)
	}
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

// ---------------- rendering ----------------

Draw_Item :: struct { node: ^Node, z: int, order: int }

collect_draw :: proc(n: ^Node, items: ^[dynamic]Draw_Item, parent_visible: bool) {
	vis := parent_visible && n.visible && !n.freed
	if !vis { return }
	if is_sprite(n) || n.kind == .ColorRect || n.kind == .Label || n.kind == .TileMap || (n.kind == .Shape2D && n.color.a > 0) {
		append(items, Draw_Item{n, n.z_index, len(items)})
	}
	for c in n.children { collect_draw(c, items, vis) }
}

find_camera :: proc(n: ^Node) -> ^Node {
	if n.kind == .Camera2D { return n }
	for c in n.children { if cam := find_camera(c); cam != nil { return cam } }
	return nil
}

render :: proc() {
	if g.renderer == nil { return }
	SDL.SetRenderDrawColor(g.renderer, 24, 26, 33, 255)
	SDL.RenderClear(g.renderer)

	if cam3 := find_camera3d(); cam3 != nil { // the 3D layer sits under everything 2D (UI, HUD, sprites)
		render_3d(cam3, nil, int(g.view_size.x), int(g.view_size.y), g.render_scale)
	}
	view := TRANSFORM_IDENTITY
	if cam := find_camera(g.root); cam != nil {
		ct := node_global_transform(cam)
		z := max(cam.zoom, 0.01)
		// view = scale(zoom) * translate(-cam_pos) then centre on screen
		view = Transform2D{x = {z, 0}, y = {0, z}, o = g.view_size * 0.5 - ct.o * z}
	}
	render_world(view, TRANSFORM_IDENTITY) // controls are screen-space: the camera does not move them
	konsole_draw()
	SDL.RenderPresent(g.renderer)
}

// Draws the node tree with `view` (world -> screen). Used by the game and by the editor viewport.
render_world :: proc(view: Transform2D, ui_view: Maybe(Transform2D) = nil) {
	items := make([dynamic]Draw_Item, context.temp_allocator)
	collect_draw(g.root, &items, true)
	slice.stable_sort_by(items[:], proc(a, b: Draw_Item) -> bool { return a.z < b.z })

	for it in items {
		n := it.node
		t := transform_mul(view, node_global_transform(n))
		if n.kind == .TileMap { tm_draw(t, n); continue }
		if n.kind == .Shape2D { draw_outline(t, n); continue }
		if n.kind == .Label {
			if n.text != "" {
				f := get_font(n.font_path, n.font_size)
				draw_layout(t, f, layout_text(f, display_text(n), n.align, n.size.x), n.color)
			}
			continue
		}
		size: Vec2
		tex: ^Texture
		uv := [2]Vec2{{0, 0}, {1, 1}}
		if is_sprite(n) {
			tex = n.texture
			if tex == nil { continue }
			size = sprite_cell_size(n)
			uv = sprite_uv(n)
		} else {
			size = n.size
		}
		if n.kind == .ColorRect && n.outline == .Circle { // a "circle" ColorRect draws as a disc
			draw_disc(t, y_up() ? Vec2{size.x * 0.5, -size.y * 0.5} : size * 0.5, max(size.x, size.y) * 0.5, n.color)
			continue
		}
		off := is_sprite(n) && n.centered ? -size * 0.5 : Vec2{0, 0}
		if y_up() && !(is_sprite(n) && n.centered) { off.y -= size.y } // with an upward axis a rectangle grows up from its position
		draw_quad(t, off, size, n.color, tex, uv)
	}
	draw_controls(ui_view.? or_else view)
}

draw_quad :: proc(t: Transform2D, off, size: Vec2, c: Color, tex: ^Texture, uv := [2]Vec2{{0, 0}, {1, 1}}) {
	corners := [4]Vec2{off, off + {size.x, 0}, off + size, off + {0, size.y}}
	uvs := [4]SDL.FPoint{{uv[0].x, uv[0].y}, {uv[1].x, uv[0].y}, {uv[1].x, uv[1].y}, {uv[0].x, uv[1].y}}
	col := SDL.Color{u8(clamp(c.r, 0, 1) * 255), u8(clamp(c.g, 0, 1) * 255), u8(clamp(c.b, 0, 1) * 255), u8(clamp(c.a, 0, 1) * 255)}
	verts: [4]SDL.Vertex
	for i in 0 ..< 4 {
		p := transform_xform(t, corners[i])
		verts[i] = SDL.Vertex{position = {p.x, p.y}, color = col, tex_coord = uvs[i]}
	}
	indices := [6]i32{0, 1, 2, 0, 2, 3}
	handle: ^SDL.Texture = nil
	if tex != nil { handle = tex.handle }
	SDL.RenderGeometry(g.renderer, handle, &verts[0], 4, &indices[0], 6)
}

// Filled circle (a triangle fan) of `radius` around `center`, in the node's local space.
draw_disc :: proc(t: Transform2D, center: Vec2, radius: f32, c: Color) {
	SEG :: 32
	col := SDL.Color{u8(clamp(c.r, 0, 1) * 255), u8(clamp(c.g, 0, 1) * 255), u8(clamp(c.b, 0, 1) * 255), u8(clamp(c.a, 0, 1) * 255)}
	verts: [SEG + 1]SDL.Vertex
	p0 := transform_xform(t, center)
	verts[0] = SDL.Vertex{position = {p0.x, p0.y}, color = col}
	for i in 0 ..< SEG {
		a := f32(i) / SEG * 2 * math.PI
		p := transform_xform(t, center + Vec2{math.cos(a), math.sin(a)} * radius)
		verts[i + 1] = SDL.Vertex{position = {p.x, p.y}, color = col}
	}
	idx: [SEG * 3]i32
	for i in 0 ..< SEG {
		idx[i * 3], idx[i * 3 + 1], idx[i * 3 + 2] = 0, i32(i + 1), i32((i + 1) % SEG + 1)
	}
	SDL.RenderGeometry(g.renderer, nil, &verts[0], SEG + 1, &idx[0], SEG * 3)
}

atan2_impl :: proc(y, x: f32) -> f32 { return math.atan2(y, x) }

// Saves the current render target as a PNG (what the player would see).
save_screenshot :: proc(path: string) -> bool {
	w, h: i32
	SDL.GetRendererOutputSize(g.renderer, &w, &h)
	pix := make([]byte, int(w) * int(h) * 4, context.temp_allocator)
	SDL.RenderReadPixels(g.renderer, nil, u32(SDL.PixelFormatEnum.ABGR8888), raw_data(pix), w * 4)
	for i in 0 ..< int(w) * int(h) { pix[i * 4 + 3] = 255 }
	return stbi.write_png(strings.clone_to_cstring(path, context.temp_allocator), w, h, 4, raw_data(pix), c.ptrdiff_t(w) * 4) != 0
}
