# Crash Reporter

GooseCalc includes a native crash reporter that captures signals, writes diagnostic logs to device storage, and displays an on-screen crash viewer on the next launch — all without requiring ADB.

## Overview

| Feature | Implementation |
|---------|---------------|
| Captured signals | `SIGSEGV`, `SIGABRT`, `SIGBUS`, `SIGFPE`, `SIGILL` |
| Log format | Text: signal name, fault address, PC, LR, SP (hex) |
| Log location (primary) | `externalDataPath/crash.log` when `externalDataPath` is available (file manager visible) |
| Log location (fallback) | `internalDataPath/crash.log` (used when `externalDataPath` is null/empty) |
| On-screen viewer | Full-screen crash overlay with red banner, log text, and a "Dismiss" button |
| Clean shutdown | Log file deleted via `crash_clear()` on normal exit to prevent false positives |

## Architecture

### crash.c / crash.h

```
crash_reporter_init(dir)     → opens crash.log (O_TRUNC), writes startup marker, installs signal handlers
handler(sig, info, context)  → writes signal/fault/pc/lr/sp to log fd, restores default handler, re-raises
crash_clear()                → unlinks crash.log on clean exit
crash_read(out, cap)         → utility to read the log into a caller buffer (not used by main.c)
```

### Signal Handler

On crash, the handler writes:
```
signal: SIGSEGV
fault: 0x0000000000000000
pc:    0x0000007f8a123456
lr:    0x0000007f8a123400
sp:    0x0000007fffd00000
```
Then sets the signal to `SIG_DFL` and re-raises it so Android terminates the process normally. It uses only async-signal-safe operations (bounded local length scan + `write`).

### Startup / Shutdown Markers

- **Startup marker**: `=== goosecalc startup ===\npath: <dir>\n` is written on every launch when the log is opened.
- **Clean shutdown**: `main.c` calls `crash_clear()` before `goose_exit()`, which unlinks `crash.log`.

### Startup Detection (actual behavior)

`main.c` startup sequence:

1. Choose `g_data_path`: `externalDataPath` if non-empty, otherwise `internalDataPath`.
2. Read the previous `<g_data_path>/crash.log` into the 4096-byte `g_crash_text` buffer; if the file has any bytes (`n > 0`), set `g_crash_len = n`.
3. Call `crash_reporter_init(g_data_path)` — this truncates `crash.log` and writes the new session's startup marker, then installs handlers.
4. Call `goose_init()`; on first event/draw `calc_main.goose` runs `ensure_booted()`, which sets `g_show_crash = crash_len() > 0`.

**Known limitation:** the startup check currently treats *any* non-empty previous log as a crash, including a log containing only the startup marker left behind when Android kills the process (or the user force-stops it) rather than a signal crash. Such a session shows the crash viewer on next launch even though no signal was recorded. Filtering on the presence of `signal:` in the log would fix this but is not implemented yet.

### Flow

```
App Launch
    │
    ▼
Read previous crash.log (before truncation)
    │
    ├── File has any content
    │   └─► g_crash_len > 0 → g_show_crash = true → crash viewer shown
    │
    └── File missing/empty → normal start
    │
    ▼
crash_reporter_init() truncates log, writes startup marker, installs handlers
    │
    ▼
[App runs...]
    │
    ├── Normal exit (back button / destroy)
    │   └─► crash_clear() unlinks crash.log; goose_exit()
    │
    └─► Crash (signal handler fires)
        └─► Appends fault info, re-raises signal, process dies
        │
        ▼
Next launch: crash viewer shows previous log text; any tap or Back dismisses
```

## Crash Viewer UI

When `g_show_crash` is true, `draw_crash()` renders a black background, a red top banner (`CRASH DETECTED`), up to 511 bytes of the captured log text (scale 2), and a red "Dismiss" button at the bottom center. `goose_draw()` returns after drawing the viewer.

- **Any touch / pointer down**: `goose_handle_touch` calls the Goose wrapper `crash_clear()` (which invokes C `clear_crash()`) and sets `g_show_crash = false`, returning to the app.
- **Back button**: also dismisses the banner (`goose_handle_back()`).
- `clear_crash()` in `main.c` clears only the in-memory banner buffer; it does **not** unlink the active log file, so a crash later in the same session is still recorded. Log deletion happens only via the C `crash_clear()` function in `crash.c` on clean exit.

## Log Paths

| Priority | Path | Accessible via File Manager |
|----------|------|------------------------------|
| Primary | `<externalDataPath>/crash.log` (if external path available) | ✅ Yes |
| Fallback | `<internalDataPath>/crash.log` (when external path unavailable) | ❌ No (app-private) |

On typical Android 10+ devices:
- External: `Android/data/com.goosecalc.app/files/crash.log`
- Internal: app-private data directory

Note: the FBW save file is stored separately in `internalDataPath/fbw_save.bin` (fallback `g_data_path`) and is unrelated to `crash.log`.

## Goose Integration

`calc_bridge.goose` bridges crash functions:
- `crash_text()` → `get_crash_text()` (C pointer → `ffi::cstr`)
- `crash_len()` → `get_crash_len()` (int)
- `crash_clear()` → `clear_crash()` (clears in-memory banner text only)

`calc_main.goose`:
- `ensure_booted()`: sets `g_show_crash = crash_len() > 0` once at startup
- `goose_draw()`: if `g_show_crash`, draws `draw_crash()` and returns
- `goose_handle_touch()`: if crash viewer showing, clears it and returns
- `goose_handle_back()`: if crash viewer showing, clears it and returns

## C Integration

`main.c` exposes (default visibility):
- `get_data_path()` → returns `g_data_path` (`externalDataPath` or `internalDataPath`)
- `get_crash_text()` → pointer to the 4096-byte crash log buffer
- `get_crash_len()` → length of the captured log
- `clear_crash()` → zeroes the in-memory crash buffer/banner state

## Testing

To test the crash reporter:
1. Install and launch the app normally.
2. Trigger a real signal crash (e.g. `adb shell run-as com.goosecalc.app kill -SEGV <pid>`, or a native fault) so the handler writes `signal:`/`fault:`/`pc:`/`lr:`/`sp:`.
3. Relaunch — the crash viewer should show the log text.
4. Tap "Dismiss" (or press Back) — the viewer clears.
5. Check `crash.log` in a file manager at `Android/data/com.goosecalc.app/files/` (if external storage path is available).
6. Note: force-killing the app without clean exit leaves only the startup marker and currently still shows the crash viewer on relaunch (known limitation above).
