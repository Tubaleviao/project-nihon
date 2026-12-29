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
# What everyone has on under their gear: a white shirt and shorts. Hands and feet are bare.
PLAIN = {"shirt": rgb("f4f1ea"), "shorts": rgb("5a6478")}
# The clothes of the outfit "novice". Few hues, warm and a little faded (docs/art/character-style.md, "Clothes").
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
    "chibi_body_m": {"shoulder": 0.118, "chest": 0.100, "waist": 0.080, "leg": 0.078, "baggy": 0.092, "thigh": 0.047, "arm": 0.94, "neck": 0.040, "bust": 0.0},
    "chibi_body_f": {"shoulder": 0.100, "chest": 0.086, "waist": 0.068, "leg": 0.080, "baggy": 0.094, "thigh": 0.045, "arm": 0.84, "neck": 0.031, "bust": 0.013},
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


OUTFITS = ("novice",)


def body_parts(name: str, level: int = 0, outfit: str = "") -> list:
    """The parts of a body at LOD `level`, in its shirt and shorts or in an `outfit`. A coarser level has fewer sides and
    rows and drops the smallest parts; the outline stays."""
    return {"": plain_parts, "novice": novice_parts}[outfit](name, level)


def _torso_weights(p: tuple) -> dict:
    return _blend(p[1], [(0.43, "Hips"), (0.50, "Spine"), (0.54, "Spine"), (0.60, "Chest")])


def _neck(b: dict, seg: int) -> dict:
    return loft([(0.63, b["neck"], b["neck"]), (0.69, b["neck"], b["neck"]), (0.73, b["neck"] * 0.95, b["neck"] * 0.95)], SKIN, {"Neck": 1.0}, seg)


def _arm_line(joints: dict, side: str):
    """The middle of an arm at a height: from the shoulder over the elbow to the wrist."""
    shoulder, elbow, wrist = (joints[j + side] for j in ("Arm_", "Forearm_", "Hand_"))
    return lambda y: (shoulder[0] + (elbow[0] - shoulder[0]) * (shoulder[1] - y) / (shoulder[1] - elbow[1]) if y > elbow[1] else
                      elbow[0] + (wrist[0] - elbow[0]) * (elbow[1] - y) / (elbow[1] - wrist[1]))


def plain_parts(name: str, level: int = 0) -> list:
    """The body with nothing equipped: a loose white shirt, shorts, bare arms, legs, hands and feet."""
    b = BUILDS[name]
    big, small = (14, 9, 7, 6)[level], (10, 7, 5, 4)[level]
    keep = (lambda rows: rows) if level < 2 else (lambda rows: rows[:1] + rows[1:-1][::2] + rows[-1:])
    joints = body_joints(name)
    chest, waist, bust, thigh = b["chest"], b["waist"], b["bust"], b["thigh"]
    parts = [_neck(b, small)]
    # The shirt: straight from the chest, its hem loose over the shorts.
    parts.append(loft(keep([(0.408, waist + 0.026, waist * 0.86 + 0.022), (0.445, waist + 0.016, waist * 0.86 + 0.012), (0.50, waist + 0.009, waist * 0.84 + 0.006),
                            (0.545, chest * 0.95, 0.068, 0.0, -bust * 0.5), (0.590, chest, 0.071 + bust * 0.5, 0.0, -bust), (0.635, chest * 0.96, 0.062, 0.0, -bust * 0.3),
                            (0.667, chest * 0.64, 0.047), (0.676, b["neck"] * 1.22, b["neck"] * 1.22)]), PLAIN["shirt"], _torso_weights, big, 2.2))
    # The shorts: one seat, two wide legs that end over the knee.
    lx = b["leg"]
    parts.append(loft([(0.330, waist * 0.98, waist * 0.80), (0.372, waist + 0.026, waist * 0.98), (0.440, waist + 0.006, waist * 0.88)], PLAIN["shorts"], {"Hips": 1.0}, big))
    for side, sx in (("L", -1.0), ("R", 1.0)):
        cx = sx * lx
        leg = lambda p, s=side: _blend(p[1], [(0.19, "Shin_" + s), (0.235, "Leg_" + s), (0.37, "Leg_" + s), (0.43, "Hips")])
        parts.append(loft(keep([(0.232, thigh * 1.22, thigh * 1.30, cx + sx * 0.004), (0.242, thigh * 1.34, thigh * 1.42, cx + sx * 0.004), (0.300, thigh * 1.28, thigh * 1.40, cx + sx * 0.002),
                                (0.385, thigh * 1.02, thigh * 1.24, cx - sx * 0.010)]), PLAIN["shorts"], leg, small))
        parts.append(loft(keep([(0.036, 0.026, 0.028, cx, 0.006), (0.075, 0.027, 0.029, cx, 0.006), (0.130, thigh * 0.82, thigh * 0.92, cx, 0.007), (0.165, thigh * 0.84, thigh * 0.92, cx, 0.004),
                                (0.205, thigh * 0.78, thigh * 0.82, cx, -0.003), (0.262, thigh, thigh * 1.04, cx)]), SKIN, leg, small))
        parts += _bare_foot(cx, sx, {"Foot_" + side: 1.0}, level)
        # A short wide sleeve, a bare arm and a bare hand.
        at, k = _arm_line(joints, side), b["arm"]
        row = lambda y, r, dx=0.0: (y, r * k, r * k, at(y) + sx * dx)
        sleeve_w = lambda p, s=side: _blend(p[1], [(0.56, "Arm_" + s), (0.63, "Arm_" + s), (0.70, "Chest")])
        arm = lambda p, s=side: _blend(p[1], [(0.50, "Forearm_" + s), (0.56, "Arm_" + s)])
        parts.append(loft([row(0.565, 0.036), row(0.572, 0.044), row(0.625, 0.041), row(0.655, 0.030, -0.010), row(0.668, 0.012, -0.024)], PLAIN["shirt"], sleeve_w, small))
        parts.append(loft([row(0.415, 0.021), row(0.450, 0.022), row(0.500, 0.028), row(0.540, 0.026), row(0.590, 0.028)], SKIN, arm, small))
        parts += _bare_hand(joints["Hand_" + side], sx, 0.90 + 0.10 * k, {"Hand_" + side: 1.0}, level, small)
    return parts


