"""Models of the stacks that are not items: materials and harvest outputs, as they lie on the ground (Phase 403).

``gen_item_assets.py`` builds each item from its fabric ``shape``; a material or a harvest output has none. This module
draws them from the same primitives, from the form and colour ``gen_holdable_icons.py`` already gives each id, so an icon
and its model never disagree about what a thing is. Every model rests on y = 0 round the origin and is at most
``MAX_TRIS`` triangles. ``gen_item_assets.py`` writes them, checks them and lists them in the manifest.
"""
import math
import random
import zlib

import holdables
import gen_item_assets as g


def _tone(rgb, k):
    """rgb scaled towards black (k < 1) or white (k > 1)."""
    if k <= 1:
        return tuple(round(c * k) for c in rgb)
    return tuple(round(c + (255 - c) * (k - 1)) for c in rgb)


def _lump(rng, c, r, squash=0.7, rings=4, segs=7, rough=0.16):
    """A rough stone: a low sphere whose rows and columns are pushed in and out, its foot cut flat at y = 0."""
    push = {}

    def at(ring, seg):
        seg %= segs
        key = (ring, 0 if ring in (0, rings) else seg)
        k = push.setdefault(key, 1.0 + rng.uniform(-rough, rough))
        phi, ang = math.pi * ring / rings, 2 * math.pi * seg / segs
        return (c[0] + r * k * math.sin(phi) * math.cos(ang), max(0.0, c[1] + r * k * squash * math.cos(phi)),
                c[2] + r * k * math.sin(phi) * math.sin(ang))
    tris = []
    for s in range(segs):
        tris.append((at(0, 0), at(1, s + 1), at(1, s)))
        tris.append((at(rings, 0), at(rings - 1, s), at(rings - 1, s + 1)))
        for k in range(1, rings - 1):
            tris += g._quad(at(k, s), at(k, s + 1), at(k + 1, s + 1), at(k + 1, s))
    return g._outward(tris)


def _slab(points, y0, y1):
    """A flat outline (x, z) extruded from y0 to y1: a hide, a scale, a wing."""
    n = len(points)
    cx, cz = sum(p[0] for p in points) / n, sum(p[1] for p in points) / n
    tris = []
    for i in range(n):
        (ax, az), (bx, bz) = points[i], points[(i + 1) % n]
        tris += [((cx, y1, cz), (bx, y1, bz), (ax, y1, az)), ((cx, y0, cz), (ax, y0, az), (bx, y0, bz))]
        tris += g._quad((ax, y0, az), (ax, y1, az), (bx, y1, bz), (bx, y0, bz))
    return g._outward(tris)


def _curve(points, radii, n=6):
    """A tapering tube through `points` (each a cone frustum of its own): horns, fangs, tusks."""
    tris = []
    for (p0, p1), (r0, r1) in zip(zip(points, points[1:]), zip(radii, radii[1:])):
        d = g._norm(g._sub(p1, p0))
        side = g._norm(g._cross(d, (0.0, 1.0, 0.0) if abs(d[1]) < 0.9 else (1.0, 0.0, 0.0)))
        up = g._cross(d, side)

        def ring(p, r):
            return [tuple(p[k] + r * (math.cos(a) * side[k] + math.sin(a) * up[k]) for k in range(3))
                    for a in (2 * math.pi * i / n for i in range(n))]
        a, b, part = ring(p0, r0), ring(p1, r1), []
        for i in range(n):
            j = (i + 1) % n
            part += [(p0, a[j], a[i]), (p1, b[i], b[j])] + g._quad(a[i], a[j], b[j], b[i])
        tris += g._outward(part)
    return tris


# --- materials -------------------------------------------------------------

def _ore(rng, rgb):
    """A lump of the ore's own colour, with brighter faces of it breaking out of the rock."""
    crystals = []
    for x, z, y, r in ((0.10, 0.05, 0.13, 0.055), (-0.09, 0.08, 0.10, 0.05), (0.01, -0.12, 0.11, 0.05), (-0.02, 0.01, 0.20, 0.06)):
        crystals += g.bipyramid((x, y, z), [r * rng.uniform(0.85, 1.15) for _ in range(4)], r * 1.5, r, rng)
    return [("rock", _tone(rgb, 0.62), _lump(rng, (0, 0.10, 0), 0.19)), ("ore", _tone(rgb, 1.25), crystals)]


