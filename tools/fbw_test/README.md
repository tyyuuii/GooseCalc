# fbw_test — pure-Goose headless simulation tests

Fast regression tests for Fractal Block World's pure simulation logic
(`src/fbw_core.goose`). No GL context, preview binary, or C host is needed:
`fbw_core.goose` has no imports/FFI, so the test root file imports it directly
and runs under `goose run`'s in-process TinyCC runtime.

> **Dev-only.** This directory is a developer test harness and is not compiled
> into or shipped with the Android APK.

## Usage

From any working directory:

```bash
tools/fbw_test/run_tests.sh
# or
tools/fbw_test/run_tests.sh --verbose
FBW_TEST_VERBOSE=1 tools/fbw_test/run_tests.sh
```

The script resolves the repo root from its own location, creates/updates a
staging directory (default `$TMPDIR/goosecalc_fbw_test`, override with
`FBW_TEST_BUILD=...`), symlinks the real `src/` modules and
`tools/fbw_test/fbw_tests.goose` into it, and runs `goose run`, propagating the
exit code. The repo root is also exported as `FBW_REPO_ROOT`.

- Exit code `0` means every check passed; `1` means one or more checks failed
  (the test file calls `exit(1)`).
- On success, compiler warnings (currently the many "redundant cast" warnings
  from `fbw_core.goose`) are filtered out so only test section headers and the
  summary print. On failure or with `-v` / `FBW_TEST_VERBOSE=1`, full output
  and warnings are shown.

Typical output:

```
== init_new_game baseline ==
== determinism ==
...
fbw_tests: 357 passed, 0 failed (357 checks, 10 sections)
fbw_tests: ALL PASS
```

## Layout

- `fbw_tests.goose` — assertion framework (`expect_eq`, `expect_true`, global
  `g_checks` / `g_fails` counters, `section()` headers), shared fixture helpers
  (`reset_game()`, delta/entity helpers), and baseline regression sections.
- `run_tests.sh` — staging wrappers and warning filter.
- `README.md` — this file.

## Adding tests

1. Add a `fn test_<topic>()` function in `fbw_tests.goose` using
   `section("...")` followed by `expect_eq(label, got, want)` /
   `expect_true(label, cond)`.
2. Start the test from `reset_game(TEST_SEED)` (or another explicit deterministic
   seed) so state from earlier sections cannot leak in.
3. Set any extra state needed explicitly — in particular
   `init_new_game()` does **not** reset `st.screen`, `st.rng`, `st.genesis_mode`,
   `st.icarus_mode`, or the mutator/meta flags (`reset_game()` handles these), and
   `damage_player()` / `step_simulation()` require `st.screen == SCREEN_PLAY`.
4. Avoid depending on `pending_sfx` being clean unless you reset it; functions
   commonly call `queue_sfx()`.
5. Call the new test from `main()` before the summary print.

Tests should stay deterministic and pure: no wall-clock/time, no file I/O, no
FFI, and set `st.rng` explicitly whenever RNG behavior matters.

## Adding pure modules

`fbw_core.goose` is tested here; `fbw_mobile.goose` imports FFI externs and is
therefore out of scope for this harness. If a new **pure-Goose** module is added
under `src/` (no FFI/GL imports), add its filename to the `PURE_MODULES` array in
`run_tests.sh`:

```bash
PURE_MODULES=(
    fbw_core.goose
    fbw_foo.goose
)
```

Then `import fbw_foo;` from `fbw_tests.goose` works exactly as it does for
`fbw_core`. Keep unit coverage to logic that has no GL/C host dependencies.
