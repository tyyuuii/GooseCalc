# Calculator Logic

GooseCalc implements a desk-calculator (chained operation) state machine with expression display, memory, scientific functions, persistent history/settings, and number formatting. The same app also hosts the Sudoku mode and Fractal Block World mode (see below and [architecture.md](architecture.md)).

## State Machine

### CalcState Struct

| Field | Type | Description |
|-------|------|-------------|
| `display` | `f64` | Current display value |
| `accumulator` | `f64` | Left operand for pending operation |
| `pending_op` | `Op` | Waiting operator (`None`, `Add`, `Sub`, `Mul`, `Div`, `Pow`) |
| `just_evaluated` | `bool` | True after `=` was pressed |
| `error` | `bool` | True if in error state (e.g. divide by zero) |
| `decimal_mode` | `bool` | True while entering fractional digits |
| `decimal_digits` | `u32` | Count of decimal digits entered |
| `starting_new_number` | `bool` | Next digit starts a fresh number |
| `expr_left` | `f64` | Left operand for expression display |
| `expr_op` | `Op` | Operator for expression display |
| `has_expr` | `bool` | True if waiting for second operand |
| `entry_buf` | `u8[24]` | Raw digits and `.` being typed (sign tracked separately) |
| `entry_len` | `i32` | Number of bytes used in `entry_buf` |
| `entry_neg` | `bool` | Sign applied to the raw entry |
| `memory` | `f64` | Memory register value |
| `has_memory` | `bool` | True once `M+`/`M-` has set memory |
| `last_op` | `Op` | Operation saved for repeat `=` |
| `last_rhs` | `f64` | Right operand saved for repeat `=` |
| `has_last_op` | `bool` | True when repeat `=` is available |

The raw entry buffer lets `DEL` remove the last typed digit/decimal point without floating-point round-trip loss, and keeps decimal input exact from the user's perspective. Raw entry state is cleared on operator input, equals, clear, error, scientific operation, memory recall, history recall, and paste.

## Operation Semantics

**Chained (desk-calculator) evaluation:** Operations are applied left-to-right as they are entered.

```
2 + 3 * 4 = 20   (not 14)
   └─ 2+3=5, then 5*4=20
```

Pressing an operator after a completed right operand folds the pending operation immediately (`2 + 3` then `*` folds `5`). Operator replacement swaps the pending operator without evaluating when nothing has been typed after the first operator.

`^` raises the accumulator/display to a power via `math.pow`; non-finite results enter the error state.

### Operator Replacement

If an operator is pressed while `starting_new_number` is true (no digits entered yet), the operator is swapped without evaluation:

```
2 + * 3  →  2 * 3 = 6
```

### Digit Input

| Condition | Behavior |
|-----------|----------|
| Error state | Clear first |
| Just evaluated | Start new number (display = 0, clear expression and repeat state) |
| Starting new number | Start new number (display = 0) |
| Decimal mode | Append digit to raw entry and re-parse |
| Normal | Append digit to raw entry and re-parse |

Entry limits: at most 16 digit characters and 24 raw bytes. After appending a digit the value is parsed; if it would exceed ±9.999999999999999e15 the digit is removed and ignored (no clamping). The raw entry allows leading zeros while typing and preserves the sign across `+/-`.

### Decimal Input

- Enters decimal mode and starts from `0.` when no entry exists
- If `starting_new_number`, starts a fresh operand; if `just_evaluated`, clears result/expression/repeat state first
- A second decimal point in the same entry is ignored

### Equals (`=`)

In `calc_dispatch.goose` (`apply`):
1. Snapshot the pending expression (`has_expr`, `expr_left`, `expr_op`, `display`) before `evaluate()` clears it
2. If there is a pending operation, evaluate it and record `last_op`/`last_rhs`
3. If there is no pending operation but the previous action was `=` with a saved operation, repeat that operation with the saved right operand (`2 + 3 = =` → `5`, then `8`)
4. Push a successful history entry `"left op right = result"` (or just the number string for a bare `=`) with the exact result value
5. On failure (e.g. division by zero), push `"Error"` with `ok = false`
6. `evaluate()` clears expression state and marks `just_evaluated` on both success and failure unless already in error state

