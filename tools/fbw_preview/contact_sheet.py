#!/usr/bin/env python3
"""Tile preview screenshots into a single labeled contact sheet."""

import argparse
import os
from PIL import Image, ImageDraw, ImageFont


def load_font():
    try:
        return ImageFont.load_default(size=16)
    except TypeError:
        return ImageFont.load_default()


def main():
    ap = argparse.ArgumentParser(description="Build a contact sheet from preview screenshots.")
    ap.add_argument("out", help="output PNG path")
    ap.add_argument("images", nargs="+", help="input screenshots")
    ap.add_argument("--cols", type=int, default=2, help="columns (default: 2)")
    ap.add_argument("--cell-width", type=int, default=640, help="width of each cell in pixels (default: 640)")
    ap.add_argument("--no-labels", action="store_true", help="omit filename captions")
    args = ap.parse_args()

    cols = max(1, args.cols)
    cell_w = max(64, args.cell_width)
    label_h = 0 if args.no_labels else 24
    pad = 6
    bg = (10, 14, 22)
    fg = (220, 230, 240)
    font = load_font()

    loaded = []
    for path in args.images:
        if not os.path.isfile(path):
            raise SystemExit(f"contact_sheet: missing image: {path}")
        im = Image.open(path)
        im.load()
        im = im.convert("RGB")
        cell_h = max(1, round(im.height * cell_w / im.width))
        if im.width != cell_w or im.height != cell_h:
            im = im.resize((cell_w, cell_h), Image.Resampling.LANCZOS)
        loaded.append((path, im))

    rows = (len(loaded) + cols - 1) // cols
    cell_h = max(im.height for _, im in loaded)
    tile_h = cell_h + label_h
    sheet_w = cols * cell_w + (cols + 1) * pad
    sheet_h = rows * tile_h + (rows + 1) * pad
    sheet = Image.new("RGB", (sheet_w, sheet_h), bg)
    draw = ImageDraw.Draw(sheet)

    for idx, (path, im) in enumerate(loaded):
        row = idx // cols
        col = idx % cols
        x = pad + col * (cell_w + pad)
        y = pad + row * (tile_h + pad)
        sheet.paste(im, (x, y))
        if label_h:
            label = os.path.splitext(os.path.basename(path))[0]
            draw.text((x + 4, y + cell_h + 3), label, fill=fg, font=font)

    out_dir = os.path.dirname(args.out)
    if out_dir:
        os.makedirs(out_dir, exist_ok=True)
    sheet.save(args.out, format="PNG", compress_level=6)
    print(f"contact_sheet: wrote {args.out} ({sheet_w}x{sheet_h}, {len(loaded)} images)")


if __name__ == "__main__":
    main()
