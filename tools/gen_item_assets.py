#!/usr/bin/env python3
"""Item art from one generator: a low-poly model and a 32x32 icon per item (Phase 152).

Reads each item's ``shape`` (archetype + material per named part) from the generated item data
(``godot/items/*.tres``) and writes, for every item in ``GameData.ITEMS``:

* ``assets/models/items/<ItemId>.glb.raw`` - one closed mesh (<= 300 tris), origin at the grip, a
  ``grip`` node, +Z forward, one colour per part (``COLOR_0``) taken from the part's material;
* ``assets/icons/items/<ItemId>.png.raw`` - a software render of the same triangles: orthographic
  camera 30 degrees down and 45 degrees around, one sun from the top left with one highlight and
  one shadow band, transparent background, 128x128 with a z-buffer, downsampled to 32x32 by block
  mode (a palette snap), plus a 1 px outline in the darkest value of the dominant part;
* ``assets/models/items/shapes.lock.json`` - a hash of each item's shape and palette inputs, and
  each archetype's bounds, which the suite and ``--check`` read.

Pure Python, no Blender, no GPU: CI and a fresh clone run it as is. Output is deterministic (the
same fabric gives the same glb and the same pixels; the PNG container bytes also depend on the
local zlib build).

    python3 tools/gen_item_assets.py              # write everything
    python3 tools/gen_item_assets.py --out DIR    # write the same tree under DIR (CI diffs two runs)
    python3 tools/gen_item_assets.py --check      # fail if shapes.lock.json or the files are stale

The private repo's A4/A5/A8 phases hand-polish over the same keys (``project-nihon-assets``).
"""
import hashlib
import json
import math
import random
import re
import struct
import sys
import zlib
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import holdables  # noqa: E402
from gen_placeholder import _png  # noqa: E402
from gen_placeholder_glb import Blob, _glb  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
ITEMS_TRES = ROOT / "godot/items"
MODEL_DIR = Path("assets/models/items")
# Loose ground items drawn by LooseItemSlice (Phase 278): each has optional variant models
# `<Id>_v<n>` (n = 1..VARIANTS). The placeholder variants are copies of the base model; the art
# repo replaces them with distinct meshes.
VARIANT_ITEMS = ("Branch", "LooseStone")
VARIANTS = 2


def variant_ids(items) -> list:
    return [f"{i}_v{n}" for i in sorted(items) if i in VARIANT_ITEMS for n in range(1, VARIANTS + 1)]
ICON_DIR = Path("assets/icons/items")
LOCK_NAME = "shapes.lock.json"
MANIFEST = Path("assets/manifest.json")
GENERATOR_VERSION = 1
MAX_TRIS = 300

# Material -> sRGB base colour. Each part is drawn from a four-step ramp of its material
# (outline, shadow, base, highlight), so an icon only ever uses palette colours.
MATERIAL_COLORS = {
    "Ferrite": (107, 111, 118),
    "Thornwood": (122, 85, 43),
    "Veilsteel": (74, 95, 138),
    "Duskfiber": (122, 95, 143),
    "Aethermite": (56, 201, 192),
    "Sand": (216, 192, 138),
    "Ashite": (75, 69, 64),
    "Grass": (95, 154, 72),
    "Lumenfite": (240, 216, 96),
    "Voidite": (91, 47, 138),
    "Concrete": (158, 156, 150),
    "Steel": (128, 136, 148),
    "Leyframe": (96, 196, 214),
    "Soil": (110, 84, 58),
    "Snow": (226, 234, 240),
}

# Parts that give off light (Phase 380). A model with one has a surface per part, named after it.
GLOW_PARTS = {"coal"}
EMBER = (255, 112, 32)
GLOW_INK = "ember"   # the icon ramp of a part that glows as embers
OWN_GLOW = {"Aethermite", "Lumenfite", "Voidite"}

# Archetype -> maximum AABB size (x, y, z) in metres at scale 1.
ARCHETYPE_BOUNDS = {
    "pick": (0.12, 0.80, 0.60), "axe": (0.10, 0.80, 0.40), "sword": (0.08, 0.75, 0.20),
    "longsword": (0.08, 1.15, 0.22), "knife": (0.06, 0.40, 0.08), "saw": (0.10, 0.55, 0.14), "bow": (0.10, 1.15, 0.35), "shield": (0.60, 0.60, 0.12),
    "helmet": (0.40, 0.40, 0.40), "chestplate": (0.70, 0.60, 0.35), "cloak": (0.70, 0.90, 0.20),
    "ingot": (0.30, 0.12, 0.16), "shard": (0.20, 0.34, 0.20), "dust": (0.30, 0.14, 0.30),
    "plank": (0.14, 0.06, 0.60), "block": (0.34, 0.34, 0.34), "orb": (0.25, 0.30, 0.25),
    "tablet": (0.34, 0.44, 0.10), "potion": (0.18, 0.30, 0.18), "rations": (0.22, 0.12, 0.18),
    "hearth": (0.70, 0.30, 0.70), "waystone": (0.50, 1.20, 0.40), "bed": (0.60, 0.40, 1.00),
    "chest": (0.80, 0.60, 0.70), "door": (0.90, 2.00, 0.16), "lockpick": (0.04, 0.22, 0.04),
    "torch": (0.10, 0.60, 0.10), "campfire": (0.96, 0.34, 0.96), "lantern": (0.27, 0.40, 0.27),
    "shovel": (0.16, 1.00, 0.06), "stick": (0.05, 0.05, 0.62), "hammer": (0.08, 0.55, 0.20), "pebble": (0.16, 0.10, 0.16),
    "raft": (0.56, 0.14, 0.96), "boat": (0.52, 0.38, 1.24), "nails": (0.12, 0.17, 0.12),
    "rod": (0.05, 0.05, 1.04), "fish": (0.20, 0.12, 0.20),
    "hoe": (0.20, 1.00, 0.24), "seeds": (0.16, 0.08, 0.16), "produce": (0.18, 0.26, 0.18),   # Phase 338
    # Phase 366: placed stations, drawn full size in the world (the marker is 1 x 1 x 0.7 m).
    "workbench": (1.00, 0.96, 0.70), "forge": (0.86, 1.10, 0.70), "desk": (0.92, 1.12, 0.62),
    "masonry": (1.00, 0.90, 0.70), "alchemy": (0.92, 1.00, 0.62), "workshop": (0.96, 1.46, 0.70),
}


