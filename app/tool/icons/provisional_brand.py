#!/usr/bin/env python3
"""Ships the provisional Chobomaru (tanuki head) icon and mark from the approved source set.

    python3 tool/icons/provisional_brand.py [SOURCE_DIR]     (needs Pillow; run from the project root)

SOURCE_DIR (default: $CHOBO_BRAND_ICON_DIR; the design files are not in this repository) holds icon-{1024,180,...,20}.png
(RGB, no alpha, background #1A524C) and head-cutout-1024.png (RGBA, transparent). It is read only.
Writes:
  ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-*.png   byte copies of the source icons
  android/app/src/main/res/mipmap-*/ic_launcher.png              icon-1024 downscaled (Lanczos), RGB
  assets/brand/{,2.0x/,3.0x/}mark.png                            head-cutout-1024 downscaled to
                                                                 Brand.markSize (131 x 128 pt) at 1x/2x/3x
Then re-render the launch picture: flutter test tool/splash/render_launch_mark_test.dart --plain-name lockup
test/ui/app_icon_test.dart checks the shipped icon set; test/ui/brand_test.dart the mark and the lockup.
"""
import os
import shutil
import sys
from pathlib import Path

from PIL import Image

if len(sys.argv) < 2 and not os.environ.get('CHOBO_BRAND_ICON_DIR'):
    sys.exit('usage: provisional_brand.py SOURCE_DIR (or set CHOBO_BRAND_ICON_DIR)')
SRC = Path(sys.argv[1] if len(sys.argv) > 1 else os.environ['CHOBO_BRAND_ICON_DIR'])
IOS = Path('ios/Runner/Assets.xcassets/AppIcon.appiconset')

# Contents.json filename -> source file (pixel size)
IOS_ICONS = {
    'Icon-App-20x20@1x.png': 20, 'Icon-App-20x20@2x.png': 40, 'Icon-App-20x20@3x.png': 60,
    'Icon-App-29x29@1x.png': 29, 'Icon-App-29x29@2x.png': 58, 'Icon-App-29x29@3x.png': 87,
    'Icon-App-40x40@1x.png': 40, 'Icon-App-40x40@2x.png': 80, 'Icon-App-40x40@3x.png': 120,
    'Icon-App-60x60@2x.png': 120, 'Icon-App-60x60@3x.png': 180,
    'Icon-App-76x76@1x.png': 76, 'Icon-App-76x76@2x.png': 152,
    'Icon-App-83.5x83.5@2x.png': 167, 'Icon-App-1024x1024@1x.png': 1024,
}
ANDROID = {'mdpi': 48, 'hdpi': 72, 'xhdpi': 96, 'xxhdpi': 144, 'xxxhdpi': 192}
MARK = (131, 128)  # Brand.markSize (lib/ui/brand.dart)


def main():
    for name, px in IOS_ICONS.items():
        src = SRC / f'icon-{px}.png'
        im = Image.open(src)
        assert im.mode == 'RGB' and im.size == (px, px), (src, im.mode, im.size)
        shutil.copyfile(src, IOS / name)

    icon = Image.open(SRC / 'icon-1024.png')
    assert icon.mode == 'RGB'
    for density, px in ANDROID.items():
        icon.resize((px, px), Image.LANCZOS).save(f'android/app/src/main/res/mipmap-{density}/ic_launcher.png', optimize=True)

    head = Image.open(SRC / 'head-cutout-1024.png')
    assert head.mode == 'RGBA'
    premul = head.convert('RGBa')  # resample premultiplied: no dark fringe at the transparent edge
    for scale, out in [(1, 'assets/brand/mark.png'), (2, 'assets/brand/2.0x/mark.png'), (3, 'assets/brand/3.0x/mark.png')]:
        size = (MARK[0] * scale, MARK[1] * scale)
        Path(out).parent.mkdir(parents=True, exist_ok=True)
        premul.resize(size, Image.LANCZOS).convert('RGBA').save(out, optimize=True)


if __name__ == '__main__':
    main()
