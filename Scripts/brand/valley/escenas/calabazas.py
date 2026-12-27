"""The night the pumpkins wake up: a field under an enormous moon, a crooked
house on its hill, a ghost that is only curious and, below, purple earth where
another one sleeps in its bed with its teddy."""
from .comun import *

PUMP = ['#E8772C', '#C2551F', '#F79A45', '#7E3018', '#FFC07A']
BARK = ['#5B3F5E', '#432C4B', '#775878', '#2C1B36', '#94789A']
VIOLET = ['#5A3A78', '#472C63', '#745094', '#2E1A45', '#9A76BC']
SLIME = ['#8CCB4E', '#66A23A', '#B8E878', '#3F6E2E', '#E0FBAE']
STRAW = ['#E3B04B', '#C08A32', '#F6D077', '#83581F', '#FFE9A6']
GHOST = ['#F3F0FF', '#CFC8EA', '#FFFFFF', '#9A8FC4']
UNDER = {'dia': ['#4B3560', '#3F2B53', '#5C4472', '#2F1F40'], 'tarde': ['#432B55', '#38234A', '#533866', '#2A1838'], 'noche': ['#2C1D45', '#24173A', '#392752', '#190F2B']}
LIT = (YL, '#FFFFFF', '#FFF3C4', Y, *SLIME)
MOONLIT = {'dia': None, 'tarde': ((.88, .74, .82), (8, 0, 16)), 'noche': ((.56, .52, .76), (8, 6, 22))}
# What has a candle inside, or near.
EMBER = {'dia': None, 'tarde': MOONLIT['tarde'], 'noche': ((.82, .60, .66), (6, 2, 18))}



def drop(a, x, y, w, n, c=SLIME, ink=True):
    """Slime on its way down, round at the end."""
    for q in range(n + 1):
        k = 0 if q < n - 2 else 1 if q < n else 2
        if w - 2 * k <= 0: continue
        if ink: a.rect(x + k - 1, y + q, w - 2 * k + 2, 1, INK)
        a.rect(x + k, y + q, w - 2 * k, 1, c[0]); a.px(x + k, y + q, c[2] if q < n - 1 else c[0]); a.px(x + w - k - 1, y + q, c[1])
    if ink: a.rect(x + 3, y + n + 1, max(1, w - 6), 1, INK)
    if w > 5: a.rect(x + 2, y + n - 5, 1, 2, c[4])


# ---------------------------------------------------------------- the pumpkins
def pumpkin(a, cx, cy, rx, ry, face=None, c=PUMP, glow=True):
    """Ribs, a crooked stalk and, some nights, a face."""
    oval(a, cx, cy, rx + 1, ry + 1, INK)
    for y in range(-int(ry) - 1, int(ry) + 2):
        for x in range(-int(rx) - 1, int(rx) + 2):
            if (x / rx) ** 2 + (y / ry) ** 2 > 1: continue
            u = math.asin(max(-1, min(1, x / max(1, rx * math.sqrt(max(.02, 1 - (y / ry) ** 2)))))) / (math.pi / 2); k = (u * 2.5 + 2.5) % 1; f = c[0]
            if k < .12 or k > .93: f = c[1]
            elif k < .4 and y < ry * .3: f = c[2]
            if y > ry * .55 or u > .72: f = mix(f, c[1], .55)
            if k < .3 and -ry * .75 < y < -ry * .35 and u < 0: f = c[4]
            a.px(cx + x, cy + y, f)
    top = cy - ry; a.rect(cx - 2, top - 5, 5, 7, INK); a.rect(cx - 1, top - 4, 3, 6, SLIME[1]); a.rect(cx - 1, top - 4, 1, 6, SLIME[0]); a.rect(cx + 1, top - 6, 4, 3, INK); a.rect(cx + 1, top - 5, 3, 1, SLIME[1])
    if face is None: return
    in_, out = (YL, Y) if glow else ('#4A1C14', '#4A1C14'); s = rx / 16
    def cut(points): poly(a, [(cx + (x + (.8 if x < 0 else -.8)) * s * 1.12, cy + y * s * 1.12 - .5) for x, y in points], c[3]); poly(a, [(cx + x * s, cy + y * s) for x, y in points], lambda x, y: in_ if (y - cy) < 5 * s else out)
    if face == 0: cut([(-10, -1), (-6, -8), (-2, -1)]); cut([(2, -1), (6, -8), (10, -1)]); cut([(-11, 3), (-6, 5), (-4, 3), (-1, 6), (2, 3), (5, 5), (11, 3), (7, 10), (3, 9), (0, 12), (-3, 9), (-7, 10)])
    elif face == 1: [oval(a, cx + x * s, cy - 3 * s, 3.4 * s, 4 * s, c[3]) or oval(a, cx + x * s, cy - 3 * s, 2.6 * s, 3.2 * s, in_) for x in (-6, 6)]; cut([(-8, 4), (8, 4), (5, 10), (1, 10), (1, 7), (-1, 7), (-1, 10), (-5, 10)])
    else: cut([(-11, -5), (-3, -2), (-9, 1)]); cut([(11, -5), (3, -2), (9, 1)]); cut([(-9, 5), (-6, 8), (-3, 5), (0, 8), (3, 5), (6, 8), (9, 5), (6, 11), (-6, 11)])


def lantern(face, rx=18, ry=14, glow=True): a = Art(rx * 2 + 6, ry * 2 + 12); pumpkin(a, rx + 2, ry + 9, rx, ry, face, glow=glow); return cropped(a)


def heap():
    a = Art(104, 60); pumpkin(a, 22, 42, 18, 14); pumpkin(a, 82, 44, 17, 12); pumpkin(a, 52, 38, 23, 18, 0); pumpkin(a, 30, 52, 8, 6); pumpkin(a, 78, 54, 6, 5); return cropped(a)


