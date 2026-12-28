package engine

import "core:fmt"
import "core:mem"
import "core:simd"
import "core:strings"
import gl "vendor:OpenGL"
import SDL "vendor:sdl2"

// The 3D view drawn by the graphics card (docs/RENDER.md). It takes the same `Render_Scene` as the software renderer and uses the
// same formulas (light and fog in the corners, toon bands, the sky as a rectangle at the back), so both look alike.
//
// It is drawn in a framebuffer of ours, with 4 samples per pixel when it can. Whose is the card?
//  - Of SDL, when it draws the 2D with OpenGL: in a game with `renderer = "gl"`, that asks it to, and in the editor on Linux. What SDL has
//    waiting is sent, the scene ends in a texture of SDL that is shown like any other, and what was touched of the state of GL is left as
//    it was: the 2D does not notice.
//  - Otherwise ours, in the editor and in the tests: on Windows the 2D of the editor goes with Direct3D, and nothing else depends on
//    OpenGL. There is a window that nobody sees, and the image comes back to memory to be shown.
//
// Where it has been verified: docs/RENDER.md.

// What is in the graphics card says for which opening of it: when everything is lost (renderer_again), it is made again on its
// next use, and a name of before is never used for something else.
GL_Mesh  :: struct { vbo, ebo: u32, count: i32, opening: int }
GL_Image :: struct { name: u32, opening: int }
@(private = "file") gl_opening: int

GL_Locs :: struct {
	model, nrm, vp, campos, back, color, sun_dir, sun_col, sky_top, sky_bot, ambient, fog, bands, glow: i32,
	sky_top2, sky_bot2: i32,
	sh_right, sh_up, sh_dir, sh_org, sh_tex, sh_push, sh_cut, sh_map, sh_info: i32, // light3d.odin
	lamp_pos, lamp_col, lamps: i32,
	lamp_map, lamp_info, l_model, l_vp, l_reach: i32, // lamp shadows
	tex, tex_on, repeat: i32,
	d_model, d_right, d_up, d_dir, d_org, d_tex, d_range: i32, // shadow map pass
	dot_shape, dot_tex: i32, // particles
}

GLR :: struct {
	tried, ok: bool,
	window: ^SDL.Window, ctx: SDL.GLContext, // ours; nil = the ones of SDL
	prog, sky_prog, depth_prog, lamp_prog, dot_prog: u32,
	lm_fbo, lm_tex, lm_rb: u32, // maps of the lamps: 2 x 2 blocks of 3 x 2 faces
	lm_bad: bool,
	sh_fbo, sh_tex, sh_rb: u32, // shadow map: heights packed in RGBA8, so that it works on OpenGL ES 2 too
	sh_bad: bool,
	es2: bool,          // OpenGL ES 2: no multisampling, 16-bit depth
	depth_format: u32,
	loc: GL_Locs,
	max_tex: i32,
	sky_vbo: u32,
	dot_vbo, dot_ebo: u32, // the particles of a frame; the triangles of so many squares
	dot_room: int,
	// offscreen target (resized on demand)
	w, h: int,
	samples: i32,
	no_msaa: bool,      // this GPU cannot
	fbo_ms, rb_color, rb_depth: u32,
	fbo_res, rb_res, rb_depth_res: u32,
	pbo: u32,          // gl_bring()
	tex: ^SDL.Texture, // what is shown: the result is drawn into it or, with a context of ours, copied
}
@(private) glr: GLR

// Desktop GL 2.1+ (compatibility context) uses GLSL 1.20; Android uses OpenGL ES 2/3 with GLSL ES 1.00 (same code, + precision).
// LAMPS: how many times the loop of the lamps goes round. ES only knows loops of a fixed length; a desktop card that is told so writes
// all of it eight times over, and takes a quarter of a second to start instead of a few hundredths.
when ODIN_PLATFORM_SUBTARGET == .Android {
	GLSL_HEADER :: "#version 100\nprecision highp float;\n#define LAMPS 8\n"
} else {
	GLSL_HEADER :: "#version 120\n#define LAMPS int(u_lamps)\n"
}

