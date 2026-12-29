#!/usr/bin/env python3
"""Phase 405 — the shapes of the public chibi character: bodies, heads, hair and beard as rounded low-poly volumes.

`tools/gen_placeholder_glb.py` packs what is built here. The rules the shapes follow (widths, shoe and hand sizes, lock
counts, tones) are in `docs/art/character-style.md`; the suite measures the written files against them.

Metres, +Y up, the figure faces -Z with its left at -X. A part is a dict of welded vertices with smooth normals: the
outline pass pushes the surface along them, so a hard edge would tear the outline open.

Vertex colour tells the character shader what a vertex is (`character_material.gdshader`), by its alpha:
    1.00  untouched: the palette colour, the masks and the body sheet (skin)
    0.75  a tone: the base palette colour times rgb (the three tones of hair, a blush on skin)
    0.50  the primary palette colour times rgb (eyebrows: the hair colour)
    0.25  the secondary palette colour times rgb (the iris: the eye colour)
    0.00  the vertex's own colour (cloth, leather, the white of an eye)
"""
import math

SKIN = (1.0, 1.0, 1.0, 1.0)


def rgb(hexcode: str) -> tuple:
    """An own colour (alpha 0) from sRGB hex, in the linear values a glTF COLOR_0 holds."""
    out = []
    for i in (0, 2, 4):
        c = int(hexcode[i:i + 2], 16) / 255.0
        out.append(c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4)
    return (*out, 0.0)


def tone(t: float, g: float = None, b: float = None) -> tuple:
    return (t, t if g is None else g, t if b is None else b, 0.75)


# ---------------------------------------------------------------------------
# Parts
# ---------------------------------------------------------------------------
def _sub(a, b):
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def _add(a, b, k=1.0):
    return (a[0] + b[0] * k, a[1] + b[1] * k, a[2] + b[2] * k)


def _cross(a, b):
    return (a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0])


def _dot(a, b):
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]


def _unit(v):
    n = math.sqrt(_dot(v, v))
    return (v[0] / n, v[1] / n, v[2] / n) if n > 1e-12 else (0.0, 1.0, 0.0)


def finish(pos: list, tris: list, color, weights) -> dict:
    """A part from vertices and triangles: wound outward, with smooth normals. `color` and `weights` are one value or a
    function of the position; weights are {joint: share}."""
    tris = [t for t in tris if len(set(t)) == 3]
    volume = sum(_dot(pos[a], _cross(pos[b], pos[c])) for a, b, c in tris)
    if volume < 0.0:
        tris = [(a, c, b) for a, b, c in tris]
    normals = [(0.0, 0.0, 0.0)] * len(pos)
    for a, b, c in tris:
        n = _cross(_sub(pos[b], pos[a]), _sub(pos[c], pos[a]))
        for i in (a, b, c):
            normals[i] = _add(normals[i], n)
    return {"pos": pos, "normal": [_unit(n) for n in normals], "tris": tris,
            "color": [color(p) if callable(color) else color for p in pos],
            "weights": [weights(p) if callable(weights) else weights for p in pos]}


def rings_mesh(rings: list, color, weights) -> dict:
    """A closed skin over `rings` (lists of points, all the same length, or one point where the shape ends in a tip).
    An open end is closed with a fan to its middle."""
    if len(rings[0]) > 1:
        rings = [[_mean(rings[0])]] + rings
    if len(rings[-1]) > 1:
        rings = rings + [[_mean(rings[-1])]]
    pos, starts = [], []
    for ring in rings:
        starts.append(len(pos))
        pos += ring
    tris = []
    for r in range(len(rings) - 1):
        a, b, na, nb = starts[r], starts[r + 1], len(rings[r]), len(rings[r + 1])
        n = max(na, nb)
        for i in range(n):
            j = (i + 1) % n
            if na == 1:
                tris.append((a, b + i, b + j))
            elif nb == 1:
                tris.append((a + i, b, a + j))
            else:
                tris += [(a + i, b + i, b + j), (a + i, b + j, a + j)]
    return finish(pos, tris, color, weights)


def _mean(points):
    n = float(len(points))
    return (sum(p[0] for p in points) / n, sum(p[1] for p in points) / n, sum(p[2] for p in points) / n)


def _round(angle: float, rx: float, rz: float, n: float) -> tuple:
    """The point of a superellipse (n 2 is an ellipse, more is squarer) at `angle`, 0 looking down -Z, 90 at +X."""
    s, c = math.sin(angle), math.cos(angle)
    r = (abs(s / rx) ** n + abs(c / rz) ** n) ** (-1.0 / n)
    return r * s, -r * c


def loft(rows: list, color, weights, seg: int, n: float = 2.0) -> dict:
    """A closed upright volume from rows (y, half width, half depth[, centre x[, centre z]])."""
    rings = []
    for row in rows:
        y, rx, rz = row[:3]
        cx = row[3] if len(row) > 3 else 0.0
        cz = row[4] if len(row) > 4 else 0.0
        ring = []
        for i in range(seg):
            x, z = _round(2.0 * math.pi * (i + 0.5) / seg, rx, rz, n)
            ring.append((cx + x, y, cz + z))
        rings.append(ring)
    return rings_mesh(rings, color, weights)


def shell(rows: list, a0: float, a1: float, thick: float, color, weights, seg: int) -> dict:
    """An open garment: a wall `thick` deep over the arc a0..a1 (degrees, 0 at the front) of rows as in `loft`."""
    pos, tris = [], []
    cols = seg + 1
    for row in rows:
        y, rx, rz = row[:3]
        cx = row[3] if len(row) > 3 else 0.0
        cz = row[4] if len(row) > 4 else 0.0
        spread = row[5] if len(row) > 5 else 0.0
        for grow in (thick, 0.0):
            for i in range(cols):
                a = math.radians(a0 + spread + (a1 - a0 - 2.0 * spread) * i / seg)
                x, z = _round(a, rx + grow, rz + grow, 2.0)
                pos.append((cx + x, y, cz + z))
    outer = lambda r, i: r * cols * 2 + i
    inner = lambda r, i: r * cols * 2 + cols + i
    quad = lambda a, b, c, d: tris.extend([(a, b, c), (a, c, d)])
    last = len(rows) - 1
    for r in range(last):
        for i in range(seg):
            quad(outer(r, i), outer(r, i + 1), outer(r + 1, i + 1), outer(r + 1, i))
            quad(inner(r, i + 1), inner(r, i), inner(r + 1, i), inner(r + 1, i + 1))
        quad(inner(r, 0), outer(r, 0), outer(r + 1, 0), inner(r + 1, 0))
        quad(outer(r, seg), inner(r, seg), inner(r + 1, seg), outer(r + 1, seg))
    for i in range(seg):
        quad(outer(0, i + 1), outer(0, i), inner(0, i), inner(0, i + 1))
        quad(outer(last, i), outer(last, i + 1), inner(last, i + 1), inner(last, i))
    return finish(pos, tris, color, weights)


