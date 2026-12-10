#!/usr/bin/env python3
"""Generate the extension's PNG icons (no third-party dependencies).

Usage: python3 scripts/make-icons.py <output-dir>
"""
import math
import struct
import sys
import zlib
from pathlib import Path


def png(width, height, rgba_rows):
    raw = b"".join(b"\x00" + bytes(row) for row in rgba_rows)

    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    return (b"\x89PNG\r\n\x1a\n"
            + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(raw, 9))
            + chunk(b"IEND", b""))


def rounded_rect_sdf(x, y, cx, cy, hw, hh, r):
    qx, qy = abs(x - cx) - hw + r, abs(y - cy) - hh + r
    return math.hypot(max(qx, 0), max(qy, 0)) + min(max(qx, qy), 0) - r


# Load levels for the toolbar icon: how many bars (shortest first) are lit,
# and in which colour. The colours match the badge in background.js.
LEVELS = {
    "low": (1, (0x2f, 0x7d, 0x4f)),
    "mid": (2, (0xe8, 0xa2, 0x00)),
    "high": (3, (0xd9, 0x30, 0x25)),
}


def render(size, background=True, lit=0, lit_color=(255, 255, 255)):
    s = size
    top, bottom = (66, 133, 244), (26, 115, 232)
    # Three ascending bars, like a memory meter.
    bars = [(0.30, 0.28), (0.50, 0.42), (0.70, 0.56)]  # (center x, height) as fractions
    bar_w = 0.13
    base = 0.76
    rows = []
    for j in range(s):
        row = []
        for i in range(s):
            x, y = (i + 0.5) / s, (j + 0.5) / s
            aa = 1.0 / s
            if background:
                d = rounded_rect_sdf(x, y, 0.5, 0.5, 0.46, 0.46, 0.20)
                bg_a = min(max(0.5 - d / aa, 0), 1)
                t = y
                bg = tuple(int(top[k] * (1 - t) + bottom[k] * t) for k in range(3))
            else:
                bg_a, bg = 0.0, (0, 0, 0)

            fg_a, fg = 0.0, (255, 255, 255)
            for n, (cx, h) in enumerate(bars):
                hh = h / 2
                d = rounded_rect_sdf(x, y, cx, base - hh, bar_w / 2, hh, bar_w / 2.5)
                a_bar = min(max(0.5 - d / aa, 0), 1)
                if a_bar > fg_a:
                    fg_a, fg = a_bar, (lit_color if n < lit else (255, 255, 255))

            if background:
                r, g, b = (int(bg[k] * (1 - fg_a) + fg[k] * fg_a) for k in range(3))
                a = bg_a
            else:  # toolbar glyph: dark bars on transparent
                r, g, b = 60, 60, 67
                a = fg_a
            row += [r, g, b, int(round(a * 255))]
        rows.append(row)
    return png(s, s, rows)


def render_safari(size, lit=3):
    """Safari toolbar glyph. Safari shows toolbar icons in monochrome, so the
    level is shown by how many bars are solid: lit bars are opaque, the rest faint."""
    s = size
    bars = [(0.22, 0.40), (0.50, 0.62), (0.78, 0.84)]  # wider and taller than the app icon
    bar_w, base = 0.22, 0.92
    rows = []
    for j in range(s):
        row = []
        for i in range(s):
            x, y = (i + 0.5) / s, (j + 0.5) / s
            aa = 1.0 / s
            a = 0.0
            for n, (cx, h) in enumerate(bars):
                hh = h / 2
                d = rounded_rect_sdf(x, y, cx, base - hh, bar_w / 2, hh, bar_w / 3)
                cover = min(max(0.5 - d / aa, 0), 1)
                a = max(a, cover * (1.0 if n < lit else 0.28))
            row += [60, 60, 67, int(round(a * 255))]
        rows.append(row)
    return png(s, s, rows)


def main():
    out = Path(sys.argv[1] if len(sys.argv) > 1 else "extension/images")
    out.mkdir(parents=True, exist_ok=True)
    for size in (48, 96, 128, 256, 512):
        (out / f"icon-{size}.png").write_bytes(render(size))
    for size in (16, 32):
        (out / f"toolbar-{size}.png").write_bytes(render(size))
        for level, (lit, color) in LEVELS.items():
            (out / f"toolbar-{level}-{size}.png").write_bytes(render(size, lit=lit, lit_color=color))
            (out / f"toolbar-safari-{level}-{size}.png").write_bytes(render_safari(size, lit=lit))
        (out / f"toolbar-safari-{size}.png").write_bytes(render_safari(size))
    print(f"Icons written to {out}")


if __name__ == "__main__":
    main()
