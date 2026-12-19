# Goose Architecture & Coding Guidelines (for the Roguelite work)

Written by the main agent from the bundled Goose v2026.6 references
(`~/.agents/skills/goose/references/`, upstream `~/goose/samples/`) and the
existing style in `src/fbw_core.goose` / `src/fbw_mobile.goose`.

## Non-negotiables for this repo

- **No new `extern fn`, no new C symbols, no exports outside
  `src/calc_main.goose`.** All roguelite logic stays pure Goose.
- **No new Goose modules** unless the preview staging script
  (`tools/fbw_preview/fbw_preview.sh`) and `tools/fbw_test/run_tests.sh` are
  updated in the same change. Default: put run/meta code in `fbw_core.goose`,
  save/UI code in `fbw_mobile.goose`.
- **No heap, no GC, no allocations.** State lives in the global root struct
  `fbw_state` (`st`), using fixed arrays / fixed-value structs only.
- **Do not change existing V3 save field order.** Append the new run/meta
  block behind a sentinel at the end; clamp every loaded value.
- Keep freeplay (non-run) behavior identical unless a bug fix is explicitly
  listed.
- Never edit generated `calc_main.c/h`. Never revert the user's uncommitted
  changes (`.gitignore`, `docs/development.md`, `tools/`).

## Modern Goose idioms that fit this code

### Types & values

- **Fixed-size first.** Structs containing only scalars/fixed arrays are
  fixed-size, copy on assignment, can be array elements, and are trivial to
  persist. Use them for `RunFloor`, save/offer records, table entries.
- **Only `T[>..]` / `T[>..<]` are resizable**, and only as locals/globals or
  the last field of a struct; never as array elements. Avoid creating new
  resizable state; fixed arrays in `fbw_state` are safer.
- **`T[k]` literals copy**; `var b = a` on a growable/variable array aliases
  it, use `copy(a)` if a copy is intended. Never return slices/references to
  locals.
- **Typed arithmetic is strict.** `u8 + i32` does not implicitly promote
  everywhere; use `as i32` deliberately, and reserve `as!` for places that
  are provably in range (prefer `clamp_i` / `%`). Unsigned wraps; signed
  overflow is checked in debug. Use `i64` for time accumulators.
- **Struct literals**: named fields with declared defaults, `..` fills
  remaining fields with type defaults. For new state, zero-initialize via the
  root struct default; don't hand-write giant literals.
- **Enums** (`enum Foo { A, B }` fixed mode) are fine for small internal
  state, but persisted IDs/constants should stay `i32` constants so save,
  UI, and existing match-on-int style stay simple and versionable.
- **`const` lookup tables**: top-level `let X = [...]` / functions returning
  `const u8[:]` (existing style) both work. Avoid big static arrays of
  strings if existing code uses switch-like helper functions — follow the
  local convention for minimal friction. Keep IDs and table lengths tied to
  a `const RELIC_COUNT`.

### Structure & decomposition

- Put pure, testable logic in `fbw_core.goose` as small free functions with
  obvious names and no UI/FFI dependencies:
  - state transitions (`run_start`, `run_end`, `run_enter...`)
  - pure computations (`run_seed_next`, `run_roll_relic`, `run_price`,
    `run_relic_*`, `run_meta_*`)
  - hook helpers called from existing functions (keep diffs at hook sites
    tiny: one guarded call per hook, e.g.
    `if st.run_active != 0 { ... }` or `run_mod_*` helpers that return their
    input unchanged when no run/relic applies).
- `fbw_mobile.goose` owns only persistence + drawing + touch routing. Do not
  put simulation rules there.
- **Naming prefixes** to avoid collisions with the large existing global
  namespace: `RUN_*`, `OBJ_*`, `RELIC_*`, `CURSE_*`, `EVO_*`, `META_*`,
  `SCREEN_RUN_*` constants; `run_*` functions/fields; `meta_*` fields;
  `relic_*` pure helpers. Check `grep -n "name" src/fbw_core.goose` before
  adding a new global function/constant.
