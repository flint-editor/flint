#!/usr/bin/env python3
# Writes assets/icons/flint.icns: the mark of assets/icons/flint.svg on the macOS icon grid
# (an 824 px body with a soft shadow on a 1024 px canvas).
# usage: tools/flint-icon.py   (needs Pillow, and iconutil, part of macOS)
import os
import subprocess
import tempfile

from PIL import Image, ImageDraw, ImageFilter

BODY = (0xc2, 0x41, 0x0c)
# the shard of flint.svg in its 40 unit box: the whole stone, its left face, its upper left facet
FACES = [([(22, 6), (31, 17), (24, 34), (11, 27), (13, 13)], (0xff, 0xff, 0xff)),
         ([(22, 6), (24, 34), (11, 27), (13, 13)], (0xfb, 0xe4, 0xd8)),
         ([(22, 6), (20, 20), (13, 13)], (0xf4, 0xbf, 0xa6))]
K = 4       # drawn this many times larger, then scaled down


def render():
    n = 1024 * K
    body, edge, radius = 824 * K, 100 * K, 185 * K
    shadow = Image.new('L', (n, n), 0)
    ImageDraw.Draw(shadow).rounded_rectangle((edge, edge + 12 * K, edge + body, edge + body + 12 * K), radius, fill=82)
    shadow = shadow.resize((1024, 1024), Image.LANCZOS).filter(ImageFilter.GaussianBlur(11))
    icon = Image.new('RGBA', (n, n), (0, 0, 0, 0))
    d = ImageDraw.Draw(icon)
    d.rounded_rectangle((edge, edge, edge + body, edge + body), radius, fill=BODY + (255,))
    unit = body / 40
    for points, color in FACES:
        d.polygon([(edge + x * unit, edge + y * unit) for x, y in points], fill=color + (255,))
    icon = icon.resize((1024, 1024), Image.LANCZOS)
    out = Image.new('RGBA', (1024, 1024), (0, 0, 0, 0))
    out.putalpha(shadow)
    out.alpha_composite(icon)
    return out


def main():
    root = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')
    big = render()
    with tempfile.TemporaryDirectory() as tmp:
        iconset = os.path.join(tmp, 'flint.iconset')
        os.mkdir(iconset)
        for size in (16, 32, 128, 256, 512):
            for k in (1, 2):
                name = 'icon_%dx%d%s.png' % (size, size, '@2x' if k == 2 else '')
                big.resize((size * k, size * k), Image.LANCZOS).save(os.path.join(iconset, name))
        subprocess.check_call(['iconutil', '-c', 'icns', iconset, '-o',
                               os.path.join(root, 'assets', 'icons', 'flint.icns')])
    big.resize((256, 256), Image.LANCZOS).save(os.path.join(root, 'assets', 'icons', 'flint-256.png'))


if __name__ == '__main__':
    main()
