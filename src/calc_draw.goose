// calc_draw.goose — all drawing. Imports layout/state/history/format/dispatch. No hit-testing.

import calc_bridge;
import calc_layout;
import calc_state;
import calc_history;
import calc_format;
import calc_dispatch;
import calc_storage;

const CALC_BG_TOP:    u32 = 0x0A101DFF;
const CALC_BG_BOTTOM: u32 = 0x1A2740FF;
const CALC_BG_BANDS:  i32 = 14;
const CALC_ACCENT:    u32 = 0x38BDF8FF;

const LIGHT_BG_TOP:    u32 = 0xEAF2FFFF;
const LIGHT_BG_BOTTOM: u32 = 0xD7E4F7FF;
const LIGHT_ACCENT:    u32 = 0x2563EBFF;

fn text_centered_in(r: const Rect&, s: u8[>..], scale: i32) {
    // Exact pixel width from the baked bitmap font (proportional advances)
    let tw = text_width(copy(s), scale) as f32;
    let ch = CHAR_CELL * (scale as f32);
    let cx = (r.x1 + r.x2) * 0.5 - tw * 0.5;
    let cy = (r.y1 + r.y2) * 0.5 - ch * 0.5;
    draw_text(cx as i32, cy as i32, copy(s), scale);
}

// Draw a thick horizontal line by drawing multiple parallel segments
fn draw_thick_segment_h(x1: i32, x2: i32, y: i32, thickness: i32) {
    var t: i32 = 0;
    while t < thickness {
        draw_segment(x1, y + t, x2, y + t);
        t += 1;
    }
}

// Draw a thick vertical line by drawing multiple parallel segments
fn draw_thick_segment_v(y1: i32, y2: i32, x: i32, thickness: i32) {
    var t: i32 = 0;
    while t < thickness {
        draw_segment(x + t, y1, x + t, y2);
        t += 1;
    }
}

fn calc_clamp_i(v: i32, lo: i32, hi: i32) -> i32 {
    if v < lo { return lo; }
    if v > hi { return hi; }
    return v;
}

fn calc_lerp_channel(a: u32, b: u32, num: i32, den: i32) -> u32 {
    let av = a as i32;
    let bv = b as i32;
    return (av + ((bv - av) * num) / den) as u32;
}

fn calc_mix_color(a: u32, b: u32, num: i32, den: i32) -> u32 {
    let r = calc_lerp_channel((a >> 24) & 0xFF, (b >> 24) & 0xFF, num, den);
    let g = calc_lerp_channel((a >> 16) & 0xFF, (b >> 16) & 0xFF, num, den);
    let bl = calc_lerp_channel((a >> 8) & 0xFF, (b >> 8) & 0xFF, num, den);
    let al = calc_lerp_channel(a & 0xFF, b & 0xFF, num, den);
    return (r << 24) | (g << 16) | (bl << 8) | al;
}

// Filled rounded rectangle approximated with 5 horizontal corner bands per
// corner + a solid middle. Modest rect count keeps CNFG batching cheap.
fn calc_rounded_rect(x1: i32, y1: i32, x2: i32, y2: i32, r: i32, col: u32) {
    set_color(col);
    let w = x2 - x1;
    let h = y2 - y1;
    if w <= 0 || h <= 0 { return; }
    let min_dim = if w < h { w } else { h };
    let max_rad = min_dim / 2;
    var rad = r;
    if rad > max_rad { rad = max_rad; }
    if rad < 2 {
        draw_rect(x1, y1, x2, y2);
        return;
    }
    let band_h = rad / 5;
    if band_h < 1 {
        draw_rect(x1, y1, x2, y2);
        return;
    }
    let used_r = band_h * 5;
    let i0 = (used_r * 56) / 100;
    let i1 = (used_r * 29) / 100;
    let i2 = (used_r * 13) / 100;
    let i3 = (used_r * 5) / 100;

    // Top corner bands
    draw_rect(x1 + i0, y1, x2 - i0, y1 + band_h);
    draw_rect(x1 + i1, y1 + band_h, x2 - i1, y1 + band_h * 2);
    draw_rect(x1 + i2, y1 + band_h * 2, x2 - i2, y1 + band_h * 3);
    draw_rect(x1 + i3, y1 + band_h * 3, x2 - i3, y1 + band_h * 4);
    draw_rect(x1, y1 + band_h * 4, x2, y1 + used_r);
    // Middle body
    draw_rect(x1, y1 + used_r, x2, y2 - used_r);
    // Bottom corner bands
    draw_rect(x1, y2 - used_r, x2, y2 - band_h * 4);
    draw_rect(x1 + i3, y2 - band_h * 4, x2 - i3, y2 - band_h * 3);
    draw_rect(x1 + i2, y2 - band_h * 3, x2 - i2, y2 - band_h * 2);
    draw_rect(x1 + i1, y2 - band_h * 2, x2 - i1, y2 - band_h);
    draw_rect(x1 + i0, y2 - band_h, x2 - i0, y2);
}

fn calc_rounded_card(x1: i32, y1: i32, x2: i32, y2: i32, r: i32, fill: u32, border: u32, t: i32) {
    calc_rounded_rect(x1, y1, x2, y2, r, border);
    var inner_r = r - t;
    if inner_r < 2 { inner_r = 2; }
    calc_rounded_rect(x1 + t, y1 + t, x2 - t, y2 - t, inner_r, fill);
}

fn calc_button_scale(bw: i32, bh: i32, lbl: u8[>..]) -> i32 {
    let unit = text_width(copy(lbl), 1);
    if unit <= 0 { return 2; }
    let max_w = (bw * 72) / 100;
    let max_h = (bh * 44) / 100;
    let w_cap = max_w / unit;
    let h_cap = max_h / 8;
    var scale = SCALE_BUTTON_MAX;
    if w_cap < scale { scale = w_cap; }
    if h_cap < scale { scale = h_cap; }
    if scale < 2 { scale = 2; }
    return scale;
}

fn calc_button_colors(i: i32, pressed: bool, theme: i32, fill: u32&, border: u32&, text_col: u32&) {
    var cat: i32 = 0; // 0 digit, 1 op, 2 eq, 3 ac, 4 util, 5 slate, 6 memory, 7 teal, 8 settings, 9 sci
    if i == 3 || i == 7 || i == 11 || i == 15 || i == 29 {
        cat = 1;
    } else if i == 14 {
        cat = 2;
    } else if i == 16 {
        cat = 3;
    } else if i == 18 || i == 19 {
        cat = 4;
    } else if i == 20 || i == 21 {
        cat = 5;
    } else if i >= 22 && i <= 25 {
        cat = 6;
    } else if i == 17 || i == 26 || i == 27 {
        cat = 7;
    } else if i == 28 {
        cat = 8;
    } else if i >= 30 && i <= 40 {
        cat = 9;
    }

    if theme == 1 {
        // Light theme: crisp white digits + saturated colored keys with white/dark text.
        if cat == 1 {
            if pressed { fill = 0x1E40AFFF; border = 0x93C5FDFF; text_col = 0xFFFFFFFF; }
            else { fill = 0x2563EBFF; border = 0x1D4ED8FF; text_col = 0xFFFFFFFF; }
        } else if cat == 2 {
            if pressed { fill = 0xD97706FF; border = 0xFDE68AFF; text_col = 0x1B1205FF; }
            else { fill = 0xF59E0BFF; border = 0xD97706FF; text_col = 0x1B1205FF; }
        } else if cat == 3 {
            if pressed { fill = 0xB91C1CFF; border = 0xFCA5A5FF; text_col = 0xFFFFFFFF; }
            else { fill = 0xDC2626FF; border = 0xB91C1CFF; text_col = 0xFFFFFFFF; }
        } else if cat == 4 {
            if pressed { fill = 0xC2410CFF; border = 0xFED7AAFF; text_col = 0xFFFFFFFF; }
            else { fill = 0xEA580CFF; border = 0xC2410CFF; text_col = 0xFFFFFFFF; }
        } else if cat == 5 {
            if pressed { fill = 0x475569FF; border = 0x94A3B8FF; text_col = 0xFFFFFFFF; }
            else { fill = 0x64748BFF; border = 0x475569FF; text_col = 0xFFFFFFFF; }
        } else if cat == 6 {
            if pressed { fill = 0x5B21B6FF; border = 0xC4B5FDFF; text_col = 0xFFFFFFFF; }
            else { fill = 0x7C3AEDFF; border = 0x6D28D9FF; text_col = 0xFFFFFFFF; }
        } else if cat == 7 {
            if pressed { fill = 0x0F766EFF; border = 0x99F6E4FF; text_col = 0xFFFFFFFF; }
            else { fill = 0x0D9488FF; border = 0x0F766EFF; text_col = 0xFFFFFFFF; }
        } else if cat == 8 {
            if pressed { fill = 0x4B5563FF; border = 0xD1D5DBFF; text_col = 0xFFFFFFFF; }
            else { fill = 0x6B7280FF; border = 0x4B5563FF; text_col = 0xFFFFFFFF; }
        } else if cat == 9 {
            if pressed { fill = 0x3730A3FF; border = 0xC7D2FEFF; text_col = 0xFFFFFFFF; }
            else { fill = 0x4F46E5FF; border = 0x4338CAFF; text_col = 0xFFFFFFFF; }
        } else {
            if pressed { fill = 0xDCE7F5FF; border = 0x60A5FAFF; text_col = 0x0B1220FF; }
            else { fill = 0xFFFFFFFF; border = 0xCBD5E1FF; text_col = 0x0F172AFF; }
        }
    } else {
        // Dark theme: existing navy look with expanded categories.
        if cat == 1 {
            if pressed { fill = 0x2E7DC0FF; border = 0xBAE6FDFF; text_col = 0xFFFFFFFF; }
            else { fill = 0x1B4E80FF; border = 0x3B8FD4FF; text_col = 0xE0F2FEFF; }
        } else if cat == 2 {
            if pressed { fill = 0xFFC86BFF; border = 0xFFF4D6FF; text_col = 0x1A1104FF; }
            else { fill = 0xE29A2EFF; border = 0xFFCB7AFF; text_col = 0x1B1205FF; }
        } else if cat == 3 {
            if pressed { fill = 0xBB4C59FF; border = 0xFFB4BEFF; text_col = 0xFFFFFFFF; }
            else { fill = 0x8F3B47FF; border = 0xD96B78FF; text_col = 0xFFE4E8FF; }
        } else if cat == 4 {
            if pressed { fill = 0xA84A35FF; border = 0xFFC2A8FF; text_col = 0xFFFFFFFF; }
            else { fill = 0x7A352AFF; border = 0xE08A6AFF; text_col = 0xFFE6D6FF; }
        } else if cat == 5 {
            if pressed { fill = 0x475569FF; border = 0x94A3B8FF; text_col = 0xFFFFFFFF; }
            else { fill = 0x334155FF; border = 0x64748BFF; text_col = 0xE2E8F0FF; }
        } else if cat == 6 {
            if pressed { fill = 0x6A3BA3FF; border = 0xD0B0FFFF; text_col = 0xFFFFFFFF; }
            else { fill = 0x4C2A78FF; border = 0x9B6AD6FF; text_col = 0xF3E8FFFF; }
        } else if cat == 7 {
            if pressed { fill = 0x1C98A3FF; border = 0x9BF2F8FF; text_col = 0xFFFFFFFF; }
            else { fill = 0x126A72FF; border = 0x2DC4D0FF; text_col = 0xE6FDFFFF; }
        } else if cat == 8 {
            if pressed { fill = 0x505D70FF; border = 0xC2CEDAFF; text_col = 0xFFFFFFFF; }
            else { fill = 0x3A4453FF; border = 0x8A97AAFF; text_col = 0xE7ECF3FF; }
        } else if cat == 9 {
            if pressed { fill = 0x4640A0FF; border = 0xB7B1FFFF; text_col = 0xFFFFFFFF; }
            else { fill = 0x2E2A6EFF; border = 0x7C74E0FF; text_col = 0xE8E5FFFF; }
        } else {
            if pressed { fill = 0x3B4D68FF; border = 0x93C5FDFF; text_col = 0xFFFFFFFF; }
            else { fill = 0x1E293BFF; border = 0x3A4B62FF; text_col = 0xF1F5F9FF; }
        }
    }
}

