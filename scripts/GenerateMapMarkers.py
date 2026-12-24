"""Makes the icons on the custom lobby's map in every size they are drawn in.

    python scripts/GenerateMapMarkers.py <the game's gamedata/textures.scd>

The game's icons for deposits and wrecks are several times larger than the marks on the map. The engine leaves out
pixels when it shrinks a texture, so each mark looked different. These are the same icons, shrunk properly:
textures/ui/common/lobby/markers/<name>-<size>.dds. CustomLobbyScenarioPreview.lua picks the one it needs.

Civilians are drawn as the strategic icon of a neutral building looks in the game (icon_structure_generic_rest.dds):
a square in the colour of the civilian army (CivilianArmyColor in lua/GameColors.lua), darker below and on the right,
in a black frame.

A closed start spot is a red ring, struck through; one that spawns its mass points all the same is a green ring with the
sign of a deposit. CustomLobbyMapPreview.lua puts them where the ACU of an open spot is.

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
SPOT_SIZES = range(16, 33, 4)     # 16 at every scale the interface can have
CLOSED, CLOSED_MEX = '#e0243c', '#35c24a'     # close to the text of such a seat in the list
GROUND = '#15181c'
DETAIL = 16                       # drawn so many times larger, then shrunk


def civilian(size):
    color = ImageColor.getrgb(CIVILIAN)
    icon = Image.new('RGBA', (size, size), 'black')
    draw = ImageDraw.Draw(icon)
    draw.rectangle((1, 1, size - 2, size - 2), fill=tuple(c * 90 // 125 for c in color))    # as in the icon
    shade = size // 6
    draw.rectangle((1, 1, size - 2 - shade, size - 2 - shade), fill=color)
    return icon


def closed_spot(size, color, mex):
    side = size * DETAIL
    icon = Image.new('RGBA', (side, side))
    draw = ImageDraw.Draw(icon)

    def at(*parts):
        return [part * side for part in parts]

    for radius, fill in ((0.49, 'black'), (0.44, color), (0.33, GROUND)):
        draw.ellipse(at(0.5 - radius, 0.5 - radius, 0.5 + radius, 0.5 + radius), fill=fill)
    if mex:
        draw.pieslice(at(0.29, 0.27, 0.71, 0.69), 180, 360, fill=color)
        draw.pieslice(at(0.41, 0.39, 0.59, 0.57), 180, 360, fill=GROUND)
        draw.polygon(at(0.40, 0.57, 0.60, 0.57, 0.50, 0.71), fill=color)
    else:
        draw.line(at(0.26, 0.26, 0.74, 0.74), fill=color, width=round(0.11 * side))
    # with weighted colours, as below
    return icon.convert('RGBa').resize((size, size), Image.BOX).convert('RGBA')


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
    for size in SPOT_SIZES:
        closed_spot(size, CLOSED, False).save(os.path.join(out, f'closed-{size}.dds'))
        closed_spot(size, CLOSED_MEX, True).save(os.path.join(out, f'closed-mex-{size}.dds'))


if __name__ == '__main__':
    main(sys.argv[1])
