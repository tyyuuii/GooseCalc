// calc_layout.goose — ALL constants + Rect/Layout/UIState + compute(w,h). Pure.

struct Rect {
    x1: f32, y1: f32, x2: f32, y2: f32,
}

struct Layout {
    buttons:    Rect[42],
    hist_panel: Rect,
    display:    Rect,
    width:      i32,
    height:     i32,
}

struct UIState {
    layout:           Layout,
    history_visible:  bool,
    pressed:          i32, // button index currently flashing (-1 = none)
    flash:            i32, // frames remaining on highlight
    history_scroll:   i32, // 0 = newest at top
    settings_visible: bool,
}

const DISPLAY_H_FRAC: f32 = 0.20;
const PANEL_W_FRAC:   f32 = 0.80;
const PANEL_H_FRAC:   f32 = 0.80;
const CHAR_CELL:      f32 = 8.0;
const CLOSE_SIZE:     f32 = 40.0;
const HIST_ROW_H:     f32 = 35.0;
const PAD:            f32 = 20.0;
const CRASH_BANNER_H: f32 = 80.0;

// Calculator visual layout tuning (all derived from screen size in compute()).
const DISPLAY_TOP_FRAC:    f32 = 0.020;
const DISPLAY_BOTTOM_FRAC: f32 = 0.012;
const GRID_TOP_GAP_FRAC:   f32 = 0.010;
const GRID_MARGIN_X_FRAC:  f32 = 0.032;
const GRID_MARGIN_X_MIN:   f32 = 12.0;
const GRID_MARGIN_X_MAX:   f32 = 72.0;
const GRID_GAP_FRAC:       f32 = 0.016;
const GRID_GAP_MIN:        f32 = 8.0;
const GRID_GAP_MAX:        f32 = 30.0;
const GRID_BOTTOM_FRAC:    f32 = 0.028;
const GRID_BOTTOM_MIN:     f32 = 12.0;
const GRID_BOTTOM_MAX:     f32 = 36.0;

const BTN_COLS:   i32 = 6;
const BTN_ROWS:   i32 = 7;
const BTN_COUNT:  i32 = 42;
const BTN_ACTIVE: i32 = 41;   // indices 0..40 are real keys; slot 41 maps to empty

// History / Settings overlay geometry shared by drawing and hit-testing.
const HIST_HEADER_H:      f32 = 60.0;
const HIST_FOOTER_H:      f32 = 52.0;
const HIST_DEL_W:         f32 = 32.0;
const HIST_CTRL_H:        f32 = 34.0;
const SETTINGS_MAX_BTN_W: f32 = 520.0;

// Calculator slot ordering (6 cols x 7 rows, row-major slots -> button id).
const BTN_SLOTS: i32[42] = [
    0, 1, 2, 3, 18, 19,
    4, 5, 6, 7, 20, 21,
    8, 9, 10, 11, 22, 23,
    12, 13, 14, 15, 24, 25,
    16, 17, 26, 27, 28, 29,
    30, 31, 32, 33, 34, 35,
    36, 37, 38, 39, 40, -1,
];

const SCALE_DISPLAY:    i32 = 12;   // max auto-shrink scale for display result
const SCALE_BUTTON:     i32 = 6;    // Sudoku button font scale (unchanged)
const SCALE_BUTTON_MAX: i32 = 10;   // calculator keys auto-size up to this
const SCALE_HIST:       i32 = 3;
const SCALE_CRASH:      i32 = 2;

// === Sudoku game ===

const SUDOKU_SIZE:  i32 = 9;
const SUDOKU_CELLS: i32 = 81;   // 9 * 9

// Difficulty levels: number of pre-filled cells
const SUDOKU_EASY_FILLED:   i32 = 40;
const SUDOKU_MEDIUM_FILLED: i32 = 32;
const SUDOKU_HARD_FILLED:   i32 = 26;

enum SudokuDifficulty { Easy, Medium, Hard }

