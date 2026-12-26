"""Makes the models of examples/animation3d (needs numpy and Pillow): python tools/gen_animation3d.py

nubi.glb: a small character with a skeleton. windmill.glb: parts that turn, without a skeleton. Both look along +Z, as glTF
says models should.
"""
import os
import numpy as np
from gen_models3d import Glb, boxes

OUT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "examples", "animation3d")


def turn(x=0.0, y=0.0, z=0.0):
    """Quaternion of Y * X * Z turns, in degrees."""
    def axis(a, k):
        q = np.zeros(4)
        q[k], q[3] = np.sin(np.radians(a) / 2), np.cos(np.radians(a) / 2)
        return q
    def mul(a, b):
        return np.array([*(a[3] * b[:3] + b[3] * a[:3] + np.cross(a[:3], b[:3])), a[3] * b[3] - a[:3] @ b[:3]])
    return mul(mul(axis(y, 1), axis(x, 0)), axis(z, 2))


def clip(g, name, length, tracks, keys=9):
    """tracks: (node, "rotation" | "translation", function of the time, 0 to 1)."""
    times = np.linspace(0, 1, keys)
    at = g.accessor(times * length, "FLOAT")
    channels, samplers = [], []
    for node, path, f in tracks:
        values = np.array([f(t) for t in times])
        channels.append({"sampler": len(samplers), "target": {"node": node, "path": path}})
        samplers.append({"input": at, "output": g.accessor(values, "VEC4" if path == "rotation" else "VEC3")})
    g.doc.setdefault("animations", []).append({"name": name, "channels": channels, "samplers": samplers})


# ---------------- character ----------------

BONES = [  # name, parent, where it is
    ("hips", None, (0, 0.72, 0)), ("chest", "hips", (0, 0.92, 0)), ("head", "chest", (0, 1.18, 0)),
    ("arm.L", "chest", (0.25, 1.08, 0)), ("hand.L", "arm.L", (0.31, 0.84, 0)), ("arm.R", "chest", (-0.25, 1.08, 0)), ("hand.R", "arm.R", (-0.31, 0.84, 0)),
    ("leg.L", "hips", (0.11, 0.68, 0)), ("foot.L", "leg.L", (0.11, 0.38, 0)), ("leg.R", "hips", (-0.11, 0.68, 0)), ("foot.R", "leg.R", (-0.11, 0.38, 0)),
]
B = {b[0]: i for i, b in enumerate(BONES)}


class Skin:
    def __init__(self):
        self.parts = {}

    def lathe(self, mat, rings, weights, sides=14, squash=1.0):
        """Rings (centre, radius) from bottom to top; weights: per ring, {bone: share}."""
        pos, nrm, idx, joints, share = self.parts.setdefault(mat, ([], [], [], [], []))
        first = len(pos)
        c, r = np.array([q[0] for q in rings], float), np.array([q[1] for q in rings], float)
        for j in range(len(rings)):
            a, b = max(j - 1, 0), min(j + 1, len(rings) - 1)
            along = np.linalg.norm(c[b] - c[a]) + 1e-6
            slope = (r[b] - r[a]) / along
            w = list(weights[j].items()) + [("hips", 0)] * 4
            for i in range(sides + 1):
                t = i * 2 * np.pi / sides
                out = np.array([np.sin(t), 0, np.cos(t) * squash])
                n = np.array([np.sin(t), -slope, np.cos(t) / squash])
                if r[j] < 1e-3:
                    n = np.array([0, -1.0 if j == 0 else 1.0, 0])
                pos.append(c[j] + out * r[j]); nrm.append(n / np.linalg.norm(n))
                joints.append([B[k] for k, _ in w[:4]]); share.append([v for _, v in w[:4]])
        for j in range(len(rings) - 1):
            for i in range(sides):
                a, b = first + j * (sides + 1) + i, first + (j + 1) * (sides + 1) + i
                idx += [a, a + 1, b + 1, a, b + 1, b]

    def ball(self, mat, centre, size, bone, sides=14):
        x, y, z = size
        t = np.linspace(-np.pi / 2, np.pi / 2, 9)
        self.lathe(mat, [((centre[0], centre[1] + np.sin(a) * y, centre[2]), np.cos(a) * x) for a in t], [{bone: 1}] * 9, sides, z / x)


