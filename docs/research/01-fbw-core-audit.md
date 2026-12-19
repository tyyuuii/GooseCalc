# Audit 01 — Fractal Block World Core Simulation (`src/fbw_core.goose`)

Scope: `src/fbw_core.goose` (6,915 lines). It is pure Goose — **no imports and no `extern fn`** — and mutates a single global `var st: fbw_state` (line 495), reached through `core()` (line 497). UI/save code is in `src/fbw_mobile.goose`; all FFI is in `src/fbw_bridge.goose` / `src/calc_bridge.goose`. Line numbers refer to the current worktree (unmodified; user changes in `.gitignore`, `docs/development.md`, `tools/` were left alone).

---

## 1. Simulation entry points and tick flow

### Frame driver (in `fbw_mobile.goose`)
- `fbw_mobile_tick_and_draw(w, h)` — **lines 1804–1896**.
- `dt_ms = now - last_ms`; clamps: `< 1 → 16`, `> 50 → 50` (1811–1814).
- While `st.screen == SCREEN_PLAY`: `step_mobile_controls(dt_ms)` → `step_simulation(dt_ms)` → `drain_pending_sfx()` → `resolve_pending_neighbors(20)` (1831) → autosave check (1833–1836: save if `autosave_dirty && autosave_ms >= 3500`, or unconditionally at 15000 ms).
- On non-play screens only `anim_ms`, `msg_ms`, and the arcade timer (1843–1851) tick.

### `step_simulation(dt_ms: i32)` — **lines 6313–6915**
Early-returns when `st.screen != SCREEN_PLAY` (6314). Otherwise, in order:

1. **Clocks** (6315–6317): `anim_ms += dt_ms`, `play_ms += dt_ms`, `dt = dt_ms / 1000.0`.
2. **Cooldown ticks** (6319–6328): `fire_cd_ms`, `ring_cd_ms`, `beam_timer_ms`, `flash_ms`, `msg_ms`, `telekinesis_ms`, `turning_ms`, `black_hole_drive_ms`, `quasar_drive_ms`, `hazard_cd_ms`.
3. **Short marker expiry** (6330–6334): `markers[0]` expires when `play_ms - created_ms >= SHORT_MARKER_TTL_MS` (`10800000` ms = 3 h, const line 22), unless `mut_inf_markers`.
4. **DPS meter** (6337–6342): every 1000 ms, `dps_val = dps_accum; dps_accum = 0`. Fed by `damage_entity` (4682).
5. **Look integration** (6345–6354): `yaw/pitch += *_vel * dt`, `pitch` clamped ±1.25, tangential velocity decay `1 - 9.2*dt` (clamp 0.08..0.96), snap below 0.002.
6. **True Up** (6357–6360): `roll *= 0.72` until < 0.01 when `true_up != 0`.
7. **Regeneration** (6362–6407):
   - Shields: +1 per `4000/(4 + hp_regen)` ms (6369).
   - Health: +1 per `8000/(4 + hp_regen)` ms (6380).
   - Overheal decay: while `hp > max_hp*2`, -1 hp per 1000 ms; accumulator is stored in `shield_regen` (6387–6395).
   - Plasma: +1 ammo per `clamp_i(2000 - plasma_regen_lvl*220, 450, 2000)` ms (6398).
8. **Environmental hazards** (6410–6423): sample `world_block_rel(floor(px), floor(py - 0.35), floor(pz))`.
   - `BLK_QUICKSAND`: damp `vx,vz` × 0.55 and `damage_player(4)` every 750 ms.
   - `BLK_SOLAR_PLASMA`: `damage_player(9)` every 650 ms.
   - `BLK_EVENT_HORIZON`: `damage_player(14)` every 650 ms.
   - No `genesis_mode` exemption here.
9. **Kinematics** (6426–6434): if `vx²+vy²+vz² > 0.0001`, `move_player_vec(vx*dt, vy*dt, vz*dt)`; drag `1 - drag_rate*dt` with `drag_rate = 0.85` (rocket_mode) or `7.2`, clamped 0.05..0.99.
10. **Spawner hives** (6437–6483): skipped when `genesis_mode != 0`. Every 3200 ms (`spawner_timer_ms`), if enemy count `< (mut_double_monsters ? 18 : 10)` (6443), scans blocks `1..14` for `BLK_SPAWNER` with air above; chooses kind by `cur_biome()` (6462–6468: InnerCore/TON618→`ENT_DEMON`, BlackCube→`ENT_MENACE`, YingForest→`ENT_GOON`, RedCaves→`ENT_LAMPREY`, Arcade→`ENT_ARCADE_DRONE`, Botany→`ENT_GROWER`, else `ENT_SPIDER`); `hp = 34 + (depth > 0 ? depth*18 : 0)` (6469); `spawn_entity(..., slot_id=-1)` (non-persistent).
11. **HUD probe** (6486–6500): raycast up to 2.4 blocks fills `near_prompt` via `block_label` (1107).
12. **Entity update** (6502–6726): see §4.
13. **Shot update** (6728–6896): see §3/§4.
14. **Particles** (6898–6912): `ttl_ms -= dt_ms`; position += velocity*dt.
15. `update_crosshair_target()` (5488–5561) rebuilds `target_name/target_hp/target_max_hp` (`target_name[40]`, 430–433).

### Player movement and chunk streaming
- `move_player_vec(dx, dy, dz)` — **4466–4539**: substeps of ≤0.18 units (`n_steps` = 1..32); per-axis tests use `point_collides` (4051; radius 0.24 sampling 3×3×3 cells); crossing a boundary (coord <0 or ≥16) calls `step_air_single_axis` (4245). On blocked axis calls `check_touch_special_block` (4154) which collects `BLK_UPG_*` or does `shrink_any` shrink. Returns immediately after depth/seed changes.
- `step_air_single_axis(axis, sdir, cand_x, cand_y, cand_z)` — **4245–4464**:
  - Pass 1 climbs ancestor `ScaleFrame`s with `axis_step_at` (3082) until the in-bounds ancestor voxel is found (or `MAX_NEG_DEPTH = -128` message, 4270).
  - Generates the ancestor into scratch layer 5 to read the target block (4280–4281).
  - If target is `BLK_AIR`: derives child seed/biome per level, generates scratch in the new chunk, then commits new frames and calls `load_current_chunk_shifted(sdx, sdy, sdz)` (4287–4337).
  - If target is subdivisible (`is_block_subdivisible` 963): `scale_diff` and `is_block_molecular` (978) gate a "molecular block" refusal unless `depth >= 1` or `shrink_any` (4340–4341); otherwise moves frames and reloads shifted (4343–4458), with optional `shrink_any` wall pass-through (4368–4385) and `find_clear_air_pos` fallback (2931).
- `invalidate_inward_cache()` (899–905): zeroes `inward_used[256]`.
- `load_current_chunk_impl(use_shift, sdx, sdy, sdz)` — **3221–3418**:
  - `clear_entities_and_shots()` (1200), `invalidate_inward_cache()`, `chunk_rev++`, `spawner_timer_ms = 2400` (3222–3225).
  - Generates active chunk via `generate_chunk_blocks_to(-1, ...)` (3232), then populates entities with the parallel dispatch (3234–3250).
  - Generates 5 parent layers into `parent_blocks[0..4]` (`parent_valid`, `parent_bx/by/bz`, `parent_biome`, `parent_depth`, `parent_seed`, 3255–3274).
  - Clears `neighbor_map[343]`; if `use_shift` keeps valid neighbors re-indexed by `-sdx/-sdy/-sdz` within radius (3283–3317), else clears all 342 slots (3318–3329).
  - Collects missing neighbor coords per ring `1..view_chunk_radius` sorted by `(ring, d²)`, resolves **ring 1 eagerly** via `resolve_neighbor_chunk` (3405–3406), and queues ring ≥2 with `neighbor_valid=0` for `resolve_pending_neighbors` (3431–3489; picks up to `clamp_i(max_n,1,24)` slots by camera-weighted score `rmax*18 + d2*1.5 - dot*16`).
