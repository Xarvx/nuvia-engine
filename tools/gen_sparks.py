"""Makes the models, pictures and sounds of examples/sparks (needs numpy and Pillow): python tools/gen_sparks.py

Everything is made here, from numbers, so that the game has no third-party art; nubi.glb and house.glb come from the other generators.
"""
import os
import shutil
import wave as wavefile
import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont
from gen_models3d import Glb
from gen_animation3d import Skin, turn
from gen_face3d import ball, grid, normals, sparse

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "examples", "sparks")
rng = np.random.default_rng(5)


# ---------------- models ----------------

def flat(pos, idx):
    """One corner per triangle, so that every face has its own light."""
    p = np.asarray(pos, float)[np.asarray(idx)]
    t = p.reshape(-1, 3, 3)
    n = np.cross(t[:, 1] - t[:, 0], t[:, 2] - t[:, 0])
    n /= np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-9)
    return p, np.repeat(n, 3, 0), np.zeros((len(p), 2)), np.arange(len(p))


def star():
    g = Glb()
    pos = [(0, 0, 0.16), (0, 0, -0.16)]
    for i in range(10):
        a, r = i * np.pi / 5, 0.46 if i % 2 == 0 else 0.22
        pos.append((np.sin(a) * r, np.cos(a) * r, 0))
    idx = []
    for i in range(10):
        a, b = 2 + i, 2 + (i + 1) % 10
        idx += [0, b, a, 1, a, b]
    g.node([(*flat(pos, idx), g.material((1, 0.86, 0.35)))])
    g.save(os.path.join(OUT, "star.glb"))


def isle():
    """A floating island of radius 1 and height 1 below its flat top; size stretches it."""
    g, sides = Glb(), 28
    rings = [(0.96, 0.0), (1.0, -0.05), (0.97, -0.15), (0.86, -0.4), (0.58, -0.72), (0.22, -0.95)]
    pos = [(0, 0, 0)]
    for j, (r, y) in enumerate(rings):
        for i in range(sides):
            a = i * 2 * np.pi / sides
            c, s = np.cos(a), np.sin(a)
            k = r / (abs(c) ** 4 + abs(s) ** 4) ** 0.25  # between a circle and a square
            rough = 0 if j < 2 else 0.09
            pos.append((c * k * (1 + rng.uniform(-rough, rough)), y + (rng.uniform(-rough, rough) if j > 2 else 0), s * k * (1 + rng.uniform(-rough, rough))))
    pos.append((0, -1.05, 0))
    at = lambda j, i: 1 + j * sides + i % sides
    green, dirt, stone = [], [], []
    for i in range(sides):
        green += [0, at(0, i + 1), at(0, i)]
        for j in range(len(rings) - 1):
            q = [at(j, i), at(j, i + 1), at(j + 1, i + 1), at(j, i), at(j + 1, i + 1), at(j + 1, i)]
            (green if j < 2 else dirt if j < 3 else stone).extend(q)
        stone += [at(len(rings) - 1, i), at(len(rings) - 1, i + 1), len(pos) - 1]
    g.node([(*flat(pos, green), g.material((0.42, 0.62, 0.38))), (*flat(pos, dirt), g.material((0.52, 0.39, 0.3))), (*flat(pos, stone), g.material((0.42, 0.4, 0.45)))])
    g.save(os.path.join(OUT, "isle.glb"))


def pine():
    g, s = Glb(), Skin()
    bark, leaf = g.material((0.42, 0.3, 0.22)), g.material((0.25, 0.48, 0.38))
    s.lathe(bark, [((0, y, 0), r) for y, r in ((0, 0.16), (0.9, 0.11))], [{"hips": 1}] * 2, 7)
    for y, r, h in ((0.7, 0.95, 1.1), (1.35, 0.75, 1.0), (1.95, 0.52, 0.95)):
        s.lathe(leaf, [((0, y + 0.12, 0), 0.0), ((0, y, 0), r), ((0, y + h, 0), 0.0)], [{"hips": 1}] * 3, 9)
    g.node([plain(s, m) for m in (bark, leaf)])
    g.save(os.path.join(OUT, "pine.glb"))


