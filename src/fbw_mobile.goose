// fbw_mobile.goose — Mobile touch controls, HUD, modals, and GLES world sync for Fractal Block World.

import calc_bridge;
import fbw_bridge;
import fbw_core;

const MAX_POINTERS:     i32 = 10;
const MAX_INWARD_GL:    i32 = 256;
const MAX_L1_INWARD_GL: i32 = 64;
const LOD_NORM_L0_CAP:  i32 = 64;
const LOD_NORM_L1_CAP:  i32 = 16;

// Touch event kinds matching main.c
const PTR_UP:   i32 = 0;
const PTR_DOWN: i32 = 1;
const PTR_MOVE: i32 = 2;

// Action pad IDs
const ACT_NONE:   i32 = 0;
const ACT_STICK:  i32 = 1;
const ACT_LOOK:   i32 = 2;
const ACT_FIRE:   i32 = 3;
const ACT_ALT:    i32 = 4;
const ACT_USE:    i32 = 5;
const ACT_SHRINK: i32 = 6;
const ACT_GROW:   i32 = 7;
const ACT_UP:     i32 = 8;
const ACT_DOWN:   i32 = 9;
const ACT_BRAKE:  i32 = 10;
const ACT_ROLL_L: i32 = 11;
const ACT_ROLL_R: i32 = 12;
const ACT_TK:     i32 = 13;

// Editable UI Control IDs
const NUM_CTRLS:  i32 = 12;
const CTRL_STICK: i32 = 0;
const CTRL_FIRE:  i32 = 1;
const CTRL_ALT:   i32 = 2;
const CTRL_USE:   i32 = 3;
const CTRL_SHRK:  i32 = 4;
const CTRL_GROW:  i32 = 5;
const CTRL_TK:    i32 = 6;
const CTRL_UP:    i32 = 7;
const CTRL_DN:    i32 = 8;
const CTRL_BRK:   i32 = 9;
const CTRL_RL:    i32 = 10;
const CTRL_RR:    i32 = 11;

const FBW_PAYLOAD_MAGIC:    i32 = 0x46425732; // 'FBW2' legacy
const FBW_PAYLOAD_MAGIC_V3: i32 = 0x46425733; // 'FBW3' expanded
const FW_RUN_BLOCK_MAGIC:   i32 = 0x52554E21; // 'RUN!'
const FW_RUN_BLOCK_VER:     i32 = 1;
// Exact i32 slots pushed by the appended run/meta block (incl. magic + ver):
// 283 slots as written by fbw_save_game (7 u64 fields expand to 2 slots each).
// The trailing run_revives_used slot is append-only; older 282-slot blocks load
// it as 0 via fbw_load_pop_i32()'s exhausted-buffer fallback.
const FW_RUN_BLOCK_SLOTS: i32 = 283;

struct ModalRect {
    mx: i32,
    my: i32,
    mw: i32,
    mh: i32,
}

struct TouchPointer {
    active:  i32,
    role:    i32,
    start_x: i32,
    start_y: i32,
    cur_x:   i32,
    cur_y:   i32,
    last_x:  i32,
    last_y:  i32,
}

struct MobileLayout {
    w:        i32,
    h:        i32,
    stick_cx: i32,
    stick_cy: i32,
    stick_r:  i32,
    // Action rectangles [x1, y1, x2, y2]
    fire_x1: i32, fire_y1: i32, fire_x2: i32, fire_y2: i32,
    alt_x1:  i32, alt_y1: i32, alt_x2: i32, alt_y2: i32,
    use_x1:  i32, use_y1: i32, use_x2: i32, use_y2: i32,
    shk_x1:  i32, shk_y1: i32, shk_x2: i32, shk_y2: i32,
    grw_x1:  i32, grw_y1: i32, grw_x2: i32, grw_y2: i32,
    tk_x1:   i32, tk_y1: i32, tk_x2: i32, tk_y2: i32,
    up_x1:   i32, up_y1: i32, up_x2: i32, up_y2: i32,
    dn_x1:   i32, dn_y1: i32, dn_x2: i32, dn_y2: i32,
    brk_x1:  i32, brk_y1: i32, brk_x2: i32, brk_y2: i32,
    rl_x1:   i32, rl_y1: i32, rl_x2: i32, rl_y2: i32,
    rr_x1:   i32, rr_y1: i32, rr_x2: i32, rr_y2: i32,
    wep_y1:  i32, wep_y2: i32,
    top_h:   i32,
}

struct MobileController {
    initialized:       i32,
    last_ms:           i32,
    want_exit_to_calc: i32,
    ptrs:              TouchPointer[10],
    lay:               MobileLayout,
    // Chunk + Inward LOD cache for dirty detection
    sync_depth: i32,
    sync_rev:   i32,
    sync_force: i32,
    // Transient incremental chunk/neighbor sync bookkeeping (not saved)
    sync_active_rev:   i32,
    sync_parent_valid: i32[5],
    sync_parent_bx:    i32[5],
    sync_parent_by:    i32[5],
    sync_parent_bz:    i32[5],
    sync_parent_biome: i32[5],
    sync_parent_seed:  u64[5],
    sync_nb_valid:     i32[342],
    sync_nb_gen:       i32[342],
    sync_nb_dx:        i32[342],
    sync_nb_dy:        i32[342],
    sync_nb_dz:        i32[342],
    sync_nb_biome:     i32[342],
    inw_force:         i32,
    inw_qpx:           i32,
    inw_qpy:           i32,
    inw_qpz:           i32,
    inw_qyaw:          i32,
    inw_qpitch:        i32,
    inw_qlod:          i32,
    inw_qlod_dist:     i32,
    inw_qrev:          i32,
    inw_pending:       i32,
    frame_tick:        i32,
    inw_valid:         i32[256],
    inw_bx:            i32[256],
    inw_by:            i32[256],
    inw_bz:            i32[256],
    inw_blk:           u8[256],
    inw_seed:          u64[256],
    inw_last_seen:     i32[256],
    l1_inw_valid:      i32[64],
    l1_inw_bx:         i32[64],
    l1_inw_by:         i32[64],
    l1_inw_bz:         i32[64],
    l1_inw_blk:        u8[64],
    l1_inw_seed:       u64[64],
    l1_inw_last_seen:  i32[64],
    l0_slot_grid:      i32[4096],
    l1_slot_grid:      i32[4096],
    // BSS scratch arrays for inward candidate selection (avoid large stack allocs)
    cand_x:      i32[256],
    cand_y:      i32[256],
    cand_z:      i32[256],
    cand_sc:     f64[256],
    cand_pin:    i32[256],
    l1_cand_x:   i32[64],
    l1_cand_y:   i32[64],
    l1_cand_z:   i32[64],
    l1_cand_sc:  f64[64],
    l1_cand_pin: i32[64],
    // Held continuous flags
    hold_up:          i32,
    hold_dn:          i32,
    hold_fire:        i32,
    hold_roll_l:      i32,
    hold_roll_r:      i32,
    stick_dx:         f64,
    stick_dy:         f64,
    info_marker_page: i32,
    meta_page:        i32,
    map_page:         i32,
    fps_ms:           i32,
    // Auto-save & Control UI Editor
    autosave_ms:   i32,
    confirm_reset: i32,
    ctrl_scale:    i32[12],
    ctrl_ox:       i32[12],
    ctrl_oy:       i32[12],
    edit_sel:      i32,
    edit_drag_pid: i32,
    edit_drag_dx:  i32,
    edit_drag_dy:  i32,
}

var g_mob: MobileController;

fn reset_default_controls() {
    var i: i32 = 0;
    while i < NUM_CTRLS {
        g_mob.ctrl_scale[i] = 100;
        g_mob.ctrl_ox[i] = 0;
        g_mob.ctrl_oy[i] = 0;
        i = i + 1;
    }
}

fn ctrl_name(id: i32) -> const u8[:] {
    if id == CTRL_STICK { return "STICK"; }
    if id == CTRL_FIRE { return "FIRE"; }
    if id == CTRL_ALT { return "ALT"; }
    if id == CTRL_USE { return "USE"; }
    if id == CTRL_SHRK { return "SHRK"; }
    if id == CTRL_GROW { return "GROW"; }
    if id == CTRL_TK { return "TK"; }
    if id == CTRL_UP { return "UP"; }
    if id == CTRL_DN { return "DN"; }
    if id == CTRL_BRK { return "BRK"; }
    if id == CTRL_RL { return "ROL-"; }
    if id == CTRL_RR { return "ROL+"; }
    return "NONE";
}

fn compute_default_layout(w: i32, h: i32) -> MobileLayout {
    var l = MobileLayout {
        w:        w, h: h,
        stick_cx: 0, stick_cy: 0, stick_r: 0,
        fire_x1:  0, fire_y1: 0, fire_x2: 0, fire_y2: 0,
        alt_x1:   0, alt_y1: 0, alt_x2: 0, alt_y2: 0,
        use_x1:   0, use_y1: 0, use_x2: 0, use_y2: 0,
        shk_x1:   0, shk_y1: 0, shk_x2: 0, shk_y2: 0,
        grw_x1:   0, grw_y1: 0, grw_x2: 0, grw_y2: 0,
        tk_x1:    0, tk_y1: 0, tk_x2: 0, tk_y2: 0,
        up_x1:    0, up_y1: 0, up_x2: 0, up_y2: 0,
        dn_x1:    0, dn_y1: 0, dn_x2: 0, dn_y2: 0,
        brk_x1:   0, brk_y1: 0, brk_x2: 0, brk_y2: 0,
        rl_x1:    0, rl_y1: 0, rl_x2: 0, rl_y2: 0,
        rr_x1:    0, rr_y1: 0, rr_x2: 0, rr_y2: 0,
        wep_y1:   0, wep_y2: 0,
        top_h:    0,
    };

    let min_dim = if w < h { w } else { h };
    let u = clamp_i(min_dim / 12, 36, 92);

    l.top_h = clamp_i(h / 10, 56, 92);
    l.wep_y2 = h - 8;
    l.wep_y1 = l.wep_y2 - clamp_i(h / 10, 48, 76);

    // Left virtual flight stick
    l.stick_r = clamp_i((u * 145) / 100, 74, 150);
    l.stick_cx = 28 + l.stick_r;
    l.stick_cy = l.wep_y1 - 18 - l.stick_r;

    // Left vertical & roll pads above stick
    let bw = clamp_i((u * 95) / 100, 54, 110);
    let bh = clamp_i((u * 75) / 100, 44, 84);
    let gap: i32 = 10;

    l.rl_x1 = 22;
    l.rl_y1 = l.top_h + 14;
    l.rl_x2 = l.rl_x1 + bw;
    l.rl_y2 = l.rl_y1 + bh;

    l.rr_x1 = l.rl_x2 + gap;
    l.rr_y1 = l.rl_y1;
    l.rr_x2 = l.rr_x1 + bw;
    l.rr_y2 = l.rl_y1 + bh;

    l.up_x1 = l.rr_x2 + gap;
    l.up_y1 = l.rl_y1;
    l.up_x2 = l.up_x1 + bw;
    l.up_y2 = l.up_y1 + bh;

    l.dn_x1 = l.up_x1;
    l.dn_y1 = l.up_y2 + gap;
    l.dn_x2 = l.up_x2;
    l.dn_y2 = l.dn_y1 + bh;

    l.brk_x1 = l.stick_cx + l.stick_r + 16;
    l.brk_y1 = l.stick_cy + l.stick_r - bh;
    l.brk_x2 = l.brk_x1 + bw;
    l.brk_y2 = l.brk_y1 + bh;

    // Right action cluster
    let fire_sz = clamp_i((u * 145) / 100, 84, 156);
    let alt_sz = clamp_i((u * 105) / 100, 62, 118);
    l.fire_x2 = w - 24;
    l.fire_x1 = l.fire_x2 - fire_sz;
    l.fire_y2 = l.wep_y1 - 18;
    l.fire_y1 = l.fire_y2 - fire_sz;

    l.alt_x2 = l.fire_x1 - 14;
    l.alt_x1 = l.alt_x2 - alt_sz;
    l.alt_y2 = l.fire_y2;
    l.alt_y1 = l.alt_y2 - alt_sz;

    // Fractal & interaction buttons above FIRE / ALT
    l.shk_x2 = l.fire_x2;
    l.shk_x1 = l.shk_x2 - bw - 10;
    l.shk_y2 = l.fire_y1 - 12;
    l.shk_y1 = l.shk_y2 - bh;

    l.use_x2 = l.shk_x1 - gap;
    l.use_x1 = l.use_x2 - bw - 10;
    l.use_y2 = l.shk_y2;
    l.use_y1 = l.shk_y1;

    l.grw_x2 = l.shk_x2;
    l.grw_x1 = l.shk_x1;
    l.grw_y2 = l.shk_y1 - gap;
    l.grw_y1 = l.grw_y2 - bh;

    l.tk_x2 = l.use_x2;
    l.tk_x1 = l.use_x1;
    l.tk_y2 = l.grw_y2;
    l.tk_y1 = l.grw_y1;

    return l;
}

fn apply_ctrl_box_h(x1: i32&, y1: i32&, x2: i32&, y2: i32&, id: i32, w: i32, h: i32, top_h: i32, wep_y1: i32) {
    let sc_raw = g_mob.ctrl_scale[id];
    let sc = if sc_raw >= 50 && sc_raw <= 220 { sc_raw } else { 100 };
    let ox = g_mob.ctrl_ox[id];
    let oy = g_mob.ctrl_oy[id];
    if sc == 100 && ox == 0 && oy == 0 { return; }
    let bw0 = x2 - x1;
    let bh0 = y2 - y1;
    let max_bw = if w > 80 { w / 2 } else { bw0 };
    let avail_h = if wep_y1 - top_h > 48 { wep_y1 - top_h - 8 } else { bh0 };
    let nbw = clamp_i((bw0 * sc) / 100, 28, max_bw);
    let nbh = clamp_i((bh0 * sc) / 100, 24, avail_h);
    let hw = nbw / 2;
    let hh = nbh / 2;
    var cx = ((x1 + x2) / 2) + (ox * w) / 1000;
    var cy = ((y1 + y2) / 2) + (oy * h) / 1000;
    cx = clamp_i(cx, hw + 4, if w - hw - 4 >= hw + 4 { w - hw - 4 } else { hw + 4 });
    let min_cy = top_h + hh + 4;
    let max_cy = wep_y1 - hh - 4;
    cy = clamp_i(cy, min_cy, if max_cy >= min_cy { max_cy } else { min_cy });
    x1 = cx - hw;
    y1 = cy - hh;
    x2 = x1 + nbw;
    y2 = y1 + nbh;
}

fn compute_mobile_layout(w: i32, h: i32) -> MobileLayout {
    var l = compute_default_layout(w, h);
    // Apply custom UI Editor scale & offsets (100% / 0 offset == default pixel-for-pixel)
    let st_sc_raw = g_mob.ctrl_scale[CTRL_STICK];
    let st_sc = if st_sc_raw >= 50 && st_sc_raw <= 220 { st_sc_raw } else { 100 };
    if st_sc != 100 || g_mob.ctrl_ox[CTRL_STICK] != 0 || g_mob.ctrl_oy[CTRL_STICK] != 0 {
        let min_dim = if w < h { w } else { h };
        let max_sr = if min_dim > 120 { min_dim / 3 } else { l.stick_r };
        let nr = clamp_i((l.stick_r * st_sc) / 100, 36, max_sr);
        var scx = l.stick_cx + (g_mob.ctrl_ox[CTRL_STICK] * w) / 1000;
        var scy = l.stick_cy + (g_mob.ctrl_oy[CTRL_STICK] * h) / 1000;
        scx = clamp_i(scx, nr + 4, if w - nr - 4 >= nr + 4 { w - nr - 4 } else { nr + 4 });
        let min_sy = l.top_h + nr + 4;
        let max_sy = l.wep_y1 - nr - 4;
        scy = clamp_i(scy, min_sy, if max_sy >= min_sy { max_sy } else { min_sy });
        l.stick_r = nr;
        l.stick_cx = scx;
        l.stick_cy = scy;
    }

    apply_ctrl_box_h(l.fire_x1, l.fire_y1, l.fire_x2, l.fire_y2, CTRL_FIRE, w, h, l.top_h, l.wep_y1);
    apply_ctrl_box_h(l.alt_x1, l.alt_y1, l.alt_x2, l.alt_y2, CTRL_ALT, w, h, l.top_h, l.wep_y1);
    apply_ctrl_box_h(l.use_x1, l.use_y1, l.use_x2, l.use_y2, CTRL_USE, w, h, l.top_h, l.wep_y1);
    apply_ctrl_box_h(l.shk_x1, l.shk_y1, l.shk_x2, l.shk_y2, CTRL_SHRK, w, h, l.top_h, l.wep_y1);
    apply_ctrl_box_h(l.grw_x1, l.grw_y1, l.grw_x2, l.grw_y2, CTRL_GROW, w, h, l.top_h, l.wep_y1);
    apply_ctrl_box_h(l.tk_x1, l.tk_y1, l.tk_x2, l.tk_y2, CTRL_TK, w, h, l.top_h, l.wep_y1);
    apply_ctrl_box_h(l.up_x1, l.up_y1, l.up_x2, l.up_y2, CTRL_UP, w, h, l.top_h, l.wep_y1);
    apply_ctrl_box_h(l.dn_x1, l.dn_y1, l.dn_x2, l.dn_y2, CTRL_DN, w, h, l.top_h, l.wep_y1);
    apply_ctrl_box_h(l.brk_x1, l.brk_y1, l.brk_x2, l.brk_y2, CTRL_BRK, w, h, l.top_h, l.wep_y1);
    apply_ctrl_box_h(l.rl_x1, l.rl_y1, l.rl_x2, l.rl_y2, CTRL_RL, w, h, l.top_h, l.wep_y1);
    apply_ctrl_box_h(l.rr_x1, l.rr_y1, l.rr_x2, l.rr_y2, CTRL_RR, w, h, l.top_h, l.wep_y1);
    return l;
}

fn in_box(x: i32, y: i32, x1: i32, y1: i32, x2: i32, y2: i32) -> bool {
    return x >= x1 && x <= x2 && y >= y1 && y <= y2;
}

// ---------------------------------------------------------------------------
// Atomic Auto-Save, Load & Reset Persistence (Game Progress + Control Layout)
// ---------------------------------------------------------------------------

fn save_push_u64(v: u64) {
    fbw_save_push_i32((v & 0xFFFFFFFF) as! i32);
    fbw_save_push_i32(((v >> 32) & 0xFFFFFFFF) as! i32);
}

fn load_pop_u64() -> u64 {
    let lo = (fbw_load_pop_i32() as! u64) & 0xFFFFFFFF;
    let hi = (fbw_load_pop_i32() as! u64) & 0xFFFFFFFF;
    return lo | (hi << 32);
}

fn save_push_frame(f: ScaleFrame) {
    fbw_save_push_i32(f.bx);
    fbw_save_push_i32(f.by);
    fbw_save_push_i32(f.bz);
    fbw_save_push_i32(f.biome);
    fbw_save_push_i32(f.parent_block as! i32);
    save_push_u64(f.seed);
}

fn load_pop_frame() -> ScaleFrame {
    let bx = clamp_i(fbw_load_pop_i32(), 0, 15);
    let by = clamp_i(fbw_load_pop_i32(), 0, 15);
    let bz = clamp_i(fbw_load_pop_i32(), 0, 15);
    let bio = clamp_i(fbw_load_pop_i32(), 0, NUM_BIOMES - 1);
    let pb = clamp_i(fbw_load_pop_i32(), 0, 63) as! u8;
    let sd = load_pop_u64();
    return ScaleFrame { bx: bx, by: by, bz: bz, biome: bio, parent_block: pb, seed: sd };
}

fn fbw_save_game() -> i32 {
    if g_mob.initialized == 0 { return 0; }
    let st = core();
    if fbw_save_begin() == 0 { return 0; }

    fbw_save_push_i32(FBW_PAYLOAD_MAGIC_V3);

    // 1. Settings
    fbw_save_push_i32(st.genesis_mode);
    fbw_save_push_i32(st.shrink_any);
    fbw_save_push_i32(st.disable_lod);
    fbw_save_push_i32(st.lod_dist_level);
    fbw_save_push_i32(st.view_chunk_radius);
    fbw_save_push_i32(st.show_minimap);
    fbw_save_push_i32(st.true_up);
    fbw_save_push_i32(st.rocket_mode);

    // 2. UI Control Editor Layout
    fbw_save_push_i32(NUM_CTRLS);
    var ci: i32 = 0;
    while ci < NUM_CTRLS {
        fbw_save_push_i32(g_mob.ctrl_scale[ci]);
        fbw_save_push_i32(g_mob.ctrl_ox[ci]);
        fbw_save_push_i32(g_mob.ctrl_oy[ci]);
        ci = ci + 1;
    }

    // 3. Depth & Player Kinematics
    fbw_save_push_i32(st.depth);
    fbw_save_push_i32(st.max_depth_reached);
    fbw_save_push_i32(st.min_depth_reached);
    fbw_save_push_i32((fclamp(st.px, -16.0, 32.0) * 100000.0) as! i32);
    fbw_save_push_i32((fclamp(st.py, -16.0, 32.0) * 100000.0) as! i32);
    fbw_save_push_i32((fclamp(st.pz, -16.0, 32.0) * 100000.0) as! i32);
    fbw_save_push_i32((fclamp(st.vx, -500.0, 500.0) * 10000.0) as! i32);
    fbw_save_push_i32((fclamp(st.vy, -500.0, 500.0) * 10000.0) as! i32);
    fbw_save_push_i32((fclamp(st.vz, -500.0, 500.0) * 10000.0) as! i32);
    fbw_save_push_i32((st.yaw * 100000.0) as! i32);
    fbw_save_push_i32((st.pitch * 100000.0) as! i32);
    fbw_save_push_i32((st.roll * 100000.0) as! i32);

    // 4. Stats, Progression & Economy
    fbw_save_push_i32(st.hp);
    fbw_save_push_i32(st.max_hp);
    fbw_save_push_i32(st.hp_regen);
    fbw_save_push_i32(st.regen_accum_ms);
    fbw_save_push_i32(st.shields);
    fbw_save_push_i32(st.max_shields);
    fbw_save_push_i32(st.shield_regen);
    fbw_save_push_i32(st.shield_accum_ms);
    fbw_save_push_i32(st.armor);
    fbw_save_push_i32(st.max_armor);
    fbw_save_push_i32(st.level);
    fbw_save_push_i32(st.xp);
    fbw_save_push_i32(st.gold);
    fbw_save_push_i32(st.keys);
    fbw_save_push_i32(st.kills);
    fbw_save_push_i32(st.deaths);
    fbw_save_push_i32(st.score_xp);
    fbw_save_push_i32(st.trophies);
    fbw_save_push_i32(st.trophy_mask);
    fbw_save_push_i32(st.singularity_defeated);
    fbw_save_push_i32(st.quasar_drive);
    fbw_save_push_i32(st.k_rescued);
    fbw_save_push_i32(st.telekinesis_ms);
    fbw_save_push_i32(st.black_hole_drive_ms);
    fbw_save_push_i32(st.quasar_drive_ms);
    fbw_save_push_i32(st.tome_read_mask);
    save_push_u64(st.play_ms as! u64);
    save_push_u64(st.rng);

    // 5. Weapons & Upgrades
    fbw_save_push_i32(st.weapon);
    fbw_save_push_i32(st.dmg_lvl);
    fbw_save_push_i32(st.rof_lvl);
    fbw_save_push_i32(st.spd_lvl);
    fbw_save_push_i32(st.ammo_cap_lvl);
    var wi: i32 = 0;
    while wi < NUM_WEAPONS {
        fbw_save_push_i32(st.wep_unlocked[wi]);
        fbw_save_push_i32(st.ammo[wi]);
        fbw_save_push_i32(st.max_ammo[wi]);
        fbw_save_push_i32(st.wep_mode[wi]);
        wi = wi + 1;
    }

    // 6. Fractal Scale Stacks
    let pos_cnt = if st.depth >= 0 { clamp_i(st.depth + 1, 1, MAX_POS_DEPTH + 1) } else { 1 };
    let neg_cnt = if st.depth < 0 { clamp_i(-st.depth, 0, -MAX_NEG_DEPTH) } else { 0 };
    fbw_save_push_i32(pos_cnt);
    var i: i32 = 0;
    while i < pos_cnt {
        save_push_frame(get_frame(i));
        i = i + 1;
    }
    fbw_save_push_i32(neg_cnt);
    i = 1;
    while i <= neg_cnt {
        save_push_frame(get_frame(-i));
        i = i + 1;
    }

    // 7. Markers (cap frame count so payload estimate stays under 65500 slots)
    var c_cnt: i32 = 0;
    i = 0;
    while i < MAX_CLEARED_CHUNKS {
        if st.cleared_seeds[i] != 0 || st.cleared_masks[i] != 0 { c_cnt = c_cnt + 1; }
        i = i + 1;
    }
    var d_cnt: i32 = 0;
    i = 0;
    while i < MAX_DELTAS {
        if st.deltas[i].used != 0 { d_cnt = d_cnt + 1; }
        i = i + 1;
    }
    let hdr_est = 1 + 8 + 1 + 3 * NUM_CTRLS + 12 + 30 + 45 + 2 +
                  7 * (pos_cnt + neg_cnt) + 2 + 176 + 2 + 3 * c_cnt + 2 +
                  3 * d_cnt + 121 + FW_RUN_BLOCK_SLOTS;
    var mflen = clamp_i(st.marker_frames_len, 0, 16384);
    let marker_budget = (65500 - hdr_est) / 7;
    if marker_budget <= 0 {
        mflen = 0;
    } else if mflen > marker_budget {
        mflen = marker_budget;
    }
    fbw_save_push_i32(st.active_marker);
    fbw_save_push_i32(mflen);
    i = 0;
    while i < mflen {
        save_push_frame(st.marker_frames[i]);
        i = i + 1;
    }
    i = 0;
    while i < MAX_MARKERS {
        fbw_save_push_i32(st.markers[i].used);
        fbw_save_push_i32(st.markers[i].is_long);
        fbw_save_push_i32(st.markers[i].depth);
        fbw_save_push_i32(st.markers[i].biome);
        fbw_save_push_i32(st.markers[i].pos_off);
        fbw_save_push_i32(st.markers[i].pos_cnt);
        fbw_save_push_i32(st.markers[i].neg_off);
        fbw_save_push_i32(st.markers[i].neg_cnt);
        fbw_save_push_i32((fclamp(st.markers[i].px, -16.0, 32.0) * 100000.0) as! i32);
        fbw_save_push_i32((fclamp(st.markers[i].py, -16.0, 32.0) * 100000.0) as! i32);
        fbw_save_push_i32((fclamp(st.markers[i].pz, -16.0, 32.0) * 100000.0) as! i32);
        i = i + 1;
    }

    // 8. Cleared Entity Slots
    fbw_save_push_i32(st.cleared_head);
    fbw_save_push_i32(c_cnt);
    i = 0;
    while i < MAX_CLEARED_CHUNKS {
        if st.cleared_seeds[i] != 0 || st.cleared_masks[i] != 0 {
            save_push_u64(st.cleared_seeds[i]);
            fbw_save_push_i32(st.cleared_masks[i] as! i32);
        }
        i = i + 1;
    }

    // 9. Block Deltas
    fbw_save_push_i32(st.delta_head);
    fbw_save_push_i32(d_cnt);
    i = 0;
    while i < MAX_DELTAS {
        if st.deltas[i].used != 0 {
            save_push_u64(st.deltas[i].seed);
            let packed = (st.deltas[i].bx as! i32) |
                         ((st.deltas[i].by as! i32) << 8) |
                         ((st.deltas[i].bz as! i32) << 16) |
                         ((st.deltas[i].blk as! i32) << 24);
            fbw_save_push_i32(packed);
        }
        i = i + 1;
    }

    // 10. Expansion State (V3)
    fbw_save_push_i32(st.icarus_mode);
    fbw_save_push_i32(st.mut_double_monsters);
    fbw_save_push_i32(st.mut_no_singleton);
    fbw_save_push_i32(st.mut_inf_markers);
    fbw_save_push_i32(st.show_chunk_grid);
    fbw_save_push_i32(st.plasma_regen_lvl);
    fbw_save_push_i32(st.emp_rad_lvl);
    fbw_save_push_i32(st.shield_cap_lvl);
    fbw_save_push_i32(st.arcade_best);
    wi = 0;
    while wi < NUM_WEAPONS {
        fbw_save_push_i32(st.wep_dmg_lvl[wi]);
        fbw_save_push_i32(st.wep_rof_lvl[wi]);
        fbw_save_push_i32(st.wep_cap_lvl[wi]);
        fbw_save_push_i32(st.wep_vel_lvl[wi]);
        wi = wi + 1;
    }
    i = 0;
    while i < MAX_MARKERS {
        save_push_u64(st.markers[i].created_ms as! u64);
        i = i + 1;
    }
    i = 0;
    while i < 40 {
        fbw_save_push_i32(st.enemy_kills[i]);
        i = i + 1;
    }

    // 11. Run + Meta block (V3 append-only behind sentinel, exact contract order)
    fbw_save_push_i32(FW_RUN_BLOCK_MAGIC);
    fbw_save_push_i32(FW_RUN_BLOCK_VER);
    fbw_save_push_i32(st.run_active);
    fbw_save_push_i32(st.run_status);
    fbw_save_push_i32(st.run_id);
    fbw_save_push_i32(st.run_floor);
    fbw_save_push_i32(st.run_world_depth);
    fbw_save_push_i32(st.run_decor_valid);
    save_push_u64(st.run_decor_seed);
    save_push_u64(st.run_seed);
    save_push_u64(st.run_rng);
    save_push_u64(st.run_started_ms as! u64);
    save_push_u64(st.run_ms as! u64);
    fbw_save_push_i32(st.run_kills);
    fbw_save_push_i32(st.run_gold_earned);
    fbw_save_push_i32(st.run_objective);
    fbw_save_push_i32(st.run_objective_done);
    fbw_save_push_i32(st.run_objective_timer_ms);
    fbw_save_push_i32(st.run_target);
    fbw_save_push_i32(st.run_obj_count);
    i = 0;
    while i < 18 {
        fbw_save_push_i32(st.run_obj_pos[i]);
        i = i + 1;
    }
    fbw_save_push_i32(st.run_pending_steps);
    fbw_save_push_i32(st.run_pending_option);
    fbw_save_push_i32(st.run_pending_ring);
    fbw_save_push_i32(st.run_overdrive);
    fbw_save_push_i32(st.run_camp_used);
    fbw_save_push_i32(st.run_vault_open);
    fbw_save_push_i32(st.run_trial_kills);
    fbw_save_push_i32(st.run_summary_pending);
    fbw_save_push_i32(st.run_end_kind);
    fbw_save_push_i32(st.run_end_cause);
    fbw_save_push_i32(st.run_dust_gain);
    fbw_save_push_i32(st.run_dust_gold);
    fbw_save_push_i32(st.run_dust_floor);
    fbw_save_push_i32(st.run_saved_mut_valid);
    fbw_save_push_i32(st.run_saved_genesis);
    fbw_save_push_i32(st.run_saved_shrink_any);
    fbw_save_push_i32(st.run_saved_double);
    fbw_save_push_i32(st.run_saved_nosingle);
    fbw_save_push_i32(st.run_saved_infmark);
    fbw_save_push_i32(st.run_relic_mask as! i32);
    fbw_save_push_i32(st.run_evo_mask as! i32);
    fbw_save_push_i32(st.run_curse_mask as! i32);
    fbw_save_push_i32(st.run_boon_mask as! i32);
    fbw_save_push_i32(st.run_boon_val);
    fbw_save_push_i32(st.run_synergy_mask as! i32);
    fbw_save_push_i32(st.run_offer_ctx);
    fbw_save_push_i32(st.run_offer_count);
    fbw_save_push_i32(st.run_offer_curse);
    fbw_save_push_i32(st.run_shop_page);
    fbw_save_push_i32(st.run_reroll_count);
    fbw_save_push_i32(st.run_pending_offer);
    i = 0;
    while i < RUN_FLOOR_COUNT {
        fbw_save_push_i32(st.run_plan[i].biome);
        fbw_save_push_i32(st.run_plan[i].objective);
        fbw_save_push_i32(st.run_plan[i].flags);
        var pj: i32 = 0;
        while pj < 3 {
            fbw_save_push_i32(st.run_plan[i].opt_biome[pj]);
            pj = pj + 1;
        }
        pj = 0;
        while pj < 3 {
            fbw_save_push_i32(st.run_plan[i].opt_kind[pj]);
            pj = pj + 1;
        }
        i = i + 1;
    }
    i = 0;
    while i < RELIC_SLOTS {
        fbw_save_push_i32(st.run_relics[i]);
        i = i + 1;
    }
    i = 0;
    while i < 3 {
        fbw_save_push_i32(st.run_offer_relic[i]);
        i = i + 1;
    }
    i = 0;
    while i < 3 {
        fbw_save_push_i32(st.run_offer_rarity[i]);
        i = i + 1;
    }
    fbw_save_push_i32(st.run_dmg_pct);
    fbw_save_push_i32(st.run_rate_pct);
    fbw_save_push_i32(st.run_speed_pct);
    fbw_save_push_i32(st.run_gold_pct);
    fbw_save_push_i32(st.run_dust_pct);
    fbw_save_push_i32(st.run_luck);
    fbw_save_push_i32(st.run_def_pct);
    fbw_save_push_i32(st.run_hp_bonus);
    fbw_save_push_i32(st.run_armor_bonus);
    fbw_save_push_i32(st.run_lifesteal_pct);
    fbw_save_push_i32(st.run_crit_pct);
    fbw_save_push_i32(st.run_freeze_pct);
    fbw_save_push_i32(st.run_frozen_dmg_pct);
    fbw_save_push_i32(st.run_aoe_pct);
    fbw_save_push_i32(st.run_price_pct);
    fbw_save_push_i32(st.run_xp_pct);
    fbw_save_push_i32(st.run_ammo_regen_pct);
    fbw_save_push_i32(st.run_ammo_cost_pct);
    fbw_save_push_i32(st.run_revive);
    fbw_save_push_i32(st.run_heal_pct);
    fbw_save_push_i32(st.run_drop_pct);
    fbw_save_push_i32(st.run_enemy_hp_pct);
    fbw_save_push_i32(st.run_enemy_dmg_pct);
    fbw_save_push_i32(st.run_boss_hp_pct);
    fbw_save_push_i32(st.run_boss_dmg_pct);
    fbw_save_push_i32(st.run_relic_drop_bonus);
    fbw_save_push_i32(st.run_nuke_self_safe);
    fbw_save_push_i32(st.run_hp_applied);
    fbw_save_push_i32(st.run_shot_counter);
    fbw_save_push_i32(st.run_arcade_rewarded);
    fbw_save_push_i32(st.meta_inited);
    fbw_save_push_i32(st.meta_dust);
    fbw_save_push_i32(st.meta_runs);
    fbw_save_push_i32(st.meta_wins);
    fbw_save_push_i32(st.meta_deaths);
    fbw_save_push_i32(st.meta_best_floor);
    save_push_u64(st.meta_best_time_ms as! u64);
    fbw_save_push_i32(st.meta_best_level);
    fbw_save_push_i32(st.meta_total_gold);
    fbw_save_push_i32(st.meta_ascension);
    fbw_save_push_i32(st.meta_ascension_max);
    fbw_save_push_i32(st.meta_start_weapon);
    fbw_save_push_i32(st.meta_unlock_mask as! i32);
    fbw_save_push_i32(st.meta_relic_mask as! i32);
    save_push_u64(st.meta_bestiary_mask);
    i = 0;
    while i < 5 {
        fbw_save_push_i32(st.meta_lb_floor[i]);
        i = i + 1;
    }
    i = 0;
    while i < 5 {
        fbw_save_push_i32(st.meta_lb_dust[i]);
        i = i + 1;
    }
    i = 0;
    while i < 5 {
        fbw_save_push_i32(st.meta_lb_level[i]);
        i = i + 1;
    }
    // Append-only tail (not in the original frozen spec order): persist consumed
    // revives so mid-run reload doesn't restore a spent revive on recompute.
    fbw_save_push_i32(st.run_revives_used);

    let ok = fbw_save_commit();
    if ok != 0 {
        st.autosave_dirty = 0;
        g_mob.autosave_ms = 0;
    }
    return ok;
}

