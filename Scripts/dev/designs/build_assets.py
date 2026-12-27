"""Builds FGplay's illustrated cartridges, control skins and painted scenes
from the design sheets (transparent PNGs), and writes QC sheets.

  FGPLAY_DESIGNS_SOURCE=<folder of sheets> FGPLAY_DESIGNS_OUT=<folder> build_assets.py

The cartridge and scene image sets in Sources/FGDesignShared/FGDesign.xcassets
(shared by the iPhone, iPad and Mac apps) and the control skins in
IOSResources/Assets.xcassets/Designs come from OUT.
"""
import json
import os
import sys

import numpy as np
from PIL import Image, ImageDraw
from scipy import ndimage

SRC = os.environ.get("FGPLAY_DESIGNS_SOURCE") or sys.exit("Set FGPLAY_DESIGNS_SOURCE to the folder of design sheets.")
OUT = os.environ.get("FGPLAY_DESIGNS_OUT", "/private/tmp/fgplay-designs")
os.makedirs(OUT, exist_ok=True)


def load(stem):
    return Image.open(os.path.join(SRC, stem + ".PNG")).convert("RGBA")


def components(im, min_area=1500):
    a = np.asarray(im)
    obj = a[..., 3] > 40
    lab, n = ndimage.label(obj)
    boxes = ndimage.find_objects(lab)
    sizes = ndimage.sum(obj, lab, range(1, n + 1))
    comps = [(b, s) for b, s in zip(boxes, sizes) if s > min_area]
    comps.sort(key=lambda t: t[0][1].start)
    return [(b[1].start, b[0].start, b[1].stop, b[0].stop) for b, _ in comps]


def fit(im, longest):
    w, h = im.size
    scale = min(1.0, longest / max(w, h))
    if scale < 1:
        im = im.resize((max(1, round(w * scale)), max(1, round(h * scale))), Image.LANCZOS)
    return im


def trim(im, pad=4):
    box = im.getchannel("A").point(lambda v: 255 if v > 8 else 0).getbbox()
    x0, y0, x1, y1 = box
    return im.crop((max(0, x0 - pad), max(0, y0 - pad), min(im.width, x1 + pad), min(im.height, y1 + pad)))


def circle_crop(im, cx, cy, r, feather=2.0):
    side = int(round(2 * r))
    x0, y0 = int(round(cx - r)), int(round(cy - r))
    crop = im.crop((x0, y0, x0 + side, y0 + side))
    size = side
    yy, xx = np.mgrid[0:size, 0:size]
    d = np.hypot(xx - (size - 1) / 2, yy - (size - 1) / 2)
    mask = np.clip((r - d) / feather + 0.5, 0, 1)
    a = np.asarray(crop).astype(np.float32)
    a[..., 3] *= mask
    return Image.fromarray(a.astype(np.uint8), "RGBA")


def lightness(a):
    return a[..., :3].astype(np.float32).mean(axis=2)


def saturation(a):
    rgb = a[..., :3].astype(np.float32)
    mx, mn = rgb.max(axis=2), rgb.min(axis=2)
    return np.where(mx > 0, (mx - mn) / np.maximum(mx, 1), 0)


def remove_letter(face, rule, radius_fraction=0.62, dilate=4, iterations=600):
    """Erases a letter in the middle of a round button by harmonic inpainting."""
    a = np.asarray(face).astype(np.float32)
    h, w = a.shape[:2]
    yy, xx = np.mgrid[0:h, 0:w]
    alpha = a[..., 3] > 200
    cy, cx = ndimage.center_of_mass(alpha)
    r = np.sqrt(alpha.sum() / np.pi)
    inner = np.hypot(xx - cx, yy - cy) < r * radius_fraction
    mask = inner & rule(a)
    mask = ndimage.binary_closing(mask, iterations=2)
    mask = ndimage.binary_dilation(mask, iterations=dilate) & (np.hypot(xx - cx, yy - cy) < r * 0.8)
    rgb = a[..., :3].copy()
    known = ~mask
    # Start from the mean face colour around the letter.
    ring = inner & known
    if ring.any():
        rgb[mask] = rgb[ring].mean(axis=0)
    for _ in range(iterations):
        avg = (np.roll(rgb, 1, 0) + np.roll(rgb, -1, 0) + np.roll(rgb, 1, 1) + np.roll(rgb, -1, 1)) / 4
        rgb[mask] = avg[mask]
    a[..., :3] = rgb
    return Image.fromarray(np.clip(a, 0, 255).astype(np.uint8), "RGBA"), int(mask.sum())