VERT_SRC :: `attribute vec3 a_pos; attribute vec3 a_nrm; attribute vec2 a_uv;
uniform mat4 u_model; uniform mat3 u_nrm; uniform mat4 u_vp;
uniform vec3 u_campos; uniform vec3 u_back;
uniform vec3 u_color, u_sun_dir, u_sun_col, u_sky_top, u_sky_bot;
uniform float u_ambient, u_fog, u_bands, u_glow;
uniform vec3 u_sh_right, u_sh_up, u_sh_dir, u_sh_org, u_sh_tex;
uniform float u_sh_push, u_sh_cut;
uniform vec2 u_repeat;
varying vec2 v_uv;
varying vec3 v_col;
varying vec4 v_sh;
varying vec3 v_wp, v_nw;
varying vec2 v_keep;
void main() {
	v_uv = a_uv * u_repeat;
	vec4 wp = u_model * vec4(a_pos, 1.0);
	vec3 nw = normalize(u_nrm * a_nrm);
	float facing = dot(nw, u_sun_dir);
	float t = facing * 0.5 + 0.5;
	t *= t;
	if (u_bands > 0.5) {
		float b = t * u_bands;
		float fl = floor(b);
		float fr = clamp((b - fl - 0.35) / 0.3, 0.0, 1.0);
		t = (fl + fr * fr * (3.0 - 2.0 * fr)) / u_bands;
	}
	vec3 hemi = u_sky_bot + (u_sky_top - u_sky_bot) * (nw.y * 0.5 + 0.5);
	vec3 lit = u_color * (hemi * u_ambient + u_sun_col * t + u_glow);
	float vz = -dot(wp.xyz - u_campos, u_back);
	float fogf = clamp(1.0 - exp(-u_fog * max(vz, 0.0)), 0.0, 1.0);
	v_col = mix(lit, u_sky_bot, fogf);
	v_wp = wp.xyz;
	v_nw = nw;
	v_keep = vec2(1.0 - fogf, vz);
	float weight = clamp(facing / 0.35, 0.0, 1.0);
	vec3 q = wp.xyz + nw * u_sh_push;
	v_sh = vec4(vec3(dot(q, u_sh_right), dot(q, u_sh_up), dot(q, u_sh_dir)) * u_sh_tex + u_sh_org, t * weight * weight * (3.0 - 2.0 * weight) * u_sh_cut * (1.0 - fogf));
	gl_Position = u_vp * wp;
}
`
FRAG_SRC :: `varying vec3 v_col;
varying vec4 v_sh;
varying vec3 v_wp, v_nw;
varying vec2 v_keep;
uniform vec3 u_color, u_sun_col;
uniform float u_bands;
uniform sampler2D u_sh_map;
uniform vec3 u_sh_info; // texels per side (0 = no shadows), 1 / that, how far shadows reach
uniform vec4 u_lamp_pos[8]; // w = 1 / reach^2
uniform vec4 u_lamp_col[8]; // w = which map + how dark its shadows are; negative = no shadows
uniform sampler2D u_lamp_map;
uniform vec3 u_lamp_info; // texels per side of a face, 1 / width and 1 / height of all the maps
uniform float u_lamps;
varying vec2 v_uv;
uniform vec3 u_sky_bot;
uniform sampler2D u_tex;
uniform float u_tex_on; // 0 = plain colour, 1 = picture, 2 = picture with holes
float covers(vec2 texel, float h) {
	vec4 p = texture2D(u_sh_map, (texel + 0.5) * u_sh_info.y);
	float d = dot(p, vec4(1.0, 1.0 / 255.0, 1.0 / 65025.0, 1.0 / 16581375.0));
	return d > 0.01 && d > h ? 1.0 : 0.0; // 0 = no caster there
}
float blocks(vec2 texel, float h) {
	vec4 p = texture2D(u_lamp_map, (texel + 0.5) * u_lamp_info.yz);
	float d = dot(p, vec4(1.0, 1.0 / 255.0, 1.0 / 65025.0, 1.0 / 16581375.0));
	return d > h ? 1.0 : 0.0;
}
// lamp_shadow() of light3d.odin. d = from the lamp to the point
float lamp_shadow(vec3 d, vec3 n, float facing, float map, float reach) {
	float w = clamp(facing / 0.15, 0.0, 1.0);
	if (map < 0.0 || w <= 0.0) return 0.0;
	float inner = u_lamp_info.x - 2.0;
	vec3 a = abs(d);
	d += n * (max(a.x, max(a.y, a.z)) * 4.0 / inner);
	a = abs(d);
	float m; vec2 q; vec2 face;
	if (a.x >= a.y && a.x >= a.z) { m = a.x; q = vec2(d.x > 0.0 ? d.z : -d.z, d.y); face = vec2(d.x > 0.0 ? 0.0 : 1.0, 0.0); }
	else if (a.y >= a.z) { m = a.y; q = vec2(d.x, d.y > 0.0 ? d.z : -d.z); face = d.y > 0.0 ? vec2(2.0, 0.0) : vec2(0.0, 1.0); }
	else { m = a.z; q = vec2(d.z > 0.0 ? -d.x : d.x, d.y); face = vec2(d.z > 0.0 ? 1.0 : 2.0, 1.0); }
	if (m < 0.03) return 0.0;
	float slot = floor(map);
	vec2 first = (face + vec2(3.0 * mod(slot, 2.0), 2.0 * floor(slot * 0.5))) * u_lamp_info.x;
	vec2 at = (q * inner / m + u_lamp_info.x) * 0.5 - 0.5;
	vec2 i = floor(at);
	vec2 f = at - i;
	i += first;
	float h = max(1.0 - m * (1.0 - 1.0 / inner) / reach, 0.004);
	float s = mix(mix(blocks(i, h), blocks(i + vec2(1.0, 0.0), h), f.x), mix(blocks(i + vec2(0.0, 1.0), h), blocks(i + vec2(1.0, 1.0), h), f.x), f.y);
	return s * w * w * (3.0 - 2.0 * w) * (map - slot) / 0.99;
}
float bands(float t) {
	if (u_bands < 0.5) return t;
	float b = t * u_bands;
	float fl = floor(b);
	float fr = clamp((b - fl - 0.35) / 0.3, 0.0, 1.0);
	return (fl + fr * fr * (3.0 - 2.0 * fr)) / u_bands;
}
void main() {
	vec4 pic = vec4(1.0);
	if (u_tex_on > 0.5) pic = texture2D(u_tex, v_uv);
	if (u_tex_on > 1.5 && pic.a < 0.5) discard;
	vec3 col = v_col;
	vec2 at = v_sh.xy - 0.5;
	if (u_sh_info.x > 0.0 && v_sh.w > 0.002 && v_keep.y < u_sh_info.z && at.x >= 0.0 && at.y >= 0.0 && at.x < u_sh_info.x - 1.0 && at.y < u_sh_info.x - 1.0) {
		vec2 i = floor(at);
		vec2 f = at - i;
		float s = mix(mix(covers(i, v_sh.z), covers(i + vec2(1.0, 0.0), v_sh.z), f.x), mix(covers(i + vec2(0.0, 1.0), v_sh.z), covers(i + vec2(1.0, 1.0), v_sh.z), f.x), f.y);
		col -= u_color * u_sun_col * (s * v_sh.w * min((1.0 - v_keep.y / u_sh_info.z) / 0.2, 1.0));
	}
	vec3 sum = vec3(0.0);
	for (int k = 0; k < LAMPS; k++) {
		if (float(k) >= u_lamps) break;
		vec3 l = u_lamp_pos[k].xyz - v_wp;
		float d2 = dot(l, l);
		float a = max(1.0 - d2 * u_lamp_pos[k].w, 0.0);
		float facing = dot(v_nw, l) / sqrt(max(d2, 1e-8));
		float t = max(facing * 0.75 + 0.25, 0.0);
		float b = bands(t * a * a);
		if (b > 0.002) sum += u_lamp_col[k].rgb * b * (1.0 - lamp_shadow(-l, v_nw, facing, u_lamp_col[k].w, 1.0 / sqrt(u_lamp_pos[k].w)));
	}
	col += u_color * sum * v_keep.x;
	if (u_tex_on > 0.5) { // the picture colours the light, not the fog
		vec3 fog = u_sky_bot * (1.0 - v_keep.x);
		col = (col - fog) * pic.rgb + fog;
	}
	gl_FragColor = vec4(col, 1.0);
}
`
// Shadow map: the scene seen from the sun, writing heights. 0 = nothing there.
DEPTH_VERT :: `attribute vec3 a_pos;
uniform mat4 u_model;
uniform vec3 u_sh_right, u_sh_up, u_sh_dir, u_sh_org, u_sh_tex;
uniform vec2 u_range;
varying float v_h;
void main() {
	vec3 w = (u_model * vec4(a_pos, 1.0)).xyz;
	vec3 c = vec3(dot(w, u_sh_right), dot(w, u_sh_up), dot(w, u_sh_dir)) * u_sh_tex + u_sh_org;
	v_h = c.z;
	gl_Position = vec4(c.xy * u_range.x * 2.0 - 1.0, 1.0 - 2.0 * c.z, 1.0);
}
`
DEPTH_FRAG :: `varying float v_h;
void main() {
	vec4 p = fract(clamp(v_h, 0.0, 0.9999) * vec4(1.0, 255.0, 65025.0, 16581375.0));
	gl_FragColor = p - p.yzww * vec4(1.0 / 255.0, 1.0 / 255.0, 1.0 / 255.0, 0.0);
}
`
// One face of the map of a lamp: 1 = at the lamp, 0 = out of its reach or nothing there.
LAMP_VERT :: `attribute vec3 a_pos;
uniform mat4 u_model, u_vp;
varying float v_m;
void main() { gl_Position = u_vp * (u_model * vec4(a_pos, 1.0)); v_m = gl_Position.w; }
`
LAMP_FRAG :: `varying float v_m;
uniform float u_reach;
void main() {
	vec4 p = fract(clamp(1.0 - v_m / u_reach, 0.0, 0.9999) * vec4(1.0, 255.0, 65025.0, 16581375.0));
	gl_FragColor = p - p.yzww * vec4(1.0 / 255.0, 1.0 / 255.0, 1.0 / 255.0, 0.0);
}
`
SKY_VERT :: `attribute vec2 a_p;
varying float v_t;
void main() { v_t = (1.0 - a_p.y) * 0.5; gl_Position = vec4(a_p, 0.0, 1.0); }
`
SKY_FRAG :: `uniform vec3 u_sky_top, u_sky_bot;
varying float v_t;
void main() {
	float s = v_t * v_t * (3.0 - 2.0 * v_t);
	gl_FragColor = vec4(mix(u_sky_top, u_sky_bot, s), 1.0);
}
`

// The particles (particles3d.odin). Each corner brings its place in the image; a_uv = where it is in the square, from -1 to 1, and in the picture.
DOT_VERT :: `attribute vec4 a_pos; attribute vec4 a_nrm; attribute vec4 a_uv;
varying vec4 v_color, v_at;
varying float v_edge;
void main() { v_color = a_nrm; v_at = a_uv; v_edge = a_pos.w; gl_Position = vec4(a_pos.xyz, 1.0); }
`
DOT_FRAG :: `varying vec4 v_color, v_at;
varying float v_edge;
uniform float u_shape; // 0 = soft, 1 = circle, 2 = box, 3 = picture
uniform sampler2D u_tex;
void main() {
	float left = 1.0 - dot(v_at.xy, v_at.xy);
	vec4 p = vec4(1.0);
	if (u_shape < 0.5) { left = max(left, 0.0); p.a = left * left; }
	else if (u_shape < 1.5) p.a = clamp(left * v_edge, 0.0, 1.0);
	else if (u_shape > 2.5) p = texture2D(u_tex, v_at.zw);
	gl_FragColor = vec4(v_color.rgb * p.rgb, v_color.a) * p.a;
}
`

