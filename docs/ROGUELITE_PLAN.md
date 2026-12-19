# Fractal Block World — Roguelite Integration Plan ("Fractal Descent")

Status: **plan only** — no gameplay source files have been modified yet.
Research inputs (all in `docs/research/`):

| Report | Scope |
| --- | --- |
| `01-fbw-core-audit.md` | `fbw_core.goose` tick flow, combat, enemies, progression, death, world generation hooks |
| `02-fbw-ui-vision-audit.md` | `fbw_mobile.goose` UI/input + vision review of rendered 1280×720 and 640×360 screens |
| `03-fbw-progression-save-audit.md` | economy/upgrades, run lifecycle, `FBWS`/`FBW3` save format, compatibility |
| `04-roguelite-design-options.md` | Fractal Descent design: run loop, director, 26 relics, curses, evolutions, meta, pacing |

Fresh visual evidence lives in `fbw_preview_out/research_*.png`, `small_*.png`,
`research_sheet.png`, `small_sheet.png`, and `crops/`; scenarios in
`tools/fbw_preview/scenarios/research_{screens,small}.txt`.

---

## 0. Executive decision

Add an optional, seeded run mode — **Fractal Descent** — inside the existing
Fractal Block World simulation rather than bolting on a separate game:

- **A run is a forward-only descent through 12 nested 16³ chunks** (3 strata ×
  4 floors; MVP = 6 floors / 1 stratum). **SHRINK descends**, **GROW / red ring
  extracts** (confirm → bank Fractal Dust and end the run). Freeplay GROW
  behavior is untouched when no run is active.
- **Each floor** is an existing deterministic biome chunk, then decorated by a
  pure-Goose run director: one objective (PURGE / HIVE / VAULT / TRIAL / SHRINE
  / BOSS / CAMP), one risk/reward POI, and 2–3 exit rings. Bosses on floors 4,
  8, 12 (Guardian → Warden → The Singularity; TON 618 on Ascension 5+).
- **Build variety** comes from run-scoped relics/boons/curses + weapon
  evolutions/synergies applied through a single recomputed stat block, hooked
  into ~8 existing core chokepoints.
- **Meta-progression** is **Fractal Dust** (banked on death/extraction; full
  amount in Icarus, 25% in Normal) spent on unlocks (extra revive, relic pools,
  loadout, ascension, map scanner, etc.). Freeplay death/respawn stays as-is.
- **Everything in the core plan is pure Goose** in `fbw_core.goose` and
  `fbw_mobile.goose`: no new `extern fn`, no new C symbols, no new block IDs or
  entity kinds, no new Goose modules. Save data is appended to the existing
  `FBW3` payload behind a sentinel (see §2.3).
- Before adding run UI, fix the foundational UI defects observed in the renders
  (§4): run-together word spacing, 640×360 modal clipping, HUD/button overlap,
  modal bleed-through.

---

## 1. Hard constraints (link-safety + architecture)

These rules exist specifically to avoid unsatisfied-link failures and subtle
divergence between the APK and the headless preview.

1. **No new `extern fn` in the core plan.** All simulation, save stream, and 2D
   drawing needed by Fractal Descent already exists:
   - Save stream: `fbw_save_begin/push_i32/commit`, `fbw_load_begin/pop_i32/end`,
     `fbw_save_delete` (`src/fbw_bridge.goose:16-23`), already implemented in
     both `main.c` and `tools/fbw_preview/headless.c`.
   - Time: `fbw_now_ms()` (existing extern).
   - 2D UI: `fbw_box`, `fbw_text`, `fbw_text_w` (`fbw_bridge.goose:53-87`) built
     on `calc_bridge` staging, plus `set_color`/`draw_rect`/`draw_segment`.
   - 3D: reuse existing `fbw_gl_push_entity/shot/particle/beam/light` and
     `fbw_gl_render_3d`; direction/colour come from existing `kind` tables in
     `fbw_gl.c`.
2. **Never add `export fn` outside `src/calc_main.goose`.** The eight exported C
   entry points in `calc_main.goose` stay unchanged.
3. **No new block/entity IDs.** Reuse `BLK_TOME`, `BLK_MYSTERY_Q`,
   `BLK_LOCKED_DOOR`, `BLK_CRATE`, `BLK_GOLD_ORE`, `BLK_SPAWNER`,
   `BLK_UPGRADE_STATION`, `BLK_BLACK_MARKET`, `ENT_RING_GREEN/RED/BLUE/PINK/DANGER`,
   existing enemy/pickup kinds, `ENT_FRIEND_K`. Unknown entity kinds in
   `fbw_gl.c` render as a grey cube, and per-kind visuals are hard-coded.
   Remember the shared cap of 96 active entities / 72 shots / 72 particles.
