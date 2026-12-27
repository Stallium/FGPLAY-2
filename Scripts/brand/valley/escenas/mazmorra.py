"""The dungeon of the castle, on its day off: torches, tapestries, a suit of
armour that looks at you and, below, the last boss, who is knitting."""
from .comun import *

ROCK = ['#8D87A3', '#77718F', '#A6A0BA', '#565070', '#C2BDD0']
FLAG = ['#6F6886', '#5E5876', '#857E9C', '#433D5A', '#9C95B2']
IRON = ['#6C748C', '#50576E', '#949DB4', '#333849', '#C6CDDC']
OAK = ['#7A5240', '#62402F', '#946650', '#432B24', '#AE8066']
RED, REDD, REDL = '#C23B45', '#94283A', '#E06058'
BLUE, BLUED, BLUEL = '#3F62B0', '#2C4585', '#6A8CD4'
INNER = {'dia': None, 'tarde': ((.97, .80, .84), (10, 0, 10)), 'noche': ((.62, .60, .86), (6, 4, 20))}
UNDER = {'dia': ['#4B4663', '#423D58', '#5A5474', '#302B44'], 'tarde': ['#4C3A56', '#42314B', '#5C4866', '#30223A'], 'noche': ['#2D2A4C', '#272442', '#3A365E', '#1A1832']}
FIRE = ('#FFFFFF', YL, Y, CORAL, CORALD)
LIT = (*FIRE, '#9FF4FF')


# ---------------------------------------------------------------- the room
def wall():
    a = masonry(TILE_W, 128, ROCK, 31, row=16, long=(22, 40)); r = random.Random(4)
    for _ in range(16): x, y = r.randrange(TILE_W), r.randrange(128); a.rect(x, y, r.randrange(3, 8), 1, ROCK[1]); a.rect(x + 1, y + 1, 2, 1, ROCK[3])
    return a


def plinth():
    """The foot of the wall."""
    a = Tile(TILE_W, 18, ROCK[1]); c = ROCK; a.rect(0, 0, TILE_W, 5, c[0]); a.rect(0, 0, TILE_W, 1, c[4]); a.rect(0, 1, TILE_W, 1, c[2]); a.rect(0, 5, TILE_W, 2, c[3])
    for x in range(0, TILE_W, 32): a.rect(x, 0, 1, 18, c[3]); a.rect(x + 1, 7, 1, 11, c[0])
    a.rect(0, 16, TILE_W, 2, c[3]); return a