// Sudoku game state
struct SudokuGame {
    values:             i32[81], // 0-9, 0 = empty
    fixed:              u8[81],  // 0 or 1 — 1 means part of the original puzzle
    solution:           i32[81], // the correct solution for each cell
    wrong:              u8[81],  // 0 or 1 — 1 means user placed a wrong number
    cursor:             i32,     // 0-80, currently selected cell
    solved:             bool,    // true when puzzle is completed correctly
    highlight_num:      i32,     // 1-9 to highlight matching cells, -1 = none
    difficulty:         SudokuDifficulty,
    mistakes:           i32,  // count of wrong moves
    showing_difficulty: bool, // true when difficulty dialog is shown
    game_over:          bool, // true when mistakes >= 3 and waiting for difficulty pick
    mistake_msg_timer:  i32,  // frames remaining for "you made a mistake" dialog (60 = ~1s)
}

// Shared responsive Sudoku layout (consumed by both drawing and hit-testing).
struct SudokuLayout {
    board:         Rect,     // exact square 9x9 board area
    buttons:       Rect[12], // keypad buttons in visual reading order (4 cols x 3 rows)
    header:        Rect,     // header area for title / difficulty / mistake pips
    dialog:        Rect,     // difficulty/game-over modal panel
    diff_buttons:  Rect[3],  // Easy, Medium, Hard buttons inside dialog (indices 0,1,2)
    mistake_panel: Rect,     // mistake toast panel, centered
    is_landscape:  bool,
}

fn new_sudoku() -> SudokuGame {
    return SudokuGame {
        values:             [0; 81],
        fixed:              [0; 81],
        solution:           [0; 81],
        wrong:              [0; 81],
        cursor:             0,
        solved:             false,
        highlight_num:      -1,
        difficulty:         SudokuDifficulty.Easy,
        mistakes:           0,
        showing_difficulty: true,   // show difficulty on first launch
        game_over:          false,
        mistake_msg_timer:  0,
    };
}

fn empty_rect() -> Rect {
    return Rect { x1: 0.0, y1: 0.0, x2: 0.0, y2: 0.0 };
}

fn empty_layout() -> Layout {
    return Layout {
        buttons:    [empty_rect(); 42],
        hist_panel: empty_rect(),
        display:    empty_rect(),
        width:      0, height: 0,
    };
}

fn new_ui() -> UIState {
    return UIState {
        layout:           empty_layout(),
        history_visible:  false,
        pressed:          -1,
        flash:            0,
        history_scroll:   0,
        settings_visible: false,
    };
}

fn slot_button_id(slot: i32) -> i32 {
    if slot < 0 || slot >= 42 { return -1; }
    return BTN_SLOTS[slot];
}

fn calc_clamp_f32(v: f32, lo: f32, hi: f32) -> f32 {
    if v < lo { return lo; }
    if v > hi { return hi; }
    return v;
}

fn calc_margin_x(wf: f32) -> f32 {
    return calc_clamp_f32(wf * GRID_MARGIN_X_FRAC, GRID_MARGIN_X_MIN, GRID_MARGIN_X_MAX);
}

// Shared display card rect (layout + drawing agree on the same inset card).
fn calc_display_card(w: i32, h: i32) -> Rect {
    let wf = w as f32;
    let hf = h as f32;
    let display_h = hf * DISPLAY_H_FRAC;
    let mx = calc_margin_x(wf);
    return Rect {
        x1: mx,
        y1: hf * DISPLAY_TOP_FRAC,
        x2: wf - mx,
        y2: display_h - hf * DISPLAY_BOTTOM_FRAC,
    };
}

