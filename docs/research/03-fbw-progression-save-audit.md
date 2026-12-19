# FBW Progression, Economy, Persistence & Save Compatibility Audit

Scope: `src/fbw_core.goose`, `src/fbw_mobile.goose`, `src/fbw_bridge.goose`, `src/calc_main.goose`, `main.c`, and the preview host `tools/fbw_preview/{headless.c,preview.goose,fbw_preview.sh}`. Line numbers are from commit `a8be5c5` working tree (uncommitted user work in `.gitignore`, `docs/development.md`, `tools/` was not modified). No source files were changed for this audit.

---

## 1. Progression & Economy (current model)

### 1.1 XP / Levels
- `xp_to_next(lvl)` `fbw_core.goose:1304-1306`: `100 + (lvl - 1) * 40` (i32; no overflow guard for huge lvl, but lvl capped at 500).
- `award_xp(amount)` `fbw_core.goose:1310-1328`:
  - adds to lifetime `st.score_xp` (1312) and current `st.xp` (1313);
  - loops while `st.level < 500 && st.xp >= xp_to_next(st.level)` (1314): subtracts threshold, `level += 1`, `dmg_lvl += 1` (all weapons +20% dmg), `max_hp += 20`, `hp_regen += 1`, `refresh_derived()`, full `hp`/`shields`, `autosave_dirty = 1`, `SFX_LEVEL_UP`, status message (1315-1325);
  - at level 500 clamps `xp = 0` (1327).
- `refresh_derived()` `fbw_core.goose:3811-3816`: `max_shields = 25 + (max_hp - 100)/4 + shield_cap_lvl*10`, `max_armor = 10 * max_hp`, clamps current shields/armor.
- **Important distinction:** `score_xp` is also incremented *directly* (without `award_xp`, so no level-up): block breaks in `break_block_at` (`:4583, :4589, :4596, :4600, :4613, :4626, :4632`), upgrade block pickup `:4081` (+50), first tome read `use_nearest:5984` (+40), and trophy awards `award_trophy_id:768` (+250). Only `award_xp` feeds `xp`/`level`. `score_xp` is therefore a lifetime score, not a spendable currency.

### 1.2 Upgrade blocks (`BLK_UPG_*`)
- Constants `fbw_core.goose:106-119`: `BLK_UPG_HP=36, BLK_UPG_REGEN=37, BLK_UPG_ARMOR=38, BLK_UPG_DMG=39, BLK_UPG_ROF=40, BLK_UPG_AMMO=41, BLK_UPG_SPEED=42, BLK_KEY_BLOCK=43, BLK_UPG_WEP=44, BLK_UPGRADE_STATION=45` (plus stations/tome `32-35`).
- `is_block_upgrade(b)` `:989-992` returns 1 for `b in [36..44]`; `check_touch_special_block` `:4154-4171` calls `collect_upgrade_block` on touch.
- `collect_upgrade_block(bx,by,bz,blk)` `fbw_core.goose:4075-4152`: clears block, `record_block_delta` (marks dirty), burst, `+50 score_xp`, SFX, then:
  - `HP`: `max_hp += 20`, full hp, `refresh_derived()`, full shields (4084-4089);
  - `REGEN`: `hp_regen += 1` and `shield_regen += 1` (4090-4093) — note `shield_regen` is **reused as the overheal-decay accumulator** in `step_simulation:6387-6395`, so this increment is effectively overwritten each frame;
  - `ARMOR`: `armor = max_hp` (to 100% B), full shields (4094-4099);
  - `DMG`: `dmg_lvl += 2 if depth >= 12 else 1`, `wep_dmg_lvl[st.weapon] += 1` (4100-4104);
  - `ROF`: `rof_lvl += 1`, `wep_rof_lvl[st.weapon] += 1` (4105-4108);
  - `AMMO`: `ammo_cap_lvl += 1`, `plasma_regen_lvl += 1`, `set_default_ammo_caps()`, plasma refilled (4109-4114);
  - `SPEED`: `spd_lvl += 1`, `wep_vel_lvl[st.weapon] += 1` (4115-4118);
  - `KEY_BLOCK` (`BLK_KEY_BLOCK`): `st.keys += 1` (4119-4121);
  - `WEP` (`BLK_UPG_WEP`): biome-based unlocks + trophies 1-4 (4122-4150). Unlocks sets: YingForest/NoobFlower → Cannon+Laser (tid 1); WhiteFlower/BetaCube/YingLibrary/BotanyLab → Minigun (tid 2); YellowFlower/Arcade → Rocket+Homing (tid 3); Mylantis/Ice/Desert/RedCaves/I1/Burlington → Railgun+EMP (tid 4); BlackCube/I2/I3 at depth < 6 → Railgun+EMP (no trophy); fallback → Nuke+DarkHole unlocked and `wep_dmg_lvl[Nuke/DarkHole] += 1`.

### 1.3 Per-weapon upgrades and formulas
- Global fields: `dmg_lvl`, `rof_lvl`, `spd_lvl`, `ammo_cap_lvl` (`fbw_core.goose:391-394`); per-weapon arrays `wep_dmg_lvl`, `wep_rof_lvl`, `wep_cap_lvl`, `wep_vel_lvl` (`:464-467`); extras `plasma_regen_lvl`, `emp_rad_lvl`, `shield_cap_lvl` (`:468-470`).
- Combat multipliers `fire_weapon:4874-4876`:
  - `rof_mul = 1 / (1 + 0.15 * ((rof_lvl - 1) + wep_rof_lvl[w]))` (cooldowns multiply by this);
  - `dmg_mul = 1 + 0.20 * ((dmg_lvl - 1) + wep_dmg_lvl[w])`;
  - `vel_mul = 1 + 0.15 * wep_vel_lvl[w]`.
- Thrust speed `apply_thrust:4173-4181`: `mul = 1 + 0.12 * (spd_lvl - 1)`; `rocket_mode` ×1.35; `quasar_drive_ms > 0` ×1.85; else `black_hole_drive_ms > 0` ×1.50.
- Ammo caps `set_default_ammo_caps:3789-3807`: with `l = ammo_cap_lvl - 1`, Plasma `40+10*(l+cap)`, Cannon `100+5*(l+cap)`, Laser `32+8*(l+cap)`, Rocket `20+4*(l+cap)`, Homing `200+10*(l+cap)`, Minigun `48+12*(l+cap)`, Railgun `48+12*(l+cap)`, EMP `2+l+cap`, Nuke `1+l+cap`, DarkHole `1+l+cap`.
- Plasma regen period `step_simulation:6396-6407`: `clamp(2000 - plasma_regen_lvl * 220, 450, 2000)` ms per +1 ammo. HP regen `step_simulation:6378-6385`: `8000/(4+hp_regen)` ms per hp; shield regen `6367-6374`: `4000/(4+hp_regen)` ms per shield point.
- `emp_rad_lvl` scales EMP explosion radius: base 7.0 + 1.2/level in `shot_explode` (`fbw_core.goose:4764`) and in `fire_weapon` EMP area (`:5378`); EMP upgrade at `:6253`. Toast in modal (sells "EMP Dmg+Rad") matches `fire_weapon` EMP damage path.

