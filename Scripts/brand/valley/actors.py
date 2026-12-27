"""The hero and the critter in motion, frame by frame, in any clothes.

Every frame of an actor shares one canvas and stands on its bottom edge, so
the app only swaps pictures. PLACE is what the still drawings took up, which
is the room the app keeps for them; around it there is space for raised arms,
hats and wings. HERO_X and CRITTER_X are where that place starts.

The frames of one outfit go together in a sheet (`sheet`), always in the same
order: the app only opens the one of the place it is in.
"""
import art
import trajes
from art import *
from trajes.comun import bare

HERO = (56, 64); HERO_X = 12
CRITTER = (44, 44); CRITTER_X = 10
PLACE = {'hero': (32, 38), 'standing': (32, 41), 'portrait': (38, 38), 'critter': (24, 26)}


def part(a, x, y, w, h):
    """A piece cut out of a drawing."""
    o = Art(w, h); o.a[:] = a.a[y:y + h, x:x + w]; return o


def wipe(a, x, y, w, h): a.a[y:y + h, x:x + w] = 0


# ---------------------------------------------------------------- the hero
PROFILE = [
    "............OOOOOOOO............",
    "..........OOLLLLLLLLOO..........",
    "........OOLLYYYYYYYYYYOO........",
    ".......OLLYYYYYYYYYYYYyyO.......",
    "......OLYYYYYYYYYYYYYWWyyO......",
    ".....OLYYYYYYYYYYYYYWWWWyyO.....",
    ".....OLYYYYYYYYYYYYYWDWWyyO.....",
    "....OLYYYYYYYYYYYYYYWDDWWyyO....",
    "....OLYYYYYYYYYYYYYYWDDWWyyO....",
    "....OYYYYYYYYYYYYYYYWDWWyyyO....",
    "....OYYYYYYYYYYYYYYYWWWWyyyO....",
    "....OYYYYYYYYYYYYYYYYWWyyyyO....",
    "....OYYYYYYYYYYYYYYYYyyyyyyOOO..",
    "....OyYYYYYYVVVVVVVVVVVVVVVVVVO.",
    "....OOyyyVvvvvvvvvvvvvvvvvvvvvO.",
    "...OHHOOOOOOOOOOOOOOOOOOOOOOOO..",
    "..OHHhHHHHHhHHSSSSSSSSSSSsO.....",
    "..OHhhHHHHHHHSSSSSSSSSSSSSO.....",
    "..OHHHhHHHhHSssSSSSSSEESSSO.....",
    "..OHHHHHhHHHSRSsSSSSSEWSSSSO....",
    "...OHHHHHHHHSssSSSSSSEESSSSO....",
    "...OOHHHHHHHHSSSSSSSSEESSSO.....",
    ".....OOHHHHHHHSSSRRSSSSSMO......",
    ".......OOOHHHHSSSSSSSSSSSO......",
    "..........OOOOOSSSSSSSOOO.......",
]


def back_head(o):
    return bare('back', o.hair) if o.bare else sprite(sitting_rows()[:25], {**HP, **o.hair})


def side_head(o):
    a = sprite(PROFILE, {**HP, **o.hair})
    if o.bare: wipe(a, 0, 0, 32, 16); a.blit(bare('side', o.hair), 0, 0)
    return a


def front_head(o, face='smile'):
    a = sprite(standing_rows()[:27], {**HP, **o.hair})
    if o.bare: wipe(a, 0, 0, 32, 18); a.blit(bare('front', o.hair, o.fringe), 0, 0)
    if face == 'glad':
        for ex in (9, 20):
            a.rect(ex - 1, 19, 4, 4, HP['S'])
            for x, y in ((0, 21), (1, 20), (2, 21)): a.px(ex + x, y, INK)
        a.rect(12, 23, 8, 3, HP['S']); a.rect(13, 23, 6, 1, INK); a.rect(14, 24, 4, 1, HP['M']); a.rect(14, 25, 4, 1, HP['R'])
    return a


def body(o, view):
    """The body in its clothes: 32 wide, 13 tall from the back and 14 otherwise."""
    rows = {'back': sitting_rows()[25:], 'front': standing_rows()[27:], 'side': SIDE}[view]; pal = {**HP, **o.clothes}
    if o.glove: pal['S'], pal['s'] = o.glove
    a = sprite([r.ljust(32, '.') for r in rows], pal); o.cloth(a, view); return a