### Clear (`AC`) and Clear Entry (`CE`)

- `AC` resets the calculator state (display, accumulator, pending op, expression, raw entry, repeat state, error flag) while preserving the memory register and `has_memory` flag.
- `CE` clears only the current entry/display. If an operator is pending, the left operand and operator remain and `starting_new_number` becomes true; if no operator is pending, expression and repeat state are cleared. In error state `CE` performs a full clear.

### Backspace (`DEL`)

Removes the last raw-entry byte (digit or decimal point), re-parses the entry, and clears the display to `0` when the entry becomes empty. Ignored after `=` or immediately after an operator until a new digit starts. In error state it clears the calculator.

### Toggle Sign (`+/-`)

- After an operator with no right operand yet: starts a negative zero entry for the right operand rather than negating the displayed left operand
- While typing: toggles the raw entry sign (including toggling `-0` back to `0`)
- For a recalled/evaluated value with no raw entry: negates `display` directly

### Percent (`%`)

- With a pending `+` or `-` and an expression: replaces the display with `accumulator * display / 100` (e.g. `200 + 10 %` shows `20`)
- Otherwise: divides the display by `100`
- Non-finite results enter error state; pending expression state is kept for `+`/`-`, otherwise expression/repeat state is cleared

### Memory (`MC`, `MR`, `M+`, `M-`)

- `MC`: clears memory and the `has_memory` flag
- `MR`: recalls memory into the display as an evaluated-style value if memory has been set; clears error first
- `M+` / `M-`: adds/subtracts the current display to/from memory, starting from `0` when unset; non-finite results are ignored
- The display header shows an `M` indicator when `has_memory` is true and there is room

### Scientific Functions

| Button | Operation | Validation |
|--------|-----------|------------|
| `sqrt` | `sqrt(x)` | `x >= 0` |
| `x^2` | `x * x` | must be finite |
| `1/x` | `1 / x` | `x != 0` |
| `n!` | `x!` | `x` integer in `[0, 170]` |
| `ln` | natural log | `x > 0` |
| `log` | base-10 log | `x > 0` |
| `sin`, `cos`, `tan` | trigonometry (radians) | must be finite |
| `pi` | π constant | always valid |
| `e` | Euler's number | always valid |

Invalid or non-finite scientific results clear expression/repeat state and enter the error state. Valid results update the display, clear the raw entry, and clear repeat state.

### Copy / Paste

- `COPY`: copies the formatted current display to the Android clipboard; in error state copies `"Error"`
- `PASTE`: pulls clipboard text, trims ASCII whitespace, rejects text longer than 127 bytes or non-finite content, parses with `parse_flt`, and inserts the value as a new operand/result (clearing error state first if needed)

### History Recall

Tapping a successful history row loads its stored `f64` value through `recall_value()` as a freshly evaluated value (clearing error/raw/repeat state and closing the history overlay). Error entries cannot be recalled.

## Expression Display

The display shows different content depending on state:

| State | Display Shows |
|-------|---------------|
| Error | `"Error"` |
| `has_expr && expr_op != None && starting_new_number` | `"left op "` (e.g. `"10 + "`, `"5 ^ "`) |
| Otherwise | Current `display` value |

This shows the pending expression while waiting for the second operand, then switches to the operand being typed.

## History

### HistoryEntry Struct

| Field | Type | Description |
|-------|------|-------------|
| `text` | `u8[128]` | Full expression string (e.g. `"10 + 10 = 20"`) |
| `ok` | `bool` | True if calculation succeeded |
| `value` | `f64` | Exact result value for recall (0 for errors) |

