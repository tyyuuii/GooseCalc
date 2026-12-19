// CHANGES: 2025-11-08 Working rawdrawandroid + Goose calculator + crash reporter (fixed)
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
#include <string.h>
#include <fcntl.h>
#include <unistd.h>
#include <time.h>
#include "os_generic.h"
#include <android/asset_manager.h>
#include <android/asset_manager_jni.h>
#include <android_native_app_glue.h>
#include <android/log.h>
#include <android/sensor.h>
#include <jni.h>
#include "CNFGAndroid.h"
#include "crash.h"
#include "calc_main.h"
#include "fbw_gl.h"

#define CNFG_IMPLEMENTATION
#include "CNFG.h"

volatile int suspended = 0;

extern struct android_app * gapp;

// Defined in the audio section; Goose calls ui_click() only for real button hits.
void sound_click(void);

// === Shared JNI helpers (attach pattern mirrors fbw_set_orientation) ===
// Returns an attached JNIEnv or NULL. On success *out_vm/*out_attached are set
// so the caller can detach with goose_jni_detach().
static JNIEnv* goose_jni_attach(JavaVM **out_vm, int *out_attached) {
    *out_vm = NULL;
    *out_attached = 0;
    if (!gapp || !gapp->activity || !gapp->activity->vm || !gapp->activity->clazz) return NULL;
    JavaVM *vm = gapp->activity->vm;
    JNIEnv *env = NULL;
    jint res = (*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6);
    if (res == JNI_EDETACHED) {
        if ((*vm)->AttachCurrentThread(vm, &env, NULL) != JNI_OK) return NULL;
        *out_attached = 1;
    } else if (res != JNI_OK) {
        return NULL;
    }
    *out_vm = vm;
    return env;
}

static void goose_jni_detach(JavaVM *vm, int attached) {
    if (attached && vm) (*vm)->DetachCurrentThread(vm);
}

// Clears a pending Java exception. Returns nonzero if one was pending.
static int goose_jni_clear_exc(JNIEnv *env) {
    if (!env) return 0;
    if ((*env)->ExceptionCheck(env)) {
        (*env)->ExceptionClear(env);
        return 1;
    }
    return 0;
}

// activity.getWindow().getDecorView() as a local ref (caller must delete), or NULL.
static jobject goose_get_decor_view(JNIEnv *env) {
    if (!env || !gapp || !gapp->activity || !gapp->activity->clazz) return NULL;
    jobject activity = gapp->activity->clazz;
    jobject decor = NULL;
    jclass act_cls = (*env)->GetObjectClass(env, activity);
    if (!act_cls) return NULL;
    jmethodID getWindow = (*env)->GetMethodID(env, act_cls, "getWindow", "()Landroid/view/Window;");
    goose_jni_clear_exc(env);
    if (getWindow) {
        jobject window = (*env)->CallObjectMethod(env, activity, getWindow);
        if (goose_jni_clear_exc(env)) window = NULL;
        if (window) {
            jclass win_cls = (*env)->GetObjectClass(env, window);
            if (win_cls) {
                jmethodID getDecorView = (*env)->GetMethodID(env, win_cls, "getDecorView", "()Landroid/view/View;");
                goose_jni_clear_exc(env);
                if (getDecorView) {
                    decor = (*env)->CallObjectMethod(env, window, getDecorView);
                    if (goose_jni_clear_exc(env)) decor = NULL;
                }
                (*env)->DeleteLocalRef(env, win_cls);
            }
            (*env)->DeleteLocalRef(env, window);
        }
    }
    (*env)->DeleteLocalRef(env, act_cls);
    return decor;
}

// === Crash reporter state (global so Goose can access) ===
static char g_crash_text[4096];
static int  g_crash_len = 0;
static const char* g_data_path = "";
static char g_save_path[512];
static volatile int g_goose_started = 0;

// === Bridge functions for Goose FFI (must be visible for dynamic linking) ===
__attribute__((visibility("default"))) int get_CNFGPenX(void) { return CNFGPenX; }
__attribute__((visibility("default"))) void set_CNFGPenX(int x) { CNFGPenX = x; }
__attribute__((visibility("default"))) int get_CNFGPenY(void) { return CNFGPenY; }
__attribute__((visibility("default"))) void set_CNFGPenY(int y) { CNFGPenY = y; }
__attribute__((visibility("default"))) int get_android_width(void) { return android_width; }
__attribute__((visibility("default"))) int get_android_height(void) { return android_height; }

__attribute__((visibility("default"))) const char* get_data_path(void) { return g_data_path; }
__attribute__((visibility("default"))) const char* get_crash_text(void) { return g_crash_text; }
__attribute__((visibility("default"))) int get_crash_len(void) { return g_crash_len; }
// Dismisses the crash BANNER only. Must NOT unlink the active log file:
// crash_reporter_init already holds g_fd open on it — unlinking would make a
// later crash this session write to an unlinked inode, silently losing the
// report. Log deletion happens solely via crash_clear() on clean exit.
__attribute__((visibility("default"))) void clear_crash(void) { g_crash_len = 0; g_crash_text[0] = 0; }

// Workaround for Goose f32 FFI bug on ARM64
__attribute__((visibility("default"))) void goose_draw_rect(int x1, int y1, int x2, int y2) {
    CNFGTackRectangle((float)x1, (float)y1, (float)x2, (float)y2);
}

// === Integer-only Atomic Auto-Save Persistence (Zero-ABI-hazard FFI) ===
#define FBW_SAVE_MAGIC 0x53574246u /* 'FBWS' */
#define FBW_SAVE_VER   1
#define FBW_SAVE_CAP   65536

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

static const char* fbw_save_dir(void) {
    if (g_save_path[0]) return g_save_path;
    if (g_data_path && g_data_path[0]) return g_data_path;
    return ".";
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
    if (g_save_len >= 0 && g_save_len < FBW_SAVE_CAP) {
        g_save_buf[g_save_len++] = v;
    }
}

static int32_t fbw_save_commit_to_dir(const char *dir) {
    if (!dir || !dir[0] || g_save_len <= 0 || g_save_len > FBW_SAVE_CAP) return 0;
    char tmp_path[600];
    char bin_path[600];
    snprintf(tmp_path, sizeof(tmp_path), "%s/fbw_save.tmp", dir);
    snprintf(bin_path, sizeof(bin_path), "%s/fbw_save.bin", dir);

    int fd = open(tmp_path, O_WRONLY | O_CREAT | O_TRUNC, 0600);
    if (fd < 0) return 0;

    uint32_t hdr[4];
    hdr[0] = FBW_SAVE_MAGIC;
    hdr[1] = (uint32_t)FBW_SAVE_VER;
    hdr[2] = (uint32_t)g_save_len;
    hdr[3] = fbw_save_crc(g_save_buf, g_save_len);

    int ok = (fbw_write_all(fd, hdr, sizeof(hdr)) == 0) &&
             (fbw_write_all(fd, g_save_buf, (size_t)g_save_len * sizeof(int32_t)) == 0);
    close(fd);
    if (!ok) {
        unlink(tmp_path);
        return 0;
    }
    if (rename(tmp_path, bin_path) != 0) {
        unlink(tmp_path);
        return 0;
    }
    return 1;
}

