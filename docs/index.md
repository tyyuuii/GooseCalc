# GooseCalc Documentation

GooseCalc is a lightweight Android calculator built with the **Goose systems language** and **rawdrawandroid** (a minimal C framework for Android). It targets Android 6+ (minSdk 23, compiled against API 29) and runs entirely native via `android_native_app_glue`. It also contains two hidden game modes: **Sudoku** and **Fractal Block World (Xar)**, the latter rendered with a custom OpenGL ES 2.0 pipeline (GLSL ES 1.00 shaders).

## Project Status

**Latest release: v0.4.9** — calculator UI redesign and Sudoku improvements. Versioning is tracked by git tags; pushing a `v*` tag triggers the GitHub Actions build and release workflow producing `goosecalc.apk`.

## Documentation Index

| Document | Description |
|----------|-------------|
| [Architecture](architecture.md) | Code structure, module layout, import graph, modes, FFI contract |
| [Build System](build.md) | How to compile, sign, and package the APK; CI workflow |
| [Crash Reporter](crash-reporter.md) | Native crash capture, log paths, on-screen viewer, known limitation |
| [Linker & FFI Quirks](linker-quirks.md) | Goose↔C ABI, symbol visibility, invisible crashes |
| [Calculator Logic](calculator-logic.md) | State machine, expression display, formatting, history, modes |
| [Installation](installation.md) | Installing on device, cheat codes, troubleshooting |
| [Development](development.md) | Contributing, modifying code, release process, known issues |

Additional root-level references:
* [PORT_PLAN.md](../PORT_PLAN.md) — original Fractal Block World Android port plan
* [FBW_XAR_1TO1_CHANGELOG.md](../FBW_XAR_1TO1_CHANGELOG.md) — FBW mechanics alignment and verification notes

## Technology Stack

| Component | Technology | Role |
|-----------|------------|------|
| Application logic | **Goose** (systems language) | Calculator UI/state, Sudoku, FBW simulation/UI, event handling |
| Graphics (2D) | **rawdrawandroid** (C/CNFG) | EGL/OpenGL ES 2.0 context (GLES 3 library linked), 2D rectangles/segments/text, NativeActivity glue |
| Graphics (3D) | **fbw_gl.c** (OpenGL ES 2.0, GLSL ES 1.00) | VBO chunk meshing, shaders, AO, lighting, LOD, dynamic FX |
| Font rendering | **font8x8** (bitmap font) | Proportional bitmap text rendering via i32 staging protocol |
| Audio | **OpenSL ES** + **minimp3** | Click/SFX feedback and looping embedded BGM |
| Persistence | **Goose `os` + C save stream** | Atomic `history.txt`/`settings.txt`/`sudoku.txt`; checksummed atomic FBW save (`fbw_save.bin`) |
| Crash capture | **C signal handlers** | SIGSEGV/SIGABRT/SIGBUS/SIGFPE/SIGILL |
| Build system | **GNU Make** + **Android NDK** | Cross-compilation for arm64-v8a |
| APK packaging | **rawdrawandroid Makefile** | aapt/zip, zipalign, apksigner |

## Key Design Decisions

- **Two FFI boundaries**: only `calc_bridge.goose` and `fbw_bridge.goose` import `ffi`. All other Goose modules are pure.
- **Only `calc_main.goose` exports functions** to C (`goose_handle_pointer`, `goose_handle_touch`, `goose_draw`, `goose_handle_back`, `goose_handle_key`, `goose_force_resize`, `goose_handle_suspend`, `goose_is_fbw`; compiler generates `goose_init`/`goose_exit`).
- **Integer-only FFI**: no floats, slices, or structs cross the boundary; positions use milli-units, angles milliradians, quads packed `u32`, text is sent byte-by-byte as `i32`.
- **Crash logs in external storage**: written to `externalDataPath` when available so they're visible in any file manager (no ADB required).
- **v1+v2+v3 signing**: the APK is signed with `apksigner` using `my-release-key.keystore`; same keystore required for upgrades.
- **No Java/Kotlin**: 100% native C/Goose via `android_native_app_glue`.