def plain(s, mat):
    pos, _, idx, _, _ = s.parts[mat]
    return (*flat(pos, idx), mat)


def lighthouse():
    g, s = Glb(), Skin()
    white, red, dark = g.material((0.93, 0.91, 0.86)), g.material((0.78, 0.31, 0.27)), g.material((0.25, 0.26, 0.33))
    one = lambda n: [{"hips": 1}] * n
    width = lambda y: 1.75 - y * 0.115
    for k in range(5):
        a, b = k * 1.4, (k + 1) * 1.4
        s.lathe(white if k % 2 == 0 else red, [((0, a, 0), width(a)), ((0, b, 0), width(b))], one(2), 18)
    s.lathe(dark, [((0, 6.95, 0), 0.9), ((0, 7.0, 0), 1.5), ((0, 7.2, 0), 1.5), ((0, 7.2, 0), 0.0)], one(4), 18)
    for i in range(6):
        t = i * np.pi / 3
        c = np.array((np.cos(t) * 0.85, 0, np.sin(t) * 0.85))
        s.lathe(dark, [(c + (0, 7.2, 0), 0.05), (c + (0, 8.5, 0), 0.05)], one(2), 6)
    s.lathe(red, [((0, 8.55, 0), 0.0), ((0, 8.5, 0), 1.15), ((0, 9.6, 0), 0.0)], one(3), 18)
    g.node([plain(s, m) for m in (white, red, dark)], name="tower")
    g.save(os.path.join(OUT, "lighthouse.glb"))


GRUMP = ["happy", "blink", "squash"]