- No methods/impl blocks: use free functions and UFCS (`thing.f()` calls
  `f(thing, ...)`). Overloading by parameter types works but avoid ambiguous
  overloads; new helpers should have distinct names.
- Defaults on trailing parameters are supported and useful for internal
  helpers (`fn f(a: i32, b: i32 = 0)`), but don't add defaults that create
  ambiguity with existing overloads.
- Recursion requires `recursive fn` on the cycle entry and explicit
  signatures; avoid recursion in run generation/director (iterative loops are
  simpler and deterministic).

### Control flow & safety

- `guard cond else { return ...; }` for early exits; `if`/`match` are
  expressions. `break`/`continue` only affect the innermost loop/block (no
  labeled loops).
- `%` is Euclidean; `/` truncates toward zero. Keep non-negative values where
  possible; use `clamp_i(v, lo, hi)` (already in `fbw_core.goose`).
- Use existing helpers before adding new ones: `fclamp`, `fmin`, `fmax`,
  `clamp_i`, `pack_rgb`, `set_status_msg`, `award_xp`, `add_gold`,
  `spawn_burst`, `is_enemy_kind`, `find_clear_air_pos`, `dst_set_block`.
- Error handling = return `bool`/status or clamp; never `assert` on
  user/save data (only true internal invariants). No panics in gameplay paths.
- Avoid huge stack locals inside frequently-called functions (e.g. 4 KB+ byte
  buffers); prefer `st` fields or small fixed buffers. `goose run`/Android
  stacks are finite.
- `defer` runs at scope exit; not needed for this code. No coroutines,
  threads, linear handles, relative references, or reflection needed here.

### UI text buffers

- Existing helpers use fixed byte buffers (`msg_buf: u8[128]`, name buffers
  40, `near_prompt: u8[64]`) filled via local formatting helpers. New strings
  must respect buffer sizes. Add a dedicated `run_ring_prompt: u8[96]` style
  field rather than overflowing `near_prompt`.
- Mobile drawing uses `fbw_box`, `fbw_text`, `fbw_text_w`, `draw_rect`,
  `draw_segment`; text is scale 2 (~16 px) / scale 3 (~24 px title) and does
  not wrap. Add pure-Goose shrink/truncate helpers where labels can be long.

### Persistence

- Use existing `fbw_save_push_i32` / `fbw_load_pop_i32` wrappers and the mobile
  `save_push_u64` / `load_pop_u64` helpers for 64-bit values. Every pushed
  value must be popped in the exact same order; every loaded integer gets
  clamped/validated. Append-only behind a nonzero sentinel magic.
- `fbw_load_game` starts with `init_new_game()`; any persistent meta/run
  fields must be restored after that (and `init_meta_defaults()` called once
  before load).
- Preview `--load` only applies on first `fbw_mobile_enter`; always pass
  `--save` when testing save writes.

## Review checklist for every change

1. `goose check src/calc_main.goose` clean (warnings unrelated are OK, no new
   errors; avoid introducing new warnings).
2. `tools/fbw_test/run_tests.sh` passes (pure simulation tests).
3. `tools/fbw_preview/fbw_preview.sh --build-only` links cleanly (catches any
   accidental extern/C mismatch).
4. New save fields: old V3 fixture still loads as freeplay; new save
   round-trips run/meta; all loaded values clamped; payload slot count guard
   still safe (cap 65536 and current marker/delta sizes).
5. New UI: rendered at 1280×720 and 640×360, visually inspected with the
   `read` tool, no clipped/overlapping text, rows inside panel bounds, taps
   match drawn rects (`x` and `y` checks).
6. Freeplay unaffected when `run_active == 0` (guard every hook).
7. No new `extern fn`, no `export fn` outside `calc_main.goose`, no new
   block/entity kinds, no new module without preview/test staging updates.
8. Determinism: same seed → same plan/offers/decoration; director never reads
   wall clock or `st.rng` directly for structure.
