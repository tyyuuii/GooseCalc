# Headless FBW Preview (Termux)

Render real Fractal Block World frames on the device GPU without opening the
Android UI, then inspect the resulting PNGs with a vision-capable tool. This is
a development tool; it is not compiled into the APK and does not change the
app's exported entry points.

## How it works

- `preview.goose` is a preview-only Goose root (outside `src/`) that imports the
  real `fbw_core`, `fbw_mobile`, `fbw_bridge`, and `calc_bridge` modules and
  exports small entry points for the host.
- `fbw_preview.sh` stages a temporary build directory containing
  `preview.goose` plus symlinks to the real `src/*.goose` files, compiles the
  standalone Goose program to C, and links it with the unmodified `fbw_gl.c`
  and `headless.c` using `aarch64-linux-android-clang`.
- `headless.c` creates an EGL pbuffer and a real OpenGL ES 2 context on the
  device GPU, implements the C platform shims (sound/orientation no-ops, mock
  clock, `fbw_save`/`fbw_load` stream in the same `FBWS` format as `main.c`,
  clipboard/text/CNFG calls), and runs the actual `fbw_mobile_tick_and_draw`
  simulation and renderer. The 3D pass uses the real GPU; the CNFG 2D overlay is
  recorded as a display list and replayed in software on top of the
  `glReadPixels` result (same `0xRRGGBBAA` alpha blending and `font8x8.h`
  bitmap-font advance logic as `main.c`).
- The simulated clock only advances on `tick` (`dt` milliseconds, default 16),
  so runs are deterministic for a given `--time-ms` seed. Audio, haptics,
  Android UI chrome, accessibility, and orientation are stubbed out.

## Requirements

- Termux on Android aarch64 with working EGL/Mali drivers (no X11 or Mesa
  needed; a pbuffer context works directly from the shell).
- `goose`, `aarch64-linux-android-clang`, and the NDK sysroot headers/libs at
  `/data/data/com.termux/files/usr/sysroot/usr/{include,lib}` (override paths
  with `FBW_PREVIEW_CC`, `FBW_PREVIEW_SYSROOT_INC`, `FBW_PREVIEW_SYSROOT_LIB`).
- `python3` with Pillow (Pillow is optional: without it, screenshots are still
  written as valid uncompressed-deflate PNGs, just larger; the wrapper uses
  Pillow to recompress them and powers `contact_sheet.py`).

## Quick start

From the repository root:

```bash
# Build once (also happens automatically on the first render).
tools/fbw_preview/fbw_preview.sh --build-only

# Render a fresh deterministic game frame to PNG (creates parent dirs).
tools/fbw_preview/fbw_preview.sh --out fbw_preview_out/play.png --frames 12

# Run the sample multi-shot scenario.
tools/fbw_preview/fbw_preview.sh --script tools/fbw_preview/scenarios/tour.txt

# Combine screenshots into one labeled sheet for a single visual review.
python3 tools/fbw_preview/contact_sheet.py fbw_preview_out/tour_sheet.png \
  fbw_preview_out/tour_play.png fbw_preview_out/tour_pause.png \
  fbw_preview_out/tour_pose.png fbw_preview_out/tour_editor.png \
  fbw_preview_out/tour_info4.png
```

Then view a PNG or the contact sheet with the agent's image-reading tool
(`read`), or with any image viewer. `.ppm` output is also supported for
lossless raw frames (`--out frame.ppm`).

The build directory defaults to `${TMPDIR:-/data/data/com.termux/files/usr/tmp}/goosecalc_fbw_preview`
and can be changed with `FBW_PREVIEW_BUILD`. Rebuilds are automatic when any
Goose source, `fbw_gl.c`, `font8x8.h`, or tool file changes.

## CLI options

```text
fbw_preview.sh [options]
  --out PATH           capture final frame (.png or .ppm) after the script/ticks
  --width W            framebuffer width  (default 1280)
  --height H           framebuffer height (default 720)
  --frames N           ticks to run when no --script is given (default 8)
  --dt MS              simulated ms per tick (default 16)
  --pose px py pz yaw pitch roll
                       set camera pose/position (world units, angles in degrees)
  --screen N           set screen/modal id before ticking
  --time-ms MS         initial simulated clock (seeds RNG; default 0)
  --load save.bin      load an FBWS save (real app save format)
  --save save.bin      write saves/autosaves here (otherwise saves are discarded)
  --script FILE        run a scenario script (see below)
  --quiet              suppress GL/capture/state diagnostics on stderr
  --build-only         build if needed and exit
```

