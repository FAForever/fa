"""Draws the textures of the replay timeline (lua/ui/game/replay_timeline_look.lua).

    python scripts/generate-replay-timeline-textures.py [preview.png] [textures.scd]

With the game's textures.scd it also draws the faction icons.

They are white with an alpha channel, and get their colour in the game from `Bitmap:SetColorMask`, so one set serves all
four faction skins. They are drawn at twice their size in the interface: sharp up to a UI scale of 200%, and averaged by
the texture filter at 100%. Needs numpy and Pillow. docs/development/classic-ui.md says how they are used.
"""

import io
import struct
import sys
import zipfile
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

OUT = Path(__file__).resolve().parent.parent / "textures/ui/common/game/replay-timeline"
SCALE = 2  # pixels for each interface unit
made = {}


def save(name, alpha, light=None):
    """Writes an uncompressed A8R8G8B8 file. `light` (0 to 1) shades the white."""
    alpha = np.clip(alpha, 0, 1)
    height, width = alpha.shape
    assert width % 4 == 0 and height % 4 == 0, (name, width, height)
    light = np.ones_like(alpha) if light is None else np.broadcast_to(np.clip(light, 0, 1), alpha.shape)
    rgb = np.rint(light * 255).astype(np.uint8)
    pixels = np.dstack([rgb, rgb, rgb, np.rint(alpha * 255).astype(np.uint8)])
    header = struct.pack("<4s7I44x", b"DDS ", 124, 0x100F, height, width, width * 4, 0, 0)
    header += struct.pack("<2I4s5I", 32, 0x41, b"\0\0\0\0", 32, 0xFF0000, 0xFF00, 0xFF, 0xFF000000)
    header += struct.pack("<5I", 0x1000, 0, 0, 0, 0)
    assert len(header) == 128
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / f"{name}.dds").write_bytes(header + pixels.tobytes())
    made[name] = pixels


def grid(width, height):
    """The pixels' middles, in interface units."""
    x = (np.arange(int(width * SCALE)) + 0.5) / SCALE
    y = (np.arange(int(height * SCALE)) + 0.5) / SCALE
    return np.meshgrid(x, y)


def box(size, outset, radius):
    """The distance to a rounded square `outset` units inside a texture of `size` units, negative inside."""
    x, y = grid(size, size)
    half = size / 2 - outset
    dx = np.abs(x - size / 2) - (half - radius)
    dy = np.abs(y - size / 2) - (half - radius)
    return np.hypot(np.maximum(dx, 0), np.maximum(dy, 0)) + np.minimum(np.maximum(dx, dy), 0) - radius


def cover(distance):
    """How much of a pixel lies inside, for a smooth edge."""
    return np.clip(0.5 - distance * SCALE, 0, 1)


def line(distance, width=1.0):
    return cover(distance) * (1 - cover(distance + width))


# --- Boxes, cut into nine parts by `Slice`: the size, the corner and how far they reach out of the control are there too

def boxes():
    # panel: 8 units round
    size, y = 48, grid(48, 48)[1] / 48
    save("panel-fill", cover(box(size, 0, 8)))
    save("panel-line", line(box(size, 0, 8)) * (1.0 - 0.65 * y))
    distance = box(88, 22, 8)
    save("panel-shadow", 0.75 * np.exp(-np.maximum(distance, 0) ** 2 / (2 * 8.0**2)) * np.clip(distance + 3, 0, 1),
         np.zeros((176, 176)))
    # button: 4 units round
    size, y = 24, grid(24, 24)[1] / 24
    save("button-fill", cover(box(size, 0, 4)), 1.0 - 0.5 * y)
    save("button-line", line(box(size, 0, 4)) * (1.0 - 0.5 * y))
    distance = box(40, 10, 4)
    save("button-glow", 0.8 * np.exp(-np.maximum(distance, 0) / 2.8) * np.clip(distance + 1, 0, 1)
         * np.clip((10 - distance) / 4, 0, 1))
    # the groove: dark, with a shadow at its top and light at its lower edge
    size, y = 16, grid(16, 16)[1] / 16
    distance = box(size, 0, 3)
    save("groove-line", line(distance) * (0.25 + 0.75 * y))
    # a moment's tile, 20 units and one of them around it
    distance = box(24, 2, 4)
    y = grid(24, 24)[1] / 24
    save("tile-fill", cover(distance), 1.0 - 0.45 * y)
    save("tile-line", line(distance, 1.25))


# --- Light, stretched as a whole

