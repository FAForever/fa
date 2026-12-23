"""Makes the black and white copies of the unit icons that the custom lobby shows for units nobody can build.

    python scripts/GenerateGreyUnitIcons.py <the game's gamedata/textures.scd> <FAF's gamedata/textures.nx2>

The engine can't take the colour out of a texture, so there is a copy of every icon, under the icon's own path, in
textures/ui/common/lobby/units/grey. Run it again when there are new units. Needs Pillow.
"""
import io
import os
import re
import sys
import zipfile

from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BASE = 'textures/ui/common/'
OUT = os.path.join(ROOT, *BASE.split('/'), 'lobby', 'units', 'grey')
WANTED = re.compile(r'(icons/units/\w+_icon|game/\w+-enhancements/[\w-]+_btn_up)\.dds$')
SIZE = 64
STRENGTH = 0.8      # a little darker than the unit in colour


def main():
    icons = {}
    for archive in sys.argv[1:]:
        with zipfile.ZipFile(archive) as z:
            for name in z.namelist():
                key = name.lower()
                if key.startswith(BASE) and WANTED.match(key[len(BASE):]):
                    icons[key[len(BASE):]] = z.read(name)
    folder = os.path.join(ROOT, *BASE.split('/'))
    for path, _, files in os.walk(folder):
        for name in files:
            key = os.path.relpath(os.path.join(path, name), folder).replace(os.sep, '/').lower()
            if WANTED.match(key):
                with open(os.path.join(path, name), 'rb') as f:
                    icons[key] = f.read()

    units = {name.lower() for name in os.listdir(os.path.join(ROOT, 'units'))}
    for key, data in sorted(icons.items()):
        unit = re.match(r'icons/units/([^_/]+)', key)     # also the presets of a unit, "uel0301_ras"
        if unit and unit.group(1) not in units:
            continue
        image = Image.open(io.BytesIO(data)).convert('RGBA')
        if max(image.size) > SIZE:
            image.thumbnail((SIZE, SIZE), Image.LANCZOS)
        grey = image.convert('RGB').convert('L').point(lambda v: round(v * STRENGTH))
        path = os.path.join(OUT, *key[:-len('.dds')].split('/')) + '.png'
        os.makedirs(os.path.dirname(path), exist_ok=True)
        Image.merge('LA', (grey, image.getchannel('A'))).convert('RGBA').save(path, optimize=True)


main()
