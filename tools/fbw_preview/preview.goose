// preview.goose — Headless FBW preview entry points for the Termux host harness.
// Compiled together with the unmodified FBW Goose modules; NOT part of the app.

import fbw_core;
import fbw_mobile;

// Boot the game mode (initializes a fresh game when no save is provided).
export fn preview_enter() {
    fbw_mobile_enter();
}

// Advance simulation and issue GL + 2D draw calls.
export fn preview_tick(w: i32, h: i32) {
    fbw_mobile_tick_and_draw(w, h);
}

// Forward a touch/pointer event (ev_type: 0 up, 1 down, 2 move).
export fn preview_pointer(x: i32, y: i32, pid: i32, ev_type: i32) {
    fbw_mobile_pointer(x, y, pid, ev_type);
}

export fn preview_set_screen(screen: i32) {
    let st = core();
    st.screen = screen;
}

export fn preview_set_pose(px_mm: i32, py_mm: i32, pz_mm: i32, yaw_mrad: i32, pitch_mrad: i32, roll_mrad: i32) {
    let st = core();
    st.px = (px_mm as f64) / 1000.0;
    st.py = (py_mm as f64) / 1000.0;
    st.pz = (pz_mm as f64) / 1000.0;
    st.vx = 0.0;
    st.vy = 0.0;
    st.vz = 0.0;
    st.yaw = (yaw_mrad as f64) / 1000.0;
    st.pitch = (pitch_mrad as f64) / 1000.0;
    st.roll = (roll_mrad as f64) / 1000.0;
    st.yaw_vel = 0.0;
    st.pitch_vel = 0.0;
    st.turning_ms = 0;
    load_current_chunk();
}

export fn preview_set_angles(yaw_mrad: i32, pitch_mrad: i32, roll_mrad: i32) {
    let st = core();
    st.yaw = (yaw_mrad as f64) / 1000.0;
    st.pitch = (pitch_mrad as f64) / 1000.0;
    st.roll = (roll_mrad as f64) / 1000.0;
    st.yaw_vel = 0.0;
    st.pitch_vel = 0.0;
    st.turning_ms = 0;
}

// Optional debug/state switches:
// 0 true_up, 1 rocket_mode, 2 disable_lod, 3 genesis_mode, 4 show_minimap, 5 immovable?
export fn preview_set_flag(which: i32, value: i32) {
    let st = core();
    if which == 0 { st.true_up = if value != 0 { 1 } else { 0 }; }
    else if which == 1 { st.rocket_mode = if value != 0 { 1 } else { 0 }; }
    else if which == 2 { st.disable_lod = if value != 0 { 1 } else { 0 }; }
    else if which == 3 { st.genesis_mode = if value != 0 { 1 } else { 0 }; }
    else if which == 4 { st.show_minimap = if value != 0 { 1 } else { 0 }; }
    else if which == 5 { st.hp = value; }
}

export fn preview_get_screen() -> i32 { let st = core(); return st.screen; }
export fn preview_get_biome() -> i32 { return cur_biome(); }
export fn preview_get_depth() -> i32 { let st = core(); return st.depth; }
export fn preview_get_frame_bx() -> i32 { let st = core(); return get_frame(st.depth).bx; }
export fn preview_get_frame_by() -> i32 { let st = core(); return get_frame(st.depth).by; }
export fn preview_get_frame_bz() -> i32 { let st = core(); return get_frame(st.depth).bz; }
export fn preview_get_px_mm() -> i32 { let st = core(); return (st.px * 1000.0) as! i32; }
export fn preview_get_py_mm() -> i32 { let st = core(); return (st.py * 1000.0) as! i32; }
export fn preview_get_pz_mm() -> i32 { let st = core(); return (st.pz * 1000.0) as! i32; }
export fn preview_get_yaw_mrad() -> i32 { let st = core(); return (st.yaw * 1000.0) as! i32; }
export fn preview_get_pitch_mrad() -> i32 { let st = core(); return (st.pitch * 1000.0) as! i32; }
export fn preview_get_hp() -> i32 { let st = core(); return st.hp; }