def _log(rng, rgb):
    """A felled log: bark, pale sawn ends and the stub of a branch."""
    y = 0.13
    bark = g.cylinder(2, -0.42, 0.42, (0.0, y), y, y * 0.92, 9)
    stub = _curve([(0.06, y + 0.08, 0.12), (0.13, y + 0.19, 0.20)], [0.045, 0.03], 5)
    ends = g.cylinder(2, 0.42, 0.432, (0.0, y), y * 0.80, None, 9) + g.cylinder(2, -0.432, -0.42, (0.0, y), y * 0.86, None, 9)
    return [("bark", rgb, bark + stub), ("cut", _tone(rgb, 1.55), ends)]


def _sheaf(rng, rgb):
    """A bundle of stalks tied in the middle, its ends fanned out."""
    stalks = []
    for i in range(7):
        a = 2 * math.pi * i / 7
        dx, dy = 0.045 * math.cos(a), 0.045 * math.sin(a)
        k = rng.uniform(1.6, 2.4)
        stalks += _curve([(dx * k, 0.10 + dy * k, -0.34), (dx, 0.10 + dy, 0.0), (dx * k, 0.10 + dy * k, 0.34)], [0.012, 0.02, 0.01], 4)
    return [("stalks", rgb, stalks), ("tie", _tone(rgb, 0.55), g.cylinder(2, -0.035, 0.035, (0.0, 0.10), 0.078, None, 8))]


def _pile(rng, rgb):
    """A heap of loose ground with a few clods round its foot."""
    segs, tris = 9, []
    foot = [(0.24 * rng.uniform(0.86, 1.12), 2 * math.pi * i / segs) for i in range(segs)]
    low = [(r * math.cos(a), 0.0, r * math.sin(a)) for r, a in foot]
    mid = [(r * 0.62 * math.cos(a), 0.105 * rng.uniform(0.85, 1.15), r * 0.62 * math.sin(a)) for r, a in foot]
    top = (0.01, 0.17, -0.01)
    for i in range(segs):
        j = (i + 1) % segs
        tris += g._quad(low[i], mid[i], mid[j], low[j]) + [(mid[i], top, mid[j]), ((0.0, 0.0, 0.0), low[i], low[j])]
    clods = []
    for a in (0.4, 2.3, 4.4):
        clods += _lump(rng, (0.25 * math.cos(a), 0.02, 0.25 * math.sin(a)), 0.045, 0.8, 3, 5)
    return [("heap", rgb, g._outward(tris)), ("clods", _tone(rgb, 0.78), clods)]


def _block(rng, rgb):
    """A dressed block on a darker foot course."""
    return [("block", rgb, g.prism(1, 0.05, 0.27, (0.0, 0.0), (0.15, 0.19), (0.14, 0.18))),
            ("foot", _tone(rgb, 0.72), g.prism(1, 0.0, 0.05, (0.0, 0.0), (0.165, 0.205)))]


def _sod(rng, rgb):
    """A cut square of turf: earth below, blades above."""
    blades = []
    for i in range(12):
        x, z = rng.uniform(-0.15, 0.15), rng.uniform(-0.15, 0.15)
        blades += _curve([(x, 0.11, z), (x + rng.uniform(-0.03, 0.03), rng.uniform(0.17, 0.22), z + rng.uniform(-0.03, 0.03))], [0.014, 0.003], 3)
    return [("earth", (112, 78, 52), g.prism(1, 0.0, 0.08, (0.0, 0.0), (0.17, 0.17), (0.18, 0.18))),
            ("turf", rgb, g.prism(1, 0.08, 0.12, (0.0, 0.0), (0.185, 0.185), (0.175, 0.175)) + blades)]


def _bars(rng, rgb):
    """Three bars, two below and one across: worked metal, not an ore."""
    return [("bars", rgb, g.prism(2, -0.2, 0.2, (-0.07, 0.04), (0.05, 0.04)) + g.prism(2, -0.2, 0.2, (0.07, 0.04), (0.05, 0.04))),
            ("top", _tone(rgb, 1.2), g.prism(0, -0.2, 0.2, (0.12, 0.0), (0.04, 0.05)))]


# --- harvest outputs -------------------------------------------------------

def _hide(rng, rgb):
    """A folded hide: three folds, the paler inside showing between them."""
    def fold(k, y0, y1, dx):
        pts = [(-0.24, -0.15), (-0.05, -0.19), (0.17, -0.16), (0.24, -0.02), (0.18, 0.16), (-0.02, 0.18), (-0.21, 0.14), (-0.26, 0.0)]
        return _slab([(x * k + dx + rng.uniform(-0.01, 0.01), z * k + rng.uniform(-0.01, 0.01)) for x, z in pts], y0, y1)
    return [("fur", rgb, fold(1.0, 0.0, 0.045, 0.0) + fold(0.9, 0.06, 0.10, 0.02)), ("skin", _tone(rgb, 1.5), fold(0.93, 0.045, 0.06, 0.01))]