def flags():
    """Big slabs in rows, lighter where people walk."""
    a = Tile(TILE_W, 64, FLAG[3]); c = FLAG; r = random.Random(8); y = 0
    for k, n in enumerate((9, 13, 18, 24)):
        for i in range(-1, 6):
            x = i * 51 + (k % 2) * 26 - 8; w = 51 if i < 4 else TILE_W - 51 * 4 if i == 4 else 51
            if i in (-1, 5): continue
            face = mix(c[0], c[1], ((i * 7 + k * 3) % 5) / 4); a.rect(x + 1, y + 1, w - 1, n - 1, face); a.rect(x + 1, y + 1, w - 1, 1, c[2]); a.rect(x + 1, y + 1, 1, n - 2, c[2]); a.rect(x + 1, y + n - 1, w - 1, 1, c[1])
            if (i + k) % 3 == 0: line(a, x + 12, y + 2, x + 16, y + n // 2, c[3]); line(a, x + 16, y + n // 2, x + 24, y + n - 3, c[3])
        y += n
    grains(a, (c[2], c[1], c[3]), 40, 9, (1, 2)); return a


def pillar():
    """Stone, one course that repeats upwards."""
    a = Art(34, 32); c = ROCK
    for x in range(34): k = x / 33; a.rect(x, 0, 1, 32, INK if x in (0, 33) else c[4] if x in (4, 5) else c[2] if k < .35 else c[0] if k < .62 else c[1] if k < .86 else c[3])
    for x in (11, 17, 23): a.rect(x, 0, 1, 32, c[1] if x < 20 else c[3]); a.rect(x + 1, 0, 1, 32, c[2] if x < 20 else c[1])
    a.rect(1, 0, 32, 1, c[3]); a.rect(1, 1, 32, 1, c[4]); return a


def pillar_foot():
    a = Art(46, 22); c = ROCK
    for y, h, m in ((0, 5, 4), (5, 4, 2), (9, 13, 0)): a.rect(m, y, 46 - 2 * m, h, INK); a.rect(m + 1, y + (y == 0), 44 - 2 * m, h - 1 - (y == 0), c[0]); a.rect(m + 1, y + (y == 0), 44 - 2 * m, 1, c[4]); a.rect(34, y + 1, 11 - m, h - 2, c[1])
    a.rect(1, 18, 44, 3, c[1]); return a


def tall_window(t):
    """High, pointed and with bars, but the sky comes in all the same."""
    W, H = 58, 92; a = Art(W, H); c = ['#%02x%02x%02x' % tuple(int(v) for v in at(Art(1, 1, q), t, tints=INNER).a[0, 0, :3]) for q in ROCK]
    def inside(x, y, m):
        l, r_, top, bottom = m, W - 1 - m, 34, H - 12 + min(0, 5 - m)
        if y > bottom or x < l or x > r_: return False
        if y >= top: return True
        R = (r_ - l) * .98; return math.hypot(x - r_, y - top) <= R and math.hypot(x - l, y - top) <= R
    s = {'dia': ['#3FA7B5', '#5BBFC0', '#8AD8C8', '#BFE9CF'], 'tarde': ['#7B3E7A', '#B94A74', '#E86A5C', '#F9A04E'], 'noche': ['#15153A', '#1E2154', '#2B3070', '#3A4488']}[t]; stars = random.Random(5)
    for y in range(H):
        for x in range(W):
            if inside(x, y, 8): k = (y - 8) / 74 * 3.99; b = int(k); a.px(x, y, s[min(3, b + (1 if k - b > BAYER[y % 4, x % 4] * .5 + .5 else 0))])
            elif inside(x, y, 6): a.px(x, y, INK)
            elif inside(x, y, 1): a.px(x, y, c[2] if x < W / 2 else c[0])
            elif inside(x, y, 0): a.px(x, y, INK)
    for an in range(0, 11): y = 34 + an * 5; [a.rect(x, y, 5, 1, c[3]) for x in (1, W - 6) if inside(x, y, 1)]
    if t == 'noche':
        for _ in range(16): x, y = stars.randrange(W), stars.randrange(70); a.px(x, y, CREAM) if inside(x, y, 9) else None
        disc(a, 36, 30, 7, '#F2ECD8'); disc(a, 39, 28, 2, '#CFC7B8'); disc(a, 33, 33, 1, '#CFC7B8')
    elif t == 'dia':
        for x, y, q in ((16, 38, 7), (24, 36, 9), (32, 40, 6), (40, 54, 5), (46, 55, 5)): [a.rect(x - q + (yy + q) // 2, y + yy // 2, 2 * q - (yy + q) // 2 * 1, 1, '#F4FBF6') for yy in range(-q, 3)]
    else: disc(a, 22, 58, 8, '#FFE9A8'); disc(a, 22, 58, 6, '#FFF6DF')
    for y in range(H):
        for x in (19, 28, 37):
            if inside(x, y, 6): a.rect(x, y, 2, 1, IRON[3]); a.px(x, y, IRON[1])
    for y in (32, 56):
        for x in range(W):
            if inside(x, y, 6): a.rect(x, y, 1, 2, IRON[3]); a.px(x, y, IRON[1])
    a.rect(0, H - 13, W, 12, INK); a.rect(1, H - 12, W - 2, 9, c[0]); a.rect(1, H - 12, W - 2, 2, c[4]); a.rect(1, H - 5, W - 2, 3, c[1]); return a


def banner(col, emblem):
    """Woven by somebody who had plenty of time."""
    c, d, l = col; a = Art(46, 94); a.rect(0, 3, 46, 4, OAK[0]); a.rect(0, 3, 46, 1, OAK[4]); a.rect(0, 6, 46, 1, OAK[3]); [disc(a, x, 5, 2, Y) for x in (2, 43)]; a.rect(22, 0, 2, 4, IRON[1])
    for x in range(5, 41):
        n = 76 - int(abs(x - 22.5) * .62); fold = math.sin((x - 5) * .52); a.rect(x, 7, 1, n, l if fold > .72 else d if fold < -.72 else c); a.rect(x, 7, 1, 2, d); a.rect(x, 7 + n, 1, 2, Y); a.rect(x, 9 + n, 1, 3, YD) if x % 2 else None
    for x in (7, 37): a.rect(x, 9, 2, 66, Y); a.rect(x + 1, 9, 1, 66, YD)
    emblem(a); return inked(a)


def emblem_play(a):
    disc(a, 22.5, 36, 11, Y); disc(a, 22.5, 36, 9, REDD); poly(a, [(19, 30), (28, 36), (19, 42)], CREAM); [a.rect(x, y, 3, 3, Y) for x, y in ((21, 16), (13, 20), (29, 20), (21, 56))]


def emblem_leaf(a):
    disc(a, 22.5, 38, 10, '#2F6B4C'); disc(a, 22, 37, 9, '#4FA36A'); a.rect(17, 36, 3, 5, INK); a.rect(25, 36, 3, 5, INK); a.rect(17, 36, 1, 2, CREAM); a.rect(25, 36, 1, 2, CREAM); line(a, 22, 28, 22, 22, '#8FD04E'); oval(a, 18, 21, 4, 2, '#8FD04E'); oval(a, 27, 21, 4, 2, '#8FD04E'); [a.rect(x, 58, 3, 3, Y) for x in (15, 21, 27)]


def bracket():
    a = Art(16, 28); a.rect(4, 8, 8, 5, IRON[1]); a.rect(2, 4, 12, 4, IRON[0]); a.rect(2, 4, 12, 1, IRON[4]); a.rect(2, 7, 12, 1, IRON[3]); a.rect(6, 13, 4, 11, OAK[0]); a.rect(6, 13, 1, 11, OAK[4]); a.rect(5, 16, 6, 2, IRON[0]); a.rect(4, 24, 8, 3, IRON[1]); a.rect(4, 24, 8, 1, IRON[2]); a.rect(4, 0, 8, 4, CORALD); a.rect(5, 1, 6, 3, CORAL); return grow(a).outline(INK)


def armour():
    """Nobody inside. Probably."""
    a = Art(48, 92); c = IRON; line(a, 40, 6, 40, 90, OAK[1], 2); line(a, 40, 6, 40, 90, OAK[2]); poly(a, [(40, 0), (44, 9), (40, 14), (36, 9)], c[2]); poly(a, [(42, 12), (48, 14), (47, 26), (42, 22)], c[0]); a.rect(42, 13, 1, 9, c[4])
    poly(a, [(20, 0), (26, 3), (28, 9), (12, 9), (13, 4)], RED); a.rect(15, 1, 7, 2, REDL)
    oval(a, 19, 17, 9, 10, c[1]); oval(a, 18, 16, 8, 9, c[0]); oval(a, 15, 11, 3, 4, c[4]); a.rect(10, 17, 18, 4, INK); a.rect(18, 9, 2, 8, c[2]); [a.rect(x, 23, 1, 3, INK) for x in (14, 17, 20, 23)]; a.rect(12, 26, 15, 3, c[2])
    oval(a, 19, 39, 13, 13, c[1]); oval(a, 18, 38, 12, 12, c[0]); oval(a, 13, 33, 4, 5, c[2]); a.rect(18, 29, 2, 20, c[2]); a.rect(8, 49, 23, 3, Y); a.rect(8, 51, 23, 1, YD); a.rect(17, 48, 5, 5, YL)
    for x, s in ((5, -1), (33, 1)): oval(a, x, 33, 6, 6, c[1]); oval(a, x - 1, 32, 5, 5, c[0]); oval(a, x - 2, 30, 2, 2, c[4]); a.rect(x - 3, 38, 7, 12, c[0]); a.rect(x - 3, 38, 2, 12, c[2]); a.rect(x + 2, 38, 2, 12, c[1]); a.rect(x - 4, 49, 9, 6, c[1]); a.rect(x - 4, 49, 9, 1, c[4])
    poly(a, [(9, 52), (30, 52), (32, 62), (7, 62)], c[1]); [a.rect(x, 52, 1, 10, c[3]) for x in (13, 19, 25)]
    for x in (9, 21): a.rect(x, 62, 9, 20, c[0]); a.rect(x, 62, 2, 20, c[2]); a.rect(x + 7, 62, 2, 20, c[1]); oval(a, x + 4, 70, 5, 3, c[2]); a.rect(x - 2, 82, 12, 6, c[1]); a.rect(x - 2, 82, 12, 1, c[4])
    a.rect(3, 88, 36, 4, ROCK[0]); a.rect(3, 88, 36, 1, ROCK[4]); return grow(a).outline(INK)


def cell():
    """Its tenant could leave, but there is good signal here."""
    a = Art(78, 92); c = ROCK
    def arch(x, y, m): return (abs(x - 38.5) <= 31 - m and y >= 32) or math.hypot(x - 38.5, (y - 32) * 1.05) <= 31 - m
    for y in range(92):
        for x in range(78):
            if arch(x, y, 7): a.px(x, y, '#241E3A' if y < 74 else '#3A3350')
            elif arch(x, y, 6): a.px(x, y, INK)
            elif arch(x, y, 0): a.px(x, y, c[2] if (x + y) % 23 > 2 else c[3])
    bone, bd = '#EFE8D8', '#C2B7A8'  # who lives there, sitting with a small console
    for x in (24, 50): a.rect(x, 78, 9, 4, bone); a.rect(x, 81, 9, 1, bd)
    a.rect(30, 74, 18, 6, bone); a.rect(30, 78, 18, 2, bd); a.rect(37, 58, 4, 17, bone); [a.rect(31, y, 16, 2, bone if y % 8 else bd) for y in (60, 64, 68)]
    oval(a, 38.5, 48, 10, 9, bd); oval(a, 38, 47, 9.5, 8.5, bone); a.rect(33, 54, 12, 4, bone); [a.rect(x, 55, 1, 3, bd) for x in (35, 38, 41)]; a.rect(33, 46, 4, 5, INK); a.rect(41, 46, 4, 5, INK); a.rect(35, 48, 2, 2, '#9FF4FF'); a.rect(42, 48, 2, 2, '#9FF4FF'); a.rect(38, 51, 2, 2, bd); oval(a, 38, 40, 8, 3, BLUE); a.rect(29, 41, 8, 2, BLUED)
    line(a, 31, 61, 27, 69, bone, 2); line(a, 27, 69, 33, 72, bone, 2); line(a, 46, 61, 50, 69, bone, 2); line(a, 50, 69, 45, 72, bone, 2); a.rect(32, 69, 14, 8, CORAL); a.rect(35, 70, 8, 5, '#9FF4FF'); a.rect(33, 72, 1, 2, INK); a.rect(44, 72, 1, 1, INK)
    for x in (13, 24, 52, 63): [a.rect(x, y, 3, 1, IRON[1]) or a.px(x, y, IRON[2]) or a.px(x + 2, y, IRON[3]) for y in range(92) if arch(x + 1, y, 7)]
    for y in (30, 84): [a.rect(x, y, 1, 3, IRON[1]) or a.px(x, y, IRON[2]) for x in range(78) if arch(x, y, 7)]
    a.rect(61, 56, 8, 11, IRON[0]); a.rect(61, 56, 8, 1, IRON[4]); a.rect(64, 60, 2, 4, INK); a.a[91:] = 0; return grow(a).outline(INK)


def coffer(open_=False):
    a = Art(52, 40); c = OAK
    if open_: poly(a, [(2, 14), (5, 1), (46, 1), (49, 14)], c[1]); a.rect(6, 5, 40, 10, INK); a.rect(4, 13, 44, 6, Y); r = random.Random(3); [a.rect(r.randrange(6, 44), r.randrange(9, 16), 3, 2, r.choice([Y, YL, YD])) for _ in range(26)]; a.rect(18, 9, 4, 4, '#9FF4FF'); a.rect(31, 10, 4, 4, RED)
    else: poly(a, [(2, 17), (4, 7), (10, 2), (41, 2), (47, 7), (49, 17)], c[0]); a.rect(10, 2, 31, 2, c[4]); a.rect(3, 11, 46, 1, c[3])
    a.rect(1, 17, 50, 21, c[0]); a.rect(1, 17, 50, 2, c[4]); a.rect(1, 27, 50, 1, c[3]); a.rect(1, 35, 50, 3, c[1])
    for x in (6, 40): a.rect(x, 2 if not open_ else 17, 6, 36 if not open_ else 21, IRON[0]); a.rect(x, 2 if not open_ else 17, 1, 36 if not open_ else 21, IRON[4]); a.rect(x + 2, 22, 2, 2, IRON[3]); a.rect(x + 2, 31, 2, 2, IRON[3])
    a.rect(21, 15, 10, 11, YD); a.rect(21, 15, 10, 1, YL); a.rect(25, 18, 3, 5, INK); return inked(a)


def barrels():
    a = Art(62, 58); c = OAK
    def one(x, y, w, h):
        for q in range(w): k = q / (w - 1); s = int(2.6 * (abs(k - .5) * 2) ** 3); a.rect(x + q, y + s, 1, h - 2 * s, INK if q in (0, w - 1) else c[4] if k < .16 else c[2] if k < .36 else c[0] if k < .7 else c[1])
        [a.rect(x + q, y + 3, 1, h - 6, c[3]) for q in range(6, w - 3, 7)]; [a.rect(x + 1, yy, w - 2, 3, IRON[1]) or a.rect(x + 1, yy, w - 2, 1, IRON[2]) for yy in (y + 6, y + h - 9)]
    one(1, 24, 28, 33); one(31, 24, 28, 33); one(16, 1, 28, 25); a.rect(43, 44, 6, 3, Y); a.rect(45, 47, 2, 3, YD); return inked(a)


def candles():
    a = Art(28, 62); a.rect(12, 16, 4, 40, IRON[1]); a.rect(12, 16, 1, 40, IRON[4]); a.rect(2, 22, 24, 3, IRON[0]); a.rect(2, 22, 24, 1, IRON[4]); poly(a, [(14, 52), (22, 60), (6, 60)], IRON[1]); a.rect(4, 59, 21, 2, IRON[0])
    for x, y in ((3, 12), (12, 6), (21, 13)): a.rect(x, y, 5, 22 - y if x != 12 else 12, CREAM); a.rect(x + 4, y, 1, 22 - y if x != 12 else 12, '#D8C7A6'); a.rect(x + 1, y - 5, 3, 5, Y); a.rect(x + 2, y - 4, 1, 3, '#FFFFFF')
    return inked(a)


def dais(w):
    """Two steps and a carpet: here the television is king."""
    a = Art(w, 18); c = ROCK; a.rect(0, 9, w, 9, INK); a.rect(1, 10, w - 2, 7, c[1]); a.rect(1, 10, w - 2, 1, c[4]); a.rect(4, 0, w - 8, 10, INK); a.rect(5, 1, w - 10, 8, c[0]); a.rect(5, 1, w - 10, 1, c[4]); a.rect(5, 7, w - 10, 2, c[1])
    for x in range(20, w - 12, 34): a.rect(x, 2, 1, 6, c[3]); a.rect(x + 12, 11, 1, 5, c[3])
    a.rect(26, 1, w - 52, 8, RED); a.rect(26, 1, w - 52, 1, REDL); a.rect(26, 7, w - 52, 2, REDD); a.rect(24, 10, w - 48, 7, RED); a.rect(24, 10, w - 48, 1, REDL); a.rect(24, 15, w - 48, 2, REDD)
    for x, y in ((26, 1), (w - 29, 1), (24, 10), (w - 27, 10)): a.rect(x, y, 3, 8 if y == 1 else 7, Y); a.rect(x + 2, y, 1, 8 if y == 1 else 7, YD)
    for x in range(36, w - 36, 12): a.rect(x, 4, 3, 1, REDD); a.rect(x + 1, 3, 1, 3, REDD); a.rect(x, 13, 3, 1, REDD)
    return a


# ---------------------------------------------------------------- what moves
def fire(f): return flames(14, 24, f, 7)


def stare(f):
    """Two lights behind the visor."""
    a = Art(11, 3)
    if f: a.rect(1, 0, 3, 3 if f == 1 else 1, YL); a.rect(7, 0, 3, 3 if f == 1 else 1, YL); a.rect(2, 0, 1, 2 if f == 1 else 1, '#FFFFFF'); a.rect(8, 0, 1, 2 if f == 1 else 1, '#FFFFFF')
    return a


def bat(f):
    a = Art(34, 18); c, d = '#6B4C8E', '#4A3368'
    if f == 0: poly(a, [(14, 8), (6, 0), (0, 4), (4, 6), (6, 10), (10, 9), (14, 13)], c); poly(a, [(19, 8), (27, 0), (33, 4), (29, 6), (27, 10), (23, 9), (19, 13)], c); line(a, 6, 1, 13, 8, d); line(a, 27, 1, 20, 8, d)
    else: poly(a, [(14, 7), (5, 7), (0, 15), (5, 13), (8, 16), (11, 12), (14, 14)], c); poly(a, [(19, 7), (28, 7), (33, 15), (28, 13), (25, 16), (22, 12), (19, 14)], c); line(a, 5, 8, 13, 8, d); line(a, 28, 8, 20, 8, d)
    oval(a, 16.5, 10, 4.4, 5, d); oval(a, 16, 9, 4, 4, c); a.rect(12, 3, 2, 3, c); a.rect(19, 3, 2, 3, c); a.rect(14, 8, 2, 2, YL); a.rect(18, 8, 2, 2, YL); a.rect(15, 12, 1, 1, '#FFFFFF'); a.rect(18, 12, 1, 1, '#FFFFFF'); return a.outline(INK)


# ---------------------------------------------------------------- below
def under(t):
    c = UNDER[t]; a = Tile(TILE_W, 256, c[3]); r = random.Random(17); y = 0
    for k in range(16):
        x = -(k * 17 % 34); total = 0; cuts = []
        while total < TILE_W - 24: w = r.randrange(24, 44); cuts.append(w); total += w
        cuts[-1] += TILE_W - total
        for w in cuts:
            tone = mix(c[0], c[1], r.choice((0, .5, 1))); a.rect(x + 1, y + 1, w - 1, 15, tone); a.rect(x + 1, y + 1, w - 1, 1, c[2]); a.rect(x + 1, y + 1, 1, 14, mix(c[2], tone, .5)); a.rect(x + 1, y + 15, w - 1, 1, c[1])
            if r.random() < .22: line(a, x + 6, y + 3, x + 10, y + 8, c[3]); line(a, x + 10, y + 8, x + 9, y + 12, c[3])
            if r.random() < .2: a.rect(x + w - 9, y + 5, 4, 1, c[1])
            x += w
        y += 16
    return a


def slab(t):
    """The floor from the side: battlements upside down, and chains."""
    tone = lambda q: '#%02x%02x%02x' % tuple(int(v) for v in at(Art(1, 1, q), t, tints=INNER).a[0, 0, :3]); c = [tone(q) for q in ROCK]; i = [tone(q) for q in IRON]; a = Art(TILE_W, 32); a.a[:] = under(t).a[:32]; a.a[:2] = 0; a.rect(0, 2, TILE_W, 13, INK); a.rect(0, 3, TILE_W, 10, c[0]); a.rect(0, 3, TILE_W, 1, c[4]); a.rect(0, 4, TILE_W, 1, c[2]); a.rect(0, 10, TILE_W, 3, c[1])
    for x in range(0, TILE_W, 32): a.rect(x, 3, 1, 10, c[3]); a.rect(x + 6, 13, 20, 7, INK); a.rect(x + 7, 13, 18, 6, c[1]); a.rect(x + 7, 13, 1, 6, c[0]); a.rect(x + 7, 17, 18, 2, c[3])
    for x, n in ((30, 4), (125, 3), (222, 5)):
        for q in range(n): y = 14 + q * 4; a.rect(x, y, 3, 4, INK) if y < 30 else None; a.rect(x, y, 1, 3, i[2]) if y < 30 else None; a.rect(x + 2, y, 1, 3, i[1]) if y < 30 else None
    return a


def boss():
    """The last one. It has not had a visit since Tuesday, and a scarf takes
    what it takes."""
    a = Art(158, 104); c, d, l = '#7E5BB0', '#5C3F88', '#A585D2'; ch = [RED, REDD, REDL]
    # the armchair
    oval(a, 74, 34, 42, 34, INK); oval(a, 74, 34, 41, 33, ch[1]); oval(a, 74, 33, 37, 29, ch[0]); a.rect(33, 34, 82, 58, ch[1]); a.rect(37, 34, 74, 50, ch[0]); [a.rect(x, y, 2, 2, ch[1]) for x, y in ((50, 12), (74, 7), (98, 12), (60, 22), (88, 22))]
    # its horns, head and body
    for s in (-1, 1): poly(a, [(74 + s * 14, 26), (74 + s * 24, 20), (74 + s * 27, 7), (74 + s * 34, 17), (74 + s * 31, 30), (74 + s * 20, 36)], CREAM); line(a, 74 + s * 26, 20, 74 + s * 32, 23, '#D8C7A6'); line(a, 74 + s * 22, 26, 74 + s * 29, 30, '#D8C7A6')
    oval(a, 74, 68, 32, 26, d); oval(a, 73, 67, 30, 25, c); oval(a, 73, 74, 19, 17, '#CDB6EA'); oval(a, 74, 40, 23, 19, d); oval(a, 73, 39, 22, 18, c); oval(a, 63, 29, 7, 4, l); [a.rect(66 + q * 6, 21 - (q == 1) * 2, 3, 6, l) for q in range(3)]
    # small glasses for near work
    for x in (63, 84): disc(a, x, 40, 6, YD); disc(a, x, 40, 5, '#E8FFF8'); a.rect(x - 1, 41, 3, 3, INK); a.px(x - 1, 41, '#FFFFFF'); a.rect(x - 5, 35, 11, 3, c); a.rect(x - 5, 37, 11, 1, INK)
    a.rect(69, 40, 10, 1, YD); a.rect(68, 50, 12, 1, INK); a.rect(67, 49, 1, 1, INK); a.rect(80, 49, 1, 1, INK); a.rect(69, 51, 2, 3, '#FFFFFF'); a.rect(77, 51, 2, 3, '#FFFFFF'); a.rect(55, 46, 4, 2, BLOOM_); a.rect(89, 46, 4, 2, BLOOM_)
    # arms of the chair and slippers
    for x in (27, 105): oval(a, x + 8, 62, 10, 9, INK); oval(a, x + 8, 62, 9, 8, ch[2]); a.rect(x - 1, 62, 19, 32, INK); a.rect(x, 62, 17, 31, ch[0]); a.rect(x, 62, 2, 31, ch[2]); a.rect(x + 14, 62, 3, 31, ch[1]); disc(a, x + 8, 62, 3, ch[1])
    for x in (56, 92): oval(a, x, 94, 11, 7, INK); oval(a, x, 94, 10, 6, '#4FC3B0'); oval(a, x - 2, 91, 5, 2, '#9FF7E6'); disc(a, x, 90, 2, CREAM)
    # the scarf, that begins in its hands and ends who knows where
    stripes = (Y, CORAL, CREAM, '#4FC3B0')
    for q in range(20): a.rect(64, 66 + q, 19, 1, stripes[(q // 5) % 4]); a.rect(64, 66 + q, 1, 1, INK); a.rect(82, 66 + q, 1, 1, INK)
    path = [(73, 86), (80, 99), (112, 100), (146, 99)]
    for q in range(90): u = q / 89; k = min(2, int(u * 3)); v = u * 3 - k; x = path[k][0] + (path[k + 1][0] - path[k][0]) * v; y = path[k][1] + (path[k + 1][1] - path[k][1]) * v; a.rect(x - 6 if k == 0 else x, y - 5, 12 if k == 0 else 3, 9 if k else 4, stripes[(q // 6) % 4])
    a.rect(78, 104 - 9, 72, 1, INK); [a.rect(149, y, 4, 1, stripes[y % 4]) for y in range(95, 103, 2)]
    for s in (-1, 1): oval(a, 73 + s * 13, 66, 8, 6, d); oval(a, 73 + s * 13, 65, 7, 5, c); line(a, 73 + s * 20, 52, 73 - s * 6, 68, IRON[4], 2); disc(a, 73 + s * 20, 52, 2, YL)
    disc(a, 18, 95, 8, INK); disc(a, 18, 95, 7, CORAL); [line(a, 13, 91 + q * 3, 23, 94 + q * 3, CORALD) for q in range(3)]; line(a, 24, 99, 40, 101, CORAL)
    a.a[103:] = 0; return inked(a)


BLOOM_ = '#F29BB8'


# ---------------------------------------------------------------- loot
def potion(c, l, tall=0):
    a = Art(20, 28 + tall); y = tall; a.rect(7, 0, 6, 4, OAK[2]); a.rect(6, 4, 8, 3, '#D8FBFF'); a.rect(7, 7, 6, 5 + y, '#BFE8F0'); disc(a, 9.5, 19 + y, 8, '#BFE8F0'); disc(a, 9.5, 19 + y, 7, c); a.a[12 + y:15 + y] = 0; a.rect(4, 12 + y, 12, 3, '#D8FBFF'); a.rect(5, 17 + y, 3, 5, l); a.rect(12, 21 + y, 2, 2, l); a.rect(9, 15 + y, 2, 2, '#FFFFFF'); return inked(a)


def crown():
    a = Art(32, 24); a.rect(3, 10, 25, 11, Y); a.rect(3, 10, 2, 11, YL); a.rect(24, 10, 4, 11, YD); [poly(a, [(x, 12), (x + 3, 1), (x + 6, 12)], Y) for x in (2, 9, 16, 23)]; [disc(a, x, 2, 1, RED) for x in (5, 12, 19, 26)]; a.rect(3, 17, 25, 1, YD); a.rect(8, 13, 3, 3, '#4FC3B0'); a.rect(14, 13, 4, 3, RED); a.rect(21, 13, 3, 3, BLUE); return inked(a)


def tome():
    a = Art(32, 34); a.rect(2, 2, 26, 29, BLUED); a.rect(4, 2, 24, 27, BLUE); a.rect(2, 2, 4, 29, BLUED); a.rect(4, 29, 24, 3, CREAM); a.rect(4, 31, 24, 1, '#D8C7A6'); a.rect(6, 4, 20, 1, BLUEL); [a.rect(x, y, 4, 4, Y) for x in (24, 5) for y in (2, 25)]; disc(a, 16, 15, 6, Y); disc(a, 16, 15, 4, BLUED); a.rect(15, 11, 2, 9, YL); a.rect(12, 14, 8, 2, YL); return inked(a)


def skull():
    a = Art(26, 34); a.rect(9, 7, 8, 7, CREAM); a.rect(15, 7, 2, 7, '#D8C7A6'); a.rect(7, 12, 4, 4, CREAM); a.rect(12, 2, 3, 5, Y); a.rect(13, 3, 1, 3, '#FFFFFF'); b, d = '#EFE8D8', '#C2B7A8'; oval(a, 12.5, 21, 11, 8, d); oval(a, 12, 20, 10, 7, b); a.rect(6, 26, 13, 6, b); [a.rect(x, 28, 1, 4, d) for x in (8, 11, 14, 17)]; a.rect(6, 19, 5, 5, INK); a.rect(14, 19, 5, 5, INK); a.rect(8, 21, 2, 2, YL); a.rect(16, 21, 2, 2, YL); a.rect(11, 24, 3, 2, d); return inked(a)


def stone_sword():
    a = Art(32, 42); poly(a, [(2, 40), (6, 28), (14, 24), (24, 26), (29, 40)], ROCK[0]); poly(a, [(18, 26), (24, 26), (29, 40), (20, 40)], ROCK[1]); a.rect(8, 28, 6, 2, ROCK[4]); a.rect(13, 9, 5, 19, IRON[2]); a.rect(13, 9, 2, 19, IRON[4]); a.rect(17, 9, 1, 19, IRON[1]); a.rect(8, 7, 15, 3, Y); a.rect(8, 9, 15, 1, YD); a.rect(14, 1, 3, 6, RED); disc(a, 15, 1, 1, YL); return cropped(grow(a).outline(INK))


def shield():
    a = Art(30, 34); pts = [(2, 3), (15, 0), (27, 3), (27, 16), (15, 32), (2, 16)]; poly(a, pts, Y); poly(a, [(4, 5), (15, 2), (25, 5), (25, 16), (15, 29), (4, 16)], BLUE); poly(a, [(15, 2), (25, 5), (25, 16), (15, 29)], BLUED); poly(a, [(11, 8), (20, 14), (11, 20)], CREAM); a.rect(5, 6, 2, 9, BLUEL); return inked(a)


def swords():
    a = Art(34, 31)
    for s in (1, -1): x0, x1 = (3, 30) if s > 0 else (30, 3); line(a, x0, 2, x1 - s * 7, 20, IRON[1], 3); line(a, x0, 2, x1 - s * 7, 20, IRON[4], 1); line(a, x1 - s * 10, 23, x1 - s * 3, 16, YD, 2); line(a, x1 - s * 6, 21, x1 - s, 26, RED, 2); disc(a, x1, 27, 1, Y)
    return inked(a)


def egg():
    """It moves a little on Sundays."""
    a = Art(28, 34); oval(a, 13, 16, 11, 14, '#3E9A78'); oval(a, 12, 15, 10, 13, '#59BE92'); oval(a, 8, 9, 3, 5, '#A8EBC8'); [disc(a, x, y, q, '#2F7F62') for x, y, q in ((16, 11, 2), (9, 19, 2), (17, 22, 3), (11, 26, 1), (20, 16, 1))]; a.rect(2, 26, 23, 6, OAK[2]); [line(a, x, 31, x + 5, 25, OAK[0]) for x in range(1, 22, 4)]; return inked(a)


def scroll():
    a = Art(34, 26); a.rect(4, 3, 25, 19, '#F0D9A8'); a.rect(4, 3, 25, 2, '#D6B67C'); a.rect(1, 1, 31, 4, '#FFE9BE'); a.rect(1, 4, 31, 1, '#C99A5C'); a.rect(1, 20, 31, 4, '#FFE9BE'); a.rect(1, 23, 31, 1, '#C99A5C'); [a.rect(x, 9 + int(2 * math.sin(x * .7)) + x // 6, 2, 1, OAK[1]) for x in range(7, 22, 3)]; line(a, 22, 12, 26, 16, RED, 2); line(a, 26, 12, 22, 16, RED, 2); return inked(a)


def orb_():
    a = Art(28, 34); disc(a, 13, 13, 12, BLUED); disc(a, 13, 13, 11, '#7C5BC8'); disc(a, 14, 15, 8, '#B06AD8'); oval(a, 12, 17, 6, 3, '#F29BE0'); disc(a, 8, 8, 2, '#FFFFFF'); [a.px(*q, YL) for q in ((16, 9), (19, 14), (10, 13), (15, 20))]; a.rect(5, 25, 17, 4, YD); a.rect(5, 25, 17, 1, YL); a.rect(3, 29, 21, 4, Y); a.rect(3, 32, 21, 1, YD); return inked(a)


def die():
    a = Art(28, 28); pts = [(13, 0), (25, 7), (25, 20), (13, 27), (1, 20), (1, 7)]; poly(a, pts, RED); poly(a, [(13, 5), (21, 19), (5, 19)], REDL); poly(a, [(13, 0), (25, 7), (21, 19), (13, 5)], RED); poly(a, [(25, 20), (13, 27), (5, 19), (21, 19)], REDD); a.rect(9, 12, 3, 1, CREAM); a.rect(11, 13, 1, 2, CREAM); a.rect(9, 15, 2, 1, CREAM); a.rect(9, 16, 3, 1, CREAM); a.rect(14, 12, 3, 5, CREAM); a.rect(15, 13, 1, 3, REDL); return inked(a)


def keys():
    a = Art(24, 34)
    for y in range(18):
        for x in range(24):
            if 5.6 < math.hypot(x - 11.5, y - 8) < 8.4: a.px(x, y, IRON[2] if x < 11 else IRON[1])
    for x, c, n in ((6, Y, 15), (12, IRON[2], 17), (17, YD, 13)): a.rect(x, 14, 2, n, c); a.rect(x + 2, 14 + n - 5, 2, 2, c); a.rect(x + 2, 14 + n - 2, 3, 2, c); a.rect(x - 1, 12, 4, 4, c)
    return inked(a)


def small_torch():
    a = Art(11, 20); a.rect(4, 9, 3, 10, OAK[1]); a.rect(4, 9, 1, 10, OAK[4]); a.rect(2, 8, 7, 3, IRON[1]); a.rect(2, 8, 7, 1, IRON[4]); a.blit(flames(9, 9, 1, 3), 1, 0); return a


def goblin_ham():
    """Found behind a wall, and still warm."""
    a = Art(36, 26); oval(a, 14, 12, 13, 10, '#A8573A'); oval(a, 13, 11, 12, 9, '#C9764E'); oval(a, 9, 7, 5, 3, '#E8A070'); line(a, 25, 16, 32, 20, CREAM, 4); disc(a, 33, 18, 2, CREAM); disc(a, 32, 22, 2, CREAM); return inked(a)


def side():
    def extra(a):
        for y in (26, 128, 226): a.rect(2, y, 122, 9, IRON[3]); a.rect(2, y, 122, 1, IRON[1]); a.rect(2, y + 1, 122, 6, '#444B60'); [a.rect(x, y + 3, 3, 3, IRON[2]) or a.rect(x + 1, y + 4, 2, 2, IRON[3]) for x in range(11, 120, 21)]
    return sidebar(['#4A3340', '#3E2A37', '#59404D', '#2A1B28', '#6E5260'], extra=extra)


def drawings():
    for t, n in HOURS.items(): yield f'KeepWindow{n}', tall_window(t); yield f'KeepUnder{n}', under(t); yield f'KeepEdge{n}', slab(t)
    for k, a in (('Wall', wall()), ('Plinth', plinth()), ('Flags', flags()), ('Pillar', pillar()), ('PillarFoot', pillar_foot()), ('BannerRed', banner((RED, REDD, REDL), emblem_play)), ('BannerBlue', banner((BLUE, BLUED, BLUEL), emblem_leaf))): yield from hourly('Keep' + k, a, LIT, INNER)
    for k, a in (('Bracket', bracket()), ('Armour', armour()), ('Cell', cell()), ('Coffer', coffer()), ('CofferOpen', coffer(True)), ('Barrels', barrels()), ('Candles', candles()), ('DaisSmall', dais(188)), ('DaisMedium', dais(212)), ('DaisLarge', dais(252)), ('Shelf', ledge(OAK, extra=lambda a: [a.rect(x, 1, 5, 7, IRON[1]) or a.rect(x, 1, 5, 1, IRON[4]) or a.rect(x + 2, 4, 1, 1, IRON[4]) for x in (20, 84, 148, 212)]))): yield from nightly('Keep' + k, a, LIT, INNER)
    for f in range(4): yield f'KeepFire{f + 1}', fire(f)
    for f in range(2): yield f'KeepStare{f + 1}', stare(f + 1); yield f'KeepBat{f + 1}', bat(f)
    yield 'KeepShade', veil(8, 9, '#120E22', lambda k: .42 * (1 - k) ** 1.2); yield 'KeepBoard', plaque(OAK); yield 'KeepCounter', counter(OAK, extra=lambda a: a.rect(0, 1, a.w, 4, IRON[1]) or a.rect(0, 1, a.w, 1, IRON[2]) or a.rect(0, 5, a.w, 1, IRON[3]) or [a.rect(x, 2, 2, 2, IRON[4]) for x in range(6, a.w, 16)]); yield 'KeepAwning', canopy(((RED, REDL, REDD), (Y, YL, YD)), (IRON[1], IRON[2]))
    yield 'KeepAltar', crate(ROCK, extra=lambda a: a.rect(28, 1, 42, 20, RED) or a.rect(28, 1, 42, 1, REDL) or a.rect(28, 19, 42, 2, Y) or [a.rect(x, 21, 1, 2, YD) for x in range(28, 70, 2)]); yield 'KeepSide', side(); yield 'KeepLamp', small_torch(); yield 'KeepBoss', boss()
    for k, a in (('PotionRed', potion(RED, '#FF9A8A')), ('PotionBlue', potion('#3E8FD0', '#A8DCFF', 5)), ('PotionGreen', potion('#4FA36A', '#B4EC96', 2)), ('Crown', crown()), ('Tome', tome()), ('Skull', skull()), ('Sword', stone_sword()), ('Shield', shield()), ('Swords', swords()), ('Egg', egg()), ('Scroll', scroll()), ('Orb', orb_()), ('Die', die()), ('Keys', keys()), ('Ham', goblin_ham())): yield 'Keep' + k, a
