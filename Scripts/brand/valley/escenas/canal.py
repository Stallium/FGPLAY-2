"""The tunnel of love: a great heart of light bulbs over a canal, roses, a
swan that goes by on its own and, below, a box of chocolates where two cats
sleep with their tails together."""
from .comun import *

ROSE = ['#EE6A93', '#C94674', '#FF9DBB', '#8E2A55', '#FFD3E0']
CHERRY = ['#A83259', '#96294F', '#CF5880', '#651A38', '#F09AB6']
LEAF = ['#4C9A5E', '#357B4C', '#6FBB72', '#235A3E', '#A3D989']
PLANK = ['#E2AE96', '#C98E7A', '#F2C9B2', '#96604F', '#FFE4D2']
CHOCO = ['#7A4530', '#5E3224', '#96593E', '#3E1F1A', '#BD8060']
WHITE = ['#F7EEF0', '#DCCBD6', '#FFFCFE', '#A78FA6', '#FFFCFE']
UNDER = {'dia': ['#7D2F52', '#6E2747', '#8C3B60', '#551B38'], 'tarde': ['#6C294F', '#5F2145', '#7B345C', '#471636'], 'noche': ['#421B42', '#391639', '#4F2450', '#290E2C']}
LIT = (YL, '#FFFFFF', '#FFF3C4')
# The bulbs light everything around them.
BY_THE_HEART = {'dia': None, 'tarde': TINTS['tarde'], 'noche': ((.74, .48, .66), (8, 6, 24))}


def heart(w, h):
    """How far inside a heart every pixel is, 0 out of it."""
    m = np.zeros((h, w), bool)
    for y in range(h):
        for x in range(w):
            u = (x + .5 - w / 2) / (w / 2) * 1.139; v = 1.0 - (y + .5) / h * 2.0; v = v * 1.115 + .13
            m[y, x] = (u * u + v * v - 1) ** 3 - u * u * v ** 3 <= 0
    deep = np.zeros((h, w), int); k = 0
    while m.any():
        deep[m] += 1; p = np.pad(m, 1); q = p[1:-1, 1:-1] & p[:-2, 1:-1] & p[2:, 1:-1] & p[1:-1, :-2] & p[1:-1, 2:]
        if k % 2: q &= p[:-2, :-2] & p[:-2, 2:] & p[2:, :-2] & p[2:, 2:]
        m = q; k += 1
    return deep


