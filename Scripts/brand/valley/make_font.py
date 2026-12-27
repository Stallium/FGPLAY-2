#!/usr/bin/env python3
"""«Cartel», FGplay's own pixel typeface.

The letters are drawn here by hand on a small grid and written out as two
TrueType fonts, so the app uses them like any other font: Dynamic Type,
VoiceOver, line breaking and copy all keep working. No third-party font or
tool is involved.

    python3 Scripts/brand/valley/make_font.py

Grid: 12 rows per line. Rows 0-2 hold the accents of capitals, 3-9 the
letter (7 for capitals, 5 for the x-height) and 10-11 the descenders.
One pixel is 100 units and the em is 12 pixels, so a font size of 24 pt
draws every pixel as 2 x 2 pt.
"""
import pathlib
import struct

GLYPHS = {
    'A': '.###.|#...#|#...#|#####|#...#|#...#|#...#',
    'B': '####.|#...#|#...#|####.|#...#|#...#|####.',
    'C': '.###.|#...#|#....|#....|#....|#...#|.###.',
    'D': '####.|#...#|#...#|#...#|#...#|#...#|####.',
    'E': '####|#...|#...|###.|#...|#...|####',
    'F': '####|#...|#...|###.|#...|#...|#...',
    'G': '.#####|#.....|#.....|#..###|#....#|#....#|.#####',
    'H': '#...#|#...#|#...#|#####|#...#|#...#|#...#',
    'I': '###|.#.|.#.|.#.|.#.|.#.|###',
    'J': '..###|...#.|...#.|...#.|...#.|#..#.|.##..',
    'K': '#...#|#..#.|#.#..|##...|#.#..|#..#.|#...#',
    'L': '#...|#...|#...|#...|#...|#...|####',
    'M': '#...#|##.##|#.#.#|#.#.#|#...#|#...#|#...#',
    'N': '#...#|##..#|#.#.#|#.#.#|#..##|#...#|#...#',
    'O': '.###.|#...#|#...#|#...#|#...#|#...#|.###.',
    'P': '####.|#...#|#...#|####.|#....|#....|#....',
    'Q': '.###.|#...#|#...#|#...#|#.#.#|#..#.|.##.#',
    'R': '####.|#...#|#...#|####.|#.#..|#..#.|#...#',
    'S': '.####|#....|#....|.###.|....#|....#|####.',
    'T': '#####|..#..|..#..|..#..|..#..|..#..|..#..',
    'U': '#...#|#...#|#...#|#...#|#...#|#...#|.###.',
    'V': '#...#|#...#|#...#|#...#|.#.#.|.#.#.|..#..',
    'W': '#...#|#...#|#...#|#.#.#|#.#.#|##.##|#...#',
    'X': '#...#|#...#|.#.#.|..#..|.#.#.|#...#|#...#',
    'Y': '#...#|#...#|.#.#.|..#..|..#..|..#..|..#..',
    'Z': '#####|....#|...#.|..#..|.#...|#....|#####',
    'a': '||.##.|...#|.###|#..#|.###',
    'b': '#...|#...|###.|#..#|#..#|#..#|###.',
    'c': '||.###|#...|#...|#...|.###',
    'd': '...#|...#|.###|#..#|#..#|#..#|.###',
    'e': '||.##.|#..#|####|#...|.###',
    'f': '.##|#..|###|#..|#..|#..|#..',
    'g': '||.###|#..#|#..#|#..#|.###|...#|.##.',
    'h': '#...|#...|###.|#..#|#..#|#..#|#..#',
    'i': '#|.|#|#|#|#|#',
    'j': '..#|...|..#|..#|..#|..#|..#|..#|##.',
    'k': '#...|#...|#..#|#.#.|##..|#.#.|#..#',
    'l': '#.|#.|#.|#.|#.|#.|.#',
    'm': '||##.#.|#.#.#|#.#.#|#.#.#|#.#.#',
    'n': '||###.|#..#|#..#|#..#|#..#',
    'o': '||.##.|#..#|#..#|#..#|.##.',
    'p': '||###.|#..#|#..#|#..#|###.|#...|#...',
    'q': '||.###|#..#|#..#|#..#|.###|...#|...#',
    'r': '||#.#|##.|#..|#..|#..',
    's': '||.###|#...|.##.|...#|###.',
    't': '.#.|.#.|###|.#.|.#.|.#.|..#',
    'u': '||#..#|#..#|#..#|#..#|.###',
    'v': '||#...#|#...#|#...#|.#.#.|..#..',
    'w': '||#...#|#.#.#|#.#.#|#.#.#|.#.#.',
    'x': '||#..#|#..#|.##.|#..#|#..#',
    'y': '||#..#|#..#|#..#|#..#|.###|...#|.##.',
    'z': '||####|..#.|.#..|#...|####',
    '0': '.##.|#..#|#..#|#..#|#..#|#..#|.##.',
    '1': '.#.|##.|.#.|.#.|.#.|.#.|###',
    '2': '.##.|#..#|...#|..#.|.#..|#...|####',
    '3': '###.|...#|...#|.##.|...#|...#|###.',
    '4': '...#.|..##.|.#.#.|#..#.|#####|...#.|...#.',
    '5': '####|#...|###.|...#|...#|...#|###.',
    '6': '.##.|#...|#...|###.|#..#|#..#|.##.',
    '7': '####|...#|...#|..#.|..#.|.#..|.#..',
    '8': '.##.|#..#|#..#|.##.|#..#|#..#|.##.',
    '9': '.##.|#..#|#..#|.###|...#|...#|.##.',
    '.': '||||||#',
    ',': '||||||.#|#.',
    ':': '||#||||#',
    '!': '#|#|#|#|#|.|#',
    '?': '.##.|#..#|...#|..#.|.#..|....|.#..',
    '×': '||#...#|.#.#.|..#..|.#.#.|#...#',
    '-': '||||###',
    '/': '..#|..#|.#.|.#.|.#.|#..|#..',
    '%': '#..#|#..#|..#.|..#.|.#..|#..#|#..#',
    '▶': '##.....|####...|######.|#######|######.|####...|##.....',
    '(': '.#|#.|#.|#.|#.|#.|.#',
    ')': '#.|.#|.#|.#|.#|.#|#.',
}