fn fbw_load_game() -> i32 {
    let cnt = fbw_load_begin();
    if cnt < 80 {
        if cnt > 0 { fbw_load_end(); }
        return 0;
    }
    let magic = fbw_load_pop_i32();
    if magic != FBW_PAYLOAD_MAGIC && magic != FBW_PAYLOAD_MAGIC_V3 {
        fbw_load_end();
        return 0;
    }

    let st = core();
    init_new_game();
    reset_default_controls();

    // 1. Settings
    st.genesis_mode = if fbw_load_pop_i32() != 0 { 1 } else { 0 };
    st.shrink_any = if fbw_load_pop_i32() != 0 { 1 } else { 0 };
    st.disable_lod = if fbw_load_pop_i32() != 0 { 1 } else { 0 };
    st.lod_dist_level = clamp_i(fbw_load_pop_i32(), 1, 7);
    st.view_chunk_radius = clamp_i(fbw_load_pop_i32(), 1, 3);
    st.show_minimap = if fbw_load_pop_i32() != 0 { 1 } else { 0 };
    st.true_up = if fbw_load_pop_i32() != 0 { 1 } else { 0 };
    st.rocket_mode = if fbw_load_pop_i32() != 0 { 1 } else { 0 };

    // 2. UI Control Editor Layout
    let saved_ctrls = clamp_i(fbw_load_pop_i32(), 0, 64);
    var ci: i32 = 0;
    while ci < saved_ctrls {
        let sc = fbw_load_pop_i32();
        let ox = fbw_load_pop_i32();
        let oy = fbw_load_pop_i32();
        if ci < NUM_CTRLS {
            g_mob.ctrl_scale[ci] = clamp_i(sc, 50, 220);
            g_mob.ctrl_ox[ci] = clamp_i(ox, -850, 850);
            g_mob.ctrl_oy[ci] = clamp_i(oy, -850, 850);
        }
        ci = ci + 1;
    }

    // 3. Depth & Kinematics
    st.depth = clamp_i(fbw_load_pop_i32(), MAX_NEG_DEPTH, MAX_POS_DEPTH);
    st.max_depth_reached = clamp_i(fbw_load_pop_i32(), 0, MAX_POS_DEPTH);
    st.min_depth_reached = clamp_i(fbw_load_pop_i32(), MAX_NEG_DEPTH, 0);
    st.px = fclamp((fbw_load_pop_i32() as f64) / 100000.0, 0.2, 15.8);
    st.py = fclamp((fbw_load_pop_i32() as f64) / 100000.0, 0.2, 15.8);
    st.pz = fclamp((fbw_load_pop_i32() as f64) / 100000.0, 0.2, 15.8);
    st.vx = (fbw_load_pop_i32() as f64) / 10000.0;
    st.vy = (fbw_load_pop_i32() as f64) / 10000.0;
    st.vz = (fbw_load_pop_i32() as f64) / 10000.0;
    st.yaw = fbw_wrap_angle((fbw_load_pop_i32() as f64) / 100000.0);
    st.pitch = fclamp((fbw_load_pop_i32() as f64) / 100000.0, -1.35, 1.35);
    st.roll = fbw_wrap_angle((fbw_load_pop_i32() as f64) / 100000.0);

    // 4. Stats & Economy
    st.hp = clamp_i(fbw_load_pop_i32(), 1, 1000000);
    st.max_hp = clamp_i(fbw_load_pop_i32(), 20, 1000000);
    st.hp_regen = clamp_i(fbw_load_pop_i32(), 0, 10000);
    st.regen_accum_ms = clamp_i(fbw_load_pop_i32(), 0, 10000);
    st.shields = clamp_i(fbw_load_pop_i32(), 0, 1000000);
    st.max_shields = clamp_i(fbw_load_pop_i32(), 0, 1000000);
    st.shield_regen = clamp_i(fbw_load_pop_i32(), 0, 10000);
    st.shield_accum_ms = clamp_i(fbw_load_pop_i32(), 0, 10000);
    st.armor = clamp_i(fbw_load_pop_i32(), 0, 10000000);
    st.max_armor = clamp_i(fbw_load_pop_i32(), 0, 10000000);
    st.level = clamp_i(fbw_load_pop_i32(), 1, 500);
    st.xp = clamp_i(fbw_load_pop_i32(), 0, 10000000);
    st.gold = clamp_i(fbw_load_pop_i32(), 0, MAX_GOLD);
    st.keys = clamp_i(fbw_load_pop_i32(), 0, 999);
    st.kills = clamp_i(fbw_load_pop_i32(), 0, 10000000);
    st.deaths = clamp_i(fbw_load_pop_i32(), 0, 10000000);
    st.score_xp = clamp_i(fbw_load_pop_i32(), 0, 100000000);
    st.trophies = clamp_i(fbw_load_pop_i32(), 0, 32);
    st.trophy_mask = fbw_load_pop_i32();
    st.singularity_defeated = if fbw_load_pop_i32() != 0 { 1 } else { 0 };
    st.quasar_drive = if fbw_load_pop_i32() != 0 { 1 } else { 0 };
    st.k_rescued = if fbw_load_pop_i32() != 0 { 1 } else { 0 };
    st.telekinesis_ms = clamp_i(fbw_load_pop_i32(), 0, 60000);
    st.black_hole_drive_ms = clamp_i(fbw_load_pop_i32(), 0, 60000);
    st.quasar_drive_ms = clamp_i(fbw_load_pop_i32(), 0, 60000);
    st.tome_read_mask = fbw_load_pop_i32();
    st.play_ms = load_pop_u64() as! i64;
    let saved_rng = load_pop_u64();
    if saved_rng != 0 { st.rng = saved_rng; }

    // 5. Weapons & Upgrades
    st.weapon = clamp_i(fbw_load_pop_i32(), 0, NUM_WEAPONS - 1);
    st.dmg_lvl = clamp_i(fbw_load_pop_i32(), 1, 1000);
    st.rof_lvl = clamp_i(fbw_load_pop_i32(), 1, 1000);
    st.spd_lvl = clamp_i(fbw_load_pop_i32(), 1, 1000);
    st.ammo_cap_lvl = clamp_i(fbw_load_pop_i32(), 1, 1000);
    var wi: i32 = 0;
    while wi < NUM_WEAPONS {
        st.wep_unlocked[wi] = if fbw_load_pop_i32() != 0 { 1 } else { 0 };
        let am = fbw_load_pop_i32();
        let mam = fbw_load_pop_i32();
        st.max_ammo[wi] = if mam > 0 { mam } else { 100 };
        st.ammo[wi] = clamp_i(am, 0, st.max_ammo[wi]);
        let wm = fbw_load_pop_i32();
        let mmax = if st.wep_mode_max[wi] > 0 { st.wep_mode_max[wi] } else { 1 };
        st.wep_mode[wi] = clamp_i(wm, 0, mmax - 1);
        wi = wi + 1;
    }
    st.wep_unlocked[WEP_PLASMA] = 1;
    refresh_derived();

    // 6. Scale Stacks
    let pos_cnt = fbw_load_pop_i32();
    if pos_cnt < 1 || pos_cnt > MAX_POS_DEPTH + 1 {
        fbw_load_end();
        init_new_game();
        return 0;
    }
    var i: i32 = 0;
    while i < pos_cnt {
        set_frame(i, load_pop_frame());
        i = i + 1;
    }
    let neg_cnt = fbw_load_pop_i32();
    if neg_cnt < 0 || neg_cnt > -MAX_NEG_DEPTH {
        fbw_load_end();
        init_new_game();
        return 0;
    }
    i = 1;
    while i <= neg_cnt {
        set_frame(-i, load_pop_frame());
        i = i + 1;
    }

    // 7. Markers
    st.active_marker = clamp_i(fbw_load_pop_i32(), -1, MAX_MARKERS - 1);
    let mflen = fbw_load_pop_i32();
    if mflen < 0 || mflen > 16384 {
        fbw_load_end();
        init_new_game();
        return 0;
    }
    st.marker_frames_len = 0;
    i = 0;
    while i < mflen {
        push_marker_frame(load_pop_frame());
        i = i + 1;
    }
    i = 0;
    while i < MAX_MARKERS {
        let used:    i32 = if fbw_load_pop_i32() != 0 { 1 } else { 0 };
        let is_long: i32 = if fbw_load_pop_i32() != 0 { 1 } else { 0 };
        let mdepth = clamp_i(fbw_load_pop_i32(), MAX_NEG_DEPTH, MAX_POS_DEPTH);
        let mbio = clamp_i(fbw_load_pop_i32(), 0, NUM_BIOMES - 1);
        let po = fbw_load_pop_i32();
        let pc = fbw_load_pop_i32();
        let no = fbw_load_pop_i32();
        let nc = fbw_load_pop_i32();
        let mpx = fclamp((fbw_load_pop_i32() as f64) / 100000.0, 0.2, 15.8);
        let mpy = fclamp((fbw_load_pop_i32() as f64) / 100000.0, 0.2, 15.8);
        let mpz = fclamp((fbw_load_pop_i32() as f64) / 100000.0, 0.2, 15.8);
        if used != 0 && po >= 0 && pc >= 0 && po + pc <= mflen &&
           no >= 0 && nc >= 0 && no + nc <= mflen {
            st.markers[i].used = 1;
            st.markers[i].is_long = is_long;
            st.markers[i].depth = mdepth;
            st.markers[i].biome = mbio;
            st.markers[i].pos_off = po;
            st.markers[i].pos_cnt = pc;
            st.markers[i].neg_off = no;
            st.markers[i].neg_cnt = nc;
            st.markers[i].px = mpx;
            st.markers[i].py = mpy;
            st.markers[i].pz = mpz;
        } else {
            st.markers[i].used = 0;
        }
        i = i + 1;
    }

    // 8. Cleared Entities
    st.cleared_head = clamp_i(fbw_load_pop_i32(), 0, MAX_CLEARED_CHUNKS - 1);
    let c_cnt = clamp_i(fbw_load_pop_i32(), 0, MAX_CLEARED_CHUNKS);
    i = 0;
    while i < c_cnt {
        let cs = load_pop_u64();
        let cm = fbw_load_pop_i32() as! u32;
        if i < MAX_CLEARED_CHUNKS {
            st.cleared_seeds[i] = cs;
            st.cleared_masks[i] = cm;
        }
        i = i + 1;
    }

    // 9. Block Deltas
    st.delta_head = clamp_i(fbw_load_pop_i32(), 0, MAX_DELTAS - 1);
    let d_cnt = clamp_i(fbw_load_pop_i32(), 0, MAX_DELTAS);
    i = 0;
    while i < d_cnt {
        let ds = load_pop_u64();
        let pk = fbw_load_pop_i32();
        if i < MAX_DELTAS {
            st.deltas[i].used = 1;
            st.deltas[i].seed = ds;
            st.deltas[i].bx = clamp_i(pk & 0xFF, 0, 15) as! u8;
            st.deltas[i].by = clamp_i((pk >> 8) & 0xFF, 0, 15) as! u8;
            st.deltas[i].bz = clamp_i((pk >> 16) & 0xFF, 0, 15) as! u8;
            st.deltas[i].blk = clamp_i((pk >> 24) & 0xFF, 0, 63) as! u8;
        }
        i = i + 1;
    }

    if magic == FBW_PAYLOAD_MAGIC_V3 {
        st.icarus_mode = if fbw_load_pop_i32() != 0 { 1 } else { 0 };
        st.mut_double_monsters = if fbw_load_pop_i32() != 0 { 1 } else { 0 };
        st.mut_no_singleton = if fbw_load_pop_i32() != 0 { 1 } else { 0 };
        st.mut_inf_markers = if fbw_load_pop_i32() != 0 { 1 } else { 0 };
        st.show_chunk_grid = if fbw_load_pop_i32() != 0 { 1 } else { 0 };
        st.plasma_regen_lvl = clamp_i(fbw_load_pop_i32(), 0, 500);
        st.emp_rad_lvl = clamp_i(fbw_load_pop_i32(), 0, 500);
        st.shield_cap_lvl = clamp_i(fbw_load_pop_i32(), 0, 500);
        st.arcade_best = clamp_i(fbw_load_pop_i32(), 0, 10000000);
        wi = 0;
        while wi < NUM_WEAPONS {
            st.wep_dmg_lvl[wi] = clamp_i(fbw_load_pop_i32(), 0, 1000);
            st.wep_rof_lvl[wi] = clamp_i(fbw_load_pop_i32(), 0, 1000);
            st.wep_cap_lvl[wi] = clamp_i(fbw_load_pop_i32(), 0, 1000);
            st.wep_vel_lvl[wi] = clamp_i(fbw_load_pop_i32(), 0, 1000);
            wi = wi + 1;
        }
        i = 0;
        while i < MAX_MARKERS {
            st.markers[i].created_ms = load_pop_u64() as! i64;
            i = i + 1;
        }
        i = 0;
        while i < 40 {
            st.enemy_kills[i] = clamp_i(fbw_load_pop_i32(), 0, 10000000);
            i = i + 1;
        }

        // Optional appended run/meta block (absent in older V3 saves -> pop 0).
        let rb_magic = fbw_load_pop_i32();
        if rb_magic == FW_RUN_BLOCK_MAGIC {
            let rb_ver = fbw_load_pop_i32();
            if rb_ver == FW_RUN_BLOCK_VER {
                st.run_active = if fbw_load_pop_i32() != 0 { 1 } else { 0 };
                st.run_status = clamp_i(fbw_load_pop_i32(), RUN_STATUS_NONE, RUN_STATUS_DEAD);
                st.run_id = clamp_i(fbw_load_pop_i32(), 0, 100000000);
                st.run_floor = clamp_i(fbw_load_pop_i32(), 0, RUN_FLOOR_COUNT);
                st.run_world_depth = clamp_i(fbw_load_pop_i32(), MAX_NEG_DEPTH, MAX_POS_DEPTH);
                st.run_decor_valid = if fbw_load_pop_i32() != 0 { 1 } else { 0 };
                st.run_decor_seed = load_pop_u64();
                st.run_seed = load_pop_u64();
                st.run_rng = load_pop_u64();
                let rst_ms = load_pop_u64() as! i64;
                st.run_started_ms = if rst_ms < 0 { 0 } else { rst_ms };
                let rms = load_pop_u64() as! i64;
                st.run_ms = if rms < 0 { 0 } else { rms };
                st.run_kills = clamp_i(fbw_load_pop_i32(), 0, 100000000);
                st.run_gold_earned = clamp_i(fbw_load_pop_i32(), 0, 1000000000);
                st.run_objective = clamp_i(fbw_load_pop_i32(), OBJ_NONE, OBJ_CAMP);
                st.run_objective_done = if fbw_load_pop_i32() != 0 { 1 } else { 0 };
                st.run_objective_timer_ms = clamp_i(fbw_load_pop_i32(), 0, 3600000);
                st.run_target = clamp_i(fbw_load_pop_i32(), 0, 1000000);
                st.run_obj_count = clamp_i(fbw_load_pop_i32(), 0, 18);
                i = 0;
                while i < 18 {
                    st.run_obj_pos[i] = clamp_i(fbw_load_pop_i32(), 0, 15);
                    i = i + 1;
                }
                st.run_pending_steps = clamp_i(fbw_load_pop_i32(), 0, RUN_FLOOR_COUNT);
                st.run_pending_option = clamp_i(fbw_load_pop_i32(), 0, 3);
                st.run_pending_ring = clamp_i(fbw_load_pop_i32(), 0, 3);
                st.run_overdrive = if fbw_load_pop_i32() != 0 { 1 } else { 0 };
                st.run_camp_used = if fbw_load_pop_i32() != 0 { 1 } else { 0 };
                st.run_vault_open = if fbw_load_pop_i32() != 0 { 1 } else { 0 };
                st.run_trial_kills = clamp_i(fbw_load_pop_i32(), 0, 100000);
                st.run_summary_pending = if fbw_load_pop_i32() != 0 { 1 } else { 0 };
                st.run_end_kind = clamp_i(fbw_load_pop_i32(), RUN_END_NONE, RUN_END_ABANDON);
                st.run_end_cause = clamp_i(fbw_load_pop_i32(), RUN_CAUSE_UNKNOWN, RUN_CAUSE_ABANDON);
                st.run_dust_gain = clamp_i(fbw_load_pop_i32(), 0, 100000000);
                st.run_dust_gold = clamp_i(fbw_load_pop_i32(), 0, 100000000);
                st.run_dust_floor = clamp_i(fbw_load_pop_i32(), 0, 100000000);
                st.run_saved_mut_valid = if fbw_load_pop_i32() != 0 { 1 } else { 0 };
                st.run_saved_genesis = if fbw_load_pop_i32() != 0 { 1 } else { 0 };
                st.run_saved_shrink_any = if fbw_load_pop_i32() != 0 { 1 } else { 0 };
                st.run_saved_double = if fbw_load_pop_i32() != 0 { 1 } else { 0 };
                st.run_saved_nosingle = if fbw_load_pop_i32() != 0 { 1 } else { 0 };
                st.run_saved_infmark = if fbw_load_pop_i32() != 0 { 1 } else { 0 };
                st.run_relic_mask = fbw_load_pop_i32() as! u32;
                st.run_evo_mask = fbw_load_pop_i32() as! u32;
                st.run_curse_mask = fbw_load_pop_i32() as! u32;
                st.run_boon_mask = fbw_load_pop_i32() as! u32;
                st.run_boon_val = clamp_i(fbw_load_pop_i32(), -1000, 1000);
                st.run_synergy_mask = fbw_load_pop_i32() as! u32;
                st.run_offer_ctx = clamp_i(fbw_load_pop_i32(), OFFER_NONE, OFFER_ARCADE);
                st.run_offer_count = clamp_i(fbw_load_pop_i32(), 0, 3);
                st.run_offer_curse = clamp_i(fbw_load_pop_i32(), 0, 6);
                st.run_shop_page = clamp_i(fbw_load_pop_i32(), 0, 10);
                st.run_reroll_count = clamp_i(fbw_load_pop_i32(), 0, 100000);
                st.run_pending_offer = clamp_i(fbw_load_pop_i32(), OFFER_NONE, OFFER_ARCADE);
                i = 0;
                while i < RUN_FLOOR_COUNT {
                    st.run_plan[i].biome = clamp_i(fbw_load_pop_i32(), 0, NUM_BIOMES - 1);
                    st.run_plan[i].objective = clamp_i(fbw_load_pop_i32(), OBJ_NONE, OBJ_CAMP);
                    st.run_plan[i].flags = clamp_i(fbw_load_pop_i32(), -100000, 100000);
                    var pj: i32 = 0;
                    while pj < 3 {
                        st.run_plan[i].opt_biome[pj] = clamp_i(fbw_load_pop_i32(), 0, NUM_BIOMES - 1);
                        pj = pj + 1;
                    }
                    pj = 0;
                    while pj < 3 {
                        st.run_plan[i].opt_kind[pj] = clamp_i(fbw_load_pop_i32(), 0, 3);
                        pj = pj + 1;
                    }
                    i = i + 1;
                }
                i = 0;
                while i < RELIC_SLOTS {
                    st.run_relics[i] = clamp_i(fbw_load_pop_i32(), 0, 3);
                    i = i + 1;
                }
                i = 0;
                while i < 3 {
                    st.run_offer_relic[i] = clamp_i(fbw_load_pop_i32(), 0, RELIC_COUNT);
                    i = i + 1;
                }
                i = 0;
                while i < 3 {
                    st.run_offer_rarity[i] = clamp_i(fbw_load_pop_i32(), 0, RARITY_CORRUPTED);
                    i = i + 1;
                }
                st.run_dmg_pct = clamp_i(fbw_load_pop_i32(), -100, 2000);
                st.run_rate_pct = clamp_i(fbw_load_pop_i32(), -80, 1000);
                st.run_speed_pct = clamp_i(fbw_load_pop_i32(), -90, 500);
                st.run_gold_pct = clamp_i(fbw_load_pop_i32(), -100, 2000);
                st.run_dust_pct = clamp_i(fbw_load_pop_i32(), -100, 2000);
                st.run_luck = clamp_i(fbw_load_pop_i32(), -100, 500);
                st.run_def_pct = clamp_i(fbw_load_pop_i32(), 0, 90);
                st.run_hp_bonus = clamp_i(fbw_load_pop_i32(), -90, 1000);
                st.run_armor_bonus = clamp_i(fbw_load_pop_i32(), -1000, 5000);
                st.run_lifesteal_pct = clamp_i(fbw_load_pop_i32(), 0, 100);
                st.run_crit_pct = clamp_i(fbw_load_pop_i32(), 0, 100);
                st.run_freeze_pct = clamp_i(fbw_load_pop_i32(), -90, 500);
                st.run_frozen_dmg_pct = clamp_i(fbw_load_pop_i32(), -100, 1000);
                st.run_aoe_pct = clamp_i(fbw_load_pop_i32(), -90, 1000);
                st.run_price_pct = clamp_i(fbw_load_pop_i32(), -80, 1000);
                st.run_xp_pct = clamp_i(fbw_load_pop_i32(), -90, 1000);
                st.run_ammo_regen_pct = clamp_i(fbw_load_pop_i32(), -90, 1000);
                st.run_ammo_cost_pct = clamp_i(fbw_load_pop_i32(), -90, 1000);
                st.run_revive = clamp_i(fbw_load_pop_i32(), 0, 5);
                st.run_heal_pct = clamp_i(fbw_load_pop_i32(), -90, 1000);
                st.run_drop_pct = clamp_i(fbw_load_pop_i32(), -100, 1000);
                st.run_enemy_hp_pct = clamp_i(fbw_load_pop_i32(), -90, 1000);
                st.run_enemy_dmg_pct = clamp_i(fbw_load_pop_i32(), -90, 1000);
                st.run_boss_hp_pct = clamp_i(fbw_load_pop_i32(), -90, 1000);
                st.run_boss_dmg_pct = clamp_i(fbw_load_pop_i32(), -90, 1000);
                st.run_relic_drop_bonus = clamp_i(fbw_load_pop_i32(), 0, 5);
                st.run_nuke_self_safe = if fbw_load_pop_i32() != 0 { 1 } else { 0 };
                st.run_hp_applied = clamp_i(fbw_load_pop_i32(), -1000000, 1000000);
                st.run_shot_counter = clamp_i(fbw_load_pop_i32(), 0, 10000000);
                st.run_arcade_rewarded = if fbw_load_pop_i32() != 0 { 1 } else { 0 };
                st.meta_inited = if fbw_load_pop_i32() != 0 { 1 } else { 0 };
                st.meta_dust = clamp_i(fbw_load_pop_i32(), 0, 100000000);
                st.meta_runs = clamp_i(fbw_load_pop_i32(), 0, 100000000);
                st.meta_wins = clamp_i(fbw_load_pop_i32(), 0, 100000000);
                st.meta_deaths = clamp_i(fbw_load_pop_i32(), 0, 100000000);
                st.meta_best_floor = clamp_i(fbw_load_pop_i32(), 0, RUN_FLOOR_COUNT);
                let mbt = load_pop_u64() as! i64;
                st.meta_best_time_ms = if mbt < 0 { 0 } else { mbt };
                st.meta_best_level = clamp_i(fbw_load_pop_i32(), 1, 500);
                st.meta_total_gold = clamp_i(fbw_load_pop_i32(), 0, 1000000000);
                st.meta_ascension = clamp_i(fbw_load_pop_i32(), 0, 10);
                st.meta_ascension_max = clamp_i(fbw_load_pop_i32(), 0, 10);
                st.meta_start_weapon = clamp_i(fbw_load_pop_i32(), 0, NUM_WEAPONS - 1);
                st.meta_unlock_mask = fbw_load_pop_i32() as! u32;
                st.meta_relic_mask = fbw_load_pop_i32() as! u32;
                st.meta_bestiary_mask = load_pop_u64();
                i = 0;
                while i < 5 {
                    st.meta_lb_floor[i] = clamp_i(fbw_load_pop_i32(), 0, RUN_FLOOR_COUNT);
                    i = i + 1;
                }
                i = 0;
                while i < 5 {
                    st.meta_lb_dust[i] = clamp_i(fbw_load_pop_i32(), 0, 100000000);
                    i = i + 1;
                }
                i = 0;
                while i < 5 {
                    // Unused leaderboard slots are 0; valid run levels start at 1.
                    st.meta_lb_level[i] = clamp_i(fbw_load_pop_i32(), 0, 500);
                    i = i + 1;
                }
                // Append-only tail; older 282-slot run blocks return 0 here.
                st.run_revives_used = clamp_i(fbw_load_pop_i32(), 0, 5);
                if st.meta_inited == 0 { init_meta_defaults(); }
            }
        }
        refresh_derived();
        if st.run_active != 0 { run_recompute_stats(); }
        refresh_derived();
        st.hp = clamp_i(st.hp, 1, st.max_hp * 2);
    }
    fbw_load_end();
    load_current_chunk();
    // Only rescue when the player's own voxel is solid; point_collides() uses a
    // 0.24 radius and false-positives near normal floors/walls (including the
    // canonical run spawn at y=3.2 over a block top at y=3.0).
    let cbx = ffloor(st.px);
    let cby = ffloor(st.py);
    let cbz = ffloor(st.pz);
    if is_block_solid(world_block_rel(cbx, cby, cbz)) != 0 &&
       point_collides(st.px, st.py, st.pz) != 0 {
        st.px = 8.5; st.py = 3.2; st.pz = 6.5;
    }
    st.autosave_dirty = 0;
    return 1;
}

fn fbw_mobile_save_now() {
    if g_mob.initialized != 0 {
        let _ = fbw_save_game();
    }
}

fn fbw_reset_save() {
    let st = core();
    let _ = fbw_save_delete();
    reset_default_controls();
    st.genesis_mode = 0;
    st.shrink_any = 0;
    st.disable_lod = 0;
    st.lod_dist_level = 4;
    st.view_chunk_radius = 2;
    st.show_minimap = 1;
    st.true_up = 1;
    st.icarus_mode = 0;
    st.mut_double_monsters = 0;
    st.mut_no_singleton = 0;
    st.mut_inf_markers = 0;
    st.show_chunk_grid = 0;
    st.arcade_best = 0;
    init_meta_defaults();
    init_new_game();
    if g_mob.lay.w > 0 && g_mob.lay.h > 0 {
        g_mob.lay = compute_mobile_layout(g_mob.lay.w, g_mob.lay.h);
    }
    g_mob.confirm_reset = 0;
    g_mob.meta_page = 0;
    g_mob.map_page = 0;
    g_mob.autosave_ms = 0;
    g_mob.sync_force = 1;
    g_mob.inw_force = 1;
    let _ = fbw_save_game();
    st.screen = SCREEN_PLAY;
    set_status_msg("Save reset! Default controls & fresh Classic run.", 2400);
}

fn fbw_mobile_enter() {
    let st = core();
    g_mob.want_exit_to_calc = 0;
    if g_mob.initialized == 0 {
        reset_default_controls();
        st.rng = 0x4642575f4d4f4231 ^ (fbw_now_ms() as u64);
        st.genesis_mode = 0;
        st.shrink_any = 0;
        st.disable_lod = 0;
        st.true_up = 1;
        st.show_minimap = 1;
        st.lod_dist_level = 4;
        st.view_chunk_radius = 2;
        init_meta_defaults();
        if fbw_load_game() != 0 {
            g_mob.initialized = 1;
            set_status_msg("Auto-save loaded!", 2200);
        } else {
            init_new_game();
            g_mob.initialized = 1;
            let _ = fbw_save_game();
        }
        g_mob.autosave_ms = 0;
        g_mob.confirm_reset = 0;
        g_mob.edit_sel = CTRL_FIRE;
        g_mob.edit_drag_pid = -1;
    }
    if g_mob.lay.w > 0 && g_mob.lay.h > 0 {
        g_mob.lay = compute_mobile_layout(g_mob.lay.w, g_mob.lay.h);
    }
    if st.lod_dist_level < 1 || st.lod_dist_level > 7 {
        st.lod_dist_level = 4;
    }
    if st.view_chunk_radius < 1 || st.view_chunk_radius > 3 {
        st.view_chunk_radius = 2;
        load_current_chunk();
        g_mob.sync_force = 1;
    }
    if st.run_summary_pending != 0 {
        st.screen = SCREEN_RUN_SUMMARY;
    } else if st.run_pending_offer != 0 && st.run_active != 0 {
        st.screen = SCREEN_RELIC;
    } else {
        st.screen = SCREEN_PLAY;
    }
    fbw_bgm_start();
    g_mob.confirm_reset = 0;
    g_mob.edit_drag_pid = -1;
    g_mob.last_ms = fbw_now_ms();
    g_mob.sync_force = 1;
    g_mob.inw_force = 1;
    g_mob.inw_pending = 0;
    g_mob.frame_tick = 1;
    g_mob.inw_qlod_dist = 0;
    g_mob.hold_up = 0;
    g_mob.hold_dn = 0;
    g_mob.hold_fire = 0;
    g_mob.hold_roll_l = 0;
    g_mob.hold_roll_r = 0;
    g_mob.stick_dx = 0.0;
    g_mob.stick_dy = 0.0;
    g_mob.info_marker_page = 0;
    g_mob.meta_page = 0;
    g_mob.map_page = 0;
    g_mob.fps_ms = g_mob.last_ms;
    st.frame_cnt = 0;
    st.fps = 60;
    var i: i32 = 0;
    while i < MAX_POINTERS {
        g_mob.ptrs[i].active = 0;
        g_mob.ptrs[i].role = ACT_NONE;
        i = i + 1;
    }
    i = 0;
    while i < 4096 {
        g_mob.l0_slot_grid[i] = -1;
        g_mob.l1_slot_grid[i] = -1;
        i = i + 1;
    }
    i = 0;
    while i < MAX_INWARD_GL {
        g_mob.inw_valid[i] = 0;
        g_mob.inw_last_seen[i] = 0;
        fbw_gl_set_inward_meta(i, 0, 0, 0, 0, 0);
        i = i + 1;
    }
    i = 0;
    while i < MAX_L1_INWARD_GL {
        g_mob.l1_inw_valid[i] = 0;
        g_mob.l1_inw_last_seen[i] = 0;
        fbw_gl_set_l1_inward_meta(i, 0, 0, 0, 0, 0);
        i = i + 1;
    }
    fbw_gl_mark_inward_dirty();
}

fn fbw_should_exit_to_calc() -> i32 {
    return g_mob.want_exit_to_calc;
}

fn fbw_clear_exit_flag() {
    g_mob.want_exit_to_calc = 0;
}

// ---------------------------------------------------------------------------
// Sync fbw_core state -> fbw_gl.c (5 parent layers + Inward 1/16x LOD)
// ---------------------------------------------------------------------------

fn push_active_chunk_quads() {
    let st = core();
    var q: i32 = 0;
    while q < 1024 {
        let base = q * 4;
        let b0 = st.blocks[base + 0] as! i32;
        let b1 = st.blocks[base + 1] as! i32;
        let b2 = st.blocks[base + 2] as! i32;
        let b3 = st.blocks[base + 3] as! i32;
        let packed = b0 | (b1 << 8) | (b2 << 16) | (b3 << 24);
        fbw_gl_push_chunk_quad(0, q, packed);
        q = q + 1;
    }
}

fn sync_chunks_to_gl() {
    let st = core();
    var full: i32 = 0;
    if g_mob.sync_force != 0 || g_mob.sync_depth != st.depth {
        full = 1;
    }
    if full != 0 {
        g_mob.sync_force = 0;
        g_mob.sync_depth = st.depth;
        g_mob.inw_force = 1;
        fbw_gl_mark_chunks_dirty();
    }

    // Active chunk: re-push only when its content revision changed (edit or load).
    if full != 0 || g_mob.sync_active_rev != st.chunk_rev {
        push_active_chunk_quads();
        g_mob.sync_active_rev = st.chunk_rev;
    }

    // 5 outward parent layers: meta + quads only when the layer actually moved or
    // changed validity/biome. Parent content is deterministic for a given coord.
    var p: i32 = 0;
    while p < 5 {
        let pv = st.parent_valid[p];
        if full != 0 ||
           g_mob.sync_parent_valid[p] != pv ||
           g_mob.sync_parent_bx[p] != st.parent_bx[p] ||
           g_mob.sync_parent_by[p] != st.parent_by[p] ||
           g_mob.sync_parent_bz[p] != st.parent_bz[p] ||
           g_mob.sync_parent_biome[p] != st.parent_biome[p] ||
           g_mob.sync_parent_seed[p] != st.parent_seed[p] {
            fbw_gl_set_parent_meta(p, pv, st.parent_bx[p], st.parent_by[p], st.parent_bz[p], st.parent_biome[p]);
            if pv != 0 {
                let p_off = p * CHUNK_VOL;
                var q: i32 = 0;
                while q < 1024 {
                    let base = p_off + q * 4;
                    let b0 = st.parent_blocks[base + 0] as! i32;
                    let b1 = st.parent_blocks[base + 1] as! i32;
                    let b2 = st.parent_blocks[base + 2] as! i32;
                    let b3 = st.parent_blocks[base + 3] as! i32;
                    let packed = b0 | (b1 << 8) | (b2 << 16) | (b3 << 24);
                    fbw_gl_push_chunk_quad(p + 1, q, packed);
                    q = q + 1;
                }
            }
            g_mob.sync_parent_valid[p] = pv;
            g_mob.sync_parent_bx[p] = st.parent_bx[p];
            g_mob.sync_parent_by[p] = st.parent_by[p];
            g_mob.sync_parent_bz[p] = st.parent_bz[p];
            g_mob.sync_parent_biome[p] = st.parent_biome[p];
            g_mob.sync_parent_seed[p] = st.parent_seed[p];
        }
        p = p + 1;
    }

    // Neighbor slots: incremental. Content changes (new/reused chunk) push quads;
    // preserved slots that only shift relative coords update meta only; evicted
    // slots are invalidated. No full 342-slot re-push on ordinary chunk_rev changes.
    var nb: i32 = 0;
    while nb < MAX_NEIGHBORS {
        if full != 0 || st.neighbor_dirty[nb] != 0 ||
           g_mob.sync_nb_valid[nb] != st.neighbor_valid[nb] {
            sync_neighbor_slot(nb, full);
        }
        nb = nb + 1;
    }

    g_mob.sync_rev = st.chunk_rev;
}