__attribute__((visibility("default"))) int32_t fbw_save_commit(void) {
    const char *dir = fbw_save_dir();
    if (fbw_save_commit_to_dir(dir)) return 1;
    if (g_data_path && g_data_path[0] && strcmp(dir, g_data_path) != 0) {
        return fbw_save_commit_to_dir(g_data_path);
    }
    return 0;
}

static int32_t fbw_load_from_dir(const char *dir) {
    if (!dir || !dir[0]) return 0;
    char bin_path[600];
    snprintf(bin_path, sizeof(bin_path), "%s/fbw_save.bin", dir);
    int fd = open(bin_path, O_RDONLY);
    if (fd < 0) return 0;

    uint32_t hdr[4];
    if (fbw_read_all(fd, hdr, sizeof(hdr)) != 0) { close(fd); return 0; }
    if (hdr[0] != FBW_SAVE_MAGIC || hdr[1] != (uint32_t)FBW_SAVE_VER ||
        hdr[2] == 0 || hdr[2] > (uint32_t)FBW_SAVE_CAP) {
        close(fd);
        return 0;
    }
    int32_t cnt = (int32_t)hdr[2];
    if (fbw_read_all(fd, g_save_buf, (size_t)cnt * sizeof(int32_t)) != 0) {
        close(fd);
        return 0;
    }
    close(fd);
    if (fbw_save_crc(g_save_buf, cnt) != hdr[3]) {
        return 0;
    }
    g_save_len = cnt;
    g_save_pos = 0;
    return cnt;
}

__attribute__((visibility("default"))) int32_t fbw_load_begin(void) {
    g_save_len = 0;
    g_save_pos = 0;
    const char *dir = fbw_save_dir();
    int32_t cnt = fbw_load_from_dir(dir);
    if (cnt > 0) return cnt;
    if (g_data_path && g_data_path[0] && strcmp(dir, g_data_path) != 0) {
        return fbw_load_from_dir(g_data_path);
    }
    return 0;
}

__attribute__((visibility("default"))) int32_t fbw_load_pop_i32(void) {
    if (g_save_pos >= 0 && g_save_pos < g_save_len) {
        return g_save_buf[g_save_pos++];
    }
    return 0;
}

__attribute__((visibility("default"))) void fbw_load_end(void) {
    g_save_len = 0;
    g_save_pos = 0;
}

__attribute__((visibility("default"))) int32_t fbw_save_delete(void) {
    char p[600];
    const char *dir = fbw_save_dir();
    snprintf(p, sizeof(p), "%s/fbw_save.bin", dir); unlink(p);
    snprintf(p, sizeof(p), "%s/fbw_save.tmp", dir); unlink(p);
    if (g_data_path && g_data_path[0] && strcmp(dir, g_data_path) != 0) {
        snprintf(p, sizeof(p), "%s/fbw_save.bin", g_data_path); unlink(p);
        snprintf(p, sizeof(p), "%s/fbw_save.tmp", g_data_path); unlink(p);
    }
    g_save_len = 0;
    g_save_pos = 0;
    return 1;
}

static int32_t fbw_peek_exists_in_dir(const char *dir) {
    if (!dir || !dir[0]) return 0;
    char bin_path[600];
    snprintf(bin_path, sizeof(bin_path), "%s/fbw_save.bin", dir);
    int fd = open(bin_path, O_RDONLY);
    if (fd < 0) return 0;
    uint32_t hdr[4];
    int ok = (fbw_read_all(fd, hdr, sizeof(hdr)) == 0) &&
             hdr[0] == FBW_SAVE_MAGIC &&
             hdr[1] == (uint32_t)FBW_SAVE_VER &&
             hdr[2] > 0 && hdr[2] <= (uint32_t)FBW_SAVE_CAP;
    close(fd);
    return ok ? 1 : 0;
}

__attribute__((visibility("default"))) int32_t fbw_save_exists(void) {
    const char *dir = fbw_save_dir();
    if (fbw_peek_exists_in_dir(dir)) return 1;
    if (g_data_path && g_data_path[0] && strcmp(dir, g_data_path) != 0) {
        return fbw_peek_exists_in_dir(g_data_path);
    }
    return 0;
}

// i32-only text crossing. No pointers, no slices cross the FFI boundary.
// Goose calls: goose_text_clear(); goose_text_append(c); ... ; goose_text_draw(x, y, scale);
// Font: font8x8 (public domain IBM VGA bitmap font), baked at compile time.
// Each set bit renders as a scale×scale filled rectangle. Monospace-free:
// per-glyph advance = rightmost set column + 2 cells (proportional look).
#include "font8x8.h"

// === Audio via OpenSLES (SFX & Ambient BGM) ===
#include <SLES/OpenSLES.h>
#include <SLES/OpenSLES_Android.h>

#define MINIMP3_IMPLEMENTATION
#include "minimp3.h"
#include "fbw_bgm_data.h"

static SLObjectItf g_sl_engine_obj = NULL;
static SLObjectItf g_sl_mix_obj = NULL;
static SLObjectItf g_sl_player_obj = NULL;
static SLPlayItf g_sl_play = NULL;
static SLBufferQueueItf g_sl_queue = NULL;
static int g_sound_ready = 0;

static SLObjectItf g_sl_bgm_player_obj = NULL;
static SLPlayItf g_sl_bgm_play = NULL;
static SLBufferQueueItf g_sl_bgm_queue = NULL;
static short *g_bgm_pcm = NULL;
static int g_bgm_pcm_samples = 0;
static volatile int g_bgm_playing = 0;
static int g_bgm_play_pos = 0;

#define BGM_CHUNK_SAMPLES 8192

static void bgm_bq_callback(SLBufferQueueItf bq, void *context) {
    (void)context;
    if (!g_bgm_playing || !g_bgm_pcm || g_bgm_pcm_samples <= 0) return;
    int rem = g_bgm_pcm_samples - g_bgm_play_pos;
    if (rem <= 0) {
        g_bgm_play_pos = 0;
        rem = g_bgm_pcm_samples;
    }
    int chunk = rem < BGM_CHUNK_SAMPLES ? rem : BGM_CHUNK_SAMPLES;
    (*bq)->Enqueue(bq, g_bgm_pcm + g_bgm_play_pos, (SLuint32)(chunk * (int)sizeof(short)));
    g_bgm_play_pos += chunk;
    if (g_bgm_play_pos >= g_bgm_pcm_samples) {
        g_bgm_play_pos = 0;
    }
}

