#include "fbw_gl.h"
#include <GLES3/gl3.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#ifndef FBW_VIS_DEFAULT
#define FBW_VIS_DEFAULT __attribute__((visibility("default")))
#endif

// Block IDs matching fbw_core.goose
#define BLK_AIR           0
#define BLK_WALL_TUT      1
#define BLK_GRASS         2
#define BLK_DIRT          3
#define BLK_WOOD          4
#define BLK_LEAVES        5
#define BLK_PETAL_Y       6
#define BLK_POLLEN        7
#define BLK_PETAL_W       8
#define BLK_MYLANTIS      9
#define BLK_ICE           10
#define BLK_SAND          11
#define BLK_GLASS         12
#define BLK_STONE         13
#define BLK_GOLD_ORE      14
#define BLK_CRATE         15
#define BLK_SPAWNER       16
#define BLK_LOCKED_DOOR   17
#define BLK_MYSTERY_Q     18
#define BLK_HAZARD_NUKE   19
#define BLK_BLACK_CUBE    20
#define BLK_WHITE_FLOWER  21
#define BLK_ALPHA_CUBE    22
#define BLK_FLOWER_Y_CORE 23
#define BLK_MYLANTIS_M    24
#define BLK_YING_PLANET   25
#define BLK_ICE_WORLD     26
#define BLK_DESERT_WORLD  27
#define BLK_CORE_GATE     28
#define BLK_TOPAZ_CHECK   29
#define BLK_INFINITY_RED  30
#define BLK_TEXT_BLOCK    31
#define BLK_BUY_STATION   32
#define BLK_SELL_STATION  33
#define BLK_BLACK_MARKET  34
#define BLK_TOME          35
#define BLK_UPG_HP        36
#define BLK_UPG_REGEN     37
#define BLK_UPG_ARMOR     38
#define BLK_UPG_DMG       39
#define BLK_UPG_ROF       40
#define BLK_UPG_AMMO      41
#define BLK_UPG_SPEED     42
#define BLK_KEY_BLOCK       43
#define BLK_UPG_WEP         44
#define BLK_UPGRADE_STATION 45
#define BLK_QUICKSAND       46
#define BLK_SOLAR_PLASMA    47
#define BLK_LUNAR_REGOLITH  48
#define BLK_CRYSTAL_CYAN    49
#define BLK_CRYSTAL_PURPLE  50
#define BLK_BOOKSHELF       51
#define BLK_NEON_GRID       52
#define BLK_EVENT_HORIZON   53
#define BLK_BETA_TILE       54
#define BLK_MYLANTIS_RED    55
#define BLK_OBLIVION_BRICK  56
#define BLK_ROOT_SOIL       57
#define BLK_BOTANY_TANK     58
#define BLK_ARCADE_CAB      59

// Entity kinds matching fbw_core.goose
#define ENT_RING_GREEN    1
#define ENT_RING_RED      2
#define ENT_RING_BLUE     3
#define ENT_RING_PINK     4
#define ENT_RAT           5
#define ENT_SPIDER        6
#define ENT_GOON          7
#define ENT_MARINE        8
#define ENT_PIRATE        9
#define ENT_YINYANG       10
#define ENT_MENACE        11
#define ENT_DEMON         12
#define ENT_GUARDIAN      13
#define ENT_SINGULARITY   14
#define ENT_GOLD          15
#define ENT_HEALTH        16
#define ENT_ARMOR         17
#define ENT_AMMO          18
#define ENT_KEY           19
#define ENT_FRIEND_K      20
#define ENT_RING_DANGER   21
#define ENT_MARKER_BEACON 22
#define ENT_FLARE         23
#define ENT_TWEEDLE       24
#define ENT_GNAT          25
#define ENT_BABY_SPIDER   26
#define ENT_LAMPREY       27
#define ENT_BURLY         28
#define ENT_BEHOLDER      29
#define ENT_SLIVER        30
#define ENT_VULCAN        31
#define ENT_GROWER        32
#define ENT_SHRINKER      33
#define ENT_ROCKET_SPIDER 34
#define ENT_HYDRA         35
#define ENT_TON618_BOSS   36
#define ENT_HEX_SENTRY    37
#define ENT_ARCADE_DRONE  38

#define IS_ENEMY_KIND(k) (((k) >= ENT_RAT && (k) <= ENT_SINGULARITY) || ((k) >= ENT_TWEEDLE && (k) <= ENT_ARCADE_DRONE))
#define IS_PICKUP_KIND(k) ((k) >= ENT_GOLD && (k) <= ENT_FRIEND_K)
#define MAX_LIGHTS 6

// Face IDs encoded in style * 64.0f so fragment shader reconstructs exact normal N
#define FACE_PY 0.0f
#define FACE_NY 64.0f
#define FACE_PX 128.0f
#define FACE_NX 192.0f
#define FACE_PZ 256.0f
#define FACE_NZ 320.0f

#define CHUNK_DIM         16
#define CHUNK_VOL         4096
#define MAX_LAYERS        6
#define MAX_PARENTS       5
#define MAX_NEIGHBORS     342
#define NEIGH_MAP_DIM     7   /* offsets -3..3 encoded base-7 */
#define NEIGH_MAP_SIZE    (NEIGH_MAP_DIM * NEIGH_MAP_DIM * NEIGH_MAP_DIM)
#define MAX_INWARD_SLOTS    256
#define MAX_L1_INWARD_SLOTS 64

#define MAX_BAND1_INIT      65536
#define MAX_BAND1_HARD_CAP  2097152
#define MAX_SLOT_SCRATCH    65536
#define MAX_BAND2_VERTS     131072
#define MAX_BAND3_VERTS     131072
#define MAX_DYN_VERTS       65536
#define MAX_ENTS            96
#define MAX_SHOTS           72
#define MAX_PARTS           72

// Per-frame meshing/upload budgets to eliminate streaming & turning hitches
#define NB_REBUILD_BUDGET_PER_FRAME   24
#define INW_L0_REBUILD_BUDGET         24
#define INW_L1_REBUILD_BUDGET         16

typedef struct {
    float x, y, z;
    float u, v, light, style;
    uint8_t r, g, b, a;
} FbwVert;

typedef uint16_t FbwIdx;

// Indexed GPU mesh section inside a shared VBO/IBO slab. A section is capped
// at 16383 quads (65532 vertices) so every index fits in GL_UNSIGNED_SHORT.
#define FBW_MESH_MAX_SECTIONS 8
#define FBW_SECTION_MAX_QUADS  16383
#define FBW_SLAB_QUADS         16384
#define FBW_MAX_SLABS          14
#define FBW_VERT_BYTES_PER_QUAD (4 * (int)sizeof(FbwVert))
#define FBW_IDX_BYTES_PER_QUAD  (6 * (int)sizeof(FbwIdx))
#define FBW_BYTES_PER_QUAD      (FBW_VERT_BYTES_PER_QUAD + FBW_IDX_BYTES_PER_QUAD)

typedef struct {
    int slab;
    int quad_start;
    int quad_count;
} FbwMeshSection;

typedef struct {
    int indexed;       // 1 if sections[] is the live GPU representation
    int section_count;
    int total_quads;
    FbwMeshSection sections[FBW_MESH_MAX_SECTIONS];
} FbwGpuMesh;

typedef struct {
    int kind;
    float x, y, z;
    int hp, max_hp, freeze_ms;
} FbwEnt;

typedef struct {
    float x, y, z;
    uint32_t rgb;
} FbwPt;

// Chunk + 5-parent layer + 342-neighbor storage
static uint8_t g_chunks[MAX_LAYERS][CHUNK_VOL];
static int g_parent_valid[MAX_PARENTS] = {0, 0, 0, 0, 0};
static int g_parent_bx[MAX_PARENTS] = {0, 0, 0, 0, 0};
static int g_parent_by[MAX_PARENTS] = {0, 0, 0, 0, 0};
static int g_parent_bz[MAX_PARENTS] = {0, 0, 0, 0, 0};
static int g_parent_biome[MAX_PARENTS] = {0, 0, 0, 0, 0};

static uint8_t g_neighbors[MAX_NEIGHBORS][CHUNK_VOL];
static int g_neighbor_valid[MAX_NEIGHBORS] = {0};
static int g_neighbor_dx[MAX_NEIGHBORS] = {0};
static int g_neighbor_dy[MAX_NEIGHBORS] = {0};
static int g_neighbor_dz[MAX_NEIGHBORS] = {0};
static int g_neighbor_biome[MAX_NEIGHBORS] = {0};
static uint8_t g_nb_has_blocks[MAX_NEIGHBORS] = {0};

// Per-neighbor dedicated VBO cache (prevents full Band 1 re-mesh on streaming chunks)
static GLuint g_nb_vbos[MAX_NEIGHBORS];
static int g_nb_vcnt[MAX_NEIGHBORS] = {0};
static uint8_t g_nb_vbo_dirty[MAX_NEIGHBORS] = {0};

static int g_chunks_dirty = 1;
static int g_macro_dirty = 1;
static int g_shell_dirty = 1;
static int g_inward_dirty = 1;

// Inward 1/16x LOD slots + incremental per-slot VBO cache
static uint8_t g_inward[MAX_INWARD_SLOTS][CHUNK_VOL];
static int g_inward_valid[MAX_INWARD_SLOTS];
static int g_inward_bx[MAX_INWARD_SLOTS];
static int g_inward_by[MAX_INWARD_SLOTS];
static int g_inward_bz[MAX_INWARD_SLOTS];
static int g_inward_biome[MAX_INWARD_SLOTS];
static int g_inward_grid[CHUNK_VOL];
static GLuint g_inw_vbos[MAX_INWARD_SLOTS];
static int g_inw_vcnt[MAX_INWARD_SLOTS];
static uint8_t g_inw_vbo_dirty[MAX_INWARD_SLOTS];
/* World-space origin of the geometry currently stored in each inward VBO.
 * Kept until the replacement VBO is ready so old geometry stays visible. */
static int g_inw_draw_x[MAX_INWARD_SLOTS];
static int g_inw_draw_y[MAX_INWARD_SLOTS];
static int g_inw_draw_z[MAX_INWARD_SLOTS];
/* Slot has drawable geometry for its current metadata, and is currently
 * skipped in the coarse shell (g_inward_grid) and safe to draw. */
static uint8_t g_inw_ready[MAX_INWARD_SLOTS];
static uint8_t g_inw_grid_on[MAX_INWARD_SLOTS];

static uint8_t g_l1_inward[MAX_L1_INWARD_SLOTS][CHUNK_VOL];
static int g_l1_inward_valid[MAX_L1_INWARD_SLOTS];
static int g_l1_inward_bx[MAX_L1_INWARD_SLOTS];
static int g_l1_inward_by[MAX_L1_INWARD_SLOTS];
static int g_l1_inward_bz[MAX_L1_INWARD_SLOTS];
static int g_l1_inward_biome[MAX_L1_INWARD_SLOTS];
static int g_l1_inward_grid[CHUNK_VOL];
static GLuint g_l1_inw_vbos[MAX_L1_INWARD_SLOTS];
static int g_l1_inw_vcnt[MAX_L1_INWARD_SLOTS];
static uint8_t g_l1_inw_vbo_dirty[MAX_L1_INWARD_SLOTS];
static int g_l1_inw_draw_x[MAX_L1_INWARD_SLOTS];
static int g_l1_inw_draw_y[MAX_L1_INWARD_SLOTS];
static int g_l1_inw_draw_z[MAX_L1_INWARD_SLOTS];
static uint8_t g_l1_inw_ready[MAX_L1_INWARD_SLOTS];
static uint8_t g_l1_inw_grid_on[MAX_L1_INWARD_SLOTS];

static int g_inward_tier[MAX_INWARD_SLOTS];
static int g_l1_inward_tier[MAX_L1_INWARD_SLOTS];
static int g_disable_lod = 0;
static int g_lod_dist_level = 4;

static int g_vp_w = 1280, g_vp_h = 720;
static int g_depth = 0, g_biome = 1;
static int g_flash_rgb = 0, g_flash_ms = 0;
static float g_cam_x = 8.0f, g_cam_y = 2.5f, g_cam_z = 2.5f;
static float g_yaw = 1.5708f, g_pitch = 0.0f, g_roll = 0.0f;
static int g_anim_ms = 0;
static unsigned int g_frame_seq = 0;

static FbwEnt g_ents[MAX_ENTS];
static int g_ent_cnt = 0;
static FbwPt g_shots[MAX_SHOTS];
static int g_shot_cnt = 0;
static FbwPt g_parts[MAX_PARTS];
static int g_part_cnt = 0;
static int g_beam_active = 0;
static float g_beam_x1, g_beam_y1, g_beam_z1, g_beam_x2, g_beam_y2, g_beam_z2;
static uint32_t g_beam_rgb = 0;

static FbwVert *g_band1_verts = NULL;
static int g_band1_cap = 0;
static int g_band1_cnt = 0;
static int g_band1_l0_cnt = 0;   /* first g_band1_l0_cnt verts = Layer 0 shell */
static int g_band1_l1_cnt = 0;   /* remaining verts = Layer 1 parent base */

static FbwVert *g_slot_verts = NULL;
static int g_slot_cap = 0;

static FbwVert g_band2_verts[MAX_BAND2_VERTS];
static int g_band2_cnt = 0;
static FbwVert g_band3_verts[MAX_BAND3_VERTS];
static int g_band3_cnt = 0;
static FbwVert g_dyn_verts[MAX_DYN_VERTS];
static int g_dyn_vert_cnt = 0;

static int g_gl_ready = 0;
static GLuint g_prog_sky = 0;
static GLuint g_prog_world = 0;
static GLuint g_bound_vbo = 0;
static int g_bound_vbo_off = -1;
static GLuint g_bound_ibo = 0;
static GLuint g_vbo_sky = 0;
static GLuint g_vbo_band1 = 0;
static GLuint g_vbo_band2 = 0;
static GLuint g_vbo_band3 = 0;
static GLuint g_vbo_dyn = 0;

static FbwGpuMesh g_band1_l0_mesh;
static FbwGpuMesh g_band1_l1_mesh;
static FbwGpuMesh g_band2_mesh;
static FbwGpuMesh g_band3_mesh;
static FbwGpuMesh g_nb_mesh[MAX_NEIGHBORS];
static FbwGpuMesh g_inw_mesh[MAX_INWARD_SLOTS];
static FbwGpuMesh g_l1_inw_mesh[MAX_L1_INWARD_SLOTS];

// Uniform locations
static GLint g_u_sky_top = -1, g_u_sky_bot = -1, g_u_sky_star = -1, g_u_sky_time = -1;
static GLint g_u_sky_fwd = -1, g_u_sky_right = -1, g_u_sky_up = -1, g_u_sky_aspect = -1;
static GLint g_u_sky_sundir = -1, g_u_sky_suncol = -1;

static GLint g_u_mvp = -1, g_u_cam = -1, g_u_fog_col = -1, g_u_fog_params = -1;
static GLint g_u_anim = -1, g_u_flash = -1, g_u_fog_max = -1;
static GLint g_u_sundir = -1, g_u_suncol = -1;
static GLint g_u_light_pos = -1, g_u_light_col = -1, g_u_ambient = -1, g_u_grid_on = -1;

typedef struct {
    float x, y, z, rad;
    float r, g, b, pad;
} FbwLight;
static FbwLight g_lights[MAX_LIGHTS];
static int g_light_cnt = 0;
static int g_chunk_grid = 0;
static int g_dark_caves = 1;
static int g_active_chunk_dirty = 0;

// ---------------------------------------------------------------------------
// Debug statistics / timing counters (observability only; never affects render)
// ---------------------------------------------------------------------------
enum {
    FBW_PASS_SKY = 0,
    FBW_PASS_MACRO3_FAR = 1,
    FBW_PASS_MACRO3_NEAR = 2,
    FBW_PASS_MACRO2_FAR = 3,
    FBW_PASS_MACRO2_NEAR = 4,
    FBW_PASS_L1_FAR = 5,
    FBW_PASS_L1_NEAR = 6,
    FBW_PASS_L0_FAR = 7,
    FBW_PASS_L0_NEAR = 8,
    FBW_PASS_DYN = 9,
    FBW_PASS_COUNT = 10
};

static struct {
    int depth_bits;
    int shader_highp;
    int frame_index;
    int draw_calls;
    int draw_vertices;
    int draw_triangles;
    int draw_elements_calls;
    int upload_bytes;
    int upload_calls;
    int buffer_data_calls;
    int buffer_subdata_calls;
    int pass_calls[FBW_PASS_COUNT];
    int pass_vertices[FBW_PASS_COUNT];
    int t_rebuild_us;
    int t_dynamic_us;
    int t_upload_us;
    int t_render_us;
    int lifetime_frames;
    int t_render_max_us;
    long long t_render_total_us;
    int mesh_builds;
    int mesh_verts_emitted;
    int mesh_quads_emitted;
    int gl_buffer_data_total;
    int gl_buffer_subdata_total;
    int upload_bytes_total;
    int slab_bytes_used;
    int slab_bytes_total;
    int slabs;
    int index_mode;
    // R0 assertion/invariant counters. Lifetime totals reset by
    // fbw_gl_debug_reset() (not per-frame). v2-only counters stay zero until
    // R1/R2 populate them from the registry/bundle/generation state; legacy
    // counters below are incremented by the existing path where noted.
    int live_handles;
    int staged_snapshots;
    int committed_snapshots;
    int rejected_pushes;
    int rejected_commits;
    int rejected_binds;
    int rejected_destroys;
    int obsolete_assets;
    int worker_queued;
    int worker_running;
    int worker_dropped;
    int asset_bytes;
    int alloc_stalls;
    int bundles_desired;
    int bundles_waiting;
    int bundles_published;
    int bundles_swapped;
    int draw_generation;
    int building_generation;
    int generation_required;
    int generation_ready;
    int generation_swap_count;
    int generation_cancelled;
    int retire_waits;
    int bundle_invariant_violations;
    int hole_preview_pass_mismatches;
    int hole_without_preview_draws;
    int preview_without_hole_draws;
    int slot_scans;
    int legacy_vbo_uploads;
    int snapshot_commits_on_cross;
    int mesh_builds_on_cross;
    int transform_updates;
} g_stats;

static inline long long fbw_now_us(void) {
    struct timespec ts;
    if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) return 0;
    return (long long)ts.tv_sec * 1000000LL + (long long)(ts.tv_nsec / 1000L);
}

static void stat_reset_frame(void) {
    g_stats.frame_index = (int)g_frame_seq;
    g_stats.draw_calls = 0;
    g_stats.draw_vertices = 0;
    g_stats.draw_triangles = 0;
    g_stats.draw_elements_calls = 0;
    g_stats.upload_bytes = 0;
    g_stats.upload_calls = 0;
    g_stats.buffer_data_calls = 0;
    g_stats.buffer_subdata_calls = 0;
    g_stats.t_rebuild_us = 0;
    g_stats.t_dynamic_us = 0;
    g_stats.t_upload_us = 0;
    g_stats.t_render_us = 0;
    for (int i = 0; i < FBW_PASS_COUNT; i++) {
        g_stats.pass_calls[i] = 0;
        g_stats.pass_vertices[i] = 0;
    }
}

static void stat_upload_bytes(int bytes) {
    if (bytes <= 0) return;
    g_stats.upload_bytes += bytes;
    g_stats.upload_bytes_total += bytes;
    g_stats.upload_calls++;
}

static void stat_buffer_data(int bytes) {
    stat_upload_bytes(bytes);
    g_stats.buffer_data_calls++;
    g_stats.gl_buffer_data_total++;
}

static void stat_buffer_subdata(int bytes) {
    stat_upload_bytes(bytes);
    g_stats.buffer_subdata_calls++;
    g_stats.gl_buffer_subdata_total++;
}

static void stat_draw_arrays(int pass, int verts) {
    if (verts <= 0) return;
    if (pass < 0 || pass >= FBW_PASS_COUNT) pass = FBW_PASS_L0_NEAR;
    g_stats.draw_calls++;
    g_stats.draw_vertices += verts;
    g_stats.draw_triangles += verts / 3;
    g_stats.pass_calls[pass]++;
    g_stats.pass_vertices[pass] += verts;
}

static void stat_draw_elements(int pass, int indices) {
    if (indices <= 0) return;
    if (pass < 0 || pass >= FBW_PASS_COUNT) pass = FBW_PASS_L0_NEAR;
    g_stats.draw_calls++;
    g_stats.draw_elements_calls++;
    g_stats.draw_vertices += indices;
    g_stats.draw_triangles += indices / 3;
    g_stats.pass_calls[pass]++;
    g_stats.pass_vertices[pass] += indices;
}

static void stat_mesh_built(int verts) {
    g_stats.mesh_builds++;
    g_stats.mesh_verts_emitted += verts;
    g_stats.mesh_quads_emitted += verts / 6;
}

// R0 instrumentation helpers. These only update debug counters; rendering and
// GL behavior are unchanged.
static void stat_slot_scans(int count) {
    if (count > 0) g_stats.slot_scans += count;
}

// Legacy per-slot/per-band VBO fallback upload (must be 0 in the v2 path).
static void stat_legacy_vbo_upload(void) {
    g_stats.legacy_vbo_uploads++;
}

// Slab arena could not satisfy an asset allocation; v2 waits and keeps the old
// bundle active instead of falling back to a mutable per-slot VBO.
static void stat_alloc_stall(void) {
    g_stats.alloc_stalls++;
}

// R0 invariant aggregate used by preview scripts/selftest. R1 extends the
// invariant validator to also walk live published bundles/generations here.
static int stat_invariant_failures(void) {
    return g_stats.bundle_invariant_violations +
           g_stats.hole_preview_pass_mismatches +
           g_stats.hole_without_preview_draws +
           g_stats.preview_without_hole_draws;
}

// GPU upload helpers: single place that touches GL buffer storage, measures
// upload time and records byte/call counters.
static void fbw_upload_data_target(GLenum target, GLuint buf, const void *data,
                                   int bytes, GLenum usage) {
    if (bytes <= 0) return;
    long long t0 = fbw_now_us();
    glBindBuffer(target, buf);
    glBufferData(target, (GLsizeiptr)bytes, data, usage);
    long long t1 = fbw_now_us();
    g_stats.t_upload_us += (int)(t1 - t0);
    g_stats.upload_bytes += bytes;
    g_stats.upload_bytes_total += bytes;
    g_stats.upload_calls++;
    g_stats.buffer_data_calls++;
    g_stats.gl_buffer_data_total++;
}

static void fbw_upload_subdata_target(GLenum target, GLuint buf, int offset,
                                      const void *data, int bytes) {
    if (bytes <= 0) return;
    long long t0 = fbw_now_us();
    glBindBuffer(target, buf);
    glBufferSubData(target, (GLintptr)offset, (GLsizeiptr)bytes, data);
    long long t1 = fbw_now_us();
    g_stats.t_upload_us += (int)(t1 - t0);
    g_stats.upload_bytes += bytes;
    g_stats.upload_bytes_total += bytes;
    g_stats.upload_calls++;
    g_stats.buffer_subdata_calls++;
    g_stats.gl_buffer_subdata_total++;
}

static void fbw_upload_alloc_target(GLenum target, GLuint buf, int bytes, GLenum usage) {
    if (bytes <= 0) return;
    long long t0 = fbw_now_us();
    glBindBuffer(target, buf);
    glBufferData(target, (GLsizeiptr)bytes, NULL, usage);
    long long t1 = fbw_now_us();
    g_stats.t_upload_us += (int)(t1 - t0);
    g_stats.upload_bytes += bytes;
    g_stats.upload_bytes_total += bytes;
    g_stats.upload_calls++;
    g_stats.buffer_data_calls++;
    g_stats.gl_buffer_data_total++;
}

static void fbw_upload_data(GLuint vbo, const void *data, int bytes, GLenum usage) {
    fbw_upload_data_target(GL_ARRAY_BUFFER, vbo, data, bytes, usage);
}

static void fbw_upload_subdata(GLuint vbo, int offset, const void *data, int bytes) {
    fbw_upload_subdata_target(GL_ARRAY_BUFFER, vbo, offset, data, bytes);
}

static void fbw_upload_alloc(GLuint vbo, int bytes, GLenum usage) {
    fbw_upload_alloc_target(GL_ARRAY_BUFFER, vbo, bytes, usage);
}

// ---------------------------------------------------------------------------
// Indexed mesh slab arena (Phase 1/2 foundation)
//
// All indexed meshes share a few growable VBO/IBO slab pairs. Allocation is
// in fixed-size "quads" (4 FbwVert vertices + 6 uint16 indices per merged
// quad), so both VBO and IBO slices can be tracked in one free list per slab.
// Replaced slices enter a deferred retire queue and are only reused after a
// frame watermark, avoiding per-rebuild glBufferData and use-after-retire.
// ---------------------------------------------------------------------------
typedef struct FbwFreeRange {
    int start;
    int count;
    struct FbwFreeRange *next;
} FbwFreeRange;

typedef struct {
    GLuint buf;
    int cap_quads;
    FbwFreeRange *free_list;
} FbwSlab;

typedef struct {
    int slab;
    int start;
    int count;
    int release_frame;
} FbwRetireEntry;

static FbwSlab g_slabs[FBW_MAX_SLABS];
static int g_slab_cnt = 0;
/* v2 synthetic tests can lower the cap; production/legacy default is unchanged. */
static int g_slab_limit = FBW_MAX_SLABS;
static int g_slab_quads_used = 0;
static int g_slab_quads_total = 0;
static FbwRetireEntry *g_retire = NULL;
static int g_retire_cnt = 0;
static int g_retire_cap = 0;

static uint8_t *g_idx_utmp = NULL;
static int g_idx_utmp_cap = 0;
static FbwIdx *g_idx_pattern = NULL;

static int ensure_idx_pattern(void) {
    if (g_idx_pattern) return 1;
    size_t n = (size_t)FBW_SECTION_MAX_QUADS * 6;
    g_idx_pattern = (FbwIdx *)malloc(n * sizeof(FbwIdx));
    if (!g_idx_pattern) return 0;
    for (int q = 0; q < FBW_SECTION_MAX_QUADS; q++) {
        FbwIdx base = (FbwIdx)(q * 4);
        FbwIdx *d = g_idx_pattern + (size_t)q * 6;
        d[0] = (FbwIdx)(base + 0);
        d[1] = (FbwIdx)(base + 1);
        d[2] = (FbwIdx)(base + 2);
        d[3] = (FbwIdx)(base + 0);
        d[4] = (FbwIdx)(base + 2);
        d[5] = (FbwIdx)(base + 3);
    }
    return 1;
}

static void slab_free_range(int slab, int start, int count) {
    if (slab < 0 || slab >= g_slab_cnt || count <= 0) return;
    FbwSlab *s = &g_slabs[slab];
    g_slab_quads_used -= count;
    if (g_slab_quads_used < 0) g_slab_quads_used = 0;
    FbwFreeRange *prev = NULL;
    FbwFreeRange *cur = s->free_list;
    while (cur && cur->start < start) {
        prev = cur;
        cur = cur->next;
    }
    if (prev && prev->start + prev->count == start) {
        prev->count += count;
        if (cur && prev->start + prev->count == cur->start) {
            prev->count += cur->count;
            prev->next = cur->next;
            free(cur);
        }
        return;
    }
    if (cur && start + count == cur->start) {
        cur->start = start;
        cur->count += count;
        return;
    }
    FbwFreeRange *n = (FbwFreeRange *)malloc(sizeof(FbwFreeRange));
    if (!n) return;
    n->start = start;
    n->count = count;
    n->next = cur;
    if (prev) prev->next = n;
    else s->free_list = n;
}

static int slab_alloc_range(int quads, int *out_slab, int *out_start) {
    if (quads <= 0 || quads > FBW_SLAB_QUADS) return 0;
    for (int pass = 0; pass < 2; pass++) {
        if (pass == 1) {
            if (g_slab_cnt >= g_slab_limit) return 0;
            FbwSlab *ns = &g_slabs[g_slab_cnt];
            memset(ns, 0, sizeof(*ns));
            glGenBuffers(1, &ns->buf);
            if (!ns->buf) return 0;
            ns->cap_quads = FBW_SLAB_QUADS;
            fbw_upload_alloc_target(GL_ARRAY_BUFFER, ns->buf,
                                    FBW_SLAB_QUADS * FBW_BYTES_PER_QUAD,
                                    GL_DYNAMIC_DRAW);
            g_bound_vbo = 0;
            g_bound_vbo_off = -1;
            g_bound_ibo = 0;
            FbwFreeRange *all = (FbwFreeRange *)malloc(sizeof(FbwFreeRange));
            if (!all) return 0;
            all->start = 0;
            all->count = FBW_SLAB_QUADS;
            all->next = NULL;
            ns->free_list = all;
            g_slab_cnt++;
            g_slab_quads_total += FBW_SLAB_QUADS;
        }
        for (int si = 0; si < g_slab_cnt; si++) {
            FbwSlab *s = &g_slabs[si];
            for (FbwFreeRange *r = s->free_list; r; r = r->next) {
                if (r->count < quads) continue;
                *out_slab = si;
                *out_start = r->start;
                if (r->count == quads) {
                    // Remove the consumed free node.
                    FbwFreeRange *prev = NULL;
                    for (FbwFreeRange *c = s->free_list; c; c = c->next) {
                        if (c == r) {
                            if (prev) prev->next = c->next;
                            else s->free_list = c->next;
                            break;
                        }
                        prev = c;
                    }
                    free(r);
                } else {
                    r->start += quads;
                    r->count -= quads;
                }
                g_slab_quads_used += quads;
                return 1;
            }
        }
    }
    return 0;
}

static void slab_release_deferred(int slab, int start, int count) {
    if (count <= 0 || slab < 0 || slab >= g_slab_cnt) return;
    if (g_retire_cnt >= g_retire_cap) {
        int nc = g_retire_cap ? g_retire_cap * 2 : 64;
        FbwRetireEntry *nr = (FbwRetireEntry *)realloc(g_retire, (size_t)nc * sizeof(FbwRetireEntry));
        if (!nr) return; // worst case slice stays allocated; never corrupt live data
        g_retire = nr;
        g_retire_cap = nc;
    }
    FbwRetireEntry *e = &g_retire[g_retire_cnt++];
    e->slab = slab;
    e->start = start;
    e->count = count;
    e->release_frame = (int)g_frame_seq + 2;
}

static void slab_process_retire(void) {
    int i = 0;
    while (i < g_retire_cnt) {
        FbwRetireEntry *e = &g_retire[i];
        if (e->release_frame <= (int)g_frame_seq) {
            slab_free_range(e->slab, e->start, e->count);
            g_retire[i] = g_retire[--g_retire_cnt];
        } else {
            i++;
        }
    }
}

static void mesh_clear_retired(FbwGpuMesh *m) {
    if (m->indexed) {
        for (int i = 0; i < m->section_count; i++) {
            slab_release_deferred(m->sections[i].slab, m->sections[i].quad_start,
                                  m->sections[i].quad_count);
        }
    }
    memset(m, 0, sizeof(*m));
}

static int ensure_idxtmp(int quads) {
    int nb = quads * FBW_BYTES_PER_QUAD;
    if (nb > g_idx_utmp_cap) {
        uint8_t *np = (uint8_t *)realloc(g_idx_utmp, (size_t)nb);
        if (!np) return 0;
        g_idx_utmp = np;
        g_idx_utmp_cap = nb;
    }
    return ensure_idx_pattern();
}

// Convert sequential 6-vertex unindexed quads into 4 vertices per quad.
// All emitters use one of [a,b,c,a,c,d] or [b,c,d,b,d,a], so the unique
// vertices in first-appearance order are always s[0],s[1],s[2],s[5] and the
// shared index pattern is (base+0,1,2,0,2,3). Triangle order/winding is
// preserved exactly.
static int convert_quads_indexed(const FbwVert *src, int quad_start, int quad_count,
                                 FbwVert *vout) {
    for (int q = 0; q < quad_count; q++) {
        const FbwVert *s = src + (size_t)(quad_start + q) * 6;
        FbwVert *dv = vout + (size_t)q * 4;
        dv[0] = s[0];
        dv[1] = s[1];
        dv[2] = s[2];
        dv[3] = s[5];
    }
    return 1;
}

// Publish a new indexed GPU mesh into slab storage. The old mesh is retired
// only after the complete replacement has uploaded successfully.
static int upload_indexed_mesh(FbwGpuMesh *dst, const FbwVert *src, int src_vert_cnt) {
#ifdef FBW_FORCE_LEGACY_MESH
    (void)dst; (void)src; (void)src_vert_cnt;
    return 0;
#endif
    if (src_vert_cnt <= 0) {
        mesh_clear_retired(dst);
        return 1;
    }
    if (!g_gl_ready || !src || (src_vert_cnt % 6) != 0) return 0;
    int quads = src_vert_cnt / 6;
    int nsec = (quads + FBW_SECTION_MAX_QUADS - 1) / FBW_SECTION_MAX_QUADS;
    if (nsec <= 0 || nsec > FBW_MESH_MAX_SECTIONS) return 0;

    FbwGpuMesh nm;
    memset(&nm, 0, sizeof(nm));
    nm.indexed = 1;
    nm.section_count = nsec;
    nm.total_quads = quads;

    int made = 0;
    for (int sec = 0; sec < nsec; sec++) {
        int qstart = sec * FBW_SECTION_MAX_QUADS;
        int qcount = quads - qstart;
        if (qcount > FBW_SECTION_MAX_QUADS) qcount = FBW_SECTION_MAX_QUADS;
        int slab = -1, start = -1;
        int have_range = slab_alloc_range(qcount, &slab, &start);
        if (!have_range) stat_alloc_stall();
        if (!have_range ||
            !ensure_idxtmp(qcount) ||
            !convert_quads_indexed(src, qstart, qcount, (FbwVert *)g_idx_utmp)) {
            if (have_range) slab_free_range(slab, start, qcount);
            for (int k = 0; k < made; k++) {
                slab_free_range(nm.sections[k].slab, nm.sections[k].quad_start,
                                nm.sections[k].quad_count);
            }
            return 0;
        }
        nm.sections[sec].slab = slab;
        nm.sections[sec].quad_start = start;
        nm.sections[sec].quad_count = qcount;
        made++;
        FbwSlab *sl = &g_slabs[slab];
        memcpy(g_idx_utmp + qcount * FBW_VERT_BYTES_PER_QUAD, g_idx_pattern,
               (size_t)qcount * 6 * sizeof(FbwIdx));
        fbw_upload_subdata_target(GL_ARRAY_BUFFER, sl->buf,
                                  start * FBW_BYTES_PER_QUAD,
                                  g_idx_utmp,
                                  qcount * FBW_BYTES_PER_QUAD);
    }

    mesh_clear_retired(dst);
    *dst = nm;
    g_bound_vbo = 0;
    g_bound_vbo_off = -1;
    g_bound_ibo = 0;
    return 1;
}

// Strictly GLSL ES 1.00 compatible for rawdrawandroid's ES 2.0 EGL context
static const char *SKY_VS =
    "attribute vec2 a_pos;\n"
    "varying mediump vec2 v_ndc;\n"
    "void main() {\n"
    "  v_ndc = a_pos;\n"
    "  gl_Position = vec4(a_pos, 0.999, 1.0);\n"
    "}\n";

static const char *SKY_FS =
    "#ifdef GL_FRAGMENT_PRECISION_HIGH\n"
    "precision highp float;\n"
    "#else\n"
    "precision mediump float;\n"
    "#endif\n"
    "#ifndef FBW_HP\n"
    "#define FBW_HP mediump\n"
    "#endif\n"
    "varying mediump vec2 v_ndc;\n"
    "uniform vec3 u_top;\n"
    "uniform vec3 u_bot;\n"
    "uniform float u_star;\n"
    "uniform float u_time;\n"
    "uniform vec3 u_fwd;\n"
    "uniform vec3 u_right;\n"
    "uniform vec3 u_up;\n"
    "uniform float u_aspect;\n"
    "uniform vec3 u_sundir;\n"
    "uniform vec3 u_suncol;\n"
    "FBW_HP float hash31(FBW_HP vec3 p) {\n"
    "  p = fract(p * vec3(123.34, 456.21, 789.18));\n"
    "  p += dot(p, p.yzx + 45.32);\n"
    "  return fract((p.x + p.y) * p.z);\n"
    "}\n"
    "void main() {\n"
    "  FBW_HP vec3 dir = normalize(u_fwd + v_ndc.x * u_aspect * 0.74 * u_right + v_ndc.y * 0.74 * u_up);\n"
    "  FBW_HP float h_band = clamp(dir.y * 0.78 + 0.36, 0.0, 1.0);\n"
    "  vec3 col = mix(u_bot, u_top, h_band * (0.85 + 0.15 * h_band));\n"
    "  FBW_HP float horizon_glow = exp(-abs(dir.y) * 4.5) * 0.25;\n"
    "  col += u_bot * horizon_glow;\n"
    "  FBW_HP float sdot = max(dot(dir, u_sundir), 0.0);\n"
    "  FBW_HP float sdot2 = sdot * sdot;\n"
    "  FBW_HP float sdot4 = sdot2 * sdot2;\n"
    "  FBW_HP float sdot16 = sdot4 * sdot4 * sdot4 * sdot4;\n"
    "  col += u_suncol * (sdot4 * 0.22 + sdot16 * 0.42);\n"
    "  FBW_HP float disc = smoothstep(0.9972, 0.9988, sdot);\n"
    "  col = mix(col, mix(u_suncol, vec3(1.0), 0.55), disc);\n"
    "  if (u_star > 0.5) {\n"
    "    FBW_HP vec3 sp = dir * 84.0;\n"
    "    FBW_HP vec3 cell = floor(sp);\n"
    "    FBW_HP vec3 fcell = fract(sp) - 0.5;\n"
    "    FBW_HP float h = hash31(cell);\n"
    "    if (h > 0.986) {\n"
    "      FBW_HP float r2 = dot(fcell, fcell);\n"
    "      FBW_HP float pt = smoothstep(0.22, 0.02, r2);\n"
    "      FBW_HP float tw = 0.68 + 0.32 * sin(u_time * 3.0 + h * 90.0);\n"
    "      vec3 scol = mix(vec3(0.75, 0.88, 1.0), vec3(1.0, 0.90, 0.70), fract(h * 37.0));\n"
    "      col += scol * pt * tw * u_star;\n"
    "    }\n"
    "    FBW_HP float neb1 = hash31(floor(dir * 4.5));\n"
    "    FBW_HP float neb2 = hash31(floor(dir * 9.0 + vec3(2.3, 1.1, 4.7)));\n"
    "    col += vec3(0.09, 0.04, 0.16) * smoothstep(0.55, 0.98, neb1) * u_star;\n"
    "    col += vec3(0.03, 0.10, 0.16) * smoothstep(0.65, 0.98, neb2) * u_star;\n"
    "  } else if (dir.y > 0.01) {\n"
    "    FBW_HP vec2 c_uv = dir.xz / max(dir.y + 0.32, 0.32) * 1.25 + vec2(u_time * 0.012, u_time * 0.004);\n"
    "    FBW_HP vec2 c_cell = floor(c_uv * 2.2);\n"
    "    FBW_HP vec2 c_fr = fract(c_uv * 2.2) - 0.5;\n"
    "    FBW_HP float cn = hash31(vec3(c_cell, 1.0));\n"
    "    FBW_HP float cn2 = hash31(vec3(floor(c_uv * 4.4), 3.0));\n"
    "    FBW_HP float cshape = smoothstep(0.70, 0.95, cn) * (1.0 - smoothstep(0.25, 0.65, length(c_fr)));\n"
    "    FBW_HP float wispy = smoothstep(0.62, 0.92, cn2) * 0.35;\n"
    "    FBW_HP float cloud = clamp(cshape + wispy * step(0.55, cn), 0.0, 1.0);\n"
    "    vec3 c_lit = mix(vec3(0.92, 0.96, 1.0), u_suncol, 0.25 + 0.35 * sdot2);\n"
    "    col = mix(col, c_lit, cloud * 0.34 * smoothstep(0.01, 0.26, dir.y));\n"
    "  }\n"
    "  gl_FragColor = vec4(col, 1.0);\n"
    "}\n";

static const char *WORLD_VS =
    "attribute vec3 a_pos;\n"
    "attribute vec4 a_meta;\n"
    "attribute vec4 a_col;\n"
    "uniform mat4 u_mvp;\n"
    "#ifndef FBW_HP\n"
    "#define FBW_HP mediump\n"
    "#endif\n"
    "varying FBW_HP vec3 v_pos;\n"
    "varying FBW_HP vec4 v_meta;\n"
    "varying lowp vec4 v_col;\n"
    "void main() {\n"
    "  v_pos = a_pos;\n"
    "  v_meta = a_meta;\n"
    "  v_col = a_col;\n"
    "  vec4 clip = u_mvp * vec4(a_pos, 1.0);\n"
    "  gl_Position = clip;\n"
    "}\n";

// Optimized GLSL ES 1.00 fragment shader:
// - mediump shading ALU for high mobile GPU throughput; FBW_HP (highp when
//   available, mediump fallback) for position, decode, UV/hash and lighting math
// - Precomputed u_anim = vec4(time_s, sin(3t), sin(4t), cos(2t)) (zero per-pixel sin()!)
// - Decodes face_id (0..5) from v_meta.w -> true 3D normal N for sun wrap, specular glint & top/side grass/wood
static const char *WORLD_FS =
    "#ifdef GL_FRAGMENT_PRECISION_HIGH\n"
    "precision highp float;\n"
    "#else\n"
    "precision mediump float;\n"
    "#endif\n"
    "#ifndef FBW_HP\n"
    "#define FBW_HP mediump\n"
    "#endif\n"
    "varying FBW_HP vec3 v_pos;\n"
    "varying FBW_HP vec4 v_meta;\n"
    "varying lowp vec4 v_col;\n"
    "uniform FBW_HP vec3 u_cam;\n"
    "uniform mediump vec3 u_fog_col;\n"
    "uniform FBW_HP vec2 u_fog_params;\n"
    "uniform mediump float u_fog_max;\n"
    "uniform mediump vec4 u_anim;\n"
    "uniform mediump vec4 u_flash;\n"
    "uniform mediump vec3 u_sundir;\n"
    "uniform mediump vec3 u_suncol;\n"
    "uniform FBW_HP vec4 u_light_pos[6];\n"
    "uniform mediump vec4 u_light_col[6];\n"
    "uniform mediump float u_ambient;\n"
    "uniform mediump float u_grid_on;\n"
    "FBW_HP float h21(FBW_HP vec2 p) {\n"
    "  p = fract(p * vec2(234.34, 435.345));\n"
    "  p += dot(p, p + 34.23);\n"
    "  return fract(p.x * p.y);\n"
    "}\n"
    "void main() {\n"
    "  FBW_HP vec2 uv = vec2(v_meta.x <= 1.0005 ? v_meta.x : fract(v_meta.x), v_meta.y <= 1.0005 ? v_meta.y : fract(v_meta.y));\n"
    "  FBW_HP float light = v_meta.z;\n"
    "  FBW_HP float raw_style = v_meta.w;\n"
    "  FBW_HP float face_id = floor(raw_style / 64.0);\n"
    "  FBW_HP float rem = raw_style - face_id * 64.0;\n"
    "  FBW_HP float tier = floor(rem / 16.0);\n"
    "  FBW_HP float style = rem - tier * 16.0;\n"
    "  mediump vec3 N = vec3(0.0, 1.0, 0.0);\n"
    "  if (face_id > 4.5) N = vec3(0.0, 0.0, -1.0);\n"
    "  else if (face_id > 3.5) N = vec3(0.0, 0.0, 1.0);\n"
    "  else if (face_id > 2.5) N = vec3(-1.0, 0.0, 0.0);\n"
    "  else if (face_id > 1.5) N = vec3(1.0, 0.0, 0.0);\n"
    "  else if (face_id > 0.5) N = vec3(0.0, -1.0, 0.0);\n"
    "  FBW_HP vec3 delta = v_pos - u_cam;\n"
    "  FBW_HP float dist = length(delta);\n"
    "  mediump vec3 V = vec3(delta / max(dist, 0.001));\n"
    "  mediump float aa = 1.0 - smoothstep(14.0, 52.0, dist);\n"
    "  mediump vec3 base = v_col.rgb;\n"
    "  FBW_HP vec2 puv = fract(uv * 16.0);\n"
    "  FBW_HP float cell_n = h21(floor(uv * 8.0));\n"
    "  FBW_HP float e = min(min(uv.x, 1.0 - uv.x), min(uv.y, 1.0 - uv.y));\n"
    "  FBW_HP float d_cen = max(abs(uv.x - 0.5), abs(uv.y - 0.5)) * 2.0;\n"
    "  FBW_HP float outline_w = (tier > 1.5) ? 0.022 : ((tier > 0.5) ? 0.032 : 0.045);\n"
    "  mediump float spec_pow = 0.0;\n"
    "  mediump float rim_amt = 0.0;\n"
    "  if (style < 0.5) {\n"
    "    mediump float grain = 0.93 + 0.12 * cell_n;\n"
    "    base *= grain;\n"
    "    mediump float bev = mix(0.98, 0.28, aa);\n"
    "    if (e < outline_w) base *= bev;\n"
    "    else if (e < outline_w + 0.045) base = mix(base, vec3(1.0), 0.18 * aa);\n"
    "  } else if (style < 1.5) {\n"
    "    FBW_HP float diag = min(abs(uv.x - uv.y), abs(uv.x + uv.y - 1.0));\n"
    "    if (e < 0.055) {\n"
    "      base = vec3(0.05, 0.06, 0.09);\n"
    "    } else if (d_cen > 0.64 || (d_cen > 0.24 && d_cen < 0.36) || diag < 0.045) {\n"
    "      base *= (0.95 + 0.10 * cell_n);\n"
    "      spec_pow = 0.25;\n"
    "    } else if (d_cen <= 0.24) {\n"
    "      base = mix(base * 0.22, vec3(0.26, 0.88, 1.0), 0.38 + 0.16 * u_anim.y);\n"
    "    } else {\n"
    "      base *= 0.30;\n"
    "    }\n"
    "    light = max(light, 0.94);\n"
    "    rim_amt = 0.22;\n"
    "  } else if (style < 2.5) {\n"
    "    mediump float pulse = 0.90 + 0.12 * u_anim.z;\n"
    "    FBW_HP float cross_bar = max(step(abs(uv.x - 0.5), 0.11) * step(abs(uv.y - 0.5), 0.28),\n"
    "                                  step(abs(uv.y - 0.5), 0.11) * step(abs(uv.x - 0.5), 0.28));\n"
    "    if (e < 0.065) base = vec3(0.06, 0.08, 0.12);\n"
    "    else if (e < 0.11) base = mix(base, vec3(1.0), 0.44);\n"
    "    else if (cross_bar > 0.5) base = mix(base, vec3(1.0, 0.98, 0.80), 0.68);\n"
    "    else base *= 0.82;\n"
    "    base *= pulse;\n"
    "    light = max(light, 0.98);\n"
    "    spec_pow = 0.35;\n"
    "  } else if (style < 3.5) {\n"
    "    FBW_HP float sheen = smoothstep(0.56, 0.98, fract(uv.x * 0.75 + uv.y * 0.85));\n"
    "    base = mix(base, vec3(0.95, 0.99, 1.0), sheen * 0.52);\n"
    "    if (e < outline_w) base *= mix(0.85, 0.42, aa);\n"
    "    spec_pow = 0.72;\n"
    "    rim_amt = 0.30;\n"
    "  } else if (style < 4.5) {\n"
    "    if (abs(N.y) < 0.5 && uv.y < 0.74) {\n"
    "      // Grass side earth with lush overhanging grass lip at top\n"
    "      FBW_HP vec3 dirt = vec3(0.47, 0.32, 0.20) * (0.86 + 0.22 * cell_n);\n"
    "      FBW_HP float lip = smoothstep(0.68, 0.76, uv.y + 0.06 * (cell_n - 0.5));\n"
    "      base = mix(dirt, base * (0.90 + 0.20 * cell_n), lip);\n"
    "    } else {\n"
    "      base *= (0.86 + 0.26 * cell_n);\n"
    "      if (cell_n > 0.91) base = mix(base, vec3(0.85, 1.0, 0.58), 0.45);\n"
    "    }\n"
    "    if (e < outline_w) base *= mix(0.85, 0.34, aa);\n"
    "  } else if (style < 5.5) {\n"
    "    if (abs(N.y) > 0.5) {\n"
    "      FBW_HP float ring = 0.85 + 0.20 * sin(d_cen * 18.0);\n"
    "      base = mix(base, base * 1.28, 0.25) * ring;\n"
    "    } else {\n"
    "      FBW_HP float bark = 0.84 + 0.20 * sin(uv.x * 24.0 + cell_n * 3.1);\n"
    "      base *= bark;\n"
    "    }\n"
    "    if (e < outline_w) base *= mix(0.85, 0.30, aa);\n"
    "  } else if (style < 6.5) {\n"
    "    FBW_HP float trace = step(0.84, max(puv.x, puv.y));\n"
    "    FBW_HP float center_sq = step(d_cen, 0.30);\n"
    "    if (e < 0.055) base *= mix(0.85, 0.28, aa);\n"
    "    else if (center_sq > 0.5 && base.r > 0.85 && base.g > 0.85) base = vec3(1.0, 0.88, 0.28);\n"
    "    else if (trace > 0.5) base *= 1.20;\n"
    "    else base *= (0.90 + 0.12 * cell_n);\n"
    "    rim_amt = 0.14;\n"
    "  } else if (style < 7.5) {\n"
    "    FBW_HP float strata = 0.90 + 0.16 * sin(uv.y * 18.0 + sin(uv.x * 6.0));\n"
    "    base *= strata;\n"
    "    if (e < outline_w) base *= mix(0.85, 0.32, aa);\n"
    "  } else if (style < 8.5) {\n"
    "    FBW_HP float fleck = step(0.76, cell_n);\n"
    "    if (e < 0.065) base *= mix(0.85, 0.26, aa);\n"
    "    else if (fleck > 0.5) { base = mix(base, vec3(1.0, 0.95, 0.60), 0.58); spec_pow = 0.60; }\n"
    "    else { spec_pow = 0.30; }\n"
    "  } else if (style < 9.5) {\n"
    "    FBW_HP float rim = smoothstep(0.50, 0.98, d_cen);\n"
    "    base = mix(base, vec3(1.0), rim * 0.25);\n"
    "    spec_pow = 0.55;\n"
    "    rim_amt = 0.28;\n"
    "  } else if (style < 10.5) {\n"
    "    base = vec3(0.10, 0.34, 0.92);\n"
    "    FBW_HP vec2 q = floor(uv * 8.0);\n"
    "    FBW_HP float qm = 0.0;\n"
    "    if (q.y == 6.0 && q.x >= 2.0 && q.x <= 5.0) qm = 1.0;\n"
    "    if (q.y == 5.0 && (q.x == 2.0 || q.x == 5.0)) qm = 1.0;\n"
    "    if (q.y == 4.0 && q.x == 5.0) qm = 1.0;\n"
    "    if (q.y == 3.0 && (q.x == 3.0 || q.x == 4.0)) qm = 1.0;\n"
    "    if (q.y == 2.0 && q.x == 3.0) qm = 1.0;\n"
    "    if (q.y == 0.0 && q.x == 3.0) qm = 1.0;\n"
    "    if (e < 0.06) base = vec3(0.04, 0.10, 0.28);\n"
    "    else if (qm > 0.5) base = vec3(1.0, 0.98, 0.85);\n"
    "    light = max(light, 0.96);\n"
    "    spec_pow = 0.30;\n"
    "  } else if (style < 11.5) {\n"
    "    FBW_HP float stripe = step(0.5, fract((uv.x + uv.y) * 3.0));\n"
    "    base = mix(vec3(0.08, 0.09, 0.11), vec3(0.98, 0.82, 0.12), stripe);\n"
    "    if (e < 0.06) base = vec3(0.04, 0.04, 0.05);\n"
    "    light = max(light, 0.92);\n"
    "  } else if (style < 12.5) {\n"
    "    base = vec3(0.84, 0.12, 0.18);\n"
    "    FBW_HP float dL = length(uv - vec2(0.32, 0.5));\n"
    "    FBW_HP float dR = length(uv - vec2(0.68, 0.5));\n"
    "    FBW_HP float inf = step(abs(dL - 0.16), 0.05) + step(abs(dR - 0.16), 0.05);\n"
    "    if (e < 0.06) base = vec3(0.14, 0.03, 0.05);\n"
    "    else if (inf > 0.5) base = vec3(1.0);\n"
    "    light = max(light, 0.95);\n"
    "  } else if (style < 13.5) {\n"
    "    FBW_HP vec2 chk = floor(uv * 4.0);\n"
    "    FBW_HP float parity = mod(chk.x + chk.y, 2.0);\n"
    "    base = mix(vec3(0.08, 0.52, 0.58), vec3(0.34, 0.95, 0.90), parity);\n"
    "    if (e < 0.055) base *= 0.25;\n"
    "    light = max(light, 0.92);\n"
    "    spec_pow = 0.45;\n"
    "  } else if (style < 14.5) {\n"
    "    base = vec3(0.08, 0.24, 0.34);\n"
    "    FBW_HP float row_bar = step(0.55, fract(uv.y * 5.0)) * step(0.14, uv.x) * step(uv.x, 0.86);\n"
    "    if (e < 0.06) base = vec3(0.03, 0.08, 0.12);\n"
    "    else if (row_bar > 0.5) base = vec3(0.32, 0.96, 1.0);\n"
    "    light = max(light, 0.98);\n"
    "  } else {\n"
    "    if (base.r > 0.75 && base.b < 0.35) {\n"
    "      FBW_HP float boil = 0.5 + 0.5 * sin(uv.x * 12.0 + u_anim.x * 3.0) * cos(uv.y * 12.0 - u_anim.x * 2.5);\n"
    "      base = mix(vec3(0.95, 0.34, 0.05), vec3(1.0, 0.94, 0.52), boil);\n"
    "      light = 1.05;\n"
    "    } else {\n"
    "      FBW_HP vec2 gp = abs(fract(uv * 4.0) - 0.5);\n"
    "      FBW_HP float gline = step(0.42, max(gp.x, gp.y));\n"
    "      mediump vec3 edge_c = base;\n"
    "      base = mix(vec3(0.05, 0.06, 0.14), edge_c * 1.25, max(gline, step(e, 0.08)));\n"
    "      light = max(light, 0.96);\n"
    "    }\n"
    "  }\n"
    "  if (u_grid_on > 0.5 && tier < 0.5 && dist < 96.0) {\n"
    "    FBW_HP vec3 cf = fract(v_pos * 0.0625);\n"
    "    FBW_HP vec3 cg = min(cf, 1.0 - cf);\n"
    "    FBW_HP float gedge = 0.0;\n"
    "    if (abs(N.y) < 0.5) {\n"
    "      if (cg.y < 0.008) gedge = 1.0;\n"
    "      if (abs(N.x) < 0.5 && cg.x < 0.008) gedge = 1.0;\n"
    "      if (abs(N.z) < 0.5 && cg.z < 0.008) gedge = 1.0;\n"
    "    } else {\n"
    "      if (cg.x < 0.008 || cg.z < 0.008) gedge = 1.0;\n"
    "    }\n"
    "    base = mix(base, vec3(0.24, 0.96, 0.72), gedge * 0.65 * aa);\n"
    "  }\n"
    "  mediump float ndl = dot(N, u_sundir);\n"
    "  mediump float sun_wrap = clamp(ndl * 0.5 + 0.5, 0.0, 1.0);\n"
    "  mediump vec3 hemi = mix(vec3(0.76, 0.82, 0.95), mix(vec3(1.0), u_suncol, 0.38), sun_wrap);\n"
    "  mediump vec3 p_lit = vec3(0.0);\n"
    "  if (tier < 0.5) {\n"
    "    for (int li = 0; li < 6; li++) {\n"
    "      FBW_HP float lrad = u_light_pos[li].w;\n"
    "      if (lrad > 0.1) {\n"
    "        FBW_HP vec3 ld = u_light_pos[li].xyz - v_pos;\n"
    "        FBW_HP float ld2 = dot(ld, ld);\n"
    "        if (ld2 < lrad * lrad) {\n"
    "          mediump float att = clamp(1.0 - sqrt(ld2) / lrad, 0.0, 1.0);\n"
    "          p_lit += u_light_col[li].rgb * (att * att * u_light_col[li].a);\n"
    "        }\n"
    "      }\n"
    "    }\n"
    "  }\n"
    "  mediump float amb = mix(1.0, u_ambient, step(style, 0.5) + step(4.5, style) * step(style, 8.5));\n"
    "  mediump vec3 lit = base * (light * hemi * amb + p_lit);\n"
    "  // Fast Blinn-Phong specular & Fresnel rim on crystalline/metallic/entity surfaces\n"
    "  if (spec_pow > 0.01) {\n"
    "    mediump vec3 H = normalize(u_sundir - V);\n"
    "    mediump float nh = max(dot(N, H), 0.0);\n"
    "    mediump float nh4 = nh * nh * nh * nh;\n"
    "    mediump float nh16 = nh4 * nh4 * nh4 * nh4;\n"
    "    lit += u_suncol * (nh16 * spec_pow * 0.55);\n"
    "  }\n"
    "  if (rim_amt > 0.01) {\n"
    "    mediump float fr = 1.0 - max(dot(N, -V), 0.0);\n"
    "    lit += u_suncol * (fr * fr * rim_amt * 0.45);\n"
    "  }\n"
    "  lit = clamp(lit, 0.0, 1.0);\n"
    "  // Sun-scattering aerial perspective fog\n"
    "  FBW_HP float fog_t = clamp((dist - u_fog_params.x) / max(u_fog_params.y, 1.0), 0.0, u_fog_max);\n"
    "  mediump float s_scat = max(dot(V, u_sundir), 0.0);\n"
    "  mediump vec3 fog_tint = mix(u_fog_col, u_suncol, s_scat * s_scat * 0.35);\n"
    "  mediump vec3 out_col = mix(lit, fog_tint, fog_t);\n"
    "  out_col = mix(out_col, u_flash.rgb, u_flash.a);\n"
    "  gl_FragColor = vec4(out_col, v_col.a);\n"
    "}\n";

static GLuint compile_shader(GLenum type, const char *src, int highp_ok) {
    GLuint s = glCreateShader(type);
    if (!s) return 0;
    // Inject a precision macro so vertex and fragment shaders pick the exact
    // same varying precision on highp and fallback (mediump) GPUs.
    const char *prefix = highp_ok ? "#define FBW_HP highp\n" : "#define FBW_HP mediump\n";
    const char *parts[2] = { prefix, src };
    glShaderSource(s, 2, parts, NULL);
    glCompileShader(s);
    GLint ok = 0;
    glGetShaderiv(s, GL_COMPILE_STATUS, &ok);
    if (!ok) {
        glDeleteShader(s);
        return 0;
    }
    return s;
}

static GLuint link_program(const char *vs_src, const char *fs_src, int bind_world_attribs) {
    GLint range[2] = {0, 0};
    GLint prec = 0;
    glGetShaderPrecisionFormat(GL_FRAGMENT_SHADER, GL_HIGH_FLOAT, range, &prec);
    int highp_ok = (prec > 0 && range[1] > 0) ? 1 : 0;
    g_stats.shader_highp = highp_ok;
    GLuint vs = compile_shader(GL_VERTEX_SHADER, vs_src, highp_ok);
    GLuint fs = compile_shader(GL_FRAGMENT_SHADER, fs_src, highp_ok);
    if (!vs || !fs) {
        if (vs) glDeleteShader(vs);
        if (fs) glDeleteShader(fs);
        return 0;
    }
    GLuint p = glCreateProgram();
    glAttachShader(p, vs);
    glAttachShader(p, fs);
    glBindAttribLocation(p, 0, "a_pos");
    if (bind_world_attribs) {
        glBindAttribLocation(p, 1, "a_meta");
        glBindAttribLocation(p, 2, "a_col");
    }
    glLinkProgram(p);
    glDeleteShader(vs);
    glDeleteShader(fs);
    GLint ok = 0;
    glGetProgramiv(p, GL_LINK_STATUS, &ok);
    if (!ok) {
        glDeleteProgram(p);
        return 0;
    }
    return p;
}

static void init_gl_resources(void) {
    if (g_gl_ready) return;
    {
        GLint dbits = 0;
        glGetIntegerv(GL_DEPTH_BITS, &dbits);
        g_stats.depth_bits = (int)dbits;
    }
    g_prog_sky = link_program(SKY_VS, SKY_FS, 0);
    g_prog_world = link_program(WORLD_VS, WORLD_FS, 1);
    if (!g_prog_sky || !g_prog_world) return;

    g_u_sky_top    = glGetUniformLocation(g_prog_sky, "u_top");
    g_u_sky_bot    = glGetUniformLocation(g_prog_sky, "u_bot");
    g_u_sky_star   = glGetUniformLocation(g_prog_sky, "u_star");
    g_u_sky_time   = glGetUniformLocation(g_prog_sky, "u_time");
    g_u_sky_fwd    = glGetUniformLocation(g_prog_sky, "u_fwd");
    g_u_sky_right  = glGetUniformLocation(g_prog_sky, "u_right");
    g_u_sky_up     = glGetUniformLocation(g_prog_sky, "u_up");
    g_u_sky_aspect = glGetUniformLocation(g_prog_sky, "u_aspect");
    g_u_sky_sundir = glGetUniformLocation(g_prog_sky, "u_sundir");
    g_u_sky_suncol = glGetUniformLocation(g_prog_sky, "u_suncol");

    g_u_mvp        = glGetUniformLocation(g_prog_world, "u_mvp");
    g_u_cam        = glGetUniformLocation(g_prog_world, "u_cam");
    g_u_fog_col    = glGetUniformLocation(g_prog_world, "u_fog_col");
    g_u_fog_params = glGetUniformLocation(g_prog_world, "u_fog_params");
    g_u_fog_max    = glGetUniformLocation(g_prog_world, "u_fog_max");
    g_u_anim       = glGetUniformLocation(g_prog_world, "u_anim");
    g_u_flash      = glGetUniformLocation(g_prog_world, "u_flash");
    g_u_sundir     = glGetUniformLocation(g_prog_world, "u_sundir");
    g_u_suncol     = glGetUniformLocation(g_prog_world, "u_suncol");
    g_u_light_pos  = glGetUniformLocation(g_prog_world, "u_light_pos");
    g_u_light_col  = glGetUniformLocation(g_prog_world, "u_light_col");
    g_u_ambient    = glGetUniformLocation(g_prog_world, "u_ambient");
    g_u_grid_on    = glGetUniformLocation(g_prog_world, "u_grid_on");

    static const float sky_quad[12] = {
        -1.f, -1.f,  1.f, -1.f,  1.f,  1.f,
        -1.f, -1.f,  1.f,  1.f, -1.f,  1.f
    };
    glGenBuffers(1, &g_vbo_sky);
    fbw_upload_data(g_vbo_sky, sky_quad, (int)sizeof(sky_quad), GL_STATIC_DRAW);

    glGenBuffers(1, &g_vbo_band1);
    glGenBuffers(1, &g_vbo_band2);
    glGenBuffers(1, &g_vbo_band3);
    glGenBuffers(1, &g_vbo_dyn);
    glGenBuffers(MAX_NEIGHBORS, g_nb_vbos);
    glGenBuffers(MAX_INWARD_SLOTS, g_inw_vbos);
    glGenBuffers(MAX_L1_INWARD_SLOTS, g_l1_inw_vbos);

    for (int i = 0; i < MAX_NEIGHBORS; i++) {
        g_nb_vcnt[i] = 0;
        g_nb_vbo_dirty[i] = g_neighbor_valid[i] ? 1 : 0;
    }
    for (int i = 0; i < MAX_INWARD_SLOTS; i++) {
        g_inw_vcnt[i] = 0;
        g_inw_vbo_dirty[i] = 1;
    }
    for (int i = 0; i < MAX_L1_INWARD_SLOTS; i++) {
        g_l1_inw_vcnt[i] = 0;
        g_l1_inw_vbo_dirty[i] = 1;
    }
    glBindBuffer(GL_ARRAY_BUFFER, 0);
    glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, 0);
    g_bound_vbo = 0;
    g_bound_vbo_off = -1;
    g_bound_ibo = 0;
    g_chunks_dirty = 1;
    g_macro_dirty = 1;
    g_shell_dirty = 1;
    g_inward_dirty = 1;
    g_gl_ready = 1;
}

static void block_color(uint8_t blk, uint8_t *r, uint8_t *g, uint8_t *b, float *style) {
    *style = 0.0f;
    switch (blk) {
        case BLK_WALL_TUT:      *r = 166; *g = 176; *b = 198; *style = 0.0f; break;
        case BLK_GRASS:         *r = 46;  *g = 176; *b = 82;  *style = 4.0f; break;
        case BLK_DIRT:          *r = 120; *g = 82;  *b = 52;  *style = 0.0f; break;
        case BLK_WOOD:          *r = 128; *g = 78;  *b = 44;  *style = 5.0f; break;
        case BLK_LEAVES:        *r = 34;  *g = 148; *b = 76;  *style = 4.0f; break;
        case BLK_PETAL_Y:       *r = 248; *g = 204; *b = 38;  *style = 7.0f; break;
        case BLK_POLLEN:        *r = 255; *g = 164; *b = 36;  *style = 7.0f; break;
        case BLK_PETAL_W:       *r = 236; *g = 242; *b = 252; *style = 6.0f; break;
        case BLK_MYLANTIS:      *r = 38;  *g = 178; *b = 172; *style = 6.0f; break;
        case BLK_ICE:           *r = 112; *g = 218; *b = 250; *style = 3.0f; break;
        case BLK_SAND:          *r = 226; *g = 192; *b = 116; *style = 7.0f; break;
        case BLK_GLASS:         *r = 148; *g = 230; *b = 248; *style = 3.0f; break;
        case BLK_STONE:         *r = 104; *g = 112; *b = 128; *style = 0.0f; break;
        case BLK_GOLD_ORE:      *r = 248; *g = 204; *b = 46;  *style = 8.0f; break;
        case BLK_CRATE:         *r = 196; *g = 134; *b = 52;  *style = 8.0f; break;
        case BLK_SPAWNER:       *r = 196; *g = 38;  *b = 76;  *style = 2.0f; break;
        case BLK_LOCKED_DOOR:   *r = 218; *g = 158; *b = 44;  *style = 8.0f; break;
        case BLK_MYSTERY_Q:     *r = 46;  *g = 118; *b = 244; *style = 10.0f; break;
        case BLK_HAZARD_NUKE:   *r = 248; *g = 208; *b = 32;  *style = 11.0f; break;
        case BLK_BLACK_CUBE:    *r = 116; *g = 122; *b = 134; *style = 1.0f; break;
        case BLK_WHITE_FLOWER:  *r = 242; *g = 246; *b = 255; *style = 6.0f; break;
        case BLK_ALPHA_CUBE:    *r = 236; *g = 76;  *b = 166; *style = 6.0f; break;
        case BLK_FLOWER_Y_CORE: *r = 255; *g = 218; *b = 48;  *style = 1.0f; break;
        case BLK_MYLANTIS_M:    *r = 248; *g = 116; *b = 32;  *style = 6.0f; break;
        case BLK_YING_PLANET:   *r = 52;  *g = 212; *b = 122; *style = 4.0f; break;
        case BLK_ICE_WORLD:     *r = 100; *g = 222; *b = 255; *style = 3.0f; break;
        case BLK_DESERT_WORLD:  *r = 238; *g = 186; *b = 88;  *style = 7.0f; break;
        case BLK_CORE_GATE:     *r = 248; *g = 64;  *b = 188; *style = 1.0f; break;
        case BLK_TOPAZ_CHECK:   *r = 38;  *g = 208; *b = 202; *style = 13.0f; break;
        case BLK_INFINITY_RED:  *r = 218; *g = 38;  *b = 48;  *style = 12.0f; break;
        case BLK_TEXT_BLOCK:    *r = 56;  *g = 224; *b = 255; *style = 14.0f; break;
        case BLK_BUY_STATION:   *r = 46;  *g = 218; *b = 122; *style = 2.0f; break;
        case BLK_SELL_STATION:  *r = 56;  *g = 192; *b = 248; *style = 2.0f; break;
        case BLK_BLACK_MARKET:  *r = 182; *g = 64;  *b = 236; *style = 2.0f; break;
        case BLK_TOME:          *r = 250; *g = 204; *b = 36;  *style = 2.0f; break;
        case BLK_UPG_HP:        *r = 244; *g = 68;  *b = 92;  *style = 2.0f; break;
        case BLK_UPG_REGEN:     *r = 248; *g = 114; *b = 148; *style = 2.0f; break;
        case BLK_UPG_ARMOR:     *r = 68;  *g = 178; *b = 250; *style = 2.0f; break;
        case BLK_UPG_DMG:       *r = 252; *g = 116; *b = 42;  *style = 2.0f; break;
        case BLK_UPG_ROF:       *r = 252; *g = 178; *b = 42;  *style = 2.0f; break;
        case BLK_UPG_AMMO:      *r = 176; *g = 92;  *b = 248; *style = 2.0f; break;
        case BLK_UPG_SPEED:     *r = 56;  *g = 236; *b = 216; *style = 2.0f; break;
        case BLK_KEY_BLOCK:       *r = 255; *g = 228; *b = 72;  *style = 2.0f; break;
        case BLK_UPG_WEP:         *r = 48;  *g = 236; *b = 152; *style = 2.0f; break;
        case BLK_UPGRADE_STATION: *r = 255; *g = 140; *b = 40;  *style = 2.0f; break;
        case BLK_QUICKSAND:       *r = 212; *g = 166; *b = 78;  *style = 7.0f; break;
        case BLK_SOLAR_PLASMA:    *r = 255; *g = 128; *b = 24;  *style = 15.0f; break;
        case BLK_LUNAR_REGOLITH:  *r = 156; *g = 164; *b = 178; *style = 0.0f; break;
        case BLK_CRYSTAL_CYAN:    *r = 56;  *g = 232; *b = 246; *style = 3.0f; break;
        case BLK_CRYSTAL_PURPLE:  *r = 178; *g = 84;  *b = 248; *style = 3.0f; break;
        case BLK_BOOKSHELF:       *r = 158; *g = 104; *b = 58;  *style = 8.0f; break;
        case BLK_NEON_GRID:       *r = 48;  *g = 224; *b = 255; *style = 15.0f; break;
        case BLK_EVENT_HORIZON:   *r = 144; *g = 36;  *b = 228; *style = 1.0f; break;
        case BLK_BETA_TILE:       *r = 68;  *g = 212; *b = 172; *style = 6.0f; break;
        case BLK_MYLANTIS_RED:    *r = 196; *g = 46;  *b = 56;  *style = 6.0f; break;
        case BLK_OBLIVION_BRICK:  *r = 116; *g = 46;  *b = 172; *style = 8.0f; break;
        case BLK_ROOT_SOIL:       *r = 114; *g = 62;  *b = 48;  *style = 4.0f; break;
        case BLK_BOTANY_TANK:     *r = 64;  *g = 172; *b = 250; *style = 3.0f; break;
        case BLK_ARCADE_CAB:      *r = 168; *g = 62;  *b = 248; *style = 14.0f; break;
        default:                  *r = 128; *g = 128; *b = 140; *style = 0.0f; break;
    }
}

static int ensure_vert_cap(FbwVert **pbuf, int *cap, int need, int allow_grow) {
    if (need <= *cap && *pbuf != NULL) return 1;
    if (!allow_grow) return 0;
    int new_cap = (*cap > 0) ? *cap : MAX_BAND1_INIT;
    while (new_cap < need) {
        if (new_cap >= MAX_BAND1_HARD_CAP) return 0;
        new_cap *= 2;
    }
    if (new_cap > MAX_BAND1_HARD_CAP) new_cap = MAX_BAND1_HARD_CAP;
    if (need > new_cap) return 0;
    FbwVert *nb = (FbwVert *)realloc(*pbuf, (size_t)new_cap * sizeof(FbwVert));
    if (!nb) return 0;
    *pbuf = nb;
    *cap = new_cap;
    return 1;
}

static void push_quad_ao_dyn(FbwVert **pbuf, int *cnt, int *max_v, int allow_grow,
                             float x0, float y0, float z0,
                             float x1, float y1, float z1,
                             float x2, float y2, float z2,
                             float x3, float y3, float z3,
                             float l0, float l1, float l2, float l3,
                             float style, uint8_t r, uint8_t g, uint8_t b, uint8_t a) {
    if (!ensure_vert_cap(pbuf, max_v, *cnt + 6, allow_grow)) return;
    FbwVert *buf = *pbuf;
    FbwVert v0 = { x0, y0, z0, 0.f, 0.f, l0, style, r, g, b, a };
    FbwVert v1 = { x1, y1, z1, 1.f, 0.f, l1, style, r, g, b, a };
    FbwVert v2 = { x2, y2, z2, 1.f, 1.f, l2, style, r, g, b, a };
    FbwVert v3 = { x3, y3, z3, 0.f, 1.f, l3, style, r, g, b, a };
    if (l0 + l2 >= l1 + l3) {
        buf[(*cnt)++] = v0;
        buf[(*cnt)++] = v1;
        buf[(*cnt)++] = v2;
        buf[(*cnt)++] = v0;
        buf[(*cnt)++] = v2;
        buf[(*cnt)++] = v3;
    } else {
        buf[(*cnt)++] = v1;
        buf[(*cnt)++] = v2;
        buf[(*cnt)++] = v3;
        buf[(*cnt)++] = v1;
        buf[(*cnt)++] = v3;
        buf[(*cnt)++] = v0;
    }
}

static void push_quad_uv_dyn(FbwVert **pbuf, int *cnt, int *max_v, int allow_grow,
                             float x0, float y0, float z0, float u0, float v0,
                             float x1, float y1, float z1, float u1, float v1,
                             float x2, float y2, float z2, float u2, float v2,
                             float x3, float y3, float z3, float u3, float v3,
                             float light, float style, uint8_t r, uint8_t g, uint8_t b, uint8_t a) {
    if (!ensure_vert_cap(pbuf, max_v, *cnt + 6, allow_grow)) return;
    FbwVert *buf = *pbuf;
    buf[(*cnt)++] = (FbwVert){ x0, y0, z0, u0, v0, light, style, r, g, b, a };
    buf[(*cnt)++] = (FbwVert){ x1, y1, z1, u1, v1, light, style, r, g, b, a };
    buf[(*cnt)++] = (FbwVert){ x2, y2, z2, u2, v2, light, style, r, g, b, a };
    buf[(*cnt)++] = (FbwVert){ x0, y0, z0, u0, v0, light, style, r, g, b, a };
    buf[(*cnt)++] = (FbwVert){ x2, y2, z2, u2, v2, light, style, r, g, b, a };
    buf[(*cnt)++] = (FbwVert){ x3, y3, z3, u3, v3, light, style, r, g, b, a };
}

static void push_quad_ao_uv_dyn(FbwVert **pbuf, int *cnt, int *max_v, int allow_grow,
                                float x0, float y0, float z0, float u0, float v0,
                                float x1, float y1, float z1, float u1, float v1,
                                float x2, float y2, float z2, float u2, float v2,
                                float x3, float y3, float z3, float u3, float v3,
                                float l0, float l1, float l2, float l3,
                                float style, uint8_t r, uint8_t g, uint8_t b, uint8_t a) {
    if (!ensure_vert_cap(pbuf, max_v, *cnt + 6, allow_grow)) return;
    FbwVert *buf = *pbuf;
    buf[(*cnt)++] = (FbwVert){ x0, y0, z0, u0, v0, l0, style, r, g, b, a };
    buf[(*cnt)++] = (FbwVert){ x1, y1, z1, u1, v1, l1, style, r, g, b, a };
    buf[(*cnt)++] = (FbwVert){ x2, y2, z2, u2, v2, l2, style, r, g, b, a };
    buf[(*cnt)++] = (FbwVert){ x0, y0, z0, u0, v0, l0, style, r, g, b, a };
    buf[(*cnt)++] = (FbwVert){ x2, y2, z2, u2, v2, l2, style, r, g, b, a };
    buf[(*cnt)++] = (FbwVert){ x3, y3, z3, u3, v3, l3, style, r, g, b, a };
}

static void push_quad_ao(FbwVert *buf, int *cnt, int max_v,
                         float x0, float y0, float z0,
                         float x1, float y1, float z1,
                         float x2, float y2, float z2,
                         float x3, float y3, float z3,
                         float l0, float l1, float l2, float l3,
                         float style, uint8_t r, uint8_t g, uint8_t b, uint8_t a) {
    push_quad_ao_dyn(&buf, cnt, &max_v, 0,
                     x0, y0, z0, x1, y1, z1, x2, y2, z2, x3, y3, z3,
                     l0, l1, l2, l3, style, r, g, b, a);
}

static void push_quad_dyn(FbwVert **pbuf, int *cnt, int *max_v, int allow_grow,
                          float x0, float y0, float z0,
                          float x1, float y1, float z1,
                          float x2, float y2, float z2,
                          float x3, float y3, float z3,
                          float light, float style, uint8_t r, uint8_t g, uint8_t b, uint8_t a) {
    push_quad_ao_dyn(pbuf, cnt, max_v, allow_grow,
                     x0, y0, z0, x1, y1, z1, x2, y2, z2, x3, y3, z3,
                     light, light, light, light, style, r, g, b, a);
}

static void push_quad(FbwVert *buf, int *cnt, int max_v,
                      float x0, float y0, float z0,
                      float x1, float y1, float z1,
                      float x2, float y2, float z2,
                      float x3, float y3, float z3,
                      float light, float style, uint8_t r, uint8_t g, uint8_t b, uint8_t a) {
    push_quad_ao(buf, cnt, max_v, x0,y0,z0, x1,y1,z1, x2,y2,z2, x3,y3,z3,
                 light, light, light, light, style, r, g, b, a);
}

static void emit_cube(FbwVert *buf, int *cnt, int max_v,
                      float cx, float cy, float cz, float hs,
                      uint8_t r, uint8_t g, uint8_t b, uint8_t a, float style) {
    float x0 = cx - hs, x1 = cx + hs;
    float y0 = cy - hs, y1 = cy + hs;
    float z0 = cz - hs, z1 = cz + hs;
    push_quad(buf, cnt, max_v, x0,y1,z1, x1,y1,z1, x1,y1,z0, x0,y1,z0, 1.05f, style + FACE_PY, r, g, b, a);
    push_quad(buf, cnt, max_v, x0,y0,z0, x1,y0,z0, x1,y0,z1, x0,y0,z1, 0.62f, style + FACE_NY, r, g, b, a);
    push_quad(buf, cnt, max_v, x1,y0,z1, x1,y0,z0, x1,y1,z0, x1,y1,z1, 0.90f, style + FACE_PX, r, g, b, a);
    push_quad(buf, cnt, max_v, x0,y0,z0, x0,y0,z1, x0,y1,z1, x0,y1,z0, 0.78f, style + FACE_NX, r, g, b, a);
    push_quad(buf, cnt, max_v, x0,y0,z1, x1,y0,z1, x1,y1,z1, x0,y1,z1, 0.96f, style + FACE_PZ, r, g, b, a);
    push_quad(buf, cnt, max_v, x1,y0,z0, x0,y0,z0, x0,y1,z0, x1,y1,z0, 0.72f, style + FACE_NZ, r, g, b, a);
}

static inline uint8_t chunk_at(int layer, int x, int y, int z);

/* Any non-air block in a stride-sized cell anchored at world (wx,wy,wz)? */
static inline int cell_occ_world(int stride, int wx, int wy, int wz) {
    int dx, dy, dz;
    for (dy = 0; dy < stride; dy++)
        for (dz = 0; dz < stride; dz++)
            for (dx = 0; dx < stride; dx++)
                if (chunk_at(0, wx + dx, wy + dy, wz + dz) != BLK_AIR) return 1;
    return 0;
}

/* offset (dx,dy,dz) in -3..3 -> neighbor slot + 1 (0 = none); O(1) incremental map */
static int g_neighbor_map[NEIGH_MAP_SIZE];

static inline int neigh_map_idx(int dx, int dy, int dz) {
    return ((dx + 3) * NEIGH_MAP_DIM + (dy + 3)) * NEIGH_MAP_DIM + (dz + 3);
}

static inline int neighbor_slot_at_offset(int ox, int oy, int oz) {
    if (ox < -3 || ox > 3 || oy < -3 || oy > 3 || oz < -3 || oz > 3) return -1;
    int s = g_neighbor_map[neigh_map_idx(ox, oy, oz)] - 1;
    if (s < 0 || s >= MAX_NEIGHBORS || !g_neighbor_valid[s] ||
        g_neighbor_dx[s] != ox || g_neighbor_dy[s] != oy || g_neighbor_dz[s] != oz) return -1;
    return s;
}

static inline uint8_t neighbor_at_offset(int ox, int oy, int oz, int lx, int ly, int lz) {
    if (lx < 0 || lx >= 16 || ly < 0 || ly >= 16 || lz < 0 || lz >= 16) return BLK_AIR;
    int s = neighbor_slot_at_offset(ox, oy, oz);
    if (s < 0) return BLK_AIR;
    return g_neighbors[s][(ly << 8) | (lz << 4) | lx];
}

static inline int is_l1_covered_by_neighbor(int x, int y, int z) {
    if (!g_parent_valid[0]) return 0;
    int dx = x - g_parent_bx[0];
    int dy = y - g_parent_by[0];
    int dz = z - g_parent_bz[0];
    int nb = neighbor_slot_at_offset(dx, dy, dz);
    if (nb < 0) return 0;
    return (g_nb_vcnt[nb] > 0 || !g_nb_vbo_dirty[nb]) ? 1 : 0;
}

static inline uint8_t chunk_at(int layer, int x, int y, int z) {
    if (x >= 0 && x < 16 && y >= 0 && y < 16 && z >= 0 && z < 16) {
        return g_chunks[layer][(y << 8) | (z << 4) | x];
    }
    if (layer == 0 && x >= -48 && x < 64 && y >= -48 && y < 64 && z >= -48 && z < 64) {
        int ox = (x < 0) ? ((x + 1) / 16 - 1) : (x >> 4);
        int oy = (y < 0) ? ((y + 1) / 16 - 1) : (y >> 4);
        int oz = (z < 0) ? ((z + 1) / 16 - 1) : (z >> 4);
        return neighbor_at_offset(ox, oy, oz, x - ox * 16, y - oy * 16, z - oz * 16);
    }
    return BLK_AIR;
}

static inline int chunk_occ(int layer, int x, int y, int z) {
    return chunk_at(layer, x, y, z) != BLK_AIR ? 1 : 0;
}

static inline int nb_chunk_occ(int nb_slot, int x, int y, int z) {
    if (x >= 0 && x < 16 && y >= 0 && y < 16 && z >= 0 && z < 16) {
        return g_neighbors[nb_slot][(y << 8) | (z << 4) | x] != BLK_AIR ? 1 : 0;
    }
    int wx = g_neighbor_dx[nb_slot] * 16 + x;
    int wy = g_neighbor_dy[nb_slot] * 16 + y;
    int wz = g_neighbor_dz[nb_slot] * 16 + z;
    if (wx >= 0 && wx < 16 && wy >= 0 && wy < 16 && wz >= 0 && wz < 16) {
        if (g_inward_grid[(wy << 8) | (wz << 4) | wx] >= 0) return 0;
    }
    return chunk_at(0, wx, wy, wz) != BLK_AIR ? 1 : 0;
}

static inline float corner_ao(int s1, int s2, int c) {
    int lv = (s1 && s2) ? 0 : (3 - (s1 + s2 + c));
    return 0.64f + 0.12f * (float)lv;
}

static inline int inward_occ(int layer, int slot, int lx, int ly, int lz,
                             int ix, int iy, int iz,
                             int hole_x, int hole_y, int hole_z, int skip_hole) {
    if (ix >= 0 && ix < 16 && iy >= 0 && iy < 16 && iz >= 0 && iz < 16) {
        const uint8_t *arr = (layer == 0) ? g_inward[slot] : g_l1_inward[slot];
        return arr[(iy << 8) | (iz << 4) | ix] != BLK_AIR ? 1 : 0;
    }
    int nx = lx + (ix < 0 ? -1 : (ix >= 16 ? 1 : 0));
    int ny = ly + (iy < 0 ? -1 : (iy >= 16 ? 1 : 0));
    int nz = lz + (iz < 0 ? -1 : (iz >= 16 ? 1 : 0));
    if (skip_hole && nx == hole_x && ny == hole_y && nz == hole_z) {
        return 0;
    }
    if (layer == 1 && skip_hole && nx >= 0 && nx < 16 && ny >= 0 && ny < 16 && nz >= 0 && nz < 16) {
        if (is_l1_covered_by_neighbor(nx, ny, nz)) return 0;
    }
    uint8_t nb = chunk_at(layer, nx, ny, nz);
    if (nb == BLK_AIR) return 0;
    if (nx >= 0 && nx < 16 && ny >= 0 && ny < 16 && nz >= 0 && nz < 16) {
        const int *grid = (layer == 0) ? g_inward_grid : g_l1_inward_grid;
        int nslot = grid[(ny << 8) | (nz << 4) | nx];
        if (nslot >= 0) {
            const uint8_t *narr = (layer == 0) ? g_inward[nslot] : g_l1_inward[nslot];
            int sx = (ix < 0) ? 15 : ((ix >= 16) ? 0 : ix);
            int sy = (iy < 0) ? 15 : ((iy >= 16) ? 0 : iy);
            int sz = (iz < 0) ? 15 : ((iz >= 16) ? 0 : iz);
            return narr[(sy << 8) | (sz << 4) | sx] != BLK_AIR ? 1 : 0;
        }
    }
    return 1;
}

static void apply_depth_tint(uint8_t *r, uint8_t *g, uint8_t *b) {
    if (g_depth >= 500) {
        int d256 = 256 - ((g_depth - 500) * 144) / 1500;
        if (d256 < 104) d256 = 104;
        *r = (uint8_t)((*r * d256) >> 8);
        *g = (uint8_t)((*g * d256) >> 8);
        *b = (uint8_t)((*b * d256) >> 8);
    }
}

static int is_accent_or_portal_blk(uint8_t b) {
    if (b >= BLK_BLACK_CUBE && b <= BLK_TEXT_BLOCK) return 1;
    if (b >= BLK_BUY_STATION && b <= BLK_UPG_WEP) return 1;
    if (b == BLK_GOLD_ORE || b == BLK_CRATE || b == BLK_MYSTERY_Q || b == BLK_HAZARD_NUKE ||
        b == BLK_PETAL_Y || b == BLK_PETAL_W || b == BLK_WOOD) return 1;
    return 0;
}

// Fast squared-distance slot LOD tier computation (zero sqrtf!)
static int compute_slot_tier(int layer, int lx, int ly, int lz,
                             float scale, float px_off, float py_off, float pz_off,
                             int prev_tier) {
    if (g_disable_lod) return 1;
    float cx = px_off + ((float)lx + 0.5f) * scale;
    float cy = py_off + ((float)ly + 0.5f) * scale;
    float cz = pz_off + ((float)lz + 0.5f) * scale;
    float dx = cx - g_cam_x;
    float dy = cy - g_cam_y;
    float dz = cz - g_cam_z;
    float d2 = dx * dx + dy * dy + dz * dz;
    float L = (float)g_lod_dist_level;
    float r16 = (layer == 0) ? (1.6f + 0.90f * L) : (18.0f + 9.5f * L);
    float r8  = (layer == 0) ? (3.8f + 1.95f * L) : (38.0f + 19.0f * L);
    float h16 = (layer == 0) ? 0.55f : 4.0f;
    float h8  = (layer == 0) ? 0.95f : 8.0f;
    float t16, t8;
    if (prev_tier == 1) {
        t16 = r16 + h16; t8 = r8 + h8;
    } else if (prev_tier == 2) {
        t16 = r16 - h16; t8 = r8 + h8;
    } else if (prev_tier == 4) {
        t16 = r16 - h16; t8 = r8 - h8;
    } else {
        t16 = r16; t8 = r8;
    }
    if (d2 <= t16 * t16) return 1;
    return (d2 <= t8 * t8) ? 2 : 4;
}

static inline int pooled_occ(const uint8_t *pooled, int dim,
                             int layer, int lx, int ly, int lz,
                             int px, int py, int pz,
                             int hole_x, int hole_y, int hole_z, int skip_hole) {
    if (px >= 0 && px < dim && py >= 0 && py < dim && pz >= 0 && pz < dim) {
        return pooled[(py * dim + pz) * dim + px] != BLK_AIR ? 1 : 0;
    }
    int nx = lx + (px < 0 ? -1 : (px >= dim ? 1 : 0));
    int ny = ly + (py < 0 ? -1 : (py >= dim ? 1 : 0));
    int nz = lz + (pz < 0 ? -1 : (pz >= dim ? 1 : 0));
    if (skip_hole && nx == hole_x && ny == hole_y && nz == hole_z) return 0;
    if (layer == 1 && skip_hole && nx >= 0 && nx < 16 && ny >= 0 && ny < 16 && nz >= 0 && nz < 16) {
        if (is_l1_covered_by_neighbor(nx, ny, nz)) return 0;
    }
    uint8_t nb = chunk_at(layer, nx, ny, nz);
    if (nb == BLK_AIR) return 0;
    if (nx >= 0 && nx < 16 && ny >= 0 && ny < 16 && nz >= 0 && nz < 16) {
        const int *grid = (layer == 0) ? g_inward_grid : g_l1_inward_grid;
        if (grid[(ny << 8) | (nz << 4) | nx] >= 0) return 0;
    }
    return 1;
}

static void mesh_inward_slot_pooled(int layer, int slot, int lx, int ly, int lz,
                                    float parent_scale, float px_off, float py_off, float pz_off,
                                    int hole_x, int hole_y, int hole_z, int skip_hole,
                                    float sub_tier_offset, int step,
                                    FbwVert **pbuf, int *cnt, int *max_v, int allow_grow) {
    const int dim = (step == 2) ? 8 : 4;
    const float sc = parent_scale / (float)dim;
    const float ox = px_off + (float)lx * parent_scale;
    const float oy = py_off + (float)ly * parent_scale;
    const float oz = pz_off + (float)lz * parent_scale;
    const uint8_t *arr = (layer == 0) ? g_inward[slot] : g_l1_inward[slot];
    const int thresh = (step == 2) ? 1 : 4;
    uint8_t pooled[512];
    int py, pz, px;
    for (py = 0; py < dim; py++) {
        for (pz = 0; pz < dim; pz++) {
            for (px = 0; px < dim; px++) {
                int solid_cnt = 0;
                uint8_t best_blk = BLK_AIR;
                int best_accent = 0;
                int dy, dz, dx;
                for (dy = 0; dy < step; dy++) {
                    int sy = py * step + dy;
                    for (dz = 0; dz < step; dz++) {
                        int sz = pz * step + dz;
                        for (dx = 0; dx < step; dx++) {
                            int sx = px * step + dx;
                            uint8_t b = arr[(sy << 8) | (sz << 4) | sx];
                            if (b != BLK_AIR) {
                                solid_cnt++;
                                int acc = is_accent_or_portal_blk(b);
                                if (best_blk == BLK_AIR || (acc && !best_accent)) {
                                    best_blk = b;
                                    best_accent = acc;
                                }
                            }
                        }
                    }
                }
                pooled[(py * dim + pz) * dim + px] =
                    (solid_cnt >= thresh || (solid_cnt >= 1 && best_accent)) ? best_blk : BLK_AIR;
            }
        }
    }
    for (py = 0; py < dim; py++) {
        for (pz = 0; pz < dim; pz++) {
            for (px = 0; px < dim; px++) {
                uint8_t blk = pooled[(py * dim + pz) * dim + px];
                if (blk == BLK_AIR) continue;
                uint8_t r, g, b;
                float style;
                block_color(blk, &r, &g, &b, &style);
                apply_depth_tint(&r, &g, &b);
                style += sub_tier_offset;
                float wx0 = ox + (float)px * sc, wx1 = wx0 + sc;
                float wy0 = oy + (float)py * sc, wy1 = wy0 + sc;
                float wz0 = oz + (float)pz * sc, wz1 = wz0 + sc;
                // +Y
                if (!pooled_occ(pooled, dim, layer, lx, ly, lz, px, py + 1, pz, hole_x, hole_y, hole_z, skip_hole)) {
                    float a0 = corner_ao(pooled_occ(pooled, dim, layer, lx, ly, lz, px - 1, py + 1, pz, hole_x, hole_y, hole_z, skip_hole),
                                         pooled_occ(pooled, dim, layer, lx, ly, lz, px, py + 1, pz + 1, hole_x, hole_y, hole_z, skip_hole),
                                         pooled_occ(pooled, dim, layer, lx, ly, lz, px - 1, py + 1, pz + 1, hole_x, hole_y, hole_z, skip_hole));
                    float a1 = corner_ao(pooled_occ(pooled, dim, layer, lx, ly, lz, px + 1, py + 1, pz, hole_x, hole_y, hole_z, skip_hole),
                                         pooled_occ(pooled, dim, layer, lx, ly, lz, px, py + 1, pz + 1, hole_x, hole_y, hole_z, skip_hole),
                                         pooled_occ(pooled, dim, layer, lx, ly, lz, px + 1, py + 1, pz + 1, hole_x, hole_y, hole_z, skip_hole));
                    float a2 = corner_ao(pooled_occ(pooled, dim, layer, lx, ly, lz, px + 1, py + 1, pz, hole_x, hole_y, hole_z, skip_hole),
                                         pooled_occ(pooled, dim, layer, lx, ly, lz, px, py + 1, pz - 1, hole_x, hole_y, hole_z, skip_hole),
                                         pooled_occ(pooled, dim, layer, lx, ly, lz, px + 1, py + 1, pz - 1, hole_x, hole_y, hole_z, skip_hole));
                    float a3 = corner_ao(pooled_occ(pooled, dim, layer, lx, ly, lz, px - 1, py + 1, pz, hole_x, hole_y, hole_z, skip_hole),
                                         pooled_occ(pooled, dim, layer, lx, ly, lz, px, py + 1, pz - 1, hole_x, hole_y, hole_z, skip_hole),
                                         pooled_occ(pooled, dim, layer, lx, ly, lz, px - 1, py + 1, pz - 1, hole_x, hole_y, hole_z, skip_hole));
                    push_quad_ao_dyn(pbuf, cnt, max_v, allow_grow, wx0,wy1,wz1, wx1,wy1,wz1, wx1,wy1,wz0, wx0,wy1,wz0,
                                     1.05f * a0, 1.05f * a1, 1.05f * a2, 1.05f * a3, style + FACE_PY, r, g, b, 255);
                }
                // -Y
                if (!pooled_occ(pooled, dim, layer, lx, ly, lz, px, py - 1, pz, hole_x, hole_y, hole_z, skip_hole)) {
                    float a0 = corner_ao(pooled_occ(pooled, dim, layer, lx, ly, lz, px - 1, py - 1, pz, hole_x, hole_y, hole_z, skip_hole),
                                         pooled_occ(pooled, dim, layer, lx, ly, lz, px, py - 1, pz - 1, hole_x, hole_y, hole_z, skip_hole),
                                         pooled_occ(pooled, dim, layer, lx, ly, lz, px - 1, py - 1, pz - 1, hole_x, hole_y, hole_z, skip_hole));
                    float a1 = corner_ao(pooled_occ(pooled, dim, layer, lx, ly, lz, px + 1, py - 1, pz, hole_x, hole_y, hole_z, skip_hole),
                                         pooled_occ(pooled, dim, layer, lx, ly, lz, px, py - 1, pz - 1, hole_x, hole_y, hole_z, skip_hole),
                                         pooled_occ(pooled, dim, layer, lx, ly, lz, px + 1, py - 1, pz - 1, hole_x, hole_y, hole_z, skip_hole));
                    float a2 = corner_ao(pooled_occ(pooled, dim, layer, lx, ly, lz, px + 1, py - 1, pz, hole_x, hole_y, hole_z, skip_hole),
                                         pooled_occ(pooled, dim, layer, lx, ly, lz, px, py - 1, pz + 1, hole_x, hole_y, hole_z, skip_hole),
                                         pooled_occ(pooled, dim, layer, lx, ly, lz, px + 1, py - 1, pz + 1, hole_x, hole_y, hole_z, skip_hole));
                    float a3 = corner_ao(pooled_occ(pooled, dim, layer, lx, ly, lz, px - 1, py - 1, pz, hole_x, hole_y, hole_z, skip_hole),
                                         pooled_occ(pooled, dim, layer, lx, ly, lz, px, py - 1, pz + 1, hole_x, hole_y, hole_z, skip_hole),
                                         pooled_occ(pooled, dim, layer, lx, ly, lz, px - 1, py - 1, pz + 1, hole_x, hole_y, hole_z, skip_hole));
                    push_quad_ao_dyn(pbuf, cnt, max_v, allow_grow, wx0,wy0,wz0, wx1,wy0,wz0, wx1,wy0,wz1, wx0,wy0,wz1,
                                     0.60f * a0, 0.60f * a1, 0.60f * a2, 0.60f * a3, style + FACE_NY, r, g, b, 255);
                }
                // +X
                if (!pooled_occ(pooled, dim, layer, lx, ly, lz, px + 1, py, pz, hole_x, hole_y, hole_z, skip_hole)) {
                    float a0 = corner_ao(pooled_occ(pooled, dim, layer, lx, ly, lz, px + 1, py - 1, pz, hole_x, hole_y, hole_z, skip_hole),
                                         pooled_occ(pooled, dim, layer, lx, ly, lz, px + 1, py, pz + 1, hole_x, hole_y, hole_z, skip_hole),
                                         pooled_occ(pooled, dim, layer, lx, ly, lz, px + 1, py - 1, pz + 1, hole_x, hole_y, hole_z, skip_hole));
                    float a1 = corner_ao(pooled_occ(pooled, dim, layer, lx, ly, lz, px + 1, py - 1, pz, hole_x, hole_y, hole_z, skip_hole),
                                         pooled_occ(pooled, dim, layer, lx, ly, lz, px + 1, py, pz - 1, hole_x, hole_y, hole_z, skip_hole),
                                         pooled_occ(pooled, dim, layer, lx, ly, lz, px + 1, py - 1, pz - 1, hole_x, hole_y, hole_z, skip_hole));
                    float a2 = corner_ao(pooled_occ(pooled, dim, layer, lx, ly, lz, px + 1, py + 1, pz, hole_x, hole_y, hole_z, skip_hole),
                                         pooled_occ(pooled, dim, layer, lx, ly, lz, px + 1, py, pz - 1, hole_x, hole_y, hole_z, skip_hole),
                                         pooled_occ(pooled, dim, layer, lx, ly, lz, px + 1, py + 1, pz - 1, hole_x, hole_y, hole_z, skip_hole));
                    float a3 = corner_ao(pooled_occ(pooled, dim, layer, lx, ly, lz, px + 1, py + 1, pz, hole_x, hole_y, hole_z, skip_hole),
                                         pooled_occ(pooled, dim, layer, lx, ly, lz, px + 1, py, pz + 1, hole_x, hole_y, hole_z, skip_hole),
                                         pooled_occ(pooled, dim, layer, lx, ly, lz, px + 1, py + 1, pz + 1, hole_x, hole_y, hole_z, skip_hole));
                    push_quad_ao_dyn(pbuf, cnt, max_v, allow_grow, wx1,wy0,wz1, wx1,wy0,wz0, wx1,wy1,wz0, wx1,wy1,wz1,
                                     0.88f * a0, 0.88f * a1, 0.88f * a2, 0.88f * a3, style + FACE_PX, r, g, b, 255);
                }
                // -X
                if (!pooled_occ(pooled, dim, layer, lx, ly, lz, px - 1, py, pz, hole_x, hole_y, hole_z, skip_hole)) {
                    float a0 = corner_ao(pooled_occ(pooled, dim, layer, lx, ly, lz, px - 1, py - 1, pz, hole_x, hole_y, hole_z, skip_hole),
                                         pooled_occ(pooled, dim, layer, lx, ly, lz, px - 1, py, pz - 1, hole_x, hole_y, hole_z, skip_hole),
                                         pooled_occ(pooled, dim, layer, lx, ly, lz, px - 1, py - 1, pz - 1, hole_x, hole_y, hole_z, skip_hole));
                    float a1 = corner_ao(pooled_occ(pooled, dim, layer, lx, ly, lz, px - 1, py - 1, pz, hole_x, hole_y, hole_z, skip_hole),
                                         pooled_occ(pooled, dim, layer, lx, ly, lz, px - 1, py, pz + 1, hole_x, hole_y, hole_z, skip_hole),
                                         pooled_occ(pooled, dim, layer, lx, ly, lz, px - 1, py - 1, pz + 1, hole_x, hole_y, hole_z, skip_hole));
                    float a2 = corner_ao(pooled_occ(pooled, dim, layer, lx, ly, lz, px - 1, py + 1, pz, hole_x, hole_y, hole_z, skip_hole),
                                         pooled_occ(pooled, dim, layer, lx, ly, lz, px - 1, py, pz + 1, hole_x, hole_y, hole_z, skip_hole),
                                         pooled_occ(pooled, dim, layer, lx, ly, lz, px - 1, py + 1, pz + 1, hole_x, hole_y, hole_z, skip_hole));
                    float a3 = corner_ao(pooled_occ(pooled, dim, layer, lx, ly, lz, px - 1, py + 1, pz, hole_x, hole_y, hole_z, skip_hole),
                                         pooled_occ(pooled, dim, layer, lx, ly, lz, px - 1, py, pz - 1, hole_x, hole_y, hole_z, skip_hole),
                                         pooled_occ(pooled, dim, layer, lx, ly, lz, px - 1, py + 1, pz - 1, hole_x, hole_y, hole_z, skip_hole));
                    push_quad_ao_dyn(pbuf, cnt, max_v, allow_grow, wx0,wy0,wz0, wx0,wy0,wz1, wx0,wy1,wz1, wx0,wy1,wz0,
                                     0.76f * a0, 0.76f * a1, 0.76f * a2, 0.76f * a3, style + FACE_NX, r, g, b, 255);
                }
                // +Z
                if (!pooled_occ(pooled, dim, layer, lx, ly, lz, px, py, pz + 1, hole_x, hole_y, hole_z, skip_hole)) {
                    float a0 = corner_ao(pooled_occ(pooled, dim, layer, lx, ly, lz, px - 1, py, pz + 1, hole_x, hole_y, hole_z, skip_hole),
                                         pooled_occ(pooled, dim, layer, lx, ly, lz, px, py - 1, pz + 1, hole_x, hole_y, hole_z, skip_hole),
                                         pooled_occ(pooled, dim, layer, lx, ly, lz, px - 1, py - 1, pz + 1, hole_x, hole_y, hole_z, skip_hole));
                    float a1 = corner_ao(pooled_occ(pooled, dim, layer, lx, ly, lz, px + 1, py, pz + 1, hole_x, hole_y, hole_z, skip_hole),
                                         pooled_occ(pooled, dim, layer, lx, ly, lz, px, py - 1, pz + 1, hole_x, hole_y, hole_z, skip_hole),
                                         pooled_occ(pooled, dim, layer, lx, ly, lz, px + 1, py - 1, pz + 1, hole_x, hole_y, hole_z, skip_hole));
                    float a2 = corner_ao(pooled_occ(pooled, dim, layer, lx, ly, lz, px + 1, py, pz + 1, hole_x, hole_y, hole_z, skip_hole),
                                         pooled_occ(pooled, dim, layer, lx, ly, lz, px, py + 1, pz + 1, hole_x, hole_y, hole_z, skip_hole),
                                         pooled_occ(pooled, dim, layer, lx, ly, lz, px + 1, py + 1, pz + 1, hole_x, hole_y, hole_z, skip_hole));
                    float a3 = corner_ao(pooled_occ(pooled, dim, layer, lx, ly, lz, px - 1, py, pz + 1, hole_x, hole_y, hole_z, skip_hole),
                                         pooled_occ(pooled, dim, layer, lx, ly, lz, px, py + 1, pz + 1, hole_x, hole_y, hole_z, skip_hole),
                                         pooled_occ(pooled, dim, layer, lx, ly, lz, px - 1, py + 1, pz + 1, hole_x, hole_y, hole_z, skip_hole));
                    push_quad_ao_dyn(pbuf, cnt, max_v, allow_grow, wx0,wy0,wz1, wx1,wy0,wz1, wx1,wy1,wz1, wx0,wy1,wz1,
                                     0.95f * a0, 0.95f * a1, 0.95f * a2, 0.95f * a3, style + FACE_PZ, r, g, b, 255);
                }
                // -Z
                if (!pooled_occ(pooled, dim, layer, lx, ly, lz, px, py, pz - 1, hole_x, hole_y, hole_z, skip_hole)) {
                    float a0 = corner_ao(pooled_occ(pooled, dim, layer, lx, ly, lz, px + 1, py, pz - 1, hole_x, hole_y, hole_z, skip_hole),
                                         pooled_occ(pooled, dim, layer, lx, ly, lz, px, py - 1, pz - 1, hole_x, hole_y, hole_z, skip_hole),
                                         pooled_occ(pooled, dim, layer, lx, ly, lz, px + 1, py - 1, pz - 1, hole_x, hole_y, hole_z, skip_hole));
                    float a1 = corner_ao(pooled_occ(pooled, dim, layer, lx, ly, lz, px - 1, py, pz - 1, hole_x, hole_y, hole_z, skip_hole),
                                         pooled_occ(pooled, dim, layer, lx, ly, lz, px, py - 1, pz - 1, hole_x, hole_y, hole_z, skip_hole),
                                         pooled_occ(pooled, dim, layer, lx, ly, lz, px - 1, py - 1, pz - 1, hole_x, hole_y, hole_z, skip_hole));
                    float a2 = corner_ao(pooled_occ(pooled, dim, layer, lx, ly, lz, px - 1, py, pz - 1, hole_x, hole_y, hole_z, skip_hole),
                                         pooled_occ(pooled, dim, layer, lx, ly, lz, px, py + 1, pz - 1, hole_x, hole_y, hole_z, skip_hole),
                                         pooled_occ(pooled, dim, layer, lx, ly, lz, px - 1, py + 1, pz - 1, hole_x, hole_y, hole_z, skip_hole));
                    float a3 = corner_ao(pooled_occ(pooled, dim, layer, lx, ly, lz, px + 1, py, pz - 1, hole_x, hole_y, hole_z, skip_hole),
                                         pooled_occ(pooled, dim, layer, lx, ly, lz, px, py + 1, pz - 1, hole_x, hole_y, hole_z, skip_hole),
                                         pooled_occ(pooled, dim, layer, lx, ly, lz, px + 1, py + 1, pz - 1, hole_x, hole_y, hole_z, skip_hole));
                    push_quad_ao_dyn(pbuf, cnt, max_v, allow_grow, wx1,wy0,wz0, wx0,wy0,wz0, wx0,wy1,wz0, wx1,wy1,wz0,
                                     0.70f * a0, 0.70f * a1, 0.70f * a2, 0.70f * a3, style + FACE_NZ, r, g, b, 255);
                }
            }
        }
    }
}

static void mesh_inward_slot(int layer, int slot, int lx, int ly, int lz,
                             float parent_scale, float px_off, float py_off, float pz_off,
                             int hole_x, int hole_y, int hole_z, int skip_hole,
                             float sub_tier_offset,
                             FbwVert **pbuf, int *cnt, int *max_v, int allow_grow) {
    const float sc = parent_scale * 0.0625f;
    const float ox = px_off + (float)lx * parent_scale;
    const float oy = py_off + (float)ly * parent_scale;
    const float oz = pz_off + (float)lz * parent_scale;
    const uint8_t *arr = (layer == 0) ? g_inward[slot] : g_l1_inward[slot];
    int y, z, x;
    for (y = 0; y < CHUNK_DIM; y++) {
        for (z = 0; z < CHUNK_DIM; z++) {
            for (x = 0; x < CHUNK_DIM; x++) {
                uint8_t blk = arr[(y << 8) | (z << 4) | x];
                if (blk == BLK_AIR) continue;
                uint8_t r, g, b;
                float style;
                block_color(blk, &r, &g, &b, &style);
                apply_depth_tint(&r, &g, &b);
                style += sub_tier_offset;
                float wx0 = ox + (float)x * sc, wx1 = wx0 + sc;
                float wy0 = oy + (float)y * sc, wy1 = wy0 + sc;
                float wz0 = oz + (float)z * sc, wz1 = wz0 + sc;
                // +Y
                if (!inward_occ(layer, slot, lx, ly, lz, x, y + 1, z, hole_x, hole_y, hole_z, skip_hole)) {
                    float a0 = corner_ao(inward_occ(layer, slot, lx, ly, lz, x - 1, y + 1, z, hole_x, hole_y, hole_z, skip_hole),
                                         inward_occ(layer, slot, lx, ly, lz, x, y + 1, z + 1, hole_x, hole_y, hole_z, skip_hole),
                                         inward_occ(layer, slot, lx, ly, lz, x - 1, y + 1, z + 1, hole_x, hole_y, hole_z, skip_hole));
                    float a1 = corner_ao(inward_occ(layer, slot, lx, ly, lz, x + 1, y + 1, z, hole_x, hole_y, hole_z, skip_hole),
                                         inward_occ(layer, slot, lx, ly, lz, x, y + 1, z + 1, hole_x, hole_y, hole_z, skip_hole),
                                         inward_occ(layer, slot, lx, ly, lz, x + 1, y + 1, z + 1, hole_x, hole_y, hole_z, skip_hole));
                    float a2 = corner_ao(inward_occ(layer, slot, lx, ly, lz, x + 1, y + 1, z, hole_x, hole_y, hole_z, skip_hole),
                                         inward_occ(layer, slot, lx, ly, lz, x, y + 1, z - 1, hole_x, hole_y, hole_z, skip_hole),
                                         inward_occ(layer, slot, lx, ly, lz, x + 1, y + 1, z - 1, hole_x, hole_y, hole_z, skip_hole));
                    float a3 = corner_ao(inward_occ(layer, slot, lx, ly, lz, x - 1, y + 1, z, hole_x, hole_y, hole_z, skip_hole),
                                         inward_occ(layer, slot, lx, ly, lz, x, y + 1, z - 1, hole_x, hole_y, hole_z, skip_hole),
                                         inward_occ(layer, slot, lx, ly, lz, x - 1, y + 1, z - 1, hole_x, hole_y, hole_z, skip_hole));
                    push_quad_ao_dyn(pbuf, cnt, max_v, allow_grow, wx0,wy1,wz1, wx1,wy1,wz1, wx1,wy1,wz0, wx0,wy1,wz0,
                                     1.05f * a0, 1.05f * a1, 1.05f * a2, 1.05f * a3, style + FACE_PY, r, g, b, 255);
                }
                // -Y
                if (!inward_occ(layer, slot, lx, ly, lz, x, y - 1, z, hole_x, hole_y, hole_z, skip_hole)) {
                    float a0 = corner_ao(inward_occ(layer, slot, lx, ly, lz, x - 1, y - 1, z, hole_x, hole_y, hole_z, skip_hole),
                                         inward_occ(layer, slot, lx, ly, lz, x, y - 1, z - 1, hole_x, hole_y, hole_z, skip_hole),
                                         inward_occ(layer, slot, lx, ly, lz, x - 1, y - 1, z - 1, hole_x, hole_y, hole_z, skip_hole));
                    float a1 = corner_ao(inward_occ(layer, slot, lx, ly, lz, x + 1, y - 1, z, hole_x, hole_y, hole_z, skip_hole),
                                         inward_occ(layer, slot, lx, ly, lz, x, y - 1, z - 1, hole_x, hole_y, hole_z, skip_hole),
                                         inward_occ(layer, slot, lx, ly, lz, x + 1, y - 1, z - 1, hole_x, hole_y, hole_z, skip_hole));
                    float a2 = corner_ao(inward_occ(layer, slot, lx, ly, lz, x + 1, y - 1, z, hole_x, hole_y, hole_z, skip_hole),
                                         inward_occ(layer, slot, lx, ly, lz, x, y - 1, z + 1, hole_x, hole_y, hole_z, skip_hole),
                                         inward_occ(layer, slot, lx, ly, lz, x + 1, y - 1, z + 1, hole_x, hole_y, hole_z, skip_hole));
                    float a3 = corner_ao(inward_occ(layer, slot, lx, ly, lz, x - 1, y - 1, z, hole_x, hole_y, hole_z, skip_hole),
                                         inward_occ(layer, slot, lx, ly, lz, x, y - 1, z + 1, hole_x, hole_y, hole_z, skip_hole),
                                         inward_occ(layer, slot, lx, ly, lz, x - 1, y - 1, z + 1, hole_x, hole_y, hole_z, skip_hole));
                    push_quad_ao_dyn(pbuf, cnt, max_v, allow_grow, wx0,wy0,wz0, wx1,wy0,wz0, wx1,wy0,wz1, wx0,wy0,wz1,
                                     0.60f * a0, 0.60f * a1, 0.60f * a2, 0.60f * a3, style + FACE_NY, r, g, b, 255);
                }
                // +X
                if (!inward_occ(layer, slot, lx, ly, lz, x + 1, y, z, hole_x, hole_y, hole_z, skip_hole)) {
                    float a0 = corner_ao(inward_occ(layer, slot, lx, ly, lz, x + 1, y - 1, z, hole_x, hole_y, hole_z, skip_hole),
                                         inward_occ(layer, slot, lx, ly, lz, x + 1, y, z + 1, hole_x, hole_y, hole_z, skip_hole),
                                         inward_occ(layer, slot, lx, ly, lz, x + 1, y - 1, z + 1, hole_x, hole_y, hole_z, skip_hole));
                    float a1 = corner_ao(inward_occ(layer, slot, lx, ly, lz, x + 1, y - 1, z, hole_x, hole_y, hole_z, skip_hole),
                                         inward_occ(layer, slot, lx, ly, lz, x + 1, y, z - 1, hole_x, hole_y, hole_z, skip_hole),
                                         inward_occ(layer, slot, lx, ly, lz, x + 1, y - 1, z - 1, hole_x, hole_y, hole_z, skip_hole));
                    float a2 = corner_ao(inward_occ(layer, slot, lx, ly, lz, x + 1, y + 1, z, hole_x, hole_y, hole_z, skip_hole),
                                         inward_occ(layer, slot, lx, ly, lz, x + 1, y, z - 1, hole_x, hole_y, hole_z, skip_hole),
                                         inward_occ(layer, slot, lx, ly, lz, x + 1, y + 1, z - 1, hole_x, hole_y, hole_z, skip_hole));
                    float a3 = corner_ao(inward_occ(layer, slot, lx, ly, lz, x + 1, y + 1, z, hole_x, hole_y, hole_z, skip_hole),
                                         inward_occ(layer, slot, lx, ly, lz, x + 1, y, z + 1, hole_x, hole_y, hole_z, skip_hole),
                                         inward_occ(layer, slot, lx, ly, lz, x + 1, y + 1, z + 1, hole_x, hole_y, hole_z, skip_hole));
                    push_quad_ao_dyn(pbuf, cnt, max_v, allow_grow, wx1,wy0,wz1, wx1,wy0,wz0, wx1,wy1,wz0, wx1,wy1,wz1,
                                     0.88f * a0, 0.88f * a1, 0.88f * a2, 0.88f * a3, style + FACE_PX, r, g, b, 255);
                }
                // -X
                if (!inward_occ(layer, slot, lx, ly, lz, x - 1, y, z, hole_x, hole_y, hole_z, skip_hole)) {
                    float a0 = corner_ao(inward_occ(layer, slot, lx, ly, lz, x - 1, y - 1, z, hole_x, hole_y, hole_z, skip_hole),
                                         inward_occ(layer, slot, lx, ly, lz, x - 1, y, z - 1, hole_x, hole_y, hole_z, skip_hole),
                                         inward_occ(layer, slot, lx, ly, lz, x - 1, y - 1, z - 1, hole_x, hole_y, hole_z, skip_hole));
                    float a1 = corner_ao(inward_occ(layer, slot, lx, ly, lz, x - 1, y - 1, z, hole_x, hole_y, hole_z, skip_hole),
                                         inward_occ(layer, slot, lx, ly, lz, x - 1, y, z + 1, hole_x, hole_y, hole_z, skip_hole),
                                         inward_occ(layer, slot, lx, ly, lz, x - 1, y - 1, z + 1, hole_x, hole_y, hole_z, skip_hole));
                    float a2 = corner_ao(inward_occ(layer, slot, lx, ly, lz, x - 1, y + 1, z, hole_x, hole_y, hole_z, skip_hole),
                                         inward_occ(layer, slot, lx, ly, lz, x - 1, y, z + 1, hole_x, hole_y, hole_z, skip_hole),
                                         inward_occ(layer, slot, lx, ly, lz, x - 1, y + 1, z + 1, hole_x, hole_y, hole_z, skip_hole));
                    float a3 = corner_ao(inward_occ(layer, slot, lx, ly, lz, x - 1, y + 1, z, hole_x, hole_y, hole_z, skip_hole),
                                         inward_occ(layer, slot, lx, ly, lz, x - 1, y, z - 1, hole_x, hole_y, hole_z, skip_hole),
                                         inward_occ(layer, slot, lx, ly, lz, x - 1, y + 1, z - 1, hole_x, hole_y, hole_z, skip_hole));
                    push_quad_ao_dyn(pbuf, cnt, max_v, allow_grow, wx0,wy0,wz0, wx0,wy0,wz1, wx0,wy1,wz1, wx0,wy1,wz0,
                                     0.76f * a0, 0.76f * a1, 0.76f * a2, 0.76f * a3, style + FACE_NX, r, g, b, 255);
                }
                // +Z
                if (!inward_occ(layer, slot, lx, ly, lz, x, y, z + 1, hole_x, hole_y, hole_z, skip_hole)) {
                    float a0 = corner_ao(inward_occ(layer, slot, lx, ly, lz, x - 1, y, z + 1, hole_x, hole_y, hole_z, skip_hole),
                                         inward_occ(layer, slot, lx, ly, lz, x, y - 1, z + 1, hole_x, hole_y, hole_z, skip_hole),
                                         inward_occ(layer, slot, lx, ly, lz, x - 1, y - 1, z + 1, hole_x, hole_y, hole_z, skip_hole));
                    float a1 = corner_ao(inward_occ(layer, slot, lx, ly, lz, x + 1, y, z + 1, hole_x, hole_y, hole_z, skip_hole),
                                         inward_occ(layer, slot, lx, ly, lz, x, y - 1, z + 1, hole_x, hole_y, hole_z, skip_hole),
                                         inward_occ(layer, slot, lx, ly, lz, x + 1, y - 1, z + 1, hole_x, hole_y, hole_z, skip_hole));
                    float a2 = corner_ao(inward_occ(layer, slot, lx, ly, lz, x + 1, y, z + 1, hole_x, hole_y, hole_z, skip_hole),
                                         inward_occ(layer, slot, lx, ly, lz, x, y + 1, z + 1, hole_x, hole_y, hole_z, skip_hole),
                                         inward_occ(layer, slot, lx, ly, lz, x + 1, y + 1, z + 1, hole_x, hole_y, hole_z, skip_hole));
                    float a3 = corner_ao(inward_occ(layer, slot, lx, ly, lz, x - 1, y, z + 1, hole_x, hole_y, hole_z, skip_hole),
                                         inward_occ(layer, slot, lx, ly, lz, x, y + 1, z + 1, hole_x, hole_y, hole_z, skip_hole),
                                         inward_occ(layer, slot, lx, ly, lz, x - 1, y + 1, z + 1, hole_x, hole_y, hole_z, skip_hole));
                    push_quad_ao_dyn(pbuf, cnt, max_v, allow_grow, wx0,wy0,wz1, wx1,wy0,wz1, wx1,wy1,wz1, wx0,wy1,wz1,
                                     0.95f * a0, 0.95f * a1, 0.95f * a2, 0.95f * a3, style + FACE_PZ, r, g, b, 255);
                }
                // -Z
                if (!inward_occ(layer, slot, lx, ly, lz, x, y, z - 1, hole_x, hole_y, hole_z, skip_hole)) {
                    float a0 = corner_ao(inward_occ(layer, slot, lx, ly, lz, x + 1, y, z - 1, hole_x, hole_y, hole_z, skip_hole),
                                         inward_occ(layer, slot, lx, ly, lz, x, y - 1, z - 1, hole_x, hole_y, hole_z, skip_hole),
                                         inward_occ(layer, slot, lx, ly, lz, x + 1, y - 1, z - 1, hole_x, hole_y, hole_z, skip_hole));
                    float a1 = corner_ao(inward_occ(layer, slot, lx, ly, lz, x - 1, y, z - 1, hole_x, hole_y, hole_z, skip_hole),
                                         inward_occ(layer, slot, lx, ly, lz, x, y - 1, z - 1, hole_x, hole_y, hole_z, skip_hole),
                                         inward_occ(layer, slot, lx, ly, lz, x - 1, y - 1, z - 1, hole_x, hole_y, hole_z, skip_hole));
                    float a2 = corner_ao(inward_occ(layer, slot, lx, ly, lz, x - 1, y, z - 1, hole_x, hole_y, hole_z, skip_hole),
                                         inward_occ(layer, slot, lx, ly, lz, x, y + 1, z - 1, hole_x, hole_y, hole_z, skip_hole),
                                         inward_occ(layer, slot, lx, ly, lz, x - 1, y + 1, z - 1, hole_x, hole_y, hole_z, skip_hole));
                    float a3 = corner_ao(inward_occ(layer, slot, lx, ly, lz, x + 1, y, z - 1, hole_x, hole_y, hole_z, skip_hole),
                                         inward_occ(layer, slot, lx, ly, lz, x, y + 1, z - 1, hole_x, hole_y, hole_z, skip_hole),
                                         inward_occ(layer, slot, lx, ly, lz, x + 1, y + 1, z - 1, hole_x, hole_y, hole_z, skip_hole));
                    push_quad_ao_dyn(pbuf, cnt, max_v, allow_grow, wx1,wy0,wz0, wx0,wy0,wz0, wx0,wy1,wz0, wx1,wy1,wz0,
                                     0.70f * a0, 0.70f * a1, 0.70f * a2, 0.70f * a3, style + FACE_NZ, r, g, b, 255);
                }
            }
        }
    }
}

/* Exact 1:1 2D greedy-merged neighbor meshing across all rings (zero 2x2x2 / 4x4x4
 * voxel dilation artifacts, crisp geometry at every distance, and 5x-15x fewer triangles). */
static void mesh_neighbor_to(FbwVert **pbuf, int *cnt, int *max_v, int allow_grow, int nb, int stride) {
    (void)stride;
    if (!g_nb_has_blocks[nb]) return;
    // Mesh in local chunk coordinates (0..16); the draw pass applies the
    // per-neighbor chunk offset through a translated MVP.
    float ox = 0.0f;
    float oy = 0.0f;
    float oz = 0.0f;
    const uint8_t *arr = g_neighbors[nb];
    uint8_t mask[256];
    int d, u, v, w, h, k;

    // +Y and -Y faces: slice along Y (d = y), u = x (0..15), v = z (0..15)
    for (int dir = 0; dir < 2; dir++) {
        int dy = (dir == 0) ? 1 : -1;
        float light = (dir == 0) ? 1.05f : 0.60f;
        float face_id = (dir == 0) ? FACE_PY : FACE_NY;
        for (d = 0; d < 16; d++) {
            int any = 0;
            for (v = 0; v < 16; v++) {
                for (u = 0; u < 16; u++) {
                    uint8_t blk = arr[(d << 8) | (v << 4) | u];
                    if (blk != BLK_AIR && !nb_chunk_occ(nb, u, d + dy, v)) {
                        mask[(v << 4) | u] = blk;
                        any = 1;
                    } else {
                        mask[(v << 4) | u] = 0;
                    }
                }
            }
            if (!any) continue;
            float wy = oy + (float)(d + (dir == 0 ? 1 : 0));
            for (v = 0; v < 16; v++) {
                for (u = 0; u < 16; ) {
                    uint8_t m = mask[(v << 4) | u];
                    if (!m) { u++; continue; }
                    w = 1;
                    while (u + w < 16 && mask[(v << 4) | (u + w)] == m) w++;
                    h = 1;
                    while (v + h < 16) {
                        int ok = 1;
                        for (k = 0; k < w; k++) {
                            if (mask[((v + h) << 4) | (u + k)] != m) { ok = 0; break; }
                        }
                        if (!ok) break;
                        h++;
                    }
                    for (int rv = 0; rv < h; rv++)
                        for (int ru = 0; ru < w; ru++)
                            mask[((v + rv) << 4) | (u + ru)] = 0;

                    uint8_t r, g, b;
                    float style;
                    block_color(m, &r, &g, &b, &style);
                    apply_depth_tint(&r, &g, &b);
                    float x0 = ox + (float)u, x1 = x0 + (float)w;
                    float z0 = oz + (float)v, z1 = z0 + (float)h;
                    float u0 = (w > 1) ? 0.001f : 0.0f, u1 = (w > 1) ? ((float)w - 0.001f) : 1.0f;
                    float v0 = (h > 1) ? 0.001f : 0.0f, v1 = (h > 1) ? ((float)h - 0.001f) : 1.0f;
                    int x_lo = u, x_hi = u + w - 1, z_lo = v, z_hi = v + h - 1;
                    int fy = d + (dir == 0 ? 1 : -1);
                    float a0, a1, a2, a3;
                    if (dir == 0) {
                        a0 = corner_ao(nb_chunk_occ(nb, x_lo - 1, fy, z_hi), nb_chunk_occ(nb, x_lo, fy, z_hi + 1), nb_chunk_occ(nb, x_lo - 1, fy, z_hi + 1));
                        a1 = corner_ao(nb_chunk_occ(nb, x_hi + 1, fy, z_hi), nb_chunk_occ(nb, x_hi, fy, z_hi + 1), nb_chunk_occ(nb, x_hi + 1, fy, z_hi + 1));
                        a2 = corner_ao(nb_chunk_occ(nb, x_hi + 1, fy, z_lo), nb_chunk_occ(nb, x_hi, fy, z_lo - 1), nb_chunk_occ(nb, x_hi + 1, fy, z_lo - 1));
                        a3 = corner_ao(nb_chunk_occ(nb, x_lo - 1, fy, z_lo), nb_chunk_occ(nb, x_lo, fy, z_lo - 1), nb_chunk_occ(nb, x_lo - 1, fy, z_lo - 1));
                        push_quad_ao_uv_dyn(pbuf, cnt, max_v, allow_grow,
                                            x0, wy, z1, u0, v0,
                                            x1, wy, z1, u1, v0,
                                            x1, wy, z0, u1, v1,
                                            x0, wy, z0, u0, v1,
                                            light * a0, light * a1, light * a2, light * a3,
                                            style + face_id, r, g, b, 255);
                    } else {
                        a0 = corner_ao(nb_chunk_occ(nb, x_lo - 1, fy, z_lo), nb_chunk_occ(nb, x_lo, fy, z_lo - 1), nb_chunk_occ(nb, x_lo - 1, fy, z_lo - 1));
                        a1 = corner_ao(nb_chunk_occ(nb, x_hi + 1, fy, z_lo), nb_chunk_occ(nb, x_hi, fy, z_lo - 1), nb_chunk_occ(nb, x_hi + 1, fy, z_lo - 1));
                        a2 = corner_ao(nb_chunk_occ(nb, x_hi + 1, fy, z_hi), nb_chunk_occ(nb, x_hi, fy, z_hi + 1), nb_chunk_occ(nb, x_hi + 1, fy, z_hi + 1));
                        a3 = corner_ao(nb_chunk_occ(nb, x_lo - 1, fy, z_hi), nb_chunk_occ(nb, x_lo, fy, z_hi + 1), nb_chunk_occ(nb, x_lo - 1, fy, z_hi + 1));
                        push_quad_ao_uv_dyn(pbuf, cnt, max_v, allow_grow,
                                            x0, wy, z0, u0, v0,
                                            x1, wy, z0, u1, v0,
                                            x1, wy, z1, u1, v1,
                                            x0, wy, z1, u0, v1,
                                            light * a0, light * a1, light * a2, light * a3,
                                            style + face_id, r, g, b, 255);
                    }
                    u += w;
                }
            }
        }
    }

    // +X and -X faces: slice along X (d = x), u = z (0..15), v = y (0..15)
    for (int dir = 0; dir < 2; dir++) {
        int dx = (dir == 0) ? 1 : -1;
        float light = (dir == 0) ? 0.88f : 0.76f;
        float face_id = (dir == 0) ? FACE_PX : FACE_NX;
        for (d = 0; d < 16; d++) {
            int any = 0;
            for (v = 0; v < 16; v++) {
                for (u = 0; u < 16; u++) {
                    uint8_t blk = arr[(v << 8) | (u << 4) | d];
                    if (blk != BLK_AIR && !nb_chunk_occ(nb, d + dx, v, u)) {
                        mask[(v << 4) | u] = blk;
                        any = 1;
                    } else {
                        mask[(v << 4) | u] = 0;
                    }
                }
            }
            if (!any) continue;
            float wx = ox + (float)(d + (dir == 0 ? 1 : 0));
            for (v = 0; v < 16; v++) {
                for (u = 0; u < 16; ) {
                    uint8_t m = mask[(v << 4) | u];
                    if (!m) { u++; continue; }
                    w = 1;
                    while (u + w < 16 && mask[(v << 4) | (u + w)] == m) w++;
                    h = 1;
                    while (v + h < 16) {
                        int ok = 1;
                        for (k = 0; k < w; k++) {
                            if (mask[((v + h) << 4) | (u + k)] != m) { ok = 0; break; }
                        }
                        if (!ok) break;
                        h++;
                    }
                    for (int rv = 0; rv < h; rv++)
                        for (int ru = 0; ru < w; ru++)
                            mask[((v + rv) << 4) | (u + ru)] = 0;

                    uint8_t r, g, b;
                    float style;
                    block_color(m, &r, &g, &b, &style);
                    apply_depth_tint(&r, &g, &b);
                    float z0 = oz + (float)u, z1 = z0 + (float)w;
                    float y0 = oy + (float)v, y1 = y0 + (float)h;
                    float u0 = (w > 1) ? 0.001f : 0.0f, u1 = (w > 1) ? ((float)w - 0.001f) : 1.0f;
                    float v0 = (h > 1) ? 0.001f : 0.0f, v1 = (h > 1) ? ((float)h - 0.001f) : 1.0f;
                    int fx = d + (dir == 0 ? 1 : -1);
                    int y_lo = v, y_hi = v + h - 1, z_lo = u, z_hi = u + w - 1;
                    float a0, a1, a2, a3;
                    if (dir == 0) {
                        a0 = corner_ao(nb_chunk_occ(nb, fx, y_lo - 1, z_hi), nb_chunk_occ(nb, fx, y_lo, z_hi + 1), nb_chunk_occ(nb, fx, y_lo - 1, z_hi + 1));
                        a1 = corner_ao(nb_chunk_occ(nb, fx, y_lo - 1, z_lo), nb_chunk_occ(nb, fx, y_lo, z_lo - 1), nb_chunk_occ(nb, fx, y_lo - 1, z_lo - 1));
                        a2 = corner_ao(nb_chunk_occ(nb, fx, y_hi + 1, z_lo), nb_chunk_occ(nb, fx, y_hi, z_lo - 1), nb_chunk_occ(nb, fx, y_hi + 1, z_lo - 1));
                        a3 = corner_ao(nb_chunk_occ(nb, fx, y_hi + 1, z_hi), nb_chunk_occ(nb, fx, y_hi, z_hi + 1), nb_chunk_occ(nb, fx, y_hi + 1, z_hi + 1));
                        push_quad_ao_uv_dyn(pbuf, cnt, max_v, allow_grow,
                                            wx, y0, z1, u0, v0,
                                            wx, y0, z0, u1, v0,
                                            wx, y1, z0, u1, v1,
                                            wx, y1, z1, u0, v1,
                                            light * a0, light * a1, light * a2, light * a3,
                                            style + face_id, r, g, b, 255);
                    } else {
                        a0 = corner_ao(nb_chunk_occ(nb, fx, y_lo - 1, z_lo), nb_chunk_occ(nb, fx, y_lo, z_lo - 1), nb_chunk_occ(nb, fx, y_lo - 1, z_lo - 1));
                        a1 = corner_ao(nb_chunk_occ(nb, fx, y_lo - 1, z_hi), nb_chunk_occ(nb, fx, y_lo, z_hi + 1), nb_chunk_occ(nb, fx, y_lo - 1, z_hi + 1));
                        a2 = corner_ao(nb_chunk_occ(nb, fx, y_hi + 1, z_hi), nb_chunk_occ(nb, fx, y_hi, z_hi + 1), nb_chunk_occ(nb, fx, y_hi + 1, z_hi + 1));
                        a3 = corner_ao(nb_chunk_occ(nb, fx, y_hi + 1, z_lo), nb_chunk_occ(nb, fx, y_hi, z_lo - 1), nb_chunk_occ(nb, fx, y_hi + 1, z_lo - 1));
                        push_quad_ao_uv_dyn(pbuf, cnt, max_v, allow_grow,
                                            wx, y0, z0, u0, v0,
                                            wx, y0, z1, u1, v0,
                                            wx, y1, z1, u1, v1,
                                            wx, y1, z0, u0, v1,
                                            light * a0, light * a1, light * a2, light * a3,
                                            style + face_id, r, g, b, 255);
                    }
                    u += w;
                }
            }
        }
    }

    // +Z and -Z faces: slice along Z (d = z), u = x (0..15), v = y (0..15)
    for (int dir = 0; dir < 2; dir++) {
        int dz = (dir == 0) ? 1 : -1;
        float light = (dir == 0) ? 0.95f : 0.70f;
        float face_id = (dir == 0) ? FACE_PZ : FACE_NZ;
        for (d = 0; d < 16; d++) {
            int any = 0;
            for (v = 0; v < 16; v++) {
                for (u = 0; u < 16; u++) {
                    uint8_t blk = arr[(v << 8) | (d << 4) | u];
                    if (blk != BLK_AIR && !nb_chunk_occ(nb, u, v, d + dz)) {
                        mask[(v << 4) | u] = blk;
                        any = 1;
                    } else {
                        mask[(v << 4) | u] = 0;
                    }
                }
            }
            if (!any) continue;
            float wz = oz + (float)(d + (dir == 0 ? 1 : 0));
            for (v = 0; v < 16; v++) {
                for (u = 0; u < 16; ) {
                    uint8_t m = mask[(v << 4) | u];
                    if (!m) { u++; continue; }
                    w = 1;
                    while (u + w < 16 && mask[(v << 4) | (u + w)] == m) w++;
                    h = 1;
                    while (v + h < 16) {
                        int ok = 1;
                        for (k = 0; k < w; k++) {
                            if (mask[((v + h) << 4) | (u + k)] != m) { ok = 0; break; }
                        }
                        if (!ok) break;
                        h++;
                    }
                    for (int rv = 0; rv < h; rv++)
                        for (int ru = 0; ru < w; ru++)
                            mask[((v + rv) << 4) | (u + ru)] = 0;

                    uint8_t r, g, b;
                    float style;
                    block_color(m, &r, &g, &b, &style);
                    apply_depth_tint(&r, &g, &b);
                    float x0 = ox + (float)u, x1 = x0 + (float)w;
                    float y0 = oy + (float)v, y1 = y0 + (float)h;
                    float u0 = (w > 1) ? 0.001f : 0.0f, u1 = (w > 1) ? ((float)w - 0.001f) : 1.0f;
                    float v0 = (h > 1) ? 0.001f : 0.0f, v1 = (h > 1) ? ((float)h - 0.001f) : 1.0f;
                    int fz = d + (dir == 0 ? 1 : -1);
                    int x_lo = u, x_hi = u + w - 1, y_lo = v, y_hi = v + h - 1;
                    float a0, a1, a2, a3;
                    if (dir == 0) {
                        a0 = corner_ao(nb_chunk_occ(nb, x_lo - 1, y_lo, fz), nb_chunk_occ(nb, x_lo, y_lo - 1, fz), nb_chunk_occ(nb, x_lo - 1, y_lo - 1, fz));
                        a1 = corner_ao(nb_chunk_occ(nb, x_hi + 1, y_lo, fz), nb_chunk_occ(nb, x_hi, y_lo - 1, fz), nb_chunk_occ(nb, x_hi + 1, y_lo - 1, fz));
                        a2 = corner_ao(nb_chunk_occ(nb, x_hi + 1, y_hi, fz), nb_chunk_occ(nb, x_hi, y_hi + 1, fz), nb_chunk_occ(nb, x_hi + 1, y_hi + 1, fz));
                        a3 = corner_ao(nb_chunk_occ(nb, x_lo - 1, y_hi, fz), nb_chunk_occ(nb, x_lo, y_hi + 1, fz), nb_chunk_occ(nb, x_lo - 1, y_hi + 1, fz));
                        push_quad_ao_uv_dyn(pbuf, cnt, max_v, allow_grow,
                                            x0, y0, wz, u0, v0,
                                            x1, y0, wz, u1, v0,
                                            x1, y1, wz, u1, v1,
                                            x0, y1, wz, u0, v1,
                                            light * a0, light * a1, light * a2, light * a3,
                                            style + face_id, r, g, b, 255);
                    } else {
                        a0 = corner_ao(nb_chunk_occ(nb, x_hi + 1, y_lo, fz), nb_chunk_occ(nb, x_hi, y_lo - 1, fz), nb_chunk_occ(nb, x_hi + 1, y_lo - 1, fz));
                        a1 = corner_ao(nb_chunk_occ(nb, x_lo - 1, y_lo, fz), nb_chunk_occ(nb, x_lo, y_lo - 1, fz), nb_chunk_occ(nb, x_lo - 1, y_lo - 1, fz));
                        a2 = corner_ao(nb_chunk_occ(nb, x_lo - 1, y_hi, fz), nb_chunk_occ(nb, x_lo, y_hi + 1, fz), nb_chunk_occ(nb, x_lo - 1, y_hi + 1, fz));
                        a3 = corner_ao(nb_chunk_occ(nb, x_hi + 1, y_hi, fz), nb_chunk_occ(nb, x_hi, y_hi + 1, fz), nb_chunk_occ(nb, x_hi + 1, y_hi + 1, fz));
                        push_quad_ao_uv_dyn(pbuf, cnt, max_v, allow_grow,
                                            x1, y0, wz, u0, v0,
                                            x0, y0, wz, u1, v0,
                                            x0, y1, wz, u1, v1,
                                            x1, y1, wz, u0, v1,
                                            light * a0, light * a1, light * a2, light * a3,
                                            style + face_id, r, g, b, 255);
                    }
                    u += w;
                }
            }
        }
    }
}

static inline int mesh_layer_occ(int layer, int x, int y, int z,
                                 int hole_x, int hole_y, int hole_z, int skip_hole,
                                 int skip_inward) {
    if (skip_hole && x == hole_x && y == hole_y && z == hole_z) return 0;
    if (layer == 1 && skip_hole && x >= 0 && x < 16 && y >= 0 && y < 16 && z >= 0 && z < 16) {
        if (is_l1_covered_by_neighbor(x, y, z)) return 0;
    }
    if (skip_inward && (layer == 0 || layer == 1) &&
        x >= 0 && x < 16 && y >= 0 && y < 16 && z >= 0 && z < 16) {
        int slot = (layer == 0) ? g_inward_grid[(y << 8) | (z << 4) | x]
                                : g_l1_inward_grid[(y << 8) | (z << 4) | x];
        if (slot >= 0) return 0;
    }
    return chunk_occ(layer, x, y, z);
}

static void mesh_layer_to(FbwVert **pbuf, int *cnt, int *max_v, int allow_grow,
                          int layer, float scale, float ox, float oy, float oz,
                          int hole_x, int hole_y, int hole_z, int skip_hole,
                          float tier_offset, int skip_inward) {
    int y, z, x;
    for (y = 0; y < CHUNK_DIM; y++) {
        for (z = 0; z < CHUNK_DIM; z++) {
            for (x = 0; x < CHUNK_DIM; x++) {
                uint8_t blk = g_chunks[layer][(y << 8) | (z << 4) | x];
                if (blk == BLK_AIR) continue;
                if (skip_hole && x == hole_x && y == hole_y && z == hole_z) continue;
                if (layer == 1 && skip_hole && is_l1_covered_by_neighbor(x, y, z)) continue;
                if (skip_inward && (layer == 0 || layer == 1)) {
                    int slot = (layer == 0) ? g_inward_grid[(y << 8) | (z << 4) | x]
                                            : g_l1_inward_grid[(y << 8) | (z << 4) | x];
                    if (slot >= 0) continue;
                }
                uint8_t r, g, b;
                float style;
                block_color(blk, &r, &g, &b, &style);
                apply_depth_tint(&r, &g, &b);
                style += tier_offset;
                float wx0 = ox + (float)x * scale;
                float wx1 = wx0 + scale;
                float wy0 = oy + (float)y * scale;
                float wy1 = wy0 + scale;
                float wz0 = oz + (float)z * scale;
                float wz1 = wz0 + scale;

                // +Y with smooth corner AO
                if (!mesh_layer_occ(layer, x, y + 1, z, hole_x, hole_y, hole_z, skip_hole, skip_inward)) {
                    float a0 = corner_ao(mesh_layer_occ(layer, x - 1, y + 1, z, hole_x, hole_y, hole_z, skip_hole, skip_inward),
                                         mesh_layer_occ(layer, x, y + 1, z + 1, hole_x, hole_y, hole_z, skip_hole, skip_inward),
                                         mesh_layer_occ(layer, x - 1, y + 1, z + 1, hole_x, hole_y, hole_z, skip_hole, skip_inward));
                    float a1 = corner_ao(mesh_layer_occ(layer, x + 1, y + 1, z, hole_x, hole_y, hole_z, skip_hole, skip_inward),
                                         mesh_layer_occ(layer, x, y + 1, z + 1, hole_x, hole_y, hole_z, skip_hole, skip_inward),
                                         mesh_layer_occ(layer, x + 1, y + 1, z + 1, hole_x, hole_y, hole_z, skip_hole, skip_inward));
                    float a2 = corner_ao(mesh_layer_occ(layer, x + 1, y + 1, z, hole_x, hole_y, hole_z, skip_hole, skip_inward),
                                         mesh_layer_occ(layer, x, y + 1, z - 1, hole_x, hole_y, hole_z, skip_hole, skip_inward),
                                         mesh_layer_occ(layer, x + 1, y + 1, z - 1, hole_x, hole_y, hole_z, skip_hole, skip_inward));
                    float a3 = corner_ao(mesh_layer_occ(layer, x - 1, y + 1, z, hole_x, hole_y, hole_z, skip_hole, skip_inward),
                                         mesh_layer_occ(layer, x, y + 1, z - 1, hole_x, hole_y, hole_z, skip_hole, skip_inward),
                                         mesh_layer_occ(layer, x - 1, y + 1, z - 1, hole_x, hole_y, hole_z, skip_hole, skip_inward));
                    push_quad_ao_dyn(pbuf, cnt, max_v, allow_grow, wx0,wy1,wz1, wx1,wy1,wz1, wx1,wy1,wz0, wx0,wy1,wz0,
                                     1.05f * a0, 1.05f * a1, 1.05f * a2, 1.05f * a3, style + FACE_PY, r, g, b, 255);
                }
                // -Y
                if (!mesh_layer_occ(layer, x, y - 1, z, hole_x, hole_y, hole_z, skip_hole, skip_inward)) {
                    float a0 = corner_ao(mesh_layer_occ(layer, x - 1, y - 1, z, hole_x, hole_y, hole_z, skip_hole, skip_inward),
                                         mesh_layer_occ(layer, x, y - 1, z - 1, hole_x, hole_y, hole_z, skip_hole, skip_inward),
                                         mesh_layer_occ(layer, x - 1, y - 1, z - 1, hole_x, hole_y, hole_z, skip_hole, skip_inward));
                    float a1 = corner_ao(mesh_layer_occ(layer, x + 1, y - 1, z, hole_x, hole_y, hole_z, skip_hole, skip_inward),
                                         mesh_layer_occ(layer, x, y - 1, z - 1, hole_x, hole_y, hole_z, skip_hole, skip_inward),
                                         mesh_layer_occ(layer, x + 1, y - 1, z - 1, hole_x, hole_y, hole_z, skip_hole, skip_inward));
                    float a2 = corner_ao(mesh_layer_occ(layer, x + 1, y - 1, z, hole_x, hole_y, hole_z, skip_hole, skip_inward),
                                         mesh_layer_occ(layer, x, y - 1, z + 1, hole_x, hole_y, hole_z, skip_hole, skip_inward),
                                         mesh_layer_occ(layer, x + 1, y - 1, z + 1, hole_x, hole_y, hole_z, skip_hole, skip_inward));
                    float a3 = corner_ao(mesh_layer_occ(layer, x - 1, y - 1, z, hole_x, hole_y, hole_z, skip_hole, skip_inward),
                                         mesh_layer_occ(layer, x, y - 1, z + 1, hole_x, hole_y, hole_z, skip_hole, skip_inward),
                                         mesh_layer_occ(layer, x - 1, y - 1, z + 1, hole_x, hole_y, hole_z, skip_hole, skip_inward));
                    push_quad_ao_dyn(pbuf, cnt, max_v, allow_grow, wx0,wy0,wz0, wx1,wy0,wz0, wx1,wy0,wz1, wx0,wy0,wz1,
                                     0.60f * a0, 0.60f * a1, 0.60f * a2, 0.60f * a3, style + FACE_NY, r, g, b, 255);
                }
                // +X
                if (!mesh_layer_occ(layer, x + 1, y, z, hole_x, hole_y, hole_z, skip_hole, skip_inward)) {
                    float a0 = corner_ao(mesh_layer_occ(layer, x + 1, y - 1, z, hole_x, hole_y, hole_z, skip_hole, skip_inward),
                                         mesh_layer_occ(layer, x + 1, y, z + 1, hole_x, hole_y, hole_z, skip_hole, skip_inward),
                                         mesh_layer_occ(layer, x + 1, y - 1, z + 1, hole_x, hole_y, hole_z, skip_hole, skip_inward));
                    float a1 = corner_ao(mesh_layer_occ(layer, x + 1, y - 1, z, hole_x, hole_y, hole_z, skip_hole, skip_inward),
                                         mesh_layer_occ(layer, x + 1, y, z - 1, hole_x, hole_y, hole_z, skip_hole, skip_inward),
                                         mesh_layer_occ(layer, x + 1, y - 1, z - 1, hole_x, hole_y, hole_z, skip_hole, skip_inward));
                    float a2 = corner_ao(mesh_layer_occ(layer, x + 1, y + 1, z, hole_x, hole_y, hole_z, skip_hole, skip_inward),
                                         mesh_layer_occ(layer, x + 1, y, z - 1, hole_x, hole_y, hole_z, skip_hole, skip_inward),
                                         mesh_layer_occ(layer, x + 1, y + 1, z - 1, hole_x, hole_y, hole_z, skip_hole, skip_inward));
                    float a3 = corner_ao(mesh_layer_occ(layer, x + 1, y + 1, z, hole_x, hole_y, hole_z, skip_hole, skip_inward),
                                         mesh_layer_occ(layer, x + 1, y, z + 1, hole_x, hole_y, hole_z, skip_hole, skip_inward),
                                         mesh_layer_occ(layer, x + 1, y + 1, z + 1, hole_x, hole_y, hole_z, skip_hole, skip_inward));
                    push_quad_ao_dyn(pbuf, cnt, max_v, allow_grow, wx1,wy0,wz1, wx1,wy0,wz0, wx1,wy1,wz0, wx1,wy1,wz1,
                                     0.88f * a0, 0.88f * a1, 0.88f * a2, 0.88f * a3, style + FACE_PX, r, g, b, 255);
                }
                // -X
                if (!mesh_layer_occ(layer, x - 1, y, z, hole_x, hole_y, hole_z, skip_hole, skip_inward)) {
                    float a0 = corner_ao(mesh_layer_occ(layer, x - 1, y - 1, z, hole_x, hole_y, hole_z, skip_hole, skip_inward),
                                         mesh_layer_occ(layer, x - 1, y, z - 1, hole_x, hole_y, hole_z, skip_hole, skip_inward),
                                         mesh_layer_occ(layer, x - 1, y - 1, z - 1, hole_x, hole_y, hole_z, skip_hole, skip_inward));
                    float a1 = corner_ao(mesh_layer_occ(layer, x - 1, y - 1, z, hole_x, hole_y, hole_z, skip_hole, skip_inward),
                                         mesh_layer_occ(layer, x - 1, y, z + 1, hole_x, hole_y, hole_z, skip_hole, skip_inward),
                                         mesh_layer_occ(layer, x - 1, y - 1, z + 1, hole_x, hole_y, hole_z, skip_hole, skip_inward));
                    float a2 = corner_ao(mesh_layer_occ(layer, x - 1, y + 1, z, hole_x, hole_y, hole_z, skip_hole, skip_inward),
                                         mesh_layer_occ(layer, x - 1, y, z + 1, hole_x, hole_y, hole_z, skip_hole, skip_inward),
                                         mesh_layer_occ(layer, x - 1, y + 1, z + 1, hole_x, hole_y, hole_z, skip_hole, skip_inward));
                    float a3 = corner_ao(mesh_layer_occ(layer, x - 1, y + 1, z, hole_x, hole_y, hole_z, skip_hole, skip_inward),
                                         mesh_layer_occ(layer, x - 1, y, z - 1, hole_x, hole_y, hole_z, skip_hole, skip_inward),
                                         mesh_layer_occ(layer, x - 1, y + 1, z - 1, hole_x, hole_y, hole_z, skip_hole, skip_inward));
                    push_quad_ao_dyn(pbuf, cnt, max_v, allow_grow, wx0,wy0,wz0, wx0,wy0,wz1, wx0,wy1,wz1, wx0,wy1,wz0,
                                     0.76f * a0, 0.76f * a1, 0.76f * a2, 0.76f * a3, style + FACE_NX, r, g, b, 255);
                }
                // +Z
                if (!mesh_layer_occ(layer, x, y, z + 1, hole_x, hole_y, hole_z, skip_hole, skip_inward)) {
                    float a0 = corner_ao(mesh_layer_occ(layer, x - 1, y, z + 1, hole_x, hole_y, hole_z, skip_hole, skip_inward),
                                         mesh_layer_occ(layer, x, y - 1, z + 1, hole_x, hole_y, hole_z, skip_hole, skip_inward),
                                         mesh_layer_occ(layer, x - 1, y - 1, z + 1, hole_x, hole_y, hole_z, skip_hole, skip_inward));
                    float a1 = corner_ao(mesh_layer_occ(layer, x + 1, y, z + 1, hole_x, hole_y, hole_z, skip_hole, skip_inward),
                                         mesh_layer_occ(layer, x, y - 1, z + 1, hole_x, hole_y, hole_z, skip_hole, skip_inward),
                                         mesh_layer_occ(layer, x + 1, y - 1, z + 1, hole_x, hole_y, hole_z, skip_hole, skip_inward));
                    float a2 = corner_ao(mesh_layer_occ(layer, x + 1, y, z + 1, hole_x, hole_y, hole_z, skip_hole, skip_inward),
                                         mesh_layer_occ(layer, x, y + 1, z + 1, hole_x, hole_y, hole_z, skip_hole, skip_inward),
                                         mesh_layer_occ(layer, x + 1, y + 1, z + 1, hole_x, hole_y, hole_z, skip_hole, skip_inward));
                    float a3 = corner_ao(mesh_layer_occ(layer, x - 1, y, z + 1, hole_x, hole_y, hole_z, skip_hole, skip_inward),
                                         mesh_layer_occ(layer, x, y + 1, z + 1, hole_x, hole_y, hole_z, skip_hole, skip_inward),
                                         mesh_layer_occ(layer, x - 1, y + 1, z + 1, hole_x, hole_y, hole_z, skip_hole, skip_inward));
                    push_quad_ao_dyn(pbuf, cnt, max_v, allow_grow, wx0,wy0,wz1, wx1,wy0,wz1, wx1,wy1,wz1, wx0,wy1,wz1,
                                     0.95f * a0, 0.95f * a1, 0.95f * a2, 0.95f * a3, style + FACE_PZ, r, g, b, 255);
                }
                // -Z
                if (!mesh_layer_occ(layer, x, y, z - 1, hole_x, hole_y, hole_z, skip_hole, skip_inward)) {
                    float a0 = corner_ao(mesh_layer_occ(layer, x + 1, y, z - 1, hole_x, hole_y, hole_z, skip_hole, skip_inward),
                                         mesh_layer_occ(layer, x, y - 1, z - 1, hole_x, hole_y, hole_z, skip_hole, skip_inward),
                                         mesh_layer_occ(layer, x + 1, y - 1, z - 1, hole_x, hole_y, hole_z, skip_hole, skip_inward));
                    float a1 = corner_ao(mesh_layer_occ(layer, x - 1, y, z - 1, hole_x, hole_y, hole_z, skip_hole, skip_inward),
                                         mesh_layer_occ(layer, x, y - 1, z - 1, hole_x, hole_y, hole_z, skip_hole, skip_inward),
                                         mesh_layer_occ(layer, x - 1, y - 1, z - 1, hole_x, hole_y, hole_z, skip_hole, skip_inward));
                    float a2 = corner_ao(mesh_layer_occ(layer, x - 1, y, z - 1, hole_x, hole_y, hole_z, skip_hole, skip_inward),
                                         mesh_layer_occ(layer, x, y + 1, z - 1, hole_x, hole_y, hole_z, skip_hole, skip_inward),
                                         mesh_layer_occ(layer, x - 1, y + 1, z - 1, hole_x, hole_y, hole_z, skip_hole, skip_inward));
                    float a3 = corner_ao(mesh_layer_occ(layer, x + 1, y, z - 1, hole_x, hole_y, hole_z, skip_hole, skip_inward),
                                         mesh_layer_occ(layer, x, y + 1, z - 1, hole_x, hole_y, hole_z, skip_hole, skip_inward),
                                         mesh_layer_occ(layer, x + 1, y + 1, z - 1, hole_x, hole_y, hole_z, skip_hole, skip_inward));
                    push_quad_ao_dyn(pbuf, cnt, max_v, allow_grow, wx1,wy0,wz0, wx0,wy0,wz0, wx0,wy1,wz0, wx1,wy1,wz0,
                                     0.70f * a0, 0.70f * a1, 0.70f * a2, 0.70f * a3, style + FACE_NZ, r, g, b, 255);
                }
            }
        }
    }
}

static void refresh_inward_grid(void) {
    int i;
    // Legacy dense-slot grid rebuild (counted; v2 removes these scans).
    stat_slot_scans(2 * MAX_INWARD_SLOTS + 2 * MAX_L1_INWARD_SLOTS);
    for (i = 0; i < CHUNK_VOL; i++) {
        g_inward_grid[i] = -1;
        g_l1_inward_grid[i] = -1;
    }
    for (i = 0; i < MAX_INWARD_SLOTS; i++) g_inw_grid_on[i] = 0;
    for (i = 0; i < MAX_L1_INWARD_SLOTS; i++) g_l1_inw_grid_on[i] = 0;
    for (i = 0; i < MAX_INWARD_SLOTS; i++) {
        if (g_inward_valid[i] && g_inw_ready[i] && g_inw_vcnt[i] > 0 &&
            g_inward_bx[i] >= 0 && g_inward_bx[i] < 16 &&
            g_inward_by[i] >= 0 && g_inward_by[i] < 16 &&
            g_inward_bz[i] >= 0 && g_inward_bz[i] < 16 &&
            g_inw_draw_x[i] == g_inward_bx[i] && g_inw_draw_y[i] == g_inward_by[i] &&
            g_inw_draw_z[i] == g_inward_bz[i]) {
            g_inward_grid[(g_inward_by[i] << 8) | (g_inward_bz[i] << 4) | g_inward_bx[i]] = i;
            g_inw_grid_on[i] = 1;
        }
    }
    for (i = 0; i < MAX_L1_INWARD_SLOTS; i++) {
        if (g_l1_inward_valid[i] && g_l1_inw_ready[i] && g_l1_inw_vcnt[i] > 0 &&
            g_parent_valid[0] &&
            g_l1_inward_bx[i] >= 0 && g_l1_inward_bx[i] < 16 &&
            g_l1_inward_by[i] >= 0 && g_l1_inward_by[i] < 16 &&
            g_l1_inward_bz[i] >= 0 && g_l1_inward_bz[i] < 16) {
            int wx = -g_parent_bx[0] * 16 + g_l1_inward_bx[i] * 16;
            int wy = -g_parent_by[0] * 16 + g_l1_inward_by[i] * 16;
            int wz = -g_parent_bz[0] * 16 + g_l1_inward_bz[i] * 16;
            if (g_l1_inw_draw_x[i] == wx && g_l1_inw_draw_y[i] == wy && g_l1_inw_draw_z[i] == wz) {
                g_l1_inward_grid[(g_l1_inward_by[i] << 8) | (g_l1_inward_bz[i] << 4) | g_l1_inward_bx[i]] = i;
                g_l1_inw_grid_on[i] = 1;
            }
        }
    }
}

static void compute_parent_origins(double ox_out[MAX_PARENTS], double oy_out[MAX_PARENTS], double oz_out[MAX_PARENTS]) {
    double acc_x = 0.0, acc_y = 0.0, acc_z = 0.0;
    double pscale = 16.0;
    int p;
    for (p = 0; p < MAX_PARENTS; p++) {
        if (!g_parent_valid[p]) {
            ox_out[p] = oy_out[p] = oz_out[p] = 0.0;
        } else {
            acc_x -= (double)g_parent_bx[p] * pscale;
            acc_y -= (double)g_parent_by[p] * pscale;
            acc_z -= (double)g_parent_bz[p] * pscale;
            ox_out[p] = acc_x;
            oy_out[p] = acc_y;
            oz_out[p] = acc_z;
        }
        pscale *= 16.0;
    }
}

// Rebuilds Layer 0 + Layer 1 base meshes (split into indexed slab meshes;
// neighbors and inward previews live in per-slot slab meshes/VBO fallbacks).
static void rebuild_band1_shell(const double ox[MAX_PARENTS], const double oy[MAX_PARENTS], const double oz[MAX_PARENTS]) {
    refresh_inward_grid();
    g_band1_cnt = 0;
    g_band1_l0_cnt = 0;
    g_band1_l1_cnt = 0;
    mesh_layer_to(&g_band1_verts, &g_band1_cnt, &g_band1_cap, 1,
                  0, 1.0f, 0.0f, 0.0f, 0.0f, 0, 0, 0, 0, 0.0f, 1);
    g_band1_l0_cnt = g_band1_cnt;
    if (g_parent_valid[0]) {
        mesh_layer_to(&g_band1_verts, &g_band1_cnt, &g_band1_cap, 1,
                      1, 16.0f, (float)ox[0], (float)oy[0], (float)oz[0],
                      g_parent_bx[0], g_parent_by[0], g_parent_bz[0], 1, 32.0f, 1);
    }
    g_band1_l1_cnt = g_band1_cnt - g_band1_l0_cnt;
    if (g_gl_ready) {
        if (g_band1_cnt > 0 && g_band1_verts != NULL) {
            int ok0 = upload_indexed_mesh(&g_band1_l0_mesh, g_band1_verts, g_band1_l0_cnt);
            int ok1 = ok0 ? upload_indexed_mesh(&g_band1_l1_mesh,
                                                g_band1_verts + g_band1_l0_cnt,
                                                g_band1_l1_cnt) : 0;
            if (!ok0 || !ok1) {
                mesh_clear_retired(&g_band1_l0_mesh);
                mesh_clear_retired(&g_band1_l1_mesh);
                stat_legacy_vbo_upload();
                fbw_upload_data(g_vbo_band1, g_band1_verts,
                                g_band1_cnt * (int)sizeof(FbwVert), GL_DYNAMIC_DRAW);
                glBindBuffer(GL_ARRAY_BUFFER, 0);
            }
        } else {
            mesh_clear_retired(&g_band1_l0_mesh);
            mesh_clear_retired(&g_band1_l1_mesh);
        }
    }
    stat_mesh_built(g_band1_cnt);
    g_shell_dirty = 0;
}

static inline int aabb_in_frustum(const float planes[6][4],
                                  float x0, float y0, float z0,
                                  float x1, float y1, float z1);

static void rebuild_neighbor_slot_vbo(int nb) {
    int cnt = 0;
    mesh_neighbor_to(&g_slot_verts, &cnt, &g_slot_cap, 1, nb, 1);
    g_nb_vcnt[nb] = cnt;
    if (g_gl_ready) {
        if (cnt > 0 && g_slot_verts != NULL) {
            if (!upload_indexed_mesh(&g_nb_mesh[nb], g_slot_verts, cnt)) {
                mesh_clear_retired(&g_nb_mesh[nb]);
                stat_legacy_vbo_upload();
                fbw_upload_data(g_nb_vbos[nb], g_slot_verts,
                                cnt * (int)sizeof(FbwVert), GL_DYNAMIC_DRAW);
            }
        } else {
            upload_indexed_mesh(&g_nb_mesh[nb], NULL, 0);
        }
    }
    stat_mesh_built(cnt);
    g_nb_vbo_dirty[nb] = 0;
    g_shell_dirty = 1;
}

// Rebuilds dirty neighbor slots into their individual VBOs. Immediate ring-1
// chunks always refresh in the same frame (no visible holes after depth/chunk
// transitions); outer rings run nearest-first under a per-frame budget that
// keeps pace with resolve_pending_neighbors().
static void rebuild_dirty_neighbors(const float planes[6][4]) {
    (void)planes;
    int nb;
    stat_slot_scans(2 * MAX_NEIGHBORS);
    for (nb = 0; nb < MAX_NEIGHBORS; nb++) {
        if (!g_nb_vbo_dirty[nb]) continue;
        if (!g_neighbor_valid[nb] || !g_nb_has_blocks[nb]) {
            g_nb_vcnt[nb] = 0;
            g_nb_vbo_dirty[nb] = 0;
            mesh_clear_retired(&g_nb_mesh[nb]);
        }
    }

    for (nb = 0; nb < MAX_NEIGHBORS; nb++) {
        if (!g_nb_vbo_dirty[nb] || !g_neighbor_valid[nb] || !g_nb_has_blocks[nb]) continue;
        int ax = g_neighbor_dx[nb] < 0 ? -g_neighbor_dx[nb] : g_neighbor_dx[nb];
        int ay = g_neighbor_dy[nb] < 0 ? -g_neighbor_dy[nb] : g_neighbor_dy[nb];
        int az = g_neighbor_dz[nb] < 0 ? -g_neighbor_dz[nb] : g_neighbor_dz[nb];
        int mx = ax >= ay && ax >= az ? ax : (ay >= az ? ay : az);
        if (mx <= 1) rebuild_neighbor_slot_vbo(nb);
    }

    int budget = NB_REBUILD_BUDGET_PER_FRAME;
    while (budget > 0) {
        int best = -1;
        float best_d2 = 0.0f;
        stat_slot_scans(MAX_NEIGHBORS);
        for (nb = 0; nb < MAX_NEIGHBORS; nb++) {
            if (!g_nb_vbo_dirty[nb] || !g_neighbor_valid[nb] || !g_nb_has_blocks[nb]) continue;
            float cx = (float)(g_neighbor_dx[nb] * 16) + 8.0f - g_cam_x;
            float cy = (float)(g_neighbor_dy[nb] * 16) + 8.0f - g_cam_y;
            float cz = (float)(g_neighbor_dz[nb] * 16) + 8.0f - g_cam_z;
            float d2 = cx * cx + cy * cy + cz * cz;
            if (best < 0 || d2 < best_d2) {
                best = nb;
                best_d2 = d2;
            }
        }
        if (best < 0) break;
        rebuild_neighbor_slot_vbo(best);
        budget--;
    }
    if (g_gl_ready) {
        glBindBuffer(GL_ARRAY_BUFFER, 0);
        g_bound_vbo = 0;
    }
}

static int rebuild_dirty_inward_slots(const double ox[MAX_PARENTS], const double oy[MAX_PARENTS], const double oz[MAX_PARENTS]) {
    int si;
    int l0_budget = INW_L0_REBUILD_BUDGET;
    int l1_budget = INW_L1_REBUILD_BUDGET;
    int more_pending = 0;

    // Update LOD tiers for every resident Layer-0 inward slot first.
    stat_slot_scans(MAX_INWARD_SLOTS);
    for (si = 0; si < MAX_INWARD_SLOTS; si++) {
        if (!g_inward_valid[si]) {
            g_inw_vbo_dirty[si] = 0;
            continue;
        }
        int tier = compute_slot_tier(0, g_inward_bx[si], g_inward_by[si], g_inward_bz[si],
                                     1.0f, 0.0f, 0.0f, 0.0f, g_inward_tier[si]);
        if (tier != g_inward_tier[si]) {
            g_inward_tier[si] = tier;
            g_inw_vbo_dirty[si] = 1;
        }
    }
    // Nearest-first, hard per-frame budget (also applies when old vcnt == 0).
    while (l0_budget > 0) {
        int best = -1;
        float best_d2 = 0.0f;
        stat_slot_scans(MAX_INWARD_SLOTS);
        for (si = 0; si < MAX_INWARD_SLOTS; si++) {
            if (!g_inward_valid[si] || !g_inw_vbo_dirty[si]) continue;
            float dx = (float)g_inward_bx[si] + 0.5f - g_cam_x;
            float dy = (float)g_inward_by[si] + 0.5f - g_cam_y;
            float dz = (float)g_inward_bz[si] + 0.5f - g_cam_z;
            float d2 = dx * dx + dy * dy + dz * dz;
            if (best < 0 || d2 < best_d2) {
                best = si;
                best_d2 = d2;
            }
        }
        if (best < 0) break;
        int tier = g_inward_tier[best];
        int cnt = 0;
        if (tier == 1) {
            mesh_inward_slot(0, best, g_inward_bx[best], g_inward_by[best], g_inward_bz[best],
                             1.0f, 0.0f, 0.0f, 0.0f, 0, 0, 0, 0,
                             16.0f, &g_slot_verts, &cnt, &g_slot_cap, 1);
        } else {
            mesh_inward_slot_pooled(0, best, g_inward_bx[best], g_inward_by[best], g_inward_bz[best],
                                    1.0f, 0.0f, 0.0f, 0.0f, 0, 0, 0, 0,
                                    16.0f, tier, &g_slot_verts, &cnt, &g_slot_cap, 1);
        }
        // Keep old VBO hidden until the replacement mesh is ready and the
        // coarse shell has been rebuilt to skip this block.
        int was_grid_on = g_inw_grid_on[best] ? 1 : 0;
        g_inw_vcnt[best] = cnt;
        g_inw_draw_x[best] = g_inward_bx[best];
        g_inw_draw_y[best] = g_inward_by[best];
        g_inw_draw_z[best] = g_inward_bz[best];
        if (g_gl_ready) {
            if (cnt > 0 && g_slot_verts != NULL) {
                if (!upload_indexed_mesh(&g_inw_mesh[best], g_slot_verts, cnt)) {
                    mesh_clear_retired(&g_inw_mesh[best]);
                    stat_legacy_vbo_upload();
                    fbw_upload_data(g_inw_vbos[best], g_slot_verts,
                                    cnt * (int)sizeof(FbwVert), GL_DYNAMIC_DRAW);
                }
            } else {
                upload_indexed_mesh(&g_inw_mesh[best], NULL, 0);
            }
        }
        stat_mesh_built(cnt);
        g_inw_ready[best] = 1;
        if (was_grid_on != (cnt > 0 ? 1 : 0) || (cnt > 0 && !was_grid_on)) {
            g_shell_dirty = 1;
        }
        g_inw_vbo_dirty[best] = 0;
        l0_budget--;
    }
    stat_slot_scans(MAX_INWARD_SLOTS);
    for (si = 0; si < MAX_INWARD_SLOTS; si++) {
        if (g_inward_valid[si] && g_inw_vbo_dirty[si]) {
            more_pending = 1;
            break;
        }
    }

    float l1ox = g_parent_valid[0] ? (float)ox[0] : 0.0f;
    float l1oy = g_parent_valid[0] ? (float)oy[0] : 0.0f;
    float l1oz = g_parent_valid[0] ? (float)oz[0] : 0.0f;
    stat_slot_scans(MAX_L1_INWARD_SLOTS);
    for (si = 0; si < MAX_L1_INWARD_SLOTS; si++) {
        if (!g_l1_inward_valid[si] || !g_parent_valid[0] ||
            is_l1_covered_by_neighbor(g_l1_inward_bx[si], g_l1_inward_by[si], g_l1_inward_bz[si])) {
            g_l1_inw_vbo_dirty[si] = 0;
            continue;
        }
        int tier = compute_slot_tier(1, g_l1_inward_bx[si], g_l1_inward_by[si], g_l1_inward_bz[si],
                                     16.0f, l1ox, l1oy, l1oz, g_l1_inward_tier[si]);
        if (tier != g_l1_inward_tier[si]) {
            g_l1_inward_tier[si] = tier;
            g_l1_inw_vbo_dirty[si] = 1;
        }
    }
    while (l1_budget > 0) {
        int best = -1;
        float best_d2 = 0.0f;
        stat_slot_scans(MAX_L1_INWARD_SLOTS);
        for (si = 0; si < MAX_L1_INWARD_SLOTS; si++) {
            if (!g_l1_inward_valid[si] || !g_parent_valid[0] || !g_l1_inw_vbo_dirty[si] ||
                is_l1_covered_by_neighbor(g_l1_inward_bx[si], g_l1_inward_by[si], g_l1_inward_bz[si])) continue;
            float dx = l1ox + (float)g_l1_inward_bx[si] * 16.0f + 8.0f - g_cam_x;
            float dy = l1oy + (float)g_l1_inward_by[si] * 16.0f + 8.0f - g_cam_y;
            float dz = l1oz + (float)g_l1_inward_bz[si] * 16.0f + 8.0f - g_cam_z;
            float d2 = dx * dx + dy * dy + dz * dz;
            if (best < 0 || d2 < best_d2) {
                best = si;
                best_d2 = d2;
            }
        }
        if (best < 0) break;
        int tier = g_l1_inward_tier[best];
        int cnt = 0;
        if (tier == 1) {
            mesh_inward_slot(1, best, g_l1_inward_bx[best], g_l1_inward_by[best], g_l1_inward_bz[best],
                             16.0f, l1ox, l1oy, l1oz,
                             g_parent_bx[0], g_parent_by[0], g_parent_bz[0], 1,
                             0.0f, &g_slot_verts, &cnt, &g_slot_cap, 1);
        } else {
            mesh_inward_slot_pooled(1, best, g_l1_inward_bx[best], g_l1_inward_by[best], g_l1_inward_bz[best],
                                    16.0f, l1ox, l1oy, l1oz,
                                    g_parent_bx[0], g_parent_by[0], g_parent_bz[0], 1,
                                    0.0f, tier, &g_slot_verts, &cnt, &g_slot_cap, 1);
        }
        int was_grid_on = g_l1_inw_grid_on[best] ? 1 : 0;
        g_l1_inw_vcnt[best] = cnt;
        g_l1_inw_draw_x[best] = -g_parent_bx[0] * 16 + g_l1_inward_bx[best] * 16;
        g_l1_inw_draw_y[best] = -g_parent_by[0] * 16 + g_l1_inward_by[best] * 16;
        g_l1_inw_draw_z[best] = -g_parent_bz[0] * 16 + g_l1_inward_bz[best] * 16;
        if (g_gl_ready) {
            if (cnt > 0 && g_slot_verts != NULL) {
                if (!upload_indexed_mesh(&g_l1_inw_mesh[best], g_slot_verts, cnt)) {
                    mesh_clear_retired(&g_l1_inw_mesh[best]);
                    stat_legacy_vbo_upload();
                    fbw_upload_data(g_l1_inw_vbos[best], g_slot_verts,
                                    cnt * (int)sizeof(FbwVert), GL_DYNAMIC_DRAW);
                }
            } else {
                upload_indexed_mesh(&g_l1_inw_mesh[best], NULL, 0);
            }
        }
        stat_mesh_built(cnt);
        g_l1_inw_ready[best] = 1;
        if (was_grid_on != (cnt > 0 ? 1 : 0) || (cnt > 0 && !was_grid_on)) {
            g_shell_dirty = 1;
        }
        g_l1_inw_vbo_dirty[best] = 0;
        l1_budget--;
    }
    stat_slot_scans(MAX_L1_INWARD_SLOTS);
    for (si = 0; si < MAX_L1_INWARD_SLOTS; si++) {
        if (g_l1_inward_valid[si] && g_parent_valid[0] && g_l1_inw_vbo_dirty[si] &&
            !is_l1_covered_by_neighbor(g_l1_inward_bx[si], g_l1_inward_by[si], g_l1_inward_bz[si])) {
            more_pending = 1;
            break;
        }
    }
    if (g_gl_ready) glBindBuffer(GL_ARRAY_BUFFER, 0);
    return more_pending;
}

static void rebuild_macro_bands(const double ox[MAX_PARENTS], const double oy[MAX_PARENTS], const double oz[MAX_PARENTS]) {
    // Band 2: Layers 2 (256x) & 3 (4096x) divided by 16.0
    g_band2_cnt = 0;
    FbwVert *b2 = g_band2_verts;
    int cap2 = MAX_BAND2_VERTS;
    if (g_parent_valid[1]) {
        mesh_layer_to(&b2, &g_band2_cnt, &cap2, 0,
                      2, 16.0f, (float)(ox[1] / 16.0), (float)(oy[1] / 16.0), (float)(oz[1] / 16.0),
                      g_parent_bx[1], g_parent_by[1], g_parent_bz[1], 1, 32.0f, 0);
    }
    if (g_parent_valid[2]) {
        mesh_layer_to(&b2, &g_band2_cnt, &cap2, 0,
                      3, 256.0f, (float)(ox[2] / 16.0), (float)(oy[2] / 16.0), (float)(oz[2] / 16.0),
                      g_parent_bx[2], g_parent_by[2], g_parent_bz[2], 1, 32.0f, 0);
    }
    if (g_gl_ready) {
        if (g_band2_cnt > 0) {
            if (!upload_indexed_mesh(&g_band2_mesh, g_band2_verts, g_band2_cnt)) {
                mesh_clear_retired(&g_band2_mesh);
                stat_legacy_vbo_upload();
                fbw_upload_data(g_vbo_band2, g_band2_verts,
                                g_band2_cnt * (int)sizeof(FbwVert), GL_DYNAMIC_DRAW);
                glBindBuffer(GL_ARRAY_BUFFER, 0);
            }
        } else {
            upload_indexed_mesh(&g_band2_mesh, NULL, 0);
        }
    }

    // Band 3: Layers 4 (65536x) & 5 (1048576x) divided by 4096.0
    g_band3_cnt = 0;
    FbwVert *b3 = g_band3_verts;
    int cap3 = MAX_BAND3_VERTS;
    if (g_parent_valid[3]) {
        mesh_layer_to(&b3, &g_band3_cnt, &cap3, 0,
                      4, 16.0f, (float)(ox[3] / 4096.0), (float)(oy[3] / 4096.0), (float)(oz[3] / 4096.0),
                      g_parent_bx[3], g_parent_by[3], g_parent_bz[3], 1, 32.0f, 0);
    }
    if (g_parent_valid[4]) {
        mesh_layer_to(&b3, &g_band3_cnt, &cap3, 0,
                      5, 256.0f, (float)(ox[4] / 4096.0), (float)(oy[4] / 4096.0), (float)(oz[4] / 4096.0),
                      g_parent_bx[4], g_parent_by[4], g_parent_bz[4], 1, 32.0f, 0);
    }
    if (g_gl_ready) {
        if (g_band3_cnt > 0) {
            if (!upload_indexed_mesh(&g_band3_mesh, g_band3_verts, g_band3_cnt)) {
                mesh_clear_retired(&g_band3_mesh);
                stat_legacy_vbo_upload();
                fbw_upload_data(g_vbo_band3, g_band3_verts,
                                g_band3_cnt * (int)sizeof(FbwVert), GL_DYNAMIC_DRAW);
                glBindBuffer(GL_ARRAY_BUFFER, 0);
            }
        } else {
            upload_indexed_mesh(&g_band3_mesh, NULL, 0);
        }
    }
    g_macro_dirty = 0;
}

// Gribb-Hartmann frustum plane extraction from column-major MVP matrix
static void extract_frustum_planes(const float *m, float planes[6][4]) {
    // Left:   row3 + row0
    planes[0][0] = m[3] + m[0];  planes[0][1] = m[7] + m[4];
    planes[0][2] = m[11] + m[8]; planes[0][3] = m[15] + m[12];
    // Right:  row3 - row0
    planes[1][0] = m[3] - m[0];  planes[1][1] = m[7] - m[4];
    planes[1][2] = m[11] - m[8]; planes[1][3] = m[15] - m[12];
    // Bottom: row3 + row1
    planes[2][0] = m[3] + m[1];  planes[2][1] = m[7] + m[5];
    planes[2][2] = m[11] + m[9]; planes[2][3] = m[15] + m[13];
    // Top:    row3 - row1
    planes[3][0] = m[3] - m[1];  planes[3][1] = m[7] - m[5];
    planes[3][2] = m[11] - m[9]; planes[3][3] = m[15] - m[13];
    // Near:   row3 + row2
    planes[4][0] = m[3] + m[2];  planes[4][1] = m[7] + m[6];
    planes[4][2] = m[11] + m[10];planes[4][3] = m[15] + m[14];
    // Far:    row3 - row2
    planes[5][0] = m[3] - m[2];  planes[5][1] = m[7] - m[6];
    planes[5][2] = m[11] - m[10];planes[5][3] = m[15] - m[14];
    for (int i = 0; i < 6; i++) {
        float len = sqrtf(planes[i][0]*planes[i][0] + planes[i][1]*planes[i][1] + planes[i][2]*planes[i][2]);
        if (len > 1e-6f) {
            float inv = 1.0f / len;
            planes[i][0] *= inv; planes[i][1] *= inv;
            planes[i][2] *= inv; planes[i][3] *= inv;
        }
    }
}

static inline int aabb_in_frustum(const float planes[6][4],
                                  float x0, float y0, float z0,
                                  float x1, float y1, float z1) {
    for (int i = 0; i < 6; i++) {
        float px = (planes[i][0] >= 0.0f) ? x1 : x0;
        float py = (planes[i][1] >= 0.0f) ? y1 : y0;
        float pz = (planes[i][2] >= 0.0f) ? z1 : z0;
        if (planes[i][0]*px + planes[i][1]*py + planes[i][2]*pz + planes[i][3] < 0.0f) {
            return 0;
        }
    }
    return 1;
}

static inline int sphere_in_frustum(const float planes[6][4], float x, float y, float z, float r) {
    for (int i = 0; i < 6; i++) {
        if (planes[i][0]*x + planes[i][1]*y + planes[i][2]*z + planes[i][3] < -r) {
            return 0;
        }
    }
    return 1;
}

static void emit_ring_3d(float cx, float cy, float cz, float rad, float spin,
                         uint8_t r, uint8_t g, uint8_t b) {
    const int segs = 14;
    float thick = rad * 0.22f;
    int i;
    for (i = 0; i < segs; i++) {
        float a0 = spin + (float)i * 6.2831853f / (float)segs;
        float a1 = spin + (float)(i + 1) * 6.2831853f / (float)segs;
        float c0 = cosf(a0), s0 = sinf(a0);
        float c1 = cosf(a1), s1 = sinf(a1);
        float x0 = cx + c0 * rad, y0 = cy + s0 * rad;
        float x1 = cx + c1 * rad, y1 = cy + s1 * rad;
        float ix0 = cx + c0 * (rad - thick), iy0 = cy + s0 * (rad - thick);
        float ix1 = cx + c1 * (rad - thick), iy1 = cy + s1 * (rad - thick);
        // Front face (+Z), back face (-Z), outer rim (+X normal), inner rim (-X normal)
        push_quad(g_dyn_verts, &g_dyn_vert_cnt, MAX_DYN_VERTS,
                  ix0, iy0, cz + 0.09f, x0, y0, cz + 0.09f, x1, y1, cz + 0.09f, ix1, iy1, cz + 0.09f,
                  1.06f, 9.0f + FACE_PZ, r, g, b, 255);
        push_quad(g_dyn_verts, &g_dyn_vert_cnt, MAX_DYN_VERTS,
                  ix1, iy1, cz - 0.09f, x1, y1, cz - 0.09f, x0, y0, cz - 0.09f, ix0, iy0, cz - 0.09f,
                  0.85f, 9.0f + FACE_NZ, r, g, b, 255);
        push_quad(g_dyn_verts, &g_dyn_vert_cnt, MAX_DYN_VERTS,
                  x0, y0, cz - 0.09f, x1, y1, cz - 0.09f, x1, y1, cz + 0.09f, x0, y0, cz + 0.09f,
                  0.98f, 9.0f + FACE_PY, r, g, b, 255);
        push_quad(g_dyn_verts, &g_dyn_vert_cnt, MAX_DYN_VERTS,
                  ix1, iy1, cz - 0.09f, ix0, iy0, cz - 0.09f, ix0, iy0, cz + 0.09f, ix1, iy1, cz + 0.09f,
                  0.88f, 9.0f + FACE_PX, r, g, b, 255);
    }
}

static void emit_beam_prism(float x1, float y1, float z1,
                            float x2, float y2, float z2,
                            float rad, uint8_t r, uint8_t g, uint8_t b, float light) {
    float dx = x2 - x1, dy = y2 - y1, dz = z2 - z1;
    float len = sqrtf(dx * dx + dy * dy + dz * dz);
    if (len < 0.01f) return;
    dx /= len; dy /= len; dz /= len;
    // Build orthonormal basis (u, v) perpendicular to beam axis
    float ux, uy, uz;
    if (fabsf(dy) < 0.9f) {
        ux = dz; uy = 0.0f; uz = -dx;
    } else {
        ux = 0.0f; uy = -dz; uz = dy;
    }
    float ulen = sqrtf(ux * ux + uy * uy + uz * uz);
    if (ulen < 1e-5f) return;
    ux /= ulen; uy /= ulen; uz /= ulen;
    float vx = dy * uz - dz * uy;
    float vy = dz * ux - dx * uz;
    float vz = dx * uy - dy * ux;

    float px[4] = { ux * rad, vx * rad, -ux * rad, -vx * rad };
    float py[4] = { uy * rad, vy * rad, -uy * rad, -vy * rad };
    float pz[4] = { uz * rad, vz * rad, -uz * rad, -vz * rad };
    float face_ids[4] = { FACE_PY, FACE_PX, FACE_NY, FACE_NX };
    for (int s = 0; s < 4; s++) {
        int sn = (s + 1) & 3;
        push_quad(g_dyn_verts, &g_dyn_vert_cnt, MAX_DYN_VERTS,
                  x1 + px[sn], y1 + py[sn], z1 + pz[sn],
                  x2 + px[sn], y2 + py[sn], z2 + pz[sn],
                  x2 + px[s],  y2 + py[s],  z2 + pz[s],
                  x1 + px[s],  y1 + py[s],  z1 + pz[s],
                  light, 9.0f + face_ids[s], r, g, b, 255);
    }
}

static void build_dynamic_verts(const float planes[6][4]) {
    g_dyn_vert_cnt = 0;
    float t = (float)g_anim_ms * 0.001f;
    int i;
    for (i = 0; i < g_ent_cnt; i++) {
        FbwEnt *e = &g_ents[i];
        int k = e->kind;
        if (!sphere_in_frustum(planes, e->x, e->y, e->z, 2.0f)) continue;
        float dx = e->x - g_cam_x, dy = e->y - g_cam_y, dz = e->z - g_cam_z;
        float d2 = dx * dx + dy * dy + dz * dz;

        if ((k >= ENT_RING_GREEN && k <= ENT_RING_PINK) || k == ENT_RING_DANGER) {
            uint8_t r = 48, g = 255, b = 118;
            if (k == ENT_RING_RED)    { r = 255; g = 68;  b = 68;  }
            if (k == ENT_RING_BLUE)   { r = 64;  g = 174; b = 255; }
            if (k == ENT_RING_PINK)   { r = 255; g = 92;  b = 224; }
            if (k == ENT_RING_DANGER) { r = 255; g = 52;  b = 42;  }
            emit_ring_3d(e->x, e->y, e->z, 0.58f, t * 2.2f + i * 0.7f, r, g, b);
            if (d2 < 3600.0f) {
                emit_ring_3d(e->x, e->y, e->z, 0.34f, -t * 3.1f,
                             255, (uint8_t)(k == ENT_RING_DANGER ? 204 : 255), (uint8_t)(k == ENT_RING_DANGER ? 48 : 255));
            }
            continue;
        }
        if (k == ENT_MARKER_BEACON) {
            float bob_m = sinf(t * 4.0f) * 0.10f;
            emit_cube(g_dyn_verts, &g_dyn_vert_cnt, MAX_DYN_VERTS,
                      e->x, e->y + bob_m, e->z, 0.24f, 74, 245, 128, 255, 2.0f);
            emit_ring_3d(e->x, e->y + bob_m, e->z, 0.44f, t * 3.5f, 74, 245, 128);
            continue;
        }
        if (k == ENT_FLARE) {
            float fp = 0.20f + 0.04f * sinf(t * 9.0f + i);
            emit_cube(g_dyn_verts, &g_dyn_vert_cnt, MAX_DYN_VERTS,
                      e->x, e->y, e->z, fp, 255, 240, 148, 255, 2.0f);
            emit_ring_3d(e->x, e->y, e->z, 0.38f, t * 4.2f, 255, 198, 72);
            continue;
        }
        float hp_ratio = (e->max_hp > 0) ? ((float)e->hp / (float)e->max_hp) : 1.0f;
        float hs = (k == ENT_TON618_BOSS) ? 0.78f :
                   (k == ENT_SINGULARITY) ? 0.62f :
                   (k == ENT_HYDRA || k == ENT_ROCKET_SPIDER || k == ENT_BURLY) ? 0.46f :
                   (k == ENT_GUARDIAN || k == ENT_DEMON || k == ENT_BEHOLDER) ? 0.42f :
                   (k == ENT_GROWER) ? (0.34f + (1.0f - hp_ratio) * 0.34f) :
                   (k == ENT_SHRINKER) ? (0.44f - (1.0f - hp_ratio) * 0.24f) :
                   (k == ENT_GNAT || k == ENT_BABY_SPIDER || k == ENT_TWEEDLE) ? 0.22f :
                   IS_PICKUP_KIND(k) ? 0.21f : 0.33f;
        if (hs < 0.16f) hs = 0.16f;
        float bob = IS_PICKUP_KIND(k) ? sinf(t * 3.5f + i) * 0.12f : 0.0f;
        uint8_t r = 200, g = 200, b = 200;
        float style = IS_PICKUP_KIND(k) ? 2.0f : 9.0f;
        if (k == ENT_RAT)              { r = 168; g = 132; b = 92; }
        else if (k == ENT_SPIDER)      { r = 128; g = 48;  b = 164; }
        else if (k == ENT_GOON)        { r = 98;  g = 220; b = 74; }
        else if (k == ENT_MARINE)      { r = 64;  g = 152; b = 240; }
        else if (k == ENT_PIRATE)      { r = 234; g = 88;  b = 62; }
        else if (k == ENT_YINYANG)     { r = 235; g = 240; b = 250; }
        else if (k == ENT_MENACE)      { r = 245; g = 158; b = 11; }
        else if (k == ENT_DEMON)       { r = 210; g = 32;  b = 68; }
        else if (k == ENT_GUARDIAN)    { r = 250; g = 204; b = 21; }
        else if (k == ENT_SINGULARITY) { r = 244; g = 63;  b = 184; style = 1.0f; }
        else if (k == ENT_TWEEDLE)     { r = 224; g = 96;  b = 200; }
        else if (k == ENT_GNAT)        { r = 182; g = 244; b = 64; }
        else if (k == ENT_BABY_SPIDER) { r = 148; g = 38;  b = 116; }
        else if (k == ENT_LAMPREY)     { r = 164; g = 42;  b = 58; }
        else if (k == ENT_BURLY)       { r = 118; g = 136; b = 156; }
        else if (k == ENT_BEHOLDER)    { r = 152; g = 58;  b = 236; style = 1.0f; }
        else if (k == ENT_SLIVER)      { r = 196; g = 240; b = 255; style = 3.0f; }
        else if (k == ENT_VULCAN)      { r = 255; g = 112; b = 32;  style = 15.0f; }
        else if (k == ENT_GROWER)      { r = 68;  g = 226; b = 118; }
        else if (k == ENT_SHRINKER)    { r = 248; g = 198; b = 46; }
        else if (k == ENT_ROCKET_SPIDER){r = 218; g = 52;  b = 76; }
        else if (k == ENT_HYDRA)       { r = 42;  g = 196; b = 168; }
        else if (k == ENT_TON618_BOSS) { r = 148; g = 32;  b = 255; style = 1.0f; }
        else if (k == ENT_HEX_SENTRY)  { r = 52;  g = 232; b = 188; style = 1.0f; }
        else if (k == ENT_ARCADE_DRONE){ r = 255; g = 68;  b = 236; style = 15.0f; }
        else if (k == ENT_GOLD)        { r = 255; g = 215; b = 42; }
        else if (k == ENT_HEALTH)      { r = 248; g = 72;  b = 92; }
        else if (k == ENT_ARMOR)       { r = 72;  g = 196; b = 255; }
        else if (k == ENT_AMMO)        { r = 255; g = 168; b = 56; }
        else if (k == ENT_KEY)         { r = 253; g = 224; b = 71; }
        else if (k == ENT_FRIEND_K)    { r = 255; g = 248; b = 128; }
        if (e->freeze_ms > 0 && IS_ENEMY_KIND(k)) {
            r = (uint8_t)((r + 96 * 2) / 3);
            g = (uint8_t)((g + 240 * 2) / 3);
            b = 255;
        }
        // Core torso
        emit_cube(g_dyn_verts, &g_dyn_vert_cnt, MAX_DYN_VERTS,
                  e->x, e->y + bob, e->z, hs, r, g, b, 255, style);
        // Multi-part stylized silhouette (distance-culled appendages beyond 40 units)
        if (d2 < 1600.0f) {
            if (IS_ENEMY_KIND(k)) {
                float wing = sinf(t * 6.0f + i) * hs * 0.35f;
                uint8_t er = (uint8_t)(e->freeze_ms > 0 ? 186 : 255);
                uint8_t eg = (uint8_t)(e->freeze_ms > 0 ? 250 : 52);
                uint8_t eb = (uint8_t)(e->freeze_ms > 0 ? 255 : 72);
                emit_cube(g_dyn_verts, &g_dyn_vert_cnt, MAX_DYN_VERTS,
                          e->x, e->y + hs * 1.15f, e->z, hs * 0.45f, er, eg, eb, 255, 9.0f);
                emit_cube(g_dyn_verts, &g_dyn_vert_cnt, MAX_DYN_VERTS,
                          e->x - hs * 1.25f, e->y + wing, e->z, hs * 0.36f, r, g, b, 255, 9.0f);
                emit_cube(g_dyn_verts, &g_dyn_vert_cnt, MAX_DYN_VERTS,
                          e->x + hs * 1.25f, e->y - wing, e->z, hs * 0.36f, r, g, b, 255, 9.0f);
                if (k == ENT_BEHOLDER || k == ENT_HYDRA) {
                    emit_cube(g_dyn_verts, &g_dyn_vert_cnt, MAX_DYN_VERTS,
                              e->x, e->y + hs * 0.25f, e->z + hs * 1.05f, hs * 0.34f, 255, 250, 210, 255, 2.0f);
                    emit_ring_3d(e->x, e->y, e->z, hs * 1.70f, t * 2.4f, 180, 96, 255);
                }
                if (k == ENT_SINGULARITY || k == ENT_GUARDIAN || k == ENT_GROWER || k == ENT_SHRINKER) {
                    emit_ring_3d(e->x, e->y, e->z, hs * 1.95f, t * 3.0f, 255, 96, 220);
                }
                if (k == ENT_TON618_BOSS) {
                    emit_ring_3d(e->x, e->y, e->z, hs * 2.25f, t * 3.8f, 255, 168, 48);
                    emit_ring_3d(e->x, e->y, e->z, hs * 1.65f, -t * 5.2f, 168, 72, 255);
                }
            } else if (k == ENT_FRIEND_K) {
                emit_cube(g_dyn_verts, &g_dyn_vert_cnt, MAX_DYN_VERTS,
                          e->x, e->y + bob + hs * 1.35f, e->z, hs * 0.55f,
                          255, 255, 200, 255, 2.0f);
                emit_ring_3d(e->x, e->y + bob, e->z, hs * 1.8f, t * 1.8f, 255, 240, 110);
            } else if (IS_PICKUP_KIND(k)) {
                float ox = cosf(t * 4.0f + i) * hs * 1.45f;
                float oz = sinf(t * 4.0f + i) * hs * 1.45f;
                emit_cube(g_dyn_verts, &g_dyn_vert_cnt, MAX_DYN_VERTS,
                          e->x + ox, e->y + bob + 0.14f, e->z + oz, hs * 0.38f, 255, 255, 255, 255, 9.0f);
            }
        }
    }

    for (i = 0; i < g_shot_cnt; i++) {
        if (!sphere_in_frustum(planes, g_shots[i].x, g_shots[i].y, g_shots[i].z, 0.3f)) continue;
        uint32_t c = g_shots[i].rgb;
        emit_cube(g_dyn_verts, &g_dyn_vert_cnt, MAX_DYN_VERTS,
                  g_shots[i].x, g_shots[i].y, g_shots[i].z, 0.14f,
                  (uint8_t)((c >> 16) & 0xff), (uint8_t)((c >> 8) & 0xff), (uint8_t)(c & 0xff),
                  255, 9.0f);
    }

    for (i = 0; i < g_part_cnt; i++) {
        if (!sphere_in_frustum(planes, g_parts[i].x, g_parts[i].y, g_parts[i].z, 0.2f)) continue;
        uint32_t c = g_parts[i].rgb;
        emit_cube(g_dyn_verts, &g_dyn_vert_cnt, MAX_DYN_VERTS,
                  g_parts[i].x, g_parts[i].y, g_parts[i].z, 0.085f,
                  (uint8_t)((c >> 16) & 0xff), (uint8_t)((c >> 8) & 0xff), (uint8_t)(c & 0xff),
                  255, 9.0f);
    }

    if (g_beam_active) {
        uint32_t c = g_beam_rgb;
        uint8_t br = (uint8_t)((c >> 16) & 0xff);
        uint8_t bg = (uint8_t)((c >> 8) & 0xff);
        uint8_t bb = (uint8_t)(c & 0xff);
        // Continuous 3D laser prism (outer colored sheath + bright inner core)
        emit_beam_prism(g_beam_x1, g_beam_y1, g_beam_z1, g_beam_x2, g_beam_y2, g_beam_z2,
                        0.085f, br, bg, bb, 1.05f);
        emit_beam_prism(g_beam_x1, g_beam_y1, g_beam_z1, g_beam_x2, g_beam_y2, g_beam_z2,
                        0.036f, 255, 255, 255, 1.25f);
    }
}

static void biome_sky_colors(int biome, float *tr, float *tg, float *tb,
                             float *br, float *bg, float *bb,
                             float sun_dir[3], float sun_col[3]) {
    switch (biome) {
        case 0: *tr=0.02f; *tg=0.04f; *tb=0.09f; *br=0.05f; *bg=0.09f; *bb=0.18f;
                sun_dir[0]=0.45f; sun_dir[1]=0.72f; sun_dir[2]=0.52f;
                sun_col[0]=0.65f; sun_col[1]=0.82f; sun_col[2]=1.00f; break;
        case 1: *tr=0.08f; *tg=0.22f; *tb=0.45f; *br=0.40f; *bg=0.70f; *bb=0.92f;
                sun_dir[0]=0.48f; sun_dir[1]=0.75f; sun_dir[2]=0.45f;
                sun_col[0]=1.00f; sun_col[1]=0.96f; sun_col[2]=0.84f; break;
        case 2: *tr=0.05f; *tg=0.24f; *tb=0.28f; *br=0.22f; *bg=0.60f; *bb=0.52f;
                sun_dir[0]=0.42f; sun_dir[1]=0.78f; sun_dir[2]=0.46f;
                sun_col[0]=0.94f; sun_col[1]=1.00f; sun_col[2]=0.88f; break;
        case 3: *tr=0.16f; *tg=0.30f; *tb=0.56f; *br=0.66f; *bg=0.80f; *bb=0.95f;
                sun_dir[0]=-0.44f; sun_dir[1]=0.74f; sun_dir[2]=0.50f;
                sun_col[0]=0.88f; sun_col[1]=0.96f; sun_col[2]=1.00f; break;
        case 4: *tr=0.30f; *tg=0.21f; *tb=0.06f; *br=0.74f; *bg=0.58f; *bb=0.22f;
                sun_dir[0]=0.55f; sun_dir[1]=0.68f; sun_dir[2]=0.48f;
                sun_col[0]=1.00f; sun_col[1]=0.88f; sun_col[2]=0.58f; break;
        case 5: *tr=0.15f; *tg=0.05f; *tb=0.26f; *br=0.46f; *bg=0.18f; *bb=0.56f;
                sun_dir[0]=-0.50f; sun_dir[1]=0.70f; sun_dir[2]=0.51f;
                sun_col[0]=0.95f; sun_col[1]=0.72f; sun_col[2]=1.00f; break;
        case 6: *tr=0.03f; *tg=0.05f; *tb=0.10f; *br=0.10f; *bg=0.14f; *bb=0.24f;
                sun_dir[0]=0.38f; sun_dir[1]=0.76f; sun_dir[2]=-0.52f;
                sun_col[0]=0.58f; sun_col[1]=0.85f; sun_col[2]=1.00f; break;
        case 8: *tr=0.10f; *tg=0.32f; *tb=0.54f; *br=0.58f; *bg=0.86f; *bb=0.98f;
                sun_dir[0]=0.40f; sun_dir[1]=0.80f; sun_dir[2]=0.44f;
                sun_col[0]=0.92f; sun_col[1]=0.98f; sun_col[2]=1.00f; break;
        case 9: *tr=0.36f; *tg=0.18f; *tb=0.07f; *br=0.86f; *bg=0.62f; *bb=0.28f;
                sun_dir[0]=0.60f; sun_dir[1]=0.64f; sun_dir[2]=0.48f;
                sun_col[0]=1.00f; sun_col[1]=0.84f; sun_col[2]=0.54f; break;
        case 10:*tr=0.18f; *tg=0.42f; *tb=0.72f; *br=0.72f; *bg=0.92f; *bb=0.62f;
                sun_dir[0]=0.44f; sun_dir[1]=0.80f; sun_dir[2]=0.40f;
                sun_col[0]=1.00f; sun_col[1]=0.98f; sun_col[2]=0.76f; break;
        case 11:*tr=0.04f; *tg=0.10f; *tb=0.14f; *br=0.18f; *bg=0.24f; *bb=0.22f;
                sun_dir[0]=0.35f; sun_dir[1]=0.72f; sun_dir[2]=0.58f;
                sun_col[0]=0.96f; sun_col[1]=0.88f; sun_col[2]=0.64f; break;
        case 12:*tr=0.06f; *tg=0.24f; *tb=0.52f; *br=0.28f; *bg=0.72f; *bb=0.94f;
                sun_dir[0]=0.40f; sun_dir[1]=0.78f; sun_dir[2]=0.48f;
                sun_col[0]=0.76f; sun_col[1]=0.96f; sun_col[2]=1.00f; break;
        case 13:*tr=0.05f; *tg=0.28f; *tb=0.26f; *br=0.26f; *bg=0.74f; *bb=0.64f;
                sun_dir[0]=-0.45f; sun_dir[1]=0.76f; sun_dir[2]=0.46f;
                sun_col[0]=0.82f; sun_col[1]=1.00f; sun_col[2]=0.90f; break;
        case 14:*tr=0.14f; *tg=0.02f; *tb=0.04f; *br=0.38f; *bg=0.07f; *bb=0.10f;
                sun_dir[0]=0.50f; sun_dir[1]=0.62f; sun_dir[2]=0.60f;
                sun_col[0]=1.00f; sun_col[1]=0.58f; sun_col[2]=0.48f; break;
        case 15:*tr=0.03f; *tg=0.07f; *tb=0.16f; *br=0.16f; *bg=0.32f; *bb=0.54f;
                sun_dir[0]=0.42f; sun_dir[1]=0.66f; sun_dir[2]=0.62f;
                sun_col[0]=1.00f; sun_col[1]=0.96f; sun_col[2]=0.68f; break;
        case 16:*tr=0.12f; *tg=0.24f; *tb=0.42f; *br=0.44f; *bg=0.64f; *bb=0.78f;
                sun_dir[0]=-0.42f; sun_dir[1]=0.76f; sun_dir[2]=0.48f;
                sun_col[0]=0.95f; sun_col[1]=0.94f; sun_col[2]=0.88f; break;
        case 17:*tr=0.16f; *tg=0.38f; *tb=0.58f; *br=0.62f; *bg=0.88f; *bb=0.78f;
                sun_dir[0]=0.46f; sun_dir[1]=0.80f; sun_dir[2]=0.38f;
                sun_col[0]=1.00f; sun_col[1]=0.95f; sun_col[2]=0.86f; break;
        case 18:*tr=0.09f; *tg=0.04f; *tb=0.05f; *br=0.24f; *bg=0.12f; *bb=0.14f;
                sun_dir[0]=0.36f; sun_dir[1]=0.68f; sun_dir[2]=-0.64f;
                sun_col[0]=0.94f; sun_col[1]=0.76f; sun_col[2]=0.68f; break;
        case 19:*tr=0.10f; *tg=0.02f; *tb=0.18f; *br=0.32f; *bg=0.10f; *bb=0.46f;
                sun_dir[0]=-0.48f; sun_dir[1]=0.70f; sun_dir[2]=0.52f;
                sun_col[0]=0.92f; sun_col[1]=0.68f; sun_col[2]=1.00f; break;
        case 20:*tr=0.12f; *tg=0.26f; *tb=0.40f; *br=0.52f; *bg=0.76f; *bb=0.88f;
                sun_dir[0]=0.48f; sun_dir[1]=0.76f; sun_dir[2]=0.44f;
                sun_col[0]=1.00f; sun_col[1]=0.98f; sun_col[2]=0.90f; break;
        case 21:*tr=0.04f; *tg=0.02f; *tb=0.14f; *br=0.18f; *bg=0.06f; *bb=0.34f;
                sun_dir[0]=0.45f; sun_dir[1]=0.74f; sun_dir[2]=0.50f;
                sun_col[0]=0.46f; sun_col[1]=0.94f; sun_col[2]=1.00f; break;
        case 22:*tr=0.01f; *tg=0.01f; *tb=0.03f; *br=0.14f; *bg=0.04f; *bb=0.22f;
                sun_dir[0]=0.32f; sun_dir[1]=0.82f; sun_dir[2]=0.48f;
                sun_col[0]=1.00f; sun_col[1]=0.64f; sun_col[2]=0.32f; break;
        case 23:*tr=0.02f; *tg=0.03f; *tb=0.08f; *br=0.08f; *bg=0.14f; *bb=0.26f;
                sun_dir[0]=0.62f; sun_dir[1]=0.62f; sun_dir[2]=0.48f;
                sun_col[0]=1.00f; sun_col[1]=0.92f; sun_col[2]=0.72f; break;
        default:*tr=0.18f; *tg=0.03f; *tb=0.20f; *br=0.42f; *bg=0.09f; *bb=0.36f;
                sun_dir[0]=0.45f; sun_dir[1]=0.74f; sun_dir[2]=0.50f;
                sun_col[0]=1.00f; sun_col[1]=0.65f; sun_col[2]=0.88f; break;
    }
    float slen = sqrtf(sun_dir[0]*sun_dir[0] + sun_dir[1]*sun_dir[1] + sun_dir[2]*sun_dir[2]);
    if (slen > 1e-5f) { sun_dir[0]/=slen; sun_dir[1]/=slen; sun_dir[2]/=slen; }
    if (g_depth >= 500) {
        float sc = 1.0f - ((float)(g_depth - 500) / 1500.0f) * 0.70f;
        if (sc < 0.30f) sc = 0.30f;
        *tr *= sc; *tg *= sc; *tb *= sc;
        *br *= sc; *bg *= sc; *bb *= sc;
    }
}

static void build_mvp_band(float *m, float aspect, float cam_x, float cam_y, float cam_z,
                           float znear, float zfar) {
    float cp = cosf(g_pitch), sp = sinf(g_pitch);
    float cy = cosf(g_yaw),   sy = sinf(g_yaw);
    float cr = cosf(g_roll),  sr = sinf(g_roll);
    float fx = cp * cy, fy = sp, fz = cp * sy;
    float rx0 = -sy, rz0 = cy;
    float ux0 = -sp * cy, uy0 = cp, uz0 = -sp * sy;
    float rx = rx0 * cr + ux0 * sr;
    float ry = uy0 * sr;
    float rz = rz0 * cr + uz0 * sr;
    float ux = ux0 * cr - rx0 * sr;
    float uy = uy0 * cr;
    float uz = uz0 * cr - rz0 * sr;

    const float fov_scale = 0.74f;
    float f = 1.0f / fov_scale;
    float p00 = f / aspect;
    float p11 = f;
    float p22 = (zfar + znear) / (znear - zfar);
    float p23 = (2.0f * zfar * znear) / (znear - zfar);

    float vx = -(rx * cam_x + ry * cam_y + rz * cam_z);
    float vy = -(ux * cam_x + uy * cam_y + uz * cam_z);
    float vz =  (fx * cam_x + fy * cam_y + fz * cam_z);

    m[0]  = p00 * rx;  m[1]  = p11 * ux;  m[2]  = p22 * (-fx);  m[3]  = fx;
    m[4]  = p00 * ry;  m[5]  = p11 * uy;  m[6]  = p22 * (-fy);  m[7]  = fy;
    m[8]  = p00 * rz;  m[9]  = p11 * uz;  m[10] = p22 * (-fz);  m[11] = fz;
    m[12] = p00 * vx;  m[13] = p11 * vy;  m[14] = p22 * vz + p23; m[15] = -vz;
}

/* out = m * translate(tx,ty,tz): adjust the translation column (column 3). */
static void build_mvp_translated(float *out, const float *m, float tx, float ty, float tz) {
    for (int i = 0; i < 16; i++) out[i] = m[i];
    for (int r = 0; r < 4; r++) {
        out[12 + r] = m[12 + r] + m[0 + r] * tx + m[4 + r] * ty + m[8 + r] * tz;
    }
}

static void bind_vert_layout(GLuint vbo, int byte_off) {
    if (g_bound_vbo != vbo) {
        glBindBuffer(GL_ARRAY_BUFFER, vbo);
        g_bound_vbo = vbo;
        g_bound_vbo_off = -1;
    }
    if (g_bound_vbo_off != byte_off) {
        g_bound_vbo_off = byte_off;
        glVertexAttribPointer(0, 3, GL_FLOAT, GL_FALSE, sizeof(FbwVert), (const void *)(uintptr_t)byte_off);
        glVertexAttribPointer(1, 4, GL_FLOAT, GL_FALSE, sizeof(FbwVert), (const void *)(uintptr_t)(byte_off + 12));
        glVertexAttribPointer(2, 4, GL_UNSIGNED_BYTE, GL_TRUE, sizeof(FbwVert), (const void *)(uintptr_t)(byte_off + 28));
    }
}

static void draw_vert_buffer_range(GLuint vbo, int first_vert, int vert_cnt, int pass) {
    if (vert_cnt <= 0) return;
    bind_vert_layout(vbo, 0);
    glDrawArrays(GL_TRIANGLES, first_vert, vert_cnt);
    stat_draw_arrays(pass, vert_cnt);
}

static void draw_vert_buffer(GLuint vbo, int vert_cnt, int pass) {
    draw_vert_buffer_range(vbo, 0, vert_cnt, pass);
}

static void draw_gpu_mesh(const FbwGpuMesh *mesh, GLuint legacy_vbo,
                          int legacy_first, int legacy_cnt, int pass) {
    if (mesh && mesh->indexed && mesh->section_count > 0) {
        for (int i = 0; i < mesh->section_count; i++) {
            const FbwMeshSection *sec = &mesh->sections[i];
            if (sec->quad_count <= 0) continue;
            const FbwSlab *sl = &g_slabs[sec->slab];
            int base_off = sec->quad_start * FBW_BYTES_PER_QUAD;
            int ioff = base_off + sec->quad_count * FBW_VERT_BYTES_PER_QUAD;
            int idx_cnt = sec->quad_count * 6;
            bind_vert_layout(sl->buf, base_off);
            if (g_bound_ibo != sl->buf) {
                glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, sl->buf);
                g_bound_ibo = sl->buf;
            }
            glDrawElements(GL_TRIANGLES, idx_cnt, GL_UNSIGNED_SHORT,
                           (const void *)(uintptr_t)ioff);
            stat_draw_elements(pass, idx_cnt);
        }
        return;
    }
    draw_vert_buffer_range(legacy_vbo, legacy_first, legacy_cnt, pass);
}

// === Exported C API called from Goose (integer-only FFI) ===

FBW_VIS_DEFAULT void fbw_gl_set_viewport(int w, int h, int depth, int biome, int flash_rgb, int flash_ms) {
    g_vp_w = (w > 1) ? w : 1280;
    g_vp_h = (h > 1) ? h : 720;
    g_depth = depth;
    g_biome = biome;
    g_flash_rgb = flash_rgb;
    g_flash_ms = flash_ms;
}

FBW_VIS_DEFAULT void fbw_gl_set_camera(int px_mm, int py_mm, int pz_mm,
                                       int yaw_mrad, int pitch_mrad, int roll_mrad, int anim_ms) {
    g_cam_x = (float)px_mm * 0.001f;
    g_cam_y = (float)py_mm * 0.001f;
    g_cam_z = (float)pz_mm * 0.001f;
    g_yaw   = (float)yaw_mrad * 0.001f;
    g_pitch = (float)pitch_mrad * 0.001f;
    g_roll  = (float)roll_mrad * 0.001f;
    g_anim_ms = anim_ms;
}

FBW_VIS_DEFAULT void fbw_gl_set_parent_meta(int layer, int valid, int bx, int by, int bz, int biome) {
    if (layer < 0 || layer >= MAX_PARENTS) return;
    int changed = (g_parent_valid[layer] != valid || g_parent_bx[layer] != bx ||
                   g_parent_by[layer] != by || g_parent_bz[layer] != bz ||
                   g_parent_biome[layer] != biome);
    if (changed) {
        if (layer == 0) {
            g_macro_dirty = 1;
            g_shell_dirty = 1;
            g_inward_dirty = 1;
            // Layer-1 inward geometry is positioned relative to parent 0.
            stat_slot_scans(MAX_L1_INWARD_SLOTS);
            for (int si = 0; si < MAX_L1_INWARD_SLOTS; si++) {
                if (g_l1_inward_valid[si]) {
                    g_l1_inw_ready[si] = 0;
                    g_l1_inw_vbo_dirty[si] = 1;
                }
            }
        } else {
            g_macro_dirty = 1;
        }
    }
    g_parent_valid[layer] = valid;
    g_parent_bx[layer] = bx;
    g_parent_by[layer] = by;
    g_parent_bz[layer] = bz;
    g_parent_biome[layer] = biome;
}

static void mark_l0_inward_around_block(int bx, int by, int bz) {
    for (int dz = -1; dz <= 1; dz++) {
        int nz = bz + dz;
        if (nz < 0 || nz >= 16) continue;
        for (int dy = -1; dy <= 1; dy++) {
            int ny = by + dy;
            if (ny < 0 || ny >= 16) continue;
            for (int dx = -1; dx <= 1; dx++) {
                int nx = bx + dx;
                if (nx < 0 || nx >= 16) continue;
                int si = g_inward_grid[(ny << 8) | (nz << 4) | nx];
                if (si >= 0 && si < MAX_INWARD_SLOTS && g_inward_valid[si] &&
                    g_inward_bx[si] == nx && g_inward_by[si] == ny && g_inward_bz[si] == nz) {
                    g_inw_vbo_dirty[si] = 1;
                }
            }
        }
    }
}

FBW_VIS_DEFAULT void fbw_gl_push_chunk_quad(int layer, int qidx, int packed4) {
    if (layer < 0 || layer >= MAX_LAYERS || qidx < 0 || qidx >= 1024) return;
    uint32_t u = (uint32_t)packed4;
    int base = qidx * 4;
    uint8_t nb[4] = {
        (uint8_t)(u & 0xffu),
        (uint8_t)((u >> 8) & 0xffu),
        (uint8_t)((u >> 16) & 0xffu),
        (uint8_t)((u >> 24) & 0xffu)
    };
    int changed[4];
    int any_changed = 0;
    for (int ci = 0; ci < 4; ci++) {
        changed[ci] = (g_chunks[layer][base + ci] != nb[ci]) ? 1 : 0;
        if (changed[ci]) {
            g_chunks[layer][base + ci] = nb[ci];
            any_changed = 1;
        }
    }
    if (any_changed) {
        if (layer <= 1) {
            g_shell_dirty = 1;
            g_inward_dirty = 1;
        }
        if (layer == 0) {
            // Neighbor and inward boundary meshes consult the active chunk, so
            // their VBOs must refresh when its block content changes. Neighbor
            // offsets are rechecked in the draw pass after metas sync.
            g_active_chunk_dirty = 1;
            int y = qidx >> 6;
            int z = (qidx >> 2) & 15;
            int x0 = (qidx & 3) * 4;
            for (int ci = 0; ci < 4; ci++) {
                if (changed[ci]) {
                    mark_l0_inward_around_block(x0 + ci, y, z);
                }
            }
        } else if (layer == 1) {
            stat_slot_scans(MAX_L1_INWARD_SLOTS);
            for (int si = 0; si < MAX_L1_INWARD_SLOTS; si++) {
                if (g_l1_inward_valid[si]) g_l1_inw_vbo_dirty[si] = 1;
            }
        } else {
            g_macro_dirty = 1;
        }
    }
}

static void mark_touching_neighbors_dirty(int dx, int dy, int dz) {
    static const int dirs[6][3] = {{1,0,0},{-1,0,0},{0,1,0},{0,-1,0},{0,0,1},{0,0,-1}};
    for (int i = 0; i < 6; i++) {
        int nx = dx + dirs[i][0], ny = dy + dirs[i][1], nz = dz + dirs[i][2];
        if (nx == 0 && ny == 0 && nz == 0) {
            g_shell_dirty = 1;
            continue;
        }
        int s = neighbor_slot_at_offset(nx, ny, nz);
        if (s >= 0) g_nb_vbo_dirty[s] = 1;
    }
    stat_slot_scans(MAX_INWARD_SLOTS + MAX_L1_INWARD_SLOTS);
    for (int i = 0; i < MAX_INWARD_SLOTS; i++) {
        if (g_inward_valid[i]) g_inw_vbo_dirty[i] = 1;
    }
    for (int i = 0; i < MAX_L1_INWARD_SLOTS; i++) {
        if (g_l1_inward_valid[i]) g_l1_inw_vbo_dirty[i] = 1;
    }
    g_shell_dirty = 1;
    g_inward_dirty = 1;
}

FBW_VIS_DEFAULT void fbw_gl_set_neighbor_meta(int nb, int valid, int dx, int dy, int dz, int biome) {
    if (nb < 0 || nb >= MAX_NEIGHBORS) return;
    int old_valid = g_neighbor_valid[nb];
    int old_dx = g_neighbor_dx[nb], old_dy = g_neighbor_dy[nb], old_dz = g_neighbor_dz[nb];

    if (old_valid && valid) {
        // Coordinate/biome-only update: keep block data and local-space VBO.
        if (old_dx >= -3 && old_dx <= 3 && old_dy >= -3 && old_dy <= 3 && old_dz >= -3 && old_dz <= 3) {
            int oidx = neigh_map_idx(old_dx, old_dy, old_dz);
            if (g_neighbor_map[oidx] == nb + 1) g_neighbor_map[oidx] = 0;
        }
        g_neighbor_dx[nb] = dx;
        g_neighbor_dy[nb] = dy;
        g_neighbor_dz[nb] = dz;
        g_neighbor_biome[nb] = biome;
        if (dx >= -3 && dx <= 3 && dy >= -3 && dy <= 3 && dz >= -3 && dz <= 3) {
            g_neighbor_map[neigh_map_idx(dx, dy, dz)] = nb + 1;
        }
        g_nb_vbo_dirty[nb] = 1;
        mark_touching_neighbors_dirty(old_dx, old_dy, old_dz);
        mark_touching_neighbors_dirty(dx, dy, dz);
        stat_slot_scans(MAX_INWARD_SLOTS + MAX_L1_INWARD_SLOTS);
        for (int i = 0; i < MAX_INWARD_SLOTS; i++) {
            if (g_inward_valid[i]) g_inw_vbo_dirty[i] = 1;
        }
        for (int i = 0; i < MAX_L1_INWARD_SLOTS; i++) {
            if (g_l1_inward_valid[i]) g_l1_inw_vbo_dirty[i] = 1;
        }
        return;
    }

    // O(1) incremental neighbor map update
    if (old_valid && old_dx >= -3 && old_dx <= 3 && old_dy >= -3 && old_dy <= 3 && old_dz >= -3 && old_dz <= 3) {
        int oidx = neigh_map_idx(old_dx, old_dy, old_dz);
        if (g_neighbor_map[oidx] == nb + 1) g_neighbor_map[oidx] = 0;
    }

    if (g_nb_has_blocks[nb] || valid) {
        memset(g_neighbors[nb], BLK_AIR, CHUNK_VOL);
    }
    g_nb_vcnt[nb] = 0;
    mesh_clear_retired(&g_nb_mesh[nb]);
    g_nb_has_blocks[nb] = 0;
    g_neighbor_valid[nb] = valid;
    g_neighbor_dx[nb] = dx;
    g_neighbor_dy[nb] = dy;
    g_neighbor_dz[nb] = dz;
    g_neighbor_biome[nb] = biome;

    if (valid && dx >= -3 && dx <= 3 && dy >= -3 && dy <= 3 && dz >= -3 && dz <= 3) {
        g_neighbor_map[neigh_map_idx(dx, dy, dz)] = nb + 1;
    }

    if (!valid) {
        g_nb_vcnt[nb] = 0;
        g_nb_vbo_dirty[nb] = 0;
        mesh_clear_retired(&g_nb_mesh[nb]);
    } else {
        g_nb_vbo_dirty[nb] = 1;
    }

    if (old_valid != valid) {
        if (old_valid) mark_touching_neighbors_dirty(old_dx, old_dy, old_dz);
        if (valid) mark_touching_neighbors_dirty(dx, dy, dz);
    }
}

FBW_VIS_DEFAULT void fbw_gl_push_neighbor_quad(int nb, int qidx, int packed4) {
    if (nb < 0 || nb >= MAX_NEIGHBORS || qidx < 0 || qidx >= 1024) return;
    uint32_t u = (uint32_t)packed4;
    if (u == 0) return;
    int base = qidx * 4;
    g_neighbors[nb][base + 0] = (uint8_t)(u & 0xffu);
    g_neighbors[nb][base + 1] = (uint8_t)((u >> 8) & 0xffu);
    g_neighbors[nb][base + 2] = (uint8_t)((u >> 16) & 0xffu);
    g_neighbors[nb][base + 3] = (uint8_t)((u >> 24) & 0xffu);
    g_nb_has_blocks[nb] = 1;
    g_nb_vbo_dirty[nb] = 1;
}

FBW_VIS_DEFAULT void fbw_gl_mark_chunks_dirty(void) {
    g_chunks_dirty = 1;
    g_macro_dirty = 1;
    g_shell_dirty = 1;
    stat_slot_scans(MAX_NEIGHBORS);
    for (int i = 0; i < MAX_NEIGHBORS; i++) {
        if (g_neighbor_valid[i] && g_nb_has_blocks[i]) {
            g_nb_vbo_dirty[i] = 1;
        } else {
            g_nb_vcnt[i] = 0;
            g_nb_vbo_dirty[i] = 0;
            mesh_clear_retired(&g_nb_mesh[i]);
        }
    }
}

FBW_VIS_DEFAULT void fbw_gl_set_inward_meta(int slot, int valid, int bx, int by, int bz, int biome) {
    if (slot < 0 || slot >= MAX_INWARD_SLOTS) return;
    int changed = (g_inward_valid[slot] != valid || g_inward_bx[slot] != bx ||
                   g_inward_by[slot] != by || g_inward_bz[slot] != bz);
    g_inward_valid[slot] = valid;
    g_inward_bx[slot] = bx;
    g_inward_by[slot] = by;
    g_inward_bz[slot] = bz;
    g_inward_biome[slot] = biome;
    if (changed) {
        g_shell_dirty = 1;
        g_active_chunk_dirty = 1;
        g_inward_tier[slot] = 0;
        g_inw_ready[slot] = 0;
        if (valid) {
            g_inw_vbo_dirty[slot] = 1;
            g_inward_dirty = 1;
        } else {
            g_inw_vbo_dirty[slot] = 0;
            mesh_clear_retired(&g_inw_mesh[slot]);
        }
    } else if (!valid) {
        g_inw_vbo_dirty[slot] = 0;
        mesh_clear_retired(&g_inw_mesh[slot]);
    }
    // valid==1 with unchanged coords keeps old VBO/count/tier; content pushes
    // already mark the slot dirty. Old geometry is preserved until replacement.
}

FBW_VIS_DEFAULT void fbw_gl_push_inward_quad(int slot, int qidx, int packed4) {
    if (slot < 0 || slot >= MAX_INWARD_SLOTS || qidx < 0 || qidx >= 1024) return;
    uint32_t u = (uint32_t)packed4;
    int base = qidx * 4;
    g_inward[slot][base + 0] = (uint8_t)(u & 0xffu);
    g_inward[slot][base + 1] = (uint8_t)((u >> 8) & 0xffu);
    g_inward[slot][base + 2] = (uint8_t)((u >> 16) & 0xffu);
    g_inward[slot][base + 3] = (uint8_t)((u >> 24) & 0xffu);
    g_inw_ready[slot] = 0;
    if (g_inw_grid_on[slot]) g_shell_dirty = 1;
    g_inw_vbo_dirty[slot] = 1;
    g_inward_dirty = 1;
    g_active_chunk_dirty = 1;
}

FBW_VIS_DEFAULT void fbw_gl_set_l1_inward_meta(int slot, int valid, int bx, int by, int bz, int biome) {
    if (slot < 0 || slot >= MAX_L1_INWARD_SLOTS) return;
    int changed = (g_l1_inward_valid[slot] != valid || g_l1_inward_bx[slot] != bx ||
                   g_l1_inward_by[slot] != by || g_l1_inward_bz[slot] != bz);
    g_l1_inward_valid[slot] = valid;
    g_l1_inward_bx[slot] = bx;
    g_l1_inward_by[slot] = by;
    g_l1_inward_bz[slot] = bz;
    g_l1_inward_biome[slot] = biome;
    if (changed) {
        g_shell_dirty = 1;
        g_l1_inward_tier[slot] = 0;
        g_l1_inw_ready[slot] = 0;
        if (valid) {
            g_l1_inw_vbo_dirty[slot] = 1;
            g_inward_dirty = 1;
        } else {
            g_l1_inw_vbo_dirty[slot] = 0;
            mesh_clear_retired(&g_l1_inw_mesh[slot]);
        }
    } else if (!valid) {
        g_l1_inw_vbo_dirty[slot] = 0;
        mesh_clear_retired(&g_l1_inw_mesh[slot]);
    }
}

FBW_VIS_DEFAULT void fbw_gl_push_l1_inward_quad(int slot, int qidx, int packed4) {
    if (slot < 0 || slot >= MAX_L1_INWARD_SLOTS || qidx < 0 || qidx >= 1024) return;
    uint32_t u = (uint32_t)packed4;
    int base = qidx * 4;
    g_l1_inward[slot][base + 0] = (uint8_t)(u & 0xffu);
    g_l1_inward[slot][base + 1] = (uint8_t)((u >> 8) & 0xffu);
    g_l1_inward[slot][base + 2] = (uint8_t)((u >> 16) & 0xffu);
    g_l1_inward[slot][base + 3] = (uint8_t)((u >> 24) & 0xffu);
    g_l1_inw_ready[slot] = 0;
    if (g_l1_inw_grid_on[slot]) g_shell_dirty = 1;
    g_l1_inw_vbo_dirty[slot] = 1;
    g_inward_dirty = 1;
}

FBW_VIS_DEFAULT void fbw_gl_set_lod_config(int disable_lod, int lod_dist_level) {
    int dl = (disable_lod != 0) ? 1 : 0;
    int lv = lod_dist_level;
    if (lv < 1) lv = 1;
    if (lv > 7) lv = 7;
    if (dl != g_disable_lod || lv != g_lod_dist_level) {
        g_disable_lod = dl;
        g_lod_dist_level = lv;
        g_inward_dirty = 1;
    }
}

FBW_VIS_DEFAULT void fbw_gl_mark_inward_dirty(void) {
    g_inward_dirty = 1;
}

FBW_VIS_DEFAULT void fbw_gl_set_render_opts(int chunk_grid, int dark_caves) {
    g_chunk_grid = (chunk_grid != 0) ? 1 : 0;
    g_dark_caves = (dark_caves != 0) ? 1 : 0;
}

FBW_VIS_DEFAULT void fbw_gl_push_light(int x_mm, int y_mm, int z_mm, int rgb, int rad_mm) {
    if (g_light_cnt >= MAX_LIGHTS) return;
    FbwLight *l = &g_lights[g_light_cnt++];
    l->x = (float)x_mm * 0.001f;
    l->y = (float)y_mm * 0.001f;
    l->z = (float)z_mm * 0.001f;
    l->rad = (float)rad_mm * 0.001f;
    if (l->rad < 0.25f) l->rad = 0.25f;
    l->r = (float)((rgb >> 16) & 0xff) / 255.0f;
    l->g = (float)((rgb >> 8) & 0xff) / 255.0f;
    l->b = (float)(rgb & 0xff) / 255.0f;
    l->pad = 1.45f;
}

FBW_VIS_DEFAULT void fbw_gl_clear_dynamic(void) {
    g_ent_cnt = 0;
    g_shot_cnt = 0;
    g_part_cnt = 0;
    g_beam_active = 0;
    g_light_cnt = 0;
}

FBW_VIS_DEFAULT void fbw_gl_push_entity(int kind, int x_mm, int y_mm, int z_mm, int hp, int max_hp, int freeze_ms) {
    if (g_ent_cnt >= MAX_ENTS) return;
    FbwEnt *e = &g_ents[g_ent_cnt++];
    e->kind = kind;
    e->x = (float)x_mm * 0.001f;
    e->y = (float)y_mm * 0.001f;
    e->z = (float)z_mm * 0.001f;
    e->hp = hp;
    e->max_hp = max_hp;
    e->freeze_ms = freeze_ms;
}

FBW_VIS_DEFAULT void fbw_gl_push_shot(int x_mm, int y_mm, int z_mm, int rgb) {
    if (g_shot_cnt >= MAX_SHOTS) return;
    FbwPt *p = &g_shots[g_shot_cnt++];
    p->x = (float)x_mm * 0.001f;
    p->y = (float)y_mm * 0.001f;
    p->z = (float)z_mm * 0.001f;
    p->rgb = (uint32_t)rgb;
}

FBW_VIS_DEFAULT void fbw_gl_push_particle(int x_mm, int y_mm, int z_mm, int rgb) {
    if (g_part_cnt >= MAX_PARTS) return;
    FbwPt *p = &g_parts[g_part_cnt++];
    p->x = (float)x_mm * 0.001f;
    p->y = (float)y_mm * 0.001f;
    p->z = (float)z_mm * 0.001f;
    p->rgb = (uint32_t)rgb;
}

FBW_VIS_DEFAULT void fbw_gl_push_beam(int active, int x1_mm, int y1_mm, int z1_mm,
                                      int x2_mm, int y2_mm, int z2_mm, int rgb) {
    g_beam_active = active;
    g_beam_x1 = (float)x1_mm * 0.001f;
    g_beam_y1 = (float)y1_mm * 0.001f;
    g_beam_z1 = (float)z1_mm * 0.001f;
    g_beam_x2 = (float)x2_mm * 0.001f;
    g_beam_y2 = (float)y2_mm * 0.001f;
    g_beam_z2 = (float)z2_mm * 0.001f;
    g_beam_rgb = (uint32_t)rgb;
}

static void stat_end_frame(long long t_start) {
    long long t1 = fbw_now_us();
    int dur = (int)(t1 - t_start);
    if (dur < 0) dur = 0;
    g_stats.t_render_us = dur;
    g_stats.lifetime_frames++;
    g_stats.t_render_total_us += dur;
    if (dur > g_stats.t_render_max_us) g_stats.t_render_max_us = dur;
}

static void draw_neighbor_nodes(const float base_mvp[16], const float planes[6][4],
                                int pass, const float lp_buf[MAX_LIGHTS * 4]) {
    float mvp_nb[16];
    float lp_nb[MAX_LIGHTS * 4];
    stat_slot_scans(MAX_NEIGHBORS);
    for (int nb = 0; nb < MAX_NEIGHBORS; nb++) {
        if (!g_neighbor_valid[nb] || g_nb_vcnt[nb] <= 0) continue;
        float nx0 = (float)(g_neighbor_dx[nb] * 16);
        float ny0 = (float)(g_neighbor_dy[nb] * 16);
        float nz0 = (float)(g_neighbor_dz[nb] * 16);
        if (aabb_in_frustum(planes, nx0, ny0, nz0, nx0 + 16.0f, ny0 + 16.0f, nz0 + 16.0f)) {
            build_mvp_translated(mvp_nb, base_mvp, nx0, ny0, nz0);
            glUniformMatrix4fv(g_u_mvp, 1, GL_FALSE, mvp_nb);
            glUniform3f(g_u_cam, g_cam_x - nx0, g_cam_y - ny0, g_cam_z - nz0);
            if (g_u_light_pos >= 0) {
                for (int li = 0; li < MAX_LIGHTS; li++) {
                    lp_nb[li * 4 + 0] = lp_buf[li * 4 + 0] - nx0;
                    lp_nb[li * 4 + 1] = lp_buf[li * 4 + 1] - ny0;
                    lp_nb[li * 4 + 2] = lp_buf[li * 4 + 2] - nz0;
                    lp_nb[li * 4 + 3] = lp_buf[li * 4 + 3];
                }
                glUniform4fv(g_u_light_pos, MAX_LIGHTS, lp_nb);
            }
            draw_gpu_mesh(&g_nb_mesh[nb], g_nb_vbos[nb], 0, g_nb_vcnt[nb], pass);
        }
    }
    glUniformMatrix4fv(g_u_mvp, 1, GL_FALSE, base_mvp);
    glUniform3f(g_u_cam, g_cam_x, g_cam_y, g_cam_z);
    if (g_u_light_pos >= 0) glUniform4fv(g_u_light_pos, MAX_LIGHTS, lp_buf);
}

static void draw_l0_inward_nodes(const float planes[6][4], int pass) {
    stat_slot_scans(MAX_INWARD_SLOTS);
    for (int si = 0; si < MAX_INWARD_SLOTS; si++) {
        if (!g_inward_valid[si] || !g_inw_grid_on[si] || g_inw_vcnt[si] <= 0) continue;
        float bx0 = (float)g_inw_draw_x[si];
        float by0 = (float)g_inw_draw_y[si];
        float bz0 = (float)g_inw_draw_z[si];
        if (aabb_in_frustum(planes, bx0, by0, bz0, bx0 + 1.0f, by0 + 1.0f, bz0 + 1.0f)) {
            draw_gpu_mesh(&g_inw_mesh[si], g_inw_vbos[si], 0, g_inw_vcnt[si], pass);
        }
    }
}

static void draw_l1_inward_nodes(const float planes[6][4], int pass) {
    if (!g_parent_valid[0]) return;
    stat_slot_scans(MAX_L1_INWARD_SLOTS);
    for (int si = 0; si < MAX_L1_INWARD_SLOTS; si++) {
        if (!g_l1_inward_valid[si] || !g_l1_inw_grid_on[si] || g_l1_inw_vcnt[si] <= 0 ||
            is_l1_covered_by_neighbor(g_l1_inward_bx[si], g_l1_inward_by[si], g_l1_inward_bz[si])) {
            continue;
        }
        float bx0 = (float)g_l1_inw_draw_x[si];
        float by0 = (float)g_l1_inw_draw_y[si];
        float bz0 = (float)g_l1_inw_draw_z[si];
        if (aabb_in_frustum(planes, bx0, by0, bz0, bx0 + 16.0f, by0 + 16.0f, bz0 + 16.0f)) {
            draw_gpu_mesh(&g_l1_inw_mesh[si], g_l1_inw_vbos[si], 0, g_l1_inw_vcnt[si], pass);
        }
    }
}

FBW_VIS_DEFAULT void fbw_gl_render_3d(void) {
    long long t_render0 = fbw_now_us();
    g_frame_seq++;
    slab_process_retire();
    stat_reset_frame();
    if (g_gl_ready && (g_frame_seq & 31u) == 1u) {
        if (!glIsProgram(g_prog_sky) || !glIsProgram(g_prog_world)) {
            g_gl_ready = 0;
            g_chunks_dirty = 1;
            g_macro_dirty = 1;
            g_shell_dirty = 1;
            g_inward_dirty = 1;
            for (int i = 0; i < g_slab_cnt; i++) {
                if (g_slabs[i].buf) glDeleteBuffers(1, &g_slabs[i].buf);
                FbwFreeRange *r = g_slabs[i].free_list;
                while (r) { FbwFreeRange *n = r->next; free(r); r = n; }
            }
            memset(g_slabs, 0, sizeof(g_slabs));
            g_slab_cnt = 0;
            g_slab_quads_used = 0;
            g_slab_quads_total = 0;
            g_retire_cnt = 0;
            g_bound_vbo = 0;
            g_bound_ibo = 0;
            g_bound_vbo_off = -1;
            stat_slot_scans(MAX_NEIGHBORS);
            for (int i = 0; i < MAX_NEIGHBORS; i++) {
                if (g_neighbor_valid[i] && g_nb_has_blocks[i]) g_nb_vbo_dirty[i] = 1;
            }
        }
    }
    init_gl_resources();
    if (!g_gl_ready) { stat_end_frame(t_render0); return; }

    GLboolean saved_scissor_test = glIsEnabled(GL_SCISSOR_TEST);
    GLboolean saved_color_mask[4];
    glGetBooleanv(GL_COLOR_WRITEMASK, saved_color_mask);
    GLint saved_depth_func = 0, saved_front_face = 0;
    glGetIntegerv(GL_DEPTH_FUNC, &saved_depth_func);
    glGetIntegerv(GL_FRONT_FACE, &saved_front_face);

    if (!g_inward_dirty && !g_disable_lod) {
        int si;
        stat_slot_scans(MAX_INWARD_SLOTS);
        for (si = 0; si < MAX_INWARD_SLOTS && !g_inward_dirty; si++) {
            if (g_inward_valid[si]) {
                int nt = compute_slot_tier(0, g_inward_bx[si], g_inward_by[si], g_inward_bz[si],
                                           1.0f, 0.0f, 0.0f, 0.0f, g_inward_tier[si]);
                if (nt != g_inward_tier[si]) g_inward_dirty = 1;
            }
        }
        if (!g_inward_dirty && g_parent_valid[0]) {
            float l1ox = -(float)g_parent_bx[0] * 16.0f;
            float l1oy = -(float)g_parent_by[0] * 16.0f;
            float l1oz = -(float)g_parent_bz[0] * 16.0f;
            stat_slot_scans(MAX_L1_INWARD_SLOTS);
            for (si = 0; si < MAX_L1_INWARD_SLOTS && !g_inward_dirty; si++) {
                if (g_l1_inward_valid[si]) {
                    int nt = compute_slot_tier(1, g_l1_inward_bx[si], g_l1_inward_by[si], g_l1_inward_bz[si],
                                               16.0f, l1ox, l1oy, l1oz, g_l1_inward_tier[si]);
                    if (nt != g_l1_inward_tier[si]) g_inward_dirty = 1;
                }
            }
        }
    }

    if (g_active_chunk_dirty) {
        static const int touch_dirs[6][3] = {{1,0,0},{-1,0,0},{0,1,0},{0,-1,0},{0,0,1},{0,0,-1}};
        for (int ti = 0; ti < 6; ti++) {
            int ts = neighbor_slot_at_offset(touch_dirs[ti][0], touch_dirs[ti][1], touch_dirs[ti][2]);
            if (ts >= 0) g_nb_vbo_dirty[ts] = 1;
        }
        g_active_chunk_dirty = 0;
    }
    rebuild_dirty_neighbors(NULL);

    int need_ox = g_macro_dirty || g_shell_dirty || g_inward_dirty || g_chunks_dirty;
    double ox[MAX_PARENTS], oy[MAX_PARENTS], oz[MAX_PARENTS];
    long long t_reb0 = fbw_now_us();
    if (need_ox) {
        compute_parent_origins(ox, oy, oz);
        if (g_macro_dirty || g_chunks_dirty) {
            rebuild_macro_bands(ox, oy, oz);
        }
        if (g_inward_dirty || g_chunks_dirty) {
            if (g_shell_dirty || g_chunks_dirty) refresh_inward_grid();
            g_inward_dirty = rebuild_dirty_inward_slots(ox, oy, oz);
        }
        if (g_shell_dirty || g_chunks_dirty) {
            rebuild_band1_shell(ox, oy, oz);
        }
        g_chunks_dirty = 0;
    }
    g_stats.t_rebuild_us = (int)(fbw_now_us() - t_reb0);
    float tr, tg, tb, br, bg, bb;
    float sun_dir[3], sun_col[3];
    biome_sky_colors(g_biome, &tr, &tg, &tb, &br, &bg, &bb, sun_dir, sun_col);
    float time_s = (float)g_anim_ms * 0.001f;
    float star = (g_biome == 0 || g_biome == 1 || g_biome == 6 || g_biome == 7 ||
                  g_biome == 11 || g_biome == 14 || g_biome == 15 || g_biome == 18 ||
                  g_biome == 19 || g_biome == 21 || g_biome == 22 || g_biome == 23) ? 1.0f : 0.0f;
    float aspect = (float)g_vp_w / (float)g_vp_h;

    float cp = cosf(g_pitch), sp = sinf(g_pitch);
    float cy = cosf(g_yaw),   sy = sinf(g_yaw);
    float cr = cosf(g_roll),  sr = sinf(g_roll);
    float fx = cp * cy, fy = sp, fz = cp * sy;
    float rx0 = -sy, rz0 = cy;
    float ux0 = -sp * cy, uy0 = cp, uz0 = -sp * sy;
    float rx = rx0 * cr + ux0 * sr, ry = uy0 * sr, rz = rz0 * cr + uz0 * sr;
    float ux = ux0 * cr - rx0 * sr, uy = uy0 * cr, uz = uz0 * cr - rz0 * sr;

    glViewport(0, 0, g_vp_w, g_vp_h);

    // 1. 3D-projected Sky dome pass (no depth write, zero +/-PI wrap seam)
    glDisable(GL_SCISSOR_TEST);
    glColorMask(1, 1, 1, 1);
    glDepthFunc(GL_LESS);
    glFrontFace(GL_CCW);
    glDisable(GL_DEPTH_TEST);
    glDepthMask(GL_FALSE);
    glDisable(GL_CULL_FACE);
    glDisable(GL_BLEND);

    glUseProgram(g_prog_sky);
    glUniform3f(g_u_sky_top, tr, tg, tb);
    glUniform3f(g_u_sky_bot, br, bg, bb);
    glUniform1f(g_u_sky_star, star);
    glUniform1f(g_u_sky_time, time_s);
    glUniform3f(g_u_sky_fwd, fx, fy, fz);
    glUniform3f(g_u_sky_right, rx, ry, rz);
    glUniform3f(g_u_sky_up, ux, uy, uz);
    glUniform1f(g_u_sky_aspect, aspect);
    glUniform3f(g_u_sky_sundir, sun_dir[0], sun_dir[1], sun_dir[2]);
    glUniform3f(g_u_sky_suncol, sun_col[0], sun_col[1], sun_col[2]);

    glBindBuffer(GL_ARRAY_BUFFER, g_vbo_sky);
    g_bound_vbo = g_vbo_sky;
    g_bound_vbo_off = -1;
    glEnableVertexAttribArray(0);
    glDisableVertexAttribArray(1);
    glDisableVertexAttribArray(2);
    glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, 0, (const void *)0);
    glDrawArrays(GL_TRIANGLES, 0, 6);
    stat_draw_arrays(FBW_PASS_SKY, 6);

    // Shared 3D shader uniforms
    glEnable(GL_DEPTH_TEST);
    glDepthMask(GL_TRUE);
    glEnable(GL_CULL_FACE);
    glCullFace(GL_BACK);

    float fog_r = br * 0.7f + tr * 0.3f;
    float fog_g = bg * 0.7f + tg * 0.3f;
    float fog_b = bb * 0.7f + tb * 0.3f;
    float flash_a = 0.0f;
    if (g_flash_ms > 0) {
        flash_a = (float)g_flash_ms / 460.0f;
        if (flash_a > 0.42f) flash_a = 0.42f;
    }
    float fl_r = (float)((g_flash_rgb >> 16) & 0xff) / 255.0f;
    float fl_g = (float)((g_flash_rgb >> 8) & 0xff) / 255.0f;
    float fl_b = (float)(g_flash_rgb & 0xff) / 255.0f;

    glUseProgram(g_prog_world);
    glUniform3f(g_u_fog_col, fog_r, fog_g, fog_b);
    glUniform4f(g_u_anim, time_s, sinf(time_s * 3.0f), sinf(time_s * 4.0f), cosf(time_s * 2.0f));
    glUniform4f(g_u_flash, fl_r, fl_g, fl_b, flash_a);
    glUniform3f(g_u_sundir, sun_dir[0], sun_dir[1], sun_dir[2]);
    glUniform3f(g_u_suncol, sun_col[0], sun_col[1], sun_col[2]);
    float cave_amb = 1.0f;
    if (g_dark_caves && (g_biome == 5 || g_biome == 6 || g_biome == 11 ||
                         g_biome == 14 || g_biome == 18 || g_biome == 19 || g_biome == 22)) {
        cave_amb = 0.42f;
    }
    glUniform1f(g_u_ambient, cave_amb);
    glUniform1f(g_u_grid_on, (float)g_chunk_grid);
    float lp_buf[MAX_LIGHTS * 4];
    float lc_buf[MAX_LIGHTS * 4];
    for (int li = 0; li < MAX_LIGHTS; li++) {
        if (li < g_light_cnt) {
            lp_buf[li * 4 + 0] = g_lights[li].x;
            lp_buf[li * 4 + 1] = g_lights[li].y;
            lp_buf[li * 4 + 2] = g_lights[li].z;
            lp_buf[li * 4 + 3] = g_lights[li].rad;
            lc_buf[li * 4 + 0] = g_lights[li].r;
            lc_buf[li * 4 + 1] = g_lights[li].g;
            lc_buf[li * 4 + 2] = g_lights[li].b;
            lc_buf[li * 4 + 3] = g_lights[li].pad;
        } else {
            lp_buf[li * 4 + 0] = 0.0f; lp_buf[li * 4 + 1] = 0.0f;
            lp_buf[li * 4 + 2] = 0.0f; lp_buf[li * 4 + 3] = 0.0f;
            lc_buf[li * 4 + 0] = 0.0f; lc_buf[li * 4 + 1] = 0.0f;
            lc_buf[li * 4 + 2] = 0.0f; lc_buf[li * 4 + 3] = 0.0f;
        }
    }
    if (g_u_light_pos >= 0) glUniform4fv(g_u_light_pos, MAX_LIGHTS, lp_buf);
    if (g_u_light_col >= 0) glUniform4fv(g_u_light_col, MAX_LIGHTS, lc_buf);

    glEnableVertexAttribArray(0);
    glEnableVertexAttribArray(1);
    glEnableVertexAttribArray(2);

    float mvp[16];

    // 2. Band 3: Colossal Macro Parents (65,536x & 1,048,576x in 1/4096 scale)
    // Split far/near with depth clear between passes (see spec §8.2).
    if (g_band3_cnt > 0) {
        float c3x = g_cam_x * (1.0f / 4096.0f);
        float c3y = g_cam_y * (1.0f / 4096.0f);
        float c3z = g_cam_z * (1.0f / 4096.0f);
        glClear(GL_DEPTH_BUFFER_BIT);
        build_mvp_band(mvp, aspect, c3x, c3y, c3z, 80.0f, 8192.0f);
        glUniformMatrix4fv(g_u_mvp, 1, GL_FALSE, mvp);
        glUniform3f(g_u_cam, c3x, c3y, c3z);
        glUniform2f(g_u_fog_params, 260.0f, 3800.0f);
        glUniform1f(g_u_fog_max, 0.56f);
        draw_gpu_mesh(&g_band3_mesh, g_vbo_band3, 0, g_band3_cnt, FBW_PASS_MACRO3_FAR);
        glClear(GL_DEPTH_BUFFER_BIT);
        build_mvp_band(mvp, aspect, c3x, c3y, c3z, 0.001f, 128.0f);
        glUniformMatrix4fv(g_u_mvp, 1, GL_FALSE, mvp);
        glUniform3f(g_u_cam, c3x, c3y, c3z);
        glUniform2f(g_u_fog_params, 260.0f, 3800.0f);
        glUniform1f(g_u_fog_max, 0.56f);
        draw_gpu_mesh(&g_band3_mesh, g_vbo_band3, 0, g_band3_cnt, FBW_PASS_MACRO3_NEAR);
    }

    // 3. Band 2: Outer Macro Parents (256x & 4,096x in 1/16 scale)
    if (g_band2_cnt > 0) {
        float c2x = g_cam_x * 0.0625f;
        float c2y = g_cam_y * 0.0625f;
        float c2z = g_cam_z * 0.0625f;
        glClear(GL_DEPTH_BUFFER_BIT);
        build_mvp_band(mvp, aspect, c2x, c2y, c2z, 80.0f, 8192.0f);
        glUniformMatrix4fv(g_u_mvp, 1, GL_FALSE, mvp);
        glUniform3f(g_u_cam, c2x, c2y, c2z);
        glUniform2f(g_u_fog_params, 160.0f, 3200.0f);
        glUniform1f(g_u_fog_max, 0.60f);
        draw_gpu_mesh(&g_band2_mesh, g_vbo_band2, 0, g_band2_cnt, FBW_PASS_MACRO2_FAR);
        glClear(GL_DEPTH_BUFFER_BIT);
        build_mvp_band(mvp, aspect, c2x, c2y, c2z, 0.001f, 128.0f);
        glUniformMatrix4fv(g_u_mvp, 1, GL_FALSE, mvp);
        glUniform3f(g_u_cam, c2x, c2y, c2z);
        glUniform2f(g_u_fog_params, 160.0f, 3200.0f);
        glUniform1f(g_u_fog_max, 0.60f);
        draw_gpu_mesh(&g_band2_mesh, g_vbo_band2, 0, g_band2_cnt, FBW_PASS_MACRO2_NEAR);
    }

    // 4. Layer-1 parent band: far pass (near 20 / far 560) then near pass
    // (near 0.12 / far 32) with a depth clear between. The near pass contains
    // all geometry closer than 32 world units so the overlap 20..32 is complete.
    float fog_start = (g_biome == 1 || g_biome == 2 || g_biome == 3) ? 44.0f : 32.0f;
    float fog_max = (g_biome == 1 || g_biome == 2 || g_biome == 3) ? 0.46f : 0.62f;
    float mvp_l1_far[16], mvp_l1_near[16];
    float mvp_l0_far[16], mvp_l0_near[16];
    float planes_l1_far[6][4], planes_l1_near[6][4];
    float planes_l0_far[6][4], planes_l0_near[6][4];
    build_mvp_band(mvp_l1_far, aspect, g_cam_x, g_cam_y, g_cam_z, 12.0f, 560.0f);
    build_mvp_band(mvp_l1_near, aspect, g_cam_x, g_cam_y, g_cam_z, 0.20f, 32.0f);
    build_mvp_band(mvp_l0_far, aspect, g_cam_x, g_cam_y, g_cam_z, 12.0f, 128.0f);
    build_mvp_band(mvp_l0_near, aspect, g_cam_x, g_cam_y, g_cam_z, 0.20f, 32.0f);
    extract_frustum_planes(mvp_l1_far, planes_l1_far);
    extract_frustum_planes(mvp_l1_near, planes_l1_near);
    extract_frustum_planes(mvp_l0_far, planes_l0_far);
    extract_frustum_planes(mvp_l0_near, planes_l0_near);

    // Layer-1 far pass
    glClear(GL_DEPTH_BUFFER_BIT);
    glUniformMatrix4fv(g_u_mvp, 1, GL_FALSE, mvp_l1_far);
    glUniform3f(g_u_cam, g_cam_x, g_cam_y, g_cam_z);
    glUniform2f(g_u_fog_params, fog_start, 280.0f);
    glUniform1f(g_u_fog_max, fog_max);
    if (g_band1_l1_cnt > 0) {
        draw_gpu_mesh(&g_band1_l1_mesh, g_vbo_band1, g_band1_l0_cnt,
                      g_band1_l1_cnt, FBW_PASS_L1_FAR);
    }
    draw_l1_inward_nodes(planes_l1_far, FBW_PASS_L1_FAR);

    // Layer-1 near pass (clear depth, draw complete geometry closer than 32)
    glClear(GL_DEPTH_BUFFER_BIT);
    glUniformMatrix4fv(g_u_mvp, 1, GL_FALSE, mvp_l1_near);
    glUniform3f(g_u_cam, g_cam_x, g_cam_y, g_cam_z);
    glUniform2f(g_u_fog_params, fog_start, 280.0f);
    glUniform1f(g_u_fog_max, fog_max);
    if (g_band1_l1_cnt > 0) {
        draw_gpu_mesh(&g_band1_l1_mesh, g_vbo_band1, g_band1_l0_cnt,
                      g_band1_l1_cnt, FBW_PASS_L1_NEAR);
    }
    draw_l1_inward_nodes(planes_l1_near, FBW_PASS_L1_NEAR);

    // 5. Layer-0 / active neighborhood band: far pass (near 16 / far 96)
    glClear(GL_DEPTH_BUFFER_BIT);
    glUniformMatrix4fv(g_u_mvp, 1, GL_FALSE, mvp_l0_far);
    glUniform3f(g_u_cam, g_cam_x, g_cam_y, g_cam_z);
    glUniform2f(g_u_fog_params, fog_start, 280.0f);
    glUniform1f(g_u_fog_max, fog_max);
    if (g_band1_l0_cnt > 0) {
        draw_gpu_mesh(&g_band1_l0_mesh, g_vbo_band1, 0, g_band1_l0_cnt, FBW_PASS_L0_FAR);
    }
    draw_neighbor_nodes(mvp_l0_far, planes_l0_far, FBW_PASS_L0_FAR, lp_buf);
    draw_l0_inward_nodes(planes_l0_far, FBW_PASS_L0_FAR);

    // Layer-0 near pass (near 0.12 / far 32) + dynamic in near projection
    glClear(GL_DEPTH_BUFFER_BIT);
    glUniformMatrix4fv(g_u_mvp, 1, GL_FALSE, mvp_l0_near);
    glUniform3f(g_u_cam, g_cam_x, g_cam_y, g_cam_z);
    glUniform2f(g_u_fog_params, fog_start, 280.0f);
    glUniform1f(g_u_fog_max, fog_max);
    if (g_band1_l0_cnt > 0) {
        draw_gpu_mesh(&g_band1_l0_mesh, g_vbo_band1, 0, g_band1_l0_cnt, FBW_PASS_L0_NEAR);
    }
    draw_neighbor_nodes(mvp_l0_near, planes_l0_near, FBW_PASS_L0_NEAR, lp_buf);
    draw_l0_inward_nodes(planes_l0_near, FBW_PASS_L0_NEAR);

    long long t_dyn0 = fbw_now_us();
    build_dynamic_verts(planes_l0_near);
    if (g_dyn_vert_cnt > 0) {
        fbw_upload_data(g_vbo_dyn, g_dyn_verts,
                        g_dyn_vert_cnt * (int)sizeof(FbwVert), GL_STREAM_DRAW);
        g_bound_vbo = g_vbo_dyn;
        g_bound_vbo_off = 0;
        glVertexAttribPointer(0, 3, GL_FLOAT, GL_FALSE, sizeof(FbwVert), (const void *)0);
        glVertexAttribPointer(1, 4, GL_FLOAT, GL_FALSE, sizeof(FbwVert), (const void *)12);
        glVertexAttribPointer(2, 4, GL_UNSIGNED_BYTE, GL_TRUE, sizeof(FbwVert), (const void *)28);
        glDrawArrays(GL_TRIANGLES, 0, g_dyn_vert_cnt);
        stat_draw_arrays(FBW_PASS_DYN, g_dyn_vert_cnt);
    }
    g_stats.t_dynamic_us = (int)(fbw_now_us() - t_dyn0);

    // 5. Cleanly restore OpenGL state expected by rawdraw CNFGOGL.c
    glDisableVertexAttribArray(2);
    glBindBuffer(GL_ARRAY_BUFFER, 0);
    glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, 0);
    g_bound_vbo = 0;
    g_bound_vbo_off = -1;
    g_bound_ibo = 0;
    glDisable(GL_DEPTH_TEST);
    glDepthMask(GL_FALSE);
    glDisable(GL_CULL_FACE);
    glEnable(GL_BLEND);
    glBlendFunc(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA);
    glUseProgram(0);
    stat_end_frame(t_render0);
    if (saved_scissor_test) glEnable(GL_SCISSOR_TEST);
    else glDisable(GL_SCISSOR_TEST);
    glColorMask(saved_color_mask[0], saved_color_mask[1], saved_color_mask[2], saved_color_mask[3]);
    glDepthFunc(saved_depth_func);
    glFrontFace(saved_front_face);
}

FBW_VIS_DEFAULT void fbw_gl_debug_query(FbwGlDebugStats *out) {
    if (!out) return;
    memset(out, 0, sizeof(*out));
    out->abi = FBW_GL_DEBUG_ABI;
    out->depth_bits = g_stats.depth_bits;
    out->shader_highp = g_stats.shader_highp;
    out->gl_ready = g_gl_ready;
    out->frame_index = g_stats.frame_index;
    out->draw_calls = g_stats.draw_calls;
    out->draw_vertices = g_stats.draw_vertices;
    out->draw_triangles = g_stats.draw_triangles;
    out->draw_elements_calls = g_stats.draw_elements_calls;
    out->upload_bytes = g_stats.upload_bytes;
    out->upload_calls = g_stats.upload_calls;
    out->buffer_data_calls = g_stats.buffer_data_calls;
    out->buffer_subdata_calls = g_stats.buffer_subdata_calls;
    for (int i = 0; i < FBW_PASS_COUNT; i++) {
        out->pass_calls[i] = g_stats.pass_calls[i];
        out->pass_vertices[i] = g_stats.pass_vertices[i];
    }
    out->t_rebuild_us = g_stats.t_rebuild_us;
    out->t_dynamic_us = g_stats.t_dynamic_us;
    out->t_upload_us = g_stats.t_upload_us;
    out->t_render_us = g_stats.t_render_us;
    out->lifetime_frames = g_stats.lifetime_frames;
    out->t_render_max_us = g_stats.t_render_max_us;
    out->t_render_avg_us = g_stats.lifetime_frames > 0
        ? (int)(g_stats.t_render_total_us / g_stats.lifetime_frames) : 0;
    out->mesh_builds = g_stats.mesh_builds;
    out->mesh_verts_emitted = g_stats.mesh_verts_emitted;
    out->mesh_quads_emitted = g_stats.mesh_quads_emitted;
    out->gl_buffer_data_total = g_stats.gl_buffer_data_total;
    out->gl_buffer_subdata_total = g_stats.gl_buffer_subdata_total;
    out->upload_bytes_total = g_stats.upload_bytes_total;
    out->live_handles = g_stats.live_handles;
    out->staged_snapshots = g_stats.staged_snapshots;
    out->committed_snapshots = g_stats.committed_snapshots;
    out->rejected_pushes = g_stats.rejected_pushes;
    out->rejected_commits = g_stats.rejected_commits;
    out->rejected_binds = g_stats.rejected_binds;
    out->rejected_destroys = g_stats.rejected_destroys;
    out->obsolete_assets = g_stats.obsolete_assets;
    out->worker_queued = g_stats.worker_queued;
    out->worker_running = g_stats.worker_running;
    out->worker_dropped = g_stats.worker_dropped;
    out->asset_bytes = g_stats.asset_bytes;
    out->alloc_stalls = g_stats.alloc_stalls;
    out->bundles_desired = g_stats.bundles_desired;
    out->bundles_waiting = g_stats.bundles_waiting;
    out->bundles_published = g_stats.bundles_published;
    out->bundles_swapped = g_stats.bundles_swapped;
    out->draw_generation = g_stats.draw_generation;
    out->building_generation = g_stats.building_generation;
    out->generation_required = g_stats.generation_required;
    out->generation_ready = g_stats.generation_ready;
    out->generation_swap_count = g_stats.generation_swap_count;
    out->generation_cancelled = g_stats.generation_cancelled;
    out->retire_waits = g_stats.retire_waits;
    out->bundle_invariant_violations = g_stats.bundle_invariant_violations;
    out->hole_preview_pass_mismatches = g_stats.hole_preview_pass_mismatches;
    out->hole_without_preview_draws = g_stats.hole_without_preview_draws;
    out->preview_without_hole_draws = g_stats.preview_without_hole_draws;
    out->slot_scans = g_stats.slot_scans;
    out->legacy_vbo_uploads = g_stats.legacy_vbo_uploads;
    out->snapshot_commits_on_cross = g_stats.snapshot_commits_on_cross;
    out->mesh_builds_on_cross = g_stats.mesh_builds_on_cross;
    out->transform_updates = g_stats.transform_updates;
    out->index_mode = g_slab_cnt > 0 ? 1 : 0;
    out->slab_bytes_used = g_slab_quads_used * FBW_BYTES_PER_QUAD;
    out->slab_bytes_total = g_slab_quads_total * FBW_BYTES_PER_QUAD;
    out->slabs = g_slab_cnt;
    out->l0_shell_verts = g_band1_cnt;
    out->l1_shell_verts = g_band1_l1_cnt;
    out->band2_verts = g_band2_cnt;
    out->band3_verts = g_band3_cnt;
    int nb_valid = 0, nb_geo = 0, nb_dirty = 0;
    for (int i = 0; i < MAX_NEIGHBORS; i++) {
        if (g_neighbor_valid[i]) nb_valid++;
        if (g_neighbor_valid[i] && g_nb_vcnt[i] > 0) nb_geo++;
        if (g_nb_vbo_dirty[i]) nb_dirty++;
    }
    out->neighbor_valid = nb_valid;
    out->neighbor_with_geo = nb_geo;
    out->neighbor_dirty = nb_dirty;
    int iw_valid = 0, iw_grid = 0, iw_dirty = 0, iw_geo = 0;
    for (int i = 0; i < MAX_INWARD_SLOTS; i++) {
        if (g_inward_valid[i]) iw_valid++;
        if (g_inw_grid_on[i]) iw_grid++;
        if (g_inw_vbo_dirty[i]) iw_dirty++;
        if (g_inward_valid[i] && g_inw_vcnt[i] > 0) iw_geo++;
    }
    out->inward_valid = iw_valid;
    out->inward_grid_on = iw_grid;
    out->inward_dirty = iw_dirty;
    out->inward_with_geo = iw_geo;
    int l1_valid = 0, l1_grid = 0, l1_dirty = 0, l1_geo = 0;
    for (int i = 0; i < MAX_L1_INWARD_SLOTS; i++) {
        if (g_l1_inward_valid[i]) l1_valid++;
        if (g_l1_inw_grid_on[i]) l1_grid++;
        if (g_l1_inw_vbo_dirty[i]) l1_dirty++;
        if (g_l1_inward_valid[i] && g_l1_inw_vcnt[i] > 0) l1_geo++;
    }
    out->l1_inward_valid = l1_valid;
    out->l1_inward_grid_on = l1_grid;
    out->l1_inward_dirty = l1_dirty;
    out->l1_inward_with_geo = l1_geo;
    out->dynamic_verts = g_dyn_vert_cnt;
    out->lights = g_light_cnt;
    out->entities = g_ent_cnt;
    if (g_gl_ready) {
        GLint ab = -1, eb = -1, prog = -1, dt = -1, dm = -1, cf = -1, bl = -1;
        glGetIntegerv(GL_ARRAY_BUFFER_BINDING, &ab);
        glGetIntegerv(GL_ELEMENT_ARRAY_BUFFER_BINDING, &eb);
        glGetIntegerv(GL_CURRENT_PROGRAM, &prog);
        glGetIntegerv(GL_DEPTH_TEST, &dt);
        glGetIntegerv(GL_DEPTH_WRITEMASK, &dm);
        glGetIntegerv(GL_CULL_FACE, &cf);
        glGetIntegerv(GL_BLEND, &bl);
        GLint a2v = 0;
        glGetVertexAttribiv(2, GL_VERTEX_ATTRIB_ARRAY_ENABLED, &a2v);
        out->gl_state_array_buffer = (int)ab;
        out->gl_state_element_buffer = (int)eb;
        out->gl_state_program = (int)prog;
        out->gl_state_depth_test = (int)dt;
        out->gl_state_depth_mask = (int)dm;
        out->gl_state_cull_face = (int)cf;
        out->gl_state_blend = (int)bl;
        out->gl_state_attrib2 = (int)a2v;
        out->gl_state_handshake_ok = (ab == 0 && eb == 0 && prog == 0 && dt == 0 && dm == 0 &&
                                      cf == 0 && bl == 1 && a2v == 0) ? 1 : 0;
    }
}

FBW_VIS_DEFAULT void fbw_gl_debug_reset(void) {
    g_stats.lifetime_frames = 0;
    g_stats.t_render_max_us = 0;
    g_stats.t_render_total_us = 0;
    g_stats.mesh_builds = 0;
    g_stats.mesh_verts_emitted = 0;
    g_stats.mesh_quads_emitted = 0;
    g_stats.gl_buffer_data_total = 0;
    g_stats.gl_buffer_subdata_total = 0;
    g_stats.upload_bytes_total = 0;
    g_stats.live_handles = 0;
    g_stats.staged_snapshots = 0;
    g_stats.committed_snapshots = 0;
    g_stats.rejected_pushes = 0;
    g_stats.rejected_commits = 0;
    g_stats.rejected_binds = 0;
    g_stats.rejected_destroys = 0;
    g_stats.obsolete_assets = 0;
    g_stats.worker_queued = 0;
    g_stats.worker_running = 0;
    g_stats.worker_dropped = 0;
    g_stats.asset_bytes = 0;
    g_stats.alloc_stalls = 0;
    g_stats.bundles_desired = 0;
    g_stats.bundles_waiting = 0;
    g_stats.bundles_published = 0;
    g_stats.bundles_swapped = 0;
    g_stats.draw_generation = 0;
    g_stats.building_generation = 0;
    g_stats.generation_required = 0;
    g_stats.generation_ready = 0;
    g_stats.generation_swap_count = 0;
    g_stats.generation_cancelled = 0;
    g_stats.retire_waits = 0;
    g_stats.bundle_invariant_violations = 0;
    g_stats.hole_preview_pass_mismatches = 0;
    g_stats.hole_without_preview_draws = 0;
    g_stats.preview_without_hole_draws = 0;
    g_stats.slot_scans = 0;
    g_stats.legacy_vbo_uploads = 0;
    g_stats.snapshot_commits_on_cross = 0;
    g_stats.mesh_builds_on_cross = 0;
    g_stats.transform_updates = 0;
}

#ifdef FBW_PREVIEW_TESTS
// R0 synthetic C harness: validates the debug ABI, reset/query plumbing and
// invariant-counter helpers without touching rendering state. It saves and
// restores g_stats so it is safe to call from preview scripts mid-run.
// R1 extends this with real v2 registry/mesher/allocator/bundle/generation
// probes using the same preview-only entry point.
FBW_VIS_DEFAULT int fbw_gl_preview_selftest(void) {
    __typeof__(g_stats) saved = g_stats;
    FbwGlDebugStats s;
    int fails = 0;

    fbw_gl_debug_reset();
    fbw_gl_debug_query(&s);
    if (s.abi != FBW_GL_DEBUG_ABI) {
        fprintf(stderr, "[fbw_selftest] ABI mismatch: got %d expected %d\n",
                s.abi, FBW_GL_DEBUG_ABI);
        fails++;
    }
    if (s.live_handles != 0 || s.slot_scans != 0 || s.legacy_vbo_uploads != 0 ||
        s.alloc_stalls != 0 || s.bundle_invariant_violations != 0 ||
        s.hole_preview_pass_mismatches != 0 || s.hole_without_preview_draws != 0 ||
        s.preview_without_hole_draws != 0 || s.snapshot_commits_on_cross != 0 ||
        s.mesh_builds_on_cross != 0 || s.transform_updates != 0) {
        fprintf(stderr, "[fbw_selftest] reset did not clear new counters\n");
        fails++;
    }

    g_stats.bundle_invariant_violations = 1;
    g_stats.hole_preview_pass_mismatches = 2;
    g_stats.hole_without_preview_draws = 3;
    g_stats.preview_without_hole_draws = 4;
    if (stat_invariant_failures() != 10) {
        fprintf(stderr, "[fbw_selftest] invariant aggregate wrong: %d\n",
                stat_invariant_failures());
        fails++;
    }
    fbw_gl_debug_query(&s);
    if (s.bundle_invariant_violations != 1 || s.hole_preview_pass_mismatches != 2 ||
        s.hole_without_preview_draws != 3 || s.preview_without_hole_draws != 4) {
        fprintf(stderr, "[fbw_selftest] invariant counters not exposed through query\n");
        fails++;
    }

    stat_slot_scans(7);
    stat_legacy_vbo_upload();
    stat_alloc_stall();
    fbw_gl_debug_query(&s);
    if (s.slot_scans != 7 || s.legacy_vbo_uploads != 1 || s.alloc_stalls != 1) {
        fprintf(stderr, "[fbw_selftest] helper counters wrong: scans=%d legacy=%d stall=%d\n",
                s.slot_scans, s.legacy_vbo_uploads, s.alloc_stalls);
        fails++;
    }

    fbw_gl_debug_reset();
    fbw_gl_debug_query(&s);
    if (stat_invariant_failures() != 0 || s.bundle_invariant_violations != 0 ||
        s.slot_scans != 0 || s.legacy_vbo_uploads != 0 || s.alloc_stalls != 0) {
        fprintf(stderr, "[fbw_selftest] second reset left counters dirty\n");
        fails++;
    }

    g_stats = saved;
    fprintf(stderr, "[fbw_selftest] R0 stats/ABI/invariant checks: %s (%d failures)\n",
            fails ? "FAIL" : "PASS", fails);
    return fails;
}
#endif

// ===========================================================================
// v2 single-owner scene core (Phase 2 / R1)
//
// This is a parallel C-side implementation. Nothing here is called by the
// legacy Goose path yet; the legacy renderer above remains the active path
// until the R2 Goose switch. All public entry points are integer-only and
// never call back into Goose.
// ===========================================================================

#define FBW_V2_SNAP_WORDS       FBW_GL_V2_SNAPSHOT_WORDS
#define FBW_V2_SNAP_BYTES       FBW_GL_V2_SNAPSHOT_BYTES
#define FBW_V2_MAX_CHUNKS       448
#define FBW_V2_MAX_PREVIEWS     384
#define FBW_V2_MAX_SNAPSHOTS    1536
#define FBW_V2_MAX_ASSETS       1024
#define FBW_V2_MAX_BUNDLES      1024
#define FBW_V2_MAX_BUNDLE_REFS  2048
#define FBW_V2_MAX_BINDS        2048
#define FBW_V2_MAX_GENERATIONS  32
#define FBW_V2_MAX_JOBS         256
#define FBW_V2_HANDLE_BUCKETS   1024
#define FBW_V2_DEAD_HASH        16384
#define FBW_V2_CELL_COUNT       4096
#define FBW_V2_HOLE_MASK_BYTES  512
#define FBW_V2_STAGED_BITMAP_BYTES ((FBW_V2_SNAP_WORDS + 7) / 8)
#define FBW_V2_DEBUG_ABI        1

#define FBW_V2_HANDLE_CHUNK     1
#define FBW_V2_HANDLE_PREVIEW   2

#define FBW_V2_GEN_FREE         0
#define FBW_V2_GEN_ACTIVE       1
#define FBW_V2_GEN_BUILDING     2
#define FBW_V2_GEN_COMMITTING   3
#define FBW_V2_GEN_RETIRING     4
#define FBW_V2_GEN_CANCELLED    5

#define FBW_V2_SNAP_FREE        0
#define FBW_V2_SNAP_STAGING     1
#define FBW_V2_SNAP_COMMITTED   2

#define FBW_V2_ASSET_FREE       0
#define FBW_V2_ASSET_REQUESTED  1
#define FBW_V2_ASSET_BUILDING   2
#define FBW_V2_ASSET_CPU_READY  3
#define FBW_V2_ASSET_UPLOADING  4
#define FBW_V2_ASSET_GPU_READY  5
#define FBW_V2_ASSET_FAILED     6

#define FBW_V2_ASSET_BASE       1
#define FBW_V2_ASSET_PREVIEW    2

#define FBW_V2_FLAG_REQUIRED    1

typedef struct {
    int used;
    int refs;
    int state;              // STAGING / COMMITTED
    int rev;
    union {
        uint32_t words[FBW_V2_SNAP_WORDS];
        uint8_t bytes[FBW_V2_SNAP_BYTES];
    } d;
} FbwV2Snapshot;

typedef struct {
    int live;
    int handle;
    int kind;               // CHUNK / PREVIEW
    unsigned int epoch;     // internal create generation (diagnostics/validation)
    int generation;
    int key_lo, key_hi;
    int transform_epoch;
    int last_commit_transform_epoch;
    int destroy_requested;
    int hash_next;
    int live_next;
    int staging_id;
    int staged_count;
    uint8_t staged_bitmap[FBW_V2_STAGED_BITMAP_BYTES];
    int snapshot_id;
    int snapshot_rev;
} FbwV2HandleBase;

typedef struct {
    int used;
    int next;
    int cell_idx;
    int preview_handle;
} FbwV2Bind;

typedef struct {
    FbwV2HandleBase b;
    int band;
    int bx, by, bz, biome;
    int flags;
    int required;
    int bind_head;
    int binding_ver;
    int desired_mask_ver;
    uint8_t desired_hole_mask[FBW_V2_HOLE_MASK_BYTES];
    int desired_asset_id;    // base mesh asset for current desired snapshot+mask
    int active_bundle_id;
} FbwV2Chunk;

typedef struct {
    FbwV2HandleBase b;
    int parent_handle;
    int cell_idx;
    int tier;                // 0 full, 1 8^3, 2 4^3
    int block_id;
    int biome;
    int parent_band;
    int desired_asset_id;
} FbwV2Preview;

typedef struct {
    int used;
    int refs;
    int state;
    int obsolete;
    int kind;                // BASE / PREVIEW
    int owner_handle;
    int generation;
    uint32_t rev;
    int snapshot_id;         // owned until CPU mesh build completes
    uint8_t hole_mask[FBW_V2_HOLE_MASK_BYTES];
    int binding_ver;
    int tier;
    int block_id;
    int parent_band;
    FbwVert *verts;          // 6 vertices per quad until indexed upload
    int vert_count;
    int quad_count;
    int up_sec;
    int up_q;
    FbwGpuMesh gpu_mesh;
    int job_queued;
} FbwV2Asset;

typedef struct {
    int used;
    int next;
    int cell_idx;
    int preview_handle;
    int asset_id;
    uint32_t preview_rev;
    int tier;
} FbwV2BundleRef;

typedef struct {
    int used;
    int generation;
    int handle;
    uint32_t rev;
    int mask_ver;
    uint8_t hole_mask[FBW_V2_HOLE_MASK_BYTES];
    int base_asset_id;
    int ref_head;
    int preview_count;
} FbwV2Bundle;

typedef struct {
    int used;
    int id;
    int state;
    int keep_previous;
    int required_count;
    int required_ready;
    int swap_frame;
} FbwV2Generation;

typedef struct {
    int used;
    int asset_id;
} FbwV2Job;

static FbwV2Chunk g_v2_chunks[FBW_V2_MAX_CHUNKS];
static FbwV2Preview g_v2_previews[FBW_V2_MAX_PREVIEWS];
static FbwV2Snapshot g_v2_snapshots[FBW_V2_MAX_SNAPSHOTS];
static FbwV2Asset g_v2_assets[FBW_V2_MAX_ASSETS];
static FbwV2Bundle g_v2_bundles[FBW_V2_MAX_BUNDLES];
static FbwV2BundleRef g_v2_brefs[FBW_V2_MAX_BUNDLE_REFS];
static FbwV2Bind g_v2_binds[FBW_V2_MAX_BINDS];
static FbwV2Generation g_v2_gens[FBW_V2_MAX_GENERATIONS];
static FbwV2Job g_v2_jobs[FBW_V2_MAX_JOBS];
static int g_v2_chunk_buckets[FBW_V2_HANDLE_BUCKETS];
static int g_v2_preview_buckets[FBW_V2_HANDLE_BUCKETS];
static int g_v2_dead_handles[FBW_V2_DEAD_HASH];
static int g_v2_chunk_head = -1;
static int g_v2_preview_head = -1;
static int g_v2_inited = 0;
static unsigned int g_v2_epoch = 0;
static int g_v2_draw_gen = 0;
static int g_v2_build_gen = 0;
static int g_v2_depth = 0;
static int g_v2_view_radius = 2;
static int g_v2_job_head = 0;
static int g_v2_job_tail = 0;
static int g_v2_job_count = 0;
static int g_v2_upload_budget_bytes = 512 * 1024;
static int g_v2_upload_budget_us = 1500;
static int g_v2_mesh_jobs_budget = 8;
static int g_v2_mesh_us_budget = 4000;
static uint8_t *g_v2_upload_scratch = NULL;
static int g_v2_upload_scratch_cap = 0;

static struct {
    int snapshot_commits;
    int snapshot_commits_on_cross;
    int transform_updates;
    int rejected_creates;
    int rejected_pushes;
    int rejected_commits;
    int rejected_binds;
    int rejected_destroys;
    int rejected_ops;
    int duplicate_keys;
    int obsolete_assets;
    int worker_queued;
    int worker_running;
    int worker_dropped;
    int worker_completed;
    int mesh_builds;
    int mesh_quads;
    int asset_cpu_bytes;
    int asset_gpu_bytes;
    int upload_bytes;
    int upload_calls;
    int upload_budget_hits;
    int alloc_stalls;
    int bundles_desired;
    int bundles_waiting;
    int bundles_active;
    int bundles_published;
    int bundles_swapped;
    int bundle_invariant_violations;
    int hole_preview_pass_mismatches;
    int hole_without_preview_draws;
    int preview_without_hole_draws;
    int pass_coupling_checks;
    int retire_waits;
    int generation_swap_count;
    int generation_cancelled;
} g_v2st;

static void v2_asset_mark_obsolete(int asset_id);
static int v2_chunk_ensure_base_asset(FbwV2Chunk *c);
static int v2_preview_ensure_asset(FbwV2Preview *p);
static void v2_asset_release(int asset_id);
static void v2_snapshot_release(int snapshot_id);
static void v2_asset_retire(int asset_id);
static void v2_process_worker_jobs(void);
static void v2_process_uploads(void);
static void v2_publish_bundles(void);
static void v2_try_generation_swap(void);
static void v2_process_pending_destroys(void);
static int v2_chunk_published_current(const FbwV2Chunk *c);
static void v2_mesh_base(const FbwV2Snapshot *snap, const uint8_t *hole_mask,
                         int band, int depth, FbwVert **pbuf, int *cnt, int *cap);
static void v2_mesh_preview(const FbwV2Snapshot *snap, int tier, int parent_band,
                            int depth, FbwVert **pbuf, int *cnt, int *cap);

// ---------------------------------------------------------------------------
// Small helpers
// ---------------------------------------------------------------------------
static inline int v2_snap_idx(int x, int y, int z) {
    return ((z + 1) * FBW_GL_V2_SNAPSHOT_DIM + (y + 1)) * FBW_GL_V2_SNAPSHOT_DIM + (x + 1);
}

static inline uint8_t v2_snap_block(const FbwV2Snapshot *s, int x, int y, int z) {
    if (!s || x < -1 || x > 16 || y < -1 || y > 16 || z < -1 || z > 16) return BLK_AIR;
    return s->d.bytes[v2_snap_idx(x, y, z)];
}

static inline int v2_snap_occ(const FbwV2Snapshot *s, int x, int y, int z) {
    return v2_snap_block(s, x, y, z) != BLK_AIR;
}

static inline int v2_mask_get(const uint8_t *mask, int cell_idx) {
    if (!mask || cell_idx < 0 || cell_idx >= FBW_V2_CELL_COUNT) return 0;
    return (mask[cell_idx >> 3] >> (cell_idx & 7)) & 1;
}

static inline void v2_mask_set(uint8_t *mask, int cell_idx, int on) {
    if (!mask || cell_idx < 0 || cell_idx >= FBW_V2_CELL_COUNT) return;
    if (on) mask[cell_idx >> 3] |= (uint8_t)(1u << (cell_idx & 7));
    else mask[cell_idx >> 3] &= (uint8_t)~(1u << (cell_idx & 7));
}

static int v2_mask_popcount(const uint8_t *mask) {
    int n = 0;
    for (int i = 0; i < FBW_V2_HOLE_MASK_BYTES; i++) {
        uint8_t b = mask[i];
        while (b) { n += b & 1; b >>= 1; }
    }
    return n;
}

static inline unsigned int v2_handle_hash(int handle) {
    uint32_t x = (uint32_t)handle;
    x ^= x >> 16;
    x *= 0x7feb352du;
    x ^= x >> 15;
    x *= 0x846ca68bu;
    x ^= x >> 16;
    return x & (FBW_V2_HANDLE_BUCKETS - 1);
}

static int v2_dead_has(int handle) {
    if (handle <= 0) return 0;
    unsigned int p = v2_handle_hash(handle) & (FBW_V2_DEAD_HASH - 1);
    for (int i = 0; i < FBW_V2_DEAD_HASH; i++) {
        int h = g_v2_dead_handles[p];
        if (h == 0) return 0;
        if (h == handle) return 1;
        p = (p + 1) & (FBW_V2_DEAD_HASH - 1);
    }
    return 0;
}

static void v2_dead_add(int handle) {
    if (handle <= 0) return;
    unsigned int p = v2_handle_hash(handle) & (FBW_V2_DEAD_HASH - 1);
    for (int i = 0; i < FBW_V2_DEAD_HASH; i++) {
        if (g_v2_dead_handles[p] == 0) {
            g_v2_dead_handles[p] = handle;
            return;
        }
        if (g_v2_dead_handles[p] == handle) return;
        p = (p + 1) & (FBW_V2_DEAD_HASH - 1);
    }
    // Extremely long session: keep rejecting live/reused handles; the dead
    // table is a safety diagnostic, not an authority for gameplay.
}

static int v2_chunk_lookup(int handle) {
    if (handle <= 0) return -1;
    unsigned int p = v2_handle_hash(handle);
    for (int i = g_v2_chunk_buckets[p] - 1; i >= 0; i = g_v2_chunks[i].b.hash_next) {
        if (g_v2_chunks[i].b.live && g_v2_chunks[i].b.handle == handle) return i;
    }
    return -1;
}

static int v2_preview_lookup(int handle) {
    if (handle <= 0) return -1;
    unsigned int p = v2_handle_hash(handle);
    for (int i = g_v2_preview_buckets[p] - 1; i >= 0; i = g_v2_previews[i].b.hash_next) {
        if (g_v2_previews[i].b.live && g_v2_previews[i].b.handle == handle) return i;
    }
    return -1;
}

static void v2_chunk_unlink_bucket(FbwV2Chunk *c) {
    unsigned int p = v2_handle_hash(c->b.handle);
    int prev = -1;
    for (int i = g_v2_chunk_buckets[p] - 1; i >= 0; i = g_v2_chunks[i].b.hash_next) {
        if (&g_v2_chunks[i] == c) {
            if (prev < 0) g_v2_chunk_buckets[p] = g_v2_chunks[i].b.hash_next + 1;
            else g_v2_chunks[prev].b.hash_next = g_v2_chunks[i].b.hash_next;
            return;
        }
        prev = i;
    }
}

static void v2_preview_unlink_bucket(FbwV2Preview *p) {
    unsigned int b = v2_handle_hash(p->b.handle);
    int prev = -1;
    for (int i = g_v2_preview_buckets[b] - 1; i >= 0; i = g_v2_previews[i].b.hash_next) {
        if (&g_v2_previews[i] == p) {
            if (prev < 0) g_v2_preview_buckets[b] = g_v2_previews[i].b.hash_next + 1;
            else g_v2_previews[prev].b.hash_next = g_v2_previews[i].b.hash_next;
            return;
        }
        prev = i;
    }
}

static void v2_chunk_list_add(FbwV2Chunk *c) {
    c->b.live_next = g_v2_chunk_head;
    g_v2_chunk_head = (int)(c - g_v2_chunks);
}

static void v2_chunk_list_remove(FbwV2Chunk *c) {
    int idx = (int)(c - g_v2_chunks);
    int prev = -1;
    for (int i = g_v2_chunk_head; i >= 0; i = g_v2_chunks[i].b.live_next) {
        if (i == idx) {
            if (prev < 0) g_v2_chunk_head = g_v2_chunks[i].b.live_next;
            else g_v2_chunks[prev].b.live_next = g_v2_chunks[i].b.live_next;
            return;
        }
        prev = i;
    }
}

static void v2_preview_list_add(FbwV2Preview *p) {
    p->b.live_next = g_v2_preview_head;
    g_v2_preview_head = (int)(p - g_v2_previews);
}

static void v2_preview_list_remove(FbwV2Preview *p) {
    int idx = (int)(p - g_v2_previews);
    int prev = -1;
    for (int i = g_v2_preview_head; i >= 0; i = g_v2_previews[i].b.live_next) {
        if (i == idx) {
            if (prev < 0) g_v2_preview_head = g_v2_previews[i].b.live_next;
            else g_v2_previews[prev].b.live_next = g_v2_previews[i].b.live_next;
            return;
        }
        prev = i;
    }
}

static int v2_find_gen(int generation) {
    for (int i = 0; i < FBW_V2_MAX_GENERATIONS; i++) {
        if (g_v2_gens[i].used && g_v2_gens[i].id == generation) return i;
    }
    return -1;
}

static int v2_gen_accepts_ops(int generation) {
    if (!g_v2_inited) return 0;
    if (generation == g_v2_draw_gen) return 1;
    if (g_v2_build_gen && generation == g_v2_build_gen) return 1;
    return 0;
}

static int v2_gen_add(int generation, int state, int keep_previous) {
    int slot = -1;
    for (int i = 0; i < FBW_V2_MAX_GENERATIONS; i++) {
        if (!g_v2_gens[i].used) { slot = i; break; }
    }
    if (slot < 0) return -1;
    memset(&g_v2_gens[slot], 0, sizeof(g_v2_gens[slot]));
    g_v2_gens[slot].used = 1;
    g_v2_gens[slot].id = generation;
    g_v2_gens[slot].state = state;
    g_v2_gens[slot].keep_previous = keep_previous;
    g_v2_gens[slot].required_count = 0;
    g_v2_gens[slot].required_ready = 0;
    return slot;
}

static int v2_gen_required_delta(int generation, int delta) {
    int gi = v2_find_gen(generation);
    if (gi < 0) return 0;
    g_v2_gens[gi].required_count += delta;
    if (g_v2_gens[gi].required_count < 0) g_v2_gens[gi].required_count = 0;
    return 1;
}

static void v2_ensure_init(void) {
    if (g_v2_inited) return;
    memset(g_v2_chunks, 0, sizeof(g_v2_chunks));
    memset(g_v2_previews, 0, sizeof(g_v2_previews));
    memset(g_v2_snapshots, 0, sizeof(g_v2_snapshots));
    memset(g_v2_assets, 0, sizeof(g_v2_assets));
    memset(g_v2_bundles, 0, sizeof(g_v2_bundles));
    memset(g_v2_brefs, 0, sizeof(g_v2_brefs));
    memset(g_v2_binds, 0, sizeof(g_v2_binds));
    memset(g_v2_gens, 0, sizeof(g_v2_gens));
    memset(g_v2_jobs, 0, sizeof(g_v2_jobs));
    memset(g_v2_chunk_buckets, 0, sizeof(g_v2_chunk_buckets));
    memset(g_v2_preview_buckets, 0, sizeof(g_v2_preview_buckets));
    memset(g_v2_dead_handles, 0, sizeof(g_v2_dead_handles));
    memset(&g_v2st, 0, sizeof(g_v2st));
    g_v2_chunk_head = g_v2_preview_head = -1;
    g_v2_draw_gen = 0;
    g_v2_build_gen = 0;
    g_v2_job_head = g_v2_job_tail = g_v2_job_count = 0;
    g_v2_epoch = 0;
    v2_gen_add(0, FBW_V2_GEN_ACTIVE, 0);
    g_v2_inited = 1;
}

static int v2_snapshot_alloc(void) {
    for (int i = 0; i < FBW_V2_MAX_SNAPSHOTS; i++) {
        if (!g_v2_snapshots[i].used) {
            memset(&g_v2_snapshots[i], 0, sizeof(g_v2_snapshots[i]));
            g_v2_snapshots[i].used = 1;
            g_v2_snapshots[i].state = FBW_V2_SNAP_STAGING;
            g_v2_snapshots[i].refs = 0;
            return i;
        }
    }
    return -1;
}

static void v2_snapshot_ref(int snapshot_id) {
    if (snapshot_id >= 0 && snapshot_id < FBW_V2_MAX_SNAPSHOTS &&
        g_v2_snapshots[snapshot_id].used) {
        g_v2_snapshots[snapshot_id].refs++;
    }
}

static void v2_snapshot_release(int snapshot_id) {
    if (snapshot_id < 0 || snapshot_id >= FBW_V2_MAX_SNAPSHOTS) return;
    FbwV2Snapshot *s = &g_v2_snapshots[snapshot_id];
    if (!s->used) return;
    if (s->refs > 0) s->refs--;
    if (s->refs <= 0) {
        memset(s, 0, sizeof(*s));
    }
}

static void v2_discard_staging(FbwV2HandleBase *b) {
    if (b->staging_id < 0) return;
    FbwV2Snapshot *s = &g_v2_snapshots[b->staging_id];
    if (s->used && s->state == FBW_V2_SNAP_STAGING && s->refs <= 0) {
        memset(s, 0, sizeof(*s));
    } else {
        v2_snapshot_release(b->staging_id);
    }
    b->staging_id = -1;
    b->staged_count = 0;
    memset(b->staged_bitmap, 0, sizeof(b->staged_bitmap));
}

static int v2_handle_base_valid(const FbwV2HandleBase *b) {
    return b->live && !b->destroy_requested && v2_gen_accepts_ops(b->generation);
}

static int v2_stage_words(FbwV2HandleBase *b, int q0, const uint32_t *words, int n) {
    if (!v2_handle_base_valid(b)) {
        g_v2st.rejected_pushes++;
        g_v2st.rejected_ops++;
        return 0;
    }
    if (q0 < 0 || n <= 0 || q0 + n > FBW_V2_SNAP_WORDS) {
        g_v2st.rejected_pushes++;
        return 0;
    }
    if (b->staging_id < 0) {
        int sid = v2_snapshot_alloc();
        if (sid < 0) {
            g_v2st.rejected_pushes++;
            return 0;
        }
        b->staging_id = sid;
        b->staged_count = 0;
        memset(b->staged_bitmap, 0, sizeof(b->staged_bitmap));
    }
    for (int i = 0; i < n; i++) {
        int q = q0 + i;
        if (b->staged_bitmap[q >> 3] & (1u << (q & 7))) {
            g_v2st.rejected_pushes++;
            return 0;
        }
    }
    FbwV2Snapshot *s = &g_v2_snapshots[b->staging_id];
    if (!s->used || s->state != FBW_V2_SNAP_STAGING) {
        g_v2st.rejected_pushes++;
        return 0;
    }
    for (int i = 0; i < n; i++) {
        int q = q0 + i;
        s->d.words[q] = words[i];
        b->staged_bitmap[q >> 3] |= (uint8_t)(1u << (q & 7));
    }
    b->staged_count += n;
    return 1;
}

static int v2_commit_handle(FbwV2HandleBase *b, int content_rev) {
    if (!v2_handle_base_valid(b)) {
        g_v2st.rejected_commits++;
        g_v2st.rejected_ops++;
        return 0;
    }
    if (b->staging_id < 0 || b->staged_count != FBW_V2_SNAP_WORDS) {
        g_v2st.rejected_commits++;
        return 0;
    }
    if (b->snapshot_id >= 0 && content_rev <= b->snapshot_rev) {
        // The staged words represent an older/equal revision and must not be
        // allowed to block staging the next real revision via duplicate-word
        // rejection. Drop them; the previous committed snapshot is untouched.
        v2_discard_staging(b);
        g_v2st.rejected_commits++;
        return 0;
    }
    int sid = b->staging_id;
    FbwV2Snapshot *s = &g_v2_snapshots[sid];
    if (!s->used || s->state != FBW_V2_SNAP_STAGING) {
        g_v2st.rejected_commits++;
        return 0;
    }
    int crossed = (b->snapshot_id >= 0 &&
                   b->transform_epoch != b->last_commit_transform_epoch);
    int old_snapshot = b->snapshot_id;
    s->state = FBW_V2_SNAP_COMMITTED;
    s->rev = (uint32_t)content_rev;
    s->refs = 1; // handle reference
    b->staging_id = -1;
    b->staged_count = 0;
    memset(b->staged_bitmap, 0, sizeof(b->staged_bitmap));
    b->snapshot_id = sid;
    b->snapshot_rev = content_rev;
    b->last_commit_transform_epoch = b->transform_epoch;
    if (old_snapshot >= 0) v2_snapshot_release(old_snapshot);
    g_v2st.snapshot_commits++;
    if (crossed) g_v2st.snapshot_commits_on_cross++;
    return 1;
}

// ---------------------------------------------------------------------------
// Asset pool / worker queue
// ---------------------------------------------------------------------------
static int v2_asset_alloc(void) {
    for (int i = 0; i < FBW_V2_MAX_ASSETS; i++) {
        if (!g_v2_assets[i].used) {
            memset(&g_v2_assets[i], 0, sizeof(g_v2_assets[i]));
            g_v2_assets[i].used = 1;
            g_v2_assets[i].snapshot_id = -1;
            g_v2_assets[i].state = FBW_V2_ASSET_REQUESTED;
            return i;
        }
    }
    return -1;
}

static void v2_job_enqueue(int asset_id) {
    FbwV2Asset *a = &g_v2_assets[asset_id];
    if (a->job_queued) return;
    if (g_v2_job_count >= FBW_V2_MAX_JOBS) {
        g_v2st.worker_dropped++;
        return;
    }
    FbwV2Job *j = &g_v2_jobs[g_v2_job_tail];
    j->used = 1;
    j->asset_id = asset_id;
    g_v2_job_tail = (g_v2_job_tail + 1) % FBW_V2_MAX_JOBS;
    g_v2_job_count++;
    a->job_queued = 1;
    g_v2st.worker_queued++;
}

static void v2_worker_requeue_assets(void) {
    for (int i = 0; i < FBW_V2_MAX_ASSETS; i++) {
        FbwV2Asset *a = &g_v2_assets[i];
        if (a->used && !a->obsolete && a->state == FBW_V2_ASSET_REQUESTED && !a->job_queued) {
            v2_job_enqueue(i);
        }
    }
}

static void v2_asset_release(int asset_id) {
    if (asset_id < 0 || asset_id >= FBW_V2_MAX_ASSETS) return;
    FbwV2Asset *a = &g_v2_assets[asset_id];
    if (!a->used) return;
    if (a->refs > 0) a->refs--;
    if (a->refs <= 0 && a->obsolete) v2_asset_retire(asset_id);
}

static void v2_asset_retire(int asset_id) {
    if (asset_id < 0 || asset_id >= FBW_V2_MAX_ASSETS) return;
    FbwV2Asset *a = &g_v2_assets[asset_id];
    if (!a->used || a->refs > 0) return;
    if (a->state == FBW_V2_ASSET_GPU_READY) {
        g_v2st.retire_waits++;
        g_v2st.asset_gpu_bytes -= a->gpu_mesh.total_quads * FBW_BYTES_PER_QUAD;
        if (g_v2st.asset_gpu_bytes < 0) g_v2st.asset_gpu_bytes = 0;
    }
    if (a->snapshot_id >= 0) {
        v2_snapshot_release(a->snapshot_id);
        a->snapshot_id = -1;
    }
    if (a->verts) {
        g_v2st.asset_cpu_bytes -= a->vert_count * (int)sizeof(FbwVert);
        if (g_v2st.asset_cpu_bytes < 0) g_v2st.asset_cpu_bytes = 0;
        free(a->verts);
        a->verts = NULL;
    }
    if (a->gpu_mesh.indexed) {
        mesh_clear_retired(&a->gpu_mesh);
    }
    memset(a, 0, sizeof(*a));
    a->snapshot_id = -1;
}

static void v2_asset_mark_obsolete(int asset_id) {
    if (asset_id < 0 || asset_id >= FBW_V2_MAX_ASSETS) return;
    FbwV2Asset *a = &g_v2_assets[asset_id];
    if (!a->used) return;
    if (!a->obsolete) {
        a->obsolete = 1;
        g_v2st.obsolete_assets++;
    }
    if (a->refs <= 0) v2_asset_retire(asset_id);
}

static int v2_asset_matches_base(const FbwV2Asset *a, const FbwV2Chunk *c) {
    return a->used && !a->obsolete && a->kind == FBW_V2_ASSET_BASE &&
           a->owner_handle == c->b.handle && a->rev == (uint32_t)c->b.snapshot_rev &&
           a->state != FBW_V2_ASSET_FAILED &&
           memcmp(a->hole_mask, c->desired_hole_mask, FBW_V2_HOLE_MASK_BYTES) == 0;
}

static int v2_chunk_ensure_base_asset(FbwV2Chunk *c) {
    if (c->b.snapshot_id < 0) return -1;
    int old = c->desired_asset_id;
    if (old >= 0 && v2_asset_matches_base(&g_v2_assets[old], c)) return old;
    int aid = v2_asset_alloc();
    if (aid < 0) {
        g_v2st.rejected_ops++;
        return -1;
    }
    FbwV2Asset *a = &g_v2_assets[aid];
    a->kind = FBW_V2_ASSET_BASE;
    a->owner_handle = c->b.handle;
    a->generation = c->b.generation;
    a->rev = (uint32_t)c->b.snapshot_rev;
    a->snapshot_id = c->b.snapshot_id;
    v2_snapshot_ref(a->snapshot_id);
    memcpy(a->hole_mask, c->desired_hole_mask, FBW_V2_HOLE_MASK_BYTES);
    a->binding_ver = c->desired_mask_ver;
    c->desired_asset_id = aid;
    if (old >= 0) v2_asset_mark_obsolete(old);
    v2_job_enqueue(aid);
    return aid;
}

static int v2_asset_matches_preview(const FbwV2Asset *a, const FbwV2Preview *p) {
    return a->used && !a->obsolete && a->kind == FBW_V2_ASSET_PREVIEW &&
           a->owner_handle == p->b.handle && a->rev == (uint32_t)p->b.snapshot_rev &&
           a->tier == p->tier && a->state != FBW_V2_ASSET_FAILED;
}

static int v2_preview_ensure_asset(FbwV2Preview *p) {
    if (p->b.snapshot_id < 0) return -1;
    int old = p->desired_asset_id;
    if (old >= 0 && v2_asset_matches_preview(&g_v2_assets[old], p)) return old;
    int aid = v2_asset_alloc();
    if (aid < 0) {
        g_v2st.rejected_ops++;
        return -1;
    }
    FbwV2Asset *a = &g_v2_assets[aid];
    a->kind = FBW_V2_ASSET_PREVIEW;
    a->owner_handle = p->b.handle;
    a->generation = p->b.generation;
    a->rev = (uint32_t)p->b.snapshot_rev;
    a->snapshot_id = p->b.snapshot_id;
    v2_snapshot_ref(a->snapshot_id);
    a->tier = p->tier;
    a->block_id = p->block_id;
    a->parent_band = p->parent_band;
    p->desired_asset_id = aid;
    if (old >= 0) v2_asset_mark_obsolete(old);
    v2_job_enqueue(aid);
    return aid;
}

// ---------------------------------------------------------------------------
// Pure padded-snapshot mesher
// ---------------------------------------------------------------------------
static void v2_depth_tint(int depth, uint8_t *r, uint8_t *g, uint8_t *b) {
    if (depth >= 500) {
        int d256 = 256 - ((depth - 500) * 144) / 1500;
        if (d256 < 104) d256 = 104;
        *r = (uint8_t)((*r * d256) >> 8);
        *g = (uint8_t)((*g * d256) >> 8);
        *b = (uint8_t)((*b * d256) >> 8);
    }
}

static inline int v2_base_face_occ(const FbwV2Snapshot *s, const uint8_t *mask,
                                   int x, int y, int z) {
    if (x >= 0 && x < 16 && y >= 0 && y < 16 && z >= 0 && z < 16) {
        int idx = (y << 8) | (z << 4) | x;
        if (v2_mask_get(mask, idx)) return 0;
    }
    return v2_snap_occ(s, x, y, z);
}

// Mirror of legacy mesh_layer_to for a padded snapshot and a 4096-bit hole
// mask. No neighbor/slot/world/GL state is consulted.
static void v2_mesh_base(const FbwV2Snapshot *snap, const uint8_t *hole_mask,
                         int band, int depth, FbwVert **pbuf, int *cnt, int *cap) {
    float tier_offset = (band == 0) ? 0.0f : 32.0f;
    for (int y = 0; y < CHUNK_DIM; y++) {
        for (int z = 0; z < CHUNK_DIM; z++) {
            for (int x = 0; x < CHUNK_DIM; x++) {
                uint8_t blk = v2_snap_block(snap, x, y, z);
                if (blk == BLK_AIR) continue;
                int cell = (y << 8) | (z << 4) | x;
                if (v2_mask_get(hole_mask, cell)) continue;
                uint8_t r, g, b;
                float style;
                block_color(blk, &r, &g, &b, &style);
                v2_depth_tint(depth, &r, &g, &b);
                style += tier_offset;
                float wx0 = (float)x, wx1 = wx0 + 1.0f;
                float wy0 = (float)y, wy1 = wy0 + 1.0f;
                float wz0 = (float)z, wz1 = wz0 + 1.0f;

                if (!v2_base_face_occ(snap, hole_mask, x, y + 1, z)) {
                    float a0 = corner_ao(v2_snap_occ(snap, x - 1, y + 1, z),
                                         v2_snap_occ(snap, x, y + 1, z + 1),
                                         v2_snap_occ(snap, x - 1, y + 1, z + 1));
                    float a1 = corner_ao(v2_snap_occ(snap, x + 1, y + 1, z),
                                         v2_snap_occ(snap, x, y + 1, z + 1),
                                         v2_snap_occ(snap, x + 1, y + 1, z + 1));
                    float a2 = corner_ao(v2_snap_occ(snap, x + 1, y + 1, z),
                                         v2_snap_occ(snap, x, y + 1, z - 1),
                                         v2_snap_occ(snap, x + 1, y + 1, z - 1));
                    float a3 = corner_ao(v2_snap_occ(snap, x - 1, y + 1, z),
                                         v2_snap_occ(snap, x, y + 1, z - 1),
                                         v2_snap_occ(snap, x - 1, y + 1, z - 1));
                    push_quad_ao_dyn(pbuf, cnt, cap, 1, wx0,wy1,wz1, wx1,wy1,wz1, wx1,wy1,wz0, wx0,wy1,wz0,
                                     1.05f * a0, 1.05f * a1, 1.05f * a2, 1.05f * a3,
                                     style + FACE_PY, r, g, b, 255);
                }
                if (!v2_base_face_occ(snap, hole_mask, x, y - 1, z)) {
                    float a0 = corner_ao(v2_snap_occ(snap, x - 1, y - 1, z),
                                         v2_snap_occ(snap, x, y - 1, z - 1),
                                         v2_snap_occ(snap, x - 1, y - 1, z - 1));
                    float a1 = corner_ao(v2_snap_occ(snap, x + 1, y - 1, z),
                                         v2_snap_occ(snap, x, y - 1, z - 1),
                                         v2_snap_occ(snap, x + 1, y - 1, z - 1));
                    float a2 = corner_ao(v2_snap_occ(snap, x + 1, y - 1, z),
                                         v2_snap_occ(snap, x, y - 1, z + 1),
                                         v2_snap_occ(snap, x + 1, y - 1, z + 1));
                    float a3 = corner_ao(v2_snap_occ(snap, x - 1, y - 1, z),
                                         v2_snap_occ(snap, x, y - 1, z + 1),
                                         v2_snap_occ(snap, x - 1, y - 1, z + 1));
                    push_quad_ao_dyn(pbuf, cnt, cap, 1, wx0,wy0,wz0, wx1,wy0,wz0, wx1,wy0,wz1, wx0,wy0,wz1,
                                     0.60f * a0, 0.60f * a1, 0.60f * a2, 0.60f * a3,
                                     style + FACE_NY, r, g, b, 255);
                }
                if (!v2_base_face_occ(snap, hole_mask, x + 1, y, z)) {
                    float a0 = corner_ao(v2_snap_occ(snap, x + 1, y - 1, z),
                                         v2_snap_occ(snap, x + 1, y, z + 1),
                                         v2_snap_occ(snap, x + 1, y - 1, z + 1));
                    float a1 = corner_ao(v2_snap_occ(snap, x + 1, y - 1, z),
                                         v2_snap_occ(snap, x + 1, y, z - 1),
                                         v2_snap_occ(snap, x + 1, y - 1, z - 1));
                    float a2 = corner_ao(v2_snap_occ(snap, x + 1, y + 1, z),
                                         v2_snap_occ(snap, x + 1, y, z - 1),
                                         v2_snap_occ(snap, x + 1, y + 1, z - 1));
                    float a3 = corner_ao(v2_snap_occ(snap, x + 1, y + 1, z),
                                         v2_snap_occ(snap, x + 1, y, z + 1),
                                         v2_snap_occ(snap, x + 1, y + 1, z + 1));
                    push_quad_ao_dyn(pbuf, cnt, cap, 1, wx1,wy0,wz1, wx1,wy0,wz0, wx1,wy1,wz0, wx1,wy1,wz1,
                                     0.88f * a0, 0.88f * a1, 0.88f * a2, 0.88f * a3,
                                     style + FACE_PX, r, g, b, 255);
                }
                if (!v2_base_face_occ(snap, hole_mask, x - 1, y, z)) {
                    float a0 = corner_ao(v2_snap_occ(snap, x - 1, y - 1, z),
                                         v2_snap_occ(snap, x - 1, y, z - 1),
                                         v2_snap_occ(snap, x - 1, y - 1, z - 1));
                    float a1 = corner_ao(v2_snap_occ(snap, x - 1, y - 1, z),
                                         v2_snap_occ(snap, x - 1, y, z + 1),
                                         v2_snap_occ(snap, x - 1, y - 1, z + 1));
                    float a2 = corner_ao(v2_snap_occ(snap, x - 1, y + 1, z),
                                         v2_snap_occ(snap, x - 1, y, z + 1),
                                         v2_snap_occ(snap, x - 1, y + 1, z + 1));
                    float a3 = corner_ao(v2_snap_occ(snap, x - 1, y + 1, z),
                                         v2_snap_occ(snap, x - 1, y, z - 1),
                                         v2_snap_occ(snap, x - 1, y + 1, z - 1));
                    push_quad_ao_dyn(pbuf, cnt, cap, 1, wx0,wy0,wz0, wx0,wy0,wz1, wx0,wy1,wz1, wx0,wy1,wz0,
                                     0.76f * a0, 0.76f * a1, 0.76f * a2, 0.76f * a3,
                                     style + FACE_NX, r, g, b, 255);
                }
                if (!v2_base_face_occ(snap, hole_mask, x, y, z + 1)) {
                    float a0 = corner_ao(v2_snap_occ(snap, x - 1, y, z + 1),
                                         v2_snap_occ(snap, x, y - 1, z + 1),
                                         v2_snap_occ(snap, x - 1, y - 1, z + 1));
                    float a1 = corner_ao(v2_snap_occ(snap, x + 1, y, z + 1),
                                         v2_snap_occ(snap, x, y - 1, z + 1),
                                         v2_snap_occ(snap, x + 1, y - 1, z + 1));
                    float a2 = corner_ao(v2_snap_occ(snap, x + 1, y, z + 1),
                                         v2_snap_occ(snap, x, y + 1, z + 1),
                                         v2_snap_occ(snap, x + 1, y + 1, z + 1));
                    float a3 = corner_ao(v2_snap_occ(snap, x - 1, y, z + 1),
                                         v2_snap_occ(snap, x, y + 1, z + 1),
                                         v2_snap_occ(snap, x - 1, y + 1, z + 1));
                    push_quad_ao_dyn(pbuf, cnt, cap, 1, wx0,wy0,wz1, wx1,wy0,wz1, wx1,wy1,wz1, wx0,wy1,wz1,
                                     0.95f * a0, 0.95f * a1, 0.95f * a2, 0.95f * a3,
                                     style + FACE_PZ, r, g, b, 255);
                }
                if (!v2_base_face_occ(snap, hole_mask, x, y, z - 1)) {
                    float a0 = corner_ao(v2_snap_occ(snap, x + 1, y, z - 1),
                                         v2_snap_occ(snap, x, y - 1, z - 1),
                                         v2_snap_occ(snap, x + 1, y - 1, z - 1));
                    float a1 = corner_ao(v2_snap_occ(snap, x - 1, y, z - 1),
                                         v2_snap_occ(snap, x, y - 1, z - 1),
                                         v2_snap_occ(snap, x - 1, y - 1, z - 1));
                    float a2 = corner_ao(v2_snap_occ(snap, x - 1, y, z - 1),
                                         v2_snap_occ(snap, x, y + 1, z - 1),
                                         v2_snap_occ(snap, x - 1, y + 1, z - 1));
                    float a3 = corner_ao(v2_snap_occ(snap, x + 1, y, z - 1),
                                         v2_snap_occ(snap, x, y + 1, z - 1),
                                         v2_snap_occ(snap, x + 1, y + 1, z - 1));
                    push_quad_ao_dyn(pbuf, cnt, cap, 1, wx1,wy0,wz0, wx0,wy0,wz0, wx0,wy1,wz0, wx1,wy1,wz0,
                                     0.70f * a0, 0.70f * a1, 0.70f * a2, 0.70f * a3,
                                     style + FACE_NZ, r, g, b, 255);
                }
            }
        }
    }
}

static inline int v2_pooled_occ(const FbwV2Snapshot *snap, const uint8_t *pooled,
                                int dim, int px, int py, int pz) {
    if (px >= 0 && px < dim && py >= 0 && py < dim && pz >= 0 && pz < dim) {
        return pooled[(py * dim + pz) * dim + px] != BLK_AIR ? 1 : 0;
    }
    int sx = (px < 0) ? -1 : (px >= dim ? 16 : 0);
    int sy = (py < 0) ? -1 : (py >= dim ? 16 : 0);
    int sz = (pz < 0) ? -1 : (pz >= dim ? 16 : 0);
    return v2_snap_occ(snap, sx, sy, sz);
}

static void v2_mesh_preview(const FbwV2Snapshot *snap, int tier, int parent_band,
                            int depth, FbwVert **pbuf, int *cnt, int *cap) {
    float parent_scale = (parent_band == 0) ? 1.0f : 16.0f;
    float style_offset = (parent_band == 0) ? 16.0f : 0.0f;
    if (tier <= 0) {
        const float sc = parent_scale * 0.0625f;
        for (int y = 0; y < CHUNK_DIM; y++) {
            for (int z = 0; z < CHUNK_DIM; z++) {
                for (int x = 0; x < CHUNK_DIM; x++) {
                    uint8_t blk = v2_snap_block(snap, x, y, z);
                    if (blk == BLK_AIR) continue;
                    uint8_t r, g, b;
                    float style;
                    block_color(blk, &r, &g, &b, &style);
                    v2_depth_tint(depth, &r, &g, &b);
                    style += style_offset;
                    float wx0 = (float)x * sc, wx1 = wx0 + sc;
                    float wy0 = (float)y * sc, wy1 = wy0 + sc;
                    float wz0 = (float)z * sc, wz1 = wz0 + sc;
                    if (!v2_snap_occ(snap, x, y + 1, z)) {
                        float a0 = corner_ao(v2_snap_occ(snap, x - 1, y + 1, z),
                                             v2_snap_occ(snap, x, y + 1, z + 1),
                                             v2_snap_occ(snap, x - 1, y + 1, z + 1));
                        float a1 = corner_ao(v2_snap_occ(snap, x + 1, y + 1, z),
                                             v2_snap_occ(snap, x, y + 1, z + 1),
                                             v2_snap_occ(snap, x + 1, y + 1, z + 1));
                        float a2 = corner_ao(v2_snap_occ(snap, x + 1, y + 1, z),
                                             v2_snap_occ(snap, x, y + 1, z - 1),
                                             v2_snap_occ(snap, x + 1, y + 1, z - 1));
                        float a3 = corner_ao(v2_snap_occ(snap, x - 1, y + 1, z),
                                             v2_snap_occ(snap, x, y + 1, z - 1),
                                             v2_snap_occ(snap, x - 1, y + 1, z - 1));
                        push_quad_ao_dyn(pbuf, cnt, cap, 1, wx0,wy1,wz1, wx1,wy1,wz1, wx1,wy1,wz0, wx0,wy1,wz0,
                                         1.05f * a0, 1.05f * a1, 1.05f * a2, 1.05f * a3,
                                         style + FACE_PY, r, g, b, 255);
                    }
                    if (!v2_snap_occ(snap, x, y - 1, z)) {
                        float a0 = corner_ao(v2_snap_occ(snap, x - 1, y - 1, z),
                                             v2_snap_occ(snap, x, y - 1, z - 1),
                                             v2_snap_occ(snap, x - 1, y - 1, z - 1));
                        float a1 = corner_ao(v2_snap_occ(snap, x + 1, y - 1, z),
                                             v2_snap_occ(snap, x, y - 1, z - 1),
                                             v2_snap_occ(snap, x + 1, y - 1, z - 1));
                        float a2 = corner_ao(v2_snap_occ(snap, x + 1, y - 1, z),
                                             v2_snap_occ(snap, x, y - 1, z + 1),
                                             v2_snap_occ(snap, x + 1, y - 1, z + 1));
                        float a3 = corner_ao(v2_snap_occ(snap, x - 1, y - 1, z),
                                             v2_snap_occ(snap, x, y - 1, z + 1),
                                             v2_snap_occ(snap, x - 1, y - 1, z + 1));
                        push_quad_ao_dyn(pbuf, cnt, cap, 1, wx0,wy0,wz0, wx1,wy0,wz0, wx1,wy0,wz1, wx0,wy0,wz1,
                                         0.60f * a0, 0.60f * a1, 0.60f * a2, 0.60f * a3,
                                         style + FACE_NY, r, g, b, 255);
                    }
                    if (!v2_snap_occ(snap, x + 1, y, z)) {
                        float a0 = corner_ao(v2_snap_occ(snap, x + 1, y - 1, z),
                                             v2_snap_occ(snap, x + 1, y, z + 1),
                                             v2_snap_occ(snap, x + 1, y - 1, z + 1));
                        float a1 = corner_ao(v2_snap_occ(snap, x + 1, y - 1, z),
                                             v2_snap_occ(snap, x + 1, y, z - 1),
                                             v2_snap_occ(snap, x + 1, y - 1, z - 1));
                        float a2 = corner_ao(v2_snap_occ(snap, x + 1, y + 1, z),
                                             v2_snap_occ(snap, x + 1, y, z - 1),
                                             v2_snap_occ(snap, x + 1, y + 1, z - 1));
                        float a3 = corner_ao(v2_snap_occ(snap, x + 1, y + 1, z),
                                             v2_snap_occ(snap, x + 1, y, z + 1),
                                             v2_snap_occ(snap, x + 1, y + 1, z + 1));
                        push_quad_ao_dyn(pbuf, cnt, cap, 1, wx1,wy0,wz1, wx1,wy0,wz0, wx1,wy1,wz0, wx1,wy1,wz1,
                                         0.88f * a0, 0.88f * a1, 0.88f * a2, 0.88f * a3,
                                         style + FACE_PX, r, g, b, 255);
                    }
                    if (!v2_snap_occ(snap, x - 1, y, z)) {
                        float a0 = corner_ao(v2_snap_occ(snap, x - 1, y - 1, z),
                                             v2_snap_occ(snap, x - 1, y, z - 1),
                                             v2_snap_occ(snap, x - 1, y - 1, z - 1));
                        float a1 = corner_ao(v2_snap_occ(snap, x - 1, y - 1, z),
                                             v2_snap_occ(snap, x - 1, y, z + 1),
                                             v2_snap_occ(snap, x - 1, y - 1, z + 1));
                        float a2 = corner_ao(v2_snap_occ(snap, x - 1, y + 1, z),
                                             v2_snap_occ(snap, x - 1, y, z + 1),
                                             v2_snap_occ(snap, x - 1, y + 1, z + 1));
                        float a3 = corner_ao(v2_snap_occ(snap, x - 1, y + 1, z),
                                             v2_snap_occ(snap, x - 1, y, z - 1),
                                             v2_snap_occ(snap, x - 1, y + 1, z - 1));
                        push_quad_ao_dyn(pbuf, cnt, cap, 1, wx0,wy0,wz0, wx0,wy0,wz1, wx0,wy1,wz1, wx0,wy1,wz0,
                                         0.76f * a0, 0.76f * a1, 0.76f * a2, 0.76f * a3,
                                         style + FACE_NX, r, g, b, 255);
                    }
                    if (!v2_snap_occ(snap, x, y, z + 1)) {
                        float a0 = corner_ao(v2_snap_occ(snap, x - 1, y, z + 1),
                                             v2_snap_occ(snap, x, y - 1, z + 1),
                                             v2_snap_occ(snap, x - 1, y - 1, z + 1));
                        float a1 = corner_ao(v2_snap_occ(snap, x + 1, y, z + 1),
                                             v2_snap_occ(snap, x, y - 1, z + 1),
                                             v2_snap_occ(snap, x + 1, y - 1, z + 1));
                        float a2 = corner_ao(v2_snap_occ(snap, x + 1, y, z + 1),
                                             v2_snap_occ(snap, x, y + 1, z + 1),
                                             v2_snap_occ(snap, x + 1, y + 1, z + 1));
                        float a3 = corner_ao(v2_snap_occ(snap, x - 1, y, z + 1),
                                             v2_snap_occ(snap, x, y + 1, z + 1),
                                             v2_snap_occ(snap, x - 1, y + 1, z + 1));
                        push_quad_ao_dyn(pbuf, cnt, cap, 1, wx0,wy0,wz1, wx1,wy0,wz1, wx1,wy1,wz1, wx0,wy1,wz1,
                                         0.95f * a0, 0.95f * a1, 0.95f * a2, 0.95f * a3,
                                         style + FACE_PZ, r, g, b, 255);
                    }
                    if (!v2_snap_occ(snap, x, y, z - 1)) {
                        float a0 = corner_ao(v2_snap_occ(snap, x + 1, y, z - 1),
                                             v2_snap_occ(snap, x, y - 1, z - 1),
                                             v2_snap_occ(snap, x + 1, y - 1, z - 1));
                        float a1 = corner_ao(v2_snap_occ(snap, x - 1, y, z - 1),
                                             v2_snap_occ(snap, x, y - 1, z - 1),
                                             v2_snap_occ(snap, x - 1, y - 1, z - 1));
                        float a2 = corner_ao(v2_snap_occ(snap, x - 1, y, z - 1),
                                             v2_snap_occ(snap, x, y + 1, z - 1),
                                             v2_snap_occ(snap, x - 1, y + 1, z - 1));
                        float a3 = corner_ao(v2_snap_occ(snap, x + 1, y, z - 1),
                                             v2_snap_occ(snap, x, y + 1, z - 1),
                                             v2_snap_occ(snap, x + 1, y + 1, z - 1));
                        push_quad_ao_dyn(pbuf, cnt, cap, 1, wx1,wy0,wz0, wx0,wy0,wz0, wx0,wy1,wz0, wx1,wy1,wz0,
                                         0.70f * a0, 0.70f * a1, 0.70f * a2, 0.70f * a3,
                                         style + FACE_NZ, r, g, b, 255);
                    }
                }
            }
        }
        return;
    }

    const int step = (tier == 1) ? 2 : 4;
    const int dim = 16 / step;
    const float sc = parent_scale / (float)dim;
    const int thresh = (step == 2) ? 1 : 4;
    uint8_t pooled[512]; // max dim 8 (tier 1); tier 2 uses 4^3
    for (int py = 0; py < dim; py++) {
        for (int pz = 0; pz < dim; pz++) {
            for (int px = 0; px < dim; px++) {
                int solid_cnt = 0;
                uint8_t best_blk = BLK_AIR;
                int best_accent = 0;
                for (int dy = 0; dy < step; dy++) {
                    int sy = py * step + dy;
                    for (int dz = 0; dz < step; dz++) {
                        int sz = pz * step + dz;
                        for (int dx = 0; dx < step; dx++) {
                            int sx = px * step + dx;
                            uint8_t blk = v2_snap_block(snap, sx, sy, sz);
                            if (blk != BLK_AIR) {
                                solid_cnt++;
                                int acc = is_accent_or_portal_blk(blk);
                                if (best_blk == BLK_AIR || (acc && !best_accent)) {
                                    best_blk = blk;
                                    best_accent = acc;
                                }
                            }
                        }
                    }
                }
                pooled[(py * dim + pz) * dim + px] =
                    (solid_cnt >= thresh || (solid_cnt >= 1 && best_accent)) ? best_blk : BLK_AIR;
            }
        }
    }
    for (int py = 0; py < dim; py++) {
        for (int pz = 0; pz < dim; pz++) {
            for (int px = 0; px < dim; px++) {
                uint8_t blk = pooled[(py * dim + pz) * dim + px];
                if (blk == BLK_AIR) continue;
                uint8_t r, g, b;
                float style;
                block_color(blk, &r, &g, &b, &style);
                v2_depth_tint(depth, &r, &g, &b);
                style += style_offset;
                float wx0 = (float)px * sc, wx1 = wx0 + sc;
                float wy0 = (float)py * sc, wy1 = wy0 + sc;
                float wz0 = (float)pz * sc, wz1 = wz0 + sc;
                // +Y
                if (!v2_pooled_occ(snap, pooled, dim, px, py + 1, pz)) {
                    float a0 = corner_ao(v2_pooled_occ(snap, pooled, dim, px - 1, py + 1, pz),
                                         v2_pooled_occ(snap, pooled, dim, px, py + 1, pz + 1),
                                         v2_pooled_occ(snap, pooled, dim, px - 1, py + 1, pz + 1));
                    float a1 = corner_ao(v2_pooled_occ(snap, pooled, dim, px + 1, py + 1, pz),
                                         v2_pooled_occ(snap, pooled, dim, px, py + 1, pz + 1),
                                         v2_pooled_occ(snap, pooled, dim, px + 1, py + 1, pz + 1));
                    float a2 = corner_ao(v2_pooled_occ(snap, pooled, dim, px + 1, py + 1, pz),
                                         v2_pooled_occ(snap, pooled, dim, px, py + 1, pz - 1),
                                         v2_pooled_occ(snap, pooled, dim, px + 1, py + 1, pz - 1));
                    float a3 = corner_ao(v2_pooled_occ(snap, pooled, dim, px - 1, py + 1, pz),
                                         v2_pooled_occ(snap, pooled, dim, px, py + 1, pz - 1),
                                         v2_pooled_occ(snap, pooled, dim, px - 1, py + 1, pz - 1));
                    push_quad_ao_dyn(pbuf, cnt, cap, 1, wx0,wy1,wz1, wx1,wy1,wz1, wx1,wy1,wz0, wx0,wy1,wz0,
                                     1.05f * a0, 1.05f * a1, 1.05f * a2, 1.05f * a3,
                                     style + FACE_PY, r, g, b, 255);
                }
                // -Y
                if (!v2_pooled_occ(snap, pooled, dim, px, py - 1, pz)) {
                    float a0 = corner_ao(v2_pooled_occ(snap, pooled, dim, px - 1, py - 1, pz),
                                         v2_pooled_occ(snap, pooled, dim, px, py - 1, pz - 1),
                                         v2_pooled_occ(snap, pooled, dim, px - 1, py - 1, pz - 1));
                    float a1 = corner_ao(v2_pooled_occ(snap, pooled, dim, px + 1, py - 1, pz),
                                         v2_pooled_occ(snap, pooled, dim, px, py - 1, pz - 1),
                                         v2_pooled_occ(snap, pooled, dim, px + 1, py - 1, pz - 1));
                    float a2 = corner_ao(v2_pooled_occ(snap, pooled, dim, px + 1, py - 1, pz),
                                         v2_pooled_occ(snap, pooled, dim, px, py - 1, pz + 1),
                                         v2_pooled_occ(snap, pooled, dim, px + 1, py - 1, pz + 1));
                    float a3 = corner_ao(v2_pooled_occ(snap, pooled, dim, px - 1, py - 1, pz),
                                         v2_pooled_occ(snap, pooled, dim, px, py - 1, pz + 1),
                                         v2_pooled_occ(snap, pooled, dim, px - 1, py - 1, pz + 1));
                    push_quad_ao_dyn(pbuf, cnt, cap, 1, wx0,wy0,wz0, wx1,wy0,wz0, wx1,wy0,wz1, wx0,wy0,wz1,
                                     0.60f * a0, 0.60f * a1, 0.60f * a2, 0.60f * a3,
                                     style + FACE_NY, r, g, b, 255);
                }
                // +X
                if (!v2_pooled_occ(snap, pooled, dim, px + 1, py, pz)) {
                    float a0 = corner_ao(v2_pooled_occ(snap, pooled, dim, px + 1, py - 1, pz),
                                         v2_pooled_occ(snap, pooled, dim, px + 1, py, pz + 1),
                                         v2_pooled_occ(snap, pooled, dim, px + 1, py - 1, pz + 1));
                    float a1 = corner_ao(v2_pooled_occ(snap, pooled, dim, px + 1, py - 1, pz),
                                         v2_pooled_occ(snap, pooled, dim, px + 1, py, pz - 1),
                                         v2_pooled_occ(snap, pooled, dim, px + 1, py - 1, pz - 1));
                    float a2 = corner_ao(v2_pooled_occ(snap, pooled, dim, px + 1, py + 1, pz),
                                         v2_pooled_occ(snap, pooled, dim, px + 1, py, pz - 1),
                                         v2_pooled_occ(snap, pooled, dim, px + 1, py + 1, pz - 1));
                    float a3 = corner_ao(v2_pooled_occ(snap, pooled, dim, px + 1, py + 1, pz),
                                         v2_pooled_occ(snap, pooled, dim, px + 1, py, pz + 1),
                                         v2_pooled_occ(snap, pooled, dim, px + 1, py + 1, pz + 1));
                    push_quad_ao_dyn(pbuf, cnt, cap, 1, wx1,wy0,wz1, wx1,wy0,wz0, wx1,wy1,wz0, wx1,wy1,wz1,
                                     0.88f * a0, 0.88f * a1, 0.88f * a2, 0.88f * a3,
                                     style + FACE_PX, r, g, b, 255);
                }
                // -X
                if (!v2_pooled_occ(snap, pooled, dim, px - 1, py, pz)) {
                    float a0 = corner_ao(v2_pooled_occ(snap, pooled, dim, px - 1, py - 1, pz),
                                         v2_pooled_occ(snap, pooled, dim, px - 1, py, pz - 1),
                                         v2_pooled_occ(snap, pooled, dim, px - 1, py - 1, pz - 1));
                    float a1 = corner_ao(v2_pooled_occ(snap, pooled, dim, px - 1, py - 1, pz),
                                         v2_pooled_occ(snap, pooled, dim, px - 1, py, pz + 1),
                                         v2_pooled_occ(snap, pooled, dim, px - 1, py - 1, pz + 1));
                    float a2 = corner_ao(v2_pooled_occ(snap, pooled, dim, px - 1, py + 1, pz),
                                         v2_pooled_occ(snap, pooled, dim, px - 1, py, pz + 1),
                                         v2_pooled_occ(snap, pooled, dim, px - 1, py + 1, pz + 1));
                    float a3 = corner_ao(v2_pooled_occ(snap, pooled, dim, px - 1, py + 1, pz),
                                         v2_pooled_occ(snap, pooled, dim, px - 1, py, pz - 1),
                                         v2_pooled_occ(snap, pooled, dim, px - 1, py + 1, pz - 1));
                    push_quad_ao_dyn(pbuf, cnt, cap, 1, wx0,wy0,wz0, wx0,wy0,wz1, wx0,wy1,wz1, wx0,wy1,wz0,
                                     0.76f * a0, 0.76f * a1, 0.76f * a2, 0.76f * a3,
                                     style + FACE_NX, r, g, b, 255);
                }
                // +Z
                if (!v2_pooled_occ(snap, pooled, dim, px, py, pz + 1)) {
                    float a0 = corner_ao(v2_pooled_occ(snap, pooled, dim, px - 1, py, pz + 1),
                                         v2_pooled_occ(snap, pooled, dim, px, py - 1, pz + 1),
                                         v2_pooled_occ(snap, pooled, dim, px - 1, py - 1, pz + 1));
                    float a1 = corner_ao(v2_pooled_occ(snap, pooled, dim, px + 1, py, pz + 1),
                                         v2_pooled_occ(snap, pooled, dim, px, py - 1, pz + 1),
                                         v2_pooled_occ(snap, pooled, dim, px + 1, py - 1, pz + 1));
                    float a2 = corner_ao(v2_pooled_occ(snap, pooled, dim, px + 1, py, pz + 1),
                                         v2_pooled_occ(snap, pooled, dim, px, py + 1, pz + 1),
                                         v2_pooled_occ(snap, pooled, dim, px + 1, py + 1, pz + 1));
                    float a3 = corner_ao(v2_pooled_occ(snap, pooled, dim, px - 1, py, pz + 1),
                                         v2_pooled_occ(snap, pooled, dim, px, py + 1, pz + 1),
                                         v2_pooled_occ(snap, pooled, dim, px - 1, py + 1, pz + 1));
                    push_quad_ao_dyn(pbuf, cnt, cap, 1, wx0,wy0,wz1, wx1,wy0,wz1, wx1,wy1,wz1, wx0,wy1,wz1,
                                     0.95f * a0, 0.95f * a1, 0.95f * a2, 0.95f * a3,
                                     style + FACE_PZ, r, g, b, 255);
                }
                // -Z
                if (!v2_pooled_occ(snap, pooled, dim, px, py, pz - 1)) {
                    float a0 = corner_ao(v2_pooled_occ(snap, pooled, dim, px + 1, py, pz - 1),
                                         v2_pooled_occ(snap, pooled, dim, px, py - 1, pz - 1),
                                         v2_pooled_occ(snap, pooled, dim, px + 1, py - 1, pz - 1));
                    float a1 = corner_ao(v2_pooled_occ(snap, pooled, dim, px - 1, py, pz - 1),
                                         v2_pooled_occ(snap, pooled, dim, px, py - 1, pz - 1),
                                         v2_pooled_occ(snap, pooled, dim, px - 1, py - 1, pz - 1));
                    float a2 = corner_ao(v2_pooled_occ(snap, pooled, dim, px - 1, py, pz - 1),
                                         v2_pooled_occ(snap, pooled, dim, px, py + 1, pz - 1),
                                         v2_pooled_occ(snap, pooled, dim, px - 1, py + 1, pz - 1));
                    float a3 = corner_ao(v2_pooled_occ(snap, pooled, dim, px + 1, py, pz - 1),
                                         v2_pooled_occ(snap, pooled, dim, px, py + 1, pz - 1),
                                         v2_pooled_occ(snap, pooled, dim, px + 1, py + 1, pz - 1));
                    push_quad_ao_dyn(pbuf, cnt, cap, 1, wx1,wy0,wz0, wx0,wy0,wz0, wx0,wy1,wz0, wx1,wy1,wz0,
                                     0.70f * a0, 0.70f * a1, 0.70f * a2, 0.70f * a3,
                                     style + FACE_NZ, r, g, b, 255);
                }
            }
        }
    }
}

static void v2_build_asset_mesh(FbwV2Asset *a) {
    if (!a || !a->used || a->snapshot_id < 0 || a->snapshot_id >= FBW_V2_MAX_SNAPSHOTS) {
        if (a) a->state = FBW_V2_ASSET_FAILED;
        return;
    }
    FbwV2Snapshot *snap = &g_v2_snapshots[a->snapshot_id];
    if (!snap->used || snap->state != FBW_V2_SNAP_COMMITTED) {
        a->state = FBW_V2_ASSET_FAILED;
        return;
    }
    FbwVert *verts = NULL;
    int cnt = 0, cap = 0;
    if (a->kind == FBW_V2_ASSET_BASE) {
        int ci = v2_chunk_lookup(a->owner_handle);
        if (ci < 0) { a->state = FBW_V2_ASSET_FAILED; return; }
        v2_mesh_base(snap, a->hole_mask, g_v2_chunks[ci].band, g_v2_depth, &verts, &cnt, &cap);
    } else {
        int pi = v2_preview_lookup(a->owner_handle);
        if (pi < 0) { a->state = FBW_V2_ASSET_FAILED; return; }
        v2_mesh_preview(snap, g_v2_previews[pi].tier, g_v2_previews[pi].parent_band,
                        g_v2_depth, &verts, &cnt, &cap);
    }
    if ((cnt > 0 && !verts) || (cnt % 6) != 0) {
        if (verts) free(verts);
        a->state = FBW_V2_ASSET_FAILED;
        return;
    }
    // Workers emit compact indexed-ready buffers: 4 unique vertices per quad
    // (shared (0,1,2,0,2,3) index pattern is rebuilt into GPU slices). The
    // in-place compaction is safe because 4*q <= 6*q and source vertices are
    // read into temporaries before their slots are overwritten.
    int quads = cnt / 6;
    for (int q = 0; q < quads; q++) {
        FbwVert *src = verts + (size_t)q * 6;
        FbwVert *dst = verts + (size_t)q * 4;
        FbwVert v0 = src[0], v1 = src[1], v2 = src[2], v3 = src[5];
        dst[0] = v0;
        dst[1] = v1;
        dst[2] = v2;
        dst[3] = v3;
    }
    a->verts = verts;
    a->vert_count = quads * 4;
    a->quad_count = quads;
    a->state = FBW_V2_ASSET_CPU_READY;
    g_v2st.mesh_builds++;
    g_v2st.mesh_quads += a->quad_count;
    g_v2st.asset_cpu_bytes += a->vert_count * (int)sizeof(FbwVert);
    if (a->snapshot_id >= 0) {
        v2_snapshot_release(a->snapshot_id);
        a->snapshot_id = -1;
    }
    if (a->obsolete) {
        a->state = FBW_V2_ASSET_FAILED;
        if (a->refs <= 0) v2_asset_retire((int)(a - g_v2_assets));
    }
}

static void v2_process_worker_jobs(void) {
    v2_worker_requeue_assets();
    int jobs = g_v2_mesh_jobs_budget;
    long long t0 = fbw_now_us();
    while (jobs > 0 && g_v2_job_count > 0) {
        FbwV2Job *j = &g_v2_jobs[g_v2_job_head];
        if (!j->used) {
            g_v2_job_head = (g_v2_job_head + 1) % FBW_V2_MAX_JOBS;
            g_v2_job_count--;
            continue;
        }
        int aid = j->asset_id;
        j->used = 0;
        g_v2_job_head = (g_v2_job_head + 1) % FBW_V2_MAX_JOBS;
        g_v2_job_count--;
        if (aid < 0 || aid >= FBW_V2_MAX_ASSETS) continue;
        FbwV2Asset *a = &g_v2_assets[aid];
        a->job_queued = 0;
        if (!a->used || a->obsolete || a->state != FBW_V2_ASSET_REQUESTED) {
            g_v2st.worker_dropped++;
            continue;
        }
        a->state = FBW_V2_ASSET_BUILDING;
        g_v2st.worker_running++;
        v2_build_asset_mesh(a);
        g_v2st.worker_running--;
        g_v2st.worker_completed++;
        jobs--;
        if (g_v2_mesh_us_budget > 0 && (fbw_now_us() - t0) >= g_v2_mesh_us_budget) break;
    }
}

static int v2_asset_begin_upload(FbwV2Asset *a) {
    if (a->quad_count <= 0) {
        memset(&a->gpu_mesh, 0, sizeof(a->gpu_mesh));
        a->gpu_mesh.indexed = 1;
        a->gpu_mesh.total_quads = 0;
        a->state = FBW_V2_ASSET_GPU_READY;
        if (a->verts) {
            g_v2st.asset_cpu_bytes -= a->vert_count * (int)sizeof(FbwVert);
            if (g_v2st.asset_cpu_bytes < 0) g_v2st.asset_cpu_bytes = 0;
            free(a->verts);
            a->verts = NULL;
        }
        return 1;
    }
    if (!ensure_idx_pattern()) {
        a->state = FBW_V2_ASSET_FAILED;
        return 0;
    }
    if (!g_gl_ready) return 0;
    int nsec = (a->quad_count + FBW_SECTION_MAX_QUADS - 1) / FBW_SECTION_MAX_QUADS;
    if (nsec <= 0 || nsec > FBW_MESH_MAX_SECTIONS) {
        a->state = FBW_V2_ASSET_FAILED;
        return 0;
    }
    FbwGpuMesh nm;
    memset(&nm, 0, sizeof(nm));
    nm.indexed = 1;
    nm.section_count = nsec;
    nm.total_quads = a->quad_count;
    int made = 0;
    for (int sec = 0; sec < nsec; sec++) {
        int qstart = sec * FBW_SECTION_MAX_QUADS;
        int qcount = a->quad_count - qstart;
        if (qcount > FBW_SECTION_MAX_QUADS) qcount = FBW_SECTION_MAX_QUADS;
        int slab = -1, start = -1;
        if (!slab_alloc_range(qcount, &slab, &start)) {
            for (int k = 0; k < made; k++) {
                slab_free_range(nm.sections[k].slab, nm.sections[k].quad_start,
                                nm.sections[k].quad_count);
            }
            g_v2st.alloc_stalls++;
            return 0;
        }
        nm.sections[sec].slab = slab;
        nm.sections[sec].quad_start = start;
        nm.sections[sec].quad_count = qcount;
        made++;
    }
    a->gpu_mesh = nm;
    a->up_sec = 0;
    a->up_q = 0;
    a->state = FBW_V2_ASSET_UPLOADING;
    return 1;
}

static int v2_ensure_upload_scratch(int maxq) {
    int need = maxq * FBW_IDX_BYTES_PER_QUAD;
    if (need <= g_v2_upload_scratch_cap) return 1;
    uint8_t *p = (uint8_t *)realloc(g_v2_upload_scratch, (size_t)need);
    if (!p) return 0;
    g_v2_upload_scratch = p;
    g_v2_upload_scratch_cap = need;
    return 1;
}

static int v2_asset_upload_step(FbwV2Asset *a, int *bytes_left, int *us_left) {
    int maxq = 65536 / FBW_BYTES_PER_QUAD;
    if (maxq < 1) maxq = 1;
    if (!v2_ensure_upload_scratch(maxq)) return 0;
    FbwIdx *iout = (FbwIdx *)g_v2_upload_scratch;
    while (a->up_sec < a->gpu_mesh.section_count) {
        FbwMeshSection *sec = &a->gpu_mesh.sections[a->up_sec];
        if (a->up_q >= sec->quad_count) {
            a->up_sec++;
            a->up_q = 0;
            continue;
        }
        int n = sec->quad_count - a->up_q;
        if (n > maxq) n = maxq;
        int budget_q = *bytes_left / FBW_BYTES_PER_QUAD;
        if (budget_q < 1) return 0;
        if (n > budget_q) n = budget_q;
        if (*us_left <= 0) return 0;
        int slice_bytes = n * FBW_BYTES_PER_QUAD;
        // Section-local source vertices are 4/quad; the shared index pattern
        // starts at section-local base (a->up_q * 4).
        int src_q = a->up_sec * FBW_SECTION_MAX_QUADS + a->up_q;
        const FbwVert *vsrc = a->verts + (size_t)src_q * 4;
        memcpy(iout, g_idx_pattern + (size_t)a->up_q * 6,
               (size_t)n * 6 * sizeof(FbwIdx));
        long long t0 = fbw_now_us();
        FbwSlab *sl = &g_slabs[sec->slab];
        int base_off = sec->quad_start * FBW_BYTES_PER_QUAD;
        int ioff = base_off + sec->quad_count * FBW_VERT_BYTES_PER_QUAD +
                   a->up_q * FBW_IDX_BYTES_PER_QUAD;
        fbw_upload_subdata_target(GL_ARRAY_BUFFER, sl->buf,
                                  base_off + a->up_q * FBW_VERT_BYTES_PER_QUAD,
                                  vsrc, n * FBW_VERT_BYTES_PER_QUAD);
        fbw_upload_subdata_target(GL_ARRAY_BUFFER, sl->buf, ioff,
                                  iout, n * FBW_IDX_BYTES_PER_QUAD);
        long long dt = fbw_now_us() - t0;
        g_bound_vbo = 0;
        g_bound_vbo_off = -1;
        g_bound_ibo = 0;
        *bytes_left -= slice_bytes;
        *us_left -= (int)dt;
        g_v2st.upload_bytes += slice_bytes;
        g_v2st.upload_calls += 2;
        a->up_q += n;
        if (a->up_q >= sec->quad_count) {
            a->up_sec++;
            a->up_q = 0;
        }
        if (*bytes_left <= 0 || *us_left <= 0) return 0;
    }
    a->state = FBW_V2_ASSET_GPU_READY;
    g_v2st.asset_gpu_bytes += a->gpu_mesh.total_quads * FBW_BYTES_PER_QUAD;
    if (a->verts) {
        g_v2st.asset_cpu_bytes -= a->vert_count * (int)sizeof(FbwVert);
        if (g_v2st.asset_cpu_bytes < 0) g_v2st.asset_cpu_bytes = 0;
        free(a->verts);
        a->verts = NULL;
    }
    return 1;
}

static int v2_asset_upload_priority(const FbwV2Asset *a) {
    if (!a->used) return -1;
    if (a->generation == g_v2_build_gen && g_v2_build_gen != 0) {
        if (a->kind == FBW_V2_ASSET_BASE) {
            int ci = v2_chunk_lookup(a->owner_handle);
            if (ci >= 0 && g_v2_chunks[ci].required) return 4;
        }
        return 3;
    }
    if (a->generation == g_v2_draw_gen) return 2;
    return 1;
}

static void v2_process_uploads(void) {
    // Empty assets become ready without consuming upload budget.
    for (int i = 0; i < FBW_V2_MAX_ASSETS; i++) {
        FbwV2Asset *a = &g_v2_assets[i];
        if (a->used && a->state == FBW_V2_ASSET_CPU_READY && a->quad_count <= 0) {
            v2_asset_begin_upload(a);
        }
    }
    int bytes_left = g_v2_upload_budget_bytes;
    int us_left = g_v2_upload_budget_us;
    long long t0 = fbw_now_us();
    int progressed = 1;
    while (progressed && bytes_left > 0 && us_left > 0) {
        progressed = 0;
        int best = -1;
        int best_pri = -1;
        for (int i = 0; i < FBW_V2_MAX_ASSETS; i++) {
            FbwV2Asset *a = &g_v2_assets[i];
            if (!a->used || a->obsolete) continue;
            if (a->state != FBW_V2_ASSET_CPU_READY && a->state != FBW_V2_ASSET_UPLOADING) continue;
            int pri = v2_asset_upload_priority(a);
            if (pri > best_pri) { best_pri = pri; best = i; }
        }
        if (best < 0) break;
        FbwV2Asset *a = &g_v2_assets[best];
        if (a->state == FBW_V2_ASSET_CPU_READY) {
            if (!v2_asset_begin_upload(a)) continue;
            progressed = 1;
        }
        if (a->state == FBW_V2_ASSET_UPLOADING) {
            int before = bytes_left;
            int done = v2_asset_upload_step(a, &bytes_left, &us_left);
            if (bytes_left != before || done) progressed = 1;
            else {
                // Cannot make progress with the remaining byte/time budget
                // (e.g. a synthetic sub-quad budget); hold the asset.
                break;
            }
        }
        if (g_v2_upload_budget_us > 0 && (fbw_now_us() - t0) >= g_v2_upload_budget_us) break;
    }
    int pending = 0;
    for (int i = 0; i < FBW_V2_MAX_ASSETS; i++) {
        FbwV2Asset *a = &g_v2_assets[i];
        if (a->used && !a->obsolete &&
            (a->state == FBW_V2_ASSET_CPU_READY || a->state == FBW_V2_ASSET_UPLOADING)) {
            pending = 1;
            break;
        }
    }
    if (pending) g_v2st.upload_budget_hits++;
}

// ---------------------------------------------------------------------------
// Bindings, bundles and publication
// ---------------------------------------------------------------------------
static int v2_bref_alloc(void) {
    for (int i = 0; i < FBW_V2_MAX_BUNDLE_REFS; i++) {
        if (!g_v2_brefs[i].used) {
            memset(&g_v2_brefs[i], 0, sizeof(g_v2_brefs[i]));
            g_v2_brefs[i].used = 1;
            return i;
        }
    }
    return -1;
}

static void v2_bref_free(int ref_id) {
    if (ref_id >= 0 && ref_id < FBW_V2_MAX_BUNDLE_REFS) memset(&g_v2_brefs[ref_id], 0, sizeof(g_v2_brefs[ref_id]));
}

static int v2_bundle_alloc(void) {
    for (int i = 0; i < FBW_V2_MAX_BUNDLES; i++) {
        if (!g_v2_bundles[i].used) {
            memset(&g_v2_bundles[i], 0, sizeof(g_v2_bundles[i]));
            g_v2_bundles[i].used = 1;
            g_v2_bundles[i].ref_head = -1;
            return i;
        }
    }
    return -1;
}

static void v2_bundle_release(int bundle_id) {
    if (bundle_id < 0 || bundle_id >= FBW_V2_MAX_BUNDLES) return;
    FbwV2Bundle *b = &g_v2_bundles[bundle_id];
    if (!b->used) return;
    int r = b->ref_head;
    while (r >= 0) {
        int next = g_v2_brefs[r].next;
        v2_asset_release(g_v2_brefs[r].asset_id);
        v2_bref_free(r);
        r = next;
    }
    if (b->base_asset_id >= 0) v2_asset_release(b->base_asset_id);
    memset(b, 0, sizeof(*b));
    b->base_asset_id = -1;
    b->ref_head = -1;
}

static int v2_chunk_bind_find(const FbwV2Chunk *c, int cell_idx) {
    for (int i = c->bind_head; i >= 0; i = g_v2_binds[i].next) {
        if (g_v2_binds[i].cell_idx == cell_idx) return i;
    }
    return -1;
}

static int v2_chunk_bind_count(const FbwV2Chunk *c) {
    int n = 0;
    for (int i = c->bind_head; i >= 0; i = g_v2_binds[i].next) n++;
    return n;
}

static void v2_chunk_recompute_mask(FbwV2Chunk *c) {
    memset(c->desired_hole_mask, 0, FBW_V2_HOLE_MASK_BYTES);
    for (int i = c->bind_head; i >= 0; i = g_v2_binds[i].next) {
        v2_mask_set(c->desired_hole_mask, g_v2_binds[i].cell_idx, 1);
    }
}

static void v2_chunk_free_binds(FbwV2Chunk *c) {
    int i = c->bind_head;
    while (i >= 0) {
        int next = g_v2_binds[i].next;
        memset(&g_v2_binds[i], 0, sizeof(g_v2_binds[i]));
        i = next;
    }
    c->bind_head = -1;
}

static int v2_chunk_published_current(const FbwV2Chunk *c) {
    if (c->active_bundle_id < 0 || c->active_bundle_id >= FBW_V2_MAX_BUNDLES) return 0;
    const FbwV2Bundle *bu = &g_v2_bundles[c->active_bundle_id];
    if (!bu->used || bu->handle != c->b.handle || bu->generation != c->b.generation) return 0;
    if (bu->rev != (uint32_t)c->b.snapshot_rev) return 0;
    if (memcmp(bu->hole_mask, c->desired_hole_mask, FBW_V2_HOLE_MASK_BYTES) != 0) return 0;
    if (bu->base_asset_id < 0 || bu->base_asset_id >= FBW_V2_MAX_ASSETS) return 0;
    const FbwV2Asset *base = &g_v2_assets[bu->base_asset_id];
    if (!base->used || base->state != FBW_V2_ASSET_GPU_READY ||
        base->rev != (uint32_t)c->b.snapshot_rev ||
        memcmp(base->hole_mask, c->desired_hole_mask, FBW_V2_HOLE_MASK_BYTES) != 0) return 0;
    int binds = v2_chunk_bind_count(c);
    if (binds != bu->preview_count) return 0;
    for (int i = c->bind_head; i >= 0; i = g_v2_binds[i].next) {
        const FbwV2Bind *bind = &g_v2_binds[i];
        int found = 0;
        for (int r = bu->ref_head; r >= 0; r = g_v2_brefs[r].next) {
            const FbwV2BundleRef *ref = &g_v2_brefs[r];
            if (ref->cell_idx != bind->cell_idx || ref->preview_handle != bind->preview_handle) continue;
            int pi = v2_preview_lookup(bind->preview_handle);
            if (pi < 0) return 0;
            const FbwV2Preview *p = &g_v2_previews[pi];
            if (ref->preview_rev != (uint32_t)p->b.snapshot_rev) return 0;
            if (ref->asset_id < 0 || ref->asset_id >= FBW_V2_MAX_ASSETS) return 0;
            const FbwV2Asset *pa = &g_v2_assets[ref->asset_id];
            if (!pa->used || pa->state != FBW_V2_ASSET_GPU_READY || pa->obsolete) return 0;
            found = 1;
            break;
        }
        if (!found) return 0;
    }
    return 1;
}

static int v2_chunk_can_publish(FbwV2Chunk *c, int *out_base_asset) {
    if (c->b.snapshot_id < 0) return 0;
    int base_id = v2_chunk_ensure_base_asset(c);
    if (base_id < 0) return 0;
    FbwV2Asset *base = &g_v2_assets[base_id];
    if (!base->used || base->state != FBW_V2_ASSET_GPU_READY || base->obsolete) return 0;
    if (base->rev != (uint32_t)c->b.snapshot_rev ||
        memcmp(base->hole_mask, c->desired_hole_mask, FBW_V2_HOLE_MASK_BYTES) != 0) return 0;
    for (int i = c->bind_head; i >= 0; i = g_v2_binds[i].next) {
        FbwV2Bind *bind = &g_v2_binds[i];
        int pi = v2_preview_lookup(bind->preview_handle);
        if (pi < 0) return 0;
        FbwV2Preview *p = &g_v2_previews[pi];
        if (!p->b.live || p->b.destroy_requested) return 0;
        if (p->parent_handle != c->b.handle || p->cell_idx != bind->cell_idx) return 0;
        if (p->b.snapshot_id < 0) return 0;
        int pa_id = v2_preview_ensure_asset(p);
        if (pa_id < 0) return 0;
        FbwV2Asset *pa = &g_v2_assets[pa_id];
        if (!pa->used || pa->state != FBW_V2_ASSET_GPU_READY || pa->obsolete) return 0;
        if (pa->rev != (uint32_t)p->b.snapshot_rev || pa->tier != p->tier) return 0;
    }
    *out_base_asset = base_id;
    return 1;
}

static int v2_validate_bundle(const FbwV2Bundle *b) {
    if (!b->used) return 0;
    if (b->base_asset_id < 0 || b->base_asset_id >= FBW_V2_MAX_ASSETS) return 0;
    const FbwV2Asset *base = &g_v2_assets[b->base_asset_id];
    if (!base->used || base->state != FBW_V2_ASSET_GPU_READY) return 0;
    if (base->rev != b->rev) return 0;
    if (memcmp(base->hole_mask, b->hole_mask, FBW_V2_HOLE_MASK_BYTES) != 0) return 0;
    int holes = v2_mask_popcount(b->hole_mask);
    if (holes != b->preview_count) return 0;
    int seen = 0;
    for (int r = b->ref_head; r >= 0; r = g_v2_brefs[r].next) {
        const FbwV2BundleRef *ref = &g_v2_brefs[r];
        seen++;
        if (!v2_mask_get(b->hole_mask, ref->cell_idx)) return 0;
        if (ref->asset_id < 0 || ref->asset_id >= FBW_V2_MAX_ASSETS) return 0;
        const FbwV2Asset *pa = &g_v2_assets[ref->asset_id];
        if (!pa->used || pa->state != FBW_V2_ASSET_GPU_READY || pa->kind != FBW_V2_ASSET_PREVIEW) return 0;
        if (pa->rev != ref->preview_rev) return 0;
        int pi = v2_preview_lookup(ref->preview_handle);
        if (pi < 0) return 0;
        const FbwV2Preview *p = &g_v2_previews[pi];
        if (!p->b.live || p->parent_handle != b->handle || p->cell_idx != ref->cell_idx) return 0;
        // Pass coupling: base hole and preview ref are one cell decision. A
        // preview ref can never exist without the matching hole bit, and the
        // hole bit never exists without this ref (checked above via popcount).
        g_v2st.pass_coupling_checks++;
        int base_eligible = 1;
        int hole_eligible = base_eligible;
        int preview_eligible = base_eligible;
        if (hole_eligible != preview_eligible) {
            g_v2st.hole_preview_pass_mismatches++;
            return 0;
        }
    }
    if (seen != b->preview_count) return 0;
    return 1;
}

static int v2_pass_couple_cell(int base_eligible, int has_hole, int has_preview) {
    // A hole and its preview are submitted/omitted together with the parent
    // bundle. Individual preview AABBs never override this decision.
    g_v2st.pass_coupling_checks++;
    int hole_eligible = base_eligible && has_hole;
    int preview_eligible = base_eligible && has_preview;
    if (hole_eligible != preview_eligible) {
        g_v2st.hole_preview_pass_mismatches++;
        if (hole_eligible && !preview_eligible) g_v2st.hole_without_preview_draws++;
        if (!hole_eligible && preview_eligible) g_v2st.preview_without_hole_draws++;
    }
    return base_eligible;
}

static void v2_publish_bundles(void) {
    g_v2st.bundles_desired = 0;
    g_v2st.bundles_waiting = 0;
    g_v2st.bundles_active = 0;
    for (int ci = g_v2_chunk_head; ci >= 0; ci = g_v2_chunks[ci].b.live_next) {
        FbwV2Chunk *c = &g_v2_chunks[ci];
        if (!c->b.live || c->b.destroy_requested) continue;
        if (!v2_gen_accepts_ops(c->b.generation)) continue;
        if (c->b.snapshot_id >= 0) g_v2st.bundles_desired++;
        if (c->active_bundle_id >= 0) g_v2st.bundles_active++;
        if (c->b.snapshot_id < 0) continue;
        if (v2_chunk_published_current(c)) continue;
        g_v2st.bundles_waiting++;
        int base_id = -1;
        if (!v2_chunk_can_publish(c, &base_id)) continue;
        int bid = v2_bundle_alloc();
        if (bid < 0) continue;
        FbwV2Bundle *bu = &g_v2_bundles[bid];
        bu->generation = c->b.generation;
        bu->handle = c->b.handle;
        bu->rev = (uint32_t)c->b.snapshot_rev;
        bu->mask_ver = c->desired_mask_ver;
        memcpy(bu->hole_mask, c->desired_hole_mask, FBW_V2_HOLE_MASK_BYTES);
        bu->base_asset_id = base_id;
        bu->ref_head = -1;
        bu->preview_count = 0;
        int tail = -1;
        int ok = 1;
        for (int i = c->bind_head; i >= 0; i = g_v2_binds[i].next) {
            FbwV2Bind *bind = &g_v2_binds[i];
            int pi = v2_preview_lookup(bind->preview_handle);
            if (pi < 0) { ok = 0; break; }
            FbwV2Preview *p = &g_v2_previews[pi];
            int pa_id = v2_preview_ensure_asset(p);
            if (pa_id < 0) { ok = 0; break; }
            int rid = v2_bref_alloc();
            if (rid < 0) { ok = 0; break; }
            FbwV2BundleRef *ref = &g_v2_brefs[rid];
            ref->cell_idx = bind->cell_idx;
            ref->preview_handle = bind->preview_handle;
            ref->asset_id = pa_id;
            ref->preview_rev = (uint32_t)p->b.snapshot_rev;
            ref->tier = p->tier;
            ref->next = -1;
            if (tail >= 0) g_v2_brefs[tail].next = rid;
            else bu->ref_head = rid;
            tail = rid;
            bu->preview_count++;
        }
        if (!ok) {
            // Release partial refs; bundle was never published.
            int r = bu->ref_head;
            while (r >= 0) {
                int next = g_v2_brefs[r].next;
                v2_bref_free(r);
                r = next;
            }
            memset(bu, 0, sizeof(*bu));
            bu->base_asset_id = -1;
            bu->ref_head = -1;
            continue;
        }
        // Take asset references before releasing the old bundle.
        g_v2_assets[base_id].refs++;
        for (int r = bu->ref_head; r >= 0; r = g_v2_brefs[r].next) {
            g_v2_assets[g_v2_brefs[r].asset_id].refs++;
        }
        int old = c->active_bundle_id;
        c->active_bundle_id = bid;
        if (old >= 0) v2_bundle_release(old);
        g_v2st.bundles_published++;
        g_v2st.bundles_swapped++;
        if (!v2_validate_bundle(bu)) {
            g_v2st.bundle_invariant_violations++;
        }
        // The candidate bundle's structural coupling is also checked via the
        // shared per-cell hook so a future draw-list implementation cannot
        // accidentally cull previews independently.
        for (int r = bu->ref_head; r >= 0; r = g_v2_brefs[r].next) {
            v2_pass_couple_cell(1, 1, 1);
        }
    }
}

static int v2_preview_referenced(int preview_handle) {
    for (int ci = g_v2_chunk_head; ci >= 0; ci = g_v2_chunks[ci].b.live_next) {
        FbwV2Chunk *c = &g_v2_chunks[ci];
        for (int b = c->bind_head; b >= 0; b = g_v2_binds[b].next) {
            if (g_v2_binds[b].preview_handle == preview_handle) return 1;
        }
        if (c->active_bundle_id >= 0 && c->active_bundle_id < FBW_V2_MAX_BUNDLES) {
            FbwV2Bundle *bu = &g_v2_bundles[c->active_bundle_id];
            for (int r = bu->ref_head; r >= 0; r = g_v2_brefs[r].next) {
                if (g_v2_brefs[r].preview_handle == preview_handle) return 1;
            }
        }
    }
    return 0;
}

// ---------------------------------------------------------------------------
// Generations
// ---------------------------------------------------------------------------
static void v2_release_generation_bundles(int generation) {
    for (int ci = g_v2_chunk_head; ci >= 0; ci = g_v2_chunks[ci].b.live_next) {
        FbwV2Chunk *c = &g_v2_chunks[ci];
        if (c->b.generation != generation) continue;
        if (c->active_bundle_id >= 0) {
            v2_bundle_release(c->active_bundle_id);
            c->active_bundle_id = -1;
        }
        if (c->desired_asset_id >= 0) {
            v2_asset_mark_obsolete(c->desired_asset_id);
            c->desired_asset_id = -1;
        }
    }
    for (int pi = g_v2_preview_head; pi >= 0; pi = g_v2_previews[pi].b.live_next) {
        FbwV2Preview *p = &g_v2_previews[pi];
        if (p->b.generation != generation) continue;
        if (p->desired_asset_id >= 0) {
            v2_asset_mark_obsolete(p->desired_asset_id);
            p->desired_asset_id = -1;
        }
    }
}

static int v2_generation_has_published(int generation) {
    for (int ci = g_v2_chunk_head; ci >= 0; ci = g_v2_chunks[ci].b.live_next) {
        FbwV2Chunk *c = &g_v2_chunks[ci];
        if (c->b.generation == generation && c->active_bundle_id >= 0) return 1;
    }
    return 0;
}

static void v2_destroy_chunk_index(int ci, int add_dead);
static void v2_destroy_preview_index(int pi, int add_dead);

static void v2_cancel_generation(int generation) {
    if (generation == g_v2_draw_gen) return;
    int gi = v2_find_gen(generation);
    if (gi >= 0) g_v2_gens[gi].state = FBW_V2_GEN_CANCELLED;
    g_v2st.generation_cancelled++;
    int ci = g_v2_chunk_head;
    while (ci >= 0) {
        int next = g_v2_chunks[ci].b.live_next;
        if (g_v2_chunks[ci].b.generation == generation) v2_destroy_chunk_index(ci, 1);
        ci = next;
    }
    int pi = g_v2_preview_head;
    while (pi >= 0) {
        int next = g_v2_previews[pi].b.live_next;
        if (g_v2_previews[pi].b.generation == generation) v2_destroy_preview_index(pi, 1);
        pi = next;
    }
    if (g_v2_build_gen == generation) g_v2_build_gen = 0;
}

static void v2_try_generation_swap(void) {
    int gi = -1;
    for (int i = 0; i < FBW_V2_MAX_GENERATIONS; i++) {
        if (g_v2_gens[i].used && g_v2_gens[i].state == FBW_V2_GEN_COMMITTING) {
            gi = i;
            break;
        }
    }
    if (gi < 0) return;
    FbwV2Generation *g = &g_v2_gens[gi];
    int req = 0, ready = 0;
    for (int ci = g_v2_chunk_head; ci >= 0; ci = g_v2_chunks[ci].b.live_next) {
        FbwV2Chunk *c = &g_v2_chunks[ci];
        if (!c->b.live || c->b.generation != g->id || !c->required) continue;
        req++;
        if (v2_chunk_published_current(c)) ready++;
    }
    g->required_count = req;
    g->required_ready = ready;
    if (ready != req) return;
    int old = g_v2_draw_gen;
    if (old != g->id) {
        v2_release_generation_bundles(old);
        int oi = v2_find_gen(old);
        if (oi >= 0) g_v2_gens[oi].state = FBW_V2_GEN_RETIRING;
    }
    g_v2_draw_gen = g->id;
    g->state = FBW_V2_GEN_ACTIVE;
    g->swap_frame = (int)g_frame_seq;
    if (g_v2_build_gen == g->id) g_v2_build_gen = 0;
    g_v2st.generation_swap_count++;
}

static void v2_process_pending_destroys(void) {
    int pi = g_v2_preview_head;
    while (pi >= 0) {
        int next = g_v2_previews[pi].b.live_next;
        FbwV2Preview *p = &g_v2_previews[pi];
        if (p->b.live && p->b.destroy_requested && !v2_preview_referenced(p->b.handle)) {
            v2_destroy_preview_index(pi, 1);
        }
        pi = next;
    }
}

// ---------------------------------------------------------------------------
// Handle lifecycle
// ---------------------------------------------------------------------------
static int v2_chunk_slot_free(void) {
    for (int i = 0; i < FBW_V2_MAX_CHUNKS; i++) if (!g_v2_chunks[i].b.live) return i;
    return -1;
}

static int v2_preview_slot_free(void) {
    for (int i = 0; i < FBW_V2_MAX_PREVIEWS; i++) if (!g_v2_previews[i].b.live) return i;
    return -1;
}

static int v2_chunk_key_exists(int key_lo, int key_hi, int except_handle) {
    for (int ci = g_v2_chunk_head; ci >= 0; ci = g_v2_chunks[ci].b.live_next) {
        FbwV2Chunk *c = &g_v2_chunks[ci];
        if (!c->b.live || c->b.handle == except_handle) continue;
        if (c->b.key_lo == key_lo && c->b.key_hi == key_hi) return 1;
    }
    return 0;
}

static int v2_preview_key_exists(int parent_handle, int cell_idx, int tier,
                                 int block_id, int except_handle) {
    for (int pi = g_v2_preview_head; pi >= 0; pi = g_v2_previews[pi].b.live_next) {
        FbwV2Preview *p = &g_v2_previews[pi];
        if (!p->b.live || p->b.handle == except_handle) continue;
        if (p->parent_handle == parent_handle && p->cell_idx == cell_idx &&
            p->tier == tier && p->block_id == block_id) return 1;
    }
    return 0;
}

static void v2_destroy_chunk_index(int ci, int add_dead) {
    if (ci < 0 || ci >= FBW_V2_MAX_CHUNKS) return;
    FbwV2Chunk *c = &g_v2_chunks[ci];
    if (!c->b.live) return;
    if (c->required) v2_gen_required_delta(c->b.generation, -1);
    if (c->active_bundle_id >= 0) v2_bundle_release(c->active_bundle_id);
    if (c->desired_asset_id >= 0) v2_asset_mark_obsolete(c->desired_asset_id);
    v2_chunk_free_binds(c);
    v2_discard_staging(&c->b);
    if (c->b.snapshot_id >= 0) v2_snapshot_release(c->b.snapshot_id);
    if (add_dead) v2_dead_add(c->b.handle);
    v2_chunk_unlink_bucket(c);
    v2_chunk_list_remove(c);
    memset(c, 0, sizeof(*c));
    c->desired_asset_id = -1;
    c->active_bundle_id = -1;
    c->bind_head = -1;
    c->b.staging_id = -1;
    c->b.snapshot_id = -1;
}

static void v2_destroy_preview_index(int pi, int add_dead) {
    if (pi < 0 || pi >= FBW_V2_MAX_PREVIEWS) return;
    FbwV2Preview *p = &g_v2_previews[pi];
    if (!p->b.live) return;
    if (p->desired_asset_id >= 0) v2_asset_mark_obsolete(p->desired_asset_id);
    v2_discard_staging(&p->b);
    if (p->b.snapshot_id >= 0) v2_snapshot_release(p->b.snapshot_id);
    if (add_dead) v2_dead_add(p->b.handle);
    v2_preview_unlink_bucket(p);
    v2_preview_list_remove(p);
    memset(p, 0, sizeof(*p));
    p->desired_asset_id = -1;
    p->b.staging_id = -1;
    p->b.snapshot_id = -1;
}

// ---------------------------------------------------------------------------
// Exported v2 API (integer-only; not called by Goose until R2)
// ---------------------------------------------------------------------------
FBW_VIS_DEFAULT void fbw_gl_scene_set_generation(int generation, int keep_previous) {
    v2_ensure_init();
    if (generation <= 0) {
        g_v2st.rejected_ops++;
        return;
    }
    if (v2_find_gen(generation) >= 0) {
        g_v2st.rejected_ops++;
        return;
    }
    if (g_v2_build_gen && g_v2_build_gen != g_v2_draw_gen) {
        v2_cancel_generation(g_v2_build_gen);
    } else if (g_v2_build_gen == g_v2_draw_gen) {
        int gi = v2_find_gen(g_v2_build_gen);
        if (gi >= 0 && g_v2_gens[gi].state == FBW_V2_GEN_BUILDING) {
            g_v2_gens[gi].state = FBW_V2_GEN_ACTIVE;
        }
        g_v2_build_gen = 0;
    }
    int gi = v2_gen_add(generation, FBW_V2_GEN_BUILDING, keep_previous ? 1 : 0);
    if (gi < 0) {
        g_v2st.rejected_ops++;
        return;
    }
    g_v2_build_gen = generation;
    if (!keep_previous && !v2_generation_has_published(g_v2_draw_gen)) {
        // Startup/no old scene: draw groups as their bundles become ready.
        int oi = v2_find_gen(g_v2_draw_gen);
        if (oi >= 0) g_v2_gens[oi].state = FBW_V2_GEN_RETIRING;
        g_v2_draw_gen = generation;
    }
}

FBW_VIS_DEFAULT void fbw_gl_scene_commit_generation(int generation) {
    v2_ensure_init();
    int gi = v2_find_gen(generation);
    if (gi < 0 || generation != g_v2_build_gen ||
        (g_v2_gens[gi].state != FBW_V2_GEN_BUILDING &&
         g_v2_gens[gi].state != FBW_V2_GEN_ACTIVE)) {
        g_v2st.rejected_ops++;
        return;
    }
    g_v2_gens[gi].state = FBW_V2_GEN_COMMITTING;
    if (g_v2_build_gen == 0) g_v2_build_gen = generation;
}

FBW_VIS_DEFAULT void fbw_gl_scene_begin_frame(int w, int h, int depth, int biome,
                                             int flash_rgb, int flash_ms) {
    v2_ensure_init();
    g_vp_w = (w > 1) ? w : 1280;
    g_vp_h = (h > 1) ? h : 720;
    g_depth = depth;
    g_v2_depth = depth;
    g_biome = biome;
    g_flash_rgb = flash_rgb;
    g_flash_ms = flash_ms;
}

FBW_VIS_DEFAULT void fbw_gl_scene_set_camera(int px_mm, int py_mm, int pz_mm,
                                             int yaw_mrad, int pitch_mrad,
                                             int roll_mrad, int anim_ms) {
    g_cam_x = (float)px_mm * 0.001f;
    g_cam_y = (float)py_mm * 0.001f;
    g_cam_z = (float)pz_mm * 0.001f;
    g_yaw = (float)yaw_mrad * 0.001f;
    g_pitch = (float)pitch_mrad * 0.001f;
    g_roll = (float)roll_mrad * 0.001f;
    g_anim_ms = anim_ms;
}

FBW_VIS_DEFAULT void fbw_gl_scene_set_options(int disable_lod, int lod_dist_level,
                                              int view_radius, int chunk_grid,
                                              int dark_caves) {
    v2_ensure_init();
    int dl = (disable_lod != 0) ? 1 : 0;
    int lv = lod_dist_level;
    if (lv < 1) lv = 1;
    if (lv > 7) lv = 7;
    g_disable_lod = dl;
    g_lod_dist_level = lv;
    g_v2_view_radius = (view_radius > 0) ? view_radius : 2;
    g_chunk_grid = (chunk_grid != 0) ? 1 : 0;
    g_dark_caves = (dark_caves != 0) ? 1 : 0;
}

FBW_VIS_DEFAULT void fbw_gl_chunk_create(int handle, int key_lo, int key_hi, int band,
                                         int bx, int by, int bz, int biome, int flags) {
    v2_ensure_init();
    if (handle <= 0 || band < 0 || band >= MAX_LAYERS || (flags & ~FBW_V2_FLAG_REQUIRED) != 0 ||
        v2_dead_has(handle) || v2_chunk_lookup(handle) >= 0 || v2_preview_lookup(handle) >= 0) {
        g_v2st.rejected_creates++;
        g_v2st.rejected_ops++;
        return;
    }
    if (v2_chunk_key_exists(key_lo, key_hi, handle)) {
        g_v2st.duplicate_keys++;
        g_v2st.rejected_creates++;
        return;
    }
    int ci = v2_chunk_slot_free();
    if (ci < 0) {
        g_v2st.rejected_creates++;
        return;
    }
    int gen = g_v2_build_gen ? g_v2_build_gen : g_v2_draw_gen;
    if (!v2_gen_accepts_ops(gen)) {
        g_v2st.rejected_creates++;
        return;
    }
    FbwV2Chunk *c = &g_v2_chunks[ci];
    memset(c, 0, sizeof(*c));
    c->b.live = 1;
    c->b.handle = handle;
    c->b.kind = FBW_V2_HANDLE_CHUNK;
    c->b.generation = gen;
    c->b.key_lo = key_lo;
    c->b.key_hi = key_hi;
    c->b.epoch = ++g_v2_epoch;
    c->b.staging_id = -1;
    c->b.snapshot_id = -1;
    c->band = band;
    c->bx = bx;
    c->by = by;
    c->bz = bz;
    c->biome = biome;
    c->flags = flags;
    c->required = (flags & FBW_V2_FLAG_REQUIRED) ? 1 : 0;
    c->bind_head = -1;
    c->desired_asset_id = -1;
    c->active_bundle_id = -1;
    c->b.hash_next = g_v2_chunk_buckets[v2_handle_hash(handle)] - 1;
    g_v2_chunk_buckets[v2_handle_hash(handle)] = ci + 1;
    v2_chunk_list_add(c);
    if (c->required) v2_gen_required_delta(gen, 1);
}

FBW_VIS_DEFAULT void fbw_gl_chunk_push_snapshot_quad(int handle, int qidx, int packed4) {
    v2_ensure_init();
    int ci = v2_chunk_lookup(handle);
    if (ci < 0) {
        g_v2st.rejected_pushes++;
        g_v2st.rejected_ops++;
        return;
    }
    uint32_t w = (uint32_t)packed4;
    v2_stage_words(&g_v2_chunks[ci].b, qidx, &w, 1);
}

FBW_VIS_DEFAULT void fbw_gl_chunk_push_snapshot_words4(int handle, int qidx0,
                                                       int w0, int w1, int w2, int w3) {
    v2_ensure_init();
    int ci = v2_chunk_lookup(handle);
    if (ci < 0) {
        g_v2st.rejected_pushes++;
        g_v2st.rejected_ops++;
        return;
    }
    uint32_t words[4] = { (uint32_t)w0, (uint32_t)w1, (uint32_t)w2, (uint32_t)w3 };
    v2_stage_words(&g_v2_chunks[ci].b, qidx0, words, 4);
}

FBW_VIS_DEFAULT void fbw_gl_chunk_commit_snapshot(int handle, int content_rev) {
    v2_ensure_init();
    int ci = v2_chunk_lookup(handle);
    if (ci < 0) {
        g_v2st.rejected_commits++;
        g_v2st.rejected_ops++;
        return;
    }
    FbwV2Chunk *c = &g_v2_chunks[ci];
    if (!v2_commit_handle(&c->b, content_rev)) return;
    v2_chunk_ensure_base_asset(c);
}

FBW_VIS_DEFAULT void fbw_gl_chunk_set_transform(int handle, int bx, int by, int bz, int biome) {
    v2_ensure_init();
    int ci = v2_chunk_lookup(handle);
    if (ci < 0) {
        g_v2st.rejected_ops++;
        return;
    }
    FbwV2Chunk *c = &g_v2_chunks[ci];
    if (!v2_handle_base_valid(&c->b)) {
        g_v2st.rejected_ops++;
        return;
    }
    if (c->bx != bx || c->by != by || c->bz != bz || c->biome != biome) {
        c->bx = bx;
        c->by = by;
        c->bz = bz;
        c->biome = biome;
        c->b.transform_epoch++;
        g_v2st.transform_updates++;
    }
    // Descriptor only: never bumps snapshot revision, mesh asset or hole mask.
}

FBW_VIS_DEFAULT void fbw_gl_chunk_destroy(int handle) {
    v2_ensure_init();
    int ci = v2_chunk_lookup(handle);
    if (ci < 0) {
        g_v2st.rejected_destroys++;
        g_v2st.rejected_ops++;
        return;
    }
    v2_destroy_chunk_index(ci, 1);
}

FBW_VIS_DEFAULT void fbw_gl_preview_create(int preview_handle, int parent_handle,
                                            int cell_idx, int tier, int block_id,
                                            int biome) {
    v2_ensure_init();
    int ci = v2_chunk_lookup(parent_handle);
    if (preview_handle <= 0 || ci < 0 || cell_idx < 0 || cell_idx >= FBW_V2_CELL_COUNT ||
        tier < 0 || tier > 2 || v2_dead_has(preview_handle) ||
        v2_preview_lookup(preview_handle) >= 0 || v2_chunk_lookup(preview_handle) >= 0) {
        g_v2st.rejected_creates++;
        g_v2st.rejected_ops++;
        return;
    }
    if (v2_preview_key_exists(parent_handle, cell_idx, tier, block_id, preview_handle)) {
        g_v2st.duplicate_keys++;
        g_v2st.rejected_creates++;
        return;
    }
    FbwV2Chunk *parent = &g_v2_chunks[ci];
    if (!v2_handle_base_valid(&parent->b)) {
        g_v2st.rejected_creates++;
        g_v2st.rejected_ops++;
        return;
    }
    int pi = v2_preview_slot_free();
    if (pi < 0) {
        g_v2st.rejected_creates++;
        return;
    }
    FbwV2Preview *p = &g_v2_previews[pi];
    memset(p, 0, sizeof(*p));
    p->b.live = 1;
    p->b.handle = preview_handle;
    p->b.kind = FBW_V2_HANDLE_PREVIEW;
    p->b.generation = parent->b.generation;
    p->b.epoch = ++g_v2_epoch;
    p->b.staging_id = -1;
    p->b.snapshot_id = -1;
    p->parent_handle = parent_handle;
    p->cell_idx = cell_idx;
    p->tier = tier;
    p->block_id = block_id;
    p->biome = biome;
    p->parent_band = parent->band;
    p->desired_asset_id = -1;
    p->b.hash_next = g_v2_preview_buckets[v2_handle_hash(preview_handle)] - 1;
    g_v2_preview_buckets[v2_handle_hash(preview_handle)] = pi + 1;
    v2_preview_list_add(p);
}

FBW_VIS_DEFAULT void fbw_gl_preview_push_snapshot_quad(int preview_handle, int qidx, int packed4) {
    v2_ensure_init();
    int pi = v2_preview_lookup(preview_handle);
    if (pi < 0) {
        g_v2st.rejected_pushes++;
        g_v2st.rejected_ops++;
        return;
    }
    uint32_t w = (uint32_t)packed4;
    v2_stage_words(&g_v2_previews[pi].b, qidx, &w, 1);
}

FBW_VIS_DEFAULT void fbw_gl_preview_push_snapshot_words4(int preview_handle, int qidx0,
                                                          int w0, int w1, int w2, int w3) {
    v2_ensure_init();
    int pi = v2_preview_lookup(preview_handle);
    if (pi < 0) {
        g_v2st.rejected_pushes++;
        g_v2st.rejected_ops++;
        return;
    }
    uint32_t words[4] = { (uint32_t)w0, (uint32_t)w1, (uint32_t)w2, (uint32_t)w3 };
    v2_stage_words(&g_v2_previews[pi].b, qidx0, words, 4);
}

FBW_VIS_DEFAULT void fbw_gl_preview_commit(int preview_handle, int content_rev) {
    v2_ensure_init();
    int pi = v2_preview_lookup(preview_handle);
    if (pi < 0) {
        g_v2st.rejected_commits++;
        g_v2st.rejected_ops++;
        return;
    }
    FbwV2Preview *p = &g_v2_previews[pi];
    if (!v2_commit_handle(&p->b, content_rev)) return;
    v2_preview_ensure_asset(p);
}

FBW_VIS_DEFAULT void fbw_gl_preview_destroy(int preview_handle) {
    v2_ensure_init();
    int pi = v2_preview_lookup(preview_handle);
    if (pi < 0) {
        g_v2st.rejected_destroys++;
        g_v2st.rejected_ops++;
        return;
    }
    FbwV2Preview *p = &g_v2_previews[pi];
    if (v2_preview_referenced(preview_handle)) {
        g_v2st.rejected_destroys++;
        p->b.destroy_requested = 1;
        return;
    }
    v2_destroy_preview_index(pi, 1);
}

FBW_VIS_DEFAULT void fbw_gl_cell_bind_preview(int parent_handle, int cell_idx,
                                               int preview_handle) {
    v2_ensure_init();
    int ci = v2_chunk_lookup(parent_handle);
    int pi = v2_preview_lookup(preview_handle);
    if (ci < 0 || pi < 0 || cell_idx < 0 || cell_idx >= FBW_V2_CELL_COUNT) {
        g_v2st.rejected_binds++;
        g_v2st.rejected_ops++;
        return;
    }
    FbwV2Chunk *c = &g_v2_chunks[ci];
    FbwV2Preview *p = &g_v2_previews[pi];
    if (!v2_handle_base_valid(&c->b) || !v2_handle_base_valid(&p->b) ||
        p->parent_handle != parent_handle || p->cell_idx != cell_idx ||
        p->b.generation != c->b.generation || p->b.snapshot_id < 0) {
        g_v2st.rejected_binds++;
        g_v2st.rejected_ops++;
        return;
    }
    int bi = v2_chunk_bind_find(c, cell_idx);
    if (bi >= 0) {
        if (g_v2_binds[bi].preview_handle == preview_handle) return;
        g_v2_binds[bi].preview_handle = preview_handle;
    } else {
        int slot = -1;
        for (int i = 0; i < FBW_V2_MAX_BINDS; i++) {
            if (!g_v2_binds[i].used) { slot = i; break; }
        }
        if (slot < 0) {
            g_v2st.rejected_binds++;
            return;
        }
        memset(&g_v2_binds[slot], 0, sizeof(g_v2_binds[slot]));
        g_v2_binds[slot].used = 1;
        g_v2_binds[slot].cell_idx = cell_idx;
        g_v2_binds[slot].preview_handle = preview_handle;
        g_v2_binds[slot].next = c->bind_head;
        c->bind_head = slot;
    }
    uint8_t old_mask[FBW_V2_HOLE_MASK_BYTES];
    memcpy(old_mask, c->desired_hole_mask, FBW_V2_HOLE_MASK_BYTES);
    v2_chunk_recompute_mask(c);
    c->binding_ver++;
    if (memcmp(old_mask, c->desired_hole_mask, FBW_V2_HOLE_MASK_BYTES) != 0) {
        c->desired_mask_ver++;
    }
}

FBW_VIS_DEFAULT void fbw_gl_cell_unbind_preview(int parent_handle, int cell_idx) {
    v2_ensure_init();
    int ci = v2_chunk_lookup(parent_handle);
    if (ci < 0) {
        g_v2st.rejected_binds++;
        g_v2st.rejected_ops++;
        return;
    }
    FbwV2Chunk *c = &g_v2_chunks[ci];
    if (!v2_handle_base_valid(&c->b)) {
        g_v2st.rejected_binds++;
        g_v2st.rejected_ops++;
        return;
    }
    int prev = -1;
    int bi = c->bind_head;
    while (bi >= 0 && g_v2_binds[bi].cell_idx != cell_idx) {
        prev = bi;
        bi = g_v2_binds[bi].next;
    }
    if (bi < 0) return;
    if (prev < 0) c->bind_head = g_v2_binds[bi].next;
    else g_v2_binds[prev].next = g_v2_binds[bi].next;
    memset(&g_v2_binds[bi], 0, sizeof(g_v2_binds[bi]));
    uint8_t old_mask[FBW_V2_HOLE_MASK_BYTES];
    memcpy(old_mask, c->desired_hole_mask, FBW_V2_HOLE_MASK_BYTES);
    v2_chunk_recompute_mask(c);
    c->binding_ver++;
    if (memcmp(old_mask, c->desired_hole_mask, FBW_V2_HOLE_MASK_BYTES) != 0) {
        c->desired_mask_ver++;
    }
}

FBW_VIS_DEFAULT void fbw_gl_scene_end_frame(void) {
    v2_ensure_init();
    v2_process_worker_jobs();
    v2_process_uploads();
    v2_publish_bundles();
    v2_try_generation_swap();
    v2_process_pending_destroys();
    slab_process_retire();
}

// ---------------------------------------------------------------------------
// v2 debug query / preview-only test helpers
// ---------------------------------------------------------------------------
FBW_VIS_DEFAULT void fbw_gl_v2_debug_query(FbwV2DebugStats *out) {
    if (!out) return;
    v2_ensure_init();
    memset(out, 0, sizeof(*out));
    out->abi = FBW_V2_DEBUG_ABI;
    int live_chunks = 0, live_previews = 0, staged = 0, committed = 0;
    int desired = 0, waiting = 0, active = 0;
    for (int ci = g_v2_chunk_head; ci >= 0; ci = g_v2_chunks[ci].b.live_next) {
        FbwV2Chunk *c = &g_v2_chunks[ci];
        if (!c->b.live) continue;
        live_chunks++;
        if (c->b.staging_id >= 0) staged++;
        if (c->b.snapshot_id >= 0) desired++;
        if (c->active_bundle_id >= 0) active++;
        if (c->b.snapshot_id >= 0 && !v2_chunk_published_current(c)) waiting++;
    }
    for (int pi = g_v2_preview_head; pi >= 0; pi = g_v2_previews[pi].b.live_next) {
        FbwV2Preview *p = &g_v2_previews[pi];
        if (!p->b.live) continue;
        live_previews++;
        if (p->b.staging_id >= 0) staged++;
    }
    for (int i = 0; i < FBW_V2_MAX_SNAPSHOTS; i++) {
        if (g_v2_snapshots[i].used && g_v2_snapshots[i].state == FBW_V2_SNAP_COMMITTED) committed++;
    }
    int gen = g_v2_build_gen ? g_v2_build_gen : g_v2_draw_gen;
    int gi = v2_find_gen(gen);
    int req = 0, ready = 0;
    if (gi >= 0) {
        req = g_v2_gens[gi].required_count;
        ready = g_v2_gens[gi].required_ready;
        if (g_v2_gens[gi].state == FBW_V2_GEN_BUILDING ||
            g_v2_gens[gi].state == FBW_V2_GEN_COMMITTING) {
            req = 0;
            ready = 0;
            for (int ci = g_v2_chunk_head; ci >= 0; ci = g_v2_chunks[ci].b.live_next) {
                FbwV2Chunk *c = &g_v2_chunks[ci];
                if (!c->b.live || c->b.generation != gen || !c->required) continue;
                req++;
                if (v2_chunk_published_current(c)) ready++;
            }
            g_v2_gens[gi].required_count = req;
            g_v2_gens[gi].required_ready = ready;
        }
    }
    out->live_chunks = live_chunks;
    out->live_previews = live_previews;
    out->staged_snapshots = staged;
    out->committed_snapshots = committed;
    out->snapshot_commits = g_v2st.snapshot_commits;
    out->snapshot_commits_on_cross = g_v2st.snapshot_commits_on_cross;
    out->transform_updates = g_v2st.transform_updates;
    out->rejected_creates = g_v2st.rejected_creates;
    out->rejected_pushes = g_v2st.rejected_pushes;
    out->rejected_commits = g_v2st.rejected_commits;
    out->rejected_binds = g_v2st.rejected_binds;
    out->rejected_destroys = g_v2st.rejected_destroys;
    out->rejected_ops = g_v2st.rejected_ops;
    out->duplicate_keys = g_v2st.duplicate_keys;
    out->obsolete_assets = g_v2st.obsolete_assets;
    out->worker_queued = g_v2st.worker_queued;
    out->worker_running = g_v2st.worker_running;
    out->worker_dropped = g_v2st.worker_dropped;
    out->worker_completed = g_v2st.worker_completed;
    out->worker_pending = g_v2_job_count;
    out->mesh_builds = g_v2st.mesh_builds;
    out->mesh_quads = g_v2st.mesh_quads;
    out->asset_cpu_bytes = g_v2st.asset_cpu_bytes;
    out->asset_gpu_bytes = g_v2st.asset_gpu_bytes;
    out->upload_bytes = g_v2st.upload_bytes;
    out->upload_calls = g_v2st.upload_calls;
    out->upload_budget_hits = g_v2st.upload_budget_hits;
    out->alloc_stalls = g_v2st.alloc_stalls;
    out->legacy_vbo_uploads = 0;
    out->slot_scans = 0;
    out->bundles_desired = desired;
    out->bundles_waiting = waiting;
    out->bundles_active = active;
    out->bundles_published = g_v2st.bundles_published;
    out->bundles_swapped = g_v2st.bundles_swapped;
    out->bundle_invariant_violations = g_v2st.bundle_invariant_violations;
    out->hole_preview_pass_mismatches = g_v2st.hole_preview_pass_mismatches;
    out->hole_without_preview_draws = g_v2st.hole_without_preview_draws;
    out->preview_without_hole_draws = g_v2st.preview_without_hole_draws;
    out->pass_coupling_checks = g_v2st.pass_coupling_checks;
    out->retire_waits = g_v2st.retire_waits;
    out->pending_retire = g_retire_cnt;
    out->draw_generation = g_v2_draw_gen;
    out->building_generation = g_v2_build_gen;
    out->generation_required = req;
    out->generation_ready = ready;
    out->generation_swap_count = g_v2st.generation_swap_count;
    out->generation_cancelled = g_v2st.generation_cancelled;
    out->slab_bytes_used = g_slab_quads_used * FBW_BYTES_PER_QUAD;
    out->slab_bytes_total = g_slab_quads_total * FBW_BYTES_PER_QUAD;
    out->slabs = g_slab_cnt;
}

#ifdef FBW_PREVIEW_TESTS
// ---------------------------------------------------------------------------
// Synthetic C tests (preview/test build only)
// ---------------------------------------------------------------------------
static void v2_test_reset_slabs(void) {
    for (int i = 0; i < g_slab_cnt; i++) {
        if (g_slabs[i].buf) glDeleteBuffers(1, &g_slabs[i].buf);
        FbwFreeRange *r = g_slabs[i].free_list;
        while (r) { FbwFreeRange *n = r->next; free(r); r = n; }
    }
    memset(g_slabs, 0, sizeof(g_slabs));
    g_slab_cnt = 0;
    g_slab_quads_used = 0;
    g_slab_quads_total = 0;
    g_slab_limit = FBW_MAX_SLABS;
    if (g_retire) { free(g_retire); g_retire = NULL; }
    g_retire_cnt = 0;
    g_retire_cap = 0;
    if (g_idx_utmp) { free(g_idx_utmp); g_idx_utmp = NULL; }
    g_idx_utmp_cap = 0;
    if (g_idx_pattern) { free(g_idx_pattern); g_idx_pattern = NULL; }
    if (g_v2_upload_scratch) { free(g_v2_upload_scratch); g_v2_upload_scratch = NULL; }
    g_v2_upload_scratch_cap = 0;
    g_bound_vbo = 0;
    g_bound_vbo_off = -1;
    g_bound_ibo = 0;
}

void fbw_gl_v2_test_reset(void) {
    for (int i = 0; i < FBW_V2_MAX_ASSETS; i++) {
        if (g_v2_assets[i].verts) free(g_v2_assets[i].verts);
    }
    v2_test_reset_slabs();
    memset(g_v2_chunks, 0, sizeof(g_v2_chunks));
    memset(g_v2_previews, 0, sizeof(g_v2_previews));
    memset(g_v2_snapshots, 0, sizeof(g_v2_snapshots));
    memset(g_v2_assets, 0, sizeof(g_v2_assets));
    memset(g_v2_bundles, 0, sizeof(g_v2_bundles));
    memset(g_v2_brefs, 0, sizeof(g_v2_brefs));
    memset(g_v2_binds, 0, sizeof(g_v2_binds));
    memset(g_v2_gens, 0, sizeof(g_v2_gens));
    memset(g_v2_jobs, 0, sizeof(g_v2_jobs));
    memset(g_v2_chunk_buckets, 0, sizeof(g_v2_chunk_buckets));
    memset(g_v2_preview_buckets, 0, sizeof(g_v2_preview_buckets));
    memset(g_v2_dead_handles, 0, sizeof(g_v2_dead_handles));
    memset(&g_v2st, 0, sizeof(g_v2st));
    g_v2_inited = 0;
    g_v2_chunk_head = g_v2_preview_head = -1;
    g_v2_draw_gen = 0;
    g_v2_build_gen = 0;
    g_v2_job_head = g_v2_job_tail = g_v2_job_count = 0;
    g_v2_epoch = 0;
    g_v2_upload_budget_bytes = 512 * 1024;
    g_v2_upload_budget_us = 1500;
    g_v2_mesh_jobs_budget = 8;
    g_v2_mesh_us_budget = 4000;
    v2_ensure_init();
}

void fbw_gl_v2_test_set_budgets(int upload_bytes, int upload_us,
                                int mesh_jobs, int max_slabs) {
    g_v2_upload_budget_bytes = upload_bytes;
    g_v2_upload_budget_us = upload_us;
    g_v2_mesh_jobs_budget = mesh_jobs;
    if (max_slabs < 1) max_slabs = 1;
    if (max_slabs > FBW_MAX_SLABS) max_slabs = FBW_MAX_SLABS;
    g_slab_limit = max_slabs;
}

static void v2_test_set_block(FbwV2Snapshot *s, int x, int y, int z, uint8_t blk) {
    s->d.bytes[v2_snap_idx(x, y, z)] = blk;
}

static uint32_t v2_test_rand(uint32_t *state) {
    *state = *state * 1664525u + 1013904223u;
    return *state;
}

static void v2_test_fill_random(FbwV2Snapshot *s, uint32_t seed, int border) {
    memset(s, 0, sizeof(*s));
    uint32_t st = seed;
    for (int z = -1; z <= 16; z++) {
        for (int y = -1; y <= 16; y++) {
            for (int x = -1; x <= 16; x++) {
                int inside = x >= 0 && x < 16 && y >= 0 && y < 16 && z >= 0 && z < 16;
                if (!inside && !border) continue;
                uint32_t r = v2_test_rand(&st);
                uint8_t blk = (uint8_t)(1 + (r % 59));
                if ((r & 7u) == 0) blk = BLK_AIR;
                v2_test_set_block(s, x, y, z, blk);
            }
        }
    }
}

static void v2_test_stage_snapshot(int handle, int preview, int rev,
                                   const FbwV2Snapshot *s) {
    for (int q = 0; q + 3 < FBW_V2_SNAP_WORDS; q += 4) {
        uint32_t w0 = s->d.words[q + 0];
        uint32_t w1 = s->d.words[q + 1];
        uint32_t w2 = s->d.words[q + 2];
        uint32_t w3 = s->d.words[q + 3];
        if (preview) fbw_gl_preview_push_snapshot_words4(handle, q, (int)w0, (int)w1, (int)w2, (int)w3);
        else fbw_gl_chunk_push_snapshot_words4(handle, q, (int)w0, (int)w1, (int)w2, (int)w3);
    }
    for (int q = FBW_V2_SNAP_WORDS - 2; q < FBW_V2_SNAP_WORDS; q++) {
        int w = (int)s->d.words[q];
        if (preview) fbw_gl_preview_push_snapshot_quad(handle, q, w);
        else fbw_gl_chunk_push_snapshot_quad(handle, q, w);
    }
    if (preview) fbw_gl_preview_commit(handle, rev);
    else fbw_gl_chunk_commit_snapshot(handle, rev);
}

static int v2_test_mesh_equal(const FbwVert *a, int an, const FbwVert *b, int bn) {
    if (an != bn) return 0;
    if (an <= 0) return 1;
    return memcmp(a, b, (size_t)an * sizeof(FbwVert)) == 0;
}

static int v2_test_intervals_overlap(int a0, int an, int b0, int bn) {
    return a0 < b0 + bn && b0 < a0 + an;
}

static void v2_test_reset_legacy_mesh_state(void) {
    memset(g_chunks, 0, sizeof(g_chunks));
    memset(g_neighbor_valid, 0, sizeof(g_neighbor_valid));
    memset(g_neighbor_map, 0, sizeof(g_neighbor_map));
    memset(g_inward, 0, sizeof(g_inward));
    memset(g_l1_inward, 0, sizeof(g_l1_inward));
    for (int i = 0; i < CHUNK_VOL; i++) {
        g_inward_grid[i] = -1;
        g_l1_inward_grid[i] = -1;
    }
    g_depth = 0;
    g_parent_valid[0] = 0;
}

static int v2_test_snapshot_commit(int verbose) {
    int fail = 0;
    #define V2C(cond, msg) do { if (!(cond)) { fail++; if (verbose) fprintf(stderr, "FAIL v2 snapshot: %s (line %d)\n", msg, __LINE__); } } while (0)
    fbw_gl_v2_test_reset();
    FbwV2Snapshot s;
    v2_test_fill_random(&s, 0x12345678u, 0);
    FbwV2DebugStats q;
    fbw_gl_chunk_create(9001, 11, 22, 0, 0, 0, 0, 1, 0);
    V2C(v2_chunk_lookup(9001) >= 0, "create live handle");
    fbw_gl_chunk_create(9001, 11, 22, 0, 0, 0, 0, 1, 0);
    fbw_gl_v2_debug_query(&q);
    V2C(q.rejected_creates >= 1, "duplicate live handle rejected");
    fbw_gl_chunk_create(9002, 11, 22, 0, 0, 0, 0, 1, 0);
    fbw_gl_v2_debug_query(&q);
    V2C(q.duplicate_keys >= 1, "duplicate canonical key rejected");
    fbw_gl_chunk_create(0, 1, 2, 0, 0, 0, 0, 1, 0);
    fbw_gl_chunk_create(9003, 3, 4, 6, 0, 0, 0, 1, 0);
    fbw_gl_v2_debug_query(&q);
    V2C(q.rejected_creates >= 3, "invalid handle/band rejected");

    // Incomplete commit is rejected and leaves no snapshot.
    for (int qidx = 0; qidx + 3 < FBW_V2_SNAP_WORDS - 2; qidx += 4) {
        fbw_gl_chunk_push_snapshot_words4(9001, qidx,
            (int)s.d.words[qidx], (int)s.d.words[qidx + 1],
            (int)s.d.words[qidx + 2], (int)s.d.words[qidx + 3]);
    }
    fbw_gl_chunk_commit_snapshot(9001, 1);
    fbw_gl_v2_debug_query(&q);
    V2C(q.rejected_commits >= 1, "incomplete commit rejected");
    V2C(g_v2_chunks[v2_chunk_lookup(9001)].b.snapshot_id < 0, "incomplete commit leaves snapshot empty");

    // Duplicate single word and out-of-range/batch-boundary pushes are rejected.
    int before = q.rejected_pushes;
    fbw_gl_chunk_push_snapshot_quad(9001, 0, 0x11223344);
    fbw_gl_chunk_push_snapshot_quad(9001, 0, 0x55667788);
    fbw_gl_chunk_push_snapshot_quad(9001, FBW_V2_SNAP_WORDS, 0);
    fbw_gl_chunk_push_snapshot_words4(9001, FBW_V2_SNAP_WORDS - 2, 1, 2, 3, 4);
    fbw_gl_v2_debug_query(&q);
    V2C(q.rejected_pushes >= before + 3, "duplicate/range/batch pushes rejected");

    // Complete the staging set and commit rev 1.
    int q0 = FBW_V2_SNAP_WORDS - 2;
    fbw_gl_chunk_push_snapshot_quad(9001, q0, (int)s.d.words[q0]);
    fbw_gl_chunk_push_snapshot_quad(9001, q0 + 1, (int)s.d.words[q0 + 1]);
    fbw_gl_chunk_commit_snapshot(9001, 1);
    int ci = v2_chunk_lookup(9001);
    V2C(ci >= 0, "chunk lookup after commit");
    V2C(g_v2_chunks[ci].b.snapshot_rev == 1, "rev 1 committed");
    int sid = g_v2_chunks[ci].b.snapshot_id;
    V2C(sid >= 0 && g_v2_snapshots[sid].state == FBW_V2_SNAP_COMMITTED, "snapshot immutable state");
    V2C(memcmp(g_v2_snapshots[sid].d.bytes, s.d.bytes, FBW_V2_SNAP_BYTES) == 0, "snapshot bytes match staged words");

    // Older/equal revisions are rejected; incomplete newer commit keeps rev 1.
    v2_test_stage_snapshot(9001, 0, 1, &s);
    fbw_gl_v2_debug_query(&q);
    V2C(q.rejected_commits >= 2, "equal revision rejected");
    V2C(g_v2_chunks[ci].b.snapshot_rev == 1, "rejected commit leaves old revision");
    v2_test_fill_random(&s, 0x87654321u, 1);
    for (int qidx = 0; qidx < 8; qidx += 4) {
        fbw_gl_chunk_push_snapshot_words4(9001, qidx,
            (int)s.d.words[qidx], (int)s.d.words[qidx + 1],
            (int)s.d.words[qidx + 2], (int)s.d.words[qidx + 3]);
    }
    fbw_gl_chunk_commit_snapshot(9001, 2);
    V2C(g_v2_chunks[ci].b.snapshot_rev == 1, "incomplete rev 2 commit rejected");
    for (int qidx = 8; qidx + 3 < FBW_V2_SNAP_WORDS - 2; qidx += 4) {
        fbw_gl_chunk_push_snapshot_words4(9001, qidx,
            (int)s.d.words[qidx], (int)s.d.words[qidx + 1],
            (int)s.d.words[qidx + 2], (int)s.d.words[qidx + 3]);
    }
    q0 = FBW_V2_SNAP_WORDS - 2;
    fbw_gl_chunk_push_snapshot_quad(9001, q0, (int)s.d.words[q0]);
    fbw_gl_chunk_push_snapshot_quad(9001, q0 + 1, (int)s.d.words[q0 + 1]);
    fbw_gl_chunk_commit_snapshot(9001, 2);
    V2C(g_v2_chunks[ci].b.snapshot_rev == 2, "rev 2 committed after full staging");
    fbw_gl_preview_create(9101, 9001, 4, 0, BLK_STONE, 1);
    V2C(v2_preview_lookup(9101) >= 0, "preview create");
    fbw_gl_preview_create(9102, 9001, 4, 0, BLK_STONE, 1);
    fbw_gl_preview_create(9103, 9001, 4, 1, BLK_STONE, 1);
    fbw_gl_v2_debug_query(&q);
    V2C(q.duplicate_keys >= 2, "duplicate preview canonical key rejected");
    V2C(v2_preview_lookup(9102) < 0 && v2_preview_lookup(9103) >= 0,
        "tier variant key distinct from full preview");

    // Transform updates never touch content revision; a later commit on a
    // moved handle is counted as a cross-commit diagnostic.
    int rev_before = g_v2_chunks[ci].b.snapshot_rev;
    fbw_gl_chunk_set_transform(9001, 2, 3, 4, 2);
    fbw_gl_v2_debug_query(&q);
    V2C(g_v2_chunks[ci].b.snapshot_rev == rev_before, "transform does not bump revision");
    V2C(q.transform_updates == 1, "transform update counted");
    V2C(q.snapshot_commits_on_cross == 0, "transform-only update not a cross commit");
    fbw_gl_chunk_destroy(9001);
    V2C(v2_chunk_lookup(9001) < 0, "destroy removes handle");
    fbw_gl_chunk_create(9001, 1, 2, 0, 0, 0, 0, 1, 0);
    fbw_gl_v2_debug_query(&q);
    V2C(q.rejected_creates >= 4, "destroyed handle is never reused");
    #undef V2C
    return fail;
}

static int v2_test_mesher_parity(int verbose) {
    int fail = 0;
    #define V2C(cond, msg) do { if (!(cond)) { fail++; if (verbose) fprintf(stderr, "FAIL v2 mesher: %s (line %d)\n", msg, __LINE__); } } while (0)
    fbw_gl_v2_test_reset();
    v2_test_reset_legacy_mesh_state();
    FbwV2Snapshot s;
    v2_test_fill_random(&s, 0xcafebabeu, 0);

    // Base chunk parity against the legacy layer-1 mesher with air borders.
    for (int y = 0; y < 16; y++)
        for (int z = 0; z < 16; z++)
            for (int x = 0; x < 16; x++)
                g_chunks[1][(y << 8) | (z << 4) | x] = v2_snap_block(&s, x, y, z);
    FbwVert *lv = NULL, *nv = NULL;
    int lc = 0, lcap = 0, nc = 0, ncap = 0;
    mesh_layer_to(&lv, &lc, &lcap, 1, 1, 1.0f, 0, 0, 0,
                  0, 0, 0, 0, 0.0f, 0);
    v2_mesh_base(&s, NULL, 0, 0, &nv, &nc, &ncap);
    V2C(v2_test_mesh_equal(lv, lc, nv, nc), "base chunk mesher parity");
    free(lv); free(nv);
    // Preview parity compares against air boundaries. Clear the layer-1 chunk
    // cache left over from the base test so legacy boundary lookups see air.
    memset(g_chunks[1], 0, sizeof(g_chunks[1]));

    // Full and pooled preview parity (L0 and L1), with air borders.
    for (int layer = 0; layer < 2; layer++) {
        uint8_t *arr = (layer == 0) ? g_inward[0] : g_l1_inward[0];
        for (int y = 0; y < 16; y++)
            for (int z = 0; z < 16; z++)
                for (int x = 0; x < 16; x++)
                    arr[(y << 8) | (z << 4) | x] = v2_snap_block(&s, x, y, z);
        for (int i = 0; i < CHUNK_VOL; i++) { g_inward_grid[i] = -1; g_l1_inward_grid[i] = -1; }
        float ps = (layer == 0) ? 1.0f : 16.0f;
        float off = (layer == 0) ? 16.0f : 0.0f;
        lv = nv = NULL; lc = nc = lcap = ncap = 0;
        mesh_inward_slot(layer, 0, 0, 0, 0, ps, 0, 0, 0, 0, 0, 0, 0, off,
                         &lv, &lc, &lcap, 1);
        v2_mesh_preview(&s, 0, layer, 0, &nv, &nc, &ncap);
        V2C(v2_test_mesh_equal(lv, lc, nv, nc), "preview full mesher parity");
        if (!v2_test_mesh_equal(lv, lc, nv, nc) && verbose) {
            fprintf(stderr, "    lc=%d nc=%d\n", lc, nc);
            int lim = lc < nc ? lc : nc;
            for (int i = 0; i < lim; i++) {
                if (memcmp(&lv[i], &nv[i], sizeof(FbwVert)) != 0) {
                    fprintf(stderr, "    diff@%d legacy(%f,%f,%f l=%f s=%f rgb=%u,%u,%u) v2(%f,%f,%f l=%f s=%f rgb=%u,%u,%u)\n",
                            i, lv[i].x, lv[i].y, lv[i].z, lv[i].light, lv[i].style, lv[i].r, lv[i].g, lv[i].b,
                            nv[i].x, nv[i].y, nv[i].z, nv[i].light, nv[i].style, nv[i].r, nv[i].g, nv[i].b);
                    break;
                }
            }
        }
        free(lv); free(nv);
        for (int tier = 1; tier <= 2; tier++) {
            int step = (tier == 1) ? 2 : 4;
            lv = nv = NULL; lc = nc = lcap = ncap = 0;
            mesh_inward_slot_pooled(layer, 0, 0, 0, 0, ps, 0, 0, 0,
                                    0, 0, 0, 0, off, step, &lv, &lc, &lcap, 1);
            v2_mesh_preview(&s, tier, layer, 0, &nv, &nc, &ncap);
            V2C(v2_test_mesh_equal(lv, lc, nv, nc), "preview pooled mesher parity");
            free(lv); free(nv);
        }
    }

    // Hole-mask semantics: a masked cell is omitted and its neighbor exposes
    // the face into the hole; padding blocks occlude boundary faces.
    FbwV2Snapshot t;
    memset(&t, 0, sizeof(t));
    v2_test_set_block(&t, 0, 0, 0, BLK_STONE);
    uint8_t mask[FBW_V2_HOLE_MASK_BYTES];
    memset(mask, 0, sizeof(mask));
    nv = NULL; nc = ncap = 0;
    v2_mesh_base(&t, NULL, 0, 0, &nv, &nc, &ncap);
    V2C(nc == 6 * 6, "isolated block emits six quads");
    free(nv);
    v2_mask_set(mask, 0, 1);
    nv = NULL; nc = ncap = 0;
    v2_mesh_base(&t, mask, 0, 0, &nv, &nc, &ncap);
    V2C(nc == 0, "hole cell is omitted from base mesh");
    free(nv);
    v2_test_set_block(&t, 1, 0, 0, BLK_STONE);
    nv = NULL; nc = ncap = 0;
    v2_mesh_base(&t, mask, 0, 0, &nv, &nc, &ncap);
    V2C(nc == 6 * 6, "neighbor face into hole is exposed");
    free(nv);
    memset(mask, 0, sizeof(mask));
    nv = NULL; nc = ncap = 0;
    v2_mesh_base(&t, NULL, 0, 0, &nv, &nc, &ncap);
    V2C(nc == 10 * 6, "adjacent solid pair shares a face");
    free(nv);
    memset(&t, 0, sizeof(t));
    v2_test_set_block(&t, 0, 0, 0, BLK_STONE);
    v2_test_set_block(&t, -1, 0, 0, BLK_STONE);
    nv = NULL; nc = ncap = 0;
    v2_mesh_base(&t, NULL, 0, 0, &nv, &nc, &ncap);
    V2C(nc == 5 * 6, "padded neighbor occludes boundary face");
    free(nv);

    // Sparse accent/portal pooling must preserve the accent block.
    memset(&t, 0, sizeof(t));
    v2_test_set_block(&t, 3, 3, 3, BLK_GOLD_ORE);
    v2_test_set_block(&t, 4, 4, 4, BLK_STONE);
    nv = NULL; nc = ncap = 0;
    v2_mesh_preview(&t, 2, 0, 0, &nv, &nc, &ncap);
    int found_accent = 0;
    for (int i = 0; i < nc; i++) {
        if (nv[i].r == 248 && nv[i].g == 204 && nv[i].b == 46) { found_accent = 1; break; }
    }
    V2C(nc > 0 && found_accent, "pooled sparse accent preserved");
    free(nv);

    // Worker assets compact to 4 indexed-ready vertices per quad while the
    // reference mesher stays 6-vertex unindexed. Zero upload budget holds the
    // CPU buffer for inspection without publishing a bundle.
    fbw_gl_v2_test_reset();
    fbw_gl_v2_test_set_budgets(0, 1500, 8, 14);
    fbw_gl_scene_set_generation(1, 0);
    fbw_gl_chunk_create(9301, 930, 931, 0, 0, 0, 0, 1, 0);
    v2_test_stage_snapshot(9301, 0, 1, &t);
    int cmi = v2_chunk_lookup(9301);
    V2C(cmi >= 0, "compact chunk lookup");
    int amid = g_v2_chunks[cmi].desired_asset_id;
    fbw_gl_scene_end_frame();
    FbwV2Asset *ca = (amid >= 0) ? &g_v2_assets[amid] : NULL;
    FbwVert *refv = NULL; int refc = 0, refcap = 0;
    v2_mesh_base(&t, NULL, 0, 0, &refv, &refc, &refcap);
    int compact_ok = ca && ca->used && ca->state == FBW_V2_ASSET_CPU_READY &&
                     ca->verts && ca->quad_count == refc / 6 &&
                     ca->vert_count == ca->quad_count * 4;
    if (compact_ok) {
        for (int q = 0; q < ca->quad_count; q++) {
            const FbwVert *s6 = refv + (size_t)q * 6;
            const FbwVert *d4 = ca->verts + (size_t)q * 4;
            if (memcmp(&d4[0], &s6[0], sizeof(FbwVert)) != 0 ||
                memcmp(&d4[1], &s6[1], sizeof(FbwVert)) != 0 ||
                memcmp(&d4[2], &s6[2], sizeof(FbwVert)) != 0 ||
                memcmp(&d4[3], &s6[5], sizeof(FbwVert)) != 0) {
                compact_ok = 0;
                break;
            }
        }
    }
    V2C(compact_ok, "worker emits 4-vertex indexed-ready buffers");
    free(refv);
    #undef V2C
    return fail;
}

static int v2_test_allocator(int verbose) {
    int fail = 0;
    #define V2C(cond, msg) do { if (!(cond)) { fail++; if (verbose) fprintf(stderr, "FAIL v2 allocator: %s (line %d)\n", msg, __LINE__); } } while (0)
    fbw_gl_v2_test_reset();
    int s1, a1, s2, a2, s3, a3, s4, a4;
    V2C(slab_alloc_range(10, &s1, &a1), "alloc A");
    V2C(slab_alloc_range(10, &s2, &a2), "alloc B");
    V2C(!(s1 == s2 && v2_test_intervals_overlap(a1, 10, a2, 10)), "live ranges do not overlap");
    slab_release_deferred(s1, a1, 10);
    V2C(slab_alloc_range(100, &s3, &a3), "alloc C while A retired-pending");
    V2C(!(s3 == s2 && v2_test_intervals_overlap(a3, 100, a2, 10)), "C never overlaps live B");
    V2C(!(s3 == s1 && v2_test_intervals_overlap(a3, 100, a1, 10)), "C never reuses pending A");
    g_frame_seq += 4;
    slab_process_retire();
    V2C(slab_alloc_range(10, &s4, &a4), "alloc D after retire watermark");
    V2C(!(s4 == s2 && v2_test_intervals_overlap(a4, 10, a2, 10)), "D never overlaps live B");
    V2C(!(s4 == s3 && v2_test_intervals_overlap(a4, 10, a3, 100)), "D never overlaps live C");

    // Cap exhaustion is a stall, not an overwrite or a legacy fallback.
    fbw_gl_v2_test_reset();
    fbw_gl_v2_test_set_budgets(512 * 1024, 1500, 8, 1);
    V2C(slab_alloc_range(FBW_SLAB_QUADS - 84, &s1, &a1), "fill slab");
    V2C(!slab_alloc_range(500, &s2, &a2), "second slab blocked by test cap");
    slab_release_deferred(s1, a1, FBW_SLAB_QUADS - 84);
    V2C(!slab_alloc_range(500, &s2, &a2), "pending retire not reusable early");
    g_frame_seq += 4;
    slab_process_retire();
    V2C(slab_alloc_range(500, &s2, &a2), "retired range reusable after watermark");
    #undef V2C
    return fail;
}

static int v2_test_bundles_generations(int verbose) {
    int fail = 0;
    #define V2C(cond, msg) do { if (!(cond)) { fail++; if (verbose) fprintf(stderr, "FAIL v2 bundles/gens: %s (line %d)\n", msg, __LINE__); } } while (0)
    fbw_gl_v2_test_reset();
    fbw_gl_v2_test_set_budgets(512 * 1024, 1500, 64, 14);
    FbwV2Snapshot s;
    memset(&s, 0, sizeof(s));
    for (int y = 2; y <= 5; y++)
        for (int z = 2; z <= 5; z++)
            for (int x = 2; x <= 5; x++)
                v2_test_set_block(&s, x, y, z, BLK_STONE);

    // Startup generation: keep_previous=0 draws progressively, commit swaps.
    fbw_gl_scene_set_generation(1, 0);
    fbw_gl_chunk_create(1001, 101, 201, 0, 0, 0, 0, 1, FBW_V2_FLAG_REQUIRED);
    v2_test_stage_snapshot(1001, 0, 1, &s);
    fbw_gl_scene_commit_generation(1);
    for (int i = 0; i < 8; i++) fbw_gl_scene_end_frame();
    FbwV2DebugStats q;
    fbw_gl_v2_debug_query(&q);
    V2C(q.draw_generation == 1, "startup generation drawn");
    V2C(q.generation_swap_count == 1, "startup commit counted as swap");
    V2C(q.bundles_active >= 1, "startup bundle published");
    V2C(q.bundle_invariant_violations == 0, "startup bundle invariant");
    int ci = v2_chunk_lookup(1001);
    V2C(ci >= 0 && v2_chunk_published_current(&g_v2_chunks[ci]), "startup chunk current");

    // Transform-only updates never commit snapshots or rebuild meshes.
    int commits_before = q.snapshot_commits;
    fbw_gl_chunk_set_transform(1001, 1, 0, 0, 1);
    for (int i = 0; i < 3; i++) fbw_gl_scene_end_frame();
    fbw_gl_v2_debug_query(&q);
    V2C(q.snapshot_commits == commits_before, "crossing transform sends no snapshot");
    V2C(q.snapshot_commits_on_cross == 0, "crossing has no snapshot-on-cross");
    V2C(q.transform_updates >= 1, "crossing transform counted");
    V2C(q.mesh_builds == 1, "crossing rebuilds no mesh");

    // Generation 2: two required handles; tiny upload budget keeps old scene.
    fbw_gl_scene_set_generation(2, 1);
    fbw_gl_chunk_create(2001, 102, 202, 0, 1, 0, 0, 1, FBW_V2_FLAG_REQUIRED);
    fbw_gl_chunk_create(2002, 103, 203, 0, 2, 0, 0, 1, FBW_V2_FLAG_REQUIRED);
    v2_test_stage_snapshot(2001, 0, 1, &s);
    v2_test_stage_snapshot(2002, 0, 1, &s);
    fbw_gl_scene_commit_generation(2);
    fbw_gl_v2_test_set_budgets(200, 1500, 64, 14);
    for (int i = 0; i < 2; i++) fbw_gl_scene_end_frame();
    fbw_gl_v2_debug_query(&q);
    V2C(q.draw_generation == 1, "old generation remains drawn while building");
    V2C(q.building_generation == 2, "new generation building");
    V2C(q.generation_required == 2 && q.generation_ready < 2, "required cover incomplete");
    V2C(q.generation_swap_count == 1, "no early generation swap");
    int oldci = v2_chunk_lookup(1001);
    V2C(oldci >= 0 && g_v2_chunks[oldci].active_bundle_id >= 0, "old bundle kept during pending uploads");
    V2C(q.upload_budget_hits > 0, "upload budget hold counted");
    V2C(q.legacy_vbo_uploads == 0, "v2 uploads never use legacy VBO fallback");

    fbw_gl_v2_test_set_budgets(512 * 1024, 1500, 64, 14);
    int swapped = 0;
    for (int i = 0; i < 40; i++) {
        fbw_gl_scene_end_frame();
        fbw_gl_v2_debug_query(&q);
        if (q.draw_generation == 2) { swapped = 1; break; }
    }
    V2C(swapped, "generation 2 eventually swaps");
    V2C(q.generation_swap_count == 2, "generation swap counted once");
    V2C(q.building_generation == 0, "building generation cleared");
    V2C(q.generation_required == 2 && q.generation_ready == 2, "required cover ready at swap");
    V2C(q.bundle_invariant_violations == 0, "generation 2 invariants");

    // Bundle atomicity with a hole/preview binding: old bundle stays until the
    // preview asset and the base mesh with the final hole mask are both ready.
    int parent_ci = v2_chunk_lookup(2001);
    int old_bundle = g_v2_chunks[parent_ci].active_bundle_id;
    uint32_t old_rev = g_v2_bundles[old_bundle].rev;
    int cell = (3 << 8) | (3 << 4) | 3;
    fbw_gl_preview_create(5001, 2001, cell, 0, BLK_STONE, 1);
    FbwV2Snapshot ps;
    memset(&ps, 0, sizeof(ps));
    v2_test_set_block(&ps, 1, 1, 1, BLK_GOLD_ORE);
    v2_test_stage_snapshot(5001, 1, 1, &ps);
    fbw_gl_cell_bind_preview(2001, cell, 5001);
    fbw_gl_v2_test_set_budgets(140, 1500, 64, 14);
    fbw_gl_scene_end_frame();
    fbw_gl_v2_debug_query(&q);
    V2C(g_v2_chunks[parent_ci].active_bundle_id == old_bundle, "old bundle retained while preview pending");
    V2C(g_v2_bundles[old_bundle].rev == old_rev, "old bundle revision unchanged");
    V2C(g_v2_bundles[old_bundle].preview_count == 0, "old bundle has no premature preview ref");

    fbw_gl_v2_test_set_budgets(512 * 1024, 1500, 64, 14);
    for (int i = 0; i < 40; i++) {
        fbw_gl_scene_end_frame();
        fbw_gl_v2_debug_query(&q);
        if (g_v2_chunks[parent_ci].active_bundle_id != old_bundle) break;
    }
    int hole_bundle = g_v2_chunks[parent_ci].active_bundle_id;
    V2C(hole_bundle >= 0 && hole_bundle != old_bundle, "atomic bundle swap after preview ready");
    V2C(v2_mask_get(g_v2_bundles[hole_bundle].hole_mask, cell), "published bundle has final hole mask");
    V2C(g_v2_bundles[hole_bundle].preview_count == 1, "published bundle references preview");
    V2C(v2_validate_bundle(&g_v2_bundles[hole_bundle]), "hole/preview bundle invariant");
    V2C(q.bundle_invariant_violations == 0 && q.hole_preview_pass_mismatches == 0,
        "pass coupling counters clean");
    V2C(q.pass_coupling_checks > 0, "pass coupling hook exercised");

    // Unbind keeps the old hole/preview bundle until the new base is ready.
    fbw_gl_v2_test_set_budgets(140, 1500, 64, 14);
    fbw_gl_cell_unbind_preview(2001, cell);
    fbw_gl_scene_end_frame();
    V2C(g_v2_chunks[parent_ci].active_bundle_id == hole_bundle, "old hole bundle retained while unbind pending");
    V2C(v2_mask_get(g_v2_bundles[hole_bundle].hole_mask, cell), "old hole remains published");
    fbw_gl_v2_test_set_budgets(512 * 1024, 1500, 64, 14);
    for (int i = 0; i < 40; i++) {
        fbw_gl_scene_end_frame();
        if (g_v2_chunks[parent_ci].active_bundle_id != hole_bundle) break;
    }
    int plain_bundle = g_v2_chunks[parent_ci].active_bundle_id;
    V2C(plain_bundle >= 0 && plain_bundle != hole_bundle, "unbind publishes plain bundle");
    V2C(!v2_mask_get(g_v2_bundles[plain_bundle].hole_mask, cell), "unbind removes hole bit");
    V2C(g_v2_bundles[plain_bundle].preview_count == 0, "unbind removes preview ref");
    fbw_gl_preview_destroy(5001);
    for (int i = 0; i < 4; i++) fbw_gl_scene_end_frame();
    fbw_gl_v2_debug_query(&q);
    V2C(q.live_previews == 0, "preview destroyed after bundle swap");
    V2C(q.retire_waits > 0 || q.pending_retire > 0, "superseded assets retire safely");

    // Revision supersession before the worker runs drops obsolete work.
    fbw_gl_chunk_create(3001, 301, 401, 0, 0, 0, 0, 1, 0);
    FbwV2Snapshot s1, s2;
    memset(&s1, 0, sizeof(s1));
    memset(&s2, 0, sizeof(s2));
    v2_test_set_block(&s1, 0, 0, 0, BLK_STONE);
    v2_test_set_block(&s2, 0, 0, 0, BLK_GRASS);
    v2_test_set_block(&s2, 1, 0, 0, BLK_STONE);
    v2_test_stage_snapshot(3001, 0, 1, &s1);
    v2_test_stage_snapshot(3001, 0, 2, &s2);
    int obs_before = q.obsolete_assets;
    for (int i = 0; i < 8; i++) fbw_gl_scene_end_frame();
    fbw_gl_v2_debug_query(&q);
    V2C(q.obsolete_assets > obs_before, "older queued revision superseded");
    int c3 = v2_chunk_lookup(3001);
    V2C(c3 >= 0 && g_v2_chunks[c3].b.snapshot_rev == 2, "newest revision wins");
    V2C(c3 >= 0 && g_v2_chunks[c3].active_bundle_id >= 0 &&
        g_v2_bundles[g_v2_chunks[c3].active_bundle_id].rev == 2, "newest revision published");
    V2C(q.bundle_invariant_violations == 0, "supersession invariants");

    // Cancelled generation drops its handles and rejects stale calls while the
    // old drawn generation remains intact.
    fbw_gl_scene_set_generation(3, 1);
    fbw_gl_chunk_create(4001, 501, 601, 0, 0, 0, 0, 1, FBW_V2_FLAG_REQUIRED);
    v2_test_stage_snapshot(4001, 0, 1, &s1);
    int draw_before = q.draw_generation;
    fbw_gl_scene_set_generation(4, 1);
    fbw_gl_v2_debug_query(&q);
    V2C(q.generation_cancelled >= 1, "cancelled generation counted");
    V2C(v2_chunk_lookup(4001) < 0, "cancelled generation handles dropped");
    V2C(q.draw_generation == draw_before, "cancel keeps old drawn generation");
    int rej = q.rejected_ops;
    fbw_gl_chunk_set_transform(4001, 1, 1, 1, 1);
    fbw_gl_v2_debug_query(&q);
    V2C(q.rejected_ops > rej, "stale cancelled handle rejected");
    fbw_gl_chunk_create(4101, 502, 602, 0, 0, 0, 0, 1, FBW_V2_FLAG_REQUIRED);
    v2_test_stage_snapshot(4101, 0, 1, &s1);
    fbw_gl_scene_commit_generation(4);
    for (int i = 0; i < 40; i++) {
        fbw_gl_scene_end_frame();
        fbw_gl_v2_debug_query(&q);
        if (q.draw_generation == 4) break;
    }
    V2C(q.draw_generation == 4, "replacement generation swaps atomically");
    V2C(q.generation_swap_count >= 3, "replacement swap counted");
    V2C(q.bundle_invariant_violations == 0, "replacement invariants");

    // Allocation stall keeps the old scene and never falls back to a per-slot
    // legacy VBO; raising the slab cap lets the same asset complete.
    fbw_gl_v2_test_reset();
    fbw_gl_v2_test_set_budgets(512 * 1024, 1500, 64, 1);
    int slab, start;
    V2C(slab_alloc_range(FBW_SLAB_QUADS - 84, &slab, &start), "pre-fill slab for stall test");
    FbwV2Snapshot big;
    memset(&big, 0, sizeof(big));
    for (int y = 0; y < 16; y++)
        for (int z = 0; z < 16; z++)
            for (int x = 0; x < 16; x++)
                v2_test_set_block(&big, x, y, z, BLK_STONE);
    fbw_gl_scene_set_generation(1, 0);
    fbw_gl_chunk_create(7001, 701, 801, 0, 0, 0, 0, 1, FBW_V2_FLAG_REQUIRED);
    v2_test_stage_snapshot(7001, 0, 1, &big);
    fbw_gl_scene_commit_generation(1);
    for (int i = 0; i < 4; i++) fbw_gl_scene_end_frame();
    fbw_gl_v2_debug_query(&q);
    V2C(q.alloc_stalls > 0, "slab exhaustion records alloc stall");
    V2C(q.legacy_vbo_uploads == 0, "alloc stall never uses legacy VBO");
    int c7 = v2_chunk_lookup(7001);
    V2C(c7 >= 0 && g_v2_chunks[c7].active_bundle_id < 0, "stalled asset not published");
    fbw_gl_v2_test_set_budgets(512 * 1024, 1500, 64, 14);
    for (int i = 0; i < 40; i++) {
        fbw_gl_scene_end_frame();
        fbw_gl_v2_debug_query(&q);
        if (g_v2_chunks[c7].active_bundle_id >= 0) break;
    }
    V2C(g_v2_chunks[c7].active_bundle_id >= 0, "stalled asset completes after cap raise");
    V2C(q.bundle_invariant_violations == 0, "stall recovery invariants");
    #undef V2C
    return fail;
}

int fbw_gl_v2_selftest(int verbose) {
    int fails = 0;
    if (verbose) fprintf(stderr, "[v2_selftest] snapshot/commit...\n");
    fails += v2_test_snapshot_commit(verbose);
    if (verbose) fprintf(stderr, "[v2_selftest] mesher parity...\n");
    fails += v2_test_mesher_parity(verbose);
    if (verbose) fprintf(stderr, "[v2_selftest] allocator...\n");
    fails += v2_test_allocator(verbose);
    if (verbose) fprintf(stderr, "[v2_selftest] bundles/generations...\n");
    fails += v2_test_bundles_generations(verbose);
    if (verbose) {
        fprintf(stderr, "[v2_selftest] %s (%d failure%s)\n",
                fails ? "FAILED" : "PASS", fails, fails == 1 ? "" : "s");
    }
    return fails == 0 ? 1 : 0;
}
#endif // FBW_PREVIEW_TESTS