# ---------------------------------------------------------------------------
# Geometry: closed primitives as lists of triangles ((x, y, z) * 3), outward winding.
# ---------------------------------------------------------------------------
def _sub(a, b):
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def _cross(a, b):
    return (a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0])


def _dot(a, b):
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]


def _norm(v):
    n = math.sqrt(_dot(v, v)) or 1.0
    return (v[0] / n, v[1] / n, v[2] / n)


def _volume(tris) -> float:
    """Signed volume; positive when the triangles wind outward."""
    return sum(_dot(a, _cross(b, c)) for a, b, c in tris) / 6.0


def _outward(tris):
    return tris if _volume(tris) >= 0 else [(a, c, b) for a, b, c in tris]


def _quad(a, b, c, d):
    return [(a, b, c), (a, c, d)]


def _hexa(bottom, top):
    """Closed prism between two quads given in matching order."""
    tris = _quad(*bottom[::-1]) + _quad(*top)
    for i in range(4):
        j = (i + 1) % 4
        tris += _quad(bottom[i], bottom[j], top[j], top[i])
    return _outward(tris)


def _place(axis, a, u, v):
    p = [0.0, 0.0, 0.0]
    p[axis] = a
    p[(axis + 1) % 3] = u
    p[(axis + 2) % 3] = v
    return tuple(p)


def prism(axis, a0, a1, c, s0, s1=None):
    """A rectangular section swept along `axis` from a0 to a1; `c` is the centre on the other two
    axes (in cyclic order), `s0`/`s1` the half sizes there at each end (a box, or a taper)."""
    s1 = s1 or s0

    def ring(a, s):
        return [_place(axis, a, c[0] + du * s[0], c[1] + dv * s[1]) for du, dv in ((-1, -1), (1, -1), (1, 1), (-1, 1))]
    return _hexa(ring(a0, s0), ring(a1, s1))


def cylinder(axis, a0, a1, c, r0, r1=None, n=8):
    """An n-gon prism (or cone frustum) along `axis` with fan caps."""
    r1 = r1 if r1 is not None else r0
    pts0, pts1 = [], []
    for i in range(n):
        ang = 2 * math.pi * i / n
        du, dv = math.cos(ang), math.sin(ang)
        pts0.append(_place(axis, a0, c[0] + du * r0, c[1] + dv * r0))
        pts1.append(_place(axis, a1, c[0] + du * r1, c[1] + dv * r1))
    c0, c1 = _place(axis, a0, c[0], c[1]), _place(axis, a1, c[0], c[1])
    tris = []
    for i in range(n):
        j = (i + 1) % n
        tris += [(c0, pts0[j], pts0[i]), (c1, pts1[i], pts1[j])]
        tris += _quad(pts0[i], pts0[j], pts1[j], pts1[i])
    return _outward(tris)


def sphere(c, r, rings=5, segs=8, squash=1.0):
    """A low-res UV sphere (poles on Y)."""
    def at(ring, seg):
        phi = math.pi * ring / rings
        ang = 2 * math.pi * seg / segs
        return (c[0] + r * math.sin(phi) * math.cos(ang), c[1] + r * squash * math.cos(phi),
                c[2] + r * math.sin(phi) * math.sin(ang))
    tris = []
    for s in range(segs):
        t = (s + 1) % segs
        tris.append((at(0, 0), at(1, s), at(1, t)))
        tris.append((at(rings, 0), at(rings - 1, t), at(rings - 1, s)))
        for k in range(1, rings - 1):
            tris += _quad(at(k, s), at(k + 1, s), at(k + 1, t), at(k, t))
    return _outward(tris)


def beam(p0, p1, half):
    """A square beam from p0 to p1 (any direction), cross-section `half` wide, side axis X."""
    d = _norm(_sub(p1, p0))
    side = (1.0, 0.0, 0.0) if abs(d[0]) < 0.9 else (0.0, 1.0, 0.0)
    n = _norm(_cross(d, side))

    def ring(p):
        return [tuple(p[i] + side[i] * su * half + n[i] * sv * half for i in range(3))
                for su, sv in ((-1, -1), (1, -1), (1, 1), (-1, 1))]
    return _hexa(ring(p0), ring(p1))


def bipyramid(c, radii, top, bottom, rng):
    """A jittered crystal: a ring of points around the centre, apex above and below."""
    n = len(radii)
    ring = []
    for i, r in enumerate(radii):
        ang = 2 * math.pi * i / n + rng.uniform(-0.15, 0.15)
        ring.append((c[0] + r * math.cos(ang), c[1], c[2] + r * math.sin(ang)))
    up, down = (c[0], c[1] + top, c[2]), (c[0], c[1] - bottom, c[2])
    tris = []
    for i in range(n):
        j = (i + 1) % n
        tris += [(up, ring[j], ring[i]), (down, ring[i], ring[j])]
    return _outward(tris)


def _scaled(tris, k):
    return [tuple(tuple(v * k for v in p) for p in tri) for tri in tris]


def _shifted(tris, d):
    return [tuple(tuple(p[i] + d[i] for i in range(3)) for p in tri) for tri in tris]


# ---------------------------------------------------------------------------
# Archetypes: (shape parts, seed rng) -> {part: triangles}, grip at the origin.
# ---------------------------------------------------------------------------
def _pick(rng):
    """A shaft with a swollen foot and a long head whose two points droop."""
    arms = []
    for sgn in (1, -1):
        arms += beam((0, 0.50, sgn * 0.05), (0, 0.49, sgn * 0.16), 0.018) + beam((0, 0.49, sgn * 0.15), (0, 0.455, sgn * 0.25), 0.010)
    return {"handle": cylinder(1, -0.04, 0.54, (0, 0), 0.016, 0.019, n=6) + cylinder(1, -0.06, -0.03, (0, 0), 0.022, n=6),
            "head": prism(1, 0.465, 0.53, (0, 0), (0.055, 0.026)) + arms}


def _axe(rng):
    """A slim shaft with a swollen foot; the head flares from the eye to the edge, a short poll behind."""
    return {"handle": cylinder(1, -0.06, 0.50, (0, 0), 0.018, 0.016, n=6) + cylinder(1, -0.08, -0.05, (0, 0), 0.023, n=6),
            "head": prism(1, 0.39, 0.48, (0, 0), (0.035, 0.026)) + prism(2, 0.03, 0.17, (0, 0.43), (0.018, 0.035), (0.004, 0.09))
            + prism(2, -0.06, -0.03, (0, 0.435), (0.02, 0.03))}


