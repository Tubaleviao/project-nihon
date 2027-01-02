"""Phase 406 — the moves of the placeholder rigs, as the sparse curves `clip_motion.bake` turns into clips.

Turns are degrees about the figure's axes (it faces -Z). A hanging limb swings forward with +X, a knee bends with -X, an
elbow with +X; an upright bone leans back with +X and turns to its left with +Y; the right arm goes out with +Z, the left
with -Z. A raised arm (X about 85) is swept with Y: + is to the figure's left. `hips` and `foot_*` are shares of the leg,
so one table fits every body.

How a move is built (docs/art/animation.md): it starts and ends in the pose it is played from, the body winds up before
the arm, the blow accelerates into the key marked `HARD` (the moment the runtime calls the impact), and the weapon
carries on past it or bounces off, while the eyes stay on the target (`look`)."""
import math

HARD = "hard"
# Seconds a part runs ahead (-) of or behind (+) the pose keys between the first and the last: the hips start a move and
# the hand ends it, which is what makes one body of the parts.
LAG = {"hips": -0.030, "Spine": -0.020, "Chest": -0.008, "Forearm_R": 0.012, "Forearm_L": 0.012, "Hand_R": 0.024, "Hand_L": 0.024}
STEP_LIFT = 0.07


def beats(length, poses, lag=None, **more):
    """A clip from whole-body poses: [(t, {part: value}[, HARD])]. A part a pose leaves out keeps going from the pose
    before to the next that names it; the first and last pose name every part between them."""
    lag = LAG if lag is None else lag
    parts = {p for _t, pose, *_ in poses for p in pose}
    clip = {"length": length, "loop": False, "turn": {}, **more}
    feet = {}
    for part in sorted(parts):
        keys = []
        for i, (t, pose, *flags) in enumerate(poses):
            if part not in pose:
                continue
            hard = HARD in flags
            inner = 0 < i < len(poses) - 1 and not hard
            at = t + (lag.get(part, 0.0) if inner else 0.0)
            keys.append((round(max(0.001 if inner else 0.0, at), 4), pose[part], HARD) if hard else (round(at, 4), pose[part]))
        if keys[0][0] > 0.0:
            keys.insert(0, (0.0, _rest(part)))
        if part.startswith("foot_"):
            feet[part[-1]] = _steps(keys)
        elif part == "hips":
            clip["root"] = keys
        else:
            clip["turn"][part] = keys
    if feet:
        clip["feet"] = feet
        clip.setdefault("root", [(0.0, (0.0, 0.0, 0.0))])
    return clip


def _rest(part):
    return (0.0, 0.0, 0.0, 0.0) if part.startswith("foot_") else (0.0, 0.0, 0.0)


def _steps(keys):
    """A foot that changes place is picked up on the way, not dragged."""
    out = [keys[0]]
    for a, b in zip(keys, keys[1:]):
        if math.hypot(a[1][0] - b[1][0], a[1][1] - b[1][1]) > 0.05 and a[1][2] == b[1][2] == 0.0:
            mid = tuple((p + q) / 2.0 for p, q in zip(a[1], b[1]))
            out.append((round((a[0] + b[0]) / 2.0, 4), (mid[0], mid[1], STEP_LIFT, mid[3])))
        out.append(b)
    return out


def of(base, **parts):
    return {**base, **parts}


# --- standing and travelling -------------------------------------------------------------------------------------

GUARD = dict(
    hips=(0.0, -0.140, 0.0), foot_L=(0.26, 0.12, 0.0, 0.0), foot_R=(-0.24, 0.14, 0.0, 0.0),
    Spine=(-8, -18, 0), Chest=(-2, -16, 0), Head=(4, 6, 0),
    Arm_L=(36, 0, -22), Forearm_L=(62, 0, 0), Hand_L=(0, 0, 0), Arm_R=(-24, 0, 26), Forearm_R=(58, 0, 0), Hand_R=(0, 0, 0))
RELAXED = dict(
    hips=(0.0, -0.034, 0.0), foot_L=(0.05, 0.08, 0.0, 0.0), foot_R=(-0.05, 0.08, 0.0, 0.0),
    Spine=(-2, 4, 0), Chest=(0, 2, 0), Head=(0, 0, 0),
    Arm_L=(-4, 0, -10), Forearm_L=(16, 0, 0), Hand_L=(0, 0, 0), Arm_R=(-4, 0, 10), Forearm_R=(16, 0, 0), Hand_R=(0, 0, 0))


def _wave(length, base, swing, late=0.0, turns=1):
    """Keys of a value that swings by `swing` about `base`, `late` cycles behind the clip."""
    out = []
    for i in range(8 * turns + 1):
        s = math.sin(2.0 * math.pi * (i / 8.0 - late))
        out.append((round(length * i / (8.0 * turns), 4), tuple(round(b + w * s, 4) for b, w in zip(base, swing))))
    return out


def idle():
    """Weight on one hip, then on the other; the chest breathes twice as fast and the head and arms come after it."""
    n = 4.0
    r = RELAXED
    return {"length": n, "loop": True,
            "root": [(t, (x, r["hips"][1] - 0.010 * math.cos(4 * math.pi * t / n), 0.0)) for t, x in
                     ((0.0, 0.0), (0.5, 0.035), (1.0, 0.05), (1.5, 0.035), (2.0, 0.0), (2.5, -0.035), (3.0, -0.05), (3.5, -0.035), (4.0, 0.0))],
            "feet": {"L": [(0.0, r["foot_L"])], "R": [(0.0, r["foot_R"])]},
            "turn": {"Spine": _wave(n, r["Spine"], (0, 1.5, 2.2)), "Chest": _wave(n, r["Chest"], (3.0, 0, 0), 0.0, 2),
                     "Shoulder_L": _wave(n, (0, 0, 0), (0, 0, -2.5), 0.04, 2), "Shoulder_R": _wave(n, (0, 0, 0), (0, 0, 2.5), 0.04, 2),
                     "Neck": _wave(n, (0, 0, 0), (0, 3, -1.2), 0.05),
                     "Head": [(0.0, (0, -3, 0)), (0.9, (-1, 7, 1)), (1.7, (0, 8, 1)), (2.6, (-2, -12, -1)), (3.4, (-1, -12, -1))],
                     "Arm_L": _wave(n, r["Arm_L"], (3, 0, -2.0), 0.08, 2), "Arm_R": _wave(n, r["Arm_R"], (3, 0, 2.0), 0.08, 2),
                     "Forearm_L": _wave(n, r["Forearm_L"], (4, 0, 0), 0.14, 2), "Forearm_R": _wave(n, r["Forearm_R"], (4, 0, 0), 0.14, 2)}}


def idle_combat():
    """On the balls of the feet, never quite still."""
    n, g = 1.6, GUARD
    return {"length": n, "loop": True,
            "root": [(t, (x, g["hips"][1] + y, 0.0)) for t, x, y in
                     ((0.0, 0.0, 0.0), (0.2, 0.012, -0.022), (0.4, 0.02, -0.004), (0.6, 0.012, -0.022), (0.8, 0.0, 0.0), (1.0, -0.012, -0.022), (1.2, -0.02, -0.004), (1.4, -0.012, -0.022))],
            "feet": {"L": [(0.0, g["foot_L"])], "R": [(0.0, g["foot_R"])]},
            "turn": {"Spine": _wave(n, g["Spine"], (2, 1.5, 0)), "Chest": _wave(n, g["Chest"], (2.5, 0, 0), 0.08),
                     "Head": _wave(n, g["Head"], (-3, 0, 0), 0.06), "Hand_R": _wave(n, g["Hand_R"], (5, 0, 0), 0.25),
                     "Arm_L": _wave(n, g["Arm_L"], (4, 0, -2), 0.12), "Arm_R": _wave(n, g["Arm_R"], (4, 0, 2), 0.16),
                     "Forearm_L": _wave(n, g["Forearm_L"], (5, 0, 0), 0.18), "Forearm_R": _wave(n, g["Forearm_R"], (5, 0, 0), 0.22)},
            "look": 0.85}


def stride(length, reach, back, lift, drop, bob, stance, arm, elbow, fold, lean, twist, out, sway, heel, push, kick):
    """One stride of a walk or a run. The planted foot travels back at an even speed for `stance` of the cycle, lands on
    its heel and leaves from its toes; the other folds up behind and reaches through. The left foot lands at t = 0.
    `stride` in the result is the ground one cycle covers, in legs: what a foot planted all the while would travel."""
    steps = 24
    feet = {"L": [], "R": []}
    for i in range(steps + 1):
        p = i / steps
        for side, shift in (("L", 0.0), ("R", 0.5)):
            q = (p + shift) % 1.0
            if q < stance + 1e-6:
                u = q / stance
                f = reach - (reach + back) * u
                toe = heel * max(0.0, 1.0 - u / 0.18) - push * max(0.0, (u - 0.62) / 0.38) ** 1.5
                up = 0.0
            else:
                u = (q - stance) / (1.0 - stance)
                ease = u * u * (3.0 - 2.0 * u)
                f = -back + (reach + back) * ease - 0.10 * math.sin(math.pi * u) * (1.0 - u)
                up = lift * math.sin(math.pi * u ** 0.85) ** 0.8   # clear of the ground at once: it is moving over it
                toe = -push * (1.0 - u) ** 1.5 - kick * math.sin(math.pi * u) * (1.0 - u) + heel * u ** 3
            feet[side].append((length * p, (round(f, 4), out, round(up, 4), round(toe, 3))))
    # The hips are lowest just after a foot lands and highest as it passes under them (a walk) or in the air (a run).
    low = stance * 0.32
    hips = [(length * i / 8.0, (round(sway * math.cos(2 * math.pi * (i / 8.0 - stance * 0.5)) * -1.0, 4),
                                round(-drop - bob * math.cos(4 * math.pi * (i / 8.0 - low)), 4), 0.0)) for i in range(9)]
    def cosine(base, amp, late=0.0):
        return [(length * i / 8.0, tuple(round(b + a * math.cos(2 * math.pi * (i / 8.0 - late)), 3) for b, a in zip(base, amp))) for i in range(9)]
    def twice(base, amp, late=0.0):
        return [(length * i / 8.0, tuple(round(b + a * math.cos(4 * math.pi * (i / 8.0 - late)), 3) for b, a in zip(base, amp))) for i in range(9)]
    turn = {"Hips": cosine((0, 0, 0), (0, -twist * 0.6, 0)),
            "Spine": cosine((lean, 0, 0), (0, twist * 1.1, -sway * 40.0)), "Chest": cosine((lean * 0.35, 0, 0), (0, twist * 0.9, 0), 0.03),
            "Neck": twice((0, 0, 0), (2.0, 0, 0), low + 0.05), "Head": cosine((-lean * 1.1, 0, 0), (0, -twist * 1.2, 0), 0.02),
            "Arm_L": cosine((arm * -0.12, 0, -9), (-arm, 0, -4), 0.03), "Arm_R": cosine((arm * -0.12, 0, 9), (arm, 0, -4), 0.03),
            "Forearm_L": cosine((elbow + fold, 0, 12), (-fold, 0, 0), 0.09), "Forearm_R": cosine((elbow + fold, 0, -12), (fold, 0, 0), 0.09),
            "Hand_L": cosine((0, 0, 0), (8, 0, 0), 0.2), "Hand_R": cosine((0, 0, 0), (-8, 0, 0), 0.2)}
    # A pelvis turned over planted feet: the legs are solved in figure space, so its turn is taken off the thighs.
    return {"length": length, "loop": True, "feet": feet, "root": hips, "turn": turn, "stride": (reach + back) / stance}


