# Roguelite Implementation Contract (internal)

All coding agents must follow `docs/research/05-goose-architecture-guidelines.md`
and this contract. Names/signatures/fields here are frozen so parallel work in
`fbw_core.goose` and `fbw_mobile.goose` links cleanly.

## Ownership

- Core work edits ONLY `src/fbw_core.goose` (+ may add tests to `tools/fbw_test/fbw_tests.goose`).
- Mobile work edits ONLY `src/fbw_mobile.goose` (+ preview scenarios if needed).
- No source edits to `main.c`, `fbw_gl.c`, `calc_*.goose`, generated `calc_main.*`.
- No new `extern fn`, no new modules, no new block/entity IDs, no new exports.
- Every new hook in core must be guarded (`if st.run_active != 0` or a helper that is identity when no relic) so freeplay behaves identically.

## 1. Constants (add to `fbw_core.goose`)

Screens (after `SCREEN_ARCADE = 15`):
```
const SCREEN_RUN_SUMMARY: i32 = 16;
const SCREEN_RELIC: i32 = 17;
const SCREEN_RUN_MAP: i32 = 18;
const SCREEN_META: i32 = 19;
const SCREEN_RUN_CONFIRM: i32 = 20;
```

Run/objective/ring:
```
const RUN_FLOOR_COUNT: i32 = 12;
const RUN_STATUS_NONE: i32 = 0;
const RUN_STATUS_ACTIVE: i32 = 1;
const RUN_STATUS_VICTORY: i32 = 2;
const RUN_STATUS_DEAD: i32 = 3;
const RUN_END_NONE: i32 = 0;
const RUN_END_DEATH: i32 = 1;
const RUN_END_EXTRACT: i32 = 2;
const RUN_END_VICTORY: i32 = 3;
const RUN_END_ABANDON: i32 = 4;
const RUN_CAUSE_UNKNOWN: i32 = 0;
const RUN_CAUSE_ENEMY: i32 = 1;
const RUN_CAUSE_HAZARD: i32 = 2;
const RUN_CAUSE_SELF: i32 = 3;
const RUN_CAUSE_BOSS: i32 = 4;
const RUN_CAUSE_ABANDON: i32 = 5;
const OBJ_NONE: i32 = 0;
const OBJ_PURGE: i32 = 1;
const OBJ_HIVE: i32 = 2;
const OBJ_VAULT: i32 = 3;
const OBJ_TRIAL: i32 = 4;
const OBJ_SHRINE: i32 = 5;
const OBJ_BOSS: i32 = 6;
const OBJ_CAMP: i32 = 7;
const RING_OPT_NEXT: i32 = 0;
const RING_OPT_SIDE: i32 = 1;
const RING_OPT_DIVE: i32 = 2;
const RING_OPT_DANGER: i32 = 3;
const OFFER_NONE: i32 = 0;
const OFFER_SHRINE: i32 = 1;
const OFFER_BOSS: i32 = 2;
const OFFER_SHOP: i32 = 3;
const OFFER_TOME: i32 = 4;
const OFFER_ARCADE: i32 = 5;
```
Reserved `cleared_masks` slots (existing biomes use 0..15):
```
const RUN_SLOT_OBJ_BASE: i32 = 16; // 16..21 objective enemies (6)
const RUN_SLOT_BOSS: i32 = 22;
const RUN_SLOT_POI_BASE: i32 = 23; // 23..28 POI entities
const RUN_SLOT_KEY: i32 = 30;
```
Relics: `const RELIC_COUNT: i32 = 26; const RELIC_SLOTS: i32 = 32;` IDs 1..26 with names in design report §3.2 in order:
1 SHRINKERS_DIVIDEND(C), 2 GROWERS_REBATE(C), 3 RECURSION_ENGINE(R), 4 DEPTH_CHARGE(C),
5 CRYO_FRACTAL(R), 6 DARK_MATTER_BATTERY(R), 7 MARKER_BEACON(C), 8 EVENT_HORIZON(L),
9 CHUNK_CARTOGRAPHER(C), 10 SPAWNER_PARASITE(R), 11 KEYSMITH(C), 12 TOMEWORM(R),
13 ARCADE_TOKEN(C), 14 GLASS_CANNON(X), 15 IRON_HIDE(C), 16 VAMPIRIC_NANITES(R),
17 OVERCLOCK(R), 18 SCAVENGER(C), 19 FRACTAL_ECHO(R), 20 SINGULARITY_SHARD(L),
21 COLD_EQUATIONS(R), 22 POISON_GARDEN(R), 23 RAILGUN_RECURSION(C), 24 NUKE_EATER(L),
25 GRAVITY_WELL(C), 26 ICARUS_FEATHER(L).
Rarity constants: `RARITY_COMMON=0, RARITY_RARE=1, RARITY_LEGENDARY=2, RARITY_CORRUPTED=3`.
Curses 1..6: `CURSE_EXPOSED_CORE=1, CURSE_AMMO_DROUGHT=2, CURSE_HOLLOW_WORLD=3, CURSE_GREED_SPIRAL=4, CURSE_FRACTAL_STATIC=5, CURSE_BOSS_ENRAGE=6`.
Evolution bits (bit index 0..7): 1 plasma storm,2 prism array,3 singularity lance,4 hive cannon,5 clean nuke,6 quasar heart,7 siege cannon,8 recursive rocket. Synergy bits 1..5.
Meta unlock ids 0..9: `META_UNLOCK_SECOND_WIND=0` (150g dust), `WEAPON_CRATE=1` (100), `RELIC_POOL_I=2` (120), `RELIC_POOL_II=3` (250), `LOADOUT_CHOICE=4` (200), `DEEP_POCKETS=5` (300), `ASCENSION=6` (500), `CODEX_SCANNER=7` (80), `PATHFINDER=8` (180), `ICARUS_MASTERY=9` (400).

## 2. Structs & state fields (append to `fbw_core.goose`)

```
struct RunFloor {
    biome: i32,
    objective: i32,
    flags: i32,
    opt_biome: i32[3],
    opt_kind: i32[3],
}
```
Append to `fbw_state` (end of struct, after `autosave_dirty`; exact names):
```
    // --- Roguelite run state ---
    run_active: i32, run_status: i32, run_id: i32, run_floor: i32,
    run_world_depth: i32, run_decor_seed: u64, run_decor_valid: i32,
    run_seed: u64, run_rng: u64, run_started_ms: i64, run_ms: i64,
    run_kills: i32, run_gold_earned: i32,
    run_objective: i32, run_objective_done: i32, run_objective_timer_ms: i32,
    run_target: i32, run_obj_count: i32, run_obj_pos: i32[18],
    run_pending_steps: i32, run_pending_option: i32, run_pending_ring: i32,
    run_overdrive: i32, run_camp_used: i32, run_vault_open: i32, run_trial_kills: i32,
    run_summary_pending: i32, run_end_kind: i32, run_end_cause: i32,
    run_dust_gain: i32, run_dust_gold: i32, run_dust_floor: i32,
    run_saved_mut_valid: i32, run_saved_genesis: i32, run_saved_shrink_any: i32,
    run_saved_double: i32, run_saved_nosingle: i32, run_saved_infmark: i32,
    run_plan: RunFloor[RUN_FLOOR_COUNT],
    run_relics: i32[RELIC_SLOTS], run_relic_mask: u32, run_evo_mask: u32,
    run_curse_mask: u32, run_boon_mask: u32, run_boon_val: i32, run_synergy_mask: u32,
    run_offer_relic: i32[3], run_offer_rarity: i32[3], run_offer_curse: i32,
    run_offer_ctx: i32, run_offer_count: i32, run_shop_page: i32,
    run_reroll_count: i32, run_pending_offer: i32,
    run_dmg_pct: i32, run_rate_pct: i32, run_speed_pct: i32, run_gold_pct: i32,
    run_dust_pct: i32, run_luck: i32, run_def_pct: i32, run_hp_bonus: i32,
    run_armor_bonus: i32, run_lifesteal_pct: i32, run_crit_pct: i32,
    run_freeze_pct: i32, run_frozen_dmg_pct: i32, run_aoe_pct: i32,
    run_price_pct: i32, run_xp_pct: i32, run_ammo_regen_pct: i32, run_ammo_cost_pct: i32,
    run_revive: i32, run_heal_pct: i32, run_drop_pct: i32,
    run_enemy_hp_pct: i32, run_enemy_dmg_pct: i32, run_boss_hp_pct: i32, run_boss_dmg_pct: i32,
    run_relic_drop_bonus: i32, run_nuke_self_safe: i32,
    run_hp_applied: i32, run_shot_counter: i32, run_invuln_ms: i32,
    run_lifesteal_acc: i32, run_lifesteal_ms: i32, run_dm_regen_ms: i32,
    run_arcade_rewarded: i32, run_overdrive_used: i32,
    run_ring_prompt: u8[128], run_ring_prompt_len: i32,
    // --- Meta progression ---
    meta_inited: i32, meta_dust: i32, meta_runs: i32, meta_wins: i32, meta_deaths: i32,
    meta_best_floor: i32, meta_best_time_ms: i64, meta_best_level: i32, meta_total_gold: i32,
    meta_ascension: i32, meta_ascension_max: i32, meta_start_weapon: i32,
    meta_unlock_mask: u32, meta_relic_mask: u32, meta_bestiary_mask: u64,
    meta_lb_floor: i32[5], meta_lb_dust: i32[5], meta_lb_level: i32[5],
    // --- Bugfix separate accumulator ---
    overheal_accum_ms: i32,
```

