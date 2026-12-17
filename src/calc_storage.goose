// calc_storage.goose — persistent settings and Sudoku continuation state.

import calc_layout;
import calc_bridge;
import os;

struct Settings {
    sound:   bool,
    haptics: bool,
    theme:   i32, // 0 = dark, 1 = light
}

fn new_settings() -> Settings {
    return Settings { sound: true, haptics: true, theme: 0 };
}

fn settings_path() -> u8[256] {
    var buf: u8[256] = [0; 256];
    let dir = data_path();
    let suffix = "/settings.txt";
    let total = dir.len + suffix.len;
    if total >= 255 { return buf; }
    for i in 0..dir.len { buf[i] = dir[i]; }
    for i in 0..suffix.len { buf[dir.len + i] = suffix[i]; }
    return buf;
}

fn sudoku_path() -> u8[256] {
    var buf: u8[256] = [0; 256];
    let dir = data_path();
    let suffix = "/sudoku.txt";
    let total = dir.len + suffix.len;
    if total >= 255 { return buf; }
    for i in 0..dir.len { buf[i] = dir[i]; }
    for i in 0..suffix.len { buf[dir.len + i] = suffix[i]; }
    return buf;
}

fn storage_path_len(p: const u8[:]) -> i64 {
    var i: i64 = 0;
    while i < p.len && p[i] != 0 { i += 1; }
    return i;
}

fn settings_load() -> Settings {
    let dir = data_path();
    if dir.len == 0 { return new_settings(); }
    let path = settings_path();
    let plen = storage_path_len(path[..]);
    if plen == 0 { return new_settings(); }
    if !file_exists(path[0..plen]) { return new_settings(); }
    var text: u8[>..] = [];
    if !read_file(path[0..plen], text) { return new_settings(); }

    var vals: i32[3] = [0, 0, 0];
    var pos:  i64    = 0;
    let n = text.len;
    var idx = 0;
    while idx < 3 {
        if pos >= n { return new_settings(); }
        let line_start = pos;
        var line_end = pos;
        while line_end < n && text[line_end] != '\n' {
            line_end += 1;
        }
        if line_end < n {
            pos = line_end + 1;
        } else {
            pos = line_end;
        }
        var e = line_end;
        if e > line_start && text[e - 1] == '\r' {
            e -= 1;
        }
        if e != line_start + 1 { return new_settings(); }
        let c = text[line_start];
        if c != '0' && c != '1' { return new_settings(); }
        vals[idx] = if c == '1' { 1 } else { 0 };
        idx += 1;
    }

    var s = new_settings();
    s.sound = vals[0] != 0;
    s.haptics = vals[1] != 0;
    s.theme = vals[2];
    if s.theme < 0 { s.theme = 0; }
    if s.theme > 1 { s.theme = 1; }
    return s;
}

fn settings_save(s: const Settings&) -> bool {
    let dir = data_path();
    if dir.len == 0 { return false; }
    let path = settings_path();
    let plen = storage_path_len(path[..]);
    if plen == 0 { return false; }

    var out: u8[>..] = [];
    if s.sound { out.push('1'); } else { out.push('0'); }
    out.push('\n');
    if s.haptics { out.push('1'); } else { out.push('0'); }
    out.push('\n');
    if s.theme == 1 { out.push('1'); } else { out.push('0'); }
    out.push('\n');
    return write_file_atomic(path[0..plen], out);
}

// === Sudoku persistence ===

fn sudoku_config_valid(g: const SudokuGame&) -> bool {
    var i = 0;
    while i < 81 {
        let v = g.values[i];
        if v < 0 || v > 9 { return false; }
        let f = g.fixed[i];
        if f > 1 { return false; }
        let w = g.wrong[i];
        if w > 1 { return false; }
        let sol = g.solution[i];
        if sol < 1 || sol > 9 { return false; }
        if f != 0 && v < 1 { return false; }
        i += 1;
    }
    if g.cursor < 0 || g.cursor > 80 { return false; }
    if g.highlight_num < -1 || g.highlight_num > 9 { return false; }
    if g.difficulty != SudokuDifficulty.Easy &&
       g.difficulty != SudokuDifficulty.Medium &&
       g.difficulty != SudokuDifficulty.Hard { return false; }
    if g.mistakes < 0 { return false; }
    return true;
}