- `load_current_chunk()` (3420) and `load_current_chunk_shifted(sdx,sdy,sdz)` (3424) wrap the impl.

---

## 2. Player progression and economy

Struct fields in `fbw_state`:
- Stats (358–383): `hp, max_hp, hp_regen, regen_accum_ms, shields, max_shields, shield_regen, shield_accum_ms, armor, max_armor, gold, keys, kills, deaths, score_xp, trophies, trophy_mask, singularity_defeated, quasar_drive, k_rescued, telekinesis_ms, black_hole_drive_ms, quasar_drive_ms, tome_read_mask`.
- Weapons/upgrades (384–399, 461–471, 464–470): `weapon, wep_unlocked[10], ammo[10], max_ammo[10], wep_mode[10], wep_mode_max[10], dmg_lvl, rof_lvl, spd_lvl, ammo_cap_lvl, plasma_regen_ms, fire_cd_ms, ring_cd_ms, spawner_timer_ms`, `level, xp`, `wep_dmg_lvl[10], wep_rof_lvl[10], wep_cap_lvl[10], wep_vel_lvl[10], plasma_regen_lvl, emp_rad_lvl, shield_cap_lvl, enemy_kills[40]`.
- Economy constants: `MAX_GOLD = 1000000` (20), `DEATH_GOLD_PENALTY = 30` (21).

Functions:
- `add_gold(amount)` — **1300–1302** clamps `gold` to `0..MAX_GOLD`. Does **not** set `autosave_dirty`. Direct `st.gold` writes remain in death penalty (4013), markers (5786, 5795) and station handlers (6077–6290).
- `xp_to_next(lvl)` — **1304**: `100 + (lvl - 1) * 40`.
- `award_xp(amount)` — **1310–1328**:
  - adds to `score_xp` and `xp`;
  - while `level < 500 && xp >= xp_to_next(level)`: subtract XP, `level++`, `dmg_lvl++`, `max_hp += 20`, `hp_regen++`, `refresh_derived()`, `hp = max_hp`, `shields = max_shields`, `autosave_dirty=1`, `SFX_LEVEL_UP`, status message;
  - at level ≥ 500, `xp = 0`.
  - Direct `score_xp` bonuses (no level/xp gain) come from trophies (+250, 768), upgrade blocks (+50, 4081), blocks/crates (4583–4636), first tome read (+40, 5984), pickups (+15, 6552).
- `refresh_derived()` — **3811–3816**: `max_shields = 25 + (max_hp - 100)/4 + shield_cap_lvl*10`; `max_armor = 10*max_hp`; clamps `shields`/`armor` downward.
- `set_default_ammo_caps()` — **3789–3807**: `l = ammo_cap_lvl - 1`; per weapon `max_ammo`:
  - Plasma `40 + 10*(l + cap)`, Cannon `100 + 5*(l + cap)`, Laser `32 + 8*(l + cap)`, Rocket `20 + 4*(l + cap)`;
  - Homing `200 + 10*(l + cap)`, Minigun `48 + 12*(l + cap)`, Railgun `48 + 12*(l + cap)`;
  - EMP `2 + l + cap`, Nuke `1 + l + cap`, DarkHole `1 + l + cap`;
  - clamps `ammo[w]` to `max_ammo[w]`.
- `unlock_all_weapons()` — **3818–3824**: sets all 10 `wep_unlocked` to 1. **No callers in `src/`** (dead hook). Genesis mode grants all weapons via `init_new_game` line 3949.
- `award_trophy_id(tid, msg)` — **761–772**: `tid` 0..31, bit in `trophy_mask`; first award sets bit, `trophies++`, `score_xp += 250`, `autosave_dirty=1`, `SFX_PICKUP`, 3200 ms message. `award_trophy(bit, msg)` (774–782) takes a bit mask (rescue K uses `64`).
- `collect_upgrade_block(bx,by,bz,blk)` — **4075–4152**: only `is_block_upgrade` (`BLK_UPG_HP..BLK_UPG_WEP`, 989). Clears block + `record_block_delta`, +50 `score_xp`, `SFX_PICKUP`, then:
  - `BLK_UPG_HP`: `max_hp += 20`, full heal, `refresh_derived()`, full shields.
  - `BLK_UPG_REGEN`: `hp_regen++`, `shield_regen++`.
  - `BLK_UPG_ARMOR`: `armor = max_hp`, `refresh_derived()`, full shields.
  - `BLK_UPG_DMG`: `dmg_lvl += (depth >= 12 ? 2 : 1)` and `wep_dmg_lvl[weapon]++`.
  - `BLK_UPG_ROF`: `rof_lvl++`, `wep_rof_lvl[weapon]++`.
  - `BLK_UPG_AMMO`: `ammo_cap_lvl++`, `plasma_regen_lvl++`, `set_default_ammo_caps()`, plasma refilled.
  - `BLK_UPG_SPEED`: `spd_lvl++`, `wep_vel_lvl[weapon]++`.
  - `BLK_KEY_BLOCK`: `keys++`.
  - `BLK_UPG_WEP`: biome-keyed unlocks (4132–4150): YingForest/NoobFlower → Cannon+Laser (trophy 1); WhiteFlower/BetaCube/YingLibrary/Botany → Minigun (trophy 2); YellowFlower/Arcade → Rocket+Homing (trophy 3); Mylantis/Ice/Desert/RedCaves/I1/Burlington → Railgun+EMP (trophy 4); BlackCube/I2/I3 at depth≥6 → Railgun+EMP; else → Nuke+DarkHole.
  - Upgrade blocks are placed deterministically in generators per chunk seed; delta persistence makes each pickup one-time per world.

---

## 3. Weapons, combat, block breaking

### Weapon modes (mode names `weapon_mode_name` 1049; caps from `init_new_game` 3946: `[6,5,4,5,2,2,4,2,3,4]`)
- `cycle_weapon_mode()` — **4847–4857**: block if locked; `wep_mode[w] = (wep_mode[w]+1) % mmax`; click SFX + mode name.
- `camera_forward(fx,fy,fz)` — **4840–4845**: yaw/pitch direction vector.
- `fire_weapon(secondary)` — **4859–5450**:
  - Gate: `fire_cd_ms > 0` returns (4860); `wep_unlocked[w] == 0` message returns (4862).
  - `mode = (wep_mode[w] + (secondary?1:0)) % mmax` (4867).
  - Multipliers (4874–4876): `rof_mul = 1/(1 + 0.15*((rof_lvl-1) + wep_rof_lvl[w]))`; `dmg_mul = 1 + 0.20*((dmg_lvl-1) + wep_dmg_lvl[w])`; `vel_mul = 1 + 0.15*wep_vel_lvl[w]`.
  - Ammo cost table (4878–4892), then subtract (4897).
  - `WEP_PLASMA` (4899–5018): mode 0 basic 24 dmg, cd 190 ms; mode 1 Rapid 8×12 cd 190; mode 2 Shotgun 20×120 cd 1500; mode 3 Hyper 4×96 cd 190; mode 4 Lightning Rifle hitscan 600 dmg cd 1500; mode 5 Flare projectile (`secondary=5`, 0 dmg, becomes `ENT_FLARE` at impact or TTL, 5004 / 6763 / 6792).
  - `WEP_CANNON` (5032–5076): mode 0 Chaining 50 dmg; 1 Blunderbuss 4×19; 2 Tommy 228; 3 Sheriff 500 cd 1000; 4 Judge 5000 cd 5000. Kill-chain retarget implemented in shot update (6851–6877) for modes 0/3/4.
  - `WEP_LASER` (5077–5215): **shields refilled to `max_shields` on any laser fire** (5079); mode 3 Disco hitscan `1152*dmg_mul` + self `damage_player(50)` + 4 chained ice shots on kill; mode 2 Freeze Ray 216 dmg + `stack_freeze` 2500; mode 1 Cold Beam 144 dmg freeze 6250; mode 0 Ice Laser 36 dmg freeze 2500.
  - `WEP_ROCKET` (5216–5240): base 60, modes 0–4 (mode 1 ×2 speed/dmg, mode 2 ×2 dmg radius 5.2, mode 3 ×4 no explosion, mode 4 ×18 no explosion).
  - `WEP_HOMING` (5241–5292): mode 0 seeker 44 dmg + up to 8 free minigun darts at nearest enemies; mode 1 swarm 20×(dmg/2).
  - `WEP_MINIGUN` (5293–5311): mode 0 standard 16 dmg cd 78; mode 1 poison dart (sets `poison_ms/dps/acc`, 6842–6847).
  - `WEP_RAILGUN` (5312–5374): piercing hitscan base 90; mode 1 Rapid ×2 cd 155; modes 2/3 vampire heal `dmg/4` clamped to `2*max_hp`; recoil 3.8/6.2.
  - `WEP_EMP` (5375–5388): radius `7 + emp_rad_lvl*1.2`; mode 1 `28*dmg_mul` dmg + `damage_player(100)`; mode 0 pure stun 4000 ms.
  - `WEP_NUKE` (5389–5417): mode 0 160 dmg; mode 1 80 dmg fast/large; mode 2 detonate at self + recoil impulse.
  - `WEP_DARKHOLE` (5418–5449): mode 1 **Exchange HP** `damage_player(100)` + 1 ammo; mode 2 drive 30 s; mode 3 Quasar drive (gated on `quasar_drive`, refunds 60 ammo if locked); mode 0 `175*dmg_mul*(quasar ? 2:1)` heavy shot with recoil.
