# Fractal Block World — OpenGL ES 3.x Migration and Chunk/LOD Correctness Specification

Status: **research complete; refreshed audit and implementation-ready plan** (documentation only at
this stage).
Date: 2026-12-19.
Reference device: HUAWEI STK-L21, HiSilicon Kirin 710, ARM Mali-G51, Android 10 (API 29).
Applies to commit `93ac67e` on the current `main` branch; baseline implementation was committed at
`b339749` ("Add FBW renderer rewrite plan, world map, and floor 7 fixes").
The refreshed code-level audit of the current chunk/LOD implementation and the concrete refactor
blueprint are in §15–§16. Sections §1–§14 remain the target contract; §15–§16 tie each rule to the
functions in the current tree and state the ordered implementation/gate sequence.

## 0. Relationship to earlier plans and non-negotiable constraints

This document is the authoritative technology and completion plan for the remaining FBW renderer
work. It:

- **supersedes the OpenGL ES 2.0 / GLSL ES 1.00 technology assumption** in
  `docs/RENDER_CHUNK_REWRITE_SPEC.md` §4.3, §8.3, §11, §13 and §15;
- adopts, but does not reopen, that document's v2 single-owner scene architecture (§5–§7), canonical
  handles/keys, padded snapshots, atomic bundle requirement, depth-band split doctrine (§8), inward
  preview contract (§9), performance model (§10), migration rules (§11), test corpus (§12), phased
  gates (§13), acceptance criteria (§14), and the completed gameplay/map/floor-7 work (Part II);
- replaces the "small targeted edits only" stance of `docs/RENDER_LOD_FIX_PLAN.md`: the remaining
  chunk/LOD failures come from duplicated ownership and slot-shaped interfaces, so incremental fixes
  inside those interfaces cannot make them reliable;
- **does not authorize desktop OpenGL 3.3.** Android exposes OpenGL ES through EGL; the target API
  is OpenGL ES 3.0 as the minimum modern path, with ES 3.1/3.2 features used only when explicitly
  probed, and a deliberate ES 2.0 fallback for ES2-only devices. No desktop-GL entry point, GLSL
  `#version 330`, or extension not present in the runtime is permitted.

Invariants that every implementation phase must preserve:

1. **Save/data format unchanged:** `FBWS` v1 + `FBW3`, `RUN!` sentinel and the 283-slot tail stay
   byte-compatible. Block IDs, entity IDs, world-generation results, recipes/outputs, map/growth and
   floor-7 behavior are unchanged outside presentation scheduling.
2. **Pure-Goose gameplay separation:** simulation, world data and LOD *request policy* stay in
   Goose. C `fbw_gl.c` only receives immutable snapshots/descriptors and renders them. C never calls
   into Goose and Goose never reads GL state for decisions (stats are debug-only).
3. **Goose bridge constraints:** all renderer FFI parameters/returns are integers (`i32`/`u64`
   passed as integer halves where needed, or fixed packed ints). No structs or pointers cross FFI.
   No new Goose modules. No new `export fn` outside `src/calc_main.goose`. Never hand-edit generated
   `calc_main.c` / `calc_main.h`; new `extern fn` declarations go only in
   `src/fbw_bridge.goose` in the existing style.
4. **Rawdraw HUD contract:** rawdrawandroid's 2D batch renderer must keep drawing identically over
   the 3D scene. The renderer restores every GL state item rawdraw relies on before returning, and
   the preview/on-device debug handshake proves it.
5. **Depth safety:** all 3D passes remain correct at **effective 16-bit depth** even when the device
   exposes a 24-bit buffer. The preview must exercise both native 24-bit and emulated 16-bit depth.
6. **Single clean working tree, staged commits:** every phase below is separately verifiable and
   committed only after its gate passes. Do not rewrite published tags/releases
   (`v0.5.0-beta` at `b339749`).

---

## 1. Executive decision

### 1.1 Graphics API and context policy

1. **Primary runtime path: OpenGL ES 3.2 when available -> 3.1 -> 3.0.** The app requests a context
   explicitly by version and runs the ES3 renderer/shader path only after verifying the resulting
   context's `GL_VERSION` major is at least 3 and the required ES3 entry points are non-null.
2. **Minimum modern shader/API baseline: OpenGL ES 3.0 / GLSL ES 3.00** (`#version 300 es`). ES 3.2
   on the reference phone is a capability ceiling, not a requirement. ES 3.1/3.2-only features
   (compute, SSBO, indirect draw, tessellation/geometry stages) are out of scope.
3. **Explicit ES 2.0 fallback path** exists for devices/drivers where ES3 context creation, required
   ES3 entry points, or ES3 shader compilation fails. It uses GLSL ES 1.00 and the ES2 subset
   (`attribute`/`varying`/`gl_FragColor`, no VAO requirement), but shares the v2 chunk ownership,
   bundle and depth-band logic wherever ES2 supports it. Fallback is a correctness path, not a
   performance promise; it must be smoke-tested in preview (`--gles 2`).
4. **Keep `minSdkVersion 23`** (already the manifest value) and `targetSdkVersion 29`. Android 6.0
   devices are the compatibility floor; the runtime gate is the API level of the actual GL context,
   never the compile-time `ANDROIDVERSION` macro.
5. **Do not link a hard ES3-only library dependency for the fallback path.** The app links the ES2
   entry points (`libGLESv2`) and resolves every ES3-only function through `eglGetProcAddress`
   (available via EGL 1.4 / `EGL_KHR_get_all_proc_addresses`, already present on the reference
   device) into a small function-pointer table. On ES3 contexts the table is verified complete
   before use. This removes the current situation where `rawdrawandroid/Makefile` links
   `-lGLESv3` while the preview links `-lGLESv2`, and prevents a missing `libGLESv3.so` on an
   ES2-only device from breaking startup. rawdrawandroid's own source uses only ES2-callable
   functions (its `chew.h` function-pointer declarations are not hard link requirements), so its
   Makefile can link `-lGLESv2 -lEGL`; if any ES3 symbol is later used by rawdraw, it goes through
   the same runtime lookup.
6. **Desktop OpenGL 3.3 is explicitly rejected** as a portability target. GLSL sources use ES 3.00
   syntax and EGL ES attributes only.

### 1.2 Why the remaining chunk/LOD defects need the full architecture

Phases 0/1 already produced split depth passes, indexed slab meshes, deferred slice retirement,
debug stats, 16-bit effective-depth emulation, incremental neighbor metadata, distance-based inward
residency with hysteresis, and per-frame budgets. Those changes removed the worst churn and gave
measurement tools, but the remaining design still has **two owners of chunk content** (Goose arrays
and C slot arrays), **derived duplicate state** (slot grids/skip grids/VBO counts), **slot identity
instead of content identity** (342 neighbor slots and 256/64 inward slots are cleared and reused in
place), **cross-chunk border lookups during meshing**, **per-slot VBO fallback allocations**, and
**fixed-count rebuild budgets** that can still publish partial or stale geometry. The glitches that
remain (hole flash when a subdivisible cell loses its coarse face before its preview is ready, chunk
seam/appear changes across slot reuse and crossings, LOD pop/blank at the cap boundary, isolated
frame spikes, depth shimmer under 16-bit-equivalent precision) are consequences of those structures.

ES 3.x makes the v2 solution cheaper and safer (VAOs remove per-draw attribute re-pointing and
preserve rawdraw's default-VAO state; core `glMapBufferRange`/buffer arenas and UBOs are available
for optional optimization; shader outputs and integer attributes are cleaner in GLSL ES 3.00), but
**ES3 alone does not fix the chunk/LOD bugs**. The correctness fix is the v2 data/bundle architecture
in §5–§9 plus the depth/state contracts in §10–§12. ES3 migration and v2 renderer completion are one
coordinated program with separately gated phases.

---

## 2. Research evidence

The following was measured on the reference device (Mali-G51) with the standalone probe built from
the NDK sysroot libraries; nothing in this section is inferred from desktop GL documentation.

### 2.1 EGL display, extensions and configs

Probe output (2026-12-19):

- `EGL_VERSION=1.4 Android META-EGL`, vendor `Android`; client API `OpenGL_ES`.
- Client extensions include `EGL_KHR_create_context`, `EGL_KHR_config_attribs`,
  `EGL_KHR_surfaceless_context`, `EGL_KHR_fence_sync`, `EGL_KHR_no_config_context`,
  `EGL_ANDROID_image_native_buffer`, `EGL_EXT_create_context_robustness`,
  `EGL_ANDROID_recordable`, `EGL_KHR_partial_update`.
- Only **6 window-capable configs** match `R=G=B=A=8`:
  - depth 0, stencil 0, samples 0 (id 1);
  - depth 24, stencil 0, samples 0 (id 2);
  - depth 24, stencil 8, samples 0 (id 3);
  - depth 24, stencil 8, samples 4/8/16 (ids 4/17/20).
  - All have `EGL_RENDERABLE_TYPE = 0x45` (ES1 bit 0x1 + ES2 bit 0x4 + ES3 bit 0x40).
  - **No 16-bit depth config exists** on this device. The rawdraw attribute list requests
    `EGL_DEPTH_SIZE 16` and the driver returns config id 2 with **24-bit depth**. A
    `GL_DEPTH_COMPONENT16` renderbuffer attachment is likewise reported as 24-bit
    (`GL_FRAMEBUFFER_COMPLETE`, queried depth size 24). Therefore "16-bit correctness" on this phone
    cannot mean a native 16-bit buffer; it must mean the depth math is safe for 16-bit quantization
    and is validated with the 1/256 depth-range emulation (§11).

### 2.2 Context version behavior

Using the 24-bit pbuffer/window config with `EGL_KHR_create_context`:

| Requested context | Result |
| --- | --- |
| `EGL_CONTEXT_CLIENT_VERSION=2` (legacy list) | succeeds; driver reports `OpenGL ES 3.2`, GLSL ES 3.20 |
| client version 3 only | succeeds; reports ES 3.2 / GLSL ES 3.20 |
| major 3, minor 1 | succeeds; reports ES 3.2 |
| major 3, minor 2 | succeeds; reports ES 3.2 |
| major 4, minor 0 | fails `EGL_BAD_MATCH (0x3009)` |

Key conclusions:

1. The current rawdrawandroid code is internally inconsistent: it requests
   `EGL_OPENGL_ES3_BIT` in the config when compiled with `ANDROIDVERSION >= 28`, but creates the
   context with `{ EGL_CONTEXT_CLIENT_VERSION, 2 }` (`rawdrawandroid/rawdraw/CNFGEGLDriver.c`).
   Mali promotes that to ES 3.2, which is why current ES3-ish experiments "work" here, but drivers
   are allowed to return exactly the requested major version. The migration must request the ES3
   context explicitly and verify it.
2. Because the config selection is compile-time, an ES2-only device running a target-29 build can be
   offered only ES3 renderable configs and never reach a fallback. Config/context selection must be
   a **runtime retry chain** (§3).
3. `EGL_KHR_create_context` is available here, so 3.2/3.1/3.0 requests use major/minor attributes.
   The code must check for the extension before using its enum values, then fall back to
   `EGL_CONTEXT_CLIENT_VERSION=3` and finally `=2`.

### 2.3 GL / GLSL capabilities on the resulting ES 3.2 context

- `GL_VENDOR=ARM`, `GL_RENDERER=Mali-G51`,
  `GL_VERSION=OpenGL ES 3.2 v1.r18p0-01rel0.caae7eec9919d9090a8a7e777d44918f`,
  `GLSL=OpenGL ES GLSL ES 3.20`.
- Limits: `MAX_TEXTURE_SIZE` 8192, `MAX_RENDERBUFFER_SIZE` 8192,
  `MAX_TEXTURE_IMAGE_UNITS` 16, `MAX_VERTEX_TEXTURE_IMAGE_UNITS` 16,
  `MAX_COMBINED_TEXTURE_IMAGE_UNITS` 96, `MAX_VERTEX_ATTRIBS` 16,
  `MAX_VERTEX_UNIFORM_VECTORS` 1024, `MAX_FRAGMENT_UNIFORM_VECTORS` 1024,
  `MAX_VARYING_VECTORS` 15, `MAX_VERTEX_UNIFORM_BLOCKS` 12,
  `MAX_FRAGMENT_UNIFORM_BLOCKS` 12, `MAX_UNIFORM_BLOCK_SIZE` 16384,
  `MAX_UNIFORM_BUFFER_BINDINGS` 72, `MAX_ELEMENTS_VERTICES`/`MAX_ELEMENTS_INDICES` 16,777,216,
  `MAX_ELEMENT_INDEX` 2,147,483,647, `MAX_COLOR_ATTACHMENTS`/`MAX_DRAW_BUFFERS` 4,
  `MAX_SAMPLES` 4.
- Extensions relevant to tuning (device-present, **not baseline requirements**):
  `GL_EXT_buffer_storage`, `GL_EXT_draw_elements_base_vertex`, `GL_OES_draw_elements_base_vertex`,
  `GL_EXT_clip_control`, `GL_EXT_discard_framebuffer`, `GL_KHR_debug`,
  `GL_OES_get_program_binary` / `GL_ARM_mali_program_binary`,
  `GL_EXT_multisampled_render_to_texture(2)`, `GL_EXT_sRGB`, `GL_EXT_texture_storage`,
  `GL_OES_depth_texture(24)`.
- 99 extension strings were reported (`GL_NUM_EXTENSIONS` in ES3 reports the count; the initial
  glcap counter printed 0 before using GL_NUM_EXTENSIONS).
- Core ES 3.0 functions confirmed present in the NDK GLES3 header/library interface and on the
  context: VAO create/bind/delete, `glMapBufferRange`/`glUnmapBuffer`, UBOs, instancing,
  `glInvalidateFramebuffer`, `glFenceSync`, `glVertexAttribIPointer`, 32-bit indices (via
  `GL_UNSIGNED_INT` index type and `MAX_ELEMENT_INDEX`). `glDrawElementsBaseVertex` is **not**
  part of ES 3.0 core (only extension/3.1+ in this stack), so it must not be assumed.

### 2.4 Rawdrawandroid and preview facts

- rawdrawandroid compiles with `<GLES3/gl3.h>` on Android and links `-lGLESv3 -lEGL`; the headless
  preview (`tools/fbw_preview/fbw_preview.sh`) builds `preview.c fbw_gl.c headless.c` with
  `-lEGL -lGLESv2`. `fbw_gl.c` includes the GLES3 header regardless.
- rawdrawandroid's 2D batch shaders are GLSL ES 1.00 (`attribute`, `varying`, `gl_FragColor`,
  `texture2D`). They compile under an ES 3.2 context because GLSL ES 1.00 remains accepted, but the
  migration should not depend on that accident. rawdraw's 2D path uses client-side attribute
  arrays on the default VAO, binds no VBO, enables attributes 0 and 1, and expects depth test off,
  depth mask false, blend on (`SRC_ALPHA, ONE_MINUS_SRC_ALPHA`), cull off, and program/texture
  bindings it sets itself. `fbw_gl_render_3d()` already restores these states and exposes a
  handshake check (`gl_state_handshake_ok`), but it does not yet check VAO binding, and it still
  uses the default VAO itself.
- `fbw_gl.c` includes GLES3 headers but emits `#version 100`-style shaders (`attribute`,
  `varying`, `gl_FragColor`), uses no VAO, binds `GL_ARRAY_BUFFER`/`GL_ELEMENT_ARRAY_BUFFER` per
  draw, and maintains both per-slot VBO arrays and the slab arena. The ES3 context is currently
  used only incidentally.
- Preview currently creates `EGL_OPENGL_ES2_BIT` pbuffer configs and a client-version-2 context, so
  it cannot exercise ES3 behavior or ES3 shader compilation unless extended; and it validates
  16-bit depth by `glDepthRangef(0, 1/256)` emulation because no native 16-bit config exists.

### 2.5 Current chunk/LOD ownership and sync facts (audit summary)

From `fbw_gl.c`, `fbw_gl.h`, `src/fbw_core.goose`, `src/fbw_mobile.goose`:

- Goose owns authoritative simulation blocks (`st.blocks`), cached outward parents
  (`st.parent_blocks[5]`), 342 neighbor slots (`neighbor_blocks[342 * 4096]`, `neighbor_valid`,
  `neighbor_dx/dy/dz`, `neighbor_fill`, `neighbor_gen`, `neighbor_dirty`, `neighbor_map`) and
  inward caches (`inward_blocks[256 * 4096]`, `inward_valid/seeds/blks/depths`, plus 64 L1 inward
  slots). The C renderer keeps a second copy (`g_neighbors`, `g_inward`, `g_l1_inward`) and derived
  grids (`g_inward_grid`, `g_l1_inward_grid`), ready flags, and per-slot VBO arrays
  (`g_nb_vbos[342]`, `g_inw_vbos[256]`, `g_l1_inw_vbos[64]`), plus the 14-slab indexed arena.
- `sync_chunks_to_gl()` does a full re-push on `sync_force` or depth change, re-pushes any parent
  whose validity/biome/coordinates changed, and iterates all 342 neighbor slots when `full != 0` or
  a slot is dirty. On ordinary `chunk_rev` changes it can still force a full pass via
  `fbw_gl_mark_chunks_dirty()` and clears/re-pushes dirty neighbor VBOs.
- `sync_inward_to_gl()` (partially fixed in `b339749`) selects Layer-0/Layer-1 candidates by
  distance with caps, hysteresis and per-frame upload budgets, writes quads into in-place slots,
  and keeps `l0_slot_grid`/`l1_slot_grid` mirrors. `fbw_gl_set_inward_meta` clears the slot's
  geometry count immediately; a slot replacement and the coarse shell's updated skip grid are not
  coupled to the upload budget as one atomic bundle, so a budget-limited or interrupted swap can
  show a hole or stale tier.
- `mesh_layer_to()`/`mesh_inward_slot_pooled()` use cross-slot `chunk_at`/`neighbor_at_offset`
  queries and skip grids while meshing. `upload_indexed_mesh()` splits a mesh into sections of at
  most 16,383 quads so 16-bit indices stay in range, allocates a slice from a slab, and uploads
  interleaved vertex+index bytes into one buffer per slab. When the arena cannot allocate (or
  `FBW_FORCE_LEGACY_MESH` is set), it falls back to the legacy per-slot VBO path; `index_mode`
  reports 0 in that case.
- `fbw_gl_push_*quad` receives four packed block bytes per u32; a 16x16x16 lookup volume is 1024
  calls per chunk, and a padded 18x18x18 snapshot is 1,458 calls. Push calls currently mutate
  renderer slot data directly and mark VBO dirty; there is no immutable snapshot/commit step.

