#!/usr/bin/env python3
"""Regenerate the committed placeholder rigs: `assets/models/placeholder_rig.glb.raw` and
`assets/models/player_rig.glb.raw` (the second is described above `build_player_rig`).

A blocky humanoid — a torso, a head, two arms and two legs, each a unit cube on its
own node — plus the clips the locomotion tree asks for (`idle`, `walk`, `run`, `jump`,
`fall`, `land`, `attack`, `death`), packed as a binary glTF. The `.raw` suffix keeps
Godot's importer from claiming the file — see assets/README.md.

Why a BODY and not a single triangle (issue #112): this rig is what a public clone
renders as the LOCAL PLAYER. `game_root._finish_host_boot` calls
`CharacterSlice.attach_default_rig`, which tries `models/player_rig.glb.raw` first and
this key second, and `attach_rig` HIDES the procedural box body on success. The public
manifest now lists a `player_rig` placeholder too, so this key renders only when a
manifest leaves `player_rig` out. The first version of this placeholder was ONE flat, single-sided 1x1 triangle,
so the player's own character was invisible from behind and a gray sliver from the
front. Anything standing in for the player must render from any angle, so every part
here is a closed cube (thickness on BOTH horizontal axes), the figure spans a human
height with its feet on the root's ground plane, and every clip the tree looks up
exists so a fresh clone logs no "[RigTree] rig has no …".

The node layout is deliberately FLAT (every part a direct child of the "Body" root):
`RigTree.build_tree` needs an `AnimationPlayer`, not a skeleton, and a flat tree is what
the suite's AABB check reads without walking parent transforms.
"""
import sys
import json
import math
import re
import struct
from pathlib import Path

import chibi_shapes
import clip_motion
import motion_clips

OUT = Path(__file__).resolve().parent.parent / "assets" / "models" / "placeholder_rig.glb.raw"

# --- the unit cube every part is made of (half-extent 0.5, one normal per face) ----
CUBE_FACES = [
    ((0.0, 0.0, 1.0), [(-0.5, -0.5, 0.5), (0.5, -0.5, 0.5), (0.5, 0.5, 0.5), (-0.5, 0.5, 0.5)]),
    ((0.0, 0.0, -1.0), [(0.5, -0.5, -0.5), (-0.5, -0.5, -0.5), (-0.5, 0.5, -0.5), (0.5, 0.5, -0.5)]),
    ((1.0, 0.0, 0.0), [(0.5, -0.5, 0.5), (0.5, -0.5, -0.5), (0.5, 0.5, -0.5), (0.5, 0.5, 0.5)]),
    ((-1.0, 0.0, 0.0), [(-0.5, -0.5, -0.5), (-0.5, -0.5, 0.5), (-0.5, 0.5, 0.5), (-0.5, 0.5, -0.5)]),
    ((0.0, 1.0, 0.0), [(-0.5, 0.5, 0.5), (0.5, 0.5, 0.5), (0.5, 0.5, -0.5), (-0.5, 0.5, -0.5)]),
    ((0.0, -1.0, 0.0), [(-0.5, -0.5, -0.5), (0.5, -0.5, -0.5), (0.5, -0.5, 0.5), (-0.5, -0.5, 0.5)]),
]

# --- the body: node 0 is the root, every part hangs directly off it ---------------
# glTF links the hierarchy through each node's `children` array, so the root has to
# NAME its parts: a node defined but never listed there is an orphan (Godot's importer
# then drops its mesh and cannot resolve an animation channel targeting it).
# Feet land exactly on y=0 (leg centre 0.36 with half-height 0.36): the rig root IS
# the ground plane, which is what `CharacterSlice.sync_player_avatar` assumes.
NODES = [
    {"name": "Body"},
    {"name": "Torso", "mesh": 0, "translation": [0.0, 1.05, 0.0], "scale": [0.50, 0.70, 0.30]},
    {"name": "Head", "mesh": 0, "translation": [0.0, 1.58, 0.0], "scale": [0.28, 0.30, 0.28]},
    {"name": "ArmL", "mesh": 0, "translation": [-0.35, 1.15, 0.0], "scale": [0.14, 0.50, 0.16]},
    {"name": "ArmR", "mesh": 0, "translation": [0.35, 1.15, 0.0], "scale": [0.14, 0.50, 0.16]},
    {"name": "LegL", "mesh": 0, "translation": [-0.13, 0.36, 0.0], "scale": [0.18, 0.72, 0.20]},
    {"name": "LegR", "mesh": 0, "translation": [0.13, 0.36, 0.0], "scale": [0.18, 0.72, 0.20]},
]
NODES[0]["children"] = list(range(1, len(NODES)))
TORSO, HEAD, ARM_L, ARM_R, LEG_L, LEG_R = 1, 2, 3, 4, 5, 6

# --- the clips. `rot_x` is degrees about X per keyframe (a swing); `root_rot_x` tips
# the whole body. Key times are shared by every channel of one clip so the file
# carries ONE input accessor per clip.
CLIPS = [
    {
        "name": "idle",
        "times": [0.0, 1.0, 2.0],
        "rot_x": {TORSO: [0.0, 2.0, 0.0], HEAD: [0.0, -2.0, 0.0], ARM_L: [0.0, 4.0, 0.0], ARM_R: [0.0, -4.0, 0.0]},
    },
    {
        "name": "walk",
        "times": [0.0, 0.25, 0.5, 0.75, 1.0],
        "rot_x": {
            LEG_L: [0.0, 25.0, 0.0, -25.0, 0.0],
            LEG_R: [0.0, -25.0, 0.0, 25.0, 0.0],
            ARM_L: [0.0, -20.0, 0.0, 20.0, 0.0],
            ARM_R: [0.0, 20.0, 0.0, -20.0, 0.0],
        },
    },
    {
        "name": "run",
        "times": [0.0, 0.15, 0.3, 0.45, 0.6],
        "rot_x": {
            TORSO: [10.0, 13.0, 10.0, 13.0, 10.0],
            LEG_L: [0.0, 50.0, 0.0, -50.0, 0.0],
            LEG_R: [0.0, -50.0, 0.0, 50.0, 0.0],
            ARM_L: [0.0, -45.0, 0.0, 45.0, 0.0],
            ARM_R: [0.0, 45.0, 0.0, -45.0, 0.0],
        },
    },
    {
        "name": "fall",
        "times": [0.0, 0.4, 0.8],
        "rot_x": {
            ARM_L: [-70.0, -90.0, -70.0],
            ARM_R: [-70.0, -90.0, -70.0],
            LEG_L: [25.0, 10.0, 25.0],
            LEG_R: [-25.0, -10.0, -25.0],
        },
    },
    {
        "name": "jump",
        "times": [0.0, 0.15, 0.5],
        "rot_x": {ARM_L: [20.0, 120.0, 70.0], ARM_R: [20.0, 120.0, 70.0], LEG_L: [10.0, 45.0, 25.0], LEG_R: [-25.0, -10.0, -25.0]},
    },
    {
        "name": "land",
        "times": [0.0, 0.12, 0.25],
        "rot_x": {TORSO: [15.0, 8.0, 0.0], LEG_L: [40.0, 25.0, 0.0], LEG_R: [40.0, 25.0, 0.0]},
    },
    {
        "name": "attack",
        "times": [0.0, 0.15, 0.3, 0.5],
        "rot_x": {TORSO: [0.0, 8.0, 8.0, 0.0], ARM_R: [0.0, -130.0, -130.0, 0.0], ARM_L: [0.0, 25.0, 25.0, 0.0]},
    },
    {
        "name": "death",
        "times": [0.0, 0.4, 1.2],
        "rot_x": {ARM_L: [0.0, -30.0, -40.0], ARM_R: [0.0, -30.0, -40.0]},
        "root_rot_x": [0.0, -35.0, -88.0],
    },
]


def _quat_mul(a: list, b: list) -> list:
    ax, ay, az, aw = a
    bx, by, bz, bw = b
    return [aw * bx + ax * bw + ay * bz - az * by,
            aw * by - ax * bz + ay * bw + az * bx,
            aw * bz + ax * by - ay * bx + az * bw,
            aw * bw - ax * bx - ay * by - az * bz]