def _bare_hand(wrist: tuple, sx: float, k: float, hand: dict, level: int, seg: int) -> list:
    """A mitten of a hand: the palm, the fingers as one block half closed, and a thumb."""
    hx = wrist[0] + sx * 0.005
    parts = [ball((hx, 0.396, -0.002), (0.024 * k, 0.040 * k, 0.034 * k), SKIN, hand, seg, (5, 4, 3, 3)[level], 2.6)]
    if level < 3:
        parts.append(ball((hx - sx * 0.006, 0.364, -0.006), (0.020 * k, 0.026 * k, 0.031 * k), SKIN, hand, seg, (5, 4, 3)[level], 3.0))
    if level == 0:
        parts.append(lock([(hx - sx * 0.008, 0.414, -0.020), (hx - sx * 0.012, 0.396, -0.042), (hx - sx * 0.014, 0.374, -0.048), (hx - sx * 0.014, 0.360, -0.046)],
                          [(0.0, 0.0, -1.0)] * 4, [0.018, 0.021, 0.018, 0.0], 0.9, SKIN, hand, 6))
    return parts


def _bare_foot(cx: float, sx: float, foot: dict, level: int) -> list:
    """A bare foot with a round heel, broad at the toes; the big toe is told from the rest."""
    rows = [(0.058, 0.016, 0.030), (0.046, 0.030, 0.052), (0.010, 0.033, 0.064), (-0.040, 0.038, 0.052), (-0.088, 0.044, 0.036), (-0.120, 0.038, 0.030), (-0.136, 0.020, 0.018)]
    if level >= 2:
        rows = rows[:1] + rows[2::2] + rows[-1:]
    parts = [_sole_mesh(rows, cx, sx, (10, 7, 6, 5)[level], 0.0, SKIN, foot)]
    if level == 0:
        for dx, z, r in ((-0.022, -0.128, 0.017), (0.012, -0.126, 0.013), (0.034, -0.112, 0.011)):   # big toe inward, two for the others
            parts.append(ball((cx + sx * dx, r * 0.95, z), (r, r * 0.95, r * 1.25), SKIN, foot, 6, 4))
    return parts


def _sole_mesh(rows: list, cx: float, sx: float, seg: int, floor: float, color, foot: dict) -> dict:
    """A foot or a shoe from sections (z, half width, top) along it, flat below at `floor`, the toe turned a little out."""
    out = math.radians(-9.0) * sx

    def section(z, w, top):
        ring = []
        for i in range(seg):
            a = 2.0 * math.pi * (i + 0.5) / seg
            x, y = w * math.cos(a), max(floor, floor + (top - floor) * (0.5 + 0.62 * math.sin(a)))
            ring.append((cx + x * math.cos(out) + z * math.sin(out), min(y, top), -x * math.sin(out) + z * math.cos(out)))
        return ring

    return rings_mesh([section(*r) for r in rows], color, foot)


def novice_parts(name: str, level: int = 0) -> list:
    """The body in the novice's clothes: vest, shirt, belt, neckerchief, gloves, baggy trousers and large shoes."""
    b, c = BUILDS[name], CLOTHES[name]
    big = (14, 9, 7, 6)[level]
    small = (10, 7, 5, 4)[level]
    fine = level == 0
    keep = (lambda rows: rows) if level < 2 else (lambda rows: rows[:1] + rows[1:-1][::2] + rows[-1:])
    joints = body_joints(name)
    torso = _torso_weights
    parts = [_neck(b, small)]
    chest, waist, bust = b["chest"], b["waist"], b["bust"]
    # The shirt: a slim chest on a narrow waist.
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
    parts = [_sole_mesh(rows, cx, sx, seg, 0.006, c["shoe"], foot)]
    if level < 2:
        parts.append(_sole_mesh([(z * 1.03, w + 0.005, 0.016) for z, w, _top in rows], cx, sx, seg, 0.0, c["sole"], foot))
    return parts


def _arm(joints: dict, side: str, sx: float, k: float, c: dict, level: int, seg: int) -> list:
    """A thin upper arm in a puffed sleeve, a bare forearm and a big glove with a turned-up cuff."""
    wrist, at = joints["Hand_" + side], _arm_line(joints, side)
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
    """A thin raised oval on the face (a glint, the nose), its edge sunk into the skin."""
    pts = [(cx + x * math.cos(tilt) - y * math.sin(tilt), cy + x * math.sin(tilt) + y * math.cos(tilt))
           for x, y in (_round(2.0 * math.pi * i / seg, w, h, n) for i in range(seg))]
    return _decal(form, pts, off, color)


def _decal(form: Form, pts: list, off: float, color) -> dict:
    """A thin raised shape on the face from its outline `pts` (x, y), its edge sunk into the skin."""
    cx, cy = sum(p[0] for p in pts) / len(pts), sum(p[1] for p in pts) / len(pts)
    ring = lambda scale, up: [form.front(cx + (x - cx) * scale, cy + (y - cy) * scale, up) for x, y in pts]
    return rings_mesh([ring(0.96, -0.010), ring(1.0, off), ring(0.55, off + 0.001), [form.front(cx, cy, off + 0.0015)]], color, HEAD_WEIGHT)


