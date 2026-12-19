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
// Status: verified on Windows (OpenGL driver, GLSL 1.20). Android/GLES, Linux and macOS: not verified.

GL_Mesh :: struct { vbo, ebo: u32, count: i32 }

GL_Locs :: struct {
	model, nrm, vp, campos, back, color, sun_dir, sun_col, sky_top, sky_bot, ambient, fog, bands: i32,
	sky_top2, sky_bot2: i32,
}

GLR :: struct {
	tried, ok: bool,
	prog, sky_prog: u32,
	loc: GL_Locs,
	meshes: [Mesh_Shape]GL_Mesh,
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

VERT_SRC :: `attribute vec3 a_pos; attribute vec3 a_nrm;
uniform mat4 u_model; uniform mat3 u_nrm; uniform mat4 u_vp;
uniform vec3 u_campos; uniform vec3 u_back;
uniform vec3 u_color, u_sun_dir, u_sun_col, u_sky_top, u_sky_bot;
uniform float u_ambient, u_fog, u_bands;
varying vec3 v_col;
void main() {
	vec4 wp = u_model * vec4(a_pos, 1.0);
	vec3 nw = normalize(u_nrm * a_nrm);
	float t = dot(nw, u_sun_dir) * 0.5 + 0.5;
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
	float fogf = 1.0 - exp(-u_fog * max(vz, 0.0));
	v_col = mix(lit, u_sky_bot, clamp(fogf, 0.0, 1.0));
	gl_Position = u_vp * wp;
}
`
FRAG_SRC :: `varying vec3 v_col;
void main() { gl_FragColor = vec4(v_col, 1.0); }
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
	gl.BindAttribLocation(prog, 0, "a_pos"); gl.BindAttribLocation(prog, 1, "a_nrm")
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
	if gl.CreateShader == nil || gl.GenFramebuffers == nil {
		fmt.eprintln("note: OpenGL 3.0 functions are missing; using the software renderer")
		return false
	}
	var_prog, ok := gl_compile(VERT_SRC, FRAG_SRC)
	if !ok { return false }
	sky, ok2 := gl_compile(SKY_VERT, SKY_FRAG)
	if !ok2 { return false }
	glr.prog, glr.sky_prog = var_prog, sky
	u :: proc(p: u32, n: cstring) -> i32 { return gl.GetUniformLocation(p, n) }
	glr.loc = GL_Locs{
		model = u(var_prog, "u_model"), nrm = u(var_prog, "u_nrm"), vp = u(var_prog, "u_vp"), campos = u(var_prog, "u_campos"),
		back = u(var_prog, "u_back"), color = u(var_prog, "u_color"), sun_dir = u(var_prog, "u_sun_dir"), sun_col = u(var_prog, "u_sun_col"),
		sky_top = u(var_prog, "u_sky_top"), sky_bot = u(var_prog, "u_sky_bot"), ambient = u(var_prog, "u_ambient"),
		fog = u(var_prog, "u_fog"), bands = u(var_prog, "u_bands"), sky_top2 = u(sky, "u_sky_top"), sky_bot2 = u(sky, "u_sky_bot"),
	}
	// geometry: the same primitives the software path uses
	for shape in Mesh_Shape {
		m := get_mesh(shape)
		data := make([]f32, len(m.pos) * 6, context.temp_allocator)
		for i in 0 ..< len(m.pos) {
			data[i * 6 + 0], data[i * 6 + 1], data[i * 6 + 2] = m.pos[i].x, m.pos[i].y, m.pos[i].z
			data[i * 6 + 3], data[i * 6 + 4], data[i * 6 + 5] = m.nrm[i].x, m.nrm[i].y, m.nrm[i].z
		}
		gm := &glr.meshes[shape]
		gl.GenBuffers(1, &gm.vbo); gl.GenBuffers(1, &gm.ebo)
		gl.BindBuffer(gl.ARRAY_BUFFER, gm.vbo)
		gl.BufferData(gl.ARRAY_BUFFER, len(data) * 4, raw_data(data), gl.STATIC_DRAW)
		gl.BindBuffer(gl.ELEMENT_ARRAY_BUFFER, gm.ebo)
		gl.BufferData(gl.ELEMENT_ARRAY_BUFFER, len(m.idx) * 4, raw_data(m.idx[:]), gl.STATIC_DRAW)
		gm.count = i32(len(m.idx))
	}
	quad := [8]f32{-1, -1, 1, -1, -1, 1, 1, 1}
	gl.GenBuffers(1, &glr.sky_vbo)
	gl.BindBuffer(gl.ARRAY_BUFFER, glr.sky_vbo)
	gl.BufferData(gl.ARRAY_BUFFER, size_of(quad), &quad[0], gl.STATIC_DRAW)
	gl.BindBuffer(gl.ARRAY_BUFFER, 0); gl.BindBuffer(gl.ELEMENT_ARRAY_BUFFER, 0)
	glr.ok = true
	vendor := gl.GetString(gl.RENDERER)
	fmt.printfln("renderer: OpenGL (%s)", vendor == nil ? cstring("?") : cstring(vendor))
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
	glr.tex = SDL.CreateTexture(g.renderer, .ARGB8888, .TARGET, i32(w), i32(h))
	SDL.SetTextureScaleMode(glr.tex, .Linear)
	tw, th: f32
	SDL.GL_BindTexture(glr.tex, &tw, &th) // makes SDL's own GL texture current: take its id and attach it to our FBO
	prev_t: i32
	gl.GetIntegerv(gl.TEXTURE_BINDING_2D, &prev_t)
	glr.tex_res = u32(prev_t)
	SDL.GL_UnbindTexture(glr.tex)
	gl.GenRenderbuffers(1, &glr.rb_depth_res)
	gl.BindRenderbuffer(gl.RENDERBUFFER, glr.rb_depth_res)
	gl.RenderbufferStorage(gl.RENDERBUFFER, gl.DEPTH_COMPONENT24, i32(w), i32(h))
	gl.GenFramebuffers(1, &glr.fbo_res)
	gl.BindFramebuffer(gl.FRAMEBUFFER, glr.fbo_res)
	gl.FramebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, glr.tex_res, 0)
	gl.FramebufferRenderbuffer(gl.FRAMEBUFFER, gl.DEPTH_ATTACHMENT, gl.RENDERBUFFER, glr.rb_depth_res)
	if msaa {
		gl.GenRenderbuffers(1, &glr.rb_color); gl.GenRenderbuffers(1, &glr.rb_depth)
		gl.BindRenderbuffer(gl.RENDERBUFFER, glr.rb_color)
		gl.RenderbufferStorageMultisample(gl.RENDERBUFFER, glr.samples, gl.RGBA8, i32(w), i32(h))
		gl.BindRenderbuffer(gl.RENDERBUFFER, glr.rb_depth)
		gl.RenderbufferStorageMultisample(gl.RENDERBUFFER, glr.samples, gl.DEPTH_COMPONENT24, i32(w), i32(h))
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

render_gl :: proc(scene: ^Render_Scene, dst: ^SDL.Rect, dst_w, dst_h: int, scale: f32) -> bool {
	if !gl_backend_ready() { return false }
	w, h := max(int(f32(dst_w) * scale), 16), max(int(f32(dst_h) * scale), 16)
	SDL.RenderFlush(g.renderer)

	// ---- save the state we touch
	prev_fbo, prev_prog, prev_abuf, prev_ebuf, prev_tex: i32
	vp_prev: [4]i32
	gl.GetIntegerv(gl.FRAMEBUFFER_BINDING, &prev_fbo); gl.GetIntegerv(gl.CURRENT_PROGRAM, &prev_prog)
	gl.GetIntegerv(gl.ARRAY_BUFFER_BINDING, &prev_abuf); gl.GetIntegerv(gl.ELEMENT_ARRAY_BUFFER_BINDING, &prev_ebuf)
	gl.GetIntegerv(gl.TEXTURE_BINDING_2D, &prev_tex); gl.GetIntegerv(gl.VIEWPORT, &vp_prev[0])
	was_depth, was_cull, was_blend, was_scissor := gl.IsEnabled(gl.DEPTH_TEST), gl.IsEnabled(gl.CULL_FACE), gl.IsEnabled(gl.BLEND), gl.IsEnabled(gl.SCISSOR_TEST)
	prev_mask: bool
	gl.GetBooleanv(gl.DEPTH_WRITEMASK, &prev_mask)
	cc: [4]f32
	gl.GetFloatv(gl.COLOR_CLEAR_VALUE, &cc[0])

	gl_target(w, h, scene.antialias && gl.BlitFramebuffer != nil && gl.RenderbufferStorageMultisample != nil) // MSAA needs GL 3.0 / ES 3.0
	gl.BindFramebuffer(gl.FRAMEBUFFER, glr.fbo_ms)
	gl.Viewport(0, 0, i32(w), i32(h))
	gl.Disable(gl.BLEND); gl.Disable(gl.SCISSOR_TEST)
	gl.ClearDepth(1)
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
	gl.EnableVertexAttribArray(0); gl.EnableVertexAttribArray(1)
	for &m in scene.meshes {
		gm := glr.meshes[m.shape]
		gmat := m.world
		sz := m.size
		cx, cy, cz, org := mat_col(gmat, 0) * sz.x, mat_col(gmat, 1) * sz.y, mat_col(gmat, 2) * sz.z, mat_col(gmat, 3)
		model := Mat4{
			cx.x, cy.x, cz.x, org.x,
			cx.y, cy.y, cz.y, org.y,
			cx.z, cy.z, cz.z, org.z,
			0, 0, 0, 1,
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
		gl.Uniform3f(L.color, m.color.x, m.color.y, m.color.z)
		gl.BindBuffer(gl.ARRAY_BUFFER, gm.vbo)
		gl.BindBuffer(gl.ELEMENT_ARRAY_BUFFER, gm.ebo)
		gl.VertexAttribPointer(0, 3, gl.FLOAT, false, 24, 0)
		gl.VertexAttribPointer(1, 3, gl.FLOAT, false, 24, 12)
		gl.DrawElements(gl.TRIANGLES, gm.count, gl.UNSIGNED_INT, nil)
	}
	gl.DisableVertexAttribArray(0); gl.DisableVertexAttribArray(1)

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
	gl.ClearColor(cc[0], cc[1], cc[2], cc[3])

	SDL.RenderCopyEx(g.renderer, glr.tex, nil, dst, 0, nil, .VERTICAL) // GL rows are bottom-up
	_ = os.args
	return true
}
