# 02 — FBW UI / Input / Presentation Audit (with rendered-screen vision review)

Audit of the Fractal Block World (FBW) 2D UI/input/presentation layer, backed by actual rendered frames viewed
with the `read` tool. No source files were modified; only new preview scenarios and PNG outputs were added.

- Sources: `src/fbw_mobile.goose` (3430 lines), `src/fbw_bridge.goose` (87), FBW entry paths in
  `src/calc_main.goose` / `main.c`, dynamic visuals in `fbw_gl.c` / `fbw_gl.h`.
- Existing renders viewed: `fbw_preview_out/tour_play.png`, `tour_pause.png`, `tour_pose.png`, `tour_editor.png`,
  `tour_info4.png`, `tour_sheet.png`, `score540.png`.
- Fresh renders viewed: 16 screens at 1280×720 (`fbw_preview_out/research_*.png`, sheet `research_sheet.png`), 9
  at 640×360 (`fbw_preview_out/small_*.png`, sheet `small_sheet.png`), 13 zoomed crops in
  `fbw_preview_out/crops/`.
- Reproduce: `tools/fbw_preview/fbw_preview.sh --script tools/fbw_preview/scenarios/research_screens.txt` and
  `tools/fbw_preview/fbw_preview.sh --width 640 --height 360 --script
  tools/fbw_preview/scenarios/research_small.txt`.
- The preview replays the app's 2D pass with the same `font8x8.h` advances, `0xRRGGBBAA` alpha blending and CNFG
  rects, so geometry/overlap findings apply to the APK; audio/haptics/a11y are stubbed (behaviour below is from
  code reading).

## 1. What the screens actually look like

### 1.1 Global visual language (observed)

- **Typography:** one 8×8 bitmap font (`font8x8_basic`). HUD/body text is scale 2 ≈16 px tall; modal titles are
  scale 3 ≈24 px. There is no wrapping, clipping, alignment or shrink-to-fit anywhere in FBW.
- **Word-spacing bug (visible everywhere):** the space glyph has `maxcol=-1`, so its advance is `(maxcol+2)*scale
  = 2 px` at scale 2. Every sentence reads run-together. `crops/crop_hud_topleft.png` shows
  `HP100/100SHD25ARM0G40K0T1` and `...FPS6000:00` ("FPS 60 00:00" now reads like "FPS 6000:00"); buy rows read
  `[1]20Cannonammo(100g)`; the guide reads `1.Everyblockcontainsa16x16x16universeinside.` This is the single
  most obvious defect on every screen, including 1280×720.
- **Shapes/colors:** only axis-aligned `fbw_box` rectangles (1 px border, flat translucent fill, sharp corners);
  no rounded corners, shadows, gradients or icons. Palette: panel `0x0B1220F2`, border `0x38BDF8FF`; rows
  `0x1E293BFF` / `0x475569FF`; cyan `0x38BDF8FF`; gold `0xFACC15FF`; green `0x4ADE80FF`; red
  `0x991B1BFF`/`0xF87171FF`; magenta `0xE879F9FF`; slate `0x94A3B8FF`.
- **World behind HUD:** very bright/noisy — the tutorial portal ring saturates the left ~40% of the frame in
  white/cyan, green grid-outlined terrain, yellow cross-textured blocks, grey blocks with pink/cyan/yellow
  window pixels. Panels are translucent (`0xF2` alpha), so world and earlier HUD banners show through.
- **HUD text does not scale with resolution.** It is fixed scale 2 at every size, so 640×360 is proportionally
  twice as crowded as 1280×720.

### 1.2 In-play HUD at 1280×720 (`research_play.png`, `crops/crop_hud_*.png`, `crop_banner_up.png`, `crop_wep_*.png`)

- Top bar `y 0..72` (`top_h=clamp(h/10,56,92)=72`), fill `0x0A101CE0`, border `0x22D3EE80`.
- Line 1 (white): `HP 100/100 SHD 25 ARM 0 G 40 K 0 T 1` at `(12,10)`, pixels `x 12..407, y 8..24`. Run-together;
  SHD/ARM have no maxima.
- Line 2 (cyan): `TutorialIsland LVL 0 Lv1 XP0% FPS60 00:00` at `(12,34)`, pixels `x 12..543, y 34..50`. It nearly
  touches MAP at 960×540 (`score540.png`, button starts x=541) and is hidden under the buttons at 640×360.
- Quick buttons (drawn right-to-left `MENU, INFO, MRK, TRU, RKT, MAP`, `1999-2026`): `btn_w=clamp(w/15,56,86)=85`,
  `btn_h=top_h-14=58`, `y 7..65`, gap 5 → `x 735..1270` at 1280. Labels are at fixed `y=20`, so they sit high
  inside the button (13 px top / 29 px bottom padding, `crops/crop_hud_topright.png`). TRU/RKT indicate ON by
  fill swap.
