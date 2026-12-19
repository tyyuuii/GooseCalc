// fbw_tests.goose — Pure-Goose headless regression tests for Fractal Block World.
//
// Dev-only: imports fbw_core directly (no FFI/GL), runs via tools/fbw_test/run_tests.sh.
// Keep tests deterministic: every section calls reset_game(<fixed seed>) and sets
// any additional RNG state explicitly.

import fbw_core;

// ---------------------------------------------------------------------------
// Tiny assertion framework
// ---------------------------------------------------------------------------
var g_checks: i32 = 0;
var g_fails: i32 = 0;
var g_sections: i32 = 0;
var g_section: const u8[:] = "(none)";

const TEST_SEED: u64 = 0x123456789ABCDEF0;
const TUTORIAL_SEED: u64 = 0x5841525F54555430;

fn section(name: const u8[:]) {
    g_section = name;
    g_sections = g_sections + 1;
    print("== ", name, " ==\n");
}

fn expect_true(label: const u8[:], cond: bool) -> bool {
    g_checks = g_checks + 1;
    if cond {
        return true;
    }
    g_fails = g_fails + 1;
    print("  FAIL [", g_section, "] ", label, "\n");
    return false;
}

fn expect_eq<T>(label: const u8[:], got: T, want: T) -> bool {
    g_checks = g_checks + 1;
    if got == want {
        return true;
    }
    g_fails = g_fails + 1;
    print("  FAIL [", g_section, "] ", label, ": got ", got, ", want ", want, "\n");
    return false;
}

// ---------------------------------------------------------------------------
// Shared fixture helpers
// ---------------------------------------------------------------------------
// init_new_game() intentionally leaves persistent/meta options and UI screen alone,
// so reset all of those explicitly to keep sections independent and deterministic.
fn reset_game(seed: u64) {
    st.screen = SCREEN_PLAY;
    st.genesis_mode = 0;
    st.shrink_any = 0;
    st.disable_lod = 0;
    st.lod_dist_level = 4;
    st.view_chunk_radius = 2;
    st.true_up = 1;
    st.rocket_mode = 0;
    st.icarus_mode = 0;
    st.mut_double_monsters = 0;
    st.mut_no_singleton = 0;
    st.mut_inf_markers = 0;
    st.show_chunk_grid = 0;
    st.arcade_best = 0;
    st.anim_ms = 0;
    st.tick_ms = 0;
    st.frame_cnt = 0;
    st.fps = 0;
    st.fps_last_ms = 0;
    st.rng = seed;
    init_new_game();
    st.screen = SCREEN_PLAY;
}

var saved_chunk: u8[CHUNK_VOL];

fn snapshot_blocks() {
    var i: i32 = 0;
    while i < CHUNK_VOL {
        saved_chunk[i] = st.blocks[i];
        i = i + 1;
    }
}

fn diff_saved_blocks() -> i32 {
    var diff: i32 = 0;
    var i: i32 = 0;
    while i < CHUNK_VOL {
        if saved_chunk[i] != st.blocks[i] {
            diff = diff + 1;
        }
        i = i + 1;
    }
    return diff;
}

fn count_active_entities() -> i32 {
    var cnt: i32 = 0;
    var i: i32 = 0;
    while i < MAX_ENTITIES {
        if st.entities[i].active != 0 { cnt = cnt + 1; }
        i = i + 1;
    }
    return cnt;
}

fn count_active_entities_of_kind(k: i32) -> i32 {
    var cnt: i32 = 0;
    var i: i32 = 0;
    while i < MAX_ENTITIES {
        if st.entities[i].active != 0 && st.entities[i].kind == k { cnt = cnt + 1; }
        i = i + 1;
    }
    return cnt;
}

fn count_active_shots() -> i32 {
    var cnt: i32 = 0;
    var i: i32 = 0;
    while i < MAX_SHOTS {
        if st.shots[i].active != 0 { cnt = cnt + 1; }
        i = i + 1;
    }
    return cnt;
}

fn first_active_shot() -> i32 {
    var i: i32 = 0;
    while i < MAX_SHOTS {
        if st.shots[i].active != 0 { return i; }
        i = i + 1;
    }
    return -1;
}

fn find_delta(seed: u64, bx: i32, by: i32, bz: i32) -> i32 {
    var i: i32 = 0;
    while i < MAX_DELTAS {
        if st.deltas[i].used != 0 &&
           st.deltas[i].seed == seed &&
           st.deltas[i].bx == bx &&
           st.deltas[i].by == by &&
           st.deltas[i].bz == bz {
            return i;
        }
        i = i + 1;
    }
    return -1;
}

fn count_used_deltas() -> i32 {
    var cnt: i32 = 0;
    var i: i32 = 0;
    while i < MAX_DELTAS {
        if st.deltas[i].used != 0 { cnt = cnt + 1; }
        i = i + 1;
    }
    return cnt;
}

fn base_ammo_cap(w: i32) -> i32 {
    if w == WEP_PLASMA { return 40; }
    if w == WEP_CANNON { return 100; }
    if w == WEP_LASER { return 32; }
    if w == WEP_ROCKET { return 20; }
    if w == WEP_HOMING { return 200; }
    if w == WEP_MINIGUN { return 48; }
    if w == WEP_RAILGUN { return 48; }
    if w == WEP_EMP { return 2; }
    if w == WEP_NUKE { return 1; }
    if w == WEP_DARKHOLE { return 1; }
    return 0;
}

fn ammo_cap_after_one_upgrade(w: i32) -> i32 {
    if w == WEP_PLASMA { return 50; }
    if w == WEP_CANNON { return 105; }
    if w == WEP_LASER { return 40; }
    if w == WEP_ROCKET { return 24; }
    if w == WEP_HOMING { return 210; }
    if w == WEP_MINIGUN { return 60; }
    if w == WEP_RAILGUN { return 60; }
    if w == WEP_EMP { return 3; }
    if w == WEP_NUKE { return 2; }
    if w == WEP_DARKHOLE { return 2; }
    return 0;
}

// ---------------------------------------------------------------------------
// Baseline regression tests
// ---------------------------------------------------------------------------
fn test_init_new_game() {
    section("init_new_game baseline");
    reset_game(TEST_SEED);

    expect_eq("depth", st.depth, 0);
    expect_eq("biome", cur_biome(), BIOME_TUTORIAL);
    let f0 = get_frame(0);
    expect_eq("frame0 bx", f0.bx, 8);
    expect_eq("frame0 by", f0.by, 7);
    expect_eq("frame0 bz", f0.bz, 8);
    expect_eq("frame0 seed", f0.seed, TUTORIAL_SEED);
    expect_eq("cur_seed", cur_seed(), TUTORIAL_SEED);
    expect_eq("cur_parent_block", cur_parent_block(), BLK_YING_PLANET);

    expect_eq("hp", st.hp, 100);
    expect_eq("max_hp", st.max_hp, 100);
    expect_eq("hp_regen", st.hp_regen, 0);
    expect_eq("shields", st.shields, 25);
    expect_eq("max_shields", st.max_shields, 25);
    expect_eq("armor", st.armor, 0);
    expect_eq("max_armor", st.max_armor, 1000);
    expect_eq("gold", st.gold, 40);
    expect_eq("level", st.level, 1);
    expect_eq("xp", st.xp, 0);
    expect_eq("deaths", st.deaths, 0);
    expect_eq("kills", st.kills, 0);
    expect_eq("keys", st.keys, 0);
    expect_eq("trophies", st.trophies, 1);
    expect_eq("trophy_mask", st.trophy_mask, 1);
    expect_eq("play_ms", st.play_ms, 0);

    expect_eq("active weapon", st.weapon, WEP_PLASMA);
    expect_eq("dmg_lvl", st.dmg_lvl, 1);
    expect_eq("rof_lvl", st.rof_lvl, 1);
    expect_eq("spd_lvl", st.spd_lvl, 1);
    expect_eq("ammo_cap_lvl", st.ammo_cap_lvl, 1);

    expect_eq("plasma unlocked", st.wep_unlocked[WEP_PLASMA], 1);
    var wi: i32 = 1;
    while wi < NUM_WEAPONS {
        expect_eq("other weapon locked", st.wep_unlocked[wi], 0);
        wi = wi + 1;
    }

    expect_eq("plasma max ammo", st.max_ammo[WEP_PLASMA], 40);
    expect_eq("plasma ammo", st.ammo[WEP_PLASMA], 40);
    expect_eq("plasma ammo full", st.ammo[WEP_PLASMA], st.max_ammo[WEP_PLASMA]);

    // All 10 weapon arrays sanity + other weapons start empty.
    wi = 0;
    while wi < NUM_WEAPONS {
        expect_eq("max_ammo base cap", st.max_ammo[wi], base_ammo_cap(wi));
        expect_true("max_ammo positive", st.max_ammo[wi] > 0);
        expect_true("ammo within cap", st.ammo[wi] >= 0 && st.ammo[wi] <= st.max_ammo[wi]);
        expect_true("mode_max positive", st.wep_mode_max[wi] > 0);
        expect_true("mode within mode_max", st.wep_mode[wi] >= 0 && st.wep_mode[wi] < st.wep_mode_max[wi]);
        expect_eq("wep_mode reset", st.wep_mode[wi], 0);
        expect_eq("wep_dmg_lvl reset", st.wep_dmg_lvl[wi], 0);
        expect_eq("wep_rof_lvl reset", st.wep_rof_lvl[wi], 0);
        expect_eq("wep_cap_lvl reset", st.wep_cap_lvl[wi], 0);
        expect_eq("wep_vel_lvl reset", st.wep_vel_lvl[wi], 0);
        if wi != WEP_PLASMA {
            expect_eq("other ammo empty", st.ammo[wi], 0);
        }
        wi = wi + 1;
    }
}

fn test_determinism() {
    section("determinism");
    reset_game(TEST_SEED);
    let biome_a = cur_biome();
    let seed_a = cur_seed();
    let rng_a = st.rng;
    let ents_a = count_active_entities();
    snapshot_blocks();

    // Named tutorial block samples from the generated tutorial chunk.
    expect_eq("sample black cube", get_block(8, 2, 9), BLK_BLACK_CUBE);
    expect_eq("sample black cube top", get_block(8, 3, 9), BLK_BLACK_CUBE);
    expect_eq("sample crate", get_block(6, 2, 9), BLK_CRATE);
    expect_eq("sample hp upgrade", get_block(2, 5, 2), BLK_UPG_HP);
    expect_eq("sample white flower", get_block(13, 4, 9), BLK_WHITE_FLOWER);
    expect_eq("sample buy station", get_block(10, 2, 7), BLK_BUY_STATION);
    expect_eq("sample dirt floor", get_block(0, 0, 0), BLK_DIRT);
    expect_eq("sample grass", get_block(0, 1, 0), BLK_GRASS);
    expect_eq("sample interior air", get_block(8, 2, 5), BLK_AIR);

    reset_game(TEST_SEED);
    expect_eq("biome deterministic", cur_biome(), biome_a);
    expect_eq("seed deterministic", cur_seed(), seed_a);
    expect_eq("rng deterministic", st.rng, rng_a);
    expect_eq("entity count deterministic", count_active_entities(), ents_a);
    expect_eq("full chunk blocks deterministic", diff_saved_blocks(), 0);
    // Frame seed is fixed (the tutorial identity seed).
    expect_eq("tutorial identity seed", cur_seed(), TUTORIAL_SEED);

    // An explicit RNG reset must reproduce the same post-init RNG state.
    st.rng = TEST_SEED;
    init_new_game();
    expect_eq("explicit rng reset deterministic", st.rng, rng_a);
}

fn test_xp_and_gold() {
    section("xp and gold");
    reset_game(TEST_SEED);

    expect_eq("xp_to_next(1)", xp_to_next(1), 100);
    expect_eq("xp_to_next(2)", xp_to_next(2), 140);
    expect_eq("xp_to_next(5)", xp_to_next(5), 260);
    expect_eq("xp_to_next(500)", xp_to_next(500), 20060);

    award_xp(0);
    award_xp(-25);
    expect_eq("non-positive xp ignored xp", st.xp, 0);
    expect_eq("non-positive xp ignored level", st.level, 1);
    expect_eq("non-positive xp ignored score", st.score_xp, 0);

    award_xp(99);
    expect_eq("99 xp level", st.level, 1);
    expect_eq("99 xp xp", st.xp, 99);
    expect_eq("99 xp score", st.score_xp, 99);
    expect_eq("99 xp max_hp unchanged", st.max_hp, 100);

    award_xp(1);
    expect_eq("level up level", st.level, 2);
    expect_eq("level up xp remainder", st.xp, 0);
    expect_eq("level up score_xp", st.score_xp, 100);
    expect_eq("level up max_hp", st.max_hp, 120);
    expect_eq("level up hp_regen", st.hp_regen, 1);
    expect_eq("level up dmg_lvl", st.dmg_lvl, 2);
    expect_eq("level up hp full", st.hp, 120);
    expect_eq("level up max_shields", st.max_shields, 30);
    expect_eq("level up shields full", st.shields, 30);
    expect_eq("level up sfx", st.pending_sfx, SFX_LEVEL_UP);

    // Multi-level award: 100 (lvl1->2) + 140 (lvl2->3) = 240, leaves 10.
    reset_game(TEST_SEED);
    award_xp(250);
    expect_eq("multi level", st.level, 3);
    expect_eq("multi xp remainder", st.xp, 10);
    expect_eq("multi max_hp", st.max_hp, 140);
    expect_eq("multi hp_regen", st.hp_regen, 2);
    expect_eq("multi dmg_lvl", st.dmg_lvl, 3);
    expect_eq("multi max_shields", st.max_shields, 35);
    expect_eq("multi score_xp", st.score_xp, 250);

    // Level cap at 500.
    reset_game(TEST_SEED);
    st.level = 499;
    st.xp = 0;
    award_xp(20020);
    expect_eq("cap level", st.level, 500);
    expect_eq("cap xp", st.xp, 0);
    expect_eq("cap max_hp", st.max_hp, 120);
    expect_eq("cap hp_regen", st.hp_regen, 1);
    let score_before = st.score_xp;
    award_xp(500);
    expect_eq("post-cap level", st.level, 500);
    expect_eq("post-cap xp", st.xp, 0);
    expect_eq("post-cap score_xp grows", st.score_xp, score_before + 500);

    // Gold clamping.
    reset_game(TEST_SEED);
    expect_eq("initial gold", st.gold, 40);
    add_gold(5);
    expect_eq("add_gold positive", st.gold, 45);
    add_gold(-1000);
    expect_eq("add_gold clamps low", st.gold, 0);
    add_gold(MAX_GOLD + 500000);
    expect_eq("add_gold clamps high", st.gold, MAX_GOLD);
    add_gold(50);
    expect_eq("add_gold stays at max", st.gold, MAX_GOLD);
    add_gold(-2000000);
    expect_eq("add_gold clamps low from max", st.gold, 0);
}

fn test_break_and_deltas() {
    section("break_block_at and block deltas");
    reset_game(TEST_SEED);
    let sd = cur_seed();

    // Place and break a destructible crate.
    set_block(3, 3, 3, BLK_CRATE);
    expect_eq("placed crate", get_block(3, 3, 3), BLK_CRATE);
    expect_eq("no delta before break", count_used_deltas(), 0);
    break_block_at(3, 3, 3);
    expect_eq("crate becomes air", get_block(3, 3, 3), BLK_AIR);
    let di = find_delta(sd, 3, 3, 3);
    expect_true("crate delta recorded", di >= 0);
    if di >= 0 {
        expect_eq("crate delta blk", st.deltas[di].blk, BLK_AIR);
        expect_eq("crate delta seed", st.deltas[di].seed, sd);
        expect_eq("crate delta x", st.deltas[di].bx, 3);
        expect_eq("crate delta y", st.deltas[di].by, 3);
        expect_eq("crate delta z", st.deltas[di].bz, 3);
    }
    expect_eq("delta head advanced", st.delta_head, 1);
    expect_eq("crate score xp", st.score_xp, 20);
    expect_eq("crate drops gold", count_active_entities_of_kind(ENT_GOLD), 2);
    expect_eq("crate drops ammo", count_active_entities_of_kind(ENT_AMMO), 1);
    expect_eq("crate sfx", st.pending_sfx, SFX_EXPLODE);

    // Non-destructible block: no change, no delta.
    set_block(1, 1, 1, BLK_STONE);
    let deltas_before = count_used_deltas();
    let head_before = st.delta_head;
    break_block_at(1, 1, 1);
    expect_eq("stone not broken", get_block(1, 1, 1), BLK_STONE);
    expect_eq("stone no new delta", count_used_deltas(), deltas_before);
    expect_eq("stone delta head unchanged", st.delta_head, head_before);

    // Gold ore breaks into +15 gold and a delta.
    let gold_before = st.gold;
    set_block(4, 3, 3, BLK_GOLD_ORE);
    break_block_at(4, 3, 3);
    expect_eq("gold ore becomes air", get_block(4, 3, 3), BLK_AIR);
    expect_eq("gold ore added gold", st.gold, gold_before + 15);
    expect_true("gold ore delta recorded", find_delta(sd, 4, 3, 3) >= 0);
    expect_eq("gold ore score xp", st.score_xp, 50);
}

fn test_upgrade_blocks() {
    section("collect_upgrade_block");
    reset_game(TEST_SEED);
    let sd = cur_seed();

    // BLK_UPG_HP: +20 max_hp, full heal, derived shield cap.
    st.hp = 50;
    st.shields = 0;
    set_block(1, 2, 3, BLK_UPG_HP);
    collect_upgrade_block(1, 2, 3, BLK_UPG_HP);
    expect_eq("hp upgrade block air", get_block(1, 2, 3), BLK_AIR);
    expect_eq("hp upgrade max_hp", st.max_hp, 120);
    expect_eq("hp upgrade hp full", st.hp, 120);
    expect_eq("hp upgrade max_shields", st.max_shields, 30);
    expect_eq("hp upgrade shields full", st.shields, 30);
    expect_eq("hp upgrade max_armor", st.max_armor, 1200);
    expect_eq("hp upgrade score xp", st.score_xp, 50);
    let di = find_delta(sd, 1, 2, 3);
    expect_true("hp upgrade delta recorded", di >= 0);
    if di >= 0 {
        expect_eq("hp upgrade delta blk", st.deltas[di].blk, BLK_AIR);
    }

    // BLK_UPG_DMG: +1 global dmg_lvl and +1 active weapon dmg level at depth 0.
    reset_game(TEST_SEED);
    expect_eq("dmg before", st.dmg_lvl, 1);
    set_block(2, 2, 3, BLK_UPG_DMG);
    collect_upgrade_block(2, 2, 3, BLK_UPG_DMG);
    expect_eq("dmg upgrade block air", get_block(2, 2, 3), BLK_AIR);
    expect_eq("dmg upgrade dmg_lvl", st.dmg_lvl, 2);
    expect_eq("dmg upgrade active wep dmg", st.wep_dmg_lvl[WEP_PLASMA], 1);
    expect_eq("dmg upgrade other wep dmg", st.wep_dmg_lvl[WEP_CANNON], 0);
    expect_eq("dmg upgrade score xp", st.score_xp, 50);
    expect_true("dmg upgrade delta recorded", find_delta(cur_seed(), 2, 2, 3) >= 0);

    // BLK_UPG_AMMO: cap level grows, all caps increase, plasma refills.
    reset_game(TEST_SEED);
    st.ammo[WEP_PLASMA] = 10;
    set_block(3, 2, 3, BLK_UPG_AMMO);
    collect_upgrade_block(3, 2, 3, BLK_UPG_AMMO);
    expect_eq("ammo upgrade block air", get_block(3, 2, 3), BLK_AIR);
    expect_eq("ammo upgrade ammo_cap_lvl", st.ammo_cap_lvl, 2);
    expect_eq("ammo upgrade plasma_regen_lvl", st.plasma_regen_lvl, 1);
    var wi: i32 = 0;
    while wi < NUM_WEAPONS {
        expect_eq("ammo upgrade cap", st.max_ammo[wi], ammo_cap_after_one_upgrade(wi));
        wi = wi + 1;
    }
    expect_eq("ammo upgrade plasma refilled", st.ammo[WEP_PLASMA], 50);
    expect_eq("ammo upgrade score xp", st.score_xp, 50);
    expect_true("ammo upgrade delta recorded", find_delta(cur_seed(), 3, 2, 3) >= 0);
}