def ball(centre: tuple, radii: tuple, color, weights, seg: int, rows: int, n: float = 2.0) -> dict:
    rings = [[(centre[0], centre[1] - radii[1], centre[2])]]
    for r in range(1, rows):
        lat = -math.pi / 2 + math.pi * r / rows
        ring = []
        for i in range(seg):
            x, z = _round(2.0 * math.pi * (i + 0.5) / seg, radii[0] * math.cos(lat), radii[2] * math.cos(lat), n)
            ring.append((centre[0] + x, centre[1] + radii[1] * math.sin(lat), centre[2] + z))
        rings.append(ring)
    rings.append([(centre[0], centre[1] + radii[1], centre[2])])
    return rings_mesh(rings, color, weights)


def _spline(points: list, steps: int) -> list:
    """`steps` + 1 values along a Catmull-Rom curve through `points` (tuples of any length)."""
    out = []
    last = len(points) - 1
    for s in range(steps + 1):
        t = last * s / steps
        i = min(int(t), last - 1)
        u = t - i
        p0, p1, p2, p3 = points[max(i - 1, 0)], points[i], points[i + 1], points[min(i + 2, last)]
        out.append(tuple(0.5 * (2 * b + (c - a) * u + (2 * a - 5 * b + 4 * c - d) * u * u + (3 * b - a - 3 * c + d) * u ** 3)
                         for a, b, c, d in zip(p0, p1, p2, p3)))
    return out


def lock(path: list, facing: list, widths: list, depth: float, color, weights, seg: int = 6) -> dict:
    """One lock of hair (or a thumb, a strap end): a flattened tube along `path` that ends in a point. `facing` is the
    outward direction at each point, `depth` the thickness over the width."""
    rings = []
    last = len(path) - 1
    for i, p in enumerate(path):
        along = _unit(_sub(path[min(i + 1, last)], path[max(i - 1, 0)]))
        out = _unit(_add(facing[i], along, -_dot(facing[i], along)))
        side = _cross(along, out)
        w = widths[i] / 2.0
        if w < 1e-4:
            rings.append([p])
            continue
        rings.append([_add(_add(p, side, w * math.cos(2.0 * math.pi * k / seg)),
                           out, w * depth * math.sin(2.0 * math.pi * k / seg)) for k in range(seg)])
    return rings_mesh(rings, color, weights)


# ---------------------------------------------------------------------------
# Body
# ---------------------------------------------------------------------------
# Few hues, warm and a little faded (docs/art/character-style.md, "Palette").
CLOTHES = {
    "chibi_body_m": {"shirt": rgb("e3d3b4"), "vest": rgb("9a4f38"), "trim": rgb("d0a35c"), "trousers": rgb("8b7a55"),
                     "belt": rgb("5b3a2a"), "wrap": rgb("c9b48c"), "shoe": rgb("6b4430"), "sole": rgb("3c2822"),
                     "glove": rgb("a9794c"), "metal": rgb("c9a55a")},
    "chibi_body_f": {"shirt": rgb("ead9bd"), "vest": rgb("5f7f74"), "trim": rgb("d9b06a"), "trousers": rgb("a0665a"),
                     "belt": rgb("6a4130"), "wrap": rgb("d8c39c"), "shoe": rgb("74492f"), "sole": rgb("3f2a24"),
                     "glove": rgb("b98a5c"), "metal": rgb("d2ae64")},
}

# The measures that tell the two bodies apart, in metres on the shared joint heights.
BUILDS = {
    "chibi_body_m": {"shoulder": 0.118, "chest": 0.100, "waist": 0.080, "leg": 0.078, "baggy": 0.092, "arm": 0.94, "neck": 0.040, "bust": 0.0},
    "chibi_body_f": {"shoulder": 0.100, "chest": 0.086, "waist": 0.068, "leg": 0.080, "baggy": 0.094, "arm": 0.84, "neck": 0.031, "bust": 0.013},
}


def body_joints(name: str) -> dict:
    b = BUILDS[name]
    joints = {"Root": (0.0, 0.0, 0.0), "Hips": (0.0, 0.42, 0.0), "Spine": (0.0, 0.50, 0.0), "Chest": (0.0, 0.58, 0.0),
              "Neck": (0.0, 0.68, 0.0), "Head": (0.0, 0.70, 0.0)}
    for side, sx in (("L", -1.0), ("R", 1.0)):
        s, leg = b["shoulder"], b["leg"]
        joints.update({
            "Shoulder_" + side: (sx * 0.03, 0.64, 0.0), "Arm_" + side: (sx * s, 0.64, 0.0),
            "Forearm_" + side: (sx * (s + 0.022), 0.53, 0.0), "Hand_" + side: (sx * (s + 0.036), 0.435, 0.0),
            "Leg_" + side: (sx * leg, 0.38, 0.0), "Shin_" + side: (sx * leg, 0.21, 0.0),
            "Foot_" + side: (sx * leg, 0.05, 0.0)})
    return joints


def _blend(y: float, stops: list) -> dict:
    """Weights by height: `stops` are (y, joint) from low to high; between two stops the share slides from one to the other."""
    if y <= stops[0][0]:
        return {stops[0][1]: 1.0}
    for (y0, a), (y1, b) in zip(stops, stops[1:]):
        if y <= y1:
            t = (y - y0) / (y1 - y0)
            return {a: 1.0} if a == b else {a: 1.0 - t, b: t}
    return {stops[-1][1]: 1.0}


