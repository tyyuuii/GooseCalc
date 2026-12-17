// calc_state.goose — state machine, evaluate()
// Chained ops are SEQUENTIAL (desk-calculator): 2 + 3 * 4 = 20, not 14.

import calc_format;
import math;

const CALC_PI: f64 = 3.141592653589793;
const CALC_E:  f64 = 2.718281828459045;

enum Op { None, Add, Sub, Mul, Div, Pow }

enum SciOp { Sqrt, Square, Reciprocal, Factorial, Ln, Log10, Sin, Cos, Tan, Pi, Euler }

struct CalcState {
    display:             f64,
    accumulator:         f64,
    pending_op:          Op,
    just_evaluated:      bool,
    error:               bool,
    decimal_mode:        bool,
    decimal_digits:      u32,
    starting_new_number: bool,   // next digit starts a new number (after op)
    expr_left:           f64,    // left operand for expression display
    expr_op:             Op,     // pending operator for expression display
    has_expr:            bool,   // whether we have a partial expression
    entry_buf:           u8[24], // raw digits and '.' currently being typed, no sign
    entry_len:           i32,
    entry_neg:           bool,
    memory:              f64,
    has_memory:          bool,
    last_op:             Op,
    last_rhs:            f64,
    has_last_op:         bool,
}

fn new_state() -> CalcState {
    return CalcState {
        display:             0.0,
        accumulator:         0.0,
        pending_op:          Op.None,
        just_evaluated:      false,
        error:               false,
        decimal_mode:        false,
        decimal_digits:      0,
        starting_new_number: false,
        expr_left:           0.0,
        expr_op:             Op.None,
        has_expr:            false,
        entry_buf:           [0; 24],
        entry_len:           0,
        entry_neg:           false,
        memory:              0.0,
        has_memory:          false,
        last_op:             Op.None,
        last_rhs:            0.0,
        has_last_op:         false,
    };
}

fn calc_finite(v: f64) -> bool {
    return v == v && v != (1.0 / 0.0) && v != (-1.0 / 0.0);
}

fn clear_raw(state: CalcState&) {
    state.entry_len = 0;
    state.entry_neg = false;
    state.decimal_mode = false;
    state.decimal_digits = 0;
}

fn clear_repeat(state: CalcState&) {
    state.last_op = Op.None;
    state.last_rhs = 0.0;
    state.has_last_op = false;
}

fn enter_error(state: CalcState&) {
    state.error = true;
    state.display = 0.0;
    state.accumulator = 0.0;
    state.pending_op = Op.None;
    state.just_evaluated = false;
    state.starting_new_number = false;
    state.expr_left = 0.0;
    state.expr_op = Op.None;
    state.has_expr = false;
    clear_repeat(state);
    clear_raw(state);
}

fn clear(state: CalcState&) {
    state.display = 0.0;
    state.accumulator = 0.0;
    state.pending_op = Op.None;
    state.just_evaluated = false;
    state.error = false;
    state.starting_new_number = false;
    state.expr_left = 0.0;
    state.expr_op = Op.None;
    state.has_expr = false;
    clear_repeat(state);
    clear_raw(state);
    // memory and has_memory are preserved by AC
}

fn parse_entry(state: const CalcState&) -> f64 {
    var val: f64 = 0.0;
    var seen_dot = false;
    var frac_scale: f64 = 1.0;
    var i = 0;
    while i < state.entry_len {
        let c = state.entry_buf[i];
        if c == '.' {
            seen_dot = true;
        } else if c >= '0' && c <= '9' {
            let d = (c - '0') as f64;
            if seen_dot {
                frac_scale *= 10.0;
                val += d / frac_scale;
            } else {
                val = val * 10.0 + d;
            }
        }
        i += 1;
    }
    if val == 0.0 {
        return 0.0;
    }
    if state.entry_neg {
        return -val;
    }
    return val;
}