#define CLICK_RATE     44100
#define CLICK_MS       60
#define CLICK_SAMPLES  (CLICK_RATE * CLICK_MS / 1000)
#define SFX_COUNT      13
#define SFX_MAX_MS     260
#define SFX_MAX_SAMP   (CLICK_RATE * SFX_MAX_MS / 1000)

static short g_sfx_pcm[SFX_COUNT][SFX_MAX_SAMP];
static int g_sfx_len[SFX_COUNT] = {
    CLICK_RATE * 60 / 1000,   // 0: SFX_CLICK
    CLICK_RATE * 90 / 1000,   // 1: SFX_PLASMA
    CLICK_RATE * 130 / 1000,  // 2: SFX_LASER
    CLICK_RATE * 220 / 1000,  // 3: SFX_EXPLODE
    CLICK_RATE * 200 / 1000,  // 4: SFX_WARP
    CLICK_RATE * 120 / 1000,  // 5: SFX_PICKUP
    CLICK_RATE * 140 / 1000,  // 6: SFX_HURT
    CLICK_RATE * 200 / 1000,  // 7: SFX_EMP
    CLICK_RATE * 180 / 1000,  // 8: SFX_CANNON
    CLICK_RATE * 65 / 1000,   // 9: SFX_MINIGUN
    CLICK_RATE * 165 / 1000,  // 10: SFX_RAILGUN
    CLICK_RATE * 260 / 1000,  // 11: SFX_NUKE
    CLICK_RATE * 240 / 1000   // 12: SFX_LEVEL_UP
};

static short clamp_pcm(double v) {
    if (v > 32000.0) return 32000;
    if (v < -32000.0) return -32000;
    return (short)v;
}

