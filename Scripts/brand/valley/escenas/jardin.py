"""A garden of cherry trees by a temple: petals that fall, a bamboo that fills
and tips over and, below, the old stones and somebody in the hot spring."""
from .comun import *

LAC = ['#C23B34', '#98292E', '#DE5A48', '#6B1D28', '#F08A6C']
BLOOM = ['#F29BB8', '#D9779B', '#FFC4D6', '#A9527A', '#FFE9F0']
BARK = ['#6A4650', '#50323F', '#8A6068', '#38222F', '#A67C80']
CANE = ['#A9B565', '#86944C', '#CCD58C', '#5C6A3A', '#E6ECB4']
SLAB = ['#BDB6C4', '#A49CAF', '#D6D0DA', '#857C94', '#ECE8EE']
GRAVEL = ['#D9D0D2', '#BDB1B8', '#EFE8E6', '#A396A2']
MOSS = ['#7FA65A', '#5F8A4C', '#A4C46E', '#44693F']
ROOF = ['#3F6E74', '#2E555E', '#5C9094', '#20404A', '#86B4B2']
PAPER, GLOW = '#FFE9BE', '#FFD27A'
STONE = {'dia': ['#435A4E', '#394E45', '#54705F', '#2A3B36'], 'tarde': ['#54445A', '#483A4E', '#675570', '#34283C'], 'noche': ['#2A3454', '#232C48', '#364368', '#181F36']}
FAR = {'dia': ('#8FC6CE', '#A6D6D2', '#F4FBF6', '#F0B8CC', '#8CC29A'), 'tarde': ('#A85C86', '#C27490', '#FFE0C0', '#D87C98', '#8E5E86'), 'noche': ('#34407E', '#3E4C8E', '#A9B4E6', '#5A4C92', '#2C3A72')}
LIT = (PAPER, GLOW)


# ---------------------------------------------------------------- far away
def mountains_(t):
    """One mountain with snow and, before it, hills with their own cherries."""
    c, l, snow, pink, green = FAR[t]; a = Tile(TILE_W, 96); peak = 96
    for x in range(-86, 87):
        h = 82 * math.exp(-abs(x) / 44) + 4 - 60 * math.exp(-86 / 44) * abs(x) / 86; top = 96 - h if abs(x) > 6 else 96 - 82 * math.exp(-6 / 44) - 4 + (x % 3 == 0)
        a.rect(peak + x, top, 1, 96 - int(top), c); a.rect(peak + x, top, 1, 2, l)
        cap = 40 + 5 * math.sin(x * .8) + 4 * math.sin(x * .37 + 1)
        if top < cap: a.rect(peak + x, top, 1, cap - top, snow if x < 4 + (cap - top) * .3 else mix(snow, c, .35))
    for x in range(TILE_W):
        n = 18 + 7 * math.sin(2 * math.pi * 2 * x / TILE_W) + 3 * math.sin(2 * math.pi * 5 * x / TILE_W + 1); a.rect(x, 96 - n, 1, n, mix(c, green, .6))
    r = random.Random(3)
    for _ in range(46):
        x = r.randrange(TILE_W); y = 84 + r.randrange(10) - 4 * math.sin(2 * math.pi * 2 * x / TILE_W); q = r.randrange(4, 8); w = mix(pink, c, r.uniform(.1, .4))
        for yy in range(-q, q + 1):
            for xx in range(-q, q + 1):
                if xx * xx + yy * yy * 1.5 <= q * q and 0 <= y + yy < 96: a.rect((x + xx) % TILE_W, y + yy, 1, 1, mix(w, '#FFFFFF', .2) if xx + yy < -q * .7 else w)
    return a


def pagoda(t):
    """Five roofs, one on another, and a bell that nobody sees."""
    a = Art(92, 148); y = 22; a.rect(45, 0, 2, 20, YD); [a.rect(43, q, 6, 1, Y) for q in range(5, 18, 3)]; disc(a, 45.5, 2, 1, YL)
    for k in range(5):
        half = 21 + k * 5; body = 11 + k * 4
        for q in range(8):
            w = half - 9 + q * 1.15 + (2.6 if q == 7 else 0) - (q < 2) * 2; c = ROOF[4] if q == 0 else ROOF[2] if q < 3 else ROOF[0] if q < 6 else ROOF[1]; a.rect(46 - w, y + q, 2 * w, 1, c)
        for s in (-1, 1): a.rect(46 + s * (half + 1) - 1, y + 5, 3, 2, ROOF[2]); a.rect(46 + s * (half + 2) - 1, y + 3, 2, 2, Y)
        for x in range(int(46 - half + 6), int(46 + half - 4), 5): a.rect(x, y + 2, 1, 5, ROOF[1])
        a.rect(46 - half + 5, y + 8, 2 * half - 10, 2, LAC[3]); h = 13 if k < 4 else 20; a.rect(46 - body, y + 10, 2 * body, h, LAC[1]); a.rect(46 - body, y + 10, 2 * body, 2, LAC[3])
        n = 2 + k // 2 * 1
        for i in range(n):
            x = 46 - body + (2 * body) * (i + .5) / n - 3; a.rect(x, y + 13, 6, h - 5, INK); a.rect(x + 1, y + 14, 4, h - 7, PAPER); a.rect(x + 3, y + 14, 1, h - 7, LAC[3])
        for x in (46 - body, 46 + body - 2): a.rect(x, y + 10, 2, h, LAC[0])
        a.rect(46 - body - 2, y + 9 + h, 2 * body + 4, 2, LAC[2]); y += 10 + h
    a.rect(14, y, 64, 148 - y, SLAB[1]); a.rect(14, y, 64, 1, SLAB[2]); return a.outline(INK)


