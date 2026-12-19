#!/usr/bin/env python3
"""Nuvia icon tool (only needs Pillow).

  python tools/icons/svgtool.py check  <dir|file.svg>...   validate the SVG subset, print problems
  python tools/icons/svgtool.py sheet  <dir> <out.png>      contact sheet (dark + light, 24 px and 96 px)
  python tools/icons/svgtool.py atlas                       tools/icons/svg/*.svg -> src/editor/icons/ (atlas PNGs + index)

SVG subset (see STYLE.md): viewBox "0 0 24 24"; elements path/rect/circle/ellipse/line/polyline/polygon/g;
no transform, no gradients, no filters, no text, no <use>; colours only currentColor | none | #rrggbb.
Fills use the even-odd rule (holes = extra subpaths).
"""
import sys, os, re, math, glob
import xml.etree.ElementTree as ET
from PIL import Image, ImageDraw, ImageChops

ROOT = os.path.dirname(os.path.abspath(__file__))
SIZES = (16, 24, 32, 48)
SS = 8  # supersampling
ALLOWED = {"svg", "g", "path", "rect", "circle", "ellipse", "line", "polyline", "polygon", "title", "desc"}
ATTRS_OK = {"d", "x", "y", "width", "height", "rx", "ry", "cx", "cy", "r", "x1", "y1", "x2", "y2", "points", "fill", "stroke",
            "stroke-width", "stroke-linecap", "stroke-linejoin", "opacity", "fill-opacity", "stroke-opacity", "fill-rule",
            "viewBox", "xmlns", "width", "height", "id", "class", "version", "role", "aria-label", "aria-hidden", "clip-rule"}

def tag(e): return e.tag.split("}")[-1]

def num(s, d=0.0):
    try: return float(s)
    except (TypeError, ValueError): return d

# ---------- path -> list of polylines (subpaths) ----------
def bez(p0, p1, p2, p3, n=16):
    out = []
    for i in range(1, n + 1):
        t = i / n; u = 1 - t
        out.append((u**3*p0[0] + 3*u*u*t*p1[0] + 3*u*t*t*p2[0] + t**3*p3[0],
                    u**3*p0[1] + 3*u*u*t*p1[1] + 3*u*t*t*p2[1] + t**3*p3[1]))
    return out

def arc_pts(p0, rx, ry, phi, fa, fs, p1, n=24):
    x1, y1 = p0; x2, y2 = p1
    if rx == 0 or ry == 0 or p0 == p1: return [p1]
    rx, ry = abs(rx), abs(ry)
    c, s = math.cos(math.radians(phi)), math.sin(math.radians(phi))
    dx, dy = (x1 - x2) / 2, (y1 - y2) / 2
    x1p, y1p = c*dx + s*dy, -s*dx + c*dy
    lam = x1p**2/rx**2 + y1p**2/ry**2
    if lam > 1: rx *= math.sqrt(lam); ry *= math.sqrt(lam)
    num_ = rx**2*ry**2 - rx**2*y1p**2 - ry**2*x1p**2
    den = rx**2*y1p**2 + ry**2*x1p**2
    co = math.sqrt(max(0, num_/den)) * (-1 if fa == fs else 1)
    cxp, cyp = co*rx*y1p/ry, -co*ry*x1p/rx
    cx, cy = c*cxp - s*cyp + (x1+x2)/2, s*cxp + c*cyp + (y1+y2)/2
    ang = lambda ux, uy, vx, vy: math.atan2(ux*vy - uy*vx, ux*vx + uy*vy)
    th1 = ang(1, 0, (x1p-cxp)/rx, (y1p-cyp)/ry)
    dth = ang((x1p-cxp)/rx, (y1p-cyp)/ry, (-x1p-cxp)/rx, (-y1p-cyp)/ry)
    if not fs and dth > 0: dth -= 2*math.pi
    if fs and dth < 0: dth += 2*math.pi
    out = []
    for i in range(1, n + 1):
        a = th1 + dth * i / n
        x, y = rx*math.cos(a), ry*math.sin(a)
        out.append((c*x - s*y + cx, s*x + c*y + cy))
    return out

TOK = re.compile(r"[MmLlHhVvCcSsQqTtAaZz]|[-+]?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?")