def body_parts(name: str, level: int = 0) -> list:
    """The parts of a body at LOD `level`. A coarser level has fewer sides and rows and drops the smallest parts; the
    outline (torso, trousers, shoes, hands) stays."""
    b, c = BUILDS[name], CLOTHES[name]
    big = (14, 9, 7, 6)[level]
    small = (10, 7, 5, 4)[level]
    fine = level == 0
    keep = (lambda rows: rows) if level < 2 else (lambda rows: rows[:1] + rows[1:-1][::2] + rows[-1:])
    joints = body_joints(name)
    torso = lambda p: _blend(p[1], [(0.43, "Hips"), (0.50, "Spine"), (0.54, "Spine"), (0.60, "Chest")])
    parts = []
    chest, waist, bust = b["chest"], b["waist"], b["bust"]
    # Neck and shirt: a slim chest on a narrow waist.
    parts.append(loft([(0.63, b["neck"], b["neck"]), (0.69, b["neck"], b["neck"]), (0.73, b["neck"] * 0.95, b["neck"] * 0.95)],
                      SKIN, {"Neck": 1.0}, small))
    parts.append(loft(keep([(0.41, waist * 1.05, waist * 0.86), (0.48, waist, waist * 0.80), (0.53, chest * 0.93, 0.066, 0.0, -bust * 0.5),
                            (0.585, chest, 0.070 + bust * 0.5, 0.0, -bust), (0.63, chest * 0.96, 0.062, 0.0, -bust * 0.3),
                            (0.665, chest * 0.62, 0.046), (0.68, b["neck"] * 1.15, b["neck"] * 1.15)]),
                      c["shirt"], torso, big, 2.2))
    # The vest: an open garment over the shirt, longer behind, its front edges apart so the shirt shows between them.
    hem = 0.40 if name == "chibi_body_f" else 0.425
    flare = 0.030 if name == "chibi_body_f" else 0.014
    vest = [(hem, waist + flare, waist * 0.86 + flare, 0.0, 0.0, 8.0), (0.472, waist + 0.021, waist * 0.88 + 0.021, 0.0, 0.0, 6.0), (0.49, waist + 0.008, waist * 0.83 + 0.005, 0.0, 0.0, 2.0),
            (0.54, chest * 0.95 + 0.004, 0.071, 0.0, -bust * 0.6), (0.59, chest + 0.004, 0.074 + bust * 0.5, 0.0, -bust),
            (0.635, chest * 0.95 + 0.004, 0.066, 0.0, -bust * 0.3), (0.668, chest * 0.66, 0.052)]
    arc = (14, 9, 6, 5)[level]
    parts.append(shell(keep(vest), 24.0, 336.0, 0.011, c["vest"], torso, arc))
    if fine:
        # A light band along the hem, the edge that says it is a second layer.
        parts.append(shell([(hem - 0.006, waist + flare + 0.002, waist * 0.86 + flare + 0.002, 0.0, 0.0, 8.0),
                            (hem + 0.012, waist + flare + 0.001, waist * 0.86 + flare + 0.001, 0.0, 0.0, 8.0)],
                           24.0, 336.0, 0.018, c["trim"], torso, arc))
    # A neckerchief: a soft ring with a knot and two short ends.
    if level < 3:
        ring = [(0.648, 0.052, 0.050, 0.0, -0.004), (0.660, 0.072, 0.066, 0.0, -0.006), (0.680, 0.068, 0.062, 0.0, -0.004),
                (0.692, 0.046, 0.044)]
        parts.append(loft(ring, c["trim"], {"Chest": 1.0}, big))
    if fine:
        front = [(0.0, 0.0, -1.0)] * 4
        for sx in (-1.0, 1.0):
            parts.append(lock([(0.004 * sx, 0.668, -0.066), (0.014 * sx, 0.646, -0.078 - bust), (0.024 * sx, 0.618, -0.084 - bust),
                               (0.030 * sx, 0.590, -0.082 - bust)], front, [0.020, 0.030, 0.032, 0.0], 0.45, c["trim"], {"Chest": 1.0}, 5))
    # Belt, wrapped and buckled, with a pouch at the right hip.
    belt = waist + 0.012
    parts.append(loft([(0.436, belt, belt * 0.88), (0.442, belt + 0.008, belt * 0.88 + 0.008), (0.474, belt + 0.006, belt * 0.88 + 0.006),
                       (0.480, belt - 0.002, belt * 0.86)], c["belt"], {"Hips": 0.7, "Spine": 0.3}, big))
    if fine:
        parts.append(ball((0.0, 0.458, -belt * 0.88 - 0.010), (0.020, 0.017, 0.007), c["metal"], {"Hips": 0.7, "Spine": 0.3}, 8, 4, 4.0))
        parts.append(lock([(-0.030, 0.462, -belt * 0.88 - 0.008), (-0.046, 0.425, -belt * 0.88 - 0.026), (-0.052, 0.375, -belt * 0.88 - 0.030),
                           (-0.050, 0.335, -belt * 0.88 - 0.026)], [(0.0, 0.0, -1.0)] * 4, [0.024, 0.030, 0.034, 0.0], 0.3, c["belt"],
                          {"Hips": 1.0}, 5))
    if level < 3:
        px = belt + 0.024
        parts.append(ball((px, 0.405, -0.022), (0.030, 0.040, 0.038), c["glove"], {"Hips": 1.0}, small, 4 if level else 5, 3.0))
        if fine:
            parts.append(ball((px + 0.003, 0.424, -0.022), (0.032, 0.022, 0.041), c["belt"], {"Hips": 1.0}, small, 4, 3.0))
    # Baggy trousers gathered at the ankle: the widest part of the figure.
    bag, lx = b["baggy"], b["leg"]
    parts.append(loft(keep([(0.335, bag * 1.05, bag * 0.75), (0.37, bag * 1.42, bag * 0.94), (0.42, bag * 1.18, bag * 0.90),
                            (0.455, waist + 0.006, waist * 0.88)]), c["trousers"], {"Hips": 1.0}, big))
    for side, sx in (("L", -1.0), ("R", 1.0)):
        leg = lambda p, s=side: _blend(p[1], [(0.17, "Shin_" + s), (0.25, "Leg_" + s), (0.37, "Leg_" + s), (0.44, "Hips")])
        cx = sx * lx
        parts.append(loft(keep([(0.080, 0.044, 0.044, cx), (0.098, 0.062, 0.062, cx + sx * 0.002), (0.125, bag * 0.92, bag * 0.92, cx + sx * 0.008, 0.004),
                                (0.18, bag, bag * 1.02, cx + sx * 0.012), (0.25, bag * 0.99, bag * 1.02, cx + sx * 0.012, -0.004),
                                (0.32, bag * 0.93, bag * 0.98, cx + sx * 0.006), (0.40, bag * 0.72, bag * 0.84, cx - sx * 0.006)]),
                          c["trousers"], leg, big - 2 if fine else small))
        shin, foot = {"Shin_" + side: 1.0}, {"Foot_" + side: 1.0}
        if level < 2:
            parts.append(loft([(0.066, 0.050, 0.052, cx), (0.075, 0.056, 0.058, cx), (0.100, 0.055, 0.057, cx), (0.108, 0.046, 0.048, cx)],
                              c["wrap"], shin, small))
        parts += _shoe(cx, sx, c, foot, level)
        parts += _arm(joints, side, sx, b["arm"], c, level, small)
    return parts


