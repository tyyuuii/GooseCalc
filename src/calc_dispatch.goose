// calc_dispatch.goose — Action enum + button table + apply(). No drawing, no layout math.

import calc_state;
import calc_history;
import calc_layout;
import calc_bridge;
import calc_format;

enum Action {
    None,
    Digit { d: i32 },
    Decimal,
    Add, Sub, Mul, Div, Pow,
    Equals,
    Clear,
    ClearEntry,
    Backspace,
    ToggleSign,
    Percent,
    MemoryClear,
    MemoryRecall,
    MemoryAdd,
    MemorySubtract,
    Copy,
    Paste,
    Settings,
    Sci { op: SciOp },
    History,
    DismissCrash,
}

fn action_for(i: i32) -> Action {
    match i {
        0 => Action.Digit { d: 7 },
        1 => Action.Digit { d: 8 },
        2 => Action.Digit { d: 9 },
        3 => Action.Div,
        4 => Action.Digit { d: 4 },
        5 => Action.Digit { d: 5 },
        6 => Action.Digit { d: 6 },
        7 => Action.Mul,
        8 => Action.Digit { d: 1 },
        9 => Action.Digit { d: 2 },
        10 => Action.Digit { d: 3 },
        11 => Action.Sub,
        12 => Action.Digit { d: 0 },
        13 => Action.Decimal,
        14 => Action.Equals,
        15 => Action.Add,
        16 => Action.Clear,
        17 => Action.History,
        18 => Action.Backspace,
        19 => Action.ClearEntry,
        20 => Action.ToggleSign,
        21 => Action.Percent,
        22 => Action.MemoryClear,
        23 => Action.MemoryRecall,
        24 => Action.MemoryAdd,
        25 => Action.MemorySubtract,
        26 => Action.Copy,
        27 => Action.Paste,
        28 => Action.Settings,
        29 => Action.Pow,
        30 => Action.Sci { op: SciOp.Sqrt },
        31 => Action.Sci { op: SciOp.Square },
        32 => Action.Sci { op: SciOp.Reciprocal },
        33 => Action.Sci { op: SciOp.Factorial },
        34 => Action.Sci { op: SciOp.Ln },
        35 => Action.Sci { op: SciOp.Log10 },
        36 => Action.Sci { op: SciOp.Sin },
        37 => Action.Sci { op: SciOp.Cos },
        38 => Action.Sci { op: SciOp.Tan },
        39 => Action.Sci { op: SciOp.Pi },
        40 => Action.Sci { op: SciOp.Euler },
        _ => Action.None,
    }
}

fn label_for(i: i32) -> u8[>..] {
    match i {
        0 => "7", 1 => "8", 2 => "9", 3 => "/",
        4 => "4", 5 => "5", 6 => "6", 7 => "*",
        8 => "1", 9 => "2", 10 => "3", 11 => "-",
        12 => "0", 13 => ".", 14 => "=", 15 => "+",
        16 => "AC", 17 => "HIST", 18 => "DEL", 19 => "CE",
        20 => "+/-", 21 => "%", 22 => "MC", 23 => "MR",
        24 => "M+", 25 => "M-", 26 => "COPY", 27 => "PASTE",
        28 => "SET", 29 => "^", 30 => "sqrt", 31 => "x^2",
        32 => "1/x", 33 => "n!", 34 => "ln", 35 => "log",
        36 => "sin", 37 => "cos", 38 => "tan", 39 => "pi",
        40 => "e",
        _ => "",
    }
}

// Sudoku mode button labels (repurposes the calculator button grid)
fn label_for_sudoku(i: i32) -> u8[>..] {
    match i {
        0 => "1", 1 => "2", 2 => "3", 3 => "4",
        4 => "5", 5 => "6", 6 => "7", 7 => "8",
        8 => "9", 9 => "", 10 => "", 11 => "",
        12 => "CLR", 13 => "", 14 => "", 15 => "",
        16 => "RST", 17 => "EXIT",
        _ => "",
    }
}

