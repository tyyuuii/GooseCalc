// calc_main.goose — ONLY file with export fn. Wires modules. Thin.

import calc_bridge;
import calc_state;
import calc_history;
import calc_storage;
import calc_layout;
import calc_hit;
import calc_draw;
import calc_dispatch;
import fbw_bridge;
import fbw_core;
import fbw_mobile;

var g_state:      CalcState = new_state();
var g_history:    History   = new_history();
var g_ui:         UIState   = new_ui();
var g_settings:   Settings  = new_settings();
var g_show_crash: bool      = false;
var g_booted:     bool      = false;

// === Game modes: 0 = calculator, 1 = sudoku, 2 = fractal block world ===
var g_game_mode:      i32        = 0;
var g_sudoku:         SudokuGame = new_sudoku();
var g_cheat_progress: i32        = 0;
var g_fbw_progress:   i32        = 0;

// Sudoku cheat sequence: 6, 9, +, 4, 2, 0, /, 6, 9, =
const CHEAT_SEQ: i32[10] = [6, 2, 15, 4, 9, 12, 3, 6, 2, 14];

// Fractal Block World cheat sequence: 1, 0, +, 1, 6, 9, =, =
// Button indices: 8->1, 12->0, 15->+, 8->1, 6->6, 2->9, 14->=, 14->=
const FBW_SEQ: i32[8] = [8, 12, 15, 8, 6, 2, 14, 14];

fn sudoku_set_cell(digit: i32) {
    if digit < 1 || digit > 9 { return; }
    if g_sudoku.solved { return; }
    if g_sudoku.game_over { return; }
    if g_sudoku.showing_difficulty { return; }
    if g_sudoku.cursor < 0 || g_sudoku.cursor >= 81 { return; }
    if g_sudoku.fixed[g_sudoku.cursor] != 0 { return; }

    // Tapping the same digit already in this cell is a no-op (no extra mistake)
    if g_sudoku.values[g_sudoku.cursor] == digit {
        return;
    }

    let idx = g_sudoku.cursor;
    g_sudoku.values[idx] = digit;
    g_sudoku.wrong[idx] = 0;  // clear wrong flag first

    // Validate against the solution
    if digit != g_sudoku.solution[idx] {
        g_sudoku.wrong[idx] = 1;   // mark as wrong
        g_sudoku.mistakes += 1;
        g_sudoku.mistake_msg_timer = 60;       // show dialog for ~1 second (60 frames)
        if g_sudoku.mistakes >= 3 {
            g_sudoku.game_over = true;
            g_sudoku.showing_difficulty = true;  // show difficulty dialog again
        }
        g_sudoku.highlight_num = digit;
        return;
    }

    g_sudoku.highlight_num = digit;

    // Check if puzzle is fully solved
    if sudoku_is_solved(g_sudoku.values, g_sudoku.fixed) {
        g_sudoku.solved = true;
    }
}

fn sudoku_clear_cell() {
    if g_sudoku.solved { return; }
    if g_sudoku.game_over { return; }
    if g_sudoku.showing_difficulty { return; }
    if g_sudoku.cursor < 0 || g_sudoku.cursor >= 81 { return; }
    if g_sudoku.fixed[g_sudoku.cursor] != 0 { return; }
    g_sudoku.values[g_sudoku.cursor] = 0;
    g_sudoku.wrong[g_sudoku.cursor] = 0;
    g_sudoku.highlight_num = -1;
}

fn sudoku_reset() {
    // Restart the current puzzle, keeping difficulty
    sudoku_restart_puzzle(g_sudoku);
}

fn sudoku_load_difficulty(diff: SudokuDifficulty) {
    load_sudoku_puzzle(g_sudoku, diff);
}

fn check_cheat(btn: i32) -> bool {
    if btn == CHEAT_SEQ[g_cheat_progress] {
        g_cheat_progress += 1;
        if g_cheat_progress >= 10 {
            g_cheat_progress = 0;
            return true;
        }
    } else {
        g_cheat_progress = 0;
        if btn == CHEAT_SEQ[0] {
            g_cheat_progress = 1;
        }
    }
    return false;
}

fn check_fbw_cheat(btn: i32) -> bool {
    if btn == FBW_SEQ[g_fbw_progress] {
        g_fbw_progress += 1;
        if g_fbw_progress >= 8 {
            g_fbw_progress = 0;
            return true;
        }
    } else {
        g_fbw_progress = 0;
        if btn == FBW_SEQ[0] {
            g_fbw_progress = 1;
        }
    }
    return false;
}

