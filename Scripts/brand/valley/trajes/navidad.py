"""Christmas: the red hat and coat; antlers and a bell."""
from .comun import *

RED = ['#F2705C', '#D23B3B', '#9C2638']
FUR = ('#FFFFFF', CREAM, '#D8C7A6')


def red_hat(a, x, y):
    tube(a, [(x + 15.5, y + 9, 11.5), (x + 15, y + 4, 9.6), (x + 11, y, 7), (x + 5, y - 2, 4.6), (x, y + 1, 3), (x - 2, y + 6, 2)], *RED, foot=y + 11)
    puff(a, x - 3, y + 9, 3, *FUR)
    a.rect(x + 2, y + 10, 28, 6, INK); a.rect(x + 1, y + 11, 30, 4, INK); a.rect(x + 3, y + 11, 26, 4, CREAM); a.rect(x + 3, y + 11, 26, 1, '#FFFFFF'); a.rect(x + 2, y + 12, 28, 2, CREAM)
    for i in range(3, 29, 5): a.rect(x + i, y + 14, 3, 1, '#D8C7A6')
    a.rect(x + 24, y + 13, 6, 1, '#D8C7A6')


class Outfit(Outfit):
    name = 'Christmas'
    clothes = {'J': RED[1], 'l': RED[0], 'j': RED[2], 'T': CREAM, 'K': CREAM, 'P': RED[1], 'p': RED[2], 'Y': INK, 'y': INK, 'z': '#4B3A5E', 'Z': '#8D86A0'}
    bare = True
    glove = ('#54B04A', '#1B6442')

    def cloth(s, a, view):
        if view == 'back':
            dye(a, 8, 1, 16, 3, CREAM); dye(a, 9, 3, 14, 1, '#D8C7A6'); dye(a, 15, 4, 2, 6, CREAM); a.rect(8, 7, 16, 2, INK); dye(a, 2, 8, 5, 1, CREAM); dye(a, 25, 8, 5, 1, CREAM); dye(a, 8, 10, 16, 1, CREAM)
            a.rect(14, 6, 4, 4, INK); a.rect(15, 7, 2, 2, Y)
        elif view == 'front':
            dye(a, 9, 0, 14, 1, CREAM); dye(a, 14, 0, 5, 6, CREAM); a.rect(14, 5, 5, 3, INK); a.rect(15, 5, 3, 3, Y); a.rect(16, 6, 1, 1, INK); dye(a, 4, 4, 4, 1, CREAM); dye(a, 25, 4, 4, 1, CREAM)
        elif view == 'side': dye(a, 10, 0, 10, 1, CREAM); dye(a, 18, 1, 2, 5, CREAM)
        else: dye(a, 9, 0, 14, 3, CREAM); dye(a, 9, 2, 14, 1, '#D8C7A6')

    def hat(s, a, x, y, view): red_hat(a, x, y)

    leaf = (0, -1)
    lift = 2

    def under(s, a, c, y, w, h, back):
        wood = ('#C98A54', '#8A5037', '#5E3430')
        for side in (-1, 1):
            f = lambda d: c - .5 + side * d
            tube(a, [(f(5), y + 2, 1.2), (f(8), y - 4, 1.2), (f(13), y - 7, 1), (f(14), y - 12, .8)], *wood); tube(a, [(f(8), y - 4, 1), (f(6), y - 9, .8)], *wood); tube(a, [(f(12), y - 6, .9), (f(17), y - 7, .7)], *wood)
            tube(a, [(f(9), y + 4, 2), (f(14), y + 4, 2), (f(16), y + 6, 1)], *wood)

    def over(s, a, c, y, w, h, back):
        n = w // 2; band(a, c - n + 1, y + h - 1, w - 2, 2, *RED)
        if not back: inked(a, c - 4, y + h - 4, 8, 7, lambda o: (o.rect(2, 1, 4, 4, Y), o.rect(1, 3, 6, 2, Y), o.rect(2, 1, 1, 3, YL), o.rect(5, 2, 1, 3, YD), o.rect(3, 5, 2, 1, INK)))