# ---------------------------------------------------------------- the garden
def bloom(a, blobs, seed=1, dense=1):
    """Flowers in clouds: from the back to the front, each with its light."""
    r = random.Random(seed); c = BLOOM; m = Art(a.w, a.h)
    for x, y, q in blobs: oval(m, x, y + 2, q * 1.18, q * .92, c[3], .08)
    for x, y, q in blobs: oval(m, x, y, q * 1.12, q * .84, c[1], .08)
    for x, y, q in blobs: oval(m, x - q * .1, y - q * .16, q * .94, q * .62, c[0], .1)
    for x, y, q in blobs: oval(m, x - q * .24, y - q * .36, q * .62, q * .32, c[2], .16); oval(m, x - q * .34, y - q * .48, q * .28, q * .12, c[4])
    solid = m.a[..., 3] > 0
    steps = [tuple(hx(c[k])) for k in (3, 1, 0, 2, 4)]  # from the shade to the light
    for _ in range(int(solid.sum() / 9 * dense)):
        # Bunches: each a little lighter above and a little darker below.
        x, y, q = r.randrange(a.w), r.randrange(a.h), r.choice((2, 2, 3, 4))
        if not solid[y, x]: continue
        here = steps.index(tuple(int(v) for v in m.a[y, x, :3])) if tuple(int(v) for v in m.a[y, x, :3]) in steps else 2
        lift = min(4, here + r.choice((0, 1))); low = max(0, here - 1); tone = lambda k: '#%02x%02x%02x' % steps[k]
        oval(m, x, y + 1, q, q * .7, tone(low)); oval(m, x, y, q, q * .6, tone(here)); m.rect(x - q + 1, y - int(q * .5), q, 1, tone(lift))
    solid = solid | (m.a[..., 3] > 0)
    m.a[~solid] = 0
    for _ in range(int(sum(q for *_, q in blobs) * .7)):  # loose petals on the rim
        x, y, q = r.choice(blobs); an = r.uniform(0, 2 * math.pi); px_, py_ = x + q * 1.24 * math.cos(an), y + q * .98 * math.sin(an)
        if 0 <= px_ < a.w - 1 and 0 <= py_ < a.h and not solid[int(py_), int(px_)]: m.rect(px_, py_, 2, 1, c[1])
    a.blit(m, 0, 0)


def cherry():
    a = Art(176, 196); c = BARK
    def limb(points, w0, w1):
        n = 60
        for q in range(n + 1):
            u = q / n; k = min(len(points) - 2, int(u * (len(points) - 1))); v = u * (len(points) - 1) - k; p = [points[max(0, min(len(points) - 1, k + d))] for d in (-1, 0, 1, 2)]
            x, y = (.5 * (2 * p[1][i] + (p[2][i] - p[0][i]) * v + (2 * p[0][i] - 5 * p[1][i] + 4 * p[2][i] - p[3][i]) * v * v + (3 * p[1][i] - p[0][i] - 3 * p[2][i] + p[3][i]) * v ** 3) for i in (0, 1)); w = w0 + (w1 - w0) * u
            disc(a, x, y, w, c[1]); disc(a, x - w * .3, y, max(.6, w * .6), c[0]); a.rect(x - w * .8, y, max(1, w * .4), 2, c[2])
    limb([(96, 118), (120, 96), (146, 74), (160, 52)], 5, 2.4); limb([(88, 112), (58, 92), (30, 70)], 5, 2.2); limb([(90, 120), (92, 84), (84, 50), (92, 30)], 6, 2.4); limb([(106, 200), (100, 170), (86, 146), (92, 116)], 10, 6)
    for x, y, s in ((94, 193, -1), (112, 193, 1)): poly(a, [(x, y - 10), (x + s * 14, 195), (x - s * 4, 195)], c[1])
    for x, y, n in ((96, 178, 7), (90, 160, 6), (90, 140, 5), (97, 188, 5), (94, 128, 5)): a.rect(x, y, n, 1, c[3]); a.rect(x - 2, y + 2, 3, 1, c[4])
    a.outline(INK)
    bloom(a, [(30, 62, 22), (62, 40, 26), (100, 26, 27), (138, 42, 25), (156, 66, 18), (118, 62, 22), (82, 66, 20), (48, 78, 15), (16, 80, 11), (164, 88, 10), (128, 84, 13)], 4); return a


def fence():
    """Canes tied with rope, 256 wide and repeated."""
    a = Tile(TILE_W, 46); c = CANE
    for i, x in enumerate(range(0, TILE_W, 8)):
        top = 4 + (i * 5 % 3); a.rect(x, top, 7, 46 - top, c[0]); a.rect(x, top, 2, 46 - top, c[2]); a.rect(x + 5, top, 2, 46 - top, c[1]); a.rect(x + 7, top, 1, 46 - top, c[3]); a.rect(x, top - 1, 7, 1, c[4]); a.rect(x + 2, top, 3, 1, c[3])
        for y in range(12 + (i * 7) % 11, 46, 17): a.rect(x, y, 7, 1, c[3]); a.rect(x, y + 1, 7, 1, c[4])
    for y in (13, 32):
        a.rect(0, y, TILE_W, 5, c[1]); a.rect(0, y, TILE_W, 1, c[4]); a.rect(0, y + 1, TILE_W, 1, c[2]); a.rect(0, y + 4, TILE_W, 1, c[3])
        for x in range(12, TILE_W, 32): a.rect(x, y - 1, 3, 7, BARK[1]); a.rect(x, y - 1, 1, 7, BARK[2]); a.rect(x + 1, y + 5, 1, 4, BARK[1])
    return a


