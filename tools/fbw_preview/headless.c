// headless.c — Termux-native headless EGL host for Fractal Block World.
// Achieves a real GLES context on the device GPU via an EGL pbuffer, runs the
// actual Goose simulation + fbw_gl.c renderer, composites the CNFG-style 2D
// overlay in software, and writes PNG or PPM frames.
// This is a development/preview tool, not part of the app.

#define _GNU_SOURCE
#include <EGL/egl.h>
#include <GLES3/gl3.h>
#include <fcntl.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#include "fbw_gl.h"
#include "font8x8.h"
#include "preview.h"

// ---------------------------------------------------------------------------
// Globals / simple platform shims
// ---------------------------------------------------------------------------
static int g_width = 1280;
static int g_height = 720;
static int g_now_ms = 0;
static int g_dt_ms = 16;
static char g_data_path_buf[512] = ".";
static char g_load_file[512] = "";
static char g_save_file[512] = "";
static char g_clip_buf[1024] = "";
static int g_pen_x = 0;
static int g_pen_y = 0;
static int g_verbose = 1;
static int g_depth_bits_req = 24;
static int g_depth_bits_cfg = 0;
static int g_depth_bits_actual = 0;
static int g_depth_egl_actual = 0;
static int g_depth_mode_emu16 = 0;
static int g_depth_probe_bits = 0;
// Parsed from the live context for preview script assertions (E0 will add the
// negotiated profile fields to FbwGlDebugStats; R0 only observes the string).
static int g_gles_major = 0;
static int g_gles_minor = 0;
static int g_gles_profile = -1;
static int g_print_stats = 0;
static FILE *g_stats_csv = NULL;

typedef struct {
    uint32_t rgba;
    int type; // 0 = rect, 1 = line
    int x1, y1, x2, y2;
} DrawOp;

static DrawOp *g_ops = NULL;
static int g_ops_len = 0;
static int g_ops_cap = 0;
static uint32_t g_cur_color = 0xFFFFFFFF;
static char g_text_buf[640] = {0};

static void op_push(int type, int x1, int y1, int x2, int y2) {
    if (g_ops_len >= g_ops_cap) {
        int ncap = g_ops_cap ? g_ops_cap * 2 : 4096;
        DrawOp *n = (DrawOp *)realloc(g_ops, (size_t)ncap * sizeof(DrawOp));
        if (!n) { fprintf(stderr, "out of memory for draw ops\n"); exit(1); }
        g_ops = n;
        g_ops_cap = ncap;
    }
    DrawOp *op = &g_ops[g_ops_len++];
    op->rgba = g_cur_color;
    op->type = type;
    op->x1 = x1; op->y1 = y1; op->x2 = x2; op->y2 = y2;
}

static void record_rect(int x1, int y1, int x2, int y2) {
    if (x1 > x2) { int t = x1; x1 = x2; x2 = t; }
    if (y1 > y2) { int t = y1; y1 = y2; y2 = t; }
    op_push(0, x1, y1, x2, y2);
}

static void record_line(int x1, int y1, int x2, int y2) {
    op_push(1, x1, y1, x2, y2);
}

// ---- calc_bridge C accessors ----
__attribute__((visibility("default"))) int get_CNFGPenX(void) { return g_pen_x; }
__attribute__((visibility("default"))) void set_CNFGPenX(int x) { g_pen_x = x; }
__attribute__((visibility("default"))) int get_CNFGPenY(void) { return g_pen_y; }
__attribute__((visibility("default"))) void set_CNFGPenY(int y) { g_pen_y = y; }
__attribute__((visibility("default"))) int get_android_width(void) { return g_width; }
__attribute__((visibility("default"))) int get_android_height(void) { return g_height; }
__attribute__((visibility("default"))) uint64_t get_data_path(void) { return (uint64_t)(uintptr_t)g_data_path_buf; }
__attribute__((visibility("default"))) uint64_t get_crash_text(void) { return (uint64_t)(uintptr_t)""; }
__attribute__((visibility("default"))) int get_crash_len(void) { return 0; }
__attribute__((visibility("default"))) void clear_crash(void) { }

// ---- raw CNFG emulation (software display list) ----
__attribute__((visibility("default"))) void CNFGColor(uint32_t rgba) {
    g_cur_color = rgba;
}
__attribute__((visibility("default"))) void CNFGTackRectangle(float x1, float y1, float x2, float y2) {
    record_rect((int)lroundf(x1), (int)lroundf(y1), (int)lroundf(x2), (int)lroundf(y2));
}
__attribute__((visibility("default"))) void CNFGTackSegment(short x1, short y1, short x2, short y2) {
    record_line(x1, y1, x2, y2);
}
__attribute__((visibility("default"))) void goose_draw_rect(int x1, int y1, int x2, int y2) {
    record_rect(x1, y1, x2, y2);
}

// ---- bitmap font (same as main.c) ----
static int draw_char_bmp(int x, int y, int scale, char c) {
    unsigned char ch = (unsigned char)c;
    if (ch > 127) return 3 * scale;
    if (ch == ' ') return 4 * scale;
    const unsigned char *glyph = font8x8_basic[ch];
    int maxcol = -1;
    for (int row = 0; row < 8; row++) {
        unsigned char bits = glyph[row];
        if (!bits) continue;
        int ry0 = y + row * scale;
        int ry1 = ry0 + scale;
        int col = 0;
        while (col < 8) {
            if (!((bits >> col) & 1)) { col++; continue; }
            int run_start = col;
            while (col < 8 && ((bits >> col) & 1)) col++;
            if (col - 1 > maxcol) maxcol = col - 1;
            record_rect(x + run_start * scale, ry0, x + col * scale, ry1);
        }
    }
    return (maxcol + 2) * scale;
}

static int text_width_bmp(const char *s, int scale) {
    int w = 0;
    for (; *s; s++) {
        unsigned char ch = (unsigned char)*s;
        if (ch == '\n') break;
        if (ch > 127) { w += 3 * scale; continue; }
        if (ch == ' ') { w += 4 * scale; continue; }
        const unsigned char *glyph = font8x8_basic[ch];
        int maxcol = -1;
        for (int row = 0; row < 8; row++) {
            unsigned char bits = glyph[row];
            if (!bits) continue;
            for (int col = 7; col > maxcol; col--) {
                if ((bits >> col) & 1) { maxcol = col; break; }
            }
        }
        w += (maxcol + 2) * scale;
    }
    return w;
}

static void draw_text_bmp(int x, int y, int scale, const char *s) {
    int cx = x, cy = y;
    for (; *s; s++) {
        if (*s == '\n') { cx = x; cy += 9 * scale; continue; }
        cx += draw_char_bmp(cx, cy, scale, *s);
    }
}

__attribute__((visibility("default"))) void goose_text_clear(void) { g_text_buf[0] = 0; }
__attribute__((visibility("default"))) void goose_text_append(int c) {
    size_t n = strlen(g_text_buf);
    if (n < 638) {
        g_text_buf[n] = (char)(c & 0xFF);
        g_text_buf[n + 1] = 0;
    }
}
__attribute__((visibility("default"))) void goose_text_draw(int x, int y, int scale) {
    draw_text_bmp(x, y, scale, g_text_buf);
}
__attribute__((visibility("default"))) int goose_text_width(int scale) {
    return text_width_bmp(g_text_buf, scale);
}

// ---- feedback / clipboard / clock / a11y stubs ----
__attribute__((visibility("default"))) void goose_ui_click(void) { }
__attribute__((visibility("default"))) void goose_haptic(void) { }
__attribute__((visibility("default"))) void goose_clipboard_clear(void) { g_clip_buf[0] = 0; }
__attribute__((visibility("default"))) void goose_clipboard_append(int c) {
    size_t n = strlen(g_clip_buf);
    if (n + 1 < sizeof(g_clip_buf)) { g_clip_buf[n] = (char)(c & 0xFF); g_clip_buf[n + 1] = 0; }
}
__attribute__((visibility("default"))) int goose_clipboard_commit(void) { return 1; }
__attribute__((visibility("default"))) uint64_t goose_clipboard_text(void) { return (uint64_t)(uintptr_t)g_clip_buf; }
__attribute__((visibility("default"))) int goose_local_hhmm(void) { return 1200; }
__attribute__((visibility("default"))) void goose_a11y_set(void) { }
__attribute__((visibility("default"))) void goose_a11y_announce(void) { }

// ---- fbw_bridge C helpers ----
__attribute__((visibility("default"))) void fbw_set_orientation(int landscape) { (void)landscape; }
__attribute__((visibility("default"))) int fbw_now_ms(void) { return g_now_ms; }
__attribute__((visibility("default"))) void fbw_sound_fx(int kind) { (void)kind; }
__attribute__((visibility("default"))) void fbw_bgm_start(void) { }
__attribute__((visibility("default"))) void fbw_bgm_stop(void) { }
__attribute__((visibility("default"))) void fbw_bgm_pause(void) { }
__attribute__((visibility("default"))) void fbw_bgm_resume(void) { }
__attribute__((visibility("default"))) int fbw_bgm_is_playing(void) { return 0; }

// ---- save stream (same format as main.c) ----
#define FBW_SAVE_MAGIC 0x53574246u
#define FBW_SAVE_VER 1
#define FBW_SAVE_CAP 65536
static int32_t g_save_buf[FBW_SAVE_CAP];
static int32_t g_save_len = 0;
static int32_t g_save_pos = 0;

static uint32_t fbw_save_crc(const int32_t *data, int32_t count) {
    uint32_t h = 2166136261u;
    for (int32_t i = 0; i < count; i++) {
        uint32_t v = (uint32_t)data[i];
        h ^= (v & 0xFFu); h *= 16777619u;
        h ^= ((v >> 8) & 0xFFu); h *= 16777619u;
        h ^= ((v >> 16) & 0xFFu); h *= 16777619u;
        h ^= ((v >> 24) & 0xFFu); h *= 16777619u;
    }
    return h;
}