BOLD = {
    'M': '##...##|###.###|#######|##.#.##|##...##|##...##|##...##',
    'W': '##...##|##...##|##...##|##.#.##|#######|###.###|##...##',
    'm': '||#######.|##.##.##|##.##.##|##.##.##|##.##.##',
    'w': '||##.##.##|##.##.##|##.##.##|########|.##..##.',
    'N': '##..##|###.##|######|##.###|##..##|##..##|##..##',
    '×': '||##.##|.###.|.###.|##.##',
    '%': '##..##|##..##|...##.|..##..|.##...|##..##|##..##',
}

GLYPHS.update({
    '¿': "..#.|....|..#.|.#..|#...|#..#|.##.", '¡': "#|.|#|#|#|#|#",
    '(': ".#|#.|#.|#.|#.|#.|.#", ')': "#.|.#|.#|.#|.#|.#|#.",
    '[': "##|#.|#.|#.|#.|#.|##", ']': "##|.#|.#|.#|.#|.#|##",
    '{': "..#|.#.|.#.|#..|.#.|.#.|..#", '}': "#..|.#.|.#.|..#|.#.|.#.|#..",
    '+': "||..#..|..#..|#####|..#..|..#..", '=': "|||####||####",
    '<': "||..#|.#.|#..|.#.|..#", '>': "||#..|.#.|..#|.#.|#..",
    '«': "|||..#..#|.#..#.|#..#..|.#..#.|..#..#", '»': "|||#..#..|.#..#.|..#..#|.#..#.|#..#..",
    '‹': "|||..#|.#.|#..|.#.|..#", '›': "|||#..|.#.|..#|.#.|#..",
    '"': "#.#|#.#", "'": "#|#", '“': ".#.#|#.#.", '”': ".#.#|#.#.", '‘': ".#|#.", '’': ".#|#.", '´': ".#|#.", '`': "#.|.#",
    '…': "||||||#.#.#", '·': "|||#", '•': "|||##|##", ';': "|||.#||.#|.#|#.",
    '_': "|||||||#####", '–': "||||####", '—': "||||######", '−': "||||####",
    '*': "|#.#|.#.|#.#", '#': "|.#.#.|#####|.#.#.|#####|.#.#.", '&': ".#...|#.#..|#.#..|.#...|#.#.#|#..#.|.##.#",
    '@': ".###.|#...#|#.###|#.#.#|#.###|#....|.###.", '$': "..#..|.####|#.#..|.###.|..#.#|####.|..#..",
    '€': "..###|.#...|####.|.#...|####.|.#...|..###", '£': "..##.|.#..#|.#...|###..|.#...|.#...|#####",
    '°': ".#.|#.#|.#.", 'º': ".#.|#.#|.#.||###", 'ª': ".##|#.#|.##||###", '™': "###.#.#|.#..###|.#..#.#",
    '©': ".####.|#....#|#.##.#|#.#..#|#.##.#|#....#|.####.", '®': ".####.|#....#|#.##.#|#.#..#|#.#..#|#....#|.####.",
    '|': "#|#|#|#|#|#|#", '\\': "#..|#..|.#.|.#.|.#.|..#|..#", '~': "|||.#.#|#.#.", '^': ".#.|#.#",
    '÷': "||..#..|.....|#####|.....|..#..", '±': "|..#..|..#..|#####|..#..|..#..|#####",
    '²': "##.|..#|.#.|###", '³': "##.|.#.|..#|##.", '½': "#...#|#..#.|#..#.|..#..|.#.##|.#..#|#..##",
    'ß': ".##.|#..#|#..#|#.#.|#..#|#..#|#.#.", 'æ': "||.##.#.|...#.#|.#####|#..#..|.#####", 'Æ': ".######|#..#...|#..#...|######.|#..#...|#..#...|#..####",
    'œ': "||.##.#.|#..#.#|#..###|#..#..|.##.##", 'Œ': ".######|#..#...|#..#...|#..###.|#..#...|#..#...|.######",
    'ø': "||.##.#|#..#.|#.##.|##.#.|.##..", 'Ø': ".###.#|#...#.|#..##.|#.#.#.|##..#.|#...#.|.###..",
    'ð': "..#.|.###|...#|.###|#..#|#..#|.##.", 'Ð': ".####.|.#...#|.#...#|###..#|.#...#|.#...#|.####.",
    'þ': "#...|#...|###.|#..#|#..#|#..#|###.|#...|#...", 'Þ': "#...|###.|#..#|#..#|#..#|###.|#...",
    'ı': "||#|#|#|#|#",
    '▼': "||#####|.###.|..#..", '▲': "||..#..|.###.|#####", '◀': "...#|..##|.###|####|.###|..##|...#",
    '→': "|..#..|...#.|#####|...#.|..#..", '←': "|..#..|.#...|#####|.#...|..#..",
    '↑': "|..#..|.###.|#.#.#|..#..|..#..", '↓': "|..#..|..#..|#.#.#|.###.|..#..",
    '★': "..#..|..#..|#####|.###.|.###.|#...#", '♥': "|.#.#.|#####|#####|.###.|..#..",
    '♪': "..##|..#.|..#.|..#.|###.|###.", '✓': "|....#|....#|#..#.|.##..|..#..", '●': "|.###.|#####|#####|#####|.###.",
    '■': "|####|####|####|####", '♂': "..###|...##|..#.#|.##..|#..#.|#..#.|.##..", '♀': ".##.|#..#|#..#|.##.|..#.|.###|..#.",
    '№': "#..#...|##.#.##|#.##.##|#..#...|#..#.##",
})