4. **If a C symbol is ever unavoidable** (not planned):
   - Declare integer-only `extern fn` **only** in `src/fbw_bridge.goose`.
   - Implement in `main.c` (platform) or `fbw_gl.c` (+ `fbw_gl.h`) with
     `__attribute__((visibility("default")))` for the APK.
   - Add a matching implementation/stub in `tools/fbw_preview/headless.c` — the
     preview links `preview.c + fbw_gl.c + headless.c` and **no `main.c`**; a
     missing stub fails the preview link with an undefined reference.
   - If adding a Goose module under `src/`, also add it to the symlink loop and
     rebuild dependency list in `tools/fbw_preview/fbw_preview.sh:23-36` and the
     Makefile.
   - Verify with `goose check src/calc_main.goose`,
     `tools/fbw_preview/fbw_preview.sh --build-only`, and an APK build.
5. **Do not touch generated `calc_main.c/h`.** Source of truth is `src/*.goose`.
6. **Goose constraints:** use fixed arrays in `fbw_state` (no heap/resizable
   arrays except existing stack patterns), integer-friendly logic in C-boundary
   code, and mirror the pure-math helpers already in `fbw_core.goose:504-582`.
7. **Save rules:** keep the C `FBWS` container version 1 untouched; bump/change
   only the Goose payload with an explicit compatibility gate. Keep
   `main.c` and `headless.c` mock save behavior identical in format.
8. **Vision gate for UI changes:** every new/changed screen must be captured and
   visually inspected at both 1280×720 and 640×360 via `tools/fbw_preview`
   before it is considered done.

Existing working-tree changes (`.gitignore`, `docs/development.md`, `tools/`)
are user work and must not be reverted.

---

## 2. Phase 0 — Prerequisites, bug fixes, save hardening

Do these first; they are small, independent, low-risk, and several are blockers
for adding run state/UI safely.

### 2.1 Save hardening (`src/fbw_mobile.goose`, `src/fbw_core.goose`)

- **Silent payload truncation:** the C stream caps at `FBW_SAVE_CAP = 65536` i32
  slots and `fbw_save_push_i32` silently drops extra values, while the checksum
  still validates (`main.c:179-202`, `headless.c:237-254`). Worst-case payload
  (depth 3000 stacks + 16384 marker frames + 2048 deltas) is ~144k slots.
  - Add a Goose-side slot counter/helper or preflight size calculation in
    `fbw_save_game`; if the payload would exceed the cap, drop/compact optional
    data deterministically (e.g. trim marker frames, drop oldest cleared slots)
    before writing, and mark the save state truthfully.
  - Cap `marker_frames_len` growth in `push_marker_frame` or persist a compacted
    stack.
- **V3 compatibility gate:** append the new run/meta block behind a sentinel
  (see §2.3), never reorder existing fields.
- **Missing `autosave_dirty = 1`:** Icarus permadeath branch
  (`fbw_core.goose:3991-4009`), first tome read (`5978-5989`), arcade rewards
  (`6293-6307`, expiry in `fbw_mobile.goose:1843-1851`), K-rescue
  (`5934-5945`, `6534-6548`). Process kills otherwise lose those rewards.
- **Reset Save leaks:** `fbw_reset_save` (`fbw_mobile.goose:837-859`) currently
  leaves `icarus_mode`, mutators, `show_chunk_grid`, and `arcade_best`. Decide
  explicitly: for a true reset, clear them plus all meta (see §3.3).
- **Corrupt/newer save overwrite:** boot path `fbw_mobile.goose:878-881`
  overwrites an unreadable save immediately. With the sentinel approach old
  builds keep reading the V3 prefix, but still consider deferring the eager
  overwrite until the first real save.

### 2.2 Existing mechanics bugs to fix while touching these files

- **K-rescue trophy collision:** `award_trophy(64, ...)` at
  `fbw_core.goose:5942, 6544` resolves to tid 6, colliding with Arcade Master
  (`6304`). Assign a distinct trophy id/bit (e.g. tid 8) and fix the HUD count.
- **`shield_regen` clobbered:** `BLK_UPG_REGEN` increments `shield_regen`
  (`4090-4093`) but `step_simulation:6387-6395` reuses that field as the
  overheal-decay accumulator. Add a separate accumulator field.
- **Victory text overpromise:** rescue modal text promises Quasar Drive but
  rescue does not grant it (`fbw_core.goose:5934-5945`, `fbw_mobile.goose:2511-2518`);
  either grant it or correct the text.
- **TON 618 vs victory gating:** TON 618 death sets `quasar_drive` but not
  `singularity_defeated` (`4730-4736`); document/align with the run boss plan.
- **Duplicate victory paths:** factor K rescue into one helper in `fbw_core.goose`
  and call from both `use_nearest` and `step_simulation`; add the run hook there.
- **Minor:** dead `unlock_all_weapons()` (`3818`); `SFX_CLICK = 0` is dropped by
  `main.c:666-669` (`kind <= 0` early-out) so click-only UI actions are silent
  (fix the check in `main.c` if desired); pause slider drag band mismatch
  (`fbw_mobile.goose:3409` vs drawn `2696-2715`); Black Market 4th-row dead zone
  (`2805-2812`→action 4); Sell overlap/dead strips; row hit-tests ignore x.

### 2.3 Visual prerequisites (from vision review — must fix before new screens)

Observed in the preview renders (see `docs/research/02-fbw-ui-vision-audit.md`
§1 and `fbw_preview_out/small_sheet.png`):

