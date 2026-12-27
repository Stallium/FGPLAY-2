"""What every outfit starts from.

An outfit does not know the poses: it dresses the pieces the poses are made
of (actors.py), so a new one appears in all of them at once. The hero is a
body and a head, each drawn from the back, the front or the side, and the
critter is a ball that stretches; every piece of clothing is placed from
their corner.
"""
from art import *

INKY = np.array(hx(INK))


class Outfit:
    """The usual clothes. An outfit changes what it needs."""
    name = 'Classic'
    # ---- the hero
    clothes = {}      # colours of the body, by the letters of HP
    hair = {}         # the same for the head
    bare = False      # without the cap
    skinny = False    # short sleeves
    glove = None      # (light, dark) over the hands
    fringe = None     # another front of the bare head
    neck = False      # what it carries goes round the neck, in front of the chin
    arms_over = False # raised arms pass in front of what is on the head

    def behind(s, a, x, y, view): "Further than the body, seen from this side."
    def cloth(s, a, view): "On the body itself, before its arms move: 32 wide."
    def load(s, a, x, y, view): "Nearer than the body and the hair."
    def hat(s, a, x, y, view): "On the head; row 0 is the top of the cap."
    # ---- the critter
    leaf = (0, 0)     # how far the hat takes the leaf
    lift = 0          # what it sits on

    def under(s, a, c, y, w, h, back): "Further than the ball."
    def coat(s, a, c, y, w, h, back): "On the ball, before its face."
    def over(s, a, c, y, w, h, back): "Nearer than the ball and the leaf."


# ---------------------------------------------------------------- tools
def dye(a, x, y, w, h, c):
    """Paints only where there is already cloth: neither ink nor air."""
    for yy in range(max(0, y), min(a.h, y + h)):
        for xx in range(max(0, x), min(a.w, x + w)):
            if a.a[yy, xx, 3] and (a.a[yy, xx, :3] != INKY).any(): a.a[yy, xx] = (*hx(c), 255)


def dots(a, cells, c):
    for x, y in cells: dye(a, x, y, 1, 1, c)


def inked(a, x, y, w, h, draw):
    """A loose piece with its own outline: draws on a clean sheet and stamps it."""
    o = Art(w, h); draw(o); a.blit(o.outline(INK), x, y); return o


def grid(a, x, y, rows, pal, flip=False): a.blit(sprite(rows, {'O': INK, **pal}, flip), x, y)


def tube(a, points, light, base, dark, stripes=None, foot=None):
    """Something soft and long: `points` are x, y and radius along it. The
    stripes are pairs of a colour and how much of the length it takes, and
    nothing hangs below `foot`."""
    o = Art(a.w, a.h); path = []
    for (x0, y0, r0), (x1, y1, r1) in zip(points, points[1:]):
        n = max(1, int(max(abs(x1 - x0), abs(y1 - y0)) * 2))
        path += [(x0 + (x1 - x0) * i / n, y0 + (y1 - y0) * i / n, r0 + (r1 - r0) * i / n) for i in range(n)]
    path.append(points[-1]); total = len(path); top = int(min(cy - r for _, cy, r in path)) - 1; bottom = int(max(cy + r for _, cy, r in path)) + 1
    for y in range(max(0, top), min(a.h, bottom + 1 if foot is None else foot + 1)):
        for x in range(a.w):
            # The nearest part of it, seen from its own thickness.
            k, i = min((((x - cx) ** 2 + (y - cy) ** 2 + min(1, r - 2) * r * .2) ** .5 / r, i) if r > 2 else (((x - cx) ** 2 + (y - cy) ** 2) ** .5 / (r + .15), i) for i, (cx, cy, r) in enumerate(path))
            if k > 1: continue
            cx, cy, r = path[i]; color = base; at = i / total
            for c, n in stripes or ():
                if at < n: color = c; break
                at -= n
            d = ((x - cx) * .8 + (y - cy) * .6) / r; o.px(x, y, mix(color, light, .5) if d < -.42 else mix(color, dark, .75) if d > .45 else color)
    a.blit(o.outline(INK), 0, 0)


def puff(a, cx, cy, r, light, base, dark):
    """A ball of wool or fur."""
    o = Art(a.w, a.h)
    for y in range(-r - 1, r + 2):
        for x in range(-r - 1, r + 2):
            if x * x + y * y <= r * r + r * .6: o.px(cx + x, cy + y, light if x + y < -r * .5 else dark if x + y > r * .9 else base)
    a.blit(o.outline(INK), 0, 0)


def ellipse(cx, cy, rx, ry):
    """The rows of an ellipse: y, first x and last x."""
    for y in range(int(cy - ry), int(cy + ry) + 1):
        k = 1 - ((y - cy) / ry) ** 2
        if k >= 0: half = rx * k ** .5; yield y, round(cx - half), round(cx + half)