def _tuft(rng, rgb):
    tris = []
    for i in range(11):
        a, lean = 2 * math.pi * i / 11, rng.uniform(0.08, 0.2)
        x, z = math.cos(a), math.sin(a)
        tris += _curve([(0.03 * x, 0.0, 0.03 * z), (lean * x * 0.6, 0.13, lean * z * 0.6), (lean * x, rng.uniform(0.16, 0.24), lean * z)], [0.03, 0.02, 0.003], 3)
    return [("fur", rgb, tris), ("root", _tone(rgb, 0.6), _lump(rng, (0, 0.02, 0), 0.06, 0.7, 3, 6))]


def _meat(rng, rgb):
    """A thick cut with a rim of fat and the bone it was cut from."""
    pts = [(-0.18, -0.06), (-0.10, -0.14), (0.06, -0.15), (0.19, -0.08), (0.20, 0.05), (0.08, 0.13), (-0.08, 0.12), (-0.19, 0.05)]
    return [("fat", (238, 214, 190), _slab([(x * 1.09, z * 1.12) for x, z in pts], 0.0, 0.065)),
            ("meat", rgb, _slab(pts, 0.012, 0.085)),
            ("bone", (236, 228, 206), g.cylinder(1, 0.085, 0.10, (-0.01, 0.07), 0.032, None, 7))]


def _bone(rng, rgb):
    """A long bone with a pair of knuckles at each end."""
    y, ends = 0.055, []
    for z in (-0.24, 0.24):
        for x in (-0.035, 0.035):
            ends += g.sphere((x, y, z), 0.05, 4, 6)
    return [("shaft", rgb, _curve([(0, y, -0.22), (0, y, 0.0), (0, y, 0.22)], [0.036, 0.028, 0.036], 7)), ("knuckles", _tone(rgb, 1.25), ends)]


def _fang(rng, rgb):
    pts = [(-0.17, 0.05, 0.0), (-0.06, 0.05, 0.05), (0.07, 0.045, 0.05), (0.2, 0.03, -0.02)]
    return [("fang", rgb, _curve(pts, [0.05, 0.045, 0.028, 0.003], 7)), ("root", _tone(rgb, 0.62), g.sphere((-0.18, 0.05, -0.005), 0.05, 4, 7))]


def _horn(rng, rgb):
    pts = [(-0.22, 0.08, -0.05), (-0.08, 0.08, 0.09), (0.08, 0.085, 0.10), (0.21, 0.12, 0.0), (0.24, 0.2, -0.09)]
    rings = []
    for a, b, r in ((pts[0], pts[1], 0.084), (pts[1], pts[2], 0.07)):
        mid = tuple((a[k] + b[k]) / 2 for k in range(3))
        d = g._norm(g._sub(b, a))
        rings += _curve([tuple(mid[k] - d[k] * 0.012 for k in range(3)), tuple(mid[k] + d[k] * 0.012 for k in range(3))], [r, r], 7)
    return [("horn", rgb, _curve(pts, [0.08, 0.07, 0.05, 0.028, 0.004], 7)), ("rings", _tone(rgb, 1.35), rings)]


def _feather(rng, rgb):
    vane = [(-0.03, -0.12), (-0.065, 0.02), (-0.05, 0.18), (0.0, 0.28), (0.05, 0.17), (0.06, 0.0), (0.03, -0.12)]
    return [("vane", rgb, _slab(vane, 0.008, 0.02)), ("tip", _tone(rgb, 0.55), _slab([(-0.045, 0.19), (0.0, 0.285), (0.045, 0.18)], 0.006, 0.024)),
            ("quill", (238, 232, 214), _curve([(0, 0.014, -0.28), (0, 0.016, 0.0), (0, 0.016, 0.26)], [0.014, 0.012, 0.004], 5))]


def _wing(rng, rgb):
    skin = [(-0.24, -0.10), (-0.05, -0.06), (0.24, -0.16), (0.13, 0.02), (0.20, 0.16), (0.03, 0.10), (-0.06, 0.22), (-0.13, 0.06)]
    bones = _curve([(-0.24, 0.03, -0.10), (-0.05, 0.05, -0.06), (0.24, 0.025, -0.16)], [0.03, 0.026, 0.006], 5)
    bones += _curve([(-0.05, 0.045, -0.06), (0.2, 0.02, 0.16)], [0.02, 0.005], 5) + _curve([(-0.05, 0.045, -0.06), (-0.06, 0.02, 0.22)], [0.02, 0.005], 5)
    return [("skin", rgb, _slab(skin, 0.0, 0.018)), ("bones", _tone(rgb, 0.6), bones)]


