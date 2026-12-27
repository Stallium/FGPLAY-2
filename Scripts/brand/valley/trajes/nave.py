"""The spaceship: a suit with its helmet, and the critter in a bubble of its own."""
from .comun import *

WHITE, SHADE, DEEP = '#F4F7FA', '#C3CEDB', '#8D9BB0'


class Outfit(Outfit):
    name = 'Spaceship'
    clothes = {'J': '#E3E9F0', 'l': '#FFFFFF', 'j': '#B4C0CF', 'T': CORAL, 'K': '#E3E9F0', 'k': SHADE, 'P': '#D3DBE5', 'p': '#A7B4C5', 'Y': CORAL, 'y': CORALD, 'z': '#8D9BB0', 'Z': '#D3DBE5'}
    glove = (CORAL, CORALD)
    neck = True
    arms_over = True

    def cloth(s, a, view):
        if view == 'front':
            a.rect(12, 2, 9, 4, INK); a.rect(13, 3, 7, 2, '#4B5A78'); a.px(14, 3, CORAL); a.px(16, 3, Y); a.px(18, 3, '#54B04A'); a.rect(13, 4, 7, 1, '#6F819F')
        elif view == 'back': dye(a, 3, 6, 5, 1, CORAL); dye(a, 24, 6, 5, 1, CORAL)
        elif view == 'side': dye(a, 17, 2, 3, 3, '#4B5A78')

    def load(s, a, x, y, view):
        if view == 'back':
            # What keeps the air coming.
            o = Art(a.w, a.h); o.rect(x + 8, y - 1, 16, 12, SHADE); o.rect(x + 8, y - 1, 16, 1, WHITE); o.rect(x + 8, y - 1, 1, 12, WHITE); o.rect(x + 21, y, 3, 11, DEEP); a.blit(o.outline(INK), 0, 0)
            a.rect(x + 10, y + 1, 4, 7, INK); a.rect(x + 11, y + 2, 2, 5, '#6CC9BD'); a.rect(x + 11, y + 4, 2, 3, TEAL); a.rect(x + 16, y + 2, 2, 2, CORAL); a.rect(x + 19, y + 2, 2, 2, Y); a.rect(x + 16, y + 5, 5, 1, DEEP); a.rect(x + 16, y + 7, 5, 1, DEEP)
        elif view == 'side':
            o = Art(a.w, a.h); o.rect(x + 2, y, 8, 9, SHADE); o.rect(x + 2, y, 8, 1, WHITE); o.rect(x + 2, y, 1, 9, WHITE); o.rect(x + 8, y + 1, 2, 8, DEEP); a.blit(o.outline(INK), 0, 0); a.rect(x + 4, y + 3, 2, 2, CORAL)

        # The helmet belongs to the suit: the head moves inside.
        down = {'back': 0, 'side': 0, 'front': 2, 'bust': 2}[view]; glass(a, x + 15.5, y - 13.5 + down, 18.5, cut=y - 1 + down // 2)
        band(a, x + 5, y - 1 + down // 2, 22, 2, WHITE, SHADE, DEEP); a.rect(x + 14, y - 1 + down // 2, 4, 2, CORAL)

    lift = 4

    def over(s, a, c, y, w, h, back):
        glass(a, c - .5, y + 6, 17.5, cut=y + h)
        o = Art(a.w, a.h); o.rect(c - 13, y + h - 1, 26, 4, SHADE); o.rect(c - 14, y + h, 28, 2, SHADE); o.rect(c - 13, y + h - 1, 26, 1, WHITE); o.rect(c + 6, y + h, 7, 3, DEEP); a.blit(o.outline(INK), 0, 0)
        for i, color in zip((-10, -5, 0, 5), (CORAL, Y, '#54B04A', CORAL)): a.rect(c + i, y + h + 1, 2, 1, color)