def _shoe(cx: float, sx: float, c: dict, foot: dict, level: int) -> list:
    """A large rounded shoe, the toe turned a little out: an upper over a dark sole."""
    seg = (10, 7, 6, 5)[level]
    rows = [(0.070, 0.032, 0.050), (0.054, 0.051, 0.080), (0.010, 0.057, 0.092), (-0.050, 0.063, 0.080), (-0.105, 0.068, 0.074),
            (-0.148, 0.055, 0.056), (-0.168, 0.028, 0.032)]
    if level >= 2:
        rows = rows[:1] + rows[2::2] + rows[-1:]
    out = math.radians(-9.0) * sx

    def section(z, w, top, low):
        ring = []
        for i in range(seg):
            a = 2.0 * math.pi * (i + 0.5) / seg
            y = max(low, low + (top - low) * (0.5 + 0.62 * math.sin(a)))
            x = w * math.cos(a)
            ring.append((cx + x * math.cos(out) + z * math.sin(out), min(y, top), -x * math.sin(out) + z * math.cos(out)))
        return ring

    parts = [rings_mesh([section(z, w, top, 0.006) for z, w, top in rows], c["shoe"], foot)]
    if level < 2:
        parts.append(rings_mesh([section(z * 1.03, w + 0.005, 0.016, 0.0) for z, w, _top in rows], c["sole"], foot))
    return parts


def _arm(joints: dict, side: str, sx: float, k: float, c: dict, level: int, seg: int) -> list:
    """A thin upper arm in a puffed sleeve, a bare forearm and a big glove with a turned-up cuff."""
    shoulder, elbow, wrist = (joints[j + side] for j in ("Arm_", "Forearm_", "Hand_"))
    at = lambda y: (shoulder[0] + (elbow[0] - shoulder[0]) * (shoulder[1] - y) / (shoulder[1] - elbow[1]) if y > elbow[1] else
                    elbow[0] + (wrist[0] - elbow[0]) * (elbow[1] - y) / (elbow[1] - wrist[1]))
    arm = lambda p: _blend(p[1], [(0.50, "Forearm_" + side), (0.56, "Arm_" + side)])
    sleeve_w = lambda p: _blend(p[1], [(0.50, "Forearm_" + side), (0.56, "Arm_" + side), (0.63, "Arm_" + side), (0.70, "Chest")])
    row = lambda y, r, dx=0.0: (y, r * k, r * k, at(y) + sx * dx)
    sleeve = [row(0.545, 0.030), row(0.552, 0.041), row(0.585, 0.043), row(0.625, 0.040), row(0.655, 0.030, -0.010), row(0.668, 0.012, -0.024)]
    hand = {"Hand_" + side: 1.0}
    parts = [loft([row(0.42, 0.026), row(0.50, 0.027), row(0.56, 0.026)], SKIN, arm, seg),
             loft(sleeve, c["shirt"], sleeve_w, seg)]
    if level < 2:
        parts.append(loft([row(0.440, 0.034), row(0.452, 0.040), row(0.478, 0.046), row(0.486, 0.038)], c["glove"], {"Forearm_" + side: 1.0}, seg))
    big = 0.92 + 0.08 * k
    hx = wrist[0] + sx * 0.006
    parts.append(ball((hx, 0.392, -0.002), (0.036 * big, 0.052 * big, 0.044 * big), c["glove"], hand, seg, (6, 5, 4, 4)[level], 2.4))
    if level == 0:
        parts.append(lock([(hx - sx * 0.014, 0.418, -0.026), (hx - sx * 0.018, 0.398, -0.050), (hx - sx * 0.018, 0.374, -0.058),
                           (hx - sx * 0.016, 0.358, -0.056)], [(0.0, 0.0, -1.0)] * 4, [0.026, 0.030, 0.026, 0.0], 0.9, c["glove"], hand, 6))
    return parts


# ---------------------------------------------------------------------------
# Head and face
# ---------------------------------------------------------------------------
SCALP_TOP = 0.40
# (y, half width, half depth, centre z) from the chin to the scalp, in head space (origin at the Head joint).
HEADS = {
    "chibi_head_m": [(0.0, 0.074, 0.060, -0.052), (0.028, 0.122, 0.110, -0.034), (0.07, 0.160, 0.148, -0.020), (0.13, 0.186, 0.176, -0.006),
                     (0.20, 0.198, 0.194, 0.004), (0.27, 0.192, 0.192, 0.010), (0.33, 0.160, 0.164, 0.012), (0.375, 0.100, 0.104, 0.012), (0.40, 0.0, 0.0, 0.012)],
    "chibi_head_f": [(0.0, 0.050, 0.044, -0.060), (0.028, 0.100, 0.096, -0.042), (0.07, 0.148, 0.142, -0.024), (0.13, 0.182, 0.174, -0.008),
                     (0.20, 0.196, 0.192, 0.004), (0.27, 0.190, 0.190, 0.010), (0.33, 0.158, 0.162, 0.012), (0.375, 0.099, 0.103, 0.012), (0.40, 0.0, 0.0, 0.012)],
}
SQUARE = {"chibi_head_m": 2.35, "chibi_head_f": 2.15}
HEAD_WEIGHT = {"Head": 1.0}


