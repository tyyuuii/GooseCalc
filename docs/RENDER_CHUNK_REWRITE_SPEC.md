# Fractal Block World — Renderer & Chunk Architecture Rewrite Specification

Status: **proposed architecture / rewrite plan** (replaces incremental patching of the current LOD/chunk-sync layer).
Scope: 3D renderer (`fbw_gl.c`), renderer state protocol, renderer-related transient chunk/LOD sync in
`src/fbw_mobile.goose` / `src/fbw_core.goose`, plus the approved gameplay/UI/logic fixes in Part II
(§16 world-map and growth continuity; §17 Fractal Descent hidden-objective lockout fix).
Out of scope beyond Part II: other gameplay rules, world/content generation output, save format,
block/entity IDs, calculator, audio.

> **Superseded technology note (2026-12-19):** the OpenGL ES 2.0 / GLSL ES 1.00 constraint in §4.3,
> §8.3, §11 and §15, and the context/version assumptions throughout this plan, are superseded by
> [`docs/RENDER_ES3_MIGRATION_SPEC.md`](RENDER_ES3_MIGRATION_SPEC.md). The v2 single-owner data model,
> bundle semantics, depth doctrine, test corpus and phases here remain the foundation; the ES3 spec
> defines the target runtime (ES 3.2→3.1→3.0 with deliberate ES2 fallback), shared GL platform layer,
> VAO/slab implementation details, remaining glitch fixes and completion gates. Where the two
> documents differ on graphics API or shader version, the ES3 migration spec wins.

---

## 1. Executive summary

The current fractal renderer works feature-wise, but its chunk/LOD layer is a collection of mutable
slot arrays, per-quad FFI pushes, dual skip grids, fixed per-frame budgets and cross-chunk lookups shared
between Goose and C. Correctness depends on the exact order of many incremental mutations. That design
cannot be made reliably hole-free or fast by adding more ready flags; it needs a **single-owner,
atomic-commit architecture**.

This specification defines:

1. **A single render scene protocol** — Goose owns simulation/world data and submits immutable,
   generation-stamped chunk snapshots and preview variants; C owns transforms, mesh building, VBO memory,
   LOD binding and drawing. No slot data or mesh/readiness state is split across both sides.
2. **Canonical chunk identities and handles** — no in-place slot reuse, no coordinate-only meta hacks,
   no geometry rebuilt or moved because a chunk crossed a boundary.
3. **Padded chunk snapshots** — meshing is a pure function of one 18×18×18 snapshot plus a LOD variant,
   eliminating hidden cross-chunk culling/AO/remesh dependencies.
4. **One visible owner per block cell** — a cell is drawn either by the coarse chunk shell or by an inward
   preview, never by neither and never by both. Preview visibility is baked into an atomically swapped
   render bundle.
5. **GPU-friendly indexed meshes in slab VBO/IBO arenas** — no per-mesh `glBufferData` churn, no
   unindexed 6-vertex quads, bounded uploads, background CPU meshing, compact vertices.
6. **16-bit-safe depth architecture** — all scale bands use tight, split near/far depth ranges with
   disjoint/overlapped-pass rules, and all bands are verified under a 16-bit EGL depth buffer.
7. **Observability and deterministic regression** — per-stage timers/counters and scripted probes for
   space approach, shrink entry, nested tutorial approach, chunk crossings, LOD toggles and block edits.

The rewrite is staged behind a compatibility adapter so each phase can be verified independently and the
game remains playable throughout.

---

## 2. Observed failure modes and target repros

Reported symptoms and the classes of failure they map to:

| Repro / symptom | Likely failure class | Acceptance requirement after rewrite |
| --- | --- | --- |
| In space, fly toward the Ying Planet/tutorial block: the large block appears to jump away in chunk-sized steps, then snap back, then vanish, then reappear before entry. | Stale/reused inward slot or neighbor coordinates; shell skipped while preview VBO is stale/empty; dual residency owners disagree; chunk crossing/coordinate shift. | Smooth silhouette/position continuity at every frame. No 16-unit jumps, no holes, no disappearance. Coarse block or its fully ready preview is always visible until the physical entry transition. |
| Enter the planet/tutorial and approach nested subdivisible blocks: nested blocks glitch similarly. | Same inward LOD issues at Layer 0/1, plus shell remesh and preview swap not atomic. | Same continuity requirement at depth 0, 1, 2+ and in every biome. |
| Turning the camera makes nearby inward detail appear/disappear. | View-dependent residency churn and hard eviction without state-coupled swap. | Turning never changes preview residency decisions (distance-based with hysteresis). |
| Crossing a chunk boundary causes geometry to move by 16 blocks, pop, or show stale seams. | In-place neighbor coordinate mutation, translation-MVP/meta mismatch, slot reuse, neighbor/active boundary coupling. | Crossings in ±X/±Y/±Z at positive, zero and negative depths keep all surviving chunk geometry fixed in world space; only the active chunk boundary bookkeeping and newly needed chunks change. |
| Shrinking/growing causes blocks to disappear/remesh hitches. | Depth change triggers full resync, 342-neighbor remesh, fixed budgets and non-atomic shell/preview changes. | Depth transition commits new handles + transforms + snapshots atomically within a bounded frame budget; no blank frame; no >33 ms stall on the reference device. |
| Block edits near chunk borders cause flicker/seams. | Direct neighbor lookup by C and ad hoc "touching neighbor" invalidation. | Editing a block dirties only the owning chunk snapshot and its six padded neighbor snapshots; rebuild is atomic per chunk. |
| 3D flicker / z-fighting at distance, especially in APK (16-bit depth) but not preview (24-bit). | One detail depth range (near 0.20, far 480+) for all L0/neighbors/Layer1 and 16-bit depth. | With an EGL 16-bit depth buffer, no z-fighting on valid non-coplanar block surfaces at any drew distance; depth quantization stays below a defined bound per pass. |

The space/planet repro must be captured in an automated scripted sequence before implementation begins
(see §12), because it exercises **all** failure classes at once: inward previews, shrink/depth transition,
neighbor streaming, coordinate shifts and 16-bit depth.

---

## 3. Current architecture autopsy

### 3.1 Files and ownership today

- `src/fbw_core.goose`
  - World state, frame stack (`pos_stack`, `neg_stack`, `ScaleFrame`), active chunk `blocks[4096]`.
  - `generate_chunk_blocks_to()`, `resolve_neighbor_chunk()`, pending neighbor resolver.
  - Shrink/grow and chunk-crossing logic (`shrink_into_ex`, `grow_out_axis`, `step_air_single_axis`).
  - Inward preview voxel generation (`resolve_subchunk_slot` into `inward_blocks[256]`).
- `src/fbw_mobile.goose`
  - `sync_chunks_to_gl`: incremental active/parent/neighbor meta + quad pushes, with `sync_*` shadow
    arrays (`sync_nb_valid/gen/dx/dy/dz/biome`).
  - `sync_inward_to_gl`: separate L0/L1 inward slot residency, eviction and per-frame upload budgets,
    with its own `inw_*`, `l0_slot_grid`, `l1_slot_grid`, candidate arrays and hysteresis.
- `fbw_gl.c`
  - Duplicate voxel stores: `g_chunks[6][4096]`, `g_neighbors[342][4096]`,
    `g_inward[256][4096]`, `g_l1_inward[64][4096]` (~2.7 MiB static before VBOs).
  - Per-slot mesh VBOs, skip grids (`g_inward_grid`, `g_l1_inward_grid`), readiness flags
    (`g_inw_ready`, `g_l1_inw_ready`), draw-coordinate mirrors, tier arrays, dirty flags.
  - Main-thread meshing: `mesh_layer_to`, `mesh_neighbor_to`, `mesh_inward_slot`,
    `mesh_inward_slot_pooled`.
  - A monolithic `fbw_gl_render_3d` with depth clears between macro bands, but one detail pass for
    L0 + neighbors + Layer 1 + inward previews + dynamic objects.
- `fbw_gl.h` / `src/fbw_bridge.goose`: the current FFI surface (viewport, camera, per-layer/neighbor/
  inward meta+quads, LOD config, lights, dynamic push, render).

### 3.2 Measured / structural issues

1. **Split-brain ownership.**
   - Goose owns simulation blocks and residency/eviction decisions; C owns duplicate voxel copies,
     meshes, skip grids and readiness. Correct drawing requires both to agree on slot validity,
     coordinates, content generation and draw order every frame.
   - Every new feature is implemented as another `dirty` flag, another meta call ordering rule, or
     another shadow-array check. There is no invariant that can be verified in one place.

2. **In-place slot reuse with mutable metadata.**
   - Neighbor slots (342) and inward slots (256 + 64) are reused. C has special rules for
     "coordinate-only meta move" vs "invalidate then refill". Old VBOs, old counts, old draw coordinates,
     grid membership and tier state must all be updated in the right order.
   - Any missed invalidation or ordering mistake draws old geometry at a new location or skips the
     coarse shell before the replacement exists. That produces exactly the block receding/snapping/
     disappearing behavior.

3. **Dual LOD skip/readiness logic.**
   - `refresh_inward_grid()` marks active-chunk blocks as skipped in the coarse shell, and `inward_occ`
     also consults that grid. The shell and inward preview are separate meshes/VBOs updated under
     separate dirty flags and budgets. A frame can observe a shell skip without a drawable preview
     (hole) or both (overlap/z-fighting). The recent readiness flags only close some timing windows;
     they do not eliminate the split ownership or the non-atomic swap.

4. **Cross-chunk coupling during meshing.**
   - `mesh_layer_to`, `mesh_neighbor_to`, `inward_occ` and AO lookups call `chunk_at`, `chunk_occ`,
     `nb_chunk_occ`, `is_l1_covered_by_neighbor` and neighbor hash-map lookups live while meshing.
   - Therefore a chunk mesh depends on other chunks' blocks, coordinates, validity and the active chunk
     content. Editing one block or loading/moving a neighbor requires ad hoc invalidation
     (`mark_l0_inward_around_block`, `mark_touching_neighbors_dirty`, `g_active_chunk_dirty`,
     re-dirtying all L1 inward slots), which is fragile and causes remesh cascades.

5. **Fragmented coordinate spaces.**
   - Active chunk/shell vertices are emitted in world coordinates.
   - Neighbor vertices are local with a translated MVP; inward preview vertices are local with stored
     `g_inw_draw_x/y/z`; Layer-1 inward stores `-parent*16 + cell*16`; parent origins are recomputed in
     `compute_parent_origins`.
   - Geometry position, metadata position, shell hole position and draw-culling AABB are separate state.
     A mismatch moves geometry by 16 or 256 units and looks like a "chunk-style" teleport.

