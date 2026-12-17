# Calculator Logic

GooseCalc implements a desk-calculator (chained operation) state machine with expression display, history, and number formatting. The same app also hosts the Sudoku mode and Fractal Block World mode (see below and [architecture.md](architecture.md)).

## State Machine

### CalcState Struct

| Field | Type | Description |
|-------|------|-------------|
| `display` | `f64` | Current display value |
| `accumulator` | `f64` | Left operand for pending operation |
| `pending_op` | `Op` | Waiting operator (`None`, `Add`, `Sub`, `Mul`, `Div`) |
| `just_evaluated` | `bool` | True after `=` was pressed |
| `error` | `bool` | True if in error state (e.g. divide by zero) |
| `decimal_mode` | `bool` | True while entering fractional digits |
| `decimal_digits` | `u32` | Count of decimal digits entered |
| `starting_new_number` | `bool` | Next digit starts a fresh number |
| `expr_left` | `f64` | Left operand for expression display |
| `expr_op` | `Op` | Operator for expression display |
| `has_expr` | `bool` | True if waiting for second operand |

## Operation Semantics

**Chained (desk-calculator) evaluation:** Operations are applied left-to-right as they are entered.

```
2 + 3 * 4 = 20   (not 14)
   └─ 2+3=5, then 5*4=20
```

### Operator Replacement

If an operator is pressed while `starting_new_number` is true (no digits entered yet), the operator is swapped without evaluation:

```
2 + * 3  →  2 * 3 = 6
```

### Digit Input

| Condition | Behavior |
|-----------|----------|
| Error state | Clear first |
| Just evaluated | Start new number (display = 0, clear expression state) |
| Starting new number | Start new number (display = 0) |
| Decimal mode | Add digit / divisor^position |
| Normal | `display = display * 10 + digit` |

Overflow guard: once `display` already exceeds ±9.999999999999999e15, further digits are ignored. The check happens before appending, so the digit that crosses the threshold is still applied and values are **not** clamped.

### Decimal Input

- Enters decimal mode, resets digit counter
- If starting new number, starts from 0
- If just evaluated, resets `display`, `just_evaluated`, expression state (`has_expr`/`expr_op`), and decimal state (`accumulator`/`pending_op` are left as-is)

### Equals (`=`)

In `calc_dispatch.goose` (`apply`):
1. Snapshot `has_expr`, `expr_left`, `expr_op`, and `display` (before `evaluate()` clears them)
2. Call `evaluate()` → applies pending operation
3. If OK: push history entry `"left op right = result"` (or just the number string if no pending expression)
4. If error: push `"Error"` with `ok = false`
5. `evaluate()` sets `just_evaluated = true` and clears expression state on both success and failure (it returns early only if already in error state)

### Clear (`C`)

Resets all state to initial values.

## Expression Display

The display shows different content depending on state:

| State | Display Shows |
|-------|---------------|
| Error | `"Error"` |
| `has_expr && expr_op != None && starting_new_number` | `"left op "` (e.g. `"10 + "`) |
| Otherwise | Current `display` value |

This shows the pending expression while waiting for the second operand, then switches to the operand being typed.

## History

### HistoryEntry Struct

| Field | Type | Description |
|-------|------|-------------|
| `text` | `u8[128]` | Full expression string (e.g. `"10 + 10 = 20"`) |
| `ok` | `bool` | True if calculation succeeded |

### History Ring Buffer

- Capacity: 32 entries
- `history_push()`: writes at `(head + count) % 32`
- When full: advances `head` (overwrites oldest)
- `history_save()` / `history_load()`: stubbed (`history_save` is a no-op returning true; `history_load` returns a fresh empty history) — **history is session-only**

### History Panel UI

- Centered floating panel (80% width, 80% height)
- Close button ("X") at top-right of panel
- List shows the newest entries first (walks backwards from `(head + count - 1) % 32`)
- Draws as many rows as fit the panel height; there is **no scrolling** for older entries
- Empty state shows "(empty)"
- Each entry: white text for ok entries, error entries show "Error"
- Touch only handles the close button (taps elsewhere inside/outside the panel are ignored)

## Button Layout

4 columns × 5 rows = 20 grid slots (18 active buttons + 2 empty slots), laid out row-major:

| Col 0 | Col 1 | Col 2 | Col 3 |
|-------|-------|-------|-------|
| 7 | 8 | 9 | / |
| 4 | 5 | 6 | * |
| 1 | 2 | 3 | - |
| 0 | . | = | + |
| C | HIST | (empty) | (empty) |

Button indices 0-19 map to:
```
0→7, 1→8, 2→9, 3→/,
4→4, 5→5, 6→6, 7→*,
8→1, 9→2, 10→3, 11→-,
12→0, 13→., 14→=, 15→+,
16→C, 17→HIST, 18-19→None
```

## Number Formatting

### format_number(v)

Routes to the appropriate formatter:

1. **NaN** → `"Error"`
2. **+Inf** → `"Infinity"`, **-Inf** → `"-Infinity"`
3. **\|v\| >= 1e16** → `format_sci(v)`
4. **0 < \|v\| < 1e-9** → `format_sci(v)` (avoids truncation to zero/garbage)
5. **1e-9 <= \|v\| < 1e-4** → `format_dec(v)` (fixed-point, no sci notation)
6. **Otherwise** → `format_dec(v)`

### format_dec(v) — Fixed Point

- Single rounding step: `r = round(v * 10^frac_digits)`
- Integer part from `r / 10^frac_digits`
- Fraction part from `r % 10^frac_digits`, trailing zeros trimmed
- Max 16 characters total (including sign and decimal point)
- Fraction digit budget: 16 minus sign minus integer digits minus decimal point, capped at 15
- No repeated multiply/subtract (avoids `1.19999999999` artifacts)

