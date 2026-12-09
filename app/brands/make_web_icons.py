#!/usr/bin/env python3
"""Fix 12 — web-app icons for a brand (iPhone home screen, browser tab, Android "install").
   python3 brands/make_web_icons.py <brand>      (needs Pillow: pip install pillow)
Reads brands/<brand>/icon.png (1024², opaque), icon_fg.png (mark, transparent), logo.png and brand.env
(BRAND_PAPER), writes brands/<brand>/web/. iOS needs icons WITHOUT transparency."""
import os, re, sys
from PIL import Image

b = os.path.join(os.path.dirname(__file__), sys.argv[1])
out = os.path.join(b, 'web'); os.makedirs(out, exist_ok=True)
m = re.search(r'BRAND_PAPER="#([0-9A-Fa-f]{6})"', open(os.path.join(b, 'brand.env'), encoding='utf-8').read())
paper = tuple(int(m.group(1)[i:i + 2], 16) for i in (0, 2, 4)) if m else (255, 255, 255)
icon = Image.open(os.path.join(b, 'icon.png')).convert('RGB')
for size, name in [(192, 'Icon-192.png'), (512, 'Icon-512.png'), (180, 'apple-touch-icon.png'), (32, 'favicon.png')]:
    icon.resize((size, size), Image.LANCZOS).save(os.path.join(out, name), optimize=True)
fg = Image.open(os.path.join(b, 'icon_fg.png' if os.path.exists(os.path.join(b, 'icon_fg.png')) else 'icon.png')).convert('RGBA')
for size in (192, 512):  # maskable: content inside the central 80 % safe zone
    bg = Image.new('RGBA', (size, size), paper + (255,))
    inner = int(size * 0.8)
    bg.alpha_composite(fg.resize((inner, inner), Image.LANCZOS), ((size - inner) // 2, (size - inner) // 2))
    bg.convert('RGB').save(os.path.join(out, f'Icon-maskable-{size}.png'), optimize=True)
logo = os.path.join(b, 'logo.png') if os.path.exists(os.path.join(b, 'logo.png')) else os.path.join(b, 'icon.png')
Image.open(logo).convert('RGBA').resize((256, 256), Image.LANCZOS).save(os.path.join(out, 'splash-logo.png'), optimize=True)
print('wrote', sorted(os.listdir(out)))