def nubi():
    g, s = Glb(), Skin()
    cloth, skin, dark, boots = g.material((0.24, 0.55, 0.68)), g.material((0.96, 0.8, 0.66)), g.material((0.16, 0.17, 0.24)), g.material((0.86, 0.42, 0.29))
    # body: hips and chest share the waist
    y = [0.62, 0.64, 0.72, 0.8, 0.88, 0.96, 1.06, 1.13, 1.17]
    r = [0.0, 0.13, 0.19, 0.2, 0.205, 0.21, 0.2, 0.13, 0.0]
    mix = [0, 0, 0, 0.25, 0.6, 0.9, 1, 1, 1]
    s.lathe(cloth, [((0, a, 0), b) for a, b in zip(y, r)], [{"chest": m, "hips": 1 - m} for m in mix], 18, 0.8)
    s.ball(skin, (0, 1.38, 0), (0.24, 0.24, 0.23), "head", 20)
    s.ball(cloth, (0, 1.47, -0.03), (0.255, 0.19, 0.25), "head", 20)  # cap
    s.ball(cloth, (0, 1.42, 0.2), (0.16, 0.025, 0.12), "head", 14)
    for x in (-0.085, 0.085):
        s.ball(dark, (x, 1.35, 0.212), (0.026, 0.042, 0.02), "head", 8)
    for side, x in (("L", 1), ("R", -1)):
        top, elbow, end = np.array(BONES[B["arm." + side]][2]), np.array(BONES[B["hand." + side]][2]), np.array((0.34 * x, 0.62, 0))
        way = lambda t: top + (elbow - top) * min(t, 1) + (end - elbow) * max(t - 1, 0)
        t = [2, 1.7, 1.35, 1.15, 1, 0.85, 0.6, 0.2, 0, -0.2]
        bend = [1, 1, 1, 0.8, 0.5, 0.2, 0, 0, 0, 0]
        s.lathe(cloth, [(way(a), b) for a, b in zip(t, [0.045, 0.055, 0.06, 0.062, 0.063, 0.064, 0.066, 0.068, 0.06, 0.0])], [{"hand." + side: m, "arm." + side: 1 - m} for m in bend])
        s.ball(skin, end - (0, 0.02, 0), (0.068, 0.075, 0.068), "hand." + side)
        lx = 0.11 * x
        y = [0.08, 0.2, 0.3, 0.35, 0.38, 0.41, 0.46, 0.58, 0.7]
        bend = [1, 1, 1, 0.8, 0.5, 0.2, 0, 0, 0]
        s.lathe(dark, [((lx, a, 0), b) for a, b in zip(y, [0.07, 0.07, 0.074, 0.076, 0.078, 0.08, 0.084, 0.09, 0.07])], [{"foot." + side: m, "leg." + side: 1 - m} for m in bend])
        s.ball(boots, (lx, 0.075, 0.04), (0.085, 0.075, 0.14), "foot." + side)

    prims = []
    for mat, (pos, nrm, idx, joints, share) in s.parts.items():
        prims.append({"attributes": {"POSITION": g.accessor(pos, "VEC3"), "NORMAL": g.accessor(nrm, "VEC3"), "JOINTS_0": g.accessor(joints, "JOINTS"), "WEIGHTS_0": g.accessor(share, "VEC4")}, "indices": g.accessor(idx, "SCALAR"), "material": mat})
    g.doc["meshes"].append({"primitives": prims})
    where = {n: np.array(p, float) for n, _, p in BONES}
    for name, parent, p in BONES:
        node = {"name": name, "translation": (where[name] - (where[parent] if parent else 0)).tolist()}
        kids = [B[n] for n, up, _ in BONES if up == name]
        if kids:
            node["children"] = kids
        g.doc["nodes"].append(node)
    inverse = [[1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, *(-where[n]).tolist(), 1] for n, _, _ in BONES]
    g.doc["skins"] = [{"joints": list(range(len(BONES))), "inverseBindMatrices": g.accessor(inverse, "MAT4")}]
    g.doc["nodes"].append({"name": "Nubi", "mesh": 0, "skin": 0})
    g.roots = [0, len(BONES)]

    wave = lambda t, off=0.0: np.sin((t + off) * 2 * np.pi)
    rot = lambda bone, f: (B[bone], "rotation", f)
    hips = lambda f: (0, "translation", lambda t: where["hips"] + f(t))
    clip(g, "idle", 2.4, [
        hips(lambda t: (0, -0.008 + 0.008 * wave(t), 0)), rot("chest", lambda t: turn(1.5 * wave(t, 0.1))), rot("head", lambda t: turn(-1.5 * wave(t, 0.1), 5 * wave(t))),
        rot("arm.L", lambda t: turn(2 * wave(t), 0, 4 + 2 * wave(t, 0.2))), rot("arm.R", lambda t: turn(-2 * wave(t), 0, -4 - 2 * wave(t, 0.2))), rot("hand.L", lambda t: turn(-10)), rot("hand.R", lambda t: turn(-10))], 13)

    def stride(name, length, leg, knee, arm, elbow, lean, bob):
        clip(g, name, length, [
            hips(lambda t: (0, -bob + bob * abs(wave(t)), 0)), rot("hips", lambda t: turn(lean, 6 * wave(t))), rot("chest", lambda t: turn(lean * 0.5, -14 * wave(t))), rot("head", lambda t: turn(-lean, 8 * wave(t))),
            rot("leg.L", lambda t: turn(-leg * wave(t) - lean)), rot("leg.R", lambda t: turn(leg * wave(t) - lean)),
            rot("foot.L", lambda t: turn(6 + knee * max(wave(t, 0.22), 0))), rot("foot.R", lambda t: turn(6 + knee * max(-wave(t, 0.22), 0))),
            rot("arm.L", lambda t: turn(arm * wave(t), 0, 7)), rot("arm.R", lambda t: turn(-arm * wave(t), 0, -7)),
            rot("hand.L", lambda t: turn(-elbow)), rot("hand.R", lambda t: turn(-elbow))], 17)
    stride("walk", 0.9, 28, 40, 26, 18, 3, 0.02)
    stride("run", 0.6, 46, 85, 48, 80, 12, 0.05)
    up = lambda t: np.sin(np.clip(t, 0, 1) * np.pi)
    clip(g, "jump", 0.7, [
        hips(lambda t: (0, -0.06 * up(t * 5) + 0.02 * up(t), 0)), rot("chest", lambda t: turn(-10 * up(t))), rot("head", lambda t: turn(8 * up(t))),
        rot("leg.L", lambda t: turn(-55 * up(t))), rot("foot.L", lambda t: turn(75 * up(t))), rot("leg.R", lambda t: turn(-10 * up(t))), rot("foot.R", lambda t: turn(50 * up(t))),
        rot("arm.L", lambda t: turn(-30 * up(t), 0, 95 * up(t))), rot("arm.R", lambda t: turn(-30 * up(t), 0, -95 * up(t))), rot("hand.L", lambda t: turn(-20)), rot("hand.R", lambda t: turn(-20))], 15)
    hold = lambda t: np.clip(min(t, 1 - t) * 6, 0, 1)
    clip(g, "wave", 1.8, [
        rot("chest", lambda t: turn(0, 0, 4 * hold(t))), rot("head", lambda t: turn(0, 0, -8 * hold(t))),
        rot("arm.R", lambda t: turn(0, 0, -4 - 131 * hold(t))), rot("hand.R", lambda t: turn(-10 * (1 - hold(t)), 0, hold(t) * (-20 + 28 * wave(t * 3)))),
        rot("arm.L", lambda t: turn(0, 0, 5)), rot("hand.L", lambda t: turn(-10))], 25)
    g.save(os.path.join(OUT, "nubi.glb"))