# Mark → rows above the letter (two), and letter + mark → character.
MARKS = {
    'acute': (".#", "#."), 'grave': ("#.", ".#"), 'circumflex': (".#.", "#.#"), 'diaeresis': ("", "#.#"),
    'tilde': (".#.#", "#.#."), 'ring': ("##", "##"), 'caron': ("#.#", ".#."), 'dot': ("", "#"), 'macron': ("", "####"),
}
ACCENTED = {
    'acute': "aáeéiíoóuúyýcćnńsśzźAÁEÉIÍOÓUÚYÝCĆNŃSŚZŹ", 'grave': "aàeèiìoòuùAÀEÈIÌOÒUÙ",
    'circumflex': "aâeêiîoôuûAÂEÊIÎOÔUÛ", 'diaeresis': "aäeëiïoöuüyÿAÄEËIÏOÖUÜ",
    'tilde': "aãnñoõAÃNÑOÕ", 'ring': "aåAÅuů", 'caron': "cčsšzžrřeěCČSŠZŽ", 'dot': "zżZŻeėIİgġ", 'macron': "aāeēiīoōuūAĀEĒOŌUŪ",
}
# In bold the strokes double, so marks with gaps need their own drawing.
BOLD_MARKS = {
    'acute': (".##", "##."), 'grave': ("##.", ".##"), 'circumflex': (".###.", "##.##"), 'diaeresis': ("", "##.##"),
    'tilde': (".##.##", "##.##."), 'ring': ("###", "###"), 'caron': ("##.##", ".###."), 'dot': ("", "##"), 'macron': ("", "#####"),
}
BOLD.update({
    '…': "||||||##.##.##", '"': "##.##|##.##", '“': ".##.##|##.##.", '”': ".##.##|##.##.",
    '#': "|.##.##.|#######|.##.##.|#######|.##.##.", '~': "|||.##.##|##.##.", '*': "|##.##|.###.|##.##",
})
BELOW = {'cedilla': ("cçCÇsşSŞ", (".#", "#.")), 'ogonek': ("aąeęAĄEĘ", ("#.", ".#"))}


