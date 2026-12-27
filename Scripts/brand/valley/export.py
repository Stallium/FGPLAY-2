#!/usr/bin/env python3
"""Draws the valley and writes it into FGDesign.xcassets, with a Swift table
of the sprites and their size in drawing pixels.

    python3 Scripts/brand/valley/export.py [--sheet preview.png]
"""
import json
import shutil

import art
from art import *
import actors
import escenas
import icons
import trajes

ROOT = pathlib.Path(__file__).resolve().parents[3]
CATALOG = ROOT / 'Sources/FGDesignShared/FGDesign.xcassets/Valley'
SWIFT = ROOT / 'Sources/FGDesignShared/FGValleySprites.swift'
NAMES = {'dia': 'Day', 'tarde': 'Dusk', 'noche': 'Night'}
TILE = 256
sprites = {}


def add(name, art, template=False):
    assert name not in sprites, name
    sprites[name] = (art, template)


def wave(x, *parts):
    """A sum of sines that repeats every TILE pixels: (cycles, size, phase)."""
    return sum(size * math.sin(2 * math.pi * cycles * x / TILE + phase) for cycles, size, phase in parts)


def near_hill(x): return 9 + wave(x, (1, 3.2, 1.2), (3, 1.4, .4), (7, .6, 2))
def soil_line(x): return 9 + wave(x, (2, 2.4, 1), (7, 1.3, .3))


def tuft(a, x, y, c, tall):
    for dx, dy in ((0, 0), (-1, -1), (1, -1), (-2, -2), (2, -2)): a.px(x + dx, y + dy, c)
    if tall: a.px(x, y - 2, c); a.px(x, y - 1, c)


def flower(a, x, y, petals, heart, g):
    for dx, dy in ((0, -1), (-1, 0), (1, 0), (0, 1)): a.px(x + dx, y + dy, petals)
    a.px(x, y, heart); a.px(x, y + 2, g[2])


def meadow(g, seed=5):
    r = random.Random(seed); a = Tile(TILE, TILE, g[3]); shade = mix(g[3], g[2], .45)
    for _ in range(16):
        cx, cy, rx = r.randrange(TILE), r.randrange(TILE), r.randrange(7, 17); ry = rx * r.uniform(.45, .7)
        for y in range(-int(ry) - 1, int(ry) + 2):
            for x in range(-rx - 1, rx + 2):
                if (x / rx) ** 2 + (y / ry) ** 2 + .1 * math.sin(x * .9 + cy) < 1: a.px(cx + x, cy + y, shade)
    for _ in range(300):
        x, y, k = r.randrange(TILE), r.randrange(TILE), r.random()
        if k < .64: tuft(a, x, y, g[2] if r.random() < .7 else g[4], r.random() < .5)
        elif k < .9: a.rect(x, y, 3, 1, mix(g[3], g[2], .6)); a.px(x + 4, y + 1, mix(g[3], g[2], .6))
        else:
            petals, heart = r.choice(FLOW)
            for q in range(r.choice([1, 1, 2, 3])): flower(a, x + q * 5 + r.randrange(-1, 2), y + r.randrange(-2, 3), petals, heart, g)
    return a


def meadow_edge(g):
    """The lit crest of the near hill; transparent above, meadow below."""
    a = Art(TILE, 24); r = random.Random(3); field = meadow(g)
    for x in range(TILE):
        t = int(near_hill(x)); a.a[t:, x] = field.a[:24 - t, x]
        for y in (t, t + 1): a.px(x, y, g[4])
        if (x * 7 + 5) % 5 < 2: a.px(x, t - 1, g[4])
        if (x * 7 + 5) % 11 == 0: a.px(x, t - 2, g[4])
    return a


def soil_tile(cols, seed=9):
    r = random.Random(seed); a = Tile(TILE, TILE, cols[0])
    for x in range(TILE):
        for y in range(TILE):
            d = (y + 3 * wave(x, (2, 1, 0)) + 2 * wave(x, (5, 1, 1))) % 64
            if d > 46: a.px(x, y, cols[1])
            if 45.6 <= d < 46.9: a.px(x, y, cols[2])
    for _ in range(150):
        x, y = r.randrange(TILE), r.randrange(TILE)
        if r.random() < .6: a.rect(x, y, 2, 1, cols[2] if r.random() < .5 else cols[3])
        else: a.px(x, y, cols[3]); a.px(x + 1, y + 1, cols[3])
    return a