def walk():
    return stride(1.0, 0.40, 0.42, 0.15, 0.075, 0.020, 0.60, 24, 14, 12, -4, 7, 0.02, 0.045, 16, 34, 16)


def run():
    return stride(0.6, 0.55, 0.78, 0.52, 0.130, 0.055, 0.40, 46, 62, 16, -13, 11, 0.0, 0.025, 8, 42, 34)


# Short legs (the bodies players wear, a leg of 0.28 m) at the speeds the game moves them: the strides above would need five
# cycles a second. So they reach farther, stay down for less of the cycle and leave the ground in between.
def walk_short():
    return stride(1.0, 0.50, 0.52, 0.24, 0.120, 0.025, 13 / 24, 32, 18, 14, -6, 9, 0.02, 0.045, 18, 38, 20)


def run_short():
    return stride(0.6, 0.52, 0.86, 0.50, 0.230, 0.050, 6 / 24, 50, 66, 16, -15, 13, 0.0, 0.025, 10, 46, 34)


def idle_look():
    r = RELAXED
    return beats(2.4, [
        (0.0, of(r)),
        (0.55, dict(Head=(-3, 38, 2), Neck=(0, 12, 0), Chest=(1, 10, 0), Spine=(-2, 8, 1), hips=(-0.04, -0.04, 0.0))),
        (0.95, dict(Head=(-1, 42, 2), Neck=(0, 14, 0), Chest=(0, 12, 0))),
        (1.45, dict(Head=(-4, -36, -2), Neck=(0, -12, 0), Chest=(1, -9, 0), Spine=(-2, -4, -1), hips=(0.04, -0.04, 0.0))),
        (1.85, dict(Head=(-1, -40, -2), Neck=(0, -14, 0), Chest=(0, -10, 0))),
        (2.4, of(r))])


def idle_stretch():
    r = RELAXED
    return beats(2.6, [
        (0.0, of(r)),
        (0.35, dict(Spine=(-8, 4, 0), Head=(-10, 0, 0), Arm_L=(20, 0, -20), Arm_R=(20, 0, 20), Forearm_L=(70, 0, 0), Forearm_R=(70, 0, 0), hips=(0.0, -0.08, 0.0))),
        (1.0, dict(Spine=(6, 0, 0), Chest=(14, 0, 0), Head=(16, 0, 0), Arm_L=(8, 0, -156), Arm_R=(8, 0, 156), Forearm_L=(22, 0, 0), Forearm_R=(22, 0, 0), hips=(0.0, 0.0, 0.0))),
        (1.7, dict(Spine=(7, 0, 5), Chest=(15, 0, 4), Head=(18, 0, 4), Arm_L=(8, 0, -164), Arm_R=(8, 0, 164), Forearm_L=(12, 0, 0), Forearm_R=(12, 0, 0), hips=(0.03, 0.0, 0.0))),
        (2.15, dict(Spine=(-5, 2, 0), Chest=(-2, 0, 0), Head=(-4, 0, 0), Arm_L=(6, 0, -48), Arm_R=(6, 0, 48), Forearm_L=(30, 0, 0), Forearm_R=(30, 0, 0), hips=(0.0, -0.06, 0.0))),
        (2.6, of(r))])


# --- off the ground ----------------------------------------------------------------------------------------------

AIR = dict(hips=(0.0, 0.0, 0.0), Spine=(-6, 0, 0), Chest=(-2, 0, 0), Head=(4, 0, 0))


def jump():
    """The push is over when the body leaves the ground: the legs trail, the arms throw it up, the knees come in."""
    return beats(0.55, [
        (0.0, of(AIR, Spine=(-14, 0, 0), Chest=(-6, 0, 0), Head=(14, 0, 0), Leg_L=(22, 0, 0), Shin_L=(-34, 0, 0), Foot_L=(-24, 0, 0),
                 Leg_R=(-12, 0, 0), Shin_R=(-14, 0, 0), Foot_R=(-40, 0, 0), Arm_L=(10, 0, -20), Forearm_L=(40, 0, 0), Arm_R=(10, 0, 20), Forearm_R=(40, 0, 0))),
        (0.12, dict(Spine=(4, 0, 0), Chest=(5, 0, 0), Head=(10, 0, 0), Leg_L=(44, 0, 0), Shin_L=(-62, 0, 0), Foot_L=(-22, 0, 0),
                    Leg_R=(-22, 0, 0), Shin_R=(-18, 0, 0), Foot_R=(-44, 0, 0), Arm_L=(104, 0, -34), Forearm_L=(34, 0, 0), Arm_R=(92, 0, 40), Forearm_R=(44, 0, 0))),
        (0.32, dict(Spine=(-8, 0, 0), Chest=(-2, 0, 0), Head=(2, 0, 0), Leg_L=(66, 0, 0), Shin_L=(-86, 0, 0), Foot_L=(-10, 0, 0),
                    Leg_R=(16, 0, 0), Shin_R=(-62, 0, 0), Foot_R=(-26, 0, 0), Arm_L=(64, 0, -62), Forearm_L=(28, 0, 0), Arm_R=(52, 0, 66), Forearm_R=(34, 0, 0))),
        (0.55, of(AIR, Leg_L=(46, 0, 0), Shin_L=(-62, 0, 0), Foot_L=(-10, 0, 0), Leg_R=(8, 0, 0), Shin_R=(-44, 0, 0), Foot_R=(-16, 0, 0),
                  Arm_L=(30, 0, -72), Forearm_L=(26, 0, 0), Arm_R=(24, 0, 76), Forearm_R=(28, 0, 0)))])


def fall():
    """The arms work to keep the balance, the legs reach for the ground."""
    n = 0.9
    return {"length": n, "loop": True, "root": [(0.0, (0.0, 0.0, 0.0))],
            "turn": {"Spine": _wave(n, (-8, 0, 0), (3, 3, 2)), "Chest": _wave(n, (-2, 0, 0), (3, 0, 0), 0.1), "Head": _wave(n, (-8, 0, 0), (3, 0, 0), 0.15),
                     "Arm_L": _wave(n, (18, 0, -84), (16, 0, 14)), "Arm_R": _wave(n, (18, 0, 84), (-16, 0, 14), 0.1),
                     "Forearm_L": _wave(n, (28, 0, 0), (12, 0, 0), 0.15), "Forearm_R": _wave(n, (28, 0, 0), (-12, 0, 0), 0.25),
                     "Leg_L": _wave(n, (32, 0, 0), (9, 0, 0)), "Shin_L": _wave(n, (-46, 0, 0), (10, 0, 0), 0.1), "Foot_L": _wave(n, (-6, 0, 0), (6, 0, 0), 0.2),
                     "Leg_R": _wave(n, (6, 0, 0), (-9, 0, 0)), "Shin_R": _wave(n, (-34, 0, 0), (-10, 0, 0), 0.1), "Foot_R": _wave(n, (-12, 0, 0), (-6, 0, 0), 0.2)}}


def land():
    """The knees take the weight, the arms come down after them, and the body stands up out of it."""
    r = RELAXED
    feet = dict(foot_L=(0.14, 0.12, 0.0, 0.0), foot_R=(-0.08, 0.12, 0.0, 0.0))
    return beats(0.42, [
        (0.0, of(r, hips=(0.0, -0.12, 0.0), Spine=(-10, 0, 0), Chest=(-3, 0, 0), Head=(-4, 0, 0), Arm_L=(28, 0, -62), Arm_R=(24, 0, 62), Forearm_L=(26, 0, 0), Forearm_R=(28, 0, 0), **feet)),
        (0.09, dict(hips=(0.0, -0.36, 0.04), Spine=(-30, 0, 0), Chest=(-12, 0, 0), Head=(14, 0, 0), Arm_L=(6, 0, -34), Arm_R=(2, 0, 34), Forearm_L=(34, 0, 0), Forearm_R=(36, 0, 0))),
        (0.17, dict(hips=(0.0, -0.31, 0.03), Spine=(-26, 0, 0), Chest=(-10, 0, 0), Head=(16, 0, 0), Arm_L=(30, 0, -18), Arm_R=(26, 0, 18), Forearm_L=(38, 0, 0), Forearm_R=(38, 0, 0), **feet)),
        (0.42, of(r, foot_L=(0.10, 0.10, 0.0, 0.0), foot_R=(-0.06, 0.10, 0.0, 0.0)))], lag={"hips": -0.02, "Head": 0.02, "Forearm_L": 0.02, "Forearm_R": 0.02})


# --- blows -------------------------------------------------------------------------------------------------------

def attack_unarmed():
    """A right cross: the rear hip and shoulder drive it, the other fist comes home."""
    g = GUARD
    return beats(0.4, [
        (0.0, of(g)),
        (0.075, dict(hips=(0.03, -0.17, 0.05), Spine=(-4, -28, 0), Chest=(0, -24, 0), Arm_R=(-44, 0, 24), Forearm_R=(112, 0, 0), Arm_L=(56, 0, -16), Forearm_L=(74, 0, 0), foot_L=(0.26, 0.12, 0.0, 0.0), foot_R=(-0.24, 0.14, 0.0, 0.0))),
        (0.16, dict(hips=(-0.04, -0.21, -0.20), Spine=(-15, 26, 0), Chest=(-6, 30, 0), Arm_R=(92, 6, 0), Forearm_R=(3, 0, 0), Hand_R=(-4, 0, 0), Arm_L=(-14, 0, -24), Forearm_L=(106, 0, 0), foot_L=(0.44, 0.12, 0.0, 0.0), foot_R=(-0.26, 0.14, 0.0, -26.0)), HARD),
        (0.215, dict(hips=(-0.04, -0.21, -0.21), Spine=(-15, 28, 0), Chest=(-6, 32, 0), Arm_R=(88, 10, 0), Forearm_R=(10, 0, 0), foot_L=(0.44, 0.12, 0.0, 0.0), foot_R=(-0.26, 0.14, 0.0, -28.0))),
        (0.4, of(g))], look=0.85)