### 1.4 Stations, pricing and gold flow
- `handle_buy_action(choice)` `fbw_core.goose:6077-6143`, menu drawn at `fbw_mobile.goose:2410-2425`, tapped rows at `handle_modal_tap:2770-2780`:
  - choices 1-7 cost 100g: +20 Cannon, +100 Laser, +50 Rocket, +1000 Homing, +100 Minigun, +20 Railgun, +1 EMP (clamped to `max_ammo`);
  - 8: 100g → `hp = clamp_i(B*2, B, B*2)` (200% health, `B = max_hp`, always `B*2`);
  - 9: 100g → armor to `B` if lower; 10: 150g → armor to `1.5B`; 11: 200g → armor to `2B`;
  - all successful branches set `autosave_dirty = 1` (6142), failure "Not enough gold!".
- `handle_sell_action(choice)` `fbw_core.goose:6145-6183`, rows `handle_modal_tap:2792-2802`, menu `:2484-2493`: sell 100 Laser/50 Cannon/50 Rocket/200 Minigun → +40g (`add_gold`), 20 Railgun → +60g, 1 Nuke → +80g. Dirty at 6182.
- `handle_black_market_action(choice)` `fbw_core.goose:6185-6207`, rows `:2803-2813`, menu `:2494-2500`: 100g each → 50 Railgun, 2 EMP, 2 Nuke. Dirty at 6206.
- `handle_upgrade_action(choice)` `fbw_core.goose:6211-6291`, rows `:2781-2791`, menu `:2426-2453` (`u_weps` table 2429):
  - 1 Plasma Dmg+Regen 100g (`wep_dmg_lvl[PLASMA]`, `plasma_regen_lvl`, unlock Plasma);
  - 2 Cannon Dmg+Vel 100g; 3 Laser Dmg+ShieldCap 100g (`shield_cap_lvl`, refresh, full shields); 4 Rocket Dmg+Cap 100g (`wep_cap_lvl`, `set_default_ammo_caps`); 5 Railgun Dmg+RoF 200g; 6 EMP Dmg+Rad 100g (`emp_rad_lvl`); 7 Nuke Dmg+Cap 200g; 8 DarkHole Dmg+Cap 300g;
  - every branch sets `wep_unlocked[w] = 1` ("any upgrade unlocks the weapon"); 9 Health capacity 200g (`max_hp += 20`, full hp, refresh, full shields); 10 Health regen 100g (`hp_regen += 1` only). Dirty at 6290.
- **Gold sources**: start `gold = 40` (`init_new_game:3902`); block breaks: Gold Ore +15 (`break_block_at:4588`), `Q` block +25 (`:4607`), Topaz +25 (`:4627`), crystals +18 (`:4633`); `ENT_GOLD` pickup `15 + depth*8` if depth > 0 (`step_simulation:6555-6558`); arcade correct tap +15 (`handle_arcade_tap:6298`); sell station (above); K rescue +500 (`use_nearest:5941`, `step_simulation:6543`); Singularity boss +500 (`damage_entity:4726`); TON 618 boss +1200 (`:4733`).
- **Gold sinks**: buy station (100-200g), black market (100g), upgrade station (100-300g), markers: Short Marker costs 10g when `depth > 0 && genesis_mode == 0 && mut_inf_markers == 0` (`drop_marker:5781-5787`), Long Marker costs 20g unless `mut_inf_markers != 0` (`:5790-5796`), non-Icarus death -30g floor 0 (`respawn_at_tutorial_preserving_progress:4013`). `add_gold` clamps 0..`MAX_GOLD=1000000` (`:20, :1300-1302`); direct spends check `gold >= price` first.
- **Gold pickup entity bug/oddity:** `ENT_GOLD` spawned by `break_block_at` and kill drops is collected by proximity (`step_simulation:6549-6558`); the pickup spawns at the same location as the broken block/entity and `hp` field of `ENT_GOLD` is unused.

### 1.5 Keys, tomes, trophies, markers, arcade, Singularity/Quasar, victory
- **Keys:** `keys` field `:370`; gained from `BLK_KEY_BLOCK` (+1, `:4120`), `ENT_KEY` pickup (+1, `:6615`), `[?]` 1-in-4 roll (`:4602-4605`); spent unlocking `BLK_LOCKED_DOOR` in `use_nearest:5994-6005` (`set_block` + `record_block_delta`). Persisted (`fbw_mobile.goose:434`).
- **Tomes:** `tome_read_mask` bit per biome (`0..23`); opening `BLK_TOME`/`BLK_TEXT_BLOCK` via `use_nearest:5978-5989` sets `tome_id = cur_biome()`, ORs the bit, +40 `score_xp` only on first read, opens `SCREEN_TOME`; reading mask is **not** gated on `use_nearest`'s `tome_id` vs `st.tome_id` mismatch (mobile draws `st.tome_id` in modal `fbw_mobile.goose:2501-2510`, F5 draws `cur_biome()` at `2655-2677`). Persisted (`:446`).
- **Trophies:** `award_trophy_id(tid,msg)` `:761-772` sets bit `tid` in `trophy_mask`, increments `trophies`, +250 `score_xp`, dirty, SFX, msg; initial state `trophies = 1`, `trophy_mask = 1` (tid 0 implicit "start") in `init_new_game:3907-3908`. `award_trophy(bit,msg)` `:774-782` converts a one-hot bitmask to `tid = log2(bit)` and delegates. Known IDs: 1 Ying Arsenal (`4127`), 2 Alpha/Botany (`4130`), 3 Yellow Flower (`4134`), 4 Deep Caves (`4139`), 5 Singularity (`4729`), 6 Arcade Master (`6304`), 7 TON 618 (`4736`). **Bug: `award_trophy(64, ...)` at `:5942` and `:6544` maps `64 → tid 6`, colliding with Arcade Master (tid 6).** If Arcade Master is earned first, the K-rescue trophy is silently suppressed (and vice versa; `award_trophy_id` returns early if bit already set). Also `trophies` is `i32` while HUD prints `/32` (F3 `fbw_mobile.goose:2581-2582`), and `trophy_mask` is loaded unclamped (`:657`).
- **Markers:** `Marker` struct `fbw_core.goose:280-293`; `drop_marker(is_long)` `:5778-5838` copies the full parent frame stack into dynamic `marker_frames` (via `push_marker_frame:5768-5776`, which grows the array unbounded) and records offsets/counts; slot 0 is Short (single), slots 1..15 Long; Short expires after `SHORT_MARKER_TTL_MS = 10800000` (3h game time, `:22`) based on `play_ms - created_ms` (`step_simulation:6330-6334`) unless `mut_inf_markers`; Short can be destroyed by plasma shots (`step_simulation:6817-6831`). `warp_to_marker(slot)` `:5840-5864` restores frames/depth/pose, sets dirty. Marker UI F4 `fbw_mobile.goose:2619-2654`/`2848-2874`. `marker_frames_len` is clamped to 16384 in save (`fbw_mobile.goose:482`) and load rejects `>16384` (`:717`).
- **Arcade:** `BLK_ARCADE_CAB` opened via `use_nearest:5968-5977` or tap `fbw_mobile.goose:2875-2884`: 20 s round, 12 cells, `handle_arcade_tap(cell)` `fbw_core.goose:6293-6307` +100 score, +15g, +25 XP, updates `arcade_best` if `arcade_score > arcade_best`, tid 6 trophy at score ≥ 600. Time-up in `fbw_mobile_tick_and_draw:1843-1851` (message "Gold & XP kept!"). Only `arcade_best` is persisted (`fbw_mobile.goose:555`, loaded `:801` with cap 10,000,000); `arcade_score/hits/timer/target/active` are not persisted (reset by `init_new_game:3935-3939`).
- **Singularity / Quasar Drive:** boss `ENT_SINGULARITY=14` in Inner Core; on death `damage_entity:4722-4729` sets `singularity_defeated = 1`, `quasar_drive = 1`, dirty, +500g, spawns gold armor + health, trophy 5. `ENT_TON618_BOSS` death `:4730-4736` also sets `quasar_drive = 1` (not `singularity_defeated`), +1200g, jade armor + megahealth, trophy 7. Quasar affects `WEP_DARKHOLE` mode 3 (`quasar_drive_ms = 30000`, `fire_weapon:5425-5435`), standard Dark Hole damage ×2 and gold color when `quasar_drive != 0` (`:5440-5445`), and thrust boost (`apply_thrust:4176`). `quasar_drive_ms`/`black_hole_drive_ms` tick down in `step_simulation:6326-6327`. Both flags persisted (`:440-445`).
- **Victory flow:** rescuing `ENT_FRIEND_K=20` (spawned only in Inner Core when `k_rescued == 0`, `populate_generic_hollow_entities:2652-2654`) happens in **two duplicate code paths**: `use_nearest:5934-5945` (distance < 2.6) and `step_simulation:6534-6548` (distance < 1.25). Both block rescue when `singularity_defeated == 0 && genesis_mode == 0`; otherwise set `k_rescued = 1`, deactivate K, `add_gold(500)`, `award_trophy(64, ...)` (tid 6 collision), `st.screen = SCREEN_VICTORY`. Victory modal (`fbw_mobile.goose:2511-2518`) buttons handled at `handle_modal_tap:2900-2903`: KEEP EXPLORING → `SCREEN_PLAY` (no save), START NEW RUN → `init_new_game(); fbw_mobile_save_now()`, EXIT TO CALCULATOR → save + `want_exit_to_calc = 1`. Note the victory text says "+500 Gold & Quasar Drive" (`:2515`) but rescue does not set `quasar_drive`; in Genesis mode a player can rescue K without ever defeating the Singularity, so the text overpromises.