**Depth precision is not the primary cause of the current visual bugs.** A 2026-12-19 comparison of
all matched preview captures at 16-bit emulation vs native 24-bit (236 PNG pairs, both resolutions,
space/LOD/cycles/crossings/depth modes, HUD included) measured pixels differing by more than 8/255:
mean 0.00293%, median 0.00087%, maximum 0.0432% (0.0318% on the tutorial-close capture, 0.0432% on a
LOD turn capture). The major failures (large-block jump/snap/vanish, seam/flash, partial scene,
budget pops) reproduce in both depth modes and cannot be explained by depth quantization. They come
from mutable slot identity, duplicate ownership, cross-slot meshing and non-atomic transitions,
described in §6 and tied to current functions in §15. Depth/state isolation remains required work
(§7, §16.7) but is secondary for these symptoms.

---

## 3. Renderer platform layer (EGL, linkage, lifecycle)

### 3.1 Runtime version negotiation

Implement one small C init routine used by both the Android app (`CNFGEGLDriver.c` around
`CNFGSetup`) and the preview (`headless.c`), sharing the selection logic (compile into both; no new
Goose module):

```
select display -> eglInitialize -> eglBindAPI(EGL_OPENGL_ES_API)
for each requested profile in [ES3.2, ES3.1, ES3.0, ES2.0]:
    choose config with:
      surface bit = WINDOW (Android) or PBUFFER (headless)
      RGBA 8/8/8/8, BUFFER_SIZE 32, STENCIL_SIZE 0
      DEPTH_SIZE >= 16 (prefer 24; accept 16; reject 0)
      RENDERABLE_TYPE = EGL_OPENGL_ES3_BIT for ES3.*, EGL_OPENGL_ES2_BIT for ES2
      SAMPLES = 0 (multisampling is not part of the 3D path; see §3.4)
    if no config: continue to next profile
    create context:
      ES3.2/3.1/3.0: if EGL_KHR_create_context present, use MAJOR/MINOR attrs;
                     else try EGL_CONTEXT_CLIENT_VERSION=3
      ES2.0: EGL_CONTEXT_CLIENT_VERSION=2
    if context fails: continue
    make current, query GL_VERSION/GL_SHADING_LANGUAGE_VERSION/GL_DEPTH_BITS
    if ES3 profile: require major >= requested major? [see below] and required proc table complete
    accept and record profile/context/version/depth
```

Requirements and details:

- For an ES3 major-3 request, accept a context whose reported major is **>= 3**; a driver may return
  a newer minor (this phone returns 3.2 for all three minor requests). Do not require exact minor
  equality. Record the actual major/minor from `GL_VERSION`.
- If `EGL_KHR_create_context` is absent or context creation fails with `EGL_BAD_MATCH`/`EGL_BAD_ATTRIBUTE`,
  retry with the next lower minor, then `EGL_CONTEXT_CLIENT_VERSION=3` (EGL 1.4 supports client
  version 3 for ES3; accept if the extension exists), then ES2. A failed `eglGetDisplay`/config
  search must not be fatal until the ES2 attempt also fails; current code proceeds after failed
  `eglChooseConfig` with `num_config` unchecked, which must be fixed.
- `EGL_OPENGL_ES3_BIT` (0x40) must be guarded by a local `#ifndef` for older EGL headers.
  `EGL_CONTEXT_MAJOR_VERSION`/`MINOR_VERSION` and `EGL_CONTEXT_MINOR_VERSION_KHR` come from the
  KHR extension enums; declare the needed constants locally when the NDK header lacks
  `<EGL/eglext.h>` (Termux sysroot has only `<EGL/egl.h>`, as found during probing).
- Accept whichever depth size the chosen config actually reports and store it. If 24 (reference
  phone), use native 24-bit depth; if 16, the 16-bit-safe pass design already applies. Never assume
  the requested depth equals the granted depth. Reject configs with depth 0.
- Config retry must not pick a config that is valid for ES2 but has `RENDERABLE_TYPE` lacking the
  ES3 bit when asking for ES3; pass the API bit in the attribute list, never rely on post-filtering.
- The legacy `#if ANDROIDVERSION >= 28` branch is deleted. API level does not determine GPU
  capability.
- Log one line at startup with: selected profile, `GL_VENDOR/RENDERER/VERSION`, GLSL version,
  config depth bits, and whether the ES2 fallback or an extension-dependent path is active. Keep it
  short and non-sensitive; the existing app log pattern is adequate.

### 3.2 Function dispatch and library linkage

Create a small `FbwGlesApi` table in `fbw_gl.c` (internal; surfaced in debug stats only as a
profile id). Required ES3 entries when the ES3 path is selected:

- VAO: `glGenVertexArrays`, `glBindVertexArray`, `glDeleteVertexArrays`.
- Shader/GL core: ES3 uses the same names as ES2 for `glCreateShader`...`glUniform*`; those link
  from `libGLESv2` and are directly callable.
- Optional-per-profile entries loaded only if used: `glMapBufferRange`, `glUnmapBuffer`,
  `glInvalidateFramebuffer`, `glFenceSync`/`glClientWaitSync`/`glDeleteSync`,
  `glDrawArraysInstanced`/`glDrawElementsInstanced`, `glVertexAttribIPointer`.
- Resolve all ES3-only names with `eglGetProcAddress` (cast through the portable pattern). Never
  call an ES3-only function through a null pointer; if any *required* pointer is missing, demote
  the profile to ES2 at startup before building resources. Required set for Phase A is only the VAO
  trio plus GLSL ES 3.00 compile success; other features are optional and feature-flagged.
- Link the app and preview with `-lGLESv2 -lEGL` (rawdrawandroid Makefile and
  `tools/fbw_preview/fbw_preview.sh`). Do not hard-link `-lGLESv3`. The `fbw_gl.c` public functions
  continue to compile against `<GLES3/gl3.h>` for types/enums, but every ES3-only call goes through
  the table. ES2 functions remain direct or table entries; keeping all GL calls behind one small
  wrapper layer makes the `--gles 2` fallback and a mock/test build possible.

### 3.3 Rawdrawandroid and HUD state contract

Keep rawdrawandroid's 2D code path intact; change only its EGL setup/linkage as above. The 3D
renderer uses its own VAO(s) on ES3 and must never mutate the default VAO that rawdraw uses:

1. On initialization in an ES3 context, create the renderer's own VAOs (per vertex layout/slab, see
   §6.3); leave VAO 0 untouched so rawdraw's enabled attributes 0/1 and client pointers remain as
   rawdraw configured them. On ES2, no VAO calls; each draw points attributes as today.
2. `fbw_gl_render_3d()` ends with a single `fbw_gl_restore_2d_state()` that:
   - binds the renderer's VAO off and then binds VAO 0 (ES3; no-op ES2);
   - disables attribute 2 if enabled; leaves rawdraw's attribute 0/1 enable state alone (the
     renderer has its own VAOs; on ES2 it can disable what it enabled and re-enable 0/1 as rawdraw
     expects);
   - binds `GL_ARRAY_BUFFER` 0 and `GL_ELEMENT_ARRAY_BUFFER` 0 (with VAO 0 bound, so it clears the
     default VAO's element binding, matching rawdraw's no-VBO client path);
   - uses program 0, disables depth test, sets depth mask false, disables cull face, enables blend
     and sets `glBlendFunc(SRC_ALPHA, ONE_MINUS_SRC_ALPHA)`;
   - restores active texture unit 0 and leaves texture 2D binding/state exactly as rawdraw expects
     (renderer uses no textures in 3D, so it must not disturb rawdraw's texture bindings; do not
     call `glActiveTexture` in 3D unless restored).
3. Extend `FbwGlDebugStats` in `fbw_gl.h` (new `FBW_GL_DEBUG_ABI`, see §13) with:
   `gles_major`, `gles_minor`, `gles_profile` (0 ES2 fallback, 1 ES3.0, 2 ES3.1, 3 ES3.2, -1 init),
   `context_explicit` (1 if attr-based request succeeded), `has_vao`, depth grant/emulation flags and
   handshake fields for `gl_state_vao` (value must be 0), `gl_state_attrib0_enabled`,
   `gl_state_attrib1_enabled`, `gl_state_attrib2_enabled`, `gl_state_blend_func_ok`. The handshake
   is queried after `render_3d` and before rawdraw's HUD draw in preview; on-device it can be
   sampled in the existing periodic debug stat log. Do not include these fields in gameplay logic.
4. Add a preview/HUD probe that draws rawdraw 2D text after 3D at both 1280x720 and 640x360 under
   both ES3 and ES2 contexts; screenshot diff against the same HUD drawn on a blank frame must show
   no missing/clipped glyphs and no 3D geometry affecting HUD blending.
5. rawdraw's shaders stay GLSL ES 1.00 by default (valid on both ES2 and ES3). Optional later
   cleanup can convert them to `#version 100` explicit; do not rewrite rawdraw's 2D shader
   architecture as part of this work.

### 3.4 Multisampling, surface and resize policy

- The 3D path requests `EGL_SAMPLES 0`. The existing config list already excludes multisampled
  configs unless explicitly requested; the fallback chain must not accidentally pick a 4x/8x/16x
  config (filter `EGL_SAMPLES == 0` when choosing). Multisampled configs remain available on the
  device for future work but are not required.
- Keep current resize/viewport behavior: `CNFGSwapBuffers`/`CNFGGetDimensions` remain the source of
  window pixels; `fbw_gl_set_viewport` receives logical pixels in preview and real pixels on device.
  Resizing must not recreate the context; GL resources are resolution-independent.
- Context loss (e.g., surface recreate, driver reset): current code assumes one context per process.
  Add a guarded `eglMakeCurrent`/`glIsProgram` check already in `render_3d` (every 32 frames); on
  failure set `g_gl_ready=0` and mark the whole scene dirty so all resources re-upload. With v2
  handles, rebuild only resources whose GL names are invalid; do not reset Goose scene state. On
  Android app restart, existing rawdraw behavior (recreate window/context and re-init renderer)
  remains; the 3D renderer's C state must be re-initializable without leaking old GL names.

---

## 4. ES 3.x renderer and shader design

### 4.1 GLSL ES 3.00 shader path

Author the sky and world shaders in a new ES3 source set; keep the existing GLSL ES 1.00 strings as
the ES2 fallback and as a visual parity reference. Requirements:

- First line exactly `#version 300 es` (no leading whitespace/comments before it). Follow with
  `precision highp float;` and `precision highp int;` in both stages. ES 3.0 requires highp
  floating point in both vertex and fragment stages; the old `GL_FRAGMENT_PRECISION_HIGH` /
  `FBW_HP` compile switch is removed from the ES3 sources. Continue compiling the ES2 strings with
  the existing validated highp/mediump fallback logic.
- Replace `attribute` / `varying` with `in` / `out`; give vertex inputs explicit
  `layout(location=0) in vec3 a_pos; layout(location=1) in vec4 a_meta; layout(location=2) in vec4
  a_col;` and the sky input `layout(location=0) in vec2 a_pos;`. Declare matching precisions on
  every linked `out`/`in` pair (`highp` for `v_pos`/`v_meta`, `lowp` for normalized color, matching
  the current intended varying precision).
- Replace `gl_FragColor` with an explicit output (`out vec4 fbw_fragColor;`). Uniform names,
  types, array sizes, arithmetic order, style constants, color table and animation inputs stay
  identical to the ES1.00 shader so rendered pixels remain the same up to float implementation
  noise. The ES3 shader still computes the same per-pixel block pattern, AO/light/style decode,
  sun/specular, rim, fog, flash, grid and sky/star/cloud math.
- **Shader inputs stay on the same attribute locations** in both paths. The ES2 linker uses
  `glBindAttribLocation` before link; ES3 uses explicit layout locations. A single compile helper
  selects the source set and records the actual path (`shader_lang` = ES2/ES3) in debug stats.
- **Compile/link diagnostics are mandatory.** Both `glGetShaderInfoLog` and `glGetProgramInfoLog`
  are printed (stderr in preview; existing Android log/printf in app) on failure. If the ES3 shader
  set fails to compile/link on an accepted ES3 context, log the reason, switch the shader path to
  the ES2-compatible GLSL ES 1.00 strings in the same ES3 context, rebuild all programs and set
  `shader_lang=ES2`; do not crash, do not render black. The acceptance target is that the ES3 path
  compiles cleanly on the reference device and in preview.
- Do not introduce textures, samplers, sRGB, MRTs, UBOs, or new uniforms into the first migration
  pass. The current uniform set fits comfortably within both stages (well below the measured
  1024-vector limits, including `u_light_pos[6]` / `u_light_col[6]`). Plain uniforms preserve
  exact parity and keep the ES2 fallback structurally identical. UBOs are a later measured
  optimization (§4.5).

**Local geometry and the vertex shader.** In v2 all mesh vertices are chunk-local (`[0,16]³`-like)
and positions are transformed per draw. The world vertex shader therefore takes a per-draw
transform, not just a pre-multiplied camera MVP, because the fragment shader needs a consistent
band-space position for block-grid, distance fog, cave ambient and player-light computation:

- Add a per-draw `u_model` (or equivalent 4x4 model-to-band-space) and a per-pass
  `u_view_proj`; compute `vec4 band_pos = u_model * vec4(a_pos, 1.0);` and `gl_Position =
  u_view_proj * band_pos;`, pass `v_pos = band_pos.xyz` to the fragment stage, and pass the
  band-space camera position in `u_cam`. All lighting/fog/pattern math then operates in the same
  coordinate space as today (current code computes `v_pos` from the vertex position and compares
  with `u_cam`). Do not pass huge world coordinates through float on parent bands; keep each
  band's origin relative and compute the double-precision model/view-proj on the CPU per draw.
- Current renderer's per-node translation is folded into the MVP translation column
  (`build_mvp_translated`), while `v_pos` is the untransformed local position. When switching to
  the model + band-space convention, verify that `v_pos` still lands in the exact same space used
  by the current fragment math for every band (L0 active/neighbors, L1 shell/previews, macro bands)
  using the reference parity captures. If a band's existing convention differs (e.g., scaled macro
  bands), the vertex shader/model matrix must reproduce that band's existing `v_pos` convention
  rather than forcing one global assumption.
- `u_grid_on` chunk grid, distance checks, fog and lights must remain visually identical for the
  same camera pose; include a parity scene with grid enabled and disabled and with lights near
  chunk borders.

**Precision rules for the ES3 path:** all position, fog, UV/cell and style/face decode math is
`highp`; color and final clamp may remain `lowp`/default. The ES3 sources must not depend on
`mediump` range for indices/UV up to 16.0+ offsets. GLSL ES 3.00 integer arithmetic is used only
for constants/loop counters; inputs stay `vec3/vec4` to avoid attribute type churn.

### 4.2 Vertex format and meshing

- Keep the existing 32-byte vertex layout for the first v2 implementation:
  `float a_pos[3]` at offset 0, `float a_meta[4]` at offset 12 (uv.x, uv.y, light, style/face/tier
  encoding), `uint8_t a_col[4]` at offset 28 (normalized RGBA). It is aligned for both ES2 and ES3,
  matches the current shader math and avoids a visual-format change in the same step as the
  ownership rewrite.
- Meshing is a pure function of `(padded 18³ snapshot, per-block color/style lookup, hole mask,
  tier/merge settings, content revision)`. It contains **zero world queries, zero global neighbor
  grids, zero GL calls**. Face emission, AO vertex lighting, diagonal flip, UV bleed offsets,
  style/face encoding and merged-quad greedy rules must reproduce the current reference mesher
  exactly; keep the legacy mesher behind a compile-time-only switch and a C/preview comparison
  harness until triangle/vertex equivalence is proven (see §14).
- Emit 4 vertices + 6 uint16 indices per merged quad (`[0,1,2,0,2,3]` pattern). A mesh section
  contains at most **16,383 quads** (65,532 vertices, max index 65,531) to keep indices well inside
  uint16 and match the existing safe constant. Larger meshes split into sections. Do not rely on
  `GL_UNSIGNED_INT` indices for the default path; uint32 index sections are an optional ES3-only
  optimization behind a feature flag.
- The block-color/style lookup remains a single C table lookup per block during meshing; preserve
  the exact table values in `block_color()`. Do not change world block IDs or color values.
- Vertex position coordinates remain block-local integers in float (0..16 plus face offsets).
  Quad sizes use the same 1/16-grid range as today; do not bake camera/parent/chunk world origin
  into vertices. AO/light values are computed during meshing, so a padded snapshot must contain
  the complete 1-voxel border for AO and face culling.

### 4.3 GPU mesh cache, VAOs and slab arena (ES3) / layout path (ES2)

**Object model (C only):**

- `FbwGpuMesh` (one per built variant revision) has `sections[]`; each section references
  `(slab, quad_start, quad_count, index_count, first_index_offset)`, plus `index_type` (uint16
  default; uint32 optional slab flag), `vertex_count`, `quad_count`, content revision/keys and a
  state (`CPU_READY`, `UPLOADING`, `GPU_READY`, `RETIRING`). `FbwGpuMesh` is immutable once
  `GPU_READY`; a replacement is uploaded into new slices before the owning bundle swaps pointers.
- **Slabs:** growable big GL buffer pairs/slabs with a max of 16,384 quads each when using uint16
  indices (65,536 vertices; indices 0..65,535 are valid). A slab uses a single GL buffer for both
  vertex data and index data or two buffers, but the layout is fixed:
  - vertex storage at the front (`quad_start*4*32` byte offset for a slice, absolute vertex
    indices within the slab);
  - index storage in a separate region (e.g., after the vertex region, or in a separate IBO), with
    indices stored as **absolute slab-local vertex indices**, not section-local `0..65535`.
  This is the key to VAO reuse: a slab's VAO points attributes at buffer offset 0 with stride 32;
  a draw only binds that slab's VAO and calls `glDrawElements` with the slice's index byte offset.
  No `glVertexAttribPointer` per section, and no base-vertex extension is needed.
  - Allocation is a free-list of quad ranges per slab; a section allocation reserves the same
    range in the vertex and index regions. Requested sizes >16,383 quads split. When no slab/free
    range fits, create/grow a slab under the configured byte cap; if still impossible, evict LRU
    non-visible meshes or leave the old bundle active and retry later. **There is no per-slot VBO
    fallback and no silent fallback to unindexed geometry.**
  - On ES3 core, create one VAO per slab when the slab is created. Bind VAO 0 for all buffer
    uploads and VAO management; never bind/update a slab buffer while its VAO is bound in a way
    that mutates captured state. The VAO captures the slab's array buffer and element buffer
    binding, and attribute pointers for locations 0 (3×float stride 32), 1 (4×float offset 12
    stride 32) and 2 (4×normalized uint8 offset 28 stride 32).
  - Upload slices with `glBufferSubData` after allocation (one call for vertices and one for
    indices, or one packed 32-byte-quad upload if using the current interleaved layout; absolute
    indices rule applies either way). `glBufferData` is used only when creating/growing a slab.
    Track upload bytes/time in stats. Baseline ES3 may optionally use `glMapBufferRange` with
    `GL_MAP_WRITE_BIT|GL_MAP_UNSYNCHRONIZED_BIT` for dynamic/stream buffers after profiling;
    core `glBufferSubData` is the required fallback. Device `GL_EXT_buffer_storage` persistent
    mapping is an optional later path only.
  - Retirement: when a bundle/mesh is replaced, its slices enter a per-slab retire queue with a
    frame watermark. Reuse only after a `glFenceSync`/`glClientWaitSync` confirms the last frame
    that could reference the slice completed, or (fallback) after a conservative multi-frame
    watermark (>=2 full frames with no reference). On context loss, drop all GL names and slabs;
    rebuild from the active scene descriptors.