- Tutorial/status banner: box `x 185..1090, y 80..108`, text starts x=218. HUD is drawn before controls
  (`fbw_mobile_tick_and_draw:1885-1887`), so the `UP` pad (`x 156..213, y 86..131`) overlaps the banner's left
  ~28 px (`crops/crop_banner_up.png`). A second prompt stacks at `y 112..140` right on top of the `DN` pad (`y
  141..186`).
- Crosshair at `(640,360)`: four 8–12 px ticks, white / yellow near prompt / red on target (`2028-2035`).
- Waypoint: 14×14 green box + "MRK Nm", clamped to `y [top_h+44, wep_y1-24]` (`2037-2095`); not visible in
  `research_play.png` (no marker placed).
- Minimap: `x 1158..1262, y 80..184`, 16×6 px cells, gold player cell. Clear of everything at 1280; the Upgrade
  title overflows into its left border.
- Elevation bar: 8 px strip `x 1266..1274, y 188..624`, gold player tick, green marker tick.
- Weapon mode pill: centred `x ~510..770, y 616..637`, `1:Plasma [High-DPA]`, floating 3 px above the weapon strip.
- Weapon strip: `wep_y2=h-8=712`, `wep_y1=640`, `slot_w=(w-34-mod_w)/10=116`, slot i at `x 14+116*i .. 126+116*i`;
  active slot blue/gold, unlocked dark, locked dim; tag `1:PLS` plus ammo `40` (gold on active). `MOD` at `x
  1176..1266, y 640..712` (4 px wider than `mod_w` used by hit-testing; harmless).
- Controls (`compute_default_layout:183-279`): stick box `28..202×448..622` with 52×52 knob; `ROL-
  22..76×86..131`, `ROL+ 86..140×86..131`, `UP 150..204×86..131`, `DN 150..204×141..186`, `BRK
  218..275×577..622`; `FIRE 1169..1256×535..622`, `ALT 1092..1155×559..622`, `SHRK 1189..1256×478..523`, `USE
  1112..1179×478..523`, `GROW 1189..1256×423..468`, `TK 1112..1179×423..468`. Matches the PNG pixel-for-pixel.
  Pads are translucent (`0x70`–`0xD8` alpha), so the bright white/cyan ring washes through the stick/left pads
  in `research_play.png`; `ROL-`/`ROL+` white labels on the brightest scene area have the lowest contrast in the
  frame.

### 1.3 Screen 0 "title" is not implemented

`research_title.png` is byte-identical to `tour_pause.png` (`md5 a454deece4aca30aef2dccfe21bced1c`, 4734 draw
ops). `SCREEN_TITLE=0` (`fbw_core.goose:25`) has no branch in `draw_mobile_modal` (falls into the final pause
`else`, `2679-2743`) and none in `handle_modal_tap`, so screen 0 shows the pause panel whose buttons are dead to
taps (only the generic close-band tap sets PLAY). Nothing in normal play ever sets `SCREEN_TITLE`; treat it as
reserved/unfinished.

### 1.4 Modals at 1280×720 (shared panel `x 250..1030, y 70..650`)

`mw=clamp(w*74/100,440,780)=780`, `mh=clamp(h*84/100,382,580)=580`, centred `(250,70)`. Fill `0x0B1220F2` (alpha
242/255) lets the world and HUD banner **bleed through**: in `research_sell.png`, `research_black_market.png`,
`research_arcade.png`, `research_tome.png`, `research_pause.png` the tutorial banner / "1:Plasma [High-DPA]"
pill / "…OK]!" ghost behind modal text, and the toast itself peeks out as orphaned fragments (`Tuto` left,
`[SHRK]!` right) on every modal screenshot.