fn draw_button(lay: const Layout&, i: i32, pressed: bool, theme: i32) {
    let r = &lay.buttons[i];
    let lbl = label_for(i);
    if lbl.len == 0 { return; }

    let x1 = r.x1 as i32;
    let y1 = r.y1 as i32;
    let x2 = r.x2 as i32;
    let y2 = r.y2 as i32;
    let bw = x2 - x1;
    let bh = y2 - y1;
    if bw <= 2 || bh <= 2 { return; }
    let min_btn = if bw < bh { bw } else { bh };
    let rad = calc_clamp_i((min_btn * 17) / 100, 10, 34);
    let t = calc_clamp_i(rad / 8, 2, 4);

    var fill:     u32 = 0x1E293BFF;
    var border:   u32 = 0x3A4B62FF;
    var text_col: u32 = 0xF1F5F9FF;
    calc_button_colors(i, pressed, theme, fill, border, text_col);

    // Subtle drop shadow (reduced while pressed so the key feels pushed in).
    let sh_off = if pressed { calc_clamp_i(bh / 80, 1, 4) } else { calc_clamp_i(bh / 28, 4, 12) };
    let shadow: u32 = if theme == 1 { 0x0F172A33 } else { 0x00000055 };
    calc_rounded_rect(x1, y1 + sh_off, x2, y2 + sh_off, rad, shadow);
    calc_rounded_card(x1, y1, x2, y2, rad, fill, border, t);

    var scale = calc_button_scale(bw, bh, copy(lbl));
    while scale > 1 && text_width(copy(lbl), scale) > (bw * 84) / 100 {
        scale -= 1;
    }
    let tw = text_width(copy(lbl), scale);
    let tx = (x1 + x2) / 2 - tw / 2;
    let ty = (y1 + y2) / 2 - (8 * scale) / 2;
    set_color(text_col);
    draw_text(tx, ty, copy(lbl), scale);
}

fn calc_draw_background(w: i32, h: i32) {
    for k in 0..CALC_BG_BANDS {
        let y1 = (h * (k as i32)) / CALC_BG_BANDS;
        let y2 = (h * ((k + 1) as i32)) / CALC_BG_BANDS;
        set_color(calc_mix_color(CALC_BG_TOP, CALC_BG_BOTTOM, k as i32, CALC_BG_BANDS - 1));
        draw_rect(0, y1, w, y2);
    }
}

fn calc_draw_background_theme(w: i32, h: i32, theme: i32) {
    if theme != 1 {
        calc_draw_background(w, h);
        return;
    }
    for k in 0..CALC_BG_BANDS {
        let y1 = (h * (k as i32)) / CALC_BG_BANDS;
        let y2 = (h * ((k + 1) as i32)) / CALC_BG_BANDS;
        set_color(calc_mix_color(LIGHT_BG_TOP, LIGHT_BG_BOTTOM, k as i32, CALC_BG_BANDS - 1));
        draw_rect(0, y1, w, y2);
    }
}

fn calc_append_two_digits(out: u8[>..]&, v: i32) {
    var n = v;
    if n < 0 { n = 0; }
    if n > 99 { n = 99; }
    out.push(((n / 10) as u8) + '0');
    out.push(((n % 10) as u8) + '0');
}

fn calc_draw_display(lay: const Layout&, state: const CalcState&, theme: i32) {
    let card = lay.display;
    let cx1 = card.x1 as i32;
    let cy1 = card.y1 as i32;
    let cx2 = card.x2 as i32;
    let cy2 = card.y2 as i32;
    let cw = cx2 - cx1;
    let ch = cy2 - cy1;
    if cw <= 4 || ch <= 4 { return; }
    let min_c = if cw < ch { cw } else { ch };
    let rad = calc_clamp_i((min_c * 12) / 100, 10, 28);
    let sh_off = calc_clamp_i(ch / 18, 3, 12);

    let shadow:      u32 = if theme == 1 { 0x0F172A33 } else { 0x00000055 };
    let card_fill:   u32 = if theme == 1 { 0xFFFFFFFF } else { 0x0B1320FF };
    let card_border: u32 = if theme == 1 { 0xC3D2E6FF } else { 0x2D4058FF };
    calc_rounded_rect(cx1, cy1 + sh_off, cx2, cy2 + sh_off, rad, shadow);
    calc_rounded_card(cx1, cy1, cx2, cy2, rad, card_fill, card_border, 2);

    var pad_x = calc_clamp_i((ch * 10) / 100, 8, 40);
    if pad_x > cw / 8 {
        pad_x = cw / 10;
        if pad_x < 4 { pad_x = 4; }
    }
    var pad_y = calc_clamp_i((ch * 12) / 100, 6, 40);
    if pad_y > ch / 4 { pad_y = ch / 8; }
    let lx = cx1 + pad_x;
    let ly = cy1 + pad_y;
    let inner_left = cx1 + pad_x;
    let inner_right = cx2 - pad_x;

    // Small accent + app label, auto-shrunk to fit narrow cards.
    var label_scale = calc_clamp_i(ch / 90, 2, 3);
    let hdr_avail = inner_right - lx - 12;
    while label_scale > 1 && text_width("GOOSECALC", label_scale) > hdr_avail {
        label_scale -= 1;
    }
    var label_h: i32 = 0;
    var hdr_right = lx;
    if text_width("GOOSECALC", label_scale) <= hdr_avail {
        label_h = label_scale * 8;
        set_color(if theme == 1 { LIGHT_ACCENT } else { CALC_ACCENT });
        draw_rect(lx, ly + 2, lx + 4, ly + label_h - 2);
        let label_col: u32 = if theme == 1 { 0x475569FF } else { 0x8FA3B8FF };
        set_color(label_col);
        draw_text(lx + 12, ly, "GOOSECALC", label_scale);
        hdr_right = lx + 12 + text_width("GOOSECALC", label_scale);
    }

    // Memory indicator "M" if memory is set and there is room.
    if state.has_memory && label_h > 0 {
        let mw = text_width("M", label_scale);
        let mx = hdr_right + 10;
        if mx + mw <= inner_right {
            set_color(if theme == 1 { 0x7C3AEDFF } else { 0xC4B5FDFF });
            draw_text(mx, ly, "M", label_scale);
            hdr_right = mx + mw;
        }
    }

    // Local wall clock HH:MM right-aligned if there is room.
    let hhmm = local_hhmm();
    if hhmm > 0 && label_h > 0 {
        var tbuf: u8[>..] = [];
        calc_append_two_digits(tbuf, hhmm / 100);
        tbuf.push(':');
        calc_append_two_digits(tbuf, hhmm % 100);
        let tw = text_width(copy(tbuf), label_scale);
        let tx = inner_right - tw;
        if tx >= hdr_right + 10 && tx >= lx {
            set_color(if theme == 1 { 0x64748BFF } else { 0xA9B8CCFF });
            draw_text(tx, ly, copy(tbuf), label_scale);
        }
    }

    let gap_lbl = if label_h > 0 { calc_clamp_i(ch / 40, 4, 14) } else { 0 };
    let res_top = ly + label_h + gap_lbl;
    let res_bottom = cy2 - pad_y;
    var avail_h = res_bottom - res_top;
    if avail_h < 8 { avail_h = 8; }
    var max_w = inner_right - inner_left;
    if max_w < 16 { max_w = 16; }

    let disp = get_display(state);
    var disp_slice: u8[>..] = disp[..];
    // Auto-shrink: start at SCALE_DISPLAY, drop one cell per step until the
    // whole result fits inside the inset card padding. Floor at scale 2.
    var scale = SCALE_DISPLAY;
    let h_cap = avail_h / 8;
    if h_cap < scale { scale = h_cap; }
    if scale < 2 { scale = 2; }
    while scale > 2 && text_width(copy(disp_slice), scale) > max_w {
        scale -= 1;
    }
    let tw = text_width(copy(disp_slice), scale);
    let glyph_h = scale * 8;
    var dx = inner_right - tw;
    if dx < inner_left { dx = inner_left; }
    let dy = res_top + (avail_h - glyph_h) / 2;
    if has_error(state) {
        set_color(if theme == 1 { 0xDC2626FF } else { 0xFF7B7BFF });
    } else {
        set_color(if theme == 1 { 0x0F172AFF } else { 0xF8FAFCFF });
    }
    draw_text(dx, dy, copy(disp_slice), scale);
}

