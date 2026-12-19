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
// ABI 2 (R0): adds v2 bundle/generation/handle/crossing/upload assertion
// counters below. v2-only fields stay zero/stubs until R1/R2 wire the v2 core;
// legacy path counters (slot_scans, legacy_vbo_uploads, alloc_stalls) report
// the current implementation so R0 scripts can observe baseline behavior.
#define FBW_GL_DEBUG_ABI 2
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
    // R0 assertion / invariant counters (lifetime totals, reset by
    // fbw_gl_debug_reset). Names match the ES3 migration spec §16.8.
    // Registry/bundle/generation/worker/crossing counters are v2-only stubs
    // (0) until R1/R2; legacy_vbo_uploads, alloc_stalls and slot_scans are
    // instrumented on the current legacy path without changing behavior.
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
} FbwGlDebugStats;

void fbw_gl_debug_query(FbwGlDebugStats *out);
void fbw_gl_debug_reset(void);

#ifdef FBW_PREVIEW_TESTS
// Preview-only synthetic C test harness entry point (compiled only into the
// headless preview via -DFBW_PREVIEW_TESTS; never part of the Goose FFI or
// app build). Returns 0 on success, number of failed checks otherwise.
// R0 validates stats/ABI/reset and invariant-counter plumbing here; R1 extends
// this with mesher-parity, allocator/retire, bundle-atomicity and generation-
// swap probes (see ES3 spec §9.1, §16.9 R0).
int fbw_gl_preview_selftest(void);
#endif

// ---------------------------------------------------------------------------
// v2 single-owner scene path (integer-only contract; parallel C-side path)
// Kept separate from the legacy rendering path until the Goose switch (R2).
// ---------------------------------------------------------------------------
#define FBW_GL_V2_SNAPSHOT_DIM 18
#define FBW_GL_V2_SNAPSHOT_BYTES 5832
#define FBW_GL_V2_SNAPSHOT_WORDS 1458

// Scene-generation transition barrier.
void fbw_gl_scene_set_generation(int generation, int keep_previous);
void fbw_gl_scene_commit_generation(int generation);

// Frame/global view state.
void fbw_gl_scene_begin_frame(int w, int h, int depth, int biome,
                              int flash_rgb, int flash_ms);
void fbw_gl_scene_set_camera(int px_mm, int py_mm, int pz_mm,
                             int yaw_mrad, int pitch_mrad, int roll_mrad, int anim_ms);
void fbw_gl_scene_set_options(int disable_lod, int lod_dist_level,
                              int view_radius, int chunk_grid, int dark_caves);

// Canonical chunk handles. band = 0..5 (16^band scale). flags bit0 = REQUIRED_COVER.
void fbw_gl_chunk_create(int handle, int key_lo, int key_hi, int band,
                         int bx, int by, int bz, int biome, int flags);
void fbw_gl_chunk_push_snapshot_quad(int handle, int qidx, int packed4);
void fbw_gl_chunk_push_snapshot_words4(int handle, int qidx0,
                                       int w0, int w1, int w2, int w3);
void fbw_gl_chunk_commit_snapshot(int handle, int content_rev);
void fbw_gl_chunk_set_transform(int handle, int bx, int by, int bz, int biome);
void fbw_gl_chunk_destroy(int handle);

// Immutable inward preview variants. tier: 0 full 16^3, 1 8^3, 2 4^3.
void fbw_gl_preview_create(int preview_handle, int parent_handle, int cell_idx,
                           int tier, int block_id, int biome);
void fbw_gl_preview_push_snapshot_quad(int preview_handle, int qidx, int packed4);
void fbw_gl_preview_push_snapshot_words4(int preview_handle, int qidx0,
                                         int w0, int w1, int w2, int w3);
void fbw_gl_preview_commit(int preview_handle, int content_rev);
void fbw_gl_preview_destroy(int preview_handle);

// Desired cell binding; C derives the base chunk hole mask from current bindings.
void fbw_gl_cell_bind_preview(int parent_handle, int cell_idx, int preview_handle);
void fbw_gl_cell_unbind_preview(int parent_handle, int cell_idx);

// End-of-frame publish point: worker meshing, budgeted uploads, atomic bundle
// publication, generation barrier and deferred retirement.
void fbw_gl_scene_end_frame(void);

// Pure-C debug/observability for the v2 core (never read by gameplay).
typedef struct {
    int abi;
    int live_chunks;
    int live_previews;
    int staged_snapshots;
    int committed_snapshots;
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
    int worker_pending;
    int mesh_builds;
    int mesh_quads;
    int asset_cpu_bytes;
    int asset_gpu_bytes;
    int upload_bytes;
    int upload_calls;
    int upload_budget_hits;
    int alloc_stalls;
    int legacy_vbo_uploads;
    int slot_scans;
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
    int pending_retire;
    int draw_generation;
    int building_generation;
    int generation_required;
    int generation_ready;
    int generation_swap_count;
    int generation_cancelled;
    int slab_bytes_used;
    int slab_bytes_total;
    int slabs;
} FbwV2DebugStats;

void fbw_gl_v2_debug_query(FbwV2DebugStats *out);

#ifdef FBW_PREVIEW_TESTS
// Preview/test-only synthetic harness hooks (not part of Goose FFI/gameplay).
void fbw_gl_v2_test_reset(void);
void fbw_gl_v2_test_set_budgets(int upload_bytes, int upload_us,
                                int mesh_jobs, int max_slabs);
int fbw_gl_v2_selftest(int verbose);
#endif

#ifdef __cplusplus
}
#endif

#endif
