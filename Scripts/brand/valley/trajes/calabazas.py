"""Halloween: a cape with a collar like bat's ears; a pumpkin with a lid."""
from .comun import *

CAPE = ['#7A5BA8', '#4A2F70', '#321D50']
LINING = ['#F2705C', '#D23B3B', '#9C2638']
GOURD = ['#FFB45E', '#F2872F', '#C2601D']

SLICK = list(FRONT[:10]) + [
    "....OHhHHHHhHHHHHHHHhHHHHHHO....",
    "...OHHhHHHHhHHHHHHHHhHHHHHHHO...",
    "...OHHHHHSHHHHHHHHHHHHSHHHHHO...",
    "..OHHHHHSSSHHHHHHHHHHSSSHHHHHO..",
    "..OHHHHSSSSSHHHHHHHHSSSSSHHHHO..",
    "..OHHHSSSSSSSHHHHHHSSSSSSHHHHO..",
    ".OHHHHSSSSSSSSHHHHSSSSSSSHHHHHO.",
    ".OHHHhSSSSSSSSSHHSSSSSSSSHHHHOO.",
]


def cape(a, x, y):
    """Spread over the grass, from behind."""
    light, base, dark = CAPE; o = Art(a.w, a.h)
    half = [9, 11, 12, 12, 13, 13, 14, 15, 16, 17, 18, 19]
    for r, n in enumerate(half):
        for i in range(-n, n):
            fold = (i + n) * 6 // (2 * n); at = (i + n) * 6 / (2 * n) - fold
            if r > 8 and at > .5 - (r - 8) * .1 and at < .5 + (r - 8) * .13: continue
            o.px(x + 16 + i, y + r, light if at < .16 and r > 1 else dark if at > .8 else base)
    a.blit(o.outline(INK), 0, 0)
    collar(a, x, y, light, base, dark)


def collar(a, x, y, light, base, dark, lining=False):
    """It stands behind the neck and ends in two points."""
    o = Art(a.w, a.h)
    for i in range(-18, 18):
        k = abs(i + .5); top = -5 - (k / 17.5) ** 2.2 * 8; low = 2 - max(0, k - 11) * 1.05
        for r in range(math.ceil(top), math.ceil(low)): o.px(x + 16 + i, y + r, light if r < top + 1 or (i == -9 and not lining) else dark if i > 8 or r > low - 1.5 else base)
    a.blit(o.outline(INK), 0, 0)


class Outfit(Outfit):
    name = 'Halloween'
    clothes = {'J': '#3B3548', 'l': '#6A6478', 'j': '#2A2536', 'T': CAPE[1], 'K': CREAM, 'P': '#3B3548', 'p': '#2A2536', 'Y': LINING[1], 'y': LINING[2], 'z': '#2B1D3A', 'Z': '#8D86A0'}
    bare = True
    fringe = SLICK

    def behind(s, a, x, y, view):
        if view == 'front':
            o = Art(a.w, a.h)
            for r in range(13):
                n = 12 + r // 2 + (1 if r > 9 else 0); o.rect(x + 16 - n, y + r, n * 2, 1, LINING[1] if r > 1 else LINING[2])
            for i in range(-17, 18, 6): o.rect(x + 16 + i, y + 11, 3, 2, LINING[2])
            a.blit(o.outline(INK), 0, 0)
        if view in ('front', 'bust'):
            collar(a, x, y + (1 if view == 'front' else 0), CAPE[1], LINING[1], LINING[2], True)
        if view == 'side':
            o = Art(a.w, a.h)
            for r in range(13): o.rect(x + 7 - r // 2, y + r - 1, 9 + r // 3, 1, CAPE[1]); o.rect(x + 7 - r // 2, y + r - 1, 1, 1, CAPE[0]); o.rect(x + 12, y + r - 1, 2, 1, CAPE[2])
            a.blit(o.outline(INK), 0, 0)

    def cloth(s, a, view):
        if view == 'front': grid(a, 13, 0, ["OO.OO.OO"[:7], "OrrOrrO", "OrOOOrO"], {'r': LINING[1]})

    def load(s, a, x, y, view):
        if view == 'back': cape(a, x, y)
        elif view == 'side':
            o = Art(a.w, a.h)
            for r in range(12): o.rect(x + 5 - r // 2, y + r, 7 - r // 6, 1, CAPE[1]); o.rect(x + 5 - r // 2, y + r, 1, 1, CAPE[0]); o.rect(x + 10 - r // 2 - r // 6, y + r, 2, 1, CAPE[2])
            a.blit(o.outline(INK), 0, 0); grid(a, x + 2, y - 7, ["OO........", "OcO.......", "OlcOO.....", "OlcccOO...", ".OlccccOO.", ".OlccccccO", "..OlcccccO", "...OOOOOO."], {'c': CAPE[1], 'l': CAPE[0]})

    def hat(s, a, x, y, view):
        if view == 'front':
            for i in (13, 17): a.rect(x + i, y + 25, 1, 2, '#FFFFFF')

    leaf = (0, -5)
    lift = 3

    def over(s, a, c, y, w, h, back):
        light, base, dark = GOURD; n = w // 2 + 2

        def ribbed(o, r, m, i):
            k = (i + .5) / m; at = abs(k) ** 1.4 * 3; o.px(c + i, r, dark if at % 1 > .82 or k > .85 else light if at % 1 < .3 and k < .4 else base)
        # The shell it sits in, cut in teeth.
        o = Art(a.w, a.h); low = 9 if back else 16
        for r in range(low - 3, h + 3):
            m = n + (1 if low < r < h + 1 else 0) - (2 if r == h + 2 else 0)
            for i in range(-m, m):
                if r < low and (i % 6) not in ((2, 3) if r == low - 3 else (1, 2, 3, 4) if r == low - 2 else (0, 1, 2, 3, 4, 5)): continue
                if not back and r < low and abs(i + .5) < 9: continue
                ribbed(o, y + r, m, i)
        a.blit(o.outline(INK), 0, 0)
        o = Art(a.w, a.h)
        for r, m in enumerate((5, 8, 10, 11, 12, 12)):
            for i in range(-m, m): ribbed(o, y - 3 + r, m, i)
        a.blit(o.outline(INK), 0, 0); a.rect(c - 2, y - 6, 4, 4, INK); a.rect(c - 1, y - 6, 2, 3, '#54B04A'); a.rect(c, y - 6, 1, 3, '#1B6442')