If no `--save` path is supplied, in-game save calls are accepted but not
written, so the preview never touches the app's real save. Autosaves only occur
after long simulated runs (`>= 15s` or `>= 3.5s` after dirty changes).

## Scenario scripts

One command per line; `#` starts a comment. Paths passed to `capture` are
relative to the current working directory; parent directories are created
automatically.

| Command | Meaning |
| --- | --- |
| `tick N` | Advance N frames (default 1), advancing the mock clock by `dt` ms each. |
| `dt MS` | Set simulated ms per tick. |
| `tap X Y [PID]` | Send pointer down + up at pixel `(X, Y)`. |
| `down X Y [PID]` | Pointer down (PID default 0). |
| `move X Y [PID]` | Pointer move (for look dragging, stick, sliders). |
| `up X Y [PID]` | Pointer up. |
| `pose PX PY PZ YAW PITCH ROLL` | Teleport/set camera (world units, degrees); reloads the current chunk. |
| `angles YAW PITCH ROLL` | Set view angles only (degrees). |
| `screen N` | Set screen/modal id (see below). |
| `flag IDX VAL` | Debug/gameplay switch: 0 true_up, 1 rocket_mode, 2 disable_lod, 3 genesis_mode, 4 show_minimap, 5 hp. |
| `clipboard TEXT` | Set the stub clipboard contents (rest of line). |
| `state` | Print screen/biome/depth/pose/hp/time to stderr. |
| `capture PATH` | Capture current frame to `.png` or `.ppm`. |

Notes:

- `tap` delivers down and up immediately, which is enough for menu buttons and
  modal rows because those react on pointer-down. For held controls, the virtual
  stick, or look-drag, use `down`, `move`, `tick`, then `up`.
- `--width`/`--height` feed directly into `fbw_mobile_tick_and_draw`; pointer
  coordinates use the same top-left origin pixel space as the layout/HUD.
  Default 1280x720 matches the common landscape phone layout. `--width 640
  --height 360` is faster for quick checks.
- Screen ids: `0` title, `1` play, `2` buy, `3` sell, `4` black market,
  `5` pause, `6..10` info F1..F5, `11` tome, `12` victory, `13` upgrade,
  `14` UI editor, `15` arcade.
- The initial play view is yaw 90 deg; `pose 8.5 3.2 5.2 90 -2.3 0` is the
  default tutorial viewpoint. `preview_set_pose` zeroes velocity/turn state,
  while `angles` only changes view angles.

## Accuracy and limitations

- The 3D scene is rendered by the real `fbw_gl.c` shaders/renderer on the device
  GPU at the requested resolution, so lighting, chunk streaming, LOD, sky, and
  dynamic entities match the app's GL pass.
- The 2D layer is a faithful software replay of the app's CNFG/Goose draw calls
  (filled rects, 1px line segments, exact `font8x8.h` glyphs/advances and
  `0xRRGGBBAA` src-over blending). It is not rawdraw's GL rasterizer, so edge
  cases like subpixel/scaled line widths or clipping behavior could differ by a
  pixel from a real device capture.
- This produces the game framebuffer only, not a full Android screenshot (no
  status bar, rotation animation, keyboard, or system dialogs). Clipboard,
  haptics, UI click sounds, BGM state, and accessibility APIs are stubs.
- Mock `fbw_now_ms` means the game clock/animations only advance per tick and
  FPS readings depend on simulated `dt`, not wall time.
- The real app's `fbw_save.bin` can be loaded with `--load`; the header (`FBWS`,
  version 1, count, FNV-1a checksum over i32 payload) matches `main.c`.

## Files

- `preview.goose` — preview-only root and exports.
- `headless.c` — EGL host, platform/CNFG shims, save/load, 2D software replay,
  script runner, PNG/PPM writer.
- `fbw_preview.sh` — staged build + run wrapper + PNG recompression.
- `contact_sheet.py` — tile screenshots into one labeled PNG.
- `scenarios/tour.txt` — sample scenario (play, pause, drag, pose, editor, F4).