class Form:
    """The surface of a head: points on it by direction and height, for the face, the hair and the beard to lie on."""

    def __init__(self, name: str) -> None:
        self.rows, self.n = HEADS[name], SQUARE[name]

    def radii(self, y: float) -> tuple:
        y = min(max(y, 0.0), SCALP_TOP)
        rows = self.rows
        for i in range(len(rows) - 1):
            if y <= rows[i + 1][0]:
                t = (y - rows[i][0]) / (rows[i + 1][0] - rows[i][0])
                return tuple(a + (b - a) * t for a, b in zip(rows[i][1:], rows[i + 1][1:]))
        return rows[-1][1:]

    def on(self, deg: float, y: float) -> tuple:
        rx, rz, cz = self.radii(y)
        if rx < 1e-6:
            return (0.0, y, cz)
        x, z = _round(math.radians(deg), rx, rz, self.n)
        return (x, y, cz + z)

    def normal(self, deg: float, y: float) -> tuple:
        y = min(max(y, 0.004), SCALP_TOP - 0.004)
        across = _sub(self.on(deg + 2.0, y), self.on(deg - 2.0, y))
        up = _sub(self.on(deg, min(y + 0.02, SCALP_TOP)), self.on(deg, max(y - 0.02, 0.0)))
        n = _unit(_cross(up, across))
        a = math.radians(deg)
        return n if n[0] * math.sin(a) - n[2] * math.cos(a) + n[1] * 0.2 >= 0.0 else (-n[0], -n[1], -n[2])

    def out(self, deg: float, y: float, off: float) -> tuple:
        """A point `off` metres above the surface. Below the widest height hair hangs straight instead of following the jaw."""
        if y >= 0.20:
            return _add(self.on(deg, y), self.normal(deg, y), off)
        a = math.radians(deg)
        p = self.on(deg, 0.20)
        return (p[0] + math.sin(a) * off, y, p[2] - math.cos(a) * off)

    def front(self, x: float, y: float, off: float) -> tuple:
        rx, rz, cz = self.radii(y)
        depth = max(0.0, 1.0 - abs(x / rx) ** self.n) ** (1.0 / self.n)
        return (x, y, cz - rz * depth - off)


def _patch(form: Form, cx: float, cy: float, w: float, h: float, off: float, color, tilt: float = 0.0, seg: int = 10, n: float = 2.0) -> dict:
    """A thin raised oval on the face (an eye layer, a cheek), its edge sunk into the skin."""
    pts = lambda scale, up: [form.front(cx + x * math.cos(tilt) - y * math.sin(tilt), cy + x * math.sin(tilt) + y * math.cos(tilt), up)
                             for x, y in (_round(2.0 * math.pi * i / seg, w * scale, h * scale, n) for i in range(seg))]
    return rings_mesh([pts(0.96, -0.010), pts(1.0, off), pts(0.55, off + 0.001), [form.front(cx, cy, off + 0.0015)]], color, HEAD_WEIGHT)


INK = rgb("2c1a22")
WHITE = rgb("fff8ec")


def head_parts(name: str) -> list:
    form, girl = Form(name), name.endswith("_f")
    seg = 18
    rings = []
    for y, rx, rz, cz in form.rows[:-1]:
        rings.append([(x, y, cz + z) for x, z in (_round(2.0 * math.pi * (i + 0.5) / seg, rx, rz, form.n) for i in range(seg))])
    rings.append([(0.0, SCALP_TOP, form.rows[-1][3])])
    parts = [rings_mesh(rings, SKIN, HEAD_WEIGHT)]
    for sx in (-1.0, 1.0):
        parts.append(ball((sx * 0.190, 0.145, 0.018), (0.020, 0.036, 0.026), SKIN, HEAD_WEIGHT, 7, 4))
        # Eyes low on the face and wide apart: a dark oval, a coloured iris in its lower part, a glint.
        ex, ey = sx * 0.090, 0.132
        tall = 0.050 if girl else 0.044
        parts.append(_patch(form, ex, ey, 0.034, tall, 0.004, INK, 0.0, 12, 2.5))
        parts.append(_patch(form, ex, ey - tall * 0.20, 0.025, tall * 0.68, 0.007, (1.0, 1.0, 1.0, 0.25), 0.0, 10, 2.3))
        parts.append(_patch(form, ex, ey - tall * 0.02, 0.013, tall * 0.40, 0.0095, INK, 0.0, 8))
        parts.append(_patch(form, ex - 0.011, ey + tall * 0.42, 0.010, tall * 0.24, 0.012, WHITE, 0.0, 7))
        # The upper lid: a heavier line for him, a lash flicked outward for her.
        lid = [form.front(ex - sx * 0.036, ey + tall * 0.72, 0.004), form.front(ex, ey + tall * 1.10, 0.007),
               form.front(ex + sx * 0.036, ey + tall * (0.86 if girl else 0.72), 0.005), form.front(ex + sx * (0.056 if girl else 0.044), ey + tall * (0.92 if girl else 0.5), 0.003)]
        parts.append(lock(lid, [(0.0, 0.0, -1.0)] * 4, [0.006, 0.013, 0.013, 0.0], 0.7, INK, HEAD_WEIGHT, 5))
        rise = 0.010 if girl else -0.006
        brow = [form.front(sx * 0.052, ey + tall + 0.034 + min(rise, 0.0) * 1.5, 0.003), form.front(ex, ey + tall + 0.044, 0.006),
                form.front(sx * 0.132, ey + tall + 0.030 + rise * 0.5, 0.003)]
        parts.append(lock(brow, [(0.0, 0.0, -1.0)] * 3, [0.010 if girl else 0.016, 0.012 if girl else 0.019, 0.0], 0.6, (0.62, 0.62, 0.62, 0.5), HEAD_WEIGHT, 5))
        parts.append(_patch(form, sx * 0.122, 0.074, 0.022, 0.011, 0.0015, tone(1.0, 0.72, 0.66), 0.0, 8))
    # Almost no nose and mouth.
    parts.append(_patch(form, 0.0, 0.092, 0.009, 0.006, 0.006, tone(0.86, 0.68, 0.62), 0.0, 6))
    mouth = 0.022 if girl else 0.028
    parts.append(lock([form.front(-mouth, 0.057, 0.0), form.front(0.0, 0.052, 0.003), form.front(mouth, 0.058, 0.0)],
                      [(0.0, 0.0, -1.0)] * 3, [0.004, 0.009, 0.0], 0.6, tone(0.42, 0.22, 0.24), HEAD_WEIGHT, 4))
    return parts