// Build "left op right = result" from an explicit snapshot. The snapshot is
// taken BEFORE evaluate() clears the expression state (evaluate() sets
// has_expr=false), so history keeps the original expression.
fn build_history_entry(had_expr: bool, left: f64, op: Op, right: f64, result: f64) -> u8[>..] {
    var buf: u8[128] = [0; 128];
    var idx = 0;

    if had_expr && op != Op.None {
        let left_str = format_number(left);
        let op_str = match op {
            Add => "+", Sub => "-", Mul => "*", Div => "/", Pow => "^", None => "",
        };
        let right_str = format_number(right);
        let result_str = format_number(result);

        var i = 0;
        while i < left_str.len && left_str[i] != 0 && idx < 120 {
            buf[idx] = left_str[i];
            idx += 1;
            i += 1;
        }
        if idx < 117 {
            buf[idx] = ' '; idx += 1;
        }
        i = 0;
        while i < op_str.len && idx < 118 {
            buf[idx] = op_str[i];
            idx += 1;
            i += 1;
        }
        if idx < 118 {
            buf[idx] = ' '; idx += 1;
        }
        i = 0;
        while i < right_str.len && right_str[i] != 0 && idx < 119 {
            buf[idx] = right_str[i];
            idx += 1;
            i += 1;
        }
        if idx < 119 {
            buf[idx] = ' '; idx += 1;
        }
        if idx < 119 {
            buf[idx] = '='; idx += 1;
        }
        if idx < 119 {
            buf[idx] = ' '; idx += 1;
        }
        i = 0;
        while i < result_str.len && result_str[i] != 0 && idx < 127 {
            buf[idx] = result_str[i];
            idx += 1;
            i += 1;
        }
    } else {
        // No operation — just the entered number
        let result_str = format_number(result);
        var i = 0;
        while i < result_str.len && result_str[i] != 0 && idx < 127 {
            buf[idx] = result_str[i];
            idx += 1;
            i += 1;
        }
    }
    buf[idx] = 0;
    return buf[..];
}

fn dispatch_is_ws(c: u8) -> bool {
    return c == ' ' || c == '\t' || c == '\r' || c == '\n' || c == 11 || c == 12;
}

fn apply(state: CalcState&, hist: History&, ui: UIState&, a: Action) {
    match a {
        Digit d => input_digit(state, d.d),
        Decimal => input_decimal(state),
        Add => input_op(state, Op.Add),
        Sub => input_op(state, Op.Sub),
        Mul => input_op(state, Op.Mul),
        Div => input_op(state, Op.Div),
        Pow => input_op(state, Op.Pow),
        Equals => {
            // Snapshot BEFORE evaluate() — evaluate clears has_expr/expr_op,
            // which previously made every history entry collapse to its result.
            let was_error = state.error;
            let repeating = repeat_equals_available(state);
            let pending = state.pending_op != Op.None;
            let already_evaluated = state.just_evaluated;
            let left = if repeating { state.display } else { state.expr_left };
            let op = if repeating { state.last_op } else { state.expr_op };
            let right = if repeating { state.last_rhs } else { state.display };
            let had_expr = if repeating { state.last_op != Op.None } else { state.has_expr };
            let ok = evaluate(state);
            if !ok {
                if !was_error {
                    history_push(hist, "Error", false, 0.0);
                }
            } else if pending || repeating {
                let entry = build_history_entry(had_expr, left, op, right, state.display);
                history_push(hist, copy(entry), true, state.display);
            } else if !already_evaluated {
                let entry = build_history_entry(false, left, op, right, state.display);
                history_push(hist, copy(entry), true, state.display);
            }
        },
        Clear => clear(state),
        Backspace => backspace(state),
        ClearEntry => clear_entry(state),
        ToggleSign => toggle_sign(state),
        Percent => percent(state),
        MemoryClear => memory_clear(state),
        MemoryRecall => memory_recall(state),
        MemoryAdd => memory_add(state),
        MemorySubtract => memory_sub(state),
        Copy => {
            if state.error {
                clipboard_copy("Error");
            } else {
                let formatted = format_number(state.display);
                var sl: u8[>..] = formatted[..];
                clipboard_copy(copy(sl));
            }
        },
        Paste => {
            let raw = clipboard_paste();
            var start: i64 = 0;
            var end:   i64 = raw.len;
            while start < end && dispatch_is_ws(raw[start]) { start += 1; }
            while end > start && dispatch_is_ws(raw[end - 1]) { end -= 1; }
            // Reject over-long text rather than parsing a silently truncated
            // number. 127 bytes is far more than any f64 literal needs.
            if end > start && end - start <= 127 {
                var buf: u8[128] = [0; 128];
                var n:   i64     = 0;
                var i = start;
                while i < end {
                    buf[n] = raw[i];
                    n += 1;
                    i += 1;
                }
                let trimmed = buf[0..n];
                let v, ok = parse_flt(trimmed);
                if ok && v == v && v != (1.0 / 0.0) && v != (-1.0 / 0.0) {
                    paste_value(state, v);
                }
            }
        },
        Settings => {
            ui.settings_visible = true;
            ui.history_visible = false;
        },
        Sci s => apply_sci(state, s.op),
        History => {
            ui.history_visible = true;
            ui.history_scroll = 0;
            ui.settings_visible = false;
        },
        DismissCrash => {},
        None => {},
    }
}
