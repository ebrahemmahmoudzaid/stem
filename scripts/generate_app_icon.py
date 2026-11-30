"""Generate the SmartGrade Android launcher icons (legacy + adaptive) with Pillow.

    python scripts/generate_app_icon.py
Design: dark-blue -> light-blue gradient tile, a white answer sheet with the
4 black corner markers and bubble rows (some filled), and a green check badge.
"""
import os

from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RES = os.path.join(ROOT, "mobile", "android", "app", "src", "main", "res")
DARK, LIGHT, GREEN = (13, 42, 92), (79, 163, 224), (46, 158, 91)
S = 1024  # master resolution


def gradient(size):
    img = Image.new("RGB", (size, size))
    px = img.load()
    for y in range(size):
        for x in range(size):
            t = (x + y) / (2 * size)
            px[x, y] = tuple(int(LIGHT[i] * (1 - t) + DARK[i] * t) for i in range(3))
    return img


def draw_symbol(d: ImageDraw.ImageDraw, cx, cy, scale):
    """Sheet + check badge centred on (cx, cy); scale = sheet height in px."""
    h = scale
    w = h * 0.74
    x0, y0 = cx - w / 2 - h * 0.04, cy - h / 2
    d.rounded_rectangle([x0, y0, x0 + w, y0 + h], radius=h * 0.06, fill="white")
    m = h * 0.085  # corner markers
    for mx, my in [(x0 + h * .05, y0 + h * .05), (x0 + w - h * .05 - m, y0 + h * .05),
                   (x0 + h * .05, y0 + h - h * .05 - m), (x0 + w - h * .05 - m, y0 + h - h * .05 - m)]:
        d.rectangle([mx, my, mx + m, my + m], fill=DARK)
    r = h * 0.038
    filled = [1, 3, 0, 2, 1]
    for row in range(5):
        by = y0 + h * 0.26 + row * h * 0.12
        for col in range(4):
            bx = x0 + w * 0.24 + col * w * 0.18
            box = [bx - r, by - r, bx + r, by + r]
            if col == filled[row]:
                d.ellipse(box, fill=DARK)
            else:
                d.ellipse(box, outline=(120, 135, 160), width=max(1, int(h * 0.009)))
    br = h * 0.2  # check badge
    bx, by = x0 + w + h * 0.02, y0 + h * 0.86
    d.ellipse([bx - br - h * .03, by - br - h * .03, bx + br + h * .03, by + br + h * .03], fill="white")
    d.ellipse([bx - br, by - br, bx + br, by + br], fill=GREEN)
    lw = int(h * 0.055)
    d.line([(bx - br * .5, by + br * .02), (bx - br * .1, by + br * .42), (bx + br * .55, by - br * .4)],
           fill="white", width=lw, joint="curve")


def legacy_icon():
    tile = gradient(S).convert("RGBA")
    mask = Image.new("L", (S, S), 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, S - 1, S - 1], radius=S * 0.22, fill=255)
    out = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    out.paste(tile, (0, 0), mask)
    draw_symbol(ImageDraw.Draw(out), S / 2, S / 2, S * 0.66)
    return out


def adaptive_foreground():
    # 108dp canvas; keep the symbol inside the central 66dp safe zone
    out = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    draw_symbol(ImageDraw.Draw(out), S / 2, S / 2, S * 0.50)
    return out


def main():
    legacy, fg, bg = legacy_icon(), adaptive_foreground(), gradient(S)
    for dpi, (lsz, asz) in {"mdpi": (48, 108), "hdpi": (72, 162), "xhdpi": (96, 216),
                            "xxhdpi": (144, 324), "xxxhdpi": (192, 432)}.items():
        d = os.path.join(RES, f"mipmap-{dpi}")
        os.makedirs(d, exist_ok=True)
        legacy.resize((lsz, lsz), Image.LANCZOS).save(os.path.join(d, "ic_launcher.png"))
        fg.resize((asz, asz), Image.LANCZOS).save(os.path.join(d, "ic_launcher_foreground.png"))
        bg.resize((asz, asz), Image.LANCZOS).save(os.path.join(d, "ic_launcher_background.png"))
    any_dir = os.path.join(RES, "mipmap-anydpi-v26")
    os.makedirs(any_dir, exist_ok=True)
    xml = ('<?xml version="1.0" encoding="utf-8"?>\n'
           '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
           '    <background android:drawable="@mipmap/ic_launcher_background" />\n'
           '    <foreground android:drawable="@mipmap/ic_launcher_foreground" />\n'
           '    <monochrome android:drawable="@mipmap/ic_launcher_foreground" />\n'
           '</adaptive-icon>\n')
    with open(os.path.join(any_dir, "ic_launcher.xml"), "w") as f:
        f.write(xml)
    assets = os.path.join(ROOT, "mobile", "assets", "icon")
    os.makedirs(assets, exist_ok=True)
    legacy.resize((512, 512), Image.LANCZOS).save(os.path.join(assets, "smartgrade_icon_512.png"))
    print("Launcher icons written to", RES)


if __name__ == "__main__":
    main()