- **ES2 fallback layout:** no VAOs; the same mesh/slab model is used, but each draw binds the
  slab buffer(s) and calls `glVertexAttribPointer` (the existing `bind_vert_layout` approach with
  the slice's vertex base offset). Indices remain uint16 section-local (indices 0..65,531). Slab
  allocation/retirement/budget logic is shared. `glFenceSync`/VAO calls are compile/runtime
  no-ops on ES2; retirement uses the multi-frame watermark. The ES2 fallback does not use uint32
  indices, instancing, UBOs, map-buffer extensions, or `glInvalidateFramebuffer` (none required).
- **Draw state tracker:** cache currently bound VAO/slab, bound program, blending/depth/cull state
  and uniform values per pass. In the ES3 path consecutive sections in the same slab need only
  one `glBindVertexArray`; draws with the same program only update the per-node model matrix and
  uniforms, then call `glDrawElements`. Never issue `glGetError()` per draw in production (it
  synchronizes/flushes); reserve error checks for startup and debug frames.
- **Stats additions:** per-frame and lifetime `slab_count/cap_used`, `upload_bytes/calls`,
  `buffer_data_calls`, `buffer_subdata_calls`, `map_calls` (optional path), `vao_binds`,
  `draw_elements_calls`, `mesh_build_busy_us`, `worker_jobs_done`, `retire_pending`, plus the
  existing pass/draw counters and `index_mode` (now always indexed: 1 when ES3 or ES2 slab path
  active, 0 only if initialization failed). Update `FbwGlDebugStats` under a new ABI version.

### 4.4 Mesh build/upload pipeline

- One or two dedicated C worker thread(s) build CPU meshes from immutable snapshots. Jobs are
  keyed by `(source handle, content revision, hole-mask/bundle version, tier)`; while a newer
  revision or mask is requested, obsolete queued jobs are dropped/coalesced before CPU work.
  Workers never touch GL and never read Goose memory; they copy the immutable snapshot pointer
  owned by C. Include a synchronous fallback (`FBW_SYNC_MESH=1` / no-pthread build) that runs the
  same jobs on the render thread under a bounded per-frame time budget (debug/verification only).
- Main thread (render thread) per frame:
  1. apply scene deltas/publish pending snapshots;
  2. collect completed CPU meshes up to an upload byte/time budget (initial target ≤1.5 ms and
     ≤512 KiB/frame, tunable) and upload to slab slices (GL calls only on this thread);
  3. publish bundles only when all referenced meshes are `GPU_READY` (base + preview refs) and the
     transform/descriptor is current; otherwise keep the previous published bundle drawing;
  4. build draw lists (frustum/distance cull by transformed AABB, sort near-to-far within each
     pass) from published bundles;
  5. execute the pass list (§10), then restore rawdraw state and mark retire candidates.
- Emergency path: if a required visible replacement cannot upload this frame (budget exhausted or
  slab full), keep old geometry visible; never clear base geometry to leave a hole. The next
  frame continues the upload. There is **no fixed "10/14 slots per frame" count tied to dense
  slot indices**; workloads are prioritized by screen relevance/distance with a time/byte cap, and
  the queue is coalesced by handle/revision.
- GPU memory cap: default total slab memory ≤32 MiB (same order as the current 14-slab arena),
  configurable in C compile-time constants; evict GPU_READY meshes with no published bundle ref
  (LRU by last draw/request) before allocating new slabs beyond the soft cap. Never evict meshes
  referenced by the active published bundle; snapshot CPU data may be released after all mesh
  variants that need it are built (or retained under a small configurable snapshot cache).

### 4.5 ES 3.x feature decision matrix

| Feature | Status | Use/decision |
| --- | --- | --- |
| Explicit ES3 context + version probe | **Required** | §3.1; runtime chain ES3.2→3.1→3.0→ES2. |
| GLSL ES 3.00 shaders | **Required on ES3 path** | §4.1; ES1.00 fallback strings retained. |
| Vertex Array Objects | **Required on ES3 path** | One per slab; zero VAO preserved for rawdraw. ES2 uses direct attribute pointers. |
| 16-bit indices + absolute slab-local vertex indices | **Required** | Enables VAO reuse without base-vertex extension; 16,383 quad sections. |
| `glFenceSync` retire safety | Recommended core ES3 | Use when present; watermarks fallback. |
| `glMapBufferRange` | Optional measured optimization | Upload/dynamic stream only; required baseline is `glBufferSubData`. |
| Uniform Buffer Objects | Optional measured optimization | Per-pass/per-frame shared data later; plain uniforms first for parity. |
| 32-bit indices | Optional later | Only if a slab/section >16,383 quads or measurement justifies doubled index bytes; check `MAX_ELEMENT_INDEX`. Never required for correctness. |
| Instanced draws | Optional later | Entities/particles/sky/cloud batches if CPU draw submission becomes a bottleneck; not needed for chunk meshes. |
| `glInvalidateFramebuffer` | Optional measured optimization | After final depth use in a pass/frame if profiling shows tile-memory benefit; do not invalidate data still needed. |
| Geometry/tessellation/compute/SSBO/indirect/base-vertex extension/persistent mapping/ASTC | **Out of scope** | Runtime-only experiments at most; never dependencies of the ES3 baseline or correctness. |
| EGL multisampling | Out of scope for 3D baseline | Request `EGL_SAMPLES=0`; filter config selection; revisit separately. |

---

## 5. Single-owner scene model and integer FFI v2

### 5.1 Ownership and identities

Adopt the v2 ownership model from `docs/RENDER_CHUNK_REWRITE_SPEC.md` §5 with the following
bindings to the ES3/v2 implementation:

- **Goose owns canonical world content.** A chunk or preview variant is identified by a canonical
  key derived from deterministic world identity: depth, biome, frame chain/seed identity, block id
  for inward cells, and chunk/sibling coordinates. Canonical keys are defined in Goose; C treats
  the two 32-bit key words as opaque identity. Same canonical content = same key; a slot number or
  neighbor offset is never part of a key.
- **Handles.** Goose allocates a monotonically increasing 31-bit nonzero `handle` (i32) when a
  canonical chunk/preview enters the render scene, and never reuses it for different content while
  alive. C stores handles in a registry table with generation/epoch validation; stale calls for a
  destroyed/recreated handle are rejected and counted in debug stats, never applied to a new
  resource. Handle 0 is invalid. Preview handles use a distinct namespace flag (e.g., high bit in
  band/type field) or a separate `preview_handle` registry; either way they cannot collide with
  chunk handles. Handles are renderer-session state only and are never saved.
- **ContentRevision (u32).** Goose increments a revision whenever content bytes of that canonical
  chunk change (load, block edit, generation/delta change). Snapshot staging and mesh requests
  carry the revision they represent. C guarantees a mesh derived from revision R is never drawn
  under a snapshot/revision mismatch; if multiple revisions arrive while building, the newest
  wins and older queued work is dropped.
- **No dense renderer slots.** The 342 `MAX_NEIGHBORS` slots, 256/64 inward slots, `l0_slot_grid`,
  `l1_slot_grid`, skip grids, `g_inward_grid`/`g_l1_inward_grid`, ready flags and C/Goose sync
  mirrors are removed by the end of Phase 4. The scene registry is keyed by handle; draw lists are
  rebuilt from published bundles each frame (O(active bundles), not 342-slot scans).
- **Simulation storage unchanged.** `st.blocks`, world generation, save serialization, entity
  arrays, map/growth and gameplay stay as they are. Goose may keep transient generation caches to
  avoid recomputing nested interiors, but their contents are copied into immutable padded
  snapshots before crossing FFI; the renderer never reads `st.inward_blocks` or neighbor caches
  again. When a cache entry is reused for different coordinates/content, its key/seed/generation
  must change and Goose sends a new snapshot revision (no in-place GL slot overwrite).
- **No shared lifetime.** After `commit_snapshot`, C owns its snapshot copy until the mesh built
  from it is complete (or handles in the descriptor are destroyed). C never calls Goose and never
  reads Goose memory. Goose never depends on C retaining a snapshot for any logic decision.

### 5.2 Padded snapshots (exact layout and update rules)

- A normal chunk snapshot is **18×18×18 bytes = 5,832 bytes = 1,458 packed u32 words**, covering
  local block coordinates `x,y,z ∈ [-1,16]` in each axis. Use the existing four-bytes-per-u32
  encoding: word `q` contains bytes `4q+0..4q+3` in little-endian order,
  `packed4 = b0 | (b1<<8) | (b2<<16) | (b3<<24)`.
- Define the byte order canonically in one helper/test used by both Goose and C. Recommended
  linear index: `idx18(x,y,z) = ((z+1)*18 + (y+1))*18 + (x+1)` for `x,y,z in -1..16`, so x is the
  fastest-varying axis within a row and z the slowest; word `q = idx18 >> 2`, byte lane
  = `idx18 & 3`. Interior blocks are local `x,y,z in 0..15`; border bytes come from the real
  deterministic world content at coordinates one block outside the chunk on each side (including
  diagonal/corner bytes, since AO/face culling can read diagonals depending on the mesher; the full
  18³ volume is sent so C never queries world state).
- Goose builds the 18³ snapshot by querying the existing deterministic world resolver at
  local coordinates -1..16 (active chunk via existing `world_block_rel`/chunk frame mapping,
  parent/L1 chunks via parent frame access, preview cells via the existing parent/chunk resolver
  around the cell's 16³ sub-volume). The generation functions, seeds, biome selection and block
  IDs are not modified. Snapshot construction is a pure function of canonical world state and
  revision.
- **Dirtying rules:** content changes (block edit, game load, world-depth change, initial chunk
  creation) mark the affected canonical chunk snapshot dirty. Since snapshots are built from
  canonical world coordinates, crossing a chunk boundary or loading/unloading a *different*
  neighbor does not change an already-valid snapshot's border bytes; the border is always resolved
  from world content, not from whichever neighbor slots happen to be loaded. Thus ordinary
  crossings require snapshot sends only for genuinely new canonical keys, not survivors. A block
  edit at a border updates the edited chunk and, if present in the scene, the face-adjacent chunk
  whose 18³ padding contains that block (resolved by world coordinates to its canonical handle; no
  all-342 scan). Edits inside a preview cell dirty that preview variant and its parent coarse
  chunk (hole/occupancy may change) as needed by the existing visual semantics.
- For snapshots derived from the same content but used by a tier variant, Goose sends the padded
  snapshot for that preview handle; caching identical snapshots between handles is allowed in
  Goose memory but is copied for each C handle request (or C can reference a shared immutable
  snapshot by id later; start simple with per-handle copy).

### 5.3 Scene sync protocol (integer FFI v2, final contract)

Names can be adjusted consistently in `fbw_gl.h` and `src/fbw_bridge.goose` during implementation,
but semantics and integer-only signatures are the contract. `key_lo/key_hi` are the two 32-bit
halves of the 64-bit canonical key; all coordinates are i32 integers (no floats/pointers; a
position in millimeters or a Q16.16 fixed value is encoded as i32, high half passed separately if
needed). Existing `fbw_gl_set_viewport/set_camera/...` wrappers may remain temporarily for legacy
mode and call the v2 scene setup internally.

```
// Scene-generation transition barrier (see §7.4). Pure frame-chain-preserving crossings stay
// in one generation; crossings that replace canonical frame/content identity use the barrier.
void fbw_gl_scene_set_generation(int generation, int keep_previous);
void fbw_gl_scene_commit_generation(int generation);
// chunk_create flags bit 0 = REQUIRED_COVER: must be GPU-published before commit_generation swaps.

// Frame and global view state (replaces scattered viewport/config calls in v2 path)
void fbw_gl_scene_begin_frame(int w, int h, int depth, int biome,
                              int flash_rgb, int flash_ms);
void fbw_gl_scene_set_camera(int px_mm, int py_mm, int pz_mm,
                             int yaw_mrad, int pitch_mrad, int roll_mrad,
                             int anim_ms);
void fbw_gl_scene_set_options(int disable_lod, int lod_dist_level,
                              int view_radius, int chunk_grid, int dark_caves);

// Canonical chunk create/destroy. band = 0..5 (scale 16^band, L0=0, L1=1, macros=2..5).
// bx/by/bz = integer chunk origin of this handle relative to the active band frame.
void fbw_gl_chunk_create(int handle, int key_lo, int key_hi, int band,
                         int bx, int by, int bz, int biome, int flags);
void fbw_gl_chunk_push_snapshot_quad(int handle, int qidx, int packed4);
void fbw_gl_chunk_commit_snapshot(int handle, int content_rev);
void fbw_gl_chunk_set_transform(int handle, int bx, int by, int bz, int biome);
void fbw_gl_chunk_destroy(int handle);

// Immutable inward preview variants. tier: 0 full 16^3, 1 8^3, 2 4^3 (existing semantics).
void fbw_gl_preview_create(int preview_handle, int parent_handle, int cell_idx,
                           int tier, int block_id, int biome);
void fbw_gl_preview_push_snapshot_quad(int preview_handle, int qidx, int packed4);
void fbw_gl_preview_commit(int preview_handle, int content_rev);
void fbw_gl_preview_destroy(int preview_handle);

// Desired cell binding; C derives the base chunk hole mask from current bindings.
void fbw_gl_cell_bind_preview(int parent_handle, int cell_idx, int preview_handle);
void fbw_gl_cell_unbind_preview(int parent_handle, int cell_idx);

// End-of-frame publish point: process deltas, collect uploads under budget, swap ready
// bundles atomically, apply transforms, retire old resources. render_3d draws published state.
void fbw_gl_scene_end_frame(void);
void fbw_gl_render_3d(void);
```

Details:

- `chunk_create` with an existing live handle is an error (counted, no state change); a destroyed
  handle is never reused. `band` selects the existing scale/tier group; `bx/by/bz` are the integer
  parent/chunk-frame offsets used to compute the double-precision band-space model transform in C
  (same values currently supplied to parent/neighbor meta). The C code computes all origins/scales
  in double and converts to float model/view matrices per draw; no world-coordinate translation is
  baked into vertices, and no i32 millimeter overflow is possible for macro bands.
- `chunk_push_snapshot_quad`: `qidx` must be in `0..1457`; calls are accepted in staging state and
  written to that handle's 5,832-byte staging buffer. Out-of-range or out-of-state pushes are
  ignored and flagged in debug stats. Push order may be random by `qidx` (word-addressed), but
  `commit_snapshot` requires all 1,458 words written once (or an explicit sequential count; track
  a completed-word bitmap). `commit_snapshot(handle, rev)` is the only point that atomically
  replaces the C-owned snapshot for that handle and queues mesh rebuilds for the new revision.
- `chunk_set_transform`: O(1) descriptor update; never touches snapshots, meshes, VBOs or
  hole masks. It only affects per-frame model matrices/AABB/frustum culling. Called on every
  surviving chunk whose frame-relative integer offset changes across crossings/recentering.
- `preview_create` derives the canonical preview identity from parent handle/cell/block/tier
  (Goose passes the canonical key fields it already uses; C indexes previews by preview handle and
  parent/cell association). Preview snapshots use the same 18³ layout and exact 18³-to-16³
  interior mapping; tier pooling must preserve all visible accents/portal blocks exactly (parity
  reference).
- `cell_bind_preview(parent, cell_idx, preview)`: sets the desired binding; C recomputes (or marks
  dirty) the base chunk's 4,096-bit hole mask from the set of bound previews. Multiple concurrent
  bind/unbind changes before the next `scene_end_frame` coalesce into one base bundle rebuild
  request carrying the final mask. Binding requires the preview handle to belong to that parent/
  cell and be committed; invalid/stale bindings are ignored with an error counter. `unbind`
  removes the desired binding; if the base mesh rebuild cannot complete this frame, the old
  published bundle (with its old hole mask and preview refs) remains drawn until the new base mesh
  and all its remaining preview refs are GPU-ready.
- `scene_end_frame` must be idempotent if called once per frame by Goose before `render_3d`;
  `render_3d` does not mutate scene ownership except advancing retire/fence state and stats. All
  GL allocation/upload happens in `scene_end_frame`/`render_3d` on the render thread.
- Legacy `fbw_gl_set_parent_meta` / `push_chunk_quad` / neighbor / inward functions remain only as
  a migration path until Goose call sites move; they are not a second owner for v2 handles and
  are removed in Phase 5. `fbw_gl_mark_chunks_dirty` and `fbw_gl_mark_inward_dirty` must not be
  called by v2 Goose code; any remaining legacy callers keep their current behavior only until
  their migration phase.

### 5.4 Bundle publish states (normative)

For each chunk handle C stores `desired` = `(snapshot_rev, hole_mask_version, transform)` and
`active` = immutable published `FbwBundle`:

```
EMPTY --commit_snapshot(rev)--> build desired base mesh (queued)
queued/build anything --> on failure or not ready: active stays unchanged
base mesh GPU_READY --> if no hole bindings: publish active = {mesh, no previews}
base mesh GPU_READY + all bound preview meshes GPU_READY -->
    publish active = {base mesh with final hole mask, ordered preview refs}
preview bind/unbind/tier change while active --> mark desired dirty; old active kept
destroy(handle) --> remove from draw registry; active bundle refs released;
                   meshes/slabs retire after fence/watermark
```

Invariants checked under debug assertions/tests: (1) every published base mesh was built with
exactly the hole mask matching the preview refs in the same bundle; (2) every preview ref in a
published bundle is `GPU_READY` and belongs to a bound cell of that parent; (3) a cell has zero
coarse faces only when its preview ref is present in the same published bundle; (4) no published
bundle references a retired slab slice; (5) no transform update ever bumps snapshot/mesh revision;
(6) active bundles are never partially updated in place; (7) **pass coupling:** for every published
bundle and every depth pass, a base mesh face hole for cell `C` and the bound preview ref for `C`
have identical pass/culling membership — either both are eligible in that pass or the cell is
submitted in neither. A preview is never culled independently from the base mesh whose hole it
covers (a preview inside a parent cell uses that cell's combined AABB/pass range; the pass filter
is evaluated at cell/bundle granularity, not separately per mesh).

---

## 6. Remaining chunk/LOD defects: causes and required fixes

This table is the correctness checklist for implementation. A visual repro that matches a row is not
closed by tuning constants; it is closed when the structural rule in the last column is in place and
its test gate passes.

| # | Observable failure | Structural cause in current code | Required v2 rule |
| --- | --- | --- | --- |
| G1 | Coarse block disappears (hole) before its inward preview appears, or a stale preview lingers after cell/tier change | `fbw_gl_set_inward_meta`/skip grids drop coarse faces as soon as Goose marks a cell ready; C meshes base shell with holes independent of whether the preview mesh is uploaded; slot replacement clears geometry in place. | A cell's coarse face removal exists only in the same immutable base mesh bundle that references its GPU-ready preview mesh; publish both atomically (§5.4), keep old bundle until then. |
| G2 | LOD detail pops/blinks when turning or at cap boundary | In-place inward slots are re-selected and cleared/re-pushed; old slot VBO overwritten; skip/ready mirrors drift; tier changes mark slots dirty and pooled geometry is dropped by occupancy. | Immutable preview variants/handles, view-independent selection with hysteresis + minimum dwell, desired binding vs published binding separation; tier change is a new immutable preview variant atomically swapped. |
| G3 | Chunk seam/hole/flicker at crossings or border edits | Neighbor slot identity is positional; `sync_neighbor_slot` resets slot then pushes quads; meshing reads other slots/grids (`chunk_at`, `neighbor_at_offset`), duplicate block stores can disagree; `mark_chunks_dirty`/full sync remeshes large sets. | Canonical chunk key + handle, immutable padded 18³ snapshot from deterministic world resolver, mesh only from snapshot, border edit dirties exact face-adjacent canonical handles; crossings only update transforms for survivors. |
| G4 | Frame spike/hitch on crossing, edit, shrink, or LOD toggle | Full 342-slot sync, per-slot `glBufferData`, fixed count budgets in one main-thread rebuild, legacy per-slot VBO fallback when arena alloc fails, global dirty marks. | Snapshot diff queue, coalesced immutable requests, worker meshing, slab `glBufferSubData` under time/byte budget, old bundle stays drawn on budget exhaustion; no per-slot VBO fallback. |
| G5 | Rare stale faces/overwritten geometry after rapid replacements or crossings | Legacy per-slot VBOs are overwritten by `glBufferData`/`glBufferData(NULL)` while a prior frame's GPU draw may still read them; 2-frame CPU watermark without fence does not guarantee GPU completion on a lagging queue. | Never mutate/rewrite a buffer referenced by a published bundle; allocate new slab slice, retire old slice after `glFenceSync` wait (or conservative watermark fallback) and bundle swap. On context loss rebuild, never reuse stale GL names. |
| G6 | Z-fighting / far-surface shimmer, especially APK vs preview | Preview uses 24-bit depth while some devices/configs expose 16-bit; projection ranges were not all validated against 16-bit quantization; depth state left from rawdraw (depth function/mask/scissor) can affect passes. | Explicit per-pass ranges/clears with 16-bit bound (§7.3), explicit depth function/mask/clear state at pass start, validate both native 24-bit and 1/256-emulated 16-bit depth in preview, record actual `GL_DEPTH_BITS`. |
| G7 | HUD corruption/missing glyphs after ES3 renderer | ES3 introduces VAO state; renderer uses default VAO/attributes and leaves buffers/program/blend/depth assumptions; rawdraw's 2D batch expects default VAO + client pointers and certain state. | Renderer owns its own VAOs; save/restore the exact 2D entry state and VAO 0; expand state handshake and HUD screenshot probe (§3.3, §7.2). |
| G8 | Black screen/crash on another ES3 driver or an ES2-only phone | Rawdraw asks ES3 config only by compile-time API macro, creates client-version-2 context; renderer compiles `#version 100`; hard link to `libGLESv3` on fallback; no runtime proc check. | Runtime context/config retry chain, verify reported version and proc table, explicit GLSL ES 3.00/1.00 dual compile path, `libGLESv2` baseline + resolved ES3 entry points, live fallback and preview `--gles 2`. |
| G9 | Duplicate memory and slow sync at large depth/space | Goose and C both store 342 neighbor chunks, 256+64 inward chunks and parent caches; per-frame sync copies/unpacks blocks on broad dirty conditions; fixed slot arrays bound residency. | Goose keeps simulation/caches only as generators; one C-owned padded snapshot per live handle until mesh build done; handles scale with active residency, no dense neighbor/inward slot mirror. |
| G10 | Blank/partial frame on shrink/grow/depth transition | Goose resets current chunk/cache and renderer sync clears/slot-replaces everything; old world geometry is removed before the new generation's chunks are built/uploaded. | Explicit scene-generation transition barrier: old published scene stays drawn until all required new-generation bundles are ready, then swap entire generation atomically (§7.4). Pure same-frame-chain crossings use transforms; crossings that change the canonical frame chain/seed/biome use the same barrier. |

### 6.1 Edit and crossing rules (normative)

- **Block edit in active chunk** at local `(x,y,z)`: increment active chunk content revision, mark its
  padded snapshot dirty. For each of the six face-adjacent canonical chunk coordinates that fall
  inside a loaded chunk handle, mark that handle's padded snapshot dirty *only if* the edited block
  lies in its one-block padding (it always does for the face neighbor). Diagonal neighbors do not
  need dirtying for a single block under the current six-face AO/face model unless the reference
  mesher reads diagonal padding; the full 18³ snapshot already contains diagonal bytes, so when
  those neighbors are first created they are correct. Rebuild only those handles whose snapshot
  actually changed; no global neighbor sweep and no inward re-push of unrelated cells. If the edit
  changes a subdivisible block/cell that has a bound preview or changes whether a cell is eligible,
  Goose updates that cell's desired binding/snapshot through the normal preview policy as well.
- **Chunk crossing (same depth):** compute the new canonical handles needed in the configured view
  radius from frame math (existing `step_air_single_axis`/frame stack logic unchanged). When the
  canonical frame chain/seed/biome is unchanged and only integer band-frame offsets move, call only
  `chunk_set_transform` for surviving keys; never resend a snapshot or rebuild a mesh. Create
  handles only for new keys and commit their snapshots; destroy handles that leave the radius (or
  hand them to an optional LRU cache). Before committing a crossing, keys that will enter the near
  view ring must already have live handles or be submitted as part of the transition (the previous
  ring-1 set is normally already live); far-ring handles may stream in progressively outside the
  old view/fog range. If the crossing changes the canonical frame chain (for example the new
  depth-`d` frame has a different seed/biome or generates a different world identity, as
  `step_air_single_axis` can do when crossing through an ancestor air cell), the affected content
  is **new canonical content**, not a survivor transform: use the §7.4 scene-generation barrier so
  the complete new scene swaps over the old complete scene. The previous active chunk is simply a
  handle; no special slot-0 invalidation path.
- **Depth shrink/grow or full tutorial transition:** use §7.4 scene generation swap. Do not call
  per-handle destroy on the old generation before requesting the swap; C retires the previous
  generation only after publishing the new one. Goose must create/commit a snapshot for every handle
  marked required in the new generation before commit; optional non-required handles (e.g., distant
  macro parents beyond far band) may arrive later and publish individually within the new
  generation.
- **Load game/save reset:** a full scene replacement: bump generation, create handles for all
  initially needed chunks (at minimum required active + immediate neighborhood), request swap, then
  reset renderer debug lifetime counters only through the existing debug API if desired. Save data
  does not contain handles.
- **LOD option change (`disable_lod`, `lod_dist_level`):** only the desired preview binding set
  changes; base chunk snapshots do not change. C coalesces base rebuilds with final hole masks and
  atomically swaps when preview meshes are ready. No effect on world data/save.

### 6.2 Acceptance tests mapped to this table

Each row gets a deterministic preview scenario and stats assertions (full matrix §9):

- G1/G2: space/planet approach, tutorial + nested interiors at depths 0/1/2+, camera turns to yaw
  0/90/180/270, `lod_dist_level` sweep 1..7, `disable_lod` toggle on/off, rapid step forward/back
  around a subdivisible cluster; assert no frame with a hole where a bound cell exists without a
  published preview, no base shell missing faces while preview refs absent, no residency changes on
  pure yaw/pitch rotation.
- G3: axis crossing ±X/±Y/±Z at L0 and L1/L2, boundary block edit for each face, survivor
  transforms parity, empty chunks, and border edits adjacent to an inward cell.
- G4/G5: stats during crossing/edit/shrink/LOD toggle: bounded upload bytes/time, no
  `glBufferData` per chunk rebuild (slab creation only), old bundle drawn until new ready, no retire
  of referenced slice (assertion), p95/max frame budget.
- G6: depth matrix native 24-bit + emulated 16-bit at 1280x720 and 640x360, inspect near/far seams
  and macro bands; assert stats `depth_bits` and emulation flag.
- G7: HUD-after-3D capture in both contexts/resolutions; handshake fields all pass; glyph probe.
- G8: `--gles auto` and `--gles 2` preview runs compile/render; simulated missing-proc test (unit
  helper) demotes profile; no hard `libGLESv3` link (`readelf -d` check on APK .so).
- G9: stats registry counts scale with handles, no 342-slot array in v2 code path; memory caps
  hold; snapshot push count matches content changes only.
- G10: shrink/grow/tutorial transition capture at the exact transition frame: previous complete
  scene remains until new complete scene swaps, no blank frame; generation/retire assertions pass.

---

## 7. Coordinates, draw graph, rawdraw state and depth

### 7.1 Mesh-local coordinates and band transforms

- All chunk/preview/parent meshes store vertices in local voxel coordinates used today (`[0,16]³`
  plus face offsets; previews keep their local subcell convention). The mesh cache key never
  contains a world origin or band-frame offset.
- A node descriptor is `(handle, band, bx, by, bz, biome)` where `band` corresponds to the existing
  scale groups: 0 = L0 active/neighborhood (scale 1), 1 = L1 parent (scale 16), 2 = parent scale
  256, 3 = 4096, 4 = 65,536, 5 = 1,048,576. `bx/by/bz` are the integer offsets already used by the
  parent/neighbor path; C computes the double-precision origin and scale relative to the current
  active band frame exactly as `compute_parent_origins()` does today, converts to float matrices,
  and never uploads world coordinates in vertices. This preserves precision at 1,048,576x scale.
- For each draw, set the per-node model matrix (translation + uniform scale, no rotation) and the
  pass view-projection matrix. No matrix data is packed into FFI; all inputs are integers. Model
  matrices are recomputed per frame from descriptors (cheap, O(visible nodes)); cache only the
  double origin table per band when inputs unchanged.
- AABB for culling is the local mesh AABB transformed by the node model into band/world space.
  Frustum planes are extracted per pass from that pass's view-projection; cull in double or careful
  float (band-relative ranges are small). Sort visible opaque nodes near-to-far within each pass by
  transformed AABB distance.
- Draw order (preserved): sky → macro cosmic bands (band 4/5 group) → parent bands 2/3 group →
  Layer-1 far/near → Layer-0 far/near + dynamic. Each group has its own projection/depth clears as
  §7.3. Parent group meshes can be one handle per macro band/canonical parent chunk; the transform
  descriptor and band isolate them so they never require remeshing when the frame shifts.
- Fragment lighting/fog/grid uses band-space `v_pos` and `u_cam` with the same numeric scale as the
  current shader for that band (verified by parity captures). Do not mix world and band coordinates
  in one dot product; the register/camera values come from the same band model.

### 7.2 GL state isolation and rawdraw handshake

The renderer must be robust against whatever 2D state rawdraw left at the end of the previous HUD
frame (especially scissor test, color mask, depth func/mask, blend, cull and VAO):

1. **Begin 3D:** at the start of `render_3d`, capture the 2D entry state needed for restoration
   (`GL_SCISSOR_TEST`, scissor box, `GL_COLOR_WRITEMASK`, `GL_DEPTH_TEST`, depth mask, depth func,
   depth range, cull face enable, blend enable, blend func/equation, viewport, draw framebuffer;
   these are once-per-frame queries, not per-draw). Then set the 3D baseline:
   `glDisable(GL_SCISSOR_TEST)` (so HUD panel clipping never clips 3D), `glColorMask(TRUE...)`,
   `glDisable(GL_BLEND)`, `glDisable(GL_CULL_FACE)` initially, `glEnable(GL_DEPTH_TEST)`,
   `glDepthFunc(GL_LESS)`, `glDepthMask(GL_TRUE)`, `glViewport(0,0,w,h)` and bind default
   framebuffer if needed. Do **not** reset `glDepthRangef` on every frame: if the preview's 16-bit
   emulation set it at context init, the 3D passes must inherit it. Restore the captured range at
   the end only if we did not intentionally set emulation (preview owns its test range; on device
   range is default).
2. **Per pass:** set depth mask/test/cull/blend explicitly as the pass table requires; never rely
   on previous pass state. `glClear(GL_DEPTH_BUFFER_BIT)` requires depth mask true; the clear helper
   sets it true and disables scissor first.
3. **End 3D / restore rawdraw:** bind VAO 0 (ES3) and clear renderer vertex state; on ES2 bind
   ARRAY/ELEMENT buffers 0 and re-enable attributes 0/1 / disable 2 as rawdraw's setup expects;
   restore the captured 2D state (scissor enable+box, color mask, depth test/mask/func, cull,
   blend enable/func, viewport, framebuffer). Let rawdraw continue to use its client arrays in
   VAO 0 unchanged. Do not leave the renderer's VAO or slab buffers bound. Do not touch rawdraw's
   texture objects/active texture in 3D.
4. **Handshake:** debug stats query live state immediately after `render_3d` and compare against
   the captured/expected entry state: `gl_is_vao0` (ES3), buffer bindings 0, program 0/rawdraw's?,
   depth test/mask values restored, scissor restored, cull/blend restored, attrib2 disabled,
   texture binding unchanged. `gl_state_handshake_ok` is the AND of all checks; preview script
   `assert` on it every frame. On device log a warning if it ever fails (no gameplay effect).

### 7.3 Depth correctness at 16 bits (normative pass table)

The split-band design from the rewrite spec remains. Each pass below has a dedicated projection
and does not rely on precision accumulated in a previous band; clear depth between passes as
listed. The renderer draws the **far pass first, clears depth, then draws the near pass**; the near
pass includes all geometry that can be closer than its far plane, and overlap regions are complete
in the near pass (near overwrites far where both draw). A node whose AABB intersects both ranges is
drawn in both passes and clipped by each projection; nodes outside a pass's range are skipped.

| Group / pass | Contents | Near | Far | Depth action / notes |
| --- | --- | --- | --- | --- |
| Sky | full-screen sky shader | n/a | n/a | depth test off, depth mask off, no clear needed |
| Macro 4/5 far | bands 4–5 | measure/tighten | measure/tighten | depth cleared before group; normalized macro coords |
| Macro 4/5 near | bands 4–5 | measure/tighten | measure/tighten | clear depth between far and near |
| Parent 2/3 far | bands 2–3 | 80 | 8192 (current) | clear depth before group; validate/quantize; tighten per band if needed |
| Parent 2/3 near | bands 2–3 | 0.25 | 128 (current) | clear depth between; overlap 80..128 |
| L1 far | band 1 + L1 previews | 20 | 560 | clear before group |
| L1 near | band 1 + L1 previews | 0.12 | 32 | clear depth between; overlap 20..32, complete near geometry |
| L0 far | band 0 chunks/previews | 16 | 96 | clear before group |
| L0 near + dynamic | band 0 chunks/previews/entities/particles/beams | 0.12 | 32 | clear depth between; overlap 16..32, dynamic near pass |

Notes and tuning rules:

- Preserve the current art/output and quantization checks. With 16-bit depth, approximate depth
  granularity in a pass is `z² / (near * (2^B - 1))` world units (`B=16`); at L0 near far=32 it is
  ~0.13 block (about 1/7.7 voxel), at L0 far=96 ~0.0088 block, at L1 far=560 ~0.24 world units =
  0.015 Layer-1 voxels (since Layer 1 voxel is 16 world units). If visual/quantized checks show
  L0 near edge shimmer on grazing surfaces, reduce the near far plane to 24 and the far pass near
  plane to 12 (keeping an overlap ≥4); re-run the depth matrix before/after. Macro parent ranges
  (`80..8192`, `0.25..128`) must be validated under the same formula in normalized units and
  tightened/split if needed; do not assume macro coordinates are exempt.
- `build_mvp_band` remains a single CPU helper for projection; pass zoom/blend into it as today.
  Near/far values live in one table/constants block; no pass may silently use another pass's
  projection.
- Depth clear must happen with depth mask true and scissor disabled. Do not clear color between 3D
  groups (sky/skybox fills background; later groups overwrite). Do not enable depth writes for
  transparent HUD (rawdraw restores depth mask off).
- Preview depth verification: run the full corpus twice, `--depth-bits 24` (native on this device)
  and `--depth-bits 16` (configured request; because this device has no native 16-bit config, the
  harness sets `glDepthRangef(0, 1/256)` on a 24-bit buffer and probes effective bits). Both must
  show no z-fighting/seams and stats must report actual bits + emulation mode. On a device with a
  real 16-bit config, the same gate applies with native bits=16.
- Depth emulation is test-only global state; do not reset depth range inside per-frame 3D state
  restore in preview. On device, never call `glDepthRangef` unless the actual config depth is 16
  and a decision requires remapping (not planned: pass ranges already fit 16 bits).

### 7.4 Scene-generation swap (cover old scene during depth transitions)

Add a generation field to the v2 FFI (all integers):

```
void fbw_gl_scene_set_generation(int generation, int keep_previous);
    // begins building a new generation; chunk_create/preview_create while active attach to it;
    // does not change what is drawn. keep_previous=1 means old drawn generation covers until swap.
void fbw_gl_scene_commit_generation(int generation);
    // requests atomic publish of this generation once all required handles are GPU-ready.
```

- `chunk_create` flags bit 0 = **REQUIRED_COVER**: this handle must have a published bundle
  (including an explicitly empty bundle for an empty chunk) before the generation can publish.
  Goose marks the handles needed to cover the visible scene at the new depth (active + immediate
  view radius); distant/optional parts may be omitted. Every created handle must receive a
  `commit_snapshot` (even zero-content) to count ready; empty snapshots still build an empty mesh
  bundle.
- C keeps the previous published generation's bundles drawing while the new generation builds and
  uploads within normal budgets. When all required new-generation bundles are published-ready (base
  + preview binder state) and `scene_commit_generation(gen)` was called, C swaps the entire drawn
  generation at a frame boundary, then retires the old generation's bundles through the normal
  fence/watermark path. Cannot be partially swapped: either old complete scene or new complete
  scene.
- If `keep_previous=0` (startup/no old scene), draw groups as their bundles become ready (sky
  covers background); acceptance focuses on complete-swap for transitions with an existing scene.
- If the new generation is cancelled (load reset/back), Goose calls `scene_set_generation` for the
  replacement; C drops uncommitted staged handles for the cancelled generation and keeps the old
  drawn generation or swaps to another complete generation. Never leak/retire still-drawn old
  bundles before the moment of swap. Stale handles from cancelled generations are rejected by
  generation/epoch validation.
- Ordinary same-depth crossings that preserve the canonical frame chain stay within one generation
  and do not wait for a global barrier; newly created far-boundary chunks can appear progressively
  as they complete (they are outside the previous view/fog range), while surviving chunks transform
  with zero remesh. A crossing that changes the canonical frame identity/content enough that the
  near scene is replaced (seed/biome/frame-chain change) is a scene-generation transition and uses
  the same required-cover commit barrier as shrink/grow.
- Debug stats expose `draw_generation`, `building_generation`, required/ready counts, and
  `generation_swap_count`; preview scripts assert swap occurred in one frame with no blank capture.
- Remove legacy whole-scene reset paths from `fbw_gl_mark_chunks_dirty`/inward cache invalidation
  as Goose migrates to generations; old C state may show until phase gate but must not remain in
  final code.

---

## 8. Inward LOD / preview policy (Goose-owned)

The renderer never decides which blocks deserve detailed previews. Goose owns the desired set;
C owns GPU lifetime and atomic publication.

### 8.1 Existing features that must be preserved

- Subdivisible blocks near the camera display their nested interior at 1/16 scale inside the block
  cell (Layer-0 inward preview) and the Layer-1 equivalents (1x-inside-parent previews), with the
  existing tiered pooling behavior and `disable_lod` / `lod_dist_level` user controls.
- `disable_lod = 1` ("LOD OPT OFF / FULL DETAIL") keeps the existing full-detail semantics/caps;
  the selection remains deterministic and view-independent apart from distance/visibility policy
  already defined.
- Portal/shrinkable blocks retain their priority over ordinary subdivisible blocks in candidate
  scoring; the exact visual identity of portal/icon blocks, accent blocks and nested structure is
  not watered down by pooling (parity reference meshes must match).
- Candidate generation reuses existing deterministic child seed/biome/block generation functions
  (`resolve_child_frame_seed`, `resolve_child_frame_biome`, child block generators,
  `resolve_subchunk_slot` caching as needed). Worldgen outputs are unchanged; only when/how a
  generated cell is submitted to the renderer changes.

### 8.2 Desired-set algorithm (Goose, pure/testable)

1. **Candidates per layer:** exposed/frontier blocks in the active L0 chunk volume (16³) and the
   L1 parent (16³) whose block is non-air and subdivisible, using the existing exposure rules
   (`layer0_block_exposed`, `layer1_block_exposed`, coverage/hole semantics). Distance is measured
   from the camera position to the cell center in the layer's world units. Candidate scoring is
   distance² with bounded bonuses/penalties for portal/shrinkable blocks and exposed-side classes
   (same order of magnitude as the current `sc < ...` scoring; tune only against visual tests).
2. **Distance thresholds:** add thresholds are derived from `lod_dist_level` (1..7) in the same
   spirit as `l0_base_d2`/`l1_base_d2` (portal multiplier 1.45, cap tables), with `disable_lod`
   using the full-detail thresholds. Selection must not use camera yaw/pitch/frustum direction:
   turning the camera never changes the desired set. Visibility culling at draw time remains C's
   job.
3. **Hysteresis and dwell:** a resident cell is evicted only when it is outside the remove
   threshold (e.g. 1.08–1.15× the add distance² margin) and a new candidate is meaningfully closer
   than it, and it has been resident for a minimum number of update ticks (dwell) or frames;
   floating at a cap boundary must not toggle add/remove each frame. Tier changes (16³ full vs
   pooled 8³/4³) use their own distance thresholds with the same add/remove separation and
   hysteresis; tier changes publish a new immutable preview variant via binding/swap, never an
   in-place slot clear.
4. **Caps/backpressure:** keep per-layer resident caps as configurable safety bounds (current
   defaults ~46..154 L0 depending on LOD level and 12..36 L1, max 256/64; caps are not dense slot
   indices and memory is allocated by live handle). Each update is bounded by a **work budget**
   (time/bytes or candidate count with nearest-first ordering) so one frame cannot submit hundreds
   of snapshot builds; optional snapshot generation is prioritized nearest-first and existing
   resident cells stay bound until their planned replacement is published. There is no
   "bypass budget when VBO empty" rule.
5. **Desired bindings:** Goose maintains, per parent chunk (active L0 chunk and L1 parent), a map
   `cell_idx -> desired preview identity (tier, block, key)`. Changes in the desired map are sent
   via `preview_create` (only for new/changed preview identities after its snapshot), bind/unbind
   calls, and `preview_destroy` when no longer referenced by any desired cell or cached variant.
   Reusing a cell for a new block identity gets a new preview handle/identity; never overwrite a
   live preview's snapshot in place.
6. **Snapshot request pacing:** for each newly desired preview handle, build its padded snapshot
   from deterministic child generation in Goose (nearest first) and push `preview_create` +
   `preview_push_snapshot_quad` (1,458 words) + `preview_commit`. This is the only path by which
   nested interior data crosses to C. Preview handles for pooled tiers carry their tier in the
   handle descriptor; the C mesher applies the exact reference pooling/decimation semantics
   (visible accents preserved) and emits its backdrop/coarse shell handling with the base mesh.

### 8.3 Bind/unbind and hole-mask lifecycle

- When a cell becomes **desired bound**, Goose calls `fbw_gl_cell_bind_preview(parent, cell,
  preview)` only after preview create/commit; C's desired hole mask includes that cell. While the
  preview mesh or the rebuilt base bundle is not ready, C keeps drawing the **old published
  bundle** (coarse faces for that cell if previously solid; or previous preview if replacing a
  variant). The cell is never left uncovered.
- When a cell is **unbound** (distance/eviction or `disable_lod` change), Goose calls
  `fbw_gl_cell_unbind_preview(parent, cell)`. C rebuilds the base mesh without the hole; while
  pending, the old bundle with its preview continues drawing, then swaps to the new complete base
  bundle and retires the preview mesh from the bundle (allowed into LRU cache by preview identity;
  see §4.4 memory cap).
- Changing tier: treat as unbind+bind (or bind replacement) to a new preview handle for the same
  cell. Desired binding points to the new preview; C builds/loads it and the base bundle with the
  same hole mask; publish only when the replacement preview mesh is GPU-ready. Old preview stays
  visible until then.
- `preview_destroy(handle)`: legal only when no published bundle references it and no desired
  binding points to it; C defers actual resource retirement to the frame/GPU fence watermark. If
  called while referenced, ignore/flag error and keep alive.
- C never consults Goose for readiness and Goose never queries C to decide bindings. Goose's
  desired map is the policy; C's published bundles are the rendering truth. Debug stats count
  `bindings_desired/bound_ready/pending_base/pending_preview`.

### 8.4 Pooling/tier parity rules

- The current tier code (`compute_slot_tier`, `mesh_inward_slot_pooled`) selects full 16³ vs
  pooled 8³/4³ based on distance and drops sparse geometry below an occupancy threshold. In v2,
  the **pooling decision remains per preview variant** (tier in handle), computed by the pure
  mesher from the full padded snapshot; it must not depend on slot IDs, neighbor readiness, or
  which other previews are loaded. Sparse accent/portal blocks are preserved according to the
  reference behavior (write explicit tests for sparse crystal/portal cells so the pooled mesh is
  neither empty nor missing accents).
- Tier is part of the preview identity/key; changing tier creates a separate variant snapshot
  (same deterministic interior content, different mesh resolution/pooling). Do not mutate an
  existing preview mesh on tier change.

---

## 9. Verification, preview tooling and observability

### 9.1 Preview harness upgrades

Extend `tools/fbw_preview/headless.c` / `tools/fbw_preview/fbw_preview.sh` (development tools only):

- `--gles auto|3.2|3.1|3|2` (default `auto` = same negotiation algorithm as the Android app):
  - ES3 modes request `EGL_OPENGL_ES3_BIT` pbuffer configs and create an explicit ES3 context
    (major/minor via `EGL_KHR_create_context` when available; client version 3 fallback). Log the
    reported `GL_VERSION`/GLSL and fail clearly if the requested profile is not obtained.
  - `--gles 2` requests `EGL_OPENGL_ES2_BIT` + client version 2 and exercises fallback renderer/
    shader strings; used as a required smoke/parity gate even on the ES3 phone.
- `--depth-bits 24|16` as today; `16` requests depth 16, records granted depth bits, and when the
  driver grants 24 runs the `glDepthRangef(0, 1/256)` 16-bit effective-depth emulation plus
  precision probe. `--stats` prints context profile, GLSL path (`shader_lang`), actual/emulated
  depth, VAO caps, pass/draw/upload/slab/registry stats, handshake and generation swap counters.
- Add script assertions (`expect handshake_ok`, `expect gles_major>=3`, `expect depth_emu=1`,
  `expect swaps...`, etc.) and machine-readable CSV rows (existing cycles CSV pattern) so scenarios
  fail loudly on stats regressions, not only by eyeballing PNGs. Keep PNG capture and optional
  Pillow recompression behavior.
- Add synthetic C-side test entry points compiled only into preview (no Goose FFI/gameplay effect)
  for mesher parity, slab allocator/retire invariants, bundle atomicity, generation swap, and
  profile/proc-table fallback simulation (e.g. force one missing ES3 proc and verify ES2 demotion).

### 9.2 Scenario corpus (run at 1280x720 and 640x360)

Use existing scenarios plus new focused scripts (names illustrative; checked into
`tools/fbw_preview/scenarios/`):

- **ES3/ES2 context matrix:** spawn/start, fixed pose + capture at both `--gles 3` and `--gles 2`,
  fixed `anim_ms`; compare ES3-vs-ES2 visual parity; assert shader logs clean, handshake ok.
- **LOD selection/hysteresis:** space/planet approach (`rewrite_space_planet_approach`), tutorial
  approach, nested interiors at depths 0/1/2+, camera stationary while yaw/pitch rotates full
  circles, slow walk toward/away across distance thresholds and caps, `lod_dist_level` 1..7 sweep,
  `disable_lod` toggle on/off/re-on; capture around every swap; assert no hole/blank frame, no
  residency change on pure rotation, no overflow of upload/worker budgets.
- **Chunk crossings/borders:** ±X/±Y/±Z crossings at multiple depths, block edits at chunk border
  faces including edits next to an inward cell, saves/loads at borders; assert surviving bundle
  transforms only (no snapshot pushes/rebuilds counted), exact seam pixels around edited border,
  no stale slot geometry.
- **Depth matrix:** all key near/far/top-down/turning/near-cube poses at native 24-bit and
  emulated 16-bit; inspect seams between macro bands and L1/L0 pass boundaries; assert stats depth
  mode and no handshake failure.
- **Transition atomicity:** shrink into tutorial at exact transition, grow out, ink/load reset,
  rapid double transition during pending upload; capture every frame around transition; assert one
  clean generation swap, no blank/partial shell frame, old bundles retire only after swap.
- **HUD-after-3D:** draw rawdraw 2D panel/text after `render_3d` in both resolutions and contexts;
  screenshot parity against HUD-only baseline (no clipped/missing glyphs, no 3D leaking over HUD).
- **Robustness:** empty/air chunks, context-loss reinit simulation (preview helper), invalid stale
  handles, oversized/invalid pushes, slab full/eviction path, worker fallback synchronous mode.

### 9.3 Regression gates (every milestone; exact commands follow repo docs)

1. `goose check src/calc_main.goose` (zero errors; existing warnings unchanged) and
   `goose format --check src/calc_main.goose` / `goose format --check src/*.goose` as used in the
   repo. Never hand-edit generated `calc_main.c`/`.h`; regenerate via the normal build.
2. `tools/fbw_test/run_tests.sh` — baseline from `b339749` is 1,720 passed / 0 failed (22
   sections); every phase keeps zero failures and adds tests for new pure Goose policy/key/
   snapshot/dirty logic.
3. Preview build (`tools/fbw_preview/fbw_preview.sh --build-only`) and the full scenario matrix at
   both resolutions/depths/GLES modes. Automated assertions must pass; inspect PNGs for geometry/
   shading changes and document any accepted pixel tolerance (floating-point/compiler variation
   only; ES3 vs ES2 parity expected within tiny tolerance, structural equality expected).
4. APK build (`make ...` as documented), `apksigner verify`, copy to
   `~/storage/shared/0/goosecalc.apk` only after gates pass; record SHA-256; verify `readelf -d`
   has no `libGLESv3.so` dependency and `nm`/strings show the expected context/profile log.
5. Save/data and gameplay compatibility: existing tests plus explicit round-trip fixture checks
   (`FBWS`/`FBW3`, sentinel, 283-slot tail, block/entity IDs, worldgen hashes) unchanged; no new
   Goose modules; no export fn outside `src/calc_main.goose`; no changes to pure gameplay outputs.
6. On-device sanity (human + logs) on the reference STK-L21: launch, HUD, depth/no-z-fighting,
   LOD toggles/levels, shrink/grow tutorial, long walk/mine at borders, background/resume,
   performance stats; capture log lines for context/profile/version and any handshake warning.

---

## 10. Performance model and budgets

The v2 architecture removes the dominant waste (duplicate ownership, full 342-slot sync, per-slot
VBO reallocation, cross-slot remeshing, UI-thread upload spikes). The ES3 path adds VAOs and
optional buffer techniques; keep measurement-driven decisions for optional features.

- **Draw cost:** merged indexed quads (4 vertices + 6 uint16 indices, 32 B/vertex) reduce vertex
  bytes versus 6 unindexed 32-B vertices per quad; slab VAOs avoid per-draw attribute rebinds on
  ES3. Frustum/distance cull by node AABB, sort opaque nodes near-to-far within each pass, skip
  empty sections, bind each slab VAO once per run of draws.
- **CPU cost:** snapshot build/copy only on content change; mesh builds on worker(s); main thread
  only commits deltas, polls workers, uploads under time/byte budget, computes a small per-frame
  draw list, updates uniforms, submits. Crossings are transform-only. Pure yaw/pitch never alters
  LOD residency or snapshots.
- **GPU memory:** slabs default ≤32 MiB total (configurable at compile time); snapshot/mesh queues
  bounded; LRU eviction only for unreferenced meshes/snapshots under memory pressure. On low-memory
  devices reduce slab cap; never allocate per-slot VBO arrays or fall back to legacy buffers.
- **Initial targets (reference Mali-G51, 1280x720; tune after profiling):**

| Metric | Target |
| --- | --- |
| Frame p95 total (sim+sync+render+HUD) | ≤16.6 ms (60 FPS), goal ≤10 ms |
| Main-thread render CPU p95 | ≤4 ms |
| Longest frame during ordinary crossing / shrink / LOD toggle | ≤33 ms, goal ≤20 ms (and no blank frame) |
| 16³ chunk CPU mesh build (worker) | ≤2 ms avg, ≤4 ms p95 |
| Preview variant build | ≤2 ms avg (pooled tiers faster) |
| Main-thread upload budget | ≤1.5 ms and ≤512 KiB/frame (adjustable), idle steady state 0 uploads |
| Draw calls | ≤120 typical radius 2 at 720p, ≤200 worst-case radius 3 |
| Resident GPU mesh memory | ≤32 MiB default slab cap |
| Resident CPU snapshot/mesh build memory | bounded queues/caps, goal ≤8 MiB |
| Steady-state per-frame heap alloc/free | zero (pooled scratch/queues) |
| Slab buffer allocations | only on slab create/grow; zero `glBufferData` per mesh rebuild |
| ES3 attribute pointer calls | zero per draw for slab geometry (VAO captured); ES2 may bind per draw |

- **Profiling/tuning loop:** use preview CSV/stats to verify budgets per phase; device logs (short
  summary every N frames or at phase boundary) to confirm thermal/FPS behavior. If profile shows
  GPU upload stalls on Mali, evaluate `glMapBufferRange`/orphaning/UBO/instancing/32-bit indices in
  that order as optional ES3 optimizations; keep correctness and ES2 fallback separation intact.
- **Allocator rule:** no per-frame heap allocation in steady state (reuse scratch, mesh result
  buffers, draw list arrays); worker results transferred via bounded queues; retire entries in
  pooled arrays or freed only on teardown.

---

## 11. Implementation phases, ownership and gates

Existing Phases 0/1 from `docs/RENDER_CHUNK_REWRITE_SPEC.md` are complete at `b339749` (split depth
passes, indexed slab arena with deferred retire, debug stats/timers, 16-bit preview emulation,
incremental neighbor meta, distance-based inward residency/hysteresis, bounded budgets, parity
captures, 1,720 Goose tests). The remaining work is staged as follows. Each phase is a commit (or
small set of internal commits) on `main` only after its gate is green; do not leave partial
migration mixed with legacy ownership at a release point.

### Phase E0 — Platform layer, preview contexts and state isolation (no architecture change)

Deliverables:

- Runtime EGL config/context negotiation chain in the Android driver
  (`rawdrawandroid/rawdraw/CNFGEGLDriver.c` helper) and preview `headless.c`, with explicit ES3.2
  → ES3.1 → ES3.0 → ES2 attempts, `EGL_KHR_create_context` guard, config/depth/sample filtering,
  actual-version/depth logging, error checks, and `EGL_SAMPLES=0` preference.
- `FbwGlesApi` dispatch in `fbw_gl.c` for ES3-only entry points via `eglGetProcAddress`; switch
  both Android and preview linkage to `-lGLESv2 -lEGL` (no hard `libGLESv3`); verify required
  proc-complete gate; initialize/teardown idempotently on context loss.
- Rawdraw/3D GL state isolation: capture/restore 2D entry state at start/end of `render_3d`,
  renderer uses its own future VAOs leaving default VAO untouched, disable/restore scissor,
  explicit depth func/mask and blend/cull state; expand debug stats/handshake (ABI v2) and update
  preview. Legacy renderer continues drawing its current geometry/shaders in the ES3 context.
- Preview flags `--gles auto|3.2|3.1|3|2` (default auto) and existing `--depth-bits 24|16`;
  expected/stats assertion support and synthetic proc-fallback test helper.
- Keep `FBW_SYNC`/legacy rendering unchanged; all old bugs may still reproduce (expected).

Gate: `goose check`, format, 1,720/0 Goose tests; preview builds and runs existing corpus at both
resolutions and depth modes on ES3 and ES2 contexts with current visuals; APK builds, logs ES3.2 on
STK-L21, `readelf -d` has no `libGLESv3.so`; HUD-after-3D probe handshake ok; no new GL errors; no
hard ES3 symbol unresolved on ES2 context.

### Phase E1 — GLSL ES 3.00 shader path with parity and fallback

Deliverables:

- New `#version 300 es` sky/world shader sources preserving the current math/outputs, explicit
  attribute locations, matching highp varyings and explicit fragment output; dual compile helper
  with full info logs; runtime shader path select; if ES3 shader compile/link fails in an ES3
  context, log and use GLSL ES 1.00 compatible strings in the same context; `shader_lang` stats.
- Keep the uniform interface (same names/types) initially; no UBO/feature change. Add parity
  captures with fixed animation time on ES3 vs ES2 paths and keep the ES2 shader source as the
  fallback reference for the life of the fallback path.
- Preview logs shader compile/link info once; assert clean compile for both `--gles 3` and
  `--gles 2`.

Gate: ES3 shader path compiles/links cleanly in preview and APK log; pixel parity with ES2 path on
existing scenarios (only floating-point/compiler-tolerance differences; no structural/style
change); 16-bit depth captures unchanged; tests green; no geometry architecture change yet.

### Phase 2 (v2 C core) — snapshots, pure mesher, arena/VAO, workers, bundles, generations

Deliverables in `fbw_gl.c`/`fbw_gl.h` (legacy render path still intact until Phase 3 switch):

- Scene registry + handle/generation validation; chunk/preview descriptors; immutable padded 18³
  snapshot staging (word-addressed push, bitmap/count commit validation, revisioning); transform
  descriptor math in double from integer inputs; scene-generation state machine.
- Pure padded-snapshot indexed mesher with exact reference parity (AO, UV bleed, styles/colors,
  face/tier encoding, section splitting at 16,383 quads, hole mask and pooling variants); no
  cross-slot/world/GL access. Keep a reference comparator/mesher test path.
- Slab allocator with absolute uint16 slab-local vertex indices and one VAO per slab (ES3); ES2
  layout path with same slab allocator; `glBufferSubData` slice uploads; free-list + retire queue
  with fence/watermark; memory cap/LRU; no per-slot VBO fallback.
- Worker queue (bounded, immutable snapshot pointers, obsolete revision coalescing, synchronous
  fallback) and main-thread upload scheduler under time/byte budget; bundle state machine pulling
  base+preview refs atomically; draw list/culling/sort skeleton and state tracker.
- Debug ABI fields for registry/mesh/slab/worker/bundle/generation + assertion hooks; synthetic
  preview tests for mesher parity, allocator/retire, bundle atomicity, upload budget hold/old-bundle
  persistence, generation swap and context-loss reinit.

Gate: all existing tests and preview scenarios unchanged through legacy path; new C synthetic
tests pass proving mesher output equals reference on sampled volumes, allocator never reuses a
live slice, upload scheduling respects budget and never flushes old geometry early, generation
swap is all-or-nothing; ES3/ES2 contexts both compile the new core; stats/ABI updated consistently
in preview and app build; no forbidden Goose/generated file changes.

### Phase 3 — Goose single-owner scene switch (chunks, parents, inward previews, transitions)

This is the correctness switch. It may be implemented in ordered sub-commits internally, but the
gate is evaluated on the complete switch:

- Goose canonical key manager and monotonic handle allocation for chunks/previews; padded 18³
  snapshot builder from existing deterministic resolvers/frame functions; content revisions and
  exact border-edit dirtying; crossing = transform updates for surviving handles, create/commit for
  new keys, destroy for leaving keys; scene-generation transitions for shrink/grow/tutorial/load
  with required-cover handles and atomic swap.
- Preview desired-binding manager porting the current residency/selection policy first (distance/
  caps/priority/hysteresis behavior preserved), creating preview handles from existing subchunk
  generation, padded preview snapshots, `preview_create/push/commit`, `cell_bind/unbind`; base
  chunk hole mask derived in C from bindings; tier changes as new preview variants; preview
  handle destroy rules/LRU.
- Wire v2 FFI in `src/fbw_bridge.goose` and `src/fbw_mobile.goose`; add only integer parameters;
  update call sites (`sync_chunks_to_gl`, `sync_inward_to_gl`, save/load/reset, depth transitions).
  Do not add `export fn` outside `src/calc_main.goose`; if any export is unavoidable it is added
  there and generated files are regenerated, never hand-edited.
- Remove the legacy renderer ownership and sync path once all call sites use v2: C `g_neighbors`,
  `g_inward`, `g_l1_inward` duplicate stores, `g_inward_grid`/`g_l1_inward_grid`/ready flags,
  per-slot VBO arrays, `fbw_gl_mark_chunks_dirty`/`fbw_gl_mark_inward_dirty` use in Goose, and
  Goose `sync_nb_*`, `l0_slot_grid`/`l1_slot_grid`, `inw_*` mirror fields that no longer serve
  simulation. Remove legacy union/meta/quad push functions for v2 chunks or keep only an unused
  compile-time legacy test path (removed in Phase 5). No full 342-slot scans remain.
- Keep world generator functions, seeds, block/entity IDs, run/meta/gameplay logic and save
  serialization untouched (only transient render-sync/LOD request fields in `fbw_mobile.goose` /
  `fbw_core.goose` as needed).

Gate: full scenario corpus (including space/planet/tutorial/nested, all crossings/border edits,
LOD matrix, save/load) shows zero G1–G10 failures; HUD handshake clean; depth matrix 24/16 pass;
Goose tests 1,720+ pass; save/worldgen fixtures byte-identical; APK runs all on-device flows with no
blank/partial transition; stats show snapshot sends only on content, transforms only on crossings,
old-bundle persistence during pending uploads, and atomic generation swap. No dense slot arrays or
mirrored sync state remain in the active code path.

### Phase 4 — LOD policy/tier hardening, memory/backpressure and cleanup

Deliverables:

- Refine Goose selection to the normative §8.2 rules: distance-only candidate scoring with
  hysteresis add/remove margins and minimum dwell, tier variants as immutable preview handles,
  configurable caps with nearest-first paced snapshot/request submission (no fixed whole-chunk
  rebuild budget tied to slots, no empty-geometry bypass), coalesced desired bindings, verify
  `disable_lod`/`lod_dist_level` behavior across 1..7 and toggle.
- Preview variant pooling parity tests (including sparse accent/portal cells preserving visible
  features and shell silhouettes); LRU cache/teardown for unreferenced preview/chunk meshes under
  memory cap; handle/retire stress test.
- Remove all remaining legacy renderer symbols/paths/fields and obsolete debug counters; clean
  unused helpers/constants from `fbw_gl.c`, `fbw_gl.h`, `src/fbw_mobile.goose`, `src/fbw_core.goose`;
  keep ES2 fallback shader/GL subset only. Ensure no dead `FBW_FORCE_LEGACY_MESH` production path.
- Update `docs/development.md` preview workflow (`--gles`, `--depth-bits`, stats assertions), and
  references in `docs/RENDER_CHUNK_REWRITE_SPEC.md` to point to this ES3/current spec.

Gate: full §9.3 suite at both resolutions and both depth modes and ES3/ES2 contexts; LOD stress
(circle turns, level sweep, rapid toggle, approach/retreat at boundaries) zero holes/popping and
bounded upload/worker stats; memory caps hold under eviction stress; final codebase removal audit
grep passes; performance targets in §10 within budget on reference device (record measurements).

### Phase 5 — Optimization, final verification and release packaging

Deliverables:

- Profile final ES3 path on STK-L21 and preview; tune pass ranges from depth matrix if required,
  upload budgets/slab cap/worker count, draw sorting and culling. Only add optional ES3
  optimizations if measured (e.g., `glMapBufferRange` upload/dynamic path, UBOs, instancing for
  entities, 32-bit indices) with feature probes, ES2 fallback and stats coverage; never trade away
  atomicity/correctness.
- Run complete verification gates (§9.3), inspect captures and logs, build/sign/verify APK, copy to
  `~/storage/shared/0/goosecalc.apk` after approval; prepare release notes with SHA-256 and
  measurements. Do not overwrite published tags/releases unless explicitly instructed; request
  approval before publishing a new release.
- Final documentation: implementation report mapping changed files/functions, phase measurements,
  scenario list/gates, known limits (e.g., no native 16-bit EGL config on reference device).

Gate: §12 acceptance criteria all met; clean `git status` after commit; commit/push only deliberate
changes after verification.

### 11.1 File/workstream ownership (single-writer discipline)

| Area | Files | Responsibility |
| --- | --- | --- |
| Platform / EGL / linkage | `rawdrawandroid/rawdraw/CNFGEGLDriver.c`, `rawdrawandroid/Makefile`, top-level `Makefile` only if link flags require, `tools/fbw_preview/headless.c`, `tools/fbw_preview/fbw_preview.sh` | Runtime context/config negotiation, `libGLESv2` linkage + ES3 proc table, preview modes, depth emulation, logging/stats output, HUD probe harness. Keep rawdraw 2D shaders/behavior intact. |
| Renderer C | `fbw_gl.c`, `fbw_gl.h` (debug struct/ABI), no new C file initially; if splitting later add coordinated Makefile + preview script entries | Dispatch/VAO/slab/mesher/worker/bundles/generations/draw list/state save-restore/stats. All renderer exports integer-only; no Goose includes/callbacks. |
| Goose FFI/bridge | `src/fbw_bridge.goose` (extern declarations only), `src/calc_main.goose` only if an export is truly required (regenerate outputs; never hand-edit `calc_main.c/h`) | Integer-only v2 declarations; no new modules/export functions otherwise. |
| Goose sync/LOD | `src/fbw_mobile.goose`, transient sync/LOD fields/helpers in `src/fbw_core.goose` | Canonical key/handle manager, padded snapshot builder, dirty edit/crossing/transition logic, preview desired-set policy, call-site migration and removal of mirrors. Gameplay/worldgen/save code paths untouched. |
| Verification/docs | `tools/fbw_test/*`, `tools/fbw_preview/scenarios/*`, `docs/development.md`, `docs/RENDER_CHUNK_REWRITE_SPEC.md`, this document | Add pure Goose tests, preview scripts/assertions, parity captures, measurements and doc updates. |

Do not edit generated `calc_main.c`/`calc_main.h`; do not modify save/worldgen/gameplay logic to
make renderer tests pass. Keep changes in one workstream staged and reviewed; changing the C and
Goose sides of a contract in the same phase commit (with the phase gate green) avoids dual-owner
drift.

---

## 12. Acceptance criteria (definition of done)

1. **Context/platform correctness:** On STK-L21 the app logs an explicitly requested ES3 context
   (driver reports ES3.2), actual depth bits, and shader path; preview can run both ES3 and ES2
   contexts and native-24/emulated-16 depth. No `libGLESv3.so` NEEDED dependency; all ES3-only
   entry points resolved/verified before use; a simulated missing-proc or failed ES3 context
   cleanly selects ES2 fallback; minSdk remains 23 and Android/rawdraw HUD works in both contexts.
2. **No chunk/LOD visual defects:** Space→planet approach, shrink into tutorial and nested
   interiors at depths 0/1/2+, camera turns, LOD level sweep and toggles, all axis crossings and
   border edits show no hole/flash/pop/blank/partial frame, no stale geometry, no disappearing
   coarse cube before preview, no seam gaps. The §6 matrix G1–G10 passes with scripted assertions
   and visual inspection at 1280x720 and 640x360.
3. **Single ownership and atomicity:** Final code has no dense neighbor/inward slot ownership,
   no duplicate C block stores, no skip-grid/ready mirrors, no canonical-key content collisions,
   no per-slot VBO fallback, and no cross-chunk/world queries during meshing. Debug assertions
   prove bundle invariants (§5.4), retirement never reuses referenced slices, transform updates
   never rebuild meshes, content changes update exactly the affected canonical snapshots, and
   scene generations swap atomically (old complete scene until new complete scene).
4. **Depth safety:** Every pass has documented near/far/clear rules; 16-bit quantization checks
   pass for all bands/passes, validated in preview at native 24-bit and 1/256-emulated 16-bit (plus
   native 16-bit if a device exposes it) and on the APK; no z-fighting/far shimmer across LOD,
   crossings and dynamic objects. Handshake restores 2D state including VAO 0, scissor and blend.
5. **ES3 shader/mesh parity:** `#version 300 es` shaders compile/link with no errors/warnings
   (info logs clean) and produce pixel-equivalent output to the ES2 reference (only floating-point
   tolerance); ES2 fallback context renders the same scenes; indexed v2 mesher matches the legacy
   reference geometry/attributes for sampled volumes and all style/face/AO rules preserved.
6. **Performance/resources (reference device, tuned via stats):** p95 frame ≤16.6 ms target
   (goal ≤10 ms), main-thread render CPU ≤4 ms p95, ordinary crossing/shrink/LOD-toggle worst frame
   ≤33 ms goal ≤20 ms with no blank frame; worker chunk mesh avg ≤2 ms/p95 ≤4 ms; uploads bounded
   per frame (≤1.5 ms/512 KiB initial); typical draw calls ≤120; slab memory ≤32 MiB default cap;
   zero per-frame heap allocation steady state; zero `glBufferData` per mesh rebuild/per-slot VBO
   allocations; zero per-draw attribute rebinds on ES3 slab draws; steady-state idle frames do no
   uploads.
7. **Compatibility/regression:** Goose test suite baseline 1,720/0 plus new tests all pass;
   `goose check src/calc_main.goose` clean (pre-existing warnings only); formatter check passes;
   no new Goose modules; no new `export fn` outside `src/calc_main.goose`; generated
   `calc_main.c/h` untouched by hand; save format (`FBWS` v1 + `FBW3`, `RUN!`, 283-slot tail),
   block/entity IDs, worldgen outputs, recipes/outputs, gameplay/map/floor-7 results and preview
   save/load fixtures unchanged; signed APK builds and verifies; HUD/2D game flows intact.
8. **Observability/reproducibility:** Debug ABI v2 stats expose context/profile, depth mode,
   shader path, registry/bundle/generation counts, worker/upload/slab/retire stats, handshake and
   assertion failures; preview scenarios cover G1–G10 and depth/GLES matrices with machine-checked
   expectations; corpus/commands documented; no gameplay dependency on debug queries. Final
   release documented with SHA-256, measurements and on-device verification evidence after user
   approval.

---

## 13. Risks, decisions and mitigations

- **ES2 fallback vs ES3-only code:** The primary ES3 path uses VAOs/GLSL ES 3.00, while ES2
  hardware has no VAO/uint32/highp guarantees. Mitigation: one internal GL dispatch layer with
  compile/runtime path selection, shared v2 data/bundle/depth policy, ES2 direct-point pointer
  path and GLSL ES 1.00 strings; preview `--gles 2` is a required gate. Correctness on ES2 is
  required; performance targets apply to the ES3 path on the reference device (ES2 gets functional
  correctness and no crash/regression).
- **No native 16-bit depth on reference device:** Config probing proved only 24-bit (and 0) depth
  configs exist; a `DEPTH_COMPONENT16` renderbuffer reports 24 bits. Mitigation: design and validate
  ranges mathematically for 16-bit, use the proven `glDepthRangef(0,1/256)` + precision probe to
  emulate effective 16-bit resolution on the 24-bit buffer in preview; keep the actual granted depth
  logged; test a native 16-bit device if one becomes available. Do not weaken the 16-bit range
  budget because the phone's native config is 24.
- **Rawdraw 2D under ES3 context:** GLSL ES 1.00 shader acceptance and default-VAO behavior are
  driver-dependent risks. Mitigation: explicit ES3 probe remains ES2-semantics only for 2D;
  renderer owns its VAOs and restores VAO 0/state; add HUD-after-3D screenshot and shader-log checks
  on device/preview. If a target driver rejects rawdraw's ES1.00 shader in ES3 context, demote to
  the ES2 context profile (the fallback chain) rather than modifying rawdraw's 2D math.
- **State capture overhead:** Querying scissor/color/depth/blend state once per frame could add
  driver overhead; measure. Mitigation: cache known rawdraw contract or query only touched values;
  preview/profile verifies p95; do not query per draw/pass.
- **Worker thread/Android lifecycle:** Bionic supports pthread; workers must never touch GL or
  survive teardown ambiguously. Mitigation: main-thread-only GL, bounded job queue with shutdown
  join on scene/renderer teardown, synchronous fallback flag, context-loss invalidation, no Goose
  memory pointers. Validate on-device background/resume and low-memory behavior.
- **Generation barrier deadlock/stall:** If Goose forgets to commit a required-cover handle or a
  snapshot never finishes, the scene could stay on the old generation. Mitigation: API validation,
  debug stats required/ready counts, watchdog warnings (no silent partial swap), Goose tests assert
  every required handle gets a commit including empty/air chunks; cancel/new generation path drops
  old staging; budgets guarantee progress each frame.
- **VAO/slab index design constraints:** Absolute uint16 indices limit a slab section's vertex
  index to <65,536; sections split at 16,383 quads. If a future mesh needs more, use multiple
  sections/slabs or the optional uint32 path, not base-vertex extension. Verify allocator handles
  fragmentation/eviction and mesh spanning multiple slabs; synthetic allocator tests gate this.
- **Performance regressions from snapshot transfer or clears:** 1,458 pushes/chunk and depth
  clears on tiled Mali can add overhead if done excessively. Mitigation: snapshots only on
  content/new handles (crossings are transform-only; edits localized), coalesce uploads/workers,
  no color clears, measure stats; optional `glMapBufferRange`/invalidate experiments only after
  profiling with feature guards.
- **Scope creep into gameplay/save/UI:** The migration must not change worldgen/save/IDs/recipes.
  Mitigation: file-ownership table, fixture/hash tests, diff audit each phase, keep debug API
  separate from Goose gameplay state, accept only presentation/scheduling changes outside the
  already-approved fixes.
- **Published history/tags:** `v0.5.0-beta` at `b339749` must not be rewritten. New work is
  committed on `main`; release/tag only after explicit approval per workflow. Working tree must be
  clean between phases; preserve any unrelated user work (none present at research time) rather
  than overwriting it.

---

## 14. Reference evidence and current baseline summary

- Reference probe (2026-12-19, STK-L21/Mali-G51): EGL 1.4 Android, `EGL_KHR_create_context`
  present; six 8/8/8/8 window configs with depth 0/24 and samples 0/4/8/16; no 16-bit depth
  config or renderbuffer; client version 2 and explicit major 3 minor 0/1/2 contexts all report
  `OpenGL ES 3.2 v1.r18p0-01rel0.caae7eec9919d9090a8a7e777d44918f`, GLSL ES 3.20; major 4 fails
  `EGL_BAD_MATCH`; rawdraw's request (`RGBA8, depth 16, ES3 bit`) selects config id 2 with 24-bit
  depth. GL limits/extensions listed in §2.3; VAO/32-bit index/map-buffer/instancing/fence core
  functions present on the ES3 context.
- Current code baseline at `b339749`: `fbw_gl.c` ES3 headers with GLSL ES 1.00 shaders, no VAO,
  split depth passes, per-slot VBOs plus 14-slab indexed arena with 16,383-quad sections,
  deferred 2-frame retire, legacy fallback path, debug stats ABI 1; rawdrawandroid links
  `-lGLESv3 -lEGL` and requests ES3 renderable only compile-time with client version 2; preview
  links `-lGLESv2`, creates ES2 context, validates 16-bit via 1/256 depth range emulation;
  Goose owns duplicate dense neighbor/inward stores and sync mirrors while prior incremental meta/
  hysteresis/budget fixes are present.
- Verification baseline: 1,720 Goose tests passing / 0 failed (22 sections), indexed-vs-legacy
  118/118 capture parity, preview corpus at 1280x720/640x360 with 24-bit and emulated 16-bit
  depth; APK `v0.5.0-beta` signed/verified; previous release artifacts/hashes superseded and not
  to be modified by this plan.

---

## 15. Re-audit of the current chunk/LOD implementation (commit `93ac67e`)

Status: **audit complete; normative diagnosis and implementation ordering.** This section refines
§1.2, §2.5, §5–§9 and §11 without changing the ES3 platform decisions, save/worldgen/FFI rules or
v2 ownership direction. It is based on reading the active path `fbw_mobile_tick_and_draw` →
`sync_chunks_to_gl` → `sync_inward_to_gl` → `fbw_gl_render_3d`, the Goose chunk/inward cache
functions, the preview corpus, and the matched 16-bit/24-bit captures.

### 15.1 Findings in order of importance

1. **The bugs are scene-state ownership/atomicity bugs, not shaders and not primarily depth.**
   Matched 16-bit-emulated vs 24-bit captures (236 pairs) differ by >8/255 on mean 0.00293% of
   pixels (median 0.00087%, max 0.0432%). The large failures in the corpus (jump/snap, biomes or
   chunks swapping in pieces, seam/hole flashes, LOD pops, frame spikes) occur in both depth modes.
   Depth precision work is still required, but tuning passes or shaders cannot fix these symptoms.
2. **Each chunk/preview has two mutable owners and several derived mirrors.** Goose owns
   authoritative blocks plus outward/inward caches and residency; C owns duplicate block arrays,
   grids, readiness flags, tiers, draw-origin mirrors, meshes and VBOs. There is no transaction or
   canonical identity connecting the copies; success depends on the exact order of many FFI calls
   and dirty flags.
3. **Slot numbers are used as chunk/preview identity.** Neighbor slots `0..341` and inward slots
   `0..255`/`0..63` are overwritten and reused in place. Content, coordinates, block ID, seed,
   biome, tier, mesh and draw origin are separately updated fields. A missed or deferred field
   update draws the wrong tuple; no assertion can detect stale content because no handle/revision
   identity exists.
4. **Replacement is not atomic across base shell, preview and budget boundaries.** `g_inward_grid`
   and `g_l1_inward_grid` remove coarse shell faces for cells considered ready, while preview
   meshes are rebuilt under a separate budget and visibility flag. The completeness of a cell is
   split across independent mutable state and two rebuild passes; a budget deferral, tier
   recompute, meta move or slot reuse can expose a coarse face, a hole or both in different frames.
   There is no pass-coupling rule either: base face holes and preview draw eligibility are
   evaluated by independent culling/pass checks.
5. **Meshing is not a pure function of one chunk.** Current meshers call `chunk_at`,
   `neighbor_at_offset`, `inward_occ` and read neighbor/inward grids while deciding face
   visibility, AO and shell skips. The same chunk produces different geometry depending on which
   other slots are loaded, their current coordinates and readiness. Coordinate-only neighbor moves
   (which explicitly skip remeshing) can therefore leave stale border occlusion/seams.
6. **Incremental fixes add flags/checks but leave the failure structure intact.** Ready flags,
   hysteresis and per-frame budgets reduced churn but cannot make overwrite/visibility/upload
   sequences atomic; each new case requires another mirror and order rule. The clean fix is to
   remove slot-shaped ownership and replace it with handles, immutable snapshots/assets and
   published bundles rather than adding more state to the current arrays.

### 15.2 Current execution path and state (audit map)

| Stage | Current functions | Mutable state touched | Why it matters |
| --- | --- | --- | --- |
| World generation / load / shift | `load_current_chunk_impl` (`src/fbw_core.goose:3465`), `load_current_chunk_shifted`, `resolve_neighbor_chunk` (`:3337`), `resolve_subchunk_slot` (`:3274`) | `st.blocks`, `st.parent_blocks[5]`, `st.neighbor_*[342]`, shared `st.inward_blocks[256]`, `chunk_rev`, validity/dirty arrays, `inward_used/seeds/blks` | Preserves live neighbor slots by subtracting shift deltas and invalidates the shared 256-slot inward cache. `step_air_single_axis` can change the frame chain/biome when crossing; `resolve_subchunk_slot` is a shared L0/L1 cache with collision replacement, not a canonical preview identity. |
| Chunk/neighbor sync | `sync_chunks_to_gl` (`src/fbw_mobile.goose:1355`), `sync_neighbor_slot` (`:1427`), `fbw_gl_push_chunk_quad`, `fbw_gl_set_parent_meta`, `fbw_gl_set_neighbor_meta`, `fbw_gl_push_neighbor_quad`, `fbw_gl_mark_chunks_dirty` (`fbw_gl.c:3102–3245`) | Goose `sync_*` mirrors; C `g_chunks[6]`, `g_parent_*`, `g_neighbors[342]`, `g_neighbor_map`, per-slot VBO/mesh/dirty arrays, global dirty flags | Full sync re-pushes active + 5 parents + valid neighbor content and calls `mark_chunks_dirty`. Ordinary crossing updates neighbor coordinates in place; `sync_neighbor_slot` then takes the meta-only path when content generation matches, so C keeps old neighbor geometry while neighbor lookup mapping changes. Layer-0 pushes mark shell/inward and local inward slots dirty; Layer-1 pushes mark every L1 inward slot dirty. |
| Inward/LOD sync | `sync_inward_to_gl` (`src/fbw_mobile.goose:1559`), `fbw_gl_set_lod_config`, `fbw_gl_set_inward_meta`/`set_l1_inward_meta`, `fbw_gl_push_inward_quad`/`push_l1_inward_quad` (`fbw_gl.c:3249–3335`) | Goose `inw_*`, `l1_inw_*`, `inw_valid`, `inw_last_seen`, `l0_slot_grid`, `l1_slot_grid`; C `g_inward[256]`/`g_l1_inward[64]`, metas, tiers, ready/grid flags, draw-coordinate mirrors | Candidate selection is distance-based but slots are reused in place; pushes open-code 1,024 quads per assignment and mutate C staging content before meta update. `inw_force` on streamed neighbor refresh triggers full validation/selection; global `chunk_rev` change revalidates every pinned slot and clears the Goose cache. C visibility depends on mirrored grid/ready state. |
| C frame rebuild/render | `fbw_gl_render_3d` (`fbw_gl.c:3484`), `refresh_inward_grid` (`:2196`), `rebuild_dirty_inward_slots` (`:2362`), `rebuild_band1_shell` (`:2253`), `rebuild_dirty_neighbors` (`:2316`) | All C grids/ready flags/counts/tiers/origins, slab arena and per-slot VBOs, global dirty flags | Tiers and skips are computed from live camera/C state; base shell is remeshed using current skip grids; inward slots are rebuilt nearest-first under fixed slot counts (16/6); neighbors rebuild ring-1 immediately and others under a 24-slot budget; meshing and uploads run synchronously on the main thread. |
| C meshing/upload | `mesh_layer_to` (`:2060`), `mesh_neighbor_to` (`:1827`), `mesh_inward_slot` (`:1694`), `mesh_inward_slot_pooled` (`:1608`), `inward_occ` (`:1511`), `chunk_at`/`neighbor_at_offset` (`:1434–1489`), `upload_indexed_mesh` (`:733`), per-slot `glBufferData` fallback | Output buffers + live slots/grids during mesh; slab allocator/retire queue; legacy per-slot VBO contents | Mesh output depends on other live slots/grids. Indexed slab path retires the old mesh after the new one uploads (good), but arena failure/forced fallback calls `glBufferData` on the same per-slot VBO that a previous published frame may still be reading. Watermark retirement is CPU-frame-based, not GPU-fence-based in all cases. |

### 15.3 Root causes tied to the current code

**R1 – Slot reuse is identity confusion.** `sync_neighbor_slot` explicitly implements a state
machine by slot number: invalidate meta, then set meta, then push 1,024 quads; `sync_inward_to_gl`
assigns a slot by `l0_slot_grid` or first-free slot and overwrites its content/meta in place.
`fbw_gl_set_neighbor_meta` and `fbw_gl_set_inward_meta` implement special cases for
coordinate-only changes, validity transitions and content replacement. There is no canonical key
or content revision in C, so C cannot reject a stale push, detect that a reused slot's old snapshot
was displayed, or tell whether two coordinates refer to the same deterministic content. A wrong
ordering or budget deferral produces an observable content/geometry mismatch rather than a detected
error.

**R2 – Split ownership and mirror drift.** Goose's `l0_slot_grid`, `l1_slot_grid`, `inw_*`,
`sync_*` and C's `g_inward_grid`/`g_l1_inward_grid`, `g_inw_ready`, `g_inw_grid_on`,
`g_inw_draw_*` all encode overlapping parts of the same truth. C grid membership is recomputed from
its own ready/mesh flags; Goose slot grids drive backend selection. Push calls mutate content and
set ready false; meta/set calls change validity/tier/coords and set global dirty flags; the next
render rebuilds some subset and regenerates the grid. Every observer sees a different instant of
this sequence. This is the structural source of holes, stale previews and replacing coarse detail
appearing/disappearing between frames, and it makes scripts/captures timing-sensitive.

**R3 – Replacement is non-atomic and budget-split.** Goose budgets assignments in quad pushes
(10/4 normal, 14/6 forced), while C budgets mesh rebuilds separately (16 L0/6 L1 slots) and
neighbors separately (24, with ring-1 immediate). These are different queues and counts. A slot can
be re-keyed/cleared in Goose and its replacement pushed, while its new mesh waits for C budget; the
base shell's skip grid is recomputed in `refresh_inward_grid`/`rebuild_band1_shell` from whatever
`ready`/count state C has that frame. Nothing ties the coarse-face removal to the same immutable
publish as the replacement preview. The visible result is a momentary coarse face/hole/old-tier
swap depending on which budget finishes first, not one atomic detail change.

**R4 – Cross-slot meshing makes geometry depend on residency.** `mesh_layer_to` skips cells using
`g_inward_grid`/`g_l1_inward_grid`; `mesh_layer_occ` consults `is_l1_covered_by_neighbor` and
`chunk_occ`; `mesh_neighbor_to` uses `neighbor_at_offset`/`chunk_at`; inward meshing uses
`inward_occ` (including skip grids) for face/AO queries. Therefore a face or AO value in chunk A
depends on live slots B/C, their coordinates and ready state at the instant A was meshed. When
neighbor slots change coordinates via the meta-only path, those lookups change but the affected
neighbor meshes are not all marked dirty, so old seam faces and AO remain. Conversely, unrelated
residency changes can alter a future remesh of A. Padding cannot be bolted onto this interface; the
mesher must receive one immutable padded snapshot and no access to current slots.

**R5 – Global invalidation and fan-out create spikes and partial states.** `fbw_gl_push_chunk_quad`
marks `g_shell_dirty`/`g_inward_dirty` for every changed layer-0/1 block; layer-1 changes mark every
L1 inward slot dirty; layer-0 changes mark a 3×3×3 neighborhood of inward slots via
`mark_l0_inward_around_block` and set `g_active_chunk_dirty`; parent-0 meta changes mark all L1
inward slots dirty. `fbw_gl_mark_chunks_dirty` marks all valid block-bearing neighbor VBOs dirty.
`sync_chunks_to_gl` on `sync_force`/depth full-runs all 342 neighbor slots and all five parent
quad streams. `sync_inward_to_gl` revalidates all pinned slots whenever global `chunk_rev` changes
(any edit/load) and gets forced by streamed neighbor refresh. This creates large synchronous
rebuilds and, because those rebuilds are budgeted across frames, longer-lived partial visual
states, which is why crossings/edits/LOD toggles show hitches or multi-frame pop.

**R6 – Legacy per-slot VBO fallback can overwrite live geometry.** The slab path is close to the
target rule: `upload_indexed_mesh` allocates new slab slices, uploads them and only then retires
`dst`'s old sections. But when slab allocation fails (or `FBW_FORCE_LEGACY_MESH` is set), every
rebuild path falls back to `fbw_upload_data` on a persistent per-slot `g_nb_vbos`/`g_inw_vbos`/
`g_l1_inw_vbos` buffer. `glBufferData` reallocates/overwrites that buffer while the previous
frame's draw may still be queued on the GPU; the frame watermark does not prove GPU completion.
This is a rare torn/stale geometry source under memory pressure or fallback and also means parity
captures can exercise two different GPU ownership paths. The fallback must be deleted from the
production/active path; allocation pressure waits or retires, never overwrites a published slice.

**R7 – Depth transitions are still non-atomic resets.** `load_current_chunk_impl` clears the shared
inward cache, bumps `chunk_rev`, resets neighbors and repopulates entities. A depth change sets
`sync_force`; `sync_chunks_to_gl` then marks all chunks/neighbors dirty and re-pushes active,
parents and neighbors. The old scene is replaced through several in-place dirty-rebuild frames
rather than swapping a complete generation. This produces the shrink/grow/tutorial blank/partial
transitions (G10) independent of depth precision. The depth quantization tests show only tiny pixel
differences; the large visible change comes from replacing scene content in pieces.

**R8 – Crossing can change canonical content or just coordinates; the current code treats both
mainly through slot mutation.** `step_air_single_axis`/`load_current_chunk_shifted` can change the
active frame chain/seed/biome (the crossing corpus logs show the preview's `biome` changing from
tutorial to space at the same depth after one step), or preserve content while shifting relative
coordinates. The current sync only compares `chunk_rev`/neighbor generation and uses slot
subtraction, so it cannot express “these are survivors with new transforms” versus “this is new
canonical content needing a complete transition.” The v2 key/frame rules must distinguish them:
pure coordinate recentering = transform-only for survivor handles; changed frame/seed/biome or
content = new canonical handles and a generation swap when near-view content changes.

### 15.4 Current vs target state model (normative)

| Concern | Current model (to remove) | Target model | Invariant |
| --- | --- | --- | --- |
| Identity | Slot index, coordinate grid mirror, `chunk_rev` global, `neighbor_gen` counter | Goose-allocated canonical key (frame chain/depth/biome/seed/cell/block/tier as applicable) + live handle; content revision per handle/preview | A handle names one canonical payload for its lifetime; handles are never reused; C treats keys opaque and validates handle/revision. |
| Chunk/preview content | Two copies (`st.*` plus C `g_chunks`/`g_neighbors`/`g_inward`), overwritten via per-quad FFI | Goose is the only generator; each live handle receives an immutable 18³ snapshot on commit; C owns its snapshot copy until mesh build/retirement; no world/slot reads by C | Mesh is a pure function of snapshot+mesher params; per-quad pushes never mutate a published snapshot/bundle. |
| Position | Mutable meta coordinates shared with content/mesh; coordinate shifts handled by special cases | Transform descriptor `(band, bx, by, bz, biome)` updated independently; C computes band origins in double and matrices in float | Transform update never dirties snapshot/mesh; crossing survivors change only transform descriptors. |
| Coarse shell vs preview visibility | Separate skip grids/ready flags; base shell and preview mesh rebuilt by separate dirty/budget passes | Desired binding table (cell→preview handle) plus immutable published bundle containing base mesh with final hole mask, bound preview refs and pass membership; base+preview visibility is one pointer swap | No cell is drawn as both coarse and preview, and never as neither when bound; pass eligibility of hole and preview is identical. |
| Replacement | Invalidate/overwrite slot in place then rebuild later under budget | New handle/revision/asset staged while old bundle remains active; publish new bundle only after all referenced assets are `GPU_READY`; retire old after fence/watermark | Any deferral, failure, or obsolete request leaves last published bundle intact; no partial in-place updates. |
| Transition | Global full dirty/sync over frames; old scene cleared before new complete | Generation state machine with required-cover barrier; new generation builds while old published generation stays drawn; swap all-or-nothing | Frame shows either complete old generation or complete new generation (absolute startup exception per §7.4). |
| Work scheduling | Separate fixed slot/quad budgets in Goose and C, synchronous main-thread mesh/upload | Single C-owned queues with byte/time/vertex budgets and priority (required cover, near, preview replacements, far); workers mesh CPU snapshots; upload scheduler slices bytes | Deferral only affects readiness, never mutates published state; measured frame budgets hold. |
| GPU storage | Slab arena plus per-slot legacy VBO fallback; watermark retire | Slab arena only (ES3 VAO/ES2 layout path); allocate new slices/sections per asset, upload bounded slices, retire via fence/watermark; LRU only unreferenced assets | No buffer range referenced by a published bundle is ever overwritten or reused; no active-path per-slot VBO. |
| Errors | Silent early returns/collisions; mismatched mirrors | Explicit state validation/rejection in C, counter increments, debug assertions; Goose keeps desired map separate from published truth | Invalid/stale operations have no effect on published state and are visible in stats/tests. |

### 15.5 Why this explains each observed class

- **Large inward block recedes/snaps/vanishes:** R1+R2+R3 for preview/shell visibility; R5/R6 for
  budget/upload timing. The coarse face skip and preview mesh draw are separate mutable states, and
  replacements overwrite/re-key slots rather than publishing a complete base+preview bundle.
- **Nested blocks pop on approach/turn:** R3+R5 plus tier recomputation from live slot state and
  C-side budget; any selection change re-enters the same mutable slot replacement path.
- **Crossing brings seams/stale faces or large content swaps:** R4 (cross-slot AO/culling and
  stale neighbor meshes on meta-only moves), R8 (frame-chain/content change not distinguished from
  coordinate recentering), and R7-style full resync when forced. The previous view can be replaced
  piecewise.
- **Shrink/grow/tutorial transition blanks or shows partial world:** R7 non-atomic generation reset
  (plus R2/R3 for previews), independent of depth precision; 16-bit emulation vs 24-bit captures
  differ by only tiny fractions.
- **Hitch/spike on edit/crossing/LOD toggle:** R5 global dirty fan-out and full 342/256 loops; R6
  synchronous fallback uploads; budgets convert the spike into multi-frame partial states.

---

## 16. Implementation blueprint for the chunk/LOD refactor

Status: **normative engineering blueprint** for Phases 2–4 in §11, incorporating the §15 findings.
All FFI remains integer-only; names below are C contract names (Goose declarations go only in
`src/fbw_bridge.goose`, with any export in `src/calc_main.goose` only). No save/worldgen output or
gameplay behavior is changed.

### 16.1 C registry objects and exact lifecycle

C has one registry keyed by live handle (`int`, nonzero) with entries allocated up front or from a
bounded pool (no steady-state malloc during frames). A handle entry owns a canonical key
(`key_lo/key_hi`), band/type, descriptor transform `(bx,by,bz,biome)`, snapshot state, mesh-asset
state, and published bundle pointer. C never interprets key semantics beyond equality/validation in
debug mode.

```text
Snapshot slot: EMPTY -> STAGING(rev) -> COMMITTED(rev) -> (asset requests) -> ...
Asset (per handle, rev, variant): REQUESTED -> BUILDING -> CPU_READY -> UPLOADING -> GPU_READY
                                                                       \-> FAILED (old bundle kept)
Published bundle (per handle): CURRENT -> DESIRED_DIRTY -> WAITING_FOR_ASSETS -> CURRENT(new pointer)
Handle lifetime: LIVE -> DESTROY_REQUESTED -> RETIRING (after last bundle ref drops) -> DEAD
Generation: ACTIVE(old) + BUILDING(new, optional) -> COMMITTING -> ACTIVE(new) -> old RETIRING
```

Normative rules:

- `chunk_create`/`preview_create` rejects an already-live handle, invalid key/flags/band or
  duplicate canonical key with a live handle (debug counter); it creates a fresh `EMPTY` entry with
  a monotonically increasing internal epoch. Handles are never reused in a renderer session.
- Staging a snapshot only changes `EMPTY`/`STAGING`; `commit_snapshot(handle, rev)` validates the
  complete word set and moves the payload into an immutable C-owned snapshot object, then queues an
  asset build for `(handle, rev, variant)`. It never edits the current published bundle. A newer
  revision supersedes older queued/unbuilt assets; an obsolete build completing later is discarded
  and counted (`obsolete_assets`).
- Mesh assets are immutable once `GPU_READY`: referencing bundles read them without mutation. A
  replacement asset for a newer revision/binding is a separate object. Releasing a slice/asset is
  legal only after no published bundle references it and GPU retirement has completed.
- `chunk_set_transform` updates only the descriptor fields; it recomputes origins/matrices/AABB on
  the next draw-list build and never changes snapshot revision, mesh asset or hole mask. A
  generation swap replaces the transform reference frame; this is a separate descriptor update and
  still no mesh rebuild for identical local geometry.

### 16.2 Snapshot transfer, validation and batching

The §5.2 18³ layout and `x`-fastest byte order are unchanged. The §5.3 single-word API remains the
correctness contract for staging; to avoid 1,458 FFI calls per chunk/preview on the Goose main
thread, add an equivalent integer-only batch form (implementation may use either or both):

```c
// Writes words qidx..qidx+3 (exactly 4 consecutive u32 words) into the staging bank.
void fbw_gl_chunk_push_snapshot_words4(int handle, int qidx0, int w0, int w1, int w2, int w3);
void fbw_gl_preview_push_snapshot_words4(int preview_handle, int qidx0,
                                         int w0, int w1, int w2, int w3);
// Single-word variants remain for the last words/tests: chunk_push_snapshot_quad(handle,qidx,packed4)
```

- Staging validates `handle` is live and in staging, `qidx` is in `0..1457`, no word is written
  twice, and batch ranges stay within the same handle's staging bank. Commit requires all 1,458
  words present exactly once (bitmap/count), then copies/swaps to an immutable snapshot; an
  incomplete/out-of-order commit is rejected, counted and leaves the previous snapshot/bundle
  intact.
- Goose builds the snapshot deterministically from the canonical world resolver/cell semantics
  (including existing `resolve_child_frame_*`, block generation and pooling rules). The shared
  `st.inward_blocks[256]` cache may remain an internal memoization aid, but cache slot ID, eviction
  and collision replacement must never leak into key/handle identity or into C state; if two
  desired previews hash-collide, the builder regenerates/copies each snapshot from canonical
  identity. `invalidate_inward_cache` no longer signals a renderer reset.
- Optional optimization after correctness gates: build snapshots in a small Goose work budget for
  far/optional handles, nearest/required first; required-cover handles must commit before the
  generation commit completes. Full snapshot sends happen only on new committed content/revision,
  never on transform updates or ordinary crossings of survivors.

### 16.3 Bundle publication and pass-coupling rules

A published bundle for a parent handle is an immutable tuple:

```
bundle = {
  generation, base_mesh_asset(rev, binding_version, hole_mask),
  preview_refs[(cell_idx, preview_asset, preview_rev, tier, local_transform)],
  descriptor(transform), pass_eligibility_flags
}
```

Publication protocol (C-owned, single-threaded on the render thread after worker results):

1. Goose updates desired bindings (`cell_bind_preview`/`cell_unbind_preview`) and preview
   create/push/commit through the normal handles; C recomputes the desired hole mask and a
   monotonic binding version. Multiple changes before the next `scene_end_frame` coalesce.
2. C requests a base asset for `(handle, rev, desired_hole_mask, binding_version)` when the mask
   changes. For a tier/preview replacement where the cell stays bound and occupancy does not
   change, the hole mask is identical; only a new preview asset is required and the base mesh can
   be reused.
3. A candidate bundle becomes publishable only when every asset it references is `GPU_READY`, the
   base asset's mask/binding version exactly matches the desired mask and the preview refs match
   the desired bindings for that parent. Then C atomically replaces the parent's active bundle
   pointer. If anything is pending, failed or superseded, the old bundle remains active.
4. Unbind keeps the old preview ref in the old active bundle until the new base asset without that
   hole is ready; publish then removes the preview ref and releases it (possibly into an
   unreferenced LRU by canonical preview key, never into slot-index ownership).
5. Destroying a bound preview is rejected while desired-referenced or published-referenced; it is
   retired only after the new bundle swap and GPU safety.
6. **Cell/pass coupling:** culling, distance-band selection and pass selection are evaluated once
   per published parent bundle/cell, using a combined cell AABB that includes the cell's bound
   preview volume. If the base mesh is eligible in a pass with a hole at cell `C`, the preview for
   `C` is eligible in that same pass; if the cell is rejected, neither is drawn. Individual preview
   AABB culling/range tests must not remove a preview while the base hole remains. The debug
   invariant counter checks per frame that no drawn base bundle has a hole whose preview ref was
   not drawn in the same pass, and no preview is drawn where the base face is present.

### 16.4 Frame scheduling, worker meshing and incremental upload

`scene_end_frame` is the only main-thread ownership/upload transition point (render_3d draws the
frozen active bundles; it may advance fences/retire bookkeeping but not ownership):

1. **Consume inputs:** validate committed handles/revisions, apply transform descriptor updates,
   bind/unbind deltas, generation set/commit requests; record latest desired state.
2. **Mesh dispatch:** enqueue CPU jobs for new/desired `(snapshot, variant)` assets. Workers read
   only immutable snapshots and emit compact indexed asset buffers (4 verts/quad + shared
   index pattern, sections ≤16,383 quads for uint16 indices). A bounded job queue and cancel/stale
   checks drop jobs whose handle/rev is destroyed or superseded. Meshing is pure and never touches
   GL, Goose memory or other slots.
3. **Upload:** collect ready CPU assets by priority: required-cover new generation, active preview
   replacement/base binding rebuild, near visible chunks, then optional/far assets. Allocate
   *new* slab sections (or a new slab for growth), `glBufferSubData` in bounded slices (target
   ≤64 KiB per slice/≤512 KiB and ≤1.5 ms per frame, tune via stats), and mark asset `GPU_READY`
   only after the last slice. Never overwrite a slice referenced by an active or retiring bundle.
   If the budget expires, stop mid-asset; it remains `UPLOADING` and unpublished; the old bundle
   remains drawn. If the slab arena cannot allocate and eviction of unreferenced assets does not
   free enough, wait and record `alloc_stall`; do not fall back to a mutable per-slot VBO.
4. **Bundle publication:** evaluate parent desired bundles and generations in the same budget/
   frame boundary; swap fully-ready bundles atomically; perform generation swap only when all
   required-cover handles are publishable (§7.4).
5. **Retire:** release superseded assets/bundles/slices after a GPU fence or conservative
   multi-frame watermark; count waits. Destroyed handles drop from draw enumeration immediately at
   the swap boundary.
6. **Draw:** `render_3d` builds draw lists by enumerating active bundles in the active generation
   (no 342-slot/dense scans), computes transforms in double→float, sorts within passes, applies
   §7.2 state restore and §7.3 depth pass table. No state mutation that changes ownership.

Budgets are measured in bytes/time and asset work, not slot counts or quad-push counts. Goose
snapshot submission and C meshing/upload queues are decoupled. Under sustained overrun the old
complete scene remains visible; correctness never depends on finishing inside one budget.

### 16.5 Crossing, edit and generation rules (implementation detail)

- **Canonical key includes content identity:** frame chain/depth/band, biome, seed/frame identity,
  chunk coordinates, and for previews parent identity + cell + block + tier variant. It never
  includes a slot number, a C pointer, a transient cache index or a draw offset. Goose computes
  keys and owns the key→handle table; C stores key words only for validation/debug.
- **Prefetch/near ring invariant:** before applying a coordinate crossing, all handles whose cells
  can enter the near view (the old ring-1 set plus next boundary keys when within view radius) must
  already be live and committed or created in the same transition; the old active chunk remains a
  survivor handle with a new transform. Thus crossing does not reveal an unsubmitted near chunk.
- **Pure recentering:** if the canonical frame chain/seed/biome is unchanged, only
  `chunk_set_transform` calls are sent for surviving keys; zero snapshot commits/mesh builds for
  them. New far-ring keys are created/committed progressively as they complete. Leaving keys are
  destroyed and retired after swap/fence.
- **Content-changing crossing:** if crossing changes the active frame chain/seed/biome such that
  near-scene canonical keys are new content, start a new generation with required-cover handles for
  the new near scene and keep the old generation drawn until the complete new scene is publishable.
  Do not mix old/new content by coordinate slot reuse.
- **Edits:** update the owning canonical chunk revision/snapshot; for each of the six face-adjacent
  canonical chunk keys (if live), update its snapshot only when the edited local coordinate lies in
  its padding (always for a direct face neighbor; use the deterministic world resolver rather than
  scanning slots/grids). If a preview cell’s block changed or it becomes/ceases to be eligible,
  update that parent’s desired binding map and preview handles normally. Diagonal/other chunks are
  untouched until their own edits.
- **Depth shrink/grow/tutorial/load:** bump scene generation, create/commit required-cover handles
  including explicitly empty chunks, mark all required handles and previews; swap atomically when
  ready. Do not call per-handle destroys on the old generation before swap.
- **LOD option/level change:** changes only desired preview bindings/tier handles; snapshots of base
  chunks do not change. C rebuilds/publishes bundles with final masks; old bundles stay visible
  during pending changes.

### 16.6 LOD residency stability and pooling

- Goose's desired-set computation stays distance/view-independent as §8.2: distance-based scoring
  with portal/subdivisible priority, LOD-level thresholds, additive/removal hysteresis and minimum
  dwell; no yaw/pitch culling and no slot-order dependence. Current caps remain safety bounds
  (L0 ≤256, L1 ≤64; dynamic caps as before).
- A resident cell/handle is replaced only when a desired candidate satisfies the add threshold and
  a displacement margin/dwell condition against the farthest non-candidate; replacement is a new
  preview handle/variant, not an in-place overwrite. Tier changes create a new immutable variant
  handle keyed by tier; tier upgrade/downgrade is published by bundle swap; old-tier asset stays
  until swap.
- Desired binding maps are recomputed from canonical keys/cell IDs in Goose; slot grids are
  removed. Snapshot generation/cell requests are paced nearest-first; no "bypass budget when VBO
  empty" or fixed slot-quota rule. Sparse/portal/accent cells are parity-tested under pooling so
  pooled variants never lose visible features/silhouettes.
- Preview visibility/position is always relative to its parent bundle's cell transform (and L1
  parent frame), never copied from a reused slot's last draw origin. The combined cell AABB drives
  pass/culling membership (§16.3).

### 16.7 Depth, transform and GL-state isolation

- Every mesh stores local band coordinates and belongs to a canonical handle with band/scale;
  C computes origins in double from integer frame offsets and passes float matrices per draw
  (§7.1). No world origin enters vertices or cache keys; no coordinate-only crossing can change
  geometry or float precision.
- Pass table and depth clears follow §7.3 exactly: far before near for each band group, depth
  mask true for clears, depth test/mask/func/cull/blend set explicitly per pass; sky depth off;
  dynamic near pass after far clear. The pass/coupling rule (§16.3) applies to base and previews;
  previews inside a parent cell use that parent's pass range, not an independent range. 16-bit
  quantization validation uses both native 24-bit and 1/256-emulated 16-bit captures (and native
  16-bit when available); depth emulation state is not reset by per-frame 3D restore.
- At 3D entry capture rawdraw's 2D state once per frame (scissor, color mask, depth test/mask/func/
  range, cull, blend, viewport, framebuffer, VAO binding) and restore exactly on exit, binding VAO
  0 / buffers 0 for ES2; renderer uses its own VAO per slab on ES3. Handshake assertions cover
  VAO 0, buffer bindings, depth/scissor/blend/cull/color mask and rawdraw program/texture state.