- `shot_explode(x,y,z,sw,smode,sdmg,rgb,exclude_idx)` — **4752–4777**:
  - Rocket: none for Kinetic/Progressive; radius `smode==2 ? 5.2 : 2.6`, splash `sdmg/2`.
  - Homing: radius 2.6, `sdmg/2`.
  - EMP: radius `7 + emp_rad_lvl*1.2`, full `sdmg`, `stun_ms=4000`.
  - Nuke: radius `smode==1 ? 10.4 : 5.2`.
  - DarkHole: radius 6.5, `pull_in=1`, `dark_chain=1`.
- `explosion_at(x,y,z,rad,dmg,stun_ms,pull_in,rgb,exclude_idx,dark_chain)` — **4779–4838**:
  - Enemies within `rad`: DarkHole pulls 55% toward center; DarkHole damage chain rank 0 → `dmg*2`, rank n → `dmg/(n+1)`; calls `damage_entity(i, eff_dmg, stun_ms)`.
  - Destructible blocks in cube `floor(x,y,z) ± (rad+0.6)` **only within active chunk 0..15** (4827), `damage_block_at(bx,by,bz, dmg > 0 ? dmg : 50)`.
  - Never damages the player.

### Interaction and traversal verbs
- `trigger_telekinesis()` — **5689–5766**: gate `screen==PLAY`, `hp>0`, `telekinesis_ms<=0`. Pulls pickups `ENT_GOLD..ENT_KEY` within 11.5 with LOS (`has_clear_los` 5638); inside ±5 block box breaks `BLK_MYSTERY_Q` and collects upgrade blocks with LOS (`has_clear_los_to_block` 5662); cooldown 800 ms if pulled, else 420 ms.
- `shrink_targeted_block()` — **5866–5921**: gate `ring_cd_ms <= 0`; raycast ≤1.45 blocks; allows any block when `shrink_any != 0`, else `is_block_subdivisible(b)` and not molecular (unless `depth >= 1`); calls `shrink_into_ex(..., steps=1, ...)` with entry offset; if no block, checks rings within `1.2²` (green/blue 1 step, pink/danger 2 steps); otherwise hint message.
- `use_nearest()` — **5923–6075**:
  - Entity scan: Friend K within 2.6 (rescue if `singularity_defeated != 0 || genesis_mode != 0`: `k_rescued=1`, +500 gold, trophy bit 64, `screen=SCREEN_VICTORY`); nearest ring within 1.2.
  - Forward raycast ≤2.0: `BLK_BUY_STATION/SELL_STATION/BLACK_MARKET/UPGRADE_STATION` → `screen`; `BLK_ARCADE_CAB` → start 20 s arcade; `BLK_TOME`/`BLK_TEXT_BLOCK` → `tome_id = cur_biome()`, first-read bit in `tome_read_mask` gives +40 `score_xp`, `screen=SCREEN_TOME`; `BLK_MYSTERY_Q` → `break_block_at`; `BLK_LOCKED_DOOR` → consumes 1 `key`, sets AIR + delta; shrinkable block → hint.
  - Ring activation: `ENT_RING_RED` → `grow_out_axis(st.px,st.py,st.pz)`; pink/danger → `shrink_into_ex(..., steps=2)`; green/blue → 1 step.
  - Adjacent 3×3×3 block scan repeats stations/arcade/tome/mystery checks.
- Block predicates: `is_block_solid` 948, `is_block_shrinkable` 953, `is_block_subdivisible` 963, `is_block_molecular` 978, `is_block_upgrade` 989, `is_block_destructible` 994 (CRATE, SPAWNER, GOLD_ORE, MYSTERY_Q, HAZARD_NUKE, TOPAZ_CHECK, CRYSTAL_CYAN/PURPLE), `is_block_hazard` 1003.
- `break_block_at(bx,by,bz)` — **4571–4638**: only destructible; clears block + `record_block_delta`; drops:
  - CRATE: gold orb + plasma ammo orb, +20 XP.
  - GOLD_ORE: gold orb, `add_gold(15)`, +30 XP.
  - SPAWNER: gold orb + armor orb, `kills++`, +100 XP.
  - MYSTERY_Q: +80 XP; 25% key orb else +25 gold + plasma orb + health orb.
  - HAZARD_NUKE: +60 XP, unlocks Rocket +4 ammo; InnerCore/BlackCube depth≥6 also Nuke +1; else rocket ammo orb.
  - TOPAZ_CHECK: +25 gold, gold orb, +120 XP.
  - CRYSTAL_CYAN/PURPLE: +18 gold, health orb (tier 6 shield refill), +75 XP.
- `damage_block_at(bx,by,bz,dmg_in)` — **4640–4676**: other destructibles break immediately; `BLK_TOPAZ_CHECK` (120 HP) and `BLK_SPAWNER` (80 HP) use the 32-entry `blk_hp_x/y/z/val/seed[32]` + `blk_hp_head` ring (485–491), keyed by `cur_seed()` + coords; empty `dmg_in` defaults to 24; emits burst and breaks at ≤0. **Not saved.**
- `record_block_delta` — **921–946**: `invalidate_inward_cache()`, `chunk_rev++`, `autosave_dirty=1`, records/overwrites `(seed, bx,by,bz) → blk` in `deltas[MAX_DELTAS=2048]` ring. Applied after generation in `generate_chunk_blocks_to` (3014–3023); saved/loaded in mobile 524–544 / 774–790.

### Damage to player and enemies
- `damage_player(dmg_in)` — **4541–4569**: ignored unless `screen == SCREEN_PLAY` (4542). Shield absorbs first; remaining split `to_health = (dmg+3)/4`, `to_armor = dmg - to_health` (75% armor / 25% health); if `hp > max_hp` (overheal) all goes to health. Armor absorbs what it can, remainder hits `hp`; `flash` red; `hp <= 0` → `respawn_at_tutorial_preserving_progress()`.
- `damage_entity(idx, dmg, stun_ms)` — **4678–4742**:
  - requires `active != 0` and `is_enemy_kind`.
  - `dps_accum += dmg`.
  - Stun: if `stun_ms > 0` and not `is_enemy_freeze_immune`, `eff_stun = (already frozen ? stun_ms/2 : stun_ms)`; only extends `freeze_ms`.
  - `hp -= dmg`; burst particles.
  - On kill: `active=0`, `kills++`, `enemy_kills[k]++` (if k<40), XP table (4697–4711: Singularity 2000, TON618 3500, Hydra 180, Guardian/Vulcan 120, Burly/RocketSpider 85, HexSentry/Beholder 70, Menace 60, Demon/Sliver 45, YinYang/Grower 32, Pirate/Lamprey 26, Marine/ArcadeDrone 24, Goon/Tweedle 16, Spider/Shrinker 14, else 12) `+ (depth>0 ? depth*5 : 0)` to `award_xp`.
  - `mark_entity_cleared(cur_seed(), slot_id)`; gold orb always; ammo orb for GOON/MARINE/PIRATE/HEX_SENTRY/ARCADE_DRONE; 1/3 health orb (tier 1..3).
  - `ENT_SINGULARITY`: `singularity_defeated=1`, `quasar_drive=1`, +500 gold, armor tier 3, health tier 4, trophy 5.
  - `ENT_TON618_BOSS`: `quasar_drive=1`, +1200 gold, armor tier 5, health tier 5, trophy 7 (does **not** set `singularity_defeated`).