// === Feedback / accessibility / persistence helpers ===

fn feedback() {
    if g_settings.sound { ui_click(); }
    if g_settings.haptics { haptic(); }
}

fn announce_state() {
    var msg: u8[>..] = [];
    for ch in "GooseCalc. Display: " { msg.push(ch); }
    let d = get_display(g_state);
    for i in 0..d.len {
        if d[i] == 0 { break; }
        msg.push(d[i]);
    }
    a11y_set(copy(msg));
}

fn announce_result() {
    var msg: u8[>..] = [];
    for ch in "Result " { msg.push(ch); }
    let d = get_display(g_state);
    for i in 0..d.len {
        if d[i] == 0 { break; }
        msg.push(d[i]);
    }
    a11y_announce(copy(msg));
}

fn persist_all() {
    history_save(g_history);
    settings_save(g_settings);
    sudoku_save(g_sudoku);
}

fn clamp_history_scroll() {
    let vis = hist_visible_rows(g_ui.layout);
    var max_s = g_history.count - vis;
    if max_s < 0 { max_s = 0; }
    if g_ui.history_scroll < 0 { g_ui.history_scroll = 0; }
    if g_ui.history_scroll > max_s { g_ui.history_scroll = max_s; }
}

fn normalize_overlays() {
    if g_ui.settings_visible { g_ui.history_visible = false; }
    if g_ui.history_visible { g_ui.settings_visible = false; }
}

fn toggle_sound() {
    if g_settings.sound {
        feedback();
        g_settings.sound = false;
        settings_save(g_settings);
        a11y_announce("Sound off");
    } else {
        g_settings.sound = true;
        settings_save(g_settings);
        feedback();
        a11y_announce("Sound on");
    }
}

fn toggle_haptics() {
    if g_settings.haptics {
        feedback();
        g_settings.haptics = false;
        settings_save(g_settings);
        a11y_announce("Haptics off");
    } else {
        g_settings.haptics = true;
        settings_save(g_settings);
        feedback();
        a11y_announce("Haptics on");
    }
}

fn toggle_theme() {
    feedback();
    if g_settings.theme == 0 { g_settings.theme = 1; }
    else { g_settings.theme = 0; }
    settings_save(g_settings);
    if g_settings.theme == 1 { a11y_announce("Light theme"); }
    else { a11y_announce("Dark theme"); }
}

fn close_settings() {
    feedback();
    g_ui.settings_visible = false;
}

fn close_history() {
    feedback();
    g_ui.history_visible = false;
}

fn history_do_clear() {
    feedback();
    history_clear(g_history);
    g_ui.history_scroll = 0;
    a11y_announce("History cleared");
}

fn history_move_newer() {
    feedback();
    if g_ui.history_scroll > 0 { g_ui.history_scroll -= 1; }
    clamp_history_scroll();
}

fn history_move_older() {
    feedback();
    g_ui.history_scroll += 1;
    clamp_history_scroll();
}

fn history_delete_idx(idx: i32) {
    feedback();
    history_delete_newest(g_history, idx);
    clamp_history_scroll();
    a11y_announce("Entry deleted");
}

fn history_recall_idx(idx: i32) {
    feedback();
    if history_ok_newest(g_history, idx) {
        let v = history_value_newest(g_history, idx);
        recall_value(g_state, v);
        g_ui.history_visible = false;
        announce_state();
        announce_result();
    } else {
        a11y_announce("Cannot recall error");
    }
}

fn calc_apply_and_announce(a: Action, is_equals: bool) {
    apply(g_state, g_history, g_ui, a);
    feedback();
    normalize_overlays();
    announce_state();
    if is_equals || has_error(g_state) { announce_result(); }
}

fn ensure_booted() {
    if g_booted { return; }
    g_booted = true;
    g_show_crash = crash_len() > 0;
    g_settings = settings_load();
    g_history = history_load();
    if !sudoku_load_into(g_sudoku) {
        g_sudoku = new_sudoku();
        g_sudoku.showing_difficulty = true;
        g_sudoku.game_over = false;
        g_sudoku.mistakes = 0;
    } else {
        g_sudoku.mistake_msg_timer = 0;
    }
    a11y_set("GooseCalc calculator");
}

export fn goose_handle_pointer(x: i32, y: i32, pid: i32, ev_type: i32) -> i32 {
    ensure_booted();
    if g_game_mode == 2 {
        fbw_mobile_pointer(x, y, pid, ev_type);
        if fbw_should_exit_to_calc() != 0 {
            fbw_mobile_save_now();
            fbw_bgm_stop();
            fbw_clear_exit_flag();
            g_game_mode = 0;
            fbw_set_orientation(0);
            g_ui.layout = empty_layout();
        }
        return 1;
    }
    if ev_type == 1 {
        return goose_handle_touch(x, y, 1);
    }
    return 1;
}

