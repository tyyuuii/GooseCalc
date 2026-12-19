#!/data/data/com.termux/files/usr/bin/bash
# run_v2_selftest.sh — build and run the preview-only v2 C core synthetic tests.
#
# Usage: tools/fbw_preview/run_v2_selftest.sh [--build-only]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TOOLS="$ROOT/tools/fbw_preview"
BUILD="${FBW_V2_SELFTEST_BUILD:-${TMPDIR:-/data/data/com.termux/files/usr/tmp}/goosecalc_v2_selftest}"
CC="${FBW_PREVIEW_CC:-aarch64-linux-android-clang}"
SYSROOT_INC="${FBW_PREVIEW_SYSROOT_INC:-/data/data/com.termux/files/usr/sysroot/usr/include}"
SYSROOT_LIB="${FBW_PREVIEW_SYSROOT_LIB:-/data/data/com.termux/files/usr/sysroot/usr/lib}"

mkdir -p "$BUILD"
need_build=0
if [ ! -x "$BUILD/v2_core_selftest" ]; then
    need_build=1
else
    for f in "$TOOLS/v2_core_selftest.c" "$ROOT/fbw_gl.c" "$ROOT/fbw_gl.h"; do
        if [ "$f" -nt "$BUILD/v2_core_selftest" ]; then need_build=1; break; fi
    done
fi
if [ "$need_build" = 1 ]; then
    echo "[v2_selftest] building in $BUILD" >&2
    "$CC" -I"$ROOT" -I"$SYSROOT_INC" -Os -DFBW_PREVIEW_TESTS \
        -Wno-unused-function -Wno-unused-variable -Wno-deprecated-declarations \
        "$ROOT/fbw_gl.c" "$TOOLS/v2_core_selftest.c" \
        -o "$BUILD/v2_core_selftest" -L"$SYSROOT_LIB" -lEGL -lGLESv2 -lm
fi
if [ "${1:-}" = "--build-only" ]; then exit 0; fi
"$BUILD/v2_core_selftest"