static int fbw_write_all(int fd, const void *buf, size_t len) {
    const uint8_t *p = (const uint8_t *)buf;
    size_t off = 0;
    while (off < len) {
        ssize_t n = write(fd, p + off, len - off);
        if (n <= 0) return -1;
        off += (size_t)n;
    }
    return 0;
}

static int fbw_read_all(int fd, void *buf, size_t len) {
    uint8_t *p = (uint8_t *)buf;
    size_t off = 0;
    while (off < len) {
        ssize_t n = read(fd, p + off, len - off);
        if (n <= 0) return -1;
        off += (size_t)n;
    }
    return 0;
}

__attribute__((visibility("default"))) int32_t fbw_save_begin(void) {
    g_save_len = 0;
    g_save_pos = 0;
    return 1;
}

__attribute__((visibility("default"))) void fbw_save_push_i32(int32_t v) {
    if (g_save_len >= 0 && g_save_len < FBW_SAVE_CAP) g_save_buf[g_save_len++] = v;
}

__attribute__((visibility("default"))) int32_t fbw_save_commit(void) {
    if (!g_save_file[0]) return 1;
    if (g_save_len <= 0 || g_save_len > FBW_SAVE_CAP) return 0;
    char tmp_path[600];
    snprintf(tmp_path, sizeof(tmp_path), "%s.tmp", g_save_file);
    int fd = open(tmp_path, O_WRONLY | O_CREAT | O_TRUNC, 0600);
    if (fd < 0) return 0;
    uint32_t hdr[4] = { FBW_SAVE_MAGIC, (uint32_t)FBW_SAVE_VER, (uint32_t)g_save_len, fbw_save_crc(g_save_buf, g_save_len) };
    int ok = (fbw_write_all(fd, hdr, sizeof(hdr)) == 0) &&
             (fbw_write_all(fd, g_save_buf, (size_t)g_save_len * sizeof(int32_t)) == 0);
    close(fd);
    if (!ok || rename(tmp_path, g_save_file) != 0) { unlink(tmp_path); return 0; }
    return 1;
}

__attribute__((visibility("default"))) int32_t fbw_load_begin(void) {
    g_save_len = 0;
    g_save_pos = 0;
    if (!g_load_file[0]) return 0;
    int fd = open(g_load_file, O_RDONLY);
    if (fd < 0) return 0;
    uint32_t hdr[4];
    if (fbw_read_all(fd, hdr, sizeof(hdr)) != 0) { close(fd); return 0; }
    if (hdr[0] != FBW_SAVE_MAGIC || hdr[1] != (uint32_t)FBW_SAVE_VER ||
        hdr[2] == 0 || hdr[2] > (uint32_t)FBW_SAVE_CAP) { close(fd); return 0; }
    int32_t cnt = (int32_t)hdr[2];
    if (fbw_read_all(fd, g_save_buf, (size_t)cnt * sizeof(int32_t)) != 0) { close(fd); return 0; }
    close(fd);
    if (fbw_save_crc(g_save_buf, cnt) != hdr[3]) return 0;
    g_save_len = cnt;
    g_save_pos = 0;
    return cnt;
}

__attribute__((visibility("default"))) int32_t fbw_load_pop_i32(void) {
    if (g_save_pos >= 0 && g_save_pos < g_save_len) return g_save_buf[g_save_pos++];
    return 0;
}

__attribute__((visibility("default"))) void fbw_load_end(void) {
    g_save_len = 0;
    g_save_pos = 0;
}

__attribute__((visibility("default"))) int32_t fbw_save_delete(void) {
    if (g_save_file[0]) { char tmp[600]; snprintf(tmp, sizeof(tmp), "%s.tmp", g_save_file); unlink(tmp); unlink(g_save_file); }
    g_save_len = 0;
    g_save_pos = 0;
    return 1;
}

__attribute__((visibility("default"))) int32_t fbw_save_exists(void) {
    if (!g_save_file[0]) return 0;
    int fd = open(g_save_file, O_RDONLY);
    if (fd < 0) return 0;
    uint32_t hdr[4];
    int ok = (fbw_read_all(fd, hdr, sizeof(hdr)) == 0) &&
             hdr[0] == FBW_SAVE_MAGIC && hdr[1] == (uint32_t)FBW_SAVE_VER &&
             hdr[2] > 0 && hdr[2] <= (uint32_t)FBW_SAVE_CAP;
    close(fd);
    return ok ? 1 : 0;
}

// ---------------------------------------------------------------------------
// EGL pbuffer setup
// ---------------------------------------------------------------------------
static EGLDisplay g_dpy = EGL_NO_DISPLAY;
static EGLSurface g_surf = EGL_NO_SURFACE;
static EGLContext g_ctx = EGL_NO_CONTEXT;

// ---------------------------------------------------------------------------
// Effective depth-resolution probe.
// Renders two overlapping quads at NDC depths 0 and -eps and binary-searches
// the smallest eps at which the closer quad passes GL_LESS. With a 24-bit
// hardware depth buffer this measures ~24 bits; after restricting glDepthRange
// to 1/256 of the depth range (used when the driver exposes no 16-bit config)
// it measures ~16 bits, reproducing 16-bit depth quantization faithfully.
// ---------------------------------------------------------------------------
static GLuint probe_compile(GLenum type, const char *src) {
    GLuint s = glCreateShader(type);
    glShaderSource(s, 1, &src, NULL);
    glCompileShader(s);
    GLint ok = 0;
    glGetShaderiv(s, GL_COMPILE_STATUS, &ok);
    if (!ok) { glDeleteShader(s); return 0; }
    return s;
}

static int probe_measure_effective_depth_bits(void) {
    static const char *vs_src =
        "attribute vec2 a_p;\n"
        "uniform float u_z;\n"
        "void main() { gl_Position = vec4(a_p, u_z, 1.0); }\n";
    static const char *fs_src =
        "precision mediump float;\n"
        "uniform vec4 u_c;\n"
        "void main() { gl_FragColor = u_c; }\n";
    GLuint vs = probe_compile(GL_VERTEX_SHADER, vs_src);
    GLuint fs = probe_compile(GL_FRAGMENT_SHADER, fs_src);
    if (!vs || !fs) { if (vs) glDeleteShader(vs); if (fs) glDeleteShader(fs); return 0; }
    GLuint prog = glCreateProgram();
    glAttachShader(prog, vs);
    glAttachShader(prog, fs);
    glBindAttribLocation(prog, 0, "a_p");
    glLinkProgram(prog);
    glDeleteShader(vs);
    glDeleteShader(fs);
    GLint linked = 0;
    glGetProgramiv(prog, GL_LINK_STATUS, &linked);
    if (!linked) { glDeleteProgram(prog); return 0; }
    GLint u_z = glGetUniformLocation(prog, "u_z");
    GLint u_c = glGetUniformLocation(prog, "u_c");

    const int pw = 32, ph = 32;
    GLuint fbo = 0, crb = 0, drb = 0;
    glGenFramebuffers(1, &fbo);
    glBindFramebuffer(GL_FRAMEBUFFER, fbo);
    glGenRenderbuffers(1, &crb);
    glBindRenderbuffer(GL_RENDERBUFFER, crb);
    glRenderbufferStorage(GL_RENDERBUFFER, GL_RGBA8, pw, ph);
    glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_RENDERBUFFER, crb);
    glGenRenderbuffers(1, &drb);
    glBindRenderbuffer(GL_RENDERBUFFER, drb);
    glRenderbufferStorage(GL_RENDERBUFFER, GL_DEPTH_COMPONENT16, pw, ph);
    glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_DEPTH_ATTACHMENT, GL_RENDERBUFFER, drb);
    if (glCheckFramebufferStatus(GL_FRAMEBUFFER) != GL_FRAMEBUFFER_COMPLETE) {
        glBindFramebuffer(GL_FRAMEBUFFER, 0);
        glDeleteFramebuffers(1, &fbo);
        glDeleteRenderbuffers(1, &crb);
        glDeleteRenderbuffers(1, &drb);
        glDeleteProgram(prog);
        return 0;
    }

    static const float quad[8] = { -1.f, -1.f, 1.f, -1.f, -1.f, 1.f, 1.f, 1.f };
    GLuint vbo = 0;
    glGenBuffers(1, &vbo);
    glBindBuffer(GL_ARRAY_BUFFER, vbo);
    glBufferData(GL_ARRAY_BUFFER, sizeof(quad), quad, GL_STATIC_DRAW);

    glViewport(0, 0, pw, ph);
    glDisable(GL_BLEND);
    glDisable(GL_SCISSOR_TEST);
    glDisable(GL_CULL_FACE);
    glEnable(GL_DEPTH_TEST);
    glDepthFunc(GL_LESS);
    glDepthMask(GL_TRUE);
    glColorMask(GL_TRUE, GL_TRUE, GL_TRUE, GL_TRUE);
    glUseProgram(prog);
    glEnableVertexAttribArray(0);
    glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, 0, (const void *)0);

    // Returns 1 if the closer green quad (z = -eps) wins at mid depth.
    // Uses a small loop so the helpers stay inline and side-effect free.
    int probes = 0;
    unsigned char px[4];
    float lo = 1e-9f, hi = 4e-4f;
    for (int it = 0; it < 44; it++) {
        float eps = 0.5f * (lo + hi);
        glClearColor(0.f, 0.f, 0.f, 1.f);
        glClear(GL_COLOR_BUFFER_BIT | GL_DEPTH_BUFFER_BIT);
        glUniform1f(u_z, 0.0f);
        glUniform4f(u_c, 1.f, 0.f, 0.f, 1.f);
        glDrawArrays(GL_TRIANGLE_STRIP, 0, 4);
        glUniform1f(u_z, -eps);
        glUniform4f(u_c, 0.f, 1.f, 0.f, 1.f);
        glDrawArrays(GL_TRIANGLE_STRIP, 0, 4);
        glFinish();
        memset(px, 0, sizeof(px));
        glReadPixels(pw / 2, ph / 2, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE, px);
        probes++;
        if (px[1] > 128 && px[0] < 128) hi = eps; else lo = eps;
    }
    // hi is approximately half a depth step in NDC units: step_ndc ~= 2*hi,
    // effective bits across the [-1,1] NDC range = log2(2 / (2*hi)) = log2(1/hi).
    double bits = log2(1.0 / (double)hi);
    int out_bits = (int)llround(bits);
    if (probes < 44) out_bits = 0;

    glDisable(GL_DEPTH_TEST);
    glDisableVertexAttribArray(0);
    glBindBuffer(GL_ARRAY_BUFFER, 0);
    glUseProgram(0);
    glBindFramebuffer(GL_FRAMEBUFFER, 0);
    glDeleteBuffers(1, &vbo);
    glDeleteFramebuffers(1, &fbo);
    glDeleteRenderbuffers(1, &crb);
    glDeleteRenderbuffers(1, &drb);
    glDeleteProgram(prog);
    return out_bits;
}