fn sync_decimal_from_entry(state: CalcState&) {
    var seen_dot = false;
    var after: u32 = 0;
    var i = 0;
    while i < state.entry_len {
        let c = state.entry_buf[i];
        if c == '.' {
            seen_dot = true;
            after = 0;
        } else if seen_dot {
            after += 1;
        }
        i += 1;
    }
    state.decimal_mode = seen_dot;
    state.decimal_digits = after;
}

fn count_entry_digits(state: const CalcState&) -> i32 {
    var n: i32 = 0;
    var i = 0;
    while i < state.entry_len {
        if state.entry_buf[i] != '.' {
            n += 1;
        }
        i += 1;
    }
    return n;
}

fn input_digit(state: CalcState&, digit: i32) {
    if state.error {
        clear(state);
    }
    if state.just_evaluated {
        state.display = 0.0;
        state.just_evaluated = false;
        state.has_expr = false;
        state.expr_op = Op.None;
        clear_repeat(state);
        clear_raw(state);
    }
    if state.starting_new_number {
        state.display = 0.0;
        state.starting_new_number = false;
        clear_raw(state);
    }
    if state.entry_len == 0 {
        state.entry_neg = false;
        state.decimal_mode = false;
        state.decimal_digits = 0;
    }

    // Length guard: at most 16 digit characters in the raw entry.
    if count_entry_digits(state) >= 16 {
        return;
    }
    if state.entry_len >= 24 {
        return;
    }

    state.entry_buf[state.entry_len] = (digit as u8) + '0';
    state.entry_len += 1;

    var val = parse_entry(state);
    const MAX_VAL: f64 = 9.999999999999999e15;
    if val > MAX_VAL || val < -MAX_VAL {
        state.entry_len -= 1;
        return;
    }
    state.display = val;
    sync_decimal_from_entry(state);
}

fn input_decimal(state: CalcState&) {
    if state.error {
        clear(state);
    }
    if state.just_evaluated {
        state.display = 0.0;
        state.just_evaluated = false;
        state.has_expr = false;
        state.expr_op = Op.None;
        clear_repeat(state);
        clear_raw(state);
    }
    if state.starting_new_number {
        state.display = 0.0;
        state.starting_new_number = false;
        clear_raw(state);
    }
    if state.entry_len == 0 {
        state.entry_buf[0] = '0';
        state.entry_buf[1] = '.';
        state.entry_len = 2;
        state.entry_neg = false;
        state.display = 0.0;
        state.decimal_mode = true;
        state.decimal_digits = 0;
        return;
    }

    var i = 0;
    while i < state.entry_len {
        if state.entry_buf[i] == '.' {
            return;
        }
        i += 1;
    }
    if state.entry_len >= 24 {
        return;
    }
    state.entry_buf[state.entry_len] = '.';
    state.entry_len += 1;
    state.decimal_mode = true;
    state.decimal_digits = 0;
    state.display = parse_entry(state);
}

fn backspace(state: CalcState&) {
    if state.error {
        clear(state);
        return;
    }
    if state.just_evaluated || state.starting_new_number {
        return;
    }
    if state.entry_len > 0 {
        state.entry_len -= 1;
        if state.entry_len == 0 {
            state.display = 0.0;
            clear_raw(state);
        } else {
            state.display = parse_entry(state);
            sync_decimal_from_entry(state);
        }
    }
}

fn toggle_sign(state: CalcState&) {
    if state.error {
        return;
    }
    // After an operator, +/- starts a negative entry for the right operand
    // (the displayed value is still the left operand, so never negate that).
    if state.starting_new_number && state.pending_op != Op.None {
        state.starting_new_number = false;
        clear_raw(state);
        state.entry_buf[0] = '0';
        state.entry_len = 1;
        state.entry_neg = true;
        state.display = 0.0;
        return;
    }
    if state.entry_len > 0 {
        state.entry_neg = !state.entry_neg;
        state.display = parse_entry(state);
        return;
    }
    if state.display == 0.0 {
        return;
    }
    state.display = -state.display;
    state.entry_neg = state.display < 0.0;
}