def lights():
    x, y = grid(128, 32)
    save("sheen", np.exp(-((x - 64) / 34) ** 2) * (1 - y / 32) ** 2)
    x, y = grid(128, 4)
    save("edge", np.exp(-((x - 64) / 26) ** 2) * np.exp(-((y - 2) / 0.8) ** 2))
    x, y = grid(64, 4)
    save("sweep", np.exp(-((x - 32) / 13) ** 2) * np.clip((32 - np.abs(x - 32)) / 6, 0, 1))
    x, y = grid(32, 8)
    ends = np.clip((16 - np.abs(x - 16)) / 9, 0, 1)
    save("underline", ends * np.clip(np.exp(-((y - 5) / 0.75) ** 2) + 0.35 * np.exp(-((y - 5) / 2.2) ** 2), 0, 1)
         * np.clip((8 - y) / 2, 0, 1))
    x, y = grid(4, 8)
    save("wire", np.clip(np.exp(-((y - 4) / 0.8) ** 2) + 0.3 * np.exp(-((y - 4) / 2) ** 2), 0, 1)
         * np.clip((4 - np.abs(y - 4)) / 1.5, 0, 1))
    x, y = grid(16, 32)
    save("beam", np.clip(np.exp(-((x - 8) / 0.6) ** 2) + 0.28 * np.exp(-((x - 8) / 3) ** 2), 0, 1)
         * np.clip((8 - np.abs(x - 8)) / 3, 0, 1) * np.clip(y / 10, 0, 1))
    x, y = grid(4, 4)
    save("level", np.ones_like(x), 1.0 - 0.45 * (y / 4))
    x, y = grid(128, 4)
    save("row", (1 - x / 128) ** 1.6)
    x, y = grid(4, 32)
    save("wave", np.clip(1 - np.abs(y - 16) / 16, 0, 1) ** 0.8)
    save("area", np.clip(1 - y / 32, 0, 1) ** 1.3)
    x, y = grid(32, 32)
    r = np.hypot(x - 16, y - 16)
    save("halo", np.exp(-((r / 6) ** 2)) * np.clip((16 - r) / 6, 0, 1))
    x, y = grid(6, 6)
    save("dot", cover(np.hypot(x - 3, y - 3) - 2))


# --- Signs: 20 units square, drawn large and averaged down

def sign(name, draw, size=20):
    zoom = 16
    image = Image.new("L", (size * SCALE * zoom,) * 2, 0)
    pen = ImageDraw.Draw(image)
    unit = SCALE * zoom

    def at(points):
        return [(x * unit, y * unit) for x, y in points]

    class Pen:
        def poly(self, points, fill=255):
            pen.polygon(at(points), fill=fill)

        def rect(self, x0, y0, x1, y1, radius=0.6, fill=255):
            pen.rounded_rectangle([x0 * unit, y0 * unit, x1 * unit, y1 * unit], radius * unit, fill=fill)

        def disc(self, x, y, rx, ry=None, fill=255):
            ry = ry or rx
            pen.ellipse([(x - rx) * unit, (y - ry) * unit, (x + rx) * unit, (y + ry) * unit], fill=fill)

        def path(self, points, width, fill=255):
            points = at(points)
            pen.line(points, fill=fill, width=int(width * unit), joint="curve")
            for x, y in points:
                r = width * unit / 2
                pen.ellipse([x - r, y - r, x + r, y + r], fill=fill)

    draw(Pen())
    pixels = np.asarray(image, dtype=np.float64) / 255
    side = size * SCALE
    save(name, pixels.reshape(side, zoom, side, zoom).mean(axis=(1, 3)))


def lens(width, height, count=48):
    """An eye's outline around (10, 10)."""
    xs = np.linspace(-1, 1, count)
    top = [(10 + x * width, 10 - height * (1 - x * x)) for x in xs]
    return top + [(x, 20 - y) for x, y in reversed(top)]