static void sound_init(void) {
    SLEngineItf engine = NULL;
    SLresult r;

    r = slCreateEngine(&g_sl_engine_obj, 0, NULL, 0, NULL, NULL);
    if (r != SL_RESULT_SUCCESS) return;
    r = (*g_sl_engine_obj)->Realize(g_sl_engine_obj, SL_BOOLEAN_FALSE);
    if (r != SL_RESULT_SUCCESS) return;
    r = (*g_sl_engine_obj)->GetInterface(g_sl_engine_obj, SL_IID_ENGINE, &engine);
    if (r != SL_RESULT_SUCCESS) return;

    r = (*engine)->CreateOutputMix(engine, &g_sl_mix_obj, 0, NULL, NULL);
    if (r != SL_RESULT_SUCCESS) return;
    r = (*g_sl_mix_obj)->Realize(g_sl_mix_obj, SL_BOOLEAN_FALSE);
    if (r != SL_RESULT_SUCCESS) return;

    SLDataLocator_AndroidSimpleBufferQueue loc_bq =
        { SL_DATALOCATOR_ANDROIDSIMPLEBUFFERQUEUE, 2 };
    SLDataFormat_PCM fmt = {
        SL_DATAFORMAT_PCM, 1, SL_SAMPLINGRATE_44_1,
        SL_PCMSAMPLEFORMAT_FIXED_16, SL_PCMSAMPLEFORMAT_FIXED_16,
        SL_SPEAKER_FRONT_CENTER, SL_BYTEORDER_LITTLEENDIAN };
    SLDataSource src = { &loc_bq, &fmt };
    SLDataLocator_OutputMix loc_out = { SL_DATALOCATOR_OUTPUTMIX, g_sl_mix_obj };
    SLDataSink sink = { &loc_out, NULL };
    SLInterfaceID ids[1] = { SL_IID_BUFFERQUEUE };
    SLboolean reqs[1] = { SL_BOOLEAN_TRUE };

    r = (*engine)->CreateAudioPlayer(engine, &g_sl_player_obj, &src, &sink, 1, ids, reqs);
    if (r != SL_RESULT_SUCCESS) return;
    r = (*g_sl_player_obj)->Realize(g_sl_player_obj, SL_BOOLEAN_FALSE);
    if (r != SL_RESULT_SUCCESS) return;
    r = (*g_sl_player_obj)->GetInterface(g_sl_player_obj, SL_IID_PLAY, &g_sl_play);
    if (r != SL_RESULT_SUCCESS) return;
    r = (*g_sl_player_obj)->GetInterface(g_sl_player_obj, SL_IID_BUFFERQUEUE, &g_sl_queue);
    if (r != SL_RESULT_SUCCESS) return;

    unsigned int rng = 0x13579BDFu;
    double lp = 0.0;
    double ph_plasma = 0.0;
    double ph_laser = 0.0;
    double ph_warp = 0.0;
    double ph_emp = 0.0;
    double ph_cannon = 0.0;
    double ph_rail = 0.0;

    for (int i = 0; i < SFX_MAX_SAMP; i++) {
        double t = (double)i / CLICK_RATE;
        double att = (i < 44) ? ((double)i / 44.0) : 1.0;

        // 0: SFX_CLICK (60ms gentle UI tick: mellow 900 Hz sine, soft attack,
        // lower level, and a smooth fade-out instead of a sharp transient)
        if (i < g_sfx_len[0]) {
            double dur = (double)g_sfx_len[0] / (double)CLICK_RATE;
            double p = t / dur;
            int att_n = CLICK_RATE * 4 / 1000;
            double soft_att = 1.0;
            if (i < att_n) {
                soft_att = 0.5 - 0.5 * cos(M_PI * (double)i / (double)att_n);
            }
            double env = soft_att * exp(-t * 42.0) * (1.0 - p);
            double s = sin(2.0 * M_PI * 900.0 * t) + 0.12 * sin(4.0 * M_PI * 900.0 * t);
            g_sfx_pcm[0][i] = clamp_pcm(s * env * 5200.0);
        }

        // 1: SFX_PLASMA (90ms swept 980 -> 320 Hz crisp blaster)
        if (i < g_sfx_len[1]) {
            double p = (double)i / (double)g_sfx_len[1];
            double freq = 980.0 - 660.0 * p;
            ph_plasma += 2.0 * M_PI * freq / CLICK_RATE;
            double env = exp(-t * 28.0) * (1.0 - p * 0.25);
            double s = (sin(ph_plasma) + 0.35 * sin(2.0 * ph_plasma)) * env * att;
            g_sfx_pcm[1][i] = clamp_pcm(s * 11500.0);
        }

        // 2: SFX_LASER (130ms resonant swept FM 640 -> 1520 Hz beam)
        if (i < g_sfx_len[2]) {
            double p = (double)i / (double)g_sfx_len[2];
            double freq = 640.0 + 880.0 * p;
            ph_laser += 2.0 * M_PI * freq / CLICK_RATE;
            double mod = sin(2.0 * M_PI * 95.0 * t) * 0.7;
            double env = exp(-t * 16.0);
            double s = sin(ph_laser + mod) * env * att;
            g_sfx_pcm[2][i] = clamp_pcm(s * 12000.0);
        }

        // 3: SFX_EXPLODE (220ms low-pass noise + sub-bass thump)
        rng = rng * 1664525u + 1013904223u;
        double wn = ((double)((int)(rng >> 16) & 0x7FFF) / 16384.0) - 1.0;
        lp = lp * 0.86 + wn * 0.14;
        if (i < g_sfx_len[3]) {
            double p = (double)i / (double)g_sfx_len[3];
            double env = exp(-t * 12.5);
            double sub = sin(2.0 * M_PI * (96.0 - 54.0 * p) * t);
            double s = (lp * 1.45 + sub * 0.65) * env * att;
            g_sfx_pcm[3][i] = clamp_pcm(s * 15000.0);
        }

        // 4: SFX_WARP (200ms fractal scale harmonic 320 -> 960 Hz)
        if (i < g_sfx_len[4]) {
            double p = (double)i / (double)g_sfx_len[4];
            double freq = 320.0 + 640.0 * sin(p * M_PI * 0.85);
            ph_warp += 2.0 * M_PI * freq / CLICK_RATE;
            double env = sin(p * M_PI) * exp(-t * 4.5);
            double s = (sin(ph_warp) + 0.5 * sin(1.5 * ph_warp)) * env * att;
            g_sfx_pcm[4][i] = clamp_pcm(s * 12500.0);
        }

        // 5: SFX_PICKUP (120ms bright dual-tone chime 880 -> 1320 Hz)
        if (i < g_sfx_len[5]) {
            double f = (i < g_sfx_len[5] / 2) ? 880.0 : 1320.0;
            double env = exp(-t * 19.0);
            double s = (sin(2.0 * M_PI * f * t) + 0.3 * sin(4.0 * M_PI * f * t)) * env * att;
            g_sfx_pcm[5][i] = clamp_pcm(s * 11500.0);
        }

        // 6: SFX_HURT (140ms harsh low crunch 190 -> 88 Hz)
        if (i < g_sfx_len[6]) {
            double p = (double)i / (double)g_sfx_len[6];
            double freq = 190.0 - 102.0 * p;
            double w = sin(2.0 * M_PI * freq * t) + 0.6 * lp;
            double env = exp(-t * 17.0);
            double s = tanh(w * 1.8) * env * att;
            g_sfx_pcm[6][i] = clamp_pcm(s * 13500.0);
        }

        // 7: SFX_EMP (200ms shimmering ring-mod zap 520 -> 140 Hz)
        if (i < g_sfx_len[7]) {
            double p = (double)i / (double)g_sfx_len[7];
            double freq = 520.0 - 380.0 * p;
            ph_emp += 2.0 * M_PI * freq / CLICK_RATE;
            double ring = sin(2.0 * M_PI * 46.0 * t);
            double env = exp(-t * 11.0);
            double s = sin(ph_emp) * (0.4 + 0.6 * ring) * env * att;
            g_sfx_pcm[7][i] = clamp_pcm(s * 13000.0);
        }
        // 8: SFX_CANNON (180ms punchy low-mid launcher thump 260 -> 58 Hz)
        if (i < g_sfx_len[8]) {
            double p = (double)i / (double)g_sfx_len[8];
            double freq = 260.0 - 202.0 * sqrt(p);
            ph_cannon += 2.0 * M_PI * freq / CLICK_RATE;
            double env = exp(-t * 16.0);
            double s = (tanh(sin(ph_cannon) * 1.9) * 0.78 + lp * 0.45) * env * att;
            g_sfx_pcm[8][i] = clamp_pcm(s * 14500.0);
        }
        // 9: SFX_MINIGUN (65ms snappy mechanical ballistic burst)
        if (i < g_sfx_len[9]) {
            double env = exp(-t * 48.0);
            double s = (sin(2.0 * M_PI * 760.0 * t) * 0.45 + wn * 0.65) * env * att;
            g_sfx_pcm[9][i] = clamp_pcm(s * 13000.0);
        }
        // 10: SFX_RAILGUN (165ms crisp supersonic magnetic snap 2100 -> 280 Hz)
        if (i < g_sfx_len[10]) {
            double p = (double)i / (double)g_sfx_len[10];
            double freq = 2100.0 * exp(-p * 2.1) + 220.0;
            ph_rail += 2.0 * M_PI * freq / CLICK_RATE;
            double env = exp(-t * 14.0);
            double s = (tanh(sin(ph_rail) * 2.2) * 0.72 + lp * 0.35) * env * att;
            g_sfx_pcm[10][i] = clamp_pcm(s * 14000.0);
        }
        // 11: SFX_NUKE (260ms heavy sub-bass detonation + filtered crackle)
        if (i < g_sfx_len[11]) {
            double p = (double)i / (double)g_sfx_len[11];
            double sub = sin(2.0 * M_PI * (78.0 - 44.0 * p) * t);
            double env = exp(-t * 7.5);
            double s = (lp * 1.65 + sub * 0.95) * env * att;
            g_sfx_pcm[11][i] = clamp_pcm(s * 16500.0);
        }
        // 12: SFX_LEVEL_UP (240ms ascending fractal triad arpeggio 523/659/784/1046 Hz)
        if (i < g_sfx_len[12]) {
            int step = (i * 4) / g_sfx_len[12];
            double notes[4] = { 523.25, 659.25, 783.99, 1046.50 };
            double f = notes[step < 4 ? step : 3];
            double step_t = (double)(i % (g_sfx_len[12] / 4 + 1)) / CLICK_RATE;
            double env = exp(-step_t * 18.0) * (1.0 - (double)i / (double)g_sfx_len[12] * 0.3);
            double s = (sin(2.0 * M_PI * f * t) + 0.3 * sin(4.0 * M_PI * f * t)) * env * att;
            g_sfx_pcm[12][i] = clamp_pcm(s * 12500.0);
        }
    }
    // Decode BGM MP3 to 16 kHz mono PCM in memory
    g_bgm_pcm = (short *)malloc(1950000 * sizeof(short));
    if (g_bgm_pcm) {
        static mp3dec_t s_mp3dec;
        mp3dec_init(&s_mp3dec);
        mp3dec_frame_info_t info;
        mp3d_sample_t frame_pcm[MINIMP3_MAX_SAMPLES_PER_FRAME];
        int off = 0;
        int mp3_len = (int)sizeof(g_bgm_mp3);
        g_bgm_pcm_samples = 0;
        while (off < mp3_len && g_bgm_pcm_samples < 1940000) {
            int samples = mp3dec_decode_frame(&s_mp3dec, g_bgm_mp3 + off, mp3_len - off, frame_pcm, &info);
            off += info.frame_bytes;
            if (samples > 0) {
                if (info.channels == 1) {
                    for (int s = 0; s < samples; s++) {
                        g_bgm_pcm[g_bgm_pcm_samples++] = (short)(((int)frame_pcm[s] * 70) / 100);
                    }
                } else {
                    for (int s = 0; s < samples; s++) {
                        int m = ((int)frame_pcm[s * 2] + (int)frame_pcm[s * 2 + 1]) / 2;
                        g_bgm_pcm[g_bgm_pcm_samples++] = (short)((m * 70) / 100);
                    }
                }
            }
            if (!info.frame_bytes) break;
        }
    }

    // Create BGM Audio Player (16 kHz mono)
    SLDataLocator_AndroidSimpleBufferQueue bgm_bq =
        { SL_DATALOCATOR_ANDROIDSIMPLEBUFFERQUEUE, 4 };
    SLDataFormat_PCM bgm_fmt = {
        SL_DATAFORMAT_PCM, 1, SL_SAMPLINGRATE_16,
        SL_PCMSAMPLEFORMAT_FIXED_16, SL_PCMSAMPLEFORMAT_FIXED_16,
        SL_SPEAKER_FRONT_CENTER, SL_BYTEORDER_LITTLEENDIAN };
    SLDataSource bgm_src = { &bgm_bq, &bgm_fmt };
    SLDataLocator_OutputMix bgm_loc_out = { SL_DATALOCATOR_OUTPUTMIX, g_sl_mix_obj };
    SLDataSink bgm_sink = { &bgm_loc_out, NULL };
    SLInterfaceID bgm_ids[1] = { SL_IID_BUFFERQUEUE };
    SLboolean bgm_reqs[1] = { SL_BOOLEAN_TRUE };

    r = (*engine)->CreateAudioPlayer(engine, &g_sl_bgm_player_obj, &bgm_src, &bgm_sink, 1, bgm_ids, bgm_reqs);
    if (r == SL_RESULT_SUCCESS) {
        r = (*g_sl_bgm_player_obj)->Realize(g_sl_bgm_player_obj, SL_BOOLEAN_FALSE);
        if (r == SL_RESULT_SUCCESS) {
            (*g_sl_bgm_player_obj)->GetInterface(g_sl_bgm_player_obj, SL_IID_PLAY, &g_sl_bgm_play);
            (*g_sl_bgm_player_obj)->GetInterface(g_sl_bgm_player_obj, SL_IID_BUFFERQUEUE, &g_sl_bgm_queue);
            if (g_sl_bgm_queue) {
                (*g_sl_bgm_queue)->RegisterCallback(g_sl_bgm_queue, bgm_bq_callback, NULL);
            }
        }
    }

    g_sound_ready = 1;
}