- ES2 fallback uses the same registry/bundle/snapshot/mesher/slab data path with the dual shader
  and client-attribute layout path; it must not be a separate slot architecture. A missing ES3 proc
  or shader failure demotes at runtime per §3 and is tested with `--gles 2`.

### 16.8 Error handling, stats and assertions to add

C must expose counters (debug-only, no gameplay effect): live handles/staged/committed snapshots;
obsolete/rejected pushes/commits/binds/destroys; worker queued/running/dropped; asset bytes;
upload bytes/time/alloc stalls; bundle desired/waiting/published/swapped; generation
required/ready/swapped/cancelled; retire waits; `bundle_invariant_violations`,
`hole_preview_pass_mismatches`, `hole_without_preview_draws`, `preview_without_hole_draws`,
`slot_scans` (must reach 0 in v2), `legacy_vbo_uploads` (must be 0 in v2), `snapshot_commits_on_cross`
(must be 0 for pure recentering), `transform_updates` and per-pass draw metrics. Debug asserts/tests
check every bundle invariant (§5.4), handle/revision validity, no overwrite of active slices, no
published asset retired, and complete required-cover sets. Scene/renderer teardown/context loss
fences/invalidates all handles/assets without reusing stale GL names.

### 16.9 Ordered refactor stages and gates (within the §11 phases)