def _blade_weapon(length):
    """A sword: pommel, hand-long grip, cross guard and a blade that narrows to its point; the edge is on +Z."""
    def build(rng):
        half = 0.022 + 0.012 * length
        return {"grip": cylinder(1, -0.07, 0.055, (0, 0), 0.015, n=6) + cylinder(1, -0.10, -0.07, (0, 0), 0.024, 0.02, n=6),
                "blade": prism(2, -0.09, 0.09, (0, 0.065), (0.016, 0.012))
                + prism(1, 0.077, length - 0.09, (0, 0), (half, 0.008), (half * 0.8, 0.006))
                + prism(1, length - 0.09, length, (0, 0), (half * 0.8, 0.006), (0.002, 0.002))}
    return build


def _knife(rng):
    return {"grip": cylinder(1, -0.06, 0.045, (0, 0), 0.015, 0.013, n=6),
            "blade": prism(1, 0.045, 0.14, (0.004, 0), (0.021, 0.006), (0.019, 0.005))
            + prism(1, 0.14, 0.20, (0.004, 0), (0.019, 0.005), (0.002, 0.002))}


def _saw(rng):
    teeth = []
    for k in range(6):
        teeth += prism(0, -0.005, 0.005, (0.12 + 0.06 * k, 0.05), (0.012, 0.008))
    return {"grip": cylinder(1, -0.08, 0.06, (0, 0), 0.02, n=6),
            "blade": prism(1, 0.06, 0.46, (0, 0), (0.006, 0.045), (0.005, 0.035)) + teeth}


def _bow(rng):
    pts = [(0.08, 0.0), (0.28, 0.06), (0.5, 0.18)]
    limb = []
    for sgn in (1, -1):
        for a, b in zip(pts, pts[1:]):
            limb += beam((0, sgn * a[0], a[1]), (0, sgn * b[0], b[1]), 0.012)
    tip = [t for sgn in (1, -1) for t in prism(1, sgn * 0.5 - 0.02, sgn * 0.5 + 0.02, (0.18, 0), (0.014, 0.014))]
    return {"grip": cylinder(1, -0.08, 0.08, (0, 0), 0.02, n=6), "limb": limb, "tip": tip}


def _shield(rng):
    return {"rim": cylinder(2, -0.03, -0.005, (0, 0), 0.27),
            "face": cylinder(2, -0.005, 0.03, (0, 0), 0.24)}


def _helmet(rng):
    return {"shell": sphere((0, 0.15, 0), 0.15, 5, 8, 0.95), "trim": cylinder(1, 0.0, 0.05, (0, 0), 0.155)}


def _chestplate(rng):
    return {"plate": prism(1, 0.06, 0.45, (0, 0), (0.1, 0.2), (0.11, 0.25))
            + prism(1, 0.4, 0.5, (0, -0.25), (0.1, 0.07)) + prism(1, 0.4, 0.5, (0, 0.25), (0.1, 0.07)),
            "under": prism(1, 0.0, 0.06, (0, 0), (0.115, 0.21))}


def _cloak(rng):
    return {"body": prism(1, 0.06, 0.8, (0, 0), (0.05, 0.3), (0.03, 0.18)),
            "trim": prism(1, 0.0, 0.06, (0, 0), (0.06, 0.31))}


def _ingot(rng):
    return {"body": prism(1, 0.0, 0.06, (0, 0), (0.05, 0.1), (0.04, 0.08))}


def _shard(rng):
    radii = [rng.uniform(0.05, 0.09) for _ in range(6)]
    return {"body": bipyramid((0, 0.1, 0), radii, rng.uniform(0.16, 0.22), rng.uniform(0.04, 0.08), rng)}


def _dust(rng):
    out = []
    for _ in range(3):
        out += sphere((rng.uniform(-0.08, 0.08), 0.03, rng.uniform(-0.08, 0.08)), rng.uniform(0.05, 0.08), 3, 6, 0.6)
    return {"body": out}


def _plank(rng):
    return {"body": prism(2, -0.25, 0.25, (0, 0.015), (0.05, 0.015))}


def _block(rng):
    return {"body": prism(1, 0.0, 0.3, (0, 0), (0.15, 0.15), (0.14, 0.14))}


def _orb(rng):
    prongs = []
    for dx, dz in ((1, 0), (-1, 0), (0, 1), (0, -1)):
        prongs += prism(1, 0.04, 0.17, (dz * 0.085, dx * 0.085), (0.01, 0.01))
    return {"core": sphere((0, 0.13, 0), 0.09, 5, 8), "frame": cylinder(1, 0.0, 0.04, (0, 0), 0.07) + prongs}


def _tablet(rng):
    return {"slab": prism(1, 0.0, 0.4, (0, 0), (0.02, 0.14)),
            "rune": prism(2, 0.02, 0.032, (0, 0.2), (0.08, 0.05))}


def _potion(rng):
    return {"glass": cylinder(1, 0.0, 0.14, (0, 0), 0.06) + cylinder(1, 0.14, 0.22, (0, 0), 0.025),
            "liquid": cylinder(1, 0.03, 0.1, (0, 0), 0.064)}


def _rations(rng):
    return {"body": prism(1, 0.0, 0.08, (0, 0), (0.06, 0.08)),
            "wrap": prism(2, -0.02, 0.02, (0, 0.04), (0.085, 0.045))}


def _hearth(rng):
    logs = []
    for k in range(3):
        ang = k * math.pi / 3
        c, s = math.cos(ang), math.sin(ang)
        logs += beam((-0.22 * c, 0.14, -0.22 * s), (0.22 * c, 0.14, 0.22 * s), 0.035)
    return {"base": cylinder(1, 0.0, 0.1, (0, 0), 0.3), "fuel": logs}


def _waystone(rng):
    return {"stone": prism(1, 0.0, 0.9, (0, 0), (0.15, 0.2), (0.1, 0.12)) + prism(1, 0.9, 1.1, (0, 0), (0.1, 0.12), (0.02, 0.02)),
            "glyph": prism(2, 0.113, 0.137, (0, 0.5), (0.05, 0.12))}


