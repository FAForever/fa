"""Builds the skins of the client-themed custom lobby from the design tokens of the FAF client.

    python scripts/GenerateClientSkins.py <the client's ui/src/design-system/tokens.css> <FAF's gamedata/textures.nx2>

The client's icons (textures/ui/common/client/icons) come from the Icon.tsx beside its tokens.

For each theme of the client it writes the textures of a skin (textures/ui/client-<theme>) and the theme's
colours (lua/ui/lobby/customlobby/CustomLobbyThemes.lua), and the signs of the game's own look (client-vanilla). Run it again when the client changes its tokens.
Needs Pillow. The signs on the tool buttons are the game's own, taken from the released textures and this repository.
"""
import io
import math
import os
import re
import struct
import sys
import zipfile

from PIL import Image, ImageChops, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SCALE = 8       # everything is drawn this much larger and scaled down
FONT = 'Segoe UI'   # what the client's font stack comes down to on Windows


# ---------------------------------------------------------------------------------------------- tokens
def read_themes(path):
    css = re.sub(r'/\*.*?\*/', '', open(path, encoding='utf-8').read(), flags=re.S)
    themes = {}
    for selector, body in re.findall(r"(:root|\[data-theme='\w+'\])\s*\{(.*?)\n\}", css, flags=re.S):
        name = 'forgeDark' if selector == ':root' else selector.split("'")[1]
        themes[name] = dict(re.findall(r'--([\w-]+):\s*([^;]+);', body))
    base = themes['forgeDark']
    return {name: {**base, **own} for name, own in themes.items()}


def colour(tokens, name):
    value = tokens[name].strip()
    while value.startswith('var('):
        value = tokens[value[6:-1]].strip()
    if value.startswith('#'):
        return tuple(int(value[i:i + 2], 16) for i in (1, 3, 5)) + (255,)
    r, g, b, a = re.match(r'rgba\((.+)\)', value).group(1).split(',')
    return int(r), int(g), int(b), round(float(a) * 255)


def over(top, bottom):
    a = top[3] / 255
    return tuple(round(t * a + b * (1 - a)) for t, b in zip(top[:3], bottom[:3])) + (255,)


def argb(c):
    return '%02x%02x%02x%02x' % (c[3], c[0], c[1], c[2])


# -------------------------------------------------------------------------------------------- textures
def save(image, *parts):
    path = os.path.join(*parts)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    image = image.convert('RGBA')
    w, h = image.size
    header = struct.pack('<4s7I44x', b'DDS ', 124, 0x100F, h, w, w * 4, 0, 0)
    header += struct.pack('<2I4s5I', 32, 0x41, b'\0\0\0\0', 32, 0xFF0000, 0xFF00, 0xFF, 0xFF000000)
    header += struct.pack('<5I', 0x1000, 0, 0, 0, 0)
    assert len(header) == 128
    with open(path, 'wb') as f:
        f.write(header + image.tobytes('raw', 'BGRA'))


def blank(w, h):
    return Image.new('RGBA', (w, h), (0, 0, 0, 0))


def mask(w, h, draw):
    m = Image.new('L', (w * SCALE, h * SCALE), 0)
    draw(ImageDraw.Draw(m))
    return m.resize((w, h), Image.LANCZOS)


def rounded(w, h, box, radius):
    x0, y0, x1, y1 = (v * SCALE for v in box)
    return mask(w, h, lambda d: d.rounded_rectangle((x0, y0, x1 - 1, y1 - 1), radius * SCALE, fill=255))


