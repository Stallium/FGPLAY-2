"""What the open-air places share: the sun, the moon and the clouds."""
from .comun import *


def orb(t):
    """The sun, or the moon with its seas, and a woven halo."""
    R = 11; a = Art(2 * R + 9, 2 * R + 9); c = R + 4; body, rim = TIMES[t]['sun']
    for y in range(-R - 4, R + 5):
        for x in range(-R - 4, R + 5):
            d = x * x + y * y
            if d <= R * R: a.px(c + x, c + y, body)
            elif d <= (R + 3) ** 2 and (x + y) % 2 == 0: a.px(c + x, c + y, rim)
    if t == 'noche':
        for x, y, q in ((-4, -3, 3), (3, 2, 2), (2, -6, 1), (-2, 5, 2)): disc(a, c + x, c + y, q, '#D9D3C8')
    return a


def drawings():
    for t, name in HOURS.items():
        yield f'SkyOrb{name}', orb(t)
        for size, w, seed in (('Small', 26, 4), ('Medium', 44, 21), ('Large', 66, 9)): yield f'SkyCloud{size}{name}', cropped(cloud(w, seed, TIMES[t]['cloud']))
