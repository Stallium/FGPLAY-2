"""The cabin: a woollen hat, a scarf and a lumberjack's shirt."""
from .comun import *

WOOL = ('#6CC9BD', '#2E9E96', '#1F746F')


def woolly(a, x, y):
    light, base, dark = YL, Y, YD
    puff(a, x + 16, y - 3, 4, '#FFFFFF', CREAM, '#D8C7A6'); dome(a, x, y, light, base, dark, last=13)
    for i in range(5, 27):
        z = abs((i % 6) - 3); dye(a, x + i, y + 5 + z, 1, 2, CREAM if i < 21 else '#E3D3AE')
    a.rect(x + 3, y + 10, 26, 6, INK); a.rect(x + 2, y + 11, 28, 4, INK); a.rect(x + 3, y + 11, 26, 4, CORAL); a.rect(x + 3, y + 11, 26, 1, '#FF9A70')
    for i in range(3, 29, 3): a.rect(x + i + 2, y + 11, 1, 4, CORALD)


def scarf(a, x, y, w, tail, length=8):
    """Round the neck, with one end hanging: w wide, `tail` from its left."""
    light, base, dark = WOOL
    o = Art(a.w, a.h); o.rect(x + 1, y, w - 2, 4, base); o.rect(x, y + 1, w, 2, base); o.rect(x + 1, y, w - 2, 1, light)
    for i in range(3, w - 2, 5): o.rect(x + i, y + 1, 2, 3, CREAM)
    o.rect(x + w - 4, y + 1, 3, 3, dark); a.blit(o.outline(INK), 0, 0)
    if tail is None: return
    o = Art(a.w, a.h); tx = x + tail; o.rect(tx, y + 2, 5, length, base); o.rect(tx, y + 2, 1, length, light); o.rect(tx + 4, y + 2, 1, length, dark)
    for k in range(2, length, 4): o.rect(tx, y + 2 + k, 5, 2, CREAM)
    for i in (0, 2, 4): o.px(tx + i, y + 2 + length, base)
    a.blit(o.outline(INK), 0, 0)


class Outfit(Outfit):
    name = 'Cabin'
    clothes = {'J': '#D9502F', 'l': '#F2805A', 'j': '#A93A28', 'T': '#D9502F', 'K': '#D9502F', 'P': '#6B4F3A', 'p': '#523A2C', 'Y': '#6B4F3A', 'y': '#523A2C', 'z': '#A8683F', 'Z': '#E9E2D0'}
    bare = True
    neck = True

    def cloth(s, a, view):
        last = {'back': 9, 'front': 6, 'side': 6, 'bust': 3}[view]
        for yy in range(last):
            for xx in range(32):
                if a.a[yy, xx, 3] and tuple(a.a[yy, xx, :3]) in (hx('#D9502F'), hx('#F2805A'), hx('#A93A28')):
                    if xx % 4 == 1 and yy % 4 == 1: a.px(xx, yy, '#4A2430')
                    elif xx % 4 == 1 or yy % 4 == 1: a.px(xx, yy, '#8E2F2A')

    def load(s, a, x, y, view):
        if view == 'back': scarf(a, x + 6, y - 1, 20, 12, 7)
        elif view == 'front': scarf(a, x + 6, y - 1, 21, 3, 7)
        elif view == 'side': scarf(a, x + 8, y - 1, 13, 1, 8)
        else: scarf(a, x + 5, y - 2, 22, None)

    def hat(s, a, x, y, view): woolly(a, x, y)

    leaf = (0, -2)
    lift = 2

    def over(s, a, c, y, w, h, back):
        # Earmuffs, and a scarf of its size.
        o = Art(a.w, a.h); r = w // 2
        for i in range(-r + 1, r - 1):
            k = 1 - (i / r) ** 2; yy = round(y + 5 - 7 * k ** .5); o.rect(c + i, yy, 1, 2, Y)
        a.blit(o.outline(INK), 0, 0)
        for side in (-1, 1): puff(a, c - 1 + side * (r + 1) + (side < 0), y + 8, 4, '#FFB08C', CORAL, CORALD)
        light, base, dark = WOOL; o = Art(a.w, a.h); n = w // 2
        o.rect(c - n, y + h - 2, w, 3, base); o.rect(c - n, y + h - 2, w, 1, light); o.rect(c + n - 5, y + h - 1, 5, 2, dark)
        for i in range(-n + 2, n - 1, 5): o.rect(c + i, y + h - 2, 2, 3, CREAM)
        a.blit(o.outline(INK), 0, 0)