def parse_path(d):
    toks = TOK.findall(d)
    i = 0; subs = []; cur = []; pos = (0, 0); start = (0, 0); cmd = ""; lastc = None; lastq = None
    def f():
        nonlocal i
        v = float(toks[i]); i += 1; return v
    def flag():  # arc flags may be glued ("a1 1 0 011 1" -> handled by the regex only when spaced; keep simple)
        nonlocal i
        v = toks[i]; i += 1; return int(float(v))
    while i < len(toks):
        if re.match(r"[A-Za-z]", toks[i]): cmd = toks[i]; i += 1
        elif cmd in ("M", "m"): cmd = "L" if cmd == "M" else "l"
        rel = cmd.islower(); C = cmd.upper()
        ox, oy = pos if rel else (0, 0)
        if C == "Z":
            if cur: cur.append(start); subs.append((cur, True)); cur = []
            pos = start; lastc = lastq = None; continue
        if C == "M":
            if cur: subs.append((cur, False))
            pos = (f() + ox, f() + oy); start = pos; cur = [pos]; lastc = lastq = None
        elif C == "L": pos = (f() + ox, f() + oy); cur.append(pos); lastc = lastq = None
        elif C == "H": pos = (f() + (pos[0] if rel else 0), pos[1]); cur.append(pos); lastc = lastq = None
        elif C == "V": pos = (pos[0], f() + (pos[1] if rel else 0)); cur.append(pos); lastc = lastq = None
        elif C == "C":
            p1 = (f() + ox, f() + oy); p2 = (f() + ox, f() + oy); p3 = (f() + ox, f() + oy)
            cur += bez(pos, p1, p2, p3); pos = p3; lastc = p2; lastq = None
        elif C == "S":
            p1 = (2*pos[0] - lastc[0], 2*pos[1] - lastc[1]) if lastc else pos
            p2 = (f() + ox, f() + oy); p3 = (f() + ox, f() + oy)
            cur += bez(pos, p1, p2, p3); pos = p3; lastc = p2; lastq = None
        elif C == "Q":
            q = (f() + ox, f() + oy); p3 = (f() + ox, f() + oy)
            p1 = (pos[0] + 2/3*(q[0]-pos[0]), pos[1] + 2/3*(q[1]-pos[1])); p2 = (p3[0] + 2/3*(q[0]-p3[0]), p3[1] + 2/3*(q[1]-p3[1]))
            cur += bez(pos, p1, p2, p3); pos = p3; lastq = q; lastc = None
        elif C == "T":
            q = (2*pos[0] - lastq[0], 2*pos[1] - lastq[1]) if lastq else pos
            p3 = (f() + ox, f() + oy)
            p1 = (pos[0] + 2/3*(q[0]-pos[0]), pos[1] + 2/3*(q[1]-pos[1])); p2 = (p3[0] + 2/3*(q[0]-p3[0]), p3[1] + 2/3*(q[1]-p3[1]))
            cur += bez(pos, p1, p2, p3); pos = p3; lastq = q; lastc = None
        elif C == "A":
            rx, ry, phi = f(), f(), f(); fa, fs = flag(), flag()
            p = (f() + ox, f() + oy)
            cur += arc_pts(pos, rx, ry, phi, fa, fs, p); pos = p; lastc = lastq = None
        else: raise ValueError("bad path command " + cmd)
    if cur: subs.append((cur, False))
    return subs

def shape_subpaths(e):
    t = tag(e); a = e.attrib
    if t == "path": return parse_path(a.get("d", ""))
    if t == "rect":
        x, y, w, h = num(a.get("x")), num(a.get("y")), num(a.get("width")), num(a.get("height"))
        rx = num(a.get("rx"), num(a.get("ry"))); ry = num(a.get("ry"), rx)
        if rx <= 0: return [([(x, y), (x+w, y), (x+w, y+h), (x, y+h), (x, y)], True)]
        rx, ry = min(rx, w/2), min(ry, h/2)
        d = f"M{x+rx} {y}H{x+w-rx}A{rx} {ry} 0 0 1 {x+w} {y+ry}V{y+h-ry}A{rx} {ry} 0 0 1 {x+w-rx} {y+h}H{x+rx}A{rx} {ry} 0 0 1 {x} {y+h-ry}V{y+ry}A{rx} {ry} 0 0 1 {x+rx} {y}Z"
        return parse_path(d)
    if t in ("circle", "ellipse"):
        cx, cy = num(a.get("cx")), num(a.get("cy"))
        rx = num(a.get("r")) if t == "circle" else num(a.get("rx")); ry = rx if t == "circle" else num(a.get("ry"))
        return parse_path(f"M{cx-rx} {cy}A{rx} {ry} 0 1 1 {cx+rx} {cy}A{rx} {ry} 0 1 1 {cx-rx} {cy}Z")
    if t == "line": return [([(num(a.get("x1")), num(a.get("y1"))), (num(a.get("x2")), num(a.get("y2")))], False)]
    if t in ("polyline", "polygon"):
        v = [float(x) for x in re.findall(r"[-+]?(?:\d+\.?\d*|\.\d+)", a.get("points", ""))]
        pts = list(zip(v[0::2], v[1::2]))
        if t == "polygon" and pts: pts.append(pts[0])
        return [(pts, t == "polygon")]
    return []