__attribute__((visibility("default"))) void fbw_bgm_start(void) {
    if (!g_sl_bgm_play || !g_sl_bgm_queue || !g_bgm_pcm || g_bgm_pcm_samples <= 0) return;
    if (g_bgm_playing) return;
    g_bgm_playing = 1;
    g_bgm_play_pos = 0;
    (*g_sl_bgm_queue)->Clear(g_sl_bgm_queue);
    bgm_bq_callback(g_sl_bgm_queue, NULL);
    bgm_bq_callback(g_sl_bgm_queue, NULL);
    (*g_sl_bgm_play)->SetPlayState(g_sl_bgm_play, SL_PLAYSTATE_PLAYING);
}

__attribute__((visibility("default"))) void fbw_bgm_stop(void) {
    g_bgm_playing = 0;
    if (g_sl_bgm_play) {
        (*g_sl_bgm_play)->SetPlayState(g_sl_bgm_play, SL_PLAYSTATE_PAUSED);
    }
    if (g_sl_bgm_queue) {
        (*g_sl_bgm_queue)->Clear(g_sl_bgm_queue);
    }
    g_bgm_play_pos = 0;
}

__attribute__((visibility("default"))) void fbw_bgm_pause(void) {
    if (g_sl_bgm_play && g_bgm_playing) {
        (*g_sl_bgm_play)->SetPlayState(g_sl_bgm_play, SL_PLAYSTATE_PAUSED);
    }
}

__attribute__((visibility("default"))) void fbw_bgm_resume(void) {
    if (g_sl_bgm_play && g_bgm_playing) {
        (*g_sl_bgm_play)->SetPlayState(g_sl_bgm_play, SL_PLAYSTATE_PLAYING);
    }
}

__attribute__((visibility("default"))) int fbw_bgm_is_playing(void) {
    return g_bgm_playing;
}

__attribute__((visibility("default"))) void fbw_sound_fx(int kind) {
    if (!g_sound_ready) return;
    if (kind < 0 || kind >= SFX_COUNT) return;
    if (g_sl_queue) {
        (*g_sl_queue)->Clear(g_sl_queue);
        (*g_sl_queue)->Enqueue(g_sl_queue, g_sfx_pcm[kind], (SLuint32)(g_sfx_len[kind] * (int)sizeof(short)));
    }
    if (g_sl_play) {
        (*g_sl_play)->SetPlayState(g_sl_play, SL_PLAYSTATE_PLAYING);
    }
}

void sound_click(void) {
    if (!g_sound_ready) return;
    if (g_sl_queue) {
        (*g_sl_queue)->Clear(g_sl_queue);
        (*g_sl_queue)->Enqueue(g_sl_queue, g_sfx_pcm[0], (SLuint32)(g_sfx_len[0] * (int)sizeof(short)));
    }
    if (g_sl_play) {
        (*g_sl_play)->SetPlayState(g_sl_play, SL_PLAYSTATE_PLAYING);
    }
}

static struct timespec g_boot_ts;
static int g_boot_ts_init = 0;

__attribute__((visibility("default"))) int fbw_now_ms(void) {
    struct timespec now;
    clock_gettime(CLOCK_MONOTONIC, &now);
    if (!g_boot_ts_init) {
        g_boot_ts = now;
        g_boot_ts_init = 1;
        return 0;
    }
    long sec = (long)(now.tv_sec - g_boot_ts.tv_sec);
    long nsec = (long)(now.tv_nsec - g_boot_ts.tv_nsec);
    return (int)(sec * 1000L + nsec / 1000000L);
}

__attribute__((visibility("default"))) void goose_ui_click(void) {
    sound_click();
}

__attribute__((visibility("default"))) void goose_haptic(void) {
    JavaVM *vm = NULL;
    int attached = 0;
    JNIEnv *env = goose_jni_attach(&vm, &attached);
    if (env) {
        jobject decor = goose_get_decor_view(env);
        if (decor) {
            jclass view_cls = (*env)->GetObjectClass(env, decor);
            if (view_cls) {
                jmethodID mid = (*env)->GetMethodID(env, view_cls, "performHapticFeedback", "(I)Z");
                goose_jni_clear_exc(env);
                if (mid) {
                    // HapticFeedbackConstants.KEYBOARD_TAP = 3
                    (*env)->CallBooleanMethod(env, decor, mid, (jint)3);
                    goose_jni_clear_exc(env);
                }
                (*env)->DeleteLocalRef(env, view_cls);
            }
            (*env)->DeleteLocalRef(env, decor);
        }
        goose_jni_detach(vm, attached);
    }
}

// === Clipboard (JNI, never crashes if unavailable) ===
static char g_clip_buf[1024];

