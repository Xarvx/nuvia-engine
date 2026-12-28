"""Makes the letters, the sounds and the small pictures of examples/lamplighter (needs numpy, Pillow and fontTools):
python tools/gen_lamplighter.py

They are made here, from numbers. The big pictures (who is in the night, the trees, the title...) are not: art/ORIGIN.txt says
where they come from.
"""
import os
import wave as wavefile
import numpy as np
from PIL import Image, ImageDraw
from fontTools.fontBuilder import FontBuilder
from fontTools.pens.ttGlyphPen import TTGlyphPen

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "examples", "lamplighter")
rng = np.random.default_rng(11)


# ---------------- letters ----------------

# Each one row by row, from the top of the capitals; the eighth and the ninth go under the line. A font_size of 11 makes each of
# these squares one pixel of the game.
LETTERS = {
    "A": ".###. #...# #...# ##### #...# #...# #...#", "B": "####. #...# #...# ####. #...# #...# ####.",
    "C": ".###. #...# #.... #.... #.... #...# .###.", "D": "####. #...# #...# #...# #...# #...# ####.",
    "E": "#### #... #... ###. #... #... ####", "F": "#### #... #... ###. #... #... #...",
    "G": ".###. #...# #.... #.### #...# #...# .###.", "H": "#...# #...# #...# ##### #...# #...# #...#",
    "I": "### .#. .#. .#. .#. .#. ###", "J": "..## ...# ...# ...# ...# #..# .##.",
    "K": "#...# #..#. #.#.. ##... #.#.. #..#. #...#", "L": "#... #... #... #... #... #... ####",
    "M": "#...# ##.## #.#.# #.#.# #...# #...# #...#", "N": "#...# ##..# #.#.# #.#.# #..## #...# #...#",
    "O": ".###. #...# #...# #...# #...# #...# .###.", "P": "####. #...# #...# ####. #.... #.... #....",
    "Q": ".###. #...# #...# #...# #.#.# #..#. .##.#", "R": "####. #...# #...# ####. #.#.. #..#. #...#",
    "S": ".#### #.... #.... .###. ....# ....# ####.", "T": "##### ..#.. ..#.. ..#.. ..#.. ..#.. ..#..",
    "U": "#...# #...# #...# #...# #...# #...# .###.", "V": "#...# #...# #...# #...# #...# .#.#. ..#..",
    "W": "#...# #...# #...# #.#.# #.#.# #.#.# .#.#.", "X": "#...# #...# .#.#. ..#.. .#.#. #...# #...#",
    "Y": "#...# #...# .#.#. ..#.. ..#.. ..#.. ..#..", "Z": "##### ....# ...#. ..#.. .#... #.... #####",
    "a": ".... .... .##. ...# .### #..# .###", "b": "#... #... ###. #..# #..# #..# ###.",
    "c": "... ... .## #.. #.. #.. .##", "d": "...# ...# .### #..# #..# #..# .###",
    "e": ".... .... .##. #..# #### #... .###", "f": "..# .#. ### .#. .#. .#. .#.",
    "g": ".... .... .### #..# #..# #..# .### ...# .##.", "h": "#... #... ###. #..# #..# #..# #..#",
    "i": "# . # # # # #", "j": ".# .. .# .# .# .# .# .# #.",
    "k": "#... #... #..# #.#. ##.. #.#. #..#", "l": "#. #. #. #. #. #. .#",
    "m": "..... ..... ####. #.#.# #.#.# #.#.# #.#.#", "n": ".... .... ###. #..# #..# #..# #..#",
    "o": ".... .... .##. #..# #..# #..# .##.", "p": ".... .... ###. #..# #..# #..# ###. #... #...",
    "q": ".... .... .### #..# #..# #..# .### ...# ...#", "r": "... ... #.# ##. #.. #.. #..",
    "s": ".... .... .### #... .##. ...# ###.", "t": ".#. .#. ### .#. .#. .#. ..#",
    "u": ".... .... #..# #..# #..# #..# .###", "v": "..... ..... #...# #...# #...# .#.#. ..#..",
    "w": "..... ..... #...# #.#.# #.#.# #.#.# .#.#.", "x": "..... ..... #...# .#.#. ..#.. .#.#. #...#",
    "y": ".... .... #..# #..# #..# #..# .### ...# .##.", "z": ".... .... #### ...# .##. #... ####",
    "0": ".###. #...# #..## #.#.# ##..# #...# .###.", "1": "..#.. .##.. ..#.. ..#.. ..#.. ..#.. .###.",
    "2": ".###. #...# ....# ...#. ..#.. .#... #####", "3": ".###. #...# ....# ..##. ....# #...# .###.",
    "4": "...#. ..##. .#.#. #..#. ##### ...#. ...#.", "5": "##### #.... ####. ....# ....# #...# .###.",
    "6": ".###. #.... #.... ####. #...# #...# .###.", "7": "##### ....# ...#. ..#.. ..#.. ..#.. ..#..",
    "8": ".###. #...# #...# .###. #...# #...# .###.", "9": ".###. #...# #...# .#### ....# ....# .###.",
    ".": ". . . . . . #", ",": ".. .. .. .. .. .. .# #.", ":": ". . . # . . #", ";": ".. .. .. .# .. .. .# #.",
    "!": "# # # # # . #", "?": ".###. #...# ....# ...#. ..#.. ..... ..#..", "'": "# #", '"': "#.# #.#",
    "(": ".# #. #. #. #. #. .#", ")": "#. .# .# .# .# .# #.", "[": "## #. #. #. #. #. ##", "]": "## .# .# .# .# .# ##",
    "{": "..# .#. .#. #.. .#. .#. ..#", "}": "#.. .#. .#. ..# .#. .#. #..", "<": "... ..# .#. #.. .#. ..#", ">": "... #.. .#. ..# .#. #..",
    "/": "..# ..# .#. .#. .#. #.. #..", "\\": "#.. #.. .#. .#. .#. ..# ..#", "|": "# # # # # # # #",
    "-": "... ... ... ###", "_": ".... .... .... .... .... .... .... ####", "+": "..... ..#.. ..#.. ##### ..#.. ..#..",
    "=": "... ... ### ... ###", "*": "... #.# .#. #.#", "%": "##..# ##..# ...#. ..#.. .#... #..## #..##",
    "&": ".##.. #..#. .##.. .##.# #..#. #..#. .##.#", "#": ".#.#. .#.#. ##### .#.#. ##### .#.#. .#.#.",
    "@": ".###. #...# #.### #.#.# #.### #.... .###.", "$": "..#.. .#### #.#.. .###. ..#.# ####. ..#..",
    "^": ".#. #.#", "`": "#. .#", "~": ".... .... .#.# #.#.",
    "¿": "..... ..... ..#.. ..... ..#.. .#... #.... #...# .###.", "¡": ". . # . # # # # #",
    "«": "..... ..... ..#.# .#.#. #.#.. .#.#. ..#.#", "»": "..... ..... #.#.. .#.#. ..#.# .#.#. #.#..",
    "…": "..... ..... ..... ..... ..... ..... #.#.#", "–": ".... .... .... ####", "—": "...... ...... ...... ######",
    "·": ". . . #", "•": "... ... ### ### ###", "×": "... ... #.# .#. #.#", "°": ".#. #.# .#.",
    "“": "#.# #.#", "”": "#.# #.#", "‘": "# #", "’": "# #", "ı": ". . # # # # #",
    "ß": ".##. #..# #..# #.#. #..# #..# #.#.", "æ": "...... ...... .####. ..#..# .##### #.#... .####.",
    "œ": "....... ....... .##.##. #..#..# #..#### #..#... .##.###", "ø": ".... .... .### #.## ##.# #..# ###.",
    "Æ": ".##### #.#... #.#... #####. #.#... #.#... #.####", "Œ": ".###### #..#... #..#... #..###. #..#... #..#... .######",
    "Ø": ".#### #...# #..## #.#.# ##..# #...# ####.", "€": "..### .#... ####. .#... ####. .#... ..###", "→": "..... ..#.. ...#. ##### ...#. ..#..",
}
MARKS = [ # what it looks like, the letters that have it, and what is under each one
    (".# #.", "áéíóúýćńśźÁÉÍÓÚÝĆŃŚŹ", "aeıouycnszAEIOUYCNSZ"), ("#. .#", "àèìòùÀÈÌÒÙ", "aeıouAEIOU"),
    (".#. #.#", "âêîôûÂÊÎÔÛ", "aeıouAEIOU"), ("#.#", "äëïöüÿÄËÏÖÜŸ", "aeıouyAEIOUY"),
    (".#.# #.#.", "ãñõÃÑÕ", "anoANO"), (".#. #.# .#.", "åÅ", "aA"),
    ("#.# .#.", "čďěňřšťžČĎĚŇŘŠŤŽ", "cdenrstzCDENRSTZ"),
]
TAILS = [(".# #.", "çşÇŞ", "csCS")] # and those that have it under them


