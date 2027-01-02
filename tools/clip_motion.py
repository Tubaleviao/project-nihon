"""Phase 406 — the motion engine of the placeholder clips (`gen_placeholder_glb.py`, tables in `motion_clips.py`).

A clip is a dictionary of sparse curves, one per joint, each with key times of its own:

    {"length": 0.5, "loop": False,
     "turn":  {joint: [(t, (x, y, z)), ...]},          degrees about the figure's axes, on top of the joint's rest
     "root":  [(t, (x, y, z)), ...],                   metres / leg length: +x right, +y up, +z back
     "feet":  {"L": [(t, (forward, side, lift, toe)), ...], "R": ...},   shares of the leg, toe degrees (+ up)
     "grip":  {"tilt": 70, "at": 0.5},                 the left hand holds the shaft in the right one
                                                       ("hold": [(t, share)] when it takes and leaves it)
     "look":  0.85,                                    how much of the torso's turning the head takes back
     "rest":  True}                                    the lowest point of the body stays on the ground (a fall, a gait)

`bake` samples it: curves are monotone cubics, so a move eases out of every extreme and keeps its speed through the
keys between (a blow is fastest where it lands); feet and the off hand are solved by two-bone IK at every sample, so a
planted foot stays planted while the hips move; keys a straight line already covers are dropped. The result is
(name, times, channels) with quaternions, which `build_skinned_rig` writes. Pure Python, no packages."""
import math

FPS = 30
TURN_TOLERANCE = 0.35       # degrees a dropped key may be off
MOVE_TOLERANCE = 0.0008     # metres
IDENTITY = [0.0, 0.0, 0.0, 1.0]
PALM = 0.06                 # wrist to palm, as `HeldItem.PALM`
BALL = 0.30                 # ankle to the ball of the foot, as a share of the leg
HEEL = 0.12                 # and to the back of the heel


def mul(a, b):
    ax, ay, az, aw = a
    bx, by, bz, bw = b
    return [aw * bx + ax * bw + ay * bz - az * by, aw * by - ax * bz + ay * bw + az * bx,
            aw * bz + ax * by - ay * bx + az * bw, aw * bw - ax * bx - ay * by - az * bz]


def conj(q):
    return [-q[0], -q[1], -q[2], q[3]]


def rotate(q, v):
    return mul(mul(q, [v[0], v[1], v[2], 0.0]), conj(q))[:3]


def euler(degrees):
    """X, then Y, then Z, each about the parent's axes."""
    q = IDENTITY
    for axis, d in enumerate(degrees):
        half = math.radians(d) / 2.0
        r = [0.0, 0.0, 0.0, math.cos(half)]
        r[axis] = math.sin(half)
        q = mul(r, q)
    return q


def turn_of(key):
    """The quaternion of a channel key: three degrees or a quaternion already."""
    return list(key) if len(key) == 4 else euler(key)


def slerp(a, b, u):
    dot = sum(x * y for x, y in zip(a, b))
    if dot < 0.0:
        b, dot = [-x for x in b], -dot
    if dot > 0.9995:
        q = [x + (y - x) * u for x, y in zip(a, b)]
    else:
        th = math.acos(min(1.0, dot))
        ka, kb = math.sin((1.0 - u) * th) / math.sin(th), math.sin(u * th) / math.sin(th)
        q = [ka * x + kb * y for x, y in zip(a, b)]
    n = math.sqrt(sum(c * c for c in q))
    return [c / n for c in q]


def angle(a, b):
    return math.degrees(2.0 * math.acos(min(1.0, abs(sum(x * y for x, y in zip(a, b))))))


def sub(a, b):
    return [x - y for x, y in zip(a, b)]


def add(a, b, k=1.0):
    return [x + y * k for x, y in zip(a, b)]


def cross(a, b):
    return [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]


def dot3(a, b):
    return sum(x * y for x, y in zip(a, b))


def unit(v):
    n = math.sqrt(dot3(v, v)) or 1.0
    return [c / n for c in v]


# --- curves ------------------------------------------------------------------------------------------------------

STRIKE = 1.8                # how much faster than its mean a curve arrives at a "hard" key


def _slopes(ts, vs, loop, hard):
    """(in, out) tangents per key of a monotone cubic (Fritsch-Carlson): flat at an extreme, a weighted mean between. A
    loop wraps round. A `hard` key is run into at full speed and stops there: a blade in wood, a body on the ground."""
    n = len(ts)
    d = [(vs[i + 1] - vs[i]) / (ts[i + 1] - ts[i]) for i in range(n - 1)]
    h = [ts[i + 1] - ts[i] for i in range(n - 1)]

    def between(da, db, ha, hb):
        if da * db <= 0.0:
            return 0.0
        wa, wb = 2.0 * hb + ha, hb + 2.0 * ha
        return (wa + wb) / (wa / da + wb / db)

    inner = [between(d[i - 1], d[i], h[i - 1], h[i]) for i in range(1, n - 1)]
    end = between(d[-1], d[0], h[-1], h[0]) if loop else 0.0
    tangents = [end] + inner + [end]
    return [(d[i - 1] * STRIKE, 0.0) if hard[i] and i else (m, m) for i, m in enumerate(tangents)]