def attack_unarmed_2():
    """A left hook off the turn the cross left behind."""
    g = GUARD
    return beats(0.4, [
        (0.0, of(g)),
        (0.085, dict(hips=(-0.04, -0.20, -0.02), Spine=(-8, 16, 0), Chest=(-2, 20, 0), Arm_L=(26, 0, -52), Forearm_L=(96, 0, 10), Arm_R=(18, 0, 24), Forearm_R=(92, 0, 0), foot_L=(0.34, 0.12, 0.0, 0.0), foot_R=(-0.24, 0.14, 0.0, 0.0))),
        (0.18, dict(hips=(0.05, -0.20, -0.14), Spine=(-13, -30, 0), Chest=(-5, -34, 0), Arm_L=(84, -6, 0), Forearm_L=(8, 0, 46), Hand_L=(0, 0, 8), Arm_R=(4, 0, 26), Forearm_R=(108, 0, 0), foot_L=(0.38, 0.12, 0.0, -18.0), foot_R=(-0.24, 0.14, 0.0, 0.0)), HARD),
        (0.24, dict(hips=(0.06, -0.20, -0.13), Spine=(-12, -36, 0), Chest=(-4, -40, 0), Arm_L=(78, -30, 0), Forearm_L=(14, 0, 60), foot_L=(0.38, 0.12, 0.0, -14.0))),
        (0.4, of(g))], look=0.85)


def slash(length, hit):
    """From over the right shoulder, down across the body."""
    g = GUARD
    return beats(length, [
        (0.0, of(g)),
        (hit * 0.50, dict(hips=(0.05, -0.12, 0.07), Spine=(3, -26, 0), Chest=(5, -26, 0), Arm_R=(138, -26, 26), Forearm_R=(82, 0, 0), Hand_R=(24, 0, 0), Arm_L=(52, 0, -20), Forearm_L=(52, 0, 0), foot_L=(0.22, 0.12, 0.0, 0.0), foot_R=(-0.26, 0.14, 0.0, 0.0))),
        (hit, dict(hips=(-0.04, -0.25, -0.17), Spine=(-15, 14, 0), Chest=(-7, 18, 0), Arm_R=(76, 4, 0), Forearm_R=(10, 0, 0), Hand_R=(-26, 28, 0), Arm_L=(0, 0, -34), Forearm_L=(66, 0, 0), foot_L=(0.46, 0.12, 0.0, 0.0), foot_R=(-0.28, 0.14, 0.0, -20.0))),
        (hit + 0.075, dict(hips=(-0.06, -0.27, -0.17), Spine=(-17, 24, 0), Chest=(-8, 26, 0), Arm_R=(50, 34, 0), Forearm_R=(16, 0, 0), Hand_R=(-38, 30, 0), Arm_L=(-16, 0, -40), Forearm_L=(60, 0, 0), foot_L=(0.46, 0.12, 0.0, 0.0), foot_R=(-0.28, 0.14, 0.0, -24.0))),
        (length, of(g))], look=0.85)


def attack_1h_2():
    """The backhand: out of the low left where the slash ended, up and across to the right."""
    g = GUARD
    return beats(0.5, [
        (0.0, of(g)),
        (0.11, dict(hips=(-0.05, -0.22, -0.04), Spine=(-12, 24, 0), Chest=(-6, 28, 0), Arm_R=(46, 58, 0), Forearm_R=(24, 0, -52), Hand_R=(-10, 40, 0), Arm_L=(20, 0, -30), Forearm_L=(80, 0, 0), foot_L=(0.34, 0.12, 0.0, 0.0), foot_R=(-0.24, 0.14, 0.0, 0.0))),
        (0.225, dict(hips=(0.03, -0.21, -0.16), Spine=(-12, -8, 0), Chest=(-4, -10, 0), Arm_R=(82, 4, 0), Forearm_R=(6, 0, -6), Hand_R=(-34, 70, 0), Arm_L=(4, 0, -34), Forearm_L=(74, 0, 0), foot_L=(0.44, 0.12, 0.0, 0.0), foot_R=(-0.26, 0.14, 0.0, -18.0))),
        (0.30, dict(hips=(0.05, -0.19, -0.14), Spine=(-7, -30, 0), Chest=(0, -30, 0), Arm_R=(88, -52, 0), Forearm_R=(8, 0, 0), Hand_R=(-38, 74, 0), Arm_L=(18, 0, -40), Forearm_L=(66, 0, 0), foot_L=(0.44, 0.12, 0.0, 0.0), foot_R=(-0.26, 0.14, 0.0, -14.0))),
        (0.5, of(g))], look=0.85)


def attack_1h_3():
    """The finisher: up on the toes, then all the weight down through the blade."""
    g = GUARD
    return beats(0.6, [
        (0.0, of(g)),
        (0.18, dict(hips=(0.0, 0.0, 0.03), Spine=(12, -12, 0), Chest=(10, -10, 0), Arm_R=(172, -8, 8), Forearm_R=(72, 0, 0), Hand_R=(26, 0, 0), Arm_L=(70, 0, -26), Forearm_L=(40, 0, 0), foot_L=(0.16, 0.12, 0.0, -22.0), foot_R=(-0.18, 0.14, 0.0, -26.0))),
        (0.33, dict(hips=(0.0, -0.36, -0.22), Spine=(-28, 6, 0), Chest=(-14, 8, 0), Arm_R=(60, 4, 0), Forearm_R=(6, 0, 0), Hand_R=(-30, 0, 0), Arm_L=(-20, 0, -30), Forearm_L=(50, 0, 0), foot_L=(0.52, 0.12, 0.0, 0.0), foot_R=(-0.32, 0.14, 0.0, -30.0)), HARD),
        (0.41, dict(hips=(0.0, -0.38, -0.22), Spine=(-31, 8, 0), Chest=(-15, 9, 0), Arm_R=(48, 6, 0), Forearm_R=(8, 0, 0), Hand_R=(-34, 0, 0), foot_L=(0.52, 0.12, 0.0, 0.0), foot_R=(-0.32, 0.14, 0.0, -30.0))),
        (0.6, of(g))], look=0.9)


TWO_HANDS = {"tilt": 60, "at": -0.07}      # the off hand under the other, on the pommel


def attack_2h():
    g = GUARD
    return beats(0.6, [
        (0.0, of(g)),
        (0.19, dict(hips=(0.07, -0.10, 0.08), Spine=(5, -30, 0), Chest=(6, -30, 0), Arm_R=(118, -30, 14), Forearm_R=(98, 0, 0), Hand_R=(22, 0, 0), foot_L=(0.18, 0.12, 0.0, 0.0), foot_R=(-0.28, 0.14, 0.0, 0.0))),
        (0.33, dict(hips=(-0.05, -0.31, -0.20), Spine=(-20, 10, 0), Chest=(-9, 12, 0), Arm_R=(70, 12, 0), Forearm_R=(12, 0, 0), Hand_R=(-30, 16, 0), foot_L=(0.50, 0.12, 0.0, 0.0), foot_R=(-0.32, 0.14, 0.0, -28.0))),
        (0.42, dict(hips=(-0.07, -0.34, -0.20), Spine=(-25, 26, 0), Chest=(-11, 26, 0), Arm_R=(38, 34, 0), Forearm_R=(18, 0, 0), Hand_R=(-36, 20, 0), foot_L=(0.50, 0.12, 0.0, 0.0), foot_R=(-0.32, 0.14, 0.0, -30.0))),
        (0.6, of(g))], look=0.85, grip={**TWO_HANDS, "hold": [(0.0, 0.0), (0.18, 1.0), (0.45, 1.0), (0.6, 0.0)]})


def attack_2h_2():
    """The whole body turns the blade round at the height of the chest."""
    g = GUARD
    return beats(0.65, [
        (0.0, of(g)),
        (0.22, dict(hips=(-0.06, -0.24, 0.0), Spine=(-10, 34, 0), Chest=(-4, 34, 0), Arm_R=(58, 42, 0), Forearm_R=(26, 0, -46), Hand_R=(-16, 60, 0), foot_L=(0.24, 0.12, 0.0, 0.0), foot_R=(-0.28, 0.14, 0.0, -10.0))),
        (0.39, dict(hips=(0.04, -0.30, -0.18), Spine=(-15, -14, 0), Chest=(-6, -16, 0), Arm_R=(78, 0, 0), Forearm_R=(14, 0, -8), Hand_R=(-40, 80, 0), foot_L=(0.46, 0.12, 0.0, 0.0), foot_R=(-0.30, 0.14, 0.0, -22.0))),
        (0.48, dict(hips=(0.07, -0.28, -0.16), Spine=(-10, -36, 0), Chest=(-2, -34, 0), Arm_R=(80, -40, 0), Forearm_R=(16, 0, 0), Hand_R=(-42, 84, 0), foot_L=(0.46, 0.12, 0.0, 0.0), foot_R=(-0.30, 0.14, 0.0, -16.0))),
        (0.65, of(g))], look=0.85, grip={**TWO_HANDS, "hold": [(0.0, 0.0), (0.16, 1.0), (0.44, 1.0), (0.65, 0.0)]})


def bow_draw():
    """Side on, the left arm out with the bow, the right hand drawn back to the cheek and held there."""
    g = GUARD
    held = dict(hips=(0.0, -0.08, 0.0), Spine=(0, -28, 0), Chest=(0, -30, 0), Head=(0, 40, 0), Arm_L=(86, 30, 0), Forearm_L=(6, 0, 0),
                Arm_R=(84, -20, 34), Forearm_R=(128, 0, 0), foot_L=(0.24, 0.14, 0.0, 0.0), foot_R=(-0.22, 0.14, 0.0, -10.0))
    return beats(1.2, [(0.0, of(g)), (0.45, held), (1.05, held), (1.2, of(g))], look=0.85)


def bow_release():
    """The string goes: the drawing hand springs back past the ear and the bow arm sinks."""
    g = GUARD
    return beats(0.4, [
        (0.0, dict(hips=(0.0, -0.08, 0.0), Spine=(0, -28, 0), Chest=(0, -30, 0), Head=(0, 40, 0), Arm_L=(86, 30, 0), Forearm_L=(6, 0, 0), Arm_R=(84, -20, 34), Forearm_R=(128, 0, 0))),
        (0.08, dict(Arm_L=(80, 30, 0), Arm_R=(92, -44, 40), Forearm_R=(104, 0, 0))),
        (0.22, dict(Arm_L=(70, 26, 0), Arm_R=(90, -46, 36), Forearm_R=(98, 0, 0))),
        (0.4, of(g))], look=0.85)