static int egl_setup(int w, int h) {
    g_dpy = eglGetDisplay(EGL_DEFAULT_DISPLAY);
    if (g_dpy == EGL_NO_DISPLAY) { fprintf(stderr, "EGL: no default display (0x%x)\n", eglGetError()); return 0; }
    EGLint maj = 0, min = 0;
    if (!eglInitialize(g_dpy, &maj, &min)) { fprintf(stderr, "EGL: eglInitialize failed (0x%x)\n", eglGetError()); return 0; }
    if (!eglBindAPI(EGL_OPENGL_ES_API)) { fprintf(stderr, "EGL: bind API failed\n"); return 0; }

    EGLint cfg_attr[] = {
        EGL_SURFACE_TYPE, EGL_PBUFFER_BIT,
        EGL_RENDERABLE_TYPE, EGL_OPENGL_ES2_BIT,
        EGL_RED_SIZE, 8, EGL_GREEN_SIZE, 8, EGL_BLUE_SIZE, 8, EGL_ALPHA_SIZE, 8,
        EGL_DEPTH_SIZE, g_depth_bits_req,
        EGL_NONE
    };
    EGLConfig cfgs[64];
    EGLint ncfg = 0;
    if (!eglChooseConfig(g_dpy, cfg_attr, cfgs, 64, &ncfg) || ncfg == 0) {
        fprintf(stderr, "EGL: no pbuffer config (0x%x)\n", eglGetError());
        return 0;
    }
    // Prefer a config whose depth size is exactly the requested bits so
    // --depth-bits 16 really exercises 16-bit depth (APK-like).
    EGLConfig cfg = cfgs[0];
    int best_depth = -1;
    int best_score = 0x7fffffff;
    for (int i = 0; i < ncfg && i < 64; i++) {
        EGLint d = 0;
        if (!eglGetConfigAttrib(g_dpy, cfgs[i], EGL_DEPTH_SIZE, &d)) continue;
        int score;
        if (d == g_depth_bits_req) score = 0;
        else if (d >= g_depth_bits_req) score = 1000 + (d - g_depth_bits_req);
        else score = 100000 + (g_depth_bits_req - d);
        if (score < best_score) { best_score = score; best_depth = d; cfg = cfgs[i]; }
    }
    g_depth_bits_cfg = best_depth;
    EGLint pb_attr[] = { EGL_WIDTH, w, EGL_HEIGHT, h, EGL_NONE };
    g_surf = eglCreatePbufferSurface(g_dpy, cfg, pb_attr);
    if (g_surf == EGL_NO_SURFACE) { fprintf(stderr, "EGL: pbuffer create failed (0x%x)\n", eglGetError()); return 0; }
    EGLint ctx_attr[] = { EGL_CONTEXT_CLIENT_VERSION, 2, EGL_NONE };
    g_ctx = eglCreateContext(g_dpy, cfg, EGL_NO_CONTEXT, ctx_attr);
    if (g_ctx == EGL_NO_CONTEXT) { fprintf(stderr, "EGL: context create failed (0x%x)\n", eglGetError()); return 0; }
    if (!eglMakeCurrent(g_dpy, g_surf, g_surf, g_ctx)) { fprintf(stderr, "EGL: makeCurrent failed (0x%x)\n", eglGetError()); return 0; }
    {
        GLint db = 0;
        glGetIntegerv(GL_DEPTH_BITS, &db);
        g_depth_egl_actual = (int)db;
        g_depth_bits_actual = (int)db;
        g_depth_mode_emu16 = 0;
        if (g_depth_bits_req == 16 && g_depth_bits_actual != 16) {
            // This EGL driver exposes only 24-bit depth configs (no 16-bit
            // config; DEPTH_COMPONENT16 renderbuffers are promoted to 24).
            // For trustworthy APK-like 16-bit depth testing, restrict the
            // window depth range to 1/256 of [0,1]: the 24-bit depth buffer
            // then stores exactly 16 bits of effective depth resolution.
            // Depth clipping still happens in clip space, so no geometry is
            // clipped by the range change; only quantization matches 16-bit.
            glDepthRangef(0.0f, 1.0f / 256.0f);
            g_depth_mode_emu16 = 1;
        }
        g_depth_probe_bits = probe_measure_effective_depth_bits();
        // Probe threshold sits between 0 and 1 depth quantum depending on the
        // base depth fractional position, so allow +/-1 bit measurement noise.
        int ok = (g_depth_bits_req <= 16)
            ? (g_depth_probe_bits >= 14 && g_depth_probe_bits <= 18)
            : (g_depth_bits_req >= 24 && g_depth_probe_bits >= 23 && g_depth_bits_actual >= 24);
        if (g_verbose || !ok) {
            fprintf(stderr, "depth: requested=%d egl_config_depth=%d GL_DEPTH_BITS=%d "
                            "mode=%s probe_effective_bits=%d verified=%d\n",
                    g_depth_bits_req, g_depth_bits_cfg, g_depth_bits_actual,
                    g_depth_mode_emu16 ? "range_scale_1/256_16bit" : "native",
                    g_depth_probe_bits, ok);
        }
        if (!ok) {
            fprintf(stderr, "EGL: requested %d-bit effective depth but measured %d-bit "
                            "(GL_DEPTH_BITS=%d config=%d)\n",
                    g_depth_bits_req, g_depth_probe_bits, g_depth_bits_actual, g_depth_bits_cfg);
            return 0;
        }
    }
    {
        const char *gver = (const char *)glGetString(GL_VERSION);
        g_gles_major = 0;
        g_gles_minor = 0;
        g_gles_profile = -1;
        if (gver && sscanf(gver, "OpenGL ES %d.%d", &g_gles_major, &g_gles_minor) == 2) {
            if (g_gles_major < 3) g_gles_profile = 0;
            else if (g_gles_minor >= 2) g_gles_profile = 3;
            else if (g_gles_minor == 1) g_gles_profile = 2;
            else g_gles_profile = 1;
        }
    }
    if (g_verbose) {
        fprintf(stderr, "GL: %s | %s | %s\n", glGetString(GL_VENDOR), glGetString(GL_RENDERER), glGetString(GL_VERSION));
    }
    glPixelStorei(GL_PACK_ALIGNMENT, 1);
    return 1;
}