fn compute(w: i32, h: i32) -> Layout {
    var lay = empty_layout();
    lay.width = w;
    lay.height = h;
    let wf_raw = w as f32;
    let hf_raw = h as f32;
    let wf = if wf_raw < 1.0 { 1.0 } else { wf_raw };
    let hf = if hf_raw < 1.0 { 1.0 } else { hf_raw };
    let is_land = wf > hf;
    let short_s = if wf < hf { wf } else { hf };

    var grid_x1: f32 = 0.0;
    var grid_x2: f32 = wf;
    var grid_y1: f32 = 0.0;
    var grid_y2: f32 = hf;
    var cell_w:  f32 = 1.0;
    var cell_h:  f32 = 1.0;
    var gap_x:   f32 = 1.0;
    var gap_y:   f32 = 1.0;

    if is_land {
        // Landscape: display card on the left (~34% width), keypad on the right.
        var mx = calc_clamp_f32(wf * 0.025, 12.0, 48.0);
        if mx > wf * 0.20 { mx = wf * 0.10; }
        var my = calc_clamp_f32(hf * 0.03, 8.0, 32.0);
        if my > hf * 0.20 { my = hf * 0.08; }
        let usable_w = wf - mx * 2.0;
        let usable_h = hf - my * 2.0;
        let base_gap = calc_clamp_f32(short_s * 0.014, 6.0, 22.0);
        let side_gap = if base_gap < usable_w * 0.06 { base_gap } else { usable_w * 0.06 };
        let disp_w = (usable_w - side_gap) * 0.36;
        let disp_x2 = mx + disp_w;
        lay.display = Rect {
            x1: mx, y1: my, x2: disp_x2, y2: hf - my,
        };
        grid_x1 = disp_x2 + side_gap;
        grid_x2 = wf - mx;
        grid_y1 = my;
        grid_y2 = hf - my;
        let grid_w = grid_x2 - grid_x1;
        let grid_h = grid_y2 - grid_y1;
        gap_x = calc_clamp_f32(short_s * GRID_GAP_FRAC, 6.0, 20.0);
        gap_y = gap_x;
        if gap_x > grid_w * 0.08 { gap_x = grid_w * 0.08; }
        if gap_y > grid_h * 0.08 { gap_y = grid_h * 0.08; }
        cell_w = (grid_w - gap_x * ((BTN_COLS - 1) as f32)) / (BTN_COLS as f32);
        cell_h = (grid_h - gap_y * ((BTN_ROWS - 1) as f32)) / (BTN_ROWS as f32);
    } else {
        // Portrait / square: display card on top, keypad below.
        lay.display = calc_display_card(w, h);
        var mx = calc_margin_x(wf);
        if mx > wf * 0.25 { mx = wf * 0.10; }
        grid_x1 = mx;
        grid_x2 = wf - mx;
        let display_h = hf * DISPLAY_H_FRAC;
        grid_y1 = display_h + hf * GRID_TOP_GAP_FRAC;
        var gy2 = hf - calc_clamp_f32(short_s * GRID_BOTTOM_FRAC, GRID_BOTTOM_MIN, GRID_BOTTOM_MAX);
        if gy2 <= grid_y1 { gy2 = grid_y1 + hf * 0.05; }
        grid_y2 = gy2;
        let grid_w = grid_x2 - grid_x1;
        let grid_h = grid_y2 - grid_y1;
        gap_x = calc_clamp_f32(short_s * GRID_GAP_FRAC, GRID_GAP_MIN, GRID_GAP_MAX);
        gap_y = gap_x;
        if gap_x > grid_w * 0.08 { gap_x = grid_w * 0.08; }
        if gap_y > grid_h * 0.08 { gap_y = grid_h * 0.08; }
        cell_w = (grid_w - gap_x * ((BTN_COLS - 1) as f32)) / (BTN_COLS as f32);
        cell_h = (grid_h - gap_y * ((BTN_ROWS - 1) as f32)) / (BTN_ROWS as f32);
    }
    if cell_w < 1.0 { cell_w = 1.0; }
    if cell_h < 1.0 { cell_h = 1.0; }
    if gap_x < 0.0 { gap_x = 0.0; }
    if gap_y < 0.0 { gap_y = 0.0; }

    var slot: i32 = 0;
    while slot < BTN_COUNT {
        let id = slot_button_id(slot);
        if id >= 0 && id < BTN_ACTIVE {
            let row = slot / BTN_COLS;
            let col = slot % BTN_COLS;
            let x1 = grid_x1 + (col as f32) * (cell_w + gap_x);
            let y1 = grid_y1 + (row as f32) * (cell_h + gap_y);
            lay.buttons[id] = Rect { x1: x1, y1: y1, x2: x1 + cell_w, y2: y1 + cell_h };
        }
        slot += 1;
    }

    var pw = wf * PANEL_W_FRAC;
    let ph = hf * PANEL_H_FRAC;
    if is_land {
        let cap_w = hf * 1.45;
        if pw > cap_w { pw = cap_w; }
    }
    if pw < 1.0 { pw = 1.0; }
    lay.hist_panel = Rect {
        x1: (wf - pw) * 0.5, y1: (hf - ph) * 0.5,
        x2: (wf + pw) * 0.5, y2: (hf + ph) * 0.5,
    };
    return lay;
}