HAFT = {"tilt": 70, "at": 0.12}      # tools are held by the end, the off hand up the haft


def attack_tool():
    g = GUARD
    return beats(0.5, [
        (0.0, of(g)),
        (0.13, dict(hips=(0.04, -0.06, 0.06), Spine=(8, -16, 0), Chest=(8, -14, 0), Arm_R=(124, -8, 6), Forearm_R=(62, 0, 0), Hand_R=(20, 0, 0), foot_L=(0.20, 0.12, 0.0, 0.0), foot_R=(-0.26, 0.14, 0.0, -8.0))),
        (0.25, dict(hips=(0.0, -0.30, -0.18), Spine=(-24, 6, 0), Chest=(-10, 8, 0), Arm_R=(62, 6, 0), Forearm_R=(10, 0, 0), Hand_R=(-34, 0, 0), foot_L=(0.46, 0.12, 0.0, 0.0), foot_R=(-0.28, 0.14, 0.0, -24.0)), HARD),
        (0.32, dict(hips=(0.0, -0.31, -0.18), Spine=(-25, 8, 0), Chest=(-11, 9, 0), Arm_R=(54, 8, 0), Forearm_R=(14, 0, 0), foot_L=(0.46, 0.12, 0.0, 0.0), foot_R=(-0.28, 0.14, 0.0, -22.0))),
        (0.5, of(g))], look=0.85, grip={**HAFT, "hold": [(0.0, 0.0), (0.13, 1.0), (0.33, 1.0), (0.5, 0.0)]})


# --- work: every one starts and ends in the pose it swings from, so a held button is one steady rhythm -----------

def chop():
    """A felling cut: turned side on, the axe taken back round the hip, whipped round into the trunk, where it sticks."""
    p = dict(hips=(0.05, -0.12, 0.02), foot_L=(0.16, 0.16, 0.0, 0.0), foot_R=(-0.20, 0.16, 0.0, 0.0), Spine=(-9, -22, 0), Chest=(-3, -20, 0), Head=(-2, 0, 0),
             Arm_R=(48, -18, 6), Forearm_R=(46, 0, 0), Hand_R=(-22, -40, 0))
    return beats(0.95, [
        (0.0, p),
        (0.17, dict(hips=(0.09, -0.10, 0.05), Spine=(-3, -40, 0), Chest=(2, -38, 0), Arm_R=(86, -46, 0), Forearm_R=(44, 0, 0), Hand_R=(-6, -60, 0))),
        (0.22, dict(hips=(0.06, -0.13, 0.02), Spine=(-4, -36, 0), Chest=(1, -40, 0), Arm_R=(88, -50, 0), Forearm_R=(46, 0, 0), Hand_R=(2, -70, 0))),
        (0.38, dict(hips=(-0.06, -0.22, -0.08), Spine=(-9, 16, 0), Chest=(-2, 22, 0), Arm_R=(84, 4, 0), Forearm_R=(6, 0, 0), Hand_R=(-50, -80, 0)), HARD),
        (0.43, dict(hips=(-0.055, -0.21, -0.075), Spine=(-8, 12, 0), Chest=(-1, 18, 0), Arm_R=(85, 1, 0), Forearm_R=(9, 0, 0), Hand_R=(-47, -80, 0))),
        (0.54, dict(hips=(-0.04, -0.20, -0.06), Spine=(-8, 13, 0), Chest=(-1, 19, 0), Arm_R=(84, 2, 0), Forearm_R=(8, 0, 0), Hand_R=(-49, -80, 0))),
        (0.68, dict(hips=(0.02, -0.16, 0.03), Spine=(-11, -4, 0), Chest=(-4, 0, 0), Arm_R=(54, -4, 0), Forearm_R=(40, 0, 0), Hand_R=(-40, -66, 0))),
        (0.95, p)], look=0.9, grip=HAFT)


def mine():
    """The pick up over the head, the whole back behind it, and the jar of the rock coming back up the haft."""
    p = dict(hips=(0.0, -0.13, 0.0), foot_L=(0.18, 0.14, 0.0, 0.0), foot_R=(-0.18, 0.14, 0.0, 0.0), Spine=(-14, -6, 0), Chest=(-4, -5, 0), Head=(-4, 0, 0),
             Arm_R=(50, 0, 4), Forearm_R=(38, 0, 0), Hand_R=(-16, 0, 0))
    return beats(1.0, [
        (0.0, p),
        (0.19, dict(hips=(0.02, -0.02, 0.06), Spine=(12, -10, 0), Chest=(12, -8, 0), Head=(-6, 0, 0), Arm_R=(148, -6, 6), Forearm_R=(60, 0, 0), Hand_R=(12, 0, 0), foot_R=(-0.18, 0.14, 0.0, -12.0), foot_L=(0.18, 0.14, 0.0, 0.0))),
        (0.225, dict(hips=(0.0, -0.05, 0.02), Spine=(10, -6, 0), Chest=(13, -6, 0), Arm_R=(150, -4, 6), Forearm_R=(62, 0, 0), Hand_R=(16, 0, 0))),
        (0.40, dict(hips=(0.0, -0.33, -0.06), Spine=(-34, 4, 0), Chest=(-14, 4, 0), Head=(-2, 0, 0), Arm_R=(58, 2, 0), Forearm_R=(6, 0, 0), Hand_R=(-34, 0, 0), foot_R=(-0.18, 0.14, 0.0, -20.0), foot_L=(0.18, 0.14, 0.0, 0.0)), HARD),
        (0.455, dict(hips=(0.0, -0.31, -0.04), Spine=(-28, 3, 0), Chest=(-11, 3, 0), Arm_R=(70, 1, 0), Forearm_R=(12, 0, 0), Hand_R=(-20, 0, 0))),
        (0.56, dict(hips=(0.0, -0.31, -0.05), Spine=(-31, 2, 0), Chest=(-12, 3, 0), Arm_R=(60, 1, 0), Forearm_R=(14, 0, 0), Hand_R=(-30, 0, 0), foot_R=(-0.18, 0.14, 0.0, -14.0))),
        (0.74, dict(hips=(0.0, -0.22, 0.03), Spine=(-22, -2, 0), Chest=(-7, -1, 0), Arm_R=(46, 0, 2), Forearm_R=(44, 0, 0), Hand_R=(-24, 0, 0))),
        (1.0, p)], look=0.55, grip=HAFT)


def dig():
    """Blade in under the foot, the haft levered down over the knee, the load thrown off to the side."""
    p = dict(hips=(0.0, -0.13, 0.0), foot_L=(0.12, 0.12, 0.0, 0.0), foot_R=(-0.14, 0.14, 0.0, 0.0), Spine=(-16, -8, 0), Chest=(-5, -6, 0), Head=(-6, 0, 0),
             Arm_R=(34, 0, 10), Forearm_R=(44, 0, 0), Hand_R=(-52, 0, 0))
    return beats(1.2, [
        (0.0, p),
        (0.26, dict(hips=(0.0, -0.06, 0.05), Spine=(-6, -10, 0), Chest=(2, -8, 0), Arm_R=(52, 0, 12), Forearm_R=(66, 0, 0), Hand_R=(-60, 0, 0), foot_R=(0.10, 0.12, 0.22, 10.0))),
        (0.48, dict(hips=(0.0, -0.34, -0.12), Spine=(-38, 0, 0), Chest=(-14, 0, 0), Arm_R=(44, 0, 6), Forearm_R=(14, 0, 0), Hand_R=(-34, 0, 0), foot_R=(0.20, 0.10, 0.06, 0.0)), HARD),
        (0.62, dict(hips=(0.0, -0.36, 0.02), Spine=(-30, 4, 0), Chest=(-10, 4, 0), Arm_R=(22, 0, 8), Forearm_R=(34, 0, 0), Hand_R=(-30, 0, 0), foot_R=(0.10, 0.12, 0.05, 0.0))),
        (0.78, dict(hips=(0.02, -0.18, 0.05), Spine=(-14, -4, 0), Chest=(-4, -6, 0), Arm_R=(50, -4, 6), Forearm_R=(48, 0, 0), Hand_R=(-22, 0, 0), foot_R=(-0.14, 0.14, 0.0, 0.0))),
        (0.92, dict(hips=(0.06, -0.14, 0.02), Spine=(-10, -34, 0), Chest=(-3, -36, 0), Arm_R=(64, -34, 0), Forearm_R=(26, 0, 0), Hand_R=(-30, -40, 0), foot_R=(-0.14, 0.14, 0.0, 0.0))),
        (1.2, p)], look=0.4, grip={"tilt": 65, "at": 0.18})


def build():
    """Two taps of the hammer, the second the harder, while the other hand holds the piece."""
    p = dict(hips=(0.0, -0.20, 0.0), foot_L=(0.18, 0.12, 0.0, 0.0), foot_R=(-0.16, 0.14, 0.0, 0.0), Spine=(-18, 4, 0), Chest=(-6, 4, 0), Head=(-6, 0, 0),
             Arm_R=(58, 8, 8), Forearm_R=(50, 0, 0), Hand_R=(-6, 0, 0), Arm_L=(56, -10, -8), Forearm_L=(30, 0, 0), Hand_L=(20, 0, 0))
    return beats(0.95, [
        (0.0, p),
        (0.20, dict(hips=(0.02, -0.17, 0.02), Spine=(-12, -8, 0), Chest=(-1, -8, 0), Arm_R=(92, -4, 12), Forearm_R=(88, 0, 0), Hand_R=(18, 0, 0), Arm_L=(55, -10, -8))),
        (0.38, dict(hips=(0.0, -0.23, -0.05), Spine=(-22, 8, 0), Chest=(-8, 10, 0), Arm_R=(58, 10, 2), Forearm_R=(20, 0, 0), Hand_R=(-30, 0, 0), Arm_L=(57, -10, -8), Forearm_L=(28, 0, 0)), HARD),
        (0.55, dict(hips=(0.02, -0.18, 0.02), Spine=(-13, -6, 0), Chest=(-2, -6, 0), Arm_R=(84, -2, 10), Forearm_R=(78, 0, 0), Hand_R=(16, 0, 0))),
        (0.70, dict(hips=(0.0, -0.23, -0.05), Spine=(-22, 8, 0), Chest=(-8, 10, 0), Arm_R=(58, 10, 2), Forearm_R=(20, 0, 0), Hand_R=(-30, 0, 0), Arm_L=(57, -10, -8), Forearm_L=(28, 0, 0)), HARD),
        (0.76, dict(Spine=(-21, 7, 0), Arm_R=(62, 9, 3), Forearm_R=(30, 0, 0), Hand_R=(-22, 0, 0))),
        (0.95, p)], look=0.5)


