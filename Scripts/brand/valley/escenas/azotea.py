"""A rooftop in the city: laundry in the sun, aerials, a cat who owns the
parapet and, below, the front of the building with its neighbours at home."""
from .comun import *

BRICK = {'dia': ['#7E443C', '#723C38', '#8C4F43', '#552E30'], 'tarde': ['#653648', '#5A3043', '#734053', '#422338'], 'noche': ['#352B4C', '#2E2545', '#41355A', '#1E1734']}
STONE = ['#E6DAC4', '#C4B49C', '#FFF6DF', '#8D7C74']
TILE = ['#C67A5C', '#AE664E', '#D9936F', '#8E4F42']
STEEL = ['#8FA3B8', '#6C7F98', '#B9CAD9', '#4A5872']
PLANT = ['#1B6442', '#2E8B49', '#54B04A', '#8FD04E']
FACE = {'dia': (('#93C3CB', '#82B4C1', '#B2DAD9', '#6FA3B4'), ('#5F97AC', '#4E8199', '#83B4BF', '#3D6C86')),
        'tarde': (('#A2557F', '#8F4977', '#C36F83', '#FFCF87'), ('#6B3A6B', '#5A305F', '#8A4C76', '#FFC76B')),
        'noche': (('#2B3368', '#252C5C', '#3A447E', '#E8B860'), ('#1A204A', '#151A3F', '#2A3262', '#FFD873'))}
GLASS = ('#FFE9A8', '#FFD873', '#F7B24A', YL, Y, '#FFFFFF')