def hedge():
    """What grows at the foot of the fence."""
    a = Tile(TILE_W, 18); c = MOSS; r = random.Random(8)
    for x in range(TILE_W): n = 8 + 3.4 * math.sin(2 * math.pi * 5 * x / TILE_W) + 2 * math.sin(2 * math.pi * 13 * x / TILE_W + 1); a.rect(x, 18 - n, 1, n, c[1]); a.rect(x, 18 - n, 1, 2, c[2]); a.rect(x, 18 - n + 2, 1, max(0, n * .3), c[0])
    for _ in range(50): x, y = r.randrange(TILE_W), r.randrange(10, 18); a.rect(x, y, 2, 1, r.choice((c[3], c[0], c[2], BLOOM[2], BLOOM[0])))
    return a


def patio():
    """Gravel, raked every morning, and the petals of the same afternoon."""
    a = Tile(TILE_W, 64, GRAVEL[0]); r = random.Random(12); tau = 2 * math.pi
    for x in range(TILE_W):
        bend = 2.6 * math.sin(tau * 2 * x / TILE_W + .8) + 1.5 * math.sin(tau * 3 * x / TILE_W + 2)
        for k in range(11):
            y = [0, 4, 9, 14, 19, 25, 31, 37, 44, 51, 58][k] + bend * (.6 + k * .06); a.rect(x, y, 1, 1, GRAVEL[2]); a.rect(x, y + 1, 1, 1 + (k > 5), GRAVEL[1]); a.rect(x, y + 2 + (k > 5), 1, 1, GRAVEL[3]) if (x * 7 + k * 5) % 11 < 4 else None
    for _ in range(70): a.rect(r.randrange(TILE_W), r.randrange(64), r.choice((1, 2)), 1, r.choice((GRAVEL[1], GRAVEL[2], GRAVEL[3])))
    for _ in range(52): x, y = r.randrange(TILE_W), r.randrange(64); a.rect(x, y, 2, 1, r.choice((BLOOM[0], BLOOM[2], BLOOM[0], BLOOM[1]))); a.rect(x + r.choice((0, 1)), y + 1, 1, 1, BLOOM[1])
    return a


def lantern():
    """A lamp of stone, with moss on its hat."""
    a = Art(34, 66); c = SLAB; a.rect(14, 0, 5, 5, c[0]); poly(a, [(12, 4), (21, 4), (33, 14), (33, 17), (0, 17), (0, 14)], c[1]); poly(a, [(12, 4), (20, 4), (28, 13), (3, 13)], c[0]); a.rect(8, 7, 8, 2, c[2]); a.rect(2, 13, 14, 2, MOSS[0]); a.rect(6, 12, 8, 1, MOSS[2]); a.rect(24, 13, 6, 2, MOSS[1])
    a.rect(7, 17, 19, 14, c[1]); a.rect(7, 17, 3, 14, c[2]); a.rect(11, 19, 11, 10, INK); a.rect(12, 20, 9, 8, GLOW); a.rect(13, 21, 5, 5, PAPER); a.rect(16, 20, 1, 8, INK); a.rect(3, 31, 27, 4, c[0]); a.rect(3, 31, 27, 1, c[2]); a.rect(3, 34, 27, 1, c[3])
    a.rect(12, 35, 10, 22, c[1]); a.rect(12, 35, 3, 22, c[2]); a.rect(20, 35, 2, 22, c[3]); a.rect(12, 44, 10, 1, c[3]); a.rect(6, 57, 22, 8, c[0]); a.rect(6, 57, 22, 1, c[2]); a.rect(6, 62, 22, 3, c[1]); a.rect(8, 60, 7, 3, MOSS[0]); a.rect(20, 61, 6, 2, MOSS[1]); return grow(a).outline(INK)


def bridge():
    """Over a stream that is only blue stones."""
    a = Art(118, 52); c = LAC
    for x in range(118): a.rect(x, 44 + int(1.4 * math.sin(x * .3)), 1, 8, '#4E9FB4'); a.rect(x, 44 + int(1.4 * math.sin(x * .3)), 1, 1, '#9BE0E4') if x % 9 < 5 else None
    arc = lambda x, h: h - 18 * math.sin(math.pi * (x + 6) / 130)
    for x in range(4, 114): y = arc(x, 40); a.rect(x, y, 1, 7, c[1]); a.rect(x, y, 1, 2, c[4]); a.rect(x, y + 2, 1, 2, c[0]); a.rect(x, y + 6, 1, 1, c[3])
    for x in range(4, 114): y = arc(x, 24); a.rect(x, y, 1, 3, c[0]); a.rect(x, y, 1, 1, c[4]); a.rect(x, y + 8, 1, 2, c[1])
    for x in range(6, 114, 21): y = arc(x, 40); a.rect(x, y - 20, 4, 21, c[0]); a.rect(x, y - 20, 1, 21, c[2]); a.rect(x + 3, y - 20, 1, 21, c[3]); a.rect(x - 1, y - 22, 6, 2, YD); a.rect(x, y - 25, 4, 3, Y); a.rect(x, y - 25, 1, 3, YL)
    return grow(a).outline(INK)