static void egl_teardown(void) {
    if (g_dpy != EGL_NO_DISPLAY) {
        eglMakeCurrent(g_dpy, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
        if (g_ctx != EGL_NO_CONTEXT) eglDestroyContext(g_dpy, g_ctx);
        if (g_surf != EGL_NO_SURFACE) eglDestroySurface(g_dpy, g_surf);
        eglTerminate(g_dpy);
    }
}

// ---------------------------------------------------------------------------
// 2D replay / capture
// ---------------------------------------------------------------------------
static inline void blend_px(uint8_t *p, uint32_t rgba) {
    uint8_t a = (uint8_t)(rgba & 0xFF);
    if (a == 0) return;
    uint8_t sr = (uint8_t)((rgba >> 24) & 0xFF);
    uint8_t sg = (uint8_t)((rgba >> 16) & 0xFF);
    uint8_t sb = (uint8_t)((rgba >> 8) & 0xFF);
    if (a == 255) {
        p[0] = sr; p[1] = sg; p[2] = sb; p[3] = 255;
    } else {
        uint32_t ia = 255u - a;
        p[0] = (uint8_t)((sr * a + p[0] * ia + 127u) / 255u);
        p[1] = (uint8_t)((sg * a + p[1] * ia + 127u) / 255u);
        p[2] = (uint8_t)((sb * a + p[2] * ia + 127u) / 255u);
        p[3] = 255;
    }
}

static void fill_rect(uint8_t *fb, int w, int h, int x1, int y1, int x2, int y2, uint32_t rgba) {
    if (x1 < 0) x1 = 0;
    if (y1 < 0) y1 = 0;
    if (x2 > w) x2 = w;
    if (y2 > h) y2 = h;
    if (x2 <= x1 || y2 <= y1) return;
    for (int y = y1; y < y2; y++) {
        uint8_t *row = fb + (size_t)y * (size_t)w * 4;
        for (int x = x1; x < x2; x++) blend_px(row + (size_t)x * 4, rgba);
    }
}

static void draw_line_sw(uint8_t *fb, int w, int h, int x1, int y1, int x2, int y2, uint32_t rgba) {
    if (y1 == y2) {
        int xa = x1 < x2 ? x1 : x2, xb = x1 < x2 ? x2 : x1;
        fill_rect(fb, w, h, xa, y1, xb + 1, y1 + 1, rgba);
        return;
    }
    if (x1 == x2) {
        int ya = y1 < y2 ? y1 : y2, yb = y1 < y2 ? y2 : y1;
        fill_rect(fb, w, h, x1, ya, x1 + 1, yb + 1, rgba);
        return;
    }
    int dx = abs(x2 - x1), sx = x1 < x2 ? 1 : -1;
    int dy = -abs(y2 - y1), sy = y1 < y2 ? 1 : -1;
    int err = dx + dy;
    for (;;) {
        if (x1 >= 0 && x1 < w && y1 >= 0 && y1 < h) blend_px(fb + ((size_t)y1 * (size_t)w + (size_t)x1) * 4, rgba);
        if (x1 == x2 && y1 == y2) break;
        int e2 = 2 * err;
        if (e2 >= dy) { err += dy; x1 += sx; }
        if (e2 <= dx) { err += dx; y1 += sy; }
    }
}

static void replay_ops(uint8_t *fb, int w, int h) {
    for (int i = 0; i < g_ops_len; i++) {
        const DrawOp *op = &g_ops[i];
        if (op->type == 0) fill_rect(fb, w, h, op->x1, op->y1, op->x2, op->y2, op->rgba);
        else draw_line_sw(fb, w, h, op->x1, op->y1, op->x2, op->y2, op->rgba);
    }
}

static void ensure_parent_dirs(const char *path) {
    char tmp[1024];
    snprintf(tmp, sizeof(tmp), "%s", path);
    for (char *p = tmp + 1; *p; p++) {
        if (*p == '/') {
            *p = 0;
            mkdir(tmp, 0777);
            *p = '/';
        }
    }
}

static int has_suffix_ci(const char *s, const char *suffix) {
    size_t n = strlen(s), m = strlen(suffix);
    if (n < m) return 0;
    s += n - m;
    for (size_t i = 0; i < m; i++) {
        char a = s[i], b = suffix[i];
        if (a >= 'A' && a <= 'Z') a = (char)(a - 'A' + 'a');
        if (b >= 'A' && b <= 'Z') b = (char)(b - 'A' + 'a');
        if (a != b) return 0;
    }
    return 1;
}

static int write_ppm(const char *path, const uint8_t *fb, int w, int h) {
    FILE *f = fopen(path, "wb");
    if (!f) { fprintf(stderr, "capture: cannot open %s\n", path); return 0; }
    fprintf(f, "P6\n%d %d\n255\n", w, h);
    for (size_t i = 0; i < (size_t)w * (size_t)h; i++) {
        uint8_t rgb[3] = { fb[i * 4], fb[i * 4 + 1], fb[i * 4 + 2] };
        fwrite(rgb, 1, 3, f);
    }
    int ok = (ferror(f) == 0);
    if (fclose(f) != 0) ok = 0;
    if (!ok) fprintf(stderr, "capture: write failed for %s\n", path);
    return ok;
}

// Minimal self-contained PNG encoder: valid PNG using stored (uncompressed)
// deflate blocks. The wrapper recompresses with Pillow when available.
static uint32_t png_crc_update(uint32_t crc, const uint8_t *data, size_t len) {
    for (size_t i = 0; i < len; i++) {
        crc ^= data[i];
        for (int k = 0; k < 8; k++) crc = (crc >> 1) ^ (0xEDB88320u & (uint32_t)(-(int32_t)(crc & 1u)));
    }
    return crc;
}

static void png_put_be32(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v >> 24); p[1] = (uint8_t)(v >> 16);
    p[2] = (uint8_t)(v >> 8); p[3] = (uint8_t)v;
}

static int png_write_chunk(FILE *f, const char *type, const uint8_t *data, uint32_t len) {
    uint8_t hdr[8];
    png_put_be32(hdr, len);
    memcpy(hdr + 4, type, 4);
    if (fwrite(hdr, 1, 8, f) != 8) return 0;
    if (len > 0 && fwrite(data, 1, len, f) != len) return 0;
    uint32_t crc = png_crc_update(0xFFFFFFFFu, (const uint8_t *)type, 4);
    if (len > 0) crc = png_crc_update(crc, data, len);
    uint8_t crc_be[4];
    png_put_be32(crc_be, crc ^ 0xFFFFFFFFu);
    return fwrite(crc_be, 1, 4, f) == 4;
}

static int write_png(const char *path, const uint8_t *fb, int w, int h) {
    size_t row_bytes = 1 + (size_t)w * 3;
    size_t raw_len = row_bytes * (size_t)h;
    uint8_t *raw = (uint8_t *)malloc(raw_len);
    if (!raw) { fprintf(stderr, "capture: out of memory\n"); return 0; }
    for (int y = 0; y < h; y++) {
        uint8_t *dst = raw + (size_t)y * row_bytes;
        dst[0] = 0; // filter: None
        for (int x = 0; x < w; x++) {
            const uint8_t *src = fb + ((size_t)y * (size_t)w + (size_t)x) * 4;
            dst[1 + x * 3] = src[0];
            dst[2 + x * 3] = src[1];
            dst[3 + x * 3] = src[2];
        }
    }
    // Adler-32 of the raw scanline stream.
    uint32_t s1 = 1, s2 = 0;
    for (size_t i = 0; i < raw_len; i++) {
        s1 = (s1 + raw[i]) % 65521u;
        s2 = (s2 + s1) % 65521u;
    }
    uint32_t adler = (s2 << 16) | s1;

    size_t nblocks = (raw_len + 65534u) / 65535u;
    if (nblocks == 0) nblocks = 1;
    size_t idat_len = 2 + nblocks * 5 + raw_len + 4;
    uint8_t *idat = (uint8_t *)malloc(idat_len);
    if (!idat) { free(raw); fprintf(stderr, "capture: out of memory\n"); return 0; }
    size_t o = 0;
    idat[o++] = 0x78; idat[o++] = 0x01; // zlib header (no dict, fastest)
    size_t off = 0;
    while (off < raw_len || off == 0) {
        size_t n = raw_len - off;
        if (n > 65535u) n = 65535u;
        int final = (off + n >= raw_len) ? 1 : 0;
        idat[o++] = final ? 0x01 : 0x00; // stored block header
        idat[o++] = (uint8_t)(n & 0xFF);
        idat[o++] = (uint8_t)((n >> 8) & 0xFF);
        uint16_t nlen = (uint16_t)~(uint16_t)n;
        idat[o++] = (uint8_t)(nlen & 0xFF);
        idat[o++] = (uint8_t)((nlen >> 8) & 0xFF);
        memcpy(idat + o, raw + off, n);
        o += n;
        off += n;
        if (n == 0) break;
    }
    png_put_be32(idat + o, adler); o += 4;

    ensure_parent_dirs(path);
    FILE *f = fopen(path, "wb");
    if (!f) { free(idat); free(raw); fprintf(stderr, "capture: cannot open %s\n", path); return 0; }
    static const uint8_t sig[8] = { 137, 80, 78, 71, 13, 10, 26, 10 };
    uint8_t ihdr[13];
    png_put_be32(ihdr, (uint32_t)w);
    png_put_be32(ihdr + 4, (uint32_t)h);
    ihdr[8] = 8;  // bit depth
    ihdr[9] = 2;  // color type: truecolor RGB
    ihdr[10] = 0; ihdr[11] = 0; ihdr[12] = 0;
    int ok = (fwrite(sig, 1, 8, f) == 8) &&
             png_write_chunk(f, "IHDR", ihdr, sizeof(ihdr)) &&
             png_write_chunk(f, "IDAT", idat, (uint32_t)o) &&
             png_write_chunk(f, "IEND", NULL, 0);
    if (ferror(f)) ok = 0;
    if (fclose(f) != 0) ok = 0;
    free(idat);
    free(raw);
    if (!ok) fprintf(stderr, "capture: write failed for %s\n", path);
    return ok;
}

static int capture_image(const char *path, int w, int h) {
    glFinish();
    uint8_t *raw = (uint8_t *)malloc((size_t)w * (size_t)h * 4);
    uint8_t *fb = (uint8_t *)malloc((size_t)w * (size_t)h * 4);
    if (!raw || !fb) { fprintf(stderr, "capture: out of memory\n"); free(raw); free(fb); return 0; }
    glReadPixels(0, 0, w, h, GL_RGBA, GL_UNSIGNED_BYTE, raw);
    GLenum err = glGetError();
    if (err != GL_NO_ERROR) { fprintf(stderr, "capture: glReadPixels error 0x%x\n", err); }
    for (int y = 0; y < h; y++) {
        memcpy(fb + (size_t)y * (size_t)w * 4, raw + (size_t)(h - 1 - y) * (size_t)w * 4, (size_t)w * 4);
    }
    replay_ops(fb, w, h);
    int ok;
    if (has_suffix_ci(path, ".png")) ok = write_png(path, fb, w, h);
    else { ensure_parent_dirs(path); ok = write_ppm(path, fb, w, h); }
    free(raw);
    free(fb);
    if (ok && g_verbose) fprintf(stderr, "captured %s (%dx%d, %d draw ops)\n", path, w, h, g_ops_len);
    return ok;
}