def save_png(im, name):
    path = os.path.join(OUT, name + ".png")
    im.save(path, optimize=True)
    return path


meta = {"cartridges": {}, "skins": {}, "scenes": {}}

# --- Backgrounds -------------------------------------------------------------
SCENES = [
    ("CrystalGrotto", "33171064-BDD6-4385-B383-B78E8B96A3CF", "Gruta de cristal"),
    ("MoonCastle", "33752A99-72C0-4573-8A46-42C6184E2A87", "Castillo nocturno"),
    ("LavaRealm", "3DA3DCE5-BAD2-4171-9505-2E84EED2B018", "Reino de lava"),
    ("ForestRuins", "464C9084-99DA-42D0-B1E3-2E195E599DE5", "Ruinas del bosque"),
    ("SkyIslands", "81D68210-1242-4EDE-9188-2F75913D5F82", "Islas del cielo"),
    ("MushroomVillage", "97CB4E87-75C9-4B0E-A4D2-51AEB4861FD8", "Aldea de las setas"),
    ("Aurora", "3A17F28F-B552-477A-8A60-D0E776E3E362", "Aurora boreal"),
    ("DesertTemple", "7EC0CB35-BC5C-4687-A16A-5D52AD0A74CC", "Templo del desierto"),
    ("SkySanctuary", "CBFE7A58-95F3-470A-8277-86743E928580", "Santuario celeste"),
    ("SunkenCity", "DD6B9B7F-8362-4D90-8D96-299C8651607A", "Ciudad sumergida"),
]
for name, stem, title in SCENES:
    im = load(stem).convert("RGB")
    tall = im.resize((900, 1200), Image.LANCZOS)
    tall.save(os.path.join(OUT, f"FGPixel{name}.jpg"), quality=86, optimize=True, progressive=True)
    w, h = im.size
    crop_h = round(w * 2 / 3)
    top = min(h - crop_h, max(0, round(h * 0.56 - crop_h / 2)))
    wide = im.crop((0, top, w, top + crop_h)).resize((1080, 720), Image.LANCZOS)
    wide.save(os.path.join(OUT, f"FGPixel{name}Wide.jpg"), quality=86, optimize=True, progressive=True)
    meta["scenes"][name] = title

# --- Cartridges --------------------------------------------------------------
CARTRIDGES = [
    ("pixelPocket", "5911B8F5-AB1A-461C-AF92-4A7C1B0DBE46", "Portátil pixel"),
    ("pixelEightBit", "67626203-9313-4EBE-AE1E-CAC2C4D340B6", "8 bits pixel"),
    ("pixelSuper", "808169A6-CD3F-4669-B3B4-3050B7A65E9D", "16 bits pixel"),
    ("pixelCard", "1FE89D5D-7C2D-40A4-ADB3-76E7CE5D392B", "Tarjeta pixel"),
    ("pixelAdvance", "988CA720-4EF4-4253-8FC5-C79F03865ACA", "Avanzada pixel"),
    ("pixelRedCard", "BEA0654E-E575-4E9B-A4FA-4029FE520111", "Tarjeta roja"),
    ("pixelSixtyFour", "E985752B-8731-477A-818D-B64F87158BC4", "64 pixel"),
    ("realSuper", "0049FD62-07A6-4ECF-8066-D5451A32718A", "16 bits lila"),
    ("realFamily", "2300B9CC-49DD-4C3E-A910-FB948333818A", "Familiar"),
    ("realBlack", "26C6B272-0A86-4E88-8AA7-B8DC6F897EC5", "Negro 16 bits"),
    ("realPocket", "75E481AF-58F7-483F-B09F-83BC237636F7", "Portátil gris"),
    ("realGrape", "FB291BA3-B573-4D07-948A-1A409B6623FB", "Lila translúcido"),
    ("realCrystal", "089150FF-513C-435D-BB49-720E6952D201", "Cristal neón"),
    ("realTeal", "2393DE6A-6D7C-4389-B687-2E3993059320", "Turquesa"),
    ("realGold", "46407487-E8D2-4439-A0C9-8FB8E8ABF4E5", "Oro"),
]
for name, stem, title in CARTRIDGES:
    im = trim(load(stem), pad=2)
    a = np.asarray(im)
    clear = a[..., 3] <= 40
    lab, n = ndimage.label(clear)
    border = set(np.unique(np.concatenate([lab[0], lab[-1], lab[:, 0], lab[:, -1]])))
    best = None
    for i, b in enumerate(ndimage.find_objects(lab), start=1):
        if i in border or b is None:
            continue
        area = int((lab[b] == i).sum())
        if best is None or area > best[0]:
            best = (area, b)
    y, x = best[1]
    w, h = im.size
    window = [x.start / w, y.start / h, (x.stop - x.start) / w, (y.stop - y.start) / h]
    out = fit(im, 640)
    asset = "FGCart" + name[0].upper() + name[1:]
    save_png(out, asset)
    meta["cartridges"][name] = {"asset": asset, "title": title, "aspect": w / h,
                                "window": [round(v, 4) for v in window]}

