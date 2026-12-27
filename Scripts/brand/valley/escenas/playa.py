"""The beach: a warm sea with a lighthouse far away, palm trees, a castle that
the tide respects and, below, wet sand full of shells and a treasure."""
from .comun import *

SEA = {'dia': ['#2B86AC', '#3AA6BE', '#6FD3CC', '#B9EBDD', '#F8FFF6'], 'tarde': ['#7C4182', '#B45C7C', '#EC9670', '#FFD28A', '#FFF0CC'], 'noche': ['#20275A', '#2D3B78', '#4A67A6', '#8DA6D6', '#C9D8F2']}
SAND = {'dia': ['#F0D59B', '#E3C184', '#FBEBC2', '#CFA768'], 'tarde': ['#E0A274', '#CB8662', '#F6C892', '#AC6C58'], 'noche': ['#6A688F', '#595780', '#8482AA', '#47446C']}
WET = {'dia': ['#7B5A3E', '#6D4E37', '#8F6B49', '#553B2C'], 'tarde': ['#6C4844', '#5E3D3E', '#80584F', '#462C33'], 'noche': ['#42365A', '#382D4E', '#54476B', '#281F3C']}
DRIFT = ['#C9A77C', '#A98660', '#DDBF94', '#7C5C46', '#F1DBB4']
SHELL = ['#F7A6B8', '#D67C94', '#FFD9E0', '#FFF6DF']
AQUA = ['#3FB7B4', '#2A8C90', '#8BE3D6']


# ---------------------------------------------------------------- sea and sand
def sea(t):
    """From the horizon towards us: the dashes grow and spread."""
    c = SEA[t]; r = random.Random(5); a = Tile(TILE_W, 144, c[0])
    for y in range(144):
        k = min(1, y / 120)
        for x in range(TILE_W):
            if k * 1.5 - .25 > BAYER[y % 4, x % 4]: a.px(x, y, c[1])
    a.rect(0, 0, TILE_W, 1, mix(c[0], c[3], .55))
    y = 3.0
    while y < 142:
        n = int(3 + y / 16); step = max(14, int(20 + y * .3)); shift = r.randrange(TILE_W)
        for x in range(0, TILE_W, step):
            if r.random() < .62:
                w = max(2, int(n * r.uniform(.7, 1.6))); col = c[2] if r.random() < .75 else c[3]
                a.rect(x + shift + r.randrange(-4, 5), y, w, 1, col)
                if y > 60: a.rect(x + shift + 2, y + 1, max(1, w - 4), 1, mix(c[1], c[0], .5))
        y += 2.2 + y * .035
    return a


def shallows(t):
    """The last stretch of water, clear, over the sea; its top is woven."""
    c = SEA[t]; a = Art(TILE_W, 26); a.a[..., :3] = hx(c[2])
    for y in range(26):
        for x in range(TILE_W):
            if y / 15 > BAYER[y % 4, x % 4]: a.px(x, y, c[2])
            if 12 < y and (y - 12) / 16 > BAYER[(y + 1) % 4, (x + 2) % 4]: a.px(x, y, mix(c[2], c[3], .6))
    r = random.Random(3)
    for _ in range(26): x, y = r.randrange(TILE_W - 14), r.randrange(6, 24); a.rect(x, y, r.randrange(5, 13), 1, c[3])
    return a


def foam(t, f):
    """The wave that comes in, stays and goes back over the wet sand."""
    c = SEA[t]; s = SAND[t]; a = Art(128, 15); reach = (2, 5, 8)[f]
    for x in range(128):
        m = reach + 1.7 * math.sin(2 * math.pi * 3 * x / 128 + f * .5) + .9 * math.sin(2 * math.pi * 8 * x / 128 + 1)
        a.rect(x, 0, 1, 14, mix(s[1], s[3], .35)); a.px(x, 14, mix(s[1], s[3], .15) if x % 2 else None)
        a.rect(x, 0, 1, int(m), mix(c[2], c[3], .6)); a.rect(x, int(m), 1, 2, c[4]); a.px(x, int(m) + 2, c[4] if (x * 7 + f) % 9 < 4 else mix(s[1], s[3], .6))
        if (x * 5 + f * 3) % 13 < 2 and m > 5: a.px(x, int(m) - 3, c[4])
    return a