| Screen (id) | Render | Observed layout / defects |
| --- | --- | --- |
| Buy (2) | `research_buy.png` | 11 rows `my+48+r*40`, 34 tall (`118..552`); close `590..636`; ~60 px empty band. Title fits. Run-together words; toast fragments at edges. |
| Sell (3) | `research_sell.png` | Rows use 46 px `draw_modal_row` at `my+64+r*44` → **2 px row overlap** (borders collide) while tap height is 40 px (6 px dead strip). Last row ends 400; ~190 px empty. Title spans `272..1002` (28 px from border). |
| Black Market (4) | `research_black_market.png` | 3 rows `134..292`, **~300 px empty panel**. Hit loop `r<4` maps blank `y 302..348` to `handle_black_market_action(4)` → false "Not enough gold!" toast (`fbw_core.goose:6185-6205`). |
| Upgrade (13) | `research_upgrade.png`, `crops/crop_upgrade_title.png` | **Title overflows panel**: 43 chars at scale 3 run `272..~1112`, crossing the border at 1030 and touching the minimap border at 1158 ("GET STRONGER" on the 3D scene). Rows `118+r*40` (34 tall) fit; close `590..636`. |
| Tome (11) | `research_tome.png` | Title (scale 3) + 4 lines at `y 142/176/210/244`; last line ends x≈1000. Resume `590..636`; **~300 px empty**. Banner clearly visible through panel behind title. |
| Victory (12) | `research_victory.png` | Title; 3 full-width rows at `y 210/270/330` (46 tall); huge blank below 376. Toast fragments left/right. |
| Info F1 (6) | `research_info_f1.png` | 5 tabs `264..1014 × 80..112` (labels "F1HELP"… at `tx1+10`); 7 guide lines `126..342`; ~200 px empty. |
| Info F2 (7) | `research_info_f2.png`, `crops/crop_f2_rows.png` | 2×5 grid (cells 369×32). **Row 1 text overflows its cell**: `1:Plasma 40/40 High-DPA` ends x≈643, 6 px past its border (637) and touching column 2's box (starts 643). |
| Info F3 (8) | `research_info_f3.png` | Progress + kill-count lines `126..322`; fits at 1280, empty below. |
| Info F4 (9) | `research_info_f4.png` | 5 slot rows `122..308`; `+ DROP LONG MARKER` / `NEXT PAGE (1/3)` at `542..582`; close `590..636`. Clean at 1280. |
| Info F5 (10) | `research_info_f5.png`, `crops/crop_f5_line.png` | Body line 3 ends x=1025 — **5 px from the border**; no wrap/shrink, anything longer clips. |
| Arcade (15) | `research_arcade.png` | Title fits (to x≈958); score at y 122; 4×3 grid of 180×72 cells at `y 148/228/308` each with a tiny `[ ]` label (visually empty); `PLAY AGAIN (20s)` `546..582`; `EXIT CABINET` `590..636`. |
| Pause (5) | `research_pause.png`, `crops/crop_pause_top.png` | Rows: resume `114..148`; toggles `152..186`, `190..224`, `228..262`; LOD opt `266..300`; sliders `304..338`, `342..376`; buttons `380..414`, `418..452`; **~198 px empty below y=452**. `AUTO-SAVE: ON` ends x≈1020 (8 px margin) and sits over ghosted tutorial toast. |
| Editor (14) | `research_ui_editor.png`, `tour_editor.png` | Full-screen overlay: top toolbar `y 0..72` with `[-][+][ALL-][ALL+][DEF][SAVE]` at `x ~800..1272`; selected FIRE outlined with corner handles; `WEAPON BAR AREA` at `(22,662)`; **weapon strip not drawn in editor**, only the footprint box. |

### 1.5 640×360 layout (`small_sheet.png`, `small_*.png`, `crops/crop_small_*.png`)

Minimum clamps make 640×360 visibly broken:

- **HUD covered by quick buttons** (`small_play.png`): line 2 is 527 px wide (ends 543) but buttons start at
  x=269; only "TutorialIslandLVL0…" survives; line 1 is cut at "HP 100/100SHD 25ARM …".
- **Tutorial toast clipped + colliding**: `(640-tw)/2` goes negative, the gold line is clipped at both screen
  edges and runs through `ROL-`/`ROL+`/`UP` (`rol_y1=top_h+14=70`, banner `y 64..92`); the second banner
  overlays `TK/GROW/USE/SHRK`.
- **Weapon strip unreadable**: `slot_w=54` vs ~84 px tags → `1:PLS 2:CAN 3:LSR …` all overprint
  (`crops/crop_small_wep.png`).
- **All modals taller than the screen**: `mh=clamp(360*.84,382,580)=382 > 360`, so `my=-11`; titles overlap the
  top bar/buttons and bottom rows are cut (`small_pause.png`).
- **Pause** (`small_pause.png`, `crops/crop_small_pause_sliders.png`): title overlaps top-left HUD; `AUTO-SAVE:
  ON` overlaps MENU; tracks begin at `mx+42%=281` while labels reach ~300, so tracks are drawn **straight over
  the labels** ("LOD DIST: 4/7" struck through, "CHUNKS" covered).
- **Buy/Upgrade lose rows** (`small_buy.png`, `small_upgrade.png`): `CLOSE STATION` (`311..357`) is painted over
  rows 7–10 running off-screen; Buy `[8]–[11]` (armor/health packs) and Upgrade `[8]–[10]` (DarkHole, health
  cap/regen) are **unreachable**; scale-3 titles clip at the right edge.