def bonsai(big=True):
    a = Art(48, 48); limb = [(24, 38), (18, 32), (22, 26), (32, 22), (30, 15)]
    for p, q in zip(limb, limb[1:]): line(a, *p, *q, BARK[1], 4); line(a, *p, *q, BARK[0], 2)
    line(a, 20, 28, 10, 24, BARK[0], 2)
    for x, y, rx, ry in ((9, 21, 9, 5), (34, 21, 11, 5), (28, 11, 14, 7)): oval(a, x, y, rx, ry, MOSS[3]); oval(a, x, y - 1, rx - 1, ry - 1, MOSS[1]); oval(a, x - 2, y - 2, rx * .6, ry * .4, MOSS[2])
    a.rect(10, 38, 28, 8, '#3D6FB5'); a.rect(10, 38, 28, 1, '#8FBCEB'); a.rect(8, 37, 32, 3, '#5A8FD0'); a.rect(10, 44, 28, 2, '#2B4C8C'); a.rect(14, 41, 20, 1, CREAM); a.rect(12, 46, 4, 2, '#2B4C8C'); a.rect(32, 46, 4, 2, '#2B4C8C'); return inked(a)


def boulders():
    a = Art(58, 40); c = SLAB
    for x, y, rx, ry in ((20, 26, 19, 20), (43, 31, 14, 12)): oval(a, x, y, rx, ry, c[3], .05); oval(a, x - 1, y - 1, rx - 2, ry - 2, c[1], .05); oval(a, x - 4, y - ry * .4, rx * .62, ry * .4, c[0], .08); oval(a, x - 5, y - ry * .56, rx * .4, ry * .2, c[2])
    a.a[39:] = 0
    for x, n in ((3, 16), (22, 14), (36, 20)): oval(a, x + n / 2, 38, n / 2, 5, MOSS[1]); oval(a, x + n / 2 - 1, 37, n / 2 - 1, 3, MOSS[0])
    a.a[39:] = 0; return inked(a)