def dissect():
    """Down on one knee over the carcass: two pulls of the knife, the free hand holding the hide."""
    p = dict(hips=(0.0, -0.52, 0.0), Spine=(-30, 6, 0), Chest=(-12, 6, 0), Head=(-10, 0, 0), Leg_L=(84, 0, -8), Shin_L=(-88, 0, 0), Foot_L=(4, 0, 0),
             Leg_R=(-6, 0, 10), Shin_R=(-96, 0, 0), Foot_R=(-40, 0, 0), Arm_R=(58, 14, 6), Forearm_R=(34, 0, 0), Hand_R=(-14, 0, 0), Arm_L=(60, -12, -8), Forearm_L=(26, 0, 0), Hand_L=(0, 0, 0))
    clip = beats(1.6, [
        (0.0, p),
        (0.25, dict(Spine=(-37, 10, 0), Chest=(-15, 10, 0), Arm_R=(76, 20, 0), Forearm_R=(10, 0, 0), Hand_R=(-28, 0, 0), Arm_L=(64, -10, -8))),
        (0.64, dict(Spine=(-26, -10, 0), Chest=(-9, -8, 0), Arm_R=(30, -10, 14), Forearm_R=(74, 0, 0), Hand_R=(4, 0, 0), Arm_L=(56, -14, -8), Forearm_L=(32, 0, 0))),
        (0.92, dict(Spine=(-36, 12, 0), Chest=(-15, 12, 0), Arm_R=(74, 24, 0), Forearm_R=(12, 0, 0), Hand_R=(-26, 0, 0), Arm_L=(64, -10, -8))),
        (1.28, dict(Spine=(-27, -6, 0), Chest=(-10, -5, 0), Arm_R=(34, -4, 14), Forearm_R=(68, 0, 0), Hand_R=(2, 0, 0), Arm_L=(57, -13, -8), Forearm_L=(30, 0, 0))),
        (1.6, p)], look=0.2)
    return clip


# --- being hit, and dying ----------------------------------------------------------------------------------------

def hit():
    """Added over whatever plays, so it starts and ends at nothing. The direction comes from the runtime's springs."""
    z = (0, 0, 0)
    return beats(0.34, [
        (0.0, dict(Spine=z, Chest=z, Neck=z, Head=z, Arm_L=z, Arm_R=z, Forearm_L=z, Forearm_R=z)),
        (0.06, dict(Spine=(-10, 0, 0), Chest=(-8, 5, 0), Neck=(4, 0, 0), Head=(10, -4, 0), Arm_L=(10, 0, -10), Arm_R=(8, 0, 10), Forearm_L=(22, 0, 0), Forearm_R=(18, 0, 0))),
        (0.16, dict(Spine=(-7, 0, 0), Chest=(-5, 3, 0), Neck=(-3, 0, 0), Head=(-9, 2, 0), Arm_L=(7, 0, -8), Arm_R=(6, 0, 8), Forearm_L=(16, 0, 0), Forearm_R=(14, 0, 0))),
        (0.34, dict(Spine=z, Chest=z, Neck=z, Head=z, Arm_L=z, Arm_R=z, Forearm_L=z, Forearm_R=z))], lag={"Head": 0.025, "Arm_L": 0.02, "Arm_R": 0.02, "Forearm_L": 0.04, "Forearm_R": 0.04})


def stagger():
    """Thrown off balance: the trunk folds, the arms fly out, and it takes two tries to come upright."""
    z = (0, 0, 0)
    names = ("Spine", "Chest", "Neck", "Head", "Arm_L", "Arm_R", "Forearm_L", "Forearm_R")
    return beats(0.8, [
        (0.0, {n: z for n in names}),
        (0.09, dict(Spine=(-24, 0, 4), Chest=(-14, 8, 0), Neck=(8, 0, 0), Head=(16, -6, 0), Arm_L=(26, 0, -30), Arm_R=(20, 0, 34), Forearm_L=(26, 0, 0), Forearm_R=(20, 0, 0))),
        (0.26, dict(Spine=(-18, 0, -5), Chest=(-9, -5, 0), Neck=(-6, 0, 0), Head=(-18, 4, 0), Arm_L=(8, 0, -56), Arm_R=(4, 0, 50), Forearm_L=(34, 0, 0), Forearm_R=(32, 0, 0))),
        (0.48, dict(Spine=(-10, 0, 3), Chest=(-5, 3, 0), Neck=(-2, 0, 0), Head=(-6, 0, 0), Arm_L=(6, 0, -20), Arm_R=(6, 0, 24), Forearm_L=(18, 0, 0), Forearm_R=(20, 0, 0))),
        (0.8, {n: z for n in names})], lag={"Head": 0.03, "Arm_L": 0.03, "Arm_R": 0.03, "Forearm_L": 0.06, "Forearm_R": 0.06})


LIMP = {"Head": 0.03, "Arm_L": 0.03, "Arm_R": 0.05, "Forearm_L": 0.07, "Forearm_R": 0.09, "Hand_L": 0.1, "Hand_R": 0.1}
_STAND = dict(Root=(0, 0, 0), Spine=(0, 0, 0), Chest=(0, 0, 0), Neck=(0, 0, 0), Head=(0, 0, 0), Leg_L=(0, 0, 0), Shin_L=(0, 0, 0), Foot_L=(0, 0, 0), Leg_R=(0, 0, 0),
              Shin_R=(0, 0, 0), Foot_R=(0, 0, 0), Arm_L=(0, 0, 0), Arm_R=(0, 0, 0), Forearm_L=(0, 0, 0), Forearm_R=(0, 0, 0))


def death_back(length):
    """The knees go, the hips sit down through them and the back and the head follow, once more off the ground."""
    k = length / 1.2
    return beats(length, [
        (0.0, _STAND),
        (0.12 * k, dict(Root=(4, 0, 0), Spine=(12, 0, 0), Chest=(8, 6, 0), Head=(18, 0, 0), Leg_L=(14, 0, 0), Shin_L=(-24, 0, 0), Foot_L=(8, 0, 0), Leg_R=(6, 0, 0), Shin_R=(-22, 0, 0), Foot_R=(10, 0, 0), Arm_L=(28, 0, -26), Arm_R=(34, 0, 24), Forearm_L=(24, 0, 0), Forearm_R=(20, 0, 0))),
        (0.38 * k, dict(Root=(26, 0, 0), Spine=(-10, 0, 0), Chest=(-6, 4, 0), Head=(-18, 0, 0), Leg_L=(56, 0, -6), Shin_L=(-92, 0, 0), Foot_L=(12, 0, 0), Leg_R=(42, 0, 8), Shin_R=(-84, 0, 0), Foot_R=(16, 0, 0), Arm_L=(48, 0, -44), Arm_R=(54, 0, 40), Forearm_L=(34, 0, 0), Forearm_R=(28, 0, 0))),
        (0.66 * k, dict(Root=(85, 0, 0), Spine=(2, 0, 0), Chest=(2, 2, 0), Head=(4, 0, 0), Leg_L=(30, 0, -8), Shin_L=(-52, 0, 0), Foot_L=(-10, 0, 0), Leg_R=(16, 0, 10), Shin_R=(-30, 0, 0), Foot_R=(-10, 0, 0), Arm_L=(26, 0, -78), Arm_R=(28, 0, 72), Forearm_L=(26, 0, 0), Forearm_R=(20, 0, 0)), HARD),
        (0.76 * k, dict(Root=(81, 0, 0), Spine=(3, 0, 0), Head=(-8, 0, 0), Leg_L=(34, 0, -8), Shin_L=(-50, 0, 0), Arm_L=(18, 0, -80), Arm_R=(18, 0, 76), Forearm_L=(18, 0, 0), Forearm_R=(14, 0, 0))),
        (0.88 * k, dict(Root=(86, 0, 0), Spine=(0, 0, 0), Chest=(0, 0, 0), Head=(2, 10, 0), Leg_L=(18, 0, -10), Shin_L=(-34, 0, 0), Foot_L=(-20, 0, 0), Leg_R=(4, 0, 12), Shin_R=(-8, 0, 0), Foot_R=(-20, 0, 0), Arm_L=(2, 0, -74), Arm_R=(0, 0, 70), Forearm_L=(8, 0, 0), Forearm_R=(6, 0, 0))),
        (length, dict(Root=(86, 0, 0), Spine=(0, 0, 0), Chest=(0, 0, 0), Neck=(0, 0, 0), Head=(1, 16, 0), Leg_L=(14, 0, -12), Shin_L=(-28, 0, 0), Foot_L=(-24, 0, 0), Leg_R=(2, 0, 13), Shin_R=(-4, 0, 0), Foot_R=(-24, 0, 0), Arm_L=(0, 0, -70), Arm_R=(-2, 0, 66), Forearm_L=(5, 0, 0), Forearm_R=(4, 0, 0)))],
        lag=LIMP, rest=True)