6. **Depth precision is structurally insufficient on 16-bit devices.**
   - Rawdraw Android requests `EGL_ZBITS 16` (`CNFGEGLDriver.c`); the preview requests 24-bit depth, so
     APK-only flicker cannot be reproduced by current captures.
   - Detail pass uses one projection with near `0.20`, far `480+` for L0, neighbors and Layer 1.
     For 16-bit depth, approximate depth quantization is `z² / (near × 65536)` world units:
     - at z = 100: `10000 / (0.20 × 65536) ≈ 0.76` units;
     - at z = 300: `90000 / (0.20 × 65536) ≈ 6.9` units;
     - at z = 450: `~15.4` units (almost one whole 16-unit Layer-1 block).
   - Macro bands already clear depth per band, but the detail band does not split Layer 1 from L0 or
     split near/far, so this is a solved-in-principle problem not yet applied to the hardest band.

7. **GPU/CPU efficiency defects.**
   - `FbwVert` is 32 bytes and every quad is 6 unindexed vertices = 192 B/quad. No index buffers; no
     shared vertices; greedy merging is 2D per slice only.
   - Every rebuilt chunk/slot calls `glBufferData` on its own VBO (buffer reallocation + potential
     pipeline sync) on the main thread, every frame when dirty.
   - Meshing runs synchronously in `fbw_gl_render_3d` under fixed *object-count* budgets
     (`24` neighbors, `16` L0 inward, `6` L1 inward), not time/byte budgets. When streaming/resolving
     matches the cap or a depth change dirties everything, frames spike.
   - The renderer loops all 342 neighbors every frame in sync, resolution, rebuilding and drawing;
     queues up to 256 L0 + 64 L1 preview scans over 4096 cells each; builds meshes for off-screen chunks
     that are culled only at draw time.
   - Static memory is duplicated between Goose and C (~2.4 MiB Goose voxel arrays + ~2.7 MiB C voxel
     arrays before mesh memory), and the band1 scratch can grow to large caps.

8. **No observability.**
   - No per-frame CPU timing breakdown, mesh queue depth, upload bytes, draw/triangle counts or
     resident-memory readout. Visual regression relies on ad hoc screenshots; shader animation and
     camera motion make naive pixel diffs noisy. There is no 16-bit-depth preview mode.

### 3.3 Why incremental fixes keep regressing

