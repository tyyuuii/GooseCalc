# Fractal Block World — Render / LOD Visual Fix Plan

Status: **active plan** (HUD/2D UI is out of scope; the user reports the remaining visual bugs are in the 3D renderer / LOD path).

## Goal

Make FBW's 3D world render stably on-device (APK) and in the headless preview: no LOD pop-in/out, no chunk
appear/disappear, no remesh hitches on chunk crossings or block edits, and no APK-only depth/shader artifacts.
Keep world generation, gameplay, saves, block/entity IDs, and the Goose↔C FFI surface identical.

## Research findings (root causes to target)

1. **APK depth precision differs from preview.** `fbw_gl.c` builds the detail-band MVP with `znear=0.10`,
   `zfar=560.0`. The preview asks for `EGL_DEPTH_SIZE 24` (`tools/fbw_preview/headless.c:324`), but the Android
   rawdraw EGL config asks for **16-bit** depth (`rawdrawandroid/rawdraw/CNFGEGLDriver.c:64`, `EGL_ZBITS 16`).
   On a 16-bit depth buffer, coplanar/near-coplanar faces at 16–100+ blocks flicker or vanish when the camera
   moves; this cannot be reproduced by current preview captures. Fix depth range (and test at 16-bit precision),
   without changing world geometry.
2. **GLSL ES 1.00 portability / precision hazards (`fbw_gl.c` shader strings).**
   - `WORLD_VS` guards `varying highp/mediump vec3 v_pos` with `GL_FRAGMENT_PRECISION_HIGH` (a fragment-shader
     macro), while `WORLD_FS` uses the macro for both `v_pos` and other declarations. The resulting vertex/
     fragment precision can disagree on drivers.
   - `WORLD_FS` still declares `uniform highp vec2 u_fog_params` and `uniform highp vec4 u_light_pos[6]`
     unconditionally, so the `#else` fallback path is invalid on GPUs without fragment highp.
   - `v_meta` (uv, light, style+face encoding up to ~335) and the sky `hash31`/`h21` hashes are `mediump`.
     On fp16-mediump mobile GPUs this loses precision (material/face decode, UV fract patterns, star/cloud
     shimmer). Use highp where available with a valid mediump fallback; keep uniform/attribute names and
     visual style intact.
3. **Inward LOD selection creates visible churn.** `sync_inward_to_gl` (`src/fbw_mobile.goose`) only counts
   blocks passing `block_on_screen`, and when the cap is reached it evicts the least-recently-seen slot for any
   new on-screen candidate. Turning the camera changes the candidate set, so detailed inward subchunks are
   dropped and reloaded (appear/disappear). `fbw_gl_set_inward_meta` immediately clears `g_inw_vcnt` on change,
   and `mesh_inward_slot_pooled` drops sparse geometry by occupancy threshold at coarse tiers. Fix residency/
   hysteresis and keep old geometry until replacement VBOs are ready; preserve silhouettes/accents in pooling.
4. **Streaming remesh hitches.** On any `chunk_rev` change (chunk crossing **or block edit**),
   `sync_chunks_to_gl` does a full sync of the active chunk, 5 parents and all 342 neighbors, and calls
   `fbw_gl_mark_chunks_dirty()` which marks every neighbor VBO dirty. `fbw_gl_set_neighbor_meta` also clears
   each neighbor's 4096 blocks/VBO on every push. `rebuild_dirty_neighbors` pass 0 remeshes every visible dirty
   neighbor in one frame, and `rebuild_dirty_inward_slots` can bypass its budget when `g_inw_vcnt[si] == 0`.
   These are frame spikes and hole/popping sources. Keep neighbor VBOs in local chunk coordinates with a
   per-draw translated MVP (no new API/uniform/extern), preserve VBO/data across coordinate-only shifts,
   incremental sync, and enforce nearest-first per-frame budgets.
5. **Preview blind spot.** Preview uses 24-bit depth and software-replayed 2D; add deterministic render/LOD
   probe scenarios (turning, chunk crossing, near/far views) and validate at APK-like 16-bit precision.