// OpenGL ES only has the float version; desktop GL only has the double one before 4.1.
when ODIN_PLATFORM_SUBTARGET == .Android {
	@(private) gles_clear_depthf: proc "c" (d: f32)
	@(private) gl_clear_depth :: proc() { if gles_clear_depthf != nil { gles_clear_depthf(1) } }
	// SDL's GLES2 renderer swaps red and blue when it shows an ARGB texture; this one is shown as it is
	GL_TEX_FORMAT :: SDL.PixelFormatEnum.ABGR8888
} else {
	@(private) gl_clear_depth :: proc() { gl.ClearDepth(1) }
	GL_TEX_FORMAT :: SDL.PixelFormatEnum.ARGB8888
}

@(private)
gl_compile :: proc(vs, fs: string) -> (prog: u32, ok: bool) {
	build :: proc(kind: u32, src: string) -> (u32, bool) {
		sh := gl.CreateShader(kind)
		full := fmt.tprintf("%s%s", GLSL_HEADER, src)
		csrc := strings.clone_to_cstring(full, context.temp_allocator)
		n := i32(len(full))
		gl.ShaderSource(sh, 1, &csrc, &n)
		gl.CompileShader(sh)
		okv: i32
		gl.GetShaderiv(sh, gl.COMPILE_STATUS, &okv)
		if okv == 0 {
			buf: [1024]u8
			ln: i32
			gl.GetShaderInfoLog(sh, 1024, &ln, raw_data(buf[:]))
			fmt.eprintfln("gl: shader error: %s", string(buf[:ln]))
			return 0, false
		}
		return sh, true
	}
	v, ok1 := build(gl.VERTEX_SHADER, vs)
	f, ok2 := build(gl.FRAGMENT_SHADER, fs)
	if !ok1 || !ok2 { return 0, false }
	prog = gl.CreateProgram()
	gl.AttachShader(prog, v); gl.AttachShader(prog, f)
	gl.BindAttribLocation(prog, 0, "a_pos"); gl.BindAttribLocation(prog, 1, "a_nrm"); gl.BindAttribLocation(prog, 2, "a_uv")
	gl.BindAttribLocation(prog, 0, "a_p")
	gl.LinkProgram(prog)
	okv: i32
	gl.GetProgramiv(prog, gl.LINK_STATUS, &okv)
	if okv == 0 { fmt.eprintln("gl: shader link failed"); return 0, false }
	return prog, true
}

// Opens a context of our own. Of the version that SDL asks for its 2D: it has GLSL 1.20 everywhere, also on macOS.
@(private = "file")
gl_open :: proc() -> bool {
	if SDL.InitSubSystem({.VIDEO}) != 0 { return false } // the tests have not
	SDL.GL_SetAttribute(.CONTEXT_PROFILE_MASK, 0)
	SDL.GL_SetAttribute(.CONTEXT_MAJOR_VERSION, 2)
	SDL.GL_SetAttribute(.CONTEXT_MINOR_VERSION, 1)
	glr.window = SDL.CreateWindow("Nuvia 3D", 0, 0, 16, 16, {.OPENGL, .HIDDEN})
	if glr.window == nil { return false }
	glr.ctx = SDL.GL_CreateContext(glr.window)
	return glr.ctx != nil
}

// Leaves the card, and forgets what it had: it is made again on its next use.
gl_close :: proc() {
	if glr.ctx != nil { SDL.GL_DeleteContext(glr.ctx) }
	if glr.window != nil { SDL.DestroyWindow(glr.window) }
	glr = {}
	gl_opening += 1
}

// What is done next is for our context, if there is one. SDL takes its own again by itself, before it does anything with it.
@(private = "file")
gl_here :: proc() -> bool { return glr.ctx == nil || SDL.GL_GetCurrentContext() == glr.ctx || SDL.GL_MakeCurrent(glr.window, glr.ctx) == 0 }

// Can the graphics card draw the 3D? The first time it gets ready, or says why it cannot.
gl_backend_ready :: proc() -> bool {
	if glr.tried { return glr.ok && gl_here() }
	ok := gl_start()
	if !ok { gl_close() } // no window is left behind
	glr.tried, glr.ok = true, ok
	return ok
}

@(private = "file")
gl_start :: proc() -> bool {
	info: SDL.RendererInfo
	if g.renderer == nil || SDL.GetRendererInfo(g.renderer, &info) != 0 || (string(info.name) != "opengl" && string(info.name) != "opengles2") || SDL.GL_GetCurrentContext() == nil {
		if !g.edit_mode && !g.headless { fmt.eprintln("note: renderer = \"gl\" needs SDL's OpenGL render driver, which is not active; using the software renderer"); return false }
		if !gl_open() { fmt.eprintfln("note: OpenGL cannot be opened (%s); using the software renderer", SDL.GetError()); return false }
	}
	gl.load_up_to(3, 3, SDL.gl_set_proc_address)
	when ODIN_PLATFORM_SUBTARGET == .Android { SDL.gl_set_proc_address(&gles_clear_depthf, "glClearDepthf") }
	if gl.CreateShader == nil || gl.GenFramebuffers == nil {
		fmt.eprintln("note: OpenGL 3.0 functions are missing; using the software renderer")
		return false
	}
	card := string(gl.GetString(gl.RENDERER))
	if g.backend == .Auto { // it may be there without a card, done by the processor: ours is faster
		for name in ([]string{"llvmpipe", "softpipe", "SwiftShader", "Software Rasterizer"}) { if strings.contains(card, name) { return false } }
	}
	version := string(gl.GetString(gl.VERSION))
	glr.es2 = strings.has_prefix(version, "OpenGL ES 2")
	glr.depth_format = glr.es2 ? gl.DEPTH_COMPONENT16 : gl.DEPTH_COMPONENT24
	var_prog, ok := gl_compile(VERT_SRC, FRAG_SRC)
	if !ok { return false }
	sky, ok2 := gl_compile(SKY_VERT, SKY_FRAG)
	if !ok2 { return false }
	dp, ok3 := gl_compile(DEPTH_VERT, DEPTH_FRAG)
	if !ok3 { return false }
	lm, ok4 := gl_compile(LAMP_VERT, LAMP_FRAG)
	if !ok4 { return false }
	dot, ok5 := gl_compile(DOT_VERT, DOT_FRAG)
	if !ok5 { return false }
	glr.prog, glr.sky_prog, glr.depth_prog, glr.lamp_prog, glr.dot_prog = var_prog, sky, dp, lm, dot
	u :: proc(p: u32, n: cstring) -> i32 { return gl.GetUniformLocation(p, n) }
	glr.loc = GL_Locs{
		model = u(var_prog, "u_model"), nrm = u(var_prog, "u_nrm"), vp = u(var_prog, "u_vp"), campos = u(var_prog, "u_campos"),
		back = u(var_prog, "u_back"), color = u(var_prog, "u_color"), sun_dir = u(var_prog, "u_sun_dir"), sun_col = u(var_prog, "u_sun_col"),
		sky_top = u(var_prog, "u_sky_top"), sky_bot = u(var_prog, "u_sky_bot"), ambient = u(var_prog, "u_ambient"), glow = u(var_prog, "u_glow"),
		fog = u(var_prog, "u_fog"), bands = u(var_prog, "u_bands"), sky_top2 = u(sky, "u_sky_top"), sky_bot2 = u(sky, "u_sky_bot"),
		sh_right = u(var_prog, "u_sh_right"), sh_up = u(var_prog, "u_sh_up"), sh_dir = u(var_prog, "u_sh_dir"), sh_org = u(var_prog, "u_sh_org"),
		sh_tex = u(var_prog, "u_sh_tex"), sh_push = u(var_prog, "u_sh_push"), sh_cut = u(var_prog, "u_sh_cut"), sh_map = u(var_prog, "u_sh_map"),
		sh_info = u(var_prog, "u_sh_info"), lamp_pos = u(var_prog, "u_lamp_pos"), lamp_col = u(var_prog, "u_lamp_col"), lamps = u(var_prog, "u_lamps"),
		lamp_map = u(var_prog, "u_lamp_map"), lamp_info = u(var_prog, "u_lamp_info"), l_model = u(lm, "u_model"), l_vp = u(lm, "u_vp"), l_reach = u(lm, "u_reach"),
		tex = u(var_prog, "u_tex"), tex_on = u(var_prog, "u_tex_on"), repeat = u(var_prog, "u_repeat"),
		d_model = u(dp, "u_model"), d_right = u(dp, "u_sh_right"), d_up = u(dp, "u_sh_up"), d_dir = u(dp, "u_sh_dir"), d_org = u(dp, "u_sh_org"),
		d_tex = u(dp, "u_sh_tex"), d_range = u(dp, "u_range"), dot_shape = u(dot, "u_shape"), dot_tex = u(dot, "u_tex"),
	}
	gl.GetIntegerv(gl.MAX_TEXTURE_SIZE, &glr.max_tex)
	quad := [8]f32{-1, -1, 1, -1, -1, 1, 1, 1}
	gl.GenBuffers(1, &glr.sky_vbo)
	gl.BindBuffer(gl.ARRAY_BUFFER, glr.sky_vbo)
	gl.BufferData(gl.ARRAY_BUFFER, size_of(quad), &quad[0], gl.STATIC_DRAW)
	gl.BindBuffer(gl.ARRAY_BUFFER, 0); gl.BindBuffer(gl.ELEMENT_ARRAY_BUFFER, 0)
	fmt.printfln("renderer: OpenGL (%s, %s)", card, version)
	return true
}

