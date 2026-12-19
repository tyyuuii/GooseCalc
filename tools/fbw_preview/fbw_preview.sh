#!/data/data/com.termux/files/usr/bin/bash
# fbw_preview.sh — build (if needed) and run the headless FBW preview tool on Termux.
#
# Usage:
#   tools/fbw_preview/fbw_preview.sh [--build-only] [args passed to fbw_preview]
#   tools/fbw_preview/fbw_preview.sh --help
#
# Captures named *.png are valid stored-deflate PNGs straight from the C host;
# this wrapper recompresses them with Pillow when it is available.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TOOLS="$ROOT/tools/fbw_preview"
BUILD="${FBW_PREVIEW_BUILD:-${TMPDIR:-/data/data/com.termux/files/usr/tmp}/goosecalc_fbw_preview}"
CC="${FBW_PREVIEW_CC:-aarch64-linux-android-clang}"
SYSROOT_INC="${FBW_PREVIEW_SYSROOT_INC:-/data/data/com.termux/files/usr/sysroot/usr/include}"
SYSROOT_LIB="${FBW_PREVIEW_SYSROOT_LIB:-/data/data/com.termux/files/usr/sysroot/usr/lib}"

mkdir -p "$BUILD"

# Stage a build dir: preview root beside symlinks to the real FBW sources.
ln -sfn "$TOOLS/preview.goose" "$BUILD/preview.goose"
for f in fbw_core.goose fbw_mobile.goose fbw_bridge.goose calc_bridge.goose; do
    ln -sfn "$ROOT/src/$f" "$BUILD/$f"
done

need_build=0
if [ ! -x "$BUILD/fbw_preview" ]; then
    need_build=1
else
    for f in "$TOOLS/preview.goose" "$TOOLS/headless.c" "$TOOLS/fbw_preview.sh" \
             "$ROOT/src/fbw_core.goose" "$ROOT/src/fbw_mobile.goose" \
             "$ROOT/src/fbw_bridge.goose" "$ROOT/src/calc_bridge.goose" \
             "$ROOT/fbw_gl.c" "$ROOT/fbw_gl.h" "$ROOT/font8x8.h"; do
        if [ "$f" -nt "$BUILD/fbw_preview" ]; then need_build=1; break; fi
    done
fi

if [ "$need_build" = 1 ]; then
    echo "[fbw_preview] building in $BUILD" >&2
    if ! ( cd "$BUILD" && goose --standalone --header preview.h -o preview.c preview.goose ) >"$BUILD/goose.log" 2>&1; then
        cat "$BUILD/goose.log" >&2
        exit 1
    fi
    # FBW_PREVIEW_TESTS enables preview-only synthetic C hooks in fbw_gl.c
    # (never compiled into the app build; no Goose FFI/gameplay effect).
    ( cd "$BUILD" && "$CC" -DFBW_PREVIEW_TESTS -I. -I"$ROOT" -I"$ROOT/src" -I"$SYSROOT_INC" \
        -Os -ffunction-sections -Wno-unused-function -Wno-unused-variable \
        -Wno-deprecated-declarations \
        preview.c "$ROOT/fbw_gl.c" "$TOOLS/headless.c" \
        -o fbw_preview -L"$SYSROOT_LIB" -lEGL -lGLESv2 -lm )
    touch "$BUILD/fbw_preview"
fi

if [ "${1:-}" = "--build-only" ]; then exit 0; fi

"$BUILD/fbw_preview" "$@"

# Recompress any PNGs produced via --out or script `capture ...png` lines.
pngs=()
args=("$@")
i=0
while [ "$i" -lt "${#args[@]}" ]; do
    a="${args[$i]}"
    if [ "$a" = "--out" ] && [ $((i + 1)) -lt "${#args[@]}" ]; then
        p="${args[$((i + 1))]}"
        case "$p" in *.png|*.PNG) pngs+=("$p") ;; esac
        i=$((i + 2))
        continue
    fi
    if [ "$a" = "--script" ] && [ $((i + 1)) -lt "${#args[@]}" ]; then
        script="${args[$((i + 1))]}"
        if [ -r "$script" ]; then
            while IFS= read -r line || [ -n "$line" ]; do
                line="${line%%#*}"
                line="${line#"${line%%[![:space:]]*}"}"
                case "$line" in
                    capture[[:space:]]*)
                        p="${line#capture}"
                        p="${p#"${p%%[![:space:]]*}"}"
                        read -r p _rest <<< "$p" || true
                        case "$p" in *.png|*.PNG) pngs+=("$p") ;; esac
                        ;;
                esac
            done < "$script"
        fi
        i=$((i + 2))
        continue
    fi
    i=$((i + 1))
done

if [ "${#pngs[@]}" -gt 0 ]; then
    python3 - "${pngs[@]}" <<'PY'
import os
import sys

try:
    from PIL import Image
except Exception as exc:  # Pillow is optional; stored PNGs stay valid.
    print(f"[fbw_preview] Pillow unavailable, skipping recompression: {exc}", file=sys.stderr)
    sys.exit(0)

for path in sys.argv[1:]:
    if not os.path.isfile(path):
        continue
    try:
        with Image.open(path) as im:
            im.load()
            rgb = im.convert("RGB")
        tmp = path + ".tmp"
        rgb.save(tmp, format="PNG", compress_level=6)
        os.replace(tmp, path)
    except Exception as exc:
        print(f"[fbw_preview] could not recompress {path}: {exc}", file=sys.stderr)
PY
fi
