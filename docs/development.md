# Development Guide

## Building from Source

```bash
cd /data/data/com.termux/files/home/GooseCalc

make \
  ANDROID_SDK_ROOT=~/Android/Sdk \
  ANDROID_HOME=~/Android/Sdk \
  ANDROID_NDK_HOME=/data/data/com.termux/files/usr \
  NDK=/data/data/com.termux/files/usr \
  BUILD_TOOLS=/data/data/com.termux/files/usr/bin \
  OS_NAME=linux-x86_64 \
  CC_ARM64=/data/data/com.termux/files/usr/bin/aarch64-linux-android-clang \
  ANDROIDVERSION=29 \
  ANDROIDTARGET=29 \
  MINSDKVERSION=23 \
  CFLAGS_ARM64="-target aarch64-linux-android29"
```

Typecheck Goose sources (always target the root module) and keep calculator Goose sources formatted:

```bash
goose format src/calc_*.goose
goose format --check src/calc_*.goose
goose check src/calc_main.goose
```

## Headless FBW Visual Preview (Termux)

To inspect Fractal Block World rendering without opening the Android UI, build
and run the headless EGL preview tool (uses the real GPU, `fbw_gl.c`, and the
real Goose FBW modules; see [tools/fbw_preview/README.md](../tools/fbw_preview/README.md)):

```bash
tools/fbw_preview/fbw_preview.sh --out fbw_preview_out/play.png --frames 12
tools/fbw_preview/fbw_preview.sh --script tools/fbw_preview/scenarios/tour.txt
python3 tools/fbw_preview/contact_sheet.py fbw_preview_out/tour_sheet.png \
  fbw_preview_out/tour_play.png fbw_preview_out/tour_pause.png \
  fbw_preview_out/tour_pose.png fbw_preview_out/tour_editor.png \
  fbw_preview_out/tour_info4.png
```

Screenshots are deterministic (mock clock) and can be loaded with `--load
save.bin`; scenario scripts support taps/drags, pose changes, screen ids, and
multiple captures. Outputs under `fbw_preview_out/` are gitignored.

## Adding a New Goose Module

1. Create `src/calc_*.goose` (or `src/fbw_*.goose`).
2. Import it from `src/calc_main.goose` (or the owning FBW module).
3. Follow these rules:
   - **Only `calc_bridge.goose` and `fbw_bridge.goose` import `ffi`.**
   - **Only `calc_main.goose` exports functions to C** (`export fn`).
   - Keep the import graph acyclic.
   - Use integer-only types (`i32`/`u32`, fixed-point units, packed quads) for anything crossing the FFI boundary.
   - Never hand-edit `calc_main.c` / `calc_main.h`; the Makefile regenerates them from `src/calc_main.goose`.
4. Note: `calc_layout.goose` and `calc_state.goose` reference helpers in each other (RNG/Sudoku solver), so check the whole program via `src/calc_main.goose`.

## Modifying the Build

The root `Makefile` includes `rawdrawandroid/Makefile` and adds the Goose compilation + link-override rules. `SRC := main.c crash.c fbw_gl.c`.

### Changing the APK name
Edit `APPNAME` in `Makefile` (or pass `APPNAME=...` on the make command line) and check `AndroidManifest.xml.template` / `Sources/res/values/strings.xml`.

### Changing the package name
Edit `PACKAGENAME?=com.goosecalc.app` in `Makefile` (or pass `PACKAGENAME=...`).

### Changing target SDK
Edit `ANDROIDVERSION` / `ANDROIDTARGET` in `Makefile` or pass via make variables/environment.

### Changing minimum SDK
Edit `MINSDKVERSION` in `Makefile` or pass via make variable/environment. Defaults to `23` (Android 6). The compile target (`ANDROIDVERSION`) can stay at `29` (Android 10) — `minSdkVersion` and the compile target are decoupled.

## Signing Key Management

The keystore (`my-release-key.keystore`) must be preserved for all updates and is gitignored (`*.keystore`) — never commit it.

**To generate a new keystore (only for a new app identity):**
```bash
keytool -genkey -v -keystore my-release-key.keystore \
  -alias standkey -keyalg RSA -keysize 2048 \
  -sigalg SHA256withRSA -validity 10000 \
  -storepass password -keypass password \
  -dname "CN=goosecalc, OU=GooseCalc, O=GooseCalc, L=Termux, S=Termux, C=US"
```

Default signing parameters come from the vendored rawdrawandroid Makefile (`KEYSTOREFILE=my-release-key.keystore`, `ALIASNAME?=standkey`, `STOREPASS?=password`). Override via make variables/environment if needed.

**Never change the keystore after publishing** — existing installations will fail to update with "App not installed."