@(private)
gl_target :: proc(w, h: int, msaa: bool) {
	if glr.w == w && glr.h == h && (glr.samples > 0) == msaa && glr.fbo_res != 0 { return }
	if glr.fbo_res != 0 {
		if glr.fbo_ms != glr.fbo_res { gl.DeleteFramebuffers(1, &glr.fbo_ms); gl.DeleteRenderbuffers(1, &glr.rb_color); gl.DeleteRenderbuffers(1, &glr.rb_depth) }
		gl.DeleteFramebuffers(1, &glr.fbo_res); gl.DeleteRenderbuffers(1, &glr.rb_depth_res)
		if glr.rb_res != 0 { gl.DeleteRenderbuffers(1, &glr.rb_res); glr.rb_res = 0 }
	}
	glr.w, glr.h = w, h
	glr.samples = msaa ? 4 : 0
	// where the samples are put together
	gl.GenRenderbuffers(1, &glr.rb_depth_res)
	gl.BindRenderbuffer(gl.RENDERBUFFER, glr.rb_depth_res)
	gl.RenderbufferStorage(gl.RENDERBUFFER, glr.depth_format, i32(w), i32(h))
	if glr.ctx != nil {
		gl.GenRenderbuffers(1, &glr.rb_res)
		gl.BindRenderbuffer(gl.RENDERBUFFER, glr.rb_res)
		gl.RenderbufferStorage(gl.RENDERBUFFER, gl.RGBA8, i32(w), i32(h))
	}
	gl.GenFramebuffers(1, &glr.fbo_res)
	gl.BindFramebuffer(gl.FRAMEBUFFER, glr.fbo_res)
	gl.FramebufferRenderbuffer(gl.FRAMEBUFFER, gl.DEPTH_ATTACHMENT, gl.RENDERBUFFER, glr.rb_depth_res)
	if glr.ctx != nil { gl.FramebufferRenderbuffer(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.RENDERBUFFER, glr.rb_res) } else {
		tw, th: f32
		SDL.GL_BindTexture(glr.tex, &tw, &th) // makes SDL's own GL texture current: take its id and attach it to our FBO
		theirs: i32
		gl.GetIntegerv(gl.TEXTURE_BINDING_2D, &theirs)
		SDL.GL_UnbindTexture(glr.tex)
		gl.FramebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, u32(theirs), 0)
	}
	if msaa {
		gl.GenRenderbuffers(1, &glr.rb_color); gl.GenRenderbuffers(1, &glr.rb_depth)
		gl.BindRenderbuffer(gl.RENDERBUFFER, glr.rb_color)
		gl.RenderbufferStorageMultisample(gl.RENDERBUFFER, glr.samples, gl.RGBA8, i32(w), i32(h))
		gl.BindRenderbuffer(gl.RENDERBUFFER, glr.rb_depth)
		gl.RenderbufferStorageMultisample(gl.RENDERBUFFER, glr.samples, glr.depth_format, i32(w), i32(h))
		gl.GenFramebuffers(1, &glr.fbo_ms)
		gl.BindFramebuffer(gl.FRAMEBUFFER, glr.fbo_ms)
		gl.FramebufferRenderbuffer(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.RENDERBUFFER, glr.rb_color)
		gl.FramebufferRenderbuffer(gl.FRAMEBUFFER, gl.DEPTH_ATTACHMENT, gl.RENDERBUFFER, glr.rb_depth)
		if gl.CheckFramebufferStatus(gl.FRAMEBUFFER) != gl.FRAMEBUFFER_COMPLETE {
			fmt.eprintln("gl: this GPU cannot smooth the edges")
			glr.no_msaa = true
			glr.samples = 0
			gl.DeleteFramebuffers(1, &glr.fbo_ms); gl.DeleteRenderbuffers(1, &glr.rb_color); gl.DeleteRenderbuffers(1, &glr.rb_depth)
			glr.fbo_ms = glr.fbo_res
		}
	} else {
		glr.fbo_ms = glr.fbo_res
	}
}

// The mesh on the GPU, uploaded the first time it is drawn. Leaves its buffers bound.
@(private)
gl_mesh :: proc(m: ^Mesh) -> GL_Mesh {
	gm := &m.gpu
	if gm.opening != gl_opening { gm^ = {opening = gl_opening} }
	if m.base != nil { // a Pose: its own vertices, the triangles of the model
		base := gl_mesh(m.base)
		gm.ebo, gm.count = base.ebo, base.count
	}
	if gm.vbo != 0 && !m.moved {
		gl.BindBuffer(gl.ARRAY_BUFFER, gm.vbo); gl.BindBuffer(gl.ELEMENT_ARRAY_BUFFER, gm.ebo)
		return gm^
	}
	m.moved = false
	data := make([][8]f32, len(m.pos))
	defer delete(data)
	for p, i in m.pos { data[i] = {p.x, p.y, p.z, m.nrm[i].x, m.nrm[i].y, m.nrm[i].z, m.uv[i].x, m.uv[i].y} }
	if gm.vbo == 0 { gl.GenBuffers(1, &gm.vbo) }
	gl.BindBuffer(gl.ARRAY_BUFFER, gm.vbo)
	gl.BufferData(gl.ARRAY_BUFFER, len(data) * size_of([8]f32), raw_data(data), m.base != nil ? gl.DYNAMIC_DRAW : gl.STATIC_DRAW)
	if m.base != nil { gl.BindBuffer(gl.ELEMENT_ARRAY_BUFFER, gm.ebo); return gm^ }
	gl.GenBuffers(1, &gm.ebo)
	gl.BindBuffer(gl.ELEMENT_ARRAY_BUFFER, gm.ebo)
	gl.BufferData(gl.ELEMENT_ARRAY_BUFFER, len(m.idx) * 4, raw_data(m.idx[:]), gl.STATIC_DRAW)
	gm.count = i32(len(m.idx))
	return gm^
}

