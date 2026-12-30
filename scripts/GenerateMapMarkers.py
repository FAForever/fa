"""Makes the icons on the custom lobby's map in every size they are drawn in.

    python scripts/GenerateMapMarkers.py <the game's gamedata/textures.scd>

The game's icons for deposits and wrecks are several times larger than the marks on the map. The engine leaves out
pixels when it shrinks a texture, so each mark looked different. These are the same icons, shrunk properly:
textures/ui/common/lobby/markers/<name>-<size>.dds. CustomLobbyScenarioPreview.lua picks the one it needs.

Civilians are drawn as the strategic icon of a neutral building looks in the game (icon_structure_generic_rest.dds):
a square in the colour of the civilian army (CivilianArmyColor in lua/GameColors.lua), darker below and on the right,
in a black frame.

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


def civilian(size):
    color = ImageColor.getrgb(CIVILIAN)
    icon = Image.new('RGBA', (size, size), 'black')
    draw = ImageDraw.Draw(icon)
    draw.rectangle((1, 1, size - 2, size - 2), fill=tuple(c * 90 // 125 for c in color))    # as in the icon
    shade = size // 6
    draw.rectangle((1, 1, size - 2 - shade, size - 2 - shade), fill=color)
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
            for size in SIZES:
                filter = Image.BOX if size < icon.width else Image.BICUBIC
                icon.resize((size, size), filter).convert('RGBA').save(os.path.join(out, f'{name}-{size}.dds'))
    for size in SIZES:
        civilian(size).save(os.path.join(out, f'civilian-{size}.dds'))


if __name__ == '__main__':
    main(sys.argv[1])