fn draw_calculator(lay: const Layout&, state: const CalcState&, highlight: i32, theme: i32) {
    calc_draw_background_theme(lay.width, lay.height, theme);
    calc_draw_display(lay, state, theme);
    for i in 0..BTN_ACTIVE {
        draw_button(lay, i, i == highlight, theme);
    }
}

fn draw_flat_button(r: const Rect&, lbl: u8[>..], fill: u32, border: u32, text_col: u32) {
    let x1 = r.x1 as i32;
    let y1 = r.y1 as i32;
    let x2 = r.x2 as i32;
    let y2 = r.y2 as i32;
    let bw = x2 - x1;
    let bh = y2 - y1;
    if bw <= 2 || bh <= 2 || lbl.len == 0 { return; }
    let min_btn = if bw < bh { bw } else { bh };
    let rad = calc_clamp_i((min_btn * 20) / 100, 6, 16);
    let t = calc_clamp_i(rad / 8, 1, 3);
    calc_rounded_card(x1, y1, x2, y2, rad, fill, border, t);
    var scale = calc_button_scale(bw, bh, copy(lbl));
    while scale > 1 && text_width(copy(lbl), scale) > (bw * 82) / 100 {
        scale -= 1;
    }
    set_color(text_col);
    text_centered_in(r, copy(lbl), scale);
}

fn draw_overlay_close(lay: const Layout&, theme: i32) {
    let cr = hist_close_rect(lay);
    let fill:   u32 = if theme == 1 { 0xDC2626FF } else { 0xB82E3BFF };
    let border: u32 = if theme == 1 { 0xB91C1CFF } else { 0xFF8A94FF };
    draw_flat_button(cr, "X", fill, border, 0xFFFFFFFF);
}

fn hist_append_int(out: u8[>..]&, v: i32) {
    if v == 0 {
        out.push('0');
        return;
    }
    var n = v;
    if n < 0 {
        out.push('-');
        n = -n;
    }
    var digits: u8[12] = [0; 12];
    var count = 0;
    while n > 0 && count < 12 {
        digits[count] = ((n % 10) as u8) + '0';
        count += 1;
        n /= 10;
    }
    while count > 0 {
        count -= 1;
        out.push(digits[count]);
    }
}

