"""The arcade: a headband and a waistcoat; the critter looks after the cap."""
from .comun import *

VEST, VESTL, VESTD = '#7A4BB5', '#A57BDB', '#56318A'


def headband(a, x, y, view):
    x0, x1 = (4, 28)
    band(a, x + x0, y + 9, x1 - x0, 3, '#FF9A70', CORAL, CORALD)
    if view == 'back':
        tube(a, [(x + 17, y + 12, 1.6), (x + 20, y + 17, 1.8), (x + 19, y + 23, 1.8)], '#FF9A70', CORAL, CORALD)
        tube(a, [(x + 14, y + 12, 1.6), (x + 11, y + 16, 1.8), (x + 12, y + 20, 1.8)], '#FF9A70', CORAL, CORALD)
        inked(a, x + 12, y + 8, 7, 6, lambda o: (o.rect(1, 1, 5, 4, CORAL), o.rect(1, 1, 5, 1, '#FF9A70'), o.rect(3, 2, 1, 3, CORALD)))
    if view == 'side':
        tube(a, [(x + 4, y + 11, 1.6), (x, y + 14, 1.8), (x - 3, y + 19, 1.8)], '#FF9A70', CORAL, CORALD)
        tube(a, [(x + 4, y + 11, 1.6), (x - 2, y + 11, 1.8), (x - 6, y + 14, 1.8)], '#FF9A70', CORAL, CORALD)


def small_cap(a, c, y, back):
    """The hero's cap, as big as the critter's head allows."""
    o = Art(a.w, a.h); half = [5, 7, 8, 9, 10, 10, 10, 10]
    for r, n in enumerate(half):
        for i in range(-n, n): o.px(c + i, y - 6 + r, YL if (r < 2 and i < 3) or (i < 2 - n and r < 5) else '#E8951B' if i > n * .5 else Y)
    a.blit(o.outline(INK), 0, 0)
    if back:
        a.rect(c, y - 6, 1, 6, '#E8951B'); a.rect(c - 5, y - 1, 10, 3, INK); a.rect(c - 4, y, 8, 2, M); a.rect(c - 5, y + 2, 10, 1, CORAL)
    else:
        a.rect(c - 5, y - 5, 10, 6, CREAM); a.rect(c - 4, y - 6, 8, 1, CREAM)
        for i, n in enumerate((2, 4, 5, 4, 2)): a.rect(c - 2, y - 5 + i, n - 1, 1, INK)
        a.rect(c - 13, y + 1, 26, 4, INK); a.rect(c - 12, y + 2, 24, 2, CORAL); a.rect(c - 12, y + 2, 24, 1, '#FF9A70'); a.rect(c + 4, y + 3, 8, 1, CORALD)
    a.rect(c, y - 8, 1, 2, '#1B6442')


M = '#1B4442'


class Outfit(Outfit):
    name = 'Arcade'
    clothes = {'J': CREAM, 'l': '#FFFFFF', 'j': '#D8C7A6', 'T': VEST, 'P': '#3D5BA9', 'p': '#2C4383', 'K': CREAM}
    bare = True

    def cloth(s, a, view):
        if view == 'back':
            dye(a, 8, 2, 16, 9, VEST); dye(a, 8, 2, 2, 9, VESTL); dye(a, 21, 2, 3, 9, VESTD); dye(a, 8, 10, 16, 1, VESTD); star(a, 12, 3, Y, YD)
        elif view == 'front':
            for x0, n in ((9, 5), (20, 5)): dye(a, x0, 0, n, 6, VEST)
            dye(a, 9, 4, 14, 2, VEST); dye(a, 9, 0, 1, 6, VESTL); dye(a, 21, 1, 2, 5, VESTD); dye(a, 15, 0, 4, 5, CREAM); a.rect(11, 3, 2, 2, Y)
        elif view == 'side': dye(a, 9, 0, 11, 6, VEST); dye(a, 9, 1, 2, 5, VESTL); dye(a, 18, 1, 3, 5, CREAM)
        else: dye(a, 5, 0, 7, 3, VEST); dye(a, 21, 0, 7, 3, VESTD)

    def behind(s, a, x, y, view):
        # From the front, the ends of the knot fly out at one side.
        if view in ('front', 'bust'):
            tube(a, [(x + 4, y - 17, 1.6), (x, y - 14, 1.8), (x - 2, y - 9, 1.8)], '#FF9A70', CORAL, CORALD)
            tube(a, [(x + 4, y - 17, 1.6), (x - 1, y - 17, 1.8), (x - 5, y - 14, 1.8)], '#FF9A70', CORAL, CORALD)

    def hat(s, a, x, y, view): headband(a, x, y, view)

    leaf = (0, -7)

    def over(s, a, c, y, w, h, back): small_cap(a, c, y, back)