def sand(t):
    """Ripples left by the wind, a few grains and what the sea forgot."""
    c = SAND[t]; r = random.Random(12); a = Tile(TILE_W, 128, c[0])
    for _ in range(46):
        x, y, n = r.randrange(TILE_W), r.randrange(128), r.randrange(9, 26)
        for q in range(n): yy = y + round(1.2 * math.sin(q * .42)); a.px(x + q, yy, c[1]); a.px(x + q, yy - 1, mix(c[0], c[2], .8)) if 2 < q < n - 2 else None
    grains(a, [c[1], c[2], c[3]], 190, 8, (1, 1))
    for x, y in ((30, 22), (150, 60), (90, 100), (222, 30), (196, 108)): a.rect(x, y, 3, 2, c[3]); a.rect(x, y, 2, 1, c[2])
    return a


# ---------------------------------------------------------------- palm trees
def palm(w, h, crown, lean, seed, size):
    """A curved trunk with its rings and a crown of combed leaves."""
    g = ['#134A3C', '#1C6B45', '#2F9450', '#59B84C', '#9AD850', '#D2EE74']; a = Art(w, h); cx, cy = crown; base = cx + lean
    for y in range(cy, h):
        k = (y - cy) / (h - cy); x = cx + lean * (1 - (1 - k) ** 1.8); n = 2.6 + 1.7 * k + (1.8 if y > h - 5 else 0)
        for q in range(int(round(x - n)), int(round(x + n))): d = (q - x) / n; a.px(q, y, '#C68F5C' if d < -.4 else '#A56E48' if d < .35 else '#7A4C3A')
        if (y - cy) % 6 == 5: a.rect(round(x - n), y, round(2 * n), 1, '#6A4034'); a.px(round(x - n), y, '#8A5840')
    def leaf(dx, rise, drop, tone):
        n = int(math.hypot(dx, rise + abs(drop)) * 1.5); s = 1 if dx > 0 else -1
        for q in range(n):
            k = q / (n - 1); x = cx + dx * k; y = cy - 4 * rise * k * (1 - k) + drop * k * k; wide = size * .23 * math.sin(math.pi * min(1, k * .86 + .14)) ** .75
            if (q // 2) % 3 == 0: wide *= .55
            for j in range(int(wide) + 1): a.px(x + s * j * .55, y + j, g[min(5, tone + 1)] if j < 1 else g[tone] if j < wide * .6 else g[tone - 1])
    S = size
    for dx, rise, drop in ((-.62, .34, .50), (.60, .32, .56), (-.16, .42, -.18)): leaf(dx * S, rise * S, drop * S, 2)
    for dx, rise, drop in ((-.98, .26, .34), (.98, .24, .36), (.34, .44, -.12), (-.78, .40, -.06)): leaf(dx * S, rise * S, drop * S, 3)
    for dx, rise, drop in ((.80, .36, -.02), (-.40, .20, .62), (.36, .16, .66)): leaf(dx * S, rise * S, drop * S, 4 if dx > .5 else 3)
    for x, y in ((-3, 2), (3, 3), (0, 5)): disc(a, cx + x, cy + y, 3, '#5A3533'); disc(a, cx + x, cy + y, 2, '#8A5840'); a.px(cx + x - 1, cy + y - 1, '#C68F5C')
    return a.outline(g[0])


def tuft():
    """Dune grass."""
    a = Art(26, 17); r = random.Random(6)
    for i in range(13):
        x = 4 + i * 1.5; tip = x + (i - 6) * 1.1; h = r.randrange(8, 16)
        for y in range(h): k = y / h; a.px(tip + (x - tip) * k + .3, 17 - h + y, ('#8FB24A', '#6D9440', '#B9D35F')[i % 3])
    return a


# ---------------------------------------------------------------- far away
def island():
    """An islet with its lighthouse."""
    a = Art(66, 42)
    for x in range(66):
        h = 7 * math.sin(math.pi * x / 65) ** .6 + 2 * math.sin(x * .5); t = int(41 - h); a.rect(x, t, 1, 42 - t, '#7C8C8E'); a.rect(x, t, 1, 2, '#5DA95A'); a.px(x, t, '#9AD850')
        if x % 9 < 4: a.rect(x, t + 4, 1, 4, '#5F6F78')
    a.rect(37, 6, 12, 30, INK)
    for y in range(8, 36):
        n = 4 if y < 20 else 5; a.rect(43 - n, y, 2 * n, 1, CREAM if (y - 8) // 5 % 2 else CORAL); a.rect(43 + n - 3, y, 3, 1, '#D8C7A6' if (y - 8) // 5 % 2 else CORALD)
    a.rect(37, 6, 12, 2, INK); a.rect(39, 1, 8, 6, INK); a.rect(40, 2, 6, 4, YL); a.rect(41, 0, 4, 1, CORALD); a.rect(40, 1, 6, 1, CORAL); a.rect(41, 28, 3, 7, INK)
    a.blit(sprite(["..L.L..", ".LGLGL.", "LG.T.GL", "...T...", "...T...", "...T..."], {'L': '#9AD850', 'G': '#2F9450', 'T': '#7A4C3A'}), 14, 28)
    a.rect(24, 32, 9, 5, '#F3E3BE'); a.rect(23, 30, 11, 2, CORALD); a.rect(27, 34, 2, 3, '#7A4C3A'); return a


def beam(f):
    """The light of the lighthouse going round."""
    a = Art(84, 13); c = 42
    for x in range(84):
        d = abs(x - c); side = x > c
        if (f == 0 and side) or (f == 1 and not side):
            n = d * .14
            for y in range(int(6 - n), int(7 + n) + 1): soft_px(a, x, y, YL, max(0, 170 - d * 4)) if (x + y) % 2 or d < 12 else None
    disc(a, c, 6, 2, '#FFFFFF'); return a


def soft_px(a, x, y, c, alpha):
    if 0 <= x < a.w and 0 <= y < a.h and a.a[y, x, 3] < alpha: a.a[y, x] = (*hx(c), int(alpha))


def gull(f):
    w = {'W': '#FFFFFF', 'g': '#C9D6DC', 'k': INK, 'y': Y}
    return sprite([["kk.........kk", ".gWW.....WWg.", "..gWWW.WWWg..", "....WWWWWyy..", ".....gWWg...."], [".............", ".....WWW.....", "kgWWWWWWWWWgk", "...gWWWWWyy..", ".....gWg....."]][f], w)


# ---------------------------------------------------------------- on the sand
def crab(f):
    rows = [["R.R.......R.R", "RRR.......RRR", ".R..W...W..R.", ".RR.O...O.RR.", "..RRRRRRRRR..", ".RRHHRRRRRDR.", ".RRRRRRRRRDD.", "..DRRRRRRDD..", ".R.R.....R.R.", "R..R.....R..R"], ["R.R.......R.R", "RRR.......RRR", ".R..W...W..R.", ".RR.O...O.RR.", "..RRRRRRRRR..", ".RRHHRRRRRDR.", ".RRRRRRRRRDD.", "..DRRRRRRDD..", "..RR.....RR..", "..R.R...R.R.."]][f]
    return grow(sprite(rows, {'R': CORAL, 'H': '#FFB48E', 'D': CORALD, 'W': '#FFFFFF', 'O': INK})).outline(INK)


def castle():
    s = ['#EBC988', '#CFA768', '#FBEBC2', '#A8804F']; a = Art(64, 46)
    def tower(x, y, w, h):
        a.rect(x, y, w, h, s[0]); a.rect(x, y, 2, h, s[2]); a.rect(x + w - 3, y, 3, h, s[1])
        for q in range(x, x + w, 4): a.rect(q, y - 3, 2, 3, s[0]); a.px(q, y - 3, s[2])
        for q in range(y + 5, y + h, 6): a.rect(x + 3 + q % 5, q, 3, 1, s[1])
    tower(17, 20, 30, 24); tower(6, 15, 13, 29); tower(45, 15, 13, 29); tower(25, 9, 14, 20)
    a.rect(28, 32, 8, 12, s[3]); a.rect(29, 31, 6, 1, s[3]); a.rect(30, 14, 3, 5, s[3]); a.rect(11, 21, 3, 5, s[3]); a.rect(50, 21, 3, 5, s[3])
    for x in range(1, 63): h = int(3 + 2 * math.sin(x * .4)); a.rect(x, 46 - h, 1, h, s[0]); a.px(x, 46 - h, s[2])
    a.outline(s[3]); a.rect(32, 0, 1, 7, INK); a.rect(33, 0, 7, 4, CORAL); a.rect(33, 3, 5, 1, CORALD)
    a.blit(sprite([".P.P.", "PWPWP", "PPPPP", ".PPP."], {'P': SHELL[0], 'W': SHELL[2]}), 36, 24); return a


def parasol():
    """Shade for two, with its towel."""
    a = Art(86, 74); a.rect(41, 6, 4, 62, INK); a.rect(42, 6, 2, 62, CREAM); a.rect(43, 6, 1, 62, '#D8C7A6')
    for x in range(-40, 41):
        t = int(24 - 21 * math.sqrt(max(0, 1 - (x / 41) ** 2))); k = int((math.asin(max(-1, min(1, x / 41))) / math.pi + .5) * 8); c = ((CORAL, CORALD, '#FF9A70'), (CREAM, '#E3D3AE', '#FFFFFF'))[k % 2]
        b = 27 + (2 if (x + 40) % 10 in (3, 4, 5, 6) else 0); a.rect(43 + x, t, 1, b - t, c[0]); a.rect(43 + x, t, 1, 2, c[2]); a.rect(43 + x, b - 4, 1, 4, c[1])
    a.rect(41, 0, 5, 4, INK); a.rect(42, 1, 3, 2, Y); a.outline(INK)
    for y in range(9): a.rect(14 + (8 - y), 65 + y, 56, 1, (AQUA[0], CREAM)[(y // 3) % 2])
    for x in range(14, 23): a.px(x + 8 - (x - 14), 65 + x - 14, AQUA[1])
    a.rect(50, 63, 15, 5, INK); a.rect(51, 63, 13, 4, CREAM); a.rect(51, 66, 13, 1, '#D8C7A6'); return a


def chair():
    a = Art(48, 42)
    for q in range(40): x, y = 4 + q * .55, 2 + q * .85; a.rect(x, y, 3, 2, '#7A4C3A')
    for q in range(30): a.rect(9 + q * 1.1, 39 - q * .62, 3, 2, '#A56E48')
    for q in range(34): x = 5 + q * .52; y = 3 + q * .74; a.rect(x + 2, y, 9 - q * .02, 2, (AQUA[0], CREAM, AQUA[0], CORAL)[(q // 5) % 4])
    for q in range(20): a.rect(23 + q, 27 - q * .1, 2, 4, (AQUA[0], CREAM, AQUA[0], CORAL)[(q // 4) % 4])
    a.rect(41, 24, 3, 17, '#7A4C3A'); return a.outline(INK)


def surfboards():
    a = Art(44, 76)
    for cx, lean, c, d, l, band in ((14, -3, Y, YD, YL, CORAL), (30, 4, AQUA[0], AQUA[1], AQUA[2], CREAM)):
        for y in range(72):
            k = y / 71; n = 7.2 * math.sin(math.pi * (.06 + .8 * k)) ** .55; x = cx + lean * (k - .5) * 2
            for q in range(int(round(x - n)), int(round(x + n)) + 1): e = (q - x) / n; a.px(q, 2 + y, l if e < -.55 else d if e > .6 else c)
            if 22 < y < 27 or 30 < y < 33: a.rect(round(x - n), 2 + y, 2 * round(n), 1, band)
            if y > 4: a.px(round(x), 2 + y, mix(c, INK, .3))
        o = Art(44, 76); o.a = a.a.copy()
    a.outline(INK)
    for x in range(44): h = int(3 + 3 * math.sin(math.pi * x / 43) + math.sin(x * .8)); a.rect(x, 76 - h, 1, h, '#F0D59B'); a.px(x, 76 - h, '#FBEBC2')
    return a


def ball_beach():
    a = Art(21, 21)
    for y in range(-9, 10):
        for x in range(-9, 10):
            if x * x + y * y <= 84: an = (math.atan2(y + 4, x + 3) / math.pi + 1) * 3; a.px(10 + x, 10 + y, (CORAL, CREAM, Y, CREAM, AQUA[0], CREAM)[int(an) % 6])
            if x * x + y * y <= 84 and x + y > 8: a.px(10 + x, 10 + y, mix('#%02x%02x%02x' % tuple(a.a[10 + y, 10 + x, :3]), INK, .22))
    disc(a, 7, 6, 2, '#FFFFFF'); return a.outline(INK)


def bucket():
    a = Art(34, 24); a.rect(3, 8, 18, 3, INK)
    for y in range(14): n = 8 - y // 5; a.rect(12 - n, 9 + y, 2 * n, 1, AQUA[0]); a.rect(12 - n, 9 + y, 2, 1, AQUA[2]); a.rect(12 + n - 3, 9 + y, 3, 1, AQUA[1])
    a.rect(3, 8, 18, 2, AQUA[2]); star5(a, 12, 16, Y, 3)
    for q in range(17): an = math.pi * q / 16; a.px(12 - 9 * math.cos(an), 8 - 7 * math.sin(an), CREAM)
    for q in range(12): a.rect(22 + q * .5, 20 - q * 1.2, 2, 2, Y)
    a.rect(20, 17, 5, 5, CORAL); a.outline(INK); return a


def star5(a, cx, cy, c, r, d=None):
    for y in range(-r - 1, r + 2):
        for x in range(-r - 1, r + 2):
            an = math.atan2(y, x); rr = r * (.66 + .4 * math.cos(5 * (an + math.pi / 2)))
            if math.hypot(x, y) <= rr + .25: a.px(cx + x, cy + y, d if d and x + y > r * .35 else c)


def starfish(r=8, c=CORAL, d=CORALD, l='#FFB48E'):
    a = Art(2 * r + 5, 2 * r + 5); star5(a, r + 2, r + 2, c, r, d)
    for i in range(5):
        an = -math.pi / 2 + i * 2 * math.pi / 5
        for q in range(1, int(r * .8), 2): a.px(r + 2 + q * math.cos(an), r + 2 + q * math.sin(an), l)
    return cropped(grow(a).outline(INK))


def scallop(c=SHELL):
    a = Art(21, 19)
    for y in range(-14, 1):
        for x in range(-9, 10):
            if (x / 9.2) ** 2 + ((y + 5) / 9.2) ** 2 <= 1 and abs(x) < 12 + y * .9:
                an = math.atan2(x, -(y - 5)); a.px(10 + x, 15 + y, c[1] if int((an + 3) * 6.5) % 2 else c[0])
                if y < -11: a.px(10 + x, 15 + y, c[2])
    a.rect(6, 14, 9, 3, c[1]); a.rect(7, 14, 6, 1, c[2]); return cropped(grow(a).outline(INK))


def conch():
    a = Art(34, 24); c = ['#F4C58E', '#D8955C', '#FFE6BE', '#F7A6B8']
    for q in range(26):
        k = q / 25; n = 9 * math.sin(math.pi * min(1, .1 + k * .75)) + 1; x = 3 + q
        for y in range(int(12 - n), int(12 + n)): a.px(x, y, c[2] if y < 12 - n * .35 else c[0] if y < 12 + n * .4 else c[1])
        if q % 5 == 4: a.rect(x, 12 - n, 1, 2 * n, c[1])
    for y in range(-6, 7):
        for x in range(-7, 5):
            if (x / 7) ** 2 + (y / 5.5) ** 2 <= 1: a.px(23 + x, 15 + y, c[3] if (x / 5) ** 2 + (y / 3.8) ** 2 <= 1 else c[2])
    for q in (8, 13, 18): a.rect(q, 1 + abs(q - 14) // 3, 2, 3, c[1])
    return cropped(grow(a).outline(INK))


def message():
    """A bottle that comes from far away, half full of sea light."""
    a = Art(40, 17); g = ['#7CCFB4', '#4DA68F', '#C8F3DE']; a.rect(8, 3, 26, 12, g[0]); a.rect(7, 4, 1, 10, g[0]); a.rect(6, 5, 1, 8, g[0]); a.rect(34, 5, 5, 8, g[0]); a.rect(8, 13, 26, 2, g[1]); a.rect(9, 4, 22, 1, g[2])
    a.rect(1, 6, 6, 6, '#C68F5C'); a.rect(1, 6, 6, 1, '#E3AE72'); a.rect(13, 6, 17, 6, CREAM); a.rect(13, 10, 17, 2, '#E3D3AE'); a.rect(20, 5, 3, 8, CORAL); a.rect(14, 5, 1, 7, '#D8C7A6'); return cropped(grow(a).outline(INK))


def coconut():
    a = Art(26, 34); ball(a, 12, 21, 10, '#5A3533', '#7A4C3A', '#A56E48'); a.rect(3, 13, 19, 3, INK); a.rect(4, 13, 17, 2, CREAM); a.rect(6, 14, 13, 1, '#D8F4FA')
    for q in range(13): a.px(15 + q * .4, 13 - q, CORAL if q % 4 < 2 else CREAM); a.px(16 + q * .4, 13 - q, CORAL if q % 4 < 2 else CREAM)
    a.rect(4, 4, 1, 10, '#C68F5C')
    for q in range(-5, 6): a.rect(5 + q, 5 - int(math.sqrt(max(0, 27 - q * q)) * .7), 1, int(math.sqrt(max(0, 27 - q * q)) * .7) + 1, ('#FF6FA8', Y)[(q + 6) // 3 % 2])
    return cropped(grow(a).outline(INK))


def buoy():
    a = Art(26, 38); a.rect(12, 0, 2, 7, '#8D86A0'); a.rect(10, 1, 6, 5, Y); a.rect(10, 1, 6, 1, '#FFFFFF')
    for y in range(18): n = 4 + int(y * .32); a.rect(13 - n, 7 + y, 2 * n, 1, CORAL if (y // 6) % 2 == 0 else CREAM); a.rect(13 + n - 3, 7 + y, 3, 1, CORALD if (y // 6) % 2 == 0 else '#D8C7A6')
    a.rect(1, 25, 24, 6, CORAL); a.rect(1, 25, 24, 1, '#FF9A70'); a.rect(2, 31, 22, 4, CORALD); a.rect(5, 35, 16, 2, '#8F3428'); return cropped(grow(a).outline(INK))


def toy_lighthouse():
    a = Art(24, 44); a.rect(8, 1, 8, 2, CORALD); a.rect(9, 0, 6, 1, CORALD); a.rect(8, 3, 8, 6, YL); a.rect(9, 4, 2, 4, '#FFFFFF'); a.rect(6, 9, 12, 2, '#6E6789')
    for y in range(27): n = 5 + y // 9; a.rect(12 - n, 11 + y, 2 * n, 1, CREAM if (y // 5) % 2 else CORAL); a.rect(12 + n - 3, 11 + y, 3, 1, '#D8C7A6' if (y // 5) % 2 else CORALD)
    a.rect(10, 29, 4, 9, '#5E3430'); a.rect(2, 38, 20, 5, '#8D99A0'); a.rect(2, 38, 20, 1, '#C2CDD2'); return cropped(grow(a).outline(INK))


def goggles():
    a = Art(38, 26); a.rect(2, 4, 28, 14, CORAL); a.rect(3, 3, 26, 1, '#FF9A70'); a.rect(3, 18, 26, 1, CORALD); a.rect(4, 6, 24, 10, INK); a.rect(5, 7, 10, 8, '#8BE3E6'); a.rect(17, 7, 10, 8, '#8BE3E6'); a.rect(6, 8, 4, 1, '#FFFFFF'); a.rect(18, 8, 4, 1, '#FFFFFF'); a.rect(14, 12, 4, 6, CORAL)
    a.rect(32, 0, 3, 20, Y); a.rect(32, 0, 3, 4, CORALD); a.rect(26, 20, 9, 3, Y); a.rect(24, 19, 4, 4, INK); return cropped(grow(a).outline(INK))


def ring():
    a = Art(33, 33)
    for y in range(-15, 16):
        for x in range(-15, 16):
            d = math.hypot(x, y)
            if 6.2 <= d <= 14.6: k = int((math.atan2(y, x) / math.pi + 1) * 4 + .25) % 2; a.px(16 + x, 16 + y, (CORAL if k else CREAM) if d < 12.4 or x + y < 4 else (CORALD if k else '#D8C7A6'))
            if 8 <= d <= 9.4 and x + y < -4: a.px(16 + x, 16 + y, '#FFFFFF')
    return cropped(a.outline(INK))


def anchor(c=('#8D99A0', '#66727C', '#C2CDD2')):
    a = Art(33, 38)
    for y in range(-4, 5):
        for x in range(-4, 5):
            if 5 <= x * x + y * y <= 18: a.px(16 + x, 5 + y, c[0])
    a.rect(15, 9, 4, 25, c[0]); a.rect(15, 9, 1, 25, c[2]); a.rect(8, 12, 18, 3, c[0]); a.rect(8, 12, 18, 1, c[2])
    for q in range(-13, 14): y = 34 - (q * q) * .06; a.rect(16 + q, y - 2, 2, 4, c[0] if q < 6 else c[1])
    for s in (-1, 1):
        for q in range(6): a.rect(16 + s * 13 - (q if s < 0 else 0) * 0 - 2 + (q // 2) * s * -1, 21 + q, 5 - q // 2, 1, c[1])
    return cropped(grow(a).outline(INK))


def shades():
    a = Art(30, 13); a.rect(1, 1, 27, 2, CORAL)
    for x in (2, 16): a.rect(x, 2, 11, 7, INK); a.rect(x + 1, 3, 9, 5, '#4A3270'); a.rect(x + 2, 9, 7, 1, INK); a.rect(x + 2, 4, 3, 1, '#C9B6FF'); a.px(x + 6, 5, '#C9B6FF')
    a.rect(1, 3, 1, 3, CORAL); a.rect(27, 3, 1, 3, CORAL); a.rect(13, 3, 3, 1, CORAL); return cropped(grow(a).outline(INK))


def ship_bottle():
    a = Art(44, 24); a.rect(3, 4, 30, 15, '#CFEFF2'); a.rect(1, 6, 2, 11, '#CFEFF2'); a.rect(33, 7, 8, 9, '#CFEFF2'); a.rect(41, 8, 3, 7, '#C68F5C'); a.rect(3, 15, 30, 4, AQUA[0]); a.rect(3, 15, 30, 1, '#FFFFFF'); a.rect(4, 5, 24, 1, '#FFFFFF')
    a.rect(11, 14, 14, 2, '#7A4C3A'); a.rect(12, 16, 12, 1, '#7A4C3A'); a.rect(17, 6, 1, 8, '#7A4C3A'); a.rect(13, 7, 4, 6, CREAM); a.rect(18, 8, 5, 5, CORAL); a.rect(6, 19, 4, 4, '#A56E48'); a.rect(26, 19, 4, 4, '#A56E48'); return cropped(grow(a).outline(INK))


def treasure():
    """The chest nobody has found, open and shining."""
    a = Art(78, 60); w = ['#A8683F', '#8A5037', '#C98A54', '#5E3430', '#E3AE72']; r = random.Random(4)
    for x in range(70): t = int(20 - 17 * math.sqrt(max(0, 1 - ((x - 34.5) / 36) ** 2))); a.rect(4 + x, t, 1, 24 - t, w[1]); a.rect(4 + x, t, 1, 2, w[2])
    a.rect(6, 18, 66, 9, '#3D2430')
    for x in (12, 36, 60): a.rect(x, 2, 6, 22, Y); a.rect(x, 2, 1, 22, YL); a.rect(x + 5, 2, 1, 22, YD)
    for x in range(8, 70): h = 5 + 5 * math.sin(math.pi * (x - 8) / 62) + 1.5 * math.sin(x * .9); a.rect(x, 28 - h, 1, h + 2, Y)
    for _ in range(36): x, y = r.randrange(9, 66), r.randrange(19, 28); a.rect(x, y, 3, 1, YL if r.random() < .6 else YD); a.px(x, y + 1, YD)
    for x, y, c in ((18, 17, CORAL), (44, 14, AQUA[0]), (57, 19, '#A98BFF'), (31, 14, '#FF6FA8')): a.rect(x, y, 5, 5, INK); a.rect(x + 1, y + 1, 3, 3, c); a.px(x + 1, y + 1, '#FFFFFF')
    a.blit(wood(72, 28, w, 6, 9), 3, 28); a.rect(3, 28, 72, 1, w[4])
    for x in (8, 35, 64): a.rect(x, 28, 7, 28, Y); a.rect(x, 28, 1, 28, YL); a.rect(x + 6, 28, 1, 28, YD)
    a.rect(33, 32, 11, 12, INK); a.rect(34, 33, 9, 10, YL); a.rect(37, 35, 3, 3, INK); a.rect(38, 38, 1, 3, INK); a.outline(INK)
    for x, y in ((2, 56), (70, 55), (74, 57)): a.rect(x, y, 4, 3, INK); a.rect(x, y, 3, 2, Y)
    return a


# ---------------------------------------------------------------- the shelves
def wet(t):
    """Damp sand in layers, with shells and pebbles inside."""
    c = WET[t]; a = strata(c, 14); k = {'dia': .12, 'tarde': .25, 'noche': .45}[t]
    small = [at(cropped(x), t) for x in (scallop(), starfish(4))]
    for x, y in ((40, 34), (206, 98), (120, 170), (66, 226)):
        s = sprite([".aaa.", "abaca", "bacab", ".bbb.", "..b.."], {'a': mix(SHELL[0], c[0], k + .1), 'b': mix(SHELL[1], c[0], k + .1), 'c': mix(SHELL[2], c[0], k)}); a.blit(s, x, y)
    for x, y in ((160, 40), (24, 130), (228, 206)):
        s = Art(9, 9); star5(s, 4, 4, mix(CORAL, c[0], k + .15), 4); a.blit(s, x, y)
    r = random.Random(2)
    for _ in range(11):
        x, y, w = r.randrange(6, 240), r.randrange(6, 246), r.randrange(4, 8); s = Art(w, max(3, w * 2 // 3)); s.rect(0, 0, w, s.h, mix('#9AA5A6', c[0], k + .2)); s.rect(1, 0, w - 2, 1, mix('#C2CDD2', c[0], k + .1)); s.rect(0, s.h - 1, w, 1, c[3])
        for q in ((0, 0), (w - 1, 0)): s.a[q[1], q[0], 3] = 0
        a.blit(s, x, y)
    return a


def rope(a):
    """Driftwood tied with rope."""
    for x in (28, 124, 214):
        for q in range(4): a.rect(x + q * 2, 0, 1, 9, '#F1DBB4'); a.rect(x + q * 2 + 1, 0, 1, 9, '#B08E62')
        a.rect(x - 1, 0, 1, 10, INK); a.rect(x + 8, 0, 1, 10, INK)
    a.blit(sprite([".aa.", "abab", "baba", ".bb."], {'a': SHELL[0], 'b': SHELL[1]}), 70, 3); s = Art(7, 7); star5(s, 3, 3, CORAL, 3); a.blit(s, 172, 2)


def float_lamp():
    """A glass float in its net, with a light inside."""
    a = Art(19, 26); a.rect(9, 0, 1, 6, INK); ball(a, 9, 14, 7, '#1F8F8C', '#5FD9C8', '#D8FFF4')
    for q in range(-6, 7, 4):
        for y in range(-7, 8):
            x = q * math.sqrt(max(0, 1 - (y / 8) ** 2)) * 1.2
            if x * x + y * y <= 50: a.px(9 + x, 14 + y, '#C68F5C')
    a.rect(3, 14, 13, 1, '#C68F5C'); a.rect(6, 6, 7, 2, INK); a.rect(7, 6, 5, 1, '#C68F5C'); a.rect(7, 11, 3, 2, '#FFFFFF'); a.rect(8, 22, 3, 3, '#C68F5C'); return a


def pallet(w):
    """The raft the television came on."""
    a = Art(w, 18); a.rect(1, 0, w - 2, 9, INK); a.rect(0, 1, w, 8, INK); a.blit(wood(w - 2, 7, DRIFT, 9), 1, 1); a.rect(2, 1, w - 4, 1, DRIFT[4])
    for x in range(20, w - 12, 34): a.rect(x, 1, 1, 7, DRIFT[3])
    for x in range(6, w - 14, max(22, (w - 26) // 6)):
        disc(a, x + 6, 12, 6, INK); disc(a, x + 6, 12, 5, DRIFT[1]); disc(a, x + 6, 12, 3, DRIFT[0]); disc(a, x + 6, 12, 1, DRIFT[3])
    for x in (12, w - 22):
        for q in range(4): a.rect(x + q * 2, 0, 1, 9, '#F1DBB4'); a.rect(x + q * 2 + 1, 0, 1, 9, '#B08E62')
    return a


def hut(a):
    for x in range(10, 126, 21):
        for y in (8, 136): a.rect(x, y, 2, 2, '#1F6E78')


def net(a):
    """A bit of net on the crate."""
    for x in range(12, 60):
        for y in range(8, 24):
            if (x + y) % 6 == 0 or (x - y) % 6 == 0: a.px(x, y, '#F1DBB4')
    a.blit(starfish(5), 66, 9)


def drawings():
    for t, n in HOURS.items():
        yield f'BeachSea{n}', sea(t); yield f'BeachShallows{n}', shallows(t); yield f'BeachSand{n}', sand(t); yield f'BeachWet{n}', wet(t)
        for f in range(3): yield f'BeachFoam{f + 1}{n}', foam(t, f)
        yield f'BeachEdge{n}', border((SAND[t][0], SAND[t][2], SAND[t][3]), wet(t), turf)
    for name, a in (('PalmTall', palm(100, 176, (56, 38), -26, 1, 46)), ('PalmSmall', palm(84, 112, (40, 32), 16, 2, 38)), ('Island', island()), ('Castle', castle()), ('Parasol', parasol()), ('Surf', surfboards()), ('Chair', chair())):
        yield from hourly('Beach' + name, a, (YL,) if name == 'Island' else ())
    for name, a in (('RaftSmall', pallet(188)), ('RaftMedium', pallet(212)), ('RaftLarge', pallet(252)), ('Shelf', ledge(DRIFT, rope)), ('Tuft', tuft())): yield from nightly('Beach' + name, a)
    yield 'BeachBeam1', beam(0); yield 'BeachBeam2', beam(1); yield 'BeachGull1', gull(0); yield 'BeachGull2', gull(1); yield 'BeachCrab1', crab(0); yield 'BeachCrab2', crab(1)
    yield 'BeachBall', ball_beach(); yield 'BeachBucket', bucket(); yield 'BeachStar', starfish(6); yield 'BeachStarBig', starfish(9, Y, YD, YL); yield 'BeachScallop', scallop(); yield 'BeachConch', conch(); yield 'BeachMessage', message(); yield 'BeachCoconut', coconut()
    yield 'BeachBuoy', buoy(); yield 'BeachLighthouse', toy_lighthouse(); yield 'BeachGoggles', goggles(); yield 'BeachRing', ring(); yield 'BeachAnchor', anchor(); yield 'BeachShades', shades(); yield 'BeachShip', ship_bottle(); yield 'BeachTreasure', treasure()
    yield 'BeachShade', veil(8, 9, '#22142A', lambda k: .42 * (1 - k) ** 1.2); yield 'BeachFloat', float_lamp(); yield 'BeachBoard', plaque(['#1F6F7B', '#185C68', '#338F98', '#124650', '#6FCBC6']); yield 'BeachCrate', crate(DRIFT, extra=net)
    yield 'BeachAwning', canopy((('#3FB7B4', '#8BE3D6', '#2A8C90'), (CREAM, '#FFFFFF', '#D8C7A6')), ('#C68F5C', '#E3AE72')); yield 'BeachCounter', counter(['#2A7482', '#236571', '#3A8C98', '#1A505C', '#5FBEC6']); yield 'BeachBoards', sidebar(['#3E9AA6', '#348894', '#58B4BC', '#26707E', '#8BE3D6'], extra=hut)
