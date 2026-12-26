"""Makes the model of examples/face3d (needs numpy and Pillow): python tools/gen_face3d.py

face.glb: a head with shape keys (smile, blink...), stored as Blender does: sparse, and with nothing where nothing moves. It
looks along +Z.
"""
import os
import numpy as np
from gen_models3d import Glb
from gen_animation3d import turn

OUT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "examples", "face3d")
MORPHS = ["smile", "sad", "open", "blink", "wide", "frown", "brows_up"]
WIDTH, HEIGHT, DEPTH = 0.92, 1.0, 0.9


def step(a, b, x):
    t = np.clip((x - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


def bump(p, centre, size):
    d = (p - np.array(centre)) / np.array(size)
    return np.exp(-(d * d).sum(-1, keepdims=True))


def head(p, m):
    """Points of the head at rest -> where a morph puts them."""
    out = p.copy()
    if m == "smile":
        for x in (-1, 1):
            out += bump(p, (0.45 * x, -0.2, 0.72), (0.22, 0.2, 0.3)) * np.array((0.05 * x, 0.05, 0.06))
    if m == "sad":
        for x in (-1, 1):
            out += bump(p, (0.45 * x, -0.25, 0.72), (0.25, 0.2, 0.3)) * np.array((-0.01 * x, -0.05, 0.02))
    if m == "open":
        out[:, 1] -= 0.13 * step(0.15, 0.85, -p[:, 1]) * step(-0.6, 0.4, p[:, 2])
    return out


def on_head(x, y, m, out):
    z = DEPTH * np.sqrt(np.clip(1 - (x / WIDTH) ** 2 - (y / HEIGHT) ** 2, 0.02, 1))
    p = np.stack([x, y, z], -1)
    n = p / np.array((WIDTH, HEIGHT, DEPTH)) ** 2
    n /= np.linalg.norm(n, axis=-1, keepdims=True)
    return head(p, m) + n * np.asarray(out)[..., None]


def grid(w, h):
    """Triangles of w x h quads, seen from +Z when x and y grow."""
    a = (np.arange(h)[:, None] * (w + 1) + np.arange(w)[None, :]).ravel()
    return np.stack([a, a + 1, a + w + 2, a, a + w + 2, a + w + 1], -1).ravel()


def ball(centre, size, w=20, h=12, bend=0.0, tilt=0.0):
    u, v = np.meshgrid(np.linspace(0, 2 * np.pi, w + 1), np.linspace(-np.pi / 2, np.pi / 2, h + 1))
    p = np.stack([np.sin(u) * np.cos(v), np.sin(v), np.cos(u) * np.cos(v)], -1).reshape(-1, 3)
    y = p[:, 1] * size[1] + bend * (p[:, 0] ** 2) + tilt * p[:, 0]
    return np.array(centre) + np.stack([p[:, 0] * size[0], y, p[:, 2] * size[2]], -1)


def skin(m):
    w, h = 40, 28
    p = head(ball((0, 0, 0), (WIDTH, HEIGHT, DEPTH), w, h), m)
    parts, idx = [p], [grid(w, h)]
    for c, s in (((0, -0.1, 0.92), (0.1, 0.09, 0.1)), ((0.92, -0.05, 0), (0.09, 0.17, 0.13)), ((-0.92, -0.05, 0), (0.09, 0.17, 0.13))):
        idx.append(grid(16, 10) + sum(map(len, parts)))
        parts.append(ball(c, s, 16, 10))
    return np.concatenate(parts), np.concatenate(idx)


def cap(m):
    p = ball((0, 0.52, -0.12), (0.92, 0.6, 0.92), 32, 14)
    brim = ball((0, 0.6, 0.72), (0.58, 0.045, 0.36), 24, 8)
    return np.concatenate([p, brim]), np.concatenate([grid(32, 14), grid(24, 8) + len(p)])


def eyes(m, shine=False):
    parts, idx = [], []
    for x in (-0.33, 0.33):
        base = on_head(np.array(x), np.array(0.08), "", np.array(0.0))
        size, bend = np.array((0.095, 0.15, 0.05)), 0.0
        if m == "blink":
            size, bend = np.array((0.12, 0.018, 0.045)), -0.04
        if m == "wide":
            size = np.array((0.115, 0.19, 0.055))
        if shine:
            k = 0.0 if m == "blink" else (1.2 if m == "wide" else 1.0)
            base = base + np.array((0.03, 0.055 * k, 0.045 * k + (0.012 if m == "wide" else 0.0)))
            size, bend = np.array((0.028, 0.034, 0.012)) * k, 0.0
        n = sum(map(len, parts))
        idx.append(grid(20, 12) + n)
        parts.append(ball(base, size, bend=bend))
    return np.concatenate(parts), np.concatenate(idx)


def brows(m):
    parts, idx = [], []
    for x in (-1, 1):
        y, tilt = 0.31, 0.0
        if m == "frown":
            y, tilt = 0.25, 0.09 * x
        if m == "sad":
            y, tilt = 0.32, -0.07 * x
        if m == "brows_up":
            y = 0.40
        base = on_head(np.array(0.33 * x), np.array(y), "", np.array(0.02))
        idx.append(grid(20, 12) + sum(map(len, parts)))
        parts.append(ball(base, (0.15, 0.032, 0.05), bend=-0.03, tilt=tilt))
    return np.concatenate(parts), np.concatenate(idx)


def mouth(m, tongue=False):
    w, h = 24, 8
    wide, tall, curve, y0 = 0.2, 0.014, 0.012, -0.42
    if m == "smile":
        wide, tall, curve, y0 = 0.32, 0.022, 0.13, -0.47
    if m == "sad":
        wide, curve, y0 = 0.2, -0.09, -0.40
    if m == "open":
        wide, tall, y0 = 0.17, 0.13, -0.44
    lift = 0.012
    if tongue:  # hidden behind the line of the mouth until it opens
        curve *= 0.62 ** 2  # the same curve, seen on a narrower piece
        wide, tall, y0, lift = wide * 0.62, (0.05 if m == "open" else 0.004), (y0 - 0.065 if m == "open" else y0), 0.02 if m == "open" else 0.004
    u, v = np.meshgrid(np.linspace(-1, 1, w + 1), np.linspace(-1, 1, h + 1))
    u, v = u.ravel(), v.ravel()
    x = wide * u
    y = y0 + curve * u * u + tall * v * np.sqrt(np.clip(1 - u * u, 0, 1))
    if m == "open":  # the jaw already takes the skin down
        y += 0.02
    return on_head(x, y, m, np.full(len(x), lift)), grid(w, h)


def normals(p, idx):
    t = idx.reshape(-1, 3)
    f = np.cross(p[t[:, 1]] - p[t[:, 0]], p[t[:, 2]] - p[t[:, 0]])
    # points in the same place share their normal, so that no seam shows
    _, same = np.unique(np.round(p, 5), axis=0, return_inverse=True)
    same = same.ravel()
    n = np.zeros((same.max() + 1, 3))
    for k in range(3):
        np.add.at(n, same[t[:, k]], f)
    n = n[same]
    size = np.linalg.norm(n, axis=1, keepdims=True)
    return np.where(size > 1e-12, n / np.maximum(size, 1e-12), (0, 0, 1))


def sparse(g, values):
    """An accessor that only keeps the values that are not zero."""
    values = np.asarray(values, np.float32)
    on = np.nonzero(np.abs(values).max(1) > 1e-5)[0]
    acc = {"componentType": 5126, "count": len(values), "type": "VEC3", "min": values.min(0).tolist(), "max": values.max(0).tolist()}
    if len(on):
        acc["sparse"] = {"count": len(on), "indices": {"bufferView": g.view(on.astype(np.uint16).tobytes()), "componentType": 5123}, "values": {"bufferView": g.view(values[on].tobytes())}}
    g.accessors.append(acc)
    return len(g.accessors) - 1


def clip(g, name, length, keys, weights, head_turn):
    times = np.linspace(0, 1, keys)
    at = g.accessor(times * length, "FLOAT")
    w = np.zeros((keys, len(MORPHS)))
    for m, f in weights.items():
        w[:, MORPHS.index(m)] = [f(t) for t in times]
    g.doc.setdefault("animations", []).append({
        "name": name,
        "samplers": [{"input": at, "output": g.accessor(w.ravel(), "FLOAT")}, {"input": at, "output": g.accessor([head_turn(t) for t in times], "VEC4")}],
        "channels": [{"sampler": 0, "target": {"node": 0, "path": "weights"}}, {"sampler": 1, "target": {"node": 0, "path": "rotation"}}]})


def face():
    g = Glb()
    prims = []
    for colour, shape in (((0.96, 0.8, 0.66), skin), ((0.24, 0.55, 0.68), cap), ((0.12, 0.13, 0.2), eyes), ((1, 1, 1), lambda m: eyes(m, True)), ((0.33, 0.22, 0.17), brows), ((0.42, 0.12, 0.14), mouth), ((0.9, 0.45, 0.45), lambda m: mouth(m, True))):
        p, idx = shape("")
        n = normals(p, idx)
        targets = []
        for m in MORPHS:
            q, _ = shape(m)
            targets.append({"POSITION": sparse(g, q - p), "NORMAL": sparse(g, normals(q, idx) - n if np.abs(q - p).max() > 1e-6 else n * 0)})
        prims.append({"attributes": {"POSITION": g.accessor(p, "VEC3"), "NORMAL": g.accessor(n, "VEC3")}, "indices": g.accessor(idx, "SCALAR"), "material": g.material(colour), "targets": targets})
    g.doc["meshes"].append({"name": "Face", "primitives": prims, "weights": [0] * len(MORPHS), "extras": {"targetNames": MORPHS}})
    g.doc["nodes"].append({"name": "head", "mesh": 0})

    wave = lambda t, times=1, off=0.0: np.sin((t * times + off) * 2 * np.pi)
    lid = lambda *when: (lambda t: max(np.clip(1.6 - abs(t - w) * 46, 0, 1) for w in when))
    clip(g, "idle", 5.0, 151, {"blink": lid(0.2, 0.62, 0.68)}, lambda t: turn(2 * wave(t, 2), 7 * wave(t), 2 * wave(t, 1, 0.2)))
    talk = lambda t: 0.75 * np.clip(abs(wave(t, 5)) * (0.65 + 0.35 * wave(t, 2, 0.1)) - 0.08, 0, 1)
    clip(g, "talk", 3.0, 91, {"open": talk, "blink": lid(0.45), "brows_up": lambda t: 0.5 * step(0.2, 0.9, wave(t, 2))}, lambda t: turn(4 * wave(t, 3), 5 * wave(t), 3 * wave(t, 2)))
    g.save(os.path.join(OUT, "face.glb"))


if __name__ == "__main__":
    os.makedirs(OUT, exist_ok=True)
    face()
    print(os.path.getsize(os.path.join(OUT, "face.glb")))