export fn goose_handle_touch(x: i32, y: i32, bDown: i32) -> i32 {
    ensure_booted();
    if g_game_mode == 2 {
        fbw_mobile_pointer(x, y, 0, if bDown != 0 { 1 } else { 0 });
        if fbw_should_exit_to_calc() != 0 {
            fbw_mobile_save_now();
            fbw_bgm_stop();
            fbw_clear_exit_flag();
            g_game_mode = 0;
            fbw_set_orientation(0);
            g_ui.layout = empty_layout();
        }
        return 1;
    }
    if bDown == 0 { return 1; }
    let fx = x as f32;
    let fy = y as f32;

    if g_ui.layout.width == 0 {
        g_ui.layout = compute(screen_w(), screen_h());
    }

    if g_show_crash {
        crash_clear();
        g_show_crash = false;
        return 1;
    }

    // === Sudoku mode ===
    if g_game_mode == 1 {
        let w = screen_w();
        let h = screen_h();
        if g_sudoku.mistake_msg_timer > 0 {
            // Ignore taps while the mistake toast is up
            return 1;
        }
        let sl = compute_sudoku_layout(w, h);

        // Difficulty dialog overlay
        if g_sudoku.showing_difficulty || g_sudoku.game_over {
            let diff = sudoku_difficulty_at(sl, fx, fy);
            if diff == 0 {
                sudoku_load_difficulty(SudokuDifficulty.Easy);
                feedback();
                sudoku_save(g_sudoku);
                g_ui.pressed = -1; g_ui.flash = 0;
            } else if diff == 1 {
                sudoku_load_difficulty(SudokuDifficulty.Medium);
                feedback();
                sudoku_save(g_sudoku);
                g_ui.pressed = -1; g_ui.flash = 0;
            } else if diff == 2 {
                sudoku_load_difficulty(SudokuDifficulty.Hard);
                feedback();
                sudoku_save(g_sudoku);
                g_ui.pressed = -1; g_ui.flash = 0;
            }
            // Taps outside buttons do nothing — must pick a difficulty
            return 1;
        }

        // Board tap — select a cell
        let cell = sudoku_board_cell_at(sl, fx, fy);
        if cell >= 0 {
            sudoku_select_cell(g_sudoku, cell);
            feedback();
            sudoku_save(g_sudoku);
            g_ui.pressed = -1;
            g_ui.flash = 0;
            return 1;
        }

        // Keypad tap — 4 cols x 3 rows (0..8 digits, CLR, RST, EXIT)
        let slot = sudoku_button_at(sl, fx, fy);
        if slot >= 0 {
            let sbtn = sudoku_slot_id(slot);
            if sbtn == 17 {
                sudoku_save(g_sudoku);
                feedback();
                g_game_mode = 0;
                g_ui.pressed = -1;
                g_ui.flash = 0;
                return 1;
            }
            if sbtn >= 0 && sbtn <= 8 {
                sudoku_set_cell(sbtn + 1);
                feedback();
                sudoku_save(g_sudoku);
            } else if sbtn == 12 {
                sudoku_clear_cell();
                feedback();
                sudoku_save(g_sudoku);
            } else if sbtn == 16 {
                sudoku_restart_puzzle(g_sudoku);
                feedback();
                sudoku_save(g_sudoku);
            }
            if sbtn >= 0 {
                g_ui.pressed = sbtn;
                g_ui.flash = 8;
            }
        }
        return 1;
    }

    // === Calculator mode ===
    if g_ui.settings_visible {
        let sb = settings_button_at(g_ui.layout, fx, fy);
        if sb == 0 {
            toggle_sound();
        } else if sb == 1 {
            toggle_haptics();
        } else if sb == 2 {
            toggle_theme();
        } else if sb == 3 {
            close_settings();
        }
        return 1;
    }

    if g_ui.history_visible {
        if in_hist_close(g_ui.layout, fx, fy) {
            close_history();
            return 1;
        }
        if in_hist_clear(g_ui.layout, fx, fy) {
            history_do_clear();
            return 1;
        }
        if in_hist_up(g_ui.layout, fx, fy) {
            history_move_newer();
            return 1;
        }
        if in_hist_down(g_ui.layout, fx, fy) {
            history_move_older();
            return 1;
        }
        let del_idx = hist_delete_at(g_ui.layout, g_history, g_ui.history_scroll, fx, fy);
        if del_idx >= 0 {
            history_delete_idx(del_idx);
            return 1;
        }
        let row_idx = hist_row_at(g_ui.layout, g_history, g_ui.history_scroll, fx, fy);
        if row_idx >= 0 {
            history_recall_idx(row_idx);
            return 1;
        }
        return 1;
    }

    let btn = button_at(g_ui.layout, fx, fy);
    if btn < 0 { return 1; }
    feedback();

    // Cheat code detection (only in calculator mode)
    if check_fbw_cheat(btn) {
        g_game_mode = 2;
        g_ui.pressed = -1;
        g_ui.flash = 0;
        g_ui.layout = empty_layout();
        fbw_set_orientation(1);
        fbw_mobile_enter();
        fbw_bgm_start();
        fbw_sound_fx(4);
        return 1;
    }

    if check_cheat(btn) {
        g_game_mode = 1;
        // Resume an in-progress puzzle across calculator switches/restarts.
        // A fresh app, a solved board, or a finished game shows the picker.
        if g_sudoku.showing_difficulty || g_sudoku.game_over || g_sudoku.solved || g_sudoku.solution[0] == 0 {
            g_sudoku.showing_difficulty = true;
        }
        g_ui.pressed = btn;
        g_ui.flash = 8;
        a11y_announce("Sudoku");
        return 1;
    }

    let a = action_for(btn);
    apply(g_state, g_history, g_ui, a);
    normalize_overlays();
    // Press feedback: highlight this button for ~8 frames (~130ms)
    g_ui.pressed = btn;
    g_ui.flash = 8;
    announce_state();
    if btn == 14 || has_error(g_state) { announce_result(); }
    return 1;
}