fn clear_entry(state: CalcState&) {
    if state.error {
        clear(state);
        return;
    }
    state.display = 0.0;
    clear_raw(state);
    state.just_evaluated = false;
    state.starting_new_number = state.pending_op != Op.None;
    if state.pending_op == Op.None {
        state.has_expr = false;
        state.expr_op = Op.None;
        clear_repeat(state);
    }
}

fn percent(state: CalcState&) {
    if state.error {
        return;
    }
    let v = state.display;
    if (state.pending_op == Op.Add || state.pending_op == Op.Sub) && state.has_expr {
        state.display = state.accumulator * v / 100.0;
    } else {
        state.display = v / 100.0;
    }
    if !calc_finite(state.display) {
        enter_error(state);
        return;
    }
    clear_raw(state);
    state.entry_neg = state.display < 0.0;
    state.just_evaluated = false;
    state.starting_new_number = false;
    if state.pending_op == Op.None {
        state.has_expr = false;
        state.expr_op = Op.None;
        clear_repeat(state);
    }
}

fn paste_value(state: CalcState&, value: f64) {
    if state.error {
        clear(state);
    }
    if !calc_finite(value) {
        enter_error(state);
        return;
    }
    if state.pending_op != Op.None {
        state.display = value;
        state.starting_new_number = false;
        state.just_evaluated = false;
    } else {
        state.display = value;
        state.just_evaluated = true;
        state.starting_new_number = false;
        state.has_expr = false;
        state.expr_op = Op.None;
    }
    clear_raw(state);
    state.entry_neg = value < 0.0;
    state.error = false;
    clear_repeat(state);
}

fn op_to_str(op: Op) -> u8[>..] {
    match op {
        Add => "+",
        Sub => "-",
        Mul => "*",
        Div => "/",
        Pow => "^",
        None => "",
    }
}

fn compute_binary(a: f64, op: Op, b: f64, ok: bool&) -> f64 {
    ok = true;
    if op == Op.Add { return a + b; }
    if op == Op.Sub { return a - b; }
    if op == Op.Mul { return a * b; }
    if op == Op.Div {
        if b == 0.0 {
            ok = false;
            return 0.0;
        }
        return a / b;
    }
    if op == Op.Pow { return pow(a, b); }
    ok = false;
    return 0.0;
}

fn input_op(state: CalcState&, op: Op) {
    if state.error {
        return;
    }
    // Chained op (second operand fully entered): fold pending into display.
    // Operator REPLACEMENT ("2 + * 3"): starting_new_number still true and
    // nothing was typed — swap the operator, do NOT evaluate left with itself.
    if state.pending_op != Op.None && !state.just_evaluated && !state.starting_new_number {
        if !evaluate_pending(state) {
            return;
        }
    }
    // Store left operand and operator for expression display
    state.expr_left = state.display;
    state.expr_op = op;
    state.has_expr = true;
    state.accumulator = state.display;
    state.pending_op = op;
    state.just_evaluated = false;
    state.starting_new_number = true;
    clear_raw(state);
}

fn evaluate_pending(state: CalcState&) -> bool {
    if state.pending_op == Op.None {
        return true;
    }
    let a = state.accumulator;
    let b = state.display;
    var ok: bool = true;
    let result = compute_binary(a, state.pending_op, b, ok);
    if !ok || !calc_finite(result) {
        enter_error(state);
        return false;
    }
    state.display = result;
    state.accumulator = result;
    state.pending_op = Op.None;
    clear_raw(state);
    state.starting_new_number = false;
    state.entry_neg = result < 0.0;
    return true;
}