def sleeve(a, o, x0, y0, x1, y1, w=6, dark=False):
    """An arm between two points, drawn as a sleeve with its outline."""
    n = max(abs(y1 - y0), abs(x1 - x0), 1); s = Art(a.w, a.h); pal = {**HP, **o.clothes}
    for i in range(n + 1):
        t = i / n; x, y = round(x0 + (x1 - x0) * t), round(y0 + (y1 - y0) * t); base, edge = ('j', 'J') if dark else ('J', 'l')
        if o.skinny and t > .4: base, edge = ('s', 'S') if dark else ('S', 'S')
        s.rect(x, y, w - 2, 2, pal[base]); s.px(x, y, pal[edge])
    a.blit(s.outline(INK), 0, 0)


def hand(a, o, x, y):
    light, dark = o.glove or (HP['S'], HP['s'])
    s = Art(a.w, a.h); s.rect(x, y, 4, 4, light); s.px(x + 3, y + 3, dark); s.px(x + 3, y + 2, dark); a.blit(s.outline(INK), 0, 0)


def pad(on=0):
    """The controller, seen when it goes up in the air."""
    a = Art(16, 10); a.rect(1, 1, 14, 7, CREAM); a.rect(0, 3, 16, 4, CREAM); a.rect(1, 7, 4, 2, CREAM); a.rect(11, 7, 4, 2, CREAM); a.outline(INK)
    a.rect(3, 3, 1, 3, INK); a.rect(2, 4, 3, 1, INK); a.px(11, 3 + on, CORAL); a.px(13, 4, Y); a.px(11, 5, TEAL); return a


def seated(o, head=(0, 0), left=(0, 0), right=(0, 0), looks='away', arms=True):
    """Sitting on the grass, from behind."""
    a = Art(*HERO); torso = body(o, 'back'); by = HERO[1] - torso.h
    for (dx, dy), x0 in ((left, 2), (right, 24)):
        if arms and (dx or dy):
            arm = part(torso, x0, 4, 6, 5); wipe(torso, x0, 4, 6, 5)
            # The side of the body stays where it was.
            for y in range(4, 9): torso.px(7 if x0 == 2 else 24, y, INK)
            torso.blit(arm, x0 + dx, 4 + dy)
            # No gap at the shoulder nor over the knee.
            row = 0 if dy > 0 else 4
            if dy: torso.blit(part(arm, 0, row, 6, 1), x0 + dx, 4 if dy > 0 else 8)
    if not arms:
        for x0 in (2, 24): wipe(torso, x0, 3, 6, 6)
        for y in range(2, 9): torso.px(7, y, INK); torso.px(24, y, INK)
    hx_, hy = HERO_X + head[0], by - 25 + head[1]
    o.behind(a, HERO_X, by, 'back'); a.blit(torso, HERO_X, by); under = looks == 'aside' and not o.neck
    # Nothing on the back hides the face when it turns.
    if under: o.load(a, HERO_X, by, 'back')
    a.blit(back_head(o) if looks == 'away' else side_head(o), hx_, hy)
    if not under: o.load(a, HERO_X, by, 'back')
    o.hat(a, hx_, hy + (2 if looks == 'away' else 0), 'back' if looks == 'away' else 'side'); return a


def cheer(o, up=0):
    """Both arms in the air, the controller in one hand."""
    a = Art(*HERO); torso = seated(o, arms=False); f = HERO[1]
    if o.arms_over: a.blit(torso, 0, 0)
    for x0, x1, dark in ((4, -5, False), (24, 33, True)): sleeve(a, o, HERO_X + x0, f - 14, HERO_X + x1, f - 32 - up, 6, dark)
    a.blit(pad(), HERO_X + 24, f - 45 - up); hand(a, o, HERO_X - 5, f - 37 - up); hand(a, o, HERO_X + 32, f - 37 - up)
    if not o.arms_over: a.blit(torso, 0, 0)
    return a


def scratch(o, k=0):
    """One hand on the back of the neck."""
    a = seated(o); f = HERO[1]; sleeve(a, o, HERO_X + 27, f - 14, HERO_X + 30, f - 20, 6, True); sleeve(a, o, HERO_X + 30, f - 20, HERO_X + 26 + k, f - 23, 6, True); hand(a, o, HERO_X + 23 + k, f - 26 + (k % 2)); return a