// === Shared overlay geometry (draw + hit-test must agree) ===

fn hist_close_rect(lay: const Layout&) -> Rect {
    let p = lay.hist_panel;
    return Rect {
        x1: p.x2 - CLOSE_SIZE - 10.0,
        y1: p.y1 + 10.0,
        x2: p.x2 - 10.0,
        y2: p.y1 + 10.0 + CLOSE_SIZE,
    };
}

fn hist_clear_rect(lay: const Layout&) -> Rect {
    let p = lay.hist_panel;
    let close = hist_close_rect(lay);
    let x2 = close.x1 - 8.0;
    var w = calc_clamp_f32((p.x2 - p.x1) * 0.16, 44.0, 84.0);
    let avail = x2 - (p.x1 + 8.0);
    if avail < w {
        w = if avail > 20.0 { avail } else { 20.0 };
    }
    return Rect {
        x1: x2 - w,
        y1: p.y1 + 10.0,
        x2: x2,
        y2: close.y2,
    };
}

fn hist_up_rect(lay: const Layout&) -> Rect {
    let p = lay.hist_panel;
    let y1 = p.y2 - HIST_FOOTER_H + (HIST_FOOTER_H - HIST_CTRL_H) * 0.5;
    var bw = calc_clamp_f32((p.x2 - p.x1) * 0.18, 64.0, 110.0);
    let avail = (p.x2 - p.x1) - PAD * 2.0;
    if avail < bw * 2.0 && avail > 2.0 { bw = avail * 0.5; }
    let x1 = p.x1 + PAD;
    return Rect { x1: x1, y1: y1, x2: x1 + bw, y2: y1 + HIST_CTRL_H };
}

fn hist_down_rect(lay: const Layout&) -> Rect {
    let p = lay.hist_panel;
    let y1 = p.y2 - HIST_FOOTER_H + (HIST_FOOTER_H - HIST_CTRL_H) * 0.5;
    var bw = calc_clamp_f32((p.x2 - p.x1) * 0.18, 64.0, 110.0);
    let avail = (p.x2 - p.x1) - PAD * 2.0;
    if avail < bw * 2.0 && avail > 2.0 { bw = avail * 0.5; }
    let x2 = p.x2 - PAD;
    return Rect { x1: x2 - bw, y1: y1, x2: x2, y2: y1 + HIST_CTRL_H };
}

fn calc_hist_visible_rows(lay: const Layout&) -> i32 {
    let p = lay.hist_panel;
    let area = (p.y2 - p.y1) - HIST_HEADER_H - HIST_FOOTER_H;
    if area <= 0.0 { return 0; }
    var n = (area / HIST_ROW_H) as i32;
    if n < 0 { n = 0; }
    if n > 32 { n = 32; }
    return n;
}

fn hist_row_rect(lay: const Layout&, row: i32) -> Rect {
    let p = lay.hist_panel;
    let y1 = p.y1 + HIST_HEADER_H + (row as f32) * HIST_ROW_H;
    return Rect {
        x1: p.x1 + 14.0,
        y1: y1,
        x2: p.x2 - 14.0,
        y2: y1 + HIST_ROW_H,
    };
}

fn hist_row_delete_rect(lay: const Layout&, row: i32) -> Rect {
    let rr = hist_row_rect(lay, row);
    let bh: f32 = 26.0;
    let cy = (rr.y1 + rr.y2) * 0.5;
    let x2 = rr.x2 - 8.0;
    return Rect {
        x1: x2 - HIST_DEL_W,
        y1: cy - bh * 0.5,
        x2: x2,
        y2: cy + bh * 0.5,
    };
}