// Sync one neighbor slot to the renderer. Follows the C meta contract:
// invalidate (0) before content replacement, then meta(1) + quads; a preserved
// chunk that only changed relative coordinates gets meta(1) with no quad push.
fn sync_neighbor_slot(nb: i32, force: i32) {
    let st = core();
    let valid = st.neighbor_valid[nb];
    let gen = st.neighbor_gen[nb];
    let dx = st.neighbor_dx[nb];
    let dy = st.neighbor_dy[nb];
    let dz = st.neighbor_dz[nb];
    let biome = st.neighbor_biome[nb];
    let known = g_mob.sync_nb_valid[nb];
    let content_new = if force != 0 || known == 0 || g_mob.sync_nb_gen[nb] != gen { 1 } else { 0 };

    if valid == 0 {
        if known != 0 {
            fbw_gl_set_neighbor_meta(nb, 0, 0, 0, 0, 0);
        }
        g_mob.sync_nb_valid[nb] = 0;
        g_mob.sync_nb_gen[nb] = 0;
        g_mob.sync_nb_dx[nb] = 0;
        g_mob.sync_nb_dy[nb] = 0;
        g_mob.sync_nb_dz[nb] = 0;
        g_mob.sync_nb_biome[nb] = 0;
        st.neighbor_dirty[nb] = 0;
        return;
    }

    let meta_moved = if known == 0 ||
        g_mob.sync_nb_dx[nb] != dx || g_mob.sync_nb_dy[nb] != dy ||
        g_mob.sync_nb_dz[nb] != dz || g_mob.sync_nb_biome[nb] != biome { 1 } else { 0 };

    if content_new != 0 {
        // Invalidate first so the C side never meshes stale blocks for a reused slot.
        fbw_gl_set_neighbor_meta(nb, 0, 0, 0, 0, 0);
        fbw_gl_set_neighbor_meta(nb, 1, dx, dy, dz, biome);
        if st.neighbor_fill[nb] != 0 {
            let n_off = nb * CHUNK_VOL;
            var q: i32 = 0;
            while q < 1024 {
                let base = n_off + q * 4;
                let b0 = st.neighbor_blocks[base + 0] as! i32;
                let b1 = st.neighbor_blocks[base + 1] as! i32;
                let b2 = st.neighbor_blocks[base + 2] as! i32;
                let b3 = st.neighbor_blocks[base + 3] as! i32;
                let packed = b0 | (b1 << 8) | (b2 << 16) | (b3 << 24);
                if packed != 0 { fbw_gl_push_neighbor_quad(nb, q, packed); }
                q = q + 1;
            }
        }
    } else if meta_moved != 0 {
        // Coordinate-only move across a chunk shift: keep blocks/VBO, update meta.
        fbw_gl_set_neighbor_meta(nb, 1, dx, dy, dz, biome);
    }

    g_mob.sync_nb_valid[nb] = 1;
    g_mob.sync_nb_gen[nb] = gen;
    g_mob.sync_nb_dx[nb] = dx;
    g_mob.sync_nb_dy[nb] = dy;
    g_mob.sync_nb_dz[nb] = dz;
    g_mob.sync_nb_biome[nb] = biome;
    st.neighbor_dirty[nb] = 0;
}

fn layer0_block_exposed(x: i32, y: i32, z: i32) -> i32 {
    if (x < 15 && get_block(x + 1, y, z) == BLK_AIR) ||
       (x > 0 && get_block(x - 1, y, z) == BLK_AIR) ||
       (y < 15 && get_block(x, y + 1, z) == BLK_AIR) ||
       (y > 0 && get_block(x, y - 1, z) == BLK_AIR) ||
       (z < 15 && get_block(x, y, z + 1) == BLK_AIR) ||
       (z > 0 && get_block(x, y, z - 1) == BLK_AIR) {
        return 2;
    }
    if x == 0 || x == 15 || y == 0 || y == 15 || z == 0 || z == 15 { return 1; }
    return 0;
}

fn l1_blk_at(x: i32, y: i32, z: i32) -> u8 {
    let st = core();
    return st.parent_blocks[(y << 8) | (z << 4) | x];
}

fn is_l1_covered_by_neighbor(x: i32, y: i32, z: i32, hx: i32, hy: i32, hz: i32) -> i32 {
    return if neighbor_slot_at_rel(x - hx, y - hy, z - hz) >= 0 { 1 } else { 0 };
}

fn layer1_block_exposed(x: i32, y: i32, z: i32, hx: i32, hy: i32, hz: i32) -> i32 {
    if x < 15 {
        if l1_blk_at(x + 1, y, z) == BLK_AIR || (x + 1 == hx && y == hy && z == hz) ||
           is_l1_covered_by_neighbor(x + 1, y, z, hx, hy, hz) != 0 { return 2; }
    }
    if x > 0 {
        if l1_blk_at(x - 1, y, z) == BLK_AIR || (x - 1 == hx && y == hy && z == hz) ||
           is_l1_covered_by_neighbor(x - 1, y, z, hx, hy, hz) != 0 { return 2; }
    }
    if y < 15 {
        if l1_blk_at(x, y + 1, z) == BLK_AIR || (x == hx && y + 1 == hy && z == hz) ||
           is_l1_covered_by_neighbor(x, y + 1, z, hx, hy, hz) != 0 { return 2; }
    }
    if y > 0 {
        if l1_blk_at(x, y - 1, z) == BLK_AIR || (x == hx && y - 1 == hy && z == hz) ||
           is_l1_covered_by_neighbor(x, y - 1, z, hx, hy, hz) != 0 { return 2; }
    }
    if z < 15 {
        if l1_blk_at(x, y, z + 1) == BLK_AIR || (x == hx && y == hy && z + 1 == hz) ||
           is_l1_covered_by_neighbor(x, y, z + 1, hx, hy, hz) != 0 { return 2; }
    }
    if z > 0 {
        if l1_blk_at(x, y, z - 1) == BLK_AIR || (x == hx && y == hy && z - 1 == hz) ||
           is_l1_covered_by_neighbor(x, y, z - 1, hx, hy, hz) != 0 { return 2; }
    }
    if x == 0 || x == 15 || y == 0 || y == 15 || z == 0 || z == 15 { return 1; }
    return 0;
}

fn block_on_screen(
    dx:    f64, dy: f64, dz: f64, r_blk: f64,
    fx:    f64, fy: f64, fz: f64,
    rx:    f64, ry: f64, rz: f64,
    ux:    f64, uy: f64, uz: f64,
    tan_x: f64, tan_y: f64,
) -> i32 {
    let vz = dx * fx + dy * fy + dz * fz;
    if vz + r_blk * 1.35 < 0.0 { return 0; }
    let vx = dx * rx + dy * ry + dz * rz;
    let vy = dx * ux + dy * uy + dz * uz;
    if vz <= 0.25 {
        return if fabs(vx) <= r_blk * 1.75 && fabs(vy) <= r_blk * 1.75 { 1 } else { 0 };
    }
    if fabs(vx) <= vz * tan_x + r_blk * 1.45 && fabs(vy) <= vz * tan_y + r_blk * 1.45 {
        return 1;
    }
    return 0;
}

fn sync_inward_to_gl() {
    let st = core();
    let qpx = ffloor(st.px * 2.0);
    let qpy = ffloor(st.py * 2.0);
    let qpz = ffloor(st.pz * 2.0);
    let qlod = st.disable_lod;
    let qlod_dist = clamp_i(st.lod_dist_level, 1, 7);
    // View direction is intentionally not part of the dirty check: candidate
    // selection is distance-based, so turning must not churn inward residency.
    if g_mob.inw_force == 0 &&
       g_mob.inw_pending == 0 &&
       g_mob.inw_qrev == st.chunk_rev &&
       g_mob.inw_qpx == qpx && g_mob.inw_qpy == qpy && g_mob.inw_qpz == qpz &&
       g_mob.inw_qlod == qlod && g_mob.inw_qlod_dist == qlod_dist {
        return;
    }
    let was_forced = g_mob.inw_force != 0;
    let rev_changed = g_mob.inw_qrev != st.chunk_rev;
    g_mob.inw_force = 0;
    g_mob.inw_qrev = st.chunk_rev;
    g_mob.inw_qpx = qpx;
    g_mob.inw_qpy = qpy;
    g_mob.inw_qpz = qpz;
    g_mob.inw_qlod = qlod;
    g_mob.inw_qlod_dist = qlod_dist;
    g_mob.frame_tick = g_mob.frame_tick + 1;
    let tick = g_mob.frame_tick;

    let pseed = cur_seed();
    let pdepth = st.depth;
    let pbio = cur_biome();
    let l1_seed = st.parent_seed[0];
    let l1_depth = st.parent_depth[0];
    let l1_bio = st.parent_biome[0];
    var any_dirty: i32 = 0;

    // Revalidate pinned slots only when chunk_rev changed (block edited or scale shifted)
    if rev_changed {
        var rs: i32 = 0;
        while rs < MAX_INWARD_GL {
            if g_mob.inw_valid[rs] != 0 {
                let ox = g_mob.inw_bx[rs];
                let oy = g_mob.inw_by[rs];
                let oz = g_mob.inw_bz[rs];
                let nblk = get_block(ox, oy, oz);
                let nseed = resolve_child_frame_seed(pseed, pdepth, ox, oy, oz, nblk);
                if nblk == BLK_AIR || is_block_subdivisible(nblk) == 0 ||
                   nblk != g_mob.inw_blk[rs] || nseed != g_mob.inw_seed[rs] {
                    let oidx = (oy << 8) | (oz << 4) | ox;
                    if g_mob.l0_slot_grid[oidx] == rs { g_mob.l0_slot_grid[oidx] = -1; }
                    g_mob.inw_valid[rs] = 0;
                    fbw_gl_set_inward_meta(rs, 0, 0, 0, 0, 0);
                    any_dirty = 1;
                }
            }
            rs = rs + 1;
        }
        rs = 0;
        let l1_v = st.parent_valid[0];
        let l1_hx = st.parent_bx[0];
        let l1_hy = st.parent_by[0];
        let l1_hz = st.parent_bz[0];
        while rs < MAX_L1_INWARD_GL {
            if g_mob.l1_inw_valid[rs] != 0 {
                let ox = g_mob.l1_inw_bx[rs];
                let oy = g_mob.l1_inw_by[rs];
                let oz = g_mob.l1_inw_bz[rs];
                let nblk = l1_blk_at(ox, oy, oz);
                let nseed = resolve_child_frame_seed(l1_seed, l1_depth, ox, oy, oz, nblk);
                if l1_v == 0 || (ox == l1_hx && oy == l1_hy && oz == l1_hz) ||
                   is_l1_covered_by_neighbor(ox, oy, oz, l1_hx, l1_hy, l1_hz) != 0 ||
                   nblk == BLK_AIR || is_block_subdivisible(nblk) == 0 ||
                   nblk != g_mob.l1_inw_blk[rs] || nseed != g_mob.l1_inw_seed[rs] {
                    let oidx = (oy << 8) | (oz << 4) | ox;
                    if g_mob.l1_slot_grid[oidx] == rs { g_mob.l1_slot_grid[oidx] = -1; }
                    g_mob.l1_inw_valid[rs] = 0;
                    fbw_gl_set_l1_inward_meta(rs, 0, 0, 0, 0, 0);
                    any_dirty = 1;
                }
            }
            rs = rs + 1;
        }
    }

    let no_lod = st.disable_lod != 0;
    let lf = qlod_dist as f64;
    let l0_cap = if no_lod { MAX_INWARD_GL } else { clamp_i(28 + qlod_dist * 18, 46, 154) };
    let l1_cap = if no_lod { MAX_L1_INWARD_GL } else { clamp_i(8 + qlod_dist * 4, 12, 36) };
    let l0_base_d2 = 30.0 + lf * 38.0;
    let l0_portal_d2 = l0_base_d2 * 1.45;
    let l1_base_d2 = 1600.0 + lf * 1800.0;
    let l1_portal_d2 = l1_base_d2 * 1.45;
    // Hysteresis: only displace resident geometry when a new candidate is
    // meaningfully nearer than the farthest non-candidate resident slot.
    let l0_evict_margin = l0_base_d2 * 0.08;
    let l1_evict_margin = l1_base_d2 * 0.08;

    // 1. Select Layer 0 (1x -> 1/16x) candidates by distance only (view-independent,
    // so turning never reshuffles residency). Nearer exposed blocks win the cap.
    var cand_cnt: i32 = 0;
    var y:        i32 = 0;
    while y < 16 {
        var z: i32 = 0;
        while z < 16 {
            var x: i32 = 0;
            while x < 16 {
                let blk = get_block(x, y, z);
                if blk != BLK_AIR && is_block_subdivisible(blk) != 0 {
                    let exp = layer0_block_exposed(x, y, z);
                    if exp != 0 {
                        let dx = (x as f64) + 0.5 - st.px;
                        let dy = (y as f64) + 0.5 - st.py;
                        let dz = (z as f64) + 0.5 - st.pz;
                        let d2 = dx * dx + dy * dy + dz * dz;
                        let is_portal = is_block_shrinkable(blk);
                        let dist_ok = if no_lod { true } else { d2 <= (if is_portal != 0 { l0_portal_d2 } else { l0_base_d2 }) };
                        if dist_ok {
                            var sc = d2;
                            if exp == 1 { sc = sc + 40.0; }
                            if !no_lod && is_portal != 0 { sc = sc - 18.0; }
                            if cand_cnt < l0_cap {
                                g_mob.cand_x[cand_cnt] = x;
                                g_mob.cand_y[cand_cnt] = y;
                                g_mob.cand_z[cand_cnt] = z;
                                g_mob.cand_sc[cand_cnt] = sc;
                                cand_cnt = cand_cnt + 1;
                            } else {
                                var wi:    i32 = 0;
                                var max_i: i32 = 0;
                                while wi < l0_cap {
                                    if g_mob.cand_sc[wi] > g_mob.cand_sc[max_i] { max_i = wi; }
                                    wi = wi + 1;
                                }
                                if sc < g_mob.cand_sc[max_i] {
                                    g_mob.cand_x[max_i] = x;
                                    g_mob.cand_y[max_i] = y;
                                    g_mob.cand_z[max_i] = z;
                                    g_mob.cand_sc[max_i] = sc;
                                }
                            }
                        }
                    }
                }
                x = x + 1;
            }
            z = z + 1;
        }
        y = y + 1;
    }

    // Invalidate L1 slots covered by full neighbor chunks (coverage can change
    // without a chunk_rev change); otherwise they hoard the L1 cap.
    let l1_check_v = st.parent_valid[0];
    let l1_check_hx = st.parent_bx[0];
    let l1_check_hy = st.parent_by[0];
    let l1_check_hz = st.parent_bz[0];
    var l1_rs: i32 = 0;
    while l1_rs < MAX_L1_INWARD_GL {
        if g_mob.l1_inw_valid[l1_rs] != 0 {
            let ox = g_mob.l1_inw_bx[l1_rs];
            let oy = g_mob.l1_inw_by[l1_rs];
            let oz = g_mob.l1_inw_bz[l1_rs];
            if l1_check_v == 0 ||
               is_l1_covered_by_neighbor(ox, oy, oz, l1_check_hx, l1_check_hy, l1_check_hz) != 0 {
                let oidx = (oy << 8) | (oz << 4) | ox;
                if g_mob.l1_slot_grid[oidx] == l1_rs { g_mob.l1_slot_grid[oidx] = -1; }
                g_mob.l1_inw_valid[l1_rs] = 0;
                fbw_gl_set_l1_inward_meta(l1_rs, 0, 0, 0, 0, 0);
                any_dirty = 1;
            }
        }
        l1_rs = l1_rs + 1;
    }

    // 2. Select Layer 1 (16x -> 1x) candidates by distance only (view-independent)
    var l1_cand_cnt: i32 = 0;
    if st.parent_valid[0] != 0 {
        let hx = st.parent_bx[0];
        let hy = st.parent_by[0];
        let hz = st.parent_bz[0];
        y = 0;
        while y < 16 {
            var z: i32 = 0;
            while z < 16 {
                var x: i32 = 0;
                while x < 16 {
                    if !(x == hx && y == hy && z == hz) &&
                       is_l1_covered_by_neighbor(x, y, z, hx, hy, hz) == 0 {
                        let blk = l1_blk_at(x, y, z);
                        if blk != BLK_AIR && is_block_subdivisible(blk) != 0 {
                            let exp = layer1_block_exposed(x, y, z, hx, hy, hz);
                            if exp != 0 {
                                let dx = ((x as f64) + 0.5 - (hx as f64)) * 16.0 - st.px;
                                let dy = ((y as f64) + 0.5 - (hy as f64)) * 16.0 - st.py;
                                let dz = ((z as f64) + 0.5 - (hz as f64)) * 16.0 - st.pz;
                                let d2 = dx * dx + dy * dy + dz * dz;
                                let is_portal = is_block_shrinkable(blk);
                                let dist_ok = if no_lod { true } else { d2 <= (if is_portal != 0 { l1_portal_d2 } else { l1_base_d2 }) };
                                if dist_ok {
                                    var sc = d2;
                                    if exp == 1 { sc = sc + 1600.0; }
                                    if !no_lod && is_portal != 0 { sc = sc - 600.0; }
                                    if l1_cand_cnt < l1_cap {
                                        g_mob.l1_cand_x[l1_cand_cnt] = x;
                                        g_mob.l1_cand_y[l1_cand_cnt] = y;
                                        g_mob.l1_cand_z[l1_cand_cnt] = z;
                                        g_mob.l1_cand_sc[l1_cand_cnt] = sc;
                                        l1_cand_cnt = l1_cand_cnt + 1;
                                    } else {
                                        var wi:    i32 = 0;
                                        var max_i: i32 = 0;
                                        while wi < l1_cap {
                                            if g_mob.l1_cand_sc[wi] > g_mob.l1_cand_sc[max_i] { max_i = wi; }
                                            wi = wi + 1;
                                        }
                                        if sc < g_mob.l1_cand_sc[max_i] {
                                            g_mob.l1_cand_x[max_i] = x;
                                            g_mob.l1_cand_y[max_i] = y;
                                            g_mob.l1_cand_z[max_i] = z;
                                            g_mob.l1_cand_sc[max_i] = sc;
                                        }
                                    }
                                }
                            }
                        }
                    }
                    x = x + 1;
                }
                z = z + 1;
            }
            y = y + 1;
        }
    }

    // 3. Sticky Cache Match & Per-Frame Upload Budget for Layer 0
    var l0_unpinned: i32 = 0;
    var i:           i32 = 0;
    while i < cand_cnt {
        let cx = g_mob.cand_x[i];
        let cy = g_mob.cand_y[i];
        let cz = g_mob.cand_z[i];
        let idx = (cy << 8) | (cz << 4) | cx;
        let s = g_mob.l0_slot_grid[idx];
        if s >= 0 && s < MAX_INWARD_GL && g_mob.inw_valid[s] != 0 &&
           g_mob.inw_bx[s] == cx && g_mob.inw_by[s] == cy && g_mob.inw_bz[s] == cz {
            g_mob.inw_last_seen[s] = tick;
            g_mob.cand_pin[i] = 1;
        } else {
            g_mob.cand_pin[i] = 0;
            l0_unpinned = l0_unpinned + 1;
        }
        i = i + 1;
    }

    var l0_active: i32 = 0;
    var s:         i32 = 0;
    while s < MAX_INWARD_GL {
        if g_mob.inw_valid[s] != 0 { l0_active = l0_active + 1; }
        s = s + 1;
    }

    let budget_l0 = if was_forced { 14 } else { 10 };
    var up_l0: i32 = 0;
    while up_l0 < budget_l0 && l0_unpinned > 0 {
        var best_i:  i32 = -1;
        var best_sc: f64 = 1.0e18;
        i = 0;
        while i < cand_cnt {
            if g_mob.cand_pin[i] == 0 && g_mob.cand_sc[i] < best_sc {
                best_sc = g_mob.cand_sc[i];
                best_i = i;
            }
            i = i + 1;
        }
        if best_i < 0 { break; }

        var dst: i32 = -1;
        if l0_active < l0_cap {
            s = 0;
            while s < MAX_INWARD_GL {
                if g_mob.inw_valid[s] == 0 { dst = s; break; }
                s = s + 1;
            }
        }
        if dst < 0 {
            // Hysteresis: displace the farthest resident slot that is not a
            // candidate this tick, and only if the new candidate is
            // meaningfully nearer (prevents cap-boundary pop-in/out churn).
            var vd2: f64 = -1.0;
            s = 0;
            while s < MAX_INWARD_GL {
                if g_mob.inw_valid[s] != 0 && g_mob.inw_last_seen[s] != tick && tick - g_mob.inw_last_seen[s] >= 20 {
                    let vdx = (g_mob.inw_bx[s] as f64) + 0.5 - st.px;
                    let vdy = (g_mob.inw_by[s] as f64) + 0.5 - st.py;
                    let vdz = (g_mob.inw_bz[s] as f64) + 0.5 - st.pz;
                    let vd = vdx * vdx + vdy * vdy + vdz * vdz;
                    if vd > vd2 { vd2 = vd; dst = s; }
                }
                s = s + 1;
            }
            if dst < 0 {
                s = 0;
                while s < MAX_INWARD_GL {
                    if g_mob.inw_valid[s] != 0 {
                        let vdx = (g_mob.inw_bx[s] as f64) + 0.5 - st.px;
                        let vdy = (g_mob.inw_by[s] as f64) + 0.5 - st.py;
                        let vdz = (g_mob.inw_bz[s] as f64) + 0.5 - st.pz;
                        let vd = vdx * vdx + vdy * vdy + vdz * vdz;
                        if vd > vd2 { vd2 = vd; dst = s; }
                    }
                    s = s + 1;
                }
            }
            if dst >= 0 {
                let cdx = (g_mob.cand_x[best_i] as f64) + 0.5 - st.px;
                let cdy = (g_mob.cand_y[best_i] as f64) + 0.5 - st.py;
                let cdz = (g_mob.cand_z[best_i] as f64) + 0.5 - st.pz;
                let cd2 = cdx * cdx + cdy * cdy + cdz * cdz;
                if cd2 + l0_evict_margin >= vd2 {
                    g_mob.cand_pin[best_i] = 2;
                    continue;
                }
            }
        }
        if dst < 0 { break; }

        if g_mob.inw_valid[dst] != 0 {
            let old_idx = (g_mob.inw_by[dst] << 8) | (g_mob.inw_bz[dst] << 4) | g_mob.inw_bx[dst];
            if g_mob.l0_slot_grid[old_idx] == dst { g_mob.l0_slot_grid[old_idx] = -1; }
        } else {
            l0_active = l0_active + 1;
        }

        let cx = g_mob.cand_x[best_i];
        let cy = g_mob.cand_y[best_i];
        let cz = g_mob.cand_z[best_i];
        let blk = get_block(cx, cy, cz);
        let cseed = resolve_child_frame_seed(pseed, pdepth, cx, cy, cz, blk);
        let cbio = resolve_child_frame_biome(pseed, pdepth, pbio, cx, cy, cz, blk, -1);
        let cslot = resolve_subchunk_slot(pseed, pdepth, pbio, cx, cy, cz, blk);
        let c_off = cslot * CHUNK_VOL;
        var q: i32 = 0;
        while q < 1024 {
            let base = c_off + q * 4;
            let b0 = st.inward_blocks[base + 0] as! i32;
            let b1 = st.inward_blocks[base + 1] as! i32;
            let b2 = st.inward_blocks[base + 2] as! i32;
            let b3 = st.inward_blocks[base + 3] as! i32;
            let packed = b0 | (b1 << 8) | (b2 << 16) | (b3 << 24);
            fbw_gl_push_inward_quad(dst, q, packed);
            q = q + 1;
        }
        fbw_gl_set_inward_meta(dst, 1, cx, cy, cz, cbio);
        let new_idx = (cy << 8) | (cz << 4) | cx;
        g_mob.l0_slot_grid[new_idx] = dst;
        g_mob.inw_valid[dst] = 1;
        g_mob.inw_bx[dst] = cx;
        g_mob.inw_by[dst] = cy;
        g_mob.inw_bz[dst] = cz;
        g_mob.inw_blk[dst] = blk;
        g_mob.inw_seed[dst] = cseed;
        g_mob.inw_last_seen[dst] = tick;
        g_mob.cand_pin[best_i] = 1;
        l0_unpinned = l0_unpinned - 1;
        up_l0 = up_l0 + 1;
        any_dirty = 1;
    }

    // Prune excess slots if l0_cap shrank (e.g. LOD OPT toggled back ON or slider lowered).
    // Farthest-from-camera slots are dropped first so near detail stays resident.
    var prune_l0: i32 = 0;
    while l0_active > l0_cap && prune_l0 < 10 {
        var oldest_s:  i32 = -1;
        var oldest_d2: f64 = -1.0;
        s = 0;
        while s < MAX_INWARD_GL {
            if g_mob.inw_valid[s] != 0 {
                let vdx = (g_mob.inw_bx[s] as f64) + 0.5 - st.px;
                let vdy = (g_mob.inw_by[s] as f64) + 0.5 - st.py;
                let vdz = (g_mob.inw_bz[s] as f64) + 0.5 - st.pz;
                let vd = vdx * vdx + vdy * vdy + vdz * vdz;
                if vd > oldest_d2 {
                    oldest_d2 = vd;
                    oldest_s = s;
                }
            }
            s = s + 1;
        }
        if oldest_s < 0 { break; }
        let old_idx = (g_mob.inw_by[oldest_s] << 8) | (g_mob.inw_bz[oldest_s] << 4) | g_mob.inw_bx[oldest_s];
        if g_mob.l0_slot_grid[old_idx] == oldest_s { g_mob.l0_slot_grid[old_idx] = -1; }
        g_mob.inw_valid[oldest_s] = 0;
        fbw_gl_set_inward_meta(oldest_s, 0, 0, 0, 0, 0);
        l0_active = l0_active - 1;
        prune_l0 = prune_l0 + 1;
        any_dirty = 1;
    }

    // 4. Sticky Cache Match & Per-Frame Upload Budget for Layer 1
    var l1_unpinned: i32 = 0;
    i = 0;
    while i < l1_cand_cnt {
        let cx = g_mob.l1_cand_x[i];
        let cy = g_mob.l1_cand_y[i];
        let cz = g_mob.l1_cand_z[i];
        let idx = (cy << 8) | (cz << 4) | cx;
        let s1 = g_mob.l1_slot_grid[idx];
        if s1 >= 0 && s1 < MAX_L1_INWARD_GL && g_mob.l1_inw_valid[s1] != 0 &&
           g_mob.l1_inw_bx[s1] == cx && g_mob.l1_inw_by[s1] == cy && g_mob.l1_inw_bz[s1] == cz {
            g_mob.l1_inw_last_seen[s1] = tick;
            g_mob.l1_cand_pin[i] = 1;
        } else {
            g_mob.l1_cand_pin[i] = 0;
            l1_unpinned = l1_unpinned + 1;
        }
        i = i + 1;
    }

    var l1_active: i32 = 0;
    s = 0;
    while s < MAX_L1_INWARD_GL {
        if g_mob.l1_inw_valid[s] != 0 { l1_active = l1_active + 1; }
        s = s + 1;
    }

    let budget_l1 = if was_forced { 6 } else { 4 };
    var up_l1: i32 = 0;
    while up_l1 < budget_l1 && l1_unpinned > 0 {
        var best_i:  i32 = -1;
        var best_sc: f64 = 1.0e18;
        i = 0;
        while i < l1_cand_cnt {
            if g_mob.l1_cand_pin[i] == 0 && g_mob.l1_cand_sc[i] < best_sc {
                best_sc = g_mob.l1_cand_sc[i];
                best_i = i;
            }
            i = i + 1;
        }
        if best_i < 0 { break; }

        var dst: i32 = -1;
        if l1_active < l1_cap {
            s = 0;
            while s < MAX_L1_INWARD_GL {
                if g_mob.l1_inw_valid[s] == 0 { dst = s; break; }
                s = s + 1;
            }
        }
        if dst < 0 {
            // Same distance-based hysteresis as Layer 0.
            let l1hx = st.parent_bx[0];
            let l1hy = st.parent_by[0];
            let l1hz = st.parent_bz[0];
            var vd2: f64 = -1.0;
            s = 0;
            while s < MAX_L1_INWARD_GL {
                if g_mob.l1_inw_valid[s] != 0 && g_mob.l1_inw_last_seen[s] != tick && tick - g_mob.l1_inw_last_seen[s] >= 20 {
                    let vdx = ((g_mob.l1_inw_bx[s] as f64) + 0.5 - (l1hx as f64)) * 16.0 - st.px;
                    let vdy = ((g_mob.l1_inw_by[s] as f64) + 0.5 - (l1hy as f64)) * 16.0 - st.py;
                    let vdz = ((g_mob.l1_inw_bz[s] as f64) + 0.5 - (l1hz as f64)) * 16.0 - st.pz;
                    let vd = vdx * vdx + vdy * vdy + vdz * vdz;
                    if vd > vd2 { vd2 = vd; dst = s; }
                }
                s = s + 1;
            }
            if dst < 0 {
                s = 0;
                while s < MAX_L1_INWARD_GL {
                    if g_mob.l1_inw_valid[s] != 0 {
                        let vdx = ((g_mob.l1_inw_bx[s] as f64) + 0.5 - (l1hx as f64)) * 16.0 - st.px;
                        let vdy = ((g_mob.l1_inw_by[s] as f64) + 0.5 - (l1hy as f64)) * 16.0 - st.py;
                        let vdz = ((g_mob.l1_inw_bz[s] as f64) + 0.5 - (l1hz as f64)) * 16.0 - st.pz;
                        let vd = vdx * vdx + vdy * vdy + vdz * vdz;
                        if vd > vd2 { vd2 = vd; dst = s; }
                    }
                    s = s + 1;
                }
            }
            if dst >= 0 {
                let cdx = ((g_mob.l1_cand_x[best_i] as f64) + 0.5 - (l1hx as f64)) * 16.0 - st.px;
                let cdy = ((g_mob.l1_cand_y[best_i] as f64) + 0.5 - (l1hy as f64)) * 16.0 - st.py;
                let cdz = ((g_mob.l1_cand_z[best_i] as f64) + 0.5 - (l1hz as f64)) * 16.0 - st.pz;
                let cd2 = cdx * cdx + cdy * cdy + cdz * cdz;
                if cd2 + l1_evict_margin >= vd2 {
                    g_mob.l1_cand_pin[best_i] = 2;
                    continue;
                }
            }
        }
        if dst < 0 { break; }

        if g_mob.l1_inw_valid[dst] != 0 {
            let old_idx = (g_mob.l1_inw_by[dst] << 8) | (g_mob.l1_inw_bz[dst] << 4) | g_mob.l1_inw_bx[dst];
            if g_mob.l1_slot_grid[old_idx] == dst { g_mob.l1_slot_grid[old_idx] = -1; }
        } else {
            l1_active = l1_active + 1;
        }

        let cx = g_mob.l1_cand_x[best_i];
        let cy = g_mob.l1_cand_y[best_i];
        let cz = g_mob.l1_cand_z[best_i];
        let blk = l1_blk_at(cx, cy, cz);
        let cseed = resolve_child_frame_seed(l1_seed, l1_depth, cx, cy, cz, blk);
        let cbio = resolve_child_frame_biome(l1_seed, l1_depth, l1_bio, cx, cy, cz, blk, -1);
        let cslot = resolve_subchunk_slot(l1_seed, l1_depth, l1_bio, cx, cy, cz, blk);
        let c_off = cslot * CHUNK_VOL;
        var q: i32 = 0;
        while q < 1024 {
            let base = c_off + q * 4;
            let b0 = st.inward_blocks[base + 0] as! i32;
            let b1 = st.inward_blocks[base + 1] as! i32;
            let b2 = st.inward_blocks[base + 2] as! i32;
            let b3 = st.inward_blocks[base + 3] as! i32;
            let packed = b0 | (b1 << 8) | (b2 << 16) | (b3 << 24);
            fbw_gl_push_l1_inward_quad(dst, q, packed);
            q = q + 1;
        }
        fbw_gl_set_l1_inward_meta(dst, 1, cx, cy, cz, cbio);
        let new_idx = (cy << 8) | (cz << 4) | cx;
        g_mob.l1_slot_grid[new_idx] = dst;
        g_mob.l1_inw_valid[dst] = 1;
        g_mob.l1_inw_bx[dst] = cx;
        g_mob.l1_inw_by[dst] = cy;
        g_mob.l1_inw_bz[dst] = cz;
        g_mob.l1_inw_blk[dst] = blk;
        g_mob.l1_inw_seed[dst] = cseed;
        g_mob.l1_inw_last_seen[dst] = tick;
        g_mob.l1_cand_pin[best_i] = 1;
        l1_unpinned = l1_unpinned - 1;
        up_l1 = up_l1 + 1;
        any_dirty = 1;
    }

    var prune_l1: i32 = 0;
    while l1_active > l1_cap && prune_l1 < 4 {
        let l1hx = st.parent_bx[0];
        let l1hy = st.parent_by[0];
        let l1hz = st.parent_bz[0];
        var oldest_s:  i32 = -1;
        var oldest_d2: f64 = -1.0;
        s = 0;
        while s < MAX_L1_INWARD_GL {
            if g_mob.l1_inw_valid[s] != 0 {
                let vdx = ((g_mob.l1_inw_bx[s] as f64) + 0.5 - (l1hx as f64)) * 16.0 - st.px;
                let vdy = ((g_mob.l1_inw_by[s] as f64) + 0.5 - (l1hy as f64)) * 16.0 - st.py;
                let vdz = ((g_mob.l1_inw_bz[s] as f64) + 0.5 - (l1hz as f64)) * 16.0 - st.pz;
                let vd = vdx * vdx + vdy * vdy + vdz * vdz;
                if vd > oldest_d2 {
                    oldest_d2 = vd;
                    oldest_s = s;
                }
            }
            s = s + 1;
        }
        if oldest_s < 0 { break; }
        let old_idx = (g_mob.l1_inw_by[oldest_s] << 8) | (g_mob.l1_inw_bz[oldest_s] << 4) | g_mob.l1_inw_bx[oldest_s];
        if g_mob.l1_slot_grid[old_idx] == oldest_s { g_mob.l1_slot_grid[old_idx] = -1; }
        g_mob.l1_inw_valid[oldest_s] = 0;
        fbw_gl_set_l1_inward_meta(oldest_s, 0, 0, 0, 0, 0);
        l1_active = l1_active - 1;
        prune_l1 = prune_l1 + 1;
        any_dirty = 1;
    }

    g_mob.inw_pending = if l0_unpinned > 0 || l1_unpinned > 0 ||
                          l0_active > l0_cap || l1_active > l1_cap { 1 } else { 0 };
    if any_dirty != 0 {
        fbw_gl_mark_inward_dirty();
    }
}