---

## 2. Run Lifecycle (today: implicit)

There is no run struct or run id. A "run" is whatever is in the single global `st: fbw_state` (`fbw_core.goose:295-495`) between calls to `init_new_game()`. `init_new_game()` is the only run reset; there is no separate meta state.

### 2.1 Entry / exit / suspend
- Cheat `check_fbw_cheat` `calc_main.goose:109-121` (sequence `FBW_SEQ:33`), handler `:459-468`: sets `g_game_mode = 2`, `fbw_set_orientation(1)`, `fbw_mobile_enter()`, `fbw_bgm_start()`, SFX warp.
- `fbw_mobile_enter()` `fbw_mobile.goose:861-946`: on first init (`g_mob.initialized == 0`, `:864`): `reset_default_controls()`, `st.rng = 0x4642575f4d4f4231 ^ fbw_now_ms()` (`:866`), default FBW settings (`:867-873`), then `fbw_load_game()` (`:874`); on load success `initialized = 1` + msg, else `init_new_game()`, `initialized = 1`, immediate `fbw_save_game()` (`:878-881`). Every entry forces `st.screen = SCREEN_PLAY` (`:898`), starts BGM, resets transient input/GL caches.
- Exit flag `g_mob.want_exit_to_calc`: polled in `calc_main.goose:288-295` (pointer), `:308-315` (touch), `:511-518` (draw) → `fbw_mobile_save_now()`, `fbw_bgm_stop()`, `g_game_mode = 0`, `fbw_set_orientation(0)`. Back key `goose_handle_back` `calc_main.goose:554-564`: non-play screen → save + return to play; play screen → save + open `SCREEN_PAUSE`. Top-bar pause `handle_top_bar_tap` `fbw_mobile.goose:3097-3106` saves when opening pause.
- Suspend/destroy: `main.c:1085-1094` calls `goose_handle_suspend()`; `calc_main.goose:728-736` for mode 2 calls `fbw_mobile_save_now()` + `fbw_bgm_pause()`; `HandleResume` (`main.c:1095-1103`) only resizes/resumes BGM. Clean exit `main.c:1260-1262` also calls `goose_handle_suspend()`.

### 2.2 `init_new_game()` (`fbw_core.goose:3826-3988`) — what it resets
Resets: parent/pos/neg frame seeds & biomes (3829-3840), `marker_frames_len`, inward cache, mouse drag flags, all `deltas` (3847-3851), all `markers` (3852-3858), `cleared_seeds/masks/head` (3859-3865), `active_marker = -1`, `depth = 0`, `max/min_depth_reached = 0`, tutorial frame `bx=8,by=7,bz=8,biome=TUTORIAL,parent_block=BLK_YING_PLANET,seed=0x5841525f54555430` (3872-3875), pose `(8.5,3.2,5.2) yaw π/2 pitch -0.04`, `true_up = 1`, `rocket_mode = 0` (3877-3888), `hp=max_hp=100`, `hp_regen=0`, `shields=max_shields=25`, `shield_regen=0`, `armor=0`, `max_armor=1000` (3890-3899), `level=1,xp=0,gold=40,keys=0,kills=0,deaths=0,score_xp=0,trophies=1,trophy_mask=1,singularity_defeated=0,quasar_drive=0,k_rescued=0,telekinesis_ms=0,black_hole_drive_ms=0,quasar_drive_ms=0,tome_read_mask=0` (3900-3915), global levels=1 and all `wep_*_lvl` = 0, `plasma_regen_lvl=emp_rad_lvl=shield_cap_lvl=0`, `enemy_kills[40]`, `hazard_cd_ms=0` (3917-3934), arcade score/timer/target/hits/active = 0 (3935-3939 — **not** `arcade_best`), block-HP ring (3940-3942), `set_default_ammo_caps` (3943), weapon = Plasma, `wep_unlocked[i] = 1` only for Plasma or all if `genesis_mode != 0` (3945-3953), ammo only Plasma full (3954-3963), timers/counters/msg fields (3965-3980), `autosave_dirty = 0` (3980), `load_current_chunk()` + tutorial/genesis message (3982-3987).

**Preserved by `init_new_game()` (de-facto settings/meta today):** `genesis_mode`, `shrink_any`, `disable_lod`, `lod_dist_level`, `view_chunk_radius`, `show_minimap`, `icarus_mode`, `mut_double_monsters`, `mut_no_singleton`, `mut_inf_markers`, `show_chunk_grid`, `arcade_best`, `rng`, `play_ms`, `anim_ms`, `tick_ms`, controller layout (`g_mob.ctrl_*`).