- `stack_freeze(idx, add_ms)` — **4745–4748**: adds freeze clamped 0..20000, skips freeze-immune.

---

## 4. Enemy roster, AI, spawning, scaling

### Kinds and predicates
- Enemy kinds (136–180): `ENT_RAT(5)`, `ENT_SPIDER(6)`, `ENT_GOON/ENT_GOBLIN(7)`, `ENT_MARINE(8)`, `ENT_PIRATE(9)`, `ENT_YINYANG(10)`, `ENT_MENACE(11)`, `ENT_DEMON(12)`, `ENT_GUARDIAN(13)`, `ENT_SINGULARITY(14)` (boss), `ENT_TWEEDLE(24)`, `ENT_GNAT(25)`, `ENT_BABY_SPIDER(26)`, `ENT_LAMPREY(27)`, `ENT_BURLY(28)`, `ENT_BEHOLDER(29)`, `ENT_SLIVER(30)`, `ENT_VULCAN(31)`, `ENT_GROWER(32)`, `ENT_SHRINKER(33)`, `ENT_ROCKET_SPIDER(34)`, `ENT_HYDRA(35)`, `ENT_TON618_BOSS(36)` (boss), `ENT_HEX_SENTRY(37)`, `ENT_ARCADE_DRONE(38)`.
- Non-enemy entities: rings 1–4 + 21, pickups 15–19 (`ENT_GOLD`, `ENT_HEALTH`, `ENT_ARMOR`, `ENT_AMMO`, `ENT_KEY`), `ENT_FRIEND_K(20)`, `ENT_MARKER_BEACON(22)`, `ENT_FLARE(23)`.
- `is_enemy_kind(k)` — **784–789**: ranges 5..14 and 24..38.
- `is_enemy_freeze_immune(k)` — **791–796**: Sliver, Vulcan, HexSentry, TON618.
- `is_enemy_mystical(k)` — **798–803**: Beholder, Hydra, TON618 (bypass block collision in AI, 6689–6698).
- `entity_label(k)` — **5452–5486**; HP readout via `set_target_name` (657).

### Entity struct and spawning
- `Entity` (222–241): `kind, x,y,z, vx,vy,vz, hp,max_hp, cooldown, freeze_ms, poison_ms, poison_acc, poison_dps, target_biome, target_block, slot_id, active`. `vx/vy/vz` are never used by AI (only set to 0 in `spawn_entity_ex`, 1233–1235).
- `spawn_entity_ex(kind, x,y,z, hp, target_biome, target_blk, slot_id)` — **1221–1251**:
  - returns -1 when `slot_id >= 0 && is_entity_cleared(cur_seed(), slot_id)` (1222);
  - picks first inactive slot among `entities[96]` (`MAX_ENTITIES` = 14);
  - `cooldown = rng_range(400, 1400)`.
- `spawn_entity` (1253–1255) = `slot_id = -1` (rings, drops, transient spawns).
- **Cleared-entity persistence**: `cleared_seeds[256]`, `cleared_masks[256]`, `cleared_head` (439–441); `MAX_CLEARED_CHUNKS = 256` (198). `is_entity_cleared(seed, slot_id)` (805–816) linear-scans seeds and tests bit 0..31; `mark_entity_cleared` (818–834) sets bit, sets `autosave_dirty`, ring-overwrites at head when full. Called on kill (4713) and pickup (6553). Reset only by `init_new_game` (3860–3865); saved/loaded (mobile 506–522, 760–772).
- `clear_entities_and_shots()` (1200–1219) deactivates all 96 entities, 72 shots, 72 particles; called by every chunk load.

### Population functions (parallel to block generators)
Dispatching in `load_current_chunk_impl` (3234–3250):
- `parent_block == BLK_AIR` → `populate_air_subchunk_entities(depth, seed)` (2950–2970): rings + gold at clear air positions, Rat if depth≥4, non-genesis, seed%3==0 (slot 1).
- `depth < 0 || biome == BIOME_SPACE` → `populate_space_entities(depth)` (1608–1620): blue ring to Mylantis, green/red rings, gold; Menace + Pirate only at depth ≤ -3 and non-genesis.
- Tutorial → `populate_tutorial_entities()` (1719–1725): two green rings, red ring, danger ring (to BlackCube), gold slot 0.
- non-shrinkable parent → `populate_generic_hollow_entities(depth)` (2863–2870): rings, gold slot 0, Rat slot 1 at depth≥3.
- `BIOME_YING_FOREST` → `populate_ying_forest_entities(depth, seed)` (1878–1894): rings, YinYang slot 1, Goon slot 2, Spider slot 3 if `(seed & 1) == 0`; `hp_scale = 35 + depth*12` at depth ≥ 3, non-genesis; gold slot 4, ammo slot 5.
- `BIOME_WHITE_FLOWER` → `populate_white_flower_alpha_entities(depth)` (1992–2004): rings, Rat slot 1, Goon slot 2, `hp_scale = 22 + depth*10`; gold slot 3, health slot 4.
- `BIOME_YELLOW_FLOWER` etc. → `populate_interior_biome_entities(biome, depth)` (2588–2658):
  - always: red/green/pink rings, Blue ring to Arcade for Solar/I1 (slot none), danger ring for Arcade; gold slot 6, ammo slot 7, health slot 8; Friend K at `(8,3,13.6)` in `BIOME_INNER_CORE` if `k_rescued == 0`.
  - non-genesis: `d_cap = clamp_i(depth, 1, 40)`, `scale_hp = 30 + d_cap*18` (2598–2599), per-biome enemy triples on slots 1–3 (2600–2646):
    - Yellow: Goblin, Rat, YinYang; Mylantis: Menace, Spider, BabySpider; Ice: YinYang, Marine, Demon; Desert: Pirate, Menace; BlackCube: Guardian (+85), Demon (+45), Menace (+30); NoobFlower/Botany: Tweedle, Gnat, Grower; YingLibrary/BetaCube: Beholder (+40), Sliver (+25), Shrinker (+10); RedCaves/Burlington: Lamprey (+20), Burly (+60), RocketSpider (+50); I1/I2/I3: HexSentry (+55), Hydra (+95); PurpleHouse/Singleton/Solar: Vulcan (+80), Beholder (+55); Arcade: two ArcadeDrones (+30); TON618: `ENT_TON618_BOSS` slot 10 with `460 + d_cap*48` + Beholder slot 11; default (InnerCore): `ENT_SINGULARITY` slot 10 with `320 + d_cap*35` + Guardian slot 11.
  - `mut_double_monsters`: adds Gnat slot 14 and Burly slot 15 (2647–2650).
- `generate_ext_biome_blocks` places biome centerpieces (2519–2557): Tome, Mystery Q, UPG_WEP always; per-biome Arcade cabinet/stations, library/sell, botany, RedCaves spawner + BlackMarket, TON618 CoreGate, Singleton AlphaCube etc.