// Binds a picture to the active texture unit, uploading it the first time.
@(private)
gl_image :: proc(img: ^Image3) {
	if img.gl.name != 0 && img.gl.opening == gl_opening { gl.BindTexture(gl.TEXTURE_2D, img.gl.name); return }
	img.gl.opening = gl_opening
	gl.GenTextures(1, &img.gl.name)
	gl.BindTexture(gl.TEXTURE_2D, img.gl.name)
	align, row: i32 // SDL leaves its own row length here
	gl.GetIntegerv(gl.UNPACK_ALIGNMENT, &align); gl.PixelStorei(gl.UNPACK_ALIGNMENT, 4)
	if !glr.es2 { gl.GetIntegerv(gl.UNPACK_ROW_LENGTH, &row); gl.PixelStorei(gl.UNPACK_ROW_LENGTH, 0) }
	defer { gl.PixelStorei(gl.UNPACK_ALIGNMENT, align); if !glr.es2 { gl.PixelStorei(gl.UNPACK_ROW_LENGTH, row) } }
	first := 0
	for first < len(img.levels) - 1 && max(img.levels[first].w, img.levels[first].h) > int(glr.max_tex) { first += 1 }
	top := img.levels[first]
	pot :: proc(v: int) -> bool { return v & (v - 1) == 0 }
	if glr.es2 && (!pot(top.w) || !pot(top.h)) { // ES 2 only repeats pictures whose sides are powers of two
		up :: proc(v: int) -> int { r := 1; for r < v { r *= 2 }; return r }
		w, h := min(up(top.w), int(glr.max_tex)), min(up(top.h), int(glr.max_tex))
		px := make([]u32, w * h)
		defer delete(px)
		for y in 0 ..< h { for x in 0 ..< w { px[y * w + x] = simd.extract(texels(&top, F8((f32(x) + 0.5) / f32(w)), F8((f32(y) + 0.5) / f32(h))), 0) } }
		gl.TexImage2D(gl.TEXTURE_2D, 0, gl.RGBA, i32(w), i32(h), 0, gl.RGBA, gl.UNSIGNED_BYTE, raw_data(px))
		gl.GenerateMipmap(gl.TEXTURE_2D)
	} else {
		for lv, i in img.levels[first:] { gl.TexImage2D(gl.TEXTURE_2D, i32(i), gl.RGBA, i32(lv.w), i32(lv.h), 0, gl.RGBA, gl.UNSIGNED_BYTE, raw_data(lv.px)) }
	}
	gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR); gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR)
	gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.REPEAT); gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.REPEAT)
}

@(private)
gl_pose_free :: proc(m: ^Mesh) {
	if m.gpu.vbo != 0 && m.gpu.opening == gl_opening && gl_here() { gl.DeleteBuffers(1, &m.gpu.vbo) }
	m.gpu = {}
}

@(private)
gl_image_free :: proc(img: ^Image3) {
	if img.gl.name != 0 && img.gl.opening == gl_opening && gl_here() { gl.DeleteTextures(1, &img.gl.name) }
	img.gl = {}
}

// Scale and offset from (right, up, dir) coordinates to texels and to heights 0..1 (casters use 0.02..0.98).
@(private)
gl_shadow_scale :: proc(s: ^Shadow_View) -> (mul, add: Vec3) {
	dz := 0.96 / max(s.d1 - s.d0, 0.01)
	return {1 / s.tu, 1 / s.tv, dz}, {-s.u0 / s.tu, -s.v0 / s.tv, 0.02 - s.d0 * dz}
}

@(private)
gl_model_matrix :: proc(m: ^Render_Mesh) -> Mat4 {
	cx, cy, cz, org := mat_col(m.world, 0) * m.size.x, mat_col(m.world, 1) * m.size.y, mat_col(m.world, 2) * m.size.z, mat_col(m.world, 3)
	return Mat4{
		cx.x, cy.x, cz.x, org.x,
		cx.y, cy.y, cz.y, org.y,
		cx.z, cy.z, cz.z, org.z,
		0, 0, 0, 1,
	}
}

// Which of its triangles look at the camera.
@(private)
gl_facing :: proc(m: ^Render_Mesh) { gl.FrontFace(m.mirrored ? gl.CW : gl.CCW) }

// Something to draw a map into. False = this GPU cannot.
@(private)
gl_map_target :: proc(w, h: i32, fbo, tex, rb: ^u32) -> bool {
	gl.GenTextures(1, tex)
	gl.BindTexture(gl.TEXTURE_2D, tex^)
	gl.TexImage2D(gl.TEXTURE_2D, 0, gl.RGBA, w, h, 0, gl.RGBA, gl.UNSIGNED_BYTE, nil)
	gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.NEAREST); gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.NEAREST)
	gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE); gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE)
	gl.GenRenderbuffers(1, rb)
	gl.BindRenderbuffer(gl.RENDERBUFFER, rb^)
	gl.RenderbufferStorage(gl.RENDERBUFFER, gl.DEPTH_COMPONENT16, w, h)
	gl.GenFramebuffers(1, fbo)
	gl.BindFramebuffer(gl.FRAMEBUFFER, fbo^)
	gl.FramebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, tex^, 0)
	gl.FramebufferRenderbuffer(gl.FRAMEBUFFER, gl.DEPTH_ATTACHMENT, gl.RENDERBUFFER, rb^)
	if gl.CheckFramebufferStatus(gl.FRAMEBUFFER) != gl.FRAMEBUFFER_COMPLETE {
		fmt.eprintln("gl: this GPU cannot draw a shadow map, those shadows are off")
		return false
	}
	return true
}

// Clears a map and gets ready to draw it.
@(private)
gl_map_begin :: proc(fbo, prog: u32) {
	// the map must not be bound for reading while it is drawn
	gl.ActiveTexture(gl.TEXTURE1); gl.BindTexture(gl.TEXTURE_2D, 0)
	gl.ActiveTexture(gl.TEXTURE0); gl.BindTexture(gl.TEXTURE_2D, 0)
	gl.BindFramebuffer(gl.FRAMEBUFFER, fbo)
	gl.Disable(gl.BLEND); gl.Disable(gl.SCISSOR_TEST)
	gl.DepthMask(true)
	gl_clear_depth(); gl.ClearColor(0, 0, 0, 0)
	gl.Clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT)
	gl.Enable(gl.DEPTH_TEST); gl.DepthFunc(gl.LEQUAL)
	gl.Enable(gl.CULL_FACE); gl.CullFace(gl.BACK)
	gl.UseProgram(prog)
	gl.EnableVertexAttribArray(0)
}