def font():
    rows_of = {c: [[x == "#" for x in row] for row in text.split()] for c, text in LETTERS.items()}
    glyphs = {" ": ([], 3)}
    for c, rows in rows_of.items():
        glyphs[c] = ([(x, y) for y, row in enumerate(rows) for x, on in enumerate(row) if on], len(rows[0]))
    for mark, chars, under in MARKS + TAILS:
        shape = [[x == "#" for x in row] for row in mark.split()]
        for c, base in zip(chars, under):
            dots, wide = glyphs[base]
            last = 0 if base.islower() else -1 if len(shape) > 1 else -2
            top = 7 if (mark, chars, under) in TAILS else last - len(shape) + 1
            left = (wide - len(shape[0])) // 2 + (1 if base == "ı" else 0)
            shift = max(0, -left)
            more = [(x + left + shift, y + top) for y, row in enumerate(shape) for x, on in enumerate(row) if on]
            glyphs[c] = ([(x + shift, y) for x, y in dots] + more, max(wide + shift, left + shift + len(shape[0])))
    order = [".notdef"] + ["u%04X" % ord(c) for c in glyphs]
    U = 100
    shapes, widths = {}, {}
    def rects(dots):
        pen = TTGlyphPen(None)
        for y in sorted({y for _, y in dots}):
            xs = sorted(x for x, r in dots if r == y)
            while xs:
                a = b = xs.pop(0)
                while xs and xs[0] == b + 1: b = xs.pop(0)
                x0, x1, y0, y1 = a * U, (b + 1) * U, (6 - y) * U, (7 - y) * U
                pen.moveTo((x0, y0)); pen.lineTo((x0, y1)); pen.lineTo((x1, y1)); pen.lineTo((x1, y0)); pen.closePath()
        return pen.glyph()
    box = [(x, y) for x in range(4) for y in range(7) if x in (0, 3) or y in (0, 6)]
    for name, (dots, wide) in zip(order, [(box, 4)] + list(glyphs.values())):
        shapes[name], widths[name] = rects(dots), ((wide + 1) * U, 0)
    fb = FontBuilder(11 * U, isTTF=True)
    fb.setupGlyphOrder(order)
    fb.setupCharacterMap({ord(c): "u%04X" % ord(c) for c in glyphs} | {0xA0: "u0020"})
    fb.setupGlyf(shapes)
    fb.setupHorizontalMetrics({n: (w, shapes[n].xMin if hasattr(shapes[n], "xMin") else 0) for n, (w, _) in widths.items()})
    fb.setupHorizontalHeader(ascent=9 * U, descent=-2 * U)
    fb.setupNameTable({"familyName": "Lamplighter", "styleName": "Regular"})
    fb.setupOS2(sTypoAscender=9 * U, sTypoDescender=-2 * U, usWinAscent=9 * U, usWinDescent=2 * U)
    fb.setupPost(keepGlyphNames=False)
    fb.setupHead(unitsPerEm=11 * U, created=3800000000, modified=3800000000)
    fb.save(os.path.join(OUT, "font.ttf"))