fn test_damage_player() {
    section("damage_player");

    // Shield absorbs damage first.
    reset_game(TEST_SEED);
    damage_player(10);
    expect_eq("shield soak shields", st.shields, 15);
    expect_eq("shield soak hp", st.hp, 100);
    expect_eq("shield soak armor", st.armor, 0);
    expect_eq("hurt flash set", st.flash_ms, 180);

    // Overflow past shield: without armor all remaining damage reaches health
    // (armor would absorb up to the 75% share, tested below).
    reset_game(TEST_SEED);
    damage_player(45);
    // 25 soaked by shields, 20 remains: to_health=(20+3)/4=5, to_armor=15, no armor -> hp 80.
    expect_eq("shield overflow shields", st.shields, 0);
    expect_eq("shield overflow hp", st.hp, 80);

    // Armor absorbs the 75% share.
    reset_game(TEST_SEED);
    st.shields = 0;
    st.armor = 100;
    damage_player(20);
    expect_eq("armor split armor", st.armor, 85);
    expect_eq("armor split hp", st.hp, 95);

    // Damage is ignored outside SCREEN_PLAY.
    reset_game(TEST_SEED);
    st.screen = SCREEN_TITLE;
    damage_player(50);
    expect_eq("title screen hp unchanged", st.hp, 100);
    expect_eq("title screen shields unchanged", st.shields, 25);
    st.screen = SCREEN_PLAY;

    // Normal death: -30 gold, deaths+1, armor/ammo cleared, respawn at tutorial.
    reset_game(TEST_SEED);
    st.armor = 250;
    st.gold = 100;
    st.ammo[WEP_CANNON] = 10;
    st.wep_unlocked[WEP_CANNON] = 1;
    st.markers[0].used = 1;
    st.active_marker = 0;
    damage_player(1000);
    expect_eq("death deaths", st.deaths, 1);
    expect_eq("death gold penalty", st.gold, 70);
    expect_eq("death armor cleared", st.armor, 0);
    expect_eq("death hp restored", st.hp, st.max_hp);
    expect_eq("death shields restored", st.shields, st.max_shields);
    expect_eq("death depth tutorial", st.depth, 0);
    expect_eq("death biome tutorial", cur_biome(), BIOME_TUTORIAL);
    expect_eq("death seed tutorial", cur_seed(), TUTORIAL_SEED);
    expect_eq("death px", st.px, 8.5);
    expect_eq("death py", st.py, 3.2);
    expect_eq("death pz", st.pz, 5.2);
    expect_eq("death plasma refilled", st.ammo[WEP_PLASMA], st.max_ammo[WEP_PLASMA]);
    expect_eq("death other ammo cleared", st.ammo[WEP_CANNON], 0);
    expect_eq("death keeps weapon unlock", st.wep_unlocked[WEP_CANNON], 1);
    expect_eq("death clears short marker", st.markers[0].used, 0);
    expect_eq("death resets active marker", st.active_marker, -1);

    // Gold below penalty clamps to zero.
    reset_game(TEST_SEED);
    st.gold = 10;
    damage_player(1000);
    expect_eq("death low gold clamped", st.gold, 0);
    expect_eq("death low gold deaths", st.deaths, 1);

    // Icarus mode: full run reset, mutators/meta preserved.
    reset_game(TEST_SEED);
    st.icarus_mode = 1;
    st.show_chunk_grid = 2;
    st.mut_double_monsters = 1;
    st.mut_no_singleton = 1;
    st.mut_inf_markers = 1;
    st.arcade_best = 77;
    award_xp(150);
    add_gold(460);
    st.deaths = 4;
    expect_eq("icarus setup level", st.level, 2);
    expect_eq("icarus setup gold", st.gold, 500);
    damage_player(1000);
    expect_eq("icarus gold reset", st.gold, 40);
    expect_eq("icarus level reset", st.level, 1);
    expect_eq("icarus max_hp reset", st.max_hp, 100);
    expect_eq("icarus hp reset", st.hp, 100);
    expect_eq("icarus xp reset", st.xp, 0);
    expect_eq("icarus armor reset", st.armor, 0);
    expect_eq("icarus deaths set to 1", st.deaths, 1);
    expect_eq("icarus depth reset", st.depth, 0);
    expect_eq("icarus biome tutorial", cur_biome(), BIOME_TUTORIAL);
    expect_eq("icarus mode preserved", st.icarus_mode, 1);
    expect_eq("icarus chunk grid preserved", st.show_chunk_grid, 2);
    expect_eq("icarus double monsters preserved", st.mut_double_monsters, 1);
    expect_eq("icarus no singleton preserved", st.mut_no_singleton, 1);
    expect_eq("icarus inf markers preserved", st.mut_inf_markers, 1);
    expect_eq("icarus arcade best preserved", st.arcade_best, 77);
    expect_eq("icarus flash", st.flash_ms, 500);
}

fn test_entity_cleared() {
    section("entity cleared bitmaps");
    reset_game(TEST_SEED);
    let sd = cur_seed();

    expect_eq("slot initially uncleared", is_entity_cleared(sd, 5), 0);
    mark_entity_cleared(sd, 5);
    expect_eq("slot marked cleared", is_entity_cleared(sd, 5), 1);
    expect_eq("other slot untouched", is_entity_cleared(sd, 4), 0);
    expect_eq("other seed untouched", is_entity_cleared(sd ^ 1, 5), 0);
    mark_entity_cleared(sd, 5);
    expect_eq("mark idempotent", is_entity_cleared(sd, 5), 1);
    expect_eq("invalid negative slot", is_entity_cleared(sd, -1), 0);
    expect_eq("invalid high slot", is_entity_cleared(sd, 32), 0);
    mark_entity_cleared(sd, -3);
    mark_entity_cleared(sd, 32);
    expect_eq("invalid mark ignored", is_entity_cleared(sd, 5), 1);

    // spawn_entity_ex obeys the cleared bitmap for its slot_id.
    reset_game(TEST_SEED);
    let idx = spawn_entity_ex(ENT_GOLD, 1.5, 2.5, 3.5, 10, BIOME_TUTORIAL, BLK_AIR, 7);
    expect_true("spawn ex returns slot", idx >= 0);
    if idx >= 0 {
        expect_eq("spawn ex active", st.entities[idx].active, 1);
        expect_eq("spawn ex kind", st.entities[idx].kind, ENT_GOLD);
        expect_eq("spawn ex x", st.entities[idx].x, 1.5);
        expect_eq("spawn ex hp", st.entities[idx].hp, 10);
        expect_eq("spawn ex max_hp", st.entities[idx].max_hp, 10);
        expect_eq("spawn ex slot_id", st.entities[idx].slot_id, 7);
        expect_eq("spawn ex target biome", st.entities[idx].target_biome, BIOME_TUTORIAL);
        expect_eq("spawn ex target block", st.entities[idx].target_block, BLK_AIR);
    }
    let before_cnt = count_active_entities();
    mark_entity_cleared(cur_seed(), 7);
    let blocked = spawn_entity_ex(ENT_GOLD, 4.5, 2.5, 3.5, 10, -1, 0, 7);
    expect_eq("cleared slot spawn blocked", blocked, -1);
    expect_eq("blocked spawn adds no entity", count_active_entities(), before_cnt);
    // slot_id -1 bypasses the cleared bitmap.
    let free_idx = spawn_entity_ex(ENT_AMMO, 2.5, 2.5, 3.5, 1, -1, 0, -1);
    expect_true("slot -1 spawn allowed", free_idx >= 0);
}

fn test_fire_weapon() {
    section("fire_weapon smoke");
    reset_game(TEST_SEED);
    st.rng = 424242;

    expect_eq("no shots before firing", count_active_shots(), 0);
    expect_eq("fire cd starts zero", st.fire_cd_ms, 0);
    let ammo_before = st.ammo[WEP_PLASMA];
    fire_weapon(0);
    expect_eq("plasma ammo decremented", st.ammo[WEP_PLASMA], ammo_before - 1);
    expect_eq("plasma shot count", count_active_shots(), 1);
    let si = first_active_shot();
    expect_true("shot index found", si >= 0);
    if si >= 0 {
        expect_eq("shot active", st.shots[si].active, 1);
        expect_eq("shot from player", st.shots[si].from_player, 1);
        expect_eq("shot weapon", st.shots[si].wep, WEP_PLASMA);
        expect_eq("shot secondary mode", st.shots[si].secondary, 0);
        expect_eq("shot ttl", st.shots[si].ttl_ms, 1450);
        expect_true("shot damage positive", st.shots[si].dmg > 0);
    }
    expect_true("fire cd set", st.fire_cd_ms > 0);
    expect_eq("fire sfx", st.pending_sfx, SFX_PLASMA);

    // Cooldown blocks an immediate second shot.
    fire_weapon(0);
    expect_eq("cooldown keeps ammo", st.ammo[WEP_PLASMA], ammo_before - 1);
    expect_eq("cooldown keeps shot count", count_active_shots(), 1);
}

fn test_step_simulation() {
    section("step_simulation");
    reset_game(TEST_SEED);
    st.screen = SCREEN_PLAY;
    let play0 = st.play_ms;
    let anim0 = st.anim_ms;
    for i in 5 {
        step_simulation(16);
    }
    expect_eq("play_ms advances", st.play_ms, play0 + 80);
    expect_eq("anim_ms advances", st.anim_ms, anim0 + 80);
    expect_eq("screen stays play", st.screen, SCREEN_PLAY);

    // Non-PLAY screens are ignored by step_simulation.
    st.screen = SCREEN_TITLE;
    let play1 = st.play_ms;
    let anim1 = st.anim_ms;
    step_simulation(16);
    expect_eq("title play_ms frozen", st.play_ms, play1);
    expect_eq("title anim_ms frozen", st.anim_ms, anim1);
    st.screen = SCREEN_PLAY;
}

fn test_shrink_smoke() {
    section("shrink_targeted_block smoke");

    // Cooldown blocks shrinking even when sitting on a green ring.
    reset_game(TEST_SEED);
    st.px = 9.5;
    st.py = 3.2;
    st.pz = 6.2;
    expect_true("default ring cooldown active", st.ring_cd_ms > 0);
    shrink_targeted_block();
    expect_eq("cooldown blocks shrink", st.depth, 0);

    // Ready cooldown but no target/ring in reach: stays in place.
    reset_game(TEST_SEED);
    st.ring_cd_ms = 0;
    shrink_targeted_block();
    expect_eq("no target stays depth 0", st.depth, 0);

    // Near the tutorial green ring: shrink 16x into open-air sub-world.
    reset_game(TEST_SEED);
    st.ring_cd_ms = 0;
    st.px = 9.5;
    st.py = 3.2;
    st.pz = 6.2;
    shrink_targeted_block();
    expect_eq("ring shrink depth", st.depth, 1);
    expect_eq("ring shrink max depth", st.max_depth_reached, 1);
    expect_eq("ring shrink parent is air", cur_parent_block(), BLK_AIR);
    expect_eq("ring shrink preserves biome", cur_biome(), BIOME_TUTORIAL);
    expect_true("ring shrink derives child seed", cur_seed() != TUTORIAL_SEED);
    expect_eq("ring shrink cooldown", st.ring_cd_ms, 260);
    expect_true("player placed in child chunk", st.px >= 0.0 && st.px <= 16.0 && st.py >= 0.0 && st.py <= 16.0 && st.pz >= 0.0 && st.pz <= 16.0);
}

// ---------------------------------------------------------------------------
// Roguelite foundation tests
// ---------------------------------------------------------------------------
fn plan_checksum() -> u64 {
    var h: u64 = 0x9e3779b97f4a7c15;
    var i: i32 = 0;
    while i < RUN_FLOOR_COUNT {
        h = splitmix64(h + (st.run_plan[i].biome as u64));
        h = splitmix64(h + (st.run_plan[i].objective as u64));
        h = splitmix64(h + (st.run_plan[i].flags as u64));
        var j: i32 = 0;
        while j < 3 {
            h = splitmix64(h + (st.run_plan[i].opt_biome[j] as u64));
            h = splitmix64(h + (st.run_plan[i].opt_kind[j] as u64));
            j = j + 1;
        }
        i = i + 1;
    }
    return h;
}

fn count_held_legendaries() -> i32 {
    var cnt: i32 = 0;
    var i: i32 = 1;
    while i <= RELIC_COUNT {
        if st.run_relics[i] > 0 && run_relic_rarity(i) == RARITY_LEGENDARY {
            cnt = cnt + 1;
        }
        i = i + 1;
    }
    return cnt;
}

fn test_run_plan_and_lifecycle() {
    section("roguelite plan + lifecycle");
    init_meta_defaults();
    st.run_seed = 424242;
    run_generate_plan();
    let c1 = plan_checksum();
    st.run_seed = 424242;
    run_generate_plan();
    let c2 = plan_checksum();
    st.run_seed = 424243;
    run_generate_plan();
    let c3 = plan_checksum();
    expect_eq("plan deterministic same seed", c1, c2);
    expect_true("plan differs different seed", c1 != c3);

    st.run_seed = TEST_SEED;
    run_generate_plan();
    var i: i32 = 0;
    var boss_ok: i32 = 1;
    while i < RUN_FLOOR_COUNT {
        let p = st.run_plan[i];
        if p.biome < BIOME_YING_FOREST || p.biome > BIOME_SOLAR_SYSTEM { boss_ok = 0; }
        if p.opt_biome[0] < BIOME_YING_FOREST || p.opt_biome[0] > BIOME_SOLAR_SYSTEM { boss_ok = 0; }
        if p.opt_kind[0] != RING_OPT_NEXT { boss_ok = 0; }
        if i == 3 || i == 7 || i == 11 {
            if p.objective != OBJ_BOSS { boss_ok = 0; }
        }
        i = i + 1;
    }
    expect_eq("plan floors/options valid", boss_ok, 1);
    expect_eq("floor 1 objective purge/hive", if st.run_plan[0].objective == OBJ_PURGE || st.run_plan[0].objective == OBJ_HIVE { 1 } else { 0 }, 1);
    expect_eq("floor 3 objective vault/trial", if st.run_plan[2].objective == OBJ_VAULT || st.run_plan[2].objective == OBJ_TRIAL { 1 } else { 0 }, 1);
    expect_eq("floor 12 objective boss", st.run_plan[11].objective, OBJ_BOSS);

    // begin_new_run / run_start with saved settings forced off beforehand.
    init_meta_defaults();
    st.genesis_mode = 1;
    st.shrink_any = 1;
    st.mut_double_monsters = 1;
    st.mut_no_singleton = 1;
    st.mut_inf_markers = 1;
    st.icarus_mode = 0;
    st.gold = 999;
    st.level = 5;
    st.hp = 50;
    let rid0 = st.run_id;
    run_start(1234567);
    expect_eq("run active", st.run_active, 1);
    expect_eq("run status active", st.run_status, RUN_STATUS_ACTIVE);
    expect_eq("run id increments", st.run_id, rid0 + 1);
    expect_eq("run floor 1", st.run_floor, 1);
    expect_eq("run depth 1", st.depth, 1);
    expect_eq("run world depth", st.run_world_depth, 1);
    expect_eq("run decor valid", st.run_decor_valid, 1);
    expect_eq("run seed stored", st.run_seed, 1234567);
    expect_true("run rng nonzero", st.run_rng != 0);
    expect_eq("genesis forced off", st.genesis_mode, 0);
    expect_eq("shrink_any forced off", st.shrink_any, 0);
    expect_eq("double monsters forced off", st.mut_double_monsters, 0);
    expect_eq("no singleton forced off", st.mut_no_singleton, 0);
    expect_eq("inf markers forced off", st.mut_inf_markers, 0);
    expect_eq("saved genesis", st.run_saved_genesis, 1);
    expect_eq("saved shrink_any", st.run_saved_shrink_any, 1);
    expect_eq("saved double", st.run_saved_double, 1);
    expect_eq("saved nosingle", st.run_saved_nosingle, 1);
    expect_eq("saved infmark", st.run_saved_infmark, 1);
    expect_eq("saved mut valid", st.run_saved_mut_valid, 1);
    expect_eq("meta runs incremented", st.meta_runs, 1);
    expect_eq("freeplay gold reset", st.gold, 40);
    expect_eq("freeplay level reset", st.level, 1);
    expect_eq("freeplay hp reset", st.hp, 100);
    expect_eq("only plasma unlocked (genesis not leaked)", st.wep_unlocked[WEP_CANNON], 0);
    expect_eq("laser locked", st.wep_unlocked[WEP_LASER], 0);
    expect_eq("weapon starts plasma", st.weapon, WEP_PLASMA);
    expect_eq("autosave dirty", st.autosave_dirty, 1);
    expect_eq("floor biome from plan", cur_biome(), st.run_plan[0].biome);
    expect_eq("floor objective from plan", st.run_objective, st.run_plan[0].objective);

    // Zero-seed fallback stays deterministic/nonzero.
    run_start(0);
    expect_true("zero seed fallback nonzero", st.run_seed != 0);
    expect_true("zero seed rng nonzero", st.run_rng != 0);
    expect_eq("run id increments again", st.run_id, rid0 + 2);

    // Confirm flow: sealed extract, cancel, abandon.
    init_meta_defaults();
    st.genesis_mode = 1;
    run_start(555);
    let rid_ab = st.run_id;
    run_request_extract();
    expect_eq("sealed extract keeps play", st.screen, SCREEN_PLAY);
    st.run_objective_done = 1;
    run_request_extract();
    expect_eq("extract opens confirm", st.screen, SCREEN_RUN_CONFIRM);
    expect_eq("extract confirm mode", st.run_confirm_mode, 0);
    run_cancel_confirm();
    expect_eq("cancel returns play", st.screen, SCREEN_PLAY);
    run_request_abandon();
    expect_eq("abandon opens confirm", st.screen, SCREEN_RUN_CONFIRM);
    expect_eq("abandon confirm mode", st.run_confirm_mode, 1);
    run_confirm_yes();
    expect_eq("abandon ends run", st.run_active, 0);
    expect_eq("abandon end kind", st.run_end_kind, RUN_END_ABANDON);
    expect_eq("abandon status dead", st.run_status, RUN_STATUS_DEAD);
    expect_eq("abandon summary screen", st.screen, SCREEN_RUN_SUMMARY);
    expect_eq("abandon summary pending", st.run_summary_pending, 1);
    expect_eq("abandon death counter", st.meta_deaths, 1);
    expect_eq("abandon restores genesis", st.genesis_mode, 1);
    expect_eq("abandon restores saved valid", st.run_saved_mut_valid, 0);
    expect_true("abandon run id unchanged by finish", st.run_id == rid_ab);
    run_return_freeplay();
    expect_eq("return freeplay screen", st.screen, SCREEN_PLAY);
    expect_eq("return freeplay resets run", st.run_active, 0);
    expect_eq("return freeplay clears summary", st.run_summary_pending, 0);
    expect_eq("return freeplay depth 0", st.depth, 0);
    expect_eq("return freeplay tutorial", cur_biome(), BIOME_TUTORIAL);

    // Extract flow.
    init_meta_defaults();
    st.genesis_mode = 0;
    run_start(556);
    st.run_floor = 2;
    st.gold = 80;
    st.run_objective_done = 1;
    run_request_extract();
    run_confirm_yes();
    expect_eq("extract end kind", st.run_end_kind, RUN_END_EXTRACT);
    expect_eq("extract status none", st.run_status, RUN_STATUS_NONE);
    expect_eq("extract dust gold", st.run_dust_gold, 20);
    expect_eq("extract dust floor", st.run_dust_floor, 4);
    expect_eq("extract dust gain", st.run_dust_gain, 24);
    expect_eq("extract meta dust", st.meta_dust, 24);
    expect_eq("extract best floor", st.meta_best_floor, 2);
    run_return_freeplay();

    // Victory flow (floor 12 + objective done).
    init_meta_defaults();
    st.icarus_mode = 0;
    run_start(557);
    st.run_floor = RUN_FLOOR_COUNT;
    st.run_objective_done = 1;
    st.gold = 100;
    run_do_extract();
    expect_eq("victory end kind", st.run_end_kind, RUN_END_VICTORY);
    expect_eq("victory status", st.run_status, RUN_STATUS_VICTORY);
    expect_eq("victory dust gold", st.run_dust_gold, 25);
    expect_eq("victory dust floor", st.run_dust_floor, 24);
    expect_eq("victory dust doubled", st.run_dust_gain, 98);
    expect_eq("victory wins", st.meta_wins, 1);
    expect_eq("victory unlocks ascension max", st.meta_ascension_max, 1);
    run_return_freeplay();
}