# ---------------------------------------------------------------- the field
def field():
    a = Tile(TILE_W, 64, '#6E5A4C'); r = random.Random(9); c = ('#7F6A52', '#5D4A44', '#94805C', '#4A3A3C'); y = 0
    for k, n in enumerate((4, 5, 7, 9, 12, 14, 13)):
        t = c[0] if k % 2 else '#75614E'
        for x in range(TILE_W): d = int(1.6 * math.sin(2 * math.pi * (3 + k) * x / TILE_W + k * 2)); a.rect(x, y + d, 1, n, t); a.px(x, y + d, c[2]); a.px(x, y + d + n - 1, c[1]); a.px(x, y + d + n - 2, c[1])
        y += n
    for _ in range(56): x, y = r.randrange(TILE_W), r.randrange(3, 62); q = r.choice((PUMP[0], PUMP[2], STRAW[0], '#A6443A')); a.rect(x, y, 3, 1, q); a.rect(x + 1, y - 1, 1, 3, q)
    for _ in range(26):
        x, y = r.randrange(TILE_W), r.randrange(6, 60); s = 1
        for q in range(12): a.px(x + q, y + round(1.5 * math.sin(q * .8)), SLIME[1] if q % 5 else SLIME[0])
    return a


def rows_():
    """The end of the field: crooked fence and little pumpkins."""
    a = Art(TILE_W, 44); r = random.Random(31)
    for x in range(TILE_W): t = int(30 + 2 * math.sin(2 * math.pi * 3 * x / TILE_W)); a.rect(x, t, 1, 44 - t, '#6B5A4C'); a.px(x, t, '#93805E')
    for x in range(2, TILE_W, 17):
        n = r.randrange(22, 31); lean = r.randrange(-2, 3)
        for y in range(n): dx = round(lean * y / n); a.rect(x + dx, 40 - y, 6, 1, INK); a.rect(x + dx + 1, 40 - y, 4, 1, BARK[0]); a.px(x + dx + 1, 40 - y, BARK[2]); a.px(x + dx + 4, 40 - y, BARK[1])
        a.rect(x + lean + 1, 39 - n, 4, 1, INK); a.rect(x + lean + 2, 38 - n, 2, 1, INK)
    for y, d in ((18, 1), (29, -1)):
        for x in range(TILE_W): t = y + round(d * 1.4 * math.sin(2 * math.pi * 2 * x / TILE_W)); a.rect(x, t, 1, 4, INK); a.rect(x, t + 1, 1, 2, BARK[0]); a.px(x, t + 1, BARK[2])
    for x, y, s in ((24, 38, 6), (62, 37, 8), (77, 40, 5), (118, 38, 7), (171, 37, 8), (190, 40, 5), (232, 38, 6)): pumpkin(a, x, y, s, s - 2)
    return a


def moon():
    """As big as the smallest of the clouds is small."""
    a = Art(150, 150); m = 75; c = ('#FFD98A', '#F9BE62', '#FFECB8', '#EBA24A')
    for y in range(150):
        for x in range(150):
            d = math.hypot(x + .5 - m, y + .5 - m)
            if d < 73: k = math.hypot(x - m + 14, y - m + 14); a.px(x, y, c[0] if k < 66 or (k < 72 and (x + y) % 2) else c[1])
    for x, y, r in ((48, 44, 13), (92, 36, 8), (104, 82, 16), (60, 98, 10), (36, 80, 6), (82, 64, 5), (76, 124, 7), (116, 52, 5)): disc(a, x, y, r, c[1]); disc(a, x + 1, y + 1, r - 1.5, c[3]); disc(a, x + 2, y + 2, r - 2.5, c[1])
    [a.rect(x, y, w, 1, c[2]) for x, y, w in ((40, 22, 20), (30, 30, 12), (22, 44, 8), (66, 16, 14), (18, 56, 6))]; return a


