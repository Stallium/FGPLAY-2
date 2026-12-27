"""New Year's Eve inside a clock tower, behind its great face: two minutes to
go, the wheels on time, the grapes counted and, below, the machinery where a
cuckoo sleeps before its big night."""
from .comun import *

NAVY = ['#3B5794', '#304A82', '#4C6CAE', '#22335F', '#7E9BD6']
BRASS = ['#E0A336', '#B87A22', '#F6C95C', '#7C4C1E', '#FFE9A6']
WINE = ['#7A3B63', '#632E52', '#955081', '#42203A', '#BC7BA6']
SILVER = ['#A9B4CC', '#7F8AA6', '#D3DCEC', '#4B5372', '#FFFFFF']
UNDER = {'dia': ['#36406F', '#2F3863', '#424D80', '#262D54'], 'tarde': ['#3A3562', '#322D57', '#474174', '#282449'], 'noche': ['#212450', '#1C1F46', '#2C3062', '#14163A']}
PARTY = (CORAL, Y, '#5FD0B4', '#F29BB8', '#8FC4F2', CREAM)
LIT = (YL, '#FFFFFF', '#FFF3C4')
GRAPE = ['#9CC653', '#74A33B', '#CBE88A']


# ---------------------------------------------------------------- the tower
def wall():
    """The plate of a watch: rows of polished circles, one over another."""
    a = Tile(48, 48, NAVY[0]); c = NAVY
    for row in range(-1, 5):
        for col in range(-1, 4):
            cx, cy = col * 16 + (row % 2) * 8, row * 12
            for y in range(-9, 10):
                for x in range(-9, 10):
                    d = math.hypot(x + .5, y + .5)
                    if d <= 9.2:
                        k = (math.atan2(y, x) + math.pi) / (2 * math.pi); f = c[0]
                        if d > 8.2: f = c[1]
                        elif .08 < k < .19 or .58 < k < .69: f = mix(c[0], c[2], .55)
                        elif d < 1.6: f = c[2]
                        a.px(cx + x, cy + y, f)
    return a


def dado():
    """The brass foot of the wall, with its rivets."""
    a = Tile(64, 30, WINE[0]); c = WINE; b = BRASS; a.rect(0, 0, 64, 6, b[0]); a.rect(0, 0, 64, 1, b[4]); a.rect(0, 4, 64, 1, b[1]); a.rect(0, 5, 64, 2, c[3])
    for x in range(0, 64, 32):
        a.rect(x + 3, 10, 26, 13, c[3]); a.rect(x + 4, 11, 24, 11, c[1]); a.rect(x + 4, 11, 24, 1, c[3]); a.rect(x + 4, 21, 24, 1, c[2])
        for q in range(4): a.px(x + 15 - q, 16 - 3 + q, b[0]); a.px(x + 16 + q, 16 - 3 + q, b[0]); a.px(x + 15 - q, 19 - q, b[1]); a.px(x + 16 + q, 19 - q, b[1])
        a.rect(x, 7, 1, 19, c[3]); a.rect(x + 1, 7, 1, 19, c[2])
    a.rect(0, 25, 64, 5, b[1]); a.rect(0, 25, 64, 1, b[2]); a.rect(0, 29, 64, 1, b[3]); return a


def dancefloor():
    """Squares that shine, wider the nearer they are, and what the party
    leaves on them."""
    a = Tile(TILE_W, 64, '#8E90C4'); r = random.Random(12); y = 0; c = ('#A7A9D8', '#7D7FB4', '#C3C5EA', '#686A9E')
    for k, n in enumerate((4, 6, 8, 11, 15, 20)):
        for i in range(8):
            x = i * 32 + (k % 2) * 16; light = i % 2 == 0; f = c[0] if light else c[1]
            a.rect(x, y, 32, n, f); a.rect(x, y, 32, 1, c[2] if light else c[0]); a.rect(x, y + n - 1, 32, 1, c[1] if light else c[3])
            if n > 7 and light: a.rect(x + 5, y + 2, 9, 1, c[2]); a.rect(x + 9, y + 3, 9, 1, c[2])
        y += n
    for _ in range(70): x, y = r.randrange(TILE_W), r.randrange(3, 63); q = r.choice(PARTY); a.rect(x, y, *r.choice(((2, 1), (1, 2), (2, 2), (3, 1))), q)
    for _ in range(5):
        x, y, q = r.randrange(TILE_W), r.randrange(16, 56), r.choice(PARTY[:5]); [a.rect(x + s, y + round(3 * math.sin(s * .55)), 2, 1, q) for s in range(24)]
    return a


SKY = {'dia': ['#8FD0DA', '#AEE0DC', '#D2EEDF', '#F2F5DF'], 'tarde': ['#8E5A8E', '#C4688A', '#F08E7A', '#FFC48A'], 'noche': ['#242A66', '#2E3678', '#3C468C', '#4F5A9E']}
ROOFS = {'dia': ('#8FB6C4', '#7AA2B6', '#FFF6DF'), 'tarde': ('#8A4E7C', '#734070', '#FFD98A'), 'noche': ('#1C2050', '#171A44', '#FFD98A')}
IRONS = {'dia': '#3C4672', 'tarde': '#402E5C', 'noche': '#F6E7B8'}