fn evaluate(state: CalcState&) -> bool {
    if state.error {
        return false;
    }
    if state.pending_op != Op.None {
        let op = state.pending_op;
        let rhs = state.display;
        let ok = evaluate_pending(state);
        if !ok {
            // evaluate_pending already entered the consistent error state.
            return false;
        }
        state.last_op = op;
        state.last_rhs = rhs;
        state.has_last_op = true;
        state.just_evaluated = true;
        state.has_expr = false;
        state.expr_op = Op.None;
        clear_raw(state);
        state.starting_new_number = false;
        state.entry_neg = state.display < 0.0;
        return true;
    }
    if state.just_evaluated && state.has_last_op {
        var ok: bool = true;
        let result = compute_binary(state.display, state.last_op, state.last_rhs, ok);
        if !ok || !calc_finite(result) {
            enter_error(state);
            return false;
        }
        state.display = result;
        state.accumulator = result;
        state.just_evaluated = true;
        state.has_expr = false;
        state.expr_op = Op.None;
        state.starting_new_number = false;
        clear_raw(state);
        state.entry_neg = result < 0.0;
        return true;
    }
    state.just_evaluated = true;
    state.has_expr = false;
    state.expr_op = Op.None;
    return true;
}

fn op_would_evaluate(state: const CalcState&) -> bool {
    return state.pending_op != Op.None && !state.just_evaluated && !state.starting_new_number;
}

fn repeat_equals_available(state: const CalcState&) -> bool {
    return state.pending_op == Op.None && state.just_evaluated && state.has_last_op && !state.error;
}

fn memory_clear(state: CalcState&) {
    state.memory = 0.0;
    state.has_memory = false;
}

fn memory_recall(state: CalcState&) {
    if state.error {
        clear(state);
    }
    if state.has_memory {
        state.display = state.memory;
        state.just_evaluated = false;
        state.starting_new_number = false;
        if state.pending_op == Op.None {
            state.has_expr = false;
            state.expr_op = Op.None;
        }
        clear_raw(state);
        state.entry_neg = state.memory < 0.0;
        clear_repeat(state);
    }
}

fn memory_add(state: CalcState&) {
    if state.error {
        return;
    }
    let next = if state.has_memory { state.memory } else { 0.0 };
    let result = next + state.display;
    if !calc_finite(result) {
        return;
    }
    state.memory = result;
    state.has_memory = true;
}

fn memory_sub(state: CalcState&) {
    if state.error {
        return;
    }
    let next = if state.has_memory { state.memory } else { 0.0 };
    let result = next - state.display;
    if !calc_finite(result) {
        return;
    }
    state.memory = result;
    state.has_memory = true;
}

fn apply_sci(state: CalcState&, op: SciOp) {
    if state.error {
        return;
    }
    let x = state.display;
    var result: f64 = 0.0;
    var valid = true;

    if op == SciOp.Sqrt {
        if x < 0.0 {
            valid = false;
        } else {
            result = sqrt(x);
        }
    } else if op == SciOp.Square {
        result = x * x;
    } else if op == SciOp.Reciprocal {
        if x == 0.0 {
            valid = false;
        } else {
            result = 1.0 / x;
        }
    } else if op == SciOp.Factorial {
        if x < 0.0 || x > 170.0 || x != trunc(x) {
            valid = false;
        } else {
            let n = x as i32;
            var prod: f64 = 1.0;
            var i = 2;
            while i <= n {
                prod *= i as f64;
                i += 1;
            }
            result = prod;
        }
    } else if op == SciOp.Ln {
        if x <= 0.0 {
            valid = false;
        } else {
            result = log(x);
        }
    } else if op == SciOp.Log10 {
        if x <= 0.0 {
            valid = false;
        } else {
            result = log10(x);
        }
    } else if op == SciOp.Sin {
        result = sin(x);
    } else if op == SciOp.Cos {
        result = cos(x);
    } else if op == SciOp.Tan {
        result = tan(x);
    } else if op == SciOp.Pi {
        result = CALC_PI;
    } else if op == SciOp.Euler {
        result = CALC_E;
    } else {
        valid = false;
    }

    if !valid || !calc_finite(result) {
        enter_error(state);
        return;
    }
    state.display = result;
    clear_raw(state);
    state.entry_neg = result < 0.0;
    state.just_evaluated = false;
    state.starting_new_number = false;
    state.error = false;
    clear_repeat(state);
}

