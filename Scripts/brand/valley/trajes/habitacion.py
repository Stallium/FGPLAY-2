"""The bedroom: pyjamas and a nightcap, and the critter in its quilt."""
from .comun import *

SKY, SKYL, SKYD = '#8FC3E2', '#BFE2F3', '#6699C2'


def nightcap(a, x, y):
    tube(a, [(x + 15.5, y + 9, 11.5), (x + 15, y + 4, 9.5), (x + 11, y - 1, 7.5), (x + 5, y - 4, 5), (x - 1, y - 2, 3.6), (x - 4, y + 4, 2.4), (x - 4, y + 9, 1.8)],
         YL, Y, YD, [(Y, .24), (CORAL, .07), (Y, .15), (CORAL, .07), (Y, .15), (CORAL, .07), (Y, .4)], y + 12)
    puff(a, x - 4, y + 13, 3, '#FFFFFF', CREAM, '#D8C7A6')
    band(a, x + 4, y + 11, 24, 4, '#FFFFFF', CREAM, '#D8C7A6')


class Outfit(Outfit):
    name = 'Bedroom'
    clothes = {'J': SKY, 'l': SKYL, 'j': SKYD, 'T': CREAM, 'P': SKY, 'p': SKYD, 'K': SKYL, 'Y': CREAM, 'y': '#D8C7A6', 'z': '#F7A6B8', 'Z': CREAM}
    bare = True

    def cloth(s, a, view):
        moons = {'back': [(10, 5), (15, 7), (21, 5), (12, 9), (19, 9), (4, 6), (27, 7), (5, 11), (25, 11)], 'front': [(11, 3), (20, 4), (6, 3), (27, 3), (12, 8), (20, 8)], 'side': [(11, 3), (16, 2), (14, 5), (12, 8), (17, 8)], 'bust': [(7, 1), (24, 1)]}[view]
        dots(a, moons + [(x + 1, y) for x, y in moons], '#FFFFFF')
        if view == 'front':
            for y in (1, 3): dye(a, 16, y, 1, 1, CORAL)

    def hat(s, a, x, y, view): nightcap(a, x, y)

    leaf = (0, -1)
    QUILT = [('#F26B3A', '#FF9A70', '#C9452B'), ('#FFE08A', '#FFF6DF', '#E8B23E'), ('#2E9E96', '#6CC9BD', '#1F746F')]

    def quilt(s, o, x, y, c, top):
        k = ((x - c) // 5 + (y - top) // 5) % 3; base, light, dark = s.QUILT[k]; u, v = (x - c) % 5, (y - top) % 5
        o.px(x, y, dark if u == 4 or v == 4 else light if u == 0 and v == 0 else base)

    def under(s, a, c, y, w, h, back): pass

    def over(s, a, c, y, w, h, back):
        # A quilt over the head and shoulders; the face looks out of it.
        o = Art(a.w, a.h); top = y - 1
        half = [5, 7, 9, 10, 11, 12, 12, 13, 13, 13, 14, 14, 14, 15, 15, 16, 16, 16, 16]
        for r in range(h):
            n = half[min(r, len(half) - 1)] + (w - 24) // 2
            for xx in range(c - n, c + n):
                if not back:
                    f = ((xx - c + .5) / 9.6) ** 2 + ((r - 10.5) / 6.6) ** 2
                    if f < 1 or (r > 10 and abs(xx - c + .5) < 9.6): continue
                s.quilt(o, xx, top + r, c, top)
        a.blit(o.outline(INK), 0, 0)
        a.rect(c - 1, y - 2, 1, 2, '#1B6442')