def rows_of(char, bold):
    source = (BOLD.get(char) if bold else None) or GLYPHS[char]
    rows = source.split('|')
    width = max(map(len, rows))
    grid = ['.' * width] * 3 + [r.ljust(width, '.') for r in rows]
    return grid + ['.' * width] * (12 - len(grid))


def stamp(grid, mark, top, width):
    """Centres a mark over the letter, widening the letter when needed."""
    wide = max(width, max(len(r) for r in mark))
    left = (wide - width) // 2
    grid = [('.' * left + r).ljust(wide, '.') for r in grid]
    size = max(len(r) for r in mark)
    offset = (wide - size + 1) // 2
    for index, row in enumerate(mark):
        line = list(grid[top + index])
        for x, c in enumerate(row):
            if c == '#':
                line[offset + x] = '#'
        grid[top + index] = ''.join(line)
    return grid


def double(grid):
    """Bold strokes: every pixel also fills the one on its right."""
    grid = [r + '.' for r in grid]
    return [''.join('#' if c == '#' or (x and r[x - 1] == '#') else '.' for x, c in enumerate(r)) for r in grid]


def pixels(char, bold):
    """The set of filled (x, row) pixels and the advance width."""
    base, mark, below = char, None, None
    for name, pairs in ACCENTED.items():
        for letter, accented in zip(pairs[::2], pairs[1::2]):
            if accented == char:
                base, mark = letter, (BOLD_MARKS if bold else MARKS)[name]
    for pairs, rows in BELOW.values():
        for letter, accented in zip(pairs[::2], pairs[1::2]):
            if accented == char:
                base, below = letter, rows
    if mark and base == 'i':
        base = 'ı'
    grid = rows_of(base, bold)
    if bold and base not in BOLD:
        grid = double(grid)
    width = len(grid[0])
    if mark:
        low = base.islower()
        grid = stamp(grid, mark, 2 if low else 0, width)
    if below:
        grid = stamp(grid, below, 10, width)
    width = len(grid[0])
    filled = {(x, y) for y, row in enumerate(grid) for x, c in enumerate(row) if c == '#'}
    return filled, width + 1