def _bed(rng):
    legs = []
    for dz, dx in ((-0.42, -0.24), (-0.42, 0.24), (0.42, -0.24), (0.42, 0.24)):
        legs += prism(1, 0.0, 0.12, (dz, dx), (0.03, 0.03))
    frame = prism(1, 0.12, 0.2, (0, 0), (0.46, 0.27)) + prism(1, 0.2, 0.36, (-0.44, 0), (0.02, 0.27)) + legs
    return {"frame": frame, "mattress": prism(1, 0.2, 0.28, (0.04, 0), (0.38, 0.23))}


def _chest(rng):
    band = prism(1, 0.46, 0.52, (0, 0), (0.29, 0.39)) + prism(2, 0.28, 0.31, (0, 0.38), (0.05, 0.06))
    return {"box": prism(1, 0.0, 0.46, (0, 0), (0.28, 0.38)), "band": band}


def _raft(rng):
    """Phase 234: five logs side by side, lashed across at both ends."""
    deck = []
    for i in range(-2, 3):
        deck += cylinder(2, -0.45, 0.45, (i * 0.1, 0.05), 0.05, n=6)
    lashing = prism(1, 0.0, 0.11, (-0.3, 0), (0.03, 0.27)) + prism(1, 0.0, 0.11, (0.3, 0), (0.03, 0.27))
    return {"deck": deck, "lashing": lashing}


def _boat(rng):
    """Phase 234: a planked hull, narrow at the keel, with a nailed gunwale and one thwart."""
    hull = prism(1, 0.0, 0.32, (0, 0), (0.42, 0.12), (0.6, 0.24))
    nails = prism(1, 0.32, 0.36, (0, 0), (0.61, 0.25)) + prism(1, 0.24, 0.28, (0, 0), (0.04, 0.23))
    return {"hull": hull, "nails": nails}


def _nails(rng):
    """Phase 234: a few nails standing on their points, each with a flat head."""
    body = []
    for dz, dx in ((-0.03, -0.03), (0.03, -0.02), (0.0, 0.035), (-0.035, 0.03)):
        body += cylinder(1, 0.0, 0.14, (dz, dx), 0.004, 0.007, n=6) + cylinder(1, 0.14, 0.155, (dz, dx), 0.016, n=6)
    return {"body": body}


def _door(rng):
    hinge = prism(1, 0.3, 0.4, (0, -0.41), (0.05, 0.02)) + prism(1, 1.5, 1.6, (0, -0.41), (0.05, 0.02)) \
        + prism(1, 0.9, 1.0, (0.06, 0.32), (0.02, 0.03))
    return {"panel": prism(1, 0.0, 1.9, (0, 0), (0.035, 0.4)), "hinge": hinge}


def _lockpick(rng):
    return {"grip": cylinder(1, -0.06, 0.03, (0, 0), 0.012, n=6),
            "pin": prism(1, 0.03, 0.14, (0, 0), (0.002, 0.003)) + prism(2, -0.002, 0.012, (0, 0.145), (0.002, 0.006))}


def _shovel(rng):
    """A long shaft with a cross handle, a socket and a dished blade that narrows to its lip."""
    return {"handle": cylinder(1, -0.10, 0.52, (0, 0), 0.017, n=6) + prism(0, -0.055, 0.055, (-0.11, 0), (0.014, 0.014)),
            "head": prism(1, 0.48, 0.56, (0, 0), (0.022, 0.024), (0.012, 0.05)) + prism(1, 0.56, 0.70, (0, 0), (0.010, 0.075))
            + prism(1, 0.70, 0.78, (0, 0), (0.010, 0.075), (0.004, 0.03))}


def _hammer(rng):
    """A short shaft and a heavy head: a square face in front, a tapering peen behind."""
    return {"handle": cylinder(1, -0.07, 0.36, (0, 0), 0.017, 0.015, n=6),
            "head": prism(2, -0.02, 0.085, (0, 0.34), (0.034, 0.038)) + prism(2, -0.095, -0.02, (0, 0.34), (0.03, 0.008), (0.034, 0.034))}


def _stick(rng):
    return {"body": cylinder(2, -0.28, 0.28, (0, 0.02), 0.018, 0.012, n=6)}


def _pebble(rng):
    return {"body": sphere((0, 0.04, 0), 0.07, 4, 7, 0.6)}


def _rod(rng):
    return {"limb": cylinder(2, -0.5, 0.5, (0, 0.02), 0.02, 0.008, n=6),
            "line": cylinder(2, 0.5, 0.52, (0, 0.02), 0.004, 0.004, n=4)}


def _hoe(rng):
    return {"handle": cylinder(1, -0.48, 0.46, (0, 0), 0.018, 0.015, n=6),
            "head": prism(2, -0.02, 0.16, (0, 0.42), (0.02, 0.07))}


def _seeds(rng):
    return {"body": sphere((0, 0.03, 0), 0.06, 4, 7, 0.5)}


def _produce(rng):
    return {"body": sphere((0, 0.07, 0), 0.07, 4, 7, 0.9),
            "leaf": cylinder(1, 0.12, 0.22, (0, 0), 0.03, 0.006, n=5)}


def _fish(rng):
    return {"body": sphere((0, 0.05, 0), 0.1, 4, 7, 0.6)}


# ---------------------------------------------------------------------------
# Phase 366: placed stations, each its own look, foot at the origin, +Z the front (the side the player works at).
# ---------------------------------------------------------------------------
def _legs(y0, y1, hz, hx, half):
    """Four square legs at the corners (+-hz, +-hx) from y0 to y1."""
    out = []
    for dz in (-hz, hz):
        for dx in (-hx, hx):
            out += prism(1, y0, y1, (dz, dx), (half, half))
    return out


def _workbench(rng):
    """Carpentry bench: a plank top on four branch posts standing on stone feet, a log and a mallet on top."""
    top = prism(1, 0.72, 0.8, (0, 0), (0.33, 0.49)) + _legs(0.12, 0.72, 0.27, 0.42, 0.035) \
        + cylinder(0, -0.3, 0.2, (0.88, -0.12), 0.07, n=6) + prism(1, 0.8, 0.86, (0.14, 0.3), (0.05, 0.1))
    feet = _legs(0.0, 0.12, 0.27, 0.42, 0.075)
    return {"top": top, "feet": feet}