# ---------------- small pictures ----------------

def small_icons():
    """art/icons.png at half its size, for the row of what the hero carries: each pixel is the color there is more of in its four."""
    big = np.asarray(Image.open(os.path.join(OUT, "art", "icons.png")).convert("RGBA")).astype(int)
    h, w = big.shape[0] // 2, big.shape[1] // 2
    out = np.zeros((h, w, 4), np.uint8)
    for y in range(h):
        for x in range(w):
            four = big[y * 2:y * 2 + 2, x * 2:x * 2 + 2].reshape(4, 4)
            four = four[four[:, 3] > 127]
            if len(four) < 2:
                continue
            light = four[:, :3].sum(1)
            out[y, x] = (*four[np.argsort(light)[len(four) // 2]][:3], 255) # neither the darkest nor the lightest
    Image.fromarray(out).save(os.path.join(OUT, "art", "small.png"))


def shots():
    """What flies: four pictures of a spark, and two of the dark ball that the Lady of the Night throws. Cells of 16."""
    im = Image.new("RGBA", (96, 16))
    px = im.load()
    white, light, amber, orange = (255, 255, 240, 255), (255, 236, 150, 255), (255, 190, 70, 255), (232, 120, 40, 255)
    for f, (long, wide) in enumerate([(6, 2), (5, 3), (7, 2), (5, 2)]):
        cx, cy = f * 16 + 8, 8
        for y in range(-8, 8):
            for x in range(-8, 8):
                a, b = abs(x + 0.5), abs(y + 0.5)
                d = min(a / long + b / wide, a / wide + b / long)
                if d < 1.15:
                    px[cx + x, cy + y] = white if d < 0.45 else light if d < 0.7 else amber if d < 0.95 else orange
    for f in range(2):
        cx, cy = 64 + f * 16 + 8, 8
        for y in range(-8, 8):
            for x in range(-8, 8):
                r = np.hypot(x + 0.5, y + 0.5) + 0.35 * np.sin(np.arctan2(y + 0.5, x + 0.5) * 5 + f * 2.2)
                if r < 6.4:
                    px[cx + x, cy + y] = (240, 190, 255, 255) if r < 2 else (168, 84, 220, 255) if r < 3.6 else (84, 36, 140, 255) if r < 5.2 else (30, 12, 58, 255)
    im.save(os.path.join(OUT, "art", "shots.png"))


def bolts():
    """Four bolts of lightning that come down to the middle of the lower side. Cells of 48 x 200."""
    w, h = 48, 200
    im = Image.new("RGBA", (w * 4, h))
    draw = ImageDraw.Draw(im)
    for f in range(4):
        points, x = [], w / 2 + rng.uniform(-8, 8)
        ys = np.sort(np.concatenate([[0, h - 4], rng.uniform(10, h - 14, 9)]))
        for i, y in enumerate(ys):
            near_end = (h - y) / h # it comes to its place
            points.append((f * w + w / 2 + (x - w / 2) * near_end, y))
            x = w / 2 + rng.uniform(-18, 18)
        branch = [points[4], (points[4][0] + rng.choice([-9, 9]), points[4][1] + 14), (points[4][0] + rng.choice([-13, 13]), points[4][1] + 32)]
        for color, wide in (((120, 150, 255, 110), 7), ((255, 226, 90, 255), 4), ((255, 255, 235, 255), 2)):
            draw.line(points, fill=color, width=wide)
            draw.line([(min(max(a, f * w + 2), f * w + w - 3), b) for a, b in branch], fill=color, width=max(wide - 1, 1))
    im.save(os.path.join(OUT, "art", "bolt.png"))


# ---------------- sounds ----------------

RATE = 22050


def sound(name, x, volume=0.6, rate=RATE):
    x = np.asarray(x, float)
    x = x / max(np.abs(x).max(), 1e-9) * volume
    edge = min(200, len(x) // 4)
    x[-edge:] *= np.linspace(1, 0, edge)
    with wavefile.open(os.path.join(OUT, "sounds", name), "wb") as f:
        f.setnchannels(1); f.setsampwidth(2); f.setframerate(rate)
        f.writeframes((x * 32767).astype("<i2").tobytes())


def time(seconds, rate=RATE):
    return np.arange(int(seconds * rate)) / rate


def soft(x, k):
    return np.convolve(x, np.ones(k) / k, "same")


def noise(seconds):
    return rng.normal(size=int(seconds * RATE))


def slide(f0, f1, seconds, decay=6.0):
    t = time(seconds)
    return np.sin(2 * np.pi * np.cumsum(f0 * (f1 / f0) ** (t / seconds)) / RATE) * np.exp(-t * decay)


def bell(f, seconds, rate=RATE, decay=5.0):
    t = time(seconds, rate)
    return (np.sin(2 * np.pi * f * t) + 0.4 * np.sin(4 * np.pi * f * t) * np.exp(-t * 6) + 0.15 * np.sin(6 * np.pi * f * t) * np.exp(-t * 10)) * np.exp(-t * decay) * np.minimum(t * 200, 1)


def notes(list_, step, tail, decay=5.0):
    out = np.zeros(int((len(list_) * step + tail) * RATE) + 1)
    for i, n in enumerate(list_):
        b = bell(key(n), tail, RATE, decay)
        a = int(i * step * RATE)
        out[a:a + len(b)] += b[:len(out) - a]
    return out


def key(n):
    return 440 * 2 ** ((n - 69) / 12)


def together(*parts):
    out = np.zeros(max(len(p) for p in parts))
    for p in parts:
        out[:len(p)] += p
    return out


def sounds():
    sound("spark.wav", together(slide(1500, 700, 0.09, 22), 0.25 * soft(noise(0.05), 3) * np.exp(-time(0.05) * 60)), 0.3)
    sound("hit.wav", soft(noise(0.06), 5) * np.exp(-time(0.06) * 60), 0.3)
    sound("pop.wav", together(slide(340, 80, 0.16, 16), 0.5 * soft(noise(0.14), 9) * np.exp(-time(0.14) * 28)), 0.4)
    sound("drop.wav", bell(key(84), 0.22, decay=16), 0.3)
    sound("heart.wav", notes([76, 83], 0.08, 0.35, 8), 0.45)
    sound("level.wav", notes([69, 73, 76, 81, 85], 0.07, 0.7, 5), 0.5)
    sound("chest.wav", notes([64, 69, 73, 76, 81, 85, 88, 93], 0.06, 1.0, 4), 0.55)
    sound("lamp.wav", together(0.9 * soft(noise(0.5), 12) * np.exp(-time(0.5) * 7) * np.minimum(time(0.5) * 14, 1), notes([57, 64, 69, 73], 0.05, 1.1, 3)), 0.55)
    sound("hurt.wav", together(slide(420, 130, 0.3, 7), 0.4 * soft(noise(0.3), 6) * np.exp(-time(0.3) * 14)), 0.55)
    t = time(1.4)
    strike = sum(a * np.sin(2 * np.pi * 330 * f * t) * np.exp(-t * d) for f, a, d in ((0.5, 0.5, 2), (1, 1, 2.6), (1.19, 0.7, 3.4), (1.5, 0.5, 4), (2, 0.6, 5), (2.52, 0.4, 7), (3.01, 0.3, 9)))
    sound("bell.wav", strike * np.minimum(t * 400, 1), 0.5)
    t = time(0.8)
    sound("thunder.wav", soft(noise(0.8), 4) * np.exp(-t * 16) + 1.6 * soft(noise(0.8), 60) * np.exp(-t * 4.5) * (1 + 0.6 * np.sin(2 * np.pi * 11 * t)), 0.6)
    t = time(0.35)
    sound("glass.wav", sum(np.sin(2 * np.pi * f * t) * np.exp(-t * d) for f, d in ((2900, 16), (3700, 20), (4630, 26), (5900, 30))) + 1.2 * noise(0.35) * np.exp(-t * 40) + 1.5 * soft(noise(0.35), 14) * np.exp(-t * 9), 0.4)
    t = time(0.4)
    whoosh = np.sin(np.pi * np.minimum(t / 0.4, 1)) ** 2
    sound("wind.wav", (soft(noise(0.4), 7) - soft(noise(0.4), 40)) * whoosh, 0.45)
    t = time(1.1)
    growl = sum(np.sin(2 * np.pi * np.cumsum(k * (70 - 18 * t + 3 * np.sin(2 * np.pi * 17 * t))) / RATE) / k for k in range(1, 9))
    sound("roar.wav", (growl + 0.7 * soft(noise(1.1), 10)) * np.sin(np.pi * np.minimum(t / 1.1, 1)) ** 0.7 * np.exp(-t * 1.2), 0.6)
    sound("click.wav", bell(key(81), 0.09, decay=40), 0.35)
    sound("win.wav", notes([57, 64, 69, 73, 76, 81, 76, 81, 85, 88], 0.15, 2.2, 2.2), 0.65)
    sound("lose.wav", notes([69, 68, 65, 64, 60, 57], 0.24, 1.8, 2.4), 0.55)
    music()


def music():
    """A waltz for a music box: 24 bars, whose end runs into the beginning."""
    rate, beat = 16000, 60 / 140
    bars = [ # the chord, and a note for each beat (0 = none)
        ("Am", 69, 72, 76), ("Am", 76, 75, 76), ("Dm", 77, 76, 74), ("Am", 72, 0, 69), ("E", 71, 68, 71), ("E", 74, 72, 71), ("Am", 69, 0, 72), ("E", 71, 0, 0),
        ("Am", 69, 72, 76), ("Am", 76, 75, 76), ("Dm", 77, 76, 74), ("Am", 72, 0, 69), ("F", 69, 72, 77), ("E", 76, 74, 68), ("Am", 69, 76, 72), ("Am", 69, 0, 0),
        ("C", 79, 76, 72), ("G", 74, 71, 67), ("Dm", 77, 74, 69), ("Am", 76, 72, 69), ("F", 81, 77, 72), ("C", 79, 76, 72), ("E", 80, 71, 76), ("E", 74, 72, 71)]
    chords = {"Am": (45, 60, 64, 69), "Dm": (38, 62, 65, 69), "E": (40, 59, 64, 68), "F": (41, 60, 65, 69), "C": (36, 60, 64, 67), "G": (43, 59, 62, 67)}
    total = int(len(bars) * 3 * beat * rate)
    mix = np.zeros(total)
    def put(x, at):
        np.add.at(mix, (int(at * rate) + np.arange(len(x))) % total, x)
    def pluck(n, seconds, decay):
        t = time(seconds, rate)
        return sum(np.sin(2 * np.pi * key(n) * k * t) * np.exp(-t * decay * k ** 0.7) / k for k in (1, 2, 3, 4)) * np.minimum(t * 300, 1)
    for b, (chord, *tune) in enumerate(bars):
        at = b * 3 * beat
        root, *rest = chords[chord]
        put(0.5 * pluck(root, 1.2, 3), at)
        for k in (1, 2):
            for n in rest: put(0.07 * pluck(n, 0.35, 11), at + k * beat)
            t = time(0.07, rate)
            put(0.03 * np.diff(rng.normal(size=len(t) + 1)) * np.exp(-t * 60), at + k * beat)
        long = 3 * beat + 0.5
        t = time(long, rate)
        shape = np.minimum(t / 0.35, 1) * np.minimum((long - t) / 0.5, 1) * (1 + 0.25 * np.sin(2 * np.pi * 5.5 * t))
        for n in rest: put(0.045 * shape * (np.sin(2 * np.pi * key(n - 12) * t) + 0.5 * np.sin(2 * np.pi * key(n - 12) * 1.005 * t)), at)
        for k, n in enumerate(tune):
            if n:
                put(0.26 * bell(key(n + 12), 1.4, rate, 3.4), at + k * beat)
                put(0.07 * bell(key(n + 12), 1.4, rate, 3.4), at + k * beat + beat * 0.75)
    sound("night.wav", mix, 0.6, rate)


if __name__ == "__main__":
    os.makedirs(os.path.join(OUT, "sounds"), exist_ok=True)
    font()
    small_icons()
    shots()
    bolts()
    sounds()
    print({f: os.path.getsize(os.path.join(d, f)) for d in (OUT, os.path.join(OUT, "sounds")) for f in sorted(os.listdir(d)) if "." in f})
