"""What several places need: soft lights, letters and little boxes."""
import random

import make_font
from art import *

HOURS = {'dia': 'Day', 'tarde': 'Dusk', 'noche': 'Night'}


def veil(w, h, color, levels):
    """A light or a shadow over whatever is below: rows of one colour, with the
    strength of `levels` (0...1) from top to bottom in woven steps."""
    a = Art(w, h); a.a[..., :3] = hx(color)
    for y in range(h):
        k = levels(y / max(1, h - 1)) * 6
        for x in range(w): a.a[y, x, 3] = int(255 * min(1, int(k + BAYER[y % 4, x % 4] * .95) / 6))
    return a


def write(a, text, x, y, color, bold=True, shadow=None):
    """A word in FGplay's own letters; returns its width."""
    start = x
    for c in text:
        cells, w = make_font.pixels(c, bold)
        for cx, cy in cells:
            if shadow: a.px(x + cx + 1, y + cy + 1, shadow)
        for cx, cy in cells: a.px(x + cx, y + cy, color)
        x += w
    return x - start


def width(text, bold=True): return sum(make_font.pixels(c, bold)[1] for c in text)


def disc(a, cx, cy, r, c, squash=1.0):
    for y in range(int(-r * squash) - 1, int(r * squash) + 2):
        for x in range(int(-r) - 1, int(r) + 2):
            if x * x + (y / squash) ** 2 <= r * r + .5: a.px(cx + x, cy + y, c)


