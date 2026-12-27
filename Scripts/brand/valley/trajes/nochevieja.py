"""New Year's Eve: a top hat and tails; a paper cone and a bow tie."""
from .comun import *

NIGHT = ['#6A5890', '#3A2C57', '#261C3D']
CONFETTI = (CORAL, Y, TEAL, '#F7A6B8', '#8FC3E2')


def top_hat(a, x, y):
    light, base, dark = NIGHT; o = Art(a.w, a.h)
    for r in range(18):
        n = 10 + (1 if r < 3 else 0)
        for i in range(-n, n): k = i / n; o.px(x + 16 + i, y - 6 + r, light if r == 0 or -.85 < k < -.6 else dark if k > .5 else base)
    a.blit(o.outline(INK), 0, 0); a.rect(x + 6, y + 6, 20, 4, Y); a.rect(x + 6, y + 6, 20, 1, YL); a.rect(x + 20, y + 7, 6, 3, YD); a.rect(x + 6, y + 5, 20, 1, INK)
    a.rect(x, y + 10, 32, 5, INK); a.rect(x - 1, y + 11, 34, 3, INK); a.rect(x, y + 11, 32, 2, base); a.rect(x, y + 11, 32, 1, light); a.rect(x + 22, y + 12, 10, 1, dark)


class Outfit(Outfit):
    name = 'NewYear'
    clothes = {'J': NIGHT[1], 'l': NIGHT[0], 'j': NIGHT[2], 'T': CREAM, 'K': CREAM, 'P': NIGHT[1], 'p': NIGHT[2], 'Y': NIGHT[1], 'y': NIGHT[2], 'z': '#2B1D3A', 'Z': '#8D86A0'}
    bare = True
    glove = ('#FFFFFF', '#D8C7A6')

    def cloth(s, a, view):
        if view == 'back':
            dye(a, 15, 5, 1, 6, INK); dye(a, 16, 5, 1, 6, NIGHT[0]); a.rect(12, 7, 2, 2, Y); a.rect(18, 7, 2, 2, Y); dye(a, 2, 8, 5, 1, CREAM); dye(a, 25, 8, 5, 1, CREAM)
        elif view == 'front':
            for i in range(5): dye(a, 13 + i // 2, i, 1, 1, NIGHT[0]); dye(a, 20 - i // 2, i, 1, 1, NIGHT[0])
            grid(a, 12, -1, ["OO.OO.OO", "OYYOOYYO", "OYyYYyYO", "OO.OO.OO"], {'Y': Y, 'y': YD}); a.rect(16, 4, 1, 1, Y)
        elif view == 'bust': grid(a, 11, -1, ["OOO..O..OOO"[:10], "OYYOYYOYYO", "OYyYYYYyYO", "OYYOYYOYYO"], {'Y': Y, 'y': YD})

    def load(s, a, x, y, view):
        # Streamers left from the party.
        if view == 'back':
            for (x0, y0), color in (((5, 1), CORAL), ((23, 0), TEAL)):
                o = Art(a.w, a.h)
                for i in range(11): o.rect(x + x0 + (0, 1, 2, 1)[i % 4], y + y0 + i, 2, 1, mix(color, '#FFFFFF', .35) if i % 4 < 2 else color)
                a.blit(o.outline(INK), 0, 0)
            # The tails, over the grass.
            for x0, flip in ((9, False), (16, True)): grid(a, x + x0, y + 9, ["jjjjjjj", "OjjjjjO", "OjjjjO.", "OOOOO.."], {'j': NIGHT[1]}, flip)
        elif view == 'side': grid(a, x + 5, y + 4, ["....OO", "..OOjO", ".OjjjO", "OjjjjO", "OjjjO.", "OOOO.."], {'j': NIGHT[1]})

    def hat(s, a, x, y, view): top_hat(a, x, y)

    leaf = (-8, 1)
    lift = 2

    def over(s, a, c, y, w, h, back):
        o = Art(a.w, a.h); cx = c + 2
        for r in range(18):
            n = 1 + r * 8 // 17
            for i in range(-n, n): o.px(cx + i + (17 - r) // 5, y - 14 + r, (CORAL, CREAM, TEAL, CREAM)[((i + r * 2 + 40) // 4) % 4] if i < n * .7 else mix((CORAL, CREAM, TEAL, CREAM)[((i + r * 2 + 40) // 4) % 4], INK, .25))
        a.blit(o.outline(INK), 0, 0); puff(a, cx + 3, y - 16, 2, YL, Y, YD)
        n = w // 2
        band(a, c - n + 1, y + h, w - 2, 1, YL, Y, YD)
        if not back: bow_tie(a, c - 8, y + h - 4, YL, Y, YD)