fn settings_btn_rect(lay: const Layout&, k: i32) -> Rect {
    let p = lay.hist_panel;
    let ph = p.y2 - p.y1;
    let pw = p.x2 - p.x1;
    let margin = calc_clamp_f32(pw * 0.10, 20.0, 60.0);
    var top_off = calc_clamp_f32(ph * 0.18, 90.0, 150.0);
    if top_off > ph * 0.35 { top_off = ph * 0.22; }
    var bot_off = calc_clamp_f32(ph * 0.10, 36.0, 100.0);
    if bot_off > ph * 0.18 { bot_off = ph * 0.08; }
    var top = p.y1 + top_off;
    var bot = p.y2 - bot_off;
    if bot <= top + 6.0 {
        top = p.y1 + ph * 0.15;
        bot = p.y2 - ph * 0.08;
        if bot <= top + 3.0 { bot = top + 3.0; }
    }
    let gap = calc_clamp_f32(ph * 0.02, 8.0, 22.0);
    var bh = (bot - top - gap * 2.0) / 3.0;
    if bh < 1.0 { bh = 1.0; }
    var inner_w = pw - margin * 2.0;
    if inner_w < 1.0 { inner_w = 1.0; }
    let bw = if inner_w < SETTINGS_MAX_BTN_W { inner_w } else { SETTINGS_MAX_BTN_W };
    let bx1 = (p.x1 + p.x2) * 0.5 - bw * 0.5;
    let y1 = top + (k as f32) * (bh + gap);
    return Rect { x1: bx1, y1: y1, x2: bx1 + bw, y2: y1 + bh };
}

fn button_font_px(scale: i32) -> i32 {
    return scale * (CHAR_CELL as i32);
}

// === Responsive Sudoku layout ===

fn sudoku_min_f32(a: f32, b: f32) -> f32 {
    return if a < b { a } else { b };
}

fn sudoku_max_f32(a: f32, b: f32) -> f32 {
    return if a > b { a } else { b };
}