def contours(filled):
    """Outlines of the filled pixels: outer edges clockwise, holes the other way."""
    edges = {}
    def add(a, b):
        edges.setdefault(a, []).append(b)
    for x, y in filled:          # y grows downwards here; flipped when written
        if (x, y - 1) not in filled: add((x, y), (x + 1, y))
        if (x + 1, y) not in filled: add((x + 1, y), (x + 1, y + 1))
        if (x, y + 1) not in filled: add((x + 1, y + 1), (x, y + 1))
        if (x - 1, y) not in filled: add((x, y + 1), (x, y))
    loops = []
    while edges:
        start = min(edges)
        loop, point, heading = [], start, None
        while True:
            options = edges[point]
            if len(options) > 1 and heading:
                # Two pixels touching by a corner: turn right, keep them apart.
                right = (-heading[1], heading[0])
                step = next(o for o in options if (o[0] - point[0], o[1] - point[1]) == right)
            else:
                step = options[0]
            options.remove(step)
            if not options:
                del edges[point]
            direction = (step[0] - point[0], step[1] - point[1])
            if direction != heading:
                loop.append(point)
            point, heading = step, direction
            if point == start:
                break
        loops.append(loop)
    return loops


UNIT = 100
ASCENT_ROWS = 10


def glyph_data(filled):
    if not filled:
        return b'', (0, 0, 0, 0), 0, 0
    ends, points = [], []
    loops = contours(filled)
    for loop in loops:
        points += [(x * UNIT, (ASCENT_ROWS - y) * UNIT) for x, y in loop]
        ends.append(len(points) - 1)
    xs, ys = [p[0] for p in points], [p[1] for p in points]
    box = (min(xs), min(ys), max(xs), max(ys))
    data = struct.pack('>hhhhh', len(loops), *box) + struct.pack(f'>{len(ends)}H', *ends) + struct.pack('>H', 0)
    data += bytes([1] * len(points))      # on-curve, long coordinates
    for values in (xs, ys):
        last = 0
        for value in values:
            data += struct.pack('>h', value - last)
            last = value
    return data + b'\0' * (-len(data) % 4), box, len(points), len(loops)


def cmap_table(codes):
    segments = []
    for code, glyph in sorted(codes.items()):
        if segments and segments[-1][1] == code - 1 and segments[-1][2] + code - segments[-1][0] == glyph:
            segments[-1][1] = code
        else:
            segments.append([code, code, glyph])
    segments.append([0xFFFF, 0xFFFF, 0])
    n = len(segments)
    power = 1
    while power * 2 <= n:
        power *= 2
    body = struct.pack('>HHHH', n * 2, power * 2, power.bit_length() - 1, (n - power) * 2)
    body += b''.join(struct.pack('>H', s[1]) for s in segments) + b'\0\0'
    body += b''.join(struct.pack('>H', s[0]) for s in segments)
    body += b''.join(struct.pack('>H', (s[2] - s[0]) & 0xFFFF if s[2] else 1) for s in segments)
    body += b'\0\0' * n
    table = struct.pack('>HHH', 4, len(body) + 6, 0) + body
    return struct.pack('>HH', 0, 2) + struct.pack('>HHI', 0, 3, 20) + struct.pack('>HHI', 3, 1, 20) + table


def name_table(family, style, full, postscript):
    names = {0: "Copyright FGplay. Drawn for the app.", 1: family, 2: style, 3: postscript, 4: full, 5: "Version 1.0", 6: postscript}
    records, storage = b'', b''
    for key, value in names.items():
        data = value.encode('utf-16-be')
        records += struct.pack('>HHHHHH', 3, 1, 0x409, key, len(data), len(storage))
        storage += data
    return struct.pack('>HHH', 0, len(names), 6 + len(records)) + records + storage


def checksum(data):
    data += b'\0' * (-len(data) % 4)
    return sum(struct.unpack(f'>{len(data) // 4}I', data)) & 0xFFFFFFFF