fn test_meta_and_dust() {
    section("meta unlocks + dust settlement");
    init_meta_defaults();
    expect_eq("meta inited", st.meta_inited, 1);
    expect_eq("meta best level default", st.meta_best_level, 1);
    expect_eq("meta start weapon default", st.meta_start_weapon, WEP_PLASMA);
    expect_eq("cost second wind", run_meta_unlock_cost(META_UNLOCK_SECOND_WIND), 150);
    expect_eq("cost weapon crate", run_meta_unlock_cost(META_UNLOCK_WEAPON_CRATE), 100);
    expect_eq("cost pool I", run_meta_unlock_cost(META_UNLOCK_RELIC_POOL_I), 120);
    expect_eq("cost pool II", run_meta_unlock_cost(META_UNLOCK_RELIC_POOL_II), 250);
    expect_eq("cost loadout", run_meta_unlock_cost(META_UNLOCK_LOADOUT_CHOICE), 200);
    expect_eq("cost deep pockets", run_meta_unlock_cost(META_UNLOCK_DEEP_POCKETS), 300);
    expect_eq("cost ascension", run_meta_unlock_cost(META_UNLOCK_ASCENSION), 500);
    expect_eq("cost codex", run_meta_unlock_cost(META_UNLOCK_CODEX_SCANNER), 80);
    expect_eq("cost pathfinder", run_meta_unlock_cost(META_UNLOCK_PATHFINDER), 180);
    expect_eq("cost icarus mastery", run_meta_unlock_cost(META_UNLOCK_ICARUS_MASTERY), 400);
    var i: i32 = 0;
    while i < 10 {
        expect_true("unlock name nonempty", run_meta_unlock_name(i).len > 0);
        expect_true("unlock desc nonempty", run_meta_unlock_desc(i).len > 0);
        i = i + 1;
    }

    st.meta_dust = 1000;
    expect_eq("buy second wind", run_meta_buy(META_UNLOCK_SECOND_WIND), 1);
    expect_eq("dust deducted", st.meta_dust, 850);
    expect_eq("bit set", run_meta_unlocked(META_UNLOCK_SECOND_WIND), 1);
    expect_eq("rebuy rejected", run_meta_buy(META_UNLOCK_SECOND_WIND), 0);
    expect_eq("rebuy dust unchanged", st.meta_dust, 850);
    expect_eq("invalid id rejected", run_meta_buy(99), 0);
    expect_eq("pool I locked before buy", run_relic_in_pool(RELIC_CHUNK_CARTOGRAPHER), 0);
    st.meta_dust = 10;
    expect_eq("insufficient dust rejected", run_meta_buy(META_UNLOCK_RELIC_POOL_I), 0);
    expect_eq("insufficient dust unchanged", st.meta_dust, 10);
    st.meta_dust = 120;
    expect_eq("buy pool I", run_meta_buy(META_UNLOCK_RELIC_POOL_I), 1);
    expect_eq("pool I unlocked", run_relic_in_pool(RELIC_CHUNK_CARTOGRAPHER), 1);
    expect_eq("pool II still locked", run_relic_in_pool(RELIC_NUKE_EATER), 0);
    expect_eq("base pool always available", run_relic_in_pool(RELIC_SHRINKERS_DIVIDEND), 1);

    // Ascension buy + cycle.
    init_meta_defaults();
    st.meta_dust = 500;
    expect_eq("buy ascension", run_meta_buy(META_UNLOCK_ASCENSION), 1);
    expect_eq("ascension dust", st.meta_dust, 0);
    expect_eq("ascension max unlocked", st.meta_ascension_max, 1);
    run_meta_cycle_ascension();
    expect_eq("ascension cycles to 1", st.meta_ascension, 1);
    run_meta_cycle_ascension();
    expect_eq("ascension cycles to 0", st.meta_ascension, 0);

    // Loadout choice cycle requires unlock.
    init_meta_defaults();
    run_meta_cycle_start_weapon();
    expect_eq("loadout locked weapon stays plasma", st.meta_start_weapon, WEP_PLASMA);
    st.meta_dust = 200;
    expect_eq("buy loadout", run_meta_buy(META_UNLOCK_LOADOUT_CHOICE), 1);
    run_meta_cycle_start_weapon();
    expect_eq("loadout cycles weapon", st.meta_start_weapon, WEP_CANNON);
    st.meta_start_weapon = WEP_PLASMA;

    // Start-of-run meta effects: crate + second wind + deep pockets.
    init_meta_defaults();
    st.meta_dust = 1000;
    expect_eq("buy crate", run_meta_buy(META_UNLOCK_WEAPON_CRATE), 1);
    expect_eq("buy second wind", run_meta_buy(META_UNLOCK_SECOND_WIND), 1);
    expect_eq("buy deep pockets", run_meta_buy(META_UNLOCK_DEEP_POCKETS), 1);
    st.icarus_mode = 0;
    st.genesis_mode = 1;
    run_start(777);
    expect_eq("crate unlocks cannon", st.wep_unlocked[WEP_CANNON], 1);
    expect_true("crate grants cannon ammo", st.ammo[WEP_CANNON] > 0);
    expect_true("second wind grants revive", st.run_revive >= 1);
    expect_eq("deep pockets dust pct", st.run_dust_pct, 25);
    expect_eq("genesis saved during run", st.run_saved_genesis, 1);
    expect_eq("ascension mods absent at A0", st.run_enemy_hp_pct, 0);

    // Death banking: normal 25% gold + 2/floor, with dust multiplier.
    st.gold = 100;
    st.run_gold_earned = 100;
    st.run_floor = 4;
    st.run_ms = 5000;
    st.run_kills = 7;
    st.level = 3;
    let dust_before = st.meta_dust;
    run_finish(RUN_END_DEATH, RUN_CAUSE_ENEMY);
    expect_eq("death gold part", st.run_dust_gold, 25);
    expect_eq("death floor part", st.run_dust_floor, 8);
    expect_eq("death dust with deep pockets", st.run_dust_gain, 41);
    expect_eq("death meta dust added", st.meta_dust, dust_before + 41);
    expect_eq("death meta deaths", st.meta_deaths, 1);
    expect_eq("death best floor", st.meta_best_floor, 4);
    expect_eq("death best time", st.meta_best_time_ms, 5000);
    expect_eq("death best level", st.meta_best_level, 3);
    expect_eq("death status", st.run_status, RUN_STATUS_DEAD);
    expect_eq("death restores genesis", st.genesis_mode, 1);
    let md = st.meta_dust;
    let mr = st.meta_runs;
    run_return_freeplay();
    expect_eq("freeplay preserves meta dust", st.meta_dust, md);
    expect_eq("freeplay preserves meta runs", st.meta_runs, mr);
    expect_eq("freeplay resets run", st.run_active, 0);

    // Icarus banking: 100% gold + 2/floor.
    init_meta_defaults();
    st.icarus_mode = 1;
    run_start(888);
    st.gold = 200;
    st.run_floor = 3;
    run_finish(RUN_END_DEATH, RUN_CAUSE_HAZARD);
    expect_eq("icarus dust gold", st.run_dust_gold, 200);
    expect_eq("icarus dust floor", st.run_dust_floor, 6);
    expect_eq("icarus dust gain", st.run_dust_gain, 206);
    expect_eq("icarus meta dust", st.meta_dust, 206);
    expect_eq("icarus death counter", st.meta_deaths, 1);
    expect_eq("icarus status dead", st.run_status, RUN_STATUS_DEAD);
    st.icarus_mode = 0;
    run_return_freeplay();

    // Ascension A1-A3 modifiers in recompute.
    init_meta_defaults();
    st.meta_dust = 500;
    run_meta_buy(META_UNLOCK_ASCENSION);
    st.meta_ascension_max = 3;
    st.meta_ascension = 3;
    st.meta_start_weapon = WEP_PLASMA;
    st.icarus_mode = 0;
    run_start(999);
    expect_eq("asc A1 enemy hp", st.run_enemy_hp_pct, 10);
    expect_true("asc A2 price pct", st.run_price_pct >= 15);
    expect_eq("asc A3 no drops", st.run_drop_pct, -100);
    st.meta_ascension = 0;
    run_recompute_stats();
    expect_eq("asc reset enemy hp", st.run_enemy_hp_pct, 0);
    run_return_freeplay();

    // Loadout choice start weapon + Icarus Mastery dust.
    init_meta_defaults();
    st.meta_dust = 700;
    run_meta_buy(META_UNLOCK_LOADOUT_CHOICE);
    run_meta_buy(META_UNLOCK_ICARUS_MASTERY);
    st.meta_start_weapon = WEP_RAILGUN;
    st.icarus_mode = 1;
    run_start(1000);
    expect_eq("loadout weapon applied", st.weapon, WEP_RAILGUN);
    expect_eq("loadout weapon unlocked", st.wep_unlocked[WEP_RAILGUN], 1);
    expect_eq("loadout ammo full", st.ammo[WEP_RAILGUN], st.max_ammo[WEP_RAILGUN]);
    expect_eq("icarus mastery dust pct", st.run_dust_pct, 25);
    st.icarus_mode = 0;
    run_return_freeplay();
}

fn test_relics_and_offers() {
    section("relics + offers + recompute");
    init_meta_defaults();
    expect_eq("rarity common", run_relic_rarity(RELIC_SHRINKERS_DIVIDEND), RARITY_COMMON);
    expect_eq("rarity rare", run_relic_rarity(RELIC_RECURSION_ENGINE), RARITY_RARE);
    expect_eq("rarity legendary", run_relic_rarity(RELIC_EVENT_HORIZON), RARITY_LEGENDARY);
    expect_eq("rarity corrupted", run_relic_rarity(RELIC_GLASS_CANNON), RARITY_CORRUPTED);
    expect_eq("rarity name common", run_rarity_name(RARITY_COMMON), "Common");
    expect_eq("rarity name corrupted", run_rarity_name(RARITY_CORRUPTED), "Corrupted");
    expect_eq("curse name 1", run_curse_name(CURSE_EXPOSED_CORE), "Exposed Core");
    expect_eq("objective name 6", run_objective_name(OBJ_BOSS), "Boss");
    expect_true("relic name+desc nonempty", run_relic_name(RELIC_GLASS_CANNON).len > 0 && run_relic_desc(RELIC_GLASS_CANNON).len > 0);

    st.icarus_mode = 0;
    st.genesis_mode = 0;
    run_start(111);
    expect_eq("base dmg pct", st.run_dmg_pct, 0);
    run_add_relic(RELIC_GLASS_CANNON);
    expect_eq("glass cannon count", st.run_relics[RELIC_GLASS_CANNON], 1);
    expect_eq("glass cannon dmg", st.run_dmg_pct, 50);
    expect_eq("glass cannon hp bonus", st.run_hp_bonus, -30);
    expect_eq("glass cannon max hp", st.max_hp, 70);
    expect_eq("glass cannon hp applied", st.run_hp_applied, -30);
    expect_eq("glass cannon derived armor", st.max_armor, 700);
    expect_eq("has relic", run_has_relic(RELIC_GLASS_CANNON), 1);
    expect_eq("has relic false", run_has_relic(RELIC_SCAVENGER), 0);
    run_recompute_stats();
    expect_eq("recompute idempotent dmg", st.run_dmg_pct, 50);
    expect_eq("recompute idempotent max hp", st.max_hp, 70);
    expect_eq("recompute idempotent applied", st.run_hp_applied, -30);
    run_add_relic(RELIC_GLASS_CANNON);
    expect_eq("legendary/corrupted cap 1", st.run_relics[RELIC_GLASS_CANNON], 1);
    expect_eq("cap keeps dmg", st.run_dmg_pct, 50);

    run_start(112);
    run_add_relic(RELIC_DEPTH_CHARGE);
    expect_eq("depth charge floor 1 no bonus", st.run_dmg_pct, 0);
    st.run_floor = 5;
    run_recompute_stats();
    expect_eq("depth charge floor 5 bonus", st.run_dmg_pct, 4);
    run_add_relic(RELIC_DEPTH_CHARGE);
    expect_eq("depth charge stack count", st.run_relics[RELIC_DEPTH_CHARGE], 2);
    expect_eq("depth charge stacks bonus", st.run_dmg_pct, 8);
    run_add_relic(RELIC_DEPTH_CHARGE);
    run_add_relic(RELIC_DEPTH_CHARGE);
    expect_eq("common cap 3", st.run_relics[RELIC_DEPTH_CHARGE], 3);

    run_start(113);
    run_add_relic(RELIC_OVERCLOCK);
    expect_eq("overclock rate", st.run_rate_pct, 30);
    expect_eq("overclock ammo cost", st.run_ammo_cost_pct, 20);
    run_add_relic(RELIC_OVERCLOCK);
    expect_eq("overclock stacks rate", st.run_rate_pct, 60);
    run_add_relic(RELIC_OVERCLOCK);
    expect_eq("rare cap 2", st.run_relics[RELIC_OVERCLOCK], 2);
    expect_eq("rare cap keeps rate", st.run_rate_pct, 60);

    run_add_relic(RELIC_GROWERS_REBATE);
    expect_eq("grower gold pct", st.run_gold_pct, 15);
    run_add_relic(RELIC_SCAVENGER);
    expect_eq("scavenger gold pct", st.run_gold_pct, 65);
    expect_eq("scavenger price pct", st.run_price_pct, 20);
    expect_eq("run price scaled", run_price(100), 120);

    // Curse effects + idempotency.
    run_start(114);
    run_add_curse(CURSE_EXPOSED_CORE);
    expect_eq("has curse", run_has_curse(CURSE_EXPOSED_CORE), 1);
    expect_eq("exposed core hp bonus", st.run_hp_bonus, -25);
    expect_eq("exposed core max hp", st.max_hp, 75);
    expect_eq("exposed core dust pct", st.run_dust_pct, 30);
    run_recompute_stats();
    expect_eq("curse recompute idempotent hp", st.max_hp, 75);
    expect_eq("curse recompute idempotent bonus", st.run_hp_bonus, -25);

    // Evolution + synergy mask gating.
    run_start(115);
    st.wep_dmg_lvl[WEP_PLASMA] = 3;
    run_add_relic(RELIC_RECURSION_ENGINE);
    run_add_relic(RELIC_OVERCLOCK);
    expect_eq("plasma storm evo", run_has_evo(EVO_PLASMA_STORM), 1);
    expect_eq("prism evo locked", run_has_evo(EVO_PRISM_ARRAY), 0);
    expect_eq("echo storm synergy", run_has_synergy(SYNERGY_ECHO_STORM), 1);
    expect_eq("collapse synergy locked", run_has_synergy(SYNERGY_COLLAPSE), 0);
    run_recompute_stats();
    expect_eq("evo idempotent", run_has_evo(EVO_PLASMA_STORM), 1);

    // Relic offer generation + reroll + take/skip/curse.
    init_meta_defaults();
    st.icarus_mode = 0;
    run_start(2000);
    run_open_relic_offer(OFFER_SHRINE);
    expect_eq("offer opens relic screen", st.screen, SCREEN_RELIC);
    expect_eq("offer ctx shrine", st.run_offer_ctx, OFFER_SHRINE);
    expect_eq("offer pending ctx", st.run_pending_offer, OFFER_SHRINE);
    expect_eq("offer count cleared", st.run_offer_count, 0);
    var i: i32 = 0;
    while i < 3 {
        let rid = st.run_offer_relic[i];
        expect_true("offer id valid base pool", rid >= 1 && rid <= 8);
        expect_eq("offer rarity matches", st.run_offer_rarity[i], run_relic_rarity(rid));
        i = i + 1;
    }
    expect_true("offer curse valid", st.run_offer_curse >= 1 && st.run_offer_curse <= 6);
    st.gold = 500;
    let rrc = st.run_reroll_count;
    expect_eq("reroll succeeds", run_relic_reroll(), 1);
    expect_eq("reroll spends gold", st.gold, 440);
    expect_eq("reroll count increments", st.run_reroll_count, rrc + 1);
    expect_eq("reroll stays on relic screen", st.screen, SCREEN_RELIC);
    let offered_id = st.run_offer_relic[0];
    expect_eq("take offered relic", run_relic_take(0), 1);
    expect_eq("take closes to play", st.screen, SCREEN_PLAY);
    expect_eq("take clears pending", st.run_pending_offer, OFFER_NONE);
    expect_eq("taken relic has count", run_has_relic(offered_id), 1);
    expect_eq("invalid take rejected", run_relic_take(5), 0);

    run_open_relic_offer(OFFER_SHRINE);
    let g_before = st.gold;
    expect_eq("skip succeeds", run_relic_skip(), 1);
    expect_eq("shrine skip gives +25 gold", st.gold, g_before + 25);
    expect_eq("skip closes to play", st.screen, SCREEN_PLAY);
    expect_eq("skip clears pending", st.run_pending_offer, OFFER_NONE);

    run_start(2001);
    run_open_relic_offer(OFFER_SHRINE);
    let curse_id = st.run_offer_curse;
    expect_eq("take curse succeeds", run_relic_take_curse(), 1);
    expect_eq("curse added", run_has_curse(curse_id), 1);
    expect_true("legendary granted with curse", count_held_legendaries() > 0);
    expect_eq("take curse closes to play", st.screen, SCREEN_PLAY);
    expect_eq("take curse clears pending", st.run_pending_offer, OFFER_NONE);

    // Pool unlock affects pool membership (tested via helper).
    init_meta_defaults();
    expect_eq("pool I locked initial", run_relic_in_pool(RELIC_CHUNK_CARTOGRAPHER), 0);
    st.meta_dust = 120;
    run_meta_buy(META_UNLOCK_RELIC_POOL_I);
    expect_eq("pool I unlocked membership", run_relic_in_pool(RELIC_CHUNK_CARTOGRAPHER), 1);
    expect_eq("pool II still locked membership", run_relic_in_pool(RELIC_NUKE_EATER), 0);
    run_return_freeplay();
}