# --- Control skins -----------------------------------------------------------
def letter_rule_light(threshold, max_sat=1.0):
    return lambda a: (lightness(a) > threshold) & (saturation(a) <= max_sat)


def letter_rule_dark(threshold):
    return lambda a: lightness(a) < threshold


def letter_rule_gold(a):
    rgb = a[..., :3].astype(np.float32)
    return (lightness(a) > 150) & (rgb[..., 0] - rgb[..., 2] > 70)


SKINS = []


def skin(name, title, stem, dpad=None, faces=(), knob=None, base=None):
    SKINS.append((name, title, stem, dpad, faces, knob, base))


# faces: list of (kind, args); kinds: "comp" i | "circle" (comp, cx, cy, r as fractions of the comp box)
skin("classicRed", "Clásico rojo", "245F3895-EB4E-4E63-BD60-7FCC6E453B23", dpad=0,
     faces=[("comp", 2, letter_rule_light(185, 0.45)), ("comp", 1, letter_rule_light(185, 0.45))])
skin("crystalBlue", "Cristal azul", "5B11C4B5-9A36-4CA7-B09F-7C88CDD4CF51", dpad=0,
     faces=[("comp", 2, letter_rule_light(175, 0.55)), ("comp", 1, letter_rule_light(175, 0.55))])
skin("eightBit", "8 bits", "67295F58-F779-4F2C-B2AF-4613A39CAF3B", dpad=0,
     faces=[("blob", 1, 0.286, 0.667, 0.55, 50, 1.16), ("blob", 1, 0.732, 0.378, 0.55, 50, 1.16)])
skin("rainbow16", "Arcoíris 16", "8C2A1EBB-AB9A-449B-ACA0-30FB7683CE3F", dpad=0,
     faces=[("blob", 1, 0.735, 0.47, 0.3, 110, 1.13), ("blob", 1, 0.505, 0.232, 0.3, 110, 1.13),
            ("blob", 1, 0.265, 0.47, 0.3, 110, 1.13), ("blob", 1, 0.505, 0.71, 0.3, 110, 1.13)])
skin("holo", "Holográfico", "07085833-9CF4-4F15-B46A-3ECCC549D97F", base=0,
     faces=[("circle", 2, 0.5, 0.5, 0.49, letter_rule_light(200, 0.5)), ("circle", 1, 0.5, 0.5, 0.49, letter_rule_light(200, 0.5))])
skin("arcade", "Recreativa", "87B73FA2-83CD-413F-926B-54F90CCF1663", knob=0,
     faces=[("comp", 1, None)])
skin("bronze", "Bronce", "A764D2E8-58FD-4120-84BF-51666D832EBA", dpad=0,
     faces=[("comp", 2, letter_rule_gold), ("comp", 1, letter_rule_gold)])
skin("snow", "Nieve", "D3948B62-FA58-4980-BC4D-0855D60E301E", dpad=0,
     faces=[("circle", 1, 0.75, 0.5, 0.215, letter_rule_dark(150)), ("circle", 1, 0.25, 0.5, 0.215, letter_rule_dark(150))])
skin("neonBlue", "Neón azul", "28A7FD72-97BC-479D-BC14-FA9336714E52", dpad=0,
     faces=[("circle", 1, 0.5, 0.245, 0.18)])
skin("arcadeOrange", "Recreativa naranja", "3EB646D1-AAA3-4CA1-948D-90A09CDA8409", knob=0,
     faces=[("box", 1, 0.0, 0.0, 0.25, 1.0)])