### History Ring Buffer

- Capacity: 32 entries
- `history_push()` writes at `(head + count) % 32` and auto-saves
- When full, advances `head` (overwrites oldest)
- `history_delete_newest()` removes one entry by newest-index, compacts, and saves
- `history_clear()` empties the ring and saves
- Newest-first helpers: `history_value_newest()`, `history_ok_newest()`

### Persistence

- File: `<data_path>/history.txt` (atomic temp-write + rename)
- Format: one line per entry, oldest to newest: `<0|1>|<value>|<text>\n`
- `<value>` is written as `0x` followed by 16 lowercase hex digits of the IEEE-754 bit pattern (`binary::bits_of_f64`), so recall restores the value bit-for-bit after restart
- Loader also accepts plain decimal values (`parse_flt`) for backward compatibility; malformed lines, empty values, and non-finite values are skipped; if more than 32 valid lines exist the newest 32 are kept
- Loaded once at boot (`ensure_booted()`), saved automatically on every history mutation and on suspend/clean exit

### History Panel UI

- Centered floating panel (80% width, 80% height; width capped in landscape)
- Header: title "History" (auto-shrinks to fit), `CLR` button, close `X`
- Footer: `NEWER` / `OLDER` scroll buttons and position indicator (`1-4 / 10`)
- Rows are shown newest first; each row has an `x` delete button; tapping the row recalls the value and closes the panel
- Row text auto-shrinks and then truncates to fit the available width; error rows render as a red `"Error"` row and cannot be recalled
- Empty state shows `"No history yet"`
- Scroll offset is clamped on layout changes and deletes

## Settings

### Settings Struct

| Field | Type | Default |
|-------|------|---------|
| `sound` | `bool` | `true` |
| `haptics` | `bool` | `true` |
| `theme` | `i32` (`0` dark, `1` light) | `0` |

- File: `<data_path>/settings.txt` (atomic write)
- Format: three lines of `0`/`1`: `<sound>\n<haptics>\n<theme>\n`
- Invalid files fall back to defaults; theme value is clamped to `0..1`
- Loaded once at boot; toggles save immediately

### Settings Panel UI

- Centered floating panel (same panel geometry as history)
- Header: title "Settings" (auto-shrinks), close `X`
- Three buttons: `Sound: ON/OFF`, `Haptics: ON/OFF`, `Theme: DARK/LIGHT`
- Turning sound/haptics on plays feedback after the change; turning off plays feedback before disabling

## Button Layout

6 columns × 7 rows = 42 grid slots (41 active buttons + 1 empty slot). The grid is laid out from `BTN_SLOTS` (row-major slots → button ids):

| Col 0 | Col 1 | Col 2 | Col 3 | Col 4 | Col 5 |
|-------|-------|-------|-------|-------|-------|
| 7 (0) | 8 (1) | 9 (2) | / (3) | DEL (18) | CE (19) |
| 4 (4) | 5 (5) | 6 (6) | * (7) | +/- (20) | % (21) |
| 1 (8) | 2 (9) | 3 (10) | - (11) | MC (22) | MR (23) |
| 0 (12) | . (13) | = (14) | + (15) | M+ (24) | M- (25) |
| AC (16) | HIST (17) | COPY (26) | PASTE (27) | SET (28) | ^ (29) |
| sqrt (30) | x^2 (31) | 1/x (32) | n! (33) | ln (34) | log (35) |
| sin (36) | cos (37) | tan (38) | pi (39) | e (40) | (empty) |

Button ids 0–17 are unchanged from the original 4×5 layout, preserving the Sudoku and FBW cheat-code sequences. Slots 0–40 are interactive; slot 41 maps to `-1` and is ignored by drawing and hit-testing.

### Layout Geometry