def _forge(rng):
    """Forge: a stone hearth with a round firepot of glowing coals under a tapering hood and chimney, an anvil
    on its stump beside it and a bellows blowing in from the back (Phase 380)."""
    pot = (0.02, -0.14)   # z, x of the fire
    hearth = prism(1, 0.0, 0.08, (-0.02, -0.14), (0.32, 0.28)) + prism(1, 0.08, 0.44, (-0.02, -0.14), (0.29, 0.25)) \
        + cylinder(1, 0.44, 0.54, pot, 0.19, 0.23, 10)
    coal = cylinder(1, 0.53, 0.56, pot, 0.19, 0.17)
    for z, x, r in ((0.09, -0.20, 0.06), (0.08, -0.07, 0.055), (-0.05, -0.13, 0.065), (0.02, -0.15, 0.05)):
        coal += bipyramid((x, 0.575, z), [r] * 4, 0.05, 0.03, rng)
    hood = prism(1, 0.44, 0.78, (-0.28, -0.14), (0.05, 0.22)) \
        + prism(1, 0.76, 0.94, (-0.09, -0.14), (0.24, 0.26), (0.10, 0.11)) \
        + prism(1, 0.94, 1.1, (-0.09, -0.14), (0.10, 0.11), (0.07, 0.08))
    anvil = prism(1, 0.0, 0.22, (0.16, 0.29), (0.10, 0.09), (0.08, 0.07)) \
        + prism(1, 0.22, 0.32, (0.16, 0.29), (0.05, 0.04)) + prism(1, 0.32, 0.40, (0.14, 0.29), (0.12, 0.055)) \
        + prism(2, 0.26, 0.35, (0.29, 0.37), (0.04, 0.03), (0.01, 0.01))
    bellows = prism(1, 0.0, 0.26, (-0.17, 0.33), (0.08, 0.04)) \
        + prism(0, 0.18, 0.42, (0.36, -0.17), (0.04, 0.05), (0.13, 0.13)) \
        + prism(0, 0.08, 0.20, (0.36, -0.17), (0.025, 0.025))
    return {"hearth": hearth, "hood": hood, "anvil": anvil, "bellows": bellows, "coal": coal}


def _desk(rng):
    """Writing station: a desk on four legs with an upright back board and a fibre-bound shelf of books."""
    desk = prism(1, 0.7, 0.76, (0.04, 0), (0.27, 0.46)) + _legs(0.0, 0.7, 0.22, 0.4, 0.03) \
        + prism(1, 0.76, 1.12, (-0.27, 0), (0.03, 0.46)) + prism(1, 0.76, 0.8, (0.12, -0.1), (0.13, 0.17))
    shelf = prism(1, 0.92, 0.95, (-0.18, 0), (0.07, 0.44))
    for i, dx in enumerate((-0.36, -0.28, -0.21, 0.2, 0.3)):
        shelf += prism(1, 0.95, 1.05 + 0.02 * (i % 2), (-0.18, dx), (0.06, 0.025))
    return {"desk": desk, "shelf": shelf}


def _masonry(rng):
    """Masonry bench: a thick stone slab on a plank frame with a cross brace, a cut block waiting on it."""
    frame = _legs(0.0, 0.62, 0.26, 0.42, 0.04) + prism(0, -0.42, 0.42, (0.2, 0), (0.025, 0.26)) \
        + prism(2, -0.26, 0.26, (-0.42, 0.2), (0.025, 0.025)) + prism(2, -0.26, 0.26, (0.42, 0.2), (0.025, 0.025))
    slab = prism(1, 0.62, 0.78, (0, 0), (0.34, 0.5)) + prism(1, 0.78, 0.9, (0.05, 0.22), (0.1, 0.12))
    return {"slab": slab, "frame": frame}


def _alchemy(rng):
    """Alchemy bench: a plank table set with three bowls and a tall flask."""
    table = prism(1, 0.68, 0.74, (0, 0), (0.29, 0.46)) + _legs(0.0, 0.68, 0.24, 0.4, 0.03)
    bowls = cylinder(1, 0.74, 0.82, (0.08, -0.26), 0.06, 0.1) + cylinder(1, 0.74, 0.8, (-0.1, -0.02), 0.05, 0.08) \
        + cylinder(1, 0.74, 0.84, (0.1, 0.18), 0.05, 0.09) + cylinder(1, 0.74, 0.9, (-0.14, 0.32), 0.06, 0.03) \
        + cylinder(1, 0.9, 1.0, (-0.14, 0.32), 0.02)
    return {"table": table, "bowls": bowls}


def _workshop(rng):
    """Void-shielded workshop: a tall metal cabinet with lined double doors, a work shelf and a capped top."""
    cabinet = prism(1, 0.0, 1.38, (-0.04, 0), (0.28, 0.46)) + prism(1, 1.38, 1.46, (-0.04, 0), (0.31, 0.48)) \
        + prism(1, 0.7, 0.75, (0.27, 0), (0.06, 0.44))
    lining = prism(2, 0.24, 0.26, (-0.22, 0.4), (0.2, 0.28)) + prism(2, 0.24, 0.26, (0.22, 0.4), (0.2, 0.28)) \
        + prism(2, 0.24, 0.26, (-0.22, 1.08), (0.2, 0.26)) + prism(2, 0.24, 0.26, (0.22, 1.08), (0.2, 0.26))
    return {"cabinet": cabinet, "lining": lining}


def _torch(rng):
    """A shaft with a fatter wrapped head at the top, gripped near its foot."""
    return {"handle": cylinder(1, -0.10, 0.34, (0, 0), 0.016, 0.019, n=6),
            "head": cylinder(1, 0.32, 0.46, (0, 0), 0.042, 0.03, n=7)}


def _campfire(rng):
    """A ring of seven stones around three crossed logs."""
    stones = []
    for i in range(7):
        a = 6.283185307179586 * i / 7
        stones += sphere((0.36 * math.cos(a), 0.07, 0.36 * math.sin(a)), 0.11, 3, 6, 0.7)
    logs = beam((-0.26, 0.05, -0.12), (0.26, 0.24, 0.1), 0.045) + beam((0.24, 0.05, -0.18), (-0.2, 0.24, 0.16), 0.045) \
        + beam((0.02, 0.05, 0.28), (-0.02, 0.26, -0.24), 0.045)
    return {"stones": stones, "logs": logs}


def _lantern(rng):
    """A base, a cap and four bars around a glowing core."""
    frame = prism(1, 0.0, 0.05, (0, 0), (0.12, 0.12)) + prism(1, 0.34, 0.40, (0, 0), (0.13, 0.13), (0.05, 0.05))
    for x in (-0.095, 0.095):
        for z in (-0.095, 0.095):
            frame += beam((x, 0.05, z), (x, 0.34, z), 0.012)
    return {"frame": frame, "glass": sphere((0, 0.19, 0), 0.075, 5, 8, 1.3)}