skin("galaxy", "Galaxia", "4FD5F075-14AB-4140-9246-3D2FF1548AD2", dpad=0,
     faces=[("blob", 1, 0.5, 0.26, 0.45, 70, 1.1), ("blob", 1, 0.26, 0.5, 0.45, 70, 1.1)])
skin("pastel", "Pastel", "69F48D19-A3E5-4BF3-AF7F-17E9564B8B53", dpad=0,
     faces=[("blob", 1, 0.5, 0.277, 0.28, 120, 1.1), ("blob", 1, 0.775, 0.5, 0.28, 120, 1.1),
            ("blob", 1, 0.225, 0.5, 0.28, 120, 1.1), ("blob", 1, 0.5, 0.723, 0.28, 120, 1.1)])
skin("copper", "Cobre", "838C10DD-810A-49BA-821A-0985DA364B77", dpad=0,
     faces=[("circle", 1, 0.498, 0.232, 0.168)])
skin("emerald", "Esmeralda", "A18D26D8-672D-4213-BDC4-373963395BDC", dpad=0,
     faces=[("circle", 1, 0.5, 0.256, 0.172), ("circle", 1, 0.231, 0.497, 0.172)])
skin("pearl", "Perla", "A60EF81D-0D4E-481E-B888-83E247713DD7", base=0, dpad=0,
     faces=[("circle", 1, 0.505, 0.233, 0.172)])
skin("family", "Familiar", "DA319B22-6F42-4D5A-986B-AD30F1FF01D4", dpad=0,
     faces=[("circle", 1, 0.292, 0.59, 0.182), ("circle", 1, 0.726, 0.417, 0.178)])