## 3. Core function contract

All functions in `fbw_core.goose` unless noted; mobile calls these exact names.

### Lifecycle / meta (Core-Foundation agent implements now)
- `fn init_meta_defaults()` — sets meta defaults (`meta_inited=1`, `meta_best_level=1`, others 0). Must be idempotent/reset-all.
- `fn init_new_game()` — keep all existing freeplay behavior EXCEPT: reset all `run_*` fields to inactive defaults (call `run_reset_state()`); preserve all `meta_*`; fix Icarus bug? Keep behavior same otherwise. Add `overheal_accum_ms=0`. Also dirty handling: leave existing `autosave_dirty=0` at end.
- `fn run_reset_state()` — zero/reset run fields only (not meta, not settings, not existing freeplay fields managed by init_new_game).
- `fn begin_new_run(seed: u64)` — calls `init_new_game()`, sets run fields active, saves pending mutation of settings: store current `genesis_mode, shrink_any, mut_double_monsters, mut_no_singleton, mut_inf_markers` into `run_saved_*` and `run_saved_mut_valid=1`, then temporarily force them 0; sets `run_active=1, run_status=RUN_STATUS_ACTIVE, run_id += 1, run_floor=1, run_seed=(seed==0 ? derived nonzero : seed), run_rng=splitmix64(run_seed ^ 0x52554e21...), run_started_ms=play_ms, run_ms=0`; `meta_runs += 1`; applies meta unlocks (see §5); calls `run_generate_plan()`, `run_recompute_stats()`; enters floor 1 frame and loads chunk (`run_enter_floor(1)`); sets message.
- `fn run_start(seed: u64)` — alias of `begin_new_run(seed)` (public entry called by mobile). Do NOT auto-save inside (mobile caller saves).
- `fn run_generate_plan()` — deterministic from `run_seed` only (no st.rng/wall clock) via splitmix64 chain; fills 12 RunFloors.
- `fn run_enter_floor(floor: i32)` — sets frame at depth `floor` from current parent/root using existing seed helpers (deterministic from `run_seed` + floor), sets `run_floor=floor`, `run_world_depth=st.depth`, `run_decor_valid=0`, clears per-floor transient fields, then `load_current_chunk()` (decoration runs in chunk-loaded hook). Initial run entry: build frame 1 from frame 0 via `resolve_child_frame_seed(root_seed, 0, 8, 2, 9, BLK_BLACK_CUBE)` style, set_frame(1, ...), set depth=1, player pos `(8.5, 3.2, 5.2)` yaw HALF_PI pitch -0.04.
- `fn run_request_extract()` — if not active or objective not done: status msg "Exit sealed — finish objective!" (or return to PLAY if confirm); else set `st.screen = SCREEN_RUN_CONFIRM`, `st.run_extract_mode?` use `run_end_kind`? Keep `st.screen=SCREEN_RUN_CONFIRM`.
- `fn run_cancel_confirm()` — `st.screen = SCREEN_PLAY`.
- `fn run_do_extract()` — ends active run via `run_finish(RUN_END_EXTRACT or RUN_END_VICTORY if floor>=12, cause unknown)`; if floor>=12 objective done -> victory else extract. Must only end if run_active != 0; sets summary fields, dust, meta, restores saved mutators, `run_active=0`, `run_summary_pending=1`, `screen=SCREEN_RUN_SUMMARY`, `autosave_dirty=1`.
- `fn run_abandon()` — ends run with RUN_END_ABANDON (same banking? death-like: normal death dust formula; no win).
- `fn run_return_freeplay()` — restores saved mutators (if valid), clears summary pending, sets `screen=SCREEN_PLAY`, calls `init_new_game()` (meta preserved), dirty=0, message.
- `fn run_finish(kind: i32, cause: i32)` — internal settlement: compute dust (see §5), update meta stats/leaderboard/bestiary, set summary fields, set status; restore settings.
- `fn run_meta_unlocked(id: i32) -> i32`, `fn run_meta_buy(id: i32) -> i32` (1 success, 0 fail; deducts `meta_dust`; sets bit; saves via caller dirty), `fn run_meta_unlock_name(id) -> const u8[:]`, `run_meta_unlock_desc(id) -> const u8[:]`, `run_meta_unlock_cost(id) -> i32`, `fn run_meta_cycle_ascension()` (cycles stored `meta_ascension` 0..meta_ascension_max if unlocked), `fn run_meta_cycle_start_weapon()` (only if Loadout Choice unlocked; cycles unlocked weapon choices? simple cycle among 0..9 of unlocked or 0..3 with guard; store meta_start_weapon).
- `fn run_recompute_stats()` — recompute all `run_*_pct`/bonuses from relics + curses + ascension + meta unlocks; apply `run_hp_applied` delta to `st.max_hp`/refresh_derived; compute evolutions/synergies masks; clamp values. Must be idempotent.
- `fn run_add_relic(id: i32)` — increments `run_relics[id]` up to stack cap (C 3, R 2, L/X 1), sets mask, queue sound, calls `run_recompute_stats()`.
- `fn run_has_relic(id: i32) -> i32`, `fn run_has_curse(id: i32) -> i32`, `fn run_has_evo(bit: i32) -> i32` (bit is 1-based mask bit? use 0-based index param: check `(run_evo_mask & (1<<bit)) != 0`), `fn run_has_synergy(bit0: i32) -> i32`.
- Relic/meta text: `fn run_relic_name(id: i32) -> const u8[:]`, `fn run_relic_desc(id: i32) -> const u8[:]`, `fn run_relic_rarity(id: i32) -> i32`, `fn run_rarity_name(r: i32) -> const u8[:]`, `fn run_curse_name(id: i32) -> const u8[:]`, `fn run_objective_name(obj: i32) -> const u8[:]`.
- Offer flow: `fn run_open_relic_offer(ctx: i32)` — rolls 3 offers (or `3 + run_relic_drop_bonus` capped 3? keep 3 offers always; bonus adds rarity shift) into `run_offer_relic/rarity`, sets `run_offer_ctx`, `run_offer_curse` (a curse id if ctx on danger etc? for altar: random curse id for curse-pick option), clears `run_offer_count`, sets `screen=SCREEN_RELIC`, queue sfx. Pool rules: base pool 1..8; `meta_unlock_mask` bit RELIC_POOL_I adds 9..14; RELIC_POOL_II adds 15..20; 21..26 appear in pool if RELIC_POOL_II unlocked OR pool all unlocked? Simpler: pools: base 1..8 + (bit2 ? 9..14) + (bit3 ? 15..26). Rarity roll weights base 60/30/9/1 shifted by `run_luck` (add `run_luck` to rare/legendary weights). `run_offer_relic[0..2]`; no duplicate ids if possible. `run_offer_curse` = deterministic random curse id 1..6.
- `fn run_relic_take(idx: i32) -> i32` — if idx 0..2: take offered relic via `run_add_relic`, close modal to SCREEN_PLAY (or resume prior screen? always PLAY), msg, dirty, return 1; return 0 invalid. (If offer pending after boss, taking/skipping unlocks exits and returns PLAY.)
- `fn run_relic_take_curse() -> i32` — take offered curse + a legendary relic: add `run_offer_curse` via `run_add_curse`, add a random legendary from pool (or first legendary in pool), close to PLAY; return 1.
- `fn run_relic_skip() -> i32` — close offer; if context SHRINE or SHOP and skip gives +25 gold for SHRINE; set screen PLAY; return 1.
- `fn run_relic_reroll() -> i32` — cost 60 gold (scaled by price), rerolls offers, increments `run_reroll_count`, returns 1 if paid; else message.
- `fn run_add_curse(id: i32)` — sets bit, calls recompute, msg.
- `fn run_price(base: i32) -> i32` — scaled price: base * (100 + run_price_pct + floor scaling + ascension) /100 rounded to 5; if not run_active returns base. Floor scaling: `run_price_pct` derived includes `15*(floor-1)` when run active? Keep recompute adds 15*(floor-1) + ascensionA2 15 + curse/relic modifiers. Return clamp >=5 and multiple of 5.
- `fn run_update_ring_prompt()` — fills `run_ring_prompt` / `_len` based on near ring kind & objective done (strings: `GREEN: DESCEND -> <biome>`, `PINK: DEEP DIVE (+2)`, `DANGER: OVERLOAD (+curse)`, `RED: SURFACE & BANK`, or `Finish objective to unlock exits`).

