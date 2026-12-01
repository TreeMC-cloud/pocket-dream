#!/usr/bin/env python3
"""Generate the Pocket Dream app icon (1024x1024 PNG, no alpha) using only the stdlib.

Usage: python3 make_icon.py <output.png>
"""
import math
import struct
import sys
import zlib

SIZE = 1024
SS = 2  # supersampling factor
W = SIZE * SS


def lerp(a, b, t):
    return a + (b - a) * t


def mix(c1, c2, t):
    return tuple(int(lerp(c1[i], c2[i], t)) for i in range(3))


def in_circle(x, y, cx, cy, r):
    return (x - cx) ** 2 + (y - cy) ** 2 <= r * r


def star(x, y, cx, cy, r):
    dx, dy = abs(x - cx), abs(y - cy)
    if dx + dy > r:
        return False
    return (dx < r * 0.18) or (dy < r * 0.18) or (dx + dy < r * 0.55)


def sample(x, y):
    # background: midnight navy -> deep teal vertical gradient
    t = y / W
    bg = mix((9, 22, 48), (16, 48, 74), t)
    # subtle radial glow behind the moon
    d = math.hypot(x - W * 0.46, y - W * 0.46) / (W * 0.62)
    if d < 1.0:
        bg = mix(bg, (30, 62, 96), (1.0 - d) * 0.55)
    color = bg

    # crescent moon: big gold circle minus an offset circle
    mcx, mcy, mr = W * 0.44, W * 0.46, W * 0.30
    if in_circle(x, y, mcx, mcy, mr) and not in_circle(x, y, W * 0.565, W * 0.385, W * 0.275):
        gt = (y - (mcy - mr)) / (2 * mr)
        gold = mix((248, 208, 122), (226, 164, 74), max(0.0, min(1.0, gt)))
        # soft inner shading near the cut edge
        color = gold

    # small cloud cradled by the crescent
    cloud = [(0.545, 0.615, 0.052), (0.60, 0.60, 0.062), (0.66, 0.615, 0.05), (0.60, 0.635, 0.055)]
    for cx, cy, r in cloud:
        if in_circle(x, y, W * cx, W * cy, W * r):
            color = (245, 248, 252)

    # stars
    if star(x, y, W * 0.185, W * 0.20, W * 0.045):
        color = (250, 214, 130)
    if star(x, y, W * 0.80, W * 0.285, W * 0.032):
        color = (126, 224, 238)
    if star(x, y, W * 0.855, W * 0.50, W * 0.024):
        color = (250, 214, 130)

    # cyan swoosh under the moon (thin arc)
    acx, acy, ar = W * 0.47, W * 0.50, W * 0.355
    dd = math.hypot(x - acx, y - acy)
    ang = math.atan2(y - acy, x - acx)
    if abs(dd - ar) < W * 0.008 and 0.12 * math.pi < ang < 0.92 * math.pi:
        fade = 1.0 - abs(dd - ar) / (W * 0.008)
        color = mix(color, (110, 220, 240), 0.85 * fade)
    return color


def main():
    out = sys.argv[1] if len(sys.argv) > 1 else "icon-1024.png"
    rows = []
    for py in range(SIZE):
        row = bytearray([0])  # filter type 0
        for px in range(SIZE):
            r = g = b = 0
            for sy in range(SS):
                for sx in range(SS):
                    c = sample(px * SS + sx + 0.5, py * SS + sy + 0.5)
                    r += c[0]; g += c[1]; b += c[2]
            n = SS * SS
            row += bytes((r // n, g // n, b // n))
        rows.append(bytes(row))
    raw = b"".join(rows)

    def chunk(tag, data):
        c = struct.pack(">I", len(data)) + tag + data
        return c + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    ihdr = struct.pack(">IIBBBBB", SIZE, SIZE, 8, 2, 0, 0, 0)
    png = (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr)
           + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))
    with open(out, "wb") as f:
        f.write(png)
    print("icon written:", out, len(png), "bytes")


if __name__ == "__main__":
    main()