def death_forward(length):
    """Onto the knees, a moment there, then on the face."""
    k = length / 1.2
    return beats(length, [
        (0.0, _STAND),
        (0.10 * k, dict(Root=(0, 0, 0), Spine=(-14, 0, 0), Chest=(-8, 0, 0), Head=(14, 0, 0), Leg_L=(12, 0, 0), Shin_L=(-30, 0, 0), Foot_L=(16, 0, 0), Leg_R=(6, 0, 0), Shin_R=(-26, 0, 0), Foot_R=(18, 0, 0), Arm_L=(-16, 0, -22), Arm_R=(-20, 0, 22), Forearm_L=(10, 0, 0), Forearm_R=(10, 0, 0))),
        (0.34 * k, dict(Root=(-10, 0, 0), Spine=(-16, 0, 0), Chest=(-10, 0, 0), Head=(-16, 0, 0), Leg_L=(8, 0, -4), Shin_L=(-94, 0, 0), Foot_L=(-24, 0, 0), Leg_R=(0, 0, 5), Shin_R=(-86, 0, 0), Foot_R=(-24, 0, 0), Arm_L=(18, 0, -18), Arm_R=(14, 0, 18), Forearm_L=(18, 0, 0), Forearm_R=(16, 0, 0))),
        (0.44 * k, dict(Root=(-16, 0, 0), Spine=(-14, 0, 0), Head=(-20, 0, 0), Leg_L=(6, 0, -5), Shin_L=(-88, 0, 0), Leg_R=(0, 0, 6), Shin_R=(-80, 0, 0))),
        (0.70 * k, dict(Root=(-84, 0, 0), Spine=(-3, 0, 0), Chest=(-2, 0, 0), Head=(10, 12, 0), Leg_L=(-3, 0, -8), Shin_L=(-24, 0, 0), Foot_L=(-50, 0, 0), Leg_R=(-3, 0, 8), Shin_R=(-16, 0, 0), Foot_R=(-50, 0, 0), Arm_L=(16, 0, -112), Arm_R=(12, 0, 62), Forearm_L=(12, 0, 0), Forearm_R=(10, 0, 0)), HARD),
        (0.80 * k, dict(Root=(-81, 0, 0), Spine=(3, 0, 0), Chest=(2, 0, 0), Head=(4, 20, 0), Shin_L=(-34, 0, 0), Shin_R=(-24, 0, 0), Arm_L=(8, 0, -120), Arm_R=(6, 0, 54))),
        (0.92 * k, dict(Root=(-86, 0, 0), Spine=(0, 0, 0), Chest=(0, 0, 0), Shin_L=(-8, 0, 0), Shin_R=(-5, 0, 0))),
        (length, dict(Root=(-86, 0, 0), Spine=(0, 0, 0), Chest=(0, 0, 0), Neck=(0, 0, 0), Head=(6, 24, 0), Leg_L=(-2, 0, -10), Shin_L=(-6, 0, 0), Foot_L=(-52, 0, 0), Leg_R=(-2, 0, 10), Shin_R=(-4, 0, 0), Foot_R=(-52, 0, 0), Arm_L=(6, 0, -128), Arm_R=(4, 0, 40), Forearm_L=(8, 0, 0), Forearm_R=(8, 0, 0)))],
        lag=LIMP, rest=True)


def death_side(length):
    """Folds over the hit side: one knee gives first, the shoulder takes the ground, the head after it."""
    k = length / 1.2
    return beats(length, [
        (0.0, _STAND),
        (0.12 * k, dict(Root=(0, 0, 5), Spine=(-6, 0, -12), Chest=(-4, 0, -8), Head=(0, 0, -14), Leg_L=(20, 0, 0), Shin_L=(-36, 0, 0), Foot_L=(14, 0, 0), Leg_R=(4, 0, 6), Shin_R=(-10, 0, 0), Foot_R=(6, 0, 0), Arm_L=(18, 0, -22), Arm_R=(10, 0, 44), Forearm_L=(20, 0, 0), Forearm_R=(20, 0, 0))),
        (0.38 * k, dict(Root=(0, 0, 26), Spine=(-14, 0, 6), Chest=(-8, 0, 6), Head=(-10, 0, 12), Leg_L=(46, 0, -4), Shin_L=(-92, 0, 0), Foot_L=(20, 0, 0), Leg_R=(28, 0, 8), Shin_R=(-62, 0, 0), Foot_R=(16, 0, 0), Arm_L=(44, 0, -30), Arm_R=(36, 0, 56), Forearm_L=(36, 0, 0), Forearm_R=(32, 0, 0))),
        (0.68 * k, dict(Root=(0, 0, 84), Spine=(-12, 0, -4), Chest=(-6, 0, -3), Head=(-6, 0, -14), Leg_L=(40, 0, 0), Shin_L=(-66, 0, 0), Foot_L=(-10, 0, 0), Leg_R=(22, 0, 4), Shin_R=(-44, 0, 0), Foot_R=(-12, 0, 0), Arm_L=(64, 0, 0), Arm_R=(62, 0, 10), Forearm_L=(30, 0, 0), Forearm_R=(28, 0, 0)), HARD),
        (0.78 * k, dict(Root=(0, 0, 80), Spine=(-13, 0, -2), Head=(-8, 0, 6), Leg_R=(26, 0, 12), Arm_R=(66, 0, 22))),
        (0.92 * k, dict(Root=(0, 0, 86), Spine=(-12, 0, 0), Head=(-10, 0, 2), Leg_R=(20, 0, 2), Arm_R=(58, 0, -6))),
        (length, dict(Root=(0, 0, 86), Spine=(-12, 0, 0), Chest=(-6, 0, 0), Neck=(0, 0, 0), Head=(-12, 0, 4), Leg_L=(36, 0, 0), Shin_L=(-62, 0, 0), Foot_L=(-16, 0, 0), Leg_R=(18, 0, 0), Shin_R=(-40, 0, 0), Foot_R=(-18, 0, 0), Arm_L=(60, 0, 2), Arm_R=(54, 0, -10), Forearm_L=(24, 0, 0), Forearm_R=(26, 0, 0)))],
        lag=LIMP, rest=True)


PLAYER = {
    "idle": idle, "idle_combat": idle_combat, "walk": walk, "run": run, "idle_look": idle_look, "idle_stretch": idle_stretch,
    "jump": jump, "fall": fall, "land": land,
    "attack": lambda: slash(0.5, 0.25), "attack_unarmed": attack_unarmed, "attack_unarmed_2": attack_unarmed_2,
    "attack_1h": lambda: slash(0.5, 0.25), "attack_1h_2": attack_1h_2, "attack_1h_3": attack_1h_3,
    "bow_draw": bow_draw, "bow_release": bow_release,
    "attack_2h": attack_2h, "attack_2h_2": attack_2h_2, "attack_tool": attack_tool,
    "chop": chop, "mine": mine, "dig": dig, "build": build, "dissect": dissect, "hit": hit, "stagger": stagger,
    "death": lambda: death_back(1.2), "death_back": lambda: death_back(1.1), "death_forward": lambda: death_forward(1.1), "death_side": lambda: death_side(1.1),
}
PLAYER_SHORT = {**PLAYER, "walk": walk_short, "run": run_short}   # the same moves on short legs


# --- four legs ---------------------------------------------------------------------------------------------------

def straight_leg(length, swing, at, down, lift, steps=24):
    """(turn keys, move keys) of an unjointed leg whose foot lands at the share `at` of the cycle. For `down` of the cycle the
    foot travels back over the ground at an even speed, then it is lifted by `lift` metres and thrown forward."""
    turn, move = [], []
    for i in range(steps + 1):
        q = (i / steps - at) % 1.0
        u = max(0.0, (q - down) / (1.0 - down))
        a = math.degrees(math.asin(math.sin(math.radians(swing)) * (1.0 - 2.0 * q / down))) if q < down else -swing * math.cos(math.pi * u)
        turn.append((length * i / steps, (round(a, 3), 0, 0)))
        move.append((length * i / steps, (0.0, round(lift * math.sin(math.pi * u), 4), 0.0)))
    return turn, move


def straight_stride(swing, down):
    """The ground a cycle of `straight_leg` covers, in legs."""
    return 2.0 * math.sin(math.radians(swing)) / down


def flight(length, falls, down, height, steps=24):
    """Hop keys: the body rises by `height` metres while no foot is down, and only then."""
    lands = sorted(at % 1.0 for at in falls)
    keys = [0.0] * (steps + 1)
    for at, after in zip(lands, lands[1:] + [lands[0] + 1.0]):
        gap = after - (at + down)
        if gap > 0.0:   # the last foot to land is the last to leave, so this is all the time between them
            for i in range(steps * 2 + 1):
                u = (i / steps - (at + down)) / gap
                if 0.0 < u < 1.0:
                    keys[i % steps] = height * math.sin(math.pi * u)
    keys[steps] = keys[0]
    return [(length * i / steps, (0.0, round(h, 4), 0.0)) for i, h in enumerate(keys)]


def quad_gait(length, swing, down, lift, falls, back, sway, nod, hop):
    """A gait of straight legs. `falls` is the share of the cycle at which each foot lands, `down` the share it stays
    (`straight_leg`, `lift`). `back` bends the spine, `hop` lifts the body (metres) in its flight."""
    steps = 16
    turn, move = {}, {}
    for leg, at in falls.items():
        turn["Leg_" + leg], move["Leg_" + leg] = straight_leg(length, swing, at, down, lift)
    c = lambda base, amp, late, k=1: [(length * i / steps, tuple(round(b + a * math.cos(2 * math.pi * k * (i / steps - late)), 3) for b, a in zip(base, amp))) for i in range(steps + 1)]
    turn["Hips"] = c((0, 0, 0), (back, sway, sway * 0.6), 0.10)
    turn["Spine"] = c((0, 0, 0), (-back * 1.3, -sway * 0.8, 0), 0.10)
    turn["Chest"] = c((0, 0, 0), (-back * 0.6, -sway * 0.8, -sway * 0.6), 0.14)
    turn["Neck"] = c((-4 if back > 4 else 0, 0, 0), (nod, sway * 0.5, 0), 0.22, 1 if back > 4 else 2)
    turn["Head"] = c((2, 0, 0), (-nod * 0.8 + back * 0.5, sway * 0.4, 0), 0.30, 1 if back > 4 else 2)
    turn["Tail"] = c((back * 1.5, 0, 0), (back * 1.2, sway * 3.0, 0), 0.35)
    return {"length": length, "loop": True, "turn": turn, "move": move, "rest": True, "stride": straight_stride(swing, down),
            "hop": flight(length, falls.values(), down, hop)}


_Q0 = {j: (0, 0, 0) for j in ("Hips", "Spine", "Chest", "Neck", "Head", "Tail", "Leg_FL", "Leg_FR", "Leg_BL", "Leg_BR")}
_QLAG = {"Head": 0.03, "Neck": 0.015, "Tail": 0.06}


def quad_attack():
    """Down on the haunches, the lunge through the neck, the bite and a shake of the head."""
    return beats(0.5, [
        (0.0, _Q0),
        (0.13, dict(Hips=(5, 0, 0), Spine=(4, 0, 0), Chest=(8, 0, 0), Neck=(16, 0, 0), Head=(4, 0, 0), Leg_FL=(-16, 0, 0), Leg_FR=(-12, 0, 0), Leg_BL=(18, 0, 0), Leg_BR=(14, 0, 0), Tail=(14, 0, 0), hips=(0, -0.05, 0.09))),
        (0.25, dict(Hips=(-9, 0, 0), Spine=(-5, 0, 0), Chest=(-3, 0, 0), Neck=(-20, 0, 0), Head=(26, 0, 0), Leg_FL=(34, 0, 0), Leg_FR=(26, 0, 0), Leg_BL=(-28, 0, 0), Leg_BR=(-24, 0, 0), Tail=(-10, 0, 0), hips=(0, 0.03, -0.20)), HARD),
        (0.31, dict(Chest=(-6, 6, 0), Neck=(-24, 10, 0), Head=(-10, 10, 10), hips=(0, 0.0, -0.20))),
        (0.37, dict(Chest=(-5, -6, 0), Neck=(-18, -9, 0), Head=(-8, -10, -10), Leg_FL=(20, 0, 0), Leg_FR=(12, 0, 0), Leg_BL=(-14, 0, 0), Leg_BR=(-12, 0, 0), hips=(0, -0.01, -0.12))),
        (0.5, of(_Q0, hips=(0, 0, 0)))], lag=_QLAG, metres=True, rest=True)