static void print_stats(const char *tag) {
    FbwGlDebugStats s;
    fbw_gl_debug_query(&s);
    fprintf(stderr,
            "stats[%s]: depth_bits=%d depth_probe_bits=%d depth_emu=%d highp=%d frame=%d draws=%d verts=%d tris=%d elems=%d "
            "upload_bytes=%d upload_calls=%d bufdata=%d bufsub=%d "
            "rebuild_us=%d dyn_us=%d upload_us=%d render_us=%d avg_us=%d max_us=%d frames=%d "
            "l0_shell=%d l1_shell=%d b2=%d b3=%d "
            "nb=%d/%d/%d inw=%d/%d/%d l1inw=%d/%d/%d dynv=%d lights=%d ents=%d "
            "mesh_builds=%d mesh_verts=%d mesh_quads=%d "
            "bufdata_total=%d bufsub_total=%d upload_total=%d "
            "index_mode=%d slab_used=%d slab_total=%d slabs=%d "
            "handshake_ok=%d gl_state=[ab=%d eb=%d prog=%d dt=%d dm=%d cull=%d blend=%d a2=%d] "
            "passes=[sky=%d/%d m3f=%d/%d m3n=%d/%d m2f=%d/%d m2n=%d/%d l1f=%d/%d l1n=%d/%d l0f=%d/%d l0n=%d/%d dyn=%d/%d] "
            "r0=[abi=%d live_handles=%d staged=%d committed=%d rej=%d/%d/%d/%d obsolete=%d "
            "worker=%d/%d/%d asset_bytes=%d alloc_stalls=%d bundles=%d/%d/%d/%d "
            "gen=[draw=%d build=%d req=%d ready=%d swaps=%d cancel=%d] retire_waits=%d "
            "invariants=[bundle=%d holepass=%d holemiss=%d prevmiss=%d] slot_scans=%d "
            "legacy_vbo_uploads=%d cross=[commits=%d builds=%d] transforms=%d] "
            "gles=%d.%d profile=%d\n",
            tag,
            s.depth_bits, g_depth_probe_bits, g_depth_mode_emu16, s.shader_highp,
            s.frame_index, s.draw_calls, s.draw_vertices,
            s.draw_triangles, s.draw_elements_calls,
            s.upload_bytes, s.upload_calls, s.buffer_data_calls, s.buffer_subdata_calls,
            s.t_rebuild_us, s.t_dynamic_us, s.t_upload_us, s.t_render_us,
            s.t_render_avg_us, s.t_render_max_us, s.lifetime_frames,
            s.l0_shell_verts, s.l1_shell_verts, s.band2_verts, s.band3_verts,
            s.neighbor_valid, s.neighbor_with_geo, s.neighbor_dirty,
            s.inward_valid, s.inward_grid_on, s.inward_dirty,
            s.l1_inward_valid, s.l1_inward_grid_on, s.l1_inward_dirty,
            s.dynamic_verts, s.lights, s.entities,
            s.mesh_builds, s.mesh_verts_emitted, s.mesh_quads_emitted,
            s.gl_buffer_data_total, s.gl_buffer_subdata_total, s.upload_bytes_total,
            s.index_mode, s.slab_bytes_used, s.slab_bytes_total, s.slabs,
            s.gl_state_handshake_ok, s.gl_state_array_buffer, s.gl_state_element_buffer,
            s.gl_state_program,
            s.gl_state_depth_test, s.gl_state_depth_mask, s.gl_state_cull_face,
            s.gl_state_blend, s.gl_state_attrib2,
            s.pass_calls[0], s.pass_vertices[0], s.pass_calls[1], s.pass_vertices[1],
            s.pass_calls[2], s.pass_vertices[2], s.pass_calls[3], s.pass_vertices[3],
            s.pass_calls[4], s.pass_vertices[4], s.pass_calls[5], s.pass_vertices[5],
            s.pass_calls[6], s.pass_vertices[6], s.pass_calls[7], s.pass_vertices[7],
            s.pass_calls[8], s.pass_vertices[8], s.pass_calls[9], s.pass_vertices[9],
            s.abi, s.live_handles, s.staged_snapshots, s.committed_snapshots,
            s.rejected_pushes, s.rejected_commits, s.rejected_binds, s.rejected_destroys,
            s.obsolete_assets, s.worker_queued, s.worker_running, s.worker_dropped,
            s.asset_bytes, s.alloc_stalls, s.bundles_desired, s.bundles_waiting,
            s.bundles_published, s.bundles_swapped,
            s.draw_generation, s.building_generation, s.generation_required,
            s.generation_ready, s.generation_swap_count, s.generation_cancelled,
            s.retire_waits, s.bundle_invariant_violations, s.hole_preview_pass_mismatches,
            s.hole_without_preview_draws, s.preview_without_hole_draws, s.slot_scans,
            s.legacy_vbo_uploads, s.snapshot_commits_on_cross, s.mesh_builds_on_cross,
            s.transform_updates, g_gles_major, g_gles_minor, g_gles_profile);
}

static void stats_csv_open(const char *path) {
    g_stats_csv = fopen(path, "w");
    if (!g_stats_csv) { fprintf(stderr, "[fbw_preview] cannot open stats csv %s\n", path); return; }
    fprintf(g_stats_csv,
            "frame,draws,verts,tris,elems,upload_bytes,upload_calls,bufdata,bufsub,"
            "rebuild_us,dyn_us,upload_us,render_us,"
            "l0_shell,l1_shell,b2,b3,nb_valid,nb_geo,nb_dirty,"
            "inw_valid,inw_grid,inw_dirty,l1_inw_grid,l1_inw_dirty,"
            "mesh_builds,mesh_quads,depth_bits,highp,index_mode,slab_used,slab_total,"
            "abi,live_handles,staged_snapshots,committed_snapshots,"
            "rejected_pushes,rejected_commits,rejected_binds,rejected_destroys,"
            "obsolete_assets,worker_queued,worker_running,worker_dropped,asset_bytes,"
            "alloc_stalls,bundles_desired,bundles_waiting,bundles_published,bundles_swapped,"
            "draw_generation,building_generation,generation_required,generation_ready,"
            "generation_swap_count,generation_cancelled,retire_waits,"
            "bundle_invariant_violations,hole_preview_pass_mismatches,"
            "hole_without_preview_draws,preview_without_hole_draws,slot_scans,"
            "legacy_vbo_uploads,snapshot_commits_on_cross,mesh_builds_on_cross,transform_updates\n");
}

static void stats_csv_row(void) {
    if (!g_stats_csv) return;
    FbwGlDebugStats s;
    fbw_gl_debug_query(&s);
    fprintf(g_stats_csv,
            "%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,"
            "%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,"
            "%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,"
            "%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d\n",
            s.frame_index, s.draw_calls, s.draw_vertices, s.draw_triangles, s.draw_elements_calls,
            s.upload_bytes, s.upload_calls, s.buffer_data_calls, s.buffer_subdata_calls,
            s.t_rebuild_us, s.t_dynamic_us, s.t_upload_us, s.t_render_us,
            s.l0_shell_verts, s.l1_shell_verts, s.band2_verts, s.band3_verts,
            s.neighbor_valid, s.neighbor_with_geo, s.neighbor_dirty,
            s.inward_valid, s.inward_grid_on, s.inward_dirty, s.l1_inward_grid_on, s.l1_inward_dirty,
            s.mesh_builds, s.mesh_quads_emitted, s.depth_bits, s.shader_highp,
            s.index_mode, s.slab_bytes_used, s.slab_bytes_total,
            s.abi, s.live_handles, s.staged_snapshots, s.committed_snapshots,
            s.rejected_pushes, s.rejected_commits, s.rejected_binds, s.rejected_destroys,
            s.obsolete_assets, s.worker_queued, s.worker_running, s.worker_dropped,
            s.asset_bytes, s.alloc_stalls, s.bundles_desired, s.bundles_waiting,
            s.bundles_published, s.bundles_swapped,
            s.draw_generation, s.building_generation, s.generation_required,
            s.generation_ready, s.generation_swap_count, s.generation_cancelled,
            s.retire_waits, s.bundle_invariant_violations, s.hole_preview_pass_mismatches,
            s.hole_without_preview_draws, s.preview_without_hole_draws, s.slot_scans,
            s.legacy_vbo_uploads, s.snapshot_commits_on_cross, s.mesh_builds_on_cross,
            s.transform_updates);
}

static void stats_csv_close(void) {
    if (g_stats_csv) { fclose(g_stats_csv); g_stats_csv = NULL; }
}