### 2.3 All run-start call sites (where explicit run model must hook)
| Call site | File:line | Context |
|---|---|---|
| fresh app boot (no load) | `fbw_mobile.goose:878` | after `fbw_load_game() == 0`; immediately saves (`:880`) |
| load failure fallbacks | `fbw_mobile.goose:694, 705, 719` | corrupt stack/markers while loading |
| load start | `fbw_mobile.goose:596` | inside `fbw_load_game` after magic check |
| Restart Run (pause) | `fbw_mobile.goose:3025` | taps `init_new_game(); fbw_mobile_save_now();` |
| Start New Run (victory) | `fbw_mobile.goose:2902` | taps `init_new_game(); fbw_mobile_save_now();` |
| Mode toggle to Genesis/Classic | `fbw_mobile.goose:2915-2920` | flips `genesis_mode` then **erases current run** via `init_new_game()` |
| Reset Save | `fbw_mobile.goose:837-859` (`fbw_reset_save`) | deletes file, resets settings/controls, `init_new_game`, saves |
| Icarus permadeath | `fbw_core.goose:3991-4009` (`respawn_at_tutorial_preserving_progress`) | `init_new_game()` then restores few flags |

### 2.4 Death paths (`damage_player:4541-4569` → `respawn_at_tutorial_preserving_progress:3990-4046`)
- **Classic death** (`icarus_mode == 0`, `:4011-4045`): `deaths += 1`; `gold = max(0, gold - DEATH_GOLD_PENALTY)` (`DEATH_GOLD_PENALTY = 30`, `:21`); `hp = max_hp`, `shields = max_shields`, `armor = 0`; all ammo 0 except Plasma refilled (`:4017-4021`); `markers[0].used = 0` (Short Marker lost; Long Markers 1..15 kept), `active_marker = -1` if it was 0; `depth = 0` + tutorial frame + `load_current_chunk()` + tutorial pose; `ring_cd_ms = 400`; flash red; `autosave_dirty = 1`; SFX. **Kept:** level/xp, all upgrade levels, weapons unlocked/unlocks, remaining gold, keys, kills, enemy_kills, trophies, tomes, singularity/quasar, Long Markers.
- **Icarus permadeath** (`icarus_mode != 0`, `:3991-4009`): captures `show_chunk_grid`, `mut_double_monsters`, `mut_no_singleton`, `mut_inf_markers`, `arcade_best`; calls `init_new_game()` (wipes everything in §2.2 incl. trophies, keys, tomes, singularity/quasar, gold, upgrades); re-applies `icarus_mode = 1` and the five captured values; sets `deaths = 1` (so death counter never exceeds 1 in Icarus); flash + message. `genesis_mode` survives because `init_new_game` never clears it. `dirty` was set by `init_new_game` to 0, and the Icarus branch does **not** set `autosave_dirty = 1` — the permadeath reset is not guaranteed to save until the next 15 s autosave tick, exit, or busy dirty change (risk of reloading pre-death save if killed in background).
- Death is checked only from `damage_player` when `st.screen == SCREEN_PLAY` (`:4542`); hazards call `damage_player` in `step_simulation:6409-6423`; monster melee/ranged calls at `step_simulation:6703` and shots at `:6891`.
- **`fbw_reset_save()` omissions (`fbw_mobile.goose:837-859`):** it resets `genesis_mode`, `shrink_any`, `disable_lod`, `lod_dist_level=4`, `view_chunk_radius=2`, `show_minimap=1`, `true_up=1`, controls and game state, but does **not** reset `icarus_mode`, `mut_double_monsters`, `mut_no_singleton`, `mut_inf_markers`, `show_chunk_grid`, or `arcade_best`. After RESET SAVE those persist (and are re-saved at `:856`). Decide whether that is intended "profile" state; if not, reset them in the V4 meta work.

---

## 3. Save Format End-to-End

### 3.1 Two layers
1. **C file container** (`main.c:124-312`, mirrored by `tools/fbw_preview/headless.c:189-302`):
   - path: `g_save_path` = `internalDataPath` (app-private), fallback `g_data_path` (external if present else internal) — set at `main.c:1174-1188`; `fbw_save_dir()` `main.c:145-149`. File `fbw_save.bin`, temp `fbw_save.tmp`. Commit/load fall back to `g_data_path` if primary dir fails (`main.c:215-222`, `252-262`).
   - header: 4 × `uint32_t` = 16 bytes: `magic = 0x53574246` ("FBWS" little-endian bytes `F B W S`), `FBW_SAVE_VER = 1`, `count` (i32 payload slots, `1..FBW_SAVE_CAP=65536`), `crc32` (`main.c:125-127, 195-199`). Checksum is 32-bit FNV-1a (`2166136261`, prime `16777619`) over each payload i32 byte-by-byte (`main.c:133-143`, same at `headless.c:197-207`). This is **not** a CRC despite the name `fbw_save_crc`/`hdr[3]`.
   - payload: `count * sizeof(int32_t)` native little-endian i32s in `g_save_buf[65536]`.
   - atomic write: open `<dir>/fbw_save.tmp` `O_WRONLY|O_CREAT|O_TRUNC 0600` → write header+payload → `close` → `rename(tmp, bin)`; on write/rename failure `unlink(tmp)` (`main.c:185-213`). **No `fsync`** of file or directory; rename is atomic on normal kernel behavior but a power loss can lose data.
   - load: open bin → read 16-byte header → validate magic/ver/count (`main.c:231-237`) → read `count` i32s → compare `fbw_save_crc` (`:244-246`) → fail returns 0. `fbw_load_pop_i32()` returns 0 past end (`:264-269`); `fbw_load_end()` clears (`:271-274`). `fbw_save_delete()` unlinks bin+tmp in both dirs (`:276-288`). `fbw_save_exists()` peeks header only (no checksum, `:290-312`).
   - FFI surface in `fbw_bridge.goose:16-23`: `fbw_save_begin`, `fbw_save_push_i32`, `fbw_save_commit`, `fbw_load_begin`, `fbw_load_pop_i32`, `fbw_load_end`, `fbw_save_delete`, `fbw_save_exists`. `fbw_save_delete` is called only from `fbw_reset_save` (`fbw_mobile.goose:839`); `fbw_save_exists` is not called from Goose at all.
2. **Goose payload** (`fbw_mobile.goose:341-829`): first payload slot is a payload-format magic: `FBW_PAYLOAD_MAGIC = 0x46425732` (legacy v2) and `FBW_PAYLOAD_MAGIC_V3 = 0x46425733` (current writer, `:49-50, :384`). Helpers: `save_push_u64/load_pop_u64` split `u64` into low/high i32 (`:349-358`), `save_push_frame/load_pop_frame` = 7 i32 slots (`bx,by,bz,biome,parent_block`, seed as u64; loader clamps, `:360-377`).

