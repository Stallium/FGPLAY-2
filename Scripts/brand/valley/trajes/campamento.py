"""The camp: an explorer's hat and a loaded rucksack; an acorn and a marshmallow."""
from .comun import *

FELT = ['#D9B779', '#B58E50', '#866235']
BAG = ['#6FB06A', '#3E7F4C', '#2A5B3B']


def explorer(a, x, y):
    light, base, dark = FELT; o = Art(a.w, a.h)
    for yy, x0, x1 in ellipse(x + 15.5, y + 12, 18.5, 3.4):
        for xx in range(x0, x1 + 1): o.px(xx, yy, light if yy < y + 11 else dark if yy > y + 13 else base)
    a.blit(o.outline(INK), 0, 0); dome(a, x, y, light, base, dark, last=9, lift=2, grow=-1)
    # The pinch on top, the band and a feather.
    a.rect(x + 13, y - 2, 6, 1, INK); a.rect(x + 13, y - 1, 6, 1, dark); a.rect(x + 14, y, 4, 2, dark); a.px(x + 13, y - 2, INK)
    a.rect(x + 5, y + 6, 22, 4, '#5E3430'); a.rect(x + 5, y + 6, 22, 1, '#8A5037'); a.rect(x + 4, y + 10, 24, 1, dark)
    tube(a, [(x + 24, y + 8, 1), (x + 26, y + 3, 1.8), (x + 28, y - 1, 1)], '#FF9A70', CORAL, CORALD)


def rucksack(a, x, y):
    """From behind: `x, y` is the corner of the body."""
    light, base, dark = BAG
    o = Art(a.w, a.h); o.rect(x + 8, y, 16, 9, base); o.rect(x + 9, y - 1, 14, 1, light); o.rect(x + 8, y, 1, 9, light); o.rect(x + 21, y, 3, 9, dark); a.blit(o.outline(INK), 0, 0)
    a.rect(x + 8, y + 3, 16, 1, INK); a.rect(x + 9, y + 1, 11, 1, light)
    a.rect(x + 11, y + 4, 2, 2, Y); a.rect(x + 19, y + 4, 2, 2, Y)
    # The mat rolled up below and a mug.
    o = Art(a.w, a.h); o.rect(x + 6, y + 8, 20, 4, CORAL); o.rect(x + 6, y + 8, 20, 1, '#FF9A70'); o.rect(x + 6, y + 11, 20, 1, CORALD); a.blit(o.outline(INK), 0, 0)
    for xx in (10, 20): a.rect(x + xx, y + 8, 2, 4, '#5E3430')
    a.rect(x + 6, y + 9, 2, 2, CREAM); a.rect(x + 24, y + 9, 2, 2, CREAM)
    inked(a, x + 23, y + 1, 8, 7, lambda o: (o.rect(1, 1, 4, 5, '#D5DEE8'), o.rect(3, 1, 2, 5, '#9AA7B8'), o.rect(5, 2, 2, 1, '#9AA7B8'), o.rect(6, 3, 1, 1, '#9AA7B8'), o.rect(5, 4, 2, 1, '#9AA7B8')))


class Outfit(Outfit):
    name = 'Camp'
    clothes = {'J': '#C9A566', 'l': '#E3C78E', 'j': '#A07F45', 'T': '#C9A566', 'K': CREAM, 'P': '#5F6B3A', 'p': '#464F2A', 'Y': '#5E3430', 'y': '#5E3430', 'z': '#8A5037', 'Z': '#E9E2D0'}

    bare = True

    def cloth(s, a, view):
        if view == 'front':
            for x0 in (9, 23): dye(a, x0, 0, 2, 6, BAG[1])
            a.rect(13, 0, 8, 2, CORAL); a.rect(15, 2, 4, 2, CORAL); a.rect(16, 4, 2, 1, CORALD); a.rect(13, 0, 8, 1, '#FF9A70')
        elif view == 'bust': dye(a, 11, 0, 10, 3, CORAL); dye(a, 11, 2, 10, 1, CORALD); dye(a, 7, 0, 3, 3, BAG[1]); dye(a, 23, 0, 3, 3, BAG[1])
        elif view == 'side': dye(a, 12, 0, 3, 6, BAG[1])

    def behind(s, a, x, y, view):
        if view == 'front':
            o = Art(a.w, a.h); o.rect(x + 5, y - 2, 23, 9, BAG[1]); o.rect(x + 25, y - 2, 3, 9, BAG[2]); a.blit(o.outline(INK), 0, 0)
        elif view == 'side':
            light, base, dark = BAG
            o = Art(a.w, a.h); o.rect(x - 1, y - 2, 11, 10, base); o.rect(x - 1, y - 2, 11, 1, light); o.rect(x - 1, y - 2, 2, 10, light); a.blit(o.outline(INK), 0, 0); a.rect(x - 1, y + 2, 11, 1, INK); a.rect(x + 2, y + 3, 2, 2, Y)
            puff(a, x + 2, y + 9, 2, '#FF9A70', CORAL, CORALD); a.rect(x + 4, y + 7, 6, 1, INK); a.rect(x + 4, y + 8, 6, 3, CORAL); a.rect(x + 4, y + 11, 6, 1, INK); a.px(x + 2, y + 9, CREAM)

    def load(s, a, x, y, view):
        if view == 'back': rucksack(a, x, y)

    def hat(s, a, x, y, view): explorer(a, x, y)

    leaf = (0, -4)

    def over(s, a, c, y, w, h, back):
        o = Art(a.w, a.h); nut, light, dark = '#A8683F', '#C98A54', '#7B4B3A'
        for r, n in enumerate((3, 6, 8, 10, 11, 11, 11, 10)):
            for i in range(-n, n): o.px(c + i, y - 4 + r, dark if (i + r) % 4 == 0 or (i - r) % 4 == 0 else light if i < -n // 3 and r < 5 else nut)
        a.blit(o.outline(INK), 0, 0); a.rect(c - 1, y - 6, 2, 2, '#5E3430')
        # Supper on a stick. It is stuck in the ground: it does not move with it.
        sx = c + 14
        for i in range(15): a.px(sx + i // 5, y + h - 1 - i, '#8A5037')
        inked(a, sx, y + h - 22, 8, 8, lambda o: (o.rect(1, 1, 6, 6, CREAM), o.rect(1, 1, 6, 1, '#FFFFFF'), o.rect(5, 2, 2, 5, '#E3AE72'), o.rect(2, 5, 4, 2, '#E3AE72')))