- Portrait/square: display card on top (~20% height), responsive 6×7 keypad below with clamped margins and gaps
- Landscape: display card occupies the left ~36% of usable width with the keypad on the right
- `hist_panel` (shared by history and settings overlays) is centered at 80% width/height, width capped in landscape
- Overlay control rects (`hist_close_rect`, `hist_clear_rect`, `hist_up_rect`, `hist_down_rect`, `hist_row_rect`, `hist_row_delete_rect`, `settings_btn_rect`) live in `calc_layout.goose` so drawing and hit-testing agree

## Number Formatting

### format_number(v)

Routes to the appropriate formatter:

1. **NaN** → `"Error"`
2. **+Inf** → `"Infinity"`, **-Inf** → `"-Infinity"`
3. **\|v\| >= 1e16** → `format_sci(v)`
4. **0 < \|v\| < 1e-9** → `format_sci(v)` (avoids truncation to zero/garbage)
5. **Otherwise** → `format_dec(v)`

### format_dec(v) — Fixed Point

- Single rounding step: `r = floor(v * 10^frac_digits + 0.5)`
- Integer part from `r / 10^frac_digits`; fraction part from `r % 10^frac_digits`, trailing zeros trimmed
- Maximum 16 characters total (including sign and decimal point)
- Fraction digit budget: 16 minus sign minus integer digits minus decimal point, capped at 15
- If rounding carries into an extra integer digit or a negative value needs 16 integer digits plus sign, falls back to `format_sci(v)` instead of dropping digits
- Negative zero displays as `0`

### format_sci(v) — Scientific Notation

- Format: `"1.234568e+15"` or `"-9.876543e-15"`
- Mantissa normalized to `[1, 10)` by pure f64 math; exponent range bounded to `+320` / `-324`
- Mantissa rounded half-up to 6 fractional digits (7 significant digits); a carry (`9.9999995` → `10.000000`) normalizes to `1.000000e+(exp+1)`
- Max 16 characters including sign, decimal point, `e`, exponent sign, and up to 3 exponent digits

## Display Auto-Shrink

- Display card has a small accent/`GOOSECALC` header, optional `M` memory indicator, and local wall clock `HH:MM` right-aligned when there is room; the header shrinks and hides labels when narrow
- Result text starts at `SCALE_DISPLAY = 12` and is capped by card height
- Shrinks one scale step at a time until the result fits the card padding, with a floor of scale 2
- Text is right-aligned in the display area (clamped to left padding); error text is red

## Error Handling

| Error | Result |
|-------|--------|
| Division by zero (including `^` overflow / invalid math) | Error state, display `"Error"`, history entry `"Error"` (`ok=false`) |
| Invalid scientific input (`sqrt(-1)`, `ln(0)`, `1/0`, invalid factorial) | Error state, display `"Error"` |
| Entry magnitude overflow | Digit that would exceed ±9.999999999999999e15 is removed and ignored |
| Invalid/missing clipboard paste | Ignored (state unchanged); overlong clipboard (>127 bytes trimmed) ignored |
| Non-finite result in `%`, memory ops | `%` enters error state; memory ops ignore the update |

Error state is cleared by any new digit input, `AC`, `CE`, backspace, history recall, or a valid paste. While in error state, most operations are ignored; `COPY` copies `"Error"`. An equals press in error state does not push another history error entry.

## Drawing

`draw_calculator(lay, state, highlight, theme)` renders each frame:

1. Dark navy or light blue background depending on `theme`
2. Rounded, shadowed display card with `GOOSECALC` header, optional `M`, optional clock, and auto-shrunk display text
3. 41 active keypad buttons: rounded cards with category colors per theme, pressed highlight, and labels that auto-shrink to fit narrow keys
4. Pressed button highlighted for ~8 frames (~130 ms)
5. History overlay (if visible): dim background, rounded panel, title/CLR/close, scrollable rows with delete buttons, footer controls
6. Settings overlay (if visible): dim background, rounded panel, title/close, three setting buttons
7. Crash viewer (if showing): full-screen crash banner and log text