fn sync_dynamic_to_gl() {
    let st = core();
    fbw_gl_clear_dynamic();

    var i: i32 = 0;
    while i < MAX_ENTITIES {
        if st.entities[i].active != 0 {
            fbw_gl_push_entity(
                st.entities[i].kind,
                (st.entities[i].x * 1000.0) as! i32,
                (st.entities[i].y * 1000.0) as! i32,
                (st.entities[i].z * 1000.0) as! i32,
                st.entities[i].hp,
                st.entities[i].max_hp,
                st.entities[i].freeze_ms,
            );
        }
        i = i + 1;
    }

    i = 0;
    while i < MAX_SHOTS {
        if st.shots[i].active != 0 {
            fbw_gl_push_shot(
                (st.shots[i].x * 1000.0) as! i32,
                (st.shots[i].y * 1000.0) as! i32,
                (st.shots[i].z * 1000.0) as! i32,
                st.shots[i].rgb as! i32,
            );
        }
        i = i + 1;
    }

    i = 0;
    while i < MAX_PARTICLES {
        if st.particles[i].active != 0 {
            fbw_gl_push_particle(
                (st.particles[i].x * 1000.0) as! i32,
                (st.particles[i].y * 1000.0) as! i32,
                (st.particles[i].z * 1000.0) as! i32,
                st.particles[i].rgb as! i32,
            );
        }
        i = i + 1;
    }

    if st.markers[0].used != 0 && st.markers[0].depth == st.depth {
        fbw_gl_push_entity(
            ENT_MARKER_BEACON,
            (st.markers[0].px * 1000.0) as! i32,
            (st.markers[0].py * 1000.0) as! i32,
            (st.markers[0].pz * 1000.0) as! i32,
            1, 1, 0,
        );
    }

    if st.beam_timer_ms > 0 {
        fbw_gl_push_beam(
            1,
            (st.beam_x1 * 1000.0) as! i32,
            (st.beam_y1 * 1000.0) as! i32,
            (st.beam_z1 * 1000.0) as! i32,
            (st.beam_x2 * 1000.0) as! i32,
            (st.beam_y2 * 1000.0) as! i32,
            (st.beam_z2 * 1000.0) as! i32,
            st.beam_rgb as! i32,
        );
    }
    fbw_gl_set_render_opts(st.show_chunk_grid, 1);
    var lcnt: i32 = 0;
    // Player headlamp (illuminates dark caves cleanly)
    fbw_gl_push_light(
        (st.px * 1000.0) as! i32,
        (st.py * 1000.0) as! i32,
        (st.pz * 1000.0) as! i32,
        0xC8DCFF,
        if st.depth >= 1 { 8500 } else { 6000 },
    );
    lcnt = lcnt + 1;
    // Active Plasma Flares
    i = 0;
    while i < MAX_ENTITIES && lcnt < 5 {
        if st.entities[i].active != 0 && st.entities[i].kind == ENT_FLARE {
            fbw_gl_push_light(
                (st.entities[i].x * 1000.0) as! i32,
                (st.entities[i].y * 1000.0) as! i32,
                (st.entities[i].z * 1000.0) as! i32,
                0xFFEC96,
                11500,
            );
            lcnt = lcnt + 1;
        }
        i = i + 1;
    }
    if st.beam_timer_ms > 0 && lcnt < 6 {
        fbw_gl_push_light(
            (st.beam_x2 * 1000.0) as! i32,
            (st.beam_y2 * 1000.0) as! i32,
            (st.beam_z2 * 1000.0) as! i32,
            (st.beam_rgb & 0xFFFFFF) as! i32,
            7500,
        );
    }
}

// ---------------------------------------------------------------------------
// Continuous Mobile Input + Simulation Tick
// ---------------------------------------------------------------------------

fn step_mobile_controls(dt_ms: i32) {
    let st = core();
    if st.screen != SCREEN_PLAY { return; }

    let dt_s = (dt_ms as f64) * 0.001;
    let thrust: f64 = 18.0 * dt_s;

    let cy = fcos(st.yaw);
    let sy = fsin(st.yaw);
    let cp = fcos(st.pitch);
    let sp = fsin(st.pitch);
    let cr = if st.true_up != 0 { 1.0 } else { fcos(st.roll) };
    let sr = if st.true_up != 0 { 0.0 } else { fsin(st.roll) };

    let fx = cp * cy;
    let fy = sp;
    let fz = cp * sy;

    let rx0 = -sy;
    let rz0 = cy;
    let ux0 = -sp * cy;
    let uy0 = cp;
    let uz0 = -sp * sy;

    let rx = rx0 * cr + ux0 * sr;
    let ry = uy0 * sr;
    let rz = rz0 * cr + uz0 * sr;

    let ux = ux0 * cr - rx0 * sr;
    let uy = uy0 * cr;
    let uz = uz0 * cr - rz0 * sr;

    // Virtual flight stick -> camera-aligned forward + roll-aligned strafe
    if fabs(g_mob.stick_dx) > 0.08 || fabs(g_mob.stick_dy) > 0.08 {
        let fwd = -g_mob.stick_dy * thrust;
        let strafe = g_mob.stick_dx * thrust;
        apply_thrust(fx * fwd + rx * strafe, fy * fwd + ry * strafe, fz * fwd + rz * strafe);
    }

    if g_mob.hold_up != 0 {
        if st.true_up != 0 {
            apply_thrust(0.0, thrust * 0.9, 0.0);
        } else {
            apply_thrust(ux * thrust * 0.9, uy * thrust * 0.9, uz * thrust * 0.9);
        }
    }
    if g_mob.hold_dn != 0 {
        if st.true_up != 0 {
            apply_thrust(0.0, -thrust * 0.9, 0.0);
        } else {
            apply_thrust(-ux * thrust * 0.9, -uy * thrust * 0.9, -uz * thrust * 0.9);
        }
    }
    if g_mob.hold_roll_l != 0 {
        st.roll = fbw_wrap_angle(st.roll - 1.8 * dt_s);
    }
    if g_mob.hold_roll_r != 0 {
        st.roll = fbw_wrap_angle(st.roll + 1.8 * dt_s);
    }
    if g_mob.hold_fire != 0 {
        if st.fire_cd_ms <= 0 {
            fire_weapon(0);
        }
    }
}

fn drain_pending_sfx() {
    let st = core();
    if st.pending_sfx >= 0 {
        fbw_sound_fx(st.pending_sfx);
        st.pending_sfx = -1;
    }
}

fn fbw_mobile_tick_and_draw(w: i32, h: i32) {
    let st = core();
    if g_mob.lay.w != w || g_mob.lay.h != h {
        g_mob.lay = compute_mobile_layout(w, h);
    }

    let now = fbw_now_ms();
    var dt_ms = now - g_mob.last_ms;
    g_mob.last_ms = now;
    if dt_ms < 1 { dt_ms = 16; }
    if dt_ms > 50 { dt_ms = 50; }

    st.frame_cnt = st.frame_cnt + 1;
    let fps_dt = now - g_mob.fps_ms;
    if fps_dt >= 500 {
        st.fps = clamp_i((st.frame_cnt * 1000) / fps_dt, 1, 240);
        st.frame_cnt = 0;
        g_mob.fps_ms = now;
    }

    let prev_depth = st.depth;

    if st.screen == SCREEN_PLAY {
        step_mobile_controls(dt_ms);
        step_simulation(dt_ms);
        drain_pending_sfx();
        let streamed_nb = resolve_pending_neighbors(20);  // stream far-ring chunks (20/frame, ring+view-prioritized)
        if streamed_nb > 0 { g_mob.inw_force = 1; }
        g_mob.autosave_ms = g_mob.autosave_ms + dt_ms;
        if (st.autosave_dirty != 0 && g_mob.autosave_ms >= 3500) || g_mob.autosave_ms >= 15000 {
            let _ = fbw_save_game();
        }
    } else {
        st.anim_ms = st.anim_ms + dt_ms;
        if st.msg_ms > 0 {
            st.msg_ms = st.msg_ms - dt_ms;
            if st.msg_ms < 0 { st.msg_ms = 0; }
        }
        if st.screen == SCREEN_ARCADE && st.arcade_active != 0 {
            st.arcade_timer_ms = st.arcade_timer_ms - dt_ms;
            if st.arcade_timer_ms <= 0 {
                st.arcade_timer_ms = 0;
                st.arcade_active = 0;
                fbw_sound_fx(SFX_LEVEL_UP);
                set_status_msg("ARCADE TIME UP! Gold & XP kept!", 2000);
            }
        }
    }

    // Depth changes need a hard GL resync; chunk crossings and block edits are
    // handled incrementally by sync_chunks_to_gl (no full neighbor re-push).
    if st.depth != prev_depth {
        g_mob.sync_force = 1;
    }

    if st.lod_dist_level < 1 || st.lod_dist_level > 7 {
        st.lod_dist_level = 4;
    }
    if st.view_chunk_radius < 1 || st.view_chunk_radius > 3 {
        st.view_chunk_radius = 2;
    }
    // 1. Hardware OpenGL Pass (Sky + 5 Macro Parents + Layer 0 + Inward 1/16x LOD + Dynamic)
    fbw_gl_set_lod_config(st.disable_lod, st.lod_dist_level);
    sync_chunks_to_gl();
    sync_inward_to_gl();
    sync_dynamic_to_gl();
    fbw_gl_set_viewport(w, h, st.depth, cur_biome(), st.flash_rgb as! i32, st.flash_ms);
    fbw_gl_set_camera(
        (st.px * 1000.0) as! i32,
        (st.py * 1000.0) as! i32,
        (st.pz * 1000.0) as! i32,
        (st.yaw * 1000.0) as! i32,
        (st.pitch * 1000.0) as! i32,
        (st.roll * 1000.0) as! i32,
        st.anim_ms as! i32,
    );
    fbw_gl_render_3d();

    // 2. 2D CNFG Overlay: HUD + Touch Controls + Interactive Modals / UI Editor
    if st.screen == SCREEN_EDIT_UI {
        draw_ui_editor_overlay(w, h);
    } else {
        draw_mobile_hud(w, h);
        if st.screen == SCREEN_PLAY {
            draw_mobile_controls();
        } else {
            draw_mobile_modal(w, h);
        }
    }
}

// ---------------------------------------------------------------------------
// 2D HUD, Crosshair, Minimap & Touch Controls Overlay
// ---------------------------------------------------------------------------

fn buf_str(buf: u8[160]&, len: i32&, s: const u8[:]) {
    var i: i32 = 0;
    let n = s.len as! i32;
    while i < n && len < 158 {
        buf[len] = s[i];
        len = len + 1;
        i = i + 1;
    }
}

fn buf_int(buf: u8[160]&, len: i32&, val_in: i32) {
    var v = val_in;
    if v < 0 {
        if len < 158 { buf[len] = '-'; len = len + 1; }
        v = -v;
    }
    var tmp: u8[16] = [0; 16];
    var tl:  i32    = 0;
    if v == 0 {
        tmp[0] = '0'; tl = 1;
    } else {
        while v > 0 && tl < 16 {
            tmp[tl] = (0x30 + (v % 10)) as! u8;
            v = v / 10;
            tl = tl + 1;
        }
    }
    var i = tl - 1;
    while i >= 0 && len < 158 {
        buf[len] = tmp[i];
        len = len + 1;
        i = i - 1;
    }
}

fn wep_tag(w: i32, quasar: i32) -> const u8[:] {
    if w == 0 { return "1:PLS"; }
    if w == 1 { return "2:CAN"; }
    if w == 2 { return "3:LSR"; }
    if w == 3 { return "4:RKT"; }
    if w == 4 { return "5:HOM"; }
    if w == 5 { return "6:MNG"; }
    if w == 6 { return "7:RAL"; }
    if w == 7 { return "8:EMP"; }
    if w == 8 { return "9:NUK"; }
    if quasar != 0 { return "0:QSR"; }
    return "0:DRK";
}

fn buf_pad2(buf: u8[160]&, len: i32&, v: i32) {
    if v < 10 {
        if len < 158 { buf[len] = '0'; len = len + 1; }
    }
    buf_int(buf, len, v);
}

// ---------------------------------------------------------------------------
// Shared UI geometry & text fitting helpers
// ---------------------------------------------------------------------------

fn modal_rect(w: i32, h: i32) -> ModalRect {
    let mw = clamp_i((w * 74) / 100, 420, 780);
    let mh = clamp_i((h * 84) / 100, 260, 580);
    return ModalRect { mx: (w - mw) / 2, my: (h - mh) / 2, mw: mw, mh: mh };
}

fn modal_list_rh(mh: i32, count: i32) -> i32 {
    if count <= 0 { return 18; }
    return clamp_i((mh - 90) / count, 17, 34);
}

fn modal_list_y(my: i32, mh: i32, count: i32, idx: i32) -> i32 {
    return my + 46 + idx * modal_list_rh(mh, count);
}

fn modal_footer_top(my: i32, mh: i32) -> i32 { return my + mh - 44; }
fn modal_footer_bottom(my: i32, mh: i32) -> i32 { return my + mh - 14; }

fn pause_block_h(mh: i32) -> i32 {
    return clamp_i((mh - 62) / 9, 24, 34);
}

fn pause_row_y(my: i32, mh: i32, idx: i32) -> i32 {
    return my + 38 + idx * (pause_block_h(mh) + 2);
}

fn modal_slider_x1(mx: i32, mw: i32) -> i32 { return mx + (mw * 50) / 100; }
fn modal_slider_x2(mx: i32, mw: i32) -> i32 { return mx + mw - 30; }

fn arcade_grid_h(mr: ModalRect) -> i32 {
    let play_y = modal_footer_top(mr.my, mr.mh) - 36;
    let avail = play_y - 6 - (mr.my + 62);
    return clamp_i((avail - 12) / 3, 24, 72);
}

fn relic_card_h(mh: i32) -> i32 { return clamp_i((mh - 132) / 3, 42, 90); }
fn relic_card_y(my: i32, mh: i32, idx: i32) -> i32 { return my + 40 + idx * (relic_card_h(mh) + 4); }

fn summary_row_y(my: i32, mh: i32, row: i32) -> i32 { return my + mh - 80 + row * 36; }

fn victory_btn_h(mh: i32) -> i32 { return clamp_i((mh - 120) / 5, 34, 52); }
fn victory_row_y(my: i32, mh: i32, idx: i32) -> i32 {
    return my + 100 + idx * (victory_btn_h(mh) + 10);
}

fn f2_row_h(mh: i32) -> i32 { return clamp_i((mh - 138) / 5, 22, 32); }
fn f2_row_y(my: i32, mh: i32, row: i32) -> i32 {
    return my + 78 + row * (f2_row_h(mh) + 4);
}

fn buf_hex32(buf: u8[160]&, len: i32&, val: u32) {
    var v = val;
    var k: i32 = 0;
    while k < 8 && len < 158 {
        let d = ((v >> 28) & 0xF) as! i32;
        buf[len] = (if d < 10 { 0x30 + d } else { 0x41 + (d - 10) }) as! u8;
        len = len + 1;
        v = v << 4;
        k = k + 1;
    }
}

fn wep_mod_w(w: i32) -> i32 { return clamp_i(w / 14, 62, 86); }
fn wep_slot_w(w: i32) -> i32 { return (w - 34 - wep_mod_w(w)) / NUM_WEAPONS; }
fn wep_mod_x1(w: i32) -> i32 { return w - 14 - wep_mod_w(w); }

fn wep_short_tag(w: i32, quasar: i32) -> const u8[:] {
    if w == 0 { return "1P"; }
    if w == 1 { return "2C"; }
    if w == 2 { return "3L"; }
    if w == 3 { return "4R"; }
    if w == 4 { return "5H"; }
    if w == 5 { return "6M"; }
    if w == 6 { return "7R"; }
    if w == 7 { return "8E"; }
    if w == 8 { return "9N"; }
    if quasar != 0 { return "0Q"; }
    return "0D";
}

fn mobile_new_run_seed() -> u64 {
    let st = core();
    var seed = ((fbw_now_ms() as! u64) << 32) ^ st.rng ^ (st.play_ms as! u64) ^ 0x9E3779B97F4A7C15;
    if seed == 0 { seed = 0x52554E215EED; }
    return seed;
}

fn mobile_start_new_run() {
    let st = core();
    run_start(mobile_new_run_seed());
    st.screen = SCREEN_PLAY;
    g_mob.sync_force = 1;
    fbw_mobile_save_now();
}

fn draw_text_fit_sc(x: i32, y: i32, max_w: i32, s: const u8[:], color: u32, center: bool, sc0: i32) {
    var sc = clamp_i(sc0, 1, 3);
    while sc > 1 && fbw_text_w(s, sc) > max_w {
        sc = sc - 1;
    }
    let tw = fbw_text_w(s, sc);
    var tx = x;
    if center { tx = x + (max_w - tw) / 2; }
    set_color(color);
    fbw_text(tx, y, s, sc);
}

fn draw_text_fit(x: i32, y: i32, max_w: i32, s: const u8[:], color: u32, center: bool) {
    draw_text_fit_sc(x, y, max_w, s, color, center, 2);
}

fn draw_title_fit(x: i32, y: i32, max_w: i32, s: const u8[:], color: u32, center: bool) {
    draw_text_fit_sc(x, y, max_w, s, color, center, 3);
}

fn draw_modal_btn_fit(x1: i32, y1: i32, x2: i32, y2: i32, label: const u8[:], fill: u32, text_col: u32) {
    fbw_box(x1, y1, x2, y2, fill, 0x475569FF);
    draw_text_fit(x1 + 10, y1 + ((y2 - y1) - 16) / 2, x2 - x1 - 20, label, text_col, false);
}

fn run_owned_relic_count() -> i32 {
    let st = core();
    var c: i32 = 0;
    var i: i32 = 1;
    while i <= RELIC_COUNT {
        if st.run_relics[i] > 0 { c = c + 1; }
        i = i + 1;
    }
    return c;
}

fn draw_text_wrap(x: i32, y: i32, max_w: i32, line_h: i32, s: const u8[:], color: u32, max_lines: i32, sc: i32) -> i32 {
    let n = s.len as! i32;
    var start: i32 = 0;
    var line:  i32 = 0;
    while line < max_lines && start < n {
        var fit = start;
        var last_space: i32 = -1;
        var e = start;
        var done: i32 = 0;
        while e < n && done == 0 {
            if s[e] == ' ' { last_space = e; }
            e = e + 1;
            if fbw_text_w(s[start..e], sc) > max_w {
                done = 1;
            } else {
                fit = e;
            }
        }
        if fit < n && last_space > start { fit = last_space; }
        if fit <= start { fit = start + 1; }
        set_color(color);
        fbw_text(x, y + line * line_h, s[start..fit], sc);
        start = fit;
        while start < n && s[start] == ' ' { start = start + 1; }
        line = line + 1;
    }
    return line;
}

fn wrap_line_count(max_w: i32, s: const u8[:], sc: i32) -> i32 {
    let n = s.len as! i32;
    if n <= 0 || max_w <= 0 { return 1; }
    var start: i32 = 0;
    var line:  i32 = 0;
    while start < n {
        var fit = start;
        var last_space: i32 = -1;
        var e = start;
        var done: i32 = 0;
        while e < n && done == 0 {
            if s[e] == ' ' { last_space = e; }
            e = e + 1;
            if fbw_text_w(s[start..e], sc) > max_w { done = 1; } else { fit = e; }
        }
        if fit < n && last_space > start { fit = last_space; }
        if fit <= start { fit = start + 1; }
        start = fit;
        while start < n && s[start] == ' ' { start = start + 1; }
        line = line + 1;
    }
    return if line > 0 { line } else { 1 };
}

fn draw_hud_banner_box(cx: i32, y: i32, max_w: i32, s: const u8[:], fg: u32, bd: u32, sc: i32) -> i32 {
    var use_sc = sc;
    if use_sc > 1 && fbw_text_w(s, use_sc) > max_w && fbw_text_w(s, use_sc - 1) <= max_w {
        use_sc = use_sc - 1;
    }
    let raw_w = fbw_text_w(s, use_sc);
    var tw = if raw_w < max_w { raw_w } else { max_w };
    if tw < 20 { tw = 20; }
    let lines = wrap_line_count(tw, s, use_sc);
    let line_h: i32 = if use_sc >= 2 { 18 } else { 10 };
    let bpad:   i32 = if use_sc >= 2 { 8 } else { 5 };
    let bh:     i32 = lines * line_h + bpad * 2 - 2;
    let x1 = cx - tw / 2 - bpad;
    let x2 = cx + tw / 2 + bpad;
    fbw_box(x1, y, x2, y + bh, 0x0F172AFF, bd);
    draw_text_wrap(cx - tw / 2, y + bpad, tw, line_h, s, fg, lines, use_sc);
    return y + bh + 4;
}