def little(a, cx, cy, w, c, light=None, ink=None):
    """A heart to put on things."""
    small = {5: ('11011', '11111', '01110', '00100'), 7: ('0110110', '1111111', '1111111', '0111110', '0011100', '0001000')}.get(w)
    d = np.array([[int(c) for c in row] for row in small]) if small else heart(w, max(3, round(w * .9))); h = len(d); x0, y0 = cx - w // 2, cy - h // 2
    if ink:
        for y, x in zip(*np.where(d > 0)):
            for u, v in ((-1, 0), (1, 0), (0, -1), (0, 1)): a.px(x0 + x + u, y0 + y + v, ink)
    for y, x in zip(*np.where(d > 0)): a.px(x0 + x, y0 + y, c)
    if light: a.rect(x0 + max(1, w // 5), y0 + max(1, h // 5), max(1, w // 6), max(1, h // 6), light)


def rose(a, x, y, r, c=ROSE):
    disc(a, x, y, r, c[3]); disc(a, x, y, r - 1, c[1]); disc(a, x - .6, y - .6, max(1, r - 2), c[0])
    if r > 2: a.rect(x - 1, y - 1, 2, 1, c[3]); a.px(x + 1, y, c[3]); a.rect(x - r + 2, y - 2, 1, 2, c[2]); a.rect(x - 1, y - r + 1, 2, 1, c[2])


REDS = (ROSE, ['#E5484F', '#B92E3C', '#FF8478', '#7C1C30'], ['#FFF1EC', '#EBC9CF', '#FFFFFF', '#B98A9E'])


# ---------------------------------------------------------------- the canal
def hedge():
    a = Tile(128, 96, LEAF[1]); r = random.Random(21)
    for _ in range(620):
        x, y, c = r.randrange(128), r.randrange(96), r.choice((0, 0, 1, 2, 3, 3)); a.rect(x, y, 3, 1, LEAF[c]); a.rect(x + 1, y - 1, 3, 1, LEAF[c]); a.px(x + 3, y - 2, LEAF[min(4, c + 1)] if c < 3 else LEAF[3])
    spots = []
    for _ in range(900):
        x, y = r.randrange(128), r.randrange(96)
        if all(math.hypot(min(abs(x - u), 128 - abs(x - u)), min(abs(y - v), 96 - abs(y - v))) > 15 for u, v in spots): spots.append((x, y)); s = r.choice((3, 4, 4)); a.rect(x - s - 2, y + 1, 3, 2, LEAF[4]); a.rect(x + s, y - 2, 3, 2, LEAF[4]); rose(a, x, y, s, r.choice(REDS))
    return a


def hedge_top():
    h = hedge(); a = Art(128, 16)
    for x in range(128):
        t = int(6 + 3 * math.sin(2 * math.pi * 6 * x / 128) + 2.2 * math.sin(2 * math.pi * 11 * x / 128 + 1)); a.a[t:, x] = h.a[80 + t:, x]; a.px(x, t, INK); a.px(x, t + 1, LEAF[4]); a.px(x, t + 2, LEAF[2])
    return a


def water():
    a = Tile(128, 28, '#6FC4D2'); r = random.Random(5)
    for y in range(28): a.rect(0, y, 128, 1, mix('#9ADDE0', '#4F9FC0', y / 27))
    for _ in range(70): x, y, w = r.randrange(128), r.randrange(3, 27), r.randrange(4, 14); a.rect(x, y, w, 1, r.choice(('#CFF4EE', '#F9BFD0', '#F9BFD0', '#4793B4', '#4793B4')))
    a.rect(0, 0, 128, 3, '#C9A9B4'); a.rect(0, 0, 128, 1, '#F2DDE0'); a.rect(0, 3, 128, 1, '#3D7E9E')
    for x in range(0, 128, 16): a.rect(x, 1, 1, 2, '#A78496')
    return a


def pier():
    a = Tile(TILE_W, 64, PLANK[0]); r = random.Random(8); y = 0
    for k, n in enumerate((3, 4, 5, 6, 8, 10, 12, 16)):
        t = mix(PLANK[0], PLANK[1], (0, .3, .12, .22)[k % 4]); a.rect(0, y, TILE_W, n, t); a.rect(0, y, TILE_W, 1, PLANK[2]); a.rect(0, y + n - 1, TILE_W, 1, PLANK[3]); x = r.randrange(200)
        while x < TILE_W - 30: a.rect(x, y, 1, n - 1, PLANK[3]); a.rect(x + 1, y, 1, n - 1, PLANK[2]); a.rect(x - 3, y + n // 2, 1, 1, PLANK[3]); a.rect(x + 4, y + n // 2, 1, 1, PLANK[3]); x += r.randrange(150, 230)
        for _ in range(4 + k * 3): a.rect(r.randrange(TILE_W), y + r.randrange(1, max(2, n - 1)), r.randrange(4, 14), 1, PLANK[1])
        y += n
    for _ in range(46): x, y, c = r.randrange(TILE_W), r.randrange(2, 63), r.choice(REDS); a.rect(x, y, r.choice((2, 3)), 1, c[0]); a.rect(x + 1, y + 1, r.choice((1, 2)), 1, c[1])
    return a


def far():
    """The other side: round hills, trees cut in hearts and a little temple."""
    a = Art(TILE_W, 74); g = ('#E7A0B4', '#D98AA4', '#F6C2CC')
    for x in range(TILE_W):
        t = int(34 + 9 * math.sin(2 * math.pi * x / TILE_W + .8) + 5 * math.sin(2 * math.pi * 3 * x / TILE_W)); a.rect(x, t, 1, 74 - t, '#F1B9C4'); a.px(x, t, '#FFDDE0')
        t = int(50 + 5 * math.sin(2 * math.pi * 2 * x / TILE_W + 3)); a.rect(x, t, 1, 74 - t, g[0]); a.px(x, t, g[2])
    for x, y, w in ((22, 38, 21), (52, 46, 15), (112, 44, 19), (152, 40, 23), (236, 42, 19)): a.rect(x, y + w // 2 - 2, 2, 12, '#A4637E'); little(a, x + 1, y, w, '#D4738F'); little(a, x, y - 1, w - 5, '#E88FA8')
    x = 184; a.rect(x, 52, 34, 3, '#FFF1EC'); a.rect(x - 2, 55, 38, 3, '#F0D3D8'); [a.rect(x + q, 34, 3, 18, '#FFF1EC') or a.rect(x + q + 2, 34, 1, 18, '#E3B9C6') for q in (2, 11, 20, 29)]; a.rect(x, 31, 34, 3, '#FFF1EC'); poly(a, [(x + 17, 16), (x + 36, 31), (x - 2, 31)], '#E88FA8'); poly(a, [(x + 17, 16), (x + 20, 18), (x + 8, 31), (x - 2, 31)], '#FFC0CC'); little(a, x + 17, 13, 7, '#D4486F')
    return a


def tunnel(w, h):
    """The heart you go through: its frame, and hearts one inside another."""
    d = heart(w, h); a = Art(w, h); night = ['#5A2358', '#47194B', '#371240', '#2A0D35', '#1F0A2B', '#170722']
    for y in range(h):
        for x in range(w):
            k = d[y, x]
            if not k: continue
            if k <= 1 or 13 <= k <= 14: c = INK
            elif k > 14: c = night[0]
            else: lit = (w / 2 - x) * .4 + (h / 2 - y); c = CHERRY[4] if k == 2 and lit > 0 else ROSE[1] if k >= 11 else ROSE[0] if lit > -h * .1 else mix(ROSE[0], ROSE[1], .55)
            a.px(x, y, c)
    for q, s in enumerate((.72, .60, .48, .37, .27)):
        iw, ih = int(w * s) // 2 * 2, int(h * s); e = heart(iw, ih); x0, y0 = (w - iw) // 2, round(h * .47 - ih * .46)
        for y, x in zip(*np.where(e > 0)): a.px(x0 + x, y0 + y, mix(night[q + 1], '#FF8FB4', .62 - q * .13) if e[y, x] == 1 else night[q + 1])
    return a


def bulbs(w, h, f):
    """The lights of its frame, by turns."""
    d = heart(w, h); a = Art(w, h); ys, xs = np.where((d == 6) | (d == 7)); order = sorted(((x, y) for x, y in zip(xs, ys) if x <= w // 2), key=lambda p: math.atan2(w / 2 - p[0], h * .42 - p[1])); half = [order[0]]
    for q in order:
        if all(math.hypot(q[0] - u, q[1] - v) >= 14 for u, v in half): half.append(q)
    spots = [(x, y, k) for k, (x, y) in enumerate(half)] + [(w - 1 - x, y, k) for k, (x, y) in enumerate(half) if abs(x - w / 2) > 7]
    for x, y, k in spots:
        on = k % 2 == f; disc(a, x, y, 3, INK); disc(a, x, y, 2, YL if on else '#D98A5A'); a.rect(x - 1, y - 1, 2 if on else 1, 2 if on else 1, '#FFFFFF' if on else '#FFD0A0')
        if on: [a.px(x + u, y + v, Y) for u, v in ((-4, 0), (4, 0), (0, -4), (0, 4))]
    return a


def rising(f):
    """What comes out of the tunnel."""
    a = Art(46, 54)
    for k, (x, w, c) in enumerate(((8, 7, ROSE[2]), (22, 11, ROSE[0]), (36, 7, '#FFFFFF'), (15, 5, '#FFFFFF'), (30, 5, ROSE[2]))):
        y = 48 - ((f * 9 + k * 17) % 45); size = w if y > 14 else max(3, w - 4); little(a, x + round(2 * math.sin(f + k)), y, size, c)
    return a


# ---------------------------------------------------------------- the swan
def swan():
    a = Art(88, 72); w = WHITE
    oval(a, 44, 52, 34, 13, w[0]); poly(a, [(10, 46), (2, 30), (14, 34), (12, 22), (24, 30), (26, 20), (36, 32), (40, 44)], w[0]); poly(a, [(10, 46), (2, 30), (14, 38), (26, 44)], w[1]); poly(a, [(14, 42), (12, 24), (24, 36), (30, 44)], w[2])
    line(a, 70, 52, 75, 40, w[0], 9)
    for q in range(60): an = q / 59; x = 74 - 11 * math.sin(an * math.pi) + 2 * an; y = 42 - 32 * an; disc(a, x, y, 4.6 - an * .8, w[0])
    disc(a, 73, 11, 6, w[0]); poly(a, [(77, 8), (87, 13), (78, 15)], Y); poly(a, [(77, 13), (86, 13), (78, 15)], '#E07A2C'); a.rect(76, 8, 2, 4, '#4A3550'); a.rect(74, 9, 3, 3, INK); a.px(75, 9, '#FFFFFF'); a.rect(70, 13, 2, 2, ROSE[2])
    [a.rect(x, y, 2, 3, Y) for x, y in ((68, 2), (72, 1), (76, 2))]; a.rect(68, 4, 10, 2, Y); a.rect(68, 4, 10, 1, YL)
    a.rect(26, 40, 34, 12, CHERRY[3]); a.rect(27, 34, 12, 15, ROSE[0]); a.rect(28, 34, 10, 2, ROSE[2]); a.rect(44, 38, 12, 11, ROSE[0]); a.rect(44, 38, 12, 2, ROSE[2]); little(a, 33, 41, 7, '#FFFFFF')
    oval(a, 44, 56, 35, 10, w[0]); [a.rect(x, 47, 5, 3, w[1]) for x in range(14, 72, 10)]; a.rect(12, 50, 64, 2, ROSE[0]); a.rect(12, 50, 64, 1, ROSE[2]); oval(a, 44, 63, 33, 4, w[1]); little(a, 44, 56, 11, ROSE[0], ROSE[4]); little(a, 26, 57, 7, ROSE[2]); little(a, 62, 57, 7, ROSE[2])
    a = grow(a); a.outline(INK); a.a[66:] = 0
    for x in range(6, 84): a.px(x, 65 + (x // 5) % 2, '#E6FBF6'); a.px(x, 66 + (x // 5) % 2, '#8FD3DC')
    return cropped(a)


def balloon():
    a = Art(56, 82); little(a, 27, 24, 47, ROSE[0]); d = heart(47, 42); x0, y0 = 27 - 23, 24 - 21
    for y in range(42):
        for x in range(47):
            if d[y, x]:
                k = abs(x - 23) / 23; band = int((math.asin(min(1, k)) / (math.pi / 2)) * 3.99); c = (ROSE[0], '#FFF1EC')[band % 2]
                if x > 31: c = mix(c, ROSE[1], .3)
                if x < 14 and y < 20 and d[y, x] > 3: c = mix(c, '#FFFFFF', .45)
                a.px(x0 + x, y0 + y, c)
    for x, y in ((20, 62), (34, 62)): line(a, 27 + (x - 27) * 1.0, 38, x, y, '#8E6A70')
    a.rect(18, 62, 18, 13, '#C08A52'); [a.rect(18, y, 18, 1, '#96643A') for y in (65, 69, 73)]; [a.rect(x, 62, 1, 13, '#D9A66C') for x in (21, 26, 31)]; a.rect(17, 61, 20, 3, ROSE[1]); return inked(a)


# ---------------------------------------------------------------- on the pier
def lamppost():
    a = Art(44, 92); c = ('#5E3A66', '#45284E', '#7E5488'); a.rect(20, 26, 4, 60, c[0]); a.rect(20, 26, 1, 60, c[2]); a.rect(23, 26, 1, 60, c[1]); a.rect(16, 84, 12, 5, c[0]); a.rect(16, 84, 12, 1, c[2]); a.rect(13, 88, 18, 4, c[1]); a.rect(18, 40, 8, 2, c[2])
    line(a, 23, 32, 36, 32, c[0], 2); line(a, 36, 32, 38, 36, c[1], 2); poly(a, [(30, 46), (44, 46), (40, 55), (34, 55)], '#A66A40'); [rose(a, x, y, 3, q) for x, y, q in ((32, 43, REDS[0]), (38, 41, REDS[1]), (42, 45, REDS[2]))]; a.rect(30, 46, 14, 1, LEAF[2]); line(a, 37, 36, 37, 40, c[1])
    little(a, 22, 13, 25, INK); little(a, 22, 13, 23, ROSE[1]); little(a, 22, 13, 17, YL); little(a, 21, 12, 9, '#FFFFFF'); a.rect(19, 23, 6, 4, c[0]); return inked(a)


def bench():
    a = Art(76, 46); c = WHITE; 
    for y in (6, 14): a.rect(4, y, 68, 6, ROSE[0]); a.rect(4, y, 68, 1, ROSE[2]); a.rect(4, y + 5, 68, 1, ROSE[1])
    a.rect(2, 25, 72, 6, ROSE[0]); a.rect(2, 25, 72, 2, ROSE[2]); a.rect(2, 30, 72, 2, ROSE[1])
    for x in (6, 65): a.rect(x, 2, 5, 42, '#5E3A66'); a.rect(x, 2, 1, 42, '#7E5488')
    little(a, 38, 12, 13, '#FFFFFF', None, ROSE[3]); a.rect(46, 17, 16, 9, '#C98A4E'); a.rect(46, 17, 16, 2, '#E7B070'); a.rect(53, 17, 2, 9, CORAL); [a.rect(x, 14, 4, 3, CORAL) for x in (50, 55)]; return inked(a)


def barrow():
    """Flowers for whoever forgot them."""
    a = Art(82, 62); poly(a, [(10, 34), (68, 34), (60, 50), (16, 50)], '#8FC7C2'); a.rect(9, 32, 60, 3, '#C6EAE2'); a.rect(16, 48, 45, 2, '#5E9A9C'); line(a, 66, 38, 80, 30, '#A66A40', 3); a.rect(60, 48, 4, 12, '#A66A40'); disc(a, 24, 52, 9, INK); disc(a, 24, 52, 8, '#A66A40'); disc(a, 24, 52, 5, '#E2AE96'); [line(a, 24, 52, 24 + 6 * math.cos(q * math.pi / 3), 52 + 6 * math.sin(q * math.pi / 3), '#A66A40') for q in range(6)]; disc(a, 24, 52, 1, INK); r = random.Random(4)
    for x in range(12, 68, 3): h = 8 + int(7 * math.sin((x - 10) / 58 * math.pi)); a.rect(x, 32 - h, 3, h, LEAF[r.randrange(3)])
    for x, y, q in ((15, 26, 0), (23, 20, 1), (31, 15, 2), (40, 13, 0), (49, 16, 1), (57, 21, 2), (64, 27, 0), (30, 26, 1), (39, 23, 2), (48, 26, 0), (22, 29, 2), (56, 29, 1)): rose(a, x, y, 5, REDS[q])
    little(a, 40, 42, 9, '#FFFFFF'); return inked(a)


def postbox():
    a = Art(34, 58); c = CHERRY; a.rect(14, 34, 5, 22, '#A66A40'); a.rect(14, 34, 1, 22, '#C98A5A'); a.rect(8, 55, 17, 3, LEAF[1]); a.rect(2, 12, 28, 22, c[0]); disc(a, 16, 12, 13.5, c[0]); a.a[26:34, 2:30, :3] = hx(c[0]); a.rect(2, 12, 2, 20, c[2]); disc(a, 13, 8, 4, c[2]); a.rect(2, 32, 28, 2, c[1]); a.rect(8, 13, 16, 3, INK); poly(a, [(10, 4), (24, 1), (25, 13), (11, 14)], CREAM); line(a, 11, 5, 18, 9, '#D8C7A6'); line(a, 18, 9, 23, 2, '#D8C7A6'); little(a, 18, 9, 5, ROSE[0]); little(a, 16, 24, 11, '#FFFFFF'); a.rect(30, 12, 3, 12, Y); a.rect(30, 8, 3, 6, Y); return inked(a)


def platform(w):
    """A planter with room for a television."""
    a = Art(w, 26); c = WHITE; a.rect(0, 2, w, 22, INK); a.rect(1, 3, w - 2, 19, c[0]); a.rect(1, 3, w - 2, 3, c[2]); a.rect(1, 7, w - 2, 1, c[3]); a.rect(1, 19, w - 2, 3, c[1])
    for x in range(14, w - 14, 18): little(a, x + 4, 13, 7, ROSE[0]); a.rect(x + 13, 9, 1, 9, c[1])
    for x in (12, w - 24): a.rect(x, 22, 12, 4, INK); a.rect(x + 1, 22, 10, 3, c[1])
    for x, y, q in ((4, 5, 0), (11, 3, 1), (3, 12, 2), (9, 9, 0), (w - 5, 5, 1), (w - 12, 3, 0), (w - 4, 12, 0), (w - 10, 9, 2)): a.rect(x - 4, y + 2, 4, 2, LEAF[0]); a.rect(x + 2, y - 3, 3, 2, LEAF[2]); rose(a, x, y, 4, REDS[q])
    return a


# ---------------------------------------------------------------- below: a box of chocolates
def quilt(t):
    c = UNDER[t]; a = Tile(64, 64, c[0])
    for y in range(64):
        for x in range(64):
            u, v = (x + y) % 32, (x - y) % 32
            if u == 0 or v == 0: a.px(x, y, c[3])
            elif u == 1 or v == 31: a.px(x, y, c[2])
            elif u > 26 or v < 5: a.px(x, y, c[1])
    for x, y in ((0, 0), (32, 0), (16, 16), (48, 16), (0, 32), (32, 32), (16, 48), (48, 48)): [a.px(x + u, y + v, c[2]) for u, v in ((-1, -1), (1, -1), (-2, 0), (-1, 0), (0, 0), (1, 0), (2, 0), (-1, 1), (0, 1), (1, 1), (0, 2))]; a.px(x - 1, y - 1, mix(c[2], '#FFFFFF', .35)); a.px(x, y + 3, c[3])
    return a


def lace(t):
    """The front of the pier and, hanging from it, the paper of the box."""
    u = quilt(t); a = Art(TILE_W, 32); tone = lambda c: '#%02x%02x%02x' % tuple(int(v) for v in at(Art(1, 1, c), t, tints=BY_THE_HEART).a[0, 0, :3])
    for x in range(TILE_W): a.a[:, x] = u.a[:32, x % 64]
    a.a[:2] = 0; a.rect(0, 2, TILE_W, 11, INK); a.rect(0, 3, TILE_W, 9, tone(PLANK[0])); a.rect(0, 3, TILE_W, 2, tone(PLANK[4])); a.rect(0, 10, TILE_W, 2, tone(PLANK[1]))
    for x in range(0, TILE_W, 32): a.rect(x, 3, 1, 9, tone(PLANK[3])); little(a, x + 16, 8, 5, tone(ROSE[1]))
    for x in range(TILE_W):
        m = x % 16; n = int(6 + 4 * math.sqrt(max(0, 1 - ((m - 7.5) / 8) ** 2))); a.rect(x, 13, 1, n, tone('#FFF6F4')); a.px(x, 13, tone('#D8B4C4')); a.px(x, 13 + n, tone('#CFA3B8')); a.px(x, 14 + n, UNDER[t][3])
    for x in range(8, TILE_W, 16): little(a, x, 18, 5, UNDER[t][0]); a.px(x - 5, 16, UNDER[t][0]); a.px(x + 5, 16, UNDER[t][0])
    return a


def bar():
    """A bar of chocolate, with its icing."""
    a = Art(TILE_W, 10); a.rect(0, 0, TILE_W, 10, INK); a.rect(0, 1, TILE_W, 8, CHOCO[0]); a.rect(0, 8, TILE_W, 1, CHOCO[3])
    for x in range(0, TILE_W, 16): a.rect(x, 4, 1, 5, CHOCO[3]); a.rect(x + 1, 5, 13, 1, CHOCO[2]); a.rect(x + 1, 5, 1, 3, CHOCO[2]); a.rect(x + 14, 5, 1, 3, CHOCO[1])
    a.rect(0, 1, TILE_W, 3, ROSE[2]); a.rect(0, 1, TILE_W, 1, ROSE[4])
    for x, w, h in ((9, 5, 2), (30, 4, 3), (52, 7, 2), (77, 4, 3), (101, 6, 2), (126, 5, 3), (150, 4, 2), (171, 7, 3), (199, 5, 2), (224, 4, 3), (243, 6, 2)): a.rect(x, 4, w, h, ROSE[2]); a.rect(x, 4 + h - 1, w, 1, ROSE[0])
    return a


def cats():
    """Two tails, one heart."""
    a = Art(150, 104); c1 = ('#F2A65E', '#D98440', '#FFC98C', '#FFE9CF'); c2 = ('#7E7A96', '#605C7A', '#A09CB8', '#E6E2F0')
    oval(a, 75, 84, 68, 17, CHERRY[1]); oval(a, 75, 80, 66, 15, CHERRY[0]); oval(a, 75, 77, 60, 11, CHERRY[2]); [a.rect(x, 90 + int(3 - abs(x - 75) / 24), 3, 3, Y) for x in range(18, 134, 9)]
    for ink in (True, False):  # the tails go up, round and down to each other
        for s, c in ((1, c1), (-1, c2)):
            for q in range(140):
                t = math.pi * (1 - q / 139); x = 75 - s * (1.5 + 1.62 * 16 * math.sin(t) ** 3); y = 32 - 1.5 * (13 * math.cos(t) - 5 * math.cos(2 * t) - 2 * math.cos(3 * t) - math.cos(4 * t))
                disc(a, x, y, 4.2 if ink else 3.2, INK if ink else c[0] if (q // 16) % 2 else c[1])
    for s, c in ((1, c1), (-1, c2)):
        X = lambda x: 75 - s * x
        body = Art(150, 104); oval(body, X(30), 66, 27, 15, c[0]); oval(body, X(30), 70, 25, 11, mix(c[0], c[1], .4)); oval(body, X(28), 60, 18, 7, c[2]); [line(body, X(18 + q * 9), 53, X(20 + q * 9), 59, c[1], 2) for q in range(3)]
        oval(body, X(51), 69, 13, 11, c[0]); poly(body, [(X(61), 62), (X(62), 51), (X(53), 58)], c[0]); poly(body, [(X(48), 58), (X(41), 51), (X(41), 63)], c[0]); poly(body, [(X(60), 60), (X(60), 54), (X(55), 58)], ROSE[2]); oval(body, X(53), 74, 7, 4, c[3]); body.rect(X(53) - 1, 71, 3, 2, ROSE[1]); [body.rect(X(x) - 2, 69, 5, 1, INK) or body.px(X(x) - 3, 68, INK) or body.px(X(x) + 3, 68, INK) for x in (47, 59)]; oval(body, X(38), 78, 9, 4, c[3]); body.outline(INK); a.blit(body, 0, 0)
    a.outline(INK); 
    for x, y, w in ((26, 36, 7), (120, 30, 9), (75, 12, 7), (106, 50, 5)): little(a, x, y, w, ROSE[2])
    return cropped(a)


# ---------------------------------------------------------------- on the shelves
def bonbons():
    a = Art(44, 34); little(a, 21, 17, 41, CHERRY[3]); little(a, 21, 16, 39, CHERRY[0]); little(a, 21, 16, 33, '#FFE4E9'); [disc(a, x, y, 3, CHOCO[3]) or disc(a, x, y - .5, 2.4, c) or a.px(x - 1, y - 2, '#FFFFFF') for x, y, c in ((11, 11, CHOCO[0]), (19, 13, ROSE[0]), (27, 12, CHOCO[2]), (33, 11, '#F7E3C2'), (15, 19, '#F7E3C2'), (23, 20, CHOCO[0]), (30, 19, ROSE[0]), (21, 27, CHOCO[1]))]; return inked(a)


def vase():
    a = Art(28, 42); [line(a, x, 14, 13, 30, LEAF[1]) for x in (6, 13, 20)]; [a.rect(x, y, 4, 2, LEAF[2]) for x, y in ((8, 21), (15, 19))]; [rose(a, x, y, 5, q) for x, y, q in ((6, 11, REDS[1]), (20, 10, REDS[0]), (13, 6, REDS[1]))]; poly(a, [(8, 24), (19, 24), (22, 32), (18, 40), (9, 40), (5, 32)], '#A9DCEB'); a.rect(7, 23, 13, 2, '#E3F7FB'); a.rect(8, 27, 2, 9, '#FFFFFF'); little(a, 14, 33, 7, ROSE[0]); return inked(a)


def letter():
    a = Art(38, 28); a.rect(1, 3, 35, 23, CREAM); a.rect(1, 24, 35, 2, '#D8C7A6'); line(a, 1, 25, 14, 14, '#E8DBBE'); line(a, 35, 25, 22, 14, '#E8DBBE'); poly(a, [(1, 3), (36, 3), (18, 18)], '#FFFFFF'); line(a, 1, 3, 18, 17, '#D8C7A6'); line(a, 35, 3, 18, 17, '#D8C7A6'); little(a, 18, 15, 11, CORAL, '#FFB0A0', CORALD); return inked(a)


def lolly():
    a = Art(28, 42); a.rect(12, 22, 3, 19, '#FFFFFF'); a.rect(14, 22, 1, 19, '#D8CBD6'); little(a, 14, 12, 25, ROSE[0]); d = heart(25, 22)
    for y in range(22):
        for x in range(25):
            if d[y, x] and (d[y, x] // 2) % 2 == 0: a.px(2 + x, 1 + y, '#FFF1EC')
    a.rect(6, 5, 3, 2, '#FFFFFF'); poly(a, [(7, 27), (13, 24), (13, 30)], CORAL); poly(a, [(20, 27), (14, 24), (14, 30)], CORAL); return inked(a)


def cupcake():
    a = Art(32, 36); poly(a, [(4, 20), (27, 20), (23, 34), (8, 34)], '#8FC7C2'); [line(a, x, 21, 15 + (x - 15) * .75, 33, '#5E9A9C') for x in range(6, 28, 4)]; oval(a, 15, 18, 14, 5, ROSE[0]); oval(a, 15, 13, 10, 5, ROSE[2]); oval(a, 15, 9, 6, 4, ROSE[4]); [a.rect(x, y, 2, 1, c) for x, y, c in ((6, 17, Y), (12, 19, '#FFFFFF'), (20, 17, '#8FC7C2'), (10, 12, CORAL), (19, 13, Y), (24, 19, CORAL))]; little(a, 15, 4, 9, CORAL, '#FFB0A0'); return inked(a)


def heart_balloon():
    a = Art(30, 44); little(a, 14, 12, 25, ROSE[1]); little(a, 13, 11, 21, ROSE[0]); a.rect(5, 6, 4, 3, '#FFFFFF'); a.rect(13, 23, 3, 2, ROSE[1]); [a.px(14 + round(1.6 * math.sin(y * .5)), y, '#D8CBD6') for y in range(25, 37)]; a.rect(9, 36, 11, 7, Y); a.rect(9, 36, 11, 1, YL); a.rect(13, 36, 3, 7, CORAL); return inked(a)


def mixtape():
    a = Art(38, 27); a.rect(0, 0, 36, 25, '#5E4A7A'); a.rect(0, 0, 36, 1, '#8F78B0'); a.rect(4, 3, 28, 15, CREAM); a.rect(4, 3, 28, 4, ROSE[0]); a.rect(8, 10, 20, 7, '#3A2A52'); [disc(a, x, 13, 3, '#FFFFFF') or disc(a, x, 13, 1, INK) for x in (12, 24)]; little(a, 18, 5, 5, '#FFFFFF'); poly(a, [(9, 25), (12, 19), (25, 19), (28, 25)], '#453460'); return inked(a)


def perfume():
    a = Art(28, 34); a.rect(10, 0, 8, 6, Y); a.rect(10, 0, 8, 1, YL); a.rect(11, 6, 6, 3, '#D8CBD6'); little(a, 14, 20, 27, '#F6B5CC'); d = heart(27, 24); [a.px(1 + x, 8 + y, ROSE[0]) for y in range(9, 24) for x in range(27) if d[y, x] > 2]; a.rect(5, 12, 2, 5, '#FFFFFF'); line(a, 18, 3, 24, 3, ROSE[1]); disc(a, 25, 4, 2, ROSE[1]); return inked(a)


def ring():
    a = Art(32, 30); a.rect(3, 16, 25, 12, CHERRY[0]); a.rect(3, 16, 25, 2, CHERRY[2]); a.rect(3, 26, 25, 2, CHERRY[1]); poly(a, [(4, 15), (27, 15), (29, 3), (2, 3)], CHERRY[1]); a.rect(5, 5, 21, 9, '#FFF1EC'); disc(a, 15, 14, 5, Y); disc(a, 15, 14, 3, '#FFF1EC'); a.rect(3, 16, 25, 4, CHERRY[0]); a.rect(3, 16, 25, 1, CHERRY[2]); poly(a, [(11, 6), (20, 6), (15.5, 11)], '#BFF0FA'); a.rect(12, 5, 7, 2, '#FFFFFF'); return inked(a)


def bow():
    """It never misses, except when it does."""
    a = Art(44, 34); [a.rect(26 + round(9 * math.sin(q / 30 * math.pi) + (3 if 11 < q < 19 else 0) * -1), 2 + q, 3, 1, Y if q % 6 else '#E08A2C') for q in range(30)]; line(a, 26, 2, 26, 31, '#FFFFFF'); line(a, 4, 16, 36, 16, '#C98A5A', 2); little(a, 38, 16, 9, ROSE[0]); [line(a, x, 16, x - 3, 12, ROSE[2]) or line(a, x, 17, x - 3, 21, ROSE[2]) for x in (5, 8, 11)]; return inked(a)


def mugs():
    a = Art(44, 30); 
    for x, c, s in ((4, ROSE, 1), (24, ['#8FC7C2', '#5E9A9C', '#C6EAE2'], -1)): a.rect(x, 10, 15, 18, c[0]); a.rect(x, 10, 15, 2, c[2]); a.rect(x, 26, 15, 2, c[1]); hx0 = x - 4 if s == 1 else x + 15; a.rect(hx0, 14, 4, 2, c[1]); a.rect(hx0, 21, 4, 2, c[1]); a.rect(hx0 if s == 1 else hx0 + 2, 14, 2, 9, c[1]); little(a, x + 7, 19, 7, '#FFFFFF'); a.rect(x + 1, 11, 13, 1, CHOCO[0]); [a.px(x + 5 + q * 4 + (y // 2) % 2, y, '#FFFFFF') for q in range(2) for y in range(2, 9)]
    return inked(a)


def photos():
    a = Art(24, 42); a.rect(2, 1, 19, 40, '#FFFFFF'); a.rect(20, 1, 1, 40, '#D8CBD6')
    for k, (b, x) in enumerate((('#8FC7C2', 0), ('#F2A65E', 1), ('#B58FD0', -1))): y = 4 + k * 12; a.rect(4, y, 15, 10, b); disc(a, 9 + x, y + 5, 2.4, '#F7D3B4'); disc(a, 14 - x, y + 5, 2.4, '#C98A5A'); a.rect(7 + x, y + 2, 4, 2, CHOCO[1]); a.rect(12 - x, y + 2, 5, 2, INK); a.rect(6, y + 8, 6, 2, CORAL); a.rect(12, y + 8, 6, 2, Y)
    little(a, 17, 38, 5, ROSE[0]); return inked(a)


def padlock():
    a = Art(28, 36); [disc(a, 13 + 7 * math.cos(q), 11 + 8 * math.sin(q), 1.6, '#C9C2D6') for q in np.arange(math.pi, 2 * math.pi, .12)]; [a.rect(x, 10, 3, 6, '#C9C2D6') for x in (5, 19)]; little(a, 13, 23, 25, '#E0A336'); little(a, 12, 22, 21, '#F6C95C'); disc(a, 13, 21, 2, INK); a.rect(12, 22, 3, 5, INK); a.rect(5, 16, 3, 2, '#FFFFFF'); return inked(a)


def berry():
    a = Art(28, 34); poly(a, [(3, 10), (24, 10), (25, 17), (14, 32), (2, 17)], '#E5484F'); poly(a, [(2, 15), (25, 15), (24, 19), (14, 32), (4, 20)], CHOCO[0]); [a.rect(x, 18, 3, 2 + (x % 4), CHOCO[0]) for x in (6, 14, 20)]; [line(a, x, 19, x + 5, 24, '#FFF1EC') for x in (6, 11, 16)]; [a.px(x, y, YL) for x, y in ((6, 13), (12, 12), (18, 13), (22, 12))]; a.rect(6, 8, 16, 3, LEAF[1]); [poly(a, [(x, 10), (x + 3, 3), (x + 6, 10)], LEAF[k % 2 * 2]) for k, x in enumerate((4, 9, 14, 18))]; a.rect(13, 1, 2, 5, LEAF[1]); return inked(a)


def lamp():
    a = Art(17, 24); a.rect(8, 0, 1, 9, '#E9C8D6'); little(a, 8, 15, 15, YL, None, INK); little(a, 8, 14, 9, '#FFFFFF'); return a


def garland():
    a = Art(38, 22); [a.px(x, 2 + int(6 * math.sin(x / 37 * math.pi)), '#E9C8D6') for x in range(38)]; [little(a, x, y, 9, c, '#FFFFFF', INK) for x, y, c in ((7, 8, ROSE[0]), (19, 13, '#FFF1EC'), (31, 8, CORAL))]; return a


def side():
    def extra(a):
        for y in (34, 162):
            a.rect(2, y, 122, 9, '#FFF1EC'); a.rect(2, y, 122, 1, '#FFFFFF'); a.rect(2, y + 8, 122, 1, '#D9B0C2')
            for x in range(8, 124, 12): little(a, x, y + 4, 5, CHERRY[0])
            for x in range(2, 124): a.px(x, y + 9, '#FFF1EC') if x % 6 < 4 else None
    return sidebar(['#8A3358', '#7A2A4D', '#9A3F66', '#561B38', '#B95C84'], extra=extra, carved=True)


def drawings():
    small, large = (190, 170), (238, 212)
    for t, n in HOURS.items(): yield f'LoveUnder{n}', quilt(t); yield f'LoveEdge{n}', lace(t)
    for k, a in (('Hedge', hedge()), ('HedgeTop', hedge_top()), ('Water', water()), ('Pier', pier()), ('Far', far())): yield from hourly('Love' + k, a, LIT, BY_THE_HEART if k in ('Pier', 'Hedge', 'HedgeTop') else TINTS)
    for k, a in (('Tunnel', tunnel(*small)), ('TunnelLarge', tunnel(*large)), ('Swan', swan()), ('Balloon', balloon()), ('Post', lamppost()), ('Bench', bench()), ('Barrow', barrow()), ('Mailbox', postbox()), ('StageSmall', platform(188)), ('StageMedium', platform(212)), ('StageLarge', platform(252)), ('Shelf', bar())): yield from nightly('Love' + k, a, LIT, BY_THE_HEART)
    for f in range(2): yield f'LoveBulbs{f + 1}', bulbs(*small, f); yield f'LoveBulbsLarge{f + 1}', bulbs(*large, f)
    for f in range(5): yield f'LoveHearts{f + 1}', rising(f)
    yield 'LoveShade', veil(8, 9, '#2A0A22', lambda k: .42 * (1 - k) ** 1.2); yield 'LoveCats', cats(); yield 'LoveLamp', lamp(); yield 'LoveGarland', garland(); yield 'LoveSide', side()
    yield 'LoveBoard', plaque(CHERRY, extra=lambda a: a.rect(0, 13, a.w, 1, '#FFD3E0') or a.rect(0, 3, a.w, 1, '#FFD3E0')); yield 'LoveCounter', counter(CHERRY, extra=lambda a: a.rect(0, 1, a.w, 3, '#FFF1EC') or a.rect(0, 4, a.w, 1, '#D9B0C2')); yield 'LoveAwning', canopy(((ROSE[0], ROSE[2], ROSE[1]), ('#FFF1EC', '#FFFFFF', '#E3C0CE')), ('#FFF1EC', '#FFFFFF'))
    yield 'LoveBox', crate(CHERRY, extra=lambda a: a.rect(43, 1, 12, 24, Y) or a.rect(43, 1, 2, 24, YL) or a.rect(53, 1, 2, 24, YD) or [little(a, x, 16, 9, '#FFD3E0') for x in (24, 74)])
    for k, a in (('Bonbons', bonbons()), ('Vase', vase()), ('Letter', letter()), ('Lolly', lolly()), ('Cupcake', cupcake()), ('Kite', heart_balloon()), ('Mixtape', mixtape()), ('Perfume', perfume()), ('Ring', ring()), ('Bow', bow()), ('Mugs', mugs()), ('Photos', photos()), ('Padlock', padlock()), ('Berry', berry())): yield 'Love' + k, a
