// calc_hit.goose — pure hit-testing against Layout.

import calc_layout;
import calc_history;

fn hit_in_rect(r: const Rect&, x: f32, y: f32) -> bool {
    return x >= r.x1 && x <= r.x2 && y >= r.y1 && y <= r.y2;
}

fn button_at(lay: const Layout&, x: f32, y: f32) -> i32 {
    // Only real keys 0..40 are interactive; slot 41 maps to -1 (empty).
    for i in 0..BTN_ACTIVE {
        let r = &lay.buttons[i];
        if x >= r.x1 && x <= r.x2 && y >= r.y1 && y <= r.y2 {
            return i as i32;
        }
    }
    return -1;
}

fn in_hist_close(lay: const Layout&, x: f32, y: f32) -> bool {
    let r = hist_close_rect(lay);
    return hit_in_rect(r, x, y);
}

fn in_hist_panel(lay: const Layout&, x: f32, y: f32) -> bool {
    let p = &lay.hist_panel;
    return x >= p.x1 && x <= p.x2 && y >= p.y1 && y <= p.y2;
}

fn in_hist_clear(lay: const Layout&, x: f32, y: f32) -> bool {
    let r = hist_clear_rect(lay);
    return hit_in_rect(r, x, y);
}

fn in_hist_up(lay: const Layout&, x: f32, y: f32) -> bool {
    let r = hist_up_rect(lay);
    return hit_in_rect(r, x, y);
}

fn in_hist_down(lay: const Layout&, x: f32, y: f32) -> bool {
    let r = hist_down_rect(lay);
    return hit_in_rect(r, x, y);
}

fn hist_visible_rows(lay: const Layout&) -> i32 {
    return calc_hist_visible_rows(lay);
}

fn hist_row_at(lay: const Layout&, hist: const History&, scroll: i32, x: f32, y: f32) -> i32 {
    let p = &lay.hist_panel;
    let top = p.y1 + HIST_HEADER_H;
    let bottom = p.y2 - HIST_FOOTER_H;
    if y < top || y >= bottom { return -1; }
    let vis = calc_hist_visible_rows(lay);
    if vis <= 0 { return -1; }
    let row = ((y - top) / HIST_ROW_H) as i32;
    if row < 0 || row >= vis { return -1; }
    let rr = hist_row_rect(lay, row);
    if !hit_in_rect(rr, x, y) { return -1; }
    let dr = hist_row_delete_rect(lay, row);
    if hit_in_rect(dr, x, y) { return -1; }
    let idx = scroll + row;
    if idx < 0 || idx >= hist.count { return -1; }
    return idx;
}

fn hist_delete_at(lay: const Layout&, hist: const History&, scroll: i32, x: f32, y: f32) -> i32 {
    let p = &lay.hist_panel;
    let top = p.y1 + HIST_HEADER_H;
    let bottom = p.y2 - HIST_FOOTER_H;
    if y < top || y >= bottom { return -1; }
    let vis = calc_hist_visible_rows(lay);
    if vis <= 0 { return -1; }
    let row = ((y - top) / HIST_ROW_H) as i32;
    if row < 0 || row >= vis { return -1; }
    let dr = hist_row_delete_rect(lay, row);
    if !hit_in_rect(dr, x, y) { return -1; }
    let idx = scroll + row;
    if idx < 0 || idx >= hist.count { return -1; }
    return idx;
}

fn in_settings_panel(lay: const Layout&, x: f32, y: f32) -> bool {
    return in_hist_panel(lay, x, y);
}

fn settings_button_at(lay: const Layout&, x: f32, y: f32) -> i32 {
    if in_hist_close(lay, x, y) { return 3; }
    var k: i32 = 0;
    while k < 3 {
        let r = settings_btn_rect(lay, k);
        if hit_in_rect(r, x, y) { return k; }
        k += 1;
    }
    return -1;
}