// ---------------------------------------------------------------------------
// R0 preview assertions: map stats field names to the debug ABI / preview
// state, and evaluate `expect <field> <op> <value>` script lines (also accepts
// `expect <field>=<value>`, `<field>>=<value>`, or bare truthy `<field>`).
// ---------------------------------------------------------------------------
static int stat_field_value(const char *name, long *out) {
    if (!name || !out) return 0;
    FbwGlDebugStats s;
    fbw_gl_debug_query(&s);
#define FBW_STAT_FIELD(n, v) \
    do { if (strcmp(name, (n)) == 0) { *out = (long)(v); return 1; } } while (0)
    // Existing preview/legacy stats (aliases match print_stats labels).
    FBW_STAT_FIELD("abi", s.abi);
    FBW_STAT_FIELD("depth_bits", s.depth_bits);
    FBW_STAT_FIELD("depth_probe_bits", g_depth_probe_bits);
    FBW_STAT_FIELD("depth_emu", g_depth_mode_emu16);
    FBW_STAT_FIELD("highp", s.shader_highp);
    FBW_STAT_FIELD("gl_ready", s.gl_ready);
    FBW_STAT_FIELD("gles_major", g_gles_major);
    FBW_STAT_FIELD("gles_minor", g_gles_minor);
    FBW_STAT_FIELD("gles_profile", g_gles_profile);
    FBW_STAT_FIELD("frame", s.frame_index);
    FBW_STAT_FIELD("draws", s.draw_calls);
    FBW_STAT_FIELD("verts", s.draw_vertices);
    FBW_STAT_FIELD("tris", s.draw_triangles);
    FBW_STAT_FIELD("elems", s.draw_elements_calls);
    FBW_STAT_FIELD("upload_bytes", s.upload_bytes);
    FBW_STAT_FIELD("upload_calls", s.upload_calls);
    FBW_STAT_FIELD("bufdata", s.buffer_data_calls);
    FBW_STAT_FIELD("bufsub", s.buffer_subdata_calls);
    FBW_STAT_FIELD("rebuild_us", s.t_rebuild_us);
    FBW_STAT_FIELD("dyn_us", s.t_dynamic_us);
    FBW_STAT_FIELD("upload_us", s.t_upload_us);
    FBW_STAT_FIELD("render_us", s.t_render_us);
    FBW_STAT_FIELD("avg_us", s.t_render_avg_us);
    FBW_STAT_FIELD("max_us", s.t_render_max_us);
    FBW_STAT_FIELD("frames", s.lifetime_frames);
    FBW_STAT_FIELD("l0_shell", s.l0_shell_verts);
    FBW_STAT_FIELD("l1_shell", s.l1_shell_verts);
    FBW_STAT_FIELD("b2", s.band2_verts);
    FBW_STAT_FIELD("b3", s.band3_verts);
    FBW_STAT_FIELD("nb_valid", s.neighbor_valid);
    FBW_STAT_FIELD("nb_geo", s.neighbor_with_geo);
    FBW_STAT_FIELD("nb_dirty", s.neighbor_dirty);
    FBW_STAT_FIELD("inw_valid", s.inward_valid);
    FBW_STAT_FIELD("inw_grid", s.inward_grid_on);
    FBW_STAT_FIELD("inw_dirty", s.inward_dirty);
    FBW_STAT_FIELD("l1_inw_valid", s.l1_inward_valid);
    FBW_STAT_FIELD("l1_inw_grid", s.l1_inward_grid_on);
    FBW_STAT_FIELD("l1_inw_dirty", s.l1_inward_dirty);
    FBW_STAT_FIELD("dynv", s.dynamic_verts);
    FBW_STAT_FIELD("lights", s.lights);
    FBW_STAT_FIELD("ents", s.entities);
    FBW_STAT_FIELD("mesh_builds", s.mesh_builds);
    FBW_STAT_FIELD("mesh_verts", s.mesh_verts_emitted);
    FBW_STAT_FIELD("mesh_quads", s.mesh_quads_emitted);
    FBW_STAT_FIELD("bufdata_total", s.gl_buffer_data_total);
    FBW_STAT_FIELD("bufsub_total", s.gl_buffer_subdata_total);
    FBW_STAT_FIELD("upload_total", s.upload_bytes_total);
    FBW_STAT_FIELD("index_mode", s.index_mode);
    FBW_STAT_FIELD("slab_used", s.slab_bytes_used);
    FBW_STAT_FIELD("slab_total", s.slab_bytes_total);
    FBW_STAT_FIELD("slabs", s.slabs);
    FBW_STAT_FIELD("handshake_ok", s.gl_state_handshake_ok);
    // R0 v2/assertion counters (ES3 spec §16.8 names).
    FBW_STAT_FIELD("live_handles", s.live_handles);
    FBW_STAT_FIELD("staged_snapshots", s.staged_snapshots);
    FBW_STAT_FIELD("committed_snapshots", s.committed_snapshots);
    FBW_STAT_FIELD("rejected_pushes", s.rejected_pushes);
    FBW_STAT_FIELD("rejected_commits", s.rejected_commits);
    FBW_STAT_FIELD("rejected_binds", s.rejected_binds);
    FBW_STAT_FIELD("rejected_destroys", s.rejected_destroys);
    FBW_STAT_FIELD("obsolete_assets", s.obsolete_assets);
    FBW_STAT_FIELD("worker_queued", s.worker_queued);
    FBW_STAT_FIELD("worker_running", s.worker_running);
    FBW_STAT_FIELD("worker_dropped", s.worker_dropped);
    FBW_STAT_FIELD("asset_bytes", s.asset_bytes);
    FBW_STAT_FIELD("alloc_stalls", s.alloc_stalls);
    FBW_STAT_FIELD("bundles_desired", s.bundles_desired);
    FBW_STAT_FIELD("bundles_waiting", s.bundles_waiting);
    FBW_STAT_FIELD("bundles_published", s.bundles_published);
    FBW_STAT_FIELD("bundles_swapped", s.bundles_swapped);
    FBW_STAT_FIELD("draw_generation", s.draw_generation);
    FBW_STAT_FIELD("building_generation", s.building_generation);
    FBW_STAT_FIELD("generation_required", s.generation_required);
    FBW_STAT_FIELD("generation_ready", s.generation_ready);
    FBW_STAT_FIELD("generation_swap_count", s.generation_swap_count);
    FBW_STAT_FIELD("generation_cancelled", s.generation_cancelled);
    FBW_STAT_FIELD("retire_waits", s.retire_waits);
    FBW_STAT_FIELD("bundle_invariant_violations", s.bundle_invariant_violations);
    FBW_STAT_FIELD("hole_preview_pass_mismatches", s.hole_preview_pass_mismatches);
    FBW_STAT_FIELD("hole_without_preview_draws", s.hole_without_preview_draws);
    FBW_STAT_FIELD("preview_without_hole_draws", s.preview_without_hole_draws);
    FBW_STAT_FIELD("slot_scans", s.slot_scans);
    FBW_STAT_FIELD("legacy_vbo_uploads", s.legacy_vbo_uploads);
    FBW_STAT_FIELD("snapshot_commits_on_cross", s.snapshot_commits_on_cross);
    FBW_STAT_FIELD("mesh_builds_on_cross", s.mesh_builds_on_cross);
    FBW_STAT_FIELD("transform_updates", s.transform_updates);
    // GL state queried directly (LOD/AO state regression guards).
    {
        GLboolean scissor = GL_FALSE;
        GLboolean cmask[4] = {GL_FALSE, GL_FALSE, GL_FALSE, GL_FALSE};
        GLint depth_func = 0, front_face = 0;
        glGetBooleanv(GL_SCISSOR_TEST, &scissor);
        glGetBooleanv(GL_COLOR_WRITEMASK, cmask);
        glGetIntegerv(GL_DEPTH_FUNC, &depth_func);
        glGetIntegerv(GL_FRONT_FACE, &front_face);
        FBW_STAT_FIELD("scissor", scissor != GL_FALSE ? 1 : 0);
        FBW_STAT_FIELD("colormask", (cmask[0] != GL_FALSE) |
                                    ((cmask[1] != GL_FALSE) << 1) |
                                    ((cmask[2] != GL_FALSE) << 2) |
                                    ((cmask[3] != GL_FALSE) << 3));
        FBW_STAT_FIELD("depthfunc", depth_func);
        FBW_STAT_FIELD("frontface", front_face);
    }
#undef FBW_STAT_FIELD
    return 0;
}

static int parse_stat_op(const char **pp, char op[4]) {
    const char *p = *pp;
    if (p[0] == '=' && p[1] == '=') { strcpy(op, "=="); *pp = p + 2; return 1; }
    if (p[0] == '!' && p[1] == '=') { strcpy(op, "!="); *pp = p + 2; return 1; }
    if (p[0] == '<' && p[1] == '=') { strcpy(op, "<="); *pp = p + 2; return 1; }
    if (p[0] == '>' && p[1] == '=') { strcpy(op, ">="); *pp = p + 2; return 1; }
    if (p[0] == '=') { strcpy(op, "=="); *pp = p + 1; return 1; }
    if (p[0] == '<') { strcpy(op, "<");  *pp = p + 1; return 1; }
    if (p[0] == '>') { strcpy(op, ">");  *pp = p + 1; return 1; }
    return 0;
}

static int eval_stat_compare(long actual, const char *op, long want) {
    if (strcmp(op, "==") == 0) return actual == want;
    if (strcmp(op, "!=") == 0) return actual != want;
    if (strcmp(op, ">=") == 0) return actual >= want;
    if (strcmp(op, "<=") == 0) return actual <= want;
    if (strcmp(op, ">") == 0) return actual > want;
    if (strcmp(op, "<") == 0) return actual < want;
    return 0;
}

static int check_stat_assertion(const char *expr, int lineno) {
    char buf[512];
    snprintf(buf, sizeof(buf), "%s", expr ? expr : "");
    char *p = buf;
    while (*p == ' ' || *p == '\t') p++;
    char *name = p;
    while (*p && *p != ' ' && *p != '\t' && *p != '=' && *p != '!' &&
           *p != '<' && *p != '>') p++;
    if (p == name) {
        fprintf(stderr, "ASSERT FAIL script line %d: missing field name in '%s'\n", lineno, expr);
        return 0;
    }
    char saved = *p;
    *p = 0;
    char name_buf[128];
    snprintf(name_buf, sizeof(name_buf), "%s", name);
    *p = saved;
    while (*p == ' ' || *p == '\t') p++;
    char op[4] = "!=";
    long want = 0;
    if (*p == 0) {
        // Bare `expect field` checks truthy/nonzero.
    } else if (*p == '=' || *p == '!' || *p == '<' || *p == '>') {
        if (!parse_stat_op((const char **)&p, op)) {
            fprintf(stderr, "ASSERT FAIL script line %d: bad operator in '%s'\n", lineno, expr);
            return 0;
        }
        while (*p == ' ' || *p == '\t') p++;
        if (*p == 0) {
            fprintf(stderr, "ASSERT FAIL script line %d: missing value in '%s'\n", lineno, expr);
            return 0;
        }
    } else {
        // `expect field value` implies equality.
        strcpy(op, "==");
    }
    char *end = NULL;
    if (*p != 0) {
        want = strtol(p, &end, 0);
        if (!end || *end != 0) {
            while (end && (*end == ' ' || *end == '\t')) end++;
            if (!end || *end != 0) {
                fprintf(stderr, "ASSERT FAIL script line %d: bad value in '%s'\n", lineno, expr);
                return 0;
            }
        }
    }
    long actual = 0;
    if (!stat_field_value(name_buf, &actual)) {
        fprintf(stderr, "ASSERT FAIL script line %d: unknown stat field '%s'\n", lineno, name_buf);
        return 0;
    }
    if (!eval_stat_compare(actual, op, want)) {
        fprintf(stderr, "ASSERT FAIL script line %d: expect %s %s %ld (actual=%ld)\n",
                lineno, name_buf, op, want, actual);
        return 0;
    }
    if (g_verbose) {
        fprintf(stderr, "[assert] line %d: %s %s %ld (actual=%ld) ok\n",
                lineno, name_buf, op, want, actual);
    }
    return 1;
}

