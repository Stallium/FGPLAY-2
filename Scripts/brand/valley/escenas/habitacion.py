"""The hero's bedroom: starry wallpaper, a window on the valley, an unmade bed
and, below the floor, a real bookcase to the end of the list."""
from .comun import *

LOOKS = {
    # stars, wall, stripe, edge of a star
    'dia': dict(wall=['#8FB2E0', '#84A7D8', '#BCD6F2', '#A5C4EA'], skirt=['#FFF6DF', '#E9D8B4', '#C9B08A'],
                floor=['#C98F5A', '#BD8250', '#9A6440', '#D9A56E'], case=['#4A5F7E', '#415473', '#38496A', '#5A7292'], dark=0),
    'tarde': dict(wall=['#B07C9E', '#A57194', '#F6C28E', '#D79C98'], skirt=['#F4CFA0', '#D9A682', '#A9748A'],
                  floor=['#A86F50', '#9C6449', '#7A4A40', '#BC8460'], case=['#4C4468', '#433B5E', '#3A3254', '#5F557C'], dark=.14),
    'noche': dict(wall=['#3D4680', '#373F75', '#9CF0B4', '#5E8F9A'], skirt=['#8F95BE', '#6A6F9C', '#4C5082'],
                  floor=['#6B4D66', '#61445E', '#46304C', '#7C5D74'], case=['#322F58', '#2B284E', '#242144', '#413E6C'], dark=.34),
}
# Light wood of the bedroom furniture: face, shade, light, dark, brightest.
BIRCH = ['#D9A066', '#B97B4B', '#EBBE85', '#7F4E3A', '#F8E0B0']
SHELF = ['#C98A54', '#A8683F', '#E3AE72', '#6B4238', '#F4CE94']


def star(a, x, y, core, edge, big):
    if big:
        for dx, dy in ((0, -2), (0, -1), (0, 1), (0, 2), (-2, 0), (-1, 0), (1, 0), (2, 0)): a.px(x + dx, y + dy, core)
        a.px(x, y, '#FFFFFF')
        for dx, dy in ((-1, -1), (1, -1), (-1, 1), (1, 1)): a.px(x + dx, y + dy, edge)
    else:
        for dx, dy in ((0, -1), (0, 1), (-1, 0), (1, 0)): a.px(x + dx, y + dy, edge)
        a.px(x, y, core)


def wall(c):
    a = Tile(96, 64, c[0])
    for x in range(0, 96, 16): a.rect(x, 0, 8, 64, c[1])
    for x, y, big in ((12, 10, 1), (44, 26, 0), (76, 8, 0), (60, 46, 1), (28, 44, 0), (92, 34, 1), (8, 58, 0), (76, 60, 0), (36, 4, 0)): star(a, x, y, c[2], c[3], big)
    # a crescent among the stars
    for y in range(-4, 5):
        for x in range(-4, 5):
            if x * x + y * y <= 17 and (x - 2) ** 2 + (y + 1) ** 2 > 11: a.px(28 + x, 22 + y, c[2])
    return a


def skirting(c):
    a = Art(32, 12); a.rect(0, 0, 32, 12, INK); a.rect(0, 1, 32, 2, c[0]); a.rect(0, 3, 32, 6, c[1]); a.rect(0, 4, 32, 1, c[2]); a.rect(0, 8, 32, 2, c[2]); a.rect(0, 9, 32, 1, c[1]); a.rect(0, 10, 32, 2, INK); return a


def floor(c):
    a = Tile(160, 44, c[0])
    for k, off in enumerate((18, 57, 6, 39)):
        y = k * 11; r = random.Random(k * 7 + 2); tone = c[0] if k % 2 else c[1]
        a.rect(0, y, 160, 11, tone); a.rect(0, y, 160, 1, c[3]); a.rect(0, y + 10, 160, 1, c[2])
        for x in (off, off + 80):
            a.rect(x, y, 1, 11, c[2]); a.px(x - 2, y + 5, c[2]); a.px(x + 3, y + 5, c[2])
        for _ in range(9): a.rect(r.randrange(160), y + r.randrange(2, 9), r.randrange(5, 16), 1, mix(tone, c[2], .35))
    return a


