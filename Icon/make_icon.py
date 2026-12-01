"""Draws the app icon: logo C, as on Android. Needs only Python.

    python Icon/make_icon.py
"""
import json
import math
import os
import struct
import zlib

SIZE = 1024
BACKGROUND = (0x1A, 0x10, 0x2E)
TEAL = (0x5F, 0xD0, 0xC5)
VIOLET = (0xA7, 0x8B, 0xFA)
TRIANGLE = [(29, 31), (54, 46), (29, 61)]


def bar_distance(x, y):
    """To the rounded bar from (14, 11) to (58, 23), radius 6; negative inside."""
    dx = abs(x - 36) - (22 - 6)
    dy = abs(y - 17) - (6 - 6)
    return math.hypot(max(dx, 0), max(dy, 0)) + min(max(dx, dy), 0) - 6


def play_distance(x, y):
    """To the play triangle with its rounded outline, 5 wide."""
    nearest = float('inf')
    inside = True
    for place in range(3):
        ax, ay = TRIANGLE[place]
        bx, by = TRIANGLE[(place + 1) % 3]
        ex, ey = bx - ax, by - ay
        px, py = x - ax, y - ay
        along = max(0.0, min(1.0, (px * ex + py * ey) / (ex * ex + ey * ey)))
        nearest = min(nearest, math.hypot(px - ex * along, py - ey * along))
        if ex * py - ey * px < 0:
            inside = False
    return (-nearest if inside else nearest) - 2.5


def pixel(x, y):
    unit = SIZE / 72
    gx, gy = (x + 0.5) / unit, (y + 0.5) / unit
    colour = BACKGROUND
    for distance, ink in ((bar_distance(gx, gy), TEAL), (play_distance(gx, gy), VIOLET)):
        cover = max(0.0, min(1.0, 0.5 - distance * unit))
        if cover > 0:
            colour = tuple(round(c + (i - c) * cover) for c, i in zip(colour, ink))
    return colour


def png(path):
    rows = bytearray()
    for y in range(SIZE):
        rows.append(0)
        for x in range(SIZE):
            rows.extend(pixel(x, y))

    def chunk(kind, data):
        return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data))

    # No transparency: iOS does not accept it in an app icon.
    header = struct.pack('>IIBBBBB', SIZE, SIZE, 8, 2, 0, 0, 0)
    with open(path, 'wb') as out:
        out.write(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', header)
                  + chunk(b'IDAT', zlib.compress(bytes(rows), 9)) + chunk(b'IEND', b''))


catalog = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'Sources', 'Assets.xcassets')
icons = os.path.join(catalog, 'AppIcon.appiconset')
os.makedirs(icons, exist_ok=True)
info = {'author': 'xcode', 'version': 1}
with open(os.path.join(catalog, 'Contents.json'), 'w') as out:
    json.dump({'info': info}, out, indent=2)
with open(os.path.join(icons, 'Contents.json'), 'w') as out:
    json.dump({'images': [{'filename': 'icon-1024.png', 'idiom': 'universal', 'platform': 'ios',
                           'size': '1024x1024'}], 'info': info}, out, indent=2)
png(os.path.join(icons, 'icon-1024.png'))
print('icon written')
