#!/usr/bin/env python3
"""Pixel checks for VM screenshots (needs Pillow; run on the desktop, not the VM).

imgdiff.py A.png B.png X Y W H [--max N]
    Prints the mean absolute difference (0..255, over R, G and B) between the two images in that region.
    Exits 1 when it is above --max (default 3).
imgdiff.py --make-grid OUT.png W H
    Writes the test wallpaper: 40 px black and white checks with coloured diagonal lines at uneven spacing,
    so a shift of any size shows up.
"""
import argparse
import sys

from PIL import Image, ImageChops, ImageDraw, ImageStat


def make_grid(out, w, h):
    img = Image.new("RGB", (w, h))
    px = img.load()
    for y in range(h):
        for x in range(w):
            px[x, y] = (255, 255, 255) if ((x // 40) + (y // 40)) % 2 else (0, 0, 0)
    d = ImageDraw.Draw(img)
    # x - y = k * 173 (red) and x + y = k * 251 (green / blue): spacings that share no factor with the 40 px checks
    for k in range(-(h // 173) - 1, w // 173 + 2):
        x0 = k * 173
        d.line([(x0, 0), (x0 + h, h)], fill=(230, 40, 40), width=3)
    for k in range(0, (w + h) // 251 + 2):
        x0 = k * 251
        d.line([(x0, 0), (x0 - h, h)], fill=(40, 200, 60) if k % 2 else (50, 90, 240), width=3)
    img.save(out)


def mean_diff(a_path, b_path, x, y, w, h):
    box = (x, y, x + w, y + h)
    a = Image.open(a_path).convert("RGB")
    b = Image.open(b_path).convert("RGB")
    for name, img in ((a_path, a), (b_path, b)):
        if box[2] > img.width or box[3] > img.height:
            sys.exit(f"region {box} is outside {name} ({img.width}x{img.height})")
    diff = ImageChops.difference(a.crop(box), b.crop(box))
    return sum(ImageStat.Stat(diff).mean) / 3


def main():
    if len(sys.argv) > 1 and sys.argv[1] == "--make-grid":
        p = argparse.ArgumentParser()
        p.add_argument("--make-grid", dest="out", required=True)
        p.add_argument("w", type=int)
        p.add_argument("h", type=int)
        a = p.parse_args()
        make_grid(a.out, a.w, a.h)
        return 0
    p = argparse.ArgumentParser()
    p.add_argument("a")
    p.add_argument("b")
    p.add_argument("x", type=int)
    p.add_argument("y", type=int)
    p.add_argument("w", type=int)
    p.add_argument("h", type=int)
    p.add_argument("--max", type=float, default=3.0)
    a = p.parse_args()
    d = mean_diff(a.a, a.b, a.x, a.y, a.w, a.h)
    print(f"{d:.2f}")
    return 1 if d > a.max else 0


if __name__ == "__main__":
    sys.exit(main())