def upright(o, face='smile', arms='down'):
    """Standing and looking at us."""
    a = Art(*HERO); torso = body(o, 'front'); ox, by = HERO_X, HERO[1] - torso.h; oy = by - 27; o.behind(a, ox, by, 'front')

    def raised():
        sleeve(a, o, ox + 6, oy + 29, ox - 3, oy + 7, 6); sleeve(a, o, ox + 22, oy + 29, ox + 31, oy + 7, 6, True); hand(a, o, ox - 3, oy + 2); hand(a, o, ox + 31, oy + 2)
    if arms == 'up':
        wipe(torso, 3, 1, 6, 7); wipe(torso, 23, 1, 7, 7)
        for y in range(1, 7): torso.px(8, y, INK); torso.px(22 if y > 1 else 23, y, INK)
        if not o.arms_over: raised()
    a.blit(torso, ox, by); a.blit(front_head(o, face), ox, oy); o.load(a, ox, by, 'front'); o.hat(a, ox, oy, 'front')
    if arms == 'up' and o.arms_over: raised()
    return a


def portrait(o):
    """The bust, for the frame of the pause menu."""
    a = Art(*PLACE['portrait']); pal = {**HP, **o.clothes}; o.behind(a, 3, 35, 'bust')
    shoulders = sprite([r.ljust(32, '.') for r in hero_rows()[29:]], pal); o.cloth(shoulders, 'bust'); a.blit(shoulders, 3, 35)
    a.blit(front_head(o), 3, 8); o.load(a, 3, 35, 'bust'); o.hat(a, 3, 8, 'front'); return a


SIDE = [
    "..........OOOJJJJJJOO...........",
    ".........OlJJJJJJJJKKO..........",
    "........OlJJJJJJJJJJKO..........",
    "........OJJJJJJJJJJJJO..........",
    "........OJJJJJJJJJJJJO..........",
    "........OJJJJJJJJJJJjO..........",
    "........OYYYYYYYYYYyyO..........",
    ".........OPPPPPPPPPpO...........",
    ".........OPPPPPPPPPpO...........",
    ".........OPPPPOPPPPpO...........",
    ".........OOOOOOOOOOOOO..........",
    ".........OzzzzZOzzzzZOO.........",
    ".........OzzzzZZOzzzzZZO........",
    ".........OOOOOOOOOOOOOOO........",
]


def sideways(o, reach=0):
    """Standing in profile, one arm stretched towards the console."""
    a = Art(*HERO); torso = body(o, 'side'); by = HERO[1] - torso.h; o.behind(a, HERO_X, by, 'side')
    a.blit(torso, HERO_X, by); a.blit(side_head(o), HERO_X, by - 24); o.load(a, HERO_X, by, 'side'); o.hat(a, HERO_X, by - 24, 'side')
    y = by + 3; sleeve(a, o, HERO_X + 14, y, HERO_X + 25, y - 1 + reach, 6); hand(a, o, HERO_X + 29, y - 2 + reach); return a


# ---------------------------------------------------------------- the critter
B, M, L = '#0F2B2B', '#1B4442', '#2C6660'
LEAF = {'g': '#1B6442', 'd': '#2E8B49', 'm': '#54B04A', 'l': '#8FD04E', 'w': '#C8E86B'}
LEAVES = {
    'still': ["........wl", ".ml...lmd.", "lmd..md...", "dd.dmdd...", "....g.....", "....g....."],
    'left': ["..........", ".ml....wl.", "lmd..lmmd.", "dd.dmdd...", "...g......", "....g....."],
    'right': ["........wl", "ml....lmd.", "lmd..md...", ".ddmdd....", ".....g....", "....g....."],
    'droop': ["..........", "..........", ".mmd..mml.", "lmdddddmmw", "ld..g...dl", "....g....."],
    'up': [".l......w.", "lmd....lm.", ".md...md..", "..ddmdd...", "....g.....", "....g....."],
}


