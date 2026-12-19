// v2_core_selftest.c — preview/test-only host for the fbw_gl.c v2 C core.
//
// Creates a real EGL pbuffer context (the v2 slab allocator/upload scheduler
// uses GL storage), initializes the legacy GL resources once, then runs the
// synthetic registry/snapshot/mesher/allocator/bundle/generation tests that
// are compiled into fbw_gl.c only under -DFBW_PREVIEW_TESTS.
//
// This is not part of the app or the normal preview binary.

#include <EGL/egl.h>
#include <GLES3/gl3.h>
#include <stdio.h>
#include <stdlib.h>

#include "fbw_gl.h"

static EGLDisplay g_dpy = EGL_NO_DISPLAY;
static EGLSurface g_surf = EGL_NO_SURFACE;
static EGLContext g_ctx = EGL_NO_CONTEXT;

static int egl_setup(int w, int h) {
    g_dpy = eglGetDisplay(EGL_DEFAULT_DISPLAY);
    if (g_dpy == EGL_NO_DISPLAY) {
        fprintf(stderr, "v2_selftest: no EGL display\n");
        return 0;
    }
    EGLint maj = 0, min = 0;
    if (!eglInitialize(g_dpy, &maj, &min)) {
        fprintf(stderr, "v2_selftest: eglInitialize failed 0x%x\n", eglGetError());
        return 0;
    }
    if (!eglBindAPI(EGL_OPENGL_ES_API)) {
        fprintf(stderr, "v2_selftest: eglBindAPI failed\n");
        return 0;
    }
    EGLint cfg_attr[] = {
        EGL_SURFACE_TYPE, EGL_PBUFFER_BIT,
        EGL_RENDERABLE_TYPE, EGL_OPENGL_ES2_BIT,
        EGL_RED_SIZE, 8, EGL_GREEN_SIZE, 8, EGL_BLUE_SIZE, 8, EGL_ALPHA_SIZE, 8,
        EGL_DEPTH_SIZE, 24,
        EGL_NONE
    };
    EGLConfig cfg = NULL;
    EGLint ncfg = 0;
    if (!eglChooseConfig(g_dpy, cfg_attr, &cfg, 1, &ncfg) || ncfg == 0) {
        fprintf(stderr, "v2_selftest: no pbuffer config 0x%x\n", eglGetError());
        return 0;
    }
    EGLint pb_attr[] = { EGL_WIDTH, w, EGL_HEIGHT, h, EGL_NONE };
    g_surf = eglCreatePbufferSurface(g_dpy, cfg, pb_attr);
    if (g_surf == EGL_NO_SURFACE) {
        fprintf(stderr, "v2_selftest: pbuffer failed 0x%x\n", eglGetError());
        return 0;
    }
    EGLint ctx_attr[] = { EGL_CONTEXT_CLIENT_VERSION, 2, EGL_NONE };
    g_ctx = eglCreateContext(g_dpy, cfg, EGL_NO_CONTEXT, ctx_attr);
    if (g_ctx == EGL_NO_CONTEXT) {
        fprintf(stderr, "v2_selftest: context failed 0x%x\n", eglGetError());
        return 0;
    }
    if (!eglMakeCurrent(g_dpy, g_surf, g_surf, g_ctx)) {
        fprintf(stderr, "v2_selftest: makeCurrent failed 0x%x\n", eglGetError());
        return 0;
    }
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

int main(void) {
    if (!egl_setup(320, 180)) return 1;
    // Initialize the renderer's GL programs and the shared slab allocator once;
    // the v2 tests then exercise the same slab/upload path as production.
    fbw_gl_scene_begin_frame(320, 180, 0, 1, 0, 0);
    fbw_gl_render_3d();
    int ok = fbw_gl_v2_selftest(1);
    egl_teardown();
    return ok ? 0 : 1;
}