## Touch Handling

`goose_handle_pointer` / `goose_handle_touch` routing:
1. FBW mode (`g_game_mode == 2`): events go to `fbw_mobile_pointer`; exit request saves, stops BGM, restores orientation, and clears layout.
2. Crash viewer showing → dismiss crash and consume the tap.
3. Sudoku mode → mistake toast blocks input; difficulty/game-over dialogs only accept difficulty choices; board taps select cells; keypad taps enter digits/CLR/RST/EXIT and persist.
4. Settings overlay → close button or Sound/Haptics/Theme button (settings checked before overlay close hit rect if overlap is possible via `settings_button_at`), consume tap.
5. History overlay → close, clear, newer, older, per-row delete, or row recall (consume tap).
6. Calculator: hit-test buttons 0–40; if none, return silently. On a real hit: play feedback, test FBW cheat sequence then Sudoku cheat sequence, otherwise call `action_for(btn)` → `apply()`, normalize overlays, set pressed highlight, and update accessibility announcements.

Click/haptic feedback happens only after a real button/overlay hit; C no longer plays a click for every raw touch-down. Cheat detection runs before normal `apply()`, which is why the Sudoku code's final `=` opens Sudoku without evaluating the expression.

## Keyboard Input

- `CNFGEGLDriver.c` reports printable Unicode characters offset by `10000` (`10000 + unicode`) on key-down (and key-up mapped to `bDown = 0`) so printable characters do not collide with Android named keycodes (notably Unicode `'C' = 67` vs `KEYCODE_DEL = 67`).
- `main.c` `HandleKey` handles Android Back (`keycode 4`, key-down) via `goose_handle_back()`; if that returns `0`, the activity finishes. Key-up events are ignored (except Back), and named Android keycodes are normalized before calling `goose_handle_key`:
  - Enter (66/160) → `\n`, DEL (67) and FORWARD_DEL (112) → backspace `8`, Escape (111) → `27`, Space → `' '`
  - DPAD Up/Down → `1001` / `1002` (history newer/older)
  - Numpad 0–9, `/`, `*`, `-`, `+`, `.`,/`,`, Enter, `=` and KEYCODE_PLUS (144–161, 81) → their ASCII characters
- `goose_handle_key` behavior:
  - Crash viewer: dismiss and consume
  - Sudoku: difficulty keys `1`/`2`/`3` in dialog; `1`–`9` fill, `0`/Backspace/Delete clear, `Esc` exits to calculator (unless dialog blocks it)
  - Settings overlay: `1` sound, `2` haptics, `3` theme, `Esc` closes
  - History overlay: `Esc`/Backspace/Delete close, Up/Down (`1001`/`1002`) scroll newer/older
  - Calculator: digits, `.`/`,`, `+ - * /` (`x`/`X` also multiply), `^`, `=`/Enter, `%`, `!`, Backspace/Delete, `Esc`/`C`/`c` clear, `h`/`H` history, `s`/`S` settings
- Cheat sequences are only detected from on-screen button taps, not keyboard shortcuts.

## Modes & Cheat Codes

`g_game_mode`: `0` = calculator, `1` = Sudoku, `2` = Fractal Block World. Cheats are checked only in calculator mode; any mismatched button resets progress.

| Code | Button indices | Behavior |
|------|----------------|----------|
| Sudoku | `6 9 + 4 2 0 / 6 9 =` = `[6,2,15,4,9,12,3,6,2,14]` | Final `=` completes the sequence and enters mode 1 without evaluating. Resumes an in-progress saved puzzle; fresh app, solved board, game over, or picker state shows the difficulty picker |
| FBW | `1 0 + 1 6 9 = =` = `[8,12,15,8,6,2,14,14]` | First `=` runs normally (`10 + 169 = 179`); second `=` sets mode 2, locks sensor-landscape orientation, calls `fbw_mobile_enter()`, starts BGM, plays SFX |