### AI update inside `step_simulation` (6502–6726)
- Decrement `freeze_ms`; if poison active, decrement and accumulate `poison_acc += poison_dps * dt_ms`; every ≥4000 deals `pd = acc/1000`, resets modulo 1000, calls `damage_entity(i, pd, 0)` (6516–6525) — poison ignores freeze.
- Rings: if `dist < 2.6` set `near_ring_kind` (6532–6533).
- `ENT_FRIEND_K`: if `dist < 1.25` and (`singularity_defeated != 0 || genesis_mode != 0`) → rescue & victory (6534–6548); else sealed message.
- Pickups `ENT_GOLD..ENT_KEY` within 1.15 → `active=0`, `award_xp(15)`, `mark_entity_cleared`, `SFX_PICKUP`, apply effect (6549–6652):
  - GOLD: `add_gold(15 + (depth > 0 ? depth*8 : 0))`.
  - HEALTH tier in `entity.hp` (`hp` field doubles as tier/weapon index): 1 +B/10 clamp ≤2B, 2 +B/4 clamp ≤B, 3 to B, 4 +B clamp ≤2B, 5 +B clamp ≤5B, 6 full shields.
  - ARMOR tier: 1 to B, 2 to 1.5B, 3 to 2B, 4 to 6B, 5 to 10B (jade), 6 +B/20, 7 +B/10.
  - KEY: `keys++`.
  - AMMO (tier = weapon+1): plasma full; Cannon +5, Laser +8, Rocket +5, Homing +10, Minigun +12, Railgun +10, EMP +1, Nuke +1, DarkHole full.
- `ENT_FLARE`: `cooldown -= dt_ms`, deactivate at ≤0 (6653–6657).
- Enemies (6658–6723):
  - skip if frozen;
  - Hydra regen `+ (dt_ms/180 + 1)` clamped to `max_hp` (6664–6665);
  - Grower +2 max_hp/hp per 500 ms while `max_hp < 420` (6666–6668);
  - Shrinker -1 hp per 600 ms while `hp > 18` (6669–6671);
  - chase if `0.2 < dist < 14.0`, speeds by kind (6673–6684; Rat/Gnat/BabySpider 2.9; Spider/Shrinker 2.4; Goon/Tweedle 1.8; Marine/Lamprey 1.6; Pirate/ArcadeDrone 2.15; YinYang/Beholder 1.65; Menace/HexSentry 0.85; Demon/Sliver/RocketSpider 1.95; Burly/Grower 1.15; Guardian/Vulcan/Hydra 1.25; else 1.55), move when `dist > 1.35`, y scaled ×0.75, positions clamped 0.5..15.5; block check `get_block(floor(...))` skipped for mystical enemies; (note: AI movement uses collision only against the **active chunk** `get_block`, 6690–6697);
  - attack cooldown: melee `dist < 1.4` → `damage_player(6 + (depth>0 ? depth*2 : 0))`, cd 850; ranged `dist < 12.5` except Rat/BabySpider → enemy shot speed 7.5 (RocketSpider 8.5, Singularity 9.5, TON618 10.5), damage `6 + depth*2 + (boss?12 : RocketSpider/Vulcan?6 : 0)`, cd 1500 (Menace/HexSentry 1050, boss 650 / phase-2 480); boss low HP (`hp*2 < max_hp`) fires 2 extra rotated shots (6713–6719).

### Shots update (6728–6896)
- TTL decrement; Homing (`from_player && wep == WEP_HOMING`) steers toward nearest enemy within 12 (6737–6759).
- TTL expiry: player Flare → `ENT_FLARE` (25 s) else `shot_explode`; enemy shots just deactivate (6761–6774).
- Move; out-of-world bounds (`bx < -16 || bx >= 32`, etc.) deactivates (6776–6786).
- Solid block via `world_block_rel`: for player shots Flare creates `ENT_FLARE` (30 s) else `shot_explode`; if `exploded == 0`, burst + `damage_block_at` when block is in active chunk and destructible (6788–6809).
- Player shots: Short Marker destroyed by Plasma within 0.45² (6817–6831); enemy hit sphere `dist² < 0.45`: poison dart applies poison (minigun mode 1) else `dmg > 0` → `damage_entity`, cannon kill-chain retarget nearest ≤28 with same dmg (6851–6877); `shot_explode(..., exclude_idx=ei)`; shot deactivates.
- Enemy shots hit player within `dist² < 0.38`: `damage_player(shot.dmg)` (6887–6893).

---

## 5. Death, respawn, run semantics

### `init_new_game()` — **3826–3988**
- Resets depth stacks' seeds/biomes, `marker_frames_len=0`, inward cache, `deltas`, markers, `cleared_*`, `active_marker=-1`, `delta_head=0`.
- Depth 0 frame: `{bx:8, by:7, bz:8, biome:BIOME_TUTORIAL, parent_block:BLK_YING_PLANET, seed:0x5841525f54555430}` (3872–3875).
- Player at `(8.5, 3.2, 5.2)`, `yaw = HALF_PI`, `pitch = -0.04`, `roll = 0`, `true_up=1`.
- Stats: `hp = max_hp = 100`, `hp_regen = 0`, `shields = max_shields = 25`, `armor = 0`, `max_armor = 1000`, `level = 1`, `xp = 0`, `gold = 40`, `keys = kills = deaths = score_xp = 0`, **`trophies = 1, trophy_mask = 1`** (3907–3908: wipes earned trophies), `singularity_defeated = quasar_drive = k_rescued = 0`, `telekinesis_ms/black_hole_drive_ms/quasar_drive_ms = 0`, `tome_read_mask = 0`.
- Upgrades: `dmg_lvl = rof_lvl = spd_lvl = ammo_cap_lvl = 1`; all per-weapon levels 0; `plasma_regen_lvl/emp_rad_lvl/shield_cap_lvl = 0`; `enemy_kills[40] = 0`; `hazard_cd_ms = 0`.
- Arcade: `arcade_score/timer_ms/target/hits/active = 0`; **`arcade_best` is NOT reset**.
- Multi-hit block buffer `blk_hp_seed/val` zeroed (only seeds/vals; slots keyed by val>0).
- `set_default_ammo_caps()`; `weapon = WEP_PLASMA`; `wep_mode_max = [6,5,4,5,2,2,4,2,3,4]`; `wep_unlocked[i] = (i == WEP_PLASMA || genesis_mode != 0)`; `wep_mode = 0`; plasma full, all other ammo 0.
- `plasma_regen_ms = fire_cd_ms = 0`, `ring_cd_ms = 300`, `spawner_timer_ms = 2400`, `pending_sfx = -1`, `beam/flash/near/target/tome = 0`, `play_ms = 0`, dps fields 0, `autosave_dirty = 0`.
- Ends with `load_current_chunk()` (3982). Settings toggles (`genesis_mode`, `shrink_any`, `icarus_mode`, mutators, LOD, radius, grid) untouched. **`st.rng` is NOT reset** here.

### `respawn_at_tutorial_preserving_progress()` — **3990–4046**
- **Icarus branch (`icarus_mode != 0`, 3991–4009)**:
  - Saves `show_chunk_grid`, `mut_double_monsters`, `mut_no_singleton`, `mut_inf_markers`, `arcade_best`.
  - `init_new_game()`; restores those 5 fields; sets `deaths = 1`; red flash, `SFX_HURT`; "ICARUS PERMADEATH" message. Everything else (level, weapons, upgrades, gold, trophies, tomes) is wiped.
- **Normal branch**:
  - `deaths++`; `gold = max(0, gold - DEATH_GOLD_PENALTY)` (`30`).
  - `hp = max_hp`, `shields = max_shields`, **`armor = 0`**.
  - All ammo zero except Plasma refilled to `max_ammo[WEP_PLASMA]`.
  - Short marker `markers[0].used = 0`; Long markers (slots 1..15) kept.
  - Depth reset 0 with Tutorial frame (4024–4028); `load_current_chunk()`; spawn position reset; `ring_cd_ms = 400`, flash, `SFX_HURT`.
  - **Kept**: level/xp, all global & per-weapon upgrades, unlocked weapons, remaining gold, keys, kills, score_xp, trophies/trophy_mask, tome_read_mask, singularity_defeated/quasar_drive/k_rescued, max/min depth, enemy_kills, all block deltas, cleared masks, long markers, `rng`.
  - Because `load_current_chunk()` clears entities/shots and reapplies cleared masks/deltas, dead enemies stay cleared and mined blocks stay mined.

