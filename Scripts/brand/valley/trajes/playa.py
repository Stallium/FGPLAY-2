"""The beach: a straw hat, a flowery shirt and floats for both."""
from .comun import *

SEA, SEAL, SEAD = '#2E9E96', '#6CC9BD', '#1F746F'
STRAW = ['#FFE9A8', '#EFC562', '#C78F35']
FLOAT = [('#FF9A70', CORAL, CORALD), ('#FFFFFF', CREAM, '#D8C7A6')]


def flowers(a, cells):
    for i, (x, y) in enumerate(cells):
        c = (CREAM, '#FFE08A', '#F7A6B8')[i % 3]
        for dx, dy in ((0, 0), (1, 0), (0, 1), (1, 1)): dye(a, x + dx, y + dy, 1, 1, c)
        dye(a, x - 1, y, 1, 1, c); dye(a, x + 1, y + 2, 1, 1, c) if i % 2 else None; dye(a, x, y, 1, 1, CORAL)


def straw_hat(a, x, y):
    light, base, dark = STRAW; o = Art(a.w, a.h)
    for yy, x0, x1 in ellipse(x + 15.5, y + 12, 20, 4.6):
        for xx in range(x0, x1 + 1): o.px(xx, yy, light if yy < y + 10 else dark if yy > y + 14 or (xx * 3 + yy) % 7 == 0 else base)
    a.blit(o.outline(INK), 0, 0)
    for xx in (x - 3, x + 3, x + 24, x + 33): a.px(xx, y + 16 - (1 if xx in (x - 3, x + 33) else 0), base)
    dome(a, x, y, light, base, dark, last=9, lift=1, grow=-1)
    for r in range(2, 6, 2):
        for i in range(7, 25, 3): dye(a, x + i + r % 4 // 2, y + r, 2, 1, dark if i > 19 else '#DDAE4B')
    a.rect(x + 5, y + 6, 22, 4, CORAL); a.rect(x + 5, y + 6, 22, 1, '#FF9A70'); a.rect(x + 20, y + 7, 7, 3, CORALD); a.rect(x + 4, y + 10, 24, 1, '#B07B2A')
    a.px(x + 4, y + 10, INK); a.px(x + 27, y + 10, INK)


def parasol(a, x, y):
    """The little umbrella of a cold drink."""
    for i in range(9): a.px(x - i // 3, y + i, '#8A5037')
    o = Art(a.w, a.h)
    for r, n in enumerate((1, 3, 5, 6, 7)):
        for i in range(-n, n + 1): o.px(x + i, y - 5 + r, ('#FFE08A' if (i + 14) // 3 % 2 else '#E86A9C'))
    o.outline(INK); a.blit(o, 0, 0); a.px(x, y - 6, YD)


class Outfit(Outfit):
    name = 'Beach'
    clothes = {'J': SEA, 'l': SEAL, 'j': SEAD, 'T': SEAL, 'P': CORAL, 'p': CORALD, 'Y': SEAD, 'y': SEAD, 'K': HP['S'], 'z': '#E3AE72', 'Z': '#FFF6DF'}
    skinny = True

    def behind(s, a, x, y, view):
        if view in ('back', 'front'): ring(a, x + 15.5, y + (7 if view == 'back' else 4), 18.5, 5.5, 5, FLOAT)
        elif view == 'side': ring(a, x + 14.5, y + 4, 15, 5, 5, FLOAT)

    def cloth(s, a, view):
        flowers(a, {'back': [(10, 4), (15, 5), (20, 4), (4, 5), (27, 5), (13, 2), (18, 2)], 'front': [(10, 2), (21, 3), (7, 2), (12, 5), (25, 2)], 'side': [(11, 2), (15, 4), (17, 1), (10, 5)], 'bust': [(6, 0), (10, 1), (23, 0), (27, 1)]}[view])
        if view == 'back': dye(a, 2, 7, 6, 2, HP['S']); dye(a, 24, 7, 6, 2, HP['s'])
        if view == 'front': dye(a, 4, 4, 4, 2, HP['S']); dye(a, 25, 4, 4, 2, HP['S'])

    def load(s, a, x, y, view):
        if view == 'back':
            o = Art(a.w, a.h); ring(o, x + 15.5, y + 7, 18.5, 5.5, 5, FLOAT, 'near'); wipe = o.a[:, x + 24:x + 30]; wipe[:] = 0; o.a[:, x + 2:x + 8] = 0; a.blit(o, 0, 0)
        elif view == 'front':
            o = Art(a.w, a.h); ring(o, x + 15.5, y + 4, 18.5, 5.5, 5, FLOAT, 'near'); a.blit(o, 0, 0)
        elif view == 'side': ring(a, x + 14.5, y + 4, 15, 5, 5, FLOAT, 'near')

    def hat(s, a, x, y, view):
        straw_hat(a, x, y)
        if view == 'front':
            # The sunglasses wait on the hat.
            a.rect(x + 7, y + 4, 18, 1, INK)
            for x0 in (8, 17): a.rect(x + x0, y + 4, 7, 5, INK); a.rect(x + x0 + 1, y + 5, 5, 3, '#3D6FB5'); a.rect(x + x0 + 1, y + 5, 2, 1, '#BFE8F5')

    leaf = (-5, 0)
    lift = 3

    def under(s, a, c, y, w, h, back): ring(a, c - .5, y + h - 2.5, 16, 4.6, 5, FLOAT[::-1], parts=8)

    def over(s, a, c, y, w, h, back):
        parasol(a, c + 9, y - 4); ring(a, c - .5, y + h - 2.5, 16, 4.6, 5, FLOAT[::-1], 'near', 8)
