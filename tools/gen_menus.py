"""Makes the pictures of examples/menus (needs Pillow): python tools/gen_menus.py

They are grey, so that each node gives them its own color.
"""
import os
from PIL import Image, ImageDraw, ImageFilter

OUT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "examples", "menus")
BIG = 4  # they are drawn four times as big, and made small at the end: smooth edges


def paper(size):
    return Image.new("RGBA", (size * BIG, size * BIG), (0, 0, 0, 0))


def block(img, box, radius, light, dark):
    """A rounded box that goes from light, above, to dark."""
    x0, y0, x1, y1 = [int(v * BIG) for v in box]
    shade = Image.new("L", (1, y1 - y0))
    for y in range(y1 - y0):
        shade.putpixel((0, y), int(light + (dark - light) * y / (y1 - y0)))
    fill = shade.resize((x1 - x0, y1 - y0))
    mask = Image.new("L", (x1 - x0, y1 - y0), 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, x1 - x0 - 1, y1 - y0 - 1), radius * BIG, 255)
    img.paste(Image.merge("RGBA", (fill, fill, fill, mask)), (x0, y0), mask)


def save(img, name):
    img.resize((img.width // BIG, img.height // BIG), Image.LANCZOS).save(os.path.join(OUT, name), optimize=True)


def button():
    img = paper(48)
    block(img, (1, 1, 47, 47), 13, 120, 110)   # its side, below
    block(img, (1, 1, 47, 41), 13, 255, 255)   # an edge of light
    block(img, (3, 3, 45, 40), 11, 235, 200)
    save(img, "button.png")
    img = paper(48)                            # down: the side cannot be seen
    block(img, (1, 7, 47, 47), 13, 130, 150)
    block(img, (3, 9, 45, 45), 11, 160, 185)
    save(img, "button_down.png")


def panel():
    img = paper(48)
    block(img, (1, 1, 47, 47), 14, 255, 200)
    block(img, (4, 4, 44, 44), 11, 120, 100)
    save(img, "panel.png")


def stick():
    img = paper(128)
    d = ImageDraw.Draw(img)
    d.ellipse((2 * BIG, 2 * BIG, 126 * BIG, 126 * BIG), (255, 255, 255, 60), (255, 255, 255, 220), 4 * BIG)
    for dx, dy in ((0, -1), (1, 0), (0, 1), (-1, 0)):  # an arrow to each side
        cx, cy = 64 + dx * 48, 64 + dy * 48
        d.polygon([((cx + dx * 7) * BIG, (cy + dy * 7) * BIG), ((cx - dy * 8 - dx * 3) * BIG, (cy + dx * 8 - dy * 3) * BIG),
                   ((cx + dy * 8 - dx * 3) * BIG, (cy - dx * 8 - dy * 3) * BIG)], (255, 255, 255, 200))
    save(img, "stick_base.png")
    img = paper(56)
    mask = Image.new("L", img.size, 0)
    ImageDraw.Draw(mask).ellipse((BIG, BIG, 55 * BIG, 55 * BIG), 255)
    light = Image.new("L", img.size, 170)
    ImageDraw.Draw(light).ellipse((8 * BIG, 4 * BIG, 40 * BIG, 34 * BIG), 255)
    light = light.filter(ImageFilter.GaussianBlur(8 * BIG))
    img.paste(Image.merge("RGBA", (light, light, light, mask)), (0, 0), mask)
    save(img, "stick.png")


def star():
    from math import cos, pi, sin
    img = paper(32)
    points = [((16 + sin(i * pi / 5) * r) * BIG, (17 - cos(i * pi / 5) * r) * BIG) for i in range(10) for r in [15 if i % 2 == 0 else 7]]
    ImageDraw.Draw(img).polygon(points, (255, 255, 255, 255))
    save(img, "star.png")


if __name__ == "__main__":
    os.makedirs(OUT, exist_ok=True)
    button(); panel(); stick(); star()