The current renderer's visible state is the result of a history of mutations (`meta`, `quad`,
`dirty`, `mark`, eviction, rebuild budgets) rather than a declaration of what should be drawn this frame.
Adding another flag can fix one window but creates another state combination (e.g. "slot valid but VBO
empty", "old VBO ready but grid says hidden", "shell rebuilt before preview ready"). The rewrite removes
the state combinations instead of enumerating them.

---

## 4. Goals, non-goals, constraints

### 4.1 Goals

- **Visual correctness:** no disappearing/popping/receding blocks, no holes, no double-drawn cell, no
  stale geometry at wrong coordinates, no seams from chunk borders, at every depth and LOD setting.
- **Frame-time stability:** bounded main-thread work per frame; no full-neighborhood remesh on ordinary
  crossings; mesh jobs budgeted by milliseconds/bytes with optional worker thread; smooth 60 FPS on the
  reference device (Mali-G51, 1280×720) and usable on 640×360.
- **16-bit-depth correctness on APK** without relying on a 24-bit depth buffer.
- **Clear ownership:** simulation world in Goose; render scene/mesh/GPU in C; one atomic commit point per
  changed chunk or preview bundle.
- **Deterministic, testable state machines** for chunk residency, mesh building, cell previews and
  resource retirement.
- **Preserve the game:** same block/content appearance and art direction, same HUD/2D integration,
  same preview tool and APK build workflow.

### 4.2 Non-goals (renderer track; see Part II for approved exceptions)

- Changing world/block generation output, biome rules, collision, shrink/grow/depth semantics, entities,
  progression, or save data — **except** the explicitly scoped growth/world-map and Descent
  hidden-objective/stability fixes in §16–§17.
- New art assets, new block/entity IDs, lighting overhaul, shadows, post-processing or Vulkan.
- Replacing rawdrawandroid or the JS/Java calculator.
- Rewriting the 2D HUD/menus beyond the map and objective-guidance additions in §16–§17.

### 4.3 Constraints / invariants

- **Gameplay/save compatibility:** `FBWS` v1 container, `FBW3` payload, save layout and gameplay behavior
  remain byte-compatible. New sync fields are transient (in-memory only).
- **Pure Goose simulation:** world generation and gameplay remain in `fbw_core.goose` /
  `fbw_mobile.goose` with no rendering dependency. No new Goose modules are required.
- **Integer-only FFI boundary:** all Goose↔C renderer calls pass integers; no f32/f64/pointers cross.
  New renderer FFI functions must be declared in `src/fbw_bridge.goose` and implemented with default
  visibility in `fbw_gl.c` (the preview host links the real `fbw_gl.c`, so it gets the implementations
  automatically; `src/calc_main.goose`/generated `calc_main.c` must not be hand-edited).
- **OpenGL ES / GLSL baseline (superseded — see `docs/RENDER_ES3_MIGRATION_SPEC.md`):** the original
  ES 2.0 / GLSL ES 1.00 constraint is replaced by an explicit OpenGL ES 3.x runtime path (GLSL ES
  3.00, VAOs, indexed slab meshes) with a tested ES 2.0 fallback. 16-bit-safe depth remains required.
- **rawdrawandroid state handshake:** after 3D rendering, restore GL state needed by CNFG 2D (attribute
  enables/pointers, array buffer 0, program 0, depth test off, depth mask false, cull off, blend on,
  correct blend func), plus the ES3 VAO/scissor/state save-restore contract defined in the migration
  spec. HUD overlays and modal screens must remain identical.
- **Build wiring:** if new C source files are introduced, update `Makefile` `SRC` and
  `tools/fbw_preview/fbw_preview.sh` dependency/compile lists together. Prefer keeping internals in
  `fbw_gl.c` unless size becomes unmanageable; the protocol is independent of file layout.
- **No behavior changes outside rendering/streaming scheduling.**

---

## 5. Target architecture

### 5.1 Layered data flow

```
┌──────────────────────────────────────────────────────────────────────┐
│ Goose simulation (pure logic, authoritative world)                  │
│  • frame stack / coordinates / depth / player / entities / gameplay │
│  • world block generation; chunk cache keyed by canonical key        │
│  • padded 18^3 chunk snapshots (own + 6 neighbors)                  │
│  • preview variant generation for requested subdivisible cells       │
│  • render sync queue (dirty snapshots, transforms, preview requests)│
└──────────────────────────┬───────────────────────────────────────────┘
                           │ integer-only FFI, immutable records, handles
                           ▼
┌──────────────────────────────────────────────────────────────────────┐
│ C render core (fbw_gl.c)                                              │
│  Scene registry: handle -> snapshot, transform, content_rev, state   │
│  Mesh scheduler: pure CPU build jobs from (snapshot, variant, mask)  │
│  GPU cache: indexed mesh slabs (VBO/IBO arena), atomic mesh bundles  │
│  Draw graph: sky -> macro bands -> Layer1 passes -> L0 passes -> dyn │
└──────────────────────────────────────────────────────────────────────┘
```

- **Unidirectional data flow:** Goose never reads renderer state for correctness decisions except
  optional debug/testing queries. C never calls back into Goose or reads Goose memory.
- **No shared lifetime:** Goose owns simulation data until it sends it; once a snapshot is committed,
  C owns its copy until handle destroy + frame retirement.
- **Atomic publish:** a chunk mesh or preview bundle becomes visible only after all of its GPU data is
  ready. Old geometry remains visible until the new geometry is ready and swapped in the same frame.
- **Transform ≠ geometry:** mesh vertices are always chunk-local. World placement is a model transform
  derived from a compact integer descriptor. Moving/recentering a chunk never touches vertex data.

### 5.2 Core entities and keys

- **ChunkKey (Goose):** deterministic 64-bit key identifying a world chunk:
  `(depth, biome, block id, frame chain/seed identity, sibling chunk offset)` hashed. It must include
  everything that can cause different block content at the same local coordinates. A simple robust
  definition is `hash(frame.seed at depth, depth, frame.bx/by/bz, chunk offset)` plus content lineage;
  collisions are resolved by handling only keys currently in the cache with a second verification field.
- **ChunkHandle (u32):** monotonically allocated when Goose first loads a chunk into the render cache.
  Never reused for a different key while resident (and wrap protect). Transforms/updates address the
  handle, not a dense slot.
- **ContentRevision (u32):** increments in Goose whenever block content of that chunk changes (load,
  edit, depth generation, delta application). Snapshot pushes carry the revision they represent.
- **PaddedSnapshot:** 18×18×18 bytes (including one-block border in every direction) for L0/L1
  meshing + AO. Sent only when its content changes. `18^3 = 5832` bytes (1458 packed u32 pushes).
- **PreviewHandle (u32):** handle for an immutable inward preview variant (parent handle, cell index,
  block id/seed, tier 0/1/2 = 16³/8³/4³). Its snapshot includes padding from the parent chunk boundary
  context so face culling at the cell border matches existing behavior.
- **MeshKey:** `(sourceHandle, contentRevision if chunk else tier/key, holeMaskVersion)`. A mesh is
  immutable once uploaded; variants are cached/retired by key.
- **RenderBundle:** the atomically drawn representation of one chunk:
  - base coarse indexed mesh (generated with the current hole mask for active preview cells);
  - ordered list of preview mesh references for those holes;
  - transform and AABB.
  A bundle is replaced as one unit; a chunk is never drawn with a shell from bundle A and previews from
  bundle B.

### 5.3 Explicit state machines

**Chunk registry (C):**

```
ABSENT --create(handle,key,transform)--> REGISTERED
REGISTERED --push snapshot(rev)--> SNAPSHOT_READY
SNAPSHOT_READY --commit(rev, mask)--> QUEUED --> BUILDING --> UPLOAD_PENDING --> ACTIVE
ACTIVE --new commit(rev/mask)--> QUEUED (old bundle stays ACTIVE/drawn until new is UPLOAD_PENDING)
ACTIVE --transform update--> ACTIVE (no remesh)
ACTIVE/… --destroy--> RETIRING --> freed at end of frame when not referenced by draw list
```

- Only the latest requested `(rev, mask)` matters while building; coalesce obsolete requests.
- A snapshot with no blocks still commits an empty mesh bundle quickly (nothing drawn).
- On create, C validates the handle is new; on destroy, stale future events for that handle are ignored
  via generation/epoch check.

**Cell preview state (C + Goose):**

```
SOLID
  └─ Goose requests preview (variant ready in Goose cache perhaps) --> C queues preview mesh upload
       ├─ preview mesh UPLOAD_PENDING: still draw SOLID (coarse cell present)
       └─ preview mesh READY: queue new base mesh with hole bit set
            └─ when BOTH preview mesh ready and new base bundle ready:
                 atomically ACTIVE_PREVIEW (bundles swapped in same frame)
ACTIVE_PREVIEW
  └─ Goose drops preview (or cell/chunk changes):
       queue base bundle without hole; while building still draw ACTIVE_PREVIEW;
       when ready swap atomically to SOLID; preview mesh becomes LRU/retire candidate
```

- **No skip grid / readiness mirror in C.** The base mesh's hole mask is the only source of truth for
  which cells are skipped, and it is part of the same bundle as the preview list.
- Coarse cell block data still exists in the snapshot; the hole mask tells the mesher to omit faces
  owned by the preview cell. If the preview list is empty, mask must be zero.
- Preview requests are made by Goose using distance thresholds + hysteresis + caps (view-independent
  candidate selection); C never makes residency decisions that require world generation.

---

## 6. Coordinate, transform and chunk-crossing model

### 6.1 Local vertices + explicit model transform

- **All GPU vertices are local to their chunk/cell.** Nominal chunk cube is `[0,16]³` for L0 chunks;
  Layer-1 chunks also `[0,16]³` with model scale 16; inward previews `[0,1]³` inside the cell with
  model scale 1 (or `[0,16]³` with scale 1/16; choose one canonical convention and keep shaders
  consistent). Recommended: mesh local coordinates remain in integer block units `[0,16]³` for all
  chunk/variant meshes, and the model transform carries the scale (`1.0`, `16.0`, `1/16`, etc.).
  This keeps meshing/AO code identical across bands and avoids per-type mesh coordinate variants.
- A **NodeTransform** is computed in C using `double` from integer fields supplied by Goose:
  `(band, scale, origin_x/y/z, rotation none/identity for chunks)`; only translation+uniform scale.
  It is converted to a float 4×4 matrix (compose `T * S`) and uploaded per node. For neighbor chunks,
  origins are relative to the current active-frame origin at that band's render scale, so coordinates
  stay small (within the band's extent) and float precision is safe.
- **No world coordinates are baked into vertex buffers.** No CPU remesh on landmark, parent origin or
  sibling-coordinate changes. Transform updates are O(1) uniform/model changes.

### 6.2 Canonical chunk addressing and crossing

- Goose maintains the active frame stack, but every chunk submitted to the renderer has a canonical key
  and a handle. Crossing a boundary (including multi-level crossings in `step_air_single_axis` and
  depth transitions in `shrink_into_ex` / `grow_out_axis`) is resolved **first** in simulation:
  1. compute the new frame stack / player position using existing gameplay logic (unchanged results),
  2. compute the new set of chunks needed around the player by canonical key; create handles only for
     keys not already resident, update transforms for surviving handles, destroy handles that left the
     configured radius,
  3. build/send snapshots for new/changed chunks and padding changes,
  4. commit the whole scene delta before `render_3d`.
- Because canonical keys identify world location/content, a chunk that stays in view across a crossing
  keeps the same handle and mesh. Only its transform and possibly its padded border snapshot change.
  There is no slot-remapping/`sync_nb_*` mirror.
- **Scene transform recenter:** renderer computes per-frame transforms relative to the current active
  frame at each band scale. A crossing changes origin by 16 (L0) / 16×scale (parents) in double C math;
  vertices are untouched. Tests must verify surviving chunk geometry is pixel-identical (for a fixed
  camera) before/after transform-only updates.
- **Padded snapshots and border updates:** when a chunk loads/unloads/edits, Goose updates the padded
  snapshot of that chunk and any loaded face-adjacent neighbor whose 18³ border includes the change.
  Snapshot updates carry the new content revision; C queues a remesh with the latest revision. No
  C-side neighbor lookups, no global all-neighbor cascade for edits or crossings.

### 6.3 Scene sync protocol (integer FFI v2)

Exact names can be adjusted during implementation; the semantics are the contract.
All calls are integers; packed quads use the existing four-blocks-per-u32 convention.

```
// Frame setup (replaces scattered viewport/camera/config calls in the new path)
void fbw_gl_scene_begin_frame(int w, int h, int depth, int biome,
                              int flash_rgb, int flash_ms);
void fbw_gl_scene_set_camera(int px_mm, int py_mm, int pz_mm,
                             int yaw_mrad, int pitch_mrad, int roll_mrad,
                             int anim_ms);
void fbw_gl_scene_set_options(int disable_lod, int lod_dist_level,
                              int view_radius, int chunk_grid, int dark_caves);

// Chunk lifecycle (handle allocated by Goose monotonically; 0 invalid)
void fbw_gl_chunk_create(int handle, int band, int key_lo, int key_hi,
                         int scale_q, int ox_mm, int oy_mm, int oz_mm,
                         int biome);
// 18^3 padded snapshot, packed 4 bytes per push. push index 0..1457.
void fbw_gl_chunk_push_snapshot_quad(int handle, int qidx, int packed4);
void fbw_gl_chunk_commit_snapshot(int handle, int content_rev, int hole_mask_lo,
                                  int hole_mask_hi /* etc. or separate call */);
void fbw_gl_chunk_set_transform(int handle, int ox_mm, int oy_mm, int oz_mm);
void fbw_gl_chunk_destroy(int handle);

// Preview variants (16^3/8^3/4^3 pooled meshes with padded parent context)
void fbw_gl_preview_create(int preview_handle, int parent_handle, int cell_idx,
                           int tier, int block_id);
void fbw_gl_preview_push_snapshot_quad(int preview_handle, int qidx, int packed4);
void fbw_gl_preview_commit(int preview_handle, int valid);
void fbw_gl_preview_destroy(int preview_handle);

// Atomic cell bindings: renderer keeps old bundle until preview mesh + new base
// bundle are both ready, then publishes both together.
void fbw_gl_cell_bind_preview(int parent_handle, int cell_idx, int preview_handle);
void fbw_gl_cell_unbind_preview(int parent_handle, int cell_idx);
void fbw_gl_chunk_request_mask(int handle, int mask_lo, int mask_hi /*...*/);

void fbw_gl_scene_end_frame(void);   // retire unreferenced resources, debug stats
void fbw_gl_render_3d(void);         // draw current published scene
```

Notes:
- Fixed-point transform fields use millimeters (existing camera convention) or Q16.16; define one
  convention in the header. C converts to double and composes per-band model matrices relative to the
  band's active-frame origin given by Goose (`ox/oy/oz` are already relative to the current band
  origin; no parent-stack arithmetic is duplicated in C).
- `hole_mask` is a 4096-bit mask (512 bytes) sent as 128 i32 pushes when changed, or built implicitly
  from `cell_bind/unbind` messages. Prefer implicit: C maintains the current bound cell set per chunk,
  and computes the hole mask for the requested bundle; this removes mask transfer entirely.
- Legacy functions in `fbw_gl.h` are kept temporarily with a thin adapter in C that translates them to
  v2 registry/mesh operations. Goose migrates call sites phase by phase, then legacy API is removed.

---

## 7. Meshing and GPU resource architecture

### 7.1 Indexed greedy meshing

- Keep exact face/AO/material semantics of the current renderer so visual output preserves art direction.
- Mesh from the 18³ padded snapshot only; no global neighbor lookups. Face culling and corner AO read
  from the padded array. A padded snapshot guarantees border faces see the true neighbor occupancy at
  send time; border updates are handled by Goose snapshot dirtying.
- Emit **4 vertices + 6 indices per merged quad** (`GL_UNSIGNED_SHORT` indices; split meshes exceeding
  65,535 vertices into multiple index ranges or use 32-bit indices only if GLES2 extension guaranteed —
  prefer splitting). Expected >2× memory/bandwidth reduction versus 6 unindexed 32 B vertices.
- 2D greedy merge per face slice (existing behavior) with optional merge of identical coplanar quads
  across adjacent slices when material/light/AO/styles match (flat walls / large blocks). Verify against
  reference output; count reduction is secondary to determinism and speed.
- Vertex format proposal (to be finalized by a small benchmark):
  - local position: 3 × float32 (12 B) or quantized int16 ×3 (6 B, scale 1/1024) — float32 is portable
    and simple; optimize later if vertex bandwidth is measured as a bottleneck;
  - UV: 2 × uint16 or uint8 packed (greedy tiles use 0..1 and dimensions); needs exact existing
    `v_meta.x/y` semantics, including the `0.001` bleed offsets; preserve at least 16-bit quantization
    or float if visual tests require;
  - packed material/face/tier/style: uint16 (style + face*64 + tier offset fits current range);
  - packed light/AO and RGBA: uint8 ×4 colors + uint8 light;
  - target **20–24 B/vertex** vs current 32 B, plus indices ~3 B/quad equivalent → roughly 2–2.5× less
    GPU memory/traffic per visible quad.
- Block color/material lookup happens once in C at mesh build via the block table (compile-time table
  keyed by current IDs 0..59, not per-vertex switch); depth tint/fog/specular logic stays in shader with
  identical math and highp/mediump guards.
- Mesh build output records: vertex bytes, index bytes, vertex count, index count, face count, local
  AABB, source revision, build time.

### 7.2 Atomic mesh cache and GPU slab arena

- **Mesh cache:** per handle/variant key. States: `QUEUED`, `CPU_BUILT` (waiting upload), `UPLOADED`
  (belongs to a published/ready bundle), `RETIRED`. CPU build can run on a worker thread; GPU upload
  only on GL thread. Obsolete queued jobs are cancelled/coalesced by revision. A mesh is never mutated
  after upload; upload writes into a newly allocated slice then publishes atomically.
- **Slab allocator:** allocate a few large VBOs and IBOs (e.g., growable slabs of 4–8 MiB per band or
  one shared pair) at startup or on demand. `glBufferData` only when a slab is created/grown. Per-mesh
  upload uses `glBufferSubData` into aligned free blocks (e.g., 16-byte aligned, power-of-two/bucket
  free lists). Freed slices are reclaimed after the last frame that could reference them (retire queue
  / frame watermark). No per-chunk VBO, no per-frame `glBufferData`, bounded GPU memory with LRU
  eviction of non-visible/far meshes.
- **Upload budget:** main thread performs `glBufferSubData` for ready meshes under a time and byte cap
  per frame (initial target 0.75–1.5 ms and 256–512 KiB/frame; tune on device). Visible near chunks
  (active + immediate ring-1) can have priority/emergency budget; if a required replacement cannot
  upload yet, the old bundle keeps drawing (never blank).
- **Worker model:** a single C mesh worker thread (or small fixed pool) receives immutable snapshot/
  variant jobs, builds indexed CPU mesh into heap scratch, and pushes results to a main-thread queue
  (mutex/atomic ring). GL upload/slab allocation occurs only on the render thread. Include a
  compile-time/runtime synchronous fallback (for environments without thread support and for
  deterministic single-thread debugging) under the same time budget. Worker threads must never touch
  GL or Goose state.
- **GPU draw:** bind shader once per pass; for each visible node update the model/MVP uniform (or use
  the existing translated MVP path) and call `glDrawElements` at the slice's byte offset. Cache
  attribute pointers in a small state tracker; avoid redundant `glVertexAttribPointer` calls. Keep
  `g_bound_vbo`-style tracking so drawing consecutive nodes in the same slab avoids rebinding/re-
  pointing where possible.

### 7.3 Draw graph and state contract

Per frame order (returns with GL state restored for CNFG 2D):

1. **Sky** (no depth write) — existing shader/colors, unchanged.
2. **Macro far bands** (Layer 4/5 and Layer 2/3) — each band draws with its own tight projection and
   depth clear, as today but with verified 16-bit-safe ranges. Geometry remains in normalized macro
   coordinates; no changes to art output.
3. **Layer-1 parent band** — split depth passes (far then near; see §8). Includes Layer-1 base mesh and
   any L1 inward preview bundles for that layer. Clear depth before the group.
4. **Layer-0 / active neighborhood band** — split depth passes; includes active chunk + sibling
   neighbor chunks + inward preview bundles + dynamic entities/shots/particles/beams in the near pass
   (dynamic positions are in current active chunk space; ensure range covers full 16³ diagonal plus
   margins). Clear depth before the group.
5. **GL state restore** for rawdraw CNFG: disable attributes/bind array buffer 0/program 0/depth test
   off/depth mask false/cull off/blend on/blend func, no VAO assumptions. Keep this in one function and
   cover with a HUD-after-3D probe at both resolutions.

Culling and ordering:
- Frustum-cull per node using its transformed AABB (planes extracted from that pass's exact projection
  matrix). Distance-cull nodes outside the band's far range; skip empty/small meshes.
- Sort visible nodes **near-to-far within each opaque depth pass** for early-Z efficiency (band macros
  separately). Culling/budget decisions use node transforms, not voxel scans.
- Macro/L1/L0 band lists are maintained incrementally; no scanning 342 neighbor slots per frame in
  multiple stages. Registry iteration can be over active handles/bands with compact draw lists.

---

## 8. 16-bit-safe depth and precision architecture

### 8.1 Rules

1. **Every pass has an explicit depth purpose and range.** No pass shares a projection that spans
   near geometry and hundreds-of-units geometry if 16-bit precision would exceed the quantization bound.
2. **Quantization bound:** for a pass with near `n`, far `f`, depth bits `B`, require approximate
   `z² / (n × (2^B - 1))` ≤ `0.05 × voxel_scale` in that pass's world units over its useful range
   (for local L0 blocks voxel scale=1; for Layer1 scale=16 world units/block; choose strictest practical
   bound and verify on-device).
3. **Pass overlap rule:** when splitting a band into near/far passes with different projections:
   - far pass: `near = F_near`, `far = F_far`, clips geometry closer than `F_near`;
   - near pass: `near = N_near`, `far = N_far`, with `F_near < N_far` (overlap);
   - draw **far pass first, then near pass** with a depth clear between them (or if using one shared
     depth mapping, standard depth test; separate projections require clear/painter ordering).
   - The near pass contains *all* geometry closer than `N_far`, so any overlap region has the complete
     correct geometry in the near pass and safely overwrites the far pass there. Far-only geometry
     beyond `N_far` remains untouched from the far pass. There must be no geometry drawn only in the
     far pass inside the overlap region (band assignment must include the same node in both passes
     when its bounds intersect the overlap, or split meshes/treat nodes by nearest extent; simplest
     is to draw the band's node list in both passes — clipped by each projection — so overlap is
     complete).
   - Keep overlap margin comfortably larger than max depth quantization in the overlap region.
4. **Band isolation:** macro bands, Layer 1 and Layer 0 occupy disjoint cell volumes (the active cell
   is a hole in Layer 1; neighbor/covered cells are skipped by the existing semantics) and clear depth
   between bands; this is already how macro bands work. Verify no valid geometry from a later group
   actually needs to be occluded by an earlier group; if a seam case is found, add a dedicated test
   and resolve within the band split rather than reverting to one wide range.
5. **Near plane floor:** keep near small enough that valid visible geometry near the player (collision
   radius 0.24) is never clipped; target N_near ≈ 0.12–0.15. Verify held/close blocks during shrink
   transitions.

### 8.2 Proposed starting ranges (tune with measurement)

| Pass | Contents | Near | Far | Notes |
| --- | --- | --- | --- | --- |
| P_macro3 | Layers 4–5 normalized 1/4096 | measure | measure | Use per-band tight ranges / split if quantization > bound; depth cleared per band |
| P_macro2 | Layers 2–3 normalized 1/16 | measure | measure | Same |
| P1_far | Layer 1 chunk + L1 previews | 20 | 560 | Drawn first, clips <20 |
| P1_near | Layer 1 chunk + L1 previews | 0.12 | 32 | Drawn after clear; complete for all geometry <32; overlap 20..32 |
| P0_far | Active + neighbor chunks + L0 previews | 16 | 96 | Drawn first, clips <16 |
| P0_near + dynamic | Active + neighbor chunks + L0 previews + entities/shots/particles/beam | 0.12 | 32 | Drawn after clear; complete for geometry <32; overlap 16..32 |

Notes:
- 16-bit quantization examples with these ranges:
  - P0_near at z=32: `1024 / (0.12 × 65535) ≈ 0.13` units (< 1/7 voxel).
  - P0_far at z=96: `9216 / (16 × 65535) ≈ 0.0088` units.
  - P1_far at z=560: `313600 / (20 × 65535) ≈ 0.24` world units = 0.015 Layer-1 voxel.
- A node whose AABB spans both passes is submitted to both; each pass clips it. This is rare for L0
  chunks (16-unit cubes vs overlap 16..32) but must be handled explicitly.
- Dynamic objects are at active-chunk/entity coordinates within roughly [0,16]³ plus small model
  extents; P0_near far=32 covers the full diagonal (~27.7) plus margin. If future content places
  dynamic objects farther, add a split rule rather than widening the pass.
- Renderer must expose actual depth bits via debug stats; add a preview mode requesting
  `EGL_DEPTH_SIZE 16` (and assert `GL_DEPTH_BITS`) so APK precision is testable headlessly. Keep
  requesting 24 in headless default for comparison; run both.

### 8.3 Shader precision

- Keep the ES 1.00 shaders with one shared `FBW_HP` macro definition injected by `compile_shader`
  (`highp` only if fragment highp is available; otherwise `mediump`), and make every vertex/fragment
  varying/expression that depends on position, UV/block pattern, style/face decode, fog, and hash use
  that consistent precision.
- Keep `v_meta`/style decode in highp when available; preserve mediump fallback compile validity.
- If the vertex format is compacted, unpack/pack attributes in the vertex shader/shared C helper
  without changing final visual math. Do not rely on rawdrawandroid changing the EGL context version.

---

## 9. Inward preview / LOD design

### 9.1 Features to preserve

- Subdivisible blocks near the camera show their nested interior as a 1/16-scale preview inside the
  block cell (Layer 0), and appropriate Layer-1 equivalents, with existing tiered/pooled detail
  behavior controlled by `disable_lod` and `lod_dist_level`.
- "LOD OPT OFF (FULL DETAIL)" displays all on-screen interiors per existing semantics; default 3-tier
  LOD uses distance thresholds.

### 9.2 New rules

1. **Cell ownership + atomic bundle:** described in §5.3. A block cell is either in the coarse mesher
   (no hole) or replaced by exactly one preview mesh in the bundle. There is no grid of skipped cells
   independent of the mesh.
2. **Preview selection stays in Goose** (pure, testable, view-independent):
   - candidates are exposed/frontier subdivisible blocks in active chunk (L0) and parent0 (L1) cells;
   - selection uses distance² thresholds derived from `lod_dist_level`/`disable_lod`, with hysteresis
     (separate add/remove radii, plus minimum dwell/frame count to avoid boundary dithering);
   - caps per layer remain for memory/perf; eviction only removes cells that are currently SOLID or
     transitions active preview→SOLID atomically when the new bundle is ready;
   - turning the camera never changes residency (no frustum dependence in selection);
   - a request cap per frame bounds new preview variant generation; existing previews are reused.
3. **Variant builds:** preview variant snapshot is generated in Goose only for requested cells (existing
   `resolve_subchunk_slot` cache can be retained internally, but its output is copied into an immutable
   preview snapshot sent under a preview handle). Tier variants (full 16³ or pooled 8³/4³) are selected
   by distance; tier changes are handled as bind a new preview variant + rebuild bundle atomically,
   keeping old preview until replacement is ready. Do not drop sparse geometry incorrectly: preserve
   accents/portals in pooling exactly as the current design intends.
4. **Base bundle rebuild coalescing:** requests to bind/unbind several cells in a chunk update the
   desired hole set; the worker builds one latest bundle for the chunk (coalescing intermediate masks).
   The currently published bundle remains drawn until the replacement upload completes. On upload,
   base shell plus preview references swap in one step. A cell cannot be shown as a hole without its
   bound preview mesh being ready in the same bundle.
5. **Memory lifecycle:** when a preview is unbound and its bundle swapped, its GPU mesh enters an LRU
   cache by `(preview key)`; destroy when over GPU budget or when parent chunk is destroyed. Goose
   preview request records are bounded; snapshots released by C after meshing if not needed for future
   variant tiers (bundle preview meshes keep their GPU data; re-tier may fetch new snapshot).
6. **No view-frustum churn:** selection/residency uses camera position/distance only, never yaw/pitch.
   Draw-time frustum culling still skips rendering off-screen bundles; off-screen meshes remain valid
   and cached (bounded by caps/LRU) so turning back is instant and hole-free.

### 9.3 Space/planet + tutorial acceptance

- In Outer Space approaching the Ying Planet block at `(8,7,8)`: while the camera is outside the block
  cell, frame-to-frame the cell must show either its solid planet cube or its fully-built 1/16 preview
  inside the same footprint. The coarse cube must never vanish before preview is drawn; the preview
  must never appear at a stale/offset position; no cell-edge dislodgement by 16-unit steps.
- On shrink entry (`shrink_into_ex`): depth transition replaces the scene with the new depth's chunks;
  the tutorial island must appear complete in the same frame the transition commits or be covered by
  the old scene until new handles are upload-ready (no full-screen blank/partial hole frame). Player
  coordinates/controls remain gameplay-identical.
- Inside tutorial/nested maps: approaching any subdivisible block repeats the same single-owner
  guarantee at depth 0, 1, 2+.

---

## 10. Performance model and budgets

### 10.1 Why the new design is FPS-efficient

- Indexed meshes: ~2–2.5× fewer bytes/triangles per merged quad; less GPU bandwidth.
- Chunk meshes built once per content/mask change; no cross-chunk cascades from edits or crossings.
- Padded snapshots make meshing independent per chunk → parallelizable worker, simple caching.
- Slab VBO/IBO arena: no per-chunk buffer reallocations; uploads bounded by time/bytes.
- Transforms separate from meshes: crossing/recentering has zero remesh cost.
- Frustum/distance culling from transforms; final draw list compact; no 342-slot scans in multiple
  per-frame passes (Goose sync only pushes diffs; C registry updates only dirty entries).
- Atomic preview bundles: hysteresis/min dwell prevents rapid remesh churn.
- Macro/background bands unchanged in content; small meshes cached until parent data changes.

### 10.2 Initial budgets (reference device: Mali-G51, 1280×720; tune with measurements)

| Metric | Target |
| --- | --- |
| Main-thread frame total (sim + sync + render + HUD) | p95 ≤ 16.6 ms for 60 FPS; goal ≤ 10 ms |
| Main-thread render CPU (scene update + upload + draw submit) | p95 ≤ 4 ms |
| Main-thread longest frame during ordinary crossing/shrink/LOD toggle | ≤ 33 ms; goal ≤ 20 ms |
| Mesh worker job (16³ chunk) | ≤ 2 ms average, ≤ 4 ms p95 (C, indexed greedy) |
| Preview variant job (16³, pooled tiers faster) | ≤ 2 ms |
| Main-thread upload budget | ≤ 1.5 ms and ≤ 512 KiB/frame adjustable; zero in idle steady state |
| Draw calls | ≤ 120 typical (radius 2, 1280×720), ≤ 200 worst case radius 3 |
| Resident GPU mesh memory cap | ≤ 32 MiB total slabs (configurable lower on low-end; LRU evict) |
| Resident CPU snapshot/mesh build memory | bounded queues + caps (goal ≤ 8 MiB) |
| GC/malloc in steady-state frame | zero per-frame heap alloc/free (use pools/scratch reused) |

### 10.3 Instrumentation

Add a small debug stats block in `fbw_gl.c` (compiled always or under debug, zero/cheap when off):
- frame CPU times: scene registry update, mesh worker result collection, upload, draw submission;
- counts: active handles, queued/building/ready meshes, previews bound/ready, snapshot bytes received;
- per-frame: upload bytes, draw calls, triangles, vertices, VBO slabs used/free, retire queue;
- 16-bit depth flag (`GL_DEPTH_BITS`) and shader path (highp/mediump).

Expose to preview (`--stats` or a `stats` script command printed by `headless.c` via a debug C API) and
optionally log summaries on device every N frames via existing Android logging pattern. Keep stats
queries out of gameplay Goose state/save.

---

## 11. Legacy-to-v2 migration and cleanup

### 11.1 Compatibility adapter

- Keep old `fbw_gl_*` functions from `fbw_gl.h` during migration, implemented by an adapter inside
  `fbw_gl.c` that maps slot/meta/quad calls onto v2 handles/snapshots internally. This allows replacing
  renderer internals before changing Goose sync code.
- Add v2 extern declarations to `src/fbw_bridge.goose` only as Goose migration starts. All v2 C
  functions live with default visibility in `fbw_gl.c`; preview links get them automatically. Do not
  edit generated `calc_main.c/h`.
- New C files, if used to split `fbw_gl.c` into `fbw_mesh_worker.c`, `fbw_gpu_arena.c`, etc., require
  coordinated updates to `Makefile` (`SRC`), `tools/fbw_preview/fbw_preview.sh` dependency + link list.
  Keep the public header stable/migrated deliberately.

### 11.2 Removal targets (final state)

Remove from renderer/Goose sync path:
- `g_neighbors` duplicate voxel store + `g_inward`/`g_l1_inward` duplicate stores once migrated to
  snapshots/preview snapshots (keep only bounded snapshot storage, released after mesh build where
  possible);
- `g_inward_grid`, `g_l1_inward_grid`, `g_inw_ready`, `g_l1_inw_ready`, `g_inw_grid_on`,
  `g_l1_inw_grid_on`, `sync_nb_*` shadow arrays and coordinate-only meta rules;
- `fbw_gl_mark_chunks_dirty` / dirty-all-neighbors paths in ordinary gameplay;
- fixed whole-chunk rebuild budgets (`NB_REBUILD_BUDGET_PER_FRAME`, inward fixed budgets) in favor
  of time/byte budgets + coalesced bundle requests;
- old per-slot VBOs (`g_nb_vbos`, `g_inw_vbos`, `g_l1_inw_vbos`) and per-rebuild `glBufferData`.

---

## 12. Verification and test plan

### 12.1 Preview tooling upgrades (development only)

- Add 16-bit depth mode (e.g. `--depth-bits 16` setting `EGL_DEPTH_SIZE=16` and verifying
  `GL_DEPTH_BITS`), plus a mediump/low-precision shader-path test option if feasible.
- Add `--stats` / script `stats` output of renderer counters/timers (and optional frame CSV/log for
  profiling).
- Add a `--frames`/script deterministic mode for multi-frame comparison; keep animation time controllable
  via script/existing ticks so pixel diffs are meaningful (or compare fixed-time captures).
- Keep 24-bit default for visual review and mirrored capture names for 16-bit.

### 12.2 Deterministic scenario corpus

Add/refresh scenarios under `tools/fbw_preview/scenarios/` (names illustrative):

1. `rewrite_space_planet_approach_1280.txt`:
   - spawn/teleport to outer space, rocket mode on;
   - fly toward/around Ying Planet block; capture at ~8–12 positions along the approach and several
     yaw/pitch angles;
   - shrink/enter tutorial (green ring or SHRK as legal);
   - move inside tutorial and approach nested subdivisible blocks (dirt/stone/portals), capture sequence;
   - repeat at 640×360.
2. `rewrite_shrink_grow_cycles.txt`:
   - repeated shrink into different block types/depths (0→1→2, negative depths) and grow back;
   - verify no blank/partial frames during each transition capture around the transition frame.
3. `rewrite_crossings_axes.txt`:
   - cross chunk boundaries in +X, -X, +Y, -Y, +Z, -Z; repeat at depth 0, 1, -1/-2 space;
   - pause scripted movement right before/after crossing and capture several frames;
   - include multi-level/air crossings that exercise `step_air_single_axis` frame shifting.
4. `rewrite_lod_matrix.txt`:
   - LOD on/off, `lod_dist_level` 1..7, `view_chunk_radius` 1..3;
   - turn in place and move near preview thresholds;
   - block edit adjacent to chunk border and inside chunk; verify remesh only affects expected chunks.
5. `rewrite_camera_state_restore.txt`:
   - 3D -> pause/HUD/modal captures at 1280×720 and 640×360 (CNFG state after 3D).
6. Unit/reference tests:
   - Greedy indexed mesher equivalence vs a retained reference mesher on random 16³/18³ arrays:
     expanded face sets, positions, materials, AO/light values match exactly;
   - snapshot padding/border dirty propagation tests in Goose (pure tests in existing test harness);
   - key/handle lifecycle tests (create/destroy/reuse wrap, coalescing, atomic swap state machine);
   - LOD selection hysteresis/eviction tests (pure Goose) proving no turn-driven changes and bounded
     transitions near thresholds.

### 12.3 Visual and metric gates

- **Visual review:** inspect actual captured PNGs (not only pixel diff) for any hole, overlap,
  displaced block, seam, z-fighting or shader regression in each scenario, both resolutions, both
  16-bit and 24-bit depth where applicable. For movement sequences, verify silhouette continuity
  across consecutive frames (block face/edges progress smoothly; no chunk-multiple displacement).
- **Automated guards** (complementary to visual review):
  - renderer assertions in debug builds: no bundle contains a preview handle whose mesh is not
    `UPLOADED`; no hole mask without matching preview ref; no duplicate cell owner; no retired mesh
    referenced; no draw of stale handle; no NaN/huge AABB transforms;
  - frame metrics from renderer stats: draw calls/triangles/upload bytes stay within budgets; no
    per-frame `glBufferData` during steady state; `GL_DEPTH_BITS` verified;
  - scene transform invariant test: a transform-only chunk update leaves pixels identical for fixed
    camera/entities (at scripted same anim time), proving no remesh/reposition drift;
  - crossing invariant: before/after crossing, geometry of surviving chunks keeps world positions
    (scripted camera crossing sequence with precomputed expected local offsets).
- **On-device APK:**
  - build with documented `make` command; verify APK signature (`apksigner verify --verbose`);
  - run scenarios manually/screen-recorded on device especially space/planet approach + shrink tutorial
    + nested approach with LOD on/off/default and view radius changes;
  - check logcat stats for frame time p95/max, memory (`dumpsys meminfo`), no GL errors/crashes.

### 12.4 Standard regression gates (every integration milestone)

```sh
goose check src/calc_main.goose
goose format --check src/*.goose
tools/fbw_test/run_tests.sh            # remains 827 passed (or more with new pure tests)
tools/fbw_preview/fbw_preview.sh --build-only
# run scripted scenarios at 1280x720 + 640x360, inspect PNGs and stats
# APK build + apksigner verify + copy to ~/storage/shared/0/goosecalc.apk
```

Gameplay/save tests must confirm no change to generated world/content/save output; rendering changes
must not add gameplay state to save streams.

---

## 13. Implementation phases (staged, each independently verifiable)

### Phase 0 — Instrumentation, 16-bit preview and corpus (no behavior change)

- Add renderer debug stats/timers and preview `--depth-bits 16` + `stats`.
- Add baseline scenario scripts (including space→planet→tutorial→nested approach and axis crossings).
- Record current failure clips/captures and metrics to establish baseline and confirm reproduction.
- **Gate:** scenarios run on existing renderer; 16-bit mode reproduces/characterizes flicker; no
  gameplay changes.

### Phase 1 — Renderer internals: depth bands, indexed meshes, slab arenas, pass separation

- Implement tight/split depth passes (macro verification, Layer-1 far/near, L0/dynamic far/near).
- Replace `FbwVert` 6-vertex unindexed emission with indexed greedy meshing (reference-equivalent) in
  new mesh functions; implement VBO/IBO slab allocator with `glBufferSubData` and retire queue.
- Split shader precision cleanup / compact vertex unpack if needed; preserve exact shader look.
- Keep existing Goose sync via adapter; output scene same ownership as before.
- **Gate:** visual parity on all existing scenarios + new corpus (except known old bug still present);
  stats show indexed memory drop, no upload realloc per rebuild; 16-bit depth clean for geometry that
  existed outside the old LOD bug; HUD state restore clean.

### Phase 2 — Padded snapshots, mesh cache v2, atomic bundle machinery

- Add 18³ snapshot path in C and a legacy adapter feeding it (or first migrate active/neighbor chunk
  push to snapshots while inward remains legacy).
- Implement pure mesher from padded snapshot, generation/revision-keyed mesh cache, worker thread with
  synchronous fallback and upload budget.
- Implement bundle publish/swap + retire queue; transforms computed from descriptors.
- **Gate:** reference mesher equivalence tests pass; edits/crossings only rebuild expected chunks;
  debug assertions active; metrics within budget on preview/device.

### Phase 3 — Goose chunk store + scene sync v2

- Refactor Goose render-facing sync to canonical chunk keys/handles, padded snapshot dirtying
  (own + six neighbors), transform updates, depth/crossing delta generation; remove `sync_nb_*` and
  legacy slot semantics for migrated chunks.
- Ensure `load_current_chunk_impl` / crossing / shrink/grow produce deterministic deltas before render
  and keep gameplay/save unchanged.
- **Gate:** all crossing/depth/shrink scenarios visual + transform invariants pass; no full-neighborhood
  sync on crossing; save/gameplay tests unchanged.

### Phase 4 — Inward preview bundles + hysteresis + remove skip grids

- Implement Goose preview request selection with hysteresis/min dwell/caps and preview snapshot handles
  (reuse existing inward generation internals, copy immutable data).
- Implement C cell bind/unbind → coalesced base bundle rebuild with hole mask → atomic swap when
  preview mesh + base bundle ready; L1 generalized.
- Remove `g_inward_grid`/`g_l1_inward_grid`/readiness flags/legacy inward VBO slots and
  `inw_ready`-style synchronization; remove `fbw_gl_mark_inward_dirty` churn.
- **Gate:** space/planet/tutorial/nested repro and all LOD matrix scenarios pass with zero holes/jumps;
  unit tests for hysteresis/state machine; worker/upload budgets hold during preview toggles.

### Phase 5 — Optimization, cleanup, final verification

- Profile on reference device and preview; tune pass ranges, worker pool, upload budgets, vertex
  packing/quantization, frustum/draw ordering and culling.
- Remove legacy `fbw_gl.h` sync functions/adapter and dead Goose sync fields after all call sites
  migrated; remove dead C globals/arrays.
- Run full verification suite, 16-bit on-device tests, save compatibility checks, APK build/signature/
  copy, and update docs (`docs/architecture.md`, `docs/development.md` as appropriate).
- **Gate:** all acceptance criteria in §14 met; final report includes files/functions changed,
  measurements, risks, APK SHA-256.

---

## 14. Acceptance criteria (definition of done)

1. **No block/LOD visual bugs in target repros:**
   - Space → rocket flight toward Ying Planet block/tutorial: no chunk-step receding, no disappearing
     or late-appearing large/nested blocks; smooth coarse↔preview transitions; walking/turning yields
     stable preview residency.
   - Shrink into the block → tutorial appears complete without blank/partial frame; nested blocks
     behave identically while approaching at depths 0, 1, 2+.
   - Crossings in all six directions at multiple depths keep surviving geometry fixed and hole-free;
     block edits at chunk borders update seams cleanly.
2. **16-bit-depth correctness:** headless 16-bit mode and APK have no z-fighting/flicker on valid
   non-coplanar block surfaces across all bands/depths/LOD settings; pass ranges documented and
   measured.
3. **Single-owner/atomic invariants:** debug assertions prove every drawn bundle has consistent
   base mesh/hole mask/preview refs; old geometry persists until replacement upload; transforms do not
   mutate meshes; no stale handles/retire races.
4. **Performance on reference device:** 60 FPS p95 within budgets in §10.2; no frame spike/blank on
   ordinary crossing/shrink/LOD toggle/preview swap; steady-state frames have no per-frame VBO
   reallocations or unbounded work; memory under caps.
5. **Compatibility:** 827+ tests pass, `goose check` clean, formatting clean, save format unchanged,
   gameplay/world generation deterministic output unchanged outside the targeted fixes in §16–§17,
   HUD/2D state restore intact, preview and APK builds documented and working, signed APK copied to
   `~/storage/shared/0/goosecalc.apk`.
6. **Observability:** stats/counters and scripted repro corpus checked in (tools/docs), so future
   render/chunk changes can be regression-tested without relying only on visual guesswork.
7. **Part II acceptance:** §16.6 (growth always places the player in clear exterior parent space and
   the multi-scale world map is useful at all depths) and §17.6 (floor 7 Vault and Shrine are
   discoverable, stable across save/load, recoverable, and open floor 8 exits) are met.

---

## 15. Risks, decisions and open questions

- **ES2 vs ES3 path:** The app uses rawdrawandroid's ES2 context and GLSL ES 1.00 shaders. Keep new
  code ES2-compatible (no VAOs/instancing/32-bit indices assumptions/map-buffer-only paths). If ES3
  features (instancing, `glMapBufferRange`, 32-bit indices) are desired later, that is a separate
  context/upgrade decision.
- **Worker threads:** Android/Termux bionic supports pthread in libc; preview build links C with the
  host toolchain, so pthread is available. Still implement a synchronous fallback and keep all GL on
  the render thread. Validate on the target device for battery/thermal and stability; keep thread
  count small (1 worker default).
- **Snapshot transfer volume:** padded 18³ increases per-chunk upload to 5832 B vs 4096 B (+42%), but
  only on content/border changes; this is negligible versus removing cross-chunk coupling and remesh
  cascades. If profile shows it matters for initial load, batch border faces separately later without
  changing mesher semantics.
- **Base bundle rebuild cost on preview toggles:** hole-mask changes require a base chunk bundle
  rebuild. Coalescing + worker + hysteresis keeps frequency low; measure worst-case approaching a
  cluster of subdivisible blocks. If too frequent, add cell-group meshes or a cached small set of
  shell submeshes without changing atomic bundle semantics.
- **Macro-band depth ranges:** macro bands already clear depth per band, but their normalized near/far
  ranges must be checked with the same quantization formula and split if needed. Do not assume the
  current `0.25..8192` is precision-safe under 16-bit depth.
- **Layer-1 overlap split correctness:** validate seams where Layer-1 faces cross the 20..32 overlap
  and where L1/L0 volumes meet at the parent hole. The overlap rule (far then near, complete geometry
  in near pass) must be covered by debug assertions/scene tests.
- **API migration:** v2 FFI changes names/signatures in `fbw_bridge.goose`; keep integer-only and do
  not hand-edit generated `calc_main.c/h`. Update preview build only if new C files are added; preview
  links `fbw_gl.c` directly so implementations are shared.
- **Determinism/visual parity:** indexed meshing/compact vertices must reproduce exact face/AO/style
  behavior; retain a reference mesher in tests until parity is proven. Shader animation makes pixel
  diffs time-dependent; fix anim time in comparisons and still inspect PNGs for artifacts.
- **Scope control:** do not combine this rewrite with gameplay/save/UI changes. Keep the rewrite
  behavior-preserving except for the correctness/performance fixes defined here.

---

# Part II — Growth/world-map continuity and Fractal Descent hidden-objective fix

Part II extends the same program with two gameplay/UI fixes requested by the user. Both are pure-Goose
changes in `src/fbw_core.goose` / `src/fbw_mobile.goose` plus tests/preview scenarios; the renderer
track (§1–§15) must not depend on these changes and they must not depend on renderer internals.
Save format (`FBWS` v1 + `FBW3`, sentinel `RUN!`, 283-slot tail) and block/entity IDs stay unchanged.

---

## 16. Growth continuity and multi-scale world map

### 16.1 Problem statement and root causes

Reported symptom: *"when you make yourself bigger it just nested"* versus original FBW, and the tiny
16×16 minimap does not communicate where the player is in the fractal scale stack.

Current code findings:

- `grow_out_axis(exit_x, exit_y, exit_z)` (`src/fbw_core.goose` ~3884) only decrements `st.depth` by
  one frame, maps the child position into the parent cell with `ret_b* + exit/16`, then clamps to
  `0.15..15.85` and pushes at most 6 blocks / a 6-offset fallback. When the player is near the middle
  of a block (`exit_* ≈ 8`) none of the face branches fire and the fallback can leave them embedded,
  clamp them back into the parent block, or snap to a canned location. It does not reliably present
  the exterior face of the block/cell they just left.
- `grow_in_place()` clamps to `0.2..15.8` before calling `grow_out_axis`, so exit-side information is
  lossy. `grow_out_axis` at the outer boundary only clamps and returns; there is no clear
  exterior/space transition cue.
- Growth is a discrete 16× scale step by design (preserve that; no continuous physics scale), but the
  camera/placement/renderer hand-off makes it read like entering another nested room: the exited block
  is not framed as an exterior object, parent-chunk edge cases clamp inside, and no status/map affordance
  shows the new scale, parent cell, or relation to the block just left.
- The minimap (`src/fbw_mobile.goose` ~2946) renders only a single 16×16 slice at `floor(py)` with
  player cell; it omits rings, markers, objective/key, non-current Y entities, nested blocks and
  parent/child context. The MAP modal (`SCREEN_RUN_MAP` ~3645) shows only the 12 Descent floors, even
  in freeplay. Markers exist across depths/scale but are not presented on any map, despite original
  FBW's marker/mapping-oriented exploration.
- Official FBW research: growth rings on Mylantis lead outward through levels toward Outer Space;
  long markers remain visible after growing; players are expected to map multi-scale areas. Target
  behavior keeps nested fractal levels but makes growing out feel like moving to a larger, legible
  exterior world with a usable scale map.

### 16.2 Target behavior — growth exit

1. **One scale level per action, outward.** Red ring / `grow_in_place()` in freeplay ascends exactly
   one frame (`depth -> depth - 1`, including `0 -> -1` Outer Space and negative depths) and preserves
   the child frame in the stack so re-entering the same block returns to the same child state.
   `run_active != 0` still routes red ring/grow to `run_request_extract()` (forward-only run contract
   unchanged).
2. **Exterior placement contract.** On ascend, compute the parent-layer block cell from the exited
   child frame's `bx/by/bz`. Map child coordinates into that cell (`cell + local/16`) only to select
   the exit point, then place the player **outside** the exited block's face:
   - exit face priority: explicit out-of-range `exit_*` side from ring/caller; otherwise dominant
     component of `(player velocity, camera forward, player offset from child center 8,8,8)`;
     default `+Y` only when all are zero;
   - set a candidate just beyond that face with a small clearance (≈0.35–0.5 blocks) and search
     deterministic shells/face offsets for a collision-free point (`point_collides == 0`) in the
     parent chunk. If the parent block lies at a parent-chunk boundary, allow the existing
     same-depth neighbor/chunk resolver to step into the adjacent free air rather than clamping
     inside the block or inside `0.15..15.85`;
   - never pick a cell inside any solid block or inside the exited block's cell; if the immediate
     vicinity is solid, fall back to the nearest open air cell in the parent chunk/neighbor with a
     deterministic scan, and only then to a guaranteed-open fallback that is still exterior to the
     exited block if such a cell exists;
   - preserve yaw/pitch and let the renderer/active chunk load synchronize atomically (matching ingest
     track); preserve existing velocity damping for air-parent exits and zero velocity for solid-parent
     exits;
   - set a short red flash + status text naming the new scale/depth and parent context
     (e.g. `"Grew out 16x -> Outer Space (scale -1)"` / biome name). Do not force-rotate the camera.
3. **Boundary behavior.** At `next_depth < MAX_NEG_DEPTH`, do not corrupt frames or position; show
   `"Outer Cosmic Boundary of Xar reached!"` and keep the player in clear air at the current frame
   (not clamped into geometry). Repeated red/grow from any depth must be monotone outward and each
   successful step must leave the player in open air.
4. **Data/save compatibility.** No new save fields. The existing saved frame stack, block deltas and
   `depth`/position fields are sufficient. Any helper state (clearance search results, scale labels)
   is derived in memory. Loading an existing save must reproduce the same framed relation and allow
   growing back out identically.
5. **Renderer hand-off.** The renderer track's atomic bundle/transform contract must treat a grow as a
   normal depth/frame transition: the parent chunk's exterior view (including the exited block as a
   normal fractal block) must be visible without a blank frame, and the block's stored child preview
   remains available for shrinking back in. No gameplay semantics in `fbw_gl.c`.