For CI, configure the repository secrets described in [build.md](build.md#ci-signing-secrets): `KEYSTORE_BASE64` (required for stable signing), plus `KEYSTORE_PASSWORD` and `KEY_ALIAS` when they differ from the defaults (`password` / `standkey`; they must match the uploaded keystore, and store/key password must be identical because rawdrawandroid uses `STOREPASS` for both).

## Adding New C Symbols for Goose

1. Add function in `main.c` (or `fbw_gl.c`) with `__attribute__((visibility("default")))`.
2. Declare `extern fn` in the appropriate bridge (`calc_bridge.goose` or `fbw_bridge.goose`).
3. Create a safe integer-only Goose wrapper in that bridge module.
4. Use the wrapper from other Goose modules.

## Adding New Drawing Primitives

All 2D drawing goes through CNFG functions wrapped in `calc_bridge.goose`:

```goose
// In calc_bridge.goose
extern fn CNFGTackSegment(x1: i16, y1: i16, x2: i16, y2: i16);
extern fn CNFGColor(rgba: u32);
// Integer-only C shim (casts to float in main.c):
extern fn goose_draw_rect(x1: i32, y1: i32, x2: i32, y2: i32);
```

Colors are `0xRRGGBBAA`. Use `draw_rect` for filled rects and `draw_segment` for lines. (`CNFGTackRectangle`/`CNFGDrawText` raw float externs remain declared in `calc_bridge.goose` but are unused; avoid float FFI.)

## Text Rendering

Goose-side text uses the i32 byte protocol:

```goose
// In calc_bridge.goose
fn draw_text(x: i32, y: i32, s: u8[>..], scale: i32) {
    goose_text_clear();
    for i in 0..s.len {
        let c = s[i];
        if c == 0 { break; }
        goose_text_append(c as i32);
    }
    goose_text_draw(x, y, scale);
}
```

C-side implementation in `main.c` uses `font8x8.h` (640-byte staging buffer in C, proportional per-glyph advances). `fbw_bridge.goose` has its own `fbw_text`/`fbw_text_w` helpers using the same protocol.

## FBW Development Notes

* All FBW simulation logic lives in `src/fbw_core.goose` with no rendering dependency; `src/fbw_mobile.goose` owns controls/HUD/modals/save/GL sync; `fbw_gl.c` is the OpenGL ES 2.0 renderer (GLSL ES 1.00 shaders; rawdrawandroid creates an ES 2.0 EGL context while the Makefile links `-lGLESv3`).
* FBW calls into C only through `fbw_bridge.goose` (integer-safe: milli-units/milliradians/packed quads).
* Chunk/neighbor/inward sync is dirty-flagged; see `sync_chunks_to_gl`, `sync_inward_to_gl`, `sync_dynamic_to_gl` in `fbw_mobile.goose`.
* `FBW_XAR_1TO1_CHANGELOG.md` records gameplay fidelity decisions and documented simplifications.

## Debugging

### No ADB available
- Crash logs go to file manager: `Android/data/com.goosecalc.app/files/crash.log` (when external path is available; see [crash-reporter.md](crash-reporter.md)).
- On-screen crash viewer shows the previous log; any tap or Back dismisses.
- No stdout/stderr in release builds.

### With ADB
```bash
adb logcat | grep UnsatisfiedLinkError  # Check for missing symbols
adb install -r goosecalc.apk             # Install on device
```

## Release Process

1. Commit changes on `main` and verify `goose format --check src/calc_*.goose` and `goose check src/calc_main.goose` (0 errors).
2. Update docs/changelog as needed. There is no `VERSION` file — the version is the git tag (currently `v0.4.9`).
3. Ensure CI signing secrets are configured (`KEYSTORE_BASE64` etc.) so the APK keeps the same signature.
4. Tag and push:
   ```bash
   git tag vX.Y.Z
   git push origin main --tags
   ```
5. GitHub Actions builds `goosecalc.apk`, verifies the signature, and creates a GitHub release with the APK on the tag push.
6. Test the release APK on a device before sharing.

## Known Issues & Workarounds

| Issue | Workaround |
|-------|-----------|
| Goose f32 FFI bug on ARM64 | Integer-only FFI wrappers; cast to float in C shims (`goose_draw_rect`, GL calls) |
| Crash viewer flags startup-only log after OS kill | Known detection limitation; docs describe actual behavior, filtering on `signal:` not yet implemented |
| Sudoku file corruption | `sudoku.txt` validation falls back to a fresh puzzle with the difficulty picker; history skips malformed lines |
| FBW click SFX kind 0 dropped | `fbw_sound_fx` rejects `kind <= 0`, so `fbw_sound_fx(SFX_CLICK)` queued by FBW UI code is silent; kind 0 is the click slot used by `sound_click()` outside FBW |
| APK includes `calc_main.o` | Root Makefile writes the Goose object under `makecapk/lib/arm64-v8a/`, which rawdrawandroid zips; runtime is unaffected but the APK is larger (see [build.md](build.md#verification)) |
| FBW SFX queue drops overlapping sounds | `queue_sfx` keeps only the highest pending kind (single OpenSL ES player) |
| CI APK signature changes every build | Set `KEYSTORE_BASE64`/`KEYSTORE_PASSWORD`/`KEY_ALIAS` repository secrets |
| Signature conflict on upgrade | Uninstall first, or sign with the same keystore |
| Back key fires on press AND release | `HandleKey` checks `bDown` — only acts on key down; printable Unicode is offset by 10000 in `CNFGEGLDriver.c` so `'C'` (67) cannot collide with `KEYCODE_DEL` (67) |
| ALooper not drained while `window == NULL` | `CNFGHandleInput()` called before `window == NULL` guard — prevents background→foreground freeze |
| `goose check src/calc_state.goose` fails | Cross-module helpers rely on root imports; always check `src/calc_main.goose` |

## Project Conventions

- Goose files: snake_case (`calc_*.goose`, `fbw_*.goose`)
- Struct names: PascalCase (`CalcState`, `Layout`, `Rect`, `SudokuGame`)
- Constants: SCREAMING_SNAKE (`MAX_DISPLAY_CHARS`, `FBW_SEQ`)
- Functions: snake_case (`input_digit`, `format_number`, `fbw_mobile_enter`)
- C functions called from Goose: `__attribute__((visibility("default")))`
- Goose functions exported to C: `export fn` in `calc_main.goose` only
- Generated files (`calc_main.c`, `calc_main.h`) are never edited by hand