__attribute__((visibility("default"))) void goose_clipboard_clear(void) {
    g_clip_buf[0] = 0;
}

__attribute__((visibility("default"))) void goose_clipboard_append(int c) {
    size_t n = strlen(g_clip_buf);
    if (n + 1 < sizeof(g_clip_buf)) {
        g_clip_buf[n] = (char)(c & 0xFF);
        g_clip_buf[n + 1] = 0;
    }
}

__attribute__((visibility("default"))) int32_t goose_clipboard_commit(void) {
    int ok = 0;
    JavaVM *vm = NULL;
    int attached = 0;
    JNIEnv *env = goose_jni_attach(&vm, &attached);
    if (env) {
        jobject activity = gapp->activity->clazz;
        jclass act_cls = (*env)->GetObjectClass(env, activity);
        if (act_cls) {
            jmethodID getSvc = (*env)->GetMethodID(env, act_cls, "getSystemService", "(Ljava/lang/String;)Ljava/lang/Object;");
            goose_jni_clear_exc(env);
            if (getSvc) {
                jstring svc = (*env)->NewStringUTF(env, "clipboard");
                jobject cm = (svc && !goose_jni_clear_exc(env))
                    ? (*env)->CallObjectMethod(env, activity, getSvc, svc)
                    : NULL;
                if (svc) (*env)->DeleteLocalRef(env, svc);
                if (goose_jni_clear_exc(env)) cm = NULL;
                if (cm) {
                    jclass cm_cls = (*env)->GetObjectClass(env, cm);
                    jclass clip_cls = (*env)->FindClass(env, "android/content/ClipData");
                    if (goose_jni_clear_exc(env)) clip_cls = NULL;
                    if (cm_cls && clip_cls) {
                        jmethodID newPlain = (*env)->GetStaticMethodID(env, clip_cls, "newPlainText",
                            "(Ljava/lang/CharSequence;Ljava/lang/CharSequence;)Landroid/content/ClipData;");
                        jmethodID setPrimary = (*env)->GetMethodID(env, cm_cls, "setPrimaryClip",
                            "(Landroid/content/ClipData;)V");
                        if (goose_jni_clear_exc(env)) { newPlain = NULL; setPrimary = NULL; }
                        if (newPlain && setPrimary) {
                            jstring label = (*env)->NewStringUTF(env, "GooseCalc");
                            jstring text = (*env)->NewStringUTF(env, g_clip_buf);
                            if (!goose_jni_clear_exc(env) && label && text) {
                                jobject clip = (*env)->CallStaticObjectMethod(env, clip_cls, newPlain, label, text);
                                if (goose_jni_clear_exc(env)) clip = NULL;
                                if (clip) {
                                    (*env)->CallVoidMethod(env, cm, setPrimary, clip);
                                    if (!goose_jni_clear_exc(env)) ok = 1;
                                    (*env)->DeleteLocalRef(env, clip);
                                }
                            } else {
                                goose_jni_clear_exc(env);
                            }
                            if (label) (*env)->DeleteLocalRef(env, label);
                            if (text) (*env)->DeleteLocalRef(env, text);
                        }
                    }
                    if (clip_cls) (*env)->DeleteLocalRef(env, clip_cls);
                    if (cm_cls) (*env)->DeleteLocalRef(env, cm_cls);
                    (*env)->DeleteLocalRef(env, cm);
                }
            }
            (*env)->DeleteLocalRef(env, act_cls);
        }
        goose_jni_detach(vm, attached);
    }
    return ok;
}

__attribute__((visibility("default"))) uint64_t goose_clipboard_text(void) {
    g_clip_buf[0] = 0;
    JavaVM *vm = NULL;
    int attached = 0;
    JNIEnv *env = goose_jni_attach(&vm, &attached);
    if (env) {
        jobject activity = gapp->activity->clazz;
        jclass act_cls = (*env)->GetObjectClass(env, activity);
        if (act_cls) {
            jmethodID getSvc = (*env)->GetMethodID(env, act_cls, "getSystemService", "(Ljava/lang/String;)Ljava/lang/Object;");
            goose_jni_clear_exc(env);
            if (getSvc) {
                jstring svc = (*env)->NewStringUTF(env, "clipboard");
                jobject cm = (svc && !goose_jni_clear_exc(env))
                    ? (*env)->CallObjectMethod(env, activity, getSvc, svc)
                    : NULL;
                if (svc) (*env)->DeleteLocalRef(env, svc);
                if (goose_jni_clear_exc(env)) cm = NULL;
                if (cm) {
                    jclass cm_cls = (*env)->GetObjectClass(env, cm);
                    if (cm_cls) {
                        jmethodID getPrimary = (*env)->GetMethodID(env, cm_cls, "getPrimaryClip",
                            "()Landroid/content/ClipData;");
                        goose_jni_clear_exc(env);
                        if (getPrimary) {
                            jobject clip = (*env)->CallObjectMethod(env, cm, getPrimary);
                            if (goose_jni_clear_exc(env)) clip = NULL;
                            if (clip) {
                                jclass clip_cls = (*env)->GetObjectClass(env, clip);
                                if (clip_cls) {
                                    jmethodID getCount = (*env)->GetMethodID(env, clip_cls, "getItemCount", "()I");
                                    jmethodID getItemAt = (*env)->GetMethodID(env, clip_cls, "getItemAt",
                                        "(I)Landroid/content/ClipData$Item;");
                                    goose_jni_clear_exc(env);
                                    if (getCount && getItemAt) {
                                        jint cnt = (*env)->CallIntMethod(env, clip, getCount);
                                        if (!goose_jni_clear_exc(env) && cnt > 0) {
                                            jobject item = (*env)->CallObjectMethod(env, clip, getItemAt, (jint)0);
                                            if (goose_jni_clear_exc(env)) item = NULL;
                                            if (item) {
                                                jclass item_cls = (*env)->GetObjectClass(env, item);
                                                if (item_cls) {
                                                    jmethodID getText = (*env)->GetMethodID(env, item_cls, "getText",
                                                        "()Ljava/lang/CharSequence;");
                                                    goose_jni_clear_exc(env);
                                                    if (getText) {
                                                        jobject cs = (*env)->CallObjectMethod(env, item, getText);
                                                        if (goose_jni_clear_exc(env)) cs = NULL;
                                                        if (cs) {
                                                            jclass obj_cls = (*env)->GetObjectClass(env, cs);
                                                            if (obj_cls) {
                                                                jmethodID toStr = (*env)->GetMethodID(env, obj_cls,
                                                                    "toString", "()Ljava/lang/String;");
                                                                goose_jni_clear_exc(env);
                                                                if (toStr) {
                                                                    jobject js = (*env)->CallObjectMethod(env, cs, toStr);
                                                                    if (goose_jni_clear_exc(env)) js = NULL;
                                                                    if (js) {
                                                                        const char *utf = (*env)->GetStringUTFChars(env, (jstring)js, NULL);
                                                                        if (utf) {
                                                                            snprintf(g_clip_buf, sizeof(g_clip_buf), "%s", utf);
                                                                            (*env)->ReleaseStringUTFChars(env, (jstring)js, utf);
                                                                        }
                                                                        goose_jni_clear_exc(env);
                                                                        (*env)->DeleteLocalRef(env, js);
                                                                    }
                                                                }
                                                                (*env)->DeleteLocalRef(env, obj_cls);
                                                            }
                                                            (*env)->DeleteLocalRef(env, cs);
                                                        }
                                                    }
                                                    (*env)->DeleteLocalRef(env, item_cls);
                                                }
                                                (*env)->DeleteLocalRef(env, item);
                                            }
                                        }
                                    }
                                    (*env)->DeleteLocalRef(env, clip_cls);
                                }
                                (*env)->DeleteLocalRef(env, clip);
                            }
                        }
                        (*env)->DeleteLocalRef(env, cm_cls);
                    }
                    (*env)->DeleteLocalRef(env, cm);
                }
            }
            (*env)->DeleteLocalRef(env, act_cls);
        }
        goose_jni_detach(vm, attached);
    }
    return (uint64_t)(uintptr_t)g_clip_buf;
}