INK = rgb("2c1a22")
WHITE = rgb("fff8ec")
EYE_Y = 0.132
# An eye style, in metres: half its width, how far the upper lid is over its middle and the lower one under it, how much the
# outer corner is raised, the iris (taller than the opening: the lid always cuts it), the pupil as a share of the iris, the
# upper line's thickness and where it ends past the outer corner (half widths, metres up), and the brow over the lid
# (inner end, middle, outer end). "lash" adds a second lash, "crease" the fold of a heavy lid. Either head can have any.
EYES = {
    # Half closed by a flat lid under a straight brow.
    "calm": {"half": 0.041, "top": 0.019, "low": 0.023, "slant": 0.004, "iris": (0.0205, 0.031), "pupil": (0.44, 0.52), "lid": 0.0150,
             "end": (1.20, -0.006), "brow": (0.018, 0.029, 0.030)},
    # Rounder and more open, with lashes under a high thin arch.
    "bright": {"half": 0.041, "top": 0.022, "low": 0.027, "slant": 0.006, "iris": (0.0240, 0.036), "pupil": (0.44, 0.52), "lid": 0.0135,
               "end": (1.34, 0.013), "brow": (0.030, 0.038, 0.026), "lash": True},
    # Long and narrow, rising outward, the brow drawn down to the nose.
    "sharp": {"half": 0.046, "top": 0.013, "low": 0.014, "slant": 0.012, "iris": (0.0165, 0.026), "pupil": (0.42, 0.50), "lid": 0.0150,
              "end": (1.30, 0.012), "brow": (0.008, 0.030, 0.048)},
    # The outer corner hangs, and so does the brow.
    "gentle": {"half": 0.041, "top": 0.022, "low": 0.024, "slant": -0.011, "iris": (0.0235, 0.034), "pupil": (0.44, 0.52), "lid": 0.0115,
               "end": (1.24, -0.014), "brow": (0.044, 0.040, 0.018)},
    # A lid that has almost fallen, its fold above it, and a brow lifted to hold it up.
    "sleepy": {"half": 0.042, "top": 0.003, "low": 0.025, "slant": -0.003, "iris": (0.0220, 0.032), "pupil": (0.44, 0.52), "lid": 0.0155,
               "end": (1.16, -0.008), "brow": (0.046, 0.054, 0.046), "crease": True},
    # Wide irises with a slit, and corners drawn to a point.
    "cat": {"half": 0.043, "top": 0.022, "low": 0.021, "slant": 0.011, "iris": (0.0285, 0.036), "pupil": (0.17, 0.80), "lid": 0.0130,
            "end": (1.42, 0.022), "brow": (0.030, 0.044, 0.050)},
}


def _eye(form: Form, sx: float, e: dict) -> list:
    """An eye half closed by its lid, as drawn in anime: a flat heavy upper line that cuts the iris, a sliver of white on
    either side, the iris dark under the lid and light below, one large glint and one small."""
    ex, half = sx * 0.090, e["half"]
    top = lambda u: EYE_Y + e["top"] * (1.0 - abs(u) ** 2.8) + e["slant"] * u
    low = lambda u: EYE_Y - e["low"] * (1.0 - abs(u) ** 2.4) + e["slant"] * u
    steps = [-1.0, -0.72, -0.36, 0.0, 0.36, 0.72, 1.0]
    white = [(ex + sx * u * half, low(u)) for u in steps] + [(ex + sx * u * half, top(u)) for u in steps[-2:0:-1]]

    def inside(cx, cy, rx, ry, seg, gap):   # an oval, cut where the lids are
        out = []
        for i in range(seg):
            x, y = _round(2.0 * math.pi * (i + 0.5) / seg, rx, ry, 2.2)
            u = max(-1.0, min(1.0, (cx + x - ex) * sx / half))
            out.append((cx + x, max(low(u) + gap, min(top(u) - gap, cy + y))))
        return out

    rx, ry = e["iris"]
    ix, iy = ex - sx * 0.002, EYE_Y - 0.001
    glint = min(1.0, (e["top"] + e["low"]) / 0.042)   # a narrower eye has smaller glints
    shade = lambda p: (*([0.34 + 0.66 * min(1.0, max(0.0, (iy + 0.012 - p[1]) / (e["low"] * 1.1)))] * 3), 0.25)
    parts = [_decal(form, white, 0.003, WHITE), _decal(form, inside(ix, iy, rx, ry, 14, 0.0005), 0.0055, shade),
             _decal(form, inside(ix, iy + 0.001, rx * e["pupil"][0], ry * e["pupil"][1], 10, 0.002), 0.0080, INK),
             _patch(form, ix - 0.0085, iy + e["top"] * 0.36, 0.0075 * glint, 0.0085 * glint, 0.0105, WHITE, 0.0, 7),
             _patch(form, ix + 0.0090, iy - e["low"] * 0.50, 0.0038 * glint, 0.0045 * glint, 0.0100, WHITE, 0.0, 6)]
    ahead = [(0.0, 0.0, -1.0)]
    at = lambda u, up, off: form.front(ex + sx * u * half, up, off)
    # The upper lid: thickest outside the middle, drawn on past the corner.
    end, rise = e["end"]
    lid = [at(-1.06, top(-1.0) - 0.002, 0.004), at(-0.60, top(-0.60) + 0.002, 0.008), at(0.0, top(0.0) + 0.003, 0.010),
           at(0.60, top(0.60) + 0.003, 0.009), at(1.02, top(1.0) + 0.002, 0.006), at(end, top(1.0) + rise, 0.003)]
    w = e["lid"]
    parts.append(lock(lid, ahead * 6, [w * 0.35, w * 0.80, w, w * 1.10, w * 0.85, 0.0], 0.55, INK, HEAD_WEIGHT, 5))
    if e.get("lash"):   # a second lash under the first
        parts.append(lock([at(0.70, top(0.70), 0.007), at(1.04, top(1.0) - 0.003, 0.006), at(1.32, top(1.0) - 0.004, 0.003)], ahead * 3, [0.007, 0.008, 0.0], 0.5, INK, HEAD_WEIGHT, 4))
    if e.get("crease"):
        fold = [at(u, EYE_Y + 0.022 * (1.0 - 0.45 * u * u) + e["slant"] * u, 0.003) for u in (-0.80, 0.0, 0.90)]
        parts.append(lock(fold, ahead * 3, [0.002, 0.0055, 0.0], 0.5, INK, HEAD_WEIGHT, 4))
    parts.append(lock([at(0.10, low(0.10) - 0.001, 0.003), at(0.55, low(0.55) - 0.001, 0.005), at(0.98, low(0.98), 0.003)], ahead * 3,
                      [0.002, 0.0055, 0.0], 0.5, INK, HEAD_WEIGHT, 4))
    return parts