fn draw_history(lay: const Layout&, hist: const History&, ui: const UIState&, theme: i32) {
    let w = lay.width;
    let h = lay.height;
    let is_light = theme == 1;
    set_color(if is_light { 0x0F172A99 } else { 0x030710CC });
    draw_rect(0, 0, w, h);

    let p = &lay.hist_panel;
    let px1 = p.x1 as i32;
    let py1 = p.y1 as i32;
    let px2 = p.x2 as i32;
    let py2 = p.y2 as i32;
    let pw = px2 - px1;
    let ph = py2 - py1;
    if pw <= 8 || ph <= 8 { return; }
    let min_p = if pw < ph { pw } else { ph };
    let rad = calc_clamp_i((min_p * 5) / 100, 18, 32);
    let sh_off = calc_clamp_i(ph / 80, 5, 12);
    let panel_fill:   u32 = if is_light { 0xF8FAFCFF } else { 0x111A28FF };
    let panel_border: u32 = if is_light { 0xC3D2E6FF } else { 0x334860FF };
    let title_col:    u32 = if is_light { 0x0F172AFF } else { 0xF8FAFCFF };
    let sep_col:      u32 = if is_light { 0xD7E0ECFF } else { 0x2B3D54FF };
    let accent:       u32 = if is_light { LIGHT_ACCENT } else { CALC_ACCENT };
    let muted:        u32 = if is_light { 0x64748BFF } else { 0x8FA3B8FF };
    let shadow:       u32 = if is_light { 0x0F172A33 } else { 0x00000066 };
    calc_rounded_rect(px1, py1 + sh_off, px2, py2 + sh_off, rad, shadow);
    calc_rounded_card(px1, py1, px2, py2, rad, panel_fill, panel_border, 3);

    let pad_px = PAD as i32;
    let clr_r = hist_clear_rect(lay);
    let close_r = hist_close_rect(lay);
    let title_x = px1 + pad_px + 12;
    let title_limit_f = if clr_r.x1 < close_r.x1 { clr_r.x1 } else { close_r.x1 };
    let title_avail = (title_limit_f as i32) - 8 - title_x;
    var title_scale = SCALE_HIST;
    while title_scale > 1 && text_width("History", title_scale) > title_avail {
        title_scale -= 1;
    }
    let title_h = title_scale * 8;
    let title_y = py1 + pad_px;
    if text_width("History", title_scale) <= title_avail {
        set_color(accent);
        draw_rect(px1 + pad_px, title_y + 2, px1 + pad_px + 4, title_y + title_h - 2);
        set_color(title_col);
        draw_text(title_x, title_y, "History", title_scale);
    }
    set_color(sep_col);
    draw_rect(px1 + pad_px, (p.y1 + 56.0) as i32, px2 - pad_px, (p.y1 + 58.0) as i32);

    // CLR button (must match in_hist_clear rect) and close X.
    let clr_fill:   u32 = if is_light { 0xDC2626FF } else { 0x8F3B47FF };
    let clr_border: u32 = if is_light { 0xB91C1CFF } else { 0xD96B78FF };
    let clr_text:   u32 = if is_light { 0xFFFFFFFF } else { 0xFFE4E8FF };
    draw_flat_button(clr_r, "CLR", clr_fill, clr_border, clr_text);
    draw_overlay_close(lay, theme);

    // Footer controls (must match in_hist_up / in_hist_down rects).
    let vis = calc_hist_visible_rows(lay);
    var max_scroll = hist.count - vis;
    if max_scroll < 0 { max_scroll = 0; }
    var scroll = ui.history_scroll;
    if scroll < 0 { scroll = 0; }
    if scroll > max_scroll { scroll = max_scroll; }
    let up_r = hist_up_rect(lay);
    let down_r = hist_down_rect(lay);
    let up_enabled = scroll > 0;
    let down_enabled = scroll < max_scroll;
    let btn_fill:   u32 = if is_light { 0x2563EBFF } else { 0x1B4E80FF };
    let btn_border: u32 = if is_light { 0x1D4ED8FF } else { 0x3B8FD4FF };
    let btn_text:   u32 = if is_light { 0xFFFFFFFF } else { 0xE0F2FEFF };
    let dis_fill:   u32 = if is_light { 0xE2E8F0FF } else { 0x1A2433FF };
    let dis_border: u32 = if is_light { 0xCBD5E1FF } else { 0x2B3A4DFF };
    let dis_text:   u32 = if is_light { 0x94A3B8FF } else { 0x5B6C80FF };
    if up_enabled { draw_flat_button(up_r, "NEWER", btn_fill, btn_border, btn_text); }
    else { draw_flat_button(up_r, "NEWER", dis_fill, dis_border, dis_text); }
    if down_enabled { draw_flat_button(down_r, "OLDER", btn_fill, btn_border, btn_text); }
    else { draw_flat_button(down_r, "OLDER", dis_fill, dis_border, dis_text); }

    // Position indicator e.g. "1-4 / 10".
    let ind_left = (up_r.x2 as i32) + 8;
    let ind_right = (down_r.x1 as i32) - 8;
    let ind_avail = ind_right - ind_left;
    if ind_avail > 20 {
        var ind: u8[>..] = [];
        if hist.count <= 0 {
            for ch in "0 / 0" { ind.push(ch); }
        } else {
            var shown: i32 = vis;
            if shown > hist.count - scroll { shown = hist.count - scroll; }
            if shown < 0 { shown = 0; }
            hist_append_int(ind, scroll + 1);
            ind.push('-');
            hist_append_int(ind, scroll + shown);
            ind.push(' ');
            ind.push('/');
            ind.push(' ');
            hist_append_int(ind, hist.count);
        }
        var ind_scale = SCALE_HIST;
        while ind_scale > 1 && text_width(copy(ind), ind_scale) > ind_avail {
            ind_scale -= 1;
        }
        if text_width(copy(ind), ind_scale) <= ind_avail {
            let itw = text_width(copy(ind), ind_scale);
            let ix = (ind_left + ind_right) / 2 - itw / 2;
            let iy = ((up_r.y1 + up_r.y2) * 0.5) as i32 - (ind_scale * 8) / 2;
            set_color(muted);
            draw_text(ix, iy, copy(ind), ind_scale);
        }
    }

    let area_y1 = (p.y1 + HIST_HEADER_H) as i32;
    let area_y2 = (p.y2 - HIST_FOOTER_H) as i32;
    if hist.count == 0 {
        var msg: u8[>..] = [];
        for ch in "No history yet" { msg.push(ch); }
        let mtw = text_width(copy(msg), SCALE_HIST);
        let glyph_h = SCALE_HIST * 8;
        let mid_y = (area_y1 + area_y2) / 2;
        let pill_w = mtw + 72;
        let pill_h = glyph_h + 32;
        let pill_x1 = (px1 + px2) / 2 - pill_w / 2;
        let pill_y1 = mid_y - pill_h / 2;
        let pill_fill:   u32 = if is_light { 0xE8EEF7FF } else { 0x172233FF };
        let pill_border: u32 = if is_light { 0xC3D2E6FF } else { 0x26384DFF };
        calc_rounded_card(pill_x1, pill_y1, pill_x1 + pill_w, pill_y1 + pill_h, 18, pill_fill, pill_border, 2);
        set_color(muted);
        draw_text((px1 + px2) / 2 - mtw / 2, mid_y - glyph_h / 2, copy(msg), SCALE_HIST);
        return;
    }

    if vis <= 0 { return; }
    var shown: i32 = 0;
    while shown < vis && scroll + shown < hist.count {
        let n = scroll + shown;
        var idx = (hist.head + hist.count - 1 - n) % 32;
        if idx < 0 { idx += 32; }
        let e = &hist.entries[idx];
        let rr = hist_row_rect(lay, shown);
        let ry1 = rr.y1 as i32;
        let ry2 = rr.y2 as i32;
        let row_x1 = rr.x1 as i32;
        let row_x2 = rr.x2 as i32;
        let dr = hist_row_delete_rect(lay, shown);
        let dot_x = row_x1 + 8;
        let text_x = row_x1 + 22;
        let avail_row_w = (dr.x1 as i32) - 8 - text_x;

        if !e.ok {
            set_color(if is_light { 0xFEE2E2CC } else { 0x7A1F2D66 });
            draw_rect(row_x1, ry1 + 1, row_x2, ry2 - 1);
            set_color(if is_light { 0xDC2626FF } else { 0xFF6B6BFF });
            draw_rect(dot_x, ry1 + 14, dot_x + 6, ry1 + 20);
            set_color(if is_light { 0xB91C1CFF } else { 0xFF9AA2FF });
            draw_text(text_x, ry1 + 5, "Error", SCALE_HIST);
        } else {
            if shown % 2 == 0 {
                set_color(if is_light { 0x0F172A0A } else { 0xFFFFFF0A });
                draw_rect(row_x1, ry1 + 1, row_x2, ry2 - 1);
            }
            set_color(if is_light { 0x2563EBFF } else { 0x5EA7C7FF });
            draw_rect(dot_x, ry1 + 14, dot_x + 6, ry1 + 20);
            var text_slice: u8[>..] = e.text[..];
            var row_scale = SCALE_HIST;
            while row_scale > 1 && text_width(copy(text_slice), row_scale) > avail_row_w {
                row_scale -= 1;
            }
            if text_width(copy(text_slice), row_scale) > avail_row_w {
                var tb:   u8[130] = [0; 130];
                var kept: i32     = 0;
                var si:   i32     = 0;
                while si < 128 && text_slice[si] != 0 && kept < 129 {
                    tb[kept] = text_slice[si];
                    kept += 1;
                    tb[kept] = 0;
                    var probe: u8[>..] = tb[..];
                    if text_width(copy(probe), row_scale) > avail_row_w {
                        kept -= 1;
                        tb[kept] = 0;
                        break;
                    }
                    si += 1;
                }
                tb[kept] = 0;
                var cut_slice: u8[>..] = tb[..];
                text_slice = copy(cut_slice);
            }
            let row_h = row_scale * 8;
            set_color(if is_light { 0x0F172AFF } else { 0xE6EDF7FF });
            draw_text(text_x, ry1 + ((HIST_ROW_H as i32) - row_h) / 2, copy(text_slice), row_scale);
        }
        let del_fill:   u32 = if is_light { 0xFEE2E2FF } else { 0x4A1B27CC };
        let del_border: u32 = if is_light { 0xEF4444FF } else { 0xD96B78FF };
        let del_text:   u32 = if is_light { 0xB91C1CFF } else { 0xFFB4BEFF };
        draw_flat_button(dr, "x", del_fill, del_border, del_text);
        shown += 1;
    }
}

fn draw_settings(lay: const Layout&, settings: const Settings&) {
    let theme = settings.theme;
    let is_light = theme == 1;
    let w = lay.width;
    let h = lay.height;
    set_color(if is_light { 0x0F172A99 } else { 0x030710CC });
    draw_rect(0, 0, w, h);

    let p = &lay.hist_panel;
    let px1 = p.x1 as i32;
    let py1 = p.y1 as i32;
    let px2 = p.x2 as i32;
    let py2 = p.y2 as i32;
    let pw = px2 - px1;
    let ph = py2 - py1;
    if pw <= 8 || ph <= 8 { return; }
    let min_p = if pw < ph { pw } else { ph };
    let rad = calc_clamp_i((min_p * 5) / 100, 18, 32);
    let sh_off = calc_clamp_i(ph / 80, 5, 12);
    let panel_fill:   u32 = if is_light { 0xF8FAFCFF } else { 0x111A28FF };
    let panel_border: u32 = if is_light { 0xC3D2E6FF } else { 0x334860FF };
    let title_col:    u32 = if is_light { 0x0F172AFF } else { 0xF8FAFCFF };
    let sep_col:      u32 = if is_light { 0xD7E0ECFF } else { 0x2B3D54FF };
    let accent:       u32 = if is_light { LIGHT_ACCENT } else { CALC_ACCENT };
    let shadow:       u32 = if is_light { 0x0F172A33 } else { 0x00000066 };
    calc_rounded_rect(px1, py1 + sh_off, px2, py2 + sh_off, rad, shadow);
    calc_rounded_card(px1, py1, px2, py2, rad, panel_fill, panel_border, 3);

    let pad_px = PAD as i32;
    let close_r = hist_close_rect(lay);
    let title_x = px1 + pad_px + 12;
    let title_avail = (close_r.x1 as i32) - 8 - title_x;
    var title_scale = SCALE_HIST;
    while title_scale > 1 && text_width("Settings", title_scale) > title_avail {
        title_scale -= 1;
    }
    let title_h = title_scale * 8;
    let title_y = py1 + pad_px;
    if text_width("Settings", title_scale) <= title_avail {
        set_color(accent);
        draw_rect(px1 + pad_px, title_y + 2, px1 + pad_px + 4, title_y + title_h - 2);
        set_color(title_col);
        draw_text(title_x, title_y, "Settings", title_scale);
    }
    set_color(sep_col);
    draw_rect(px1 + pad_px, (p.y1 + 56.0) as i32, px2 - pad_px, (p.y1 + 58.0) as i32);

    var k: i32 = 0;
    while k < 3 {
        let r = settings_btn_rect(lay, k);
        var fill:     u32 = 0x1B2A3DFF;
        var border:   u32 = 0x3B5677FF;
        var text_col: u32 = 0xE6EDF7FF;
        if is_light {
            fill = 0xFFFFFFFF;
            border = 0xCBD5E1FF;
            text_col = 0x0F172AFF;
        }
        if k == 0 {
            if settings.sound {
                fill = if is_light { 0x059669FF } else { 0x0F5C46FF };
                border = if is_light { 0x047857FF } else { 0x34D399FF };
                text_col = 0xFFFFFFFF;
            } else {
                fill = if is_light { 0xE2E8F0FF } else { 0x2A3442FF };
                border = if is_light { 0xCBD5E1FF } else { 0x4B5A6EFF };
                text_col = if is_light { 0x475569FF } else { 0x9FB0C4FF };
            }
            if settings.sound { draw_flat_button(r, "Sound: ON", fill, border, text_col); }
            else { draw_flat_button(r, "Sound: OFF", fill, border, text_col); }
        } else if k == 1 {
            if settings.haptics {
                fill = if is_light { 0x7C3AEDFF } else { 0x4C2A78FF };
                border = if is_light { 0x6D28D9FF } else { 0x9B6AD6FF };
                text_col = 0xFFFFFFFF;
            } else {
                fill = if is_light { 0xE2E8F0FF } else { 0x2A3442FF };
                border = if is_light { 0xCBD5E1FF } else { 0x4B5A6EFF };
                text_col = if is_light { 0x475569FF } else { 0x9FB0C4FF };
            }
            if settings.haptics { draw_flat_button(r, "Haptics: ON", fill, border, text_col); }
            else { draw_flat_button(r, "Haptics: OFF", fill, border, text_col); }
        } else {
            if theme == 1 {
                fill = 0xF59E0BFF;
                border = 0xD97706FF;
                text_col = 0x1B1205FF;
                draw_flat_button(r, "Theme: LIGHT", fill, border, text_col);
            } else {
                fill = 0x2563EBFF;
                border = 0x3B8FD4FF;
                text_col = 0xFFFFFFFF;
                draw_flat_button(r, "Theme: DARK", fill, border, text_col);
            }
        }
        k += 1;
    }
    // Drawn last so the close control owns its pixels even on tiny screens.
    draw_overlay_close(lay, theme);
}

