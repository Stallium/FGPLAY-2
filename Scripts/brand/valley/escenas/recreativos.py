"""The arcade of the village: machines with games nobody else has, a claw full
of plush critters, a carpet of stars and, below, the counter with the prizes."""
from .comun import *
from .habitacion import star

PINK, CYAN, LIME, VIOLET = '#FF6FA8', '#5FE3E0', '#B6F05C', '#A98BFF'
LOOKS = {
    # wall, its pattern, light line, dark line
    'dia': dict(wall=['#6B57A8', '#61509C', '#8674C4', '#4E3F84'], carpet=['#34407E', '#2E3872', '#3D4A8C'], case=['#4B3F78', '#43386C', '#392F5E', '#5B4E8C'],
                metal=['#C9C3D4', '#A9A3B8', '#EDE9F4', '#7A7390'], neon=.75, dark=0),
    'tarde': dict(wall=['#6A3F7E', '#603872', '#8E5A98', '#4C2A5E'], carpet=['#3A2F66', '#33295C', '#443874'], case=['#472C5C', '#3F2752', '#352046', '#573A6C'],
                  metal=['#B9A6BE', '#9A879F', '#E3CFE0', '#6E5B78'], neon=.9, dark=.1),
    'noche': dict(wall=['#2E2558', '#28204E', '#40357A', '#1D173C'], carpet=['#211D4A', '#1C1942', '#292557'], case=['#251D46', '#20193E', '#1A1434', '#322858'],
                  metal=['#8D86A8', '#6E6789', '#B4AECB', '#4C4666'], neon=1.0, dark=.28),
}


def soft(a, x, y, c, alpha):
    """A breath of light, only where there is nothing yet."""
    if 0 <= x < a.w and 0 <= y < a.h and a.a[y, x, 3] < alpha: a.a[y, x] = (*hx(c), int(alpha))


def halo(a, c, strength=1.0):
    """The glow around a neon tube: two steps, the second one woven."""
    solid = [(x, y) for y in range(a.h) for x in range(a.w) if a.a[y, x, 3] == 255]
    for x, y in solid:
        for dx in range(-3, 4):
            for dy in range(-3, 4):
                d = abs(dx) + abs(dy)
                if d <= 1: soft(a, x + dx, y + dy, c, 120 * strength)
                elif d <= 3 and (x + dx + y + dy) % 2: soft(a, x + dx, y + dy, c, 52 * strength)
    return a


def wall(c):
    a = Tile(64, 64, c[0])
    # big diamonds, with a small one where they meet
    for y in range(64):
        for x in range(64):
            d = abs((x % 32) - 16) + abs((y % 32) - 16)
            if d == 16: a.px(x, y, c[1])
            elif d > 16: a.px(x, y, mix(c[0], c[1], .6))
    for x in (0, 32):
        for y in (0, 32):
            for dx, dy in ((0, 0), (1, 0), (-1, 0), (0, 1), (0, -1)): a.px(x + dx, y + dy, c[2])
    return a


def rail(L):
    """The two neon tubes that go round the room."""
    c = L['wall']; a = Art(64, 14); a.rect(0, 5, 64, 1, mix(PINK, c[0], .75 - .6 * L['neon'] + .1)); a.rect(0, 9, 64, 1, mix(CYAN, c[0], .75 - .6 * L['neon'] + .1))
    for y, col in ((5, PINK), (9, CYAN)):
        for x in range(64): a.px(x, y, mix(col, '#FFFFFF', .55 * L['neon'])); a.px(x, y + 1, mix(col, c[0], .35 - .2 * L['neon']))
        for x in range(0, 64, 32): a.rect(x + 14, y - 1, 3, 4, INK); a.rect(x + 15, y, 1, 2, '#8D86A0')
    for x in range(64):
        for y in range(14):
            d = min(abs(y - 5.5), abs(y - 9.5)); col = PINK if y < 8 else CYAN
            if a.a[y, x, 3] == 0 and (d < 2 or (x + y) % 2): a.a[y, x] = (*hx(col), int((70 if d < 2 else 32) * L['neon']))
    return a