def soil_edge(g, cols):
    """Where the meadow ends: turf hanging over the cut earth."""
    a = Art(TILE, 32); earth = soil_tile(cols)
    for x in range(TILE):
        t = int(soil_line(x)); a.a[:t, x] = 0; a.a[t:, x] = earth.a[t:32, x]
        # Above the turf the meadow of the scene shows through.
        depth = 3 + (x * 7 % 5) + (2 if x % 9 < 4 else 0)
        for k in range(depth): a.px(x, t + k, g[3] if k < 2 else g[2] if k < depth - 1 else g[1])
        a.px(x, t - 1, g[4])
    return a


def stone(seed, w, cols):
    h = max(3, int(w * .7)); s = Art(w + 2, h + 2)
    for y in range(h):
        for x in range(w):
            if ((x - w / 2 + .5) / (w / 2)) ** 2 + ((y - h / 2 + .5) / (h / 2)) ** 2 <= 1.05:
                s.px(x + 1, y + 1, '#A99AA0' if y < h * .35 else '#8A7A86' if y < h * .7 else '#6B5C70')
    return s.outline(cols[3])


def panorama(t):
    """Clouds, mountains, woods, lake and the far hill: 1320 wide, horizon at
    190. The sky stays clear: the app paints it to the height of each screen."""
    w, horizon = 1320, 190; c = w // 2
    clouds = [(c - 80, 128, 40), (c + 16, 118, 30), (c - 30, 146, 22), (c - 210, 96, 74), (c + 110, 88, 66), (c + 190, 128, 40), (c - 320, 120, 54),
              (c + 270, 78, 80), (c - 140, 60, 44), (c + 50, 52, 52), (c - 280, 40, 62), (c + 330, 140, 34),
              (c - 420, 84, 70), (c - 500, 130, 44), (c - 600, 66, 60), (c + 420, 110, 60), (c + 500, 60, 48), (c + 570, 126, 70)]
    a = Art(w, horizon + 90)
    art.sky, sky = lambda *_: None, art.sky
    view, T = fondo(w, horizon, t, {'dia': 3, 'tarde': 31, 'noche': 5}[t], sun=(c + 66, horizon - (46 if t == 'tarde' else 40)), clouds=clouds, lake=(c - 6, c + 150), scale=1.2)
    art.sky = sky
    a.blit(view, 0, 0); g = T['g']
    if t == 'tarde':
        for y in range(horizon + 1, horizon + 15):
            for k in range(4): a.rect(c + 60 + int(7 * math.sin(y * 1.7 + k * 2)) + k * 2, y, 6, 1, T['water'][2])
    ground(a, lambda x: horizon + 11 + 6 * math.sin((x - c) * .02 + .8) + 2 * math.sin(x * .06), horizon + 90, [g[0], g[1], g[1], g[2], g[3], g[4]], 14, .6, False)
    return a


def path_art(T):
    """The dirt path that comes down from the house."""
    P = T['path']; a = Art(120, 60); pts = [(112, 60), (84, 34), (16, 20), (9, 0)]; n = 300
    for i in range(n + 1):
        u = i / n; k = u * 3; j = min(2, int(k)); f = k - j; s = f * f * (3 - 2 * f)
        x = pts[j][0] * (1 - s) + pts[j + 1][0] * s; y = pts[j][1] + (pts[j + 1][1] - pts[j][1]) * f; hw = 8 - 6 * u
        for xx in range(int(x - hw), int(x + hw) + 1):
            e = abs(xx - x) / max(1, hw); a.px(xx, y, P[2] if xx < x - hw * .55 and e < .93 else P[1] if e > .88 or (xx * 5 + int(y) * 3) % 17 == 0 else P[0])
    return a


def smoke(T):
    a = Art(20, 22)
    for dx, dy, q in ((4, 17, 3), (8, 11, 4), (13, 5, 5)):
        for y in range(-q, q + 1):
            for x in range(-q, q + 1):
                if x * x + y * y <= q * q: a.px(dx + x, dy + y, T['cloud'][0] if y < q * .3 else T['cloud'][1])
    return a


def stump(w=98):
    a = Art(w, 26); a.rect(1, 2, w - 2, 22, INK); a.rect(2, 3, w - 4, 20, '#7B4B3A')
    for i in range(3, w - 4, 7): a.rect(i, 9, 1, 13, '#5A3533'); a.rect(i + 3, 11, 1, 9, '#94603F')
    a.rect(2, 1, w - 4, 8, INK); a.rect(3, 2, w - 6, 6, '#E3AE72'); a.rect(12, 3, w - 24, 1, '#C98A54'); a.rect(12, 6, w - 24, 1, '#C98A54'); a.rect(28, 4, w - 56, 1, '#A8683F')
    a.rect(0, 20, w, 4, INK); a.rect(1, 20, w - 2, 3, '#5A3533'); return a