1. **Word spacing is broken everywhere:** the space glyph advance is 2 px at
   scale 2, so every label reads run-together (`HP100/100SHD25ARM0G40K0T1`,
   `[1]20Cannonammo(100g)`). Fix the space advance in the shared font/text
   advance path (`font8x8.h` / `draw_char_bmp`/width logic in **both**
   `main.c` and `tools/fbw_preview/headless.c` so preview matches), or widen
   spaces in the pure-Goose `fbw_text`/`fbw_text_w` helpers. This is a
   correctness fix, not a new symbol.
2. **Modal min height 382 > 360** at `fbw_mobile.goose:2403-2406` (also
   duplicated at `2750-2753`, `3402-3405`), causing `my=-11` and hidden rows at
   640×360. Use a shared helper with lower minimum (e.g.
   `mh=clamp(h*84/100,280,580)`) and per-screen adaptive row heights. Currently
   Buy rows 8–11 and Upgrade rows 8–10 are unreachable at 640×360.
3. **HUD line 2 collides with quick buttons** at ≤960 px (at 640 it ends x=543
   while buttons start x=269). Make line 2 responsive (shorten/abbreviate or
   hide secondary fields) and stack quick buttons safely.
4. **Weapon strip labels overprint at 640×360** (`slot_w=54` vs ~84 px labels).
   Use short tags or hide slots at narrow widths.
5. **Pause slider labels/tracks overlap at 640×360**; LOD drag only works on top
   8 px. Align draw/hit/drag rects and make both sliders draggable.
6. **Translucent modals (`0xF2`) ghost world/banners through text**, and toast
   fragments leak around panels. Use opaque `0x0B1220FF` panels for new modals
   and ideally for existing ones; clip/clear banners while modal is open.
7. **Upgrade title overflows panel** at 1280 (`research_upgrade.png`) and clips
   at 640; **F2 row 1 overflows its cell**; **F5 line 3 nearly touches border**;
   no wrap/shrink-to-fit helper exists. Add a pure-Goose
   `fit_text/fit_scale` helper using `fbw_text_w` and truncate/wrap fixed
   strings.
8. **`SCREEN_TITLE` (0) is dead code** — renders the pause modal with dead
   buttons (`research_title.png` identical to `tour_pause.png`). Reuse screen 0
   for a real title/run-entry screen or remove it from menu assumptions.
9. No keyboard input in FBW and no `a11y_announce` in FBW currently. Roguelite
   modal actions should announce results via existing `a11y_announce` from
   `calc_bridge`; Back behavior is handled in `calc_main.goose:550-564`.

### 2.4 Phase 0 exit criteria

- `goose check src/calc_main.goose` exits 0; `goose format --check src/calc_*.goose`
  passes.
- `tools/fbw_preview/fbw_preview.sh --build-only` succeeds.
- Save round-trip (including old V3 fixture) works; oversized-payload path is
  capped safely.
- Re-run `research_screens.txt` and `research_small.txt`; visually confirm word
  spacing and 640×360 modal readability, no clipped/hidden rows in Buy/Upgrade.

---

## 3. Phase 1 — Explicit run/meta model and save block

### 3.1 State additions (`struct fbw_state`, `src/fbw_core.goose`)

Use fixed arrays/masks; no dynamic allocation. Group clearly as run state vs
meta state vs transient director state (names indicative; final naming follows
existing style):

**Run state (reset per run):**
`run_active`, `run_id`, `run_seed: u64`, `run_rng: u64`, `run_status`
(0 none / 1 active / 2 victory / 3 dead), `run_floor`, `run_world_depth`,
`run_ms: i64`, `run_kills`, `run_gold_earned`, `run_objective_kind`,
`run_objective_done`, `run_objective_timer_ms`, `run_target`,
`run_pending_steps/option/ring`, `run_pending_choice`,
`run_relics: i32[32]`, `run_relic_mask: u32`, `run_evo_mask: u32`,
`run_curse_mask: u32`, `run_boon_mask/val`, `run_offer_relic[3]`,
`run_offer_rarity[3]`, `run_offer_curse`, `run_plan: RunFloor[12]`
(`{biome, objective, flags, opt_biome[3], opt_kind[3]}`), derived stat block
(`run_dmg_pct`, `run_rate_pct`, `run_speed_pct`, `run_gold_pct`, `run_dust_pct`,
`run_luck`, `run_def_pct`, `run_hp_bonus`, `run_armor_bonus`,
`run_lifesteal_pct`, `run_crit_pct`, `run_freeze_pct`, `run_aoe_pct`,
`run_price_pct`, `run_xp_pct`, `run_ammo_regen_pct`, `run_revive`).

**Meta state (survives `init_new_game`; cleared only by reset-save):**
`meta_dust`, `meta_runs`, `meta_wins`, `meta_deaths`, `meta_best_floor`,
`meta_best_time_ms`, `meta_best_level`, `meta_total_gold`, `meta_ascension`,
`meta_unlock_mask`, `meta_relic_mask`, `meta_tome_mask`, `meta_bestiary_mask: u64`,
`meta_lb` top-5 entries if/when leaderboard is added. Existing `arcade_best`,
trophy/tome bits can be migrated/mirrored into meta so HUD/old behavior remains
coherent.