def window(t):
    """Two shutters open on the valley, with a flower pot on the sill."""
    w, h = 70, 42; g = TIMES[t]['g']
    v, _ = fondo(w, 28, t, 12, sun=(50, 12), clouds=((4, 7, 18), (30, 3, 13)), scale=.58, lake=(34, 70))
    ground(v, lambda x: 33 - 3 * math.sin(x * .06 + .3), h + 4, g, 3, .5, False)
    v.blit(pine(22, g, 2), 2, 14); v.blit(pine(15, g, 3), 15, 21)
    a = Art(w + 18, h + 17)
    a.rect(8, 3, w + 6, h + 6, INK); a.rect(9, 4, w + 4, h + 4, BIRCH[0]); a.rect(9, 4, w + 4, 1, BIRCH[4]); a.rect(10, 5, w + 2, h + 2, INK)
    c = Art(w, h); c.blit(v, 0, 0); a.blit(c, 11, 6)
    a.rect(11 + w // 2 - 2, 6, 4, h, INK); a.rect(11 + w // 2 - 1, 6, 2, h, BIRCH[2]); a.rect(11, 6 + h // 2 - 2, w, 3, INK); a.rect(11, 6 + h // 2 - 1, w, 1, BIRCH[2])
    a.rect(5, h + 8, w + 12, 6, INK); a.rect(6, h + 9, w + 10, 2, BIRCH[4]); a.rect(6, h + 11, w + 10, 2, BIRCH[1])
    # curtains, tied at the sides
    for x0, d in ((4, 1), (w + 17, -1)):
        for y in range(3, h + 5):
            k = y / (h + 5); n = int(14 - 8 * math.sin(min(1, k / .62) * math.pi / 2) + (4.5 if k > .7 else 0) * min(1, (k - .7) * 6))
            for q in range(n): a.px(x0 + d * q, y, '#2E9E96' if q % 5 < 3 else '#237F7B' if q % 5 == 3 else '#54BDB0')
            a.px(x0 + d * n, y, INK); a.px(x0 - d, y, INK)
        ty = int((h + 5) * .66); a.rect(min(x0, x0 + d * 8), ty, 9, 2, Y); a.rect(min(x0, x0 + d * 8), h + 5, 9, 1, INK)
    a.rect(0, 0, w + 22, 4, INK); a.rect(1, 1, w + 16, 2, BIRCH[2]); a.rect(1, 1, w + 16, 1, BIRCH[4])
    a.rect(0, 0, 2, 4, INK); a.rect(1, 1, 1, 2, Y); a.rect(w + 16, 0, 2, 4, INK); a.rect(w + 16, 1, 1, 2, Y)
    # pot
    x = w - 4; a.blit(blades(16, 13, g, 5, 1.5), x - 3, h - 11); a.rect(x, h + 1, 11, 8, INK); a.rect(x + 1, h + 2, 9, 6, CORAL); a.rect(x + 1, h + 2, 9, 1, '#FF9A70'); a.rect(x - 1, h, 13, 3, INK); a.rect(x, h + 1, 11, 1, '#FF9A70')
    return a


def sheet(w, h, draw, back, tilt=0):
    """A poster held with tape."""
    a = Art(w + 4, h + 5); a.rect(1, 2, w + 2, h + 2, INK); i = Art(w, h, back); draw(i); a.blit(i, 2, 3)
    a.rect(2, 3, w, 1, mix(back, '#FFFFFF', .35))
    # the loose corner shows its white back
    for k in range(6):
        for q in range(6 - k): a.px(2 + w - 1 - q, 3 + h - 1 - k, None)
        a.a[3 + h - 1 - k, 2 + w - (6 - k):4 + w] = 0
        a.px(1 + w - (6 - k), 3 + h - 1 - k, INK); a.px(2 + w - 7 + k, 3 + h - 1 - k, INK)
    for k in range(5): a.rect(2 + w - 6, 3 + h - 6 + k, 5 - k, 1, CREAM)
    a.rect(2 + w - 7, 3 + h - 7, 7, 1, INK)
    for x in (0, w - 3): a.rect(x, 1, 7, 3, '#FFE9B8'); a.rect(x, 3, 7, 1, '#E3C98C')
    return a


def poster_giant(i):
    """A monster film: the critter behind the mountains."""
    v, _ = fondo(34, 30, 'tarde', 4, sun=(28, 8), clouds=(), scale=.45); i.blit(v, 0, 0)
    big = critter(leaf=False); m = Art(big.w, big.h); m.blit(big, 0, 0); i.blit(m, 5, 10); i.blit(blades(34, 14, TIMES['tarde']['g'], 7, 1.6), 0, 25)
    i.rect(0, 36, 34, 10, INK); write(i, 'BU!', 9, 35, Y)


def poster_rocket(i):
    for x, y in ((3, 4), (22, 7), (6, 20), (24, 22), (14, 3), (20, 31), (4, 32)): i.px(x, y, CREAM)
    disc(i, 21, 33, 9, '#F7A6B8'); disc(i, 19, 31, 7, '#FFC9A8'); i.rect(9, 30, 18, 2, '#C76486')
    for k in range(16):
        w = min(3, 1 + k // 3); i.rect(10 - w + k // 6, 6 + k, w * 2 + 1, 1, CREAM); i.rect(11 + w - 1 + k // 6, 6 + k, 1, 1, '#C9BDB0')
    i.rect(9, 10, 3, 3, INK); i.rect(10, 11, 1, 1, '#8FD6D0'); i.rect(6, 18, 2, 6, CORAL); i.rect(16, 18, 2, 6, CORALD); i.rect(8, 6, 5, 2, CORAL)
    for k in range(6): i.rect(10 + k // 3, 22 + k, 4 - k // 2, 1, Y if k < 3 else CORAL)


def poster_pad(i):
    disc(i, 14, 13, 11, '#FFD45E')
    p = ["..####....####..", ".######..######.", "################", "###.########.###", "##...######.#.##", "###.########.###", "################", ".####......####.", ".###........###."]
    for y, r in enumerate(p):
        for x, c in enumerate(r):
            if c == '#': i.px(6 + x, 9 + y, INK)


def treasure_map():
    a = Art(46, 34); a.rect(1, 1, 44, 32, INK); a.rect(0, 3, 46, 28, INK); a.rect(2, 2, 42, 30, '#F1DDB0'); a.rect(1, 4, 44, 26, '#F1DDB0'); a.rect(2, 29, 42, 3, '#D9BE8E')
    for x, y, r, c in ((12, 11, 6, '#8FD04E'), (20, 14, 7, '#8FD04E'), (32, 21, 7, '#8FD04E'), (26, 19, 5, '#8FD04E'), (14, 13, 4, '#54B04A'), (32, 22, 4, '#54B04A')): disc(a, x, y, r, c, .7)
    for x, y in ((9, 10), (12, 9)): a.rect(x, y, 1, 3, INK); a.rect(x - 1, y, 3, 1, INK); a.px(x, y - 1, INK)
    for k, (x, y) in enumerate(((16, 12), (19, 14), (22, 14), (25, 16), (27, 18), (29, 20))): a.rect(x, y, 2, 1, CORALD)
    for k in range(5): a.px(32 + k, 20 + k, CORALD); a.px(36 - k, 20 + k, CORALD)
    for x, y in ((6, 24), (10, 26), (38, 7), (34, 9)): a.rect(x, y, 3, 1, '#7FC9C6'); a.rect(x + 1, y + 1, 3, 1, '#7FC9C6')
    a.rect(22, 2, 1, 30, '#DCC592'); a.rect(1, 16, 44, 1, '#DCC592')
    a.rect(21, 0, 5, 4, INK); a.rect(22, 1, 3, 2, CORAL); return a


def lights(lit):
    """A string of coloured bulbs; `lit` of three takes turns."""
    a = Art(72, 16); cols = [(CORAL, '#FFC9A8'), (Y, '#FFF6DF'), ('#54BDB0', '#D8FFF4'), ('#F7A6B8', '#FFFFFF'), ('#8FD04E', '#F0FFC0'), ('#8FB2F0', '#FFFFFF')]
    for x in range(72): a.px(x, int(2 + 4.5 * math.sin((x % 36) / 36 * math.pi)), INK)
    for k in range(6):
        x = 6 + k * 12; y = int(2 + 4.5 * math.sin((x % 36) / 36 * math.pi)); c, l = cols[k]; on = k % 3 == lit
        a.rect(x - 1, y + 1, 3, 2, INK); a.rect(x - 2, y + 3, 5, 5, INK); a.rect(x - 1, y + 8, 3, 1, INK)
        a.rect(x - 1, y + 3, 3, 5, l if on else mix(c, INK, .28)); a.px(x - 1, y + 4, '#FFFFFF' if on else c); a.px(x, y + 3, c)
        if on:
            for dx, dy in ((-4, 5), (4, 5), (0, 11), (-3, 1), (3, 1), (-3, 9), (3, 9)): a.px(x + dx, y + dy, c)
    return a


# ---------------------------------------------------------------- furniture
def bed(k=0):
    """Nobody has made it for days."""
    w, h = 140, 84; a = Art(w, h); wood = shaded(BIRCH, k); sheet_, sheet_d = mix(CREAM, '#1B1B4A', k), mix('#D8C7A6', '#1B1B4A', k)
    q = shaded(['#3D6FB5', '#335E9E', '#5B8BD0', '#274A82', '#FFE08A'], k); under = shaded(['#F26B3A', '#C9452B', '#FF9A70'], k)
    # headboard with its two knobs
    for x, top, ww in ((w - 14, 20, 13), (1, 34, 11)):
        a.rect(x, top, ww, h - top - 1, INK); a.rect(x + 1, top + 1, ww - 2, h - top - 3, wood[0]); a.rect(x + 1, top + 1, 2, h - top - 3, wood[2]); a.rect(x + ww - 3, top + 1, 2, h - top - 3, wood[1])
        ball(a, x + ww // 2, top - 1, 3, wood[1], wood[0], wood[4])
    # frame
    a.rect(10, 60, w - 22, 13, INK); a.rect(10, 61, w - 22, 11, wood[0]); a.rect(10, 61, w - 22, 1, wood[4]); a.rect(10, 69, w - 22, 3, wood[1])
    for x in range(16, w - 16, 14): a.rect(x, 64, 7, 1, wood[1])
    a.rect(14, 73, w - 30, 9, mix(INK, '#000000', .25)); a.rect(14, 73, w - 30, 1, INK)
    # mattress and pillow
    a.rect(11, 43, w - 24, 18, INK); a.rect(12, 44, w - 26, 16, sheet_); a.rect(12, 57, w - 26, 3, sheet_d)
    def pillow(cx, cy, rx, ry, face, shade, light, crease):
        for y in range(-ry - 1, ry + 2):
            for x in range(-rx - 1, rx + 2):
                d = abs(x / rx) ** 3.2 + abs(y / ry) ** 2.6
                if d <= 1: a.px(cx + x, cy + y, shade if y > ry * .45 or x > rx * .8 else light if y < -ry * .6 else face)
                elif abs(x / (rx + 1)) ** 3.2 + abs(y / (ry + 1)) ** 2.6 <= 1.02: a.px(cx + x, cy + y, INK)
        for x, y, n in crease: a.rect(cx + x, cy + y, n, 1, shade); a.px(cx + x - 1, cy + y + 1, shade)
    pillow(w - 27, 35, 12, 9, under[2], under[0], mix(under[2], '#FFFFFF', .35), ())
    pillow(w - 32, 41, 17, 8, sheet_, sheet_d, mix(sheet_, '#FFFFFF', .7), ((-9, -1, 6), (2, 1, 8), (-3, -4, 5)))
    # the quilt, thrown to one side with something underneath
    r = random.Random(4)
    def top(x): return 39 - 9 * math.exp(-((x - 42) / 15) ** 2) - 13 * math.exp(-((x - 72) / 11) ** 2) + 1.6 * math.sin(x * .33) + (8 if x > 88 else 0) * min(1, (x - 88) / 6)
    def foot(x): return 66 + 4 * math.sin(x * .16 + .6) + 2 * math.sin(x * .41) + (12 if x < 34 else 0) * min(1, (34 - x) / 12)
    for x in range(7, 97):
        t, b = int(top(x)), int(min(h - 2, foot(x))); fold = math.sin(x * .23 + 1) + .6 * math.sin(x * .55)
        for y in range(t, b + 1):
            v = fold + .7 * math.sin(y * .22 + x * .12) - (y - t) * .012; c = q[2] if v > .75 else q[0] if v > -.55 else q[1]
            if y > b - 4: c = under[0] if y > b - 3 else under[1]
            a.px(x, y, INK if y in (t, b) or x in (7, 96) else c)
        if t + 1 < b: a.px(x, t + 1, q[2])
    for x, y in ((18, 52), (32, 44), (47, 55), (60, 44), (76, 38), (84, 56), (24, 66), (68, 58), (41, 36), (90, 47)):
        for dx, dy in ((0, 0), (-1, 0), (1, 0), (0, -1), (0, 1)): a.px(x + dx, y + dy, q[4])
    # folded edge towards the pillow
    for y in range(47, 62):
        x = 92 + int(2 * math.sin(y * .5)); a.rect(x, y, 6, 1, under[2] if y % 5 else under[0]); a.px(x - 1, y, INK); a.px(x + 6, y, INK)
    # a sock on the footboard
    s = sprite(["OOOOO..", "OwwwO..", "OwrwO..", "OwwwO..", "OwrwO..", "OwwwOO.", "OwwwwwO", ".OwwrrO", "..OOOO."], {'O': INK, 'w': sheet_, 'r': under[0]}); a.blit(s, 4, 38)
    o = Art(w, h - 14); o.a = a.a[14:].copy(); return o


def eyes(open_):
    """Whoever lives under the bed."""
    a = Art(17, 5)
    for x in (0, 10):
        if open_ == 0: a.rect(x, 0, 6, 5, YL); a.rect(x + 1, 0, 5, 4, YL); a.rect(x + 2, 1, 2, 3, INK); a.a[0, x] = 0; a.a[4, x + 5] = 0
        elif open_ == 1: a.rect(x, 2, 6, 2, YL); a.rect(x + 2, 2, 2, 2, INK)
        elif open_ == 2: a.rect(x, 0, 6, 5, YL); a.rect(x + 4, 1, 2, 3, INK); a.a[0, x] = 0; a.a[4, x + 5] = 0
    return a


def stand(w, k=0):
    """The low unit under the television: feet of the set on top, treasures
    in its three gaps. The top 9 rows are its surface."""
    a = Art(w, 18); c = shaded(BIRCH, k); a.rect(1, 0, w - 2, 17, INK); a.rect(0, 1, w, 15, INK)
    a.rect(2, 1, w - 4, 7, c[0]); a.rect(2, 1, w - 4, 1, c[1]); a.rect(1, 6, w - 2, 2, c[2]); a.rect(1, 8, w - 2, 1, c[4])
    r = random.Random(6)
    for _ in range(w // 6): a.rect(r.randrange(3, w - 16), r.randrange(2, 6), r.randrange(5, 13), 1, c[1])
    a.rect(1, 9, w - 2, 6, c[1]); n = 3; gap = (w - 8) // n
    for i in range(n):
        x = 4 + i * gap + (w - 8 - gap * n) // 2; a.rect(x + 1, 10, gap - 3, 5, INK); a.rect(x + 2, 14, gap - 5, 1, '#4B3A5E')
        if i == 0:
            for q, col in enumerate((CORAL, '#FFE08A', TEAL)): a.rect(x + 5 + q % 2, 11 + q, 18, 1, col)
            for q, col in enumerate(('#8E6CC6', '#54B04A', CREAM)): a.rect(x + 29 + q, 11 + q, 14 - q, 1, col)
        elif i == 1:
            a.rect(x + gap // 2 - 14, 11, 26, 4, '#D8C7A6'); a.rect(x + gap // 2 - 14, 11, 26, 1, CREAM); a.rect(x + gap // 2 - 9, 13, 12, 1, INK); a.rect(x + gap // 2 + 8, 13, 2, 1, CORAL)
        else:
            for q, col in enumerate((CORAL, CREAM, '#3D6FB5', Y, '#54B04A', CREAM, '#C76486', TEAL)): a.rect(x + 6 + q * 3, 10 + (q % 3 == 1), 2, 5 - (q % 3 == 1), col)
            a.rect(x + gap - 16, 12, 9, 3, '#8D86A0'); a.rect(x + gap - 16, 12, 9, 1, '#C9C3D4'); a.px(x + gap - 13, 11, CORAL)
    for x in (4, w - 10): a.rect(x, 15, 6, 3, INK); a.rect(x + 1, 15, 3, 2, c[1])
    return a


def rug(w=196, h=36, k=0):
    a = Art(w, h); c = shaded([TEAL, '#237F7B', '#54BDB0', '#FFE3A0', CORAL, CORALD, CREAM], k)
    for y in range(h):
        for x in range(w):
            d = math.hypot((x - w / 2 + .5) / (w / 2 - 2), (y - h / 2 + .5) / (h / 2 - 2))
            if d < 1:
                an = math.atan2((y - h / 2) * 4, x - w / 2); c_ = c[0]
                if d > .9: c_ = c[3]
                elif d > .8: c_ = c[4] if int((an + math.pi) / (math.pi / 26)) % 2 else c[5]
                elif d > .74: c_ = c[3]
                elif d < .3: c_ = c[3] if d > .25 else c[4]
                elif int((an + math.pi) / (math.pi / 12)) % 2: c_ = c[1]
                a.px(x, y, c_)
            elif d < 1.045 and (x + (y > h / 2)) % 3: a.px(x, y, c[6])
    return a.outline(INK)


def drawers(k=0):
    """A chest of drawers that does not close: a sleeve is in the way."""
    a = Art(64, 56); c = shaded(BIRCH, k); teal = shaded(['#54BDB0', '#2E9E96', '#8FE0D0', '#1F746F'], k)
    a.rect(1, 2, 62, 50, INK); a.rect(2, 3, 60, 48, teal[1]); a.rect(0, 0, 64, 5, INK); a.rect(1, 1, 62, 3, c[2]); a.rect(1, 1, 62, 1, c[4]); a.rect(1, 3, 62, 1, c[1])
    for i, y in enumerate((8, 22, 36)):
        o = 1 if i == 1 else 0; a.rect(5 - o * 2, y - o, 54 + o * 4, 12 + o * 2, INK); a.rect(6 - o * 2, y + 1 - o, 52 + o * 4, 10 + o * 2, teal[0]); a.rect(6 - o * 2, y + 1 - o, 52 + o * 4, 1, teal[2]); a.rect(6 - o * 2, y + 10 + o, 52 + o * 4, 1, teal[1])
        for x in (17, 45): a.rect(x - 1, y + 4, 4, 4, INK); a.rect(x, y + 5, 2, 2, Y)
        if o: a.rect(5, y - 1, 54, 2, INK)
    # the sleeve
    blue = shaded(['#3D5BA9', '#2C4383', '#5E7FCB'], k)
    for y in range(17):
        x = 28 + int(1.4 * math.sin(y * .5)); a.rect(x - 1, 20 + y, 11, 1, INK); a.rect(x, 20 + y, 9, 1, blue[0]); a.rect(x, 20 + y, 2, 1, blue[2]); a.rect(x + 7, 20 + y, 2, 1, blue[1])
    a.rect(27, 37, 11, 1, INK); a.rect(28, 34, 9, 2, shaded(['#FFC02E'], k)[0])
    # stickers
    disc(a, 13, 43, 3, Y); a.rect(11, 42, 1, 2, INK); a.rect(14, 42, 1, 2, INK); a.rect(11, 45, 4, 1, INK); a.rect(50, 41, 5, 5, CORAL); a.rect(51, 42, 3, 3, CREAM)
    for x in (5, 53): a.rect(x, 51, 6, 5, INK); a.rect(x + 1, 51, 4, 4, c[1])
    return a


def lava(f):
    """A lava lamp; four shapes of the same blob."""
    a = Art(13, 28); a.rect(3, 0, 7, 4, INK); a.rect(4, 1, 5, 3, '#C9C3D4'); a.rect(4, 1, 1, 3, '#FFFFFF')
    for y in range(15):
        hw = 3 + y * 3 // 15; a.rect(6 - hw - 1, 4 + y, hw * 2 + 3, 1, INK); a.rect(6 - hw, 4 + y, hw * 2 + 1, 1, '#7A3F8E'); a.px(6 - hw, 4 + y, '#B06AC0')
    for cx, cy, r in (((6, 15, 3), (6, 7, 1)), ((6, 13, 3), (7, 6, 1)), ((6, 16, 3), (6, 10, 2)), ((6, 16, 3), (5, 8, 2)))[f]:
        disc(a, cx, cy, r, CORAL); disc(a, cx, cy, max(0, r - 1), Y); a.px(cx - 1, cy - 1, '#FFF6DF')
    for y in range(8): hw = 6 - (y if y < 3 else 3 - (y - 3) // 2 if y > 3 else 3) // 1; a.rect(6 - hw, 19 + y, hw * 2 + 1, 1, INK); a.rect(6 - hw + 1, 19 + y, hw * 2 - 1, 1, '#A9A3B8' if y % 7 else '#C9C3D4')
    a.rect(0, 27, 13, 1, INK); return a


def lamp(k=0):
    """A tall lamp that leans over whoever is playing."""
    a = Art(28, 104)
    for y in range(15):
        hw = 6 + y // 2; a.rect(13 - hw, 1 + y, hw * 2, 1, Y if y % 15 < 12 else YD); a.rect(13 - hw, 1 + y, 2, 1, YL); a.rect(13 + hw - 3, 1 + y, 3, 1, YD)
    for x in range(1, 27, 4): a.rect(x, 15, 2, 2, YD)
    a.outline(INK); a.rect(11, 17, 5, 3, INK); a.rect(12, 17, 3, 2, '#FFFFFF'); a.rect(12, 19, 3, 78, INK); a.rect(13, 20, 1, 77, '#8D86A0'); a.rect(5, 96, 17, 6, INK); a.rect(6, 97, 15, 2, '#8D86A0'); a.rect(6, 99, 15, 2, '#5A4F6E')
    for y in range(17, 28, 2): a.px(19, y, INK)
    a.rect(18, 28, 3, 3, Y); return a


# ---------------------------------------------------------------- on the floor
def snack():
    a = Art(28, 21)
    for x, y in ((6, 5), (11, 3), (16, 4), (21, 6), (9, 8), (14, 7), (19, 8), (24, 9), (4, 9)): disc(a, x, y, 2, '#FFF1C0'); a.px(x - 1, y - 1, '#FFFFFF'); a.px(x + 1, y + 1, '#E8C061')
    a.outline(INK)
    for y in range(9): hw = 12 - y // 3; a.rect(14 - hw - 1, 10 + y, hw * 2 + 2, 1, INK); a.rect(14 - hw, 10 + y, hw * 2, 1, CORAL if ((y // 3) % 2 == 0) else CREAM)
    a.rect(6, 19, 16, 1, INK); return a


def cases():
    """Boxes of games nobody has put away."""
    a = Art(44, 21)
    for i, (x, w, c) in enumerate(((4, 36, '#3D6FB5'), (1, 38, CORAL), (6, 35, '#54B04A'))):
        y = i * 6 + 2; box(a, x, y, w, 7, c, mix(c, '#FFFFFF', .4), mix(c, INK, .4)); a.rect(x + 5, y + 3, 16, 1, CREAM); a.rect(x + w - 8, y + 2, 4, 3, Y)
    a.rect(16, 0, 20, 3, INK); a.rect(17, 1, 18, 1, CREAM); return a


def pot():
    """Where the critter sleeps."""
    a = Art(36, 24); a.rect(3, 6, 30, 17, INK); a.rect(4, 7, 28, 15, CORAL); a.rect(4, 7, 4, 15, '#FF9A70'); a.rect(26, 7, 6, 15, CORALD); a.rect(0, 0, 36, 9, INK); a.rect(1, 1, 34, 7, '#FF9A70'); a.rect(3, 2, 30, 4, '#3D2430'); a.rect(5, 3, 26, 2, '#6B4238'); a.rect(1, 7, 34, 1, CORALD)
    a.rect(11, 12, 14, 7, CREAM); a.rect(13, 14, 2, 3, INK); a.rect(20, 14, 2, 3, INK); a.px(17, 17, INK); a.px(18, 17, INK); return a


def car():
    """A toy racer that ran out of string."""
    a = Art(24, 12); a.rect(3, 4, 19, 5, INK); a.rect(8, 1, 9, 4, INK); a.rect(4, 5, 17, 3, CORAL); a.rect(4, 5, 17, 1, '#FF9A70'); a.rect(9, 2, 7, 3, '#A9DCEC'); a.rect(9, 2, 7, 1, '#FFFFFF'); a.rect(12, 2, 1, 3, INK); a.rect(19, 6, 2, 1, YL); a.rect(12, 6, 4, 2, CREAM)
    for x in (7, 18): disc(a, x, 9, 2, INK); a.px(x, 9, '#C9C3D4')
    return a


def spare():
    """Two cartridges out of their box."""
    a = Art(30, 12)
    for x, y, c in ((12, 1, '#8E6CC6'), (1, 4, '#54B04A')):
        a.rect(x, y, 16, 8, INK); a.rect(x + 1, y + 1, 14, 6, c); a.rect(x + 1, y + 1, 14, 1, mix(c, '#FFFFFF', .4)); a.rect(x + 3, y + 3, 10, 3, CREAM); a.rect(x + 3, y + 5, 10, 1, '#E3D3AE'); a.rect(x + 5, y + 7, 6, 1, YD)
    return a


def skate():
    a = Art(48, 13); a.rect(3, 3, 42, 4, INK); a.rect(0, 0, 6, 5, INK); a.rect(42, 0, 6, 5, INK); a.rect(4, 4, 40, 2, '#8E6CC6'); a.rect(4, 4, 40, 1, '#B79BE6'); a.rect(1, 1, 4, 3, '#B79BE6'); a.rect(43, 1, 4, 3, '#B79BE6')
    for x in (10, 36): ball(a, x, 9, 2, '#D8C7A6', CREAM, '#FFFFFF')
    return a


def bag():
    a = Art(34, 38); a.rect(11, 0, 12, 6, INK); a.rect(13, 2, 8, 4, None or '#6B4238')
    for y in range(33):
        hw = int(15 - 5 * max(0, (8 - y) / 8) ** 2 + (1 if y > 24 else 0)); a.rect(17 - hw - 1, 4 + y, hw * 2 + 2, 1, INK); a.rect(17 - hw, 4 + y, hw * 2, 1, Y if y < 32 else YD); a.rect(17 - hw, 4 + y, 2, 1, YL); a.rect(17 + hw - 4, 4 + y, 4, 1, YD)
    a.rect(6, 4, 22, 1, INK); a.rect(3, 14, 28, 1, INK); a.rect(3, 15, 28, 1, YD); a.rect(7, 20, 20, 13, INK); a.rect(8, 21, 18, 11, '#FFD45E'); a.rect(8, 21, 18, 1, YL); a.rect(15, 14, 4, 5, INK); a.rect(16, 15, 2, 3, '#C9C3D4')
    a.rect(4, 36, 26, 1, INK); a.blit(sprite([".gg.", "gGgg", ".gg."], {'g': '#54B04A', 'G': '#C8E86B'}), 15, 25); return a


# ---------------------------------------------------------------- bookcase
def edge(c, L):
    """The front of the floor and the cornice of the bookcase under it."""
    a = Art(TILE_W, 32); case = back(c); a.a[8:] = case.a[:24]
    a.rect(0, 7, TILE_W, 1, INK); a.rect(0, 8, TILE_W, 2, L['floor'][3]); a.rect(0, 10, TILE_W, 3, L['floor'][1]); a.rect(0, 13, TILE_W, 1, INK)
    s = shaded(SHELF, L['dark'] * .7); a.rect(0, 14, TILE_W, 9, s[0]); a.rect(0, 14, TILE_W, 1, s[4]); a.rect(0, 15, TILE_W, 1, s[2])
    for x in range(0, TILE_W, 8): a.rect(x + 1, 18, 5, 4, s[1]); a.rect(x + 1, 18, 5, 1, s[3])
    a.rect(0, 22, TILE_W, 1, s[3]); a.rect(0, 23, TILE_W, 1, INK)
    for y in range(24, 32):
        for x in range(TILE_W):
            if (32 - y) / 9 > BAYER[y % 4, x % 4]: a.px(x, y, c[2])
    return a


TILE_W = 256


def back(c):
    """The painted boards at the back of the bookcase."""
    a = Tile(TILE_W, 64, c[0])
    for k, x in enumerate(range(0, TILE_W, 16)):
        a.rect(x, 0, 1, 64, c[2]); a.rect(x + 1, 0, 1, 64, c[3]); r = random.Random(k + 40)
        if k % 3 == 1: a.rect(x + 2, 0, 14, 64, mix(c[0], c[1], .7))
        for _ in range(3): a.rect(x + r.randrange(4, 14), r.randrange(64), 1, r.randrange(6, 20), c[1])
    return a


def post(k):
    """An upright, with the holes to move the shelves."""
    s = shaded(SHELF, k); a = Art(8, 32); a.rect(0, 0, 6, 32, s[0]); a.rect(0, 0, 1, 32, s[2]); a.rect(4, 0, 1, 32, s[1]); a.rect(5, 0, 1, 32, INK)
    for y in (7, 23): a.rect(2, y, 2, 2, INK); a.px(2, y + 1, s[3])
    for y in range(32):
        for x in (6, 7): a.a[y, x] = (*hx(INK), 90 if x == 6 else 45)
    return a


def shelf(k):
    s = shaded(SHELF, k); a = Art(TILE_W, 10); a.blit(plank(TILE_W, 9, 21, [s[0], s[1], s[2], s[3], s[4]]), 0, 0); a.rect(0, 6, TILE_W, 1, s[1]); a.rect(0, 9, TILE_W, 1, INK); return a


def books(seed, n, lean=False):
    """A handful of books; the last one gives up."""
    r = random.Random(seed); cols = ['#C9452B', '#2E9E96', '#FFC02E', '#3D6FB5', '#8E6CC6', '#54B04A', '#F7A6B8', '#FFF6DF', '#7E4560', '#E8951B']; r.shuffle(cols)
    a = Art(66, 40); x = 0
    for i in range(n):
        w, h, c = r.choice([5, 6, 7, 8, 9]), r.randrange(25, 38), cols[i % len(cols)]; y = 40 - h; l, d = mix(c, '#FFFFFF', .35), mix(c, INK, .35)
        a.rect(x, y, w + 1, h, INK); a.rect(x + 1, y + 1, w - 1, h - 1, c); a.rect(x + 1, y + 1, 1, h - 1, l); a.rect(x + w - 1, y + 1, 1, h - 1, d)
        t = r.randrange(3); band = Y if c not in ('#FFC02E', '#E8951B', '#FFF6DF') else CORALD
        if t == 0: a.rect(x + 1, y + 4, w - 1, 2, band); a.rect(x + 1, 34, w - 1, 1, band)
        elif t == 1: a.rect(x + 1 + (w - 1) // 2 - 1, y + 5, 2, h - 14, CREAM if band == Y else band)
        else: a.rect(x + 1, y + 3, w - 1, 1, band); a.rect(x + 1, y + 6, w - 1, 1, band); a.rect(x + 1, 33, w - 1, 3, d)
        x += w
    a.rect(x, 40 - h, 1, h, INK)
    if lean:
        c = cols[-1]
        for y in range(28):
            xx = x + 2 + (27 - y) * 9 // 28 * -1 + 9; a.rect(xx, 12 + y, 7, 1, INK); a.rect(xx + 1, 12 + y, 5, 1, c if y else INK); a.px(xx + 1, 12 + y, mix(c, '#FFFFFF', .35) if y else INK)
            if y in (4, 5, 22): a.rect(xx + 1, 12 + y, 5, 1, Y)
    a.rect(0, 39, 66, 1, None or INK); o = cropped(a)
    o.a[-1, :][o.a[-2, :, 3] == 0] = 0
    return cropped(o)


def robot():
    return sprite(["..........OO..........", "..........OR..........", "..........OO..........", "....OOOOOOOOOOOOOO....", "...OWGGGGGGGGGGGGgO...", "...OGOOOOOOOOOOOOgO...", "..OOGOTTTOOOOTTTOgOO..", ".OgOGOTWTOOOOTWTOgOgO.", ".OgOGOTTTOOOOTTTOgOgO.", "..OOGOOOOOOOOOOOOgOO..", "...OGGGOWOWOWOWGGgO...", "...OGGGOOOOOOOOGGgO...", "....OOOOOOOOOOOOOO....", "..OOO.OCCCCCCCCO.OOO..", ".OGGgOCcccccccCCOGGgO.", ".OGgOOCcYYcRRcCCOOGgO.", ".OOOOOCcYYcRRcCCOOOOO.", ".OGOOOCcccccccCCOOOGO.", ".OOO..OCCCCCCCCO..OOO.", "......OOOOOOOOOO......", ".....OGgO....OGgO.....", ".....OGgO....OGgO.....", "....OOOOOO..OOOOOO....", "...OGGGGgO..OGGGGgO...", "...OOOOOOO..OOOOOOO..."],
                  {'O': INK, 'G': '#C9C3D4', 'g': '#8D86A0', 'W': '#FFFFFF', 'R': CORAL, 'T': '#7CE0D4', 'C': '#D98A12', 'c': Y, 'Y': '#54B04A'})


def globe():
    a = Art(28, 34); ball(a, 13, 13, 11, '#2C6BA0', '#3E9FC4', '#7CD0E0', '#FFFFFF')
    for x, y, r in ((9, 9, 3), (7, 13, 2), (17, 16, 3), (19, 12, 2), (12, 20, 2)): disc(a, x, y, r, '#54B04A'); disc(a, x - 1, y - 1, max(0, r - 2), '#8FD04E')
    for t in range(-50, 95, 3): an = math.radians(t); a.rect(13 + 13 * math.cos(an), 13 + 13 * math.sin(an), 2, 2, YD)
    a.rect(12, 26, 4, 4, INK); a.rect(13, 26, 2, 4, Y); a.rect(5, 29, 18, 5, INK); a.rect(6, 30, 16, 3, YD); a.rect(6, 30, 16, 1, YL); return a


def cactus():
    g = ['#1B6442', '#2E8B49', '#8FD04E']; a = Art(22, 32)
    for x, y, w, h in ((7, 1, 8, 20), (1, 7, 5, 8), (1, 12, 9, 4), (16, 4, 5, 9), (13, 10, 8, 4)): a.rect(x + 1, y, w - 2, h, g[1]); a.rect(x, y + 1, w, h - 2, g[1]); a.rect(x + 1, y + 1, 1, h - 3, g[2]); a.rect(x + w - 2, y + 1, 1, h - 2, g[0])
    a.outline(INK); a.rect(10, 0, 3, 2, '#F7A6B8'); a.px(11, 0, '#FFFFFF')
    for x, y in ((10, 6), (12, 11), (10, 16), (3, 9), (18, 7)): a.px(x, y, CREAM)
    a.rect(3, 20, 16, 12, INK); a.rect(4, 21, 14, 10, '#8E6CC6'); a.rect(4, 21, 14, 2, '#B79BE6'); a.rect(15, 23, 3, 8, '#6A4FA0'); a.rect(7, 26, 2, 2, INK); a.rect(12, 26, 2, 2, INK); a.rect(9, 29, 3, 1, INK); return a


def cup():
    a = Art(26, 34); a.rect(5, 1, 16, 3, INK)
    for y in range(13): hw = 8 - max(0, y - 6) * 3 // 4; a.rect(13 - hw, 3 + y, hw * 2, 1, INK); a.rect(14 - hw, 3 + y, hw * 2 - 2, 1, Y); a.rect(14 - hw, 3 + y, 2, 1, YL); a.rect(11 + hw - 1, 3 + y, 2, 1, YD)
    a.rect(6, 2, 14, 1, YL)
    for x, d in ((4, -1), (21, 1)): a.rect(x if d < 0 else x, 5, 1, 6, INK); a.rect(x + d * 3, 5, 1, 5, INK); a.rect(min(x, x + d * 3), 4, 4, 1, INK); a.rect(min(x, x + d * 3), 10, 4, 1, INK); a.rect(min(x + d, x + d * 2), 5, 2, 1, YL)
    a.rect(11, 16, 4, 6, INK); a.rect(12, 16, 2, 6, YD); a.rect(7, 21, 12, 3, INK); a.rect(8, 22, 10, 1, Y); a.rect(5, 24, 16, 10, INK); a.rect(6, 25, 14, 8, '#7E4560'); a.rect(6, 25, 14, 1, '#A8627F'); a.rect(9, 28, 8, 3, YL); a.rect(12, 6, 2, 6, CORALD); a.px(11, 7, CORALD); return a


def dino():
    r = [".................OOOOOO.....", "...............OOggggggO....", "...............OgGGGGGGgO...", "...............OgGGOWGGGO...", "...............OgGGOOGGGO...", "...............OgGGGGGGGO...", "..............OOgGGGGOOO....", "O.............OgGGGGGGGO....", "OO..........OOgGGGGOOOO.....", "OgO.......OOggGGGGOYO.......", ".OgO...OOOgggGGGGGYYO.......", ".OgGOOOgggGGGGGGGGYYOOO.....", ".OgGGGGGGGGGGGGGGYYYOGO.....", "..OgGGGGGGGGGGGGGYYYOO......", "...OgGGGGGGGGGGGYYYYO.......", "....OgGGGGGGGGGGYYYO........", ".....OOgGGGGGGGGYYO.........", ".......OgGGOOOgGGO..........", ".......OgGO..OgGO...........", ".......OgGOO.OgGOO..........", ".......OOOOO.OOOOO.........."]
    return sprite(r, {'O': INK, 'g': '#2E8B49', 'G': '#54B04A', 'Y': '#FFE08A', 'W': '#FFFFFF'})


def snowglobe():
    a = Art(24, 27); ball(a, 11, 10, 9, '#7FB8D8', '#A9DCEC', '#D8F4FA', '#FFFFFF'); a.rect(4, 14, 15, 4, '#FFFFFF'); a.blit(house(), -99, 0)
    a.rect(8, 9, 7, 6, INK); a.rect(9, 10, 5, 5, CORAL); a.rect(7, 8, 9, 2, INK); a.rect(8, 7, 7, 1, INK); a.rect(8, 8, 7, 1, '#FFFFFF'); a.rect(11, 12, 2, 3, Y)
    for x, y in ((5, 7), (16, 6), (6, 11), (17, 11), (11, 3), (14, 4)): a.px(x, y, '#FFFFFF')
    a.rect(3, 18, 17, 9, INK); a.rect(4, 19, 15, 7, BIRCH[1]); a.rect(4, 19, 15, 1, BIRCH[2]); a.rect(8, 22, 7, 2, Y); return a


def pennant():
    a = Art(34, 20)
    for y in range(18): w = int(32 * (1 - abs(y - 8.5) / 9.5)); a.rect(1, 1 + y, w, 1, CORAL); a.rect(1, 1 + y, 4, 1, Y)
    a.outline(INK); write(a, 'FG', 7, 2, CREAM); return a


def snapshot():
    """The two of them, last summer."""
    a = Art(28, 28); a.rect(0, 2, 28, 26, INK); a.rect(1, 3, 26, 24, CREAM); i = Art(22, 16, '#8FD6D0'); i.rect(0, 0, 22, 5, '#54BDB0'); disc(i, 17, 4, 2, '#FFF3CF'); i.rect(0, 10, 22, 6, '#54B04A'); i.rect(0, 10, 22, 1, '#8FD04E')
    i.blit(sprite(["..YYYY..", ".YYYYYYY", ".hSSSSh.", ".hOSSOh.", "..SSSS..", ".BBBBBB.", "BBBBBBBB", "SBBBBBBS", ".BBBBBB."], {'Y': Y, 'h': '#5A2F3F', 'S': '#F7C59F', 'O': INK, 'B': '#3D5BA9'}), 2, 6)
    i.blit(sprite(["...gg..", "...g...", ".GGGGG.", "GWOGWOG", "GWOGWOG", "GGGGGGG"], {'g': '#8FD04E', 'G': '#17453F', 'W': '#FFFFFF', 'O': INK}), 13, 9)
    a.blit(i, 3, 5); a.rect(6, 23, 13, 1, '#C9BDB0'); a.rect(11, 0, 6, 5, INK); a.rect(12, 1, 4, 3, '#54BDB0'); return a


def clip():
    """A little lamp clipped to the shelf."""
    return sprite(["....OOO....", "...OGGGO...", "...OGOGO...", "....OOGO...", ".....OGO...", "..OOOOOOO..", ".OCCCCCCcO.", ".OCCCCCCcO.", "OCCCCCCCCcO", "OOOOOOOOOOO", "..OWYYYWO..", "...OYYYO...", "....OOO...."], {'O': INK, 'G': '#C9C3D4', 'C': CORAL, 'c': CORALD, 'Y': YL, 'W': '#FFFFFF'})


def slate():
    """A blackboard strip for the names of the shelves."""
    a = Art(TILE_W, 17, '#2F5A52'); r = random.Random(3)
    for _ in range(60): a.rect(r.randrange(TILE_W), r.randrange(3, 14), r.randrange(4, 18), 1, mix('#2F5A52', '#FFFFFF', .07 if r.random() < .7 else .13))
    a.rect(0, 0, TILE_W, 1, SHELF[2]); a.rect(0, 1, TILE_W, 1, SHELF[0]); a.rect(0, 2, TILE_W, 1, INK); a.rect(0, 14, TILE_W, 1, INK); a.rect(0, 15, TILE_W, 1, SHELF[0]); a.rect(0, 16, TILE_W, 1, SHELF[1]); return a


def bookpile():
    """Three big books for the cartridge to stand on: 98 x 26, like the stump."""
    a = Art(98, 26)
    for x, y, w, h, c in ((4, 17, 90, 9, '#3D6FB5'), (0, 9, 98, 9, CORAL), (6, 0, 87, 10, '#54B04A')):
        l, d = mix(c, '#FFFFFF', .35), mix(c, INK, .35); a.rect(x, y, w, h, INK); a.rect(x + 1, y + 1, w - 2, h - 2, c); a.rect(x + 1, y + 1, w - 2, 1, l); a.rect(x + 1, y + h - 2, w - 2, 1, d)
        a.rect(x + w - 12, y + 2, 11, h - 4, CREAM); a.rect(x + w - 12, y + h // 2, 11, 1, '#D8C7A6'); a.rect(x + 5, y + 1, 3, h - 2, Y); a.rect(x + 12, y + 1, 1, h - 2, Y); a.rect(x + 24, y + h // 2 - 1, 30, 1, CREAM); a.rect(x + 28, y + h // 2 + 1, 18, 1, CREAM)
    return a


def bunting():
    """Little flags along the top of the glass case; repeats every 24."""
    a = Art(24, 23); a.rect(0, 0, 24, 8, INK); a.rect(0, 1, 24, 6, SHELF[0]); a.rect(0, 1, 24, 1, SHELF[4]); a.rect(0, 5, 24, 2, SHELF[1])
    for k, c in enumerate((CORAL, Y)):
        for y in range(11):
            hw = 5 - y // 2; x = k * 12 + 6; a.rect(x - hw - 1, 8 + y, hw * 2 + 2, 1, INK); a.rect(x - hw, 8 + y, hw * 2, 1, c); a.px(x + hw - 1, 8 + y, mix(c, INK, .3))
        a.rect(k * 12 + 5, 19, 2, 1, INK)
    a.rect(0, 8, 24, 1, INK); return a


def front():
    """The drawers under the glass case: calm, the names are written on them."""
    s = shaded(SHELF, .18); a = Art(128, 80, s[1])
    a.rect(0, 0, 128, 1, s[2])
    for x in (0, 64):
        a.rect(x + 1, 3, 62, 56, s[3]); a.rect(x + 2, 4, 60, 54, mix(s[1], s[0], .35)); a.rect(x + 2, 4, 60, 1, s[2])
        a.rect(x + 1, 61, 62, 16, s[3]); a.rect(x + 2, 62, 60, 14, mix(s[1], s[0], .35)); a.rect(x + 28, 67, 8, 4, INK); a.rect(x + 29, 68, 6, 2, Y)
    return a


def boards():
    """The side of the wardrobe, for the Mac's sidebar: 126 x 256."""
    a = Art(126, 256); c = ['#3C5A8C', '#324D7C', '#4C6DA2', '#26396A']
    for k in range(3):
        x = k * 42; a.rect(x, 0, 42, 256, c[0]); a.rect(x, 0, 1, 256, c[2]); a.rect(x + 41, 0, 1, 256, c[3]); a.rect(x + 40, 0, 1, 256, c[1])
        for y in (4, 132): a.rect(x + 6, y, 30, 120, c[3]); a.rect(x + 7, y + 1, 28, 118, c[1]); a.rect(x + 7, y + 118, 29, 1, c[2]); a.rect(x + 35, y + 1, 1, 118, c[2])
    r = random.Random(8)
    for _ in range(40):
        x, y = r.randrange(126), r.randrange(256); a.rect(x, y, 1, r.randrange(5, 16), mix(c[0], c[1], .6)) if x % 42 < 5 else None
    return a


def drawings():
    for t, name in HOURS.items():
        L = LOOKS[t]; k = L['dark']
        yield f'RoomWall{name}', wall(L['wall']); yield f'RoomSkirting{name}', skirting(L['skirt']); yield f'RoomFloor{name}', floor(L['floor']); yield f'RoomWindow{name}', window(t)
        yield f'RoomEdge{name}', edge(L['case'], L); yield f'RoomBack{name}', back(L['case'])
    for name, k in (('', 0), ('Night', .34)):
        yield f'RoomBed{name}', bed(k); yield f'RoomRug{name}', rug(k=k * .8); yield f'RoomDrawers{name}', drawers(k); yield f'RoomPost{name}', post(k * .7); yield f'RoomShelf{name}', shelf(k * .7)
        for size, w in (('Small', 188), ('Medium', 212), ('Large', 252)): yield f'RoomStand{size}{name}', stand(w, k * .8)
    for i in range(3): yield f'RoomLights{i + 1}', lights(i)
    for i in range(4): yield f'RoomLava{i + 1}', lava(i)
    for i, n in enumerate(('Open', 'Shut', 'Side')): yield f'RoomEyes{n}', eyes((0, 1, 2)[i])
    yield 'RoomPosterGiant', sheet(34, 46, poster_giant, '#7C3F7B'); yield 'RoomPosterRocket', sheet(28, 38, poster_rocket, '#2A2A60'); yield 'RoomPosterPad', sheet(28, 28, poster_pad, CORAL); yield 'RoomMap', treasure_map()
    yield 'RoomLamp', lamp(); yield 'RoomSnack', snack(); yield 'RoomCases', cases(); yield 'RoomPot', pot(); yield 'RoomSkate', skate(); yield 'RoomCar', car(); yield 'RoomSpare', spare(); yield 'RoomBag', bag()
    yield 'RoomShade', veil(8, 9, '#1D1B3A', lambda k: .42 * (1 - k) ** 1.2); yield 'RoomLight', veil(8, 20, '#F08A3C', lambda k: .4 * (1 - k) ** 1.3)
    yield 'RoomBooks1', books(5, 5); yield 'RoomBooks2', books(11, 4, True); yield 'RoomBooks3', books(23, 6); yield 'RoomBooks4', books(31, 3, True)
    yield 'RoomRobot', robot(); yield 'RoomGlobe', globe(); yield 'RoomCactus', cactus(); yield 'RoomCup', cup(); yield 'RoomDino', dino(); yield 'RoomSnowGlobe', snowglobe()
    yield 'RoomPennant', pennant(); yield 'RoomSnapshot', snapshot(); yield 'RoomClip', clip(); yield 'RoomSlate', slate(); yield 'RoomBookPile', bookpile(); yield 'RoomBunting', bunting(); yield 'RoomFront', front(); yield 'RoomBoards', boards()