fn recall_value(state: CalcState&, value: f64) {
    if state.error {
        clear(state);
    }
    state.display = value;
    state.accumulator = value;
    state.pending_op = Op.None;
    state.just_evaluated = true;
    state.starting_new_number = false;
    state.has_expr = false;
    state.expr_op = Op.None;
    state.error = false;
    clear_raw(state);
    state.entry_neg = value < 0.0;
    clear_repeat(state);
}

fn get_display(state: const CalcState&) -> u8[17] {
    if state.error {
        return copy_to_fixed(str("Error"));
    }
    // Show partial expression "left op " only while waiting for second operand
    // Once user starts typing (starting_new_number = false), show the right operand
    if state.has_expr && state.expr_op != Op.None && state.starting_new_number {
        var buf: u8[17] = [0; 17];
        let left_str = format_number(state.expr_left);
        let op_str = op_to_str(state.expr_op);
        var idx = 0;
        // Copy left number
        var i = 0;
        while i < left_str.len && left_str[i] != 0 && idx < 16 {
            buf[idx] = left_str[i];
            idx += 1;
            i += 1;
        }
        // Copy operator with spaces
        if idx < 15 {
            buf[idx] = ' ';
            idx += 1;
        }
        i = 0;
        while i < op_str.len && idx < 16 {
            buf[idx] = op_str[i];
            idx += 1;
            i += 1;
        }
        if idx < 16 {
            buf[idx] = ' ';
            idx += 1;
        }
        buf[idx] = 0;
        return buf;
    }
    // Otherwise show current display value (right operand being typed, or result)
    return format_number(state.display);
}

fn get_display_value(state: const CalcState&) -> f64 {
    return state.display;
}

fn has_error(state: const CalcState&) -> bool {
    return state.error;
}

// === Sudoku game logic ===

fn sudoku_row_contains(values: const i32[81], row: i32, val: i32) -> bool {
    var c = 0;
    while c < 9 {
        if values[row * 9 + c] == val { return true; }
        c += 1;
    }
    return false;
}

fn sudoku_col_contains(values: const i32[81], col: i32, val: i32) -> bool {
    var r = 0;
    while r < 9 {
        if values[r * 9 + col] == val { return true; }
        r += 1;
    }
    return false;
}

fn sudoku_box_contains(values: const i32[81], idx: i32, val: i32) -> bool {
    let r = idx / 9;
    let c = idx % 9;
    let br = (r / 3) * 3;
    let bc = (c / 3) * 3;
    var rr = br;
    while rr < br + 3 {
        var cc = bc;
        while cc < bc + 3 {
            if values[rr * 9 + cc] == val { return true; }
            cc += 1;
        }
        rr += 1;
    }
    return false;
}

fn sudoku_box_contains_excl(values: const i32[81], idx: i32, val: i32) -> bool {
    let r = idx / 9;
    let c = idx % 9;
    let br = (r / 3) * 3;
    let bc = (c / 3) * 3;
    var rr = br;
    while rr < br + 3 {
        var cc = bc;
        while cc < bc + 3 {
            let i = rr * 9 + cc;
            if i != idx && values[i] == val { return true; }
            cc += 1;
        }
        rr += 1;
    }
    return false;
}

fn sudoku_is_valid(values: const i32[81], idx: i32) -> bool {
    let val = values[idx];
    if val == 0 { return true; }
    let r = idx / 9;
    let c = idx % 9;
    var ci = 0;
    while ci < 9 {
        let i = r * 9 + ci;
        if i != idx && values[i] == val { return false; }
        ci += 1;
    }
    var ri = 0;
    while ri < 9 {
        let i = ri * 9 + c;
        if i != idx && values[i] == val { return false; }
        ri += 1;
    }
    return !sudoku_box_contains_excl(values, idx, val);
}