// Draws the maps of the lamps that got one (light3d.odin).
@(private)
gl_lamp_pass :: proc(scene: ^Render_Scene) -> bool {
	N :: i32(LAMP_MAP_GL)
	if glr.lm_bad { return false }
	if glr.lm_fbo == 0 && !gl_map_target(N * 6, N * 4, &glr.lm_fbo, &glr.lm_tex, &glr.lm_rb) { glr.lm_bad = true; return false }
	gl_map_begin(glr.lm_fbo, glr.lamp_prog)
	L := &glr.loc
	for &lamp in scene.lamps {
		if lamp.slot < 0 { continue }
		gl.Uniform1f(L.l_reach, lamp.reach)
		far := max(lamp.reach, LAMP_NEAR * 2)
		s := f32(N - 2) / f32(N)
		za, zb := (far + LAMP_NEAR) / (far - LAMP_NEAR), -2 * far * LAMP_NEAR / (far - LAMP_NEAR)
		for &f, i in CUBE_FACES {
			slot, face := i32(lamp.slot), i32(i)
			gl.Viewport((face % 3 + 3 * (slot % 2)) * N, (face / 3 + 2 * (slot / 2)) * N, N, N)
			r, u, o, p := f.right * s, f.up * s, f.out, lamp.pos
			vp := Mat4{
				r.x, r.y, r.z, -vdot(r, p),
				u.x, u.y, u.z, -vdot(u, p),
				o.x * za, o.y * za, o.z * za, -vdot(o, p) * za + zb,
				o.x, o.y, o.z, -vdot(o, p),
			}
			gl.UniformMatrix4fv(L.l_vp, 1, false, &vp[0, 0])
			for &m in scene.meshes {
				c, ball := mesh_ball(&m)
				if !ball_in_face(&f, c - p, ball, lamp.reach) { continue }
				model := gl_model_matrix(&m)
				gm := gl_mesh(m.mesh)
				gl_facing(&m)
				gl.UniformMatrix4fv(L.l_model, 1, false, &model[0, 0])
				gl.VertexAttribPointer(0, 3, gl.FLOAT, false, 32, 0)
				gl.DrawElements(gl.TRIANGLES, gm.count, gl.UNSIGNED_INT, nil)
			}
		}
	}
	return true
}

// Draws the shadow map. The caller has already saved the GL state and leaves its own framebuffer for later.
@(private)
gl_shadow_pass :: proc(scene: ^Render_Scene, s: ^Shadow_View) -> bool {
	if glr.sh_bad { return false }
	n := i32(s.size)
	if glr.sh_fbo == 0 && !gl_map_target(n, n, &glr.sh_fbo, &glr.sh_tex, &glr.sh_rb) { glr.sh_bad = true; return false }
	gl_map_begin(glr.sh_fbo, glr.depth_prog)
	gl.Viewport(0, 0, n, n)
	L := &glr.loc
	mul, add := gl_shadow_scale(s)
	gl.Uniform3f(L.d_right, s.right.x, s.right.y, s.right.z)
	gl.Uniform3f(L.d_up, s.up.x, s.up.y, s.up.z)
	gl.Uniform3f(L.d_dir, s.dir.x, s.dir.y, s.dir.z)
	gl.Uniform3f(L.d_tex, mul.x, mul.y, mul.z)
	gl.Uniform3f(L.d_org, add.x, add.y, add.z)
	gl.Uniform2f(L.d_range, 1 / s.size, 0)
	for &m in scene.meshes {
		if !m.casts { continue }
		model := gl_model_matrix(&m)
		gm := gl_mesh(m.mesh)
		gl_facing(&m)
		gl.UniformMatrix4fv(L.d_model, 1, false, &model[0, 0])
		gl.VertexAttribPointer(0, 3, gl.FLOAT, false, 32, 0)
		gl.DrawElements(gl.TRIANGLES, gm.count, gl.UNSIGNED_INT, nil)
	}
	return true
}

// What SDL has in the context that it shares with us.
@(private = "file")
GL_State :: struct { fbo, prog, vbo, ebo, unit: i32, pics: [3]i32, view, func: [4]i32, clear: [4]f32, attrs: [3]i32, depth, cull, blend, scissor, mask: bool }

@(private = "file")
gl_state :: proc() -> (s: GL_State) {
	gl.GetIntegerv(gl.FRAMEBUFFER_BINDING, &s.fbo); gl.GetIntegerv(gl.CURRENT_PROGRAM, &s.prog)
	gl.GetIntegerv(gl.ARRAY_BUFFER_BINDING, &s.vbo); gl.GetIntegerv(gl.ELEMENT_ARRAY_BUFFER_BINDING, &s.ebo)
	gl.GetIntegerv(gl.VIEWPORT, &s.view[0])
	gl.GetFloatv(gl.COLOR_CLEAR_VALUE, &s.clear[0])
	gl.GetIntegerv(gl.ACTIVE_TEXTURE, &s.unit)
	for &pic, i in s.pics { gl.ActiveTexture(gl.TEXTURE0 + u32(i)); gl.GetIntegerv(gl.TEXTURE_BINDING_2D, &pic) }
	for &attr, i in s.attrs { gl.GetVertexAttribiv(u32(i), gl.VERTEX_ATTRIB_ARRAY_ENABLED, &attr) } // its GLES2 renderer keeps these on
	s.depth, s.cull, s.blend, s.scissor = gl.IsEnabled(gl.DEPTH_TEST), gl.IsEnabled(gl.CULL_FACE), gl.IsEnabled(gl.BLEND), gl.IsEnabled(gl.SCISSOR_TEST)
	gl.GetBooleanv(gl.DEPTH_WRITEMASK, &s.mask)
	for what, i in ([4]u32{gl.BLEND_SRC_RGB, gl.BLEND_DST_RGB, gl.BLEND_SRC_ALPHA, gl.BLEND_DST_ALPHA}) { gl.GetIntegerv(what, &s.func[i]) }
	return
}

@(private = "file")
gl_state_back :: proc(s: ^GL_State) {
	set :: proc(what: u32, on: bool) { if on { gl.Enable(what) } else { gl.Disable(what) } }
	gl.BindFramebuffer(gl.FRAMEBUFFER, u32(s.fbo))
	gl.Viewport(s.view[0], s.view[1], s.view[2], s.view[3])
	gl.ClearColor(s.clear[0], s.clear[1], s.clear[2], s.clear[3])
	gl.UseProgram(u32(s.prog))
	gl.BindBuffer(gl.ARRAY_BUFFER, u32(s.vbo)); gl.BindBuffer(gl.ELEMENT_ARRAY_BUFFER, u32(s.ebo))
	for pic, i in s.pics { gl.ActiveTexture(gl.TEXTURE0 + u32(i)); gl.BindTexture(gl.TEXTURE_2D, u32(pic)) }
	gl.ActiveTexture(u32(s.unit))
	for attr, i in s.attrs { if attr != 0 { gl.EnableVertexAttribArray(u32(i)) } else { gl.DisableVertexAttribArray(u32(i)) } }
	set(gl.DEPTH_TEST, s.depth); set(gl.CULL_FACE, s.cull); set(gl.BLEND, s.blend); set(gl.SCISSOR_TEST, s.scissor)
	gl.BlendFuncSeparate(u32(s.func[0]), u32(s.func[1]), u32(s.func[2]), u32(s.func[3]))
	gl.FrontFace(gl.CCW)
	gl.DepthMask(s.mask)
}

// Draws the scene and shows it at dst. false = it cannot.
render_gl :: proc(scene: ^Render_Scene, dst: ^SDL.Rect, dst_w, dst_h: int, scale: f32) -> bool {
	if !gl_backend_ready() { return false }
	w, h := clamp(int(f32(dst_w) * scale), 16, int(glr.max_tex)), clamp(int(f32(dst_h) * scale), 16, int(glr.max_tex))
	ours := glr.ctx != nil
	tw, th: i32
	if glr.tex != nil { SDL.QueryTexture(glr.tex, nil, nil, &tw, &th) }
	if int(tw) != w || int(th) != h {
		if glr.tex != nil { SDL.DestroyTexture(glr.tex) }
		glr.tex = SDL.CreateTexture(g.renderer, ours ? .ARGB8888 : GL_TEX_FORMAT, ours ? .STREAMING : .TARGET, i32(w), i32(h))
		if glr.tex == nil { return false }
		SDL.SetTextureScaleMode(glr.tex, .Linear)
		glr.w = 0 // gl_target() has to look at it
	}
	if ours {
		px: rawptr
		pitch: i32
		if !gl_here() || !gl_draw(scene, w, h) || SDL.LockTexture(glr.tex, nil, &px, &pitch) != 0 { return false }
		ok := gl_bring(px, int(pitch))
		SDL.UnlockTexture(glr.tex)
		if !ok { return false }
	} else {
		SDL.RenderFlush(g.renderer)
		before := gl_state()
		ok := gl_draw(scene, w, h)
		gl_state_back(&before)
		if !ok { return false }
	}
	SDL.RenderCopyEx(g.renderer, glr.tex, nil, dst, 0, nil, .VERTICAL) // GL rows are bottom-up
	return true
}

