"""The dungeon: a knight with a bucket for a helmet; a very small dragon."""
from .comun import *

STEEL = ['#DCE5EE', '#A3B0C0', '#6C7A8F']
SCALE = ['#FF9A70', '#D9502F', '#9C3326']
HORN = [CREAM, '#E9CF9C', '#B58E50']


def bucket(a, x, y, view):
    light, base, dark = STEEL; o = Art(a.w, a.h)
    for r in range(19):
        n = 9 + r * 4 // 18
        for i in range(-n, n):
            k = i / n; o.px(x + 16 + i, y - 4 + r, light if -.8 < k < -.5 else dark if k > .5 else base)
    a.blit(o.outline(INK), 0, 0)
    for r, n in ((3, 9), (11, 11)): a.rect(x + 16 - n, y - 4 + r, n * 2, 1, dark); a.rect(x + 16 - n, y - 3 + r, n * 2, 1, light); a.rect(x + 16 + n // 2, y - 3 + r, n // 2, 1, base)
    a.rect(x + 7, y - 4, 18, 1, light)
    # The rim, the rivets and a dent.
    a.rect(x + 2, y + 13, 28, 4, INK); a.rect(x + 3, y + 14, 26, 2, base); a.rect(x + 3, y + 14, 26, 1, light); a.rect(x + 22, y + 15, 7, 1, dark)
    for xx in ((3, 27) if view != 'side' else (14,)): a.rect(x + xx - 1, y + 9, 4, 4, INK); a.rect(x + xx, y + 10, 2, 2, Y)
    a.rect(x + 18, y + 2, 3, 1, dark); a.px(x + 17, y + 3, dark); a.px(x + 19, y + 3, light)
    if view == 'back':
        for i in range(-13, 14): yy = round(y + 12 + 9 * (1 - (i / 13.5) ** 2) ** .5); a.rect(x + 15 + i, yy - 1, 2, 3, INK)
        for i in range(-12, 13): yy = round(y + 12 + 9 * (1 - (i / 13.5) ** 2) ** .5); a.rect(x + 15 + i, yy, 1, 1, light if i < 3 else base)
        a.rect(x + 12, y + 20, 8, 3, INK); a.rect(x + 13, y + 20, 6, 2, '#C98A54')
    tube(a, [(x + 13, y - 4, 1), (x + 12, y - 8, 1.8), (x + 8, y - 11, 2.6), (x + 3, y - 9, 2.4), (x + 1, y - 5, 1.2)], '#FF9A70', CORAL, CORALD)


class Outfit(Outfit):
    name = 'Castle'
    clothes = {'J': STEEL[1], 'l': STEEL[0], 'j': STEEL[2], 'T': STEEL[1], 'K': STEEL[0], 'k': STEEL[1], 'P': '#5C6B80', 'p': '#465266', 'Y': '#8A5037', 'y': '#6B4238', 'z': STEEL[1], 'Z': STEEL[0]}
    bare = True
    glove = (STEEL[0], STEEL[2])

    def cloth(s, a, view):
        dark, light = STEEL[2], STEEL[0]
        if view == 'back': dye(a, 2, 7, 6, 1, dark); dye(a, 24, 7, 6, 1, dark); dye(a, 9, 9, 14, 1, dark)
        elif view == 'front': dye(a, 9, 4, 14, 1, dark); dye(a, 14, 0, 6, 3, light); dye(a, 16, 0, 2, 4, '#FFFFFF'); a.rect(15, 6, 3, 1, Y)
        elif view == 'side': dye(a, 10, 4, 10, 1, dark); dye(a, 17, 1, 2, 3, light)

    def load(s, a, x, y, view):
        light, base, dark = STEEL
        if view in ('back', 'front'):
            for side in ((2, 24) if view == 'back' else (4, 23)): inked(a, x + side - 1, y, 8, 6, lambda o: (o.rect(1, 2, 6, 3, base), o.rect(2, 1, 4, 1, light), o.rect(1, 2, 2, 1, light), o.rect(1, 4, 6, 1, dark)))
        if view == 'back':
            # The lid of a barrel does for a shield.
            o = Art(a.w, a.h)
            for yy, x0, x1 in ellipse(x + 15.5, y + 4, 8, 7.4):
                for xx in range(x0, x1 + 1): o.px(xx, yy, WD[3] if (xx - x) % 5 == 0 else WD[2] if xx < x + 12 else WD[1] if xx > x + 20 else WD[0])
            a.blit(o.outline(INK), 0, 0)
            for yy, x0, x1 in ellipse(x + 15.5, y + 4, 8, 7.4):
                for xx in (x0, x0 + 1, x1 - 1, x1): a.px(xx, yy, light if xx < x + 12 else dark if xx > x + 20 else base)
            a.rect(x + 12, y - 3, 8, 1, light); a.rect(x + 12, y + 11, 8, 1, dark)
            a.rect(x + 13, y + 2, 6, 5, INK); a.rect(x + 14, y + 3, 4, 3, base); a.rect(x + 14, y + 3, 2, 1, '#FFFFFF')
        elif view == 'side':
            o = Art(a.w, a.h); o.rect(x + 4, y - 3, 4, 13, WD[0]); o.rect(x + 3, y - 1, 1, 9, WD[2]); o.rect(x + 7, y - 3, 1, 13, WD[3]); a.blit(o.outline(INK), 0, 0); a.rect(x + 1, y + 2, 2, 3, INK); a.rect(x + 2, y + 2, 2, 3, base)

    def hat(s, a, x, y, view): bucket(a, x, y, view)

    leaf = (0, -1)

    def under(s, a, c, y, w, h, back):
        # Wings too small to fly.
        n = w // 2
        rows = ["OO..........", "OrOO........", "OrrrOO......", "OrdrrrOO....", ".OrdrrrrOO..", ".OrrdrrrrrOO", ".OrrrddrrrrO", "OrrrrrrddrrO", "OrOOrrrrrddO", "OO..OrOOrrrO", ".....O..OOOO"]
        pal = {'r': SCALE[0], 'd': SCALE[2]}; grid(a, c - n - 9, y + 1, rows, pal); grid(a, c + n - 3, y + 1, rows, pal, True)

    def over(s, a, c, y, w, h, back):
        light, base, dark = SCALE; n = w // 2; o = Art(a.w, a.h); half = [5, 7, 9, 10, 11, 12, 12, 13, 13, 13, 14, 14, 14, 14, 14, 13, 12]
        for r in range(h):
            m = half[min(r, 16)] + (w - 24) // 2
            for i in range(-m, m):
                if not back and r > 4 and abs(i + .5) < m - 3 - (1 if r < 7 else 0): continue
                k = i / m; o.px(c + i, y - 1 + r, light if (r < 2 and k < .3) or (k < -.8 and r < 8) else dark if k > .7 or (r * 2 + i) % 9 == 0 and r > 1 else base)
        a.blit(o.outline(INK), 0, 0)
        for side in (-1, 1): tube(a, [(c - .5 + side * 7, y, 2), (c - .5 + side * 9, y - 4, 1.5), (c - .5 + side * 8, y - 8, .8)], *HORN)
        if back:
            for r in range(1, h - 2, 5): grid(a, c - 3, y + r, ["..OO..", ".OYYO.", "OYYyyO", "OOOOOO"], {'Y': YL, 'y': YD})
            tube(a, [(c + 2, y + h - 4, 2.4), (c + 9, y + h - 3, 2), (c + 14, y + h - 6, 1.4), (c + 15, y + h - 10, 1)], *SCALE)
            grid(a, c + 12, y + h - 15, ["..O...", ".OYO..", "OYYyO.", "OOOOO."], {'Y': YL, 'y': YD})
        else:
            for i in (-3, 1): grid(a, c + i - 1, y - 3, [".OO.", "OYyO"], {'Y': YL, 'y': YD})
            # Two teeth hanging from the hood.
            for i in (-9, 8): a.rect(c + i, y + 5, 1, 2, CREAM)