## Hard constraints

- No new `extern fn`, no new `export fn` outside `src/calc_main.goose`, no new C symbols/API, no `fbw_gl.h`
  contract change, no new `.goose` modules, no new block/entity IDs, no save format changes.
- Do not touch `src/calc_main.goose`, `calc_main.c/h`, `src/fbw_bridge.goose`, `src/calc_bridge.goose`,
  run/meta gameplay logic, or existing user changes (`.gitignore`, `docs/development.md`, `tools/`).
- World block generation and gameplay results must stay identical; only presentation/streaming/LOD scheduling
  changes. Keep the same visual art direction (block styles).
- Small, targeted edits only. No file rewrites, no broad refactors, no unrelated cleanup.
- Main agent integrates and runs final checks; subagents do not build the APK or run broad tests.

## Workstreams & non-overlapping ownership

| Agent | Exclusive write scope | Task |
| --- | --- | --- |
| 1. Renderer GLSL + C pass | `fbw_gl.c` (shader strings and C functions; sole owner of this file) | All renderer fixes: shader precision/fallback/hashes; 16-bit-safe depth range; local-space neighbor VBOs + per-draw translated MVP; preserve neighbor data/VBO on coordinate-only meta changes; hard per-frame nearest-first budgets; keep old inward VBO until replacement; nearest-first deref. Keep `fbw_gl.h` API/FFI unchanged; only `static` helpers. |
| 2. Goose streaming/LOD pass | `src/fbw_mobile.goose`, `src/fbw_core.goose` (transient sync/LOD fields only; no save format changes) | Incremental chunk/neighbor sync (don't full-sync or mark all dirty on every `chunk_rev`); preserve coordinate-only neighbor moves without resending quads; invalidate-first before content replacement; stable inward LOD residency (distance-based selection/hysteresis instead of view-frustum churn); respect the C↔Goose meta contract below. Do not touch UI layout/save/gameplay. |
| 3. Verification probe | `tools/fbw_preview/scenarios/render_*.txt`, `fbw_preview_out/render_*` only (no source edits) | Create small deterministic scripts exercising turn/LOD, chunk crossing, near/far detail, and capture baseline PNGs with the existing preview binary; report commands/findings. |

Max **3** subagents at once (per user instruction). Agents 1–2 edit disjoint files; agent 3 writes only probe artifacts.

### C ↔ Goose neighbor meta contract

- `fbw_gl_set_neighbor_meta(nb, valid, dx,dy,dz,biome)`:
  - `valid==0`: invalidate and clear that slot's data/VBO as before.
  - `valid==1` when the slot was already valid: update coordinates/biome and keep blocks/VBO (coordinate-only
    move across chunk shifts; no remesh, no touching-neighbor remesh).
  - `valid==1` when the slot was invalid: clear/initialize data as before.
- Goose must call `fbw_gl_set_neighbor_meta(slot, 0, 0,0,0,0)` before `meta(...,1,...)` whenever block content
  changes or a slot is reused for a new chunk, then push that slot's quads. For a preserved chunk that only
  changes relative offset on a shift, call only `meta(...,1,new coords,...)` (no quad push). Do not call
  `fbw_gl_mark_chunks_dirty()` for ordinary chunk crossings/edits.

## Verification / exit criteria (main agent)

1. Inspect all diffs; confirm no forbidden symbols/files and no gameplay/save changes.
2. `goose check src/calc_main.goose` (0 errors), `goose format --check src/calc_*.goose`.
3. `tools/fbw_test/run_tests.sh` still 827/0.
4. `tools/fbw_preview/fbw_preview.sh --build-only`; run verifier scenarios at 1280×720 and 640×360, inspect
   captures (no LOD pop/holes/remesh artifacts, shader output sane).
5. Verify 16-bit depth behavior (temporary preview/host depth setting or a depth-precision test) and check no
   APK-only regressions.
6. Regular `make ...` APK build; verify signature; copy `goosecalc.apk` to `~/storage/shared/0/`.
