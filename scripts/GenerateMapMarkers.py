"""Makes the icons on the custom lobby's map in every size they are drawn in.

    python scripts/GenerateMapMarkers.py <the game's gamedata/textures.scd>

The game's icons for deposits and wrecks are several times larger than the marks on the map. The engine leaves out
pixels when it shrinks a texture, so each mark looked different. These are the same icons, shrunk properly:
textures/ui/common/lobby/markers/<name>-<size>.dds. CustomLobbyScenarioPreview.lua picks the one it needs.

Civilians are drawn as the strategic icon of a neutral building looks in the game (icon_structure_generic_rest.dds):
a square in the colour of the civilian army (CivilianArmyColor in lua/GameColors.lua), darker below and on the right,
in a black frame.

A closed start spot is a red cross; one that spawns its mass points all the same is the deposit's icon with a small
cross in its corner. CustomLobbyMapPreview.lua puts them where the ACU of an open spot is.

Needs Pillow.
"""
import io
import os
import sys
import zipfile

from PIL import Image, ImageColor, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BASE = 'textures/ui/common/'
ICONS = {
    'mass': 'game/build-ui/icon-mass_bmp.dds',
    'hydro': 'game/build-ui/icon-energy_bmp.dds',
    'wreck': 'scx_menu/lan-game-lobby/mappreview/wreckage.dds',
}
SIZES = range(4, 21, 2)
CIVILIAN = 'burlywood'
SPOT_SIZES = range(16, 41, 4)     # 16 and 20, at the scales the interface can have
CLOSED = '#f0384f'                # the crimson of a closed seat in the list, lighter as it lies on a map
DETAIL = 16                       # drawn so many times larger, then shrunk


def civilian(size):
    color = ImageColor.getrgb(CIVILIAN)
    icon = Image.new('RGBA', (size, size), 'black')
    draw = ImageDraw.Draw(icon)
    draw.rectangle((1, 1, size - 2, size - 2), fill=tuple(c * 90 // 125 for c in color))    # as in the icon
    shade = size // 6
    draw.rectangle((1, 1, size - 2 - shade, size - 2 - shade), fill=color)
    return icon


def cross(size, left, top, right, thick, rim):
    """A cross in a black rim, in a square icon of `size`. The measures are parts of the icon."""
    side = size * DETAIL
    icon = Image.new('RGBA', (side, side))
    draw = ImageDraw.Draw(icon)
    low, high, bottom = left * side, right * side, (top + right - left) * side
    for color, width in (('black', thick + 2 * rim), (CLOSED, thick)):
        radius = width * side / 2
        for start, end in (((low, top * side), (high, bottom)), ((high, top * side), (low, bottom))):
            draw.line((start, end), fill=color, width=round(2 * radius))
            for x, y in (start, end):
                draw.ellipse((x - radius, y - radius, x + radius, y + radius), fill=color)
    return icon.convert('RGBa').resize((size, size), Image.BOX).convert('RGBA')


def closed(size):
    return cross(size, 0.22, 0.22, 0.78, 0.16, 0.07)


def closed_mex(size, mass):
    """`mass` is the deposit's icon, with weighted colours."""
    side = round(size * 0.84)
    icon = Image.new('RGBA', (size, size))
    icon.paste(mass.resize((side, side), Image.BOX if side < mass.width else Image.BICUBIC).convert('RGBA'), (0, 0))
    icon.alpha_composite(cross(size, 0.60, 0.60, 0.86, 0.13, 0.07))
    return icon


def main(archive):
    out = os.path.join(ROOT, *BASE.split('/'), 'lobby', 'markers')
    os.makedirs(out, exist_ok=True)
    with zipfile.ZipFile(archive) as z:
        names = {n.lower(): n for n in z.namelist()}
        for name, path in ICONS.items():
            own = os.path.join(ROOT, *(BASE + path).split('/'))
            if os.path.exists(own):
                with open(own, 'rb') as f:
                    data = f.read()
            else:
                data = z.read(names[BASE + path])
            # with the colours weighted by the opacity, or the transparent pixels would darken the rim
            icon = Image.open(io.BytesIO(data)).convert('RGBA').convert('RGBa')
            if name == 'mass':
                for size in SPOT_SIZES:
                    closed_mex(size, icon).save(os.path.join(out, f'closed-mex-{size}.dds'))
            for size in SIZES:
                filter = Image.BOX if size < icon.width else Image.BICUBIC
                icon.resize((size, size), filter).convert('RGBA').save(os.path.join(out, f'{name}-{size}.dds'))
    for size in SIZES:
        civilian(size).save(os.path.join(out, f'civilian-{size}.dds'))
    for size in SPOT_SIZES:
        closed(size).save(os.path.join(out, f'closed-{size}.dds'))


if __name__ == '__main__':
    main(sys.argv[1])