def style_of(e, inherited):
    st = dict(inherited)
    for k in ("fill", "stroke", "stroke-width", "stroke-linecap", "stroke-linejoin", "opacity", "fill-opacity", "stroke-opacity", "fill-rule"):
        if k in e.attrib: st[k] = e.attrib[k]
    return st

def walk(root):
    """yield (element, style) for every drawable"""
    def rec(e, st):
        for c in e:
            t = tag(c)
            if t in ("title", "desc"): continue
            s = style_of(c, st)
            if t == "g": yield from rec(c, s)
            else: yield c, s
    yield from rec(root, {"fill": "currentColor", "stroke": "none", "stroke-width": "1"})

def render(root, size):
    vb = [float(v) for v in re.split(r"[ ,]+", root.attrib.get("viewBox", "0 0 24 24").strip())]
    k = size * SS / vb[2]
    W = size * SS
    mask = Image.new("L", (W, W), 0)
    for e, st in walk(root):
        t = tag(e)
        try: subs = shape_subpaths(e)
        except Exception: continue
        sc = lambda pts: [((x - vb[0]) * k, (y - vb[1]) * k) for x, y in pts]
        op = num(st.get("opacity"), 1.0)
        fill = st.get("fill", "none")
        if fill != "none" and t != "line" and not (t == "polyline"):
            acc = Image.new("L", (W, W), 0)
            for pts, _closed in subs:
                if len(pts) < 3: continue
                layer = Image.new("L", (W, W), 0)
                ImageDraw.Draw(layer).polygon(sc(pts), fill=255)
                acc = ImageChops.logical_xor(acc.convert("1"), layer.convert("1")).convert("L")
            mask = ImageChops.lighter(mask, acc.point(lambda v: int(v * op * num(st.get("fill-opacity"), 1.0))))
        stroke = st.get("stroke", "none")
        if stroke != "none":
            w = max(num(st.get("stroke-width"), 1) * k, 1)
            layer = Image.new("L", (W, W), 0); dr = ImageDraw.Draw(layer)
            for pts, closed in subs:
                p = sc(pts)
                if len(p) < 2: continue
                dr.line(p, fill=255, width=int(round(w)), joint="curve")
                cap = st.get("stroke-linecap", "butt")
                ends = p if cap == "round" else []
                if cap == "round" or True:
                    for q in ([p[0], p[-1]] if not closed else []):
                        if cap == "round": dr.ellipse([q[0]-w/2, q[1]-w/2, q[0]+w/2, q[1]+w/2], fill=255)
                for q in p[::max(1, len(p)//64)] if st.get("stroke-linejoin", "miter") == "round" else []:
                    dr.ellipse([q[0]-w/2, q[1]-w/2, q[0]+w/2, q[1]+w/2], fill=255)
            mask = ImageChops.lighter(mask, layer.point(lambda v: int(v * op * num(st.get("stroke-opacity"), 1.0))))
    return mask.resize((size, size), Image.LANCZOS)

def load(path):
    return ET.parse(path).getroot()

def check_file(path):
    problems = []
    try: root = load(path)
    except ET.ParseError as ex: return [f"XML error: {ex}"]
    if tag(root) != "svg": problems.append("root is not <svg>")
    if root.attrib.get("viewBox", "").split() != ["0", "0", "24", "24"]: problems.append('viewBox must be "0 0 24 24"')
    n = 0
    for e in root.iter():
        t = tag(e)
        if t not in ALLOWED: problems.append(f"element <{t}> not allowed")
        for a in e.attrib:
            if a == "transform": problems.append("transform not allowed (bake it into the coordinates)")
            elif a.split("}")[-1] not in ATTRS_OK and not a.startswith("{"): problems.append(f"attribute {a} on <{t}> not supported")
        for k in ("fill", "stroke"):
            v = e.attrib.get(k)
            if v and v not in ("none", "currentColor") and not re.fullmatch(r"#[0-9a-fA-F]{3,6}", v): problems.append(f'{k}="{v}" not supported')
        if t in ("path", "rect", "circle", "ellipse", "line", "polyline", "polygon"): n += 1
    if n == 0: problems.append("nothing to draw")
    elif not problems:
        m = render(root, 24)
        if not m.getbbox(): problems.append("renders empty")
        else:
            bb = m.getbbox()
            if bb[0] < 0 or bb[2] > 24: problems.append("outside the canvas")
            cov = sum(m.get_flattened_data() if hasattr(m,"get_flattened_data") else m.getdata()) / (255 * 576)
            if cov < 0.03: problems.append(f"almost empty ({cov:.0%} ink)")
            if cov > 0.7: problems.append(f"too heavy ({cov:.0%} ink)")
    return problems

def files_of(args):
    out = []
    for a in args:
        out += sorted(glob.glob(os.path.join(a, "*.svg"))) if os.path.isdir(a) else [a]
    return out

def cmd_check(args):
    bad = 0
    fs = files_of(args)
    for f in fs:
        pr = check_file(f)
        if pr: bad += 1; print(f"FAIL {os.path.basename(f)}: " + "; ".join(pr))
        else: print(f"ok   {os.path.basename(f)}")
    print(f"{len(fs) - bad}/{len(fs)} ok")
    return 1 if bad else 0

def cmd_sheet(args):
    d, out = args[0], args[1]
    fs = files_of([d]); cols = 8; cell = 120
    rows = max(1, (len(fs) + cols - 1) // cols)
    im = Image.new("RGB", (cols * cell, rows * cell * 2), (24, 26, 33))
    for i, f in enumerate(fs):
        try: root = load(f)
        except ET.ParseError: continue
        for band, (bg, fg) in enumerate((((24, 26, 33), (228, 232, 242)), ((236, 238, 244), (30, 34, 44)))):
            x, y = (i % cols) * cell, (i // cols) * cell + band * rows * cell
            ImageDraw.Draw(im).rectangle([x, y, x + cell - 1, y + cell - 1], fill=bg)
            for size, ox, oy in ((24, 8, 10), (96, 18, 4)) if False else ((24, 8, 8),):
                pass
            big = render(root, 64); small = render(root, 24); tiny = render(root, 16)
            col = Image.new("RGB", (64, 64), fg)
            im.paste(col, (x + 28, y + 6), big)
            im.paste(Image.new("RGB", (24, 24), fg), (x + 24, y + 78), small)
            im.paste(Image.new("RGB", (16, 16), fg), (x + 64, y + 82), tiny)
            ImageDraw.Draw(im).text((x + 4, y + 106), os.path.basename(f)[:-4][:18], fill=fg)
    im.save(out); print("wrote", out)
    return 0

def cmd_atlas(_):
    fs = sorted(glob.glob(os.path.join(ROOT, "svg", "*.svg")))
    outd = os.path.join(ROOT, "..", "..", "src", "editor", "icons")
    os.makedirs(outd, exist_ok=True)
    names = []; roots = []
    for f in fs:
        pr = check_file(f)
        if pr: print("skip", os.path.basename(f), pr); continue
        names.append(os.path.basename(f)[:-4]); roots.append(load(f))
    cols = 16
    rows = max(1, (len(names) + cols - 1) // cols)
    for S in SIZES:
        im = Image.new("RGBA", (cols * S, rows * S), (255, 255, 255, 0))
        for i, r in enumerate(roots):
            m = render(r, S)
            cell = Image.new("RGBA", (S, S), (255, 255, 255, 0)); cell.putalpha(m)
            im.paste(cell, ((i % cols) * S, (i // cols) * S))
        im.save(os.path.join(outd, f"icons_{S}.png"), optimize=True)
    with open(os.path.join(outd, "icons.idx"), "w", newline="\n") as fh:
        fh.write(f"{cols}\n" + "\n".join(names) + "\n")
    print(f"atlas: {len(names)} icons, sizes {SIZES}")
    return 0

if __name__ == "__main__":
    if len(sys.argv) < 2: print(__doc__); sys.exit(2)
    c, a = sys.argv[1], sys.argv[2:]
    sys.exit({"check": cmd_check, "sheet": cmd_sheet, "atlas": cmd_atlas}.get(c, lambda _: print(__doc__) or 2)(a))
