"""Draws the leaves of examples/particles: one that turns, seen from four sides, in a row. python tools/gen_particles.py"""
import math, os
from PIL import Image, ImageDraw

SIDE, BIG = 32, 8  # each picture, and how much bigger it is drawn before it is made small
HERE = os.path.dirname(os.path.abspath(__file__))


def leaf(wide):
    size = SIDE * BIG
    im = Image.new("RGBA", (size, size), (255, 255, 255, 0))
    d = ImageDraw.Draw(im)
    middle, half = size / 2, size * 0.44
    side = [(math.sin(math.pi * i / 24) * half * 0.62 * wide, -half + 2 * half * i / 24) for i in range(25)]
    d.polygon([(middle + x, middle + y) for x, y in side] + [(middle - x, middle + y) for x, y in reversed(side)], fill=(255, 255, 255, 255))
    d.line([(middle, middle - half), (middle, middle + half)], fill=(190, 190, 190, 255), width=BIG)  # white and grey: the colour is given by the game
    return im.resize((SIDE, SIDE), Image.LANCZOS)


sheet = Image.new("RGBA", (SIDE * 4, SIDE), (255, 255, 255, 0))
for i, wide in enumerate((1, 0.7, 0.15, 0.7)):
    sheet.paste(leaf(wide), (i * SIDE, 0))
sheet.save(os.path.join(HERE, "..", "examples", "particles", "leaf.png"))