fn test_freeplay_and_overheal() {
    section("freeplay init + overheal accumulator");
    init_meta_defaults();
    st.meta_dust = 123;
    st.meta_unlock_mask = (1 as u32) << (META_UNLOCK_WEAPON_CRATE as u32);
    st.meta_best_floor = 4;
    st.meta_runs = 9;
    st.genesis_mode = 0;
    st.icarus_mode = 0;
    st.shrink_any = 0;
    st.mut_double_monsters = 0;
    st.mut_no_singleton = 0;
    st.mut_inf_markers = 0;
    init_new_game();
    expect_eq("freeplay run inactive", st.run_active, 0);
    expect_eq("freeplay depth 0", st.depth, 0);
    expect_eq("freeplay tutorial biome", cur_biome(), BIOME_TUTORIAL);
    expect_eq("freeplay tutorial seed", cur_seed(), TUTORIAL_SEED);
    expect_eq("freeplay gold 40", st.gold, 40);
    expect_eq("freeplay level 1", st.level, 1);
    expect_eq("freeplay hp 100", st.hp, 100);
    expect_eq("freeplay max hp 100", st.max_hp, 100);
    expect_eq("freeplay weapon plasma", st.weapon, WEP_PLASMA);
    expect_eq("freeplay cannon locked", st.wep_unlocked[WEP_CANNON], 0);
    expect_eq("freeplay meta dust preserved", st.meta_dust, 123);
    expect_eq("freeplay meta unlock preserved", run_meta_unlocked(META_UNLOCK_WEAPON_CRATE), 1);
    expect_eq("freeplay meta best floor preserved", st.meta_best_floor, 4);
    expect_eq("freeplay meta runs preserved", st.meta_runs, 9);
    expect_eq("freeplay run floor reset", st.run_floor, 0);
    expect_eq("freeplay run relics reset", st.run_relics[RELIC_SHRINKERS_DIVIDEND], 0);
    expect_eq("freeplay summary cleared", st.run_summary_pending, 0);

    st.meta_dust = 456;
    st.run_active = 1;
    st.run_floor = 5;
    st.run_relics[RELIC_GLASS_CANNON] = 1;
    st.run_relic_mask = 1;
    run_reset_state();
    expect_eq("run_reset deactivates", st.run_active, 0);
    expect_eq("run_reset floor", st.run_floor, 0);
    expect_eq("run_reset relic", st.run_relics[RELIC_GLASS_CANNON], 0);
    expect_eq("run_reset mask", st.run_relic_mask, 0);
    expect_eq("run_reset preserves meta", st.meta_dust, 456);

    reset_game(TEST_SEED);
    st.screen = SCREEN_PLAY;
    st.max_hp = 100;
    st.hp = 250;
    st.shield_regen = 7;
    st.overheal_accum_ms = 0;
    step_simulation(16);
    expect_eq("overheal accumulator advanced", st.overheal_accum_ms, 16);
    expect_eq("shield_regen not clobbered by overheal", st.shield_regen, 7);
    st.hp = 100;
    st.overheal_accum_ms = 0;
    step_simulation(16);
    expect_eq("overheal accumulator reset below threshold", st.overheal_accum_ms, 0);
    expect_eq("shield_regen preserved when no overheal", st.shield_regen, 7);
}


// ---------------------------------------------------------------------------
// Director + simulation integration tests
// ---------------------------------------------------------------------------
var g_abx: i32 = 0;
var g_aby: i32 = 0;
var g_abz: i32 = 0;

fn locate_air_block() {
    var y: i32 = 12;
    while y >= 4 {
        var z: i32 = 2;
        while z <= 13 {
            var x: i32 = 2;
            while x <= 13 {
                if get_block(x, y, z) == BLK_AIR {
                    g_abx = x; g_aby = y; g_abz = z;
                    return;
                }
                x = x + 1;
            }
            z = z + 1;
        }
        y = y - 1;
    }
    g_abx = 8; g_aby = 8; g_abz = 8;
    set_block(g_abx, g_aby, g_abz, BLK_AIR);
}

fn count_blocks_of(blk: u8) -> i32 {
    var cnt: i32 = 0;
    var y: i32 = 0;
    while y < 16 {
        var z: i32 = 0;
        while z < 16 {
            var x: i32 = 0;
            while x < 16 {
                if get_block(x, y, z) == blk { cnt = cnt + 1; }
                x = x + 1;
            }
            z = z + 1;
        }
        y = y + 1;
    }
    return cnt;
}

fn active_ring_count() -> i32 {
    var cnt: i32 = 0;
    var i: i32 = 0;
    while i < MAX_ENTITIES {
        if st.entities[i].active != 0 {
            let k = st.entities[i].kind;
            if (k >= ENT_RING_GREEN && k <= ENT_RING_PINK) || k == ENT_RING_DANGER {
                cnt = cnt + 1;
            }
        }
        i = i + 1;
    }
    return cnt;
}

fn find_active_slot(slot: i32) -> i32 {
    var i: i32 = 0;
    while i < MAX_ENTITIES {
        if st.entities[i].active != 0 && st.entities[i].slot_id == slot { return i; }
        i = i + 1;
    }
    return -1;
}

fn count_slot_enemies() -> i32 {
    var cnt: i32 = 0;
    var i: i32 = 0;
    while i < MAX_ENTITIES {
        if st.entities[i].active != 0 && is_enemy_kind(st.entities[i].kind) != 0 &&
           st.entities[i].slot_id >= RUN_SLOT_OBJ_BASE && st.entities[i].slot_id < RUN_SLOT_OBJ_BASE + 6 {
            cnt = cnt + 1;
        }
        i = i + 1;
    }
    return cnt;
}

fn run_floor_signature() -> u64 {
    var h = splitmix64(plan_checksum() ^ (st.run_floor as u64) ^ ((st.run_objective as u64) << 8) ^ ((st.run_obj_count as u64) << 16));
    var i: i32 = 0;
    while i < 18 {
        h = splitmix64(h ^ (st.run_obj_pos[i] as u64) ^ ((i * 7 + 3) as u64));
        i = i + 1;
    }
    i = 0;
    while i < MAX_ENTITIES {
        if st.entities[i].active != 0 {
            let k = st.entities[i].kind;
            if (k >= ENT_RING_GREEN && k <= ENT_RING_PINK) || k == ENT_RING_DANGER {
                let qx = (st.entities[i].x * 100.0) as! i32;
                let qy = (st.entities[i].y * 100.0) as! i32;
                let qz = (st.entities[i].z * 100.0) as! i32;
                h = splitmix64(h ^ (k as u64) ^ ((qx as u64) << 8) ^ ((qy as u64) << 20) ^ ((qz as u64) << 32));
                h = splitmix64(h ^ ((st.entities[i].target_biome + 7) as u64));
            }
        }
        i = i + 1;
    }
    return h;
}

fn start_clean_run(seed: u64) {
    init_meta_defaults();
    st.icarus_mode = 0;
    st.genesis_mode = 0;
    st.shrink_any = 0;
    st.mut_double_monsters = 0;
    st.mut_no_singleton = 0;
    st.mut_inf_markers = 0;
    st.show_chunk_grid = 0;
    st.arcade_best = 0;
    st.screen = SCREEN_PLAY;
    run_start(seed);
    st.screen = SCREEN_PLAY;
}

fn test_run_director_setup() {
    section("run director floor setup + determinism");
    init_meta_defaults();
    init_meta_defaults();
    start_clean_run(4242);
    expect_eq("run active", st.run_active, 1);
    expect_eq("floor 1", st.run_floor, 1);
    expect_eq("depth 1", st.depth, 1);
    expect_eq("biome matches plan", cur_biome(), st.run_plan[0].biome);
    expect_eq("objective matches plan", st.run_objective, st.run_plan[0].objective);
    expect_eq("decor valid", st.run_decor_valid, 1);
    expect_eq("3 exit rings", active_ring_count(), 3);
    expect_true("risk reward POI exists", count_blocks_of(BLK_MYSTERY_Q) + count_blocks_of(BLK_BLACK_MARKET) >= 1);

    if st.run_objective == OBJ_PURGE {
        expect_true("purge count 3..6", st.run_obj_count >= 3 && st.run_obj_count <= 6);
        expect_eq("purge target set", st.run_target, st.run_obj_count);
        expect_true("purge enemies spawned", count_slot_enemies() >= 1);
        let ei = find_active_slot(RUN_SLOT_OBJ_BASE);
        expect_true("purge objective slot exists", ei >= 0);
        if ei >= 0 {
            expect_eq("purge enemy normalized hp", st.entities[ei].hp, run_enemy_hp(0));
        }
    } else if st.run_objective == OBJ_HIVE {
        expect_true("hive spawners 2..3", st.run_obj_count >= 2 && st.run_obj_count <= 3);
        var hi: i32 = 0;
        var hive_ok: i32 = 1;
        while hi < st.run_obj_count {
            let bx = st.run_obj_pos[hi * 3];
            let by = st.run_obj_pos[hi * 3 + 1];
            let bz = st.run_obj_pos[hi * 3 + 2];
            if get_block(bx, by, bz) != BLK_SPAWNER { hive_ok = 0; }
            hi = hi + 1;
        }
        expect_eq("hive blocks spawned", hive_ok, 1);
    }
    // Any base biome enemies present must be rebalanced to normalized HP.
    var base_found: i32 = 0;
    var base_ok: i32 = 1;
    var bi: i32 = 0;
    while bi < MAX_ENTITIES {
        if st.entities[bi].active != 0 && is_enemy_kind(st.entities[bi].kind) != 0 &&
           st.entities[bi].slot_id >= 0 && st.entities[bi].slot_id < RUN_SLOT_OBJ_BASE {
            base_found = 1;
            if st.entities[bi].max_hp != run_enemy_hp(0) { base_ok = 0; }
        }
        bi = bi + 1;
    }
    if base_found != 0 {
        expect_eq("base enemies rebalanced hp", base_ok, 1);
    }

    let sig1 = run_floor_signature();
    start_clean_run(4242);
    let sig2 = run_floor_signature();
    expect_eq("same seed director deterministic", sig1, sig2);
    start_clean_run(4243);
    let sig3 = run_floor_signature();
    expect_true("different seed director differs", sig1 != sig3);
    run_return_freeplay();
}

fn test_run_floor_advance_and_vectors() {
    section("run floor advance + exit vectors");
    start_clean_run(5555);
    st.run_objective_done = 1;
    st.ring_cd_ms = 0;
    expect_eq("green begin accepted", run_ring_use_begin(ENT_RING_GREEN), 0);
    expect_eq("green pending steps", st.run_pending_steps, 1);
    expect_eq("green pending option", st.run_pending_option, RING_OPT_NEXT);
    let tb2 = st.run_plan[1].biome;
    shrink_into_ex(4, 4, 4, BLK_BLACK_CUBE, tb2, 1, st.px, st.py, st.pz);
    expect_eq("floor advanced to 2", st.run_floor, 2);
    expect_eq("depth advanced to 2", st.depth, 2);
    expect_eq("floor 2 objective from plan", st.run_objective, st.run_plan[1].objective);
    expect_eq("floor 2 objective resets done", st.run_objective_done, 0);
    expect_eq("pending cleared after advance", st.run_pending_steps, 0);
    expect_eq("floor 2 decor valid", st.run_decor_valid, 1);
    expect_eq("floor 2 rings 3", active_ring_count(), 3);

    // Pink deep dive advances +2 and accumulates luck (deterministic from seed).
    start_clean_run(5556);
    st.run_objective_done = 1;
    st.ring_cd_ms = 0;
    st.run_luck = 0;
    expect_eq("pink begin accepted", run_ring_use_begin(ENT_RING_PINK), 0);
    expect_eq("pink pending steps 2", st.run_pending_steps, 2);
    expect_eq("pink pending option dive", st.run_pending_option, RING_OPT_DIVE);
    let tb3 = st.run_plan[2].biome;
    shrink_into_ex(4, 4, 4, BLK_BLACK_CUBE, tb3, 2, st.px, st.py, st.pz);
    expect_eq("deep dive floor 3", st.run_floor, 3);
    expect_eq("deep dive depth 3", st.depth, 3);
    expect_eq("deep dive luck +20", st.run_luck, 20);
    expect_eq("deep dive objective plan 3", st.run_objective, st.run_plan[2].objective);

    // Overdrive clamps past floor 12, sets overdrive, spawns final boss.
    start_clean_run(5557);
    st.run_objective_done = 1;
    st.ring_cd_ms = 0;
    st.run_floor = 11;
    st.run_pending_steps = 3;
    st.run_pending_option = RING_OPT_NEXT;
    let tb12 = st.run_plan[11].biome;
    shrink_into_ex(4, 4, 4, BLK_BLACK_CUBE, tb12, 3, st.px, st.py, st.pz);
    expect_eq("overdrive clamps floor 12", st.run_floor, 12);
    expect_eq("overdrive flag set", st.run_overdrive, 1);
    expect_eq("floor 12 objective boss", st.run_objective, OBJ_BOSS);
    let boss_i = find_active_slot(RUN_SLOT_BOSS);
    expect_true("final boss active in slot 22", boss_i >= 0);
    if boss_i >= 0 {
        expect_eq("final boss kind singularity", st.entities[boss_i].kind, ENT_SINGULARITY);
        expect_eq("final boss scaled hp", st.entities[boss_i].max_hp, run_boss_hp_scaled(1100));
    }
    expect_true("floor 12 red ring spawned", count_active_entities_of_kind(ENT_RING_RED) >= 1);
    st.run_objective_done = 1;
    st.ring_cd_ms = 0;
    expect_eq("red ring opens confirm", run_ring_use_begin(ENT_RING_RED), 1);
    expect_eq("red confirm screen", st.screen, SCREEN_RUN_CONFIRM);
    expect_eq("red confirm mode extract", st.run_confirm_mode, 0);
    run_confirm_yes();
    expect_eq("floor 12 victory end kind", st.run_end_kind, RUN_END_VICTORY);
    expect_eq("victory run inactive", st.run_active, 0);
    expect_eq("victory summary screen", st.screen, SCREEN_RUN_SUMMARY);
    run_return_freeplay();

    // Memory option effects.
    start_clean_run(5558);
    st.hp = 50;
    st.gold = 40;
    run_apply_option(RING_OPT_SIDE);
    expect_eq("side option heals 15%", st.hp, 65);
    expect_eq("side option +20 gold", st.gold, 60);
    run_apply_option(RING_OPT_DIVE);
    expect_eq("dive option luck +20", st.run_luck, 20);
    run_apply_option(RING_OPT_DANGER);
    expect_true("danger option adds curse", st.run_curse_mask != 0);
    expect_eq("danger option luck +30", st.run_luck, 50);
    run_return_freeplay();
}

fn test_run_objectives() {
    section("run objectives (purge/hive/vault/shrine/trial/camp/boss)");
    // PURGE completion (mark cleared, reward heal/ammo/gold).
    start_clean_run(5561);
    st.run_objective = OBJ_PURGE;
    st.run_objective_done = 0;
    st.run_obj_count = 2;
    st.run_target = 2;
    mark_entity_cleared(cur_seed(), RUN_SLOT_OBJ_BASE);
    mark_entity_cleared(cur_seed(), RUN_SLOT_OBJ_BASE + 1);
    st.gold = 40;
    st.hp = 50;
    st.ammo[WEP_PLASMA] = 0;
    run_check_objective();
    expect_eq("purge objective completes", st.run_objective_done, 1);
    expect_eq("purge clear gold", st.gold, 70);
    expect_eq("purge clear heal 10%", st.hp, 60);
    expect_eq("purge clear refills 25% plasma", st.ammo[WEP_PLASMA], 10);

    // HIVE completion via breaking spawners.
    start_clean_run(5563);
    locate_air_block();
    st.run_objective = OBJ_HIVE;
    st.run_objective_done = 0;
    st.run_obj_count = 1;
    st.run_target = 1;
    st.run_obj_pos[0] = g_abx;
    st.run_obj_pos[1] = g_aby;
    st.run_obj_pos[2] = g_abz;
    set_block(g_abx, g_aby, g_abz, BLK_SPAWNER);
    run_check_objective();
    expect_eq("hive not done while spawner lives", st.run_objective_done, 0);
    break_block_at(g_abx, g_aby, g_abz);
    expect_eq("hive spawner broken to air", get_block(g_abx, g_aby, g_abz), BLK_AIR);
    expect_eq("hive done after break", st.run_objective_done, 1);

    // VAULT door unlock with key.
    start_clean_run(5564);
    locate_air_block();
    st.run_objective = OBJ_VAULT;
    st.run_objective_done = 0;
    st.run_obj_count = 1;
    st.run_target = 1;
    st.run_vault_open = 0;
    st.run_obj_pos[0] = g_abx;
    st.run_obj_pos[1] = g_aby;
    st.run_obj_pos[2] = g_abz;
    set_block(g_abx, g_aby, g_abz, BLK_LOCKED_DOOR);
    st.keys = 1;
    expect_eq("vault door helper handles", run_use_vault_door(g_abx, g_aby, g_abz), 1);
    expect_eq("vault key consumed", st.keys, 0);
    expect_eq("vault door opened air", get_block(g_abx, g_aby, g_abz), BLK_AIR);
    expect_eq("vault objective done", st.run_objective_done, 1);
    expect_eq("vault open flag", st.run_vault_open, 1);

    // SHRINE altar opens relic offer.
    start_clean_run(5565);
    locate_air_block();
    st.run_objective = OBJ_SHRINE;
    st.run_objective_done = 0;
    st.run_obj_count = 1;
    st.run_target = 1;
    st.run_obj_pos[0] = g_abx;
    st.run_obj_pos[1] = g_aby;
    st.run_obj_pos[2] = g_abz;
    set_block(g_abx, g_aby, g_abz, BLK_TOME);
    expect_eq("shrine altar handled", run_use_shrine_altar(g_abx, g_aby, g_abz), 1);
    expect_eq("shrine altar cleared", get_block(g_abx, g_aby, g_abz), BLK_AIR);
    expect_eq("shrine objective done", st.run_objective_done, 1);
    expect_eq("shrine opens relic screen", st.screen, SCREEN_RELIC);
    expect_eq("shrine offer ctx", st.run_offer_ctx, OFFER_SHRINE);
    expect_eq("shrine skip closes", run_relic_skip(), 1);
    expect_eq("shrine back to play", st.screen, SCREEN_PLAY);

    // TRIAL timer completion + wave thresholds.
    start_clean_run(5566);
    st.run_objective = OBJ_TRIAL;
    st.run_objective_done = 0;
    st.run_objective_timer_ms = 0;
    st.run_obj_count = 0;
    st.run_target = 0;
    run_spawn_floor_entities();
    expect_eq("trial timer initialized 45s", st.run_objective_timer_ms, 45000);
    expect_eq("trial count initial 1", st.run_obj_count, 1);
    run_tick(20000);
    expect_eq("trial timer after 20s", st.run_objective_timer_ms, 25000);
    expect_eq("trial wave expands at 30s left", st.run_obj_count, 2);
    expect_eq("trial not done early", st.run_objective_done, 0);
    run_tick(11000);
    expect_eq("trial timer after 31s", st.run_objective_timer_ms, 14000);
    expect_eq("trial wave expands at 15s left", st.run_obj_count, 3);
    run_tick(15000);
    expect_eq("trial timer clamps 0", st.run_objective_timer_ms, 0);
    expect_eq("trial completes at timer 0", st.run_objective_done, 1);

    // CAMP heals once and completes.
    start_clean_run(5567);
    st.run_objective = OBJ_CAMP;
    st.run_objective_done = 0;
    st.run_camp_used = 0;
    st.run_obj_count = 1;
    st.run_target = 1;
    st.hp = 40;
    st.gold = 40;
    run_spawn_floor_entities();
    expect_eq("camp used flag", st.run_camp_used, 1);
    expect_eq("camp heals 25% then objective 10%", st.hp, 75);
    expect_eq("camp objective done", st.run_objective_done, 1);
    expect_eq("camp clear gold", st.gold, 70);

    // BOSS objective completion opens boss relic offer.
    start_clean_run(5562);
    st.run_objective = OBJ_BOSS;
    st.run_objective_done = 0;
    st.run_obj_count = 1;
    st.run_target = 1;
    mark_entity_cleared(cur_seed(), RUN_SLOT_BOSS);
    run_check_objective();
    expect_eq("boss objective done", st.run_objective_done, 1);
    expect_eq("boss offer opened", st.screen, SCREEN_RELIC);
    expect_eq("boss offer ctx", st.run_offer_ctx, OFFER_BOSS);
    expect_eq("boss offer pending ctx", st.run_pending_offer, OFFER_BOSS);
    run_relic_skip();
    expect_eq("boss offer skip closes", st.screen, SCREEN_PLAY);
    run_return_freeplay();
}

