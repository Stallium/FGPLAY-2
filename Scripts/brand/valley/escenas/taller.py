"""Christmas, in the workshop where the presents are wrapped: a belt that
never stops, a tree up to the ceiling and, below, a jumper of wool where a
reindeer sleeps with the lights still on."""
from .comun import *

PINE = ['#3C7561', '#336654', '#4A8871', '#224A3D', '#68A88E']
ROUGE = ['#B8323E', '#982634', '#D6514F', '#651B2B', '#F08A74']
HONEY = ['#C98C55', '#B0743F', '#DDA66C', '#7E4E30', '#F0C48C']
BRASS = ['#E0A336', '#B87A22', '#F6C95C', '#7C4C1E', '#FFE9A6']
STEEL = ['#7C869C', '#5F687E', '#A3ADC0', '#3B4257', '#D2D9E4']
SNOW = ['#FFFFFF', '#DCE9F4', '#B7CCE2']
MINT, MINTD, MINTL = '#58B99A', '#3B9279', '#93DEC2'
SKYB, SKYBD, SKYBL = '#4C86C6', '#33639E', '#86B8E6'
WOOL = {'dia': ['#A8303D', '#96283A', '#B8424A', '#7C1F31'], 'tarde': ['#8C2A40', '#7B233A', '#9C3A4C', '#631A31'], 'noche': ['#5B2142', '#4E1B3B', '#6B2D4F', '#3B1330']}
BULBS = (Y, '#FF7A5A', '#7FE3FF', '#9BE36A', '#FF9BD0')
LIT = (*BULBS, YL, '#FFFFFF', '#FFF3C4')


# ---------------------------------------------------------------- the room
def wall():
    """Wallpaper: lozenges with a star in each one."""
    a = Tile(64, 64, PINE[0]); c = PINE
    for y in range(64):
        for x in range(64):
            u, v = (x + y) % 32, (x - y) % 32
            if u == 0 or v == 0: a.px(x, y, c[1])
            elif u == 1 or v == 31: a.px(x, y, mix(c[0], c[2], .5))
    for cx, cy in ((16, 0), (48, 0), (0, 16), (32, 16), (16, 32), (48, 32), (0, 48), (32, 48)):
        for d in range(-4, 5): a.px(cx + d, cy, c[2]); a.px(cx, cy + d, c[2])
        for dx, dy in ((-1, -1), (1, -1), (-1, 1), (1, 1)): a.px(cx + dx, cy + dy, c[2])
        a.px(cx, cy, c[4])
    return a


def wainscot():
    """The foot of the wall, painted red, with a white rail on top."""
    a = Tile(64, 34, ROUGE[0]); c = ROUGE; a.rect(0, 0, 64, 6, CREAM); a.rect(0, 0, 64, 1, '#FFFFFF'); a.rect(0, 4, 64, 2, '#E3D3B0'); a.rect(0, 6, 64, 2, c[3])
    for x in range(0, 64, 16): a.rect(x, 8, 1, 21, c[3]); a.rect(x + 1, 8, 1, 21, c[2]); a.rect(x + 15, 8, 1, 21, c[1]); a.rect(x + 5, 13, 7, 11, c[1]); a.rect(x + 6, 14, 6, 10, mix(c[0], c[2], .35))
    a.rect(0, 29, 64, 5, c[1]); a.rect(0, 29, 64, 1, c[2]); a.rect(0, 33, 64, 1, c[3]); return a


def tiles():
    """Lozenges of honey and cream wood, wider the nearer they are."""
    a = Tile(TILE_W, 64, HONEY[2]); r = random.Random(5); cream = '#EFD3A2'; y = 0
    rows = (5, 7, 9, 11, 14, 18)
    for k, n in enumerate(rows):
        for yy in range(n):
            for x in range(TILE_W):
                u = (x + (16 if k % 2 else 0)) % 32; d = abs(u - 16) / 16; v = abs(yy + .5 - n / 2) / (n / 2)
                inside = d + v < 1; c = cream if inside else HONEY[2]
                if abs(d + v - 1) < .10: c = HONEY[0]
                a.px(x, y + yy, c)
        y += n
    grains(a, ('#F8E3BA', HONEY[0], '#E3BE86'), 90, 7, (2, 7))
    for _ in range(9):  # shavings and ends of ribbon
        x, y, c = r.randrange(TILE_W), r.randrange(12, 62), r.choice((ROUGE[2], MINT, SKYB)); [a.px(x + q, y + int(1.5 * math.sin(q * 1.4)), c) for q in range(7)]
    return a


