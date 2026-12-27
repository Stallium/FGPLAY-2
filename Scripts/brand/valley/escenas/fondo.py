"""The bottom of the sea: a wreck, a whale that passes, weeds that never stop
and, below, the reef and an octopus asleep on its treasure."""
from .comun import *

WATER = {'dia': ['#6FD8D6', '#43B8CB', '#2B92B6', '#20719E', '#1B5C88'], 'tarde': ['#F0A583', '#C27692', '#855A97', '#544A8C', '#3A3C78'], 'noche': ['#244A86', '#1A3872', '#13285C', '#0E1C48', '#0B163A']}
SEA_TINT = {'dia': None, 'tarde': ((.90, .74, .84), (18, 4, 22)), 'noche': ((.44, .54, .76), (4, 10, 32))}
SAND = ['#D3CBA0', '#B6B088', '#EBE5BE', '#8C8C70']
ROCK = ['#4A6E84', '#3A596E', '#648CA0', '#284254', '#86AFBE']
REEF = {'dia': ['#28516A', '#21455B', '#346480', '#173343'], 'tarde': ['#47395F', '#3C3052', '#594974', '#2A213C'], 'noche': ['#1B2F54', '#172849', '#253E6A', '#0F1B36']}
OLD = ['#8A6248', '#6E4C3C', '#A87C58', '#4A3430', '#C29A70']
PINK, PINKD, PINKL = '#FF7F9E', '#D4557E', '#FFB3C4'
LILA, LILAD, LILAL = '#A97BE0', '#7E55B8', '#CDA9F4'
WEED = ['#3F9E5A', '#2B7A4E', '#74C75E', '#1F5B44']
GLOW = '#9FF7E6'
LIGHTS = (GLOW, '#E8FFF8', '#D8FBFF')


# ---------------------------------------------------------------- far away
def ridge(t, near):
    """Rocks and forests of weeds, two shades of the same water."""
    w = WATER[t]; c = mix(w[3], w[4], .5) if near else mix(w[2], w[3], .55); l = mix(c, w[1], .22); a = Tile(TILE_W, 104); r = random.Random(12 if near else 5)
    base = [30 + 10 * math.sin(2 * math.pi * x / TILE_W * (2 if near else 3) + (1 if near else 2.4)) + 5 * math.sin(2 * math.pi * x / TILE_W * 7) for x in range(TILE_W)]
    peaks = [(34, 34, 40), (150, 26, 58), (214, 40, 34)] if near else [(80, 30, 62), (186, 36, 48)]
    for px_, half, tall in peaks:
        for d in range(-half, half + 1):
            k = 1 - abs(d) / half; base[(px_ + d) % TILE_W] = max(base[(px_ + d) % TILE_W], 20 + tall * min(1, k * 1.7) ** .8 + 2.4 * math.sin(d * .21 + px_) + 1.2 * math.sin(d * .57))
    for x in range(TILE_W): n = int(base[x]); a.rect(x, 104 - n, 1, n, c); a.rect(x, 104 - n, 1, 2, l)
    hole = [(150, 14, 34)] if near else [(80, 13, 38)]
    for hx_, rx, ry in hole:
        for y in range(ry + 1):
            for x in range(-rx, rx + 1):
                if (x / rx) ** 2 + (y / ry) ** 2 <= 1: a.a[103 - y, (hx_ + x) % TILE_W] = 0
    for _ in range(20 if near else 14):
        x = r.randrange(TILE_W); n = r.randrange(26, 74 if near else 58)
        for q in range(n): xx = x + 2.4 * math.sin(q * .13 + x); wide = 3 if q < n * .6 else 2 if q < n - 4 else 1; a.rect(xx, 103 - q, wide, 1, c); a.rect(xx + (wide if q % 16 < 8 else -2), 103 - q, 2 if q % 8 in (3, 4) else 0, 1, c)
    return a