### Victory / reset / save boundaries
- Victory: Friend K rescue in `use_nearest` (5934–5945) or proximity in `step_simulation` (6534–6548) → `k_rescued=1`, +500 gold, trophy bit 64, `screen = SCREEN_VICTORY`. Mobile modal (lines 2511, 2900–2903): "New Run" calls `init_new_game()` + save.
- Pause menu (`fbw_mobile.goose` 2904–3048): Classic/Genesis toggle flips `genesis_mode` and calls `init_new_game()` + save (2916–2919); Icarus toggle flips `icarus_mode` only (2922); shrink-any, chunk-grid, mutators, LOD/radius/grid toggles save; "Restart Run" calls `init_new_game()` + save (3025–3027); "Reset Save" calls `fbw_reset_save()` (837–859: `fbw_save_delete()`, resets settings/controls, `genesis_mode=0...`, `init_new_game()`, writes fresh save). `arcade_best` survives both Restart Run and Reset Save because `init_new_game` never clears it; `fbw_reset_save` also does not clear it.
- Persistence (`fbw_save_game` 379–581, `fbw_load_game` 583–829, magic `FBW_PAYLOAD_MAGIC_V3 = 0x46425733` line 50, legacy V2 accepted 590):
  - Saved sections: (1) settings/toggles 386–394; (2) control layout 397–404; (3) depth, max/min depth, position/velocity/yaw/pitch/roll 407–418; (4) stats/economy incl. `play_ms` and `rng` 421–448; (5) weapons + ammo + modes + global upgrades 451–463; (6) `pos_stack`/`neg_stack` frames 466–479; (7) markers + `marker_frames` 482–504; (8) cleared seeds/masks 507–522; (9) block deltas 525–544; (10) V3 expansion: icarus/mutators/grid, `plasma_regen_lvl/emp_rad_lvl/shield_cap_lvl`, `arcade_best`, per-weapon upgrade levels, marker `created_ms`, `enemy_kills[40]` 547–573.
  - Not saved: live `entities/shots/particles`, `blk_hp_*`, `screen`, `pending_sfx`, `beam_*`, `dps_*`, `arcade_score/timer/target/hits`, `wep_mode_max` (rebuilt by `init_new_game`), `fps/frame_cnt`, `tome_id`, `near_*`, `target_*`.
  - Load starts with `init_new_game()` (596), overwrites fields with clamps, calls `refresh_derived()` (688, 820), ends with `load_current_chunk()` (823) so entities repopulate subject to `cleared_masks`; `autosave_dirty = 0` (827).
  - RNG seeding: `fbw_mobile_enter` line 866 sets `st.rng = 0x4642575f4d4f4231 ^ (fbw_now_ms() as u64)` once when entering FBW (only if `g_mob.initialized == 0`); saved/restored thereafter. World structure never reads `st.rng` (uses seed hashing 587–599).

---

## 6. Existing roguelite-adjacent systems

| System | Where (core lines unless noted) | Run-scoped or permanent |
|---|---|---|
| Run stats (hp/shields/armor, level/xp, gold, keys, kills/deaths, score_xp, upgrades, weapons/ammo) | `fbw_state` 358–401; `award_xp` 1310; `refresh_derived` 3811; `set_default_ammo_caps` 3789 | Reset by `init_new_game` & Icarus; preserved on normal death; saved |
| Block-pickup upgrades (`BLK_UPG_HP..BLK_UPG_WEP` 36–44) | `collect_upgrade_block` 4075; `check_touch_special_block` 4154; placed e.g. 1706, 1804, 1970–1976, 2529–2558 | Run-scoped; per-chunk permanent via `deltas` |
| Upgrade Station | `handle_upgrade_action` 6211–6291 (choices 1–10; gold 100/200/300; weapon upgrades unlock weapon; Health +20 max HP; Regen +1) | Run-scoped permanent-within-run upgrade |
| Buy Station | `handle_buy_action` 6077–6143 (choices 1–7 ammo 100g each; 8 health to 2B 100g; 9 armor to B 100g; 10 1.5B armor 150g; 11 2B armor 200g) | Run-scoped |
| Sell Station | `handle_sell_action` 6145–6183 (Laser 100→40g, Cannon 50→40g, Rocket 50→40g, Minigun 200→40g, Railgun 20→60g, Nuke 1→80g) | Run-scoped |
| Black Market | `handle_black_market_action` 6185–6207 (100g each: 50 Railgun, 2 EMP, 2 Nuke) | Run-scoped |
| Mutators | `genesis_mode` (blocks enemy spawns 1616/1884/1997/2597/2867/2966/6437 and unlocks all weapons 3949), `shrink_any` (4154, 4342, 5885), `mut_double_monsters` (2647, 6443), `mut_no_singleton` (1350, 1409), `mut_inf_markers` (5781, 5791, 6330) | Saved settings; persist across `init_new_game` |
| Markers / warp | `Marker` 280–293; `drop_marker` 5778–5838 (Short slot 0, 10g when depth>0 & non-genesis & !inf; Long 1..15, 20g); `warp_to_marker` 5840–5864; Plasma destroys short marker 6817–6831; Short TTL 3 h (6330) | Saved; Short cleared on death; warp is instant, no cooldown |
| Fractal scale traversal | `shrink_into_ex` 3494–3656; `shrink_into` 3658; `grow_out_axis` 3662–3779; `grow_in_place` 3781; `ScaleFrame` stacks 334–335; rings `ENT_RING_GREEN/RED/BLUE/PINK/DANGER` | Stack saved; world deterministic from seeds |
| Arcade minigame | `use_nearest` 5968/6041 starts 20 s; `handle_arcade_tap` 6293–6311 (+100 score, +15 gold, +25 xp, trophy 6 at 600); timer in mobile 1843–1851 | `arcade_best` saved & survives reset; score ephemeral |
| Tomes | `tome_title` 5563; `tome_body_line` 5589; `tome_id`; `tome_read_mask` bits 0..23 | Saved; `init_new_game` resets mask |
| Trophies | `award_trophy_id` 761; ids 0–7 + bit 64 | Saved bitmask; `init_new_game` resets `trophies=1, trophy_mask=1` |
| Minimap / chunk grid | `show_minimap`, `show_chunk_grid` flags | Saved settings |
| Cleared entities | `is_entity_cleared` 805; `mark_entity_cleared` 818 | Saved; reset on `init_new_game` |
| Block deltas | `BlockDelta` 271; `record_block_delta` 921 | Saved; reset on `init_new_game` |

Missing concepts: no run seed, no room/encounter or clear-state, no relic/boon inventory, no reward choice, no branching/graph, no permanent meta-unlock currency beyond saved flags/trophies (which are run-reset).

---

## 7. World generation extension points

### Determinism and selection
- Root seed constant `0x5841525f54555430` (3874). Child seeds: `resolve_child_frame_seed(parent_seed, parent_depth, bx,by,bz, blk)` (**1415–1420**) = `hash_block_seed(parent_seed, bx,by,bz, parent_depth+1)`; `hash_block_seed` (594–599) chains `splitmix64` (587) over parent seed and packed coordinates. Special-case: depth -1, block `(8,7,8)` `BLK_YING_PLANET` → `0x5841525f54555430` (Tutorial).
- Biome selection: `pick_biome_for_entry(depth, parent_blk, forced_biome, seed, fallback_biome)` — **1333–1413**:
  - `forced_biome >= 0` wins; air parent keeps `fallback_biome` (or Space/ YingForest); depth<0 → Space; depth 0 → Tutorial;
  - non-shrinkable parent keeps fallback;
  - parent-specific:
    - `BLK_CORE_GATE` → seed%3: 1 TON618, 2 Singleton (unless `mut_no_singleton`), else InnerCore.
    - `BLK_WHITE_FLOWER` → 1/3 NoobFlower else WhiteFlower; `BLK_ALPHA_CUBE` → 1/2 BetaCube else WhiteFlower; `BLK_FLOWER_Y_CORE` → YellowFlower.
    - `BLK_YING_PLANET` → seed%4: 1 YingLibrary, 2 BotanyLab, else YingForest.
    - `BLK_MYLANTIS_M` → 1/3 RedCaves else Mylantis; `BLK_ICE_WORLD` → 1/2 I1Lighthouse else IceWorld; `BLK_DESERT_WORLD` → 1/2 Burlington else DesertWorld.
    - `BLK_INFINITY_RED` → seed%4: I2Mountains, I3Roots, Arcade, SolarSystem.
    - `BLK_BLACK_CUBE` → depth 1 YingForest; seed%4==0 PurpleHouse; else BlackCube.
  - depth 1 always YingForest; generic `seed % 19` table (1393–1412) covering remaining biomes (Singletons excluded by `mut_no_singleton`).