# ---------------------------------------------------------------------------
# Hair: a cap that covers the scalp, and large pointed locks on it
# ---------------------------------------------------------------------------
LIGHT, MID, DARK = tone(1.0), tone(0.80), tone(0.55)
HAIRLINE = [(0.0, 0.300), (35.0, 0.285), (62.0, 0.225), (90.0, 0.165), (125.0, 0.085), (180.0, 0.050)]


def _hairline(deg: float) -> float:
    d = abs((deg + 180.0) % 360.0 - 180.0)
    for (a, ya), (b, yb) in zip(HAIRLINE, HAIRLINE[1:]):
        if d <= b:
            return ya + (yb - ya) * (d - a) / (b - a)
    return HAIRLINE[-1][1]


def hair_form() -> Form:
    """One form for every hair: the larger of the two heads at each height, so a style sits on both."""
    form = Form("chibi_head_m")
    form.rows = [(m[0], max(m[1], f[1]), max(m[2], f[2]), m[3]) for m, f in zip(HEADS["chibi_head_m"], HEADS["chibi_head_f"])]
    return form


def cap(form: Form, off: float, color, seg: int = 18, rows: int = 5) -> dict:
    """A closed bowl of hair `off` metres thick over the scalp, down to the hairline."""
    rings = []
    degs = [360.0 * (i + 0.5) / seg for i in range(seg)]
    rings.append([form.out(d, max(_hairline(d), 0.20), -0.012) if _hairline(d) >= 0.20 else _add(form.on(d, _hairline(d)), form.normal(d, _hairline(d)), -0.012) for d in degs])
    for r in range(rows + 1):
        t = r / (rows + 1.0)
        ring = []
        for d in degs:
            y0 = _hairline(d)
            y = y0 + (0.392 - y0) * math.sin(t * math.pi / 2.0)
            lift = off * (0.55 + 0.45 * min(1.0, t * 4.0))
            ring.append(_add(form.on(d, y), form.normal(d, y), lift))
        rings.append(ring)
    rings.append([(0.0, SCALP_TOP + off, form.rows[-1][3])])
    return rings_mesh(rings, color, HEAD_WEIGHT)


def strand(form: Form, points: list, width: float, color, depth: float = 0.42, steps: int = 5, seg: int = 6, fat: float = 0.45) -> dict:
    """One lock over the head: `points` are (degrees, y, metres off the scalp), its widest place at `fat` of its length."""
    path, facing, widths = [], [], []
    for i, (deg, y, off) in enumerate(_spline(points, steps)):
        t = i / steps
        path.append(form.out(deg, min(y, SCALP_TOP + 0.4), off) if y <= SCALP_TOP else _add(form.out(deg, SCALP_TOP - 0.01, off), (0.0, y - SCALP_TOP, 0.0)))
        a = math.radians(deg)
        facing.append(form.normal(deg, y) if y >= 0.20 else (math.sin(a), 0.0, -math.cos(a)))
        widths.append(0.0 if i == steps else width * (0.62 + 0.38 * t / fat if t < fat else (1.0 - ((t - fat) / (1.0 - fat)) ** 1.7)))
    return lock(path, facing, widths, depth, color, HEAD_WEIGHT, seg)


def free_lock(points: list, width: float, color, out=(0.0, 0.0, 1.0), depth: float = 0.6, steps: int = 6, seg: int = 6, fat: float = 0.4) -> dict:
    """A lock that leaves the head: a tail, a spike, a braid's end; `points` in head space."""
    path = _spline(points, steps)
    widths = [0.0 if i == steps else width * (0.55 + 0.45 * (i / steps) / fat if i / steps < fat else 1.0 - ((i / steps - fat) / (1.0 - fat)) ** 1.9)
              for i in range(steps + 1)]
    return lock(path, [out] * (steps + 1), widths, depth, color, HEAD_WEIGHT, seg)


def _fringe(form: Form, side: float = 1.0, long: float = 0.10) -> list:
    """Four large locks over the forehead, the longest over one eye."""
    s = side
    return [strand(form, [(-8 * s, 0.385, 0.012), (18 * s, 0.30, 0.036), (34 * s, 0.20, 0.040), (30 * s, long, 0.026)], 0.115, LIGHT),
            strand(form, [(-14 * s, 0.385, 0.012), (-10 * s, 0.30, 0.034), (0 * s, 0.225, 0.036), (6 * s, 0.170, 0.024)], 0.100, MID),
            strand(form, [(-22 * s, 0.38, 0.012), (-34 * s, 0.30, 0.034), (-40 * s, 0.225, 0.036), (-34 * s, 0.165, 0.024)], 0.105, LIGHT),
            strand(form, [(36 * s, 0.37, 0.012), (56 * s, 0.29, 0.034), (66 * s, 0.20, 0.040), (62 * s, 0.105, 0.028)], 0.100, MID)]


def _sideburns(form: Form, low: float, width: float = 0.095, color=MID) -> list:
    return [strand(form, [(sx * 66, 0.33, 0.010), (sx * 76, 0.24, 0.030), (sx * 78, (0.24 + low) / 2, 0.034), (sx * 70, low, 0.020)], width, color)
            for sx in (-1.0, 1.0)]


def _nape(form: Form, low: float, width: float = 0.12, flick: float = 0.045, colors=(DARK, MID), degs=(118, 146, 180, 214, 242)) -> list:
    return [strand(form, [(d, 0.36, 0.010), (d, 0.25, 0.030), (d, (0.25 + low) / 2, 0.032), (d, low - (0.02 if i % 2 else 0.0), flick)], width, colors[i % 2])
            for i, d in enumerate(degs)]


def _crown(form: Form, reach: float, up: float, width: float, degs, colors=(LIGHT, MID)) -> list:
    """Spikes that break the outline of the head."""
    out = []
    for i, (deg, lean) in enumerate(degs):
        a = math.radians(deg)
        d = (math.sin(a), 0.0, -math.cos(a))
        r = 0.055 + 0.075 * lean
        root = _add((0.0, 0.385 - 0.06 * lean, 0.012), d, r)
        mid = _add(_add(root, d, reach * 0.42 * (0.4 + lean)), (0.0, 1.0, 0.0), up * 0.62)
        tip = _add(_add(root, d, reach * (0.35 + lean)), (0.0, 1.0, 0.0), up * (1.0 - 0.35 * lean))
        out.append(free_lock([root, mid, tip], width, colors[i % len(colors)], d if lean > 0.05 else (0.0, 0.0, -1.0), 0.62, 5, 6, 0.3))
    return out


