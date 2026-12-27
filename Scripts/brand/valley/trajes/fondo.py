"""The bottom of the sea: a diver, and an octopus that took to the critter."""
from .comun import *

RUBBER, RUBBERL, RUBBERD = '#2A3350', '#46527A', '#1C2238'
PINK, PINKL, PINKD = '#E86A8E', '#FFA9BE', '#B8436B'


def snorkel(a, x, y, view):
    if view == 'side':
        tube(a, [(x + 15, y + 17, 1), (x + 13, y + 8, 1), (x + 12, y - 6, 1)], YL, Y, YD); inked(a, x + 9, y - 9, 7, 6, lambda o: o.rect(1, 1, 4, 4, CORAL)); return
    side = x + 2
    tube(a, [(side + 1, y + 19, 1), (side - 1, y + 10, 1), (side, y - 5, 1)], YL, Y, YD); inked(a, side - 2, y - 9, 6, 6, lambda o: (o.rect(1, 1, 4, 4, CORAL), o.rect(1, 1, 4, 1, '#FF9A70')))


def mask(a, x, y, view):
    a.rect(x + 3, y + 9, 26, 4, INK); a.rect(x + 4, y + 10, 24, 2, CORAL); a.rect(x + 4, y + 10, 24, 1, '#FF9A70')
    if view == 'back': a.rect(x + 13, y + 8, 6, 6, INK); a.rect(x + 14, y + 9, 4, 4, CORALD); return
    x0, w = (7, 18) if view == 'front' else (20, 9)
    o = Art(a.w, a.h); o.rect(x + x0 + 1, y + 5, w - 2, 9, CORAL); o.rect(x + x0, y + 6, w, 7, CORAL); a.blit(o.outline(INK), 0, 0)
    a.rect(x + x0 + 2, y + 7, w - 4, 5, '#8FD3EA'); a.rect(x + x0 + 2, y + 7, w - 4, 1, '#D8F4FF'); a.rect(x + x0 + 3, y + 8, 3, 1, '#FFFFFF'); a.rect(x + x0 + 3, y + 9, 1, 1, '#FFFFFF'); a.rect(x + x0 + w - 6, y + 11, 3, 1, '#5BB0CE')


def fin(a, x, y, flip):
    rows = ["......OOO", "...OOOlcO", ".OOlcclcO", "OlcclcccO", "OcdcdcdcO", "OOOOOOOOO"]
    grid(a, x, y, rows, {'l': '#6CC9BD', 'c': TEAL, 'd': '#1F746F'}, flip)


class Outfit(Outfit):
    name = 'Seabed'
    clothes = {'J': RUBBER, 'l': RUBBERL, 'j': RUBBERD, 'T': RUBBER, 'K': Y, 'k': YD, 'P': RUBBER, 'p': RUBBERD, 'Y': Y, 'y': YD, 'z': TEAL, 'Z': '#6CC9BD'}
    bare = True

    def cloth(s, a, view):
        if view == 'back':
            for x0 in (4, 26): dye(a, x0, 2, 1, 7, Y)
        elif view == 'front': dye(a, 6, 2, 1, 3, Y); dye(a, 27, 2, 1, 3, Y); dye(a, 15, 0, 4, 1, YL)

    def behind(s, a, x, y, view):
        if view == 'back': fin(a, x - 5, y + 7, False); fin(a, x + 28, y + 7, True)
        elif view == 'front':
            for dx in (4, 19): grid(a, x + dx, y + 11, [".OOOOOOOO.", "OlclclccdO", "OOOOOOOOOO"], {'l': '#6CC9BD', 'c': TEAL, 'd': '#1F746F'})

    def load(s, a, x, y, view):
        if view == 'back':
            o = Art(a.w, a.h); o.rect(x + 12, y - 3, 8, 13, Y); o.rect(x + 13, y - 4, 6, 1, YL); o.rect(x + 12, y - 3, 2, 12, YL); o.rect(x + 18, y - 3, 2, 13, YD); a.blit(o.outline(INK), 0, 0)
            inked(a, x + 13, y - 8, 6, 5, lambda o: (o.rect(1, 1, 4, 3, '#9AA7B8'), o.rect(1, 1, 2, 1, '#D5DEE8')))
            a.rect(x + 8, y + 4, 16, 2, INK); a.rect(x + 14, y + 4, 4, 2, '#9AA7B8')
        elif view == 'side':
            o = Art(a.w, a.h); o.rect(x + 3, y - 1, 6, 10, Y); o.rect(x + 3, y - 1, 1, 10, YL); o.rect(x + 7, y - 1, 2, 10, YD); a.blit(o.outline(INK), 0, 0); a.rect(x + 3, y + 4, 6, 1, INK)
            grid(a, x + 9, y + 11, ["OOOOOOOOOOOOOOO.", "OlclclclclccccdO", "OOOOOOOOOOOOOOOO"], {'l': '#6CC9BD', 'c': TEAL, 'd': '#1F746F'})

    def hat(s, a, x, y, view):
        if view != 'side': snorkel(a, x, y, view)
        mask(a, x, y, view)
        if view == 'side': snorkel(a, x, y, view)

    leaf = (0, -9)

    def over(s, a, c, y, w, h, back):
        n = w // 2
        for side in (-1, 1):
            f = lambda d: c - .5 + side * d
            tube(a, [(f(5), y, 2), (f(n), y + 3, 1.8), (f(n + 2), y + 8, 1.4), (f(n + 5), y + 10, 1)], PINKL, PINK, PINKD)
            tube(a, [(f(4), y + 1, 2), (f(9), y + 2, 1.4), (f(10), y + 5, 1)], PINKL, PINK, PINKD)
        o = Art(a.w, a.h)
        for r, k in enumerate((4, 6, 7, 8, 8, 8, 8, 7, 7, 8, 9)):
            for i in range(-k, k): o.px(c + i, y - 8 + r, PINKL if (r < 3 and i < 2) or (i < 3 - k and r < 6) else PINKD if i > k * .55 else PINK)
        a.blit(o.outline(INK), 0, 0)
        if back: a.rect(c - 4, y - 5, 2, 2, PINKL); a.rect(c + 1, y - 3, 2, 1, PINKD)
        else:
            for dx in (-4, 2): a.rect(c + dx, y - 4, 2, 3, INK); a.px(c + dx, y - 4, '#FFFFFF')
            a.rect(c - 1, y - 1, 2, 1, PINKD)
        a.rect(c, y - 10, 1, 1, '#1B6442')
