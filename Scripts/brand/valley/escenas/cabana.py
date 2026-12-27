"""The cabin in the snow: logs, a fire that never goes out, the snowfall behind
the glass and, below, blue ice with its crystals and somebody asleep in it."""
from .comun import *

LOG = ['#B07346', '#95593A', '#CB9160', '#5E3830', '#E6B47E']
PLANK = ['#9C6442', '#855238', '#B57C52', '#4F3030', '#CC9666']
STONE = ['#8D8794', '#726B7E', '#B1ABB6', '#40374F']
RED = ['#B23A32', '#8E2C2E', '#D35B45', '#5E2028', '#F08466']
SNOW = {'dia': ['#F6FBFF', '#CFE3F0', '#A5C6DC'], 'tarde': ['#FBE3D2', '#DDAFB4', '#A77C9C'], 'noche': ['#B4C2E6', '#7F90C6', '#515F9A']}
ICE = {'dia': ['#33698F', '#2B5B80', '#4E8FB5', '#204666'], 'tarde': ['#4A4F82', '#3F4373', '#7C76AC', '#2F3059'], 'noche': ['#26315F', '#1F2850', '#47568F', '#171E3E']}


# ---------------------------------------------------------------- the room
def logs(w, h, c, seed, tall=16):
    """Round logs, one over another."""
    r = random.Random(seed); a = Tile(w, h, c[0]); tones = [c[3], c[1], c[0], c[2], c[2], mix(c[2], c[0], .5)] + [c[0]] * (tall - 11) + [mix(c[0], c[1], .5), c[1], c[1], mix(c[1], c[3], .5), c[3]]
    for y in range(h): a.rect(0, y, w, 1, tones[y % tall])
    for k in range(h // tall):
        for _ in range(w // 16): x, y, n = r.randrange(w), k * tall + r.randrange(3, tall - 3), r.randrange(6, 22); a.rect(x, y, n, 1, c[1] if r.random() < .7 else c[2])
        for _ in range(w // 110 + 1):
            x, y = r.randrange(w), k * tall + tall // 2 - 1; a.rect(x - 2, y - 2, 9, 1, c[1]); a.rect(x - 2, y + 3, 9, 1, c[1]); a.rect(x - 3, y - 1, 1, 4, c[1]); a.rect(x + 7, y - 1, 1, 4, c[1]); a.rect(x, y - 1, 5, 4, c[1]); a.rect(x + 1, y, 3, 2, c[3])
    return a


def boards(w, h, c, seed):
    """The floor, seen from in front: the boards come towards us."""
    r = random.Random(seed); a = Tile(w, h, c[0]); y = 0
    for k, n in enumerate((9, 11, 13, 15, 16)):
        t = mix(c[0], c[1], (0, .35, .1, .45, .2)[k]); a.rect(0, y, w, n, t); a.rect(0, y, w, 1, c[2]); a.rect(0, y + n - 1, w, 1, c[3])
        for _ in range(9): a.rect(r.randrange(w), y + r.randrange(2, n - 2), r.randrange(6, 20), 1, c[1] if r.random() < .7 else c[2])
        for x in ((k * 71 + 20) % w, (k * 71 + 148) % w): a.rect(x, y, 1, n, c[3]); a.rect(x + 1, y + 1, 1, n - 2, c[2]); a.px(x - 3, y + n // 2, c[3]); a.px(x + 4, y + n // 2, c[3])
        y += n
    return a


def footing(c):
    a = Art(64, 9); a.rect(0, 0, 64, 9, INK); a.rect(0, 1, 64, 6, c[0]); a.rect(0, 1, 64, 1, c[4]); a.rect(0, 5, 64, 2, c[1]); a.rect(0, 7, 64, 1, c[3])
    for x in (9, 40): a.rect(x, 3, 11, 1, c[1])
    return a


def snow_pine(h, t, seed): return snowed(pine(h, TIMES[t]['g'], seed), SNOW[t], 2, seed)


GLASS = (6, 5, 72, 44)


def window(t):
    """The valley under the snow."""
    x0, y0, w, h = GLASS; s = SNOW[t]; T = dict(TIMES[t]); v = Art(w, h + 8); sky(v, 30, T['sky'])
    sx, sy = 54, 11; disc(v, sx, sy, 7, T['sun'][0])
    if t == 'noche':
        for q in ((8, 5), (20, 12), (33, 4), (43, 16), (66, 20), (27, 18), (12, 17)): v.px(*q, CREAM)
    mountains(v, 33, [(14, 24, 24), (46, 17, 22), (70, 22, 22)], (T['far'][0], T['far'][1], s[0]), 4, .62)
    for x in range(w):
        a, b = int(31 + 2.5 * math.sin(x * .09 + 1)), int(37 + 2.2 * math.sin(x * .12 + 3)); v.rect(x, a, 1, 20, s[1]); v.px(x, a, s[0]); v.rect(x, b, 1, 20, s[0]); v.px(x, b + 5, s[1]) if x % 7 < 3 else None
    for x, y, n in ((3, 14, 26), (17, 20, 20), (60, 17, 24), (50, 24, 15), (32, 27, 11)): v.blit(snow_pine(n, t, n), x, y)
    a = Art(84, 62); a.rect(1, 0, 82, 56, INK); a.blit(wood(80, 54, LOG, 6), 2, 1); a.rect(2, 1, 80, 1, LOG[4]); a.rect(2, 1, 1, 54, LOG[2]); a.rect(81, 1, 1, 54, LOG[3]); a.rect(x0 - 1, y0 - 1, w + 2, h + 2, INK)
    glass = Art(w, h); glass.blit(v, 0, 0); a.blit(glass, x0, y0)
    a.rect(x0 + w // 2 - 2, y0, 4, h, INK); a.rect(x0 + w // 2 - 1, y0, 2, h, LOG[2]); a.rect(x0, y0 + h // 2 - 2, w, 4, INK); a.rect(x0, y0 + h // 2 - 1, w, 2, LOG[2])
    # frost in the corners and snow on the sill
    for cx, cy, dx, dy in ((x0, y0, 1, 1), (x0 + w - 1, y0, -1, 1), (x0, y0 + h - 1, 1, -1), (x0 + w - 1, y0 + h - 1, -1, -1)):
        for p in range(9):
            for q in range(9 - p):
                if p + q < 5 or (p + q) % 2 == 0: a.px(cx + dx * p, cy + dy * q, s[0] if p + q < 5 else s[1])
    a.rect(0, 53, 84, 7, INK); a.rect(1, 54, 82, 5, LOG[0]); a.rect(1, 57, 82, 2, LOG[1])
    for x in range(1, 83): n = int(3 + 1.3 * math.sin(x * .3) + math.sin(x * .13)); a.rect(x, 54 - n + 1, 1, n, s[0]); a.px(x, 55, s[1])
    return a


def snowfall(f, bars=True):
    """Flakes behind the glass; five steps make a whole turn."""
    x0, y0, w, h = GLASS; a = Art(w, h); r = random.Random(3)
    for i in range(34):
        x, y, big, p = r.randrange(1, w - 2), r.randrange(20), r.random() < .3, r.random() * 6
        for turn in range(-1, 3):
            xx, yy = x + round(1.4 * math.sin(2 * math.pi * f / 5 + p)), y + f * 4 + turn * 20
            if not 0 <= yy < h - 1 or (w // 2 - 3 <= xx <= w // 2 + 1) or (h // 2 - 3 <= yy <= h // 2 + 1): continue
            a.rect(xx, yy, 2 if big else 1, 2 if big else 1, '#FFFFFF')
    return a


def chimney():
    a = Art(72, 60); a.blit(masonry(70, 60, STONE, 5, 10, wrap=False), 1, 0); a.rect(0, 0, 1, 60, INK); a.rect(71, 0, 1, 60, INK)
    for y in range(60): a.a[y, 1:5, :3] = (a.a[y, 1:5, :3] * .86 + np.array([255, 255, 255]) * .14).astype(np.uint8); a.a[y, 62:71, :3] = (a.a[y, 62:71, :3] * .8).astype(np.uint8)
    return a


def hearth():
    """The fireplace, its mantel full of things and the socks drying."""
    a = Art(108, 124); a.rect(8, 28, 92, 90, INK); a.blit(masonry(90, 88, STONE, 11, 11, wrap=False), 9, 29)
    for y in range(29, 117): a.a[y, 90:99, :3] = (a.a[y, 90:99, :3] * .82).astype(np.uint8)
    # the mouth, with its arch of cut stones
    cx = 54
    for y in range(52, 117):
        for x in range(cx - 33, cx + 34):
            d = math.hypot((x - cx) / 31, (min(y, 80) - 80) / 27); inner = math.hypot((x - cx) / 24, (min(y, 80) - 80) / 20)
            if inner <= 1: a.px(x, y, '#241528' if y < 104 else '#3A2030')
            elif d <= 1: a.px(x, y, STONE[2] if (int(math.atan2(y - 80, x - cx) * 5.2) if y < 80 else (y // 9)) % 2 else '#C9C3CC')
            elif d <= 1.05: a.px(x, y, INK)
            if 1 < inner <= 1.08: a.px(x, y, INK)
    for x in range(cx - 23, cx + 24):
        for y in range(62, 104):
            if (y - 62) / 60 > BAYER[y % 4, x % 4] and a.a[y, x, 0] < 50: a.px(x, y, '#4A2636')
    # embers and logs
    for x, y, n, c in ((cx - 20, 106, 40, LOG), (cx - 14, 100, 28, PLANK)): a.rect(x, y, n, 8, INK); a.rect(x + 1, y + 1, n - 2, 6, c[0]); a.rect(x + 1, y + 1, n - 2, 1, c[2]); a.rect(x + 1, y + 5, n - 2, 2, c[1]); disc(a, x + 3, y + 4, 3, c[4]); disc(a, x + 3, y + 4, 1, c[1]); a.rect(x + 12, y + 3, 6, 1, CORAL)
    a.rect(cx - 25, 112, 50, 5, '#3A2030'); [a.rect(cx - 24 + (i * 11) % 47, 112 + i % 3, 2, 1, (CORAL, Y, CORALD)[i % 3]) for i in range(14)]
    a.rect(0, 116, 108, 8, INK); a.blit(masonry(106, 6, [STONE[2], STONE[0], '#D6D1DA', STONE[3]], 3, 6, (16, 26), False), 1, 117)
    # the mantel
    a.rect(0, 20, 108, 10, INK); a.blit(wood(106, 8, LOG, 4), 1, 21); a.rect(1, 21, 106, 1, LOG[4]); a.rect(1, 27, 106, 2, LOG[1])
    for x in (12, 88): a.rect(x, 30, 8, 6, INK); a.rect(x + 1, 30, 6, 5, LOG[1])
    # candle, clock, picture and mug
    for x, h in ((6, 9), (13, 12)): a.rect(x, 20 - h, 5, h, INK); a.rect(x + 1, 21 - h, 3, h - 1, CREAM); a.rect(x + 3, 21 - h, 1, h - 1, '#D8C7A6'); a.rect(x + 2, 17 - h, 1, 2, Y); a.px(x + 2, 16 - h, YL)
    a.rect(43, 3, 22, 17, INK); a.rect(44, 4, 20, 16, LOG[0]); a.rect(44, 4, 20, 1, LOG[4]); disc(a, 54, 12, 6, INK); disc(a, 54, 12, 5, CREAM); a.rect(54, 8, 1, 5, INK); a.rect(54, 12, 4, 1, INK)
    a.rect(74, 6, 14, 14, INK); a.rect(75, 7, 12, 12, Y); a.rect(77, 9, 8, 8, '#5CBFBE'); a.rect(77, 14, 8, 3, '#F6FBFF'); a.rect(80, 11, 3, 4, '#1B6442')
    a.rect(93, 11, 8, 9, INK); a.rect(94, 12, 6, 7, TEAL); a.rect(101, 13, 3, 5, INK); a.rect(94, 12, 6, 1, '#8BE3D6'); a.rect(95, 8, 1, 2, CREAM); a.rect(98, 7, 1, 2, CREAM)
    # socks on a string
    for x in range(20, 89): a.px(x, 33 + int(4 * math.sin(math.pi * (x - 20) / 68)), CREAM)
    for x, c, d in ((27, RED[2], RED[1]), (40, '#3D6FB5', '#2C5490'), (62, TEAL, '#1F746F'), (75, Y, YD)):
        y = 34 + int(4 * math.sin(math.pi * (x - 20) / 68)); a.rect(x - 1, y, 7, 11, INK); a.rect(x - 1, y + 8, 11, 6, INK); a.rect(x, y + 1, 5, 11, c); a.rect(x, y + 9, 9, 4, c); a.rect(x, y + 1, 5, 2, CREAM); a.rect(x, y + 5, 5, 1, CREAM); a.rect(x + 6, y + 9, 3, 4, d)
    return a


def cuckoo():
    a = Art(28, 46); w = LOG
    for q in range(13): a.rect(14 - q, 1 + q * .8, 2 * q + 1, 2, w[1] if q % 3 else w[3])
    a.rect(4, 11, 21, 18, w[0]); a.rect(4, 11, 2, 18, w[2]); a.rect(22, 11, 3, 18, w[1]); disc(a, 14, 21, 6, INK); disc(a, 14, 21, 5, CREAM); a.rect(14, 17, 1, 5, INK); a.rect(14, 21, 4, 1, INK); a.rect(12, 9, 5, 5, INK); a.rect(13, 10, 3, 4, '#3D2430')
    for x, y in ((2, 27), (25, 27), (3, 12), (24, 12)): a.rect(x, y, 3, 3, '#2E8B49'); a.px(x, y, '#54B04A')
    a.rect(3, 29, 23, 2, w[3]); a.outline(INK); a.rect(8, 31, 1, 11, '#8D86A0'); a.rect(7, 40, 3, 5, INK); a.rect(8, 41, 1, 3, w[2]); return a


def pendulum(f):
    a = Art(13, 14); x = (2, 6, 10)[f]
    for y in range(10): a.px(6 + (x - 6) * y / 10, y, '#C9C3D4')
    disc(a, x, 11, 2, INK); a.rect(x - 1, 10, 3, 3, Y); a.px(x - 1, 10, YL); return a


def skis():
    a = Art(40, 96)
    for x0, lean, c, d in ((9, 5, RED[0], RED[2]), (26, -5, '#3D6FB5', '#6B9BE0')):
        for y in range(92):
            k = y / 91; x = x0 + lean * (1 - k) - (3 * (1 - y / 7) ** 2 if y < 7 else 0) * (1 if lean > 0 else -1); a.rect(x, 2 + y, 6, 1, c); a.rect(x, 2 + y, 1, 1, d)
            if y in range(18, 22) or y in range(26, 28): a.rect(x, 2 + y, 6, 1, CREAM)
            if y in range(52, 62): a.rect(x + 1, 2 + y, 4, 1, INK if y in (52, 61) else '#C9C3D4')
    for x0, lean in ((3, 14), (36, -13)):
        for y in range(80): a.px(x0 + lean * (1 - y / 80), 14 + y, '#C9C3D4')
        disc(a, x0 + lean * .1, 86, 3, INK); disc(a, x0 + lean * .1, 86, 2, Y); a.rect(x0 + lean * .98 - 1, 12, 3, 7, INK)
    return a.outline(INK)


def woodpile():
    a = Art(60, 50); r = random.Random(7); n = 6; y = 44
    while n > 1:
        for i in range(n): x = 30 - n * 5 + i * 10 + 5; disc(a, x, y - 1, 5, INK); disc(a, x, y - 1, 4, LOG[1]); disc(a, x, y - 1, 3, LOG[4]); disc(a, x, y - 1, 1, LOG[0]); a.px(x - 1, y - 3, '#FFE6BE')
        y -= 9; n -= 1
    for q in range(26): a.rect(38 + q * .55, 26 - q * .9, 3, 2, LOG[2] if q % 2 else LOG[0])
    a.rect(33, 24, 11, 8, '#C9C3D4'); a.rect(33, 24, 3, 8, '#FFFFFF'); a.rect(43, 23, 3, 9, RED[0]); return a.outline(INK)


def armchair():
    """The best place of the house, with its blanket."""
    a = Art(62, 58); c = ['#4C7A5A', '#3A6049', '#6B9C74']
    a.rect(9, 2, 44, 44, c[0]); a.rect(11, 0, 40, 3, c[2]); a.rect(9, 2, 2, 42, c[2]); a.rect(49, 3, 4, 42, c[1])
    for x, y in ((20, 10), (31, 10), (42, 10), (25, 18), (36, 18)): a.rect(x, y, 2, 2, c[1]); a.px(x, y, c[2])
    a.rect(12, 28, 38, 12, c[2]); a.rect(12, 37, 38, 4, c[1])
    for x in (1, 47): a.rect(x, 21, 14, 30, c[0]); a.rect(x, 21, 14, 3, c[2]); a.rect(x + 11, 24, 3, 27, c[1])
    a.rect(15, 41, 32, 10, c[0]); a.rect(15, 48, 32, 3, c[1])
    for y in range(32):
        for x in range(16):
            X, Y0 = 34 + x, 1 + y; red = ((x // 3) + (y // 3)) % 2; a.px(X, Y0, RED[0] if red else CREAM if (x // 3) % 2 == 0 and (y // 3) % 2 == 0 else RED[2])
    for x in range(34, 50, 2): a.rect(x, 33, 1, 3, CREAM)
    for x in (5, 51): a.rect(x, 51, 5, 5, LOG[1])
    return a.outline(INK)


def rug(w=196, h=36):
    a = Art(w, h); cy = h / 2
    for y in range(h):
        for x in range(w):
            d = math.hypot((x - w / 2 + .5) / (w / 2 - 1), (y - cy + .5) / (cy - 1))
            if d <= 1:
                k = d * 6; an = math.atan2(y - cy, (x - w / 2) / (w / h)); c = (CREAM, RED[2], RED[0], CREAM, '#3D6FB5', RED[0])[min(5, int(k))]
                if int(k) == 3 and int((an + math.pi) * 9) % 2: c = '#D8C7A6'
                if int(k) == 5 and int((an + math.pi) * 14) % 3 == 0: c = CREAM
                a.px(x, y, c if y < h - 4 or k < 5.6 else RED[1])
    for x in range(0, w, 3): y = cy + (cy - 1) * math.sqrt(max(0, 1 - ((x - w / 2) / (w / 2 - 1)) ** 2)); a.rect(x, y - 1, 1, 2, CREAM)
    return a


def bench(w):
    """Half a trunk on its trestles, for the television."""
    a = Art(w, 18); a.rect(2, 0, w - 4, 11, INK); a.rect(0, 1, w, 9, INK); a.blit(wood(w - 2, 9, LOG, 8), 1, 1); a.rect(3, 1, w - 6, 2, LOG[4]); a.rect(1, 8, w - 2, 2, LOG[3])
    for x in range(8, w - 8, 14): a.rect(x, 6, 7, 2, LOG[1])
    for x in (0, w - 9): disc(a, x + 4, 5, 4, LOG[4]); disc(a, x + 4, 5, 2, LOG[0]); a.px(x + 4, 5, LOG[3])
    for x in (18, w // 2 - 6, w - 30): a.rect(x, 10, 12, 8, INK); a.rect(x + 1, 10, 10, 7, LOG[1]); a.rect(x + 1, 10, 10, 1, LOG[3]); a.rect(x + 1, 11, 2, 6, LOG[0])
    return a


# ---------------------------------------------------------------- the ice
def ice(t):
    c = ICE[t]; r = random.Random(21); a = Tile(TILE_W, 256, c[0])
    # great planes of ice that cross each other
    for x in range(TILE_W):
        for y in range(256):
            u = (x + 2 * y) % 256; v = (2 * x - y) % 256; k = (u // 64 + v // 85) % 3
            if k == 1: a.px(x, y, mix(c[0], c[1], .55))
            if u % 64 == 0 or v % 85 == 0: a.px(x, y, mix(c[0], c[2], .35))
    def crack(x, y, n, dx):
        for q in range(n):
            x += dx * r.choice([0, 1, 1, 2]); y += r.choice([0, 1, 1]); a.rect(x, y, 2, 1, c[2]); a.px(x + 1, y + 1, c[3])
            if q % 9 == 5 and n > 12: crack(x, y, n // 3, -dx)
    for x, y, n, d in ((20, 30, 34, 1), (190, 80, 30, -1), (90, 150, 38, 1), (230, 200, 26, -1), (130, 14, 18, 1)): crack(x, y, n, d)
    for _ in range(46): x, y = r.randrange(TILE_W), r.randrange(256); a.px(x, y, c[2]); a.px(x + 1, y + 3, c[2]) if r.random() < .5 else None
    for x, y in ((60, 60), (210, 26), (150, 118), (30, 190), (222, 160), (108, 222)):
        a.rect(x, y, 5, 5, mix(c[0], c[2], .5)); a.rect(x + 1, y - 1, 3, 7, mix(c[0], c[2], .5)); a.rect(x + 1, y + 1, 2, 1, mix(c[2], '#FFFFFF', .5))
    return a


def edge(t):
    """The beam of the porch, the snow under it and its icicles."""
    a = Art(TILE_W, 32); below = ice(t); s = SNOW[t]; w = [mix(c, *{'dia': ('#1B1B4A', 0), 'tarde': ('#4A2060', .22), 'noche': ('#1B1B4A', .5)}[t]) for c in PLANK]
    a.a[13:] = below.a[:19]; a.rect(0, 5, TILE_W, 1, INK); a.blit(wood(TILE_W, 7, w, 3), 0, 6); a.rect(0, 6, TILE_W, 1, w[4]); a.rect(0, 12, TILE_W, 1, INK)
    r = random.Random(9)
    for x in range(0, TILE_W, 64): a.rect(x + 20, 8, 2, 2, w[3]); a.rect(x + 52, 8, 2, 2, w[3])
    for x in range(TILE_W): n = int(5 + 1.6 * math.sin(2 * math.pi * 5 * x / TILE_W) + 1.1 * math.sin(2 * math.pi * 13 * x / TILE_W + 1)); a.rect(x, 13, 1, n, s[0]); a.rect(x, 13 + n - 2, 1, 2, s[1]); a.px(x, 13 + n, ICE[t][3])
    x = 5
    while x < TILE_W - 6:
        n = r.randrange(4, 11); m = 3 if n > 6 else 2
        for y in range(n): q = max(1, round(m * (1 - y / n))); a.rect(x, 17 + y, q, 1, mix(s[0], ICE[t][2], .35 + .3 * y / n)); a.px(x, 17 + y, s[0])
        x += r.randrange(7, 21)
    return a


def ledge_snow(night=False):
    s = SNOW['noche' if night else 'dia']; a = Art(TILE_W, 10); k = .42 if night else 0; w = shaded(LOG, k); a.rect(0, 0, TILE_W, 10, INK); a.blit(wood(TILE_W, 5, w, 5), 0, 4); a.rect(0, 8, TILE_W, 1, w[3])
    for x in range(TILE_W): n = int(3.4 + 1.2 * math.sin(2 * math.pi * 6 * x / TILE_W) + .8 * math.sin(2 * math.pi * 17 * x / TILE_W)); a.rect(x, 0, 1, n, s[0]); a.px(x, n, s[1]); a.px(x, n + 1, w[3])
    return a


# ---------------------------------------------------------------- little things
def cocoa():
    a = Art(24, 24); a.rect(1, 6, 15, 16, RED[0]); a.rect(1, 6, 2, 16, RED[2]); a.rect(13, 6, 3, 16, RED[1]); a.rect(17, 9, 4, 2, RED[0]); a.rect(20, 10, 2, 6, RED[0]); a.rect(17, 15, 4, 2, RED[1]); a.rect(2, 5, 13, 2, '#6B4238')
    for x, y in ((3, 2), (7, 1), (10, 3)): a.rect(x, y, 4, 4, '#FFFFFF'); a.rect(x, y + 3, 4, 1, '#D6EAF4')
    a.blit(sprite([".W.W.", "WWWWW", ".WWW.", "..W.."], {'W': CREAM}), 6, 11); return cropped(grow(a).outline(INK))


def mittens():
    a = Art(32, 26)
    for x, c, d in ((2, '#3D6FB5', '#2C5490'), (17, '#3D6FB5', '#2C5490')):
        a.rect(x, 1, 10, 4, CREAM); a.rect(x, 3, 10, 1, '#D8C7A6'); a.rect(x, 5, 10, 13, c); a.rect(x + 1, 18, 8, 3, c); a.rect(x + 8, 6, 2, 13, d); a.rect(x + 10, 9, 3, 6, c); a.rect(x, 9, 9, 2, CREAM); a.rect(x + 2, 12, 2, 2, Y); a.rect(x + 6, 12, 2, 2, Y)
    for x in range(7, 23): a.px(x, 0, CORAL)
    return cropped(grow(a).outline(INK))


def skate():
    a = Art(30, 30); a.rect(3, 1, 10, 17, CREAM); a.rect(3, 12, 21, 8, CREAM); a.rect(22, 14, 4, 6, CREAM); a.rect(3, 17, 23, 3, '#D8C7A6'); a.rect(3, 1, 10, 3, RED[2]); a.rect(11, 4, 2, 9, '#D8C7A6')
    for y in (6, 9, 12): a.rect(9, y, 5, 1, RED[0])
    a.rect(7, 20, 2, 5, '#8D86A0'); a.rect(20, 20, 2, 5, '#8D86A0'); a.rect(2, 25, 26, 2, '#C9C3D4'); a.rect(2, 25, 26, 1, '#FFFFFF'); a.rect(27, 23, 2, 3, '#C9C3D4'); return cropped(grow(a).outline(INK))


def snowman():
    a = Art(34, 42); s = ('#FFFFFF', '#D6EAF4', '#A5C6DC')
    for cy, r_ in ((31, 10), (16, 7)): disc(a, 16, cy, r_, s[1]); disc(a, 15, cy - 1, r_ - 2, s[0])
    a.rect(10, 4, 13, 6, '#3A3352'); a.rect(7, 9, 19, 2, '#3A3352'); a.rect(10, 7, 13, 2, RED[2]); a.rect(13, 14, 2, 2, INK); a.rect(18, 14, 2, 2, INK); a.rect(16, 17, 7, 2, CORAL); a.rect(9, 21, 15, 3, RED[0]); a.rect(20, 23, 4, 8, RED[0]); a.rect(20, 29, 4, 2, CREAM)
    for y in (27, 32): a.rect(15, y, 2, 2, INK)
    for q in range(7): a.px(5 - q * .6, 27 - q, LOG[1]); a.px(27 + q * .8, 27 - q, LOG[1])
    return cropped(grow(a, 2).outline(INK))


def gift():
    a = Art(24, 26); box(a, 1, 8, 22, 17, TEAL, '#54BDB0', '#1F746F'); box(a, 0, 6, 24, 6, TEAL, '#54BDB0', '#1F746F'); a.rect(10, 6, 4, 19, INK); a.rect(11, 7, 2, 17, Y)
    for x in (5, 13): a.rect(x, 1, 6, 5, INK); a.rect(x + 1, 2, 4, 3, Y); a.rect(x + 2, 3, 2, 1, YD)
    return a


def cone():
    a = Art(18, 24)
    for y in range(20):
        n = 7.5 * math.sin(math.pi * (.16 + y / 24)); 
        for x in range(int(9 - n), int(9 + n) + 1): a.px(x, 3 + y, LOG[2] if (x + (y // 4) * 3) % 6 < 2 and y % 4 < 2 else LOG[1] if y % 4 < 3 else LOG[3])
    a.rect(8, 0, 2, 4, LOG[3]); return cropped(grow(a).outline(INK))


def sled():
    a = Art(46, 24)
    for y, c in ((4, RED[2]), (8, RED[0]), (12, RED[2])): a.rect(8, y, 34, 3, c); a.rect(8, y + 2, 34, 1, RED[1])
    for x in (13, 34): a.rect(x, 3, 3, 17, LOG[1])
    a.rect(4, 19, 40, 2, '#C9C3D4')
    for q in range(8): a.rect(4 - int(3 * math.sin(q * .4)), 19 - q * 1.6, 2, 2, '#C9C3D4')
    for q in range(12): a.px(3 + q * .3, 5 - int(2 * math.sin(q * .3)), CREAM)
    return cropped(grow(a, 2).outline(INK))


def lantern_table():
    a = Art(20, 32); a.rect(8, 0, 4, 2, '#8D86A0'); a.rect(5, 2, 1, 6, '#8D86A0'); a.rect(14, 2, 1, 6, '#8D86A0'); a.rect(5, 2, 10, 1, '#8D86A0'); a.rect(4, 7, 12, 4, '#4C4466'); a.rect(4, 7, 12, 1, '#8D86A0'); a.rect(3, 11, 14, 14, YL); a.rect(4, 12, 12, 12, '#FFF6DF')
    a.blit(flames(8, 11, 1), 6, 13); a.rect(2, 11, 1, 14, INK); a.rect(17, 11, 1, 14, INK); a.rect(3, 25, 14, 4, '#4C4466'); a.rect(3, 25, 14, 1, '#8D86A0'); return cropped(grow(a).outline(INK))


def ginger_house():
    a = Art(34, 34); w = ['#C98A54', '#A8683F', '#E3AE72']; a.rect(6, 15, 22, 16, w[0]); a.rect(6, 15, 2, 16, w[2]); a.rect(25, 15, 3, 16, w[1])
    for q in range(15): a.rect(17 - q, 3 + q * .9, 2 * q + 1, 2, w[1]); a.px(17 - q, 3 + q * .9, '#FFFFFF'); a.px(17 + q, 3 + q * .9, '#FFFFFF'); a.px(17 - q, 4 + q * .9, '#FFFFFF'); a.px(17 + q, 4 + q * .9, '#FFFFFF')
    for x, y, c in ((12, 11, CORAL), (17, 7, Y), (22, 12, '#54B04A'), (16, 13, '#FF6FA8')): a.rect(x, y, 2, 2, c)
    a.rect(14, 21, 7, 10, '#6B4238'); a.rect(13, 20, 9, 1, '#FFFFFF'); a.px(19, 26, Y); a.rect(8, 20, 4, 4, YL); a.rect(23, 20, 3, 4, YL); a.rect(3, 30, 28, 3, '#FFFFFF'); a.rect(3, 32, 28, 1, '#D6EAF4'); return cropped(grow(a).outline(INK))


def hat():
    a = Art(28, 26); disc(a, 13, 4, 4, CREAM); a.rect(10, 6, 7, 1, '#D8C7A6')
    for y in range(12): n = int(11 * math.sqrt(1 - ((11 - y) / 13) ** 2)); a.rect(13 - n, 7 + y, 2 * n + 1, 1, RED[0] if (y // 3) % 2 else RED[2]); a.rect(13 + n - 3, 7 + y, 3, 1, RED[1])
    a.rect(1, 18, 25, 6, CREAM)
    for x in range(1, 26, 3): a.rect(x, 18, 1, 6, '#D8C7A6')
    return cropped(grow(a).outline(INK))


SNOWY = {'O': INK, 'B': '#D6EAF4', 'C': '#FFFFFF', 'W': YL, 'Y': YD, 'D': '#8FB2CC', 'L': '#FFFFFF'}


def owl(tones=SNOWY, asleep=False):
    r = ["..OO........OO..", "..OBOOOOOOOOBO..", "..OBBBBBBBBBBO..", ".OBCCCBBBBCCCBO.", ".OCWWWCBBCWWWCO.", ".OCWOWCYYCWOWCO.", ".OCWWWCYYCWWWCO.", ".OBCCCBYYBCCCBO.", ".OBBBBBBBBBBBDO.", "OBBLLLLLLLLLBDDO", "OBBLBLLBLLBLBDDO", "OBBLLLLLLLLLBDDO", "OBBLLBLLBLLLBDDO", ".OBBLLLLLLLBDDO.", ".ODDBBBBBBBDDDO.", "..OOYYOOOOYYOO.."]
    if asleep: r[5] = ".OCOOOCYYCOOOCO."; tones = {**tones, 'W': tones['B']}
    return sprite(r, tones)


def gem(h, c, seed=1):
    """A cluster of crystals, each one with its two faces."""
    a = Art(int(h * 1.5), h + 2); base = h + 1; cx = a.w / 2
    for lean, tall, n in ((-.34, .52, .10), (.36, .48, .10), (-.17, .78, .11), (.2, .70, .11), (.02, .98, .13)):
        H = int(h * tall); W = max(2.2, h * n); one = Art(a.w, h + 2)
        for y in range(H):
            k = y / H; half = W if k < .72 else W * (1 - (k - .72) / .28); x = cx + lean * h * (.55 + k * .9)
            for q in range(int(round(x - half)), int(round(x + half)) + 1): d = (q - x) / max(1, half); one.px(q, base - y, c[2] if d < -.45 else c[0] if d < .3 else c[1])
            if .2 < k < .55: one.px(x - half * .25, base - y, '#FFFFFF')
        a.blit(one.outline(INK), 0, 0)
    return cropped(a)


BLUE = ('#7CD3EC', '#4B9CCB', '#D8F6FF')


def frozen():
    """Somebody who fell asleep a very long winter ago."""
    a = Art(96, 74); c = ['#7DBBD8', '#5E9EC2', '#B9E2F2', '#3F7BA3']
    for y in range(74):
        l, r_ = 5 - y // 26 + int(1.5 * math.sin(y * .3)), 91 + y // 30 + int(1.4 * math.sin(y * .27 + 2)); a.rect(l, y, r_ - l, 1, c[0])
        for x in range(l, r_):
            if (x + 2 * y) % 58 < 13: a.px(x, y, mix(c[0], c[2], .55))
            if (2 * x - y) % 77 < 6: a.px(x, y, c[1])
        a.rect(l, y, 3, 1, c[2]); a.rect(r_ - 4, y, 4, 1, c[1])
    a.rect(5, 0, 86, 3, '#FFFFFF')
    # a small mammoth, curled up
    b, d, l2 = '#8A5A4A', '#6B4238', '#A8735A'
    def fuzz(cx, cy, rx, ry, col):
        for y in range(-ry, ry + 1):
            for x in range(-rx, rx + 1):
                if (x / rx) ** 2 + (y / ry) ** 2 <= 1 + .08 * math.sin(x * 2.1 + y): a.px(cx + x, cy + y, col)
    fuzz(56, 45, 26, 19, d); fuzz(55, 42, 24, 16, b); fuzz(30, 46, 15, 14, d); fuzz(29, 44, 14, 12, b); fuzz(30, 33, 8, 5, l2)
    for i in range(20): x = 36 + (i * 17) % 40; a.rect(x, 30 + (i * 7) % 22, 1, 4, l2 if i % 2 else d)
    a.rect(38, 60, 9, 6, d); a.rect(64, 60, 9, 6, d)
    for q in range(16): a.rect(17 - 3 * math.sin(q * .22), 46 + q, 5, 2, b if q % 4 else d)
    for q in range(9): a.rect(22 + q, 57 + int(2 * math.sin(q * .35)), 2, 3, CREAM)
    a.rect(23, 45, 6, 1, INK); a.rect(22, 44, 1, 1, INK); a.rect(29, 44, 1, 1, INK); fuzz(41, 44, 6, 8, l2); a.rect(26, 50, 3, 2, '#E09A8A')
    for x, y, n in ((74, 12, 6), (68, 18, 5), (63, 23, 4)): a.rect(x, y, n, 1, '#FFFFFF'); a.rect(x, y + n - 1, n, 1, '#FFFFFF'); [a.px(x + n - 1 - q, y + q, '#FFFFFF') for q in range(n)]
    for y in range(4, 70):
        for x0, n in ((14, 5), (22, 2)):
            for q in range(n):
                x = x0 + q + (70 - y) // 2; p = a.a[y, x]; a.a[y, x, :3] = (p[:3] * .72 + np.array([255, 255, 255]) * .28).astype(np.uint8)
    return a.outline(INK) if False else framed(a)


def framed(a): o = Art(a.w + 2, a.h + 2); o.blit(a, 1, 1); return o.outline(INK)


def ice_block():
    a = Art(98, 26); a.rect(0, 0, 98, 26, INK); a.rect(1, 1, 96, 24, '#7DBBD8'); a.rect(1, 1, 96, 5, '#FFFFFF'); a.rect(1, 22, 96, 3, '#5E9EC2'); a.rect(1, 6, 2, 19, '#B9E2F2')
    for y in range(6, 25):
        for x in range(3, 97):
            if (x + 2 * y) % 34 < 7: a.px(x, y, '#B9E2F2')
            if (2 * x - y) % 51 < 4: a.px(x, y, '#5E9EC2')
    for x in range(1, 97): n = int(2 + 1.5 * math.sin(x * .33) + math.sin(x * .9)); a.rect(x, 6, 1, max(0, n), '#FFFFFF'); a.px(x, 6 + max(0, n), '#CFE3F0')
    return a


def frost(a):
    """A line of snow over the board."""
    for x in range(a.w): a.px(x, 0, '#FFFFFF'); a.px(x, 1, '#FFFFFF' if (x // 5) % 3 else '#CFE3F0'); a.px(x, 2, '#CFE3F0' if (x // 5) % 3 == 1 else None)


def drawings():
    for t, n in HOURS.items():
        yield f'CabinWall{n}', at(logs(TILE_W, 64, LOG, 5), t, tints=BY_THE_FIRE); yield f'CabinFloor{n}', at(boards(TILE_W, 64, PLANK, 8), t, tints=BY_THE_FIRE); yield f'CabinFooting{n}', at(footing(LOG), t, tints=BY_THE_FIRE)
        yield f'CabinWindow{n}', window(t); yield f'CabinIce{n}', ice(t); yield f'CabinEdge{n}', edge(t)
    lights = (Y, YL, CORAL, CORALD)
    for name, a in (('Hearth', hearth()), ('Chimney', chimney()), ('Skis', skis()), ('Woodpile', woodpile()), ('Armchair', armchair()), ('Rug', rug()), ('Clock', cuckoo()), ('BenchSmall', bench(188)), ('BenchMedium', bench(212)), ('BenchLarge', bench(252))):
        yield from nightly('Cabin' + name, a, lights if name == 'Hearth' else (), BY_THE_FIRE)
    yield 'CabinShelf', ledge_snow(); yield 'CabinShelfNight', ledge_snow(True)
    for f in range(5): yield f'CabinSnow{f + 1}', snowfall(f)
    for f in range(4): yield f'CabinFire{f + 1}', flames(36, 34, f, 3)
    for f in range(3): yield f'CabinPendulum{f + 1}', pendulum(f)
    yield 'CabinCocoa', cocoa(); yield 'CabinMittens', mittens(); yield 'CabinSkate', skate(); yield 'CabinSnowman', snowman(); yield 'CabinGift', gift(); yield 'CabinCone', cone(); yield 'CabinSled', sled(); yield 'CabinLantern', lantern_table(); yield 'CabinGinger', ginger_house(); yield 'CabinHat', hat(); yield 'CabinOwl', owl()
    yield 'CabinCrystal', gem(26, BLUE); yield 'CabinCrystalBig', gem(48, BLUE, 2); yield 'CabinCrystalPink', gem(30, ('#E59BD8', '#B567B8', '#FFDCF8'), 3); yield 'CabinFrozen', frozen()
    yield 'CabinShade', veil(8, 9, '#101A3A', lambda k: .4 * (1 - k) ** 1.2); yield 'CabinBoard', plaque(['#98302D', '#7E2629', '#A93A34', '#521A24', '#D05A48'], extra=frost); yield 'CabinBlock', ice_block()
    yield 'CabinAwning', canopy((('#B23A32', '#D35B45', '#8E2C2E'), (CREAM, '#FFFFFF', '#D8C7A6')), ('#F6FBFF', '#FFFFFF')); yield 'CabinCounter', counter(['#7E4636', '#6B3A30', '#95593A', '#472828', '#B07346']); yield 'CabinBoards', logs(126, 256, ['#8A5538', '#754631', '#A66E48', '#472B28'], 9)