### format_sci(v) — Scientific Notation

- Format: `"1.234567e+20"` or `"-9.876543e-15"`
- Mantissa normalized to `[1, 10)` via pure f64 math
- 6 fraction digits, exponent up to 3 digits
- Max 16 characters

## Display Auto-Shrink

When the number is too wide for the display area:
- Start at `SCALE_DISPLAY = 6`
- Decrease scale until text fits between padding (floor at scale 2)
- Text is right-aligned in the display area (clamped to left padding)

## Error Handling

| Error | Result |
|-------|--------|
| Division by zero | Error state, display `"Error"`, history entry `"Error"` (`ok=false`) |
| Overflow | Digit ignored once `display` already exceeds ±9.999999999999999e15; the crossing digit is applied and values are not clamped |
| Invalid operation | Error state |

Error state is cleared by any new digit input or `C`.

## Drawing

`draw_calculator()` renders each frame:

1. Dark gray background (`0x101010FF`)
2. Black display area (top 20% of screen)
3. White display text (right-aligned, auto-scaled)
4. 20 buttons: dark gray fill (`0x404040FF`), white top/left edges (3D bevel), centered labels
5. Pressed button: lighter gray (`0x808080FF`) flash for ~8 frames (~130ms)
6. History panel overlay (if visible): semi-transparent black background, centered panel, close button, entry list

## Touch Handling

`goose_handle_touch(x, y, bDown)` routing (per pointer-down):
1. First, if `g_game_mode == 2` (FBW), events go to `fbw_mobile_pointer` (multi-touch via `goose_handle_pointer` too).
2. If crash viewer is showing → dismiss crash, return.
3. If history panel showing → close button closes it; taps elsewhere are ignored.
4. If `g_game_mode == 1` (Sudoku) → Sudoku dialog/board/button handling.
5. Calculator: hit-test buttons → check FBW cheat sequence → check Sudoku cheat sequence → `action_for()` → `apply()` → set pressed highlight (flash = 8 frames).

Cheat detection runs before normal `apply()`, which is why the Sudoku code's final `=` opens Sudoku without evaluating the expression.

## Modes & Cheat Codes

`g_game_mode`: `0` = calculator, `1` = Sudoku, `2` = Fractal Block World. Cheats are checked only in calculator mode; any mismatched button resets progress.

| Code | Button indices | Behavior |
|------|----------------|----------|
| Sudoku | `6 9 + 4 2 0 / 6 9 =` = `[6,2,15,4,9,12,3,6,2,14]` | Final `=` completes the sequence and enters mode 1 with the difficulty dialog; expression is not evaluated |
| FBW | `1 0 + 1 6 9 = =` = `[8,12,15,8,6,2,14,14]` | First `=` runs normally (`10 + 169 = 179`); second `=` sets mode 2, locks sensor-landscape orientation, calls `fbw_mobile_enter()`, starts BGM |

## Sudoku Mode

* **State** (`SudokuGame` in `calc_layout.goose`): 81 values, fixed mask, solution, wrong mask, cursor, solved flag, `highlight_num`, difficulty, mistakes, `showing_difficulty`, `game_over`, `mistake_msg_timer` (frames). `game.difficulty` stores the selected difficulty; `sudoku_restart_puzzle` keeps it while clearing user entries and mistakes; `sudoku_select_cell` updates cursor/highlight.
* **Difficulties**: Easy 40 pre-filled cells, Medium 32, Hard 26. Puzzles are generated with an MRV + bitmask backtracking solver and unique-solution counting (`calc_state.goose` + `calc_layout.goose`), so every puzzle has a unique solution.
* **Shared layout**: `compute_sudoku_layout(w, h)` produces `SudokuLayout` (header, square board, 12 visual keypad buttons, dialog, 3 difficulty buttons, mistake panel). Portrait stacks header/board/keypad; landscape places the board left and keypad right. Touch handling uses the same layout's hit-test helpers (`sudoku_board_cell_at`, `sudoku_button_at`, `sudoku_difficulty_at`, `sudoku_slot_id`).
* **Controls**: tap a cell to select it and set highlight; number buttons 1–9 fill the cell (re-tapping the same digit in a cell is a no-op); `CLR` clears a wrong/user cell; `RST` restarts the current puzzle keeping the same clues/difficulty; `EXIT` returns to calculator. Button labels are remapped via `label_for_sudoku`.
* **Mistakes**: a wrong number is marked in `wrong[]` (red), increments `mistakes`, and shows "You made a mistake!" for 60 frames (~1s at 60 FPS); taps are ignored while the toast is visible. At 3 mistakes the game enters `game_over` and the difficulty dialog reappears after the toast.
* **Drawing**: round header with title, difficulty badge, and 3 mistake pips; rounded board card with subtle box/cell shading; fixed clues white, correct user entries teal, wrong entries red; selected cell outlined in accent with peer row/column/box tint and matching-number highlight; solved banner shows "SOLVED!"; mistake/game-over/difficulty overlays are rounded cards.
* **Back key**: returns to calculator unless the difficulty/game-over dialog is showing.

## Rotation Handling

On resume after rotation, `HandleResume()` calls `goose_force_resize()` which resets layout to empty. Next `goose_draw()` recomputes layout from the new screen dimensions. Calculator and Sudoku support portrait/landscape (`android:screenOrientation="fullSensor"`); entering FBW requests sensor-landscape via JNI and exiting restores unspecified orientation.
