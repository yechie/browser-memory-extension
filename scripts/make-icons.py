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


def render(size, background=True):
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

            fg_a = 0.0
            for cx, h in bars:
                hh = h / 2
                d = rounded_rect_sdf(x, y, cx, base - hh, bar_w / 2, hh, bar_w / 2.5)
                fg_a = max(fg_a, min(max(0.5 - d / aa, 0), 1))

            if background:
                r, g, b = (int(bg[k] * (1 - fg_a) + 255 * fg_a) for k in range(3))
                a = bg_a
            else:  # toolbar glyph: dark bars on transparent
                r, g, b = 60, 60, 67
                a = fg_a
            row += [r, g, b, int(round(a * 255))]
        rows.append(row)
    return png(s, s, rows)


def main():
    out = Path(sys.argv[1] if len(sys.argv) > 1 else "extension/images")
    out.mkdir(parents=True, exist_ok=True)
    for size in (48, 96, 128, 256, 512):
        (out / f"icon-{size}.png").write_bytes(render(size))
    for size in (16, 32):
        (out / f"toolbar-{size}.png").write_bytes(render(size))
    print(f"Icons written to {out}")


if __name__ == "__main__":
    main()