ARCHETYPES = {
    "pick": _pick, "axe": _axe, "sword": _blade_weapon(0.52), "longsword": _blade_weapon(0.74),
    "knife": _knife, "saw": _saw, "bow": _bow,
    "shield": _shield, "helmet": _helmet, "chestplate": _chestplate, "cloak": _cloak, "ingot": _ingot,
    "shard": _shard, "dust": _dust, "plank": _plank, "block": _block, "orb": _orb, "tablet": _tablet,
    "potion": _potion, "rations": _rations, "hearth": _hearth, "waystone": _waystone,
    "bed": _bed, "chest": _chest, "door": _door, "lockpick": _lockpick,
    "shovel": _shovel, "hammer": _hammer, "stick": _stick, "pebble": _pebble,
    "raft": _raft, "boat": _boat, "nails": _nails, "rod": _rod, "fish": _fish,
    "hoe": _hoe, "seeds": _seeds, "produce": _produce,
    "workbench": _workbench, "forge": _forge, "desk": _desk, "masonry": _masonry, "alchemy": _alchemy,
    "workshop": _workshop, "torch": _torch, "campfire": _campfire, "lantern": _lantern,
}


def _r5(x):
    """Round away libm last-bit differences so the bytes agree across machines."""
    return round(x, 5) + 0.0


def build_item(item_id: str, shape: dict):
    """-> [(part, material, triangles)] with the shape's scale applied."""
    rng = random.Random(zlib.crc32(item_id.encode()))
    parts = ARCHETYPES[shape["archetype"]](rng)
    out = []
    for part, tris in parts.items():
        tris = _scaled(tris, shape.get("scale", 1))
        tris = [tuple(tuple(_r5(v) for v in p) for p in tri) for tri in tris]
        out.append((part, shape["parts"][part], tris))
    return out


# ---------------------------------------------------------------------------
# glb
# ---------------------------------------------------------------------------
def _linear_byte(c: int) -> int:
    x = c / 255.0
    x = x / 12.92 if x <= 0.04045 else ((x + 0.055) / 1.055) ** 2.4
    return min(255, max(0, round(x * 255)))


def glow_color(material: str) -> tuple:
    """Linear 0..1 light of a glowing part: a magic fuel burns in its own colour, any other as embers."""
    return tuple(round(_linear_byte(c) / 255.0, 4) for c in (MATERIAL_COLORS[material] if material in OWN_GLOW else EMBER))


def _split_surfaces(built, blob):
    """One primitive and one named material per part, so a part can glow: -> (primitives, accessors, materials)."""
    primitives, accessors, materials = [], [], []
    for part, material, tris in built:
        glows = part in GLOW_PARTS
        rgba = bytes([_linear_byte(c) for c in (EMBER if glows and material not in OWN_GLOW else MATERIAL_COLORS[material])] + [255])
        pos, nor = [], []
        for a, b, c in tris:
            n = _norm(_cross(_sub(b, a), _sub(c, a)))
            for p in (a, b, c):
                pos.extend(p)
                nor.extend(_r5(v) for v in n)
        count, first = len(pos) // 3, len(accessors)
        views = [
            blob.add(struct.pack("<%df" % len(pos), *pos), 34962, 12),
            blob.add(struct.pack("<%df" % len(nor), *nor), 34962, 12),
            blob.add(rgba * count, 34962, 4),
            blob.add(struct.pack("<%dH" % count, *range(count)), 34963),
        ]
        accessors += [
            {"bufferView": views[0], "componentType": 5126, "count": count, "type": "VEC3",
             "min": [min(pos[i::3]) for i in range(3)], "max": [max(pos[i::3]) for i in range(3)]},
            {"bufferView": views[1], "componentType": 5126, "count": count, "type": "VEC3"},
            {"bufferView": views[2], "componentType": 5121, "normalized": True, "count": count, "type": "VEC4"},
            {"bufferView": views[3], "componentType": 5123, "count": count, "type": "SCALAR"},
        ]
        primitives.append({"attributes": {"POSITION": first, "NORMAL": first + 1, "COLOR_0": first + 2},
                           "indices": first + 3, "mode": 4, "material": len(materials)})
        mat = {"name": part, "pbrMetallicRoughness": {"metallicFactor": 0.0, "roughnessFactor": 1.0}}
        if glows:
            mat["emissiveFactor"] = list(glow_color(material))
        materials.append(mat)
    return primitives, accessors, materials


