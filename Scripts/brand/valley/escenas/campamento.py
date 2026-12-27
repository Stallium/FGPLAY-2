"""The camp under the stars: a tent with its light on, the fire, an owl that
keeps an eye on everything and, below, roots, fireflies and a fox's den."""
from .cabana import owl
from .comun import *

# Here it is always getting dark: the end of the sunset, the blue hour and the night.
EVENING = {'dia': ((.90, .80, .88), (6, 2, 14)), 'tarde': ((.70, .62, .84), (8, 3, 20)), 'noche': ((.50, .50, .76), (8, 6, 22))}
G = {'dia': ['#17263C', '#1F3D47', '#2E5B50', '#477A57', '#76A05F', '#B9C26C'], 'tarde': ['#141F38', '#1B3344', '#264C50', '#386858', '#588A66', '#8DB07A'], 'noche': ['#0B1728', '#102A37', '#184243', '#245D50', '#3A7E62', '#69B083']}
FAR = {'dia': ('#6B4B84', '#583D76', '#C98A9A', '#3F3565', '#2B2D55'), 'tarde': ('#4B4482', '#3D3872', '#8F7FB4', '#2C2F5E', '#1D274B'), 'noche': ('#2B3264', '#222857', '#5E6AA6', '#1A2149', '#121A38')}
EARTH = {'dia': ['#4B3541', '#402C39', '#5F4753', '#2B1D2B'], 'tarde': ['#40304A', '#362740', '#54415E', '#241930'], 'noche': ['#2F2440', '#271D37', '#40335A', '#191127']}
ROOT = {'dia': ['#7A5648', '#96705A', '#5C3F3B'], 'tarde': ['#675064', '#826A7A', '#4C3A52'], 'noche': ['#4C3F66', '#64567E', '#372D4F']}
TIMBER = ['#6B4A2E', '#573B26', '#80593A', '#3B2718', '#A87C4E']
CLOTH = ['#D9662E', '#B84E2A', '#F08A4C', '#8E3A26']
STONES = ['#8D8794', '#726B7E', '#B1ABB6', '#40374F']
GLOW = ('#FFF1B8', '#FFD873', '#F7B24A', YL, Y, '#FFFFFF')