fn draw_mobile_hud(w: i32, h: i32) {
    let st = core();
    let l = &g_mob.lay;

    // Top status bar
    fbw_box(0, 0, w, l.top_h, 0x0A101CE0, 0x22D3EE80);

    let btn_w = clamp_i(w / 15, 56, 86);
    let btn_h = l.top_h - 14;
    let gap: i32 = 5;
    let btn_start = w - 10 - 7 * btn_w - 6 * gap;
    let avail1 = if btn_start - 20 > 60 { btn_start - 20 } else { 60 };
    let avail2 = avail1;

    var b1: u8[160] = [0; 160];
    var n1: i32     = 0;
    buf_str(b1, n1, "HP "); buf_int(b1, n1, st.hp);
    buf_str(b1, n1, "/"); buf_int(b1, n1, st.max_hp);
    buf_str(b1, n1, " SHD "); buf_int(b1, n1, st.shields);
    buf_str(b1, n1, " ARM "); buf_int(b1, n1, st.armor);
    buf_str(b1, n1, " G "); buf_int(b1, n1, st.gold);
    buf_str(b1, n1, " K "); buf_int(b1, n1, st.keys);
    buf_str(b1, n1, " T "); buf_int(b1, n1, st.trophies);
    if fbw_text_w(b1[0..n1], 2) > avail1 {
        n1 = 0;
        buf_str(b1, n1, "HP "); buf_int(b1, n1, st.hp);
        buf_str(b1, n1, "/"); buf_int(b1, n1, st.max_hp);
        buf_str(b1, n1, " G "); buf_int(b1, n1, st.gold);
        buf_str(b1, n1, " Lv"); buf_int(b1, n1, st.level);
        buf_str(b1, n1, " K "); buf_int(b1, n1, st.keys);
    }
    if fbw_text_w(b1[0..n1], 2) > avail1 {
        n1 = 0;
        buf_str(b1, n1, "HP "); buf_int(b1, n1, st.hp);
        buf_str(b1, n1, " G "); buf_int(b1, n1, st.gold);
    }
    b1[n1] = 0;
    set_color(0xF8FAFCFF);
    fbw_text(12, 10, b1[0..n1], 2);

    let pt_sec = (st.play_ms / 1000) as! i32;
    let pt_min = pt_sec / 60;
    let pt_rem = pt_sec % 60;
    let rcnt = run_owned_relic_count();
    var b2: u8[160] = [0; 160];
    var n2: i32     = 0;
    if st.run_active != 0 {
        buf_str(b2, n2, "F"); buf_int(b2, n2, st.run_floor);
        buf_str(b2, n2, "/12 "); buf_str(b2, n2, run_objective_name(st.run_objective));
        buf_str(b2, n2, " R"); buf_int(b2, n2, rcnt); buf_str(b2, n2, " ");
    }
    buf_str(b2, n2, biome_name(cur_biome()));
    buf_str(b2, n2, " LVL "); buf_int(b2, n2, st.depth);
    buf_str(b2, n2, " Lv"); buf_int(b2, n2, st.level);
    buf_str(b2, n2, " XP"); buf_int(b2, n2, (st.xp * 100) / xp_to_next(st.level));
    buf_str(b2, n2, "% FPS "); buf_int(b2, n2, st.fps);
    buf_str(b2, n2, " "); buf_pad2(b2, n2, pt_min); buf_str(b2, n2, ":"); buf_pad2(b2, n2, pt_rem);
    if st.dps_val > 0 { buf_str(b2, n2, " DPS "); buf_int(b2, n2, st.dps_val); }
    if st.quasar_drive_ms > 0 { buf_str(b2, n2, " [QSR]"); }
    else if st.black_hole_drive_ms > 0 { buf_str(b2, n2, " [BH-DRV]"); }
    if st.genesis_mode != 0 { buf_str(b2, n2, " [GEN]"); }
    if fbw_text_w(b2[0..n2], 2) > avail2 {
        n2 = 0;
        buf_str(b2, n2, biome_name(cur_biome()));
        buf_str(b2, n2, " L"); buf_int(b2, n2, st.depth);
        buf_str(b2, n2, " Lv"); buf_int(b2, n2, st.level);
        if st.run_active != 0 {
            buf_str(b2, n2, " F"); buf_int(b2, n2, st.run_floor);
            buf_str(b2, n2, "/12 "); buf_str(b2, n2, run_objective_name(st.run_objective));
            buf_str(b2, n2, " R"); buf_int(b2, n2, rcnt);
        }
        buf_str(b2, n2, " "); buf_pad2(b2, n2, pt_min); buf_str(b2, n2, ":"); buf_pad2(b2, n2, pt_rem);
    }
    if fbw_text_w(b2[0..n2], 2) > avail2 {
        n2 = 0;
        let bn = biome_name(cur_biome());
        let bl = bn.len as! i32;
        let cut = if bl > 4 { 4 } else { bl };
        buf_str(b2, n2, "B"); buf_str(b2, n2, bn[0..cut]);
        if st.run_active != 0 {
            buf_str(b2, n2, " F"); buf_int(b2, n2, st.run_floor);
            buf_str(b2, n2, "/12 "); buf_str(b2, n2, run_objective_name(st.run_objective));
            buf_str(b2, n2, " L"); buf_int(b2, n2, st.depth);
            buf_str(b2, n2, " R"); buf_int(b2, n2, rcnt);
        } else {
            buf_str(b2, n2, " L"); buf_int(b2, n2, st.depth);
            buf_str(b2, n2, " Lv"); buf_int(b2, n2, st.level);
        }
    }
    if fbw_text_w(b2[0..n2], 2) > avail2 {
        n2 = 0;
        if st.run_active != 0 {
            buf_str(b2, n2, "F"); buf_int(b2, n2, st.run_floor);
            buf_str(b2, n2, "/12 L"); buf_int(b2, n2, st.depth);
            buf_str(b2, n2, " R"); buf_int(b2, n2, rcnt);
        } else {
            buf_str(b2, n2, "L"); buf_int(b2, n2, st.depth);
            buf_str(b2, n2, " Lv"); buf_int(b2, n2, st.level);
        }
        if fbw_text_w(b2[0..n2], 2) > avail2 {
            n2 = 0;
            if st.run_active != 0 {
                buf_str(b2, n2, "F"); buf_int(b2, n2, st.run_floor);
                buf_str(b2, n2, "/12 L"); buf_int(b2, n2, st.depth);
            } else {
                buf_str(b2, n2, "L"); buf_int(b2, n2, st.depth);
            }
        }
    }
    b2[n2] = 0;
    set_color(0x38BDF8FF);
    fbw_text(12, 34, b2[0..n2], 2);

    // Top-right quick utility buttons: [META][MAP][RKT][TRU][MRK][INFO][MENU] (drawn right-to-left)
    var bx = w - 10 - btn_w;
    let by = 7 + (btn_h - 16) / 2;

    fbw_box(bx, 7, bx + btn_w, 7 + btn_h, 0x334155EE, 0xFACC15FF);
    draw_text_fit(bx + 4, by, btn_w - 8, "MENU", 0xFACC15FF, true);
    bx = bx - btn_w - gap;

    fbw_box(bx, 7, bx + btn_w, 7 + btn_h, 0x1E293BEE, 0x38BDF8FF);
    draw_text_fit(bx + 4, by, btn_w - 8, "INFO", 0x38BDF8FF, true);
    bx = bx - btn_w - gap;

    fbw_box(bx, 7, bx + btn_w, 7 + btn_h, 0x1E293BEE, 0x4ADE80FF);
    draw_text_fit(bx + 4, by, btn_w - 8, "MRK", 0x4ADE80FF, true);
    bx = bx - btn_w - gap;

    fbw_box(bx, 7, bx + btn_w, 7 + btn_h, if st.true_up != 0 { 0x0E7490EE } else { 0x1E293BEE }, 0x38BDF8FF);
    draw_text_fit(bx + 4, by, btn_w - 8, "TRU", 0xFFFFFFFF, true);
    bx = bx - btn_w - gap;

    fbw_box(bx, 7, bx + btn_w, 7 + btn_h, if st.rocket_mode != 0 { 0xB45309EE } else { 0x1E293BEE }, 0xFB923CFF);
    draw_text_fit(bx + 4, by, btn_w - 8, "RKT", 0xFFFFFFFF, true);
    bx = bx - btn_w - gap;

    fbw_box(bx, 7, bx + btn_w, 7 + btn_h, if st.show_minimap != 0 { 0x065F46EE } else { 0x1E293BEE }, 0x4ADE80FF);
    draw_text_fit(bx + 4, by, btn_w - 8, "MAP", 0xFFFFFFFF, true);
    bx = bx - btn_w - gap;

    fbw_box(bx, 7, bx + btn_w, 7 + btn_h, 0x4C1D95EE, 0xE879F9FF);
    draw_text_fit(bx + 3, by, btn_w - 6, "META", 0xF5D0FEFF, true);

    // Center crosshair
    let cx = w / 2;
    let cy = h / 2;
    set_color(if st.target_max_hp > 0 { 0xF87171FF } else if st.near_prompt_len > 0 || st.near_ring_kind != ENT_NONE { 0xFACC15FF } else { 0xFFFFFFFF });
    draw_segment(cx - 12, cy, cx - 4, cy);
    draw_segment(cx + 4, cy, cx + 12, cy);
    draw_segment(cx, cy - 12, cx, cy - 4);
    draw_segment(cx, cy + 4, cx, cy + 12);

    // 3D-Projected Waypoint Compass for Active Marker (or Short Marker slot 0)
    var mslot = st.active_marker;
    if mslot < 0 || mslot >= MAX_MARKERS || st.markers[mslot].used == 0 {
        mslot = if st.markers[0].used != 0 { 0 } else { -1 };
    }
    if mslot >= 0 {
        let mk = &st.markers[mslot];
        if mk.depth == st.depth {
            let mdx = mk.px - st.px;
            let mdy = mk.py - st.py;
            let mdz = mk.pz - st.pz;
            let mdist = fsqrt(mdx * mdx + mdy * mdy + mdz * mdz);
            if mdist > 0.6 {
                let cp = fcos(st.pitch);
                let sp = fsin(st.pitch);
                let cya = fcos(st.yaw);
                let sya = fsin(st.yaw);
                let cr = if st.true_up != 0 { 1.0 } else { fcos(st.roll) };
                let sr = if st.true_up != 0 { 0.0 } else { fsin(st.roll) };
                let fx = cp * cya;
                let fy = sp;
                let fz = cp * sya;
                let rx0 = -sya;
                let rz0 = cya;
                let ux0 = -sp * cya;
                let uy0 = cp;
                let uz0 = -sp * sya;
                let rx = rx0 * cr + ux0 * sr;
                let ry = uy0 * sr;
                let rz = rz0 * cr + uz0 * sr;
                let ux = ux0 * cr - rx0 * sr;
                let uy = uy0 * cr;
                let uz = uz0 * cr - rz0 * sr;
                let cvz = mdx * fx + mdy * fy + mdz * fz;
                let cvx = mdx * rx + mdy * ry + mdz * rz;
                let cvy = mdx * ux + mdy * uy + mdz * uz;
                let aspect = if h > 0 { (w as f64) / (h as f64) } else { 1.777 };
                var sx_n: f64 = 0.0;
                var sy_n: f64 = 0.0;
                if cvz > 0.25 {
                    sx_n = cvx / (cvz * 0.74 * aspect);
                    sy_n = cvy / (cvz * 0.74);
                } else {
                    let plen = fsqrt(cvx * cvx + cvy * cvy + 0.0001);
                    sx_n = (cvx / plen) * 1.15;
                    sy_n = (cvy / plen) * 1.15;
                }
                let wx = clamp_i(cx + ((sx_n * ((w / 2) as f64)) as! i32), 28, w - 28);
                let wy = clamp_i(cy - ((sy_n * ((h / 2) as f64)) as! i32), l.top_h + 44, l.wep_y1 - 24);
                fbw_box(wx - 7, wy - 7, wx + 7, wy + 7, 0x22C55ECC, 0xFFFFFFFF);
                var wb: u8[160] = [0; 160];
                var wn: i32     = 0;
                buf_str(wb, wn, "MRK "); buf_int(wb, wn, ffloor(mdist)); buf_str(wb, wn, "m");
                wb[wn] = 0;
                set_color(0x4ADE80FF);
                fbw_text(wx + 10, wy - 7, wb[0..wn], 2);
            }
        }
    }

    // Proximity prompt, status toast, run prompts & crosshair Target HP Bar.
    // While a modal is open the world HUD banners are suppressed so ghosts never
    // peek around the opaque modal panel.
    if st.screen == SCREEN_PLAY {
        var banner_y = l.top_h + 8;
        // Keep banners inside the clear central corridor between the left pads
        // and the right action cluster / minimap so they never sit under controls.
        let hud_narrow = w < 860;
        let hud_bw = if hud_narrow { clamp_i(w - 436, 160, 360) } else { w - 460 };
        let hud_cx = w / 2;
        let banner_sc: i32 = if hud_narrow { 1 } else { 2 };

        // Compact active-boss bar (wide layouts only; narrow uses target readout).
        if st.run_active != 0 && w >= 860 {
            var bkind: i32 = 0;
            var bhp:   i32 = 0;
            var bmhp:  i32 = 0;
            var ei:    i32 = 0;
            while ei < MAX_ENTITIES {
                if st.entities[ei].active != 0 &&
                   (st.entities[ei].kind == ENT_SINGULARITY || st.entities[ei].kind == ENT_TON618_BOSS) {
                    if bkind == 0 || st.entities[ei].hp > bhp {
                        bkind = st.entities[ei].kind;
                        bhp = st.entities[ei].hp;
                        bmhp = st.entities[ei].max_hp;
                    }
                }
                ei = ei + 1;
            }
            if bkind != 0 && bmhp > 0 {
                let bw = clamp_i(hud_bw, 260, 560);
                let bx1 = cx - bw / 2;
                fbw_box(bx1, banner_y, bx1 + bw, banner_y + 34, 0x0B1220FF, 0xE879F9FF);
                var bbuf: u8[160] = [0; 160];
                var blen: i32     = 0;
                buf_str(bbuf, blen, entity_label(bkind));
                buf_str(bbuf, blen, "  HP "); buf_int(bbuf, blen, bhp);
                buf_str(bbuf, blen, "/"); buf_int(bbuf, blen, bmhp);
                bbuf[blen] = 0;
                draw_text_fit(bx1 + 12, banner_y + 4, bw - 24, bbuf[0..blen], 0xF5D0FEFF, false);
                let bar_w = bw - 24;
                let fill_w = clamp_i((bar_w * bhp) / bmhp, 0, bar_w);
                fbw_box(bx1 + 12, banner_y + 24, bx1 + 12 + bar_w, banner_y + 31, 0x1E293BFF, 0x64748BFF);
                if fill_w > 2 {
                    set_color(0xE879F9FF);
                    draw_rect(bx1 + 13, banner_y + 25, bx1 + 11 + fill_w, banner_y + 30);
                }
                banner_y = banner_y + 40;
            }
        }

        if st.run_active != 0 {
            var ob: u8[160] = [0; 160];
            var ol: i32     = 0;
            buf_str(ob, ol, run_objective_name(st.run_objective));
            buf_str(ob, ol, ": ");
            buf_str(ob, ol, run_objective_directive());
            if st.run_objective_done == 0 {
                var tx: i32 = 0; var ty: i32 = 0; var tz: i32 = 0; var tk: i32 = 0;
                if run_find_target_cell(tx, ty, tz, tk) != 0 {
                    buf_str(ob, ol, "  [");
                    buf_str(ob, ol, run_target_label());
                    let ddx = ((tx as f64) + 0.5) - st.px;
                    let ddy = ((ty as f64) + 0.5) - st.py;
                    let ddz = ((tz as f64) + 0.5) - st.pz;
                    let ddist = fsqrt(ddx * ddx + ddy * ddy + ddz * ddz);
                    buf_str(ob, ol, " "); buf_int(ob, ol, ddist as! i32); buf_str(ob, ol, "m");
                    if ddy > 0.75 { buf_str(ob, ol, "^"); }
                    else if ddy < -0.75 { buf_str(ob, ol, "v"); }
                    buf_str(ob, ol, "]");
                }
            }
            ob[ol] = 0;
            let ocol: u32 = if st.run_objective_done != 0 { 0x4ADE80FF } else { 0xFDE047FF };
            banner_y = draw_hud_banner_box(hud_cx, banner_y, hud_bw, ob[0..ol], ocol, 0xFDE047AA, banner_sc);
        }

        if st.msg_ms > 0 && st.msg_len > 0 {
            banner_y = draw_hud_banner_box(hud_cx, banner_y, hud_bw, st.msg_buf[0..st.msg_len], 0xFACC15FF, 0xFACC15AA, banner_sc);
        } else if st.near_prompt_len > 0 {
            banner_y = draw_hud_banner_box(hud_cx, banner_y, hud_bw, st.near_prompt[0..st.near_prompt_len], 0x4ADE80FF, 0x4ADE80AA, banner_sc);
        } else if st.near_ring_kind != ENT_NONE {
            let rmsg = if st.near_ring_kind == ENT_RING_RED { "Tap USE on Red Ring to Grow 16x!" }
                       else if st.near_ring_kind == ENT_RING_PINK { "Tap USE on Pink Ring to Dive 256x!" }
                       else if st.near_ring_kind == ENT_RING_DANGER { "Tap USE on Danger Rift Ring (256x)!" }
                       else if st.near_ring_kind == ENT_RING_BLUE { "Tap USE on Blue Ring to Teleport!" }
                       else { "Tap USE on Green Ring to Shrink 16x!" };
            banner_y = draw_hud_banner_box(hud_cx, banner_y, hud_bw, rmsg, 0x38BDF8FF, 0x38BDF8AA, banner_sc);
        }

        if st.run_active != 0 && st.run_ring_prompt_len > 0 {
            let prompt_s = st.run_ring_prompt[0..st.run_ring_prompt_len];
            banner_y = draw_hud_banner_box(hud_cx, banner_y, hud_bw, prompt_s, 0xE879F9FF, 0xE879F9AA, banner_sc);
        }

        if st.target_name_len > 0 {
            let tname = st.target_name[0..st.target_name_len];
            let raw_tw = fbw_text_w(tname, 2);
            var bw: i32 = if raw_tw + 24 > 204 { raw_tw + 24 } else { 204 };
            if bw > hud_bw { bw = hud_bw; }
            let tw = bw - 24;
            let tsc:     i32 = if fbw_text_w(tname, 2) <= tw { 2 } else { 1 };
            let tline_h: i32 = if tsc >= 2 { 18 } else { 10 };
            let tlines = wrap_line_count(tw, tname, tsc);
            let block_h: i32 = (tlines - 1) * tline_h + (if tsc >= 2 { 16 } else { 8 });
            let bh:      i32 = 4 + block_h + (if st.target_max_hp > 0 { 17 } else { 4 });
            let bx1 = cx - bw / 2;
            fbw_box(bx1, banner_y, bx1 + bw, banner_y + bh, 0x0A101CFF, if st.target_max_hp > 0 { 0xF87171CC } else { 0x94A3B8AA });
            draw_text_wrap(bx1 + 12, banner_y + 4, tw, tline_h, tname, if st.target_max_hp > 0 { 0xFCA5A5FF } else { 0xE2E8F0FF }, tlines, tsc);
            if st.target_max_hp > 0 {
                let bar_y = banner_y + 4 + block_h + 4;
                let bar_w = bw - 20;
                let fill_w = clamp_i((bar_w * st.target_hp) / st.target_max_hp, 0, bar_w);
                fbw_box(bx1 + 10, bar_y, bx1 + 10 + bar_w, bar_y + 9, 0x1E293BFF, 0x64748BFF);
                if fill_w > 2 {
                    set_color(0xEF4444FF);
                    draw_rect(bx1 + 11, bar_y + 1, bx1 + 9 + fill_w, bar_y + 8);
                }
            }
        }
    }

    // Compact corner minimap (with cross-neighbor seam sampling!)
    if st.show_minimap != 0 && w >= 600 {
        let cell: i32 = 6;
        let ms:   i32 = 16 * cell;
        let mx = w - ms - 22;
        let my = l.top_h + 12;
        fbw_box(mx - 4, my - 4, mx + ms + 4, my + ms + 4, 0x080C18D8, 0x38BDF8AA);
        let py_i = clamp_i(ffloor(st.py), 0, 15);
        var z: i32 = 0;
        while z < 16 {
            var x: i32 = 0;
            while x < 16 {
                let blk = world_block_rel(x, py_i, z);
                if blk != BLK_AIR {
                    set_color(if is_block_shrinkable(blk) != 0 { 0x38BDF8FF } else { 0x64748BFF });
                    draw_rect(mx + x * cell, my + z * cell, mx + (x + 1) * cell, my + (z + 1) * cell);
                }
                x = x + 1;
            }
            z = z + 1;
        }
        let px_i = clamp_i(ffloor(st.px), 0, 15);
        let pz_i = clamp_i(ffloor(st.pz), 0, 15);
        // Rings, objective/key/altar and visible markers as tiny dots/edge ticks.
        var mei: i32 = 0;
        while mei < MAX_ENTITIES {
            if st.entities[mei].active != 0 {
                let k = st.entities[mei].kind;
                if run_ring_kind_ok(k) != 0 || k == ENT_KEY {
                    let ex = clamp_i(ffloor(st.entities[mei].x), 0, 15);
                    let ey = clamp_i(ffloor(st.entities[mei].y), 0, 15);
                    let ez = clamp_i(ffloor(st.entities[mei].z), 0, 15);
                    let ecol: u32 = if k == ENT_KEY { 0x22D3EEFF } else { map_ring_color(k) };
                    if ey == py_i {
                        set_color(ecol);
                        draw_rect(mx + ex * cell + 1, my + ez * cell + 1,
                                  mx + ex * cell + cell - 1, my + ez * cell + cell - 1);
                    } else {
                        let tx1 = mx + ex * cell + 1;
                        let tx2 = mx + (ex + 1) * cell - 1;
                        set_color(ecol);
                        if ey > py_i { draw_rect(tx1, my, tx2, my + 2); }
                        else { draw_rect(tx1, my + ms - 2, tx2, my + ms); }
                    }
                }
            }
            mei = mei + 1;
        }
        if st.run_active != 0 && st.run_objective_done == 0 {
            let ocnt = clamp_i(st.run_obj_count, 0, 6);
            var oj: i32 = 0;
            while oj < ocnt {
                let bx_o = clamp_i(st.run_obj_pos[oj * 3], 0, 15);
                let by_o = clamp_i(st.run_obj_pos[oj * 3 + 1], 0, 15);
                let bz_o = clamp_i(st.run_obj_pos[oj * 3 + 2], 0, 15);
                let ocol2: u32 = if st.run_objective == OBJ_SHRINE { 0xF472B6FF }
                                 else if st.run_objective == OBJ_HIVE { 0xEF4444FF }
                                 else if st.run_objective == OBJ_CAMP { 0x4ADE80FF } else { 0xFACC15FF };
                if by_o == py_i {
                    set_color(ocol2);
                    draw_rect(mx + bx_o * cell + 2, my + bz_o * cell + 2,
                              mx + bx_o * cell + cell - 1, my + bz_o * cell + cell - 1);
                } else {
                    let tx1 = mx + bx_o * cell + 1;
                    let tx2 = mx + (bx_o + 1) * cell - 1;
                    set_color(ocol2);
                    if by_o > py_i { draw_rect(tx1, my + 1, tx2, my + 3); }
                    else { draw_rect(tx1, my + ms - 3, tx2, my + ms - 1); }
                }
                oj = oj + 1;
            }
            if st.run_objective == OBJ_VAULT && st.keys == 0 {
                var kx: i32 = 0; var ky: i32 = 0; var kz: i32 = 0; var kc: i32 = 0;
                if run_find_target_cell(kx, ky, kz, kc) != 0 && kc == ENT_KEY {
                    if ky == py_i {
                        set_color(0x22D3EEFF);
                        draw_rect(mx + kx * cell + 1, my + kz * cell + 1,
                                  mx + kx * cell + cell - 1, my + kz * cell + cell - 1);
                    } else {
                        let tx1 = mx + kx * cell + 1;
                        let tx2 = mx + (kx + 1) * cell - 1;
                        set_color(0x22D3EEFF);
                        if ky > py_i { draw_rect(tx1, my + 2, tx2, my + 4); }
                        else { draw_rect(tx1, my + ms - 4, tx2, my + ms - 2); }
                    }
                }
            }
        }
        var mmi: i32 = 0;
        while mmi < MAX_MARKERS {
            if st.markers[mmi].used != 0 &&
               (st.markers[mmi].depth == st.depth || st.markers[mmi].is_long != 0) {
                let mx_c = clamp_i(ffloor(st.markers[mmi].px), 0, 15);
                let my_c = clamp_i(ffloor(st.markers[mmi].py), 0, 15);
                let mz_c = clamp_i(ffloor(st.markers[mmi].pz), 0, 15);
                let mcol: u32 = if st.markers[mmi].is_long != 0 { 0xF0ABFCFF } else { 0x86EFACFF };
                if my_c == py_i {
                    set_color(mcol);
                    draw_rect(mx + mx_c * cell + 2, my + mz_c * cell + 2,
                              mx + mx_c * cell + cell - 2, my + mz_c * cell + cell - 2);
                } else {
                    let tx1 = mx + mx_c * cell + 2;
                    let tx2 = mx + (mx_c + 1) * cell - 2;
                    set_color(mcol);
                    if my_c > py_i { draw_rect(tx1, my + 3, tx2, my + 5); }
                    else { draw_rect(tx1, my + ms - 5, tx2, my + ms - 3); }
                }
            }
            mmi = mmi + 1;
        }
        set_color(0xFACC15FF);
        draw_rect(mx + px_i * cell, my + pz_i * cell, mx + (px_i + 1) * cell, my + (pz_i + 1) * cell);
    }

    // Right-edge Steam-style vertical elevation bar (y / 16 + active marker height)
    let ev_y1 = l.top_h + 116;
    let ev_y2 = l.wep_y1 - 16;
    if ev_y2 - ev_y1 >= 48 {
        let ev_x1 = w - 14;
        let ev_x2 = w - 6;
        fbw_box(ev_x1, ev_y1, ev_x2, ev_y2, 0x0F172AC0, 0xFACC15AA);
        let yn = fclamp(st.py / 16.0, 0.0, 1.0);
        let py_px = ev_y2 - ((yn * ((ev_y2 - ev_y1 - 6) as f64)) as! i32) - 3;
        set_color(0xFACC15FF);
        draw_rect(ev_x1 + 1, py_px - 3, ev_x2 - 1, py_px + 3);
        if mslot >= 0 && st.markers[mslot].depth == st.depth {
            let myn = fclamp(st.markers[mslot].py / 16.0, 0.0, 1.0);
            let my_px = ev_y2 - ((myn * ((ev_y2 - ev_y1 - 4) as f64)) as! i32) - 2;
            set_color(0x4ADE80FF);
            draw_rect(ev_x1 + 1, my_px - 2, ev_x2 - 1, my_px + 2);
        }
    }

    // Active Weapon Mode label pill directly above weapon bar center
    let wmode_lbl = weapon_mode_name(st.weapon, st.wep_mode[st.weapon]);
    if wmode_lbl.len > 0 {
        var mb: u8[160] = [0; 160];
        var ml: i32     = 0;
        buf_str(mb, ml, weapon_name(st.weapon));
        buf_str(mb, ml, " [");
        buf_str(mb, ml, wmode_lbl);
        buf_str(mb, ml, "]");
        mb[ml] = 0;
        let mtw = fbw_text_w(mb[0..ml], 2);
        let mx0 = cx - mtw / 2;
        fbw_box(mx0 - 10, l.wep_y1 - 24, mx0 + mtw + 10, l.wep_y1 - 3, 0x0B1220D8, 0x38BDF8AA);
        set_color(0x38BDF8FF);
        fbw_text(mx0, l.wep_y1 - 21, mb[0..ml], 2);
    }

    // Bottom 10-weapon touch strip + right-side [MOD] mode cycle button
    let slot_w = wep_slot_w(w);
    var wi: i32 = 0;
    while wi < NUM_WEAPONS {
        let sx1 = 14 + wi * slot_w;
        let sx2 = sx1 + slot_w - 4;
        let active = (wi == st.weapon);
        let unlocked = (st.wep_unlocked[wi] != 0);
        let bg: u32 = if active { 0x2563EBFF } else if unlocked { 0x111827EE } else { 0x090D16D0 };
        let bd: u32 = if active { 0xFACC15FF } else if unlocked { 0x475569FF } else { 0x1E293BFF };
        fbw_box(sx1, l.wep_y1, sx2, l.wep_y2, bg, bd);
        set_color(if unlocked { 0xF8FAFCFF } else { 0x64748BFF });
        if slot_w < 80 {
            fbw_text(sx1 + 4, l.wep_y1 + 6, wep_short_tag(wi, st.quasar_drive), 2);
        } else {
            fbw_text(sx1 + 4, l.wep_y1 + 6, wep_tag(wi, st.quasar_drive), 2);
        }
        if unlocked {
            var ab: u8[160] = [0; 160];
            var al: i32     = 0;
            if st.max_ammo[wi] > 9000 {
                buf_str(ab, al, "INF");
            } else {
                buf_int(ab, al, st.ammo[wi]);
            }
            ab[al] = 0;
            set_color(if active { 0xFDE047FF } else { 0x94A3B8FF });
            fbw_text(sx1 + 4, l.wep_y1 + 26, ab[0..al], 2);
        }
        wi = wi + 1;
    }
    let mod_x1 = wep_mod_x1(w);
    let mod_x2 = mod_x1 + wep_mod_w(w);
    fbw_box(mod_x1, l.wep_y1, mod_x2, l.wep_y2, 0x0F766EEE, 0x22D3EEFF);
    draw_text_fit(mod_x1 + 4, l.wep_y1 + 14, mod_x2 - mod_x1 - 8, "MOD", 0xFFFFFFFF, true);
}

fn draw_pad_btn(x1: i32, y1: i32, x2: i32, y2: i32, label: const u8[:], fill: u32, border: u32) {
    fbw_box(x1, y1, x2, y2, fill, border);
    let tw = fbw_text_w(label, 2);
    let tx = (x1 + x2 - tw) / 2;
    let ty = (y1 + y2 - 16) / 2;
    set_color(0xFFFFFFFF);
    fbw_text(tx, ty, label, 2);
}

fn draw_mobile_controls() {
    let l = &g_mob.lay;

    // Left virtual flight stick base + thumb knob
    let sx1 = l.stick_cx - l.stick_r;
    let sy1 = l.stick_cy - l.stick_r;
    let sx2 = l.stick_cx + l.stick_r;
    let sy2 = l.stick_cy + l.stick_r;
    fbw_box(sx1, sy1, sx2, sy2, 0x0F172A70, 0x38BDF8B0);

    let kx = l.stick_cx + ((g_mob.stick_dx * (l.stick_r as f64) * 0.65) as! i32);
    let ky = l.stick_cy + ((g_mob.stick_dy * (l.stick_r as f64) * 0.65) as! i32);
    fbw_box(kx - 26, ky - 26, kx + 26, ky + 26, 0x38BDF8C0, 0xFFFFFFFF);

    // Left vertical & roll pads
    draw_pad_btn(l.rl_x1, l.rl_y1, l.rl_x2, l.rl_y2, "ROL-", if g_mob.hold_roll_l != 0 { 0x0284C7CC } else { 0x0F172A90 }, 0x64748BFF);
    draw_pad_btn(l.rr_x1, l.rr_y1, l.rr_x2, l.rr_y2, "ROL+", if g_mob.hold_roll_r != 0 { 0x0284C7CC } else { 0x0F172A90 }, 0x64748BFF);
    draw_pad_btn(l.up_x1, l.up_y1, l.up_x2, l.up_y2, "UP", if g_mob.hold_up != 0 { 0x16A34ACC } else { 0x0F172A90 }, 0x4ADE80FF);
    draw_pad_btn(l.dn_x1, l.dn_y1, l.dn_x2, l.dn_y2, "DN", if g_mob.hold_dn != 0 { 0x16A34ACC } else { 0x0F172A90 }, 0x4ADE80FF);
    draw_pad_btn(l.brk_x1, l.brk_y1, l.brk_x2, l.brk_y2, "BRK", 0x7C2D12B0, 0xFB923CFF);

    // Right action buttons
    draw_pad_btn(l.fire_x1, l.fire_y1, l.fire_x2, l.fire_y2, "FIRE", if g_mob.hold_fire != 0 { 0xDC2626E0 } else { 0x991B1BB8 }, 0xFCA5A5FF);
    draw_pad_btn(l.alt_x1, l.alt_y1, l.alt_x2, l.alt_y2, "ALT", 0x9A3412B8, 0xFDBA74FF);
    draw_pad_btn(l.use_x1, l.use_y1, l.use_x2, l.use_y2, "USE", 0x065F46B8, 0x4ADE80FF);
    draw_pad_btn(l.shk_x1, l.shk_y1, l.shk_x2, l.shk_y2, "SHRK", 0x1E40AFB8, 0x60A5FAFF);
    draw_pad_btn(l.grw_x1, l.grw_y1, l.grw_x2, l.grw_y2, "GROW", 0x831843B8, 0xF472B6FF);
    draw_pad_btn(l.tk_x1, l.tk_y1, l.tk_x2, l.tk_y2, "TK", 0x581C87B8, 0xC084FCFF);
}

// ---------------------------------------------------------------------------
// Touch-Interactive Modals (Buy / Sell / Black Market / Tome / Info / Pause / Victory)
// ---------------------------------------------------------------------------

fn draw_edit_outline(x1: i32, y1: i32, x2: i32, y2: i32, selected: bool) {
    let col: u32 = if selected { 0xFACC15FF } else { 0x38BDF8AA };
    set_color(col);
    draw_segment(x1, y1, x2, y1);
    draw_segment(x2, y1, x2, y2);
    draw_segment(x2, y2, x1, y2);
    draw_segment(x1, y2, x1, y1);
    if selected {
        draw_segment(x1 - 1, y1 - 1, x2 + 1, y1 - 1);
        draw_segment(x2 + 1, y1 - 1, x2 + 1, y2 + 1);
        draw_segment(x2 + 1, y2 + 1, x1 - 1, y2 + 1);
        draw_segment(x1 - 1, y2 + 1, x1 - 1, y1 - 1);
        set_color(0xFFFFFFFF);
        draw_rect(x1 - 4, y1 - 4, x1 + 4, y1 + 4);
        draw_rect(x2 - 4, y1 - 4, x2 + 4, y1 + 4);
        draw_rect(x1 - 4, y2 - 4, x1 + 4, y2 + 4);
        draw_rect(x2 - 4, y2 - 4, x2 + 4, y2 + 4);
    }
}

fn draw_ui_editor_overlay(w: i32, h: i32) {
    let st = core();
    let l = &g_mob.lay;

    // Weapon strip footprint guide so user avoids placing controls over weapon bar
    fbw_box(12, l.wep_y1, w - 12, l.wep_y2, 0x0A101C90, 0x47556980);
    set_color(0x94A3B8CC);
    fbw_text(22, l.wep_y1 + 14, "WEAPON BAR AREA", 2);

    // Draw all 12 controls at their edited sizes & positions
    draw_mobile_controls();

    // Draw selection & handle outlines over all 12 controls
    let sel = g_mob.edit_sel;
    draw_edit_outline(l.stick_cx - l.stick_r, l.stick_cy - l.stick_r,
                      l.stick_cx + l.stick_r, l.stick_cy + l.stick_r, sel == CTRL_STICK);
    draw_edit_outline(l.fire_x1, l.fire_y1, l.fire_x2, l.fire_y2, sel == CTRL_FIRE);
    draw_edit_outline(l.alt_x1, l.alt_y1, l.alt_x2, l.alt_y2, sel == CTRL_ALT);
    draw_edit_outline(l.use_x1, l.use_y1, l.use_x2, l.use_y2, sel == CTRL_USE);
    draw_edit_outline(l.shk_x1, l.shk_y1, l.shk_x2, l.shk_y2, sel == CTRL_SHRK);
    draw_edit_outline(l.grw_x1, l.grw_y1, l.grw_x2, l.grw_y2, sel == CTRL_GROW);
    draw_edit_outline(l.tk_x1, l.tk_y1, l.tk_x2, l.tk_y2, sel == CTRL_TK);
    draw_edit_outline(l.up_x1, l.up_y1, l.up_x2, l.up_y2, sel == CTRL_UP);
    draw_edit_outline(l.dn_x1, l.dn_y1, l.dn_x2, l.dn_y2, sel == CTRL_DN);
    draw_edit_outline(l.brk_x1, l.brk_y1, l.brk_x2, l.brk_y2, sel == CTRL_BRK);
    draw_edit_outline(l.rl_x1, l.rl_y1, l.rl_x2, l.rl_y2, sel == CTRL_RL);
    draw_edit_outline(l.rr_x1, l.rr_y1, l.rr_x2, l.rr_y2, sel == CTRL_RR);

    // Top Control Editor Toolbar (non-overlapping with default controls)
    fbw_box(0, 0, w, l.top_h, 0x0A101CF2, 0xFACC15CC);
    var tb: u8[160] = [0; 160];
    var tl: i32     = 0;
    if sel >= 0 && sel < NUM_CTRLS {
        buf_str(tb, tl, "EDIT: ");
        buf_str(tb, tl, ctrl_name(sel));
        buf_str(tb, tl, " ");
        buf_int(tb, tl, g_mob.ctrl_scale[sel]);
        buf_str(tb, tl, "%");
    } else {
        buf_str(tb, tl, "CONTROLS EDITOR");
    }
    tb[tl] = 0;
    set_color(0xFACC15FF);
    fbw_text(12, 8, tb[0..tl], 2);
    set_color(0xCBD5E1FF);
    fbw_text(12, 30, "Tap control, drag to move, -/+ resize", 2);

    // Right-side toolbar buttons: [-] [+] [ALL-] [ALL+] [DEF] [SAVE]
    let bw_sm = clamp_i(w / 18, 44, 62);
    let bw_md = clamp_i(w / 14, 56, 78);
    let bw_sv = clamp_i(w / 10, 80, 112);
    let bh = l.top_h - 12;
    let gap: i32 = 5;
    var bx = w - 8 - bw_sv;

    draw_pad_btn(bx, 6, bx + bw_sv, 6 + bh, "SAVE", 0x14532DFF, 0x4ADE80FF);
    bx = bx - bw_md - gap;
    draw_pad_btn(bx, 6, bx + bw_md, 6 + bh, "DEF", 0x7C2D12FF, 0xFB923CFF);
    bx = bx - bw_md - gap;
    draw_pad_btn(bx, 6, bx + bw_md, 6 + bh, "ALL+", 0x1E3A8AFF, 0x38BDF8FF);
    bx = bx - bw_md - gap;
    draw_pad_btn(bx, 6, bx + bw_md, 6 + bh, "ALL-", 0x1E3A8AFF, 0x38BDF8FF);
    bx = bx - bw_sm - gap;
    draw_pad_btn(bx, 6, bx + bw_sm, 6 + bh, "+", 0x0284C7FF, 0xFFFFFFFF);
    bx = bx - bw_sm - gap;
    draw_pad_btn(bx, 6, bx + bw_sm, 6 + bh, "-", 0x0284C7FF, 0xFFFFFFFF);

    if st.msg_ms > 0 && st.msg_len > 0 {
        let tw = fbw_text_w(st.msg_buf[0..st.msg_len], 2);
        let mx = (w - tw) / 2;
        let by = l.top_h + 8;
        fbw_box(mx - 12, by, mx + tw + 12, by + 28, 0x0F172AE0, 0x4ADE80AA);
        set_color(0x4ADE80FF);
        fbw_text(mx, by + 6, st.msg_buf[0..st.msg_len], 2);
    }
}

fn draw_modal_btn(x1: i32, y1: i32, x2: i32, y2: i32, label: const u8[:], fill: u32, text_col: u32) {
    fbw_box(x1, y1, x2, y2, fill, 0x475569FF);
    draw_text_fit(x1 + 10, y1 + ((y2 - y1) - 16) / 2, x2 - x1 - 20, label, text_col, false);
}

fn draw_modal_row_h(mx: i32, y: i32, mw: i32, rh: i32, label: const u8[:], fill: u32, text_col: u32) {
    fbw_box(mx + 18, y, mx + mw - 18, y + rh, fill, 0x475569FF);
    draw_text_fit(mx + 30, y + (rh - 16) / 2, mw - 60, label, text_col, false);
}

fn draw_modal_row(mx: i32, y: i32, mw: i32, label: const u8[:], fill: u32, text_col: u32) {
    draw_modal_row_h(mx, y, mw, 46, label, fill, text_col);
}

// Modal-local toast: status/error messages set while a modal is open (insufficient
// dust, reset-save confirm step, relic reroll failure) would otherwise be hidden
// because the HUD banner is suppressed on non-PLAY screens.
fn draw_modal_toast(w: i32, h: i32) {
    let st = core();
    if st.msg_ms <= 0 || st.msg_len <= 0 { return; }
    var max_text_w = if w > 48 { w - 44 } else { w - 4 };
    if max_text_w < 20 { max_text_w = 20; }
    var sc: i32 = 2;
    while sc > 1 && fbw_text_w(st.msg_buf[0..st.msg_len], sc) > max_text_w {
        sc = sc - 1;
    }
    var tw = fbw_text_w(st.msg_buf[0..st.msg_len], sc);
    var show_len = st.msg_len;
    while show_len > 1 && tw > max_text_w {
        show_len = show_len - 1;
        tw = fbw_text_w(st.msg_buf[0..show_len], sc);
    }
    let bw = tw + 24;
    let bh: i32 = if sc >= 2 { 28 } else { 20 };
    let bx1 = (w - bw) / 2;
    let by1 = h - bh - 4;
    fbw_box(bx1, by1, bx1 + bw, by1 + bh, 0x0F172AFF, 0xFACC15AA);
    let ty = by1 + (bh - (if sc >= 2 { 16 } else { 8 })) / 2;
    set_color(0xFACC15FF);
    fbw_text(bx1 + 12, ty, st.msg_buf[0..show_len], sc);
}

fn map_ring_color(k: i32) -> u32 {
    if k == ENT_RING_RED { return 0xF87171FF; }
    if k == ENT_RING_BLUE { return 0x38BDF8FF; }
    if k == ENT_RING_PINK { return 0xE879F9FF; }
    if k == ENT_RING_DANGER { return 0xFB923CFF; }
    return 0x4ADE80FF;
}

fn map_block_color(b: u8) -> u32 {
    if is_block_shrinkable(b) != 0 { return 0x38BDF8FF; }
    if b == BLK_LOCKED_DOOR || b == BLK_TOME || b == BLK_SPAWNER { return 0xF87171FF; }
    if b == BLK_MYSTERY_Q || b == BLK_BLACK_MARKET || b == BLK_UPGRADE_STATION { return 0xFDE047FF; }
    return 0x64748BFF;
}

fn map_draw_dot(mx: i32, my: i32, cell: i32, bx: i32, by: i32, bz: i32,
                py_i: i32, color: u32) {
    let sz: i32 = if cell >= 8 { 4 } else if cell >= 6 { 3 } else { 2 };
    if by == py_i {
        let dx: i32 = mx + bx * cell + (cell - sz) / 2;
        let dz: i32 = my + bz * cell + (cell - sz) / 2;
        set_color(color);
        draw_rect(dx, dz, dx + sz, dz + sz);
    } else {
        let tx1 = mx + bx * cell + 1;
        var tx2 = mx + (bx + 1) * cell - 1;
        if tx2 <= tx1 { tx2 = tx1 + 1; }
        if by > py_i {
            set_color(color);
            draw_rect(tx1, my, tx2, my + 2);
        } else {
            set_color(color);
            draw_rect(tx1, my + 16 * cell - 2, tx2, my + 16 * cell);
        }
    }
}

fn map_draw_local(x1: i32, y1: i32, avail_w: i32, avail_h: i32, in_run: i32) -> i32 {
    var cell: i32 = avail_h / 16;
    let wc: i32 = avail_w / 16;
    if cell > wc { cell = wc; }
    if cell > 12 { cell = 12; }
    if cell < 4 { cell = 4; }
    let ms: i32 = cell * 16;
    let mx: i32 = x1 + (avail_w - ms) / 2;
    let my = y1;
    fbw_box(mx - 3, my - 3, mx + ms + 3, my + ms + 3, 0x080C18FF, 0x38BDF8AA);
    let py_i = map_slice_y();
    var z: i32 = 0;
    while z < 16 {
        var x: i32 = 0;
        while x < 16 {
            let b = map_local_block(x, z);
            if b != BLK_AIR {
                set_color(map_block_color(b));
                draw_rect(mx + x * cell, my + z * cell, mx + (x + 1) * cell - 1, my + (z + 1) * cell - 1);
            }
            x = x + 1;
        }
        z = z + 1;
    }
    // Entities: rings and keys.
    var ei: i32 = 0;
    while ei < MAX_ENTITIES {
        if st.entities[ei].active != 0 {
            let k = st.entities[ei].kind;
            if run_ring_kind_ok(k) != 0 || k == ENT_KEY {
                let ex = clamp_i(ffloor(st.entities[ei].x), 0, 15);
                let ey = clamp_i(ffloor(st.entities[ei].y), 0, 15);
                let ez = clamp_i(ffloor(st.entities[ei].z), 0, 15);
                let col: u32 = if k == ENT_KEY { 0x22D3EEFF } else { map_ring_color(k) };
                map_draw_dot(mx, my, cell, ex, ey, ez, py_i, col);
            }
        }
        ei = ei + 1;
    }
    if in_run != 0 && st.run_objective_done == 0 {
        let n = clamp_i(st.run_obj_count, 0, 6);
        var j: i32 = 0;
        while j < n {
            let bx = clamp_i(st.run_obj_pos[j * 3], 0, 15);
            let by = clamp_i(st.run_obj_pos[j * 3 + 1], 0, 15);
            let bz = clamp_i(st.run_obj_pos[j * 3 + 2], 0, 15);
            let col: u32 = if st.run_objective == OBJ_SHRINE { 0xF472B6FF }
                           else if st.run_objective == OBJ_HIVE { 0xEF4444FF }
                           else if st.run_objective == OBJ_CAMP { 0x4ADE80FF } else { 0xFACC15FF };
            map_draw_dot(mx, my, cell, bx, by, bz, py_i, col);
            j = j + 1;
        }
        if st.run_objective == OBJ_VAULT && st.keys == 0 {
            var kx: i32 = 0; var ky: i32 = 0; var kz: i32 = 0;
            var tc: i32 = 0;
            if run_find_target_cell(kx, ky, kz, tc) != 0 && tc == ENT_KEY {
                map_draw_dot(mx, my, cell, kx, ky, kz, py_i, 0x22D3EEFF);
            }
        }
    }
    // Markers (same depth, and long markers remain visible across growth).
    var mi: i32 = 0;
    while mi < MAX_MARKERS {
        if st.markers[mi].used != 0 &&
           (st.markers[mi].depth == st.depth || st.markers[mi].is_long != 0) {
            let bx = clamp_i(ffloor(st.markers[mi].px), 0, 15);
            let by = clamp_i(ffloor(st.markers[mi].py), 0, 15);
            let bz = clamp_i(ffloor(st.markers[mi].pz), 0, 15);
            let col: u32 = if st.markers[mi].is_long != 0 { 0xF0ABFCFF } else { 0x86EFACFF };
            map_draw_dot(mx, my, cell, bx, by, bz, py_i, col);
        }
        mi = mi + 1;
    }
    // Player highlight border.
    let px = clamp_i(ffloor(st.px), 0, 15);
    let pz = clamp_i(ffloor(st.pz), 0, 15);
    let hx1 = mx + px * cell;
    let hz1 = my + pz * cell;
    set_color(0xFACC15FF);
    draw_rect(hx1, hz1, hx1 + cell, hz1 + 2);
    draw_rect(hx1, hz1 + cell - 2, hx1 + cell, hz1 + cell);
    draw_rect(hx1, hz1, hx1 + 2, hz1 + cell);
    draw_rect(hx1 + cell - 2, hz1, hx1 + cell, hz1 + cell);
    return my + ms + 6;
}

fn map_legend_text_w(w: i32) -> i32 {
    return if w > 54 { w - 50 } else { 4 };
}

fn map_legend_row_h(w: i32, s: const u8[:]) -> i32 {
    var lines = wrap_line_count(map_legend_text_w(w), s, 1);
    if lines > 2 { lines = 2; }
    return lines * 10 + 1;
}

fn map_legend_height(w: i32) -> i32 {
    var h: i32 = 1;
    h = h + map_legend_row_h(w, "Rings: G shrink / R grow / B side / P dive");
    h = h + map_legend_row_h(w, "Key cyan / Door gold / Altar pink / POI yellow");
    h = h + map_legend_row_h(w, "Marker S/L / Shrinkable / Wall / Ticks off-Y");
    return h;
}

fn map_legend_draw_text(x1: i32, y: i32, w: i32, s: const u8[:]) -> i32 {
    let tw = map_legend_text_w(w);
    var lines = wrap_line_count(tw, s, 1);
    if lines > 2 { lines = 2; }
    draw_text_wrap(x1 + 50, y, tw, 10, s, 0xCBD5E1FF, lines, 1);
    return y + lines * 10 + 1;
}

