"""A ship between two worlds: a planet through the glass, buttons nobody dares
to press, a little robot that sweeps and, below, the hold with its reactor and
somebody who did not pay for the ticket."""
from .comun import *

METAL = ['#7F8BB4', '#6672A0', '#A3AED2', '#3E4873', '#D3DAF0']
DARK = ['#3E4873', '#333C64', '#525E8E', '#232A4C', '#7F8BB4']
HULL = {'dia': ['#2F3B66', '#28335A', '#3D4B7C', '#1C2444'], 'tarde': ['#382F5E', '#302752', '#4A3F75', '#211A3E'], 'noche': ['#1F2649', '#1A203F', '#2C3560', '#11162E']}
SPACE_TINT = {'dia': None, 'tarde': ((.90, .76, .88), (12, 2, 14)), 'noche': ((.56, .58, .82), (4, 4, 18))}
CYAN, MINT = '#5CE1F0', '#7CF0B0'
LIGHTS = (CYAN, MINT, CORAL, Y, YL, '#C8FFF8', '#FF6FA8')
WORLD = {'dia': ('#2F8FB0', '#1F6A92', '#5CC0C8', '#8FD070', '#5FA860', '#FFFFFF'), 'tarde': ('#E8935A', '#C0605A', '#F8C680', '#D97A50', '#A84A58', '#FFE6B8'), 'noche': ('#7A6AC8', '#5548A0', '#A79AE6', '#6A58B8', '#4A3C92', '#D6CCFF')}


# ---------------------------------------------------------------- outside
def planet(t, R=38):
    """Lit from the left: an ocean world, a gas giant with its ring, a moon."""
    w = WORLD[t]; W = 2 * R + (52 if t == 'tarde' else 8); a = Art(W, 2 * R + 8); cx, cy = W // 2, R + 4; r = random.Random(5)
    spots = [(r.uniform(-.8, .8), r.uniform(-.8, .8), r.uniform(.08, .24)) for _ in range(9)]
    def ring(front):
        for q in range(0, 1440):
            an = q * math.pi / 720
            if (math.sin(an) > 0) != front: continue
            for k, c in ((1.42, w[2]), (1.47, w[2]), (1.52, w[5]), (1.6, w[3]), (1.65, w[3])): x, y = R * k * math.cos(an), R * k * .26 * math.sin(an); a.px(cx + x, cy + y + x * .16, c); a.px(cx + x, cy + y + x * .16 + 1, c)
    if t == 'tarde': ring(False)
    for y in range(-R, R + 1):
        for x in range(-R, R + 1):
            d = math.hypot(x, y) / R
            if d > 1.005: continue
            u, v = x / R, y / R; c = w[0]
            if t == 'dia':
                q = 1 / max(.35, math.sqrt(max(.02, 1 - d * d * .8))); m, n = u * q, v * q  # flat map, rounder towards the rim
                land = math.sin(m * 3.1 + .6) * math.cos(n * 2.6 - .5) + .45 * math.sin(m * 7.3 + n * 5.1) + .28 * math.sin(n * 12.7 - m * 9.1)
                if land > .5: c = w[3] if land < .95 else w[4]
                elif land > .38: c = w[2]
                swirl = math.sin(n * 7.5 + 1.1 * math.sin(m * 3.7 + 1) + .5 * math.sin(m * 11)) + .7 * math.sin(m * 5.3 - n * 3.7 + 2)
                if swirl > 1.18: c = w[5]
                elif swirl > 1.05 and (x + y) % 2: c = w[5]
                if abs(v) > .9 + .03 * math.sin(u * 14): c = w[5]
            elif t == 'tarde':
                k = math.sin(v * 11 + .5 * math.sin(u * 5 + v * 9)); c = w[2] if k > .55 else w[3] if k < -.5 else w[0]
                if ((u - .1) / .26) ** 2 + ((v - .34) / .11) ** 2 < 1: c = w[4] if ((u - .1) / .18) ** 2 + ((v - .34) / .06) ** 2 > 1 else w[5]
            else:
                for sx, sy, sr in spots:
                    q = math.hypot(u - sx, v - sy)
                    if q < sr: c = w[3] if (u - sx) + (v - sy) > -sr * .3 else w[4]
                    elif q < sr * 1.16 and u - sx + v - sy > 0: c = w[2]
            light = -(u * .72 + v * .5) + (1 - d) * .35 + (BAYER[y % 4, x % 4] - .5) * .22
            if light < -.52: c = mix(c, '#0A0C22', .78)
            elif light < -.18: c = mix(c, '#141438', .48)
            elif light > .55: c = mix(c, '#FFFFFF', .18)
            a.px(cx + x, cy + y, c)
    if t == 'tarde': ring(True)
    halo = Art(a.w, a.h)
    for y in range(a.h):
        for x in range(a.w):
            d = math.hypot(x - cx, y - cy)
            if R < d <= R + 3 and (x + y) % 2 == 0 and (x - cx) * .72 + (y - cy) * .5 < R * .3: halo.px(x, y, w[2])
    halo.blit(a, 0, 0); return halo


def moonlet(t):
    w = WORLD[{'dia': 'tarde', 'tarde': 'noche', 'noche': 'dia'}[t]]; a = Art(15, 15); disc(a, 7, 7, 6, mix(w[1], '#141438', .45)); disc(a, 6, 6, 5, w[0]); disc(a, 5, 5, 2, w[2]); a.rect(8, 8, 2, 1, w[1]); return a