### 3.2 Payload field order (`fbw_save_game:379-581`; 1-based "slot" indices in payload, slot 0 = magic)
| Slot(s) | Section (source lines) | Count | Fields (in order) |
|---|---|---|---|
| 0 | magic (`384`) | 1 | `FBW_PAYLOAD_MAGIC_V3` |
| 1-8 | 1 Settings (`387-394`) | 8 | `genesis_mode, shrink_any, disable_lod, lod_dist_level, view_chunk_radius, show_minimap, true_up, rocket_mode` |
| 9-45 | 2 UI Control Editor (`397-404`) | 37 | `NUM_CTRLS` (12), then per ctrl: `ctrl_scale[ci], ctrl_ox[ci], ctrl_oy[ci]` (loader clamps scale 50..220, offsets ±850, `:610-622`) |
| 46-57 | 3 Depth & Kinematics (`407-418`) | 12 | `depth, max_depth_reached, min_depth_reached, px*1e5, py*1e5, pz*1e5, vx*1e4, vy*1e4, vz*1e4, yaw*1e5, pitch*1e5, roll*1e5` |
| 58-87 | 4 Stats & Economy (`421-448`) | 30 | `hp, max_hp, hp_regen, regen_accum_ms, shields, max_shields, shield_regen, shield_accum_ms, armor, max_armor, level, xp, gold, keys, kills, deaths, score_xp, trophies, trophy_mask, singularity_defeated, quasar_drive, k_rescued, telekinesis_ms, black_hole_drive_ms, quasar_drive_ms, tome_read_mask, play_ms(u64=2), rng(u64=2)` |
| 88-132 | 5 Weapons (`451-463`) | 45 | `weapon, dmg_lvl, rof_lvl, spd_lvl, ammo_cap_lvl`, then for each of 10 weapons: `wep_unlocked, ammo, max_ammo, wep_mode` |
| 133.. | 6 Fractal Scale Stacks (`466-479`) | 2 + 7·(pos_cnt+neg_cnt) | `pos_cnt`, `pos_cnt` × `ScaleFrame` (7 slots), `neg_cnt`, `neg_cnt` × `ScaleFrame`. `pos_cnt = depth>=0 ? clamp(depth+1,1,3001) : 1`; `neg_cnt = depth<0 ? clamp(-depth,0,128) : 0`; frames from `get_frame(0..pos_cnt-1)` and `get_frame(-1..-neg_cnt)` |
| var | 7 Markers (`482-504`) | 2 + 7·mflen + 176 | `active_marker`, `mflen = clamp(marker_frames_len,0,16384)`, `mflen` × `ScaleFrame`, then 16 × (`used, is_long, depth, biome, pos_off, pos_cnt, neg_off, neg_cnt, px*1e5, py*1e5, pz*1e5`) |
| var | 8 Cleared Entity Slots (`507-522`) | 2 + 3·c_cnt | `cleared_head`, `c_cnt` (≤256), then per non-empty slot: `cleared_seeds(i64→u64=2), cleared_masks(i32)` |
| var | 9 Block Deltas (`525-544`) | 2 + 3·d_cnt | `delta_head`, `d_cnt` (≤2048), then per used delta: `seed(u64=2)`, packed byte `bx | by<<8 | bz<<16 | blk<<24` |
| var | 10 Expansion (V3) (`547-573`) | 121 | `icarus_mode, mut_double_monsters, mut_no_singleton, mut_inf_markers, show_chunk_grid, plasma_regen_lvl, emp_rad_lvl, shield_cap_lvl, arcade_best`, 10 × (`wep_dmg_lvl, wep_rof_lvl, wep_cap_lvl, wep_vel_lvl`), 16 × `markers[i].created_ms(u64=2)`, 40 × `enemy_kills[i]` |

- **Minimum/fresh save size:** `1+8+37+12+30+45+9+178+2+2+121 = 445` i32 payload slots = 1780 payload bytes + 16 header = 1796-byte file at depth 0 with no marker frames/cleared/deltas. `fbw_load_game` only rejects `cnt < 80` (`:585`). Empty-save newline check: not applicable (binary).
- **Worst-case payload exceeds cap:** with `depth = 3000` pos stack = 3001·7 = 21007, neg stack 128·7 = 896; `mflen` allowed up to 16384 → 16384·7 = **114688** slots; plus deltas 6144, cleared 768 → **~144k slots vs `FBW_SAVE_CAP = 65536`.** `fbw_save_push_i32` silently drops values past cap (`main.c:179-183`, `headless.c:237-239`), `fbw_save_commit()` still writes `g_save_len = 65536` slots with a matching checksum (`main.c:195-202`), so the save is silently truncated and loads with zeros for the missing tail (because `fbw_load_pop_i32` returns 0 past end). At depth 3000 each Long Marker pushes ~3001 frames, so ~5 Long Markers plus one stack frame can already overflow. `marker_frames_len` is unbounded in `push_marker_frame:5768-5776`.
- **Not persisted (transient):** `screen`, `anim_ms`, `tick_ms`, `msg_*`, `target_*`, `near_*`, `flash_*`, `beam_*`, `dps_*`, `arcade_score/arcade_timer_ms/arcade_target/arcade_hits/arcade_active` (only `arcade_best` saved), `pending_sfx`, `rng` (saved as u64 but only restored when nonzero, `:666-667`), `hazard_cd_ms`, `blk_hp_*` ring, `chunk_rev`, `wep_mode_max` (rebuilt via `init_new_game`), `shockwave`/entity arrays, `inward_*` cache, `spawner_timer_ms` (reset to 2400 on `load_current_chunk_impl:3225`), `msg_buf`, `tome_id`, `screen` (reset to `SCREEN_PLAY` by `fbw_mobile_enter:898`).
- **Load algorithm** (`fbw_load_game:583-829`): `fbw_load_begin()` count; `<80` reject; read magic; require `FBW2` or `FBW3`; **then** `init_new_game()` (all defaults) and `reset_default_controls()` (596-597); read sections 1-9 with per-field clamping; if magic is `FBW3` read section 10 and `refresh_derived()` (792-821); `fbw_load_end()`; `load_current_chunk()`; if loaded pose collides, reset pose to `(8.5,3.2,6.5)` (824-826); `autosave_dirty = 0`; return 1. Rejections during section 6/7 call `fbw_load_end(); init_new_game(); return 0;` (694, 705, 719). `FBW2` saves are accepted and simply skip section 10.
- **Failure handling on app boot:** unknown/corrupt/CRC-failed save → `fbw_load_begin()` returns 0 → `fbw_load_game()` returns 0 → `fbw_mobile_enter()` calls `init_new_game()` + immediate `fbw_save_game()` (`fbw_mobile.goose:878-881`), **overwriting the bad/newer save with no backup**. A future downgrade from a newer payload magic has the same destructive effect.

### 3.3 Preview mock consistency (`tools/fbw_preview/headless.c`, `fbw_preview.sh`)
- Same constants/CRC/header layout: `FBW_SAVE_MAGIC/VER/CAP` `headless.c:190-192`, `fbw_save_crc` `:197-207`, `write_all/read_all` `:209-229`, `save_begin/push/commit` `:231-254`, `load_begin` `:256-273`, `pop/end` `:275-283`, `delete` `:285-290`, `exists` `:292-302`.
- Differences: `--load PATH` uses a dedicated `g_load_file` directly (no dir fallback, `:259-260`); `--save PATH` writes `PATH.tmp` then renames to `PATH` (no internal/external dir logic). **If `--save` is not given, `fbw_save_commit()` returns 1 without writing** (`:242`), so saves are silently discarded and `--load` of a file produced without `--save` will find nothing. `fbw_save_delete()` deletes only the `--save` path (not `--load`).
- `--load` is consumed only on the first `fbw_mobile_enter()` call (in `main.c` of the preview via `preview_enter()` at `headless.c:745-747`): `g_mob.initialized == 0` → `fbw_load_game()` reads `g_load_file`; if rejected, a fresh game is created and (if `--save` set) immediately written over `--save` on `:880`.
- Build wiring: `fbw_preview.sh:22-25` stages `preview.goose` plus symlinks for only `fbw_core.goose, fbw_mobile.goose, fbw_bridge.goose, calc_bridge.goose`; compile command `fbw_preview.sh:41-49` links `preview.c`, `fbw_gl.c`, `headless.c` only (no `main.c`). Rebuild dependency list `:31-36` enumerates the same files.
- No export/save entry point exists in `preview.goose` (only enter/tick/pointer/set_screen/set_pose/set_angles/set_flag/getters, `preview.goose:8-74`). New preview flags can be added to `preview_set_flag` without touching C because `headless.c` forwards `flag IDX VAL` generically.