def garland():
    """Pine and light bulbs, from wall to wall."""
    a = Art(64, 24); r = random.Random(3); g = ['#1D4A38', '#2B6B4C', '#459164', '#76BE84']
    for x in range(64):
        y = 6 + 6 * math.sin(math.pi * x / 64)
        for q in range(-1, 3): a.px(x, y + q, g[0])
    for x in range(0, 64, 2):
        y = 6 + 6 * math.sin(math.pi * x / 64)
        for s in (-1, 1):
            n = r.randrange(4, 7); lean = r.choice((-1, 1, 1)); c = r.choice(g[1:3])
            for q in range(n): a.px((x + lean * q // 2) % 64, y + s * q * .8 + 1, c if q < n - 1 else g[3])
    for k, x in enumerate((6, 20, 32, 45, 58)):
        y = 9 + 6 * math.sin(math.pi * x / 64); c = BULBS[k]; a.rect(x, y, 2, 2, BRASS[1]); a.rect(x - 1, y + 2, 4, 5, INK); a.rect(x, y + 2, 2, 4, c); a.px(x, y + 2, '#FFFFFF')
    return a


def window(t):
    """Round, with the snow asleep on its sill."""
    W = 62; a = Art(W, 64); c = W / 2 - .5; s = {'dia': ['#5CB4D0', '#8AD0DC', '#C4EADF'], 'tarde': ['#6B3E80', '#C0567C', '#F79A6A'], 'noche': ['#16163E', '#23265E', '#343C80']}[t]
    hill = {'dia': ('#FFFFFF', '#D5E8F2', '#4F93A0'), 'tarde': ('#FFD3BE', '#D98FA0', '#6B3E72'), 'noche': ('#8C9BD0', '#5D6BA8', '#1F2B56')}[t]; r = random.Random(9); wood = at(Art(1, 1, ROUGE[0]), t, tints=BY_THE_FIRE)
    for y in range(W):
        for x in range(W):
            d = math.hypot(x - c, y - c)
            if d <= 23.5:
                k = y / 46 * 2.99 - .3; b = max(0, min(2, int(k + BAYER[y % 4, x % 4] * .7))); col = s[b]; h1 = 37 + 4 * math.sin(x * .11 + 1); h2 = 44 + 3 * math.sin(x * .16 + 3)
                if y > h1: col = hill[1]
                if y > h2: col = hill[0]
                a.px(x, y, col)
            elif d <= 24.6: a.px(x, y, INK)
            elif d <= 29.4: a.px(x, y, '#FFFFFF' if x + y < 46 else CREAM if x + y < 74 else '#D9C6A0')
            elif d <= 30.6: a.px(x, y, INK)
    inside = lambda x, y: math.hypot(x - c, y - c) <= 23.5
    for x, y in ((14, 36), (20, 39), (46, 37), (41, 40)): poly(a, [(x, y - 9), (x + 4, y + 2), (x - 4, y + 2)], hill[2]); a.rect(x - 1, y - 8, 2, 2, hill[0])
    a.rect(29, 34, 11, 8, '#8A4B45' if t != 'noche' else '#3B2A56'); poly(a, [(27, 35), (34, 28), (42, 35)], hill[0]); a.rect(33, 37, 3, 3, Y if t != 'dia' else '#5B3A48')
    if t == 'noche':
        for _ in range(15): x, y = r.randrange(W), r.randrange(28); a.px(x, y, CREAM) if inside(x, y) else None
    for _ in range(20):
        x, y = r.randrange(W), r.randrange(10, 50); a.px(x, y, '#FFFFFF') if inside(x, y) else None
    for q in range(W):
        if inside(q, 30): a.rect(q, 29, 1, 3, CREAM); a.px(q, 31, '#D9C6A0')
        if inside(30, q): a.rect(29, q, 3, 1, CREAM); a.px(31, q, '#D9C6A0')
    for x in range(8, 54): n = 3 + int(2 * math.sin((x - 8) / 46 * math.pi) + 1.2 * math.sin(x * .7)); a.rect(x, 54 - n // 2, 1, n + 2, SNOW[0] if x % 9 else SNOW[1])
    a.rect(4, 57, 54, 6, INK); a.rect(5, 58, 52, 4, CREAM); a.rect(5, 58, 52, 1, '#FFFFFF'); a.rect(5, 61, 52, 1, '#D9C6A0'); return a


GREENS = ['#123B33', '#1B5A44', '#2C7E55', '#4FA567', '#8AD07E', '#C3EC97']


def decorations(h):
    """Where the bulbs of the tree hang: rows of garland that sag."""
    w = int(h * .62) | 1; spots = []
    for k in range(6):
        y = h * (.2 + .125 * k); half = w / 2 * (.24 + .66 * (y / h)); n = 3 + k
        for q in range(n): u = (q + .5 + (k % 2) * .18) / n * 2 - 1; spots.append((w / 2 + 1 + u * half * .86, y + 4 * (1 - u * u) + u * 3, k * 3 + q))
    return spots


def tree_(h=136):
    """Up to the ceiling: nobody measured it before going to fetch it."""
    a = pine(h, GREENS, 12); w = a.w; r = random.Random(6)
    for k in range(6):  # a ribbon of gold
        y = h * (.2 + .125 * k); half = w / 2 * (.24 + .66 * (y / h)) * .92
        for q in range(int(half * 2)):
            u = q / half - 1; x = w / 2 - half + q; yy = y + 5 * (1 - u * u) + u * 3 - 4
            if 0 <= yy < h and a.a[int(yy), int(min(w - 1, x)), 3]: a.px(x, yy, YL if q % 5 < 2 else BRASS[0])
    for k, (x, y, _) in enumerate(decorations(h)):
        if k % 3 == 0:
            c, d, l = ((ROUGE[0], ROUGE[1], ROUGE[4]), (SKYB, SKYBD, SKYBL), (Y, YD, YL), ('#E9E2F2', '#B4A9CC', '#FFFFFF'))[k // 3 % 4]; x, y = x - 1, y + 3; disc(a, x, y, 4, GREENS[0]); disc(a, x, y, 3, d); disc(a, x - 1, y - 1, 2, c); a.px(x - 2, y - 2, l); a.rect(x, y - 5, 1, 2, BRASS[2])
    top = Art(w + 8, h + 34); top.blit(a, 4, 13); cx = w // 2 + 4
    pts = []
    for q in range(10): R = 11 if q % 2 == 0 else 4.6; an = -math.pi / 2 + q * math.pi / 5; pts.append((cx + R * math.cos(an) + .5, 12 + R * math.sin(an)))
    star = Art(top.w, top.h); poly(star, pts, Y); poly(star, pts[:3] + [(cx, 12)], YL); star.outline(INK); star.rect(cx - 1, 7, 1, 3, '#FFFFFF'); top.blit(star, 0, 0)
    y = h + 12  # its pot, wrapped like everything else
    poly(top, [(cx - 15, y), (cx + 16, y), (cx + 12, y + 21), (cx - 11, y + 21)], ROUGE[0]); top.rect(cx - 15, y, 31, 4, ROUGE[2]); top.rect(cx + 7, y + 4, 6, 15, ROUGE[1]); top.rect(cx - 2, y, 5, 21, CREAM); top.rect(cx - 12, y + 10, 25, 3, CREAM)
    pot = Art(top.w, top.h); pot.a[y:] = top.a[y:]; pot.outline(INK); top.blit(pot, 0, 0); return top


def tree_lights(f, h=136):
    """Half of the bulbs, or the other half."""
    a = Art((int(h * .62) | 1) + 10, h + 34)
    for x, y, k in decorations(h):
        if k % 3 == 0: continue
        c = BULBS[k % 5]; x, y = int(x + 4), int(y + 13); a.rect(x, y, 2, 3, c)
        if k % 2 == f: [a.px(x + dx, y + dy, mix(c, '#FFFFFF', .35)) for dx, dy in ((-1, 0), (-1, 2), (2, 0), (2, 2), (0, -1), (1, 3))]; a.px(x, y, '#FFFFFF'); a.px(x + 1, y + 1, '#FFFFFF')
        else: a.rect(x, y, 2, 3, mix(c, INK, .45))
    return a


def cane(foot=False):
    """A post made of sugar: one turn of the stripe, that goes on upwards."""
    if foot:
        a = Art(24, 12); a.rect(0, 3, 24, 9, INK); a.rect(1, 4, 22, 7, BRASS[0]); a.rect(1, 4, 22, 1, BRASS[4]); a.rect(1, 9, 22, 2, BRASS[1]); a.rect(3, 0, 18, 4, INK); a.rect(4, 1, 16, 3, BRASS[2]); return a
    a = Art(16, 24)
    for y in range(24):
        for x in range(1, 15):
            red = (x + y) % 24 < 11; thin = (x + y) % 24 in (15, 16); c = ROUGE[0] if red or thin else '#FFFFFF'
            if x > 10: c = ROUGE[1] if red or thin else '#D7DCEB'
            elif x < 4: c = ROUGE[2] if red or thin else '#FFFFFF'
            a.px(x, y, c)
    a.rect(0, 0, 1, 24, INK); a.rect(15, 0, 1, 24, INK); return a


# ---------------------------------------------------------------- the wrapping line
def belt():
    a = Art(32, 14); a.rect(0, 0, 32, 5, INK); a.rect(0, 1, 32, 3, '#4B4660'); a.rect(0, 1, 32, 1, '#6E6888'); [a.rect(x, 1, 1, 3, '#37324A') for x in range(3, 32, 8)]
    a.rect(0, 5, 32, 8, STEEL[0]); a.rect(0, 5, 32, 1, STEEL[2]); a.rect(0, 11, 32, 2, STEEL[1]); a.rect(0, 13, 32, 1, INK); [disc(a, x, 8, 2, INK) or a.rect(x - 1, 7, 2, 2, STEEL[4]) for x in (8, 24)]; return a


def tunnel():
    """What goes in with a ribbon comes out with a stamp, in the next room."""
    a = Art(36, 58); c = ROUGE; a.rect(0, 8, 36, 50, INK); a.rect(1, 9, 34, 48, c[0]); a.rect(1, 9, 34, 2, c[4]); a.rect(29, 11, 6, 46, c[1]); a.rect(1, 52, 34, 5, c[1])
    a.rect(0, 12, 12, 36, INK); a.rect(0, 13, 11, 34, '#2A2036'); [a.rect(x, 13, 3, 31 + (x // 4 % 2) * 3, STEEL[1]) or a.rect(x, 13, 1, 31 + (x // 4 % 2) * 3, STEEL[2]) for x in (0, 4, 8)]
    disc(a, 23, 25, 7, INK); disc(a, 23, 25, 6, BRASS[0]); disc(a, 23, 25, 4, '#BFEFFF'); a.rect(20, 22, 2, 2, '#FFFFFF'); [a.rect(16 + q * 5, 38, 3, 3, INK) or a.rect(16 + q * 5, 38, 2, 2, k) for q, k in enumerate((Y, '#9BE36A', '#7FE3FF'))]
    a.rect(14, 3, 9, 6, INK); a.rect(15, 4, 7, 5, BRASS[0]); a.rect(15, 4, 7, 1, BRASS[4]); a.rect(16, 0, 5, 4, INK); a.rect(17, 1, 3, 3, CORAL); a.rect(1, 48, 34, 2, BRASS[0]); return a


def present(w, h, c, ribbon, seed=0):
    """`c` and `ribbon`: face, shade and light."""
    a = Art(w + 4, h + 12); y = 9; a.rect(1, y, w, h, c[0]); a.rect(1, y, w, 1, c[2]); a.rect(1, y, 1, h, c[2]); a.rect(w - 1, y + 1, 2, h - 1, c[1]); a.rect(1, y + h - 2, w, 2, c[1])
    r = random.Random(seed)
    for yy in range(y + 3, y + h - 3, 5): [a.rect(x, yy, 2, 2, c[2]) for x in range(4 + (yy // 5 % 2) * 4, w - 3, 8)] if seed % 2 else None
    if seed % 2 == 0: [a.rect(x, y + 1, 2, h - 3, mix(c[0], c[2], .45)) for x in range(4, w - 2, 6)]
    m = 1 + w // 2 - 2; a.rect(m, y, 4, h, ribbon[0]); a.rect(m, y, 1, h, ribbon[2]); a.rect(m + 3, y, 1, h, ribbon[1]); a.rect(1, y + h // 2 - 1, w, 3, ribbon[0]); a.rect(1, y + h // 2 + 1, w, 1, ribbon[1])
    for s in (-1, 1): oval(a, m + 1.5 + s * 5, 5, 4, 3, ribbon[0]); oval(a, m + 1.5 + s * 5, 5, 1.6, 1, ribbon[1])
    a.rect(m, 4, 4, 5, ribbon[2]); return inked(a)


REDS, BLUES, GREENS_, GOLD, WHITE = (ROUGE[0], ROUGE[1], ROUGE[2]), (SKYB, SKYBD, SKYBL), (MINT, MINTD, MINTL), (Y, YD, YL), ('#FFFFFF', '#D3DBEA', '#FFFFFF')
PLUM = ('#8E6CC6', '#6C4CA0', '#B99AE6')


def parade():
    """What travels on the belt, over and over."""
    a = Art(96, 32)
    for x, p in ((3, present(20, 13, REDS, GOLD, 1)), (33, present(15, 18, BLUES, WHITE, 2)), (59, present(25, 10, GREENS_, REDS, 4))): a.blit(p, x, 32 - p.h)
    return a


def machine():
    """In goes a toy and out comes a surprise."""
    a = Art(104, 96); c = ROUGE; a.rect(8, 30, 84, 58, INK); a.rect(9, 31, 82, 56, c[0]); a.rect(9, 31, 82, 2, c[4]); a.rect(9, 31, 2, 56, c[2]); a.rect(86, 33, 5, 54, c[1]); a.rect(9, 80, 82, 7, c[1])
    a.rect(9, 44, 82, 3, BRASS[0]); a.rect(9, 44, 82, 1, BRASS[4]); [a.rect(x, 45, 1, 1, BRASS[3]) for x in range(13, 90, 8)]
    a.rect(4, 52, 24, 28, INK); a.rect(6, 54, 20, 25, '#2A2036'); [a.rect(x, 54, 3, 19 + (x // 4 % 2) * 3, STEEL[1]) or a.rect(x, 54, 1, 19 + (x // 4 % 2) * 3, STEEL[2]) for x in range(7, 26, 4)]  # the curtain
    disc(a, 45, 62, 11, INK); disc(a, 45, 62, 10, BRASS[0]); disc(a, 45, 62, 8, CREAM); [a.px(45 + round(6 * math.cos(q)), 62 + round(6 * math.sin(q)), INK) for q in (2.4, 3.1, 3.9, 4.7, 5.5, 6.2, 6.9)]; line(a, 45, 62, 50, 57, ROUGE[1]); a.rect(44, 61, 3, 3, INK)
    for k, col in enumerate((Y, '#7FE3FF', '#9BE36A')): disc(a, 66, 54 + k * 9, 3, INK); disc(a, 66, 54 + k * 9, 2, col); a.px(65, 53 + k * 9, '#FFFFFF')
    a.rect(75, 52, 3, 18, INK); disc(a, 76, 51, 4, INK); disc(a, 76, 51, 3, Y); a.px(75, 50, '#FFFFFF')
    # the hopper and two rolls: paper and ribbon
    poly(a, [(12, 8), (42, 8), (35, 30), (19, 30)], INK); poly(a, [(14, 10), (40, 10), (33, 29), (21, 29)], BRASS[0]); poly(a, [(14, 10), (20, 10), (25, 29), (21, 29)], BRASS[2]); a.rect(10, 5, 34, 5, INK); a.rect(11, 6, 32, 3, BRASS[2]); a.rect(11, 6, 32, 1, BRASS[4])
    for x, col in ((56, GREENS_), (79, WHITE)): disc(a, x, 19, 11, INK); disc(a, x, 19, 10, col[0]); disc(a, x - 1, 18, 8, col[2]); disc(a, x, 19, 6, col[0]); disc(a, x, 19, 3, INK); disc(a, x, 19, 2, BRASS[2])
    a.rect(60, 27, 9, 6, GREENS_[1]); [a.rect(x, 88, 12, 6, INK) or a.rect(x + 1, 88, 10, 5, STEEL[1]) for x in (14, 74)]; return inked(a)


# ---------------------------------------------------------------- what is being made
def soldier():
    """It cracks nuts and guards the televisions."""
    a = Art(40, 92); r = ROUGE; b = SKYB, SKYBD, SKYBL
    a.rect(11, 0, 18, 20, INK); a.rect(12, 1, 16, 18, '#37324A'); a.rect(12, 1, 4, 18, '#4F4968'); a.rect(12, 15, 16, 4, Y); a.rect(18, 4, 5, 6, Y); a.rect(19, 5, 2, 3, YL); a.rect(19, -2, 3, 3, r[0])
    a.rect(12, 20, 16, 18, '#F7C59F'); a.rect(25, 20, 3, 18, '#D9936F'); a.rect(15, 24, 3, 3, INK); a.rect(22, 24, 3, 3, INK); a.rect(15, 24, 1, 1, '#FFFFFF'); a.rect(22, 24, 1, 1, '#FFFFFF'); a.rect(13, 28, 3, 2, '#EE8F78'); a.rect(24, 28, 3, 2, '#EE8F78'); a.rect(12, 30, 16, 2, '#FFFFFF'); a.rect(17, 31, 6, 4, INK); a.rect(18, 31, 4, 2, '#FFFFFF'); a.rect(14, 35, 12, 7, '#FFFFFF'); a.rect(16, 42, 8, 2, '#D3DBEA')
    a.rect(8, 38, 24, 26, r[0]); a.rect(8, 38, 3, 26, r[2]); a.rect(28, 38, 4, 26, r[1]); a.rect(14, 36, 12, 7, '#FFFFFF'); a.rect(16, 43, 8, 1, '#D3DBEA'); [a.rect(17, y, 6, 1, Y) for y in (47, 51, 55)]; a.rect(8, 59, 24, 4, '#FFFFFF'); a.rect(17, 58, 6, 6, Y); a.rect(19, 60, 2, 2, YD)
    for x in (2, 32): a.rect(x, 39, 6, 20, r[0]); a.rect(x, 39, 6, 4, Y); a.rect(x, 41, 6, 1, YD); a.rect(x + 4, 43, 2, 16, r[1]); a.rect(x, 57, 6, 3, '#FFFFFF'); a.rect(x + 1, 60, 5, 4, '#F7C59F')
    for x in (10, 22): a.rect(x, 64, 8, 12, '#FFFFFF'); a.rect(x + 6, 64, 2, 12, '#D3DBEA'); a.rect(x - 1, 75, 9, 11, '#37324A'); a.rect(x - 1, 75, 2, 11, '#4F4968'); a.rect(x - 1, 75, 9, 1, Y)
    a.rect(4, 86, 32, 6, MINTD); a.rect(4, 86, 32, 1, MINTL); return grow(a).outline(INK)


def horse():
    a = Art(66, 62); c = ('#EAD9BC', '#C9B08A', '#FFF3DA')
    poly(a, [(16, 28), (42, 28), (46, 44), (14, 44)], c[0]); oval(a, 29, 34, 17, 9, c[0]); oval(a, 27, 31, 13, 4, c[2]); poly(a, [(38, 32), (44, 10), (52, 8), (54, 24), (46, 36)], c[0]); poly(a, [(46, 8), (60, 14), (62, 20), (56, 23), (48, 20)], c[0]); a.rect(44, 4, 3, 7, c[1]); a.rect(49, 3, 3, 7, c[0]); a.rect(52, 13, 2, 3, INK); a.rect(59, 18, 1, 2, INK)
    for q in range(11): oval(a, 42 - q * .2, 8 + q * 2.4, 3, 2, ROUGE[2] if q % 2 else ROUGE[0])
    for q in range(8): oval(a, 11 - q * .4, 28 + q * 2, 3 - q * .15, 2, ROUGE[2] if q % 2 else ROUGE[0])
    for x, s in ((18, -3), (24, -1), (38, 1), (43, 3)): line(a, x, 42, x + s, 53, c[1] if x in (24, 38) else c[0], 4)
    a.rect(23, 25, 14, 8, SKYB); a.rect(23, 25, 14, 1, SKYBL); a.rect(23, 32, 14, 2, Y); line(a, 57, 20, 40, 26, ROUGE[1]); a.rect(48, 14, 2, 8, ROUGE[1])
    for x in range(4, 60): y = 53 + int(6 * (1 - ((x - 32) / 28) ** 2)); a.rect(x, y, 1, 4, ROUGE[0]); a.px(x, y, ROUGE[4]); a.px(x, y + 3, ROUGE[1])
    return inked(a)


def sack():
    """Somebody has to carry it later."""
    a = Art(66, 74); c = ROUGE
    for p, x, y in ((present(16, 14, BLUES, WHITE, 1), 6, 6), (present(18, 12, GOLD, REDS, 2), 36, 6), (present(16, 18, GREENS_, REDS, 5), 21, 0)): a.blit(p, x, y)
    poly(a, [(10, 26), (56, 26), (64, 56), (58, 72), (8, 72), (2, 56)], c[0]); poly(a, [(46, 26), (56, 26), (64, 56), (58, 72), (48, 72), (54, 54)], c[1]); poly(a, [(12, 30), (18, 30), (12, 56), (8, 54)], c[2])
    for x in range(8, 59): n = int(1.6 * math.sin(x * .8)); a.rect(x, 24 + n, 1, 7, SNOW[0]); a.rect(x, 29 + n, 1, 2, SNOW[1])
    a.rect(26, 44, 16, 16, CREAM); a.rect(26, 58, 16, 2, '#E3D3B0'); poly(a, [(31, 47), (39, 52), (31, 57)], c[0]); return inked(a)


def bench():
    """Half a train, and the tools for the other half."""
    a = Art(104, 66); c = HONEY; a.rect(2, 26, 98, 9, c[0]); a.rect(2, 26, 98, 1, c[4]); a.rect(2, 27, 98, 1, c[2]); a.rect(2, 32, 98, 3, c[1])
    for x in (7, 84): a.rect(x, 35, 9, 30, c[1]); a.rect(x, 35, 2, 30, c[2]); a.rect(x + 7, 35, 2, 30, c[3])
    a.rect(16, 50, 68, 5, c[1]); a.rect(16, 50, 68, 1, c[2]); a.blit(present(18, 11, PLUM, GOLD, 1), 22, 28 + 2); a.blit(present(24, 8, BLUES, REDS, 2), 50, 33)
    # the engine and its carriage
    a.rect(10, 10, 17, 11, MINT); a.rect(10, 10, 17, 1, MINTL); a.rect(10, 19, 17, 2, MINTD); a.rect(24, 3, 12, 18, ROUGE[0]); a.rect(24, 3, 12, 2, ROUGE[4]); a.rect(27, 7, 6, 6, '#BFEFFF'); a.rect(12, 3, 5, 7, Y); a.rect(11, 2, 7, 2, YL); a.rect(7, 18, 4, 3, YD); a.rect(42, 9, 22, 12, SKYB); a.rect(42, 9, 22, 1, SKYBL); a.rect(42, 18, 22, 3, SKYBD); a.rect(36, 18, 6, 2, STEEL[1]); a.rect(46, 4, 5, 5, Y); a.rect(54, 2, 6, 7, ROUGE[2])
    for x in (13, 22, 32, 47, 59): disc(a, x, 22, 3, INK); disc(a, x, 22, 2, BRASS[2]); a.px(x, 22, INK)
    a.rect(72, 14, 5, 12, ROUGE[1]); a.rect(72, 14, 1, 12, ROUGE[2]); a.rect(68, 10, 13, 5, STEEL[1]); a.rect(68, 10, 13, 1, STEEL[4]); a.rect(86, 17, 9, 9, CREAM); a.rect(86, 17, 9, 2, MINT); [line(a, x, 17, x + s, 7, q) for x, s, q in ((88, -1, ROUGE[0]), (91, 0, Y), (93, 2, SKYB))]; return inked(a)


def pegboard():
    """Everything in its place, for once."""
    a = Art(82, 52); c = HONEY; a.rect(0, 0, 82, 52, INK); a.rect(1, 1, 80, 50, c[1]); a.rect(4, 4, 74, 44, c[2]); a.rect(4, 4, 74, 1, c[3]); a.rect(1, 1, 80, 1, c[4]); [a.px(x, y, c[1]) for x in range(8, 78, 6) for y in range(8, 48, 6)]
    a.rect(11, 9, 3, 20, ROUGE[0]); a.rect(8, 7, 9, 5, STEEL[1]); a.rect(8, 7, 9, 1, STEEL[4]); a.rect(24, 8, 10, 3, Y); [a.rect(24 + q, 11, 1, 16 + (q % 3 == 0), STEEL[2] if q < 5 else STEEL[0]) for q in range(9)]; line(a, 43, 8, 49, 26, STEEL[2], 2); line(a, 50, 8, 44, 26, STEEL[0], 2); disc(a, 43, 29, 3, ROUGE[0]); disc(a, 51, 29, 3, ROUGE[0]); disc(a, 43, 29, 1, c[2]); disc(a, 51, 29, 1, c[2])
    for k, col in enumerate((ROUGE[0], Y, MINT, SKYB)): disc(a, 63 + (k % 2) * 11, 13 + (k // 2) * 13, 5, INK); disc(a, 63 + (k % 2) * 11, 13 + (k // 2) * 13, 4, col); disc(a, 63 + (k % 2) * 11, 13 + (k // 2) * 13, 1, INK)
    a.rect(8, 37, 66, 5, c[0]); a.rect(8, 37, 66, 1, c[4]); a.rect(8, 41, 66, 1, c[3]); [a.rect(x, 31, 6, 6, q) or a.rect(x, 31, 6, 1, '#FFFFFF') for x, q in ((10, MINT), (19, SKYB), (28, ROUGE[2]), (37, Y))]; return a


def day25():
    a = Art(34, 40); a.rect(0, 3, 34, 37, INK); a.rect(1, 4, 32, 9, ROUGE[0]); a.rect(1, 4, 32, 1, ROUGE[4]); a.rect(1, 13, 32, 26, CREAM); a.rect(1, 37, 32, 2, '#E3D3B0'); [a.rect(x, 0, 3, 8, INK) or a.rect(x + 1, 1, 1, 6, STEEL[4]) for x in (7, 23)]
    for x, rows in ((6, ('####', '...#', '...#', '####', '#...', '#...', '####')), (19, ('####', '#...', '#...', '####', '...#', '...#', '####'))):
        for y, row in enumerate(rows): [a.rect(x + q * 2 + (q > 0), 17 + y * 2 + (y > 3), 3, 3, ROUGE[1]) for q, k in enumerate(row) if k == '#']
    return a


def wreath():
    a = Art(48, 52); r = random.Random(4); c = 23.5
    for q in range(150):
        an = q / 150 * 2 * math.pi; R = 16 + r.uniform(-4.5, 4.5); x, y = c + R * math.cos(an), c + R * math.sin(an); col = r.choice(GREENS[1:4]); lean = r.uniform(-1.2, 1.2); [a.rect(x + w * math.cos(an + lean), y + w * math.sin(an + lean), 2, 2, col if w < 4 else GREENS[4]) for w in range(5)]
    for q in range(7): an = q / 7 * 2 * math.pi + .3; x, y = c + 16 * math.cos(an), c + 16 * math.sin(an); disc(a, x, y, 3, INK); disc(a, x, y, 2, (ROUGE[0], Y)[q % 2]); a.px(x - 1, y - 1, '#FFFFFF')
    for s in (-1, 1): poly(a, [(23, 39), (23 + s * 12, 33), (23 + s * 13, 44)], ROUGE[0]); poly(a, [(23, 41), (23 + s * 7, 50), (23 + s * 2, 51)], ROUGE[1])
    a.rect(20, 37, 7, 7, ROUGE[2]); return inked(a)


def sleigh(w):
    """The television travels first class."""
    a = Art(w, 30); c = ROUGE
    for x in range(8, w - 6): a.rect(x, 24, 1, 3, BRASS[0]); a.px(x, 24, BRASS[4]); a.px(x, 26, BRASS[1])
    for q in range(26): an = math.pi / 2 + q / 25 * math.pi * 1.25; a.rect(9 + 7 * math.cos(an), 19 + 7 * math.sin(an), 3, 3, BRASS[0]); a.px(9 + 7 * math.cos(an), 19 + 7 * math.sin(an), BRASS[4])
    for x in (30, w // 2, w - 34): a.rect(x, 15, 4, 10, BRASS[1]); a.rect(x, 15, 1, 10, BRASS[2])
    a.rect(14, 2, w - 20, 14, c[0]); a.rect(14, 2, w - 20, 1, c[4]); a.rect(14, 3, w - 20, 1, c[2]); a.rect(14, 12, w - 20, 4, c[1]); a.rect(14, 7, w - 20, 2, BRASS[0]); a.rect(14, 8, w - 20, 1, BRASS[1])
    for x in range(26, w - 18, 22): a.rect(x, 5, 5, 6, BRASS[2]); a.rect(x + 1, 6, 3, 4, c[0]); a.px(x + 2, 7, BRASS[4])
    poly(a, [(w - 12, 2), (w - 1, 0), (w - 3, 16), (w - 12, 16)], c[1]); return grow(a).outline(INK)


# ---------------------------------------------------------------- below
def jumper(t):
    """Wool, with its rows of trees, snow and somebody with antlers."""
    c = WOOL[t]; a = Tile(128, 128, c[0]); l = mix(c[0], c[2], .8)
    flake = ('...#...', '.#.#.#.', '..###..', '#######', '..###..', '.#.#.#.', '...#...'); fir = ('...#...', '..###..', '..###..', '.#####.', '.#####.', '#######', '...#...')
    deer = ('#.#....', '###....', '.##....', '.######', '..#####', '..#..#.', '..#..#.'); heart = ('.##.##.', '#######', '#######', '.#####.', '..###..', '...#...', '.......')
    marks = set()
    for top, art, step in ((2, flake, 16), (18, None, 0), (24, deer, 16), (40, None, 0), (46, fir, 16)):
        if art is None: marks |= {(x, top + (x % 2)) for x in range(64)}; continue
        for x0 in range(0, 64, step):
            for y, row in enumerate(art): marks |= {(x0 + 4 + x, top + y) for x, k in enumerate(row) if k == '#'}
    for v in range(64):  # each stitch is a V, two pixels wide and two tall
        for u in range(64):
            on = (u, v) in marks; x, y = u * 2, v * 2; f = l if on else c[0]; a.rect(x, y, 2, 2, f); a.px(x + (0 if v % 2 else 1), y + 1, mix(f, c[1], .8)); 
            if u % 2 == 0: a.px(x, y, mix(f, c[2], .35))
    return a


def hem(t):
    """Where the floor ends in white wool."""
    b = jumper(t); a = Art(TILE_W, 32); r = random.Random(8); s = [mix(q, '#1B1B4A', {'dia': 0, 'tarde': .14, 'noche': .42}[t]) for q in SNOW]
    for x in range(TILE_W):
        a.a[14:, x] = b.a[14:32, x % 128]; h = 9 + 1.8 * abs(math.sin(math.pi * x / 16)) + 1.2 * abs(math.sin(math.pi * x / 12.8 + 1))
        for y in range(2, int(14 + h)):
            a.px(x, y, s[1] if y > 9 + h else s[0])
        a.px(x, int(14 + h), INK); a.px(x, 2, INK); a.px(x, int(15 + h), mix(WOOL[t][3], INK, .2))
    for _ in range(150):
        x, y = r.randrange(TILE_W), r.randrange(4, 19); c = r.choice((s[1], s[1], s[2])); a.rect(x, y, 3, 1, c); a.px(x + 3, y + 1, c)
    return a


def rail():
    """The shelves are also made of sugar."""
    a = Art(TILE_W, 10); a.rect(0, 0, TILE_W, 10, INK)
    for y in range(1, 8):
        for x in range(TILE_W):
            red = (x + y * 1) % 16 < 7; c = ROUGE[0] if red else '#FFFFFF'
            if y == 1: c = ROUGE[4] if red else '#FFFFFF'
            elif y >= 6: c = ROUGE[1] if red else '#CFD6E8'
            a.px(x, y, c)
    return a


def reindeer():
    """It said it would only close its eyes for a moment."""
    a = Art(168, 108); c = ('#A9714C', '#8A5638', '#C9946A', '#E8C9A0'); h = ('#D9B98A', '#B08E60')
    def horn(x, y, s):
        path = [(0, 0), (4, -14), (14, -26), (18, -42)]
        for (x0, y0), (x1, y1) in zip(path, path[1:]): line(a, x + s * x0, y + y0, x + s * x1, y + y1, h[0], 4); line(a, x + s * x0 + 3, y + y0, x + s * x1 + 3, y + y1, h[1])
        for (px, py), (qx, qy) in (((4, -14), (-6, -26)), ((14, -26), (28, -34)), ((9, -20), (6, -36)), ((17, -36), (8, -46))): line(a, x + s * px, y + py, x + s * qx, y + qy, h[0], 3)
    # the cushion of presents and wool
    oval(a, 92, 94, 70, 12, INK); oval(a, 92, 94, 69, 11, MINTD); oval(a, 92, 92, 67, 9, MINT); [a.rect(x, 90 + (x // 9 % 2) * 4, 3, 2, MINTL) for x in range(32, 156, 9)]
    oval(a, 108, 72, 44, 24, INK); oval(a, 108, 72, 43, 23, c[1]); oval(a, 106, 69, 40, 20, c[0]); oval(a, 100, 58, 26, 7, c[2]); [a.rect(x, y, 3, 2, c[3]) for x, y in ((120, 56), (128, 60), (134, 66), (122, 63), (112, 57), (138, 73))]
    oval(a, 150, 66, 7, 6, INK); oval(a, 150, 66, 6, 5, c[3])
    for x, y in ((74, 88), (104, 91)): oval(a, x, y, 19, 5, INK); oval(a, x, y, 18, 4, c[1]); a.rect(x - 18, y - 3, 7, 7, '#5B3A48')
    # the scarf, the head on the ground and the antlers
    horn(40, 52, -1); horn(60, 50, 1)
    oval(a, 74, 74, 13, 15, INK); oval(a, 74, 74, 12, 14, ROUGE[0]); [a.rect(63, y, 23, 3, CREAM) for y in (66, 74, 82)]
    for ear, inner in ((((66, 54), (92, 41), (96, 45), (88, 56), (70, 60)), ((72, 55), (90, 45), (85, 54))), (((36, 54), (12, 44), (9, 49), (18, 59), (34, 61)), ((31, 55), (14, 48), (20, 56)))): ink = Art(a.w, a.h); poly(ink, list(ear), c[1]); ink.outline(INK); a.blit(ink, 0, 0); poly(a, list(inner), '#E9A08C')
    head = Art(a.w, a.h); oval(head, 51, 64, 20, 15, c[0]); poly(head, [(33, 62), (62, 72), (52, 87), (24, 88), (13, 82), (12, 74), (20, 68)], c[0]); oval(head, 24, 80, 13, 8, c[3]); poly(head, [(24, 72), (40, 74), (40, 86), (24, 88)], c[3]); oval(head, 47, 54, 12, 4, c[2]); oval(head, 21, 75, 7, 3, '#F6E2C2'); head.outline(INK); a.blit(head, 0, 0)
    oval(a, 13, 76, 5, 4, INK); oval(a, 12, 75, 4, 3, '#5B3A48'); a.rect(10, 73, 3, 1, '#FFFFFF')
    for x in (34, 53): a.rect(x, 66, 9, 2, INK); a.px(x - 1, 65, INK); a.px(x + 9, 65, INK); a.rect(x + 2, 68, 1, 2, INK); a.rect(x + 6, 68, 1, 2, INK)
    a.rect(18, 84, 11, 1, INK); a.px(29, 83, INK); oval(a, 58, 73, 4, 2, '#E9A08C'); [poly(a, [(46 + q * 4, 49), (49 + q * 4, 44 + abs(q)), (51 + q * 4, 53)], c[2]) for q in (-1, 0, 1)]
    # the lights that were for the tree
    wire = [(16, 6), (30, 22), (44, 26), (56, 20), (68, 26), (82, 20), (92, 8)]
    for (x0, y0), (x1, y1) in zip(wire, wire[1:]): line(a, x0, y0, x1, y1, '#2B6B4C', 2)
    for k, (x, y) in enumerate(((20, 12), (33, 25), (45, 28), (57, 23), (69, 28), (80, 23), (89, 14))): c_ = BULBS[k % 5]; a.rect(x - 1, y, 5, 7, INK); a.rect(x, y + 1, 3, 5, c_); a.px(x, y + 1, '#FFFFFF')
    a.a[107:] = 0; return inked(a)


# ---------------------------------------------------------------- on the shelves
def gingerbread():
    c = ('#B5713F', '#94552D', '#D08E58'); a = Art(30, 34); [oval(a, x, y, rx, ry, c[0]) for x, y, rx, ry in ((14, 8, 7, 7), (14, 20, 6, 8), (6, 17, 5, 3), (22, 17, 5, 3), (9, 28, 4, 5), (19, 28, 4, 5))]; oval(a, 11, 5, 3, 2, c[2]); a.rect(11, 7, 2, 2, INK); a.rect(16, 7, 2, 2, INK); a.rect(12, 11, 5, 1, CREAM); a.rect(13, 16, 2, 2, ROUGE[2]); a.rect(13, 21, 2, 2, MINTL); [a.rect(x, y, 4, 1, CREAM) for x, y in ((2, 16), (22, 16), (7, 31), (17, 31))]; return inked(a)


def teddy():
    c = ('#C08A56', '#9E6C3E', '#DDAE78'); a = Art(34, 36); [disc(a, x, 5, 4, c[0]) or disc(a, x, 5, 2, '#F0C9A0') for x in (8, 24)]; oval(a, 16, 11, 10, 9, c[0]); oval(a, 13, 7, 5, 3, c[2]); oval(a, 16, 25, 10, 9, c[1]); oval(a, 16, 25, 7, 7, '#F0C9A0'); oval(a, 16, 14, 5, 4, '#F0C9A0'); a.rect(11, 9, 2, 3, INK); a.rect(19, 9, 2, 3, INK); a.rect(15, 12, 3, 2, INK); oval(a, 5, 23, 4, 4, c[0]); oval(a, 27, 23, 4, 4, c[0]); oval(a, 8, 32, 5, 3, c[0]); oval(a, 24, 32, 5, 3, c[0]); a.rect(10, 18, 13, 3, ROUGE[0]); a.rect(14, 18, 4, 5, ROUGE[2]); return inked(a)


def drum():
    a = Art(34, 34); line(a, 5, 2, 18, 11, HONEY[2], 2); line(a, 28, 2, 15, 11, HONEY[0], 2); disc(a, 5, 2, 1, CREAM); disc(a, 28, 2, 1, CREAM); a.rect(3, 14, 27, 17, ROUGE[0]); a.rect(3, 14, 3, 17, ROUGE[2]); a.rect(26, 14, 4, 17, ROUGE[1]); [line(a, x, 15, x + 4, 29, YL) or line(a, x + 8, 15, x + 4, 29, YL) for x in (4, 12, 20)]; a.rect(2, 11, 29, 4, Y); a.rect(2, 11, 29, 1, YL); a.rect(2, 29, 29, 3, Y); a.rect(2, 31, 29, 1, YD); oval(a, 16, 11, 13, 2, CREAM); return inked(a)


def engine():
    a = Art(42, 30); a.rect(4, 11, 20, 11, MINT); a.rect(4, 11, 20, 2, MINTL); a.rect(4, 20, 20, 2, MINTD); a.rect(22, 2, 15, 20, ROUGE[0]); a.rect(20, 1, 19, 3, ROUGE[4]); a.rect(26, 7, 7, 7, '#BFEFFF'); a.rect(26, 7, 3, 3, '#FFFFFF'); a.rect(7, 3, 6, 8, Y); a.rect(6, 2, 8, 2, YL); a.rect(1, 19, 4, 4, YD); a.rect(3, 22, 35, 2, INK); [disc(a, x, 25, 4, INK) or disc(a, x, 25, 3, Y) or a.rect(x, 24, 1, 2, INK) for x in (10, 20, 32)]; return inked(a)


def cookies():
    a = Art(42, 28); a.rect(3, 4, 13, 18, '#D8EFFA'); a.rect(4, 9, 11, 13, '#FFFFFF'); a.rect(4, 5, 2, 15, '#FFFFFF'); a.rect(13, 5, 2, 16, '#B7D6EA'); a.rect(1, 22, 38, 4, SKYB); a.rect(1, 22, 38, 1, SKYBL); a.rect(5, 26, 30, 1, SKYBD)
    for x, y in ((24, 17), (31, 17), (28, 11)): oval(a, x, y, 7, 5, '#94552D'); oval(a, x, y - 1, 6, 4, '#D08E58'); [a.rect(x + dx, y + dy, 2, 1, '#5B3A48') for dx, dy in ((-3, -2), (1, -3), (2, 0), (-2, 1))]
    return inked(a)


def bauble(c, wide=11):
    a = Art(28, 36); a.rect(13, 0, 2, 5, BRASS[1]); a.rect(10, 4, 8, 5, BRASS[0]); a.rect(10, 4, 8, 1, BRASS[4]); disc(a, 13.5, 20, wide, c[1]); disc(a, 13, 19, wide - 1, c[0]); [a.rect(x, 19 + (x // 2 % 2) * 2, 2, 2, CREAM) for x in range(4, 24, 2)]; a.rect(8, 12, 4, 2, c[2]); a.rect(7, 14, 2, 3, c[2]); a.rect(9, 13, 2, 1, '#FFFFFF'); return inked(a)


def bell():
    a = Art(32, 36); disc(a, 15, 30, 3, BRASS[3]); poly(a, [(15, 6), (20, 9), (24, 20), (28, 27), (2, 27), (6, 20), (10, 9)], BRASS[0]); poly(a, [(10, 9), (13, 8), (10, 21), (6, 27), (2, 27), (6, 20)], BRASS[4]); poly(a, [(20, 9), (24, 20), (28, 27), (22, 27), (20, 18)], BRASS[1]); a.rect(2, 25, 27, 3, BRASS[2]); a.rect(2, 27, 27, 1, BRASS[1])
    for s in (-1, 1): oval(a, 15 + s * 6, 5, 5, 4, ROUGE[0]); oval(a, 15 + s * 6, 5, 2, 1, ROUGE[1])
    a.rect(13, 3, 5, 5, ROUGE[4]); return inked(a)


def stocking():
    a = Art(28, 36); poly(a, [(5, 8), (19, 8), (19, 20), (25, 25), (25, 30), (20, 33), (12, 33), (5, 24)], ROUGE[0]); poly(a, [(15, 8), (19, 8), (19, 20), (25, 25), (25, 28), (16, 22)], ROUGE[1]); [a.rect(6, y, 12, 2, MINT) for y in (13, 18)]; oval(a, 21, 29, 4, 4, CREAM); a.rect(3, 2, 18, 8, SNOW[0]); a.rect(3, 8, 18, 2, SNOW[1]); a.rect(17, 0, 3, 4, BRASS[1]); return inked(a)


def poinsettia():
    a = Art(34, 36); [poly(a, [(16, 13), (16 + 15 * math.cos(q), 13 + 11 * math.sin(q)), (16 + 9 * math.cos(q + .5), 13 + 8 * math.sin(q + .5))], GREENS[2]) for q in (0, .9, 2.2, 3.2, 4.1, 5.2)]
    for q in range(7): an = q / 7 * 2 * math.pi + .2; oval(a, 16 + 7 * math.cos(an), 12 + 6 * math.sin(an), 5, 4, ROUGE[0] if q % 2 else ROUGE[2])
    oval(a, 16, 12, 3, 3, ROUGE[1]); a.rect(14, 11, 2, 2, YL); a.rect(17, 12, 2, 2, Y); poly(a, [(8, 23), (25, 23), (22, 34), (11, 34)], CREAM); a.rect(7, 22, 19, 3, '#FFFFFF'); a.rect(20, 25, 3, 9, '#D8C7A6'); return inked(a)


def sweets():
    a = Art(28, 38); [line(a, x, 14, x + s, 5, q, 3) for x, s, q in ((8, -2, ROUGE[0]), (13, 0, '#FFFFFF'), (17, 2, ROUGE[2]))]
    for x, s in ((5, -1), (14, 1), (20, 1)): oval(a, x + s, 5, 4, 4, ROUGE[0] if x != 14 else '#FFFFFF'); oval(a, x + s, 6, 1, 2, INK)
    a.rect(4, 13, 19, 23, '#D8EFFA'); a.rect(5, 17, 17, 18, '#BFE3F2'); r = random.Random(2); [a.rect(r.randrange(6, 19), r.randrange(18, 33), 3, 2, r.choice((ROUGE[0], MINT, Y, '#FFFFFF', SKYB))) for _ in range(34)]; a.rect(5, 14, 2, 20, '#FFFFFF'); a.rect(4, 24, 19, 4, ROUGE[0]); a.rect(11, 22, 5, 8, ROUGE[4]); return inked(a)


def letter():
    """With its list. It is long."""
    a = Art(36, 28); a.rect(2, 6, 30, 19, CREAM); a.rect(2, 23, 30, 2, '#D8C7A6'); line(a, 2, 6, 17, 17, '#C9B58E'); line(a, 32, 6, 17, 17, '#C9B58E'); disc(a, 17, 16, 4, ROUGE[1]); disc(a, 17, 16, 3, ROUGE[0]); a.rect(16, 15, 2, 2, ROUGE[4]); a.rect(25, 1, 9, 10, SKYB); a.rect(26, 2, 7, 8, SKYBL); poly(a, [(29, 3), (32, 8), (26, 8)], GREENS[2]); return inked(a)


def lantern_():
    a = Art(13, 22); a.rect(6, 0, 1, 5, BRASS[1]); a.rect(4, 4, 5, 3, BRASS[0]); disc(a, 6, 13, 6, INK); disc(a, 6, 13, 5, Y); disc(a, 5, 12, 3, YL); a.rect(4, 11, 2, 2, '#FFFFFF'); return a


def side():
    def extra(a):
        for y in (22, 126, 222): a.rect(2, y, 122, 9, ROUGE[3]); a.rect(2, y + 1, 122, 6, ROUGE[1]); a.rect(2, y + 1, 122, 1, ROUGE[0]); [a.rect(x, y + 3, 3, 3, BRASS[1]) for x in range(8, 120, 14)]
    return sidebar(['#2C5A4B', '#264E42', '#366A58', '#193A31', '#4A8069'], extra=extra, carved=True)


def wrapped(a):
    """The top of a present, for the cartridge of a game's page."""
    a.rect(1, 1, 96, 6, ROUGE[2]); a.rect(1, 8, 96, 17, ROUGE[0]); a.rect(1, 22, 96, 3, ROUGE[1]); [a.rect(x + (y // 5 % 2) * 6, y, 2, 2, ROUGE[2]) for y in (11, 16) for x in range(6, 92, 12)]; [a.rect(x, 1, 7, 24, Y) or a.rect(x, 1, 1, 24, YL) or a.rect(x + 6, 1, 1, 24, YD) for x in (17, 74)]; a.rect(0, 7, 98, 1, INK)


def drawings():
    for t, n in HOURS.items(): yield f'WorkWindow{n}', window(t); yield f'WorkUnder{n}', jumper(t); yield f'WorkEdge{n}', hem(t)
    for k, a in (('Wall', wall()), ('Foot', wainscot()), ('Floor', tiles())): yield from hourly('Work' + k, a, LIT, BY_THE_FIRE)
    for k, a in (('Garland', garland()), ('Tree', tree_()), ('TreeSmall', tree_(104)), ('Cane', cane()), ('CaneFoot', cane(True)), ('Belt', belt()), ('Tunnel', tunnel()), ('Machine', machine()), ('Soldier', soldier()), ('Horse', horse()), ('Sack', sack()), ('Bench', bench()), ('Pegs', pegboard()), ('Calendar', day25()), ('Wreath', wreath()), ('SleighSmall', sleigh(188)), ('SleighMedium', sleigh(212)), ('SleighLarge', sleigh(252)), ('Shelf', rail())): yield from nightly('Work' + k, a, LIT, BY_THE_FIRE)
    for f in range(2): yield f'WorkLights{f + 1}', tree_lights(f); yield f'WorkLightsSmall{f + 1}', tree_lights(f, 104)
    yield 'WorkParade', parade(); yield 'WorkReindeer', reindeer(); yield 'WorkShade', veil(8, 9, '#3A0E22', lambda k: .4 * (1 - k) ** 1.2)
    yield 'WorkBoard', plaque(PINE, extra=lambda a: a.rect(0, 14, a.w, 1, BRASS[0])); yield 'WorkCounter', counter(PINE, extra=lambda a: a.rect(0, 1, a.w, 4, CREAM) or a.rect(0, 4, a.w, 1, '#D8C7A6')); yield 'WorkAwning', canopy(((ROUGE[0], ROUGE[4], ROUGE[1]), ('#FFFFFF', '#FFFFFF', '#D3DBEA')), (BRASS[0], BRASS[4]))
    yield 'WorkPresent', crate(ROUGE, extra=wrapped); yield 'WorkSide', side(); yield 'WorkLamp', lantern_()
    for k, a in (('Gingerbread', gingerbread()), ('Teddy', teddy()), ('Drum', drum()), ('Engine', engine()), ('Cookies', cookies()), ('Bauble', bauble(REDS)), ('BaubleBlue', bauble(BLUES)), ('Bell', bell()), ('Stocking', stocking()), ('Poinsettia', poinsettia()), ('Sweets', sweets()), ('Letter', letter()), ('GiftRed', present(22, 18, REDS, GOLD, 1)), ('GiftBlue', present(18, 22, BLUES, WHITE, 2)), ('GiftGreen', present(28, 13, GREENS_, REDS, 3))): yield 'Work' + k, a