fn test_run_relic_sim_hooks() {
    section("run relic simulation hooks");
    // Outgoing damage modifiers: Glass Cannon +50%, Cryo frozen +20%.
    start_clean_run(6001);
    run_add_relic(RELIC_GLASS_CANNON);
    let e1 = spawn_entity(ENT_RAT, 5.5, 5.5, 5.5, 100, -1, 0);
    expect_true("damage target spawned", e1 >= 0);
    damage_entity(e1, 10, 0);
    expect_eq("glass cannon outgoing 15", st.entities[e1].hp, 85);
    run_add_relic(RELIC_CRYO_FRACTAL);
    let e2 = spawn_entity(ENT_RAT, 5.5, 5.5, 5.5, 100, -1, 0);
    st.entities[e2].freeze_ms = 1000;
    damage_entity(e2, 10, 0);
    expect_eq("frozen bonus 15*1.2=18", st.entities[e2].hp, 82);
    run_add_relic(RELIC_VAMPIRIC_NANITES);
    st.hp = 20;
    let e3 = spawn_entity(ENT_RAT, 5.5, 5.5, 5.5, 1000, -1, 0);
    damage_entity(e3, 100, 0);
    expect_eq("lifesteal heals 9 (6% of 150)", st.hp, 29);
    expect_eq("lifesteal accumulator", st.run_lifesteal_acc, 900);
    let e4 = spawn_entity(ENT_RAT, 5.5, 5.5, 5.5, 1000, -1, 0);
    damage_entity(e4, 100, 0);
    expect_eq("lifesteal capped 10 hp/s", st.hp, 30);
    expect_eq("lifesteal accumulator capped", st.run_lifesteal_acc, 1000);

    // Marker Beacon damage near marker.
    start_clean_run(6002);
    run_add_relic(RELIC_MARKER_BEACON);
    st.markers[0].used = 1;
    st.markers[0].depth = st.depth;
    st.markers[0].px = 8.5;
    st.markers[0].py = 8.5;
    st.markers[0].pz = 8.5;
    let em = spawn_entity(ENT_RAT, 8.5, 8.5, 8.5, 100, -1, 0);
    damage_entity(em, 10, 0);
    expect_eq("marker beacon +10% dmg", st.entities[em].hp, 89);

    // Event Horizon AoE radius +50% only when pulling.
    start_clean_run(6003);
    let nearc = spawn_entity(ENT_RAT, 4.5, 8.5, 4.5, 100, -1, 0);
    let farc = spawn_entity(ENT_RAT, 12.5, 8.5, 4.5, 100, -1, 0);
    explosion_at(4.5, 8.5, 4.5, 6.5, 50, 0, 1, pack_rgb(200, 80, 255), -1, 0);
    expect_eq("base radius hits near enemy", st.entities[nearc].hp, 50);
    expect_eq("base radius misses far enemy at 8", st.entities[farc].hp, 100);
    run_add_relic(RELIC_EVENT_HORIZON);
    let farc2 = spawn_entity(ENT_RAT, 12.5, 8.5, 4.5, 100, -1, 0);
    explosion_at(4.5, 8.5, 4.5, 6.5, 50, 0, 1, pack_rgb(200, 80, 255), -1, 0);
    expect_eq("event horizon radius 9.75 hits far enemy", st.entities[farc2].hp, 50);

    // Overclock fire rate + ammo cost.
    start_clean_run(6004);
    run_add_relic(RELIC_OVERCLOCK);
    st.weapon = WEP_PLASMA;
    st.wep_unlocked[WEP_PLASMA] = 1;
    st.ammo[WEP_PLASMA] = 20;
    st.fire_cd_ms = 0;
    fire_weapon(0);
    expect_eq("overclock plasma cooldown 146", st.fire_cd_ms, 146);
    expect_eq("overclock plasma ammo cost 2", st.ammo[WEP_PLASMA], 18);

    // Recursion Engine every 4th shot repeats at 50% damage.
    start_clean_run(6005);
    run_add_relic(RELIC_RECURSION_ENGINE);
    st.weapon = WEP_PLASMA;
    st.wep_unlocked[WEP_PLASMA] = 1;
    st.ammo[WEP_PLASMA] = 20;
    st.run_shot_counter = 3;
    st.fire_cd_ms = 0;
    fire_weapon(0);
    expect_eq("recursion 4th shot spawns 2", count_active_shots(), 2);
    var has24: i32 = 0;
    var has12: i32 = 0;
    var si: i32 = 0;
    while si < MAX_SHOTS {
        if st.shots[si].active != 0 && st.shots[si].from_player != 0 {
            if st.shots[si].dmg == 24 { has24 = 1; }
            if st.shots[si].dmg == 12 { has12 = 1; }
        }
        si = si + 1;
    }
    expect_eq("recursion base shot 24", has24, 1);
    expect_eq("recursion echo shot 12", has12, 1);

    // Tomeworm boon + XP and boon expiry.
    start_clean_run(6006);
    run_add_relic(RELIC_TOMEWORM);
    run_on_tome_first_read();
    expect_eq("tomeworm boon value 20", st.run_boon_val, 20);
    expect_eq("tomeworm boon damage", st.run_dmg_pct, 20);
    expect_eq("tomeworm bonus xp", st.score_xp, 30);
    run_reset_floor_transient();
    run_recompute_stats();
    expect_eq("boon cleared on floor transition", st.run_boon_val, 0);
    expect_eq("boon damage cleared after recompute", st.run_dmg_pct, 0);

    // Spawner Parasite reward on break.
    start_clean_run(6007);
    run_add_relic(RELIC_SPAWNER_PARASITE);
    locate_air_block();
    set_block(g_abx, g_aby, g_abz, BLK_SPAWNER);
    st.gold = 40;
    break_block_at(g_abx, g_aby, g_abz);
    expect_eq("spawner parasite gold +30", st.gold, 70);
    expect_true("spawner parasite ammo box dropped", count_active_entities_of_kind(ENT_AMMO) >= 1);

    // Upgrade collection triggers recompute (evolution unlock).
    start_clean_run(6018);
    st.weapon = WEP_PLASMA;
    st.wep_dmg_lvl[WEP_PLASMA] = 2;
    run_add_relic(RELIC_RECURSION_ENGINE);
    expect_eq("evo locked at weapon lvl 2", run_has_evo(EVO_PLASMA_STORM), 0);
    locate_air_block();
    set_block(g_abx, g_aby, g_abz, BLK_UPG_DMG);
    collect_upgrade_block(g_abx, g_aby, g_abz, BLK_UPG_DMG);
    expect_eq("upgrade block cleared", get_block(g_abx, g_aby, g_abz), BLK_AIR);
    expect_eq("upgrade recompute unlocks evo", run_has_evo(EVO_PLASMA_STORM), 1);

    // Revive consumes once, grants invuln, then lethal ends run with cause.
    start_clean_run(6008);
    run_add_relic(RELIC_ICARUS_FEATHER);
    expect_eq("icarus grants revive 1", st.run_revive, 1);
    st.shields = 0; st.armor = 0; st.hp = 100;
    damage_player(1000);
    expect_eq("revive keeps run active", st.run_active, 1);
    expect_eq("revive sets hp 1", st.hp, 1);
    expect_eq("revive consumed", st.run_revive, 0);
    expect_eq("revive used counter", st.run_revives_used, 1);
    expect_eq("revive invuln 2s", st.run_invuln_ms, 2000);
    damage_player(100);
    expect_eq("invuln blocks followup damage", st.hp, 1);
    run_recompute_stats();
    expect_eq("recompute preserves consumed revive", st.run_revive, 0);
    st.run_invuln_ms = 0;
    st.run_end_cause = RUN_CAUSE_HAZARD;
    damage_player(100);
    expect_eq("lethal ends run", st.run_active, 0);
    expect_eq("death summary screen", st.screen, SCREEN_RUN_SUMMARY);
    expect_eq("death end kind", st.run_end_kind, RUN_END_DEATH);
    expect_eq("death cause preserved hazard", st.run_end_cause, RUN_CAUSE_HAZARD);
    expect_eq("death status", st.run_status, RUN_STATUS_DEAD);
    run_return_freeplay();

    // Self-damage (Dark Hole blood pact) records SELF cause on lethal.
    start_clean_run(6009);
    st.weapon = WEP_DARKHOLE;
    st.wep_unlocked[WEP_DARKHOLE] = 1;
    st.ammo[WEP_DARKHOLE] = 5;
    st.shields = 0; st.armor = 0; st.hp = 50;
    st.fire_cd_ms = 0;
    fire_weapon(1);
    expect_eq("dark hole self kill ends run", st.run_active, 0);
    expect_eq("dark hole self cause", st.run_end_cause, RUN_CAUSE_SELF);
    expect_eq("dark hole self screen summary", st.screen, SCREEN_RUN_SUMMARY);
    run_return_freeplay();

    // Gold multiplier + earned tracking.
    start_clean_run(6010);
    run_add_relic(RELIC_SCAVENGER);
    st.gold = 40;
    st.run_gold_earned = 0;
    add_gold(10);
    expect_eq("scavenger gold +15", st.gold, 55);
    expect_eq("gold earned tracks actual gain", st.run_gold_earned, 15);
    st.level = 20;
    st.xp = 0;
    award_xp(100);
    expect_eq("level 20 xp converted to gold with gold pct", st.gold, 70);
    expect_eq("level 20 xp reset", st.xp, 0);
    run_return_freeplay();

    // Boss/enemy scaling + curse/shard stacking.
    start_clean_run(6011);
    expect_eq("floor 1 enemy hp 35", run_enemy_hp(0), 35);
    st.run_floor = 5;
    run_recompute_stats();
    expect_eq("floor 5 enemy hp 71", run_enemy_hp(0), 71);
    expect_eq("floor 5 enemy attack 11", run_enemy_attack_dmg(6, 0), 11);
    expect_eq("floor 5 boss attack 11", run_enemy_attack_dmg(6, 1), 11);
    run_add_curse(CURSE_BOSS_ENRAGE);
    expect_eq("boss enrage hp pct", st.run_boss_hp_pct, 25);
    expect_eq("boss enrage not player boss dmg", st.run_boss_dmg_pct, 0);
    expect_eq("boss enrage scaled hp 525", run_boss_hp_scaled(420), 525);
    expect_eq("boss enrage attack 13", run_enemy_attack_dmg(6, 1), 13);
    run_add_relic(RELIC_SINGULARITY_SHARD);
    expect_eq("shard boss hp pct +15", st.run_boss_hp_pct, 40);
    expect_eq("shard boss dmg pct 25", st.run_boss_dmg_pct, 25);
    expect_eq("shard+enrage boss hp 588", run_boss_hp_scaled(420), 588);
    run_return_freeplay();

    // Scaled shop prices across buy + upgrade + floor scaling.
    start_clean_run(6012);
    run_add_relic(RELIC_SCAVENGER);
    expect_eq("scavenger price 100 -> 120", run_price(100), 120);
    st.gold = 200;
    handle_buy_action(1);
    expect_eq("buy 1 spends scaled 120", st.gold, 80);
    expect_eq("buy 1 adds cannon ammo", st.ammo[WEP_CANNON], 20);
    handle_buy_action(10);
    expect_eq("insufficient scaled buy leaves gold", st.gold, 80);
    handle_upgrade_action(10);
    expect_eq("insufficient scaled upgrade leaves gold", st.gold, 80);
    expect_eq("failed upgrade leaves regen", st.hp_regen, 0);
    st.gold = 120;
    handle_upgrade_action(10);
    expect_eq("upgrade 10 spends 120", st.gold, 0);
    expect_eq("upgrade 10 increments hp regen", st.hp_regen, 1);
    st.run_floor = 4;
    run_recompute_stats();
    expect_eq("floor scaling price 100 -> 165", run_price(100), 165);
    run_return_freeplay();

    // Marker costs (beacon free, fractal static double).
    start_clean_run(6013);
    run_add_relic(RELIC_MARKER_BEACON);
    expect_eq("beacon marker cost 0", run_marker_cost(10), 0);
    st.gold = 40;
    st.markers[0].used = 0;
    drop_marker(0);
    expect_eq("beacon drop keeps gold", st.gold, 40);
    expect_eq("beacon drop marks marker", st.markers[0].used, 1);
    start_clean_run(6014);
    run_add_curse(CURSE_FRACTAL_STATIC);
    expect_eq("static marker cost doubles", run_marker_cost(10), 20);
    st.gold = 40;
    st.markers[0].used = 0;
    drop_marker(0);
    expect_eq("static drop spends 20", st.gold, 20);
    expect_eq("static drop marks marker", st.markers[0].used, 1);
    run_return_freeplay();

    // Gravity Well telekinesis damage + shortened cooldown; warp blocked.
    start_clean_run(6015);
    run_add_relic(RELIC_GRAVITY_WELL);
    let et = spawn_entity(ENT_RAT, st.px, st.py, st.pz, 100, -1, 0);
    st.hp = 100;
    trigger_telekinesis();
    expect_eq("gravity well damages enemy 20", st.entities[et].hp, 80);
    expect_true("gravity well telekinesis cooldown <= base", st.telekinesis_ms <= 420);
    st.markers[0].used = 1;
    st.markers[0].depth = st.depth;
    let d_before = st.depth;
    expect_eq("warp blocked in run", warp_to_marker(0), 0);
    expect_eq("warp blocked keeps depth", st.depth, d_before);

    // Grow out in run requests extract instead of growing.
    start_clean_run(6016);
    st.run_objective_done = 0;
    grow_out_axis(st.px, st.py, st.pz);
    expect_eq("grow sealed keeps play", st.screen, SCREEN_PLAY);
    st.run_objective_done = 1;
    grow_out_axis(st.px, st.py, st.pz);
    expect_eq("grow with objective opens confirm", st.screen, SCREEN_RUN_CONFIRM);
    expect_eq("grow does not change depth", st.depth, 1);
    run_cancel_confirm();
    expect_eq("cancel confirm returns play", st.screen, SCREEN_PLAY);

    // Arcade Token gold + 600 reward offer.
    start_clean_run(6017);
    run_add_relic(RELIC_ARCADE_TOKEN);
    st.screen = SCREEN_PLAY;
    st.arcade_active = 1;
    st.arcade_score = 0;
    st.arcade_hits = 0;
    st.arcade_target = 0;
    st.run_arcade_rewarded = 0;
    st.gold = 40;
    handle_arcade_tap(0);
    expect_eq("arcade hit score 100", st.arcade_score, 100);
    expect_eq("arcade token adds +20 gold", st.gold, 60);
    st.arcade_target = 0;
    st.arcade_score = 500;
    handle_arcade_tap(0);
    expect_eq("arcade score 600", st.arcade_score, 600);
    expect_eq("arcade token reward opens relic", st.screen, SCREEN_RELIC);
    expect_eq("arcade rewarded flag", st.run_arcade_rewarded, 1);
    expect_eq("arcade closes active", st.arcade_active, 0);
    expect_eq("arcade offer ctx", st.run_offer_ctx, OFFER_ARCADE);
    run_relic_skip();
    expect_eq("arcade skip returns play", st.screen, SCREEN_PLAY);

    // Ammo drought / hollow world / exposed core curse hooks.
    start_clean_run(6019);
    run_add_curse(CURSE_AMMO_DROUGHT);
    expect_eq("ammo drought pickup 10 -> 5", run_ammo_pickup_amt(10), 5);
    expect_eq("ammo drought full 40 -> 20", run_ammo_pickup_full(40), 20);
    run_add_curse(CURSE_HOLLOW_WORLD);
    expect_eq("hollow world blocks health drops", run_allow_health_drop(), 0);
    run_add_curse(CURSE_EXPOSED_CORE);
    expect_eq("exposed core hp pct", st.run_hp_bonus, -25);
    expect_true("exposed core max hp 75", st.max_hp == 75);
    run_return_freeplay();
}