def shuttle(f):
    """Another ship, very far, with its tail light."""
    a = Art(20, 9); a.rect(6, 3, 10, 3, '#C9D3F0'); a.rect(8, 2, 5, 1, '#FFFFFF'); a.rect(16, 4, 2, 1, '#C9D3F0'); a.rect(6, 5, 10, 1, '#7F8BB4'); a.rect(5, 1, 3, 2, '#7F8BB4'); a.rect(12, 3, 2, 1, CYAN); a.rect(2 if f else 4, 4, 4 if f else 2, 1, Y); a.px(5, 4, '#FFFFFF'); a.px(9, 7, CORAL if f else '#5A3A66'); return a


# ---------------------------------------------------------------- the cabin
def plate(a, x, y, w, h, c):
    a.rect(x, y, w, h, c[3]); a.rect(x, y, w - 1, h - 1, c[0]); a.rect(x, y, w - 1, 1, c[2]); a.rect(x, y, 1, h - 1, c[2]); a.rect(x + 1, y + h - 2, w - 2, 1, c[1])
    for q in ((x + 2, y + 2), (x + w - 4, y + 2), (x + 2, y + h - 4), (x + w - 4, y + h - 4)): a.px(*q, c[3])


def bulkhead():
    """What is under the glass: 256 wide and repeated."""
    a = Tile(TILE_W, 66, METAL[0]); c = METAL; a.rect(0, 0, TILE_W, 9, INK); a.rect(0, 1, TILE_W, 7, c[2]); a.rect(0, 1, TILE_W, 2, c[4]); a.rect(0, 6, TILE_W, 2, c[1])
    for i in range(4): plate(a, i * 64, 9, 64, 42, c)
    a.rect(0, 51, TILE_W, 15, c[1]); a.rect(0, 51, TILE_W, 1, c[3]); a.rect(0, 53, TILE_W, 4, CORAL); a.rect(0, 53, TILE_W, 1, '#FF9A6B'); a.rect(0, 58, TILE_W, 1, CREAM); a.rect(0, 64, TILE_W, 2, c[3])
    a.rect(9, 15, 30, 18, INK); a.rect(10, 16, 28, 16, '#16264A')  # a chart of where we are
    for q in range(28): a.px(10 + q, 24 + int(5 * math.sin(q * .42)), CYAN)
    for q in range(3, 28, 6): a.rect(10 + q, 17, 1, 14, '#22386A')
    a.rect(44, 15, 3, 3, MINT); a.rect(49, 15, 3, 3, Y); a.rect(54, 15, 3, 3, CORAL)
    for y in (22, 26, 30): a.rect(44, y, 13, 2, c[3])
    for y in range(17, 44, 5): a.rect(74, y, 44, 3, c[3]); a.rect(74, y, 44, 1, c[1])
    a.rect(137, 14, 46, 32, c[3]); a.rect(138, 15, 44, 30, c[1])
    r = random.Random(4)
    for y in range(17, 44, 5):
        for x in range(141, 180, 5): a.rect(x, y, 3, 3, r.choice([c[3], c[3], CYAN, MINT, CORAL, Y, c[2]]))
    disc(a, 214, 29, 12, c[3]); disc(a, 214, 29, 10, c[2]); disc(a, 214, 29, 8, c[1]); disc(a, 214, 29, 2, c[3])
    for k in range(3): an = k * math.pi / 3; line(a, 214 - 8 * math.cos(an), 29 - 8 * math.sin(an), 214 + 8 * math.cos(an), 29 + 8 * math.sin(an), c[4])
    a.rect(232, 15, 18, 9, Y); [a.rect(x, 15, 3, 9, INK) for x in (234, 240, 246)]; a.rect(232, 28, 18, 2, c[3]); a.rect(232, 32, 12, 2, c[3]); return a


def rib():
    a = Art(10, 32); c = METAL; a.rect(0, 0, 10, 32, INK); a.rect(1, 0, 8, 32, c[0]); a.rect(1, 0, 2, 32, c[4]); a.rect(7, 0, 2, 32, c[1]); a.rect(4, 6, 2, 2, c[3]); a.rect(4, 22, 2, 2, c[3]); return a


def ceiling():
    a = Tile(TILE_W, 15); c = METAL; a.rect(0, 0, TILE_W, 11, c[1]); a.rect(0, 8, TILE_W, 3, c[0]); a.rect(0, 10, TILE_W, 1, c[2]); a.rect(0, 11, TILE_W, 1, INK)
    for x in range(20, TILE_W, 64): a.rect(x, 2, 26, 4, INK); a.rect(x + 1, 3, 24, 2, '#C8FFF8')
    for x in range(0, TILE_W, 64): a.rect(x, 0, 1, 11, c[3])
    return a


