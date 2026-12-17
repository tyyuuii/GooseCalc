// calc_bridge.goose — FFI only. Safe i32/u32 wrappers.
// NO other file touches CNFG or extern fn.

import ffi;
import os;

// === Raw CNFG — private to this file. Never exported. ===
extern fn CNFGTackRectangle(x1: f32, y1: f32, x2: f32, y2: f32);
extern fn CNFGTackSegment(x1: i16, y1: i16, x2: i16, y2: i16);
extern fn CNFGColor(rgba: u32);
extern fn CNFGDrawText(text: const u8[:], scale: f32);

// === Existing C accessors (visibility("default") on C side) ===
extern fn get_CNFGPenX() -> i32;
extern fn set_CNFGPenX(x: i32);
extern fn get_CNFGPenY() -> i32;
extern fn set_CNFGPenY(y: i32);
extern fn get_android_width() -> i32;
extern fn get_android_height() -> i32;
extern fn get_data_path() -> u64;
extern fn get_crash_text() -> u64;
extern fn get_crash_len() -> i32;
extern fn clear_crash();

// === New C shims — integer args only, float cast happens in C ===
extern fn goose_draw_rect(x1: i32, y1: i32, x2: i32, y2: i32);
// i32-only text protocol. No slices or pointers cross to C.
extern fn goose_text_clear();
extern fn goose_text_append(c: i32);
extern fn goose_text_draw(x: i32, y: i32, scale: i32);
extern fn goose_text_width(scale: i32) -> i32;

// === UI feedback / input shims ===
extern fn goose_ui_click();
extern fn goose_haptic();

// === Clipboard shims (staged bytes, i32 only) ===
extern fn goose_clipboard_clear();
extern fn goose_clipboard_append(c: i32);
extern fn goose_clipboard_commit() -> i32;
extern fn goose_clipboard_text() -> u64;

// === Local wall clock ===
extern fn goose_local_hhmm() -> i32;

// === Accessibility staging (sets g_text_buf in C) ===
extern fn goose_a11y_set();
extern fn goose_a11y_announce();

// === Public safe wrappers ===

fn draw_rect(x1: i32, y1: i32, x2: i32, y2: i32) {
    goose_draw_rect(x1, y1, x2, y2);
}

fn draw_segment(x1: i32, y1: i32, x2: i32, y2: i32) {
    CNFGTackSegment(x1 as i16, y1 as i16, x2 as i16, y2 as i16);
}

fn set_color(rgba: u32) {
    CNFGColor(rgba);
}

// Appends each byte to C's staging buffer, then triggers the draw.
// Only i32 crosses the FFI — no aggregate types, no pointers.
fn draw_text(x: i32, y: i32, s: u8[>..], scale: i32) {
    goose_text_clear();
    for i in 0..s.len {
        let c = s[i];
        if c == 0 { break; }
        goose_text_append(c as i32);
    }
    goose_text_draw(x, y, scale);
}

// Exact pixel width of the staged text (bitmap font, proportional advance).
fn text_width(s: u8[>..], scale: i32) -> i32 {
    goose_text_clear();
    for i in 0..s.len {
        let c = s[i];
        if c == 0 { break; }
        goose_text_append(c as i32);
    }
    return goose_text_width(scale);
}

fn screen_w() -> i32 { return get_android_width(); }
fn screen_h() -> i32 { return get_android_height(); }

fn data_path() -> u8[>..] {
    let p = get_data_path();
    if p == 0 { return []; }
    return ffi::cstr(p);
}

fn crash_text() -> u8[>..] {
    let p = get_crash_text();
    if p == 0 { return []; }
    return ffi::cstr(p);
}
fn crash_len() -> i32 { return get_crash_len(); }
fn crash_clear() { clear_crash(); }

// === UI feedback ===
// Called by Goose only when a real button is hit (C no longer clicks on
// ignored taps).
fn ui_click() { goose_ui_click(); }
fn haptic() { goose_haptic(); }

// === Clipboard ===
// Copies the staged bytes into C, commits to the Android clipboard.
// Returns true only if setPrimaryClip succeeded.
fn clipboard_copy(s: u8[>..]) -> bool {
    goose_clipboard_clear();
    for i in 0..s.len {
        let c = s[i];
        if c == 0 { break; }
        goose_clipboard_append(c as i32);
    }
    return goose_clipboard_commit() != 0;
}

// Pulls the primary clip text into C's buffer and returns it. The C buffer
// stays valid until the next clipboard call.
fn clipboard_paste() -> u8[>..] {
    let p = goose_clipboard_text();
    if p == 0 { return []; }
    return ffi::cstr(p);
}

// Local wall clock as hour*100 + minute (e.g. 1435). 0 if unavailable.
fn local_hhmm() -> i32 { return goose_local_hhmm(); }

// === Accessibility ===
// Stages text with the same i32-only protocol as draw_text, then asks C to
// push it to the Android View.
fn a11y_set(s: u8[>..]) {
    goose_text_clear();
    for i in 0..s.len {
        let c = s[i];
        if c == 0 { break; }
        goose_text_append(c as i32);
    }
    goose_a11y_set();
}

fn a11y_announce(s: u8[>..]) {
    goose_text_clear();
    for i in 0..s.len {
        let c = s[i];
        if c == 0 { break; }
        goose_text_append(c as i32);
    }
    goose_a11y_announce();
}