for name, title, stem, dpad, faces, knob, base in SKINS:
    im = load(stem)
    comps = components(im)
    entry = {"title": title, "faces": []}
    cap = name[0].upper() + name[1:]
    if dpad is not None:
        out = fit(trim(im.crop(comps[dpad])), 360)
        save_png(out, f"FGSkin{cap}Dpad")
        entry["dpad"] = f"FGSkin{cap}Dpad"
    if base is not None:
        out = fit(trim(im.crop(comps[base])), 360)
        save_png(out, f"FGSkin{cap}Base")
        entry["base"] = f"FGSkin{cap}Base"
    if knob is not None:
        x0, y0, x1, y1 = comps[knob]
        stick = im.crop(comps[knob])
        # The ball on top of an arcade stick: the widest dark disc in the top half.
        sa = np.asarray(stick)
        top = sa[: sa.shape[0] // 2]
        cols = np.where((top[..., 3] > 200).any(axis=0))[0]
        rows = np.where((top[..., 3] > 200).any(axis=1))[0]
        ball_w = cols.max() - cols.min()
        r = ball_w / 2 * 0.98
        cx = (cols.min() + cols.max()) / 2
        cy = rows.min() + r
        out = fit(circle_crop(stick, cx, cy, r), 200)
        save_png(out, f"FGSkin{cap}Knob")
        entry["knob"] = f"FGSkin{cap}Knob"
    for i, spec in enumerate(faces):
        kind = spec[0]
        if kind == "comp":
            face = trim(im.crop(comps[spec[1]]))
            rule = spec[2]
            if rule is not None:
                face, erased = remove_letter(face, rule)
                entry.setdefault("erased", []).append(erased)
        elif kind == "circle":
            x0, y0, x1, y1 = comps[spec[1]]
            w = x1 - x0
            h = y1 - y0
            face = circle_crop(im, x0 + spec[2] * w, y0 + spec[3] * h, spec[4] * w)
            if len(spec) > 5:
                face, erased = remove_letter(face, spec[5])
                entry.setdefault("erased", []).append(erased)
        elif kind == "blob":
            # ("blob", comp, est_x, est_y, sat_min, light_min, ring): the coloured
            # disc nearest the estimate, recentred, plus its rim.
            x0, y0, x1, y1 = comps[spec[1]]
            w = x1 - x0
            h = y1 - y0
            ga = np.asarray(im.crop(comps[spec[1]]))
            m = (ga[..., 3] > 200) & (saturation(ga) >= spec[4]) & (lightness(ga) >= spec[5])
            m = ndimage.binary_opening(m, iterations=3)
            m = ndimage.binary_fill_holes(m)
            lab, n = ndimage.label(m)
            ex, ey = spec[2] * w, spec[3] * h
            best = None
            for k in range(1, n + 1):
                area = (lab == k).sum()
                if area < 0.01 * w * h:
                    continue
                cy, cx = ndimage.center_of_mass(lab == k)
                dist = np.hypot(cx - ex, cy - ey)
                if best is None or dist < best[0]:
                    best = (dist, cx, cy, area)
            _, cx, cy, area = best
            r = np.sqrt(area / np.pi) * spec[6]
            face = circle_crop(im, x0 + cx, y0 + cy, r)
            entry.setdefault("blobs", []).append([round(cx / w, 3), round(cy / h, 3), round(r / w, 3)])
        elif kind == "box":
            x0, y0, x1, y1 = comps[spec[1]]
            w = x1 - x0
            h = y1 - y0
            face = trim(im.crop((round(x0 + spec[2] * w), round(y0 + spec[3] * h),
                                 round(x0 + (spec[2] + spec[4]) * w), round(y0 + (spec[3] + spec[5]) * h))))
        face = fit(face, 220)
        asset = f"FGSkin{cap}Face{i + 1}"
        save_png(face, asset)
        entry["faces"].append(asset)
    meta["skins"][name] = entry

with open(os.path.join(OUT, "meta.json"), "w") as f:
    json.dump(meta, f, indent=1, ensure_ascii=False)

# --- QC sheet ----------------------------------------------------------------
def checker(size, step=12):
    img = Image.new("RGBA", size, (230, 230, 230, 255))
    d = ImageDraw.Draw(img)
    for y in range(0, size[1], step):
        for x in range(0, size[0], step):
            if (x // step + y // step) % 2:
                d.rectangle([x, y, x + step - 1, y + step - 1], fill=(200, 200, 200, 255))
    return img


rows = []
for name, entry in meta["skins"].items():
    items = [entry.get(k) for k in ("dpad", "base", "knob")] + entry["faces"]
    items = [i for i in items if i]
    row = Image.new("RGBA", (180 * 6, 200), (255, 255, 255, 255))
    d = ImageDraw.Draw(row)
    d.text((4, 2), name, fill=(0, 0, 0, 255))
    for k, asset in enumerate(items[:6]):
        im = Image.open(os.path.join(OUT, asset + ".png"))
        im.thumbnail((170, 170))
        tile = checker((176, 176))
        tile.alpha_composite(im, ((176 - im.width) // 2, (176 - im.height) // 2))
        row.paste(tile, (k * 180 + 2, 20))
    rows.append(row)
sheet = Image.new("RGB", (180 * 6, 200 * len(rows)), "white")
for i, r in enumerate(rows):
    sheet.paste(r.convert("RGB"), (0, i * 200))
sheet.save(os.path.join(OUT, "qc_skins.jpg"), quality=85)

tiles = []
for name, entry in meta["cartridges"].items():
    im = Image.open(os.path.join(OUT, entry["asset"] + ".png"))
    im.thumbnail((240, 240))
    tile = Image.new("RGBA", (250, 270), (40, 40, 60, 255))
    art = Image.new("RGBA", im.size, (255, 120, 0, 255))
    dd = ImageDraw.Draw(art)
    for y in range(0, im.height, 16):
        dd.line([(0, y), (im.width, y)], fill=(255, 220, 0, 255), width=6)
    wx, wy, ww, wh = entry["window"]
    grow = 0.01
    box = (round((wx - grow) * im.width), round((wy - grow) * im.height),
           round((wx + ww + grow) * im.width), round((wy + wh + grow) * im.height))
    canvas = Image.new("RGBA", im.size, (0, 0, 0, 0))
    canvas.paste(art.crop(box), box[:2])
    canvas.alpha_composite(im)
    tile.alpha_composite(canvas, ((250 - im.width) // 2, 5))
    ImageDraw.Draw(tile).text((5, 252), name, fill=(255, 255, 255, 255))
    tiles.append(tile)
cols = 5
sheet = Image.new("RGB", (250 * cols, 270 * ((len(tiles) + cols - 1) // cols)), "black")
for i, t in enumerate(tiles):
    sheet.paste(t.convert("RGB"), ((i % cols) * 250, (i // cols) * 270))
sheet.save(os.path.join(OUT, "qc_cartridges.jpg"), quality=85)
print(json.dumps({k: v.get("erased") for k, v in meta["skins"].items() if v.get("erased")}))