def paint(image, shape, c):
    """Lays the colour over the image where the shape is, keeping see-through images right."""
    layer = Image.new('RGBA', image.size, c[:3] + (0,))
    layer.putalpha(shape.point(lambda v: v * c[3] // 255))
    empty = image.getchannel('A').getextrema()[1] == 0
    return layer if empty else Image.alpha_composite(image, layer)


def panel(w, h, box, radius, fill=None, border=None, line=1):
    """A rounded box with a hairline inside its edge."""
    image = blank(w, h)
    outer = rounded(w, h, box, radius)
    if fill:
        image = paint(image, outer, fill)
    if border:
        x0, y0, x1, y1 = box
        inner = rounded(w, h, (x0 + line, y0 + line, x1 - line, y1 - line), max(radius - line, 0))
        image = paint(image, ImageChops.subtract(outer, inner), border)
    return image


def stroke(size, points, c, width):
    """An open polyline with round ends, on the 24-unit grid of the client's icons."""
    k = size / 24 * SCALE

    def draw(d):
        p = [(x * k, y * k) for x, y in points]
        r = width * SCALE / 2
        d.line(p, fill=255, width=round(width * SCALE), joint='curve')
        for x, y in p:
            d.ellipse((x - r, y - r, x + r, y + r), fill=255)
    return paint(blank(size, size), mask(size, size, draw), c)


def paste(image, top, x, y):
    layer = blank(*image.size)
    layer.paste(top, (x, y))
    return Image.alpha_composite(image, layer)


def read_buttons(archive):
    """The game's button art by its lower-case path, the released one under the repository's."""
    found = {}
    with zipfile.ZipFile(archive) as z:
        for skin in ('uef', 'common'):
            for name in z.namelist():
                if name.lower().startswith('textures/ui/%s/button/' % skin) and name.lower().endswith('.dds'):
                    found[name.lower().split('/button/')[1]] = z.read(name)
    for skin in ('UEF', 'common'):
        for folder, _, files in os.walk(os.path.join(ROOT, 'textures', 'ui', skin, 'BUTTON')):
            for name in files:
                path = os.path.join(folder, name)
                key = os.path.relpath(path, os.path.join(ROOT, 'textures', 'ui', skin, 'BUTTON'))
                found[key.replace(os.sep, '/').lower()] = open(path, 'rb').read()
    return found


BUTTONS = {}


def glyph(tool, c):
    """The sign on one of the game's tool buttons, without the metal plate under it, in the middle of the button."""
    art = Image.open(io.BytesIO(BUTTONS[tool + '/_btn_up.dds'])).convert('RGBA')
    light = art.convert('L').point(lambda v: max(0, min(255, (v - 44) * 255 // 72)))
    inside = Image.new('L', art.size, 0)
    inside.paste(255, (26, 11, 74, 34))      # leaves out the rim of the plate, which is light too
    sign = ImageChops.multiply(light, inside)
    sign = sign.crop(sign.getbbox())
    shape = Image.new('L', art.size, 0)
    shape.paste(sign, ((art.width - sign.width) // 2, (art.height - sign.height) // 2))
    return paint(blank(*art.size), shape, c)


# the right half of the client's star (Lucide), from the top tip down
STAR = [(12, 2), (12.475, 2.295), (14.785, 6.974), (15.4, 7.8), (16.38, 8.134), (21.546, 8.89), (22, 9.3), (21.84, 9.794),
        (18.104, 13.432), (17.55, 14.3), (17.493, 15.31), (18.375, 20.45), (18.2, 20.95), (17.604, 21.01), (12.986, 18.582)]
STAR = STAR + [(24 - x, y) for x, y in reversed(STAR)]


def star(size, c, filled=False):
    image = stroke(size, STAR, c, 1.7)
    k = size / 24 * SCALE
    inside = mask(size, size, lambda d: d.polygon([(x * k, y * k) for x, y in STAR], fill=255))
    return paint(image, inside, c) if filled else image


TOOLS = ['autobalance', 'closeslots', 'cputest', 'defaultoption', 'observer', 'randommap', 'lockseats/open',
         'lockseats/closed'] + ['autoteam/' + mode for mode in ('tvsb', 'lvsr', 'pvsi', 'manual', 'none')]


DOWN = [(6, 9), (12, 15), (18, 9)]


def signs(out, text, muted, subtle, accent, rating):
    """The small signs of lists and tables."""
    save(stroke(14, DOWN, muted, 1.4), out, 'client', 'chevron.dds')
    save(stroke(14, DOWN, text, 1.4), out, 'client', 'chevron_over.dds')
    save(star(16, subtle), out, 'client', 'star.dds')
    save(star(16, text), out, 'client', 'star_over.dds')
    save(star(16, rating, True), out, 'client', 'star_on.dds')
    for state, art, ink in (('off', 'open', subtle), ('on', 'closed', accent)):
        whole = glyph('lockseats/' + art, ink)
        whole = whole.crop(whole.getbbox())
        k = 16 / max(whole.size)
        small_lock = whole.resize((round(whole.width * k), round(whole.height * k)), Image.LANCZOS)
        save(paste(blank(18, 18), small_lock, (18 - small_lock.width) // 2, 17 - small_lock.height), out, 'client', 'lock_%s.dds' % state)


# the icons the lobby uses, by their names in the client
ICONS = ['maps', 'mods', 'info', 'settings', 'search', 'filter', 'refresh', 'changelog', 'logout', 'globe', 'folder', 'units', 'users', 'close', 'play']


def arc(x0, y0, rx, ry, turn, large, sweep, x1, y1):
    """The points of an SVG arc after its first one."""
    if (x0, y0) == (x1, y1):
        return []
    c, s = math.cos(math.radians(turn)), math.sin(math.radians(turn))
    dx, dy = (x0 - x1) / 2, (y0 - y1) / 2
    x, y = c * dx + s * dy, c * dy - s * dx
    grow = math.sqrt(max(1, (x / rx) ** 2 + (y / ry) ** 2))
    rx, ry = rx * grow, ry * grow
    under = (rx * y) ** 2 + (ry * x) ** 2
    k = math.sqrt(max(0, (rx * ry) ** 2 - under) / under) * (1 if large != sweep else -1)
    cx, cy = k * rx * y / ry, -k * ry * x / rx
    start = math.atan2((y - cy) / ry, (x - cx) / rx)
    span = math.atan2((-y - cy) / ry, (-x - cx) / rx) - start
    if sweep and span < 0:
        span += 2 * math.pi
    elif not sweep and span > 0:
        span -= 2 * math.pi
    mx, my = c * cx - s * cy + (x0 + x1) / 2, s * cx + c * cy + (y0 + y1) / 2
    steps = max(2, round(abs(span) * 8))
    points = []
    for i in range(1, steps + 1):
        a = start + span * i / steps
        u, v = rx * math.cos(a), ry * math.sin(a)
        points.append((c * u - s * v + mx, s * u + c * v + my))
    return points


def trace(path):
    """The lines of an SVG path of moves, lines, curves and arcs."""
    tokens = re.findall(r'[A-Za-z]|-?(?:\d*\.\d+|\d+)', path)
    lines, at, x, y, command = [], 0, 0, 0, ''

    def take(count):
        nonlocal at
        values = []
        for index in range(count):
            token = tokens[at]
            # the two flags of an arc may stand without a space before the next number
            if command in 'aA' and index in (3, 4) and len(token) > 1:
                tokens[at:at + 1] = [token[0], token[1:]]
                token = tokens[at]
            values.append(float(token))
            at += 1
        return values
    while at < len(tokens):
        if tokens[at].isalpha():
            command = tokens[at]
            at += 1
        ox, oy = (x, y) if command.islower() else (0, 0)
        kind = command.lower()
        if kind == 'z':
            lines[-1].append(lines[-1][0])
            x, y = lines[-1][0]
            continue
        if kind == 'm':
            dx, dy = take(2)
            x, y = ox + dx, oy + dy
            lines.append([(x, y)])
            command = 'l' if command == 'm' else 'L'
            continue
        if not lines[-1] or lines[-1][-1] != (x, y):
            lines.append([(x, y)])
        if kind == 'l':
            dx, dy = take(2)
            points = [(ox + dx, oy + dy)]
        elif kind == 'h':
            points = [(ox + take(1)[0], y)]
        elif kind == 'v':
            points = [(x, oy + take(1)[0])]
        elif kind == 'c':
            v = take(6)
            p = [(x, y)] + [(ox + v[i], oy + v[i + 1]) for i in (0, 2, 4)]
            points = [tuple(sum(w * q[axis] for w, q in zip(((1 - t) ** 3, 3 * t * (1 - t) ** 2, 3 * t * t * (1 - t), t ** 3), p))
                            for axis in (0, 1)) for t in (i / 12 for i in range(1, 13))]
        elif kind == 'a':
            rx, ry, turn, large, sweep, dx, dy = take(7)
            points = arc(x, y, rx, ry, turn, large, sweep, ox + dx, oy + dy)
        else:
            raise ValueError(command)
        lines[-1] += points
        if points:
            x, y = points[-1]
    return lines


def icons(source):
    """The client's icons in white, for the lobby to colour, twice as large as they are shown."""
    out = os.path.join(ROOT, 'textures', 'ui', 'common', 'client', 'icons')
    size, white = 28, (255, 255, 255, 255)
    for name in ICONS:
        body = re.search(r'\n    %s: <>(.*?)</>,' % name, source, re.S).group(1)
        lines = []
        for tag, attributes in re.findall(r'<(\w+) ([^>]*?) ?/>', body):
            a = dict(re.findall(r'([\w-]+)="([^"]*)"', attributes))
            if tag == 'path':
                lines += trace(a['d'])
            elif tag == 'circle':
                x, y, r = float(a['cx']), float(a['cy']), float(a['r'])
                lines += trace('M%f %fA%f %f 0 0 1 %f %fA%f %f 0 0 1 %f %f' % (x - r, y, r, r, x + r, y, r, r, x - r, y))
            elif tag == 'rect':
                x, y, w, h = (float(a[k]) for k in ('x', 'y', 'width', 'height'))
                lines += trace('M%f %fh%fv%fh%fz' % (x, y, w, h, -w))
            else:
                raise ValueError(tag)
        image = blank(size, size)
        for line in lines:
            image = Image.alpha_composite(image, stroke(size, line, white, 1.8 * size / 24))
        save(image, out, name + '.dds')
    licence = re.search(r'\* (Lucide|The icon drawings).*?\*/', source, re.S).group(0)
    with open(os.path.join(out, 'LICENSE.txt'), 'w', encoding='utf-8', newline='\r\n') as f:
        f.write('\n'.join(re.sub(r'^ ?\*/? ?', '', line) for line in licence.split('\n')).strip() + '\n')


def mix(c, percent, ground):
    """The client's `color-mix(in srgb, c percent%, ground)`."""
    return over((*c[:3], round(255 * percent / 100)), ground)


def build(name, t):
    out = os.path.join(ROOT, 'textures', 'ui', 'client-' + name.lower())
    get = lambda token: colour(t, 'color-' + token)
    size = lambda token: int(t['radius-' + token].replace('px', ''))
    clear = (0, 0, 0, 0)
    bg, surface, raised, hover = get('bg'), get('surface'), get('surface-raised'), get('surface-hover')
    line, strong = get('border'), get('border-strong')
    text, muted, subtle = get('text'), get('muted'), get('subtle')
    accent, contrast = get('accent'), get('accent-contrast')
    md, lg = size('md'), size('lg')
    small = min(md, 6)

    # the boxes CustomLobbyBox cuts into nine: corners of 8 or 12 and a middle of 8
    def box(look, fill, border, radius=md, corner=8):
        n = corner * 2 + 8
        save(panel(n, n, (0, 0, n, n), radius, fill, border), out, 'client', look + '.dds')
    box('card', surface, line, lg, 12)
    box('well', bg, line)
    box('menu', raised, strong)
    box('field', surface, line, small)
    box('input', bg, strong, small)
    box('field_over', hover, strong, small)
    box('ghost_up', raised, line)
    box('ghost_over', hover, strong)
    box('ghost_dis', None, line)
    for look, tone in (('good', 'ok'), ('warn', 'warn-text'), ('bad', 'error')):
        box('pill_' + look, mix(get(tone), 12, surface), mix(get(tone), 35, surface), 5)
    box('primary_up', accent, None)
    box('primary_over', over((*accent[:3], 224), surface), None)
    box('primary_dis', over((*accent[:3], 40), surface), None)
    # the one button that starts the game: in the colour of what is in order, and only outlined while it can't
    go = get('ok-text')
    box('launch_up', go, over((255, 255, 255, 70), go))
    box('launch_over', over((255, 255, 255, 60), go), over((255, 255, 255, 120), go))
    box('launch_dis', mix(go, 10, surface), mix(go, 32, surface))
    down, tick = DOWN, [(20, 6), (9, 17), (4, 12)]
    signs(out, text, muted, subtle, accent, get('rating'))

    # buttons with a fixed size: the states' fill, border and label strength
    states = {'up': (raised, line, text), 'over': (hover, strong, text),
              'down': (raised, strong, text), 'dis': (None, line, subtle)}
    for state, (fill, border, ink) in states.items():
        for folder, w, h, plate in (('medium', 132, 44, (10, 6, 122, 38)), ('large', 296, 80, (28, 22, 268, 58)),
                                    ('small', 100, 44, (10, 8, 90, 36))):
            save(panel(w, h, plate, md, fill, border), out, 'BUTTON', folder, '_btn_%s.dds' % state)
        for tool in TOOLS:
            # what is off is quieter
            ink2 = (*subtle[:3], 120) if state == 'dis' else muted if tool.endswith(('/none', '/open')) else ink
            plate = panel(100, 44, (16, 6, 84, 38), md, fill, border)
            save(Image.alpha_composite(plate, glyph(tool, ink2)), out, 'BUTTON', *tool.split('/'), '_btn_%s.dds' % state)

    # checkboxes, 28 with the box in the middle
    for state, edge, alpha in (('up', strong, 255), ('over', (*muted[:3], 255), 255), ('dis', line, 90)):
        save(panel(28, 28, (6, 6, 22, 22), 4, raised, edge), out, 'CHECKBOX', 'd_%s.dds' % state)
        ticked = panel(28, 28, (6, 6, 22, 22), 4, (*accent[:3], alpha))
        save(paste(ticked, stroke(12, tick, contrast, 1.7), 8, 8), out, 'CHECKBOX', 's_%s.dds' % state)

    # drop-downs: left end, middle and right end with the arrow; the list hangs under it in nine pieces. The outline is
    # one texel inside, as the engine leaves out a bitmap's outermost ones
    for state, fill, edge, ink in (('up', raised, line, muted), ('over', hover, strong, text),
                                   ('down', hover, strong, text), ('dis', surface, line, subtle)):
        whole = panel(60, 24, (1, 1, 59, 23), small, fill, edge)
        right = paste(whole, stroke(14, down, ink, 1.4), 41, 5)
        for piece, image in (('l', whole.crop((0, 0, 20, 24))), ('m', whole.crop((26, 0, 34, 24))), ('r', right.crop((36, 0, 60, 24)))):
            save(image, out, 'widgets', 'drop-down', 'drop_btn_%s_%s.dds' % (state, piece))
    whole = panel(36, 36, (1, 1, 35, 35), small, raised, strong)
    for piece, (x, y) in {'ul': (0, 0), 'horz_um': (12, 0), 'ur': (24, 0), 'vert_l': (0, 12), 'm': (12, 12), 'vert_r': (24, 12),
                          'll': (0, 24), 'lm': (12, 24), 'lr': (24, 24)}.items():
        save(whole.crop((x, y, x + 12, y + 12)), out, 'widgets', 'drop-down', 'drop-box_brd_%s.dds' % piece)

    # scrollbars: a bare thumb, as browsers draw it for the client
    def scrollbar(folder, width, end, left):
        thumb = panel(width, 48, (left, 0, left + 6, 48), 3, over(strong, raised))
        save(blank(width, 4), out, folder, 'back_scr_mid.dds')
        for state in ('up', 'over', 'down', 'dis'):
            for arrow in ('arrow-up', 'arrow-down'):
                save(blank(width, 4), out, folder, '%s_scr_%s.dds' % (arrow, state))
            save(thumb.crop((0, 0, width, end)), out, folder, 'bar-top_scr_%s.dds' % state)
            save(thumb.crop((0, 20, width, 24)), out, folder, 'bar-mid_scr_%s.dds' % state)
            save(thumb.crop((0, 48 - end, width, 48)), out, folder, 'bar-bot_scr_%s.dds' % state)
    scrollbar('SCROLLBAR_VERT', 16, 4, 6)
    scrollbar('small-vert_scroll', 36, 4, 12)

    # the background of every popup: 64 of each edge piece lie inside the content, the rest around it
    whole = blank(168, 168)
    for step in range(8):
        whole = paint(whole, rounded(168, 168, (step, step + 2, 168 - step, 168 - max(step - 2, 0)), 20), (0, 0, 0, 12)) \
            if step else paint(blank(168, 168), rounded(168, 168, (0, 2, 168, 168), 20), (0, 0, 0, 12))
    whole = Image.alpha_composite(whole, panel(168, 168, (8, 8, 160, 160), 16, surface, line))
    for piece, area in {'topLeft': (0, 0, 80, 80), 'top': (80, 0, 88, 80), 'topRight': (88, 0, 168, 80),
                        'left': (0, 80, 80, 88), 'center': (80, 80, 88, 88), 'right': (88, 80, 168, 88),
                        'bottomLeft': (0, 88, 80, 168), 'bottom': (80, 88, 88, 168), 'bottomRight': (88, 88, 168, 168)}.items():
        save(whole.crop(area), out, 'scx_menu', 'lan-game-lobby', 'dialog', 'background', piece + '.dds')

    # sliders
    save(panel(200, 24, (0, 10, 200, 14), 2, hover), out, 'slider02', 'slider-back_bmp.dds')
    for state, h in (('up', 24), ('over', 24), ('dis', 24), ('down', 28)):
        save(panel(32, h, (9, h // 2 - 7, 23, h // 2 + 7), 7, accent if state != 'dis' else subtle), out, 'slider02', 'slider_btn_%s.dds' % state)

    ink = (0, 0, 0) if sum(surface[:3]) > 384 else (255, 255, 255)
    return {
        # surfaces
        'SurfaceSunken': bg, 'BackdropDeep': bg, 'Surface': surface, 'SurfaceRaised': raised, 'Panel': clear, 'Row': clear,
        'RowHover': hover, 'RowOwn': (*raised[:3], 255), 'Popup': raised, 'Selected': hover, 'Button': raised, 'ButtonHover': hover,
        'Badge': raised, 'Scrim': (0, 0, 0, 173), 'Transparent': clear, 'Bar': get('sidebar'),
        # borders
        'BorderSubtle': line, 'Border': strong, 'BorderStrong': (*muted[:3], 255),
        # text
        'White': text, 'Black': contrast, 'TextBright': text, 'TextBody': text, 'TextSecondary': muted, 'TextMuted': muted,
        'TextFaint': subtle, 'TextInverse': contrast,
        # accents
        'Accent': accent, 'AccentStrong': accent, 'AccentSoft': muted, 'Gold': get('rating'), 'Warning': get('warn-text'),
        'Positive': get('ok-text'), 'Negative': get('error-text'), 'NegativeSoft': get('error-text'),
        'NegativeFill': over((*get('error')[:3], 90), surface), 'Rejected': (*get('error-text')[:3], 170),
        'WhisperBorder': get('chart-7'), 'Whisper': get('chart-7'),
        # player names
        'NameHost': get('rating'), 'NameOwn': get('chart-1') if name != 'forgeDark' else (98, 163, 240, 255), 'NamePlayer': text, 'NameAI': muted,
        'NameFriend': get('ok-text'), 'NameFoe': get('error-text'),
        'SeatClosed': get('error-text'), 'SeatSpawnMex': get('ok-text'),
        # what is behind the game's white icons
        'IconGround': clear if sum(surface[:3]) < 384 else (*muted[:3], 255),
        # a list's rows that are switched on
        'RowOn': mix(get('ok'), 7, surface), 'RowOnHover': mix(get('ok'), 13, surface), 'RowOnEdge': get('ok'),
        # an option that is not at its default, the same in the warning's colour
        'RowChanged': mix(get('warn-text'), 7, surface), 'RowChangedEdge': get('warn-text'),
        # a game patch among the hotfixes
        'Patch': get('event-patch'),
        # overlays and the numbers on a map
        'OverlayHover': (*ink, 14), 'OverlayPress': (*ink, 28), 'Marker': (*surface[:3], 225), 'MarkerMuted': (*surface[:3], 120),
        # drop-down and tooltip parts the skin has colours for
        'TooltipTitle': raised, 'TooltipBorder': over(strong, raised),
    }


def main():
    BUTTONS.update(read_buttons(sys.argv[2]))
    themes = read_themes(sys.argv[1])
    icons(open(os.path.join(os.path.dirname(sys.argv[1]), 'Icon.tsx'), encoding='utf-8').read())
    style = open(os.path.join(ROOT, 'lua', 'ui', 'lobby', 'customlobby', 'CustomLobbyStyle.lua'), encoding='utf-8').read()
    lines = [style.replace('\r\n', '\n').split('\n\n')[0], '',
             "-- The colours of the FAF client's themes. Generated by scripts/GenerateClientSkins.py from the client's design",
             '-- tokens, like the textures in textures/ui/client-<theme>: change them there, not here.', '',
             '--- What the client starts with.', "Default = 'forgeDark'", '', 'Font = "%s"' % FONT, '',
             '---@type table<string, table<string, Color>>', 'Themes = {']
    for name, tokens in themes.items():
        lines.append('    %s = {' % name)
        lines += ["        %s = '%s'," % (role, argb(c)) for role, c in build(name, tokens).items()]
        lines.append('    },')
    lines += ['}', '']
    # the game's own look has its art from the game, but for these; the colours are CustomLobbyVanilla's
    signs(os.path.join(ROOT, 'textures', 'ui', 'client-vanilla'), (228, 237, 237, 255), (139, 147, 147, 255), (98, 106, 106, 255),
          (127, 179, 255, 255), (217, 201, 122, 255))
    with open(os.path.join(ROOT, 'lua', 'ui', 'lobby', 'customlobby', 'CustomLobbyThemes.lua'), 'wb') as f:
        f.write('\n'.join(lines).replace('\n', '\r\n').encode('utf-8'))


main()