fn draw_crash(lay: const Layout&) {
    let w = lay.width;
    let h = lay.height;
    set_color(0x000000FF);
    draw_rect(0, 0, w, h);
    set_color(0xFF0000FF);
    draw_rect(0, 0, w, CRASH_BANNER_H as i32);
    set_color(0xFFFFFFFF);
    draw_text((w as f32 * 0.5 - 100.0) as i32, 20, "CRASH DETECTED", SCALE_HIST);

    let ct = crash_text();
    if ct.len > 0 {
        var buf: u8[512] = [0; 512];
        let n = if ct.len < 511 { ct.len } else { 511 };
        for i in 0..n { buf[i] = ct[i]; }
        buf[n] = 0;
        var ct_slice: u8[>..] = buf[..];
        draw_text(20, 100, copy(ct_slice), SCALE_CRASH);
    }

    let bw = 200.0;
    let bh = 60.0;
    let bx = (w as f32 - bw) * 0.5;
    let by = (h as f32) - bh - 40.0;
    set_color(0xFF0000FF);
    draw_rect(bx as i32, by as i32, (bx + bw) as i32, (by + bh) as i32);
    set_color(0xFFFFFFFF);
    draw_text((bx + bw * 0.5 - 40.0) as i32, (by + bh * 0.5 - 15.0) as i32, "Dismiss", SCALE_HIST);
}

// === Sudoku game drawing ===
// All geometry comes from compute_sudoku_layout() in calc_layout. Drawing only.

fn sudoku_difficulty_label(diff: SudokuDifficulty) -> u8[>..] {
    match diff {
        Easy => "EASY",
        Medium => "MEDIUM",
        Hard => "HARD",
    }
}

fn sudoku_difficulty_button_label(idx: i32) -> u8[>..] {
    match idx {
        0 => "1 - EASY",
        1 => "2 - MEDIUM",
        2 => "3 - HARD",
        _ => "",
    }
}

fn sudoku_fit_text_scale(s: u8[>..], max_w: i32, max_h: i32, max_scale: i32, min_scale: i32) -> i32 {
    var scale = max_scale;
    let h_cap = max_h / 8;
    if h_cap < scale { scale = h_cap; }
    if scale < min_scale { scale = min_scale; }
    while scale > min_scale && text_width(copy(s), scale) > max_w {
        scale -= 1;
    }
    return scale;
}

fn sudoku_cell_rect(board: const Rect&, row: i32, col: i32) -> Rect {
    let cw = (board.x2 - board.x1) / 9.0;
    let ch = (board.y2 - board.y1) / 9.0;
    let x1 = board.x1 + col * cw;
    let y1 = board.y1 + row * ch;
    let x2 = if col == 8 { board.x2 } else { x1 + cw };
    let y2 = if row == 8 { board.y2 } else { y1 + ch };
    return Rect { x1: x1, y1: y1, x2: x2, y2: y2 };
}

fn sudoku_active_number(sudoku: const SudokuGame&) -> i32 {
    if sudoku.highlight_num >= 1 && sudoku.highlight_num <= 9 {
        return sudoku.highlight_num;
    }
    if sudoku.cursor >= 0 && sudoku.cursor < 81 {
        let v = sudoku.values[sudoku.cursor];
        if v >= 1 && v <= 9 { return v; }
    }
    return 0;
}

fn sudoku_rect_outline(x1: i32, y1: i32, x2: i32, y2: i32, t: i32, col: u32) {
    if x2 <= x1 || y2 <= y1 { return; }
    let min_dim = if (x2 - x1) < (y2 - y1) { x2 - x1 } else { y2 - y1 };
    var thickness = t;
    let max_t = min_dim / 2;
    if thickness > max_t { thickness = max_t; }
    if thickness < 1 { return; }
    set_color(col);
    draw_rect(x1, y1, x2, y1 + thickness);
    draw_rect(x1, y2 - thickness, x2, y2);
    draw_rect(x1, y1 + thickness, x1 + thickness, y2 - thickness);
    draw_rect(x2 - thickness, y1 + thickness, x2, y2 - thickness);
}

fn sudoku_draw_header(sl: const SudokuLayout&, sudoku: const SudokuGame&) {
    let hr = sl.header;
    let hx1 = hr.x1 as i32;
    let hy1 = hr.y1 as i32;
    let hx2 = hr.x2 as i32;
    let hy2 = hr.y2 as i32;
    let hw = hx2 - hx1;
    let hh = hy2 - hy1;
    if hw <= 8 || hh <= 8 { return; }

    let min_hdr = if hw < hh { hw } else { hh };
    let rad = calc_clamp_i((min_hdr * 18) / 100, 10, 26);
    calc_rounded_card(hx1, hy1, hx2, hy2, rad, 0x0E192AFF, 0x2B405AFF, 2);

    var pad_x = calc_clamp_i((hh * 10) / 100, 10, 28);
    if pad_x > hw / 8 { pad_x = hw / 8; }
    let ix1 = hx1 + pad_x;
    let ix2 = hx2 - pad_x;
    let iw = ix2 - ix1;
    if iw <= 8 { return; }
    let mid_y = (hy1 + hy2) / 2;

    // Mistake pips, right-aligned inside the header card.
    let pip_d = calc_clamp_i((hh * 18) / 100, 10, 22);
    let pip_gap = calc_clamp_i(pip_d / 3, 3, 8);
    let pips_w = pip_d * 3 + pip_gap * 2;
    let pips_x1 = ix2 - pips_w;
    let gap_r = calc_clamp_i(hh / 6, 8, 18);
    var left_w = pips_x1 - gap_r - ix1;
    if left_w < 16 { left_w = 16; }

    // Title "SUDOKU" with a vertical accent bar.
    let bar_w = calc_clamp_i((hh * 8) / 100, 4, 7);
    let bar_gap = calc_clamp_i(bar_w * 2, 6, 14);
    var title_max_w = (left_w * 52) / 100 - bar_w - bar_gap;
    if title_max_w < 8 { title_max_w = 8; }
    let title_scale = sudoku_fit_text_scale("SUDOKU", title_max_w, (hh * 56) / 100, 5, 2);
    let title_tw = text_width("SUDOKU", title_scale);
    let title_h = title_scale * 8;
    var bar_h = title_h + calc_clamp_i(hh / 16, 4, 10);
    if bar_h > hh - 4 { bar_h = hh - 4; }
    if bar_h < 4 { bar_h = 4; }
    let bar_y1 = mid_y - bar_h / 2;
    let bar_y2 = bar_y1 + bar_h;
    let bar_x1 = ix1;
    let bar_x2 = ix1 + bar_w;
    calc_rounded_rect(bar_x1, bar_y1, bar_x2, bar_y2, bar_w / 2, CALC_ACCENT);
    let title_x = bar_x2 + bar_gap;
    let title_y = mid_y - title_h / 2;
    set_color(0xF8FAFCFF);
    draw_text(title_x, title_y, "SUDOKU", title_scale);
    let title_right = title_x + title_tw;

    // Difficulty badge pill, color-coded by difficulty.
    let diff_lbl = sudoku_difficulty_label(sudoku.difficulty);
    var diff_fill:   u32 = 0x0F3328FF;
    var diff_border: u32 = 0x34D399FF;
    var diff_text:   u32 = 0xA7F3D0FF;
    if sudoku.difficulty == SudokuDifficulty.Easy {
        diff_fill = 0x0F3328FF;
        diff_border = 0x34D399FF;
        diff_text = 0xA7F3D0FF;
    } else if sudoku.difficulty == SudokuDifficulty.Medium {
        diff_fill = 0x362A10FF;
        diff_border = 0xFBBF24FF;
        diff_text = 0xFDE68AFF;
    } else {
        diff_fill = 0x38171DFF;
        diff_border = 0xF87171FF;
        diff_text = 0xFCA5A5FF;
    }

    let diff_gap = calc_clamp_i(hh / 5, 10, 24);
    let pill_x1 = title_right + diff_gap;
    let pill_avail_w = (pips_x1 - gap_r) - pill_x1;
    var left_content_right = title_right;
    if pill_avail_w > 24 {
        let pill_pad_x = calc_clamp_i(hh / 12, 6, 14);
        let pill_pad_y = calc_clamp_i((hh * 6) / 100, 3, 7);
        var diff_max_w = pill_avail_w - pill_pad_x * 2;
        if diff_max_w < 8 { diff_max_w = 8; }
        let pill_scale = sudoku_fit_text_scale(copy(diff_lbl), diff_max_w, (hh * 34) / 100, 4, 1);
        let pill_tw = text_width(copy(diff_lbl), pill_scale);
        let pill_w = pill_tw + pill_pad_x * 2;
        let pill_h = pill_scale * 8 + pill_pad_y * 2;
        if pill_w <= pill_avail_w && pill_h <= hh - 4 {
            let pill_y1 = mid_y - pill_h / 2;
            let pill_y2 = pill_y1 + pill_h;
            let pill_t = calc_clamp_i(pill_h / 18, 1, 2);
            calc_rounded_card(pill_x1, pill_y1, pill_x1 + pill_w, pill_y2, pill_h / 2, diff_fill, diff_border, pill_t);
            let pill_cx = pill_x1 + pill_w / 2;
            let pill_tx = pill_cx - pill_tw / 2;
            let pill_ty = mid_y - (pill_scale * 8) / 2;
            set_color(diff_text);
            draw_text(pill_tx, pill_ty, copy(diff_lbl), pill_scale);
            left_content_right = pill_x1 + pill_w;
        }
    }

    // Tiny "MISTAKES" label before the pips when there is room.
    let mist_avail_w = (pips_x1 - gap_r) - left_content_right;
    var mist_scale = calc_clamp_i(hh / 40, 2, 3);
    let mist_lw = text_width("MISTAKES", mist_scale);
    if mist_lw <= mist_avail_w && mist_scale * 8 <= (hh * 40) / 100 {
        let mist_x = pips_x1 - gap_r - mist_lw;
        let mist_y = mid_y - (mist_scale * 8) / 2;
        set_color(0x8FA3B8FF);
        draw_text(mist_x, mist_y, "MISTAKES", mist_scale);
    }

    // Three pips: filled red for used mistakes, outlined/dim for remaining.
    var pi: i32 = 0;
    while pi < 3 {
        let px1 = pips_x1 + pi * (pip_d + pip_gap);
        let py1 = mid_y - pip_d / 2;
        let px2 = px1 + pip_d;
        let py2 = py1 + pip_d;
        let prad = pip_d / 2;
        let pt = calc_clamp_i(pip_d / 10, 1, 2);
        if pi < sudoku.mistakes {
            calc_rounded_card(px1, py1, px2, py2, prad, 0xB82E3BFF, 0xFF7B86FF, pt);
        } else {
            calc_rounded_card(px1, py1, px2, py2, prad, 0x111C2DFF, 0x3E526BFF, pt);
        }
        pi += 1;
    }
}

