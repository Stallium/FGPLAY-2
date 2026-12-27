"""FGplay pixel-art scenes, generated procedurally.

Each scene is drawn at a low resolution (the pixel grid) and saved as a PNG
the app scales up with nearest-neighbour filtering, so it stays crisp on any
screen. Two framings per scene: tall (iPhone portrait) and wide (iPad,
landscape). Deterministic: the same seed always draws the same picture.
"""
import math
import random
import sys
from pathlib import Path

from PIL import Image

BAYER4 = [
    [0, 8, 2, 10],
    [12, 4, 14, 6],
    [3, 11, 1, 9],
    [15, 7, 13, 5],
]


def hexc(value):
    value = value.lstrip("#")
    return tuple(int(value[i:i + 2], 16) for i in (0, 2, 4))


def lerp(a, b, t):
    return tuple(round(a[i] + (b[i] - a[i]) * t) for i in range(3))


class Canvas:
    def __init__(self, width, height, seed):
        self.w, self.h = width, height
        self.img = Image.new("RGB", (width, height))
        self.px = self.img.load()
        self.rng = random.Random(seed)

    def put(self, x, y, color):
        if 0 <= x < self.w and 0 <= y < self.h:
            self.px[x, y] = color

    def get(self, x, y):
        return self.px[max(0, min(self.w - 1, x)), max(0, min(self.h - 1, y))]

    # Sky: colour stops, posterised into bands with ordered dithering.
    def gradient(self, stops, y0=0, y1=None, bands=10):
        y1 = self.h if y1 is None else y1
        span = max(1, y1 - y0)
        for y in range(y0, y1):
            t = (y - y0) / span
            for x in range(self.w):
                level = t * bands + (BAYER4[y % 4][x % 4] / 16 - 0.5)
                level = max(0, min(bands, round(level)))
                self.px[x, y] = sample(stops, level / bands)

    def stars(self, count, colors, y_max, big=0):
        for _ in range(count):
            x, y = self.rng.randrange(self.w), self.rng.randrange(max(1, y_max))
            self.put(x, y, self.rng.choice(colors))
        for _ in range(big):
            x, y = self.rng.randrange(2, self.w - 2), self.rng.randrange(2, max(3, y_max))
            c = colors[0]
            for dx, dy in ((0, 0), (1, 0), (-1, 0), (0, 1), (0, -1)):
                self.put(x + dx, y + dy, c)

    def disc(self, cx, cy, r, color, shade=None, glow=None):
        if glow:
            for gr, gc in glow:
                for y in range(cy - gr, cy + gr + 1):
                    for x in range(cx - gr, cx + gr + 1):
                        d = math.hypot(x - cx, y - cy)
                        if d <= gr and (BAYER4[y % 4][x % 4] < 8 or d < gr - 2):
                            self.put(x, y, gc)
        for y in range(cy - r, cy + r + 1):
            for x in range(cx - r, cx + r + 1):
                if math.hypot(x - cx, y - cy) <= r:
                    c = color
                    if shade and (x - cx) + (y - cy) > r * 0.6:
                        c = shade
                    self.put(x, y, c)

    def ridge(self, base, amplitude, roughness, seed_shift=0):
        """1D midpoint-displacement heights across the width."""
        size = 1
        while size < self.w:
            size *= 2
        pts = [0.0] * (size + 1)
        rng = random.Random(self.rng.random() + seed_shift)
        pts[0], pts[size] = rng.uniform(-1, 1), rng.uniform(-1, 1)
        step, scale = size, 1.0
        while step > 1:
            half = step // 2
            for i in range(half, size, step):
                pts[i] = (pts[i - half] + pts[i + half]) / 2 + rng.uniform(-scale, scale)
            step, scale = half, scale * roughness
        return [base - pts[x] * amplitude for x in range(self.w)]

    def fill_below(self, heights, color, rim=None, snow=None, snow_line=None, texture=None):
        for x in range(self.w):
            top = int(round(heights[x]))
            for y in range(max(0, top), self.h):
                c = color
                if texture:
                    c = texture(x, y, top)
                if rim and y == top:
                    c = rim
                if snow and snow_line is not None and top < snow_line and y < top + (snow_line - top) * 0.45 + 2:
                    if BAYER4[y % 4][x % 4] < 12 or y < top + 2:
                        c = snow
                self.put(x, y, c)

    def pine(self, x, base, height, color, light=None, trunk=None):
        width = max(5, int(height * 0.62))
        tiers = 3
        tier_h = max(3, int(height / 2.2))
        for k in range(tiers):
            bottom = base - int(k * height * 0.27)
            half_bottom = width / 2 * (1 - k * 0.22)
            for i in range(tier_h):
                half = int(half_bottom * (1 - i / tier_h))
                y = bottom - i
                for dx in range(-half, half + 1):
                    c = color
                    if light and dx <= -half + 1 and half > 1:
                        c = light
                    self.put(x + dx, y, c)
        if trunk:
            for i in range(1, 3):
                self.put(x, base + i, trunk)
                self.put(x + 1, base + i, trunk)

    def round_tree(self, x, base, r, color, light, trunk):
        for i in range(r):
            self.put(x, base - i, trunk)
        self.disc(x, base - r - r // 2, r, color)
        self.disc(x - r // 3, base - r - r // 2 - r // 3, max(1, r // 2), light)

    def cloud(self, x, y, length, color, shadow):
        for i in range(0, length, 3):
            r = 3 + int(2 * math.sin(i / length * math.pi)) + self.rng.randrange(2)
            self.disc(x + i, y - r // 2, r, color)
        for dx in range(-3, length + 3):
            self.put(x + dx, y + 2, shadow)
            self.put(x + dx, y + 3, shadow)

    def save(self, path):
        self.img.save(path, optimize=True)


def sample(stops, t):
    t = max(0.0, min(1.0, t))
    for i in range(len(stops) - 1):
        a, b = stops[i], stops[i + 1]
        if a[0] <= t <= b[0]:
            local = (t - a[0]) / max(1e-6, b[0] - a[0])
            return lerp(hexc(a[1]), hexc(b[1]), local)
    return hexc(stops[-1][1])


# MARK: - Scenes. Each draws on a canvas of any aspect.

def meadow(c):
    h = c.h
    c.gradient([(0, "#2B1B5A"), (0.35, "#8E3B7A"), (0.62, "#F2735A"), (0.8, "#FFC46B"), (1, "#FFE3A0")], 0, h, 9)
    c.disc(c.w // 2, int(h * 0.55), max(10, c.w // 9), hexc("#FFF1B8"), hexc("#FFD36E"),
           glow=[(max(16, c.w // 6), hexc("#FFB45E"))])
    for i in range(4):
        c.cloud(c.rng.randrange(-10, c.w), c.rng.randrange(int(h * 0.12), int(h * 0.42)), c.rng.randrange(18, 40),
                hexc("#F7A78A"), hexc("#C76A7C"))
    c.fill_below(c.ridge(h * 0.6, h * 0.05, 0.55), hexc("#5B3B78"), rim=hexc("#7A4E8E"))
    c.fill_below(c.ridge(h * 0.68, h * 0.035, 0.5), hexc("#3E6B4C"), rim=hexc("#6FA35C"))
    c.fill_below(c.ridge(h * 0.76, h * 0.025, 0.5), hexc("#2F8F45"), rim=hexc("#8FD16A"),
                 texture=lambda x, y, top: hexc("#2A7F3E") if (x * 7 + y * 3) % 11 == 0 else hexc("#2F8F45"))
    for _ in range(int(c.w * 0.25)):
        x, y = c.rng.randrange(c.w), c.rng.randrange(int(h * 0.8), h)
        color = c.rng.choice(["#FFE066", "#FF8FB1", "#FFFFFF", "#9AD7FF"])
        c.put(x, y, hexc(color))
        c.put(x, y + 1, hexc("#1E6B33"))
    for x in range(0, c.w, max(18, c.w // 7)):
        c.round_tree(x + c.rng.randrange(8), int(h * 0.77), 5, hexc("#256B3A"), hexc("#3F9A4F"), hexc("#4A2E1E"))


def starlake(c):
    h = c.h
    horizon = int(h * 0.62)
    c.gradient([(0, "#060818"), (0.5, "#14214F"), (0.85, "#2D4D8C"), (1, "#5B7FC4")], 0, horizon, 10)
    c.stars(int(c.w * c.h * 0.012), [hexc("#FFFFFF"), hexc("#BFD7FF"), hexc("#FFE9A8")], horizon - 10, big=6)
    c.disc(int(c.w * 0.72), int(h * 0.16), max(7, c.w // 16), hexc("#F4F1DE"), hexc("#CFCBB4"),
           glow=[(max(12, c.w // 10), hexc("#22336A"))])
    mountains = c.ridge(horizon - h * 0.06, h * 0.08, 0.6)
    c.fill_below(mountains, hexc("#101A3F"), rim=hexc("#2A3D78"), snow=hexc("#9DB3E6"), snow_line=horizon - h * 0.09)
    near = c.ridge(horizon - 2, h * 0.025, 0.5)
    c.fill_below(near, hexc("#0A1029"))
    # Lake: mirror the sky above the horizon, darker, with ripples.
    for y in range(horizon, h):
        src = horizon - (y - horizon) - 1
        for x in range(c.w):
            r, g, b = c.get(x, max(0, src))
            ripple = (y + x // 6) % 5 == 0
            k = 0.55 if not ripple else 0.8
            c.put(x, y, (int(r * k), int(g * k), int(b * k + 10)))
    for _ in range(int(c.w * 0.4)):
        c.put(c.rng.randrange(c.w), c.rng.randrange(horizon + 4, h), hexc("#8FA8E8"))


def forest(c):
    h = c.h
    c.gradient([(0, "#2E5E6E"), (0.45, "#6FA38A"), (0.8, "#D9E8A8"), (1, "#F6F1C4")], 0, int(h * 0.75), 9)
    c.disc(int(c.w * 0.65), int(h * 0.3), max(9, c.w // 12), hexc("#FFF6CF"), None,
           glow=[(max(15, c.w // 7), hexc("#EEF2B8"))])
    layers = [("#7FA88A", "#9CC2A2", 0.50, 0.16, 10), ("#4F7F66", "#6E9E7E", 0.62, 0.22, 13),
              ("#2C5A45", "#467A5C", 0.76, 0.3, 17), ("#173A2C", "#2A5640", 0.92, 0.4, 22)]
    for color, light, base_frac, size, spacing in layers:
        base_y = int(h * base_frac)
        x = -c.rng.randrange(spacing)
        while x < c.w + spacing:
            height = int(h * size * c.rng.uniform(0.8, 1.15))
            c.pine(x, base_y, height, hexc(color), hexc(light) if base_frac > 0.9 else None)
            x += int(spacing * c.rng.uniform(0.7, 1.2))
        for xx in range(c.w):
            for y in range(base_y, h):
                c.put(xx, y, hexc(color))
    for _ in range(int(c.w * 0.18)):  # fireflies
        x, y = c.rng.randrange(c.w), c.rng.randrange(int(h * 0.75), h)
        c.put(x, y, hexc("#FFF59E"))


def beach(c):
    h = c.h
    horizon = int(h * 0.5)
    c.gradient([(0, "#2F86E0"), (0.6, "#7CC7F5"), (1, "#D9F3FF")], 0, horizon, 8)
    c.disc(int(c.w * 0.25), int(h * 0.16), max(8, c.w // 14), hexc("#FFF6C9"), hexc("#FFE08A"),
           glow=[(max(13, c.w // 9), hexc("#BFE8FF"))])
    for _ in range(4):
        c.cloud(c.rng.randrange(-10, c.w), c.rng.randrange(int(h * 0.08), int(h * 0.38)), c.rng.randrange(18, 40),
                hexc("#FFFFFF"), hexc("#CDE8F7"))
    sand_top = int(h * 0.72)
    for y in range(horizon, min(c.h, sand_top + int(h * 0.06))):
        t = min(1.0, (y - horizon) / max(1, sand_top - horizon))
        for x in range(c.w):
            col = lerp(hexc("#1767B8"), hexc("#2AC2CF"), t ** 0.8)
            c.put(x, y, col)
    for _ in range(int(c.w * 0.9)):  # wave dashes
        x, y = c.rng.randrange(c.w), c.rng.randrange(horizon + 2, sand_top - 2)
        for dx in range(c.rng.randrange(2, 6)):
            c.put(x + dx, y, hexc("#BFF4F7"))
    shore = c.ridge(sand_top, h * 0.02, 0.5)
    c.fill_below(shore, hexc("#F2D59A"), rim=hexc("#FFFFFF"),
                 texture=lambda x, y, top: hexc("#E6C27E") if (x * 5 + y * 11) % 23 == 0 else hexc("#F2D59A"))
    for px, side in ((int(c.w * 0.14), 1), (int(c.w * 0.86), -1)):  # palms
        base = int(h * 0.9)
        trunk_h = int(h * 0.32)
        top_x, top_y = px, base
        for i in range(trunk_h):
            bend = int(math.sin(i / trunk_h * 1.3) * 8) * side
            for w in range(3):
                col = "#8A5A30" if w == 0 else "#6A4020"
                if i % 4 == 0:
                    col = "#5A3418"
                c.put(px + bend + w, base - i, hexc(col))
            top_x, top_y = px + bend + 1, base - i
        for ang in (-170, -140, -110, -70, -40, -10, 200, 160):
            for r in range(int(h * 0.09)):
                x = top_x + int(math.cos(math.radians(ang)) * r)
                y = top_y + int(math.sin(math.radians(ang)) * r * 0.55 + (r * r) / (h * 0.09))
                for dy in (0, 1):
                    c.put(x, y + dy, hexc("#2E8B3D" if dy == 0 else "#1F6A2C"))
        c.disc(top_x, top_y + 2, 2, hexc("#6A4020"))


def snow(c):
    h = c.h
    c.gradient([(0, "#5FA8E8"), (0.7, "#BFE3FF"), (1, "#F0FAFF")], 0, h, 9)
    for depth, color, rim, amp in ((0.40, "#9DB3D6", "#D3E0F2", 0.15), (0.53, "#7593BF", "#B5CBE6", 0.12),
                                   (0.66, "#55759F", "#9FB8DA", 0.09)):
        heights = c.ridge(h * depth, h * amp, 0.55)
        for x in range(c.w):
            top = int(round(heights[x]))
            for y in range(max(0, top), c.h):
                col = hexc(color)
                if y - top < h * 0.035 + (x * 7 % 5):
                    col = hexc("#F4FAFF")
                elif y - top < h * 0.045 + (x * 7 % 5) and BAYER4[y % 4][x % 4] < 8:
                    col = hexc("#F4FAFF")
                if y == top:
                    col = hexc("#FFFFFF")
                c.put(x, y, col)
    c.fill_below(c.ridge(h * 0.84, h * 0.015, 0.5), hexc("#EEF6FF"), rim=hexc("#FFFFFF"))
    x = -4
    while x < c.w + 8:
        c.pine(x, int(h * 0.86) + c.rng.randrange(3), int(h * c.rng.uniform(0.1, 0.16)), hexc("#1F4A3A"),
               hexc("#EAF4FF"), hexc("#3A2618"))
        x += c.rng.randrange(10, 20)
    for _ in range(int(c.w * c.h * 0.0025)):
        c.put(c.rng.randrange(c.w), c.rng.randrange(c.h), hexc("#FFFFFF"))


def desert(c):
    h = c.h
    c.gradient([(0, "#F27B35"), (0.45, "#FFB357"), (0.8, "#FFE09A"), (1, "#FFF2CC")], 0, h, 9)
    c.disc(int(c.w * 0.7), int(h * 0.3), max(12, c.w // 8), hexc("#FFF7D6"), hexc("#FFE38A"),
           glow=[(max(18, c.w // 5), hexc("#FFCB70"))])
    # Pyramids.
    for px, size, col, shade in ((0.28, 0.22, "#D99A4E", "#A8692E"), (0.48, 0.16, "#E0A85C", "#B07438")):
        cx, base, half = int(c.w * px), int(h * 0.62), int(c.w * size / 2)
        for i in range(half):
            y = base - i
            for x in range(cx - half + i, cx + half - i + 1):
                c.put(x, y, hexc(shade) if x > cx else hexc(col))
    for depth, col, rim in ((0.6, "#E8B067", "#F7D394"), (0.7, "#D9964C", "#F2C27A"), (0.82, "#C47F3A", "#E3A55E")):
        c.fill_below(c.ridge(h * depth, h * 0.03, 0.45), hexc(col), rim=hexc(rim))
    for x in (int(c.w * 0.15), int(c.w * 0.9)):  # cacti
        base = int(h * 0.92)
        for i in range(int(h * 0.12)):
            c.put(x, base - i, hexc("#3E8B47"))
            c.put(x + 1, base - i, hexc("#2D6B35"))
        for side in (-1, 1):
            arm_y = base - int(h * 0.06) - (3 if side > 0 else 0)
            for i in range(3):
                c.put(x + side * (2 + i), arm_y, hexc("#3E8B47"))
            for i in range(5):
                c.put(x + side * 4, arm_y - i, hexc("#3E8B47"))


def neon(c):
    h = c.h
    c.gradient([(0, "#0B0420"), (0.4, "#2A0B4E"), (0.7, "#7A1F7A"), (1, "#FF5FA2")], 0, int(h * 0.75), 10)
    c.stars(int(c.w * c.h * 0.004), [hexc("#FFFFFF"), hexc("#FF9AD5")], int(h * 0.4))
    c.disc(c.w // 2, int(h * 0.5), max(14, c.w // 6), hexc("#FFD36E"), None)
    for y in range(int(h * 0.42), int(h * 0.62), 3):  # retro sun stripes
        for x in range(c.w // 2 - c.w // 6 - 2, c.w // 2 + c.w // 6 + 3):
            if c.get(x, y) == hexc("#FFD36E"):
                c.put(x, y, hexc("#7A1F7A"))
    for layer, (col, win, min_h, max_h) in enumerate(((("#2A1240"), ("#FF5FA2"), 0.18, 0.4),
                                                       (("#160A26"), ("#5FE3FF"), 0.12, 0.33))):
        x = -c.rng.randrange(6)
        while x < c.w:
            bw = c.rng.randrange(10, 24)
            bh = int(h * c.rng.uniform(min_h, max_h))
            top = int(h * 0.8) - bh + layer * int(h * 0.05)
            for yy in range(top, h):
                for xx in range(x, x + bw):
                    c.put(xx, yy, hexc(col))
            for yy in range(top + 3, int(h * 0.8), 4):
                for xx in range(x + 2, x + bw - 2, 3):
                    if c.rng.random() < 0.45:
                        c.put(xx, yy, hexc(win))
            x += bw + c.rng.randrange(0, 4)
    for y in range(int(h * 0.86), h):  # neon grid floor
        for x in range(c.w):
            on = (y - int(h * 0.86)) % 4 == 0 or (x - c.w // 2) % max(1, (y - int(h * 0.84))) == 0
            c.put(x, y, hexc("#FF5FA2") if on else hexc("#12051F"))


def crystal(c):
    h = c.h
    c.gradient([(0, "#07040F"), (0.5, "#1B0F33"), (1, "#2E1A52")], 0, h, 8)
    for _ in range(int(c.w * 0.5)):
        c.put(c.rng.randrange(c.w), c.rng.randrange(c.h), hexc("#3D2A66"))
    palette = [("#5FE3FF", "#B9F5FF", "#2A8FB8"), ("#C77DFF", "#EBC9FF", "#7A3DB8"), ("#7CFFB2", "#D2FFE6", "#2E9E63")]
    for _ in range(int(c.w / 6)):
        base = c.rng.choice([h - 1, c.rng.randrange(int(h * 0.7), h)])
        x = c.rng.randrange(c.w)
        height = c.rng.randrange(int(h * 0.08), int(h * 0.3))
        width = max(2, height // 4)
        mid, light, dark = (hexc(v) for v in c.rng.choice(palette))
        for i in range(height):
            half = int(width * (1 - i / height)) + (1 if i < height - 2 else 0)
            for dx in range(-half, half + 1):
                col = light if dx < 0 else (dark if dx > half // 2 else mid)
                c.put(x + dx, base - i, col)
    for _ in range(int(c.w / 8)):  # stalactites
        x = c.rng.randrange(c.w)
        length = c.rng.randrange(int(h * 0.04), int(h * 0.14))
        for i in range(length):
            half = max(0, int(3 * (1 - i / length)))
            for dx in range(-half, half + 1):
                c.put(x + dx, i, hexc("#140B26"))


def space(c):
    h = c.h
    c.gradient([(0, "#030208"), (1, "#0D0A26")], 0, h, 6)
    for _ in range(3):  # nebula blobs
        cx, cy = c.rng.randrange(c.w), c.rng.randrange(c.h)
        r = c.rng.randrange(c.w // 4, c.w // 2)
        col = hexc(c.rng.choice(["#4B1E78", "#1E4B78", "#781E5A"]))
        for y in range(cy - r, cy + r):
            for x in range(cx - r, cx + r):
                d = math.hypot(x - cx, y - cy) / r
                if d < 1 and BAYER4[y % 4][x % 4] / 16 > d ** 0.8:
                    c.put(x, y, col)
    c.stars(int(c.w * c.h * 0.02), [hexc("#FFFFFF"), hexc("#A8C8FF"), hexc("#FFD6A8")], h, big=10)
    c.disc(int(c.w * 0.3), int(h * 0.7), max(14, c.w // 6), hexc("#E07A4F"), hexc("#9C4A2E"))
    for x in range(int(c.w * 0.3) - c.w // 4, int(c.w * 0.3) + c.w // 4):  # ring
        y = int(h * 0.7) + int((x - c.w * 0.3) * 0.18)
        c.put(x, y, hexc("#F2D3A0"))
        c.put(x, y + 1, hexc("#C9A36E"))
    c.disc(int(c.w * 0.78), int(h * 0.22), max(5, c.w // 22), hexc("#7FD4FF"), hexc("#3A8FC9"))


def ocean(c):
    h = c.h
    c.gradient([(0, "#2FB6E8"), (0.35, "#1478B8"), (0.75, "#0B3F78"), (1, "#061C3F")], 0, h, 10)
    for _ in range(6):  # light shafts
        x0 = c.rng.randrange(c.w)
        for y in range(int(h * 0.6)):
            for dx in range(4):
                x = x0 + dx - y // 4
                if BAYER4[y % 4][x % 4] < 4:
                    c.put(x, y, hexc("#8FE0FF"))
    floor = c.ridge(h * 0.88, h * 0.03, 0.5)
    c.fill_below(floor, hexc("#C9B37A"), rim=hexc("#E8D59C"))
    for _ in range(int(c.w / 6)):  # seaweed
        x = c.rng.randrange(c.w)
        base = int(floor[x])
        for i in range(c.rng.randrange(int(h * 0.05), int(h * 0.22))):
            c.put(x + int(math.sin(i / 4) * 2), base - i, hexc(c.rng.choice(["#2E9E63", "#1F7A4A"])))
    for _ in range(int(c.w / 10)):  # fish
        x, y = c.rng.randrange(c.w), c.rng.randrange(int(h * 0.2), int(h * 0.75))
        col = hexc(c.rng.choice(["#FFB347", "#FF6B6B", "#FFE066"]))
        for dx in range(5):
            c.put(x + dx, y, col)
        c.put(x + 1, y - 1, col)
        c.put(x + 1, y + 1, col)
        c.put(x - 1, y - 1, col)
        c.put(x - 1, y + 1, col)
    for _ in range(int(c.w / 4)):  # bubbles
        x, y = c.rng.randrange(c.w), c.rng.randrange(c.h)
        c.put(x, y, hexc("#CFF4FF"))


def autumn(c):
    h = c.h
    c.gradient([(0, "#6BA9D9"), (0.6, "#F2C98B"), (1, "#F7DDA8")], 0, h, 9)
    for _ in range(3):
        c.cloud(c.rng.randrange(-10, c.w), c.rng.randrange(int(h * 0.08), int(h * 0.3)), c.rng.randrange(18, 36),
                hexc("#FFF4E0"), hexc("#E8C9A0"))
    c.fill_below(c.ridge(h * 0.55, h * 0.05, 0.55), hexc("#B5755A"), rim=hexc("#CC8F6E"))
    c.fill_below(c.ridge(h * 0.66, h * 0.03, 0.5), hexc("#C9682E"), rim=hexc("#E08A45"))
    palettes = [("#E0532E", "#F2884B"), ("#E8A23A", "#F7C969"), ("#B8322A", "#E0603F"), ("#C9862E", "#EBB45A")]
    for row, (base_frac, radius, spacing) in enumerate(((0.72, 7, 16), (0.84, 10, 22))):
        x = -c.rng.randrange(spacing)
        while x < c.w + spacing:
            col = c.rng.choice(palettes)
            c.round_tree(x, int(h * base_frac) + c.rng.randrange(3), radius, hexc(col[0]), hexc(col[1]), hexc("#4A2E1E"))
            x += int(spacing * c.rng.uniform(0.8, 1.2))
        if row == 0:
            c.fill_below(c.ridge(h * 0.76, h * 0.012, 0.5), hexc("#9A6A2E"), rim=hexc("#C08A45"))
    c.fill_below(c.ridge(h * 0.9, h * 0.012, 0.5), hexc("#7A4E22"), rim=hexc("#A86E32"))
    for _ in range(int(c.w * 0.25)):  # falling leaves
        x, y = c.rng.randrange(c.w), c.rng.randrange(int(h * 0.75))
        col = hexc(c.rng.choice(["#E0532E", "#F2A33A", "#B8322A"]))
        c.put(x, y, col)
        c.put(x + 1, y, col)


def volcano(c):
    h = c.h
    c.gradient([(0, "#1A0505"), (0.45, "#5A0F12"), (0.8, "#C2361F"), (1, "#FF8A3D")], 0, h, 10)
    c.stars(int(c.w * c.h * 0.003), [hexc("#FFB37A")], int(h * 0.5))
    cx, top = c.w // 2, int(h * 0.42)
    for y in range(top, h):
        half = int((y - top) * 0.9) + 6
        for x in range(cx - half, cx + half + 1):
            c.put(x, y, hexc("#2B1414") if x > cx else hexc("#3D1C18"))
    for y in range(top, int(h * 0.75)):  # lava rivers
        for k in (-1, 1):
            x = cx + k * int((y - top) * 0.35 + math.sin(y / 5) * 2)
            c.put(x, y, hexc("#FF7A1F"))
            c.put(x + 1, y, hexc("#FFC34D"))
    for _ in range(int(c.w * 0.5)):  # embers
        x = cx + int(c.rng.gauss(0, c.w * 0.12))
        y = top - abs(int(c.rng.gauss(0, h * 0.15)))
        c.put(x, y, hexc(c.rng.choice(["#FF7A1F", "#FFC34D", "#FF4B1F"])))
    c.fill_below(c.ridge(h * 0.9, h * 0.02, 0.5), hexc("#140808"), rim=hexc("#3A1410"))


SCENES = {
    "Meadow": (meadow, 11),
    "StarLake": (starlake, 22),
    "Forest": (forest, 33),
    "Beach": (beach, 44),
    "Snow": (snow, 55),
    "Desert": (desert, 66),
    "Neon": (neon, 77),
    "Crystal": (crystal, 88),
    "Space": (space, 99),
    "Ocean": (ocean, 111),
    "Autumn": (autumn, 122),
    "Volcano": (volcano, 133),
}


def render(name, wide, out_dir):
    draw, seed = SCENES[name]
    w, h = (360, 240) if wide else (240, 360)
    canvas = Canvas(w, h, seed + (1000 if wide else 0))
    draw(canvas)
    path = Path(out_dir) / f"FGPixel{name}{'Wide' if wide else ''}.png"
    canvas.save(path)
    return path


if __name__ == "__main__":
    out = Path(sys.argv[1])
    out.mkdir(parents=True, exist_ok=True)
    names = sys.argv[2:] or list(SCENES)
    for name in names:
        for wide in (False, True):
            print(render(name, wide, out))