def _scale(rng, rgb):
    pts = [(0.0, -0.17), (0.12, -0.10), (0.15, 0.03), (0.08, 0.15), (0.0, 0.2), (-0.08, 0.15), (-0.15, 0.03), (-0.12, -0.10)]
    ridge = g._hexa([(-0.02, 0.03, -0.14), (0.02, 0.03, -0.14), (0.02, 0.03, 0.16), (-0.02, 0.03, 0.16)],
                    [(-0.004, 0.065, -0.10), (0.004, 0.065, -0.10), (0.004, 0.045, 0.14), (-0.004, 0.045, 0.14)])
    return [("scale", rgb, _slab(pts, 0.0, 0.022)), ("shine", _tone(rgb, 1.4), _slab([(x * 0.72, z * 0.72) for x, z in pts], 0.022, 0.036) + ridge)]


def _trophy(rng, rgb):
    """A crest: a disc with a horned rim standing on its edge."""
    rim = []
    for i in range(5):
        a = math.pi * (0.1 + 0.2 * i)
        x, y = math.cos(a), math.sin(a)
        rim += _curve([(0.12 * x, 0.15 + 0.12 * y, 0.0), (0.2 * x, 0.15 + 0.2 * y, 0.0)], [0.03, 0.004], 4)
    return [("disc", rgb, g.cylinder(2, -0.03, 0.03, (0.0, 0.15), 0.14, None, 10)), ("rim", _tone(rgb, 0.6), rim + g.prism(1, 0.0, 0.04, (0.0, 0.0), (0.06, 0.1))),
            ("boss", _tone(rgb, 1.45), g.cylinder(2, 0.03, 0.055, (0.0, 0.15), 0.07, 0.04, 7))]


def _organ(rng, rgb):
    tubes = _curve([(0.05, 0.16, 0.0), (0.09, 0.23, 0.03), (0.16, 0.26, 0.05)], [0.04, 0.034, 0.03], 6)
    tubes += _curve([(-0.04, 0.16, 0.02), (-0.08, 0.24, 0.0)], [0.034, 0.026], 6)
    return [("organ", rgb, _lump(rng, (0, 0.09, 0), 0.14, 0.95, 5, 8, 0.08)), ("tubes", _tone(rgb, 0.6), tubes)]


def _vial(rng, rgb):
    glass = (206, 222, 226)
    return [("liquid", rgb, g.cylinder(1, 0.0, 0.15, (0.0, 0.0), 0.07, 0.075, 8)), ("glass", glass, g.cylinder(1, 0.15, 0.19, (0.0, 0.0), 0.075, 0.032, 8) + g.cylinder(1, 0.19, 0.24, (0.0, 0.0), 0.032, None, 8)),
            ("cork", (150, 108, 66), g.cylinder(1, 0.24, 0.28, (0.0, 0.0), 0.026, 0.03, 7))]


def _sac(rng, rgb):
    return [("sac", rgb, _lump(rng, (0, 0.09, 0), 0.13, 0.85, 5, 8, 0.06)), ("neck", _tone(rgb, 0.55), _curve([(0, 0.18, 0), (0.03, 0.24, 0.01), (0.09, 0.27, 0.02)], [0.05, 0.024, 0.03], 6))]


def _crystal(rng, rgb):
    """A cluster of standing crystals grown from one foot."""
    big, small = [], []
    for x, z, h, r, out in ((0.0, 0.0, 0.32, 0.055, big), (0.08, 0.04, 0.2, 0.04, big), (-0.08, 0.03, 0.23, 0.042, small), (0.01, -0.09, 0.16, 0.036, small)):
        tip = (x * 1.9, h, z * 1.9)
        out += _curve([(x, 0.0, z), tuple(x_ * 0.72 for x_ in (tip[0], tip[1], tip[2])), tip], [r * 0.8, r, 0.002], 5)
    return [("crystal", rgb, big), ("shoots", _tone(rgb, 1.35), small)]