**Initialization split:**
- `init_new_game()` becomes run-state reset; it must not wipe meta. Add
  `init_meta_defaults()` called once on first `fbw_mobile_enter()`
  (`g_mob.initialized == 0`, `fbw_mobile.goose:864`) before load.
- Add `begin_new_run(seed: u64)` = `init_meta_defaults` untouched →
  `init_new_game()` → set run fields/seed/RNG/plan → save. Replace
  `init_new_game()` call sites for new runs: fresh boot (`878`), Victory "Start
  New Run" (`2902`), pause "Restart Run" (`3025`), mode toggle (`2917` — consider
  not resetting a live run on mode toggle, or relabel clearly), load fallback
  paths (`596`, `694`, `705`, `719`), `fbw_reset_save` (`848`), Icarus
  permadeath (`3991`).
- `fbw_reset_save()` resets meta defaults and Icarus/mutators/grid/arcade_best
  explicitly.

### 3.2 Deterministic seeding

- **World:** today the tutorial/root frame seed is hard-coded (`0x5841525f54555430`,
  `fbw_core.goose:3874`) and child seeds derive via `hash_block_seed` /
  `splitmix64` (`587-599`, `1415-1420`). Derive the run's floor-0 frame seed from
  `run_seed` (e.g. `hash_block_seed(run_seed, 8, 7, 8, 0)`), keep the constant
  fallback only when `run_seed == 0` (old saves/freeplay).