def panel(L):
    """The foot of the wall: metal, with a light every so often."""
    m = L['metal']; a = Art(32, 16); a.rect(0, 0, 32, 16, INK); a.rect(0, 1, 32, 2, m[2]); a.rect(0, 3, 32, 9, m[1]); a.rect(0, 3, 32, 1, m[3]); a.rect(0, 11, 32, 1, m[3]); a.rect(0, 12, 32, 3, m[0]); a.rect(0, 14, 32, 1, m[3])
    for x in range(0, 32, 4): a.rect(x, 5 + (x // 4 % 2) * 2, 2, 1, m[0])
    a.rect(14, 5, 5, 5, INK); a.rect(15, 6, 3, 3, Y); a.px(15, 6, '#FFFFFF'); return a


def carpet(c, k):
    """The carpet every arcade had: planets, stars and scribbles."""
    a = Tile(128, 96, c[0]); r = random.Random(8); bright = shaded([PINK, CYAN, Y, LIME, VIOLET, CORAL], .12 + k)
    for _ in range(260): a.px(r.randrange(128), r.randrange(96), c[1 if r.random() < .5 else 2])
    def squiggle(x, y, col):
        for q in range(17): a.rect(x + q, int(y + 2.4 * math.sin(q * .8)), 1, 2, col)
    def ring(x, y, col, other):
        disc(a, x, y, 4, col); disc(a, x - 1, y - 1, 2, mix(col, '#FFFFFF', .25))
        for q in range(-8, 9): a.px(x + q, y + int(q * -.35), other); a.px(x + q, y + 1 + int(q * -.35), other) if abs(q) > 4 else None
    def bolt(x, y, col):
        for q, (dx, n) in enumerate(((4, 4), (3, 4), (2, 4), (1, 6), (3, 3), (2, 3), (1, 3), (1, 1))): a.rect(x + dx, y + q, n, 1, col)
    def triangle(x, y, col):
        for q in range(7): a.px(x + q, y + 6, col); a.px(x + q // 2, y + 6 - q, col); a.px(x + 6 - q // 2, y + 6 - q, col)
    ring(20, 16, bright[0], bright[2]); ring(92, 60, bright[1], bright[0]); ring(60, 88, bright[4], bright[3])
    squiggle(44, 10, bright[1]); squiggle(8, 60, bright[2]); squiggle(100, 26, bright[3]); squiggle(76, 80, bright[5]); squiggle(20, 84, bright[0])
    bolt(74, 20, bright[2]); bolt(36, 40, bright[3]); bolt(116, 74, bright[4]); bolt(4, 34, bright[1])
    triangle(58, 48, bright[0]); triangle(106, 6, bright[4]); triangle(42, 68, bright[1]); triangle(118, 46, bright[2])
    for x, y, big, col in ((32, 4, 1, 2), (84, 40, 1, 2), (54, 30, 0, 0), (12, 46, 0, 4), (70, 62, 1, 1), (112, 90, 1, 2), (6, 8, 0, 3), (98, 44, 0, 5), (30, 58, 0, 1), (90, 8, 0, 0), (48, 82, 0, 2), (124, 22, 0, 1)):
        star(a, x, y, bright[col], mix(bright[col], c[0], .4), big)
    return a


def shopfront(t):
    """The glass by the door: the street of the village at this hour."""
    w, h = 74, 42; g = TIMES[t]['g']; night = t == 'noche'
    v, _ = fondo(w, 27, t, 21, sun=(20, 10), clouds=((36, 5, 20), (2, 4, 10)), scale=.5, lake=None); ground(v, lambda x: 32, h + 6, g, 9, .4, False)
    small = house(night, None); o = Art(w, h); o.blit(v, 0, 0)
    # a street lamp and two roofs across the road
    for x, c in ((44, ('#C9452B', '#A33A2C', '#F6E7C4')), (58, ('#2E9E96', '#1F746F', '#E9D8B4'))):
        o.rect(x, 22, 13, 12, INK); o.rect(x + 1, 23, 11, 10, c[2])
        for q in range(8): o.rect(x + 6 - q, 14 + q, q * 2 + 1, 1, c[0] if q < 6 else c[1]); o.px(x + 6 - q - 1, 14 + q, INK); o.px(x + 6 + q + 1, 14 + q, INK)
        o.rect(x - 2, 22, 17, 1, INK); o.rect(x + 3, 26, 3, 3, Y if night or t == 'tarde' else '#8FD6D0'); o.rect(x + 8, 27, 3, 6, '#7B4B3A')
    road = {'dia': ('#B9A58E', '#A08C78'), 'tarde': ('#8E6470', '#784F62'), 'noche': ('#3A3558', '#302B4C')}[t]
    o.rect(0, 34, w, 8, road[0]); o.rect(0, 34, w, 1, road[1])
    for x in range(3, w, 14): o.rect(x, 38, 7, 1, mix(road[0], '#FFFFFF', .35))
    o.rect(33, 13, 1, 23, INK); o.rect(30, 12, 7, 2, INK); o.rect(31, 14, 5, 3, Y if night else CREAM)
    if night:
        for y in range(17, 36):
            for x in range(33 - (y - 14) // 3, 34 + (y - 14) // 3 + 1):
                if (x + y) % 2: o.px(x, y, mix(Y, road[0], .55))
    a = Art(w + 14, h + 16); a.rect(1, 1, w + 12, h + 12, INK); a.rect(2, 2, w + 10, h + 10, '#8D86A0'); a.rect(2, 2, w + 10, 1, '#C9C3D4'); a.rect(4, 4, w + 6, h + 6, INK); a.blit(o, 7, 7)
    a.rect(5, 5, w + 4, 1, mix(PINK, '#FFFFFF', .4)); a.rect(5, h + 8, w + 4, 1, mix(PINK, '#FFFFFF', .4)); a.rect(5, 5, 1, h + 4, mix(PINK, '#FFFFFF', .4)); a.rect(w + 8, 5, 1, h + 4, mix(PINK, '#FFFFFF', .4))
    # the glass shines
    for y in range(h):
        for x0, n in ((14, 5), (22, 2)):
            for q in range(n):
                x = 7 + x0 + q - y // 2 + 10
                if 7 <= x < 7 + w: p = a.a[7 + y, x]; a.a[7 + y, x, :3] = (p[:3] * .8 + np.array([255, 255, 255]) * .2).astype(np.uint8)
    a.rect(0, h + 12, w + 14, 4, INK); a.rect(1, h + 13, w + 12, 2, '#C9C3D4')
    return a


def neon_sign(on):
    """RECREATIVOS in two tubes; the last letter is about to give up."""
    n = width('RECREATIVOS'); a = Art(n + 16, 24); word = Art(n + 16, 24)
    write(word, 'RECREATIVOS', 8, 5, '#FFFFFF')
    ys = np.where(word.a[..., 3].any(1))[0]; assert ys[-1] < 20, ys
    last = 8 + width('RECREATIVO')
    for y in range(24):
        for x in range(a.w):
            if word.a[y, x, 3]:
                lit = on > 0 and not (x >= last and on == 1); a.px(x, y, ('#FFE3EE' if lit else '#6E3F62'))
    for x in range(4, a.w - 4): lit = on > 0; a.px(x, ys[-1] + 4, '#D8FFF8' if lit else '#3F6474'); a.px(x, ys[0] - 4 + 1, '#D8FFF8' if lit else '#3F6474')
    for y in range(ys[0] - 3, ys[-1] + 5): lit = on > 0; a.px(3, y, '#D8FFF8' if lit else '#3F6474'); a.px(a.w - 4, y, '#D8FFF8' if lit else '#3F6474')
    if on:
        for y in range(24):
            for x in range(a.w):
                if a.a[y, x, 3] == 255 and tuple(a.a[y, x, :3]) != hx('#6E3F62'):
                    c = PINK if 6 <= x < a.w - 6 and ys[0] <= y <= ys[-1] else CYAN
                    for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)): soft(a, x + dx, y + dy, c, 170)
                    for dx, dy in ((2, 0), (-2, 0), (0, 2), (0, -2), (1, 1), (-1, 1), (1, -1), (-1, -1)): soft(a, x + dx, y + dy, c, 70)
    return a


# ---------------------------------------------------------------- the games
def screen_bicho(f):
    """A critter that rolls after its breakfast."""
    s = Art(28, 22, '#3FA7B0'); s.rect(0, 9, 28, 6, '#86D5C8'); s.rect(0, 15, 28, 7, '#54B04A'); s.rect(0, 15, 28, 1, '#C8E86B')
    disc(s, 23, 4, 2, '#FFF3CF')
    for x in range(0, 28, 7): s.rect((x - f * 3) % 28, 18, 3, 1, '#2E8B49')
    y = (9, 5, 7)[f]
    s.blit(sprite(["..g..", ".GGG.", "GWGWG", "GOGOG", "GGGGG"], {'g': '#C8E86B', 'G': '#17453F', 'W': '#FFFFFF', 'O': INK}), 6, y + 1)
    for q in range(3):
        x = (15 + q * 8 - f * 3) % 32; s.rect(x, 10 - q % 2 * 3, 2, 3, Y); s.px(x, 10 - q % 2 * 3, '#FFFFFF')
    write_tiny(s, '012', 1, 1, CREAM); return s


def screen_comet(f):
    """Post for the far planets, among the comets."""
    s = Art(28, 22, '#171335'); r = random.Random(4)
    for _ in range(16): x, y = r.randrange(28), r.randrange(22); s.px((x - f * 2) % 28, y, '#8D86A0' if r.random() < .6 else CREAM)
    disc(s, 25, 19, 6, '#B94F78'); disc(s, 24, 18, 4, '#E76F5E')
    for q in range(8): s.px(19 - f * 4 + q, 5 + f * 3 - q // 2, (Y, CORAL, CORALD)[min(2, q // 3)])
    s.rect(18 - f * 4, 5 + f * 3, 2, 2, '#FFFFFF')
    y = 11 + (0, 1, -1)[f]; s.rect(3, y, 7, 3, CREAM); s.px(10, y + 1, CREAM); s.rect(7, y, 2, 1, CYAN); s.rect(3, y - 1, 2, 1, CORAL); s.rect(3, y + 3, 2, 1, CORAL); s.rect(1 - f % 2, y + 1, 2, 1, Y); return s


def screen_toast(f):
    """A toaster that aims at hungry plates."""
    s = Art(28, 22, '#FFD98A'); s.rect(0, 16, 28, 6, '#E95F30'); s.rect(0, 16, 28, 1, '#FF9A70')
    for x in range(0, 28, 4): s.rect(x, 18, 2, 2, '#C9452B')
    s.rect(3, 10, 11, 8, INK); s.rect(4, 11, 9, 6, '#C9C3D4'); s.rect(4, 11, 9, 1, '#FFFFFF'); s.rect(6, 13, 2, 2, INK); s.rect(10, 13, 2, 2, INK)
    x, y = ((6, 6), (12, 1), (19, 6))[f]; s.rect(x, y, 6, 6, INK); s.rect(x + 1, y + 1, 4, 4, '#E3AE72'); s.rect(x + 1, y + 1, 4, 1, '#8A5037')
    s.rect(18, 14, 9, 2, INK); s.rect(19, 14, 7, 1, '#FFFFFF'); return s


TINY = {'0': ('###', '#.#', '#.#', '#.#', '###'), '1': ('.#.', '##.', '.#.', '.#.', '###'), '2': ('##.', '..#', '.#.', '#..', '###'), '3': ('##.', '..#', '.#.', '..#', '##.'), '5': ('###', '#..', '##.', '..#', '##.'), '7': ('###', '..#', '.#.', '.#.', '.#.'), '8': ('###', '#.#', '###', '#.#', '###'), 'x': ('...', '#.#', '.#.', '#.#', '...')}


def write_tiny(a, text, x, y, c):
    for ch in text:
        for q, row in enumerate(TINY[ch]):
            for k, p in enumerate(row):
                if p == '#': a.px(x + k, y + q, c)
        x += 4


def cabinet(name, c, screen, k=0):
    """c: face, shade, light, stripe, marquee."""
    f = shaded(c[:4], k); a = Art(46, 94)
    a.rect(3, 0, 40, 93, INK); a.rect(1, 0, 44, 17, INK); a.rect(0, 47, 46, 14, INK)
    # marquee, lit from behind
    a.rect(2, 1, 42, 15, c[4]); a.rect(2, 1, 42, 2, mix(c[4], '#FFFFFF', .55)); a.rect(2, 13, 42, 3, mix(c[4], c[3], .35)); n = width(name)
    write(a, name, 23 - n // 2, 2, INK)
    # hood and screen
    a.rect(4, 17, 38, 30, f[1]); a.rect(4, 17, 2, 30, f[2]); a.rect(40, 17, 2, 30, mix(f[1], INK, .3)); a.rect(7, 18, 32, 28, INK); a.rect(8, 19, 30, 26, '#2A2238'); a.blit(screen(0), 9, 21)
    # controls
    a.rect(1, 48, 44, 12, f[0]); a.rect(1, 48, 44, 1, f[2]); a.rect(1, 57, 44, 3, f[1])
    a.rect(11, 47, 2, 7, INK); ball(a, 12, 45, 2, CORALD, CORAL, '#FF9A70', None); a.rect(8, 54, 9, 2, INK)
    for x, y, col in ((26, 52, Y), (32, 50, CYAN), (38, 52, LIME)): a.rect(x - 2, y - 1, 5, 4, INK); a.rect(x - 1, y - 1, 3, 2, col); a.px(x - 1, y - 1, '#FFFFFF')
    # front with its stripes and the coin door
    a.rect(4, 61, 38, 28, f[0]); a.rect(4, 61, 38, 2, mix(f[1], INK, .25)); a.rect(4, 61, 1, 28, f[2])
    for y in range(63, 89):
        for x in range(4, 42):
            d = (x + (y - 63)) % 40
            if 8 <= d < 14: a.px(x, y, f[3])
            elif 16 <= d < 18: a.px(x, y, f[3])
    a.rect(14, 67, 18, 18, INK); a.rect(15, 68, 16, 16, '#4C4466'); a.rect(15, 68, 16, 1, '#7A7390')
    for x in (17, 25): a.rect(x, 71, 4, 6, INK); a.rect(x + 1, 72, 2, 4, CORAL); a.px(x + 1, 72, '#FFC9A8')
    a.rect(19, 80, 8, 2, INK); a.rect(4, 89, 38, 1, f[1]); return a


CABINETS = {
    'Bicho': ('BICHO', ['#2E9E96', '#237F7B', '#54BDB0', '#FFE08A', '#C8E86B'], screen_bicho),
    'Comet': ('ASTRO', ['#3D4FA8', '#2F3D87', '#6B7FD8', '#FF6FA8', '#FFC02E'], screen_comet),
    'Toast': ('TOSTA', ['#E95F30', '#B93F22', '#FF9A70', '#FFF6DF', '#FFE3A0'], screen_toast),
}


def plush(face, light, dark, blink=False):
    """The critter again, but with stuffing: smaller and stitched."""
    r = ["......g.g.......", ".......g........", "....OOOOOOOO....", "...OLLFFFFFFO...", "..OLLFFFFFFFFO..", ".OLFFFFFFFFFFDO.", ".OFFWWWFFWWWFDO.", "OLFFWOWFFWOWFFDO", "OFFFWWWFFWWWFFDO", "OFFFFFFOOFFFFFDO", "OFFPFFFFFFFPFFDO", "OFFFFFFFFFFFFDDO", ".ODDFFFFFFFDDDO.", "..OOOOOOOOOOOO.."]
    return sprite(r, {'O': INK, 'L': light, 'F': face, 'D': dark, 'W': '#FFFFFF', 'P': '#FF9A9A', 'g': '#54B04A'})


def plush_star():
    a = Art(20, 19)
    for y in range(19):
        for x in range(20):
            an = math.atan2(y - 9.5, x - 9.5); d = math.hypot(x - 9.5, y - 9.5); rr = 6.6 + 2.6 * math.cos(5 * (an + math.pi / 2))
            if d < rr: a.px(x, y, Y if x + y < 22 else YD)
    a.outline(INK); a.rect(7, 8, 1, 3, INK); a.rect(12, 8, 1, 3, INK); a.rect(9, 11, 2, 1, INK); a.px(6, 11, CORAL); a.px(13, 11, CORAL); a.rect(8, 4, 2, 1, YL); return cropped(a)


PLUSH = [plush('#2E9E96', '#54BDB0', '#1F746F'), plush('#F7A6B8', '#FFD0DA', '#D67C94'), plush('#A98BFF', '#C9B6FF', '#7E62D0'), plush('#FFC02E', '#FFE08A', '#D98A12')]


def claw_machine(k=0):
    a = Art(64, 98); c = shaded([PINK, '#D44C86', '#FF9FC4', CREAM], k); a.rect(1, 0, 62, 97, INK)
    a.rect(2, 1, 60, 13, Y); a.rect(2, 1, 60, 2, YL); a.rect(2, 11, 60, 3, YD); write(a, 'GANCHO', 32 - width('GANCHO') // 2, 1, INK)
    # the glass case with its lights
    a.rect(2, 15, 60, 47, c[0]); a.rect(2, 15, 1, 47, c[2]); a.rect(5, 15, 54, 45, INK); a.rect(6, 16, 52, 43, '#5C4FA0'); a.rect(6, 16, 52, 3, '#C9C3D4'); a.rect(6, 19, 52, 1, INK)
    for y in range(20, 40):
        for x in range(6, 58):
            if (40 - y) / 24 > BAYER[y % 4, x % 4]: a.px(x, y, '#7466BC')
    r = random.Random(12)
    for x, y, i in ((4, 39, 2), (18, 37, 1), (33, 38, 3), (45, 40, 0), (10, 45, 0), (26, 45, 2), (40, 46, 1)):
        m = Art(52, 43); m.blit(PLUSH[i], x - 6, y - 16); o = m; a.blit(o, 6, 16)
    a.rect(5, 59, 54, 2, INK)
    for y in range(20, 59):
        for x0, n in ((8, 4), (16, 2)):
            for q in range(n):
                x = 6 + x0 + q + (58 - y) // 2
                if 6 <= x < 58: p = a.a[y, x]; a.a[y, x, :3] = (p[:3] * .78 + np.array([255, 255, 255]) * .22).astype(np.uint8)
    # panel, chute and body
    a.rect(0, 61, 64, 11, INK); a.rect(1, 62, 62, 9, c[0]); a.rect(1, 62, 62, 1, c[2]); a.rect(1, 69, 62, 2, c[1]); a.rect(14, 60, 2, 6, INK); ball(a, 15, 59, 2, CORALD, CORAL, '#FF9A70'); a.rect(11, 66, 9, 2, INK)
    for x, col in ((30, LIME), (38, CYAN)): a.rect(x - 1, 64, 6, 4, INK); a.rect(x, 64, 4, 3, col); a.px(x, 64, '#FFFFFF')
    a.rect(48, 64, 9, 4, INK); a.rect(50, 65, 5, 1, CORAL)
    a.rect(2, 72, 60, 22, c[0]); a.rect(2, 72, 1, 22, c[2]); a.rect(2, 72, 60, 2, mix(c[1], INK, .3)); a.rect(34, 76, 22, 15, INK); a.rect(35, 77, 20, 13, '#2A2238'); a.rect(35, 77, 20, 5, '#C9C3D4'); a.rect(35, 81, 20, 1, '#8D86A0')
    for x, y, b in ((12, 80, 1), (24, 88, 0), (20, 78, 0), (9, 89, 0), (28, 80, 1)): star(a, x, y, c[3], c[2], b)
    a.rect(2, 93, 60, 1, c[1]); a.rect(4, 94, 56, 4, INK); return a


def claw(length, closed, prize=None):
    """The claw and its cable; the case shows it through the glass."""
    a = Art(18, length + (24 if prize is not None else 10)); a.rect(5, 0, 8, 3, INK); a.rect(6, 1, 6, 1, '#C9C3D4')
    for y in range(3, length): a.px(8, y, INK); a.px(9, y, '#8D86A0')
    y = length; a.rect(6, y, 6, 3, INK); a.rect(7, y, 4, 2, '#C9C3D4')
    if closed:
        for x, s in ((5, -1), (12, 1)): a.rect(x, y + 2, 1, 4, INK); a.px(x - s, y + 6, INK); a.px(x - 2 * s, y + 7, INK)
    else:
        for x, s in ((5, -1), (12, 1)): a.px(x, y + 2, INK); a.px(x + s, y + 3, INK); a.rect(x + 2 * s, y + 4, 1, 3, INK); a.px(x + s, y + 7, INK)
    if prize is not None: a.blit(PLUSH[prize], 1, y + 5)
    return a


def pinball(k=0):
    """From the front: scores, table, plunger and four thin legs."""
    a = Art(54, 70); c = shaded(['#8E4FB0', '#6E3A8E', '#B67ED6'], k)
    a.rect(3, 0, 48, 27, INK); a.rect(4, 1, 46, 25, c[0]); a.rect(4, 1, 46, 1, c[2]); a.rect(6, 3, 42, 21, INK); i = Art(40, 19, '#2B2A5E')
    for x, y in ((3, 3), (10, 14), (30, 5), (36, 13), (22, 3), (5, 10)): i.px(x, y, CREAM)
    disc(i, 20, 21, 12, '#B94F78'); disc(i, 19, 20, 9, '#E76F5E'); i.blit(PLUSH[0], 12, 5); i.rect(1, 1, 17, 7, INK); write_tiny(i, '0720', 2, 2, Y); a.blit(i, 7, 4)
    # the table goes away from us
    for y in range(17):
        n = 21 + y // 5; a.rect(27 - n - 1, 27 + y, n * 2 + 2, 1, INK); a.rect(27 - n, 27 + y, n * 2, 1, '#C9C3D4' if y < 16 else c[2]); a.rect(27 - n + 2, 27 + y, n * 2 - 4, 1, '#2E9E96' if y > 1 else INK)
    for x, y, col in ((18, 31, CORAL), (30, 30, Y), (36, 34, PINK), (24, 35, CYAN)): disc(a, x, y, 2, INK, .7); a.rect(x - 1, y - 1, 3, 2, col); a.px(x - 1, y - 1, '#FFFFFF')
    a.rect(16, 39, 8, 1, CREAM); a.rect(30, 39, 8, 1, CREAM); a.px(27, 37, '#FFFFFF')
    a.rect(1, 44, 52, 12, INK); a.rect(2, 45, 50, 10, c[0]); a.rect(2, 45, 50, 2, '#C9C3D4'); a.rect(2, 53, 50, 2, c[1]); a.rect(21, 48, 12, 6, INK); a.rect(22, 49, 10, 4, '#4C4466'); a.rect(25, 50, 1, 2, CORAL); a.rect(29, 50, 1, 2, CORAL)
    ball(a, 45, 50, 2, '#6E6789', '#C9C3D4', '#FFFFFF'); a.rect(5, 48, 3, 3, INK); a.px(6, 49, Y)
    for x in (3, 46): a.rect(x, 56, 5, 13, INK); a.rect(x + 1, 56, 2, 12, '#C9C3D4'); a.rect(x - 1, 68, 7, 2, INK)
    for x in (11, 40): a.rect(x, 56, 3, 9, INK); a.rect(x + 1, 56, 1, 8, '#6E6789')
    return a


def hockey(k=0):
    """An air hockey table with a game half played."""
    a = Art(118, 46); c = shaded(['#3D6FB5', '#2C5490', '#6B9BE0', CREAM, '#E3D3AE'], k)
    for y in range(18):
        n = 48 + y * 10 // 17; a.rect(59 - n - 1, y, n * 2 + 2, 1, INK)
        if 0 < y < 17: a.rect(59 - n, y, n * 2, 1, c[2]); a.rect(59 - n + 4, y, n * 2 - 8, 1, INK if y in (1, 2) else c[3])
    for y in range(3, 16): a.rect(58, y, 2, 1, CORAL)
    for y in range(3, 16):
        for x in range(12, 106):
            d = math.hypot((x - 59) / 13, (y - 9.5) / 5)
            if .8 < d < 1.05: a.px(x, y, CORAL)
            if x % 6 == 0 and y % 3 == 0 and a.a[y, x, 0] > 230: a.px(x, y, c[4])
    for x, y, col, d in ((30, 9, CORAL, CORALD), (88, 6, '#2E9E96', '#1F746F')): disc(a, x, y + 1, 5, INK, .6); disc(a, x, y, 4, d, .6); disc(a, x, y - 2, 2, INK, .8); a.rect(x - 1, y - 4, 3, 3, col)
    disc(a, 48, 12, 2, INK, .7); a.rect(47, 11, 3, 1, Y)
    a.rect(0, 17, 118, 15, INK); a.rect(1, 18, 116, 13, c[0]); a.rect(1, 18, 116, 2, c[2]); a.rect(1, 28, 116, 3, c[1])
    for x in range(8, 112, 12): a.rect(x, 23, 4, 3, INK); a.rect(x + 1, 24, 2, 1, (Y, PINK, CYAN)[x // 12 % 3])
    for x in (8, 98): a.rect(x, 32, 12, 13, INK); a.rect(x + 1, 32, 10, 12, c[1]); a.rect(x + 1, 32, 3, 12, c[0])
    return a


def stool():
    a = Art(24, 32); a.rect(1, 0, 22, 8, INK); a.rect(0, 2, 24, 4, INK); a.rect(2, 1, 20, 6, CORAL); a.rect(1, 3, 22, 2, CORAL); a.rect(3, 1, 18, 1, '#FF9A70'); a.rect(2, 5, 20, 2, CORALD); a.rect(10, 8, 4, 20, INK); a.rect(11, 8, 1, 19, '#C9C3D4'); a.rect(4, 18, 16, 3, INK); a.rect(5, 19, 14, 1, '#8D86A0'); a.rect(3, 28, 18, 4, INK); a.rect(4, 29, 16, 1, '#8D86A0'); return a


def stage(w, k=0):
    """The platform of the television: chequered edge and room for the bulbs."""
    a = Art(w, 18); top = shaded(['#4C4466', '#5E557C', '#3A3352'], k); a.rect(1, 0, w - 2, 18, INK); a.rect(0, 1, w, 16, INK); a.rect(2, 1, w - 4, 7, top[0]); a.rect(2, 1, w - 4, 1, top[2]); a.rect(1, 7, w - 2, 1, top[1])
    for x in range(6, w - 12, 18): a.rect(x, 3, 7, 1, top[1])
    a.rect(1, 8, w - 2, 1, '#C9C3D4'); a.rect(1, 9, w - 2, 7, shaded(['#8E4FB0'], k)[0]); a.rect(1, 15, w - 2, 1, shaded(['#6E3A8E'], k)[0]); return a


def bulbs(f, k=0):
    """A chase of light bulbs, three to a turn."""
    a = Art(24, 5)
    for i in range(3):
        x = i * 8 + 2; on = i == f; a.rect(x, 0, 5, 5, INK); a.rect(x + 1, 1, 3, 3, '#FFF6DF' if on else YD); a.px(x + 1, 1, '#FFFFFF' if on else Y)
        if on: a.rect(x + 1, 3, 3, 1, Y)
    return a


def disco(f):
    a = Art(23, 40); a.rect(11, 0, 1, 18, INK); ball(a, 11, 28, 10, '#6E6789', '#A9A3B8', '#C9C3D4')
    for y in range(-10, 11, 4): a.rect(11 - int(math.sqrt(max(0, 100 - y * y))), 28 + y, 2 * int(math.sqrt(max(0, 100 - y * y))) + 1, 1, '#5A4F6E')
    for q in (-7, -3, 1, 5):
        for y in range(-9, 10):
            x = int(q * math.sqrt(max(0, 1 - (y / 10.5) ** 2)) * 1.25 + f)
            if x * x + y * y < 96: a.px(11 + x, 28 + y, '#5A4F6E')
    for x, y, c in (((5, 24, PINK), (14, 31, CYAN), (9, 34, Y), (15, 22, '#FFFFFF')), ((8, 22, CYAN), (4, 30, Y), (16, 27, PINK), (12, 35, '#FFFFFF')))[f]: a.rect(x, y, 2, 2, c)
    x, y = ((15, 21), (7, 21))[f]; a.rect(x - 2, y, 6, 1, '#FFFFFF'); a.rect(x, y - 2, 1, 6, '#FFFFFF'); return a


# ---------------------------------------------------------------- on the floor
def soda():
    a = Art(16, 24); a.rect(9, 0, 2, 7, INK); a.rect(10, 0, 3, 2, INK); a.rect(10, 1, 1, 6, CORAL); a.rect(2, 5, 12, 3, INK); a.rect(3, 6, 10, 1, '#FFFFFF')
    for y in range(15): e = y // 5; a.rect(3 + e, 8 + y, 10 - e * 2, 1, INK); a.rect(4 + e, 8 + y, 8 - e * 2, 1, CORAL if (y // 4) % 2 else CREAM)
    a.rect(6, 22, 5, 1, INK); return a


def tickets():
    """A strip of tickets that nobody has rolled up."""
    a = Art(54, 14)
    for i in range(7):
        x = i * 7 + 1; y = 4 + int(3 * math.sin(i * 1.2)); a.rect(x, y, 8, 6, INK); a.rect(x + 1, y + 1, 7, 4, '#FFB347' if i % 2 else '#FFD06B'); a.rect(x + 3, y + 2, 3, 2, CORAL if i % 2 else CORALD)
    a.rect(50, 5, 2, 4, INK); return a


def coins():
    a = Art(24, 9)
    for x, y in ((4, 6), (11, 5), (18, 6), (8, 3), (14, 2)): disc(a, x, y, 3, INK, .6); a.rect(x - 2, y - 1, 5, 2, Y); a.rect(x - 1, y - 1, 2, 1, YL); a.rect(x - 1, y + 1, 3, 1, YD)
    return a


# ---------------------------------------------------------------- the counter
def edge(L):
    """The end of the carpet and the lit front of the counter."""
    a = Art(TILE_W, 32); a.a[8:] = back(L['case']).a[:24]; m = L['metal']; n = L['neon']
    a.rect(0, 7, TILE_W, 1, INK); a.rect(0, 8, TILE_W, 2, m[2]); a.rect(0, 10, TILE_W, 1, m[1]); a.rect(0, 11, TILE_W, 1, INK)
    cream, black = shaded([CREAM], L['dark'])[0], '#2A2238'
    for x in range(TILE_W):
        for y in range(8): a.px(x, 12 + y, cream if ((x // 4) + (y // 4)) % 2 else black)
    a.rect(0, 20, TILE_W, 1, INK); a.rect(0, 21, TILE_W, 1, mix(PINK, '#FFFFFF', .6)); a.rect(0, 22, TILE_W, 1, PINK); a.rect(0, 23, TILE_W, 1, INK)
    for y in range(24, 32):
        for x in range(TILE_W):
            if (32 - y) / 10 * n > BAYER[y % 4, x % 4]: a.px(x, y, mix(L['case'][0], PINK, .3 * n))
    return a


TILE_W = 256


def back(c):
    """The pegboard where the prizes hang."""
    a = Tile(TILE_W, 64, c[0])
    for y in range(4, 64, 8):
        for x in range(4, TILE_W, 8): a.rect(x, y, 2, 2, c[2]); a.px(x + 1, y + 1, c[3])
    for x in range(0, TILE_W, 64): a.rect(x, 0, 1, 64, c[2]); a.rect(x + 1, 0, 1, 64, c[3])
    return a


def post(L):
    m = L; a = Art(8, 32); a.rect(0, 0, 6, 32, m[0]); a.rect(0, 0, 1, 32, m[2]); a.rect(4, 0, 1, 32, m[1]); a.rect(5, 0, 1, 32, INK)
    for y in range(3, 32, 8): a.rect(2, y, 2, 4, INK)
    for y in range(32):
        for x in (6, 7): a.a[y, x] = (*hx(INK), 90 if x == 6 else 45)
    return a


def shelf(k, n):
    """A glass shelf with a strip of light and the price of each prize."""
    a = Art(TILE_W, 10); g = shaded(['#BFF3F0', '#7FD6D8', '#E9FFFD', '#3E8F9C'], k); a.rect(0, 0, TILE_W, 10, INK); a.rect(0, 0, TILE_W, 1, g[2]); a.rect(0, 1, TILE_W, 3, g[1]); a.rect(0, 1, TILE_W, 1, g[0])
    for x in range(0, TILE_W, 32): a.rect(x + 6, 2, 10, 1, g[2]); a.rect(x + 20, 2, 4, 1, g[0])
    a.rect(0, 4, TILE_W, 1, INK); a.rect(0, 5, TILE_W, 4, '#4C4466'); a.rect(0, 8, TILE_W, 1, mix(CYAN, '#FFFFFF', .3 + .4 * n))
    for i, (x, t) in enumerate(((22, '50'), (86, '120'), (150, '75'), (214, '300'))):
        w = len(t) * 4 + 3; a.rect(x, 3, w + 2, 7, INK); a.rect(x + 1, 3, w, 6, (Y, PINK, LIME, CORAL)[i]); write_tiny(a, t, x + 2, 4, INK); a.rect(x + 1, 3, w, 1, mix((Y, PINK, LIME, CORAL)[i], '#FFFFFF', .5))
    return a


def capsules():
    """Capsules with something inside, in a heap."""
    a = Art(40, 26)
    for x, y, c in ((7, 19, CORAL), (19, 19, CYAN), (31, 19, Y), (13, 9, LIME), (25, 9, PINK)):
        disc(a, x, y, 6, INK); disc(a, x, y, 5, '#D8F4FA')
        for yy in range(1, 6):
            for xx in range(-5, 6):
                if xx * xx + yy * yy <= 25.5: a.px(x + xx, y + yy, c)
        a.rect(x - 5, y, 11, 1, INK); a.rect(x - 3, y - 3, 2, 1, '#FFFFFF'); a.rect(x - 1, y - 2, 3, 2, mix(c, INK, .2))
    return a


def gumballs():
    a = Art(26, 40); ball(a, 12, 13, 11, '#9CCBDC', '#C6E8F0', '#E6F8FB'); r = random.Random(2)
    for _ in range(38):
        x, y = r.randrange(3, 21), r.randrange(10, 23)
        if (x - 12) ** 2 + (y - 13) ** 2 < 86: c = r.choice([CORAL, Y, CYAN, PINK, LIME]); a.rect(x, y, 2, 2, c); a.px(x, y, mix(c, '#FFFFFF', .5))
    a.rect(8, 6, 3, 1, '#FFFFFF'); a.rect(7, 0, 11, 4, INK); a.rect(8, 1, 9, 2, CORAL); a.rect(4, 24, 17, 14, INK); a.rect(5, 25, 15, 12, CORAL); a.rect(5, 25, 15, 1, '#FF9A70'); a.rect(17, 26, 3, 11, CORALD); a.rect(9, 28, 6, 6, INK); a.rect(10, 29, 4, 2, '#C9C3D4'); a.rect(10, 32, 4, 1, YL); a.rect(2, 37, 21, 3, INK); a.rect(3, 38, 19, 1, '#8D86A0'); return a


def yoyo():
    a = Art(20, 22); ball(a, 9, 12, 8, CORALD, CORAL, '#FF9A70'); disc(a, 9, 12, 4, CREAM); star(a, 9, 12, CORAL, Y, 1); a.rect(16, 2, 1, 10, INK); a.rect(15, 0, 4, 3, INK); a.px(16, 1, CREAM); return a


def duck():
    return sprite([
        ".......OOOOO......", "......OLYYYYO.....", ".....OLYYYYYYO....", ".....OYYYOYYYOOO..", ".....OYYYOYYYRRRO.", ".....OYYYYYYYRROO.", "......OYYYYYYOO...", "OO....OOYYYYO.....", "OYOOOOOYYYYYYO....",
        "OYYYYYYYYYYYYYO...", "OYLYYDDDDYYYYYO...", "OYYLYYYYDYYYYYO...", ".OYYYYDDYYYYYDO...", ".OYYYYYYYYYYDDO...", "..OODDDDDDDDOO....", "....OOOOOOOO......"], {'O': INK, 'Y': Y, 'L': YL, 'D': YD, 'R': CORAL})


def spring():
    """A coloured spring that comes down the stairs."""
    a = Art(28, 24); cols = [CORAL, Y, LIME, CYAN, VIOLET, PINK]
    for t in range(0, 181, 2):
        an = math.radians(t); c = cols[min(5, t // 31)]
        for r in range(6, 12): a.px(13.5 - r * 1.1 * math.cos(an), 22 - r * 1.75 * math.sin(an), c if (t // 6) % 2 else mix(c, INK, .3))
    return a.outline(INK)


def keyring():
    a = Art(40, 30); a.rect(2, 0, 36, 4, INK); a.rect(3, 1, 34, 2, '#C9C3D4')
    for x, c, kind in ((7, CORAL, 0), (19, CYAN, 1), (31, LIME, 2)):
        a.rect(x, 4, 1, 6, INK); a.rect(x - 2, 9, 5, 4, INK); a.rect(x - 1, 10, 3, 2, '#C9C3D4')
        if kind == 0: disc(a, x, 18, 5, INK); disc(a, x, 18, 4, c); a.rect(x - 2, 16, 2, 1, '#FFFFFF')
        elif kind == 1: a.rect(x - 4, 13, 9, 11, INK); a.rect(x - 3, 14, 7, 9, c); a.rect(x - 2, 15, 5, 4, INK)
        else:
            for q in range(6): a.rect(x - q, 13 + q, q * 2 + 1, 1, INK if q == 5 else c); a.px(x - q - 1, 13 + q, INK); a.px(x + q + 1, 13 + q, INK)
    a.rect(4, 28, 32, 2, INK); return cropped(a)


def token_cup():
    """A cup of tokens for whoever still has a wish."""
    a = Art(24, 27)
    for x, y in ((7, 6), (13, 4), (17, 7), (10, 8)): disc(a, x, y, 4, INK); disc(a, x, y, 3, Y); a.rect(x - 1, y - 1, 2, 2, YD); a.px(x - 2, y - 2, YL)
    a.rect(1, 9, 22, 4, INK); a.rect(2, 10, 20, 2, CREAM)
    for y in range(13): e = y // 4; a.rect(2 + e, 13 + y, 20 - e * 2, 1, INK); a.rect(3 + e, 13 + y, 18 - e * 2, 1, VIOLET if y < 11 else '#7E62D0')
    star(a, 12, 18, Y, YL, 1); a.rect(6, 26, 12, 1, INK); return a


def toy_box(c, d, l, draw):
    """A box with a window."""
    a = Art(24, 34); box(a, 0, 0, 24, 34, c, l, d); a.rect(3, 9, 18, 18, INK); i = Art(16, 16, '#D8F4FA'); draw(i); a.blit(i, 4, 10); a.rect(4, 3, 16, 4, CREAM); a.rect(6, 4, 12, 1, d); a.rect(5, 29, 9, 2, CREAM); a.rect(17, 29, 3, 2, Y); return a


def arrow():
    """A neon arrow towards the good things."""
    a = Art(34, 22)
    for x in range(4, 22): a.px(x, 8, '#FFFFFF'); a.px(x, 13, '#FFFFFF')
    for q in range(8): a.px(22 + q, 3 + q, '#FFFFFF'); a.px(22 + q, 18 - q, '#FFFFFF')
    a.rect(22, 3, 1, 5, '#FFFFFF'); a.rect(22, 13, 1, 6, '#FFFFFF'); a.rect(4, 8, 1, 6, '#FFFFFF')
    for x in range(8, 24, 5): a.rect(x, 10, 2, 2, YL)
    return halo(a, Y)


def neon_star():
    a = Art(26, 26); pts = [(13 + 9 * math.sin(i * math.pi * 4 / 5), 13 - 9 * math.cos(i * math.pi * 4 / 5)) for i in range(5)]
    for i in range(5):
        (x0, y0), (x1, y1) = pts[i], pts[(i + 1) % 5]
        for q in range(40): a.px(round(x0 + (x1 - x0) * q / 39), round(y0 + (y1 - y0) * q / 39), '#FFFFFF')
    return halo(a, PINK)


def bulb():
    """A bare bulb with its shade."""
    a = Art(17, 17); a.rect(7, 0, 3, 3, INK); a.rect(8, 0, 1, 3, '#8D86A0')
    for y in range(6): a.rect(8 - 2 - y, 3 + y, 5 + 2 * y, 1, INK); a.rect(8 - 1 - y, 3 + y, 3 + 2 * y, 1, PINK if y else '#FF9FC4')
    a.rect(0, 9, 17, 2, INK); a.rect(5, 11, 7, 5, INK); a.rect(6, 10, 5, 5, YL); a.rect(7, 11, 2, 2, '#FFFFFF'); return a


def sign():
    """A light box: dark letters on a lit panel."""
    a = Art(TILE_W, 17, '#FFE9A8'); a.rect(0, 0, TILE_W, 2, '#FFF8DC'); a.rect(0, 14, TILE_W, 3, '#FFC76B'); a.rect(0, 13, TILE_W, 1, '#FFD98A')
    for x in range(0, TILE_W, 8): a.px(x + 2, 15, CORAL); a.px(x + 6, 15, CORAL); a.px(x + 4, 1, '#FFC76B')
    return a


def podium():
    a = Art(98, 26); a.rect(0, 0, 98, 26, INK); a.rect(1, 1, 96, 6, '#5E557C'); a.rect(1, 1, 96, 1, '#8D86A0'); a.rect(1, 8, 96, 17, '#8E4FB0'); a.rect(1, 8, 96, 1, '#B67ED6'); a.rect(1, 23, 96, 2, '#6E3A8E')
    for x in range(6, 94, 10): a.rect(x, 11, 5, 5, INK); a.rect(x + 1, 12, 3, 3, Y if (x // 10) % 2 else '#FFF6DF'); a.px(x + 1, 12, '#FFFFFF')
    a.rect(0, 7, 98, 1, INK)
    for x in range(4, 96, 15): star(a, x + 3, 20, PINK, '#B67ED6', 0)
    return a


def awning():
    """Bulbs over two stripes; repeats sideways."""
    a = Art(24, 23); a.rect(0, 0, 24, 6, INK); a.rect(0, 1, 24, 4, '#4C4466')
    for x in (3, 15): a.rect(x, 1, 6, 5, INK); a.rect(x + 1, 1, 4, 4, YL); a.rect(x + 1, 1, 2, 2, '#FFFFFF')
    for x in range(24): k = x // 12; c = (('#8E4FB0', '#B67ED6', '#6E3A8E'), (Y, YL, YD))[k]; m = x % 12; d = int(5 - abs(m - 5.5) // 2.2); a.rect(x, 6, 1, 10, c[0]); a.rect(x, 6, 1, 1, c[1]); a.rect(x, 15, 1, d + 1, c[2]); a.px(x, 16 + d, INK)
    return a


def front():
    """The panel of the ticket booth."""
    a = Art(64, 80, '#6E3A8E'); a.rect(0, 0, 64, 1, '#B67ED6')
    for y in range(80):
        for x in range(64):
            if abs((x % 32) - 16) + abs((y % 32) - 16) > 18: a.px(x, y, '#633482')
    for x, y in ((0, 0), (32, 0), (0, 32), (32, 32), (0, 64), (32, 64)): a.rect(x, y, 1, 1, '#B67ED6')
    a.rect(0, 74, 64, 6, '#4A2560'); a.rect(0, 74, 64, 1, PINK); return a


def boards():
    """The Mac's sidebar: a tall cabinet seen from its side."""
    a = Art(126, 256, '#3A2F66'); c = ['#3A2F66', '#33295C', '#4A3E7E', '#2A2150']
    for y in range(256):
        for x in range(126):
            d = abs((x % 32) - 16) + abs((y % 32) - 16)
            if d > 17: a.px(x, y, c[1])
    a.rect(0, 0, 3, 256, c[3]); a.rect(3, 0, 1, 256, mix(PINK, '#FFFFFF', .35)); a.rect(4, 0, 1, 256, mix(PINK, c[0], .4)); a.rect(121, 0, 1, 256, mix(CYAN, c[0], .4)); a.rect(122, 0, 1, 256, mix(CYAN, '#FFFFFF', .35)); a.rect(123, 0, 3, 256, c[3]); a.rect(125, 0, 1, 256, INK)
    return a


def drawings():
    for t, name in HOURS.items():
        L = LOOKS[t]
        yield f'ArcadeWall{name}', wall(L['wall']); yield f'ArcadeRail{name}', rail(L); yield f'ArcadePanel{name}', panel(L); yield f'ArcadeCarpet{name}', carpet(L['carpet'], L['dark'])
        yield f'ArcadeWindow{name}', shopfront(t); yield f'ArcadeEdge{name}', edge(L); yield f'ArcadeBack{name}', back(L['case'])
    for name, t in (('', 'dia'), ('Night', 'noche')):
        L = LOOKS[t]; k = L['dark'] * .8
        yield f'ArcadePost{name}', post(L['metal']); yield f'ArcadeShelf{name}', shelf(k * .6, L['neon'])
        for size, w in (('Small', 188), ('Medium', 212), ('Large', 252)): yield f'ArcadeStage{size}{name}', stage(w, k)
        for key, (title, cols, screen) in CABINETS.items(): yield f'Arcade{key}{name}', cabinet(title, cols, screen, k)
        yield f'ArcadeClawCase{name}', claw_machine(k); yield f'ArcadePinball{name}', pinball(k); yield f'ArcadeHockey{name}', hockey(k)
    for key, (_, _, screen) in CABINETS.items():
        for f in range(3): yield f'ArcadeScreen{key}{f + 1}', screen(f)
    yield 'ArcadeSignOn', neon_sign(2); yield 'ArcadeSignHalf', neon_sign(1); yield 'ArcadeSignOff', neon_sign(0)
    for i in range(3): yield f'ArcadeBulbs{i + 1}', bulbs(i)
    for i in range(2): yield f'ArcadeBall{i + 1}', disco(i)
    yield 'ArcadeClaw1', claw(4, False); yield 'ArcadeClaw2', claw(10, False); yield 'ArcadeClaw3', claw(16, False); yield 'ArcadeClaw4', claw(16, True, 1); yield 'ArcadeClaw5', claw(10, True, 1); yield 'ArcadeClaw6', claw(4, True, 1)
    yield 'ArcadeStool', stool(); yield 'ArcadeSoda', soda(); yield 'ArcadeTickets', tickets(); yield 'ArcadeCoins', coins()
    yield 'ArcadeShade', veil(8, 9, '#160F30', lambda k: .4 * (1 - k) ** 1.2); yield 'ArcadeLight', veil(8, 22, CYAN, lambda k: .34 * (1 - k) ** 1.4)
    for i, p in enumerate(PLUSH): yield f'ArcadePlush{i + 1}', p
    yield 'ArcadePlushStar', plush_star(); yield 'ArcadeCapsules', capsules(); yield 'ArcadeGumballs', gumballs(); yield 'ArcadeYoyo', yoyo(); yield 'ArcadeDuck', duck(); yield 'ArcadeSpring', spring(); yield 'ArcadeKeyring', keyring(); yield 'ArcadeTokens', token_cup()
    yield 'ArcadeBox1', toy_box(CORAL, CORALD, '#FF9A70', lambda i: i.blit(PLUSH[2], 0, 2)); yield 'ArcadeBox2', toy_box('#2E9E96', '#1F746F', '#54BDB0', lambda i: (disc(i, 8, 9, 5, CORAL), i.rect(3, 8, 11, 2, CREAM), i.rect(6, 5, 2, 1, '#FFFFFF')))
    yield 'ArcadeArrow', arrow(); yield 'ArcadeNeonStar', neon_star(); yield 'ArcadeBulb', bulb(); yield 'ArcadeLightbox', sign(); yield 'ArcadePodium', podium(); yield 'ArcadeAwning', awning(); yield 'ArcadeFront', front(); yield 'ArcadeBoards', boards()
