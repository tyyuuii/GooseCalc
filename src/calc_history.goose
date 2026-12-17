// calc_history.goose — ring buffer + text persistence. Stores full expression strings.

import calc_bridge;
import calc_format;
import binary;
import os;

const HISTORY_CAPACITY: i32 = 32;

struct HistoryEntry {
    text:  u8[128], // full expression like "10 + 10 = 20"
    ok:    bool,
    value: f64,
}

struct History {
    entries: HistoryEntry[32],
    count:   i32,
    head:    i32,
}

fn new_history() -> History {
    return History {
        entries: [HistoryEntry { text: [0; 128], ok: false, value: 0.0 }; 32],
        count:   0, head: 0,
    };
}

fn history_copy_entry(dst: HistoryEntry&, src: const HistoryEntry&) {
    var i = 0;
    while i < 128 {
        dst.text[i] = src.text[i];
        i += 1;
    }
    dst.text[127] = 0;
    dst.ok = src.ok;
    dst.value = src.value;
}

fn history_push(h: History&, text: u8[>..], ok: bool, value: f64) {
    let idx = (h.head + h.count) % 32;
    var i = 0;
    while i < 128 {
        h.entries[idx].text[i] = 0;
        i += 1;
    }
    // Copy text into fixed buffer
    i = 0;
    while i < text.len && text[i] != 0 && i < 127 {
        h.entries[idx].text[i] = text[i];
        i += 1;
    }
    h.entries[idx].text[i] = 0;
    h.entries[idx].ok = ok;
    h.entries[idx].value = value;
    if h.count < 32 { h.count += 1; }
    else { h.head = (h.head + 1) % 32; }
    history_save(h);
}

fn history_clear(h: History&) {
    var i = 0;
    while i < 32 {
        var j = 0;
        while j < 128 {
            h.entries[i].text[j] = 0;
            j += 1;
        }
        h.entries[i].ok = false;
        h.entries[i].value = 0.0;
        i += 1;
    }
    h.count = 0;
    h.head = 0;
    history_save(h);
}

fn history_delete_newest(h: History&, newest_idx: i32) -> bool {
    if newest_idx < 0 || newest_idx >= h.count {
        return false;
    }
    var nh = new_history();
    var k = 0;
    while k < h.count {
        let idx = (h.head + k) % 32;
        let newest_pos = h.count - 1 - k;
        if newest_pos != newest_idx {
            history_copy_entry(nh.entries[nh.count], h.entries[idx]);
            nh.count += 1;
        }
        k += 1;
    }
    var i = 0;
    while i < 32 {
        history_copy_entry(h.entries[i], nh.entries[i]);
        i += 1;
    }
    h.count = nh.count;
    h.head = 0;
    history_save(h);
    return true;
}

fn history_value_newest(h: const History&, newest_idx: i32) -> f64 {
    if newest_idx < 0 || newest_idx >= h.count {
        return 0.0;
    }
    let idx = (h.head + h.count - 1 - newest_idx) % 32;
    return h.entries[idx].value;
}

fn history_ok_newest(h: const History&, newest_idx: i32) -> bool {
    if newest_idx < 0 || newest_idx >= h.count {
        return false;
    }
    let idx = (h.head + h.count - 1 - newest_idx) % 32;
    return h.entries[idx].ok;
}

fn hist_path() -> u8[256] {
    var buf: u8[256] = [0; 256];
    let dir = data_path();
    let suffix = "/history.txt";
    let total = dir.len + suffix.len;
    if total >= 255 { return buf; }
    for i in 0..dir.len { buf[i] = dir[i]; }
    for i in 0..suffix.len { buf[dir.len + i] = suffix[i]; }
    return buf;
}

fn hist_path_len(p: const u8[:]) -> i64 {
    var i: i64 = 0;
    while i < p.len && p[i] != 0 { i += 1; }
    return i;
}

// Exact f64 persistence via its IEEE-754 bits ("0x" + 16 hex digits), so
// recall after reload restores the value bit-for-bit.
fn history_append_value(out: u8[>..]&, value: f64) {
    let bits = binary::bits_of_f64(value);
    out.push('0');
    out.push('x');
    var digits: u8[16] = [0; 16];
    var t = bits;
    var i: i32 = 0;
    while i < 16 {
        let nib = (t % 16) as u8;
        digits[15 - i] = if nib < 10 { nib + '0' } else { nib - 10 + 'a' };
        t /= 16;
        i += 1;
    }
    for j in 0..16 {
        out.push(digits[j]);
    }
}