__attribute__((visibility("default"))) int32_t goose_local_hhmm(void) {
    time_t t = time(NULL);
    struct tm tmv;
    if (t == (time_t)-1) return 0;
    if (!localtime_r(&t, &tmv)) return 0;
    return (int32_t)(tmv.tm_hour * 100 + tmv.tm_min);
}

// Safely switch Android NativeActivity orientation via JNI:
// landscape != 0 -> SCREEN_ORIENTATION_SENSOR_LANDSCAPE (6)
// landscape == 0 -> SCREEN_ORIENTATION_UNSPECIFIED (-1)
__attribute__((visibility("default"))) void fbw_set_orientation(int landscape) {
    if (!gapp || !gapp->activity || !gapp->activity->vm || !gapp->activity->clazz) return;
    JavaVM *vm = gapp->activity->vm;
    JNIEnv *env = NULL;
    int attached = 0;
    jint res = (*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6);
    if (res == JNI_EDETACHED) {
        if ((*vm)->AttachCurrentThread(vm, &env, NULL) != JNI_OK) return;
        attached = 1;
    } else if (res != JNI_OK) {
        return;
    }
    if (env) {
        jclass cls = (*env)->GetObjectClass(env, gapp->activity->clazz);
        if (cls) {
            jmethodID mid = (*env)->GetMethodID(env, cls, "setRequestedOrientation", "(I)V");
            if (mid) {
                jint mode = landscape ? 6 : -1;
                (*env)->CallVoidMethod(env, gapp->activity->clazz, mid, mode);
            }
            (*env)->DeleteLocalRef(env, cls);
        }
        if ((*env)->ExceptionCheck(env)) {
            (*env)->ExceptionClear(env);
        }
    }
    if (attached) {
        (*vm)->DetachCurrentThread(vm);
    }
}

// Staging buffer sized for the full crash diagnostic (crash overlay draws up
// to 511 chars; append cap keeps one byte for the terminator).
static char g_text_buf[640];

// Draw one glyph at (x, y) top-left. Returns advance in pixels.
static int draw_char_bmp(int x, int y, int scale, char c) {
    unsigned char ch = (unsigned char)c;
    if (ch > 127) return 3 * scale;             // non-ASCII: skip
    if (ch == ' ') return 4 * scale;            // explicit word space (4 cells)
    const unsigned char *glyph = font8x8_basic[ch];
    int maxcol = -1;
    for (int row = 0; row < 8; row++) {
        unsigned char bits = glyph[row];
        if (!bits) continue;
        short ry0 = (short)(y + row * scale);
        short ry1 = (short)(ry0 + scale);
        int col = 0;
        while (col < 8) {
            if (!((bits >> col) & 1)) {
                col++;
                continue;
            }
            int run_start = col;
            while (col < 8 && ((bits >> col) & 1)) {
                col++;
            }
            if (col - 1 > maxcol) maxcol = col - 1;
            CNFGTackRectangle(
                (short)(x + run_start * scale), ry0,
                (short)(x + col * scale), ry1);
        }
    }
    return (maxcol + 2) * scale;                // glyph width + 1 cell gap
}