// ---------------------------------------------------------------------------
// Deterministic debug/repro controls used by rewrite_* scenario scripts.
// These call the same simulation entry points as gameplay input; they do not
// change worldgen, save data, or gameplay rules.
// ---------------------------------------------------------------------------

// Grow/exit one scale level outward (same path as the red GROW ring).
export fn preview_debug_grow() {
    let st = core();
    st.ring_cd_ms = 0;
    st.msg_ms = 0;
    grow_in_place();
}

// Shrink into the block at (bx,by,bz) with block id blk (same path as rings).
export fn preview_debug_shrink(bx: i32, by: i32, bz: i32, blk: i32, steps: i32) {
    let st = core();
    st.ring_cd_ms = 0;
    st.msg_ms = 0;
    shrink_into_ex(bx, by, bz, blk as! u8, -1, if steps < 1 { 1 } else { steps }, st.px, st.py, st.pz);
}

// Jump directly to Outer Space (depth -1) frame cell (bx,by,bz) for repros.
export fn preview_debug_enter_space(bx: i32, by: i32, bz: i32) {
    let st = core();
    st.ring_cd_ms = 0;
    st.msg_ms = 0;
    st.depth = -1;
    if st.min_depth_reached > -1 { st.min_depth_reached = -1; }
    ensure_neg_frame_seed(-1);
    let f = get_frame(-1);
    set_frame(-1, ScaleFrame {
        bx: bx, by: by, bz: bz,
        biome: BIOME_SPACE, parent_block: BLK_YING_PLANET, seed: f.seed,
    });
    load_current_chunk();
}

// Cross a same-depth chunk boundary along axis (0=x,1=y,2=z), dir (+1/-1),
// by placing the player just inside the edge and calling the normal
// step_air_single_axis crossing path.
export fn preview_debug_cross(axis: i32, dir: i32) {
    let st = core();
    st.ring_cd_ms = 0;
    st.msg_ms = 0;
    let sdir: i32 = if dir < 0 { -1 } else { 1 };
    let old_px = st.px;
    let old_py = st.py;
    let old_pz = st.pz;
    // Stand just inside the boundary and step just past it, mirroring
    // move_player_vec's edge-crossing call to step_air_single_axis.
    if axis == 0 {
        st.px = if sdir > 0 { 15.90 } else { 0.10 };
    } else if axis == 1 {
        st.py = if sdir > 0 { 15.90 } else { 0.10 };
    } else {
        st.pz = if sdir > 0 { 15.90 } else { 0.10 };
    }
    let cx: f64 = st.px + (if axis == 0 { (sdir as f64) * 0.20 } else { 0.0 });
    let cy: f64 = st.py + (if axis == 1 { (sdir as f64) * 0.20 } else { 0.0 });
    let cz: f64 = st.pz + (if axis == 2 { (sdir as f64) * 0.20 } else { 0.0 });
    let ok = step_air_single_axis(axis, sdir, cx, cy, cz);
    if ok == 0 {
        // Blocked crossing: restore the pre-move position.
        st.px = old_px;
        st.py = old_py;
        st.pz = old_pz;
    }
}

// LOD/streaming matrix control: disable_lod (0/1), lod_dist_level (1..7),
// view_chunk_radius (1..3). Applies on the next tick's mobile sync.
export fn preview_debug_set_lod(disable_lod: i32, level: i32, radius: i32) {
    let st = core();
    let old_r = st.view_chunk_radius;
    st.disable_lod = if disable_lod != 0 { 1 } else { 0 };
    st.lod_dist_level = clamp_i(level, 1, 7);
    st.view_chunk_radius = clamp_i(radius, 1, 3);
    if st.view_chunk_radius != old_r {
        load_current_chunk();
    }
}

// Edit one block in the active chunk (increments chunk_rev so the renderer
// runs the normal incremental active-chunk + neighbor/inward remesh path).
export fn preview_debug_set_block(x: i32, y: i32, z: i32, blk: i32) {
    set_block(x, y, z, blk as! u8);
}