# ---------------------------------------------------------------- far away
def far(t):
    """Mountains and the first line of the woods, 256 wide and repeated."""
    lit, dark, snow, ridge, wood_ = FAR[t]; a = Art(TILE_W, 64); mountains(a, 52, [(196, 30, 40), (52, 40, 44), (128, 34, 42)], (lit, dark, snow), 8, .26)
    r = random.Random(4)
    for x in range(TILE_W): y = int(43 + 4 * math.sin(2 * math.pi * 2 * x / TILE_W) + 2 * math.sin(2 * math.pi * 5 * x / TILE_W + 1)); a.rect(x, y, 1, 64, ridge)
    x = 0
    while x < TILE_W:
        h = r.randrange(7, 15); y = int(43 + 4 * math.sin(2 * math.pi * 2 * x / TILE_W) + 2 * math.sin(2 * math.pi * 5 * x / TILE_W + 1)) + 3
        for q in range(h):
            for d in range(-(q // 3) - (q % 3 == 2), q // 3 + 1 + (q % 3 == 2)): a.px((x + d) % TILE_W, y - h + q, ridge)
        x += r.randrange(4, 9)
    a.rect(0, 58, TILE_W, 6, wood_); return a


def woods(t):
    """The trees around the clearing."""
    g = G[t]; dim = [g[0], mix(g[0], g[1], .5), g[1], mix(g[1], g[2], .55), g[2], g[2]]; a = Art(TILE_W, 78); r = random.Random(12)
    for tone, heights, base in ((FAR[t][4], (40, 58), 66), (None, (34, 66), 76)):
        x = 4
        while x < TILE_W - 6:
            h = r.randrange(*heights); p = pine(h, dim if tone is None else [tone] * 6, r.randrange(99))
            if tone: p.a[p.a[..., 3] > 0, :3] = hx(tone)
            for turn in (0, -TILE_W, TILE_W): a.blit(p, x - p.w // 2 + turn, base - h)
            x += r.randrange(9, 16) if tone else r.randrange(17, 31)
        a.rect(0, base - 3, TILE_W, 20, tone or g[0])
    return a


def meadow(t):
    """Short grass, trodden in the middle of the clearing."""
    g = G[t]; a = Tile(TILE_W, 128, g[3]); r = random.Random(17); soft = mix(g[3], g[2], .5)
    for x in range(TILE_W):
        for y in range(128):
            u, v = 2 * math.pi * x / TILE_W, 2 * math.pi * y / 128
            if math.sin(2 * u + v + 1.1 * math.sin(3 * v + u)) + .7 * math.sin(3 * u - 2 * v + .8 * math.sin(5 * u)) > .92 + .12 * math.sin(11 * u + 7 * v): a.px(x, y, soft)
    for _ in range(300):
        x, y = r.randrange(TILE_W), r.randrange(128); c = g[2] if r.random() < .68 else g[4]
        for dx, dy in ((0, 0), (-1, -1), (1, -1), (0, -1), (-2, -2), (2, -2), (0, -3)): a.px(x + dx, y + dy, c) if r.random() < .85 else None
    for _ in range(18):
        x, y = r.randrange(TILE_W), r.randrange(128); c = mix(r.choice([CREAM, '#C9B3FF', '#FFB9D0']), g[3], .25)
        for dx, dy in ((0, -1), (-1, 0), (1, 0), (0, 1)): a.px(x + dx, y + dy, c)
        a.px(x, y, mix(Y, g[3], .2))
    for _ in range(9): x, y = r.randrange(TILE_W), r.randrange(128); a.rect(x, y, 5, 3, FAR[t][2]); a.rect(x, y + 2, 5, 1, g[1]); a.rect(x + 1, y - 1, 3, 1, FAR[t][2])
    return a


# ---------------------------------------------------------------- the camp
def tent():
    a = Art(112, 70); c = CLOTH; top, back = (38, 7), (84, 12)
    line(a, 38, 8, 1, 66, '#D8C7A6'); line(a, 84, 13, 110, 64, '#D8C7A6')
    poly(a, [top, back, (102, 60), (72, 65)], lambda x, y: c[1] if (y - x // 6) % 13 else c[3]); poly(a, [top, back, (87, 19), (42, 14)], c[0]); line(a, 38, 7, 84, 12, c[2])
    poly(a, [top, (4, 65), (72, 65)], c[0]); line(a, 37, 9, 5, 64, c[2], 2); line(a, 39, 9, 70, 64, c[3], 2)
    # inside, the lamp is on
    def light(x, y): d = math.hypot(x - 38, (y - 34) * .8) / 26 + BAYER[y % 4, x % 4] * .22 - .1; return GLOW[0] if d < .42 else GLOW[1] if d < .8 else GLOW[2]
    poly(a, [(38, 18), (19, 65), (57, 65)], light); line(a, 37, 18, 18, 64, INK); line(a, 38, 18, 57, 64, INK)
    poly(a, [(38, 18), (19, 65), (11, 65)], CREAM); poly(a, [(38, 18), (57, 65), (65, 65)], '#E7D9BB'); line(a, 37, 19, 11, 64, INK); line(a, 38, 19, 65, 64, INK)
    a.rect(38, 23, 1, 6, INK); a.rect(35, 29, 7, 8, INK); a.rect(36, 30, 5, 6, '#FFFFFF')
    oval(a, 38, 60, 15, 5, '#3D6FB5'); a.rect(25, 60, 27, 5, '#3D6FB5'); a.rect(27, 58, 8, 4, CREAM); a.rect(25, 63, 27, 2, '#2C5490'); a.rect(38, 57, 2, 8, '#6B9BE0')
    # a mesh window and the seams
    poly(a, [(68, 28), (81, 29), (86, 44), (73, 43)], INK); poly(a, [(69, 29), (80, 30), (84, 43), (74, 42)], lambda x, y: GLOW[2] if (x + y) % 3 else GLOW[1])
    for q in range(0, 50, 4): a.px(55 + q * .92, 63.5 - q * .1, c[2])
    a.rect(36, 3, 5, 5, INK); a.rect(37, 4, 3, 3, Y)
    for x, y in ((0, 65), (108, 63)): a.rect(x, y, 3, 4, '#C9C3D4')
    return a.outline(INK)


def ring():
    """The stones of the fire and its logs."""
    a = Art(56, 28)
    for x, y in ((13, 14), (21, 12), (30, 12), (39, 14)): oval(a, x, y, 5, 4, STONES[1]); a.rect(x - 2, y - 3, 4, 1, STONES[0])
    for (x0, y0, x1, y1), c in (((14, 21, 38, 12), TIMBER), ((16, 12, 41, 21), TIMBER)):
        line(a, x0, y0, x1, y1, INK, 6); line(a, x0 + 1, y0 + 1, x1 + 1, y1 + 1, c[0], 4); line(a, x0 + 1, y0 + 1, x1 + 1, y1 + 1, c[4]); a.rect((x0 + x1) // 2, (y0 + y1) // 2 + 1, 6, 2, CORAL)
    for x, y, q in ((7, 18, 6), (17, 22, 6), (28, 23, 7), (39, 22, 6), (48, 18, 6)):
        oval(a, x, y, q + 1, 5, INK); oval(a, x, y, q, 4, STONES[0]); a.rect(x - q // 2, y - 3, q, 1, STONES[2]); a.rect(x - q + 2, y + 2, 2 * q - 3, 2, STONES[1])
    return cropped(a)


def seat():
    a = Art(54, 20); a.rect(5, 2, 46, 14, TIMBER[1]); a.rect(5, 2, 46, 4, TIMBER[2]); a.rect(5, 13, 46, 4, TIMBER[3]); r = random.Random(3)
    for _ in range(18): a.rect(r.randrange(10, 46), r.randrange(4, 14), r.randrange(3, 8), 1, r.choice([TIMBER[0], TIMBER[3], TIMBER[3]]))
    oval(a, 6, 9, 5, 7, TIMBER[4]); oval(a, 6, 9, 3, 5, TIMBER[2]); oval(a, 6, 9, 1, 2, TIMBER[1])
    for x, n in ((16, 7), (30, 11), (45, 5)): a.rect(x, 1, n, 2, '#4C8A4E'); a.rect(x + 1, 3, n - 3, 1, '#2F6B48'); a.rect(x + 1, 0, n - 3, 1, '#7DB65A')
    return a.outline(INK)


def pack():
    a = Art(34, 40); c = ['#3F7F6B', '#2F6456', '#5FA287']; a.rect(4, 2, 24, 7, '#3D6FB5'); a.rect(4, 2, 24, 2, '#6B9BE0'); disc(a, 5, 5, 3, '#6B9BE0'); disc(a, 27, 5, 3, '#2C5490'); disc(a, 27, 5, 1, '#6B9BE0')
    a.rect(4, 11, 24, 25, c[0]); a.rect(6, 9, 20, 3, c[2]); a.rect(4, 11, 2, 24, c[2]); a.rect(25, 12, 3, 24, c[1]); a.rect(4, 18, 24, 1, INK); a.rect(4, 11, 24, 7, c[2]); a.rect(25, 11, 3, 7, c[0])
    a.rect(8, 24, 16, 11, INK); a.rect(9, 25, 14, 9, c[2]); a.rect(9, 25, 14, 3, c[0]); a.rect(15, 27, 2, 3, Y)
    for x in (9, 21): a.rect(x, 1, 2, 20, '#C98A54'); a.rect(x, 19, 2, 3, Y)
    a.rect(0, 23, 4, 11, '#C9C3D4'); a.rect(0, 23, 4, 2, CORAL); a.rect(28, 22, 4, 12, c[1]); return inked(a)


def telescope():
    a = Art(48, 60)
    for x in (9, 23, 37): line(a, 23, 27, x, 57, INK, 4); line(a, 24, 27, x + 1, 56, TIMBER[4] if x < 30 else TIMBER[0], 2)
    poly(a, [(7, 28), (12, 36), (40, 18), (35, 9)], '#E8E2F0'); poly(a, [(10, 33), (12, 36), (40, 18), (38, 15)], '#A9A2BD'); poly(a, [(33, 7), (39, 20), (46, 15), (40, 3)], CORAL); poly(a, [(38, 16), (39, 20), (46, 15), (45, 12)], CORALD); line(a, 40, 3, 46, 14, '#9FE8F0', 2)
    poly(a, [(3, 31), (7, 38), (13, 34), (9, 27)], '#3A3352'); poly(a, [(18, 20), (22, 28), (25, 26), (21, 18)], Y); disc(a, 24, 27, 3, INK); disc(a, 24, 27, 2, Y); return inked(a)


def post():
    """The lantern at the entrance."""
    a = Art(26, 72); a.rect(4, 8, 5, 62, TIMBER[0]); a.rect(4, 8, 1, 62, TIMBER[4]); a.rect(8, 8, 1, 62, TIMBER[3]); a.rect(2, 11, 21, 4, TIMBER[0]); a.rect(2, 11, 21, 1, TIMBER[4]); line(a, 9, 24, 17, 15, TIMBER[1], 2)
    for y in (24, 40, 55): a.rect(5, y, 3, 1, TIMBER[3])
    a.rect(4, 29, 5, 3, '#D8C7A6'); a.rect(18, 15, 1, 5, '#8D86A0'); a.rect(15, 20, 7, 2, '#4C4466'); a.rect(14, 22, 9, 10, Y); a.rect(15, 23, 7, 8, YL); a.rect(17, 25, 3, 5, '#FFFFFF'); a.rect(14, 32, 9, 2, '#4C4466'); a.rect(1, 68, 12, 3, '#4C8A4E'); return inked(a)


def slab(w):
    """The flat stone the television stands on."""
    a = Art(w - 2, 17); w -= 2; r = random.Random(w); s = STONES
    for x in range(w):
        e = min(x, w - 1 - x); top = max(0, 3 - e // 2); low = 16 - max(0, 5 - e // 3) - int(1.2 + 1.2 * math.sin(x * .19) + .8 * math.sin(x * .47)); a.rect(x, top, 1, low - top + 1, s[0]); a.rect(x, top, 1, 2, s[2]); a.rect(x, low - 3, 1, 4, s[1])
        if 6 < x < w - 6: a.px(x, 7 + int(1.3 * math.sin(x * .11)), s[1])
    for _ in range(w // 9): x = r.randrange(6, w - 12); a.rect(x, r.randrange(3, 12), r.randrange(3, 8), 1, r.choice([s[1], s[2]]))
    for _ in range(w // 40): x = r.randrange(12, w - 16); y = r.randrange(5, 8); line(a, x, y, x + r.randrange(2, 6), y + 5, s[3])
    x = 3
    while x < w - 14: n = r.randrange(5, 13); a.rect(x, 1, n, 2, '#4C8A4E'); a.rect(x + 1, 0, n - 2, 1, '#7DB65A'); [a.rect(x + q, 3, 1, r.randrange(1, 4), '#2F6B48') for q in range(1, n - 1, 2)]; x += n + r.randrange(8, 26)
    o = Art(w + 2, 18); o.blit(a, 1, 1); return o.outline(INK)


def flies(f):
    """Three fireflies, each one minding its own business."""
    a = Art(44, 30)
    for k, path in enumerate((((6, 20), (9, 17), (13, 18), (10, 21)), ((24, 6), (22, 9), (25, 12), (28, 8)), ((36, 22), (38, 19), (35, 16), (33, 20)))):
        x, y = path[f]; on = (f + k) % 4
        if on == 3: a.px(x, y, '#5F7A3A'); continue
        if on != 2:
            for dx, dy in ((0, -2), (0, 2), (-2, 0), (2, 0), (1, 1), (-1, -1), (1, -1), (-1, 1)): a.px(x + dx, y + dy, '#A9C23E')
        a.rect(x - 1, y, 3, 1, '#F4F77A'); a.rect(x, y - 1, 1, 3, '#F4F77A'); a.px(x, y, '#FFFFFF')
    return a


def wish(f):
    a = Art(40, 20); x, y, n = ((12, 4, 9), (22, 9, 18), (34, 15, 12))[f]
    for q in range(n): a.px(x - q, y - q // 2, '#FFFFFF' if q < n * .3 else '#C9CEF5' if q < n * .65 else '#7F88C8')
    a.rect(x - 1, y - 1, 2, 2, '#FFFFFF'); return a


# ---------------------------------------------------------------- below
def wander(a, x, y, n, dx, c, wide=5, seed=1):
    """A root that looks for water, thinner and thinner, with its rootlets."""
    r = random.Random(seed); drop = 0
    for q in range(n):
        k = 1 - q / n; w = max(1, round(wide * k * min(1, (q + 1) / 9))); drop += r.choice([-1, 0, 0, 1]); drop = max(-1, min(1, drop)); x += dx; y += drop if q % 2 else 0; y += .32
        a.rect(x, y, 2, w, c[0]); a.rect(x, y, 2, 1, c[1]); a.rect(x, y + w, 2, 1, c[2])
        if q % 13 == 9 and n > 24: wander(a, x, y + w - 1, n // 4, r.choice([-1, 1]), c, 2, seed * 7 + q)


def earth(t):
    c = EARTH[t]; a = strata(c, 23); k = ROOT[t]
    for i, (x, y, n, d) in enumerate(((10, 40, 70, 1), (250, 104, 60, -1), (60, 168, 78, 1), (236, 214, 52, -1), (150, 12, 34, 1))): wander(a, x, y, n, d, k, 5, i + 3)
    for x, y in ((40, 84), (200, 60), (122, 134), (230, 160), (30, 236), (168, 226)):
        g = mix('#C9DC5A', c[0], .35)
        for dx, dy in ((0, -2), (0, 2), (-2, 0), (2, 0)): a.px(x + dx, y + dy, mix(g, c[0], .5))
        a.rect(x - 1, y, 3, 1, g); a.rect(x, y - 1, 1, 3, g); a.px(x, y, '#FFFFD0')
    return a


def edge(t):
    g, k = G[t], ROOT[t]; a = border((g[3], g[4], g[1]), earth(t), turf); r = random.Random(6)
    for x in range(0, TILE_W, 3):
        y = int(turf(x)) - 1; n = r.randrange(1, 4)
        for q in range(n): a.px(x + (q > 1), y - q, g[4] if r.random() < .6 else g[3])
    for x in range(12, TILE_W, 23):
        y, xx = int(turf(x)) + 6, x + r.randrange(-4, 5)
        for q in range(r.randrange(6, 15)): a.px(xx + int(1.4 * math.sin(q * .6 + x)), y + q, k[1] if q < 5 else k[0]); a.px(xx + 1 + int(1.4 * math.sin(q * .6 + x)), y + q, k[2]) if q < 6 else None
    return a


def branch(a):
    for x in range(8, TILE_W, 41): a.rect(x, 0, 11, 2, '#4C8A4E'); a.rect(x + 2, 0, 6, 1, '#7DB65A'); a.rect(x + 2, 2, 2, 2, '#2F6B48'); a.rect(x + 7, 2, 1, 3, '#2F6B48')
    for x in range(30, TILE_W, 86): a.rect(x, 1, 3, 3, '#D8C7A6'); a.rect(x - 1, 0, 5, 1, CORAL)


def mushroom(h=22, cap=('#4FD0C0', '#2E9E96', '#C8FFF2'), more=True):
    a = Art(int(h * 1.5), h); cx = a.w // 2
    def one(x, top, r_, foot):
        a.rect(x - 1, top + 3, 3, foot - top - 3, '#D9F5EA'); a.rect(x + 1, top + 3, 1, foot - top - 3, '#9CCFC6')
        for y in range(r_ + 1): n = int(r_ * 1.5 * math.sqrt(max(0, 1 - ((r_ - y) / (r_ + .5)) ** 2))); a.rect(x - n, top + y - r_ + 3, 2 * n + 1, 1, cap[0]); a.rect(x - n, top + y - r_ + 3, max(1, n // 2), 1, cap[2]); a.rect(x + n - n // 2, top + y - r_ + 3, n // 2 + 1, 1, cap[1])
        a.px(x, top - r_ // 2 + 2, '#FFFFFF'); a.px(x + 3, top + 1, '#FFFFFF')
    one(cx, 7, 6, h)
    if more: one(cx - 9, 14, 4, h); one(cx + 9, 12, 4, h)
    return inked(a)


def den():
    """A fox who does not like camping."""
    a = Art(128, 76); r = random.Random(5); c = ['#E8863A', '#C4622C', '#F7AC62', '#8E4526']
    oval(a, 64, 40, 62, 35, '#8A6250', .05); oval(a, 64, 41, 59, 32, INK, .05); oval(a, 64, 42, 57, 30, '#2A1A2E', .05); oval(a, 64, 56, 48, 15, '#3A2438')
    for i in range(12): x = 10 + i * 9; y = 7 + abs(i - 5.5) * 2.4; line(a, x, y, x + r.randrange(-3, 4), y + r.randrange(5, 14), '#7A5648'); a.px(x, y, '#96705A')
    for i in range(46): x = r.randrange(20, 104); y = 60 + r.randrange(0, 9) - abs(x - 62) // 14; a.rect(x, y, r.randrange(3, 7), 1, r.choice(['#C98A3C', '#A8683F', '#D9B04A', '#7A4A30']))
    oval(a, 70, 46, 28, 16, c[3], .06); oval(a, 69, 44, 27, 15, c[0], .06); oval(a, 66, 39, 20, 8, c[2], .08)
    # the tail comes round to the nose
    for q in range(62):
        an = .1 + q * .042; x, y, w = 68 + 31 * math.cos(an), 50 + 12 * math.sin(an), 4 + 3.4 * math.sin(min(1, q / 40) * math.pi * .6); white = q > 48; oval(a, int(x), int(y), w, w * .85, (c[3] if not white else '#D8C7A6'))
    for q in range(62):
        an = .1 + q * .042; x, y, w = 68 + 31 * math.cos(an), 49 + 12 * math.sin(an), 3 + 3 * math.sin(min(1, q / 40) * math.pi * .6); white = q > 48; oval(a, int(x), int(y), w, w * .8, (c[1] if not white else CREAM))
    # the head
    for x, d in ((33, -1), (49, 1)): poly(a, [(x - 5, 40), (x + d * 2, 25), (x + 6, 40)], INK); poly(a, [(x - 4, 40), (x + d * 2, 27), (x + 5, 40)], c[0]); poly(a, [(x - 1, 40), (x + d * 2, 31), (x + 3, 40)], '#5A3148')
    oval(a, 41, 45, 14, 10, INK); oval(a, 41, 45, 13, 9, c[0]); oval(a, 38, 41, 7, 3, c[2]); oval(a, 41, 50, 9, 4, CREAM); oval(a, 30, 48, 4, 3, CREAM); oval(a, 52, 48, 4, 3, CREAM)
    a.rect(39, 47, 4, 3, INK); a.rect(40, 47, 1, 1, '#8D86A0')
    for x in (31, 46): a.rect(x, 45, 5, 1, INK); a.px(x - 1, 44, INK); a.px(x + 5, 44, INK)
    for x, y, n in ((58, 28, 4), (64, 21, 5), (71, 13, 6)): a.rect(x, y, n, 1, '#FFFFFF'); a.rect(x, y + n - 1, n, 1, '#FFFFFF'); [a.px(x + n - 1 - q, y + q, '#FFFFFF') for q in range(n)]
    return a


# ---------------------------------------------------------------- little things
def jar():
    a = Art(20, 28); a.rect(3, 6, 14, 20, '#3E5F7A'); a.rect(4, 7, 12, 18, '#4F7A92'); a.rect(4, 7, 2, 18, '#CFE9F0'); a.rect(4, 2, 12, 4, '#C9C3D4'); a.rect(4, 2, 12, 1, '#FFFFFF'); a.rect(5, 23, 10, 2, '#4C8A4E')
    for x, y in ((9, 11), (13, 16), (8, 19)):
        for dx, dy in ((0, -1), (-1, 0), (1, 0), (0, 1)): a.px(x + dx, y + dy, '#D9EC5A')
        a.px(x, y, '#FFFFFF')
    return inked(a)


def compass():
    a = Art(24, 28); disc(a, 12, 16, 11, YD); disc(a, 12, 16, 10, Y); disc(a, 12, 16, 8, CREAM); a.rect(10, 1, 5, 4, Y); a.rect(11, 2, 3, 2, INK); poly(a, [(12, 8), (9, 16), (15, 16)], CORAL); poly(a, [(9, 16), (15, 16), (12, 24)], '#3D6FB5'); a.rect(11, 15, 2, 2, INK)
    for x, y in ((12, 8), (12, 24), (4, 16), (20, 16)): a.px(x, y, INK)
    return inked(a)


def chart():
    a = Art(34, 26); a.rect(2, 3, 30, 20, '#EBD6A4'); a.rect(2, 21, 30, 2, '#C9AE78')
    for x in (12, 22): a.rect(x, 3, 1, 20, '#C9AE78'); a.rect(x + 1, 3, 1, 18, '#FBEBC2')
    poly(a, [(4, 5), (12, 5), (9, 13), (4, 11)], '#7DB65A'); poly(a, [(21, 13), (31, 9), (31, 20), (24, 20)], '#5CBFBE')
    for x, y in ((7, 17), (10, 16), (13, 14), (16, 13), (18, 10)): a.rect(x, y, 2, 1, CORALD)
    line(a, 19, 5, 23, 9, CORALD); line(a, 23, 5, 19, 9, CORALD); return inked(a)


def boots():
    a = Art(34, 28)
    for x in (1, 15): a.rect(x, 1, 9, 16, '#A8683F'); a.rect(x, 13, 16, 9, '#A8683F'); a.rect(x, 1, 9, 3, '#E3AE72'); a.rect(x, 4, 2, 17, '#C98A54'); a.rect(x, 21, 17, 4, '#3A2A3C'); [a.rect(x + 6, y, 4, 1, CREAM) for y in (7, 10, 13)]; a.rect(x + 12, 15, 4, 6, '#8A5232'); a.rect(x + 16, 3, 1, 22, INK) if x == 1 else None
    a.rect(14, 1, 1, 24, INK); return inked(a)


def torch():
    a = Art(34, 16); a.rect(1, 5, 20, 7, CORAL); a.rect(1, 5, 20, 2, '#FF9A6B'); a.rect(1, 10, 20, 2, CORALD); a.rect(9, 3, 5, 2, INK); a.rect(10, 3, 3, 2, Y); poly(a, [(21, 5), (28, 1), (28, 15), (21, 12)], '#4C4466'); a.rect(28, 1, 3, 14, YL); a.rect(28, 3, 3, 9, '#FFFFFF')
    for x in (4, 17): a.rect(x, 6, 1, 5, CORALD)
    return inked(a)


def kettle():
    a = Art(34, 28); oval(a, 16, 16, 11, 9, '#4F8FB0'); oval(a, 13, 13, 6, 5, '#7DBBD8'); a.rect(6, 20, 21, 5, '#39708F'); a.rect(10, 5, 13, 3, '#39708F'); a.rect(15, 3, 3, 2, INK); poly(a, [(26, 14), (33, 7), (33, 11), (27, 20)], '#4F8FB0')
    for q in range(30): an = math.pi + q * math.pi / 29; a.px(16 + 11 * math.cos(an), 9 + 8 * math.sin(an), '#3A3352')
    for x, y in ((9, 18), (18, 20), (22, 14)): a.rect(x, y, 1, 1, '#FFFFFF')
    return inked(a)


def ukulele():
    a = Art(20, 46); c = ['#E0A050', '#B97A34', '#F6C67C']; oval(a, 9, 35, 8, 8, c[0]); oval(a, 9, 25, 6, 6, c[0]); oval(a, 6, 32, 3, 6, c[2]); a.rect(14, 31, 2, 8, c[1]); a.rect(8, 6, 4, 18, TIMBER[1]); a.rect(7, 1, 6, 6, TIMBER[0]); disc(a, 9, 28, 3, INK); a.rect(6, 37, 8, 2, TIMBER[1])
    for x in (9, 10): a.rect(x, 4, 1, 33, CREAM) if x == 9 else None
    for y in (2, 5): a.px(6, y, '#C9C3D4'); a.px(13, y, '#C9C3D4')
    return inked(a)


def binoculars():
    a = Art(30, 24)
    for x in (1, 16): a.rect(x + 2, 1, 8, 5, '#4C4466'); a.rect(x + 1, 6, 10, 6, '#5F5680'); a.rect(x, 12, 12, 9, '#4C4466'); a.rect(x, 12, 2, 9, '#7A70A0'); a.rect(x, 19, 12, 3, '#9FE8F0'); a.rect(x + 2, 1, 8, 1, '#7A70A0'); a.rect(x, 11, 12, 1, Y)
    a.rect(12, 8, 5, 5, '#3A3352'); return inked(a)


def acorn():
    a = Art(18, 22); oval(a, 8, 13, 6, 7, '#C98A3C'); oval(a, 6, 11, 2, 4, '#EBB565'); oval(a, 8, 7, 8, 4, '#7A4A30'); a.rect(1, 6, 15, 1, '#A8683F'); a.rect(8, 0, 2, 4, '#7A4A30')
    for x in range(1, 15, 3): a.px(x + 1, 8, '#A8683F')
    return inked(a)


def hedgehog():
    a = Art(32, 22)
    for i in range(15): an = math.pi * (1.02 + i * .058); line(a, 17, 16, 17 + 14 * math.cos(an), 16 + 14 * math.sin(an), '#5A3B3A' if i % 2 else '#8A6250', 2)
    oval(a, 17, 14, 11, 7, '#6B4644'); oval(a, 7, 15, 6, 4, '#E3B98A'); a.rect(10, 18, 17, 2, '#E3B98A'); a.rect(1, 14, 2, 2, INK); a.rect(7, 13, 2, 2, INK); a.px(7, 13, '#FFFFFF'); a.rect(5, 16, 2, 1, '#F2A08A')
    for x in (10, 22): a.rect(x, 19, 4, 2, '#C98A54')
    for i in range(9): a.px(12 + i * 1.6, 8 + (i * 3) % 7, '#B08A76')
    return inked(a)


def radio():
    a = Art(34, 28); line(a, 26, 6, 32, 0, '#C9C3D4'); a.rect(1, 7, 31, 18, '#C9452B'); a.rect(1, 7, 31, 2, '#F26B3A'); a.rect(1, 23, 31, 2, '#8E2C2E'); a.rect(4, 11, 12, 11, '#3A2030'); a.rect(18, 11, 11, 5, YL); a.rect(24, 11, 1, 5, CORALD); disc(a, 20, 20, 2, CREAM); disc(a, 27, 20, 2, CREAM); a.rect(9, 3, 14, 2, '#8D86A0'); a.rect(8, 3, 2, 4, '#8D86A0'); a.rect(22, 3, 2, 4, '#8D86A0')
    for y in range(12, 21, 2): a.rect(5, y, 10, 1, '#8D86A0')
    return inked(a)


def canteen():
    a = Art(24, 30); disc(a, 11, 18, 10, '#5E7F4A'); disc(a, 9, 16, 6, '#7FA060'); a.rect(8, 3, 7, 6, '#C9C3D4'); a.rect(8, 3, 7, 1, '#FFFFFF'); a.rect(1, 17, 21, 3, '#A8683F'); a.rect(1, 17, 21, 1, '#C98A54'); poly(a, [(11, 12), (13, 16), (9, 16)], CREAM); a.rect(10, 13, 3, 3, CREAM); return inked(a)


def brown_owl(asleep=False): return owl({'O': INK, 'B': '#8A5B3E', 'C': '#D9A878', 'W': YL, 'Y': YD, 'D': '#5F3D33', 'L': '#B98A5E'}, asleep)


def tarpaulin():
    """Canvas with its seams, for the board beside the library on a Mac."""
    c = ['#3C5A48', '#34503F', '#476A54', '#22362C']; a = Art(126, 256, c[0]); r = random.Random(3)
    for x in range(126):
        for y in range(256):
            if (x + y) % 4 == 0 and (x - y) % 3 == 0: a.px(x, y, c[1])
    for x in (30, 62, 94): a.rect(x, 0, 4, 256, c[1]); a.rect(x, 0, 1, 256, c[3]); a.rect(x + 4, 0, 1, 256, c[2]); [a.rect(x + 2, y, 1, 3, '#8FAE86') for y in range(1, 256, 6)]
    for _ in range(16): a.rect(r.randrange(4, 116), r.randrange(256), r.randrange(4, 12), 1, r.choice([c[1], c[2]]))
    a.rect(0, 0, 2, 256, c[3]); a.rect(124, 0, 1, 256, c[3]); a.rect(125, 0, 1, 256, INK); return a


def ropes(a):
    for x in (12, 82): a.rect(x, 7, 4, 19, '#D8C7A6'); [a.rect(x, y, 4, 1, '#A8926C') for y in range(9, 26, 3)]; a.rect(x - 1, 7, 1, 19, INK); a.rect(x + 4, 7, 1, 19, INK)
    poly(a, [(49, 10), (45, 17), (53, 17)], CORAL); poly(a, [(45, 17), (53, 17), (49, 24)], CREAM)


def drawings():
    lit = GLOW
    for t, n in HOURS.items():
        g = G[t]; evening = lambda a: at(a, t, lit, EVENING)
        yield f'CampFar{n}', far(t); yield f'CampWoods{n}', woods(t); yield f'CampMeadow{n}', meadow(t); yield f'CampEarth{n}', earth(t); yield f'CampEdge{n}', edge(t)
        yield f'CampPine{n}', pine(118, g, 7); yield f'CampPineSmall{n}', pine(72, g, 5); yield f'CampBush{n}', bush(38, g, 6); yield f'CampTuft{n}', cropped(blades(26, 15, g, 4, .9))
        for name, a in (('Tent', tent()), ('Ring', ring()), ('Seat', seat()), ('Pack', pack()), ('Telescope', telescope()), ('Post', post()), ('SlabSmall', slab(188)), ('SlabMedium', slab(212)), ('SlabLarge', slab(252)), ('Owl', brown_owl()), ('OwlAsleep', brown_owl(True))): yield f'Camp{name}{n}', evening(a)
    for f in range(4): yield f'CampFire{f + 1}', flames(26, 34, f, 8)
    for f in range(4): yield f'CampFlies{f + 1}', flies(f)
    for f in range(3): yield f'CampWish{f + 1}', wish(f)
    yield from nightly('CampShelf', ledge(TIMBER, branch)); yield 'CampBoard', plaque(TIMBER); yield 'CampCounter', counter(['#5A3E2A', '#4B3323', '#6B4A30', '#33221A', '#8A6340'])
    yield 'CampAwning', canopy((('#4F7F4A', '#76A55E', '#376138'), (CREAM, '#FFFFFF', '#D8C7A6')), ('#A87C4E', '#D8B07C')); yield 'CampCrate', crate(['#8A6340', '#70502F', '#A87C4E', '#4B3323', '#C99A66'], extra=ropes); yield 'CampCanvas', tarpaulin()
    yield 'CampShade', veil(8, 9, '#0E0A20', lambda k: .42 * (1 - k) ** 1.2)
    for name, a in (('Jar', jar()), ('Compass', compass()), ('Map', chart()), ('Boots', boots()), ('Torch', torch()), ('Kettle', kettle()), ('Ukulele', ukulele()), ('Binoculars', binoculars()), ('Acorn', acorn()), ('Hedgehog', hedgehog()), ('Radio', radio()), ('Canteen', canteen()), ('Mushroom', mushroom()), ('Toadstool', mushroom(18, ('#E0523A', '#B23A32', '#FF9A7A'), False)), ('Den', den())): yield 'Camp' + name, a
