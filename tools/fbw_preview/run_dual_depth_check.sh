#!/bin/sh
# run_dual_depth_check.sh — run dual-depth (24/16-bit) regression scenarios.
# Usage: [FBW_PREVIEW_BIN=/path/to/fbw_preview] tools/fbw_preview/run_dual_depth_check.sh
set -u

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
BIN=${FBW_PREVIEW_BIN:-/data/data/com.termux/files/usr/tmp/opencode/fbw_preview_r0r1/fbw_preview}
case "$BIN" in
    /*) ;;
    *) BIN="$(pwd)/$BIN" ;;
esac

LOG="/data/data/com.termux/files/usr/tmp/opencode/dual_depth_check.$$.log"
trap 'rm -f "$LOG"' EXIT HUP INT TERM

if [ ! -x "$BIN" ]; then
    printf 'FAIL: fbw_preview binary not executable: %s\n' "$BIN" >&2
    exit 1
fi

cd "$ROOT" || exit 1

SCENARIOS="fix_lod_ao_state_regression.txt fix_space_macro_regression.txt render_r0_harness.txt"
runs=0
failed=0

for depth in 24 16; do
    for name in $SCENARIOS; do
        script="tools/fbw_preview/scenarios/$name"
        runs=$((runs + 1))
        if "$BIN" --width 640 --height 360 --depth-bits "$depth" --stats --script "$script" >"$LOG" 2>&1; then
            rc=0
        else
            rc=$?
        fi
        assert_fails=$(grep -c 'ASSERT FAIL' "$LOG" || true)
        if [ "$rc" -ne 0 ] || [ "$assert_fails" -ne 0 ]; then
            failed=$((failed + 1))
            printf 'depth=%s scenario=%s exit=%s assert_fail_lines=%s\n' \
                "$depth" "$name" "$rc" "$assert_fails" >&2
            cat "$LOG" >&2
        fi
    done
done

if [ "$failed" -eq 0 ]; then
    printf 'PASS: %s/%s runs (640x360, depth-bits 24 and 16, zero ASSERT FAIL)\n' "$runs" "$runs"
    exit 0
fi
printf 'FAIL: %s/%s runs failed (exit code or ASSERT FAIL)\n' "$failed" "$runs"
exit 1
