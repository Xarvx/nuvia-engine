package engine

import "core:fmt"
import "core:math"
import "core:os"
import "core:strings"
import gl "vendor:OpenGL"
import SDL "vendor:sdl2"

// GPU backend for the 3D view (docs/RENDER.md, phase 1). It consumes the same `Render_Scene` as the software
// rasterizer and uses the same formulas (Gouraud lighting + toon bands + fog in the vertex shader, sky gradient as a
// full-screen quad), so both backends look alike.
//
// How it shares the window with the 2D renderer: `renderer = "gl"` makes SDL_Renderer use its OpenGL driver, so the
// 2D keeps working untouched and there is a GL context current. For the 3D we flush SDL's queue, draw into our own
// (multisampled) framebuffer, read it back into the same texture the software path uses and restore the GL state we
// touched. The readback costs a little per frame but keeps this independent of SDL_Renderer's internal state;
// binding the texture directly (SDL_GL_BindTexture) is the next optimisation.
//
// Status: verified on Windows (OpenGL driver, GLSL 1.20) and on an Android phone (OpenGL ES 3.2). ES 2 devices, Linux and
// macOS: not verified.

GL_Mesh :: struct { vbo, ebo: u32, count: i32 }

GL_Locs :: struct {
	model, nrm, vp, campos, back, color, sun_dir, sun_col, sky_top, sky_bot, ambient, fog, bands: i32,
	sky_top2, sky_bot2: i32,
	sh_right, sh_up, sh_dir, sh_org, sh_tex, sh_push, sh_cut, sh_map, sh_info: i32, // light3d.odin
	lamp_pos, lamp_col, lamps: i32,
	tex, tex_on, repeat: i32,
	d_model, d_right, d_up, d_dir, d_org, d_tex, d_range: i32, // shadow map pass
}

GLR :: struct {
	tried, ok: bool,
	prog, sky_prog, depth_prog: u32,
	sh_fbo, sh_tex, sh_rb: u32, // shadow map: heights packed in RGBA8, so that it works on OpenGL ES 2 too
	sh_bad: bool,
	es2: bool,          // OpenGL ES 2: no multisampling, 16-bit depth
	depth_format: u32,
	loc: GL_Locs,
	max_tex: i32,
	sky_vbo: u32,
	// offscreen target (resized on demand)
	w, h: int,
	samples: i32,
	fbo_ms, rb_color, rb_depth: u32,
	fbo_res, tex_res, rb_depth_res: u32,
	tex: ^SDL.Texture, // SDL texture the result is drawn into (shown with RenderCopyEx; no CPU readback)
}
@(private) glr: GLR

// Desktop GL 2.1+ (compatibility context) uses GLSL 1.20; Android uses OpenGL ES 2/3 with GLSL ES 1.00 (same code, + precision).
when ODIN_PLATFORM_SUBTARGET == .Android {
	GLSL_HEADER :: "#version 100\nprecision highp float;\n"
} else {
	GLSL_HEADER :: "#version 120\n"
}