### 3.4 Loader validation quirks relevant to adding fields
- Every numeric read in `fbw_load_game` is clamped except: `st.trophy_mask` (raw i32, `:657`), `st.tome_read_mask` (raw, `:664`), `st.genesis_mode`/`shrink_any`/`disable_lod`/`show_minimap`/`true_up`/`rocket_mode` (booleanized to 0/1, `:600-607`), `saved_rng` (only applied when nonzero, `:666-667`), `st.markers[i].is_long` (`:731`), `st.weapon` (0..9, `:670`), `st.wep_unlocked` (0/1, `:677`), ammo caps fallback 100 when saved `max_ammo <= 0` (`:680`), `wep_mode` clamped to `wep_mode_max-1` (`:682-684`), and `refresh_derived()` recomputes `max_shields`/`max_armor` afterward (`:820`).
- `max_depth_reached`/`min_depth_reached` are independently clamped (`:626-627`); `pos_cnt` must be `1..MAX_POS_DEPTH+1` and `neg_cnt ≤ -MAX_NEG_DEPTH` (`:691-707`); `mflen` must be `0..16384` (`:717`); marker offsets validated against `mflen` (`:741-756`), invalid markers are zeroed. Out-of-range counts are the only non-CRC rejection path and trigger `fbw_load_end(); init_new_game(); return 0;`.
- `fbw_save_game` early-returns 0 when `g_mob.initialized == 0` (`:380`) or `fbw_save_begin()` returns 0 (`:382`; both C implementations currently always return 1). There is no validation that the number of pushed values matches what the loader expects — adding a field to the writer without the reader (or vice versa) cannot be detected by checksum; only app-level round-trip tests catch it. Use the V4 magic gate and keep a single section-order comment near both functions.

---

## 4. Mutation / Persistence Rules & Risks

### 4.1 Autosave trigger
- `fbw_mobile_tick_and_draw:1827-1836`: only while `st.screen == SCREEN_PLAY`, increments `g_mob.autosave_ms += dt_ms` (dt clamped 1..50 ms, `:1813-1814`), and calls `fbw_save_game()` when `(autosave_dirty != 0 && autosave_ms >= 3500) || autosave_ms >= 15000`. `fbw_save_game` clears `autosave_dirty` and `autosave_ms` only on successful commit (`:575-579`).
- Explicit save points: `fbw_mobile_save_now()` (`:831-835`) from `calc_main.goose:289, 309, 512, 557, 560, 731` (exit paths, back key, suspend), `handle_modal_tap:2758, 2903, 2909, 2918, 2923, 2935, 2948, 2957, 3044` (pause/close/settings/victory/exit), `handle_top_bar_tap:3102` (opening pause), `handle_edit_ui_pointer:3184` (SAVE in UI editor), `fbw_mobile_enter:880`, `fbw_reset_save:856`. Edit with `let _ =` ignores commit failure everywhere.
- `autosave_dirty = 1` writers: `award_trophy_id:769`, `mark_entity_cleared:821`, `record_block_delta:924` (any block break/edit), level-up `:1323`, death `:4043` (classic) and **missing in Icarus branch `:3991-4009`**, `drop_marker:5831`, `warp_to_marker:5860`, `shrink_into_ex:3649`, `grow_out_axis:3776`, align/settings mutations in `fbw_mobile.goose:2974, 2993, 3121, 3128, 3135, 3195, 3208, 3220, 3230, 3243, 3280, 3413`, `handle_buy_action:6142`, `handle_sell_action:6182`, `handle_black_market_action:6206`, `handle_upgrade_action:6290`, `damage_entity` boss flags `:4725, :4732`.
- **Missing dirty flags** (rely on 15 s play timer / explicit save): first tome read in `use_nearest:5978-5989` (`tome_read_mask`, `+40 score_xp`), all `handle_arcade_tap:6293-6307` rewards (`+15g`, `+25xp`, `arcade_best`, tid 6) and arcade timer expiry `fbw_mobile.goose:1843-1851`; K-rescue `+500g`/`k_rescued`/trophy in `use_nearest:5939-5943` and `step_simulation:6541-6545`; direct `st.gold`/`ammo` mutations inside station handlers set dirty at branch ends (covered). Arcade/tome modals do not tick autosave (`screen != SCREEN_PLAY`), and closing the modal via `handle_modal_tap:2764-2768` does not save, so rewards can be lost on process kill within the 15 s window after closing.

### 4.2 Failure modes to fix while touching schema
1. Silent payload truncation at `FBW_SAVE_CAP` (see §3.2) — must be detected before adding fields (the new V4 tail is the first thing lost).
2. `fbw_save_game` does not distinguish "not initialized" / "no commit" / "commit failed"; callers ignore status. UI always says "AUTO-SAVE: ON" (`fbw_mobile.goose:2683`).
3. No backup of a corrupt or newer-magic save before `:878-881` overwrites it.
4. `trophies`/`trophy_mask` and `arcade_best` silently survive some resets (Icarus preserves best only; `fbw_reset_save` preserves both), so "meta" is implicit and inconsistent.
5. `reset_save` doesn't clear mutators/Icarus (`:837-859`).
6. `st.rng` restore-skip when 0 (`:666-667`) and `load_current_chunk()` calling populate functions after restoring `rng` (`:823` vs `:666`) advance RNG on every load; deterministic replays need care.
7. Versioning split-brain: file header `FBW_SAVE_VER 1` is enforced in C (`main.c:126`, `headless.c:191`) while payload format lives in Goose (`FBW_PAYLOAD_MAGIC*`); bumping only one side breaks loading.

---

## 5. Settings / Mutators / Editor Layout Persistence Map

| State | Field(s) | Stored where in payload | Written on |
|---|---|---|---|
| Genesis/Classic mode | `st.genesis_mode` | slot 1 | pause toggle (`fbw_mobile.goose:2916-2920`), plus `fbw_reset_save` |
| Shrink-Any | `st.shrink_any` | slot 2 | pause `:2931` |
| LOD toggle | `st.disable_lod` | slot 3 | pause `:2954` |
| LOD distance level (1..7) | `st.lod_dist_level` | slot 4 | pause slider `:2967-2978` (dirty only, no immediate save) |
| View chunk radius (1..3) | `st.view_chunk_radius` | slot 5 | pause slider `:2985-3011` (dirty only) |
| Minimap | `st.show_minimap` | slot 6 | top-bar toggle `:3133-3137` (dirty only) |
| True Up / Rocket mode | `st.true_up`, `st.rocket_mode` | slots 7-8 | top-bar `:3119-3130` (dirty only) |
| UI control layout | `g_mob.ctrl_scale/ox/oy[12]` | slots 9-45 | editor `handle_edit_ui_pointer` (dirty / SAVE button `:3184`) |
| Icarus permadeath | `st.icarus_mode` | V3 slot block offset +0 | pause toggle `:2922-2923` (save_now) |
| 2× mobs / no singleton / inf markers | `st.mut_*` | V3 offsets +1..+3 | pause `:2942-2948` (save_now) |
| Chunk grid | `st.show_chunk_grid` | V3 offset +4 | pause `:2933` (save_now) |
| Arcade best | `st.arcade_best` | V3 offset +8 | arcade tap (dirty only) |