class Curve:
    """A vector over time through sparse keys."""

    def __init__(self, keys, length, loop):
        keys = sorted((float(k[0]), tuple(float(c) for c in k[1]), len(k) > 2) for k in keys)
        if loop and keys[-1][0] < length - 1e-6:   # a loop closes on its first key
            keys.append((length + keys[0][0], keys[0][1], False))
        if loop and keys[0][0] > 1e-6:
            keys.insert(0, (keys[-2][0] - length, keys[-2][1], False))
        for a, b in zip(keys, keys[1:]):
            assert b[0] - a[0] > 1e-6, f"two keys at {a[0]:.3f} s"
        self.ts = [k[0] for k in keys]
        self.vs = [k[1] for k in keys]
        self.slopes = None if len(keys) < 2 else list(zip(*[_slopes(self.ts, [v[c] for v in self.vs], loop, [k[2] for k in keys]) for c in range(len(self.vs[0]))]))

    def at(self, t):
        ts, vs = self.ts, self.vs
        if len(ts) == 1 or t <= ts[0]:
            return vs[0]
        if t >= ts[-1]:
            return vs[-1]
        i = max(j for j in range(len(ts) - 1) if ts[j] <= t)
        h = ts[i + 1] - ts[i]
        u = (t - ts[i]) / h
        a, b = 2 * u ** 3 - 3 * u ** 2 + 1, u ** 3 - 2 * u ** 2 + u
        c, d = -2 * u ** 3 + 3 * u ** 2, u ** 3 - u ** 2
        return tuple(a * p + b * h * m[1] + c * q + d * h * n[0] for p, m, q, n in zip(vs[i], self.slopes[i], vs[i + 1], self.slopes[i + 1]))


# --- two-bone IK -------------------------------------------------------------------------------------------------

def _frame_turn(u0, n0, u1, n1):
    """The rotation that takes direction `u0` to `u1` and hinge `n0` (squared up against it) to `n1`."""
    def basis(u, n):
        u = unit(u)
        n = unit(add(n, u, -dot3(n, u)))
        return u, n, cross(u, n)
    a, b = basis(u0, n0), basis(u1, n1)
    m = [[sum(b[k][r] * a[k][c] for k in range(3)) for c in range(3)] for r in range(3)]
    tr = m[0][0] + m[1][1] + m[2][2]
    if tr > 0.0:
        s = math.sqrt(tr + 1.0) * 2.0
        q = [(m[2][1] - m[1][2]) / s, (m[0][2] - m[2][0]) / s, (m[1][0] - m[0][1]) / s, 0.25 * s]
    else:
        i = max(range(3), key=lambda k: m[k][k])
        j, k = (i + 1) % 3, (i + 2) % 3
        s = math.sqrt(max(1e-12, 1.0 + m[i][i] - m[j][j] - m[k][k])) * 2.0
        q = [0.0] * 4
        q[i], q[3] = 0.25 * s, (m[k][j] - m[j][k]) / s
        q[j], q[k] = (m[j][i] + m[i][j]) / s, (m[k][i] + m[i][k]) / s
    n = math.sqrt(sum(c * c for c in q))
    return [c / n for c in q]


def limb(start, target, rest_a, rest_b, pole, forward):
    """Global turns of the two bones of a limb that ends at `target`. `rest_a` and `rest_b` are the bones at rest (the
    vectors to their ends), `pole` is where the middle joint points; `forward` is True for a knee, False for an elbow."""
    la, lb = math.sqrt(dot3(rest_a, rest_a)), math.sqrt(dot3(rest_b, rest_b))
    d = sub(target, start)
    dist = min(max(math.sqrt(dot3(d, d)), abs(la - lb) * 1.02 + 1e-4), (la + lb) * 0.9995)
    d = unit(d)
    n = unit(cross(d, pole if forward else [-c for c in pole]))
    bend = math.acos(max(-1.0, min(1.0, (la * la + dist * dist - lb * lb) / (2.0 * la * dist))))
    half = (bend if forward else -bend) / 2.0
    spin = [n[0] * math.sin(half), n[1] * math.sin(half), n[2] * math.sin(half), math.cos(half)]
    upper = rotate(spin, d)
    middle = add(start, upper, la)
    lower = unit(sub(add(start, d, dist), middle))
    hinge = [1.0, 0.0, 0.0]
    return _frame_turn(rest_a, hinge, upper, n), _frame_turn(rest_b, hinge, lower, n)