fn sudoku_append_int(out: u8[>..]&, value: i32) {
    if value < 0 {
        out.push('-');
        if value == -2147483648 {
            for ch in "2147483648" { out.push(ch); }
            return;
        }
        var v = -value;
        var digits: u8[16] = [0; 16];
        var d = 0;
        while v > 0 && d < 16 {
            digits[d] = ((v % 10) as u8) + '0';
            v /= 10;
            d += 1;
        }
        while d > 0 {
            d -= 1;
            out.push(digits[d]);
        }
        return;
    }
    if value == 0 {
        out.push('0');
        return;
    }
    var digits: u8[16] = [0; 16];
    var d = 0;
    var v = value;
    while v > 0 && d < 16 {
        digits[d] = ((v % 10) as u8) + '0';
        v /= 10;
        d += 1;
    }
    while d > 0 {
        d -= 1;
        out.push(digits[d]);
    }
}

fn sudoku_save(g: const SudokuGame&) -> bool {
    if !sudoku_config_valid(g) { return false; }
    let dir = data_path();
    if dir.len == 0 { return false; }
    let path = sudoku_path();
    let plen = storage_path_len(path[..]);
    if plen == 0 { return false; }

    var out: u8[>..] = [];
    for ch in "GCSUDOKU1\n" { out.push(ch); }

    var i = 0;
    while i < 81 {
        sudoku_append_int(out, g.values[i]);
        out.push(' ');
        i += 1;
    }
    i = 0;
    while i < 81 {
        sudoku_append_int(out, g.fixed[i]);
        out.push(' ');
        i += 1;
    }
    i = 0;
    while i < 81 {
        sudoku_append_int(out, g.solution[i]);
        out.push(' ');
        i += 1;
    }
    i = 0;
    while i < 81 {
        sudoku_append_int(out, g.wrong[i]);
        out.push(' ');
        i += 1;
    }
    sudoku_append_int(out, g.cursor);
    out.push(' ');
    sudoku_append_int(out, if g.solved { 1 } else { 0 });
    out.push(' ');
    sudoku_append_int(out, g.highlight_num);
    out.push(' ');
    var diff: i32 = 0;
    if g.difficulty == SudokuDifficulty.Medium { diff = 1; }
    else if g.difficulty == SudokuDifficulty.Hard { diff = 2; }
    sudoku_append_int(out, diff);
    out.push(' ');
    sudoku_append_int(out, g.mistakes);
    out.push(' ');
    sudoku_append_int(out, if g.game_over { 1 } else { 0 });
    out.push(' ');
    sudoku_append_int(out, if g.showing_difficulty { 1 } else { 0 });
    out.push('\n');
    return write_file_atomic(path[0..plen], out);
}

fn sudoku_is_space(c: u8) -> bool {
    return c == ' ' || c == '\t' || c == '\n' || c == '\r';
}

fn sudoku_next_int(s: const u8[:], start: i64) -> i64, i64, bool {
    var i = start;
    while i < s.len && sudoku_is_space(s[i]) {
        i += 1;
    }
    if i >= s.len { return 0, i, false; }
    var neg = false;
    if s[i] == '-' {
        neg = true;
        i += 1;
    }
    let digit_start = i;
    var v: i64 = 0;
    while i < s.len {
        let c = s[i];
        if c < '0' || c > '9' { break; }
        let d = (c - '0') as i64;
        if v > 1000000000 { return 0, i, false; }
        v = v * 10 + d;
        i += 1;
    }
    if i == digit_start { return 0, i, false; }
    if neg { v = -v; }
    return v, i, true;
}