def face(t, R):
    """The great face, seen from the side of the bells."""
    n = 2 * R + 1; a = Art(n, n); s, iron, inside = SKY[t], IRONS[t], R - 10; r = random.Random(6)
    b = BRASS if t == 'dia' else [mix(q, INK if t == 'noche' else CORAL, .14) for q in BRASS]
    roofs = []; x = 0
    while x < n: w = r.randrange(9, 22); roofs.append((x, w, r.randrange(4, 26), r.random() < .4)); x += w
    for y in range(n):
        for x in range(n):
            d = math.hypot(x - R, y - R)
            if d > R + .4: continue
            if d > R - .8 or inside < d <= inside + 1.2: a.px(x, y, INK)
            elif d > inside: lit = (R - x) + (R - y); a.px(x, y, b[4] if lit > R * .9 and d > R - 3 else b[2] if lit > R * .3 else b[0] if lit > -R * .5 else b[1])
            else: k = y / n * 4.6 - .5; q = int(max(0, min(3, k + (BAYER[y % 4, x % 4] - .5) * .5))); a.px(x, y, s[q])
    glass = lambda x, y: math.hypot(x - R, y - R) <= inside
    if t == 'noche':
        for _ in range(R // 2): x, y = r.randrange(n), r.randrange(int(n * .7)); a.px(x, y, CREAM if r.random() < .5 else '#9AA6DC') if glass(x, y) else None
    base = int(n * .74)
    for k in (1, 0):
        for x, w, h, pointed in roofs:
            x = x + k * 7; top = base - h - k * 9
            for xx in range(x, x + w):
                up = top - (int(w / 2 - abs(xx - x - w / 2)) if pointed else 0)
                for y in range(up, n):
                    if glass(xx, y): a.px(xx, y, ROOFS[t][k])
            if k == 0: [a.rect(xx, y, 2, 2, ROOFS[t][2]) for xx in range(x + 2, x + w - 3, 5) for y in range(top + 3, top + h, 6) if glass(xx, y) and r.random() < (.3 if t == 'dia' else .7)]
    for q in range(12):  # the bars of the glass, and the hours
        an = q * math.pi / 6; u, v = math.sin(an), -math.cos(an); un, vn = math.sin(an + math.pi / 12), -math.cos(an + math.pi / 12)
        for e in range(int(R * .46), inside): a.rect(R + un * e, R + vn * e, 1, 1, mix(iron, s[1], .72 if t == 'noche' else .35))
        if q:
            for e in range(int(R * .74), int(R * .88)):
                for w in (-2, -1, 0, 1, 2) if q % 3 == 0 else (-1, 0, 1): a.px(R + u * e - v * w, R + v * e + u * w, iron)
    for q in range(60):
        an = q * math.pi / 30; a.rect(R + math.sin(an) * (inside - 3), R - math.cos(an) * (inside - 3), 2 if q % 5 == 0 else 1, 2 if q % 5 == 0 else 1, iron)
    for x in range(-int(R * .46) - 1, int(R * .46) + 2):
        for y in range(-int(R * .46) - 1, int(R * .46) + 2):
            if abs(math.hypot(x, y) - R * .45) < .9: a.px(R + x, R + y, mix(iron, s[1], .72 if t == 'noche' else .35))
    top = R - int(R * .88); h = int(R * .14) + 1  # XII
    for x0, kind in ((-12, 'X'), (0, 'I'), (6, 'I')):
        for y in range(h):
            if kind == 'I': a.rect(R + x0 + 2, top + y, 3, 1, iron)
            else: k = y / (h - 1) * 9; a.rect(R + x0 + round(k), top + y, 3, 1, iron); a.rect(R + x0 + 9 - round(k), top + y, 2, 1, iron)
        a.rect(R + x0 + (1 if kind == 'I' else -1), top, 5 if kind == 'I' else 12, 1, iron); a.rect(R + x0 + (1 if kind == 'I' else -1), top + h - 1, 5 if kind == 'I' else 12, 1, iron)
    hand = Art(n, n)
    for an, long, wide in ((-.225, .82, 3), (-.03, .56, 4)):
        for e in range(-int(R * .12), int(R * long)):
            w = wide if e < R * long * .72 else max(0, wide * (1 - (e - R * long * .72) / (R * long * .28)) + 1.6); w = w * (1.9 if R * long * .66 < e < R * long * .78 else 1)
            for q in np.arange(-w / 2, w / 2 + .01, .5): hand.px(R + math.sin(an) * e + math.cos(an) * q, R - math.cos(an) * e + math.sin(an) * q, b[0] if q > 0 else b[2])
    disc(hand, R, R, 7, b[1]); disc(hand, R, R, 5, b[2]); disc(hand, R, R, 2, iron); hand.outline(INK); a.blit(hand, 0, 0); return a


def wheel(R, teeth, f, holes=6, c=BRASS):
    """A cog and its next tick, half a tooth later."""
    n = 2 * R + 3; a = Art(n, n); m = R + 1; turn = f * math.pi / teeth
    for y in range(n):
        for x in range(n):
            u, v = x - m, y - m; d = math.hypot(u, v); an = math.atan2(v, u) - turn; tooth = (an * teeth / (2 * math.pi)) % 1
            out = R if .22 < tooth < .78 else R - 4 if not (.14 < tooth < .86) else R - 2
            if d > out: continue
            k = (an * holes / (2 * math.pi)) % 1; hole = R * .36 < d < R * .70 and abs(k - .5) < .34 - .05 * (d < R * .44)
            if hole: continue
            lit = -u - v; col = c[2] if lit > R * .55 else c[0] if lit > -R * .45 else c[1]
            if R * .70 <= d < R * .74 or d < R * .14: col = c[3] if d >= R * .7 else INK
            elif R * .26 < d < R * .31: col = c[1]
            a.px(x, y, col)
    return a.outline(INK)


def pendulum(f):
    """Two seconds there and two back."""
    a = Art(80, 112); an = (-.18, -.1, 0, .1, .18)[f]; x0, y0 = 39.5, 4; L = 88; x1, y1 = x0 + math.sin(an) * L, y0 + math.cos(an) * L
    line(a, x0 - 1, y0, x1 - 1, y1, BRASS[1], 3); line(a, x0 - 1, y0, x1 - 1, y1, BRASS[2]); disc(a, x0, y0, 3, BRASS[0]); oval(a, x1, y1, 14, 14, BRASS[1]); oval(a, x1 - 1, y1 - 1, 12, 12, BRASS[0]); oval(a, x1 - 2, y1 - 2, 9, 9, BRASS[2]); oval(a, x1 - 1, y1 - 1, 7, 7, BRASS[0]); star = [(x1 + (6 if q % 2 == 0 else 2.4) * math.cos(-math.pi / 2 + q * math.pi / 5), y1 + (6 if q % 2 == 0 else 2.4) * math.sin(-math.pi / 2 + q * math.pi / 5)) for q in range(10)]; poly(a, star, BRASS[4]); a.rect(x1 - 8, y1 - 9, 3, 2, '#FFFFFF'); return a.outline(INK)


# ---------------------------------------------------------------- for the party
def mirrorball(cord=26):
    a = Art(42, 40 + cord); a.rect(20, 0, 1, cord, SILVER[1]); a.rect(18, cord - 3, 6, 4, BRASS[0]); cx, cy, R = 20.5, cord + 19, 17
    for y in range(-R, R + 1):
        for x in range(-R, R + 1):
            if x * x + y * y > R * R + 6: continue
            half = max(1, math.sqrt(max(0, R * R - (y // 5 * 5 + 2) ** 2))); u = math.asin(max(-1, min(1, x / half))) / (math.pi / 2); col = int((u + 1) * 4.5); row = (y + R) // 5
            edge = (y + R) % 5 == 0 or int((math.asin(max(-1, min(1, (x - 1) / half))) / (math.pi / 2) + 1) * 4.5) != col
            tone = SILVER[(2, 0, 4, 0, 1)[(col * 3 + row * 2) % 5]]; tone = mix(tone, SILVER[3], max(0, (x + y) / (2.4 * R))) if x + y > 0 else tone
            if (col * 7 + row * 5) % 13 == 0: tone = (CORAL, '#F29BB8', Y, '#8FC4F2')[(col + row) % 4]
            a.px(cx + x, cy + y, SILVER[3] if edge else tone)
    return a.outline(INK)


def shine(f):
    """What a ball of mirrors does."""
    a = Art(42, 38)
    for k, (x, y, q) in enumerate(((10, 10, 3), (27, 7, 2), (33, 20, 3), (14, 26, 2), (22, 16, 3), (28, 30, 2))):
        if k % 3 == f: [a.px(x + d, y, '#FFFFFF') or a.px(x, y + d, '#FFFFFF') for d in range(-q, q + 1)]; a.rect(x - 1, y - 1, 3, 3, '#FFFFFF')
    return a


def balloons():
    a = Art(66, 100); spots = ((16, 26, CORAL), (47, 20, '#5FD0B4'), (31, 14, Y), (20, 46, '#8FC4F2'), (45, 44, '#F29BB8'))
    for x, y, c in spots: line(a, x, y + 13, 33, 82, SILVER[1])
    for x, y, c in spots:
        oval(a, x, y, 13, 15, INK); oval(a, x, y, 12, 14, mix(c, INK, .28)); oval(a, x - 1, y - 1, 11, 13, c); oval(a, x - 4, y - 6, 4, 5, mix(c, '#FFFFFF', .45)); a.rect(x - 6, y - 9, 2, 3, '#FFFFFF'); poly(a, [(x, y + 12), (x + 3, y + 17), (x - 3, y + 17)], mix(c, INK, .28))
    a.rect(23, 82, 20, 15, INK); a.rect(24, 83, 18, 13, NAVY[0]); a.rect(24, 83, 18, 2, NAVY[4]); a.rect(24, 88, 18, 3, Y); [a.rect(x, 78, 3, 5, Y) for x in (29, 34)]; return cropped(a)


def table():
    """Twelve for each, and nobody has started yet."""
    a = Art(110, 60); poly(a, [(4, 24), (104, 24), (108, 54), (0, 54)], '#F3ECDD'); a.rect(4, 20, 100, 5, '#FFFFFF'); a.rect(4, 24, 100, 1, '#D8CDB8')
    for x in range(8, 104, 12): line(a, x, 27, x - 1, 53, '#D8CDB8')
    for x in range(0, 108): n = 2 + int(2 * abs(math.sin(x * .26))); a.rect(x, 52, 1, n, Y); a.px(x, 52 + n, YD)
    for x in (12, 92): a.rect(x, 55, 5, 5, WINE[1])
    for x, y in ((36, 13), (42, 12), (48, 12), (54, 13), (39, 8), (45, 7), (51, 8), (42, 3), (48, 3), (45, 13)): disc(a, x, y, 3, GRAPE[1]); disc(a, x, y - 1, 2, GRAPE[0]); a.px(x - 1, y - 2, GRAPE[2])
    a.rect(44, 0, 2, 3, '#7B4B3A'); poly(a, [(28, 15), (62, 15), (56, 21), (34, 21)], NAVY[0]); a.rect(28, 14, 35, 2, Y)
    poly(a, [(13, 20), (18, 6), (24, 20)], CORAL); [line(a, 14 + q, 19 - q * 4, 21 + q // 2, 19 - q * 3, YL) for q in (0, 2)]; disc(a, 18, 4, 2, YL); a.rect(72, 6, 11, 14, '#CDEBF2'); a.rect(72, 9, 11, 11, '#B06AD8'); a.rect(73, 9, 2, 10, '#D9A6F2'); a.rect(83, 9, 3, 7, '#CDEBF2'); a.rect(83, 11, 2, 3, '#F3ECDD')
    for x in (90, 97): a.rect(x, 12, 5, 6, '#CDEBF2'); a.rect(x, 14, 5, 4, '#B06AD8'); a.rect(x + 2, 18, 1, 2, '#CDEBF2'); a.rect(x, 20, 5, 1, '#9FC8D4')
    return inked(a)


def gramophone():
    a = Art(66, 74); w = WINE; poly(a, [(30, 34), (8, 2), (60, 6), (38, 36)], BRASS[0]); oval(a, 34, 8, 27, 8, BRASS[1]); oval(a, 33, 7, 25, 6, BRASS[3]); poly(a, [(30, 34), (12, 12), (24, 14), (33, 34)], BRASS[4]); [line(a, 34, 34, x, 13, BRASS[1]) for x in (30, 40, 50)]; line(a, 34, 34, 38, 46, BRASS[1], 4)
    a.rect(6, 50, 52, 20, w[0]); a.rect(6, 50, 52, 2, w[4]); a.rect(6, 66, 52, 4, w[1]); a.rect(2, 69, 60, 4, w[3]); a.rect(10, 46, 44, 4, INK); a.rect(18, 46, 28, 1, CORAL); a.rect(28, 56, 9, 7, BRASS[0]); a.rect(28, 56, 9, 1, BRASS[4]); a.rect(58, 57, 6, 2, BRASS[1]); a.rect(62, 54, 3, 5, BRASS[2]); return inked(a)


def bell_():
    """The one that gives the twelve, waiting on its beam."""
    a = Art(70, 78); b = BRASS; a.rect(0, 0, 70, 9, INK); a.rect(1, 1, 68, 7, WINE[0]); a.rect(1, 1, 68, 1, WINE[4]); a.rect(1, 6, 68, 2, WINE[1]); a.rect(27, 8, 16, 7, SILVER[1]); a.rect(27, 8, 16, 1, SILVER[2])
    pts = [(28, 14), (42, 14), (49, 22), (53, 48), (62, 62), (8, 62), (17, 48), (21, 22)]; poly(a, pts, b[0]); poly(a, [(28, 14), (33, 14), (29, 24), (26, 48), (20, 62), (8, 62), (17, 48), (21, 22)], b[2]); poly(a, [(42, 14), (49, 22), (53, 48), (62, 62), (50, 62), (46, 46), (43, 24)], b[1]); a.rect(24, 22, 2, 24, b[4]); a.rect(18, 45, 34, 2, b[1]); a.rect(9, 58, 52, 1, b[4]); a.rect(8, 59, 54, 4, b[0]); a.rect(8, 62, 54, 1, b[3]); disc(a, 35, 67, 5, SILVER[1]); disc(a, 34, 66, 3, SILVER[2]); a.rect(34, 72, 2, 6, CORAL)
    for q in range(5): x, y = 35 + (7 if q % 2 == 0 else 7) * math.cos(-math.pi / 2 + q * 4 * math.pi / 5), 35 + 7 * math.sin(-math.pi / 2 + q * 4 * math.pi / 5); x2, y2 = 35 + 7 * math.cos(-math.pi / 2 + (q + 1) * 4 * math.pi / 5), 35 + 7 * math.sin(-math.pi / 2 + (q + 1) * 4 * math.pi / 5); line(a, x, y, x2, y2, b[1])
    return grow(a).outline(INK)


def stage(w):
    """A box of music as wide as the television."""
    a = Art(w, 26); c, b = NAVY, BRASS; a.rect(0, 0, w, 24, INK); a.rect(1, 1, w - 2, 21, c[3]); a.rect(1, 1, w - 2, 5, b[0]); a.rect(1, 1, w - 2, 1, b[4]); a.rect(1, 5, w - 2, 1, b[1]); a.rect(1, 18, w - 2, 4, b[1]); a.rect(1, 18, w - 2, 1, b[2])
    a.rect(8, 8, w - 16, 9, '#C9CFE0'); a.rect(8, 8, w - 16, 2, '#F2F5FB'); a.rect(8, 14, w - 16, 3, '#8C95B4'); r = random.Random(w)  # the drum and its pins
    for x in range(12, w - 12, 5): a.rect(x, r.choice((9, 11, 13, 15)), 2, 1, b[1])
    for x in (14, w - 26): a.rect(x, 22, 12, 4, INK); a.rect(x + 1, 22, 10, 3, b[0])
    return a


# ---------------------------------------------------------------- what moves
def burst(f, c):
    """A rocket on the other side of the glass."""
    a = Art(47, 47); m = 23; d = mix(c, '#FFFFFF', .55); r = random.Random(4)
    if f == 0: a.rect(m, 34, 1, 12, d); a.rect(m, 32, 1, 2, '#FFFFFF')
    elif f == 1: disc(a, m, m, 3, '#FFFFFF'); [a.px(m + x, m + y, c) for x, y in ((-5, 0), (5, 0), (0, -5), (0, 5), (4, 4), (-4, 4), (4, -4), (-4, -4))]
    else:
        near, far = ((5, 13), (12, 20), (18, 22))[f - 2]
        for q in range(14):
            an = q * math.pi / 7 + .1
            for e in range(near, far - (q % 2) * 3, 1 if f < 4 else 3): x, y = m + math.cos(an) * e, m + math.sin(an) * e + (f - 2) ** 2 * .6; a.px(x, y, d if e > far - 5 and f < 4 else c)
        if f < 4: [a.rect(m + math.cos(q * math.pi / 7 + .1) * (far - (q % 2) * 3), m + math.sin(q * math.pi / 7 + .1) * (far - (q % 2) * 3), 2, 2, '#FFFFFF' if q % 2 else d) for q in range(14)]
    return a


# ---------------------------------------------------------------- below
def works(t):
    """Wheels engraved in the dark."""
    c = UNDER[t]; a = Tile(128, 128, c[0])
    def cog(cx, cy, R, teeth, turn, tone, line_):
        for y in range(-R - 1, R + 2):
            for x in range(-R - 1, R + 2):
                d = math.hypot(x, y); an = math.atan2(y, x) - turn; k = (an * teeth / (2 * math.pi)) % 1; out = R if .25 < k < .75 else R - 4
                if d <= out:
                    hole = R * .38 < d < R * .7 and abs((an * 5 / (2 * math.pi)) % 1 - .5) < .33
                    if not hole: a.px(cx + x, cy + y, line_ if d > out - 1.1 or abs(d - R * .28) < .7 else tone)
    cog(32, 36, 30, 16, .1, c[1], c[3]); cog(82, 58, 26, 14, .2, c[1], c[3]); cog(42, 92, 27, 14, .05, c[1], c[3]); cog(104, 112, 32, 16, .1, c[1], c[3]); cog(110, 14, 18, 10, .3, c[1], c[3]); r = random.Random(4)
    for _ in range(9): x, y = r.randrange(128), r.randrange(128); a.rect(x, y, 2, 2, c[2]); a.px(x + 1, y + 1, c[3])
    return a


def trim(t):
    """The floor from the side: a rack with its teeth and some streamers."""
    b = ['#%02x%02x%02x' % tuple(int(v) for v in at(Art(1, 1, q), t, tints=BY_THE_FIRE).a[0, 0, :3]) for q in BRASS]; u = works(t); a = Art(TILE_W, 32)
    for x in range(TILE_W): a.a[:, x] = u.a[:32, x % 128]
    a.a[:2] = 0; a.rect(0, 2, TILE_W, 13, INK); a.rect(0, 3, TILE_W, 10, b[0]); a.rect(0, 3, TILE_W, 1, b[4]); a.rect(0, 4, TILE_W, 2, b[2]); a.rect(0, 11, TILE_W, 2, b[1])
    for x in range(0, TILE_W, 16): a.rect(x + 2, 13, 11, 7, INK); a.rect(x + 3, 13, 9, 5, b[1]); a.rect(x + 3, 13, 1, 5, b[0]); a.rect(x + 3, 17, 9, 1, b[3])
    for x in range(8, TILE_W, 32): a.rect(x, 7, 3, 3, b[3]); a.rect(x, 7, 2, 2, b[4])
    for x, c, n in ((26, CORAL, 24), (71, '#5FD0B4', 27), (118, '#F29BB8', 22), (166, Y, 26), (214, '#8FC4F2', 24)):
        c = '#%02x%02x%02x' % tuple(int(v) for v in at(Art(1, 1, c), t, tints=BY_THE_FIRE).a[0, 0, :3])
        for y in range(6, 6 + n): s = 3.2 * math.sin(y * .62 + x); a.rect(x + s, y, 3, 1, c if math.cos(y * .62 + x) > -.2 else mix(c, INK, .3))
    return a


def rack():
    a = Art(TILE_W, 10); a.rect(0, 0, TILE_W, 10, INK); a.rect(0, 1, TILE_W, 5, BRASS[0]); a.rect(0, 1, TILE_W, 1, BRASS[4]); a.rect(0, 5, TILE_W, 1, BRASS[1]); [a.rect(x, 6, 5, 3, BRASS[1]) or a.rect(x, 6, 1, 3, BRASS[0]) for x in range(1, TILE_W, 8)]; [a.rect(x, 3, 2, 1, BRASS[3]) for x in range(12, TILE_W, 32)]; return a


def cuckoo():
    """Off duty until twelve."""
    a = Art(150, 112); w = ('#8A5A44', '#6E4536', '#A87358', '#4A2B26'); g = ('#3E7C5C', '#2C5C46', '#62A67C')
    # the house: roof with leaves, its own dial and the little door
    a.rect(37, 40, 76, 62, INK); a.rect(38, 41, 74, 60, w[0]); [a.rect(38, y, 74, 1, w[1]) for y in range(50, 101, 9)]; a.rect(38, 41, 3, 60, w[2]); a.rect(108, 41, 4, 60, w[1])
    poly(a, [(75, 4), (127, 46), (118, 56), (75, 22), (32, 56), (23, 46)], INK); poly(a, [(75, 7), (123, 46), (118, 52), (75, 18), (32, 52), (27, 46)], w[2]); poly(a, [(75, 7), (123, 46), (120, 49), (75, 11), (30, 49), (27, 46)], '#C9946A')
    for k, (x, y) in enumerate(((75, 8), (62, 17), (88, 17), (49, 28), (101, 28), (37, 39), (113, 39))): oval(a, x, y, 8, 5, INK); oval(a, x, y, 7, 4, g[k % 2]); a.rect(x - 4, y - 1, 8, 1, g[2])
    disc(a, 75, 83, 16, INK); disc(a, 75, 83, 15, BRASS[0]); disc(a, 75, 83, 12, CREAM); [a.rect(75 + round(10 * math.sin(q * math.pi / 6)), 83 - round(10 * math.cos(q * math.pi / 6)), 1 + (q % 3 == 0), 1 + (q % 3 == 0), INK) for q in range(12)]; a.rect(74, 75, 2, 9, INK); a.rect(72, 77, 2, 7, WINE[1]); a.rect(74, 82, 3, 3, CORAL)
    a.rect(55, 26, 40, 35, INK); a.rect(56, 27, 38, 33, '#2C1B2E'); a.rect(45, 27, 11, 33, INK); a.rect(46, 28, 9, 31, w[2]); a.rect(48, 32, 5, 22, w[0]); a.rect(94, 27, 11, 33, INK); a.rect(95, 28, 9, 31, w[2]); a.rect(97, 32, 5, 22, w[0])
    # the bird, on its spring, with its hat on
    [a.rect(70, 56 - q * 2, 12, 1, SILVER[0]) for q in range(3)]; b = ('#5AA9D6', '#3C82B4', '#9AD2EE'); oval(a, 76, 47, 15, 11, INK); oval(a, 76, 47, 14, 10, b[0]); oval(a, 76, 51, 10, 6, CREAM); poly(a, [(88, 42), (100, 38), (98, 46), (89, 50)], INK); poly(a, [(88, 43), (98, 40), (96, 45), (89, 48)], b[1]); oval(a, 82, 46, 6, 5, b[1]); oval(a, 66, 40, 11, 10, INK); oval(a, 66, 40, 10, 9, b[0]); oval(a, 63, 35, 5, 3, b[2]); poly(a, [(57, 40), (47, 43), (58, 46)], INK); poly(a, [(57, 41), (50, 43), (58, 45)], Y); a.rect(61, 41, 6, 1, INK); a.px(60, 40, INK); a.px(67, 40, INK); a.rect(66, 44, 4, 2, '#F29BB8')
    poly(a, [(60, 33), (74, 30), (62, 11)], INK); poly(a, [(62, 31), (72, 29), (63, 14)], CORAL); line(a, 63, 24, 68, 23, YL, 2); line(a, 63, 18, 66, 18, YL); disc(a, 62, 11, 3, INK); disc(a, 62, 11, 2, YL)
    # its weights, two fir cones
    for x in (56, 94): line(a, x, 102, x, 106, SILVER[1])
    a.rect(34, 101, 82, 6, INK); a.rect(35, 102, 80, 4, w[2])
    # what it has around: garlands, a drum of confetti
    for x, y, c in ((12, 70, CORAL), (134, 64, '#5FD0B4')): line(a, x, y + 12, x + 4, 108, SILVER[1]); oval(a, x, y, 11, 13, INK); oval(a, x, y, 10, 12, c); oval(a, x - 3, y - 5, 3, 4, mix(c, '#FFFFFF', .5))
    a.rect(8, 104, 16, 7, INK); a.rect(9, 105, 14, 5, NAVY[2]); a.rect(130, 104, 16, 7, INK); a.rect(131, 105, 14, 5, WINE[2]); return cropped(a)


# ---------------------------------------------------------------- on the shelves
def grapes():
    a = Art(38, 34); r = [(8, 14), (14, 13), (20, 13), (26, 14), (11, 9), (17, 8), (23, 9), (14, 4), (20, 4), (29, 11), (6, 10), (17, 14)]
    for x, y in r: disc(a, x, y, 4, INK)
    for x, y in r: disc(a, x, y, 3, GRAPE[1]); disc(a, x, y - 1, 2, GRAPE[0]); a.px(x - 1, y - 2, GRAPE[2])
    poly(a, [(2, 17), (33, 17), (27, 27), (8, 27)], NAVY[2]); a.rect(2, 16, 32, 2, Y); a.rect(14, 27, 8, 3, NAVY[1]); a.rect(9, 30, 18, 3, NAVY[0]); a.rect(9, 30, 18, 1, NAVY[4]); return inked(a)


def hat(c, d, l, dots):
    a = Art(28, 36); poly(a, [(13, 5), (25, 32), (1, 32)], c); poly(a, [(13, 5), (25, 32), (17, 32)], d); [a.rect(x, y, 3, 3, dots) for x, y in ((11, 13), (7, 21), (15, 20), (10, 27), (19, 27))]; a.rect(0, 31, 26, 3, l); disc(a, 13, 4, 3, l); [a.px(13 + x, 4 + y, '#FFFFFF') for x, y in ((-3, -1), (0, -4), (3, 0))]; return inked(a)


def blower():
    """Unrolls, and makes the noise you are thinking of."""
    a = Art(44, 20); a.rect(1, 9, 9, 4, CREAM); a.rect(9, 7, 4, 8, CORAL); a.rect(13, 8, 18, 6, '#5FD0B4'); [a.rect(x, 8, 3, 6, Y) for x in (15, 22, 29)]
    for q in range(40): an = q / 40 * 4 * math.pi; R = 8 - q * .16; a.rect(33 + R * math.sin(an) * .9, 8 - R * math.cos(an) * .8 + 1, 3, 2, ('#5FD0B4', Y)[(q // 4) % 2])
    return inked(a)


def mask():
    a = Art(42, 32); c = WINE; poly(a, [(2, 8), (12, 6), (20, 10), (28, 6), (38, 8), (36, 18), (28, 22), (20, 17), (12, 22), (4, 18)], c[2]); poly(a, [(2, 8), (12, 6), (20, 10), (28, 6), (38, 8), (38, 11), (28, 9), (20, 13), (12, 9), (2, 11)], c[4]); [oval(a, x, 14, 5, 3, INK) for x in (11, 29)]; [line(a, 20 + s * q, 8, 20 + s * q * 2.2, 0, col, 2) for s, q, col in ((-1, 2, CORAL), (1, 2, Y), (-1, 4, '#5FD0B4'), (1, 4, '#F29BB8'), (1, 0, CREAM))]; disc(a, 20, 9, 2, Y); line(a, 37, 16, 40, 30, BRASS[0], 2); return inked(a)


def hourglass():
    a = Art(26, 36); [a.rect(2, y, 20, 4, BRASS[0]) or a.rect(2, y, 20, 1, BRASS[4]) for y in (0, 31)]; [a.rect(x, 4, 2, 27, WINE[2]) for x in (3, 19)]; poly(a, [(6, 4), (18, 4), (18, 10), (13, 17), (18, 25), (18, 31), (6, 31), (6, 25), (11, 17), (6, 10)], '#D8F0F6'); poly(a, [(7, 9), (17, 9), (13, 16), (11, 16)], Y); a.rect(12, 16, 1, 12, Y); poly(a, [(12, 24), (17, 30), (7, 30)], Y); a.rect(7, 5, 1, 5, '#FFFFFF'); return inked(a)


def alarm():
    a = Art(32, 36); [disc(a, x, 6, 5, CORAL) or disc(a, x - 1, 5, 2, '#FF9A8A') for x in (7, 23)]; a.rect(14, 1, 3, 6, SILVER[1]); line(a, 7, 32, 4, 35, CORALD, 3); line(a, 23, 32, 26, 35, CORALD, 3); disc(a, 15, 20, 13, CORALD); disc(a, 15, 20, 12, CORAL); disc(a, 15, 20, 9, CREAM); [a.px(15 + round(7 * math.sin(q * math.pi / 6)), 20 - round(7 * math.cos(q * math.pi / 6)), INK) for q in range(12)]; line(a, 15, 20, 15, 14, INK, 1); line(a, 15, 20, 13, 15, INK); disc(a, 15, 20, 1, INK); return inked(a)


def pocket():
    a = Art(30, 38); [a.rect(4 + q * 2, 1 + round(2 * math.sin(q)), 2, 2, BRASS[2]) for q in range(11)]; a.rect(12, 6, 5, 5, BRASS[1]); disc(a, 14, 23, 12, BRASS[1]); disc(a, 13.5, 22.5, 11, BRASS[2]); disc(a, 14, 23, 9, CREAM); [a.rect(14 + round(7 * math.sin(q * math.pi / 2)), 23 - round(7 * math.cos(q * math.pi / 2)), 2, 2, INK) for q in range(4)]; a.rect(14, 18, 1, 6, INK); line(a, 14, 23, 12, 19, INK); a.rect(13, 27, 3, 2, CORAL); return inked(a)


def small_ball():
    m = mirrorball(0); a = Art(m.w, m.h + 6); a.blit(m, 0, 0); a.a[:3] = 0; a.rect(11, m.h - 3, 20, 6, INK); a.rect(12, m.h - 2, 18, 4, BRASS[0]); a.rect(12, m.h - 2, 18, 1, BRASS[4]); return cropped(a)


def firstday():
    a = Art(30, 36); a.rect(0, 4, 28, 30, CREAM); a.rect(0, 4, 28, 8, CORAL); a.rect(0, 4, 28, 1, '#FF9A8A'); a.rect(0, 32, 28, 2, '#D8C7A6'); [a.rect(x, 1, 3, 6, SILVER[1]) for x in (6, 19)]; a.rect(13, 15, 4, 14, NAVY[0]); a.rect(10, 17, 3, 3, NAVY[0]); a.rect(9, 27, 12, 3, NAVY[0]); [a.rect(x, y, 2, 1, q) for x, y, q in ((3, 15, Y), (22, 18, '#5FD0B4'), (4, 24, '#F29BB8'), (23, 26, CORAL))]; return inked(a)


def rattle():
    """The carraca: more noise."""
    a = Art(36, 34); line(a, 4, 30, 13, 17, WINE[2], 4); line(a, 4, 30, 13, 17, WINE[4]); disc(a, 14, 15, 6, BRASS[1]); disc(a, 14, 15, 4, BRASS[2]); [a.rect(14 + 7 * math.cos(q * math.pi / 4) - 1, 15 + 7 * math.sin(q * math.pi / 4) - 1, 3, 3, BRASS[0]) for q in range(8)]; poly(a, [(15, 4), (32, 1), (34, 9), (17, 15)], NAVY[2]); poly(a, [(15, 4), (32, 1), (33, 3), (15, 7)], NAVY[4]); a.rect(20, 7, 9, 2, Y); return inked(a)


def cog_(): return cropped(wheel(16, 10, 0, 5))


def sparklers():
    a = Art(32, 42)
    for x, y, c in ((7, 9, Y), (23, 7, '#8FC4F2'), (15, 14, '#F29BB8')):
        line(a, x, y, 15, 34, SILVER[1])
        for q in range(12): an = q * math.pi / 6; n = 6 if q % 2 == 0 else 4; [a.px(x + math.cos(an) * e, y + math.sin(an) * e, '#FFFFFF' if e < 3 else c) for e in range(n)]
    a.rect(8, 26, 15, 14, '#CFE6F0'); a.rect(9, 27, 3, 12, '#FFFFFF'); a.rect(8, 32, 15, 3, CORAL); pot = Art(32, 42); pot.a[25:] = a.a[25:]; pot.outline(INK); a.blit(pot, 0, 0); return cropped(a)


def tophat():
    a = Art(38, 28); a.rect(8, 2, 21, 20, INK); a.rect(9, 3, 19, 18, NAVY[1]); a.rect(9, 3, 4, 18, NAVY[2]); a.rect(8, 15, 21, 4, Y); a.rect(8, 15, 21, 1, YL); a.rect(1, 21, 35, 5, INK); a.rect(2, 22, 33, 3, NAVY[1]); a.rect(2, 22, 33, 1, NAVY[4]); star = [(29 + (6 if q % 2 == 0 else 2.5) * math.cos(-math.pi / 2 + q * math.pi / 5), 13 + (6 if q % 2 == 0 else 2.5) * math.sin(-math.pi / 2 + q * math.pi / 5)) for q in range(10)]; poly(a, star, CORAL); return inked(a)


def star_lamp():
    a = Art(17, 24); a.rect(8, 0, 1, 7, BRASS[1]); star = Art(17, 24); poly(star, [(8.5 + (8 if q % 2 == 0 else 3.6) * math.cos(-math.pi / 2 + q * math.pi / 5), 14 + (8 if q % 2 == 0 else 3.6) * math.sin(-math.pi / 2 + q * math.pi / 5)) for q in range(10)], Y); star.outline(INK); star.rect(7, 11, 3, 4, YL); star.rect(8, 12, 1, 2, '#FFFFFF'); a.blit(star, 0, 0); return a


def side():
    def extra(a):
        for y in (24, 126, 226): a.rect(2, y, 122, 10, BRASS[3]); a.rect(2, y + 1, 122, 7, BRASS[0]); a.rect(2, y + 1, 122, 1, BRASS[4]); a.rect(2, y + 7, 122, 1, BRASS[1]); [a.rect(x, y + 3, 3, 3, BRASS[3]) or a.rect(x, y + 3, 2, 2, BRASS[4]) for x in range(8, 120, 14)]
    return sidebar(['#2B3D6C', '#253560', '#36497C', '#1A2648', '#4A5F96'], extra=extra, carved=True)


def drawings():
    for t, n in HOURS.items(): yield f'TowerFace{n}', face(t, 108); yield f'TowerFaceLarge{n}', face(t, 134); yield f'TowerUnder{n}', works(t); yield f'TowerEdge{n}', trim(t)
    for k, a in (('Wall', wall()), ('Foot', dado()), ('Floor', dancefloor())): yield from hourly('Tower' + k, a, LIT, BY_THE_FIRE)
    for k, a in (('Mirror', mirrorball()), ('Balloons', balloons()), ('Table', table()), ('Gramophone', gramophone()), ('Bell', bell_()), ('StageSmall', stage(188)), ('StageMedium', stage(212)), ('StageLarge', stage(252)), ('Shelf', rack())): yield from nightly('Tower' + k, a, LIT, BY_THE_FIRE)
    for f in range(4): yield f'TowerWheel{f + 1}', wheel(24, 12, f)
    for f in range(6): yield f'TowerBigWheel{f + 1}', wheel(36, 18, f, 6, SILVER)
    for f in range(5): yield f'TowerPendulum{f + 1}', pendulum(f); yield f'TowerFireGold{f + 1}', burst(f, Y); yield f'TowerFireRose{f + 1}', burst(f, '#FF7FA6'); yield f'TowerFireMint{f + 1}', burst(f, '#6FE3C4')
    for f in range(3): yield f'TowerShine{f + 1}', shine(f)
    yield 'TowerShade', veil(8, 9, '#0E1034', lambda k: .42 * (1 - k) ** 1.2); yield 'TowerCuckoo', cuckoo(); yield 'TowerLamp', star_lamp(); yield 'TowerSide', side()
    yield 'TowerBoard', plaque(NAVY, extra=lambda a: a.rect(0, 14, a.w, 1, BRASS[0]) or a.rect(0, 2, a.w, 1, BRASS[0])); yield 'TowerCounter', counter(NAVY, extra=lambda a: a.rect(0, 1, a.w, 4, BRASS[0]) or a.rect(0, 1, a.w, 1, BRASS[4]) or a.rect(0, 4, a.w, 1, BRASS[1])); yield 'TowerAwning', canopy(((NAVY[1], NAVY[4], NAVY[3]), (Y, YL, YD)), (BRASS[0], BRASS[4]))
    yield 'TowerBox', crate(BRASS, extra=lambda a: [a.blit(wheel(8, 8, 0, 4, SILVER), x, 7) for x in (22, 39, 56)])
    for k, a in (('Grapes', grapes()), ('HatCoral', hat(CORAL, CORALD, YL, CREAM)), ('HatBlue', hat(NAVY[2], NAVY[1], '#F29BB8', Y)), ('Blower', blower()), ('Mask', mask()), ('Hourglass', hourglass()), ('Alarm', alarm()), ('Pocket', pocket()), ('Ball', small_ball()), ('FirstDay', firstday()), ('Rattle', rattle()), ('Cog', cog_()), ('Sparklers', sparklers()), ('TopHat', tophat())): yield 'Tower' + k, a