def eye_parts(shape: str, head: str) -> list:
    """Both eyes of a style with their brows, laid on `head`: a mesh of its own, so that the player can pick it."""
    form, e = Form(head), EYES[shape]
    thin = 0.68 if head.endswith("_f") else 1.0   # her brows are thinner than his
    parts = []
    for sx in (-1.0, 1.0):
        parts += _eye(form, sx, e)
        over = EYE_Y + e["top"]
        brow = [form.front(sx * x, over + up, off) for x, up, off in zip((0.046, 0.092, 0.138), e["brow"], (0.003, 0.006, 0.003))]
        parts.append(lock(brow, [(0.0, 0.0, -1.0)] * 3, [0.013 * thin, 0.016 * thin, 0.0], 0.6, (0.62, 0.62, 0.62, 0.5), HEAD_WEIGHT, 5))
    return parts


def head_parts(name: str) -> list:
    """A head with ears, nose and mouth. Its eyes and brows are `eye_parts`."""
    form, girl = Form(name), name.endswith("_f")
    seg = 18
    rings = []
    for y, rx, rz, cz in form.rows[:-1]:
        rings.append([(x, y, cz + z) for x, z in (_round(2.0 * math.pi * (i + 0.5) / seg, rx, rz, form.n) for i in range(seg))])
    rings.append([(0.0, SCALP_TOP, form.rows[-1][3])])
    parts = [rings_mesh(rings, SKIN, HEAD_WEIGHT)]
    for sx in (-1.0, 1.0):
        parts.append(ball((sx * 0.190, 0.145, 0.018), (0.020, 0.036, 0.026), SKIN, HEAD_WEIGHT, 7, 4))
    # Almost no nose and mouth.
    parts.append(_patch(form, 0.0, 0.090, 0.006, 0.0045, 0.006, tone(0.86, 0.68, 0.62), 0.0, 6))
    mouth = 0.018 if girl else 0.024
    parts.append(lock([form.front(-mouth, 0.055, 0.0), form.front(0.0, 0.051, 0.003), form.front(mouth, 0.056, 0.0)],
                      [(0.0, 0.0, -1.0)] * 3, [0.003, 0.007, 0.0], 0.6, tone(0.42, 0.22, 0.24), HEAD_WEIGHT, 4))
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


def _taper(t: float, width: float, fat: float, tip: float) -> float:
    """A lock's width at `t` of its length: widest at `fat`, then straight down to `tip` of the width (0 is a point)."""
    if t < fat:
        return width * (0.60 + 0.40 * t / fat)
    return width * (tip + (1.0 - tip) * (1.0 - ((t - fat) / (1.0 - fat)) ** 1.25))


def strand(form: Form, points: list, width: float, color, depth: float = 0.42, steps: int = 5, seg: int = 4, fat: float = 0.40, tip: float = 0.0) -> dict:
    """One lock over the head: `points` are (degrees, y, metres off the scalp). Four sides give it a ridge, not a roll;
    `tip` over 0 cuts it off blunt."""
    path, facing, widths = [], [], []
    for i, (deg, y, off) in enumerate(_spline(points, steps)):
        t = i / steps
        path.append(form.out(deg, min(y, SCALP_TOP + 0.4), off) if y <= SCALP_TOP else _add(form.out(deg, SCALP_TOP - 0.01, off), (0.0, y - SCALP_TOP, 0.0)))
        a = math.radians(deg)
        facing.append(form.normal(deg, y) if y >= 0.20 else (math.sin(a), 0.0, -math.cos(a)))
        widths.append(_taper(t, width, fat, tip))
    return lock(path, facing, widths, depth, color, HEAD_WEIGHT, seg)


def free_lock(points: list, width: float, color, out=(0.0, 0.0, 1.0), depth: float = 0.6, steps: int = 6, seg: int = 4, fat: float = 0.35, tip: float = 0.0) -> dict:
    """A lock that leaves the head: a spike, a tail, a braid's end; `points` in head space."""
    path = _spline(points, steps)
    return lock(path, [out] * (steps + 1), [_taper(i / steps, width, fat, tip) for i in range(steps + 1)], depth, color, HEAD_WEIGHT, seg)


def spike(root: tuple, tip: tuple, width: float, color, bend: tuple = (0.0, 0.0, 0.0), depth: float = 0.55, out: tuple = None) -> dict:
    """A blade from `root` to `tip`, its middle pushed by `bend`. Its flat side looks away from the head."""
    mid = _add(_add(root, _sub(tip, root), 0.5), bend)
    if out is None:
        out = _unit(_sub(root, (0.0, 0.18, 0.01)))
    return free_lock([root, mid, tip], width, color, out, depth, 4, 4, 0.28)


def _band(centre: tuple, radii: tuple, color=rgb("b5563c")) -> dict:
    return ball(centre, radii, color, HEAD_WEIGHT, 8, 4)