### Director / simulation (Core-Director agent implements/finishes)
- `fn run_on_chunk_loaded()` — called at end of `load_current_chunk_impl` (after base population) and after run_enter_floor's load; if `run_active==0` return. Detect floor advance when `st.depth != run_world_depth` (delta>0): advance floor by pending steps or delta, clamp to 12, set overdrive if clamped past 12; apply option (danger adds curse; side/camp; dive); reset per-floor fields; set `run_world_depth`, invalidate decor. If `run_decor_valid==0 || run_decor_seed != cur_seed()`: decorate blocks + set decor valid/seed. Then always spawn floor entities/rings (deterministic via `cur_seed()` / fixed positions; cleared slots respected).
- `fn run_decorate_floor()` and `fn run_spawn_floor_entities()` — pure helper functions.
- `fn run_apply_option(opt: i32)` — side (heal/gold or force camp next? keep: +20 gold, +bonus reward), dive (rare offer timer? mark `run_overdrive` +? Keep dive adds `run_overdrive=1`? Design: pink deep dive +2 floors and rarer relic offer; since floor already stepped +2, next offer gets luck bonus via `run_luck += 20`), danger adds random curse + +luck/dust.
- `fn run_check_objective()` / `fn run_objective_complete()` — updates completion checks each tick: PURGE/BOSS cleared slots; HIVE check `get_block` at positions; VAULT locked door; TRIAL timer; SHRINE handled by interaction (altar block pos use `BLK_TOME` intercepted in use_nearest); CAMP done on decorate. On complete: set done=1, msg, heal 10% max hp (`run_heal_pct`), refill 25% max ammo for unlocked weapons, `award_xp`? clear wave guard, if OBJ_BOSS open relic offer (OFFER_BOSS) after setting message (and maybe grant gold), unlock exits; dirty.
- `fn run_tick(dt_ms: i32)` — called near top of `step_simulation` when active: `run_ms += dt_ms`; decrement objective timer (TRIAL spawns waves with slots); camp/danger checks; boss phase? tick DM battery regen (`run_dm_regen_ms`); decrement `run_invuln_ms`; update objective; update ring prompt; if pending offer and screen==PLAY? open; autosave dirty occasionally maybe every 15s? existing autosave handles via changes; set dirty occasionally? no.
- Hooks:
  - `load_current_chunk_impl` end → `if st.run_active != 0 { run_on_chunk_loaded(); }`
  - `step_simulation`: call `if st.run_active != 0 { run_tick(dt_ms); }` after timers/anim update (before/after guard; ensure screen PLAY; run_tick early while screen PLAY only because step already guards). Add relic hooks in regen/plasma/ammo logic where specified.
  - `grow_out_axis` top: if run_active → `run_request_extract(); return;`
  - `grow_in_place` will call grow_out_axis → intercepted.
  - `use_nearest`:
    - Friend K rescue: in run mode? If run_active, perhaps disable freeplay K rescue (run has own victory); ignore or show "Defeat floor 12 boss". Simplest guard: if run_active != 0 and Friend K: message and return.
    - Rings: when run_active and ring: compute option from ring kind (GREEN/RED? Red ring in run = extract → `run_request_extract()`; BLUE side; PINK dive; DANGER danger). Before shrink: if objective not done message "Exit sealed — finish objective!"; else if red → extract confirm; else set `run_pending_steps` (green/blue 1, pink/danger 2) and `run_pending_option` and call shrink_into_ex with same steps; note objective completion unlocks rings (rings still spawn regardless). `run_ring_option_for_kind(k) -> i32`.
    - Door: if run_active && VAULT objective and block pos matches run_obj_pos[0..2] -> if keys>0 or Keysmith free (deterministic? use run_rng %4==0) unlock: set air+delta, call run_objective_complete? (check tick will catch; call run_check_objective directly).
    - Tome/altar: if run_active && run_objective==OBJ_SHRINE && block matches run_obj_pos[0..2] && objective not done: clear block+delta, mark objective done via helper, open `run_open_relic_offer(OFFER_SHRINE)`, return. Else normal tome.
    - Locked door free chance for Keysmith.
  - `damage_player`: incoming relic/ascension def reduction: `dmg_in = dmg_in * (100 - run_def_pct)/100` clamp >=1? if run_active; invuln ignore if run_invuln_ms>0; revive check on hp<=0 in run_active when run_revive>0: consume, hp=1, run_invuln_ms=2000, flash, msg, return; otherwise death in run: call `run_finish(RUN_END_DEATH, cause)`? damage_player doesn't know cause; add `run_last_cause`? Set default RUN_CAUSE_ENEMY; caller hazards can pass? We can add optional param? Changing signature breaks many calls. Add global helper `run_on_player_death(cause)` and have hazard call set? Simpler detect cause from hazard block? Treat all as ENEMY except if `st.hazard_cd_ms`? Use `RUN_CAUSE_ENEMY` default; in step hazard before damage_player set `st.run_end_cause = RUN_CAUSE_HAZARD`? Add field? We didn't include `run_last_cause`; use `run_end_cause` set before calls. Self damage paths in fire_weapon could set cause self. We'll implement default enemy; set in hazard block before `damage_player`; fire_weapon self-damage sites set cause self; boss hit set cause boss. In damage_player when hp<=0 & run_active: `run_finish(RUN_END_DEATH, chosen cause)`, `st.hp=1`? summary screen; `screen=SCREEN_RUN_SUMMARY`; don't call respawn. For Icarus mode, run_finish handles dust full. Freeplay unchanged.
  - `damage_entity(idx, dmg, stun_ms)`: outgoing modifiers: base `dmg = dmg * (100 + run_dmg_pct + conditional relics + crit)/100`; if target frozen add `run_frozen_dmg_pct`; boss bonus `run_boss_dmg_pct`; lifesteal heal; Elite/boss kills: if OBJ clear etc; also record `run_kills` on kill (increment in kill branch); drop gold factor: gold spawns handled elsewhere? `add_gold` hooks run_gold_pct and run_gold_earned tracking. `add_gold(amount)` apply multiplier? Be careful freeplay uses add_gold; in run mode gold gains (pickups etc) should apply gold_pct; implement inside add_gold when run_active and amount>0: effective = amount*(100+run_gold_pct)/100; also `st.run_gold_earned += effective`. Note direct `st.gold = ...` writes in station purchases negative subtracts shouldn't count (handler subtracts directly, fine). Starting gold not counted. Sell uses add_gold → counts as earned (ok). Break_block direct add_gold works.
  - `award_xp(amount)`: in run_active multiply by (100+run_xp_pct)/100; cap `level` at 20 in run mode; excess XP converted to gold (award_xp if level >=20: convert amount to gold? implement: if run_active && level>=20 { add_gold(amount/10); return; }). Level up in run: keep existing (+1 dmg_lvl, +20 max_hp, +1 hp_regen) but max_hp bonus interacts with run_hp_applied: incremental max_hp +=20 stays; recompute stats adds delta relative applied only. Good.
  - `fire_weapon`: rate multiplier: cooldown after firing currently `st.fire_cd_ms = ...`; simplest wrap at function end? There are many setting sites. Add helper `run_adjust_cooldown(ms)`? Better modify each `st.fire_cd_ms = value` via search/replace to `st.fire_cd_ms = run_mod_fire_cd(value)` where `run_mod_fire_cd(ms)` = ms * 100 / (100+rate_pct) clamp >=10. Also ammo cost: subtract amount * (100+ammo_cost_pct)/100. Many call sites. Agent can implement in key places or wrap at top of fire_weapon? Fire cooldown set in many branches; can apply at end? fire_weapon has returns early? Could add at end of function? Many branches `return`? Need inspect. Alternative: in step_simulation cooldown tick scaling doesn't help. Agent should patch relevant sites carefully. For each mode, `st.fire_cd_ms = ...`; use helper call. Ammo cost: subtract lines. Also Dark Hole quasar duration + Event Horizon +10s; Nuke self-damage skip if run_nuke_self_safe; Overclock ammo cost; Railgun recursion refund; evolutions light effects.
  - `spawn_shot`? Enemy projectile damage scaling: in `fire_weapon` enemy shots? Enemy shots created in `step_simulation` around line 6703/6709 as shot dmg `6+depth*2+...`; apply `run_mod_enemy_dmg(base)` there. Normalize enemy HP in director: scan entities after base pop, for enemies with slot < 16 (base enemies) or all enemies adjust hp based on target base? Director runs after base pop: set base normal enemy hp = scaled `(26 + 9*floor) * (100+run_enemy_hp_pct)/100`, boss hp = floor boss table * (100+run_boss_hp_pct)/100. But `run_spawn_floor_entities` also spawns objective enemies with desired HP; ensure rebalance runs before/only on base enemies (slots < 16) and then objective spawns custom hp. Boss from base skipped in run mode; director boss spawns own scaled HP already.
  - `explosion_at`: radius scaling for Dark Hole with `run_aoe_pct`; Collapse synergy execute; Clean Nuke etc.
  - `break_block_at`: Spawner Parasite / Bloom / Keystone drops; maybe damage_block_at topa.
  - `handle_buy_action`, `handle_sell_action`, `handle_black_market_action`, `handle_upgrade_action`: scale prices via `run_price(base)` and message/price checks; upgrade station choices existing. Keep gold flow.
  - `drop_marker`: costs: Marker Beacon → 0; Fractal Static curse → double cost; set dirty (already). `warp_to_marker`: if run_active block with message.
  - `trigger_telekinesis`: Gravity Well cooldown halved and pulled enemies take 20 dmg (apply on enemies in range with LOS).
  - `handle_arcade_tap`: Arcade Token +5 gold; reward at 600 → offer (set pending? open via `run_open_relic_offer(OFFER_ARCADE)` only if not arcade active? Can't while screen arcade? Mobile tick only runs arcade timer outside play; allowing screen change from arcade tap maybe works—but risky for modal flow; simpler: set `run_pending_offer=OFFER_ARCADE`, and in mobile close arcade? Hmm mobile handles modal screen; core creates pending; mobile tick when screen==SCREEN_ARCADE and run_pending_offer !=0? Could have mobiles handled. Simpler: Arcade Token first score>=600 grants `award_xp(150)` + add_gold(60) and sets `run_arcade_rewarded=1`; no modal. Document as simplification. Acceptable? Plan says grants relic offer; tests might expect offer. Let's actually call `run_open_relic_offer(OFFER_ARCADE)` when run_arcade_rewarded==0 && score>=600? That would switch screen to relic mid-arcade; could be okay; arcade_active remains? Set arcade_active=0. Fine.
  - `step_simulation` hazards/quicksand set cause; plasma regen/ammo; relic hooks: Dark Matter Battery regen, lifesteal caps, etc.
  - Boss completion/victory: `damage_entity` boss kill marks cleared slot 22; `run_check_objective` catches next tick (within same tick run_tick ran before entity update; completion happens next tick; acceptable). For floor 12, we want victory summary only via extract confirm after objective done; fine.
  - `use_nearest` ring / altar / door hooks above.
  - `check_touch_special_block` upgrade block pickup + relic? fine.
  - `damage_block_at` spawner? handled in break.
  - First-run auto-save: not core.

### Determinism / balance specifics
- Floor plan: 3 strata 4 floors each, biome pools:
  - stratum I floors 1-4: [YingForest, WhiteFlower, YellowFlower, Mylantis, NoobFlower, BotanyLab]
  - stratum II floors 5-8: [IceWorld, DesertWorld, BlackCube, YingLibrary, BetaCube, RedCaves, I1Lighthouse, I2Mountains, Burlington, I3Roots]
  - stratum III floors 9-12: [PurpleHouse, Singleton, Arcade, SolarSystem, InnerCore, TON618, InnerCore] (avoid no singleton mutator since forced).
- Objectives by floor: 1 Purge/Hive, 2 Purge/Hive, 3 Vault/Trial, 4 Boss, 5 Purge/Hive/Trial, 6 Purge/Hive/Trial, 7 Vault/Shrine, 8 Boss, 9 Shrine/Trial/Purge, 10 Shrine/Trial/Purge, 11 Shrine/Trial/Purge, 12 Boss. Camp maybe on side option floors (ring opt_side). Side option: opt_kind = side; use plan's opts: for each floor generate 3 options: option 0 NEXT, option 1 SIDE with biome = CAMP? We represent biome for side ring target perhaps same/alternate; Ring spawn: 3 rings: green (next floor biome), blue side (camp/shop; target_biome = current biome?; use option=1), pink dive (+2, next+2 biome or current; option=2). Danger ring optional 4th if floor>=3 and luck? design 2-3 exits. Keep 3 rings: green(next), blue(side), pink(dive) for normal floors; on floor 12 only red? Green maybe? After floor 11 next floor 12 pink? For floor >=11 pink becomes green (dive capped to floor 12). Ring option handling: in `run_spawn_floor_entities`, spawn three rings with kinds: green target next floor biome OR if objective not done still spawn; blue with target_biome current; pink if floor < 11 else green duplicate? Use pink only if floor <= 10; otherwise 2 rings green/blue. Danger ring: maybe replace blue on later floors with DANGER ring if floor>=5 (chance deterministic); implement option 3 ring kind danger when floor >=6; use option codes consistent. In `use_nearest` determine option by kind: green=0, blue=1, pink=2, danger=3. For floor, map option to pending_steps: 0→+1, 1→+1 (side biome? we don't branch to separate graph; SIDE = camp floor? Could set target biome to current and option_side; docs say side branch/camp; implement side as extra reward option: next floor still increments floor, gives +25 gold and heal 15%? Or side=shop/camp: spawn option as ring blue that transitions to same next floor but with `run_pending_option=1` granting bonus (heal/gold) and preserving objective? Good enough forward-only.) 2→+2 (dive), 3→+2 danger + random curse. Use plan.opt_biome[option] for target_biome if >=0 else biome pool next. Generate plan fields accordingly.
- Boss table floor 4 Guardian 420, floor 8 Guardian 700, floor 12 Singularity 1100 (TON618 if ascension>=5 but max ascension 3 per scope; skip TON618). Normal enemy hp `26 + 9*run_floor`; objective enemies use this hp; base biome enemies rebalanced to this too (keep their kind/abilities); damage `6+run_floor` for melee/enemy shot (replacing depth scaling).
- Rewards: clear floor: heal 10% max hp, refill 25% max ammo all unlocked; gold clear bonus 30/40/55/60/70/80/120 by floor? design table: floors 1-2 30, 3 40, 4 60, 5-6 45, 7 55, 8 80, 9-11 70, 12 120. Grant on objective complete? Clear reward should be once per floor; store `run_floor_rewarded`? use `run_objective_done` transition only triggers once; award gold on complete via add_gold(clear_gold); dirty. Boss XP 500/900/2000 maybe damage_entity base_xp uses normal enemy XP plus depth; for run bosses add explicit bonus in completion? Keep normal XP formula but award_xp run level cap.
- Start run: freeplay `init_new_game` gives 40 gold/level1/plasma only; apply meta unlocks: Weapon Crate unlock Cannon +20 ammo; Loadout Choice start weapon from `meta_start_weapon` if unlocked & unlocked? Set weapon & ammo/unlock for chosen if allowed; Second Wind run_revive +=1.