fn sudoku_draw_board(sl: const SudokuLayout&, sudoku: const SudokuGame&) {
    let board = sl.board;
    let bx1 = board.x1 as i32;
    let by1 = board.y1 as i32;
    let bx2 = board.x2 as i32;
    let by2 = board.y2 as i32;
    let bw = bx2 - bx1;
    let bh = by2 - by1;
    if bw <= 18 || bh <= 18 { return; }
    let min_b = if bw < bh { bw } else { bh };

    // Rounded shadowed card hugging the exact 9x9 board area.
    let card_pad = calc_clamp_i(min_b / 140, 4, 10);
    let card_rad = calc_clamp_i(min_b / 46, 8, 18);
    let card_sh = calc_clamp_i(card_pad / 2, 2, 4);
    calc_rounded_rect(bx1 - card_pad, by1 - card_pad + card_sh, bx2 + card_pad, by2 + card_pad + card_sh, card_rad, 0x00000055);
    calc_rounded_card(bx1 - card_pad, by1 - card_pad, bx2 + card_pad, by2 + card_pad, card_rad, 0x0B1525FF, 0x2B405AFF, 2);
    set_color(0x08111FFF);
    draw_rect(bx1, by1, bx2, by2);

    // Number whose occurrences are highlighted (explicit or from selected cell).
    let hi_num = sudoku_active_number(sudoku);

    let has_cursor = sudoku.cursor >= 0 && sudoku.cursor < 81;
    var cur_row: i32 = -1;
    var cur_col: i32 = -1;
    var cur_br:  i32 = -1;
    var cur_bc:  i32 = -1;
    if has_cursor {
        cur_row = sudoku.cursor / 9;
        cur_col = sudoku.cursor % 9;
        cur_br = cur_row / 3;
        cur_bc = cur_col / 3;
    }

    // 1) Cell backgrounds using an opaque, deliberate highlight hierarchy so
    // selection, peers, matching numbers, and mistakes remain clearly distinct.
    var i: i32 = 0;
    while i < 81 {
        let r = i / 9;
        let c = i % 9;
        let cr = sudoku_cell_rect(board, r, c);
        let x1 = cr.x1 as i32;
        let y1 = cr.y1 as i32;
        let x2 = cr.x2 as i32;
        let y2 = cr.y2 as i32;
        let v = sudoku.values[i];
        let is_sel = has_cursor && i == sudoku.cursor;
        let is_wrong = sudoku.wrong[i] != 0;
        let is_match = hi_num > 0 && v == hi_num;

        // Base board: alternating 3x3 boxes and very subtle cell checker.
        let box_odd = (((r / 3) + (c / 3)) % 2) == 1;
        let cell_odd = ((r + c) % 2) == 1;
        var fill: u32 = 0x0B1627FF;
        if box_odd {
            fill = if cell_odd { 0x0F1E32FF } else { 0x0D1B2DFF };
        } else {
            fill = if cell_odd { 0x0C182AFF } else { 0x0B1627FF };
        }

        // Peer tint hierarchy: 3x3 box is subtle, same row/column is stronger.
        if has_cursor && !is_sel {
            let same_box = ((r / 3) == cur_br) && ((c / 3) == cur_bc);
            let same_line = (r == cur_row) || (c == cur_col);
            if same_box { fill = 0x12283FFF; }
            if same_line { fill = 0x1A3654FF; }
        }
        // Matching occurrences: warm amber fill, distinct from blue peers,
        // with a crisp amber inset outline drawn in the digit pass. The
        // selected cell keeps the same amber match fill when it holds the
        // active number; the blue selection frame is layered on top.
        if is_match { fill = 0x3A3220FF; }
        // Wrong entries keep a strong red-tinted fill.
        if is_wrong { fill = 0x4A1B27FF; }
        // Empty selected cell: saturated blue fill. Selected wrong cells stay
        // red; selected matching cells keep the amber match fill.
        if is_sel && !is_match && !is_wrong {
            fill = 0x1B4F7AFF;
        }
        set_color(fill);
        draw_rect(x1, y1, x2, y2);
        i += 1;
    }

    // 2) Grid lines: crisp minor lines, thicker major 3x3 lines, outer border.
    let cw = (board.x2 - board.x1) / 9.0;
    let ch = (board.y2 - board.y1) / 9.0;
    let cell_px = min_b / 9;
    let minor_t = calc_clamp_i(cell_px / 46, 1, 2);
    let major_t = calc_clamp_i(cell_px / 22, 2, 5);
    let outer_t = calc_clamp_i(cell_px / 18, 3, 6);
    var gi: i32 = 1;
    while gi < 9 {
        let gx = (board.x1 + gi * cw) as i32;
        let gy = (board.y1 + gi * ch) as i32;
        if gi % 3 == 0 {
            set_color(0x7FAAD4FF);
            draw_thick_segment_v(by1, by2, gx - major_t / 2, major_t);
            draw_thick_segment_h(bx1, bx2, gy - major_t / 2, major_t);
        } else {
            set_color(0x2E4661FF);
            draw_thick_segment_v(by1, by2, gx - minor_t / 2, minor_t);
            draw_thick_segment_h(bx1, bx2, gy - minor_t / 2, minor_t);
        }
        gi += 1;
    }
    set_color(0x8FB9E2FF);
    draw_thick_segment_h(bx1, bx2, by1, outer_t);
    draw_thick_segment_h(bx1, bx2, by2 - outer_t, outer_t);
    draw_thick_segment_v(by1, by2, bx1, outer_t);
    draw_thick_segment_v(by1, by2, bx2 - outer_t, outer_t);

    // 3) Match/wrong outlines and centered digits.
    let sel_st = calc_clamp_i(cell_px / 18, 4, 7);
    let sel_halo = calc_clamp_i(cell_px / 14, 5, 9);
    var base_scale = (cell_px * 58) / 800;
    if base_scale < 2 { base_scale = 2; }
    if base_scale > 10 { base_scale = 10; }
    i = 0;
    while i < 81 {
        let v = sudoku.values[i];
        if v >= 1 && v <= 9 {
            let r = i / 9;
            let c = i % 9;
            let cr = sudoku_cell_rect(board, r, c);
            let x1 = cr.x1 as i32;
            let y1 = cr.y1 as i32;
            let x2 = cr.x2 as i32;
            let y2 = cr.y2 as i32;
            let cell_w = x2 - x1;
            let cell_h = y2 - y1;
            let cell_min = if cell_w < cell_h { cell_w } else { cell_h };
            let is_sel = has_cursor && i == sudoku.cursor;
            let is_wrong = sudoku.wrong[i] != 0;
            let is_match = hi_num > 0 && v == hi_num;

            // Crisp inset outlines make matching numbers and wrong entries pop.
            if is_wrong {
                let ot = calc_clamp_i(cell_min / 42, 2, 3);
                sudoku_rect_outline(x1 + 2, y1 + 2, x2 - 2, y2 - 2, ot, 0xE5484DFF);
            } else if is_match {
                let ot = calc_clamp_i(cell_min / 46, 2, 3);
                // Keep the amber outline visible inside the blue selection frame.
                let inset = if is_sel { sel_st + 2 } else { 2 };
                sudoku_rect_outline(x1 + inset, y1 + inset, x2 - inset, y2 - inset, ot, 0xFBBF24FF);
            }

            var buf: u8[>..] = [];
            buf.push((v as u8) + '0');
            var ds = base_scale;
            let max_tw = (cell_min * 66) / 100;
            while ds > 1 && text_width(copy(buf), ds) > max_tw {
                ds -= 1;
            }
            let tw = text_width(copy(buf), ds);
            let gh = ds * 8;
            let cx = (cr.x1 + cr.x2) * 0.5;
            let cy = (cr.y1 + cr.y2) * 0.5;
            let tx = (cx - tw * 0.5) as i32;
            let ty = (cy - gh * 0.5) as i32;
            var col: u32 = 0x5EEAD4FF;
            if is_wrong {
                col = 0xFF9AA2FF;
            } else if sudoku.fixed[i] != 0 {
                col = 0xFFFFFFFF;
            } else if is_sel {
                col = 0xE6FFF9FF;
            } else {
                col = 0x5EEAD4FF;
            }
            set_color(col);
            draw_text(tx, ty, copy(buf), ds);
        }
        i += 1;
    }

    // 4) Selection: soft inner halo + bold accent border on top of everything.
    if has_cursor {
        let cr = sudoku_cell_rect(board, cur_row, cur_col);
        let sx1 = cr.x1 as i32;
        let sy1 = cr.y1 as i32;
        let sx2 = cr.x2 as i32;
        let sy2 = cr.y2 as i32;
        sudoku_rect_outline(sx1, sy1, sx2, sy2, sel_st + sel_halo, 0x7DD3FC55);
        sudoku_rect_outline(sx1, sy1, sx2, sy2, sel_st, 0x7DD3FCFF);
    }
}