fn compute_sudoku_layout(w: i32, h: i32) -> SudokuLayout {
    let wf_raw = w as f32;
    let hf_raw = h as f32;
    let wf = if wf_raw < 1.0 { 1.0 } else { wf_raw };
    let hf = if hf_raw < 1.0 { 1.0 } else { hf_raw };
    let is_land = wf > hf;
    let short_s = sudoku_min_f32(wf, hf);

    var sl = SudokuLayout {
        board:         empty_rect(),
        buttons:       [empty_rect(); 12],
        header:        empty_rect(),
        dialog:        empty_rect(),
        diff_buttons:  [empty_rect(); 3],
        mistake_panel: empty_rect(),
        is_landscape:  is_land,
    };

    let margin_x = sudoku_min_f32(
        calc_clamp_f32(short_s * 0.035, 12.0, 72.0),
        wf * 0.25);
    let top_m = sudoku_min_f32(
        calc_clamp_f32(hf * 0.018, 10.0, 48.0),
        hf * 0.06);
    let bottom_m = top_m;
    let gap = calc_clamp_f32(short_s * 0.016, 8.0, 28.0);
    let kgap = sudoku_min_f32(
        calc_clamp_f32(short_s * 0.014, 8.0, 24.0),
        short_s * 0.04);

    let header_h = sudoku_min_f32(
        calc_clamp_f32(short_s * 0.085, 44.0, 120.0),
        hf * 0.25);
    sl.header = Rect {
        x1: margin_x,
        y1: top_m,
        x2: wf - margin_x,
        y2: top_m + header_h,
    };

    let content_top = top_m + header_h + gap;
    var content_bottom = hf - bottom_m;
    if content_bottom <= content_top + 1.0 {
        content_bottom = content_top + 1.0;
    }
    let cw = wf - margin_x * 2.0;
    let ch = content_bottom - content_top;

    // Difficulty / game-over modal panel, centered.
    var dialog_w = wf * 0.70;
    var dialog_h = hf * 0.50;
    if is_land {
        dialog_w = sudoku_min_f32(dialog_w, hf * 0.90);
        dialog_h = sudoku_min_f32(dialog_h, hf * 0.78);
    } else {
        dialog_h = sudoku_min_f32(dialog_h, wf * 1.10);
    }
    let dlg_x1 = (wf - dialog_w) * 0.5;
    let dlg_y1 = (hf - dialog_h) * 0.5;
    sl.dialog = Rect {
        x1: dlg_x1,
        y1: dlg_y1,
        x2: dlg_x1 + dialog_w,
        y2: dlg_y1 + dialog_h,
    };

    // Three stacked difficulty buttons inside the dialog.
    let db_w = dialog_w * 0.56;
    let db_x1 = dlg_x1 + (dialog_w - db_w) * 0.5;
    let db_top = dlg_y1 + dialog_h * 0.42;
    let db_bottom = dlg_y1 + dialog_h * 0.92;
    let db_gap = dialog_h * 0.045;
    var db_h = (db_bottom - db_top - db_gap * 2.0) / 3.0;
    if db_h < 1.0 { db_h = 1.0; }
    var di = 0;
    while di < 3 {
        let y1 = db_top + (di as f32) * (db_h + db_gap);
        sl.diff_buttons[di] = Rect {
            x1: db_x1,
            y1: y1,
            x2: db_x1 + db_w,
            y2: y1 + db_h,
        };
        di += 1;
    }

    // Mistake toast panel, centered and wide enough for the message.
    let mistake_w = sudoku_min_f32(
        calc_clamp_f32(short_s * 0.78, 200.0, 900.0),
        wf - margin_x * 2.0);
    let mistake_h = sudoku_min_f32(
        calc_clamp_f32(short_s * 0.14, 64.0, 160.0),
        hf * 0.30);
    let mist_x1 = (wf - mistake_w) * 0.5;
    let mist_y1 = (hf - mistake_h) * 0.5;
    sl.mistake_panel = Rect {
        x1: mist_x1,
        y1: mist_y1,
        x2: mist_x1 + mistake_w,
        y2: mist_y1 + mistake_h,
    };

    if is_land {
        // Landscape: square board on the left, keypad on the right.
        let raw_side = sudoku_max_f32(
            sudoku_min_f32(ch, cw * 0.50),
            1.0);
        // Snap board side to a multiple of 9 so every cell is an exact size,
        // and place it on integer pixels so width == height exactly in f32.
        var side_i = raw_side as i32;
        if side_i >= 9 { side_i = (side_i / 9) * 9; }
        if side_i < 1 { side_i = 1; }
        let board_side = side_i as f32;
        let bx1 = margin_x as i32 as f32;
        let by1 = ((content_top + (ch - board_side) * 0.5) as i32) as f32;
        sl.board = Rect {
            x1: bx1,
            y1: by1,
            x2: bx1 + board_side,
            y2: by1 + board_side,
        };

        let kp_x1 = bx1 + board_side + gap;
        var kp_x2 = wf - margin_x;
        if kp_x2 <= kp_x1 {
            kp_x2 = kp_x1 + 1.0;
        }
        let kp_w = kp_x2 - kp_x1;
        let kp_h = ch;
        let k_by_w = (kp_w - kgap * 3.0) / 4.0;
        let k_by_h = (kp_h - kgap * 2.0) / 3.0;
        var ksize = sudoku_min_f32(k_by_w, k_by_h);
        if ksize < 1.0 { ksize = 1.0; }
        let grid_w = ksize * 4.0 + kgap * 3.0;
        let grid_h = ksize * 3.0 + kgap * 2.0;
        let grid_x = kp_x1 + (kp_w - grid_w) * 0.5;
        let grid_y = content_top + (kp_h - grid_h) * 0.5;
        var row = 0;
        while row < 3 {
            var col = 0;
            while col < 4 {
                let slot = row * 4 + col;
                let x1 = grid_x + (col as f32) * (ksize + kgap);
                let y1 = grid_y + (row as f32) * (ksize + kgap);
                sl.buttons[slot] = Rect {
                    x1: x1,
                    y1: y1,
                    x2: x1 + ksize,
                    y2: y1 + ksize,
                };
                col += 1;
            }
            row += 1;
        }
    } else {
        // Portrait / square: square board below header, keypad below board.
        let raw_side = sudoku_min_f32(cw, ch * 0.58);
        // Snap board side to a multiple of 9 so every cell is an exact size,
        // and place it on integer pixels so width == height exactly in f32.
        var side_i = raw_side as i32;
        if side_i >= 9 { side_i = (side_i / 9) * 9; }
        if side_i < 1 { side_i = 1; }
        let board_side = side_i as f32;
        let bx1 = (((wf - board_side) * 0.5) as i32) as f32;
        let by1 = content_top as i32 as f32;
        sl.board = Rect {
            x1: bx1,
            y1: by1,
            x2: bx1 + board_side,
            y2: by1 + board_side,
        };

        let kp_y1 = by1 + board_side + gap;
        var kp_y2 = content_bottom;
        if kp_y2 <= kp_y1 {
            kp_y2 = kp_y1 + 1.0;
        }
        let kp_w = cw;
        let kp_h = kp_y2 - kp_y1;
        let k_by_w = (kp_w - kgap * 3.0) / 4.0;
        let k_by_h = (kp_h - kgap * 2.0) / 3.0;
        var ksize = sudoku_min_f32(k_by_w, k_by_h);
        if ksize < 1.0 { ksize = 1.0; }
        let grid_w = ksize * 4.0 + kgap * 3.0;
        let grid_h = ksize * 3.0 + kgap * 2.0;
        let grid_x = margin_x + (kp_w - grid_w) * 0.5;
        let grid_y = kp_y1 + (kp_h - grid_h) * 0.5;
        var row = 0;
        while row < 3 {
            var col = 0;
            while col < 4 {
                let slot = row * 4 + col;
                let x1 = grid_x + (col as f32) * (ksize + kgap);
                let y1 = grid_y + (row as f32) * (ksize + kgap);
                sl.buttons[slot] = Rect {
                    x1: x1,
                    y1: y1,
                    x2: x1 + ksize,
                    y2: y1 + ksize,
                };
                col += 1;
            }
            row += 1;
        }
    }

    return sl;
}