def _band(centre: tuple, radii: tuple, color=rgb("b5563c")) -> dict:
    return ball(centre, radii, color, HEAD_WEIGHT, 8, 4)


def _crop(f):
    fr = _fringe(f, 1.0, 0.165)
    return [cap(f, 0.026, DARK)] + fr + _sideburns(f, 0.150, 0.075) + _nape(f, 0.07, 0.130, 0.050, (MID, LIGHT)) + \
        _crown(f, 0.120, 0.070, 0.165, [(128, 0.75), (232, 0.75), (180, 0.7), (74, 0.6), (290, 0.6)], (MID, LIGHT))


def _spiky(f):
    return [cap(f, 0.026, DARK)] + _fringe(f, -1.0, 0.125) + _sideburns(f, 0.100, 0.085) + _nape(f, 0.06, 0.135, 0.085, (MID, DARK)) + \
        _crown(f, 0.200, 0.180, 0.185, [(20, 0.12), (70, 0.60), (292, 0.55), (122, 0.80), (236, 0.80), (180, 0.65), (200, 0.15)])


def _swept(f):
    out = [cap(f, 0.028, DARK)]
    # Everything combed from one side to the other, the long lock over the eye.
    for i, (a0, a1, y1, w) in enumerate([(-52, 30, 0.085, 0.135), (-40, 58, 0.115, 0.125), (-62, -4, 0.170, 0.110), (-66, -48, 0.150, 0.095)]):
        out.append(strand(f, [(a0, 0.375, 0.014), ((a0 * 2 + a1) / 3, 0.335, 0.046), ((a0 + a1 * 2) / 3, 0.235, 0.050), (a1, y1, 0.026)], w, (LIGHT, MID)[i % 2], 0.45, 6))
    return out + _sideburns(f, 0.090) + _nape(f, 0.05, 0.135, 0.085, (MID, DARK)) + _crown(f, 0.190, 0.075, 0.175, [(84, 0.7), (122, 0.8), (160, 0.7), (205, 0.7)])


def _mop(f):
    out = [cap(f, 0.036, DARK)]
    for i, d in enumerate(range(-160, 200, 36)):
        front = abs(d) < 60
        low = (0.150 if i % 2 else 0.115) if front else (0.075 if abs(d) < 120 else 0.035)
        out.append(strand(f, [(d * 0.6, 0.392, 0.020), (d, 0.33, 0.052), (d, 0.22, 0.062), (d + 6, low, 0.030)], 0.140, (LIGHT, MID)[i % 2], 0.5))
    return out + _crown(f, 0.090, 0.075, 0.170, [(60, 0.5), (170, 0.6), (285, 0.5)], (MID, LIGHT))


def _topknot(f):
    out = [cap(f, 0.024, DARK)]
    for i, d in enumerate((-30, 24, 74, 128, 180, 232, 286)):   # combed up to the knot
        low = _hairline(d) + 0.004
        out.append(strand(f, [(d, low, 0.010), (d, low + (0.39 - low) * 0.5, 0.026), (d, 0.385, 0.026), (d, 0.398, 0.020)], 0.120, (LIGHT, MID)[i % 2], 0.3, 5, 6, 0.5))
    out.append(_band((0.0, 0.424, 0.030), (0.042, 0.018, 0.042)))
    out += [free_lock([(0.0, 0.42, 0.03), (sx * 0.045, 0.52, 0.03 + dz), (sx * 0.125, 0.56 - abs(sx) * 0.03, 0.05 + dz * 2.6)], 0.130, col, (0.0, 0.3, 1.0), 0.75)
            for sx, dz, col in ((-1.0, 0.02, MID), (1.0, 0.03, LIGHT), (0.1, 0.06, LIGHT), (0.0, -0.035, MID))]
    return out + _sideburns(f, 0.105, 0.070) + [strand(f, [(-16, 0.36, 0.012), (-26, 0.28, 0.034), (-30, 0.19, 0.030), (-22, 0.125, 0.018)], 0.070, LIGHT)]


def _mohawk(f):
    out = [cap(f, 0.010, tone(0.34))]   # shaved short at the sides, still hair and no scalp
    for i, (y0, z0, dy, dz) in enumerate([(0.30, -0.165, 0.050, -0.110), (0.365, -0.110, 0.135, -0.095), (0.395, -0.030, 0.170, -0.020),
                                          (0.390, 0.055, 0.160, 0.070), (0.350, 0.130, 0.110, 0.130), (0.270, 0.180, 0.040, 0.140), (0.170, 0.190, -0.030, 0.100)]):
        out.append(free_lock([(0.0, y0, z0), (0.006 if i % 2 else -0.006, y0 + dy * 0.55, z0 + dz * 0.45), (0.0, y0 + dy, z0 + dz)], 0.150, (LIGHT, MID)[i % 2],
                             (1.0, 0.0, 0.0), 0.52, 5, 6, 0.25))
    return out


def _bob(f):
    out = [cap(f, 0.032, DARK)] + _fringe(f, 1.0, 0.120)
    for i, d in enumerate((72, 100, 128, 156, 180, 204, 232, 260, 288)):   # rounded, turned in at the jaw
        out.append(strand(f, [(d, 0.37, 0.018), (d, 0.26, 0.050), (d, 0.12, 0.060), (d, 0.005, 0.008)], 0.130, (MID, LIGHT, DARK)[i % 3], 0.5, 6, 6, 0.6))
    return out


def _long(f):
    out = [cap(f, 0.030, DARK)] + _fringe(f, -1.0, 0.110)
    for i, d in enumerate((104, 130, 156, 180, 204, 230, 256)):
        out.append(strand(f, [(d, 0.36, 0.016), (d, 0.22, 0.044), (d, 0.00, 0.040), (d, -0.22, 0.020), (d, -0.38 + 0.05 * (i % 2), 0.040)], 0.145, (MID, LIGHT, DARK)[i % 3], 0.45, 7, 6, 0.55))
    return out + [strand(f, [(sx * 66, 0.34, 0.012), (sx * 74, 0.20, 0.036), (sx * 70, 0.02, 0.030), (sx * 60, -0.15, 0.020)], 0.100, LIGHT, 0.45, 6) for sx in (-1.0, 1.0)]