## 4. Save block (mobile agent implements in `fbw_mobile.goose`)

Constants in mobile:
```
const FW_RUN_BLOCK_MAGIC: i32 = 0x52554E21; // 'RUN!'
const FW_RUN_BLOCK_VER: i32 = 1;
```
At end of `fbw_save_game` after V3 expansion (before commit): push magic, ver, then in exact order:
```
run_active, run_status, run_id, run_floor, run_world_depth, run_decor_valid,
u64 run_decor_seed, u64 run_seed, u64 run_rng, u64 run_started_ms, u64 run_ms,
run_kills, run_gold_earned, run_objective, run_objective_done, run_objective_timer_ms,
run_target, run_obj_count, run_obj_pos[18],
run_pending_steps, run_pending_option, run_pending_ring, run_overdrive, run_camp_used,
run_vault_open, run_trial_kills, run_summary_pending, run_end_kind, run_end_cause,
run_dust_gain, run_dust_gold, run_dust_floor,
run_saved_mut_valid, run_saved_genesis, run_saved_shrink_any, run_saved_double,
run_saved_nosingle, run_saved_infmark,
run_relic_mask(u32 as i32), run_evo_mask, run_curse_mask, run_boon_mask, run_boon_val,
run_synergy_mask, run_offer_ctx, run_offer_count, run_offer_curse, run_shop_page,
run_reroll_count, run_pending_offer,
for 12: biome, objective, flags, opt_biome[3], opt_kind[3],
run_relics[32], run_offer_relic[3], run_offer_rarity[3],
run_dmg_pct, run_rate_pct, run_speed_pct, run_gold_pct, run_dust_pct, run_luck, run_def_pct,
run_hp_bonus, run_armor_bonus, run_lifesteal_pct, run_crit_pct, run_freeze_pct,
run_frozen_dmg_pct, run_aoe_pct, run_price_pct, run_xp_pct, run_ammo_regen_pct,
run_ammo_cost_pct, run_revive, run_heal_pct, run_drop_pct, run_enemy_hp_pct,
run_enemy_dmg_pct, run_boss_hp_pct, run_boss_dmg_pct, run_relic_drop_bonus,
run_nuke_self_safe, run_hp_applied, run_shot_counter, run_arcade_rewarded,
meta_inited, meta_dust, meta_runs, meta_wins, meta_deaths, meta_best_floor,
u64 meta_best_time_ms, meta_best_level, meta_total_gold, meta_ascension,
meta_ascension_max, meta_start_weapon, meta_unlock_mask, meta_relic_mask,
u64 meta_bestiary_mask, meta_lb_floor[5], meta_lb_dust[5], meta_lb_level[5],
run_revives_used   // append-only tail: 283 slots total; older 282-slot blocks load 0
```
`run_revives_used` is appended after the frozen fields so a mid-run reload does not
restore a consumed revive when `run_recompute_stats()` recomputes `run_revive`.
On load, after existing V3 expansion block read (only when magic==V3) before `fbw_load_end()`: pop one i32; if equals `FW_RUN_BLOCK_MAGIC`, pop ver; if ver==1 pop all fields in same order with clamps:
- status 0..3; floor 0..12; booleans to 0/1; counts clamp; enums clamp ranges (objective 0..7, ring option 0..3, offer ctx 0..5, end kind 0..4, cause 0..5, rarity 0..3, relic id 0..26/curse 0..6); masks as i32 cast u32; currencies/gold clamp; timestamps/u64. After pop: clamp hp/max_hp? `run_recompute_stats` would re-add hp delta if `run_hp_applied` loaded; call `refresh_derived()` and clamp hp to max maybe (don't call recompute after load? loaded derived might be stale; call `run_recompute_stats()` after setting `run_hp_applied`? If hp_bonus applied previously included, recompute diff 0; okay call it). Keep `run_pending_offer` and `run_summary_pending`; in `fbw_mobile_enter` after setting screen PLAY, if `run_summary_pending != 0` open SCREEN_RUN_SUMMARY (and clear? keep flag until new run/freeplay). Also if `run_pending_offer != 0 && run_active != 0` maybe open relic offer? not necessary if saved only during modal? screens not saved; run_offer fields loaded but screen resets; if pending_offer non-zero should reopen SCREEN_RELIC via `run_reopen_offer`? Add helper in core or mobile call `run_open...` would reroll. Simpler: core's `run_pending_offer` used only transient; save it and mobile on enter if nonzero set screen SCREEN_RELIC directly (offers saved in block). Good.
- Meta defaults: `fbw_mobile_enter` when uninitialized call `init_meta_defaults()` before `fbw_load_game()`; old V2/V3 saves leave meta defaults. `fbw_reset_save`: call `init_meta_defaults()`, reset icarus/mutators/show_chunk_grid/arcade_best, `init_new_game()` (not begin run); save.
- Freeplay boot load path: `fbw_load_game` calls init_new_game (preserves meta; meta defaults initialized before load). For old save, meta stays defaults.
- Save overflow guard: estimate remaining cap before writing; compute `runblock_slots` constant e.g. calculate; when saving markers limit `mflen` so total estimate ≤ 65500: base estimate:
```
let est = 1 + 8 + 1 + 3*NUM_CTRLS + 12 + 30 + 45 + 2 + 7*(pos_cnt+neg_cnt) + 2 + 7*mflen + 176 + 2 + 3*c_cnt + 2 + 3*d_cnt + 121 + FW_RUN_BLOCK_SLOTS;
```
where `FW_RUN_BLOCK_SLOTS` = exact pushed count. If est > 65500 adjust local `mflen` downward; if still too high (extreme stacks + deltas) skip saved run block? We must keep within cap; max stack 3001*7=21007+896=21903; base 445; run block ~? let's count ~300; delta 6144+2, cleared 768+2 → total ~29600 without markers; so markers can get ~51k -> 7*mflen allowed ~36000/7=~5100 frames. Cap mflen at computed. Use local `mflen` for header + loop. Markers referencing beyond mflen will be zeroed by loader validation; acceptable. Implement also if `c_cnt`/`d_cnt` fixed max; safe. Put comment.
- Also fix `fbw_mobile_enter` use `init_meta_defaults()` before load.

## 5. Meta / unlock effects (core)

- Costs: [150,100,120,250,200,300,500,80,180,400] ids 0..9.
- `run_meta_buy(id)` checks id 0..9, not already unlocked, meta_dust >= cost; deducts, sets bit, sets dirty, returns 1; if id==ASCENSION sets `meta_ascension_max = max(meta_ascension_max,1)`.
- First ever run win (`run_finish` end_kind 3): `meta_ascension_max = max(meta_ascension_max, 1)`.
- Effects:
  - SECOND_WIND: run_revive base +1 in run_recompute_stats when run_active and unlocked.
  - WEAPON_CRATE: in begin_new_run after init: unlock WEP_CANNON, ammo WEP_CANNON = min(20, max_ammo).
  - RELIC_POOL_I/II: offer pool.
  - LOADOUT_CHOICE: if unlocked: starting weapon = clamp(meta_start_weapon,0,9); unlock it and give full ammo? To avoid free nukes etc require it's one of unlocked in current run? Design says choose starting weapon. Allow any of 10? Could be OP; restrict to plasma/cannon/laser/rocket/minigun/railgun? We'll allow selected weapon if `meta_start_weapon` in 0..9 and unlock + fill max ammo but max_ammo may be low (Nuke 1). Acceptable. `run_meta_cycle_start_weapon` cycles 0..9.
  - DEEP_POCKETS: dust_pct += 25.
  - ASCENSION: `meta_ascension` selected 0..meta_ascension_max; modifier effects while run_active: asc>=1: run_enemy_hp_pct +=10; asc>=2: run_price_pct +=15; asc>=3: `run_drop_pct -= 100` (no health drops; threshold in drop logic using run_has_ascension? easiest check `meta_ascension>=3` at health drop spawns).
  - CODEX_SCANNER: on floor start, set message with objective? UI can show; core effect: `run_codex_locate()` maybe target objective nearest? We'll have core set `run_ring_prompt`/status message indicating POI; minor.
  - PATHFINDER: UI map reads `meta_unlock_mask` bit 8; no core effect.
  - ICARUS_MASTERY: if `st.icarus_mode != 0` and unlocked: dust_pct += 25.

- Dust settlement (`run_finish`):
```
let floor_f = clamp(run_floor, 0, 12)
let gold_f = if end_kind == DEATH or ABANDON:
    if icarus_mode: st.gold  (100%) else (st.gold * 25)/100
  else: st.gold? Extraction banks? design: Normal extraction banks 25% run gold? Table in design: Normal death "25% run gold + 2/floor"; normal extract also bank? section 4 says normal death = 25% run gold + 2/floor, Icarus = 100% + 2/floor; extraction likely same banking (normal 25%? Hmm "extract and bank" maybe full? Table row: Normal Descent death summary dust: "25% run gold + 2/floor + win bonus". Extracting should reward; let's use: extract/victory = 50% gold? Better stick to design: Dust formula §7 says Normal = 25% banked gold + 2 × floor + win bonus; Icarus = 100% gold + 2 × floor. Apply same for any end except victory win bonus: victory multiplies dust ×2 and counts win. Use gold base = current st.gold * (icarus ? 100 : 25)/100; floor part = 2 * floor; win bonus for victory: ×2 total (design: "Wins grant dust ×2"); dust = (gold_part + floor_part) * (100 + run_dust_pct) / 100; if victory dust *=2.
```
Store `run_dust_gold = gold_part`, `run_dust_floor = floor_part`, `run_dust_gain = dust` (after multipliers), add to meta_dust clamp high e.g. max 100,000,000; meta_total_gold += st.gold? track `run_gold_earned`? use st.gold or run_gold_earned for total gold? use run_gold_earned. meta_runs increment in begin_new_run; meta_deaths on death/abandon; meta_wins on victory (and extract? wins only victory; `meta_best_floor = max(meta_best_floor, floor)`; `meta_best_time_ms` if floor > previous best or victory? Update if floor > best_floor or (floor==best && (best_time_ms==0 || run_ms<best_time_ms)); `meta_best_level = max(meta_best_level, level)`; leaderboard insert top5 by floor then dust? insert score dust maybe; implement simple insertion if dust > last or floor > last floor; keep arrays sorted descending by floor then dust.
- `run_finish` sets `run_status`: victory if kind==RUN_END_VICTORY, dead if death/abandon, else none? Keep active=0 after; set status before clearing? `run_active=0`, `run_status = if kind==VICTORY {RUN_STATUS_VICTORY} else if kind==EXTRACT {RUN_STATUS_NONE?} ...` plan states status 2 victory/3 dead; use 2 for victory/extract? Define run_status=VICTORY for victory extraction, NONE for normal extract? Summary uses end_kind. Use status = DEAD for death/abandon; VICTORY for victory; NONE for extract (or 2?). Keep `run_status = if end_kind == RUN_END_VICTORY {RUN_STATUS_VICTORY} else if end_kind == RUN_END_EXTRACT {RUN_STATUS_ACTIVE?}` Hmm after end run_active=0; set `run_status=0` for normal extract; summary title uses end_kind. Fine.
- restore settings from `run_saved_*` on finish and call `run_recompute_stats`? no.
- On begin_new_run: save settings then force 0; note genesis_mode impacts init_new_game weapons unlock: Must force settings before calling init_new_game? `init_new_game()` uses `st.genesis_mode` to unlock weapons; if previous freeplay genesis mode=1 and we call init_new_game before zeroing, all weapons unlocked at run start! So in begin_new_run: save settings, force genesis_mode=0/shrink_any=0/mutators=0 BEFORE `init_new_game()`. Good catch in spec.

## 6. Mobile save/UI contract (mobile agent)

Mobile edits `src/fbw_mobile.goose`:
1. Save block as §4 + overflow guard.
2. `fbw_mobile_enter`: call `init_meta_defaults()` on first init before load; after load if `run_summary_pending != 0` show SCREEN_RUN_SUMMARY; if `run_pending_offer != 0 && run_active!=0` show SCREEN_RELIC; else PLAY.
3. `fbw_reset_save`: full reset including meta defaults + icarus/mutators/grid/arcade_best + freeplay `init_new_game`, save.
4. Visual prerequisites:
   - Word spacing: fix advance for space. Preferred: edit `font8x8.h` space glyph `maxcol`? Need inspect font8x8.h structure; or adjust text advance in both `main.c` and `headless.c` (`draw_char_bmp` / width) — but mobile agent must not edit C files per ownership? This is cross-cutting; main agent will do C/font fix if needed. Actually `fbw_text` lives in `fbw_bridge.goose` (not mobile) and font advance in main.c/headless.c. But user asked code well; we can make space advance fix in C host files in a separate integration step by main agent. For mobile UI, it uses text; spacing fix applied globally later. Keep mobile agent to `fbw_mobile.goose` only; I will fix space rendering + SFX_CLICK in main.c/headless.c/font8x8.h.
   - Modal geometry helper `mobile_modal_rect(w,h) -> ...`? Goose no tuple struct; define `struct ModalRect { mx,my,mw,mh: i32 }` in mobile; `fn modal_geometry(w,h) -> ModalRect` with `mw=clamp_i(w*74/100, 420, 780)` (for w=640 => 473), `mh=clamp_i(h*84/100, 260, 580)` (for h=360 => 302; 1280x720=>580). Use in draw, hit test, pause drag (3 places) so all modals fit 640x360. Adjust row layouts for BUY/UPGRADE/etc to fit within mh: dynamic row height based on available height: e.g. `row_h = clamp_i((mh - 150)/11, 20, 40)`? Existing Buy rows 11 * 34 + header/footer needs 444 > 302 at 360; must shrink rows or paginate. Implement compact rows for narrow/small: for BUY (11 rows) and UPGRADE (10 rows) use adaptive `rh = clamp_i((mh - 120) / 11, 18, 34)` and row gap; font size is 16 px fixed, so row height minimum ~20px; 11*20=220 + header ~40 + footer ~30 = 290 fits 302. Good. Draw/tap use same `rh`/positions; text scale 2 fits 16 px in 20 row. Modal title shrink: add helper `draw_title_fit(mx, my, mw, title, color)` that lowers scale 3→2→1 based on `fbw_text_w`; or draw titles at scale 2 for long titles. Implement generic `draw_text_fit(x,y,max_w,text,color,center)` shrink loop.
   - HUD line 2 responsive: at w<960 shorten: show `B<biome> D<depth>` + `L<level>` skipping some; quick buttons overlap check width. Add run floor indicator into HUD line 2 when run_active: e.g. `F<floor>/12` at front or append; hide FPS/clock if narrow.
   - Weapon strip: if slot_w < 80 use shorter tags (existing tag strings maybe `1:PLS` ~ 5 chars*? at scale2 50px + "40" => ~75). Slot_w=54 at 640 => show only number+ammo or abbreviate (e.g. active only?). Use compact labels when slot_w < 76: display just slot index digit and ammo? Keep readable. Ensure MOD button fits.
   - Modal panels: opaque fill `0x0B1220FF` for new screens and fix existing modal panel fill to opaque and suppress HUD banner/toast while modal open? Simplest change draw_mobile_modal panel `mw=...` fill to `0x0B1220FF`; and during `draw_mobile_hud` when screen != PLAY, avoid drawing banner/status msg overlapping? The banner is drawn before modal; opaque panel covers center; toast fragments outside panel edges remain; suppress drawing msg/near banners entirely when `st.screen != SCREEN_PLAY` (or only when modal open) to avoid ghost fragments. Good.
   - Pause sliders fixed drag bands & labels at 640; pause rows relabel while run active: `EDIT CONTROLS` → `DESCENT MAP` (opens SCREEN_RUN_MAP via tap handler) and `RESTART RUN` → `ABANDON RUN` (two-tap confirm or confirm screen → sets screen SCREEN_RUN_CONFIRM with abandon mode? Simplest: Abandon button opens SCREEN_RUN_CONFIRM with a flag? We only have one confirm screen (extract). Could label confirm screen dynamically based on `run_pending...`? Add mobile local state `confirm_abandon`? Better core: `run_request_abandon()` sets screen SCREEN_RUN_CONFIRM and `run_end_kind=RUN_END_ABANDON`? Then `run_confirm_yes()` calls extract or abandon; add core functions `run_request_abandon()`, `run_confirm_yes()`, `run_confirm_no()`. Need add to core contract! Let's extend: `fn run_request_abandon()` sets screen SCREEN_RUN_CONFIRM with `run_end_kind = RUN_END_ABANDON` sentinel? Actually `run_end_kind` reset on new run; use it as pending intent? Hmm run_end_kind used for summary. Could use `run_pending_offer`? No. Add `run_confirm_mode: i32` field (0 extract,1 abandon). We didn't include field; add to struct list. Modify spec state fields: add `run_confirm_mode: i32`. Functions: `run_request_extract` sets confirm_mode=0; `run_request_abandon` sets confirm_mode=1, screen=SCREEN_RUN_CONFIRM; `run_confirm_yes()`: if confirm_mode==1 → `run_abandon()` else `run_do_extract()`. `run_cancel_confirm()` sets screen PLAY. Also save `run_confirm_mode`? transient; omit save or include? transient screen not saved; but fields saved if we list? We can skip saving confirm_mode; default 0.
   - Existing screens fixes: upgrade title fit, F2 row text fit, F5 line wrap/fit, Black Market dead zone + x bounds hit-testing, sell overlap/tap rect alignment, F1.. etc; title screen implement a basic title? Could use SCREEN_TITLE as a simple intro with "FRACTAL BLOCK WORLD" and buttons "PLAY FREEPLAY", "START DESCENT", "META"; accessible from pause? Existing flow never enters title; we could repurpose pause "DESCENT MAP"/etc. Not essential; leave title dead? Prereq item 8 says reuse or remove. Better implement SCREEN_TITLE basic modal with buttons (START DESCENT new run, FREE PLAY, META, EXIT TO CALC?) and allow access from pause MENU? Top bar MENU opens pause currently; maybe add title on fresh? Risk changing UX. Could implement draw/tap for SCREEN_TITLE as a real title screen but not entered normally except if screen==0 (preview/tests). Acceptable.
5. New screens 16-20 in `draw_mobile_modal` (before pause else) & `handle_modal_tap` (before pause branch):
   - `SCREEN_RUN_SUMMARY (16)`: title based on run_end_kind: "RUN ENDED" (death/abandon), "SURFACED" (extract), "DESCENT COMPLETE" (victory). Show rows: Floor X/12 · Stratum I/II/III, Time MM:SS, Kills, Gold earned, Relics count, Seed XXXXXXXX, dust breakdown (`+N DUST` line, gold part & floor part); buttons: `NEW DESCENT` (calls new run with seed derived from fbw_now_ms ^ rng; save, screen PLAY), `RETRY SEED` (if end_kind==DEATH && icarus_mode==0: run_start(saved run_seed); save), `FREE PLAY` (run_return_freeplay(); save). Use adaptive layout within modal; tap rects computed matching draw. On new descent call a mobile helper `mobile_new_run_seed()` using `fbw_now_ms()`.
   - `SCREEN_RELIC (17)`: title "CHOOSE A RELIC" / "RELIC ALTAR"; show up to 3 offer rows with name, rarity label, desc (fit text, wrap to 2 lines if needed); tap row 0..2 → `run_relic_take(idx)`, redraw PLAY; plus footer rows: curse option (`Take <curse> + Legendary`) → `run_relic_take_curse()`, `SKIP (+25g)` → `run_relic_skip()`, `REROLL (60g)` → `run_relic_reroll()` (if ctx not shrine? allow always when gold sufficient; shrine free? use run_price(60)). Ensure rows fit 640x360: 3 offers each ~44px + curse 28 + footer 30 + header 28 fits 302.
   - `SCREEN_RUN_MAP (18)`: 12 floor rows in 3 strata bands (maybe show 12 rows compact height = (mh-80)/12 at 360 => ~18px; font 16 fits barely); text per row `F<f> <biome> - <objective>` and marks current/boss/cleared/options; Pathfinder unlock reveals next 2 floors (else show recent/current/next? Show all floor names if unlocked else `???` for floors > run_floor+1 unless Pathfinder bit); close button `CLOSE MAP` → screen PLAY; optional `META`? keep close.
   - `SCREEN_META (19)`: title `FRACTAL DUST: N`; show ascension / start weapon controls if unlocked; list 10 unlock rows paginated 6/page? Modal height 302 at 360 => 6 rows of ~24 + header/footer ~60 = 204; add page toggle buttons `PREV/NEXT` and page indicator; each row `name cost` or `OWNED`; tap row calls `run_meta_buy(id)`; update; add `ASCENSION: A<n> (tap to cycle)` row/button if ascension unlocked; `START WEAPON` row if loadout unlocked; `CLOSE` returns SCREEN_PAUSE? Maybe come from title/pause; set to PLAY (safe). Add page state in g_mob? Mobile already has `info_marker_page`; add `meta_page: i32` to `MobileController` struct (mobile file only). Add `relic_page`? not needed.
   - `SCREEN_RUN_CONFIRM (20)`: text based on `run_confirm_mode`: extract "Extract and bank?" with dust preview? show simple; abandon "Abandon run?"; buttons `YES` calls `run_confirm_yes(); save now;` (summary screen), `CANCEL` calls `run_cancel_confirm()`.
6. HUD run ribbon: implement plan adaptation: grow top bar? Changing `top_h` affects layout and controls; moderate risk. Choose safer chip strip above weapon strip left of mode pill: at 1280, x from 280 to mode pill; at 640, maybe tiny `F3/12` appended to HUD line 2 and relic count `R4` and DUST; Actually easiest robust: add run info into HUD line 2 prefix (`F3/12 `) and draw a compact relic chip strip / floor indicator just below top bar only when w>=900 (avoiding pads at 640) plus at 640 rely on line 2. But vision report says under top bar collides with banners/pads at 640; condition on w>=900 for ribbon row (1280) and for <=640 put `F3/12` in line2; at 1280 line2 ends 543, buttons start 735; add ` F3/12` maybe line2 length manageable (<720). Use HUD line 2 prefix/suffix with floor & objective; relic names chips maybe at `y=top_h+8`? Banner also at top_h+8. Could place relic strip at top-center y=top_h+8? At 1280 banner box x185..1090 y80..108 overlaps; conflict. Put relic strip above weapon strip left of mode pill: y=wep_y1-? mode pill at wep_y1-24..-3 (616..637); free horizontal gap? left of pill x from 290 to 500 only 210px, ~2 chips at scale 2 (16px height) maybe show `R:<count> RELICS` + first relic short. Simpler: HUD line2 show `F3/12 <obji> R4 DUST0` prefix; that's robust and readable at all sizes; also draw a small objective/floor panel? For MVP good. Also target/boss bar existing target name/HP works for boss; advance banner? Not needed.
   - Ring prompts: use `st.run_ring_prompt` draw below near prompt/banner (in HUD) when nonempty; draw in banner stack. Core updates it each tick / on load.
   - Boss bar: existing target readout covers when aiming; optionally persistent boss bar? Could add if any alive boss entity and run_active: draw at top center below top bar (width min(w*55%,560), y top_h+8..+40) and skip banners for collision? Might overlap banner. Simpler: show boss bar in place of banner stack when boss alive? We can draw at y = top_h + 8 and suppress normal banner there? The tutorial toast still appears. Could position at y = wep_y1 - 76? Let's not over-engineer; requirement plan mentions boss bar; implement at y=top_h+8 with `banner_y` advanced by 40 when drawn, and at w<800 skip (use existing target readout). This matches audit recommendation.
   - HUD line 2 width at 640: must avoid collisions; truncate/shorten fields dynamically based on `w`: build compact string for w<900 (biome short + F3/12 L1 + HP already line1; skip depth/FPS/time or abbreviate). Existing line1 at 640 is clipped by buttons too; need fix: at w<900 shorten line1 maybe `HP100/100 SHD25 ARM0 G40` dropping K/T? Use fixed formatting; check text width via `fbw_text_w` and truncate/skip secondary stats when too wide before buttons start (`btn_start = w - 6*(btn_w+5)` maybe). Keep enough.
   - Menu button in PLAY opens pause; pause relabel DESCENT MAP/ABANDON RUN as above; add `META` access: maybe on pause modal replace something? Pause rows limited; can map IN F1? Add a new top-bar or use pause existing "INFO" F1? Could add META button to top bar quick buttons? Top bar has MAP, RKT, TRU, MRK, INFO, MENU. MAP currently toggles minimap. Add no new top bar; from pause maybe `EDIT CONTROLS` becomes DESCENT MAP in run only and freeplay remains. Meta screen accessible from title (SCREEN_TITLE) and summary? Summary could include 4th button META? Let's add META button maybe in summary footer or title; but if user doesn't enter title, need access. Could access Meta from pause via e.g. `LOD OPT`? Better add a small `META` button to pause? Pause modal at 1280 has empty space below rows (below y=452) and at 360 is tight but our modal geometry shrinks row heights? Pause uses fixed offsets; adding row would overflow 360. Alternative: repurpose pause `RESET SAVE`? No. Add top-bar quick button? Top bar already has 6 buttons using full width at 1280 from 735..1270; could replace MRK? Don't remove. Could make `INFO` long-press? Too complex. Use pause: inside pause modal, make the dead blank area at bottom or the title row tappable? Hmm accessibility. We can make `SCREEN_TITLE` accessible from calculator? No. Could make pause `LOD OPT: ...` row open META when run inactive? That's surprising. Simpler: use `MENU` button: if in freeplay it opens pause; inside pause add META by replacing `RESET SAVE` row? Keep RESET SAVE important. Actually pause modal rows list: RESUME GAME, 3 toggle rows, LOD OPT, LOD DIST slider, VIEW DIST slider, EDIT CONTROLS | RESTART RUN, RESET SAVE | EXIT. We can add "META" co-located in row with RESET SAVE? They are half-width columns (`RESET SAVE` left half, `EXIT` right half). Replace? No. Could add a small button in the empty area below y=452 at 1280, but at 360 no space. At 640x360 pause currently overflows; after we fix modal height/row layout, maybe still tight. Access meta via **Descent summary** ("META" button) and via **Descent Gate** interaction? Design: pause menu in run has DESCENT MAP; meta upgrade access could be from summary screen button `META` and from SCREEN_TITLE; plus maybe when at tutorial Descent Gate interaction gives title? Let's add: `use_nearest` finds tutorial `BLK_BLACK_CUBE`? There is no run gate block; skip. Add summary button `META` (4 buttons on summary: New Descent, Retry Seed, Meta, Free Play) and map/meta modal links; also title screen accessible by pause `DESCENT MAP` then `META`? Put META button in `SCREEN_RUN_MAP` footer alongside CLOSE MAP: `[META] [CLOSE]`. And in freeplay pause, `EDIT CONTROLS` stays; no direct meta unless run summary/title. But player starts first run... how to start Descent? Need start entry in freeplay pause! Very important: user must initiate a run from tutorial. Add in pause modal: change `RESTART RUN` button behavior when `run_active==0`: label `START DESCENT` and calls `run_start(seed)` + save; when run_active: label `ABANDON RUN`. And `EDIT CONTROLS` when run_active becomes `DESCENT MAP`, when freeplay stays `EDIT CONTROLS`. Then how access meta pre-run/freeplay? make `RESET SAVE` half row? Add a small `META` button in title? Or map screen from pause when run? In freeplay no map. Could add META link from DESCENT summary/new run starts at floor 1; meta screen accessible after first run; also maybe add meta screen to `INFO` F5? Could be okay but users should access before first run. We can repurpose pause `TROPHY` info? For MVP, add META via `SCREEN_RUN_MAP` opened when freeplay? Let's make pause's `EDIT CONTROLS` width split or add an extra row below at 1280 but not at 360. Alternative: on pause modal, make the title text "FRACTAL BLOCK WORLD - PAUSED" tap? bad. Use `RESET SAVE` confirm currently; maybe rename `RESET SAVE` to `META / TROPHIES`? No.
   Better: add a 7th top-bar quick button only when `run_active==0`? Quick buttons drawn right-to-left with `btn_w=clamp(w/15,56,86)`; at 1280 6 buttons fit from 735; 7 buttons from 654 still fits line2 ends 543 OK; at 640 7 buttons of 56px=392 start x=248 vs line2 needs compact anyway. Let's add a 7th top-bar button `META` (right-to-left order: MENU, INFO, MRK, TRU, RKT, MAP, META) or `DUST`; clicking opens SCREEN_META (and pause? direct modal) and save? In mobile draw and hit loops add; button label "META" might be small width 56 fits. At 640 buttons start ~248 leaving line1/2 compact. This gives easy access. Alternatively label "DUST"/"META" gold. Implement 7th top-bar button META opening SCREEN_META, close returns PLAY. Good.
   - Start Descent from pause via RESTART RUN relabel START DESCENT when !run_active. For existing run: RESTART RUN becomes ABANDON RUN. Also maybe title screen with buttons.
7. `MobileController` add `meta_page: i32` (init default).
8. Keep all existing screens functional and same IDs; ensure no new externs.

## 7. Integration / main agent tasks
- Fix space advance in `font8x8.h` or text render `main.c` + `headless.c` (both) without new symbols; fix SFX_CLICK handling in `main.c`.
- Run `goose check src/calc_main.goose`, `tools/fbw_test/run_tests.sh`, `tools/fbw_preview/fbw_preview.sh --build-only`, scenario scripts, visually inspect PNGs with `read`.
- Add tests for run features in `tools/fbw_test/fbw_tests.goose`.

## 8. Verification expectations for agents
- After edits, run `goose check src/calc_main.goose` (expected existing redundant-cast warnings only, no errors), pure tests if core, preview build if mobile (may fail if other agent mid-edit; report status honestly).
- Do not rewrite unrelated code or reformat whole files. Keep changes focused and commented briefly.
- Report exact function names/lines added and any deviations from this contract.