Profile-like fields currently treated as per-run despite likely being meta: `trophy_mask`, `trophies`, `tome_read_mask`, `arcade_best` (init resets first three, keeps best). Settings live inside `fbw_state` (not a separate profile struct), so "meta vs run" must be expressed by field placement and reset policy.

---

## 6. Recommendations (actionable, FFI-safe)

### 6.1 Hard FFI / link constraint (read first)
- **Prefer zero new C symbols.** All of the recommendations below can be done with existing Goose functions in `src/fbw_core.goose` / `src/fbw_mobile.goose`, the existing save stream externs (`fbw_bridge.goose:16-23`), and the existing `fbw_now_ms` (`fbw_bridge.goose:8`). Do **not** add a new `extern fn` for seeding, RNG, filesystem, or meta I/O.
- Save schema V4 is **Goose-payload only** (`FBW_PAYLOAD_MAGIC_V4` in `fbw_mobile.goose`). Keep `FBW_SAVE_VER = 1` and the C container untouched. If you ever change the C header layout/version, you must change **both** `main.c:125-127` and `tools/fbw_preview/headless.c:190-192` (plus README line 146-147); changing only one makes preview `--load`/`--save` disagree with the app.
- If a new `extern fn` is unavoidable: implement it as `__attribute__((visibility("default")))` in `main.c` (for the app; `fbw_gl.c` only for GL, which is shared) **and** in `tools/fbw_preview/headless.c` (preview links `preview.c + fbw_gl.c + headless.c`, `fbw_preview.sh:48`, no `main.c`). Missing either causes an unsatisfied link error; `goose check src/calc_main.goose` will not catch it. New Goose modules also require updating `fbw_preview.sh:23` symlink list and `:31-36` mtime list and the Makefile. Do not add exports outside `calc_main.goose`; preview-only exports belong in `preview.goose` (not shipped in APK).
- `preview_set_flag` (`preview.goose:56-64`) can gain new indices with no C change (`headless.c` forwards `flag IDX VAL`).

### 6.2 Explicit run + meta model (Goose only)
Add to `struct fbw_state` (after `autosave_dirty`, `fbw_core.goose:492`) and serialize in a new V4 section:
- **Run state (reset per run):** `run_id: i32` (counter), `run_seed: u64`, `run_status: i32` (0 none/1 active/2 victory/3 dead), `run_started_ms: i64`, `run_gold_earned: i32` (optional). Keep existing `level/xp/gold/keys/kills/deaths/max_depth_reached/…` as run-scoped fields.
- **Meta state (kept across runs):** `meta_runs: i32`, `meta_wins: i32`, `meta_deaths: i32`, `meta_best_depth: i32`, `meta_best_level: i32`, `meta_total_gold: i32`, `meta_essence: i32`, `meta_unlock_mask: i32`, plus move/alias `trophy_mask`/`trophies`/`tome_read_mask`/`arcade_best` semantics to meta (or mirror into `meta_*` and stop resetting them in `init_new_game`).
- Split initialization: keep `init_new_game()` as run-only reset (it will stop zeroing meta fields) and add `init_meta_defaults()` called once in `fbw_mobile_enter()` when `g_mob.initialized == 0` **before** `fbw_load_game()`; add `begin_new_run(seed: u64)` = `init_meta_defaults` untouched + `meta_runs += 1`, `run_id += 1`, `run_seed = seed` (or derive), `run_status = 1`, `run_started_ms = play_ms`, then `init_new_game()`. Replace the six call sites in §2.3 with `begin_new_run(...)` (load path `:596` keeps plain `init_new_game()` + explicit defaults since V4 section overwrites meta afterwards). `fbw_reset_save()` wipes meta to defaults and resets `icarus_mode`, `mut_*`, `show_chunk_grid`, `arcade_best`.
- Suggested V4 defaults (also the migration result when loading V2/V3): `run_id=0, run_status=0, run_seed=0, run_started_ms=0, run_gold_earned=0, meta_runs=0, meta_wins=0, meta_deaths=0, meta_best_depth=0, meta_best_level=1, meta_total_gold=0, meta_essence=0, meta_unlock_mask=0, meta_trophy_mask=1 (mirrors starter tid 0), meta_tome_mask=0, meta_arcade_best=0`. Keep `trophy_mask`/`trophies` working for existing HUD lines (`fbw_mobile.goose:2581-2582`) until UI migrates to the meta fields.

| V4 field | Type | Reset by `begin_new_run`? | Reset by `fbw_reset_save`? | Source hook |
|---|---|---|---|---|
| `run_id`, `run_seed`, `run_status`, `run_started_ms` | i32/i32/i32/u64 | yes | yes | `begin_new_run` |
| `run_gold_earned` | i32 | yes | yes | `add_gold` (`:1300`) |
| `meta_runs`, `meta_wins`, `meta_deaths` | i32 | no (increment) | yes | `begin_new_run`, K-rescue helper, `respawn_at_tutorial_preserving_progress` |
| `meta_best_depth`, `meta_best_level`, `meta_total_gold` | i32 | no (max/accumulate) | yes | death/victory/boss hooks |
| `meta_essence` | i32 | no (accumulate) | yes | `award_xp` (`:1310`) / death settlement |
| `meta_unlock_mask`, `meta_trophy_mask`, `meta_tome_mask`, `meta_arcade_best` | i32 | no (OR / max) | yes | `award_trophy_id:761`, `use_nearest:5982`, `handle_arcade_tap:6300` |

### 6.3 Save schema bump V4 (preserve old saves)
1. `fbw_mobile.goose:49-50`: add `const FBW_PAYLOAD_MAGIC_V4: i32 = 0x46425734; // 'FBW4'`.
2. `fbw_save_game`: push `FBW_PAYLOAD_MAGIC_V4` at `:384`; **append** section 11 (Run & Meta) after V3 block at `:573`, fixed order: `run_id, run_status, run_seed(u64 via save_push_u64), run_started_ms(u64), run_gold_earned, meta_runs, meta_wins, meta_deaths, meta_best_depth, meta_best_level, meta_total_gold, meta_essence, meta_unlock_mask, meta_trophy_mask, meta_tome_mask, meta_arcade_best` (17 slots). Never reorder or insert earlier fields.
3. `fbw_load_game`: accept V4 at `:590` (`magic != FBW2 && magic != FBW3 && magic != FBW4 → reject`); change `:792` to `if magic == FBW_PAYLOAD_MAGIC_V3 || magic == FBW_PAYLOAD_MAGIC_V4` for the existing V3 block; add `if magic == FBW_PAYLOAD_MAGIC_V4` after `:821` to pop section 11 with clamps (`run_status` clamp 0..3, masks any i32, counters ≥ 0) and re-apply derived/meta invariants; V2/V3 loads leave meta at defaults from `init_meta_defaults()` (graceful migration). Do not change `cnt < 80` floor up front — the appended section only runs for V4.
4. Old builds reading V4 will reject the magic and overwrite on first boot (`:878-881`) — accept as documented one-way upgrade, or (Goose-only mitigation) skip the eager save at `:880` when a save file exists but failed to parse, deferring overwrite to the first explicit save/autosave; still no rollback to old app.
5. Do **not** bump `FBW_SAVE_VER` (C) for this change.