- **Gameplay RNG:** `st.rng` is wall-clock seeded once in `fbw_mobile_enter:866`
  and persisted. Add a separate `run_rng` seeded from `run_seed` for director,
  relic offers, and loot rolls; do not depend on `st.rng` for run structure
  (and don't use wall-clock in run decisions). Keep `st.rng` for existing
  freeplay/combat so freeplay is unchanged.
- Run seed source: `splitmix64(fbw_now_ms() ^ st.rng ^ (st.play_ms as u64))`
  (existing extern; no C change); display 8 hex digits; preview `--time-ms`
  makes seeds reproducible.
- Depth mapping: **`run_floor` is authoritative** for objectives/scaling/map;
  `st.depth` changes physically on shrink. Never scale enemies by raw
  `st.depth` in a run (range −128..3000 would explode scaling). Deep-dive rings
  advance `run_floor` by 2 (clamp to end, set overdrive flag).

### 3.3 Save format — append sentinel behind existing V3 payload

Reconciling audits 03 and 04: **keep `FBW_PAYLOAD_MAGIC_V3` and `FBW_SAVE_VER=1`**,
append one sentinel-tagged run/meta block after the current V3 section, because
old builds load the V3 prefix and ignore trailing slots (whereas a hard V4 magic
would make old builds reject and overwrite the save on boot).

- In `fbw_save_game` (`fbw_mobile.goose:379-581`), after the current V3
  expansion block (ends `~573`) and before `fbw_save_commit()`:
  - push `FW_RUN_BLOCK_MAGIC` (e.g. `0x52554E21` = `'RUN!'`),
  - push `FW_RUN_BLOCK_VER = 1`,
  - push fixed-order run + meta + plan + relic/boon/offer/summary fields
    (~200–300 i32; keep well below the 65,536-slot cap with §2.1 guard).
- In `fbw_load_game` (`583-829`), after reading the V3 expansion (`~821`) and
  before `fbw_load_end()`:
  - pop one i32; if it equals `FW_RUN_BLOCK_MAGIC`, pop version and all run/meta
    fields with range clamps (status 0..3, floor 0..12, masks, counts, ids into
    plan/offer/relic tables), then validate/recompute derived stats;
  - if absent/mismatch (old V2/V3 save, or past-end pop returns 0 in both hosts),
    leave meta at defaults and `run_active = 0` → freeplay behaves exactly as
    before.
- Loader still starts from `init_new_game()` after magic check; restore meta
  and run fields afterwards. Persist a `run_summary_pending` flag so entering
  FBW reopens `SCREEN_RUN_SUMMARY` (screen itself is transient).
- Older builds can load a new save (losing Descent state on their next save) —
  document this one-way behavior; no silent corruption.
- Do not bump C header `FBW_SAVE_VER`; if ever needed, update `main.c` and
  `headless.c` together.
- Tests: old V3 fixture loads with `run_active=0`; new save round-trips run
  fields/relics/meta; corrupted sentinel falls back to defaults without
  touching the world prefix; `--save` without path is no-op in preview (always
  pass `--save` to test persistence).

---

## 4. Phase 2 — Run loop, director, objectives, endings

### 4.1 Start/hooks

- Entry points: a **Descent Gate** at the Tutorial hub (reuse
  `BLK_BLACK_CUBE`/existing block and `use_nearest` interaction) and/or a
  "START DESCENT" action in the pause/title flow. `run_start(seed)`:
  `begin_new_run(seed)` → set freeplay overrides off for the run
  (`genesis_mode=0`, `shrink_any=0`, run mutators off) → `run_generate_plan`
  → generate floor 1 via
  `resolve_child_frame_seed(parent_frame.seed, 0, 8, 2, 9, BLK_BLACK_CUBE)` /
  `resolve_child_frame_biome(..., forced_biome=plan[1].biome)` → `set_frame(1,
  ScaleFrame{...})` → `load_current_chunk()` → player at `(8.5, 3.2, 5.2)`.
  No tutorial flight replay; deterministic from seed.

### 4.2 Floor director (`run_on_chunk_loaded`)

Call at the end of `load_current_chunk_impl` (`fbw_core.goose:3221-3250`, after
existing population dispatch), only when `run_active`. Use existing
`cur_seed()`, `dst_set_block`/`set_block`+`record_block_delta`,
`find_clear_air_pos` (`2931`) for safe positions, and `spawn_entity_ex` with
`slot_id` so `cleared_masks` persists across chunk reloads:

| `slot_id` | Purpose |
| --- | --- |
| 1..6 | objective enemies / key / altar / POI (persistent) |
| 10 | boss (matches existing boss pattern) |
| 20..22 | exit rings (options 0..2) |
| 23..28 | floor POIs / caches |

- **Objectives:** PURGE (kill 3–6 marked enemies), HIVE (break 2–4 spawners),
  VAULT (locked door + key + crate/ore cache; hook `use_nearest` door branch),
  TRIAL (45 s wave timer), SHRINE (altar opens relic offer; reuse `BLK_TOME`),
  BOSS (scaled boss at `(8, 7, 11.5)`), CAMP (safe heal once + shop).
  Objective completion unlocks exit rings and supports `run_objective_done`.
- **Risk/reward POI:** one `BLK_MYSTERY_Q` / `BLK_BLACK_MARKET` /
  `BLK_UPGRADE_STATION` chosen by `run_rng`.
- **Exits:** 2–3 rings via `spawn_entity_ex(kind, x,y,z, 1, opt_biome,
  BLK_BLACK_CUBE, 20+option)`; Green = next floor, Blue = side branch/camp,
  Pink = deep dive (+2 floors, rarer rewards), Danger = overload (+2, forced
  curse), Red/GROW = extract confirm. Before objective completion rings show
  "Exit sealed — finish objective"; safety ring after 90 s to avoid softlocks.
- **Forward-only:** in a run, intercept `grow_out_axis` / red rings → extract
  confirmation instead of returning to the parent chunk. Deep dives only move
  forward. Freeplay behavior unchanged.
- **Enemy rebalance:** normalize normal enemy HP to `26 + 9*run_floor` (+
  ascension/overdrive multipliers) and boss HP to floor table; normalize enemy
  shot/melee damage in `spawn_shot`/`step_simulation` (currently scales with
  `st.depth`; see `fbw_core.goose:6469, 6703, 6709`). Keep `level` capped at 20
  in runs; convert excess XP to gold.
- **Reload safety:** deterministic decoration, `slot_id` + cleared masks, guard
  post-clear wave respawns when `run_objective_done`.

### 4.3 Death, extraction, victory

- **Normal Descent death:** end run (do not freeplay-respawn); bank 25% run gold
  + 2 dust/floor + win bonus; increment `meta_deaths`; update best floor/level;
  save; show `SCREEN_RUN_SUMMARY` with cause, floor/stratum, kills, time, gold,
  relics, seed, dust breakdown. `RETRY SEED` (normal only), `NEW DESCENT`,
  `EXIT TO CALC`.
- **Icarus Descent death:** no resume, bank 100% run gold + 2/floor (×1.5 with
  mastery), `run_active=0`, set dirty and save immediately.
- **Extract (GROW/red ring confirm):** bank dust, set `run_status=2`, show
  summary (`SURFACED`), optionally record win.
- **Victory:** floor-12 boss (The Singularity; TON 618 at A5+) then extract;
  set `meta_wins`, unlock ascension 1, dust ×2. Summary title `DESCENT COMPLETE`.
- **Freeplay death** remains the existing `respawn_at_tutorial_preserving_progress`
  path (gold penalty, tutorial respawn) — branch early when `run_active == 0`.
- Add explicit `autosave_dirty=1` on all endings.

---

## 5. Phase 3 — Build variety (relic engine)

### 5.1 Relic/boon/curse model

- Relics stored as `run_relics[32]` counts + `run_relic_mask`; stack caps
  common 3 / rare 2 / legendary 1; `run_recompute_stats()` derives the stat
  block whenever relics/floor/curses/evolutions change.
- Boons are floor-scoped; curses run-scoped (`run_curse_mask`) raising
  risk/reward (`run_luck`, `run_dust_pct`).
- Rarity weights Common 60 / Rare 30 / Legendary 9 / Corrupted 1; `run_luck`
  shifts weights; bosses guarantee Rare+.
- Pure data tables (fixed arrays of ids/effects) in `fbw_core.goose`.

### 5.2 Hook chokepoints (all existing functions; no new FFI)

| Hook | Effect |
| --- | --- |
| `damage_entity` (4678) | outgoing damage/crit, lifesteal, freeze bonuses, boss bonus, kill-triggered effects |
| `damage_player` (4541) | incoming damage reduction/revive, on-hit triggers |
| `fire_weapon` (4859) | rate/damage/velocity multipliers, ammo modifiers, evolutions |
| `spawn_shot` / shot update (~6728) | enemy shot damage normalization/player shot modifiers |
| `shot_explode` (4752) / `explosion_at` (4779) | AoE radius/damage modifiers, self-damage prevention |
| `award_xp` (1310) / `add_gold` (1300) | XP cap, gold multipliers, dust earnings |
| `step_simulation` (6313) | timers, regen modifiers, poison/freeze effects, revive/overheal accumulator |
| `load_current_chunk_impl` (3221) | floor decoration, per-floor bonuses, exit rings |
| `use_nearest` (5923) | ring/altar/shop/door interactions |
| `damage_block_at` / `break_block_at` | drop modifiers, spawner/key interactions |
| `handle_buy_action` / `sell` / `black_market` / `upgrade` | price scaling, new run-shop rows |
| `drop_marker` (5778) | marker cost modifiers |

### 5.3 Content milestones

- **MVP relics (8):** Shrinker's Dividend, Grower's Rebate, Recursion Engine,
  Depth Charge, Cryo Fractal, Dark Matter Battery, Marker Beacon, Event Horizon.
- **v1 (26 total):** add #9–#26 from `04-roguelite-design-options.md` §3.2
  (Chunk Cartographer, Spawner Parasite, Keysmith, Tomeworm, Arcade Token, Glass
  Cannon, Iron Hide, Vampiric Nanites, Overclock, Scavenger, Fractal Echo,
  Singularity Shard, Cold Equations, Poison Garden, Railgun Recursion, Nuke
  Eater, Gravity Well, Icarus Feather).
- **Curses (6):** Exposed Core, Ammo Drought, Hollow World, Greed Spiral,
  Fractal Static, Boss Enrage.
- **Weapon evolutions (8, run flags only):** Plasma Storm, Prism Array,
  Singularity Lance, Hive Cannon, Clean Nuke, Quasar Heart, Siege Cannon,
  Recursive Rocket — gated by `wep_dmg_lvl`/`wep_cap_lvl` + held relic.
- **Synergies (5):** Collapse, Absolute Zero, Echo Storm, Bloom, Triangulation.
- **Shops:** reuse station blocks; add run price scaling and pagination to fit
  640×360. Relic Altar (`BLK_TOME` + new screen) offers 3 relics, "take curse for
  legendary", "skip (+25 gold)". Run shop page 1 (Heal/Ammo/Relic/Reroll) and
  page 2 (existing upgrades) to avoid overflow.

---

## 6. Phase 4 — UI/UX for runs (vision-verified layout)

Reserve screen ids 16–20 after `SCREEN_ARCADE = 15` (`fbw_core.goose:40`):
`SCREEN_RUN_SUMMARY 16`, `SCREEN_RELIC 17`, `SCREEN_RUN_MAP 18`,
`SCREEN_META 19`, `SCREEN_RUN_CONFIRM 20`.

- Add draw branches **before** the final pause `else` at
  `fbw_mobile.goose:2679`; add tap branches before PAUSE at `2904`; either add
  new screens to the generic close-band exclusion (`2764-2768`) or keep primary
  buttons above `my+mh-60`.
- Visual style: keep the existing flat 1-px-border boxes, existing palette
  (`0x0B1220F2`/`0x0B1220FF` panel, `0x38BDF8FF` cyan, `0xFACC15FF` gold,
  `0x4ADE80FF` green, `0xE879F9FF` magenta, `0xF87171FF` red, slate rows) and
  scale-2 text; titles scale 2/3 with shrink-to-fit. No new fonts/images.
- **Modal fit:** lower modal min height (`mh=clamp(h*84/100,280,580)` or
  per-screen); center rows with `draw_modal_row_h`; ensure ≥44 px touch rows and
  validate at 640×360.
- **Run HUD (avoid the collision found in vision audit):**
  - Do **not** naively add an 18 px ribbon under the top bar — at 640×360 it
    collides with `ROL-/ROL+/UP` pads and the tutorial toast.
  - Preferred: grow top bar height to `clamp(h/8,64,96)` and add a third row of
    relic/floor chips (e.g. y 54..70) — controls derive from `top_h` so they
    shift automatically. Alternative at wide widths: chip row above the weapon
    strip left of the mode pill (1280: ~x 290..490, y 616..636); at 640 show
    compact count only.
  - Floor indicator: top-centre when `w >= 960`; otherwise prefix HUD line 2
    (`F3/12`). Use opaque backing when over the bright 3D scene.
- **Boss bar:** dedicated strip `y top_h+8..top_h+44`,
  `width=min(w*55/100,560)`, advance `banner_y` by 40 while shown; skip or move
  above weapon pill at narrow widths; show phase/state with text + border color,
  not hue alone.
- **Ring prompts:** dedicated `run_ring_prompt` buffer (avoid the 64-byte
  `near_prompt` overflow): `GREEN: DESCEND → <biome>`, `PINK: DEEP DIVE (+2)`,
  `DANGER: OVERLOAD (+curse)`, `RED: SURFACE & BANK`.
- **Screens:**
  - `SCREEN_RUN_SUMMARY`: title, stats rows, dust breakdown, 3 actions; saved
    fields survive suspend; reopen on enter if pending.
  - `SCREEN_RELIC`: 3 large offer rows (name, rarity, effect), curse option,
    skip/reroll; tap outside ignored.
  - `SCREEN_RUN_MAP`: 12-row fractal ladder with stratum bands, current/boss
    markers, legend; adaptive row height for 360 p.
  - `SCREEN_META`: dust, unlock rows/page, page toggle, codex tab.
  - `SCREEN_RUN_CONFIRM`: "Extract and bank?" / "Abandon run?" Yes/Cancel.
- **Pause menu:** don't add rows (existing modal already reaches y≈452 of 618 at
  1280 and overflows 360 p). Relabel `EDIT CONTROLS` → `DESCENT MAP` and
  `RESTART RUN` → `ABANDON RUN` (two-tap via `confirm_reset`) while a run is
  active; update matching hit tests in the same order. Mode toggle should not
  silently erase a live run (confirm).
