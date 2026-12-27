"""The garden: a summer kimono with its sash and a paper fan; a lantern on a cane."""
from .comun import *

INDIGO, PAPER = '#3A4C8C', '#FFF6DF'
PETAL = ('#FFD3DC', '#F7A6B8', '#C76486')


def fan(a, x, y):
    """Round, of paper, stuck in the sash."""
    a.rect(x + 7, y + 13, 2, 5, INK); a.rect(x + 7, y + 13, 1, 5, '#C98A54')
    o = Art(a.w, a.h)
    for yy, x0, x1 in ellipse(x + 7.5, y + 7, 7, 6.4): o.rect(x0, yy, x1 - x0 + 1, 1, PAPER)
    a.blit(o.outline(INK), 0, 0)
    for dx, dy in ((0, -3), (3, -1), (2, 2), (-2, 2), (-3, -1)): a.rect(x + 7 + dx, y + 6 + dy, 2, 2, PETAL[1])
    a.rect(x + 7, y + 6, 2, 2, Y)


class Outfit(Outfit):
    name = 'Garden'
    clothes = {'J': INDIGO, 'l': '#6C80C4', 'j': '#28366A', 'T': PAPER, 'K': HP['S'], 'P': INDIGO, 'p': '#28366A', 'Y': CORAL, 'y': CORALD, 'z': '#C98A54', 'Z': PAPER}
    bare = True

    def cloth(s, a, view):
        cells = {'back': [(10, 5), (21, 5), (5, 6), (27, 6), (5, 10), (25, 10), (13, 4), (18, 4)], 'front': [(10, 2), (22, 2), (6, 3), (26, 3), (12, 8), (20, 8), (11, 9)], 'side': [(11, 3), (15, 4), (12, 8), (17, 8)], 'bust': [(7, 1), (24, 1), (27, 2)]}[view]
        for i, (x, y) in enumerate(cells): dye(a, x, y, 2, 1, PAPER if i % 2 else PETAL[1]); dye(a, x, y + 1, 1, 1, PAPER if i % 2 else PETAL[1])
        if view == 'back': dye(a, 8, 6, 16, 4, CORAL); dye(a, 8, 6, 16, 1, '#FF9A70'); dye(a, 21, 6, 3, 4, CORALD)
        elif view in ('front', 'side'):
            dye(a, 9, 4, 14, 3, CORAL); dye(a, 9, 4, 14, 1, '#FF9A70')
            if view == 'front':
                for i in range(4): dye(a, 14 + i, i, 2, 1, PAPER); dye(a, 19 - i, i, 1, 1, PAPER)
        else: dye(a, 11, 0, 2, 3, PAPER); dye(a, 20, 0, 2, 3, PAPER)

    def load(s, a, x, y, view):
        if view == 'back':
            fan(a, x - 1, y - 9)
            # The bow of the sash.
            grid(a, x + 6, y + 3, ["..OOOO........OOOO..", ".OlcccOO....OOccccO.", "OlcccccdOOOOdccccccO", "OlccccddOlcOddcccccO", "OlcccccdOccOdccccddO", ".OcccdOOOccOOOcdddO.", "..OOOOcdOOOOccOOOO..", "....OccdO..OccdO....", "....OOOO....OOOO...."], {'l': '#FF9A70', 'c': CORAL, 'd': CORALD})
        elif view == 'side': inked(a, x + 3, y + 2, 7, 7, lambda o: (o.rect(1, 1, 5, 5, CORAL), o.rect(1, 1, 5, 1, '#FF9A70'), o.rect(4, 3, 1, 3, CORALD)))

    def hat(s, a, x, y, view):
        # Hair up, tied with a ribbon, and a flower.
        cx = {'back': 15, 'front': 15, 'side': 9}[view]; o = Art(a.w, a.h)
        for yy, x0, x1 in ellipse(x + cx + .5, y - 3, 6, 4.6): o.rect(x0, yy, x1 - x0 + 1, 1, HAIR['H'])
        a.blit(o.outline(INK), 0, 0); a.rect(x + cx - 3, y - 6, 4, 1, HAIR['h']); a.rect(x + cx - 4, y - 5, 1, 2, HAIR['h']); a.rect(x + cx + 4, y - 4, 2, 4, HAIR['d'])
        a.rect(x + cx - 4, y, 9, 4, INK); a.rect(x + cx - 3, y + 1, 7, 2, CORAL); a.rect(x + cx - 3, y + 1, 7, 1, '#FF9A70')
        fx = {'back': 22, 'front': 22, 'side': 13}[view]
        o = Art(a.w, a.h)
        for dx, dy in ((0, -3), (3, -1), (2, 2), (-2, 2), (-3, -1)): o.rect(x + fx + dx, y + 6 + dy, 3, 3, PETAL[1]); o.px(x + fx + dx, y + 6 + dy, PETAL[0])
        a.blit(o.outline(INK), 0, 0); a.rect(x + fx, y + 6, 3, 2, Y)

    leaf = (0, -1)

    def under(s, a, c, y, w, h, back):
        # A paper lantern on a cane stuck in the ground: it does not move with it.
        x, y, h = c + 15, y + h - 18, 18
        tube(a, [(x + 4, y + h - 1, .8), (x + 4, y + 2, .8), (x + 3, y - 6, .8), (x - 1, y - 8, .8), (x - 3, y - 6, .8)], '#C98A54', '#8A5037', '#5E3430')

    def over(s, a, c, y, w, h, back):
        x, top = c + 8, y; o = Art(a.w, a.h); y = y + h - 18
        for r, n in enumerate((3, 4, 5, 5, 5, 5, 4, 3)): o.rect(x + 4 - n, y - 3 + r, n * 2, 1, CORAL if r % 3 else CORALD)
        o.rect(x + 2, y - 4, 4, 1, '#5E3430'); o.rect(x + 2, y + 5, 4, 1, '#5E3430'); a.blit(o.outline(INK), 0, 0)
        a.rect(x + 1, y - 2, 2, 4, '#FF9A70'); a.rect(x + 3, y - 1, 3, 4, YL); a.rect(x + 4, y, 1, 2, '#FFFFFF'); a.rect(x + 3, y + 7, 1, 3, Y); a.rect(x + 5, y + 7, 1, 2, Y)
        # Blossoms fallen on its head.
        y = top
        for dx, dy in ((-9, 0), (-3, -1)):
            o = Art(a.w, a.h)
            for px, py in ((0, -2), (2, -1), (1, 1), (-1, 1), (-2, -1)): o.rect(c + dx + px, y + 1 + dy + py, 2, 2, PETAL[1]); o.px(c + dx + px, y + 1 + dy + py, PETAL[0])
            a.blit(o.outline(INK), 0, 0); a.rect(c + dx, y + 1 + dy, 2, 1, Y)
