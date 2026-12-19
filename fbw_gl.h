#ifndef FBW_GL_H
#define FBW_GL_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// Lifecycle & viewport
void fbw_gl_set_viewport(int w, int h, int depth, int biome, int flash_rgb, int flash_ms);
void fbw_gl_set_camera(int px_mm, int py_mm, int pz_mm,
                       int yaw_mrad, int pitch_mrad, int roll_mrad, int anim_ms);

// Chunk & multi-scale parent synchronization (4 u8 blocks packed per u32)
// Supports layer 0 (active 1x) + layers 1..5 (16x..1048576x outward scales)
void fbw_gl_set_parent_meta(int layer, int valid, int bx, int by, int bz, int biome);
void fbw_gl_push_chunk_quad(int layer, int qidx, int packed4);
void fbw_gl_set_neighbor_meta(int nb, int valid, int dx, int dy, int dz, int biome);
void fbw_gl_push_neighbor_quad(int nb, int qidx, int packed4);
void fbw_gl_mark_chunks_dirty(void);

// Inward LOD sub-chunk synchronization (1/16x nested blocks inside Layer 0, and 1x inside Layer 1)
void fbw_gl_set_inward_meta(int slot, int valid, int bx, int by, int bz, int biome);
void fbw_gl_push_inward_quad(int slot, int qidx, int packed4);
void fbw_gl_set_l1_inward_meta(int slot, int valid, int bx, int by, int bz, int biome);
void fbw_gl_push_l1_inward_quad(int slot, int qidx, int packed4);
void fbw_gl_set_lod_config(int disable_lod, int lod_dist_level);
void fbw_gl_set_render_opts(int chunk_grid, int dark_caves);
void fbw_gl_push_light(int x_mm, int y_mm, int z_mm, int rgb, int rad_mm);
void fbw_gl_mark_inward_dirty(void);

// Dynamic per-frame geometry
void fbw_gl_clear_dynamic(void);
void fbw_gl_push_entity(int kind, int x_mm, int y_mm, int z_mm, int hp, int max_hp, int freeze_ms);
void fbw_gl_push_shot(int x_mm, int y_mm, int z_mm, int rgb);
void fbw_gl_push_particle(int x_mm, int y_mm, int z_mm, int rgb);
void fbw_gl_push_beam(int active, int x1_mm, int y1_mm, int z1_mm,
                      int x2_mm, int y2_mm, int z2_mm, int rgb);

// Render 3D scene and cleanly restore GL state for CNFG 2D HUD overlay
void fbw_gl_render_3d(void);

// Debug/observability API for preview tooling and on-device diagnostics.
// Pure C (not part of the Goose FFI); gameplay never reads these values.
#define FBW_GL_DEBUG_ABI 1
#define FBW_GL_PASS_COUNT 10
// Pass indices: 0 sky, 1 macro3_far, 2 macro3_near, 3 macro2_far,
// 4 macro2_near, 5 l1_far, 6 l1_near, 7 l0_far, 8 l0_near, 9 dynamic
typedef struct {
    int abi;
    int depth_bits;        // GL_DEPTH_BITS of the live context
    int shader_highp;      // 1 = FBW_HP highp path, 0 = mediump fallback
    int gl_ready;
    // Per-frame counters (reset at the start of each render_3d)
    int frame_index;
    int draw_calls;
    int draw_vertices;
    int draw_triangles;
    int draw_elements_calls;
    int upload_bytes;
    int upload_calls;
    int buffer_data_calls;
    int buffer_subdata_calls;
    int pass_calls[FBW_GL_PASS_COUNT];
    int pass_vertices[FBW_GL_PASS_COUNT];
    int t_rebuild_us;      // scene rebuild + upload inside render_3d
    int t_dynamic_us;      // dynamic geometry build/upload
    int t_upload_us;       // accumulated GL upload call time
    int t_render_us;       // total render_3d wall time
    // Lifetime statistics
    int lifetime_frames;
    int t_render_max_us;
    int t_render_avg_us;
    int mesh_builds;
    int mesh_verts_emitted;
    int mesh_quads_emitted;
    int gl_buffer_data_total;
    int gl_buffer_subdata_total;
    int upload_bytes_total;
    // Resident renderer state snapshot
    int l0_shell_verts;
    int l1_shell_verts;
    int band2_verts;
    int band3_verts;
    int neighbor_valid;
    int neighbor_with_geo;
    int neighbor_dirty;
    int inward_valid;
    int inward_grid_on;
    int inward_dirty;
    int inward_with_geo;
    int l1_inward_valid;
    int l1_inward_grid_on;
    int l1_inward_dirty;
    int l1_inward_with_geo;
    int dynamic_verts;
    int lights;
    int entities;
    int index_mode;        // 0 legacy unindexed VBOs, 1 indexed arena
    int slab_bytes_used;
    int slab_bytes_total;
    int slabs;
    // GL state after render_3d (rawdraw CNFG 2D handshake check; queried live)
    int gl_state_array_buffer;
    int gl_state_element_buffer;
    int gl_state_program;
    int gl_state_depth_test;
    int gl_state_depth_mask;
    int gl_state_cull_face;
    int gl_state_blend;
    int gl_state_attrib2;
    int gl_state_handshake_ok;
} FbwGlDebugStats;

void fbw_gl_debug_query(FbwGlDebugStats *out);
void fbw_gl_debug_reset(void);

#ifdef __cplusplus
}
#endif

#endif