fn map_draw_legend(x1: i32, y1: i32, w: i32) -> i32 {
    var y = y1;
    fbw_box(x1, y, x1 + 8, y + 8, 0x4ADE80FF, 0x4ADE80FF);
    fbw_box(x1 + 12, y, x1 + 20, y + 8, 0xF87171FF, 0xF87171FF);
    fbw_box(x1 + 24, y, x1 + 32, y + 8, 0x38BDF8FF, 0x38BDF8FF);
    fbw_box(x1 + 36, y, x1 + 44, y + 8, 0xE879F9FF, 0xE879F9FF);
    y = map_legend_draw_text(x1, y, w, "Rings: G shrink / R grow / B side / P dive");
    fbw_box(x1, y, x1 + 8, y + 8, 0x22D3EEFF, 0x22D3EEFF);
    fbw_box(x1 + 12, y, x1 + 20, y + 8, 0xFACC15FF, 0xFACC15FF);
    fbw_box(x1 + 24, y, x1 + 32, y + 8, 0xF472B6FF, 0xF472B6FF);
    fbw_box(x1 + 36, y, x1 + 44, y + 8, 0xFDE047FF, 0xFDE047FF);
    y = map_legend_draw_text(x1, y, w, "Key cyan / Door gold / Altar pink / POI yellow");
    fbw_box(x1, y, x1 + 8, y + 8, 0x86EFACFF, 0x86EFACFF);
    fbw_box(x1 + 12, y, x1 + 20, y + 8, 0xF0ABFCFF, 0xF0ABFCFF);
    fbw_box(x1 + 24, y, x1 + 32, y + 8, 0x38BDF8FF, 0x38BDF8FF);
    fbw_box(x1 + 36, y, x1 + 44, y + 8, 0x64748BFF, 0x64748BFF);
    y = map_legend_draw_text(x1, y, w, "Marker S/L / Shrinkable / Wall / Ticks off-Y");
    return y + 2;
}

fn map_draw_header_lines(x1: i32, y1: i32, w: i32, in_run: i32) -> i32 {
    let f = get_frame(st.depth);
    var b: u8[160] = [0; 160];
    var n: i32     = 0;
    if in_run != 0 {
        buf_str(b, n, "F"); buf_int(b, n, clamp_i(st.run_floor, 1, RUN_FLOOR_COUNT));
        buf_str(b, n, "/12 "); buf_str(b, n, run_objective_name(st.run_objective));
        buf_str(b, n, "  "); buf_int(b, n, st.keys); buf_str(b, n, "K  ");
        if st.run_objective_done != 0 { buf_str(b, n, "DONE"); } else { buf_str(b, n, "SEALED"); }
    } else {
        buf_str(b, n, "Scale L"); buf_int(b, n, st.depth);
        buf_str(b, n, "  "); buf_str(b, n, biome_name(cur_biome()));
    }
    b[n] = 0;
    draw_text_fit_sc(x1, y1, w, b[0..n], 0xF8FAFCFF, false, 1);
    n = 0;
    buf_str(b, n, "Frame "); buf_int(b, n, f.bx); buf_str(b, n, ",");
    buf_int(b, n, f.by); buf_str(b, n, ","); buf_int(b, n, f.bz);
    buf_str(b, n, "  Scale "); buf_int(b, n, st.depth);
    buf_str(b, n, "  Y"); buf_int(b, n, map_slice_y());
    b[n] = 0;
    draw_text_fit_sc(x1, y1 + 12, w, b[0..n], 0x94A3B8FF, false, 1);
    return y1 + 26;
}

fn map_draw_directive(x1: i32, y1: i32, w: i32, max_lines: i32) -> i32 {
    if st.run_active == 0 { return y1; }
    var b: u8[160] = [0; 160];
    var n: i32     = 0;
    buf_str(b, n, "Objective: ");
    buf_str(b, n, run_objective_directive());
    if st.run_objective_done == 0 {
        var tx: i32 = 0; var ty: i32 = 0; var tz: i32 = 0; var tk: i32 = 0;
        if run_find_target_cell(tx, ty, tz, tk) != 0 {
            buf_str(b, n, " [");
            buf_str(b, n, run_target_label());
            let dx = ((tx as f64) + 0.5) - st.px;
            let dy = ((ty as f64) + 0.5) - st.py;
            let dz = ((tz as f64) + 0.5) - st.pz;
            let dist = (fsqrt(dx * dx + dy * dy + dz * dz) as! i32);
            buf_str(b, n, " "); buf_int(b, n, dist); buf_str(b, n, "m @");
            buf_int(b, n, tx); buf_str(b, n, ","); buf_int(b, n, ty);
            buf_str(b, n, ","); buf_int(b, n, tz); buf_str(b, n, "]");
        }
    }
    b[n] = 0;
    let lines = draw_text_wrap(x1, y1, w, 10, b[0..n], 0xFDE047FF, max_lines, 1);
    return y1 + lines * 10 + 2;
}

fn map_draw_chain(x1: i32, y1: i32, x2: i32, y2: i32) -> i32 {
    let w = x2 - x1;
    let cnt = map_breadcrumb_count();
    var b: u8[160] = [0; 160];
    var n: i32     = 0;
    buf_str(b, n, "SCALE CHAIN ("); buf_int(b, n, cnt); buf_str(b, n, ")");
    b[n] = 0;
    draw_text_fit_sc(x1, y1, w, b[0..n], 0xFACC15FF, false, 1);
    var y = y1 + 12;
    let rows_cap = clamp_i((y2 - y) / 11, 1, 12);
    var start: i32 = 0;
    if cnt > rows_cap {
        let skipped = cnt - (rows_cap - 1);
        n = 0;
        buf_str(b, n, ".. "); buf_int(b, n, skipped); buf_str(b, n, " earlier frames");
        b[n] = 0;
        draw_text_fit_sc(x1, y, w, b[0..n], 0x64748BFF, false, 1);
        y = y + 11;
        start = skipped;
    }
    var i = start;
    while i < cnt && y + 11 <= y2 + 1 {
        let d = map_breadcrumb_depth(i);
        let f = map_breadcrumb_frame(i);
        n = 0;
        if i == cnt - 1 { buf_str(b, n, "> "); } else { buf_str(b, n, "  "); }
        buf_str(b, n, "L"); buf_int(b, n, d); buf_str(b, n, " ");
        buf_str(b, n, biome_name(f.biome));
        buf_str(b, n, " @"); buf_int(b, n, f.bx); buf_str(b, n, ",");
        buf_int(b, n, f.by); buf_str(b, n, ","); buf_int(b, n, f.bz);
        b[n] = 0;
        let col: u32 = if i == cnt - 1 { 0xFACC15FF }
                       else if d == 0 { 0x38BDF8FF } else { 0xCBD5E1FF };
        draw_text_fit_sc(x1, y, w, b[0..n], col, false, 1);
        y = y + 11;
        i = i + 1;
    }
    return y;
}

fn map_draw_nested(x1: i32, y1: i32, w: i32) -> i32 {
    let cnt = map_nested_block_count();
    var b: u8[160] = [0; 160];
    var n: i32     = 0;
    buf_str(b, n, "Nested subdivisible blocks: "); buf_int(b, n, cnt);
    if cnt > 0 {
        var nx: i32 = 0; var ny: i32 = 0; var nz: i32 = 0;
        if map_nested_nearest(nx, ny, nz) != 0 {
            buf_str(b, n, "  nearest @"); buf_int(b, n, nx); buf_str(b, n, ",");
            buf_int(b, n, ny); buf_str(b, n, ","); buf_int(b, n, nz);
        }
    }
    b[n] = 0;
    draw_text_fit_sc(x1, y1, w, b[0..n], 0x93C5FDFF, false, 1);
    return y1 + 13;
}

fn map_draw_markers(x1: i32, y1: i32, x2: i32, y2: i32) {
    let w = x2 - x1;
    var used_cnt: i32 = 0;
    var mi:       i32 = 0;
    while mi < MAX_MARKERS {
        if st.markers[mi].used != 0 { used_cnt = used_cnt + 1; }
        mi = mi + 1;
    }
    var b: u8[160] = [0; 160];
    var n: i32     = 0;
    buf_str(b, n, "MARKERS ("); buf_int(b, n, used_cnt); buf_str(b, n, "/16)");
    b[n] = 0;
    draw_text_fit_sc(x1, y1, w, b[0..n], 0xF0ABFCFF, false, 1);
    let avail = y2 - (y1 + 13);
    if avail < 9 { return; }
    var rh = avail / MAX_MARKERS;
    if rh > 16 { rh = 16; }
    if rh < 9 { rh = 9; }
    let y0 = y1 + 13;
    let rows = clamp_i(avail / rh, 0, MAX_MARKERS);
    var m: i32 = 0;
    while m < rows {
        let y = y0 + m * rh;
        n = 0;
        if st.markers[m].used != 0 {
            buf_str(b, n, if st.markers[m].is_long != 0 { "LONG #" } else { "SHORT #" });
            buf_int(b, n, m);
            buf_str(b, n, " D"); buf_int(b, n, st.markers[m].depth);
            buf_str(b, n, " "); buf_str(b, n, biome_name(st.markers[m].biome));
            if st.markers[m].is_long != 0 {
                buf_str(b, n, " TTL LONG");
            } else {
                let rem_s = clamp_i(((SHORT_MARKER_TTL_MS - (st.play_ms - st.markers[m].created_ms)) / 1000) as! i32, 0, 10800);
                buf_str(b, n, " TTL "); buf_int(b, n, rem_s / 60); buf_str(b, n, "m");
            }
            buf_str(b, n, " @"); buf_int(b, n, clamp_i(ffloor(st.markers[m].px), 0, 15));
            buf_str(b, n, ","); buf_int(b, n, clamp_i(ffloor(st.markers[m].py), 0, 15));
            buf_str(b, n, ","); buf_int(b, n, clamp_i(ffloor(st.markers[m].pz), 0, 15));
        } else {
            buf_str(b, n, "Slot #"); buf_int(b, n, m);
            if m == 0 { buf_str(b, n, " Short - empty (drop via HUD MRK)"); }
            else { buf_str(b, n, " Long - empty"); }
        }
        b[n] = 0;
        let col: u32 = if st.markers[m].used == 0 { 0x64748BFF }
                       else if st.markers[m].is_long != 0 { 0xF0ABFCFF }
                       else if st.markers[m].depth == st.depth { 0x86EFACFF } else { 0x94A3B8FF };
        draw_text_fit_sc(x1 + 2, y + 1, w - 4, b[0..n], col, false, 1);
        m = m + 1;
    }
}

fn map_draw_floor_ladder(x1: i32, y1: i32, x2: i32, y2: i32) -> i32 {
    let w = x2 - x1;
    let pathfinder = run_meta_unlocked(META_UNLOCK_PATHFINDER);
    let cur = if st.run_active != 0 { st.run_floor } else { 0 };
    let until = cur + 1;
    let avail = y2 - y1;
    let rh = clamp_i(avail / RUN_FLOOR_COUNT, 11, 28);
    var f: i32 = 1;
    var y = y1;
    while f <= RUN_FLOOR_COUNT && y + rh <= y2 + 1 {
        let strat = (f - 1) / 4;
        let visible = (f <= until) || pathfinder != 0;
        let is_cur = (st.run_active != 0 && f == cur);
        let fill: u32 = if is_cur { 0x3B2F0BFF }
                         else if visible { if strat == 0 { 0x0F172AFF } else if strat == 1 { 0x111C2BFF } else { 0x1A1033FF } }
                         else { 0x0A0F1AFF };
        let bd: u32 = if is_cur { 0xFACC15FF } else if visible { 0x475569FF } else { 0x1E293BFF };
        fbw_box(x1, y, x2, y + rh - 1, fill, bd);
        var lb: u8[160] = [0; 160];
        var ll: i32     = 0;
        if is_cur { buf_str(lb, ll, "> "); } else { buf_str(lb, ll, "  "); }
        buf_str(lb, ll, "F"); buf_int(lb, ll, f); buf_str(lb, ll, " ");
        if visible {
            buf_str(lb, ll, biome_name(st.run_plan[f - 1].biome));
            buf_str(lb, ll, " - ");
            buf_str(lb, ll, run_objective_name(st.run_plan[f - 1].objective));
        } else {
            buf_str(lb, ll, "???");
        }
        lb[ll] = 0;
        let tcol: u32 = if is_cur { 0xFACC15FF } else if !visible { 0x475569FF }
                         else if strat == 0 { 0x38BDF8FF } else if strat == 1 { 0x4ADE80FF } else { 0xE879F9FF };
        draw_text_fit_sc(x1 + 6, y + (rh - 9) / 2, w - 12, lb[0..ll], tcol, false, 1);
        y = y + rh;
        f = f + 1;
    }
    return y;
}

fn map_draw_left_panel(x1: i32, y1: i32, x2: i32, y2: i32, in_run: i32) {
    let w = x2 - x1;
    let mut_y = map_draw_header_lines(x1, y1, w, in_run);
    var y = mut_y;
    if in_run != 0 {
        y = map_draw_directive(x1, y, w, 2);
    }
    let legend_h = map_legend_height(w);
    var avail: i32 = y2 - y - legend_h - 2;
    if avail < 64 { avail = 64; }
    y = map_draw_local(x1, y, w, avail, in_run);
    y = map_draw_legend(x1, y, w);
}

fn map_draw_free_left(x1: i32, y1: i32, x2: i32, y2: i32) {
    let w = x2 - x1;
    var y = map_draw_header_lines(x1, y1, w, 0);
    let legend_h = map_legend_height(w);
    var avail: i32 = y2 - y - legend_h - 2;
    if avail < 64 { avail = 64; }
    y = map_draw_local(x1, y, w, avail, 0);
    map_draw_legend(x1, y, w);
}

fn map_draw_desc_left(x1: i32, y1: i32, x2: i32, y2: i32) {
    map_draw_left_panel(x1, y1, x2, y2, 1);
}

fn map_draw_free_right(x1: i32, y1: i32, x2: i32, y2: i32) {
    var y = map_draw_chain(x1, y1, x2, y2);
    y = map_draw_nested(x1, y + 2, x2 - x1);
    map_draw_markers(x1, y + 2, x2, y2);
}

fn map_draw_desc_right(x1: i32, y1: i32, x2: i32, y2: i32) {
    let y_after = map_draw_floor_ladder(x1, y1, x2, y2);
    if y2 - y_after >= 40 {
        map_draw_markers(x1, y_after + 4, x2, y2);
    }
}