fn sudoku_load_into(g: SudokuGame&) -> bool {
    let dir = data_path();
    if dir.len == 0 { return false; }
    let path = sudoku_path();
    let plen = storage_path_len(path[..]);
    if plen == 0 { return false; }
    if !file_exists(path[0..plen]) { return false; }
    var text: u8[>..] = [];
    if !read_file(path[0..plen], text) { return false; }
    if text.len < 9 { return false; }
    let hdr = "GCSUDOKU1";
    var hi = 0;
    while hi < 9 {
        if text[hi] != hdr[hi] { return false; }
        hi += 1;
    }

    var tmp = new_sudoku();
    var pos: i64 = 9;

    var i = 0;
    while i < 81 {
        let v, np, ok = sudoku_next_int(text, pos);
        if !ok { return false; }
        pos = np;
        if v < 0 || v > 9 { return false; }
        tmp.values[i] = v as i32;
        i += 1;
    }
    i = 0;
    while i < 81 {
        let v, np, ok = sudoku_next_int(text, pos);
        if !ok { return false; }
        pos = np;
        if v < 0 || v > 1 { return false; }
        tmp.fixed[i] = v as u8;
        i += 1;
    }
    i = 0;
    while i < 81 {
        let v, np, ok = sudoku_next_int(text, pos);
        if !ok { return false; }
        pos = np;
        if v < 1 || v > 9 { return false; }
        tmp.solution[i] = v as i32;
        i += 1;
    }
    i = 0;
    while i < 81 {
        let v, np, ok = sudoku_next_int(text, pos);
        if !ok { return false; }
        pos = np;
        if v < 0 || v > 1 { return false; }
        tmp.wrong[i] = v as u8;
        i += 1;
    }

    let cursor, p1, ok1 = sudoku_next_int(text, pos);
    if !ok1 { return false; }
    pos = p1;
    if cursor < 0 || cursor > 80 { return false; }
    tmp.cursor = cursor as i32;

    let solved_i, p2, ok2 = sudoku_next_int(text, pos);
    if !ok2 { return false; }
    pos = p2;
    if solved_i != 0 && solved_i != 1 { return false; }
    tmp.solved = solved_i == 1;

    let hl, p3, ok3 = sudoku_next_int(text, pos);
    if !ok3 { return false; }
    pos = p3;
    if hl < -1 || hl > 9 { return false; }
    tmp.highlight_num = hl as i32;

    let diff_i, p4, ok4 = sudoku_next_int(text, pos);
    if !ok4 { return false; }
    pos = p4;
    if diff_i < 0 || diff_i > 2 { return false; }
    if diff_i == 1 { tmp.difficulty = SudokuDifficulty.Medium; }
    else if diff_i == 2 { tmp.difficulty = SudokuDifficulty.Hard; }
    else { tmp.difficulty = SudokuDifficulty.Easy; }

    let mist, p5, ok5 = sudoku_next_int(text, pos);
    if !ok5 { return false; }
    pos = p5;
    if mist < 0 || mist > 1000000000 { return false; }
    tmp.mistakes = mist as i32;

    let go_i, p6, ok6 = sudoku_next_int(text, pos);
    if !ok6 { return false; }
    pos = p6;
    if go_i != 0 && go_i != 1 { return false; }
    tmp.game_over = go_i == 1;

    let sd_i, p7, ok7 = sudoku_next_int(text, pos);
    if !ok7 { return false; }
    pos = p7;
    if sd_i != 0 && sd_i != 1 { return false; }
    tmp.showing_difficulty = sd_i == 1;

    // Only trailing whitespace may remain.
    var tail = pos;
    while tail < text.len {
        if !sudoku_is_space(text[tail]) { return false; }
        tail += 1;
    }

    if !sudoku_config_valid(tmp) { return false; }

    g.values = tmp.values;
    g.fixed = tmp.fixed;
    g.solution = tmp.solution;
    g.wrong = tmp.wrong;
    g.cursor = tmp.cursor;
    g.solved = tmp.solved;
    g.highlight_num = tmp.highlight_num;
    g.difficulty = tmp.difficulty;
    g.mistakes = tmp.mistakes;
    g.showing_difficulty = tmp.showing_difficulty;
    g.game_over = tmp.game_over;
    g.mistake_msg_timer = 0;
    return true;
}