# --- baking ------------------------------------------------------------------------------------------------------

class Body:
    """What a clip is solved for: joint positions at rest in figure space, and the bone chain (parents first)."""

    def __init__(self, joints, bones):
        self.joints = joints
        self.bones = bones
        self.parent = dict(bones)
        if "Foot_L" in joints:
            self.leg = joints["Leg_L"][1] - joints["Foot_L"][1]
        self.hip = next((at[1] for name, at in joints.items() if name.startswith("Leg_")), 0.0)   # above the ground

    def pose(self, turns, moves):
        """({joint: global turn}, {joint: position}) of a pose given as local turns and offsets."""
        turn, at = {}, {}
        for name, parent in self.bones:
            own = turns.get(name, IDENTITY)
            step = list(self.joints[name]) if not parent else sub(self.joints[name], self.joints[parent])
            step = add(step, moves.get(name, (0.0, 0.0, 0.0)))
            turn[name] = mul(turn[parent], own) if parent else own
            at[name] = add(at[parent], rotate(turn[parent], step)) if parent else step
        return turn, at


def _times(clip, curves):
    n = max(2, round(clip["length"] * FPS))
    grid = [clip["length"] * i / n for i in range(n + 1)]
    keys = {round(t, 5) for c in curves for t in c.ts if 0.0 <= t <= clip["length"]}
    near = lambda t: any(abs(t - k) < 0.4 / FPS for k in keys)
    return sorted(keys | {0.0, round(clip["length"], 5)} | {round(t, 5) for t in grid if not near(t)})


def _feet(body, clip, curves, t, turns, moves):
    turn, at = body.pose({"Hips": turns.get("Hips", IDENTITY)}, moves)
    held = conj(turn["Hips"])   # the hips may turn over the feet, the feet do not turn with them
    leg = body.leg
    for side, sx in (("L", -1.0), ("R", 1.0)):
        forward, out, lift, toe = curves["foot" + side].at(t)
        hip, knee, ankle = (body.joints[j + side] for j in ("Leg_", "Shin_", "Foot_"))
        pitch = math.radians(toe)
        heel = BALL * math.sin(max(0.0, -pitch))   # on its toes the ankle is up
        if "stride" in clip:   # the foot rolls over the heel it lands on and the ball it leaves from: those keep still, not the ankle
            heel += HEEL * math.sin(max(0.0, pitch))
            forward += (BALL * (1.0 - math.cos(pitch)) if pitch < 0.0 else 0.0) - ankle[1] / leg * math.sin(pitch)
        target = [ankle[0] + sx * out * leg, ankle[1] + (lift + heel) * leg, ankle[2] - forward * leg]
        upper, lower = limb(at["Leg_" + side], target, sub(knee, hip), sub(ankle, knee), [sx * 0.18, 0.0, -1.0], True)
        turns["Leg_" + side] = mul(held, upper)
        turns["Shin_" + side] = mul(conj(upper), lower)
        turns["Foot_" + side] = mul(conj(lower), euler((toe, -sx * 8.0, 0.0)))


def _off_hand(body, grip, turns, moves, share):
    """Put the left palm on the shaft the right hand holds, `at` metres up it (or as far as the arm reaches)."""
    turn, at = body.pose(turns, moves)
    tilt = math.radians(grip["tilt"])
    hand = turn["Hand_R"]
    shaft = rotate(hand, (0.0, -math.cos(tilt), -math.sin(tilt)))
    palm = add(at["Hand_R"], rotate(hand, (0.0, -PALM, 0.0)))
    shoulder, elbow, wrist = (body.joints[j] for j in ("Arm_L", "Forearm_L", "Hand_L"))
    a, b = sub(elbow, shoulder), sub(wrist, elbow)
    reach = math.sqrt(dot3(a, a)) + math.sqrt(dot3(b, b)) + PALM
    hold = grip["at"]
    step = -0.01 if hold > 0 else 0.01
    while abs(hold) > 0.03 and math.dist(add(palm, shaft, hold), at["Arm_L"]) > reach * 0.98:
        hold += step   # slides down the shaft as far as the arm needs
    point = add(palm, shaft, hold)
    free = add(at["Hand_L"], rotate(turn["Hand_L"], (0.0, -PALM, 0.0)))
    point = [f + (p - f) * share for f, p in zip(free, point)]   # on its way to the shaft, or back from it
    pole = rotate(turn[body.parent["Arm_L"]], (-0.9, -0.4, 0.1))   # the elbow stays out to the side, whatever the arm does
    aim = point
    for _ in range(3):   # the palm sits past the wrist, along the forearm
        upper, lower = limb(at["Arm_L"], aim, a, b, pole, False)
        aim = add(point, unit(rotate(lower, b)), -PALM)
    held = conj(turn[body.parent["Arm_L"]])
    for joint, solved in (("Arm_L", mul(held, upper)), ("Forearm_L", mul(conj(upper), lower)), ("Hand_L", IDENTITY)):
        turns[joint] = slerp(turns.get(joint, IDENTITY), solved, min(1.0, share * 3.0))