def quad_hit():
    z = (0, 0, 0)
    names = ("Spine", "Chest", "Neck", "Head", "Tail", "Hips")
    return beats(0.34, [
        (0.0, {n: z for n in names}),
        (0.06, dict(Hips=(4, 0, 3), Spine=(-8, 0, -4), Chest=(-9, 5, 4), Neck=(14, 8, 0), Head=(18, 10, 8), Tail=(-22, 0, 0))),
        (0.17, dict(Hips=(-2, 0, -2), Spine=(-4, 0, 2), Chest=(-4, -3, -2), Neck=(-12, -4, 0), Head=(-16, -6, -4), Tail=(-12, 10, 0))),
        (0.34, {n: z for n in names})], lag=_QLAG)


def quad_death(length, side):
    """The front goes first, then the whole body rolls onto its side and the head comes down last."""
    k, s = length / 1.2, side
    return beats(length, [
        (0.0, of(_Q0, Root=(0, 0, 0))),
        (0.14 * k, dict(Root=(0, 0, -4 * s), Hips=(4, 0, 0), Chest=(-8, 0, 0), Neck=(18, 6 * s, 0), Head=(14, 0, 10 * s), Leg_FL=(24, 0, 0), Leg_FR=(-20, 0, 0), Leg_BL=(-8, 0, 0), Leg_BR=(10, 0, 0), Tail=(-20, 0, 0))),
        (0.36 * k, dict(Root=(-6, 0, 20 * s), Hips=(2, 0, 0), Chest=(-8, 0, 0), Neck=(-10, 0, 0), Head=(-14, 0, -10 * s), Leg_FL=(44, 0, -6), Leg_FR=(-42, 0, 6), Leg_BL=(-22, 0, -4), Leg_BR=(24, 0, 4), Tail=(-10, 0, 0))),
        (0.66 * k, dict(Root=(0, 0, 85 * s), Hips=(0, 0, 0), Chest=(-2, 0, 0), Neck=(-4, 0, 12 * s), Head=(-6, 0, 16 * s), Leg_FL=(20, 0, 4 * s), Leg_FR=(-4, 0, 4 * s), Leg_BL=(-16, 0, 4 * s), Leg_BR=(6, 0, 4 * s), Tail=(-20, 10 * s, 0)), HARD),
        (0.76 * k, dict(Root=(0, 0, 80 * s), Neck=(-2, 0, -4 * s), Head=(-4, 0, -4 * s), Leg_FL=(26, 0, 14 * s), Leg_FR=(8, 0, 18 * s), Leg_BL=(-20, 0, 14 * s), Leg_BR=(-4, 0, 18 * s))),
        (0.90 * k, dict(Root=(0, 0, 86 * s), Neck=(-6, 0, 2 * s), Head=(-8, 0, 2 * s))),
        (length, dict(Root=(0, 0, 86 * s), Hips=(0, 0, 0), Spine=(0, 0, 0), Chest=(-3, 0, 0), Neck=(-6, 0, 0), Head=(-10, 0, 0), Leg_FL=(22, 0, 4 * s), Leg_FR=(6, 0, 4 * s), Leg_BL=(-20, 0, 4 * s), Leg_BR=(-6, 0, 4 * s), Tail=(-14, 0, 0)))],
        lag={"Head": 0.05, "Neck": 0.03, "Tail": 0.08, "Leg_FL": 0.03, "Leg_FR": 0.05, "Leg_BL": 0.04, "Leg_BR": 0.06}, rest=True)


WOLF = {
    "idle": lambda: {"length": 3.0, "loop": True, "turn": {
        "Chest": _wave(3.0, (0, 0, 0), (1.6, 0, 0), 0.0, 2), "Hips": _wave(3.0, (0, 0, 0), (0, 0, 1.5)),
        "Neck": [(0.0, (0, 0, 0)), (0.8, (4, 6, 0)), (1.6, (-3, 2, 0)), (2.3, (2, -8, 0))],
        "Head": [(0.0, (0, 0, 0)), (0.9, (12, 8, 4)), (1.7, (-4, 2, 0)), (2.4, (10, -10, -4))],
        "Tail": [(0.0, (0, 0, 0)), (0.5, (4, 16, 0)), (1.0, (0, -8, 0)), (1.6, (-4, -2, 0)), (2.1, (4, -18, 0)), (2.6, (0, 10, 0))]}},
    "idle_look": lambda: beats(2.4, [(0.0, _Q0), (0.5, dict(Neck=(8, 18, 0), Head=(6, 34, 6), Chest=(0, 4, 0))), (1.0, dict(Neck=(8, 20, 0), Head=(4, 38, 8), Chest=(0, 4, 0))),
                                     (1.5, dict(Neck=(6, -18, 0), Head=(6, -34, -6), Chest=(0, -4, 0), Tail=(0, 14, 0))), (1.9, dict(Neck=(6, -20, 0), Head=(4, -38, -8))), (2.4, _Q0)], lag=_QLAG),
    # A walk sets the feet down one by one, hind then fore on each side; the run is a gallop: hinds together, a stretch, fores.
    "walk": lambda: quad_gait(1.0, 26, 0.58, 0.12, {"BL": 0.0, "FL": 0.25, "BR": 0.5, "FR": 0.75}, 1.5, 3.5, 4, 0.0),
    "run": lambda: quad_gait(0.6, 44, 0.375, 0.22, {"BL": 0.0, "BR": 0.10, "FL": 0.36, "FR": 0.46}, 10, 1.5, 8, 0.07),
    "fall": lambda: {"length": 0.8, "loop": True, "turn": {"Leg_FL": _wave(0.8, (34, 0, 0), (12, 0, 0)), "Leg_FR": _wave(0.8, (28, 0, 0), (-12, 0, 0)), "Leg_BL": _wave(0.8, (-30, 0, 0), (12, 0, 0), 0.2),
                                                        "Leg_BR": _wave(0.8, (-24, 0, 0), (-12, 0, 0), 0.2), "Spine": _wave(0.8, (6, 0, 0), (3, 0, 0)), "Neck": _wave(0.8, (8, 0, 0), (3, 0, 0)), "Tail": _wave(0.8, (24, 0, 0), (0, 14, 0))}},
    "land": lambda: beats(0.32, [(0.0, of(_Q0, Leg_FL=(20, 0, 0), Leg_FR=(16, 0, 0), Leg_BL=(-14, 0, 0), Leg_BR=(-10, 0, 0), Neck=(8, 0, 0))),
                                 (0.08, dict(Chest=(-12, 0, 0), Spine=(6, 0, 0), Neck=(-14, 0, 0), Head=(-12, 0, 0), Leg_FL=(30, 0, 0), Leg_FR=(-14, 0, 0), Leg_BL=(-28, 0, 0), Leg_BR=(18, 0, 0))), (0.32, _Q0)], lag=_QLAG, rest=True),
    "attack": quad_attack, "hit": quad_hit, "death": lambda: quad_death(1.2, 1),
    "death_side_left": lambda: quad_death(1.1, 1), "death_side_right": lambda: quad_death(1.1, -1),
}


# --- wings -------------------------------------------------------------------------------------------------------

_B0 = {j: (0, 0, 0) for j in ("Spine", "Neck", "Head", "Wing_L", "Wing_R", "Leg_L", "Leg_R")}
_FOLD = dict(Wing_L=(0, 0, 34), Wing_R=(0, 0, -34))       # half folded, along the body


def _wings(a, turn=0):
    return dict(Wing_L=(turn, 0, -a), Wing_R=(turn, 0, a))


def bird_step(length, swing, down, lift, hop, bob):
    n = 16
    (left, lift_left), (right, lift_right) = (straight_leg(length, swing, at, down, lift) for at in (0.0, 0.5))
    keys = lambda f: [(length * i / n, f(2 * math.pi * i / n)) for i in range(n + 1)]
    r = lambda *v: tuple(round(c, 3) for c in v)
    return {"length": length, "loop": True, "rest": True, "stride": straight_stride(swing, down), "hop": flight(length, (0.0, 0.5), down, hop), "move": {"Leg_L": lift_left, "Leg_R": lift_right}, "turn": {
        "Leg_L": left, "Leg_R": right,
        "Spine": keys(lambda a: r(-4 - bob * 0.2, 0, 4 * math.sin(a))),
        # A bird's head is thrust forward and held still over the ground while the body catches it up.
        "Neck": keys(lambda a: r(bob * math.cos(2 * a - 0.5), 0, 0)), "Head": keys(lambda a: r(4 - bob * math.cos(2 * a - 0.8), 0, -4 * math.sin(a))),
        "Wing_L": keys(lambda a: r(0, 0, 24 + bob * 0.4 * math.cos(2 * a))), "Wing_R": keys(lambda a: r(0, 0, -24 - bob * 0.4 * math.cos(2 * a)))}}


def bird_death(length, axis, sign):
    k = length / 1.2
    root = lambda a: tuple(a * sign if i == axis else 0 for i in range(3))
    slack, sunk = (50, -0.05) if axis == 0 and sign > 0 else (0, 0.0)   # on its back the neck hangs and the feathers give
    shut = -80 if axis == 2 else 0   # on its side a bird lies on a folded wing
    return beats(length, [
        (0.0, of(_B0, Root=(0, 0, 0))),
        (0.14 * k, dict(Root=root(-4), Spine=(8, 0, 0), Neck=(16, 0, 0), Head=(18, 0, 0), Leg_L=(16, 0, 0), Leg_R=(-12, 0, 0), **_wings(38))),
        (0.36 * k, dict(Root=root(24), Spine=(0, 0, 0), Neck=(-8, 0, 0), Head=(-20, 0, 0), Leg_L=(30, 0, 0), Leg_R=(18, 0, 0), **_wings(6))),
        (0.66 * k, dict(Root=root(85), Neck=(6, 0, 0), Head=(10, 0, 0), Leg_L=(16, 0, 0), Leg_R=(-10, 0, 0), **_wings(shut * 0.8 + 14)), HARD),
        (0.77 * k, dict(Root=root(80), Neck=(-6, 0, 0), Head=(-10, 0, 0), **_wings(shut + 26))),
        (0.92 * k, dict(Root=root(85), **_wings(shut + 4))),
        (length, {**_B0, **_wings(shut), 'Root': root(85), 'Neck': (slack, 0, 0), 'Head': (slack - 6, 14, 0), 'Leg_L': (8, 0, 0), 'Leg_R': (-6, 0, 0)})], lag={"Head": 0.04, "Wing_L": 0.05, "Wing_R": 0.07}, rest=True, hop=[(0.0, (0, 0, 0)), (0.36 * k, (0, 0, 0)), (0.66 * k, (0, sunk, 0)), (length, (0, sunk, 0))])