export fn goose_draw() {
    ensure_booted();
    let w = screen_w();
    let h = screen_h();
    if w > 1 && h > 1 && (g_ui.layout.width != w || g_ui.layout.height != h) {
        g_ui.layout = compute(w, h);
        if g_ui.history_visible { clamp_history_scroll(); }
    }
    if g_show_crash {
        draw_crash(g_ui.layout);
        return;
    }

    // === Fractal Block World mode (horizontal mobile 3D + touch controls) ===
    if g_game_mode == 2 {
        fbw_mobile_tick_and_draw(w, h);
        if fbw_should_exit_to_calc() != 0 {
            fbw_mobile_save_now();
            fbw_bgm_stop();
            fbw_clear_exit_flag();
            g_game_mode = 0;
            fbw_set_orientation(0);
            g_ui.layout = empty_layout();
        }
        return;
    }

    // Tick flash countdown (calculator & sudoku)
    var highlight: i32 = -1;
    if g_ui.flash > 0 && g_ui.pressed >= 0 {
        highlight = g_ui.pressed;
        g_ui.flash -= 1;
        if g_ui.flash == 0 { g_ui.pressed = -1; }
    }

    // === Sudoku mode ===
    if g_game_mode == 1 {
        // Count down mistake message timer
        if g_sudoku.mistake_msg_timer > 0 {
            g_sudoku.mistake_msg_timer -= 1;
        }
        draw_sudoku(g_ui.layout, g_sudoku, highlight);
        return;
    }

    // === Calculator mode ===
    draw_calculator(g_ui.layout, g_state, highlight, g_settings.theme);
    if g_ui.history_visible {
        draw_history(g_ui.layout, g_history, g_ui, g_settings.theme);
    }
    if g_ui.settings_visible {
        draw_settings(g_ui.layout, g_settings);
    }
}

export fn goose_handle_back() -> i32 {
    ensure_booted();
    if g_ui.settings_visible { g_ui.settings_visible = false; return 1; }
    if g_ui.history_visible { g_ui.history_visible = false; return 1; }
    if g_game_mode == 2 {
        let st = core();
        if st.screen != SCREEN_PLAY {
            fbw_mobile_save_now();
            st.screen = SCREEN_PLAY;
        } else {
            fbw_mobile_save_now();
            st.screen = SCREEN_PAUSE;
        }
        return 1;
    }
    if g_game_mode == 1 {
        if g_sudoku.showing_difficulty || g_sudoku.game_over {
            // Can't back out of difficulty dialog
            return 1;
        }
        sudoku_save(g_sudoku);
        g_game_mode = 0;
        return 1;
    }
    if g_show_crash { crash_clear(); g_show_crash = false; return 1; }
    persist_all();
    return 0;
}