def _thin(times, channels):
    """Drop the times at which every channel already lies on the straight line between its neighbours."""
    keep = [0]
    i = 0
    while i < len(times) - 1:
        j = i + 1
        while j + 1 < len(times) and all(_on_line(times, joint, keys, i, j + 1) for joint, keys in channels.items()):
            j += 1
        keep.append(j)
        i = j
    return [times[k] for k in keep], {joint: [keys[k] for k in keep] for joint, keys in channels.items()}


def _on_line(times, joint, keys, a, b):
    for k in range(a + 1, b):
        u = (times[k] - times[a]) / (times[b] - times[a])
        if joint.endswith(":t"):
            if max(abs(p + (q - p) * u - v) for p, q, v in zip(keys[a], keys[b], keys[k])) > MOVE_TOLERANCE:
                return False
        elif angle(slerp(keys[a], keys[b], u), keys[k]) > TURN_TOLERANCE:
            return False
    return True


def bake(name, clip, body, ground=None):
    """(name, times, {joint: [quaternion]} and {joint + ":t": [metres]}) of a clip on a body. `ground(times, channels,
    rest, hops)` may move "Root:t" so the body does not sink, or (`rest`) lies on the ground; it gets the dense samples."""
    length, loop = float(clip["length"]), bool(clip.get("loop"))
    curve = lambda keys: Curve(keys, length, loop)
    turn_curves = {j: curve(k) for j, k in clip.get("turn", {}).items()}
    move_curves = {j: curve(k) for j, k in clip.get("move", {}).items()}
    more = {}
    unit_of = 1.0 if clip.get("metres") or not hasattr(body, "leg") else body.leg
    if "root" in clip:
        more["root"] = curve(clip["root"])
    if "hold" in clip.get("grip", {}):
        more["hold"] = curve([(t, (share,)) for t, share in clip["grip"]["hold"]])
    for side in ("L", "R"):
        if "feet" in clip:
            more["foot" + side] = curve(clip["feet"][side])
    times = _times(clip, [*turn_curves.values(), *move_curves.values(), *more.values()])
    channels = {}
    for t in times:
        turns = {j: euler(c.at(t)) for j, c in turn_curves.items()}
        moves = {j: c.at(t) for j, c in move_curves.items()}
        if "root" in more:
            moves["Root"] = tuple(c * unit_of for c in more["root"].at(t))
        if "look" in clip:   # the eyes stay on the target while the shoulders swing
            torso = mul(turns.get("Spine", IDENTITY), turns.get("Chest", IDENTITY))
            turns["Head"] = mul(slerp(IDENTITY, conj(torso), clip["look"]), turns.get("Head", IDENTITY))
        if "feet" in clip:
            _feet(body, clip, more, t, turns, moves)
        if "grip" in clip:
            share = more["hold"].at(t)[0] if "hold" in more else 1.0
            if share > 0.0:
                _off_hand(body, clip["grip"], turns, moves, share)
        for j, q in turns.items():
            channels.setdefault(j, []).append(q)
        for j, v in moves.items():
            channels.setdefault(j + ":t", []).append(tuple(v))
    if ground:
        hop = curve(clip["hop"]) if "hop" in clip else None
        ground(times, channels, bool(clip.get("rest")), [hop.at(t)[1] if hop else 0.0 for t in times])
    times, channels = _thin(times, channels)
    out = {}
    for joint, keys in channels.items():
        if joint.endswith(":t"):
            out[joint] = [tuple(round(c, 5) for c in k) for k in keys]
            continue
        same, last = [], None
        for q in keys:   # neighbours on the same side of the sphere, so a linear reader takes the short way
            if last and sum(x * y for x, y in zip(q, last)) < 0.0:
                q = [-c for c in q]
            last = q
            same.append(tuple(round(c, 6) for c in q))
        out[joint] = same
    if loop:
        for keys in out.values():
            keys[-1] = keys[0]
    return name, times, out


def stride_metres(clip, body):
    """Metres of ground one cycle of a gait covers on this body, 0.0 for a clip that is none (or has no feet to go by)."""
    return round(clip.get("stride", 0.0) * getattr(body, "leg", body.hip), 4)


def from_keys(times, channels, loop=False):
    """A clip in the older form (shared key times, one list per joint) as a clip of curves."""
    out = {"length": times[-1], "loop": loop, "turn": {}, "move": {}}
    for joint, keys in channels.items():
        kind = "move" if joint.endswith(":t") else "turn"
        out[kind][joint[:-2] if kind == "move" else joint] = list(zip(times, keys))
    return out