fn sudoku_draw_keypad(sl: const SudokuLayout&, highlight: i32, active_num: i32) {
    var slot: i32 = 0;
    while slot < 12 {
        let lid = sudoku_slot_id(slot);
        let lbl = label_for_sudoku(lid);
        if lbl.len > 0 {
            let r = sl.buttons[slot];
            let x1 = r.x1 as i32;
            let y1 = r.y1 as i32;
            let x2 = r.x2 as i32;
            let y2 = r.y2 as i32;
            let bw = x2 - x1;
            let bh = y2 - y1;
            if bw > 2 && bh > 2 {
                let min_btn = if bw < bh { bw } else { bh };
                let rad = calc_clamp_i((min_btn * 17) / 100, 10, 34);
                let t = calc_clamp_i(rad / 8, 2, 4);
                let pressed = highlight == lid;
                var fill:     u32 = 0x1E293BFF;
                var border:   u32 = 0x3A4B62FF;
                var text_col: u32 = 0xF1F5F9FF;
                if lid == 12 {
                    // CLR: muted red.
                    if pressed {
                        fill = 0xBB4C59FF;
                        border = 0xFFB4BEFF;
                        text_col = 0xFFFFFFFF;
                    } else {
                        fill = 0x8F3B47FF;
                        border = 0xD96B78FF;
                        text_col = 0xFFE4E8FF;
                    }
                } else if lid == 16 {
                    // RST: amber accent like the calculator equals key.
                    if pressed {
                        fill = 0xFFC86BFF;
                        border = 0xFFF4D6FF;
                        text_col = 0x1A1104FF;
                    } else {
                        fill = 0xE29A2EFF;
                        border = 0xFFCB7AFF;
                        text_col = 0x1B1205FF;
                    }
                } else if lid == 17 {
                    // EXIT: muted slate/teal.
                    if pressed {
                        fill = 0x267380FF;
                        border = 0x9BF2F8FF;
                        text_col = 0xFFFFFFFF;
                    } else {
                        fill = 0x16424CFF;
                        border = 0x2F8796FF;
                        text_col = 0xD7F3F7FF;
                    }
                } else {
                    // Digit keys: dark slate; the active number key glows so
                    // the selected/matching digit is obvious at a glance.
                    let digit = lid + 1;
                    if pressed {
                        fill = 0x3B4D68FF;
                        border = 0x93C5FDFF;
                        text_col = 0xFFFFFFFF;
                    } else if active_num > 0 && digit == active_num {
                        fill = 0x1F4D78FF;
                        border = 0x7DD3FCFF;
                        text_col = 0xFFFFFFFF;
                    }
                }
                let sh_off = if pressed { calc_clamp_i(bh / 80, 1, 4) } else { calc_clamp_i(bh / 32, 3, 10) };
                calc_rounded_rect(x1, y1 + sh_off, x2, y2 + sh_off, rad, 0x00000055);
                calc_rounded_card(x1, y1, x2, y2, rad, fill, border, t);
                var scale = calc_button_scale(bw, bh, copy(lbl));
                while scale > 1 && text_width(copy(lbl), scale) > (bw * 82) / 100 {
                    scale -= 1;
                }
                set_color(text_col);
                text_centered_in(r, copy(lbl), scale);
            }
        }
        slot += 1;
    }
}

fn sudoku_draw_solved_banner(sl: const SudokuLayout&) {
    let board = sl.board;
    let bx1 = board.x1 as i32;
    let by1 = board.y1 as i32;
    let bx2 = board.x2 as i32;
    let by2 = board.y2 as i32;
    let bw = bx2 - bx1;
    let bh = by2 - by1;
    if bw <= 40 || bh <= 40 { return; }
    let min_b = if bw < bh { bw } else { bh };
    var cw = (bw * 64) / 100;
    if cw < 80 { cw = bw - 8; }
    var ch = (min_b * 24) / 100;
    if ch < 44 { ch = min_b / 3; }
    let cx1 = (bx1 + bx2) / 2 - cw / 2;
    let cy1 = (by1 + by2) / 2 - ch / 2;
    let cx2 = cx1 + cw;
    let cy2 = cy1 + ch;
    let rad = calc_clamp_i((ch * 20) / 100, 12, 24);
    let shadow = calc_clamp_i(ch / 16, 4, 10);
    calc_rounded_rect(cx1, cy1 + shadow, cx2, cy2 + shadow, rad, 0x00000066);
    calc_rounded_card(cx1, cy1, cx2, cy2, rad, 0x0B201EFF, 0x34D399FF, 3);

    var pad_x = calc_clamp_i((cw * 7) / 100, 10, 28);
    if pad_x > cw / 5 { pad_x = cw / 5; }
    let inner_w = cw - pad_x * 2;
    var avail_w = inner_w;
    if avail_w < 8 { avail_w = 8; }
    let gap = calc_clamp_i((ch * 7) / 100, 4, 10);
    let title_scale = sudoku_fit_text_scale("SOLVED!", avail_w, (ch * 46) / 100, 6, 1);
    let sub_scale = sudoku_fit_text_scale("Puzzle complete", avail_w, (ch * 22) / 100, 3, 1);
    let title_h = title_scale * 8;
    let sub_h = sub_scale * 8;
    let total_h = title_h + gap + sub_h;
    let top = (cy1 + cy2) / 2 - total_h / 2;
    let title_tw = text_width("SOLVED!", title_scale);
    let tx = (cx1 + cx2) / 2 - title_tw / 2;
    set_color(0xFDE68AFF);
    draw_text(tx, top, "SOLVED!", title_scale);
    let sub_tw = text_width("Puzzle complete", sub_scale);
    let sx = (cx1 + cx2) / 2 - sub_tw / 2;
    set_color(0xD1FAE5FF);
    draw_text(sx, top + title_h + gap, "Puzzle complete", sub_scale);
}

fn sudoku_draw_dim(w: i32, h: i32) {
    set_color(0x030710C0);
    draw_rect(0, 0, w, h);
}