def dome(a, x, y, light, base, dark, last=15, lift=0, grow=0):
    """The crown of a cap: from row 0, or higher by `lift`, to `last`."""
    half = [4, 6, 8, 9, 10, 11, 11] + [12] * 40; o = Art(a.w, a.h)
    for r in range(last + lift + 1):
        n = half[r] + grow - 1
        for i in range(-n, n):
            k = i / n; o.px(x + 16 + i, y - lift + r + 1, light if (r < 3 and k < .4) or -.92 < k < -.7 and r < 9 else dark if k > .55 else base)
    a.blit(o.outline(INK), 0, 0)


def band(a, x, y, w, h, light, base, dark):
    a.rect(x - 1, y - 1, w + 2, h + 2, INK); a.rect(x, y, w, h, base); a.rect(x, y, w, 1, light); a.rect(x + w * 2 // 3, y + 1, w - w * 2 // 3, h - 1, dark)


def ring(a, cx, cy, rx, ry, thick, colors, half=None, parts=10):
    """A float, or a hoop, lying down. `half` keeps the near or the far side."""
    o = Art(a.w, a.h)
    for y in range(int(cy - ry - 1), int(cy + ry + 2)):
        for x in range(int(cx - rx - 1), int(cx + rx + 2)):
            d = abs((x - cx) / rx) ** 2.7 + abs((y - cy) / ry) ** 2.7; inner = ((x - cx) / (rx - thick)) ** 2 + ((y - cy + 1) / max(.6, ry - thick * .62)) ** 2
            if d > 1 or inner < 1 or (half == 'near' and y < cy) or (half == 'far' and y >= cy): continue
            k = int(((math.atan2((y - cy) / ry, (x - cx) / rx) / math.tau) % 1) * parts); light, base, dark = colors[k % len(colors)]
            o.px(x, y, light if inner < 1.45 else dark if d > .8 and y > cy else base)
    a.blit(o.outline(INK), 0, 0)


def glass(a, cx, cy, r, tint='#BFE8F5', cut=99, shine=True):
    """A bubble of glass: tinted air inside, a rim and two reflections."""
    top = int(cy - r) - 1
    for y in range(top, int(cy + r) + 2):
        if y > cut: break
        for x in range(int(cx - r) - 1, int(cx + r) + 2):
            if not (0 <= x < a.w and 0 <= y < a.h): continue
            d = ((x - cx) ** 2 + (y - cy) ** 2) ** .5
            if d > r + .5: continue
            if d > r - .5: a.px(x, y, INK)
            elif d > r - 1.6: a.px(x, y, '#EAF9FF' if x + y < cx + cy else '#8FC3DA')
            elif a.a[y, x, 3] == 255:
                if (a.a[y, x, :3] != INKY).any(): a.a[y, x, :3] = [round(int(v) + (t - int(v)) * .14) for v, t in zip(a.a[y, x, :3], hx(tint))]
            else: a.a[y, x] = (*hx(tint), 74)
    if shine:
        for i in range(int(r * .55)):
            t = math.pi * (1.08 + .30 * i / (r * .55)); a.px(round(cx + (r - 4) * math.cos(t)), round(cy + (r - 4) * math.sin(t)), '#FFFFFF'); a.px(round(cx + (r - 5) * math.cos(t)), round(cy + (r - 5) * math.sin(t)), '#FFFFFF')
        t = math.pi * 1.52; a.rect(round(cx + (r - 4) * math.cos(t)), round(cy + (r - 4) * math.sin(t)), 2, 2, '#FFFFFF')


def star(a, x, y, c, dark=None):
    rows = ["...s...", "..sss..", "sssssss", ".sssss.", ".sssss.", ".ss.ss.", "ss...ss"]; a.blit(sprite(rows, {'s': c}), x, y)
    if dark: a.px(x + 4, y + 4, dark); a.px(x + 5, y + 6, dark)


def heart(a, x, y, c='#F0436A', light='#FFC2D0', dark='#B82B54'):
    inked(a, x - 1, y - 1, 9, 9, lambda o: o.blit(sprite([".cc.cc.", "clccccd", "clccccd", "cccccdd", ".cccdd.", "..cdd..", "...d..."], {'c': c, 'l': light, 'd': dark}), 1, 1))


def bow_tie(a, x, y, light, base, dark):
    """Under the critter's chin: 16 wide, 6 tall."""
    grid(a, x, y, [".OOO........OOO.", "OlccOO.OO.OOcccO", "OlcccdOccOdcccdO", "OlcccdOcdOdcccdO", "OcccOO.OO.OOcddO", ".OOO........OOO."], {'l': light, 'c': base, 'd': dark})


# ---------------------------------------------------------------- the bare head
HAIR = {'O': INK, 'H': HP['H'], 'h': HP['h'], 'd': '#43223A', 'S': HP['S'], 's': HP['s']}
BACK = mir(["............OOOO", "..........OOHHHH", "........OOHHHHHH", ".......OHHHHHHHH", "......OHHHhhHHHH", ".....OHHHhHHHHHH", ".....OHHhHHHHHHH", "....OHHHhHHHHHHH", "....OHHHHHHHHHHH", "....OHHHHHHHHHHH",
            "....OHHHHHHhHHHH", "....OHHhHHHhHHHH", "...OHHHhHHHHHHHH", "...OHHhHHHHHHHHH", "...OHHHHHHHHHhHH", "..OHHHHHHHHHHhHH", "..OHHHhHHHHHhHHH", "..OHHhHHHHHHHHHH", "..OHHhHHHHHHHHHH", "..OHHHHHHHhHHHHH", "...OHHHHHHhHHHHH", "...OOHHHHHHhHHHH", ".....OOHHHHHHHHH"])
FRONT = [
    "............OOOOOOOO............",
    "..........OOHHHHHHHHOO..........",
    "........OOHHHHHHHHHHHHOO........",
    ".......OHHHHhhhHHHHHHHHHO.......",
    "......OHHHhhHHHHHHHHHHHHHO......",
    ".....OHHHhHHHHHHHHHhHHHHHHO.....",
    ".....OHHhHHHHHHHHHHHhHHHHHO.....",
    "....OHHHHHHHHHHHHHHHHhHHHHHO....",
    "....OHHHHHHHhHHHHHHHHHHHHHHO....",
    "....OHHhHHHhHHHHHHHHHHHHHHHO....",
    "....OHhHHHHhHHHHHHHHHhHHHHHO....",
    "...OHHhHHHhHHHHHHHHHHHhHHHHHO...",
    "...OHHHHHHHHHHHHHhHHHHhHHHHHO...",
    "..OHHHHHHHHHHSHHHHhHHHHHHhHHHO..",
    "..OHHhHHHHHHSSSHHHHSHHHHHHhHHO..",
    "..OHHhHHHHHSSSSSHHSSSHHHHHhHHO..",
    ".OHHHhHHHHSSSSSSSSSSSSHHHHHHHHO.",
    ".OHHHHhHSSSSSSSSSSSSSSSHHHHHHOO.",
]
SIDE = [
    "............OOOOOOOO............",
    "..........OOHHHHHHHHOO..........",
    "........OOHHHhhHHHHHHHOO........",
    ".......OHHHhhHHHHHHHHHHHO.......",
    "......OHHHhHHHHHHHHHHHHHHO......",
    ".....OHHHhHHHHHHHHHhHHHHHHO.....",
    ".....OHHHHHHHHHHHHHHhHHHHHO.....",
    "....OHHHHHHHHHHHHHHHHhHHHHHO....",
    "....OHHhHHHHHHHHHHHHHHhHHHHO....",
    "....OHhHHHHHHHHHhHHHHHHHHHHO....",
    "....OHhHHHHHHHHHHhHHHHHHHHHO....",
    "...OHHHHHHHhHHHHHHhHHHHHHHO.....",
    "...OHHHHHHhHHHHHHHHSHHHHHHO.....",
    "...OHHHhHHhHHHHHHSSSHHSHHSO.....",
    "..OHHHhHHHHHHHHSSSSSHSSHSSO.....",
    "..OHHHhHHHHHHHSSSSSSSSSSSSO.....",
]


def bare(view, colors, fringe=None):
    """The hero without the cap; the same size and the same hair below."""
    pal = {**HAIR, **colors}
    if view == 'back':
        a = Art(32, 25); a.blit(sprite(BACK, pal), 0, 2)
        for y in range(3, 24):
            for x in range(22, 30):
                if tuple(a.a[y, x, :3]) == hx(pal['H']) and x > 21 + (24 - y) // 6: a.px(x, y, pal['d'])
        for x, y in ((15, 1), (16, 1), (17, 0), (18, 0), (16, 0)): a.px(x, y, pal['H'])
        for x, y in ((14, 1), (15, 0), (19, 0), (18, 1)): a.px(x, y, INK)
    else:
        rows = (fringe or FRONT) if view == 'front' else SIDE; a = Art(32, 27 if view == 'front' else 25); a.blit(sprite(rows, pal), 0, 0)
        for y in range(1, 17):
            for x in range(23, 30):
                if tuple(a.a[y, x, :3]) == hx(pal['H']) and x > 25 - y // 6: a.px(x, y, pal['d'])
    return a