def house():
    """Every wall leans towards a different friend."""
    a = Art(128, 128); w = ('#4A3560', '#3A284F', '#5E4778', '#291A3A'); f = ('#2F2147', '#241737', '#46315F')
    poly(a, [(0, 128), (10, 112), (40, 100), (84, 98), (112, 108), (128, 128)], '#4E3D70'); poly(a, [(10, 112), (40, 100), (84, 98), (112, 108), (84, 101), (40, 103)], '#74609A')
    def wall(p, c): poly(a, p, c)
    wall([(38, 104), (34, 58), (76, 54), (78, 103)], w[0]); wall([(66, 104), (66, 56), (76, 54), (78, 103)], w[1]); wall([(76, 104), (78, 66), (104, 68), (100, 105)], w[0]); wall([(94, 104), (96, 67), (104, 68), (100, 105)], w[1]); wall([(20, 106), (22, 74), (38, 72), (40, 105)], w[1])
    wall([(46, 58), (43, 30), (62, 28), (64, 56)], w[0]); wall([(56, 57), (56, 29), (62, 28), (64, 56)], w[1])
    for y in range(34, 104, 6): [a.px(x, y, w[1]) for x in range(20, 104) if a.a[y, x, 3] and x % 9 < 6]
    poly(a, [(28, 60), (38, 40), (74, 36), (84, 56)], f[0]); poly(a, [(28, 60), (38, 40), (74, 36), (75, 38), (39, 42), (31, 60)], f[2]); poly(a, [(38, 33), (57, 2), (68, 30)], f[0]); poly(a, [(38, 33), (57, 2), (58, 4), (43, 33)], f[2]); poly(a, [(72, 69), (94, 44), (110, 70)], f[0]); poly(a, [(72, 69), (94, 44), (95, 46), (77, 69)], f[2]); poly(a, [(15, 77), (30, 60), (42, 73)], f[0]); poly(a, [(15, 77), (30, 60), (31, 62), (20, 77)], f[2])
    a.rect(80, 34, 8, 18, w[1]); a.rect(79, 32, 10, 3, w[2]); line(a, 57, 2, 57, -3, f[2])
    for x, y, u, v in ((48, 36, 8, 10), (42, 66, 9, 11), (58, 65, 9, 11), (85, 76, 9, 10), (27, 82, 6, 9)): a.rect(x - 1, y - 1, u + 2, v + 2, w[3]); a.rect(x, y, u, v, YL); a.rect(x, y + v // 2, u, v - v // 2, Y); a.rect(x + u // 2, y, 1, v, w[3]); a.rect(x, y + v // 2 - 1, u, 1, w[3])
    a.rect(51, 84, 13, 19, w[3]); a.rect(52, 85, 11, 18, '#6E2F3E'); a.rect(52, 85, 1, 18, '#96465A'); a.rect(60, 94, 2, 2, Y); poly(a, [(49, 106), (66, 106), (72, 116), (44, 118)], '#9A86B8'); poly(a, [(47, 112), (69, 111), (72, 116), (44, 118)], '#7E6A9E')
    for x, n in ((8, 15), (112, 17), (118, 13)): line(a, x, 114, x, 114 - n, '#241737'); line(a, x, 114 - n + 6, x - 4, 114 - n + 2, '#241737'); line(a, x, 114 - n + 9, x + 4, 114 - n + 5, '#241737')
    a.a[126:] = np.where(a.a[126:, :, 3:] > 0, a.a[126:], 0); return a


def hills():
    a = Art(TILE_W, 128); r = random.Random(3)
    for x in range(TILE_W):
        t = int(12 + 7 * math.sin(2 * math.pi * x / TILE_W + 2) + 3 * math.sin(2 * math.pi * 4 * x / TILE_W)); a.rect(x, t, 1, 128 - t, '#4E3D70'); a.px(x, t, '#8A74AE'); a.px(x, t + 1, '#74609A')
        t = int(44 + 6 * math.sin(2 * math.pi * 2 * x / TILE_W + 1) + 2 * math.sin(2 * math.pi * 7 * x / TILE_W)); a.rect(x, t, 1, 128 - t, '#3E3060'); a.px(x, t, '#5E4C86')
    for x, y in ((18, 13), (96, 5), (150, 10), (214, 20)): h = r.randrange(12, 18); line(a, x, y + 6, x, y + 6 - h, '#352650', 2); line(a, x, y - 1, x - 5, y - 7, '#352650'); line(a, x + 1, y + 1, x + 7, y - 5, '#352650'); line(a, x, y - 4, x + 4, y - 10, '#352650')
    for x, y in ((62, 50), (180, 42), (130, 52), (236, 47)): a.rect(x, y - 6, 7, 12, '#5E4C86'); a.rect(x + 1, y - 7, 5, 1, '#5E4C86'); a.rect(x + 5, y - 5, 2, 11, '#4E3D70')
    return a


def glints(a):
    """The candle inside, when it leans: only what it lights."""
    o = Art(a.w, a.h); warm = (hx(YL), hx(Y))
    for y in range(a.h):
        for x in range(a.w):
            c = tuple(int(v) for v in a.a[y, x, :3])
            if a.a[y, x, 3] and c in warm: o.px(x, y, '#FFFFFF' if c == warm[0] else YL)
    return o


def tree():
    """It waves at whoever passes."""
    a = Art(108, 140); c = BARK
    def limb(points, w0, w1):
        n = len(points) - 1
        for k, ((x0, y0), (x1, y1)) in enumerate(zip(points, points[1:])):
            for q in range(26): t = q / 25; w = w0 + (w1 - w0) * (k + t) / n; disc(a, x0 + (x1 - x0) * t, y0 + (y1 - y0) * t, w, c[0])
    limb([(50, 138), (46, 112), (52, 88), (47, 66), (54, 46)], 11, 6); limb([(54, 50), (66, 34), (64, 18), (76, 4)], 5, 1); limb([(48, 66), (30, 54), (24, 36), (8, 28)], 5, 1); limb([(52, 82), (72, 70), (88, 70), (102, 56)], 5, 1); limb([(54, 46), (44, 28), (46, 10)], 4, 1); limb([(30, 54), (14, 58), (4, 52)], 2.6, .8); limb([(24, 36), (28, 22), (22, 10)], 2.4, .8); limb([(88, 70), (94, 82), (104, 84)], 2.2, .8); limb([(66, 34), (82, 30), (92, 18)], 2.6, .8); limb([(40, 136), (26, 138)], 5, 1.5); limb([(58, 136), (76, 138)], 5, 1.5)
    solid = a.a[..., 3] > 0
    for y in range(140):
        xs = np.where(solid[y])[0]
        for x in xs:
            if x and not solid[y, x - 1]: a.px(x, y, c[4]); a.px(x + 1, y, c[2]) if x + 1 < 108 and solid[y, x + 1] else None
            elif x + 1 < 108 and not solid[y, x + 1]: a.px(x, y, c[1])
    [a.rect(x, y, 1, n, c[1]) for x, y, n in ((46, 96, 12), (52, 104, 16), (44, 118, 12), (50, 74, 9), (55, 122, 9))]
    for x in (42, 53): oval(a, x, 100, 3, 4, c[3]); a.px(x - 1, 99, STRAW[2])
    oval(a, 48, 113, 5, 4, c[3]); a.outline(INK)
    for x, y in ((7, 60), (100, 90), (92, 27)): a.rect(x, y - 6, 1, 6, '#CFC8EA'); disc(a, x, y + 1, 2, INK); a.px(x, y + 1, '#FFFFFF')
    return a


# ---------------------------------------------------------------- who is about
def ghost(f):
    """A curious one. It means no harm."""
    a = Art(44, 50); sway = (0, 1, 0, -1)[f]; c = GHOST
    oval(a, 21, 18, 15, 16, c[0]); poly(a, [(6, 18), (36, 18), (37, 38), (5, 38)], c[0])
    for k, x in enumerate((9, 17, 25, 33)): disc(a, x + sway * (1 if k % 2 else -1) * .8, 39 + (k + f) % 2 * 2, 4.4, c[0])
    for y in range(4, 46):
        xs = np.where(a.a[y, :, 3])[0]
        if len(xs): a.rect(xs[-1] - 4, y, 5, 1, c[1]); a.rect(xs[0], y, 2, 1, c[2])
    oval(a, 3 + 2, 25 + sway, 4, 3, c[0]); oval(a, 39, 23 - sway, 4, 3, c[0]); oval(a, 15, 16, 2.6, 4, INK); oval(a, 27, 16, 2.6, 4, INK); a.rect(14, 13, 2, 2, '#FFFFFF'); a.rect(26, 13, 2, 2, '#FFFFFF'); oval(a, 21, 24, 2.6, 2.6, '#6E4C8C'); [a.rect(x, 21, 4, 2, '#F5B0D0') for x in (8, 30)]; return grow(a).outline(INK)


def bat(f):
    a = Art(30, 18); c = '#3A2852'; oval(a, 15, 9, 3, 4, c); a.rect(12, 4, 2, 2, c); a.rect(17, 4, 2, 2, c)
    if f == 0: poly(a, [(13, 8), (2, 2), (0, 9), (4, 8), (6, 11), (9, 9), (12, 12)], c); poly(a, [(17, 8), (28, 2), (30, 9), (26, 8), (24, 11), (21, 9), (18, 12)], c)
    else: poly(a, [(13, 8), (4, 11), (3, 17), (7, 14), (9, 16), (12, 12)], c); poly(a, [(17, 8), (26, 11), (27, 17), (23, 14), (21, 16), (18, 12)], c)
    a.px(14, 8, Y); a.px(16, 8, Y); return a


# ---------------------------------------------------------------- in the field
def scarecrow():
    a = Art(72, 88); a.rect(34, 24, 5, 62, BARK[0]); a.rect(34, 24, 1, 62, BARK[2]); a.rect(6, 38, 60, 4, BARK[0]); a.rect(6, 38, 60, 1, BARK[2]); c = ('#4E7FA8', '#3A6288', '#74A5C8')
    poly(a, [(22, 34), (50, 34), (54, 64), (18, 64)], c[0]); poly(a, [(42, 34), (50, 34), (54, 64), (46, 64)], c[1]); poly(a, [(10, 35), (24, 33), (24, 46), (10, 46)], c[0]); poly(a, [(48, 33), (62, 35), (62, 46), (48, 46)], c[1]); [a.rect(x, 34 + q, 2, 30 - q, c[2]) for q, x in ((0, 28), (0, 36))]; a.rect(26, 50, 9, 8, CORAL); a.rect(26, 50, 9, 1, '#FFB0A0')
    for x, y in ((6, 38), (4, 42), (7, 45), (64, 38), (67, 42), (63, 45)): line(a, 10 if x < 30 else 61, 40, x, y, STRAW[0], 2)
    for x in range(20, 54, 4): line(a, x, 63, x + (x % 3) - 1, 69, STRAW[0 if x % 8 else 1], 2)
    pumpkin(a, 36, 22, 14, 11, 1); poly(a, [(22, 13), (51, 11), (46, 8), (42, -2), (31, 0), (28, 10)], VIOLET[0]); a.rect(20, 11, 33, 4, INK); a.rect(21, 12, 31, 2, VIOLET[2]); a.rect(28, 7, 17, 3, Y); return inked(a)


def cauldron():
    a = Art(66, 58); c = ('#4A4460', '#332E48', '#6C6688'); [line(a, x, 44, x + d, 54, c[1], 4) for x, d in ((16, -4), (45, 4))]; oval(a, 32, 32, 26, 19, c[0]); oval(a, 38, 36, 18, 14, c[1]); oval(a, 18, 28, 5, 8, c[2]); oval(a, 32, 16, 25, 6, INK); oval(a, 32, 16, 23, 5, c[2]); oval(a, 32, 16, 20, 4, SLIME[1]); oval(a, 30, 15, 16, 3, SLIME[0]); [disc(a, x, y, r, SLIME[0]) or a.px(x - 1, y - 1, SLIME[4]) for x, y, r in ((24, 11, 4), (38, 12, 3), (31, 6, 2.4), (43, 6, 1.6), (22, 3, 1.4))]; [a.rect(x, 18, 4, n, SLIME[0]) for x, n in ((14, 9), (46, 6), (36, 4))]; a.rect(8, 50, 48, 3, '#6A3A2C'); [a.rect(x, 48, 7, 5, q) for x, q in ((14, '#8A4C34'), (26, '#6A3A2C'), (38, '#8A4C34'))]; [poly(a, [(x, 50), (x + 3, 42), (x + 6, 50)], CORAL) or a.rect(x + 2, 46, 2, 4, Y) for x in (18, 29, 40)]; return inked(a)


def stones():
    """They only say what whoever is under them liked to eat."""
    a = Art(84, 46); c = ('#9A93B4', '#736C92', '#BDB7D2')
    for x, w, h, lean in ((4, 26, 34, 2), (50, 24, 28, -3)):
        for y in range(h):
            dx = round(lean * (h - y) / h); k = 0 if y > 9 else int(w / 2 - math.sqrt(max(0, (w / 2) ** 2 - ((9 - y) * w / 18) ** 2)))
            a.rect(x + dx + k, 44 - h + y, w - 2 * k, 1, c[0]); a.rect(x + dx + k, 44 - h + y, 2, 1, c[2]); a.rect(x + dx + w - k - 4, 44 - h + y, 4, 1, c[1])
    a.rect(13, 20, 11, 3, c[1]); a.rect(11, 25, 15, 2, c[1]); a.rect(13, 29, 11, 2, c[1]); disc(a, 61, 27, 4, c[1]); a.rect(59, 31, 5, 3, c[1]); a.rect(59, 26, 2, 2, c[2]); a.rect(63, 26, 2, 2, c[2])
    for x in range(0, 82, 3): a.rect(x, 43 - (x * 7) % 4, 3, 3 + (x * 7) % 4, SLIME[1 if x % 2 else 3])
    return inked(a)


def bales(w):
    """Straw, tied in two, with room for a television."""
    a = Art(w, 26); a.rect(0, 0, w, 25, INK); a.rect(1, 1, w - 2, 23, STRAW[0]); r = random.Random(w)
    for _ in range(w * 2): x, y = r.randrange(1, w - 9), r.randrange(1, 23); a.rect(x, y, r.randrange(3, 8), 1, STRAW[r.choice((1, 1, 2, 2, 3))])
    a.rect(1, 1, w - 2, 1, STRAW[4]); a.rect(1, 22, w - 2, 2, STRAW[1]); m = w // 2; a.rect(m - 1, 0, 3, 25, INK); a.rect(m + 2, 1, 1, 23, STRAW[4])
    for x in (w // 8, w * 3 // 8, w * 5 // 8, w * 7 // 8): a.rect(x, 1, 2, 23, '#A4483C'); a.px(x, 1, '#D8705C')
    for x in range(3, w - 4, 7): a.rect(x, 24, 1 + x % 3, 2, STRAW[1])
    return a


# ---------------------------------------------------------------- below
def earth(t):
    """Roots, bones and somebody's eyes."""
    c = UNDER[t]; a = strata([c[0], c[1], c[2], c[3]], 41); r = random.Random(12)
    for x, y in ((40, 40), (170, 96), (96, 170), (214, 214), (24, 206)):
        s = r.choice((1, -1)); line(a, x, y, x + 14, y + 7 * s, c[2], 2); [disc(a, x + u, y + v, 1.6, c[2]) for u, v in ((-1, -1), (0, 2), (15, 7 * s - 1), (14, 7 * s + 2))]
    for x, y in ((120, 60), (60, 128), (226, 150), (150, 232)): disc(a, x, y, 5, c[2]); a.rect(x - 3, y + 4, 7, 4, c[2]); a.rect(x - 3, y - 1, 2, 3, c[3]); a.rect(x + 2, y - 1, 2, 3, c[3]); [a.px(x + q, y + 7, c[3]) for q in (-1, 1)]
    for x, y in ((76, 86), (196, 30), (12, 140), (130, 196)): a.rect(x, y, 2, 2, mix(c[2], SLIME[2], .45)); a.rect(x + 5, y, 2, 2, mix(c[2], SLIME[2], .45))
    return a


def rim(t):
    """The field cut open, with slime that has found the way down."""
    tone = lambda c: '#%02x%02x%02x' % tuple(int(v) for v in at(Art(1, 1, c), t, tints=MOONLIT).a[0, 0, :3])
    a = border([tone('#75614E'), tone('#94805C'), tone('#4A3A3C')], earth(t), turf, 6)
    for x, w, n in ((18, 7, 15), (27, 4, 9), (92, 8, 17), (103, 4, 10), (150, 5, 11), (196, 8, 15), (207, 5, 20), (240, 4, 9)):
        top = int(turf(x)) + 1; drop(a, x, top, w, n); [a.rect(x - d, top - 1 + (d > 3), w + 2 * d, 1, SLIME[0]) for d in (3, 5)]; a.rect(x - 2, top - 2, w + 4, 1, SLIME[2])  # it shines in the dark
    return a


def den():
    """Asleep, with the light on just in case."""
    a = Art(160, 104); w = BARK
    a.rect(16, 30, 8, 66, INK); a.rect(17, 31, 6, 64, w[0]); a.rect(17, 31, 1, 64, w[2]); a.rect(128, 52, 8, 44, INK); a.rect(129, 53, 6, 42, w[0]); a.rect(129, 53, 1, 42, w[2]); [disc(a, x, y, 4, INK) or disc(a, x, y, 3, Y) for x, y in ((20, 28), (132, 50))]; a.rect(22, 44, 8, 34, INK); a.rect(23, 45, 6, 32, w[1])
    a.rect(20, 74, 112, 14, INK); a.rect(21, 75, 110, 12, w[0]); a.rect(21, 75, 110, 2, w[2])
    oval(a, 45, 62, 21, 12, INK); oval(a, 45, 62, 20, 11, '#EFEAFF'); oval(a, 45, 66, 18, 6, '#CFC8EA')
    oval(a, 54, 52, 17, 16, INK); oval(a, 54, 52, 16, 15, GHOST[0]); oval(a, 58, 57, 12, 10, GHOST[1]); oval(a, 53, 51, 14, 13, GHOST[0]); [a.rect(x, 53, 6, 1, INK) or a.px(x - 1, 52, INK) or a.px(x + 6, 52, INK) for x in (45, 57)]; oval(a, 54, 60, 2.4, 2, '#6E4C8C'); [a.rect(x, 57, 4, 2, '#F5B0D0') for x in (41, 63)]
    poly(a, [(38, 44), (45, 24), (62, 17), (79, 26), (80, 32), (70, 31), (71, 40)], INK); poly(a, [(40, 43), (47, 25), (62, 19), (77, 27), (77, 30), (67, 28), (69, 39)], VIOLET[0]); poly(a, [(40, 43), (47, 25), (56, 22), (50, 41)], VIOLET[2]); poly(a, [(38, 45), (70, 38), (71, 43), (39, 49)], INK); poly(a, [(39, 45), (69, 39), (70, 42), (40, 48)], VIOLET[4]); disc(a, 80, 33, 5, INK); disc(a, 80, 33, 4, '#FFFFFF')
    poly(a, [(62, 58), (126, 60), (134, 84), (60, 84)], INK); poly(a, [(64, 60), (124, 62), (132, 83), (62, 83)], VIOLET[0]); [poly(a, [(x, 61), (x + 9, 61), (x + 11, 83), (x, 83)], VIOLET[2]) for x in (70, 92, 114)]; a.rect(62, 58, 66, 6, INK); a.rect(63, 59, 64, 4, '#EFEAFF')
    [disc(a, x, y, 2.4, STRAW[2]) for x, y in ((86, 72), (108, 76), (128, 78))]
    oval(a, 86, 50, 9, 8, INK); oval(a, 86, 50, 8, 7, '#C98A5A'); [disc(a, x, 43, 3.4, INK) or disc(a, x, 43, 2.4, '#C98A5A') for x in (80, 92)]; oval(a, 86, 53, 4, 3, '#F0CBA0'); a.rect(85, 51, 2, 2, INK); a.px(82, 49, INK); a.px(89, 49, INK); oval(a, 88, 60, 9, 4, GHOST[0])
    a.rect(24, 88, 8, 8, INK); a.rect(120, 88, 8, 8, INK); pumpkin(a, 148, 86, 11, 9, 1); return cropped(a)


# ---------------------------------------------------------------- on the shelves
def candies():
    a = Art(34, 36); c = PUMP; oval(a, 16, 25, 14, 9, c[1]); a.rect(2, 16, 29, 10, c[0]); oval(a, 16, 24, 14, 9, c[0]); [a.rect(x, 17, 1, 15, c[1]) for x in (9, 23)]; a.rect(2, 16, 29, 2, c[2]); [a.rect(3 + round(13 - 13 * math.cos(q)), 16 - round(14 * math.sin(q)), 2, 2, '#4A4460') for q in np.arange(0, math.pi, .09)]; [a.rect(x, y, 5, 4, q) for x, y, q in ((6, 12, '#8FC4F2'), (12, 10, CORAL), (18, 12, SLIME[0]), (24, 13, '#F29BB8'))]; poly(a, [(9, 24), (11, 20), (14, 24)], '#4A1C14'); poly(a, [(18, 24), (21, 20), (23, 24)], '#4A1C14'); poly(a, [(9, 26), (23, 26), (19, 31), (13, 31)], '#4A1C14'); a.rect(15, 26, 3, 2, c[0]); return inked(a)


def witch_hat():
    a = Art(44, 36); poly(a, [(8, 28), (17, 14), (15, 4), (27, 1), (26, 12), (33, 28)], VIOLET[0]); poly(a, [(8, 28), (17, 14), (15, 4), (20, 3), (20, 14), (15, 28)], VIOLET[2]); poly(a, [(15, 4), (27, 1), (29, 7), (22, 5)], VIOLET[1]); oval(a, 21, 29, 20, 4, VIOLET[1]); oval(a, 21, 28, 19, 3, VIOLET[0]); a.rect(10, 22, 23, 5, SLIME[0]); a.rect(18, 21, 7, 7, Y); a.rect(20, 23, 3, 3, VIOLET[1]); return inked(a)


def broom():
    a = Art(22, 44); line(a, 9, 0, 11, 26, BARK[2], 3); line(a, 9, 0, 11, 26, BARK[4]); poly(a, [(8, 24), (15, 24), (20, 41), (2, 41)], STRAW[0]); [line(a, 11 + (x - 11) * .35, 26, x, 41, STRAW[1 if x % 4 else 3]) for x in range(3, 20, 3)]; a.rect(7, 25, 10, 3, CORAL); a.rect(7, 25, 10, 1, '#FFB0A0'); return inked(a)


def candles():
    a = Art(36, 34)
    for x, h, w in ((3, 14, 7), (13, 20, 8), (24, 11, 7)):
        a.rect(x, 30 - h, w, h, '#F3E9FF'); a.rect(x + w - 2, 30 - h, 2, h, '#CFC0E6'); a.rect(x + 1, 30 - h, 2, h // 2, '#FFFFFF'); a.rect(x + w // 2, 28 - h, 1, 2, INK); m = x + w // 2; poly(a, [(m + .5, 19 - h), (m + 3.5, 26 - h), (m + .5, 28 - h), (m - 2.5, 26 - h)], Y); a.rect(m, 24 - h, 2, 3, '#FFFFFF')
    a.rect(1, 29, 32, 3, BARK[1]); a.rect(1, 29, 32, 1, BARK[4]); return inked(a)


def spider():
    a = Art(38, 40); a.rect(18, 0, 1, 16, '#CFC8EA')
    for s in (-1, 1):
        for q in range(4): x1, y1 = 18 + s * 12, 18 + q * 4; line(a, 18, 26, x1, y1 - 2, '#3A2852', 2); line(a, x1, y1 - 2, 18 + s * 16, y1 + 6, '#3A2852', 2)
    disc(a, 18, 25, 8, '#5A3A78'); disc(a, 16, 22, 4, '#7E58A0'); disc(a, 15, 27, 2.6, '#FFFFFF'); disc(a, 21, 27, 2.6, '#FFFFFF'); a.rect(15, 27, 2, 2, INK); a.rect(20, 27, 2, 2, INK); a.rect(16, 31, 5, 1, '#F5B0D0'); return inked(a)


def potion(c):
    a = Art(26, 34); a.rect(9, 0, 7, 5, '#A66A40'); a.rect(10, 5, 5, 8, '#D8F0F6'); disc(a, 12, 22, 10, '#D8F0F6'); [a.rect(12 - k, y, 2 * k + 1, 1, c[0]) for y in range(20, 32) for k in [int(math.sqrt(max(0, 81 - (y - 22) ** 2)))]]; a.rect(4, 20, 17, 1, c[2]); [disc(a, x, y, r, c[2]) for x, y, r in ((9, 25, 1.5), (15, 23, 1), (13, 28, 1))]; a.rect(6, 15, 2, 4, '#FFFFFF'); a.rect(8, 12, 9, 2, CORAL); return inked(a)


def skull():
    a = Art(32, 32); c = CREAM; oval(a, 15, 13, 13, 12, c); a.rect(7, 21, 17, 8, c); oval(a, 19, 15, 9, 10, '#E8DBBE'); oval(a, 13, 12, 10, 10, c); [oval(a, x, 14, 3.4, 4, INK) for x in (9, 21)]; poly(a, [(15, 18), (18, 22), (12, 22)], INK); [a.rect(x, 25, 1, 4, '#8A7A70') for x in (11, 15, 19)]; a.rect(8, 13, 2, 2, SLIME[0]); a.rect(20, 13, 2, 2, SLIME[0]); a.rect(20, 1, 6, 5, SLIME[0]); a.rect(22, 0, 3, 7, SLIME[1]); return inked(a)


def cat():
    """A black one. It brings good luck."""
    a = Art(34, 38); c = ('#3E3358', '#2C2342', '#5C4F7C'); oval(a, 16, 27, 11, 9, c[0]); oval(a, 15, 14, 11, 9, c[0]); poly(a, [(5, 11), (5, 1), (13, 7)], c[0]); poly(a, [(25, 11), (25, 1), (17, 7)], c[0]); a.rect(7, 5, 2, 3, '#F5B0D0'); a.rect(22, 5, 2, 3, '#F5B0D0'); [oval(a, x, 14, 3, 3, SLIME[2]) or a.rect(x, 12, 1, 5, INK) for x in (10, 20)]; a.rect(14, 18, 3, 2, '#F5B0D0'); line(a, 26, 32, 31, 24, c[0], 3); line(a, 31, 24, 28, 18, c[0], 3); a.rect(9, 23, 14, 3, PUMP[0]); disc(a, 16, 27, 2, Y); a.rect(8, 10, 3, 1, c[2]); [a.rect(x, 34, 6, 3, c[2]) for x in (8, 17)]; return inked(a)


def lolly():
    a = Art(28, 42); a.rect(12, 24, 3, 17, '#FFFFFF'); disc(a, 13, 13, 12, VIOLET[0])
    for y in range(-12, 13):
        for x in range(-12, 13):
            d = math.hypot(x, y)
            if d <= 12.2 and (d / 3.4 + math.atan2(y, x) / (2 * math.pi)) % 1 < .5: a.px(13 + x, 13 + y, SLIME[2])
    a.rect(7, 5, 4, 2, '#FFFFFF'); poly(a, [(6, 29), (13, 26), (13, 32)], PUMP[0]); poly(a, [(20, 29), (14, 26), (14, 32)], PUMP[0]); return inked(a)


def book():
    a = Art(38, 32); a.rect(1, 4, 34, 24, VIOLET[1]); a.rect(1, 4, 34, 2, VIOLET[4]); a.rect(3, 26, 31, 4, CREAM); a.rect(3, 27, 31, 1, '#D8C7A6'); a.rect(1, 28, 34, 2, VIOLET[3]); a.rect(4, 7, 28, 18, VIOLET[0]); disc(a, 18, 16, 6, STRAW[0]); disc(a, 18, 16, 4, '#FFFFFF'); disc(a, 18, 16, 2, SLIME[1]); a.rect(18, 15, 1, 3, INK); [a.rect(x, y, 4, 4, STRAW[0]) for x, y in ((1, 4), (31, 4), (1, 23), (31, 23))]; return inked(a)


def owl():
    a = Art(28, 36); c = ('#A9774E', '#80563A', '#D3A273'); oval(a, 13, 19, 12, 15, c[0]); poly(a, [(2, 9), (2, 0), (10, 6)], c[0]); poly(a, [(24, 9), (24, 0), (16, 6)], c[0]); oval(a, 13, 25, 8, 9, c[2]); [a.rect(x, y, 3, 1, c[1]) for x, y in ((9, 22), (14, 22), (11, 25), (16, 25), (9, 28), (14, 28))]; [disc(a, x, 13, 5, '#FFFFFF') or disc(a, x, 13, 3, Y) or disc(a, x, 13, 1.6, INK) for x in (8, 18)]; poly(a, [(11, 15), (16, 15), (13.5, 20)], PUMP[0]); [a.rect(x, 33, 4, 2, PUMP[0]) for x in (8, 15)]; line(a, 1, 17, 3, 28, c[1], 2); line(a, 23, 17, 22, 28, c[1], 2); return inked(a)


def web():
    a = Art(36, 34)
    for q in range(6): an = q * math.pi / 10; line(a, 1, 1, 1 + 34 * math.cos(an), 1 + 32 * math.sin(an), '#CFC8EA')
    for R in (10, 18, 26):
        for q in range(5):
            u, v = q * math.pi / 10, (q + 1) * math.pi / 10; line(a, 1 + R * 1.2 * math.cos(u), 1 + R * math.sin(u), 1 + R * 1.05 * math.cos((u + v) / 2), 1 + R * .88 * math.sin((u + v) / 2), '#CFC8EA'); line(a, 1 + R * 1.05 * math.cos((u + v) / 2), 1 + R * .88 * math.sin((u + v) / 2), 1 + R * 1.2 * math.cos(v), 1 + R * math.sin(v), '#CFC8EA')
    a.rect(24, 13, 1, 8, '#CFC8EA'); disc(a, 24, 23, 3.4, INK); disc(a, 24, 23, 2.4, '#5A3A78'); a.px(23, 23, '#FFFFFF'); a.px(25, 23, '#FFFFFF'); return a


def garland():
    """Three little ones, out to dry."""
    a = Art(38, 24); [a.px(x, 2 + int(5 * math.sin(x / 37 * math.pi)), '#CFC8EA') for x in range(38)]
    for x, y in ((2, 4), (14, 9), (26, 4)):
        a.rect(x + 1, y, 8, 12, INK); a.rect(x, y + 2, 10, 9, INK); a.rect(x + 2, y + 1, 6, 9, GHOST[0]); a.rect(x + 1, y + 3, 8, 7, GHOST[0]); [a.rect(x + q, y + 10, 2, 1, GHOST[0]) for q in (1, 4, 7)]; a.rect(x + 7, y + 3, 2, 7, GHOST[1]); a.rect(x + 3, y + 4, 1, 2, INK); a.rect(x + 6, y + 4, 1, 2, INK); a.px(x + 5, y + 7, '#6E4C8C')
    return a


def lamp():
    a = Art(17, 24); a.rect(8, 0, 1, 7, BARK[2]); pumpkin(a, 8, 16, 7, 6, 1); return a


def side():
    def extra(a):
        for y in (40, 168): a.rect(2, y, 122, 9, BARK[3]); a.rect(2, y + 1, 122, 6, BARK[0]); a.rect(2, y + 1, 122, 1, BARK[4]); [a.rect(x, y + 3, 2, 2, STRAW[0]) for x in range(8, 122, 21)]
        for x, y, w, n in ((18, 0, 8, 22), (28, 0, 5, 12), (82, 0, 7, 17), (91, 0, 4, 9), (52, 49, 7, 16), (61, 49, 4, 9), (104, 177, 7, 18)): drop(a, x, y, w, n)
    return sidebar(['#4B3566', '#3E2B57', '#5B4378', '#291B3C', '#7A5E9A'], extra=extra, carved=True)


def drawings():
    for t, n in HOURS.items(): yield f'SpookUnder{n}', earth(t); yield f'SpookEdge{n}', rim(t)
    for k, a in (('Field', field()), ('Fence', rows_()), ('House', house()), ('Hills', hills())): yield from hourly('Spook' + k, a, LIT, MOONLIT)
    for k, a in (('Tree', tree()), ('Heap', heap()), ('Scarecrow', scarecrow()), ('Cauldron', cauldron()), ('Stones', stones()), ('Lantern', lantern(0)), ('BalesSmall', bales(188)), ('BalesMedium', bales(212)), ('BalesLarge', bales(252)), ('Shelf', ledge(BARK, extra=lambda a: [drop(a, x, 1, w, h, ink=False) for x, w, h in ((14, 6, 5), (22, 3, 3), (88, 5, 6), (150, 7, 4), (160, 3, 6), (221, 5, 5))]))): yield from nightly('Spook' + k, a, LIT, MOONLIT if k in ('Tree', 'Stones') else EMBER)
    yield 'SpookMoon', moon()
    for f in range(4): yield f'SpookGhost{f + 1}', ghost(f)
    for f in range(2): yield f'SpookBat{f + 1}', bat(f)
    yield 'SpookHeapGlint', glints(heap()); yield 'SpookLanternGlint', glints(lantern(0))
    yield 'SpookShade', veil(8, 9, '#0E0820', lambda k: .42 * (1 - k) ** 1.2); yield 'SpookDen', den(); yield 'SpookLamp', lamp(); yield 'SpookWeb', web(); yield 'SpookGarland', garland(); yield 'SpookSide', side()
    drip = lambda a, y: [drop(a, x, y, w, h, ink=False) for x, w, h in ((8, 5, 4), (40, 4, 6), (71, 6, 3), (102, 4, 5), (133, 5, 4), (164, 4, 6), (196, 6, 3), (228, 4, 5)) if x + w < a.w]
    yield 'SpookBoard', plaque(VIOLET); yield 'SpookCounter', counter(VIOLET, extra=lambda a: a.rect(0, 1, 64, 3, SLIME[0]) or a.rect(0, 1, 64, 1, SLIME[2]) or drip(a, 3)); yield 'SpookAwning', canopy(((PUMP[0], PUMP[2], PUMP[1]), (VIOLET[1], VIOLET[4], VIOLET[3])), (BARK[0], BARK[4]))
    yield 'SpookCrate', crate(BARK, extra=lambda a: [poly(a, [(x, 20), (x + 4, 13), (x + 8, 20)], Y) for x in (32, 57)] or poly(a, [(38, 21), (60, 21), (55, 25), (43, 25)], Y))
    for k, a in (('Candies', candies()), ('WitchHat', witch_hat()), ('Broom', broom()), ('Candles', candles()), ('Spider', spider()), ('Potion', potion(SLIME)), ('PotionPink', potion(['#D45CA8', '#A83E84', '#F9A6D8'])), ('Skull', skull()), ('Cat', cat()), ('Lolly', lolly()), ('Book', book()), ('Owl', owl()), ('Jack', cropped(lantern(2, 14, 11)))): yield 'Spook' + k, a