fn history_hex_val(c: u8) -> i32 {
    if c >= '0' && c <= '9' { return (c - '0') as i32; }
    if c >= 'a' && c <= 'f' { return (c - 'a') as i32 + 10; }
    if c >= 'A' && c <= 'F' { return (c - 'A') as i32 + 10; }
    return -1;
}

fn history_parse_bits(s: const u8[:]) -> u64, bool {
    if s.len != 18 || s[0] != '0' || (s[1] != 'x' && s[1] != 'X') {
        return 0, false;
    }
    var v: u64 = 0;
    var i: i64 = 2;
    while i < 18 {
        let hv = history_hex_val(s[i]);
        if hv < 0 { return 0, false; }
        v = v * 16 + (hv as u64);
        i += 1;
    }
    return v, true;
}

fn history_save(h: const History&) -> bool {
    let dir = data_path();
    if dir.len == 0 { return false; }
    let path = hist_path();
    let plen = hist_path_len(path[..]);
    if plen == 0 { return false; }

    var out: u8[>..] = [];
    var k = 0;
    while k < h.count {
        let idx = (h.head + k) % 32;
        if h.entries[idx].ok {
            out.push('1');
        } else {
            out.push('0');
        }
        out.push('|');
        history_append_value(out, h.entries[idx].value);
        out.push('|');
        var j = 0;
        while j < 127 && h.entries[idx].text[j] != 0 {
            out.push(h.entries[idx].text[j]);
            j += 1;
        }
        out.push('\n');
        k += 1;
    }
    return write_file_atomic(path[0..plen], out);
}

fn history_load() -> History {
    let dir = data_path();
    if dir.len == 0 { return new_history(); }
    let path = hist_path();
    let plen = hist_path_len(path[..]);
    if plen == 0 { return new_history(); }
    if !file_exists(path[0..plen]) { return new_history(); }
    var text: u8[>..] = [];
    if !read_file(path[0..plen], text) { return new_history(); }

    var parsed:       HistoryEntry[32] = [HistoryEntry { text: [0; 128], ok: false, value: 0.0 }; 32];
    var parsed_count: i32              = 0;

    let n = text.len;
    var pos: i64 = 0;
    while pos < n {
        let line_start = pos;
        var line_end = pos;
        while line_end < n && text[line_end] != '\n' {
            line_end += 1;
        }
        if line_end < n {
            pos = line_end + 1;
        } else {
            pos = n;
        }
        var e = line_end;
        if e > line_start && text[e - 1] == '\r' {
            e -= 1;
        }

        // Find the first two '|' separators on this line.
        var p1: i64 = -1;
        var p2: i64 = -1;
        var k = line_start;
        while k < e {
            if text[k] == '|' {
                if p1 < 0 {
                    p1 = k;
                } else if p2 < 0 {
                    p2 = k;
                    break;
                }
            }
            k += 1;
        }
        if p1 < 0 || p2 < 0 { continue; }
        if p1 != line_start + 1 { continue; }
        let okc = text[line_start];
        if okc != '0' && okc != '1' { continue; }
        if p2 <= p1 + 1 { continue; }

        let val_slice = text[p1 + 1..p2];
        var val: f64 = 0.0;
        if val_slice.len == 18 && val_slice[0] == '0' &&
           (val_slice[1] == 'x' || val_slice[1] == 'X') {
            let bits, okb = history_parse_bits(val_slice);
            if !okb { continue; }
            val = binary::f64_of_bits(bits);
        } else {
            let parsed_v, okv = parse_flt(val_slice);
            if !okv { continue; }
            val = parsed_v;
        }
        if val != val || val == (1.0 / 0.0) || val == (-1.0 / 0.0) {
            continue;
        }

        var entry: HistoryEntry = HistoryEntry {
            text:  [0; 128],
            ok:    okc == '1',
            value: val,
        };
        var ti: i32 = 0;
        var kk = p2 + 1;
        while kk < e && ti < 127 {
            entry.text[ti] = text[kk];
            ti += 1;
            kk += 1;
        }
        entry.text[ti] = 0;

        if parsed_count < 32 {
            parsed[parsed_count] = entry;
            parsed_count += 1;
        } else {
            // Keep the newest 32 lines.
            var s = 0;
            while s < 31 {
                parsed[s] = parsed[s + 1];
                s += 1;
            }
            parsed[31] = entry;
        }
    }

    var h = new_history();
    var i = 0;
    while i < parsed_count {
        h.entries[i] = parsed[i];
        i += 1;
    }
    h.count = parsed_count;
    h.head = 0;
    return h;
}