- **Accessibility:** `a11y_announce` on floor entry, offers, extract/death, dust;
  Back never abandons (returns to pause/play); rarity conveyed by text as well
  as color; respect sound/haptic settings (no FBW haptic calls exist yet — don't
  invent new externs).

---

## 7. Phase 5 — Meta-progression & Ascension

- Dust formula: Normal = 25% banked gold + 2 × floor reached + win bonus;
  Icarus = 100% gold + 2 × floor (×1.5 with Icarus Mastery); apply relic/curse
  dust multipliers and Deep Pockets +25%.
- Unlock tracks (10, `meta_unlock_mask`): Second Wind (revive), Weapon Crate
  (start Cannon), Relic Pool I/II, Loadout Choice, Deep Pockets, Ascension,
  Codex Scanner, Pathfinder, Icarus Mastery.
- Ascension 1–10 modifiers fold into the same `run_*` stat block (HP, prices,
  no health drops, boss patterns, final boss variant, curses, ammo scarcity,
  elite floors, 16 floors, Icarus restrictions); first win unlocks A1.
- Local top-5 leaderboard per mode/ascension (`meta_lb`), codex/bestiary
  tracking via `meta_relic_mask`/`meta_bestiary_mask`.
- Update `SCREEN_META`, summary, and map to read meta fields.

