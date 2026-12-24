"""Makes the models and pictures of examples/models3d (needs numpy and Pillow): python tools/gen_models3d.py

A tiny glTF / OBJ writer, so that the example has no third-party art. Any program that exports .glb or .obj works as well.
"""
import json, os, struct
import numpy as np
from PIL import Image

OUT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "examples", "models3d")
rng = np.random.default_rng(7)


def noise(n, cells):
    """Smooth noise 0..1 that repeats."""
    g = rng.random((cells, cells))
    t = np.arange(n) * cells / n
    i = t.astype(int)
    f = t - i
    f = f * f * (3 - 2 * f)
    a, b = i % cells, (i + 1) % cells
    fy, fx = f[:, None], f[None, :]
    return (g[a][:, a] * (1 - fx) + g[a][:, b] * fx) * (1 - fy) + (g[b][:, a] * (1 - fx) + g[b][:, b] * fx) * fy


def shade(base, amount):
    return np.clip(np.array(base)[None, None, :] * (1 + amount[:, :, None]), 0, 255).astype(np.uint8)


def pictures():
    n = 128
    detail = (noise(n, 8) + noise(n, 16) * 0.6 + noise(n, 64) * 0.5) / 2.1 - 0.5
    Image.fromarray(shade((112, 150, 84), detail * 0.7)).save(os.path.join(OUT, "grass.png"))

    y, x = np.mgrid[0:n, 0:n]
    row = y // 16
    bx = (x + (row % 2) * 16) % n
    mortar = (y % 16 < 2) | (bx % 32 < 2)
    tone = rng.random((8, 4))[row, bx // 32] * 0.35 - 0.2 + (noise(n, 64) - 0.5) * 0.15
    brick = np.where(mortar[:, :, None], shade((205, 196, 180), (noise(n, 64) - 0.5) * 0.15), shade((186, 104, 78), tone))
    bricks = Image.fromarray(brick.astype(np.uint8))

    n = 64
    y, x = np.mgrid[0:n, 0:n]
    grain = (noise(n, 4)[:, :1] * 0 + noise(n, 32) - 0.5) * 0.25 + ((y // 13) % 2) * 0.08 - (y % 13 == 0) * 0.35
    wood = shade((196, 146, 88), grain)
    edge = (x < 7) | (x >= n - 7) | (y < 7) | (y >= n - 7) | (np.abs(x - y) < 5)
    rim = (x == 7) | (x == n - 8) | (y == 7) | (y == n - 8)
    wood = np.where(edge[:, :, None], shade((158, 108, 62), (noise(n, 32) - 0.5) * 0.25), wood)
    wood = np.where((rim & ~(np.abs(x - y) < 5))[:, :, None], (wood * 0.65).astype(np.uint8), wood)
    Image.fromarray(wood.astype(np.uint8)).save(os.path.join(OUT, "crate.png"))

    n = 128
    leaves = np.zeros((n, n, 4), np.uint8)
    leaves[:, :, :3] = (70, 120, 60)
    y, x = np.mgrid[0:n, 0:n]
    for _ in range(420):
        r, a = 58 * np.sqrt(rng.random()), rng.random() * 2 * np.pi
        cx, cy = 64 + np.cos(a) * r, 64 + np.sin(a) * r
        turn, size = rng.random() * np.pi, 4 + rng.random() * 3
        u, v = (x - cx) * np.cos(turn) + (y - cy) * np.sin(turn), -(x - cx) * np.sin(turn) + (y - cy) * np.cos(turn)
        inside = (u / size) ** 2 + (v / (size * 0.5)) ** 2 < 1
        leaves[inside] = (*(np.array((82, 142, 66)) * (0.75 + rng.random() * 0.55)).astype(int), 255)
    Image.fromarray(leaves).save(os.path.join(OUT, "leaves.png"))
    return bricks


class Glb:
    def __init__(self):
        self.bin, self.views, self.accessors = b"", [], []
        self.roots = None  # nodes without parent, None = all
        self.doc = {"asset": {"version": "2.0", "generator": "Nuvia tools/gen_models3d.py"}, "materials": [], "images": [], "textures": [], "nodes": [], "meshes": []}

    def view(self, data):
        self.bin += b"\0" * (-len(self.bin) % 4)
        self.views.append({"buffer": 0, "byteOffset": len(self.bin), "byteLength": len(data)})
        self.bin += data
        return len(self.views) - 1

    def accessor(self, a, kind):
        a = np.asarray(a)
        number, code, kind = {"SCALAR": (np.uint16, 5123, kind), "JOINTS": (np.uint8, 5121, "VEC4"), "FLOAT": (np.float32, 5126, "SCALAR")}.get(kind, (np.float32, 5126, kind))
        a = a.astype(number)
        acc = {"bufferView": self.view(a.tobytes()), "componentType": code, "count": len(a), "type": kind}
        if kind == "VEC3":
            acc["min"], acc["max"] = a.min(0).tolist(), a.max(0).tolist()
        self.accessors.append(acc)
        return len(self.accessors) - 1

    def picture(self, path_or_image):
        import io
        f = io.BytesIO()
        path_or_image.save(f, "PNG")
        self.doc["images"].append({"bufferView": self.view(f.getvalue()), "mimeType": "image/png"})
        self.doc["textures"].append({"source": len(self.doc["images"]) - 1})
        return len(self.doc["textures"]) - 1

    def material(self, rgb=(1, 1, 1), texture=None):
        pbr = {"baseColorFactor": [*[((c + 0.055) / 1.055) ** 2.4 if c > 0.04045 else c / 12.92 for c in rgb], 1], "metallicFactor": 0}
        if texture is not None:
            pbr["baseColorTexture"] = {"index": texture}
        self.doc["materials"].append({"pbrMetallicRoughness": pbr})
        return len(self.doc["materials"]) - 1

    def node(self, prims, **transform):
        out = []
        for pos, nrm, uv, idx, mat in prims:
            out.append({"attributes": {"POSITION": self.accessor(pos, "VEC3"), "NORMAL": self.accessor(nrm, "VEC3"), "TEXCOORD_0": self.accessor(uv, "VEC2")}, "indices": self.accessor(idx, "SCALAR"), "material": mat})
        self.doc["meshes"].append({"primitives": out})
        self.doc["nodes"].append({"mesh": len(self.doc["meshes"]) - 1, **transform})

    def save(self, name):
        self.bin += b"\0" * (-len(self.bin) % 4)
        doc = {k: v for k, v in self.doc.items() if v}
        doc.update(scene=0, scenes=[{"nodes": self.roots or list(range(len(doc["nodes"])))}], bufferViews=self.views, accessors=self.accessors, buffers=[{"byteLength": len(self.bin)}])
        js = json.dumps(doc, separators=(",", ":")).encode()
        js += b" " * (-len(js) % 4)
        total = 12 + 8 + len(js) + 8 + len(self.bin)
        with open(os.path.join(OUT, name), "wb") as f:
            f.write(struct.pack("<4sII", b"glTF", 2, total) + struct.pack("<II", len(js), 0x4E4F534A) + js + struct.pack("<II", len(self.bin), 0x004E4942) + self.bin)


def boxes(items, mat, tile=2.0):
    """Boxes (lo, hi) with a picture every `tile` metres."""
    pos, nrm, uv, idx = [], [], [], []
    for lo, hi in items:
        lo, hi = np.array(lo, float), np.array(hi, float)
        for axis in range(3):
            for side in (0, 1):
                u, v = [(2, 1), (0, 2), (0, 1)][axis]
                n = np.zeros(3)
                n[axis] = side * 2 - 1
                b = len(pos)
                for s, t in ((0, 0), (1, 0), (1, 1), (0, 1)):
                    p = lo.copy()
                    p[axis] = (lo, hi)[side][axis]
                    p[u], p[v] = (lo, hi)[s][u], (lo, hi)[t][v]
                    pos.append(p); nrm.append(n); uv.append((p[u] / tile, -p[v] / tile))
                a, c, d = np.array(pos[b]), np.array(pos[b + 1]), np.array(pos[b + 2])
                right_way = np.dot(np.cross(c - a, d - a), n) > 0
                idx += [b, b + 1, b + 2, b, b + 2, b + 3] if right_way else [b, b + 2, b + 1, b, b + 3, b + 2]
    return pos, nrm, uv, idx, mat


def house(bricks):
    g = Glb()
    wall, wood, tiles = g.material(texture=g.picture(bricks)), g.material((0.45, 0.31, 0.2)), g.material((0.66, 0.3, 0.24))
    # four walls with a door in the front and a window on each side
    w = [((-3, 0, -2.5), (3, 2.8, -2.2)),
         ((-3, 0, 2.2), (-0.8, 2.8, 2.5)), ((0.8, 0, 2.2), (3, 2.8, 2.5)), ((-0.8, 2.2, 2.2), (0.8, 2.8, 2.5))]
    for x in (-3, 2.7):
        w += [((x, 0, -2.2), (x + 0.3, 1, 2.2)), ((x, 1.9, -2.2), (x + 0.3, 2.8, 2.2)), ((x, 1, -2.2), (x + 0.3, 1.9, -0.8)), ((x, 1, 0.8), (x + 0.3, 1.9, 2.2))]
    frame = [((-0.95, 0, 2.15), (-0.8, 2.3, 2.55)), ((0.8, 0, 2.15), (0.95, 2.3, 2.55)), ((-0.95, 2.2, 2.15), (0.95, 2.35, 2.55)), ((-3, -0.02, -2.5), (3, 0.03, 2.5))]
    # roof: a prism along z
    e, h, z = 3.4, 1.7, 2.9
    quads = [[(-e, 2.6, z), (0, 2.6 + h, z), (0, 2.6 + h, -z), (-e, 2.6, -z)][::-1], [(e, 2.6, z), (0, 2.6 + h, z), (0, 2.6 + h, -z), (e, 2.6, -z)], [(-e, 2.6, z), (e, 2.6, z), (e, 2.6, -z), (-e, 2.6, -z)][::-1]]
    pos, nrm, uv, idx = [], [], [], []
    def face(pts, out):
        pts = [np.array(p, float) for p in pts]
        n = np.cross(pts[1] - pts[0], pts[2] - pts[0]); n /= np.linalg.norm(n)
        if np.dot(n, out) < 0:
            pts, n = pts[::-1], -n
        b = len(pos)
        for p in pts:
            pos.append(p); nrm.append(n); uv.append((p[2], p[0]))
        for i in range(1, len(pts) - 1):
            idx.extend([b, b + i, b + i + 1])
    face(quads[0], (-1, 1, 0)); face(quads[1], (1, 1, 0)); face(quads[2], (0, -1, 0))
    face([(-e, 2.6, z), (e, 2.6, z), (0, 2.6 + h, z)], (0, 0, 1)); face([(-e, 2.6, -z), (e, 2.6, -z), (0, 2.6 + h, -z)], (0, 0, -1))
    g.node([boxes(w, wall), boxes(frame, wood), (pos, nrm, uv, idx, tiles)])
    g.node([boxes([((-0.35, 0, -0.35), (0.35, 2.2, 0.35))], wall)], translation=[1.6, 2.6, -1.2])  # chimney, its own node
    g.save("house.glb")


def height(x, z):
    r = np.hypot(x, z)
    hills = 1.5 * np.sin(x * 0.23 + 1) * np.cos(z * 0.19) + 0.8 * np.sin(x * 0.11 - z * 0.27)
    k = np.clip((r - 6) / 10, 0, 1)
    edge = np.clip((r - 22) / 8, 0, 1)
    return hills * k * k * (3 - 2 * k) + edge * edge * 5


def island():
    n, size = 49, 60.0
    line = np.linspace(-size / 2, size / 2, n)
    x, z = np.meshgrid(line, line)
    pos = np.stack([x, height(x, z), z], -1).reshape(-1, 3)
    d = 0.05
    nrm = np.stack([height(x - d, z) - height(x + d, z), np.full_like(x, 2 * d), height(x, z - d) - height(x, z + d)], -1).reshape(-1, 3)
    nrm /= np.linalg.norm(nrm, axis=1, keepdims=True)
    uv = np.stack([x, z], -1).reshape(-1, 2) / 5
    idx = []
    for j in range(n - 1):
        for i in range(n - 1):
            a, b, c, e = j * n + i, j * n + i + 1, (j + 1) * n + i, (j + 1) * n + i + 1
            idx += [a, c, b, b, c, e]
    g = Glb()
    g.node([(pos, nrm, uv, idx, g.material(texture=g.picture(Image.open(os.path.join(OUT, "grass.png")))))])
    g.save("island.glb")


def tree():
    out = ["# Nuvia tools/gen_models3d.py", "mtllib tree.mtl"]
    v, vt, faces = [], [], {"bark": [], "leaves": []}
    sides = 7
    for y, r in ((0, 0.22), (1.6, 0.12)):
        for i in range(sides):
            a = i * 2 * np.pi / sides
            v.append((np.cos(a) * r, y, np.sin(a) * r))
    vt.append((0, 0))
    for i in range(sides):
        k = (i + 1) % sides
        faces["bark"].append([(i + 1, 1), (i + 1 + sides, 1), (k + 1 + sides, 1), (k + 1, 1)])
    first = len(vt) + 1
    vt += [(0, 0), (1, 0), (1, 1), (0, 1)]
    for i in range(5):  # crossed cards, seen from both sides
        a, tilt = i * np.pi / 5, (0.35 if i % 2 else -0.35)
        right, up = np.array([np.cos(a), 0, np.sin(a)]), np.array([-np.sin(a) * tilt, 1, np.cos(a) * tilt])
        c, b = np.array([0, 2.3, 0]), len(v) + 1
        for s, t in ((-1, -1), (1, -1), (1, 1), (-1, 1)):
            v.append(tuple(c + right * s * 1.25 + up * t * 1.15))
        card = [(b + j, first + j) for j in range(4)]
        faces["leaves"] += [card, card[::-1]]
    out += ["v %.4f %.4f %.4f" % tuple(p) for p in v] + ["vt %g %g" % t for t in vt]
    for name, fs in faces.items():
        out.append("usemtl " + name)
        out += ["f " + " ".join("%d/%d" % c for c in f) for f in fs]
    open(os.path.join(OUT, "tree.obj"), "w", newline="\n").write("\n".join(out) + "\n")
    open(os.path.join(OUT, "tree.mtl"), "w", newline="\n").write("newmtl bark\nKd 0.42 0.3 0.21\n\nnewmtl leaves\nKd 1 1 1\nmap_Kd leaves.png\n")


def rock():
    # a lumpy ball without normals: the engine makes flat faces
    v, f = [(0, 0.5, 0), (0, -0.5, 0)], []
    rings, sides = 4, 8
    for j in range(1, rings):
        for i in range(sides):
            a, b, r = i * 2 * np.pi / sides, j * np.pi / rings, 0.5 * (0.8 + rng.random() * 0.3)
            v.append((np.sin(b) * np.cos(a) * r * 1.2, np.cos(b) * r * 0.85, np.sin(b) * np.sin(a) * r))
    at = lambda j, i: 3 + (j - 1) * sides + i % sides
    for i in range(sides):
        f.append((1, at(1, i + 1), at(1, i))); f.append((2, at(rings - 1, i), at(rings - 1, i + 1)))
        for j in range(1, rings - 1):
            f.append((at(j, i), at(j, i + 1), at(j + 1, i + 1), at(j + 1, i)))
    open(os.path.join(OUT, "rock.obj"), "w", newline="\n").write("# Nuvia tools/gen_models3d.py\n" + "".join("v %.4f %.4f %.4f\n" % p for p in v) + "".join("f " + " ".join(map(str, q)) + "\n" for q in f))


if __name__ == "__main__":
    os.makedirs(OUT, exist_ok=True)
    house(pictures())
    island()
    tree()
    rock()
    print({f: os.path.getsize(os.path.join(OUT, f)) for f in sorted(os.listdir(OUT))})
