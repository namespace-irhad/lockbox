import json
import math
import random
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
ICON_SET = ROOT / "macos/Lockbox/Assets.xcassets/AppIcon.appiconset"
MARK_SET = ROOT / "macos/Lockbox/Assets.xcassets/SealMark.imageset"

SLATE = (20, 23, 28)
MINT = (139, 196, 173)
GRID = 256
PLATE_RATIO = 824 / 1024
CORNER_RATIO = 0.225
GRAIN_STRENGTH = 0.10
SEAL_SEED = 11

BAYER8 = [
    [0, 32, 8, 40, 2, 34, 10, 42], [48, 16, 56, 24, 50, 18, 58, 26],
    [12, 44, 4, 36, 14, 46, 6, 38], [60, 28, 52, 20, 62, 30, 54, 22],
    [3, 35, 11, 43, 1, 33, 9, 41], [51, 19, 59, 27, 49, 17, 57, 25],
    [15, 47, 7, 39, 13, 45, 5, 37], [63, 31, 55, 23, 61, 29, 53, 21],
]
DENSITY = {0: 0, 1: 4, 2: 16, 3: 32, 4: 64}
WAX_STEPS = [(0.55, 4), (0.8, 3), (1.3, 2)]
PLATE_STEPS = [(0.9, 4), (1.15, 3), (2.0, 2)]


def seal_outline(cx, cy, r):
    rng = random.Random(SEAL_SEED)
    harmonics = [(k, rng.uniform(0.02, 0.04), rng.uniform(0, 2 * math.pi)) for k in (2, 3, 5)]
    points = []
    for i in range(360):
        t = 2 * math.pi * i / 360
        radius = r * (1 + sum(a * math.sin(k * t + p) for k, a, p in harmonics))
        points.append((cx + radius * math.cos(t), cy + radius * math.sin(t)))
    return points


def silhouette(size):
    s = size * 4
    img = Image.new("L", (s, s), 0)
    d = ImageDraw.Draw(img)
    cx = cy = s / 2
    d.polygon(seal_outline(cx, cy, s * 0.34), fill=255)
    ring = s * 0.23
    inner = ring - s * 0.028
    d.ellipse((cx - ring, cy - ring, cx + ring, cy + ring), fill=0)
    d.pieslice((cx - ring - 2, cy - ring - 2, cx + ring + 2, cy + ring + 2), start=-99, end=-81, fill=255)
    d.ellipse((cx - inner, cy - inner, cx + inner, cy + inner), fill=255)
    d.rounded_rectangle((cx - s * 0.012, cy - ring - s * 0.02, cx + s * 0.012, cy - ring + s * 0.05), radius=s * 0.012, fill=0)
    key = s * 0.06
    ky = cy - s * 0.035
    d.ellipse((cx - key, ky - key, cx + key, ky + key), fill=0)
    d.polygon(
        [(cx - key * 0.5, ky + key * 0.45), (cx + key * 0.5, ky + key * 0.45),
         (cx + key * 0.95, ky + key * 2.6), (cx - key * 0.95, ky + key * 2.6)],
        fill=0,
    )
    return img.resize((size, size), Image.LANCZOS).point(lambda v: 255 if v > 128 else 0)


def diagonal(size, steps):
    layer = Image.new("L", (size, size), 1)
    px = layer.load()
    for y in range(size):
        for x in range(size):
            d = (x + y) / size
            px[x, y] = next((tone for limit, tone in steps if d < limit), 1)
    return layer


def band_up(mask, px):
    return ImageChops.subtract(mask, ImageChops.offset(mask, 0, px))


def band_down(mask, px):
    return ImageChops.subtract(mask, ImageChops.offset(mask, 0, -px))


def tone_map(size):
    px = max(1, round(2 * size / GRID))
    shape = silhouette(size)
    layer = diagonal(size, WAX_STEPS)
    plate = Image.new("L", (size, size), 0)
    radius = size * 0.23 - size * 0.028
    ImageDraw.Draw(plate).ellipse((size / 2 - radius, size / 2 - radius, size / 2 + radius, size / 2 + radius), fill=255)
    layer.paste(diagonal(size, PLATE_STEPS), mask=plate)
    tones = Image.new("L", (size, size), 0)
    tones.paste(layer, mask=shape)
    tones.paste(4, mask=band_up(shape, px))
    tones.paste(2, mask=band_down(shape, 4 * px))
    return tones


def dither(tones):
    size = tones.size[0]
    dots = Image.new("L", (size, size), 0)
    source, target = tones.load(), dots.load()
    for y in range(size):
        for x in range(size):
            if BAYER8[y % 8][x % 8] < DENSITY[source[x, y]]:
                target[x, y] = 255
    return dots


def flat(tones):
    return tones.point(lambda v: DENSITY.get(v, 0) * 255 // 64)


def grain(size):
    rng = random.Random(1)
    tile = Image.new("L", (128, 128))
    tile.putdata([rng.randint(0, 110) for _ in range(128 * 128)])
    noise = Image.new("L", (size, size))
    for y in range(0, size, 128):
        for x in range(0, size, 128):
            noise.paste(tile.rotate(90 * ((x // 128 + y // 128) % 4)), (x, y))
    return noise.point(lambda v: int(v * GRAIN_STRENGTH))


def paper(size):
    return ImageChops.screen(Image.new("RGB", (size, size), SLATE), Image.merge("RGB", [grain(size)] * 3))


def mark_alpha(plate):
    if plate >= 512:
        factor = plate // GRID
        small = plate // factor
        dots = dither(tone_map(small)).resize((small * factor, small * factor), Image.NEAREST)
        out = Image.new("L", (plate, plate), 0)
        out.paste(dots, ((plate - dots.width) // 2, (plate - dots.height) // 2))
        return out
    if plate >= 96:
        return dither(tone_map(plate))
    return flat(tone_map(plate))


def icon(size):
    plate = round(size * PLATE_RATIO)
    inset = (size - plate) // 2
    face = paper(plate)
    face.paste(Image.new("RGB", (plate, plate), MINT), mask=mark_alpha(plate))
    squircle = Image.new("L", (size, size), 0)
    ImageDraw.Draw(squircle).rounded_rectangle(
        (inset, inset, inset + plate - 1, inset + plate - 1), radius=round(plate * CORNER_RATIO), fill=255
    )
    out = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    out.paste(face, (inset, inset))
    out.putalpha(squircle)
    return out


def mark(size):
    out = Image.new("RGBA", (size, size), (255, 255, 255, 0))
    out.putalpha(mark_alpha(size))
    return out


if __name__ == "__main__":
    for points in (16, 32, 128, 256, 512):
        icon(points).save(ICON_SET / f"icon_{points}x{points}.png")
        icon(points * 2).save(ICON_SET / f"icon_{points}x{points}@2x.png")
    MARK_SET.mkdir(exist_ok=True)
    (MARK_SET / "Contents.json").write_text(json.dumps({
        "images": [
            {"filename": "SealMark1x.png", "idiom": "universal", "scale": "1x"},
            {"filename": "SealMark.png", "idiom": "universal", "scale": "2x"},
        ],
        "info": {"author": "xcode", "version": 1},
        "properties": {"template-rendering-intent": "template"},
    }, indent=2) + "\n")
    mark(512).save(MARK_SET / "SealMark1x.png")
    mark(1024).save(MARK_SET / "SealMark.png")
    print("rendered")