fn draw_mistake_dialog(w: i32, h: i32, sl: const SudokuLayout&, sudoku: const SudokuGame&) {
    sudoku_draw_dim(w, h);
    let mp = sl.mistake_panel;
    let x1 = mp.x1 as i32;
    let y1 = mp.y1 as i32;
    let x2 = mp.x2 as i32;
    let y2 = mp.y2 as i32;
    let pw = x2 - x1;
    let ph = y2 - y1;
    if pw <= 8 || ph <= 8 { return; }
    let min_p = if pw < ph { pw } else { ph };
    let rad = calc_clamp_i((min_p * 20) / 100, 12, 24);
    let sh_off = calc_clamp_i(ph / 22, 3, 8);
    calc_rounded_rect(x1, y1 + sh_off, x2, y2 + sh_off, rad, 0x00000066);
    calc_rounded_card(x1, y1, x2, y2, rad, 0x1B1420FF, 0xE5484DFF, 3);

    var pad_x = calc_clamp_i((pw * 6) / 100, 10, 26);
    if pad_x > pw / 5 { pad_x = pw / 5; }
    let usable_w = pw - pad_x * 2;
    var safe_w = usable_w;
    if safe_w < 8 { safe_w = 8; }
    let pad_y = calc_clamp_i((ph * 12) / 100, 8, 16);
    var usable_h = ph - pad_y * 2;
    if usable_h < 16 { usable_h = 16; }
    let gap = calc_clamp_i(usable_h / 8, 4, 10);

    let msg_scale = sudoku_fit_text_scale("You made a mistake!", safe_w, (usable_h * 56) / 100, 5, 1);
    var mstr: u8[>..] = [];
    for ch in "Mistakes: " { mstr.push(ch); }
    var mval = sudoku.mistakes;
    if mval < 0 { mval = 0; }
    if mval > 9 { mval = 9; }
    mstr.push((mval as u8) + '0');
    mstr.push('/');
    mstr.push('3');
    let sub_scale = sudoku_fit_text_scale(copy(mstr), safe_w, (usable_h * 24) / 100, 3, 1);

    let msg_h = msg_scale * 8;
    let sub_h = sub_scale * 8;
    let total_h = msg_h + gap + sub_h;
    let top = (y1 + y2) / 2 - total_h / 2;
    let msg_tw = text_width("You made a mistake!", msg_scale);
    let msg_x = (x1 + x2) / 2 - msg_tw / 2;
    set_color(0xFF8A94FF);
    draw_text(msg_x, top, "You made a mistake!", msg_scale);
    let sub_tw = text_width(copy(mstr), sub_scale);
    let sub_x = (x1 + x2) / 2 - sub_tw / 2;
    set_color(0xFFE4E8FF);
    draw_text(sub_x, top + msg_h + gap, copy(mstr), sub_scale);
}

fn draw_difficulty_dialog(w: i32, h: i32, sl: const SudokuLayout&, sudoku: const SudokuGame&) {
    sudoku_draw_dim(w, h);
    let dlg = sl.dialog;
    let dx1 = dlg.x1 as i32;
    let dy1 = dlg.y1 as i32;
    let dx2 = dlg.x2 as i32;
    let dy2 = dlg.y2 as i32;
    let dw = dx2 - dx1;
    let dh = dy2 - dy1;
    if dw <= 20 || dh <= 20 { return; }
    let min_d = if dw < dh { dw } else { dh };
    let rad = calc_clamp_i((min_d * 8) / 100, 14, 30);
    let sh_off = calc_clamp_i(dh / 45, 4, 10);
    calc_rounded_rect(dx1, dy1 + sh_off, dx2, dy2 + sh_off, rad, 0x00000066);
    var border: u32 = 0x3A5677FF;
    if sudoku.game_over { border = 0xA24753FF; }
    calc_rounded_card(dx1, dy1, dx2, dy2, rad, 0x111A28FF, border, 3);

    let b0 = sl.diff_buttons[0];
    let b1 = sl.diff_buttons[1];
    let b2 = sl.diff_buttons[2];
    var btn_top = b0.y1;
    if b1.y1 < btn_top { btn_top = b1.y1; }
    if b2.y1 < btn_top { btn_top = b2.y1; }
    let btn_top_i = btn_top as i32;

    var pad_x = calc_clamp_i((dw * 7) / 100, 16, 34);
    if pad_x > dw / 6 { pad_x = dw / 6; }
    let ix1 = dx1 + pad_x;
    let ix2 = dx2 - pad_x;
    let iw = ix2 - ix1;
    let pad_top = calc_clamp_i((dh * 5) / 100, 10, 24);
    let gap_btn = calc_clamp_i((dh * 3) / 100, 8, 18);
    let hy1 = dy1 + pad_top;
    let hy2 = btn_top_i - gap_btn;
    let hh = hy2 - hy1;

    if iw > 16 && hh > 12 {
        if sudoku.game_over {
            let title_scale = sudoku_fit_text_scale("GAME OVER", iw, (hh * 34) / 100, 5, 1);
            let red_scale = sudoku_fit_text_scale("3 MISTAKES - GAME OVER", iw, (hh * 24) / 100, 3, 1);
            let instr_scale = sudoku_fit_text_scale("Choose difficulty:", iw, (hh * 20) / 100, 3, 1);
            let title_h = title_scale * 8;
            let red_h = red_scale * 8;
            let instr_h = instr_scale * 8;
            let g1 = calc_clamp_i((hh * 5) / 100, 4, 10);
            let g2 = calc_clamp_i((hh * 4) / 100, 4, 10);
            let total_h = title_h + g1 + red_h + g2 + instr_h;
            let top = hy1 + (hh - total_h) / 2;
            let tw1 = text_width("GAME OVER", title_scale);
            set_color(0xFFB3BAFF);
            draw_text((ix1 + ix2) / 2 - tw1 / 2, top, "GAME OVER", title_scale);
            let tw2 = text_width("3 MISTAKES - GAME OVER", red_scale);
            set_color(0xFF6B7AFF);
            draw_text((ix1 + ix2) / 2 - tw2 / 2, top + title_h + g1, "3 MISTAKES - GAME OVER", red_scale);
            let tw3 = text_width("Choose difficulty:", instr_scale);
            set_color(0xCBD5E1FF);
            draw_text((ix1 + ix2) / 2 - tw3 / 2, top + title_h + g1 + red_h + g2, "Choose difficulty:", instr_scale);
        } else {
            let title_scale = sudoku_fit_text_scale("SUDOKU", iw, (hh * 46) / 100, 5, 1);
            let instr_scale = sudoku_fit_text_scale("Choose difficulty:", iw, (hh * 26) / 100, 3, 1);
            let title_h = title_scale * 8;
            let instr_h = instr_scale * 8;
            let g1 = calc_clamp_i((hh * 7) / 100, 5, 14);
            let total_h = title_h + g1 + instr_h;
            let top = hy1 + (hh - total_h) / 2;
            let tw1 = text_width("SUDOKU", title_scale);
            set_color(0xF8FAFCFF);
            draw_text((ix1 + ix2) / 2 - tw1 / 2, top, "SUDOKU", title_scale);
            let tw2 = text_width("Choose difficulty:", instr_scale);
            set_color(0xCBD5E1FF);
            draw_text((ix1 + ix2) / 2 - tw2 / 2, top + title_h + g1, "Choose difficulty:", instr_scale);
        }
    }

    var k: i32 = 0;
    while k < 3 {
        let br = sl.diff_buttons[k];
        let x1 = br.x1 as i32;
        let y1 = br.y1 as i32;
        let x2 = br.x2 as i32;
        let y2 = br.y2 as i32;
        let bw = x2 - x1;
        let bh = y2 - y1;
        if bw > 2 && bh > 2 {
            let lbl = sudoku_difficulty_button_label(k);
            if lbl.len > 0 {
                let min_btn = if bw < bh { bw } else { bh };
                let brad = calc_clamp_i((min_btn * 20) / 100, 10, 26);
                let bt = calc_clamp_i(brad / 8, 2, 3);
                var bfill:   u32 = 0x123D2EFF;
                var bborder: u32 = 0x34D399FF;
                var btext:   u32 = 0xD1FAE5FF;
                if k == 0 {
                    bfill = 0x123D2EFF;
                    bborder = 0x34D399FF;
                    btext = 0xD1FAE5FF;
                } else if k == 1 {
                    bfill = 0x3A2B0EFF;
                    bborder = 0xFBBF24FF;
                    btext = 0xFDE68AFF;
                } else {
                    bfill = 0x3D181FFF;
                    bborder = 0xF87171FF;
                    btext = 0xFFD1D5FF;
                }
                let bsh = calc_clamp_i(bh / 30, 2, 5);
                calc_rounded_rect(x1, y1 + bsh, x2, y2 + bsh, brad, 0x00000055);
                calc_rounded_card(x1, y1, x2, y2, brad, bfill, bborder, bt);
                var scale = calc_button_scale(bw, bh, copy(lbl));
                while scale > 1 && text_width(copy(lbl), scale) > (bw * 82) / 100 {
                    scale -= 1;
                }
                set_color(btext);
                text_centered_in(br, copy(lbl), scale);
            }
        }
        k += 1;
    }
}

fn draw_sudoku(lay: const Layout&, sudoku: const SudokuGame&, highlight: i32) {
    let w = lay.width;
    let h = lay.height;
    let sl = compute_sudoku_layout(w, h);
    calc_draw_background(w, h);
    sudoku_draw_header(sl, sudoku);
    sudoku_draw_board(sl, sudoku);
    sudoku_draw_keypad(sl, highlight, sudoku_active_number(sudoku));
    if sudoku.solved {
        sudoku_draw_solved_banner(sl);
    }
    if sudoku.mistake_msg_timer > 0 {
        draw_mistake_dialog(w, h, sl, sudoku);
    } else if sudoku.showing_difficulty || sudoku.game_over {
        draw_difficulty_dialog(w, h, sl, sudoku);
    }
}