The sequences reference button ids, not grid slots, so they stay valid after the 6×7 layout expansion.

## Sudoku Mode

* **State** (`SudokuGame` in `calc_layout.goose`): 81 values, fixed mask, solution, wrong mask, cursor, solved flag, `highlight_num`, difficulty, mistakes, `showing_difficulty`, `game_over`, `mistake_msg_timer` (frames). `game.difficulty` stores the selected difficulty; `sudoku_restart_puzzle` keeps it while clearing user entries and mistakes; `sudoku_select_cell` updates cursor/highlight.
* **Difficulties**: Easy 40 pre-filled cells, Medium 32, Hard 26. Puzzles are generated with an MRV + bitmask backtracking solver and unique-solution counting (`calc_state.goose` + `calc_layout.goose`), so every puzzle has a unique solution.
* **Shared layout**: `compute_sudoku_layout(w, h)` produces `SudokuLayout` (header, square board, 12 visual keypad buttons, dialog, 3 difficulty buttons, mistake panel). Portrait stacks header/board/keypad; landscape places the board left and keypad right. Touch handling uses the same layout's hit-test helpers (`sudoku_board_cell_at`, `sudoku_button_at`, `sudoku_difficulty_at`, `sudoku_slot_id`).
* **Controls**: tap a cell to select it and set highlight; number buttons 1–9 fill the cell (re-tapping the same digit in a cell is a no-op); `CLR` clears a wrong/user cell; `RST` restarts the current puzzle keeping the same clues/difficulty; `EXIT` returns to calculator. Button labels are remapped via `label_for_sudoku`. Keyboard digits/clear/Esc also work.
* **Mistakes**: a wrong number is marked in `wrong[]` (red), increments `mistakes`, and shows "You made a mistake!" for 60 frames (~1s at 60 FPS); taps are ignored while the toast is visible. At 3 mistakes the game enters `game_over` and the difficulty dialog reappears after the toast.
* **Persistence**: `<data_path>/sudoku.txt` stores a `GCSUDOKU1` text record: header line, 81 values, 81 fixed flags, 81 solution values, 81 wrong flags, cursor, solved flag, highlight number, difficulty index, mistakes, game_over, and showing_difficulty. Saved atomically after every board/keypad/difficulty mutation and on exit/back/suspend. `sudoku_load_into()` validates structure and ranges and leaves the destination untouched on failure; failed/missing load starts fresh with the difficulty picker. `mistake_msg_timer` is not persisted and resets to 0.
* **Drawing**: rounded header with title, difficulty badge, and 3 mistake pips; rounded board card with subtle box/cell shading; fixed clues white, correct user entries teal, wrong entries red; selected cell outlined in accent with peer row/column/box tint and matching-number highlight; solved banner shows "SOLVED!"; mistake/game-over/difficulty overlays are rounded cards.
* **Back key**: returns to calculator unless the difficulty/game-over dialog is showing (then it does nothing).

## Rotation & Lifecycle Handling

- `ensure_booted()` runs on the first exported call: reads previous crash log visibility, loads settings/history/Sudoku state, sets the initial accessibility description.
- On resume after rotation, `HandleResume()` calls `goose_force_resize()` which clears the cached layout. Next `goose_draw()` recomputes layout from the new screen dimensions; cached history scroll is clamped. Calculator and Sudoku support portrait/landscape (`android:screenOrientation="fullSensor"`); entering FBW requests sensor-landscape via JNI and exiting restores unspecified orientation.
- `goose_handle_suspend()` saves FBW state + pauses BGM when in FBW mode; otherwise persists calculator history, settings, and Sudoku state.
- `goose_handle_back()` closes settings/history overlays first; in FBW it opens pause/returns to play and saves; in Sudoku it saves and returns to calculator unless a dialog is showing; in crash view it clears the crash log; otherwise in calculator it persists and returns `0` so the activity finishes.
