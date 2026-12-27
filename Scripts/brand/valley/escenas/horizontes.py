"""More landscapes to look at: a village of mushrooms, the northern lights, a
temple in the desert, a sanctuary over the clouds and a city under the sea."""
from .comun import *
from .vistas import TAU, Strip, crag, cumulus, fall, lake, line, masonry, poly, ridge, rows, tower


# ---------------------------------------------------------------- the village of mushrooms
RED = ('#FF8A6A', '#E8503C', '#B8323A', '#7E2036'); BLUE = ('#8FC8F8', '#5A92E0', '#3E66B8', '#2A4488'); PINK = ('#F9B0D8', '#E078B8', '#AE4C96', '#743070')
STEM = ('#FFF3DC', '#EBD5B4', '#C4A48C', '#8E6E6A')


def cap(a, cx, y, rx, ry, c, spots, seed):
    """The hat: a dome lit from the left, spots that follow its shape and gills."""
    oval(a, cx, y + 1, rx * .86, ry * .22, STEM[3])
    for q in range(-int(rx * .8), int(rx * .8), 3): line(a, cx + q * .4, y - 1, cx + q, y + ry * .2 * math.sqrt(max(0, 1 - (q / (rx * .86)) ** 2)), STEM[2])
    for d in range(-int(ry), 3):
        m = rx * math.sqrt(max(0, 1 - (d / ry) ** 2)) if d < 0 else rx - d * 1.5
        for x in range(round(-m), round(m) + 1):
            k = math.hypot((x + rx * .34) / rx, (d + ry * .62) / ry); a.px(cx + x, y + d, c[0] if k < .3 else c[1] if k < .82 else c[2])
            if d >= 1: a.px(cx + x, y + d, c[3])
    r = random.Random(seed)
    for u, v, s in spots:
        x, d = u * rx * math.sqrt(max(0, 1 - v * v)), -v * ry; w, h = s * math.sqrt(max(.15, 1 - u * u)), s * (.55 + .4 * v)
        oval(a, cx + x, y + d, w, h, '#FFF6DF' if u < .4 else '#E8CDBE'); a.rect(cx + x - w * .5, y + d - h * .6, w * .8, 1, '#FFFFFF')