fn sudoku_is_solved(values: const i32[81], fixed: const u8[81]) -> bool {
    // All cells filled
    var i = 0;
    while i < 81 {
        if values[i] == 0 { return false; }
        i += 1;
    }
    // No duplicates anywhere
    i = 0;
    while i < 81 {
        if !sudoku_is_valid(values, i as i32) { return false; }
        i += 1;
    }
    return true;
}

// === Sudoku generator: MRV backtracking solver with bitmask tracking ===

// Find first empty cell (value == 0), return index or -1 if none.
// Kept for compatibility/debugging; the solver below uses MRV cell selection.
fn sudoku_find_empty(values: const i32[81]) -> i32 {
    var i = 0;
    while i < 81 {
        if values[i] == 0 { return i as i32; }
        i += 1;
    }
    return -1;
}

// Number of set bits among the low 9 bits of `mask`.
fn sudoku_popcount9(mask: i32) -> i32 {
    var m: i32 = mask & 0x1FF;
    var c: i32 = 0;
    while m != 0 {
        m &= m - 1;
        c += 1;
    }
    return c;
}

// Build row/col/box used-number bitmasks from `values`.
// Returns false if any filled cell has an out-of-range value or duplicates a
// number already present in its row, column or box.
fn sudoku_build_masks(
    values:   const i32[81],
    row_mask: i32[9]&,
    col_mask: i32[9]&,
    box_mask: i32[9]&,
) -> bool {
    var i: i32 = 0;
    while i < 81 {
        let v = values[i];
        if v != 0 {
            if v < 1 || v > 9 { return false; }
            let r = i / 9;
            let c = i % 9;
            let b = (r / 3) * 3 + (c / 3);
            let bit: i32 = 1 << (v - 1);
            if ((row_mask[r] & bit) != 0) || ((col_mask[c] & bit) != 0) || ((box_mask[b] & bit) != 0) {
                return false;
            }
            row_mask[r] |= bit;
            col_mask[c] |= bit;
            box_mask[b] |= bit;
        }
        i += 1;
    }
    return true;
}

// Recursive MRV solver. Chooses the empty cell with fewest legal candidates,
// tries candidates in RNG-shuffled order, and maintains bitmasks in place.
recursive fn sudoku_solve_rec(
    values:   i32[81]&,
    rng:      SimpleRng&,
    row_mask: i32[9]&,
    col_mask: i32[9]&,
    box_mask: i32[9]&,
) -> bool {
    var best_idx:   i32 = -1;
    var best_mask:  i32 = 0;
    var best_count: i32 = 10;

    var i: i32 = 0;
    while i < 81 {
        if values[i] == 0 {
            let r = i / 9;
            let c = i % 9;
            let b = (r / 3) * 3 + (c / 3);
            let avail: i32 = 0x1FF & ~(row_mask[r] | col_mask[c] | box_mask[b]);
            if avail == 0 { return false; }
            let cnt = sudoku_popcount9(avail);
            if cnt < best_count {
                best_count = cnt;
                best_idx = i;
                best_mask = avail;
            }
        }
        i += 1;
    }
    if best_idx == -1 { return true; }  // no empty cells = solved

    // Collect candidates and shuffle them with the RNG.
    var nums:      i32[9] = [0; 9];
    var num_count: i32    = 0;
    var n:         i32    = 1;
    while n <= 9 {
        if (best_mask & (1 << (n - 1))) != 0 {
            nums[num_count] = n;
            num_count += 1;
        }
        n += 1;
    }
    var k = num_count - 1;
    while k > 0 {
        let j = (rng_next(rng) as i64 % (k + 1) as i64) as i32;
        let tmp = nums[k];
        nums[k] = nums[j];
        nums[j] = tmp;
        k -= 1;
    }

    let r = best_idx / 9;
    let c = best_idx % 9;
    let b = (r / 3) * 3 + (c / 3);
    var ni: i32 = 0;
    while ni < num_count {
        let num = nums[ni];
        let bit: i32 = 1 << (num - 1);
        values[best_idx] = num;
        row_mask[r] |= bit;
        col_mask[c] |= bit;
        box_mask[b] |= bit;
        if sudoku_solve_rec(values, rng, row_mask, col_mask, box_mask) {
            return true;
        }
        row_mask[r] &= ~bit;
        col_mask[c] &= ~bit;
        box_mask[b] &= ~bit;
        values[best_idx] = 0;
        ni += 1;
    }
    return false;
}