VERT_SRC :: `attribute vec3 a_pos; attribute vec3 a_nrm; attribute vec2 a_uv;
uniform mat4 u_model; uniform mat3 u_nrm; uniform mat4 u_vp;
uniform vec3 u_campos; uniform vec3 u_back;
uniform vec3 u_color, u_sun_dir, u_sun_col, u_sky_top, u_sky_bot;
uniform float u_ambient, u_fog, u_bands;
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
	vec3 lit = u_color * (hemi * u_ambient + u_sun_col * t);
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
uniform vec3 u_lamp_col[8];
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
	for (int k = 0; k < 8; k++) {
		if (float(k) >= u_lamps) break;
		vec3 l = u_lamp_pos[k].xyz - v_wp;
		float d2 = dot(l, l);
		float a = max(1.0 - d2 * u_lamp_pos[k].w, 0.0);
		float t = max(dot(v_nw, l) / sqrt(max(d2, 1e-8)) * 0.75 + 0.25, 0.0);
		sum += u_lamp_col[k] * bands(t * a * a);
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

// True when the OpenGL path can be used (creates the GPU resources on first call). Prints why when it cannot.
gl_backend_ready :: proc() -> bool {
	if glr.tried { return glr.ok }
	glr.tried = true
	info: SDL.RendererInfo
	if g.renderer == nil || SDL.GetRendererInfo(g.renderer, &info) != 0 || (string(info.name) != "opengl" && string(info.name) != "opengles2") || SDL.GL_GetCurrentContext() == nil {
		fmt.eprintln("note: renderer = \"gl\" needs SDL's OpenGL render driver, which is not active; using the software renderer")
		return false
	}
	gl.load_up_to(3, 3, SDL.gl_set_proc_address)
	when ODIN_PLATFORM_SUBTARGET == .Android { SDL.gl_set_proc_address(&gles_clear_depthf, "glClearDepthf") }
	if gl.CreateShader == nil || gl.GenFramebuffers == nil {
		fmt.eprintln("note: OpenGL 3.0 functions are missing; using the software renderer")
		return false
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
	glr.prog, glr.sky_prog, glr.depth_prog = var_prog, sky, dp
	u :: proc(p: u32, n: cstring) -> i32 { return gl.GetUniformLocation(p, n) }
	glr.loc = GL_Locs{
		model = u(var_prog, "u_model"), nrm = u(var_prog, "u_nrm"), vp = u(var_prog, "u_vp"), campos = u(var_prog, "u_campos"),
		back = u(var_prog, "u_back"), color = u(var_prog, "u_color"), sun_dir = u(var_prog, "u_sun_dir"), sun_col = u(var_prog, "u_sun_col"),
		sky_top = u(var_prog, "u_sky_top"), sky_bot = u(var_prog, "u_sky_bot"), ambient = u(var_prog, "u_ambient"),
		fog = u(var_prog, "u_fog"), bands = u(var_prog, "u_bands"), sky_top2 = u(sky, "u_sky_top"), sky_bot2 = u(sky, "u_sky_bot"),
		sh_right = u(var_prog, "u_sh_right"), sh_up = u(var_prog, "u_sh_up"), sh_dir = u(var_prog, "u_sh_dir"), sh_org = u(var_prog, "u_sh_org"),
		sh_tex = u(var_prog, "u_sh_tex"), sh_push = u(var_prog, "u_sh_push"), sh_cut = u(var_prog, "u_sh_cut"), sh_map = u(var_prog, "u_sh_map"),
		sh_info = u(var_prog, "u_sh_info"), lamp_pos = u(var_prog, "u_lamp_pos"), lamp_col = u(var_prog, "u_lamp_col"), lamps = u(var_prog, "u_lamps"),
		tex = u(var_prog, "u_tex"), tex_on = u(var_prog, "u_tex_on"), repeat = u(var_prog, "u_repeat"),
		d_model = u(dp, "u_model"), d_right = u(dp, "u_sh_right"), d_up = u(dp, "u_sh_up"), d_dir = u(dp, "u_sh_dir"), d_org = u(dp, "u_sh_org"),
		d_tex = u(dp, "u_sh_tex"), d_range = u(dp, "u_range"),
	}
	gl.GetIntegerv(gl.MAX_TEXTURE_SIZE, &glr.max_tex)
	quad := [8]f32{-1, -1, 1, -1, -1, 1, 1, 1}
	gl.GenBuffers(1, &glr.sky_vbo)
	gl.BindBuffer(gl.ARRAY_BUFFER, glr.sky_vbo)
	gl.BufferData(gl.ARRAY_BUFFER, size_of(quad), &quad[0], gl.STATIC_DRAW)
	gl.BindBuffer(gl.ARRAY_BUFFER, 0); gl.BindBuffer(gl.ELEMENT_ARRAY_BUFFER, 0)
	glr.ok = true
	vendor := gl.GetString(gl.RENDERER)
	fmt.printfln("renderer: OpenGL (%s, %s)", vendor == nil ? cstring("?") : cstring(vendor), version)
	return true
}

@(private)
gl_target :: proc(w, h: int, msaa: bool) {
	if glr.w == w && glr.h == h && (glr.samples > 0) == msaa && glr.fbo_res != 0 { return }
	if glr.fbo_res != 0 {
		gl.DeleteFramebuffers(1, &glr.fbo_ms); gl.DeleteFramebuffers(1, &glr.fbo_res)
		gl.DeleteRenderbuffers(1, &glr.rb_color); gl.DeleteRenderbuffers(1, &glr.rb_depth); gl.DeleteRenderbuffers(1, &glr.rb_depth_res)
	}
	glr.w, glr.h = w, h
	glr.samples = msaa ? 4 : 0
	// resolve target (single sample) = what we read back
	if glr.tex != nil { SDL.DestroyTexture(glr.tex) }
	glr.tex = SDL.CreateTexture(g.renderer, GL_TEX_FORMAT, .TARGET, i32(w), i32(h))
	SDL.SetTextureScaleMode(glr.tex, .Linear)
	tw, th: f32
	SDL.GL_BindTexture(glr.tex, &tw, &th) // makes SDL's own GL texture current: take its id and attach it to our FBO
	prev_t: i32
	gl.GetIntegerv(gl.TEXTURE_BINDING_2D, &prev_t)
	glr.tex_res = u32(prev_t)
	SDL.GL_UnbindTexture(glr.tex)
	gl.GenRenderbuffers(1, &glr.rb_depth_res)
	gl.BindRenderbuffer(gl.RENDERBUFFER, glr.rb_depth_res)
	gl.RenderbufferStorage(gl.RENDERBUFFER, glr.depth_format, i32(w), i32(h))
	gl.GenFramebuffers(1, &glr.fbo_res)
	gl.BindFramebuffer(gl.FRAMEBUFFER, glr.fbo_res)
	gl.FramebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, glr.tex_res, 0)
	gl.FramebufferRenderbuffer(gl.FRAMEBUFFER, gl.DEPTH_ATTACHMENT, gl.RENDERBUFFER, glr.rb_depth_res)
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
			fmt.eprintln("gl: multisampled framebuffer unavailable, edges are not smoothed")
			glr.samples = 0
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
	if img.gl != 0 { gl.BindTexture(gl.TEXTURE_2D, img.gl); return }
	gl.GenTextures(1, &img.gl)
	gl.BindTexture(gl.TEXTURE_2D, img.gl)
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
		for y in 0 ..< h { for x in 0 ..< w { px[y * w + x] = image_at(top, (f32(x) + 0.5) / f32(w), (f32(y) + 0.5) / f32(h)) } }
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
	if m.gpu.vbo != 0 { gl.DeleteBuffers(1, &m.gpu.vbo); m.gpu = {} }
}

@(private)
gl_image_free :: proc(img: ^Image3) {
	if img.gl != 0 { gl.DeleteTextures(1, &img.gl); img.gl = 0 }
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

// Draws the shadow map. The caller has already saved the GL state and leaves its own framebuffer for later.
@(private)
gl_shadow_pass :: proc(scene: ^Render_Scene, s: ^Shadow_View) -> bool {
	if glr.sh_bad { return false }
	n := i32(s.size)
	if glr.sh_fbo == 0 {
		gl.GenTextures(1, &glr.sh_tex)
		gl.BindTexture(gl.TEXTURE_2D, glr.sh_tex)
		gl.TexImage2D(gl.TEXTURE_2D, 0, gl.RGBA, n, n, 0, gl.RGBA, gl.UNSIGNED_BYTE, nil)
		gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.NEAREST); gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.NEAREST)
		gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE); gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE)
		gl.GenRenderbuffers(1, &glr.sh_rb)
		gl.BindRenderbuffer(gl.RENDERBUFFER, glr.sh_rb)
		gl.RenderbufferStorage(gl.RENDERBUFFER, gl.DEPTH_COMPONENT16, n, n)
		gl.GenFramebuffers(1, &glr.sh_fbo)
		gl.BindFramebuffer(gl.FRAMEBUFFER, glr.sh_fbo)
		gl.FramebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, glr.sh_tex, 0)
		gl.FramebufferRenderbuffer(gl.FRAMEBUFFER, gl.DEPTH_ATTACHMENT, gl.RENDERBUFFER, glr.sh_rb)
		if gl.CheckFramebufferStatus(gl.FRAMEBUFFER) != gl.FRAMEBUFFER_COMPLETE {
			fmt.eprintln("gl: this GPU cannot draw the shadow map, shadows are off")
			glr.sh_bad = true
			return false
		}
	}
	// the map must not be bound for reading while it is drawn
	gl.BindTexture(gl.TEXTURE_2D, 0)
	gl.BindFramebuffer(gl.FRAMEBUFFER, glr.sh_fbo)
	gl.Viewport(0, 0, n, n)
	gl.Disable(gl.BLEND); gl.Disable(gl.SCISSOR_TEST)
	gl.DepthMask(true)
	gl_clear_depth(); gl.ClearColor(0, 0, 0, 0)
	gl.Clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT)
	gl.Enable(gl.DEPTH_TEST); gl.DepthFunc(gl.LEQUAL)
	gl.Enable(gl.CULL_FACE); gl.CullFace(gl.BACK); gl.FrontFace(gl.CCW)
	gl.UseProgram(glr.depth_prog)
	L := &glr.loc
	mul, add := gl_shadow_scale(s)
	gl.Uniform3f(L.d_right, s.right.x, s.right.y, s.right.z)
	gl.Uniform3f(L.d_up, s.up.x, s.up.y, s.up.z)
	gl.Uniform3f(L.d_dir, s.dir.x, s.dir.y, s.dir.z)
	gl.Uniform3f(L.d_tex, mul.x, mul.y, mul.z)
	gl.Uniform3f(L.d_org, add.x, add.y, add.z)
	gl.Uniform2f(L.d_range, 1 / s.size, 0)
	gl.EnableVertexAttribArray(0)
	for &m in scene.meshes {
		if !mesh_casts_shadow(&m) { continue }
		model := gl_model_matrix(&m)
		gm := gl_mesh(m.mesh)
		gl.UniformMatrix4fv(L.d_model, 1, false, &model[0, 0])
		gl.VertexAttribPointer(0, 3, gl.FLOAT, false, 32, 0)
		gl.DrawElements(gl.TRIANGLES, gm.count, gl.UNSIGNED_INT, nil)
	}
	return true
}

render_gl :: proc(scene: ^Render_Scene, dst: ^SDL.Rect, dst_w, dst_h: int, scale: f32) -> bool {
	if !gl_backend_ready() { return false }
	w, h := max(int(f32(dst_w) * scale), 16), max(int(f32(dst_h) * scale), 16)
	SDL.RenderFlush(g.renderer)

	// ---- save the state we touch
	prev_fbo, prev_prog, prev_abuf, prev_ebuf, prev_tex: i32
	vp_prev: [4]i32
	gl.GetIntegerv(gl.FRAMEBUFFER_BINDING, &prev_fbo); gl.GetIntegerv(gl.CURRENT_PROGRAM, &prev_prog)
	gl.GetIntegerv(gl.ARRAY_BUFFER_BINDING, &prev_abuf); gl.GetIntegerv(gl.ELEMENT_ARRAY_BUFFER_BINDING, &prev_ebuf)
	unit: i32
	gl.GetIntegerv(gl.ACTIVE_TEXTURE, &unit)
	gl.GetIntegerv(gl.TEXTURE_BINDING_2D, &prev_tex); gl.GetIntegerv(gl.VIEWPORT, &vp_prev[0])
	was_depth, was_cull, was_blend, was_scissor := gl.IsEnabled(gl.DEPTH_TEST), gl.IsEnabled(gl.CULL_FACE), gl.IsEnabled(gl.BLEND), gl.IsEnabled(gl.SCISSOR_TEST)
	attr0, attr1, attr2: i32 // SDL's GLES2 renderer keeps these on for its own drawing
	gl.GetVertexAttribiv(0, gl.VERTEX_ATTRIB_ARRAY_ENABLED, &attr0); gl.GetVertexAttribiv(1, gl.VERTEX_ATTRIB_ARRAY_ENABLED, &attr1); gl.GetVertexAttribiv(2, gl.VERTEX_ATTRIB_ARRAY_ENABLED, &attr2)
	prev_mask: bool
	gl.GetBooleanv(gl.DEPTH_WRITEMASK, &prev_mask)
	cc: [4]f32
	gl.GetFloatv(gl.COLOR_CLEAR_VALUE, &cc[0])

	gl_target(w, h, scene.antialias && !glr.es2 && gl.BlitFramebuffer != nil && gl.RenderbufferStorageMultisample != nil) // MSAA needs GL 3.0 / ES 3.0
	gl.BindFramebuffer(gl.FRAMEBUFFER, glr.fbo_ms)
	if status := gl.CheckFramebufferStatus(gl.FRAMEBUFFER); status != gl.FRAMEBUFFER_COMPLETE {
		fmt.eprintfln("note: this GPU cannot draw the 3D view (framebuffer status 0x%x); using the software renderer", status)
		glr.ok = false // render_3d falls back from now on
		gl.BindFramebuffer(gl.FRAMEBUFFER, u32(prev_fbo))
		gl.BindTexture(gl.TEXTURE_2D, u32(prev_tex))
		return false
	}
	shadow := fit_shadow(scene, f32(w) / f32(h), SHADOW_SIZE_GL)
	if shadow.on { shadow.on = gl_shadow_pass(scene, &shadow) }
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
	cg := scene.camera.world
	pos, right, up, back := mat_col(cg, 3), vnorm(mat_col(cg, 0)), vnorm(mat_col(cg, 1)), vnorm(mat_col(cg, 2))
	fcl := 1 / math.tan(clamp(scene.camera.fov, 5, 170) * DEG * 0.5)
	near := max(scene.camera.near, 0.001)
	far := max(scene.camera.far, near + 1)
	aspect := f32(w) / f32(h)
	view := Mat4{
		right.x, right.y, right.z, -vdot(right, pos),
		up.x, up.y, up.z, -vdot(up, pos),
		back.x, back.y, back.z, -vdot(back, pos),
		0, 0, 0, 1,
	}
	proj := Mat4{
		fcl / aspect, 0, 0, 0,
		0, fcl, 0, 0,
		0, 0, (far + near) / (near - far), 2 * far * near / (near - far),
		0, 0, -1, 0,
	}
	vp := proj * view

	gl.Enable(gl.DEPTH_TEST); gl.DepthFunc(gl.LEQUAL)
	gl.Enable(gl.CULL_FACE); gl.CullFace(gl.BACK); gl.FrontFace(gl.CCW)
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
		gl.BindTexture(gl.TEXTURE_2D, glr.sh_tex)
	} else {
		gl.Uniform1f(L.sh_cut, 0)
		gl.Uniform3f(L.sh_info, 0, 0, 1)
	}
	gl.Uniform1i(L.sh_map, unit - i32(gl.TEXTURE0))
	gl.EnableVertexAttribArray(0); gl.EnableVertexAttribArray(1); gl.EnableVertexAttribArray(2)
	// pictures go in the texture unit after the one SDL uses
	pic_unit := u32(unit) + 1
	prev_pic: i32
	gl.ActiveTexture(pic_unit)
	gl.GetIntegerv(gl.TEXTURE_BINDING_2D, &prev_pic)
	gl.Uniform1i(L.tex, i32(pic_unit - gl.TEXTURE0))
	for &m in scene.meshes {
		gl_mesh(m.mesh)
		gmat := m.world
		sz := m.size
		model := gl_model_matrix(&m)
		lamps: [MAX_LAMPS]Render_Lamp
		count := mesh_lamps(scene, &m, &lamps)
		gl.Uniform1f(L.lamps, f32(count))
		if count > 0 {
			lp: [MAX_LAMPS][4]f32
			lc: [MAX_LAMPS]Vec3
			for k in 0 ..< count { lp[k], lc[k] = {lamps[k].pos.x, lamps[k].pos.y, lamps[k].pos.z, 1 / (lamps[k].reach * lamps[k].reach)}, lamps[k].color }
			gl.Uniform4fv(L.lamp_pos, i32(count), &lp[0][0])
			gl.Uniform3fv(L.lamp_col, i32(count), &lc[0][0])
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
		gl.VertexAttribPointer(0, 3, gl.FLOAT, false, 32, 0)
		gl.VertexAttribPointer(1, 3, gl.FLOAT, false, 32, 12)
		gl.VertexAttribPointer(2, 2, gl.FLOAT, false, 32, 24)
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
	gl.BindTexture(gl.TEXTURE_2D, u32(prev_pic))
	gl.ActiveTexture(u32(unit))
	gl.DisableVertexAttribArray(0); gl.DisableVertexAttribArray(1); gl.DisableVertexAttribArray(2)

	// resolve the multisampled image into the SDL texture
	if glr.fbo_ms != glr.fbo_res {
		gl.BindFramebuffer(gl.READ_FRAMEBUFFER, glr.fbo_ms)
		gl.BindFramebuffer(gl.DRAW_FRAMEBUFFER, glr.fbo_res)
		gl.BlitFramebuffer(0, 0, i32(w), i32(h), 0, 0, i32(w), i32(h), gl.COLOR_BUFFER_BIT, gl.NEAREST)
	}

	// ---- restore
	gl.BindFramebuffer(gl.FRAMEBUFFER, u32(prev_fbo))
	gl.Viewport(vp_prev[0], vp_prev[1], vp_prev[2], vp_prev[3])
	gl.UseProgram(u32(prev_prog))
	gl.BindBuffer(gl.ARRAY_BUFFER, u32(prev_abuf)); gl.BindBuffer(gl.ELEMENT_ARRAY_BUFFER, u32(prev_ebuf))
	gl.BindTexture(gl.TEXTURE_2D, u32(prev_tex))
	if was_depth { gl.Enable(gl.DEPTH_TEST) } else { gl.Disable(gl.DEPTH_TEST) }
	if was_cull { gl.Enable(gl.CULL_FACE) } else { gl.Disable(gl.CULL_FACE) }
	if was_blend { gl.Enable(gl.BLEND) } else { gl.Disable(gl.BLEND) }
	if was_scissor { gl.Enable(gl.SCISSOR_TEST) } else { gl.Disable(gl.SCISSOR_TEST) }
	gl.DepthMask(prev_mask)
	if attr0 != 0 { gl.EnableVertexAttribArray(0) }
	if attr1 != 0 { gl.EnableVertexAttribArray(1) }
	if attr2 != 0 { gl.EnableVertexAttribArray(2) }
	gl.ClearColor(cc[0], cc[1], cc[2], cc[3])

	SDL.RenderCopyEx(g.renderer, glr.tex, nil, dst, 0, nil, .VERTICAL) // GL rows are bottom-up
	_ = os.args
	return true
}