def podium(w):
    """The step of the temple: red wood and brass."""
    a = Art(w, 18); c = LAC; a.rect(0, 0, w, 18, INK); a.blit(wood(w - 2, 6, c, 4), 1, 1); a.rect(1, 1, w - 2, 1, c[4]); a.rect(1, 6, w - 2, 1, c[3]); a.rect(5, 7, w - 10, 10, c[1]); a.rect(5, 16, w - 10, 1, c[3])
    for x in range(12, w - 14, 22): a.rect(x, 9, 14, 5, INK); a.rect(x + 1, 10, 12, 3, c[3]); [a.rect(x + q, 10, 1, 3, c[1]) for q in range(3, 13, 3)]
    for x in (1, w // 2 - 4, w - 9): a.rect(x, 1, 8, 6, YD); a.rect(x, 1, 8, 1, YL); a.rect(x + 3, 3, 2, 2, INK)
    for x in (1, w - 5): a.rect(x, 8, 4, 10, c[0]); a.rect(x, 8, 1, 10, c[2])
    return a


# ---------------------------------------------------------------- what moves
def petals(f):
    """They come down turning, always to the same side."""
    a = Tile(72, 96); r = random.Random(14)
    for i in range(13):
        x, y, s = r.randrange(72), r.randrange(96), r.uniform(0, 6); y = (y + f * 16) % 96; x = (x - f * 12 + 3 * math.sin(f * 2.1 + s)) % 72; k = (i + f) % 3; c = (BLOOM[2], BLOOM[0], BLOOM[4])[i % 3]
        if k == 0: a.rect(x, y, 3, 1, c); a.rect(x + 1, y + 1, 2, 1, BLOOM[1])
        elif k == 1: a.rect(x, y, 2, 2, c)
        else: a.rect(x, y, 1, 2, c); a.rect(x + 1, y + 1, 1, 1, BLOOM[1])
    return a


def spout(f):
    """It fills, it tips over, it knocks and it starts again."""
    a = Art(62, 50); c = CANE; oval(a, 44, 42, 17, 7, SLAB[3]); oval(a, 44, 41, 16, 6, SLAB[0]); oval(a, 44, 40, 12, 4, '#2F7F98'); oval(a, 43, 39, 9, 2, '#7CD0DA'); a.rect(30, 42, 28, 1, SLAB[2]); a.rect(34, 45, 10, 2, MOSS[0])
    line(a, 2, 8, 2, 48, c[1], 4); line(a, 1, 8, 1, 48, c[2]); line(a, 2, 13, 22, 17, c[0], 4); line(a, 2, 12, 22, 16, c[4])  # the pipe
    for x in (21, 27): a.rect(x, 26, 3, 22, c[1]); a.rect(x, 26, 1, 22, c[2])
    ends = (((12, 34), (40, 22)), ((12, 30), (42, 27)), ((11, 22), (42, 37)))[f]
    line(a, *ends[0], *ends[1], c[3], 8); line(a, *ends[0], *ends[1], c[0], 6); line(a, ends[0][0], ends[0][1] - 1, ends[1][0], ends[1][1] - 1, c[2], 2); a.rect(ends[1][0] - 1, ends[1][1] - 2, 3, 5, c[3]); a.rect(24, 27, 3, 3, BARK[1])
    y1 = ends[1][1]
    for y in range(18, 24 if f == 0 else 27 if f == 1 else 30): a.rect(23 + (y - 18) * .5, y, 2, 1, '#9BE4F2' if y % 3 else '#FFFFFF')
    if f == 2:
        for q in range(8): a.rect(43 + q * .5, 33 + q, 4, 1, '#9BE4F2' if q % 2 else '#FFFFFF')
        for x, y in ((36, 34), (52, 33), (55, 37), (39, 31)): a.rect(x, y, 2, 2, '#D8FBFF')
    return grow(a).outline(INK)


def bird(f):
    """Green, round and very busy."""
    a = Art(20, 16); g, d, l = '#8DBB52', '#6A963F', '#B9DC7C'; oval(a, 9, 8, 6, 5, g); oval(a, 9, 10, 4, 3, CREAM); oval(a, 8, 5, 4, 2, l); poly(a, [(14, 8), (19, 5 if f == 1 else 8), (19, 7 if f == 1 else 10), (14, 11)], d); hx_ = 3 if f != 2 else 4; oval(a, hx_ + 2, 5 + (f == 2) * 2, 4, 4, g); a.rect(hx_, 4 + (f == 2) * 2, 3, 3, '#FFFFFF'); a.rect(hx_ + 1, 5 + (f == 2) * 2, 1, 1, INK); a.rect(hx_ - 3, 6 + (f == 2) * 2, 3, 1, Y); a.rect(8, 13, 1, 3, BARK[1]); a.rect(11, 13, 1, 3, BARK[1]); return grow(a).outline(INK)


# ---------------------------------------------------------------- the stones below
def stones(t):
    """Round stones, laid long ago and full of moss."""
    c = STONE[t]; a = Tile(TILE_W, 256, c[3]); r = random.Random(30); moss = mix(MOSS[1], c[0], .55); y = 0
    for k in range(16):
        x = (k * 19) % 40 - 20; total = 0; cuts = []
        while total < TILE_W - 20: w = r.randrange(20, 38); cuts.append(w); total += w
        cuts[-1] += TILE_W - total
        for w in cuts:
            tone = mix(c[0], c[1], r.choice((0, .4, .9))); hh = 14
            for yy in range(hh):
                e = 0 if 3 <= yy < hh - 3 else (3, 1, 1)[yy] if yy < 3 else (1, 1, 3)[yy - hh + 3]; a.rect(x + 1 + e, y + 1 + yy, w - 2 - 2 * e, 1, c[2] if yy == 0 else c[1] if yy > hh - 4 else tone)
            if r.random() < .3: q = r.randrange(6, max(8, w - 6)); a.rect(x + 3, y + 1, q, 2, moss); a.rect(x + 5, y + 3, q // 2, 1, moss)
            if r.random() < .25: a.rect(x + r.randrange(5, w - 7), y + 7, 4, 1, c[1])
            x += w
        y += 16
    return a


def kerb(t):
    """The last slabs of the patio, with moss that hangs."""
    c = ['#%02x%02x%02x' % tuple(int(v) for v in at(Art(1, 1, q), t).a[0, 0, :3]) for q in SLAB]; m = ['#%02x%02x%02x' % tuple(int(v) for v in at(Art(1, 1, q), t).a[0, 0, :3]) for q in MOSS]; p = ['#%02x%02x%02x' % tuple(int(v) for v in at(Art(1, 1, q), t).a[0, 0, :3]) for q in BLOOM]
    a = Art(TILE_W, 32); a.a[:] = stones(t).a[:32]; a.a[:3] = 0; r = random.Random(5); a.rect(0, 3, TILE_W, 12, INK)
    for x in range(0, TILE_W, 64):
        for q, w in ((0, 38), (38, 26)): a.rect(x + q, 4, w - 1, 9, c[0]); a.rect(x + q, 4, w - 1, 2, c[4]); a.rect(x + q, 11, w - 1, 2, c[1]); a.rect(x + q + w - 1, 4, 1, 9, c[3])
    for x in range(TILE_W):
        n = 2.2 + 2.6 * math.sin(2 * math.pi * 3 * x / TILE_W + 1) + 2 * math.sin(2 * math.pi * 11 * x / TILE_W); n = max(0, n)
        if n > .8: a.rect(x, 3, 1, 2, m[2]); a.rect(x, 5, 1, n * 1.7, m[0]); a.rect(x, 5 + int(n * 1.7), 1, 1, m[1])
    for y in range(15, 23):
        for x in range(TILE_W):
            if (23 - y) / 10 > BAYER[y % 4, x % 4]: a.px(x, y, STONE[t][3])
    for _ in range(18): a.rect(r.randrange(TILE_W), r.randrange(3, 11), 2, 1, p[r.choice((0, 2, 4))])
    return a


def spring():
    """Hot water, a towel and no hurry at all."""
    a = Art(150, 88); w = ['#5BC0C4', '#3E9CAC', '#A2E6E0', '#2C7388']; f, d, l = '#B98552', '#8E6242', '#D9A871'
    oval(a, 75, 66, 70, 18, INK); oval(a, 75, 66, 68, 17, w[1]); oval(a, 74, 63, 62, 12, w[0])
    for x, y, n in ((24, 62, 14), (96, 58, 18), (50, 72, 20), (104, 70, 14), (18, 68, 8)): a.rect(x, y, n, 1, w[2]); a.rect(x + 3, y + 2, n // 2, 1, w[2])
    oval(a, 66, 50, 30, 17, d); oval(a, 65, 48, 28, 15, f); oval(a, 58, 40, 16, 5, l)  # the back
    poly(a, [(78, 28), (84, 23), (104, 24), (117, 31), (118, 44), (112, 49), (92, 52), (80, 46)], f); poly(a, [(84, 24), (104, 24), (114, 30), (88, 30)], l); poly(a, [(108, 34), (118, 33), (118, 45), (112, 49), (106, 46)], d); a.rect(113, 33, 5, 4, INK); a.rect(108, 45, 6, 1, INK); a.rect(94, 33, 7, 2, INK); a.px(93, 32, INK); a.rect(98, 40, 5, 2, '#F2A08A')
    oval(a, 85, 23, 4, 4, d); oval(a, 85, 23, 2, 2, '#E8B08C')
    disc(a, 98, 17, 6, INK); disc(a, 98, 17, 5, '#F7A02E'); disc(a, 96, 15, 2, '#FFC96B'); a.rect(97, 10, 3, 2, MOSS[1]); a.rect(100, 9, 3, 2, MOSS[0])  # an orange
    for x in range(34, 124): a.rect(x, 57 + int(1.2 * math.sin(x * .4)), 1, 2, w[2] if x % 11 < 7 else w[0])
    for x in range(36, 122): y0 = 59 + int(1.2 * math.sin(x * .4)); [a.px(x, y, w[1] if (x + y) % 2 else w[0]) for y in range(y0, 68) if tuple(a.a[y, x, :3]) in (tuple(hx(f)), tuple(hx(d)), tuple(hx(l)))]
    r = random.Random(2); c = STONE['dia']; g = ['#8E8A9C', '#726D84', '#B4B0C0']
    for x, y, rx, ry in ((8, 72, 12, 9), (28, 80, 14, 8), (54, 83, 15, 7), (82, 84, 16, 7), (110, 81, 14, 8), (134, 76, 14, 10), (146, 66, 8, 8), (4, 60, 7, 7)): oval(a, x, y, rx + 1, ry + 1, INK); oval(a, x, y, rx, ry, g[1]); oval(a, x - 1, y - 1, rx - 2, ry - 3, g[0]); oval(a, x - rx * .3, y - ry * .5, rx * .4, max(1, ry * .22), g[2]); a.rect(x - 4, y - ry + 1, 8, 2, MOSS[0])
    a.rect(124, 56, 18, 8, INK); a.rect(125, 57, 16, 6, CREAM); a.rect(125, 57, 16, 2, '#FFFFFF'); a.rect(129, 57, 2, 6, CORAL); a.rect(134, 57, 2, 6, CORAL)  # the towel
    for x0, y0 in ((36, 40), (58, 24), (124, 40), (18, 48)):
        for q in range(26): a.rect(x0 + 3 * math.sin(q * .34 + x0), y0 - q, 2 if q < 18 else 1, 1, '#E8F6F4') if (q // 3 + x0) % 4 else None
    a.a[87:] = 0; return inked(a)


# ---------------------------------------------------------------- little things
def chime():
    a = Art(17, 36); a.rect(8, 0, 1, 5, CORAL); oval(a, 8, 10, 7, 6, '#7CD0DA'); oval(a, 6, 8, 3, 2, '#E8FFFF'); a.rect(1, 14, 15, 2, '#3E9CAC'); a.rect(4, 11, 3, 2, CORAL); a.rect(10, 10, 3, 2, CORAL); a.rect(8, 16, 1, 6, BARK[1]); a.rect(5, 21, 7, 13, CREAM); a.rect(5, 21, 7, 1, '#FFFFFF'); a.rect(7, 24, 3, 5, BLOOM[0]); a.rect(7, 31, 3, 1, LAC[0]); return inked(a)


def paper_fan():
    a = Art(40, 28)
    for y in range(28):
        for x in range(40):
            dx, dy = x - 19.5, 26 - y; d = math.hypot(dx, dy); an = math.atan2(dy, dx)
            if d < 24 and .35 < an < math.pi - .35: k = int(an * 7); a.px(x, y, BARK[2] if d < 8 and k % 2 else (LAC[0] if d > 21 else CREAM if k % 2 else '#F3DDB4') if d >= 8 else BARK[1])
    for x, y in ((14, 8), (24, 10), (19, 5)): disc(a, x, y, 2, BLOOM[0]); a.px(x, y, YL)
    return inked(a)


def paper_lamp():
    a = Art(14, 20); a.rect(6, 0, 2, 3, INK); a.rect(4, 3, 6, 2, INK); oval(a, 6.5, 10, 6, 6, LAC[1]); oval(a, 6, 10, 5, 5, LAC[2]); oval(a, 5, 9, 3, 3, YL); [a.rect(1, y, 11, 1, LAC[1]) for y in (7, 13)]; a.rect(4, 16, 6, 2, INK); a.rect(6, 18, 1, 2, Y); return a


def wisher():
    """It grants wishes when it has both eyes."""
    a = Art(28, 30); oval(a, 13, 15, 12, 13, LAC[1]); oval(a, 12, 14, 11, 12, LAC[0]); oval(a, 9, 6, 5, 2, LAC[4]); oval(a, 13, 13, 8, 6, CREAM); a.rect(7, 8, 5, 2, INK); a.rect(15, 8, 5, 2, INK); oval(a, 9.5, 13, 2, 2, '#FFFFFF'); a.rect(9, 13, 2, 2, INK); oval(a, 17, 13, 2, 2, '#FFFFFF'); a.rect(11, 17, 5, 1, LAC[1]); a.rect(8, 22, 11, 1, Y); a.rect(6, 24, 15, 1, Y); a.rect(12, 21, 3, 6, Y); a.a[28:] = 0; return inked(a)


def teapot():
    a = Art(38, 30); c, d, l = '#4C6E62', '#36524A', '#7A9C8C'; a.rect(10, 1, 2, 9, BARK[1]); a.rect(24, 1, 2, 9, BARK[1]); a.rect(10, 0, 16, 2, BARK[2]); oval(a, 18, 19, 14, 9, d); oval(a, 17, 18, 13, 8, c); oval(a, 13, 13, 7, 2, l); poly(a, [(29, 18), (36, 10), (37, 13), (31, 23)], c); a.rect(11, 9, 14, 3, d); a.rect(11, 9, 14, 1, l); a.rect(16, 7, 4, 2, Y); a.rect(12, 17, 5, 5, BLOOM[0]); a.rect(13, 18, 3, 3, BLOOM[4]); return inked(a)


def crane():
    """A square of paper and patience."""
    a = Art(38, 30); w, d, l = '#F6F1F4', '#C9BFD0', '#FFFFFF'; poly(a, [(16, 14), (4, 0), (22, 10)], d); poly(a, [(16, 16), (30, 2), (26, 18)], w); poly(a, [(10, 17), (30, 17), (20, 27)], w); poly(a, [(20, 17), (30, 17), (20, 27)], d); poly(a, [(10, 18), (2, 10), (6, 10), (15, 20)], w); a.rect(0, 10, 4, 1, LAC[0]); poly(a, [(28, 18), (37, 9), (34, 18)], d); a.rect(18, 20, 3, 1, BLOOM[0]); return inked(a)


def dango():
    a = Art(34, 22); a.rect(2, 16, 30, 4, '#3D6FB5'); a.rect(2, 16, 30, 1, '#8FBCEB'); a.rect(8, 20, 18, 1, '#2B4C8C')
    for q, y in ((0, 12), (1, 7)):
        a.rect(1 + q * 3, y, 31, 1, WD)
        for i, (c, l) in enumerate(((BLOOM[0], BLOOM[4]), (CREAM, '#FFFFFF'), ('#9CC76A', '#CDE8A0'))): disc(a, 8 + i * 7 + q * 3, y, 3, c); a.rect(6 + i * 7 + q * 3, y - 2, 2, 1, l)
    return inked(a)


WD = '#A8683F'


def doll():
    a = Art(20, 34); a.rect(3, 15, 14, 18, LAC[0]); a.rect(3, 15, 3, 18, LAC[2]); a.rect(14, 15, 3, 18, LAC[1]); a.rect(3, 23, 14, 4, Y); a.rect(9, 15, 2, 8, CREAM); disc(a, 9.5, 8, 7, '#2B2036'); oval(a, 9.5, 10, 5, 4, '#F6CFA8'); a.rect(5, 6, 9, 2, '#2B2036'); a.rect(6, 10, 2, 1, INK); a.rect(11, 10, 2, 1, INK); a.rect(9, 12, 1, 1, LAC[0]); a.rect(5, 11, 1, 1, BLOOM[0]); a.rect(13, 11, 1, 1, BLOOM[0]); disc(a, 5, 29, 1, BLOOM[2]); disc(a, 12, 30, 1, BLOOM[2]); a.rect(13, 2, 3, 3, BLOOM[0]); return inked(a)


def umbrella():
    a = Art(44, 30)
    for y in range(20):
        for x in range(44):
            dx, dy = (x - 21.5) / 21, (20 - y) / 18
            if dx * dx + dy * dy <= 1: k = int((math.atan2(dy * 18, dx * 21)) * 5); a.px(x, y, LAC[0] if k % 2 else LAC[2]); 
            if .5 < dx * dx + dy * dy < .66: a.px(x, y, CREAM)
    a.rect(21, 0, 2, 3, INK); a.rect(21, 19, 2, 10, BARK[2]); a.rect(18, 27, 5, 2, BARK[2]); return inked(a)


def drum():
    a = Art(34, 32); a.rect(4, 7, 25, 16, LAC[0]); oval(a, 4, 15, 3, 8, LAC[1]); oval(a, 28, 15, 3, 8, LAC[1]); a.rect(4, 7, 25, 2, LAC[4]); a.rect(4, 21, 25, 2, LAC[3]); [a.rect(x, 9 + (x % 2) * 0, 2, 2, Y) for x in range(5, 29, 4)]; [a.rect(x, 19, 2, 2, Y) for x in range(5, 29, 4)]; a.rect(14, 12, 6, 6, Y); a.rect(15, 13, 4, 4, LAC[1]); a.rect(5, 24, 4, 7, BARK[0]); a.rect(24, 24, 4, 7, BARK[0]); a.rect(3, 26, 27, 2, BARK[2]); line(a, 8, 5, 24, 1, WD, 2); return inked(a)


def mask():
    """A fox, but only for parties."""
    a = Art(28, 30); w, d = '#FBF6F2', '#D9CCD4'; poly(a, [(2, 0), (10, 8), (3, 14)], w); poly(a, [(25, 0), (17, 8), (24, 14)], w); poly(a, [(3, 3), (8, 8), (4, 11)], LAC[0]); poly(a, [(24, 3), (19, 8), (23, 11)], LAC[0]); poly(a, [(3, 9), (24, 9), (22, 20), (15, 28), (12, 28), (5, 20)], w); poly(a, [(18, 10), (24, 9), (22, 20), (15, 28)], d); poly(a, [(6, 13), (12, 16), (7, 17)], INK); poly(a, [(21, 13), (15, 16), (20, 17)], INK); a.rect(12, 25, 4, 2, INK); a.rect(5, 19, 4, 1, LAC[0]); a.rect(5, 21, 3, 1, LAC[0]); a.rect(18, 19, 4, 1, LAC[0]); a.rect(19, 21, 3, 1, LAC[0]); a.rect(12, 10, 4, 3, LAC[0]); return inked(a)


def koi():
    a = Art(40, 20); w = '#FBF6F2'; oval(a, 17, 9, 14, 7, '#D9CCD4'); oval(a, 17, 8, 13, 6, w); poly(a, [(29, 8), (38, 1), (36, 9), (39, 17), (29, 11)], CORAL); oval(a, 14, 5, 5, 3, CORAL); oval(a, 24, 8, 4, 4, CORAL); poly(a, [(14, 13), (20, 14), (18, 19)], '#FFB48E'); a.rect(6, 6, 2, 2, INK); a.rect(3, 10, 3, 1, LAC[1]); return inked(a)


def bento():
    a = Art(38, 22); a.rect(0, 6, 36, 15, INK); a.rect(1, 7, 34, 13, LAC[1]); a.rect(1, 17, 34, 3, LAC[3]); a.rect(3, 8, 30, 8, '#2B2036'); a.rect(4, 8, 12, 7, CREAM); a.rect(8, 10, 4, 3, LAC[0]); a.rect(18, 8, 7, 4, Y); a.rect(18, 12, 7, 3, YD); disc(a, 29, 10, 2, '#9CC76A'); a.rect(26, 13, 6, 2, CORAL); line(a, 4, 3, 33, 1, WD); line(a, 4, 5, 33, 4, WD); return cropped(a)


def side():
    return sidebar(['#5E3446', '#4E2A3B', '#6F4254', '#3A1E2E', '#855668'], extra=lambda a: [a.rect(3, y, 121, 1, '#3A1E2E') or a.rect(3, y + 1, 121, 3, YD) or a.rect(3, y + 1, 121, 1, Y) or a.rect(3, y + 4, 121, 1, '#3A1E2E') for y in (20, 232)])


def drawings():
    for t, n in HOURS.items(): yield f'GardenFar{n}', mountains_(t); yield f'GardenStones{n}', stones(t); yield f'GardenEdge{n}', kerb(t)
    for k, a in (('Pagoda', pagoda('dia')), ('Cherry', cherry()), ('Fence', fence()), ('Hedge', hedge()), ('Patio', patio()), ('Lantern', lantern()), ('Bridge', bridge()), ('Bonsai', bonsai()), ('Boulders', boulders())): yield from hourly('Garden' + k, a, LIT)
    for f in range(3): yield from hourly(f'GardenSpout{f + 1}', spout(f), LIT)
    for k, a in (('StepSmall', podium(188)), ('StepMedium', podium(212)), ('StepLarge', podium(252)), ('Shelf', ledge(LAC, extra=lambda a: [a.rect(x, 1, 7, 7, YD) or a.rect(x, 1, 7, 1, YL) or a.rect(x + 3, 4, 1, 1, INK) for x in range(28, 256, 64)]))): yield from nightly('Garden' + k, a, LIT)
    for f in range(6): yield f'GardenPetals{f + 1}', petals(f)
    for f in range(3): yield f'GardenBird{f + 1}', bird(f)
    paper = ['#F6E7C6', '#E6D2A8', '#FFF6DF', '#C9A878', '#FFFFFF']
    yield 'GardenShade', veil(8, 9, '#14201E', lambda k: .4 * (1 - k) ** 1.2); yield 'GardenBoard', plaque(paper, extra=lambda a: [a.rect(0, 0, TILE_W, 1, LAC[2]), a.rect(0, 15, TILE_W, 2, LAC[1])]); yield 'GardenCounter', counter(LAC); yield 'GardenAwning', canopy((('#6FA05A', '#A4C46E', '#4A7844'), (CREAM, '#FFFFFF', '#D8C7A6')), (LAC[1], LAC[2]))
    yield 'GardenStand', crate(LAC, extra=lambda a: [a.rect(x, 1, 7, 6, YD) or a.rect(x, 1, 7, 1, YL) for x in (1, 45, 90)]); yield 'GardenSide', side(); yield 'GardenLamp', paper_lamp(); yield 'GardenSpring', spring()
    for k, a in (('Chime', chime()), ('Fan', paper_fan()), ('Wisher', wisher()), ('Teapot', teapot()), ('Crane', crane()), ('Dango', dango()), ('Doll', doll()), ('Umbrella', umbrella()), ('Drum', drum()), ('Mask', mask()), ('Koi', koi()), ('Bento', bento())): yield 'Garden' + k, a