- Block dispatch: `generate_chunk_blocks_to(dst_layer, depth, biome, parent_blk, seed, air_depth)` — **2972–3024**:
  - clears destination (`-1` active, `5` scratch, `1000+nb` neighbor, `10+slot` inward, `0..4` parent);
  - order: `parent_blk == BLK_AIR` → `generate_air_subchunk_blocks` (2872); `depth < 0 || biome == SPACE` → `generate_space_blocks` (1521); `depth == 0 && TUTORIAL` → `generate_tutorial_blocks` (1622); `!is_block_shrinkable(parent_blk)` → `generate_generic_hollow_block` (2660); `biome == TUTORIAL` → tutorial; `YING_FOREST` → `generate_ying_forest_blocks` (1727); `WHITE_FLOWER` → `generate_white_flower_alpha_blocks` (1896); else `generate_interior_biome_blocks` (2560: routes BlackCube 2245, IceWorld 2306, DesertWorld 2370, YellowFlower 2006, Mylantis 2091, InnerCore 2174, else `generate_ext_biome_blocks` 2441).
  - then reapplies `deltas` matching `seed` (3014–3023).
- Entity population is a **separate parallel dispatch** in `load_current_chunk_impl` (3234–3250) — block generator functions and entity populators both hard-code coordinates (e.g. `generate_ext_biome_blocks` centerpieces 2519–2557 vs `populate_interior_biome_entities` spawn coordinates 2588–2658). Adding rooms must update both consistently.
- Neighbor chunks: `resolve_neighbor_chunk(slot, dx,dy,dz)` (**3096–3192**) climbs up to 64 ancestor frames (`pbx/pby/pbz[64]`), regenerates ancestors in scratch to obtain target block/biome/seed, descends with `resolve_child_frame_seed/biome`, writes layer `1000+slot`. `axis_step_at` (3082) limits lateral motion at upper scale frames to coordinates 0 or 15. `neighbor_slot_at_rel(dx,dy,dz)` (3194) and `world_block_rel(bx,by,bz)` (3204, ±3 chunks = coords -48..63) read neighbors.
- Inward subchunk cache: `resolve_subchunk_slot` (3033–3064) hashes `(cseed, blk, depth)` into 256 slots `inward_blocks` (used for inward LOD preview, `get_subchunk_block` 3066, `get_inward_preview_block` 3078); invalidated by `invalidate_inward_cache` (899) on any `record_block_delta` and chunk load.

### Adding deterministic rooms / POIs / run-seeded graph
1. **Run seed hook**: add `run_seed` to `fbw_state`; in `init_new_game` derive the depth-0 frame seed from `run_seed` instead of the constant (3874) and seed `st.rng` from it; keep fallback constant for old saves (old save already stores `seed` in `load_pop_frame` so compatibility is preserved naturally). Neighbor/child seeds then become run-specific automatically through `hash_block_seed`.
2. **Room selection hook**: pure `room_kind_for_chunk(seed, depth, biome)` (new pure Goose fn) called at top of `generate_chunk_blocks_to` (before the dispatch at 2996) and mirrored in the entity dispatch (3234). Choose template by `splitmix64(seed ^ salt) % N`; restrict to interior biomes / non-tutorial / non-space / non-air to preserve existing hubs. Because each chunk's layout is regenerated on reload, do **not** keep mutable room state only in RAM unless persisted; block changes already persist through `deltas` keyed by `seed`.
3. **Structured room templates**: existing per-biome generator functions are self-contained writers into `dst_layer` (`dst_set_block`, `dst_fill_box` 1434, `build_ying_tree_to` 1450). Add new `generate_room_*` functions and route to them from the room hook; keep a central clear zone and coordinate conventions matching entity spawn points. Alternatively branch inside biome generators on a `room_kind` parameter (would require signature changes at ~10 call sites in `generate_chunk_blocks_to`/`step_air_single_axis`/`resolve_neighbor_chunk`/`shrink_into_ex`).
4. **Room entity/encounter hook**: in `load_current_chunk_impl` after the existing populate dispatch (3250), call a new `populate_room_entities(room_kind, depth, seed)` that spawns enemies via `spawn_entity_ex(..., slot_id)` so kills are tracked by `cleared_masks` (per chunk seed, slots 0..31). For room-clear state, either reserve slot bits or add a new persisted table (e.g. `room_cleared_seed[64]`/`room_cleared_mask` or derive "all enemy slots cleared" from `cleared_masks`).
5. **Graph/branching**: neighbor frames are resolved on demand by `resolve_neighbor_chunk`; an encounter graph can be a pure function of `(run_seed, depth, chunk_coords)` rather than stored. If choices must persist, store the small graph in `fbw_state` and in the save stream (see §8).
6. **Inward preview / LOD**: `resolve_subchunk_slot` calls `generate_chunk_blocks_to(10+slot, child_d, cbio, blk, cseed, 0)`; any new generator must accept `dst_layer >= 10` safely (existing `dst_set_block` handles 1000+/10+ layers), and room hooks must not depend on side effects outside `dst` when invoked for previews.

---

## 8. Concrete hook list for adding roguelite systems

### Run/room/relic state to add to `fbw_state`
- Run identity & lifecycle: `run_active: i32`, `run_seed: u64`, `run_index: i32`, `run_floor: i32`, `run_elapsed_ms: i64`, `ascension: i32`.
- Room/encounter: `room_idx: i32`, `room_kind: i32` (0 normal, 1 combat, 2 elite, 3 treasure, 4 shrine, 5 boss, 6 exit), `room_template: i32`, `room_seed: u64`, `room_cleared: i32`, `room_enemy_total: i32`, `room_reward_pending: i32`, `encounter_budget: i32`.
- Boons/relics: fixed arrays like `boon_id: i32[24]`, `boon_stacks: i32[24]`, `boon_count: i32` (Goose fixed arrays avoid resizable-stack constraints) plus scalar multipliers such as `dmg_mult_pct: i32`, `rof_mult_pct: i32`, `speed_mult_pct: i32`, `gold_mult_pct: i32`, `xp_mult_pct: i32`, `elite_chance_pct: i32`, `shop_discount_pct: i32`, `revive_charges: i32`, `reroll_count: i32`.
- Meta persistence (survives `init_new_game`): `meta_currency: i32`, `meta_unlocks: i32` bitmask (or separate array), and keep `arcade_best` as precedent. Decide explicitly which fields `init_new_game` resets; currently it resets nearly everything except settings/toggles and `arcade_best`.

### Hook points in existing functions
- **Seeded RNG**: `init_new_game` (3826) seed `st.rng = splitmix64(run_seed)` and root frame seed (3874); `rng_u32` (601) is the single gameplay RNG; `hash_block_seed`/`splitmix64` (587–599) for pure structure selection. Note `spawn_entity_ex` (1238) and `spawn_burst` (1289–1292) draw from `st.rng`, so strict reproducibility requires either accepting that consumption or moving visual cooldown/jitter to a separate stream field (pure Goose, no C).
- **Enemy scaling**: centralize in `spawn_entity_ex` (1221) (multiply `hp` by room/elite/depth modifiers before assignment); existing depth scalars are scattered at 1617–1618, 1885–1889, 1998–2000, 2598–2641, 2868, 2968, 6469; enemy damage scalars at 6703 and 6709; boss phase-2 at 6706–6720. Elite tagging needs a new field on `Entity` (222) or encoding in `slot_id`/`kind` (add new kind ids outside `is_enemy_kind` ranges carefully or update 784–789 and `entity_label` 5452).
- **Relic/boon effects**:
  - Weapon damage/rate/velocity/speed: `dmg_mul`, `rof_mul`, `vel_mul` (4874–4876) in `fire_weapon`; `apply_thrust` mul (4174) and drive boosts (4176–4177).
  - Incoming damage: `damage_player` (4541) before shield split — add flat/percent reduction or shield-on-hit triggers here.
  - Healing/shield caps: `refresh_derived` (3811), regen block (6366–6407), pickup effects (6560–6613).
  - XP/gold/loot: `award_xp` (1310), `add_gold` (1300), plus direct `st.gold`/`score_xp` writes listed in §2; drop tables in `damage_entity` (4717–4739) and `break_block_at` (4580–4637).
  - Pickup radius: 1.15 at 6550; `trigger_telekinesis` range 11.5 (5705).