# Every style has an outline of its own, told from the others by its shadow alone (docs/art/character-style.md, "Hair").
def _crop(f):
    """Short and choppy, blown to one side: a jagged fringe off the forehead, a saw's edge on top."""
    out = [cap(f, 0.018, DARK)]
    for i, (a0, a1, y1, w) in enumerate([(-44, -58, 0.190, 0.095), (-24, -32, 0.205, 0.105), (2, -6, 0.175, 0.115), (28, 22, 0.200, 0.105), (52, 56, 0.170, 0.095)]):
        out.append(strand(f, [(a0 + 10, 0.375, 0.016), (a0 + 4, 0.300, 0.050), (a1, y1, 0.040)], w, (LIGHT, MID)[i % 2], 0.5, 4))
    for i, (x, z, h, w) in enumerate([(-0.130, -0.030, 0.060, 0.125), (-0.065, -0.080, 0.090, 0.140), (0.015, -0.070, 0.096, 0.150), (0.095, -0.035, 0.080, 0.140),
                                      (-0.050, 0.060, 0.086, 0.150), (0.060, 0.080, 0.074, 0.150)]):
        out.append(spike((x, 0.365 - abs(x) * 0.35, z), (x + 0.105, 0.400 + h - abs(x) * 0.2, z + 0.045), w, (MID, LIGHT)[i % 2], (-0.015, 0.030, 0.0)))
    for sx in (-1.0, 1.0):   # a pointed sideburn before each ear
        out.append(strand(f, [(sx * 74, 0.300, 0.012), (sx * 76, 0.220, 0.024), (sx * 70, 0.120, 0.012)], 0.075, MID, 0.4, 4))
    for d in (118, 150, 182, 214, 246):
        out.append(strand(f, [(d - 6, 0.330, 0.012), (d, 0.200, 0.030), (d + 8, 0.075, 0.030)], 0.120, (MID, DARK)[(d // 32) % 2], 0.4, 4))
    return out


def _spiky(f):
    """A crown of long blades standing out on every side, and one heavy wedge between the eyes."""
    out = [cap(f, 0.018, DARK)]
    for i, (deg, up, reach, w) in enumerate([(-88, 0.02, 0.200, 0.140), (-58, 0.150, 0.200, 0.160), (-28, 0.255, 0.130, 0.165), (6, 0.300, 0.030, 0.170), (36, 0.240, 0.140, 0.165),
                                             (64, 0.130, 0.205, 0.160), (90, 0.00, 0.190, 0.140)]):   # a fan seen from the front
        a = math.radians(deg)
        root = (math.sin(a) * 0.130, 0.225 + math.cos(a) * 0.140, 0.010)
        out.append(spike(root, (root[0] + math.copysign(reach, deg), root[1] + up + 0.02, 0.050), w, (MID, LIGHT)[i % 2], (0.0, 0.018, 0.0), 0.62, (0.0, 0.25, -1.0)))
    for i, (x, y, dx, dy, dz) in enumerate([(-0.090, 0.310, -0.090, 0.110, 0.200), (0.090, 0.320, 0.100, 0.130, 0.190), (0.0, 0.240, 0.0, 0.030, 0.240), (-0.110, 0.170, -0.090, -0.050, 0.170),
                                            (0.110, 0.170, 0.090, -0.060, 0.170), (0.0, 0.110, 0.02, -0.090, 0.130)]):   # and a second behind it
        root = (x, y, 0.130)
        out.append(spike(root, (x + dx, y + dy, 0.130 + dz), 0.165, (LIGHT, MID)[i % 2], (0.0, 0.012, 0.0), 0.6))
    out.append(strand(f, [(0, 0.385, 0.014), (-2, 0.300, 0.056), (4, 0.120, 0.034)], 0.130, LIGHT, 0.5, 4))
    for sx, y in ((-1.0, 0.150), (1.0, 0.165)):
        out.append(strand(f, [(sx * 24, 0.375, 0.014), (sx * 36, 0.290, 0.052), (sx * 47, y, 0.040)], 0.120, MID, 0.5, 4))
        out.append(strand(f, [(sx * 66, 0.320, 0.014), (sx * 74, 0.220, 0.040), (sx * 72, 0.070, 0.030)], 0.095, LIGHT, 0.45, 4))
    return out


def _swept(f):
    """Combed straight back off a bare forehead and left long behind, with one thin lock fallen over the face."""
    out = [cap(f, 0.018, DARK)]
    for i, (x, tip) in enumerate([(-0.140, (-0.190, 0.250, 0.330)), (-0.070, (-0.090, 0.340, 0.390)), (0.000, (0.010, 0.390, 0.410)), (0.070, (0.110, 0.330, 0.380)), (0.140, (0.190, 0.240, 0.320))]):
        drop = abs(x) * 0.35
        out.append(free_lock([(x, 0.300 - drop * 0.6, -0.172 + abs(x) * 0.35), (x * 1.08, 0.430 - drop, -0.070), (x * 1.12, 0.440 - drop, 0.090), tip], 0.125, (LIGHT, MID)[i % 2],
                             (x * 1.4, 1.0, 0.0), 0.42, 6, 4, 0.45))
    for sx in (-1.0, 1.0):   # over the ears and back
        out.append(free_lock([(sx * 0.180, 0.225, -0.085), (sx * 0.222, 0.225, 0.030), (sx * 0.205, 0.180, 0.160), (sx * 0.200, 0.120, 0.330)], 0.115, MID, (sx, 0.0, 0.0), 0.40, 5))
        out.append(free_lock([(sx * 0.185, 0.150, 0.055), (sx * 0.170, 0.100, 0.165), (sx * 0.125, 0.010, 0.290)], 0.110, LIGHT, (sx, 0.0, 0.4), 0.45, 4))
    for i, x in enumerate((-0.060, 0.060)):
        out.append(spike((x, 0.160, 0.175), (x * 1.3, -0.020, 0.330), 0.130, (DARK, MID)[i], (0.0, -0.010, 0.030)))
    return out + [free_lock([(0.030, 0.345, -0.150), (0.075, 0.325, -0.225), (0.085, 0.210, -0.225), (0.050, 0.085, -0.205)], 0.050, LIGHT, (0.0, 0.0, -1.0), 0.5, 6)]


def _mop(f):
    """A shaggy mane: parted in the middle, over the ears to the shoulders, every end kicked outward."""
    out = [cap(f, 0.020, DARK)]
    for sx in (-1.0, 1.0):
        out.append(strand(f, [(sx * 3, 0.392, 0.016), (sx * 24, 0.330, 0.050), (sx * 46, 0.200, 0.050), (sx * 44, 0.085, 0.030)], 0.120, LIGHT, 0.5, 5))
        out.append(strand(f, [(sx * 14, 0.390, 0.018), (sx * 48, 0.310, 0.052), (sx * 66, 0.150, 0.058), (sx * 66, -0.010, 0.095)], 0.130, MID, 0.5, 5))
        for i, (d, low, kick) in enumerate([(86, 0.055, 0.135), (106, -0.070, 0.125), (132, -0.020, 0.145), (156, -0.120, 0.110)]):
            out.append(strand(f, [(sx * (d - 14), 0.370, 0.018), (sx * d, 0.240, 0.052), (sx * d, (low + 0.24) / 2.0 - 0.02, 0.046), (sx * (d + 3), low, kick)], 0.135, (LIGHT, MID, DARK, MID)[i], 0.45, 6, 4, 0.5))
    return out + [strand(f, [(180, 0.370, 0.018), (180, 0.240, 0.050), (180, 0.050, 0.044), (180, -0.095, 0.130)], 0.150, LIGHT, 0.45, 6, 4, 0.5)]


def _topknot(f):
    """Drawn up tight to a high knot whose tail falls behind to the shoulders; two thin locks frame the face."""
    out = [cap(f, 0.014, DARK)]
    for i, d in enumerate((-34, 0, 34, 78, 126, 180, 234, 282)):
        low = _hairline(d) + 0.004
        out.append(strand(f, [(d, low, 0.006), (d, low + (0.39 - low) * 0.5, 0.020), (d, 0.392, 0.022)], 0.125, (LIGHT, MID)[i % 2], 0.22, 4, 4, 0.5, 0.5))
    out.append(_band((0.0, 0.440, 0.040), (0.040, 0.042, 0.040), rgb("e6dcc6")))
    for i, (x, up, back, low, w) in enumerate([(0.0, 0.640, 0.230, 0.060, 0.135), (-0.080, 0.600, 0.200, 0.150, 0.110), (0.085, 0.590, 0.210, 0.110, 0.110)]):
        out.append(free_lock([(x * 0.2, 0.455, 0.040), (x * 0.7, up, 0.080), (x * 1.3, up - 0.080, back), (x * 1.5, 0.300, back + 0.060), (x * 1.1, low, back + 0.020)], w, (LIGHT, MID, MID)[i],
                             (0.0, 0.5, 1.0), 0.6, 7, 4, 0.45))
    for x, y in ((-0.070, 0.560), (0.060, 0.580)):   # short ends that stand up in front of it
        out.append(spike((x * 0.3, 0.455, 0.030), (x * 1.6, y, -0.050), 0.070, LIGHT, (0.0, 0.020, 0.0), 0.6, (0.0, 0.3, -1.0)))
    return out + [strand(f, [(sx * 40, 0.330, 0.012), (sx * 54, 0.270, 0.048), (sx * 58, 0.120, 0.046), (sx * 50, low, 0.040)], 0.052, LIGHT, 0.6, 6)
                  for sx, low in ((-1.0, -0.060), (1.0, -0.020))]


def _mohawk(f):
    """Shaved at the sides, one tall fin of blades from the brow to the nape."""
    out = [cap(f, 0.015, tone(0.34), 18, 11)]   # still hair: thick and fine enough that the skull's own edges stay under it
    fin = [((0.285, -0.170), (0.375, -0.330)), ((0.350, -0.125), (0.550, -0.260)), ((0.385, -0.055), (0.680, -0.120)), ((0.390, 0.020), (0.720, 0.060)), ((0.370, 0.090), (0.660, 0.220)),
           ((0.310, 0.150), (0.520, 0.340)), ((0.220, 0.180), (0.350, 0.390)), ((0.130, 0.170), (0.150, 0.360))]
    for i, ((y0, z0), (y1, z1)) in enumerate(fin):
        out.append(free_lock([(0.0, y0 - 0.020, z0 * 0.92), (0.010 if i % 2 else -0.010, (y0 + y1) / 2.0, (z0 + z1) / 2.0 - 0.012), (0.0, y1, z1)], 0.155, (LIGHT, MID)[i % 2],
                             (1.0, 0.0, 0.0), 0.42, 4, 4, 0.30))
    return out


def _bob(f):
    """A sharp geometric cut: a straight fringe, sides that lengthen to a corner at the jaw, the nape cut high."""
    out = [cap(f, 0.024, DARK)]
    for i, d in enumerate((-46, -23, 0, 23, 46)):
        out.append(strand(f, [(d * 0.7, 0.385, 0.022), (d, 0.300, 0.046), (d, 0.196 - abs(d) * 0.0002, 0.036)], 0.098, (MID, LIGHT)[i % 2], 0.4, 4, 4, 0.6, 0.92))
    for sx in (-1.0, 1.0):
        out.append(strand(f, [(sx * 58, 0.375, 0.022), (sx * 66, 0.260, 0.054), (sx * 68, 0.090, 0.066), (sx * 56, -0.085, 0.046)], 0.120, LIGHT, 0.42, 6, 4, 0.55, 0.10))
        for i, (d, low) in enumerate([(92, -0.040), (118, 0.010), (145, 0.045)]):
            out.append(strand(f, [(sx * d, 0.370, 0.022), (sx * d, 0.250, 0.052), (sx * d, 0.130, 0.072), (sx * (d - 5), low, 0.050)], 0.140, (MID, LIGHT, DARK)[i], 0.42, 5, 4, 0.6, 0.55))
    return out + [strand(f, [(180, 0.370, 0.022), (180, 0.250, 0.052), (180, 0.150, 0.066), (180, 0.060, 0.030)], 0.150, MID, 0.42, 5, 4, 0.6, 0.55)]


def _long(f):
    """Straight to the waist, parted in the middle off a clear forehead; the ends are cut in steps."""
    out = [cap(f, 0.020, DARK)]
    for sx in (-1.0, 1.0):
        out.append(strand(f, [(sx * 2, 0.394, 0.018), (sx * 30, 0.340, 0.048), (sx * 58, 0.210, 0.046), (sx * 58, 0.050, 0.036), (sx * 44, -0.080, 0.036)], 0.105, LIGHT, 0.45, 7, 4, 0.5))
        out.append(strand(f, [(sx * 10, 0.394, 0.020), (sx * 54, 0.320, 0.052), (sx * 76, 0.140, 0.050), (sx * 66, -0.160, 0.040), (sx * 56, -0.430, 0.060)], 0.125, MID, 0.4, 8, 4, 0.6))
        for i, (d, low) in enumerate([(104, -0.340), (130, -0.520), (156, -0.440)]):
            out.append(strand(f, [(sx * (d - 10), 0.375, 0.020), (sx * d, 0.230, 0.048), (sx * d, 0.000, 0.040), (sx * (d + 4), -0.260, 0.044), (sx * (d + 6), low, 0.075)], 0.150, (LIGHT, DARK, MID)[i], 0.36, 7, 4, 0.6, 0.12))
    for d, y in ((-13, 0.215), (9, 0.235)):   # two short ends that will not stay back
        out.append(strand(f, [(d * 0.4, 0.390, 0.016), (d, 0.320, 0.044), (d * 1.5, y, 0.026)], 0.055, LIGHT, 0.5, 4))
    return out + [strand(f, [(180, 0.375, 0.020), (180, 0.230, 0.048), (180, 0.000, 0.042), (180, -0.300, 0.050), (180, -0.560, 0.080)], 0.170, LIGHT, 0.36, 7, 4, 0.6, 0.12)]


def _twintails(f):
    """Two tails tied high that swing out wide and end in hooked points, and a fringe split in three."""
    out = [cap(f, 0.020, DARK)]
    for i, (a0, a1, y1, w) in enumerate([(-6, 2, 0.150, 0.090), (-26, -34, 0.170, 0.110), (26, 34, 0.170, 0.110), (-50, -62, 0.130, 0.090), (50, 62, 0.130, 0.090)]):
        out.append(strand(f, [(a0, 0.385, 0.018), ((a0 + a1) / 2, 0.300, 0.048), (a1, y1, 0.034)], w, (LIGHT, MID, MID, LIGHT, LIGHT)[i], 0.45, 4))
    for d in (112, 146, 180, 214, 248):   # drawn up from the nape
        out.append(strand(f, [(d, 0.075 if 120 < d < 240 else 0.130, 0.006), (d, 0.220, 0.030), (d, 0.370, 0.020)], 0.125, (MID, DARK)[(d // 34) % 2], 0.3, 4, 4, 0.5, 0.4))
    for sx in (-1.0, 1.0):
        out.append(_band((sx * 0.190, 0.355, 0.050), (0.042, 0.046, 0.044)))
        for j, (reach, back, low, w, col) in enumerate([(0.250, 0.030, -0.420, 0.150, LIGHT), (0.180, 0.110, -0.260, 0.130, MID), (0.320, 0.080, -0.140, 0.115, MID)]):
            x = 0.190 + reach
            out.append(free_lock([(sx * 0.195, 0.360, 0.050), (sx * (0.205 + reach * 0.62), 0.445, 0.060 + back * 0.4), (sx * x, 0.250, 0.060 + back), (sx * (x - 0.030), 0.000, 0.070 + back),
                                  (sx * (x + (0.080 if j != 1 else 0.030)), low, 0.050 + back)], w, col, (sx * 0.4, 0.0, -1.0), 0.6, 8, 4, 0.45))
    return out


def _ponytail(f):
    """One great tail off the crown that rises and curls down behind; the whole fringe thrown to one side."""
    out = [cap(f, 0.020, DARK)]
    for i, (a0, a1, y1, w) in enumerate([(-36, 26, 0.165, 0.135), (-30, 56, 0.110, 0.130), (-44, -14, 0.215, 0.100), (-48, -64, 0.150, 0.085)]):
        out.append(strand(f, [(a0, 0.350, 0.016), ((a0 * 2 + a1) / 3, 0.340, 0.052), ((a0 + a1 * 2) / 3, 0.265, 0.054), (a1, y1, 0.034)], w, (LIGHT, MID)[i % 2], 0.45, 5))
    for d in (84, 114, 147, 180, 213, 246, 276):   # drawn up and back
        out.append(strand(f, [(d, _hairline(d) + 0.010, 0.006), (d + (180 - d) * 0.15, 0.250, 0.028), (d + (180 - d) * 0.4, 0.385, 0.020)], 0.115, (MID, DARK, LIGHT)[(d // 30) % 3], 0.3, 4, 4, 0.5, 0.4))
    out.append(_band((0.0, 0.410, 0.150), (0.046, 0.046, 0.044)))
    for dx, up, reach, low, w, col in ((0.0, 0.600, 0.330, -0.330, 0.170, LIGHT), (-0.090, 0.560, 0.270, -0.120, 0.130, MID), (0.090, 0.550, 0.280, -0.200, 0.130, MID), (0.0, 0.500, 0.200, -0.040, 0.130, DARK)):
        out.append(free_lock([(0.0, 0.415, 0.150), (dx * 0.7, up, 0.150 + reach * 0.45), (dx * 1.2, up - 0.130, 0.150 + reach), (dx * 1.2, 0.130, 0.140 + reach), (dx * 0.6, low, 0.230 + reach)], w, col,
                             (0.0, 0.4, 1.0), 0.6, 8, 4, 0.45))
    return out + [strand(f, [(-66, 0.300, 0.012), (-72, 0.200, 0.040), (-66, 0.050, 0.036), (-56, -0.090, 0.040)], 0.050, LIGHT, 0.6, 6)]


def _bun(f):
    """Two knots high on the head like a cat's ears, ends sticking out of them, and long thin locks by the cheeks."""
    out = [cap(f, 0.020, DARK)]
    for i, (a0, a1, y1, w) in enumerate([(-10, -16, 0.180, 0.105), (12, 18, 0.165, 0.105), (-34, -44, 0.195, 0.095), (36, 46, 0.185, 0.095)]):
        out.append(strand(f, [(a0, 0.385, 0.018), ((a0 + a1) / 2, 0.300, 0.044), (a1, y1, 0.030)], w, (LIGHT, MID)[i % 2], 0.42, 4))
    for d in (112, 146, 180, 214, 248):
        out.append(strand(f, [(d, 0.075 if 120 < d < 240 else 0.130, 0.006), (d, 0.220, 0.028), (d, 0.370, 0.020)], 0.125, (MID, DARK)[(d // 34) % 2], 0.3, 4, 4, 0.5, 0.4))
    for sx in (-1.0, 1.0):
        at = (sx * 0.172, 0.450, 0.030)
        out.append(_band((sx * 0.135, 0.382, 0.028), (0.070, 0.036, 0.068)))
        out.append(ball(at, (0.100, 0.092, 0.090), LIGHT, HEAD_WEIGHT, 7, 4))
        for a in (0.5, 2.6, 4.7):   # wound round it, and one end left out
            turn = [(at[0] + sx * math.cos(a + t) * 0.092, at[1] + math.sin(a + t) * 0.084, at[2] - 0.050) for t in (0.0, 0.8, 1.6)]
            out.append(free_lock(turn, 0.070, MID, (0.0, 0.0, -1.0), 0.7, 4))
        out.append(spike(_add(at, (sx * 0.040, 0.030, 0.0)), (at[0] + sx * 0.165, at[1] + 0.130, at[2] + 0.010), 0.075, MID, (0.0, 0.015, 0.0), 0.7, (0.0, 0.2, -1.0)))
        out.append(strand(f, [(sx * 58, 0.330, 0.014), (sx * 68, 0.220, 0.044), (sx * 64, 0.020, 0.036), (sx * 52, -0.200, 0.040)], 0.068, LIGHT, 0.55, 7))
    return out


def _braid(f):
    """A thick plait brought forward over one shoulder to the waist, the hair parted at the side."""
    out = [cap(f, 0.020, DARK)]
    for i, (a0, a1, y1, w) in enumerate([(-22, 14, 0.200, 0.120), (-16, 44, 0.150, 0.120), (-28, -46, 0.180, 0.105), (-34, -66, 0.070, 0.090)]):
        out.append(strand(f, [(a0, 0.380, 0.018), ((a0 * 2 + a1) / 3, 0.330, 0.048), ((a0 + a1 * 2) / 3, 0.260, 0.050), (a1, y1, 0.034)], w, (LIGHT, MID)[i % 2], 0.42, 5))
    out.append(strand(f, [(50, 0.360, 0.016), (66, 0.270, 0.046), (76, 0.160, 0.040), (74, 0.050, 0.030)], 0.095, MID, 0.42, 5))
    for i, d in enumerate((-100, -132, -164, 164, 132, 104)):   # all gathered to the right of the nape
        to = 150 + (d % 360 - 150) * 0.45
        out.append(strand(f, [(d % 360, 0.360, 0.018), ((d % 360) * 0.8 + to * 0.2, 0.220, 0.044), (to, 0.070, 0.034)], 0.135, (MID, DARK, LIGHT)[i % 3], 0.4, 5, 4, 0.5, 0.35))
    line = [(0.110, 0.110, 0.180), (0.215, 0.020, 0.120), (0.240, -0.130, -0.050), (0.195, -0.300, -0.170), (0.170, -0.500, -0.180)]
    out.append(free_lock(line, 0.090, DARK, (0.4, 0.0, -1.0), 0.9, 8, 5, 0.4, 0.5))   # the core, so that no gap shows
    count = 12
    path = _spline(line, count)
    for i, p in enumerate(path[:-1]):   # the plait: slanted links that overlap, left and right in turn
        k, s = 1.0 - 0.035 * i, 1.0 if i % 2 else -1.0
        across = _unit(_cross(_unit(_sub(path[i + 1], p)), (0.4, 0.0, -1.0)))
        end = lambda side, drop: _add(_add(p, across, side * k), (0.0, drop * k, 0.0))
        out.append(free_lock([end(s * 0.072, 0.050), end(s * 0.030, 0.012), end(-s * 0.040, -0.040)], 0.100 * k, (LIGHT, MID)[i % 2], (0.4, 0.0, -1.0), 0.95, 3, 5, 0.35, 0.30))
    tip = path[-1]
    out.append(_band(tip, (0.042, 0.026, 0.042)))
    return out + [free_lock([tip, _add(tip, (0.012, -0.070, -0.006)), _add(tip, (-0.006, -0.170, 0.006))], 0.100, LIGHT, (0.4, 0.0, -1.0), 0.8, 4)]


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
        for outfit in ("", *OUTFITS):
            print(body, outfit or "plain", [triangles(body_parts(body, level, outfit)) for level in range(4)])
    for head in HEADS:
        print(head, triangles(head_parts(head)))
        for shape in EYES:
            print(head, shape, triangles(eye_parts(shape, head)))
    for shape in HAIR:
        print(shape, triangles(hair_parts(shape)))
    print("beard", triangles(beard_parts()))