Platform work E0/E1 (runtime EGL/ES3 dispatch, GLSL 3.00 parity, preview flags/state handshake)
proceeds as planned and does not change chunk/LOD ownership. Then:

1. **R0 – Harness/assertion expansion (no behavior change).** Add preview stats/assertions for
   bundle/holes/pass coupling, generation swaps, snapshot commits vs crossings, uploads/fallbacks
   and new scripts (§16.10); add unit-style synthetic C tests for registry/snapshot/commit/
   retirement. Baseline captures/logs remain current visuals. Gate: existing tests/corpus pass;
   counters report current known failures without affecting rendering; all scenarios reproducible
   at 640×360/1280×720 and both depth modes.
2. **R1 – v2 C core (Phase 2).** Implement registry/handles, 18³ staging/commit/batch4, pure
   padded mesher with parity comparator, slab-only assets with allocator/fence retire, worker queue,
   upload budget scheduler, bundle/generation state machines, pass coupling and assertion stats;
   keep legacy render path behind the existing switch for comparison until switch gate. Gate:
   mesher parity vs legacy reference on sampled volumes (all styles/faces/AO/pooling), allocator
   never overwrites live slices, synthetic budget/retire/atomic-bundle/generation tests pass, ES3
   and ES2 paths compile; no Goose changes yet.