fn test_run_integration_regressions() {
    section("run integration regressions");

    // Reloading the same chunk must not redecorate blocks (no POI respawn).
    start_clean_run(7101);
    let poi_before = count_blocks_of(BLK_MYSTERY_Q) + count_blocks_of(BLK_BLACK_MARKET);
    expect_true("poi exists before reload", poi_before >= 1);
    var poi_x: i32 = -1;
    var poi_y: i32 = -1;
    var poi_z: i32 = -1;
    var sy: i32 = 0;
    while sy < 16 && poi_x < 0 {
        var sz: i32 = 0;
        while sz < 16 && poi_x < 0 {
            var sx: i32 = 0;
            while sx < 16 && poi_x < 0 {
                let b = get_block(sx, sy, sz);
                if b == BLK_MYSTERY_Q || b == BLK_BLACK_MARKET {
                    poi_x = sx; poi_y = sy; poi_z = sz;
                }
                sx = sx + 1;
            }
            sz = sz + 1;
        }
        sy = sy + 1;
    }
    if poi_x >= 0 {
        break_block_at(poi_x, poi_y, poi_z);
    }
    let poi_after_break = count_blocks_of(BLK_MYSTERY_Q) + count_blocks_of(BLK_BLACK_MARKET);
    expect_eq("poi removed on break", poi_after_break, poi_before - 1);
    load_current_chunk();
    let poi_after_reload = count_blocks_of(BLK_MYSTERY_Q) + count_blocks_of(BLK_BLACK_MARKET);
    expect_eq("same chunk reload keeps poi removed", poi_after_reload, poi_after_break);
    expect_eq("same chunk reload keeps decor valid", st.run_decor_valid, 1);
    expect_eq("same chunk reload still spawns 3 rings", active_ring_count(), 3);

    // Chunk Cartographer must not permanently flip the freeplay grid setting.
    start_clean_run(7102);
    st.show_chunk_grid = 0;
    st.keys = 0;
    run_add_relic(RELIC_CHUNK_CARTOGRAPHER);
    run_apply_floor_entry_effects();
    expect_eq("cartographer grants key", st.keys, 1);
    expect_eq("cartographer leaves grid setting untouched", st.show_chunk_grid, 0);
    run_return_freeplay();
    expect_eq("freeplay grid setting still off", st.show_chunk_grid, 0);

    // Ascension 0..3 progression: victories at current max unlock the next tier.
    init_meta_defaults();
    st.meta_dust = 500;
    expect_eq("ascension unlock bought", run_meta_buy(META_UNLOCK_ASCENSION), 1);
    expect_eq("ascension max starts 1", st.meta_ascension_max, 1);
    st.screen = SCREEN_PLAY;
    run_start(7201);
    run_finish(RUN_END_VICTORY, RUN_CAUSE_UNKNOWN);
    expect_eq("victory at A0 keeps max 1", st.meta_ascension_max, 1);
    st.meta_ascension = 1;
    st.screen = SCREEN_PLAY;
    run_start(7202);
    run_finish(RUN_END_VICTORY, RUN_CAUSE_UNKNOWN);
    expect_eq("victory at A1 unlocks A2", st.meta_ascension_max, 2);
    st.meta_ascension = 2;
    st.screen = SCREEN_PLAY;
    run_start(7203);
    run_finish(RUN_END_VICTORY, RUN_CAUSE_UNKNOWN);
    expect_eq("victory at A2 unlocks A3", st.meta_ascension_max, 3);
    st.meta_ascension = 3;
    st.screen = SCREEN_PLAY;
    run_start(7204);
    run_finish(RUN_END_VICTORY, RUN_CAUSE_UNKNOWN);
    expect_eq("victory at A3 caps max 3", st.meta_ascension_max, 3);
    run_meta_cycle_ascension();
    expect_eq("A3 cycles to A0", st.meta_ascension, 0);
    run_meta_cycle_ascension();
    expect_eq("A0 cycles to A1", st.meta_ascension, 1);
    run_return_freeplay();

    // A1/A2/A3 modifiers fold into recomputed stats.
    init_meta_defaults();
    st.meta_unlock_mask = st.meta_unlock_mask | ((1 as u32) << (META_UNLOCK_ASCENSION as u32));
    st.meta_ascension_max = 3;
    st.meta_ascension = 3;
    st.screen = SCREEN_PLAY;
    run_start(7301);
    expect_eq("A3 adds enemy hp pct", st.run_enemy_hp_pct, 10);
    expect_eq("A3 blocks health drops", run_allow_health_drop(), 0);
    expect_eq("A2 adds ascension price pct on floor 1", st.run_price_pct, 15);
    expect_eq("A3 ascension price base 100 -> 115", run_price(100), 115);
    run_return_freeplay();
}

// ---------------------------------------------------------------------------
// Part II (§16–§17): growth continuity, multi-scale map, floor-7 objectives
// ---------------------------------------------------------------------------
fn t_bytes_has(s: const u8[:], part: const u8[:]) -> i32 {
    let n = s.len as! i32;
    let pn = part.len as! i32;
    if pn <= 0 { return 1; }
    var i: i32 = 0;
    while i + pn <= n {
        var j: i32 = 0;
        var ok: i32 = 1;
        while j < pn {
            if s[i + j] != part[j] { ok = 0; j = pn; } else { j = j + 1; }
        }
        if ok != 0 { return 1; }
        i = i + 1;
    }
    return 0;
}

fn t_msg_has(part: const u8[:]) -> i32 {
    return t_bytes_has(st.msg_buf[0..st.msg_len], part);
}

fn t_prompt_has(part: const u8[:]) -> i32 {
    return t_bytes_has(st.run_ring_prompt[0..st.run_ring_prompt_len], part);
}

fn t_delta_sig() -> u64 {
    var h = splitmix64(0x51A7E5);
    var i: i32 = 0;
    while i < MAX_DELTAS {
        if st.deltas[i].used != 0 {
            h = splitmix64(h ^ st.deltas[i].seed);
            h = splitmix64(h ^ ((st.deltas[i].bx as u64) << 8) ^
                               ((st.deltas[i].by as u64) << 16) ^
                               ((st.deltas[i].bz as u64) << 24) ^
                               ((st.deltas[i].blk as u64) << 32));
        }
        i = i + 1;
    }
    return h;
}

fn t_delta_count() -> i32 {
    var cnt: i32 = 0;
    var i: i32 = 0;
    while i < MAX_DELTAS {
        if st.deltas[i].used != 0 { cnt = cnt + 1; }
        i = i + 1;
    }
    return cnt;
}

fn t_core_fingerprint() -> u64 {
    var h = splitmix64(0xA11CE5);
    h = splitmix64(h ^ ((st.depth + 1000) as u64));
    h = splitmix64(h ^ ((st.px * 1000.0) as u64));
    h = splitmix64(h ^ ((st.py * 1000.0) as u64));
    h = splitmix64(h ^ ((st.pz * 1000.0) as u64));
    h = splitmix64(h ^ cur_seed());
    h = splitmix64(h ^ ((st.run_floor as u64) << 8) ^ (st.run_objective as u64));
    h = splitmix64(h ^ (st.autosave_dirty as u64) ^ ((st.delta_head as u64) << 4));
    var i: i32 = 0;
    while i < CHUNK_VOL {
        h = splitmix64(h ^ (st.blocks[i] as u64) ^ ((i as u64) << 8));
        i = i + 1;
    }
    i = 0;
    while i < MAX_DELTAS {
        if st.deltas[i].used != 0 {
            h = splitmix64(h ^ st.deltas[i].seed ^ ((i as u64) << 12));
        }
        i = i + 1;
    }
    i = 0;
    while i < MAX_ENTITIES {
        if st.entities[i].active != 0 {
            h = splitmix64(h ^ (st.entities[i].kind as u64) ^
                           ((st.entities[i].slot_id as u64) << 8));
        }
        i = i + 1;
    }
    i = 0;
    while i < MAX_MARKERS {
        if st.markers[i].used != 0 {
            h = splitmix64(h ^ (st.markers[i].depth as u64) ^
                           ((st.markers[i].is_long as u64) << 16));
        }
        i = i + 1;
    }
    return h;
}

fn t_poi_find(cat: i32, kind: i32, bx: i32, by: i32, bz: i32) -> i32 {
    let n = map_poi_count();
    var i: i32 = 0;
    while i < n {
        let p = map_poi_at(i);
        if p.cat == cat && (kind < 0 || p.kind == kind) &&
           p.bx == bx && p.by == by && p.bz == bz {
            return 1;
        }
        i = i + 1;
    }
    return 0;
}

fn t_air_flood_mark(mark: u8[4096]&) -> i32 {
    var i: i32 = 0;
    while i < 4096 { mark[i] = 0; i = i + 1; }
    var sx: i32 = -1;
    var sy: i32 = 0;
    var sz: i32 = 0;
    if get_block(8, 3, 5) == BLK_AIR {
        sx = 8; sy = 3; sz = 5;
    }
    if sx < 0 {
        var y: i32 = 0;
        while y < 16 && sx < 0 {
            var z: i32 = 0;
            while z < 16 && sx < 0 {
                var x: i32 = 0;
                while x < 16 && sx < 0 {
                    if get_block(x, y, z) == BLK_AIR {
                        sx = x; sy = y; sz = z;
                    }
                    x = x + 1;
                }
                z = z + 1;
            }
            y = y + 1;
        }
    }
    if sx < 0 { return 0; }
    var q: i32[4096] = [0; 4096];
    let sid = b_idx(sx, sy, sz);
    mark[sid] = 1;
    q[0] = sid;
    var head: i32 = 0;
    var tail: i32 = 1;
    while head < tail {
        let cid = q[head];
        head = head + 1;
        let x = cid & 15;
        let z = (cid >> 4) & 15;
        let y = (cid >> 8) & 15;
        var dir: i32 = 0;
        while dir < 6 {
            var nx = x; var ny = y; var nz = z;
            if dir == 0 { nx = x + 1; }
            else if dir == 1 { nx = x - 1; }
            else if dir == 2 { ny = y + 1; }
            else if dir == 3 { ny = y - 1; }
            else if dir == 4 { nz = z + 1; }
            else { nz = z - 1; }
            if nx >= 0 && nx < 16 && ny >= 0 && ny < 16 && nz >= 0 && nz < 16 {
                let nid = b_idx(nx, ny, nz);
                if mark[nid] == 0 && get_block(nx, ny, nz) == BLK_AIR {
                    mark[nid] = 1;
                    if tail < 4096 { q[tail] = nid; tail = tail + 1; }
                }
            }
            dir = dir + 1;
        }
    }
    return tail;
}

fn t_cell_reachable_air(bx: i32, by: i32, bz: i32) -> i32 {
    var mark: u8[4096] = [0; 4096];
    let n = t_air_flood_mark(mark);
    if n <= 0 { return 0; }
    if get_block(bx, by, bz) == BLK_AIR {
        return if mark[b_idx(bx, by, bz)] != 0 { 1 } else { 0 };
    }
    // Solid target: at least one open neighbor must be in the reachable component.
    var dir: i32 = 0;
    while dir < 6 {
        var nx = bx; var ny = by; var nz = bz;
        if dir == 0 { nx = bx + 1; }
        else if dir == 1 { nx = bx - 1; }
        else if dir == 2 { ny = by + 1; }
        else if dir == 3 { ny = by - 1; }
        else if dir == 4 { nz = bz + 1; }
        else { nz = bz - 1; }
        if nx >= 0 && nx < 16 && ny >= 0 && ny < 16 && nz >= 0 && nz < 16 {
            if get_block(nx, ny, nz) == BLK_AIR && mark[b_idx(nx, ny, nz)] != 0 {
                return 1;
            }
        }
        dir = dir + 1;
    }
    return 0;
}

fn t_entity_cell_free_of_others(obj_cat: i32) -> i32 {
    // Checks the hidden objective target cell does not overlap rings/entities.
    let bx = clamp_i(st.run_obj_pos[0], 0, 15);
    let by = clamp_i(st.run_obj_pos[1], 0, 15);
    let bz = clamp_i(st.run_obj_pos[2], 0, 15);
    var i: i32 = 0;
    while i < MAX_ENTITIES {
        if st.entities[i].active != 0 {
            if ffloor(st.entities[i].x) == bx && ffloor(st.entities[i].y) == by &&
               ffloor(st.entities[i].z) == bz {
                return 0;
            }
        }
        i = i + 1;
    }
    let _ = obj_cat;
    return 1;
}

fn t_test_growth() {
    section("growth continuity + boundary + shrink-back");

    // All six explicit exit faces from a child frame at center: one level out,
    // clear air outside the exited block cell, yaw/pitch preserved, solid-parent
    // velocity zeroed.
    var face: i32 = 0;
    while face < 6 {
        reset_game(TEST_SEED);
        st.ring_cd_ms = 0;
        shrink_into_ex(8, 8, 8, BLK_BLACK_CUBE, -1, 1, 8.5, 8.5, 8.5);
        expect_eq("face child depth", st.depth, 1);
        let exb = st.px;
        let _ = exb;
        st.ring_cd_ms = 0;
        st.yaw = 0.73;
        st.pitch = 0.19;
        st.roll = 0.05;
        st.vx = 1.2; st.vy = -0.7; st.vz = 0.4;
        var gx: f64 = 8.0;
        var gy: f64 = 8.0;
        var gz: f64 = 8.0;
        if face == 0 { gx = 20.0; }
        else if face == 1 { gx = -4.0; }
        else if face == 2 { gy = 20.0; }
        else if face == 3 { gy = -4.0; }
        else if face == 4 { gz = 20.0; }
        else { gz = -4.0; }
        st.msg_ms = 0;
        grow_out_axis(gx, gy, gz);
        expect_eq("face grow depth -1", st.depth, 0);
        expect_eq("face grow collision free", point_collides(st.px, st.py, st.pz), 0);
        // Exited cell is frame(1) coords (8,8,8); player must not be in it.
        let in_exited = ffloor(st.px) == 8 && ffloor(st.py) == 8 && ffloor(st.pz) == 8;
        if in_exited {
            // Only possible if parent chunk shifted; depth-0 frame would have moved.
            expect_true("face grow parent chunk moved rather than inside", get_frame(0).bx != 8 || get_frame(0).by != 7 || get_frame(0).bz != 8);
        }
        expect_true("face grow yaw preserved", fabs(st.yaw - 0.73) < 0.000001);
        expect_true("face grow pitch preserved", fabs(st.pitch - 0.19) < 0.000001);
        expect_eq("face grow solid parent vx zero", st.vx, 0.0);
        expect_eq("face grow solid parent vy zero", st.vy, 0.0);
        expect_eq("face grow solid parent vz zero", st.vz, 0.0);
        expect_eq("face grow status scale", t_msg_has("Grew out 16x ->"), 1);
        face = face + 1;
    }

    // Air-parent growth damps velocity (0.35x) instead of zeroing.
    reset_game(TEST_SEED);
    st.ring_cd_ms = 0;
    shrink_into_ex(8, 8, 8, BLK_AIR, -1, 1, 8.5, 8.5, 8.5);
    st.ring_cd_ms = 0;
    st.vx = 2.0; st.vy = -1.0; st.vz = 0.5;
    grow_out_axis(20.0, 8.0, 8.0);
    expect_eq("air parent depth out", st.depth, 0);
    expect_eq("air parent collision free", point_collides(st.px, st.py, st.pz), 0);
    expect_true("air parent vx damped", fabs(st.vx - 0.7) < 0.000001);
    expect_true("air parent vy damped", fabs(st.vy - (-0.35)) < 0.000001);
    expect_true("air parent vz damped", fabs(st.vz - 0.175) < 0.000001);

    // Parent chunk edge blocks (bx/by/bz near 0/15) still land in clear space
    // outside the exited cell, using neighbor resolver when needed.
    reset_game(TEST_SEED);
    st.ring_cd_ms = 0;
    shrink_into_ex(15, 15, 15, BLK_BLACK_CUBE, -1, 1, 15.5, 15.5, 15.5);
    st.ring_cd_ms = 0;
    st.msg_ms = 0;
    grow_out_axis(20.0, 20.0, 20.0);
    expect_eq("edge grow depth out", st.depth, 0);
    expect_eq("edge grow collision free", point_collides(st.px, st.py, st.pz), 0);
    expect_true("edge grow inside parent bounds", st.px >= 0.0 && st.px < 16.0 && st.py >= 0.0 && st.py < 16.0 && st.pz >= 0.0 && st.pz < 16.0);
    expect_true("edge grow not inside exited cell", !(ffloor(st.px) == 15 && ffloor(st.py) == 15 && ffloor(st.pz) == 15));

    reset_game(TEST_SEED);
    st.ring_cd_ms = 0;
    shrink_into_ex(0, 0, 0, BLK_BLACK_CUBE, -1, 1, 0.5, 0.5, 0.5);
    st.ring_cd_ms = 0;
    st.msg_ms = 0;
    grow_out_axis(-4.0, -4.0, -4.0);
    expect_eq("low edge grow depth out", st.depth, 0);
    expect_eq("low edge grow collision free", point_collides(st.px, st.py, st.pz), 0);
    expect_true("low edge grow not inside exited cell", !(ffloor(st.px) == 0 && ffloor(st.py) == 0 && ffloor(st.pz) == 0));

    // Dominant velocity picks the exit face when exit hints are in-range.
    reset_game(TEST_SEED);
    st.ring_cd_ms = 0;
    shrink_into_ex(8, 8, 8, BLK_BLACK_CUBE, -1, 1, 8.5, 8.5, 8.5);
    st.ring_cd_ms = 0;
    st.pitch = 0.0;
    st.yaw = 0.0;
    st.vx = 12.0; st.vy = 0.0; st.vz = 0.0;
    expect_eq("face dominant +X", grow_pick_face(8.0, 8.0, 8.0), 0);
    grow_out_axis(8.0, 8.0, 8.0);
    expect_eq("dominant grow depth out", st.depth, 0);
    expect_eq("dominant grow collision free", point_collides(st.px, st.py, st.pz), 0);
    expect_true("dominant grew +X", ffloor(st.px) >= 9);

    // Repeated growth monotone outward through scales and boundary message.
    reset_game(TEST_SEED);
    st.ring_cd_ms = 0;
    shrink_into_ex(8, 8, 8, BLK_AIR, -1, 1, 8.5, 8.5, 8.5);
    var exp_d: i32 = 0;
    var gi: i32 = 0;
    while gi < 3 {
        grow_in_place();
        expect_eq("monotone grow depth", st.depth, exp_d);
        expect_eq("monotone grow clear", point_collides(st.px, st.py, st.pz), 0);
        exp_d = exp_d - 1;
        gi = gi + 1;
    }
    // Depth 0 -> -1 Outer Space works and reports scale.
    reset_game(TEST_SEED);
    st.ring_cd_ms = 0;
    st.msg_ms = 0;
    grow_in_place();
    expect_eq("depth0 grow to -1", st.depth, -1);
    expect_eq("depth -1 clear", point_collides(st.px, st.py, st.pz), 0);
    expect_eq("depth -1 message outer space", t_msg_has("Outer Space"), 1);
    expect_eq("depth -1 message scale", t_msg_has("(scale -1)"), 1);
    // Max negative boundary leaves depth/position coherent in clear air.
    ensure_neg_frame_seed(MAX_NEG_DEPTH);
    st.depth = MAX_NEG_DEPTH;
    load_current_chunk();
    st.px = 8.5; st.py = 8.5; st.pz = 8.5;
    if point_collides(st.px, st.py, st.pz) != 0 {
        let _ = grow_clear_current_chunk();
    }
    expect_eq("boundary pre clear", point_collides(st.px, st.py, st.pz), 0);
    st.msg_ms = 0;
    st.ring_cd_ms = 0;
    grow_in_place();
    expect_eq("boundary depth kept", st.depth, MAX_NEG_DEPTH);
    expect_eq("boundary clear", point_collides(st.px, st.py, st.pz), 0);
    expect_eq("boundary message", t_msg_has("Outer Cosmic Boundary of Xar reached!"), 1);

    // Shrink back into the same parent block/child frame returns same child state.
    reset_game(TEST_SEED);
    st.ring_cd_ms = 0;
    shrink_into_ex(4, 7, 4, BLK_BLACK_CUBE, -1, 1, 4.5, 7.5, 4.5);
    let cf = get_frame(1);
    let cseed = cf.seed;
    let cbio = cf.biome;
    let cblk = cf.parent_block;
    st.ring_cd_ms = 0;
    grow_out_axis(20.0, 8.0, 8.0);
    expect_eq("shrinkback grew out", st.depth, 0);
    st.ring_cd_ms = 0;
    shrink_into_ex(4, 7, 4, cblk, cbio, 1, 4.5, 7.5, 4.5);
    expect_eq("shrinkback depth restored", st.depth, 1);
    let cf2 = get_frame(1);
    expect_eq("shrinkback seed preserved", cf2.seed, cseed);
    expect_eq("shrinkback biome preserved", cf2.biome, cbio);
    expect_eq("shrinkback cell x preserved", cf2.bx, 4);
    expect_eq("shrinkback cell y preserved", cf2.by, 7);
    expect_eq("shrinkback cell z preserved", cf2.bz, 4);

    // Run-active red/grow requests extract and never changes depth.
    start_clean_run(8866);
    st.ring_cd_ms = 0;
    st.run_objective_done = 0;
    let rd = st.depth;
    st.msg_ms = 0;
    grow_in_place();
    expect_eq("run grow sealed depth", st.depth, rd);
    expect_eq("run grow sealed screen play", st.screen, SCREEN_PLAY);
    expect_eq("run grow sealed directive message", t_msg_has("Exit sealed - "), 1);
    st.run_objective_done = 1;
    st.ring_cd_ms = 0;
    grow_in_place();
    expect_eq("run grow done opens confirm", st.screen, SCREEN_RUN_CONFIRM);
    expect_eq("run grow done depth", st.depth, rd);
    run_return_freeplay();
}