// Convenience invariant check for R0+ scenarios: bundle/hole-pass counters
// must be zero (legacy slot_scans/fallback are intentionally not included
// until the v2 path removes them).
static int check_invariants_clean(int lineno) {
    static const char *names[] = {
        "bundle_invariant_violations",
        "hole_preview_pass_mismatches",
        "hole_without_preview_draws",
        "preview_without_hole_draws"
    };
    int ok = 1;
    FbwGlDebugStats s;
    fbw_gl_debug_query(&s);
    long vals[4] = {
        s.bundle_invariant_violations,
        s.hole_preview_pass_mismatches,
        s.hole_without_preview_draws,
        s.preview_without_hole_draws
    };
    for (int i = 0; i < 4; i++) {
        if (vals[i] != 0) {
            fprintf(stderr, "ASSERT FAIL script line %d: %s=%ld (expected 0)\n",
                    lineno, names[i], vals[i]);
            ok = 0;
        }
    }
    if (ok && g_verbose) {
        fprintf(stderr, "[assert] line %d: invariant counters clean ok\n", lineno);
    }
    return ok;
}

// Preview-only synthetic harness check: stats/ABI/invariant plumbing plus
// field-name registration for the script assertion engine. R1 extends the
// C-side selftest (fbw_gl_preview_selftest) with v2 core probes.
static int preview_selftest(void) {
    int fails = fbw_gl_preview_selftest();
    static const char *new_fields[] = {
        "live_handles", "staged_snapshots", "committed_snapshots",
        "rejected_pushes", "rejected_commits", "rejected_binds", "rejected_destroys",
        "obsolete_assets", "worker_queued", "worker_running", "worker_dropped",
        "asset_bytes", "alloc_stalls", "bundles_desired", "bundles_waiting",
        "bundles_published", "bundles_swapped", "draw_generation",
        "building_generation", "generation_required", "generation_ready",
        "generation_swap_count", "generation_cancelled", "retire_waits",
        "bundle_invariant_violations", "hole_preview_pass_mismatches",
        "hole_without_preview_draws", "preview_without_hole_draws", "slot_scans",
        "legacy_vbo_uploads", "snapshot_commits_on_cross", "mesh_builds_on_cross",
        "transform_updates"
    };
    for (size_t i = 0; i < sizeof(new_fields) / sizeof(new_fields[0]); i++) {
        long v = 0;
        if (!stat_field_value(new_fields[i], &v)) {
            fprintf(stderr, "[fbw_preview_selftest] missing stat field '%s'\n", new_fields[i]);
            fails++;
        }
    }
    long v = 0;
    if (!stat_field_value("abi", &v) || v != FBW_GL_DEBUG_ABI) {
        fprintf(stderr, "[fbw_preview_selftest] abi field mismatch\n");
        fails++;
    }
    if (stat_field_value("__no_such_stat_field__", &v)) {
        fprintf(stderr, "[fbw_preview_selftest] unknown field accepted\n");
        fails++;
    }
    if (!check_stat_assertion("abi>=0", 0)) {
        fprintf(stderr, "[fbw_preview_selftest] assertion parser failed valid check\n");
        fails++;
    }
    fprintf(stderr, "[fbw_preview_selftest] preview field/assertion plumbing: %s (%d failures)\n",
            fails ? "FAIL" : "PASS", fails);
    return fails;
}

// ---------------------------------------------------------------------------
// Script / CLI driving
// ---------------------------------------------------------------------------
static double deg2rad(double d) { return d * 3.14159265358979323846 / 180.0; }
static int mm(double v) { return (int)llround(v * 1000.0); }

static void do_tick(int count) {
    for (int i = 0; i < count; i++) {
        g_now_ms += g_dt_ms;
        g_ops_len = 0;
        preview_tick(g_width, g_height);
        stats_csv_row();
    }
}

static int parse_pose_args(const char *cmd, char *line, double *px, double *py, double *pz,
                           double *yaw, double *pitch, double *roll) {
    int n = 0;
    char *tok = strtok(line, " \t\r\n");
    while (tok && n < 6) {
        double v = atof(tok);
        if (n == 0) *px = v;
        else if (n == 1) *py = v;
        else if (n == 2) *pz = v;
        else if (n == 3) *yaw = v;
        else if (n == 4) *pitch = v;
        else if (n == 5) *roll = v;
        n++;
        tok = strtok(NULL, " \t\r\n");
    }
    if (n != 6) { fprintf(stderr, "%s expects 6 numbers: px py pz yaw_deg pitch_deg roll_deg\n", cmd); return 0; }
    return 1;
}

static void print_state(void) {
    fprintf(stderr, "state: screen=%d biome=%d depth=%d frame=(%d,%d,%d) pos=(%.3f, %.3f, %.3f) yaw=%.1f pitch=%.1f hp=%d t=%dms\n",
            preview_get_screen(), preview_get_biome(), preview_get_depth(),
            preview_get_frame_bx(), preview_get_frame_by(), preview_get_frame_bz(),
            preview_get_px_mm() / 1000.0, preview_get_py_mm() / 1000.0, preview_get_pz_mm() / 1000.0,
            preview_get_yaw_mrad() / 1000.0 * 180.0 / 3.141592653589793,
            preview_get_pitch_mrad() / 1000.0 * 180.0 / 3.141592653589793,
            preview_get_hp(), g_now_ms);
}

static void expand_capture_path(const char *src, char *dst, size_t cap) {
    size_t o = 0;
    for (const char *p = src; *p && o + 1 < cap; ) {
        if (strncmp(p, "{w}", 3) == 0) {
            o += (size_t)snprintf(dst + o, cap - o, "%d", g_width);
            p += 3;
        } else if (strncmp(p, "{h}", 3) == 0) {
            o += (size_t)snprintf(dst + o, cap - o, "%d", g_height);
            p += 3;
        } else if (strncmp(p, "{depthbits}", 11) == 0) {
            o += (size_t)snprintf(dst + o, cap - o, "%d", g_depth_bits_req);
            p += 11;
        } else {
            dst[o++] = *p++;
        }
    }
    if (cap > 0) dst[o < cap ? o : cap - 1] = 0;
}