3. **R2 – Goose single-owner scene switch (Phase 3).** Wire v2 FFI in `src/fbw_bridge.goose`/
   `src/fbw_mobile.goose`; implement canonical key/handle manager, deterministic padded snapshot
   builder (including previews from existing worldgen), transform-only recentering, content-change
   generation barrier, localized edit dirtying, desired preview bindings and atomic publish; remove
   active/parent/neighbor/inward legacy push paths from the active call graph. Gate: full scenario
   corpus including space/planet/tutorial/nested, crossings/transform fixture, border edits,
   shrink/grow, save/load, LOD toggle; G1–G10 pass; stats show no slot scans/cross-snapshot sends,
   no per-slot fallback, old bundle/generation always retained while pending; HUD handshake and
   depth matrix pass; Goose 1,720+ tests and save/worldgen fixtures unchanged.
4. **R3 – LOD/tier stability and cleanup (Phase 4).** Apply §16.6 dwell/tier variant/LRU rules,
   pool/parity tests, remove dense Goose/C slot arrays, grids, ready mirrors, legacy functions/
   symbols and `FBW_FORCE_LEGACY_MESH`; update debug stats ABI and docs. Gate: stress at caps,
   rapid tier toggles/turns/approaches show zero pops/holes/overlap, bounded uploads/memory and
   no forbidden symbols; full matrix green.