### 16.3 Target behavior — world map and minimap

1. **Shared pure-Goose map data.** Add small read-only helper functions in `fbw_core.goose` that derive
   map/POI lists from existing state (frames, blocks/deltas, entities, markers, run plan/objective,
   player pose). They must not mutate state or save fields and must work in freeplay and runs. Suggested
   helper outputs: current-layer block grid/projection, always-on POI list (rings, objective/key,
   POIs, markers) with cell + depth + type + active flag, scale breadcrumb from `pos_stack`/`neg_stack`,
   and nested-block count/list for the current chunk.
2. **Freeplay multi-scale world map (`SCREEN_RUN_MAP` reused; no new persisted screen state):**
   - header: current depth/scale (`Scale L<depth>`, or `Outer Space` for negative), biome, frame cell;
   - local 16×16 map (at player's Y slice, with Y-band label) showing walls, shrinkable blocks,
     player, rings, markers, and any run objective/key when applicable;
   - scale breadcrumb/parent chain: one row per ancestor/current frame with depth, biome, parent cell;
   - nested-block summary: count/nearest subdivisible blocks in the current chunk;
   - marker list: all marker slots with short/long/TTL/remaining and depth/biome; long markers remain
     visible across growth/shrink; selecting/using existing warp behavior stays unchanged;
   - legend for ring/objective/marker colors. Map is read-only and updates after grow/shrink/load.
3. **Descent map mode (when `run_active != 0`):** retain the existing 12-floor ladder with
   pathfinder visibility and current-floor highlight, and add a local floor map/POI panel showing the
   player, rings (sealed/unlocked state), objective target/key/altar, and the objective directive from
   §17. At 1280×720 show side-by-side; at 640×360 stack or page so text/tap targets do not clip.
4. **Minimap (HUD):** keep the compact corner minimap and `show_minimap` toggle. Add tiny colored dots
   for rings, objective/key/altar, active/visible markers, and an up/down edge tick when a tracked POI
   is on another Y slice; player remains highlighted. Keep it inside the existing 96–112 px box and
   clear of top-bar/controls at 640×360. No new textures/fonts; use existing rectangles/text.
5. **Accessibility/UX:** coarse text already scales; use high-contrast existing colors and keep
   objective/directive text short enough to fit narrow HUD banners. No pointer-only interactions.

### 16.4 Save/data compatibility and constraints

- Save format unchanged; map reads existing fields only. No new Goose modules; pure integer/array helpers
  in `fbw_core.goose` and HUD drawing in `fbw_mobile.goose`; no new extern FFI.
- Freeplay worldgen and shrink behavior unchanged except growth landing point/message and map UI.
- Run mode growth/extract interception preserved. Existing marker TTL/long persistence semantics and
  `warp_to_marker` behavior preserved. Rawdraw HUD GL-state handshake unaffected (2D boxes/text only).

### 16.5 Tests and verification

- Pure Goose tests in `tools/fbw_test/fbw_tests.goose`:
  - grow from child frames at center, all 6 faces, offset positions and parent-chunk edges (bx/by/bz
    near 0/15), including solid parent blocks: assert depth decremented by exactly 1, frame matches
    parent, `point_collides(px,py,pz)==0`, player is outside the exited block cell when parent was
    solid/air, yaw/pitch preserved, velocity rule applied, and repeated grow is monotone;
  - boundary at `MAX_NEG_DEPTH` leaves state coherent; freeplay depth 0 -> -1 space works; run active
    grow/red ring still requests extract and does not change depth;
  - shrink-back relation: grow from child then shrink into the same parent block/frame returns to
    consistent child depth/frame (no lost stack);
  - save/load round-trip of a grown state preserves depth/frame/position (existing save helper tests);
  - map helper tests: projection bounds, marker/POI filtering by depth/Y, long markers persist across
    growth, scale breadcrumb order, nested-block summary, no mutation of state/deltas/entities;
  - preview scenarios at 1280×720 and 640×360: freeplay map with markers + scale breadcrumb; grow
    transition capturing before/after with exited block visibly exterior, no blank frame; minimap with
    ring/objective dots; inspect PNGs for clipping/overlap.
- Gates: same standard gates (§12.4) plus new tests; no regressions in existing 827+ suite.

### 16.6 Acceptance criteria

1. From any reachable child frame, freeplay red ring/grow ascends exactly one scale level and places
   the player in collision-free exterior parent space adjacent to the exited block; it never clamps
   inside a solid block or inside the exited cell, including at parent-chunk edges.
2. Repeated growth is monotone outward through frames and space; shrinking back into the same block
   returns consistently; boundary messaging is coherent; run extract interception is unchanged.
3. The world map shows current local map, scale/parent breadcrumb, rings/markers/objective/key and
   nested-block summary in freeplay; Descent map retains the floor ladder and adds local floor map +
   directive; markers (including long markers after growing) are visible and consistent with saved
   state; 640×360 layout has no clipping.
4. Minimap shows rings/objective/markers/player without breaking layout; renderer transition on grow
   shows exterior parent geometry without blank/stale frames.
5. Save/worldgen/IDs unchanged; all tests and preview/APK gates pass.

### 16.7 Implementation phases (map/growth)

- **M1 — Core growth + map data:** rewrite `grow_out_axis` exterior placement/clearance/boundary
  messages; add pure map/breadcrumb/POI helpers; add unit tests.
- **M2 — Map/minimap UI:** extend `SCREEN_RUN_MAP` freeplay/run modes, local maps, directives, marker
  list, minimap dots; add 1280×720/640×360 preview scenarios.
- **M3 — Verification:** run unit/preview gates, inspect growth before/after captures, fix clipping or
  placement edge cases; record results.

---

## 17. Fractal Descent hidden-objective (floor 7) lockout fix

### 17.1 Problem statement and root causes

Reported symptom: the player reaches Descent floor 7 and cannot progress — cannot shrink/continue or
find the next step.

Current code findings:

- Floor 7 objective selection (`run_pick_objective(7, rv)`) always returns `OBJ_VAULT` or `OBJ_SHRINE`.
  Vault places one hidden `BLK_LOCKED_DOOR` and requires a hidden `ENT_KEY` entity in slot
  `RUN_SLOT_KEY`; Shrine places one hidden `BLK_TOME` altar and requires using that exact block.
- All exit rings are sealed until `st.run_objective_done != 0` (`run_ring_use_begin` returns
  `"Exit sealed - finish objective!"` for every ring; `shrink_targeted_block` also rejects run-mode
  block targets before completion). There is no beacon, compass, minimap/objective marker, or map cell
  for the target/key; HUD/map only show the word `"Vault"`/`"Shrine"`. With one target block/key in a
  16³ chunk this is effectively a softlock for a player who cannot find them.
- **Objective relocation/duplication on same-depth chunk crossing:** `run_on_chunk_loaded` re-runs
  `run_decorate_floor()` whenever `run_decor_valid == 0 || run_decor_seed != cur_seed()`. In freeplay
  and runs, `step_air_single_axis` can change the current frame's bx/by/bz/seed at the same depth when
  crossing a chunk edge, and `load_current_chunk_shifted` clears entities and re-runs
  `run_spawn_floor_entities()`. Decoration writes objective/POI blocks via `record_block_delta` keyed
  by `cur_seed()`, sets `run_obj_pos` as local coordinates only, and the next crossing can place a
  different target in the new chunk, leave the old one behind, overwrite positions/key slots, and
  reset ring/entity layout. `run_pos_is_vault_door`/`run_pos_is_shrine_altar`/`run_check_objective`
  compare only local `run_obj_pos` and the currently loaded chunk, so a relocated/cleared target can
  be missed, duplicated, or falsely completed.
- **Key/target loss edge cases:** vault key spawn is skipped if the cleared-slot bit for the current
  chunk seed is set or the slot was cleared/destroyed; if the key is gone and no Keysmith/extra key is
  available, the door cannot open. A target block missing from the current chunk/seed (old save,
  chunk-crossing save, delta eviction) can leave `run_check_objective` unable to complete legitimately
  (or auto-complete if the expected block is simply absent).
- These apply to `OBJ_VAULT`/`OBJ_SHRINE` on other floors too (e.g., floor 3 and 9–11); fix the shared
  hidden-objective flow, not a one-off floor hack.

### 17.2 Target behavior

1. **Anchored floor instance.** While `run_active != 0`, the current Descent floor is one anchored
   16³ chunk: same-depth lateral crossing at its boundaries is prevented (clamped/pushed back with a
   brief `"Floor boundary - complete the objective to unlock rings"` message; no frame seed change, no
   `load_current_chunk_shifted`, no entity clear/re-decoration). Freeplay lateral chunk crossing is
   unchanged. Rings/shrink depth transitions that change floor/depth continue through existing
   director rules.
2. **Idempotent floor decoration.** `run_decorate_floor()` runs once per floor entry/load, keyed by
   floor/objective (and saved `run_decor_valid`), not by transient `cur_seed()`. It must not duplicate
   POIs/targets or delete unrelated player edits. Repeated `run_on_chunk_loaded()` on the same floor
   must leave target/key/rings/positions unchanged. `run_spawn_floor_entities()` remains idempotent for
   rings/objective spawns: no duplicate rings, no resetting cleared objective slots.
3. **Guaranteed reachable target/key.** For `OBJ_VAULT`: place `BLK_LOCKED_DOOR` at a deterministic
   reachable air cell in the floor chunk; spawn `ENT_KEY` in slot `RUN_SLOT_KEY` at a deterministic
   reachable air cell (not inside solid/volume/enemy/ring and connected to spawn/player airspace).
   For `OBJ_SHRINE`: place `BLK_TOME` at a deterministic reachable air cell with open adjacent air so
   the player can aim/use it. "Reachable" uses a small deterministic flood/connectivity check over air
   cells (bounded 4096 cells) from the floor spawn/player air cell; if placement would disconnect or
   overlap existing objective/ring/POI, advance to the next deterministic candidate. Preserve
   deterministic output for a given `run_seed`/floor; only runtime run decoration changes (worldgen
   functions untouched).
4. **Recovery invariants (anti-softlock).**
   - Vault incomplete and `run_vault_open == 0`, player has no key (`st.keys == 0`), and no active
     `ENT_KEY` with slot `RUN_SLOT_KEY` exists -> restore/spawn the key at the deterministic key cell
     (clearing/ignoring only that run slot's cleared bit for the current anchored chunk as needed;
     no save-format change). If the player already has a key or door is open, do not spawn extra keys.
   - Objective target expected block is missing while the objective is not done (e.g., legacy save,
     delta loss, external edit) -> re-materialize the target block at the persisted/deterministic cell
     and record its delta; do not silently auto-complete and do not duplicate if already present.
     For Vault, only complete via actual unlock (`run_vault_open` / door removed by unlock); for Shrine,
     only complete via `run_use_shrine_altar`.
   - Save/load mid-floor preserves objective, done flag, vault-open state, key/ring cleared state,
     `run_obj_pos`, and `run_decor_valid`; loading an old floor-7 save in any prior neighboring chunk
     repairs the anchored floor's target/key without re-rolling the plan or changing floor/biome/plan.
5. **Objective guidance (HUD + map/minimap):**
   - Shared directive helper (pure Goose) used by HUD banner, sealed-ring prompt, and Descent map:
     - `OBJ_VAULT`: `"Find the Key, then unlock the Vault Door"` (or `"Unlock the Vault Door with
       the Key"` when a key is held; `"Objective complete - exits unlocked"` when done);
     - `OBJ_SHRINE`: `"Find the Tome Altar and USE it"`; after done exits unlocked;
     - analogous concise directives for other objectives so prompt never just says `"Finish
       objective"`.
   - Track active sub-target cell: Vault key while `keys==0`, otherwise door; Shrine altar. HUD
     shows target name + distance (and a simple compass arrow/tick if space permits) in the
     objective/directive line; ring-sealed prompt includes the directive; minimap/map displays target
     and key with distinct dots and up/down ticks for off-slice Y; map lists target cell/distance and
     objective state.
   - Target labels: when aiming at the objective door/altar, show `"Locked Vault Door [USE: Key]"` /
     `"Shrine Altar [USE]"`; if using a vault door without a key, message remains clear
     (`"Locked Vault Door - requires a Key!"`). `run_update_ring_prompt` for floor 7 while sealed must
     show the directive, and after completion show the normal green-ring `"GREEN: DESCEND -> <next
     biome>"` prompt and allow ring use.
6. **Exit-to-next-floor contract.** After real completion of floor-7 Vault or Shrine, all three exit
   rings behave as before; green ring (or pink/danger if present) advances to floor 8 with planned
   biome/objective, resets floor transient state cleanly, and saves/loads consistently.

### 17.3 Save/data compatibility and constraints

- No new save fields or format/length changes. Reuse existing `run_obj_pos` (local positions for the
  anchored chunk), `run_decor_valid`, `run_decor_seed`, `run_vault_open`, `run_objective_done`,
  `run_pending_*`, plan, and cleared/delta storage. Any anchor identity is the current saved frame at
  `run_world_depth`; no save layout changes.
- Old saves: on load, if a run is active on a hidden-objective floor, run the repair/verification pass
  once (target present, key present when needed, no duplicate decor); do not alter floor/plan/biome/
  gold/relics; do not auto-complete an incomplete objective. Existing completed saves keep state.
- No new extern FFI/Goose modules/generated-file edits; pure Goose and existing HUD primitives only.
  2D modal/HUD transitions keep rawdraw GL-state handshake intact. Freeplay and non-run worldgen output
  unchanged.

### 17.4 Tests and verification

- Pure Goose tests in `tools/fbw_test/fbw_tests.goose`:
  - table over many fixed seeds covering both floor-7 Vault and Shrine: enter floor 7 through normal
    `shrink_into_ex`/floor director path, assert planned objective, target block/key presence,
    target/key/rings reachable from spawn via deterministic air flood, no overlaps, decoration called
    twice is idempotent (one target/one key/no new deltas), and all three rings exist with proper kinds;
  - run boundary: simulate movement toward each same-depth chunk edge on floor 7; assert frame
    seed/bx/by/bz unchanged, no relocation/entity clear, target/key/rings persist, message set;
  - vault flow: pick up key (entity proximity/step), use locked door from aim/proximity, assert
    `run_vault_open`, objective done, rings unlocked, `run_ring_use_begin` allowed; use green ring and
    assert floor 8, planned biome/objective, decor reset for floor 8; test Keysmith relic path;
  - vault recovery: destroy/clear key entity/slot and step; assert replacement key spawns only when
    incomplete/no key; missing door block on incomplete floor is re-materialized; completed vault is
    not re-decorated; key held from earlier floor works;
  - shrine flow: aim/use altar completes only via `run_use_shrine_altar`, rings unlock, green ring to
    floor 8; missing Tome on incomplete floor restored; no false completion;
  - save/load mid-floor for both objectives and done/incomplete states (existing save helper), plus
    legacy-style incomplete save with cleared decor flag: loads, repairs, does not re-roll plan, does
    not double-spawn, and floor 7 remains completable;
  - guidance helper strings/directive states and map target selection (key vs door vs altar vs done);
  - regression: freeplay chunk crossing still works; freeplay map/markers/grow tests from §16 pass;
    existing 827+ suite passes.
- Preview scenarios at 1280×720 and 640×360:
  - scripted floor-7 Vault entry with sealed ring prompt + HUD directive/target distance/minimap/map
    dots; after key pickup and door unlock: exits unlocked prompt and green ring to floor 8;
  - scripted floor-7 Shrine entry + map local floor view + altar use; both layouts no clipping/overlap
    in HUD/map modal; inspect PNGs.
- Gates: standard gates (§12.4) + APK manual smoke on reference device: load floor-7 Vault and Shrine
  saves, complete objectives, confirm floor 8 ring works and no stuck state.

### 17.5 Acceptance criteria

1. Floor 7 Vault and Shrine both place a reachable, deterministic target (and key for Vault) on a
   single anchored floor chunk; same-depth boundary movement cannot relocate/duplicate/clear the
   objective, key, rings, or decoration; freeplay crossing is unchanged.
2. Player guidance always names the next step (find key / unlock door / use altar / exits unlocked)
   in HUD, sealed-ring prompt, minimap, and map, with target distance/position; target/key are
   discoverable without hidden external knowledge.
3. Completion happens only through the intended key+door or altar interaction; after completion exits
   unlock and the green ring advances to floor 8 with correct plan/biome/objective.
4. Recovery guarantees no softlock from missing key/target or legacy/mid-floor save/load; completed
   states are preserved and never re-decorated/duplicated.
5. Save format/worldgen/IDs unchanged; tests, preview screenshots (both resolutions), APK build/sign/
   copy all pass.

### 17.6 Implementation phases (floor 7)

- **F1 — Floor anchoring + idempotent decoration + recovery:** gate same-depth run boundary crossings;
  make `run_decorate_floor`/`run_on_chunk_loaded` floor-idempotent; add reachable target/key placement
  checks and key/target recovery invariants; pure tests.
- **F2 — Guidance/UI:** directive helper; HUD/ring-prompt/target labels; minimap/map objective/key/
  ring markers and local floor map (coordinated with §16 map UI); preview scenarios.
- **F3 — Verification:** full floor-7 Vault/Shrine playthrough tests + save/load/legacy + preview gates
  both resolutions; fix edge cases and record results.

---

## 18. Workstream ownership and merge rules

Two parallel implementation workstreams, both on `opencode/deepseek-v4.1-flash-free` (DeepSeek V4.1
Flash), non-overlapping file ownership:

- **Workstream A — Renderer/chunk rewrite (§1–§15):** owns `fbw_gl.c`, `fbw_gl.h`,
  `src/fbw_bridge.goose`, `tools/fbw_preview/headless.c`, `tools/fbw_preview/fbw_preview.sh`,
  `tools/fbw_preview/preview.goose`, and renderer-prefixed scenario files
  (`tools/fbw_preview/scenarios/render_*.txt`, `rewrite_*.txt`). Must not edit `src/fbw_core.goose`,
  `src/fbw_mobile.goose`, `src/calc_main.goose`, generated `calc_main.c/h`, or
  `tools/fbw_test/fbw_tests.goose`. Start with Phase 0 instrumentation/16-bit preview/corpus and the
  safe renderer-side depth/mesh work; keep legacy FFI compatibility.
- **Workstream B — Growth/world-map + Descent hidden-objective fix (§16–§17):** owns
  `src/fbw_core.goose`, `src/fbw_mobile.goose`, `tools/fbw_test/fbw_tests.goose`,
  `tools/fbw_preview/scenarios/mobile_*.txt` and new UI/map/run scenario files (not renderer-prefixed
  files). Must not edit `fbw_gl.c`, `fbw_gl.h`, `src/fbw_bridge.goose`, preview C/harness, or
  generated files. Implement M1–M3 and F1–F3, add tests/scenarios, and preserve save/worldgen/IDs.

Merge/review order: both may run in parallel because ownership is disjoint; the coordinator reviews
diffs, resolves any shared expectations (e.g., scene sync fields / preview scenario tokens), runs
`goose check src/calc_main.goose`, `goose format --check src/*.goose`,
`tools/fbw_test/run_tests.sh`, `tools/fbw_preview/fbw_preview.sh --build-only`, deterministic preview
scenarios at 1280×720 and 640×360 (including 16-bit depth for renderer), inspects PNGs/stats, then
builds/signs/copies the APK to `~/storage/shared/0/goosecalc.apk` and records SHA-256. Uncommitted
user work (`.gitignore`, `docs/development.md`, `tools/` additions) must be preserved.