// Total pixel width of a string at given scale (advances summed).
static int text_width_bmp(const char *s, int scale) {
    int w = 0;
    for (; *s; s++) {
        unsigned char ch = (unsigned char)*s;
        if (ch == '\n') break;                  // width = first line only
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

// Draw a full string starting at (x, y). Handles '\n' (new line, 9 cells tall).
static void draw_text_bmp(int x, int y, int scale, const char *s) {
    int cx = x, cy = y;
    for (; *s; s++) {
        if (*s == '\n') { cx = x; cy += 9 * scale; continue; }
        cx += draw_char_bmp(cx, cy, scale, *s);
    }
}

__attribute__((visibility("default"))) void goose_text_clear(void) {
    g_text_buf[0] = 0;
}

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

// Pixel width of the currently staged text (for Goose-side centering).
__attribute__((visibility("default"))) int goose_text_width(int scale) {
    return text_width_bmp(g_text_buf, scale);
}

// === Accessibility: push the staged g_text_buf to the decor View ===
__attribute__((visibility("default"))) void goose_a11y_set(void) {
    JavaVM *vm = NULL;
    int attached = 0;
    JNIEnv *env = goose_jni_attach(&vm, &attached);
    if (env) {
        jobject decor = goose_get_decor_view(env);
        if (decor) {
            jclass view_cls = (*env)->GetObjectClass(env, decor);
            if (view_cls) {
                jmethodID mid = (*env)->GetMethodID(env, view_cls, "setContentDescription",
                    "(Ljava/lang/CharSequence;)V");
                goose_jni_clear_exc(env);
                if (mid) {
                    jstring s = (*env)->NewStringUTF(env, g_text_buf);
                    if (s && !goose_jni_clear_exc(env)) {
                        (*env)->CallVoidMethod(env, decor, mid, s);
                        goose_jni_clear_exc(env);
                    }
                    if (s) (*env)->DeleteLocalRef(env, s);
                }
                (*env)->DeleteLocalRef(env, view_cls);
            }
            (*env)->DeleteLocalRef(env, decor);
        }
        goose_jni_detach(vm, attached);
    }
}

__attribute__((visibility("default"))) void goose_a11y_announce(void) {
    JavaVM *vm = NULL;
    int attached = 0;
    JNIEnv *env = goose_jni_attach(&vm, &attached);
    if (env) {
        jobject decor = goose_get_decor_view(env);
        if (decor) {
            jclass view_cls = (*env)->GetObjectClass(env, decor);
            if (view_cls) {
                jmethodID mid = (*env)->GetMethodID(env, view_cls, "announceForAccessibility",
                    "(Ljava/lang/CharSequence;)V");
                goose_jni_clear_exc(env);
                if (mid) {
                    jstring s = (*env)->NewStringUTF(env, g_text_buf);
                    if (s && !goose_jni_clear_exc(env)) {
                        (*env)->CallVoidMethod(env, decor, mid, s);
                        goose_jni_clear_exc(env);
                    }
                    if (s) (*env)->DeleteLocalRef(env, s);
                }
                (*env)->DeleteLocalRef(env, view_cls);
            }
            (*env)->DeleteLocalRef(env, decor);
        }
        goose_jni_detach(vm, attached);
    }
}

int HandleDestroy() {
    fbw_bgm_stop();
    if (g_goose_started) goose_handle_suspend();
    return 0;
}
void HandleSuspend() {
    suspended = 1;
    fbw_bgm_pause();
    if (g_goose_started) goose_handle_suspend();
}
void HandleResume() {
    if (gapp && gapp->window != NULL) {
        suspended = 0;
        goose_force_resize();
        if (goose_is_fbw()) {
            fbw_bgm_resume();
        }
    }
}

void HandleKey( int keycode, int bDown )
{
    if( keycode == 4 && bDown ) {
        if (!goose_handle_back()) {
            ANativeActivity_finish(gapp->activity);
        }
        return;
    }
    // Never forward keycode 4 (back) to Goose; it is handled above.
    if (!bDown || keycode == 4) return;

    // CNFGEGLDriver offsets printable Unicode chars by 10000 so they do not
    // collide with named Android keycodes (notably unicode 'C'=67 and
    // KEYCODE_DEL=67). Normalize named keys to Goose's simple key codes.
    int k = keycode;
    if (keycode >= 10000) {
        k = keycode - 10000;
    } else {
        switch (keycode) {
            case 66:  k = '\n'; break;  // KEYCODE_ENTER
            case 67:  k = 8;    break;  // KEYCODE_DEL -> backspace
            case 112: k = 8;    break;  // KEYCODE_FORWARD_DEL -> backspace
            case 111: k = 27;   break;  // KEYCODE_ESCAPE
            case 62:  k = ' ';  break;  // KEYCODE_SPACE
            case 19:  k = 1001; break;  // KEYCODE_DPAD_UP -> history newer
            case 20:  k = 1002; break;  // KEYCODE_DPAD_DOWN -> history older
            // Numpad keys often have no Unicode mapping; map them explicitly.
            case 144: k = '0';  break;
            case 145: k = '1';  break;
            case 146: k = '2';  break;
            case 147: k = '3';  break;
            case 148: k = '4';  break;
            case 149: k = '5';  break;
            case 150: k = '6';  break;
            case 151: k = '7';  break;
            case 152: k = '8';  break;
            case 153: k = '9';  break;
            case 154: k = '/';  break;
            case 155: k = '*';  break;
            case 156: k = '-';  break;
            case 157: k = '+';  break;
            case 158: k = '.';  break;
            case 159: k = ',';  break;
            case 160: k = '\n'; break;
            case 161: k = '=';  break;
            case 81:  k = '+';  break;  // KEYCODE_PLUS
            default:  k = keycode; break;
        }
    }
    goose_handle_key(k);
}

void HandleButton( int x, int y, int button, int bDown )
{
    // Ignored taps stay silent: Goose calls ui_click() only for real hits.
    if (bDown) {
        goose_handle_pointer(x, y, button, 1);
    } else {
        goose_handle_pointer(x, y, button, 0);
    }
}

void HandleMotion( int x, int y, int mask )
{
    goose_handle_pointer(x, y, mask, 2);
}

int main(int argc, char** argv)
{
    // 1. Read previous crash log FIRST (before crash_reporter_init truncates it)
    if (gapp && gapp->activity) {
        // Use externalDataPath so crash.log is visible in file manager
        const char* ext_path = gapp->activity->externalDataPath;
        if (ext_path && ext_path[0]) {
            g_data_path = ext_path;
        } else {
            g_data_path = gapp->activity->internalDataPath;
        }
        
        if (gapp->activity->internalDataPath && gapp->activity->internalDataPath[0]) {
            snprintf(g_save_path, sizeof(g_save_path), "%s", gapp->activity->internalDataPath);
        } else if (g_data_path && g_data_path[0]) {
            snprintf(g_save_path, sizeof(g_save_path), "%s", g_data_path);
        }

        // Read existing crash log
        char logpath[256];
        snprintf(logpath, sizeof(logpath), "%s/crash.log", g_data_path);
        int fd = open(logpath, O_RDONLY);
        if (fd >= 0) {
            int n = read(fd, g_crash_text, sizeof(g_crash_text) - 1);
            close(fd);
            if (n > 0) {
                g_crash_text[n] = 0;
                g_crash_len = n;
            }
        }
    }

    // 2. Initialize crash reporter (will truncate log for THIS session)
    crash_reporter_init(g_data_path);

    // 3. Initialize Goose runtime
    goose_init(argc, argv);
    g_goose_started = 1;

    // 4. Setup graphics
    CNFGBGColor = 0x101010FF;
    CNFGSetupFullscreen( "GooseCalc", 0 );

    // Initialize audio (click feedback) — lazy-fail: app runs fine without it
    sound_init();

    // 5. Event/render loop (test.c pattern)
    double ThisTime;
    double LastFPSTime = OGGetAbsoluteTime();
    int frames = 0;
    short screenx, screeny;

    while(1)
    {
        // Exit cleanly when Android requests destroy (prevents crash on exit)
        if (gapp && gapp->destroyRequested) break;

        // ALWAYS drain the ALooper — this delivers APP_CMD_INIT_WINDOW,
        // APP_CMD_RESUME, APP_CMD_STOP, APP_CMD_PAUSE. Skipping it while
        // window == NULL caused the background->foreground freeze: the
        // glue's UI-thread callbacks block waiting for the looper to be
        // drained, and the looper can only be drained by CNFGHandleInput().
        // CNFGHandleInput() is non-blocking (pollOnce timeout 0), so this
        // is safe while backgrounded or during rotation.
        CNFGHandleInput();

        // Render only when the window is actually ready
        if (gapp && gapp->window == NULL) { usleep(10000); continue; }
        if (suspended)                    { usleep(50000); continue; }

        CNFGClearFrame();
        CNFGGetDimensions( &screenx, &screeny );

        // Draw Goose calculator
        goose_draw();

        frames++;
        CNFGSwapBuffers();

        ThisTime = OGGetAbsoluteTime();
        if( ThisTime > LastFPSTime + 1 )
        {
            // FPS logging removed - no stdout without ADB
            frames = 0;
            LastFPSTime+=1;
        }
    }

    fbw_bgm_stop();
    if (g_goose_started) {
        goose_handle_suspend();
        g_goose_started = 0;
    }
    crash_clear(); // Clear log on clean exit
    goose_exit();
    return(0);
}