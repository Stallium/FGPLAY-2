"""Saint Valentine's: wings and a crown of leaves; two hearts on springs."""
from .comun import *

ROSE = ['#FFD3DC', '#F7A6B8', '#D9708E']
FEATHER = {'w': '#FFFFFF', 'c': '#E9BFCC', 's': '#F6DDE5'}
WING = [
    "...OOOOOO........",
    ".OOwwwwwwOO......",
    "OwwwwwwwwwwOO....",
    "OwwwwwwwwwwwwO...",
    "OwwwcwwwwwwwwwO..",
    "OwwwcwwwcwwwwwwO.",
    "OwwwcwwwcwwwcwwwO",
    "OwwwcwwwcwwwcwwwO",
    "OwwscwwwcwwwcwwO.",
    "OwsscwwscwwwcwO..",
    ".OssOwsscwwsOO...",
    "..OO.OssOwsO.....",
    "......OO.OO......",
]


class Outfit(Outfit):
    name = 'Valentine'
    clothes = {'J': ROSE[0], 'l': '#FFFFFF', 'j': ROSE[1], 'T': ROSE[1], 'K': '#FFFFFF', 'P': ROSE[0], 'p': ROSE[1], 'Y': Y, 'y': YD, 'z': Y, 'Z': HP['S']}
    bare = True

    def cloth(s, a, view):
        if view == 'back': dye(a, 8, 8, 16, 2, Y); dye(a, 21, 8, 3, 2, YD)
        elif view == 'front': heart(a, 12, 1)

    def behind(s, a, x, y, view):
        if view in ('front', 'bust'): grid(a, x - 11, y - 9, WING, FEATHER); grid(a, x + 27, y - 9, WING, FEATHER, True)

    def load(s, a, x, y, view):
        if view == 'back':
            grid(a, x - 9, y - 9, WING, FEATHER); grid(a, x + 24, y - 9, WING, FEATHER, True); heart(a, x + 12, y + 1)
        elif view == 'side': grid(a, x - 9, y - 9, WING, FEATHER)

    def hat(s, a, x, y, view):
        a.rect(x + 3, y + 8, 26, 4, INK); a.rect(x + 4, y + 9, 24, 2, YD); gap = 14 if view == 'front' else 99
        for i in range(4, 27, 4):
            if abs(i - gap) < 2: continue
            up = -1 if (i // 4) % 2 else 1; o = Art(a.w, a.h); o.rect(x + i, y + 9 + (up > 0) * 1 - (up < 0) * 2, 3, 2, Y); o.px(x + i + (0 if i < 15 else 2), y + 9 + up * 2 + (0 if up > 0 else -0), YL); a.blit(o.outline(INK), 0, 0)
        a.rect(x + 4, y + 9, 24, 1, Y)
        if view == 'front': heart(a, x + 12, y + 6)

    lift = 2

    def over(s, a, c, y, w, h, back):
        a.rect(c - 9, y + 1, 18, 3, INK); a.rect(c - 8, y + 2, 16, 1, ROSE[1])
        for side in (-1, 1):
            f = lambda d: round(c - .5 + side * d)
            for i in range(7): a.rect(f(6 + i // 2) - (i % 2), y + 1 - i, 2, 1, '#D5DEE8' if i % 2 else '#8D86A0')
            heart(a, f(9) - 3, y - 12)
        n = w // 2; band(a, c - n + 1, y + h, w - 2, 1, *ROSE)
        if not back: bow_tie(a, c - 8, y + h - 4, *ROSE); a.rect(c - 1, y + h - 2, 2, 2, '#F0436A')