def build_glb(built, grip=(0, 0, 0)) -> bytes:
    if any(part in GLOW_PARTS for part, _, _ in built):
        blob = Blob()
        primitives, accessors, materials = _split_surfaces(built, blob)
        return _glb({
            "asset": {"version": "2.0", "generator": "gen_item_assets.py"},
            "scene": 0,
            "scenes": [{"nodes": [0]}],
            "nodes": [{"name": "Item", "children": [1, 2]}, {"name": "Model", "mesh": 0}, {"name": "grip", **({"translation": list(grip)} if any(grip) else {})}],
            "meshes": [{"name": "Item", "primitives": primitives}],
            "materials": materials,
            "buffers": [{"byteLength": len(blob.data)}],
            "bufferViews": blob.views,
            "accessors": accessors,
        }, blob)
    positions, normals, colors, indices = [], [], [], []
    for _part, material, tris in built:
        rgba = bytes([_linear_byte(c) for c in MATERIAL_COLORS[material]] + [255])
        for a, b, c in tris:
            n = _norm(_cross(_sub(b, a), _sub(c, a)))
            for p in (a, b, c):
                indices.append(len(positions) // 3)
                positions.extend(p)
                normals.extend(_r5(v) for v in n)
                colors.append(rgba)
    count = len(positions) // 3
    lo = [min(positions[i::3]) for i in range(3)]
    hi = [max(positions[i::3]) for i in range(3)]
    blob = Blob()
    views = [
        blob.add(struct.pack("<%df" % len(positions), *positions), 34962, 12),
        blob.add(struct.pack("<%df" % len(normals), *normals), 34962, 12),
        blob.add(b"".join(colors), 34962, 4),
        blob.add(struct.pack("<%dH" % len(indices), *indices), 34963),
    ]
    doc = {
        "asset": {"version": "2.0", "generator": "gen_item_assets.py"},
        "scene": 0,
        "scenes": [{"nodes": [0]}],
        "nodes": [{"name": "Item", "children": [1, 2]}, {"name": "Model", "mesh": 0}, {"name": "grip", **({"translation": list(grip)} if any(grip) else {})}],
        "meshes": [{"name": "Item", "primitives": [{"attributes": {"POSITION": 0, "NORMAL": 1, "COLOR_0": 2},
                                                     "indices": 3, "mode": 4}]}],
        "buffers": [{"byteLength": len(blob.data)}],
        "bufferViews": blob.views,
        "accessors": [
            {"bufferView": views[0], "componentType": 5126, "count": count, "type": "VEC3", "min": lo, "max": hi},
            {"bufferView": views[1], "componentType": 5126, "count": count, "type": "VEC3"},
            {"bufferView": views[2], "componentType": 5121, "normalized": True, "count": count, "type": "VEC4"},
            {"bufferView": views[3], "componentType": 5123, "count": count, "type": "SCALAR"},
        ],
    }
    return _glb(doc, blob)


# ---------------------------------------------------------------------------
# icon: software render
# ---------------------------------------------------------------------------
RENDER = 128
ICON = 32
BOX = 112          # the silhouette fits this box, centred in the 128 canvas (1 px outline margin left)
YAW, PITCH = math.radians(45), math.radians(30)
SUN = _norm((-0.5, 0.6, 0.62))   # view space: from the top left, towards the viewer


def ramp(material):
    """(outline, shadow, base, highlight) sRGB for a material."""
    base = EMBER if material == GLOW_INK else MATERIAL_COLORS[material]
    out = lambda k: tuple(min(255, round(c * k)) for c in base)  # noqa: E731
    high = tuple(round(c + (255 - c) * 0.4) for c in base)
    return (out(0.3), out(0.62), base, high)


def _view(p):
    x, y, z = p
    x, z = x * math.cos(YAW) + z * math.sin(YAW), -x * math.sin(YAW) + z * math.cos(YAW)
    y, z = y * math.cos(PITCH) - z * math.sin(PITCH), y * math.sin(PITCH) + z * math.cos(PITCH)
    return (x, y, z)


def render_icon(built) -> bytes:
    tris = []  # (view points, band-ramp index, part material)
    for part, material, ts in built:
        if part in GLOW_PARTS and material not in OWN_GLOW:
            material = GLOW_INK
        for t in ts:
            v = [_view(p) for p in t]
            n = _norm(_cross(_sub(v[1], v[0]), _sub(v[2], v[0])))
            tris.append((v, n, material))
    xs = [p[0] for v, _, _ in tris for p in v]
    ys = [p[1] for v, _, _ in tris for p in v]
    k = BOX / max(max(xs) - min(xs), max(ys) - min(ys))
    ox = RENDER / 2 - k * (max(xs) + min(xs)) / 2
    oy = RENDER / 2 + k * (max(ys) + min(ys)) / 2
    depth = [[-1e18] * RENDER for _ in range(RENDER)]
    pix = [[None] * RENDER for _ in range(RENDER)]  # (color, material)
    for v, n, material in tris:
        d = _dot(n, SUN)
        shade = 3 if d >= 0.8 else 2 if d >= 0.25 else 1
        color = ramp(material)[shade]
        pts = [(ox + k * p[0], oy - k * p[1], p[2]) for p in v]
        x0 = max(0, int(math.floor(min(p[0] for p in pts))))
        x1 = min(RENDER - 1, int(math.ceil(max(p[0] for p in pts))))
        y0 = max(0, int(math.floor(min(p[1] for p in pts))))
        y1 = min(RENDER - 1, int(math.ceil(max(p[1] for p in pts))))
        (ax, ay, az), (bx, by, bz), (cx, cy, cz) = pts
        area = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax)
        if abs(area) < 1e-9:
            continue
        for y in range(y0, y1 + 1):
            for x in range(x0, x1 + 1):
                px, py = x + 0.5, y + 0.5
                w1 = ((px - ax) * (cy - ay) - (py - ay) * (cx - ax)) / area
                w2 = ((bx - ax) * (py - ay) - (by - ay) * (px - ax)) / area
                w0 = 1 - w1 - w2
                if w0 < -1e-9 or w1 < -1e-9 or w2 < -1e-9:
                    continue
                z = w0 * az + w1 * bz + w2 * cz
                if z > depth[y][x]:
                    depth[y][x] = z
                    pix[y][x] = (color, material)
    step = RENDER // ICON
    img = [[None] * ICON for _ in range(ICON)]
    mats = {}
    for y in range(ICON):
        for x in range(ICON):
            block = [pix[y * step + j][x * step + i] for j in range(step) for i in range(step)]
            hits = [b for b in block if b is not None]
            if len(hits) * 2 < len(block):
                continue
            counts = {}
            for b in hits:
                counts[b] = counts.get(b, 0) + 1
            best = max(counts.items(), key=lambda kv: (kv[1], kv[0]))[0]
            img[y][x] = best[0]
            mats[best[1]] = mats.get(best[1], 0) + 1
    if not mats:
        raise ValueError("icon has no block with 50% coverage; shape too thin")
    dominant = max(mats.items(), key=lambda kv: (kv[1], kv[0]))[0]
    edge = ramp(dominant)[0]
    out = [row[:] for row in img]
    for y in range(ICON):
        for x in range(ICON):
            if img[y][x] is None and any(
                    0 <= y + dy < ICON and 0 <= x + dx < ICON and img[y + dy][x + dx] is not None
                    for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1))):
                out[y][x] = edge
    return _png(ICON, ICON, lambda x, y: (*out[y][x], 255) if out[y][x] is not None else (0, 0, 0, 0))


# ---------------------------------------------------------------------------
# items, lock, output
# ---------------------------------------------------------------------------
def read_items(tres_dir: Path = ITEMS_TRES) -> dict:
    """item id -> shape dict, from the generated item resources."""
    items = {}
    for gd in sorted(tres_dir.glob("*.gd")):
        m = re.search(r"^class_name (\w+)Data$", gd.read_text(), re.M)
        tres = gd.with_suffix(".tres")
        if not m or not tres.exists():
            continue
        s = re.search(r"^shape = (\{.*\})$", tres.read_text(), re.M)
        if not s:
            sys.exit(f"{tres}: item has no shape")
        items[m.group(1)] = json.loads(s.group(1))
    return items