def grump():
    """A grumpy ball with feet, about 1 m tall, that can be cheered up."""
    def body(m):
        p = ball((0, 0.55, 0), (0.52, 0.47, 0.48), 24, 14)
        for x in (-1, 1):  # two tufts for ears
            p = np.concatenate([p, ball((0.27 * x, 1.0, -0.02), (0.1, 0.17, 0.08), 10, 6, tilt=-0.03 * x)])
        return p, np.concatenate([grid(24, 14), grid(10, 6) + 375, grid(10, 6) + 375 + 77])

    def feet(m):
        return np.concatenate([ball((0.23 * x, 0.08, 0.08), (0.16, 0.09, 0.22), 12, 6) for x in (-1, 1)]), np.concatenate([grid(12, 6), grid(12, 6) + 91])

    def pair(make):
        a, b = make(-1), make(1)
        return np.concatenate([a, b]), np.concatenate([grid(14, 8), grid(14, 8) + len(a)])

    def eyes(m):
        return pair(lambda x: ball((0.18 * x, 0.68, 0.4), (0.115, 0.012 if m == "blink" else 0.13, 0.07), 14, 8, bend=-0.03 if m == "blink" else 0))

    def pupils(m):
        return pair(lambda x: ball((0.155 * x, 0.67, 0.4 if m == "blink" else 0.465), (0.05, 0.008 if m == "blink" else 0.065, 0.03), 14, 8))

    def brows(m):
        y, tilt = (0.87, -0.015) if m == "happy" else (0.79, 0.05)
        return pair(lambda x: ball((0.18 * x, y, 0.43), (0.14, 0.032, 0.05), 14, 8, tilt=tilt * x))

    def mouth(m):
        u, v = np.meshgrid(np.linspace(-1, 1, 17), np.linspace(-1, 1, 7))
        u, v = u.ravel(), v.ravel()
        wide, tall, curve, y0 = (0.2, 0.05, 0.1, 0.40) if m == "happy" else (0.13, 0.016, -0.06, 0.46)
        x = u * wide
        y = y0 + curve * u * u + v * tall * np.sqrt(np.clip(1 - u * u, 0, 1))
        z = 0.48 * np.sqrt(np.clip(1 - (x / 0.52) ** 2 - ((y - 0.55) / 0.47) ** 2, 0, 1)) + 0.012
        return np.stack([x, y, z], -1), grid(16, 6)

    def posed(shape, m):
        p, idx = shape(m)
        if m == "squash":
            p = p * (1.25, 0.45, 1.25)
        return p, idx

    g, prims = Glb(), []
    for colour, shape in (((0.56, 0.45, 0.72), body), ((0.35, 0.28, 0.48), feet), ((0.97, 0.96, 0.92), eyes), ((0.12, 0.1, 0.18), pupils), ((0.27, 0.2, 0.38), brows), ((0.3, 0.1, 0.18), mouth)):
        p, idx = posed(shape, "")
        n = normals(p, idx)
        targets = []
        for m in GRUMP:
            q, _ = posed(shape, m)
            targets.append({"POSITION": sparse(g, q - p), "NORMAL": sparse(g, normals(q, idx) - n if np.abs(q - p).max() > 1e-6 else n * 0)})
        prims.append({"attributes": {"POSITION": g.accessor(p, "VEC3"), "NORMAL": g.accessor(n, "VEC3")}, "indices": g.accessor(idx, "SCALAR"), "material": g.material(colour), "targets": targets})
    g.doc["meshes"].append({"name": "Grump", "primitives": prims, "extras": {"targetNames": GRUMP}})
    g.doc["nodes"].append({"name": "grump", "mesh": 0})

    def clip(name, length, keys, weights, rotation, move):
        t = np.linspace(0, 1, keys)
        at = g.accessor(t * length, "FLOAT")
        w = np.array([[weights.get(m, lambda k: 0)(k) for m in GRUMP] for k in t])
        outs = [("weights", g.accessor(w.ravel(), "FLOAT")), ("rotation", g.accessor([rotation(k) for k in t], "VEC4")), ("translation", g.accessor([move(k) for k in t], "VEC3"))]
        g.doc.setdefault("animations", []).append({"name": name, "samplers": [{"input": at, "output": o} for _, o in outs], "channels": [{"sampler": i, "target": {"node": 0, "path": p}} for i, (p, _) in enumerate(outs)]})
    sin = lambda t, k=1: np.sin(t * k * 2 * np.pi)
    clip("idle", 2.4, 73, {"squash": lambda t: 0.05 + 0.05 * sin(t, 2), "blink": lambda t: np.clip(1.6 - abs(t - 0.6) * 26, 0, 1)}, lambda t: turn(0, 0, 0), lambda t: (0, 0, 0))
    clip("walk", 0.6, 17, {"squash": lambda t: 0.08 + 0.08 * sin(t, 2)}, lambda t: turn(0, 5 * sin(t), 9 * sin(t)), lambda t: (0, 0.05 * abs(sin(t)), 0))
    clip("dance", 0.9, 25, {"squash": lambda t: 0.15 - 0.15 * np.cos(t * 4 * np.pi)}, lambda t: turn(0, 0, 13 * sin(t)), lambda t: (0, 0.22 * abs(sin(t)), 0))
    g.save(os.path.join(OUT, "grump.glb"))


# ---------------- pictures ----------------

def big(size, draw):
    """Drawn four times bigger, so that the edges come out smooth."""
    im = Image.new("RGBA", (size[0] * 4, size[1] * 4))
    draw(ImageDraw.Draw(im))
    return im.resize(size, Image.LANCZOS)


def star_points(cx, cy, r, inner=0.48):
    return [(cx + np.sin(i * np.pi / 5) * r * (1 if i % 2 == 0 else inner), cy - np.cos(i * np.pi / 5) * r * (1 if i % 2 == 0 else inner)) for i in range(10)]


