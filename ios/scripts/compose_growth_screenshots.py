"""Frame authentic simulator captures with App Store marketing typography.

Requires Pillow. Screens remain unmodified apart from proportional scaling and
rounded outer corners. Source PNGs and export dimensions stay in the manifest.
"""
import argparse
import hashlib
import json
import math
from functools import lru_cache
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

SHOTS = [
    ("01-paint", "Paint every\ntile", "Swipe. Roll. Find your flow.", "#90F0D2"),
    ("02-perfect", "Find the\nperfect route", "A shortest-path challenge in every maze.", "#F9D58B"),
    ("03-daily", "A fresh challenge\nevery day", "One daily maze. A new reason to play.", "#AE9CFF"),
    ("04-timed", "Beat the clock", "Keep rolling through Time Rush.", "#90F0D2"),
    ("05-world", "Change the\nscenery", "Four worlds. Your favorite way to play.", "#F9D58B"),
    ("06-collection", "Make it\nyour own", "Earn coins. Collect colorful balls.", "#AE9CFF"),
]
FONT = "/System/Library/Fonts/Supplemental/Arial Bold.ttf"
REGULAR = "/System/Library/Fonts/Supplemental/Arial.ttf"


@lru_cache(maxsize=24)
def font(size: int, bold: bool = True) -> ImageFont.FreeTypeFont:
    return ImageFont.truetype(FONT if bold else REGULAR, size)


@lru_cache(maxsize=1)
def background(width: int, height: int) -> Image.Image:
    # Smooth dusk tones taken from the app's existing violet visual language.
    small = Image.new("RGB", (width // 4, height // 4))
    pixels = small.load()
    assert pixels is not None
    horizontal = [((x / small.width - .8) / .8) ** 2 for x in range(small.width)]
    for y in range(small.height):
        vertical = ((y / small.height - .65) / .55) ** 2
        for x, distance in enumerate(horizontal):
            glow = math.exp(-(distance + vertical) * 2)
            pixels[x, y] = (int(15 + 26 * glow), int(13 + 22 * glow), int(35 + 62 * glow))
    return small.resize((width, height), Image.Resampling.BICUBIC).convert("RGBA")


def compose(source: Path, output: Path, shot: tuple[str, str, str, str], family: str) -> dict[str, str | int]:
    if family == "iphone":
        width, height, left, top = 1320, 2868, 112, 74
        brand_size, title_size, subline_size = 32, 116, 41
        title_y, subline_y, shot_width, radius = 162, 452, 1034, 76
    else:
        width, height, left, top = 2064, 2752, 155, 90
        brand_size, title_size, subline_size = 40, 140, 47
        title_y, subline_y, shot_width, radius = 195, 535, 1510, 44
    _, title, subline, accent = shot
    canvas = background(width, height).copy()
    draw = ImageDraw.Draw(canvas)
    draw.rounded_rectangle((left, top, left + 12, top + brand_size), radius=5, fill=accent)
    draw.text((left + 30, top - 2), "PRISM ROLL", font=font(brand_size), fill="#E6DFFF")
    while max(draw.textlength(line, font=font(title_size)) for line in title.splitlines()) > width - 2 * left:
        title_size -= 1
    draw.multiline_text((left - 4, title_y), title, font=font(title_size), fill="#FFFFFF", spacing=4)
    draw.text((left, subline_y), subline, font=font(subline_size, False), fill="#BDB7D2")
    with Image.open(source) as raw:
        image = raw.convert("RGB")
    shot_height = round(image.height * shot_width / image.width)
    image = image.resize((shot_width, shot_height), Image.Resampling.LANCZOS)
    x, y = (width - shot_width) // 2, (height - shot_height - 66)
    shadow = Image.new("RGBA", canvas.size)
    shadow_draw = ImageDraw.Draw(shadow)
    shadow_draw.rounded_rectangle((x - 15, y + 12, x + shot_width + 15, y + shot_height + 35),
                                 radius=radius + 18, fill=(0, 0, 0, 180))
    canvas = Image.alpha_composite(canvas, shadow.filter(ImageFilter.GaussianBlur(35)))
    draw = ImageDraw.Draw(canvas)
    draw.rounded_rectangle((x - 5, y - 5, x + shot_width + 5, y + shot_height + 5),
                           radius=radius + 4, fill="#675A89")
    mask = Image.new("L", image.size)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, shot_width, shot_height), radius=radius, fill=255)
    canvas.paste(image, (x, y), mask)
    output.parent.mkdir(parents=True, exist_ok=True)
    canvas.convert("RGB").save(output, quality=98, subsampling=0)
    return {"file": str(output), "source": str(source), "width": width, "height": height,
            "headline": title.replace("\n", " "), "sha256": hashlib.sha256(output.read_bytes()).hexdigest()}


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("root", type=Path)
    folder = parser.parse_args().root / "screenshots"
    manifest = []
    for family in ("iphone", "ipad"):
        for shot in SHOTS:
            source = folder / "raw" / family / (shot[0] + ".png")
            if source.exists():
                output = folder / family / (shot[0] + ".jpg")
                manifest.append(compose(source, output, shot, family))
    if not manifest:
        parser.error(f"No matching PNG captures under {folder / 'raw'}")
    (folder / "composition-manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
    sheet = Image.new("RGB", (264 * min(6, len(manifest)), 574 * math.ceil(len(manifest) / 6)), "#0F0D23")
    for index, entry in enumerate(manifest):
        with Image.open(str(entry["file"])) as image:
            image.thumbnail((264, 574), Image.Resampling.LANCZOS)
            sheet.paste(image, ((index % 6) * 264, (index // 6) * 574))
    sheet.save(folder / "contact-sheet.jpg", quality=94)
    print(f"Composed {len(manifest)} screenshots")


if __name__ == "__main__":
    main()