// What has been drawn, in memory: 0xAARRGGBB, from the lowest row up. The card leaves it in a buffer of its own that the processor reads
// well: straight from the image it takes twice as long.
@(private = "file")
gl_bring :: proc(to: rawptr, pitch: int) -> bool {
	if !gl_here() { return false }
	gl.BindFramebuffer(gl.FRAMEBUFFER, glr.fbo_res)
	if glr.pbo == 0 { gl.GenBuffers(1, &glr.pbo) }
	gl.BindBuffer(gl.PIXEL_PACK_BUFFER, glr.pbo)
	defer gl.BindBuffer(gl.PIXEL_PACK_BUFFER, 0)
	gl.BufferData(gl.PIXEL_PACK_BUFFER, glr.w * glr.h * 4, nil, gl.STREAM_READ)
	gl.PixelStorei(gl.PACK_ALIGNMENT, 4)
	gl.ReadPixels(0, 0, i32(glr.w), i32(glr.h), gl.BGRA, gl.UNSIGNED_BYTE, nil)
	from := gl.MapBuffer(gl.PIXEL_PACK_BUFFER, gl.READ_ONLY)
	if from == nil { return false }
	for y in 0 ..< glr.h { mem.copy_non_overlapping(rawptr(uintptr(to) + uintptr(y * pitch)), rawptr(uintptr(from) + uintptr(y * glr.w * 4)), glr.w * 4) }
	return gl.UnmapBuffer(gl.PIXEL_PACK_BUFFER)
}

// For tests: the image of a scene, from the highest row down. false = there is no card.
@(private)
gl_to_pixels :: proc(scene: ^Render_Scene, w, h: int, to: []u32) -> bool {
	if !gl_backend_ready() || glr.ctx == nil || !gl_draw(scene, w, h) || !gl_bring(raw_data(to), w * 4) { return false }
	for y in 0 ..< h / 2 { for x in 0 ..< w { a, b := &to[y * w + x], &to[(h - 1 - y) * w + x]; a^, b^ = b^, a^ } }
	return true
}

// The particles, over all the rest.
@(private = "file")
gl_dots :: proc(dots: ^Dots, view: ^View) {
	count := len(dots.all)
	corners := non_zero_make([][12]f32, count * 4, context.temp_allocator)
	near, far := view.near, view.far
	for &d, i in dots.all {
		z := (far + near) / (far - near) - 2 * far * near / (far - near) * d.iz
		for side, k in ([4]Vec2{{-1, -1}, {1, -1}, {1, 1}, {-1, 1}}) {
			p := d.at + d.a * side.x + d.b * side.y
			uv := Vec2{side.x < 0 ? d.uv[0].x : d.uv[1].x, side.y < 0 ? d.uv[0].y : d.uv[1].y}
			corners[i * 4 + k] = {p.x / view.w * 2 - 1, 1 - p.y / view.h * 2, z, d.edge, d.color.r, d.color.g, d.color.b, d.color.a, side.x, side.y, uv.x, uv.y}
		}
	}
	if glr.dot_vbo == 0 { gl.GenBuffers(1, &glr.dot_vbo); gl.GenBuffers(1, &glr.dot_ebo) }
	gl.BindBuffer(gl.ARRAY_BUFFER, glr.dot_vbo)
	gl.BufferData(gl.ARRAY_BUFFER, len(corners) * size_of([12]f32), raw_data(corners), gl.STREAM_DRAW)
	gl.BindBuffer(gl.ELEMENT_ARRAY_BUFFER, glr.dot_ebo)
	if glr.dot_room < count {
		glr.dot_room = max(count, 256) * 2
		index := non_zero_make([]i32, glr.dot_room * 6, context.temp_allocator)
		quads_index(index, 0)
		gl.BufferData(gl.ELEMENT_ARRAY_BUFFER, len(index) * 4, raw_data(index), gl.STATIC_DRAW)
	}
	for i in 0 ..< 3 { gl.EnableVertexAttribArray(u32(i)); gl.VertexAttribPointer(u32(i), 4, gl.FLOAT, false, 48, uintptr(i * 16)) }
	gl.UseProgram(glr.dot_prog)
	gl.Uniform1i(glr.loc.dot_tex, 2)
	gl.Disable(gl.CULL_FACE); gl.Enable(gl.BLEND)
	gl.BlendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA)
	gl.DepthMask(false)
	for run in dots.runs {
		if run.image != nil { gl_image(run.image) }
		gl.Uniform1f(glr.loc.dot_shape, run.image != nil ? 3 : f32(run.shape))
		gl.DrawElements(gl.TRIANGLES, i32(run.count * 6), gl.UNSIGNED_INT, rawptr(uintptr(run.first * 24)))
	}
	gl.DepthMask(true)
	gl.Disable(gl.BLEND)
}