def pictures():
    def heart(fill, line):
        def draw(d):
            t = np.linspace(0, 2 * np.pi, 80)
            x, y = 16 * np.sin(t) ** 3, 13 * np.cos(t) - 5 * np.cos(2 * t) - 2 * np.cos(3 * t) - np.cos(4 * t)
            d.polygon([(96 + a * 5.0, 90 - b * 5.0) for a, b in zip(x, y)], fill=line)
            d.polygon([(96 + a * 4.1, 90 - b * 4.1) for a, b in zip(x, y)], fill=fill)
        return big((48, 48), draw)
    heart((232, 84, 92, 255), (90, 24, 48, 255)).save(os.path.join(OUT, "heart.png"))
    heart((46, 40, 66, 170), (24, 20, 40, 200)).save(os.path.join(OUT, "heart_empty.png"))
    big((48, 48), lambda d: (d.polygon(star_points(96, 100, 92), fill=(120, 70, 20, 255)), d.polygon(star_points(96, 100, 74), fill=(255, 214, 90, 255)))).save(os.path.join(OUT, "spark.png"))
    font = ImageFont.truetype(os.path.join(ROOT, "src", "editor", "fonts", "IBMPlexSans-SemiBold.ttf"), 150)
    for name, text in (("logo.png", "Sparks"), ("logo.es.png", "Chispas")):
        im = Image.new("RGBA", (760, 260))
        d = ImageDraw.Draw(im)
        box = d.textbbox((0, 0), text, font=font)
        x, y = (760 - box[2] - box[0]) / 2, 40
        glow = Image.new("RGBA", im.size)
        gd = ImageDraw.Draw(glow)
        gd.text((x, y), text, font=font, fill=(255, 170, 60, 255), stroke_width=8, stroke_fill=(255, 150, 50, 255))
        im = Image.alpha_composite(im, glow.filter(ImageFilter.GaussianBlur(14)))
        d = ImageDraw.Draw(im)
        d.text((x, y), text, font=font, fill=(255, 240, 200, 255), stroke_width=4, stroke_fill=(96, 52, 40, 255))
        for cx, cy, r in ((x - 28, 78, 26), (x + box[2] + 26, 62, 32), (x + box[2] + 2, 196, 16)):
            d.polygon(star_points(cx, cy, r), fill=(255, 214, 90, 255), outline=(96, 52, 40, 255))
        im.save(os.path.join(OUT, name))


# ---------------- sounds ----------------

RATE = 22050