def awning(h=16):
    """One coral and one cream stripe; repeats sideways."""
    w = 24; a = Art(w, h + 7); a.rect(0, 0, w, 2, INK)
    for x in range(w):
        k = x // 12; c = (CORAL, '#FF9A70', CORALD) if k else (CREAM, '#FFFFFF', '#E3D3AE'); m = x % 12; d = int(5 - abs(m - 5.5) // 2.2)
        a.rect(x, 2, 1, h - 2, c[0]); a.rect(x, 2, 1, 2, c[1]); a.rect(x, h - 1, 1, d + 1, c[2]); a.px(x, h + d, INK)
    return a


def shelf():
    a = Art(TILE, 10); a.blit(plank(TILE, 9, 3), 0, 0); a.rect(0, 9, TILE, 1, INK); return a


def boards(dark=True):
    """Upright planks for the Mac sidebar: 126 x 256, repeats downwards."""
    a = Art(126, TILE)
    for k in range(6):
        r = random.Random(k + 3); x0 = k * 21; a.rect(x0, 0, 21, TILE, WD[0]); a.rect(x0, 0, 1, TILE, WD[4]); a.rect(x0 + 1, 0, 1, TILE, WD[2]); a.rect(x0 + 19, 0, 1, TILE, WD[1]); a.rect(x0 + 20, 0, 1, TILE, WD[3])
        for _ in range(60):
            x, y, n, c = x0 + r.randrange(2, 18), r.randrange(TILE), r.randrange(4, 13), WD[1] if r.random() < .7 else WD[2]
            for q in range(n): a.px(x, (y + q) % TILE, c)
        for _ in range(3): a.rect(x0 + r.randrange(4, 15), r.randrange(4, TILE - 8), 2, 3, WD[3])
    a.a[..., :3] = (a.a[..., :3] * .62 + np.array(hx('#3A2038')) * .38).astype(np.uint8); return a


def wallpaper():
    p = ['#3F6E77', '#37626C', '#4C808A']; a = Art(48, 32, p[0])
    for x in range(0, 48, 12): a.rect(x, 0, 5, 32, p[1])
    for x, y in ((8, 6), (32, 6), (20, 22), (44, 22)):
        for dx, dy in ((0, 0), (-1, 1), (1, 1), (0, 2)): a.px((x + dx) % 48, y + dy, p[2])
    return a


def wainscot():
    a = Art(18, 15); a.rect(0, 0, 18, 1, INK); a.rect(0, 1, 18, 14, WD[1]); a.rect(0, 1, 18, 1, WD[2]); a.rect(3, 5, 12, 7, WD[0]); a.rect(3, 5, 12, 1, WD[2]); a.rect(3, 11, 12, 1, WD[3]); a.rect(0, 14, 18, 1, INK); return a


def floorboards():
    a = Art(100, 36, '#B97B4B')
    for k, off in enumerate((12, 37, 0, 26)):
        y = k * 9; a.rect(0, y, 100, 1, '#8A5037')
        for x in (off, off + 50): a.rect(x, y, 1, 9, '#8A5037')
        for x in range((k * 23) % 25, 100, 25): a.rect(x, y + 4, min(9, 100 - x), 1, '#A56C42')
    return a


def dresser():
    a = Art(56, 30, INK); a.blit(plank(54, 28, 3), 1, 1); a.rect(1, 8, 54, 1, INK); a.rect(27, 9, 1, 20, INK); a.rect(22, 17, 3, 3, Y); a.rect(30, 17, 3, 3, Y); return a


for key, name in NAMES.items():
    T = TIMES[key]; g = T['g']; night = key == 'noche'
    add(f'Panorama{name}', panorama(key)); add(f'Meadow{name}', meadow(g)); add(f'MeadowEdge{name}', meadow_edge(g))
    add(f'Soil{name}', soil_tile(T['soil'])); add(f'SoilEdge{name}', soil_edge(g, T['soil']))
    add(f'PineTall{name}', pine(48, g, 1)); add(f'Pine{name}', pine(34, g, 4)); add(f'PineSmall{name}', pine(24, g, 9))
    add(f'Tree{name}', tree(42, 48, g, 6, None if night else CORAL)); add(f'Bush{name}', bush(30, g, 4))
    add(f'Tuft{name}', blades(44, 11, g, 8, 1.3)); add(f'TuftSmall{name}', blades(26, 12, g, 3, 1.1))
    add(f'Path{name}', path_art(T)); add(f'Smoke{name}', smoke(T)); add(f'Window{name}', ventana_casa(62, 42, key))