def _core(rng, rgb):
    ring = []
    n = 10
    for i in range(n):
        a, b = 2 * math.pi * i / n, 2 * math.pi * (i + 1) / n
        ring += _curve([(0.17 * math.cos(a), 0.12 + 0.05 * math.cos(a), 0.17 * math.sin(a)), (0.17 * math.cos(b), 0.12 + 0.05 * math.cos(b), 0.17 * math.sin(b))], [0.018, 0.018], 4)
    return [("core", _tone(rgb, 1.3), g.sphere((0, 0.12, 0), 0.12, 6, 9)), ("ring", _tone(rgb, 0.6), ring)]


def _stone(rng, rgb):
    """A carved standing stone, bound with two bands."""
    return [("stone", rgb, g.prism(1, 0.0, 0.26, (0.0, 0.0), (0.09, 0.12), (0.07, 0.09))),
            ("bands", _tone(rgb, 0.55), g.prism(1, 0.06, 0.09, (0.0, 0.0), (0.10, 0.13)) + g.prism(1, 0.17, 0.20, (0.0, 0.0), (0.09, 0.115)))]


def _shard(rng, rgb):
    pts = [(-0.18, -0.05), (-0.05, -0.12), (0.13, -0.09), (0.2, 0.05), (0.04, 0.07), (-0.07, 0.13)]
    return [("shell", rgb, _slab(pts, 0.0, 0.035)), ("inside", _tone(rgb, 1.4), _slab([(x * 0.7, z * 0.7) for x, z in pts], 0.035, 0.05)),
            ("ridge", _tone(rgb, 0.65), g.beam((-0.15, 0.05, 0.0), (0.16, 0.05, 0.0), 0.012))]


def _membrane(rng, rgb):
    """A thin sheet fallen in waves."""
    cols, tris = 7, []
    xs = [-0.24 + 0.48 * i / cols for i in range(cols + 1)]
    ys = [0.02 + 0.05 * (1 + math.sin(i * 1.7)) for i in range(cols + 1)]
    for i in range(cols):
        tris += g._hexa([(xs[i], ys[i], -0.17), (xs[i + 1], ys[i + 1], -0.17), (xs[i + 1], ys[i + 1], 0.17), (xs[i], ys[i], 0.17)],
                        [(xs[i], ys[i] + 0.014, -0.17), (xs[i + 1], ys[i + 1] + 0.014, -0.17), (xs[i + 1], ys[i + 1] + 0.014, 0.17), (xs[i], ys[i] + 0.014, 0.17)])
    hems = g.beam((-0.24, ys[0] + 0.007, -0.18), (-0.24, ys[0] + 0.007, 0.18), 0.014) + g.beam((0.24, ys[-1] + 0.007, -0.18), (0.24, ys[-1] + 0.007, 0.18), 0.014)
    return [("sheet", rgb, tris), ("hems", _tone(rgb, 1.5), hems)]


FORMS = {"ore": _ore, "log": _log, "sheaf": _sheaf, "pile": _pile, "block": _block, "sod": _sod, "bars": _bars}
KINDS = {
    "hide": _hide, "tuft": _tuft, "meat": _meat, "bone": _bone, "fang": _fang, "horn": _horn, "feather": _feather, "wing": _wing,
    "scale": _scale, "trophy": _trophy, "organ": _organ, "vial": _vial, "sac": _sac, "crystal": _crystal, "core": _core,
    "stone": _stone, "shard": _shard, "membrane": _membrane,
}
# Where a model says more than the icon's form: turf is not a stone block, and steel is worked, not dug.
MODEL_FORMS = {"Grass": "sod", "Steel": "bars"}


def forms() -> dict:
    """id -> (form or kind, colour) of every holdable that is not an item."""
    import gen_holdable_icons as icons   # it reads this generator's palette, so it is imported late
    out = {}
    for i, k in holdables.holdable_kinds().items():
        if k == "material":
            out[i] = (MODEL_FORMS.get(i, icons.MATERIAL_FORMS[i]), icons.MATERIAL_COLORS[i])
        elif k == "drop":
            out[i] = icons.DROPS[i]
    return out


def build(item_id: str) -> list:
    """-> [(part, colour, triangles)] of the holdable, its lowest point at y = 0."""
    form, rgb = forms()[item_id]
    parts = (FORMS.get(form) or KINDS[form])(random.Random(zlib.crc32(item_id.encode())), rgb)
    low = min(p[1] for _, _, tris in parts for tri in tris for p in tri)
    return [(name, tuple(colour), [tuple(tuple(g._r5(v - (low if k == 1 else 0.0)) for k, v in enumerate(p)) for p in tri) for tri in tris])
            for name, colour, tris in parts]