fn t_test_map_helpers() {
    section("multi-scale map helpers");
    reset_game(TEST_SEED);
    // Breadcrumb at depth 0.
    expect_eq("breadcrumb depth0 count", map_breadcrumb_count(), 1);
    expect_eq("breadcrumb depth0 val", map_breadcrumb_depth(0), 0);
    let bf0 = map_breadcrumb_frame(0);
    expect_eq("breadcrumb frame seed", bf0.seed, cur_seed());
    expect_true("scale label nonempty", map_scale_label().len > 0);
    expect_eq("map slice y player", map_slice_y(), 3);
    st.py = 5.7;
    expect_eq("map slice y moved", map_slice_y(), 5);
    expect_eq("map local out of range air", map_local_block(-1, 4), BLK_AIR);
    expect_eq("map local out of range z air", map_local_block(4, 16), BLK_AIR);
    // Local block matches world slice.
    var mx: i32 = 0;
    while mx < 16 {
        var mz: i32 = 0;
        while mz < 16 {
            expect_eq("map local matches world", map_local_block(mx, mz), world_block_rel(mx, 5, mz));
            mz = mz + 1;
        }
        mx = mx + 1;
    }
    st.py = 3.2;

    // Nested block summary equals direct scan.
    var ref_nested: i32 = 0;
    var first_nx: i32 = -1; var first_ny: i32 = -1; var first_nz: i32 = -1;
    var yy: i32 = 0;
    while yy < 16 {
        var zz: i32 = 0;
        while zz < 16 {
            var xx: i32 = 0;
            while xx < 16 {
                if is_block_subdivisible(get_block(xx, yy, zz)) != 0 {
                    if ref_nested == 0 { first_nx = xx; first_ny = yy; first_nz = zz; }
                    ref_nested = ref_nested + 1;
                }
                xx = xx + 1;
            }
            zz = zz + 1;
        }
        yy = yy + 1;
    }
    expect_eq("nested count matches scan", map_nested_block_count(), ref_nested);
    if ref_nested > 0 {
        var nx: i32 = 0; var ny: i32 = 0; var nz: i32 = 0;
        expect_eq("nested at 0", map_nested_block_at(0, nx, ny, nz), 1);
        expect_eq("nested at 0 x", nx, first_nx);
        expect_eq("nested at 0 y", ny, first_ny);
        expect_eq("nested at 0 z", nz, first_nz);
        expect_true("nested subdivisible", is_block_subdivisible(get_block(nx, ny, nz)) != 0);
        expect_eq("nested nearest found", map_nested_nearest(nx, ny, nz), 1);
        expect_true("nested nearest subdivisible", is_block_subdivisible(get_block(nx, ny, nz)) != 0);
    }

    // Read-only invariant across all map helper calls.
    let fp0 = t_core_fingerprint();
    let _ = map_scale_label();
    let _ = map_breadcrumb_count();
    let _ = map_breadcrumb_depth(0);
    let _ = map_breadcrumb_frame(0);
    let _ = map_slice_y();
    var gx: i32 = 0;
    while gx < 16 {
        var gz: i32 = 0;
        while gz < 16 {
            let _ = map_local_block(gx, gz);
            gz = gz + 1;
        }
        gx = gx + 1;
    }
    let _ = map_nested_block_count();
    var nra: i32 = 0; var nrb: i32 = 0; var nrc: i32 = 0;
    let _ = map_nested_nearest(nra, nrb, nrc);
    let npoi = map_poi_count();
    var pi: i32 = 0;
    while pi < npoi {
        let p = map_poi_at(pi);
        let _ = p.bx;
        pi = pi + 1;
    }
    expect_eq("map helpers read only", t_core_fingerprint(), fp0);

    // Ring + block POI entries.
    let before_poi = map_poi_count();
    let ry = map_slice_y();
    let _ = spawn_entity_ex(ENT_RING_GREEN, 3.5, (ry as f64) + 0.5, 9.5, 1, -1, BLK_AIR, -1);
    expect_eq("map poi ring counted", map_poi_count(), before_poi + 1);
    expect_eq("map poi ring entry", t_poi_find(1, ENT_RING_GREEN, 3, ry, 9), 1);

    // Place a Mystery Q POI in an air cell at the slice.
    var pbx: i32 = -1; var pbz: i32 = -1;
    var szc: i32 = 0;
    while szc < 16 && pbx < 0 {
        var sxc: i32 = 0;
        while sxc < 16 && pbx < 0 {
            if get_block(sxc, ry, szc) == BLK_AIR && !(sxc == ffloor(st.px) && szc == ffloor(st.pz)) {
                if !(sxc == 3 && szc == 9) {
                    pbx = sxc; pbz = szc;
                }
            }
            sxc = sxc + 1;
        }
        szc = szc + 1;
    }
    if pbx >= 0 {
        set_block(pbx, ry, pbz, BLK_MYSTERY_Q);
        expect_eq("map poi block entry", t_poi_find(4, BLK_MYSTERY_Q, pbx, ry, pbz), 1);
        set_block(pbx, ry, pbz, BLK_AIR);
    }

    // Markers: short + long list includes TTL/depth and long persists across grow.
    st.gold = 200;
    st.markers[0].used = 0;
    var mi: i32 = 1;
    while mi < MAX_MARKERS { st.markers[mi].used = 0; mi = mi + 1; }
    drop_marker(0);
    drop_marker(1);
    expect_eq("short marker dropped", st.markers[0].used, 1);
    expect_eq("long marker dropped", st.markers[1].used, 1);
    expect_eq("long marker flag", st.markers[1].is_long, 1);
    expect_eq("long marker map entry", t_poi_find(5, 0, clamp_i(ffloor(st.markers[0].px), 0, 15), clamp_i(ffloor(st.markers[0].py), 0, 15), clamp_i(ffloor(st.markers[0].pz), 0, 15)), 1);
    let mid = st.markers[1].depth;
    st.ring_cd_ms = 0;
    grow_in_place();
    expect_eq("marker seed preserved across grow", st.markers[1].used, 1);
    expect_eq("long marker depth preserved", st.markers[1].depth, mid);
    // Breadcrumb negative-space order.
    expect_eq("breadcrumb neg count", map_breadcrumb_count(), 2);
    expect_eq("breadcrumb neg depth0", map_breadcrumb_depth(0), 0);
    expect_eq("breadcrumb neg depth1", map_breadcrumb_depth(1), -1);
    expect_eq("breadcrumb neg frame", map_breadcrumb_frame(1).seed, cur_seed());
    expect_eq("outer space label", t_bytes_has(map_scale_label(), "Outer Space"), 1);
    // Find long marker POI by slot kind (marker m index).
    let npoi2 = map_poi_count();
    var got_long: i32 = 0;
    var got_short: i32 = 0;
    pi = 0;
    while pi < npoi2 {
        let p = map_poi_at(pi);
        if p.cat == 5 {
            if p.is_long != 0 && p.depth == mid && p.ttl_ms < 0 { got_long = got_long + 1; }
            if p.is_long == 0 && p.depth == mid && p.ttl_ms >= 0 { got_short = got_short + 1; }
            expect_eq("old marker off current depth", p.same_depth, 0);
        }
        pi = pi + 1;
    }
    expect_eq("long marker survives growth", got_long >= 1, true);
    expect_eq("short marker listed with ttl", got_short >= 1, true);

    // Breadcrumbs for positive nested depth and return.
    reset_game(TEST_SEED);
    st.ring_cd_ms = 0;
    shrink_into_ex(5, 5, 5, BLK_BLACK_CUBE, -1, 2, 5.5, 5.5, 5.5);
    expect_eq("breadcrumb depth2 count", map_breadcrumb_count(), 3);
    expect_eq("breadcrumb depth2 d0", map_breadcrumb_depth(0), 0);
    expect_eq("breadcrumb depth2 d1", map_breadcrumb_depth(1), 1);
    expect_eq("breadcrumb depth2 d2", map_breadcrumb_depth(2), 2);
    expect_eq("breadcrumb depth2 frame", map_breadcrumb_frame(1).biome, get_frame(1).biome);
}

fn t_find_seed_with_floor7_obj(want: i32, start_seed: u64) -> u64 {
    var s = start_seed;
    while s < start_seed + 200 {
        st.run_seed = s;
        run_generate_plan();
        if st.run_plan[6].objective == want { return s; }
        s = s + 1;
    }
    return 0;
}

fn t_enter_floor7(seed: u64) {
    start_clean_run(seed);
    var f: i32 = 1;
    while f < 7 {
        st.ring_cd_ms = 0;
        st.run_pending_steps = 1;
        st.run_pending_option = RING_OPT_NEXT;
        st.run_pending_ring = ENT_RING_GREEN;
        let nf = f + 1;
        let tb = st.run_plan[nf - 1].biome;
        shrink_into_ex(4, 4, 4, BLK_BLACK_CUBE, tb, 1, st.px, st.py, st.pz);
        f = f + 1;
    }
}

fn t_verify_hidden_floor(obj: i32) {
    expect_eq("floor7 floor", st.run_floor, 7);
    expect_eq("floor7 depth", st.depth, 7);
    expect_eq("floor7 depth anchored", st.run_world_depth, 7);
    expect_eq("floor7 objective", st.run_objective, obj);
    expect_eq("floor7 objective plan match", st.run_objective, st.run_plan[6].objective);
    expect_eq("floor7 biome plan match", cur_biome(), st.run_plan[6].biome);
    expect_eq("floor7 decor valid", st.run_decor_valid, 1);
    expect_eq("floor7 objective count", st.run_obj_count, 1);
    expect_eq("floor7 objective target 1", st.run_target, 1);
    expect_eq("floor7 rings", active_ring_count(), 3);
    let want: u8 = if obj == OBJ_VAULT { BLK_LOCKED_DOOR } else { BLK_TOME };
    let bx = st.run_obj_pos[0];
    let by = st.run_obj_pos[1];
    let bz = st.run_obj_pos[2];
    expect_true("floor7 target in bounds", bx >= 0 && bx < 16 && by >= 0 && by < 16 && bz >= 0 && bz < 16);
    expect_eq("floor7 target block", get_block(bx, by, bz), want);
    expect_eq("floor7 target reachable", t_cell_reachable_air(bx, by, bz), 1);
    expect_eq("floor7 target no overlap entity", t_entity_cell_free_of_others(obj), 1);
    if obj == OBJ_VAULT {
        let ki = find_active_slot(RUN_SLOT_KEY);
        expect_true("floor7 key active", ki >= 0);
        if ki >= 0 {
            expect_eq("floor7 key kind", st.entities[ki].kind, ENT_KEY);
            let kx = clamp_i(ffloor(st.entities[ki].x), 0, 15);
            let ky = clamp_i(ffloor(st.entities[ki].y), 0, 15);
            let kz = clamp_i(ffloor(st.entities[ki].z), 0, 15);
            expect_eq("floor7 key reachable", t_cell_reachable_air(kx, ky, kz), 1);
            expect_true("floor7 key not on target", !(kx == bx && ky == by && kz == bz));
        }
        expect_eq("floor7 vault initially closed", st.run_vault_open, 0);
    }
    // All rings sit in reachable air and are distinct kinds/positions.
    var ri: i32 = 0;
    while ri < MAX_ENTITIES {
        if st.entities[ri].active != 0 && run_ring_kind_ok(st.entities[ri].kind) != 0 {
            let rx = clamp_i(ffloor(st.entities[ri].x), 0, 15);
            let ry = clamp_i(ffloor(st.entities[ri].y), 0, 15);
            let rz = clamp_i(ffloor(st.entities[ri].z), 0, 15);
            expect_eq("floor7 ring in reachable air", t_cell_reachable_air(rx, ry, rz), 1);
        }
        ri = ri + 1;
    }
}

fn t_test_boundary_and_idempotency(obj: i32) {
    let want: u8 = if obj == OBJ_VAULT { BLK_LOCKED_DOOR } else { BLK_TOME };
    let tx = st.run_obj_pos[0];
    let ty = st.run_obj_pos[1];
    let tz = st.run_obj_pos[2];
    let sd = cur_seed();
    let fr = get_frame(st.depth);
    let sig0 = run_floor_signature();
    let dsig0 = t_delta_sig();
    let dcount0 = t_delta_count();
    let ring_cnt = active_ring_count();
    let ki0 = find_active_slot(RUN_SLOT_KEY);
    let kx0 = if ki0 >= 0 { st.entities[ki0].x } else { -1.0 };
    let ky0 = if ki0 >= 0 { st.entities[ki0].y } else { -1.0 };
    let kz0 = if ki0 >= 0 { st.entities[ki0].z } else { -1.0 };

    // Same-depth lateral boundary crossing is blocked on the anchored floor.
    var axis: i32 = 0;
    while axis < 3 {
        var sd_i: i32 = -1;
        while sd_i <= 1 {
            if sd_i != 0 {
                st.msg_ms = 0;
                var cx = st.px; var cy = st.py; var cz = st.pz;
                if axis == 0 { cx = if sd_i < 0 { -0.5 } else { 16.5 }; }
                else if axis == 1 { cy = if sd_i < 0 { -0.5 } else { 16.5 }; }
                else { cz = if sd_i < 0 { -0.5 } else { 16.5 }; }
                let moved = step_air_single_axis(axis, sd_i, cx, cy, cz);
                expect_eq("run boundary blocked", moved, 0);
                expect_eq("run boundary message", t_msg_has("Floor boundary - complete the objective to unlock rings"), 1);
                let f2 = get_frame(st.depth);
                expect_eq("run boundary seed same", cur_seed(), sd);
                expect_true("run boundary frame same", f2.bx == fr.bx && f2.by == fr.by && f2.bz == fr.bz);
                expect_eq("run boundary obj pos x", st.run_obj_pos[0], tx);
                expect_eq("run boundary obj pos y", st.run_obj_pos[1], ty);
                expect_eq("run boundary obj pos z", st.run_obj_pos[2], tz);
            }
            sd_i = sd_i + 2;
        }
        axis = axis + 1;
    }
    expect_eq("boundary target still present", get_block(tx, ty, tz), want);
    expect_eq("boundary rings not cleared", active_ring_count(), ring_cnt);
    expect_eq("boundary floor signature", run_floor_signature(), sig0);
    expect_eq("boundary deltas unchanged", t_delta_sig(), dsig0);
    if ki0 >= 0 {
        let ki1 = find_active_slot(RUN_SLOT_KEY);
        expect_true("boundary key still active", ki1 >= 0);
        if ki1 >= 0 {
            expect_eq("boundary key x", st.entities[ki1].x, kx0);
            expect_eq("boundary key y", st.entities[ki1].y, ky0);
            expect_eq("boundary key z", st.entities[ki1].z, kz0);
        }
    }

    // Decoration/spawners are idempotent on repeated calls.
    run_decorate_floor();
    run_on_chunk_loaded();
    expect_eq("idempotent target block", get_block(tx, ty, tz), want);
    expect_eq("idempotent pos x", st.run_obj_pos[0], tx);
    expect_eq("idempotent pos y", st.run_obj_pos[1], ty);
    expect_eq("idempotent pos z", st.run_obj_pos[2], tz);
    expect_eq("idempotent rings", active_ring_count(), ring_cnt);
    expect_eq("idempotent floor sig", run_floor_signature(), sig0);
    expect_eq("idempotent delta sig", t_delta_sig(), dsig0);
    expect_eq("idempotent delta count", t_delta_count(), dcount0);
    if obj == OBJ_VAULT {
        var key_cnt: i32 = 0;
        var ei: i32 = 0;
        while ei < MAX_ENTITIES {
            if st.entities[ei].active != 0 && st.entities[ei].kind == ENT_KEY &&
               st.entities[ei].slot_id == RUN_SLOT_KEY { key_cnt = key_cnt + 1; }
            ei = ei + 1;
        }
        expect_eq("idempotent single key", key_cnt, 1);
    }

    // Legacy cleared decor flag with the target already present repairs without
    // re-rolling or adding deltas/duplicates.
    st.run_decor_valid = 0;
    st.run_decor_seed = 0;
    run_on_chunk_loaded();
    expect_eq("legacy flag restored", st.run_decor_valid, 1);
    expect_eq("legacy flag target intact", get_block(tx, ty, tz), want);
    expect_eq("legacy flag no new deltas", t_delta_sig(), dsig0);
    expect_eq("legacy flag delta count", t_delta_count(), dcount0);
    expect_eq("legacy flag floor sig", run_floor_signature(), sig0);
    expect_eq("legacy flag not complete", st.run_objective_done, 0);
    expect_eq("legacy flag rings", active_ring_count(), ring_cnt);
}