# ---------------- windmill ----------------

def windmill():
    g = Glb()
    wall, wood, sail = g.material((0.93, 0.89, 0.8)), g.material((0.47, 0.33, 0.24)), g.material((0.98, 0.95, 0.88))
    s = Skin()
    s.lathe(wall, [((0, y, 0), r) for y, r in ((0, 1.5), (2, 1.25), (4, 1.0))], [{"hips": 1}] * 3, 10)
    s.lathe(wood, [((0, y, 0), r) for y, r in ((3.95, 1.2), (4.0, 1.2), (5.1, 0.0))], [{"hips": 1}] * 3, 10)
    def plain(mat):
        pos, nrm, idx, _, _ = s.parts[mat]
        return pos, nrm, np.zeros((len(pos), 2)), idx, mat
    door = boxes([((-0.4, 0, 1.2), (0.4, 1.3, 1.52))], wood)
    g.node([plain(wall), plain(wood), door])
    arms = [boxes([((-0.06, -3, 0.05), (0.06, 3, 0.15)), ((-3, -0.06, 0.05), (3, 0.06, 0.15)), ((-0.2, -0.2, -0.5), (0.2, 0.2, 0.25))], wood)]
    # each sail sits on one side of its arm
    cloth = [((0.06, 0.7, 0.08), (0.7, 2.9, 0.12)), ((-0.7, -2.9, 0.08), (-0.06, -0.7, 0.12)), ((0.7, -0.7, 0.08), (2.9, -0.06, 0.12)), ((-2.9, 0.06, 0.08), (-0.7, 0.7, 0.12))]
    g.node([*arms, boxes(cloth, sail)], name="sails", translation=[0, 4.2, 1.45])
    clip(g, "spin", 8, [(1, "rotation", lambda t: turn(0, 0, -360 * t))], 9)
    g.save(os.path.join(OUT, "windmill.glb"))


if __name__ == "__main__":
    os.makedirs(OUT, exist_ok=True)
    nubi()
    windmill()
    print({f: os.path.getsize(os.path.join(OUT, f)) for f in sorted(os.listdir(OUT))})