// Solve a Sudoku grid in place using randomized MRV backtracking.
// The grid is modified in place; `rng` randomizes candidate order so each
// generated full grid is different. Returns true when solved.
fn sudoku_solve(values: i32[81]&, rng: SimpleRng&) -> bool {
    var row_mask: i32[9] = [0; 9];
    var col_mask: i32[9] = [0; 9];
    var box_mask: i32[9] = [0; 9];
    if !sudoku_build_masks(values, row_mask, col_mask, box_mask) {
        return false;
    }
    return sudoku_solve_rec(values, rng, row_mask, col_mask, box_mask);
}

// Recursive MRV solution counter, capped at `limit`.
recursive fn sudoku_count_rec(
    values:   i32[81]&,
    limit:    i32,
    row_mask: i32[9]&,
    col_mask: i32[9]&,
    box_mask: i32[9]&,
) -> i32 {
    if limit <= 0 { return 0; }

    var best_idx:   i32 = -1;
    var best_mask:  i32 = 0;
    var best_count: i32 = 10;

    var i: i32 = 0;
    while i < 81 {
        if values[i] == 0 {
            let r = i / 9;
            let c = i % 9;
            let b = (r / 3) * 3 + (c / 3);
            let avail: i32 = 0x1FF & ~(row_mask[r] | col_mask[c] | box_mask[b]);
            if avail == 0 { return 0; }
            let cnt = sudoku_popcount9(avail);
            if cnt < best_count {
                best_count = cnt;
                best_idx = i;
                best_mask = avail;
            }
        }
        i += 1;
    }
    if best_idx == -1 { return 1; }  // found one complete solution

    let r = best_idx / 9;
    let c = best_idx % 9;
    let b = (r / 3) * 3 + (c / 3);
    var count: i32 = 0;
    var n:     i32 = 1;
    while n <= 9 && count < limit {
        let bit: i32 = 1 << (n - 1);
        if (best_mask & bit) != 0 {
            values[best_idx] = n;
            row_mask[r] |= bit;
            col_mask[c] |= bit;
            box_mask[b] |= bit;
            count += sudoku_count_rec(values, limit - count, row_mask, col_mask, box_mask);
            row_mask[r] &= ~bit;
            col_mask[c] &= ~bit;
            box_mask[b] &= ~bit;
            values[best_idx] = 0;
        }
        n += 1;
    }
    return count;
}

// Count solutions up to `limit` (used to verify unique solution after cell removal).
// Returns the count (capped at `limit`).
fn sudoku_count_solutions(values: i32[81]&, limit: i32) -> i32 {
    if limit <= 0 { return 0; }
    var row_mask: i32[9] = [0; 9];
    var col_mask: i32[9] = [0; 9];
    var box_mask: i32[9] = [0; 9];
    if !sudoku_build_masks(values, row_mask, col_mask, box_mask) {
        return 0;
    }
    return sudoku_count_rec(values, limit, row_mask, col_mask, box_mask);
}

// Check if removing cell at `idx` still leaves a unique solution.
// Returns true if the puzzle with that cell removed has exactly one solution.
// Leaves `values` unchanged (restores the removed cell).
fn sudoku_removal_keeps_unique(values: i32[81]&, idx: i32) -> bool {
    if idx < 0 || idx >= 81 { return false; }
    let saved = values[idx];
    values[idx] = 0;
    let count = sudoku_count_solutions(values, 2);
    values[idx] = saved;
    return count == 1;
}