def _quat_euler(degrees: tuple) -> list:
    """X, then Y, then Z (each about the parent's axes), as a glTF quaternion."""
    q = [0.0, 0.0, 0.0, 1.0]
    for axis, d in enumerate(degrees):
        half = math.radians(d) / 2.0
        r = [0.0, 0.0, 0.0, math.cos(half)]
        r[axis] = math.sin(half)
        q = _quat_mul(r, q)
    return q


class Blob:
    """The glTF BIN chunk: every accessor gets its own 4-byte-aligned bufferView."""

    def __init__(self) -> None:
        self.data = bytearray()
        self.views: list = []

    def add(self, payload: bytes, target: int, stride: int = 0) -> int:
        while len(self.data) % 4:
            self.data.append(0)
        offset = len(self.data)
        self.data += payload
        view = {"buffer": 0, "byteOffset": offset, "byteLength": len(payload)}
        if target:
            view["target"] = target
        if stride:
            # A vertex view must declare its stride or Godot's glTF importer warns
            # ("Buffer view byte stride should be declared for vertex attributes")
            # on EVERY load of this rig. The indices view must NOT declare one
            # (glTF forbids byteStride on an ELEMENT_ARRAY_BUFFER view).
            view["byteStride"] = stride
        self.views.append(view)
        return len(self.views) - 1


