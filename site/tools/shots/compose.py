#!/usr/bin/env python3
"""Wraps offscreen renders in dark Quick Look or app window chrome at 1600 x 1000 (2x) and saves them as WebP.
  compose.py window <raw.png> <title> <out.webp>
  compose.py finder <thumbs-dir> <out.webp> <file:badge>...
  compose.py app <raw.png> <out.webp>      the settings window as dikiz-host-tool drew it, with its own title strip
"""
import os, sys
from PIL import Image, ImageDraw, ImageFont

W, H, BAR = 1600, 1000, 84
BG, BAR_BG, TEXT = (30, 30, 32), (44, 44, 46), (226, 226, 228)
SF = "/System/Library/Fonts/SFNS.ttf"

def font(size, weight=None):
    f = ImageFont.truetype(SF, size)
    # variation axis order for SF Pro: wdth, opsz, GRAD, wght
    f.set_variation_by_axes([100, min(max(size / 2, 17), 96), 400, weight or 400])
    return f

def frame(title):
    im = Image.new("RGB", (W, H), BG)
    d = ImageDraw.Draw(im)
    d.rectangle([0, 0, W, BAR], fill=BAR_BG)
    d.line([0, BAR, W, BAR], fill=(10, 10, 12), width=2)
    for x, c in ((52, (255, 95, 87)), (92, (254, 188, 46)), (132, (40, 200, 64))):
        d.ellipse([x - 12, 42 - 12, x + 12, 42 + 12], fill=c)
    f = font(28, 600)
    w = d.textlength(title, font=f)
    d.text(((W - w) / 2, 42), title, font=f, fill=TEXT, anchor="lm")
    return im, d

def save(im, out):
    os.makedirs(os.path.dirname(out), exist_ok=True)
    for q in (82, 76, 70, 62):
        im.save(out, "WEBP", quality=q, method=6)
        if os.path.getsize(out) <= 190 * 1024:
            break
    print(out, im.size, os.path.getsize(out) // 1024, "KB", "q", q)

def window(raw, title, out):
    im, _ = frame(title)
    content = Image.open(raw).convert("RGBA")
    if content.size != (W, H - BAR):
        content = content.resize((W, H - BAR), Image.LANCZOS)
    base = Image.new("RGBA", content.size, BG + (255,))
    base.alpha_composite(content)
    im.paste(base.convert("RGB"), (0, BAR))
    save(im, out)

def finder(thumbs, out, items):
    im, d = frame("Finder")
    cols, rows = 4, 2
    cw, ch = W / cols, (H - BAR) / rows
    label = font(24, 500)
    badge_font = font(22, 700)
    for i, item in enumerate(items):
        name, badge = item.split(":")
        t = Image.open(os.path.join(thumbs, name + ".png")).convert("RGBA")
        scale = min(300 / t.width, 300 / t.height)
        t = t.resize((round(t.width * scale), round(t.height * scale)), Image.LANCZOS)
        cx = cw * (i % cols) + cw / 2
        top = BAR + ch * (i // cols) + 40
        x, y = round(cx - t.width / 2), round(top + (300 - t.height))
        # blurred drop shadow under each thumbnail, approximating Finder's icon view
        sh = Image.new("RGBA", (t.width + 24, t.height + 24), (0, 0, 0, 0))
        ImageDraw.Draw(sh).rounded_rectangle([12, 16, t.width + 12, t.height + 14], radius=6, fill=(0, 0, 0, 110))
        from PIL import ImageFilter
        sh = sh.filter(ImageFilter.GaussianBlur(7))
        im.paste(sh, (x - 12, y - 12), sh)
        im.paste(t, (x, y), t)
        if badge and badge != "-":
            bw = d.textlength(badge, font=badge_font) + 20
            bx, by = cx - bw / 2, y + t.height - 46
            d.rounded_rectangle([bx, by, bx + bw, by + 32], radius=7, fill=(92, 96, 104))
            d.text((cx, by + 16), badge, font=badge_font, fill=(255, 255, 255), anchor="mm")
        lw = d.textlength(name, font=label)
        d.text((cx - lw / 2, top + 318), name, font=label, fill=TEXT)
    save(im, out)

def app(raw, out):
    # dikiz-host-tool shot already draws the whole window (strip, traffic lights, sidebar card) opaque at 2x; the site
    # rounds its corners and adds the shadow (.shot img), so the picture is saved as it is.
    save(Image.open(raw).convert("RGB"), out)

if sys.argv[1] == "window":
    window(sys.argv[2], sys.argv[3], sys.argv[4])
elif sys.argv[1] == "app":
    app(sys.argv[2], sys.argv[3])
else:
    finder(sys.argv[2], sys.argv[3], sys.argv[4:])