fn sudoku_board_cell_at(sl: const SudokuLayout&, x: f32, y: f32) -> i32 {
    let b = &sl.board;
    if x < b.x1 || x >= b.x2 || y < b.y1 || y >= b.y2 {
        return -1;
    }
    let bw = b.x2 - b.x1;
    let bh = b.y2 - b.y1;
    if bw <= 0.0 || bh <= 0.0 {
        return -1;
    }
    let cell_w = bw / 9.0;
    let cell_h = bh / 9.0;
    let col = ((x - b.x1) / cell_w) as i32;
    let row = ((y - b.y1) / cell_h) as i32;
    if col < 0 || col >= 9 || row < 0 || row >= 9 {
        return -1;
    }
    return row * 9 + col;
}

fn sudoku_button_at(sl: const SudokuLayout&, x: f32, y: f32) -> i32 {
    var i: i32 = 0;
    while i < 12 {
        let r = &sl.buttons[i];
        if x >= r.x1 && x < r.x2 && y >= r.y1 && y < r.y2 {
            return i;
        }
        i += 1;
    }
    return -1;
}

fn sudoku_difficulty_at(sl: const SudokuLayout&, x: f32, y: f32) -> i32 {
    var i: i32 = 0;
    while i < 3 {
        let r = &sl.diff_buttons[i];
        if x >= r.x1 && x < r.x2 && y >= r.y1 && y < r.y2 {
            return i;
        }
        i += 1;
    }
    return -1;
}

fn sudoku_slot_id(slot: i32) -> i32 {
    if slot < 0 || slot > 11 {
        return -1;
    }
    if slot <= 8 {
        return slot;
    }
    if slot == 9 {
        return 12;
    }
    if slot == 10 {
        return 16;
    }
    return 17;
}

// === Sudoku generator ===

// Seed counter — increments each time a puzzle is generated, ensuring
// each puzzle is different without needing the os module.
var g_rng_seed: u32 = 1;

// Simple deterministic-but-seeded PRNG: xorshift32
struct SimpleRng { state: u32 }

fn rng_new(seed: u32) -> SimpleRng {
    return SimpleRng { state: seed };
}

fn rng_next(rng: SimpleRng&) -> u32 {
    var x = rng.state;
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    rng.state = x;
    return x;
}

// Generate a complete, valid solved 9x9 Sudoku grid using backtracking.
// Fills `grid` in place. Starts with diagonal 3x3 boxes seeded for efficiency.
fn generate_full_grid(grid: i32[81]&, rng: SimpleRng&) {
    // Start with an empty grid
    var i = 0;
    while i < 81 {
        grid[i] = 0;
        i += 1;
    }

    // Fill the diagonal 3x3 boxes first (they are independent of each other)
    var box = 0;
    while box < 3 {
        var nums: i32[9] = [1, 2, 3, 4, 5, 6, 7, 8, 9];
        // Fisher-Yates shuffle using seeded RNG
        var k = 8;
        while k > 0 {
            let j = (rng_next(rng) as i64 % (k + 1) as i64) as i32;
            let tmp = nums[k];
            nums[k] = nums[j];
            nums[j] = tmp;
            k -= 1;
        }
        let br = box * 3;
        let bc = box * 3;
        var n = 0;
        while n < 9 {
            let r = br + (n / 3);
            let c = bc + (n % 3);
            grid[r * 9 + c] = nums[n];
            n += 1;
        }
        box += 1;
    }

    // Solve the rest using backtracking with randomized number order
    sudoku_solve(grid, rng);
}