---

## 8. Balance targets (MVP/v1)

- 12-floor run: 20–24 min (MVP 6 floors: 10–12 min), 90–120 s per floor,
  +45–60 s boss floors, 15 s camp; suspend/resume while alive.
- Enemy HP `26 + 9*floor` (bosses 420 / 700 / 1100 at floors 4/8/12); enemy
  damage `6 + floor`; level cap 20 in runs; clear gold 30/40/45/55/60/70/80/120;
  shop multiplier `1 + 0.15*(floor-1)`; expected ~700–1000 gold/run; floor
  clear +10% max HP; 1/4 health drop; ammo refill 25% on floor clear; CAMP heal
  once; relic cadence SHRINE / bosses / POI / CAMP shop.
- Keep DPS growth ~×2.5–3.5 across floors 1→12 with stack caps + level cap.
- Mobile ergonomics: no new combat buttons; no timed choices (sim pauses in
  modals); ≥44 px targets; GROW is the only new meaning during a run (extract
  confirm).

---

## 9. Delivery slices & validation

### Slice order

| Slice | Contents | Primary files | Validation |
| --- | --- | --- | --- |
| **P0 Prep** | Space glyph/advance, modal min-height + responsive HUD/weapon strip/sliders, opacity, text-fit helper, save overflow guard, bug fixes (§2) | `fbw_mobile.goose`, `fbw_core.goose`, `font8x8.h` & `main.c`+`headless.c` space advance only if chosen | preview screenshots 1280/640; save round-trip; `goose check` |
| **P1 Run core** | run/meta fields, `begin_new_run`/`init_meta_defaults`, deterministic seed/RNG, sentinel save block, migration defaults | `fbw_core.goose`, `fbw_mobile.goose` | old V3 save loads freeplay; new save round-trips; `state` shows seed/floor |
| **P2 Director** | objectives, POI, exit rings, forward-only extract, death/extract/win, summary screen, enemy rebalance | `fbw_core.goose`, `fbw_mobile.goose` | scripted 6-floor run; freeplay regression; summary visuals at 2 sizes |
| **P3 Relics/MVP** | stat engine + 8 relics, relic offer modal, dust, 3 unlocks, meta screen | `fbw_core.goose`, `fbw_mobile.goose` | per-relic stat assertions; buy/save/reload bit; screenshots |
| **P4 UI polish** | run HUD chips/floor/boss bar/prompts/map, pause relabel, a11y, 640×360 audit | `fbw_mobile.goose` | contact sheets both sizes; tap target checks |
| **P5 v1** | 12 floors/3 strata/3 bosses, 26 relics, 6 curses, 8 evolutions, 5 synergies, scaled/paginated shops, ascension 0–3, codex, leaderboard | `fbw_core.goose`, `fbw_mobile.goose` | scripted simulations; event assertions |
| **P6 QA** | balance tuning, regressions (calculator/Sudoku/freeplay), suspend/reset, APK build | all | full checklist below |