def signs():
    sign("sign-play", lambda p: (p.poly([(6.6, 4.6), (15.4, 10), (6.6, 15.4)]), p.path([(6.6, 4.6), (15.4, 10), (6.6, 15.4), (6.6, 4.6)], 0.9)))
    sign("sign-pause", lambda p: (p.rect(5.6, 4.4, 8.6, 15.6), p.rect(11.4, 4.4, 14.4, 15.6)))
    sign("sign-next", lambda p: (p.poly([(5, 5.4), (12.4, 10), (5, 14.6)]), p.path([(5, 5.4), (12.4, 10), (5, 14.6), (5, 5.4)], 0.8), p.rect(13.4, 5, 15.4, 15)))
    sign("sign-prev", lambda p: (p.poly([(15, 5.4), (7.6, 10), (15, 14.6)]), p.path([(15, 5.4), (7.6, 10), (15, 14.6), (15, 5.4)], 0.8), p.rect(4.6, 5, 6.6, 15)))
    sign("sign-up", lambda p: p.path([(5.6, 12.4), (10, 8), (14.4, 12.4)], 1.7))
    sign("sign-down", lambda p: p.path([(5.6, 8), (10, 12.4), (14.4, 8)], 1.7))
    sign("sign-eye", lambda p: (p.poly(lens(8.4, 5.6)), p.poly(lens(6.6, 4.1), 0), p.disc(10, 10, 2.7), p.disc(10.9, 9.1, 0.8, fill=0)))
    sign("sign-eye-closed", lambda p: (p.poly(lens(8.4, 5.6)), p.poly(lens(6.6, 4.1), 0), p.disc(10, 10, 2.7), p.path([(4.4, 16.4), (16.4, 4.4)], 3.4, 0), p.path([(4.2, 15.8), (15.8, 4.2)], 1.5)))

    def pin(filled):
        def draw(p):
            p.rect(6, 3.4, 14, 5.4, 0.9)
            p.poly([(7.4, 5), (12.6, 5), (12.9, 9.2), (15, 11.8), (5, 11.8), (7.1, 9.2)])
            p.path([(5.3, 11.7), (14.7, 11.7)], 1)
            p.path([(10, 12), (10, 16.8)], 1.4)
            if not filled:
                p.poly([(8.7, 5.4), (11.3, 5.4), (11.6, 9.6), (12.6, 10.9), (7.4, 10.9), (8.4, 9.6)], 0)
        return draw

    sign("sign-pinned", pin(True))
    sign("sign-pin", pin(False))

    def ender(p):
        # a heavy gun on its mount, as the Mavor
        p.path([(8.2, 10.6), (16.2, 4.2)], 3)
        p.path([(14.6, 3), (17.4, 6.4)], 1.5)
        p.disc(7.6, 11, 4)
        p.disc(7.6, 11, 1.4, fill=0)
        p.poly([(4.4, 12.6), (11, 12.6), (13.4, 17), (2.4, 17)])
        p.rect(2.2, 14.9, 13.6, 15.5, 0, 0)

    sign("sign-ender", ender)


def factions(archive):
    """The game's faction icons in white, so a player's can have the army's colour: from the 60 pixel ones in the game's
    textures.scd. One of 20 pixels, drawn pixel for pixel at a UI scale of 100%, and one of 40 for the larger scales."""
    with zipfile.ZipFile(archive) as files:
        names = {name.lower(): name for name in files.namelist()}
        for faction in ("uef", "aeon", "cybran", "seraphim"):
            path = f"textures/ui/common/faction_icon-lg/{faction}_ico.dds"
            # FAF's own first: its Seraphim emblem is the right way round, the game's is mirrored
            ours = OUT.parents[4] / path
            data = ours.read_bytes() if ours.exists() else files.read(names[path])
            icon = Image.open(io.BytesIO(data)).convert("RGBA").getchannel("A")
            icon = icon.crop(icon.point(lambda a: 255 if a > 24 else 0).getbbox())
            for suffix, side, contrast in (("", 40, 1.8), ("-small", 20, 1.7)):
                ratio = (side - side // 10) / max(icon.size)
                size = [2 * round(length * ratio / 2) for length in icon.size]
                square = Image.new("L", (side, side), 0)
                square.paste(icon.resize(size, Image.BOX if side == 20 else Image.LANCZOS),
                             ((side - size[0]) // 2, (side - size[1]) // 2))
                # a steeper step from the inside to the outside, or the thin parts are grey at this size
                alpha = np.asarray(square, dtype=np.float64) / 255
                # the Seraphim's horns and arcs are thin: a little bolder
                middle = 0.4 if faction == "seraphim" and suffix else 0.5
                save(f"faction-{faction}{suffix}", (alpha - middle) * contrast + 0.5)


def preview(path):
    """All of them on the panel's dark, three times as large as in the interface."""
    sheet = Image.new("RGB", (1500, 1150), (20, 28, 34))
    pen = ImageDraw.Draw(sheet)
    x = y = tallest = 0
    for name, pixels in made.items():
        image = Image.fromarray(pixels, "RGBA")
        image = image.resize((image.width * 3 // 2, image.height * 3 // 2), Image.NEAREST)
        if x + max(image.width, 90) > sheet.width:
            x, y, tallest = 0, y + tallest + 18, 0
        pen.text((x, y), name, fill=(150, 170, 180))
        sheet.paste(image, (x, y + 14), image)
        x += max(image.width, 90) + 10
        tallest = max(tallest, image.height + 14)
    sheet.save(path)


if __name__ == "__main__":
    boxes()
    lights()
    signs()
    if len(sys.argv) > 2:
        factions(sys.argv[2])
    print(f"{len(made)} textures in {OUT}")
    if len(sys.argv) > 1:
        preview(sys.argv[1])