def ball(stretch=0):
    """The round body without a face; stretch makes it taller or flatter."""
    rows = mir(["............", "......bbbbbb", "....bbmmmmmm", "...bmmmmmmmm", "..bmmlmmmmmm", "..bmlmmmmmmm", ".bmmmmmmmmmm", ".bmlmmmmmmmm", ".bmmmmmmmmmm", ".bmmmmmmmmmm",
                "bmmmmmmmmmmm", "bmmmmmmmmmmm", "bmmmmmmmmmmm", "bmmmmmmmmmmm", "bmmmmmmmmmmm", "bmmmmmmmmmmm", ".bmmmmmmmmmm", ".bbmmmbmmmmm", "..bbbbbbbbbb"])[1:]
    if stretch > 0:
        for _ in range(stretch): rows.insert(8, rows[8])
        rows = [r[1:12] + r[13:] if 9 < i else r[1:12] + r[13:] for i, r in enumerate(rows)]
    for _ in range(-stretch): del rows[6]
    if stretch < 0: rows = [r[:12] + r[11] * 2 + r[12:] for r in rows]
    return sprite(rows, {'b': B, 'm': M, 'l': L})


def moss(o, look='left', leaf='still', stretch=0, mouth='shut', lids='open', back=False):
    a = Art(*CRITTER); fur = ball(stretch); x = (CRITTER[0] - fur.w) // 2; y = CRITTER[1] - fur.h - o.lift; c = x + fur.w // 2; e = y + 5 - (1 if stretch < 0 else 0); size = (fur.w, fur.h)
    o.under(a, c, y, *size, back); a.blit(fur, x, y); o.coat(a, c, y, *size, back)
    if back:
        # Seen from behind: only a tuft of tail and two folds of fur.
        for dx, dy in ((-3, 8), (-2, 9), (-1, 10), (0, 10), (1, 9), (2, 8)): a.px(c + dx, e + dy, B)
        a.rect(c - 2, e + 6, 4, 3, L); a.px(c - 3, e + 7, L); a.px(c + 2, e + 7, L); a.rect(c - 1, e + 5, 2, 1, L)
    else:
        for side in (-1, 1):
            ex = c - 7 if side < 0 else c + 1
            if lids == 'open' or lids == 'wide':
                a.rect(ex + 1, e, 4, 7, CREAM); a.rect(ex, e + 1, 6, 5, CREAM)
                dx, dy = {'left': (0, 0), 'right': (3, 0), 'ahead': (2, 0), 'up': (1, -1), 'down': (1, 1)}[look]
                if lids == 'wide': a.rect(ex + 2, e + 2, 2, 3, INK); a.px(ex + 2, e + 2, '#FFFFFF')
                else: a.rect(ex + 1 + dx - (1 if look == 'right' else 0), e + 2 + dy, 2, 4 if look != 'down' else 3, INK); a.px(ex + 1 + dx - (1 if look == 'right' else 0), e + 2 + dy, '#FFFFFF')
            elif lids == 'shut': a.rect(ex, e + 4, 6, 1, CREAM)
            elif lids == 'glad':
                for px, py in ((0, 4), (1, 3), (2, 2), (3, 2), (4, 3), (5, 4)): a.px(ex + px, e + py, CREAM); a.px(ex + px, e + py + 1, CREAM)
        for px in (c - 8, c + 7): a.px(px, e + 8, '#C96C6C')
        if mouth == 'shut': a.rect(c - 2, e + 8, 4, 1, B)
        elif mouth == 'open': a.rect(c - 2, e + 8, 4, 1, INK); a.rect(c - 2, e + 9, 4, 1, '#C96C6C')
        elif mouth == 'oh': a.rect(c - 1, e + 8, 2, 2, INK)
        elif mouth == 'chew': a.rect(c - 1, e + 8, 3, 1, B); a.px(c - 2, e + 7, B)
    a.blit(sprite(LEAVES[leaf], LEAF), c - 5 + o.leaf[0], y - 6 + o.leaf[1]); o.over(a, c, y, *size, back); return a