add('HouseDay', house()); add('HouseNight', house(True)); add('Fence', fence(56)); add('FenceNight', fence(56, True))
def island(w=112, h=88):
    """What the app opens with: the two of them on a piece of the valley."""
    T = TIMES['tarde']; g, soil = T['g'], T['soil']; a = Art(w, h); turf = Art(w, h); top = h - 26
    prof = lambda x: top + 2 * ((x - w / 2) / (w / 2)) ** 2 + math.sin(x * .13) * .8
    ground(turf, prof, h, g, 7, 1.4)
    for x in range(w):
        t = int(prof(x)); d = abs(x - w / 2 + .5) / (w / 2)
        depth = int(24 * (1 - d ** 2.6) + 1.6 * math.sin(x * .9) + 1.2 * math.sin(x * .41))
        grass = 7 + (x * 5) % 4 + (x * 3) % 3
        for y in range(t - 2, min(h, t + depth)):
            if y < t + grass and turf.a[y, x, 3]: a.a[y, x] = turf.a[y, x]
            elif y >= t + grass: a.px(x, y, soil[1] if y > t + depth - 4 or (y + x // 9) % 9 == 0 else soil[2] if (x * 7 + y * 13) % 29 == 0 else soil[0])
    tree_, person, moss = pine(46, g, 4), standing(), critter()
    a.blit(tree_, 4, int(prof(18)) + 4 - tree_.h)
    a.blit(moss, 74, int(prof(84)) + 6 - moss.h); a.blit(person, 38, int(prof(54)) + 5 - person.h)
    for x, y in ((33, 5), (71, 8), (97, 6)): tuft(a, x, int(prof(x)) + y, g[4], True)
    for x, y, k in ((30, 8, 0), (102, 5, 1)): flower(a, x, int(prof(x)) + y, *FLOW[k], g)
    return a.outline(INK)


add('Hero', standing()); add('Critter', critter()); add('CritterBlink', critter(blink=True))
for name, size in (('Small', (140, 105)), ('Medium', (164, 123)), ('Large', (200, 150))):
    frame, hole = tv(*size); assert hole == (10, 24), hole; add(f'TV{name}', frame)
add('Signpost', signpost()); add('Lantern', lantern()); add('Fossil', fossil()); add('Bone', bone()); add('Crystal', crystal())
add('CrystalPink', crystal('#F7A6B8', '#C76486')); add('Root', root_(40, 3)); add('RootSmall', root_(26, 8)); add('Stone', stone(1, 9, TIMES['dia']['soil'])); add('StoneSmall', stone(2, 6, TIMES['dia']['soil']))
add('Stump', stump()); add('Awning', awning()); add('Shelf', shelf()); add('Plank', plank(TILE, 17, 8)); add('Counter', plank(TILE, 80, 14)); add('Boards', boards()); add('Fire', fuego()); add('Tent', tienda())
add('Wallpaper', wallpaper()); add('Wainscot', wainscot()); add('Floor', floorboards()); add('Lamp', lampara()); add('Rug', alfombra(110, 24)); add('Dresser', dresser())
add('Console', consola()); add('Plant', planta()); add('FrameCritter', cuadro(18, 20, lambda i: i.blit(critter(), -3, -1)))
add('FrameValley', cuadro(24, 18, lambda i: i.blit(fondo(40, 14, 'dia', 2, sun=(18, 5), clouds=(), scale=.4)[0], 0, 0)))
for name, piece in escenas.drawings(): add(name, piece)
ICONS = dict(buscar='Search', mas='Plus', ajustes='Gear', puntos='More', volver='Back', mando='Pad', pantalla='Screen', rapido='Fast', pincel='Brush', globo='Globe', nube='Cloud', disco='Save', caja='Box',
             info='Info', foto='Camera', lupa='Magnifier', salir='Exit', estrella='Star', corazon='Heart', copa='Trophy', reloj='Clock', huevo='Egg', casa='House', bandera='Flag', rejilla='Grid',
             zapatilla='Run', mochila='Bag', marcador='Pin', teclado='Keys', cruz='Cross', pausa='Pause',
             subir='Up', bajar='Down', derecha='Right', izquierda='Left')
for name, frame in actors.every().items(): add(name, frame)
for outfit in trajes.OUTFITS: add(f'Outfit{outfit.name}', actors.sheet(outfit))
for key, name in ICONS.items(): add(f'Icon{name}', sprite(icons.IC[key], {'#': '#000000'}), True)

if __name__ == '__main__':
    if CATALOG.exists(): shutil.rmtree(CATALOG)
    CATALOG.mkdir(parents=True)
    info = {'author': 'xcode', 'version': 1}
    (CATALOG / 'Contents.json').write_text(json.dumps({'info': info}, indent=2) + '\n')
    total = 0
    for name, (art, template) in sprites.items():
        folder = CATALOG / f'FGValley{name}.imageset'; folder.mkdir(); file = folder / f'FGValley{name}.png'
        art.img().save(file, optimize=True); total += file.stat().st_size
        properties = {'preserves-vector-representation': False, **({'template-rendering-intent': 'template'} if template else {})}
        (folder / 'Contents.json').write_text(json.dumps({'images': [{'filename': file.name, 'idiom': 'universal', 'scale': '1x'}], 'info': info, 'properties': properties}, indent=2) + '\n')
    lines = ['// Written by Scripts/brand/valley/export.py; do not edit.', 'import CoreGraphics', '', '/// Every drawing of the valley, with its size in drawing pixels.', 'enum FGSprite: String, CaseIterable {']
    lines += [f'    case {n[0].lower() + n[1:] if not n.startswith("TV") else "tv" + n[2:]} = "FGValley{n}"' for n in sprites]
    lines += ['', '    var size: CGSize {', '        switch self {']
    lines += [f'        case .{n[0].lower() + n[1:] if not n.startswith("TV") else "tv" + n[2:]}: CGSize(width: {a.w}, height: {a.h})' for n, (a, _) in sprites.items()]
    lines += ['        }', '    }', '}', '']
    # The postures: one table for all the outfits.
    table = list(actors.cells()); swift = lambda n: n[0].lower() + n[1:]
    lines += ['/// How the hero and the critter are. Each posture has its drawing in the sheet', '/// of every outfit, always in the same place.', 'enum FGPosture: String, CaseIterable {']
    lines += [f'    case {swift(n)}' for n, *_ in table]
    lines += ['', '    /// Where it is in a sheet, in drawing pixels.', '    var cell: CGRect {', '        switch self {']
    lines += [f'        case .{swift(n)}: CGRect(x: {x}, y: {y}, width: {w}, height: {h})' for n, _, x, y, w, h in table]
    lines += ['        }', '    }', '', '    /// The room it takes on a page: the body, without what a hat or an arm', '    /// needs around it. It is in the middle of the foot of the cell.', '    var place: CGSize {', '        switch self {']
    for kind, size in actors.PLACE.items():
        lines.append('        case ' + ', '.join(f'.{swift(n)}' for n, k, *_ in table if k == kind) + f': CGSize(width: {size[0]}, height: {size[1]})')
    lines += ['        }', '    }', '}', '', 'extension FGSprite {', '    /// What the hat of an outfit stands over the head of the hero, in drawing', '    /// pixels: a speech bubble has to leave it free.', '    var headroom: CGFloat {', '        switch self {']
    for outfit in trajes.OUTFITS:
        rows = np.flatnonzero(np.asarray(actors.HERO_FRAMES['HeroStand'](outfit).img())[..., 3].any(axis=1))
        over = actors.HERO[1] - actors.PLACE['standing'][1] - int(rows[0])
        if over > 0: lines.append(f'        case .outfit{outfit.name}: {over}')
    lines += ['        default: 0', '        }', '    }', '}', '']
    SWIFT.write_text('\n'.join(lines))
    print(len(sprites), 'drawings,', total // 1024, 'KB')
    # The launch screen, at two points per drawing pixel.
    mark = island().img()
    for scale in (2, 3):
        size = (mark.width * 2 * scale, mark.height * 2 * scale)
        mark.resize(size, Image.NEAREST).save(ROOT / f'IOSResources/Assets.xcassets/LaunchMark.imageset/LaunchMark@{scale}x.png', optimize=True)
    if '--sheet' in sys.argv:
        sheet = Art(1540, 900, '#8D86A0'); x = y = 4; row = 0
        for name, (art, _) in sprites.items():
            if name.startswith(('Soil', 'Meadow')) and not name.endswith('Day'): continue
            if x + art.w > sheet.w: x, y, row = 4, y + row + 4, 0
            sheet.blit(art, x, y); x += art.w + 4; row = max(row, art.h)
        sheet.img().convert('RGB').save(sys.argv[sys.argv.index('--sheet') + 1])