def shape_hash(item_id: str, shape: dict) -> str:
    colors = {m: MATERIAL_COLORS[m] for m in sorted(set(shape["parts"].values()))}
    blob = json.dumps({"v": GENERATOR_VERSION, "id": item_id, "shape": shape, "colors": colors}, sort_keys=True)
    return hashlib.sha256(blob.encode()).hexdigest()[:16]


def lock_data(items: dict) -> dict:
    return {
        "generator": GENERATOR_VERSION,
        "maxTris": MAX_TRIS,
        "archetypeBounds": {k: list(v) for k, v in sorted(ARCHETYPE_BOUNDS.items())},
        "items": {i: {"archetype": s["archetype"], "scale": s.get("scale", 1), "hash": shape_hash(i, s)}
                  for i, s in sorted(items.items())},
    }


def _validate(items: dict) -> None:
    for item_id, shape in items.items():
        if shape["archetype"] not in ARCHETYPES:
            sys.exit(f"{item_id}: no builder for archetype {shape['archetype']}")
        for material in shape["parts"].values():
            if material not in MATERIAL_COLORS:
                sys.exit(f"{item_id}: material {material} has no palette colour in gen_item_assets.py")


def _grip_point(shape: dict) -> tuple:
    """Where the palm holds the model (the fabric's `grip.at`), at the shape's scale."""
    return tuple(_r5(v * shape.get("scale", 1)) for v in shape.get("grip", {}).get("at", (0, 0, 0)))


def outputs(items: dict) -> dict:
    """relative path -> bytes for every generated file."""
    _validate(items)
    files = {}
    for item_id, shape in sorted(items.items()):
        built = build_item(item_id, shape)
        tris = sum(len(t) for _, _, t in built)
        if tris > MAX_TRIS:
            sys.exit(f"{item_id}: {tris} tris, budget is {MAX_TRIS}")
        files[MODEL_DIR / f"{item_id}.glb.raw"] = build_glb(built, _grip_point(shape))
        if item_id in VARIANT_ITEMS:
            for n in range(1, VARIANTS + 1):
                files[MODEL_DIR / f"{item_id}_v{n}.glb.raw"] = files[MODEL_DIR / f"{item_id}.glb.raw"]
        files[ICON_DIR / f"{item_id}.png.raw"] = render_icon(built)
    files[MODEL_DIR / LOCK_NAME] = (json.dumps(lock_data(items), indent=2) + "\n").encode()
    return files


def manifest_text(items: dict, root: Path) -> str:
    manifest = json.loads((root / MANIFEST).read_text())
    meshes = {k: v for k, v in manifest["meshes"].items() if not k.startswith("models/items/")}
    for item_id in sorted(items):
        key = f"models/items/{item_id}.glb.raw"
        meshes[key] = key
    for vid in variant_ids(items):
        key = f"models/items/{vid}.glb.raw"
        meshes[key] = key
    manifest["meshes"] = meshes
    return json.dumps(manifest, indent=2) + "\n"


def _other_holdables() -> set:
    """Materials and harvest outputs: their icons share this directory but come from gen_holdable_icons.py."""
    return {i for i, k in holdables.holdable_kinds().items() if k != "item"}


def write(items: dict, root: Path) -> None:
    for rel, data in outputs(items).items():
        path = root / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
    if (root / MANIFEST).exists():
        (root / MANIFEST).write_text(manifest_text(items, root))
    keep = {f"{i}.glb.raw" for i in items} | {f"{v}.glb.raw" for v in variant_ids(items)} | {LOCK_NAME}
    for stale in (root / MODEL_DIR).glob("*.glb.raw"):
        if stale.name not in keep:
            stale.unlink()
    keep = {f"{i}.png.raw" for i in items} | {f"{i}.png.raw" for i in _other_holdables()}
    for stale in (root / ICON_DIR).glob("*.png.raw"):
        if stale.name not in keep:
            stale.unlink()
    print(f"wrote {len(items)} item models and icons under {root}")


def check(items: dict) -> int:
    problems = []
    _validate(items)
    lock_path = ROOT / MODEL_DIR / LOCK_NAME
    lock = json.loads(lock_path.read_text()) if lock_path.exists() else {}
    want = lock_data(items)
    if lock != want:
        for i in sorted(set(want["items"]) | set(lock.get("items", {}))):
            if want["items"].get(i) != lock.get("items", {}).get(i):
                problems.append(f"{LOCK_NAME} is stale for {i}")
        if lock.get("archetypeBounds") != want["archetypeBounds"] or lock.get("generator") != want["generator"]:
            problems.append(f"{LOCK_NAME} bounds or generator version differ")
    for rel, data in outputs(items).items():
        if not (ROOT / rel).exists():
            problems.append(f"missing {rel}")
        elif (ROOT / rel).read_bytes() != data:
            problems.append(f"{rel} differs from the generator output")
    for d, suffix in ((MODEL_DIR, ".glb.raw"), (ICON_DIR, ".png.raw")):
        for f in sorted((ROOT / d).glob("*" + suffix)):
            if f.name[: -len(suffix)] not in items and not (suffix == ".glb.raw" and f.name[: -len(suffix)] in variant_ids(items)) and not (suffix == ".png.raw" and f.name[: -len(suffix)] in _other_holdables()):
                problems.append(f"orphan {d / f.name}: not an item")
    manifest = json.loads((ROOT / MANIFEST).read_text())
    for i in items:
        if f"models/items/{i}.glb.raw" not in manifest["meshes"]:
            problems.append(f"{MANIFEST} does not list the {i} model")
    for v in variant_ids(items):
        if f"models/items/{v}.glb.raw" not in manifest["meshes"]:
            problems.append(f"{MANIFEST} does not list the {v} model")
    for p in problems:
        print("FAIL", p)
    if problems:
        print("item art is stale: run `python3 tools/gen_item_assets.py` and commit the result")
        return 1
    print(f"ok: {len(items)} items, lock and files current")
    return 0


def main() -> None:
    args = sys.argv[1:]
    items = read_items()
    if args == ["--check"]:
        sys.exit(check(items))
    if args == []:
        write(items, ROOT)
    elif len(args) == 2 and args[0] == "--out":
        out = Path(args[1])
        out.mkdir(parents=True, exist_ok=True)
        (out / MANIFEST.parent).mkdir(parents=True, exist_ok=True)
        (out / MANIFEST).write_text((ROOT / MANIFEST).read_text())
        write(items, out)
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