### 6.4 Deterministic run seeding
- Today world seeds are mostly fixed: tutorial frame seed `0x5841525f54555430` (`init_new_game:3874`), child seeds `hash_block_seed(parent, bx,by,bz,depth+1)` (`resolve_child_frame_seed:1415-1419`), special-cased tutorial on `parent_depth == -1` (`:1416-1417`), and `ensure_neg_frame_seed` uses constant `0x4642575f584152` (`:879`). `st.rng` is seeded once in `fbw_mobile_enter:866` from `fbw_now_ms()` and drives spawn/loot/arcade rolls; `st.rng` is saved/restored (`:448, :666`). Preview determinism comes from `--time-ms` feeding the mock `fbw_now_ms` (`headless.c:745-746`).
- For seeded runs: derive `run_seed` from `fbw_now_ms()` (existing extern; no C change) or a persistent counter (`meta_runs` + `run_id` mixed with `splitmix64`), store it in `run_seed`. In `init_new_game`, when `run_seed != 0`, use `tutorial_seed = hash_block_seed(run_seed, 8, 7, 8, 0)` (or XOR) for the frame-0 seed and replace the hard-coded `resolve_child_frame_seed` branch with the run-derived tutorial seed so non-Tutorial biomes vary too. Seed `st.rng = splitmix64(run_seed ^ 0x9e3779b97f4a7c15)` in `begin_new_run` **instead of** `fbw_mobile_enter:866` (note `init_new_game` currently doesn't touch `rng`; move seeding so restarts get a fresh stream). Keep `run_seed == 0` meaning legacy fixed world for tests.
- Determinism caveat: real frame `dt_ms` is clamped wall-clock (`fbw_mobile.goose:1810-1814`), so cross-device replay requires fixed-step simulation; within the preview (`--dt` fixed, mock clock) a seed is reproducible. Loading also calls `load_current_chunk()` after restoring `rng`, so avoid relying on exact post-load RNG sequence, or snapshot `rng` after `load_current_chunk()`.

### 6.5 Hooks for reward granting, death, victory
- Reward throttles/routing: `award_xp` (`fbw_core.goose:1310`) — add meta essence (`meta_essence += amount / 4`) here; `award_trophy_id` (`:761`) — mirror `meta_unlock_mask` and fix K-rescue collision by using a distinct tid (e.g. 8) in both `:5942` and `:6544` instead of `award_trophy(64, ...)`; `add_gold` (`:1300`) — accumulate `run_gold_earned`/`meta_total_gold`; `damage_entity` kill block (`:4691-4741`) — boss flags are already here; `break_block_at` (`:4571`).
- Death: in `respawn_at_tutorial_preserving_progress` (`:3990`) set `meta_deaths = meta_deaths + 1`, update `meta_best_depth/level`, set `run_status = 3` on Icarus, set `autosave_dirty = 1` in the Icarus branch before returning, and (optionally) grant meta currency from `score_xp` before `init_new_game()` wipes it.
- Victory: factor the duplicated K-rescue blocks (`use_nearest:5934-5945`, `step_simulation:6534-6548`) into one helper in `fbw_core.goose` that sets `run_status = 2`, `meta_wins += 1`, `meta_best_*`, grants the 500g/trophy, and sets `screen = SCREEN_VICTORY`; set `autosave_dirty = 1`.
- Run end/start settlement: hook `begin_new_run` at `fbw_mobile.goose:2902` (victory new run), `:3025` (pause restart), `:2917` (mode toggle — consider not resetting the run on a mode toggle, or label it clearly), `:878` (fresh), and `fbw_reset_save:848`. Save meta in the same `fbw_save_game()` call (already automatic once section 11 exists).
- UI: pause modal has fixed y-bands computed from `my`/`mh` in `draw_mobile_modal:2679-2743` and `handle_modal_tap:2904-3047`; adding rows requires shifting both in lockstep. All drawing uses existing `fbw_box`/`fbw_text`/`draw_modal_*` (no new externs).

### 6.6 Test plan with the preview tool (no app build needed)
- Build/typecheck first: `goose check src/calc_main.goose` then `tools/fbw_preview/fbw_preview.sh --build-only`. The preview rebuilds when `src/fbw_core.goose`, `src/fbw_mobile.goose`, `src/fbw_bridge.goose`, `src/calc_bridge.goose` mtime changes (`fbw_preview.sh:31-36`).
- Fresh save + reload round-trip at 1280x720 (script saves via pause "RESUME GAME" row at `my=70`, row `my+44..78` → y≈131, x=640):
  ```bash
  printf 'screen 5\ntick 1\ntap 640 131\ntick 2\nstate\n' > /tmp/fbw_save.scn
  tools/fbw_preview/fbw_preview.sh --save /tmp/fbw_v4.bin --script /tmp/fbw_save.scn
  tools/fbw_preview/fbw_preview.sh --load /tmp/fbw_v4.bin --frames 4 --time-ms 0 --quiet   # state on stderr
  ```
  With `--save` omitted, commit is a no-op (`headless.c:242`), so always pass `--save` when testing persistence; pass `--load` only on the first enter (it is read in `fbw_mobile_enter`).
- Migration checks: keep a pre-change V3 file, load it with the new build and assert state + defaults (`--load old.bin --save roundtrip.bin`), then load `roundtrip.bin` in an old build if available to confirm the documented downgrade behavior. Use `tools/fbw_preview/headless.c`'s mock clock `--time-ms` and `--dt 16` for deterministic RNG assertions; `state` prints screen/biome/depth/pose/yaw/pitch/hp/time (`headless.c:608-615`).
- Validate size budget without instrumentation: inspect file size `(16 + 4*count)`; write a zero/small check for `count <= 65536 - estimated_new_section` and add a Goose-side payload counter guard in `fbw_save_game` (wrap a count variable around every `fbw_save_push_i32` or at minimum assert section sizes before commit) since C `fbw_save_push_i32` is void.
- Because modifying tests may touch `tools/fbw_preview/headless.c` (user work), prefer scripts/scenario files in a scratch dir (`/data/data/com.termux/files/usr/tmp/...`) rather than editing `tools/` unless the user approves.

---

### Summary of highest-value fixes
1. Fix trophy tid 6 collision (`award_trophy(64, ...)` at `fbw_core.goose:5942, 6544`).
2. Detect/guard save overflow at `FBW_SAVE_CAP=65536` (unbounded `marker_frames_len` + deep stacks can truncate silently).
3. Make `autosave_dirty=1` for Icarus permadeath, tome first-read, arcade rewards, K rescue.
4. Add explicit V4 payload section for run/meta fields; keep `FBW_SAVE_VER=1` and append-only ordering; make `init_new_game` run-only and add `init_meta_defaults`/`begin_new_run`; reset mutators/Icarus/`arcade_best` in `fbw_reset_save` if intended.
5. Do not add new C externs; if unavoidable, add stubs to both `main.c` and `tools/fbw_preview/headless.c` (preview links no `main.c`).