- **Room/encounter flow**: chunk enter = `load_current_chunk_impl` (3221–3250); room-clear detection in `step_simulation` enemy loop (6502–6726) or at end of entity update; room rewards can call `award_xp`/`add_gold`/`spawn_entity_ex` and open a new modal screen (add constant after `SCREEN_ARCADE = 15` line 40 and screen handling in `fbw_mobile.goose` `draw_mobile_modal` 2401 / `handle_modal_tap` 2746). Doors/POIs via `BLK_LOCKED_DOOR` pattern in `use_nearest` (5994–6005) and `break_block_at`.
- **Death/win**: death hook = `respawn_at_tutorial_preserving_progress` (3990); centralize victory into a helper called from `use_nearest` (5934–5945) and `step_simulation` (6534–6548); end-of-run can be orchestrated from `fbw_core` (set `screen = SCREEN_VICTORY`/new `SCREEN_RUN_END`) while mobile renders buttons and calls reset/restart (2900–2903, 3023–3029).
- **Persistence boundary**: extend `fbw_save_game`/`fbw_load_game` in `fbw_mobile.goose` (379–829) only through existing stream primitives (`fbw_save_begin/push_i32/commit`, `fbw_load_begin/pop_i32/end`, plus local helpers `save_push_u64`/`load_pop_u64` 349–358 that wrap push/pop). Bump magic to `FBW_PAYLOAD_MAGIC_V4` (e.g. `0x46425734`) and keep V2/V3 decode paths; append new fields **after** existing V3 block and gate them on magic == V4. Save limit is 65536 i32 values (C side, docs/architecture.md). Remember `fbw_load_game` starts from `init_new_game()`, so fields you want persistent must be restored after it; `init_new_game` must clear only run-scoped fields.
- **World generation**: hooks in `generate_chunk_blocks_to` (2972), `load_current_chunk_impl` (3221), `pick_biome_for_entry` (1333), `resolve_child_frame_seed` (1415), `resolve_neighbor_chunk` (3096). All pure Goose; no C changes needed for any generation logic.

### FFI / C-linked constraints (must-follow to avoid unsatisfied link errors)
- `src/fbw_core.goose` has zero imports/externs. **Everything above can be implemented with zero C changes** — keep it that way for roguelite systems: add logic to `fbw_core.goose` and save/load fields to `fbw_mobile.goose` (uses existing `fbw_save_*/fbw_load_*` externs already implemented in both hosts).
- If a new FFI function is unavoidable:
  - Declare it **only** in `src/fbw_bridge.goose` (`extern fn` block lines 7–51; integer-only signature: `i32`/`u32` scalars, fixed-point milli-units for positions, no floats/slices/structs).
  - Implement it in **both** C hosts with C linkage and default visibility:
    1. App host: `main.c` for non-GL functions (existing patterns: `fbw_set_orientation`, `fbw_sound_fx`, `fbw_bgm_*`, `fbw_now_ms`, `fbw_save_*`/`fbw_load_*`), and `fbw_gl.c` (+ prototype in `fbw_gl.h`) for `fbw_gl_*` symbols.
    2. Headless preview host: `tools/fbw_preview/headless.c` (stubs for non-GL externs at ~lines 180–285) and the real `fbw_gl.c` compiled by `tools/fbw_preview/fbw_preview.sh` (staged symlinks to `preview.goose`, `fbw_core.goose`, `fbw_mobile.goose`, `fbw_bridge.goose`, `calc_bridge.goose`, then `preview.c fbw_gl.c headless.c` linked together). A declaration without both implementations fails at link time in the app or in `fbw_preview.sh --build-only`.
  - Do **not** add `export fn` outside `src/calc_main.goose`; exported C entry points are fixed to the existing 8 functions listed in `docs/architecture.md`. Do not invent new C globals or C-side state that the preview host would not have.
  - Do not call non-linked libc/stdlib helpers through `extern fn` without adding them to both hosts; prefer pure Goose arithmetic (this file already implements `sin/cos/sqrt/fabs/clamp` at 504–582).
  - New GL visuals (e.g. relic icons) should reuse existing `fbw_gl_push_*`/`fbw_gl_render_3d` or 2D `fbw_text`/`fbw_box` (in `fbw_bridge.goose`, built on `calc_bridge`); adding a new `fbw_gl_*` extern requires implementing it in `fbw_gl.c` and exposing it through the real GL host (headless links the real `fbw_gl.c`, but `fbw_gl.h` and any new state must also exist there).

---

## 9. Notable audit findings / gotchas

1. `step_simulation` early-returns outside `SCREEN_PLAY` (6314) and `damage_player` ignores damage outside `SCREEN_PLAY` (4542), so all timers/hazards/enemies are frozen in menus, arcade, tome, and victory screens.
2. Weapon self-damage paths (`WEP_DARKHOLE` mode 1 `damage_player(100)` 5023; `WEP_EMP` mode 1 `damage_player(100)` 5382; `WEP_LASER` Disco `damage_player(50)` 5084) run inside `fire_weapon`; if they trigger the death respawn, `fire_weapon` continues executing afterwards on the freshly reset run (e.g. DarkHole then adds ammo, 5024).
3. TON 618 death sets `quasar_drive = 1` but not `singularity_defeated` (4730–4736), while Friend K rescue requires `singularity_defeated != 0` (5935, 6536).
4. `init_new_game` resets `trophies`/`trophy_mask` to 1 (3907–3908) and `tome_read_mask` to 0, but leaves `arcade_best` and `st.rng` untouched; Icarus permadeath preserves only `show_chunk_grid`, three mutators and `arcade_best` (3991–4003).
5. `blk_hp_*` multi-hit buffer (32 entries) is not persisted in `fbw_save_game`; topaz/spawner mining progress resets on save/load, chunk reload (`clear_entities_and_shots` doesn't touch it but `load_current_chunk_impl` regenerates the chunk blocks from seed + deltas, so the block returns with full HP).
6. `explosion_at` only damages destructible blocks inside the active chunk `0..15` (4817–4837); neighbors are untouched. Hitscan rays also stop at `world_block_rel` (which includes neighbors) but only call `damage_block_at` in-chunk (4973, 5105, 5182, 5343).
7. `record_block_delta` (`deltas[2048]` ring, 921) is the only way to persist block changes and is keyed by `cur_seed()`; anything mutating `st.blocks` directly must call it. `deltas` ring overwrites oldest entries when >2048 changes exist.
8. `mut_double_monsters` only acts at 2647–2650 and 6443; other biome populators ignore it.
9. `unlock_all_weapons()` (3818) has no callers; Genesis mode achieves full unlock inline at 3949.
10. World structure is deterministic from the hard-coded root seed `0x5841525f54555430`, whereas gameplay RNG is wall-clock seeded (`fbw_mobile_enter` mobile 866) and persisted; runs are not reproducible without adding a run seed hook in `init_new_game` and save/load.
11. `spawn_entity_ex` uses `st.rng` for `cooldown` even during chunk load, so chunk loading advances gameplay RNG; deterministic run logic should avoid depending on `st.rng` across chunk loads or split visual/cooldown RNG.
12. `is_entity_cleared`/`mark_entity_cleared` masks are 32 bits per chunk seed (`slot_id` 0..31) and the ring holds 256 chunk seeds; dense multi-entity encounters must respect the 32-slot limit per chunk unless extended.