def rays(t):
    """Light that comes down from above, repeated sideways."""
    a = Tile(TILE_W, 120); c = {'dia': '#E8FFF8', 'tarde': '#FFE3C0', 'noche': '#9DB8FF'}[t]; o = np.array(hx(c))
    for x0, wide, k in ((20, 14, .22), (44, 6, .16), (104, 20, .2), (134, 7, .15), (196, 16, .22), (222, 5, .16)):
        for y in range(120):
            fade = (1 - y / 120) ** 1.2 * k * (.6 if t == 'noche' else 1)
            for q in range(wide + y // 14):
                x = int(x0 - y * .42 + q) % TILE_W
                if fade > BAYER[y % 4, x % 4] * .06: a.a[y, x] = (*o[:3], int(255 * round(fade * 12) / 12))
    return a


def whale(t):
    """Far enough to be calm about it."""
    w = WATER[t]; a = Art(104, 50); c = mix('#4C6E96', w[2], .34); d = mix(c, w[4], .4); l = mix(c, w[0], .32); b = mix('#D6E6EA', w[1], .35)
    def body(x): u = x / 78; return 15.5 * math.sin(math.pi * min(1, u * .92 + .08)) ** .62 * (1 - .5 * max(0, u - .55) / .45)
    for x in range(80):
        h = body(x); top = 24 - h * .86; bottom = 24 + h * (.95 if x < 50 else .7)
        for y in range(round(top), round(bottom) + 1): a.px(x + 2, y, l if y < top + 2.5 else b if x < 50 and y > 25 + (x - 6) * .06 + 2 else d if y > bottom - 3 else c)
    for q in range(4): line(a, 8 + q * 2, 31 + q * 2, 46 - q * 2, 32 + q * 2, mix(b, d, .5))
    poly(a, [(74, 24), (88, 14), (102, 8), (98, 17), (90, 24), (100, 30), (103, 37), (90, 32), (76, 29)], c); poly(a, [(88, 14), (102, 8), (99, 12), (89, 18)], l)
    poly(a, [(34, 34), (46, 36), (50, 48), (42, 45), (34, 38)], d); poly(a, [(35, 34), (44, 36), (47, 43), (40, 41)], c)
    line(a, 4, 27, 20, 28, d); a.rect(20, 23, 3, 3, INK); a.px(20, 23, '#FFFFFF'); a.rect(19, 21, 5, 1, d)
    for x, y in ((40, 14), (47, 16), (44, 19), (56, 17), (30, 15)): a.rect(x, y, 2, 1, l)
    return cropped(a)


def wreck(k=0):
    """A ship that arrived where it did not mean to. It leans to the left."""
    a = Art(176, 132); c = OLD
    def plank(x, y): v = int(y - x * .1) % 9; n = int(x * .13 + (y - x * .1) // 9 * 3) % 5; return c[3] if v == 0 else c[2] if v == 1 else c[1] if n == 0 or v == 8 else c[0]
    line(a, 96, 92, 84, 4, c[1], 5); line(a, 95, 92, 83, 4, c[2], 2); line(a, 58, 30, 112, 22, c[1], 3); line(a, 58, 30, 112, 22, c[2])  # mast and yard
    cloth = ['#E3DCC0', '#C2B99C', '#F6F1DA']; poly(a, [(60, 32), (110, 25), (112, 44), (104, 40), (100, 58), (92, 48), (86, 66), (76, 52), (70, 60), (62, 48)], lambda x, y: cloth[1] if (x + y // 3) % 13 < 2 else cloth[2] if y < 36 else cloth[0])
    a.rect(76, 40, 9, 7, c[3]); a.rect(93, 34, 5, 5, c[3])
    line(a, 84, 5, 130, 82, c[3]); line(a, 84, 5, 40, 80, c[3]); poly(a, [(83, 3), (62, 8), (72, 12), (62, 17), (84, 15)], CORAL)
    line(a, 146, 88, 150, 54, c[1], 4); line(a, 145, 88, 149, 54, c[2]); a.rect(147, 50, 2, 4, c[1]); a.rect(151, 52, 1, 3, c[2])
    hull = [(6, 74), (16, 72), (24, 80), (120, 92), (132, 90), (134, 76), (170, 80), (168, 100), (160, 120), (150, 132), (34, 132), (20, 112), (10, 92)]
    poly(a, hull, plank); line(a, 24, 80, 120, 92, c[4], 2); line(a, 134, 76, 170, 80, c[4], 2); line(a, 6, 74, 16, 72, c[4], 2); line(a, 12, 95, 164, 110, c[3], 2); line(a, 12, 94, 164, 109, c[2])
    poly(a, [(44, 104), (54, 98), (66, 101), (74, 108), (71, 119), (60, 125), (48, 121), (41, 112)], INK); poly(a, [(47, 106), (55, 101), (65, 104), (71, 109), (68, 117), (59, 122), (50, 118), (44, 112)], '#1C2A44')
    for x in (52, 61): line(a, x, 101, x + 1, 122, c[3], 2)
    for x, y in ((140, 88), (152, 89)): a.rect(x, y, 9, 9, INK); a.rect(x + 1, y + 1, 7, 7, '#F7C95C'); a.rect(x + 4, y + 1, 1, 7, INK); a.rect(x + 1, y + 4, 7, 1, INK); a.px(x + 2, y + 2, '#FFF6DF')
    for x, y in ((90, 104), (106, 106), (122, 107)): a.rect(x, y, 8, 7, INK); a.rect(x + 1, y + 1, 6, 5, '#1C2A44'); a.rect(x, y - 1, 8, 1, c[2])
    for q in range(24, 118, 11): yy = 80 + (q - 24) * .125; a.rect(q, yy - 8, 2, 8, c[1]) if q not in (57, 68, 101) else None
    line(a, 26, 72, 52, 75, c[2], 2); line(a, 79, 78, 100, 81, c[2], 2)
    r = random.Random(4)
    for x in (18, 30, 80, 112, 130, 158):
        n = r.randrange(10, 24)
        for q in range(n): a.rect(x + 1.6 * math.sin(q * .4 + x), 131 - q, 2, 1, WEED[(q // 3) % 2])
    for x, y in ((36, 116), (82, 122), (100, 121), (146, 120), (24, 104)): a.rect(x, y, 3, 2, c[4]); a.px(x + 1, y, CREAM)
    return grow(a).outline(INK)


# ---------------------------------------------------------------- the bottom
def seabed():
    a = Tile(TILE_W, 64, SAND[0]); c = SAND; y = 2; r = random.Random(6)
    for k in range(9):
        for x in range(TILE_W):
            v = y + 1.8 * math.sin(2 * math.pi * (3 + k % 3) * x / TILE_W + k * 1.9) + .8 * math.sin(2 * math.pi * 11 * x / TILE_W + k)
            if (x + k * 37) % 128 < 92: a.px(x, v, c[1]); a.px(x, v + 1, c[2])
        y += 4 + k
    grains(a, (c[1], c[2], c[3]), 90, 3, (1, 2))
    for x, y in ((40, 22), (170, 40), (228, 12)): a.rect(x, y, 4, 2, ROCK[2]); a.rect(x, y + 2, 4, 1, c[1])
    return a


def rise(t):
    """Where the sand meets the water behind, with stones and tufts."""
    a = Tile(TILE_W, 22); c = SAND; r = random.Random(9)
    for x in range(TILE_W): top = 9 + 3 * math.sin(2 * math.pi * 2 * x / TILE_W + 1) + 1.4 * math.sin(2 * math.pi * 7 * x / TILE_W); a.rect(x, top, 1, 22 - int(top), c[0]); a.rect(x, top, 1, 1, c[2])
    for x, n in ((22, 9), (118, 12), (206, 8)):
        oval(a, x, 15, n, 6, ROCK[1]); oval(a, x - 1, 14, n - 2, 5, ROCK[0]); oval(a, x - 3, 12, n // 2, 2, ROCK[2])
    for x in (44, 80, 150, 176, 240):
        for b in range(4):
            for q in range(r.randrange(5, 12)): a.px(x + b * 2 + (q * (b - 1.5)) * .12, 16 - q, WEED[b % 3])
    return at(a, t, tints=SEA_TINT)


def weeds(f, k=0):
    """Three blades and the current."""
    a = Art(44, 96); r = random.Random(3 + k)
    for i, (x, n, c) in enumerate(((10, 70, 1), (31, 80, 1), (20, 92, 0), (26, 50, 0))):
        for q in range(n):
            u = q / n; sway = u * u * (5 * math.sin(f * math.pi / 2 + i * .7) + 2) + 2.2 * math.sin(q * .14 + i * 2); xx = x + sway; wide = 3 if u < .75 else 2
            a.rect(xx, 95 - q, wide, 1, WEED[c]); a.px(xx, 95 - q, WEED[c + 1 if c else 2] if c == 0 else WEED[0])
            if q % 9 == 4 and u < .92:
                side = 1 if (q // 9 + i) % 2 else -1
                for p in range(6): a.rect(xx + (wide if side > 0 else -1) + side * p, 95 - q - p // 2 + (1 if f % 2 and p > 3 else 0), 1, 3 if 1 < p < 5 else 2, WEED[c] if p < 4 else WEED[2])
    return a.outline(WEED[3])


def fan(c, d, l, seed=2, w=40, h=44):
    """A coral that opens like a tree."""
    a = Art(w, h)
    def grow_(x, y, an, n, wide):
        x1, y1 = x + n * math.cos(an), y - n * math.sin(an); line(a, x, y, x1, y1, d, wide); line(a, x, y, x1, y1, c, max(1, wide - 1))
        if n < 5: disc(a, x1, y1, 1, l); return
        for s in (-1, 1): grow_(x1, y1, an + s * r.uniform(.3, .62), n * r.uniform(.66, .8), max(1, wide - 1))
    r = random.Random(seed); grow_(w / 2, h - 2, math.pi / 2, h * .27, 4); a.rect(w // 2 - 6, h - 3, 13, 3, d); return inked(a)


def pipes(c, d, l):
    """Coral like chimneys."""
    a = Art(34, 38)
    for x, w, n in ((22, 8, 20), (2, 8, 24), (11, 10, 34)):
        a.rect(x, 38 - n, w, n, c); a.rect(x, 38 - n, 2, n, l); a.rect(x + w - 2, 38 - n, 2, n, d); oval(a, x + w / 2 - .5, 38 - n, w / 2, 2, d); oval(a, x + w / 2 - .5, 38 - n, w / 2 - 1.5, 1, INK)
        for y in range(38 - n + 6, 36, 6): a.rect(x + 2, y, w - 5, 1, d)
    return inked(a)


def brain(c, d, l):
    a = Art(36, 26); oval(a, 17, 22, 17, 20, lambda x, y: None or (d if (int(3 * math.sin(x * .55) + y) % 5 == 0) else l if (x - 11) ** 2 / 60 + (y - 9) ** 2 / 26 < 1 else c)); a.a[24:] = 0; return inked(a)


def rocks():
    a = Art(56, 44); c = ROCK
    for cx, cy, rx, ry in ((18, 32, 18, 24), (40, 36, 15, 14)): oval(a, cx, cy, rx, ry, c[1], .06); oval(a, cx - 2, cy - 2, rx - 3, ry - 3, c[0], .06); oval(a, cx - 6, cy - ry * .5, rx * .4, ry * .26, c[2], .06)
    a.a[43:] = 0; line(a, 22, 20, 26, 34, c[3]); line(a, 26, 34, 22, 42, c[3])
    for x, y in ((8, 26), (12, 30), (44, 30), (30, 38)): a.rect(x, y, 3, 2, c[4]); a.px(x + 1, y, CREAM)
    for x in (3, 34, 50):
        for q in range(10): a.rect(x + math.sin(q * .6), 43 - q, 2, 1, WEED[q % 2])
    return inked(a)


def podium(w):
    """A flat rock, with a border of coral and barnacles."""
    a = Art(w, 18); c = ROCK; r = random.Random(w)
    for x in range(w):
        cut = max(0, 3 - x) if x < w / 2 else max(0, x - w + 4); top = cut // 2; a.rect(x, top, 1, 18 - top - cut, c[0]); a.rect(x, top, 1, 1, c[4]); a.rect(x, top + 1, 1, 1, c[2]); a.rect(x, 7 + int(1.4 * math.sin(x * .21)), 1, 11 - cut - int(1.4 * math.sin(x * .21)), c[1]); a.rect(x, 6 + int(1.4 * math.sin(x * .21)), 1, 1, c[3])
    for x in range(16, w - 10, 23): line(a, x + r.randrange(6), 8, x + r.randrange(10), 16, c[3])
    for x, col in ((12, PINK), (20, PINKD), (w - 22, LILA), (w - 14, LILAL), (w // 2 - 30, PINK), (w // 2 + 36, Y)): disc(a, x, 12, 3, INK); disc(a, x, 12, 2, col); a.px(x - 1, 11, CREAM)
    for x in range(30, w - 24, 31): a.rect(x, 13, 3, 2, c[4]); a.px(x + 1, 13, CREAM)
    return a.outline(INK)


def coffer():
    a = Art(58, 46); c = OLD; poly(a, [(4, 20), (8, 5), (50, 3), (54, 19)], c[1]); poly(a, [(8, 18), (11, 7), (47, 5), (50, 17)], INK); a.rect(3, 22, 52, 22, c[0]); a.rect(3, 22, 52, 2, c[4]); a.rect(3, 33, 52, 1, c[3]); a.rect(3, 41, 52, 3, c[1])
    for x in (8, 45): a.rect(x, 22, 5, 22, YD); a.rect(x, 22, 1, 22, YL)
    r = random.Random(5)
    for _ in range(34): x = r.randrange(8, 48); y = 22 - r.randrange(3 + int(7 * math.sin((x - 6) / 44 * math.pi))); a.rect(x, y, 3, 2, Y); a.px(x, y, '#FFF6DF')
    for x, y, col in ((18, 15, CORAL), (34, 13, GLOW), (27, 17, PINK)): a.rect(x, y, 3, 3, col); a.px(x, y, '#FFFFFF')
    a.rect(25, 26, 9, 9, YD); a.rect(25, 26, 9, 1, YL); a.rect(28, 29, 3, 4, INK); return inked(a)


def amphora():
    a = Art(28, 42); c = ['#C9764E', '#A2573F', '#E39A6C']; oval(a, 13, 24, 11, 14, c[1]); oval(a, 12, 23, 9, 13, c[0]); oval(a, 9, 18, 3, 6, c[2]); a.rect(9, 3, 9, 10, c[0]); a.rect(9, 3, 2, 10, c[2]); a.rect(7, 1, 13, 3, c[0]); a.rect(7, 1, 13, 1, c[2]); a.rect(9, 37, 9, 4, c[1])
    for s in (-1, 1): line(a, 13 + s * 5, 5, 13 + s * 9, 8, c[1], 2); line(a, 13 + s * 9, 8, 13 + s * 9, 14, c[1], 2)
    for x in range(4, 23): a.px(x, 22 + (x % 4 < 2), INK); a.px(x, 26, INK)
    return inked(a)


# ---------------------------------------------------------------- what moves
def jelly(f):
    a = Art(30, 44); c, d, l = LILA, LILAD, LILAL; wide = (12, 13, 11)[f]; tall = (12, 10, 13)[f]
    for x, n in ((7, 18), (11, 24), (15, 22), (19, 25), (22, 17)):
        for q in range(n): a.rect(x + 1.8 * math.sin(q * .45 + f * 1.6 + x), 15 + q, 2 if q < n * .5 else 1, 1, l if q % 4 < 2 else c)
    oval(a, 14, 14, wide, tall, c); oval(a, 14, 13, wide - 2, tall - 2, c); oval(a, 10, 9, 4, 3, GLOW)
    for x in range(14 - wide, 15 + wide): a.px(x, 16, d); a.px(x, 17, c if x % 4 < 2 else d)
    for y in range(18, 28):  # the bell ends here
        for x in range(30):
            if tuple(a.a[y, x, :3]) == tuple(hx(c)) and abs(x - 14) > 9: a.a[y, x] = 0
    a.rect(10, 12, 2, 2, INK); a.rect(17, 12, 2, 2, INK); a.rect(13, 14, 3, 1, INK); a.rect(8, 14, 2, 1, PINK); a.rect(20, 14, 2, 1, PINK); return a


def shoal(f):
    """Five friends going somewhere."""
    a = Art(56, 34)
    for i, (x, y) in enumerate(((36, 4), (22, 12), (42, 17), (8, 5), (26, 25))):
        y += (f + i) % 2; c, d = ((Y, CORAL), (CORAL, CREAM), (Y, CORAL), (CORAL, CREAM), (Y, CORAL))[i]; oval(a, x + 5, y + 3, 5, 3, c); a.rect(x + 4, y, 2, 7, d); t = (f + i) % 2; a.rect(x - 3, y + 1 + t, 3, 5 - 2 * t, c); a.px(x - 1, y + 3, c); a.rect(x + 8, y + 2, 1, 1, INK); a.rect(x + 2, y + 1, 5, 1, '#FFF6DF' if c == Y else '#FFB48E')
    return a


def air(f):
    a = Art(20, 78); r = random.Random(11)
    for i in range(7):
        x = 4 + (i * 5) % 11 + math.sin(i + f); y = (i * 11 + 70 - f * 26) % 78; q = 1 + (i % 3)
        if y > 72: continue
        if q == 1: a.rect(x, y, 2, 2, '#D8FBFF')
        else: n = q + 2; a.rect(x + 1, y, n - 2, 1, '#D8FBFF'); a.rect(x + 1, y + n - 1, n - 2, 1, '#8FDDE8'); a.rect(x, y + 1, 1, n - 2, '#D8FBFF'); a.rect(x + n - 1, y + 1, 1, n - 2, '#8FDDE8'); a.px(x + 1, y + 1, '#FFFFFF')
    return a


def clam(f):
    """It opens when it thinks that nobody is looking."""
    a = Art(48, 40); c, d, l = '#F2B8C6', '#C9829E', '#FFE3EA'; lift = (0, 6, 11)[f]
    def shell(cy, up):
        for x in range(-20, 21):
            h = 13 * math.sqrt(max(0, 1 - (x / 21) ** 2)); rib = (x + 21) % 7
            for q in range(int(h)): a.px(23 + x, cy - q if up else cy + q, d if rib == 0 else l if rib == 2 else c)
    if f: a.rect(5, 24 - lift, 37, lift + 3, INK); a.rect(8, 23, 31, 3, PINKD); oval(a, 23, 22, 5, 5, '#E8EEF6'); oval(a, 22, 21, 3, 3, '#FFFFFF'); a.px(26, 24, '#B9C6DA')
    shell(23 - lift, True); shell(25, False); a.rect(4, 24 - lift, 39, 1, d); a.rect(4, 25, 39, 1, l)
    if f == 0: a.rect(4, 24, 39, 1, INK)
    return a.outline(INK)


# ---------------------------------------------------------------- the reef below
def reef(t):
    c = REEF[t]; a = Tile(TILE_W, 256, c[0]); r = random.Random(21)
    for _ in range(34):
        x, y, rx, ry = r.randrange(TILE_W), r.randrange(256), r.randrange(12, 30), r.randrange(8, 18)
        for yy in range(-ry, ry + 1):
            for xx in range(-rx, rx + 1):
                k = (xx / rx) ** 2 + (yy / ry) ** 2 + .1 * math.sin(xx * .7 + yy)
                if k <= 1: a.a[(y + yy) % 256, (x + xx) % TILE_W, :3] = hx(c[3] if k > .86 and yy > 0 else c[2] if k > .82 else c[1] if yy > ry * .3 else c[0])
    tones = [mix(PINK, c[0], .52), mix(LILA, c[0], .5), mix(GLOW, c[0], .62), mix(Y, c[0], .6)]
    for i in range(16):
        x, y, col = r.randrange(TILE_W), r.randrange(256), tones[i % 4]
        for q in range(5): an = q * math.pi / 5 + math.pi; [a.rect(x + p * math.cos(an), y + p * math.sin(an), 1, 1, col) for p in range(2, 6)]
        a.rect(x - 1, y, 3, 1, mix(col, c[3], .4))
    return a


def bank(t):
    """The sand ends in a garden of anemones."""
    c = ['#%02x%02x%02x' % tuple(int(v) for v in at(Art(1, 1, q), t, tints=SEA_TINT).a[0, 0, :3]) for q in SAND]; wave = lambda x: 7 + 2.4 * math.sin(2 * math.pi * 2 * x / TILE_W + .6) + 1.4 * math.sin(2 * math.pi * 5 * x / TILE_W)
    a = border((c[0], c[2], c[3]), reef(t), wave); o = Art(TILE_W, 32); r = random.Random(3)
    for x, col, tip in ((26, PINK, PINKL), (74, LILA, LILAL), (131, '#F7A74A', YL), (182, PINK, PINKL), (232, '#4FC3B0', GLOW)):
        for q in range(7):
            n = 6 + (q * 5) % 5; xx = x - 7 + q * 2 + 0; [o.rect(xx + (q - 3) * p * .12, 11 - p, 2, 1, col) for p in range(n)]; o.rect(xx + (q - 3) * n * .12, 11 - n, 2, 1, tip)
        o.rect(x - 7, 11, 16, 3, mix(col, INK, .3))
    o = o.outline(INK); a.blit(at(o, t, tints=SEA_TINT), 0, 0); return a


def shelf():
    a = Art(TILE_W, 10); c = ROCK; a.rect(0, 0, TILE_W, 10, INK); a.rect(0, 1, TILE_W, 7, c[0]); a.rect(0, 1, TILE_W, 1, c[4]); a.rect(0, 2, TILE_W, 1, c[2]); a.rect(0, 6, TILE_W, 2, c[1]); r = random.Random(3)
    for x in (37, 92, 151, 209): a.rect(x, 2, 1, 6, c[3]); a.rect(x + 1, 3, 1, 4, c[2])
    for x, col in ((14, PINK), (66, LILA), (118, Y), (176, PINK), (232, GLOW)): a.rect(x, 3, 4, 4, INK); a.rect(x, 3, 3, 3, col); a.px(x, 3, CREAM)
    grains(a, (c[1], c[3]), 0, 1); return a


def octopus():
    """Asleep on everything it has found."""
    a = Art(150, 84); c, d, l = '#E8705E', '#B94A54', '#FF9E80'; r = random.Random(6)
    for _ in range(330):
        x = r.gauss(75, 34); top = 74 - 24 * math.exp(-((x - 75) / 40) ** 2); y = r.uniform(top, 82)
        if 4 < x < 144: a.rect(x, y, 4, 2, r.choice([Y, Y, YD, YL])); a.px(x, y, '#FFF6DF')
    for x, y, col in ((30, 73, CORAL), (118, 72, GLOW), (50, 66, LILA), (104, 66, PINK), (132, 77, '#8FD04E')): a.rect(x, y, 5, 4, col); a.rect(x, y, 2, 1, '#FFFFFF')
    a.rect(20, 62, 11, 3, YD); a.rect(23, 65, 5, 6, Y); a.rect(20, 52, 11, 10, Y); a.rect(20, 52, 2, 10, YL); a.rect(20, 52, 11, 1, INK)  # a cup
    for x, y in ((112, 56), (118, 60), (124, 63), (128, 68)): disc(a, x, y, 2, '#E8EEF6'); a.px(x - 1, y - 1, '#FFFFFF')
    for i, (x0, y0, x1, y1, x2, y2) in enumerate(((60, 48, 34, 58, 38, 78), (66, 52, 50, 66, 62, 78), (92, 48, 118, 56, 112, 76), (86, 52, 100, 66, 90, 78))):
        for q in range(41):
            u = q / 40; x = (1 - u) ** 2 * x0 + 2 * u * (1 - u) * x1 + u * u * x2; y = (1 - u) ** 2 * y0 + 2 * u * (1 - u) * y1 + u * u * y2; wide = 5.2 - 2.8 * u; disc(a, x, y + 1, wide, d); disc(a, x - .6, y - .6, wide - 1, c)
            if q % 7 == 3: a.rect(x + (1 if i < 2 else -2), y + wide - 1.6, 2, 1, l)
    oval(a, 76, 30, 25, 26, d); oval(a, 75, 29, 23, 24, c); oval(a, 66, 16, 9, 7, l); oval(a, 63, 13, 3, 2, '#FFC9A8'); oval(a, 76, 50, 20, 8, c)
    for x in (62, 82): a.rect(x, 38, 8, 2, INK); a.px(x - 1, 37, INK); a.px(x + 8, 37, INK)
    a.rect(74, 44, 4, 3, INK); a.rect(75, 45, 2, 1, PINKD); a.rect(56, 42, 5, 2, PINK); a.rect(91, 42, 5, 2, PINK)
    for x, y in ((90, 18), (94, 24), (86, 13)): a.rect(x, y, 3, 2, d)
    a.rect(60, 4, 26, 5, Y); a.rect(60, 4, 26, 1, YL); a.rect(60, 8, 26, 1, YD)  # it wears a crown
    for x in (60, 68, 76, 83): a.rect(x, -1 if x in (68, 76) else 1, 3, 6, Y); a.px(x, 1, YL)
    a.rect(71, 5, 4, 3, CORAL); a.rect(64, 5, 2, 2, GLOW); a.rect(80, 5, 2, 2, GLOW)
    for x, y, n in ((104, 20, 4), (112, 10, 5), (122, 2, 6)): a.rect(x, y, n, 1, '#FFFFFF'); a.rect(x, y + n - 1, n, 1, '#FFFFFF'); [a.px(x + n - 1 - q, y + q, '#FFFFFF') for q in range(n)]
    return inked(a)


# ---------------------------------------------------------------- finds
def seahorse():
    a = Art(24, 38); c, d, l = '#F7A74A', '#C9783A', '#FFD07A'
    for q in range(40):
        u = q / 39; x = 12 - 4 * math.sin(u * 3.4 + .2) * (1 - u * .3); y = 8 + u * 22; disc(a, x + 2, y, 4.6 - 3 * u, d if u > .7 else c)
    for q in range(26): an = q * .3; disc(a, 12 + (5 - q * .17) * math.cos(an), 31 + (4 - q * .13) * math.sin(an), 1, d)
    oval(a, 11, 6, 5, 4, c); a.rect(2, 6, 6, 3, c); a.rect(2, 6, 1, 3, d); a.rect(9, 5, 2, 2, INK); a.px(9, 5, '#FFFFFF'); a.rect(12, 0, 2, 3, d); a.rect(15, 2, 2, 3, d); poly(a, [(14, 14), (20, 11), (20, 20), (14, 20)], l); [a.rect(7, y, 4, 1, l) for y in (13, 16, 19, 22)]; return inked(a)


def puffer():
    a = Art(34, 28); c, d = Y, '#C98A12'
    for q in range(12): an = q * math.pi / 6; line(a, 15 + 9 * math.cos(an), 14 + 9 * math.sin(an), 15 + 13 * math.cos(an), 14 + 13 * math.sin(an), d)
    disc(a, 15, 14, 10, c); oval(a, 15, 18, 8, 5, CREAM); a.rect(26, 11, 6, 7, CORAL); a.rect(28, 14, 4, 1, CORALD); oval(a, 15, 7, 5, 2, YL); a.rect(8, 11, 3, 3, INK); a.px(8, 11, '#FFFFFF'); a.rect(16, 11, 3, 3, INK); a.px(16, 11, '#FFFFFF'); a.rect(11, 16, 4, 2, CORALD); a.rect(6, 15, 2, 1, PINK); a.rect(19, 15, 2, 1, PINK); return inked(a)


def diver():
    """An old helmet of brass."""
    a = Art(32, 34); c, d, l = '#D79A3E', '#A06A2C', '#F6CC74'; disc(a, 15, 14, 12, d); disc(a, 14, 13, 11, c); oval(a, 10, 7, 4, 3, l); disc(a, 14, 14, 7, INK); disc(a, 14, 14, 6, d); disc(a, 14, 14, 5, '#1C3E5C'); a.rect(11, 11, 2, 4, '#7CD3EC'); a.rect(13, 10, 2, 1, '#7CD3EC'); [line(a, 10 + q * 4, 9, 10 + q * 4, 19, d) for q in range(3)]; a.rect(26, 11, 4, 6, d); a.rect(3, 25, 24, 7, c); a.rect(3, 25, 24, 1, l); a.rect(3, 30, 24, 2, d); [a.rect(x, 27, 2, 2, d) for x in (6, 14, 22)]; a.rect(12, 0, 5, 3, d); return inked(a)


def submarine():
    a = Art(46, 32); c, d, l = Y, YD, YL; a.rect(20, 1, 3, 9, ROCK[1]); a.rect(20, 1, 7, 3, ROCK[1]); a.rect(26, 1, 1, 3, GLOW); a.rect(17, 8, 13, 7, d); a.rect(17, 8, 13, 1, l); oval(a, 22, 20, 18, 9, d); oval(a, 21, 19, 17, 8, c); oval(a, 17, 14, 11, 2, l); a.rect(40, 14, 3, 12, CORAL); a.rect(43, 18, 2, 4, ROCK[1])
    for x in (10, 20, 30): disc(a, x, 19, 3, INK); disc(a, x, 19, 2, '#7CD3EC'); a.px(x - 1, 18, '#FFFFFF')
    a.rect(8, 28, 26, 2, ROCK[1]); return inked(a)


def goblet():
    a = Art(20, 30); a.rect(3, 1, 13, 12, Y); a.rect(3, 1, 3, 12, YL); a.rect(13, 1, 3, 12, YD); a.rect(3, 1, 13, 1, INK); oval(a, 9.5, 13, 6, 3, YD); a.rect(8, 15, 4, 8, Y); a.rect(4, 23, 12, 4, Y); a.rect(4, 23, 12, 1, YL); a.rect(4, 26, 12, 1, YD); a.rect(7, 5, 3, 3, CORAL); a.rect(12, 5, 2, 3, GLOW); return inked(a)


def plate():
    a = Art(28, 28); disc(a, 13, 13, 12, CREAM); disc(a, 13, 13, 9, '#D8E4EC'); disc(a, 13, 13, 8, CREAM)
    for q in range(12): an = q * math.pi / 6; a.rect(13 + 10.5 * math.cos(an) - 1, 13 + 10.5 * math.sin(an) - 1, 2, 2, '#3D6FB5')
    oval(a, 13, 13, 5, 3, '#3D6FB5'); a.rect(18, 11, 3, 5, '#3D6FB5'); a.rect(10, 12, 1, 1, CREAM); return inked(a)


def wheel():
    """The one who steers is not here."""
    a = Art(30, 30); c = OLD
    for q in range(8): an = q * math.pi / 4; line(a, 14, 14, 14 + 13 * math.cos(an), 14 + 13 * math.sin(an), c[2], 2)
    for y in range(30):
        for x in range(30):
            d = math.hypot(x - 14, y - 14)
            if 7.4 < d < 10.4: a.px(x, y, c[1] if d > 9.4 else c[2])
    disc(a, 14, 14, 3, YD); disc(a, 14, 14, 1, YL); return inked(a)


def lantern():
    """A small jellyfish that likes to be useful."""
    a = Art(13, 18); oval(a, 6, 5, 6, 5, GLOW); oval(a, 5, 4, 3, 2, '#FFFFFF'); a.a[8:] = 0; a.rect(0, 7, 13, 1, '#4FC3B0'); [a.rect(x + (q // 3) % 2, 8 + q, 1, 1, GLOW if q % 3 else '#4FC3B0') for x in (2, 5, 8, 10) for q in range(8 - x % 3)]; a.rect(4, 5, 1, 1, INK); a.rect(8, 5, 1, 1, INK); return a


def side():
    c = ['#2C5A70', '#254E62', '#366B82', '#193A4A', '#4A8298']
    def extra(a):
        for y in (40, 150): a.rect(3, y, 121, 6, c[1]); a.rect(3, y, 121, 1, c[2]); a.rect(3, y + 5, 121, 1, c[3]); [a.rect(x, y + 2, 2, 2, c[3]) for x in range(10, 120, 21)]
    return sidebar(c, extra=extra)


def drawings():
    lit = LIGHTS; name = lambda k, a: hourly('Sea' + k, a, lit, SEA_TINT)
    for t, n in HOURS.items():
        yield f'SeaFar{n}', ridge(t, False); yield f'SeaNear{n}', ridge(t, True); yield f'SeaRays{n}', rays(t); yield f'SeaWhale{n}', whale(t); yield f'SeaRise{n}', rise(t); yield f'SeaReef{n}', reef(t); yield f'SeaEdge{n}', bank(t)
    yield from name('Bed', seabed()); yield from name('Wreck', wreck()); yield from name('Rocks', rocks()); yield from name('Fan', fan(PINK, PINKD, PINKL)); yield from name('Pipes', pipes(LILA, LILAD, LILAL)); yield from name('Brain', brain('#F7A74A', '#C9783A', '#FFD07A'))
    for f in range(4): yield from name(f'Weeds{f + 1}', weeds(f))
    yield 'SeaAmphora', amphora()
    for k, a in (('Coffer', coffer()), ('PodiumSmall', podium(188)), ('PodiumMedium', podium(212)), ('PodiumLarge', podium(252)), ('Shelf', shelf())): yield from nightly('Sea' + k, a, lit, SEA_TINT)
    for f in range(3): yield f'SeaJelly{f + 1}', jelly(f); yield f'SeaAir{f + 1}', air(f); yield f'SeaClam{f + 1}', clam(f)
    for f in range(2): yield f'SeaShoal{f + 1}', shoal(f)
    yield 'SeaShade', veil(8, 9, '#0B1C30', lambda k: .4 * (1 - k) ** 1.2); yield 'SeaBoard', plaque(['#7A4A3E', '#613830', '#8F5C4A', '#472824', '#A97358']); yield 'SeaCounter', counter(['#7A4A3E', '#613830', '#8F5C4A', '#472824', '#A97358']); yield 'SeaAwning', canopy(((PINK, PINKL, PINKD), (CREAM, '#FFFFFF', '#D8C7A6')), (OLD[0], OLD[4]))
    yield 'SeaStand', crate(OLD, extra=lambda a: [disc(a, x, 20, 2, q) for x, q in ((20, PINK), (76, LILA), (82, Y))]); yield 'SeaSide', side(); yield 'SeaLamp', lantern(); yield 'SeaOctopus', octopus()
    for k, a in (('Horse', seahorse()), ('Puffer', puffer()), ('Diver', diver()), ('Submarine', submarine()), ('Goblet', goblet()), ('Plate', plate()), ('Wheel', wheel())): yield 'Sea' + k, a