fn draw_mobile_modal(w: i32, h: i32) {
    let st = core();
    let mr = modal_rect(w, h);
    let mx = mr.mx;
    let my = mr.my;
    let mw = mr.mw;
    let mh = mr.mh;
    let inner_w = mw - 44;
    let foot_y = modal_footer_top(my, mh);
    let foot_b = modal_footer_bottom(my, mh);

    // Opaque modal panel (hides world/HUD bleed behind text).
    fbw_box(mx, my, mx + mw, my + mh, 0x0B1220FF, 0x38BDF8FF);

    if st.screen == SCREEN_TITLE {
        draw_title_fit(mx + 30, my + 16, inner_w, "FRACTAL BLOCK WORLD", 0xFACC15FF, true);
        draw_text_fit(mx + 40, my + 54, inner_w, "FRACTAL DESCENT ROGUELITE", 0x38BDF8FF, true);
        let bw = inner_w - 36;
        let bx1 = mx + 40;
        let total: i32 = 4 * 30 + 3 * 6;
        let by0:   i32 = my + mh - 22 - total;
        let b1:    i32 = by0 + 36;
        let b2:    i32 = by0 + 72;
        let b3:    i32 = by0 + 108;
        draw_modal_btn_fit(bx1, by0, bx1 + bw, by0 + 30, "START DESCENT", 0x7C3AEDFF, 0xFFFFFFFF);
        draw_modal_btn_fit(bx1, b1, bx1 + bw, b1 + 30, "FREE PLAY", 0x065F46FF, 0xFFFFFFFF);
        draw_modal_btn_fit(bx1, b2, bx1 + bw, b2 + 30, "META", 0x4C1D95FF, 0xF5D0FEFF);
        draw_modal_btn_fit(bx1, b3, bx1 + bw, b3 + 30, "EXIT TO CALC", 0x7F1D1DFF, 0xFFFFFFFF);
    } else if st.screen == SCREEN_BUY {
        draw_title_fit(mx + 22, my + 10, inner_w, "BUY STATION - TAP TO BUY", 0x4ADE80FF, false);
        let rh = modal_list_rh(mh, 11);
        let labels: const u8[:][11] = [
            "[1] 20 Cannon ammo (100g)",
            "[2] 100 Laser ammo (100g)",
            "[3] 50 Rocket ammo (100g)",
            "[4] 1000 Homing ammo (100g)",
            "[5] 100 Minigun ammo (100g)",
            "[6] 20 Railgun ammo (100g)",
            "[7] 1 EMP charge (100g)",
            "[8] 200% Health (100g)",
            "[9] 100% Armor (100g)",
            "[10] 150% Armor (150g)",
            "[11] 200% Armor (200g)",
        ];
        let cols: u32[11] = [
            0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFFF,
            0xFFFFFFFF, 0x4ADE80FF, 0x38BDF8FF, 0x38BDF8FF, 0x38BDF8FF,
        ];
        var r: i32 = 0;
        while r < 11 {
            draw_modal_row_h(mx, modal_list_y(my, mh, 11, r), mw, rh, labels[r], 0x1E293BFF, cols[r]);
            r = r + 1;
        }
        draw_modal_btn_fit(mx + 18, foot_y, mx + mw - 18, foot_b, "CLOSE STATION", 0x334155FF, 0x38BDF8FF);
    } else if st.screen == SCREEN_UPGRADE {
        draw_title_fit(mx + 22, my + 10, inner_w, "UPGRADE STATION", 0xFF8C28FF, false);
        let rh = modal_list_rh(mh, 10);
        let u_weps: i32[8] = [WEP_PLASMA, WEP_CANNON, WEP_LASER, WEP_ROCKET, WEP_RAILGUN, WEP_EMP, WEP_NUKE, WEP_DARKHOLE];
        let u_cols: u32[8] = [0x38BDF8FF, 0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFFF, 0xFACC15FF, 0xFFFFFFFF, 0xFACC15FF, 0xE879F9FF];
        let u_lbls: const u8[:][8] = [
            "[1] Plasma Dmg+Regen (100g) Lv",
            "[2] Cannon Dmg+Vel (100g) Lv",
            "[3] Laser Dmg+Shld (100g) Lv",
            "[4] Rocket Dmg+Cap (100g) Lv",
            "[5] Railgun Dmg+RoF (200g) Lv",
            "[6] EMP Dmg+Rad (100g) Lv",
            "[7] Nuke Dmg+Cap (200g) Lv",
            "[8] DarkHole Dmg+Cap (300g) Lv",
        ];
        var ur: i32 = 0;
        while ur < 8 {
            var ub: u8[160] = [0; 160];
            var un: i32     = 0;
            buf_str(ub, un, u_lbls[ur]);
            buf_int(ub, un, st.wep_dmg_lvl[u_weps[ur]]);
            ub[un] = 0;
            draw_modal_row_h(mx, modal_list_y(my, mh, 10, ur), mw, rh, ub[0..un], 0x1E293BFF, u_cols[ur]);
            ur = ur + 1;
        }
        draw_modal_row_h(mx, modal_list_y(my, mh, 10, 8), mw, rh, "[9] Health capacity (200g)", 0x1E293BFF, 0x4ADE80FF);
        draw_modal_row_h(mx, modal_list_y(my, mh, 10, 9), mw, rh, "[10] Health regen (100g)", 0x1E293BFF, 0x4ADE80FF);
        draw_modal_btn_fit(mx + 18, foot_y, mx + mw - 18, foot_b, "CLOSE STATION", 0x334155FF, 0xFF8C28FF);
    } else if st.screen == SCREEN_ARCADE {
        draw_title_fit(mx + 22, my + 10, inner_w, "NEON ARCADE - TAP TARGETS!", 0xF472B6FF, false);
        var ab: u8[160] = [0; 160];
        var an: i32     = 0;
        buf_str(ab, an, "SCORE: "); buf_int(ab, an, st.arcade_score);
        buf_str(ab, an, "  BEST: "); buf_int(ab, an, st.arcade_best);
        buf_str(ab, an, "  TIME: "); buf_int(ab, an, (st.arcade_timer_ms + 999) / 1000);
        buf_str(ab, an, "s");
        ab[an] = 0;
        draw_text_fit(mx + 22, my + 40, inner_w, ab[0..an], 0x38BDF8FF, false);
        let gw = (mw - 60) / 4;
        let gh = arcade_grid_h(mr);
        var cell: i32 = 0;
        while cell < 12 {
            let col_c = cell % 4;
            let row_c = cell / 4;
            let cx1 = mx + 18 + col_c * (gw + 8);
            let cy1 = my + 62 + row_c * (gh + 6);
            let hit = (st.arcade_active != 0 && cell == st.arcade_target);
            fbw_box(cx1, cy1, cx1 + gw, cy1 + gh,
                if hit { 0xEC4899FF } else { 0x1E293BFF },
                if hit { 0xFDE047FF } else { 0x475569FF });
            draw_text_fit(cx1 + 4, cy1 + (gh - 16) / 2, gw - 8, if hit { "HIT!" } else { "[]" }, if hit { 0xFFFFFFFF } else { 0x64748BFF }, true);
            cell = cell + 1;
        }
        let play_y = foot_y - 36;
        draw_modal_btn_fit(mx + 18, play_y, mx + mw - 18, play_y + 30,
            if st.arcade_active != 0 { "RESTART ROUND" } else { "PLAY AGAIN (20s)" },
            0x065F46FF, 0x4ADE80FF);
        draw_modal_btn_fit(mx + 18, foot_y, mx + mw - 18, foot_b, "EXIT CABINET", 0x334155FF, 0x38BDF8FF);
    } else if st.screen == SCREEN_SELL {
        draw_title_fit(mx + 22, my + 10, inner_w, "SELL STATION - CONVERT TO GOLD", 0xFACC15FF, false);
        let rh = modal_list_rh(mh, 6);
        let labels: const u8[:][6] = [
            "[1] Sell 100 Laser ammo -> +40 Gold",
            "[2] Sell 50 Cannon ammo -> +40 Gold",
            "[3] Sell 50 Rocket ammo -> +40 Gold",
            "[4] Sell 200 Minigun ammo -> +40 Gold",
            "[5] Sell 20 Railgun slugs -> +60 Gold",
            "[6] Sell 1 Nuke -> +80 Gold",
        ];
        var r: i32 = 0;
        while r < 6 {
            draw_modal_row_h(mx, modal_list_y(my, mh, 6, r), mw, rh, labels[r], 0x1E293BFF, if r == 5 { 0xFACC15FF } else { 0xFFFFFFFF });
            r = r + 1;
        }
        draw_modal_btn_fit(mx + 18, foot_y, mx + mw - 18, foot_b, "CLOSE STATION", 0x334155FF, 0x38BDF8FF);
    } else if st.screen == SCREEN_BLACK_MARKET {
        draw_title_fit(mx + 22, my + 10, inner_w, "BLACK MARKET - RARE MUNITIONS", 0xE879F9FF, false);
        let rh = modal_list_rh(mh, 3);
        draw_modal_row_h(mx, modal_list_y(my, mh, 3, 0), mw, rh, "[1] 50 Railgun ammo (100g)", 0x1E293BFF, 0xFFFFFFFF);
        draw_modal_row_h(mx, modal_list_y(my, mh, 3, 1), mw, rh, "[2] 2 EMP charges (100g)", 0x1E293BFF, 0xFFFFFFFF);
        draw_modal_row_h(mx, modal_list_y(my, mh, 3, 2), mw, rh, "[3] 2 Nukes (100g)", 0x1E293BFF, 0xFACC15FF);
        draw_modal_btn_fit(mx + 18, foot_y, mx + mw - 18, foot_b, "CLOSE BLACK MARKET", 0x334155FF, 0x38BDF8FF);
    } else if st.screen == SCREEN_TOME {
        draw_title_fit(mx + 22, my + 12, inner_w, tome_title(st.tome_id), 0x38BDF8FF, false);
        draw_text_fit(mx + 22, my + 58, inner_w, tome_body_line(st.tome_id, 0), 0xF8FAFCFF, false);
        draw_text_fit(mx + 22, my + 90, inner_w, tome_body_line(st.tome_id, 1), 0xF8FAFCFF, false);
        draw_text_fit(mx + 22, my + 122, inner_w, tome_body_line(st.tome_id, 2), 0xF8FAFCFF, false);
        draw_text_fit(mx + 22, my + 154, inner_w, tome_body_line(st.tome_id, 3), 0xFACC15FF, false);
        draw_modal_btn_fit(mx + 18, foot_y, mx + mw - 18, foot_b, "RESUME EXPLORATION", 0x1E3A8AFF, 0xFFFFFFFF);
    } else if st.screen == SCREEN_VICTORY {
        draw_title_fit(mx + 22, my + 12, inner_w, "VICTORY! FRIEND 'K' RESCUED!", 0xFACC15FF, false);
        draw_text_fit(mx + 22, my + 58, inner_w, "The Singularity defeated! (+500 Gold & Quasar Drive)", 0xFFFFFFFF, false);
        let vh = victory_btn_h(mh);
        let y0 = victory_row_y(my, mh, 0);
        let y1 = victory_row_y(my, mh, 1);
        let y2 = victory_row_y(my, mh, 2);
        draw_modal_btn_fit(mx + 18, y0, mx + mw - 18, y0 + vh, "KEEP EXPLORING XAR", 0x065F46FF, 0xFFFFFFFF);
        draw_modal_btn_fit(mx + 18, y1, mx + mw - 18, y1 + vh, "START NEW RUN", 0x1E3A8AFF, 0xFFFFFFFF);
        draw_modal_btn_fit(mx + 18, y2, mx + mw - 18, y2 + vh, "EXIT TO CALCULATOR", 0x7F1D1DFF, 0xFFFFFFFF);
    } else if st.screen >= SCREEN_INFO_F1 && st.screen <= SCREEN_INFO_F5 {
        let tw = (mw - 48) / 5;
        let t_lbls:  const u8[:][5] = ["F1 HELP", "F2 WEPS", "F3 MOBS", "F4 MRKS", "F5 LORE"];
        let t_short: const u8[:][5] = ["HELP", "WEPS", "MOBS", "MRKS", "LORE"];
        var ti: i32 = 0;
        while ti < 5 {
            let tx1 = mx + 14 + ti * (tw + 5);
            let active = (st.screen == (SCREEN_INFO_F1 + ti));
            fbw_box(tx1, my + 10, tx1 + tw, my + 42, if active { 0x1D4ED8FF } else { 0x1E293BFF }, if active { 0xFACC15FF } else { 0x475569FF });
            let lbl = if mw < 620 { t_short[ti] } else { t_lbls[ti] };
            draw_text_fit(tx1 + 3, my + 18, tw - 6, lbl, if active { 0xFACC15FF } else { 0xCBD5E1FF }, true);
            ti = ti + 1;
        }

        if st.screen == SCREEN_INFO_F1 {
            draw_title_fit(mx + 22, my + 52, inner_w, "FRACTAL BLOCK WORLD - GUIDE", 0x38BDF8FF, false);
            let lines: const u8[:][7] = [
                "1. Every block contains a 16x16x16 universe inside.",
                "2. Tap SHRK or fly into Green/Pink rings to dive 16x/256x.",
                "3. Tap GROW or Red rings / fly out bounds to grow 16x.",
                "4. Short Marker [MRK] costs 10g past LVL 0; Plasma clears it.",
                "5. Tap [MOD] or active weapon slot to switch firing modes.",
                "6. Defeat The Singularity Boss in Inner Core to free 'K'!",
                "7. Spend gold at Upgrade Stations; dying loses armor & ammo!",
            ];
            var li: i32 = 0;
            while li < 7 {
                draw_text_fit(mx + 22, my + 82 + li * 24, inner_w, lines[li], 0xF8FAFCFF, false);
                li = li + 1;
            }
        } else if st.screen == SCREEN_INFO_F2 {
            draw_title_fit(mx + 22, my + 48, inner_w, "ARSENAL (TAP TO EQUIP / CYCLE MODE)", 0x38BDF8FF, false);
            let rw = (mw - 42) / 2;
            let rh = f2_row_h(mh);
            var wi: i32 = 0;
            while wi < 10 {
                let col_i = wi / 5;
                let row_i = wi % 5;
                let rx1 = mx + 18 + col_i * (rw + 6);
                let ry1 = f2_row_y(my, mh, row_i);
                let unl = st.wep_unlocked[wi] != 0;
                let eq = wi == st.weapon;
                fbw_box(rx1, ry1, rx1 + rw, ry1 + rh, if eq { 0x1E3A8AFF } else { 0x1E293BFF }, if eq { 0xFACC15FF } else { 0x475569FF });
                var wb: u8[160] = [0; 160];
                var wn: i32     = 0;
                buf_str(wb, wn, weapon_name(wi));
                buf_str(wb, wn, " ");
                if unl {
                    if st.max_ammo[wi] > 9000 { buf_str(wb, wn, "INF"); }
                    else { buf_int(wb, wn, st.ammo[wi]); buf_str(wb, wn, "/"); buf_int(wb, wn, st.max_ammo[wi]); }
                    buf_str(wb, wn, " ");
                    buf_str(wb, wn, weapon_mode_name(wi, st.wep_mode[wi]));
                } else {
                    buf_str(wb, wn, "[LOCKED]");
                }
                wb[wn] = 0;
                draw_text_fit(rx1 + 8, ry1 + (rh - 16) / 2, rw - 16, wb[0..wn], if unl { 0xF8FAFCFF } else { 0x64748BFF }, false);
                wi = wi + 1;
            }
        } else if st.screen == SCREEN_INFO_F3 {
            var sb: u8[160] = [0; 160];
            var sn: i32     = 0;
            buf_str(sb, sn, "PROGRESS: KILLS "); buf_int(sb, sn, st.kills);
            buf_str(sb, sn, "  Lv"); buf_int(sb, sn, st.level);
            buf_str(sb, sn, "  XP "); buf_int(sb, sn, st.score_xp);
            buf_str(sb, sn, "  TROPHIES "); buf_int(sb, sn, st.trophies);
            buf_str(sb, sn, "/32  DEATHS "); buf_int(sb, sn, st.deaths);
            sb[sn] = 0;
            draw_text_fit(mx + 22, my + 56, inner_w, sb[0..sn], 0xFACC15FF, false);
            draw_text_fit(mx + 22, my + 84, inner_w, if st.singularity_defeated != 0 { "SINGULARITY: DEFEATED (Quasar Drive Active!)" } else { "SINGULARITY: ACTIVE IN INNER CORE" }, 0x38BDF8FF, false);
            draw_text_fit(mx + 22, my + 112, inner_w, "MONSTER MANUAL & LIVE KILLS:", 0xE2E8F0FF, false);
            var kb1: u8[160] = [0; 160]; var kn1: i32 = 0;
            buf_str(kb1, kn1, "Rat:"); buf_int(kb1, kn1, st.enemy_kills[ENT_RAT]);
            buf_str(kb1, kn1, " Spdr:"); buf_int(kb1, kn1, st.enemy_kills[ENT_SPIDER]);
            buf_str(kb1, kn1, " Goon:"); buf_int(kb1, kn1, st.enemy_kills[ENT_GOON]);
            buf_str(kb1, kn1, " Marine:"); buf_int(kb1, kn1, st.enemy_kills[ENT_MARINE]);
            buf_str(kb1, kn1, " Pirate:"); buf_int(kb1, kn1, st.enemy_kills[ENT_PIRATE]);
            kb1[kn1] = 0;
            draw_text_fit(mx + 22, my + 138, inner_w, kb1[0..kn1], 0xF8FAFCFF, false);
            var kb2: u8[160] = [0; 160]; var kn2: i32 = 0;
            buf_str(kb2, kn2, "Tweedle:"); buf_int(kb2, kn2, st.enemy_kills[ENT_TWEEDLE]);
            buf_str(kb2, kn2, " Gnat:"); buf_int(kb2, kn2, st.enemy_kills[ENT_GNAT]);
            buf_str(kb2, kn2, " Lamprey:"); buf_int(kb2, kn2, st.enemy_kills[ENT_LAMPREY]);
            buf_str(kb2, kn2, " Burly:"); buf_int(kb2, kn2, st.enemy_kills[ENT_BURLY]);
            kb2[kn2] = 0;
            draw_text_fit(mx + 22, my + 162, inner_w, kb2[0..kn2], 0xF8FAFCFF, false);
            var kb3: u8[160] = [0; 160]; var kn3: i32 = 0;
            buf_str(kb3, kn3, "Beholder:"); buf_int(kb3, kn3, st.enemy_kills[ENT_BEHOLDER]);
            buf_str(kb3, kn3, " Sliver:"); buf_int(kb3, kn3, st.enemy_kills[ENT_SLIVER]);
            buf_str(kb3, kn3, " Vulcan:"); buf_int(kb3, kn3, st.enemy_kills[ENT_VULCAN]);
            buf_str(kb3, kn3, " Hydra:"); buf_int(kb3, kn3, st.enemy_kills[ENT_HYDRA]);
            kb3[kn3] = 0;
            draw_text_fit(mx + 22, my + 186, inner_w, kb3[0..kn3], 0xF8FAFCFF, false);
            var kb4: u8[160] = [0; 160]; var kn4: i32 = 0;
            buf_str(kb4, kn4, "Grower:"); buf_int(kb4, kn4, st.enemy_kills[ENT_GROWER]);
            buf_str(kb4, kn4, " Hex:"); buf_int(kb4, kn4, st.enemy_kills[ENT_HEX_SENTRY]);
            buf_str(kb4, kn4, " Singularity:"); buf_int(kb4, kn4, st.enemy_kills[ENT_SINGULARITY]);
            buf_str(kb4, kn4, " TON618:"); buf_int(kb4, kn4, st.enemy_kills[ENT_TON618_BOSS]);
            kb4[kn4] = 0;
            draw_text_fit(mx + 22, my + 210, inner_w, kb4[0..kn4], 0x4ADE80FF, false);
        } else if st.screen == SCREEN_INFO_F4 {
            let page = clamp_i(g_mob.info_marker_page, 0, 2);
            let base = page * 5;
            let rh = modal_list_rh(mh, 5);
            var i: i32 = 0;
            while i < 5 {
                let slot = base + i;
                var mb: u8[160] = [0; 160];
                var ml: i32     = 0;
                buf_str(mb, ml, if slot == 0 { "Short: " } else { "Long " });
                if slot > 0 { buf_int(mb, ml, slot); buf_str(mb, ml, ": "); }
                if st.markers[slot].used != 0 {
                    buf_str(mb, ml, "LVL "); buf_int(mb, ml, st.markers[slot].depth);
                    buf_str(mb, ml, " "); buf_str(mb, ml, biome_name(st.markers[slot].biome));
                    if slot == 0 && st.mut_inf_markers == 0 {
                        let rem_s = clamp_i(((SHORT_MARKER_TTL_MS - (st.play_ms - st.markers[0].created_ms)) / 1000) as! i32, 0, 10800);
                        buf_str(mb, ml, " ("); buf_int(mb, ml, rem_s / 60); buf_str(mb, ml, "m)");
                    }
                } else {
                    buf_str(mb, ml, if slot == 0 { "(Empty - tap MRK in HUD)" } else { "(Empty Long Marker)" });
                }
                mb[ml] = 0;
                draw_modal_row_h(mx, modal_list_y(my, mh, 5, i), mw, rh, mb[0..ml], 0x1E293BFF, if st.markers[slot].used != 0 { 0x4ADE80FF } else { 0x94A3B8FF });
                i = i + 1;
            }
            var pb: u8[160] = [0; 160];
            var pl: i32     = 0;
            buf_str(pb, pl, "NEXT PAGE ("); buf_int(pb, pl, page + 1); buf_str(pb, pl, "/3)");
            pb[pl] = 0;
            let hw = (mw - 42) / 2;
            let by1 = foot_y - 40;
            let by2 = by1 + 30;
            fbw_box(mx + 18, by1, mx + 18 + hw, by2, 0x14532DFF, 0x4ADE80FF);
            draw_text_fit(mx + 26, by1 + 7, hw - 16, "+ DROP LONG MARKER", 0x4ADE80FF, false);
            fbw_box(mx + 24 + hw, by1, mx + mw - 18, by2, 0x1E293BFF, 0x38BDF8FF);
            draw_text_fit(mx + 32 + hw, by1 + 7, hw - 16, pb[0..pl], 0x38BDF8FF, false);
        } else {
            let cb = cur_biome();
            draw_title_fit(mx + 22, my + 50, inner_w, tome_title(cb), 0x38BDF8FF, false);
            draw_text_fit(mx + 22, my + 82, inner_w, tome_body_line(cb, 0), 0xF8FAFCFF, false);
            draw_text_fit(mx + 22, my + 112, inner_w, tome_body_line(cb, 1), 0xF8FAFCFF, false);
            draw_text_fit(mx + 22, my + 142, inner_w, tome_body_line(cb, 2), 0xF8FAFCFF, false);
            draw_text_fit(mx + 22, my + 172, inner_w, tome_body_line(cb, 3), 0xFACC15FF, false);
            var tb:       u8[160] = [0; 160];
            var tn:       i32     = 0;
            var read_cnt: i32     = 0;
            var bi:       i32     = 0;
            while bi < NUM_BIOMES {
                if ((st.tome_read_mask as! u32) & ((1 as! u32) << (bi as! u32))) != 0 { read_cnt = read_cnt + 1; }
                bi = bi + 1;
            }
            buf_str(tb, tn, "Tomes Discovered: "); buf_int(tb, tn, read_cnt); buf_str(tb, tn, "/24  (Max Depth: ");
            buf_int(tb, tn, st.max_depth_reached); buf_str(tb, tn, ")");
            tb[tn] = 0;
            draw_text_fit(mx + 22, my + 202, inner_w, tb[0..tn], 0x4ADE80FF, false);
        }
        draw_modal_btn_fit(mx + 18, foot_y, mx + mw - 18, foot_b, "CLOSE COMPENDIUM", 0x334155FF, 0xFFFFFFFF);
    } else if st.screen == SCREEN_RUN_SUMMARY {
        let ek = st.run_end_kind;
        let title = if ek == RUN_END_VICTORY { "DESCENT COMPLETE" }
                    else if ek == RUN_END_EXTRACT { "SURFACED" }
                    else if ek == RUN_END_DEATH || ek == RUN_END_ABANDON { "RUN ENDED" }
                    else { "RUN SUMMARY" };
        let tcol: u32 = if ek == RUN_END_VICTORY { 0xFACC15FF }
                        else if ek == RUN_END_EXTRACT { 0x4ADE80FF }
                        else if ek == RUN_END_DEATH || ek == RUN_END_ABANDON { 0xF87171FF }
                        else { 0x38BDF8FF };
        draw_title_fit(mx + 22, my + 10, inner_w, title, tcol, false);
        let fl = clamp_i(st.run_floor, 0, RUN_FLOOR_COUNT);
        let strat = if fl <= 4 { "I" } else if fl <= 8 { "II" } else { "III" };
        let tsec = clamp_i((st.run_ms / 1000) as! i32, 0, 599999);
        let tmin = tsec / 60;
        let trem = tsec % 60;
        let sy = my + 40 + clamp_i((mh - 120 - 112) / 2, 6, 220);
        var l1: u8[160] = [0; 160]; var n1: i32 = 0;
        buf_str(l1, n1, "Floor "); buf_int(l1, n1, fl); buf_str(l1, n1, "/12  Stratum "); buf_str(l1, n1, strat);
        buf_str(l1, n1, "  Time "); buf_pad2(l1, n1, tmin); buf_str(l1, n1, ":"); buf_pad2(l1, n1, trem);
        l1[n1] = 0;
        draw_text_fit(mx + 22, sy, inner_w, l1[0..n1], 0xF8FAFCFF, false);
        var l2: u8[160] = [0; 160]; var n2: i32 = 0;
        buf_str(l2, n2, "Kills "); buf_int(l2, n2, st.run_kills);
        buf_str(l2, n2, "  Gold earned "); buf_int(l2, n2, st.run_gold_earned);
        buf_str(l2, n2, "  Relics "); buf_int(l2, n2, run_owned_relic_count());
        l2[n2] = 0;
        draw_text_fit(mx + 22, sy + 24, inner_w, l2[0..n2], 0xF8FAFCFF, false);
        var l3: u8[160] = [0; 160]; var n3: i32 = 0;
        buf_str(l3, n3, "Seed 0x");
        buf_hex32(l3, n3, (st.run_seed & 0xFFFFFFFF) as! u32);
        l3[n3] = 0;
        draw_text_fit(mx + 22, sy + 48, inner_w, l3[0..n3], 0x94A3B8FF, false);
        var l4: u8[160] = [0; 160]; var n4: i32 = 0;
        buf_str(l4, n4, "+"); buf_int(l4, n4, st.run_dust_gain);
        buf_str(l4, n4, " DUST  (gold +"); buf_int(l4, n4, st.run_dust_gold);
        buf_str(l4, n4, ", floor +"); buf_int(l4, n4, st.run_dust_floor);
        buf_str(l4, n4, ")");
        l4[n4] = 0;
        draw_text_fit(mx + 22, sy + 72, inner_w, l4[0..n4], 0xFACC15FF, false);
        var l5: u8[160] = [0; 160]; var n5: i32 = 0;
        buf_str(l5, n5, "TOTAL DUST: "); buf_int(l5, n5, st.meta_dust);
        l5[n5] = 0;
        draw_text_fit(mx + 22, sy + 96, inner_w, l5[0..n5], 0xE879F9FF, false);

        let has_retry = (ek == RUN_END_DEATH && st.icarus_mode == 0);
        let rw2 = (mw - 42) / 2;
        let ry0 = summary_row_y(my, mh, 0);
        let ry1 = summary_row_y(my, mh, 1);
        let bx1 = mx + 18;
        let bx2 = mx + 24 + rw2;
        let bxr = mx + mw - 18;
        draw_modal_btn_fit(bx1, ry0, bx1 + rw2, ry0 + 30, "NEW DESCENT", 0x7C3AEDFF, 0xFFFFFFFF);
        if has_retry {
            draw_modal_btn_fit(bx2, ry0, bxr, ry0 + 30, "RETRY SEED", 0x1E3A8AFF, 0xFFFFFFFF);
            draw_modal_btn_fit(bx1, ry1, bx1 + rw2, ry1 + 30, "META", 0x4C1D95FF, 0xF5D0FEFF);
            draw_modal_btn_fit(bx2, ry1, bxr, ry1 + 30, "FREE PLAY", 0x065F46FF, 0xFFFFFFFF);
        } else {
            draw_modal_btn_fit(bx2, ry0, bxr, ry0 + 30, "FREE PLAY", 0x065F46FF, 0xFFFFFFFF);
            draw_modal_btn_fit(bx1, ry1, bxr, ry1 + 30, "META", 0x4C1D95FF, 0xF5D0FEFF);
        }
    } else if st.screen == SCREEN_RELIC {
        let title = if st.run_offer_ctx == OFFER_SHRINE { "RELIC ALTAR - CHOOSE" } else { "CHOOSE A RELIC" };
        draw_title_fit(mx + 22, my + 10, inner_w, title, 0xE879F9FF, false);
        let ch = relic_card_h(mh);
        var idx: i32 = 0;
        while idx < 3 {
            let ry = relic_card_y(my, mh, idx);
            let rid = st.run_offer_relic[idx];
            let has = rid >= 1 && rid <= RELIC_COUNT;
            fbw_box(mx + 18, ry, mx + mw - 18, ry + ch, 0x1E293BFF, 0x475569FF);
            if has {
                let rr = clamp_i(st.run_offer_rarity[idx], 0, RARITY_CORRUPTED);
                var nb: u8[160] = [0; 160]; var nl: i32 = 0;
                buf_str(nb, nl, "#"); buf_int(nb, nl, idx + 1);
                buf_str(nb, nl, " "); buf_str(nb, nl, run_relic_name(rid));
                buf_str(nb, nl, " ["); buf_str(nb, nl, run_rarity_name(rr)); buf_str(nb, nl, "]");
                nb[nl] = 0;
                draw_text_fit(mx + 30, ry + 4, mw - 60, nb[0..nl], 0xF8FAFCFF, false);
                let dsc = run_relic_desc(rid);
                let sc: i32 = if ch >= 52 && mw >= 620 { 2 } else { 1 };
                let lh: i32 = if sc == 2 { 16 } else { 11 };
                draw_text_wrap(mx + 30, ry + 22, mw - 60, lh, dsc, 0x94A3B8FF, 2, sc);
            } else {
                var eb: u8[160] = [0; 160]; var el: i32 = 0;
                buf_str(eb, el, "#"); buf_int(eb, el, idx + 1); buf_str(eb, el, " Empty Offer");
                eb[el] = 0;
                draw_text_fit(mx + 30, ry + (ch - 16) / 2, mw - 60, eb[0..el], 0x64748BFF, false);
            }
            idx = idx + 1;
        }
        let curse_id = st.run_offer_curse;
        let cname = if curse_id >= 1 && curse_id <= 6 { run_curse_name(curse_id) } else { "Unknown Curse" };
        var cb: u8[160] = [0; 160]; var cl: i32 = 0;
        buf_str(cb, cl, "Take Curse + Legendary: "); buf_str(cb, cl, cname);
        cb[cl] = 0;
        let curse_y = my + mh - 78;
        draw_modal_btn_fit(mx + 18, curse_y, mx + mw - 18, curse_y + 26, cb[0..cl], 0x7C2D12FF, 0xFDE047FF);
        let rw2 = (mw - 42) / 2;
        let bot_y = foot_y;
        let price = run_price(60);
        var rb: u8[160] = [0; 160]; var rl: i32 = 0;
        buf_str(rb, rl, "REROLL ("); buf_int(rb, rl, price); buf_str(rb, rl, "g)");
        rb[rl] = 0;
        draw_modal_btn_fit(mx + 18, bot_y, mx + 18 + rw2, foot_b, rb[0..rl], 0x1E3A8AFF, 0xFFFFFFFF);
        let skip_lbl = if st.run_offer_ctx == OFFER_SHRINE || st.run_offer_ctx == OFFER_SHOP { "SKIP (+25g)" } else { "SKIP" };
        draw_modal_btn_fit(mx + 24 + rw2, bot_y, mx + mw - 18, foot_b, skip_lbl, 0x334155FF, 0x38BDF8FF);
    } else if st.screen == SCREEN_RUN_MAP {
        let in_run = if st.run_active != 0 { 1 } else { 0 };
        let mtitle = if in_run != 0 { "DESCENT MAP" } else { "WORLD MAP" };
        draw_title_fit(mx + 22, my + 8, inner_w - 110, mtitle, 0x38BDF8FF, false);
        let ct = my + 34;
        let cb = foot_y - 6;
        if mw >= 620 {
            let col_w = (inner_w - 12) / 2;
            let lx1 = mx + 18;
            let lx2 = lx1 + col_w;
            let rx1 = lx2 + 12;
            let rx2 = mx + mw - 18;
            if in_run != 0 {
                map_draw_desc_left(lx1, ct, lx2, cb);
                map_draw_desc_right(rx1, ct, rx2, cb);
            } else {
                map_draw_free_left(lx1, ct, lx2, cb);
                map_draw_free_right(rx1, ct, rx2, cb);
            }
        } else {
            let page = clamp_i(g_mob.map_page, 0, 2);
            var pb: u8[160] = [0; 160];
            var pl: i32     = 0;
            buf_str(pb, pl, "PAGE "); buf_int(pb, pl, page + 1); buf_str(pb, pl, "/3");
            pb[pl] = 0;
            draw_text_fit(mx + mw - 130, my + 12, 110, pb[0..pl], 0xFACC15FF, true);
            if in_run != 0 {
                if page == 0 { map_draw_desc_left(mx + 18, ct, mx + mw - 18, cb); }
                else if page == 1 { map_draw_floor_ladder(mx + 18, ct, mx + mw - 18, cb); }
                else {
                    let y = map_draw_directive(mx + 18, ct, inner_w, 2);
                    map_draw_markers(mx + 18, y + 4, mx + mw - 18, cb);
                }
            } else {
                if page == 0 { map_draw_free_left(mx + 18, ct, mx + mw - 18, cb); }
                else if page == 1 {
                    var y = map_draw_chain(mx + 18, ct, mx + mw - 18, cb - 28);
                    map_draw_nested(mx + 18, y + 4, inner_w);
                } else {
                    map_draw_markers(mx + 18, ct, mx + mw - 18, cb);
                }
            }
        }
        let rw2 = (mw - 42) / 2;
        draw_modal_btn_fit(mx + 18, foot_y, mx + 18 + rw2, foot_b, "META", 0x4C1D95FF, 0xF5D0FEFF);
        draw_modal_btn_fit(mx + 24 + rw2, foot_y, mx + mw - 18, foot_b, "CLOSE MAP", 0x334155FF, 0x38BDF8FF);
    } else if st.screen == SCREEN_META {
        var tb: u8[160] = [0; 160]; var tl: i32 = 0;
        buf_str(tb, tl, "FRACTAL DUST: "); buf_int(tb, tl, st.meta_dust);
        tb[tl] = 0;
        draw_title_fit(mx + 22, my + 8, inner_w, tb[0..tl], 0xFACC15FF, false);
        let page = clamp_i(g_mob.meta_page, 0, 1);
        let rows_top = my + 36;
        let rows_bottom = my + mh - 80;
        let row_h = clamp_i((rows_bottom - rows_top) / 6, 20, 54);
        var r: i32 = 0;
        while r < 6 {
            let gid = page * 6 + r;
            if gid <= 9 {
                let ry = rows_top + r * row_h;
                let owned = run_meta_unlocked(gid) != 0;
                var lb: u8[160] = [0; 160]; var ll: i32 = 0;
                buf_str(lb, ll, run_meta_unlock_name(gid));
                if owned {
                    buf_str(lb, ll, " - OWNED");
                } else {
                    buf_str(lb, ll, " - "); buf_int(lb, ll, run_meta_unlock_cost(gid)); buf_str(lb, ll, "D");
                }
                lb[ll] = 0;
                fbw_box(mx + 18, ry, mx + mw - 18, ry + row_h - 2,
                    if owned { 0x064E3BFF } else { 0x1E293BFF },
                    if owned { 0x4ADE80FF } else { 0x475569FF });
                draw_text_fit(mx + 30, ry + (row_h - 2 - 16) / 2, mw - 60, lb[0..ll],
                    if owned { 0x4ADE80FF } else { 0xF8FAFCFF }, false);
            }
            r = r + 1;
        }
        let rw2 = (mw - 42) / 2;
        let ctl_y = my + mh - 76;
        var ascb: u8[160] = [0; 160]; var ascl: i32 = 0;
        if run_meta_unlocked(META_UNLOCK_ASCENSION) != 0 {
            buf_str(ascb, ascl, "ASC "); buf_int(ascb, ascl, clamp_i(st.meta_ascension, 0, 10));
            buf_str(ascb, ascl, "/"); buf_int(ascb, ascl, clamp_i(st.meta_ascension_max, 1, 10));
        } else {
            buf_str(ascb, ascl, "ASC LOCKED");
        }
        ascb[ascl] = 0;
        draw_modal_btn_fit(mx + 18, ctl_y, mx + 18 + rw2, ctl_y + 26, ascb[0..ascl], 0x1E3A8AFF, 0xFFFFFFFF);
        var swb: u8[160] = [0; 160]; var swl: i32 = 0;
        if run_meta_unlocked(META_UNLOCK_LOADOUT_CHOICE) != 0 {
            buf_str(swb, swl, "START WEP ");
            buf_str(swb, swl, weapon_name(clamp_i(st.meta_start_weapon, 0, NUM_WEAPONS - 1)));
        } else {
            buf_str(swb, swl, "START WEP LOCKED");
        }
        swb[swl] = 0;
        draw_modal_btn_fit(mx + 24 + rw2, ctl_y, mx + mw - 18, ctl_y + 26, swb[0..swl], 0x1E3A8AFF, 0xFFFFFFFF);

        let rw3 = (mw - 48) / 3;
        draw_modal_btn_fit(mx + 18, foot_y, mx + 18 + rw3, foot_b, "PREV", 0x334155FF, 0xFFFFFFFF);
        draw_modal_btn_fit(mx + 24 + rw3, foot_y, mx + 24 + 2 * rw3, foot_b, "NEXT", 0x334155FF, 0xFFFFFFFF);
        draw_modal_btn_fit(mx + 30 + 2 * rw3, foot_y, mx + mw - 18, foot_b, "CLOSE", 0x334155FF, 0x38BDF8FF);
    } else if st.screen == SCREEN_RUN_CONFIRM {
        let mode = st.run_confirm_mode;
        let ttl = if mode == 1 { "ABANDON RUN?" } else { "EXTRACT RUN?" };
        let tc: u32 = if mode == 1 { 0xF87171FF } else { 0x4ADE80FF };
        draw_title_fit(mx + 22, my + 18, inner_w, ttl, tc, false);
        let msg = if mode == 1 { "Abandon this descent? Partial dust is banked." } else { "Extract and bank Fractal Dust?" };
        draw_text_fit(mx + 22, my + 64, inner_w, msg, 0xF8FAFCFF, false);
        var ib: u8[160] = [0; 160]; var il: i32 = 0;
        buf_str(ib, il, "Floor "); buf_int(ib, il, clamp_i(st.run_floor, 0, RUN_FLOOR_COUNT));
        buf_str(ib, il, "/12  Gold "); buf_int(ib, il, st.gold);
        buf_str(ib, il, if st.icarus_mode != 0 { "  Icarus ON" } else { "  Icarus OFF" });
        ib[il] = 0;
        draw_text_fit(mx + 22, my + 92, inner_w, ib[0..il], 0x94A3B8FF, false);
        let rw2 = (mw - 42) / 2;
        draw_modal_btn_fit(mx + 18, foot_y, mx + 18 + rw2, foot_b, "YES", if mode == 1 { 0x991B1BFF } else { 0x065F46FF }, 0xFFFFFFFF);
        draw_modal_btn_fit(mx + 24 + rw2, foot_y, mx + mw - 18, foot_b, "CANCEL", 0x334155FF, 0x38BDF8FF);
    } else {
        // Pause menu
        let bh = pause_block_h(mh);
        draw_title_fit(mx + 20, my + 8, mw - 180, if mw < 680 { "PAUSED" } else { "FRACTAL BLOCK WORLD - PAUSED" }, 0x38BDF8FF, false);
        draw_text_fit(mx + mw - 152, my + 12, 130, if mw < 680 { "SAVE ON" } else { "AUTO-SAVE: ON" }, 0x4ADE80FF, true);
        let rw2 = (mw - 42) / 2;
        let rw3 = (mw - 48) / 3;
        var ry = pause_row_y(my, mh, 0);
        draw_modal_btn_fit(mx + 18, ry, mx + mw - 18, ry + bh, "RESUME GAME", 0x065F46FF, 0xFFFFFFFF);

        ry = pause_row_y(my, mh, 1);
        draw_modal_btn_fit(mx + 18, ry, mx + 18 + rw2, ry + bh, if st.genesis_mode != 0 { "MODE: GENESIS" } else { "MODE: CLASSIC" }, 0x1E3A8AFF, 0xFACC15FF);
        draw_modal_btn_fit(mx + 24 + rw2, ry, mx + mw - 18, ry + bh, if st.icarus_mode != 0 { "ICARUS PERMA: ON" } else { "ICARUS PERMA: OFF" }, if st.icarus_mode != 0 { 0x991B1BFF } else { 0x1E293BFF }, if st.icarus_mode != 0 { 0xFDE047FF } else { 0xCBD5E1FF });

        ry = pause_row_y(my, mh, 2);
        draw_modal_btn_fit(mx + 18, ry, mx + 18 + rw2, ry + bh, if st.shrink_any != 0 { "SHRINK ANY: ON" } else { "SHRINK ANY: OFF" }, 0x312E81FF, 0xFFFFFFFF);
        draw_modal_btn_fit(mx + 24 + rw2, ry, mx + mw - 18, ry + bh, if st.show_chunk_grid != 0 { "CHUNK GRID: ON" } else { "CHUNK GRID: OFF" }, 0x1E293BFF, if st.show_chunk_grid != 0 { 0x4ADE80FF } else { 0xCBD5E1FF });

        ry = pause_row_y(my, mh, 3);
        draw_modal_btn_fit(mx + 18, ry, mx + 18 + rw3, ry + bh, if st.mut_double_monsters != 0 { "2X MOBS: ON" } else { "2X MOBS: OFF" }, 0x1E293BFF, if st.mut_double_monsters != 0 { 0xFACC15FF } else { 0x94A3B8FF });
        draw_modal_btn_fit(mx + 24 + rw3, ry, mx + 24 + 2 * rw3, ry + bh, if st.mut_no_singleton != 0 { "NO SNGL: ON" } else { "NO SNGL: OFF" }, 0x1E293BFF, if st.mut_no_singleton != 0 { 0xFACC15FF } else { 0x94A3B8FF });
        draw_modal_btn_fit(mx + 30 + 2 * rw3, ry, mx + mw - 18, ry + bh, if st.mut_inf_markers != 0 { "INF MRK: ON" } else { "INF MRK: OFF" }, 0x1E293BFF, if st.mut_inf_markers != 0 { 0xFACC15FF } else { 0x94A3B8FF });

        ry = pause_row_y(my, mh, 4);
        draw_modal_btn_fit(mx + 18, ry, mx + mw - 18, ry + bh, if st.disable_lod != 0 { "LOD OPT: OFF (FULL DETAIL)" } else { "LOD OPT: ON (3-TIER)" }, 0x0F766EFF, if st.disable_lod != 0 { 0x4ADE80FF } else { 0xFFFFFFFF });

        // LOD DIST slider
        ry = pause_row_y(my, mh, 5);
        fbw_box(mx + 18, ry, mx + mw - 18, ry + bh, 0x0F172AFF, 0x38BDF8FF);
        let lv = clamp_i(st.lod_dist_level, 1, 7);
        let tx1 = modal_slider_x1(mx, mw);
        let tx2 = modal_slider_x2(mx, mw);
        let tw = tx2 - tx1;
        var lb: u8[160] = [0; 160]; var ll: i32 = 0;
        if mw < 680 {
            buf_str(lb, ll, "LOD "); buf_int(lb, ll, lv); buf_str(lb, ll, "/7");
        } else {
            buf_str(lb, ll, "LOD DIST: "); buf_int(lb, ll, lv); buf_str(lb, ll, "/7");
        }
        lb[ll] = 0;
        draw_text_fit(mx + 28, ry + (bh - 16) / 2, tx1 - mx - 36, lb[0..ll], 0xFFFFFFFF, false);
        let sy1 = ry + 8;
        let sy2 = ry + bh - 8;
        fbw_box(tx1, sy1, tx2, sy2, 0x1E293BFF, 0x475569FF);
        let fx2 = tx1 + (tw * lv) / 7;
        if tw > 4 {
            set_color(if st.disable_lod != 0 { 0x64748BFF } else { 0x38BDF8FF });
            draw_rect(tx1 + 2, sy1 + 2, fx2 - 2, sy2 - 2);
        }
        let kx = tx1 + (tw * (2 * lv - 1)) / 14;
        fbw_box(kx - 4, sy1 - 2, kx + 4, sy2 + 2, 0xFACC15FF, 0xFFFFFFFF);

        // VIEW DIST slider
        ry = pause_row_y(my, mh, 6);
        fbw_box(mx + 18, ry, mx + mw - 18, ry + bh, 0x0F172AFF, 0x38BDF8FF);
        let vr = clamp_i(st.view_chunk_radius, 1, 3);
        var vb: u8[160] = [0; 160]; var vl: i32 = 0;
        if mw < 680 {
            buf_str(vb, vl, "VIEW "); buf_int(vb, vl, vr);
        } else {
            buf_str(vb, vl, "VIEW DIST: "); buf_int(vb, vl, vr); buf_str(vb, vl, " CHUNKS");
        }
        vb[vl] = 0;
        draw_text_fit(mx + 28, ry + (bh - 16) / 2, tx1 - mx - 36, vb[0..vl], 0xFFFFFFFF, false);
        let vy1 = ry + 8;
        let vy2 = ry + bh - 8;
        fbw_box(tx1, vy1, tx2, vy2, 0x1E293BFF, 0x475569FF);
        let vfx = tx1 + (tw * vr) / 3;
        if tw > 4 {
            set_color(0x38BDF8FF);
            draw_rect(tx1 + 2, vy1 + 2, vfx - 2, vy2 - 2);
        }
        let vkx = tx1 + (tw * (2 * vr - 1)) / 6;
        fbw_box(vkx - 4, vy1 - 2, vkx + 4, vy2 + 2, 0xFACC15FF, 0xFFFFFFFF);

        ry = pause_row_y(my, mh, 7);
        if st.run_active != 0 {
            draw_modal_btn_fit(mx + 18, ry, mx + 18 + rw2, ry + bh, "DESCENT MAP", 0x0284C7FF, 0xFFFFFFFF);
            draw_modal_btn_fit(mx + 24 + rw2, ry, mx + mw - 18, ry + bh, "ABANDON RUN", 0x7C2D12FF, 0xFFFFFFFF);
        } else {
            // Freeplay: controls, world map, restart and descent entry.
            let w4 = (mw - 51) / 4;
            let q1 = mx + 18;
            let q2 = q1 + w4 + 5;
            let q3 = q2 + w4 + 5;
            let q4 = q3 + w4 + 5;
            draw_modal_btn_fit(q1, ry, q1 + w4, ry + bh, if mw < 680 { "CTRLS" } else { "EDIT CONTROLS" }, 0x0284C7FF, 0xFFFFFFFF);
            draw_modal_btn_fit(q2, ry, q2 + w4, ry + bh, if mw < 680 { "MAP" } else { "WORLD MAP" }, 0x0F766EFF, 0xFFFFFFFF);
            draw_modal_btn_fit(q3, ry, q3 + w4, ry + bh, "RESTART", 0x7C2D12FF, 0xFFFFFFFF);
            draw_modal_btn_fit(q4, ry, mx + mw - 18, ry + bh, if mw < 680 { "DESCENT" } else { "START DESCENT" }, 0x14532DFF, 0xFFFFFFFF);
        }

        ry = pause_row_y(my, mh, 8);
        draw_modal_btn_fit(mx + 18, ry, mx + 18 + rw2, ry + bh,
            if g_mob.confirm_reset != 0 { "CONFIRM RESET?" } else { "RESET SAVE" },
            if g_mob.confirm_reset != 0 { 0xDC2626FF } else { 0x991B1BFF },
            if g_mob.confirm_reset != 0 { 0xFDE047FF } else { 0xFFFFFFFF });
        draw_modal_btn_fit(mx + 24 + rw2, ry, mx + mw - 18, ry + bh, "EXIT", 0x334155FF, 0xFFFFFFFF);
    }
    draw_modal_toast(w, h);
}