static int run_script(const char *path) {
    FILE *f = fopen(path, "r");
    if (!f) { fprintf(stderr, "cannot open script %s\n", path); return 0; }
    char line[1024];
    int lineno = 0;
    int ok = 1;
    while (fgets(line, sizeof(line), f)) {
        lineno++;
        char *hash = strchr(line, '#');
        if (hash) *hash = 0;
        char *p = line;
        while (*p == ' ' || *p == '\t') p++;
        if (*p == '\n' || *p == '\r' || *p == 0) continue;
        char *cmd = strtok(p, " \t\r\n");
        if (!cmd) continue;
        if (strcmp(cmd, "tick") == 0) {
            char *a = strtok(NULL, " \t\r\n");
            int n = a ? atoi(a) : 1;
            do_tick(n);
        } else if (strcmp(cmd, "dt") == 0) {
            char *a = strtok(NULL, " \t\r\n");
            if (a) g_dt_ms = atoi(a);
        } else if (strcmp(cmd, "down") == 0 || strcmp(cmd, "up") == 0 || strcmp(cmd, "move") == 0) {
            int x = 0, y = 0, pid = 0;
            char *a = strtok(NULL, " \t\r\n");
            char *b = strtok(NULL, " \t\r\n");
            char *c = strtok(NULL, " \t\r\n");
            if (a) x = atoi(a);
            if (b) y = atoi(b);
            if (c) pid = atoi(c);
            int ev = strcmp(cmd, "down") == 0 ? 1 : (strcmp(cmd, "move") == 0 ? 2 : 0);
            preview_pointer(x, y, pid, ev);
        } else if (strcmp(cmd, "tap") == 0) {
            int x = 0, y = 0, pid = 0;
            char *a = strtok(NULL, " \t\r\n");
            char *b = strtok(NULL, " \t\r\n");
            char *c = strtok(NULL, " \t\r\n");
            if (a) x = atoi(a);
            if (b) y = atoi(b);
            if (c) pid = atoi(c);
            preview_pointer(x, y, pid, 1);
            preview_pointer(x, y, pid, 0);
        } else if (strcmp(cmd, "screen") == 0) {
            char *a = strtok(NULL, " \t\r\n");
            if (a) preview_set_screen(atoi(a));
        } else if (strcmp(cmd, "angles") == 0) {
            double yaw = 0, pitch = 0, roll = 0;
            char *a = strtok(NULL, " \t\r\n");
            char *b = strtok(NULL, " \t\r\n");
            char *c = strtok(NULL, " \t\r\n");
            if (a) yaw = atof(a);
            if (b) pitch = atof(b);
            if (c) roll = atof(c);
            preview_set_angles(mm(deg2rad(yaw)), mm(deg2rad(pitch)), mm(deg2rad(roll)));
        } else if (strcmp(cmd, "pose") == 0) {
            double px = 0, py = 0, pz = 0, yaw = 0, pitch = 0, roll = 0;
            char *rest = strtok(NULL, "\r\n");
            char buf[512];
            snprintf(buf, sizeof(buf), "%s", rest ? rest : "");
            if (!parse_pose_args("pose", buf, &px, &py, &pz, &yaw, &pitch, &roll)) { ok = 0; break; }
            preview_set_pose(mm(px), mm(py), mm(pz), mm(deg2rad(yaw)), mm(deg2rad(pitch)), mm(deg2rad(roll)));
        } else if (strcmp(cmd, "flag") == 0) {
            char *a = strtok(NULL, " \t\r\n");
            char *b = strtok(NULL, " \t\r\n");
            if (a && b) preview_set_flag(atoi(a), atoi(b));
        } else if (strcmp(cmd, "clipboard") == 0) {
            char *rest = strtok(NULL, "\r\n");
            snprintf(g_clip_buf, sizeof(g_clip_buf), "%s", rest ? rest : "");
        } else if (strcmp(cmd, "state") == 0) {
            print_state();
        } else if (strcmp(cmd, "stats") == 0) {
            print_stats("script");
        } else if (strcmp(cmd, "resetstats") == 0) {
            fbw_gl_debug_reset();
        } else if (strcmp(cmd, "expect") == 0) {
            char *rest = strtok(NULL, "\r\n");
            if (!check_stat_assertion(rest, lineno)) { ok = 0; break; }
        } else if (strcmp(cmd, "expect_clean") == 0) {
            if (!check_invariants_clean(lineno)) { ok = 0; break; }
        } else if (strcmp(cmd, "selftest") == 0) {
            if (preview_selftest() != 0) { ok = 0; break; }
        } else if (strcmp(cmd, "growout") == 0) {
            preview_debug_grow();
        } else if (strcmp(cmd, "shrink") == 0) {
            int bx = 8, by = 8, bz = 8, blk = 1, steps = 1;
            char *a = strtok(NULL, " \t\r\n");
            char *b = strtok(NULL, " \t\r\n");
            char *c = strtok(NULL, " \t\r\n");
            char *d = strtok(NULL, " \t\r\n");
            char *e = strtok(NULL, " \t\r\n");
            if (a) bx = atoi(a);
            if (b) by = atoi(b);
            if (c) bz = atoi(c);
            if (d) blk = atoi(d);
            if (e) steps = atoi(e);
            preview_debug_shrink(bx, by, bz, blk, steps);
        } else if (strcmp(cmd, "enterspace") == 0) {
            int bx = 8, by = 7, bz = 8;
            char *a = strtok(NULL, " \t\r\n");
            char *b = strtok(NULL, " \t\r\n");
            char *c = strtok(NULL, " \t\r\n");
            if (a) bx = atoi(a);
            if (b) by = atoi(b);
            if (c) bz = atoi(c);
            preview_debug_enter_space(bx, by, bz);
        } else if (strcmp(cmd, "cross") == 0) {
            int axis = 0, dir = 1;
            char *a = strtok(NULL, " \t\r\n");
            char *b = strtok(NULL, " \t\r\n");
            if (a) axis = atoi(a);
            if (b) dir = atoi(b);
            preview_debug_cross(axis, dir);
        } else if (strcmp(cmd, "lod") == 0) {
            int dis = 0, level = 4, radius = 2;
            char *a = strtok(NULL, " \t\r\n");
            char *b = strtok(NULL, " \t\r\n");
            char *c = strtok(NULL, " \t\r\n");
            if (a) dis = atoi(a);
            if (b) level = atoi(b);
            if (c) radius = atoi(c);
            preview_debug_set_lod(dis, level, radius);
        } else if (strcmp(cmd, "setblk") == 0) {
            int x = 8, y = 8, z = 8, blk = 0;
            char *a = strtok(NULL, " \t\r\n");
            char *b = strtok(NULL, " \t\r\n");
            char *c = strtok(NULL, " \t\r\n");
            char *d = strtok(NULL, " \t\r\n");
            if (a) x = atoi(a);
            if (b) y = atoi(b);
            if (c) z = atoi(c);
            if (d) blk = atoi(d);
            preview_debug_set_block(x, y, z, blk);
        } else if (strcmp(cmd, "capture") == 0) {
            char *a = strtok(NULL, " \t\r\n");
            if (!a) { fprintf(stderr, "script line %d: capture needs path\n", lineno); ok = 0; break; }
            char cap_path[1024];
            expand_capture_path(a, cap_path, sizeof(cap_path));
            if (!capture_image(cap_path, g_width, g_height)) { ok = 0; break; }
        } else {
            fprintf(stderr, "script line %d: unknown command '%s'\n", lineno, cmd);
            ok = 0;
            break;
        }
    }
    fclose(f);
    return ok;
}

int main(int argc, char **argv) {
    const char *out_path = NULL;
    const char *script_path = NULL;
    const char *stats_csv_path = NULL;
    int frames = 8;
    int start_ms = 0;
    int auto_capture = -1;
    double pose_px = 0, pose_py = 0, pose_pz = 0, pose_yaw = 0, pose_pitch = 0, pose_roll = 0;
    int have_pose = 0;
    int initial_screen = -1;
    int do_selftest = 0;

    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "--out") == 0 && i + 1 < argc) out_path = argv[++i];
        else if (strcmp(argv[i], "--width") == 0 && i + 1 < argc) g_width = atoi(argv[++i]);
        else if (strcmp(argv[i], "--height") == 0 && i + 1 < argc) g_height = atoi(argv[++i]);
        else if (strcmp(argv[i], "--frames") == 0 && i + 1 < argc) frames = atoi(argv[++i]);
        else if (strcmp(argv[i], "--dt") == 0 && i + 1 < argc) g_dt_ms = atoi(argv[++i]);
        else if (strcmp(argv[i], "--script") == 0 && i + 1 < argc) script_path = argv[++i];
        else if (strcmp(argv[i], "--load") == 0 && i + 1 < argc) snprintf(g_load_file, sizeof(g_load_file), "%s", argv[++i]);
        else if (strcmp(argv[i], "--save") == 0 && i + 1 < argc) snprintf(g_save_file, sizeof(g_save_file), "%s", argv[++i]);
        else if (strcmp(argv[i], "--screen") == 0 && i + 1 < argc) initial_screen = atoi(argv[++i]);
        else if (strcmp(argv[i], "--time-ms") == 0 && i + 1 < argc) start_ms = atoi(argv[++i]);
        else if (strcmp(argv[i], "--depth-bits") == 0 && i + 1 < argc) g_depth_bits_req = atoi(argv[++i]);
        else if (strcmp(argv[i], "--stats") == 0) g_print_stats = 1;
        else if (strcmp(argv[i], "--stats-csv") == 0 && i + 1 < argc) stats_csv_path = argv[++i];
        else if (strcmp(argv[i], "--selftest") == 0) do_selftest = 1;
        else if (strcmp(argv[i], "--quiet") == 0) g_verbose = 0;
        else if (strcmp(argv[i], "--pose") == 0 && i + 6 < argc) {
            pose_px = atof(argv[++i]); pose_py = atof(argv[++i]); pose_pz = atof(argv[++i]);
            pose_yaw = atof(argv[++i]); pose_pitch = atof(argv[++i]); pose_roll = atof(argv[++i]);
            have_pose = 1;
        } else if (strcmp(argv[i], "--help") == 0 || strcmp(argv[i], "-h") == 0) {
            fprintf(stderr,
                "usage: fbw_preview --out out.png|out.ppm [--width W] [--height H] [--frames N] [--dt MS]\n"
                "                   [--pose px py pz yaw_deg pitch_deg roll_deg] [--screen N]\n"
                "                   [--script file] [--load save.bin] [--save save.bin]\n"
                "                   [--time-ms MS] [--depth-bits 16|24] [--stats] [--stats-csv file]\n"
                "                   [--selftest] [--quiet]\n");
            return 0;
        } else {
            fprintf(stderr, "unknown option: %s\n", argv[i]);
            return 2;
        }
    }
    if (!out_path && !script_path && !do_selftest) {
        fprintf(stderr, "error: need --out and/or --script (or --selftest)\n");
        return 2;
    }
    if (!egl_setup(g_width, g_height)) return 1;
    if (do_selftest) {
        int fails = preview_selftest();
        egl_teardown();
        free(g_ops);
        return fails ? 1 : 0;
    }
    if (stats_csv_path) stats_csv_open(stats_csv_path);

    goose_init(argc, argv);
    g_now_ms = start_ms;
    preview_enter();
    if (initial_screen >= 0) preview_set_screen(initial_screen);
    if (have_pose) {
        preview_set_pose(mm(pose_px), mm(pose_py), mm(pose_pz),
                         mm(deg2rad(pose_yaw)), mm(deg2rad(pose_pitch)), mm(deg2rad(pose_roll)));
    }

    int ok = 1;
    if (script_path) {
        ok = run_script(script_path);
    } else {
        do_tick(frames);
    }
    if (ok && out_path) {
        ok = capture_image(out_path, g_width, g_height);
    }
    if (ok && g_verbose) print_state();
    if (ok && g_print_stats) print_stats("final");
    stats_csv_close();

    goose_exit();
    egl_teardown();
    free(g_ops);
    return ok ? 0 : 1;
}