export fn goose_handle_key(keycode: i32) -> i32 {
    ensure_booted();
    if g_game_mode == 2 { return 0; }
    if g_show_crash {
        crash_clear();
        g_show_crash = false;
        return 1;
    }

    // === Sudoku mode ===
    if g_game_mode == 1 {
        if g_sudoku.mistake_msg_timer > 0 { return 0; }
        if g_sudoku.showing_difficulty || g_sudoku.game_over {
            if keycode == '1' {
                sudoku_load_difficulty(SudokuDifficulty.Easy);
                feedback();
                sudoku_save(g_sudoku);
                a11y_announce("Easy Sudoku");
                return 1;
            }
            if keycode == '2' {
                sudoku_load_difficulty(SudokuDifficulty.Medium);
                feedback();
                sudoku_save(g_sudoku);
                a11y_announce("Medium Sudoku");
                return 1;
            }
            if keycode == '3' {
                sudoku_load_difficulty(SudokuDifficulty.Hard);
                feedback();
                sudoku_save(g_sudoku);
                a11y_announce("Hard Sudoku");
                return 1;
            }
            return 0;
        }
        if keycode >= '1' && keycode <= '9' {
            sudoku_set_cell(keycode - '0');
            feedback();
            sudoku_save(g_sudoku);
            a11y_announce("Sudoku");
            return 1;
        }
        if keycode == 8 || keycode == 127 || keycode == '0' {
            sudoku_clear_cell();
            feedback();
            sudoku_save(g_sudoku);
            a11y_announce("Sudoku");
            return 1;
        }
        if keycode == 27 {
            sudoku_save(g_sudoku);
            g_game_mode = 0;
            return 1;
        }
        return 0;
    }

    // === Calculator overlays ===
    if g_ui.settings_visible {
        if keycode == 27 {
            close_settings();
            return 1;
        }
        if keycode == '1' { toggle_sound(); return 1; }
        if keycode == '2' { toggle_haptics(); return 1; }
        if keycode == '3' { toggle_theme(); return 1; }
        return 0;
    }
    if g_ui.history_visible {
        if keycode == 27 || keycode == 8 || keycode == 127 {
            close_history();
            return 1;
        }
        if keycode == 1001 {
            history_move_newer();
            return 1;
        }
        if keycode == 1002 {
            history_move_older();
            return 1;
        }
        return 0;
    }

    // === Calculator input (no cheat sequences via keyboard) ===
    if keycode >= '0' && keycode <= '9' {
        calc_apply_and_announce(Action.Digit { d: keycode - '0' }, false);
        return 1;
    }
    if keycode == '.' || keycode == ',' {
        calc_apply_and_announce(Action.Decimal, false);
        return 1;
    }
    if keycode == '+' {
        calc_apply_and_announce(Action.Add, false);
        return 1;
    }
    if keycode == '-' {
        calc_apply_and_announce(Action.Sub, false);
        return 1;
    }
    if keycode == '*' || keycode == 'x' || keycode == 'X' {
        calc_apply_and_announce(Action.Mul, false);
        return 1;
    }
    if keycode == '/' {
        calc_apply_and_announce(Action.Div, false);
        return 1;
    }
    if keycode == '^' {
        calc_apply_and_announce(Action.Pow, false);
        return 1;
    }
    if keycode == '=' || keycode == 10 || keycode == 13 {
        calc_apply_and_announce(Action.Equals, true);
        return 1;
    }
    if keycode == '%' {
        calc_apply_and_announce(Action.Percent, false);
        return 1;
    }
    if keycode == '!' {
        calc_apply_and_announce(Action.Sci { op: SciOp.Factorial }, false);
        return 1;
    }
    if keycode == 8 || keycode == 127 {
        calc_apply_and_announce(Action.Backspace, false);
        return 1;
    }
    if keycode == 27 || keycode == 'c' || keycode == 'C' {
        calc_apply_and_announce(Action.Clear, false);
        return 1;
    }
    if keycode == 'h' || keycode == 'H' {
        calc_apply_and_announce(Action.History, false);
        return 1;
    }
    if keycode == 's' || keycode == 'S' {
        calc_apply_and_announce(Action.Settings, false);
        return 1;
    }
    return 0;
}

export fn goose_force_resize() {
    g_ui.layout = empty_layout();
}

export fn goose_handle_suspend() {
    ensure_booted();
    if g_game_mode == 2 {
        fbw_mobile_save_now();
        fbw_bgm_pause();
    } else {
        persist_all();
    }
}

export fn goose_is_fbw() -> i32 {
    return if g_game_mode == 2 { 1 } else { 0 };
}
