"""Landscapes to look at, for whoever prefers one behind the app to a place of
their own: a crystal cave, a castle by night, a land of lava, ruins in the wood
and islands in the sky. Each has its one hour."""
from .comun import *

TAU = 2 * math.pi


class Strip(Art):
    """A drawing that repeats sideways only."""
    def px(s, x, y, c): super().px(int(x) % s.w, y, c)

    def rect(s, x, y, w, h, c):
        x, w = int(x), int(x + w) - int(x)
        for q in range(x, x + min(w, s.w)): super().rect(q % s.w, y, 1, int(y + h) - int(y), c)


# ---------------------------------------------------------------- what they share
def ridge(h, peaks, slope, c, snow=None, rough=1.6, w=TILE_W, foot=None):
    """Mountains that repeat, the farthest first: lit from the left, in shade
    on the right. `peaks` are (x, top) and `c` light, face, shade and rim."""
    a = Strip(w, h)
    for n, (px, t) in enumerate(peaks):
        side = lambda d: abs(d) * slope * (1 + .10 * math.sin(abs(d) * .11 + n)) + rough * (math.sin(d * .53 + n) + .6 * math.sin(d * 1.27 + n * 2)) * min(1, abs(d) / 6)
        reach = int((h - t) / slope * 1.12) + 4
        for d in range(-min(reach, w // 2), min(reach, w // 2)):
            top = int(t + side(d))
            for y in range(max(0, top), h):
                k = d - (2.6 * math.sin((y - t) * .33 + n) + 1.5 * math.sin((y - t) * .9)); f = c[0] if k < -(y - top) * .35 - 2 else c[1] if k < 0 else c[2]
                if snow and y - t < 24 + 5 * math.sin(d * .7) + 3 * math.sin(d * 1.9) - abs(d) * .25: f = snow[0] if k < 0 else snow[1]
                a.px(px + d, y, f)
            if top >= 0: a.px(px + d, top, snow[0] if snow and top - t < 22 else c[3])
    if foot:
        for x in range(w):
            for y in range(h - 24, h):
                if a.a[y, x, 3] == 0 or (y - h + 24) / 24 > BAYER[y % 4, x % 4]: a.px(x, y, foot)
    return a


def rows(h, tones, seed, waves=(2, 5), w=TILE_W, swing=2.0):
    """Ground that comes closer: each strip taller than the last. `tones` are
    face, shade and light of each strip."""
    a = Strip(w, h, tones[0][0]); r = random.Random(seed); y = 0; n = len(tones); total = sum(range(2, n + 2))
    for k, (f, d, l) in enumerate(tones):
        tall = h * (k + 2) / total; p = r.random() * 6
        for x in range(w):
            t = int(y + (swing * (math.sin(TAU * waves[0] * x / w + p) + .5 * math.sin(TAU * waves[1] * x / w + p * 2)) if k else 0))
            Art.rect(a, x, max(0, t), 1, h - max(0, t), f); Art.rect(a, x, max(0, t), 1, 1, l)
            if k: Art.rect(a, x, t - 2, 1, 2, tones[k - 1][1])
        y += tall
    return a


def tower(a, x, base, w, h, c, roof=None, tall=0, over=2, lit=(), flag=None):
    """A round tower: `c` is light, face, shade and joint."""
    a.rect(x, base - h, w, h, c[1]); a.rect(x, base - h, max(1, w // 4), h, c[0]); a.rect(x + w - max(2, w // 3), base - h, max(2, w // 3), h, c[2])
    for k, y in enumerate(range(base - h + 5, base, 6)): [a.px(q, y, c[3]) for q in range(x + (k % 2) * 3, x + w, 6)]
    if roof:
        top = base - h
        for y in range(tall):
            m = (w / 2 + over) * (y + 1) / tall; cx = x + w / 2
            for q in range(round(cx - m), round(cx + m)): a.px(q, top - tall + y, roof[0] if q < cx - m * .35 else roof[1] if q < cx + m * .3 else roof[2])
        a.rect(x - over, top, w + 2 * over, 1, roof[2])
        if flag: a.rect(x + w // 2, top - tall - 9, 1, 10, c[3]); poly(a, [(x + w // 2 + 1, top - tall - 9), (x + w // 2 + 9, top - tall - 6), (x + w // 2 + 1, top - tall - 3)], flag)
    else:
        a.rect(x - 1, base - h, w + 2, 3, c[1]); a.rect(x - 1, base - h, w + 2, 1, c[0])
        for q in range(x - 1, x + w + 1, 4): a.rect(q, base - h - 3, 2, 3, c[0] if q < x + w / 2 else c[1])
    for lx, ly, lh in lit: a.rect(x + lx, base - h + ly, 3, lh, YL); a.px(x + lx + 1, base - h + ly - 1, YL); a.rect(x + lx, base - h + ly + lh - 2, 3, 2, Y)


def crag(a, points, c, seed=1):
    """A rock with its light on the left and its cracks."""
    r = random.Random(seed); xs = [p[0] for p in points]; l, w = min(xs), max(xs) - min(xs); s = Art(a.w, a.h); poly(s, points, c[1]); m = s.a[..., 3] > 0
    for y in range(a.h):
        row = np.where(m[y])[0]
        if not len(row): continue
        x0, x1 = row[0], row[-1]
        for x in row:
            u = (x - x0) / max(1, x1 - x0); k = u + .10 * math.sin(y * .45 + x * .12) + .06 * math.sin(y * 1.3); f = c[0] if k < .26 else c[1] if k < .62 else c[2]
            if (y * 2 + int(5 * math.sin(x * .13 + seed) + 3 * math.sin(x * .31))) % 21 < 2 and k > .1: f = mix(f, c[2], .7)
            a.px(x, y, f)
            if y == 0 or not m[y - 1, x]: a.px(x, y, c[3])
    return a


def fall(w, h, c, seed=2, foam=True):
    """Water that drops: face, light and shine."""
    a = Art(w, h, c[0]); r = random.Random(seed)
    for _ in range(w * h // 26): x, y = r.randrange(w), r.randrange(-6, h); a.rect(x, y, 1, r.randrange(5, 14), r.choice((c[1], c[1], c[2])))
    a.rect(0, 0, 1, h, c[1]); a.rect(w - 1, 0, 1, h, c[1]); a.rect(0, 0, w, 2, c[2])
    if foam: [disc(a, r.randrange(w), h - 1 - r.randrange(3), r.choice((1, 2, 2)), c[2]) for _ in range(w // 2)]
    return a


def lake(h, tones, seed, dense=60):
    """Still water: darker the closer, with lights lying on it."""
    a = Strip(TILE_W, h, tones[0]); r = random.Random(seed)
    for y in range(h):
        k = y / h * (len(tones) - 2); i = int(k)
        for x in range(TILE_W): Art.px(a, x, y, tones[min(len(tones) - 2, i + (1 if k - i > BAYER[y % 4, x % 4] else 0))])
    for _ in range(TILE_W * h // dense): y = int(h * r.random() ** 1.3); x = r.randrange(TILE_W); n = 2 + int(y / h * 9) + r.randrange(3); a.rect(x, y, n, 1, tones[-1] if r.random() < .5 else mix(tones[-1], tones[1], .5))
    return a


def cumulus(h, c, seed, base=26, tall=(12, 26), n=15, step=34):
    """A sea of clouds, bank after bank: light, face, shade and what is far below."""
    a = Strip(TILE_W, h); r = random.Random(seed); y0 = base; k = 0
    while y0 < h + base:
        dim = min(.75, k * .22); light, face, shade = (mix(q, c[3], dim) for q in c[:3])
        blobs = [((q + r.random() * .5 + (k % 2) * .5) * TILE_W / n, y0 + r.randrange(-3, 6), r.randrange(*tall)) for q in range(n)]
        for x in range(TILE_W): Art.rect(a, x, y0 + 4, 1, h, face)
        for tone, dx, dy, dr in ((shade, 2, 2, 0), (face, 0, 1, -1), (light, -2, -1, -3)):
            for x, y, q in blobs: disc(a, round(x + dx), round(y + dy), max(2, q * .72 + dr), tone, .82)
        for x, y, q in blobs: disc(a, round(x + 3), round(y + 7), max(2, q * .72 - 1), face, .8)
        for y in range(y0 + 10, min(h, y0 + 10 + step)):
            for x in range(TILE_W):
                if (y - y0 - 10) / step * .8 > BAYER[y % 4, x % 4]: Art.px(a, x, y, shade)
        y0 += step; k += 1
    return a


# ---------------------------------------------------------------- the crystal cave
CYAN = ['#8FF3EE', '#3CC4D6', '#1F7FA8', '#E8FFFF']
LILAC = ['#D9A8FF', '#9A62E0', '#5A34A6', '#FBEAFF']
ROSE = ['#FFB4E4', '#E066B8', '#93358F', '#FFF0FA']
ROCK = ['#4A3A80', '#33285F', '#221A47', '#6A55A6']


def shard(a, x, base, w, h, lean, c):
    """One crystal: three faces and a slanted end."""
    tip = min(h * .3, w * 1.1); m = w * .42
    p = lambda q, y: (x + q + lean * (y / h), base - y)
    poly(a, [p(-w / 2 - 1, 0), p(-w / 2 - 1, h - tip), p(-w * .05, h + 1.6), p(w / 2 + 1, h - tip * 1.2), p(w / 2 + 1, 0)], '#1B1440')
    poly(a, [p(-w / 2, 0), p(-w / 2, h - tip), p(-w * .05, h), p(w / 2, h - tip * 1.2), p(w / 2, 0)], c[1])
    poly(a, [p(-w / 2, 0), p(-w / 2, h - tip), p(-w * .05, h), p(-w / 2 + m, h - tip * 1.1), p(-w / 2 + m, 0)], c[0])
    poly(a, [p(w * .2, 0), p(w * .2, h - tip * 1.35), p(w / 2, h - tip * 1.2), p(w / 2, 0)], c[2])
    if w > 6: line(a, *p(-w / 2 + 2, h * .25), *p(-w / 2 + 2, h - tip - 2), c[3], 1 if w < 12 else 2)


def cluster(w, h, things):
    a = Art(w, h)
    for t in things: shard(a, t[0], h - 1, *t[1:])
    for x in range(w):
        n = int(5 + 3 * math.sin(x * .3) + 2 * math.sin(x * .9)); n = min(n, 1 + min(x, w - 1 - x)); a.rect(x, h - n, 1, n, ROCK[1]); a.px(x, h - n, ROCK[3])
    return a


def cave_wall():
    a = Strip(TILE_W, 128, '#2A2058'); r = random.Random(4)
    for _ in range(70):
        x, y, s = r.randrange(TILE_W), r.randrange(128), r.randrange(7, 19); c = r.choice(('#322768', '#241B4C', '#2E2462', '#1F1743'))
        poly(a, [(x, y), (x + s * .6, y - s * .5), (x + s * 1.3, y), (x + s, y + s * .7), (x + s * .3, y + s * .6)], c); line(a, x, y, x + s * .6, y - s * .5, '#3C2F7A')
    grains(a, ['#5FD6E0', '#9A62E0', '#3C2F7A', '#3C2F7A'], 46, 6, (1, 1)); return a


def spikes(h, c, seed, n, long):
    """What hangs from the roof, repeated sideways."""
    a = Strip(TILE_W, h); r = random.Random(seed); roof = [int(h * .16 + 4 * math.sin(TAU * 3 * x / TILE_W) + 2 * math.sin(TAU * 8 * x / TILE_W + 1)) for x in range(TILE_W)]
    for k in range(n):
        x = int((k + r.random() * .7) * TILE_W / n); w = r.randrange(9, 19); t = r.randrange(int(h * long[0]), int(h * long[1]))
        for y in range(t):
            m = w / 2 * (1 - y / t) ** .8
            for q in range(round(-m), round(m) + 1): a.px(x + q, y, c[0] if q < -m * .35 else c[1] if q < m * .4 else c[2])
    for x in range(TILE_W): a.rect(x, 0, 1, roof[x], c[1]); a.px(x, roof[x], c[2])
    grains(a.__class__(1, 1), [c[0]], 0, 1); return a


def chamber():
    """The next cave, with its own light."""
    a = Art(216, 150); steps = ('#33306E', '#2F4F8E', '#2C78A8', '#35A6BC', '#6FDCD6', '#C8FBEA')
    for y in range(150):
        for x in range(216):
            an = math.atan2(y - 92, x - 108); d = math.hypot((x - 108) / 104, (y - 92) / 86) * (1 + .05 * math.sin(an * 7) + .035 * math.sin(an * 15 + 1) + .015 * math.sin(an * 31))
            if d < 1: k = (1 - d) * 6.4 + (BAYER[y % 4, x % 4] - .5) * .7; a.px(x, y, steps[max(0, min(5, int(k)))])
    for x, h, w, c in ((40, 34, 9, '#2F5F98'), (58, 52, 11, '#2C6CA0'), (74, 30, 8, '#3486B0'), (146, 44, 10, '#2C6CA0'), (164, 60, 12, '#2F5F98'), (180, 30, 8, '#2F5F98')): poly(a, [(x - w / 2, 130), (x - w / 2, 130 - h * .8), (x, 130 - h), (x + w / 2, 130 - h * .78), (x + w / 2, 130)], c); poly(a, [(x - w / 2, 130), (x - w / 2, 130 - h * .8), (x, 130 - h), (x - 1, 130)], mix(c, '#9FF0EA', .3))
    a.blit(fall(16, 74, ('#8FE4E4', '#C8FBEA', '#FFFFFF'), 5), 102, 56)
    for x in range(216):
        t = 128 + int(2 * math.sin(x * .2)); [a.px(x, y, '#241B4C') for y in range(t, 150) if a.a[y, x, 3]]
    return a


def grotto():
    yield 'GrottoWall', cave_wall(); yield 'GrottoChamber', chamber(); yield 'GrottoRoofFar', spikes(84, ('#4B3D8E', '#392D72', '#2C2259'), 3, 15, (.4, .95)); yield 'GrottoRoof', spikes(104, ('#2C2154', '#1E163E', '#140E2C'), 8, 13, (.35, .95))
    yield 'GrottoLake', lake(180, ('#2F9AAE', '#216F98', '#1D4E82', '#1D3568', '#1A2450', '#8FF3EE'), 5, 54)
    yield 'GrottoGiants', cluster(120, 146, ((92, 17, 74, 14, LILAC), (24, 17, 82, -14, LILAC), (74, 22, 108, 8, CYAN), (42, 22, 98, -6, ROSE), (58, 28, 136, 1, CYAN), (104, 12, 40, 12, ROSE), (12, 12, 40, -8, CYAN), (82, 14, 46, 6, LILAC), (34, 13, 42, -4, CYAN)))
    yield 'GrottoCluster', cluster(76, 70, ((56, 12, 40, 10, CYAN), (18, 12, 44, -8, ROSE), (36, 16, 62, 0, LILAC), (48, 10, 34, 5, ROSE), (26, 9, 26, -3, CYAN))); yield 'GrottoSprig', cluster(40, 34, ((28, 8, 20, 6, LILAC), (11, 8, 22, -4, CYAN), (19, 9, 30, 0, ROSE)))
    a = Strip(TILE_W, 96); r = random.Random(14)
    for x in range(TILE_W): t = int(18 + 8 * math.sin(TAU * 2 * x / TILE_W) + 5 * math.sin(TAU * 5 * x / TILE_W + 1) + 2 * math.sin(TAU * 17 * x / TILE_W)); a.rect(x, t, 1, 96 - t, '#1E163E'); a.rect(x, t, 1, 2, '#5B4A9A'); a.rect(x, t + 2, 1, 4, '#33285F')
    for _ in range(46): x, y, s = r.randrange(TILE_W), r.randrange(44, 92), r.randrange(6, 15); poly(a, [(x, y), (x + s * .5, y - s * .4), (x + s, y)], '#2A2058')
    yield 'GrottoShore', a


# ---------------------------------------------------------------- the castle by night
STONE = ('#8E9BD2', '#6A76B4', '#48528E', '#3A427A'); TILES = ('#5B6FC4', '#40509C', '#2C376F')


def castle():
    a = Art(196, 200); b = 150
    crag(a, [(20, 200), (14, 176), (34, 158), (30, 146), (62, 138), (98, 134), (140, 138), (166, 148), (164, 160), (182, 178), (178, 200)], ('#4A5590', '#363F74', '#282F5C', '#6E7ABA'), 3)
    tower(a, 86, b, 30, 104, STONE, TILES, 36, 3, ((6, 14, 9), (18, 14, 9), (12, 40, 8), (12, 66, 8)), CORAL)
    tower(a, 58, b, 18, 82, STONE, TILES, 28, 3, ((7, 14, 8), (7, 40, 7))); tower(a, 126, b, 18, 88, STONE, TILES, 28, 3, ((7, 14, 8), (7, 42, 7)))
    tower(a, 34, b, 16, 58, STONE, TILES, 24, 3, ((6, 14, 7),), YL); tower(a, 150, b, 16, 54, STONE, TILES, 24, 3, ((6, 12, 7),), YL)
    for x, w, h in ((44, 24, 36), (68, 24, 52), (110, 24, 52), (136, 22, 34)): tower(a, x, b, w, h, STONE)
    tower(a, 76, b + 2, 48, 44, STONE)
    a.rect(90, 124, 20, 28, '#2A3166'); disc(a, 100, 124, 10, '#2A3166'); a.rect(92, 125, 16, 27, YL); disc(a, 99.5, 125, 8, YL); a.rect(92, 138, 16, 14, Y); [a.rect(x, 117, 1, 35, '#8A5A2C') for x in (95, 99, 103)]; [a.rect(92, y, 16, 1, '#8A5A2C') for y in (126, 134, 142)]
    for x, y in ((52, 124), (76, 112), (82, 118), (118, 118), (124, 112), (144, 126)): a.rect(x, y, 3, 6, YL); a.rect(x, y + 4, 3, 2, Y)
    for k in range(7): y = 152 + k * 7; x = 100 + round(10 * math.sin(k * .9)); w = 16 + k * 3; a.rect(x - w // 2, y, w, 5, '#7C88C4'); a.rect(x - w // 2, y, w, 1, '#A9B6E8'); a.rect(x - w // 2, y + 5, w, 2, '#282F5C')
    r = random.Random(2)
    for x, y, h in ((30, 186, 26), (42, 176, 20), (54, 192, 30), (68, 182, 20), (136, 184, 22), (148, 194, 30), (162, 180, 24), (172, 192, 20)):
        for q in range(h): m = 1 + (q % 8) * .6 + q * .14; [a.px(x + z, y - h + q, '#2A4A78' if z < 0 else '#1E3660') for z in range(round(-m), round(m) + 1)]
    return a


def night_moon():
    a = Art(66, 66); disc(a, 32, 32, 32, '#D9DEF6'); [a.px(x, y, '#F6F4FF') for y in range(66) for x in range(66) if a.a[y, x, 3] and math.hypot(x - 28, y - 28) < 29]
    for x, y, q in ((22, 20, 6), (42, 26, 4), (30, 42, 7), (46, 44, 3), (14, 34, 3), (36, 12, 2)): disc(a, x, y, q, '#C3CAEC'); disc(a, x + 1, y + 1, q - 1, '#D9DEF6')
    return a


def pine_row(h, c, seed, n, tall):
    a = Strip(TILE_W, h); r = random.Random(seed); a.rect(0, h - 10, TILE_W, 10, c[1])
    for k in range(n):
        x = round((k + r.random() * .5) * TILE_W / n); t = r.randrange(*tall)
        for y in range(t): m = 1.5 + (y % 9) * .75 + y * .16; [a.px(x + q, h - 6 - t + y, c[0] if q < -m * .1 else c[1]) for q in range(round(-m), round(m) + 1)]
    return a


def terrace():
    a = Art(TILE_W, 240); c = ('#7C88C4', '#5C679F', '#434C82', '#343C6C')
    for x in range(0, TILE_W, 16):  # the balustrade
        for y in range(12, 38): m = 3 + round(2.2 * math.sin((y - 12) / 26 * math.pi)); a.rect(x + 8 - m, y, 2 * m, 1, c[1]); a.rect(x + 8 - m, y, 2, 1, c[0]); a.rect(x + 8 + m - 2, y, 2, 1, c[2])
    a.rect(0, 4, TILE_W, 9, c[1]); a.rect(0, 4, TILE_W, 2, c[0]); a.rect(0, 12, TILE_W, 1, c[3]); a.rect(0, 37, TILE_W, 8, c[1]); a.rect(0, 37, TILE_W, 1, c[0]); a.rect(0, 44, TILE_W, 1, c[3])
    a.rect(0, 45, TILE_W, 195, c[2]); y = 45; r = random.Random(3)
    for k, n in enumerate((8, 12, 17, 23, 30, 38, 46, 21)):
        w = 32 if k % 2 else 64
        for x in range(-(k % 3) * 11, TILE_W, w): t = mix(c[2], c[1], r.choice((0, .12, .25))); a.rect(x, y, w, n, t); a.rect(x, y, w, 1, mix(t, c[0], .35)); a.rect(x, y, 1, n, c[3])
        a.rect(0, y + n - 1, TILE_W, 1, c[3]); y += n
    return a


def urn_lamp():
    a = Art(24, 60); c = ('#7C88C4', '#5C679F', '#434C82'); a.rect(5, 40, 14, 18, c[1]); a.rect(5, 40, 4, 18, c[0]); a.rect(15, 40, 4, 18, c[2]); a.rect(3, 38, 18, 3, c[0]); a.rect(3, 56, 18, 3, c[1]); a.rect(7, 18, 10, 19, INK); a.rect(8, 20, 8, 15, YL); a.rect(8, 28, 8, 7, Y); a.rect(11, 20, 1, 15, INK); a.rect(6, 16, 12, 3, INK); poly(a, [(7, 16), (12, 9), (17, 16)], INK); a.rect(11, 6, 2, 4, INK); a.rect(6, 36, 12, 2, INK); return a.outline(INK)


def fountain():
    a = Art(104, 76); c = ('#A9B6E8', '#7C88C4', '#5C679F', '#434C82'); w = ('#7FD0F0', '#CFF4FF')
    oval(a, 52, 62, 50, 12, c[2]); a.rect(2, 52, 100, 10, c[2]); oval(a, 52, 52, 50, 11, c[1]); oval(a, 52, 52, 46, 9, '#2F6FA8'); oval(a, 52, 54, 40, 6, '#3F8FC4'); a.rect(47, 26, 10, 30, c[1]); a.rect(47, 26, 3, 30, c[0]); a.rect(54, 26, 3, 30, c[2]); oval(a, 52, 28, 22, 6, c[2]); oval(a, 52, 26, 22, 5, c[1]); oval(a, 52, 26, 18, 3.4, '#3F8FC4'); a.rect(50, 14, 4, 12, c[1])
    for s in (-1, 1):
        for q in range(14): x, y = 52 + s * q, 14 - 6 * math.sin(q / 13 * math.pi) + q * .9; a.rect(x, y, 2, 2, w[q % 3 == 0])
        for q in range(16): x, y = 52 + s * (21 + q * .9), 27 + (q ** 2) * .12; a.rect(x, y, 1, 2, w[q % 3 == 0])
    [a.rect(x, 52 + y, 5, 1, w[1]) for x, y in ((22, 2), (38, 5), (62, 4), (78, 1), (30, -3), (70, -3))]; a.rect(6, 61, 92, 1, c[0]); return a


def keep():
    yield 'RoyalMoon', night_moon(); yield 'RoyalCastle', castle(); yield 'RoyalPeaks', ridge(110, ((30, 22), (92, 6), (150, 30), (214, 12)), .9, ('#4D5AA0', '#3B4685', '#2D366C', '#6A78C0'), ('#C3CAEC', '#8F9BD0'), foot='#4A5698')
    yield 'RoyalLake', lake(90, ('#5A6CB4', '#3F509A', '#2E3B7C', '#222C62', '#1C2452', '#C3CAEC'), 7, 60); yield 'RoyalPines', pine_row(64, ('#23406E', '#1A2F58'), 5, 19, (26, 50))
    yield 'RoyalTerrace', terrace(); yield 'RoyalLamp', urn_lamp(); yield 'RoyalFountain', fountain()


# ---------------------------------------------------------------- the land of lava
HOT = ('#FFF0A8', '#FFC02E', '#FF7A2A', '#D93A1E')
COAL = ('#6A2C38', '#481D2E', '#2E1222', '#93424A')


def volcano():
    a = Art(210, 130)
    for y in range(6, 130):
        k = (y - 6) / 124; l = 92 - 88 * k ** 1.25; r = 118 + 90 * k ** 1.2
        for x in range(round(l), round(r)): u = (x - l) / (r - l) + .05 * math.sin(y * .3) + .03 * math.sin(y * .9 + x * .2); a.px(x, y, COAL[0] if u < .3 else COAL[1] if u < .62 else COAL[2])
        a.px(round(l), y, COAL[3])
    oval(a, 105, 7, 13, 4, HOT[2]); oval(a, 105, 7, 10, 2.4, HOT[0])
    for x0, swing, n, w in ((97, -.34, 112, 5), (106, .06, 122, 6), (115, .42, 96, 4)):
        for y in range(9, 9 + n): x = x0 + swing * (y - 9) + 4 * math.sin(y * .11 + x0); t = max(1, w * (1 - (y - 9) / n * .6)); a.rect(x - t / 2 - 1, y, t + 2, 1, HOT[3]); a.rect(x - t / 2, y, t, 1, HOT[2]); a.rect(x - t / 4, y, max(1, t / 2), 1, HOT[1] if y % 7 else HOT[0])
    return a


def dark_fort():
    """Nobody has ever paid its heating."""
    a = Art(176, 190); s = ('#5C2A3E', '#3E1A2E', '#280F20', '#1C0A18'); r = ('#4A2034', '#2E1224', '#1C0A18')
    crag(a, [(22, 190), (10, 160), (30, 136), (56, 126), (90, 122), (128, 126), (150, 138), (168, 164), (158, 190)], COAL, 5); b = 134
    tower(a, 74, b, 28, 78, s, r, 40, 3, ((6, 14, 10), (18, 14, 10), (12, 40, 8))); tower(a, 50, b, 16, 58, s, r, 30, 2, ((6, 14, 8),)); tower(a, 110, b, 16, 62, s, r, 30, 2, ((6, 14, 8),)); tower(a, 32, b + 4, 12, 34, s, r, 22, 2, ((4, 10, 6),)); tower(a, 132, b + 4, 12, 30, s, r, 22, 2, ((4, 10, 6),))
    for x, w, h in ((42, 24, 26), (112, 24, 26), (62, 52, 34)): tower(a, x, b + 2, w, h, s)
    a.rect(80, 114, 16, 22, HOT[2]); disc(a, 87.5, 114, 8, HOT[2]); a.rect(82, 115, 12, 21, HOT[1]); disc(a, 87.5, 115, 6, HOT[1]); a.rect(84, 122, 8, 14, HOT[0])
    for x, w, y, n in ((50, 7, 134, 56), (122, 8, 132, 58), (84, 9, 136, 54)):
        for q in range(n): X = x + round(1.6 * math.sin((y + q) * .16)); a.rect(X - 1, y + q, w + 2, 1, HOT[3]); a.rect(X, y + q, w, 1, HOT[2]); a.rect(X + 1, y + q, w - 3, 1, HOT[1]); a.rect(X + 2, y + q, max(1, w - 6), 1, HOT[0] if q % 9 < 6 else HOT[1])
    return a


def molten():
    a = Strip(TILE_W, 120, HOT[2]); r = random.Random(6)
    for _ in range(260):
        y = r.randrange(120); x = r.randrange(TILE_W); n = 4 + int(y * .12) + r.randrange(8); c = r.choice((HOT[1], HOT[1], HOT[3], HOT[0])); a.rect(x, y, n, 1, c); a.rect(x + 2, y + 1, max(1, n - 5), 1, c)
    for k in range(38):
        y = 3 + 115 * ((k + r.random()) / 38) ** .9; x = r.randrange(TILE_W); w = 5 + y * .17 + r.randrange(5); h = 1.4 + y * .036 + r.random()
        oval(a, x, y + 1.4, w + 2, h + 1.6, HOT[1]); oval(a, x, y, w + 1, h + .8, HOT[3]); oval(a, x, y, w, h, COAL[1]); oval(a, x - 1, y - h * .3, w - 2, max(.8, h * .6), COAL[0]); a.rect(x - w * .5, y - h * .8, w * .8, 1, COAL[3])
    return a


def basalt():
    """Columns, some taller than others, lit from below."""
    a = Strip(TILE_W, 120); r = random.Random(12); x = 0; k = 0
    while x < TILE_W:
        w = min(TILE_W - x, r.randrange(9, 15)); w = w if TILE_W - x - w > 6 or TILE_W - x == w else TILE_W - x
        t = int(40 + 22 * math.sin(TAU * 1 * x / TILE_W + 1) + 12 * math.sin(TAU * 3 * x / TILE_W) + r.randrange(-5, 6)); a.rect(x, t, w, 120 - t, COAL[1]); a.rect(x, t, w // 3, 120 - t, COAL[0]); a.rect(x + w - 3, t, 3, 120 - t, COAL[2]); a.rect(x, t, w, 3, COAL[3]); a.rect(x + 1, t + 3, w - 2, 1, COAL[0])
        for y in range(t + 14, 120, r.randrange(17, 26)): a.rect(x, y, w, 1, COAL[2])
        if k % 4 == 1: n = r.randrange(24, 52); a.rect(x + w - 1, t + 8, 2, n, HOT[2]); a.rect(x + w - 1, t + 10, 1, n - 6, HOT[1])
        x += w; k += 1
    return a


def smoke():
    a = Art(110, 84); r = random.Random(3)
    for tone, d in (('#4A2236', 0), ('#6A3042', 3), ('#8E4148', 6)):
        q = random.Random(9)
        for k in range(13): x = 16 + k * 6 + q.randrange(-5, 6); y = 72 - k * 5 + q.randrange(-4, 5); disc(a, x - d * .5, y - d * .6, max(2, 7 + k * .8 - d), tone, .85)
    return a


def lava():
    yield 'LavaPeaks', ridge(100, ((18, 24), (70, 8), (118, 34), (168, 4), (224, 22)), 1.35, ('#7A2C36', '#5C2030', '#431628', '#A4444A'), foot='#A83C34'); yield 'LavaVolcano', volcano(); yield 'LavaSmoke', smoke(); yield 'LavaFort', dark_fort(); yield 'LavaRiver', molten(); yield 'LavaBasalt', basalt()


# ---------------------------------------------------------------- ruins in the wood
MOSS = ('#7FCB78', '#4A9A62', '#2C6B52', '#1C4A44'); OLD = ('#A9A6C4', '#7E7BA4', '#565480', '#3E3C64')


def leaves(a, x, y, r, c, seed=1):
    q = random.Random(seed)
    for tone, d, s in ((c[3], 2, 1), (c[2], 0, .9), (c[1], -2, .62), (c[0], -3, .3)):
        for _ in range(int(r * 1.5)): an, m = q.random() * TAU, q.random() ** .5 * r * s; disc(a, round(x + d + m * math.cos(an)), round(y + d + m * math.sin(an) * .62), q.randrange(2, 5), tone)


def far_wood(h, trunk, fog, seed, n, wide):
    a = Strip(TILE_W, h); r = random.Random(seed)
    for k in range(n):
        x = round((k + r.random() * .6) * TILE_W / n); w = r.randrange(*wide); lean = r.uniform(-.03, .03)
        for y in range(h): d = round(lean * (h - y) + 1.4 * math.sin(y * .05 + k)); flare = max(0, (y - h + 16) / 5) ** 1.4; a.rect(x + d - w / 2 - flare, y, w + 2 * flare, 1, trunk[1]); a.rect(x + d - w / 2 - flare, y, max(1, w // 3), 1, trunk[0]); a.rect(x + d + w / 2 - w // 4, y, w // 4, 1, trunk[2])
    for y in range(h):
        for x in range(TILE_W):
            if (y - h * .45) / (h * .6) > BAYER[y % 4, x % 4] and a.a[y, x, 3]: Art.px(a, x, y, fog)
    return a


def canopy_top():
    a = Strip(TILE_W, 118); r = random.Random(8)
    for tone, top, big in ((MOSS[3], 66, 13), (MOSS[2], 46, 11), (MOSS[1], 26, 9)):
        wave = lambda x: top + 15 * math.sin(TAU * 2 * x / TILE_W + big) + 6 * math.sin(TAU * 5 * x / TILE_W + big * 2)
        for x in range(TILE_W): Art.rect(a, x, 0, 1, max(1, int(wave(x))), tone)
        for k in range(32): x = k * 8 + r.randrange(-2, 3); disc(a, x, round(wave(x)), r.randrange(big - 4, big + 1), tone, .8)
    for tone, deep, n in ((MOSS[2], 74, 26), (MOSS[1], 52, 46), (MOSS[0], 34, 46)):
        for _ in range(n):
            x, y = r.randrange(TILE_W), r.randrange(0, deep)
            if a.a[y + 6, x, 3]: a.rect(x, y, 4, 1, tone); a.rect(x + 1, y + 1, 4, 1, tone); a.px(x + 2, y + 2, tone)
    for _ in range(8):
        x = r.randrange(TILE_W); n = r.randrange(84, 116)
        for y in range(54, n): a.px(x + round(math.sin(y * .2)), y, MOSS[2]); a.rect(x + (y % 10 < 5) * 2 - 1, y, 2, 1, MOSS[1]) if y % 5 == 0 else None
    return a


def gate():
    """It still leads somewhere."""
    a = Art(150, 156); g = ('#E8FFFF', '#8FF0F0', '#46B8D8', '#2C6FB0')
    for k in range(3): x, w = 12 - k * 6, 126 + k * 12; y = 132 + k * 8; a.rect(x, y, w, 8, OLD[1]); a.rect(x, y, w, 2, OLD[0]); a.rect(x, y + 7, w, 1, OLD[3]); [a.rect(q, y + 2, 1, 5, OLD[2]) for q in range(x + 9, x + w, 23)]
    st = masonry(150, 132, (OLD[1], OLD[2], OLD[0], OLD[3]), 4, 11, (13, 22), wrap=False)
    for y in range(132):
        for x in range(150):
            d = math.hypot(x - 74.5, y - 58)
            if (y >= 58 and 24 <= x < 126) or (y < 58 and d < 51.5): a.a[y, x] = st.a[y, x]
    for q in range(11): an = math.pi + (q + .5) * math.pi / 11; line(a, 74.5 + 34 * math.cos(an), 58 + 34 * math.sin(an), 74.5 + 51 * math.cos(an), 58 + 51 * math.sin(an), OLD[3])
    for y in range(20, 132):
        for x in range(150):
            d = math.hypot(x - 74.5, y - 58) if y < 58 else abs(x - 74.5)
            if d < 34: k = d / 34 + .12 * math.sin(math.atan2(y - 80, x - 74.5) * 3 + d * .35) + (BAYER[y % 4, x % 4] - .5) * .16; a.px(x, y, g[0] if k < .3 else g[1] if k < .55 else g[2] if k < .82 else g[3])
            elif d < 36: a.px(x, y, OLD[3])
    for x, y, w, h in ((98, 0, 40, 16), (104, 14, 30, 10), (112, 22, 20, 8)): a.a[y:y + h, x:x + w] = 0
    for x, y in ((34, 76), (34, 100), (114, 76), (114, 100)): a.rect(x - 1, y, 3, 1, g[1]); a.rect(x, y - 3, 1, 7, g[1]); a.px(x, y, g[0])
    a.rect(69, 8, 12, 14, OLD[0]); a.rect(70, 9, 10, 12, OLD[1]); disc(a, 75, 15, 3, g[1]); a.px(75, 15, g[0])
    r = random.Random(5)
    for x in range(6, 144):
        col = np.where(a.a[:, x, 3])[0]
        if len(col) and (x * 7) % 11 < 7: n = 2 + int(2.5 + 2.5 * math.sin(x * .35)) + r.randrange(3); a.rect(x, col[0], 1, n, MOSS[1]); a.rect(x, col[0], 1, 2, MOSS[0]); a.px(x, col[0] + n, MOSS[2])
    for x in (28, 33, 44, 118, 122): [a.rect(x + round(math.sin(y * .3)), y, 2, 1, MOSS[1 if y % 4 else 0]) for y in range(20 if x > 60 else 30, 20 + r.randrange(34, 66))]
    for x in range(4, 146, 3): a.rect(x, 130 - (x * 5) % 4, 2, 3, MOSS[1 if x % 2 else 2])
    return a


def pillar():
    a = Art(44, 124); st = masonry(28, 100, (OLD[1], OLD[2], OLD[0], OLD[3]), 9, 14, (15, 24), wrap=False); a.blit(st, 8, 16)
    a.rect(4, 110, 36, 12, OLD[1]); a.rect(4, 110, 36, 2, OLD[0]); a.rect(4, 120, 36, 2, OLD[3]); a.rect(8, 16, 5, 94, mix(OLD[0], OLD[1], .4)); a.rect(30, 16, 6, 94, OLD[2])
    for x in range(8, 36): t = 16 + int(7 + 6 * math.sin(x * .5) + 3 * math.sin(x * 1.4)); a.a[:t, x] = 0; a.rect(x, t, 1, 3, MOSS[1]); a.px(x, t, MOSS[0])
    [a.rect(12 + round(2 * math.sin(y * .16)), y, 2, 1, MOSS[1 if y % 5 else 0]) for y in range(26, 92)]; [a.rect(x, 108 - (x * 5) % 4, 2, 4, MOSS[1]) for x in range(4, 40, 3)]; return a


def wood_floor():
    a = Strip(TILE_W, 240); tone = (('#3A7E62', '#2C6B52', '#62B074'), ('#2F6E58', '#245A4C', '#4A9A62'), ('#275E50', '#1E4C46', '#3A8560'), ('#1F4E48', '#183E3E', '#2F7258')); a.a[:] = rows(240, tone, 4).a; r = random.Random(17)
    for _ in range(220): y = r.randrange(4, 236); x = r.randrange(TILE_W); n = 2 + y // 44; c = MOSS[1] if y < 90 else MOSS[2]; line(a, x, y, x - n // 2, y - n, c); line(a, x + 1, y, x + 1 + n // 2, y - n, c)
    for _ in range(38): x, y = r.randrange(TILE_W), r.randrange(10, 236); q = r.choice(('#BFE8FF', '#E8D8FF', '#8FF0F0')); a.rect(x - 1, y, 3, 1, q); a.rect(x, y - 1, 1, 3, q); a.px(x, y, YL)
    return a


def big_tree():
    """What frames the picture on both sides."""
    a = Art(108, 300); c = ('#6E5A86', '#4C3E68', '#342A50', '#241C3E')
    for y in range(300):
        l = 0; r = 34 + 8 * math.sin(y * .018 + 2) + max(0, (y - 236) / 7) ** 1.55 + max(0, (40 - y) / 6) ** 1.5
        for x in range(l, min(108, round(r))): u = x / r + .05 * math.sin(y * .12) + .04 * math.sin(y * .31 + x); a.px(x, y, c[3] if u < .2 else c[2] if u < .5 else c[1] if u < .85 else c[0])
    for x0, n in ((8, 5), (18, 3), (27, 2)): [a.rect(x0 + round(3 * math.sin(y * .05 + x0)), y, 1, 1, c[3]) for y in range(20, 280) if (y // 13 + n) % 4]
    oval(a, 20, 150, 9, 14, c[3]); oval(a, 21, 152, 6, 10, '#16102C'); [a.rect(x, 149, 2, 3, YL) for x in (17, 23)]
    for y in range(292):
        x = np.where(a.a[y, :, 3])[0][-1]
        if math.sin(y * .07) + math.sin(y * .19) > .5: a.rect(x - 3, y, 4, 1, MOSS[1]); a.px(x, y, MOSS[0])
    [line(a, 20, 104 + q, 76, 84 + q * .5, c[2] if q > 1 else c[1]) for q in range(9)]; line(a, 26, 101, 76, 83, c[0], 1); line(a, 74, 85, 74, 104, '#8A7A70'); a.rect(68, 104, 13, 18, INK); a.rect(70, 107, 9, 12, '#BFF6F6'); a.rect(70, 113, 9, 6, '#6FDCE8'); a.rect(66, 103, 17, 2, OLD[1]); a.rect(74, 107, 1, 12, INK); [leaves(a, x, y, q, MOSS, q) for x, y, q in ((78, 80, 13), (56, 88, 9))]
    for x in range(108):  # the roots go into the grass
        n = int(5 + 3 * math.sin(x * .32) + 2.4 * math.sin(x * .83 + 1) + x * .1); a.a[300 - n:, x] = 0
        if a.a[299 - n, x, 3]: t = 2 + (x * 7) % 5; a.rect(x, 300 - n - t, 1, t + 1, MOSS[1] if x % 3 else MOSS[0])
    return a


def ruins():
    yield 'RuinWoodFar', far_wood(200, ('#7C72A8', '#6A6098', '#5C5288'), '#A08EC0', 4, 15, (6, 11)); yield 'RuinWood', far_wood(220, ('#574C80', '#463C6C', '#382F5A'), '#6A6098', 9, 8, (11, 19)); yield 'RuinCanopy', canopy_top(); yield 'RuinGate', gate(); yield 'RuinPillar', pillar(); yield 'RuinFloor', wood_floor(); yield 'RuinTree', big_tree()


# ---------------------------------------------------------------- islands in the sky
TURF = ('#C8E86B', '#8FD04E', '#54B04A', '#2E8B49'); CLIFF = ('#D9A878', '#B07E5A', '#83583F', '#5E3E36')


def isle(a, cx, top, w, deep, seed=1):
    """A piece of meadow that came loose, roots and all."""
    r = random.Random(seed); m = w / 2; hang = [deep * (1 - abs(k / m) ** 1.7) * (.72 + .28 * math.sin(k * .37 + seed) * math.sin(k * .13)) + 5 for k in range(-int(m), int(m) + 1)]
    for k, n in zip(range(-int(m), int(m) + 1), hang):
        for y in range(int(n)):
            u = k / m + .12 * math.sin(y * .3 + k * .1); f = CLIFF[0] if u < -.35 else CLIFF[1] if u < .3 else CLIFF[2]
            if (y + int(2 * math.sin(k * .3))) % 13 < 2: f = mix(f, CLIFF[3], .45)
            if y > n - 3: f = CLIFF[2] if u < .3 else CLIFF[3]
            a.px(cx + k, top + 5 + y, f)
    oval(a, cx, top + 4, m, 6, TURF[2]); oval(a, cx, top + 3, m - 1, 5, TURF[1])
    for k in range(-int(m), int(m) + 1): n = 3 + round(1.5 + 1.8 * math.sin(k * .55 + seed) + r.random() * 1.6); y = top + 4 + round(6 * math.sqrt(max(0, 1 - (k / m) ** 2))); a.rect(cx + k, y - 2, 1, n, TURF[2]); a.px(cx + k, y - 3, TURF[1]); a.px(cx + k, y + n - 2, TURF[3])
    for _ in range(w // 9): k = r.randrange(-int(m * .8), int(m * .8)); a.rect(cx + k, top + r.randrange(0, 6), 2, 1, TURF[0])


def round_tree(a, x, base, r):
    a.rect(x - 2, base - r, 4, r, CLIFF[3]); a.rect(x - 2, base - r, 1, r, CLIFF[2])
    for tone, d, k in ((TURF[3], 1, 1), (TURF[2], -1, .82), (TURF[1], -3, .5), (TURF[0], -4, .22)): disc(a, x + d, base - round(r * 1.7) + d, r * k, tone, .92)


def big_isle():
    a = Art(214, 206); isle(a, 100, 88, 180, 92, 3); w = ('#6FD0E8', '#B8F0F6', '#FFFFFF')
    round_tree(a, 34, 90, 17); round_tree(a, 164, 92, 14); round_tree(a, 58, 94, 9)
    a.rect(84, 34, 36, 58, '#FFF6DF'); a.rect(84, 34, 8, 58, '#FFFFFF'); a.rect(108, 34, 12, 58, '#E3D2B4'); [a.rect(q, y, 5, 1, '#D8C4A0') for q, y in ((88, 48), (110, 56), (90, 70), (108, 78))]  # the windmill
    poly(a, [(80, 35), (102, 8), (124, 35)], CORAL); poly(a, [(80, 35), (102, 8), (98, 35)], '#FF9A6A'); poly(a, [(108, 35), (102, 8), (124, 35)], CORALD); a.rect(96, 74, 12, 18, '#8A5636'); disc(a, 101.5, 74, 6, '#8A5636'); a.rect(105, 82, 1, 2, Y); a.rect(97, 52, 10, 10, INK); a.rect(98, 53, 8, 8, '#8FD8E8'); a.rect(101, 53, 1, 8, INK); a.rect(98, 56, 8, 1, INK)
    for an in (.5, .5 + math.pi / 2, .5 + math.pi, .5 + 3 * math.pi / 2):
        ux, uy = math.cos(an), math.sin(an); vx, vy = -uy, ux
        poly(a, [(102 + ux * q + vx * z, 32 + uy * q + vy * z) for q, z in ((8, 1), (34, 1), (34, 11), (8, 9))], '#FFF6DF'); line(a, 102, 32, 102 + ux * 35, 32 + uy * 35, '#8A5636', 2); [line(a, 102 + ux * q + vx, 32 + uy * q + vy, 102 + ux * q + vx * 10, 32 + uy * q + vy * 10, '#C89A6A') for q in range(10, 35, 6)]; line(a, 102 + ux * 8 + vx * 9, 32 + uy * 8 + vy * 9, 102 + ux * 34 + vx * 11, 32 + uy * 34 + vy * 11, '#C89A6A')
    disc(a, 102, 32, 3, INK); disc(a, 102, 32, 2, Y)
    a.blit(fall(12, 108, w, 4, foam=False), 132, 94); [a.a[y, x].__setitem__(3, 0) for y in range(150, 202) for x in range(132, 144) if (y - 150) / 52 > BAYER[y % 4, x % 4]]
    oval(a, 137, 92, 13, 3, w[0]); a.rect(128, 91, 16, 1, w[1])
    for x in range(12, 188, 8):
        if not 78 < x < 150: a.rect(x, 86 + (x % 3), 2, 6, '#FFF6DF')
    return a


def small_isle(kind):
    a = Art(110, 92) if kind == 1 else Art(62, 54)
    if kind == 1:
        isle(a, 54, 44, 96, 40, 6)
        for x, h in ((26, 30), (40, 40), (78, 34)):
            for y in range(h): m = 1.5 + (y % 9) * .8 + y * .16; [a.px(x + q, 46 - h + y, TURF[2] if q < 0 else TURF[3]) for q in range(round(-m), round(m) + 1)]
        [a.rect(x, 44, 3, 3, q) for x, q in ((56, CORAL), (62, YL), (68, '#FFFFFF'))]
    else: isle(a, 30, 26, 54, 22, 9); round_tree(a, 24, 28, 9); a.rect(40, 22, 6, 6, '#C9C0D0'); a.rect(40, 22, 6, 1, '#EDE7F2')
    return a


def rope_bridge():
    a = Art(96, 34)
    for x in range(96):
        y = 6 + 18 * math.sin(x / 95 * math.pi); a.rect(x, y - 6, 1, 1, '#83583F'); a.rect(x, y + 4, 1, 3, '#B07E5A' if x % 6 < 5 else '#5E3E36'); a.rect(x, y + 4, 1, 1, '#D9A878' if x % 6 < 5 else '#5E3E36')
        if x % 12 == 0: a.rect(x, y - 6, 2, 11, '#83583F')
    return a


def islands():
    yield 'IsleBig', big_isle(); yield 'IsleMedium', small_isle(1); yield 'IsleSmall', small_isle(0); yield 'IsleBridge', rope_bridge()
    yield 'IsleCloudsFar', cumulus(120, ('#F2FBFF', '#D8F0F6', '#B4DDEC', '#9CD0E6'), 3, 18, (9, 20), 17, 30); yield 'IsleClouds', cumulus(230, ('#FFFFFF', '#EAF7FB', '#C4E4F0', '#A8D8EA'), 11, 30, (18, 34), 11, 44)


def drawings():
    for scene in (grotto, keep, lava, ruins, islands): yield from scene()