5. **R4 – Optimization/final verification (Phase 5).** Tune budgets/pass ranges from measured
   stats only; optional ES3 optimizations behind probes; complete APK/preview verification,
   measurements and docs; no release/tag rewrite without approval.

### 16.10 Required new/expanded scenario assertions

| Scenario | Setup | Required assertions |
| --- | --- | --- |
| Crossing transform fixture | Deterministic region where adjacent canonical keys keep same frame chain/content (or direct synthetic handle set); camera view held at same world-space pose across coordinate recentering | Survivor handles receive transform updates only: `snapshot_commits_on_cross=0`, `mesh_builds_on_cross=0`; no visual change in registration capture; no seams; near-ring handles live before/after. |
| Content-changing crossing | Crossing that changes frame seed/biome (e.g. tutorial→space cell as logged) | Recognized as new canonical content/generation: old complete scene remains until new complete scene publishes; `generation_swap_count` increments in one frame; no blank/partial capture; no slot-reuse stale geometry. |
| Border edit | Edit blocks at local 0 and 15 faces in active chunk with direct neighbors loaded; include rapid repeated edits | Only owning + face-adjacent padded snapshots commit; both bundles swap atomically; no seam/hole frame; edit near bound preview updates preview+parent hole mask coherently. |
| Preview replacement/tier toggles | Cell near threshold, rapid bind/unbind/tier/LOD sweep and cap boundary; camera turns/approach | Every frame `bundle_invariant_violations=0`, `hole_preview_pass_mismatches=0`, `hole_without_preview_draws=0`, `preview_without_hole_draws=0`; old bundle persists until replacement GPU-ready; no hole/pop/duplicate coarse+preview; view yaw does not change desired set counts. |
| Upload budget hold | Synthetic tiny upload/mesh budget plus multi-chunk transition; then normal budget | Old complete generation/bundle drawn during every pending frame; upload bytes/time bounded; no active slice overwrite; no `glBufferData` per asset; `alloc_stalls` behavior safe; no blank frame at swap. |
| Memory/retire stress | Rapid edits/replacements/evictions until slab cap; force evictions | Retire waits/fences respected; referenced slices never reused; memory ≤cap; no torn geometry; LRU only unreferenced assets; fallback absent (`legacy_vbo_uploads=0`). |
| Depth/pass/HUD matrix | Far/near passes with preview cells across all bands, resolutions, native 24-bit + 1/256-emulated 16-bit, ES3 + ES2 contexts; HUD-after-3D probe | Same pass eligibility for hole/preview; no missing far faces; depth captures stable (quantization-only differences); handshake checks all pass; shader compile clean; no ES3-only null calls. |
| Slot-removal audit | Static grep/readelf plus runtime stats after full corpus | No dense 342/256/64 slot ownership/skip grids/ready mirrors in active v2 code; no `fbw_gl_mark_chunks_dirty`/legacy neighbor/inward push calls from Goose v2; no per-slot VBO fallback; `slot_scans=0`; no `libGLESv3.so` dependency; minSdk 23 intact. |