fn handle_modal_tap(x: i32, y: i32) {
    let st = core();
    let w = g_mob.lay.w;
    let h = g_mob.lay.h;
    let mr = modal_rect(w, h);
    let mx = mr.mx;
    let my = mr.my;
    let mw = mr.mw;
    let mh = mr.mh;
    let foot_y = modal_footer_top(my, mh);
    let foot_b = modal_footer_bottom(my, mh);

    if x < mx || x > mx + mw || y < my || y > my + mh {
        // New roguelite screens require an explicit button; ignore outside taps.
        if st.screen == SCREEN_TITLE ||
           (st.screen >= SCREEN_RUN_SUMMARY && st.screen <= SCREEN_RUN_CONFIRM) {
            return;
        }
        if st.screen == SCREEN_PAUSE {
            g_mob.confirm_reset = 0;
            fbw_mobile_save_now();
        }
        st.screen = SCREEN_PLAY;
        return;
    }

    // Shared footer close-band for the legacy modals (not pause/victory/new/editor).
    if in_box(x, y, mx + 18, foot_y, mx + mw - 18, foot_b) &&
       st.screen >= SCREEN_BUY && st.screen <= SCREEN_ARCADE &&
       st.screen != SCREEN_PAUSE && st.screen != SCREEN_VICTORY {
        g_mob.confirm_reset = 0;
        fbw_mobile_save_now();
        st.screen = SCREEN_PLAY;
        return;
    }

    if st.screen == SCREEN_TITLE {
        let inner_w = mw - 44;
        let bw = inner_w - 36;
        let bx1 = mx + 40;
        let by0 = my + mh - 22 - (4 * 30 + 3 * 6);
        if in_box(x, y, bx1, by0, bx1 + bw, by0 + 30) {
            mobile_start_new_run();
            return;
        }
        if in_box(x, y, bx1, by0 + 36, bx1 + bw, by0 + 66) {
            g_mob.confirm_reset = 0;
            init_new_game();
            st.screen = SCREEN_PLAY;
            g_mob.sync_force = 1;
            fbw_mobile_save_now();
            return;
        }
        if in_box(x, y, bx1, by0 + 72, bx1 + bw, by0 + 102) {
            st.screen = SCREEN_META;
            return;
        }
        if in_box(x, y, bx1, by0 + 108, bx1 + bw, by0 + 138) {
            fbw_mobile_save_now();
            g_mob.want_exit_to_calc = 1;
            return;
        }
    } else if st.screen == SCREEN_BUY {
        let rh = modal_list_rh(mh, 11);
        var r: i32 = 0;
        while r < 11 {
            let ry = modal_list_y(my, mh, 11, r);
            if in_box(x, y, mx + 18, ry, mx + mw - 18, ry + rh) {
                handle_buy_action(r + 1);
                drain_pending_sfx();
                return;
            }
            r = r + 1;
        }
    } else if st.screen == SCREEN_UPGRADE {
        let rh = modal_list_rh(mh, 10);
        var r: i32 = 0;
        while r < 10 {
            let ry = modal_list_y(my, mh, 10, r);
            if in_box(x, y, mx + 18, ry, mx + mw - 18, ry + rh) {
                handle_upgrade_action(r + 1);
                drain_pending_sfx();
                return;
            }
            r = r + 1;
        }
    } else if st.screen == SCREEN_SELL {
        let rh = modal_list_rh(mh, 6);
        var r: i32 = 0;
        while r < 6 {
            let ry = modal_list_y(my, mh, 6, r);
            if in_box(x, y, mx + 18, ry, mx + mw - 18, ry + rh) {
                handle_sell_action(r + 1);
                drain_pending_sfx();
                return;
            }
            r = r + 1;
        }
    } else if st.screen == SCREEN_BLACK_MARKET {
        let rh = modal_list_rh(mh, 3);
        var r: i32 = 0;
        while r < 3 {
            let ry = modal_list_y(my, mh, 3, r);
            if in_box(x, y, mx + 18, ry, mx + mw - 18, ry + rh) {
                handle_black_market_action(r + 1);
                drain_pending_sfx();
                return;
            }
            r = r + 1;
        }
    } else if st.screen == SCREEN_ARCADE {
        let play_y = foot_y - 36;
        if in_box(x, y, mx + 18, play_y, mx + mw - 18, play_y + 30) {
            st.arcade_active = 1;
            st.arcade_score = 0;
            st.arcade_hits = 0;
            st.arcade_timer_ms = 20000;
            st.arcade_target = (rng_u32() % 12) as! i32;
            fbw_sound_fx(SFX_CLICK);
            return;
        }
        let gw = (mw - 60) / 4;
        let gh = arcade_grid_h(mr);
        var cell: i32 = 0;
        while cell < 12 {
            let col_c = cell % 4;
            let row_c = cell / 4;
            let cx1 = mx + 18 + col_c * (gw + 8);
            let cy1 = my + 62 + row_c * (gh + 6);
            if in_box(x, y, cx1, cy1, cx1 + gw, cy1 + gh) {
                handle_arcade_tap(cell);
                drain_pending_sfx();
                return;
            }
            cell = cell + 1;
        }
    } else if st.screen == SCREEN_VICTORY {
        let vh = victory_btn_h(mh);
        let y0 = victory_row_y(my, mh, 0);
        let y1 = victory_row_y(my, mh, 1);
        let y2 = victory_row_y(my, mh, 2);
        if in_box(x, y, mx + 18, y0, mx + mw - 18, y0 + vh) {
            st.screen = SCREEN_PLAY;
            return;
        }
        if in_box(x, y, mx + 18, y1, mx + mw - 18, y1 + vh) {
            init_new_game();
            fbw_mobile_save_now();
            st.screen = SCREEN_PLAY;
            g_mob.sync_force = 1;
            return;
        }
        if in_box(x, y, mx + 18, y2, mx + mw - 18, y2 + vh) {
            fbw_mobile_save_now();
            g_mob.want_exit_to_calc = 1;
            return;
        }
    } else if st.screen >= SCREEN_INFO_F1 && st.screen <= SCREEN_INFO_F5 {
        if y >= my + 10 && y <= my + 42 {
            let tw = (mw - 48) / 5;
            var ti: i32 = 0;
            while ti < 5 {
                let tx1 = mx + 14 + ti * (tw + 5);
                if x >= tx1 && x <= tx1 + tw {
                    st.screen = SCREEN_INFO_F1 + ti;
                    fbw_sound_fx(SFX_CLICK);
                    return;
                }
                ti = ti + 1;
            }
        }
        if st.screen == SCREEN_INFO_F2 {
            let rw = (mw - 42) / 2;
            let rh = f2_row_h(mh);
            var wi: i32 = 0;
            while wi < 10 {
                let col_i = wi / 5;
                let row_i = wi % 5;
                let rx1 = mx + 18 + col_i * (rw + 6);
                let ry1 = f2_row_y(my, mh, row_i);
                if in_box(x, y, rx1, ry1, rx1 + rw, ry1 + rh) {
                    if st.wep_unlocked[wi] != 0 {
                        if st.weapon == wi { cycle_weapon_mode(); }
                        else { st.weapon = wi; fbw_sound_fx(SFX_CLICK); }
                    } else {
                        set_status_msg("Weapon locked! Find Weapon Module or Buy Station.", 1400);
                    }
                    drain_pending_sfx();
                    return;
                }
                wi = wi + 1;
            }
        } else if st.screen == SCREEN_INFO_F4 {
            let hw = (mw - 42) / 2;
            let by1 = foot_y - 40;
            let by2 = by1 + 30;
            if y >= by1 && y <= by2 {
                if in_box(x, y, mx + 18, by1, mx + 18 + hw, by2) {
                    drop_marker(1);
                    drain_pending_sfx();
                    return;
                }
                if in_box(x, y, mx + 24 + hw, by1, mx + mw - 18, by2) {
                    g_mob.info_marker_page = (clamp_i(g_mob.info_marker_page, 0, 2) + 1) % 3;
                    fbw_sound_fx(SFX_CLICK);
                    return;
                }
            }
            let base = clamp_i(g_mob.info_marker_page, 0, 2) * 5;
            let rh = modal_list_rh(mh, 5);
            var i: i32 = 0;
            while i < 5 {
                let ry = modal_list_y(my, mh, 5, i);
                if in_box(x, y, mx + 18, ry, mx + mw - 18, ry + rh) {
                    if warp_to_marker(base + i) != 0 {
                        st.screen = SCREEN_PLAY;
                        g_mob.sync_force = 1;
                        drain_pending_sfx();
                    }
                    return;
                }
                i = i + 1;
            }
        }
    } else if st.screen == SCREEN_RUN_SUMMARY {
        let ek = st.run_end_kind;
        let has_retry = (ek == RUN_END_DEATH && st.icarus_mode == 0);
        let rw2 = (mw - 42) / 2;
        let ry0 = summary_row_y(my, mh, 0);
        let ry1 = summary_row_y(my, mh, 1);
        let bx1 = mx + 18;
        let bx2 = mx + 24 + rw2;
        let bxr = mx + mw - 18;
        if in_box(x, y, bx1, ry0, bx1 + rw2, ry0 + 30) {
            mobile_start_new_run();
            return;
        }
        if has_retry {
            if in_box(x, y, bx2, ry0, bxr, ry0 + 30) {
                let seed = st.run_seed;
                if seed != 0 { run_start(seed); }
                else { mobile_start_new_run(); return; }
                st.screen = SCREEN_PLAY;
                g_mob.sync_force = 1;
                fbw_mobile_save_now();
                return;
            }
            if in_box(x, y, bx1, ry1, bx1 + rw2, ry1 + 30) {
                st.screen = SCREEN_META;
                return;
            }
            if in_box(x, y, bx2, ry1, bxr, ry1 + 30) {
                run_return_freeplay();
                st.screen = SCREEN_PLAY;
                g_mob.sync_force = 1;
                fbw_mobile_save_now();
                return;
            }
        } else {
            if in_box(x, y, bx2, ry0, bxr, ry0 + 30) {
                run_return_freeplay();
                st.screen = SCREEN_PLAY;
                g_mob.sync_force = 1;
                fbw_mobile_save_now();
                return;
            }
            if in_box(x, y, bx1, ry1, bxr, ry1 + 30) {
                st.screen = SCREEN_META;
                return;
            }
        }
    } else if st.screen == SCREEN_RELIC {
        let ch = relic_card_h(mh);
        var idx: i32 = 0;
        while idx < 3 {
            let ry = relic_card_y(my, mh, idx);
            if in_box(x, y, mx + 18, ry, mx + mw - 18, ry + ch) {
                if st.run_offer_relic[idx] >= 1 && st.run_offer_relic[idx] <= RELIC_COUNT {
                    if run_relic_take(idx) != 0 {
                        fbw_mobile_save_now();
                    } else {
                        set_status_msg("Could not take relic.", 1400);
                    }
                } else {
                    set_status_msg("No relic offered in this slot.", 1400);
                }
                return;
            }
            idx = idx + 1;
        }
        let curse_y = my + mh - 78;
        if in_box(x, y, mx + 18, curse_y, mx + mw - 18, curse_y + 26) {
            if run_relic_take_curse() != 0 {
                fbw_mobile_save_now();
            }
            return;
        }
        let rw2 = (mw - 42) / 2;
        if in_box(x, y, mx + 18, foot_y, mx + 18 + rw2, foot_b) {
            if run_relic_reroll() != 0 {
                fbw_mobile_save_now();
            }
            return;
        }
        if in_box(x, y, mx + 24 + rw2, foot_y, mx + mw - 18, foot_b) {
            if run_relic_skip() != 0 {
                fbw_mobile_save_now();
            }
            return;
        }
    } else if st.screen == SCREEN_RUN_MAP {
        let rw2 = (mw - 42) / 2;
        if in_box(x, y, mx + 18, foot_y, mx + 18 + rw2, foot_b) {
            st.screen = SCREEN_META;
            return;
        }
        if in_box(x, y, mx + 24 + rw2, foot_y, mx + mw - 18, foot_b) {
            st.screen = SCREEN_PLAY;
            return;
        }
        if mw < 620 && in_box(x, y, mx + 12, my + 30, mx + mw - 12, foot_y - 4) {
            g_mob.map_page = (clamp_i(g_mob.map_page, 0, 2) + 1) % 3;
            fbw_sound_fx(SFX_CLICK);
            return;
        }
    } else if st.screen == SCREEN_META {
        let page = clamp_i(g_mob.meta_page, 0, 1);
        let rows_top = my + 36;
        let rows_bottom = my + mh - 80;
        let row_h = clamp_i((rows_bottom - rows_top) / 6, 20, 54);
        var r: i32 = 0;
        while r < 6 {
            let gid = page * 6 + r;
            if gid <= 9 {
                let ry = rows_top + r * row_h;
                if in_box(x, y, mx + 18, ry, mx + mw - 18, ry + row_h) {
                    if run_meta_buy(gid) != 0 {
                        fbw_mobile_save_now();
                    } else if run_meta_unlocked(gid) != 0 {
                        set_status_msg("Already unlocked.", 1200);
                    } else {
                        var mb: u8[160] = [0; 160]; var ml: i32 = 0;
                        buf_str(mb, ml, "Need "); buf_int(mb, ml, run_meta_unlock_cost(gid)); buf_str(mb, ml, " dust.");
                        mb[ml] = 0;
                        set_status_msg(mb[0..ml], 1400);
                    }
                    return;
                }
            }
            r = r + 1;
        }
        let rw2 = (mw - 42) / 2;
        let ctl_y = my + mh - 76;
        if in_box(x, y, mx + 18, ctl_y, mx + 18 + rw2, ctl_y + 26) {
            run_meta_cycle_ascension();
            fbw_mobile_save_now();
            fbw_sound_fx(SFX_CLICK);
            return;
        }
        if in_box(x, y, mx + 24 + rw2, ctl_y, mx + mw - 18, ctl_y + 26) {
            if run_meta_unlocked(META_UNLOCK_LOADOUT_CHOICE) != 0 {
                run_meta_cycle_start_weapon();
                fbw_mobile_save_now();
                fbw_sound_fx(SFX_CLICK);
            } else {
                set_status_msg("Unlock Loadout Choice first.", 1400);
            }
            return;
        }
        let rw3 = (mw - 48) / 3;
        if in_box(x, y, mx + 18, foot_y, mx + 18 + rw3, foot_b) {
            if page > 0 { g_mob.meta_page = page - 1; }
            fbw_sound_fx(SFX_CLICK);
            return;
        }
        if in_box(x, y, mx + 24 + rw3, foot_y, mx + 24 + 2 * rw3, foot_b) {
            if page < 1 { g_mob.meta_page = page + 1; }
            fbw_sound_fx(SFX_CLICK);
            return;
        }
        if in_box(x, y, mx + 30 + 2 * rw3, foot_y, mx + mw - 18, foot_b) {
            if st.run_summary_pending != 0 { st.screen = SCREEN_RUN_SUMMARY; }
            else { st.screen = SCREEN_PLAY; }
            return;
        }
    } else if st.screen == SCREEN_RUN_CONFIRM {
        let rw2 = (mw - 42) / 2;
        if in_box(x, y, mx + 18, foot_y, mx + 18 + rw2, foot_b) {
            run_confirm_yes();
            fbw_mobile_save_now();
            return;
        }
        if in_box(x, y, mx + 24 + rw2, foot_y, mx + mw - 18, foot_b) {
            run_cancel_confirm();
            return;
        }
    } else if st.screen == SCREEN_PAUSE {
        let bh = pause_block_h(mh);
        let rw2 = (mw - 42) / 2;
        let rw3 = (mw - 48) / 3;

        var ry = pause_row_y(my, mh, 0);
        if in_box(x, y, mx + 18, ry, mx + mw - 18, ry + bh) {
            g_mob.confirm_reset = 0;
            fbw_mobile_save_now();
            st.screen = SCREEN_PLAY;
            return;
        }

        ry = pause_row_y(my, mh, 1);
        if y >= ry && y <= ry + bh {
            if in_box(x, y, mx + 18, ry, mx + 18 + rw2, ry + bh) {
                g_mob.confirm_reset = 0;
                if st.run_active != 0 {
                    run_request_abandon();
                    return;
                }
                st.genesis_mode = if st.genesis_mode != 0 { 0 } else { 1 };
                init_new_game();
                fbw_mobile_save_now();
                st.screen = SCREEN_PLAY;
                g_mob.sync_force = 1;
            } else if in_box(x, y, mx + 24 + rw2, ry, mx + mw - 18, ry + bh) {
                g_mob.confirm_reset = 0;
                if st.run_active != 0 {
                    run_request_abandon();
                    return;
                }
                st.icarus_mode = if st.icarus_mode != 0 { 0 } else { 1 };
                fbw_mobile_save_now();
                fbw_sound_fx(SFX_CLICK);
            }
            return;
        }

        ry = pause_row_y(my, mh, 2);
        if y >= ry && y <= ry + bh {
            g_mob.confirm_reset = 0;
            if in_box(x, y, mx + 18, ry, mx + 18 + rw2, ry + bh) {
                if st.run_active != 0 { run_request_abandon(); return; }
                st.shrink_any = if st.shrink_any != 0 { 0 } else { 1 };
            } else if in_box(x, y, mx + 24 + rw2, ry, mx + mw - 18, ry + bh) {
                // Chunk-grid overlay is cosmetic, safe to toggle mid-run.
                st.show_chunk_grid = if st.show_chunk_grid != 0 { 0 } else { 1 };
            } else {
                return;
            }
            fbw_mobile_save_now();
            fbw_sound_fx(SFX_CLICK);
            return;
        }

        ry = pause_row_y(my, mh, 3);
        if y >= ry && y <= ry + bh {
            g_mob.confirm_reset = 0;
            let m1 = in_box(x, y, mx + 18, ry, mx + 18 + rw3, ry + bh);
            let m2 = in_box(x, y, mx + 24 + rw3, ry, mx + 24 + 2 * rw3, ry + bh);
            let m3 = in_box(x, y, mx + 30 + 2 * rw3, ry, mx + mw - 18, ry + bh);
            if !m1 && !m2 && !m3 { return; }
            if st.run_active != 0 { run_request_abandon(); return; }
            if m1 {
                st.mut_double_monsters = if st.mut_double_monsters != 0 { 0 } else { 1 };
            } else if m2 {
                st.mut_no_singleton = if st.mut_no_singleton != 0 { 0 } else { 1 };
            } else {
                st.mut_inf_markers = if st.mut_inf_markers != 0 { 0 } else { 1 };
            }
            fbw_mobile_save_now();
            fbw_sound_fx(SFX_CLICK);
            return;
        }

        // LOD/view/minimap/grid and flight-mode toggles are visual/control
        // settings (not saved run mutators: genesis/shrink_any/mut_*); they
        // stay adjustable mid-run without abandon confirmation.
        ry = pause_row_y(my, mh, 4);
        if in_box(x, y, mx + 18, ry, mx + mw - 18, ry + bh) {
            g_mob.confirm_reset = 0;
            st.disable_lod = if st.disable_lod != 0 { 0 } else { 1 };
            g_mob.inw_force = 1;
            fbw_gl_set_lod_config(st.disable_lod, st.lod_dist_level);
            fbw_mobile_save_now();
            set_status_msg(if st.disable_lod != 0 { "LOD Opt OFF: Full On-Screen Detail" } else { "LOD Opt ON: 3-Tier Volumetric" }, 1400);
            st.screen = SCREEN_PLAY;
            return;
        }

        // LOD DIST slider (tap + drag)
        ry = pause_row_y(my, mh, 5);
        if in_box(x, y, mx + 18, ry, mx + mw - 18, ry + bh) {
            g_mob.confirm_reset = 0;
            let tx1 = modal_slider_x1(mx, mw);
            let tx2 = modal_slider_x2(mx, mw);
            let tw = tx2 - tx1;
            var lv = st.lod_dist_level;
            if x >= tx1 - 8 && tw > 0 {
                lv = clamp_i(1 + ((x - tx1) * 7) / tw, 1, 7);
            } else {
                lv = (clamp_i(lv, 1, 7) % 7) + 1;
            }
            st.lod_dist_level = lv;
            st.autosave_dirty = 1;
            g_mob.inw_force = 1;
            fbw_gl_set_lod_config(st.disable_lod, st.lod_dist_level);
            fbw_sound_fx(SFX_CLICK);
            return;
        }

        // VIEW DIST slider (tap + drag)
        ry = pause_row_y(my, mh, 6);
        if in_box(x, y, mx + 18, ry, mx + mw - 18, ry + bh) {
            g_mob.confirm_reset = 0;
            let tx1 = modal_slider_x1(mx, mw);
            let tx2 = modal_slider_x2(mx, mw);
            let tw = tx2 - tx1;
            var vr = st.view_chunk_radius;
            if x >= tx1 - 8 && tw > 0 {
                vr = clamp_i(1 + ((x - tx1) * 3) / tw, 1, 3);
            } else {
                vr = (clamp_i(vr, 1, 3) % 3) + 1;
            }
            if vr != st.view_chunk_radius {
                st.view_chunk_radius = vr;
                st.autosave_dirty = 1;
                load_current_chunk_shifted(0, 0, 0);
                g_mob.inw_force = 1;
                var nv: i32 = 0;
                var ci: i32 = 0;
                while ci < MAX_NEIGHBORS {
                    if st.neighbor_valid[ci] != 0 { nv = nv + 1; }
                    ci = ci + 1;
                }
                g_mob.sync_force = 1;
                var mb: u8[160] = [0; 160];
                var ml: i32     = 0;
                buf_str(mb, ml, "VIEW DIST: ");
                buf_int(mb, ml, vr);
                buf_str(mb, ml, " CHUNKS (");
                buf_int(mb, ml, nv);
                buf_str(mb, ml, " LOADED)");
                mb[ml] = 0;
                set_status_msg(mb[0..ml], 1600);
            }
            fbw_sound_fx(SFX_CLICK);
            return;
        }

        ry = pause_row_y(my, mh, 7);
        if y >= ry && y <= ry + bh {
            g_mob.confirm_reset = 0;
            if st.run_active != 0 {
                if in_box(x, y, mx + 18, ry, mx + 18 + rw2, ry + bh) {
                    g_mob.map_page = 0;
                    st.screen = SCREEN_RUN_MAP;
                } else if in_box(x, y, mx + 24 + rw2, ry, mx + mw - 18, ry + bh) {
                    run_request_abandon();
                }
            } else {
                let w4 = (mw - 51) / 4;
                let q1 = mx + 18;
                let q2 = q1 + w4 + 5;
                let q3 = q2 + w4 + 5;
                let q4 = q3 + w4 + 5;
                if in_box(x, y, q1, ry, q1 + w4, ry + bh) {
                    g_mob.edit_sel = CTRL_FIRE;
                    g_mob.edit_drag_pid = -1;
                    st.screen = SCREEN_EDIT_UI;
                    fbw_sound_fx(SFX_CLICK);
                } else if in_box(x, y, q2, ry, q2 + w4, ry + bh) {
                    g_mob.map_page = 0;
                    st.screen = SCREEN_RUN_MAP;
                    fbw_sound_fx(SFX_CLICK);
                } else if in_box(x, y, q3, ry, q3 + w4, ry + bh) {
                    init_new_game();
                    fbw_mobile_save_now();
                    st.screen = SCREEN_PLAY;
                    g_mob.sync_force = 1;
                } else if in_box(x, y, q4, ry, mx + mw - 18, ry + bh) {
                    mobile_start_new_run();
                }
            }
            return;
        }

        ry = pause_row_y(my, mh, 8);
        if y >= ry && y <= ry + bh {
            if in_box(x, y, mx + 18, ry, mx + 18 + rw2, ry + bh) {
                if g_mob.confirm_reset == 0 {
                    g_mob.confirm_reset = 1;
                    fbw_sound_fx(SFX_CLICK);
                    set_status_msg("Tap CONFIRM RESET again to wipe save & reset controls!", 2200);
                } else {
                    fbw_reset_save();
                    fbw_sound_fx(SFX_WARP);
                }
                return;
            }
            if in_box(x, y, mx + 24 + rw2, ry, mx + mw - 18, ry + bh) {
                g_mob.confirm_reset = 0;
                fbw_mobile_save_now();
                g_mob.want_exit_to_calc = 1;
                return;
            }
        }
    }
}

fn recompute_held_flags() {
    g_mob.hold_up = 0;
    g_mob.hold_dn = 0;
    g_mob.hold_fire = 0;
    g_mob.hold_roll_l = 0;
    g_mob.hold_roll_r = 0;
    g_mob.stick_dx = 0.0;
    g_mob.stick_dy = 0.0;

    let l = &g_mob.lay;
    var i: i32 = 0;
    while i < MAX_POINTERS {
        if g_mob.ptrs[i].active != 0 {
            let role = g_mob.ptrs[i].role;
            if role == ACT_UP { g_mob.hold_up = 1; }
            else if role == ACT_DOWN { g_mob.hold_dn = 1; }
            else if role == ACT_FIRE { g_mob.hold_fire = 1; }
            else if role == ACT_ROLL_L { g_mob.hold_roll_l = 1; }
            else if role == ACT_ROLL_R { g_mob.hold_roll_r = 1; }
            else if role == ACT_STICK {
                var dx = (g_mob.ptrs[i].cur_x - l.stick_cx) as f64;
                var dy = (g_mob.ptrs[i].cur_y - l.stick_cy) as f64;
                let r = if l.stick_r > 1 { l.stick_r as f64 } else { 100.0 };
                dx = fclamp(dx / r, -1.0, 1.0);
                dy = fclamp(dy / r, -1.0, 1.0);
                g_mob.stick_dx = dx;
                g_mob.stick_dy = dy;
            }
        }
        i = i + 1;
    }
}

fn handle_top_bar_tap(x: i32, y: i32) -> bool {
    let st = core();
    let l = &g_mob.lay;
    if y > l.top_h { return false; }

    let btn_w = clamp_i(l.w / 15, 56, 86);
    let gap: i32 = 5;
    var bx = l.w - 10 - btn_w;

    if x >= bx && x <= bx + btn_w {
        g_mob.confirm_reset = 0;
        if st.screen == SCREEN_PAUSE {
            st.screen = SCREEN_PLAY;
        } else {
            fbw_mobile_save_now();
            st.screen = SCREEN_PAUSE;
        }
        return true;
    }
    bx = bx - btn_w - gap;
    if x >= bx && x <= bx + btn_w {
        st.screen = if st.screen >= SCREEN_INFO_F1 && st.screen <= SCREEN_INFO_F5 { SCREEN_PLAY } else { SCREEN_INFO_F4 };
        return true;
    }
    bx = bx - btn_w - gap;
    if x >= bx && x <= bx + btn_w {
        drop_marker(0);
        drain_pending_sfx();
        return true;
    }
    bx = bx - btn_w - gap;
    if x >= bx && x <= bx + btn_w {
        // Flight-mode toggles are play controls, not run mutators; allow them
        // during runs just like in freeplay.
        st.true_up = if st.true_up != 0 { 0 } else { 1 };
        st.autosave_dirty = 1;
        set_status_msg(if st.true_up != 0 { "True Up ON" } else { "Free 3D Roll ON" }, 1100);
        return true;
    }
    bx = bx - btn_w - gap;
    if x >= bx && x <= bx + btn_w {
        st.rocket_mode = if st.rocket_mode != 0 { 0 } else { 1 };
        st.autosave_dirty = 1;
        set_status_msg(if st.rocket_mode != 0 { "Rocket Mode ON" } else { "Rocket Mode OFF" }, 1100);
        return true;
    }
    bx = bx - btn_w - gap;
    if x >= bx && x <= bx + btn_w {
        st.show_minimap = if st.show_minimap != 0 { 0 } else { 1 };
        st.autosave_dirty = 1;
        return true;
    }
    bx = bx - btn_w - gap;
    if x >= bx && x <= bx + btn_w {
        if st.screen == SCREEN_META { st.screen = SCREEN_PLAY; }
        else { st.screen = SCREEN_META; }
        return true;
    }
    return true;
}

fn ctrl_center_from_layout(l: MobileLayout&, id: i32, cx_out: i32&, cy_out: i32&) {
    if id == CTRL_STICK { cx_out = l.stick_cx; cy_out = l.stick_cy; }
    else if id == CTRL_FIRE { cx_out = (l.fire_x1 + l.fire_x2) / 2; cy_out = (l.fire_y1 + l.fire_y2) / 2; }
    else if id == CTRL_ALT { cx_out = (l.alt_x1 + l.alt_x2) / 2;    cy_out = (l.alt_y1 + l.alt_y2) / 2; }
    else if id == CTRL_USE { cx_out = (l.use_x1 + l.use_x2) / 2;    cy_out = (l.use_y1 + l.use_y2) / 2; }
    else if id == CTRL_SHRK { cx_out = (l.shk_x1 + l.shk_x2) / 2;   cy_out = (l.shk_y1 + l.shk_y2) / 2; }
    else if id == CTRL_GROW { cx_out = (l.grw_x1 + l.grw_x2) / 2;   cy_out = (l.grw_y1 + l.grw_y2) / 2; }
    else if id == CTRL_TK { cx_out = (l.tk_x1 + l.tk_x2) / 2;       cy_out = (l.tk_y1 + l.tk_y2) / 2; }
    else if id == CTRL_UP { cx_out = (l.up_x1 + l.up_x2) / 2;       cy_out = (l.up_y1 + l.up_y2) / 2; }
    else if id == CTRL_DN { cx_out = (l.dn_x1 + l.dn_x2) / 2;       cy_out = (l.dn_y1 + l.dn_y2) / 2; }
    else if id == CTRL_BRK { cx_out = (l.brk_x1 + l.brk_x2) / 2;    cy_out = (l.brk_y1 + l.brk_y2) / 2; }
    else if id == CTRL_RL { cx_out = (l.rl_x1 + l.rl_x2) / 2;       cy_out = (l.rl_y1 + l.rl_y2) / 2; }
    else if id == CTRL_RR { cx_out = (l.rr_x1 + l.rr_x2) / 2;       cy_out = (l.rr_y1 + l.rr_y2) / 2; }
}

fn hit_test_control(l: MobileLayout&, x: i32, y: i32) -> i32 {
    if in_box(x, y, l.fire_x1, l.fire_y1, l.fire_x2, l.fire_y2) { return CTRL_FIRE; }
    if in_box(x, y, l.alt_x1, l.alt_y1, l.alt_x2, l.alt_y2) { return CTRL_ALT; }
    if in_box(x, y, l.use_x1, l.use_y1, l.use_x2, l.use_y2) { return CTRL_USE; }
    if in_box(x, y, l.shk_x1, l.shk_y1, l.shk_x2, l.shk_y2) { return CTRL_SHRK; }
    if in_box(x, y, l.grw_x1, l.grw_y1, l.grw_x2, l.grw_y2) { return CTRL_GROW; }
    if in_box(x, y, l.tk_x1, l.tk_y1, l.tk_x2, l.tk_y2) { return CTRL_TK; }
    if in_box(x, y, l.up_x1, l.up_y1, l.up_x2, l.up_y2) { return CTRL_UP; }
    if in_box(x, y, l.dn_x1, l.dn_y1, l.dn_x2, l.dn_y2) { return CTRL_DN; }
    if in_box(x, y, l.brk_x1, l.brk_y1, l.brk_x2, l.brk_y2) { return CTRL_BRK; }
    if in_box(x, y, l.rl_x1, l.rl_y1, l.rl_x2, l.rl_y2) { return CTRL_RL; }
    if in_box(x, y, l.rr_x1, l.rr_y1, l.rr_x2, l.rr_y2) { return CTRL_RR; }
    if in_box(x, y, l.stick_cx - l.stick_r, l.stick_cy - l.stick_r,
                    l.stick_cx + l.stick_r, l.stick_cy + l.stick_r) { return CTRL_STICK; }
    return -1;
}

fn handle_edit_ui_pointer(x: i32, y: i32, pid: i32, ev_type: i32) {
    let st = core();
    let l = &g_mob.lay;
    if ev_type == PTR_DOWN {
        if y <= l.top_h {
            let bw_sm = clamp_i(l.w / 18, 44, 62);
            let bw_md = clamp_i(l.w / 14, 56, 78);
            let bw_sv = clamp_i(l.w / 10, 80, 112);
            let gap: i32 = 5;
            var bx = l.w - 8 - bw_sv;
            if x >= bx && x <= bx + bw_sv {
                let _ = fbw_save_game();
                g_mob.edit_drag_pid = -1;
                st.screen = SCREEN_PLAY;
                fbw_sound_fx(SFX_PICKUP);
                set_status_msg("Controls & progress saved!", 1600);
                return;
            }
            bx = bx - bw_md - gap;
            if x >= bx && x <= bx + bw_md {
                reset_default_controls();
                g_mob.lay = compute_mobile_layout(l.w, l.h);
                st.autosave_dirty = 1;
                fbw_sound_fx(SFX_CLICK);
                set_status_msg("Controls reset to default!", 1400);
                return;
            }
            bx = bx - bw_md - gap;
            if x >= bx && x <= bx + bw_md {
                var i: i32 = 0;
                while i < NUM_CTRLS {
                    g_mob.ctrl_scale[i] = clamp_i(g_mob.ctrl_scale[i] + 10, 50, 220);
                    i = i + 1;
                }
                g_mob.lay = compute_mobile_layout(l.w, l.h);
                st.autosave_dirty = 1;
                fbw_sound_fx(SFX_CLICK);
                return;
            }
            bx = bx - bw_md - gap;
            if x >= bx && x <= bx + bw_md {
                var i: i32 = 0;
                while i < NUM_CTRLS {
                    g_mob.ctrl_scale[i] = clamp_i(g_mob.ctrl_scale[i] - 10, 50, 220);
                    i = i + 1;
                }
                g_mob.lay = compute_mobile_layout(l.w, l.h);
                st.autosave_dirty = 1;
                fbw_sound_fx(SFX_CLICK);
                return;
            }
            bx = bx - bw_sm - gap;
            if x >= bx && x <= bx + bw_sm {
                let sel = g_mob.edit_sel;
                if sel >= 0 && sel < NUM_CTRLS {
                    g_mob.ctrl_scale[sel] = clamp_i(g_mob.ctrl_scale[sel] + 10, 50, 220);
                    g_mob.lay = compute_mobile_layout(l.w, l.h);
                    st.autosave_dirty = 1;
                    fbw_sound_fx(SFX_CLICK);
                } else {
                    set_status_msg("Tap any control first!", 1200);
                }
                return;
            }
            bx = bx - bw_sm - gap;
            if x >= bx && x <= bx + bw_sm {
                let sel = g_mob.edit_sel;
                if sel >= 0 && sel < NUM_CTRLS {
                    g_mob.ctrl_scale[sel] = clamp_i(g_mob.ctrl_scale[sel] - 10, 50, 220);
                    g_mob.lay = compute_mobile_layout(l.w, l.h);
                    st.autosave_dirty = 1;
                    fbw_sound_fx(SFX_CLICK);
                } else {
                    set_status_msg("Tap any control first!", 1200);
                }
                return;
            }
            return;
        }

        let hit = hit_test_control(g_mob.lay, x, y);
        if hit >= 0 {
            g_mob.edit_sel = hit;
            g_mob.edit_drag_pid = pid;
            var cx: i32 = x;
            var cy: i32 = y;
            ctrl_center_from_layout(g_mob.lay, hit, cx, cy);
            g_mob.edit_drag_dx = cx - x;
            g_mob.edit_drag_dy = cy - y;
            fbw_sound_fx(SFX_CLICK);
        }
        return;
    }

    if ev_type == PTR_MOVE {
        if g_mob.edit_drag_pid == pid && g_mob.edit_sel >= 0 && g_mob.edit_sel < NUM_CTRLS {
            let sel = g_mob.edit_sel;
            let tx = x + g_mob.edit_drag_dx;
            let ty = y + g_mob.edit_drag_dy;
            let dl = compute_default_layout(l.w, l.h);
            var def_cx: i32 = tx;
            var def_cy: i32 = ty;
            ctrl_center_from_layout(dl, sel, def_cx, def_cy);
            if l.w > 0 && l.h > 0 {
                g_mob.ctrl_ox[sel] = clamp_i(((tx - def_cx) * 1000) / l.w, -850, 850);
                g_mob.ctrl_oy[sel] = clamp_i(((ty - def_cy) * 1000) / l.h, -850, 850);
                g_mob.lay = compute_mobile_layout(l.w, l.h);
                st.autosave_dirty = 1;
            }
        }
        return;
    }

    if ev_type == PTR_UP {
        if g_mob.edit_drag_pid == pid {
            g_mob.edit_drag_pid = -1;
        }
    }
}

fn fbw_mobile_pointer(x: i32, y: i32, pid_in: i32, ev_type: i32) {
    let st = core();
    let pid = clamp_i(pid_in, 0, MAX_POINTERS - 1);
    let l = &g_mob.lay;

    if st.screen == SCREEN_EDIT_UI {
        handle_edit_ui_pointer(x, y, pid, ev_type);
        return;
    }

    if ev_type == PTR_DOWN {
        if st.screen != SCREEN_PLAY {
            g_mob.ptrs[pid].active = 1;
            g_mob.ptrs[pid].role = ACT_NONE;
            g_mob.ptrs[pid].cur_x = x;
            g_mob.ptrs[pid].cur_y = y;
            handle_modal_tap(x, y);
            drain_pending_sfx();
            return;
        }
        if handle_top_bar_tap(x, y) {
            drain_pending_sfx();
            return;
        }

        // Bottom 10-weapon strip + [MOD] mode button tap
        if y >= l.wep_y1 && y <= l.wep_y2 {
            let slot_w = wep_slot_w(l.w);
            let mod_x1 = wep_mod_x1(l.w);
            let mod_x2 = mod_x1 + wep_mod_w(l.w);
            if x >= mod_x1 && x <= mod_x2 {
                cycle_weapon_mode();
            } else if slot_w > 0 && x >= 14 && x < 14 + NUM_WEAPONS * slot_w {
                let wi = clamp_i((x - 14) / slot_w, 0, NUM_WEAPONS - 1);
                if st.wep_unlocked[wi] != 0 {
                    if st.weapon == wi {
                        cycle_weapon_mode();
                    } else {
                        st.weapon = wi;
                        fbw_sound_fx(SFX_CLICK);
                    }
                } else {
                    set_status_msg("Weapon locked! Find Weapon Module or Buy Station.", 1400);
                }
            }
            drain_pending_sfx();
            return;
        }

        var role = ACT_NONE;
        if in_box(x, y, l.fire_x1, l.fire_y1, l.fire_x2, l.fire_y2) {
            role = ACT_FIRE;
            fire_weapon(0);
        } else if in_box(x, y, l.alt_x1, l.alt_y1, l.alt_x2, l.alt_y2) {
            role = ACT_ALT;
            fire_weapon(1);
        } else if in_box(x, y, l.use_x1, l.use_y1, l.use_x2, l.use_y2) {
            role = ACT_USE;
            use_nearest();
        } else if in_box(x, y, l.shk_x1, l.shk_y1, l.shk_x2, l.shk_y2) {
            role = ACT_SHRINK;
            shrink_targeted_block();
        } else if in_box(x, y, l.grw_x1, l.grw_y1, l.grw_x2, l.grw_y2) {
            role = ACT_GROW;
            grow_in_place();
        } else if in_box(x, y, l.tk_x1, l.tk_y1, l.tk_x2, l.tk_y2) {
            role = ACT_TK;
            trigger_telekinesis();
        } else if in_box(x, y, l.up_x1, l.up_y1, l.up_x2, l.up_y2) {
            role = ACT_UP;
        } else if in_box(x, y, l.dn_x1, l.dn_y1, l.dn_x2, l.dn_y2) {
            role = ACT_DOWN;
        } else if in_box(x, y, l.brk_x1, l.brk_y1, l.brk_x2, l.brk_y2) {
            role = ACT_BRAKE;
            apply_brake();
        } else if in_box(x, y, l.rl_x1, l.rl_y1, l.rl_x2, l.rl_y2) {
            role = ACT_ROLL_L;
        } else if in_box(x, y, l.rr_x1, l.rr_y1, l.rr_x2, l.rr_y2) {
            role = ACT_ROLL_R;
        } else if in_box(x, y, l.stick_cx - l.stick_r - 24, l.stick_cy - l.stick_r - 24,
                         l.stick_cx + l.stick_r + 24, l.stick_cy + l.stick_r + 24) {
            role = ACT_STICK;
        } else {
            role = ACT_LOOK;
        }

        g_mob.ptrs[pid].active = 1;
        g_mob.ptrs[pid].role = role;
        g_mob.ptrs[pid].start_x = x;
        g_mob.ptrs[pid].start_y = y;
        g_mob.ptrs[pid].cur_x = x;
        g_mob.ptrs[pid].cur_y = y;
        g_mob.ptrs[pid].last_x = x;
        g_mob.ptrs[pid].last_y = y;
        drain_pending_sfx();
        recompute_held_flags();
    } else if ev_type == PTR_MOVE {
        if g_mob.ptrs[pid].active == 0 { return; }
        let dx = x - g_mob.ptrs[pid].last_x;
        let dy = y - g_mob.ptrs[pid].last_y;
        g_mob.ptrs[pid].last_x = x;
        g_mob.ptrs[pid].last_y = y;
        g_mob.ptrs[pid].cur_x = x;
        g_mob.ptrs[pid].cur_y = y;
        if st.screen == SCREEN_PAUSE {
            let mr = modal_rect(l.w, l.h);
            let bh = pause_block_h(mr.mh);
            let tx1 = modal_slider_x1(mr.mx, mr.mw);
            let tx2 = modal_slider_x2(mr.mx, mr.mw);
            let tw = tx2 - tx1;
            let lod_y = pause_row_y(mr.my, mr.mh, 5);
            let view_y = pause_row_y(mr.my, mr.mh, 6);
            if tw > 0 && x >= mr.mx + 18 && x <= mr.mx + mr.mw - 18 {
                if y >= lod_y && y <= lod_y + bh {
                    let lv = clamp_i(1 + ((x - tx1) * 7) / tw, 1, 7);
                    if lv != st.lod_dist_level {
                        st.lod_dist_level = lv;
                        st.autosave_dirty = 1;
                        g_mob.inw_force = 1;
                        fbw_gl_set_lod_config(st.disable_lod, st.lod_dist_level);
                    }
                } else if y >= view_y && y <= view_y + bh {
                    let vr = clamp_i(1 + ((x - tx1) * 3) / tw, 1, 3);
                    if vr != st.view_chunk_radius {
                        st.view_chunk_radius = vr;
                        st.autosave_dirty = 1;
                        load_current_chunk_shifted(0, 0, 0);
                        g_mob.inw_force = 1;
                    }
                }
            }
        } else if g_mob.ptrs[pid].role == ACT_LOOK && st.screen == SCREEN_PLAY {
            st.yaw = fbw_wrap_angle(st.yaw + (dx as f64) * 0.0042);
            st.pitch = fclamp(st.pitch - (dy as f64) * 0.0042, -1.35, 1.35);
            st.turning_ms = 120;
        } else if g_mob.ptrs[pid].role == ACT_STICK {
            recompute_held_flags();
        }
    } else if ev_type == PTR_UP {
        g_mob.ptrs[pid].active = 0;
        g_mob.ptrs[pid].role = ACT_NONE;
        recompute_held_flags();
    }
}