# ---------------------------------------------------------------- the city
def skyline(t, near):
    """Buildings side by side, 256 wide and repeated."""
    face, side, light, lit = FACE[t][near]; h = 118 if near else 128; a = Art(TILE_W, h); r = random.Random(31 + near); x = 0
    while x < TILE_W:
        w = r.randrange(20, 40) if near else r.randrange(14, 30)
        if TILE_W - x - w < 14: w = TILE_W - x
        tall = r.randrange(48, 92) if near else r.randrange(70, 118); y = h - tall; shade = w // 3; kind = r.randrange(5)
        if kind == 0 and w > 22: a.rect(x + 5, y - 7, w - 12, 8, face); a.rect(x + 5, y - 7, w - 12, 1, light); a.rect(x + w - 11, y - 6, 4, 7, side)
        if kind == 1: a.rect(x + w // 2, y - 14, 1, 14, side); a.rect(x + w // 2 - 3, y - 11, 7, 1, side); a.rect(x + w // 2 - 2, y - 8, 5, 1, side); a.px(x + w // 2, y - 15, CORAL)
        if kind == 2: a.rect(x + 4, y - 9, 10, 7, side); a.rect(x + 4, y - 9, 10, 1, light); [a.rect(x + q, y - 2, 1, 2, side) for q in (5, 12)]; poly(a, [(x + 3, y - 8), (x + 9, y - 13), (x + 15, y - 8)], side)
        if kind == 3:
            for q in range(w // 2): a.rect(x + q, y - q // 2, w - 2 * q, 1, face if q % 4 else light)
        a.rect(x, y, w, tall, face); a.rect(x, y, w, 1, light); a.rect(x, y, 1, tall, light); a.rect(x + w - shade, y + 1, shade, tall, side)
        px, py, ww, wh = (6, 8, 3, 4) if near else (5, 6, 2, 2); chance = {'dia': .5, 'tarde': .42, 'noche': .4}[t]
        for yy in range(y + 5, h - 3, py):
            for xx in range(x + 3, x + w - ww - 1, px):
                if t == 'dia': c = light if r.random() < .3 else lit
                else: c = lit if r.random() < chance else mix(side, INK, .35)
                a.rect(xx, yy, ww, wh, c)
        x += w
    return a


def tower():
    """The building with the sign that can be seen from everywhere."""
    a = Art(66, 150); c = ['#7A5A8A', '#66497A', '#9A78A6']; a.rect(4, 42, 58, 108, c[0]); a.rect(44, 42, 18, 108, c[1]); a.rect(4, 42, 1, 108, c[2]); a.rect(2, 38, 62, 5, c[2]); a.rect(2, 42, 62, 1, INK)
    for x in (12, 32, 52): a.rect(x, 30, 2, 9, STEEL[1])
    for q in range(8): a.px(13 + q, 31 + q, STEEL[1]); a.px(33 + q, 31 + q, STEEL[1])
    r = random.Random(4)
    for y in range(50, 148, 14):
        for x in range(9, 56, 13): a.rect(x, y, 7, 9, INK); a.rect(x + 1, y + 1, 5, 7, GLASS[1] if r.random() < .45 else '#3A4A78'); a.rect(x + 1, y + 1, 5, 1, GLASS[0] if r.random() < .3 else '#56689A')
    a.outline(INK); o = Art(70, 152); o.blit(a, 2, 2); o.rect(0, 2, 70, 30, INK); o.rect(1, 3, 68, 28, '#2A1F48'); return o


def neon(on):
    """What the sign says, when it feels like it."""
    a = Art(70, 30); tube = ('#FF6FA8', '#FFD0E4') if on else ('#5A3A66', '#5A3A66'); star_ = ('#7CF0E0', '#FFFFFF') if on else ('#35506A', '#35506A')
    a.rect(4, 3, 62, 1, tube[0]); a.rect(4, 26, 62, 1, tube[0]); a.rect(3, 4, 1, 22, tube[0]); a.rect(66, 4, 1, 22, tube[0]); write(a, 'PLAY', 29, 10, star_[0])
    poly(a, [(13, 8), (23, 15), (13, 22)], tube[0]); poly(a, [(15, 11), (20, 15), (15, 19)], tube[1]); return a


# ---------------------------------------------------------------- the roof
def terrace():
    """Clay tiles in two tones, seen from in front."""
    r = random.Random(9); a = Tile(TILE_W, 64, TILE[0]); y = 0; soft = mix(TILE[0], TILE[1], .75)
    for k, n in enumerate((8, 10, 12, 15, 19)):
        for i in range(8):
            x = i * 32; c = mix(soft if (i + k) % 2 else mix(TILE[0], TILE[2], .35), TILE[1], r.choice([0, 0, .12])); a.rect(x, y, 32, n, c); a.rect(x, y, 32, 1, mix(c, TILE[2], .6)); a.rect(x + 31, y, 1, n, mix(TILE[3], TILE[1], .5))
            for _ in range(2): a.rect(x + r.randrange(3, 24), y + r.randrange(2, n - 2), r.randrange(2, 6), 1, mix(c, TILE[1], .7))
        a.rect(0, y + n - 1, TILE_W, 1, mix(TILE[3], TILE[1], .4)); y += n
    return a


def parapet():
    """A whitewashed wall with its row of tiles on top."""
    a = Tile(TILE_W, 44, STONE[0]); r = random.Random(3)
    for _ in range(26): a.rect(r.randrange(TILE_W), r.randrange(12, 38), r.randrange(4, 14), 1, r.choice([STONE[1], STONE[2], STONE[2]]))
    for x0, y0 in ((34, 16), (170, 20), (220, 13)):
        x, y = x0, y0
        for q in range(9): a.px(x, y, STONE[3]); x += r.choice([-1, 0, 1]); y += 1
    for x, y in ((92, 22), (140, 26)): a.rect(x, y, 13, 9, '#B9705A'); a.rect(x, y + 4, 13, 1, STONE[1]); a.rect(x + 5, y, 1, 4, STONE[1]); a.rect(x + 9, y + 5, 1, 4, STONE[1])
    a.rect(0, 0, TILE_W, 8, INK); a.rect(0, 1, TILE_W, 6, TILE[0]); a.rect(0, 1, TILE_W, 1, TILE[2]); a.rect(0, 5, TILE_W, 2, TILE[1])
    for x in range(0, TILE_W, 16): a.rect(x, 1, 1, 6, TILE[3])
    a.rect(0, 8, TILE_W, 2, STONE[1]); a.rect(0, 40, TILE_W, 4, STONE[1]); a.rect(0, 43, TILE_W, 1, STONE[3]); return a


def tank():
    """The water tank of every roof worth its name."""
    a = Art(62, 96); w = ['#9A6A4A', '#7E533C', '#B9865E', '#5A3831']
    for q in range(16): a.rect(30 - q * 1.7, 2 + q, 3.4 * q + 2, 1, '#6B5A78' if q % 4 else '#8A78A0')
    a.rect(29, 0, 4, 3, '#4C4466'); a.rect(5, 18, 52, 40, w[0])
    for x in range(5, 57, 6): a.rect(x, 18, 1, 40, w[3]); a.rect(x + 1, 18, 1, 40, w[2])
    a.rect(42, 18, 15, 40, w[1]); [a.rect(x, 18, 1, 40, w[3]) for x in (47, 53)]
    for y in (24, 38, 52): a.rect(4, y, 54, 2, '#4C4466'); a.rect(4, y, 38, 1, '#8D86A0')
    a.rect(3, 58, 56, 4, '#4C4466'); a.rect(3, 58, 56, 1, '#8D86A0')
    for x in (6, 29, 52): a.rect(x, 62, 4, 33, '#4C4466'); a.rect(x, 62, 1, 33, '#8D86A0')
    line(a, 9, 64, 30, 92, '#5F5680'); line(a, 30, 64, 9, 92, '#5F5680'); line(a, 32, 64, 53, 92, '#5F5680'); line(a, 53, 64, 32, 92, '#5F5680'); return a.outline(INK)


def aerial():
    a = Art(40, 92); a.rect(18, 4, 3, 87, STEEL[0]); a.rect(18, 4, 1, 87, STEEL[2]); a.rect(20, 4, 1, 87, STEEL[1])
    for y, n in ((8, 9), (14, 12), (20, 15), (26, 18)): a.rect(19 - n, y, 2 * n + 1, 2, STEEL[0]); a.rect(19 - n, y, 2 * n + 1, 1, STEEL[2])
    oval(a, 25, 48, 8, 9, STEEL[2]); oval(a, 27, 48, 7, 8, STEEL[0]); line(a, 24, 48, 34, 44, STEEL[3]); a.rect(33, 42, 3, 4, CORAL); a.rect(12, 88, 15, 3, STEEL[3]); return a.outline(INK)


def fan():
    a = Art(23, 23)
    for k in range(4):
        an = math.pi / 2 * k + .4
        for q in range(2, 10):
            for d in (-.18, 0, .18): a.px(11 + round(q * math.cos(an + d)), 11 + round(q * math.sin(an + d)), STEEL[2] if d < 0 else STEEL[0])
    disc(a, 11, 11, 2, CREAM); return a


def cooler():
    """Somebody is hot downstairs."""
    a = Art(48, 36); a.rect(1, 2, 46, 30, STEEL[2]); a.rect(1, 2, 46, 2, '#E3EDF4'); a.rect(1, 28, 46, 4, STEEL[0]); a.rect(38, 4, 9, 28, STEEL[0]); disc(a, 19, 17, 12, INK); disc(a, 19, 17, 11, STEEL[3]); a.blit(fan(), 8, 6)
    for y in range(8, 26, 4): a.rect(40, y, 5, 1, STEEL[3])
    for x in (4, 38): a.rect(x, 32, 6, 4, STEEL[3])
    return a.outline(INK)


def chimney():
    a = Art(36, 58); m = masonry(26, 44, ['#B5654F', '#9A5144', '#CC8066', '#5E302F'], 6, 6, (8, 13), False); a.blit(m, 5, 13); a.rect(24, 13, 7, 44, '#8E4A40')
    for y in range(18, 57, 6): a.rect(24, y, 7, 1, '#5E302F')
    a.rect(2, 9, 32, 5, STONE[0]); a.rect(2, 9, 32, 1, STONE[2]); a.rect(2, 13, 32, 1, STONE[3])
    for x in (8, 21): a.rect(x, 2, 7, 8, TILE[0]); a.rect(x, 2, 2, 8, TILE[2]); a.rect(x - 1, 1, 9, 2, TILE[1])
    return a.outline(INK)


def pot(a, x, y, w, c=TILE): a.rect(x, y, w, 4, c[0]); a.rect(x, y, w, 1, c[2]); poly(a, [(x + 1, y + 4), (x + w - 1, y + 4), (x + w - 3, y + 12), (x + 3, y + 12)], c[0]); a.rect(x + w - 4, y + 4, 2, 7, c[1]); a.rect(x + 1, y + 4, w - 2, 1, c[3])


def cactus():
    a = Art(26, 34); pot(a, 5, 21, 15); a.rect(9, 3, 7, 18, PLANT[1]); a.rect(10, 2, 5, 1, PLANT[1]); a.rect(9, 3, 2, 18, PLANT[2]); a.rect(3, 9, 4, 7, PLANT[1]); a.rect(3, 9, 1, 7, PLANT[2]); a.rect(6, 14, 4, 3, PLANT[1]); a.rect(18, 6, 4, 7, PLANT[1]); a.rect(15, 11, 5, 3, PLANT[1])
    for x, y in ((12, 6), (12, 11), (14, 15), (11, 17)): a.px(x, y, CREAM)
    a.rect(10, 0, 4, 2, '#FF6FA8'); a.px(11, 0, YL); return inked(a)


def geranium():
    a = Art(28, 34); pot(a, 6, 21, 16, ['#3D6FB5', '#2C5490', '#6B9BE0', '#22406F']); r = random.Random(2)
    for i in range(34): x, y = 4 + r.randrange(20), 9 + r.randrange(13); a.rect(x, y, 3, 2, r.choice(PLANT[:3]))
    for x, y in ((7, 8), (14, 4), (21, 9), (11, 13), (18, 14)): a.rect(x - 1, y - 1, 5, 4, CORAL); a.rect(x, y - 1, 2, 2, '#FFB48E'); a.px(x + 3, y + 2, CORALD)
    return inked(a)


def jungle():
    """The pots of somebody with a very green thumb."""
    a = Art(70, 48); c = grow(cactus()); a.blit(c, 40, 48 - c.h + 1); g = grow(geranium()); a.blit(g, 20, 48 - g.h + 1); pot(a, 2, 34, 18); r = random.Random(8)
    for k in range(9):
        an = -math.pi * (.12 + .095 * k); n = r.randrange(16, 27)
        for q in range(n): a.rect(11 + q * math.cos(an) * .75, 34 + q * math.sin(an) + (q / n) ** 2 * 7, 2 if q < n * .7 else 1, 2, PLANT[1 + (k % 2)] if q % 5 else PLANT[0])
    return inked(a)


def clothes(f):
    """What the wind does with the washing: three steps."""
    a = Art(80, 40); r = random.Random(3); sway = (0, 1, 2)[f]
    def hung(x, w, h, paint, k=1):
        one = Art(w, h); paint(one)
        for y in range(h):
            d = round(sway * k * (y / h) ** 1.3 * 2 + (1 if f == 2 else 0) * math.sin(y * .5) * (y / h)); row = one.a[y:y + 1]; m = row[0, :, 3] > 0
            for q in range(w):
                if m[q] and 0 <= x + q + d < a.w: a.a[2 + y, x + q + d] = row[0, q]
        for q in (x + 2, x + w - 4): a.rect(q, 0, 2, 5, '#E3AE72')
    def shirt(o): c = (CORAL, CORALD, '#FF9A6B'); o.rect(5, 0, 14, 24, c[0]); poly(o, [(0, 4), (6, 0), (8, 7), (3, 11)], c[0]); poly(o, [(24, 4), (18, 0), (16, 7), (21, 11)], c[1]); o.rect(9, 0, 6, 2, INK); o.rect(5, 0, 2, 24, c[2]); o.rect(5, 22, 14, 2, c[1]); poly(o, [(10, 9), (10, 16), (15, 12.5)], CREAM)
    def towel(o):
        for y in range(30): o.rect(0, y, 18, 1, TEAL if (y // 4) % 2 else CREAM)
        o.rect(15, 0, 3, 30, '#1F746F'); [o.px(x, 29, CREAM) for x in range(0, 18, 2)]
    def sock(c, d):
        def go(o): o.rect(0, 0, 6, 12, c); o.rect(0, 9, 10, 5, c); o.rect(0, 0, 6, 2, CREAM); o.rect(7, 9, 3, 5, d); o.rect(0, 5, 6, 1, CREAM)
        return go
    hung(2, 24, 25, shirt); hung(30, 18, 30, towel); hung(52, 10, 14, sock(Y, YD), 1.4); hung(65, 10, 14, sock(Y, YD), 1.4); return grown(a)


def grown(a): o = Art(a.w + 2, a.h + 2); o.blit(a, 1, 1); return o.outline(INK)


def pole():
    a = Art(18, 64); a.rect(6, 4, 4, 58, STEEL[0]); a.rect(6, 4, 1, 58, STEEL[2]); a.rect(9, 4, 1, 58, STEEL[1]); a.rect(1, 4, 14, 3, STEEL[0]); a.rect(1, 4, 14, 1, STEEL[2]); a.rect(2, 60, 12, 3, STEEL[3]); return a.outline(INK)


def pallets(w):
    """Two pallets make the best television stand."""
    a = Art(w, 18); c = ['#C98F5C', '#A8713F', '#E3B27C', '#6E4630', '#F6CF9C']; a.blit(wood(w, 5, c, 4), 0, 0); a.rect(0, 0, w, 1, c[4]); a.rect(0, 5, w, 7, '#3A2430')
    for x in (0, w // 2 - 11, w - 22): a.rect(x, 5, 22, 7, INK); a.rect(x + 1, 5, 20, 7, c[1]); a.rect(x + 1, 5, 20, 1, c[3]); a.rect(x + 5, 8, 6, 1, c[3])
    a.blit(wood(w, 5, c, 9), 0, 12); a.rect(0, 12, w, 1, c[2])
    for x in range(0, w, 34): a.rect(x, 0, 1, 5, c[3]); a.rect(x + 3, 2, 1, 1, INK); a.rect(x + 15, 12, 1, 5, c[3])
    a.rect(0, 0, 1, 18, INK); a.rect(w - 1, 0, 1, 18, INK); a.rect(0, 17, w, 1, INK); return a


CAT = {'O': INK, 'G': '#4A4260', 'g': '#352E4A', 'L': '#6B6288', 'Y': YL, 'P': '#F2A08A', 'W': CREAM}


def cat(f):
    """Sitting on the wall, with its tail in three places."""
    a = Art(30, 24); c, d, l = CAT['G'], CAT['g'], CAT['L']
    oval(a, 15, 17, 6, 6, c); a.rect(10, 12, 9, 6, c); oval(a, 11, 8, 6, 5, c); poly(a, [(5, 7), (6, 0), (11, 4)], c); poly(a, [(17, 7), (16, 0), (11, 4)], c); a.px(7, 3, CAT['P']); a.px(15, 3, CAT['P']); a.rect(8, 8, 2, 2, YL); a.rect(13, 8, 2, 2, YL); a.px(9, 8, INK); a.px(14, 8, INK); a.px(11, 10, CAT['P'])
    a.rect(9, 20, 3, 3, l); a.rect(13, 20, 3, 3, l); a.rect(11, 14, 3, 5, l); points = (((20, 21), (25, 21), (27, 18)), ((20, 21), (25, 19), (25, 14)), ((20, 21), (26, 20), (28, 14)))[f]
    for (x0, y0), (x1, y1) in zip(points, points[1:]): line(a, x0, y0, x1, y1, d, 2)
    return grown(a)


# ---------------------------------------------------------------- the front of the building
def bricks(t):
    c = BRICK[t]; r = random.Random(13); a = Tile(TILE_W, 256, c[0])
    for k, y in enumerate(range(0, 256, 8)):
        a.rect(0, y + 7, TILE_W, 1, c[1])
        for i in range(TILE_W // 16):
            x = i * 16 + (k % 2) * 8; q = r.random(); a.rect(x + 15, y, 1, 7, c[1])
            if q < .1: a.rect(x, y, 15, 7, c[2])
            elif q < .2: a.rect(x, y, 15, 7, c[1])
            if .3 < q < .36: a.rect(x + 3, y + 2, 5, 1, c[3])
    # ivy that comes from nobody knows where
    for x0, y0, n in ((22, 0, 110), (190, 120, 90)):
        x = x0
        for q in range(n): x += r.choice([-1, 0, 0, 1]); a.px(x, y0 + q, mix(PLANT[0], c[0], .4)); [a.rect(x + r.randrange(-4, 4), y0 + q, 3, 2, mix(r.choice(PLANT[:2]), c[0], .45)) for _ in range(1 if q % 3 == 0 else 0)]
    return a


def cornice(t):
    """The edge of the roof: stone, and its shade over the bricks."""
    a = Art(TILE_W, 32); a.a[13:] = bricks(t).a[:19]; s = [at_(c, t) for c in STONE]
    a.rect(0, 4, TILE_W, 9, INK); a.rect(0, 5, TILE_W, 4, s[0]); a.rect(0, 5, TILE_W, 1, s[2]); a.rect(0, 9, TILE_W, 1, s[3]); a.rect(0, 10, TILE_W, 3, s[1])
    for x in range(0, TILE_W, 16): a.rect(x + 3, 13, 10, 6, INK); a.rect(x + 4, 13, 8, 5, s[1]); a.rect(x + 4, 13, 2, 5, s[0])
    dark = BRICK[t][3]
    for y in range(13, 22):
        for x in range(TILE_W):
            if tuple(a.a[y, x, :3]) == hx(INK) and y < 19: continue
            if 13 <= y < 18 and 4 <= x % 16 < 12: continue
            if (22 - y) / 11 > BAYER[y % 4, x % 4]: a.px(x, y, dark)
    return a


def at_(c, t): one = Art(1, 1, c); return '#%02x%02x%02x' % tuple(int(v) for v in at(one, t).a[0, 0, :3])


def sill(night=False):
    a = ledge(STONE + ['#FFFFFF']); a.rect(0, 5, TILE_W, 1, STONE[1])
    for x in range(0, TILE_W, 64): a.rect(x, 1, 1, 7, STONE[3]); a.rect(x + 1, 1, 1, 6, STONE[2])
    return at(a, 'noche') if night else a


def pane(k):
    """The neighbours."""
    a = Art(58, 66); a.rect(4, 0, 50, 58, INK); a.rect(5, 1, 48, 56, STONE[0]); a.rect(5, 1, 48, 1, STONE[2]); a.rect(51, 2, 2, 55, STONE[1]); a.rect(9, 5, 40, 48, INK)
    for y in range(6, 52):
        for x in range(10, 48): d = math.hypot(x - 29, y - 22) / 34 + BAYER[y % 4, x % 4] * .2; a.px(x, y, GLASS[0] if d < .45 else GLASS[1] if d < .85 else GLASS[2])
    dark, mid = '#8A4A3A', '#C97F42'
    if k == 0:  # a cat and a plant
        a.rect(10, 44, 38, 8, mid); b = Art(30, 24); oval(b, 15, 17, 6, 6, dark); b.rect(10, 12, 9, 6, dark); oval(b, 11, 8, 6, 5, dark); poly(b, [(5, 7), (6, 0), (11, 4)], dark); poly(b, [(17, 7), (16, 0), (11, 4)], dark); line(b, 20, 21, 26, 16, dark, 2); a.blit(b, 10, 22); a.rect(38, 38, 7, 7, dark)
        for d in (-4, -2, 0, 2, 4): line(a, 41, 38, 41 + d, 27 + abs(d), PLANT[0], 2)
    if k == 1:  # somebody plays until late
        a.rect(10, 46, 38, 6, mid); a.rect(33, 30, 14, 12, INK); a.rect(34, 31, 12, 9, '#7CE0F4'); a.rect(34, 31, 12, 3, '#C8FFF8'); a.rect(38, 42, 4, 4, INK); oval(a, 20, 27, 7, 7, dark); a.rect(13, 34, 15, 13, dark); a.rect(26, 38, 6, 3, dark); a.rect(13, 24, 2, 7, '#3D6FB5'); a.rect(14, 19, 12, 2, '#3D6FB5'); a.rect(26, 42, 5, 2, INK)
    if k == 2:  # curtains and a lamp
        for x in range(10, 48):
            n = 14 - abs(x - 29) * .9 if False else 0; e = min(x - 10, 47 - x)
            if e < 12: a.rect(x, 6, 1, 46, '#D9566B' if (x // 3) % 2 else '#B93F5C')
        a.rect(10, 6, 38, 4, '#B93F5C'); a.rect(28, 10, 1, 10, INK); poly(a, [(29, 18), (22, 26), (36, 26)], CORAL); a.rect(26, 26, 6, 2, '#FFFFFF')
    if k == 3:  # books, and one hour more
        for y in (18, 34, 50):
            a.rect(10, y, 38, 2, dark); x = 11; r = random.Random(y)
            while x < 44: w, h = r.randrange(2, 5), r.randrange(8, 13); a.rect(x, y - h, w, h, r.choice([CORAL, TEAL, '#3D6FB5', YD, '#8E5BA6'])); a.rect(x, y - h, 1, h, CREAM); x += w + r.choice([0, 0, 1, 5])
    a.rect(28, 5, 2, 48, INK); a.rect(9, 27, 40, 2, INK) if k in (0, 2) else None
    if k in (0, 2):  # flowers outside
        a.rect(2, 52, 54, 9, INK); a.rect(3, 53, 52, 7, TILE[0]); a.rect(3, 53, 52, 1, TILE[2]); a.rect(3, 58, 52, 2, TILE[1]); r = random.Random(k)
        for x in range(3, 54, 3): a.rect(x, 48 + r.randrange(4), 3, 5, r.choice(PLANT[:3])); a.rect(x, 47 + r.randrange(5), 2, 2, r.choice([CORAL, '#FF6FA8', Y])) if r.random() < .7 else None
    else: a.rect(1, 57, 56, 6, INK); a.rect(2, 58, 54, 4, STONE[0]); a.rect(2, 58, 54, 1, STONE[2]); a.rect(2, 61, 54, 1, STONE[1])
    return a


# ---------------------------------------------------------------- little things
def pigeon():
    a = Art(26, 22); oval(a, 13, 13, 8, 5, STEEL[0]); poly(a, [(18, 10), (26, 15), (18, 17)], STEEL[1]); oval(a, 6, 6, 3, 3, '#5E8F8A'); a.rect(4, 8, 6, 5, '#7A6BA6'); a.rect(1, 6, 3, 2, Y); a.rect(5, 5, 2, 2, CORAL); a.px(5, 5, INK); line(a, 11, 12, 19, 14, STEEL[1], 2); a.rect(10, 18, 1, 3, CORAL); a.rect(14, 18, 1, 3, CORAL); a.rect(8, 21, 3, 1, CORAL); a.rect(12, 21, 3, 1, CORAL); return inked(a)


def can():
    a = Art(34, 26); a.rect(9, 9, 15, 14, TEAL); a.rect(9, 9, 3, 14, '#54BDB0'); a.rect(20, 9, 4, 14, '#1F746F'); line(a, 9, 19, 2, 8, TEAL, 3); a.rect(0, 5, 6, 3, '#54BDB0')
    for q in range(20): an = -math.pi * .55 + q * .13; a.rect(23 + 6 * math.cos(an), 14 + 7 * math.sin(an), 2, 2, '#1F746F')
    for q in range(16): a.rect(9 + q, 8 - int(5 * math.sin(math.pi * q / 15)), 1, 2, '#1F746F')
    return inked(a)


def birdhouse():
    a = Art(28, 34); a.rect(6, 12, 16, 16, '#5CBFBE'); a.rect(6, 12, 2, 16, '#A9E3DC'); a.rect(19, 12, 3, 16, '#3E9FA0'); poly(a, [(14, 1), (1, 13), (27, 13)], CORAL); line(a, 14, 1, 1, 13, '#FF9A6B'); disc(a, 14, 18, 3, INK); a.rect(13, 23, 2, 4, YD); a.rect(4, 28, 20, 3, TILE[1]); return inked(a)


def skateboard():
    a = Art(42, 16); a.rect(5, 4, 30, 4, TEAL); a.rect(5, 4, 30, 1, '#54BDB0'); line(a, 1, 1, 5, 5, TEAL, 3); line(a, 38, 1, 34, 5, TEAL, 3)
    for x in (9, 28): a.rect(x + 1, 8, 3, 2, STEEL[1]); disc(a, x, 11, 2, CREAM); disc(a, x + 5, 11, 2, CREAM); a.px(x, 11, INK); a.px(x + 5, 11, INK)
    for x in (13, 21): a.rect(x, 5, 4, 2, Y)
    return inked(a)


def cone():
    a = Art(24, 26); poly(a, [(10, 1), (13, 1), (19, 21), (4, 21)], CORAL); poly(a, [(12, 1), (13, 1), (19, 21), (15, 21)], CORALD); poly(a, [(8.6, 6), (14.4, 6), (15.8, 11), (7.2, 11)], CREAM); poly(a, [(5.9, 15), (17.1, 15), (18, 18), (5, 18)], CREAM); a.rect(1, 21, 21, 3, CORALD); a.rect(1, 21, 21, 1, CORAL); return inked(a)


def coffee():
    a = Art(18, 26); poly(a, [(2, 6), (15, 6), (13, 24), (4, 24)], CREAM); a.rect(12, 7, 2, 16, '#D8C7A6'); poly(a, [(2.7, 11), (14.4, 11), (13.6, 18), (3.3, 18)], TILE[1]); a.rect(1, 3, 15, 3, '#6B4238'); a.rect(3, 1, 11, 2, '#8A5A48'); a.rect(7, 13, 3, 3, CREAM); return inked(a)


def pizza():
    a = Art(38, 26); poly(a, [(4, 14), (8, 1), (30, 1), (34, 14)], '#E6D2AE'); poly(a, [(7, 13), (10, 3), (28, 3), (31, 13)], '#C9AE84'); a.rect(1, 14, 36, 9, '#E6D2AE'); a.rect(1, 14, 36, 1, CREAM); a.rect(1, 21, 36, 2, '#C9AE84'); oval(a, 19, 13, 12, 3, Y); oval(a, 19, 12, 12, 3, YD); oval(a, 19, 12, 11, 2, YL)
    for x, y in ((13, 11), (19, 13), (25, 11), (18, 10)): a.rect(x, y, 3, 1, CORALD)
    a.rect(14, 17, 10, 3, CORAL); return inked(a)


def taxi():
    a = Art(42, 24); a.rect(2, 9, 37, 9, Y); a.rect(2, 9, 37, 1, YL); a.rect(2, 16, 37, 2, YD); poly(a, [(10, 9), (14, 3), (28, 3), (33, 9)], Y); poly(a, [(12, 9), (15, 5), (20, 5), (20, 9)], '#9FE8F0'); poly(a, [(22, 9), (22, 5), (27, 5), (31, 9)], '#9FE8F0'); a.rect(17, 0, 8, 3, CREAM)
    for x in range(5, 36, 4): a.rect(x, 12, 2, 2, INK)
    for x in (10, 31): disc(a, x, 18, 4, INK); disc(a, x, 18, 2, STEEL[2])
    a.rect(1, 11, 2, 3, CORAL); a.rect(38, 11, 2, 3, '#FFFFFF'); return inked(a)


def headphones():
    a = Art(30, 28)
    for q in range(60): an = math.pi + q * math.pi / 59; a.rect(14 + 11 * math.cos(an), 14 + 12 * math.sin(an), 2, 3, '#4C4466' if q > 20 else '#7A70A0')
    for x in (1, 21): a.rect(x, 13, 7, 12, CORAL); a.rect(x, 13, 7, 2, '#FF9A6B'); a.rect(x + 1, 24, 5, 1, CORALD)
    return inked(a)


def camera():
    a = Art(34, 26); a.rect(1, 5, 31, 18, '#4C4466'); a.rect(1, 5, 31, 5, STEEL[2]); a.rect(1, 21, 31, 2, '#352E4A'); a.rect(11, 1, 11, 5, STEEL[2]); a.rect(14, 2, 5, 3, '#9FE8F0'); disc(a, 16, 14, 7, INK); disc(a, 16, 14, 6, STEEL[1]); disc(a, 16, 14, 4, '#2C5490'); a.rect(13, 11, 3, 2, '#C8FFF8'); a.rect(26, 3, 4, 2, CORAL); a.rect(4, 12, 4, 6, '#5F5680'); return inked(a)


def roller():
    a = Art(28, 28); a.rect(4, 1, 10, 14, '#C9B3FF'); a.rect(4, 11, 20, 8, '#C9B3FF'); a.rect(4, 1, 10, 3, CORAL); a.rect(4, 17, 20, 2, '#9A7FD6'); a.rect(19, 12, 5, 7, '#E9DFFF')
    for y in (6, 9, 12): a.rect(10, y, 5, 1, CREAM)
    a.rect(3, 19, 22, 2, STEEL[1]); [disc(a, x, 23, 3, CORAL) for x in (7, 20)]; [a.px(x, 23, CREAM) for x in (7, 20)]; a.rect(24, 17, 3, 4, CORAL); return inked(a)


def bulb():
    """One of the string of lights, for beside the order button."""
    a = Art(11, 17); a.rect(5, 0, 1, 4, INK); a.rect(3, 4, 5, 3, '#4C4466'); a.rect(3, 4, 5, 1, '#8D86A0'); disc(a, 5, 10, 4, INK); disc(a, 5, 10, 3, Y); a.rect(3, 8, 3, 4, YL); a.rect(4, 9, 2, 2, '#FFFFFF'); return a


def number():
    """The number of the building, in tiles."""
    a = Art(20, 22); a.rect(0, 0, 20, 22, INK); a.rect(1, 1, 18, 20, CREAM); a.rect(2, 2, 16, 18, '#3D6FB5'); a.rect(3, 3, 14, 16, CREAM); poly(a, [(6, 5), (14, 5), (14, 8), (10, 17), (7, 17), (10, 8), (6, 8)], '#2B4C8C'); return a


def basket():
    """Flowers on a hook."""
    a = Art(26, 30); r = random.Random(6); a.rect(12, 0, 2, 3, STEEL[3])
    for q in range(12): a.px(13 - q * .8, 2 + q, STEEL[2]); a.px(13 + q * .8, 2 + q, STEEL[2])
    poly(a, [(3, 15), (23, 15), (18, 25), (8, 25)], TILE[0]); a.rect(3, 15, 20, 2, TILE[2]); poly(a, [(18, 17), (22, 17), (18, 25), (15, 25)], TILE[1])
    for i in range(26): a.rect(2 + r.randrange(20), 10 + r.randrange(8), 3, 2, r.choice(PLANT[:3]))
    for x in (4, 9, 19): a.rect(x, 17, 2, r.randrange(5, 11), PLANT[2])
    for x, y in ((4, 11), (10, 9), (16, 11), (21, 13), (13, 14)): a.rect(x, y, 3, 3, r.choice([CORAL, '#FF6FA8', Y])); a.px(x + 1, y + 1, CREAM)
    return inked(a)


def sconce():
    a = Art(18, 26); a.rect(1, 6, 3, 14, STEEL[3]); a.rect(3, 8, 9, 2, STEEL[3]); a.rect(9, 5, 2, 4, STEEL[3]); poly(a, [(10, 3), (4, 10), (17, 10)], STEEL[3]); a.rect(6, 10, 9, 10, Y); a.rect(7, 11, 7, 8, YL); a.rect(9, 13, 3, 5, '#FFFFFF'); a.rect(6, 20, 9, 2, STEEL[3]); return inked(a)


def vent():
    """A box with vents: where the cartridge of a game stands."""
    a = Art(98, 26); a.rect(0, 0, 98, 26, INK); a.rect(1, 1, 96, 24, STEEL[0]); a.rect(1, 1, 96, 5, STEEL[2]); a.rect(1, 1, 96, 1, '#FFFFFF'); a.rect(1, 6, 96, 1, STEEL[3]); a.rect(1, 22, 96, 3, STEEL[1])
    for x in (8, 38, 68): a.rect(x, 9, 22, 11, STEEL[3]); [a.rect(x + 1, y, 20, 1, STEEL[1]) for y in (10, 13, 16, 19)]
    return a


def shutter():
    """A shop's shutter, for the board beside the library on a Mac."""
    c = ['#3E5166', '#35465A', '#52687E', '#243244']; a = Art(126, 256, c[0])
    for y in range(0, 256, 8): a.rect(0, y, 126, 1, c[2]); a.rect(0, y + 6, 126, 1, c[1]); a.rect(0, y + 7, 126, 1, c[3])
    a.rect(0, 0, 3, 256, c[3]); a.rect(3, 0, 1, 256, c[2]); a.rect(122, 0, 3, 256, c[3]); a.rect(125, 0, 1, 256, INK); return a


def enamel():
    """A street name: white on blue, with its line around."""
    a = Art(TILE_W, 17, '#2B4C8C'); a.rect(0, 0, TILE_W, 1, '#6B9BE0'); a.rect(0, 2, TILE_W, 1, '#DCE8F8'); a.rect(0, 14, TILE_W, 1, '#DCE8F8'); a.rect(0, 15, TILE_W, 2, '#1F3A70'); return a


def drawings():
    for t, n in HOURS.items():
        yield f'RoofFar{n}', skyline(t, 0); yield f'RoofNear{n}', skyline(t, 1); yield f'RoofBricks{n}', bricks(t); yield f'RoofEdge{n}', cornice(t)
        for name, a in (('Tower', tower()), ('Terrace', terrace()), ('Parapet', parapet()), ('Tank', tank()), ('Aerial', aerial()), ('Cooler', cooler()), ('Chimney', chimney()), ('Jungle', jungle()), ('Pole', pole()), *((f'Clothes{f + 1}', clothes(f)) for f in range(3))): yield f'Roof{name}{n}', at(a, t, (GLASS[0], GLASS[1]) if name == 'Tower' and t != 'dia' else ())
    for name, a in (('PalletSmall', pallets(188)), ('PalletMedium', pallets(212)), ('PalletLarge', pallets(252))): yield from nightly('Roof' + name, a)
    yield 'RoofNeonOn', neon(True); yield 'RoofNeonOff', neon(False)
    for f in range(3): yield f'RoofCat{f + 1}', cat(f)
    for k in range(4): yield f'RoofPane{k + 1}', pane(k)
    yield 'RoofShelf', sill(); yield 'RoofShelfNight', sill(True); yield 'RoofShade', veil(8, 9, '#160E22', lambda k: .42 * (1 - k) ** 1.2)
    yield 'RoofBoard', enamel(); yield 'RoofCounter', counter(['#3B4A63', '#334158', '#465877', '#222D40', '#6C7F98'])
    yield 'RoofAwning', canopy((('#2B5FA8', '#5A8FD6', '#1F4680'), (CREAM, '#FFFFFF', '#D8C7A6')), (STEEL[0], STEEL[2])); yield 'RoofVent', vent(); yield 'RoofShutter', shutter(); yield 'RoofBulb', bulb()
    for name, a in (('Number', number()), ('Basket', basket()), ('Sconce', sconce()), ('Cactus', cactus()), ('Geranium', geranium()), ('Pigeon', pigeon()), ('Can', can()), ('Birdhouse', birdhouse()), ('Skateboard', skateboard()), ('Cone', cone()), ('Coffee', coffee()), ('Pizza', pizza()), ('Taxi', taxi()), ('Headphones', headphones()), ('Camera', camera()), ('Skate', roller())): yield 'Roof' + name, a
