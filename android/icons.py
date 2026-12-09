#!/usr/bin/env python3
"""The Android app's icons, from ../icon.svg (run again after changing it; needs rsvg-convert).

Android 8+ builds the icon from two layers and crops it to the phone's own shape (circle, squircle…), keeping
roughly the middle 66 of 108 units: a background (the blue tile, edge to edge) and a foreground (the white logo,
small enough to survive any crop). Older phones get the plain tile."""
import re
import subprocess
from pathlib import Path

HERE = Path(__file__).resolve().parent
RES = HERE / 'app' / 'src' / 'main' / 'res'
svg = (HERE.parent / 'icon.svg').read_text(encoding='utf-8')
defs = re.search(r'<defs>.*?</defs>', svg, re.S)[0].replace('y2="1"', 'y2="1" gradientUnits="objectBoundingBox"')
logo = re.search(r'<g transform="[^"]*"(.*?)</g>', svg, re.S)[1]


def png(svg_text, px, out):
    out.parent.mkdir(parents=True, exist_ok=True)
    data = subprocess.run(['rsvg-convert', '-w', str(px), '-h', str(px)], input=svg_text.encode(), capture_output=True, check=True).stdout
    out.write_bytes(data)
    print(out.relative_to(HERE), len(data) // 1024, 'KB')


scale = 44 / 24   # the logo is 24 units across; 44 of the 108 keeps it inside every launcher's crop
half = 12 * scale
png(f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 108 108">{defs}<rect width="108" height="108" fill="url(#tile)"/></svg>',
    432, RES / 'drawable-nodpi' / 'ic_launcher_background.png')
png(f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 108 108"><g transform="translate({54 - half} {54 - half + 0.8}) '
    f'scale({scale})"{logo}</g></svg>', 432, RES / 'drawable-nodpi' / 'ic_launcher_foreground.png')
png(svg, 192, RES / 'mipmap-xxxhdpi' / 'ic_launcher.png')