def sound(name, x, volume=0.7, rate=RATE):
    x = np.asarray(x, float)
    x = x / max(np.abs(x).max(), 1e-9) * volume
    edge = min(200, len(x) // 4)
    x[-edge:] *= np.linspace(1, 0, edge)
    with wavefile.open(os.path.join(OUT, "sounds", name), "wb") as f:
        f.setnchannels(1); f.setsampwidth(2); f.setframerate(rate)
        f.writeframes((x * 32767).astype("<i2").tobytes())


def time(seconds, rate=RATE):
    return np.arange(int(seconds * rate)) / rate


def slide(f0, f1, seconds, decay=6.0):
    t = time(seconds)
    f = f0 * (f1 / f0) ** (t / seconds)
    return np.sin(2 * np.pi * np.cumsum(f) / RATE) * np.exp(-t * decay)


def bell(f, seconds, rate=RATE, decay=5.0):
    t = time(seconds, rate)
    return (np.sin(2 * np.pi * f * t) + 0.4 * np.sin(4 * np.pi * f * t) * np.exp(-t * 6) + 0.15 * np.sin(6 * np.pi * f * t) * np.exp(-t * 10)) * np.exp(-t * decay) * np.minimum(t * 200, 1)


def notes(list_, step, tail, rate=RATE, decay=5.0):
    out = np.zeros(int((len(list_) * step + tail) * rate) + 1)
    for i, f in enumerate(list_):
        b = bell(f, tail, rate, decay)
        a = int(i * step * rate)
        out[a:a + len(b)] += b[:len(out) - a]
    return out


def key(n):
    return 440 * 2 ** ((n - 69) / 12)


def sounds():
    os.makedirs(os.path.join(OUT, "sounds"), exist_ok=True)
    soft = lambda x, k: np.convolve(x, np.ones(k) / k, "same")
    sound("jump.wav", slide(260, 620, 0.22, 9), 0.45)
    t = time(0.12)
    sound("land.wav", soft(rng.normal(size=len(t)), 30) * np.exp(-t * 45), 0.35)
    sound("spark.wav", notes([key(n) for n in (76, 81, 85, 88)], 0.07, 0.7), 0.6)
    sound("happy.wav", np.concatenate([slide(300, 700, 0.12, 4), slide(450, 1000, 0.16, 7)]), 0.55)
    t = time(0.35)
    sound("hurt.wav", (slide(420, 130, 0.35, 6) + 0.4 * soft(rng.normal(size=len(t)), 6) * np.exp(-t * 14)), 0.6)
    sound("lamp.wav", notes([key(n) for n in (64, 71, 76)], 0.09, 1.0, decay=3.5), 0.5)
    sound("click.wav", bell(key(81), 0.09, decay=40), 0.4)
    sound("win.wav", notes([key(n) for n in (69, 73, 76, 81, 76, 81, 85, 88)], 0.16, 2.0, decay=2.2), 0.7)
    t = time(1.1)
    sound("fall.wav", slide(700, 160, 1.1, 1.5), 0.4)

    # a slow night: chords, a bass and a music box; the end runs into the beginning
    rate, beat = 16000, 60 / 80
    chords = [(57, 60, 64), (53, 57, 60), (48, 55, 64), (55, 59, 62), (57, 60, 64), (53, 57, 60), (50, 57, 65), (52, 56, 62)]
    tune = [76, 0, 72, 74, 76, 0, 81, 0, 77, 0, 76, 72, 69, 0, 0, 0, 72, 0, 76, 79, 76, 0, 72, 0, 74, 0, 71, 67, 71, 0, 0, 0,
            76, 0, 72, 74, 76, 0, 84, 0, 81, 0, 77, 76, 77, 0, 0, 0, 74, 0, 77, 81, 77, 0, 74, 0, 76, 0, 71, 68, 71, 0, 0, 0]
    total = int(len(chords) * 4 * beat * rate)
    mix = np.zeros(total)
    def put(x, at):
        i = (int(at * rate) + np.arange(len(x))) % total
        np.add.at(mix, i, x)
    for c, chord in enumerate(chords):
        length = 4 * beat + 0.8
        t = time(length, rate)
        shape = np.minimum(t / 0.7, 1) * np.minimum((length - t) / 0.8, 1)
        for n in chord:
            put(0.11 * shape * (np.sin(2 * np.pi * key(n) * t) + 0.5 * np.sin(2 * np.pi * key(n) * 1.004 * t)), c * 4 * beat)
        for b in (0, 2.5):
            put(0.34 * bell(key(chord[0] - 12), 1.4, rate, 2.5), (c * 4 + b) * beat)
    for i, n in enumerate(tune):
        if n:
            put(0.2 * bell(key(n), 1.6, rate, 3), i * beat / 2)
            put(0.06 * bell(key(n), 1.6, rate, 3), i * beat / 2 + 0.33)
    mix = mix / np.abs(mix).max() * 0.6
    with wavefile.open(os.path.join(OUT, "sounds", "night.wav"), "wb") as f:
        f.setnchannels(1); f.setsampwidth(2); f.setframerate(rate)
        f.writeframes((mix * 32767).astype("<i2").tobytes())


if __name__ == "__main__":
    os.makedirs(OUT, exist_ok=True)
    star(); isle(); pine(); lighthouse(); grump()
    for d, f in (("animation3d", "nubi.glb"), ("models3d", "house.glb")):
        shutil.copy(os.path.join(ROOT, "examples", d, f), OUT)
    for f, to in (("IBMPlexSans-SemiBold.ttf", "font.ttf"), ("OFL.txt", "font-OFL.txt")):
        shutil.copy(os.path.join(ROOT, "src", "editor", "fonts", f), os.path.join(OUT, to))
    pictures()
    sounds()
    print({f: os.path.getsize(os.path.join(d, f)) for d in (OUT, os.path.join(OUT, "sounds")) for f in sorted(os.listdir(d)) if "." in f})
