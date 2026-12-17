# Installation & Usage

## Installing on Device

### Prerequisites on Android Device

* **Android 6+ (API 23 or newer)**, **arm64-v8a** device
* **Enable "Install unknown apps"** for your file manager:
  - Settings → Apps → [Your File Manager] → Install unknown apps → **Allow from this source**
* **Disable Play Protect** (temporarily, if needed):
  - Play Store → Profile → Play Protect → Settings → "Scan apps with Play Protect" → OFF

### Installation Steps

1. Obtain `goosecalc.apk` (from a GitHub release or by building locally) and transfer it to device storage.
2. Open your file manager and navigate to the APK.
3. Tap the APK to install.
4. If prompted, confirm "Install anyway".

You can also install via ADB:
```bash
adb install -r goosecalc.apk
```

### Upgrading

⚠️ **Critical:** The same signing keystore must be used. If you previously installed a version signed with a different key, you must **uninstall first**:
- Settings → Apps → GooseCalc → **Uninstall for all users**

Then install the new APK.

### First Launch

1. Tap the GooseCalc icon.
2. Calculator appears with `0` display.
3. Tap buttons to calculate.
4. Tap "HIST" to open history (newest first; scroll with `NEWER`/`OLDER`, tap a row to recall, `x` to delete, `CLR` to clear, `X` to close).
5. Tap "AC" to clear everything or "CE" to clear just the current entry; tap "SET" for sound/haptics/theme options.

## Hidden Modes

| Code | Mode | Notes |
|------|------|-------|
| `6 9 + 4 2 0 / 6 9 =` | Sudoku | Final `=` is consumed by cheat detection and enters Sudoku (resumes an in-progress puzzle or opens the difficulty picker when fresh/solved/game-over); the expression is not evaluated |
| `1 0 + 1 6 9 = =` | Fractal Block World | First `=` evaluates `10 + 169 = 179`; second `=` launches FBW in landscape |

Cheat codes only work in calculator mode; a mismatched button resets progress. Sudoku exits via the on-screen `EXIT` button or Back (when no dialog is showing). FBW exits via the pause menu "Exit" option or its back-key pause flow; exiting saves and restores calculator orientation.

## Troubleshooting

| Error | Cause | Fix |
|-------|-------|-----|
| "App not installed" | Signature conflict with existing install | Uninstall existing GooseCalc first, or use the same keystore |
| "App not installed" | Play Protect blocking | Disable Play Protect temporarily |
| "Parse error" | Corrupt APK download or wrong architecture | Re-download the arm64-v8a release APK |
| App crashes on launch | Missing native symbols / bad linkage | Rebuild with correct keystore and symbols; check with `adb logcat` |
| Black screen | Window not ready | Wait, or rotate device to trigger resize |
| Crash viewer shows after force-stop | Previous `crash.log` has only the startup marker (known limitation) | Tap anywhere or Back to dismiss; see [crash-reporter.md](crash-reporter.md) |

## Crash Log & Save Data

Crash logs are written to:

- **File Manager path (primary):** `Android/data/com.goosecalc.app/files/crash.log` (when external storage path is available)
- **Internal path (fallback):** app-private data directory `crash.log`

On next launch, the crash viewer shows the previous log; tap anywhere or press Back to dismiss. The log is deleted on clean exit.

Calculator and Sudoku persistence lives next to `crash.log` in the app data directory (`externalDataPath` when available, else `internalDataPath`), written atomically:

- **`history.txt`** — last 32 history entries with exact f64 values
- **`settings.txt`** — sound, haptics, and theme preferences
- **`sudoku.txt`** — current Sudoku board, progress, mistakes, and difficulty (`GCSUDOKU1` format)

Fractal Block World save data is stored separately:

- **FBW save:** app-private `files/fbw_save.bin` (`internalDataPath`, external fallback), checksummed and written atomically.

## Usage Examples

| Operation | Key Sequence | Display |
|-----------|--------------|---------|
| 2 + 3 | `2`, `+`, `3`, `=` | `5` |
| 10 / 0 | `1`, `0`, `/`, `0`, `=` | `Error` |
| 2 + 3 * 4 | `2`, `+`, `3`, `*`, `4`, `=` | `20` |
| Repeat equals | `2`, `+`, `3`, `=`, `=` | `5`, then `8` |
| 200 + 10% | `2`, `0`, `0`, `+`, `1`, `0`, `%`, `=` | `220` |
| 3.14 + 2 | `3`, `.`, `1`, `4`, `+`, `2`, `=` | `5.14` |
| Memory | `5`, `M+`, `AC`, `MR` | `5` (memory survives `AC`) |
| View history | `HIST` | History panel |
| Close history | Tap `X` (or Back) | Back to calculator |
| Open settings | `SET` (or keyboard `S`) | Settings panel |
| Sudoku | `6 9 + 4 2 0 / 6 9 =` | Resumes puzzle or shows difficulty picker → 9×9 board |
| Fractal Block World | `1 0 + 1 6 9 = =` | Landscape FBW title/play view |

## Rotation

Calculator and Sudoku support landscape and portrait via `android:screenOrientation="fullSensor"`; layout auto-recomputes on rotation (`goose_force_resize`). Entering Fractal Block World requests sensor-landscape via JNI and restores unspecified orientation on exit.