fn t_advance_to_floor8(plan_sig_before: u64, f8b: i32, f8o: i32) {
    st.ring_cd_ms = 0;
    let br = run_ring_use_begin(ENT_RING_GREEN);
    expect_eq("green ring begin accepted", br, 0);
    expect_eq("green pending steps", st.run_pending_steps, 1);
    expect_eq("green pending option", st.run_pending_option, RING_OPT_NEXT);
    let tb = st.run_plan[7].biome;
    st.ring_cd_ms = 0;
    shrink_into_ex(4, 4, 4, BLK_BLACK_CUBE, tb, 1, st.px, st.py, st.pz);
    expect_eq("advanced floor 8", st.run_floor, 8);
    expect_eq("advanced depth 8", st.depth, 8);
    expect_eq("advanced objective plan", st.run_objective, f8o);
    expect_eq("advanced biome plan", cur_biome(), f8b);
    expect_eq("advanced done reset", st.run_objective_done, 0);
    expect_eq("advanced vault open reset", st.run_vault_open, 0);
    expect_eq("advanced decor valid", st.run_decor_valid, 1);
    expect_eq("advanced rings respawned", active_ring_count(), 3);
    expect_eq("advanced pending cleared", st.run_pending_steps, 0);
    expect_eq("advanced plan unchanged", plan_checksum(), plan_sig_before);
}

fn t_test_floor7_objectives() {
    section("floor 7 hidden objectives (anchored vault/shrine)");
    reset_game(TEST_SEED);
    let vseed1 = t_find_seed_with_floor7_obj(OBJ_VAULT, 9300);
    let vseed2 = t_find_seed_with_floor7_obj(OBJ_VAULT, vseed1 + 1);
    let sseed1 = t_find_seed_with_floor7_obj(OBJ_SHRINE, 9400);
    let sseed2 = t_find_seed_with_floor7_obj(OBJ_SHRINE, sseed1 + 1);
    expect_true("found vault seed1", vseed1 != 0);
    expect_true("found vault seed2", vseed2 != 0);
    expect_true("found shrine seed1", sseed1 != 0);
    expect_true("found shrine seed2", sseed2 != 0);

    // --- Vault seed 1: full flow, recovery, save/load-style reload. ---
    t_enter_floor7(vseed1);
    t_verify_hidden_floor(OBJ_VAULT);
    t_test_boundary_and_idempotency(OBJ_VAULT);
    var plan_sig: u64 = plan_checksum();
    let f8b = st.run_plan[7].biome;
    let f8o = st.run_plan[7].objective;
    let vbiome = st.run_plan[6].biome;
    let tx = st.run_obj_pos[0];
    let ty = st.run_obj_pos[1];
    let tz = st.run_obj_pos[2];
    // Guidance strings: key vs door vs done.
    expect_eq("vault directive find key", t_bytes_has(run_objective_directive(), "Find the Key"), 1);
    expect_eq("vault target label key", t_bytes_has(run_target_label(), "Vault Key"), 1);
    expect_eq("vault door label", t_bytes_has(block_label_at(BLK_LOCKED_DOOR, tx, ty, tz), "Locked Vault Door"), 1);
    st.near_ring_kind = ENT_RING_GREEN;
    run_update_ring_prompt();
    expect_eq("vault sealed prompt directive", t_prompt_has("Find the Key"), 1);
    st.msg_ms = 0;
    expect_eq("vault sealed ring blocked", run_ring_use_begin(ENT_RING_GREEN), 1);
    expect_eq("vault sealed ring message", t_msg_has("Exit sealed - Find the Key"), 1);
    expect_eq("vault sealed not done", st.run_objective_done, 0);
    // Map POIs include objective target and key.
    expect_eq("vault map target poi", t_poi_find(2, OBJ_VAULT, tx, ty, tz), 1);
    let ki_ini = find_active_slot(RUN_SLOT_KEY);
    if ki_ini >= 0 {
        expect_eq("vault map key poi", t_poi_find(3, ENT_KEY, clamp_i(ffloor(st.entities[ki_ini].x), 0, 15), clamp_i(ffloor(st.entities[ki_ini].y), 0, 15), clamp_i(ffloor(st.entities[ki_ini].z), 0, 15)), 1);
    }
    // Missing target block recovers at persisted cell; no false completion.
    set_block(tx, ty, tz, BLK_AIR);
    record_block_delta(tx, ty, tz, BLK_AIR);
    run_check_objective();
    expect_eq("vault target rematerialized", get_block(tx, ty, tz), BLK_LOCKED_DOOR);
    expect_eq("vault missing target not complete", st.run_objective_done, 0);
    expect_eq("vault target pos sticky x", st.run_obj_pos[0], tx);
    expect_eq("vault target pos sticky y", st.run_obj_pos[1], ty);
    expect_eq("vault target pos sticky z", st.run_obj_pos[2], tz);
    // Key destroyed + cleared bit restored only while incomplete/no key.
    let ki = find_active_slot(RUN_SLOT_KEY);
    expect_true("vault key present before loss", ki >= 0);
    let old_kx = clamp_i(ffloor(st.entities[ki].x), 0, 15);
    let old_ky = clamp_i(ffloor(st.entities[ki].y), 0, 15);
    let old_kz = clamp_i(ffloor(st.entities[ki].z), 0, 15);
    st.entities[ki].active = 0;
    mark_entity_cleared(cur_seed(), RUN_SLOT_KEY);
    run_check_objective();
    let ki2 = find_active_slot(RUN_SLOT_KEY);
    expect_true("vault lost key respawned", ki2 >= 0);
    expect_eq("vault key cleared bit restored", is_entity_cleared(cur_seed(), RUN_SLOT_KEY), 0);
    expect_eq("vault keys still zero", st.keys, 0);
    if ki2 >= 0 {
        let nkx = clamp_i(ffloor(st.entities[ki2].x), 0, 15);
        let nky = clamp_i(ffloor(st.entities[ki2].y), 0, 15);
        let nkz = clamp_i(ffloor(st.entities[ki2].z), 0, 15);
        expect_eq("vault key spawn reachable", t_cell_reachable_air(nkx, nky, nkz), 1);
        expect_true("vault key stable deterministic cell", nkx == old_kx && nky == old_ky && nkz == old_kz);
    }
    // Mid-floor reload (incomplete) preserves objective/plan/blocks/rings/key.
    let pos0 = st.run_obj_pos[0];
    let dsig_pre = t_delta_sig();
    let sig_pre = run_floor_signature();
    load_current_chunk();
    expect_eq("vault reload floor", st.run_floor, 7);
    expect_eq("vault reload objective", st.run_objective, OBJ_VAULT);
    expect_eq("vault reload biome", cur_biome(), vbiome);
    expect_eq("vault reload not complete", st.run_objective_done, 0);
    expect_eq("vault reload open flag", st.run_vault_open, 0);
    expect_eq("vault reload target", get_block(pos0, st.run_obj_pos[1], st.run_obj_pos[2]), BLK_LOCKED_DOOR);
    expect_eq("vault reload pos0", st.run_obj_pos[0], pos0);
    expect_eq("vault reload decor valid", st.run_decor_valid, 1);
    expect_eq("vault reload rings", active_ring_count(), 3);
    expect_eq("vault reload no new deltas", t_delta_sig(), dsig_pre);
    expect_eq("vault reload floor sig", run_floor_signature(), sig_pre);
    expect_true("vault reload key exists", find_active_slot(RUN_SLOT_KEY) >= 0);
    // Pick up key through simulation step.
    let ki3 = find_active_slot(RUN_SLOT_KEY);
    if ki3 >= 0 {
        st.px = st.entities[ki3].x;
        st.py = st.entities[ki3].y;
        st.pz = st.entities[ki3].z;
        st.vx = 0.0; st.vy = 0.0; st.vz = 0.0;
        st.msg_ms = 0;
        step_simulation(16);
    }
    expect_eq("vault key picked up", st.keys, 1);
    expect_eq("vault key slot cleared on pickup", run_slot_active(RUN_SLOT_KEY), 0);
    expect_eq("vault key pickup message", t_msg_has("Vault Key collected"), 1);
    // Held key: no extra spawn, door directive updates.
    expect_eq("vault directive unlock", t_bytes_has(run_objective_directive(), "Unlock the Vault Door"), 1);
    expect_eq("vault target label door", t_bytes_has(run_target_label(), "Vault Door"), 1);
    run_check_objective();
    expect_eq("vault held key no respawn", run_slot_active(RUN_SLOT_KEY), 0);
    expect_eq("vault held key still one", st.keys, 1);
    expect_eq("vault still incomplete before door", st.run_objective_done, 0);
    // Unlock door with key.
    st.msg_ms = 0;
    expect_eq("vault door use handled", run_use_vault_door(tx, ty, tz), 1);
    expect_eq("vault key consumed", st.keys, 0);
    expect_eq("vault door cleared", get_block(tx, ty, tz), BLK_AIR);
    expect_eq("vault open flag set", st.run_vault_open, 1);
    expect_eq("vault objective complete", st.run_objective_done, 1);
    expect_eq("vault complete directive", t_bytes_has(run_objective_directive(), "Objective complete"), 1);
    st.near_ring_kind = ENT_RING_GREEN;
    run_update_ring_prompt();
    expect_eq("vault unlocked ring prompt", t_prompt_has("GREEN: DESCEND"), 1);
    // Mid-floor reload (done) preserves completion, open flag and no re-decor.
    let dsig_done = t_delta_sig();
    load_current_chunk();
    expect_eq("vault done reload done", st.run_objective_done, 1);
    expect_eq("vault done reload open", st.run_vault_open, 1);
    expect_eq("vault done reload door air", get_block(tx, ty, tz), BLK_AIR);
    expect_eq("vault done reload decor", st.run_decor_valid, 1);
    expect_eq("vault done reload no key", run_slot_active(RUN_SLOT_KEY), 0);
    expect_eq("vault done reload no new deltas", t_delta_sig(), dsig_done);
    expect_eq("vault done reload floor sig", run_floor_signature(), sig_pre);
    t_advance_to_floor8(plan_sig, f8b, f8o);

    // --- Vault seed 2: Keysmith opens the locked door without a key. ---
    t_enter_floor7(vseed2);
    t_verify_hidden_floor(OBJ_VAULT);
    t_test_boundary_and_idempotency(OBJ_VAULT);
    plan_sig = plan_checksum();
    let f8b2 = st.run_plan[7].biome;
    let f8o2 = st.run_plan[7].objective;
    let tx2 = st.run_obj_pos[0];
    let ty2 = st.run_obj_pos[1];
    let tz2 = st.run_obj_pos[2];
    run_add_relic(RELIC_KEYSMITH);
    st.keys = 0;
    var cand: u64 = 1;
    while (((splitmix64(cand + 0x9e3779b97f4a7c15) >> 32) % 4) != 0 && cand < 100000) {
        cand = cand + 1;
    }
    st.run_rng = cand;
    st.msg_ms = 0;
    expect_eq("keysmith door handled", run_use_vault_door(tx2, ty2, tz2), 1);
    expect_eq("keysmith opens door", st.run_vault_open, 1);
    expect_eq("keysmith door cleared", get_block(tx2, ty2, tz2), BLK_AIR);
    expect_eq("keysmith completes objective", st.run_objective_done, 1);
    t_advance_to_floor8(plan_sig, f8b2, f8o2);

    // --- Shrine seed 1: full flow + legacy repair + reload. ---
    t_enter_floor7(sseed1);
    t_verify_hidden_floor(OBJ_SHRINE);
    t_test_boundary_and_idempotency(OBJ_SHRINE);
    plan_sig = plan_checksum();
    let f8b3 = st.run_plan[7].biome;
    let f8o3 = st.run_plan[7].objective;
    let sbiome = st.run_plan[6].biome;
    let sx = st.run_obj_pos[0];
    let sy = st.run_obj_pos[1];
    let sz = st.run_obj_pos[2];
    // Target has an open reachable neighbor so player can aim/use it.
    expect_eq("shrine altar open neighbor", t_cell_reachable_air(sx, sy, sz), 1);
    expect_eq("shrine directive altar", t_bytes_has(run_objective_directive(), "Tome Altar"), 1);
    expect_eq("shrine target label", t_bytes_has(run_target_label(), "Shrine Altar"), 1);
    expect_eq("shrine block label", t_bytes_has(block_label_at(BLK_TOME, sx, sy, sz), "Shrine Altar [USE]"), 1);
    expect_eq("shrine map target poi", t_poi_find(2, OBJ_SHRINE, sx, sy, sz), 1);
    st.near_ring_kind = ENT_RING_GREEN;
    run_update_ring_prompt();
    expect_eq("shrine sealed prompt directive", t_prompt_has("Tome Altar"), 1);
    st.msg_ms = 0;
    expect_eq("shrine sealed ring blocked", run_ring_use_begin(ENT_RING_GREEN), 1);
    expect_eq("shrine sealed message", t_msg_has("Exit sealed - Find the Tome Altar"), 1);
    // No false completion by merely checking.
    run_check_objective();
    expect_eq("shrine not auto complete", st.run_objective_done, 0);
    expect_eq("shrine altar still present", get_block(sx, sy, sz), BLK_TOME);
    // Missing altar block recovery.
    set_block(sx, sy, sz, BLK_AIR);
    record_block_delta(sx, sy, sz, BLK_AIR);
    run_check_objective();
    expect_eq("shrine altar rematerialized", get_block(sx, sy, sz), BLK_TOME);
    expect_eq("shrine missing altar not complete", st.run_objective_done, 0);
    expect_eq("shrine pos sticky x", st.run_obj_pos[0], sx);
    expect_eq("shrine pos sticky y", st.run_obj_pos[1], sy);
    expect_eq("shrine pos sticky z", st.run_obj_pos[2], sz);
    // Mid-floor reload incomplete preserves altar/plan/rings.
    let s_dsig = t_delta_sig();
    let s_sig = run_floor_signature();
    load_current_chunk();
    expect_eq("shrine reload floor", st.run_floor, 7);
    expect_eq("shrine reload objective", st.run_objective, OBJ_SHRINE);
    expect_eq("shrine reload biome", cur_biome(), sbiome);
    expect_eq("shrine reload not complete", st.run_objective_done, 0);
    expect_eq("shrine reload altar", get_block(sx, sy, sz), BLK_TOME);
    expect_eq("shrine reload decor", st.run_decor_valid, 1);
    expect_eq("shrine reload rings", active_ring_count(), 3);
    expect_eq("shrine reload no new deltas", t_delta_sig(), s_dsig);
    expect_eq("shrine reload floor sig", run_floor_signature(), s_sig);
    // Legacy-style repair: decor flag cleared + altar delta lost; reload
    // re-materializes at persisted cell without re-rolling plan/POI duplicate.
    let sbiome_before = cur_biome();
    let s_plan_sig = plan_checksum();
    let s_gold = st.gold;
    let s_relic_mask = st.run_relic_mask;
    let s_dcnt = t_delta_count();
    set_block(sx, sy, sz, BLK_AIR);
    record_block_delta(sx, sy, sz, BLK_AIR);
    st.run_decor_valid = 0;
    st.run_decor_seed = 0;
    load_current_chunk();
    expect_eq("shrine legacy target repaired", get_block(sx, sy, sz), BLK_TOME);
    expect_eq("shrine legacy not complete", st.run_objective_done, 0);
    expect_eq("shrine legacy pos x", st.run_obj_pos[0], sx);
    expect_eq("shrine legacy pos y", st.run_obj_pos[1], sy);
    expect_eq("shrine legacy pos z", st.run_obj_pos[2], sz);
    expect_eq("shrine legacy floor kept", st.run_floor, 7);
    expect_eq("shrine legacy biome kept", cur_biome(), sbiome_before);
    expect_eq("shrine legacy plan kept", plan_checksum(), s_plan_sig);
    expect_eq("shrine legacy gold kept", st.gold, s_gold);
    expect_eq("shrine legacy relics kept", st.run_relic_mask, s_relic_mask);
    expect_eq("shrine legacy decor valid", st.run_decor_valid, 1);
    expect_eq("shrine legacy no duplicate delta", t_delta_count(), s_dcnt);
    expect_eq("shrine legacy rings", active_ring_count(), 3);
    // Use altar completes, offers relic, exits unlock.
    st.msg_ms = 0;
    expect_eq("shrine altar use handled", run_use_shrine_altar(sx, sy, sz), 1);
    expect_eq("shrine altar cleared", get_block(sx, sy, sz), BLK_AIR);
    expect_eq("shrine complete", st.run_objective_done, 1);
    expect_eq("shrine offer screen", st.screen, SCREEN_RELIC);
    expect_eq("shrine offer ctx", st.run_offer_ctx, OFFER_SHRINE);
    expect_eq("shrine complete directive", t_bytes_has(run_objective_directive(), "Objective complete"), 1);
    expect_eq("shrine skip offer", run_relic_skip(), 1);
    expect_eq("shrine back play", st.screen, SCREEN_PLAY);
    st.near_ring_kind = ENT_RING_GREEN;
    run_update_ring_prompt();
    expect_eq("shrine unlocked ring prompt", t_prompt_has("GREEN: DESCEND"), 1);
    // Done reload preserves completion and does not restore altar.
    let sd_dsig = t_delta_sig();
    load_current_chunk();
    expect_eq("shrine done reload done", st.run_objective_done, 1);
    expect_eq("shrine done reload altar air", get_block(sx, sy, sz), BLK_AIR);
    expect_eq("shrine done reload decor", st.run_decor_valid, 1);
    expect_eq("shrine done reload no deltas", t_delta_sig(), sd_dsig);
    t_advance_to_floor8(plan_sig, f8b3, f8o3);

    // --- Shrine seed 2: determinism across another seed + full flow. ---
    t_enter_floor7(sseed2);
    t_verify_hidden_floor(OBJ_SHRINE);
    t_test_boundary_and_idempotency(OBJ_SHRINE);
    plan_sig = plan_checksum();
    let f8b4 = st.run_plan[7].biome;
    let f8o4 = st.run_plan[7].objective;
    let sx2 = st.run_obj_pos[0];
    let sy2 = st.run_obj_pos[1];
    let sz2 = st.run_obj_pos[2];
    set_block(sx2, sy2, sz2, BLK_AIR);
    record_block_delta(sx2, sy2, sz2, BLK_AIR);
    run_check_objective();
    expect_eq("shrine2 missing altar restored", get_block(sx2, sy2, sz2), BLK_TOME);
    expect_eq("shrine2 not complete", st.run_objective_done, 0);
    expect_eq("shrine2 altar use", run_use_shrine_altar(sx2, sy2, sz2), 1);
    expect_eq("shrine2 complete", st.run_objective_done, 1);
    expect_eq("shrine2 skip", run_relic_skip(), 1);
    t_advance_to_floor8(plan_sig, f8b4, f8o4);
    run_return_freeplay();
}

fn main() {
    test_init_new_game();
    test_determinism();
    test_xp_and_gold();
    test_break_and_deltas();
    test_upgrade_blocks();
    test_damage_player();
    test_entity_cleared();
    test_fire_weapon();
    test_step_simulation();
    test_shrink_smoke();
    test_run_plan_and_lifecycle();
    test_meta_and_dust();
    test_relics_and_offers();
    test_freeplay_and_overheal();
    test_run_director_setup();
    test_run_floor_advance_and_vectors();
    test_run_objectives();
    test_run_relic_sim_hooks();
    test_run_integration_regressions();
    t_test_growth();
    t_test_map_helpers();
    t_test_floor7_objectives();

    print("\nfbw_tests: ", g_checks - g_fails, " passed, ", g_fails, " failed (", g_checks, " checks, ", g_sections, " sections)\n");
    if g_fails > 0 {
        print("fbw_tests: FAILED\n");
        exit(1);
    }
    print("fbw_tests: ALL PASS\n");
}