def deck():
    """Wide plates in a line, one with a grip, one smooth."""
    a = Tile(TILE_W, 64, DARK[0]); c = DARK; y = 0
    for k, n in enumerate((9, 13, 18, 24)):
        for i in range(4):
            x = i * 64; face = mix(c[0], c[1], .55) if (i + k) % 2 else c[0]; a.rect(x, y, 64, n, face); a.rect(x, y, 64, 1, c[2]); a.rect(x, y, 1, n, c[2]); a.rect(x + 63, y, 1, n, c[3]); a.rect(x, y + n - 1, 64, 1, c[3])
            if (i + k) % 2:
                for yy in range(y + 3, y + n - 3, 4):
                    for q in range(5 + (yy // 4 % 2) * 4, 58, 8): a.rect(x + q, yy, 3, 1, c[2]); a.rect(x + q, yy + 1, 3, 1, c[3])
            else:
                for q in ((3, 2), (59, 2), (3, n - 4), (59, n - 4)): a.rect(x + q[0], y + q[1], 2, 1, c[3])
        y += n
    return a


def tube():
    """Something grows in there, and it is happy."""
    a = Art(36, 82); c = METAL; a.rect(3, 0, 30, 9, c[0]); a.rect(3, 0, 30, 2, c[4]); a.rect(3, 7, 30, 2, c[3]); a.rect(8, 3, 20, 2, CYAN); a.rect(5, 9, 26, 56, '#1E5A78')
    for x in range(5, 31): a.rect(x, 9, 1, 56, mix('#2E8FA8', '#17405E', abs(x - 14) / 17))
    r = random.Random(3)
    for k in range(7):
        x = 10 + k * 2.6; n = r.randrange(18, 40)
        for q in range(n): xx = x + 2.4 * math.sin(q * .22 + k); a.rect(xx, 64 - q, 2 if q < n * .7 else 1, 1, ('#54B04A', '#2E8B49', '#8FD04E')[k % 3])
    for x, y in ((12, 30), (20, 24), (17, 40)): disc(a, x, y, 3, '#FF8FC0'); disc(a, x, y, 1, YL)
    a.rect(8, 12, 2, 46, '#BFF4FF'); a.rect(11, 12, 1, 30, '#7CD3EC'); a.rect(1, 65, 34, 16, c[0]); a.rect(1, 65, 34, 2, c[4]); a.rect(1, 77, 34, 4, c[1]); a.rect(6, 70, 12, 5, INK); a.rect(7, 71, 10, 3, MINT); a.rect(22, 70, 3, 3, CORAL); a.rect(27, 70, 3, 3, Y); return grown(a)


def grown(a): o = Art(a.w + 2, a.h + 2); o.blit(a, 1, 1); return o.outline(INK)


def bubbles(f):
    a = Art(22, 52); r = random.Random(7)
    for _ in range(9):
        x, y, q = r.randrange(2, 19), r.randrange(52), r.choice([1, 1, 2]); y = (y - f * 13) % 52
        if y > 48: continue
        if q == 2: a.rect(x, y + 1, 1, 2, '#D8FBFF'); a.rect(x + 1, y, 2, 1, '#D8FBFF'); a.rect(x + 3, y + 1, 1, 2, '#9BE4F2'); a.rect(x + 1, y + 3, 2, 1, '#9BE4F2')
        else: a.rect(x, y, 2, 2, '#D8FBFF')
    return a


def suit():
    """Ready for a walk."""
    a = Art(40, 78); w, d, l = '#E9EDF8', '#B4BDD8', '#FFFFFF'; a.rect(18, 0, 3, 5, METAL[1]); disc(a, 19, 16, 13, w); disc(a, 19, 16, 11, l); oval(a, 20, 17, 9, 8, INK); oval(a, 20, 17, 8, 7, '#2C5490'); a.rect(14, 12, 6, 2, '#7CD3EC'); a.rect(13, 14, 2, 4, '#7CD3EC'); a.rect(25, 21, 2, 1, '#7CD3EC')
    a.rect(8, 29, 23, 24, w); a.rect(8, 29, 2, 24, l); a.rect(27, 30, 4, 23, d); a.rect(2, 31, 7, 22, w); a.rect(30, 31, 7, 22, d); a.rect(2, 50, 7, 6, CORAL); a.rect(30, 50, 7, 6, CORALD); a.rect(12, 34, 14, 10, INK); a.rect(13, 35, 12, 8, METAL[0]); a.rect(14, 36, 3, 2, CORAL); a.rect(18, 36, 3, 2, MINT); a.rect(14, 40, 10, 1, CYAN)
    a.rect(9, 53, 9, 18, w); a.rect(20, 53, 9, 18, d); a.rect(8, 70, 11, 6, CORAL); a.rect(19, 70, 11, 6, CORALD); a.rect(2, 36, 7, 2, Y); a.rect(30, 36, 7, 2, Y); return grown(a)


def seat():
    a = Art(50, 62); c = [CORAL, CORALD, '#FF9A6B']; a.rect(8, 2, 28, 36, c[0]); a.rect(10, 0, 24, 3, c[2]); a.rect(8, 2, 2, 36, c[2]); a.rect(32, 3, 4, 35, c[1]); a.rect(13, 4, 17, 9, CREAM); a.rect(13, 11, 17, 2, '#D8C7A6')
    for y in (18, 25, 32): a.rect(12, y, 19, 1, c[1])
    a.rect(4, 36, 40, 10, c[0]); a.rect(4, 36, 40, 2, c[2]); a.rect(4, 43, 40, 3, c[1])
    for x in (0, 38): a.rect(x, 26, 9, 5, METAL[1]); a.rect(x, 26, 9, 1, METAL[4]); a.rect(x + 3, 31, 3, 8, METAL[3])
    a.rect(39, 23, 2, 4, Y); a.rect(41, 24, 2, 2, CORALD); a.rect(20, 46, 8, 8, METAL[1]); a.rect(20, 46, 2, 8, METAL[4]); a.rect(8, 54, 32, 5, METAL[0]); a.rect(8, 54, 32, 1, METAL[4]); a.rect(8, 58, 32, 2, METAL[3]); return grown(a)


def crates():
    a = Art(64, 50); c = METAL
    def one(x, y, w, h, tint):
        a.rect(x, y, w, h, INK); a.rect(x + 1, y + 1, w - 2, h - 2, tint[0]); a.rect(x + 1, y + 1, w - 2, 2, tint[2]); a.rect(x + 1, y + h - 4, w - 2, 3, tint[1]); a.rect(x + 1, y + h // 2 - 2, w - 2, 5, tint[1]); a.rect(x + w // 2 - 4, y + h // 2 - 4, 9, 8, INK); a.rect(x + w // 2 - 3, y + h // 2 - 3, 7, 6, Y)
        for q in (x + 3, x + w - 5): a.rect(q, y + 4, 2, 2, tint[1]); a.rect(q, y + h - 8, 2, 2, tint[1])
    one(0, 26, 32, 24, c); one(33, 27, 30, 23, ['#4C8FA8', '#39708A', '#7CC4D4']); one(12, 2, 34, 25, ['#C98A54', '#A8683F', '#E3AE72']); return a


def projector():
    a = Art(48, 16); a.rect(3, 6, 42, 9, METAL[0]); a.rect(3, 6, 42, 1, METAL[4]); a.rect(3, 12, 42, 3, METAL[1]); a.rect(10, 1, 28, 5, METAL[1]); a.rect(10, 1, 28, 1, METAL[4]); a.rect(14, 2, 20, 2, CYAN); a.rect(16, 2, 16, 1, '#FFFFFF')
    for x in (8, 14, 36): a.rect(x, 9, 3, 2, (CORAL, MINT, Y)[x % 3])
    return grown(a)


def hologram(f):
    """A world that turns, made of light."""
    a = Art(44, 50); cx, cy, R = 22, 19, 15
    for y in range(36, 50):
        for x in range(cx - 9 + (50 - y) // 3 - 4, cx + 9 - (50 - y) // 3 + 5):
            if (x + y) % 2 == 0 and y % 3: a.px(x, y, '#3FA8C8')
    for y in range(-R, R + 1):
        for x in range(-R, R + 1):
            d = math.hypot(x, y)
            if d > R + .3: continue
            u = math.asin(max(-1, min(1, x / max(1, math.sqrt(max(1, R * R - y * y)))))) + f * math.pi / 8; v = y / R; land = math.sin(u * 2 + 1.5 * math.sin(v * 3)) + .8 * math.sin(v * 5 + u * 4) > .55
            if d > R - 1: a.px(cx + x, cy + y, '#C8FFF8')
            elif land: a.px(cx + x, cy + y, CYAN if (x + y) % 2 or d < R * .7 else '#9FF4FF')
            elif y % 3 == 0: a.px(cx + x, cy + y, '#2F88A8')
    for q in range(0, 360, 4):
        an = math.radians(q); x, y = 21 * math.cos(an), 5 * math.sin(an)
        if math.sin(an) > 0 or abs(x) > R: a.px(cx + x, cy + y + x * .2, '#9FF4FF')
    an = f * math.pi / 2 + .5; x, y = 21 * math.cos(an), 5 * math.sin(an); a.rect(cx + x - 1, cy + y + x * .2 - 1, 3, 3, '#FFFFFF') if math.sin(an) > 0 or abs(x) > R else None; return a


def sweeper(f):
    """It has been cleaning the same corner since launch."""
    a = Art(28, 22); a.rect(3, 8, 20, 9, '#E9EDF8'); a.rect(5, 6, 16, 3, '#FFFFFF'); a.rect(3, 14, 20, 3, '#B4BDD8'); a.rect(6, 9, 11, 5, INK); a.rect(8 + (f == 2), 10, 2, 3, CYAN) if f != 3 else a.rect(8, 12, 2, 1, CYAN); a.rect(13 + (f == 2), 10, 2, 3, CYAN) if f != 3 else a.rect(13, 12, 2, 1, CYAN)
    a.rect(18, 1, 1, 5, METAL[1]); a.rect(17, 0, 3, 2, CORAL if f != 1 else YL); a.rect(20, 10, 2, 2, CORAL)
    for x in (7, 18): disc(a, x, 18, 2, METAL[3]); a.px(x + (f % 2), 18, METAL[4])
    for q in range(3): a.rect(1 - (q + f) % 2, 16 + q, 3, 1, Y)
    return grown(a)


def podium(w):
    """The television is bolted to the deck, just in case."""
    a = Art(w, 18); c = METAL; a.rect(0, 0, w, 18, INK); a.rect(1, 1, w - 2, 6, c[0]); a.rect(1, 1, w - 2, 1, c[4]); a.rect(1, 6, w - 2, 1, c[3]); a.rect(5, 7, w - 10, 10, c[1]); a.rect(5, 16, w - 10, 1, c[3]); a.rect(8, 9, w - 16, 3, INK); a.rect(9, 10, w - 18, 1, CYAN)
    for x in range(14, w - 14, 30): a.rect(x, 10, 8, 1, '#FFFFFF')
    for x in (4, w - 7): a.rect(x, 3, 3, 2, c[3]); a.px(x, 3, c[4])
    for x in (1, w - 5): a.rect(x, 8, 4, 10, INK)
    for q in range(6): a.rect(w // 2 - 24 + q * 8, 13, 4, 2, Y); a.rect(w // 2 - 20 + q * 8, 13, 4, 2, INK)
    return a


# ---------------------------------------------------------------- the hold
def hull(t):
    c = HULL[t]; a = Tile(TILE_W, 256, c[0]); r = random.Random(8)
    for y in range(0, 256, 64):
        for x in range(0, TILE_W, 64):
            k = (x // 64 + y // 64) % 2; a.rect(x, y, 64, 64, mix(c[0], c[1], .7) if k else c[0]); a.rect(x, y, 64, 1, c[2]); a.rect(x, y, 1, 64, c[2]); a.rect(x + 63, y, 1, 64, c[3]); a.rect(x, y + 63, 64, 1, c[3])
            for q in ((3, 3), (59, 3), (3, 59), (59, 59)): a.rect(x + q[0], y + q[1], 2, 2, c[3]); a.px(x + q[0], y + q[1], c[2])
    for x, y, n in ((74, 80, 40), (200, 140, 36), (12, 206, 40)):
        for q in range(3): a.rect(x, y + q * 5, n, 2, c[3]); a.rect(x, y + q * 5 + 2, n, 1, c[2])
    for y0 in (44, 172):
        a.rect(0, y0, TILE_W, 1, c[3]); a.rect(0, y0 + 1, TILE_W, 3, mix(c[2], c[0], .4)); a.rect(0, y0 + 1, TILE_W, 1, c[2]); a.rect(0, y0 + 4, TILE_W, 1, c[3])
        for x in (40, 168): a.rect(x, y0 - 1, 6, 7, c[3]); a.rect(x + 1, y0, 4, 5, c[2])
    return a


def beam(t):
    """The thickness of the deck, with its stripes and its lights."""
    a = Art(TILE_W, 32); a.a[13:] = hull(t).a[:19]; at_ = lambda c: '#%02x%02x%02x' % tuple(int(v) for v in at(Art(1, 1, c), t, tints=SPACE_TINT).a[0, 0, :3]); m = [at_(c) for c in METAL]; y1, k1 = at_(Y), at_('#2A2440')
    a.rect(0, 3, TILE_W, 11, INK); a.rect(0, 4, TILE_W, 3, m[0]); a.rect(0, 4, TILE_W, 1, m[4]); a.rect(0, 12, TILE_W, 1, m[1])
    for x in range(TILE_W):
        for y in range(7, 12): a.px(x, y, y1 if (x + y) % 16 < 8 else k1)
    for x in range(12, TILE_W, 64): a.rect(x, 14, 24, 4, INK); a.rect(x + 1, 14, 22, 3, '#C8FFF8'); a.rect(x + 1, 16, 22, 1, CYAN)
    dark = HULL[t][3]
    for y in range(14, 22):
        for x in range(TILE_W):
            if 11 < x % 64 < 36 and y < 18: continue
            if (22 - y) / 10 > BAYER[y % 4, x % 4]: a.px(x, y, dark)
    return a


def rack():
    a = Art(TILE_W, 10); c = METAL; a.rect(0, 0, TILE_W, 10, INK); a.rect(0, 1, TILE_W, 7, c[0]); a.rect(0, 1, TILE_W, 1, c[4]); a.rect(0, 6, TILE_W, 2, c[1])
    for x in range(0, TILE_W, 32): a.rect(x + 14, 3, 4, 2, INK); a.rect(x + 14, 3, 4, 1, CYAN); a.px(x + 2, 4, c[3]); a.px(x + 29, 4, c[3]); a.rect(x, 1, 1, 7, c[3])
    return a


def screen_sign():
    a = Art(TILE_W, 17, '#141B38'); a.rect(0, 0, TILE_W, 1, '#7F8BB4'); a.rect(0, 1, TILE_W, 1, '#22305C'); a.rect(0, 15, TILE_W, 2, '#22305C')
    for y in range(3, 15, 2): a.rect(0, y, TILE_W, 1, '#18213F')
    return a


def dashboard():
    a = Art(64, 80, '#2C3560'); a.rect(0, 0, 64, 1, METAL[2]); a.rect(0, 74, 64, 6, '#1C2444'); a.rect(0, 74, 64, 1, '#11162E')
    for y in range(8, 74, 16): a.rect(0, y + 7, 64, 1, '#232B50')
    a.rect(0, 1, 1, 73, '#3D4B7C'); a.rect(63, 1, 1, 73, '#1C2444'); return a


def side_hull():
    c = ['#333E6A', '#2C365E', '#43507F', '#1E2646']; a = Art(126, 256, c[0])
    for y in range(0, 256, 64):
        a.rect(0, y, 126, 1, c[2]); a.rect(0, y + 63, 126, 1, c[3])
        for x in (5, 117): a.rect(x, y + 5, 2, 2, c[3]); a.rect(x, y + 57, 2, 2, c[3]); a.px(x, y + 5, c[2]); a.px(x, y + 57, c[2])
    a.rect(0, 0, 3, 256, c[3]); a.rect(3, 0, 1, 256, c[2]); a.rect(122, 0, 3, 256, c[1]); a.rect(124, 0, 1, 256, c[3]); a.rect(125, 0, 1, 256, INK); return a


def pad():
    a = Art(98, 26); c = METAL; a.rect(0, 0, 98, 26, INK); a.rect(1, 1, 96, 7, c[0]); a.rect(1, 1, 96, 1, c[4]); a.rect(1, 7, 96, 1, c[3]); a.rect(4, 8, 90, 17, c[1]); a.rect(4, 22, 90, 3, c[3])
    for x in range(8, 90, 8): a.rect(x, 11, 4, 4, Y if (x // 8) % 2 else INK)
    a.rect(8, 17, 82, 3, INK); a.rect(9, 18, 80, 1, CYAN); return a


def reactor():
    """The heart of the ship."""
    a = Art(112, 80); c = METAL; a.rect(8, 6, 96, 70, c[1]); a.rect(8, 6, 96, 2, c[4]); a.rect(8, 72, 96, 4, c[3]); a.rect(8, 6, 2, 68, c[2])
    for x in (0, 100): a.rect(x, 18, 12, 46, c[0]); a.rect(x, 18, 12, 2, c[4]); [a.rect(x + 2, y, 8, 3, c[3]) for y in range(24, 60, 7)]; [a.rect(x + 2, y, 8, 1, CORAL) for y in range(24, 60, 14)]
    disc(a, 56, 41, 30, INK); disc(a, 56, 41, 28, c[0]); disc(a, 56, 41, 25, c[3]); disc(a, 56, 41, 23, INK)
    for y in range(-22, 23):
        for x in range(-22, 23):
            d = math.hypot(x, y); an = math.atan2(y, x); k = d / 22 + .16 * math.sin(an * 3 + d * .5) + (BAYER[y % 4, x % 4] - .5) * .2
            if d <= 22: a.px(56 + x, 41 + y, '#FFFFFF' if k < .24 else '#C8FFF8' if k < .42 else CYAN if k < .64 else '#2F88C8' if k < .86 else '#1F4A8E')
    for k in range(8): an = k * math.pi / 4 + .39; disc(a, 56 + 26.5 * math.cos(an), 41 + 26.5 * math.sin(an), 1, c[4])
    for x in (16, 84): a.rect(x, 12, 12, 8, INK); a.rect(x + 1, 13, 10, 6, MINT if x == 16 else Y); a.rect(x + 3, 15, 6, 1, INK)
    return grown(a)


def stowaway():
    """There is one more on board than on the list."""
    a = Art(60, 50); w = ['#C98A54', '#A8683F', '#E3AE72', '#6B4238']; g = ['#7BC96B', '#4E9A52', '#B4EC96']
    a.rect(4, 20, 52, 6, w[3]); oval(a, 30, 21, 17, 13, g[1]); oval(a, 29, 20, 16, 12, g[0]); oval(a, 24, 14, 7, 4, g[2])
    for x, d in ((17, -1), (41, 1)): line(a, x, 12, x + d * 4, 3, g[1], 2); disc(a, x + d * 5, 3, 2, YL)
    for x in (20, 34): a.rect(x, 21, 6, 1, INK); a.px(x - 1, 20, INK); a.px(x + 6, 20, INK)
    a.rect(28, 24, 4, 1, INK); a.rect(16, 24, 3, 2, '#F2A08A'); a.rect(41, 24, 3, 2, '#F2A08A'); a.rect(12, 27, 8, 5, g[0]); a.rect(40, 27, 8, 5, g[0])
    a.rect(3, 29, 54, 20, w[0]); a.rect(3, 29, 54, 2, w[2]); a.rect(3, 38, 54, 1, w[3]); a.rect(3, 45, 54, 4, w[1]); a.rect(8, 29, 4, 20, w[1]); a.rect(48, 29, 4, 20, w[1]); a.rect(14, 27, 5, 5, g[0]); a.rect(41, 27, 5, 5, g[0]); a.rect(24, 33, 13, 11, CREAM); a.rect(26, 36, 9, 1, w[3]); a.rect(26, 39, 6, 1, w[3])
    for x, y, n in ((47, 10, 4), (52, 3, 5)): a.rect(x, y, n, 1, '#FFFFFF'); a.rect(x, y + n - 1, n, 1, '#FFFFFF'); [a.px(x + n - 1 - q, y + q, '#FFFFFF') for q in range(n)]
    return grown(a)


# ---------------------------------------------------------------- little things
def port():
    a = Art(26, 26); disc(a, 12, 12, 12, INK); disc(a, 12, 12, 11, METAL[0]); disc(a, 11, 11, 9, METAL[2]); disc(a, 12, 12, 8, INK); disc(a, 12, 12, 7, '#141B48')
    for x, y in ((8, 9), (15, 7), (12, 14), (17, 15), (9, 16)): a.px(x, y, CREAM)
    disc(a, 14, 16, 3, '#E8935A'); disc(a, 13, 15, 1, '#F8C680'); [a.px(*q, METAL[3]) for q in ((12, 1), (12, 23), (1, 12), (23, 12))]; return cropped(a)


def valve():
    a = Art(28, 28); a.rect(11, 0, 5, 28, METAL[1]); a.rect(11, 0, 1, 28, METAL[2]); disc(a, 13, 13, 11, CORALD); disc(a, 13, 13, 10, CORAL); disc(a, 13, 13, 7, INK); disc(a, 13, 13, 6, HULL['dia'][0])
    for k in range(3): an = k * math.pi / 3 + .5; line(a, 13 - 9 * math.cos(an), 13 - 9 * math.sin(an), 13 + 9 * math.cos(an), 13 + 9 * math.sin(an), CORAL, 2)
    disc(a, 13, 13, 3, CORALD); disc(a, 13, 13, 1, YL); return grown(a)


def gauge():
    a = Art(24, 24); disc(a, 11, 11, 11, METAL[0]); disc(a, 11, 11, 9, INK); disc(a, 11, 11, 8, CREAM)
    for q in range(9): an = math.pi * (.85 + q * .16); a.rect(11 + 7 * math.cos(an), 11 + 7 * math.sin(an), 1, 1, CORALD if q > 6 else INK)
    line(a, 11, 11, 15, 6, CORAL, 2); a.rect(10, 11, 3, 3, INK); a.rect(8, 16, 7, 2, MINT); return grown(a)


def lamp():
    a = Art(11, 17); a.rect(5, 0, 1, 4, INK); a.rect(1, 4, 9, 3, INK); a.rect(2, 4, 7, 2, METAL[2]); a.rect(1, 7, 9, 7, INK); a.rect(2, 7, 7, 6, CYAN); a.rect(3, 7, 4, 5, '#C8FFF8'); a.rect(4, 8, 2, 3, '#FFFFFF'); a.rect(3, 14, 5, 1, INK); return a


def rocket():
    a = Art(24, 38); poly(a, [(11, 0), (5, 11), (18, 11)], CORAL); a.rect(5, 11, 13, 17, CREAM); a.rect(15, 11, 3, 17, '#D8C7A6'); a.rect(5, 11, 1, 17, '#FFFFFF'); disc(a, 11, 17, 3, INK); disc(a, 11, 17, 2, CYAN); a.rect(5, 24, 13, 2, CORAL); poly(a, [(5, 20), (0, 30), (5, 29)], CORAL); poly(a, [(18, 20), (23, 30), (18, 29)], CORALD); a.rect(8, 28, 7, 3, METAL[1]); a.rect(9, 31, 5, 3, Y); a.rect(10, 34, 3, 2, CORAL); return grown(a)


def helmet():
    a = Art(32, 28); disc(a, 14, 13, 12, '#E9EDF8'); disc(a, 13, 12, 10, '#FFFFFF'); oval(a, 17, 13, 9, 8, INK); oval(a, 17, 13, 8, 7, '#C98A12'); oval(a, 16, 12, 6, 5, Y); a.rect(13, 8, 4, 2, '#FFF6DF'); a.rect(4, 23, 21, 4, METAL[0]); a.rect(4, 23, 21, 1, METAL[4]); a.rect(1, 11, 3, 6, CORAL); return grown(a)


def moonrock():
    a = Art(28, 28); r = random.Random(3); a.rect(3, 22, 22, 5, WD_[0]); a.rect(3, 22, 22, 1, WD_[1]); oval(a, 14, 13, 10, 9, '#8D86A8', .08); oval(a, 12, 11, 7, 6, '#B4AECB', .08)
    for x, y, q in ((10, 9, 2), (17, 13, 3), (11, 17, 1), (20, 8, 1)): disc(a, x, y, q, '#6F6890'); a.px(x - q, y - q, '#D3CEE6')
    a.rect(10, 24, 8, 2, Y); return grown(a)


WD_ = ('#A8683F', '#E3AE72')


def food():
    """Dinner is served."""
    a = Art(20, 28); a.rect(2, 3, 15, 23, METAL[2]); a.rect(2, 3, 2, 23, '#FFFFFF'); a.rect(15, 3, 2, 23, METAL[1]); a.rect(1, 1, 17, 3, METAL[0]); [a.px(x, 1, METAL[4]) for x in range(1, 18, 2)]; a.rect(4, 9, 11, 11, CREAM); poly(a, [(9.5, 10), (5, 18), (14, 18)], Y); a.rect(8, 14, 2, 2, CORAL); a.rect(11, 16, 2, 1, CORAL); a.rect(5, 22, 9, 1, METAL[3]); return grown(a)


def satellite():
    a = Art(44, 24)
    for x in (1, 27): a.rect(x, 6, 14, 11, '#2C5490'); a.rect(x, 6, 14, 1, '#6B9BE0'); [a.rect(x + q, 6, 1, 11, '#6B9BE0') for q in (4, 9)]; a.rect(x, 11, 14, 1, '#6B9BE0')
    a.rect(15, 10, 12, 3, METAL[3]); a.rect(16, 5, 10, 14, YD); a.rect(16, 5, 10, 2, YL); a.rect(23, 5, 3, 14, '#A8683F'); a.rect(20, 1, 1, 4, METAL[2]); a.rect(18, 0, 5, 2, CORAL); poly(a, [(17, 19), (25, 19), (27, 23), (15, 23)], METAL[2]); return grown(a)


def cell():
    a = Art(16, 30); a.rect(1, 1, 13, 4, METAL[0]); a.rect(1, 1, 13, 1, METAL[4]); a.rect(2, 5, 11, 18, '#1E5A3E'); a.rect(3, 5, 9, 18, MINT); a.rect(4, 5, 3, 18, '#D8FFE8'); [a.rect(3, y, 9, 1, '#4EBE84') for y in (9, 14, 19)]; a.rect(1, 23, 13, 5, METAL[0]); a.rect(1, 23, 13, 1, METAL[4]); a.rect(5, 25, 5, 1, Y); return grown(a)


def disks():
    a = Art(26, 26)
    for k, (x, y, c) in enumerate(((4, 2, '#3D6FB5'), (1, 5, CORAL))): a.rect(x, y, 20, 19, INK); a.rect(x + 1, y + 1, 18, 17, c); a.rect(x + 5, y + 1, 10, 6, METAL[2]); a.rect(x + 11, y + 2, 2, 4, INK); a.rect(x + 4, y + 10, 12, 8, CREAM); a.rect(x + 6, y + 12, 8, 1, METAL[1]); a.rect(x + 6, y + 15, 5, 1, METAL[1])
    return cropped(a)


def sprout():
    a = Art(24, 32); a.rect(3, 21, 17, 9, METAL[0]); a.rect(3, 21, 17, 1, METAL[4]); a.rect(3, 27, 17, 3, METAL[1]); a.rect(6, 24, 4, 2, MINT); a.rect(4, 20, 15, 1, '#5A3531'); line(a, 11, 20, 11, 9, '#2E8B49', 2); oval(a, 7, 9, 5, 3, '#54B04A'); oval(a, 17, 7, 5, 3, '#54B04A'); a.rect(4, 8, 5, 1, '#8FD04E'); a.rect(14, 6, 5, 1, '#8FD04E')
    for x in range(1, 23): h = 1 + int(19 * (1 - math.sqrt(max(0, 1 - ((x - 11.5) / 11) ** 2)))); a.px(x, h, '#BFF4FF')
    a.rect(1, 18, 1, 4, '#BFF4FF'); a.rect(22, 18, 1, 4, '#7CD3EC'); a.rect(4, 6, 1, 6, '#FFFFFF'); return grown(a)


def specimen():
    """It says hello if nobody is looking."""
    a = Art(24, 34); a.rect(3, 1, 17, 5, METAL[0]); a.rect(3, 1, 17, 1, METAL[4]); a.rect(2, 6, 19, 24, '#1E5A78'); a.rect(3, 6, 17, 24, '#2F88A8'); oval(a, 11, 17, 6, 6, '#FF8FC0'); oval(a, 10, 15, 3, 2, '#FFC4DE'); [a.rect(x, 21, 2, 4 + (x % 3), '#E0609A') for x in (6, 10, 14)]; a.rect(8, 16, 2, 3, INK); a.rect(13, 16, 2, 3, INK); a.rect(10, 20, 3, 1, INK); a.rect(4, 7, 1, 20, '#BFF4FF'); a.rect(1, 29, 21, 4, METAL[0]); a.rect(1, 29, 21, 1, METAL[4]); return grown(a)


def drawings():
    lit = LIGHTS
    for t, n in HOURS.items():
        yield f'ShipPlanet{n}', planet(t); yield f'ShipMoon{n}', moonlet(t); yield f'ShipHull{n}', hull(t); yield f'ShipEdge{n}', beam(t)
        for name, a in (('Bulkhead', bulkhead()), ('Ceiling', ceiling()), ('Deck', deck()), ('Rib', rib())): yield f'Ship{name}{n}', at(a, t, lit, SPACE_TINT)
    for name, a in (('Tube', tube()), ('Suit', suit()), ('Seat', seat()), ('Crates', crates()), ('Projector', projector()), ('PodiumSmall', podium(188)), ('PodiumMedium', podium(212)), ('PodiumLarge', podium(252)), ('Rack', rack())): yield from nightly('Ship' + name, a, lit, SPACE_TINT)
    for f in range(3): yield f'ShipBubbles{f + 1}', bubbles(f)
    for f in range(4): yield f'ShipHologram{f + 1}', hologram(f)
    for f in range(4): yield f'ShipSweeper{f + 1}', sweeper(f)
    for f in range(2): yield f'ShipShuttle{f + 1}', shuttle(f)
    yield 'ShipShade', veil(8, 9, '#0A0C22', lambda k: .4 * (1 - k) ** 1.2); yield 'ShipBoard', screen_sign(); yield 'ShipCounter', dashboard(); yield 'ShipSide', side_hull(); yield 'ShipPad', pad(); yield 'ShipLamp', lamp()
    yield 'ShipAwning', canopy(((Y, YL, YD), ('#333C64', '#525E8E', '#232A4C')), (METAL[0], METAL[4]))
    for name, a in (('Reactor', reactor()), ('Stowaway', stowaway()), ('Port', port()), ('Valve', valve()), ('Gauge', gauge()), ('Rocket', rocket()), ('Helmet', helmet()), ('MoonRock', moonrock()), ('Food', food()), ('Satellite', satellite()), ('Cell', cell()), ('Disks', disks()), ('Sprout', sprout()), ('Specimen', specimen())): yield 'Ship' + name, a
