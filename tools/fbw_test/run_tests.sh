#!/data/data/com.termux/files/usr/bin/bash
# run_tests.sh — fast pure-Goose headless tests for Fractal Block World.
#
# Stages a temp build dir with symlinks to src/fbw_core.goose (+ future pure
# modules listed in PURE_MODULES), then runs tools/fbw_test/fbw_tests.goose via
# the in-process TinyCC `goose run` runtime (no GL / C host needed).
#
# Usage:
#   tools/fbw_test/run_tests.sh [-v|--verbose]
#   FBW_TEST_VERBOSE=1 tools/fbw_test/run_tests.sh
#
# Environment:
#   FBW_TEST_BUILD    override temp build dir
#   FBW_TEST_VERBOSE  1 = show compiler warnings + full stderr even on success
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TEST_DIR="$ROOT/tools/fbw_test"
BUILD="${FBW_TEST_BUILD:-${TMPDIR:-/data/data/com.termux/files/usr/tmp}/goosecalc_fbw_test}"
VERBOSE="${FBW_TEST_VERBOSE:-0}"

# Pure-Goose modules staged beside the root test file. Add new pure modules
# (i.e. no FFI/GL imports) here so both tests and future harnesses can import them.
PURE_MODULES=(
    fbw_core.goose
)

usage() {
    cat <<'EOF'
Usage: tools/fbw_test/run_tests.sh [-v|--verbose]

Runs the pure-Goose FBW regression tests in tools/fbw_test/fbw_tests.goose.
Compiler warnings (e.g. redundant cast warnings) are suppressed on success.
Use -v / --verbose or FBW_TEST_VERBOSE=1 to see them; they are also shown on failure.
EOF
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        -v|--verbose) VERBOSE=1 ;;
        -h|--help) usage; exit 0 ;;
        *)
            echo "fbw_test: unknown argument: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
    shift
done

if ! command -v goose >/dev/null 2>&1; then
    echo "fbw_test: 'goose' compiler not found on PATH" >&2
    exit 127
fi

mkdir -p "$BUILD" || exit 1
ln -sfn "$TEST_DIR/fbw_tests.goose" "$BUILD/fbw_tests.goose" || exit 1
for mod in "${PURE_MODULES[@]}"; do
    if [ ! -f "$ROOT/src/$mod" ]; then
        echo "fbw_test: missing pure module src/$mod" >&2
        exit 1
    fi
    ln -sfn "$ROOT/src/$mod" "$BUILD/$mod" || exit 1
done

OUT_LOG="$BUILD/fbw_tests.out.log"
ERR_LOG="$BUILD/fbw_tests.err.log"

( cd "$BUILD" && FBW_REPO_ROOT="$ROOT" goose run fbw_tests.goose ) >"$OUT_LOG" 2>"$ERR_LOG"
RC=$?

filter_warnings() {
    # Goose warnings are 3-line blocks: "file:line: warning: ...", source line, caret line.
    awk '
        /warning: / { warn_left = 2; next }
        warn_left > 0 {
            if ($0 ~ /^[[:space:]]/) { warn_left--; next }
            warn_left = 0
        }
        { print }
    ' "$1"
}

if [ "$VERBOSE" = "1" ]; then
    cat "$OUT_LOG"
    cat "$ERR_LOG"
elif [ "$RC" -ne 0 ]; then
    cat "$OUT_LOG"
    cat "$ERR_LOG"
else
    filter_warnings "$ERR_LOG"
    cat "$OUT_LOG"
fi

exit "$RC"
