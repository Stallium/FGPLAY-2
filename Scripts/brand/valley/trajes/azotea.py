"""The rooftop: big headphones and a hooded sweatshirt, and music for two."""
from .comun import *

HOOD = ('#A57BDB', '#7A4BB5', '#56318A')


def headphones(a, cx, y, r, drop, light, base, dark, cups=(7, 10), side=False):
    """A band over the head and a cup on each ear; one cup from the side."""
    o = Art(a.w, a.h); w, h = cups
    if side:
        o.rect(cx, y - 2, 3, drop, '#4B3A5E'); o.rect(cx - 1, y, 1, drop - 2, '#8D86A0'); o.rect(cx, y - 2, 1, drop, '#8D86A0'); a.blit(o.outline(INK), 0, 0)
        inked(a, cx - 5, y + drop - 5, 12, 13, lambda o: (o.rect(2, 1, 8, 11, base), o.rect(1, 2, 10, 9, base), o.rect(2, 1, 6, 1, light), o.rect(1, 2, 1, 6, light), o.rect(9, 3, 2, 8, dark), o.rect(4, 4, 4, 5, CREAM), o.rect(5, 5, 2, 3, base))); return
    for i in range(-r, r):
        k = 1 - ((i + .5) / r) ** 2; yy = round(y + 9 - 11 * k ** .5); o.rect(cx + i, yy, 1, 3, '#8D86A0' if i < 0 else '#4B3A5E')
    for s in (-1, 1): o.rect(cx - r if s < 0 else cx + r - 3, y + 8, 3, drop - 8, '#4B3A5E')
    a.blit(o.outline(INK), 0, 0)
    for s in (-1, 1):
        x0 = cx - r - w // 2 - 1 if s < 0 else cx + r - w // 2 - 1
        inked(a, x0, y + drop - 3, w + 2, h + 2, lambda o: (o.rect(2, 1, w - 2, h, base), o.rect(1, 2, w, h - 2, base), o.rect(2, 1, w - 3, 1, light), o.rect(1, 2, 1, h - 3, light), o.rect(w - 1, 3, 2, h - 3, dark)))


class Outfit(Outfit):
    name = 'Rooftop'
    clothes = {'J': HOOD[1], 'l': HOOD[0], 'j': HOOD[2], 'T': HOOD[1], 'K': HOOD[0], 'P': '#3B3548', 'p': '#2A2536', 'Y': HOOD[2], 'y': HOOD[2], 'z': CREAM, 'Z': '#D8C7A6'}

    def cloth(s, a, view):
        if view == 'front':
            a.rect(14, 0, 6, 1, HOOD[2]); a.rect(14, 1, 1, 3, CREAM); a.rect(19, 1, 1, 4, CREAM); dye(a, 11, 4, 11, 1, HOOD[2])
            dye(a, 15, 1, 4, 4, HOOD[1])
        elif view == 'bust': dye(a, 9, 0, 14, 1, HOOD[2]); dye(a, 11, 1, 1, 2, CREAM); dye(a, 20, 1, 1, 2, CREAM)

    def load(s, a, x, y, view):
        light, base, dark = HOOD
        if view == 'back':
            # The hood, down.
            o = Art(a.w, a.h)
            for r, n in enumerate((10, 11, 11, 10, 9, 7, 4)):
                for i in range(-n, n): o.px(x + 16 + i, y - 1 + r, light if r == 0 or i == -n else dark if i > n * .5 or r > 4 else base)
            for r, n in enumerate((7, 7, 5)): o.rect(x + 16 - n, y + r, n * 2, 1, '#2A1B45')
            a.blit(o.outline(INK), 0, 0)
        elif view == 'side':
            inked(a, x + 4, y - 2, 10, 8, lambda o: (o.rect(1, 1, 7, 5, base), o.rect(2, 6, 5, 1, dark), o.rect(1, 1, 7, 1, light), o.rect(1, 2, 1, 3, light)))

    def hat(s, a, x, y, view): headphones(a, x + 16 if view != 'side' else x + 9, y, 14, 15, '#FF9A70', CORAL, CORALD, side=view == 'side')

    leaf = (0, -3)
    lift = 1

    def over(s, a, c, y, w, h, back):
        headphones(a, c, y, w // 2 + 1, 7, SEA[0], SEA[1], SEA[2], (5, 8))
        light, base, dark = HOOD; o = Art(a.w, a.h); n = w // 2
        o.rect(c - n + 1, y + h - 2, w - 2, 2, base); o.rect(c - n + 1, y + h - 2, w - 2, 1, light); o.rect(c + n - 6, y + h - 2, 5, 2, dark); a.blit(o.outline(INK), 0, 0)
        if not back: a.rect(c - 4, y + h - 2, 1, 2, CREAM); a.rect(c + 3, y + h - 2, 1, 2, CREAM)


SEA = ('#6CC9BD', '#2E9E96', '#1F746F')