def build(bold, path):
    accented = [p for pairs in ACCENTED.values() for p in pairs[1::2]] + [p for pairs, _ in BELOW.values() for p in pairs[1::2]]
    chars = sorted(set(GLYPHS) | set(accented))
    box_pixels = {(x, y) for x in range(4) for y in range(3, 10) if x in (0, 3) or y in (3, 9)}
    shapes = [(box_pixels, 5), (set(), 4)] + [pixels(c, bold) for c in chars]
    codes = {0x20: 1, 0xA0: 1, 0x202F: 1}
    codes.update({ord(c): i + 2 for i, c in enumerate(chars)})
    glyf, loca, hmtx, boxes, most_points, most_loops = b'', [0], b'', [], 0, 0
    for filled, advance in shapes:
        data, box, points, loops = glyph_data(filled)
        glyf += data
        loca.append(len(glyf))
        hmtx += struct.pack('>Hh', advance * UNIT, box[0])
        boxes.append(box)
        most_points, most_loops = max(most_points, points), max(most_loops, loops)
    x0, y0 = min(b[0] for b in boxes), min(b[1] for b in boxes)
    x1, y1 = max(b[2] for b in boxes), max(b[3] for b in boxes)
    widest = max(a for _, a in shapes) * UNIT
    n, em = len(shapes), 12 * UNIT
    ascent, descent = ASCENT_ROWS * UNIT, -2 * UNIT
    style, weight = ('Bold', 700) if bold else ('Regular', 400)
    selection = 0x20 if bold else 0x40
    average = sum(a for _, a in shapes) * UNIT // n
    tables = {
        b'OS/2': struct.pack('>HhHHHhhhhhhhhhhh', 4, average, weight, 5, 0, 600, 600, 0, 100, 600, 600, 0, 400, 100, 300, 0)
            + bytes(10) + struct.pack('>IIII', 3, 0, 0, 0) + b'FGPL'
            + struct.pack('>HHHhhhHH', selection, 0x20, 0xFFFD, ascent, descent, 0, ascent, -descent)
            + struct.pack('>IIhhHHH', 1, 0, 5 * UNIT, 7 * UNIT, 0, 0x20, 1),
        b'cmap': cmap_table(codes),
        b'glyf': glyf,
        b'head': struct.pack('>IIIIHHQQhhhhHHhhh', 0x10000, 0x10000, 0, 0x5F0F3CF5, 0x000B, em, 3850000000, 3850000000,
                             x0, y0, x1, y1, 1 if bold else 0, 8, 2, 1, 0),
        b'hhea': struct.pack('>IhhhHhhhhhhhhhhhH', 0x10000, ascent, descent, 0, widest, 0, 0, x1, 1, 0, 0, 0, 0, 0, 0, 0, n),
        b'hmtx': hmtx,
        b'loca': struct.pack(f'>{len(loca)}I', *loca),
        b'maxp': struct.pack('>IHHHHHHHHHHHHHH', 0x10000, n, most_points, most_loops, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0),
        b'name': name_table('FGplay Cartel', style, f'FGplay Cartel {style}', f'FGplayCartel-{style}'),
        b'post': struct.pack('>IIhhIIIII', 0x30000, 0, -100, 100, 0, 0, 0, 0, 0),
    }
    count = len(tables)
    power = 1
    while power * 2 <= count:
        power *= 2
    header = struct.pack('>IHHHH', 0x10000, count, power * 16, power.bit_length() - 1, (count - power) * 16)
    offset, directory, body = 12 + count * 16, b'', b''
    for tag, data in sorted(tables.items()):
        directory += tag + struct.pack('>III', checksum(data), offset + len(body), len(data))
        body += data + b'\0' * (-len(data) % 4)
    font = bytearray(header + directory + body)
    head = next(struct.unpack('>I', directory[i + 8:i + 12])[0] for i in range(0, len(directory), 16) if directory[i:i + 4] == b'head')
    font[head + 8:head + 12] = struct.pack('>I', (0xB1B0AFBA - checksum(bytes(font))) & 0xFFFFFFFF)
    path.write_bytes(bytes(font))
    return n


if __name__ == '__main__':
    out = pathlib.Path(__file__).resolve().parents[3] / 'Sources' / 'FGDesignShared' / 'Fonts'
    out.mkdir(parents=True, exist_ok=True)
    for bold in (False, True):
        file = out / f"FGplayCartel-{'Bold' if bold else 'Regular'}.ttf"
        print(file.name, build(bold, file), 'glyphs', file.stat().st_size, 'bytes')