def ball(a, cx, cy, r, dark, base, light, shine=None):
    """A round thing lit from the top left."""
    disc(a, cx, cy, r + 1, INK); disc(a, cx, cy, r, dark)
    for y in range(-r, r + 1):
        for x in range(-r, r + 1):
            if x * x + y * y <= r * r + .5:
                d = (x + r * .3) ** 2 + (y + r * .35) ** 2
                if d <= (r * .95) ** 2: a.px(cx + x, cy + y, base)
                if d <= (r * .5) ** 2: a.px(cx + x, cy + y, light)
    if shine: a.rect(cx - r // 2, cy - r // 2 - 1, 2, 1, shine)


def box(a, x, y, w, h, face, light, dark, ink=INK):
    """A block with an outline, a lit top and left and a shaded foot."""
    a.rect(x, y, w, h, ink); a.rect(x + 1, y + 1, w - 2, h - 2, face)
    a.rect(x + 1, y + 1, w - 2, 1, light); a.rect(x + 1, y + 1, 1, h - 2, light)
    a.rect(x + w - 2, y + 2, 1, h - 3, dark); a.rect(x + 1, y + h - 2, w - 2, 1, dark)


def shaded(cols, k): return [mix(c, '#1B1B4A', k) for c in cols]


def cropped(a):
    """Without its empty margins."""
    rows = np.where(a.a[..., 3].any(1))[0]; cols = np.where(a.a[..., 3].any(0))[0]
    o = Art(cols[-1] - cols[0] + 1, rows[-1] - rows[0] + 1); o.a = a.a[rows[0]:rows[-1] + 1, cols[0]:cols[-1] + 1].copy(); return o


# ---------------------------------------------------------------- at other hours
TINTS = {'dia': None, 'tarde': ((.97, .78, .80), (12, 0, 16)), 'noche': ((.42, .46, .72), (8, 6, 22))}
BY_THE_FIRE = {'dia': None, 'tarde': ((.92, .78, .78), (10, 2, 12)), 'noche': ((.60, .50, .62), (10, 5, 22))}


def at(a, t, keep=(), tints=TINTS):
    """The same drawing in the light of another hour. `keep` are the colours of
    its own lights, and the ink never changes."""
    if not tints[t]: return a
    gain, lift = tints[t]; o = Art(a.w, a.h); o.a = a.a.copy(); rgb = a.a[..., :3].astype(float) * np.array(gain) + np.array(lift)
    still = np.zeros((a.h, a.w), bool)
    for c in (INK, *keep): still |= (a.a[..., :3] == np.array(hx(c))).all(-1)
    o.a[..., :3] = np.where(still[..., None], a.a[..., :3], np.clip(rgb, 0, 255)).astype(np.uint8); return o


def hourly(name, a, keep=(), tints=TINTS):
    for t, n in HOURS.items(): yield name + n, at(a, t, keep, tints)


def nightly(name, a, keep=(), tints=TINTS):
    yield name, a; yield name + 'Night', at(a, 'noche', keep, tints)


# ---------------------------------------------------------------- the carpentry of every place
TILE_W = 256


def wood(w, h, c, seed, tall=0, across=False):
    """Boards: `c` is face, shade, light, dark and shine; `tall` their height
    (or their width when they stand up) and 0 is a single one."""
    r = random.Random(seed); a = Art(w, h, c[0]); n = (w if across else h); size = tall or n
    for k, start in enumerate(range(0, n, size)):
        tone = c[0] if k % 3 != 1 else mix(c[0], c[1], .3)
        if across: a.rect(start, 0, size, h, tone); a.rect(start, 0, 1, h, c[2]); a.rect(start + size - 1, 0, 1, h, c[3])
        else: a.rect(0, start, w, size, tone); a.rect(0, start, w, 1, c[2]); a.rect(0, start + size - 1, w, 1, c[3])
        for _ in range((w * h) // max(1, n // size) // 90):
            if across: x, y = start + r.randrange(2, max(3, size - 2)), r.randrange(h); a.rect(x, y, 1, r.randrange(4, 13), c[1] if r.random() < .75 else c[2])
            else: x, y = r.randrange(w), start + r.randrange(2, max(3, size - 2)); a.rect(x, y, r.randrange(4, 13), 1, c[1] if r.random() < .75 else c[2])
        for _ in range(max(1, (h if across else w) // 90)):
            if across: x, y = start + r.randrange(2, max(3, size - 3)), r.randrange(4, max(5, h - 4)); a.rect(x, y, 2, 3, c[3]); a.px(x, y + 1, c[1])
            elif size > 5: x, y = r.randrange(4, max(5, w - 6)), start + r.randrange(2, max(3, size - 3)); a.rect(x, y, 3, 2, c[3]); a.px(x + 1, y, c[1])
    return a


def ledge(c, extra=None):
    """What the cartridges stand on, ten rows and repeated sideways."""
    a = Art(TILE_W, 10); a.rect(0, 0, TILE_W, 10, INK); a.blit(wood(TILE_W, 7, c, 5), 0, 1); a.rect(0, 1, TILE_W, 1, c[4]); a.rect(0, 7, TILE_W, 1, c[3])
    if extra: extra(a)
    return a


def plaque(c, seed=7, extra=None):
    """The board of a sign, repeated sideways: its frame is the app's."""
    a = wood(TILE_W, 17, c, seed); a.rect(0, 0, TILE_W, 1, c[4]); a.rect(0, 1, TILE_W, 1, c[2]); a.rect(0, 15, TILE_W, 2, c[1])
    if extra: extra(a)
    return a


def canopy(stripes, bar):
    """The awning of the stall: a bar and two stripes with a scalloped end."""
    a = Art(24, 23); a.rect(0, 0, 24, 6, INK); a.rect(0, 1, 24, 4, bar[0]); a.rect(0, 1, 24, 1, bar[1])
    for x in range(24):
        c = stripes[x // 12]; m = x % 12; d = int(5 - abs(m - 5.5) // 2.2)
        a.rect(x, 6, 1, 10, c[0]); a.rect(x, 6, 1, 1, c[1]); a.rect(x, 15, 1, d + 1, c[2]); a.px(x, 16 + d, INK)
    return a


def counter(c, seed=3, tall=16, extra=None):
    """The front of the stall."""
    a = wood(64, 80, c, seed, tall); a.rect(0, 0, 64, 1, c[4]); a.rect(0, 74, 64, 6, c[1]); a.rect(0, 74, 64, 1, c[3])
    if extra: extra(a)
    return a


def crate(c, w=98, h=26, seed=6, extra=None):
    """What the cartridge of a game stands on in its own page."""
    a = Art(w, h); a.rect(0, 0, w, h, INK); a.blit(wood(w - 2, 6, c, seed), 1, 1); a.rect(1, 1, w - 2, 1, c[4]); a.rect(0, 7, w, 1, INK); a.blit(wood(w - 2, h - 9, c, seed + 1, 8), 1, 8)
    for x in (1, w - 9): a.rect(x, 8, 8, h - 9, c[1]); a.rect(x, 8, 1, h - 9, c[2]); a.rect(x + 7, 8, 1, h - 9, c[3]); a.rect(x + 3, 11, 2, 2, INK); a.rect(x + 3, h - 6, 2, 2, INK)
    if extra: extra(a)
    return a


def sidebar(c, seed=2, wide=21, extra=None, carved=False):
    """The board beside the library on a Mac. There are names all over it:
    `carved` keeps the shapes of `extra` in the tones of the board."""
    a = wood(126, 256, c, seed, wide, across=True); a.rect(0, 0, 2, 256, c[3]); a.rect(124, 0, 1, 256, c[3]); a.rect(125, 0, 1, 256, INK)
    if extra:
        bare = a.a.copy(); extra(a)
        if carved:
            for y, x in zip(*np.where((a.a != bare).any(axis=2))): k = a.a[y, x, :3] @ (.3, .59, .11); a.a[y, x, :3] = hx(c[2] if k > 150 else mix(c[0], c[2], .5) if k > 96 else c[1] if k > 52 else c[3])
    return a


def grains(a, cols, n, seed, long=(1, 3)):
    """Loose specks over a surface that repeats."""
    r = random.Random(seed)
    for _ in range(n): a.rect(r.randrange(a.w), r.randrange(a.h), r.randrange(long[0], long[1] + 1), 1, r.choice(cols))


def strata(cols, seed, w=TILE_W, h=256):
    """Ground cut open: four tones in soft waves, with pebbles."""
    r = random.Random(seed); a = Tile(w, h, cols[0]); p1, p2 = r.random() * 6, r.random() * 6
    for x in range(w):
        for y in range(h):
            d = (y + 5 * math.sin(2 * math.pi * 2 * x / w + p1) + 2.5 * math.sin(2 * math.pi * 7 * x / w + p2)) % 64
            if d > 44: a.px(x, y, cols[1])
            if 43 <= d < 44.6: a.px(x, y, cols[2])
    grains(a, [cols[2], cols[3], cols[1]], w * h // 420, seed + 1); return a


def border(front, below, wave, seed=4):
    """Where a scene ends and its shelves begin, 32 rows: `front` is the
    colour of the scene's ground with its light and its shade."""
    a = Art(TILE_W, 32); r = random.Random(seed)
    for x in range(TILE_W):
        t = int(wave(x)); a.a[t:, x] = below.a[:32 - t, x]; deep = t + 5 + int(1.6 * math.sin(2 * math.pi * 9 * x / TILE_W) + 1.2 * math.sin(2 * math.pi * 23 * x / TILE_W))
        a.rect(x, t, 1, deep - t, front[0]); a.px(x, t, front[1]); a.px(x, t + 1, front[1]); a.rect(x, deep, 1, 2, front[2]); a.px(x, deep + 2, INK if (x * 5) % 7 < 3 else front[2])
    return a


def turf(x): return 8 + 2.2 * math.sin(2 * math.pi * 2 * x / TILE_W + 1) + 1.2 * math.sin(2 * math.pi * 7 * x / TILE_W + .3)


# ---------------------------------------------------------------- stone, fire and snow
def masonry(w, h, c, seed, row=10, long=(12, 21), wrap=True):
    """Rough stones in courses: `c` is face, shade, light and mortar."""
    r = random.Random(seed); a = Tile(w, h, c[3]) if wrap else Art(w, h, c[3]); y = 0; k = 0
    while y < h:
        n = min(row, h - y); x = start = -(k % 2) * 7 if wrap else 0; cuts = []
        while x < w + start - 6: size = r.randrange(*long); cuts.append(size); x += size
        cuts[-1] += w + start - x; x = start
        if cuts[-1] < 6 and len(cuts) > 1: last = cuts.pop(); cuts[-1] += last
        for size in cuts:
            f = mix(c[0], c[1], r.choice([0, 0, .25, .5])) if r.random() < .8 else mix(c[0], c[2], .3); a.rect(x, y, size - 1, n - 1, f)
            a.rect(x + 1, y, size - 3, 1, c[2]); a.rect(x, y + 1, 1, n - 4, mix(f, c[2], .5)); a.rect(x + 1, y + n - 2, size - 2, 1, c[1]); a.rect(x + size - 2, y + 1, 1, n - 2, c[1])
            for q in ((x, y), (x + size - 2, y), (x, y + n - 2), (x + size - 2, y + n - 2)): a.px(*q, c[3])
            for _ in range(size // 7): a.rect(x + r.randrange(2, max(3, size - 4)), y + r.randrange(2, max(3, n - 3)), 2, 1, c[1])
            x += size
        y += row; k += 1
    return a


def flames(w, h, f, seed=1, ink=None):
    """A fire that never burns the same way: tongues in five steps of heat."""
    level = np.zeros((h, w)); r = random.Random(seed * 100 + f)
    for u, tall, wide in ((.5, 1, .30), (.27, .68, .22), (.74, .74, .22), (.4, .82, .2), (.62, .6, .2)):
        top = h * (1 - tall * r.uniform(.78, 1)); cx = w * u; sway = r.uniform(-1, 1) * w * .07
        for y in range(int(max(0, top)), h):
            k = max(0, (y - top) / max(1, h - top)); half = w * wide * k ** .85 * (1 if k < .72 else 1 - (k - .72) * .8); c = cx + sway * (1 - k) * math.sin(k * 5 + f)
            for x in range(w):
                e = abs(x - c) / max(.6, half)
                if e <= 1: level[y, x] = max(level[y, x], (1.02 - e) * min(1, k * 1.15 + .12))
    a = Art(w, h)
    for y in range(h):
        for x in range(w):
            v = level[y, x]
            if v > 0: a.px(x, y, '#FFFFFF' if v > .84 else YL if v > .62 else Y if v > .36 else CORAL if v > .15 else CORALD)
    return a.outline(ink) if ink else a


def snowed(a, cols, deep=3, seed=2, skip=0):
    """Snow on everything that looks at the sky."""
    o = Art(a.w, a.h); o.a = a.a.copy(); r = random.Random(seed)
    for x in range(a.w):
        for y in range(skip, a.h):
            if a.a[y, x, 3] and (y == 0 or not a.a[y - 1, x, 3]):
                n = deep + int(1.4 * math.sin(x * .9 + y) + r.random())
                for q in range(n):
                    if y + q < a.h and a.a[y + q, x, 3]: o.px(x, y + q, cols[0] if q < n - 1 else cols[1])
    return o


# ---------------------------------------------------------------- shapes
def line(a, x0, y0, x1, y1, c, w=1):
    n = int(max(abs(x1 - x0), abs(y1 - y0), 1))
    for q in range(n + 1): a.rect(round(x0 + (x1 - x0) * q / n), round(y0 + (y1 - y0) * q / n), w, w, c)


def poly(a, points, c):
    """A flat shape; `c` is a colour or what gives one for each pixel."""
    xs, ys = [p[0] for p in points], [p[1] for p in points]
    for y in range(int(min(ys)), int(max(ys)) + 1):
        cuts = []
        for (x0, y0), (x1, y1) in zip(points, points[1:] + points[:1]):
            if (y0 <= y + .5) != (y1 <= y + .5): cuts.append(x0 + (y + .5 - y0) * (x1 - x0) / (y1 - y0))
        cuts.sort()
        for l, r in zip(cuts[::2], cuts[1::2]):
            for x in range(round(l), round(r)): a.px(x, y, c(x, y) if callable(c) else c)


def oval(a, cx, cy, rx, ry, c, rough=0):
    for y in range(-int(ry) - 1, int(ry) + 2):
        for x in range(-int(rx) - 1, int(rx) + 2):
            if (x / rx) ** 2 + (y / ry) ** 2 <= 1 + rough * math.sin(x * 2.1 + y * 1.3): a.px(cx + x, cy + y, c(cx + x, cy + y) if callable(c) else c)


def grow(a, m=1):
    """With an empty margin, to have where to draw the outline."""
    o = Art(a.w + 2 * m, a.h + 2 * m); o.blit(a, m, m); return o


def inked(a): return cropped(grow(a).outline(INK))