BIRD = {
    "idle": lambda: {"length": 3.0, "loop": True, "turn": {
        "Spine": _wave(3.0, (0, 0, 0), (2, 0, 0), 0.0, 2), "Neck": [(0.0, (0, 0, 0)), (0.7, (4, 12, 0)), (1.4, (0, 0, 0)), (2.1, (4, -12, 0)), (2.7, (0, 0, 0))],
        # Heads of birds snap from one look to the next and hold it.
        "Head": [(0.0, (0, 0, 0)), (0.45, (0, 0, 0)), (0.6, (0, 30, 6)), (1.2, (-4, 30, 6)), (1.35, (6, 4, 0)), (1.8, (4, 0, 0)), (1.95, (0, -30, -6)), (2.55, (-4, -30, -6)), (2.7, (0, 0, 0))],
        "Wing_L": [(0.0, (0, 0, 26)), (1.1, (0, 0, 24)), (2.0, (0, 0, 27)), (2.2, (0, 0, 10)), (2.4, (0, 0, 30))],
        "Wing_R": [(0.0, (0, 0, -26)), (0.6, (0, 0, -28)), (0.8, (0, 0, -10)), (1.0, (0, 0, -30)), (2.0, (0, 0, -25))]}},
    "idle_look": lambda: beats(2.0, [(0.0, _B0), (0.18, dict(Head=(0, 42, 8), Neck=(0, 8, 0))), (0.8, dict(Head=(-6, 45, 10), Neck=(0, 8, 0))), (1.0, dict(Head=(0, -42, -8), Neck=(0, -8, 0))),
                                     (1.7, dict(Head=(-6, -45, -10), Neck=(0, -8, 0))), (2.0, _B0)], lag={}),
    "walk": lambda: bird_step(1.0, 32, 0.54, 0.10, 0.0, 9), "run": lambda: bird_step(0.6, 46, 0.375, 0.17, 0.03, 12),
    # In the air: a fast pull down, a slower fold up, the body rising with the stroke.
    "fall": lambda: {"length": 0.9, "loop": True, "turn": {
        "Wing_L": [(0.0, (0, 0, -46)), (0.36, (-10, 0, 40)), (0.62, (8, 0, 6))], "Wing_R": [(0.0, (0, 0, 46)), (0.36, (-10, 0, -40)), (0.62, (8, 0, -6))],
        "Spine": _wave(0.9, (4, 0, 0), (4, 0, 0), 0.1), "Head": _wave(0.9, (-2, 0, 0), (-4, 0, 0), 0.12), "Leg_L": _wave(0.9, (-34, 0, 0), (5, 0, 0), 0.2), "Leg_R": _wave(0.9, (-30, 0, 0), (5, 0, 0), 0.25)},
        "move": {"Root": [(0.0, (0, 0, 0)), (0.36, (0, 0.05, 0))]}},
    "land": lambda: beats(0.32, [(0.0, of(_B0, Spine=(14, 0, 0), Leg_L=(22, 0, 0), Leg_R=(16, 0, 0), **_wings(44))), (0.09, dict(Spine=(-14, 0, 0), Neck=(-8, 0, 0), Head=(10, 0, 0), Leg_L=(16, 0, 0), Leg_R=(-12, 0, 0), **_wings(10))), (0.32, _B0)], lag={"Head": 0.03}, rest=True),
    "attack": lambda: beats(0.5, [
        (0.0, of(_B0, hips=(0, 0, 0))), (0.13, dict(Spine=(16, 0, 0), Neck=(20, 0, 0), Head=(14, 0, 0), Leg_L=(-10, 0, 0), Leg_R=(-14, 0, 0), hips=(0, 0.02, 0.06), **_wings(46))),
        (0.25, dict(Spine=(-20, 0, 0), Neck=(-30, 0, 0), Head=(-20, 0, 0), Leg_L=(24, 0, 0), Leg_R=(14, 0, 0), hips=(0, 0.02, -0.14), **_wings(-26)), HARD),
        (0.31, dict(Spine=(-16, 0, 0), Neck=(-20, 0, 0), Head=(-6, 0, 0), hips=(0, 0.0, -0.12), **_wings(-20))), (0.5, of(_B0, hips=(0, 0, 0)))], lag={}, metres=True, rest=True),
    "hit": lambda: beats(0.34, [(0.0, _B0), (0.06, dict(Spine=(10, 0, 5), Neck=(12, 0, 0), Head=(20, 8, 0), **_wings(26))), (0.16, dict(Spine=(-5, 0, -3), Neck=(-8, 0, 0), Head=(-12, -4, 0), **_wings(-10))), (0.34, _B0)], lag={"Head": 0.02}),
    "death": lambda: bird_death(1.2, 0, 1), "death_back": lambda: bird_death(1.1, 0, 1), "death_forward": lambda: bird_death(1.1, 0, -1), "death_side": lambda: bird_death(1.1, 2, 1),
}


# --- no legs -----------------------------------------------------------------------------------------------------

_S0 = {j: (0, 0, 0) for j in ("Spine_1", "Spine_2", "Spine_3", "Neck", "Head")}


def slither(length, amp, lift, head):
    """One wave from the head to the tail. Each segment turns against the one behind it, and the head cancels the sum so
    the eyes hold their line."""
    n = 16
    w = lambda a, late, x=0.0: [(length * i / n, (x, round(a * math.sin(2 * math.pi * (i / n + late)), 3), 0)) for i in range(n + 1)]
    return {"length": length, "loop": True, "turn": {
        "Spine_1": w(amp, 0.0), "Spine_2": w(amp * 1.5, 0.30, lift * 0.3), "Spine_3": w(amp * 1.4, 0.60, lift), "Neck": w(amp * 0.9, 0.84, lift), "Head": w(head, 0.04, -lift * 1.4)}}


def serpent_death(length, side):
    k, s = length / 1.2, side
    return beats(length, [
        (0.0, of(_S0, Root=(0, 0, 0))),
        (0.16 * k, dict(Root=(0, 0, -6 * s), Spine_2=(4, 18 * s, 0), Spine_3=(10, -26 * s, 0), Neck=(26, -10 * s, 0), Head=(24, 0, 0))),
        (0.40 * k, dict(Root=(0, 0, 30 * s), Spine_1=(0, 14 * s, 0), Spine_2=(2, -26 * s, 0), Spine_3=(6, 30 * s, 0), Neck=(8, 22 * s, 0), Head=(-10, 0, 0))),
        (0.70 * k, dict(Root=(0, 0, 85 * s), Spine_1=(0, -6, 0), Spine_2=(0, 14, 0), Spine_3=(0, -12, 0), Neck=(-6, -12, 0), Head=(-6, 0, 0)), HARD),
        (0.82 * k, dict(Root=(0, 0, 79 * s), Neck=(4, -4, 0), Head=(8, 0, 0))),
        (length, of(_S0, Root=(0, 0, 86 * s), Spine_1=(4, 0, 0), Spine_2=(-6, 0, 0), Spine_3=(-8, 0, 0), Neck=(-6, 0, 0)))], lag={"Head": 0.06, "Neck": 0.04}, rest=True)


SERPENT = {
    "idle": lambda: slither(3.0, 9, 4, 18), "walk": lambda: slither(1.0, 15, 3, 12), "run": lambda: slither(0.6, 21, 5, 15),
    "idle_look": lambda: beats(2.0, [(0.0, _S0), (0.35, dict(Spine_3=(10, 0, 0), Neck=(18, 14, 0), Head=(-16, 34, 0))), (0.8, dict(Neck=(20, 16, 0), Head=(-18, 40, 0))), (1.2, dict(Neck=(20, -14, 0), Head=(-18, -36, 0))), (1.6, dict(Spine_3=(8, 0, 0), Neck=(16, -16, 0), Head=(-14, -40, 0))), (2.0, _S0)], lag={}),
    "fall": lambda: {"length": 0.8, "loop": True, "turn": {"Spine_2": _wave(0.8, (18, 0, 0), (12, 14, 0)), "Spine_3": _wave(0.8, (-12, 0, 0), (12, -18, 0), 0.2), "Neck": _wave(0.8, (6, 0, 0), (12, 10, 0), 0.4)}},
    "land": lambda: beats(0.32, [(0.0, of(_S0, Spine_2=(12, 0, 0), Spine_3=(12, 0, 0))), (0.08, dict(Spine_2=(-6, 0, 0), Spine_3=(-8, 0, 0), Neck=(-14, 0, 0), Head=(10, 0, 0))), (0.32, _S0)], lag={"Head": 0.03}),
    # Coil back in an S, then the whole neck straightens at once.
    "attack": lambda: beats(0.5, [
        (0.0, of(_S0, hips=(0, 0, 0))), (0.15, dict(Spine_1=(0, 16, 0), Spine_2=(6, -34, 0), Spine_3=(26, 34, 0), Neck=(28, -18, 0), Head=(-44, 0, 0), hips=(0, 0, 0.10))),
        (0.25, dict(Spine_1=(0, 0, 0), Spine_2=(2, 0, 0), Spine_3=(4, 0, 0), Neck=(-8, 0, 0), Head=(22, 0, 0), hips=(0, 0, -0.26)), HARD),
        (0.31, dict(Spine_3=(2, 0, 0), Neck=(-10, 0, 0), Head=(-14, 0, 0), hips=(0, 0, -0.24))), (0.5, of(_S0, hips=(0, 0, 0)))], lag={}, metres=True),
    "hit": lambda: beats(0.34, [(0.0, _S0), (0.06, dict(Spine_3=(8, 10, 0), Neck=(16, -14, 0), Head=(16, 12, 0))), (0.17, dict(Spine_3=(-3, -5, 0), Neck=(-8, 6, 0), Head=(-12, -6, 0))), (0.34, _S0)], lag={"Head": 0.03}),
    "death": lambda: serpent_death(1.2, 1), "death_side_left": lambda: serpent_death(1.1, 1), "death_side_right": lambda: serpent_death(1.1, -1),
}
