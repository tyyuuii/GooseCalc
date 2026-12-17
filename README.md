# GooseCalc

A lightweight Android calculator written entirely in [Goose](https://github.com/aardappel/goose), with hidden game modes and background music.

[![Build APK](https://img.shields.io/github/actions/workflow/status/tyyuuii/GooseCalc/build.yml?label=Build%20APK)](https://github.com/tyyuuii/GooseCalc/actions/workflows/build.yml)
[![Latest Release](https://img.shields.io/github/v/release/tyyuuii/GooseCalc?label=Latest)](https://github.com/tyyuuii/GooseCalc/releases/latest)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT)

GooseCalc is an Android calculator built entirely in the Goose systems language, rendered with [rawdrawandroid](https://github.com/cnlohr/rawdrawandroid). It targets **Android 6+ (API 23)** and ships as a single **arm64-v8a** APK, signed v1+v2+v3.

---

## Features

### Calculator
* Responsive calculator UI with a 6×7 button grid (42 slots, 41 active keys): digits, `.`/`=`, `+ - * / ^`, `AC`/`CE`/`DEL`/`+/-`/`%`, memory (`MC`/`MR`/`M+`/`M-`), `COPY`/`PASTE`, `HIST`, `SET`, and scientific keys (`sqrt`, `x^2`, `1/x`, `n!`, `ln`, `log`, `sin`, `cos`, `tan`, `pi`, `e`)
* Portrait and landscape support — layout recomputes on resize (display card on the left and keypad on the right in landscape)
* Sequential (desk-calculator) arithmetic: `2 + 3 * 4 = 20`, not `14`; repeat `=` repeats the last operation
* Live expression display while typing (`10 + `); auto-shrinking display text so long values always fit
* Display card header with `GOOSECALC` branding, memory `M` indicator, and local wall clock when space permits
* Dark and light themes with rounded cards and auto-shrinking button labels
* Persistent calculation history (`10 + 20 = 30`), last 32 entries, newest first, with scrolling (`NEWER`/`OLDER`), clear, per-row delete, and tap-to-recall; stored bit-exactly across restarts
* Persistent settings overlay: Sound on/off, Haptics on/off, and Theme dark/light
* Android clipboard copy/paste, click and haptic feedback (gated by settings, real button hits only), and accessibility announcements
* On-screen and hardware keyboard support (digits, operators, Enter/Backspace/Escape, numpad, `C`/`H`/`S` shortcuts, Back)
* Native crash reporter (SIGSEGV, SIGABRT, SIGBUS, SIGFPE, SIGILL) writing a readable crash log to external storage when available (internal storage fallback) — no ADB required
* On-screen crash viewer on relaunch (note: any leftover `crash.log`, including a startup-only log from an OS-killed session, currently triggers the viewer — see [docs/crash-reporter.md](docs/crash-reporter.md))

### Sudoku Game Mode — `69 + 420 / 69 =`
Unlock a 9×9 Sudoku puzzle by entering the cheat code:
**`6 9 + 4 2 0 / 6 9 =`**

* The final `=` is consumed by cheat detection, so it opens the Sudoku mode (difficulty picker) directly rather than evaluating the expression
* Real puzzle generator with MRV/bitmask backtracking solver — every puzzle has a unique solution
* Three difficulties: Easy (40 cells), Medium (32 cells), Hard (26 cells); the current puzzle, progress, mistakes, and chosen difficulty persist across restarts and mode switches
* Tap cells to select; number buttons 1–9 to fill; `CLR` to clear; `RST` restarts the current puzzle; `EXIT` to return; keyboard digits/clear/Esc are also supported
* Entering the cheat code resumes an in-progress saved puzzle; a fresh, solved, or game-over board shows the difficulty picker
* Wrong numbers shown in **red**, correct entries in **teal**, fixed clues in **white**
* Selecting a cell highlights its row, column, 3×3 box, and matching numbers
* Header shows difficulty and three mistake pips; 3 mistakes ends the game and returns to the difficulty dialog
* "You made a mistake!" toast auto-dismisses after ~1 second and blocks input while visible
* Responsive layout — portrait stacks header/board/keypad; landscape places the board left and keypad right

### Fractal Block World (Xar) — `1 0 + 1 6 9 = =`
Unlock a full 6-DOF recursive voxel adventure by entering:
**`1 0 + 1 6 9 = =`** (press `=` twice)

* OpenGL ES 2.0 hardware renderer (GLSL ES 1.00 shaders) with VBO chunk meshing
* Recursive fractal world — Layer 0 (1×) plus five parent layers (16×, 256×, 4096×, 65,536×, 1,048,576×)
* Animated concentric fractal portals with glowing cores
* Multi-touch mobile controls for landscape orientation
* Left flight stick + right free-look zone
* Combat: FIRE, ALT, USE/F, SHRINK, GROW, TELEKINESIS, MARK
* 10-weapon strip (Plasma → Dark Hole / Quasar Drive)
* Entities & FX: rotating portal rings, voxel monsters, projectiles, railgun beams, explosions, starfield sky dome
* Pause menu: Resume, Classic/Genesis mode, game/mutator toggles (Icarus perma-death, shrink-any, chunk grid, 2X MOBS, NO SNGL, INF MRK), LOD options and LOD/view-distance sliders, Edit Controls, Restart Run, Reset Save, and Exit (the victory modal also offers Exit to Calculator)
* Improved map rendering and navigation
* Background music system (minimp3 decoder + embedded BGM)
* UI editor for FBW touch-control layout customization
* FBW save/load system (`fbw_save.bin`, checksummed, atomic write, autosave)

> Calculator history, settings, and Sudoku state are saved in the app data directory; the FBW UI editor and `fbw_save.bin` save system exist only in Fractal Block World mode.

---

## Cheat Codes

| Code | Mode | Notes |
|------|------|-------|
| `6 9 + 4 2 0 / 6 9 =` | Sudoku | Final `=` is consumed by cheat detection and enters Sudoku (resumes an in-progress puzzle, or opens the difficulty picker when fresh/solved/game-over); the expression is not evaluated and nothing is added to history |
| `1 0 + 1 6 9 = =` | Fractal Block World | First `=` evaluates `10 + 169` normally; second `=` launches FBW in landscape |

Cheat detection only runs in calculator mode; a mismatched button resets progress.

---

## Architecture

The project follows a strict, finite structure:

### Goose Files (13)
```
calc_main.goose     →  root module; only file exporting Goose symbols to C; mode dispatch, overlays, touch/key handling
├── calc_bridge.goose   →  calculator FFI bridge: drawing/text/screen/crash/clipboard/haptic/a11y/wall-clock wrappers
├── calc_draw.goose     →  all 2D drawing (themed calculator, history, settings, crash screen, Sudoku)
├── calc_dispatch.goose →  Action enum + button tables + apply() + history entry builder
├── calc_state.goose    →  CalcState machine + evaluate() (sequential ops, memory, sci, %, repeat =) + Sudoku solver/validation
├── calc_format.goose   →  f64 → string (fixed-point + scientific notation)
├── calc_history.goose  →  ring buffer of "left op right = result" entries + exact-value history.txt persistence
├── calc_storage.goose  →  settings.txt + Sudoku GCSUDOKU1 save/load persistence
├── calc_layout.goose   →  constants + Rect/Layout/UIState + overlay geometry + SudokuGame struct + generator
├── calc_hit.goose      →  pure hit-testing against Layout (buttons, history, settings)
├── fbw_core.goose      →  Fractal Block World simulation: voxel world, fractal logic, entities, weapons, economy
├── fbw_mobile.goose    →  FBW controls, HUD/modals, UI editor, save/load, GL sync, frame driver
└── fbw_bridge.goose    →  FBW FFI bridge (time, audio, orientation, GL calls, save stream)
```

### Fractal Block World Rendering
```
fbw_gl.c      →  OpenGL ES 2.0 renderer (GLSL ES 1.00 shaders), VBO chunk meshing, AO, lighting, LOD
fbw_gl.h      →  GL renderer header
fbw_bgm_data.h → embedded BGM track
minimp3.h     →  embedded MP3 decoder
```

### C Files
```
main.c      →  Android NativeActivity glue + event loop + key/pointer bridge
              + crash reporter init + C/JNI shims (drawing, clipboard, haptic, a11y, wall clock)
              + OpenSL ES SFX + music init + save/load IO
crash.c/h   →  signal handler writing crash.log to external storage (internal fallback)
calc_main.c/h → generated by the Goose compiler from src/calc_main.goose (do not edit)
```

### Design Principles
* **Two FFI boundaries.** `calc_bridge.goose` and `fbw_bridge.goose` are the only modules importing `ffi`.
* **Integer-only FFI.** No floats, slices, or structs cross the Goose↔C boundary — eliminates ARM64 float/aggregate ABI hazards (positions in milli-units, angles in milliradians, packed quads as `u32`).
* **Exported symbols only in `calc_main.goose`.** `goose_handle_pointer`, `goose_handle_touch`, `goose_draw`, `goose_handle_back`, `goose_handle_key`, `goose_force_resize`, `goose_handle_suspend`, and `goose_is_fbw` are the explicit exports (`goose_init`/`goose_exit` are generated by the Goose compiler).
* **Goose formatting.** Calculator Goose sources are kept in standard `goose format` layout (`goose format --check src/calc_*.goose`).
* **Crash reporter first.** `main.c` installs signal handlers before `goose_init()` and writes to `externalDataPath` (file-manager visible) with an internal fallback.

See [docs/architecture.md](docs/architecture.md) for the full module map and data flow, and [FBW_XAR_1TO1_CHANGELOG.md](FBW_XAR_1TO1_CHANGELOG.md) for the Fractal Block World port details.

---

## Build

GooseCalc targets **arm64-v8a (64-bit) only**.

```bash
make \
  NDK=/path/to/ndk \
  BUILD_TOOLS=/path/to/build-tools \
  OS_NAME=linux-x86_64 \
  CC_ARM64=/path/to/aarch64-linux-android-clang \
  ANDROID_JAR=/path/to/android-29/android.jar \
  ANDROID_HOME=/path/to/sdk \
  ANDROIDVERSION=29 \
  ANDROIDTARGET=29 \
  MINSDKVERSION=23 \
  CFLAGS_ARM64="-target aarch64-linux-android29"
```

This produces `goosecalc.apk`. The build requires:
* The Goose compiler (`goose`; CI pins `v2026.4`)
* Android NDK (API 29+)
* Android SDK build-tools (`aapt`, `zipalign`, `apksigner`)
* `envsubst` (gettext) and a Java runtime (`keytool`) for signing

### Example (Termux)
```bash
make NDK=/data/data/com.termux/files/usr \
  BUILD_TOOLS=/data/data/com.termux/files/usr/bin \
  OS_NAME=linux-x86_64 \
  CC_ARM64=/data/data/com.termux/files/usr/bin/aarch64-linux-android-clang \
  ANDROID_JAR=~/Android/Sdk/platforms/android-29/android.jar \
  ANDROID_HOME=~/Android/Sdk \
  ANDROIDVERSION=29 ANDROIDTARGET=29 MINSDKVERSION=23 \
  CFLAGS_ARM64="-target aarch64-linux-android29"
```

CI builds and releases the APK on every version tag via GitHub Actions. APK signing uses `my-release-key.keystore`; in CI, provide the `KEYSTORE_BASE64` secret (plus `KEYSTORE_PASSWORD` / `KEY_ALIAS` if they differ from the defaults `password` / `standkey`) to keep a stable signature across releases — see [docs/build.md](docs/build.md).

---

## Install

Install the APK on an Android 6+ device:

```bash
adb install -r goosecalc.apk
```

Or transfer the APK via file manager and tap to install (enable "Install unknown apps" for your file manager first).

Crash logs appear at:

```
/storage/emulated/0/Android/data/com.goosecalc.app/files/crash.log
```

FBW saves are written to the app-private internal data directory (`fbw_save.bin`). Calculator history (`history.txt`), settings (`settings.txt`), and Sudoku state (`sudoku.txt`) are stored in the app data directory alongside `crash.log` (`/storage/emulated/0/Android/data/com.goosecalc.app/files/` when external storage is available).

---

## Releases

| Version | Highlights | APK |
|---------|-----------|-----|
| v0.4.9 | Calculator UI redesign and Sudoku mode improvements | [Download](https://github.com/tyyuuii/GooseCalc/releases/tag/v0.4.9) |
| v0.4.8 | Fractal Block World content round (biomes, entities, lights, SFX) | [Download](https://github.com/tyyuuii/GooseCalc/releases/tag/v0.4.8) |
| v0.4.7 | Reverted FBW transition cinematics | [Download](https://github.com/tyyuuii/GooseCalc/releases/tag/v0.4.7) |
| v0.4.6 | FBW transition cinematics (reverted in v0.4.7) | [Download](https://github.com/tyyuuii/GooseCalc/releases/tag/v0.4.6) |
| v0.4.5 | FBW core improvements | [Download](https://github.com/tyyuuii/GooseCalc/releases/tag/v0.4.5) |
| v0.4.4 | FBW GL UV fixes and core improvements | [Download](https://github.com/tyyuuii/GooseCalc/releases/tag/v0.4.4) |
| v0.4.3 | FBW core, GL renderer, main and mobile improvements | [Download](https://github.com/tyyuuii/GooseCalc/releases/tag/v0.4.3) |
| v0.4.2 | Background music (minimp3 + embedded BGM) | [Download](https://github.com/tyyuuii/GooseCalc/releases/tag/v0.4.2) |
| v0.4.1 | UI editor, save system, improved map | [Download](https://github.com/tyyuuii/GooseCalc/releases/tag/v0.4.1) |
| v0.4.0 | Fractal Block World map improvements | [Download](https://github.com/tyyuuii/GooseCalc/releases/tag/v0.4.0) |
| v0.3.x | Fractal Block World core, LOD, generation | [Releases](https://github.com/tyyuuii/GooseCalc/releases) |
| v0.2.6 | Sudoku game mode, cheat code `69 + 420 / 69 =` | [Download](https://github.com/tyyuuii/GooseCalc/releases/tag/v0.2.6) |

Full release history: https://github.com/tyyuuii/GooseCalc/releases

---

## License

MIT