// The scene, in the framebuffer that is shown.
@(private = "file")
gl_draw :: proc(scene: ^Render_Scene, w, h: int) -> bool {
	gl.ActiveTexture(gl.TEXTURE0)
	gl_target(w, h, scene.antialias && !glr.no_msaa && !glr.es2 && gl.BlitFramebuffer != nil && gl.RenderbufferStorageMultisample != nil) // MSAA needs GL 3.0 / ES 3.0
	gl.BindFramebuffer(gl.FRAMEBUFFER, glr.fbo_ms)
	if status := gl.CheckFramebufferStatus(gl.FRAMEBUFFER); status != gl.FRAMEBUFFER_COMPLETE {
		fmt.eprintfln("note: this GPU cannot draw the 3D view (framebuffer status 0x%x); using the software renderer", status)
		glr.ok = false // render_3d falls back from now on
		return false
	}
	cam := view_of(&scene.camera, w, h)
	shadow := fit_shadow(scene, cam.aspect, SHADOW_SIZE_GL)
	if shadow.on { shadow.on = gl_shadow_pass(scene, &shadow) }
	lamp_maps_on := choose_shadow_lamps(scene, cam.aspect) > 0
	if lamp_maps_on && !gl_lamp_pass(scene) { lamp_maps_on = false; for &lamp in scene.lamps { lamp.slot = -1 } }
	gl.BindFramebuffer(gl.FRAMEBUFFER, glr.fbo_ms)
	gl.Viewport(0, 0, i32(w), i32(h))
	gl.Disable(gl.BLEND); gl.Disable(gl.SCISSOR_TEST)
	gl_clear_depth()
	gl.ClearColor(0, 0, 0, 1)
	gl.DepthMask(true)
	gl.Clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT)

	light := &scene.light
	// sky
	gl.Disable(gl.DEPTH_TEST); gl.Disable(gl.CULL_FACE)
	gl.UseProgram(glr.sky_prog)
	gl.Uniform3f(glr.loc.sky_top2, light.sky_top.x, light.sky_top.y, light.sky_top.z)
	gl.Uniform3f(glr.loc.sky_bot2, light.sky_bottom.x, light.sky_bottom.y, light.sky_bottom.z)
	gl.BindBuffer(gl.ARRAY_BUFFER, glr.sky_vbo)
	gl.EnableVertexAttribArray(0)
	gl.VertexAttribPointer(0, 2, gl.FLOAT, false, 8, 0)
	gl.DrawArrays(gl.TRIANGLE_STRIP, 0, 4)

	// camera
	pos, right, up, back, near, far := cam.pos, cam.right, cam.up, cam.back, cam.near, cam.far
	view := Mat4{
		right.x, right.y, right.z, -vdot(right, pos),
		up.x, up.y, up.z, -vdot(up, pos),
		back.x, back.y, back.z, -vdot(back, pos),
		0, 0, 0, 1,
	}
	proj := Mat4{
		cam.f / cam.aspect, 0, 0, 0,
		0, cam.f, 0, 0,
		0, 0, (far + near) / (near - far), 2 * far * near / (near - far),
		0, 0, -1, 0,
	}
	vp := proj * view

	gl.Enable(gl.DEPTH_TEST); gl.DepthFunc(gl.LEQUAL)
	gl.Enable(gl.CULL_FACE); gl.CullFace(gl.BACK)
	gl.UseProgram(glr.prog)
	L := &glr.loc
	gl.UniformMatrix4fv(L.vp, 1, false, &vp[0, 0])
	gl.Uniform3f(L.campos, pos.x, pos.y, pos.z)
	gl.Uniform3f(L.back, back.x, back.y, back.z)
	gl.Uniform3f(L.sun_dir, light.sun_dir.x, light.sun_dir.y, light.sun_dir.z)
	gl.Uniform3f(L.sun_col, light.sun_col.x, light.sun_col.y, light.sun_col.z)
	gl.Uniform3f(L.sky_top, light.sky_top.x, light.sky_top.y, light.sky_top.z)
	gl.Uniform3f(L.sky_bot, light.sky_bottom.x, light.sky_bottom.y, light.sky_bottom.z)
	gl.Uniform1f(L.ambient, light.ambient)
	gl.Uniform1f(L.fog, light.fog)
	gl.Uniform1f(L.bands, f32(light.bands))
	if shadow.on {
		mul, add := gl_shadow_scale(&shadow)
		gl.Uniform3f(L.sh_right, shadow.right.x, shadow.right.y, shadow.right.z)
		gl.Uniform3f(L.sh_up, shadow.up.x, shadow.up.y, shadow.up.z)
		gl.Uniform3f(L.sh_dir, shadow.dir.x, shadow.dir.y, shadow.dir.z)
		gl.Uniform3f(L.sh_tex, mul.x, mul.y, mul.z)
		gl.Uniform3f(L.sh_org, add.x, add.y, add.z + shadow_bias(&shadow) * mul.z)
		gl.Uniform1f(L.sh_push, shadow_offset(&shadow))
		gl.Uniform1f(L.sh_cut, shadow.strength)
		gl.Uniform3f(L.sh_info, shadow.size, 1 / shadow.size, shadow.reach)
	} else {
		gl.Uniform1f(L.sh_cut, 0)
		gl.Uniform3f(L.sh_info, 0, 0, 1)
	}
	gl.EnableVertexAttribArray(0); gl.EnableVertexAttribArray(1); gl.EnableVertexAttribArray(2)
	// the map of the sun, the maps of the lamps, and the pictures: each one in its place
	gl.Uniform1i(L.sh_map, 0); gl.Uniform1i(L.lamp_map, 1); gl.Uniform1i(L.tex, 2)
	gl.Uniform3f(L.lamp_info, LAMP_MAP_GL, 1.0 / (LAMP_MAP_GL * 6), 1.0 / (LAMP_MAP_GL * 4))
	gl.BindTexture(gl.TEXTURE_2D, shadow.on ? glr.sh_tex : 0)
	gl.ActiveTexture(gl.TEXTURE1)
	gl.BindTexture(gl.TEXTURE_2D, lamp_maps_on ? glr.lm_tex : 0)
	gl.ActiveTexture(gl.TEXTURE2)
	bound: ^Mesh // the one whose vertices are in use: many nodes have the same
	for &m in scene.meshes {
		if !mesh_in_view(&m, &cam) { continue }
		if m.mesh != bound {
			bound = m.mesh
			gl_mesh(m.mesh)
			gl.VertexAttribPointer(0, 3, gl.FLOAT, false, 32, 0)
			gl.VertexAttribPointer(1, 3, gl.FLOAT, false, 32, 12)
			gl.VertexAttribPointer(2, 2, gl.FLOAT, false, 32, 24)
		}
		gl_facing(&m)
		gmat := m.world
		sz := m.size
		model := gl_model_matrix(&m)
		lamps: [MAX_LAMPS]^Render_Lamp
		count := mesh_lamps(scene, &m, &lamps)
		gl.Uniform1f(L.lamps, f32(count))
		if count > 0 {
			lp: [MAX_LAMPS][4]f32
			lc: [MAX_LAMPS][4]f32
			for k in 0 ..< count { lp[k], lc[k] = {lamps[k].pos.x, lamps[k].pos.y, lamps[k].pos.z, 1 / (lamps[k].reach * lamps[k].reach)}, {lamps[k].color.r, lamps[k].color.g, lamps[k].color.b, lamps[k].slot < 0 ? -1 : f32(lamps[k].slot) + lamps[k].shadow * 0.99} }
			gl.Uniform4fv(L.lamp_pos, i32(count), &lp[0][0])
			gl.Uniform4fv(L.lamp_col, i32(count), &lc[0][0])
		}
		lx, ly, lz := max(vlen(mat_col(gmat, 0)), 1e-6), max(vlen(mat_col(gmat, 1)), 1e-6), max(vlen(mat_col(gmat, 2)), 1e-6)
		nx, ny, nz := mat_col(gmat, 0) / lx, mat_col(gmat, 1) / ly, mat_col(gmat, 2) / lz
		ix, iy, iz := 1 / max(lx * sz.x, 1e-6), 1 / max(ly * sz.y, 1e-6), 1 / max(lz * sz.z, 1e-6)
		a, b, c := nx * ix, ny * iy, nz * iz // columns of the normal matrix (same as the software path)
		nm := matrix[3, 3]f32{
			a.x, b.x, c.x,
			a.y, b.y, c.y,
			a.z, b.z, c.z,
		}
		gl.UniformMatrix4fv(L.model, 1, false, &model[0, 0])
		gl.UniformMatrix3fv(L.nrm, 1, false, &nm[0, 0])
		gl.Uniform2f(L.repeat, m.repeat.x, m.repeat.y)
		gl.Uniform1f(L.glow, m.glow)
		for part in m.mesh.parts {
			col := m.color * part.color
			gl.Uniform3f(L.color, col.x, col.y, col.z)
			image, cutout := part.image, part.cutout
			if m.image != nil { image, cutout = m.image, m.image.cutout }
			if image != nil { gl_image(image) }
			gl.Uniform1f(L.tex_on, image == nil ? 0 : cutout ? 2 : 1)
			gl.DrawElements(gl.TRIANGLES, i32(part.count), gl.UNSIGNED_INT, rawptr(uintptr(part.first * 4)))
		}
	}

	if dots := find_dots(scene, &cam); len(dots.all) > 0 { gl_dots(&dots, &cam) }

	// the samples of each pixel, together
	if glr.fbo_ms != glr.fbo_res {
		gl.BindFramebuffer(gl.READ_FRAMEBUFFER, glr.fbo_ms)
		gl.BindFramebuffer(gl.DRAW_FRAMEBUFFER, glr.fbo_res)
		gl.BlitFramebuffer(0, 0, i32(w), i32(h), 0, 0, i32(w), i32(h), gl.COLOR_BUFFER_BIT, gl.NEAREST)
	}
	return true
}