// Generate a puzzle by removing cells from a full grid while keeping a unique solution.
// `difficulty` determines how many cells remain filled (EASY=40, MEDIUM=32, HARD=26).
// Fills both `game.values` (the puzzle) and `game.solution` (the answer).
fn generate_sudoku_puzzle(game: SudokuGame&, diff: SudokuDifficulty) {
    // Seed RNG from incrementing counter so each puzzle is different
    let seed = g_rng_seed;
    g_rng_seed += 1;
    var rng = rng_new(seed);

    // Step 1: Generate a complete solved grid
    var full: i32[81] = [0; 81];
    generate_full_grid(full, rng);

    // Copy the full solution into game.solution
    var i = 0;
    while i < 81 {
        game.solution[i] = full[i];
        i += 1;
    }

    // Step 2: Determine target number of filled cells
    let target_filled: i32;
    if diff == SudokuDifficulty.Easy { target_filled = SUDOKU_EASY_FILLED; }
    else if diff == SudokuDifficulty.Medium { target_filled = SUDOKU_MEDIUM_FILLED; }
    else { target_filled = SUDOKU_HARD_FILLED; }

    // Step 3: Start with full grid as the puzzle, then remove cells
    var puzzle: i32[81] = [0; 81];
    i = 0;
    while i < 81 {
        puzzle[i] = full[i];
        i += 1;
    }

    // Create a removal order (shuffle indices 0..80 using seeded RNG)
    var order: i32[81] = [0; 81];
    i = 0;
    while i < 81 {
        order[i] = i as i32;
        i += 1;
    }
    // Fisher-Yates shuffle using seeded RNG
    i = 80;
    while i > 0 {
        let j = (rng_next(rng) as i64 % (i + 1) as i64) as i32;
        let tmp = order[i];
        order[i] = order[j];
        order[j] = tmp;
        i -= 1;
    }

    // Count currently filled cells
    var filled = 81;
    i = 0;
    while i < 81 {
        if puzzle[order[i]] != 0 {
            // Try removing this cell
            let unique = sudoku_removal_keeps_unique(puzzle, order[i]);
            if unique {
                puzzle[order[i]] = 0;
                filled -= 1;
            }
            if filled <= target_filled { break; }
        }
        i += 1;
    }

    // Step 4: Copy puzzle into game.values, set fixed flags
    i = 0;
    while i < 81 {
        game.values[i] = puzzle[i];
        game.fixed[i] = if puzzle[i] != 0 { 1 } else { 0 };
        game.wrong[i] = 0;
        i += 1;
    }

    game.difficulty = diff;
    game.cursor = 0;
    game.solved = false;
    game.mistakes = 0;
    game.highlight_num = -1;
    game.game_over = false;
    game.showing_difficulty = false;
    game.mistake_msg_timer = 0;
}

fn load_sudoku_puzzle(game: SudokuGame&, diff: SudokuDifficulty) {
    generate_sudoku_puzzle(game, diff);
}

// Restart the current puzzle from its fixed clues. Keeps fixed, solution and
// difficulty, clears every user-entered cell and wrong flag, and resets state.
fn sudoku_restart_puzzle(game: SudokuGame&) {
    var i = 0;
    while i < 81 {
        if game.fixed[i] == 0 {
            game.values[i] = 0;
        }
        game.wrong[i] = 0;
        i += 1;
    }
    game.cursor = 0;
    game.solved = false;
    game.mistakes = 0;
    game.highlight_num = -1;
    game.game_over = false;
    game.showing_difficulty = false;
    game.mistake_msg_timer = 0;
}

// Select a board cell by index (0..80) and update the matching-number highlight.
fn sudoku_select_cell(game: SudokuGame&, idx: i32) {
    if idx < 0 || idx >= 81 { return; }
    game.cursor = idx;
    let v = game.values[idx];
    if v >= 1 && v <= 9 {
        game.highlight_num = v;
    } else {
        game.highlight_num = -1;
    }
}