### Validation commands (Termux)

```bash
goose check src/calc_main.goose
goose format --check src/calc_*.goose
tools/fbw_preview/fbw_preview.sh --build-only
tools/fbw_preview/fbw_preview.sh --script tools/fbw_preview/scenarios/tour.txt
tools/fbw_preview/fbw_preview.sh --script tools/fbw_preview/scenarios/research_screens.txt
tools/fbw_preview/fbw_preview.sh --width 640 --height 360 --script tools/fbw_preview/scenarios/research_small.txt
# new run scenarios go under tools/fbw_preview/scenarios/ (or /tmp) — always pass --save to test persistence
tools/fbw_preview/fbw_preview.sh --save /tmp/fbw_test.bin --script /tmp/run_test.scn
tools/fbw_preview/fbw_preview.sh --load /tmp/fbw_test.bin --frames 4 --time-ms 0 --quiet
python3 tools/fbw_preview/contact_sheet.py fbw_preview_out/run_sheet.png \
  fbw_preview_out/run_hud.png fbw_preview_out/run_relic.png fbw_preview_out/run_map.png fbw_preview_out/run_summary.png
```

Note: preview `--load` is consumed on first `fbw_mobile_enter()`; without
`--save`, save commits are discarded; new preview flags use numeric slots in
`preview_set_flag` (no C change needed).

### Acceptance tests

1. Same seed + same ring choices reproduces biomes/objectives/offers; another
   seed diverges.
2. Scripted 6-floor run clears floor-6 boss and extracts; summary shows
   floor/time/kills/dust; `NEW DESCENT` resets run state and keeps meta.
3. Normal death banks 25% gold + 2/floor; Icarus banks 100% + 2/floor and cannot
   resume; freeplay death still pays −30 g and respawns in Tutorial.
4. In runs, GROW and red rings never call `grow_out_axis` to return to parent —
   only confirmed extract ends the run.
5. Current V3 save loads with `run_active=0` and intact freeplay; new save
   round-trips run fields, relics, meta, timer.
6. No new `extern fn`, C symbol, block id, or entity kind; APK and preview link
   with identical existing symbol sets.
7. At 640×360 no row/text clips in relic/map/summary/meta/pause; tap targets
   ≥44 px or confirmed; at 1280×720 upgrade-style title overflow is gone.
8. 20-minute headless run: ≤96 active entities, stable frame loop, no crash;
   new strings fit `msg_buf` 128 / `run_ring_prompt` / `target_name` 40; relic
   names ≤24 chars.
9. `goose check`, preview build, and APK build succeed; calculator/Sudoku
   untouched.

---

## 10. Risk register

| Risk | Mitigation |
| --- | --- |
| Unsatisfied link from new extern/C symbol | Zero new symbols in core plan; if ever needed, dual implement (`main.c`/`fbw_gl.c` + `headless.c`), verify both builds |
| Save corruption / truncation | Preflight slot count guard, sentinel-append, clamp every loaded field, old-save fallback, fixture round-trip test |
| Save/run state split-brain | Single `begin_new_run`/`init_meta_defaults`/reset-save path; meta fields never touched by `init_new_game` |
| Fractal depth vs floor scaling | `run_floor` authoritative; normalize enemy HP/damage; never scale by raw `st.depth` |
| Backtracking/exploit | Forward-only runs; intercept grow in run mode; deep dives forward only |
| Chunk reloads re-spawn POIs | Deterministic decoration + `slot_id` + cleared masks; wave respawn guard |
| Softlock | `find_clear_air_pos`, objective-complete exit unlock, 90 s safety ring, pause Abandon Run |
| 640×360 UI breakage | Fix Phase 0 prerequisites, shared modal geometry, shrink/wrap helper, screenshot gate at both resolutions |
| 96-entity cap with extra props | Keep decoration slot-light; reuse rings/pickups; cap objective enemies; avoid separate beacon entities |
| Snowballing progression | Level cap 20 in runs, relic stack caps, normalized scaling, per-run reset |
| Performance | O(1) decoration per floor; no per-frame entity scans; HUD adds flat rects/text only |

---

## 11. Artifacts produced by this research round

- `docs/research/01-fbw-core-audit.md`
- `docs/research/02-fbw-ui-vision-audit.md`
- `docs/research/03-fbw-progression-save-audit.md`
- `docs/research/04-roguelite-design-options.md`
- `docs/ROGUELITE_PLAN.md` (this plan)
- Preview scenarios: `tools/fbw_preview/scenarios/research_screens.txt`,
  `tools/fbw_preview/scenarios/research_small.txt`
- Rendered captures: `fbw_preview_out/research_*.png`, `small_*.png`,
  `research_sheet.png`, `small_sheet.png`, `crops/*.png`

No files under `src/`, `main.c`, `fbw_gl.c`, or `Makefile` were modified.