def _twintails(f):
    out = [cap(f, 0.028, DARK)] + _fringe(f, 1.0, 0.115) + _sideburns(f, 0.040, 0.080, LIGHT) + _nape(f, 0.13, 0.12, 0.018)
    for sx in (-1.0, 1.0):
        out.append(_band((sx * 0.200, 0.315, 0.070), (0.036, 0.040, 0.036)))
        for j, (dx, dz, low, col) in enumerate(((0.150, 0.03, -0.20, LIGHT), (0.105, 0.09, -0.13, MID), (0.190, 0.07, -0.06, DARK))):
            out.append(free_lock([(sx * 0.195, 0.315, 0.070), (sx * (0.215 + dx * 0.75), 0.300, 0.080 + dz * 0.5), (sx * (0.215 + dx), 0.090, 0.090 + dz), (sx * (0.200 + dx * 0.7), low, 0.080 + dz)],
                                 0.125, col, (sx, 0.0, 0.0), 0.65, 7))
    return out


def _ponytail(f):
    out = [cap(f, 0.028, DARK)] + _fringe(f, -1.0, 0.105) + _sideburns(f, 0.030, 0.080, LIGHT) + _nape(f, 0.12, 0.12, 0.018)
    out.append(_band((0.0, 0.345, 0.205), (0.040, 0.040, 0.034)))
    for dx, reach, low, col in ((0.0, 0.200, -0.26, LIGHT), (-0.065, 0.165, -0.16, MID), (0.065, 0.170, -0.10, MID), (0.0, 0.120, -0.19, DARK)):
        out.append(free_lock([(0.0, 0.345, 0.200), (dx * 0.8, 0.385, 0.215 + reach * 0.7), (dx, 0.16, 0.225 + reach), (dx * 0.7, low, 0.190 + reach * 0.75)], 0.140, col, (0.0, 0.2, 1.0), 0.6, 7))
    return out


def _bun(f):
    out = [cap(f, 0.028, DARK)] + _fringe(f, 1.0, 0.120) + _sideburns(f, 0.010, 0.070, LIGHT) + _nape(f, 0.12, 0.12, 0.018)
    out.append(_band((0.0, 0.372, 0.165), (0.066, 0.036, 0.060)))
    out.append(ball((0.0, 0.425, 0.190), (0.094, 0.082, 0.088), MID, HEAD_WEIGHT, 9, 6))
    for k in range(4):   # two turns of hair wound round it
        a = math.pi / 2 * k
        out.append(free_lock([(math.cos(a + t) * 0.082, 0.425 + 0.030 * math.sin(2 * t + k), 0.190 + math.sin(a + t) * 0.078) for t in (0.0, 0.7, 1.4, 2.0)],
                             0.070, (LIGHT, DARK)[k % 2], (math.cos(a + 1.0), 0.0, math.sin(a + 1.0)), 0.5, 5))
    return out + [free_lock([(sx * 0.03, 0.44, 0.250), (sx * 0.075, 0.46, 0.300), (sx * 0.115, 0.42, 0.320)], 0.055, LIGHT) for sx in (-1.0, 1.0)]


def _braid(f):
    out = [cap(f, 0.030, DARK)] + _fringe(f, -1.0, 0.110) + _sideburns(f, 0.040, 0.085, LIGHT) + _nape(f, 0.10, 0.125, 0.020)
    path = _spline([(0.120, 0.120, 0.200), (0.185, 0.020, 0.150), (0.200, -0.120, 0.060), (0.190, -0.300, -0.010)], 6)
    for i, p in enumerate(path[:-1]):   # plaited knots, smaller toward the end
        k = 1.0 - 0.07 * i
        out.append(ball((p[0] + (0.014 if i % 2 else -0.010), p[1], p[2]), (0.056 * k, 0.047 * k, 0.050 * k), (LIGHT, MID)[i % 2], HEAD_WEIGHT, 7, 4))
    end = path[-1]
    out.append(_band((end[0], end[1] + 0.020, end[2]), (0.030, 0.018, 0.030)))
    return out + [free_lock([end, (end[0] + 0.012, end[1] - 0.05, end[2] - 0.008), (end[0] + 0.004, end[1] - 0.12, end[2] - 0.004)], 0.075, LIGHT, (1.0, 0.0, 0.0), 0.8, 4)]


HAIR = {"crop": _crop, "spiky": _spiky, "swept": _swept, "mop": _mop, "topknot": _topknot, "mohawk": _mohawk,
        "bob": _bob, "long": _long, "twintails": _twintails, "ponytail": _ponytail, "bun": _bun, "braid": _braid}


def hair_parts(shape: str) -> list:
    return HAIR[shape](hair_form())


def beard_parts() -> list:
    """A short beard: locks along the jaw that meet at the chin, and a moustache."""
    f = Form("chibi_head_m")
    lay = lambda deg, y, off: _add(f.on(deg, y), f.normal(deg, y), off)
    parts = []
    for i, deg in enumerate((-82, -62, -42, -21, 0, 21, 42, 62, 82)):
        top = 0.125 if abs(deg) > 50 else 0.062 if abs(deg) > 30 else 0.036
        low = 0.020 if abs(deg) > 50 else -0.030 + 0.0004 * abs(deg)
        pts = [lay(deg, top, 0.002), lay(deg, max(0.03, (top + low) / 2), 0.014), _add(lay(deg * 0.9, 0.012, 0.010), (0.0, low - 0.012, 0.0))]
        parts.append(free_lock(pts, 0.080, (MID, LIGHT, DARK)[i % 3], f.normal(deg, 0.06), 0.45, 4))
    for sx in (-1.0, 1.0):
        parts.append(free_lock([f.front(sx * 0.004, 0.072, 0.004), f.front(sx * 0.034, 0.068, 0.012), f.front(sx * 0.066, 0.046, 0.006)], 0.030, LIGHT, (0.0, 0.0, -1.0), 0.6, 4))
    return parts


def triangles(parts: list) -> int:
    return sum(len(p["tris"]) for p in parts)


if __name__ == "__main__":
    for body in BUILDS:
        print(body, [triangles(body_parts(body, level)) for level in range(4)])
    for head in HEADS:
        print(head, triangles(head_parts(head)))
    for shape in HAIR:
        print(shape, triangles(hair_parts(shape)))
    print("beard", triangles(beard_parts()))