def build() -> bytes:
    positions, normals, indices = [], [], []
    for normal, corners in CUBE_FACES:
        base = len(positions) // 3
        for corner in corners:
            positions.extend(corner)
            normals.extend(normal)
        indices.extend([base, base + 1, base + 2, base, base + 2, base + 3])

    blob = Blob()
    accessors: list = []
    mesh_views = [
        # target 34962 = ARRAY_BUFFER (vertex data), 34963 = ELEMENT_ARRAY_BUFFER.
        # stride 12 = one tightly-packed VEC3 float, declared explicitly; see Blob.add.
        blob.add(struct.pack("<%df" % len(positions), *positions), 34962, 12),
        blob.add(struct.pack("<%df" % len(normals), *normals), 34962, 12),
        blob.add(struct.pack("<%dH" % len(indices), *indices), 34963),
    ]
    accessors.extend([
        {"bufferView": mesh_views[0], "componentType": 5126, "count": len(positions) // 3, "type": "VEC3",
         "min": [-0.5, -0.5, -0.5], "max": [0.5, 0.5, 0.5]},
        {"bufferView": mesh_views[1], "componentType": 5126, "count": len(normals) // 3, "type": "VEC3"},
        {"bufferView": mesh_views[2], "componentType": 5123, "count": len(indices), "type": "SCALAR"},
    ])

    animations = []
    for clip in CLIPS:
        times = clip["times"]
        input_view = blob.add(struct.pack("<%df" % len(times), *times), 0)
        accessors.append({"bufferView": input_view, "componentType": 5126, "count": len(times), "type": "SCALAR",
                          "min": [min(times)], "max": [max(times)]})
        input_accessor = len(accessors) - 1

        channels = []
        samplers = []
        targets = list(clip["rot_x"].items())
        if "root_rot_x" in clip:
            targets.append((0, clip["root_rot_x"]))
        for node, degrees in targets:
            assert len(degrees) == len(times), "clip %s: %d keys for %d times" % (clip["name"], len(degrees), len(times))
            quats = []
            for degree in degrees:
                quats.extend(_quat_euler((degree, 0.0, 0.0)))
            output_view = blob.add(struct.pack("<%df" % len(quats), *quats), 0)
            accessors.append({"bufferView": output_view, "componentType": 5126, "count": len(times), "type": "VEC4"})
            samplers.append({"input": input_accessor, "output": len(accessors) - 1, "interpolation": "LINEAR"})
            channels.append({"sampler": len(samplers) - 1, "target": {"node": node, "path": "rotation"}})
        animations.append({"name": clip["name"], "samplers": samplers, "channels": channels})

    doc = {
        "asset": {"version": "2.0", "generator": "gen_placeholder_glb.py"},
        "scene": 0,
        "scenes": [{"nodes": [0]}],
        "nodes": NODES,
        "meshes": [{"name": "Part", "primitives": [{"attributes": {"POSITION": 0, "NORMAL": 1}, "indices": 2,
                                                     "mode": 4}]}],
        "buffers": [{"byteLength": len(blob.data)}],
        "bufferViews": blob.views,
        "accessors": accessors,
        "animations": animations,
    }
    return _glb(doc, blob)


def _glb(doc: dict, blob: Blob) -> bytes:
    """`doc` and `blob` packed as one binary glTF."""
    js = _pad(json.dumps(doc, separators=(",", ":")).encode(), b" ")
    bn = _pad(bytes(blob.data), b"\x00")
    total = 12 + 8 + len(js) + 8 + len(bn)
    return (struct.pack("<4sII", b"glTF", 2, total)
            + struct.pack("<I4s", len(js), b"JSON") + js
            + struct.pack("<I4s", len(bn), b"BIN\x00") + bn)


def _pad(b: bytes, fill: bytes) -> bytes:
    return b + fill * ((4 - len(b) % 4) % 4)


# ---------------------------------------------------------------------------
# The player rig placeholder: `assets/models/player_rig.glb.raw`
# ---------------------------------------------------------------------------
# The public stand-in for the private player rig (asset roadmap Phase A2). It carries
# the same contract as the art: a real glTF skin whose joints are the fabric
# HumanoidSkeleton bones (names and parents, read from the generated .tres so the two
# cannot drift), one skinned mesh of boxes each bound rigidly to one joint, and the
# seven clips as joint rotations. Code that reads bones works on it as on the art.
#
# Joint positions are where a body bends (glTF axes: +Y up, facing -Z, the figure's
# left at -X): `Leg_*` at the hip, `Shin_*` at the knee, `Forearm_*` at the elbow. They
# are not the fabric `restPose` offsets, which put `Leg_*` at the knee and `Shin_*` at
# the ankle; the private rig must use the same positions (and carry the `Shin_*` knees).
#
# Rest orientations match the private rig too (Blender's convention: a bone's +Y points
# at its child, so `Leg_*` rests turned 180 degrees about X and `Arm_*` hang down). With
# identity rests the bone-local axes would differ from the art's, and a bone attachment
# offset, IK target or procedural pose tuned on a public clone would land wrong once
# assets-prod is mounted.

SKELETON_TRES = Path(__file__).resolve().parent.parent / "godot" / "skeletons" / "humanoidskeleton.tres"
PLAYER_OUT = OUT.parent / "player_rig.glb.raw"

JOINTS = {
    "Root": (0.0, 0.0, 0.0),
    "Hips": (0.0, 0.95, 0.0),
    "Spine": (0.0, 1.08, 0.0),
    "Chest": (0.0, 1.25, 0.0),
    "Neck": (0.0, 1.50, 0.0),
    "Head": (0.0, 1.58, 0.0),
    "Shoulder_L": (-0.04, 1.44, 0.0),
    "Arm_L": (-0.20, 1.44, 0.0),
    "Forearm_L": (-0.23, 1.16, 0.0),
    "Hand_L": (-0.25, 0.90, 0.0),
    "Shoulder_R": (0.04, 1.44, 0.0),
    "Arm_R": (0.20, 1.44, 0.0),
    "Forearm_R": (0.23, 1.16, 0.0),
    "Hand_R": (0.25, 0.90, 0.0),
    "Leg_L": (-0.10, 0.92, 0.0),
    "Shin_L": (-0.10, 0.50, 0.0),
    "Foot_L": (-0.10, 0.09, 0.0),
    "Leg_R": (0.10, 0.92, 0.0),
    "Shin_R": (0.10, 0.50, 0.0),
    "Foot_R": (0.10, 0.09, 0.0),
}

# Local rest rotation (glTF x, y, z, w) per joint, relative to its parent; identity
# when absent. Copied from the private rig's joints, rounded. `Shin_*` (the knee) rests
# in line with its thigh, so it needs none.
REST = {
    "Shoulder_L": (-0.5, 0.5, 0.5, 0.5),
    "Arm_L": (-0.4972, 0.4972, -0.4467, 0.5533),
    "Forearm_L": (-0.0014, 0.015, -0.0149, 0.9998),
    "Hand_L": (0.0006, -0.0069, 0.0069, 1.0),
    "Shoulder_R": (-0.5, -0.5, -0.5, 0.5),
    "Arm_R": (-0.4972, -0.4972, 0.4467, 0.5533),
    "Forearm_R": (-0.0014, -0.015, 0.0149, 0.9998),
    "Hand_R": (0.0006, 0.0069, -0.0069, 1.0),
    "Leg_L": (1.0, 0.0, 0.0, 0.0),
    "Foot_L": (0.5473, 0.0, 0.0, 0.8369),
    "Leg_R": (1.0, 0.0, 0.0, 0.0),
    "Foot_R": (0.5473, 0.0, 0.0, 0.8369),
}

# (joint, centre, size): one box per body part, in the figure's rest space.
PARTS = [
    ("Hips", (0.0, 0.92, 0.0), (0.32, 0.16, 0.20)),
    ("Spine", (0.0, 1.15, 0.0), (0.30, 0.20, 0.20)),
    ("Chest", (0.0, 1.37, 0.0), (0.40, 0.26, 0.24)),
    ("Neck", (0.0, 1.53, 0.0), (0.10, 0.08, 0.10)),
    ("Head", (0.0, 1.68, 0.0), (0.22, 0.22, 0.24)),
]
for _side, _sx in (("L", -1.0), ("R", 1.0)):
    PARTS += [
        ("Arm_" + _side, (_sx * 0.215, 1.30, 0.0), (0.10, 0.30, 0.11)),
        ("Forearm_" + _side, (_sx * 0.24, 1.03, 0.0), (0.08, 0.26, 0.09)),
        ("Hand_" + _side, (_sx * 0.255, 0.845, 0.0), (0.06, 0.11, 0.09)),
        ("Leg_" + _side, (_sx * 0.10, 0.71, 0.0), (0.14, 0.44, 0.15)),
        ("Shin_" + _side, (_sx * 0.10, 0.29, 0.0), (0.12, 0.42, 0.13)),
        ("Foot_" + _side, (_sx * 0.10, 0.04, -0.05), (0.11, 0.08, 0.23)),
    ]

# Clips as {joint: [(x, y, z) degrees per key]}, rotations about the figure's axes
# applied at the joint on top of its rest (`build_player_rig` turns them into local
# joint rotations, so they read the same whatever the rests are). A hanging limb swings forward (-Z) with +X; an
# upright bone leans back with +X; an arm lifts sideways with -Z (left) / +Z (right).
# The moves themselves are in `motion_clips.py` and baked by `clip_motion.py` (Phase 406); the gestures below are in the
# older form, whole poses at shared key times, and go through the same baking.


def fabric_bones(tres: Path = SKELETON_TRES) -> list:
    """[(name, parent)] of a fabric skeleton (default HumanoidSkeleton), in order (parents first)."""
    text = tres.read_text(encoding="utf-8")
    match = re.search(r"^bones = ", text, re.M)
    if not match:
        raise SystemExit(f"{tres}: no `bones = [...]` property")
    # raw_decode reads the one JSON array that starts there, however it is wrapped.
    bones, _ = json.JSONDecoder().raw_decode(text, match.end())
    return [(b["name"], b["parent"]) for b in bones]


def _quat_conj(q: list) -> list:
    """The inverse of unit quaternion `q`."""
    return [-q[0], -q[1], -q[2], q[3]]


def _quat_rotate(q: list, v: tuple) -> list:
    """`v` rotated by unit quaternion `q`."""
    return _quat_mul(_quat_mul(q, [v[0], v[1], v[2], 0.0]), _quat_conj(q))[:3]


def _norm(q: tuple) -> list:
    length = math.sqrt(sum(c * c for c in q))
    return [c / length for c in q]


def _flatten(parts: list) -> tuple:
    """(positions, normals, 16-bit colours, indices) of `chibi_shapes` parts as flat glTF arrays."""
    positions, normals, colors, indices = [], [], [], []
    for part in parts:
        base = len(positions) // 3
        for p, n, c in zip(part["pos"], part["normal"], part["color"]):
            positions.extend(round(v, 6) for v in p)
            normals.extend(round(v, 6) for v in n)
            colors.extend(round(min(max(v, 0.0), 1.0) * 65535) for v in c)
        indices.extend(base + i for t in part["tris"] for i in t)
    return positions, normals, colors, indices


def build_skinned_rig(tres: Path, skin_name: str, joint_pos: dict, rest_rot: dict, parts: list, clips: list,
                      root_name: str = "PlayerRig", anchors: dict = None, strides: dict = None) -> bytes:
    """A skinned box rig for one fabric skeleton: joints, rests, boxes and clips as the player rig's tables. `strides`
    ({clip: metres of ground a cycle covers}) go into the clips' glTF extras, where `RigTree` reads them."""
    bones = fabric_bones(tres)
    names = [n for n, _ in bones]
    if sorted(names) != sorted(joint_pos):
        raise SystemExit(f"JOINTS {sorted(joint_pos)} do not match the fabric bones {sorted(names)}")
    index = {n: i for i, n in enumerate(names)}

    # Nodes: 0 the scene root, 1 the skinned mesh, then one per joint in fabric order.
    # A joint's translation and rotation are relative to its parent joint (Root's to the
    # scene root), so the translation is the offset expressed in the parent's rest axes.
    # `world` is each joint's rest rotation in figure space (fabric order is parents first).
    nodes = [{"name": root_name, "children": [1, 2 + index["Root"]]}, {"name": "Body", "mesh": 0, "skin": 0}]
    rest = {n: _norm(rest_rot.get(n, (0.0, 0.0, 0.0, 1.0))) for n in names}
    world: dict = {}
    for name, parent in bones:
        x, y, z = joint_pos[name]
        px, py, pz = joint_pos[parent] if parent else (0.0, 0.0, 0.0)
        pw = world[parent] if parent else [0.0, 0.0, 0.0, 1.0]
        world[name] = _quat_mul(pw, rest[name])
        local = _quat_rotate(_quat_conj(pw), (x - px, y - py, z - pz))
        node = {"name": name, "translation": [round(c, 6) for c in local]}
        if name in rest_rot:
            node["rotation"] = rest[name]
        children = [2 + i for i, (_, p) in enumerate(bones) if p == name]
        if children:
            node["children"] = children
        nodes.append(node)

    positions, normals, joints, weights, indices, colors = [], [], [], [], [], []
    if parts and isinstance(parts[0], dict):   # Phase 405: rounded parts with colours and blended weights
        positions, normals, colors, indices = _flatten(parts)
        for part in parts:
            for share in part["weights"]:
                rows = sorted(share.items(), key=lambda kv: -kv[1])[:4]
                total = sum(w for _, w in rows)
                joints.extend([index[j] for j, _ in rows] + [0] * (4 - len(rows)))
                weights.extend([round(w / total, 5) for _, w in rows] + [0.0] * (4 - len(rows)))
        parts = []
    for joint, centre, size in parts:
        for normal, corners in CUBE_FACES:
            base = len(positions) // 3
            for corner in corners:
                positions.extend(c + s * k for c, s, k in zip(centre, size, corner))
                normals.extend(normal)
                joints.extend([index[joint], 0, 0, 0])
                weights.extend([1.0, 0.0, 0.0, 0.0])
            indices.extend([base, base + 1, base + 2, base, base + 2, base + 3])
    xs, ys, zs = positions[0::3], positions[1::3], positions[2::3]

    blob = Blob()
    accessors: list = []

    def add(payload: bytes, target: int, stride: int, **accessor) -> int:
        accessor["bufferView"] = blob.add(payload, target, stride)
        accessors.append(accessor)
        return len(accessors) - 1

    count = len(positions) // 3
    attributes = {
        "POSITION": add(struct.pack("<%df" % len(positions), *positions), 34962, 12, componentType=5126,
                        count=count, type="VEC3", min=[min(xs), min(ys), min(zs)], max=[max(xs), max(ys), max(zs)]),
        "NORMAL": add(struct.pack("<%df" % len(normals), *normals), 34962, 12, componentType=5126,
                      count=count, type="VEC3"),
        # 5121 = UNSIGNED_BYTE: 18 joints fit, and Godot reads byte joints.
        "JOINTS_0": add(struct.pack("<%dB" % len(joints), *joints), 34962, 4, componentType=5121,
                        count=count, type="VEC4"),
        "WEIGHTS_0": add(struct.pack("<%df" % len(weights), *weights), 34962, 16, componentType=5126,
                         count=count, type="VEC4"),
    }
    if colors:
        attributes["COLOR_0"] = add(struct.pack("<%dH" % len(colors), *colors), 34962, 8, componentType=5123,
                                    count=count, type="VEC4", normalized=True)
    index_accessor = add(struct.pack("<%dH" % len(indices), *indices), 34963, 0, componentType=5123,
                         count=len(indices), type="SCALAR")
    # A joint's inverse bind matrix undoes its rest in figure space: rotation R^T, translation
    # -R^T p (column-major, translation in the last column). R^T's columns are R's rows,
    # i.e. the figure axes seen in the joint's frame.
    ibm = []
    for name in names:
        inv = _quat_conj(world[name])
        cols = [_quat_rotate(inv, axis) for axis in ((1, 0, 0), (0, 1, 0), (0, 0, 1))]
        t = _quat_rotate(inv, joint_pos[name])
        ibm.extend([*cols[0], 0.0, *cols[1], 0.0, *cols[2], 0.0, -t[0], -t[1], -t[2], 1.0])
    ibm_accessor = add(struct.pack("<%df" % len(ibm), *ibm), 0, 0, componentType=5126,
                       count=len(names), type="MAT4")

    animations = []
    for clip, times, channels_by_joint in clips:
        input_accessor = add(struct.pack("<%df" % len(times), *times), 0, 0, componentType=5126,
                             count=len(times), type="SCALAR", min=[min(times)], max=[max(times)])
        samplers, channels = [], []
        for joint, keys in channels_by_joint.items():
            assert len(keys) == len(times), "clip %s: %d keys for %d times on %s" % (clip, len(keys), len(times), joint)
            # A figure-space turn D at the joint, on top of its rest: P^-1 D P R, with P the
            # parent's rest in figure space and R the joint's local rest.
            if joint.endswith(":t"):
                # A translation channel ("Root:t"): metres added to the joint's rest offset.
                name = joint[:-2]
                base = nodes[2 + index[name]]["translation"]
                offsets = [c for key in keys for c in (round(base[i] + key[i], 6) for i in range(3))]
                output = add(struct.pack("<%df" % len(offsets), *offsets), 0, 0, componentType=5126,
                             count=len(times), type="VEC3")
                samplers.append({"input": input_accessor, "output": output, "interpolation": "LINEAR"})
                channels.append({"sampler": len(samplers) - 1,
                                 "target": {"node": 2 + index[name], "path": "translation"}})
                continue
            pw = world[bones[index[joint]][1]] if bones[index[joint]][1] else [0.0, 0.0, 0.0, 1.0]
            quats = [c for key in keys
                     for c in _quat_mul(_quat_mul(_quat_conj(pw), _quat_mul(clip_motion.turn_of(key), pw)), rest[joint])]
            output = add(struct.pack("<%df" % len(quats), *quats), 0, 0, componentType=5126,
                         count=len(times), type="VEC4")
            samplers.append({"input": input_accessor, "output": output, "interpolation": "LINEAR"})
            channels.append({"sampler": len(samplers) - 1, "target": {"node": 2 + index[joint], "path": "rotation"}})
        animations.append({"name": clip, "samplers": samplers, "channels": channels})
        if clip in (strides or {}):
            animations[-1]["extras"] = {"stride_m": strides[clip]}

    # Empty marker nodes under a joint ({joint: (name, local position)}), e.g. a head's `hair_anchor`.
    for joint, (marker, pos) in (anchors or {}).items():
        nodes[2 + index[joint]].setdefault("children", []).append(len(nodes))
        nodes.append({"name": marker, "translation": list(pos)})

    doc = {
        "asset": {"version": "2.0", "generator": "gen_placeholder_glb.py"},
        "scene": 0,
        "scenes": [{"nodes": [0]}],
        "nodes": nodes,
        "meshes": [{"name": "Body", "primitives": [{"attributes": attributes, "indices": index_accessor, "mode": 4}]}],
        "skins": [{"name": skin_name, "joints": [2 + i for i in range(len(names))],
                   "skeleton": 2 + index["Root"], "inverseBindMatrices": ibm_accessor}],
        "buffers": [{"byteLength": len(blob.data)}],
        "bufferViews": blob.views,
        "accessors": accessors,
    }
    if animations:  # glTF forbids an empty array
        doc["animations"] = animations
    return _glb(doc, blob)


def _outline(parts: list) -> list:
    """[(point, {joint: weight})] of a rig's parts, boxes or shapes: what must not sink into the ground."""
    if parts and isinstance(parts[0], dict):
        return [(p, share) for part in parts for p, share in zip(part["pos"], part["weights"])]
    corners = [(x, y, z) for x in (-0.5, 0.5) for y in (-0.5, 0.5) for z in (-0.5, 0.5)]
    return [(tuple(c + s * k for c, s, k in zip(centre, size, corner)), {joint: 1.0}) for joint, centre, size in parts for corner in corners]


def _baked(moves: dict, tres: Path, joints: dict, points: list) -> list:
    """The clips of `moves` ({name: a function returning its curves}) on one body."""
    body = clip_motion.Body(joints, fabric_bones(tres))
    out = []
    for name, move in moves.items():
        ground = None if name == "fall" else (lambda *a: _on_ground(body, points, *a))
        out.append(clip_motion.bake(name, move(), body, ground))
    return out


def _strides(moves: dict, tres: Path, joints: dict) -> dict:
    """{clip: metres of ground a cycle covers} of the gaits among `moves`, on one body."""
    body = clip_motion.Body(joints, fabric_bones(tres))
    metres = {name: clip_motion.stride_metres(moves[name](), body) for name in ("walk", "run")}
    return {name: m for name, m in metres.items() if m > 0.0}


def _lowest(body, points: list, channels: dict, k: int) -> float:
    """Height of the lowest of `points` ([(point, {joint: weight})]) in key `k` of a clip's channels."""
    turn, at = body.pose({j: q[k] for j, q in channels.items() if not j.endswith(":t")}, {j[:-2]: v[k] for j, v in channels.items() if j.endswith(":t")})
    rows = {}   # height of a point carried by a joint, as (a, b, c, d): a x + b y + c z + d
    for j in turn:
        up = clip_motion.rotate(clip_motion.conj(turn[j]), (0.0, 1.0, 0.0))
        rows[j] = (*up, at[j][1] - sum(u * c for u, c in zip(up, body.joints[j])))
    return min(sum(w * (rows[j][0] * p[0] + rows[j][1] * p[1] + rows[j][2] * p[2] + rows[j][3]) for j, w in share.items()) for p, share in points)


def _on_ground(body, points: list, times: list, channels: dict, rest: bool, hops: list) -> None:
    """Move "Root:t" at every sample so the lowest of `points` is not under y = 0, or (`rest`) is on it plus the hop."""
    if not any(j.startswith(("Leg", "Shin", "Foot", "Root")) for j in channels):
        return
    moves = channels.get("Root:t", [(0.0, 0.0, 0.0)] * len(times))
    lifted = []
    for k, (x, y, z) in enumerate(moves):
        low = _lowest(body, points, channels, k)
        lifted.append((x, y - low + hops[k] if rest else y + max(0.0, -low), z))
    if max(abs(a[1] - b[1]) for a, b in zip(moves, lifted)) > 1e-4:
        channels["Root:t"] = lifted


def player_clips(joints: dict = JOINTS, points: list = None, table: dict = motion_clips.PLAYER) -> list:
    """Every player clip on a body with these joints; `points` is its outline."""
    share = (joints["Leg_L"][1] - joints["Foot_L"][1]) / (JOINTS["Leg_L"][1] - JOINTS["Foot_L"][1])
    moves = dict(table)
    for name, times, channels in GESTURE_CLIPS:   # their drops are metres of the player rig's leg
        channels = {j: [tuple(v * share for v in key) for key in keys] if j.endswith(":t") else keys for j, keys in channels.items()}
        moves[name] = lambda t=times, c=channels, lies=name == "lie_down": {**clip_motion.from_keys(t, c), "rest": lies}
    return _baked(moves, SKELETON_TRES, joints, points or _outline(PARTS))


def build_player_rig() -> bytes:
    return build_skinned_rig(SKELETON_TRES, "HumanoidSkeleton", JOINTS, REST, PARTS, player_clips(),
                              strides=_strides(motion_clips.PLAYER, SKELETON_TRES, JOINTS))


# ---------------------------------------------------------------------------
# The GraywolfPack placeholder: `assets/models/creatures/GraywolfPack.glb.raw`
# ---------------------------------------------------------------------------
# Skinned to the fabric QuadrupedSkeleton (same bone names and parents, read from the
# generated .tres). Like the private wolf it faces -Z (head at -z, tail at +z); the fabric
# restPose offsets put the head at +z, so game code must pick one before attaching creature
# models. Joints rest with identity rotations. Clips: the seven the locomotion tree asks for.

QUAD_TRES = SKELETON_TRES.parent / "quadrupedskeleton.tres"
WOLF_OUT = OUT.parent / "creatures" / "GraywolfPack.glb.raw"

WOLF_JOINTS = {
    "Root": (0.0, 0.0, 0.0),
    "Hips": (0.0, 0.62, 0.30),
    "Spine": (0.0, 0.66, 0.05),
    "Chest": (0.0, 0.68, -0.20),
    "Neck": (0.0, 0.72, -0.40),
    "Head": (0.0, 0.78, -0.55),
    "Leg_FL": (-0.12, 0.55, -0.22),
    "Leg_FR": (0.12, 0.55, -0.22),
    "Leg_BL": (-0.12, 0.55, 0.30),
    "Leg_BR": (0.12, 0.55, 0.30),
    "Tail": (0.0, 0.64, 0.45),
}

WOLF_PARTS = [
    ("Hips", (0.0, 0.62, 0.30), (0.24, 0.26, 0.30)),
    ("Spine", (0.0, 0.66, 0.05), (0.22, 0.26, 0.22)),
    ("Chest", (0.0, 0.66, -0.20), (0.26, 0.30, 0.30)),
    ("Neck", (0.0, 0.74, -0.42), (0.14, 0.18, 0.18)),
    ("Head", (0.0, 0.78, -0.62), (0.16, 0.16, 0.22)),
    ("Tail", (0.0, 0.58, 0.58), (0.07, 0.07, 0.30)),
]
for _name, _x, _z in (("FL", -0.12, -0.22), ("FR", 0.12, -0.22), ("BL", -0.12, 0.30), ("BR", 0.12, 0.30)):
    WOLF_PARTS.append(("Leg_" + _name, (_x, 0.27, _z), (0.09, 0.54, 0.10)))


def wolf_clips() -> list:
    return _baked(motion_clips.WOLF, QUAD_TRES, WOLF_JOINTS, _outline(WOLF_PARTS))


def build_wolf_rig() -> bytes:
    return build_skinned_rig(QUAD_TRES, "QuadrupedSkeleton", WOLF_JOINTS, {}, WOLF_PARTS, wolf_clips(), "WolfRig",
                              strides=_strides(motion_clips.WOLF, QUAD_TRES, WOLF_JOINTS))


# ---------------------------------------------------------------------------
# The rest of the creature roster (phase A7 of project-nihon-assets)
# ---------------------------------------------------------------------------
# The fabric names no skeleton family on a creature entity; these families are assumed:
# Quadruped (the wolf rig, reused) for ForestBoar, SteppeBison, GlimmerFox, VeilStalker and
# RiftWarden, Bird for RidgeHawk and CinderGargoyle, Serpent for VoidSerpent and LavaSlug.
# Every rig carries the seven locomotion clips: idle, walk, run, fall, land, attack, death.

CREATURES_DIR = OUT.parent / "creatures"
QUADRUPED_CREATURES = ["ForestBoar", "SteppeBison", "GlimmerFox", "VeilStalker", "RiftWarden"]
BIRD_CREATURES = ["RidgeHawk", "CinderGargoyle"]
SERPENT_CREATURES = ["VoidSerpent", "LavaSlug"]

BIRD_TRES = SKELETON_TRES.parent / "birdskeleton.tres"
SERPENT_TRES = SKELETON_TRES.parent / "serpentskeleton.tres"

# Bird faces -Z like the wolf; wings spread along X.
BIRD_JOINTS = {
    "Root": (0.0, 0.0, 0.0),
    "Spine": (0.0, 0.50, 0.0),
    "Neck": (0.0, 0.62, -0.18),
    "Head": (0.0, 0.70, -0.30),
    "Wing_L": (-0.12, 0.58, -0.02),
    "Wing_R": (0.12, 0.58, -0.02),
    "Leg_L": (-0.07, 0.38, 0.04),
    "Leg_R": (0.07, 0.38, 0.04),
}

BIRD_PARTS = [
    ("Spine", (0.0, 0.50, 0.04), (0.20, 0.20, 0.38)),
    ("Neck", (0.0, 0.64, -0.20), (0.08, 0.14, 0.08)),
    ("Head", (0.0, 0.72, -0.32), (0.12, 0.12, 0.14)),
    ("Wing_L", (-0.34, 0.58, 0.0), (0.44, 0.04, 0.26)),
    ("Wing_R", (0.34, 0.58, 0.0), (0.44, 0.04, 0.26)),
    ("Leg_L", (-0.07, 0.19, 0.04), (0.05, 0.38, 0.05)),
    ("Leg_R", (0.07, 0.19, 0.04), (0.05, 0.38, 0.05)),
]


def bird_clips() -> list:
    return _baked(motion_clips.BIRD, BIRD_TRES, BIRD_JOINTS, _outline(BIRD_PARTS))


# Serpent lies along Z, head at -z, each spine segment a box.
SERPENT_JOINTS = {
    "Root": (0.0, 0.0, 0.0),
    "Spine_1": (0.0, 0.15, 0.50),
    "Spine_2": (0.0, 0.15, 0.10),
    "Spine_3": (0.0, 0.15, -0.30),
    "Neck": (0.0, 0.20, -0.65),
    "Head": (0.0, 0.25, -0.85),
}

SERPENT_PARTS = [
    ("Spine_1", (0.0, 0.15, 0.30), (0.26, 0.26, 0.42)),
    ("Spine_2", (0.0, 0.15, -0.10), (0.24, 0.24, 0.42)),
    ("Spine_3", (0.0, 0.15, -0.48), (0.20, 0.20, 0.36)),
    ("Neck", (0.0, 0.22, -0.75), (0.14, 0.16, 0.20)),
    ("Head", (0.0, 0.26, -0.95), (0.16, 0.14, 0.22)),
]


def serpent_clips() -> list:
    return _baked(motion_clips.SERPENT, SERPENT_TRES, SERPENT_JOINTS, _outline(SERPENT_PARTS))


def creature_rigs() -> dict:
    """{GLB path: bytes} for the roster beyond GraywolfPack."""
    quad = build_wolf_rig()
    bird = build_skinned_rig(BIRD_TRES, "BirdSkeleton", BIRD_JOINTS, {}, BIRD_PARTS, bird_clips(), "BirdRig",
                              strides=_strides(motion_clips.BIRD, BIRD_TRES, BIRD_JOINTS))
    serpent = build_skinned_rig(SERPENT_TRES, "SerpentSkeleton", SERPENT_JOINTS, {}, SERPENT_PARTS, serpent_clips(), "SerpentRig")
    rigs = {}
    for names, data in ((QUADRUPED_CREATURES, quad), (BIRD_CREATURES, bird), (SERPENT_CREATURES, serpent)):
        for name in names:
            rigs[CREATURES_DIR / f"{name}.glb.raw"] = data
    return rigs


# Issue #1019 — `<rig>_lod1` to `_lod3`: the public keys of the production LOD meshes. The LOD0 boxes on the same
# skeleton, without clips: the mesh is swapped on the playing skeleton. Listed under `meshes` only, never `animations`.
LOD_LEVELS = (1, 2, 3)


def lod_rigs() -> dict:
    """{GLB path: bytes} for the LOD1 to LOD3 meshes of the player rig and every creature."""
    quad = build_skinned_rig(QUAD_TRES, "QuadrupedSkeleton", WOLF_JOINTS, {}, WOLF_PARTS, [], "WolfRig")
    bird = build_skinned_rig(BIRD_TRES, "BirdSkeleton", BIRD_JOINTS, {}, BIRD_PARTS, [], "BirdRig")
    serpent = build_skinned_rig(SERPENT_TRES, "SerpentSkeleton", SERPENT_JOINTS, {}, SERPENT_PARTS, [], "SerpentRig")
    rigs = {PLAYER_OUT: build_skinned_rig(SKELETON_TRES, "HumanoidSkeleton", JOINTS, REST, PARTS, []), WOLF_OUT: quad}
    for names, data in ((QUADRUPED_CREATURES, quad), (BIRD_CREATURES, bird), (SERPENT_CREATURES, serpent)):
        rigs.update({CREATURES_DIR / f"{name}.glb.raw": data for name in names})
    return {path.with_name(path.name.replace(".glb.raw", f"_lod{n}.glb.raw")): data
            for path, data in rigs.items() for n in LOD_LEVELS}


# Phase 159 — one clip per fabric Gesture (`fabric/gameplay/gestures.js`), on the player rig only. Poses
# (sit, sit_ground, lie_down, kneel) end in the held position and the runtime holds the last key; the
# one-shots return to locomotion. Joint angles are degrees; "Root:t" is metres. The thigh swings forward
# with +X and the knee bends with -X (as in `land`), the raised arm is +X forward / +-Z out to the side.
def _both(left, right=None):
    return {"Leg_L": left, "Leg_R": right or left}


GESTURE_CLIPS = [
    ("sit", [0.0, 0.4, 0.8], {
        "Root:t": [(0, 0, 0), (0, -0.25, 0), (0, -0.5, 0)],
        **_both([(0, 0, 0), (55, 0, 0), (90, 0, 0)]),
        "Shin_L": [(0, 0, 0), (-55, 0, 0), (-90, 0, 0)], "Shin_R": [(0, 0, 0), (-55, 0, 0), (-90, 0, 0)],
        "Arm_L": [(0, 0, 0), (20, 0, 0), (35, 0, 0)], "Arm_R": [(0, 0, 0), (20, 0, 0), (35, 0, 0)],
        "Forearm_L": [(0, 0, 0), (30, 0, 0), (60, 0, 0)], "Forearm_R": [(0, 0, 0), (30, 0, 0), (60, 0, 0)]}),
    ("sit_ground", [0.0, 0.5, 1.0], {
        "Root:t": [(0, 0, 0), (0, -0.45, 0), (0, -0.82, 0)],
        **_both([(0, 0, 0), (50, 0, 0), (88, 0, 0)]),
        "Shin_L": [(0, 0, 0), (-20, 0, 0), (-8, 0, 0)], "Shin_R": [(0, 0, 0), (-20, 0, 0), (-8, 0, 0)],
        "Spine": [(0, 0, 0), (5, 0, 0), (10, 0, 0)],
        "Arm_L": [(0, 0, 0), (15, 0, 0), (25, 0, 0)], "Arm_R": [(0, 0, 0), (15, 0, 0), (25, 0, 0)]}),
    ("lie_down", [0.0, 0.6, 1.4], {
        "Root": [(0, 0, 0), (-35, 0, 0), (-88, 0, 0)],
        "Root:t": [(0, 0, 0), (0, 0.02, 0), (0, 0.045, 0)],
        "Arm_L": [(0, 0, 0), (0, 0, -10), (0, 0, -15)], "Arm_R": [(0, 0, 0), (0, 0, 10), (0, 0, 15)]}),
    ("wave", [0.0, 0.3, 0.55, 0.8, 1.05, 1.3, 1.6], {
        "Arm_R": [(0, 0, 0), (0, 0, 150), (0, 0, 150), (0, 0, 150), (0, 0, 150), (0, 0, 150), (0, 0, 0)],
        "Forearm_R": [(0, 0, 0), (-10, 0, 0), (-40, 0, 0), (10, 0, 0), (-40, 0, 0), (10, 0, 0), (0, 0, 0)],
        "Head": [(0, 0, 0), (0, 10, 0), (0, 10, 0), (0, 10, 0), (0, 10, 0), (0, 10, 0), (0, 0, 0)]}),
    ("point", [0.0, 0.3, 1.0, 1.4], {
        "Arm_R": [(0, 0, 0), (85, 0, 0), (85, 0, 0), (0, 0, 0)],
        "Chest": [(0, 0, 0), (0, -12, 0), (0, -12, 0), (0, 0, 0)],
        "Head": [(0, 0, 0), (0, -15, 0), (0, -15, 0), (0, 0, 0)]}),
    ("bow", [0.0, 0.5, 1.1, 1.6], {
        "Spine": [(0, 0, 0), (-35, 0, 0), (-35, 0, 0), (0, 0, 0)],
        "Chest": [(0, 0, 0), (-20, 0, 0), (-20, 0, 0), (0, 0, 0)],
        "Head": [(0, 0, 0), (-15, 0, 0), (-15, 0, 0), (0, 0, 0)],
        "Arm_L": [(0, 0, 0), (10, 0, 0), (10, 0, 0), (0, 0, 0)], "Arm_R": [(0, 0, 0), (10, 0, 0), (10, 0, 0), (0, 0, 0)]}),
    ("cheer", [0.0, 0.3, 0.6, 0.9, 1.2, 1.5], {
        "Arm_L": [(0, 0, 0), (0, 0, -160), (0, 0, -150), (0, 0, -160), (0, 0, -150), (0, 0, 0)],
        "Arm_R": [(0, 0, 0), (0, 0, 160), (0, 0, 150), (0, 0, 160), (0, 0, 150), (0, 0, 0)],
        "Spine": [(0, 0, 0), (-8, 0, 0), (-4, 0, 0), (-8, 0, 0), (-4, 0, 0), (0, 0, 0)],
        "Root:t": [(0, 0, 0), (0, 0.05, 0), (0, 0, 0), (0, 0.05, 0), (0, 0, 0), (0, 0, 0)]}),
    ("shrug", [0.0, 0.3, 0.9, 1.2], {
        "Shoulder_L": [(0, 0, 0), (0, 0, 15), (0, 0, 15), (0, 0, 0)], "Shoulder_R": [(0, 0, 0), (0, 0, -15), (0, 0, -15), (0, 0, 0)],
        "Forearm_L": [(0, 0, 0), (45, 0, 0), (45, 0, 0), (0, 0, 0)], "Forearm_R": [(0, 0, 0), (45, 0, 0), (45, 0, 0), (0, 0, 0)],
        "Head": [(0, 0, 0), (0, 0, 12), (0, 0, 12), (0, 0, 0)]}),
    ("clap", [0.0, 0.25, 0.45, 0.65, 0.85, 1.05], {
        "Arm_L": [(0, 0, 0), (70, 0, 20), (70, 0, 5), (70, 0, 20), (70, 0, 5), (0, 0, 0)],
        "Arm_R": [(0, 0, 0), (70, 0, -20), (70, 0, -5), (70, 0, -20), (70, 0, -5), (0, 0, 0)],
        "Forearm_L": [(0, 0, 0), (50, 0, 0), (50, 0, 0), (50, 0, 0), (50, 0, 0), (0, 0, 0)],
        "Forearm_R": [(0, 0, 0), (50, 0, 0), (50, 0, 0), (50, 0, 0), (50, 0, 0), (0, 0, 0)]}),
    ("kneel", [0.0, 0.4, 0.9], {
        "Root:t": [(0, 0, 0), (0, -0.25, 0), (0, -0.48, 0)],
        "Leg_L": [(0, 0, 0), (40, 0, 0), (80, 0, 0)], "Leg_R": [(0, 0, 0), (-5, 0, 0), (-10, 0, 0)],
        "Shin_L": [(0, 0, 0), (-40, 0, 0), (-80, 0, 0)], "Shin_R": [(0, 0, 0), (-90, 0, 0), (-150, 0, 0)],
        "Head": [(0, 0, 0), (-10, 0, 0), (-20, 0, 0)]}),
]

# ---------------------------------------------------------------------------
# Phase 180 — character creation: chibi bodies, heads and hair
# ---------------------------------------------------------------------------
# `models/characters/bodies/<body>.glb.raw`: the two gender bodies of the creation presets
# (fabric/gameplay/characters/appearances.js), skinned to HumanoidSkeleton with every player clip, like
# player_rig, and `<body>_lod1` to `_lod3` without clips. The head is modelled at
# 0.40 m and drawn scaled to the fabric head ratio (Phase 379). `models/characters/heads/<head>.glb.raw`: the head alone, origin at the Head joint.
# `models/characters/eyes/<eyes>_<head>.glb.raw`: the eyes and brows of one eye style on one head (Phase 405), same origin.
# `models/characters/hair/<hair>.glb.raw`: one static mesh per hair style of
# fabric/gameplay/characters/creation.js, origin at the Head joint, drawn from the style's `shape`.
# `models/characters/beards/<beard>.glb.raw`: the same for the beards of appearances.js. Phase 405: the shapes
# themselves are in `tools/chibi_shapes.py`, by the rules of docs/art/character-style.md.
CHAR_DIR = OUT.parent / "characters"
CREATION_JS = Path(__file__).resolve().parent.parent / "fabric" / "gameplay" / "characters" / "creation.js"


def read_hair_styles() -> dict:
    """hair id -> shape, from creation.js (`HAIR_STYLES`)."""
    m = re.search(r"const HAIR_STYLES = \{(.*?)^\}", CREATION_JS.read_text(), re.M | re.S)
    if not m:
        raise SystemExit(f"{CREATION_JS}: HAIR_STYLES not found")
    styles = dict(re.findall(r"^\s+(\w+):\s*\{[^}]*shape:\s*'(\w+)'", m.group(1), re.M))
    missing = sorted({sh for sh in styles.values() if sh not in chibi_shapes.HAIR})
    if missing:
        raise SystemExit(f"hair shapes tools/chibi_shapes.py does not build: {missing}")
    return styles


def read_eye_styles() -> dict:
    """eyes id -> shape, from creation.js (`EYE_STYLES`)."""
    m = re.search(r"const EYE_STYLES = \{(.*?)^\}", CREATION_JS.read_text(), re.M | re.S)
    if not m:
        raise SystemExit(f"{CREATION_JS}: EYE_STYLES not found")
    styles = dict(re.findall(r"^\s+(\w+):\s*\{[^}]*shape:\s*'(\w+)'", m.group(1), re.M))
    missing = sorted({sh for sh in styles.values() if sh not in chibi_shapes.EYES})
    if missing:
        raise SystemExit(f"eye shapes tools/chibi_shapes.py does not build: {missing}")
    return styles


# Phase 284: the scalp top in head space (the head box spans y 0..0.40 above the Head joint). A head carries a
# `hair_anchor` node here and every hair mesh an `anchor` node at the same point; the builder makes them coincide.
SCALP_TOP = (0.0, 0.40, 0.0)


def build_static(boxes: list, name: str, anchor: tuple = None, anchor_name: str = "") -> bytes:
    """One static mesh of boxes ((centre, size) pairs), on one node named `name`, plus an optional empty node
    `anchor_name` at `anchor`."""
    positions, normals, indices, colors = [], [], [], []
    if boxes and isinstance(boxes[0], dict):   # Phase 405: rounded parts with colours
        positions, normals, colors, indices = _flatten(boxes)
        boxes = []
    for (cx, cy, cz), (sx, sy, sz) in boxes:
        for normal, corners in CUBE_FACES:
            base = len(positions) // 3
            for x, y, z in corners:
                positions.extend([round(cx + x * sx, 6), round(cy + y * sy, 6), round(cz + z * sz, 6)])
                normals.extend(normal)
            indices.extend([base, base + 1, base + 2, base, base + 2, base + 3])
    blob = Blob()
    views = [
        blob.add(struct.pack("<%df" % len(positions), *positions), 34962, 12),
        blob.add(struct.pack("<%df" % len(normals), *normals), 34962, 12),
        blob.add(struct.pack("<%dH" % len(indices), *indices), 34963),
    ]
    xs, ys, zs = positions[0::3], positions[1::3], positions[2::3]
    accessors = [
        {"bufferView": views[0], "componentType": 5126, "count": len(xs), "type": "VEC3",
         "min": [min(xs), min(ys), min(zs)], "max": [max(xs), max(ys), max(zs)]},
        {"bufferView": views[1], "componentType": 5126, "count": len(xs), "type": "VEC3"},
        {"bufferView": views[2], "componentType": 5123, "count": len(indices), "type": "SCALAR"},
    ]
    attributes = {"POSITION": 0, "NORMAL": 1}
    if colors:
        attributes["COLOR_0"] = len(accessors)
        accessors.append({"bufferView": blob.add(struct.pack("<%dH" % len(colors), *colors), 34962, 8), "componentType": 5123,
                          "count": len(xs), "type": "VEC4", "normalized": True})
    doc = {
        "asset": {"version": "2.0", "generator": "gen_placeholder_glb.py"},
        "scene": 0,
        "scenes": [{"nodes": [0] + ([1] if anchor else [])}],
        "nodes": [{"name": name, "mesh": 0}] + (
            [{"name": anchor_name, "translation": list(anchor)}] if anchor else []),
        "meshes": [{"name": name, "primitives": [{"attributes": attributes, "indices": 2, "mode": 4}]}],
        "buffers": [{"byteLength": len(blob.data)}],
        "bufferViews": blob.views,
        "accessors": accessors,
    }
    return _glb(doc, blob)


BEARDS = ("beard_short_02",)


def chibi_clips(body: str, joints: dict) -> list:
    """The player clips on a chibi body: solved for its own legs and arms, and clear of the ground in shoes too."""
    coarse = [part for o in ("", *chibi_shapes.OUTFITS) for part in chibi_shapes.body_parts(body, 2, o)]   # the outline, a fifth of the vertices
    return player_clips(joints, _outline(coarse), motion_clips.PLAYER_SHORT)


def character_parts() -> dict:
    """{GLB path: bytes} for the creation bodies, plain and in each outfit, with their LODs, heads, eye styles, hair styles and beards."""
    out = {}
    anchor = {"Head": ("hair_anchor", SCALP_TOP)}
    for body in chibi_shapes.BUILDS:
        joints = chibi_shapes.body_joints(body)
        parts = chibi_shapes.body_parts(body)
        out[CHAR_DIR / "bodies" / f"{body}.glb.raw"] = build_skinned_rig(
            SKELETON_TRES, "HumanoidSkeleton", joints, REST, parts, chibi_clips(body, joints), "ChibiRig", anchor,
            _strides(motion_clips.PLAYER_SHORT, SKELETON_TRES, joints))
        for level in LOD_LEVELS:
            out[CHAR_DIR / "bodies" / f"{body}_lod{level}.glb.raw"] = build_skinned_rig(
                SKELETON_TRES, "HumanoidSkeleton", joints, REST, chibi_shapes.body_parts(body, level), [], "ChibiRig", anchor)
        # The same body in an outfit, drawn in its place while the clothes are worn (`src/character/outfit.gd`): no clips.
        for outfit in chibi_shapes.OUTFITS:
            for level in (0, *LOD_LEVELS):
                tail = f"_lod{level}" if level else ""
                out[CHAR_DIR / "outfits" / f"{outfit}_{body}{tail}.glb.raw"] = build_skinned_rig(
                    SKELETON_TRES, "HumanoidSkeleton", joints, REST, chibi_shapes.body_parts(body, level, outfit), [], "ChibiRig", anchor)
    for head in chibi_shapes.HEADS:
        out[CHAR_DIR / "heads" / f"{head}.glb.raw"] = build_static(chibi_shapes.head_parts(head), "Head", SCALP_TOP, "hair_anchor")
        for eyes, shape in sorted(read_eye_styles().items()):
            out[CHAR_DIR / "eyes" / f"{eyes}_{head}.glb.raw"] = build_static(chibi_shapes.eye_parts(shape, head), "Eyes")
    for hair, shape in sorted(read_hair_styles().items()):
        out[CHAR_DIR / "hair" / f"{hair}.glb.raw"] = build_static(chibi_shapes.hair_parts(shape), "Hair", SCALP_TOP, "anchor")
    for beard in BEARDS:
        out[CHAR_DIR / "beards" / f"{beard}.glb.raw"] = build_static(chibi_shapes.beard_parts(), "Beard", SCALP_TOP, "anchor")
    return out


CROPS_TRES = Path(__file__).resolve().parent.parent / "godot/world_systems/crops.tres"


def crop_stages() -> dict:
    """Phase 338 - `models/crops/<Crop>_<stage>.glb.raw`: one static mesh of stalk boxes per growth stage of each fabric
    crop, taller and bushier at each stage, with a head only on the ripe one. The stages come from the generated table."""
    text = CROPS_TRES.read_text(encoding="utf-8")
    table = json.loads(re.search(r"^crops = (.*)$", text, re.M).group(1))
    out = {}
    for crop, row in table.items():
        stages = row["stages"]
        for i, stage in enumerate(stages):
            h = 0.12 + 0.68 * i / (len(stages) - 1)
            stalks = ((-0.2, -0.2), (0.2, -0.15), (0.0, 0.2))
            boxes = [((x, h / 2.0, z), (0.05, h, 0.05)) for x, z in stalks[:min(3, i + 1)]]
            if i == len(stages) - 1:
                boxes += [((x, h, z), (0.14, 0.18, 0.14)) for x, z in stalks]
            out[OUT.parent / "crops" / f"{crop}_{stage}.glb.raw"] = build_static(boxes, f"{crop}_{stage}")
    return out


# Phase 378 — what a fully worked body leaves, one per fabric skeleton kind: a static heap of bones in the lying pose of
# Phase 377 (on the right side, feet toward -X, head toward -Z), its lowest face on y = 0.
def _bone_boxes() -> dict:
    ribs = lambda z0, n, step, w, h: [((-w / 2, h / 2 + 0.05, z0 + i * step), (w, 0.03, 0.03)) for i in range(n)] + [
        ((-w, h / 4 + 0.02, z0 + i * step), (0.03, h / 2, 0.03)) for i in range(n)]
    quad = [((0.0, 0.04, -0.02), (0.06, 0.06, 0.82)),                                    # spine
            ((0.03, 0.08, -0.56), (0.13, 0.13, 0.20)), ((0.0, 0.05, -0.70), (0.08, 0.07, 0.12)),   # skull, muzzle
            ((0.0, 0.05, 0.36), (0.18, 0.09, 0.12)), ((0.0, 0.02, 0.56), (0.03, 0.03, 0.26))]      # pelvis, tail
    quad += ribs(-0.24, 5, 0.09, 0.22, 0.18)
    for z in (-0.32, -0.20, 0.30, 0.42):
        quad += [((-0.26, 0.025, z), (0.26, 0.04, 0.04)), ((-0.50, 0.02, z + 0.03), (0.22, 0.03, 0.03))]
    bird = [((0.0, 0.03, 0.04), (0.04, 0.05, 0.34)), ((0.01, 0.05, -0.24), (0.08, 0.08, 0.10)),
            ((0.0, 0.03, -0.34), (0.03, 0.03, 0.10)),
            ((-0.24, 0.02, 0.0), (0.40, 0.025, 0.03)), ((-0.40, 0.015, 0.14), (0.03, 0.02, 0.28)),
            ((0.24, 0.02, 0.0), (0.40, 0.025, 0.03)), ((0.40, 0.015, 0.14), (0.03, 0.02, 0.28))]
    bird += ribs(-0.06, 3, 0.07, 0.10, 0.10)
    serpent = [((0.02, 0.06, -0.92), (0.14, 0.11, 0.20))]
    for i in range(12):
        z = -0.76 + i * 0.12
        serpent += [((0.0, 0.03, z), (0.05, 0.05, 0.09)), ((-0.07, 0.05, z), (0.12, 0.02, 0.02)), ((-0.12, 0.03, z), (0.02, 0.05, 0.02))]
    return {"QuadrupedSkeleton": quad, "BirdSkeleton": bird, "SerpentSkeleton": serpent}


def carcass_bones() -> dict:
    """{GLB path: bytes} for the bones of each creature skeleton kind."""
    out = {}
    for kind, boxes in _bone_boxes().items():
        low = min(c[1] - s[1] / 2 for c, s in boxes)
        out[OUT.parent / "carcass" / f"{kind}.glb.raw"] = build_static([((c[0], c[1] - low, c[2]), s) for c, s in boxes], "Bones")
    return out


LOOP_CLIPS = ("idle", "idle_combat", "walk", "run", "fall")
MIN_PEAK_DEGREES = 10.0
RIGS = lambda: {"player": player_clips(), "wolf": wolf_clips(), "bird": bird_clips(), "serpent": serpent_clips()}


def check_loops() -> list:
    """Problems found in the loop clips of every placeholder rig: a looped clip must end where it
    starts, for every joint, or it hitches at the seam. Empty when all close."""
    problems = []
    for rig, clips in RIGS().items():
        for name, times, joints in clips:
            if name not in LOOP_CLIPS:
                continue
            if len(times) < 2 or times[-1] <= times[0]:
                problems.append(f"{rig}/{name}: key times {times} do not span a cycle")
            for joint, keys in joints.items():
                if len(keys) != len(times):
                    problems.append(f"{rig}/{name}/{joint}: {len(keys)} keys for {len(times)} times")
                elif tuple(keys[0]) != tuple(keys[-1]):
                    problems.append(f"{rig}/{name}/{joint}: last key {keys[-1]} != first {keys[0]}")
    return problems


def check_peaks() -> list:
    """Clips whose largest joint rotation is under MIN_PEAK_DEGREES: present but invisible."""
    problems = []
    for rig, clips in RIGS().items():
        for name, _times, joints in clips:
            peak = max((clip_motion.angle(clip_motion.IDENTITY, key) for joint, keys in joints.items() if not joint.endswith(":t") for key in keys), default=0.0)
            if peak < MIN_PEAK_DEGREES:
                problems.append(f"{rig}/{name}: peak rotation {peak} degrees is under {MIN_PEAK_DEGREES}")
    return problems


MAX_TURN_RATE = 3000.0


def check_rates() -> list:
    """Clips that turn a joint faster than MAX_TURN_RATE (degrees a second, about its parent) between two keys. A blow
    reaches 2600; more is a joint going round the wrong way or a limb solved to the other side, which reads as a jerk."""
    problems = []
    bodies = {body: chibi_clips(body, chibi_shapes.body_joints(body)) for body in chibi_shapes.BUILDS}
    for rig, clips in {**RIGS(), **bodies}.items():
        for name, times, joints in clips:
            for joint, keys in joints.items():
                if joint.endswith(":t"):
                    continue
                rate = max((clip_motion.angle(a, b) / (t1 - t0) for a, b, t0, t1 in zip(keys, keys[1:], times, times[1:])), default=0.0)
                if rate > MAX_TURN_RATE:
                    problems.append(f"{rig}/{name}/{joint}: turns at {rate:.0f} degrees a second, over {MAX_TURN_RATE:.0f}")
    return problems


# Where the lowest corner of a dead body may be, in metres: a bird on its back sinks 5 cm into its feathers on purpose.
REST_BAND = (-0.055, 0.02)


def check_rest() -> list:
    """Death clips that end with the lowest corner of the body (a wing or a rump, not a bone) outside REST_BAND (#1026)."""
    rigs = {"player": (SKELETON_TRES, JOINTS, _outline(PARTS)), "wolf": (QUAD_TRES, WOLF_JOINTS, _outline(WOLF_PARTS)),
            "bird": (BIRD_TRES, BIRD_JOINTS, _outline(BIRD_PARTS)), "serpent": (SERPENT_TRES, SERPENT_JOINTS, _outline(SERPENT_PARTS))}
    problems = []
    for rig, clips in RIGS().items():
        tres, joints, points = rigs[rig]
        body = clip_motion.Body(joints, fabric_bones(tres))
        deaths = [(name, channels) for name, _times, channels in clips if name == "death" or name.startswith("death_")]
        if not deaths:
            problems.append(f"{rig}: no death clip")
        for name, channels in deaths:
            low = _lowest(body, points, channels, -1)
            if not REST_BAND[0] <= low <= REST_BAND[1]:
                problems.append(f"{rig}/{name}: the dead body's lowest corner is at {low:.3f} m, outside {REST_BAND[0]} to {REST_BAND[1]}")
    return problems


if __name__ == "__main__":
    if "--check" in sys.argv:
        found = check_loops() + check_peaks() + check_rates() + check_rest()
        for line in found:
            print(line)
        sys.exit(1 if found else 0)
    outputs = {OUT: build(), PLAYER_OUT: build_player_rig(), WOLF_OUT: build_wolf_rig(), **creature_rigs(), **lod_rigs(), **carcass_bones(), **character_parts(), **crop_stages()}
    for path, data in outputs.items():
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
        print(f"wrote {path} ({path.stat().st_size} bytes)")