def shroom_house(w, h, c, rx, ry, stem, seed, door=True, round_window=True):
    a = Art(w, h); cx, top = w // 2, int(ry) + 8; base = h - 3
    for y in range(top, base):
        k = (y - top) / (base - top); m = stem * (.78 + .34 * k ** 1.6)
        for x in range(round(-m), round(m) + 1): u = x / m + .05 * math.sin(y * .5); a.px(cx + x, y, STEM[0] if u < -.45 else STEM[1] if u < .4 else STEM[2])
    [a.rect(cx + x, y, 1, n, STEM[2]) for x, y, n in ((-int(stem * .5), top + 10, 9), (int(stem * .3), top + 6, 7), (-int(stem * .2), base - 14, 8))]
    SP = ((-.62, .34, rx * .13), (-.1, .72, rx * .15), (.42, .40, rx * .14), (.0, .16, rx * .10), (-.42, .82, rx * .07), (.74, .14, rx * .09), (-.86, .08, rx * .07), (.5, .80, rx * .07))
    if door:
        dx, dw, dh = cx - int(stem * .34), int(stem * .62), int(stem * .98); a.rect(dx - 2, base - dh, dw + 4, dh, '#6A3E3A'); disc(a, dx + dw / 2 - .5, base - dh, dw / 2 + 2, '#6A3E3A'); a.rect(dx, base - dh, dw, dh, '#A8653E'); disc(a, dx + dw / 2 - .5, base - dh, dw / 2, '#A8653E'); [a.rect(x, base - dh - dw // 2 + 2, 1, dh + dw // 2 - 2, '#83482F') for x in range(dx + 3, dx + dw, 4)]; a.rect(dx + dw - 4, base - dh // 2, 2, 2, Y); a.rect(dx - 4, base, dw + 8, 3, '#8E7BA0'); a.rect(dx - 4, base, dw + 8, 1, '#B8A6C8')
    if round_window: x, y = cx + int(stem * .52), top + int((base - top) * .42); q = max(3, int(stem * .24)); disc(a, x, y, q + 1.5, '#6A3E3A'); disc(a, x, y, q, YL); a.rect(x - q, y + 1, 2 * q + 1, q, Y) if q < 4 else [a.px(x + u, y + v, Y) for u in range(-q, q + 1) for v in range(1, q + 1) if u * u + v * v <= q * q]; a.rect(x, y - q, 1, 2 * q + 1, '#6A3E3A'); a.rect(x - q, y, 2 * q + 1, 1, '#6A3E3A')
    cap(a, cx, top, rx, ry, c, SP, seed)
    for x in range(cx - int(stem) - 6, cx + int(stem) + 8, 2): n = 2 + (x * 7) % 4; a.rect(x, h - n, 1, n, '#4E9A62' if x % 4 else '#7FCB78')
    return a


def big_house():
    a = shroom_house(148, 150, RED, 70, 58, 32, 3); x = 104  # a chimney and a lamp by the door
    a.rect(x, 4, 9, 24, '#8E7BA0'); a.rect(x, 4, 3, 24, '#B8A6C8'); a.rect(x - 2, 2, 13, 4, '#6A5880'); a.rect(x - 2, 2, 13, 1, '#B8A6C8'); line(a, 50, 100, 36, 100, '#6A3E3A', 2); a.rect(32, 102, 8, 10, INK); a.rect(33, 103, 6, 8, YL); a.rect(33, 107, 6, 4, Y); return a


def shroom_hills():
    a = Strip(TILE_W, 130); r = random.Random(5)
    for tone, light, base, n, tall in (('#8A5AA0', '#A878BC', 60, 7, (22, 44)), ('#64407E', '#8058A0', 84, 6, (18, 40))):
        for k in range(n):
            x = int((k + r.random() * .5) * TILE_W / n); h = r.randrange(*tall); m = h * r.uniform(.5, .72); a.rect(x - 3, base - h + 4, 6, h + 20, tone)
            for y in range(int(m * .72)): q = m * math.sqrt(1 - (1 - y / (m * .72)) ** 2); a.rect(x - q, base - h - m * .5 + y, 2 * q, 1, tone); a.rect(x - q, base - h - m * .5 + y, max(1, q * .3), 1, light)
        for x in range(TILE_W): t = int(base + 5 * math.sin(TAU * 2 * x / TILE_W + base)); a.rect(x, t, 1, 130 - t, tone); a.px(x, t, light)
    return a


def shroom_lawn():
    """Moss at dusk, with small neighbours."""
    a = Strip(TILE_W, 240); a.a[:] = rows(240, (('#4C7E6A', '#3C6A60', '#7FBE86'), ('#3E6E64', '#305A5A', '#66A67C'), ('#325E5E', '#284C52', '#528E72'), ('#284E54', '#203E48', '#417868')), 6).a; r = random.Random(8)
    for _ in range(190): x, y = r.randrange(TILE_W), r.randrange(4, 236); n = 2 + y // 48; c = '#7FBE86' if y < 100 else '#528E72'; line(a, x, y, x - n // 2, y - n, c); line(a, x + 1, y, x + 1 + n // 2, y - n, c)
    for k in range(24):
        x, y = r.randrange(TILE_W), 12 + int(220 * (k + r.random()) / 24); c = r.choice((RED, BLUE, PINK, RED)); n = 2 + y // 40; a.rect(x - 1, y - n, 2 + n // 3, n + 1, STEM[1]); a.rect(x - 1, y - n, 1, n + 1, STEM[0])
        for q in range(n): m = n * math.sqrt(1 - (1 - (q + 1) / n) ** 2) + 1; a.rect(x - m, y - 2 * n + q, 2 * m + 1, 1, c[1] if q else c[0])
        a.rect(x - n, y - n - 1, 2 * n + 2, 1, c[2]); a.px(x - n // 2, y - n - 2, '#FFF6DF'); a.px(x + n // 2, y - 2 * n + 1, '#FFF6DF')
    return a


def flagstones():
    """The way to the door, wider as it comes."""
    a = Art(120, 150); r = random.Random(4)
    for k in range(11):
        y = 5 + k * k * 1.15 + k * 2; w = 5 + k * 1.7; cx = 60 + 17 * math.sin(k * .62) * (1 - k * .03)
        for s in ((-1, 1) if k % 2 else (0,)): x = cx + s * w * 1.15; h = 1.8 + k * .5; oval(a, x, y + 1.5, w, h, '#4A3C66'); oval(a, x, y, w, h, '#9484B0'); oval(a, x - 1, y - h * .3, w * .78, h * .55, '#B4A4CC')
    return a


def shroom_lamp():
    a = Art(30, 56); a.rect(13, 20, 4, 34, STEM[2]); a.rect(13, 20, 2, 34, STEM[1])
    for d in range(-13, 1): m = 13 * math.sqrt(max(0, 1 - (d / 13) ** 2)); a.rect(15 - m, 20 + d, 2 * m, 1, YL if d < -4 else Y); a.rect(15 - m, 20 + d, max(1, m * .4), 1, '#FFF6DF')
    a.rect(2, 20, 26, 2, '#D98A12'); [disc(a, x, y, q, '#FFFFFF') for x, y, q in ((9, 14, 2), (18, 11, 2.4), (22, 17, 1.4))]; [a.rect(x, 54 - (x * 5) % 4, 1, 2 + (x * 5) % 4, '#7FBE86') for x in range(8, 23, 2)]; return a


def garland():
    a = Art(128, 26)
    for x in range(128): a.px(x, 2 + int(12 * math.sin(x / 127 * math.pi)), '#3A2850')
    for k, x in enumerate(range(8, 124, 14)): y = 3 + int(12 * math.sin(x / 127 * math.pi)); c = (YL, '#FFB07A', '#F9B0D8', '#BFF6C8')[k % 4]; a.rect(x, y, 1, 2, '#3A2850'); a.rect(x - 1, y + 2, 3, 4, c); a.px(x, y + 6, c); a.px(x - 1, y + 2, '#FFFFFF')
    return a


def shrooms():
    yield 'ShroomHouse', big_house(); yield 'ShroomCottage', shroom_house(96, 96, BLUE, 44, 36, 20, 5); yield 'ShroomHut', shroom_house(70, 70, PINK, 32, 27, 14, 6, round_window=False)
    yield 'ShroomHills', shroom_hills(); yield 'ShroomLawn', shroom_lawn(); yield 'ShroomPath', flagstones(); yield 'ShroomLamp', shroom_lamp(); yield 'ShroomGarland', garland()


# ---------------------------------------------------------------- the northern lights
SNOW = ('#F2F8FF', '#C9DAF4', '#9DB4E0', '#7088C0')


def aurora():
    """Curtains of light: columns that fade upwards, thrown in five steps."""
    a = Strip(TILE_W, 190); green, teal, violet = np.array(hx('#7CF5B4')), np.array(hx('#4CD0D8')), np.array(hx('#A070F0'))
    for x in range(TILE_W):
        u = TAU * x / TILE_W
        for k, (y0, amp, strength, seed) in enumerate(((104, 22, .62, .4), (150, 17, .82, 2.2))):
            foot = y0 + amp * math.sin(2 * u + seed) + amp * .4 * math.sin(5 * u + seed * 3); tall = 84 + 22 * math.sin(3 * u + seed) + 10 * math.sin(11 * u); ray = .72 + .28 * math.sin(23 * u + 4 * math.sin(3 * u)) * math.sin(9 * u + seed)
            for y in range(max(0, int(foot - tall)), min(190, int(foot) + 5)):
                q = (foot - y) / tall; v = max(0, 1 - q) ** 1.15 * ray * strength if q >= 0 else strength * (1 + q * tall / 5)
                level = min(5, int(v * 5 + BAYER[y % 4, x % 4])) / 5 * .78
                if level <= 0: continue
                c = green + (teal - green) * min(1, max(0, q) * 2.2) if q < .45 else teal + (violet - teal) * min(1, (q - .45) * 2.4)
                c = np.round(c / 17) * 17; was, old = a.a[y, x, :3].astype(float), a.a[y, x, 3] / 255; out = level + old * (1 - level)
                a.a[y, x] = (*np.clip((c * level + was * old * (1 - level)) / out, 0, 255).astype(np.uint8), int(out * 255))
    return a


def snow_pine(h, seed):
    w = int(h * .62) | 1; a = Art(w, h); m = w // 2; r = random.Random(seed); a.rect(m - 2, h - 8, 4, 8, '#3A3560')
    y = 0; tier = 0
    while y < h - 7:
        n = min(10 + tier * 2, h - 7 - y); wide = 3 + (y + n) * .28
        for q in range(n):
            e = wide * (q + 2) / (n + 1) + (1 if q % 3 == 0 else 0)
            for x in range(round(-e), round(e) + 1): a.px(m + x, y + q, '#2F5F78' if x < -e * .1 else '#24465F')
        for x in range(round(-wide) - 1, round(wide) + 2):
            t = y + n - 3 - int(abs(math.sin(x * .9 + tier)) * 3)
            if abs(x) <= wide: a.rect(m + x, t - (2 if x < 0 else 1), 1, 3, SNOW[0] if x < wide * .2 else SNOW[1]); a.px(m + x, t + 2, SNOW[2]) if x % 3 == 0 else None
        y += max(6, n - 4); tier += 1
    for q in range(7): a.rect(m - q * .3, q, 1 + q * .5, 1, SNOW[0])
    return a


def igloo():
    a = Art(108, 58); c = SNOW
    for y in range(6, 54):
        m = 46 * math.sqrt(max(0, 1 - ((54 - y) / 48) ** 2))
        for x in range(round(-m), round(m) + 1): k = math.hypot((x + 16) / 46, (y - 22) / 44); a.px(48 + x, y, c[0] if k < .5 else c[1] if k < 1 else c[2])
    for k, y in enumerate((16, 27, 38, 49)):
        m = 46 * math.sqrt(max(0, 1 - ((54 - y) / 48) ** 2))
        for x in range(round(-m), round(m) + 1): a.px(48 + x, y + round((x / 46) ** 2 * -3), c[2])
        for q in range(-4, 5):
            x = (q + (k % 2) * .5) * 13
            if abs(x) < m - 3: a.rect(48 + x, y - 10 + (k == 0) * 4, 1, 10 - (k == 0) * 4, c[2])
    for y in range(22, 55): m = 19 * math.sqrt(max(0, 1 - max(0, (40 - y) / 18) ** 2)); a.rect(78 - m, y, 2 * m, 1, c[1]); a.rect(78 - m, y, 4, 1, c[0]); a.rect(78 + m - 4, y, 4, 1, c[2])
    for y in range(28, 55): m = 12 * math.sqrt(max(0, 1 - max(0, (41 - y) / 13) ** 2)); a.rect(78 - m - 1, y, 2 * m + 2, 1, c[3]); a.rect(78 - m, y, 2 * m, 1, YL if y < 42 else Y); a.rect(78 - m * .45, y, m, 1, '#FFF6DF' if y < 46 else YL)
    for x in range(108): n = 3 + int(1.5 * math.sin(x * .2) + 1.5 * math.sin(x * .07)); n = min(n, 1 + min(x, 107 - x) // 3); a.rect(x, 58 - n, 1, n, c[0]) if n > 0 and not 68 < x < 88 else None
    return a


def penguins():
    a = Art(52, 30)
    for x, h, look in ((8, 24, 1), (24, 27, -1), (40, 17, 1)):
        b = 28; w = h * .3; oval(a, x, b - h * .42, w + 1, h * .46, '#1E2348'); oval(a, x, b - h * .84, w * .82, h * .22, '#1E2348'); oval(a, x + look * w * .2, b - h * .36, w * .68, h * .36, '#FFFFFF'); oval(a, x + look * w * .3, b - h * .82, w * .5, h * .12, '#FFFFFF'); a.rect(x + look * w * .3 - (look < 0), b - h * .86, 1, 2, INK); a.rect(x + (look * w * .75 if look > 0 else -w * .75 - 2), b - h * .8, 3, 2, Y); a.rect(x - w * .7, b - 1, 4, 2, Y); a.rect(x + w * .15, b - 1, 4, 2, Y); a.rect(x - w - 1, b - h * .56, 2, h * .32, '#343A6C')
    a.rect(20, 9, 9, 3, CORAL); a.rect(20, 11, 3, 6, CORALD); return a


def snow_field():
    a = Strip(TILE_W, 240); a.a[:] = rows(240, (('#C9DAF4', '#A8BEE6', '#F2F8FF'), ('#B4C8EC', '#94ACDA', '#E2ECFC'), ('#9DB4E0', '#7F98CE', '#CFDDF6'), ('#879FD2', '#6C86BE', '#B9CCEE')), 11, swing=3).a; r = random.Random(3)
    for _ in range(180): a.rect(r.randrange(TILE_W), r.randrange(4, 236), r.randrange(2, 6), 1, r.choice(('#F2F8FF', '#A8BEE6', '#94ACDA')))
    for k in range(20): x, y = int(40 + 34 * math.sin(k * .5)), 20 + k * 11; oval(a, x + (k % 2) * (5 + k * .4), y, 2 + k * .16, 1 + k * .12, '#8AA2D4')
    return a


def polar():
    yield 'PolarAurora', aurora(); yield 'PolarPeaks', ridge(118, ((26, 36), (196, 30), (244, 48), (78, 12), (146, 44)), 1.05, ('#6E82C4', '#5266A8', '#3A4A88', '#A9BCE8'), ('#E6EFFF', '#A4B8E6'), foot='#7488C8')
    yield 'PolarLake', lake(70, ('#5FB8C8', '#4488B4', '#3A64A0', '#345292', '#2E4684', '#A8F5DC'), 3, 46); yield 'PolarPine', snow_pine(92, 2); yield 'PolarPineSmall', snow_pine(58, 3); yield 'PolarIgloo', igloo(); yield 'PolarPenguins', penguins(); yield 'PolarSnow', snow_field()


# ---------------------------------------------------------------- the temple in the desert
GOLD = ('#FFE0A0', '#F2B25E', '#C77C40', '#8E4E38'); SANDS = (('#F9B464', '#E2904C', '#FFD890'), ('#EE9E54', '#D07C44', '#FCC276'), ('#DE8848', '#BC683E', '#F4AC62'), ('#C8713F', '#A25539', '#E6965A'))


def temple():
    a = Art(220, 160); c = GOLD; b = 150
    def block(x0, x1, y0, y1, slope=0):
        for y in range(y0, y1): l, r = x0 + (y1 - y) * slope, x1 - (y1 - y) * slope; a.rect(l, y, r - l, 1, c[1]); a.rect(l, y, max(2, (r - l) * .14), 1, c[0]); a.rect(r - (r - l) * .22, y, (r - l) * .22 + .9, 1, c[2])
    for x, h in ((14, 116), (196, 104)):  # obelisks
        for y in range(h): m = 4 + 3 * y / h; a.rect(x - m, b - h + y, m, 1, c[0]); a.rect(x, b - h + y, m, 1, c[2])
        for y in range(8): a.rect(x - y * .5, b - h - 8 + y, y * .5 + .5, 1, '#FFF6DF'); a.rect(x, b - h - 8 + y, y * .5 + .5, 1, YL)
        [a.rect(x - 3, b - h + y, 2, 3, c[3]) or a.rect(x + 1, b - h + y + 3, 2, 2, c[3]) for y in range(14, h - 12, 12)]; a.rect(x - 9, b - 6, 18, 6, c[1]); a.rect(x - 9, b - 6, 18, 1, c[0])
    for x0, x1 in ((34, 92), (128, 186)):  # the two towers of the gate
        block(x0, x1, 50, b, .1); a.rect(x0 + 7, 44, x1 - x0 - 14, 7, c[1]); a.rect(x0 + 7, 44, x1 - x0 - 14, 2, c[0]); a.rect(x0 + 7, 50, x1 - x0 - 14, 1, c[3])
        for y in range(62, 142, 20): a.rect(x0 + 9, y, x1 - x0 - 18, 1, c[2])
        m = (x0 + x1) // 2; disc(a, m, 76, 8, c[3]); disc(a, m, 76, 6, YL); disc(a, m, 76, 3, Y)
        for k in range(4): x = m - 15 + k * 9; a.rect(x, 100, 4, 3, c[3]); a.rect(x + 1, 104, 2, 8, c[3]); a.rect(x, 120 + k % 2 * 3, 4, 2, c[3]); a.rect(x + (k % 2) * 2, 126, 2, 7, c[3])
    block(84, 136, 70, b); a.rect(80, 64, 60, 8, c[1]); a.rect(80, 64, 60, 2, c[0]); a.rect(80, 71, 60, 1, c[3]); disc(a, 110, 61, 9, c[1]); disc(a, 110, 60, 7, YL); disc(a, 110, 60, 4, '#FFF6DF')
    for s in (-1, 1): poly(a, [(110 + s * 9, 58), (110 + s * 30, 53), (110 + s * 27, 60), (110 + s * 10, 65)], c[2]); line(a, 110 + s * 10, 60, 110 + s * 28, 55, c[0])
    a.rect(92, 84, 36, 66, c[3]); a.rect(95, 87, 30, 63, '#4A2438'); [a.rect(96 + k, 90 + k * 3, 28 - 2 * k, 60 - k * 3, q) for k, q in ((3, '#7E3A34'), (6, '#C8713F'), (9, '#FFC02E'), (12, '#FFF0A8'))]
    for x in (100, 114): a.rect(x, 96, 6, 54, c[1]); a.rect(x, 96, 2, 54, c[0]); a.rect(x + 4, 96, 2, 54, c[2]); a.rect(x - 2, 92, 10, 4, c[0]); [a.rect(x, y, 6, 1, c[2]) for y in range(106, 148, 14)]
    for k in range(4): a.rect(88 - k * 5, 148 + k * 3, 44 + k * 10, 3, c[1]); a.rect(88 - k * 5, 148 + k * 3, 44 + k * 10, 1, c[0])
    return a


def big_sun():
    a = Art(110, 110)
    for y in range(110):
        for x in range(110):
            d = math.hypot(x - 54.5, y - 54.5)
            if d < 54: a.px(x, y, '#FFF6DF' if d < 40 else '#FFE9A8' if d < 47 or (d < 50 and (x + y) % 2) else '#FFD27A')
    return a


def pyramids():
    a = Strip(TILE_W, 74); f = ('#F2A45C', '#D87A4C', '#B45A48')
    for x, h in ((44, 58), (100, 36), (196, 48)):
        for y in range(h):
            for q in range(round(-y * 1.15), round(y * 1.15) + 1): a.px(x + q, 74 - h + y, f[0] if q < y * .22 else f[2] if (y % 7) else f[1])
            if y % 7 == 0: a.rect(x - y * 1.15, 74 - h + y, y * 1.37, 1, f[1])
    return a


def dunes():
    a = Strip(TILE_W, 260); r = random.Random(4); y = 0
    for k, (f, d, l) in enumerate(SANDS):
        p, amp = 1.3 * k + .4, 5 + k * 3
        for x in range(TILE_W):
            u = TAU * x / TILE_W; t = int(y + 8 + amp * math.sin(u * (2 if k % 2 else 1) + p) + amp * .4 * math.sin(u * 3 + p * 2)); a.rect(x, t, 1, 260 - t, f); a.rect(x, t, 1, 2, l)
            falling = max(0, math.cos(u * (2 if k % 2 else 1) + p)) ** .7
            if falling > .1: n = 2 + int((8 + k * 5 + 4 * math.sin(u * 5)) * falling); [a.px(x, t + q, d) for q in range(2, n) if q < n * .7 or (x + q) % 2]
        y += 40 + k * 16
    for _ in range(130): x, y = r.randrange(TILE_W), r.randrange(24, 258); a.rect(x, y, r.randrange(4, 12), 1, r.choice([SANDS[min(3, y // 60)][q] for q in (1, 2)]))
    return a


def oasis():
    a = Art(170, 44); g = ('#8FB84A', '#5E8E42', '#3E6A3E')
    oval(a, 85, 24, 80, 16, '#B8743F'); oval(a, 85, 23, 76, 14, '#3FA7B0'); oval(a, 85, 27, 64, 8, '#2F86A0'); oval(a, 85, 16, 50, 4, '#FFC98A')
    [a.rect(x, y, n, 1, '#FFE9A8') for x, y, n in ((60, 19, 22), (92, 22, 14), (50, 26, 12), (104, 28, 18), (78, 31, 10))]; r = random.Random(3)
    for x in [*range(4, 34, 3), *range(134, 168, 3)]: n = r.randrange(9, 19); y = 30 + r.randrange(-3, 6); line(a, x, y, x + r.randrange(-3, 4), y - n, g[r.randrange(3)], 2 if x % 2 else 1)
    return a


def cat_statue():
    a = Art(52, 78); c = GOLD; a.rect(4, 64, 44, 12, c[1]); a.rect(4, 64, 44, 2, c[0]); a.rect(36, 66, 12, 10, c[2]); a.rect(4, 74, 44, 2, c[3])
    oval(a, 27, 50, 15, 16, c[1]); a.rect(16, 36, 18, 28, c[1]); oval(a, 24, 22, 11, 10, c[1]); poly(a, [(13, 18), (14, 3), (22, 13)], c[1]); poly(a, [(35, 18), (34, 3), (26, 13)], c[2]); a.rect(16, 40, 4, 24, c[0]); a.rect(13, 18, 3, 9, c[0]); oval(a, 34, 52, 8, 13, c[2]); a.rect(14, 60, 12, 4, c[0]); a.rect(28, 60, 12, 4, c[2]); a.rect(15, 31, 18, 5, '#3FA7B0'); a.rect(15, 31, 18, 1, '#8FE0DC'); disc(a, 24, 36, 2, YL); a.rect(18, 21, 4, 2, c[3]); a.rect(27, 21, 4, 2, c[3]); a.rect(23, 25, 3, 2, c[3]); return a.outline(INK)


def desert():
    yield 'DuneSun', big_sun(); yield 'DunePyramids', pyramids(); yield 'DuneTemple', temple(); yield 'DuneSand', dunes(); yield 'DuneOasis', oasis(); yield 'DuneCat', cat_statue()


# ---------------------------------------------------------------- the sanctuary over the clouds
MARBLE = ('#FFFFFF', '#F2E4F4', '#CDB4DC', '#9A80B8'); GILT = ('#FFF0A8', '#FFC94E', '#D9923A')


def column(a, x, top, base, w):
    a.rect(x, top, w, base - top, MARBLE[1]); a.rect(x, top, max(1, w // 3), base - top, MARBLE[0]); a.rect(x + w - max(1, w // 3), top, max(1, w // 3), base - top, MARBLE[2])
    a.rect(x - 2, top - 3, w + 4, 3, GILT[1]); a.rect(x - 2, top - 3, w + 4, 1, GILT[0]); a.rect(x - 2, base - 3, w + 4, 3, MARBLE[1]); a.rect(x - 2, base - 3, w + 4, 1, MARBLE[0])


def rotunda():
    a = Art(200, 214); rock = ('#D9B4D8', '#B088C0', '#8464A2', '#F2D4EA')
    for x in range(6, 195):  # the rock it floats on
        k = (x - 100) / 95; n = 62 * (1 - abs(k) ** 1.6) * (.7 + .3 * math.sin(x * .33) * math.sin(x * .11 + 1)) + 6
        for y in range(int(n)): u = k + .12 * math.sin(y * .3 + x * .1); a.px(x, 146 + y, rock[0] if u < -.35 else rock[1] if u < .3 else rock[2]); (y + int(2 * math.sin(x * .3))) % 13 < 2 and a.px(x, 146 + y, rock[2])
    for k in range(4): m = 60 + k * 12; oval(a, 100, 134 + k * 4, m, 7, MARBLE[2]); oval(a, 100, 132 + k * 4, m, 7, MARBLE[1] if k else MARBLE[0]); a.rect(100 - m * .8, 126 + k * 4 + 5, m * .4, 1, MARBLE[0])
    for y in range(62, 132):  # what shines inside
        for x in range(56, 145):
            d = math.hypot((x - 100) / 46, (y - 106) / 48); a.px(x, y, '#FFFFFF' if d < .28 + BAYER[y % 4, x % 4] * .1 else GILT[0] if d < .62 + BAYER[y % 4, x % 4] * .14 else '#FFD8A8' if d < .95 else '#E8AED0')
    disc(a, 100, 104, 9, GILT[1]); disc(a, 100, 104, 6, '#FFFFFF')
    for x in (50, 66, 82, 111, 127, 143): column(a, x, 62, 132, 8)
    a.rect(42, 50, 116, 10, MARBLE[1]); a.rect(42, 50, 116, 2, MARBLE[0]); a.rect(42, 57, 116, 3, MARBLE[2]); a.rect(42, 54, 116, 1, GILT[1]); [a.rect(x, 52, 2, 5, GILT[1]) for x in range(48, 156, 9)]
    for y in range(12, 50):
        m = 52 * math.sqrt(max(0, 1 - ((50 - y) / 40) ** 2))
        for x in range(round(-m), round(m) + 1): u = x / max(1, m); a.px(100 + x, y, GILT[0] if u < -.35 else GILT[1] if u < .4 else GILT[2])
        for q in (-.72, -.3, .15, .6): a.px(100 + round(m * q), y, GILT[2])
    a.rect(97, 2, 6, 12, MARBLE[1]); a.rect(97, 2, 2, 12, MARBLE[0]); disc(a, 99.5, 3, 3, GILT[0])
    for x in range(14, 188, 3):
        if not 60 < x < 140: a.rect(x, 146 - (x * 5) % 3, 2, 4 + (x * 7) % 5, '#8FD0A0' if x % 2 else '#66B08C')
    return a


def broken_isle(kind):
    a = Art(84, 96); rock = ('#D9B4D8', '#B088C0', '#8464A2')
    for x in range(4, 81):
        k = (x - 42) / 39; n = 34 * (1 - abs(k) ** 1.6) * (.7 + .3 * math.sin(x * .5 + kind)) + 4
        for y in range(int(n)): u = k + .1 * math.sin(y * .3 + x * .1); a.px(x, 58 + y, rock[0] if u < -.3 else rock[1] if u < .3 else rock[2])
        a.rect(x, 55, 1, 5, '#8FD0A0'); a.px(x, 55, '#C8F0C0'); a.rect(x, 60, 1, (x * 7) % 4, '#66B08C')
    for x, t in (((18, 14), (34, 14), (60, 26)) if kind else ((26, 8), (50, 24))): column(a, x, t, 56, 8); [a.px(x + q, t - 3 + (q * 5) % 3, None) for q in range(8)]
    if kind: a.rect(14, 8, 28, 5, MARBLE[1]); a.rect(14, 8, 28, 1, MARBLE[0]); a.rect(14, 12, 28, 1, MARBLE[3])
    return a


def beam():
    a = Art(48, 256)
    for y in range(256):
        for x in range(48):
            d = abs(x - 23.5) / 24; v = (1 - d) ** 1.3 * (.35 + .65 * y / 255); k = int(v * 5 + BAYER[y % 4, x % 4] * .9) / 5
            if k > 0: a.a[y, x] = (*hx('#FFF6D8'), int(255 * min(.85, k * .8)))
    return a


def sanctuary():
    yield 'ShrineTemple', rotunda(); yield 'ShrineIsle', broken_isle(1); yield 'ShrineIsleSmall', broken_isle(0); yield 'ShrineBeam', beam()
    yield 'ShrineCloudsFar', cumulus(130, ('#FFE4E0', '#F9C4D4', '#D8A0CC', '#C08AC8'), 5, 18, (9, 20), 17, 30); yield 'ShrineClouds', cumulus(230, ('#FFF6F4', '#FBDCE8', '#DDB4DC', '#B48CC8'), 13, 30, (18, 34), 11, 44)


# ---------------------------------------------------------------- the city under the sea
DEEP = ('#8FE0DC', '#4FA8B8', '#2F7C98', '#1F5A7C')


def sunken():
    """The lights are on: somebody lives here still."""
    a = Art(236, 176); c = DEEP; b = 160
    def wall(x, w, h): a.rect(x, b - h, w, h + 16, c[1]); a.rect(x, b - h, max(2, w // 5), h + 16, mix(c[0], c[1], .45)); a.rect(x + w - w // 4, b - h, w // 4, h + 16, c[2]); a.rect(x - 2, b - h - 3, w + 4, 4, c[1]); a.rect(x - 2, b - h - 3, w + 4, 1, c[0])
    def dome(cx, y, r):
        for d in range(-r, 1): m = r * math.sqrt(1 - (d / r) ** 2) * (1.06 if d > -r * .5 else 1); [a.px(cx + x, y + d, c[0] if x < -m * .4 else c[1] if x < m * .35 else c[2]) for x in range(round(-m), round(m) + 1)]
        a.rect(cx - 1, y - r - 9, 2, 10, c[1]); disc(a, cx, y - r - 9, 2, YL)
    def lights(x, y, w, n, s=9):
        for k in range(n): a.rect(x + k * s, y, w, 6, YL); a.rect(x + k * s, y + 3, w, 3, Y); a.px(x + k * s + w // 2, y - 1, YL)
    for x, w, h in ((8, 30, 60), (196, 32, 52)): wall(x, w, h); dome(x + w // 2, b - h - 3, w // 2)
    lights(15, 116, 3, 2); lights(204, 124, 3, 2); wall(42, 38, 86); wall(160, 34, 78); dome(177, 78, 16); lights(50, 88, 3, 3); lights(50, 108, 3, 3); lights(167, 98, 3, 3)
    for y in range(42, 72): m = 21 * (1 - (71 - y) / 30); a.rect(61 - m, y, m, 1, c[0]); a.rect(61, y, m, 1, c[2])  # a roof
    wall(88, 60, 104); dome(118, 53, 28); lights(97, 72, 4, 4, 12)
    disc(a, 118, 98, 13, c[3]); disc(a, 118, 98, 11, YL); disc(a, 118, 98, 9, '#FFF6DF'); line(a, 118, 98, 118, 91, INK, 1); line(a, 118, 98, 123, 100, INK, 1)
    a.rect(106, 124, 24, 52, c[3]); disc(a, 117.5, 124, 12, c[3]); a.rect(109, 126, 18, 50, Y); disc(a, 117.5, 126, 9, YL); a.rect(109, 126, 18, 14, YL)
    for x in (92, 98, 134, 140): a.rect(x, 116, 5, 60, c[0] if x < 118 else c[1]); a.rect(x - 1, 113, 7, 3, c[0])
    for x0, n in ((0, 3), (148, 3)):  # arches where the water used to run
        a.rect(x0, 134, n * 29, 5, c[1]); a.rect(x0, 134, n * 29, 1, c[0])
        for k in range(n):
            x = x0 + k * 29
            for y in range(139, 176):
                for q in range(29):
                    if not (abs(q - 14) < 10 and (y > 152 or math.hypot(q - 14, y - 152) < 10.5)): a.px(x + q, y, c[1] if q < 20 else c[2])
    r = random.Random(6)
    for x in range(0, 236):
        col = np.where(a.a[:, x, 3])[0]
        if len(col) and (x // 7) % 3 == 0 and col[0] < 150 and tuple(a.a[col[0], x, :3]) != hx(YL): n = 2 + int(2 + 2 * math.sin(x * .7)); a.rect(x, col[0], 1, n, '#5FC08A'); a.px(x, col[0] + n, '#3A8E78')
    return a


def drowned():
    a = Strip(TILE_W, 120); r = random.Random(4)
    for tone, light, base, n in (('#4FA0BC', '#6CBAD0', 60, 9), ('#3C86A8', '#54A0BC', 84, 7)):
        for k in range(n):
            x = int((k + r.random() * .4) * TILE_W / n); w = r.randrange(12, 24); h = r.randrange(20, 52); a.rect(x, base - h, w, 130, tone); a.rect(x, base - h, 2, 130, light); s = r.randrange(3)
            if s == 0: [a.rect(x + w / 2 - w / 2 * math.sqrt(1 - (d / (w / 2)) ** 2), base - h - d, w * math.sqrt(1 - (d / (w / 2)) ** 2), 1, tone) for d in range(0, w // 2)]
            elif s == 1: [a.rect(x + w / 2 - w / 2 * (1 - d / (w * .9)), base - h - d, w * (1 - d / (w * .9)), 1, tone) for d in range(int(w * .9))]
            else: a.rect(x - 2, base - h, w + 4, 3, light)
            if r.random() < .8: [a.rect(x + 4 + q * 5, base - h + 9, 2, 3, '#FFE9A8') for q in range((w - 6) // 5)]
        for x in range(TILE_W): t = int(base + 5 * math.sin(TAU * 2 * x / TILE_W + base)); a.rect(x, t, 1, 130, tone); a.px(x, t, light)
    return a


def sea_rays():
    a = Art(256, 220)
    for x0, w, k in ((30, 20, .5), (74, 34, .7), (132, 16, .42), (170, 40, .62), (232, 18, .45)):
        for y in range(220):
            v = k * (1 - y / 220) ** .8; x = x0 - y * .34; m = w * (1 + y / 190)
            for q in range(int(m)):
                e = min(1, min(q, m - q) / 5); s = int(v * e * 5 + BAYER[y % 4, int(x + q) % 4] * .9) / 5
                X = int(x + q)
                if s > 0 and 0 <= X < 256: a.a[y, X] = (*hx('#C8FBF4'), int(255 * min(.6, s * .55)))
    return a


def sea_floor():
    a = Strip(TILE_W, 240); a.a[:] = rows(240, (('#4F9CA8', '#3E8698', '#7CC4C4'), ('#3F8698', '#2F7088', '#66ACB4'), ('#316E86', '#245A76', '#5494A4'), ('#265872', '#1C4662', '#3F7C92')), 8, swing=3).a; r = random.Random(5)
    for _ in range(150): a.rect(r.randrange(TILE_W), r.randrange(4, 236), r.randrange(3, 9), 1, r.choice(('#7CC4C4', '#2F7088', '#5494A4')))
    return a


def fallen():
    a = Art(92, 38); c = DEEP; r = random.Random(2)
    for x in range(6, 84):
        t = 12 + int(x * .08); k = (x // 1) % 7; a.rect(x, t, 1, 20, c[1]); a.rect(x, t, 1, 5, c[0]); a.rect(x, t + 14, 1, 6, c[2])
    for y in (18, 24): line(a, 7, y, 83, y + 6, c[2])
    for x, w in ((2, 6), (40, 2), (80, 8)): t = 9 + int(x * .08); a.rect(x, t, w, 26, c[1]); a.rect(x, t, w, 5, c[0]); a.rect(x, t + 18, w, 8, c[2])
    for x in range(12, 78): n = int(2 + 2.2 * math.sin(x * .4)); a.rect(x, 12 + int(x * .08), 1, max(0, n), '#5FC08A')
    for x in range(92): n = 4 + int(2 * math.sin(x * .12)); n = min(n, 1 + min(x, 91 - x) // 2); a.rect(x, 38 - n, 1, n, '#4F9CA8'); a.px(x, 38 - n, '#7CC4C4')
    return a


def city():
    yield 'SunkenCity', sunken(); yield 'SunkenFar', drowned(); yield 'SunkenRays', sea_rays(); yield 'SunkenFloor', sea_floor(); yield 'SunkenColumn', fallen()


def drawings():
    for scene in (shrooms, polar, desert, sanctuary, city): yield from scene()