# ---------------------------------------------------------------- balloons
GLYPHS = {
    'Note': (["...n.", "...nn", "...n.", ".nnn.", ".nn.."], {'n': TEAL}),
    'Heart': ([".h.h.", "hwhhh", "hhhhh", ".hhh.", "..h.."], {'h': '#E8506A', 'w': '#FFC9D2'}),
    'Alert': (["..a..", "..a..", "..a..", ".....", "..a.."], {'a': CORALD}),
    'Ask': ([".qqq.", "...q.", "..q..", ".....", "..q.."], {'q': '#3D5BA9'}),
    'Sleep': (["zzzz...", "..z....", ".z.....", "zzzz.yy", "....yy."], {'z': '#3D5BA9', 'y': '#8FA6DD'}),
    'Dots': ([".....", ".....", "d.d.d", ".....", "....."], {'d': INK}),
    'Star': (["..s..", ".sss.", "sssss", ".sss.", ".s.s."], {'s': YD}),
}


def balloon(name):
    rows, pal = GLYPHS[name]; a = Art(15, 16); a.rect(2, 1, 11, 11, CREAM); a.rect(1, 2, 13, 9, CREAM); a.rect(6, 12, 3, 1, CREAM); a.px(7, 13, CREAM); a.outline(INK); a.rect(2, 10, 11, 1, '#E3D3AE'); a.rect(1, 10, 1, 1, '#E3D3AE')
    a.blit(sprite(rows, pal), 7 - len(rows[0]) // 2, 4); return a


# ---------------------------------------------------------------- the console
def deck(state='empty'):
    """The console on the grass that swallows the cartridges."""
    a = Art(46, 24); y = 6 + (1 if state == 'press' else 0)
    a.rect(0, y + 3, 46, 21 - y, INK); a.rect(1, y + 1, 44, 22 - y, INK); a.rect(2, y + 2, 42, 5, '#FFFDF3'); a.rect(1, y + 7, 44, 14 - y, CREAM); a.rect(1, 19, 44, 3, '#D8C7A6'); a.rect(1, y + 7, 44, 1, '#D8C7A6')
    a.rect(9, y + 2, 28, 4, INK); a.rect(10, y + 3, 26, 2, '#4B3A5E')
    a.rect(4, y + 10, 5, 3, CORAL); a.rect(4, y + 10, 5, 1, '#FFC9A8'); a.rect(11, y + 10, 2, 2, '#54B04A' if state != 'empty' else '#8D7F86')
    for x in (28, 36): a.rect(x, y + 9, 6, 5, INK); a.rect(x + 1, y + 10, 4, 3, '#4B3A5E')
    a.rect(4, 23, 6, 1, INK); a.rect(36, 23, 6, 1, INK); return a


def spark(k):
    a = Art(15, 15); c = 7
    if k == 0: cells = [(0, 0), (1, 0), (-1, 0), (0, 1), (0, -1)]
    elif k == 1: cells = [(d * s, 0) for d in (2, 3, 4) for s in (1, -1)] + [(0, d * s) for d in (2, 3, 4) for s in (1, -1)] + [(2, 2), (-2, 2), (2, -2), (-2, -2)]
    else: cells = [(6 * s, 0) for s in (1, -1)] + [(0, 6 * s) for s in (1, -1)] + [(4, 4), (-4, 4), (4, -4), (-4, -4)]
    for x, y in cells: a.px(c + x, c + y, YL if k else '#FFFFFF')
    return a


# ---------------------------------------------------------------- the picture
GREYS = ['#1B1726', '#3B3548', '#6A6478', '#9C97A6', '#D6D2DA']


def snow(seed, w=200, h=150):
    """No signal: rows of grey dashes with two brighter bands."""
    r = random.Random(seed); a = Art(w, h); bands = [(seed * 41) % h, (seed * 41 + 83) % h]
    for y in range(0, h, 2):
        near = min(abs((y - b + h // 2) % h - h // 2) for b in bands); lift = 1.5 if near < 9 else .6 if near < 16 else 0; x = -r.randrange(6)
        while x < w:
            n = r.choice([2, 2, 3, 4, 5, 7, 11]); v = min(4, max(0, int(r.triangular(0, 4.4, 1.2) + lift))); a.rect(x, y, n, 1, GREYS[v]); a.rect(x, y + 1, n, 1, GREYS[max(0, v - 1)]); x += n
    return a


def tear(seed, w=200, h=150):
    """A bad moment of the aerial: a few torn rows over the picture."""
    r = random.Random(seed); a = Art(w, h); full = snow(seed + 3, w, h)
    for _ in range(5 if seed % 2 else 3):
        y = r.randrange(0, h - 16) // 2 * 2; n = r.choice([2, 4, 4, 6, 12]); a.a[y:y + n] = full.a[y:y + n]
    return a


HERO_FRAMES = {
    'HeroSit': lambda o: seated(o), 'HeroSitLow': lambda o: seated(o, head=(0, 1)), 'HeroSitLeft': lambda o: seated(o, head=(-1, 0), left=(-1, 0)), 'HeroSitFarLeft': lambda o: seated(o, head=(-3, 1), left=(-1, 1), right=(0, -1)),
    'HeroSitRight': lambda o: seated(o, head=(1, 0), right=(1, 0)), 'HeroSitFarRight': lambda o: seated(o, head=(3, 1), right=(1, 1), left=(0, -1)), 'HeroTapLeft': lambda o: seated(o, left=(0, -1)), 'HeroTapRight': lambda o: seated(o, right=(0, -1)),
    'HeroSlump': lambda o: seated(o, head=(0, 3)), 'HeroTurn': lambda o: seated(o, looks='aside'), 'HeroTurnLow': lambda o: seated(o, looks='aside', head=(0, 1)),
    'HeroCheer': lambda o: cheer(o, 0), 'HeroCheerUp': lambda o: cheer(o, 2), 'HeroScratch': lambda o: scratch(o, 0), 'HeroScratchIn': lambda o: scratch(o, -1),
    'HeroHold': lambda o: upright(o, 'glad', 'up'), 'HeroStand': lambda o: upright(o), 'HeroReach': lambda o: sideways(o, -3), 'HeroPush': lambda o: sideways(o, 3),
}
CRITTER_FRAMES = {
    'Moss': lambda o: moss(o), 'MossBlink': lambda o: moss(o, lids='shut'), 'MossSquash': lambda o: moss(o, stretch=-1), 'MossTall': lambda o: moss(o, stretch=1, leaf='droop'), 'MossRight': lambda o: moss(o, 'right'), 'MossUp': lambda o: moss(o, 'up'),
    'MossLeafLeft': lambda o: moss(o, leaf='left'), 'MossLeafRight': lambda o: moss(o, leaf='right'), 'MossGlad': lambda o: moss(o, lids='glad', mouth='open'), 'MossGladUp': lambda o: moss(o, lids='glad', mouth='open', stretch=1, leaf='droop'),
    'MossWow': lambda o: moss(o, lids='wide', mouth='oh', leaf='up'), 'MossSleep': lambda o: moss(o, lids='shut', leaf='droop'), 'MossSleepLow': lambda o: moss(o, lids='shut', leaf='droop', stretch=-1), 'MossBack': lambda o: moss(o, back=True), 'MossBackLow': lambda o: moss(o, back=True, stretch=-1, leaf='left'),
}
PORTRAITS = {'HeroPortrait': portrait}
SHEET = 448


def cells():
    """Where every posture is in a sheet: name, kind, x, y, width and height."""
    x = y = 0
    for kind, size, names in (('hero', HERO, HERO_FRAMES), ('portrait', PLACE['portrait'], PORTRAITS), ('critter', CRITTER, CRITTER_FRAMES)):
        if kind == 'critter': x, y = 0, y + HERO[1]
        for name in names:
            if x + size[0] > SHEET: x, y = 0, y + size[1]
            yield name, 'standing' if name in ('HeroStand', 'HeroHold', 'HeroReach', 'HeroPush') else kind, x, y, *size; x += size[0]


def sheet(outfit):
    """Every posture in these clothes."""
    table = list(cells()); a = Art(SHEET, max(y + h for *_, y, _, h in table)); frames = {**HERO_FRAMES, **PORTRAITS, **CRITTER_FRAMES}
    for name, _, x, y, w, h in table:
        frame = frames[name](outfit); assert (frame.w, frame.h) == (w, h), name; a.a[y:y + h, x:x + w] = frame.a
    return a


def every():
    """What is the same in any clothes, by name."""
    frames = {f'Balloon{n}': balloon(n) for n in GLYPHS}
    frames.update(Deck=deck(), DeckOn=deck('on'), DeckPress=deck('press'), Spark=spark(0), SparkWide=spark(1), SparkOut=spark(2))
    frames.update({f'Snow{k}': snow(k) for k in range(1, 5)}); frames.update({f'Tear{k}': tear(k) for k in range(1, 4)}); return frames