- **F2** (`small_info_f2.png`): tabs spill past the panel; row text hard-clipped ("1:Plasma 40/40 HH", "2:Cannon
  [LOCKE").
- **Arcade** (`small_arcade.png`): title clipped; `PLAY AGAIN` row (`267`) overlaps the bottom grid row
  (`211..275`) by 8 px, visibly shortening row 3.
- **Victory/Tome** (`small_victory.png`, `small_tome.png`): titles and all body lines overflow the panel and
  screen (tome line 1 cut at "…imprisoned").
- **Editor** (`small_ui_editor.png`, `crops/crop_small_editor_top.png`): `-`/`+` start at x=271 while the
  instruction line runs to ~385, so "Tap control, drag to move, -/+ resize" is hidden behind `-`.

## 2. Code map

### 2.1 Entry / frame flow

- `calc_main.goose:284-302 goose_handle_pointer` → mode 2: `fbw_mobile_pointer(x,y,pid,ev_type)`, then polls
  `fbw_should_exit_to_calc()` (save, BGM stop, clear flag, mode 0, `fbw_set_orientation(0)`).
- `calc_main.goose:304-317 goose_handle_touch`: single-touch fallback, pid 0.
- `calc_main.goose:509-519 goose_draw`: mode 2 → `fbw_mobile_tick_and_draw(w,h)` + same exit handling.
- `calc_main.goose:550-564 goose_handle_back`: in FBW saves; `screen != PLAY` → `PLAY`, else → `PAUSE` (B can
  never open pause from a modal).
- `calc_main.goose:579-581 goose_handle_key`: returns 0 immediately in FBW — no keyboard/gamepad input.
- `main.c:1105-1170`: Back (4) → `goose_handle_back`; `HandleButton` (down→1, up→0, `pid=button`); `HandleMotion`
  (ev 2, `pid=mask`); `fbw_mobile_pointer` clamps pid 0..9.

### 2.2 Screen state machine (`fbw_core.goose:25-40`)

`SCREEN_TITLE 0, PLAY 1, BUY 2, SELL 3, BLACK_MARKET 4, PAUSE 5, INFO_F1..F5 6..10, TOME 11, VICTORY 12, UPGRADE
13, EDIT_UI 14, ARCADE 15` (in `fbw_state.screen`).

- `fbw_mobile_tick_and_draw:1804-1892`: recomputes layout on size change; `dt` clamped 1..50 ms; FPS every 500 ms;
  **simulation/controls only when `screen==PLAY`** (`step_mobile_controls`, `step_simulation`,
  `resolve_pending_neighbors(20)`, autosave at dirty≥3.5 s or every 15 s); otherwise only `anim_ms`, `msg_ms`,
  arcade timer. Then `fbw_gl_set_lod_config`, `sync_chunks_to_gl`, `sync_inward_to_gl`, `sync_dynamic_to_gl`,
  `fbw_gl_set_viewport/camera`, `fbw_gl_render_3d`. 2D pass: `EDIT_UI` → `draw_ui_editor_overlay`; else
  `draw_mobile_hud` + (`PLAY` ? `draw_mobile_controls` : `draw_mobile_modal`).
- Transitions live in `fbw_core`: `use_nearest:5923-5990` (BUY/SELL/BLACK_MARKET/UPGRADE/ARCADE/TOME/VICTORY),
  `step_simulation:6313-6314` guard, `damage_player:4541-4569` auto-respawn (no death screen).

### 2.3 Layout math (`fbw_mobile.goose:183-343`)

- `compute_default_layout(w,h)` (183-279): `min_dim=min(w,h)`, `u=clamp(min_dim/12,36,92)`,
  `top_h=clamp(h/10,56,92)`, `wep_y2=h-8`, `wep_y1=wep_y2-clamp(h/10,48,76)`, `stick_r=clamp(u*145/100,74,150)`,
  `stick_cx=28+stick_r`, `stick_cy=wep_y1-18-stick_r`, pad `bw=clamp(u*95/100,54,110)`,
  `bh=clamp(u*75/100,44,84)`, `gap=10`, `fire_sz=clamp(u*145/100,84,156)`, `alt_sz=clamp(u*105/100,62,118)`,
  `fire_x2=w-24`, `fire_y2=wep_y1-18`. At 1280×720 vs 640×360: `u 60/36`, `top_h 72/56`, `wep_y1 640/304`,
  `stick_r 87/74`, pad `57×45/54×44`, fire `87/84`, alt `63/62` — controls barely shrink at 360p.
- `apply_ctrl_box_h` (281-305): per-control scale 50..220 %, offset `ox*w/1000`, `oy*h/1000`, clamp
  `[4,w-4]×[top_h+4,wep_y1-4]`, min 28×24.
- `compute_mobile_layout` (307-339): default + custom stick scale/offset (min 36, max `min_dim/3`) + 11 box controls.
- `in_box` (341-343) inclusive.
- Modal geometry duplicated three times (`draw_mobile_modal:2403-2406`, `handle_modal_tap:2750-2753`, PTR_MOVE
  pause drag `3402-3405`): `mw=clamp(w*74/100,440,780)`, `mh=clamp(h*84/100,382,580)`, centred. **The `382`
  floor causes the 360p clipping.**

### 2.4 HUD draw structure (`draw_mobile_hud:1954-2243`)

| Lines | Widget |
| --- | --- |
| 1958-1972 | Top bar + line 1 (`buf_str/buf_int/buf_pad2`, 160 B buffers, `len<158`) |
| 1974-1991 | Line 2 (biome, depth, Lv, XP%, FPS, mm:ss, DPS, QSR/BH-DRV, GEN) |
| 1993-2026 | Six quick buttons, right-to-left, fixed text `y=20` |
| 2028-2035 | Crosshair ticks |
| 2037-2095 | 3D-projected waypoint (camera-basis math duplicated from `step_mobile_controls`) |
| 2098-2125 | Banner stack at `banner_y=top_h+8`, 32 px each: status msg → near prompt → ring prompt |
| 2127-2144 | Target name / HP banner (204 px wide, 9 px bar) |
| 2146-2171 | Minimap (if `show_minimap && w>=600`) |
| 2173-2190 | Elevation bar `x w-14..w-6, y top_h+116..wep_y1-16` |
| 2192-2207 | Weapon mode pill at `cx`, `y wep_y1-24..wep_y1-3` |
| 2209-2243 | 10 weapon slots + `MOD` |

Helpers: `buf_str/buf_int/buf_pad2` (1898-1952), `fbw_box`/`fbw_text`/`fbw_text_w` (`fbw_bridge.goose:53-87`).

### 2.5 Pointer routing & hit-testing (`fbw_mobile_pointer:3293-3430`)

1. `EDIT_UI` → `handle_edit_ui_pointer`, return.
2. `PTR_DOWN` on non-PLAY: mark pointer active, `handle_modal_tap(x,y)`, drain SFX.
3. `PTR_DOWN` in PLAY: `handle_top_bar_tap` (any `y<=top_h` swallowed; MENU→INFO→MRK→TRU→RKT→MAP leftwards with
   `btn_w=clamp(w/15,56,86)`), then weapon strip (`x>=14+10*slot_w+2` → cycle mode; else slot
   `clamp((x-14)/slot_w,0,9)` unlock/select/cycle), then pads
   FIRE→ALT→USE→SHRK→GROW→TK→UP→DN→BRK→RL→RR→stick(±24 px halo)→ else `ACT_LOOK`. Immediate actions fire on down
   (`fire_weapon`, `use_nearest`, `shrink_targeted_block`, `grow_in_place`, `trigger_telekinesis`,
   `apply_brake`).
4. `PTR_MOVE`: pause LOD drag (`3401-3417`), `ACT_LOOK` yaw/pitch (`0.0042 rad/px`, pitch ±1.35), `ACT_STICK` →
   `recompute_held_flags`.
5. `PTR_UP`: clear pointer, recompute held flags.

Defects:
- **Pause LOD drag band mismatch**: slider drawn `my+234..my+268` (`2696-2715`), down hit `my+234..my+268`
  (`2962`), but drag updates only for `y in [my+206,my+242]` (`3409`) → only top 8 px of the 34 px bar drags,
  and dragging in the LOD OPT row above also changes it. View-dist slider has no drag handling.
- **Row hit-tests ignore x** (`2771-2813`, `2848-2873`): any x inside the modal at a row's y triggers it,
  including the 18 px margins.
- **Black Market dead-row tap** (`2805-2812`, `r<4`) → action 4 → false "Not enough gold!".
- Sell draws 46 px rows @44 px but hit-height is 40 px.
- Generic outside-tap (`2755-2762`) closes any modal to PLAY (saves only for PAUSE); generic close-band tap
  (`2764-2768`) closes any screen except PAUSE/VICTORY before per-screen branches.
- Coordinates are raw pixels (same space as layout; no density scaling).

### 2.6 Modal code map (`draw_mobile_modal:2401-2744`, `handle_modal_tap:2746-3049`)

Shared: `draw_modal_btn` (2385: box + left-padded label), `draw_modal_row_h(mx,y,mw,rh,label,fill,text)` (2391:
`mx+18..mx+mw-18`, text at `mx+30, y+(rh-16)/2`), `draw_modal_row` (2397: 46 px). Draw/tap ranges: BUY 2410-2425
/ 2770-2780; UPGRADE 2426-2453 / 2781-2791; ARCADE 2454-2483 / 2875-2899; SELL 2484-2493 / 2792-2802;
BLACK_MARKET 2494-2500 / 2803-2813; TOME 2501-2510 (closed by generic band); VICTORY 2511-2518 / 2900-2903 (rows
@210/270/330); INFO_F1..F5 2519-2678 / 2814-2874 (tabs `tw=(mw-48)/5` @ `mx+14+i*(tw+5)`; F2 grid; F4 pages + 2
buttons); PAUSE 2679-2743 / 2904-3048 (3+3 button columns, 2 sliders, two-tap `confirm_reset`).

### 2.7 UI editor (`draw_ui_editor_overlay:2308-2383`, `handle_edit_ui_pointer:3173-3291`, `hit_test_control:3156-3171`, `ctrl_center_from_layout:3141-3154`)

12 controls (`NUM_CTRLS`), `ctrl_scale/ox/oy` in `MobileController` (save section 2, clamped 50..220 / ±850).
Hit order FIRE, ALT, USE, SHRK, GROW, TK, UP, DN, BRK, RL, RR, STICK; toolbar hit order SAVE, DEF, ALL+, ALL−,
`+`, `−` with `bw_sm=clamp(w/18,44,62)`, `bw_md=clamp(w/14,56,78)`, `bw_sv=clamp(w/10,80,112)`, `bh=top_h-12`.
Drag converts target centre − default centre into per-mille `ox/oy`, recomputes layout, sets `autosave_dirty`.
Names via `ctrl_name:167-181`.

### 2.8 Save/load high-level (`fbw_save_game:379-581`, `fbw_load_game:583-829`)

Stream FFI `fbw_save_begin/push_i32/commit`, `fbw_load_begin/pop_i32/end`, `fbw_save_delete/exists`
(`fbw_bridge.goose:16-23`); cap 65536 i32 (`main.c:127`, `headless.c:192`). Payload: magic
`FBW_PAYLOAD_MAGIC_V3` (V2 still loadable), then strictly sequential: (1) settings 8×i32; (2)
`NUM_CTRLS`×(scale,ox,oy); (3) depth, pos×1e5, vel×1e4, yaw/pitch/roll×1e5; (4) stats/economy incl. `play_ms`
and `rng` as u64 via two i32; (5) weapon/global levels + `NUM_WEAPONS`×(unlocked,ammo,max_ammo,mode); (6)
fractal stacks: `pos_cnt` frames + `neg_cnt` frames, `ScaleFrame` = bx,by,bz,biome,parent_block,seed(u64) (7
i32); (7) markers: active + frame-array length + frames, `MAX_MARKERS`×11; (8) cleared chunks; (9) block deltas;
(10) V3 expansion: mutators, plasma_regen/emp_rad/shield_cap/arcade_best levels, `NUM_WEAPONS`×4 weapon levels,
`MAX_MARKERS`×created_ms(u64), 40 enemy kill counters. Loader validates magic/cnt≥80, clamps all values, aborts
to `init_new_game()` on bad stack counts (`692-695`, `703-707`) or marker length (`717-721`), then
`load_current_chunk()` and collision nudge (`824-826`). `fbw_mobile_save_now:831`, `fbw_reset_save:837`,
`fbw_mobile_enter:861`. **New run state (relics, boons, dust, floor) must be appended in both functions in the
same order behind a bumped magic (e.g. V4 + `magic==V4` conditional read)** because load is sequential. (Depth:
`03-fbw-progression-save-audit.md`.)

### 2.9 Sound gap

`SFX_CLICK=0` (`fbw_core.goose:183`) but `main.c:666-669 fbw_sound_fx` ignores `kind<=0`. Every UI action that
only calls `fbw_sound_fx(SFX_CLICK)`/`queue_sfx(SFX_CLICK)` (weapon select/mode cycle, pause toggles, editor ±,
black-market rows) is **silent on device**; only kinds 1..12 play.

## 3. `fbw_gl.c` / `fbw_gl.h` — dynamic visuals available

- Bridge (`fbw_bridge.goose:25-51`): viewport/camera/chunk+parent+neighbor+inward quads/LOD config/render
  opts/lights, `fbw_gl_clear_dynamic`, `fbw_gl_push_entity(kind,x_mm,y_mm,z_mm,hp,max_hp,freeze_ms)`,
  `fbw_gl_push_shot(x,y,z,rgb)`, `fbw_gl_push_particle(x,y,z,rgb)`, `fbw_gl_push_beam(active,x1..z2,rgb)`,
  `fbw_gl_render_3d`. All integer-only.
- Caps: `MAX_ENTS 96`, `MAX_SHOTS 72`, `MAX_PARTS 72`, `MAX_LIGHTS 6`, `MAX_DYN_VERTS 32768`
  (`fbw_gl.c:141-144,116`); cube = 36 verts, ring = 336 verts. Core matches at 96/72/72
  (`fbw_core.goose:14-16`).
- `sync_dynamic_to_gl:1621-1724` pushes entities, shots, particles, then **only** `markers[0]` beacon
  (`1667-1675`), beam, render opts, and lights (headlamp + ≤5 flares + beam light ≤6). Because the beacon is
  pushed after entities it is silently dropped when 96 entities are active.
- `build_dynamic_verts` (`fbw_gl.c:2034-2192`) renders **cubes and vertical rings only**, colour/size chosen per
  `kind` in C: rings `ENT_RING_GREEN..PINK` + `DANGER` (2045-2057, inner ring within 60 units);
  `ENT_MARKER_BEACON` green bobbing cube+ring; `ENT_FLARE` pulsing amber cube+ring; enemies `IS_ENEMY_KIND(k)` =
  5..14 or 24..38 (`fbw_gl.c:114`) with colour table (2085-2110), size class 0.22..0.78 (2073-2081), freeze tint
  (2116-2120), torso+head+wing cubes and per-kind rings (Beholder/Hydra, Singularity/Guardian/Grower/Shrinker,
  TON618 double ring), culled beyond 40 units; pickups 15..20 (`IS_PICKUP_KIND`, style 2 bob+orbit cube,
  `FRIEND_K` extra ring); **unknown kind ≥39** → one 0.33 grey `(200,200,200)` cube, style 9, no
  appendages/ring/bob; shots 0.14 cubes in `rgb`; particles 0.085 cubes in `rgb`; beam 0.085 sheath + 0.036
  white core.
- Material `style` integer part selects shader look (`fbw_gl.c:436-567`): 0 plain, 1 core, 2 pickup cross, 3
  sheen, 4 grass, 5 wood, 6 gold-trim, 7 strata, 8 fleck, 9 glossy rim (default dynamic), 10..14 emblems, 15+
  emissive/magma/grid; face id added as fraction (`style + FACE_*`). Colour comes from vertex RGB; there is **no
  per-entity colour/scale API** (derived from `kind`) and **no 3D floating text** — all labels are CNFG 2D.
- New roguelite props need **no new FFI**: reuse existing kinds, or add an `ENT_*` kind in `fbw_core.goose` + a
  branch in `fbw_gl.c:build_dynamic_verts` (and `IS_ENEMY_KIND`/`IS_PICKUP_KIND` if it should behave like
  those). `fbw_gl.c` compiles into both APK and preview, so that is link-safe. Remember the shared 96-entity
  cap.

## 4. Prioritized issues (evidence-backed)

1. **Space glyph = 2 px** (`font8x8.h` space; `main.c`/`headless.c` `draw_char_bmp` advance `(maxcol+2)*scale`).
   Fix in the text advance (special-case `' '`) or pad spaces in `fbw_text`.
2. **Modal min height 382 > 360** (`2403-2406`, `2750-2753`, `3402-3405`) breaks all modals at 640×360.
3. **Upgrade title overflow at 1280** (`2428`) across panel border and minimap.
4. **HUD text vs quick buttons ≤960** (line 2 ends x=543; buttons start x=541 at 960, 269 at 640).
5. **Weapon strip tags overlap at 640** (54 px slots vs ~84 px tags).
6. **Pause slider labels/tracks overlap at 640**; LOD drag only on top 8 px (`3409`); view-dist not draggable.
7. **Toast/bleed**: UP pad over banner; modal alpha `0xF2` ghosts banner/world through text; toast peeks around
   panels.
8. **Sell row overlap + dead tap strips; Black Market false "Not enough gold!"; row hit-tests ignore x.**
9. **F2 row 1 overflows cell at 1280; F5 line 3 is 5 px from border; no wrap/truncate helper.**
10. **SCREEN_TITLE dead code** rendering pause with dead buttons; **no keyboard input in FBW**; **SFX_CLICK=0
    silently dropped**; top-bar labels not vertically centred.

## 5. Extension points & link-safety rules

### 5.1 Pure-Goose (no C/FFI change; safe for APK + preview)

- New screen: add `const SCREEN_X: i32 = 16;` at `fbw_core.goose:25-40` (04 design reserves 16..20); set
  `st.screen` in core (`use_nearest:5964-5990`, respawn `3990-4046`, boss kill ~6545); add `else if st.screen ==
  SCREEN_X` **before** the pause `else` at `draw_mobile_modal:2679` using
  `fbw_box/fbw_text/fbw_text_w/draw_modal_btn/draw_modal_row_h`; add a branch in `handle_modal_tap` before the
  PAUSE block, and either exclude the screen from the generic close-band check (`2764-2768`) or keep buttons
  above `my+mh-60`. New top-bar/strip buttons must mirror draw and hit loops (`1999-2026`/`3088-3139`,
  `2209-2243`/`3318-3341`).
- HUD widget: draw in `draw_mobile_hud:1954-2243`; if interactive, test it at the top of `PTR_DOWN` in
  `fbw_mobile_pointer` before the `ACT_LOOK` fallback, using the same `g_mob.lay` geometry. Buffers are 160 B
  (`buf_*` cap 158); `set_status_msg` caps at 127 chars (`fbw_core.goose:645-655`).
- Text fit/wrap: local helper using `fbw_text_w(s,scale)` + shrink loop (`while fbw_text_w(s,sc)>max_w && sc>1 {
  sc-=1; }`), or manual line breaks. Measuring then drawing is safe (each call restages the text buffer).
- New layout constants belong in `compute_default_layout` / `compute_mobile_layout`; `tick_and_draw:1806-1808`
  recomputes on resize.
- New persisted run fields: append to both save/load under a new magic; use `save_push_u64/load_pop_u64` for 64-bit.
- Audio: reuse `queue_sfx` kinds 1..12 (kind 0 ignored). Haptic calls need C work (none exist in FBW today).

### 5.2 Anything needing new C symbols — wire in BOTH builds

The APK links `calc_main.c + main.c + crash.c + fbw_gl.c`; the preview links `preview.c (preview.goose + 4 Goose
modules) + fbw_gl.c + tools/fbw_preview/headless.c` **without `main.c`**.

- **Never add an `extern fn` to `fbw_bridge.goose` (or any Goose module) without an implementation in `fbw_gl.c`
  (GL symbols) or `main.c` (platform symbols) AND a matching stub in `tools/fbw_preview/headless.c`.** Missing
  the preview stub breaks `fbw_preview.sh` at link; missing the app side breaks the APK/lib.
- Prefer reusing existing externs: `fbw_gl_push_entity/shot/particle/beam/light` plus a branch in `fbw_gl.c` cover
  data-driven 3D props with no header/bridge churn (keep `fbw_gl.h` comments in sync if the contract changes).
- `fbw_sound_fx(kind)` already accepts 1..12; new sound kinds only need editing `main.c`'s SFX bank (preview stub
  is a no-op, no link risk).
- A new `.goose` module under `src/` must be added to the symlink loop in `tools/fbw_preview/fbw_preview.sh:23-25`
  (`fbw_core/fbw_mobile/fbw_bridge/calc_bridge.goose` only today).
- Exported entry points stay limited to `src/calc_main.goose`; `tools/fbw_preview/preview.goose` already exports
  `preview_pointer`, `preview_set_screen`, `preview_tick`, `preview_enter`, `preview_set_flag` for testing new
  screens without new exports.

## 6. Where roguelite UI fits (measured against the renders)

- **Run/relic/floor ribbon (modifiers, relics, floor):**
  - Do **not** draw an 18 px ribbon directly under the top bar as-is: at 640×360 left pads start at `top_h+14` (70)
    and banners at `top_h+8` (64); even at 1280 the banner starts y=80. It would collide with `ROL-`/`ROL+`/`UP`
    and the tutorial toast.
  - Safe options: (a) grow the top bar (`top_h=clamp(h/8,64,96)`) and add a third row of relic chips at `y 54..70`;
    left pads and right cluster derive from `top_h` so they shift automatically; (b) horizontal chip row above
    the weapon strip left of the mode pill: at 1280 `BRK` ends x=275, pill starts ~x=510, band `y 616..636` fits
    ~5 chips (x 290..490) + `+N`; (c) vertical stack below minimap (`x w-210..w-30, y top_h+120..~420`) is clear
    at 1280/960 but overlaps `TK/GROW` (start y=423 at 1280, y=92 at 640). At 640×360 only (a)/(b) fit
    compactly; hide full labels below w<900.
  - Floor indicator: top-centre `x ~450..735, y 8..30` is free at 1280×720 and 960×540 (line 2 ends 543, buttons
    start 735/541) but covered by buttons at 640; fall back to prefixing HUD line 2 (`F3/12`), which already
    prints `LVL 0`.
- **Boon-choice / relic modal (`SCREEN_RELIC 17`, `SCREEN_RUN_SUMMARY 16`):** panels are currently 190–300 px
  empty (pause has ~198 px free below y=452), so 3-card layouts fit `mx+22..mx+mw-22` × `my+56..my+mh-70`: e.g.
  232×300 cards at 1280 (138×220 at 640). Must lower the modal minimum height (e.g. `mh=clamp(h*84/100,280,580)`
  or per-screen `mh`), otherwise `my=-11` at 640×360 hides buttons. Scale-3 titles overflow past ~40 chars at
  1280 and ~24 chars at 640 (observed with Upgrade); use scale 2 headings or a shrink helper. No wrap helper
  exists — insert manual line breaks; word spacing bug must be fixed first or cards will read run-together. If
  the bottom `my+mh-60..my+mh-14` band means something other than close, add the screen to the exclusion list at
  `2764-2768`.
- **Death summary (`SCREEN_RUN_SUMMARY 16`):** reuse Victory layout (`research_victory.png`): scale-3 title
  `my+18`, one summary line `my+74`, full-width `draw_modal_row` rows at `my+140/+200/+260`, hit-test by y like
  `2900-2903` (Victory is exempt from the generic close band). Hook core
  `respawn_at_tutorial_preserving_progress:3990` to set the new screen instead of instant respawn; simulation
  already stops on non-PLAY screens.
- **Boss bar:** existing target HP is a 204 px banner at `banner_y` (y 112 with toast, 80 without) with a 9 px red
  bar (`2127-2144`). A dedicated boss strip fits at `y top_h+8..top_h+44`, centred, `width=min(w*55/100,560)`,
  drawn in `draw_mobile_hud`; advance the existing `banner_y` cursor by 40 px while it is shown (stack already
  supports this at 2098). At 640×360 `top_h+8=64` overlaps left pads — either skip below w<800 or draw it just
  above the weapon pill. Use opaque fill + 1 px border (translucent panels visibly ghost the bright world). No
  new FFI: `ENT_SINGULARITY`/`ENT_TON618_BOSS` and `target_hp/target_max_hp` already exist; show phase/state via
  text + border colour, not hue alone.

## 7. Artifacts

- New scenarios: `tools/fbw_preview/scenarios/research_screens.txt` (16 captures, 1280×720),
  `tools/fbw_preview/scenarios/research_small.txt` (9 captures, 640×360).
- New PNGs: `fbw_preview_out/research_*.png` (`play`, `title`, `play2`, `buy`, `sell`, `black_market`, `pause`,
  `info_f1..f5`, `tome`, `victory`, `upgrade`, `ui_editor`, `arcade`), `research_sheet.png`, `small_*.png`,
  `small_sheet.png`, crops in `fbw_preview_out/crops/`.
- All images were viewed with `read` (individually or via contact sheets); observations in §1 come from those renders.
